import AppKit
import Darwin
import Foundation
import Security
import LocalAuthentication

enum ErrorGoogle: LocalizedError, Equatable {
    case sinCliente
    case sinSesion
    case caducada
    case cancelado
    case respuesta(String)

    var errorDescription: String? {
        switch self {
        case .sinCliente: return "Falta configurar Google en Nuvex."
        case .sinSesion: return "No hay ninguna cuenta de Google conectada."
        case .caducada: return "La sesión de Google caducó. Vuelve a iniciar sesión."
        case .cancelado: return "Se canceló el inicio de sesión."
        case .respuesta(let detalle): return detalle
        }
    }
}

/// Cliente OAuth «App de escritorio». El de Nuvex se incorpora al compilar
/// (Info.plist); Google no trata como confidencial el secreto de un cliente
/// distribuido en una app de escritorio, por eso PKCE protege cada intento.
struct ClienteGoogle: Equatable, Sendable {
    let id: String
    let secreto: String

    init?(id: String, secreto: String) {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let secreto = secreto.trimmingCharacters(in: .whitespacesAndNewlines)
        func imprimible(_ valor: String) -> Bool {
            !valor.isEmpty && valor.unicodeScalars.allSatisfy { $0.value > 32 && $0.value < 127 }
        }
        guard id.hasSuffix(".apps.googleusercontent.com"), imprimible(id), imprimible(secreto) else { return nil }
        self.id = id
        self.secreto = secreto
    }

    /// El cliente incorporado a esta copia de Nuvex, si la compilación lo trae.
    static func delPaquete(_ bundle: Bundle = .main) -> ClienteGoogle? {
        guard let id = bundle.object(forInfoDictionaryKey: "NuvexGoogleCliente") as? String,
              let secreto = bundle.object(forInfoDictionaryKey: "NuvexGoogleSecreto") as? String else { return nil }
        return ClienteGoogle(id: id, secreto: secreto)
    }
}

/// Cuenta de Google con lectura de Gmail y modificación opcional, para leer los
/// códigos de verificación. Usa el cliente de Nuvex o, si la persona lo eligió,
/// su propio cliente «App de escritorio» (docs/gmail.md). El token de
/// renovación y el cliente usado se guardan cifrados; el token de acceso solo
/// vive en memoria.
@MainActor
final class CuentaGoogle: ObservableObject {
    static let shared: CuentaGoogle = {
        if ModoDemostracion.activo {
            return CuentaGoogle(lectorLlavero: { _ in (nil, errSecItemNotFound) },
                                escritorLlavero: { _ in false }, borradorLlavero: { false },
                                clienteNuvex: nil)
        }
        return CuentaGoogle()
    }()
    static let permisoLeer = "https://www.googleapis.com/auth/gmail.readonly"
    static let permisos = "openid email \(permisoLeer)"
    static let permisoModificar = "https://www.googleapis.com/auth/gmail.modify"

    static func permisosOAuth(modificar: Bool) -> String {
        modificar ? "openid email \(permisoModificar)" : permisos
    }

    static func permisosConcedidos(_ respuesta: String?, solicitados: String) throws -> Set<String> {
        let concedidos = Set((respuesta ?? solicitados).split(separator: " ").map(String.init))
        guard concedidos.contains(permisoLeer) || concedidos.contains(permisoModificar) else {
            throw ErrorGoogle.respuesta("Google no concedió acceso para leer Gmail. Vuelve a iniciar sesión y permite la lectura de códigos. La sesión anterior se conserva si estaba guardada.")
        }
        return concedidos
    }

    enum Estado: Equatable {
        case sinCliente
        case llaveroNoDisponible(Int32)
        /// La cuenta guardada no se puede abrir aunque el resto del almacén
        /// sí: permitir no la arregla. Se configura de nuevo tras confirmarlo.
        case danada
        case desconectada
        case esperandoNavegador
        case conectada(String)
        case caducada(String)
    }

    @Published private(set) var estado: Estado = .sinCliente
    @Published private(set) var error: String?
    @Published private(set) var avisoPapelera: String?
    @Published private(set) var comprobandoLlavero = false
    /// Una escritura no se hizo porque macOS debe autorizar antes el uso de las
    /// contraseñas guardadas (tras actualizar Nuvex).
    @Published private(set) var requierePermisoContrasenas = false
    @Published private var permisoPapeleraRechazado = false
    /// Cómo terminó el último inicio de sesión, con su intento.
    @Published private(set) var desenlace: RetornoGmail.Desenlace?
    private(set) var idSesion = UUID()
    /// Sesión en la que se leyó de verdad un código de Gmail. Una sesión
    /// guardada no prueba que Gmail responda: «Funciona» exige esta lectura.
    @Published private(set) var lecturaComprobada: UUID?

    /// Gmail entregó un código con esta sesión.
    func registrarLecturaCorrecta(sesion: UUID) {
        guard sesion == idSesion, lecturaComprobada != sesion else { return }
        lecturaComprobada = sesion
    }

    /// Hay una cuenta conectada y ya leyó un código en esta sesión.
    var lecturaVerificada: Bool { correo != nil && lecturaComprobada == idSesion }

    /// Google retira el acceso de una cuenta tras «Cambiar de cuenta», cerrar
    /// sesión u olvidarla. Mientras tanto no se abre otro inicio: si se
    /// volviera a elegir esa cuenta, la revocación tardía anularía también la
    /// sesión nueva. Se cuentan: pueden coincidir dos (cambiar y, enseguida,
    /// olvidar la nueva), y la primera en terminar no habilita el inicio.
    @Published private(set) var revocacionesPendientes = 0
    var revocandoAnterior: Bool { revocacionesPendientes > 0 }

    /// Se puede abrir Google ahora mismo, sin pisar una cuenta que el
    /// Llavero aún no devolvió ni otra operación en curso.
    var listaParaIniciar: Bool {
        guard puedeIniciarSesion, !comprobandoLlavero, !escribiendoLlavero, !revocandoAnterior else { return false }
        if case .llaveroNoDisponible = estado { return false }
        return estado != .danada
    }

    /// Desde cuándo está guardada la cuenta actual, si se sabe.
    var sesionDesde: Date? { guardado?.desde }

