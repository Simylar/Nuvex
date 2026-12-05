import Foundation
import Security
import LocalAuthentication

// MARK: - Llavero de macOS

extension VPNModel {
    nonisolated static func guardarEnLlavero(_ password: String, profile: VPNProfile) throws {
        let service = "nuvex.\(profile.id)"
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: profile.username]
        let data = Data(password.utf8)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrLabel as String: profile.etiquetaLlavero]
        let update = LlaveroSistema.actualizar(query, attributes)
        if update == errSecItemNotFound {
            var item = query
            item.merge(attributes) { _, nuevo in nuevo }
            let added = LlaveroSistema.agregar(item)
            guard added == errSecSuccess else { throw ErrorVPN(mensaje: "El Llavero devolvió \(added)") }
        } else if update != errSecSuccess {
            throw ErrorVPN(mensaje: "El Llavero devolvió \(update)")
        }
    }

    /// Mantiene el nombre visible del Llavero sincronizado aunque al guardar
    /// el perfil no se haya escrito una contraseña nueva.
    nonisolated static func actualizarEtiquetaDelLlavero(profile: VPNProfile) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "nuvex.\(profile.id)",
                                    kSecAttrAccount as String: profile.username]
        let status = LlaveroSistema.actualizar(query, [kSecAttrLabel as String: profile.etiquetaLlavero])
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ErrorVPN(mensaje: "No se pudo actualizar el nombre visible de la contraseña de \(profile.name).")
        }
    }

    nonisolated static func eliminarDelLlavero(profile: VPNProfile) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "nuvex.\(profile.id)",
                                    kSecAttrAccount as String: profile.username]
        let status = LlaveroSistema.borrar(query)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ErrorVPN(mensaje: "No se pudo retirar del Llavero la contraseña anterior de \(profile.name).")
        }
    }

    nonisolated static func passwordStatus(id: String, username: String) -> PasswordStatus {
        guard !username.isEmpty else { return .missing }
        switch LlaveroSistema.estadoSinLeer(servicio: "nuvex.\(id)", cuenta: username, entorno: Paths.environment) {
        case -1: return .error(-1)
        case 0: return .saved
        case 44: return .missing
        case let code: return .error(code)
        }
    }

    nonisolated static func leerDelLlavero(id: String, name: String,
                                            reason: String? = nil,
                                            intentoConexion: String? = nil,
                                            sinInteraccion: Bool = false) async throws -> String {
        let userResult = try ejecutar(args: ["config", "get", id, "username"])
        guard userResult.codigo == 0 else { throw ErrorVPN(mensaje: "Falta el usuario de \(id)") }
        // El comando añade un salto de línea; los espacios del usuario forman
        // parte de la clave exacta con la que se guardó su contraseña.
        var username = userResult.salida
        if username.hasSuffix("\n") { username.removeLast() }
        guard !username.isEmpty else { throw ErrorVPN(mensaje: "Falta el usuario de \(id)") }
        if case .missing = passwordStatus(id: id, username: username) {
            throw ErrorVPN(mensaje: "No hay contraseña guardada para \(name). Agrégala en Ajustes.",
                           fallo: Fallo(titulo: "Falta la contraseña", detalle: "No hay contraseña guardada en el Llavero para esta conexión.", accion: .ajustes("Añadir…"), codigo: .credencial))
        }
        if sinInteraccion {
            guard !SecurityPreferences.needsInitialConfirmation() else {
                throw ErrorVPN(mensaje: "Conecta una vez desde el menú de Nuvex para confirmar el acceso con macOS.")
            }
        } else {
            try await confirmarUsoInicial(razon: reason ?? "Usar la contraseña guardada para conectar a \(name)",
                                          intentoConexion: intentoConexion)
        }
        let context = LAContext()
        context.interactionNotAllowed = sinInteraccion
        if let intentoConexion {
            IntentosConexion.registrarContexto(intentoConexion, contexto: context)
        }
        defer {
            if let intentoConexion {
                IntentosConexion.retirarContexto(intentoConexion, contexto: context)
            }
        }
        let service = "nuvex.\(id)"
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: username,
                                    kSecReturnData as String: true,
                                    kSecUseAuthenticationContext as String: context,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = LlaveroSistema.copiar(query, &result)
        if status == errSecSuccess, let data = result as? Data,
           let password = String(data: data, encoding: .utf8), !password.isEmpty {
            return password
        }
        if status == errSecUserCanceled {
            throw ErrorVPN(mensaje: "Se canceló el acceso al Llavero para \(name).",
                           fallo: Fallo(titulo: "Acceso al Llavero cancelado", detalle: "Vuelve a conectar cuando puedas permitir el acceso a la contraseña.", accion: .reintentar("Reintentar")))
        }
        if sinInteraccion, status == errSecInteractionNotAllowed || status == errSecAuthFailed {
            throw ErrorVPN(mensaje: "El Llavero necesita tu autorización.",
                           fallo: Fallo(titulo: "Permite el acceso a la contraseña",
                                        detalle: "Pulsa Conectar para desbloquear el Llavero o autorizar el acceso de Nuvex.",
                                        accion: .reintentar("Conectar")))
        }
        if status == errSecDecode {
            // Con el almacén legible, solo está dañada esta entrada: volver a
            // escribir la contraseña la sustituye sin necesidad de abrirla.
            guard AlmacenSecretos.compartido.ilegible else {
                Log.escribir("almacen entrada=danada perfil=\(id)")
                throw ErrorVPN(mensaje: "La contraseña guardada de \(name) está dañada.",
                               fallo: Fallo(titulo: "La contraseña guardada está dañada",
                                            detalle: "Vuelve a escribir la contraseña de esta conexión en Ajustes; las demás no cambian.",
                                            accion: .ajustes("Contraseña…"), codigo: .credencial))
            }
            throw ErrorVPN(mensaje: "No se pudieron abrir las contraseñas guardadas de Nuvex.",
                           fallo: .almacenIlegible)
        }
        if status == errSecItemNotFound {
            throw ErrorVPN(mensaje: "No hay contraseña guardada para \(name). Agrégala en Ajustes.",
                           fallo: Fallo(titulo: "Falta la contraseña", detalle: "No hay contraseña guardada en el Llavero para esta conexión.", accion: .ajustes("Añadir…"), codigo: .credencial))
        }
        if status == errSecSuccess {
            throw ErrorVPN(mensaje: "La entrada del Llavero de \(name) no contiene una contraseña válida.",
                           fallo: Fallo(titulo: "Contraseña guardada no válida", detalle: "Vuelve a guardar la contraseña en Ajustes.", accion: .ajustes("Contraseña…"), codigo: .credencial))
        }
        Log.escribir("llavero leer perfil=\(id) codigo=\(status)")
        throw ErrorVPN(mensaje: "No se pudo usar la contraseña de \(name). Desbloquea el Llavero y vuelve a intentarlo.",
                       fallo: Fallo(titulo: "No se pudo usar la contraseña", detalle: "macOS no dejó leer la contraseña guardada. Desbloquea el Llavero o vuelve a escribirla en la conexión.", accion: .ajustes("Contraseña…"), codigo: .credencial))
    }

    nonisolated static func confirmarUsoInicial(razon: String, intentoConexion: String? = nil) async throws {
        try await ConfirmacionInicial.shared.confirmar {
            EntornoNuvex.exigirMacReal("pedir Touch ID o la contraseña del equipo")
            let context = LAContext()
            if let intentoConexion { IntentosConexion.registrarContexto(intentoConexion, contexto: context) }
            defer {
                if let intentoConexion { IntentosConexion.retirarContexto(intentoConexion, contexto: context) }
            }
            var policyError: NSError?
            let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                             error: &policyError)
                ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
            guard context.canEvaluatePolicy(policy, error: &policyError) else {
                throw ErrorVPN(mensaje: "macOS no puede confirmar tu identidad. Revisa Touch ID o la contraseña del equipo en Ajustes del Sistema.",
                               fallo: Fallo(titulo: "macOS no puede confirmar tu identidad", detalle: "Revisa Touch ID o la contraseña del equipo en Ajustes del Sistema.", accion: .reintentar("Reintentar")))
            }
            do {
                try await context.evaluatePolicy(policy,
                    localizedReason: razon)
            } catch {
                throw ErrorVPN(mensaje: "Se canceló o falló la confirmación de macOS.",
                               fallo: Fallo(titulo: "Confirmación cancelada", detalle: "Se canceló o falló la confirmación de macOS con Touch ID o la contraseña del equipo.", accion: .reintentar("Reintentar")))
            }
        }
    }

    /// Contraseñas de varias conexiones para exportarlas. Pide una sola
    /// confirmación de la persona (Touch ID o la contraseña del equipo) para
    /// todo el lote. Las que no estén guardadas no se incluyen.
    nonisolated static func leerParaExportar(_ perfiles: [VPNProfile], razon: String) async throws -> [String: String] {
        EntornoNuvex.exigirMacReal("pedir Touch ID o la contraseña del equipo para exportar")
        let contexto = LAContext()
        do {
            try await contexto.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: razon)
        } catch {
            throw ErrorVPN(mensaje: "Se canceló la confirmación; no se exportaron contraseñas.")
        }
        var resultado: [String: String] = [:]
        for perfil in perfiles where !perfil.username.isEmpty {
            let consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                           kSecAttrService as String: "nuvex.\(perfil.id)",
                                           kSecAttrAccount as String: perfil.username,
                                           kSecReturnData as String: true,
                                           kSecUseAuthenticationContext as String: contexto,
                                           kSecMatchLimit as String: kSecMatchLimitOne]
            var dato: CFTypeRef?
            let estado = LlaveroSistema.copiar(consulta, &dato)
            if estado == errSecSuccess,
               let datos = dato as? Data, let password = String(data: datos, encoding: .utf8), !password.isEmpty {
                resultado[perfil.id] = password
            } else if estado != errSecItemNotFound {
                Log.escribir("exportacion llavero perfil=\(perfil.id) codigo=\(estado)")
                throw ErrorVPN(mensaje: "No se pudo leer la contraseña de \(perfil.name). No se exportaron contraseñas.")
            }
        }
        return resultado
    }
}
