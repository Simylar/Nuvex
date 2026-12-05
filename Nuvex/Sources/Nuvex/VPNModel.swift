import AppKit
import Combine
import SwiftUI

/// Estado de las conexiones para la interfaz, Terminal y los asistentes.
///
/// Este archivo guarda el estado publicado y el arranque. Las operaciones
/// viven en extensiones, una por tarea: `VPNModel+Estado` (consulta y
/// vigencia), `+Conexion`, `+Detencion` (cancelar y desconectar),
/// `+Recuperacion`, `+Codigo` (Gmail y la ventana del código), `+Ayudante`,
/// `+Configuracion` (carga y guardado) y `+Avisos`. Solo el modelo y esas
/// extensiones modifican su estado interno; `tests/test_modelo_encapsulado.sh`
/// lo vigila.
@MainActor
final class VPNModel: ObservableObject {
    @Published var vpns: [VPNStatus] = []
    @Published var profiles: [VPNProfile] = []
    @Published var passwordStatuses: [String: PasswordStatus] = [:]
    @Published var estados: [String: EstadoUI] = [:] { didSet { programarAnuncios() } }
    /// Error de la última operación que no pertenece a una fila. Cambiarlo
    /// directamente retira la acción anterior; `avisar` fija ambos.
    @Published var ultimoError: String? { didSet { if !fijandoAviso { accionAviso = nil } } }
    /// Lo que resuelve `ultimoError`, si Nuvex lo sabe.
    @Published var accionAviso: AccionAviso?
    var fijandoAviso = false
    /// Conexiones cuyo estado dudoso se está volviendo a consultar.
    var comprobandoEstados: Set<String> = []
    /// Intentos de conexión iniciados por conexión: una consulta de un fallo
    /// anterior no puede resolver el de un intento posterior.
    var intentosIniciados: [String: Int] = [:]
    @Published var errorConsulta: String? {
        didSet {
            if errorConsulta == nil { sinComprobarDesde = nil }
            else if oldValue == nil { sinComprobarDesde = Date() }
        }
    }
    /// Desde cuándo falla la consulta del estado: el icono no avisa de un
    /// fallo pasajero, solo del que dura más de `graciaSinComprobar`.
    @Published private(set) var sinComprobarDesde: Date?
    static let graciaSinComprobar: TimeInterval = 60
    /// Motivo de la última consulta fallida; distingue un ayudante que no
    /// responde (hay que prepararlo) de un fallo transitorio (basta reintentar).
    @Published var falloConsulta: ConsultaEstadoMotor.Fallo?
    /// Destino para el que se escribió cada contraseña guardada.
    @Published var vinculos: [String: IdentidadCredencial] = [:]
    /// Consultas de estado terminadas, válidas o fallidas. Permite esperar una
    /// respuesta nueva en lugar de usar la última conocida.
    @Published var consultasTerminadas = 0
    /// VPN que se cayeron sin que el usuario lo pidiera, con la hora del aviso.
    var desconexiones: [String: Date] { caidas.desconexiones }
    /// Ausencias, caídas y desconexiones pedidas (dominio puro).
    @Published var caidas = SeguimientoCaidas()
    @Published var mensajeAyudante: String?
    @Published var instalandoAyudante = false
    @Published var guardandoConfiguracion = false
    @Published var mensajeConfiguracion: String?
    /// Resultado del último guardado, paso a paso.
    @Published var resumenGuardado: ResumenGuardado?
    @Published var settingsTargetID: String?
    /// Página de Ajustes que debe mostrarse al abrir la ventana.
    @Published var paginaDestino: PaginaAjustes?
    /// Campo que debe quedar enfocado al abrir la conexión (Completar…, Contraseña…).
    @Published var campoDestino: DestinoCampo?
    @Published var configuracionCargada = false
    @Published var cargandoConfiguracion = false
    @Published var errorCargaConfiguracion: String?
    @Published var desconectando: Set<String> = []
    /// Desconexiones que no terminaron en `plazoDesconexion` o cuyo resultado
    /// no se pudo confirmar: la fila ofrece Reintentar y el icono avisa.
    @Published var desconexionesAtascadas: Set<String> = []
    /// Un asistente conectó o desconectó cada VPN (ver `Autoria`).
    @Published var autorias: [String: Autoria] = [:]
    /// Última vez que despertó la Mac (lo fija `CicloVidaMac`).
    var ultimoDespertar: Date?
    /// Una caída confirmada en este plazo tras despertar se atribuye a la suspensión.
    static let ventanaDespertar: TimeInterval = 180
    /// Caídas ya anotadas en el registro, con su hora.
    var caidasAnotadas: [String: Date] = [:]
    /// Desconectar tarda unos 2 s; 10 s es cinco veces la más lenta medida.
    var plazoDesconexion: TimeInterval = 10
    /// Intento vigente de cada desconexión: un reintento deja sin efecto el
    /// resultado fallido de uno anterior.
    var intentosDesconexion: [String: Int] = [:]
    /// Numeración única de desconexiones: un plazo pendiente de una ya
    /// terminada nunca reconoce a la siguiente.
    var contadorDesconexiones = 0
    /// Origen (Codex, Claude Code) de cada intento remoto: se anota como
    /// autoría cuando ese intento confirma el túnel, espere o no el cliente.
    var autoriasPendientes: [String: String] = [:]
    @Published var recuperando: Set<String> = []
    var recuperacion = RecuperacionConexion()
    var redDisponible = false
    let permiteRecuperacion: @MainActor () -> Bool
    let notificarDesconexion: @MainActor (VPNStatus, Date) -> Void
    /// Los datos los guardó una versión más nueva de Nuvex: no se modifican.
    @Published var datosMasNuevos = false
    private(set) var actualizaciones: Actualizaciones?
    private(set) var chequeo: ChequeoActualizacion?
    private(set) var control: ControlRemoto?
    private var cicloVida: CicloVidaMac?
    /// Dónde se recuerda qué pidió cada servidor. Las pruebas usan otro archivo.
    lazy var memoriaCodigo: Preferencias = .shared
    /// Intentos que terminaron bien sin pedir código: se aprende «sin código»
    /// solo cuando una consulta confirma el túnel de ese mismo intento.
    var sinCodigoPorConfirmar: [String: Date] = [:]
    /// Intentos cuyo código salió de Gmail y esperan ver el túnel para
    /// recordar la lectura (con los segundos que tardó el correo).
    var lecturaPorConfirmar: [String: (intento: Date, segundos: Int?)] = [:]
    /// Resultados de los inicios de sesión de Google lanzados desde la ventana del código.
    var desenlacesGoogle: AnyCancellable?
    var iniciosGoogle: AnyCancellable?
    var ofertasGmail: AnyCancellable?
    var cuentaGmailConectada: AnyCancellable?
    #if DEBUG
    /// Modelo con datos de ejemplo para capturas: no consulta el motor.
    var esMuestra = false

