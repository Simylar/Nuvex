import Foundation
import LocalAuthentication
import Security

/// Dónde vive el estado de Nuvex.
///
/// La app publicada usa la Mac real: el hogar del usuario, su Llavero, las
/// preferencias `local.gertcode.nuvex` y el ayudante. Las pruebas, las capturas
/// y las verificaciones de interfaz trabajan en una carpeta temporal propia con
/// un Llavero en memoria. Desde ese entorno, ejecutar el ayudante, pedir la
/// identidad de la persona o cambiar el inicio de sesión de macOS detiene el
/// proceso al momento: un fallo así indica una prueba que tocaría la Mac real.
///
/// - Las pruebas se compilan con `-D NUVEX_PRUEBAS` y siempre quedan aisladas.
/// - Las compilaciones de depuración quedan aisladas salvo `NUVEX_ENTORNO=real`.
/// - La compilación publicada solo usa los datos reales como la app
///   `local.gertcode.nuvex`; con otro identificador no arranca.
enum EntornoNuvex {
    enum Modo: Equatable, Sendable {
        case produccion
        case aislado(raiz: String)
    }

    /// Identificador con el que se publica la app (ver `build.sh`).
    static let identificadorPublicado = "local.gertcode.nuvex"

    static let modo: Modo = resolver()

    static var aislado: Bool {
        if case .aislado = modo { return true }
        return false
    }

    /// Carpeta personal efectiva. En producción es la que macOS registra para
    /// la cuenta: un lanzador puede heredar HOME de otra app y los perfiles
    /// deben resolverse siempre desde el hogar real.
    static let hogar: String = {
        switch modo {
        case .produccion: return hogarRegistrado()
        case .aislado(let raiz): return raiz + "/hogar"
        }
    }()

