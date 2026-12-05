import CryptoKit
import Foundation

// MARK: - Datos

/// Cómo obtener por correo el código de verificación de una conexión.
struct ConfigCorreo: Codable, Equatable, Sendable {
    var remitente: String
    var asunto: String = ""
    /// Segundos que se espera el correo antes de pedir el código a mano.
    var espera: Int = 120
    /// Expresión regular con un grupo que captura el código. Vacía: la de serie.
    var patron: String = ""

    /// Correo de FortiToken por email: asunto «AuthCode: 043051» y cuerpo
    /// «Your authentication token code is 043051.».
    static let fortinet = ConfigCorreo(remitente: "DoNotReply@notification.fortinet.net", asunto: "AuthCode")
    /// Búsqueda para proponer el código en una conexión que no lee Gmail: el
    /// correo de Fortinet llega en segundos, así que se espera menos.
    static let descubrimiento = ConfigCorreo(remitente: fortinet.remitente, asunto: fortinet.asunto, espera: 60)

    init(remitente: String, asunto: String = "", espera: Int = 120, patron: String = "") {
        self.remitente = remitente
        self.asunto = asunto
        self.espera = espera
        self.patron = patron
    }

    /// Los campos que falten (de versiones anteriores) toman su valor de serie.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remitente = try c.decodeIfPresent(String.self, forKey: .remitente) ?? ""
        asunto = try c.decodeIfPresent(String.self, forKey: .asunto) ?? ""
        espera = try c.decodeIfPresent(Int.self, forKey: .espera) ?? 120
        patron = try c.decodeIfPresent(String.self, forKey: .patron) ?? ""
    }
}

/// Lo que pidió el servidor de una conexión la última vez que se conectó. Se
/// aprende al pulsar Conectar: antes, el servidor no lo revela sin la contraseña.
struct CodigoObservado: Codable, Equatable, Sendable {
    /// Servidor al que corresponde. Si la conexión cambia de servidor, no se
    /// sabe qué pide el nuevo hasta conectar.
    var servidor: String
    var pideCodigo: Bool
    /// Remitente del correo que trajo el código, si Nuvex lo vio llegar a Gmail.
    var remitenteCorreo: String?
    /// Segundos entre la petición del código y la llegada de ese correo, tal
    /// como se vio al proponerlo; aún sin confirmar que abriera el túnel.
    var segundosCorreo: Int?
    /// La persona prefirió escribir el código: Nuvex deja de buscarlo en Gmail
    /// para proponerlo, hasta que vuelva a activar la lectura.
    var lecturaRechazada: Bool?
    /// Última vez que un código leído de Gmail abrió el túnel de esta conexión.
    var ultimaLectura: Date?
    /// Lo que suele tardar el correo, solo de lecturas que abrieron el túnel.
    var segundosLectura: Int?

