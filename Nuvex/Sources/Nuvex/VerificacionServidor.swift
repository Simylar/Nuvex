import Foundation
import Network
import SwiftUI

// MARK: - Lectura de la dirección escrita o pegada

/// Lo que se puede sacar de una dirección copiada del navegador: el servidor
/// con su puerto y, si la ruta lo parece, un grupo de acceso. Nunca conserva
/// usuarios, contraseñas, parámetros ni tokens de la dirección, y el esquema
/// solo sirve para reconocerla: Nuvex no contacta por http://.
struct LecturaServidor: Equatable, Sendable {
    let servidor: String
    let grupo: String?

    static func leer(_ texto: String) -> LecturaServidor? {
        let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpio.isEmpty else { return nil }
        let tieneEsquema = limpio.contains("://")
        if tieneEsquema {
            let esquema = limpio.prefix { $0 != ":" }.lowercased()
            guard esquema == "https" || esquema == "http" else { return nil }
        } else if !limpio.contains(where: { "/?#@".contains($0) }) {
            return nil
        }
        guard let partes = URLComponents(string: tieneEsquema ? limpio : "https://" + limpio),
              let host = partes.host, !host.isEmpty,
              host.range(of: #"^[A-Za-z0-9][A-Za-z0-9.-]*$"#, options: .regularExpression) != nil
                || host.hasPrefix("[") || host.contains(":")
        else { return nil }
        let nombre = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let servidor = nombre + (partes.port.map { ":\($0)" } ?? "")
        let segmentos = partes.path.split(separator: "/").map(String.init)
        // /remote/login, /remote/saml/start…: páginas del propio FortiGate.
        let grupo: String? = segmentos.count == 1 && segmentos[0].lowercased() != "remote"
            && segmentos[0].range(of: #"^[A-Za-z0-9._-]{1,64}$"#, options: .regularExpression) != nil
            ? segmentos[0] : nil
        guard servidor != limpio else { return nil }
        return LecturaServidor(servidor: servidor, grupo: grupo)
    }
}

/// Nombre y puerto de un servidor ya validado por `Validacion.servidorValido`.
struct DireccionServidor: Equatable, Sendable {
    let host: String
    let puerto: Int
    /// La persona escribió el puerto: no se prueban otros.
    let puertoEscrito: Bool

    init?(_ servidor: String) {
        var texto = servidor.trimmingCharacters(in: .whitespaces)
        guard Validacion.servidorValido(texto), !Validacion.esIPv6(texto) else { return nil }
        if texto.lowercased().hasPrefix("https://") { texto.removeFirst(8) }
        if texto.hasSuffix("/") { texto.removeLast() }
        let partes = texto.split(separator: ":", maxSplits: 1).map(String.init)
        guard let primero = partes.first, !primero.isEmpty else { return nil }
        host = primero.lowercased()
        if partes.count == 2, let puerto = Int(partes[1]) {
            self.puerto = puerto
            puertoEscrito = true
        } else {
            puerto = 443
            puertoEscrito = false
        }
    }
}

// MARK: - Informe del sondeo

enum EtapaSondeo: String, Sendable, Equatable {
    case buscar, certificado, completar, reconocer

    var texto: String {
        switch self {
        // Un solo mensaje: las etapas solo importan por dentro.
        case .buscar, .certificado, .completar, .reconocer: "Comprobando el servidor…"
        }
    }
}

/// Lo que respondió `nuvex-sondeo`, ya unido en un solo informe.
struct InformeSondeo: Equatable, Sendable {
    struct Certificado: Decodable, Equatable, Sendable {
        var aceptado: Bool
        var via: String
        var verificacion: Int
        var nombre: Bool
        var autofirmado: Bool
        var cadena: Int
        var aia: Bool
        var noAntes: Double
        var noDespues: Double
        var huella: String
        var sujeto: String?
        var emisor: String?
        var emisorOrganizacion: String?
        /// El intermedio que el servidor no envía, ya verificado: en DER y base64.
        var intermedio: String?
    }

    var red: String?
    var tls: String?
    var fortinet: String?
    var senales: [String] = []
    var cert: Certificado?

    private struct Linea: Decodable {
        var etapa: String?
        var fin: Bool?
        var red: String?
        var tls: String?
        var fortinet: String?
        var senales: [String]?
        var cert: Certificado?
    }

    /// Una línea de la salida: avanza la etapa o completa el informe.
    /// Devuelve la etapa si la línea la anuncia.
    @discardableResult
    mutating func incorporar(_ linea: String) -> EtapaSondeo? {
        guard let datos = linea.data(using: .utf8),
              let leida = try? JSONDecoder().decode(Linea.self, from: datos) else { return nil }
        if let etapa = leida.etapa { return EtapaSondeo(rawValue: etapa) }
        if let cert = leida.cert { self.cert = cert }
        if leida.fin == true {
            red = leida.red
            tls = leida.tls
            fortinet = leida.fortinet
            senales = leida.senales ?? []
        }
        return nil
    }

    var completo: Bool { red != nil }
}

// MARK: - Veredicto para la persona

/// Qué decir bajo el campo Servidor. Solo `bloquea` detiene Conectar antes de
/// pedir la autorización de administrador, y solo ante fallos seguros.
/// Lo que la persona necesita para decidir si confía en un certificado que la
/// VPN no puede verificar por sí sola. Nuvex nunca confía por su cuenta.
struct FichaCertificado: Equatable, Sendable {
    enum Tipo: Equatable, Sendable {
        /// Certificado de fábrica, autofirmado o de una autoridad propia.
        case propio
        /// No coincide con la huella elegida para la conexión.
        case distinta(anterior: String)
    }

    var tipo: Tipo
    /// Qué tiene de particular, tras «Nuvex no puede comprobar desde fuera…».
    var explicacion: String
    var emitidoPor: String
    var validoHasta: String
    /// SHA-256 del certificado, en hexadecimal en minúsculas.
    var huella: String

    static let pregunta = "¿Confías en este servidor?"
    static let introduccion = "Usa un certificado propio, algo habitual en VPN de empresa. Confía solo si es la dirección que te dio tu organización."

    /// En bloques de cuatro, como se lee en voz alta o se compara a la vista.
    static func agrupada(_ huella: String, porLinea: Int? = nil) -> String {
        let bloques = stride(from: 0, to: huella.count, by: 4).map { inicio -> String in
            let desde = huella.index(huella.startIndex, offsetBy: inicio)
            let hasta = huella.index(desde, offsetBy: 4, limitedBy: huella.endIndex) ?? huella.endIndex
            return String(huella[desde..<hasta])
        }
        guard let porLinea, porLinea > 0 else { return bloques.joined(separator: " ") }
        return stride(from: 0, to: bloques.count, by: porLinea)
            .map { bloques[$0..<min($0 + porLinea, bloques.count)].joined(separator: " ") }
            .joined(separator: "\n")
    }

    /// Una huella copiada de los formatos habituales, como la guarda Nuvex:
    /// hexadecimal en minúsculas. Admite mayúsculas, separadores (`:`,
    /// espacios o guiones) y los prefijos `sha256:` y «SHA256 Fingerprint=».
    /// Cualquier otro carácter, o una longitud distinta de 64 cifras, la
    /// invalida: nunca se extrae una huella de un texto mayor.
    static func normalizada(_ texto: String) -> String? {
        var limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefijo in ["sha256 fingerprint=", "sha2-256 fingerprint=", "sha256:"] where limpio.hasPrefix(prefijo) {
            limpio.removeFirst(prefijo.count)
            break
        }
        let hex = "0123456789abcdef"
        guard limpio.allSatisfy({ hex.contains($0) || ": -".contains($0) }) else { return nil }
        let cifras = limpio.filter { hex.contains($0) }
        return cifras.count == 64 ? cifras : nil
    }
}

struct VeredictoServidor: Equatable, Sendable {
    enum Tono: Sendable { case ok, aviso, error, info }
    enum Accion: Equatable, Sendable { case usarPuerto(Int), opciones }

    var tono: Tono
    var titulo: String
    var detalle: String
    var bloquea = false
    var accion: Accion?
    var ficha: FichaCertificado?
    /// Nuvex completó la cadena del servidor con este intermedio verificado.
    var intermedio: String?

    /// La confianza que debe guardar la conexión para que la VPN acepte la cadena completada.
    var trustCompletada: String? { intermedio.map { VPNProfile.prefijoIntermedio + $0 } }

    /// Falta que la persona decida si confía en el certificado: la VPN lo
    /// rechazará con seguridad, así que no se pide la autorización antes.
    var pideDecision: Bool { ficha?.tipo == .propio }

    static let puertoAlterno = 10443

    static func interpretar(direccion: DireccionServidor, trust: String, informe: InformeSondeo?,
                            alterno: InformeSondeo? = nil, redDisponible: Bool,
                            grupo: String? = nil) -> VeredictoServidor {
        // El grupo de acceso tomado de la dirección se señala en Opciones del
        // servidor, que se abren solas: aquí no se repite.
        base(direccion: direccion, trust: trust, informe: informe, alterno: alterno, redDisponible: redDisponible)
    }

    private static let sinRed = VeredictoServidor(
        tono: .info, titulo: "No se pudo comprobar ahora", detalle: "Puedes conectar igualmente.")

    private static func base(direccion: DireccionServidor, trust: String, informe: InformeSondeo?,
                             alterno: InformeSondeo?, redDisponible: Bool) -> VeredictoServidor {
        let host = direccion.host
        guard let informe, informe.completo else {
            return sinRed
        }
        switch informe.red {
        case "ok": break
        case "noExiste":
            guard redDisponible else { return sinRed }
            return VeredictoServidor(
                tono: .error, titulo: "No existe ningún servidor con esta dirección",
                detalle: "Revisa cómo está escrita.",
                bloquea: true)
        case "soloIPv6":
            return VeredictoServidor(
                tono: .aviso, titulo: "No se podrá conectar desde esta red",
                detalle: "El servidor solo tiene dirección IPv6 y la VPN usa IPv4.")
        case "rechazada", "sinRespuesta":
            guard redDisponible else { return sinRed }
            if let alterno, alterno.fortinet == "si", alterno.cert?.aceptado == true {
                return VeredictoServidor(
                    tono: .aviso, titulo: "La VPN está en el puerto \(puertoAlterno)",
                    detalle: "Úsalo si es el que te dio tu organización.",
                    accion: .usarPuerto(puertoAlterno))
            }
            return VeredictoServidor(
                tono: .aviso, titulo: "El servidor no responde",
                detalle: "Si te dieron un puerto, añádelo a la dirección: \(host):puerto.")
        default:
            return sinRed
        }
        guard informe.tls == "ok", let cert = informe.cert else {
            return VeredictoServidor(
                tono: .aviso, titulo: "Esta dirección no responde como una VPN",
                detalle: "Revisa la dirección o el puerto. Puedes conectar igualmente.")
        }
        let enPuerto = direccion.puerto == 443 ? "" : " en el puerto \(direccion.puerto)"
        if cert.aceptado {
            var veredicto: VeredictoServidor
            switch informe.fortinet {
            case "si":
                let completado = cert.via == "intermedio"
                    || (cert.via == "autoridad" && trust.hasPrefix(VPNProfile.prefijoIntermedio))
                let detalle = cert.via == "huella" ? "Confías en este servidor."
                    : completado ? "Nuvex completó el certificado del servidor." : ""
                veredicto = VeredictoServidor(tono: .ok, titulo: "VPN Fortinet encontrada" + enPuerto, detalle: detalle)
            case "no":
                veredicto = VeredictoServidor(
                    tono: .error, titulo: "Esta dirección no es una VPN Fortinet",
                    detalle: "Revisa la dirección que te dio tu organización.",
                    bloquea: true)
            default:
                veredicto = VeredictoServidor(
                    tono: .aviso, titulo: "No se pudo confirmar que sea una VPN Fortinet",
                    detalle: "Si es la dirección que te dio tu organización, puedes conectar.")
            }
            // Lo demostrable se resuelve solo: el intermedio verificado viaja
            // con el veredicto para guardarlo con la conexión.
            if cert.via == "intermedio", let intermedio = cert.intermedio,
               Validacion.intermedioValido(VPNProfile.prefijoIntermedio + intermedio) {
                veredicto.intermedio = intermedio
            }
            return veredicto
        }
        return certificadoRechazado(cert, host: host, trust: trust)
    }

    private static func certificadoRechazado(_ cert: InformeSondeo.Certificado, host: String,
                                             trust: String) -> VeredictoServidor {
        func aviso(_ titulo: String, _ detalle: String) -> VeredictoServidor {
            VeredictoServidor(tono: .aviso, titulo: titulo, detalle: detalle, accion: .opciones)
        }
        let vence = mesYAnio(cert.noDespues)
        let huellaValida = cert.huella.count == 64 && cert.huella.allSatisfy { "0123456789abcdef".contains($0) }
        let deFortinet = (cert.emisorOrganizacion ?? "").localizedCaseInsensitiveContains("fortinet")
            || (cert.emisor ?? "").lowercased().hasPrefix("fortinet")
        let deFabrica = deFortinet && !cert.nombre
        let emitidoPor = deFabrica ? "Fortinet (certificado de fábrica)" : emisor(cert)
        if trust.hasPrefix("sha256:"), trust.count > 7 {
            var v = aviso("El certificado del servidor no es el elegido",
                          "Confírmalo con tu organización antes de conectar.")
            if huellaValida {
                v.ficha = FichaCertificado(
                    tipo: .distinta(anterior: FichaCertificado.normalizada(trust) ?? ""),
                    explicacion: "Suele ser una renovación. Acéptalo solo si tu organización confirma el cambio.",
                    emitidoPor: emitidoPor, validoHasta: vence, huella: cert.huella)
            }
            return v
        }
        /// Un certificado propio: la persona decide, con la ficha a la vista.
        func propio(_ explicacion: String, emitidoPor: String) -> VeredictoServidor {
            guard huellaValida else {
                return aviso("La VPN no aceptará este servidor por sí sola",
                             "Pide a tu organización la huella del certificado y pégala en Opciones del servidor.")
            }
            return VeredictoServidor(
                tono: .aviso, titulo: FichaCertificado.pregunta,
                detalle: FichaCertificado.introduccion,
                ficha: FichaCertificado(tipo: .propio, explicacion: explicacion, emitidoPor: emitidoPor,
                                        validoHasta: vence, huella: cert.huella))
        }
        // Solo estos rechazos se resuelven confiando en el certificado; un
        // intermedio que falta, uno caducado o aún no válido, o un nombre
        // distinto con una autoridad reconocida, no.
        let faltaIntermedio = [20, 21].contains(cert.verificacion) && cert.cadena == 1 && cert.aia
        let decidible = [2, 18, 19, 20, 21].contains(cert.verificacion) && !faltaIntermedio
        if decidible && deFabrica {
            return propio("Certificado de fábrica de FortiGate, sin el nombre \(host).",
                          emitidoPor: emitidoPor)
        }
        if decidible && cert.autofirmado {
            return propio("Firmado por el propio servidor.", emitidoPor: emisor(cert))
        }
        switch cert.verificacion {
        case 10:
            return aviso("El certificado del servidor caducó",
                         "La VPN no lo aceptará. Avisa a tu organización.")
        case 9:
            return aviso("El certificado del servidor aún no es válido", "Revisa la fecha y la hora de esta Mac.")
        case 20 where cert.cadena == 1 && cert.aia, 21 where cert.cadena == 1 && cert.aia:
            // Nuvex intentó completarlo y no pudo demostrar que sea de confianza.
            return VeredictoServidor(tono: .aviso, titulo: "El servidor no envía su certificado completo",
                                     detalle: "Nuvex no pudo completarlo. Avisa a tu organización.")
        case 0 where !cert.nombre:
            return aviso("Revisa la dirección del servidor",
                         "El servidor se presenta como \(cert.sujeto ?? "otro nombre").")
        case 2, 18, 19, 20, 21:
            // Una autoridad propia de la organización, fuera de las que usa la VPN.
            return propio("Emitido por \(emisor(cert)), una autoridad propia.", emitidoPor: emisor(cert))
        default:
            return aviso("La VPN no aceptará el certificado de este servidor",
                         "Pregunta a tu organización qué opción de certificado usar.")
        }
    }

    private static func emisor(_ cert: InformeSondeo.Certificado) -> String {
        cert.emisorOrganizacion ?? cert.emisor ?? "una autoridad desconocida"
    }

    static func mesYAnio(_ segundos: Double) -> String {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "es")
        formato.timeZone = TimeZone(identifier: "UTC")
        formato.dateFormat = "MMMM 'de' yyyy"
        return formato.string(from: Date(timeIntervalSince1970: segundos))
    }
}

// MARK: - Red disponible

/// Si macOS tiene una ruta de red. Distingue «ese nombre no existe» de «no hay
/// Internet»; un cambio de red invalida las comprobaciones anteriores.
final class RedDisponible: @unchecked Sendable {
    static let compartida = RedDisponible()