    /// Preferencias de la app. En el entorno aislado se guardan en un archivo
    /// dentro de la carpeta temporal, nunca en `~/Library/Preferences`.
    /// `UserDefaults` es seguro entre hilos según Apple; el valor no cambia.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        switch modo {
        case .produccion:
            return .standard
        case .aislado(let raiz):
            guard let propias = UserDefaults(suiteName: raiz + "/preferencias") else {
                fatalError("Nuvex aislado: no se pudieron crear las preferencias en \(raiz)")
            }
            return propias
        }
    }()

    /// Preferencias propias de una prueba, en un archivo de la carpeta temporal.
    /// El mismo nombre devuelve el mismo archivo, para comprobar reaperturas.
    static func preferenciasDePrueba(_ nombre: String) -> UserDefaults {
        guard case .aislado(let raiz) = modo else {
            fatalError("Nuvex: las preferencias de prueba solo existen en el entorno aislado")
        }
        let seguro = nombre.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
        guard let propias = UserDefaults(suiteName: raiz + "/preferencias-" + String(seguro)) else {
            fatalError("Nuvex aislado: no se pudieron crear las preferencias «\(nombre)»")
        }
        return propias
    }

    /// Detiene el proceso si un entorno aislado intenta una operación que solo
    /// tiene sentido en la Mac real: diálogos de macOS, el ayudante o cambios
    /// del sistema. Un error capturable podría pasar inadvertido con `try?`.
    static func exigirMacReal(_ operacion: @autoclosure () -> String) {
        guard aislado else { return }
        fatalError("Nuvex aislado: se intentó \(operacion()) desde pruebas o depuración")
    }

    /// Procesos que actúan sobre la Mac real: el ayudante, el motor VPN y las
    /// herramientas de privilegios, scripts o Llavero.
    static let procesosDeLaMacReal: Set<String> = [
        "nuvexctl.sh", "nuvexconfig.py", "openfortivpn",
        "sudo", "osascript", "security", "launchctl", "dscl",
    ]

    /// Intérpretes que pueden lanzar otro programa a partir de sus argumentos.
    static let interpretes: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "env", "xargs", "python3", "perl"]

    /// Comprueba cada proceso antes de lanzarlo. Un intérprete tampoco puede
    /// recibir en sus argumentos uno de los programas de la Mac real.
    static func autorizarProceso(_ ruta: String, argumentos: [String] = []) {
        guard aislado else { return }
        let nombre = URL(fileURLWithPath: ruta).lastPathComponent
        if ruta.isEmpty || procesosDeLaMacReal.contains(nombre) {
            exigirMacReal("ejecutar «\(nombre.isEmpty ? "el ayudante" : nombre)»")
        }
        if interpretes.contains(nombre) {
            // También se revisan los guiones que el intérprete recibe como
            // archivo: `sh accion.sh` no puede esconder una orden prohibida.
            var textos = argumentos
            // Las rutas relativas se resuelven, como hará el hijo, desde la carpeta actual.
            for argumento in argumentos where !argumento.isEmpty && !argumento.hasPrefix("-") {
                guard let atributos = try? FileManager.default.attributesOfItem(atPath: argumento),
                      atributos[.type] as? FileAttributeType == .typeRegular,
                      (atributos[.size] as? Int ?? .max) <= 1_048_576,
                      let contenido = try? String(contentsOfFile: argumento, encoding: .utf8) else { continue }
                textos.append(contenido)
            }
            let palabras = textos.joined(separator: " ")
                .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") })
                .map(String.init)
            if let prohibido = palabras.first(where: procesosDeLaMacReal.contains) {
                exigirMacReal("ejecutar «\(prohibido)» mediante «\(nombre)»")
            }
        }
    }

    /// Variables de un proceso hijo. En producción no cambian: sin entorno
    /// explícito, el hijo hereda el de la app. En el entorno aislado el hijo
    /// recibe siempre el hogar aislado, también cuando no se indicó entorno.
    static func entornoProceso(_ entorno: [String: String]?) -> [String: String]? {
        guard aislado else { return entorno }
        var propio = entorno ?? ProcessInfo.processInfo.environment
        propio["HOME"] = hogar
        propio["XDG_CONFIG_HOME"] = hogar + "/.config"
        propio["CFFIXED_USER_HOME"] = hogar
        return propio
    }

    // MARK: Resolución

    private static func resolver() -> Modo {
        #if NUVEX_PRUEBAS
        return .aislado(raiz: crearRaiz())
        #elseif DEBUG
        // Las muestras y verificaciones siempre se aíslan, aunque el entorno
        // herede NUVEX_ENTORNO=real de quien las lanzó.
        let muestras: Set<String> = ["--captura", "--guia-estilo", "--verificar-interfaz"]
        let esMuestra = CommandLine.arguments.contains(where: muestras.contains)
        if !esMuestra, ProcessInfo.processInfo.environment["NUVEX_ENTORNO"] == "real" { return .produccion }
        return .aislado(raiz: crearRaiz())
        #else
        guard Bundle.main.bundleIdentifier == identificadorPublicado else {
            fatalError("Nuvex solo usa los datos de la Mac como \(identificadorPublicado); este proceso es \(Bundle.main.bundleIdentifier ?? "un ejecutable sin paquete")")
        }
        return .produccion
        #endif
    }

    private static func hogarRegistrado() -> String {
        guard let registro = getpwuid(getuid()),
              let home = String(validatingCString: registro.pointee.pw_dir),
              home.hasPrefix("/") else {
            return NSHomeDirectory()
        }
        return home
    }

    private static func crearRaiz() -> String {
        // Ruta corta: el socket de control debe caber en los 104 bytes de una
        // dirección Unix. mkdtemp crea la carpeta con permisos 0700.
        var plantilla = Array("/private/tmp/nvx-XXXXXX".utf8CString)
        guard let creada = mkdtemp(&plantilla) else {
            fatalError("Nuvex aislado: no se pudo crear la carpeta temporal (errno \(errno))")
        }
        let raiz = String(cString: creada)
        do {
            // Las carpetas que la Mac ya trae, para que el registro y los
            // ajustes funcionen igual que en el hogar real.
            for carpeta in ["/hogar/Library/Logs", "/hogar/Library/Application Support", "/hogar/.config"] {
                try FileManager.default.createDirectory(atPath: raiz + carpeta, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
        } catch {
            fatalError("Nuvex aislado: no se pudo preparar \(raiz): \(error.localizedDescription)")
        }
        if ProcessInfo.processInfo.environment["NUVEX_CONSERVAR_ENTORNO"] == nil {
            atexit {
                if case .aislado(let raiz) = EntornoNuvex.modo {
                    try? FileManager.default.removeItem(atPath: raiz)
                }
            }
        }
        return raiz
    }
}

// MARK: - Llavero

/// Único punto de Nuvex que habla con el Llavero de macOS. En el entorno
/// aislado responde un almacén en memoria con los mismos códigos de estado,
/// así las pruebas y las capturas nunca leen ni crean entradas reales. La app
/// no lo usa directamente: pasa por `LlaveroSistema`, que lleva los secretos de
/// Nuvex al almacén cifrado.
enum LlaveroBase {
    static func copiar(_ consulta: [String: Any], _ resultado: inout CFTypeRef?) -> OSStatus {
        PuertaInteraccionLlavero.compartida.ejecutar(silenciosa: silenciosa(consulta)) {
            guard EntornoNuvex.aislado else { return SecItemCopyMatching(consulta as CFDictionary, &resultado) }
            return MemoriaLlavero.compartida.copiar(consulta, &resultado)
        }
    }

    static func agregar(_ elemento: [String: Any]) -> OSStatus {
        PuertaInteraccionLlavero.compartida.ejecutar(silenciosa: silenciosa(elemento)) {
            guard EntornoNuvex.aislado else { return SecItemAdd(elemento as CFDictionary, nil) }
            return MemoriaLlavero.compartida.agregar(elemento)
        }
    }

    static func actualizar(_ consulta: [String: Any], _ cambios: [String: Any]) -> OSStatus {
        PuertaInteraccionLlavero.compartida.ejecutar(silenciosa: silenciosa(consulta)) {
            guard EntornoNuvex.aislado else { return SecItemUpdate(consulta as CFDictionary, cambios as CFDictionary) }
            return MemoriaLlavero.compartida.actualizar(consulta, cambios)
        }
    }

    static func borrar(_ consulta: [String: Any]) -> OSStatus {
        PuertaInteraccionLlavero.compartida.ejecutar(silenciosa: silenciosa(consulta)) {
            guard EntornoNuvex.aislado else { return SecItemDelete(consulta as CFDictionary) }
            return MemoriaLlavero.compartida.borrar(consulta)
        }
    }

    /// Una operación es silenciosa si su contexto no permite interacción.
    static func silenciosa(_ consulta: [String: Any]) -> Bool {
        (consulta[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true
    }

    /// Comprueba si hay una contraseña sin leerla ni pedir autorización, con el
    /// código de salida de `security find-generic-password`: 0 si existe, 44 si
    /// no existe, otro código si no se pudo comprobar.
    static func estadoSinLeer(servicio: String, cuenta: String, entorno: [String: String]) -> Int32 {
        if EntornoNuvex.aislado {
            var nada: CFTypeRef?
            let consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                           kSecAttrService as String: servicio,
                                           kSecAttrAccount as String: cuenta]
            switch MemoriaLlavero.compartida.copiar(consulta, &nada) {
            case errSecSuccess: return 0
            case errSecItemNotFound: return 44
            case let otro: return otro
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", servicio, "-a", cuenta]
        process.environment = entorno
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return -1
        }
        return process.terminationStatus
    }
}

/// En el Llavero clásico de macOS, `LAContext.interactionNotAllowed` no evita
/// el diálogo de acceso a un elemento: comprobado en la Mac el 1 de diciembre
/// de 2026, también con `kSecUseAuthenticationUIFail`. Solo lo evita el ajuste
/// de todo el proceso `SecKeychainSetUserInteractionAllowed(false)`, que
/// responde al momento `errSecAuthFailed`. La puerta lo desactiva solo
/// mientras dura una operación silenciosa y nunca a la vez que una que puede
/// preguntar a la persona: si hay una en curso, la silenciosa responde al
/// momento que hace falta permiso; la interactiva espera a que terminen las
/// silenciosas en curso, que no tardan, y mientras espera no entran otras.
final class PuertaInteraccionLlavero: @unchecked Sendable {
    static let compartida = PuertaInteraccionLlavero { permitida in
        guard !EntornoNuvex.aislado else { return true }
        return SecKeychainSetUserInteractionAllowed(permitida) == errSecSuccess
    }

    private let condicion = NSCondition()
    private var silenciosas = 0
    private var interactivas = 0
    private var esperando = 0
    /// La interacción sigue desactivada: restaurarla falló y se reintenta
    /// antes de cualquier operación que pueda preguntar a la persona.
    private var silenciado = false
    private let fijar: @Sendable (Bool) -> Bool
    #if NUVEX_PRUEBAS
    private(set) var interactivasEjecutadas = 0
    #endif

    /// Programa un reintento de restaurar la interacción. Por defecto, en
    /// segundo plano al cabo de medio segundo; las pruebas lo controlan.
    private let programar: @Sendable (@escaping @Sendable () -> Void) -> Void
    private var avisarSinRestaurar: (@Sendable () -> Void)?
    /// Hay una cadena de reintentos en marcha: no se inicia otra.
    private var reintentando = false
    static let reintentosRestauracion = 20

    init(fijar: @escaping @Sendable (Bool) -> Bool,
         programar: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { tarea in
             DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: tarea)
         }) {
        self.fijar = fijar
        self.programar = programar
    }

    /// Qué hacer si la interacción no se pudo restaurar tras todos los
    /// reintentos (la app lo anota en el registro).
    func alNoRestaurar(_ aviso: @escaping @Sendable () -> Void) {
        condicion.lock(); avisarSinRestaurar = aviso; condicion.unlock()
    }

    /// La interacción sigue desactivada sin operaciones silenciosas en curso.
    var interaccionSinRestaurar: Bool {
        condicion.lock(); defer { condicion.unlock() }; return silenciado && silenciosas == 0
    }

    /// Reintenta restaurar la interacción aunque no llegue otra operación.
    /// Se llama con la condición tomada.
    private func reintentarRestauracion(intento: Int) {
        programar { [self] in
            condicion.lock()
            defer { condicion.unlock() }
            guard silenciado, silenciosas == 0 else { reintentando = false; return }
            if fijar(true) {
                silenciado = false
                reintentando = false
                condicion.broadcast()
            } else if intento < Self.reintentosRestauracion {
                reintentarRestauracion(intento: intento + 1)
            } else {
                reintentando = false
                avisarSinRestaurar?()
            }
        }
    }

    /// Hay una operación en curso o en espera que puede preguntar a la persona.
    var hayInteractiva: Bool { condicion.lock(); defer { condicion.unlock() }; return interactivas + esperando > 0 }

    func ejecutar(silenciosa: Bool, _ operacion: () -> OSStatus) -> OSStatus {
        condicion.lock()
        if silenciosa {
            guard interactivas + esperando == 0 else { condicion.unlock(); return errSecInteractionNotAllowed }
            // Sin poder desactivar la interacción, la operación no corre:
            // podría mostrar un diálogo.
            if silenciosas == 0, !silenciado {
                guard fijar(false) else { condicion.unlock(); return errSecInteractionNotAllowed }
                silenciado = true
            }
            silenciosas += 1
        } else {
            esperando += 1
            while silenciosas > 0 { condicion.wait() }
            esperando -= 1
            if silenciado {
                // Sin la interacción restaurada, la operación fallaría sin
                // mostrar el diálogo: no se ejecuta.
                guard fijar(true) else {
                    condicion.broadcast()
                    condicion.unlock()
                    return errSecInteractionNotAllowed
                }
                silenciado = false
            }
            interactivas += 1
            #if NUVEX_PRUEBAS
            interactivasEjecutadas += 1
            #endif
        }
        condicion.unlock()
        let estado = operacion()
        condicion.lock()
        if silenciosa {
            silenciosas -= 1
            if silenciosas == 0, silenciado {
                if fijar(true) {
                    silenciado = false
                } else if !reintentando {
                    reintentando = true
                    reintentarRestauracion(intento: 1)
                }
            }
        } else {
            interactivas -= 1
        }
        condicion.broadcast()
        condicion.unlock()
        return estado
    }
}

/// Contraseñas genéricas en memoria para el entorno aislado. Solo interpreta
/// lo que usa Nuvex: servicio, cuenta, datos y etiqueta.
final class MemoriaLlavero: @unchecked Sendable {
    static let compartida = MemoriaLlavero()

    private struct Clave: Hashable { let servicio: String; let cuenta: String }
    private struct Elemento { var datos: Data; var etiqueta: String? }

    private let cerrojo = NSLock()
    private var elementos: [Clave: Elemento] = [:]
    #if NUVEX_PRUEBAS
    /// Servicios cuya lectura sin interacción responde como si macOS pidiera
    /// permiso (`errSecInteractionNotAllowed`). Una lectura que sí permite
    /// interacción cuenta como un diálogo mostrado.
    private var conPermiso: Set<String> = []
    private var dialogosMostrados = 0
    /// Si existe, cada diálogo queda abierto hasta que se señale, como si la
    /// persona aún no hubiera respondido; `abierto` avisa de que apareció.
    private var respuesta: (abierto: DispatchSemaphore, respondido: DispatchSemaphore)?
    var dialogos: Int { cerrojo.lock(); defer { cerrojo.unlock() }; return dialogosMostrados }
    func retenerDialogos(_ semaforos: (abierto: DispatchSemaphore, respondido: DispatchSemaphore)?) {
        cerrojo.lock(); respuesta = semaforos; cerrojo.unlock()
    }
    func exigirPermiso(_ servicio: String, _ exigir: Bool) {
        cerrojo.lock(); defer { cerrojo.unlock() }
        if exigir { conPermiso.insert(servicio) } else { conPermiso.remove(servicio) }
    }
    #endif

    func copiar(_ consulta: [String: Any], _ resultado: inout CFTypeRef?) -> OSStatus {
        #if NUVEX_PRUEBAS
        // El diálogo se espera fuera del cerrojo, como en macOS.
        cerrojo.lock()
        let retenido = respuesta.flatMap { semaforos -> (abierto: DispatchSemaphore, respondido: DispatchSemaphore)? in
            guard let filtro = filtro(consulta), let clave = coincidencias(filtro).first,
                  conPermiso.contains(clave.servicio), consulta[kSecReturnData as String] as? Bool == true,
                  (consulta[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed != true
            else { return nil }
            return semaforos
        }
        cerrojo.unlock()
        if let retenido { retenido.abierto.signal(); retenido.respondido.wait() }
        #endif
        cerrojo.lock(); defer { cerrojo.unlock() }
        guard let filtro = filtro(consulta) else { return errSecParam }
        guard let clave = coincidencias(filtro).first, let elemento = elementos[clave] else {
            return errSecItemNotFound
        }
        #if NUVEX_PRUEBAS
        if conPermiso.contains(clave.servicio), consulta[kSecReturnData as String] as? Bool == true {
            if (consulta[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true {
                return errSecInteractionNotAllowed
            }
            dialogosMostrados += 1
        }
        #endif
        if consulta[kSecReturnAttributes as String] as? Bool == true {
            var atributos: [String: Any] = [kSecAttrService as String: clave.servicio, kSecAttrAccount as String: clave.cuenta]
            if let etiqueta = elemento.etiqueta { atributos[kSecAttrLabel as String] = etiqueta }
            if consulta[kSecReturnData as String] as? Bool == true { atributos[kSecValueData as String] = elemento.datos }
            resultado = atributos as CFDictionary
        } else if consulta[kSecReturnData as String] as? Bool == true { resultado = elemento.datos as CFData }
        return errSecSuccess
    }

    func agregar(_ elemento: [String: Any]) -> OSStatus {
        cerrojo.lock(); defer { cerrojo.unlock() }
        guard let filtro = filtro(elemento), let cuenta = filtro.cuenta,
              let datos = elemento[kSecValueData as String] as? Data else { return errSecParam }
        let clave = Clave(servicio: filtro.servicio, cuenta: cuenta)
        guard elementos[clave] == nil else { return errSecDuplicateItem }
        elementos[clave] = Elemento(datos: datos, etiqueta: elemento[kSecAttrLabel as String] as? String)
        return errSecSuccess
    }

    func actualizar(_ consulta: [String: Any], _ cambios: [String: Any]) -> OSStatus {
        cerrojo.lock(); defer { cerrojo.unlock() }
        guard let filtro = filtro(consulta) else { return errSecParam }
        let claves = coincidencias(filtro)
        guard !claves.isEmpty else { return errSecItemNotFound }
        for clave in claves {
            if let datos = cambios[kSecValueData as String] as? Data { elementos[clave]?.datos = datos }
            if let etiqueta = cambios[kSecAttrLabel as String] as? String { elementos[clave]?.etiqueta = etiqueta }
        }
        return errSecSuccess
    }

    func borrar(_ consulta: [String: Any]) -> OSStatus {
        cerrojo.lock(); defer { cerrojo.unlock() }
        guard let filtro = filtro(consulta) else { return errSecParam }
        let claves = coincidencias(filtro)
        guard !claves.isEmpty else { return errSecItemNotFound }
        for clave in claves { elementos[clave] = nil }
        return errSecSuccess
    }

    /// Etiqueta visible guardada, para comprobarla en pruebas.
    func etiqueta(servicio: String, cuenta: String) -> String? {
        cerrojo.lock(); defer { cerrojo.unlock() }
        return elementos[Clave(servicio: servicio, cuenta: cuenta)]?.etiqueta
    }

    private func filtro(_ consulta: [String: Any]) -> (servicio: String, cuenta: String?)? {
        guard (consulta[kSecClass as String] as? String) == (kSecClassGenericPassword as String),
              let servicio = consulta[kSecAttrService as String] as? String else { return nil }
        return (servicio, consulta[kSecAttrAccount as String] as? String)
    }

    private func coincidencias(_ filtro: (servicio: String, cuenta: String?)) -> [Clave] {
        elementos.keys
            .filter { $0.servicio == filtro.servicio && (filtro.cuenta == nil || $0.cuenta == filtro.cuenta) }
            .sorted { $0.cuenta < $1.cuenta }
    }
}
