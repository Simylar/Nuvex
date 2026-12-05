import Foundation
import LocalAuthentication
import Security

/// Comprobaciones del almacén cifrado de secretos. Corren en el entorno
/// aislado: el Llavero es el de memoria y los archivos viven en una carpeta
/// temporal, así que nada toca los secretos reales de la persona.
@main
struct AlmacenChecks {
    static func main() throws {
        guard case .aislado = EntornoNuvex.modo else {
            preconditionFailure("las pruebas deben compilar con -D NUVEX_PRUEBAS")
        }
        comprobarAltaYCifrado()
        comprobarSinClaveNoSeRegenera()
        comprobarAlmacenVacioConClaveSinComprobar()
        comprobarClaveIncorrecta()
        comprobarEntradaDanada()
        comprobarMigracionDesde3x()
        comprobarRetirados()
        comprobarArchivoIlegible()
        comprobarDatosAsociados()
        comprobarConcurrencia()
        comprobarEnrutado()
        comprobarAvisoDisponibilidad()
        comprobarPuertaInteraccion()
        comprobarSilenciosaConDialogoAbierto()
        comprobarMigracionSilenciosaCreaClaveSilenciosa()
        print("Almacén: cifrado, migración desde 3.x, retirados, archivo ilegible y concurrencia comprobados")
    }

    // MARK: Utilidades