    private let monitor = NWPathMonitor()
    private let cerrojo = NSLock()
    private var satisfecha = true
    /// Nil hasta el primer aviso de macOS, que describe la red de partida.
    private var firma: String?
    private var generacionActual = 0

    private init() {
        monitor.pathUpdateHandler = { [weak self] ruta in
            guard let self else { return }
            // Otra wifi, un cable o una VPN cambian lo que se alcanza aunque
            // siga habiendo red: cualquier cambio de ruta cuenta.
            let nueva = "\(ruta.status)|" + ruta.availableInterfaces.map(\.name).joined(separator: ",")
            cerrojo.lock()
            if let firma, nueva != firma { generacionActual += 1 }
            firma = nueva
            satisfecha = ruta.status == .satisfied
            cerrojo.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "local.gertcode.nuvex.verificacion-red", qos: .utility))
    }

    var disponible: Bool { cerrojo.lock(); defer { cerrojo.unlock() }; return satisfecha }
    var generacion: Int { cerrojo.lock(); defer { cerrojo.unlock() }; return generacionActual }
}

// MARK: - Ejecución del sondeo

protocol EjecutorSondeo: Sendable {
    func ejecutar(host: String, puerto: Int, trust: String,
                  alEtapa: @escaping @Sendable (EtapaSondeo) -> Void) async -> InformeSondeo?
}

