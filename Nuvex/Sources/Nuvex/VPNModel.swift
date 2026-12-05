import AppKit
import Combine
import SwiftUI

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
    @Published private(set) var accionAviso: AccionAviso?
    private var fijandoAviso = false
    /// Conexiones cuyo estado dudoso se está volviendo a consultar.
    private var comprobandoEstados: Set<String> = []
    /// Intentos de conexión iniciados por conexión: una consulta de un fallo
    /// anterior no puede resolver el de un intento posterior.
    private var intentosIniciados: [String: Int] = [:]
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
    @Published private(set) var vinculos: [String: IdentidadCredencial] = [:]
    /// Consultas de estado terminadas, válidas o fallidas. Permite esperar una
    /// respuesta nueva en lugar de usar la última conocida.
    @Published private(set) var consultasTerminadas = 0
    /// VPN que se cayeron sin que el usuario lo pidiera, con la hora del aviso.
    var desconexiones: [String: Date] { caidas.desconexiones }
    /// Ausencias, caídas y desconexiones pedidas (dominio puro).
    @Published private(set) var caidas = SeguimientoCaidas()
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
    @Published private(set) var configuracionCargada = false
    @Published private(set) var cargandoConfiguracion = false
    @Published private(set) var errorCargaConfiguracion: String?
    @Published private(set) var desconectando: Set<String> = []
    /// Desconexiones que no terminaron en `plazoDesconexion` o cuyo resultado
    /// no se pudo confirmar: la fila ofrece Reintentar y el icono avisa.
    @Published private(set) var desconexionesAtascadas: Set<String> = []
    /// Un asistente conectó o desconectó cada VPN (ver `Autoria`).
    @Published private(set) var autorias: [String: Autoria] = [:]
    /// Última vez que despertó la Mac (lo fija `CicloVidaMac`).
    var ultimoDespertar: Date?
    /// Una caída confirmada en este plazo tras despertar se atribuye a la suspensión.
    static let ventanaDespertar: TimeInterval = 180
    /// Caídas ya anotadas en el registro, con su hora.
    private var caidasAnotadas: [String: Date] = [:]
    /// Desconectar tarda unos 2 s; 10 s es cinco veces la más lenta medida.
    var plazoDesconexion: TimeInterval = 10
    /// Intento vigente de cada desconexión: un reintento deja sin efecto el
    /// resultado fallido de uno anterior.
    private var intentosDesconexion: [String: Int] = [:]
    /// Numeración única de desconexiones: un plazo pendiente de una ya
    /// terminada nunca reconoce a la siguiente.
    private var contadorDesconexiones = 0
    /// Origen (Codex, Claude Code) de cada intento remoto: se anota como
    /// autoría cuando ese intento confirma el túnel, espere o no el cliente.
    private var autoriasPendientes: [String: String] = [:]
    @Published private(set) var recuperando: Set<String> = []
    private var recuperacion = RecuperacionConexion()
    private var redDisponible = false
    private let permiteRecuperacion: @MainActor () -> Bool
    private let notificarDesconexion: @MainActor (VPNStatus, Date) -> Void
    /// Los datos los guardó una versión más nueva de Nuvex: no se modifican.
    @Published private(set) var datosMasNuevos = false
    private(set) var actualizaciones: Actualizaciones?
    private(set) var chequeo: ChequeoActualizacion?
    private(set) var control: ControlRemoto?
    private var cicloVida: CicloVidaMac?
    /// Dónde se recuerda qué pidió cada servidor. Las pruebas usan otro archivo.
    lazy var memoriaCodigo: Preferencias = .shared
    /// Intentos que terminaron bien sin pedir código: se aprende «sin código»
    /// solo cuando una consulta confirma el túnel de ese mismo intento.
    private var sinCodigoPorConfirmar: [String: Date] = [:]
    /// Intentos cuyo código salió de Gmail y esperan ver el túnel para
    /// recordar la lectura (con los segundos que tardó el correo).
    private var lecturaPorConfirmar: [String: (intento: Date, segundos: Int?)] = [:]
    /// Resultados de los inicios de sesión de Google lanzados desde la ventana del código.
    private var desenlacesGoogle: AnyCancellable?
    private var iniciosGoogle: AnyCancellable?
    private var ofertasGmail: AnyCancellable?
    private var cuentaGmailConectada: AnyCancellable?
    #if DEBUG
    /// Modelo con datos de ejemplo para capturas: no consulta el motor.
    var esMuestra = false

    func confirmarConfiguracionDeMuestra() { configuracionCargada = true }

    func usarActualizacionesDeMuestra(_ actualizaciones: Actualizaciones) {
        self.actualizaciones = actualizaciones
    }
    #endif

    private var timer: Timer?
    /// Guardados de perfiles iniciados en esta sesión: la exportación comprueba
    /// que ninguno empezó mientras leía el Llavero.
    private(set) var guardadosIniciados = 0
    /// Contraseñas guardadas en esta sesión cuyo vínculo no se pudo registrar.
    /// Hasta registrarlo se tratan como de destino desconocido (igual que en
    /// disco); se reintenta al cargar o guardar sin volver a pedirlas.
    private(set) var vinculosPorRegistrar: [String: IdentidadCredencial] = [:]
    private(set) var refrescando = false
    /// Tras un cambio de red o despertar, hasta recibir una respuesta válida de
    /// la generación vigente: el estado anterior no se presenta como actual.
    @Published private(set) var reconciliando = false
    /// La comprobación solo se muestra si tarda. Desconectar una VPN cambia la
    /// red y obliga a consultar todas; en el caso normal la respuesta llega en
    /// un momento y las demás filas conservan su último estado confirmado y sus
    /// botones, sin parpadear. La recuperación y Terminal siguen esperando a
    /// la consulta vigente (`reconciliando`).
    @Published private(set) var comprobacionVisible = false
    var esperaComprobacionVisible: TimeInterval = 3
    private var episodioReconciliacion = 0
    private var reconciliacionProgramada = false
    private var consultasIniciadas = 0
    /// Número de la última consulta vigente aplicada (válida o fallida).
    private(set) var consultaAplicada = 0
    /// Terminal espera una respuesta iniciada después de su petición.
    var siguienteConsulta: Int { consultasIniciadas &+ 1 }
    /// Descarta una consulta iniciada antes de confirmar una desconexión.
    private var revisionEstado = 0
    /// Si se pidió otra consulta mientras había una en curso, se ejecuta en
    /// cuanto termine. Es importante al confirmar un túnel recién establecido.
    private var refrescoPendiente = false
    /// Cambia al despertar o al cambiar la red. Una recuperación solo se programa
    /// con una consulta válida iniciada después del último cambio.
    private var generacionRed = 0
    private var generacionConsultada = 0
    private var generacionRecuperacion: [String: Int] = [:]
    var faltas: [String: Int] { caidas.faltas }
    private var conexionPendiente: String?
    private var usosCorreo: [String: UsoCorreoGmail] = [:]
    /// Reconexiones pedidas desde el aviso: si fallan, el aviso lo dice.
    private var reconexionesDesdeAviso: Set<String> = []
    /// Cuándo empezó cada intento de conexión en curso, para mostrar el avance.
    @Published var inicioConexion: [String: Date] = [:]
    /// Conexiones que esperan el código de verificación.
    @Published private(set) var esperandoCodigo: Set<String> = [] { didSet { programarAnuncios() } }
    private var estadosAnunciados: [String: EstadoEfectivo] = [:]
    private var anunciosProgramados = false
    /// Intentos que la persona canceló (hasta el siguiente intento).
    private(set) var canceladas: Set<String> = []
    /// Cancelaciones pedidas cuya detención no se pudo confirmar (hasta el
    /// siguiente intento). Si el túnel sigue activo, la fila lo muestra
    /// conectado y el aviso explica que la cancelación no surtió efecto.
    private(set) var cancelacionesSinConfirmar: Set<String> = []
    /// Cancelaciones pedidas cuyo resultado aún no llegó. Mientras tanto, un
    /// túnel que aparezca activo no es un éxito de la solicitud.
    private(set) var cancelando: Set<String> = []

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
        NotificationCenter.default.addObserver(forName: .solicitudCodigoCambio, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.esperandoCodigo = Set(SolicitudCodigo.abiertas.keys)
            }
        }
        arrancar()
        cargarConfiguracion()
        LectorGmail.solicitudesAbiertas = {
            SolicitudCodigo.abiertas.values.compactMap { solicitud in
                let remitente = Preferencias.shared.ajustes.correo[solicitud.perfilID]?.remitente
                    ?? (solicitud.descubriendo ? ConfigCorreo.fortinet.remitente : nil)
                return remitente.map { (AtribucionCodigo.filtro(remitente: $0), solicitud.inicio) }
            }
        }
        // El panel del código busca en Gmail si la conexión lo tiene configurado.
        // Si no, y hay una cuenta conectada, busca el correo de Fortinet solo
        // para proponerlo: así se aprende que el servidor lo envía por correo.
        SolicitudCodigo.lector = { [weak self] perfilID, desde, alCambiar in
            guard let config = Preferencias.shared.ajustes.correo[perfilID] else {
                guard let servidor = self?.profiles.first(where: { $0.id == perfilID })?.server,
                      self?.memoriaCodigo.ajustes.proponerDesdeCorreo(de: perfilID, servidor: servidor) == true,
                      CuentaGoogle.shared.correo != nil, CuentaGoogle.shared.problemaParaLeerCorreo == nil
                else { return .noConfigurado }
                return .descubrir(cuenta: CuentaGoogle.shared.correo ?? "Gmail",
                                  tarea: Task { await LectorGmail.esperar(ConfigCorreo.descubrimiento, desde: desde,
                                                                          alCambiar: { _ in }) })
            }
            guard !config.remitente.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .problema(.remitenteNoConfigurado)
            }
            // Mientras se relee la sesión, la búsqueda la espera en lugar de
            // mostrar un problema que está a punto de resolverse.
            if let problema = CuentaGoogle.shared.problemaParaLeerCorreo, !CuentaGoogle.shared.comprobandoLlavero {
                return .problema(problema)
            }
            return .disponible(cuenta: CuentaGoogle.shared.correo ?? "Gmail",
                              tarea: Task { await LectorGmail.esperar(config, desde: desde, alCambiar: alCambiar) })
        }
        SolicitudCodigo.alDetectarCorreo = { [weak self] id, remitente, segundos in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return }
            self.memoriaCodigo.modificar { $0.registrarCorreo(de: id, servidor: servidor, remitente: remitente, segundos: segundos) }
        }
        SolicitudCodigo.segundosHabituales = { [weak self] id in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return nil }
            return self.memoriaCodigo.ajustes.segundosHabituales(de: id, servidor: servidor)
        }
        SolicitudCodigo.alRechazarLectura = { [weak self] id in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return false }
            return self.memoriaCodigo.modificar { $0.rechazarLectura(de: id, servidor: servidor, olvidarCorreo: false) }
        }
        SolicitudCodigo.alActivarLectura = { [weak self] id in
            guard let self, self.profiles.contains(where: { $0.id == id }) else { return false }
            if self.memoriaCodigo.ajustes.correo[id] != nil { return true }
            return self.memoriaCodigo.modificarCorreo(de: id, perfilGuardado: true) { $0 = .fortinet }
        }
        // «Resolver aquí»: la ventana del código inicia sesión en Google y,
        // al volver, sigue buscando en la misma solicitud si sigue abierta.
        SolicitudCodigo.iniciarGoogle = { [weak self] pista in
            CuentaGoogle.shared.iniciarSesion(
                modificarCorreo: self?.memoriaCodigo.ajustes.enviarCorreoPapelera ?? false, pista: pista)
        }
        SolicitudCodigo.puedeIniciarGoogle = { CuentaGoogle.shared.listaParaIniciar }
        SolicitudCodigo.puedePermitirGmail = { CuentaGoogle.shared.necesitaPermiso }
        SolicitudCodigo.permitirGmail = { await CuentaGoogle.shared.permitirLectura() }
        // `$estado` avisa antes del cambio: se reanuda cuando ya es visible.
        cuentaGmailConectada = CuentaGoogle.shared.$estado.removeDuplicates().sink { estado in
            guard case .conectada = estado else { return }
            Task { @MainActor in SolicitudCodigo.cuentaDisponible() }
        }
        SolicitudCodigo.cuentaGuardada = { CuentaGoogle.shared.correoGuardado }
        SolicitudCodigo.ofrecerGmail = { [weak self] id in
            guard let self, CuentaGoogle.shared.listaParaIniciar, CuentaGoogle.shared.correo == nil,
                  let servidor = self.profiles.first(where: { $0.id == id })?.server else { return false }
            return self.memoriaCodigo.ajustes.proponerDesdeCorreo(de: id, servidor: servidor)
        }
        desenlacesGoogle = CuentaGoogle.shared.$desenlace.compactMap { $0 }.sink { desenlace in
            MainActor.assumeIsolated { SolicitudCodigo.recibirDesenlace(desenlace) }
        }
        iniciosGoogle = CuentaGoogle.shared.$idInicio.sink { intento in
            MainActor.assumeIsolated { SolicitudCodigo.inicioEnCurso(intento) }
        }
        SolicitudCodigo.lecturaPermitida = { [weak self] id in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return false }
            return self.memoriaCodigo.ajustes.correo[id] != nil
                || self.memoriaCodigo.ajustes.proponerDesdeCorreo(de: id, servidor: servidor)
        }
        // objectWillChange avisa antes del cambio: se recalcula después.
        ofertasGmail = CuentaGoogle.shared.objectWillChange
            .merge(with: memoriaCodigo.objectWillChange)
            .sink { _ in Task { @MainActor in SolicitudCodigo.actualizarOfertas() } }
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

    /// Idempotente: se llama al crear el modelo y tambien al abrir el panel.
    /// Debe arrancar al lanzar la app, no al abrir el menu, porque el icono de
    /// la barra ya refleja el estado antes de que el usuario haga clic.
    func arrancar() {
        guard timer == nil else { refrescar(); return }
        refrescar()
        let configured = EntornoNuvex.defaults.object(forKey: "intervaloRevision") as? Int ?? 5
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(max(2, min(60, configured))), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refrescar() }
        }
    }

    func actualizarIntervalo() {
        timer?.invalidate()
        timer = nil
        arrancar()
    }

    var hayAlgunaConectada: Bool { vpns.contains { $0.connected } }
    var conectadas: Int { vpns.filter { $0.connected }.count }
    var hayConectando: Bool { estados.values.contains(.conectando) }
    /// Conteo compartido por la cabecera del panel y la descripción del icono.
    /// Incluye un intento recién guardado que aún no llegó en el sondeo.
    var conteoPanel: (conectadas: Int, conectando: Int, desconectando: Int) {
        let ids = Set(vpns.map(\.id)).union(estados.keys)
        // Una desconexión sin confirmar sigue contando como «desconectando».
        return Formato.conteoPanel(
            conectadas: Set(vpns.filter(\.connected).map(\.id)),
            conectando: ids.filter { estado(id: $0) == .conectando || recuperando.contains($0) },
            desconectando: desconectando.union(desconexionesAtascadas))
    }
    /// Hay una operación que un reinicio de la app interrumpiría.
    var ocupado: Bool {
        hayConectando || !esperandoCodigo.isEmpty || !desconectando.isEmpty || !recuperando.isEmpty
            || guardandoConfiguracion || instalandoAyudante
    }
    var motivoBloqueoActualizacion: String {
        if guardandoConfiguracion { return "Esperando a que termine de guardar la configuración…" }
        if instalandoAyudante { return "Esperando a que termine la preparación del ayudante de red…" }
        if !esperandoCodigo.isEmpty { return "Esperando a que termine la verificación de una conexión…" }
        if !desconectando.isEmpty { return "Esperando a que termine la desconexión en curso…" }
        if !recuperando.isEmpty { return "Esperando a que termine la recuperación de la conexión…" }
        return "Esperando a que termine la conexión en curso…"
    }
    /// El icono de la barra muestra «!» (ver `IconoBarra.Entrada.requiereAtencion`).
    var requiereAtencion: Bool {
        entradaIcono(requierePermiso: SaludNuvex.shared.requierePermiso, cuenta: .shared).requiereAtencion
    }
    /// Las conexiones desactivadas se conservan pero no aparecen en el panel.
    var vpnsVisibles: [VPNStatus] { vpns.filter(\.enabled) }
    var ayudanteListo: Bool? { vpns.first?.helperReady }

    /// Dos o más VPN activas administran a la vez las rutas o el DNS. Nombra
    /// las conexiones y ofrece las opciones de la última de la lista.
    var avisoConvivencia: (texto: String, id: String, nombre: String)? {
        let activeIds = Set(vpns.filter { $0.connected }.map(\.id))
        guard activeIds.count > 1 else { return nil }
        let activeProfiles = profiles.filter { activeIds.contains($0.id) }
        let rutas = activeProfiles.filter(\.manageRoutes)
        let dns = activeProfiles.filter(\.manageDNS)
        var shared: [String] = []
        if rutas.count > 1 { shared.append("las rutas") }
        if dns.count > 1 { shared.append("el DNS") }
        let implicadas = activeProfiles.filter { (rutas.count > 1 && $0.manageRoutes) || (dns.count > 1 && $0.manageDNS) }
        guard !shared.isEmpty, let ultima = implicadas.last else { return nil }
        let citadas = implicadas.map { "«\($0.name)»" }
        let nombres = citadas.dropLast().joined(separator: ", ") + " y " + citadas[citadas.count - 1]
        return ("\(nombres) administran \(shared.joined(separator: " y ")) a la vez. Si sus redes se superponen, cambia las opciones de una de ellas.",
                ultima.id, ultima.name)
    }

    func estado(_ vpn: VPNStatus) -> EstadoUI {
        if let e = estados[vpn.id], e == .conectando { return .conectando }
        if vpn.connected { return .conectada }
        if let e = estados[vpn.id], case .error = e { return e }
        return .desconectada
    }

    func estado(id: String) -> EstadoUI {
        guard let vpn = vpns.first(where: { $0.id == id }) else { return estados[id] ?? .desconectada }
        return estado(vpn)
    }

    /// Motivo por el que el estado no está confirmado, o nil si la última
    /// consulta fue válida.
    var motivoSinComprobar: EstadoEfectivo.Motivo? {
        guard errorConsulta != nil else { return reconciliando && comprobacionVisible ? .comprobando : nil }
        return falloConsulta == .ayudanteNoResponde ? .ayudanteNoResponde : .consultaFallida
    }

    /// Estado que debe coincidir antes y después de leer contraseñas para exportar.
    func instantaneaExportacion(_ ids: Set<String>) -> ExportacionCoherente.Instantanea {
        .init(perfiles: profiles.filter { ids.contains($0.id) },
              vinculos: vinculos.filter { ids.contains($0.key) },
              guardados: guardadosIniciados, guardando: guardandoConfiguracion)
    }

    /// La contraseña guardada se escribió para el destino actual del perfil.
    func credencialVigente(_ id: String) -> Bool {
        guard let perfil = profiles.first(where: { $0.id == id }) else { return true }
        return VinculoCredencial.vigente(perfil: perfil, vinculo: vinculos[id])
    }

    /// Interpretación única del estado de una conexión (ver `EstadoEfectivo`).
    /// `sinPlazo`: Terminal no aplica el plazo visual de `comprobacionVisible`;
    /// durante un cambio de red ninguna conexión se le presenta con datos
    /// anteriores.
    func estadoEfectivo(_ vpn: VPNStatus, sinPlazo: Bool = false) -> EstadoEfectivo {
        let consulta = sinPlazo && errorConsulta == nil && reconciliando ? .comprobando : motivoSinComprobar
        return EstadoEfectivo.calcular(.init(
            estado: estado(vpn), configurada: vpn.configured, ayudanteListo: vpn.helperReady,
            contrasena: passwordStatuses[vpn.id], credencialVigente: credencialVigente(vpn.id),
            consulta: consulta, desconectando: desconectando.contains(vpn.id),
            desconexionAtascada: desconexionesAtascadas.contains(vpn.id),
            esperandoCodigo: esperandoCodigo.contains(vpn.id), recuperando: recuperando.contains(vpn.id),
            conectandoDesde: inicioConexion[vpn.id], caida: desconexiones[vpn.id],
            caidaAlSuspender: caidas.caidaAlSuspender(vpn.id), inicioTunel: vpn.inicio))
    }

    /// La tarea que tiene sentido revisar al reabrir; no inicia una conexión.
    var conexionParaReabrir: String? {
        ReaperturaNuvex.conexion(perfiles: profiles, efectivos: Dictionary(uniqueKeysWithValues:
            vpns.map { ($0.id, estadoEfectivo($0)) }))
    }

    // MARK: Consulta de estado

    /// Una consulta de `list` en curso y lo que había al iniciarla.
    struct ConsultaEnCurso {
        let numero: Int
        let revision: Int
        let generacion: Int
        let consultasCorreo: [String: UUID]
    }

    func refrescar() {
        #if DEBUG
        if esMuestra { consultasTerminadas &+= 1; return }
        #endif
        guard let consulta = comenzarConsulta() else { return }
        Task.detached(priority: .utility) {
            let interpretada: Result<[VPNStatus], ConsultaEstadoMotor.Fallo>
            do {
                let resultado = try Self.ejecutar(args: ["list"])
                interpretada = ConsultaEstadoMotor.interpretar(codigo: resultado.codigo, salida: resultado.salida,
                                                                error: resultado.error)
                if case .failure = interpretada {
                    Log.escribir("consulta estado=no_confirmado codigo=\(resultado.codigo) bytes_salida=\(resultado.salida.utf8.count) bytes_error=\(resultado.error.utf8.count)")
                }
            } catch {
                Log.escribir("fallo al ejecutar el motor: \(error)")
                interpretada = .failure(.respuestaNoValida("No se pudo consultar el estado de las conexiones."))
            }
            let completada = interpretada.map { DetallesTunel.completar($0) }
            await MainActor.run { self.aplicarRespuesta(consulta, completada) }
        }
    }

    /// nil si ya hay una consulta en curso: se encadena otra al terminar.
    func comenzarConsulta() -> ConsultaEnCurso? {
        guard !refrescando else {
            refrescoPendiente = true
            return nil
        }
        refrescando = true
        consultasIniciadas &+= 1
        return ConsultaEnCurso(numero: consultasIniciadas, revision: revisionEstado, generacion: generacionRed,
                               consultasCorreo: usosCorreo.compactMapValues { $0.consultaPendiente })
    }

    /// Aplica la respuesta solo si sigue vigente: iniciada después de la última
    /// desconexión confirmada y del último cambio de red o despertar. Una
    /// respuesta obsoleta, válida o fallida, no toca filas, avisos, caídas,
    /// túneles ni correos, y no cuenta como respuesta para Terminal.
    func aplicarRespuesta(_ consulta: ConsultaEnCurso, _ resultado: Result<[VPNStatus], ConsultaEstadoMotor.Fallo>) {
        guard revisionEstado == consulta.revision, generacionRed == consulta.generacion else {
            Log.escribir("consulta estado=descartada motivo=\(generacionRed == consulta.generacion ? "desconexion" : "cambio_red")")
            finalizarRefresco()
            return
        }
        consultaAplicada = max(consultaAplicada, consulta.numero)
        switch resultado {
        case .failure(let fallo):
            // Se conservan los últimos datos conocidos, pero no cuentan
            // como caída ni como éxito: la interfaz los marca sin comprobar.
            aplicarConsultaFallida(fallo)
        case .success(let lista):
            errorConsulta = nil
            falloConsulta = nil
            reconciliando = false
            comprobacionVisible = false
            // Una desconexión atascada cuyo túnel ya no está activo terminó:
            // es la desconexión pedida, no una caída.
            for id in desconexionesAtascadas where lista.first(where: { $0.id == id })?.connected != true {
                desconexionesAtascadas.remove(id)
                desconectando.remove(id)
                intentosDesconexion.removeValue(forKey: id)
                caidas.solicitarDesconexion(id)
            }
            procesarTransiciones(lista, generacion: consulta.generacion)
            vpns = lista
            chequeo?.revisar(self)
            if let id = conexionPendiente, let vpn = lista.first(where: { $0.id == id }) {
                conexionPendiente = nil
                confirmarConexionExterna(vpn)
            }
            aplicarEstadosConsultados(lista, consultasCorreo: consulta.consultasCorreo)
        }
        finalizarRefresco()
    }

    /// Aplica una respuesta válida de list. Una caída cancela únicamente la
    /// revisión consultada o el uso que acababa de observarse conectado.
    func aplicarEstadosConsultados(_ lista: [VPNStatus], consultasCorreo: [String: UUID]) {
        let presentes = Set(lista.map(\.id))
        for (id, consulta) in consultasCorreo where !presentes.contains(id) {
            if usosCorreo[id]?.consultaPendiente == consulta { usosCorreo[id]?.cancelar() }
        }
        for vpn in lista {
            let uso = usosCorreo[vpn.id]
            if vpn.connected {
                if let intento = sinCodigoPorConfirmar.removeValue(forKey: vpn.id),
                   VigenciaIntentoConexion.corresponde(intento, al: inicioConexion[vpn.id]) {
                    registrarPeticionCodigo(vpn.id, pide: false)
                }
                // Con una cancelación en marcha, ver el túnel no lo confirma.
                if let lectura = lecturaPorConfirmar.removeValue(forKey: vpn.id), !cancelando.contains(vpn.id),
                   VigenciaIntentoConexion.corresponde(lectura.intento, al: inicioConexion[vpn.id]) {
                    registrarLecturaCorreo(vpn.id, segundos: lectura.segundos)
                }
                uso?.confirmarTunel(consulta: consultasCorreo[vpn.id])
                estados[vpn.id] = .conectada
                inicioConexion.removeValue(forKey: vpn.id)
            } else {
                if let consulta = consultasCorreo[vpn.id], uso?.consultaPendiente == consulta {
                    uso?.cancelar()
                }
                if estados[vpn.id] == .conectada {
                    uso?.cancelar()
                    estados.removeValue(forKey: vpn.id)
                }
            }
        }
    }

    /// Agrupa los cambios de un mismo ciclo y anuncia solo los importantes.
    private func programarAnuncios() {
        guard !anunciosProgramados else { return }
        anunciosProgramados = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.anunciosProgramados = false
                self.anunciarCambiosImportantes()
            }
        }
    }

    private func anunciarCambiosImportantes() {
        #if DEBUG
        if esMuestra { return }
        #endif
        var textos: [String] = []
        for vpn in vpnsVisibles {
            let nuevo = estadoEfectivo(vpn)
            let anterior = estadosAnunciados.updateValue(nuevo, forKey: vpn.id)
            // El primer estado observado al abrir la app no es un cambio.
            guard anterior != nil,
                  let texto = EstadoEfectivo.anuncio(de: anterior, a: nuevo, nombre: vpn.name) else { continue }
            textos.append(texto)
        }
        guard !textos.isEmpty, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: textos.joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func aplicarConsultaFallida(_ fallo: ConsultaEstadoMotor.Fallo) {
        errorConsulta = fallo.mensaje
        falloConsulta = fallo
    }

    private func finalizarRefresco() {
        refrescando = false
        consultasTerminadas &+= 1
        programarAnuncios()
        guard refrescoPendiente else { return }
        refrescoPendiente = false
        refrescar()
    }

    /// `generacion` identifica el cambio de red anterior a la consulta; las
    /// pruebas y llamadas directas usan la vigente.
    func procesarTransiciones(_ lista: [VPNStatus], generacion: Int? = nil) {
        if let generacion { generacionConsultada = generacion } else { generacionConsultada = generacionRed }
        let porID = Dictionary(uniqueKeysWithValues: lista.map { ($0.id, $0) })
        let ahora = Date()
        let trasDespertar = ultimoDespertar.map { ahora.timeIntervalSince($0) < Self.ventanaDespertar } ?? false
        for _ in caidas.caducar(ahora: ahora) { Log.escribir("caida estado=caducada") }
        let eventos = caidas.observar(lista.map { ($0.id, $0.connected) },
                                      activosAntes: Set(vpns.filter(\.connected).map(\.id)),
                                      enCurso: { self.conexionEnCurso($0) }, trasDespertar: trasDespertar,
                                      ahora: ahora)
        for evento in eventos {
            switch evento {
            case .conectada(let id):
                if let origen = autoriasPendientes.removeValue(forKey: id) { registrarAutoria(id, .conecto, origen: origen) }
                recuperando.remove(id)
                reconexionesDesdeAviso.remove(id)
                VPNNotifications.shared.clear(id: id)
            case .caida(let id, let fecha):
                guard let vpn = porID[id] else { continue }
                if caidasAnotadas.updateValue(fecha, forKey: id) != fecha {
                    Log.escribir("caida suspension=\(caidas.caidaAlSuspender(id) ? "si" : "no")")
                }
                if !programarRecuperacion(vpn) { notificarCaidaSiHaceFalta(vpn, fecha: fecha) }
            }
        }
    }

    private func notificarCaidaSiHaceFalta(_ vpn: VPNStatus, fecha: Date) {
        guard caidas.marcarAvisada(vpn.id, fecha: fecha) else { return }
        notificarDesconexion(vpn, fecha)
    }

    // MARK: Acciones

    /// Volver la red o despertar invalida lo que se sabía del túnel. Primero se
    /// reconcilia con una consulta nueva; solo una respuesta válida posterior
    /// puede programar la recuperación de una caída pendiente.
    func actualizarDisponibilidadRed(_ disponible: Bool) {
        let cambio = disponible != redDisponible
        redDisponible = disponible
        if cambio || disponible { marcarReconciliacionPendiente() }
    }

    /// Invalida lo que se sabía y la consulta en curso. Varios avisos seguidos
    /// (red, despertar) se agrupan en una sola consulta nueva.
    func marcarReconciliacionPendiente() {
        generacionRed &+= 1
        if !reconciliando {
            // El plazo cuenta desde el primer aviso: una red que cambia sin
            // parar no aplaza indefinidamente la comprobación visible.
            reconciliando = true
            episodioReconciliacion &+= 1
            let episodio = episodioReconciliacion
            DispatchQueue.main.asyncAfter(deadline: .now() + esperaComprobacionVisible) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.reconciliando, self.episodioReconciliacion == episodio else { return }
                    self.comprobacionVisible = true
                }
            }
        }
        guard !reconciliacionProgramada else { return }
        reconciliacionProgramada = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reconciliacionProgramada = false
                self.refrescar()
            }
        }
    }

    /// Recupera solo una conexión cuya caída se confirmó. No instala el
    /// ayudante ni abre diálogos del Llavero en segundo plano.
    private func programarRecuperacion(_ vpn: VPNStatus) -> Bool {
        let activada = permiteRecuperacion()
        let disponible = redDisponible && errorConsulta == nil && !vpn.connected && vpn.enabled && vpn.configured && vpn.helperReady
            && generacionConsultada == generacionRed
            && configuracionCargada && errorCargaConfiguracion == nil && !cargandoConfiguracion
            && passwordStatuses[vpn.id] == .saved && credencialVigente(vpn.id)
            && !guardandoConfiguracion && !instalandoAyudante && !conexionEnCurso(vpn.id)
            && !desconectando.contains(vpn.id) && !caidas.desconexionSolicitada(vpn.id)
        guard activada, disponible, recuperacion.puedeIntentar(vpn.id),
              !recuperando.contains(vpn.id) else { return false }
        guard let caida = desconexiones[vpn.id] else { return false }
        recuperando.insert(vpn.id)
        generacionRecuperacion[vpn.id] = generacionRed
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.ejecutarRecuperacionProgramada(vpn, caida: caida)
        }
        return true
    }

    func ejecutarRecuperacionProgramada(_ vpn: VPNStatus, caida: Date) {
        guard recuperando.contains(vpn.id), desconexiones[vpn.id] == caida else { return }
        recuperando.remove(vpn.id)
        let generacionProgramada = generacionRecuperacion.removeValue(forKey: vpn.id)
        guard permiteRecuperacion(), redDisponible,
              generacionProgramada == generacionRed, generacionConsultada == generacionRed,
              credencialVigente(vpn.id),
              errorConsulta == nil, !guardandoConfiguracion, !instalandoAyudante,
              configuracionCargada, errorCargaConfiguracion == nil, !cargandoConfiguracion,
              !conexionEnCurso(vpn.id), !desconectando.contains(vpn.id),
              let actual = vpns.first(where: { $0.id == vpn.id }), !actual.connected,
              actual.enabled, actual.configured, actual.helperReady,
              passwordStatuses[vpn.id] == .saved,
              profiles.contains(where: { $0.id == vpn.id && $0.enabled }),
              recuperacion.reservar(vpn.id, activada: true, disponible: true) else {
            // La espera no consume el intento si faltó un requisito. Conserva
            // la caída para reevaluarla en otra consulta, pero no pierde el aviso.
            notificarCaidaSiHaceFalta(vpn, fecha: caida)
            return
        }
        caidas.consumirCaida(vpn.id)
        VPNNotifications.shared.clear(id: vpn.id)
        iniciarConexion(actual, automaticamente: true)
    }

    /// La acción del botón circular de cada fila.
    func alternar(_ vpn: VPNStatus) {
        switch estado(vpn) {
        case .conectada: desconectar(vpn)
        case .conectando: break
        case .desconectada, .error: conectar(vpn)
        }
    }

    /// `desdeAsistente`: lo pidió un asistente o la Terminal (`nuvex`), que no
    /// esperan diálogos nuevos de macOS antes de llamar al servidor.
    func conectar(_ vpn: VPNStatus, desdeAsistente: Bool = false) {
        // Sin perfiles y vínculos cargados no se sabe para qué destino es la
        // contraseña guardada.
        guard configuracionCargada, errorCargaConfiguracion == nil,
              profiles.contains(where: { $0.id == vpn.id }) else {
            ultimoError = "Espera a que se carguen tus conexiones antes de conectar."
            return
        }
        guard errorConsulta == nil else {
            avisar("Vuelve a comprobar el estado antes de conectar.", accion: .comprobarEstado)
            refrescar()
            return
        }
        guard !vpn.connected, estado(vpn) != .conectando,
              !desconectando.contains(vpn.id), !instalandoAyudante else { return }
        // Conectar por cuenta propia borra quién conectó o desconectó antes;
        // si lo pidió un asistente, `ControlRemoto` lo anota al confirmarse.
        autorias.removeValue(forKey: vpn.id)
        autoriasPendientes.removeValue(forKey: vpn.id)
        recuperando.remove(vpn.id)
        recuperacion.permitirNuevoIntento(vpn.id)
        caidas.retirarSolicitud(vpn.id)
        guard !guardandoConfiguracion else {
            ultimoError = "Espera a que termine de guardarse la configuración antes de conectar."
            return
        }
        guard vpn.enabled, vpn.configured else {
            estados[vpn.id] = .error(Fallo(titulo: "Falta configurar la conexión",
                                           detalle: "Completa el servidor y el usuario en Ajustes.",
                                           accion: .ajustes("Completar…"), codigo: .incompleta))
            return
        }
        guard credencialVigente(vpn.id) else {
            estados[vpn.id] = .error(.credencialDeOtroDestino)
            return
        }
        guard estado(vpn) != .conectando else { return }
        caidas.olvidar(vpn.id)
        canceladas.remove(vpn.id)
        cancelacionesSinConfirmar.remove(vpn.id)
        if !vpn.helperReady {
            instalarAyudante(conectarDespues: vpn)
            return
        }
        iniciarConexion(vpn, desdeAsistente: desdeAsistente)
    }

    func prepararUsoCorreo(para id: String,
                          alConsumir: @escaping @MainActor (MensajeCodigoGmail) -> Void) -> UsoCorreoGmail {
        usosCorreo[id]?.cancelar()
        let uso = UsoCorreoGmail(alConsumir: alConsumir)
        usosCorreo[id] = uso
        return uso
    }

    /// Lo que pidió el servidor de la conexión al conectar. Decide si Ajustes
    /// muestra la sección del código.
    func registrarPeticionCodigo(_ id: String, pide: Bool) {
        guard let servidor = profiles.first(where: { $0.id == id })?.server else { return }
        memoriaCodigo.modificar { $0.registrarPeticion(de: id, servidor: servidor, pideCodigo: pide) }
    }

    /// Un código leído de Gmail abrió el túnel: Ajustes muestra cuándo funcionó
    /// y lo que suele tardar el correo.
    func registrarLecturaCorreo(_ id: String, segundos: Int?) {
        guard let servidor = profiles.first(where: { $0.id == id })?.server else { return }
        memoriaCodigo.modificar { $0.registrarLectura(de: id, servidor: servidor, segundos: segundos, fecha: Date()) }
    }

    /// El servidor pidió un código en este intento. Un intento ya sustituido
    /// por otro no cambia lo aprendido.
    func registrarPeticionCodigo(_ id: String, intento: Date) {
        guard VigenciaIntentoConexion.corresponde(intento, al: inicioConexion[id]) else { return }
        sinCodigoPorConfirmar[id] = nil
        registrarPeticionCodigo(id, pide: true)
    }

    private func iniciarConexion(_ vpn: VPNStatus, automaticamente: Bool = false, desdeAsistente: Bool = false) {
        guard estado(vpn) != .conectando else { return }
        intentosIniciados[vpn.id, default: 0] &+= 1
        let inicioIntento = Date()
        caidas.nuevoIntento(vpn.id)
        let usoCorreo = prepararUsoCorreo(para: vpn.id) { mensaje in
            Task { await CuentaGoogle.shared.moverCorreoUsado(mensaje) }
        }
        sinCodigoPorConfirmar[vpn.id] = nil
        lecturaPorConfirmar[vpn.id] = nil
        estados[vpn.id] = .conectando
        inicioConexion[vpn.id] = inicioIntento
        canceladas.remove(vpn.id)
        cancelacionesSinConfirmar.remove(vpn.id)
        cancelando.remove(vpn.id)
        ultimoError = nil
        #if DEBUG
        if esMuestra { return }
        #endif
        IntentosConexion.preparar(vpn.id)
        Task.detached(priority: .userInitiated) {
            let peticion = PeticionCodigoIntento()
            let resultado = await Self.conectarProceso(id: vpn.id, name: vpn.name, sinInteraccion: automaticamente,
                antesDeConectar: { vigente in
                    // Ni una recuperación automática ni un asistente abren
                    // diálogos nuevos: la ventana del código ofrece Permitir….
                    guard !automaticamente, !desdeAsistente else { return }
                    await self.prepararLecturaCorreo(vpn.id, vigente: vigente)
                },
                alPedirCodigo: {
                    peticion.pidio = true
                    peticion.pedidoEn = Date()
                    self.registrarPeticionCodigo(vpn.id, intento: inicioIntento)
                },
                alEntregarCodigo: { entrega in
                    peticion.llegadaCorreo = entrega.llegada
                    usoCorreo.registrarEntrega(entrega.mensaje)
                })
            await MainActor.run {
                self.finalizarIntentoConexion(vpn, inicioIntento: inicioIntento, resultado: resultado,
                                              usoCorreo: usoCorreo, automaticamente: automaticamente,
                                              pidioCodigo: peticion.pidio,
                                              lecturaCorreo: peticion.lecturaCorreo)
            }
        }
    }

    /// Antes de llamar al servidor: si la conexión lee el código de Gmail y
    /// la sesión de Google necesita el permiso de macOS, se pide ahora, con
    /// el plazo del código aún sin correr. La contraseña recién leída suele
    /// haberlo resuelto ya: entonces solo se espera la relectura silenciosa.
    func prepararLecturaCorreo(_ id: String, cuenta: CuentaGoogle = .shared,
                               vigente: @Sendable () -> Bool = { true }) async {
        guard Preferencias.shared.ajustes.correo[id] != nil else { return }
        await cuenta.esperarComprobacion()
        // Cancelar la conexión mientras tanto evita el diálogo.
        guard vigente(), cuenta.necesitaPermiso else { return }
        let concedido = await cuenta.permitirLectura()
        Log.escribir("gmail estado=permiso_antes_de_conectar concedido=\(concedido ? "si" : "no")")
    }

    func finalizarIntentoConexion(_ vpn: VPNStatus, inicioIntento: Date,
                                  resultado: Result<Void, ErrorVPN>, usoCorreo: UsoCorreoGmail,
                                  automaticamente: Bool = false, pidioCodigo: Bool = false,
                                  lecturaCorreo: LecturaCorreoIntento? = nil) {
        let id = vpn.id
        let final: ResolucionIntento.Final
        switch resultado {
        case .success: final = .exito
        case .failure(let e) where e.fallo == .cancelacionSinConfirmar: final = .cancelacionSinConfirmar
        case .failure(let e) where e.fallo?.codigo == .cancelada: final = .cancelada
        case .failure: final = .fallo
        }
        func contexto() -> ResolucionIntento.Contexto {
            .init(usoVigente: usosCorreo[id] === usoCorreo, desconectando: desconectando.contains(id),
                  intentoVigente: VigenciaIntentoConexion.corresponde(inicioIntento, al: inicioConexion[id]),
                  sinIntento: inicioConexion[id] == nil, conectadaConfirmada: estados[id] == .conectada,
                  cancelada: canceladas.contains(id))
        }
        guard contexto().usoVigente else { usoCorreo.cancelar(); return }
        // El resultado de este intento resuelve la cancelación pedida, salvo
        // que siga en marcha una detención aparte: esa la resuelve su `stop`.
        if !desconectando.contains(id) { cancelando.remove(id) }
        if case .failure(let e) = resultado, let consulta = e.detencionConfirmada,
           ResolucionIntento.aplicaDetencion(contexto()) {
            // Invalida las consultas anteriores a la detención: ninguna puede
            // volver a mostrar conectado un túnel ya detenido.
            _ = aplicarDesconexionConfirmada(id, consulta: .init(salida: consulta.salida, error: "",
                                                                 codigo: consulta.codigo))
        }
        switch ResolucionIntento.decidir(final, contexto()) {
        case .reemplazado:
            usoCorreo.cancelar()
            return
        case .confirmadoAntes:
            // El servidor aceptó la contraseña sin pedir un código y el túnel
            // ya está confirmado: la sección del código deja de mostrarse.
            if !pidioCodigo { registrarPeticionCodigo(id, pide: false) }
            if let lecturaCorreo { registrarLecturaCorreo(id, segundos: lecturaCorreo.segundos) }
            usoCorreo.confirmarProceso()
            refrescar()
            return
        case .cancelacionSinConfirmarTardia:
            usoCorreo.cancelar()
            registrarCancelacionSinConfirmar(id)
            refrescar()
            return
        case .canceladaTardia:
            usoCorreo.cancelar()
            canceladas.insert(id)
            return
        case .sinEfecto:
            usoCorreo.cancelar()
            return
        case .esperarConfirmacion:
            if !pidioCodigo { sinCodigoPorConfirmar[id] = inicioIntento }
            if let lecturaCorreo { lecturaPorConfirmar[id] = (inicioIntento, lecturaCorreo.segundos) }
            usoCorreo.confirmarProceso()
            // El ayudante ya vio el túnel activo, pero el estado público
            // se confirma con `list`. Se conserva «conectando» para no
            // abrir un hueco falso de «desconectada» entre ambas cosas.
            reconexionesDesdeAviso.remove(id)
            agotarConfirmacionSiNoAparece(vpn, intento: inicioIntento)
        case .cancelacionSinConfirmar:
            usoCorreo.cancelar()
            inicioConexion.removeValue(forKey: id)
            reconexionesDesdeAviso.remove(id)
            registrarCancelacionSinConfirmar(id)
        case .cancelada:
            usoCorreo.cancelar()
            inicioConexion.removeValue(forKey: id)
            estados.removeValue(forKey: id)
            reconexionesDesdeAviso.remove(id)
            canceladas.insert(id)
        case .error:
            guard case .failure(let e) = resultado else { return }
            usoCorreo.cancelar()
            inicioConexion.removeValue(forKey: id)
            let fallo = Fallo.conHuellaFijada(e.falloParaFila, trust: profiles.first { $0.id == id }?.trust)
            estados[id] = .error(fallo)
            if fallo.accion == .ninguna { programarComprobacion(id) }
            let avisarAutomaticamente = automaticamente &&
                (EntornoNuvex.defaults.object(forKey: "avisarDesconexion") as? Bool ?? true)
            if reconexionesDesdeAviso.remove(id) != nil || avisarAutomaticamente {
                VPNNotifications.shared.reconexionFallida(id: id, name: vpn.name, fallo: fallo)
            }
        }
        refrescar()
    }

    /// Un `list` normal confirma el túnel en milisegundos. Si el motor deja de
    /// responder después de informar éxito, se termina con un error explícito
    /// en lugar de mantener «conectando» indefinidamente.
    private func agotarConfirmacionSiNoAparece(_ vpn: VPNStatus, intento: Date) {
        Task { [weak self] in
            try? await Task.sleep(for: UsoCorreoGmail.esperaConfirmacion)
            guard let self,
                  VigenciaIntentoConexion.corresponde(intento, al: self.inicioConexion[vpn.id]),
                  self.estados[vpn.id] == .conectando else { return }
            self.usosCorreo[vpn.id]?.cancelar()
            self.inicioConexion.removeValue(forKey: vpn.id)
            self.estados[vpn.id] = .error(Fallo(
                titulo: "No se pudo confirmar el estado",
                detalle: "El ayudante informó que el túnel inició, pero Nuvex no pudo confirmarlo al consultar su estado.",
                accion: .ninguna))
            self.refrescar()
            self.programarComprobacion(vpn.id)
        }
    }

    /// Cancela un intento de conexión en curso. Detiene el túnel a medio
    /// establecer; las VPN ya conectadas no se tocan.
    func cancelarConexion(_ id: String) {
        if recuperando.remove(id) != nil {
            // La desconexión explícita debe impedir que otro cambio de red
            // vuelva a programar la recuperación de esta misma caída.
            caidas.olvidar(id)
            canceladas.insert(id)
            VPNNotifications.shared.clear(id: id)
            return
        }
        // La operación real prevalece sobre la representación visual: si un
        // error de consulta cambió la fila, la espera de OTP aún debe poder
        // cancelarse y limpiar su proceso.
        guard conexionEnCurso(id) else { return }
        usosCorreo[id]?.cancelar()
        // Un intento cancelado no cuenta como lectura correcta aunque una
        // consulta vea el túnel antes de detenerlo.
        lecturaPorConfirmar[id] = nil
        Log.escribir("cancelando el intento de conectar \(id)")
        SolicitudCodigo.abiertas[id]?.cancelar()
        switch IntentosConexion.cancelar(id) {
        case .antesDelProceso:
            inicioConexion.removeValue(forKey: id)
            estados.removeValue(forKey: id)
            reconexionesDesdeAviso.remove(id)
            canceladas.insert(id)
            refrescar()
            return
        case .procesoEnCurso:
            cancelando.insert(id)
            return
        case .noEncontrado:
            break
        }
        // El proceso puede haber terminado justo antes de que `list` confirme
        // el túnel. En ese intervalo ya no hay proceso que cancelar: se detiene
        // explícitamente el túnel que acaba de iniciar.
        guard desconectando.insert(id).inserted else { return }
        cancelando.insert(id)
        Task.detached(priority: .userInitiated) {
            let detencion = try? Self.ejecutar(args: ["stop", id])
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.desconectando.remove(id)
                self.cancelando.remove(id)
                self.inicioConexion.removeValue(forKey: id)
                if self.aplicarDesconexionConfirmada(id, consulta: consulta) {
                    self.canceladas.insert(id)
                } else {
                    let detalle = detencion?.error.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.registrarCancelacionSinConfirmar(id, detalle: detalle?.isEmpty == false ? detalle : nil)
                }
                self.refrescar()
            }
        }
    }

    /// La persona pidió cancelar y no se confirmó la detención. El error queda
    /// en la fila si el túnel no aparece y en el aviso general si sigue activo,
    /// donde `estado(_:)` muestra la conexión real.
    func registrarCancelacionSinConfirmar(_ id: String, detalle: String? = nil) {
        let fallo = detalle.map { Fallo(titulo: Fallo.cancelacionSinConfirmar.titulo, detalle: $0, accion: .ninguna) }
            ?? Fallo.cancelacionSinConfirmar
        cancelacionesSinConfirmar.insert(id)
        estados[id] = .error(fallo)
        ultimoError = "\(fallo.titulo). \(fallo.detalle)"
        programarComprobacion(id)
    }

    func avisar(_ texto: String?, accion: AccionAviso?) {
        fijandoAviso = true
        ultimoError = texto
        accionAviso = texto == nil ? nil : accion
        fijandoAviso = false
    }

    /// Botón «Comprobar» de una fila. Un fallo que dejó el túnel en duda se
    /// resuelve consultando su estado real; en otro caso, se refresca todo.
    func comprobarEstado(_ id: String) {
        guard case .error(let fallo) = estados[id], fallo.accion == .ninguna else {
            refrescar()
            return
        }
        guard comprobandoEstados.insert(id).inserted else { return }
        #if DEBUG
        if esMuestra { comprobandoEstados.remove(id); return }
        #endif
        let intento = intentosIniciados[id, default: 0]
        Task.detached(priority: .userInitiated) {
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.comprobandoEstados.remove(id)
                self.resolverEstadoDudoso(id, consulta: consulta, intento: intento)
                self.refrescar()
            }
        }
    }

    /// Tras un fallo que deja el túnel en duda, una sola consulta automática:
    /// si aclara el estado, la persona no tiene nada que descartar.
    private func programarComprobacion(_ id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.comprobarEstado(id) }
        }
    }

    /// Aplica la consulta a un fallo en duda: sin túnel, la fila vuelve a
    /// «Desconectada»; con túnel, muestra la conexión real para desconectarla.
    /// Si la consulta no confirma nada, el fallo sigue con «Comprobar».
    @discardableResult
    func resolverEstadoDudoso(_ id: String, consulta: Resultado?, intento: Int? = nil) -> Bool {
        guard case .error(let fallo) = estados[id], fallo.accion == .ninguna,
              intento == nil || intento == intentosIniciados[id, default: 0] else { return false }
        let deCancelacion = ultimoError?.hasPrefix(Fallo.cancelacionSinConfirmar.titulo) == true
        let cancelacionPendiente = cancelacionesSinConfirmar.contains(id)
        if aplicarDesconexionConfirmada(id, consulta: consulta) {
            estados.removeValue(forKey: id)
            // La cancelación quedó confirmada: Terminal la recibe como tal.
            if cancelacionPendiente { canceladas.insert(id) }
            if deCancelacion { avisar(nil, accion: nil) }
            return true
        }
        guard let consulta, consulta.codigo == 0, let datos = consulta.salida.data(using: .utf8),
              let lista = try? JSONDecoder().decode([VPNStatus].self, from: datos),
              let estado = lista.first(where: { $0.id == id }), estado.connected else { return false }
        revisionEstado += 1
        if let indice = vpns.firstIndex(where: { $0.id == id }) { vpns[indice] = estado }
        estados.removeValue(forKey: id)
        if deCancelacion { avisar(nil, accion: nil) }
        return true
    }

    func conexionEnCurso(_ id: String) -> Bool {
        recuperando.contains(id) || inicioConexion[id] != nil || estados[id] == .conectando || SolicitudCodigo.abiertas[id] != nil
    }

    /// Abre lo que corrige el problema de la conexión: el campo concreto o,
    /// si el almacén no se puede leer, General.
    func abrirCorreccion(_ id: String?) {
        guard let id, let vpn = vpns.first(where: { $0.id == id }) else {
            AperturaAjustes.abrir(self, conexion: id)
            return
        }
        let efectivo = estadoEfectivo(vpn)
        if case .error(let fallo) = efectivo, fallo.codigo == .almacen {
            AperturaAjustes.abrir(self, pagina: .general)
            return
        }
        AperturaAjustes.abrir(self, conexion: id, campo: efectivo.campo(perfil: profiles.first { $0.id == id }))
    }

    func reconectarDesdeAviso(_ id: String) {
        guard let vpn = vpns.first(where: { $0.id == id }) else { return }
        reconexionesDesdeAviso.insert(id)
        conectar(vpn)
        // conectar(_:) puede rechazarlo sin intentarlo (por ejemplo, sin servidor).
        let enCurso = estados[id] == .conectando || instalandoAyudante
        if !enCurso, case .error(let fallo) = estados[id] {
            reconexionesDesdeAviso.remove(id)
            VPNNotifications.shared.reconexionFallida(id: id, name: vpn.name, fallo: fallo)
        }
    }

    func conectar(id: String) {
        guard let vpn = vpns.first(where: { $0.id == id }) else { return }
        conectar(vpn)
    }

    /// El ayudante acaba de confirmar este guardado; no se exige esperar al
    /// siguiente sondeo para iniciar. El túnel sigue confirmándose con `list`.
    func conectarTrasGuardar(id: String, resultado: ResultadoGuardado) {
        guard resultado.completo, resultado.confirmaImportacion([id]),
              let perfil = profiles.first(where: { $0.id == id }), perfil.enabled else { return }
        let ayudanteConfirmado = resultado.resumen.ayudante == .hecho || ayudanteListo == true
        guard ayudanteConfirmado else {
            estados[id] = .error(Fallo(titulo: "Falta preparar la conexión",
                detalle: "Tus datos están guardados. Pulsa Conectar para autorizar el ayudante de red.",
                accion: .reintentar("Conectar"), codigo: .ayudante))
            return
        }
        let anterior = vpns.first(where: { $0.id == id })
        // La lista anterior puede seguir reflejando el ayudante previo al guardado.
        let actual = VPNStatus(id: id, name: perfil.name, connected: anterior?.connected ?? false,
            pid: anterior?.pid ?? 0, ip: anterior?.ip ?? "", iface: anterior?.iface ?? "", networks: anterior?.networks ?? [],
            enabled: perfil.enabled, configured: Validacion.motivo(perfil) == nil, helperReady: true,
            inicio: anterior?.inicio)
        conectar(actual)
    }

    func solicitarDesdeEnlace(_ url: URL) {
        guard url.scheme == "nuvex", url.host == "connect" else { return }
        let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil else { return }
        if let vpn = vpns.first(where: { $0.id == id }) { confirmarConexionExterna(vpn) }
        else { conexionPendiente = id; refrescar() }
    }

    private func confirmarConexionExterna(_ vpn: VPNStatus) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "¿Conectar a «\(vpn.name)»?"
        alert.informativeText = "Otra app o un enlace pidió iniciar esta VPN con Nuvex."
        alert.addButton(withTitle: "Conectar")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn { conectar(vpn) }
    }

    func instalarAyudante(desdeGuardado: Bool = false, conectarDespues vpn: VPNStatus? = nil,
                         errorPrevio: String? = nil,
                         alTerminar: (@MainActor @Sendable (ResumenGuardado.Paso) -> Void)? = nil) {
        guard !guardandoConfiguracion else {
            alTerminar?(.pendiente("Espera a que termine de guardarse la configuración antes de preparar el ayudante."))
            return
        }
        guard !instalandoAyudante else {
            if desdeGuardado { resumenGuardado?.ayudante = .pendiente("Nuvex lo preparará la próxima vez que conectes.") }
            alTerminar?(.pendiente("La preparación del ayudante sigue en curso."))
            return
        }
        instalandoAyudante = true
        mensajeAyudante = nil
        ultimoError = errorPrevio
        Task.detached(priority: .utility) {
            do {
                let result = try Self.ejecutar(args: ["install-helper"])
                await MainActor.run {
                    self.instalandoAyudante = false
                    self.mensajeAyudante = result.codigo == 0
                        ? result.salida.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                    let detail = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "nuvex: ", with: "")
                    // Primera frase para la persona; el detalle técnico queda
                    // en «Detalles del problema» y en el registro.
                    if result.codigo != 0 { Log.escribir("install-helper codigo=\(result.codigo) \(detail)") }
                    let installError = detail.isEmpty ?
                        "No se pudo preparar el ayudante de red. Vuelve a intentarlo." :
                        "No se pudo preparar el ayudante de red. \(detail)."
                    if result.codigo == 0 {
                        self.ultimoError = errorPrevio
                    } else {
                        self.avisar([errorPrevio, installError].compactMap { $0 }.joined(separator: " "),
                                    accion: .prepararAyudante)
                    }
                    if desdeGuardado {
                        self.mensajeConfiguracion = result.codigo == 0 ? "Cambios guardados y aplicados." :
                            "La configuración se guardó; el ayudante se actualizará al conectar."
                        self.resumenGuardado?.ayudante = result.codigo == 0 ? .hecho
                            : .fallo(installError + " Nuvex volverá a pedirlo al conectar.")
                    }
                    if result.codigo != 0, let vpn {
                        self.estados[vpn.id] = .error(Fallo(titulo: "No se preparó el ayudante",
                                                            detalle: installError,
                                                            accion: .reintentar("Reintentar")))
                    }
                    self.refrescar()
                    if result.codigo == 0, let vpn {
                        self.iniciarConexion(vpn)
                    }
                    alTerminar?(result.codigo == 0 ? .hecho : .fallo(installError))
                }
            } catch {
                await MainActor.run {
                    self.instalandoAyudante = false
                    self.avisar([errorPrevio, error.localizedDescription].compactMap { $0 }.joined(separator: " "),
                                accion: .prepararAyudante)
                    if desdeGuardado {
                        self.mensajeConfiguracion = "La configuración se guardó; el ayudante se actualizará al conectar."
                        self.resumenGuardado?.ayudante = .fallo(error.localizedDescription)
                    }
                    alTerminar?(.fallo(error.localizedDescription))
                }
            }
        }
    }

    func desconectar(_ vpn: VPNStatus) {
        guard let intento = comenzarDesconexion(vpn) else { return }
        Task.detached(priority: .userInitiated) {
            let resultado = try? Self.ejecutar(args: ["stop", vpn.id])
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.terminarDesconexion(vpn, intento: intento, resultado: resultado, consulta: consulta)
            }
        }
    }

    /// Registra un intento de desconexión y su plazo; nil si es un duplicado.
    /// Una desconexión atascada admite un reintento aunque la anterior siga
    /// en curso.
    func comenzarDesconexion(_ vpn: VPNStatus) -> Int? {
        let reintento = desconexionesAtascadas.contains(vpn.id)
        guard reintento || (!caidas.desconexionSolicitada(vpn.id) && !desconectando.contains(vpn.id)) else { return nil }
        desconectando.insert(vpn.id)
        desconexionesAtascadas.remove(vpn.id)
        autorias.removeValue(forKey: vpn.id)
        contadorDesconexiones += 1
        let intento = contadorDesconexiones
        intentosDesconexion[vpn.id] = intento
        usosCorreo[vpn.id]?.cancelar()
        recuperando.remove(vpn.id)
        caidas.solicitarDesconexion(vpn.id)
        let plazo = plazoDesconexion
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(plazo))
            guard let self, self.intentosDesconexion[vpn.id] == intento, self.desconectando.contains(vpn.id) else { return }
            self.desconexionesAtascadas.insert(vpn.id)
            Log.escribir("desconexion estado=atascada plazo_s=\(Int(plazo))")
        }
        return intento
    }

    /// Resultado de un intento de desconexión. Uno confirmado vale aunque lo
    /// haya relevado un reintento; uno fallido solo cuenta si es el vigente.
    func terminarDesconexion(_ vpn: VPNStatus, intento: Int, resultado: Resultado?, consulta: Resultado?) {
        let vigente = intentosDesconexion[vpn.id] == intento
        // Si ya no hay desconexión pendiente (otro intento o un sondeo la
        // resolvió y quizá se volvió a conectar), este resultado no aplica.
        guard desconectando.contains(vpn.id) else { refrescar(); return }
        if aplicarDesconexionConfirmada(vpn.id, consulta: consulta) {
            desconectando.remove(vpn.id)
            desconexionesAtascadas.remove(vpn.id)
            intentosDesconexion.removeValue(forKey: vpn.id)
        } else if vigente {
            desconectando.remove(vpn.id)
            desconexionesAtascadas.insert(vpn.id)
            caidas.retirarSolicitud(vpn.id)
            let detail = resultado?.error.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            avisar(detail.isEmpty ? "No se pudo confirmar la desconexión de «\(vpn.name)»." : detail,
                   accion: .desconectar(vpn.id))
        }
        refrescar()
    }

    /// Cancelar un túnel recién iniciado y desconectar uno activo deben
    /// invalidar por igual cualquier consulta anterior a su detención.
    func aplicarDesconexionConfirmada(_ id: String, consulta: Resultado?) -> Bool {
        guard let consulta,
              EstadoMotor.confirmaDesconexion([id], codigo: consulta.codigo, salida: consulta.salida),
              let datos = consulta.salida.data(using: .utf8),
              let lista = try? JSONDecoder().decode([VPNStatus].self, from: datos),
              let estado = lista.first(where: { $0.id == id }) else { return false }
        revisionEstado += 1
        if let indice = vpns.firstIndex(where: { $0.id == id }) { vpns[indice] = estado }
        caidas.confirmarDesconexion(id)
        recuperando.remove(id)
        inicioConexion.removeValue(forKey: id)
        cancelacionesSinConfirmar.remove(id)
        estados[id] = .desconectada
        return true
    }

    /// El intento en curso lo pidió `origen`: al confirmarse el túnel se
    /// anota «Conectada por…».
    func atribuirIntento(_ id: String, origen: String) {
        guard Autoria.registrable(origen) else { return }
        autoriasPendientes[id] = origen
    }

    /// Un asistente conectó o desconectó la VPN (solo Codex y Claude Code).
    func registrarAutoria(_ id: String, _ accion: Autoria.Accion, origen: String, fecha: Date = Date()) {
        guard Autoria.registrable(origen) else { autorias.removeValue(forKey: id); return }
        autorias[id] = Autoria(accion: accion, origen: origen, fecha: fecha)
    }

    /// Abrir el panel cuenta como haber visto las caídas actuales: el icono
    /// deja de avisar, la fila conserva Reconectar.
    func marcarCaidasVistas() { caidas.marcarVistas() }

    /// Descarta el aviso de caída o el error de una fila.
    func descartarAviso(_ id: String) {
        recuperando.remove(id)
        caidas.olvidar(id)
        if case .error = estados[id] { estados.removeValue(forKey: id) }
    }

    func cargarConfiguracion() {
        #if DEBUG
        if esMuestra { return }
        #endif
        guard !cargandoConfiguracion, !guardandoConfiguracion else { return }
        cargandoConfiguracion = true
        let errorAnterior = errorCargaConfiguracion
        errorCargaConfiguracion = nil
        let pendientesRegistro = vinculosPorRegistrar
        Task.detached(priority: .utility) {
            let result = try? Self.ejecutar(args: ["config", "list"])
            guard let result, result.codigo == 0,
                  let data = result.salida.data(using: .utf8),
                  let profiles = try? JSONDecoder().decode([VPNProfile].self, from: data) else {
                // nuvexconfig.py rechaza versiones de profiles.json que no conoce:
                // los guardó una Nuvex más nueva y no deben sobrescribirse.
                let masNuevos = result?.error.contains("versión de configuración no compatible") == true
                await MainActor.run {
                    self.cargandoConfiguracion = false
                    self.datosMasNuevos = masNuevos
                    self.avisar(masNuevos
                        ? "Tus conexiones las guardó una versión más nueva de Nuvex. Actualiza Nuvex para usarlas; no se modificarán."
                        : "No se pudo leer la configuración.", accion: masNuevos ? .buscarActualizacion : nil)
                    self.errorCargaConfiguracion = self.ultimoError
                }
                return
            }
            let statuses = Dictionary(uniqueKeysWithValues: profiles.map {
                ($0.id, Self.passwordStatus(id: $0.id, username: $0.username))
            })
            let lectura = RegistroVinculos.leerRegistro(Self.archivoVinculos)
            if lectura == .danado {
                // No se adivina a qué destino pertenece cada contraseña: se
                // pedirán de nuevo antes de usarlas.
                Log.escribir("credenciales estado=registro_danado")
                RegistroVinculos.apartar(Self.archivoVinculos)
            }
            var vinculos = RegistroVinculos.inicial(lectura, perfiles: profiles, estados: statuses)
            let completado = RegistroVinculos.completarPendientes(vinculos, pendientes: pendientesRegistro,
                                                                  perfiles: profiles, estados: statuses)
            var siguenPendientes = completado.vigentes
            if lectura != .valido(vinculos) || !completado.vigentes.isEmpty {
                do {
                    try RegistroVinculos.escribir(completado.vinculos, en: Self.archivoVinculos)
                    vinculos = completado.vinculos
                    siguenPendientes = [:]
                } catch {
                    // Sin escribir, memoria y disco siguen tratándolas como desconocidas.
                    Log.escribir("credenciales estado=vinculos_no_guardados")
                }
            }
            await MainActor.run {
                self.cargandoConfiguracion = false
                if self.ultimoError == errorAnterior { self.ultimoError = nil }
                self.errorCargaConfiguracion = nil
                let primeraCarga = !self.configuracionCargada
                self.profiles = profiles
                self.passwordStatuses = statuses
                self.vinculos = vinculos
                self.vinculosPorRegistrar = siguenPendientes
                self.configuracionCargada = true
                self.datosMasNuevos = false
                self.chequeo?.revisar(self)
                // Una app de barra de menús no abre ventanas por sí sola: sin
                // conexiones, la bienvenida explica dónde está y qué hacer.
                if primeraCarga && profiles.isEmpty { Bienvenida.mostrar(modelo: self) }
            }
        }
    }

    /// Guarda una sola conexión conservando las demás tal como están.
    func guardarConexion(_ perfil: VPNProfile, password: String?,
                         alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)? = nil) {
        var lista = profiles
        if let i = lista.firstIndex(where: { $0.id == perfil.id }) { lista[i] = perfil }
        else { lista.append(perfil) }
        var passwords: [String: String] = [:]
        if let password, !password.isEmpty { passwords[perfil.id] = password }
        guardarPerfiles(lista, passwords: passwords, alFinalizar: alFinalizar)
    }

    nonisolated static var archivoVinculos: URL {
        URL(fileURLWithPath: Paths.userHome + "/Library/Application Support/Nuvex/credenciales.json")
    }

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

    func eliminarConexion(_ id: String) {
        guardarPerfiles(profiles.filter { $0.id != id }, passwords: [:])
    }

    /// Vuelve a la configuración de una copia de seguridad. Antes guarda una
    /// copia del estado actual, para poder deshacerlo.
    func restaurarCopia(_ copia: CopiaSeguridad,
                       alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)? = nil) {
        func rechazar(_ detalle: String) {
            ultimoError = detalle
            alFinalizar?(ResultadoGuardado(id: UUID(), resumen: .init(conexiones: .fallo(detalle)), idsConfirmados: []))
        }
        guard !ocupado, !hayAlgunaConectada, !datosMasNuevos, Preferencias.shared.soloLectura == nil else {
            rechazar("Termina las operaciones y desconecta las VPN antes de restaurar. Los perfiles y ajustes actuales deben poder modificarse.")
            return
        }
        do {
            let preparacion = try PreparacionRestauracion.leer(en: copia.url)
            _ = try Migraciones.crearCopia(etiqueta: "antes-de-restaurar", base: Preferencias.directorio,
                                           perfiles: URL(fileURLWithPath: Paths.perfiles))
            guardarPerfiles(preparacion.perfiles, passwords: [:], ajustes: preparacion.ajustes,
                            politica: .retirarAnterior, alFinalizar: alFinalizar)
        } catch {
            rechazar("No se inició la restauración: \(error.localizedDescription)")
        }
    }

    func guardarPerfiles(_ profiles: [VPNProfile], passwords: [String: String],
                         ajustes: AjustesDelGuardado = .conservar,
                         politica: PoliticaCredencial = .exigirNueva,
                         alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)? = nil) {
        let operacion = UUID()
        func rechazar(_ detalle: String) {
            ultimoError = detalle
            alFinalizar?(ResultadoGuardado(id: operacion,
                resumen: ResumenGuardado(conexiones: .fallo(detalle)), idsConfirmados: []))
        }
        guard configuracionCargada, errorCargaConfiguracion == nil, !cargandoConfiguracion else {
            rechazar("Primero vuelve a cargar tus conexiones. Nuvex no puede modificarlas sin comprobar los datos guardados.")
            return
        }
        guard !guardandoConfiguracion, !instalandoAyudante, !hayConectando,
              recuperando.isEmpty, desconectando.isEmpty else {
            rechazar("Espera a que termine la operación en curso antes de cambiar las conexiones.")
            return
        }
        guard !datosMasNuevos else {
            rechazar("Tus conexiones las guardó una versión más nueva de Nuvex. Actualiza Nuvex para cambiarlas.")
            return
        }
        let profiles = profiles.map(\.normalizado)
        do { try Validacion.validarColeccion(profiles) }
        catch { rechazar(error.localizedDescription); return }
        let migrations = profiles.compactMap { profile -> (old: VPNProfile, new: VPNProfile)? in
            // Solo se corrigen los espacios del usuario: mismo servidor y una
            // contraseña cuyo destino está confirmado.
            guard let previous = self.profiles.first(where: { $0.id == profile.id }),
                  previous.username != profile.username,
                  previous.username.trimmingCharacters(in: .whitespacesAndNewlines) == profile.username,
                  IdentidadCredencial.servidorCanonico(previous.server) == IdentidadCredencial.servidorCanonico(profile.server),
                  VinculoCredencial.vigente(perfil: previous, vinculo: vinculos[profile.id]),
                  passwords[profile.id, default: ""].isEmpty else { return nil }
            return (previous, profile)
        }
        // La contraseña guardada pertenece a un servidor y un usuario. Un cambio
        // de destino exige una contraseña nueva (alta y edición) o retira la
        // anterior (importación y restauración); nunca la reutiliza.
        let plan = PlanCredenciales.calcular(anteriores: self.profiles, nuevos: profiles, contrasenas: passwords,
                                             estados: passwordStatuses, vinculos: vinculos, politica: politica)
        if let rechazo = plan.rechazo {
            rechazar(rechazo)
            return
        }
        if politica == .exigirNueva {
            for profile in profiles {
                if let previous = self.profiles.first(where: { $0.id == profile.id }),
                   previous.username != profile.username,
                   passwords[profile.id, default: ""].isEmpty,
                   !migrations.contains(where: { $0.new.id == profile.id }) {
                    rechazar("Al cambiar el usuario de \(profile.name), escribe la contraseña del nuevo usuario.")
                    return
                }
            }
        }
        let vinculosPrevios = vinculos
        // Una contraseña nueva sustituye a la que quedó sin registrar.
        let pendientesRegistro = vinculosPorRegistrar.filter { passwords[$0.key, default: ""].isEmpty }
        if profiles != self.profiles, let active = vpns.first(where: { $0.connected }) {
            rechazar("Desconecta \(active.name) antes de cambiar las conexiones. Puedes actualizar las contraseñas sin desconectarte.")
            return
        }
        guard let data = try? JSONEncoder().encode(profiles),
              let json = String(data: data, encoding: .utf8),
              let anteriores = try? JSONEncoder().encode(self.profiles),
              let jsonAnterior = String(data: anteriores, encoding: .utf8) else {
            rechazar("No se pudieron preparar las conexiones para guardarlas.")
            return
        }
        let previousProfiles = self.profiles
        // Sin conexiones no hace falta pedir autorización para el ayudante.
        let shouldInstall = !profiles.isEmpty &&
            (profiles != previousProfiles || vpns.isEmpty || vpns.contains { !$0.helperReady })
        let canInstallNow = !hayAlgunaConectada
        guardandoConfiguracion = true
        guardadosIniciados &+= 1
        mensajeConfiguracion = nil
        resumenGuardado = ResumenGuardado(conexiones: .enCurso)
        ultimoError = nil
        // Antes de escribir una contraseña, su vínculo queda «desconocido» en
        // disco. Si el guardado se interrumpe o no se confirma, esa contraseña
        // no se usará con ningún destino hasta volver a escribirla.
        var vinculosEnCurso = vinculosPrevios
        for profile in profiles where !passwords[profile.id, default: ""].isEmpty
            || migrations.contains(where: { $0.new.id == profile.id }) {
            vinculosEnCurso[profile.id] = .desconocida
        }
        let preRegistro = vinculosEnCurso
        let coordinador = CoordinadorGuardado(
            profiles: profiles, passwords: passwords, ajustes: ajustes, politica: politica, migrations: migrations,
            plan: plan, vinculosPrevios: vinculosPrevios, pendientesRegistro: pendientesRegistro,
            preRegistro: preRegistro, previousProfiles: previousProfiles, json: json, jsonAnterior: jsonAnterior,
            shouldInstall: shouldInstall, canInstallNow: canInstallNow)
        Task.detached(priority: .userInitiated) {
            let salida = await coordinador.ejecutar()
            await MainActor.run {
                self.aplicarGuardado(salida, operacion: operacion, profiles: profiles, previousProfiles: previousProfiles,
                                     ajustes: ajustes, shouldInstall: shouldInstall, canInstallNow: canInstallNow,
                                     alFinalizar: alFinalizar)
            }
        }
    }

    /// Aplica en el hilo principal el resultado del coordinador de guardado.
    private func aplicarGuardado(_ salida: CoordinadorGuardado.Salida, operacion: UUID, profiles: [VPNProfile],
                                 previousProfiles: [VPNProfile], ajustes: AjustesDelGuardado,
                                 shouldInstall: Bool, canInstallNow: Bool,
                                 alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)?) {
        guardandoConfiguracion = false
        switch salida {
        case .revertido(let estadosPrevios, let vinculosRevertidos, let detalle):
            mensajeConfiguracion = nil
            passwordStatuses = estadosPrevios
            vinculos = vinculosRevertidos
            let resumen = ResumenGuardado(conexiones: .fallo(detalle))
            resumenGuardado = resumen
            ultimoError = detalle
            refrescar()
            alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: []))
        case .fallido(let failure, let recuperacionFallida):
            mensajeConfiguracion = nil
            let resumen = ResumenGuardado(conexiones: recuperacionFallida ? .pendiente(failure) : .fallo(failure))
            resumenGuardado = resumen
            avisar(recuperacionFallida ? failure : "No se guardaron los cambios: \(failure)", accion: .abrirAjustes(nil))
            if recuperacionFallida { cargarConfiguracion() }
            alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: []))
        case .guardado(let g):
            let keychainErrors = g.erroresLlavero
            let resumen = g.resumen
            resumenGuardado = resumen
            let keychainError = keychainErrors.isEmpty ? nil :
                "Se guardaron las conexiones, pero hubo errores en el Llavero: \(keychainErrors.joined(separator: " "))"
            avisar(keychainError, accion: .abrirAjustes(nil))
            mensajeConfiguracion = keychainErrors.isEmpty ?
                (shouldInstall ? (canInstallNow ? "Cambios guardados. Aplicando…" :
                    "Cambios guardados. Nuvex preparará el ayudante al volver a conectar.") :
                    "Cambios guardados.") : nil
            mensajeAyudante = nil
            for previo in previousProfiles where !ajustes.esRestauracion && !profiles.contains(where: { $0.id == previo.id }) {
                Preferencias.shared.olvidarConexion(previo.id)
            }
            self.profiles = profiles
            passwordStatuses = g.estados
            vinculos = g.vinculos
            vinculosPorRegistrar = g.porRegistrar
            for id in g.contrasenasGuardadas { estados.removeValue(forKey: id) }
            for id in EstadoUI.erroresResueltos(estados, antes: previousProfiles, despues: profiles) {
                estados.removeValue(forKey: id)
            }
            refrescar()
            if shouldInstall && g.prepararAhora {
                instalarAyudante(desdeGuardado: true, errorPrevio: keychainError, alTerminar: { paso in
                    var final = resumen
                    final.ayudante = paso
                    alFinalizar?(ResultadoGuardado(id: operacion, resumen: final, idsConfirmados: Set(profiles.map(\.id))))
                })
            } else {
                alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: Set(profiles.map(\.id))))
            }
        }
    }

}

/// Si el servidor pidió un código durante un intento de conexión.
@MainActor
final class PeticionCodigoIntento {
    var pidio = false
    /// Cuándo pidió el servidor el código.
    var pedidoEn: Date?
    /// Llegada del correo del que salió el código entregado, si salió de uno.
    var llegadaCorreo: Date?

    var lecturaCorreo: LecturaCorreoIntento? {
        guard let llegadaCorreo else { return nil }
        return LecturaCorreoIntento(segundos: pedidoEn.map { max(0, Int(llegadaCorreo.timeIntervalSince($0).rounded())) })
    }
}

/// El código del intento salió de Gmail; `segundos`: lo que tardó el correo.
struct LecturaCorreoIntento: Equatable, Sendable {
    let segundos: Int?
}