    private struct Guardado: Codable, Equatable {
        var clienteID: String
        var secreto: String
        var tokenRenovacion: String?
        var correo: String?
        /// Ausente en cuentas antiguas: se conserva el alcance de solo lectura.
        var permisos: Set<String>?
        /// La sesión se abrió con el cliente de Nuvex. Ausente: cliente propio,
        /// que nunca se sustituye en silencio.
        var integrado: Bool?
        /// Desde cuándo está guardada esta cuenta: las lecturas anteriores
        /// pertenecen a otra. Ausente en sesiones antiguas.
        var desde: Date?
    }

    private var guardado: Guardado?
    private var acceso: (token: String, caduca: Date)?
    /// Comparte una sola renovación entre lectores concurrentes. Al ser un
    /// actor principal, una espera de red permite reentrada; sin esta tarea dos
    /// VPN podían renovar el mismo refresh token al mismo tiempo.
    private struct RenovacionEnCurso {
        let id: UUID
        let tarea: Task<(token: String, caduca: Date), Error>
    }
    private var renovacionEnCurso: RenovacionEnCurso?
    private var inicio: Task<Void, Never>?
    /// Inicio de sesión en curso. Publicado para que la ventana del código
    /// sepa si otro inicio sustituyó al suyo sin desenlace.
    @Published private(set) var idInicio: UUID?
    private var servidor: ServidorRedireccion?
    private let lectorLlavero: (@MainActor (Bool) -> (datos: Data?, estado: OSStatus))?
    private let lectorSegundoPlano: @Sendable (Bool) -> (datos: Data?, estado: OSStatus)
    /// Escriben fuera del hilo principal: un diálogo de macOS no congela la
    /// interfaz. Las pruebas inyectan sustitutos en el hilo principal.
    private let escritorLlavero: @MainActor (Data) async -> Bool
    private let borradorLlavero: @MainActor () async -> Bool
    /// Borra la cuenta solo si sigue dañada (ver `configurarDeNuevo`).
    private let borradorCuentaDanada: @MainActor () async -> Bool
    /// Una sola escritura del Llavero a la vez: lo que cambie mientras tanto
    /// no puede intercalarse con ella.
    @Published private(set) var escribiendoLlavero = false
    /// Intento cuya sesión se está escribiendo y si la persona pidió
    /// cancelarlo mientras tanto: la cancelación espera a la escritura.
    private var escribiendoInicio: UUID?
    private var cancelacionDuranteEscritura = false
    private let pedirTokens: @MainActor ([String: String]) async throws -> [String: Any]
    private let abrirNavegador: @MainActor (URL) -> Bool
    private let revocarToken: @MainActor (String) async -> String?
    /// Cliente incorporado a esta copia de Nuvex.
    let clienteNuvex: ClienteGoogle?

