import CryptoKit
import Darwin
import Foundation

// nuvex-config: configuración sin contraseñas de Nuvex y puente con el
// ayudante de red. Lo usa nuvexctl.sh y viaja dentro de la app: Nuvex no
// necesita Python ni las herramientas de desarrollo de Apple.

struct ErrorConfig: Error { let mensaje: String; init(_ mensaje: String) { self.mensaje = mensaje } }

// MARK: - Perfil

struct Perfil: Codable {
    var id: String, name: String, server: String, username: String, trust: String, realm: String
    var manageRoutes: Bool, manageDNS: Bool, enabled: Bool

    static let campos: Set<String> = ["name", "server", "username", "trust", "realm",
                                      "manageRoutes", "manageDNS", "enabled"]
    static let camposBooleanos: Set<String> = ["enabled", "manageRoutes", "manageDNS"]

    /// Lee un perfil exigiendo exactamente los campos conocidos.
    init(_ valor: Any) throws {
        guard let objeto = valor as? [String: Any], Set(objeto.keys) == Self.campos.union(["id"]),
              let id = objeto["id"] as? String, Self.idValido(id) else {
            throw ErrorConfig("estructura de perfil inválida")
        }
        func texto(_ campo: String) throws -> String {
            guard let texto = objeto[campo] as? String else { throw ErrorConfig(campo + " debe ser texto") }
            return texto
        }
        func booleano(_ campo: String) throws -> Bool {
            guard let booleano = JSON.booleano(objeto[campo]) else {
                throw ErrorConfig("enabled, manageRoutes y manageDNS deben ser booleanos")
            }
            return booleano
        }
        self.id = id
        name = try texto("name"); server = try texto("server"); username = try texto("username")
        trust = Intermedio.migrar(try texto("trust")); realm = try texto("realm")
        manageRoutes = try booleano("manageRoutes"); manageDNS = try booleano("manageDNS")
        enabled = try booleano("enabled")
    }

    static func idValido(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        guard (1...48).contains(bytes.count), (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(bytes[0]) else { return false }
        return bytes.allSatisfy {
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || $0 == UInt8(ascii: "-")
        }
    }

    func validar(usuarioSinEspacios: Bool = false) throws {
        for (campo, valor) in [("name", name), ("server", server), ("username", username), ("trust", trust), ("realm", realm)]
        where valor.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
            throw ErrorConfig(campo + " contiene caracteres de control")
        }
        guard !name.unicodeScalars.allSatisfy(\.properties.isWhitespace), name.unicodeScalars.count <= 60 else {
            throw ErrorConfig("nombre inválido")
        }
        guard username.unicodeScalars.count <= 128, server.unicodeScalars.count <= 255, realm.unicodeScalars.count <= 128 else {
            throw ErrorConfig("usuario, servidor o realm demasiado largo")
        }
        if usuarioSinEspacios, [username.unicodeScalars.first, username.unicodeScalars.last]
            .contains(where: { $0?.properties.isWhitespace == true }) {
            throw ErrorConfig("el usuario no puede empezar ni terminar con espacios")
        }
        if !server.isEmpty {
            let forma = /(?:https:\/\/)?(?:[A-Za-z0-9][A-Za-z0-9.\-]*|\[[0-9a-fA-F:]+\])(?::([0-9]{1,5}))?\/?/
            guard let encontrado = server.wholeMatch(of: forma),
                  encontrado.1.map({ (1...65535).contains(Int($0) ?? 0) }) ?? true else {
                throw ErrorConfig("servidor inválido; usa host:puerto o https://host:puerto/")
            }
        }
        guard trust == "system" || trust.wholeMatch(of: /sha256:[0-9a-fA-F]{64}/) != nil || Intermedio.der(trust) != nil else {
            throw ErrorConfig("confianza inválida; usa system, sha256:<huella hexadecimal> o intermediate:<certificado>")
        }
    }

    func valor(_ campo: String) throws -> String {
        switch campo {
        case "name": return name
        case "server": return server
        case "username": return username
        case "trust": return trust
        case "realm": return realm
        case "manageRoutes": return String(manageRoutes)
        case "manageDNS": return String(manageDNS)
        case "enabled": return String(enabled)
        default: throw ErrorConfig("campo inválido")
        }
    }

