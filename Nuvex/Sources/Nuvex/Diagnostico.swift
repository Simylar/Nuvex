import AppKit
import NuvexControl
import SwiftUI

/// Lo que la app puede hacer ante una comprobación fallida. Cada caso es una
/// reparación concreta o el lugar exacto donde la persona completa un dato.
enum ReparacionDiagnostico: Equatable {
    /// Vuelve a apuntar el comando a esta copia (sin tocar permisos).
    case repararComando
    case instalarComando
    /// Un archivo ajeno: Nuvex nunca lo reemplaza, solo lo muestra.
    case mostrarComando
    case prepararAyudante
    case comprobarEstado
    /// Prepara la habilidad y el acceso de un asistente detectado.
    case prepararIntegracion(String)
    case confirmacionInicial
    /// El único diálogo de macOS que autoriza la clave de las contraseñas.
    case permitirContrasenas
    case abrirConexion(String)
    case abrirItemsInicio

    var titulo: String {
        switch self {
        case .repararComando: return "Reparar comando"
        case .instalarComando: return "Instalar comando"
        case .mostrarComando: return "Mostrar en Finder"
        case .prepararAyudante: return "Preparar ayudante…"
        case .comprobarEstado: return "Comprobar"
        case .prepararIntegracion: return "Preparar"
        case .confirmacionInicial: return "Confirmar uso…"
        case .permitirContrasenas: return "Permitir…"
        case .abrirConexion: return "Abrir conexión"
        case .abrirItemsInicio: return "Abrir Ajustes del Sistema…"
        }
    }
}

struct EntradaDiagnostico: Identifiable, Equatable {
    let comprobacion: Comprobacion
    let reparacion: ReparacionDiagnostico?
    var id: String { comprobacion.nombre }

    static func == (a: EntradaDiagnostico, b: EntradaDiagnostico) -> Bool {
        a.comprobacion.nombre == b.comprobacion.nombre && a.comprobacion.ok == b.comprobacion.ok
            && a.comprobacion.detalle == b.comprobacion.detalle && a.reparacion == b.reparacion
    }

    /// «Área · Nombre» se muestra como nombre con el área debajo.
    var area: String? {
        let partes = comprobacion.nombre.components(separatedBy: " · ")
        return partes.count > 1 ? partes[0] : nil
    }

    var nombre: String {
        let partes = comprobacion.nombre.components(separatedBy: " · ")
        return partes.count > 1 ? partes.dropFirst().joined(separator: " · ") : comprobacion.nombre
    }
}

/// Diagnóstico local compartido por Automatización y General › Diagnóstico.
/// Consulta archivos y servicios locales; nunca conecta una VPN ni pide permisos.
@MainActor
enum DiagnosticoLocal {
    static func comprobar(_ modelo: VPNModel) async -> [EntradaDiagnostico] {
        if ModoDemostracion.activo { return muestra() }
        // El permiso de las contraseñas cambia tras cada actualización: se
        // comprueba al momento, sin mostrar ningún diálogo.
        await SaludNuvex.shared.refrescarAlmacen()
        await SaludNuvex.shared.refrescarAccesos(modelo)
        let base = modelo.control?.entradasDiagnostico() ?? [EntradaDiagnostico(
            comprobacion: Comprobacion(nombre: "Automatización · Control remoto", ok: false,
                                       detalle: "El servicio de automatización todavía no está disponible"),
            reparacion: nil)]
        var extras = [await IntegracionAsistentes.entradaComando()]
        extras += IntegracionAsistentes.destinos.compactMap(IntegracionAsistentes.entradaHabilidad)
        extras += IntegracionAsistentes.destinos.compactMap(IntegracionAsistentes.entradaAutorizacion)
        let pendienteInicio = InicioDeSesion.requiereAprobacion
        // Abrir al iniciar sesión es opcional: solo falla si macOS espera tu aprobación.
        extras.append(EntradaDiagnostico(
            comprobacion: Comprobacion(nombre: "Abrir al iniciar sesión", ok: !pendienteInicio,
                                       detalle: InicioDeSesion.activo ? "Activado"
                                           : pendienteInicio ? "Pendiente de tu aprobación en Ajustes del Sistema" : "Desactivado"),
            reparacion: pendienteInicio ? .abrirItemsInicio : nil))
        let etiquetadas = zip(ControlRemoto.porAreas(extras.map { (.automatizacion, $0.comprobacion) }), extras).map {
            EntradaDiagnostico(comprobacion: $0, reparacion: $1.reparacion)
        }
        return ordenar(base + etiquetadas)
    }

