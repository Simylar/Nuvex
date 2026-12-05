import Foundation

/// Por qué no se pudo leer el código del correo, explicado para la persona y
/// con lo que puede hacer para resolverlo.
enum ProblemaGmail: LocalizedError, Equatable, Sendable {
    /// Google invalidó la sesión (`invalid_grant`): hay que volver a iniciarla.
    case sesionCaducada
    /// No hay cuenta conectada o falta el cliente OAuth.
    case sinCuenta
    /// No se pudo leer la sesión guardada; no demuestra un fallo de Google.
    case llaveroNoDisponible
    /// La cuenta guardada está dañada: permitir no la arregla, hay que
    /// configurarla de nuevo.
    case cuentaDanada
    case inicioPendiente
    case remitenteNoConfigurado
    /// El cliente OAuth no es válido (`invalid_client`, `unauthorized_client`).
    case clienteNoValido
    /// La sesión no tiene el permiso de lectura de Gmail.
    case sinPermiso
    /// La Gmail API no está activada en el proyecto de Google Cloud.
    case apiDesactivada
    /// Demasiadas consultas seguidas.
    case limite
    /// No hay conexión con Google.
    case sinRed
    /// Google respondió con un error inesperado.
    case servidor(Int)

    enum Accion: Equatable, Sendable {
        /// Volver a iniciar sesión en Ajustes › Cuenta de Google.
        case cuentaGoogle
        case conexion
        /// Abrir la Gmail API en la consola de Google Cloud.
        case activarAPI
        /// Volver a buscar el correo.
        case reintentar
    }

    var titulo: String {
        switch self {
        case .sesionCaducada: return "La sesión de Google caducó"
        case .sinCuenta: return "No hay ninguna cuenta de Google conectada"
        case .llaveroNoDisponible: return "Nuvex necesita tu permiso para leer Gmail"
        case .cuentaDanada: return "No se pudo leer tu cuenta de Google"
        case .inicioPendiente: return "Falta completar el inicio de sesión"
        case .remitenteNoConfigurado: return "Falta el remitente del código"
        case .clienteNoValido: return "Google no aceptó la configuración importada"
        case .sinPermiso: return "Falta el permiso para leer Gmail"
        case .apiDesactivada: return "Gmail no está activado en tu proyecto de Google"
        case .limite: return "Google pidió esperar un momento"
        case .sinRed: return "Sin conexión con Gmail"
        case .servidor: return "Gmail no respondió bien"
        }
    }

    /// Identificador estable y sin datos personales para el registro.
    var codigoDiagnostico: String {
        switch self {
        case .sesionCaducada: return "sesion_caducada"
        case .sinCuenta: return "sin_cuenta"
        case .llaveroNoDisponible: return "llavero_no_disponible"
        case .cuentaDanada: return "cuenta_danada"
        case .inicioPendiente: return "inicio_pendiente"
        case .remitenteNoConfigurado: return "remitente_no_configurado"
        case .clienteNoValido: return "cliente_no_valido"
        case .sinPermiso: return "sin_permiso"
        case .apiDesactivada: return "api_desactivada"
        case .limite: return "limite"
        case .sinRed: return "sin_red"
        case .servidor(let codigo): return "servidor_\(codigo)"
        }
    }

    var detalle: String {
        switch self {
        case .sesionCaducada:
            return "Vuelve a iniciar sesión en Ajustes › Cuenta de Google. Si pasa cada 7 días, publica la app de tu proyecto de Google Cloud (docs/gmail.md)."
        case .sinCuenta:
            return "Conecta tu cuenta en Ajustes › Cuenta de Google para que Nuvex lea el código."
        case .llaveroNoDisponible:
            return "Pulsa Permitir… y acepta el aviso de macOS. Tu cuenta de Google se conserva; no hace falta volver a iniciar sesión."
        case .cuentaDanada:
            return "Configúrala de nuevo en Ajustes › Códigos por correo para leer códigos. Mientras tanto, puedes escribirlos al conectar."
        case .inicioPendiente:
            return "Completa el inicio de sesión en el navegador y vuelve a buscar el código."
        case .remitenteNoConfigurado:
            return "Añade el remitente en los ajustes de esta conexión para buscar el correo del código."
        case .clienteNoValido:
            return "Revisa el ID y el secreto del cliente en Ajustes › Cuenta de Google; quizá se borró o cambió en Google Cloud."
        case .sinPermiso:
            return "Al iniciar sesión no se concedió la lectura de Gmail. Desconecta la cuenta y vuelve a conectarla marcando ese permiso."
        case .apiDesactivada:
            return "En Google Cloud, activa «Gmail API» en el mismo proyecto del archivo que importaste y vuelve a intentarlo en un minuto."
        case .limite:
            return "Nuvex volverá a intentarlo en unos segundos."
        case .sinRed:
            return "Revisa tu conexión a Internet. Nuvex sigue intentándolo mientras espera el código."
        case .servidor:
            // El código HTTP va al registro, no a la persona.
            return "Google tuvo un problema momentáneo. Nuvex sigue intentándolo mientras espera el código."
        }
    }