    static let consultaClave: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: AlmacenSecretos.servicioClaveMaestra,
                                               kSecAttrAccount as String: AlmacenSecretos.cuentaClaveMaestra]

    /// Un almacén nuevo en su propia carpeta y sin clave maestra previa.
    static func almacenNuevo() -> AlmacenSecretos {
        _ = LlaveroBase.borrar(consultaClave)
        let carpeta = URL(fileURLWithPath: EntornoNuvex.hogar)
            .appendingPathComponent("almacen-\(UUID().uuidString)", isDirectory: true)
        return AlmacenSecretos(ruta: carpeta.appendingPathComponent("secretos.json"))
    }

    static func base(_ servicio: String, _ cuenta: String = "persona") -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: servicio, kSecAttrAccount as String: cuenta]
    }

    static func clave(_ servicio: String, _ cuenta: String = "persona") -> AlmacenSecretos.Clave {
        .init(servicio: servicio, cuenta: cuenta)
    }

    static func alta(_ almacen: AlmacenSecretos, _ servicio: String, _ secreto: String, cuenta: String = "persona") -> OSStatus {
        var elemento = base(servicio, cuenta)
        elemento[kSecValueData as String] = Data(secreto.utf8)
        elemento[kSecAttrLabel as String] = "Nuvex: \(servicio)"
        return almacen.agregar(clave(servicio, cuenta), elemento: elemento)
    }

    static func leer(_ almacen: AlmacenSecretos, _ servicio: String, cuenta: String = "persona") -> (OSStatus, String?) {
        var consulta = base(servicio, cuenta)
        consulta[kSecReturnData as String] = true
        consulta[kSecMatchLimit as String] = kSecMatchLimitOne
        var dato: CFTypeRef?
        let estado = almacen.copiar(clave(servicio, cuenta), consulta: consulta, &dato)
        return (estado, (dato as? Data).flatMap { String(data: $0, encoding: .utf8) })
    }

    static func contenido(_ almacen: AlmacenSecretos) -> Data? { try? Data(contentsOf: almacen.ruta) }

    // MARK: Casos

    static func comprobarAltaYCifrado() {
        let almacen = almacenNuevo()
        precondition(!FileManager.default.fileExists(atPath: almacen.ruta.path), "no se crea nada sin guardar")
        precondition(LlaveroBase.estadoSinLeer(servicio: AlmacenSecretos.servicioClaveMaestra,
                                               cuenta: AlmacenSecretos.cuentaClaveMaestra, entorno: [:]) == 44,
                     "la clave no existe antes del primer secreto")
        precondition(alta(almacen, "nuvex.oficina", "secreto-ficticio-1") == errSecSuccess)
        precondition(alta(almacen, "nuvex.oficina", "otro") == errSecDuplicateItem)
        precondition(leer(almacen, "nuvex.oficina") == (errSecSuccess, "secreto-ficticio-1"))
        precondition(almacen.estadoSinLeer(clave("nuvex.oficina"), entorno: [:]) == 0)
        precondition(almacen.estadoSinLeer(clave("nuvex.oficina", "otra"), entorno: [:]) == 44)

        let texto = String(data: contenido(almacen)!, encoding: .utf8)!
        precondition(!texto.contains("secreto-ficticio-1"), "el secreto no queda en claro en el archivo")
        precondition(texto.contains("nuvex.oficina"), "el índice queda en claro para saber qué hay sin pedir permisos")
        let atributos = try! FileManager.default.attributesOfItem(atPath: almacen.ruta.path)
        precondition((atributos[.posixPermissions] as! NSNumber).intValue == 0o600, "el almacén es 0600")
        let carpeta = try! FileManager.default.attributesOfItem(atPath: almacen.ruta.deletingLastPathComponent().path)
        precondition((carpeta[.posixPermissions] as! NSNumber).intValue == 0o700, "su carpeta es 0700")
        let restos = try! FileManager.default.contentsOfDirectory(atPath: almacen.ruta.deletingLastPathComponent().path)
        precondition(restos.sorted() == [".secretos.lock", "secretos.json"], "la escritura atómica no deja temporales: \(restos)")

        // Actualizar datos y nombre; un elemento que no está responde «no encontrado».
        precondition(almacen.actualizar(clave("nuvex.oficina"), cambios: [kSecValueData as String: Data("nuevo".utf8),
                                                                        kSecAttrLabel as String: "Nuvex: renombrada"]) == errSecSuccess)
        precondition(leer(almacen, "nuvex.oficina") == (errSecSuccess, "nuevo"))
        precondition(almacen.etiqueta(servicio: "nuvex.oficina", cuenta: "persona") == "Nuvex: renombrada")
        precondition(almacen.actualizar(clave("nuvex.otra"), cambios: [kSecValueData as String: Data("x".utf8)]) == errSecItemNotFound)

        // Otra instancia (como tras reabrir la app) lee con la clave del Llavero.
        let reabierto = AlmacenSecretos(ruta: almacen.ruta)
        precondition(leer(reabierto, "nuvex.oficina") == (errSecSuccess, "nuevo"))
    }

    static func comprobarSinClaveNoSeRegenera() {
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.oficina", "secreto-ficticio-2") == errSecSuccess)
        let antes = contenido(almacen)
        // Otras dos instancias guardan en memoria la clave actual.
        let antigua = AlmacenSecretos(ruta: almacen.ruta)
        let antigua2 = AlmacenSecretos(ruta: almacen.ruta)
        precondition(leer(antigua, "nuvex.oficina").0 == errSecSuccess && leer(antigua2, "nuvex.oficina").0 == errSecSuccess)
        // La clave desaparece del Llavero (por ejemplo, se borró a mano).
        precondition(LlaveroBase.borrar(consultaClave) == errSecSuccess)
        let reabierto = AlmacenSecretos(ruta: almacen.ruta)
        precondition(reabierto.estadoSinLeer(clave("nuvex.oficina"), entorno: [:]) == 0,
                     "saber qué hay guardado no necesita la clave")
        precondition(leer(reabierto, "nuvex.oficina").0 == errSecDecode,
                     "sin clave se informa almacén ilegible, no «falta la contraseña»")
        precondition(alta(reabierto, "nuvex.escuela", "otro") == errSecDecode,
                     "con secretos cifrados nunca se crea una clave nueva")
        precondition(reabierto.desbloquear() == errSecDecode && reabierto.ilegible)
        precondition(LlaveroBase.estadoSinLeer(servicio: AlmacenSecretos.servicioClaveMaestra,
                                               cuenta: AlmacenSecretos.cuentaClaveMaestra, entorno: [:]) == 44,
                     "no se regeneró la clave")
        precondition(contenido(reabierto) == antes, "el almacén no se sobrescribió")

        // Con la clave perdida, apartar el almacén (tras confirmarlo) permite empezar de nuevo.
        let apartado = reabierto.apartarIlegible()!
        precondition((try? Data(contentsOf: apartado)) == antes)
        // Una instancia con la clave perdida en memoria no cifra con ella el
        // almacén nuevo: crea la clave en el Llavero y la usa.
        precondition(alta(antigua, "nuvex.casa", "desde-antigua") == errSecSuccess)
        precondition(LlaveroBase.estadoSinLeer(servicio: AlmacenSecretos.servicioClaveMaestra,
                                               cuenta: AlmacenSecretos.cuentaClaveMaestra, entorno: [:]) == 0)
        precondition(leer(reabierto, "nuvex.casa") == (errSecSuccess, "desde-antigua"),
                     "lo guardado por la instancia antigua se abre con la clave del Llavero")
        precondition(alta(reabierto, "nuvex.oficina", "nueva") == errSecSuccess)
        precondition(leer(reabierto, "nuvex.oficina") == (errSecSuccess, "nueva"))
        // Con secretos ya cifrados con la clave nueva, la huella del archivo
        // impide escribir con la anterior; se renueva y el cambio se conserva.
        precondition(antigua2.actualizar(clave("nuvex.oficina"), cambios: [kSecValueData as String: Data("cambiada".utf8)]) == errSecSuccess)
        precondition(leer(reabierto, "nuvex.oficina") == (errSecSuccess, "cambiada"),
                     "la actualización no quedó cifrada con una clave perdida")
        precondition(leer(almacen, "nuvex.oficina") == (errSecSuccess, "cambiada"),
                     "una lectura con la clave anterior en memoria la renueva")
        let otroProceso = AlmacenSecretos(ruta: almacen.ruta)
        precondition(leer(otroProceso, "nuvex.casa") == (errSecSuccess, "desde-antigua")
                     && leer(otroProceso, "nuvex.oficina") == (errSecSuccess, "cambiada"))
    }

    /// Almacén vacío, clave anterior en memoria y otra clave en el Llavero que
    /// no se puede leer sin permiso: no se escribe hasta poder comprobarla.
    static func comprobarAlmacenVacioConClaveSinComprobar() {
        precondition(Thread.isMainThread)
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.oficina", "secreto-ficticio-4") == errSecSuccess)
        precondition(almacen.borrar(clave("nuvex.oficina"), consulta: base("nuvex.oficina")) == errSecSuccess)
        // Otra instancia cambió la clave del Llavero; esta conserva la anterior.
        precondition(LlaveroBase.borrar(consultaClave) == errSecSuccess)
        var nueva = consultaClave
        nueva[kSecValueData as String] = Data(repeating: 9, count: 32)
        precondition(LlaveroBase.agregar(nueva) == errSecSuccess)
        MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, true)
        let antes = contenido(almacen)
        precondition(alta(almacen, "nuvex.escuela", "x") == errSecInteractionNotAllowed,
                     "sin comprobar la clave del Llavero no se cifra con la de memoria")
        precondition(contenido(almacen) == antes)
        // En segundo plano, una operación silenciosa conserva su contexto en
        // la comprobación: no puede convertirse en un diálogo de macOS.
        let silencioso = LAContext()
        silencioso.interactionNotAllowed = true
        var elemento = base("nuvex.escuela")
        elemento[kSecValueData as String] = Data("x".utf8)
        elemento[kSecUseAuthenticationContext as String] = silencioso
        let dialogos = MemoriaLlavero.compartida.dialogos
        var enFondo: OSStatus = 0
        let hecho = DispatchSemaphore(value: 0)
        Thread {
            enFondo = almacen.agregar(clave("nuvex.escuela"), elemento: elemento)
            hecho.signal()
        }.start()
        hecho.wait()
        precondition(enFondo == errSecInteractionNotAllowed && contenido(almacen) == antes
                     && MemoriaLlavero.compartida.dialogos == dialogos,
                     "la comprobación en segundo plano respeta «sin interacción»")
        MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, false)
        precondition(alta(almacen, "nuvex.escuela", "y") == errSecSuccess)
        precondition(leer(AlmacenSecretos(ruta: almacen.ruta), "nuvex.escuela") == (errSecSuccess, "y"),
                     "se cifró con la clave del Llavero")
    }

    static func comprobarClaveIncorrecta() {
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.oficina", "secreto-ficticio-3") == errSecSuccess)
        let antes = contenido(almacen)
        // Otra clave válida de 256 bits en el Llavero (por ejemplo, de otra instalación).
        precondition(LlaveroBase.actualizar(consultaClave, [kSecValueData as String: Data(repeating: 7, count: 32)]) == errSecSuccess)
        let reabierto = AlmacenSecretos(ruta: almacen.ruta)
        precondition(leer(reabierto, "nuvex.oficina").0 == errSecDecode)
        precondition(reabierto.desbloquear() == errSecDecode && reabierto.ilegible,
                     "una clave que no abre nada no cuenta como desbloqueo")
        precondition(reabierto.actualizar(clave("nuvex.oficina"), cambios: [kSecValueData as String: Data("x".utf8)]) == errSecDecode)
        precondition(alta(reabierto, "nuvex.escuela", "x") == errSecDecode)
        precondition(contenido(reabierto) == antes, "con una clave incorrecta no se escribe nada")
    }

    /// Una sola entrada dañada no vuelve ilegible el almacén: las demás se
    /// leen y volver a guardar esa contraseña la sustituye sin abrirla.
    static func comprobarEntradaDanada() {
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.oficina", "secreto-ficticio-4") == errSecSuccess)
        precondition(alta(almacen, "nuvex.escuela", "secreto-ficticio-5") == errSecSuccess)
        var json = try! JSONSerialization.jsonObject(with: contenido(almacen)!) as! [String: Any]
        var elementos = json["elementos"] as! [[String: Any]]
        let indice = elementos.firstIndex { $0["servicio"] as? String == "nuvex.oficina" }!
        var sellado = Data(base64Encoded: elementos[indice]["sellado"] as! String)!
        sellado[sellado.count / 2] ^= 0xFF
        elementos[indice]["sellado"] = sellado.base64EncodedString()
        json["elementos"] = elementos
        try! JSONSerialization.data(withJSONObject: json).write(to: almacen.ruta)
        let reabierto = AlmacenSecretos(ruta: almacen.ruta)
        precondition(leer(reabierto, "nuvex.oficina").0 == errSecDecode, "la entrada dañada no se acepta")
        precondition(leer(reabierto, "nuvex.escuela") == (errSecSuccess, "secreto-ficticio-5"), "las demás se leen")
        precondition(!reabierto.ilegible, "una entrada dañada no vuelve ilegible el almacén")
        precondition(reabierto.entradaDanada(clave("nuvex.oficina")), "se reconoce la entrada dañada")
        precondition(!reabierto.entradaDanada(clave("nuvex.escuela")), "las sanas no cuentan como dañadas")
        precondition(!reabierto.entradaDanada(clave("nuvex.ausente")), "lo que no existe no está dañado")
        precondition(reabierto.actualizar(clave("nuvex.oficina"),
                                          cambios: [kSecValueData as String: Data("nuevo-ficticio".utf8)]) == errSecSuccess)
        precondition(leer(reabierto, "nuvex.oficina") == (errSecSuccess, "nuevo-ficticio"),
                     "volver a guardarla la recupera")
        precondition(!reabierto.entradaDanada(clave("nuvex.oficina")))
        // El borrado de una entrada dañada es condicional: si otra instancia
        // la sustituyó por una sana mientras se confirmaba, se conserva.
        precondition(reabierto.borrarSiDanada(clave("nuvex.oficina")) == errSecDuplicateItem)
        precondition(leer(reabierto, "nuvex.oficina") == (errSecSuccess, "nuevo-ficticio"))
        precondition(reabierto.borrarSiDanada(clave("nuvex.ausente")) == errSecItemNotFound)
        var otraVez = try! JSONSerialization.jsonObject(with: contenido(reabierto)!) as! [String: Any]
        var lista = otraVez["elementos"] as! [[String: Any]]
        let posicion = lista.firstIndex { $0["servicio"] as? String == "nuvex.oficina" }!
        var alterado = Data(base64Encoded: lista[posicion]["sellado"] as! String)!
        alterado[alterado.count / 2] ^= 0xFF
        lista[posicion]["sellado"] = alterado.base64EncodedString()
        otraVez["elementos"] = lista
        try! JSONSerialization.data(withJSONObject: otraVez).write(to: reabierto.ruta)
        precondition(reabierto.borrarSiDanada(clave("nuvex.oficina")) == errSecSuccess)
        precondition(leer(reabierto, "nuvex.oficina").0 == errSecItemNotFound, "borrada y retirada")
        precondition(leer(reabierto, "nuvex.escuela") == (errSecSuccess, "secreto-ficticio-5"), "las demás se conservan")
        // Lo que se abre pero no tiene el contenido esperado también está dañado.
        precondition(reabierto.borrarSiDanada(clave("nuvex.escuela")) == errSecDuplicateItem)
        precondition(reabierto.borrarSiDanada(clave("nuvex.escuela")) { $0 == Data("otro".utf8) } == errSecSuccess)
        precondition(leer(reabierto, "nuvex.escuela").0 == errSecItemNotFound)
        // Con el almacén entero ilegible no se afirma que sea una sola entrada.
        try! Data("{".utf8).write(to: almacen.ruta)
        let roto = AlmacenSecretos(ruta: almacen.ruta)
        precondition(roto.ilegible && !roto.entradaDanada(clave("nuvex.escuela")))
    }

    static func comprobarMigracionDesde3x() {
        let almacen = almacenNuevo()
        // Contraseña guardada por Nuvex 3.x directamente en el Llavero.
        var original = base("nuvex.prepa")
        original[kSecValueData as String] = Data("secreto-de-3x".utf8)
        original[kSecAttrLabel as String] = "Nuvex: Prepa"
        precondition(LlaveroBase.agregar(original) == errSecSuccess)
        defer { _ = LlaveroBase.borrar(base("nuvex.prepa")) }
        precondition(almacen.estadoSinLeer(clave("nuvex.prepa"), entorno: [:]) == 0, "lo de 3.x cuenta como guardado")
        precondition(almacen.actualizar(clave("nuvex.prepa"), cambios: [kSecAttrLabel as String: "x"]) == errSecItemNotFound,
                     "actualizar no lee ni toca el original")

        precondition(leer(almacen, "nuvex.prepa") == (errSecSuccess, "secreto-de-3x"), "se lee desde 3.x")
        precondition(almacen.etiqueta(servicio: "nuvex.prepa", cuenta: "persona") == "Nuvex: Prepa",
                     "la copia conserva el nombre visible")
        let texto = String(data: contenido(almacen)!, encoding: .utf8)!
        precondition(texto.contains("nuvex.prepa") && !texto.contains("secreto-de-3x"), "se copió cifrado")
        precondition(LlaveroBase.estadoSinLeer(servicio: "nuvex.prepa", cuenta: "persona", entorno: [:]) == 0,
                     "el original de 3.x se conserva")

        // Desde ahora manda el almacén, aunque el original cambie.
        precondition(LlaveroBase.actualizar(base("nuvex.prepa"), [kSecValueData as String: Data("desfasado".utf8)]) == errSecSuccess)
        precondition(leer(AlmacenSecretos(ruta: almacen.ruta), "nuvex.prepa") == (errSecSuccess, "secreto-de-3x"))

        // Migración explícita e idempotente de otro secreto.
        var google = base("nuvex.google", "cuenta")
        google[kSecValueData as String] = Data("{\"sesion\":\"ficticia\"}".utf8)
        precondition(LlaveroBase.agregar(google) == errSecSuccess)
        precondition(almacen.migrar(clave("nuvex.google", "cuenta")) == errSecSuccess)
        precondition(almacen.migrar(clave("nuvex.google", "cuenta")) == errSecSuccess)
        precondition(leer(almacen, "nuvex.google", cuenta: "cuenta") == (errSecSuccess, "{\"sesion\":\"ficticia\"}"))
        precondition(almacen.migrar(clave("nuvex.ninguna")) == errSecItemNotFound)
        _ = LlaveroBase.borrar(base("nuvex.prepa"))
        _ = LlaveroBase.borrar(base("nuvex.google", "cuenta"))
    }

    static func comprobarRetirados() {
        let almacen = almacenNuevo()
        var original = base("nuvex.vieja")
        original[kSecValueData as String] = Data("de-3x".utf8)
        precondition(LlaveroBase.agregar(original) == errSecSuccess)
        precondition(leer(almacen, "nuvex.vieja").0 == errSecSuccess)

        precondition(almacen.borrar(clave("nuvex.vieja"), consulta: base("nuvex.vieja")) == errSecSuccess)
        precondition(LlaveroBase.estadoSinLeer(servicio: "nuvex.vieja", cuenta: "persona", entorno: [:]) == 44,
                     "borrar también retira la copia de 3.x")
        // Aunque una copia antigua siga en el Llavero, lo retirado no reaparece.
        precondition(LlaveroBase.agregar(original) == errSecSuccess)
        precondition(almacen.estadoSinLeer(clave("nuvex.vieja"), entorno: [:]) == 44)
        precondition(leer(almacen, "nuvex.vieja").0 == errSecItemNotFound)
        precondition(almacen.migrar(clave("nuvex.vieja")) == errSecSuccess && leer(almacen, "nuvex.vieja").0 == errSecItemNotFound)
        // Volver a guardarla la recupera.
        precondition(alta(almacen, "nuvex.vieja", "nueva") == errSecSuccess)
        precondition(leer(almacen, "nuvex.vieja") == (errSecSuccess, "nueva"))
        precondition(almacen.borrar(clave("nuvex.nunca"), consulta: base("nuvex.nunca")) == errSecItemNotFound)
        _ = LlaveroBase.borrar(base("nuvex.vieja"))
    }

    static func comprobarArchivoIlegible() {
        for contenidoRoto in ["no es json", #"{"formato":2,"elementos":[],"retirados":[]}"#] {
            let almacen = almacenNuevo()
            precondition(alta(almacen, "nuvex.oficina", "secreto") == errSecSuccess)
            try! Data(contenidoRoto.utf8).write(to: almacen.ruta)
            precondition(leer(almacen, "nuvex.oficina").0 == errSecDecode)
            precondition(alta(almacen, "nuvex.escuela", "x") == errSecDecode)
            precondition(almacen.actualizar(clave("nuvex.oficina"), cambios: [kSecValueData as String: Data("x".utf8)]) == errSecDecode)
            precondition(almacen.borrar(clave("nuvex.oficina"), consulta: base("nuvex.oficina")) == errSecDecode)
            precondition(almacen.estadoSinLeer(clave("nuvex.oficina"), entorno: [:]) == Int32(errSecDecode))
            precondition(almacen.ilegible && almacen.desbloquear() == errSecDecode)
            precondition(contenido(almacen) == Data(contenidoRoto.utf8), "un almacén ilegible nunca se sobrescribe")

            // Apartarlo (tras confirmarlo la persona) conserva el archivo y deja guardar de nuevo.
            let apartado = almacen.apartarIlegible(ahora: Date(timeIntervalSince1970: 0))!
            precondition(apartado.lastPathComponent.hasPrefix("secretos-ilegible-"))
            precondition((try? Data(contentsOf: apartado)) == Data(contenidoRoto.utf8))
            precondition(!almacen.ilegible && alta(almacen, "nuvex.oficina", "otra vez") == errSecSuccess)
            precondition(leer(almacen, "nuvex.oficina") == (errSecSuccess, "otra vez"))
            precondition(almacen.apartarIlegible() == nil, "un almacén legible no se aparta")
        }
    }

    static func comprobarDatosAsociados() {
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.a", "secreto-a") == errSecSuccess)
        precondition(alta(almacen, "nuvex.b", "secreto-b") == errSecSuccess)
        // Intercambiar los sellados entre entradas no permite leer uno por otro.
        var json = try! JSONSerialization.jsonObject(with: contenido(almacen)!) as! [String: Any]
        var elementos = json["elementos"] as! [[String: Any]]
        let primero = elementos[0]["sellado"]!
        elementos[0]["sellado"] = elementos[1]["sellado"]!
        elementos[1]["sellado"] = primero
        json["elementos"] = elementos
        try! JSONSerialization.data(withJSONObject: json).write(to: almacen.ruta)
        precondition(leer(almacen, "nuvex.a").0 == errSecDecode && leer(almacen, "nuvex.b").0 == errSecDecode)
    }

    static func comprobarConcurrencia() {
        let almacen = almacenNuevo()
        // Varias instancias sobre el mismo archivo, como dos procesos, y fuera
        // del hilo principal (que nunca espera a otro hilo).
        let instancias = (0..<3).map { _ in AlmacenSecretos(ruta: almacen.ruta) }
        let listo = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: 24) { i in
                precondition(alta(instancias[i % 3], "nuvex.c\(i)", "secreto-\(i)") == errSecSuccess)
            }
            DispatchQueue.concurrentPerform(iterations: 12) { i in
                precondition(instancias[i % 3].borrar(clave("nuvex.c\(i)"), consulta: base("nuvex.c\(i)")) == errSecSuccess)
            }
            // Una copia de 3.x que sigue en el Llavero mientras se borra y se
            // migra a la vez: lo retirado nunca reaparece.
            for i in 0..<12 {
                var antigua = base("nuvex.r\(i)")
                antigua[kSecValueData as String] = Data("de-3x-\(i)".utf8)
                precondition(LlaveroBase.agregar(antigua) == errSecSuccess)
            }
            DispatchQueue.concurrentPerform(iterations: 24) { i in
                let n = i / 2
                if i % 2 == 0 {
                    _ = instancias[n % 3].borrar(clave("nuvex.r\(n)"), consulta: base("nuvex.r\(n)"))
                    var antigua = base("nuvex.r\(n)")
                    antigua[kSecValueData as String] = Data("de-3x-\(n)".utf8)
                    _ = LlaveroBase.agregar(antigua)
                } else {
                    _ = instancias[(n + 1) % 3].migrar(clave("nuvex.r\(n)"))
                }
            }
            // Apartar en paralelo con altas no bloquea (orden clave → archivo).
            // El archivo empieza ilegible para que apartar tome ambos cerrojos.
            let otro = AlmacenSecretos(ruta: almacen.ruta.deletingLastPathComponent().appendingPathComponent("otro.json"))
            try! Data("{".utf8).write(to: otro.ruta)
            let apartado = AtomicoBandera()
            DispatchQueue.concurrentPerform(iterations: 8) { i in
                if i == 0 { if otro.apartarIlegible() != nil { apartado.marcar() } } else { _ = alta(otro, "nuvex.p\(i)", "x") }
            }
            precondition(apartado.valor, "el almacén ilegible se apartó mientras otras altas esperaban")
            listo.signal()
        }
        listo.wait()
        let reabierto = AlmacenSecretos(ruta: almacen.ruta)
        for i in 0..<12 {
            precondition(leer(reabierto, "nuvex.c\(i)").0 == errSecItemNotFound, "ningún cambio pisa a otro")
        }
        for i in 0..<12 {
            // Si la migración ganó, el borrado posterior lo retiró; si ganó el
            // borrado, la migración lo respetó. En ambos casos: retirado.
            precondition(leer(reabierto, "nuvex.r\(i)").0 == errSecItemNotFound, "un retirado reapareció")
            _ = LlaveroBase.borrar(base("nuvex.r\(i)"))
        }
        for i in 12..<24 {
            precondition(leer(reabierto, "nuvex.c\(i)") == (errSecSuccess, "secreto-\(i)"),
                         "las altas simultáneas comparten una sola clave y ninguna se pierde")
        }
    }

    static func comprobarEnrutado() {
        precondition(AlmacenSecretos.clave(de: base("nuvex.oficina")) == clave("nuvex.oficina"))
        precondition(AlmacenSecretos.clave(de: consultaClave) == nil, "la clave maestra va al Llavero")
        precondition(AlmacenSecretos.clave(de: base("otra.app")) == nil, "lo ajeno a Nuvex no se toca")
        precondition(AlmacenSecretos.clave(de: [kSecClass as String: kSecClassGenericPassword,
                                                kSecAttrService as String: "nuvex.oficina"]) == nil,
                     "sin cuenta no hay clave del almacén")

        // Como en el Llavero, el contexto de una actualización viaja en
        // la consulta y se respeta también en segundo plano.
        _ = LlaveroBase.borrar(consultaClave)
        try? FileManager.default.removeItem(at: AlmacenSecretos.compartido.ruta)
        AlmacenSecretos.compartido.olvidarClaveEnMemoria()
        var alta = base("nuvex.enrutado")
        alta[kSecValueData as String] = Data("uno".utf8)
        precondition(LlaveroSistema.agregar(alta) == errSecSuccess)
        AlmacenSecretos.compartido.olvidarClaveEnMemoria()
        MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, true)
        defer { MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, false) }
        let silencioso = LAContext()
        silencioso.interactionNotAllowed = true
        var consulta = base("nuvex.enrutado")
        consulta[kSecUseAuthenticationContext as String] = silencioso
        let dialogos = MemoriaLlavero.compartida.dialogos
        var estado: OSStatus = 0
        let hecho = DispatchSemaphore(value: 0)
        Thread {
            estado = LlaveroSistema.actualizar(consulta, [kSecValueData as String: Data("dos".utf8)])
            hecho.signal()
        }.start()
        hecho.wait()
        precondition(estado == errSecInteractionNotAllowed && MemoriaLlavero.compartida.dialogos == dialogos,
                     "la actualización respeta el contexto de su consulta")
    }
}