    static func clave(_ servidor: String) -> String {
        servidor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Qué muestra la sección «Código de verificación» de una conexión guardada.
enum SeccionCodigo: Equatable {
    /// No se sabe que el servidor pida un código: no se muestra nada.
    case oculta
    /// El servidor pidió un código y se escribe al conectar.
    case pideCodigo
    /// El servidor pidió un código y su correo llegó a Gmail: se ofrece leerlo.
    case correoDetectado(remitente: String, segundos: Int?)
    /// La conexión ya lee el código de Gmail.
    case gmail
}

/// Qué pueden hacer la Terminal y los asistentes (Claude Code, Codex).
enum PoliticaAsistentes: String, Codable, CaseIterable {
    case noPermitir
    case preguntar
    case permitir
}

enum DecisionPermisoAsistente: Equatable {
    case rechazarGlobal
    case rechazarConexion
    case confirmar
    case permitir
}

/// Ajustes propios de la app. Viven fuera de profiles.json porque el
/// ayudante firma ese archivo: cambiarlo obligaría a reinstalarlo.
struct AjustesApp: Equatable {
    static let versionActual = 3

    /// Recibo de una decisión, nunca sustituto del estado efectivo de cada
    /// componente. Las capacidades nuevas exigen otra decisión explícita.
    static let capacidadesActuales: Set<String> = ["usoInicial", "automatizacion", "agentesDetectados"]
    var capacidadesAutorizadas: Set<String> = []
    var autorizacionRevocada = false

    var correo: [String: ConfigCorreo] = [:]
    /// Lo que pidió cada servidor al conectar, por conexión. Vive aquí y no en
    /// el perfil: es un recuerdo de la app, no configuración del ayudante.
    var codigoServidor: [String: CodigoObservado] = [:]
    /// Solo los mensajes cuyos códigos completaron una conexión confirmada.
    var enviarCorreoPapelera = false
    /// Una instalación nueva exige confirmación explícita. Quien ya eligió
    /// «Conectar sin preguntar» conserva ese valor al actualizar.
    var politicaAsistentes: PoliticaAsistentes = .preguntar
    /// Conexiones que los asistentes no pueden conectar aunque la política lo permita.
    var bloqueadasParaAsistentes: Set<String> = []
    /// Las operaciones rutinarias se reflejan en el panel. Quien eligió
    /// recibir avisos conserva su preferencia explícita al actualizar.
    var avisarAccionesAsistentes = false
    /// Huellas de los correos de Gmail cuyo código ya se usó (ver `ReservasGmail`).
    var reservasGmail: ReservasGmail?

    var autorizacionGlobalCompleta: Bool {
        !autorizacionRevocada && capacidadesAutorizadas.isSuperset(of: Self.capacidadesActuales)
            && politicaAsistentes == .permitir
    }

    mutating func autorizarCapacidades() {
        capacidadesAutorizadas = Self.capacidadesActuales
        autorizacionRevocada = false
        politicaAsistentes = .permitir
    }

    mutating func revocarCapacidades() {
        capacidadesAutorizadas = []
        autorizacionRevocada = true
        politicaAsistentes = .noPermitir
    }

    func seccionCodigo(de id: String, servidor: String) -> SeccionCodigo {
        if correo[id] != nil { return .gmail }
        guard let visto = codigoServidor[id], visto.servidor == CodigoObservado.clave(servidor),
              visto.pideCodigo else { return .oculta }
        if let remitente = visto.remitenteCorreo { return .correoDetectado(remitente: remitente, segundos: visto.segundosCorreo) }
        return .pideCodigo
    }

    /// Lo último que hizo el servidor manda. Pedir de nuevo un código conserva
    /// el correo ya visto de ese mismo servidor; la decisión sobre Gmail se
    /// conserva mientras no cambie el servidor.
    mutating func registrarPeticion(de id: String, servidor: String, pideCodigo: Bool) {
        let clave = CodigoObservado.clave(servidor)
        guard !clave.isEmpty else { return }
        var visto = codigoServidor[id].flatMap { $0.servidor == clave ? $0 : nil }
            ?? CodigoObservado(servidor: clave, pideCodigo: pideCodigo)
        if !pideCodigo || !visto.pideCodigo { visto.remitenteCorreo = nil; visto.segundosCorreo = nil }
        visto.pideCodigo = pideCodigo
        codigoServidor[id] = visto
    }

    mutating func registrarCorreo(de id: String, servidor: String, remitente: String, segundos: Int?) {
        let clave = CodigoObservado.clave(servidor)
        guard !clave.isEmpty else { return }
        let anterior = codigoServidor[id].flatMap { $0.servidor == clave ? $0 : nil }
        codigoServidor[id] = CodigoObservado(servidor: clave, pideCodigo: true, remitenteCorreo: remitente,
                                             segundosCorreo: segundos.map { max(0, $0) },
                                             lecturaRechazada: anterior?.lecturaRechazada,
                                             ultimaLectura: anterior?.ultimaLectura,
                                             segundosLectura: anterior?.segundosLectura)
    }

    /// Un código leído de Gmail abrió el túnel: se guarda cuándo y se ajusta lo
    /// que suele tardar el correo. Una sola muestra no sustituye lo habitual:
    /// pesa un tercio.
    mutating func registrarLectura(de id: String, servidor: String, segundos: Int?, fecha: Date) {
        let clave = CodigoObservado.clave(servidor)
        guard !clave.isEmpty else { return }
        var visto = codigoServidor[id].flatMap { $0.servidor == clave ? $0 : nil }
            ?? CodigoObservado(servidor: clave, pideCodigo: true)
        visto.pideCodigo = true
        if let nuevo = segundos.map({ max(0, $0) }) {
            visto.segundosLectura = visto.segundosLectura.map {
                Int(((Double($0) * 2 + Double(nuevo)) / 3).rounded())
            } ?? nuevo
        }
        visto.ultimaLectura = fecha
        codigoServidor[id] = visto
    }

    /// Lo que suele tardar en llegar el correo con el código de una conexión.
    func segundosHabituales(de id: String, servidor: String) -> Int? {
        codigoServidor[id].flatMap { $0.servidor == CodigoObservado.clave(servidor) ? $0.segundosLectura : nil }
    }

    /// Última lectura correcta de Gmail en una conexión, para su servidor actual.
    func ultimaLectura(de id: String, servidor: String) -> Date? {
        codigoServidor[id].flatMap { $0.servidor == CodigoObservado.clave(servidor) ? $0.ultimaLectura : nil }
    }

    /// La persona no quiere leer el código de Gmail en esta conexión. Desde
    /// Ajustes (`olvidarCorreo`) la sección queda en «El servidor pide un
    /// código»; desde la ventana del código se conserva el aviso del correo.
    mutating func rechazarLectura(de id: String, servidor: String, olvidarCorreo: Bool) {
        correo[id] = nil
        let clave = CodigoObservado.clave(servidor)
        guard !clave.isEmpty else { return }
        var visto = codigoServidor[id].flatMap { $0.servidor == clave ? $0 : nil }
            ?? CodigoObservado(servidor: clave, pideCodigo: true)
        // Si leía Gmail, el servidor pide un código aunque Nuvex no lo haya visto.
        visto.pideCodigo = true
        if olvidarCorreo { visto.remitenteCorreo = nil; visto.segundosCorreo = nil }
        visto.lecturaRechazada = true
        codigoServidor[id] = visto
    }

    /// Si al pedir un código se busca en Gmail solo para proponerlo.
    func proponerDesdeCorreo(de id: String, servidor: String) -> Bool {
        guard correo[id] == nil else { return false }
        let visto = codigoServidor[id].flatMap { $0.servidor == CodigoObservado.clave(servidor) ? $0 : nil }
        return visto?.lecturaRechazada != true
    }

    func decisionParaAsistente(conexion id: String) -> DecisionPermisoAsistente {
        guard politicaAsistentes != .noPermitir else { return .rechazarGlobal }
        guard !bloqueadasParaAsistentes.contains(id) else { return .rechazarConexion }
        return politicaAsistentes == .preguntar ? .confirmar : .permitir
    }
}

/// Correos de Gmail cuyo código ya se entregó. Sobreviven a un reinicio de
/// Nuvex para que el margen de 30 s de la búsqueda no vuelva a proponer un
/// código usado. Solo guardan una huella: SHA-256 de una sal local, la cuenta
/// y el identificador del mensaje. Nunca el código, el asunto ni el remitente.
/// La huella reconoce el mismo mensaje; no es un dato anónimo.
struct ReservasGmail: Codable, Equatable, Sendable {
    struct Entrada: Codable, Equatable, Sendable {
        var huella: String
        var fecha: Date
    }

    /// Mucho más que el margen de búsqueda, por si el reloj de la Mac y el de
    /// Gmail no coinciden; acotado para que el archivo no crezca.
    static let vigencia: TimeInterval = 24 * 3_600
    static let maximo = 200

    var sal: String
    var entradas: [Entrada] = []

    static func nuevas() -> ReservasGmail {
        ReservasGmail(sal: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString())
    }

    /// La misma cuenta escrita con otras mayúsculas es la misma cuenta.
    static func cuenta(_ correo: String) -> String {
        correo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func huella(cuenta: String, mensaje: String) -> String {
        let datos = Data("nuvex.gmail.reserva\u{0}\(sal)\u{0}\(Self.cuenta(cuenta))\u{0}\(mensaje)".utf8)
        return SHA256.hash(data: datos).map { String(format: "%02x", $0) }.joined()
    }

    func contiene(cuenta: String, mensaje: String, ahora: Date = Date()) -> Bool {
        let buscada = huella(cuenta: cuenta, mensaje: mensaje)
        return entradas.contains { $0.huella == buscada && ahora.timeIntervalSince($0.fecha) < Self.vigencia }
    }

    mutating func reservar(cuenta: String, mensaje: String, ahora: Date = Date()) {
        let nueva = huella(cuenta: cuenta, mensaje: mensaje)
        entradas.removeAll { $0.huella == nueva || ahora.timeIntervalSince($0.fecha) >= Self.vigencia }
        entradas.append(Entrada(huella: nueva, fecha: ahora))
        if entradas.count > Self.maximo { entradas.removeFirst(entradas.count - Self.maximo) }
    }

    /// Un bloque sin sal o con huellas que no son SHA-256 no sirve para
    /// reconocer nada: se trata como ausente y se reemplaza en la siguiente reserva.
    var valida: Bool {
        !sal.isEmpty && entradas.allSatisfy { $0.huella.count == 64 && $0.huella.allSatisfy(\.isHexDigit) }
    }
}

/// Una entrada de `codigoServidor` que no se puede leer se descarta sola.
private struct EntradaTolerante: Decodable {
    let valor: CodigoObservado?
    init(from decoder: Decoder) throws { valor = try? CodigoObservado(from: decoder) }
}

extension AjustesApp: Codable {
    private enum Claves: String, CodingKey {
        case version, correo, politicaAsistentes, bloqueadasParaAsistentes, avisarAccionesAsistentes
        case capacidadesAutorizadas, autorizacionRevocada
        case enviarCorreoPapelera, codigoServidor, reservasGmail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Claves.self)
        correo = try c.decodeIfPresent([String: ConfigCorreo].self, forKey: .correo) ?? [:]
        // Se lee entrada por entrada: una ilegible se vuelve a aprender al
        // conectar sin perder las decisiones guardadas de otras conexiones.
        codigoServidor = ((try? c.decodeIfPresent([String: EntradaTolerante].self, forKey: .codigoServidor)) ?? nil)?
            .compactMapValues(\.valor) ?? [:]
        enviarCorreoPapelera = try c.decodeIfPresent(Bool.self, forKey: .enviarCorreoPapelera) ?? false
        politicaAsistentes = (try? c.decodeIfPresent(PoliticaAsistentes.self, forKey: .politicaAsistentes)) ?? .preguntar
        bloqueadasParaAsistentes = try c.decodeIfPresent(Set<String>.self, forKey: .bloqueadasParaAsistentes) ?? []
        avisarAccionesAsistentes = try c.decodeIfPresent(Bool.self, forKey: .avisarAccionesAsistentes) ?? false
        capacidadesAutorizadas = try c.decodeIfPresent(Set<String>.self, forKey: .capacidadesAutorizadas) ?? []
        autorizacionRevocada = try c.decodeIfPresent(Bool.self, forKey: .autorizacionRevocada) ?? false
        // Un bloque ilegible no impide leer los demás ajustes: solo se pierde
        // la protección de los correos ya usados, que se rehace al reservar.
        reservasGmail = ((try? c.decodeIfPresent(ReservasGmail.self, forKey: .reservasGmail)) ?? nil)
            .flatMap { $0.valida ? $0 : nil }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Claves.self)
        try c.encode(AjustesApp.versionActual, forKey: .version)
        try c.encode(correo, forKey: .correo)
        try c.encode(enviarCorreoPapelera, forKey: .enviarCorreoPapelera)
        try c.encode(codigoServidor, forKey: .codigoServidor)
        try c.encode(politicaAsistentes, forKey: .politicaAsistentes)
        try c.encode(bloqueadasParaAsistentes.sorted(), forKey: .bloqueadasParaAsistentes)
        try c.encode(avisarAccionesAsistentes, forKey: .avisarAccionesAsistentes)
        try c.encode(capacidadesAutorizadas.sorted(), forKey: .capacidadesAutorizadas)
        try c.encode(autorizacionRevocada, forKey: .autorizacionRevocada)
        try c.encodeIfPresent(reservasGmail, forKey: .reservasGmail)
    }
}

// MARK: - Lectura y escritura sin perder datos

/// Lee y escribe ajustes.json conservando las claves que esta versión no
/// conoce, para que volver a una versión anterior no borre datos nuevos.
enum ArchivoAjustes {
    struct Lectura {
        var ajustes: AjustesApp
        /// Contenido original completo, incluidas las claves desconocidas.
        var crudo: [String: Any]
        var versionArchivo: Int
        var esMasNuevo: Bool { versionArchivo > AjustesApp.versionActual }
    }