/// `nuvex-sondeo` del paquete, sin privilegios ni credenciales, con las
/// mismas autoridades que `nuvexctl.sh` entrega al motor.
struct SondeoProceso: EjecutorSondeo {
    let ejecutable: URL
    /// Las autoridades del sistema, las mismas que usa el motor.
    var autoridades = "/etc/ssl/cert.pem"
    var limite: TimeInterval = 20
    /// Solo pruebas: la autoridad de prueba publica su intermedio en 127.0.0.1.
    /// La app nunca deja que el sondeo contacte direcciones locales.
    var aiaLocalesParaPruebas = false

    static var delPaquete: SondeoProceso? {
        guard let recursos = Bundle.main.resourceURL else { return nil }
        let ejecutable = recursos.appendingPathComponent("nuvex-sondeo")
        guard FileManager.default.isExecutableFile(atPath: ejecutable.path) else { return nil }
        return SondeoProceso(ejecutable: ejecutable)
    }

    func argumentos(host: String, puerto: Int, trust: String) -> [String]? {
        var args = ["--host", host, "--puerto", String(puerto)]
        switch trust {
        case "system": args += ["--ca-file", autoridades]
        case let completada where completada.hasPrefix(VPNProfile.prefijoIntermedio):
            // Como el archivo que prepara el ayudante: autoridades + intermedio.
            guard Validacion.intermedioValido(completada) else { return nil }
            args += ["--ca-file", autoridades, "--intermedio", String(completada.dropFirst(VPNProfile.prefijoIntermedio.count))]
        case let huella where huella.hasPrefix("sha256:") && Validacion.huellaValida(huella):
            // Tal como la guarda el perfil: nuvexctl.sh se la pasa igual al motor.
            args += ["--trusted-cert", String(huella.dropFirst(7))]
        default: return nil
        }
        if aiaLocalesParaPruebas { args += ["--aia-locales", "pruebas"] }
        return args
    }

