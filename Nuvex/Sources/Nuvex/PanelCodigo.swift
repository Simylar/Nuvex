import AppKit
import SwiftUI

/// Código de verificación encontrado por una fuente automática.
struct CodigoRecibido: Equatable, Sendable {
    let codigo: String
    /// Quién lo envió, para mostrarlo ("noreply@empresa.com").
    let remitente: String
    var mensaje: MensajeCodigoGmail? = nil
    /// Hora en que Gmail recibió el correo, para detectar un correo tardío.
    var llegada: Date? = nil
}

/// Pide el código de verificación de una conexión. Compiten varias fuentes y
/// gana la primera: la persona escribiéndolo, el lector de correo y un
/// asistente o la Terminal con `nuvex code`. No guarda el código.
@MainActor
final class SolicitudCodigo: ObservableObject, Identifiable {
    enum EstadoCorreo: Equatable {
        case noConfigurado
        /// `aviso`: un problema pasajero mientras se sigue buscando.
        case buscando(desde: Date, cuenta: String, aviso: ProblemaGmail? = nil)
        case encontrado(remitente: String)
        case sinResultado(String)
        /// No se pudo leer el correo; la persona puede resolverlo y reintentar.
        case problema(ProblemaGmail)
        /// Llegó un código que no se puede atribuir a este intento: no se
        /// envía ni se rellena; la persona escribe el suyo.
        case ambiguo(String)
    }

    /// Fuente automática de códigos (la añade la lectura de Gmail).
    /// Distingue una conexión sin lector de un problema antes de iniciar la búsqueda.
    typealias Lector = @MainActor (_ perfilID: String, _ desde: Date,
                                   _ alCambiar: @escaping @MainActor (ProblemaGmail?) -> Void)
        -> InicioLectura
    enum InicioLectura {
        case noConfigurado
        case problema(ProblemaGmail)
        case disponible(cuenta: String, tarea: Task<LectorGmail.Resultado, Never>)
        /// La conexión no lee Gmail, pero hay una cuenta conectada: se busca el
        /// correo de Fortinet solo para proponerlo. Nunca se envía solo.
        case descubrir(cuenta: String, tarea: Task<LectorGmail.Resultado, Never>)
    }
    static var lector: Lector?
    /// Un código que llegó a Gmail sin que la conexión lo leyera: su remitente
    /// y los segundos desde que el servidor lo pidió.
    static var alDetectarCorreo: (@MainActor (_ perfilID: String, _ remitente: String, _ segundos: Int?) -> Void)?
    /// La persona aceptó leer de Gmail los próximos códigos de la conexión.
    static var alActivarLectura: (@MainActor (_ perfilID: String) -> Bool)?
    /// La persona desmarcó leerlos: no se vuelve a proponer. Devuelve si
    /// la decisión quedó guardada.
    static var alRechazarLectura: (@MainActor (_ perfilID: String) -> Bool)?
    /// Segundos que suele tardar el correo de la conexión, si se conocen.
    static var segundosHabituales: (@MainActor (_ perfilID: String) -> Int?)?
    /// Abre Google para iniciar sesión desde esta ventana; `pista`: la cuenta
    /// guardada, que Google propone. Devuelve el intento, o nil si no empezó.
    static var iniciarGoogle: (@MainActor (_ pista: String?) -> UUID?)?
    /// Se puede iniciar sesión ahora: hay cliente, el Llavero responde y no
    /// hay otra operación de la cuenta en curso.
    static var puedeIniciarGoogle: (@MainActor () -> Bool)?
    /// La cuenta guardada, también si caducó, para proponerla en Google.
    static var cuentaGuardada: (@MainActor () -> String?)?
    /// Sin cuenta de Google: se ofrece leer el código de Gmail salvo que la
    /// persona ya lo rechazara en esta conexión.
    static var ofrecerGmail: (@MainActor (_ perfilID: String) -> Bool)?
    /// La conexión no rechazó la lectura: lo decidido al volver de Google
    /// manda sobre lo que se pulsó antes de ir.
    static var lecturaPermitida: (@MainActor (_ perfilID: String) -> Bool)?
    /// La sesión de Google se puede leer si macOS da permiso (un diálogo).
    static var puedePermitirGmail: (@MainActor () -> Bool)?
    /// Pide ese permiso y espera; verdadero si la sesión quedó legible.
    static var permitirGmail: (@MainActor () async -> Bool)?

    /// Solicitudes abiertas, por conexión, para que `nuvex code` pueda responder.
    /// Cada cambio se anuncia con `.solicitudCodigoCambio`.
    private(set) static var abiertas: [String: SolicitudCodigo] = [:]
    /// «Leerlo de Gmail…» cuya ventana se cerró antes de volver de Google:
    /// la decisión de la persona se aplica igualmente a la conexión.
    private static var activacionesPendientes: [UUID: String] = [:]