    /// Pasos de migración: el de la clave N lleva un archivo de la versión N-1
    /// a la N. Deben ser idempotentes.
    static let migraciones: [Int: @Sendable ([String: Any]) -> [String: Any]] = [
        // La versión 2 cambia el valor seguro para instalaciones nuevas. Los
        // archivos existentes conservan su política explícita sin alterarla.
        2: { $0 },
        3: { $0 },
    ]

    static func leer(_ datos: Data?) throws -> Lectura {
        guard let datos else {
            return Lectura(ajustes: AjustesApp(), crudo: [:], versionArchivo: AjustesApp.versionActual)
        }
        guard !datos.isEmpty, var crudo = try JSONSerialization.jsonObject(with: datos) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let version: Int
        if let valor = crudo["version"] {
            guard let entero = valor as? Int, entero >= 1,
                  CFGetTypeID(valor as CFTypeRef) != CFBooleanGetTypeID() else {
                throw CocoaError(.fileReadCorruptFile)
            }
            version = entero
        } else { version = 1 }
        if version < AjustesApp.versionActual {
            for paso in (version + 1)...AjustesApp.versionActual {
                if let migrar = migraciones[paso] { crudo = migrar(crudo) }
            }
        }
        let conocido = try JSONSerialization.data(withJSONObject: crudo)
        let ajustes = try JSONDecoder().decode(AjustesApp.self, from: conocido)
        return Lectura(ajustes: ajustes, crudo: crudo, versionArchivo: version)
    }