    func ejecutar(host: String, puerto: Int, trust: String,
                  alEtapa: @escaping @Sendable (EtapaSondeo) -> Void) async -> InformeSondeo? {
        guard let args = argumentos(host: host, puerto: puerto, trust: trust) else { return nil }
        let ruta = ejecutable.path
        let limite = self.limite
        let control = ControlProceso()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuacion in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuacion.resume(returning: Self.correr(ruta: ruta, args: args, limite: limite,
                                                               control: control, alEtapa: alEtapa))
                }
            }
        } onCancel: {
            // Una comprobación reemplazada no sigue consultando el servidor.
            control.cancelar()
        }
    }

    /// El proceso en curso, para detenerlo si se cancela la comprobación.
    private final class ControlProceso: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var proceso: Process?
        private var cancelado = false

        var fueCancelado: Bool { cerrojo.withLock { cancelado } }

        /// Falso si la comprobación ya se canceló: el proceso no debe seguir.
        func asignar(_ nuevo: Process) -> Bool {
            cerrojo.withLock {
                proceso = nuevo
                return !cancelado
            }
        }

        func cancelar() {
            let enCurso = cerrojo.withLock { () -> Process? in
                cancelado = true
                return proceso
            }
            if let enCurso, enCurso.isRunning { enCurso.terminate() }
        }
    }

    /// Lee la salida línea a línea para mostrar cada etapa mientras ocurre.
    private static func correr(ruta: String, args: [String], limite: TimeInterval, control: ControlProceso,
                               alEtapa: @escaping @Sendable (EtapaSondeo) -> Void) -> InformeSondeo? {
        guard !control.fueCancelado else { return nil }
        EntornoNuvex.autorizarProceso(ruta, argumentos: args)
        let proceso = Process()
        proceso.executableURL = URL(fileURLWithPath: ruta)
        proceso.arguments = args
        // Sin variables heredadas: nada como SSL_CERT_FILE cambia el resultado.
        if let entorno = EntornoNuvex.entornoProceso([:]) { proceso.environment = entorno }
        proceso.standardInput = FileHandle.nullDevice
        proceso.standardError = FileHandle.nullDevice
        let salida = Pipe()
        proceso.standardOutput = salida
        let terminado = DispatchSemaphore(value: 0)
        proceso.terminationHandler = { _ in terminado.signal() }
        do { try proceso.run() } catch { return nil }
        // Un solo lector hasta el final de la salida, en su propia cola.
        let lector = LectorLineas(alEtapa: alEtapa)
        let lectura = salida.fileHandleForReading
        let leido = DispatchGroup()
        leido.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            while true {
                let datos = lectura.availableData
                if datos.isEmpty { break }
                lector.recibir(datos)
            }
            leido.leave()
        }
        if !control.asignar(proceso) { proceso.terminate() }
        if terminado.wait(timeout: .now() + limite) == .timedOut {
            proceso.terminate()
            if terminado.wait(timeout: .now() + 2) == .timedOut {
                kill(proceso.processIdentifier, SIGKILL)
                terminado.wait()
            }
            _ = leido.wait(timeout: .now() + 2)
            return nil
        }
        guard leido.wait(timeout: .now() + 2) == .success, !control.fueCancelado else { return nil }
        lector.terminar()
        let informe = lector.informe
        return informe.completo ? informe : nil
    }

    private final class LectorLineas: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var pendiente = Data()
        private var acumulado = InformeSondeo()
        private let alEtapa: @Sendable (EtapaSondeo) -> Void

        init(alEtapa: @escaping @Sendable (EtapaSondeo) -> Void) { self.alEtapa = alEtapa }

        var informe: InformeSondeo { cerrojo.lock(); defer { cerrojo.unlock() }; return acumulado }

        func recibir(_ datos: Data) {
            guard !datos.isEmpty else { return }
            cerrojo.lock()
            pendiente.append(datos)
            // Una salida desmedida no es del sondeo: se descarta.
            if pendiente.count > 65_536 { pendiente.removeAll() }
            var etapas: [EtapaSondeo] = []
            while let salto = pendiente.firstIndex(of: 0x0A) {
                let linea = String(decoding: pendiente[pendiente.startIndex..<salto], as: UTF8.self)
                pendiente.removeSubrange(pendiente.startIndex...salto)
                if let etapa = acumulado.incorporar(linea) { etapas.append(etapa) }
            }
            cerrojo.unlock()
            etapas.forEach(alEtapa)
        }

        func terminar() {
            cerrojo.lock()
            if !pendiente.isEmpty {
                acumulado.incorporar(String(decoding: pendiente, as: UTF8.self))
                pendiente.removeAll()
            }
            cerrojo.unlock()
        }
    }
}