    init(lectorLlavero: (@MainActor (Bool) -> (datos: Data?, estado: OSStatus))? = nil,
         lectorSegundoPlano: @escaping @Sendable (Bool) -> (datos: Data?, estado: OSStatus) = { CuentaGoogle.leerLlavero(interactivo: $0) },
         escritorLlavero: @escaping @MainActor (Data) async -> Bool = { datos in
             await Task.detached(priority: .userInitiated) { CuentaGoogle.escribirDatosLlavero(datos) }.value
         },
         borradorLlavero: @escaping @MainActor () async -> Bool = {
             await Task.detached(priority: .userInitiated) { CuentaGoogle.borrarLlavero() }.value
         },
         borradorCuentaDanada: @escaping @MainActor () async -> Bool = {
             await Task.detached(priority: .userInitiated) { CuentaGoogle.borrarSiDanada() }.value
         },
         pedirTokens: @escaping @MainActor ([String: String]) async throws -> [String: Any] = CuentaGoogle.pedirToken,
         abrirNavegador: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) },
         revocarToken: @escaping @MainActor (String) async -> String? = CuentaGoogle.revocarEnGoogle,
         clienteNuvex: ClienteGoogle? = ClienteGoogle.delPaquete()) {
        self.clienteNuvex = clienteNuvex
        self.lectorLlavero = lectorLlavero
        self.lectorSegundoPlano = lectorSegundoPlano
        self.escritorLlavero = escritorLlavero
        self.borradorLlavero = borradorLlavero
        self.borradorCuentaDanada = borradorCuentaDanada
        self.pedirTokens = pedirTokens
        self.abrirNavegador = abrirNavegador
        self.revocarToken = revocarToken
        recuperarDelLlavero(interactivo: false)
        // La sesión vive en el almacén cifrado: cuando su clave queda
        // disponible (Permitir… del panel o la contraseña al conectar), se
        // vuelve a leer sin diálogos. Un solo permiso vale para todo.
        observadorAlmacen = NotificationCenter.default.addObserver(
            forName: AlmacenSecretos.cambioDisponibilidad, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.almacenDisponible() }
        }
    }

    nonisolated(unsafe) private var observadorAlmacen: NSObjectProtocol?
    deinit { observadorAlmacen.map(NotificationCenter.default.removeObserver) }
    /// Lectura en curso fuera del actor principal, para poder esperarla.
    private var lecturaEnCurso: Task<Void, Never>?
    /// La lectura en curso puede mostrar el diálogo de macOS.
    private var lecturaInteractiva = false
    /// El almacén se desbloqueó durante una lectura: al terminar se relee.
    private var relecturaPendiente = false
    /// Un único permiso compartido por todas las ventanas y conexiones que
    /// lo piden a la vez: nunca se encadenan diálogos.
    private var permisoEnCurso: Task<Bool, Never>?

    /// Solicita una lectura sin interacción al arrancar. El Llavero clásico
    /// puede exigir autorización en algunas versiones de macOS: la espera
    /// queda fuera del actor principal y nunca equivale a «sin configurar».
    func recuperarDelLlavero(interactivo: Bool = true) {
        guard !comprobandoLlavero, !escribiendoLlavero else { return }
        cancelarInicio()
        invalidarRenovacion()
        if let lectorLlavero {
            aplicarLecturaLlavero(lectorLlavero(interactivo))
            return
        }
        let sesion = idSesion
        let lector = lectorSegundoPlano
        comprobandoLlavero = true
        lecturaInteractiva = interactivo
        lecturaEnCurso = Task { [weak self] in
            let lectura = await Task.detached(priority: .userInitiated) { lector(interactivo) }.value
            guard let self, self.idSesion == sesion else { return }
            self.comprobandoLlavero = false
            self.lecturaEnCurso = nil
            self.lecturaInteractiva = false
            self.aplicarLecturaLlavero(lectura)
            // Un desbloqueo llegado mientras tanto no se pierde.
            if self.relecturaPendiente {
                self.relecturaPendiente = false
                self.almacenDisponible()
            }
        }
    }

    /// La clave del almacén acaba de quedar disponible: una sesión que no se
    /// pudo leer por falta de permiso se relee en silencio. Si hay una
    /// lectura en curso, se relee al terminar si sigue haciendo falta.
    private func almacenDisponible() {
        if comprobandoLlavero { relecturaPendiente = true; return }
        guard necesitaPermiso else { return }
        recuperarDelLlavero(interactivo: false)
    }

    /// La sesión guardada no se pudo leer porque macOS debe dar permiso. Un
    /// almacén que no se puede descifrar no se arregla permitiendo.
    var necesitaPermiso: Bool {
        guard !comprobandoLlavero, !escribiendoLlavero, case .llaveroNoDisponible(let codigo) = estado else { return false }
        return codigo != errSecDecode
    }

    /// Pide a macOS el permiso para leer la sesión guardada (un diálogo como
    /// mucho) y espera el resultado. Verdadero si la sesión quedó legible.
    /// Quien llega mientras otro lo pide recibe ese mismo resultado: tras
    /// un rechazo hace falta otra acción de la persona para volver a pedirlo.
    @discardableResult
    func permitirLectura() async -> Bool {
        if let permisoEnCurso { return await permisoEnCurso.value }
        let tarea = Task { [weak self] () -> Bool in
            guard let self else { return false }
            // Si ya había un diálogo abierto (por ejemplo, desde Ajustes), su
            // respuesta es la de la persona: no se abre otro.
            let yaPreguntado = self.comprobandoLlavero && self.lecturaInteractiva
            await self.esperarComprobacion()
            if self.necesitaPermiso && !yaPreguntado {
                self.recuperarDelLlavero(interactivo: true)
                await self.esperarComprobacion()
            }
            if case .llaveroNoDisponible = self.estado { return false }
            return self.estado != .danada && !self.comprobandoLlavero
        }
        permisoEnCurso = tarea
        let concedido = await tarea.value
        if permisoEnCurso == tarea { permisoEnCurso = nil }
        return concedido
    }

    /// Espera la lectura del Llavero en curso, si hay una.
    func esperarComprobacion() async {
        if let lectura = lecturaEnCurso { await lectura.value }
    }

    private func aplicarLecturaLlavero(_ lectura: (datos: Data?, estado: OSStatus)) {
        if lectura.estado == Self.estadoEntradaDanada {
            marcarDanada()
            return
        }
        guard lectura.estado == errSecSuccess || lectura.estado == errSecItemNotFound else {
            // Solo el código de macOS: nunca la cuenta ni el contenido.
            Log.escribir("cuenta de Google llavero codigo=\(lectura.estado)")
            estado = .llaveroNoDisponible(lectura.estado)
            return
        }
        if lectura.estado == errSecSuccess {
            guard let datos = lectura.datos,
                  let cuenta = try? JSONDecoder().decode(Guardado.self, from: datos) else {
                // Se abrió, pero lo guardado no es una cuenta: también dañada.
                marcarDanada()
                return
            }
            guardado = cuenta
        } else { guardado = nil }
        error = nil
        recalcular()
    }

    /// Lo que se recordaba de la cuenta ya no vale: ningún token suyo se usa.
    private func marcarDanada() {
        Log.escribir("cuenta de Google entrada=danada")
        invalidarRenovacion()
        guardado = nil
        estado = .danada
    }

    /// «Configurar de nuevo»: tras confirmarlo la persona, borra solo la
    /// cuenta de Google guardada (cliente y sesión); las conexiones y sus
    /// contraseñas no cambian. El borrado es condicional, bajo el bloqueo del
    /// almacén: si otra instancia ya la sustituyó por una sana, se conserva.
    /// Después se relee. Verdadero si la cuenta dañada ya no está.
    @discardableResult
    func configurarDeNuevo() async -> Bool {
        guard estado == .danada, !comprobandoLlavero, !escribiendoLlavero else { return false }
        cancelarInicio()
        invalidarRenovacion()
        escribiendoLlavero = true
        let borrada = await borradorCuentaDanada()
        escribiendoLlavero = false
        if borrada { Log.escribir("cuenta de Google entrada=danada borrada") }
        recuperarDelLlavero(interactivo: false)
        await esperarComprobacion()
        switch estado {
        case .danada:
            error = "No se pudo borrar la cuenta de Google dañada. Vuelve a intentarlo; si sigue pasando, abre el registro desde General › Diagnóstico."
            return false
        case .llaveroNoDisponible:
            return false
        default:
            error = nil
            return true
        }
    }

    var clienteID: String? { guardado?.clienteID }
    /// La cuenta usa (o usará al iniciar sesión) el cliente de Nuvex.
    var usaClienteNuvex: Bool {
        guard let guardado else { return clienteNuvex != nil }
        return guardado.integrado == true
    }
    /// Hay un cliente con el que iniciar sesión, propio o de Nuvex.
    var puedeIniciarSesion: Bool { clienteParaIniciar != nil }

    /// Un cliente propio se respeta siempre. La sesión del cliente de Nuvex
    /// se abre con el que trae esta copia, aunque la anterior usara otro.
    private var clienteParaIniciar: ClienteGoogle? {
        if let guardado, guardado.integrado != true {
            return ClienteGoogle(id: guardado.clienteID, secreto: guardado.secreto)
        }
        if let clienteNuvex { return clienteNuvex }
        return guardado.flatMap { ClienteGoogle(id: $0.clienteID, secreto: $0.secreto) }
    }
    var puedeModificarCorreo: Bool {
        !comprobandoLlavero && correo != nil && !permisoPapeleraRechazado
            && guardado?.permisos?.contains(Self.permisoModificar) == true
    }
    var correo: String? {
        guard !comprobandoLlavero else { return nil }
        if case .conectada(let correo) = estado { return correo }
        return nil
    }

    /// La cuenta guardada, también si su sesión caducó: se puede olvidar.
    var correoGuardado: String? {
        guard !comprobandoLlavero else { return nil }
        switch estado {
        case .conectada(let correo), .caducada(let correo): return correo
        default: return nil
        }
    }

    var mensajePapeleraPendiente: String {
        if comprobandoLlavero { return "Comprobando la cuenta guardada en el Llavero…" }
        switch estado {
        case .sinCliente:
            return "Prepara la cuenta de Google para autorizar el traslado. Mientras tanto, Nuvex conservará los correos."
        case .llaveroNoDisponible:
            return "Recupera el acceso al Llavero para comprobar la cuenta. Mientras tanto, Nuvex conservará los correos."
        case .danada:
            return "Configura de nuevo la cuenta de Google para autorizar el traslado. Mientras tanto, Nuvex conservará los correos."
        case .desconectada:
            return "Inicia sesión con Google para autorizar el traslado. Mientras tanto, Nuvex conservará los correos."
        case .esperandoNavegador:
            return "Completa el inicio de sesión en el navegador. Mientras tanto, Nuvex conservará los correos."
        case .caducada:
            return "La sesión de Google caducó. Vuelve a iniciar sesión; mientras tanto, Nuvex conservará los correos."
        case .conectada:
            return "Falta autorizar el traslado en Google. Mientras tanto, Nuvex conservará los correos."
        }
    }

    var problemaParaLeerCorreo: ProblemaGmail? {
        if comprobandoLlavero { return .llaveroNoDisponible }
        switch estado {
        case .sinCliente, .desconectada: return .sinCuenta
        case .llaveroNoDisponible: return .llaveroNoDisponible
        case .danada: return .cuentaDanada
        case .esperandoNavegador: return .inicioPendiente
        case .caducada: return .sesionCaducada
        case .conectada: return nil
        }
    }

    private func recalcular(caducada: Bool = false) {
        guard let guardado else { estado = clienteNuvex == nil ? .sinCliente : .desconectada; return }
        guard guardado.tokenRenovacion != nil, let correo = guardado.correo else { estado = .desconectada; return }
        estado = caducada ? .caducada(correo) : .conectada(correo)
    }

    // MARK: Cliente OAuth

    func guardarCliente(id: String, secreto: String) async -> Bool {
        guard !comprobandoLlavero, !escribiendoLlavero else { return false }
        if case .llaveroNoDisponible = estado {
            error = "Recupera primero el acceso al Llavero para conservar la cuenta guardada."
            return false
        }
        if estado == .danada {
            error = "Configura de nuevo la cuenta de Google antes de importar un cliente."
            return false
        }
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let secreto = secreto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.hasSuffix(".apps.googleusercontent.com"), !secreto.isEmpty else {
            error = "El ID de cliente termina en .apps.googleusercontent.com y el secreto no puede estar vacío."
            return false
        }
        let nuevo = Guardado(clienteID: id, secreto: secreto)
        guard await escribirLlavero(nuevo) else {
            if await comprobarPermisoContrasenas() {
                error = "macOS debe autorizar el uso de tus contraseñas guardadas. Pulsa Permitir… y vuelve a guardar el cliente."
            } else {
                error = "No se pudo guardar el cliente en el Llavero."
            }
            return false
        }
        requierePermisoContrasenas = false
        cancelarInicio()
        invalidarRenovacion()
        guardado = nuevo
        error = nil
        recalcular()
        return true
    }

    func olvidarCliente() async {
        var esperado = guardado
        esperado?.tokenRenovacion = nil
        esperado?.correo = nil
        esperado?.permisos = nil
        guard await cerrarSesion() else { return }
        guard guardado == esperado, idInicio == nil else {
            error = "La cuenta cambió mientras se cerraba la sesión. Revisa la cuenta actual antes de olvidarla."
            return
        }
        guard !escribiendoLlavero else { return }
        escribiendoLlavero = true
        let borrado = await borradorLlavero()
        escribiendoLlavero = false
        guard borrado else {
            error = "No se pudo borrar el cliente del Llavero. La sesión se cerró, pero el cliente se conserva."
            return
        }
        guardado = nil
        recalcular()
    }

    // MARK: Sesión

    /// Devuelve el intento iniciado, o nil si no se pudo empezar.
    /// `elegirCuenta`: Google muestra el selector de cuentas aunque haya una
    /// sesión abierta en el navegador («Cambiar de cuenta…»).
    @discardableResult
    /// `pista`: la cuenta que Google propone («login_hint»), al recuperar una
    /// sesión caducada o un permiso desde la ventana del código.
    func iniciarSesion(modificarCorreo: Bool = false, elegirCuenta: Bool = false, pista: String? = nil) -> UUID? {
        guard !comprobandoLlavero, !escribiendoLlavero else { return nil }
        if case .llaveroNoDisponible = estado {
            error = "Recupera primero el acceso a las contraseñas guardadas para conservar la cuenta."
            return nil
        }
        if estado == .danada {
            error = "Configura de nuevo la cuenta de Google antes de iniciar sesión."
            return nil
        }
        guard !revocandoAnterior else {
            error = "Espera unos segundos: Google está retirando el acceso de la cuenta anterior."
            return nil
        }
        guard let cliente = clienteParaIniciar else { error = ErrorGoogle.sinCliente.localizedDescription; return nil }
        // Lo sustituye un intento nuevo: no es una cancelación de la persona.
        cancelarInicio(publicar: false)
        let id = UUID()
        idInicio = id
        let pedirTokens = self.pedirTokens
        let abrirNavegador = self.abrirNavegador
        let permisosSolicitados = Self.permisosOAuth(modificar: modificarCorreo)
        error = nil
        estado = .esperandoNavegador
        inicio = Task { [weak self] in
            guard self?.idInicio == id, !Task.isCancelled else { return }
            do {
                let servidor = try ServidorRedireccion()
                self?.servidor = servidor
                let verificador = ExtractorCodigo.verificadorPKCE()
                let estadoOAuth = ExtractorCodigo.verificadorPKCE()
                var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
                url.queryItems = [
                    URLQueryItem(name: "client_id", value: cliente.id),
                    URLQueryItem(name: "redirect_uri", value: servidor.direccion),
                    URLQueryItem(name: "response_type", value: "code"),
                    URLQueryItem(name: "scope", value: permisosSolicitados),
                    URLQueryItem(name: "code_challenge", value: ExtractorCodigo.desafioPKCE(verificador)),
                    URLQueryItem(name: "code_challenge_method", value: "S256"),
                    URLQueryItem(name: "state", value: estadoOAuth),
                    URLQueryItem(name: "access_type", value: "offline"),
                    URLQueryItem(name: "prompt", value: elegirCuenta ? "select_account consent" : "consent"),
                ] + (elegirCuenta ? [] : (pista.map { [URLQueryItem(name: "login_hint", value: $0)] } ?? []))
                guard abrirNavegador(url.url!) else {
                    throw ErrorGoogle.respuesta("No se pudo abrir el navegador para iniciar sesión. Revisa el navegador predeterminado y vuelve a intentarlo.")
                }
                let respuesta = try await servidor.esperar()
                try Task.checkCancellation()
                guard self?.idInicio == id else { return }
                guard respuesta["state"] == estadoOAuth else { throw ErrorGoogle.respuesta("La respuesta de Google no corresponde a este inicio de sesión.") }
                if let fallo = respuesta["error"] {
                    throw fallo == "access_denied" ? ErrorGoogle.cancelado : ErrorGoogle.respuesta("Google respondió: \(fallo)")
                }
                guard let codigo = respuesta["code"] else { throw ErrorGoogle.respuesta("Google no devolvió el código de autorización.") }
                let tokens = try await pedirTokens([
                    "code": codigo, "client_id": cliente.id, "client_secret": cliente.secreto,
                    "redirect_uri": servidor.direccion, "grant_type": "authorization_code", "code_verifier": verificador,
                ])
                try Task.checkCancellation()
                guard self?.idInicio == id else { return }
                guard let renovacion = tokens["refresh_token"] as? String else {
                    throw ErrorGoogle.respuesta("Google no entregó un token de renovación. Quita el acceso de Nuvex en tu cuenta de Google y vuelve a intentarlo.")
                }
                let correo = (tokens["id_token"] as? String).flatMap(ExtractorCodigo.correoDeIDToken) ?? "tu cuenta"
                await self?.completarInicio(id, cliente: cliente, renovacion: renovacion, correo: correo,
                                           tokens: tokens, permisosSolicitados: permisosSolicitados)
            } catch {
                guard self?.idInicio == id else { return }
                self?.fallarInicio(error)
            }
        }
        return id
    }

    func cancelarInicio(publicar: Bool = true) {
        if let escribiendo = escribiendoInicio, escribiendo == idInicio {
            // La sesión ya se está guardando: se deshace al terminar, antes de
            // anunciar la cancelación.
            cancelacionDuranteEscritura = true
            return
        }
        if publicar, let intento = idInicio { desenlace = .init(intento: intento, resultado: .cancelado) }
        idInicio = nil
        inicio?.cancel()
        inicio = nil
        servidor?.cerrar()
        servidor = nil
        if estado == .esperandoNavegador { recalcular() }
    }

    private func completarInicio(_ id: UUID, cliente: ClienteGoogle, renovacion: String, correo: String,
                                tokens: [String: Any], permisosSolicitados: String) async {
        // El token pertenece al cliente con el que se pidió: se guardan juntos.
        // Un cliente propio que cambió mientras tanto invalida el intento.
        let propio = self.guardado.map { $0.integrado != true } ?? false
        guard !escribiendoLlavero, !propio || self.guardado?.clienteID == cliente.id else {
            fallarInicio(ErrorGoogle.respuesta("La cuenta guardada estaba cambiando. Vuelve a iniciar sesión."))
            return
        }
        var guardado = self.guardado ?? Guardado(clienteID: cliente.id, secreto: cliente.secreto, integrado: true)
        if guardado.integrado == true {
            guardado.clienteID = cliente.id
            guardado.secreto = cliente.secreto
        }
        let mismaCuenta = guardado.correo?.caseInsensitiveCompare(correo) == .orderedSame
        guardado.desde = mismaCuenta ? guardado.desde : Date()
        guardado.tokenRenovacion = renovacion
        guardado.correo = correo
        // OAuth permite omitir scope si coincide con lo solicitado. Si Google
        // devuelve una concesión parcial, se respeta exclusivamente esa lista.
        do {
            guardado.permisos = try Self.permisosConcedidos(tokens["scope"] as? String, solicitados: permisosSolicitados)
        } catch {
            fallarInicio(error)
            return
        }
        let anterior = self.guardado
        escribiendoInicio = id
        cancelacionDuranteEscritura = false
        let escrita = await escribirLlavero(guardado)
        // El marcador sigue puesto hasta el desenlace final: otra pulsación de
        // Cancelar durante la reversión tampoco se anuncia antes de tiempo.
        func terminarEscritura() -> Bool {
            escribiendoInicio = nil
            defer { cancelacionDuranteEscritura = false }
            return cancelacionDuranteEscritura
        }
        guard idInicio == id else { _ = terminarEscritura(); return }
        guard escrita else {
            if terminarEscritura() { cancelarInicio() } else {
                fallarInicio(ErrorGoogle.respuesta("No se pudo guardar la sesión en el Llavero."))
            }
            return
        }
        invalidarRenovacion()
        if cancelacionDuranteEscritura {
            // Se deshace la sesión recién escrita: se restaura la anterior o,
            // si no había (cliente de Nuvex), se borra. Si no se puede, lo
            // guardado es la verdad: la cuenta queda conectada y se explica.
            let revertida = if let anterior { await escribirLlavero(anterior) } else { await borrarDelLlavero() }
            if revertida {
                self.guardado = anterior
            } else {
                self.guardado = guardado
                Log.escribir("cuenta de Google guardada tras cancelar el inicio")
            }
            invalidarRenovacion()
            _ = terminarEscritura()
            cancelarInicio()
            recalcular()
            if self.guardado == guardado {
                error = "No se pudo deshacer el inicio de sesión: la cuenta quedó conectada. Usa Detalles › Olvidar cuenta… si no quieres usarla."
            }
            return
        }
        _ = terminarEscritura()
        self.guardado = guardado
        // Al cambiar a otra cuenta, la anterior deja de tener acceso. Con la
        // misma cuenta no se revoca: Google retiraría también el token nuevo.
        if let viejo = anterior?.tokenRenovacion, viejo != renovacion,
           let correoAnterior = anterior?.correo, correoAnterior.caseInsensitiveCompare(correo) != .orderedSame {
            revocacionesPendientes += 1
            let revocar = revocarToken
            Task { [weak self] in
                let fallo = await revocar(viejo)
                guard let self else { return }
                self.revocacionesPendientes -= 1
                // La cuenta nueva sigue guardada; solo se avisa de la anterior.
                if fallo != nil, self.idInicio == nil {
                    self.error = "Cambiaste de cuenta, pero Google no confirmó que \(correoAnterior) perdiera el acceso. Revísalo desde esa cuenta de Google."
                }
            }
        }
        if let token = tokens["access_token"] as? String {
            acceso = (token, Date().addingTimeInterval(TimeInterval(tokens["expires_in"] as? Int ?? 3000)))
        }
        servidor = nil
        inicio = nil
        let intento = idInicio
        idInicio = nil
        error = nil
        Log.escribir("cuenta de Google conectada para leer códigos")
        recalcular()
        if let intento { desenlace = .init(intento: intento, resultado: .autorizado) }
        NSApp?.activate(ignoringOtherApps: true)
    }

    private func fallarInicio(_ fallo: Error) {
        servidor?.cerrar()
        servidor = nil
        inicio = nil
        let intento = idInicio
        idInicio = nil
        let cancelado = fallo is CancellationError || (fallo as? ErrorGoogle) == .cancelado
        if fallo is CancellationError {
            recalcular()
        } else {
            error = fallo.localizedDescription
            Log.escribir("inicio de sesión de Google fallido: \(fallo.localizedDescription)")
            recalcular()
        }
        if let intento { desenlace = .init(intento: intento, resultado: cancelado ? .cancelado : .fallido) }
    }

    /// Revoca el acceso en Google y lo borra del Llavero. Conserva el cliente.
    @discardableResult
    func cerrarSesion() async -> Bool {
        guard !comprobandoLlavero, !escribiendoLlavero else { return false }
        cancelarInicio()
        guard var nuevo = guardado else {
            if case .llaveroNoDisponible = estado {
                error = "Recupera el acceso al Llavero antes de cerrar o borrar la cuenta guardada."
                return false
            }
            // Una cuenta dañada no se cierra: se borra con «Configurar de nuevo».
            return estado != .danada
        }
        let token = nuevo.tokenRenovacion
        invalidarRenovacion()
        nuevo.tokenRenovacion = nil
        nuevo.correo = nil
        nuevo.permisos = nil
        guard await escribirLlavero(nuevo) else {
            error = "No se pudo cerrar la sesión guardada en el Llavero. Se conserva la cuenta; recupera el acceso y reintenta."
            return false
        }
        // Ninguna renovación iniciada durante la escritura sobrevive al cierre.
        invalidarRenovacion()
        guardado = nuevo
        error = nil
        recalcular()
        if let token {
            // Como al cambiar de cuenta: mientras Google retira el acceso, no
            // se inicia otra sesión que esa revocación tardía pudiera anular.
            revocacionesPendientes += 1
            let aviso = await revocarToken(token)
            revocacionesPendientes -= 1
            if guardado == nuevo, idInicio == nil { error = aviso }
        }
        return true
    }

    private static func revocarEnGoogle(_ token: String) async -> String? {
        var peticion = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
        peticion.timeoutInterval = 15
        peticion.httpMethod = "POST"
        peticion.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        peticion.httpBody = Self.formulario(["token": token])
        do {
            let (_, respuesta) = try await URLSession.shared.data(for: peticion)
            return (respuesta as? HTTPURLResponse)?.statusCode == 200 ? nil
                : "Sesión cerrada en este equipo. Google no confirmó la revocación; revisa el acceso desde tu cuenta de Google."
        } catch {
            return "Sesión cerrada en este equipo. No se pudo confirmar la revocación en Google; revisa el acceso desde tu cuenta."
        }
    }

    func invalidarAcceso() { acceso = nil }

    /// Token de acceso vigente; lo renueva si caducó.
    func tokenAcceso() async throws -> String {
        // Una escritura en curso (iniciar o cerrar sesión) decide la sesión
        // vigente: no se renueva con la anterior mientras tanto.
        while comprobandoLlavero || escribiendoLlavero { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        if case .llaveroNoDisponible = estado { throw ProblemaGmail.llaveroNoDisponible }
        if estado == .danada { throw ProblemaGmail.cuentaDanada }
        if let acceso, acceso.caduca > Date().addingTimeInterval(60) { return acceso.token }
        let sesion = idSesion
        let actual: RenovacionEnCurso
        if let renovacionEnCurso {
            actual = renovacionEnCurso
        } else {
            guard let guardado else { throw ErrorGoogle.sinCliente }
            guard let renovacion = guardado.tokenRenovacion else { throw ErrorGoogle.sinSesion }
            let pedirTokens = self.pedirTokens
            let tarea: Task<(token: String, caduca: Date), Error> = Task {
                let tokens = try await pedirTokens([
                    "client_id": guardado.clienteID, "client_secret": guardado.secreto,
                    "refresh_token": renovacion, "grant_type": "refresh_token",
                ])
                guard let token = tokens["access_token"] as? String else {
                    throw ErrorGoogle.respuesta("Google no devolvió un token de acceso.")
                }
                return (token: token, caduca: Date().addingTimeInterval(TimeInterval(tokens["expires_in"] as? Int ?? 3000)))
            }
            actual = RenovacionEnCurso(id: UUID(), tarea: tarea)
            renovacionEnCurso = actual
        }
        defer {
            if renovacionEnCurso?.id == actual.id { renovacionEnCurso = nil }
        }
        do {
            let renovado = try await actual.tarea.value
            // La retirada normal de la tarea no equivale a cerrar sesión:
            // varios consumidores pueden reanudarse después de ese defer.
            guard idSesion == sesion else { throw ErrorGoogle.sinSesion }
            if renovacionEnCurso?.id == actual.id {
                acceso = renovado
                if case .caducada = estado { recalcular() }
            }
            return renovado.token
        } catch {
            guard idSesion == sesion else { throw ErrorGoogle.sinSesion }
            if case ErrorGoogle.respuesta(let detalle) = error, detalle.contains("invalid_grant") {
                if renovacionEnCurso?.id == actual.id, idInicio == nil {
                    Log.escribir("la sesión de Google caducó")
                    recalcular(caducada: true)
                }
                throw ErrorGoogle.caducada
            }
            throw error
        }
    }

    /// Impide que una respuesta tardía de OAuth restaure un token de acceso
    /// después de cerrar sesión o reemplazar el cliente configurado.
    private func invalidarRenovacion() {
        renovacionEnCurso?.tarea.cancel()
        renovacionEnCurso = nil
        acceso = nil
        idSesion = UUID()
        avisoPapelera = nil
        permisoPapeleraRechazado = false
    }

    /// Operación secundaria: nunca cambia el resultado de la conexión VPN ni
    /// abre OAuth. La referencia impide usar un ID en otra cuenta o sesión.
    func moverCorreoUsado(_ mensaje: MensajeCodigoGmail,
                         preferencias: Preferencias? = nil,
                         mover: (String, String) async throws -> Void = PapeleraGmail.mover) async {
        let preferencias = preferencias ?? .shared
        guard mensaje.sesion == idSesion, preferencias.soloLectura == nil,
              preferencias.ajustes.enviarCorreoPapelera, puedeModificarCorreo else { return }
        do {
            let token = try await tokenAcceso()
            guard mensaje.sesion == idSesion, preferencias.soloLectura == nil,
                  preferencias.ajustes.enviarCorreoPapelera, puedeModificarCorreo else { return }
            try await mover(mensaje.id, token)
            guard mensaje.sesion == idSesion else { return }
            Log.escribir("gmail estado=correo_en_papelera")
        } catch {
            guard mensaje.sesion == idSesion else { return }
            if let problema = error as? ProblemaGmail, problema == .sesionCaducada { invalidarAcceso() }
            if let problema = error as? ProblemaGmail, problema == .sinPermiso {
                permisoPapeleraRechazado = true
                avisoPapelera = "Falta permiso para mover el correo utilizado. Autoriza la papelera en Cuenta de Google."
            } else {
                avisoPapelera = "Gmail no confirmó el traslado de un correo utilizado. Revisa el mensaje en Gmail y muévelo a la papelera si sigue allí."
            }
            Log.escribir("gmail estado=papelera_sin_confirmar")
        }
    }

    func descartarAvisoPapelera() { avisoPapelera = nil }

    // MARK: Red

    private static func formulario(_ campos: [String: String]) -> Data {
        var permitidos = CharacterSet.alphanumerics
        permitidos.insert(charactersIn: "-._~")
        return Data(campos.map { clave, valor in
            "\(clave)=\(valor.addingPercentEncoding(withAllowedCharacters: permitidos) ?? "")"
        }.joined(separator: "&").utf8)
    }

    private static func pedirToken(_ campos: [String: String]) async throws -> [String: Any] {
        var peticion = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!, timeoutInterval: 15)
        peticion.httpMethod = "POST"
        peticion.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        peticion.httpBody = formulario(campos)
        let (datos, respuesta) = try await URLSession.shared.data(for: peticion)
        let json = (try? JSONSerialization.jsonObject(with: datos) as? [String: Any]) ?? [:]
        guard (respuesta as? HTTPURLResponse)?.statusCode == 200 else {
            let fallo = json["error"] as? String ?? "error desconocido"
            let detalle = json["error_description"] as? String ?? ""
            throw ErrorGoogle.respuesta("Google rechazó la petición (\(fallo)). \(detalle)")
        }
        return json
    }

    // MARK: Llavero

    /// Anota si la escritura falló por falta de permiso para la clave de las
    /// contraseñas (en el entorno aislado, el almacén de prueba).
    private func comprobarPermisoContrasenas() async -> Bool {
        requierePermisoContrasenas = await Task.detached(priority: .userInitiated) {
            AlmacenSecretos.compartido.requierePermiso
        }.value
        return requierePermisoContrasenas
    }

    /// Pide a macOS, fuera del hilo principal, el permiso para la clave de
    /// las contraseñas guardadas. Un único permiso vale para todas.
    func permitirContrasenas() async {
        let estado = await Task.detached(priority: .userInitiated) { AlmacenSecretos.compartido.desbloquear() }.value
        if estado == errSecSuccess {
            requierePermisoContrasenas = false
            error = nil
        } else if estado != errSecUserCanceled {
            Log.escribir("almacen desbloquear codigo=\(estado)")
            error = "macOS no permitió usar las contraseñas guardadas. Vuelve a pulsar Permitir…"
        }
    }

    nonisolated private static let servicio = "nuvex.google"
    nonisolated private static let cuenta = "cuenta"
    /// Resultado propio de la lectura: el almacén se abre, pero la entrada de
    /// la cuenta no. Distinto de `errSecDecode`, que es el almacén entero.
    nonisolated static let estadoEntradaDanada: OSStatus = errSecInvalidData

    nonisolated private static func leerLlavero(interactivo: Bool) -> (datos: Data?, estado: OSStatus) {
        let contexto = LAContext()
        contexto.interactionNotAllowed = !interactivo
        let consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: servicio, kSecAttrAccount as String: cuenta,
                                       kSecUseAuthenticationContext as String: contexto,
                                       kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var resultado: CFTypeRef?
        let estado = LlaveroSistema.copiar(consulta, &resultado)
        if estado == errSecDecode, AlmacenSecretos.compartido.entradaDanada(AlmacenSecretos.Clave(servicio: servicio, cuenta: cuenta)) {
            return (nil, estadoEntradaDanada)
        }
        return (resultado as? Data, estado)
    }

    private func borrarDelLlavero() async -> Bool {
        guard !escribiendoLlavero else { return false }
        escribiendoLlavero = true
        defer { escribiendoLlavero = false }
        return await borradorLlavero()
    }

    private func escribirLlavero(_ guardado: Guardado) async -> Bool {
        guard !escribiendoLlavero, let datos = try? JSONEncoder().encode(guardado) else { return false }
        escribiendoLlavero = true
        defer { escribiendoLlavero = false }
        return await escritorLlavero(datos)
    }

    nonisolated private static func escribirDatosLlavero(_ datos: Data) -> Bool {
        let consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: servicio, kSecAttrAccount as String: cuenta]
        let actualizado = LlaveroSistema.actualizar(consulta, [kSecValueData as String: datos])
        if actualizado == errSecItemNotFound {
            var nuevo = consulta
            nuevo[kSecValueData as String] = datos
            nuevo[kSecAttrLabel as String] = "Nuvex: cuenta de Google para códigos"
            return LlaveroSistema.agregar(nuevo) == errSecSuccess
        }
        return actualizado == errSecSuccess
    }

    nonisolated private static func borrarSiDanada() -> Bool {
        // También está dañada si se abre pero lo que contiene no es una cuenta.
        let resultado = AlmacenSecretos.compartido.borrarSiDanada(AlmacenSecretos.Clave(servicio: servicio, cuenta: cuenta)) {
            (try? JSONDecoder().decode(Guardado.self, from: $0)) != nil
        }
        return resultado == errSecSuccess || resultado == errSecItemNotFound
    }

    nonisolated private static func borrarLlavero() -> Bool {
        let consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: servicio, kSecAttrAccount as String: cuenta]
        let resultado = LlaveroSistema.borrar(consulta)
        return resultado == errSecSuccess || resultado == errSecItemNotFound
    }
}

