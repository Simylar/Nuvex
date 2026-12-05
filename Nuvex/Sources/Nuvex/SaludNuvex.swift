import Foundation
import Security
import SwiftUI

/// Comprobaciones que alimentan el estado de salud. Se hacen fuera del hilo
/// principal y sin pedir permisos: consultar nunca abre un diálogo de macOS.
@MainActor
final class SaludNuvex: ObservableObject {
    static let shared = SaludNuvex()

    @Published private(set) var requierePermiso = false
    @Published private(set) var almacenIlegible = false
    @Published private(set) var accesos: [String: AccesoLlavero] = [:]
    @Published private(set) var comando: ResumenAutomatizacion.Comando?
    @Published private(set) var agentes: [String: Bool] = [:]
    @Published private(set) var agentesAjenos: Set<String> = []
    @Published private(set) var permitiendo = false
    /// Hay una comprobación interactiva en curso (permiso, contraseña o
    /// confirmación): otra pulsación no abre un segundo diálogo.
    @Published private(set) var resolviendo = false
    var ocupado: Bool { permitiendo || resolviendo }
    @Published private(set) var errorPermiso: String?
    private var revision = UUID()
    /// Compartida por todo lo que publica `accesos`: una comprobación que
    /// termina después de otra más reciente (o de un permiso concedido) no
    /// pisa su resultado.
    private var generacionAccesos = 0
    /// Solo publica la consulta del almacén más reciente: una anterior que
    /// termine tarde no puede restaurar un permiso ya concedido.
    private var generacionAlmacen = 0
    private var observador: NSObjectProtocol?

    private init() {
        observador = NotificationCenter.default.addObserver(
            forName: AlmacenSecretos.cambioDisponibilidad, object: nil, queue: .main) { _ in
            Task { @MainActor in await SaludNuvex.shared.refrescarAlmacen() }
        }
    }
    #if DEBUG
    /// Muestras de depuración: fija el estado del almacén sin consultarlo.
    private var simulado = false
    func simular(requierePermiso: Bool) {
        simulado = true
        self.requierePermiso = requierePermiso
        almacenIlegible = false
    }
    #endif

    /// Solo el almacén: es barato y lo usa la barra de menús al abrirse.
    func refrescarAlmacen() async {
        #if DEBUG
        if simulado { return }
        #endif
        generacionAlmacen += 1
        let actual = generacionAlmacen
        let (permiso, ilegible) = await Task.detached(priority: .utility) {
            (AlmacenSecretos.compartido.requierePermiso, AlmacenSecretos.compartido.ilegible)
        }.value
        guard actual == generacionAlmacen else { return }
        requierePermiso = permiso
        almacenIlegible = ilegible
    }

    /// Acceso sin interacción a la contraseña de cada conexión, también las
    /// que siguen en el Llavero de 3.x. No repara nada ni muestra diálogos:
    /// lo usa el diagnóstico.
    func refrescarAccesos(_ modelo: VPNModel) async {
        #if DEBUG
        if simulado || modelo.esMuestra { return }
        #endif
        generacionAccesos += 1
        let generacion = generacionAccesos
        let perfiles = modelo.profiles
        let comprobados = await Task.detached(priority: .utility) {
            Dictionary(uniqueKeysWithValues: perfiles.map { perfil in
                (perfil.id, AccesoLlavero.comprobar(servicio: "nuvex.\(perfil.id)", cuenta: perfil.username))
            })
        }.value
        guard generacion == generacionAccesos, perfiles == modelo.profiles else { return }
        accesos = comprobados
    }

    func refrescar(_ modelo: VPNModel) async {
        #if DEBUG
        if modelo.esMuestra {
            accesos = Dictionary(uniqueKeysWithValues: modelo.profiles.map { ($0.id, .disponible) })
            comando = .instalado
            agentes = [:]
            return
        }
        #endif
        let actual = UUID()
        revision = actual
        generacionAccesos += 1
        let generacion = generacionAccesos
        await refrescarAlmacen()
        let perfiles = modelo.profiles
        let reparar = Preferencias.shared.ajustes.politicaAsistentes != .noPermitir
        let (comando, integraciones, comprobados) = await Task.detached(priority: .utility) {
            if reparar { IntegracionAsistentes.repararSiQuedoHuerfano() }
            let comando = IntegracionAsistentes.estadoComando().resumen
            let integraciones = IntegracionAsistentes.estadoAgentes()
            let accesos = Dictionary(uniqueKeysWithValues: perfiles.map { perfil in
                (perfil.id, AccesoLlavero.comprobar(servicio: "nuvex.\(perfil.id)", cuenta: perfil.username))
            })
            return (comando, integraciones, accesos)
        }.value
        guard revision == actual, perfiles == modelo.profiles else { return }
        self.comando = comando
        agentes = integraciones.listos
        agentesAjenos = integraciones.ajenos
        // Una lectura que otra más reciente o un permiso concedido dejaron
        // atrás no publica accesos ni retira el aviso del Llavero.
        guard generacion == generacionAccesos else { return }
        accesos = comprobados
        modelo.chequeo?.confirmarAccesosLlavero(perfiles: perfiles, accesos: comprobados,
                                               configuracionCargada: modelo.configuracionCargada)
    }

