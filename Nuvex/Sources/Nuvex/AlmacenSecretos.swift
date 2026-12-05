import CryptoKit
import Foundation
import LocalAuthentication
import Security

// MARK: - Punto de acceso a los secretos

/// Punto por el que Nuvex lee y guarda sus secretos, con la misma forma que
/// las funciones del Llavero (consultas y códigos `OSStatus`). Las contraseñas
/// genéricas de servicio `nuvex.*` van al almacén cifrado; el resto llega sin
/// cambios a `LlaveroBase`.
///
/// Sin firma de Apple, macOS asocia cada entrada del Llavero a la huella de la
/// compilación que la creó, y tras cada actualización pide permiso de nuevo por
/// cada entrada. Con el almacén, el Llavero guarda una sola: la clave maestra.
enum LlaveroSistema {
    static func copiar(_ consulta: [String: Any], _ resultado: inout CFTypeRef?) -> OSStatus {
        guard let clave = AlmacenSecretos.clave(de: consulta) else { return LlaveroBase.copiar(consulta, &resultado) }
        return AlmacenSecretos.compartido.copiar(clave, consulta: consulta, &resultado)
    }

    static func agregar(_ elemento: [String: Any]) -> OSStatus {
        guard let clave = AlmacenSecretos.clave(de: elemento) else { return LlaveroBase.agregar(elemento) }
        return AlmacenSecretos.compartido.agregar(clave, elemento: elemento)
    }

    static func actualizar(_ consulta: [String: Any], _ cambios: [String: Any]) -> OSStatus {
        guard let clave = AlmacenSecretos.clave(de: consulta) else { return LlaveroBase.actualizar(consulta, cambios) }
        // Como en el Llavero, el contexto de autorización viaja en la consulta.
        return AlmacenSecretos.compartido.actualizar(clave, cambios: cambios,
                                                     contexto: consulta[kSecUseAuthenticationContext as String] as? LAContext)
    }

    static func borrar(_ consulta: [String: Any]) -> OSStatus {
        guard let clave = AlmacenSecretos.clave(de: consulta) else { return LlaveroBase.borrar(consulta) }
        return AlmacenSecretos.compartido.borrar(clave, consulta: consulta)
    }

    /// 0 si hay una contraseña guardada, 44 si no la hay, otro código si no se
    /// pudo comprobar. Nunca lee el secreto ni pide autorización: el índice del
    /// almacén está en claro.
    static func estadoSinLeer(servicio: String, cuenta: String, entorno: [String: String]) -> Int32 {
        guard AlmacenSecretos.gestiona(servicio) else {
            return LlaveroBase.estadoSinLeer(servicio: servicio, cuenta: cuenta, entorno: entorno)
        }
        return AlmacenSecretos.compartido.estadoSinLeer(.init(servicio: servicio, cuenta: cuenta), entorno: entorno)
    }
}

// MARK: - Almacén cifrado

/// Archivo `secretos.json` (0600, escritura atómica) junto a los perfiles.
/// Cada secreto va cifrado con AES-GCM y una clave maestra de 256 bits que vive
/// en el Llavero; el índice (servicio, cuenta y nombre visible) queda en claro
/// para saber qué hay guardado sin pedir permisos.
///
/// Reglas que protegen los datos de la persona:
/// - La clave se crea solo al guardar un secreto o al copiar uno del Llavero,
///   nunca al arrancar, y nunca si ya existe un almacén con secretos: un
///   almacén que no se puede descifrar no se sobrescribe ni se regenera.
/// - Un archivo ilegible o de un formato posterior bloquea lecturas y
///   escrituras con `errSecDecode` en lugar de empezar de cero.
/// - Los secretos de Nuvex 3.x se copian al almacén la primera vez que se
///   leen, y los originales se conservan. Lo que se borra en el almacén queda
///   como retirado para que una copia antigua del Llavero no reaparezca.
final class AlmacenSecretos: @unchecked Sendable {
    static let compartido = AlmacenSecretos()

    struct Clave: Codable, Hashable, Sendable {
        let servicio: String
        let cuenta: String
    }

    /// Entrada del Llavero con la clave maestra. Su servicio no tiene la forma
    /// `nuvex.<conexión>`, así que nunca coincide con una conexión.
    static let servicioClaveMaestra = "nuvex-almacen"
    static let cuentaClaveMaestra = "clave-maestra"
    static let formato = 1