// MARK: - Comprobación del servidor de un formulario

enum EstadoVerificacion: Equatable {
    case inactiva
    case comprobando(EtapaSondeo)
    case lista(VeredictoServidor)

    var veredicto: VeredictoServidor? {
        if case .lista(let v) = self { return v }
        return nil
    }
}

/// Comprueba el servidor de un formulario sin credenciales, mientras la
/// persona rellena el resto. Cancelable; un resultado solo vale para el mismo
/// servidor, la misma confianza y la misma red. El motor repite siempre su
/// propia validación al conectar.
@MainActor
final class VerificacionServidor: ObservableObject {
    @Published private(set) var estado: EstadoVerificacion = .inactiva

    private struct Clave: Hashable {
        let direccion: String
        let puerto: Int
        let puertoEscrito: Bool
        let trust: String
        let red: Int
    }
    private struct Guardado { let veredicto: VeredictoServidor; let momento: Date }

    /// Resultados recientes, compartidos entre formularios.
    private static var recientes: [Clave: Guardado] = [:]
    private static let vigencia: TimeInterval = 300

    private let ejecutor: EjecutorSondeo?
    private var clave: Clave?
    private var grupo: String?
    private var tarea: Task<Void, Never>?
    /// Cuándo se obtuvo el resultado mostrado: pasada la vigencia, se repite.
    private var momento: Date?
    /// La comprobación aún espera a que se termine de escribir.
    private var enPausa = false
    private var esperas: [CheckedContinuation<VeredictoServidor?, Never>] = []