    let perfilID: String
    let nombre: String
    let inicio: Date
    @Published var codigo = ""
    @Published private(set) var estadoCorreo: EstadoCorreo = .noConfigurado
    /// Código del correo a punto de enviarse; se puede detener.
    @Published private(set) var envioAutomatico: CodigoRecibido?
    /// El código llegó a Gmail sin que la conexión lo leyera: se propone, y se
    /// ofrece leer los próximos (`leerSiempre`).
    @Published private(set) var propuestoDelCorreo = false
    @Published var leerSiempre = true
    /// La búsqueda en curso solo propone el código.
    private(set) var descubriendo = false
    /// Lo que suele tardar el correo de esta conexión.
    private(set) var habitual: Int?
    /// El correo tarda más del doble de lo habitual: se invita a escribirlo.
    @Published private(set) var tardando = false
    private var vigilancia: Task<Void, Never>?
    /// Inicio de sesión de Google lanzado desde esta ventana, pendiente.
    @Published private(set) var inicioGoogle: UUID?
    /// Cómo terminó el último inicio si no se pudo seguir buscando.
    @Published private(set) var avisoInicio: String?
    /// «Sesión recuperada.»: la búsqueda siguió sola tras volver de Google.
    @Published private(set) var reanudada: String?
    /// macOS muestra el diálogo del permiso pedido desde esta ventana.
    @Published private(set) var permitiendo = false
    /// Sin cuenta, se propone leer el código de Gmail.
    @Published private(set) var ofreceGmail = false
    /// El inicio pendiente viene de esa propuesta: al volver, la conexión
    /// pasa a leer Gmail.
    private var activarAlVolver = false
    #if DEBUG
    private var resolverEnMuestra: Bool?
    #endif
    /// Cuándo pidió el servidor el código.
    private let pedido = Date()

    private var continuacion: CheckedContinuation<EntregaCodigo?, Never>?
    private var codigoDelCorreo: CodigoRecibido?
    private var tareas: [Task<Void, Never>] = []
    private var lectura: Task<LectorGmail.Resultado, Never>?
    private var tareaLectura: Task<Void, Never>?