    #if DEBUG
    /// Muestras: el caso del comando que apunta a otra copia y lo correcto desplegado.
    static var muestraConProblema = false
    static var muestraCorrectasAbiertas = false
    #endif

    /// Datos de ejemplo de las muestras de depuración y la guía de estilo.
    static func muestra() -> [EntradaDiagnostico] {
        var problema = false
        #if DEBUG
        problema = muestraConProblema
        #endif
        func entrada(_ nombre: String, _ detalle: String, ok: Bool = true,
                     _ reparacion: ReparacionDiagnostico? = nil) -> EntradaDiagnostico {
            EntradaDiagnostico(comprobacion: Comprobacion(nombre: nombre, ok: ok, detalle: detalle), reparacion: reparacion)
        }
        return [
            entrada("Red · Ayudante de red", "Al día"),
            entrada("Conexiones · «Oficina»", "Configurada localmente · código por correo · servidor y credenciales no probados"),
            entrada("Conexiones · «Norte»", "Configurada localmente · código a mano si lo pide · servidor y credenciales no probados"),
            entrada("Contraseñas · Confirmación inicial con Touch ID", "Sin confirmación pendiente"),
            entrada("Automatización · Control remoto", "Disponible"),
            entrada("Automatización · Permiso para asistentes", "Conectan sin preguntar"),
            problema
                ? entrada("Automatización · Comando nuvex", "Usa otra copia de Nuvex. Repararlo no cambia los permisos de los asistentes.",
                          ok: false, .repararComando)
                : entrada("Automatización · Comando nuvex", "Instalado y comunicado con esta copia de Nuvex"),
            entrada("Automatización · Habilidad para Claude Code", "Instalada"),
            entrada("Automatización · Habilidad para Codex", "Instalada"),
            entrada("Automatización · Abrir al iniciar sesión", "Activado"),
            entrada("App · Nuvex", "Versión 4.0"),
            entrada("App · Firma de la app", "Estable"),
        ]
    }

    /// Por área, conservando el orden dentro de cada una.
    static func ordenar(_ lista: [EntradaDiagnostico]) -> [EntradaDiagnostico] {
        func indice(_ entrada: EntradaDiagnostico) -> Int {
            ControlRemoto.AreaDiagnostico.allCases.firstIndex { entrada.comprobacion.nombre.hasPrefix($0.rawValue + " · ") }
                ?? ControlRemoto.AreaDiagnostico.allCases.count
        }
        return lista.enumerated().sorted { (indice($0.element), $0.offset) < (indice($1.element), $1.offset) }.map(\.element)
    }

    /// Ejecuta la reparación y devuelve el error que debe ver la persona, si lo hay.
    static func reparar(_ reparacion: ReparacionDiagnostico, modelo: VPNModel) async -> String? {
        switch reparacion {
        case .repararComando, .instalarComando:
            do { try IntegracionAsistentes.instalarComando(); return nil }
            catch { return "No se pudo reparar el comando: \(error.localizedDescription)" }
        case .mostrarComando:
            NSWorkspace.shared.activateFileViewerSelecting([IntegracionAsistentes.enlace])
            return nil
        case .prepararAyudante:
            // Espera al resultado: mientras macOS pide la autorización, quien
            // llama mantiene bloqueadas las demás acciones con diálogo.
            let paso = await withCheckedContinuation { continuacion in
                modelo.instalarAyudante(alTerminar: { continuacion.resume(returning: $0) })
            }
            switch paso {
            case .pendiente(let texto), .fallo(let texto): return texto
            case .hecho, .enCurso, .noAplica: return nil
            }
        case .comprobarEstado:
            modelo.refrescar()
            return nil
        case .prepararIntegracion(let id):
            let pendientes = PreparacionAutomatizacion.ejecutar(IntegracionAsistentes.componentes(), solo: ["acceso.\(id)"])
                .filter(\.estado.pendiente)
            return pendientes.isEmpty ? nil : "Quedó pendiente: \(pendientes.map(\.nombre).joined(separator: ", "))."
        case .confirmacionInicial:
            do {
                try await VPNModel.confirmarUsoInicial(razon: "Confirmar el uso de las contraseñas guardadas en Nuvex")
                return nil
            } catch { return error.localizedDescription }
        case .permitirContrasenas:
            await SaludNuvex.shared.permitir(modelo)
            return SaludNuvex.shared.errorPermiso
        case .abrirConexion(let id):
            AperturaAjustes.abrir(modelo, conexion: id)
            return nil
        case .abrirItemsInicio:
            InicioDeSesion.abrirAjustesDelSistema()
            return nil
        }
    }
}