    /// En el entorno aislado (pruebas y muestras) no se contacta con nadie.
    nonisolated static var ejecutorPorDefecto: EjecutorSondeo? {
        EntornoNuvex.aislado ? nil : SondeoProceso.delPaquete
    }

    init(ejecutor: EjecutorSondeo? = VerificacionServidor.ejecutorPorDefecto) {
        self.ejecutor = ejecutor
    }

    /// Para las muestras: un estado fijo, sin sondeo.
    init(estadoFijo: EstadoVerificacion) {
        ejecutor = nil
        estado = estadoFijo
    }

    var activa: Bool { ejecutor != nil }

    /// Pide comprobar este servidor tras una pausa, para no sondear con cada
    /// tecla. Un servidor que no se puede comprobar deja el estado vacío.
    func solicitar(servidor: String, trust: String, grupo: String? = nil,
                   pausa: Duration = .milliseconds(700)) {
        guard ejecutor != nil else { return }
        guard let direccion = DireccionServidor(servidor), Validacion.huellaValida(trust) else {
            olvidar()
            return
        }
        let nueva = Clave(direccion: direccion.host, puerto: direccion.puerto,
                          puertoEscrito: direccion.puertoEscrito, trust: trust,
                          red: RedDisponible.compartida.generacion)
        self.grupo = grupo
        if nueva == clave, tarea != nil || (estado.veredicto != nil && vigente) { return }
        iniciar(nueva, direccion: direccion, pausa: pausa)
    }

    /// El resultado para Conectar. Espera la comprobación en curso; si no hay
    /// una vigente para estos datos, o la que hay detendría Conectar, comprueba
    /// de nuevo para no bloquear por algo pasajero. Nil: no se pudo comprobar.
    func confirmar(servidor: String, trust: String) async -> VeredictoServidor? {
        guard ejecutor != nil, let direccion = DireccionServidor(servidor), Validacion.huellaValida(trust) else {
            return nil
        }
        let actual = Clave(direccion: direccion.host, puerto: direccion.puerto,
                           puertoEscrito: direccion.puertoEscrito, trust: trust,
                           red: RedDisponible.compartida.generacion)
        if actual == clave, let v = estado.veredicto, !v.bloquea, vigente { return v }
        if actual != clave || tarea == nil || enPausa {
            Self.recientes[actual] = nil
            iniciar(actual, direccion: direccion, pausa: .zero)
        }
        return await withCheckedContinuation { esperas.append($0) }
    }

    private var vigente: Bool {
        momento.map { Date().timeIntervalSince($0) < Self.vigencia } ?? false
    }

    func olvidar() {
        tarea?.cancel()
        tarea = nil
        enPausa = false
        clave = nil
        momento = nil
        estado = .inactiva
        resolverEsperas(nil)
    }

    private func iniciar(_ nueva: Clave, direccion: DireccionServidor, pausa: Duration) {
        tarea?.cancel()
        clave = nueva
        enPausa = pausa > .zero
        momento = nil
        if let guardado = Self.recientes[nueva], Date().timeIntervalSince(guardado.momento) < Self.vigencia {
            tarea = nil
            terminar(guardado.veredicto, clave: nueva, guardar: false, momento: guardado.momento)
            return
        }
        guard let ejecutor else { return }
        let grupo = self.grupo
        estado = .comprobando(.buscar)
        let alEtapa: @Sendable (EtapaSondeo) -> Void = { [weak self] etapa in
            Task { @MainActor in self?.avanzar(etapa, clave: nueva) }
        }
        tarea = Task { [weak self] in
            if pausa > .zero {
                try? await Task.sleep(for: pausa)
            }
            guard !Task.isCancelled else { return }
            self?.enPausa = false
            let informe = await ejecutor.ejecutar(host: direccion.host, puerto: direccion.puerto,
                                                  trust: nueva.trust, alEtapa: alEtapa)
            guard !Task.isCancelled else { return }
            var alterno: InformeSondeo?
            if !direccion.puertoEscrito, ["rechazada", "sinRespuesta"].contains(informe?.red ?? "") {
                alterno = await ejecutor.ejecutar(host: direccion.host, puerto: VeredictoServidor.puertoAlterno,
                                                  trust: nueva.trust, alEtapa: { _ in })
                guard !Task.isCancelled else { return }
            }
            let veredicto = VeredictoServidor.interpretar(
                direccion: direccion, trust: nueva.trust, informe: informe, alterno: alterno,
                redDisponible: RedDisponible.compartida.disponible, grupo: grupo)
            guard let self, self.clave == nueva else { return }
            // Si la red cambió mientras tanto, el resultado ya no vale: se repite.
            let red = RedDisponible.compartida.generacion
            if red != nueva.red {
                let siguiente = Clave(direccion: nueva.direccion, puerto: nueva.puerto,
                                      puertoEscrito: nueva.puertoEscrito, trust: nueva.trust, red: red)
                self.iniciar(siguiente, direccion: direccion, pausa: .zero)
                return
            }
            self.terminar(veredicto, clave: nueva, guardar: informe != nil)
        }
    }