extension AlmacenChecks {
    /// Desbloquear la clave avisa a la interfaz aunque el permiso se conceda
    /// desde otra pantalla; consultar sin éxito no avisa.
    static func comprobarAvisoDisponibilidad() {
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.aviso", "uno") == errSecSuccess)
        almacen.olvidarClaveEnMemoria()
        // El aviso del alta (clave creada) llega antes de empezar a contar.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let avisos = AtomicoContador()
        let observador = NotificationCenter.default.addObserver(
            forName: AlmacenSecretos.cambioDisponibilidad, object: nil, queue: nil) { _ in avisos.sumar() }
        defer { NotificationCenter.default.removeObserver(observador) }
        func esperar() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

        MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, true)
        let bloqueado = DispatchSemaphore(value: 0)
        var requiere = false
        Thread { requiere = almacen.requierePermiso; bloqueado.signal() }.start()
        bloqueado.wait()
        esperar()
        precondition(requiere && avisos.valor == 0, "una consulta sin permiso no avisa")
        MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, false)

        let hecho = DispatchSemaphore(value: 0)
        var estado: OSStatus = 0
        Thread { estado = almacen.desbloquear(); hecho.signal() }.start()
        hecho.wait()
        esperar()
        precondition(estado == errSecSuccess && avisos.valor == 1, "desbloquear la clave avisa una vez")
        precondition(!almacen.requierePermiso)
        esperar()
        precondition(avisos.valor == 1, "con la clave en memoria no se vuelve a avisar")
    }
}