extension PendienteCapacidad.Destino {
    /// Los avisos que se reparan en el sitio, sin cambiar de página.
    var reparacion: ReparacionDiagnostico? {
        switch self {
        case .repararComando: return .repararComando
        case .mostrarComando: return .mostrarComando
        case .prepararAyudante: return .prepararAyudante
        case .comprobarAyudante: return .comprobarEstado
        case .prepararIntegracion(let id): return .prepararIntegracion(id)
        default: return nil
        }
    }
}

/// Las acciones de la cuenta de Google que puede pedir un aviso; muestran su
/// progreso en la página de la cuenta.
@MainActor
enum AccionesCuentaGoogle {
    static func iniciarSesion() {
        OrigenGmail.shared.vincular(intento: CuentaGoogle.shared.iniciarSesion(
            modificarCorreo: Preferencias.shared.ajustes.enviarCorreoPapelera))
    }

    static func recuperar() { CuentaGoogle.shared.recuperarDelLlavero() }
}

extension IntegracionAsistentes {
    /// Por asistente instalado: si está preparado, y cuáles tienen una
    /// habilidad o una regla que Nuvex no gestiona (no se ofrece prepararlos).
    static func estadoAgentes() -> (listos: [String: Bool], ajenos: Set<String>) {
        var listos: [String: Bool] = [:]
        var ajenos: Set<String> = []
        for destino in destinos where estado(destino) != .sinHerramienta {
            let habilidad = estado(destino)
            let acceso = estadoAutorizacion(destino)
            listos[destino.id] = habilidad == .instalada && acceso == .instalada
            if habilidad == .ajena || acceso == .ajena { ajenos.insert(destino.id) }
        }
        return (listos, ajenos)
    }

    static func entradaComando() async -> EntradaDiagnostico {
        let estado = estadoComando()
        let reparacion: ReparacionDiagnostico?
        switch estado {
        case .otraCopia, .huerfano: reparacion = .repararComando
        case .ausente: reparacion = .instalarComando
        case .ajeno: reparacion = .mostrarComando
        case .instalado, .noIncluido: reparacion = nil
        }
        return EntradaDiagnostico(comprobacion: await comprobarComando(), reparacion: reparacion)
    }

    static func descripcion(_ estado: Estado, _ destino: Destino) -> String {
        switch estado {
        case .sinHerramienta: return "\(destino.nombre) no está instalado en esta Mac"
        case .ausente: return "Falta instalarla"
        case .instalada: return "Instalada"
        case .desactualizada: return "Hay una versión más nueva"
        case .ajena: return "Ya existe una habilidad nuvex-vpn que no creó Nuvex; no se modifica"
        }
    }

    static func descripcion(_ estado: AutorizacionAgentes.Estado, _ destino: Destino) -> String {
        switch estado {
        case .noDisponible: return "Instala primero el comando y \(destino.nombre)"
        case .ausente: return "Falta autorizar a \(destino.nombre) para usar el comando"
        case .parcial: return "La autorización está incompleta o es de otra versión"
        case .instalada: return "Puede conectar y desconectar con el comando de Nuvex"
        case .ajena: return "Su configuración no se puede modificar con seguridad"
        }
    }

    static func entradaHabilidad(_ destino: Destino) -> EntradaDiagnostico? {
        let estado = estado(destino)
        guard estado != .sinHerramienta else { return nil }
        return EntradaDiagnostico(
            comprobacion: Comprobacion(nombre: "Habilidad para \(destino.nombre)", ok: estado == .instalada,
                                       detalle: descripcion(estado, destino)),
            reparacion: estado == .ausente || estado == .desactualizada ? .prepararIntegracion(destino.id) : nil)
    }

    static func entradaAutorizacion(_ destino: Destino) -> EntradaDiagnostico? {
        let estado = estadoAutorizacion(destino)
        guard estado != .noDisponible else { return nil }
        return EntradaDiagnostico(
            comprobacion: Comprobacion(nombre: "Acceso de \(destino.nombre) al comando", ok: estado == .instalada,
                                       detalle: descripcion(estado, destino)),
            reparacion: estado == .ausente || estado == .parcial ? .prepararIntegracion(destino.id) : nil)
    }
}

// MARK: - Vista