    mutating func cambiar(_ campo: String, a valor: String) throws {
        guard Self.campos.contains(campo) else { throw ErrorConfig("campo inválido") }
        if Self.camposBooleanos.contains(campo), valor != "true", valor != "false" {
            throw ErrorConfig(campo + " debe ser true o false")
        }
        switch campo {
        case "name": name = valor
        case "server": server = valor
        case "username": username = valor
        case "trust": trust = Intermedio.migrar(valor)
        case "realm": realm = valor
        case "manageRoutes": manageRoutes = valor == "true"
        case "manageDNS": manageDNS = valor == "true"
        default: enabled = valor == "true"
        }
    }
}

// MARK: - Certificado intermedio

/// «intermediate:<DER en base64>»: autoridades del sistema más un intermedio
/// que el servidor no envía y que Nuvex verificó al guardarlo. El ayudante los
/// une en cada conexión; el motor sigue exigiendo una cadena hasta una raíz del
/// sistema.
enum Intermedio {
    static let prefijo = "intermediate:"
    static let maximo = 8192

    /// Una conexión con el antiguo «Certificado incluido (Prepa)» pasa a usar
    /// el intermedio que aportaba, junto con las autoridades del sistema.
    static func migrar(_ trust: String) -> String { trust == "bundle" ? prefijo + prepa : trust }

    /// El certificado de «intermediate:…», o nil si no es un intermedio válido.
    ///
    /// Solo comprueba la forma: un único certificado X.509 en DER cuyo emisor
    /// no es él mismo. Un autofirmado sería una autoridad nueva, no un
    /// intermedio. La firma la verifican el sondeo al guardarlo y el motor al
    /// conectar.
    static func der(_ trust: String) -> Data? {
        guard trust.hasPrefix(prefijo) else { return nil }
        let texto = String(trust.dropFirst(prefijo.count))
        guard let datos = Data(base64Encoded: texto), (256...maximo).contains(datos.count),
              datos.base64EncodedString() == texto else { return nil }
        let bytes = [UInt8](datos)
        guard let certificado = tlv(bytes, 0), certificado.etiqueta == 0x30, certificado.fin == bytes.count,
              let tbs = tlv(bytes, certificado.inicio), tbs.etiqueta == 0x30 else { return nil }
        var campos: [(etiqueta: UInt8, bytes: ArraySlice<UInt8>)] = []
        var posicion = tbs.inicio
        while posicion < tbs.fin, campos.count < 6 {
            guard let campo = tlv(bytes, posicion) else { return nil }
            campos.append((campo.etiqueta, bytes[posicion..<campo.fin]))
            posicion = campo.fin
        }
        if campos.first?.etiqueta == 0xA0 { campos.removeFirst() }
        guard campos.count >= 5, campos[..<5].map(\.etiqueta) == [0x02, 0x30, 0x30, 0x30, 0x30],
              Array(campos[2].bytes) != Array(campos[4].bytes) else { return nil }
        return datos
    }

    /// Etiqueta, inicio del contenido y final de un elemento DER.
    private static func tlv(_ bytes: [UInt8], _ posicion: Int) -> (etiqueta: UInt8, inicio: Int, fin: Int)? {
        guard posicion + 2 <= bytes.count else { return nil }
        var longitud = Int(bytes[posicion + 1]), inicio = posicion + 2
        if longitud & 0x80 != 0 {
            let cuenta = longitud & 0x7F
            guard (1...2).contains(cuenta), inicio + cuenta <= bytes.count else { return nil }
            longitud = bytes[inicio..<inicio + cuenta].reduce(0) { $0 << 8 | Int($1) }
            inicio += cuenta
        }
        guard inicio + longitud <= bytes.count else { return nil }
        return (bytes[posicion], inicio, inicio + longitud)
    }