    func estado(_ modelo: VPNModel, preferencias: Preferencias = .shared, cuenta: CuentaGoogle = .shared) -> EstadoSalud {
        let confirmar = EntornoNuvex.defaults.object(forKey: SecurityPreferences.confirmationKey) as? Bool ?? true
        let autorizado = EntornoNuvex.defaults.bool(forKey: SecurityPreferences.authorizedKey)
        let politica = preferencias.ajustes.politicaAsistentes
        let pendientes = EstadoCapacidades(
            perfiles: modelo.profiles,
            ayudanteListo: modelo.motivoSinComprobar == .ayudanteNoResponde ? false : modelo.ayudanteListo,
            contrasenas: modelo.passwordStatuses, accesos: accesos, correo: preferencias.ajustes.correo,
            problemaCuenta: cuenta.problemaParaLeerCorreo, confirmacionPendiente: confirmar && !autorizado,
            // Un comando que existe (aunque use otra copia) indica automatización configurada.
            automatizacionSolicitada: politica != .noPermitir
                && (politica == .permitir || comando == .instalado || comando == .otraCopia),
            comando: comando, agentes: agentes, agentesAjenos: agentesAjenos,
            credencialesDeOtroDestino: Set(modelo.profiles.map(\.id).filter { !modelo.credencialVigente($0) })).pendientes
        return EstadoSalud.calcular(almacenIlegible: almacenIlegible, requierePermiso: requierePermiso,
                                    pendientes: pendientes)
    }

    /// Reserva la operación antes de crear la tarea y la libera tras el
    /// refresco. Devuelve false si ya había otra en curso.
    @discardableResult
    func resolver(_ modelo: VPNModel, _ operacion: @escaping @MainActor () async -> Void) -> Bool {
        guard !ocupado else { return false }
        resolviendo = true
        Task {
            await operacion()
            await refrescar(modelo)
            resolviendo = false
        }
        return true
    }

    /// Un único diálogo de macOS para la clave de todas las contraseñas.
    func permitir(_ modelo: VPNModel?) async {
        guard !ocupado else { return }
        permitiendo = true
        errorPermiso = nil
        generacionAlmacen += 1
        generacionAccesos += 1
        let estado = await Task.detached(priority: .userInitiated) {
            AlmacenSecretos.compartido.desbloquear()
        }.value
        permitiendo = false
        if estado == errSecSuccess {
            modelo?.chequeo?.descartarLlavero()
        } else if estado != errSecUserCanceled {
            errorPermiso = "macOS no permitió el acceso a tus contraseñas. Vuelve a intentarlo y elige Permitir."
        }
        if let modelo { await refrescar(modelo) } else { await refrescarAlmacen() }
    }

    /// Aparta el almacén ilegible (sin borrarlo) para volver a guardar las
    /// contraseñas. Solo tras la confirmación de la persona.
    func empezarDeNuevo(_ modelo: VPNModel) async {
        _ = await Task.detached(priority: .userInitiated) { AlmacenSecretos.compartido.apartarIlegible() }.value
        await refrescar(modelo)
        modelo.refrescar()
    }
}

/// Fila de salud de General: un estado y, si hay un problema, su botón.
struct FilaSalud: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject var salud: SaludNuvex
    let resolver: (PendienteCapacidad.Destino) -> Void
    @State private var confirmarInicio = false

    var body: some View {
        let estado = salud.estado(modelo)
        VStack(alignment: .leading, spacing: Espacio.s) {
            HStack(spacing: Espacio.l) {
                Image(systemName: estado.listo ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(estado.listo ? Paleta.exitoTexto : Paleta.avisoTexto)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Espacio.xxs) {
                    Text(estado.problema?.titulo ?? EstadoSalud.tituloListo).fontWeight(.semibold)
                    Text(estado.problema?.detalle ?? EstadoSalud.detalleListo)
                        .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Espacio.m)
                if let problema = estado.problema {
                    Button(problema.boton) { actuar(problema.accion) }
                        .estiloBoton(.principal)
                        .disabled(salud.ocupado)
                }
            }
            .accessibilityElement(children: .combine)
            if let error = salud.errorPermiso {
                Text(error).font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Espacio.xs)
        .confirmationDialog("¿Empezar de nuevo con tus contraseñas?", isPresented: $confirmarInicio) {
            Button("Empezar de nuevo", role: .destructive) { Task { await salud.empezarDeNuevo(modelo) } }
        } message: {
            Text("Nuvex guardará aparte el archivo que no se puede abrir, sin borrarlo, y tendrás que volver a escribir la contraseña de cada conexión. Tus conexiones se conservan.")
        }
    }

    private func actuar(_ accion: EstadoSalud.Accion) {
        switch accion {
        case .permitirContrasenas: Task { await salud.permitir(modelo) }
        case .empezarDeNuevo: confirmarInicio = true
        case .pendiente(let destino): resolver(destino)
        }
    }
}
