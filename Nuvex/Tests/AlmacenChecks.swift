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
        comprobarMigracionDesde3x()
        comprobarRetirados()
        comprobarArchivoIlegible()
        comprobarDatosAsociados()
        comprobarConcurrencia()
        comprobarEnrutado()
        comprobarAvisoDisponibilidad()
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