    func confirmarConfiguracionDeMuestra() { configuracionCargada = true }

    func usarActualizacionesDeMuestra(_ actualizaciones: Actualizaciones) {
        self.actualizaciones = actualizaciones
    }
    #endif

    var timer: Timer?
    /// Guardados de perfiles iniciados en esta sesión: la exportación comprueba
    /// que ninguno empezó mientras leía el Llavero.
    var guardadosIniciados = 0
    /// Contraseñas guardadas en esta sesión cuyo vínculo no se pudo registrar.
    /// Hasta registrarlo se tratan como de destino desconocido (igual que en
    /// disco); se reintenta al cargar o guardar sin volver a pedirlas.
    var vinculosPorRegistrar: [String: IdentidadCredencial] = [:]
    var refrescando = false
    /// Tras un cambio de red o despertar, hasta recibir una respuesta válida de
    /// la generación vigente: el estado anterior no se presenta como actual.
    @Published var reconciliando = false
    /// La comprobación solo se muestra si tarda. Desconectar una VPN cambia la
    /// red y obliga a consultar todas; en el caso normal la respuesta llega en
    /// un momento y las demás filas conservan su último estado confirmado y sus
    /// botones, sin parpadear. La recuperación y Terminal siguen esperando a
    /// la consulta vigente (`reconciliando`).
    @Published var comprobacionVisible = false
    var esperaComprobacionVisible: TimeInterval = 3
    var episodioReconciliacion = 0
    var reconciliacionProgramada = false
    var consultasIniciadas = 0
    /// Número de la última consulta vigente aplicada (válida o fallida).
    var consultaAplicada = 0
    /// Terminal espera una respuesta iniciada después de su petición.
    var siguienteConsulta: Int { consultasIniciadas &+ 1 }
    /// Descarta una consulta iniciada antes de confirmar una desconexión.
    var revisionEstado = 0
    /// Si se pidió otra consulta mientras había una en curso, se ejecuta en
    /// cuanto termine. Es importante al confirmar un túnel recién establecido.
    var refrescoPendiente = false
    /// Cambia al despertar o al cambiar la red. Una recuperación solo se programa
    /// con una consulta válida iniciada después del último cambio.
    var generacionRed = 0
    var generacionConsultada = 0
    var generacionRecuperacion: [String: Int] = [:]
    var faltas: [String: Int] { caidas.faltas }
    var conexionPendiente: String?
    var usosCorreo: [String: UsoCorreoGmail] = [:]
    /// Reconexiones pedidas desde el aviso: si fallan, el aviso lo dice.
    var reconexionesDesdeAviso: Set<String> = []
    /// Cuándo empezó cada intento de conexión en curso, para mostrar el avance.
    @Published var inicioConexion: [String: Date] = [:]
    /// Conexiones que esperan el código de verificación.
    @Published var esperandoCodigo: Set<String> = [] { didSet { programarAnuncios() } }
    var estadosAnunciados: [String: EstadoEfectivo] = [:]
    var anunciosProgramados = false
    /// Intentos que la persona canceló (hasta el siguiente intento).
    var canceladas: Set<String> = []
    /// Cancelaciones pedidas cuya detención no se pudo confirmar (hasta el
    /// siguiente intento). Si el túnel sigue activo, la fila lo muestra
    /// conectado y el aviso explica que la cancelación no surtió efecto.
    var cancelacionesSinConfirmar: Set<String> = []
    /// Cancelaciones pedidas cuyo resultado aún no llegó. Mientras tanto, un
    /// túnel que aparezca activo no es un éxito de la solicitud.
    var cancelando: Set<String> = []