    /// Espera el código. Devuelve nil si se cancela o se agota el tiempo.
    static func obtener(perfilID: String, nombre: String, inicio: Date, limite: Duration = .seconds(280),
                        alAgotarse: @escaping @MainActor () -> Void = {}) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: perfilID, nombre: nombre, inicio: inicio)
        abiertas[perfilID] = solicitud
        NotificationCenter.default.post(name: .solicitudCodigoCambio, object: perfilID)
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.empezar(limite: limite, alAgotarse: alAgotarse)
        }
    }

    #if DEBUG
    /// Ejercita las acciones reales con un código ficticio, sin ventana ni red.
    static func obtenerDeMuestra(_ recibido: CodigoRecibido,
                                 accion: (SolicitudCodigo) -> Void) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: "verificacion-correo", nombre: "Muestra", inicio: Date())
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.usarDelCorreo(recibido)
            accion(solicitud)
        }
    }

    /// Igual, con un código que llegó a Gmail en una conexión que no lo lee.
    static func proponerDeMuestra(_ recibido: CodigoRecibido,
                                  accion: (SolicitudCodigo) -> Void) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: "verificacion-correo", nombre: "Muestra", inicio: Date())
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.descubriendo = true
            solicitud.proponerDelCorreo(recibido)
            accion(solicitud)
        }
    }

    /// Una solicitud abierta que busca con el lector configurado, sin
    /// ventana ni límite de tiempo: para comprobar «Resolver aquí».
    static func leerDeMuestra(perfilID: String, accion: @escaping (SolicitudCodigo) -> Void) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: perfilID, nombre: "Muestra", inicio: Date())
        abiertas[perfilID] = solicitud
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.empezarLectura()
            accion(solicitud)
        }
    }

    /// Termina una solicitud de muestra como si la persona cancelara.
    func cancelarMuestra() { resolver(nil) }

    /// Solicitud de ejemplo para las capturas: no abre ventanas ni espera.
    static func muestra(nombre: String, codigo: String = "", correo: EstadoCorreo, automatico: Bool = false,
                        propuesto: Bool = false, habitual: Int? = nil, tardando: Bool = false,
                        resolverAqui: Bool? = nil, iniciando: Bool = false, ofrece: Bool = false,
                        reanudada: String? = nil, aviso: String? = nil, permitiendo: Bool = false) -> SolicitudCodigo {
        let solicitud = SolicitudCodigo(perfilID: "muestra", nombre: nombre, inicio: Date())
        solicitud.codigo = codigo
        solicitud.estadoCorreo = correo
        solicitud.habitual = habitual
        solicitud.tardando = tardando
        if automatico { solicitud.envioAutomatico = CodigoRecibido(codigo: codigo, remitente: "noreply@empresa.com") }
        solicitud.propuestoDelCorreo = propuesto
        solicitud.resolverEnMuestra = resolverAqui
        solicitud.inicioGoogle = iniciando ? UUID() : nil
        solicitud.ofreceGmail = ofrece
        solicitud.reanudada = reanudada
        solicitud.avisoInicio = aviso
        solicitud.permitiendo = permitiendo
        return solicitud
    }
    #endif

    private init(perfilID: String, nombre: String, inicio: Date) {
        self.perfilID = perfilID
        self.nombre = nombre
        self.inicio = inicio
    }

    private func empezar(limite: Duration, alAgotarse: @escaping @MainActor () -> Void) {
        empezarLectura()
        // El ayudante abandona el intento a los 300 s; se cierra un poco antes.
        tareas.append(Task { [weak self] in
            try? await Task.sleep(for: limite)
            guard !Task.isCancelled else { return }
            Log.escribir("se agotó el tiempo para escribir el código de \(self?.perfilID ?? "")")
            alAgotarse()
            self?.resolver(nil)
        })
        VentanaCodigo.mostrar(self)
    }

    /// Busca el código en el correo. Se puede repetir tras resolver un problema.
    private func empezarLectura() {
        lectura?.cancel()
        tareaLectura?.cancel()
        let alCambiar: @MainActor (ProblemaGmail?) -> Void = { [weak self] aviso in
            guard let self, case .buscando(let desde, let cuenta, _) = self.estadoCorreo else { return }
            self.estadoCorreo = .buscando(desde: desde, cuenta: cuenta, aviso: aviso)
        }
        let cuenta: String
        let tarea: Task<LectorGmail.Resultado, Never>
        descubriendo = false
        propuestoDelCorreo = false
        tardando = false
        reanudada = nil
        ofreceGmail = false
        vigilancia?.cancel()
        vigilancia = nil
        switch Self.lector?(perfilID, inicio, alCambiar) ?? .noConfigurado {
        case .noConfigurado:
            estadoCorreo = .noConfigurado
            ofreceGmail = Self.ofrecerGmail?(perfilID) ?? false
            return
        case .problema(let problema):
            // Sin datos personales: solo el tipo, para que el diagnóstico lo cuente.
            Log.escribir("gmail estado=problema tipo=\(problema.codigoDiagnostico)")
            estadoCorreo = .problema(problema)
            return
        case .disponible(let nombre, let lectura): cuenta = nombre; tarea = lectura
        case .descubrir(let nombre, let lectura): cuenta = nombre; tarea = lectura; descubriendo = true
        }
        let comienzo = Date()
        estadoCorreo = .buscando(desde: comienzo, cuenta: cuenta)
        lectura = tarea
        habitual = descubriendo ? nil : Self.segundosHabituales?(perfilID)
        if let habitual {
            let umbral = SoporteGmail.umbralTardanza(habitual: habitual)
            vigilancia = Task { [weak self] in
                try? await Task.sleep(for: .seconds(umbral))
                guard let self, !Task.isCancelled,
                      case .buscando(let desde, _, _) = self.estadoCorreo, desde == comienzo else { return }
                self.tardando = true
            }
        }
        tareaLectura = Task { [weak self] in
            let resultado = await tarea.value
            guard let self, !Task.isCancelled, self.continuacion != nil else { return }
            if self.descubriendo {
                // Sin correo, con un problema o con dudas, no se dice nada:
                // la persona no pidió leer Gmail en esta conexión.
                if case .codigo(let recibido) = resultado { self.proponerDelCorreo(recibido) }
                else { self.estadoCorreo = .noConfigurado }
                return
            }
            switch resultado {
            case .codigo(let recibido):
                self.usarDelCorreo(recibido)
            case .sinCorreo:
                self.estadoCorreo = .sinResultado("No llegó el correo con el código. Escríbelo a mano o vuelve a buscar.")
            case .problema(let problema):
                self.estadoCorreo = .problema(problema)
            case .ambiguo(let motivo):
                self.estadoCorreo = .ambiguo(motivo.mensaje)
            }
        }
    }

    /// Reinicia sondeos afectados por reposo o pérdida de conectividad. El
    /// límite global de la solicitud sigue vigente y cancelará esta tarea.
    static func reanudarLecturasInterrumpidas() {
        for solicitud in abiertas.values where solicitud.continuacion != nil {
            switch solicitud.estadoCorreo {
            case .buscando, .sinResultado:
                solicitud.empezarLectura()
            case .problema(let problema) where !problema.definitivo:
                solicitud.empezarLectura()
            case .noConfigurado, .encontrado, .problema, .ambiguo:
                break
            }
        }
    }

    // MARK: Resolver aquí

    /// Problemas de la cuenta de Google que desaparecen cuando la sesión
    /// vuelve a estar conectada, se resuelvan donde se resuelvan.
    static func dependeDeLaCuenta(_ problema: ProblemaGmail) -> Bool {
        switch problema {
        case .llaveroNoDisponible, .cuentaDanada, .sesionCaducada, .sinCuenta, .inicioPendiente, .sinPermiso,
             .clienteNoValido: return true
        default: return false
        }
    }

    /// La sesión de Google volvió a estar conectada (permiso concedido o
    /// sesión iniciada desde cualquier sitio): las ventanas que esperaban por
    /// ella siguen buscando solas. Las que esperan su propio inicio de sesión
    /// o su propio permiso siguen con ese desenlace.
    static func cuentaDisponible() {
        for solicitud in abiertas.values where solicitud.continuacion != nil
            && solicitud.inicioGoogle == nil && !solicitud.permitiendo {
            guard case .problema(let problema) = solicitud.estadoCorreo, dependeDeLaCuenta(problema) else { continue }
            solicitud.reintentarCorreo()
        }
    }

    /// Falta el permiso de macOS para la sesión guardada y se puede dar aquí.
    var permisoResuelve: Bool {
        #if DEBUG
        if let resolverEnMuestra { return resolverEnMuestra }
        #endif
        return Self.puedePermitirGmail?() ?? false
    }

    /// «Permitir…»: macOS muestra su diálogo y, si lo concede, la búsqueda
    /// sigue sola en esta misma solicitud. El código se puede escribir
    /// mientras tanto.
    func permitirLectura() {
        guard continuacion != nil, !permitiendo, let permitir = Self.permitirGmail else { return }
        permitiendo = true
        avisoInicio = nil
        tareas.append(Task { [weak self] in
            let concedido = await permitir()
            guard let self, !Task.isCancelled else { return }
            self.permitiendo = false
            guard self.continuacion != nil else { return }
            if concedido {
                self.reintentarCorreo()
            } else {
                Log.escribir("gmail estado=permiso_no_concedido")
                self.avisoInicio = "macOS no dio el permiso. Puedes volver a intentarlo o escribir el código."
            }
        })
    }

    /// Problemas que se arreglan iniciando sesión en Google sin salir de la
    /// ventana: la sesión caducó, falta el permiso o aún no hay cuenta.
    func resuelveAqui(_ problema: ProblemaGmail) -> Bool {
        switch problema {
        case .sesionCaducada, .sinPermiso, .sinCuenta: return puedeIniciarGoogle
        default: return false
        }
    }

    var puedeIniciarGoogle: Bool {
        #if DEBUG
        if let resolverEnMuestra { return resolverEnMuestra }
        #endif
        return Self.puedeIniciarGoogle?() ?? false
    }

    /// Abre Google con la cuenta guardada propuesta. La búsqueda sigue sola
    /// al volver si esta solicitud sigue abierta; nunca reinicia la VPN.
    func iniciarSesionGoogle() {
        guard continuacion != nil, inicioGoogle == nil else { return }
        let ofreciendo = estadoCorreo == .noConfigurado
        guard let intento = Self.iniciarGoogle?(Self.cuentaGuardada?()) else {
            avisoInicio = "No se pudo abrir el inicio de sesión de Google. Puedes escribir el código."
            return
        }
        activarAlVolver = ofreciendo
        avisoInicio = nil
        inicioGoogle = intento
    }

    /// Resultado de un inicio de sesión de Google. Solo lo consume la ventana
    /// que lo lanzó, y solo mientras su solicitud siga abierta.
    static func recibirDesenlace(_ desenlace: RetornoGmail.Desenlace) {
        for solicitud in abiertas.values where solicitud.inicioGoogle == desenlace.intento {
            solicitud.volverDeGoogle(desenlace.resultado)
        }
        // La ventana ya no está: no se busca ni se reconecta, pero la
        // conexión queda leyendo Gmail para su próximo Conectar.
        if let perfilID = activacionesPendientes.removeValue(forKey: desenlace.intento),
           desenlace.resultado == .autorizado, lecturaPermitida?(perfilID) != false,
           alActivarLectura?(perfilID) == true {
            Log.escribir("lectura de Gmail activada en \(perfilID) tras cerrar la ventana del código")
        }
    }

    /// La cuenta o las preferencias cambiaron: la oferta de leer Gmail se
    /// recalcula. Nunca empieza a buscar ni activa la lectura.
    static func actualizarOfertas() {
        for solicitud in abiertas.values where solicitud.continuacion != nil && solicitud.inicioGoogle == nil {
            guard solicitud.estadoCorreo == .noConfigurado else { continue }
            let ofrece = Self.ofrecerGmail?(solicitud.perfilID) ?? false
            if solicitud.ofreceGmail != ofrece { solicitud.ofreceGmail = ofrece }
        }
    }

    /// Otro inicio (desde Ajustes u otra ventana) sustituyó al de esta
    /// ventana: ese no tendrá desenlace, así que deja de esperarlo.
    static func inicioEnCurso(_ intento: UUID?) {
        guard let intento else { return }
        activacionesPendientes = activacionesPendientes.filter { $0.key == intento }
        for solicitud in abiertas.values {
            guard let propio = solicitud.inicioGoogle, propio != intento else { continue }
            solicitud.inicioGoogle = nil
            solicitud.activarAlVolver = false
            solicitud.avisoInicio = "Se abrió otro inicio de sesión de Google. Puedes volver a intentarlo o escribir el código."
        }
    }

    private func volverDeGoogle(_ resultado: RetornoGmail.Resultado) {
        inicioGoogle = nil
        let activar = activarAlVolver
        activarAlVolver = false
        guard continuacion != nil else { return }
        switch resultado {
        case .autorizado:
            if activar && Self.lecturaPermitida?(perfilID) == false {
                // Mientras tanto se eligió «Prefiero escribirlo yo».
                avisoInicio = "Google quedó autorizado. Esta conexión está configurada para escribir el código."
                ofreceGmail = false
                return
            }
            if activar && Self.alActivarLectura?(perfilID) != true {
                avisoInicio = "Google quedó autorizado, pero no se pudo activar la lectura en esta conexión. Escribe el código."
                return
            }
            reintentarCorreo()
            if case .buscando = estadoCorreo { reanudada = activar ? "Gmail conectado." : "Sesión recuperada." }
        case .cancelado:
            avisoInicio = "Se canceló el inicio de sesión. Puedes volver a intentarlo o escribir el código."
        case .fallido:
            avisoInicio = "No se pudo iniciar sesión con Google. Puedes volver a intentarlo o escribir el código."
        }
    }

    /// «No, lo escribo yo»: no se vuelve a proponer Gmail en esta conexión.
    /// Se puede cambiar en Ajustes.
    func rechazarOfertaGmail() {
        guard continuacion != nil, ofreceGmail, inicioGoogle == nil else { return }
        // Solo se retira la oferta si la elección quedó guardada: si no, la
        // próxima vez volvería a preguntar sin explicar por qué.
        guard Self.alRechazarLectura?(perfilID) == true else {
            avisoInicio = "No se pudo guardar tu elección. Escribe el código igualmente."
            return
        }
        ofreceGmail = false
        avisoInicio = nil
    }

    /// Vuelve a buscar en el correo (tras iniciar sesión, activar la API…).
    func reintentarCorreo() {
        guard continuacion != nil else { return }
        avisoInicio = nil
        envioAutomatico = nil
        codigoDelCorreo = nil
        empezarLectura()
    }

    private func usarDelCorreo(_ recibido: CodigoRecibido) {
        let recibido = CodigoRecibido(codigo: Self.limpiar(recibido.codigo), remitente: recibido.remitente,
                                      mensaje: recibido.mensaje, llegada: recibido.llegada)
        guard ExtractorCodigo.codigoValido(recibido.codigo) else { return }
        codigo = recibido.codigo
        estadoCorreo = .encontrado(remitente: recibido.remitente)
        envioAutomatico = recibido
        codigoDelCorreo = recibido
        Log.escribir("código de \(perfilID) recibido por correo")
        tareas.append(Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, !Task.isCancelled, self.envioAutomatico == recibido else { return }
            self.resolver(recibido.codigo, mensaje: recibido.mensaje, llegada: recibido.llegada)
        })
    }

    /// Rellena el código sin enviarlo: la persona lo confirma con un clic.
    private func proponerDelCorreo(_ recibido: CodigoRecibido) {
        let recibido = CodigoRecibido(codigo: Self.limpiar(recibido.codigo), remitente: recibido.remitente,
                                      mensaje: recibido.mensaje, llegada: recibido.llegada)
        guard ExtractorCodigo.codigoValido(recibido.codigo) else { estadoCorreo = .noConfigurado; return }
        if codigo.isEmpty { codigo = recibido.codigo }
        estadoCorreo = .encontrado(remitente: recibido.remitente)
        codigoDelCorreo = recibido
        propuestoDelCorreo = true
        Log.escribir("código de \(perfilID) encontrado en Gmail sin lectura configurada")
        Self.alDetectarCorreo?(perfilID, recibido.remitente,
                               recibido.llegada.map { Int($0.timeIntervalSince(pedido).rounded()) })
    }

    // MARK: Acciones

    func enviar() {
        let limpio = Self.limpiar(codigo)
        guard ExtractorCodigo.codigoValido(limpio) else { return }
        var delCorreo = codigoDelCorreo?.codigo == limpio ? codigoDelCorreo : nil
        // Desmarcar la casilla se recuerda aunque se envíe otro código.
        if propuestoDelCorreo, !leerSiempre { _ = Self.alRechazarLectura?(perfilID) }
        if propuestoDelCorreo, delCorreo != nil {
            // Solo quien acepta leer Gmail en esta conexión deja que el correo
            // usado siga las reglas de la lectura (por ejemplo, la papelera).
            if !(leerSiempre && Self.alActivarLectura?(perfilID) == true) { delCorreo?.mensaje = nil }
        }
        resolver(limpio, mensaje: delCorreo?.mensaje, llegada: delCorreo?.llegada)
    }

    func cancelar() { resolver(nil) }

    /// Detiene el envío automático para revisar o cambiar el código.
    func detenerEnvio() { envioAutomatico = nil }

    /// Respuesta de `nuvex code` (un asistente o la Terminal).
    func recibirExterno(_ texto: String) -> Bool {
        let limpio = Self.limpiar(texto)
        guard ExtractorCodigo.codigoValido(limpio), continuacion != nil else { return false }
        Log.escribir("código de \(perfilID) recibido desde la Terminal")
        resolver(limpio)
        return true
    }

    private func resolver(_ resultado: String?, mensaje: MensajeCodigoGmail? = nil, llegada: Date? = nil) {
        guard let continuacion else { return }
        self.continuacion = nil
        if let intento = inicioGoogle, activarAlVolver { Self.activacionesPendientes[intento] = perfilID }
        tareas.forEach { $0.cancel() }
        tareas.removeAll()
        vigilancia?.cancel()
        vigilancia = nil
        lectura?.cancel()
        lectura = nil
        tareaLectura?.cancel()
        tareaLectura = nil
        codigo = ""
        envioAutomatico = nil
        codigoDelCorreo = nil
        propuestoDelCorreo = false
        if Self.abiertas[perfilID] === self { Self.abiertas[perfilID] = nil }
        NotificationCenter.default.post(name: .solicitudCodigoCambio, object: perfilID)
        VentanaCodigo.cerrar(self)
        continuacion.resume(returning: resultado.map { EntregaCodigo(codigo: $0, mensaje: mensaje, llegada: llegada) })
    }

    /// Misma regla que el lector y la Terminal, sin alterar tokens alfanuméricos.
    nonisolated static func limpiar(_ texto: String) -> String {
        ExtractorCodigo.normalizar(texto)
    }
}