    /// RapidSSL TLS RSA CA G1 (DigiCert), certificado público.
    static let prepa =
        "MIIEszCCA5ugAwIBAgIQCyWUIs7ZgSoVoE6ZUooO+jANBgkqhkiG9w0BAQsFADBhMQswCQYDVQQGEwJVUzEVMBMGA1UEChMM" +
        "RGlnaUNlcnQgSW5jMRkwFwYDVQQLExB3d3cuZGlnaWNlcnQuY29tMSAwHgYDVQQDExdEaWdpQ2VydCBHbG9iYWwgUm9vdCBH" +
        "MjAeFw0xNzExMDIxMjI0MzNaFw0yNzExMDIxMjI0MzNaMGAxCzAJBgNVBAYTAlVTMRUwEwYDVQQKEwxEaWdpQ2VydCBJbmMx" +
        "GTAXBgNVBAsTEHd3dy5kaWdpY2VydC5jb20xHzAdBgNVBAMTFlJhcGlkU1NMIFRMUyBSU0EgQ0EgRzEwggEiMA0GCSqGSIb3" +
        "DQEBAQUAA4IBDwAwggEKAoIBAQC/uVklRBI1FuJdUEkFCuDL/I3aJQiaZ6aibRHjap/ap9zy1aYNrphe7YcaNwMoPsZvXDR+" +
        "hNJOo9gbgOYVTPq8gXc84I75YKOHiVA4NrJJQZ6p2sJQyqx60HkEIjzIN+1LQLfXTlpuznToOa1hyTD0yyitFyOYwURM+/CI" +
        "8FNFMpBhw22hpeAQkOOLmsqT5QZJYeik7qlvn8gfD+XdDnk3kkuuu0eG+vuyrSGr5uX5LRhFWlv1zFQDch/EKmd163m6z/yc" +
        "x/qLa9zyvILc7cQpb+k7TLra9WE17YPSn9ANjG+ECo9PDW3N9lwhKQCNvw1gGoguyCQu7HE7BnW8eSSFAgMBAAGjggFmMIIB" +
        "YjAdBgNVHQ4EFgQUDNtsgkkPSmcKuBTuesRIUojrVjgwHwYDVR0jBBgwFoAUTiJUIBiV5uNu5g/6+rkS7QYXjzkwDgYDVR0P" +
        "AQH/BAQDAgGGMB0GA1UdJQQWMBQGCCsGAQUFBwMBBggrBgEFBQcDAjASBgNVHRMBAf8ECDAGAQH/AgEAMDQGCCsGAQUFBwEB" +
        "BCgwJjAkBggrBgEFBQcwAYYYaHR0cDovL29jc3AuZGlnaWNlcnQuY29tMEIGA1UdHwQ7MDkwN6A1oDOGMWh0dHA6Ly9jcmwz" +
        "LmRpZ2ljZXJ0LmNvbS9EaWdpQ2VydEdsb2JhbFJvb3RHMi5jcmwwYwYDVR0gBFwwWjA3BglghkgBhv1sAQEwKjAoBggrBgEF" +
        "BQcCARYcaHR0cHM6Ly93d3cuZGlnaWNlcnQuY29tL0NQUzALBglghkgBhv1sAQIwCAYGZ4EMAQIBMAgGBmeBDAECAjANBgkq" +
        "hkiG9w0BAQsFAAOCAQEAGUSlOb4K3WtmSlbmE50UYBHXM0SKXPqHMzk6XQUpCheF/4qU8aOhajsyRQFDV1ih/uPIg7YHRtFi" +
        "CTq4G+zb43X1T77nJgSOI9pq/TqCwtukZ7u9VLL3JAq3Wdy2moKLvvC8tVmRzkAe0xQCkRKIjbBG80MSyDX/R4uYgj6ZiNT/" +
        "Zg6GI6RofgqgpDdssLc0XIRQEotxIZcKzP3pGJ9FCbMHmMLLyuBd+uCWvVcF2ogYAawufChS/PT61D9rqzPRS5I2uqa3tmIT" +
        "44JhJgWhBnFMb7AGQkvNq9KNS9dd3GWc17H/dXa1enoxzWjE0hBdFjxPhUb0W3wi8o34/m8Fxw=="
}

// MARK: - JSON

enum JSON {
    static func leer(_ datos: Data) throws -> Any {
        do { return try JSONSerialization.jsonObject(with: datos, options: .fragmentsAllowed) }
        catch { throw ErrorConfig("el JSON no es válido") }
    }

    static func leer(_ texto: String) throws -> Any { try leer(Data(texto.utf8)) }

    /// Un booleano de JSON: 0 y 1 no lo son.
    static func booleano(_ valor: Any?) -> Bool? {
        guard let numero = valor as? NSNumber, CFGetTypeID(numero) == CFBooleanGetTypeID() else { return nil }
        return numero.boolValue
    }