    private func avanzar(_ etapa: EtapaSondeo, clave: Clave) {
        guard self.clave == clave, case .comprobando = estado else { return }
        estado = .comprobando(etapa)
    }

    private func terminar(_ veredicto: VeredictoServidor, clave: Clave, guardar: Bool, momento: Date = Date()) {
        tarea = nil
        enPausa = false
        estado = .lista(veredicto)
        self.momento = momento
        if guardar {
            Self.recientes[clave] = Guardado(veredicto: veredicto, momento: momento)
            // El formulario pasa a la confianza completada: esa comprobación ya
            // está hecha, no se repite ni parpadea.
            if let completada = veredicto.trustCompletada {
                let siguiente = Clave(direccion: clave.direccion, puerto: clave.puerto,
                                      puertoEscrito: clave.puertoEscrito, trust: completada, red: clave.red)
                Self.recientes[siguiente] = Guardado(veredicto: veredicto, momento: momento)
            }
        }
        resolverEsperas(veredicto)
    }

    private func resolverEsperas(_ veredicto: VeredictoServidor?) {
        let pendientes = esperas
        esperas.removeAll()
        pendientes.forEach { $0.resume(returning: veredicto) }
    }
}

// MARK: - Vista bajo el campo Servidor

/// Estado de la comprobación justo debajo del campo Servidor.
struct EstadoServidorVista: View {
    let estado: EstadoVerificacion
    /// Huella de la conexión ya guardada: si el servidor presenta otra, «cambió».
    var huellaGuardada: String?
    var alAccion: (VeredictoServidor.Accion) -> Void = { _ in }
    /// Confiar en la huella elegida en la tarjeta; sin él no hay tarjeta.
    var alConfiar: ((String) -> Void)?
    /// Solo para las muestras: la tarjeta abierta en la comparación.
    var huellaOrganizacionInicial: String?

    var body: some View {
        switch estado {
        case .inactiva:
            EmptyView()
        case .comprobando(let etapa):
            HStack(spacing: Espacio.m) {
                ProgressView().controlSize(.small)
                Text(etapa.texto).font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
            }
            .accessibilityElement(children: .combine)
        case .lista(let v):
            if let ficha = v.ficha, let alConfiar, muestraTarjeta(ficha) {
                TarjetaCertificado(ficha: ficha, alConfiar: alConfiar,
                                   huellaOrganizacionInicial: huellaOrganizacionInicial)
                    .id(ficha.huella)
            } else {
                linea(v)
            }
        }
    }

    /// La tarjeta aparece para un certificado propio y, en una conexión
    /// guardada, cuando el certificado cambió respecto al aceptado. Una huella
    /// recién pegada que no coincide solo avisa: no se ofrece otra.
    private func muestraTarjeta(_ ficha: FichaCertificado) -> Bool {
        switch ficha.tipo {
        case .propio: true
        case .distinta(let anterior): huellaGuardada.flatMap(FichaCertificado.normalizada) == anterior
        }
    }

    private func linea(_ v: VeredictoServidor) -> some View {
        VStack(alignment: .leading, spacing: Espacio.s) {
            Label {
                VStack(alignment: .leading, spacing: Espacio.xxs) {
                    Text(v.titulo).font(Tipo.apoyo.weight(.semibold)).foregroundStyle(colorTexto(v.tono))
                    if !v.detalle.isEmpty {
                        Text(v.detalle).font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: simbolo(v.tono)).foregroundStyle(colorSimbolo(v.tono))
            }
            .accessibilityElement(children: .combine)
            if let accion = v.accion {
                Button(titulo(accion)) { alAccion(accion) }
                    .estiloBoton(.secundario)
            }
        }
    }

    private func titulo(_ accion: VeredictoServidor.Accion) -> String {
        switch accion {
        case .usarPuerto(let puerto): "Usar el puerto \(puerto)"
        case .opciones: "Opciones del servidor"
        }
    }

    private func simbolo(_ tono: VeredictoServidor.Tono) -> String {
        switch tono {
        case .ok: "checkmark.circle.fill"
        case .aviso: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .info: "info.circle.fill"
        }
    }

    private func colorSimbolo(_ tono: VeredictoServidor.Tono) -> Color {
        switch tono {
        case .ok: Paleta.exito
        case .aviso: Paleta.aviso
        case .error: Paleta.error
        case .info: Paleta.info
        }
    }

    private func colorTexto(_ tono: VeredictoServidor.Tono) -> Color {
        switch tono {
        case .ok: Paleta.exitoTexto
        case .aviso: Paleta.avisoTexto
        case .error: Paleta.errorTexto
        case .info: Paleta.infoTexto
        }
    }
}

// MARK: - Tarjeta del certificado

/// Un certificado que la VPN no puede verificar: una pregunta, una frase y
/// un botón. Quién lo emitió, su validez y su huella quedan plegados en
/// «Detalles», junto a la comparación con la huella de la organización.
/// Confiar es siempre una decisión de la persona.
struct TarjetaCertificado: View {
    let ficha: FichaCertificado
    let alConfiar: (String) -> Void
    @State private var detalles: Bool
    @State private var comparar: Bool
    @State private var huellaOrganizacion: String
    @FocusState private var campoEnfocado: Bool