    static func escribir(_ ajustes: AjustesApp, sobre crudo: [String: Any]) throws -> Data {
        let conocido = try JSONEncoder().encode(ajustes)
        guard let nuevo = try JSONSerialization.jsonObject(with: conocido) as? [String: Any] else {
            throw CocoaError(.fileWriteUnknown)
        }
        let combinado = crudo.merging(nuevo) { _, actual in actual }
        return try JSONSerialization.data(withJSONObject: combinado, options: [.prettyPrinted, .sortedKeys])
    }

    /// Bloqueo entre instancias de Nuvex (`flock` sobre `.ajustes.lock`, junto
    /// al archivo). Un cambio tarda milisegundos: se espera como mucho medio
    /// segundo para no detener la interfaz. No es reentrante.
    static func conBloqueo<T>(_ url: URL, _ cuerpo: () throws -> T) throws -> T {
        let carpeta = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(carpeta.appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent).lock").path,
                      O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(fd) }
        var intentos = 0
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, intentos < 50 else { throw CocoaError(.fileLocking) }
            intentos += 1
            usleep(10_000)
        }
        defer { flock(fd, LOCK_UN) }
        return try cuerpo()
    }

    /// Escritura atómica con permisos privados (carpeta 0700, archivo 0600).
    static func guardarAtomico(_ datos: Data, en url: URL) throws {
        let carpeta = url.deletingLastPathComponent()
        let archivos = FileManager.default
        try archivos.createDirectory(at: carpeta, withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: 0o700])
        try archivos.setAttributes([.posixPermissions: 0o700], ofItemAtPath: carpeta.path)
        let temporal = carpeta.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard archivos.createFile(atPath: temporal.path, contents: datos,
                                  attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            if archivos.fileExists(atPath: url.path) {
                _ = try archivos.replaceItemAt(url, withItemAt: temporal, options: [.usingNewMetadataOnly])
            } else {
                try archivos.moveItem(at: temporal, to: url)
            }
        } catch {
            try? archivos.removeItem(at: temporal)
            throw error
        }
    }
}