final class AtomicoContador: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var cuenta = 0
    func sumar() { cerrojo.lock(); cuenta += 1; cerrojo.unlock() }
    var valor: Int { cerrojo.lock(); defer { cerrojo.unlock() }; return cuenta }
}

final class AtomicoBandera: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var marcada = false
    func marcar() { cerrojo.lock(); marcada = true; cerrojo.unlock() }
    var valor: Bool { cerrojo.lock(); defer { cerrojo.unlock() }; return marcada }
}

extension AlmacenChecks {
    final class Registro: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var lista: [String] = []
        func agregar(_ texto: String) { cerrojo.lock(); lista.append(texto); cerrojo.unlock() }
        var todos: [String] { cerrojo.lock(); defer { cerrojo.unlock() }; return lista }
    }

    /// El modo sin diálogos de todo el proceso solo dura lo que la operación
    /// silenciosa y nunca coincide con una que puede preguntar a la persona.
    static func comprobarPuertaInteraccion() {
        let registro = Registro()
        let puerta = PuertaInteraccionLlavero { registro.agregar($0 ? "permitida" : "silencio"); return true }
        let estado = puerta.ejecutar(silenciosa: true) { registro.agregar("silenciosa"); return errSecSuccess }
        precondition(estado == errSecSuccess && registro.todos == ["silencio", "silenciosa", "permitida"],
                     "la interacción se desactiva solo durante la operación silenciosa: \(registro.todos)")

        // Con una operación interactiva en curso (un diálogo abierto), la
        // silenciosa responde al momento sin tocar el ajuste ni el Llavero.
        let abierto = DispatchSemaphore(value: 0), respondido = DispatchSemaphore(value: 0), hecho = DispatchSemaphore(value: 0)
        Thread {
            _ = puerta.ejecutar(silenciosa: false) { abierto.signal(); respondido.wait(); return errSecSuccess }
            hecho.signal()
        }.start()
        abierto.wait()
        precondition(puerta.hayInteractiva)
        let antes = registro.todos
        let mientras = puerta.ejecutar(silenciosa: true) { registro.agregar("no debe correr"); return errSecSuccess }
        precondition(mientras == errSecInteractionNotAllowed && registro.todos == antes,
                     "con un diálogo abierto, la silenciosa no espera ni cambia el ajuste")
        respondido.signal()
        hecho.wait()
        precondition(!puerta.hayInteractiva)

        // La interactiva espera a que termine la silenciosa: nunca corre con
        // la interacción desactivada.
        let dentro = DispatchSemaphore(value: 0), seguir = DispatchSemaphore(value: 0), fin = DispatchSemaphore(value: 0)
        Thread {
            _ = puerta.ejecutar(silenciosa: true) { dentro.signal(); seguir.wait(); registro.agregar("silenciosa larga"); return errSecSuccess }
            fin.signal()
        }.start()
        dentro.wait()
        Thread {
            _ = puerta.ejecutar(silenciosa: false) { registro.agregar("interactiva"); return errSecSuccess }
            fin.signal()
        }.start()
        Thread.sleep(forTimeInterval: 0.1)
        precondition(!registro.todos.contains("interactiva"), "la interactiva espera a la silenciosa en curso")
        seguir.signal()
        fin.wait(); fin.wait()
        let final = Array(registro.todos.suffix(4))
        precondition(final == ["silencio", "silenciosa larga", "permitida", "interactiva"],
                     "la interactiva corre con la interacción ya permitida: \(final)")

        // Mientras una interactiva espera su turno, no entran silenciosas
        // nuevas: «Permitir…» no queda esperando para siempre.
        let dentro2 = DispatchSemaphore(value: 0), seguir2 = DispatchSemaphore(value: 0), fin2 = DispatchSemaphore(value: 0)
        Thread {
            _ = puerta.ejecutar(silenciosa: true) { dentro2.signal(); seguir2.wait(); return errSecSuccess }
            fin2.signal()
        }.start()
        dentro2.wait()
        Thread {
            _ = puerta.ejecutar(silenciosa: false) { errSecSuccess }
            fin2.signal()
        }.start()
        while !puerta.hayInteractiva { Thread.sleep(forTimeInterval: 0.01) }
        let nueva = puerta.ejecutar(silenciosa: true) { registro.agregar("no debe correr"); return errSecSuccess }
        precondition(nueva == errSecInteractionNotAllowed && !registro.todos.contains("no debe correr"),
                     "con una interactiva esperando, no entran silenciosas nuevas")
        seguir2.signal()
        fin2.wait(); fin2.wait()

        // Si macOS no deja desactivar la interacción, la silenciosa no corre.
        let rebelde = PuertaInteraccionLlavero { !$0 ? false : true }
        let sinAjuste = rebelde.ejecutar(silenciosa: true) { registro.agregar("no debe correr"); return errSecSuccess }
        precondition(sinAjuste == errSecInteractionNotAllowed && !registro.todos.contains("no debe correr"),
                     "sin desactivar la interacción no se toca el Llavero")
        precondition(rebelde.ejecutar(silenciosa: false) { errSecSuccess } == errSecSuccess,
                     "la puerta sigue disponible tras el fallo")

        // Si restaurar la interacción falla, la siguiente interactiva lo
        // reintenta antes de correr; si sigue sin poder, no corre.
        final class Restauracion: @unchecked Sendable {
            private let cerrojo = NSLock()
            private var fallos: Int
            private(set) var intentos = 0
            init(fallos: Int) { self.fallos = fallos }
            func fijar(_ permitida: Bool) -> Bool {
                cerrojo.lock(); defer { cerrojo.unlock() }
                guard permitida else { return true }
                intentos += 1
                if fallos > 0 { fallos -= 1; return false }
                return true
            }
        }
        let unaVez = Restauracion(fallos: 1)
        let tozuda = PuertaInteraccionLlavero { unaVez.fijar($0) }
        _ = tozuda.ejecutar(silenciosa: true) { errSecSuccess }
        precondition(tozuda.ejecutar(silenciosa: false) { errSecSuccess } == errSecSuccess && unaVez.intentos == 2,
                     "la interactiva restaura la interacción antes de correr")
        let siempre = Restauracion(fallos: .max)
        let rota = PuertaInteraccionLlavero { siempre.fijar($0) }
        _ = rota.ejecutar(silenciosa: true) { errSecSuccess }
        let bloqueada = rota.ejecutar(silenciosa: false) { registro.agregar("no debe correr"); return errSecSuccess }
        precondition(bloqueada == errSecInteractionNotAllowed && !registro.todos.contains("no debe correr"),
                     "sin interacción restaurada, la interactiva no corre")
        precondition(rota.ejecutar(silenciosa: true) { errSecSuccess } == errSecSuccess,
                     "las silenciosas siguen funcionando con la interacción desactivada")

        // Aunque no llegue otra operación, la puerta reintenta restaurar la
        // interacción por su cuenta; si nunca lo consigue, avisa una vez.
        final class Programadas: @unchecked Sendable {
            private let cerrojo = NSLock()
            private var tareas: [@Sendable () -> Void] = []
            func agregar(_ tarea: @escaping @Sendable () -> Void) { cerrojo.lock(); tareas.append(tarea); cerrojo.unlock() }
            func siguiente() -> (@Sendable () -> Void)? {
                cerrojo.lock(); defer { cerrojo.unlock() }
                return tareas.isEmpty ? nil : tareas.removeFirst()
            }
        }
        let programadas = Programadas()
        let dosFallos = Restauracion(fallos: 2)
        let sola = PuertaInteraccionLlavero(fijar: { dosFallos.fijar($0) }, programar: { programadas.agregar($0) })
        _ = sola.ejecutar(silenciosa: true) { errSecSuccess }
        precondition(sola.interaccionSinRestaurar, "el primer intento de restaurar falló")
        programadas.siguiente()?()
        precondition(sola.interaccionSinRestaurar, "el segundo también")
        programadas.siguiente()?()
        precondition(!sola.interaccionSinRestaurar && dosFallos.intentos == 3 && programadas.siguiente() == nil,
                     "el reintento automático la restaura y no programa más")

        let avisos = Registro()
        let nunca = Restauracion(fallos: .max)
        let perdida = PuertaInteraccionLlavero(fijar: { nunca.fijar($0) }, programar: { programadas.agregar($0) })
        perdida.alNoRestaurar { avisos.agregar("sin restaurar") }
        _ = perdida.ejecutar(silenciosa: true) { errSecSuccess }
        _ = perdida.ejecutar(silenciosa: true) { errSecSuccess }
        _ = perdida.ejecutar(silenciosa: true) { errSecSuccess }
        var corridas = 0
        while let tarea = programadas.siguiente() { tarea(); corridas += 1 }
        precondition(corridas == PuertaInteraccionLlavero.reintentosRestauracion && avisos.todos == ["sin restaurar"],
                     "reintentos acotados y un aviso: \(corridas) \(avisos.todos)")
    }

    /// Lo observado en la Mac tras actualizar: una lectura que puede preguntar
    /// deja abierto el diálogo de la clave maestra. Una lectura silenciosa
    /// (diagnóstico, Terminal, comprobaciones) responde que falta permiso en
    /// lugar de esperar a que la persona conteste.
    static func comprobarSilenciosaConDialogoAbierto() {
        let almacen = almacenNuevo()
        precondition(alta(almacen, "nuvex.oficina", "secreto-ficticio-9") == errSecSuccess)
        let recien = AlmacenSecretos(ruta: almacen.ruta)
        MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, true)
        let abierto = DispatchSemaphore(value: 0), respondido = DispatchSemaphore(value: 0)
        MemoriaLlavero.compartida.retenerDialogos((abierto, respondido))
        defer {
            MemoriaLlavero.compartida.retenerDialogos(nil)
            MemoriaLlavero.compartida.exigirPermiso(AlmacenSecretos.servicioClaveMaestra, false)
        }
        var interactiva: (OSStatus, String?) = (0, nil)
        let fin = DispatchSemaphore(value: 0)
        Thread { interactiva = leer(recien, "nuvex.oficina"); fin.signal() }.start()
        precondition(abierto.wait(timeout: .now() + 5) == .success, "la lectura interactiva abre el diálogo")
        let dialogos = MemoriaLlavero.compartida.dialogos

        let silencioso = LAContext()
        silencioso.interactionNotAllowed = true
        var consulta = base("nuvex.oficina")
        consulta[kSecReturnData as String] = true
        consulta[kSecUseAuthenticationContext as String] = silencioso
        var silenciosa: OSStatus = 0
        let respondio = DispatchSemaphore(value: 0)
        Thread {
            var dato: CFTypeRef?
            silenciosa = recien.copiar(clave("nuvex.oficina"), consulta: consulta, &dato)
            respondio.signal()
        }.start()
        precondition(respondio.wait(timeout: .now() + 2) == .success,
                     "la lectura silenciosa no espera al diálogo abierto")
        precondition(silenciosa == errSecInteractionNotAllowed && MemoriaLlavero.compartida.dialogos == dialogos,
                     "responde que falta permiso, sin otro diálogo: \(silenciosa)")
        // Lo mismo para cualquier elemento del Llavero, aunque no pida permiso:
        // mientras el diálogo está abierto, nada desactiva la interacción.
        var legado = base("nuvex.legado")
        legado[kSecValueData as String] = Data("x".utf8)
        precondition(MemoriaLlavero.compartida.agregar(legado) == errSecSuccess)
        precondition(LlaveroBase.silenciosa(consulta) && !LlaveroBase.silenciosa(base("nuvex.legado")))
        var directa = base("nuvex.legado")
        directa[kSecReturnData as String] = true
        directa[kSecUseAuthenticationContext as String] = silencioso
        var dato: CFTypeRef?
        precondition(LlaveroBase.copiar(directa, &dato) == errSecInteractionNotAllowed && dato == nil,
                     "las operaciones del Llavero pasan por la puerta")
        respondido.signal()
        fin.wait()
        precondition(interactiva == (errSecSuccess, "secreto-ficticio-9"), "al responder, la interactiva termina")
        precondition(LlaveroBase.copiar(directa, &dato) == errSecSuccess, "sin diálogo abierto, la silenciosa lee")
        _ = MemoriaLlavero.compartida.borrar(base("nuvex.legado"))
    }
}