    init(ficha: FichaCertificado, alConfiar: @escaping (String) -> Void, huellaOrganizacionInicial: String? = nil,
         detallesIniciales: Bool = false) {
        self.ficha = ficha
        self.alConfiar = alConfiar
        _detalles = State(initialValue: detallesIniciales || huellaOrganizacionInicial != nil)
        _comparar = State(initialValue: huellaOrganizacionInicial != nil)
        _huellaOrganizacion = State(initialValue: huellaOrganizacionInicial ?? "")
    }

    private var cambio: Bool { ficha.tipo != .propio }
    private var anterior: String? {
        if case .distinta(let anterior) = ficha.tipo { return anterior }
        return nil
    }

    private enum Comparacion { case vacia, invalida, coincide, distinta }
    private var comparacion: Comparacion {
        if huellaOrganizacion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .vacia }
        guard let pegada = FichaCertificado.normalizada(huellaOrganizacion) else { return .invalida }
        return pegada == ficha.huella ? .coincide : .distinta
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Espacio.l) {
            VStack(alignment: .leading, spacing: Espacio.xs) {
                Label {
                    Text(cambio ? "El certificado del servidor cambió" : FichaCertificado.pregunta)
                        .font(Tipo.apoyo.weight(.semibold))
                } icon: {
                    Image(systemName: cambio ? "exclamationmark.triangle.fill" : "lock.shield")
                        .foregroundStyle(cambio ? Paleta.aviso : Paleta.info)
                }
                Text(cambio ? ficha.explicacion : FichaCertificado.introduccion)
                    .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if comparar {
                Button("Usar esta huella", action: usarHuella)
                    .estiloBoton(.secundario)
                    .disabled(comparacion != .coincide)
            } else {
                Button(cambio ? "Aceptar el nuevo certificado" : "Confiar en este servidor") {
                    alConfiar(ficha.huella)
                }
                .estiloBoton(.secundario)
            }
            DisclosureGroup("Detalles del certificado", isExpanded: $detalles) {
                VStack(alignment: .leading, spacing: Espacio.m) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Espacio.l, verticalSpacing: Espacio.s) {
                        if !cambio { fila("Tipo", ficha.explicacion) }
                        fila("Emitido por", ficha.emitidoPor)
                        fila("Válido hasta", ficha.validoHasta)
                        if let anterior {
                            fila("Huella anterior", FichaCertificado.agrupada(anterior, porLinea: 8), mono: true)
                            fila("Huella nueva", FichaCertificado.agrupada(ficha.huella, porLinea: 8), mono: true)
                        } else {
                            fila("Huella SHA-256", FichaCertificado.agrupada(ficha.huella, porLinea: 8), mono: true)
                        }
                    }
                    if comparar {
                        VStack(alignment: .leading, spacing: Espacio.s) {
                            TextField("Huella que te dio tu organización", text: $huellaOrganizacion,
                                      prompt: Text("Pega la huella que te dio tu organización"))
                                .labelsHidden()
                                .font(Tipo.monoNota)
                                .textFieldStyle(.roundedBorder)
                                .focused($campoEnfocado)
                                .onSubmit(usarHuella)
                            resultadoComparacion
                        }
                    } else {
                        Button("Comparar con la huella de mi organización") {
                            comparar = true
                            campoEnfocado = true
                        }
                        .buttonStyle(.link)
                    }
                }
                .padding(.top, Espacio.s)
            }
            .font(Tipo.nota)
        }
        .padding(Espacio.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Paleta.relleno, in: RoundedRectangle(cornerRadius: Radio.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radio.m, style: .continuous).strokeBorder(Paleta.borde))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cambio ? "Certificado nuevo del servidor" : "Certificado propio del servidor")
    }

    private func fila(_ etiqueta: String, _ valor: String, mono: Bool = false) -> some View {
        GridRow {
            Text(etiqueta).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
            Text(valor)
                .font(mono ? Tipo.monoNota : Tipo.nota)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var resultadoComparacion: some View {
        switch comparacion {
        case .vacia:
            EmptyView()
        case .invalida:
            Text("Pega solo la huella: 64 caracteres.")
                .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
        case .coincide:
            Label("Coincide con la del servidor.", systemImage: "checkmark.circle.fill")
                .font(Tipo.nota).foregroundStyle(Paleta.exitoTexto)
        case .distinta:
            Label("No coincide. No conectes y avisa a tu organización.", systemImage: "xmark.octagon.fill")
                .font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func usarHuella() {
        guard comparacion == .coincide else { return }
        alConfiar(ficha.huella)
    }
}
