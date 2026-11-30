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
    let descripcion: String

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
        let descripcion = partes.port.map { "Usaré \(host) en el puerto \($0), de la dirección que pegaste." }
            ?? "Usaré \(host), de la dirección que pegaste."
        return LecturaServidor(servidor: servidor, grupo: grupo, descripcion: descripcion)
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
    case buscar, certificado, reconocer

    var texto: String {
        switch self {
        case .buscar: "Buscando el servidor…"
        case .certificado: "Comprobando el certificado como lo hará la VPN…"
        case .reconocer: "Reconociendo la VPN Fortinet…"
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
struct VeredictoServidor: Equatable, Sendable {
    enum Tono: Sendable { case ok, aviso, error, info }
    enum Accion: Equatable, Sendable { case usarPuerto(Int), opciones }

    var tono: Tono
    var titulo: String
    var detalle: String
    var bloquea = false
    var accion: Accion?

    static let puertoAlterno = 10443

    static func interpretar(direccion: DireccionServidor, trust: String, informe: InformeSondeo?,
                            alterno: InformeSondeo? = nil, redDisponible: Bool,
                            grupo: String? = nil) -> VeredictoServidor {
        var v = base(direccion: direccion, trust: trust, informe: informe, alterno: alterno,
                     redDisponible: redDisponible)
        if let grupo {
            v.detalle += " «\(grupo)» parece un grupo de acceso: está en Opciones del servidor para que lo confirmes."
        }
        return v
    }

    private static let sinRed = VeredictoServidor(
        tono: .info, titulo: "No se pudo comprobar desde esta red",
        detalle: "El nombre solo existe dentro de la red de tu organización, o no hay Internet. Puedes conectar igualmente.")

    private static func base(direccion: DireccionServidor, trust: String, informe: InformeSondeo?,
                             alterno: InformeSondeo?, redDisponible: Bool) -> VeredictoServidor {
        let host = direccion.host
        guard let informe, informe.completo else {
            return VeredictoServidor(tono: .info, titulo: "No se pudo comprobar ahora",
                                     detalle: "Puedes conectar igualmente; la VPN hará su propia comprobación.")
        }
        switch informe.red {
        case "ok": break
        case "noExiste":
            guard redDisponible else { return sinRed }
            return VeredictoServidor(
                tono: .error, titulo: "No se encuentra \(host)",
                detalle: "Revisa cómo está escrita la dirección. Si es correcta, pídela de nuevo a tu organización.",
                bloquea: true)
        case "soloIPv6":
            return VeredictoServidor(
                tono: .aviso, titulo: "\(host) solo tiene dirección IPv6",
                detalle: "Nuvex conecta por IPv4, así que no podrá conectar con esta VPN desde esta red.")
        case "rechazada", "sinRespuesta":
            guard redDisponible else { return sinRed }
            if let alterno, alterno.fortinet == "si", alterno.cert?.aceptado == true {
                return VeredictoServidor(
                    tono: .aviso, titulo: "La VPN responde en el puerto \(puertoAlterno)",
                    detalle: "En el puerto \(direccion.puerto) no responde. Si tu organización te dio ese puerto, úsalo.",
                    accion: .usarPuerto(puertoAlterno))
            }
            return VeredictoServidor(
                tono: .aviso, titulo: "\(host) no responde en el puerto \(direccion.puerto)",
                detalle: "Si tu organización te dio otro puerto, escríbelo así: \(host):puerto. Puedes conectar igualmente.")
        default:
            return sinRed
        }
        guard informe.tls == "ok", let cert = informe.cert else {
            return VeredictoServidor(
                tono: .aviso, titulo: "\(host) responde, pero no como una VPN",
                detalle: "No acepta la conexión segura que usa la VPN. Puede que no sea la dirección de la VPN o que use otro puerto. Puedes conectar igualmente.")
        }
        let enPuerto = direccion.puerto == 443 ? "" : " en el puerto \(direccion.puerto)"
        if cert.aceptado {
            switch informe.fortinet {
            case "si":
                let vence = mesYAnio(cert.noDespues)
                let detalle = cert.via == "huella"
                    ? "El certificado coincide con la huella guardada. Vence en \(vence)."
                    : "Certificado válido para \(host), emitido por \(emisor(cert)). Vence en \(vence)."
                return VeredictoServidor(tono: .ok, titulo: "VPN Fortinet encontrada" + enPuerto, detalle: detalle)
            case "no":
                return VeredictoServidor(
                    tono: .error, titulo: "\(host) responde, pero no es una VPN Fortinet",
                    detalle: "Es una página web. La dirección de la VPN suele empezar por vpn. o sslvpn.; pídela a tu organización.",
                    bloquea: true)
            default:
                return VeredictoServidor(
                    tono: .aviso, titulo: "No se pudo confirmar que sea una VPN Fortinet",
                    detalle: "El certificado es válido, pero el servidor no respondió como una VPN Fortinet. Si es la dirección que te dio tu organización, puedes conectar.")
            }
        }
        return certificadoRechazado(cert, host: host, trust: trust)
    }

    private static func certificadoRechazado(_ cert: InformeSondeo.Certificado, host: String,
                                             trust: String) -> VeredictoServidor {
        func aviso(_ titulo: String, _ detalle: String) -> VeredictoServidor {
            VeredictoServidor(tono: .aviso, titulo: titulo, detalle: detalle, accion: .opciones)
        }
        let pegarHuella = "Pide la huella a tu organización y pégala en Opciones del servidor."
        if trust.hasPrefix("sha256:"), trust.count > 7 {
            return aviso("El certificado no coincide con la huella guardada",
                         "El servidor presenta otro certificado. Confírmalo con tu organización antes de conectar.")
        }
        let deFortinet = (cert.emisorOrganizacion ?? "").localizedCaseInsensitiveContains("fortinet")
            || (cert.emisor ?? "").lowercased().hasPrefix("fortinet")
        if deFortinet && !cert.nombre {
            return aviso("Este servidor usa su propio certificado",
                         "Es el certificado de fábrica de FortiGate y no incluye el nombre \(host). " + pegarHuella)
        }
        if cert.autofirmado {
            return aviso("Este servidor usa su propio certificado",
                         "Lo firmó el propio servidor, no una autoridad que la VPN reconozca. " + pegarHuella)
        }
        switch cert.verificacion {
        case 10:
            return aviso("El certificado del servidor caducó",
                         "Venció en \(mesYAnio(cert.noDespues)). La VPN no lo aceptará; avisa a tu organización.")
        case 9:
            return aviso("El certificado del servidor aún no es válido", "Revisa la fecha y la hora de esta Mac.")
        case 20 where cert.cadena == 1 && cert.aia, 21 where cert.cadena == 1 && cert.aia:
            return aviso("El servidor no envía su certificado completo",
                         "Le falta el certificado intermedio de \(emisor(cert)) y la VPN no lo completa sola. Si tu organización te lo indica, elige «Certificado incluido (Prepa)» en Opciones del servidor.")
        case 0 where !cert.nombre:
            return aviso("El certificado no es para \(host)",
                         "Es para \(cert.sujeto ?? "otro nombre"). Revisa cómo está escrita la dirección.")
        default:
            return aviso("La VPN no aceptará el certificado de este servidor",
                         "Lo emitió \(emisor(cert)), una autoridad que la VPN no reconoce. Pregunta a tu organización qué opción de certificado usar.")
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
    let autoridadesIncluidas: URL
    var limite: TimeInterval = 20

    static var delPaquete: SondeoProceso? {
        guard let recursos = Bundle.main.resourceURL else { return nil }
        let ejecutable = recursos.appendingPathComponent("nuvex-sondeo")
        guard FileManager.default.isExecutableFile(atPath: ejecutable.path) else { return nil }
        return SondeoProceso(ejecutable: ejecutable,
                             autoridadesIncluidas: recursos.appendingPathComponent("prepa-ca-bundle.pem"))
    }

    func argumentos(host: String, puerto: Int, trust: String) -> [String]? {
        var args = ["--host", host, "--puerto", String(puerto)]
        switch trust {
        case "system": args += ["--ca-file", "/etc/ssl/cert.pem"]
        case "bundle": args += ["--ca-file", autoridadesIncluidas.path]
        case let huella where huella.hasPrefix("sha256:") && Validacion.huellaValida(huella):
            // Tal como la guarda el perfil: nuvexctl.sh se la pasa igual al motor.
            args += ["--trusted-cert", String(huella.dropFirst(7))]
        default: return nil
        }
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
        if guardar { Self.recientes[clave] = Guardado(veredicto: veredicto, momento: momento) }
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
    var alAccion: (VeredictoServidor.Accion) -> Void = { _ in }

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
            VStack(alignment: .leading, spacing: Espacio.s) {
                Label {
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text(v.titulo).font(Tipo.apoyo.weight(.semibold)).foregroundStyle(colorTexto(v.tono))
                        Text(v.detalle).font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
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