extension Notification.Name {
    static let solicitudCodigoCambio = Notification.Name("NuvexSolicitudCodigoCambio")
}

// MARK: - Ventana

@MainActor
enum VentanaCodigo {
    private static var paneles: [String: NSPanel] = [:]
    private static var delegados: [String: Delegado] = [:]

    static func traerAlFrente(_ id: String) {
        guard let panel = paneles[id] else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Cerrar la ventana con el botón rojo equivale a Cancelar.
    private final class Delegado: NSObject, NSWindowDelegate {
        weak var solicitud: SolicitudCodigo?
        let indice: Int
        private(set) var altoContenido: CGFloat?

        init(_ solicitud: SolicitudCodigo, indice: Int) {
            self.solicitud = solicitud
            self.indice = indice
        }

        @MainActor
        func medir(_ alto: CGFloat, panel: NSPanel) {
            guard alto > 0, alto != altoContenido else { return }
            let indiceInicial = altoContenido == nil ? indice : nil
            altoContenido = alto
            VentanaCodigo.ajustar(panel, altoContenido: alto, indice: indiceInicial)
        }
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated { solicitud?.cancelar() }
        }

        func windowDidChangeScreen(_ notification: Notification) {
            guard let panel = notification.object as? NSPanel else { return }
            MainActor.assumeIsolated {
                VentanaCodigo.ajustar(panel, altoContenido: altoContenido)
            }
        }
    }