    private struct Elemento: Codable {
        let servicio: String
        let cuenta: String
        var etiqueta: String?
        /// Nonce, texto cifrado y etiqueta de AES-GCM, en base64.
        var sellado: String
    }

    struct FalloLlavero: Error { let estado: OSStatus }

    private struct Archivo: Codable {
        var formato: Int
        var elementos: [Elemento]
        var retirados: [Clave]
        /// HMAC de la clave maestra que cifra el almacén. Una instancia que
        /// conserva en memoria una clave anterior (porque otra apartó el
        /// almacén y lo creó de nuevo) no escribe con ella.
        var huella: String?
    }

    private enum Lectura {
        case ausente
        case valido(Archivo)
        case ilegible
    }

    /// Serializa la lectura y la creación de la clave maestra: dos hilos nunca
    /// crean dos claves distintas.
    private let cerrojoClave = NSLock()
    private var claveMaestra: SymmetricKey?
    private let rutaFija: URL?

    init(ruta: URL? = nil) { rutaFija = ruta }

    /// Se publica en el hilo principal cuando la clave queda disponible o se
    /// aparta el almacén, venga de donde venga: la interfaz vuelve a consultar.
    static let cambioDisponibilidad = Notification.Name("NuvexAlmacenDisponibilidad")

    private func avisarCambio() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.cambioDisponibilidad, object: nil) }
    }

    var ruta: URL {
        rutaFija ?? URL(fileURLWithPath: EntornoNuvex.hogar + "/.config/nuvex/secretos.json")
    }

    static func gestiona(_ servicio: String) -> Bool { servicio.hasPrefix("nuvex.") }

    /// Clave de una consulta que corresponde al almacén, o nil si la consulta
    /// debe llegar al Llavero tal cual.
    static func clave(de consulta: [String: Any]) -> Clave? {
        guard (consulta[kSecClass as String] as? String) == (kSecClassGenericPassword as String),
              let servicio = consulta[kSecAttrService as String] as? String, gestiona(servicio),
              let cuenta = consulta[kSecAttrAccount as String] as? String else { return nil }
        return Clave(servicio: servicio, cuenta: cuenta)
    }

    // MARK: Operaciones

    func copiar(_ clave: Clave, consulta: [String: Any], _ resultado: inout CFTypeRef?) -> OSStatus {
        let quiereDatos = consulta[kSecReturnData as String] as? Bool == true
        let contexto = consulta[kSecUseAuthenticationContext as String] as? LAContext
        let lectura = leer()
        switch lectura {
        case .ilegible:
            return errSecDecode
        case .valido(let archivo) where archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }):
            guard quiereDatos else { return errSecSuccess }
            let elemento = archivo.elementos.first { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }!
            for intento in 0..<2 {
                switch obtenerClave(contexto: contexto, crear: false) {
                case .failure(let fallo): return fallo.estado
                case .success(let maestra):
                    if let datos = abrir(elemento.sellado, clave: clave, maestra: maestra) {
                        resultado = datos as CFData
                        return errSecSuccess
                    }
                    // La clave en memoria puede ser anterior a un almacén
                    // creado de nuevo por otra instancia: se lee otra vez.
                    guard intento == 0, olvidarClave(si: maestra) else { return errSecDecode }
                }
            }
            return errSecDecode
        case .valido(let archivo) where archivo.retirados.contains(clave):
            return errSecItemNotFound
        case .ausente, .valido:
            break
        }
        // Todavía en el Llavero de Nuvex 3.x: se lee allí y se copia al almacén
        // con su nombre visible. Quien consulta recibe solo lo que pidió.
        guard quiereDatos else { return LlaveroBase.copiar(consulta, &resultado) }
        let (estado, datos, etiqueta) = leerOriginal(consulta)
        guard estado == errSecSuccess, let datos else { return estado }
        _ = migrar(clave, datos: datos, etiqueta: etiqueta, contexto: contexto)
        resultado = datos as CFData
        return errSecSuccess
    }

    func agregar(_ clave: Clave, elemento: [String: Any]) -> OSStatus {
        guard let datos = elemento[kSecValueData as String] as? Data else { return errSecParam }
        switch leer() {
        case .ilegible: return errSecDecode
        case .valido(let archivo) where archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }):
            return errSecDuplicateItem
        case .ausente, .valido: break
        }
        let contexto = elemento[kSecUseAuthenticationContext as String] as? LAContext
        return conClaveVigente(contexto: contexto, crear: true) { maestra in
            guard let sellado = sellar(datos, clave: clave, maestra: maestra) else { return errSecDecode }
            return modificar(maestra: maestra, contexto: contexto) { archivo in
                guard !archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }) else {
                    return errSecDuplicateItem
                }
                archivo.elementos.append(Elemento(servicio: clave.servicio, cuenta: clave.cuenta,
                                                  etiqueta: elemento[kSecAttrLabel as String] as? String, sellado: sellado))
                archivo.retirados.removeAll { $0 == clave }
                return errSecSuccess
            }
        }
    }

    /// Solo actualiza lo que ya está en el almacén. Un secreto que sigue en el
    /// Llavero de 3.x responde «no encontrado»: quien guarda lo añade entonces
    /// al almacén sin leer el original.
    func actualizar(_ clave: Clave, cambios: [String: Any], contexto: LAContext? = nil) -> OSStatus {
        switch leer() {
        case .ilegible: return errSecDecode
        case .valido(let archivo) where archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }):
            break
        case .ausente, .valido:
            return errSecItemNotFound
        }
        let etiqueta = cambios[kSecAttrLabel as String] as? String
        let cambio: (String?) -> (inout Archivo) -> OSStatus = { sellado in
            { archivo in
                guard let indice = archivo.elementos.firstIndex(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }) else {
                    return errSecItemNotFound
                }
                if let sellado { archivo.elementos[indice].sellado = sellado }
                if let etiqueta { archivo.elementos[indice].etiqueta = etiqueta }
                return errSecSuccess
            }
        }
        guard let datos = cambios[kSecValueData as String] as? Data else { return modificar(cambio(nil)) }
        let contexto = contexto ?? cambios[kSecUseAuthenticationContext as String] as? LAContext
        return conClaveVigente(contexto: contexto, crear: false) { maestra in
            guard let sellado = sellar(datos, clave: clave, maestra: maestra) else { return errSecDecode }
            return modificar(maestra: maestra, contexto: contexto, cambio(sellado))
        }
    }

    /// Retira el secreto del almacén y, si queda una copia de 3.x, intenta
    /// borrarla también: quien elimina una conexión espera que su contraseña
    /// desaparezca del Mac.
    func borrar(_ clave: Clave, consulta: [String: Any]) -> OSStatus {
        if case .ilegible = leer() { return errSecDecode }
        var estaba = false
        let escrito = modificar { archivo in
            let antes = archivo.elementos.count
            archivo.elementos.removeAll { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }
            estaba = archivo.elementos.count != antes
            if !archivo.retirados.contains(clave) { archivo.retirados.append(clave) }
            return errSecSuccess
        }
        guard escrito == errSecSuccess else { return escrito }
        // Lo retirado queda anotado aunque falle el borrado del original: se
        // informa el fallo para poder reintentar la limpieza del Llavero.
        let original = LlaveroBase.borrar(consulta)
        if original == errSecItemNotFound { return estaba ? errSecSuccess : errSecItemNotFound }
        return original
    }

    func estadoSinLeer(_ clave: Clave, entorno: [String: String]) -> Int32 {
        switch leer() {
        case .ilegible:
            return Int32(errSecDecode)
        case .valido(let archivo) where archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }):
            return 0
        case .valido(let archivo) where archivo.retirados.contains(clave):
            return 44
        case .ausente, .valido:
            return LlaveroBase.estadoSinLeer(servicio: clave.servicio, cuenta: clave.cuenta, entorno: entorno)
        }
    }

    // MARK: Estado para la interfaz

    /// Desbloquea la clave maestra con una única autorización de macOS. Tras
    /// actualizar Nuvex, esta es la única entrada del Llavero que vuelve a
    /// pedir permiso. Sin almacén no hay nada que desbloquear.
    func desbloquear(contexto: LAContext? = nil) -> OSStatus {
        switch leer() {
        case .ilegible: return errSecDecode
        case .ausente: return errSecSuccess
        case .valido(let archivo) where archivo.elementos.isEmpty: return errSecSuccess
        case .valido:
            switch obtenerClave(contexto: contexto, crear: false) {
            case .success: return errSecSuccess
            case .failure(let fallo): return fallo.estado
            }
        }
    }

    /// Hay secretos cifrados y la clave no está en memoria ni se puede leer
    /// sin pedir permiso: hace falta que la persona lo autorice (Permitir…).
    var requierePermiso: Bool {
        guard case .valido(let archivo) = leer(), !archivo.elementos.isEmpty else { return false }
        if case .failure(let fallo) = obtenerClave(contexto: sinInteraccion(), crear: false) {
            return fallo.estado == errSecInteractionNotAllowed || fallo.estado == errSecAuthFailed
        }
        return false
    }

    /// Copia al almacén un secreto que sigue en el Llavero de 3.x. Es
    /// idempotente: lo ya copiado o retirado no se vuelve a leer.
    func migrar(_ clave: Clave, contexto: LAContext? = nil) -> OSStatus {
        switch leer() {
        case .ilegible: return errSecDecode
        case .valido(let archivo) where archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta })
                                        || archivo.retirados.contains(clave):
            return errSecSuccess
        case .ausente, .valido: break
        }
        var consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: clave.servicio, kSecAttrAccount as String: clave.cuenta,
                                       kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        if let contexto { consulta[kSecUseAuthenticationContext as String] = contexto }
        let (estado, datos, etiqueta) = leerOriginal(consulta)
        guard estado == errSecSuccess, let datos else { return estado }
        return migrar(clave, datos: datos, etiqueta: etiqueta, contexto: contexto)
    }

    /// Aparta un almacén que no se puede abrir, sin borrarlo, para que la
    /// persona pueda volver a guardar sus contraseñas. Solo tras confirmarlo:
    /// los secretos apartados ya no se usan. Devuelve la ruta apartada.
    func apartarIlegible(ahora: Date = Date()) -> URL? {
        let comprobado = try? Data(contentsOf: ruta)
        guard comprobado != nil, ilegible else { return nil }
        // Mismo orden que el resto: primero la clave, después el archivo.
        if Thread.isMainThread {
            guard cerrojoClave.try() else { return nil }
        } else {
            cerrojoClave.lock()
        }
        defer { cerrojoClave.unlock() }
        return conBloqueoArchivo { () -> URL? in
            // Solo se aparta el archivo que se comprobó, no uno escrito después.
            guard (try? Data(contentsOf: ruta)) == comprobado else { return nil }
            let formato = DateFormatter()
            formato.locale = Locale(identifier: "en_US_POSIX")
            formato.dateFormat = "yyyy-MM-dd_HHmmss"
            let destino = ruta.deletingLastPathComponent()
                .appendingPathComponent("secretos-ilegible-\(formato.string(from: ahora)).json")
            guard !FileManager.default.fileExists(atPath: destino.path), rename(ruta.path, destino.path) == 0 else { return nil }
            claveMaestra = nil
            avisarCambio()
            return destino
        } ?? nil
    }

    /// Solo esta entrada está dañada: el almacén se lee, la clave le
    /// corresponde y abre el archivo, pero no esta entrada. Reescribirla o
    /// borrarla no toca las demás. Nunca pide permiso: si la clave no está
    /// disponible sin diálogos, no se puede afirmar y responde false.
    func entradaDanada(_ clave: Clave) -> Bool {
        guard case .valido(let archivo) = leer(),
              let elemento = archivo.elementos.first(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta })
        else { return false }
        for intento in 0..<2 {
            guard case .success(let maestra) = obtenerClave(contexto: sinInteraccion(), crear: false) else { return false }
            if abrir(elemento.sellado, clave: clave, maestra: maestra) != nil { return false }
            // Como al leer: la clave en memoria puede ser de un almacén que
            // otra instancia creó de nuevo. Se confirma con la del Llavero.
            guard intento == 0, olvidarClave(si: maestra) else { return true }
        }
        return true
    }

    /// Borra la entrada solo si, bajo el bloqueo del archivo, sigue dañada:
    /// la clave del almacén no la abre o lo que contiene no es `valido`. Si
    /// otra instancia la sustituyó por una sana mientras la persona
    /// confirmaba, no se toca y responde `errSecDuplicateItem`. Sin
    /// interacción: si falta la clave, no borra.
    func borrarSiDanada(_ clave: Clave, valido: (Data) -> Bool = { _ in true }) -> OSStatus {
        guard case .success(let maestra) = obtenerClave(contexto: sinInteraccion(), crear: false) else {
            return errSecInteractionNotAllowed
        }
        let estado = modificar(maestra: maestra, contexto: sinInteraccion()) { archivo in
            guard let elemento = archivo.elementos.first(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta })
            else { return errSecItemNotFound }
            if let datos = abrir(elemento.sellado, clave: clave, maestra: maestra), valido(datos) {
                return errSecDuplicateItem
            }
            archivo.elementos.removeAll { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta }
            if !archivo.retirados.contains(clave) { archivo.retirados.append(clave) }
            return errSecSuccess
        }
        guard estado == errSecSuccess else { return estado == Self.claveObsoleta ? errSecDecode : estado }
        // Como al borrar: una copia de 3.x que quede tampoco debe volver.
        _ = LlaveroBase.borrar([kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: clave.servicio, kSecAttrAccount as String: clave.cuenta])
        return errSecSuccess
    }

    /// El almacén existe y no se puede leer o descifrar con la clave actual.
    var ilegible: Bool {
        switch leer() {
        case .ilegible: return true
        case .ausente: return false
        case .valido(let archivo):
            guard !archivo.elementos.isEmpty else { return false }
            if case .failure(let fallo) = obtenerClave(contexto: sinInteraccion(), crear: false) {
                return fallo.estado == errSecDecode
            }
            return false
        }
    }

    private func sinInteraccion() -> LAContext {
        let contexto = LAContext()
        contexto.interactionNotAllowed = true
        return contexto
    }

    /// Nombre visible guardado, para comprobarlo en pruebas.
    func etiqueta(servicio: String, cuenta: String) -> String? {
        guard case .valido(let archivo) = leer() else { return nil }
        return archivo.elementos.first { $0.servicio == servicio && $0.cuenta == cuenta }?.etiqueta
    }

    /// Olvida la clave en memoria; la siguiente operación la vuelve a leer.
    func olvidarClaveEnMemoria() {
        cerrojoClave.lock(); defer { cerrojoClave.unlock() }
        claveMaestra = nil
    }

    /// Datos y nombre visible de la entrada de 3.x, con el mismo contexto.
    private func leerOriginal(_ consulta: [String: Any]) -> (OSStatus, Data?, String?) {
        var completa = consulta
        completa[kSecReturnData as String] = true
        completa[kSecReturnAttributes as String] = true
        var original: CFTypeRef?
        let estado = LlaveroBase.copiar(completa, &original)
        guard estado == errSecSuccess else { return (estado, nil, nil) }
        if let atributos = original as? [String: Any] {
            return (estado, atributos[kSecValueData as String] as? Data, atributos[kSecAttrLabel as String] as? String)
        }
        return (estado, original as? Data, nil)
    }

    // MARK: Clave maestra

    /// El hilo principal nunca espera un diálogo de macOS ni a otro hilo que
    /// lo esté esperando: sin la clave en memoria, lo intenta sin interacción
    /// y, si hace falta permiso, responde `errSecInteractionNotAllowed`.
    private func obtenerClave(contexto: LAContext?, crear: Bool) -> Result<SymmetricKey, FalloLlavero> {
        let enPrincipal = Thread.isMainThread
        if enPrincipal {
            guard cerrojoClave.try() else { return .failure(FalloLlavero(estado: errSecInteractionNotAllowed)) }
        } else if contexto?.interactionNotAllowed == true {
            // Una operación silenciosa no espera a otra que aguarda a la
            // persona (un diálogo de macOS abierto): responde que falta permiso.
            while !cerrojoClave.lock(before: Date().addingTimeInterval(0.05)) {
                if PuertaInteraccionLlavero.compartida.hayInteractiva {
                    return .failure(FalloLlavero(estado: errSecInteractionNotAllowed))
                }
            }
        } else {
            cerrojoClave.lock()
        }
        defer { cerrojoClave.unlock() }
        if let claveMaestra { return .success(claveMaestra) }
        var consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: Self.servicioClaveMaestra,
                                       kSecAttrAccount as String: Self.cuentaClaveMaestra,
                                       kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        if let contexto = enPrincipal ? sinInteraccion() : contexto {
            consulta[kSecUseAuthenticationContext as String] = contexto
        }
        let leida = leerClave(consulta)
        if case .failure(let fallo) = leida, fallo.estado == errSecItemNotFound {
            // Sigue abajo: quizá haya que crearla.
        } else {
            if case .success(let clave) = leida { claveMaestra = clave; avisarCambio() }
            return leida
        }
        // Sin clave solo se crea una si no hay secretos cifrados que dependan
        // de otra: nunca se deja inservible un almacén existente. Si los hay,
        // falta la clave, no la contraseña: se informa como almacén ilegible.
        // La comprobación y el alta van bajo el bloqueo del archivo, así otra
        // instancia no guarda un secreto con otra clave entre ambas.
        let creada = conBloqueoArchivo { () -> Result<SymmetricKey, FalloLlavero> in
            // Otra instancia o proceso pudo crearla mientras se esperaba.
            let otra = leerClave(consulta)
            if case .failure(let fallo) = otra, fallo.estado == errSecItemNotFound {} else { return otra }
            switch leerArchivo() {
            case .ilegible: return .failure(FalloLlavero(estado: errSecDecode))
            case .valido(let archivo) where !archivo.elementos.isEmpty: return .failure(FalloLlavero(estado: errSecDecode))
            case .ausente, .valido: break
            }
            guard crear else { return .failure(FalloLlavero(estado: errSecItemNotFound)) }
            // Con el mismo contexto: crear la clave en una operación
            // silenciosa también es silencioso.
            return crearClave(contexto: consulta[kSecUseAuthenticationContext as String] as? LAContext)
        }
        guard let creada else { return .failure(FalloLlavero(estado: errSecIO)) }
        if case .success(let clave) = creada { claveMaestra = clave; avisarCambio() }
        return creada
    }

    /// Lee la clave del Llavero y comprueba que corresponde a este almacén:
    /// una clave que no abre ninguno de los secretos guardados no se usa ni
    /// para leer ni para escribir.
    private func leerClave(_ consulta: [String: Any]) -> Result<SymmetricKey, FalloLlavero> {
        var dato: CFTypeRef?
        let estado = LlaveroBase.copiar(consulta, &dato)
        guard estado == errSecSuccess else { return .failure(FalloLlavero(estado: estado)) }
        guard let datos = dato as? Data, datos.count == 32 else { return .failure(FalloLlavero(estado: errSecDecode)) }
        let clave = SymmetricKey(data: datos)
        if case .valido(let archivo) = leerArchivo(), !archivo.elementos.isEmpty, !corresponde(clave, a: archivo) {
            return .failure(FalloLlavero(estado: errSecDecode))
        }
        return .success(clave)
    }

    private func crearClave(contexto: LAContext?) -> Result<SymmetricKey, FalloLlavero> {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return .failure(FalloLlavero(estado: errSecAllocate))
        }
        let datos = Data(bytes)
        var alta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: Self.servicioClaveMaestra,
                                   kSecAttrAccount as String: Self.cuentaClaveMaestra,
                                   kSecAttrLabel as String: "Nuvex: clave de las contraseñas guardadas",
                                   kSecValueData as String: datos]
        if let contexto { alta[kSecUseAuthenticationContext as String] = contexto }
        let agregado = LlaveroBase.agregar(alta)
        guard agregado == errSecSuccess else { return .failure(FalloLlavero(estado: agregado)) }
        return .success(SymmetricKey(data: datos))
    }

    private func migrar(_ clave: Clave, datos: Data, etiqueta: String?, contexto: LAContext?) -> OSStatus {
        conClaveVigente(contexto: contexto, crear: true) { maestra in
            guard let sellado = sellar(datos, clave: clave, maestra: maestra) else { return errSecDecode }
            // Se comprueba la copia antes de darla por buena.
            guard abrir(sellado, clave: clave, maestra: maestra) == datos else { return errSecDecode }
            return modificar(maestra: maestra, contexto: contexto) { archivo in
                if archivo.elementos.contains(where: { $0.servicio == clave.servicio && $0.cuenta == clave.cuenta })
                    || archivo.retirados.contains(clave) {
                    return errSecSuccess
                }
                archivo.elementos.append(Elemento(servicio: clave.servicio, cuenta: clave.cuenta, etiqueta: etiqueta, sellado: sellado))
                return errSecSuccess
            }
        }
    }

    /// Código interno: la clave usada no es la del almacén. Nunca sale de
    /// esta clase; `conClaveVigente` lo convierte en `errSecDecode`.
    private static let claveObsoleta: OSStatus = -1_000_001

    /// Ejecuta una escritura cifrada con la clave maestra. Si el almacén se
    /// creó de nuevo con otra clave, olvida la de memoria y lo intenta una vez
    /// más con la del Llavero; un secreto nunca se cifra con una clave perdida.
    private func conClaveVigente(contexto: LAContext?, crear: Bool,
                                 _ escritura: (SymmetricKey) -> OSStatus) -> OSStatus {
        for intento in 0..<2 {
            let maestra: SymmetricKey
            switch obtenerClave(contexto: contexto, crear: crear) {
            case .failure(let fallo): return fallo.estado
            case .success(let valor): maestra = valor
            }
            let estado = escritura(maestra)
            guard estado == Self.claveObsoleta else { return estado }
            guard intento == 0, olvidarClave(si: maestra) else { return errSecDecode }
        }
        return errSecDecode
    }

    /// Olvida la clave en memoria solo si sigue siendo la indicada. Falso si
    /// en el hilo principal no se pudo tomar el cerrojo sin esperar.
    private func olvidarClave(si anterior: SymmetricKey) -> Bool {
        if Thread.isMainThread {
            guard cerrojoClave.try() else { return false }
        } else {
            cerrojoClave.lock()
        }
        defer { cerrojoClave.unlock() }
        if let claveMaestra, Self.huella(claveMaestra) == Self.huella(anterior) { self.claveMaestra = nil }
        return true
    }

    static func huella(_ maestra: SymmetricKey) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data("nuvex-almacen-huella".utf8), using: maestra)).base64EncodedString()
    }

    /// La clave corresponde al archivo: por su huella o, en archivos sin
    /// huella, porque abre alguno de sus secretos. Un almacén sin secretos
    /// admite cualquier clave, y la huella pasa a ser la nueva.
    private func corresponde(_ maestra: SymmetricKey, a archivo: Archivo) -> Bool {
        guard !archivo.elementos.isEmpty else { return true }
        if let huella = archivo.huella { return huella == Self.huella(maestra) }
        return archivo.elementos.contains {
            abrir($0.sellado, clave: Clave(servicio: $0.servicio, cuenta: $0.cuenta), maestra: maestra) != nil
        }
    }

    // MARK: Cifrado

    /// El servicio y la cuenta autentican el secreto: un sellado copiado a
    /// otra entrada del índice no se descifra.
    private func datosAsociados(_ clave: Clave) -> Data {
        Data("nuvex-almacen-\(Self.formato)\u{0}\(clave.servicio)\u{0}\(clave.cuenta)".utf8)
    }

    private func sellar(_ datos: Data, clave: Clave, maestra: SymmetricKey) -> String? {
        guard let caja = try? AES.GCM.seal(datos, using: maestra, authenticating: datosAsociados(clave)),
              let combinado = caja.combined else { return nil }
        return combinado.base64EncodedString()
    }

    private func abrir(_ sellado: String, clave: Clave, maestra: SymmetricKey) -> Data? {
        guard let combinado = Data(base64Encoded: sellado),
              let caja = try? AES.GCM.SealedBox(combined: combinado) else { return nil }
        return try? AES.GCM.open(caja, using: maestra, authenticating: datosAsociados(clave))
    }

    // MARK: Archivo

    /// Las escrituras son renombres atómicos: leer no necesita bloqueo.
    private func leer() -> Lectura { leerArchivo() }

    private func leerArchivo() -> Lectura {
        let gestor = FileManager.default
        guard gestor.fileExists(atPath: ruta.path) else { return .ausente }
        guard let datos = try? Data(contentsOf: ruta),
              let archivo = try? JSONDecoder().decode(Archivo.self, from: datos),
              archivo.formato == Self.formato else { return .ilegible }
        return .valido(archivo)
    }

    /// Lee, aplica el cambio y escribe bajo el bloqueo del archivo, que vale
    /// entre hilos, instancias y procesos: ningún cambio pisa a otro.
    ///
    /// Con `maestra`, la escritura guarda secretos cifrados con esa clave:
    /// antes de escribir se comprueba, bajo el mismo bloqueo, que es la del
    /// almacén. En un almacén sin secretos se comprueba además que es la del
    /// Llavero, por si otra instancia apartó el anterior y la clave cambió.
    private func modificar(maestra: SymmetricKey? = nil, contexto: LAContext? = nil, _ cambio: (inout Archivo) -> OSStatus) -> OSStatus {
        conBloqueoArchivo { () -> OSStatus in
            var archivo: Archivo
            switch leerArchivo() {
            case .ilegible: return errSecDecode
            case .ausente: archivo = Archivo(formato: Self.formato, elementos: [], retirados: [])
            case .valido(let actual): archivo = actual
            }
            if let maestra {
                guard corresponde(maestra, a: archivo) else { return Self.claveObsoleta }
                if archivo.elementos.isEmpty {
                    switch vigenciaEnLlavero(maestra, contexto: contexto) {
                    case .coincide: break
                    case .obsoleta: return Self.claveObsoleta
                    case .sinComprobar(let estado): return estado
                    }
                }
                archivo.huella = Self.huella(maestra)
            }
            let estado = cambio(&archivo)
            guard estado == errSecSuccess else { return estado }
            return escribir(archivo) ? errSecSuccess : errSecIO
        } ?? errSecIO
    }

    private enum Vigencia {
        case coincide
        case obsoleta
        case sinComprobar(OSStatus)
    }

    /// Compara la clave con la del Llavero, con el contexto de quien guarda
    /// (sin interacción en el hilo principal). Si no se puede comprobar, no se
    /// escribe: un secreto cifrado con una clave que ya no está en el Llavero
    /// se perdería.
    private func vigenciaEnLlavero(_ maestra: SymmetricKey, contexto: LAContext?) -> Vigencia {
        var consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: Self.servicioClaveMaestra,
                                       kSecAttrAccount as String: Self.cuentaClaveMaestra,
                                       kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        if let contexto = Thread.isMainThread ? sinInteraccion() : contexto {
            consulta[kSecUseAuthenticationContext as String] = contexto
        }
        var dato: CFTypeRef?
        let estado = LlaveroBase.copiar(consulta, &dato)
        if estado == errSecItemNotFound { return .obsoleta }
        guard estado == errSecSuccess else { return .sinComprobar(estado) }
        guard let datos = dato as? Data else { return .sinComprobar(errSecDecode) }
        return Self.huella(SymmetricKey(data: datos)) == Self.huella(maestra) ? .coincide : .obsoleta
    }

    /// `flock` sobre `.secretos.lock`, un archivo estable junto al almacén.
    /// No es reentrante: ninguna operación lo pide estando dentro de otra.
    private func conBloqueoArchivo<T>(_ cuerpo: () -> T) -> T? {
        let carpeta = ruta.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let fd = open(carpeta.appendingPathComponent(".secretos.lock").path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        if Thread.isMainThread {
            // En el hilo principal se espera como mucho medio segundo: un
            // cambio normal tarda milisegundos y la interfaz no se detiene.
            var intentos = 0
            while flock(fd, LOCK_EX | LOCK_NB) != 0 {
                guard errno == EWOULDBLOCK || errno == EINTR, intentos < 50 else { return nil }
                intentos += 1
                usleep(10_000)
            }
        } else {
            while flock(fd, LOCK_EX) != 0 {
                guard errno == EINTR else { return nil }
            }
        }
        defer { flock(fd, LOCK_UN) }
        return cuerpo()
    }

    private func escribir(_ archivo: Archivo) -> Bool {
        let codificador = JSONEncoder()
        codificador.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let datos = try? codificador.encode(archivo) else { return false }
        let carpeta = ruta.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return false }
        // Archivo temporal con permisos 0600 desde su creación, sincronizado y
        // renombrado sobre el anterior: nunca queda un almacén a medias.
        let temporal = carpeta.appendingPathComponent(".secretos-\(UUID().uuidString).tmp")
        let fd = open(temporal.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        let escrito = datos.withUnsafeBytes { bytes -> Bool in
            var desplazamiento = 0
            while desplazamiento < bytes.count {
                let n = write(fd, bytes.baseAddress! + desplazamiento, bytes.count - desplazamiento)
                if n <= 0 { return false }
                desplazamiento += n
            }
            return true
        }
        let sincronizado = fsync(fd) == 0
        close(fd)
        guard escrito, sincronizado, rename(temporal.path, ruta.path) == 0 else {
            unlink(temporal.path)
            return false
        }
        return true
    }
}