    static func entero(_ valor: Any?) -> Int? {
        guard booleano(valor) == nil, let numero = valor as? NSNumber else { return nil }
        return numero.doubleValue == Double(numero.intValue) ? numero.intValue : nil
    }

    static func escribir(_ valor: some Encodable, legible: Bool = false) throws -> Data {
        let codificador = JSONEncoder()
        codificador.outputFormatting = legible ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return try codificador.encode(valor)
    }

    /// Texto JSON solo con ASCII, igual que `json.dumps` de Python: de él sale
    /// la huella que el ayudante ya instalado lleva escrita.
    static func ascii(_ texto: String) -> String {
        var salida = "\""
        for unidad in texto.utf16 {
            switch unidad {
            case 0x22: salida += "\\\""
            case 0x5C: salida += "\\\\"
            case 0x20...0x7F: salida.unicodeScalars.append(Unicode.Scalar(UInt8(unidad)))
            default:
                let hexadecimal = String(unidad, radix: 16)
                salida += "\\u" + String(repeating: "0", count: 4 - hexadecimal.count) + hexadecimal
            }
        }
        return salida + "\""
    }
}

// MARK: - Archivo de conexiones

struct Configuracion: Encodable {
    var version = 2
    var profiles: [Perfil] = []

    static let carpeta: String = {
        let entorno = ProcessInfo.processInfo.environment
        let base = entorno["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? (entorno["HOME"] ?? NSHomeDirectory()) + "/.config"
        return base + "/nuvex"
    }()
    static var archivo: String { carpeta + "/profiles.json" }

    static func cargar() throws -> Configuracion {
        // Solo un archivo ausente es una instalación nueva: cualquier otro
        // fallo al leerlo se informa, para no guardar encima.
        var info = stat()
        if stat(archivo, &info) != 0 {
            guard errno == ENOENT else { throw ErrorConfig("no se pudo leer la configuración: \(String(cString: strerror(errno)))") }
            return Configuracion()
        }
        let datos: Data
        do { datos = try Data(contentsOf: URL(fileURLWithPath: archivo)) }
        catch { throw ErrorConfig("no se pudo leer la configuración") }
        guard let raiz = try JSON.leer(datos) as? [String: Any], Set(raiz.keys) == ["version", "profiles"],
              let version = JSON.entero(raiz["version"]), version == 1 || version == 2 else {
            throw ErrorConfig("versión de configuración no compatible")
        }
        var perfiles = raiz["profiles"] as Any
        if version == 1 {
            guard let anteriores = perfiles as? [[String: Any]] else { throw ErrorConfig("configuración anterior inválida") }
            perfiles = anteriores.map { anterior in
                var perfil = anterior.filter { $0.key != "otp" }
                perfil["realm"] = ""; perfil["manageRoutes"] = true; perfil["manageDNS"] = true
                return perfil
            }
        }
        var configuracion = Configuracion()
        configuracion.profiles = try leerPerfiles(perfiles)
        try configuracion.validar()
        return configuracion
    }

    static func leerPerfiles(_ valor: Any) throws -> [Perfil] {
        guard let lista = valor as? [Any], lista.count <= 64 else { throw ErrorConfig("configura entre 0 y 64 conexiones") }
        return try lista.map(Perfil.init)
    }

    func validar(usuariosSinEspacios: Bool = false) throws {
        guard profiles.count <= 64 else { throw ErrorConfig("configura entre 0 y 64 conexiones") }
        for perfil in profiles { try perfil.validar(usuarioSinEspacios: usuariosSinEspacios) }
        guard Set(profiles.map(\.id)).count == profiles.count else {
            throw ErrorConfig("los identificadores de conexión deben ser únicos")
        }
    }

    /// Escribe en un archivo temporal y lo renombra: una interrupción nunca
    /// deja las conexiones a medias.
    func guardar() throws {
        try validar(usuariosSinEspacios: true)
        let datos = try JSON.escribir(self, legible: true) + Data("\n".utf8)
        func fallo() -> ErrorConfig { ErrorConfig("no se pudo guardar la configuración: \(String(cString: strerror(errno)))") }
        do {
            try FileManager.default.createDirectory(atPath: Self.carpeta, withIntermediateDirectories: true)
        } catch { throw ErrorConfig("no se pudo crear la carpeta de configuración") }
        guard chmod(Self.carpeta, 0o700) == 0 else { throw fallo() }
        var plantilla = Array((Self.carpeta + "/.profiles-XXXXXX").utf8CString)
        let descriptor = mkstemp(&plantilla)
        guard descriptor >= 0 else { throw fallo() }
        let temporal = String(decoding: plantilla.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self)
        // Permisos exactos: los de mkstemp dependen de la máscara heredada.
        let escrito = fchmod(descriptor, 0o600) == 0
            && Descriptor.escribir([UInt8](datos), en: descriptor) && fsync(descriptor) == 0
        let motivo = errno
        close(descriptor)
        guard escrito, rename(temporal, Self.archivo) == 0 else {
            if !escrito { errno = motivo }
            let error = fallo()
            unlink(temporal)
            throw error
        }
    }

    /// Huella de las conexiones. Debe coincidir byte a byte con la de las
    /// versiones anteriores o macOS pediría reinstalar el ayudante.
    var huella: String {
        let perfiles = profiles.map { p in
            "{\"enabled\":\(p.enabled),\"id\":\(JSON.ascii(p.id)),\"manageDNS\":\(p.manageDNS)," +
            "\"manageRoutes\":\(p.manageRoutes),\"name\":\(JSON.ascii(p.name)),\"realm\":\(JSON.ascii(p.realm))," +
            "\"server\":\(JSON.ascii(p.server)),\"trust\":\(JSON.ascii(p.trust)),\"username\":\(JSON.ascii(p.username))}"
        }
        let canonico = "{\"profiles\":[\(perfiles.joined(separator: ","))],\"version\":2}"
        return SHA256.hash(data: Data(canonico.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct EstadoPerfil: Encodable {
    let id: String, name: String
    let connected: Bool, enabled: Bool, configured: Bool, helperReady: Bool
    let pid: Int
    var ip = "", iface = "", networks: [String] = []
}

// MARK: - Entrada y salida

enum Descriptor {
    static func escribir(_ bytes: [UInt8], en descriptor: Int32) -> Bool {
        var resto = bytes[...]
        while !resto.isEmpty {
            let escritos = resto.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if escritos < 0 { if errno == EINTR { continue }; return false }
            resto = resto.dropFirst(escritos)
        }
        return true
    }

    /// Una línea sin su salto, leída byte a byte: no consume la siguiente.
    static func leerLinea(_ descriptor: Int32) -> [UInt8] {
        var linea: [UInt8] = [], byte: UInt8 = 0
        while true {
            let leidos = read(descriptor, &byte, 1)
            if leidos < 0, errno == EINTR { continue }
            guard leidos == 1, byte != 0x0A else { break }
            linea.append(byte)
        }
        if linea.last == 0x0D { linea.removeLast() }
        return linea
    }
}

func imprimir(_ texto: String) { _ = Descriptor.escribir(Array((texto + "\n").utf8), en: STDOUT_FILENO) }
func imprimirError(_ texto: String) { _ = Descriptor.escribir(Array((texto + "\n").utf8), en: STDERR_FILENO) }

// MARK: - Puente con el ayudante

/// Entrega la contraseña y, si el servidor lo pide, el código por la entrada
/// estándar del ayudante. Nunca van en argumentos ni se escriben en disco.
enum Puente {
    static let marcador = "NUVEX_OTP_REQUIRED"
    enum Modo: String { case app, terminal }

    static func conectar(_ orden: [String], modo: Modo) -> Int32 {
        var contrasena = Descriptor.leerLinea(STDIN_FILENO)
        defer { borrar(&contrasena) }
        guard !contrasena.isEmpty else { imprimirError("Falta la contraseña de la VPN."); return 3 }

        var entrada: [Int32] = [-1, -1], errores: [Int32] = [-1, -1]
        guard pipe(&entrada) == 0, pipe(&errores) == 0 else {
            imprimirError("No se pudo iniciar el ayudante VPN: \(String(cString: strerror(errno)))"); return 5
        }
        // Si el ayudante termina antes de leer, escribir falla sin señal.
        _ = fcntl(entrada[1], F_SETNOSIGPIPE, 1)
        var acciones: posix_spawn_file_actions_t?, atributos: posix_spawnattr_t?
        posix_spawn_file_actions_init(&acciones); posix_spawnattr_init(&atributos)
        defer { posix_spawn_file_actions_destroy(&acciones); posix_spawnattr_destroy(&atributos) }
        posix_spawn_file_actions_adddup2(&acciones, entrada[0], STDIN_FILENO)
        posix_spawn_file_actions_addopen(&acciones, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_adddup2(&acciones, errores[1], STDERR_FILENO)
        // El ayudante solo hereda esos tres descriptores.
        posix_spawnattr_setflags(&atributos, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        var argumentos: [UnsafeMutablePointer<CChar>?] = orden.map { strdup($0) } + [nil]
        defer { argumentos.forEach { free($0) } }
        var pid: pid_t = 0
        let fallo = posix_spawn(&pid, orden[0], &acciones, &atributos, &argumentos, environ)
        close(entrada[0]); close(errores[1])
        guard fallo == 0 else {
            close(entrada[1]); close(errores[0])
            imprimirError("No se pudo iniciar el ayudante VPN: \(String(cString: strerror(fallo)))"); return 5
        }

        var destino: Int32? = entrada[1]
        func cerrarEntrada() { if let abierto = destino { close(abierto); destino = nil } }
        func entregar(_ codigo: inout [UInt8]) {
            if let abierto = destino, !codigo.isEmpty { _ = Descriptor.escribir(codigo + [0x0A], en: abierto) }
            borrar(&codigo)
            cerrarEntrada()
        }
        // Puede rechazar el inicio antes de leer la contraseña.
        if !Descriptor.escribir(contrasena + [0x0A], en: entrada[1]) { cerrarEntrada() }

        var pendiente: [UInt8] = [], codigo: [UInt8] = []
        var pedido = false, esperandoCodigo = false
        func procesar(_ linea: [UInt8]) {
            guard !pedido, destino != nil, String(decoding: linea, as: UTF8.self).contains(marcador) else {
                _ = Descriptor.escribir(linea, en: STDERR_FILENO)
                return
            }
            pedido = true
            switch modo {
            case .app:
                imprimirError(marcador)
                esperandoCodigo = true
            case .terminal:
                var respuesta = [CChar](repeating: 0, count: 256)
                let leida = readpassphrase("Código solicitado por la VPN: ", &respuesta, respuesta.count, 0) != nil
                codigo = leida ? respuesta.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)) : []
                memset_s(&respuesta, respuesta.count, 0, respuesta.count)
                entregar(&codigo)
            }
        }

        // Se vigilan a la vez el ayudante y el código: si la conexión termina
        // mientras se espera, no se queda esperando un código que ya no sirve.
        var abierto = true
        while abierto {
            var vigilados = [pollfd(fd: errores[0], events: Int16(POLLIN), revents: 0),
                             pollfd(fd: esperandoCodigo ? STDIN_FILENO : -1, events: Int16(POLLIN), revents: 0)]
            guard poll(&vigilados, 2, -1) >= 0 else { if errno == EINTR { continue }; break }
            if vigilados[0].revents != 0 {
                var bloque = [UInt8](repeating: 0, count: 4096)
                let leidos = read(errores[0], &bloque, bloque.count)
                if leidos > 0 {
                    pendiente += bloque[..<leidos]
                    while let salto = pendiente.firstIndex(of: 0x0A) {
                        let linea = Array(pendiente[...salto])
                        pendiente.removeFirst(salto + 1)
                        procesar(linea)
                    }
                } else if leidos == 0 || errno != EINTR {
                    abierto = false
                }
            }
            if abierto, esperandoCodigo, vigilados[1].revents != 0 {
                var byte: UInt8 = 0
                let leidos = read(STDIN_FILENO, &byte, 1)
                if leidos == 1, byte != 0x0A { codigo.append(byte) }
                else if leidos >= 0 || errno != EINTR {
                    if codigo.last == 0x0D { codigo.removeLast() }
                    esperandoCodigo = false
                    entregar(&codigo)
                }
            }
        }
        if !pendiente.isEmpty { procesar(pendiente) }
        borrar(&codigo)
        cerrarEntrada()
        close(errores[0])
        var estado: Int32 = 0
        while waitpid(pid, &estado, 0) < 0 { guard errno == EINTR else { return 5 } }
        let senal = estado & 0x7F
        return senal == 0 ? (estado >> 8) & 0xFF : 128 + senal
    }

    private static func borrar(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        _ = bytes.withUnsafeMutableBytes { memset_s($0.baseAddress!, $0.count, 0, $0.count) }
        bytes = []
    }
}

// MARK: - Órdenes

let uso = """
uso: list | ids | status-json true|false | get ID CAMPO | set ID CAMPO VALOR | set-profile ID JSON \
| delete ID | set-all JSON | changed JSON | fingerprint | connect AYUDANTE ID app|terminal [INTENTO]
"""

func conectar(_ args: [String]) throws -> Int32 {
    guard (3...4).contains(args.count), let modo = Puente.Modo(rawValue: args[2]) else { imprimirError(uso); return 2 }
    #if NUVEX_PRUEBAS
    // Solo existe en el ejecutable que compilan las pruebas, no en la app.
    let sudo = ProcessInfo.processInfo.environment["NUVEX_SUDO_PRUEBAS"] ?? "/no/existe/sudo"
    #else
    let sudo = "/usr/bin/sudo"
    #endif
    // El ayudante valida el identificador del intento; aquí solo se reenvía.
    return Puente.conectar([sudo, "-n", args[0], args[1], "start"] + args.dropFirst(3), modo: modo)
}

func ejecutar(_ args: [String]) throws -> Int32 {
    if args.first == "connect" { return try conectar(Array(args.dropFirst())) }
    var configuracion = try Configuracion.cargar()
    func indice(_ id: String) throws -> Int {
        guard let indice = configuracion.profiles.firstIndex(where: { $0.id == id }) else { throw ErrorConfig("conexión desconocida") }
        return indice
    }
    switch (args.first ?? "list", args.count) {
    case ("list", 0...1):
        imprimir(String(decoding: try JSON.escribir(configuracion.profiles), as: UTF8.self))
    case ("ids", 1):
        imprimir(configuracion.profiles.map(\.id).joined(separator: " "))
    case ("status-json", 2) where args[1] == "true" || args[1] == "false":
        var conectados: [String: Int] = [:]
        while let linea = readLine() {
            let partes = linea.split(whereSeparator: \.isWhitespace).map(String.init)
            if partes.count == 2, Perfil.idValido(partes[0]), let pid = Int(partes[1]), pid >= 0 { conectados[partes[0]] = pid }
        }
        let estados = configuracion.profiles.map {
            EstadoPerfil(id: $0.id, name: $0.name, connected: conectados[$0.id] != nil, enabled: $0.enabled,
                         configured: !$0.username.isEmpty && !$0.server.isEmpty,
                         helperReady: args[1] == "true", pid: conectados[$0.id] ?? 0)
        }
        imprimir(String(decoding: try JSON.escribir(estados), as: UTF8.self))
    case ("get", 3):
        imprimir(try configuracion.profiles[indice(args[1])].valor(args[2]))
    case ("set", 4):
        try configuracion.profiles[indice(args[1])].cambiar(args[2], a: args[3])
        try configuracion.guardar()
        imprimir("guardado")
    case ("set-profile", 3):
        let candidato = try Perfil(JSON.leer(args[2]))
        guard candidato.id == args[1] else { throw ErrorConfig("perfil inválido") }
        if let existente = configuracion.profiles.firstIndex(where: { $0.id == candidato.id }) {
            configuracion.profiles[existente] = candidato
        } else {
            configuracion.profiles.append(candidato)
        }
        try configuracion.guardar()
        imprimir("guardado")
    case ("delete", 2):
        configuracion.profiles.remove(at: try indice(args[1]))
        try configuracion.guardar()
        imprimir("eliminada")
    case ("set-all", 2):
        configuracion.profiles = try Configuracion.leerPerfiles(JSON.leer(args[1]))
        try configuracion.guardar()
        imprimir("guardado")
    case ("changed", 2):
        // ¿La lista recibida difiere de la guardada? Decide si hace falta
        // comprobar que no haya túneles antes de escribir.
        let actual = try JSON.leer(JSON.escribir(configuracion.profiles)) as? NSArray
        imprimir(String((try JSON.leer(args[1]) as? NSArray) != actual))
    case ("fingerprint", 1):
        imprimir(configuracion.huella)
    default:
        throw ErrorConfig(uso)
    }
    return 0
}

do {
    exit(try ejecutar(Array(CommandLine.arguments.dropFirst())))
} catch let error as ErrorConfig {
    imprimirError("nuvex-config: " + error.mensaje)
} catch {
    imprimirError("nuvex-config: " + error.localizedDescription)
}
exit(1)
