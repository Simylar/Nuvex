import AppKit
import SwiftUI

/// Etiqueta de la barra de menús: el icono Hexa del estado actual y su
/// descripción para VoiceOver.
struct EtiquetaBarra: View {
    @ObservedObject var modelo: VPNModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    @Environment(\.colorScheme) private var apariencia
    @State private var fotograma = 0

    private enum Animacion: Equatable { case ninguna, conectando, desconectando }

    /// Prioridad: atención, código, desconectando, conectando, varias,
    /// conectada y sin conexión.
    private var animacion: Animacion {
        if modelo.requiereAtencion || !modelo.esperandoCodigo.isEmpty { return .ninguna }
        if !modelo.desconectando.isEmpty { return .desconectando }
        if modelo.hayConectando { return .conectando }
        return .ninguna
    }

    private var estado: IconoBarra.Estado {
        if modelo.requiereAtencion { return .atencion }
        if !modelo.esperandoCodigo.isEmpty { return .esperandoCodigo }
        // Con Reducir movimiento se ve un fotograma fijo de cada animación.
        if !modelo.desconectando.isEmpty { return .desconectando(reducirMovimiento ? 0 : fotograma) }
        if modelo.hayConectando { return .conectando(reducirMovimiento ? 0 : fotograma) }
        // Un conteo de una consulta fallida no está confirmado: sin cifra.
        if modelo.conectadas > 1 && modelo.errorConsulta == nil { return .varias(modelo.conectadas) }
        return modelo.conectadas > 0 ? .conectado : .desconectado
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
        Image(nsImage: IconoBarra.imagen(estado, oscuro: apariencia == .dark))
            .renderingMode(estado.tieneColor ? .original : .template)
            .onAppear { AperturaAjustes.accion = openSettings }
            // Un solo temporizador, cancelado al terminar o con Reducir movimiento.
            .task(id: reducirMovimiento ? .ninguna : animacion) {
                let actual = reducirMovimiento ? Animacion.ninguna : animacion
                guard actual != .ninguna else { fotograma = 0; return }
                fotograma = 0
                let (intervalo, total) = actual == .conectando
                    ? (IconoBarra.intervaloConectando, IconoBarra.fotogramasConectando)
                    : (IconoBarra.intervaloDesconectando, IconoBarra.fotogramasDesconectando)
                while !Task.isCancelled {
                    try? await Task.sleep(for: intervalo)
                    fotograma = (fotograma + 1) % total
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(descripcion + (modelo.requiereAtencion ? ", requiere atención" : ""))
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
