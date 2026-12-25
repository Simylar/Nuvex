import AppKit
import ServiceManagement
import Darwin

enum ModoDemostracion {
    static var activo: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--captura") || CommandLine.arguments.contains("--guia-estilo")
            || CommandLine.arguments.contains("--verificar-interfaz")
        #else
        false
        #endif
    }
}

/// Registro a fichero. Una app de barra de menus no tiene consola donde mirar,
/// asi que sin esto cualquier fallo es invisible.
enum Log {
    static let ruta = Paths.userHome + "/Library/Logs/Nuvex.log"
    private static let maximo = 2 * 1_024 * 1_024
    private static let cerrojo = NSLock()

    static func escribir(_ mensaje: String) {
        cerrojo.lock(); defer { cerrojo.unlock() }
        let linea = "\(marca(Date())) \(mensaje)\n"
        guard let datos = linea.data(using: .utf8) else { return }
        rotarSiNecesario(ruta, maximo: maximo)
        guard prepararArchivo(), let fh = FileHandle(forWritingAtPath: ruta) else { return }
        fh.seekToEndOfFile(); fh.write(datos); try? fh.close()
    }

    /// Fecha y hora locales, siempre «2026-12-25 09:05:07»: sin la fecha no se
    /// sabe de qué día es una línea, y el idioma de la Mac no cambia el formato.
    static func marca(_ fecha: Date, zona: TimeZone = .current) -> String {
        let formato = Date.ISO8601FormatStyle(timeZone: zona).year().month().day()
            .dateTimeSeparator(.space).time(includingFractionalSeconds: false)
        return fecha.formatted(formato)
    }

    /// Conserva una generación para que el registro no crezca indefinidamente.
    /// Es interna para comprobarla con una ruta temporal en las pruebas.
    static func rotarSiNecesario(_ archivo: String, maximo: Int,
                                 archivos: FileManager = .default) {
        guard let atributos = try? archivos.attributesOfItem(atPath: archivo),
              let bytes = atributos[.size] as? NSNumber, bytes.intValue >= maximo else { return }
        let anterior = archivo + ".1"
        try? archivos.removeItem(atPath: anterior)
        do { try archivos.moveItem(atPath: archivo, toPath: anterior) }
        catch { return }
        try? archivos.setAttributes([.posixPermissions: 0o600], ofItemAtPath: anterior)
    }

    @discardableResult
    private static func prepararArchivo() -> Bool {
        let files = FileManager.default
        if !files.fileExists(atPath: ruta) {
            guard files.createFile(atPath: ruta, contents: nil,
                                   attributes: [.posixPermissions: 0o600]) else { return false }
        }
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ruta)
        return true
    }

    /// Abre el registro con la app predeterminada para .log (Consola).
    @MainActor static func mostrar() {
        guard prepararArchivo() else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: ruta))
    }
}

// Ruta al motor. Se resuelve junto al bundle de la app o, si no, en la
// carpeta de scripts, para poder ejecutar la app desde cualquier sitio.
enum Paths {
    // Un lanzador puede heredar HOME/XDG_CONFIG_HOME de otra app. Los perfiles
    // se resuelven desde el hogar que fija el entorno: el registrado por macOS
    // en la app publicada o una carpeta temporal en pruebas y depuración.
    static var userHome: String { EntornoNuvex.hogar }
    static let environment: [String: String] = {
        var values = ProcessInfo.processInfo.environment
        values["HOME"] = userHome
        values["XDG_CONFIG_HOME"] = userHome + "/.config"
        return values
    }()
    static let nuvexctl: String = {
        Bundle.main.resourceURL?.appendingPathComponent("nuvexctl.sh").path ?? ""
    }()
    static let perfiles = userHome + "/.config/nuvex/profiles.json"
}

/// Abrir al iniciar sesión mediante el registro de ítems de inicio de macOS.
@MainActor
enum InicioDeSesion {
    static var activo: Bool { !EntornoNuvex.aislado && SMAppService.mainApp.status == .enabled }
    static var requiereAprobacion: Bool { !EntornoNuvex.aislado && SMAppService.mainApp.status == .requiresApproval }

    static func cambiar(_ activar: Bool) throws {
        EntornoNuvex.exigirMacReal("cambiar el inicio de sesión de macOS")
        if activar { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }

    static func abrirAjustesDelSistema() {
        EntornoNuvex.exigirMacReal("abrir los ítems de inicio de sesión de macOS")
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Oculta datos personales o internos en textos de diagnóstico que la persona
/// puede copiar o compartir: direcciones IP, correos, tokens y rutas de su
/// carpeta personal. El texto sigue explicando el problema.
enum Redaccion {
    private static let grupo = "[0-9a-f]{1,4}"
    private static let reglas: [(patron: String, reemplazo: String)] = [
        // Correos antes que dominios, también con letras acentuadas.
        (#"[\p{L}\p{N}._%+-]+@[\p{L}\p{N}.-]+\.\p{L}{2,}"#, "[correo]"),
        // IPv4, con prefijo o puerto opcionales.
        (#"\b(?:\d{1,3}\.){3}\d{1,3}(?:/\d{1,2})?\b"#, "[dirección IP]"),
        // IPv6 abreviada con «::» (2001:db8::, ::1, fe80::1) o con cuatro grupos
        // o más. Una hora (12:30:45) no coincide.
        ("(?i)(?<![0-9a-f:])(?:\(grupo)(?::\(grupo)){0,6})?::(?:\(grupo)(?::\(grupo)){0,6})?(?![0-9a-f:])(?:/\\d{1,3})?",
         "[dirección IP]"),
        ("(?i)(?<![0-9a-f:])(?:\(grupo):){3,7}\(grupo)(?![0-9a-f:])(?:/\\d{1,3})?", "[dirección IP]"),
        // Tokens, códigos largos o valores codificados.
        (#"\b[A-Za-z0-9_\-]{32,}\b"#, "[dato oculto]"),
        // Carpeta personal de otra cuenta, aunque su nombre tenga espacios.
        (#"/Users/[^/\n]+?(?=/)"#, "~"),
        (#"/Users/[^/\s]+"#, "~"),
    ]

    static func texto(_ entrada: String) -> String {
        // La carpeta personal propia primero: puede contener espacios.
        let propia = entrada.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return reglas.reduce(propia) { texto, regla in
            texto.replacingOccurrences(of: regla.patron, with: regla.reemplazo, options: .regularExpression)
        }
    }
}
