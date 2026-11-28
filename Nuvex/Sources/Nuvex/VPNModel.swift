import AppKit
import SwiftUI

@MainActor
final class VPNModel: ObservableObject {
    @Published var vpns: [VPNStatus] = []
    @Published var profiles: [VPNProfile] = []
    @Published var passwordStatuses: [String: PasswordStatus] = [:]
    @Published var estados: [String: EstadoUI] = [:] { didSet { programarAnuncios() } }
    @Published var ultimoError: String?
    @Published var errorConsulta: String?
    /// Motivo de la última consulta fallida; distingue un ayudante que no
    /// responde (hay que prepararlo) de un fallo transitorio (basta reintentar).
    @Published var falloConsulta: ConsultaEstadoMotor.Fallo?
    /// Destino para el que se escribió cada contraseña guardada.
    @Published private(set) var vinculos: [String: IdentidadCredencial] = [:]
    /// Consultas de estado terminadas, válidas o fallidas. Permite esperar una
    /// respuesta nueva en lugar de usar la última conocida.
    @Published private(set) var consultasTerminadas = 0
    /// VPN que se cayeron sin que el usuario lo pidiera, con la hora del aviso.
    @Published var desconexiones: [String: Date] = [:]
    @Published var mensajeAyudante: String?
    @Published var instalandoAyudante = false
    @Published var guardandoConfiguracion = false
    @Published var mensajeConfiguracion: String?
    /// Resultado del último guardado, paso a paso.
    @Published var resumenGuardado: ResumenGuardado?
    @Published var settingsTargetID: String?
    /// Página de Ajustes que debe mostrarse al abrir la ventana.
    @Published var paginaDestino: PaginaAjustes?
    @Published private(set) var configuracionCargada = false
    @Published private(set) var cargandoConfiguracion = false
    @Published private(set) var errorCargaConfiguracion: String?
    @Published private(set) var desconectando: Set<String> = []
    @Published private(set) var recuperando: Set<String> = []
    private var recuperacion = RecuperacionConexion()
    private var redDisponible = false
    private let permiteRecuperacion: @MainActor () -> Bool
    private let notificarDesconexion: @MainActor (VPNStatus, Date) -> Void
    private var caidasNotificadas: [String: Date] = [:]
    /// Los datos los guardó una versión más nueva de Nuvex: no se modifican.
    @Published private(set) var datosMasNuevos = false
    private(set) var actualizaciones: Actualizaciones?
    private(set) var chequeo: ChequeoActualizacion?
    private(set) var control: ControlRemoto?
    private var cicloVida: CicloVidaMac?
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
    private var desconexionSolicitada: Set<String> = []
    /// Cambia al despertar o al cambiar la red. Una recuperación solo se programa
    /// con una consulta válida iniciada después del último cambio.
    private var generacionRed = 0
    private var generacionConsultada = 0
    private var generacionRecuperacion: [String: Int] = [:]
    private(set) var faltas: [String: Int] = [:]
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
        VPNNotifications.shared.reconnect = { [weak self] id in
            Task { @MainActor in self?.reconectarDesdeAviso(id) }
        }
        VPNNotifications.shared.ignorar = { [weak self] id in
            Task { @MainActor in self?.descartarAviso(id) }
        }
        VPNNotifications.shared.abrirAjustes = { [weak self] id in
            Task { @MainActor in
                guard let self else { return }
                AperturaAjustes.abrir(self, conexion: id)
            }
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
                Preferencias.shared.ajustes.correo[solicitud.perfilID].map {
                    (AtribucionCodigo.filtro(remitente: $0.remitente), solicitud.inicio)
                }
            }
        }
        // El panel del código busca en Gmail si la conexión lo tiene configurado.
        SolicitudCodigo.lector = { perfilID, desde, alCambiar in
            guard let config = Preferencias.shared.ajustes.correo[perfilID] else { return .noConfigurado }
            guard !config.remitente.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .problema(.remitenteNoConfigurado)
            }
            if let problema = CuentaGoogle.shared.problemaParaLeerCorreo { return .problema(problema) }
            return .disponible(cuenta: CuentaGoogle.shared.correo ?? "Gmail",
                              tarea: Task { await LectorGmail.esperar(config, desde: desde, alCambiar: alCambiar) })
        }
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
        return Formato.conteoPanel(
            conectadas: Set(vpns.filter(\.connected).map(\.id)),
            conectando: ids.filter { estado(id: $0) == .conectando || recuperando.contains($0) },
            desconectando: desconectando)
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
    /// Una caída o un fallo de conexión: el icono de la barra lo señala.
    var requiereAtencion: Bool {
        !desconexiones.isEmpty || errorConsulta != nil || errorCargaConfiguracion != nil || estados.values.contains {
            if case .error = $0 { return true } else { return false }
        }
    }
    /// Las conexiones desactivadas se conservan pero no aparecen en el panel.
    var vpnsVisibles: [VPNStatus] { vpns.filter(\.enabled) }
    var ayudanteListo: Bool? { vpns.first?.helperReady }

    var avisoConvivencia: String? {
        let activeIds = Set(vpns.filter { $0.connected }.map(\.id))
        guard activeIds.count > 1 else { return nil }
        let activeProfiles = profiles.filter { activeIds.contains($0.id) }
        var shared: [String] = []
        if activeProfiles.filter(\.manageRoutes).count > 1 { shared.append("rutas") }
        if activeProfiles.filter(\.manageDNS).count > 1 { shared.append("DNS") }
        guard !shared.isEmpty else { return nil }
        return "Varias VPN administran \(shared.joined(separator: " y ")). Si sus redes se superponen, ajusta las opciones de red."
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
        guard errorConsulta != nil else { return reconciliando ? .comprobando : nil }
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
    func estadoEfectivo(_ vpn: VPNStatus) -> EstadoEfectivo {
        EstadoEfectivo.calcular(.init(
            estado: estado(vpn), configurada: vpn.configured, ayudanteListo: vpn.helperReady,
            contrasena: passwordStatuses[vpn.id], credencialVigente: credencialVigente(vpn.id),
            consulta: motivoSinComprobar, desconectando: desconectando.contains(vpn.id),
            esperandoCodigo: esperandoCodigo.contains(vpn.id), recuperando: recuperando.contains(vpn.id),
            conectandoDesde: inicioConexion[vpn.id], caida: desconexiones[vpn.id], inicioTunel: vpn.inicio))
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
        let anteriores = Dictionary(uniqueKeysWithValues: vpns.map { ($0.id, $0) })
        for vpn in lista {
            if vpn.connected {
                faltas.removeValue(forKey: vpn.id)
                caidasNotificadas.removeValue(forKey: vpn.id)
                recuperando.remove(vpn.id)
                reconexionesDesdeAviso.remove(vpn.id)
                desconexiones.removeValue(forKey: vpn.id)
                VPNNotifications.shared.clear(id: vpn.id)
                continue
            }
            if desconexionSolicitada.remove(vpn.id) != nil {
                faltas.removeValue(forKey: vpn.id)
                continue
            }
            // Un intento nuevo no hereda una caída parcialmente observada.
            guard !conexionEnCurso(vpn.id) else { continue }
            if let caida = desconexiones[vpn.id] {
                if !programarRecuperacion(vpn) { notificarCaidaSiHaceFalta(vpn, fecha: caida) }
                continue
            }
            if anteriores[vpn.id]?.connected == true || faltas[vpn.id] != nil {
                faltas[vpn.id, default: 0] += 1
                if faltas[vpn.id] == 2 {
                    let fecha = Date()
                    desconexiones[vpn.id] = fecha
                    if !programarRecuperacion(vpn) { notificarCaidaSiHaceFalta(vpn, fecha: fecha) }
                }
            }
        }
    }

    private func notificarCaidaSiHaceFalta(_ vpn: VPNStatus, fecha: Date) {
        guard caidasNotificadas[vpn.id] != fecha else { return }
        caidasNotificadas[vpn.id] = fecha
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
        reconciliando = true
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
            && !desconectando.contains(vpn.id) && !desconexionSolicitada.contains(vpn.id)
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
        desconexiones.removeValue(forKey: vpn.id)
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

    func conectar(_ vpn: VPNStatus) {
        // Sin perfiles y vínculos cargados no se sabe para qué destino es la
        // contraseña guardada.
        guard configuracionCargada, errorCargaConfiguracion == nil,
              profiles.contains(where: { $0.id == vpn.id }) else {
            ultimoError = "Espera a que se carguen tus conexiones antes de conectar."
            return
        }
        guard errorConsulta == nil else {
            ultimoError = "Vuelve a comprobar el estado antes de conectar."
            refrescar()
            return
        }
        guard !vpn.connected, estado(vpn) != .conectando,
              !desconectando.contains(vpn.id), !instalandoAyudante else { return }
        recuperando.remove(vpn.id)
        recuperacion.permitirNuevoIntento(vpn.id)
        desconexionSolicitada.remove(vpn.id)
        guard !guardandoConfiguracion else {
            ultimoError = "Espera a que termine de guardarse la configuración antes de conectar."
            return
        }
        guard vpn.enabled, vpn.configured else {
            estados[vpn.id] = .error(Fallo(titulo: "Falta configurar la conexión",
                                           detalle: "Completa el servidor y el usuario en Ajustes.",
                                           accion: .ajustes("Ajustes…")))
            return
        }
        guard credencialVigente(vpn.id) else {
            estados[vpn.id] = .error(.credencialDeOtroDestino)
            return
        }
        guard estado(vpn) != .conectando else { return }
        desconexiones.removeValue(forKey: vpn.id)
        faltas.removeValue(forKey: vpn.id)
        caidasNotificadas.removeValue(forKey: vpn.id)
        canceladas.remove(vpn.id)
        cancelacionesSinConfirmar.remove(vpn.id)
        if !vpn.helperReady {
            instalarAyudante(conectarDespues: vpn)
            return
        }
        iniciarConexion(vpn)
    }

    func prepararUsoCorreo(para id: String,
                          alConsumir: @escaping @MainActor (MensajeCodigoGmail) -> Void) -> UsoCorreoGmail {
        usosCorreo[id]?.cancelar()
        let uso = UsoCorreoGmail(alConsumir: alConsumir)
        usosCorreo[id] = uso
        return uso
    }

    private func iniciarConexion(_ vpn: VPNStatus, automaticamente: Bool = false) {
        guard estado(vpn) != .conectando else { return }
        let inicioIntento = Date()
        faltas.removeValue(forKey: vpn.id)
        caidasNotificadas.removeValue(forKey: vpn.id)
        let usoCorreo = prepararUsoCorreo(para: vpn.id) { mensaje in
            Task { await CuentaGoogle.shared.moverCorreoUsado(mensaje) }
        }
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
            let resultado = await Self.conectarProceso(id: vpn.id, name: vpn.name, sinInteraccion: automaticamente,
                alEntregarCodigo: { usoCorreo.registrarEntrega($0) })
            await MainActor.run {
                self.finalizarIntentoConexion(vpn, inicioIntento: inicioIntento, resultado: resultado,
                                              usoCorreo: usoCorreo, automaticamente: automaticamente)
            }
        }
    }

    func finalizarIntentoConexion(_ vpn: VPNStatus, inicioIntento: Date,
                                  resultado: Result<Void, ErrorVPN>, usoCorreo: UsoCorreoGmail,
                                  automaticamente: Bool = false) {
        guard self.usosCorreo[vpn.id] === usoCorreo else { usoCorreo.cancelar(); return }
        // El resultado de este intento resuelve la cancelación pedida, salvo
        // que siga en marcha una detención aparte: esa la resuelve su `stop`.
        if !self.desconectando.contains(vpn.id) { self.cancelando.remove(vpn.id) }
        if case .failure(let e) = resultado, let consulta = e.detencionConfirmada,
           self.inicioConexion[vpn.id] == nil
            || VigenciaIntentoConexion.corresponde(inicioIntento, al: self.inicioConexion[vpn.id]) {
            // Invalida las consultas anteriores a la detención: ninguna puede
            // volver a mostrar conectado un túnel ya detenido.
            _ = self.aplicarDesconexionConfirmada(vpn.id, consulta: .init(salida: consulta.salida, error: "",
                                                                          codigo: consulta.codigo))
        }
        guard VigenciaIntentoConexion.corresponde(inicioIntento, al: self.inicioConexion[vpn.id]) else {
            // `list` puede haber confirmado antes de volver el proceso.
            if case .success = resultado, self.estados[vpn.id] == .conectada,
               !self.canceladas.contains(vpn.id), !self.desconectando.contains(vpn.id) {
                usoCorreo.confirmarProceso()
                self.refrescar()
            } else if case .failure(let e) = resultado, self.inicioConexion[vpn.id] == nil,
                      !self.desconectando.contains(vpn.id) {
                usoCorreo.cancelar()
                // Una cancelación sigue siendo de esta persona aunque otra
                // consulta haya retirado el intento: su resultado se muestra.
                if e.fallo == .cancelacionSinConfirmar {
                    self.registrarCancelacionSinConfirmar(vpn.id)
                    self.refrescar()
                } else if e.fallo?.codigo == .cancelada {
                    self.canceladas.insert(vpn.id)
                }
            } else { usoCorreo.cancelar() }
            return
        }
        switch resultado {
        case .success:
            usoCorreo.confirmarProceso()
            // El ayudante ya vio el túnel activo, pero el estado público
            // se confirma con `list`. Se conserva «conectando» para no
            // abrir un hueco falso de «desconectada» entre ambas cosas.
            self.reconexionesDesdeAviso.remove(vpn.id)
            self.agotarConfirmacionSiNoAparece(vpn, intento: inicioIntento)
        case .failure(let e) where e.fallo == .cancelacionSinConfirmar:
            usoCorreo.cancelar()
            self.inicioConexion.removeValue(forKey: vpn.id)
            self.reconexionesDesdeAviso.remove(vpn.id)
            self.registrarCancelacionSinConfirmar(vpn.id)
        case .failure(let e) where e.fallo?.codigo == .cancelada:
            usoCorreo.cancelar()
            self.inicioConexion.removeValue(forKey: vpn.id)
            self.estados.removeValue(forKey: vpn.id)
            self.reconexionesDesdeAviso.remove(vpn.id)
            self.canceladas.insert(vpn.id)
        case .failure(let e):
            usoCorreo.cancelar()
            self.inicioConexion.removeValue(forKey: vpn.id)
            self.estados[vpn.id] = .error(e.falloParaFila)
            let avisarAutomaticamente = automaticamente &&
                (EntornoNuvex.defaults.object(forKey: "avisarDesconexion") as? Bool ?? true)
            if self.reconexionesDesdeAviso.remove(vpn.id) != nil || avisarAutomaticamente {
                VPNNotifications.shared.reconexionFallida(id: vpn.id, name: vpn.name, fallo: e.falloParaFila)
            }
        }
        self.refrescar()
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
        }
    }

    /// Cancela un intento de conexión en curso. Detiene el túnel a medio
    /// establecer; las VPN ya conectadas no se tocan.
    func cancelarConexion(_ id: String) {
        if recuperando.remove(id) != nil {
            // La desconexión explícita debe impedir que otro cambio de red
            // vuelva a programar la recuperación de esta misma caída.
            desconexiones.removeValue(forKey: id)
            faltas.removeValue(forKey: id)
            caidasNotificadas.removeValue(forKey: id)
            canceladas.insert(id)
            VPNNotifications.shared.clear(id: id)
            return
        }
        // La operación real prevalece sobre la representación visual: si un
        // error de consulta cambió la fila, la espera de OTP aún debe poder
        // cancelarse y limpiar su proceso.
        guard conexionEnCurso(id) else { return }
        usosCorreo[id]?.cancelar()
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
    }

    func conexionEnCurso(_ id: String) -> Bool {
        recuperando.contains(id) || inicioConexion[id] != nil || estados[id] == .conectando || SolicitudCodigo.abiertas[id] != nil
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
                    let installError = detail.isEmpty ?
                        "No se pudo instalar el ayudante (código \(result.codigo))." :
                        "No se pudo instalar el ayudante: \(detail)."
                    self.ultimoError = result.codigo == 0 ? errorPrevio :
                        [errorPrevio, installError].compactMap { $0 }.joined(separator: " ")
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
                    self.ultimoError = [errorPrevio, error.localizedDescription]
                        .compactMap { $0 }.joined(separator: " ")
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
        guard !desconexionSolicitada.contains(vpn.id), desconectando.insert(vpn.id).inserted else { return }
        usosCorreo[vpn.id]?.cancelar()
        recuperando.remove(vpn.id)
        desconexionSolicitada.insert(vpn.id)
        desconexiones.removeValue(forKey: vpn.id)
        Task.detached(priority: .userInitiated) {
            let resultado = try? Self.ejecutar(args: ["stop", vpn.id])
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.desconectando.remove(vpn.id)
                if !self.aplicarDesconexionConfirmada(vpn.id, consulta: consulta) {
                    self.desconexionSolicitada.remove(vpn.id)
                    let detail = resultado?.error.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    self.ultimoError = detail.isEmpty ? "No se pudo confirmar la desconexión. Vuelve a intentarlo." : detail
                }
                self.refrescar()
            }
        }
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
        desconexionSolicitada.remove(id)
        recuperando.remove(id)
        desconexiones.removeValue(forKey: id)
        faltas.removeValue(forKey: id)
        inicioConexion.removeValue(forKey: id)
        cancelacionesSinConfirmar.remove(id)
        estados[id] = .desconectada
        return true
    }

    /// Descarta el aviso de caída o el error de una fila.
    func descartarAviso(_ id: String) {
        recuperando.remove(id)
        desconexiones.removeValue(forKey: id)
        faltas.removeValue(forKey: id)
        caidasNotificadas.removeValue(forKey: id)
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
                    self.ultimoError = masNuevos
                        ? "Tus conexiones las guardó una versión más nueva de Nuvex. Actualiza Nuvex para usarlas; no se modificarán."
                        : "No se pudo leer la configuración."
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
    func marcarDesconectandoDeMuestra(_ id: String, _ activo: Bool) {
        if activo { desconectando.insert(id) } else { desconectando.remove(id) }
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
        Task.detached(priority: .userInitiated) {
            var stagedMigrations: [VPNProfile] = []
            var configurationSaved = false
            var pasoAjustes: ResumenGuardado.Paso = .noAplica
            do {
                if preRegistro != vinculosPrevios {
                    do { try RegistroVinculos.escribir(preRegistro, en: Self.archivoVinculos) }
                    catch {
                        throw ErrorVPN(mensaje: "No se pudo preparar el registro de contraseñas de Nuvex. Revisa el acceso a la carpeta de datos de Nuvex y vuelve a intentarlo.")
                    }
                }
                for migration in migrations {
                    guard Self.passwordStatus(id: migration.old.id, username: migration.new.username) == .missing else {
                        throw ErrorVPN(mensaje: "Ya existe una contraseña para el usuario corregido de \(migration.new.name). Escribe la contraseña en Ajustes para elegir cuál conservar.")
                    }
                    let password = try await Self.leerDelLlavero(id: migration.old.id,
                        name: migration.old.name,
                        reason: "Migrar la contraseña guardada de \(migration.old.name) al usuario corregido")
                    try Self.guardarEnLlavero(password, profile: migration.new)
                    stagedMigrations.append(migration.new)
                    guard Self.passwordStatus(id: migration.new.id, username: migration.new.username) == .saved else {
                        throw ErrorVPN(mensaje: "No se pudo verificar la contraseña migrada de \(migration.new.name).")
                    }
                }
                if ajustes.esRestauracion {
                    try await PersistenciaRestauracion.aplicar(
                        perfiles: { try Self.escribirPerfiles(json) },
                        ajustes: {
                            _ = try await ajustes.aplicar(en: Preferencias.shared, ids: Set(profiles.map(\.id)))
                        },
                        revertir: { try Self.escribirPerfiles(jsonAnterior) })
                    pasoAjustes = .hecho
                } else {
                    try Self.escribirPerfiles(json)
                }
                configurationSaved = true
                var keychainErrors: [String] = []
                var savedPasswordIDs = Set(migrations.map { $0.new.id })
                for profile in profiles {
                    if let password = passwords[profile.id], !password.isEmpty {
                        do {
                            try Self.guardarEnLlavero(password, profile: profile)
                            savedPasswordIDs.insert(profile.id)
                        }
                        catch { keychainErrors.append("No se guardó la contraseña de \(profile.name).") }
                    }
                }
                // Un cambio de destino cuya contraseña nueva no se pudo escribir
                // no se aplica: se recupera la conexión anterior con su acceso.
                let destinoSinContrasena = plan.identidadCambiada.filter {
                    !passwords[$0, default: ""].isEmpty && !savedPasswordIDs.contains($0)
                }
                if politica == .exigirNueva, !ajustes.esRestauracion, !destinoSinContrasena.isEmpty {
                    var revertido = true
                    do { try Self.escribirPerfiles(jsonAnterior) } catch { revertido = false }
                    if revertido {
                        // Una contraseña nueva escrita para un destino que no se
                        // aplicó no debe quedar asociada al perfil anterior: su
                        // vínculo queda desconocido aunque no se pueda borrar.
                        // Con el mismo usuario reemplazó a la anterior, así que
                        // esa contraseña hay que volver a escribirla.
                        var vinculosRevertidos = vinculosPrevios
                        var reescribir: [String] = []
                        for id in savedPasswordIDs {
                            guard let previo = previousProfiles.first(where: { $0.id == id }) else { continue }
                            if plan.identidadCambiada.contains(id) {
                                vinculosRevertidos[id] = .desconocida
                                if let nuevo = profiles.first(where: { $0.id == id }) {
                                    try? Self.eliminarDelLlavero(profile: nuevo)
                                    if nuevo.username == previo.username { reescribir.append(previo.name) }
                                }
                            } else {
                                vinculosRevertidos[id] = IdentidadCredencial(previo)
                            }
                        }
                        do { try RegistroVinculos.escribir(vinculosRevertidos, en: Self.archivoVinculos) }
                        catch { Log.escribir("credenciales estado=vinculos_no_guardados") }
                        let nombres = profiles.filter { destinoSinContrasena.contains($0.id) }.map(\.name)
                        let detalle = "No se aplicó el cambio de \(nombres.joined(separator: ", ")): no se pudo guardar la contraseña nueva en el Llavero. Se conserva la conexión anterior."
                            + (reescribir.isEmpty ? "" : " Vuelve a escribir la contraseña de \(reescribir.joined(separator: ", ")).")
                        let estadosPrevios = Dictionary(uniqueKeysWithValues: previousProfiles.map {
                            ($0.id, Self.passwordStatus(id: $0.id, username: $0.username))
                        })
                        await MainActor.run {
                            self.guardandoConfiguracion = false
                            self.mensajeConfiguracion = nil
                            self.passwordStatuses = estadosPrevios
                            self.vinculos = vinculosRevertidos
                            let resumen = ResumenGuardado(conexiones: .fallo(detalle))
                            self.resumenGuardado = resumen
                            self.ultimoError = detalle
                            self.refrescar()
                            alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: []))
                        }
                        return
                    }
                    keychainErrors.append("No se pudo recuperar la conexión anterior; Nuvex no usará la contraseña guardada con el destino nuevo.")
                }
                var vinculosNuevos = vinculosPrevios
                for previo in plan.retirar {
                    do { try Self.eliminarDelLlavero(profile: previo) }
                    catch {
                        keychainErrors.append("No se pudo retirar la contraseña anterior de \(previo.name). Nuvex no la usará con el servidor nuevo.")
                    }
                }
                // Mientras no haya contraseña nueva, el vínculo sigue en el destino
                // anterior: si la entrada no se pudo retirar, no se usará.
                for id in plan.identidadCambiada where !savedPasswordIDs.contains(id) {
                    if vinculosNuevos[id] == nil, let previo = previousProfiles.first(where: { $0.id == id }) {
                        vinculosNuevos[id] = IdentidadCredencial(previo)
                    }
                }
                if !ajustes.esRestauracion {
                    do { pasoAjustes = try await ajustes.aplicar(en: Preferencias.shared, ids: Set(profiles.map(\.id))) }
                    catch { pasoAjustes = .fallo(error.localizedDescription) }
                }
                if keychainErrors.isEmpty {
                    for migration in migrations {
                        do { try Self.eliminarDelLlavero(profile: migration.old) }
                        catch { keychainErrors.append("No se pudo retirar la entrada antigua del Llavero de \(migration.new.name).") }
                    }
                    for previous in previousProfiles where !profiles.contains(where: {
                        $0.id == previous.id && $0.username == previous.username
                    }) && !migrations.contains(where: { $0.old.id == previous.id }) {
                        do { try Self.eliminarDelLlavero(profile: previous) }
                        catch { keychainErrors.append(error.localizedDescription) }
                    }
                }
                for profile in profiles {
                    do { try Self.actualizarEtiquetaDelLlavero(profile: profile) }
                    catch {
                        // La etiqueta es metadato descriptivo: su fallo no debe
                        // invalidar una contraseña que sigue siendo utilizable.
                        Log.escribir("no se actualizó la etiqueta del Llavero de \(profile.id): \(error.localizedDescription)")
                    }
                }
                let statuses = Dictionary(uniqueKeysWithValues: profiles.map {
                    ($0.id, Self.passwordStatus(id: $0.id, username: $0.username))
                })
                for profile in profiles where savedPasswordIDs.contains(profile.id) {
                    if statuses[profile.id] != .saved {
                        // Se escribió una contraseña nueva que no se pudo
                        // confirmar: nunca se restaura el destino anterior.
                        keychainErrors.append("No se pudo confirmar la contraseña de \(profile.name) en el Llavero.")
                        vinculosNuevos[profile.id] = .desconocida
                    } else {
                        vinculosNuevos[profile.id] = IdentidadCredencial(profile)
                    }
                }
                vinculosNuevos = RegistroVinculos.completar(vinculosNuevos, perfiles: profiles, estados: statuses)
                let anteriores = RegistroVinculos.completarPendientes(vinculosNuevos, pendientes: pendientesRegistro,
                                                                      perfiles: profiles, estados: statuses)
                vinculosNuevos = anteriores.vinculos
                var porRegistrar: [String: IdentidadCredencial] = [:]
                do { try RegistroVinculos.escribir(vinculosNuevos, en: Self.archivoVinculos) }
                catch {
                    // En disco queda el pre-registro: las contraseñas nuevas
                    // figuran como desconocidas. La memoria aplica lo mismo y
                    // conserva qué destino tenían para registrarlo después.
                    Log.escribir("credenciales estado=vinculos_no_guardados")
                    for (id, identidad) in vinculosNuevos where identidad != .desconocida
                        && (preRegistro[id] == .desconocida || anteriores.vigentes[id] != nil) {
                        porRegistrar[id] = identidad
                    }
                    vinculosNuevos = preRegistro
                    for id in porRegistrar.keys { vinculosNuevos[id] = .desconocida }
                }
                let pendientes = profiles.filter { plan.pendientes.contains($0.id) && !savedPasswordIDs.contains($0.id) }
                let sinRegistrar = profiles.filter { porRegistrar[$0.id] != nil }.map(\.name)
                let pasoContrasenas: ResumenGuardado.Paso = !keychainErrors.isEmpty
                    ? .fallo(keychainErrors.joined(separator: " ") + " Vuelve a pulsar Guardar para reintentarlo.")
                    : !sinRegistrar.isEmpty
                        ? .pendiente("La contraseña de \(sinRegistrar.joined(separator: ", ")) está en el Llavero, pero Nuvex no pudo anotar a qué servidor pertenece y no la usará hasta conseguirlo. Lo reintentará al abrir Ajustes o al guardar; si cierras Nuvex antes, vuelve a escribirla.")
                    : !pendientes.isEmpty
                        ? .pendiente("Añade la contraseña de \(pendientes.map(\.name).joined(separator: ", ")): cambió su servidor o usuario y Nuvex no reutiliza la anterior.")
                    : savedPasswordIDs.isEmpty ? .noAplica : .hecho
                let prepararAhora = canInstallNow && keychainErrors.isEmpty
                let pasoAyudante: ResumenGuardado.Paso = !shouldInstall ? .noAplica
                    : prepararAhora ? .enCurso
                    : .pendiente(keychainErrors.isEmpty
                        ? "Hay una VPN conectada; Nuvex lo preparará la próxima vez que conectes."
                        : "Primero vuelve a guardar la contraseña; después se preparará la conexión.")
                let resumen = ResumenGuardado(conexiones: .hecho, contrasenas: pasoContrasenas,
                    ayudante: pasoAyudante, ajustes: pasoAjustes)
                await MainActor.run {
                    self.guardandoConfiguracion = false
                    self.resumenGuardado = resumen
                    let keychainError = keychainErrors.isEmpty ? nil :
                        "Se guardaron las conexiones, pero hubo errores en el Llavero: \(keychainErrors.joined(separator: " "))"
                    self.ultimoError = keychainError
                    self.mensajeConfiguracion = keychainErrors.isEmpty ?
                        (shouldInstall ? (canInstallNow ? "Cambios guardados. Aplicando…" :
                            "Cambios guardados. Nuvex preparará el ayudante al volver a conectar.") :
                            "Cambios guardados.") : nil
                    self.mensajeAyudante = nil
                    for previo in previousProfiles where !ajustes.esRestauracion && !profiles.contains(where: { $0.id == previo.id }) {
                        Preferencias.shared.olvidarConexion(previo.id)
                    }
                    self.profiles = profiles
                    self.passwordStatuses = statuses
                    self.vinculos = vinculosNuevos
                    self.vinculosPorRegistrar = porRegistrar
                    for id in savedPasswordIDs { self.estados.removeValue(forKey: id) }
                    for id in EstadoUI.erroresResueltos(self.estados, antes: previousProfiles, despues: profiles) {
                        self.estados.removeValue(forKey: id)
                    }
                    self.refrescar()
                    if shouldInstall && prepararAhora {
                        self.instalarAyudante(desdeGuardado: true, errorPrevio: keychainError, alTerminar: { paso in
                            var final = resumen
                            final.ayudante = paso
                            alFinalizar?(ResultadoGuardado(id: operacion, resumen: final, idsConfirmados: Set(profiles.map(\.id))))
                        })
                    } else {
                        alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: Set(profiles.map(\.id))))
                    }
                }
            } catch {
                var rollbackFailed = false
                let recuperacionFallida = error is PersistenciaRestauracion.RecuperacionFallida
                // Las contraseñas se escriben después de guardar las conexiones:
                // si no se llegó ahí, los vínculos anteriores siguen siendo ciertos.
                if !configurationSaved, preRegistro != vinculosPrevios {
                    do { try RegistroVinculos.escribir(vinculosPrevios, en: Self.archivoVinculos) }
                    catch { Log.escribir("credenciales estado=vinculos_no_restaurados") }
                }
                if !configurationSaved && !recuperacionFallida {
                    for profile in stagedMigrations.reversed() {
                        do { try Self.eliminarDelLlavero(profile: profile) }
                        catch { rollbackFailed = true }
                    }
                }
                let failure = error.localizedDescription + (rollbackFailed ?
                    " También quedó una entrada nueva en el Llavero; revisa la contraseña de esta conexión antes de reintentar." : "")
                await MainActor.run {
                    self.guardandoConfiguracion = false
                    self.mensajeConfiguracion = nil
                    let resumen = ResumenGuardado(conexiones: recuperacionFallida ? .pendiente(failure) : .fallo(failure))
                    self.resumenGuardado = resumen
                    self.ultimoError = recuperacionFallida ? failure : "No se guardaron los cambios: \(failure)"
                    if recuperacionFallida { self.cargarConfiguracion() }
                    alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: []))
                }
            }
        }
    }

    nonisolated private static func escribirPerfiles(_ json: String) throws {
        let resultado = try ejecutar(args: ["config", "set-all", json])
        guard resultado.codigo == 0 else {
            let detalle = resultado.error.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ErrorVPN(mensaje: detalle.isEmpty ? "No se guardaron las conexiones (código \(resultado.codigo))." : detalle)
        }
    }
}
