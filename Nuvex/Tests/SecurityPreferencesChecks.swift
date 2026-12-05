import Foundation
import Security

private actor AutenticacionSimulada {
    private(set) var llamadas = 0
    private var pendiente: CheckedContinuation<Void, Error>?

    func autenticar() async throws {
        llamadas += 1
        try await withCheckedThrowingContinuation { pendiente = $0 }
    }

    func resolver() { pendiente?.resume(); pendiente = nil }
}

@MainActor
private final class RenovacionSimulada {
    private(set) var llamadas = 0
    private var pendiente: CheckedContinuation<[String: Any], Error>?

    func pedir() async throws -> [String: Any] {
        llamadas += 1
        return try await withCheckedThrowingContinuation { pendiente = $0 }
    }

    func resolver(_ respuesta: Result<[String: Any], Error>) {
        pendiente?.resume(with: respuesta)
        pendiente = nil
    }
}

@main
struct SecurityPreferencesChecks {
    private static func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "NuvexTests.\(UUID().uuidString)"
        let defaults = EntornoNuvex.preferenciasDePrueba(name)
        body(defaults)
    }

    /// Solo la cuenta de Google está dañada: no se ofrece un permiso que no
    /// la arregla, se puede seguir escribiendo el código y, tras confirmarlo,
    /// se borra solo esa entrada y se vuelve a iniciar sesión.
    @MainActor
    private static func comprobarCuentaDanada() async {
        let nuvex = ClienteGoogle(id: "nuvex.apps.googleusercontent.com", secreto: "integrado")!
        let sana = Data(#"{"clienteID":"propio.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"prueba@example.invalid"}"#.utf8)
        var lectura: (datos: Data?, estado: OSStatus) = (nil, CuentaGoogle.estadoEntradaDanada)
        var borrados = 0
        var borradoResponde = false
        var tokens = 0
        let cuenta = CuentaGoogle(lectorLlavero: { _ in lectura },
                                  escritorLlavero: { _ in false },
                                  borradorLlavero: { preconditionFailure("una cuenta dañada no se cierra ni se olvida") },
                                  borradorCuentaDanada: { borrados += 1; return borradoResponde },
                                  pedirTokens: { _ in tokens += 1; return [:] },
                                  abrirNavegador: { _ in true }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        precondition(cuenta.estado == .danada && cuenta.problemaParaLeerCorreo == .cuentaDanada)
        precondition(ProblemaGmail.cuentaDanada.definitivo && ProblemaGmail.cuentaDanada.accion == .cuentaGoogle)
        precondition(!cuenta.necesitaPermiso && !cuenta.listaParaIniciar, "permitir no la arregla")
        let permitida = await cuenta.permitirLectura()
        precondition(!permitida)
        precondition(cuenta.iniciarSesion() == nil, "sin confirmar no se pisa la cuenta guardada")
        let importado = await cuenta.guardarCliente(id: "otro.apps.googleusercontent.com", secreto: "ficticio")
        precondition(!importado)
        do { _ = try await cuenta.tokenAcceso(); preconditionFailure("no debe contactar a Google") }
        catch let fallo as ProblemaGmail { precondition(fallo == .cuentaDanada) }
        catch { preconditionFailure("\(error)") }
        precondition(tokens == 0)
        let cerrada = await cuenta.cerrarSesion()
        precondition(!cerrada && borrados == 0, "cerrar sesión no borra una cuenta dañada")

        // Si no se puede borrar, se explica y sigue dañada.
        let fallida = await cuenta.configurarDeNuevo()
        precondition(!fallida && borrados == 1 && cuenta.estado == .danada && cuenta.error != nil)
        // El borrado es condicional (ver AlmacenChecks): si otra instancia ya
        // la sustituyó por una sana, se conserva y se usa al releer.
        lectura = (sana, errSecSuccess)
        let resuelta = await cuenta.configurarDeNuevo()
        precondition(resuelta && borrados == 2 && cuenta.estado == .conectada("prueba@example.invalid")
                     && cuenta.error == nil, "tras borrar se relee la cuenta vigente")
        let yaSana = await cuenta.configurarDeNuevo()
        precondition(!yaSana && borrados == 2, "una cuenta sana no se configura de nuevo")
        let otra = CuentaGoogle(lectorLlavero: { _ in lectura },
                                escritorLlavero: { _ in false },
                                borradorLlavero: { false },
                                borradorCuentaDanada: { borrados += 1; return borradoResponde },
                                abrirNavegador: { _ in true }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        lectura = (Data("no es una cuenta".utf8), errSecSuccess)
        otra.recuperarDelLlavero(interactivo: false)
        precondition(otra.estado == .danada, "lo que se abre pero no es una cuenta también está dañado")
        lectura = (sana, errSecSuccess)
        let releida = await otra.configurarDeNuevo()
        precondition(releida && borrados == 3 && otra.estado == .conectada("prueba@example.invalid"))
        // Sigue dañada al confirmarlo: se borra solo esa entrada y queda
        // lista para iniciar sesión con el cliente de Nuvex.
        lectura = (nil, CuentaGoogle.estadoEntradaDanada)
        borradoResponde = true
        let tercera = CuentaGoogle(lectorLlavero: { _ in lectura },
                                   escritorLlavero: { _ in false },
                                   borradorLlavero: { false },
                                   borradorCuentaDanada: { borrados += 1; lectura = (nil, errSecItemNotFound); return borradoResponde },
                                   abrirNavegador: { _ in true }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        let recuperada = await tercera.configurarDeNuevo()
        precondition(recuperada && borrados == 4 && tercera.estado == .desconectada && tercera.error == nil)
        precondition(tercera.listaParaIniciar && tercera.problemaParaLeerCorreo == .sinCuenta)

        // Con el almacén real (aislado): una entrada de Google alterada se
        // reconoce como dañada sin tocar la contraseña de una conexión, y
        // configurarla de nuevo borra solo esa entrada.
        precondition(EntornoNuvex.aislado, "esta prueba no toca el almacén real")
        func consulta(_ servicio: String, _ cuenta: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: servicio,
             kSecAttrAccount as String: cuenta]
        }
        func alta(_ servicio: String, _ cuenta: String, _ datos: Data) {
            var elemento = consulta(servicio, cuenta)
            elemento[kSecValueData as String] = datos
            _ = LlaveroSistema.borrar(consulta(servicio, cuenta))
            precondition(LlaveroSistema.agregar(elemento) == errSecSuccess)
        }
        alta("nuvex.google", "cuenta", sana)
        alta("nuvex.prueba-danada", "persona", Data("secreto-ficticio".utf8))
        defer {
            _ = LlaveroSistema.borrar(consulta("nuvex.google", "cuenta"))
            _ = LlaveroSistema.borrar(consulta("nuvex.prueba-danada", "persona"))
        }
        let ruta = AlmacenSecretos.compartido.ruta
        var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: ruta)) as! [String: Any]
        var elementos = json["elementos"] as! [[String: Any]]
        let indice = elementos.firstIndex { $0["servicio"] as? String == "nuvex.google" }!
        var sellado = Data(base64Encoded: elementos[indice]["sellado"] as! String)!
        sellado[sellado.count / 2] ^= 0xFF
        elementos[indice]["sellado"] = sellado.base64EncodedString()
        json["elementos"] = elementos
        try! JSONSerialization.data(withJSONObject: json).write(to: ruta)
        let real = CuentaGoogle(clienteNuvex: nuvex)
        await real.esperarComprobacion()
        precondition(real.estado == .danada, "la entrada alterada es una cuenta dañada: \(real.estado)")
        let recuperadaReal = await real.configurarDeNuevo()
        precondition(recuperadaReal && real.estado == .desconectada)
        var resultado: CFTypeRef?
        var lecturaVPN = consulta("nuvex.prueba-danada", "persona")
        lecturaVPN[kSecReturnData as String] = true
        precondition(LlaveroSistema.copiar(lecturaVPN, &resultado) == errSecSuccess
                     && resultado as? Data == Data("secreto-ficticio".utf8), "las demás contraseñas se conservan")
        resultado = nil
        var lecturaGoogle = consulta("nuvex.google", "cuenta")
        lecturaGoogle[kSecReturnData as String] = true
        precondition(LlaveroSistema.copiar(lecturaGoogle, &resultado) == errSecItemNotFound, "la cuenta dañada se borró")
        // Se descifra, pero no es una cuenta: también se puede configurar de nuevo.
        alta("nuvex.google", "cuenta", Data("no es una cuenta".utf8))
        let invalida = CuentaGoogle(clienteNuvex: nuvex)
        await invalida.esperarComprobacion()
        precondition(invalida.estado == .danada)
        let recuperadaInvalida = await invalida.configurarDeNuevo()
        precondition(recuperadaInvalida && invalida.estado == .desconectada, "el contenido inválido no deja la cuenta sin salida")
        // Una cuenta sana no se borra aunque se pida (otra instancia la sustituyó).
        alta("nuvex.google", "cuenta", Data("no es una cuenta".utf8))
        let sustituida = CuentaGoogle(clienteNuvex: nuvex)
        await sustituida.esperarComprobacion()
        alta("nuvex.google", "cuenta", sana)
        let conservada = await sustituida.configurarDeNuevo()
        precondition(conservada && sustituida.estado == .conectada("prueba@example.invalid"), "la cuenta sana se conserva")
    }

    @MainActor
    static func main() async throws {
        withDefaults { defaults in
            defaults.set(false, forKey: "confirmarConexion.sicert")
            defaults.set(false, forKey: "confirmarConexion.prepa")
            SecurityPreferences.migrate(defaults: defaults, existingHelper: false)
            precondition(defaults.bool(forKey: SecurityPreferences.confirmationKey) == false)
            precondition(defaults.object(forKey: "confirmarConexion.sicert") == nil)
            precondition(defaults.object(forKey: "confirmarConexion.prepa") == nil)
        }
        withDefaults { defaults in
            defaults.set(false, forKey: "confirmarConexion.sicert")
            defaults.set(true, forKey: "confirmarConexion.prepa")
            SecurityPreferences.migrate(defaults: defaults, existingHelper: false)
            precondition(defaults.bool(forKey: SecurityPreferences.confirmationKey))
        }
        withDefaults { defaults in
            defaults.set(false, forKey: SecurityPreferences.confirmationKey)
            defaults.set(true, forKey: "confirmarConexion.sicert")
            SecurityPreferences.migrate(defaults: defaults, existingHelper: false)
            precondition(defaults.bool(forKey: SecurityPreferences.confirmationKey) == false)
            precondition(defaults.object(forKey: "confirmarConexion.sicert") == nil)
        }
        withDefaults { defaults in
            SecurityPreferences.migrate(defaults: defaults, existingHelper: true)
            precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults) == false)
        }
        withDefaults { defaults in
            SecurityPreferences.migrate(defaults: defaults, existingHelper: false)
            precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults))
            SecurityPreferences.markInitialUseAuthorized(defaults: defaults)
            precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults) == false)
        }
        let nombre = "NuvexTests.\(UUID().uuidString)"
        let defaults = EntornoNuvex.preferenciasDePrueba(nombre)
        let confirmacion = ConfirmacionInicial(defaults: defaults)
        let autenticacion = AutenticacionSimulada()
        let primera = Task { try await confirmacion.confirmar { try await autenticacion.autenticar() } }
        while await autenticacion.llamadas == 0 { await Task.yield() }
        let segunda = Task { try await confirmacion.confirmar { try await autenticacion.autenticar() } }
        for _ in 0..<20 { await Task.yield() }
        await autenticacion.resolver()
        try await primera.value
        try await segunda.value
        let llamadas = await autenticacion.llamadas
        precondition(llamadas == 1, "dos conexiones comparten una sola confirmación")
        precondition(!SecurityPreferences.needsInitialConfirmation(defaults: defaults))

        let reabierta = ConfirmacionInicial(defaults: EntornoNuvex.preferenciasDePrueba(nombre))
        try await reabierta.confirmar { preconditionFailure("no debe autenticar al reabrir") }

        confirmacion.revocar()
        precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults))
        SecurityPreferences.migrate(defaults: defaults, existingHelper: true)
        precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults), "la migración no deshace una revocación")
        do {
            try await confirmacion.confirmar { throw CancellationError() }
            preconditionFailure("se esperaba cancelación")
        } catch is CancellationError {}
        precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults))

        let tardia = AutenticacionSimulada()
        let pendiente = Task { try await confirmacion.confirmar { try await tardia.autenticar() } }
        while await tardia.llamadas == 0 { await Task.yield() }
        confirmacion.revocar()
        await tardia.resolver()
        do { try await pendiente.value; preconditionFailure("no debe restaurar una decisión revocada") }
        catch is CancellationError {}
        precondition(SecurityPreferences.needsInitialConfirmation(defaults: defaults))
        try await confirmacion.confirmar { }
        precondition(!SecurityPreferences.needsInitialConfirmation(defaults: defaults))

        precondition(AccesoLlavero(codigo: errSecSuccess) == .disponible)
        precondition(AccesoLlavero(codigo: errSecItemNotFound) == .ausente)
        precondition(AccesoLlavero(codigo: errSecInteractionNotAllowed) == .requiereInteraccion)
        precondition(AccesoLlavero(codigo: errSecAuthFailed) == .requiereInteraccion)
        precondition(AccesoLlavero(codigo: errSecUserCanceled) == .cancelado)
        precondition(AccesoLlavero(codigo: errSecNotAvailable) == .fallo(errSecNotAvailable))
        var lecturas: [Bool] = []
        let cuenta = CuentaGoogle(lectorLlavero: { interactivo in
            lecturas.append(interactivo)
            if !interactivo { return (nil, errSecInteractionNotAllowed) }
            return (Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"prueba@example.invalid"}"#.utf8), errSecSuccess)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false })
        precondition(lecturas == [false], "el arranque no solicita interacción")
        precondition(cuenta.estado == .llaveroNoDisponible(errSecInteractionNotAllowed))
        precondition(cuenta.problemaParaLeerCorreo == .llaveroNoDisponible)
        let guardadoCliente1 = await cuenta.guardarCliente(id: "otro.apps.googleusercontent.com", secreto: "ficticio")
        precondition(!guardadoCliente1,
                     "una lectura bloqueada no permite reemplazar la cuenta guardada")
        do { _ = try await cuenta.tokenAcceso(); preconditionFailure("no debe contactar a Google") }
        catch let fallo as ProblemaGmail { precondition(fallo == .llaveroNoDisponible) }
        cuenta.recuperarDelLlavero()
        precondition(lecturas == [false, true])
        precondition(cuenta.estado == .conectada("prueba@example.invalid"))
        precondition(cuenta.problemaParaLeerCorreo == nil)
        let cerrada = await cuenta.cerrarSesion()
        precondition(!cerrada && cuenta.estado == .conectada("prueba@example.invalid"),
                     "una escritura fallida no debe mostrar una sesión cerrada que reaparecería al reiniciar")
        let ausente = CuentaGoogle(lectorLlavero: { _ in (nil, errSecItemNotFound) })
        precondition(ausente.estado == .sinCliente)
        precondition(ausente.problemaParaLeerCorreo == .sinCuenta)
        let ilegible = CuentaGoogle(lectorLlavero: { _ in (nil, errSecDecode) })
        precondition(ilegible.estado == .llaveroNoDisponible(errSecDecode))
        precondition(!ilegible.necesitaPermiso, "un almacén que no se descifra no se arregla permitiendo")
        let ilegiblePermitida = await ilegible.permitirLectura()
        precondition(!ilegiblePermitida)
        let ilegibleRecuperada = await ilegible.configurarDeNuevo()
        precondition(!ilegibleRecuperada, "con el almacén entero ilegible no se borra la cuenta")
        await comprobarCuentaDanada()

        // Un solo permiso: cuando la clave del almacén queda disponible
        // (Permitir… del panel o la contraseña al conectar), la sesión se
        // relee sin diálogos y sin pasar por Cuenta de Google.
        let sesionFicticia = Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"prueba@example.invalid"}"#.utf8)
        var claveDisponible = false
        var lecturasTrasPermiso: [Bool] = []
        let trasPermiso = CuentaGoogle(lectorLlavero: { interactivo in
            lecturasTrasPermiso.append(interactivo)
            return claveDisponible ? (sesionFicticia, errSecSuccess) : (nil, errSecInteractionNotAllowed)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false })
        precondition(trasPermiso.necesitaPermiso)
        func esperarAvisos() async {
            for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(5)) }
        }
        NotificationCenter.default.post(name: AlmacenSecretos.cambioDisponibilidad, object: nil)
        await esperarAvisos()
        precondition(lecturasTrasPermiso == [false, false] && trasPermiso.necesitaPermiso,
                     "sin clave, el aviso relee en silencio y sigue faltando el permiso")
        claveDisponible = true
        NotificationCenter.default.post(name: AlmacenSecretos.cambioDisponibilidad, object: nil)
        await esperarAvisos()
        precondition(lecturasTrasPermiso == [false, false, false] && trasPermiso.estado == .conectada("prueba@example.invalid"),
                     "con la clave disponible, la sesión vuelve sin ningún diálogo")
        NotificationCenter.default.post(name: AlmacenSecretos.cambioDisponibilidad, object: nil)
        await esperarAvisos()
        precondition(lecturasTrasPermiso.count == 3, "una sesión ya legible no se vuelve a leer")

        // «Permitir…» desde la ventana del código: una lectura con diálogo
        // como mucho; si macOS no lo da, se puede volver a intentar.
        var concede = false
        var lecturasPermiso: [Bool] = []
        let permiso = CuentaGoogle(lectorLlavero: { interactivo in
            lecturasPermiso.append(interactivo)
            guard interactivo else { return (nil, errSecInteractionNotAllowed) }
            return concede ? (sesionFicticia, errSecSuccess) : (nil, errSecUserCanceled)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false })
        let rechazado = await permiso.permitirLectura()
        precondition(!rechazado && permiso.necesitaPermiso && lecturasPermiso == [false, true],
                     "cancelar el diálogo deja volver a intentarlo")
        concede = true
        let concedido = await permiso.permitirLectura()
        precondition(concedido && permiso.estado == .conectada("prueba@example.invalid") && lecturasPermiso == [false, true, true])
        let otraVez = await permiso.permitirLectura()
        precondition(otraVez && lecturasPermiso.count == 3, "con la sesión legible no se pide otro permiso")
        let clienteConservado = CuentaGoogle(lectorLlavero: { _ in
            (Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio"}"#.utf8), errSecSuccess)
        }, escritorLlavero: { _ in true }, borradorLlavero: { false })
        await clienteConservado.olvidarCliente()
        precondition(clienteConservado.estado == .desconectada && clienteConservado.clienteID != nil
                     && clienteConservado.error != nil, "un borrado denegado conserva el estado real del cliente")
        var alRevocar: (() -> Void)?
        var borrados = 0
        let cambioDuranteCierre = CuentaGoogle(lectorLlavero: { _ in
            (Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"prueba@example.invalid"}"#.utf8), errSecSuccess)
        }, escritorLlavero: { _ in true }, borradorLlavero: { borrados += 1; return true },
            abrirNavegador: { _ in preconditionFailure("la prueba no debe abrir el navegador") },
            revocarToken: { _ in alRevocar?(); return "aviso de la sesión anterior" })
        // Mientras Google retira el acceso no empieza otra sesión: una
        // revocación tardía podría anular la nueva.
        var rechazadoAlOlvidar = false
        alRevocar = {
            rechazadoAlOlvidar = cambioDuranteCierre.iniciarSesion() == nil && !cambioDuranteCierre.listaParaIniciar
        }
        await cambioDuranteCierre.olvidarCliente()
        alRevocar = nil
        precondition(rechazadoAlOlvidar && borrados == 1 && cambioDuranteCierre.estado != .esperandoNavegador
                     && !cambioDuranteCierre.revocandoAnterior,
                     "al olvidar la cuenta no empieza otra sesión hasta terminar la revocación; después se olvida")
        cambioDuranteCierre.recuperarDelLlavero(interactivo: false)
        var rechazadoAlCerrar = false
        alRevocar = {
            rechazadoAlCerrar = cambioDuranteCierre.iniciarSesion() == nil && !cambioDuranteCierre.listaParaIniciar
        }
        let cierreLocal = await cambioDuranteCierre.cerrarSesion()
        alRevocar = nil
        precondition(cierreLocal && rechazadoAlCerrar && cambioDuranteCierre.estado != .esperandoNavegador
                     && cambioDuranteCierre.error == "aviso de la sesión anterior" && !cambioDuranteCierre.revocandoAnterior,
                     "al cerrar sesión no empieza otra hasta terminar la revocación, y su aviso se publica")
        try await comprobarOperacionGlobal()
        try await comprobarRespuestasGoogle()
        try await comprobarLecturaLlaveroEnSegundoPlano()
        await comprobarPermisoCompartido()
        try await comprobarRenovacionCompartidaCaducada()
        try await comprobarCorreoUsado()
        try await comprobarCierrePermisosCorreo()
        try await comprobarClienteNuvex()
        try await comprobarCambioDeCuenta()
        // El Llavero de las pruebas está en memoria: una entrada inexistente se
        // distingue sin consultar el de la Mac.
        let resultado = AccesoLlavero.comprobar(servicio: "nuvex.prueba.\(UUID().uuidString)", cuenta: "inexistente")
        precondition(resultado == .ausente, "una entrada inexistente debe leerse como ausente: \(resultado)")
        print("SecurityPreferences: migración, concurrencia, reapertura, revocación, recuperación y clasificación verificadas")
    }

    /// Lecturas del Llavero simuladas fuera del hilo principal.
    private final class LecturasSimuladas: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var registro: [Bool] = []
        var claveDisponible = false
        func anotar(_ interactiva: Bool) { cerrojo.lock(); registro.append(interactiva); cerrojo.unlock() }
        var todas: [Bool] { cerrojo.lock(); defer { cerrojo.unlock() }; return registro }
        var disponible: Bool { cerrojo.lock(); defer { cerrojo.unlock() }; return claveDisponible }
        func abrir() { cerrojo.lock(); claveDisponible = true; cerrojo.unlock() }
    }

    /// Varias ventanas o conexiones que piden el permiso a la vez comparten un
    /// solo diálogo, y un rechazo no abre otro sin una acción nueva. Un
    /// desbloqueo del almacén que llega durante una lectura no se pierde.
    @MainActor
    private static func comprobarPermisoCompartido() async {
        let datos = Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"muestra@example.invalid"}"#.utf8)
        let rechazo = LecturasSimuladas()
        let cuenta = CuentaGoogle(lectorSegundoPlano: { interactiva in
            rechazo.anotar(interactiva)
            if interactiva { Thread.sleep(forTimeInterval: 0.05); return (nil, errSecUserCanceled) }
            return (nil, errSecInteractionNotAllowed)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false })
        await cuenta.esperarComprobacion()
        precondition(cuenta.necesitaPermiso)
        async let primera = cuenta.permitirLectura()
        async let segunda = cuenta.permitirLectura()
        let (a, b) = await (primera, segunda)
        precondition(!a && !b && rechazo.todas == [false, true],
                     "dos peticiones simultáneas comparten un solo diálogo y su rechazo")

        // Ya había un diálogo abierto (desde Ajustes): quien pide el permiso
        // mientras tanto recibe esa respuesta, sin otro diálogo.
        let ajustes = LecturasSimuladas()
        let desdeAjustes = CuentaGoogle(lectorSegundoPlano: { interactiva in
            ajustes.anotar(interactiva)
            if interactiva { Thread.sleep(forTimeInterval: 0.05); return (nil, errSecUserCanceled) }
            return (nil, errSecInteractionNotAllowed)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false })
        await desdeAjustes.esperarComprobacion()
        desdeAjustes.recuperarDelLlavero(interactivo: true)
        let trasAjustes = await desdeAjustes.permitirLectura()
        precondition(!trasAjustes && ajustes.todas == [false, true], "no se encadena un segundo diálogo")

        // El almacén se desbloquea mientras la lectura del arranque sigue en
        // curso: al terminar se relee y la sesión vuelve.
        let arranque = LecturasSimuladas()
        let empezo = DispatchSemaphore(value: 0), seguir = DispatchSemaphore(value: 0)
        let lenta = CuentaGoogle(lectorSegundoPlano: { interactiva in
            arranque.anotar(interactiva)
            if arranque.todas.count == 1 { empezo.signal(); seguir.wait(); return (nil, errSecInteractionNotAllowed) }
            return arranque.disponible ? (datos, errSecSuccess) : (nil, errSecInteractionNotAllowed)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false })
        let esperarInicio: @Sendable () -> Void = { empezo.wait() }
        await Task.detached(operation: esperarInicio).value
        arranque.abrir()
        NotificationCenter.default.post(name: AlmacenSecretos.cambioDisponibilidad, object: nil)
        for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(5)) }
        seguir.signal()
        for _ in 0..<100 where lenta.estado != .conectada("muestra@example.invalid") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        precondition(lenta.estado == .conectada("muestra@example.invalid") && arranque.todas == [false, false],
                     "un desbloqueo durante la lectura se atiende al terminar, sin diálogos")
    }

    @MainActor
    private static func comprobarLecturaLlaveroEnSegundoPlano() async throws {
        let datos = Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"muestra@example.invalid"}"#.utf8)
        for caso in ["exito", "cancelada", "denegada"] {
            let comenzo = DispatchSemaphore(value: 0)
            let continuar = DispatchSemaphore(value: 0)
            var renovaciones = 0
            let cuenta = CuentaGoogle(lectorSegundoPlano: { interactivo in
                precondition(!Thread.isMainThread && !interactivo)
                comenzo.signal()
                continuar.wait()
                return caso == "denegada" ? (nil, errSecInteractionNotAllowed) : (datos, errSecSuccess)
            }, escritorLlavero: { _ in preconditionFailure("no se modifica una cuenta pendiente de lectura") },
                borradorLlavero: { preconditionFailure("no se borra una cuenta pendiente de lectura") },
                pedirTokens: { _ in
                    renovaciones += 1
                    return ["access_token": "ficticio", "expires_in": 3600]
                }, abrirNavegador: { _ in preconditionFailure("no se inicia OAuth durante la lectura") })
            let esperarInicio: @Sendable () -> Void = { comenzo.wait() }
            await Task.detached(operation: esperarInicio).value
            precondition(cuenta.comprobandoLlavero && cuenta.correo == nil)
            let guardadoCliente2 = await cuenta.guardarCliente(id: "otro.apps.googleusercontent.com", secreto: "ficticio")
            precondition(!guardadoCliente2)
            let cerrada = await cuenta.cerrarSesion()
            precondition(!cerrada)
            await cuenta.olvidarCliente()
            cuenta.iniciarSesion()
            cuenta.recuperarDelLlavero() // No duplica una comprobación ya pendiente.
            let token = Task { try await cuenta.tokenAcceso() }
            for _ in 0..<20 { await Task.yield() }
            precondition(renovaciones == 0, "la renovación espera a que termine la lectura")
            if caso == "cancelada" {
                token.cancel()
                guard case .failure(is CancellationError) = await token.result else {
                    preconditionFailure("cancelar no espera a que el sistema termine de leer el Llavero")
                }
                precondition(cuenta.comprobandoLlavero && renovaciones == 0)
            }
            continuar.signal()
            while cuenta.comprobandoLlavero { await Task.yield() }
            switch await token.result {
            case .success(let valor) where caso == "exito":
                precondition(valor == "ficticio" && renovaciones == 1 && cuenta.correo != nil)
            case .failure(is CancellationError) where caso == "cancelada":
                precondition(renovaciones == 0 && cuenta.correo != nil)
            case .failure(let error as ProblemaGmail) where caso == "denegada":
                precondition(error == .llaveroNoDisponible && renovaciones == 0)
            default: preconditionFailure("la lectura asíncrona debe respetar su resultado y la cancelación del consumidor")
            }
            precondition(!cuenta.comprobandoLlavero)
        }
    }

    @MainActor
    private static func comprobarOperacionGlobal() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-autorizacion-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let preferencias = Preferencias(url: base.appendingPathComponent("ajustes.json"))
        let espera = AutenticacionSimulada()
        var preparaciones = 0
        var revocaciones = 0
        let gestor = AutorizacionCapacidades(preferencias: preferencias,
            confirmar: { try await espera.autenticar() }, preparar: { preparaciones += 1 },
            revocarConfirmacion: { revocaciones += 1 }, retirarReglas: { ["Agente de prueba"] })
        let pendiente = Task { await gestor.autorizar() }
        while await espera.llamadas == 0 { await Task.yield() }
        await gestor.autorizar()
        let llamadas = await espera.llamadas
        precondition(llamadas == 1 && gestor.trabajando, "la operación compartida no se duplica al recrear una vista")
        gestor.revocar()
        precondition(!gestor.trabajando && preferencias.ajustes.autorizacionRevocada && revocaciones == 1)
        precondition(gestor.mensaje?.contains("Agente de prueba") == true, "debe informar la limpieza parcial")
        await espera.resolver()
        await pendiente.value
        precondition(preparaciones == 0 && preferencias.ajustes.politicaAsistentes == .noPermitir,
                     "una confirmación tardía no debe preparar reglas ni deshacer la revocación")
        precondition(Preferencias(url: base.appendingPathComponent("ajustes.json")).ajustes.autorizacionRevocada)

        let recuperada = Task { await gestor.autorizar() }
        while await espera.llamadas < 2 { await Task.yield() }
        await espera.resolver()
        await recuperada.value
        precondition(preparaciones == 1 && preferencias.ajustes.autorizacionGlobalCompleta && !gestor.trabajando)

        let fallo = AutorizacionCapacidades(preferencias: preferencias, confirmar: {},
            preparar: { throw CocoaError(.fileWriteNoPermission) }, revocarConfirmacion: {}, retirarReglas: { [] })
        fallo.revocar()
        await fallo.autorizar()
        precondition(preferencias.ajustes.autorizacionRevocada && !fallo.trabajando && fallo.mensaje != nil)
        let futuro = base.appendingPathComponent("futuro.json")
        try Data("{\"version\":99}".utf8).write(to: futuro)
        let soloLectura = AutorizacionCapacidades(preferencias: Preferencias(url: futuro),
            confirmar: { preconditionFailure("no debe autenticar con ajustes de solo lectura") },
            preparar: { preconditionFailure("no debe preparar reglas con ajustes de solo lectura") },
            revocarConfirmacion: {}, retirarReglas: { [] })
        await soloLectura.autorizar()
        precondition(soloLectura.mensaje != nil && !soloLectura.trabajando)
    }

    @MainActor
    private static func comprobarRespuestasGoogle() async throws {
        var datos = Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"primera@example.invalid"}"#.utf8)
        let renovacion = RenovacionSimulada()
        var navegadores = 0
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (datos, errSecSuccess) },
            escritorLlavero: { _ in true }, borradorLlavero: { true },
            pedirTokens: { _ in try await renovacion.pedir() },
            abrirNavegador: { _ in navegadores += 1; return true })
        let primera = Task { try await cuenta.tokenAcceso() }
        while renovacion.llamadas == 0 { await Task.yield() }
        let segunda = Task { try await cuenta.tokenAcceso() }
        for _ in 0..<20 { await Task.yield() }
        renovacion.resolver(.success(["access_token": "acceso-ficticio", "expires_in": 3600]))
        let tokens = try await (primera.value, segunda.value)
        precondition(tokens.0 == "acceso-ficticio" && tokens.1 == tokens.0 && renovacion.llamadas == 1)

        cuenta.invalidarAcceso()
        let obsoleta = Task { try await cuenta.tokenAcceso() }
        while renovacion.llamadas < 2 { await Task.yield() }
        datos = Data(#"{"clienteID":"otra.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"otro-ficticio","correo":"segunda@example.invalid"}"#.utf8)
        cuenta.recuperarDelLlavero(interactivo: false)
        renovacion.resolver(.failure(ErrorGoogle.respuesta("invalid_grant")))
        do { _ = try await obsoleta.value; preconditionFailure("se esperaba sesión invalidada") }
        catch ErrorGoogle.sinSesion {}
        precondition(cuenta.estado == .conectada("segunda@example.invalid"), "un error tardío no caduca la cuenta nueva")

        let vigente = Task { try await cuenta.tokenAcceso() }
        while renovacion.llamadas < 3 { await Task.yield() }
        renovacion.resolver(.failure(ErrorGoogle.respuesta("invalid_grant")))
        do { _ = try await vigente.value; preconditionFailure("se esperaba sesión caducada") }
        catch ErrorGoogle.caducada {}
        precondition(cuenta.estado == .caducada("segunda@example.invalid"))
        precondition(cuenta.problemaParaLeerCorreo == .sesionCaducada)
        cuenta.recuperarDelLlavero(interactivo: false)
        let sinRed = Task { try await cuenta.tokenAcceso() }
        while renovacion.llamadas < 4 { await Task.yield() }
        renovacion.resolver(.failure(URLError(.notConnectedToInternet)))
        do { _ = try await sinRed.value; preconditionFailure("se esperaba error de red") }
        catch let error as URLError { precondition(error.code == .notConnectedToInternet) }
        precondition(cuenta.estado == .conectada("segunda@example.invalid"), "un fallo de red no revoca la sesión")

        cuenta.iniciarSesion()
        precondition(cuenta.estado == .esperandoNavegador)
        precondition(cuenta.problemaParaLeerCorreo == .inicioPendiente)
        let guardadoCliente3 = await cuenta.guardarCliente(id: "nueva.apps.googleusercontent.com", secreto: "ficticio")
        precondition(guardadoCliente3)
        for _ in 0..<20 { await Task.yield() }
        precondition(navegadores == 0 && cuenta.estado == .desconectada && cuenta.error == nil,
                     "cambiar de cliente cancela el inicio anterior antes de abrir navegador o sobrescribir el estado")
    }

    @MainActor
    private static func comprobarRenovacionCompartidaCaducada() async throws {
        let datos = Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"cuenta@example.invalid"}"#.utf8)
        let renovacion = RenovacionSimulada()
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (datos, errSecSuccess) },
            pedirTokens: { _ in try await renovacion.pedir() })
        let primera = Task { try await cuenta.tokenAcceso() }
        while renovacion.llamadas == 0 { await Task.yield() }
        let otras = (0..<4).map { _ in Task { try await cuenta.tokenAcceso() } }
        for _ in 0..<40 { await Task.yield() }
        renovacion.resolver(.failure(ErrorGoogle.respuesta("invalid_grant")))
        for tarea in [primera] + otras {
            switch await tarea.result {
            case .failure(ErrorGoogle.caducada): break
            default: preconditionFailure("todos los consumidores de la renovación deben recibir sesión caducada")
            }
        }
        precondition(renovacion.llamadas == 1 && cuenta.problemaParaLeerCorreo == .sesionCaducada)
        for caso in ["exito", "red", "sesion-cambiada", "error-obsoleto"] {
            let compartida = RenovacionSimulada()
            let actual = CuentaGoogle(lectorLlavero: { _ in (datos, errSecSuccess) },
                pedirTokens: { _ in try await compartida.pedir() })
            let inicio = Task { try await actual.tokenAcceso() }
            while compartida.llamadas == 0 { await Task.yield() }
            let consumidores = [inicio] + (0..<6).map { _ in Task { try await actual.tokenAcceso() } }
            for _ in 0..<40 { await Task.yield() }
            if caso == "sesion-cambiada" || caso == "error-obsoleto" {
                actual.recuperarDelLlavero(interactivo: false)
            }
            if caso == "red" { compartida.resolver(.failure(URLError(.notConnectedToInternet))) }
            else if caso == "error-obsoleto" { compartida.resolver(.failure(ErrorGoogle.respuesta("invalid_grant"))) }
            else { compartida.resolver(.success(["access_token": "ficticio", "expires_in": 3600])) }
            for tarea in consumidores {
                let resultado = await tarea.result
                switch (caso, resultado) {
                case ("exito", .success(let token)): precondition(token == "ficticio")
                case ("red", .failure(let error as URLError)): precondition(error.code == .notConnectedToInternet)
                case ("sesion-cambiada", .failure(ErrorGoogle.sinSesion)),
                     ("error-obsoleto", .failure(ErrorGoogle.sinSesion)): break
                default: preconditionFailure("la limpieza normal y la invalidación de sesión son hechos distintos")
                }
            }
            precondition(compartida.llamadas == 1 && actual.correo != nil)
        }
    }

    @MainActor
    private static func comprobarCorreoUsado() async throws {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-papelera-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let preferencias = Preferencias(url: carpeta.appendingPathComponent("ajustes.json"))
        func datos(modificar: Bool) -> Data {
            let permisos = modificar ? #", "permisos":["https://www.googleapis.com/auth/gmail.modify"]"# : ""
            return Data((#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"cuenta@example.invalid""#
                + permisos + "}").utf8)
        }
        var renovaciones = 0
        var traslados = 0
        let antigua = CuentaGoogle(lectorLlavero: { _ in (datos(modificar: false), errSecSuccess) },
            pedirTokens: { _ in preconditionFailure("no debe renovar sin permiso") })
        precondition(!antigua.puedeModificarCorreo)
        precondition(preferencias.modificar { $0.enviarCorreoPapelera = true })
        await antigua.moverCorreoUsado(.init(id: "abc123", sesion: antigua.idSesion), preferencias: preferencias,
            mover: { _, _ in preconditionFailure("una sesión anterior conserva solo lectura") })

        let cuenta = CuentaGoogle(lectorLlavero: { _ in (datos(modificar: true), errSecSuccess) },
            pedirTokens: { _ in renovaciones += 1; return ["access_token": "ficticio", "expires_in": 3600] })
        precondition(cuenta.puedeModificarCorreo)
        precondition(antigua.mensajePapeleraPendiente.contains("Falta autorizar"))
        let mensaje = MensajeCodigoGmail(id: "abc123", sesion: cuenta.idSesion)
        precondition(preferencias.modificar { $0.enviarCorreoPapelera = false })
        await cuenta.moverCorreoUsado(mensaje, preferencias: preferencias,
            mover: { _, _ in preconditionFailure("desactivado no toca Gmail") })
        precondition(renovaciones == 0)
        precondition(preferencias.modificar { $0.enviarCorreoPapelera = true })
        await cuenta.moverCorreoUsado(mensaje, preferencias: preferencias, mover: { id, token in
            precondition(id == "abc123" && token == "ficticio")
            traslados += 1
        })
        precondition(renovaciones == 1 && traslados == 1 && cuenta.avisoPapelera == nil)
        await cuenta.moverCorreoUsado(mensaje, preferencias: preferencias, mover: { _, _ in
            throw URLError(.notConnectedToInternet)
        })
        precondition(cuenta.avisoPapelera != nil && cuenta.correo != nil, "un fallo secundario no cierra la sesión")
        await cuenta.moverCorreoUsado(mensaje, preferencias: preferencias, mover: { _, _ in })
        precondition(cuenta.avisoPapelera != nil, "un éxito posterior no oculta un traslado anterior sin confirmar")
        cuenta.descartarAvisoPapelera()
        precondition(cuenta.avisoPapelera == nil)
        await cuenta.moverCorreoUsado(mensaje, preferencias: preferencias, mover: { _, _ in throw ProblemaGmail.sinPermiso })
        precondition(!cuenta.puedeModificarCorreo && cuenta.avisoPapelera != nil && cuenta.problemaParaLeerCorreo == nil)

        let renovacion = RenovacionSimulada()
        let concurrente = CuentaGoogle(lectorLlavero: { _ in (datos(modificar: true), errSecSuccess) },
            pedirTokens: { _ in try await renovacion.pedir() })
        let pendiente = Task {
            await concurrente.moverCorreoUsado(.init(id: "abc123", sesion: concurrente.idSesion), preferencias: preferencias,
                mover: { _, _ in preconditionFailure("desactivar durante la renovación impide el traslado") })
        }
        while renovacion.llamadas == 0 { await Task.yield() }
        precondition(preferencias.modificar { $0.enviarCorreoPapelera = false })
        renovacion.resolver(.success(["access_token": "ficticio", "expires_in": 3600]))
        await pendiente.value
        precondition(preferencias.modificar { $0.enviarCorreoPapelera = true })
        let anterior = MensajeCodigoGmail(id: "abc123", sesion: concurrente.idSesion)
        concurrente.recuperarDelLlavero(interactivo: false)
        await concurrente.moverCorreoUsado(anterior, preferencias: preferencias,
            mover: { _, _ in preconditionFailure("otra sesión no puede usar el ID anterior") })
        precondition(renovacion.llamadas == 1)

        let tardia = Task {
            await concurrente.moverCorreoUsado(.init(id: "abc123", sesion: concurrente.idSesion), preferencias: preferencias,
                mover: { _, _ in preconditionFailure("un cambio de cuenta invalida una renovación pendiente") })
        }
        while renovacion.llamadas < 2 { await Task.yield() }
        concurrente.recuperarDelLlavero(interactivo: false)
        renovacion.resolver(.success(["access_token": "obsoleto", "expires_in": 3600]))
        await tardia.value
        precondition(concurrente.avisoPapelera == nil)

        let soloLectura = CuentaGoogle.permisosOAuth(modificar: false)
        let modificar = CuentaGoogle.permisosOAuth(modificar: true)
        precondition(soloLectura == CuentaGoogle.permisos && !soloLectura.contains("gmail.modify"))
        precondition(modificar.contains(CuentaGoogle.permisoModificar) && !modificar.contains("mail.google.com/"))
        let completa = try CuentaGoogle.permisosConcedidos(nil, solicitados: modificar)
        precondition(completa.contains(CuentaGoogle.permisoModificar), "scope omitido equivale al solicitado según OAuth")
        let parcial = try CuentaGoogle.permisosConcedidos(soloLectura, solicitados: modificar)
        precondition(!parcial.contains(CuentaGoogle.permisoModificar), "una concesión parcial nunca hereda la modificación solicitada")
        do {
            _ = try CuentaGoogle.permisosConcedidos("openid email", solicitados: modificar)
            preconditionFailure("una concesión sin acceso a Gmail no debe reemplazar la sesión anterior")
        } catch is ErrorGoogle {}
    }

    /// Espera una condición sin bloquear el actor principal, con límite.
    @MainActor
    private static func esperar(_ motivo: String, _ condicion: () -> Bool) async throws {
        let limite = Date().addingTimeInterval(5)
        while !condicion() {
            precondition(Date() < limite, "tiempo agotado: \(motivo)")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// El cliente de Nuvex permite iniciar sesión sin configurar nada, se
    /// guarda junto al token y nunca sustituye en silencio un cliente propio.
    /// «Cambiar de cuenta…»: Google muestra el selector, la cuenta nueva se
    /// guarda y solo entonces se retira el acceso de la anterior. Mientras
    /// Google lo retira no empieza otro inicio, y un fallo se explica.
    @MainActor
    private static func comprobarCambioDeCuenta() async throws {
        let nuvex = ClienteGoogle(id: "nuvex.apps.googleusercontent.com", secreto: "integrado")!
        func idToken(_ correo: String) -> String {
            let carga = Data(#"{"email":"\#(correo)"}"#.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return "cabecera.\(carga).firma"
        }
        var siguiente = (token: "renovacion-a", correo: "a@example.invalid")
        var navegador: URL?
        var revocados: [String] = []
        var liberarRevocacion: CheckedContinuation<String?, Never>?
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (nil, errSecItemNotFound) },
            escritorLlavero: { _ in true }, borradorLlavero: { true },
            pedirTokens: { _ in
                ["refresh_token": siguiente.token, "access_token": "ficticio", "expires_in": 3600,
                 "scope": CuentaGoogle.permisos, "id_token": idToken(siguiente.correo)]
            },
            abrirNavegador: { navegador = $0; return true },
            revocarToken: { token in
                revocados.append(token)
                return await withCheckedContinuation { liberarRevocacion = $0 }
            }, clienteNuvex: nuvex)
        func iniciar(elegir: Bool, esperado: String) async throws -> URL {
            navegador = nil
            precondition(cuenta.iniciarSesion(elegirCuenta: elegir) != nil)
            try await esperar("abrir la autorización") { navegador != nil }
            let abierta = navegador!
            let items = URLComponents(url: abierta, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func valor(_ nombre: String) -> String? { items.first { $0.name == nombre }?.value }
            let destino = URL(string: "\(valor("redirect_uri")!)/?code=muestra&state=\(valor("state")!)")!
            _ = try await URLSession.shared.data(from: destino)
            try await esperar("completar el inicio") { cuenta.estado == .conectada(esperado) }
            return abierta
        }
        func prompt(_ url: URL) -> String? {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "prompt" }?.value
        }
        let primera = try await iniciar(elegir: false, esperado: "a@example.invalid")
        precondition(prompt(primera) == "consent")
        let desdeA = cuenta.sesionDesde
        precondition(desdeA != nil && revocados.isEmpty)
        cuenta.registrarLecturaCorrecta(sesion: cuenta.idSesion)
        precondition(cuenta.lecturaVerificada)

        // Otra cuenta: selector de cuentas, sesión nueva y revocación de la anterior.
        siguiente = ("renovacion-b", "b@example.invalid")
        let segunda = try await iniciar(elegir: true, esperado: "b@example.invalid")
        precondition(prompt(segunda) == "select_account consent")
        precondition(!cuenta.lecturaVerificada, "la cuenta nueva aún no leyó ningún código")
        precondition(cuenta.sesionDesde != nil && cuenta.sesionDesde! >= desdeA!)
        try await esperar("pedir la revocación") { revocados == ["renovacion-a"] }
        precondition(cuenta.revocandoAnterior && cuenta.iniciarSesion() == nil && cuenta.error != nil,
                     "volver a la cuenta anterior espera a que termine su revocación")
        liberarRevocacion?.resume(returning: "Google no confirmó la revocación")
        liberarRevocacion = nil
        try await esperar("terminar la revocación") { !cuenta.revocandoAnterior }
        precondition(cuenta.estado == .conectada("b@example.invalid"), "un fallo al revocar no toca la cuenta nueva")
        precondition(cuenta.error?.contains("a@example.invalid") == true, "se avisa de que la anterior puede conservar acceso")

        // La misma cuenta otra vez: no se revoca (anularía la sesión nueva) y
        // conserva desde cuándo está guardada.
        let desdeB = cuenta.sesionDesde
        siguiente = ("renovacion-b2", "B@example.invalid")
        _ = try await iniciar(elegir: true, esperado: "B@example.invalid")
        precondition(revocados == ["renovacion-a"] && !cuenta.revocandoAnterior && cuenta.sesionDesde == desdeB)
    }

    @MainActor
    private static func comprobarClienteNuvex() async throws {
        precondition(ClienteGoogle(id: "prueba.example.invalid", secreto: "ficticio") == nil)
        precondition(ClienteGoogle(id: "prueba.apps.googleusercontent.com", secreto: "  ") == nil)
        precondition(ClienteGoogle(id: "con espacio.apps.googleusercontent.com", secreto: "ficticio") == nil)
        precondition(ClienteGoogle.delPaquete() == nil, "las pruebas no llevan el cliente de Nuvex")
        let nuvex = ClienteGoogle(id: " nuvex.apps.googleusercontent.com\n", secreto: "integrado")!
        precondition(nuvex.id == "nuvex.apps.googleusercontent.com")

        var escritos: [Data] = []
        var navegador: URL?
        var pedidos: [[String: String]] = []
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (nil, errSecItemNotFound) },
            escritorLlavero: { escritos.append($0); return true }, borradorLlavero: { true },
            pedirTokens: { campos in
                pedidos.append(campos)
                return ["refresh_token": "ficticio", "access_token": "ficticio", "expires_in": 3600,
                        "scope": CuentaGoogle.permisos]
            },
            abrirNavegador: { navegador = $0; return true }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        precondition(cuenta.estado == .desconectada && cuenta.usaClienteNuvex && cuenta.puedeIniciarSesion,
                     "con el cliente de Nuvex basta con iniciar sesión")
        precondition(cuenta.problemaParaLeerCorreo == .sinCuenta)
        precondition(cuenta.iniciarSesion() != nil)
        try await esperar("abrir la autorización") { navegador != nil }
        let items = URLComponents(url: navegador!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func valor(_ nombre: String) -> String? { items.first { $0.name == nombre }?.value }
        precondition(valor("client_id") == nuvex.id, "la autorización usa el cliente de Nuvex")
        let destino = URL(string: "\(valor("redirect_uri")!)/?code=muestra&state=\(valor("state")!)")!
        _ = try await URLSession.shared.data(from: destino)
        try await esperar("completar el inicio de sesión") { cuenta.estado == .conectada("tu cuenta") }
        precondition(pedidos.last?["client_id"] == nuvex.id && pedidos.last?["client_secret"] == "integrado",
                     "el código se canjea con el mismo cliente")
        let guardado = try JSONSerialization.jsonObject(with: escritos.last!) as? [String: Any] ?? [:]
        precondition(guardado["integrado"] as? Bool == true && guardado["clienteID"] as? String == nuvex.id,
                     "la sesión recuerda que usa el cliente de Nuvex")
        let cerrada = await cuenta.cerrarSesion()
        precondition(cerrada && cuenta.estado == .desconectada && cuenta.usaClienteNuvex)

        // Cancelar mientras se guarda el primer inicio no deja una cuenta
        // conectada: no había nada que restaurar, así que se borra.
        var liberar: CheckedContinuation<Bool, Never>?
        var borradosCancelacion = 0
        var navegadorCancelable: URL?
        let cancelable = CuentaGoogle(lectorLlavero: { _ in (nil, errSecItemNotFound) },
            escritorLlavero: { _ in await withCheckedContinuation { liberar = $0 } },
            borradorLlavero: { borradosCancelacion += 1; return true },
            pedirTokens: { _ in ["refresh_token": "ficticio", "access_token": "ficticio", "expires_in": 3600] },
            abrirNavegador: { navegadorCancelable = $0; return true }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        let intentoCancelado = cancelable.iniciarSesion()
        try await esperar("abrir la autorización cancelable") { navegadorCancelable != nil }
        let itemsCancelable = URLComponents(url: navegadorCancelable!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func valorCancelable(_ nombre: String) -> String? { itemsCancelable.first { $0.name == nombre }?.value }
        _ = try await URLSession.shared.data(from:
            URL(string: "\(valorCancelable("redirect_uri")!)/?code=muestra&state=\(valorCancelable("state")!)")!)
        try await esperar("empezar a guardar la sesión") { liberar != nil }
        cancelable.cancelarInicio()
        liberar?.resume(returning: true)
        try await esperar("deshacer la sesión cancelada") {
            cancelable.desenlace?.intento == intentoCancelado && !cancelable.escribiendoLlavero
        }
        precondition(cancelable.desenlace?.resultado == .cancelado && borradosCancelacion == 1
                     && cancelable.estado == .desconectada && cancelable.error == nil,
                     "cancelar el primer inicio con el cliente de Nuvex borra la sesión recién escrita")

        // Una sesión anterior del cliente de Nuvex se renueva con el suyo, pero
        // el siguiente inicio usa el cliente que trae esta copia.
        var abiertas: [URL] = []
        let anterior = CuentaGoogle(lectorLlavero: { _ in
            (Data(#"{"clienteID":"anterior.apps.googleusercontent.com","secreto":"viejo","tokenRenovacion":"ficticio","correo":"cuenta@example.invalid","integrado":true}"#.utf8), errSecSuccess)
        }, escritorLlavero: { _ in true }, borradorLlavero: { true },
            pedirTokens: { campos in
                precondition(campos["client_id"] == "anterior.apps.googleusercontent.com",
                             "el token se renueva con el cliente que lo emitió")
                return ["access_token": "ficticio", "expires_in": 3600]
            },
            abrirNavegador: { abiertas.append($0); return false }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        _ = try await anterior.tokenAcceso()
        anterior.iniciarSesion()
        try await esperar("abrir la autorización con el cliente actual") { !abiertas.isEmpty }
        precondition(abiertas.last?.absoluteString.contains("client_id=\(nuvex.id)") == true)

        // Un cliente propio se respeta aunque esta copia traiga el de Nuvex.
        abiertas = []
        let propio = CuentaGoogle(lectorLlavero: { _ in
            (Data(#"{"clienteID":"propio.apps.googleusercontent.com","secreto":"ficticio"}"#.utf8), errSecSuccess)
        }, escritorLlavero: { _ in true }, borradorLlavero: { true },
            abrirNavegador: { abiertas.append($0); return false }, revocarToken: { _ in nil }, clienteNuvex: nuvex)
        precondition(!propio.usaClienteNuvex && propio.puedeIniciarSesion)
        propio.iniciarSesion()
        try await esperar("abrir la autorización con el cliente propio") { !abiertas.isEmpty }
        precondition(abiertas.last?.absoluteString.contains("client_id=propio.apps.googleusercontent.com") == true,
                     "un cliente propio nunca se sustituye en silencio")
        try await esperar("terminar el intento fallido") { propio.estado == .desconectada }
        await propio.olvidarCliente()
        precondition(propio.estado == .desconectada && propio.usaClienteNuvex && propio.clienteID == nil,
                     "olvidar el cliente propio vuelve al de Nuvex")

        // Sin acceso a las contraseñas guardadas no se abre otra sesión encima.
        let bloqueada = CuentaGoogle(lectorLlavero: { _ in (nil, errSecInteractionNotAllowed) },
            abrirNavegador: { _ in preconditionFailure("no debe abrir Google con el Llavero bloqueado") },
            clienteNuvex: nuvex)
        precondition(bloqueada.iniciarSesion() == nil && bloqueada.error != nil)
    }

    @MainActor
    private static func comprobarCierrePermisosCorreo() async throws {
        let original = Data(#"{"clienteID":"prueba.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"cuenta@example.invalid","permisos":["https://www.googleapis.com/auth/gmail.modify"]}"#.utf8)
        var persistido = original
        var borrados = 0
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (persistido, errSecSuccess) },
            escritorLlavero: { persistido = $0; return true },
            borradorLlavero: { borrados += 1; return true }, revocarToken: { _ in nil })
        let cerrada = await cuenta.cerrarSesion()
        let contenido = try JSONSerialization.jsonObject(with: persistido) as! [String: Any]
        precondition(cerrada && cuenta.estado == .desconectada && !cuenta.puedeModificarCorreo)
        precondition(contenido["permisos"] == nil && contenido["tokenRenovacion"] == nil && contenido["correo"] == nil)
        precondition(contenido["clienteID"] != nil && contenido["secreto"] != nil, "cerrar conserva el cliente")
        cuenta.recuperarDelLlavero(interactivo: false)
        precondition(cuenta.estado == .desconectada && !cuenta.puedeModificarCorreo)

        persistido = original
        cuenta.recuperarDelLlavero(interactivo: false)
        await cuenta.olvidarCliente()
        precondition(borrados == 1 && cuenta.estado == .sinCliente, "olvidar debe comparar también los permisos limpiados")

        let denegada = CuentaGoogle(lectorLlavero: { _ in (original, errSecSuccess) },
            escritorLlavero: { _ in false }, revocarToken: { _ in preconditionFailure("no revoca si no pudo cerrar localmente") })
        let rechazo = await denegada.cerrarSesion()
        precondition(!rechazo && denegada.correo != nil && denegada.puedeModificarCorreo,
                     "un guardado fallido conserva la sesión y sus metadatos reales")

        // La escritura se espera sin bloquear el hilo principal y, mientras
        // dura, ninguna otra operación de la cuenta se intercala con ella.
        var pendiente: CheckedContinuation<Bool, Never>?
        var escrituras = 0
        let lenta = CuentaGoogle(lectorLlavero: { _ in (original, errSecSuccess) },
            escritorLlavero: { _ in escrituras += 1; return await withCheckedContinuation { pendiente = $0 } },
            borradorLlavero: { preconditionFailure("no se borra durante otra escritura") },
            pedirTokens: { _ in preconditionFailure("no se renueva con la sesión que se está cerrando") },
            abrirNavegador: { _ in preconditionFailure("no se inicia OAuth durante una escritura") },
            revocarToken: { _ in nil })
        let cierre = Task { await lenta.cerrarSesion() }
        for _ in 0..<20 where pendiente == nil { await Task.yield() }
        precondition(pendiente != nil && lenta.escribiendoLlavero, "la escritura queda en curso sin bloquear")
        let renovacion = Task { () -> Bool in
            do { _ = try await lenta.tokenAcceso(); return false }
            catch ErrorGoogle.sinSesion { return true }
            catch { return false }
        }
        await Task.yield()
        let otroCliente = await lenta.guardarCliente(id: "otro.apps.googleusercontent.com", secreto: "ficticio")
        let otroCierre = await lenta.cerrarSesion()
        await lenta.olvidarCliente()
        precondition(!otroCliente && !otroCierre && lenta.iniciarSesion() == nil && escrituras == 1,
                     "durante una escritura no empieza otra ni se inicia sesión")
        pendiente?.resume(returning: true)
        let cerradaLenta = await cierre.value
        precondition(cerradaLenta && !lenta.escribiendoLlavero && lenta.estado == .desconectada)
        let sinRenovar = await renovacion.value
        precondition(sinRenovar, "un token pedido durante el cierre no recupera el acceso")

        let caducada = CuentaGoogle(lectorLlavero: { _ in (original, errSecSuccess) },
            pedirTokens: { _ in throw ErrorGoogle.respuesta("invalid_grant") })
        do { _ = try await caducada.tokenAcceso(); preconditionFailure("se esperaba caducidad") }
        catch ErrorGoogle.caducada {}
        precondition(!caducada.puedeModificarCorreo && caducada.mensajePapeleraPendiente.contains("caducó")
                     && caducada.mensajePapeleraPendiente.contains("iniciar sesión"))
        precondition(!caducada.mensajePapeleraPendiente.contains("Falta autorizar"))
    }
}