extension AlmacenChecks {
    /// Copiar una contraseña de 3.x sin clave maestra la crea. En una
    /// operación silenciosa, también el alta de la clave es silenciosa: nada
    /// de esa operación corre con la interacción permitida.
    static func comprobarMigracionSilenciosaCreaClaveSilenciosa() {
        let almacen = almacenNuevo()
        var original = base("nuvex.antigua")
        original[kSecValueData as String] = Data("secreto-de-3x".utf8)
        precondition(LlaveroBase.agregar(original) == errSecSuccess)
        defer { _ = LlaveroBase.borrar(base("nuvex.antigua")) }
        let silencioso = LAContext()
        silencioso.interactionNotAllowed = true
        var estado: OSStatus = 0
        var interactivas = (antes: 0, despues: 0)
        let hecho = DispatchSemaphore(value: 0)
        Thread {
            interactivas.antes = PuertaInteraccionLlavero.compartida.interactivasEjecutadas
            estado = almacen.migrar(clave("nuvex.antigua"), contexto: silencioso)
            interactivas.despues = PuertaInteraccionLlavero.compartida.interactivasEjecutadas
            hecho.signal()
        }.start()
        hecho.wait()
        precondition(estado == errSecSuccess, "la copia silenciosa funciona: \(estado)")
        precondition(interactivas.antes == interactivas.despues,
                     "crear la clave en una copia silenciosa no es una operación interactiva")
    }
}