    /// Modelo vacío sin consultar el motor; permite muestras y pruebas aisladas.
    init(sinArrancar: Void, permiteRecuperacion: @escaping @MainActor () -> Bool = {
        EntornoNuvex.defaults.bool(forKey: "reconectarAutomaticamente") && !SecurityPreferences.needsInitialConfirmation()
    }, notificarDesconexion: @escaping @MainActor (VPNStatus, Date) -> Void = { vpn, fecha in
        if EntornoNuvex.defaults.object(forKey: "avisarDesconexion") as? Bool ?? true {
            VPNNotifications.shared.disconnected(id: vpn.id, name: vpn.name, fecha: fecha)
        }
    }) {
        self.permiteRecuperacion = permiteRecuperacion
        self.notificarDesconexion = notificarDesconexion
    }

    convenience init() {
        self.init(sinArrancar: ())
        // Escribir en una tubería cuyo lector terminó no debe cerrar la app.
        signal(SIGPIPE, SIG_IGN)
        // Antes de leer nada: copia de seguridad y migraciones de esta versión.
        let migracion = Migraciones.ejecutar()
        _ = Preferencias.shared
        chequeo = ChequeoActualizacion(migracion: migracion)
        actualizaciones = Actualizaciones(modelo: self)
        SecurityPreferences.migrate()
        do {
            try IntegracionAsistentes.actualizarGestionados()
        } catch {
            Log.escribir("automatizacion estado=actualizacion_fallida")
        }
        if Preferencias.shared.ajustes.politicaAsistentes != .noPermitir {
            IntegracionAsistentes.repararSiQuedoHuerfano()
        }
        VPNNotifications.shared.reconnect = { [weak self] id in
            Task { @MainActor in self?.reconectarDesdeAviso(id) }
        }
        VPNNotifications.shared.ignorar = { [weak self] id in
            Task { @MainActor in self?.descartarAviso(id) }
        }
        VPNNotifications.shared.abrirAjustes = { [weak self] id in
            Task { @MainActor in
                guard let self else { return }
                self.abrirCorreccion(id)
            }
        }
        VPNNotifications.shared.prepararAyudante = { [weak self] in
            Task { @MainActor in self?.instalarAyudante() }
        }
        VPNNotifications.shared.abrirAyudante = { [weak self] in
            Task { @MainActor in if let self { AperturaAjustes.abrir(self, pagina: .ayudante) } }
        }
        VPNNotifications.shared.abrirActualizacion = { [weak self] in
            Task { @MainActor in self?.actualizaciones?.mostrar() }
        }
        VPNNotifications.shared.start()
        enlazarCodigoConGmail()
        let control = ControlRemoto(modelo: self)
        control.iniciar()
        self.control = control
        let cicloVida = CicloVidaMac(modelo: self)
        cicloVida.iniciar()
        self.cicloVida = cicloVida
        AppActual.registrar(self)
        // Al salir se retira el socket; si la app termina de golpe, el
        // siguiente arranque lo reemplaza.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cicloVida?.detener()
                self?.control?.detener()
            }
        }
    }

    // MARK: Muestras

    #if DEBUG
    func usarVinculosDeMuestra(_ vinculos: [String: IdentidadCredencial]) { self.vinculos = vinculos }
    /// Simula una cancelación cuyo resultado aún no llegó, sin ejecutar `stop`.
    func marcarCancelacionEnCurso(_ id: String, conDetencion: Bool = false) {
        cancelando.insert(id)
        if conDetencion { desconectando.insert(id) }
    }
    func simularCaida(_ id: String, fecha: Date = Date(), alSuspender: Bool = false) {
        caidas.simularCaida(id, fecha: fecha, alSuspender: alSuspender)
    }
    func marcarDesconectandoDeMuestra(_ id: String, _ activo: Bool) {
        if activo { desconectando.insert(id) } else { desconectando.remove(id) }
    }
    func marcarDesconexionAtascadaDeMuestra(_ id: String) { desconexionesAtascadas.insert(id) }
    /// Una consulta fallida que empezó en `desde`.
    func simularSinComprobar(desde: Date, ayudante: Bool = false) {
        aplicarConsultaFallida(ayudante ? .ayudanteNoResponde : .respuestaNoValida("Sin respuesta"))
        sinComprobarDesde = desde
    }
    #endif
}