/// Primero lo que necesita atención, cada fallo con su reparación; lo correcto,
/// resumido y plegado. Va dentro de una `Section` de un formulario.
struct ListaDiagnostico: View {
    @ObservedObject var modelo: VPNModel
    /// Se vuelve a comprobar al cambiar esta marca (por ejemplo, tras otra acción).
    var revision: Int = 0
    /// Tras una reparación, para que la página actualice su propio estado.
    var alReparar: () -> Void = {}
    @State private var entradas: [EntradaDiagnostico]?
    @State private var comprobando = false
    @State private var reparando = false
    @State private var error: String?
    @State private var correctasAbiertas = false

    private var problemas: [EntradaDiagnostico] { entradas?.filter { !$0.comprobacion.ok } ?? [] }
    private var correctas: [EntradaDiagnostico] { entradas?.filter(\.comprobacion.ok) ?? [] }

    var body: some View {
        Group {
            if entradas == nil {
                HStack(spacing: Espacio.s) {
                    ProgressView().controlSize(.small)
                    Text("Comprobando…").foregroundStyle(Paleta.textoSecundario)
                }
            } else if problemas.isEmpty {
                FilaDiagnostico(ok: true, titulo: "Todo funciona", subtitulo: nil) {
                    Text("Comprobado hace un momento").font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                }
            }
            ForEach(Array(problemas.enumerated()), id: \.element.id) { indice, entrada in
                FilaDiagnostico(ok: false, titulo: entrada.nombre, subtitulo: entrada.comprobacion.detalle) {
                    if let reparacion = entrada.reparacion {
                        // Una acción principal por pantalla: la del primer problema.
                        Button(reparacion.titulo) { reparar(reparacion) }
                            .estiloBoton(indice == 0 ? .principal : .secundario)
                            .disabled(reparando || comprobando || bloqueada(reparacion))
                            .accessibilityLabel("\(reparacion.titulo.replacingOccurrences(of: "…", with: "")): \(entrada.nombre)")
                    }
                }
            }
            if let error {
                Text(error).font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !correctas.isEmpty {
                Desplegable(correctas.count == 1 ? "1 comprobación correcta" : "\(correctas.count) comprobaciones correctas",
                            abierto: $correctasAbiertas) {
                    ForEach(correctas) { entrada in
                        FilaDiagnostico(ok: true, titulo: entrada.nombre, subtitulo: entrada.area) {
                            Text(entrada.comprobacion.detalle)
                                .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 260, alignment: .trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            HStack {
                Text("No intenta conectar ninguna VPN.").font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                Spacer()
                Button { Task { await comprobar() } } label: {
                    if comprobando { ProgressView().controlSize(.small) } else { Text("Volver a comprobar") }
                }
                .disabled(comprobando || reparando)
            }
        }
        .task(id: revision) { await comprobar() }
        // Las reparaciones del ayudante y del estado terminan en el modelo.
        .onChange(of: modelo.instalandoAyudante) { _, instalando in
            if !instalando { Task { await comprobar() } }
        }
        .onChange(of: modelo.errorConsulta == nil) { _, _ in Task { await comprobar() } }
        .onChange(of: modelo.ayudanteListo) { _, _ in Task { await comprobar() } }
    }

    private func bloqueada(_ reparacion: ReparacionDiagnostico) -> Bool {
        reparacion == .prepararAyudante && (modelo.instalandoAyudante || modelo.guardandoConfiguracion)
    }

    private func comprobar() async {
        guard !comprobando else { return }
        comprobando = true
        defer { comprobando = false }
        entradas = await DiagnosticoLocal.comprobar(modelo)
        #if DEBUG
        if ModoDemostracion.activo && DiagnosticoLocal.muestraCorrectasAbiertas { correctasAbiertas = true }
        #endif
    }

    private func reparar(_ reparacion: ReparacionDiagnostico) {
        reparando = true
        error = nil
        Task {
            error = await DiagnosticoLocal.reparar(reparacion, modelo: modelo)
            reparando = false
            alReparar()
            await comprobar()
        }
    }
}

/// Icono, nombre (y una línea debajo) y, a la derecha, el estado o el botón.
private struct FilaDiagnostico<Accesorio: View>: View {
    let ok: Bool
    let titulo: String
    let subtitulo: String?
    @ViewBuilder let accesorio: Accesorio

    var body: some View {
        HStack(alignment: .center, spacing: Espacio.m) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Paleta.exito : Paleta.aviso)
                .frame(width: 18)
                .accessibilityLabel(ok ? "Correcto" : "Necesita atención")
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text(titulo)
                if let subtitulo {
                    Text(subtitulo).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: Espacio.m)
            accesorio
        }
        .padding(.vertical, Espacio.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
