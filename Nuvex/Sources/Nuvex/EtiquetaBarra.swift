import AppKit
import SwiftUI

/// Etiqueta de la barra de menús: el icono Hexa del estado actual y su
/// descripción para VoiceOver. Las reglas están en `IconoBarra.estado`; aquí
/// solo se añaden las animaciones.
struct EtiquetaBarra: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject private var salud = SaludNuvex.shared
    @ObservedObject private var cuenta = CuentaGoogle.shared
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    @Environment(\.colorScheme) private var apariencia
    /// Avanza cada 75 ms solo mientras hay algo animado.
    @State private var tick = 0
    @State private var transicion: (tipo: Transicion, inicio: Int)?
    /// Fuerza a recalcular cuando vence el plazo de «sin comprobar».
    @State private var reloj = Date()

    private enum Transicion { case encender, apagar }

    private var entrada: IconoBarra.Entrada {
        modelo.entradaIcono(ahora: reloj, requierePermiso: salud.requierePermiso, cuenta: cuenta)
    }

    private var estado: IconoBarra.Estado {
        var estado = IconoBarra.estado(entrada)
        guard !reducirMovimiento else { return estado }
        if estado.contorno != nil { estado.contorno = tick % IconoBarra.fotogramasContorno }
        if let transicion {
            let fotograma = tick - transicion.inicio
            switch transicion.tipo {
            case .encender where estado.nucleo == .verde && fotograma < IconoBarra.fotogramasEncender:
                estado.transicion = .encender(fotograma)
            case .apagar where estado.nucleo != .verde && fotograma < IconoBarra.fotogramasApagar:
                estado.transicion = .apagar(fotograma)
            default: break
            }
        }
        return estado
    }

    private var animando: Bool {
        !reducirMovimiento && (IconoBarra.estado(entrada).contorno != nil || transicion != nil)
    }

    private var descripcion: String {
        if modelo.errorConsulta != nil || modelo.errorCargaConfiguracion != nil { return "Nuvex, estado sin comprobar" }
        // Lo mismo que resume la cabecera del panel, sin ocultar las activas.
        let conteo = modelo.conteoPanel
        let resumen = Formato.resumenPanel(conectadas: conteo.conectadas, conectando: conteo.conectando,
                                           desconectando: conteo.desconectando, hayVisibles: false, separador: ", ")
        return resumen.isEmpty ? "Nuvex, sin VPN conectadas" : "Nuvex, " + resumen
    }

    var body: some View {
        let entrada = entrada
        let estado = estado
        Image(nsImage: IconoBarra.imagen(estado, oscuro: apariencia == .dark))
            .renderingMode(estado.tieneColor ? .original : .template)
            .onAppear { AperturaAjustes.accion = openSettings }
            // El icono sabe desde el arranque si macOS espera un permiso.
            .task { await salud.refrescarAlmacen() }
            .onChange(of: modelo.clasesIcono) { anterior, actual in
                guard !reducirMovimiento else { return }
                switch IconoBarra.transicion(de: anterior, a: actual) {
                case .encender?: transicion = (.encender, tick)
                case .apagar?: transicion = (.apagar, tick)
                case nil: break
                }
            }
            // «Sin comprobar» avisa con «!» al cumplirse el plazo de gracia.
            .task(id: modelo.sinComprobarDesde) {
                guard let desde = modelo.sinComprobarDesde else { return }
                let falta = desde.addingTimeInterval(VPNModel.graciaSinComprobar).timeIntervalSinceNow
                if falta > 0 { try? await Task.sleep(for: .seconds(falta)) }
                if !Task.isCancelled { reloj = Date() }
            }
            // Un solo temporizador, solo mientras algo se anima.
            .task(id: animando) {
                guard animando else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: IconoBarra.intervalo)
                    guard !Task.isCancelled else { return }
                    tick &+= 1
                    if let actual = transicion, tick - actual.inicio >= max(IconoBarra.fotogramasEncender, IconoBarra.fotogramasApagar) {
                        transicion = nil
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(descripcion + (entrada.requiereAtencion ? ", requiere atención" : ""))
    }
}

extension VPNModel {
    /// Clase de cada conexión para detectar las transiciones del núcleo.
    var clasesIcono: [String: IconoBarra.Clase] {
        Dictionary(uniqueKeysWithValues: vpns.map { vpn in
            let clase: IconoBarra.Clase
            switch estadoEfectivo(vpn) {
            case .conectando, .recuperando, .esperandoCodigo: clase = .intento
            case .conectada: clase = .conectada
            case .desconectando, .desconexionSinConfirmar: clase = .bajando
            default: clase = .otra
            }
            return (vpn.id, clase)
        })
    }

    /// Lo que el icono necesita saber, ya interpretado (`IconoBarra.Entrada`).
    func entradaIcono(ahora: Date = Date(), requierePermiso: Bool, cuenta: CuentaGoogle) -> IconoBarra.Entrada {
        var e = IconoBarra.Entrada()
        for vpn in vpns {
            switch estadoEfectivo(vpn) {
            case .conectada: e.conectadas += 1
            case .conectando, .recuperando: e.conectando = true
            case .esperandoCodigo: e.esperandoCodigo = true
            case .desconectando: e.desconectando = true
            case .desconexionSinConfirmar: e.desconexionAtascada = true
            case .sinComprobar: e.sinComprobar = true
            default: break
            }
        }
        // Un intento de una conexión que aún no aparece en la consulta.
        let enLista = Set(vpns.map(\.id))
        for (id, estado) in estados where !enLista.contains(id) {
            if estado == .conectando { if esperandoCodigo.contains(id) { e.esperandoCodigo = true } else { e.conectando = true } }
        }
        e.fallo = estados.values.contains { if case .error = $0 { return true } else { return false } }
        if errorConsulta != nil {
            e.sinComprobar = true
            let desde = sinComprobarDesde ?? ahora
            e.sinComprobarPersistente = falloConsulta == .ayudanteNoResponde
                || ahora.timeIntervalSince(desde) >= Self.graciaSinComprobar
        }
        e.caidaSinVer = caidas.haySinVer(ahora: ahora)
        let ayudanteSinAutorizar = errorConsulta == nil && ayudanteListo == false && !profiles.isEmpty && !instalandoAyudante
        var gmailPerdida = false
        if case .caducada = cuenta.estado {
            gmailPerdida = profiles.contains { Preferencias.shared.ajustes.correo[$0.id] != nil }
        }
        e.bloqueo = errorCargaConfiguracion != nil || requierePermiso || ayudanteSinAutorizar || gmailPerdida
        return e
    }
}

/// Abre la ventana de Ajustes desde código AppKit (avisos, enlaces). SwiftUI
/// solo ofrece openSettings dentro de las vistas; la etiqueta de la barra, que
/// siempre está activa, la deja aquí al aparecer.
@MainActor
enum AperturaAjustes {
    static var accion: OpenSettingsAction?

    static func abrir(_ modelo: VPNModel, conexion id: String? = nil, pagina: PaginaAjustes? = nil,
                      campo: CampoConexion? = nil) {
        if let id, let campo { modelo.campoDestino = DestinoCampo(id: id, campo: campo) }
        if let id { modelo.settingsTargetID = id }
        if let pagina { modelo.paginaDestino = pagina }
        NSApp.activate(ignoringOtherApps: true)
        accion?()
    }
}