    static func mostrar(_ solicitud: SolicitudCodigo) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Tamano.codigoAnchoIdeal,
                                                height: Tamano.codigoAltoIdeal),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        // El código pertenece a una operación en curso: debe seguir visible
        // sobre las ventanas normales aunque la persona cambie de aplicación.
        // `.floating` no invade los niveles reservados de menús y alertas de
        // macOS, a diferencia de niveles globales más agresivos.
        panel.level = GeometriaVentanaCodigo.nivelVentana
        panel.isFloatingPanel = GeometriaVentanaCodigo.esPanelFlotante
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isRestorable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.title = "Código para «\(solicitud.nombre)»"
        let anterior = paneles[solicitud.perfilID]
        let indice = paneles.count - (anterior == nil ? 0 : 1)
        let delegado = Delegado(solicitud, indice: indice)
        let contenido = NSHostingController(rootView: PanelCodigoView(solicitud: solicitud) { [weak panel, weak delegado] alto in
            guard let panel else { return }
            delegado?.medir(alto, panel: panel)
        })
        // El panel limita el marco a la pantalla. SwiftUI mide el contenido desplazable.
        contenido.sizingOptions = []
        panel.contentViewController = contenido
        panel.delegate = delegado
        delegados[solicitud.perfilID] = delegado
        anterior?.close()
        paneles[solicitud.perfilID] = panel
        ajustar(panel, altoContenido: delegado.altoContenido, indice: indice)
        contenido.view.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private static func ajustar(_ panel: NSPanel, altoContenido: CGFloat?, indice: Int? = nil) {
        let punto = NSEvent.mouseLocation
        let pantalla = panel.screen
            ?? NSScreen.screens.first(where: { NSMouseInRect(punto, $0.frame, false) })
            ?? NSApp.keyWindow?.screen
            ?? NSScreen.main
        guard let area = pantalla?.visibleFrame else { return }
        let actual = panel.frame
        let ancho = indice == nil ? max(Tamano.codigoAnchoMinimo, actual.width) : Tamano.codigoAnchoIdeal
        let alto = altoContenido.map {
            panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: ancho, height: $0)).height
        } ?? Tamano.codigoAltoIdeal
        let marco = GeometriaVentanaCodigo.marco(
            areaVisible: area,
            tamanoIdeal: NSSize(width: ancho, height: alto),
            indice: indice ?? 0,
            esquinaSuperior: indice == nil ? NSPoint(x: actual.minX, y: actual.maxY) : nil
        )
        panel.minSize = NSSize(width: min(Tamano.codigoAnchoMinimo, marco.width), height: marco.height)
        panel.maxSize = NSSize(width: max(marco.width, min(Tamano.codigoAnchoIdeal, area.width - 2 * Espacio.xxxl)),
                               height: max(marco.height, area.height - 2 * Espacio.xxxl))
        if marco != actual { panel.setFrame(marco, display: true) }
    }

    static func cerrar(_ solicitud: SolicitudCodigo) {
        guard let panel = paneles.removeValue(forKey: solicitud.perfilID) else { return }
        panel.delegate = nil
        delegados[solicitud.perfilID] = nil
        panel.close()
    }
}