    var errorDescription: String? { "\(titulo). \(detalle)" }

    var accion: Accion {
        switch self {
        case .sesionCaducada, .sinCuenta, .llaveroNoDisponible, .cuentaDanada, .inicioPendiente, .clienteNoValido, .sinPermiso:
            return .cuentaGoogle
        case .remitenteNoConfigurado: return .conexion
        case .apiDesactivada: return .activarAPI
        case .limite, .sinRed, .servidor: return .reintentar
        }
    }

    /// Si es definitivo no tiene sentido seguir consultando: no se resolverá
    /// solo mientras se espera el código.
    var definitivo: Bool { accion != .reintentar }

    static let consolaGmailAPI = URL(string: "https://console.cloud.google.com/apis/library/gmail.googleapis.com")!

    /// Clasifica una respuesta de error de la Gmail API.
    static func clasificar(estado: Int, cuerpo: Data) -> ProblemaGmail {
        let json = (try? JSONSerialization.jsonObject(with: cuerpo) as? [String: Any]) ?? [:]
        let error = json["error"] as? [String: Any] ?? [:]
        var razones = Set<String>()
        for lista in [error["errors"], error["details"]] {
            for elemento in lista as? [[String: Any]] ?? [] {
                if let razon = elemento["reason"] as? String { razones.insert(razon) }
            }
        }
        if let estadoTexto = error["status"] as? String { razones.insert(estadoTexto) }
        let mensaje = (error["message"] as? String ?? "").lowercased()

        if razones.contains("accessNotConfigured") || razones.contains("SERVICE_DISABLED")
            || mensaje.contains("has not been used in project") || mensaje.contains("it is disabled") {
            return .apiDesactivada
        }
        if razones.contains("ACCESS_TOKEN_SCOPE_INSUFFICIENT") || razones.contains("insufficientPermissions")
            || mensaje.contains("insufficient authentication scopes") {
            return .sinPermiso
        }
        if estado == 429 || razones.contains("rateLimitExceeded") || razones.contains("userRateLimitExceeded")
            || razones.contains("RESOURCE_EXHAUSTED") {
            return .limite
        }
        if estado == 401 { return .sesionCaducada }
        return .servidor(estado)
    }

    /// Clasifica un error del servidor de tokens de Google (`/token`).
    static func clasificarToken(_ codigoError: String) -> ProblemaGmail {
        switch codigoError {
        case "invalid_grant": return .sesionCaducada
        case "invalid_client", "unauthorized_client", "deleted_client": return .clienteNoValido
        default: return .servidor(400)
        }
    }

    /// Clasifica un error de red de URLSession.
    static func clasificar(_ error: Error) -> ProblemaGmail? {
        if let problema = error as? ProblemaGmail { return problema }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return nil }
        return .sinRed
    }
}

/// Configurar Gmail desde la conexión que necesita el código y volver a ella.
/// Cada inicio de sesión en Google es un intento con su identificador; el
/// regreso y la activación de la lectura solo atienden al intento iniciado
/// desde el recorrido vigente. El consentimiento de Google queda aparte.
enum RetornoGmail {
    enum Resultado: Equatable, Sendable { case autorizado, cancelado, fallido }
    struct Desenlace: Equatable, Sendable {
        let intento: UUID
        let resultado: Resultado
    }
    enum Decision: Equatable {
        case quedarse
        /// `activarLectura`: la conexión pasa a leer Gmail si aún no lo hacía.
        case volver(activarLectura: Bool)
    }

    /// Autorizar vuelve y activa la lectura; cancelar vuelve sin activarla;
    /// un fallo se queda en la cuenta para resolverlo. El desenlace de otro
    /// intento, o sin recorrido, no cambia nada.
    static func decidir(_ desenlace: Desenlace, intentoDelRecorrido: UUID?) -> Decision {
        guard let intentoDelRecorrido, desenlace.intento == intentoDelRecorrido else { return .quedarse }
        switch desenlace.resultado {
        case .autorizado: return .volver(activarLectura: true)
        case .cancelado: return .volver(activarLectura: false)
        case .fallido: return .quedarse
        }
    }
}