// MARK: - Redirección local

/// Servidor HTTP de un solo uso en 127.0.0.1 que recibe la respuesta de
/// Google tras iniciar sesión (OAuth para apps de escritorio). Espera hasta
/// cinco minutos y atiende una única petición.
final class ServidorRedireccion: @unchecked Sendable {
    let direccion: String
    private let fd: Int32
    private let cerrojo = NSLock()
    private var cerrado = false

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ErrorGoogle.respuesta("No se pudo abrir el puerto local para Google.") }
        var direccion = sockaddr_in()
        direccion.sin_family = sa_family_t(AF_INET)
        direccion.sin_addr.s_addr = inet_addr("127.0.0.1")
        direccion.sin_port = 0
        direccion.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        var tamano = socklen_t(MemoryLayout<sockaddr_in>.size)
        let enlazado = withUnsafeMutablePointer(to: &direccion) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { puntero -> Bool in
                bind(fd, puntero, tamano) == 0 && listen(fd, 1) == 0 && getsockname(fd, puntero, &tamano) == 0
            }
        }
        guard enlazado else { close(fd); throw ErrorGoogle.respuesta("No se pudo abrir el puerto local para Google.") }
        self.fd = fd
        self.direccion = "http://127.0.0.1:\(UInt16(bigEndian: direccion.sin_port))"
    }

    func cerrar() {
        cerrojo.lock(); defer { cerrojo.unlock() }
        guard !cerrado else { return }
        cerrado = true
        shutdown(fd, SHUT_RDWR)
        close(fd)
    }

    /// Parámetros de la petición de vuelta (code, state o error).
    func esperar() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuacion in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    continuacion.resume(with: Result { try atender() })
                }
            }
        } onCancel: {
            cerrar()
        }
    }

    private func atender() throws -> [String: String] {
        defer { cerrar() }
        var sondeo = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let limite = Date().addingTimeInterval(300)
        while true {
            let restante = Int32(max(0, limite.timeIntervalSinceNow) * 1000)
            guard restante > 0 else { throw ErrorGoogle.respuesta("Se agotó el tiempo para iniciar sesión en Google.") }
            let listo = poll(&sondeo, 1, min(restante, 1000))
            if listo < 0 && errno == EINTR { continue }
            if listo < 0 || cerradoAhora { throw CancellationError() }
            if listo == 0 { continue }
            let cliente = accept(fd, nil, nil)
            guard cliente >= 0 else { throw CancellationError() }
            defer { close(cliente) }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let leidos = read(cliente, &buffer, buffer.count)
            let peticion = String(decoding: buffer.prefix(max(0, leidos)), as: UTF8.self)
            // Primera línea: «GET /?code=…&state=… HTTP/1.1». Otras rutas (favicon) se ignoran.
            let partes = peticion.split(separator: " ", maxSplits: 2)
            guard partes.count >= 2, partes[0] == "GET", let componentes = URLComponents(string: String(partes[1])),
                  componentes.path == "/" else {
                responder(cliente, estado: "404 Not Found", cuerpo: "")
                continue
            }
            var parametros: [String: String] = [:]
            componentes.queryItems?.forEach { parametros[$0.name] = $0.value ?? "" }
            let exito = parametros["code"] != nil
            responder(cliente, estado: "200 OK", cuerpo: """
                <!doctype html><html lang="es"><meta charset="utf-8"><title>Nuvex</title>
                <body style="font: 15px -apple-system, sans-serif; text-align: center; padding: 64px; color: #333">
                <h2>\(exito ? "Cuenta conectada a Nuvex" : "No se conectó la cuenta")</h2>
                <p>\(exito ? "Ya puedes cerrar esta pestaña y volver a Nuvex." : "Vuelve a Nuvex para intentarlo de nuevo.")</p>
                </body></html>
                """)
            return parametros
        }
    }

    private var cerradoAhora: Bool { cerrojo.lock(); defer { cerrojo.unlock() }; return cerrado }

    private func responder(_ cliente: Int32, estado: String, cuerpo: String) {
        let datos = Array(cuerpo.utf8)
        let cabecera = "HTTP/1.1 \(estado)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(datos.count)\r\nConnection: close\r\n\r\n"
        let respuesta = Array(cabecera.utf8) + datos
        _ = respuesta.withUnsafeBytes { write(cliente, $0.baseAddress, respuesta.count) }
    }
}