struct PanelCodigoView: View {
    @ObservedObject var solicitud: SolicitudCodigo
    var alMedir: (CGFloat) -> Void = { _ in }
    @FocusState private var enfocado: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: Espacio.l) {
                VStack(spacing: Espacio.xs) {
                    Text("Código para «\(solicitud.nombre)»")
                        .font(Tipo.encabezado)
                        .accessibilityAddTraits(.isHeader)
                    Text("El servidor pidió un código de verificación.")
                        .font(Tipo.apoyo)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                TextField("Código", text: $solicitud.codigo, prompt: Text("Escribe o pega el código"))
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .focused($enfocado)
                    .onSubmit { solicitud.enviar() }
                    .accessibilityLabel("Código de verificación para \(solicitud.nombre)")
                estadoCorreo
                HStack(spacing: Espacio.m) {
                    Button("Cancelar", role: .cancel) { solicitud.cancelar() }
                        .keyboardShortcut(.cancelAction)
                    Button("Enviar código") { solicitud.enviar() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!ExtractorCodigo.codigoValido(SolicitudCodigo.limpiar(solicitud.codigo)))
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Espacio.xxxl)
            .padding(.top, Espacio.s)
            .padding(.bottom, Espacio.xxl)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: { ceil($0.size.height) }, action: alMedir)
        }
        .frame(idealWidth: Tamano.codigoAnchoIdeal, idealHeight: Tamano.codigoAltoIdeal)
        .onAppear { enfocado = true }
        // Si el correo se retrasa, el campo queda listo para escribirlo.
        .onChange(of: solicitud.tardando) { _, tarda in if tarda { enfocado = true } }
    }

    @ViewBuilder
    private var estadoCorreo: some View {
        switch solicitud.estadoCorreo {
        case .noConfigurado:
            if solicitud.ofreceGmail {
                VStack(spacing: Espacio.xs) {
                    Text("¿Te llega por correo? Nuvex puede leerlo de Gmail.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    inicioGoogle(boton: "Leerlo de Gmail…", principal: false, rechazo: true)
                }
                .font(Tipo.apoyo)
            }
        case .buscando(let desde, _, let aviso):
            if let aviso {
                LineaEstado(tono: .neutro, simbolo: .progreso, texto: "\(aviso.titulo) · reintentando",
                            detalle: "Si ya tienes el código, escríbelo.")
            } else if solicitud.tardando, let habitual = solicitud.habitual {
                LineaEstado(tono: .aviso, simbolo: .sistema("exclamationmark.triangle.fill"),
                            texto: "Tarda más de lo habitual (suele llegar en \(habitual) s)",
                            detalle: "Si ya lo tienes, escríbelo.")
            } else {
                TimelineView(.periodic(from: desde, by: 1)) { contexto in
                    let segundos = max(0, Int(contexto.date.timeIntervalSince(desde)))
                    LineaEstado(tono: .neutro, simbolo: .progreso,
                                texto: "Buscando en Gmail · \(segundos / 60):\(String(format: "%02d", segundos % 60))",
                                detalle: solicitud.reanudada ?? solicitud.habitual.map { "Suele llegar en \($0) s." })
                }
            }
        case .encontrado(let remitente):
            if solicitud.propuestoDelCorreo {
                VStack(spacing: Espacio.s) {
                    Label("Llegó a tu Gmail desde \(remitente)", systemImage: "envelope")
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Leerlo de Gmail las próximas veces", isOn: $solicitud.leerSiempre)
                        .toggleStyle(.checkbox)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(Tipo.apoyo)
            } else if solicitud.envioAutomatico != nil {
                LineaEstado(tono: .exito, simbolo: .sistema("checkmark.circle.fill"),
                            texto: "Código recibido de \(remitente). Conectando…") {
                    Button("Revisar") { solicitud.detenerEnvio() }
                        .accessibilityHint("Detiene el envío para revisar el código de «\(solicitud.nombre)»")
                }
            } else {
                LineaEstado(tono: .exito, simbolo: .sistema("checkmark.circle.fill"),
                            texto: "Código recibido de \(remitente)")
            }
        case .sinResultado(let mensaje):
            LineaEstado(tono: .aviso, simbolo: .sistema("envelope.badge"), texto: mensaje) {
                Button("Volver a buscar") { solicitud.reintentarCorreo() }
            }
        case .ambiguo(let mensaje):
            LineaEstado(tono: .neutro, simbolo: .sistema("questionmark.circle"), texto: mensaje)
        case .problema(.llaveroNoDisponible) where solicitud.permitiendo || solicitud.permisoResuelve:
            // Falta el permiso de macOS para la sesión guardada: se da aquí
            // y la búsqueda sigue sola.
            if solicitud.permitiendo {
                LineaEstado(tono: .neutro, simbolo: .progreso, texto: "Esperando tu permiso en macOS",
                            detalle: "O escribe el código si ya lo tienes.")
            } else {
                LineaEstado(tono: .aviso, simbolo: .sistema("exclamationmark.triangle.fill"),
                            texto: ProblemaGmail.llaveroNoDisponible.titulo,
                            detalle: solicitud.avisoInicio ?? "O escribe el código si ya lo tienes.") {
                    Button("Permitir…") { solicitud.permitirLectura() }
                        .estiloBoton(.principal)
                        .accessibilityHint("macOS pedirá permiso; después Nuvex sigue buscando el código de «\(solicitud.nombre)»")
                }
            }
        case .problema(let problema) where solicitud.inicioGoogle != nil || solicitud.resuelveAqui(problema):
            // Se arregla aquí: un botón, y la búsqueda sigue sola al volver.
            if solicitud.inicioGoogle != nil {
                LineaEstado(tono: .neutro, simbolo: .progreso, texto: "Completa el inicio de sesión en el navegador")
            } else {
                LineaEstado(tono: .aviso, simbolo: .sistema("exclamationmark.triangle.fill"),
                            texto: textoResolverAqui(problema),
                            detalle: solicitud.avisoInicio ?? "Al volver, Nuvex sigue buscando.") {
                    Button("Iniciar sesión…") { solicitud.iniciarSesionGoogle() }
                        .estiloBoton(.principal)
                        .accessibilityHint("Abre Google en el navegador; al volver, Nuvex sigue buscando el código de «\(solicitud.nombre)»")
                }
            }
        case .problema(let problema):
            VStack(spacing: Espacio.s) {
                LineaEstado(tono: .aviso, simbolo: .sistema("exclamationmark.triangle.fill"),
                            texto: tituloCorreo(problema), detalle: "Puedes escribir el código.") {
                    switch problema.accion {
                    case .conexion:
                        Button("Revisar conexión") { AppActual.abrirAjustes(pagina: .conexion(solicitud.perfilID)) }
                    case .cuentaGoogle:
                        // Al resolverlo en Ajustes, esta ventana sigue buscando sola.
                        Button("Abrir Cuenta de Google") { OrigenGmail.shared.configurar(desde: solicitud.perfilID) }
                    case .activarAPI:
                        Button("Revisar en Google…") { NSWorkspace.shared.open(ProblemaGmail.consolaGmailAPI) }
                    case .reintentar:
                        Button("Volver a buscar") { solicitud.reintentarCorreo() }
                    }
                }
                // Lo que se arregla fuera de Nuvex no avisa al terminar.
                if problema.accion == .conexion || problema.accion == .activarAPI {
                    Button("Volver a buscar") { solicitud.reintentarCorreo() }
                        .buttonStyle(.link)
                        .font(Tipo.apoyo)
                }
            }
        }
    }

    /// El botón que abre Google o, mientras tanto, qué falta hacer allí.
    @ViewBuilder
    private func inicioGoogle(boton: String, principal: Bool, rechazo: Bool = false) -> some View {
        if solicitud.inicioGoogle != nil {
            HStack(spacing: Espacio.s) {
                ProgressView().controlSize(.small)
                Text("Completa el inicio de sesión en el navegador.")
            }
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        } else {
            if principal {
                Button(boton) { solicitud.iniciarSesionGoogle() }
                    .estiloBoton(.principal)
                    .accessibilityHint("Abre Google en el navegador; al volver, Nuvex sigue buscando el código de «\(solicitud.nombre)»")
            } else {
                HStack(spacing: Espacio.l) {
                    Button(boton) { solicitud.iniciarSesionGoogle() }
                        .accessibilityHint("Abre Google en el navegador para leer el código de «\(solicitud.nombre)»")
                    if rechazo {
                        Button("No, lo escribo yo") { solicitud.rechazarOfertaGmail() }
                            .accessibilityHint("Nuvex no volverá a proponerlo en «\(solicitud.nombre)»; puedes cambiarlo en Ajustes")
                    }
                }
                .buttonStyle(.link)
            }
            if let aviso = solicitud.avisoInicio {
                Text(aviso)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func textoResolverAqui(_ problema: ProblemaGmail) -> String {
        switch problema {
        case .sinPermiso: "Google pidió que vuelvas a autorizar la lectura de Gmail"
        case .sinCuenta: "Inicia sesión con Google para leer el código"
        default: "Google pidió que vuelvas a iniciar sesión"
        }
    }

    private func tituloCorreo(_ problema: ProblemaGmail) -> String {
        switch problema {
        case .apiDesactivada: "Gmail necesita configuración"
        case .clienteNoValido: "No se pudo usar la cuenta de Google"
        case .inicioPendiente: "Completa el inicio de sesión en el navegador"
        default: problema.titulo
        }
    }
}

/// Estado de la búsqueda en un renglón: símbolo, texto, detalle opcional y, a
/// la derecha, la única acción que lo resuelve.
private struct LineaEstado<Accion: View>: View {
    enum Tono { case neutro, aviso, exito }
    enum Simbolo { case progreso, sistema(String) }

    let tono: Tono
    let simbolo: Simbolo
    let texto: String
    let detalle: String?
    let accion: Accion

    init(tono: Tono, simbolo: Simbolo, texto: String, detalle: String? = nil,
         @ViewBuilder accion: () -> Accion) {
        self.tono = tono
        self.simbolo = simbolo
        self.texto = texto
        self.detalle = detalle
        self.accion = accion()
    }

    var body: some View {
        HStack(spacing: Espacio.m) {
            Group {
                switch simbolo {
                case .progreso: ProgressView().controlSize(.small)
                case .sistema(let nombre): Image(systemName: nombre).foregroundStyle(colorSimbolo)
                }
            }
            .frame(width: 18)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text(texto).font(Tipo.apoyo).fontWeight(.medium)
                if let detalle {
                    Text(detalle).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            accion
                .controlSize(.small)
                .fixedSize()
        }
        .multilineTextAlignment(.leading)
        .padding(Espacio.m)
        .background(RoundedRectangle.nuvex(Radio.m).fill(fondo))
    }

    private var colorSimbolo: Color {
        switch tono {
        case .neutro: Paleta.textoSecundario
        case .aviso: Paleta.aviso
        case .exito: Paleta.exito
        }
    }

    private var fondo: Color {
        switch tono {
        case .neutro: Paleta.relleno
        case .aviso: Paleta.aviso.opacity(0.12)
        case .exito: Paleta.exito.opacity(0.12)
        }
    }
}

extension LineaEstado where Accion == EmptyView {
    init(tono: Tono, simbolo: Simbolo, texto: String, detalle: String? = nil) {
        self.init(tono: tono, simbolo: simbolo, texto: texto, detalle: detalle) { EmptyView() }
    }
}