// MARK: - Almacén

@MainActor
final class Preferencias: ObservableObject {
    static let shared: Preferencias = {
        if ModoDemostracion.activo {
            return Preferencias(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("nuvex-muestra-\(UUID().uuidString)/ajustes.json"))
        }
        return Preferencias()
    }()

    nonisolated static let directorio = URL(fileURLWithPath: Paths.userHome + "/Library/Application Support/Nuvex",
                                            isDirectory: true)
    nonisolated static var archivo: URL { directorio.appendingPathComponent("ajustes.json") }

    @Published private(set) var ajustes = AjustesApp()
    /// Mensaje cuando los ajustes los guardó una versión más nueva: no se escriben.
    @Published private(set) var soloLectura: String?
    private var crudo: [String: Any] = [:]
    private let url: URL

    init(url: URL = Preferencias.archivo) {
        self.url = url
        cargar()
    }

    func cargar() {
        do {
            let datos: Data?
            do { datos = try Data(contentsOf: url) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { datos = nil }
            let lectura = try ArchivoAjustes.leer(datos)
            ajustes = lectura.ajustes
            crudo = lectura.crudo
            soloLectura = lectura.esMasNuevo
                ? "Estos ajustes los guardó una versión más nueva de Nuvex. Actualiza Nuvex para cambiarlos."
                : nil
        } catch {
            Log.escribir("ajustes.json no se pudo leer: \(error.localizedDescription)")
            soloLectura = "Nuvex no pudo leer sus ajustes y no guardará cambios para no perder los actuales. Reinicia Nuvex; si sigue pasando, abre el registro desde General › Diagnóstico."
        }
    }

    /// Aplica un cambio y lo guarda. Devuelve false si no se pudo guardar.
    @discardableResult
    func modificar(_ cambio: (inout AjustesApp) -> Void) -> Bool {
        guard soloLectura == nil else { return false }
        var nuevos = ajustes
        cambio(&nuevos)
        guard nuevos != ajustes else { return true }
        do {
            try ArchivoAjustes.conBloqueo(url) {
                // Otra instancia pudo reservar correos de Gmail entretanto:
                // sus reservas no se pierden al guardar otro cambio. Si el
                // archivo ya no se puede leer, o lo guardó una versión más
                // nueva, no se escribe encima.
                let vigente = try lecturaEnDisco()
                if let reservas = vigente?.ajustes.reservasGmail { nuevos.reservasGmail = reservas }
                try ArchivoAjustes.guardarAtomico(try ArchivoAjustes.escribir(nuevos, sobre: crudo), en: url)
            }
            ajustes = nuevos
            return true
        } catch {
            Log.escribir("no se guardaron los ajustes: \(error.localizedDescription)")
            return false
        }
    }

    enum ReservaCorreo: Equatable {
        case reservada
        /// Otra instancia ya usó ese correo.
        case yaReservada
        /// No se pudo guardar: solo protege la memoria de esta instancia.
        case noGuardada
    }

    /// Comprueba y guarda la reserva de un correo de Gmail en una sola
    /// operación bajo el bloqueo entre instancias, sobre lo que hay en disco:
    /// dos copias de Nuvex no pueden usar el mismo código.
    func reservarCorreoGmail(cuenta: String, mensaje: String, ahora: Date = Date()) -> ReservaCorreo {
        guard soloLectura == nil else { return .noGuardada }
        do {
            return try ArchivoAjustes.conBloqueo(url) {
                // Solo cambia la reserva: el resto se escribe tal como está en
                // el archivo, aunque otra instancia lo cambiara después de que
                // esta lo cargara.
                let vigente = try lecturaEnDisco()
                let enDisco = vigente?.ajustes.reservasGmail
                if let enDisco, enDisco.contiene(cuenta: cuenta, mensaje: mensaje, ahora: ahora) {
                    ajustes.reservasGmail = enDisco
                    return .yaReservada
                }
                var reservas = enDisco ?? .nuevas()
                reservas.reservar(cuenta: cuenta, mensaje: mensaje, ahora: ahora)
                var base = vigente?.ajustes ?? ajustes
                base.reservasGmail = reservas
                try ArchivoAjustes.guardarAtomico(try ArchivoAjustes.escribir(base, sobre: vigente?.crudo ?? crudo), en: url)
                ajustes.reservasGmail = reservas
                return .reservada
            }
        } catch {
            Log.escribir("no se guardó la reserva del correo: \(error.localizedDescription)")
            return .noGuardada
        }
    }

    /// El archivo tal como está ahora, o nil si no existe. Lanza si no se
    /// puede leer o si lo guardó una versión más nueva: no se escribe sobre él.
    private func lecturaEnDisco() throws -> ArchivoAjustes.Lectura? {
        let datos: Data
        do { datos = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let lectura = try ArchivoAjustes.leer(datos)
        guard !lectura.esMasNuevo else { throw CocoaError(.fileWriteNoPermission) }
        return lectura
    }

    /// El lector se asocia únicamente a perfiles ya persistidos.
    @discardableResult
    func modificarCorreo(de id: String, perfilGuardado: Bool,
                         _ cambio: (inout ConfigCorreo?) -> Void) -> Bool {
        guard perfilGuardado else { return false }
        return modificar { cambio(&$0.correo[id]) }
    }

    /// Borra lo asociado a una conexión eliminada.
    func olvidarConexion(_ id: String) {
        modificar {
            $0.correo.removeValue(forKey: id)
            $0.codigoServidor.removeValue(forKey: id)
            $0.bloqueadasParaAsistentes.remove(id)
        }
    }
}
