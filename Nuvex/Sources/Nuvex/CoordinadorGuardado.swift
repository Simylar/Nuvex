import Foundation

/// Coordinador del guardado de conexiones: escribe perfiles, contraseñas y el
/// registro de vínculos fuera del hilo principal, en orden y con su
/// reversión. No toca el estado publicado; devuelve una `Salida` que
/// `VPNModel` aplica en el hilo principal.
struct CoordinadorGuardado: Sendable {
    let profiles: [VPNProfile]
    let passwords: [String: String]
    let ajustes: AjustesDelGuardado
    let politica: PoliticaCredencial
    let migrations: [(old: VPNProfile, new: VPNProfile)]
    let plan: PlanCredenciales
    let vinculosPrevios: [String: IdentidadCredencial]
    let pendientesRegistro: [String: IdentidadCredencial]
    let preRegistro: [String: IdentidadCredencial]
    let previousProfiles: [VPNProfile]
    let json: String
    let jsonAnterior: String
    let shouldInstall: Bool
    let canInstallNow: Bool

    struct Guardado: Sendable {
        let resumen: ResumenGuardado
        let estados: [String: PasswordStatus]
        let vinculos: [String: IdentidadCredencial]
        let porRegistrar: [String: IdentidadCredencial]
        let contrasenasGuardadas: Set<String>
        let erroresLlavero: [String]
        let prepararAhora: Bool
    }

    enum Salida: Sendable {
        /// Las conexiones se guardaron; puede haber errores de contraseñas.
        case guardado(Guardado)
        /// El cambio de destino no se aplicó y se recuperó la conexión anterior.
        case revertido(estados: [String: PasswordStatus], vinculos: [String: IdentidadCredencial], detalle: String)
        case fallido(detalle: String, recuperacionFallida: Bool)
    }

    func ejecutar() async -> Salida {
        var stagedMigrations: [VPNProfile] = []
        var configurationSaved = false
        var pasoAjustes: ResumenGuardado.Paso = .noAplica
        do {
            if preRegistro != vinculosPrevios {
                do { try RegistroVinculos.escribir(preRegistro, en: VPNModel.archivoVinculos) }
                catch {
                    throw ErrorVPN(mensaje: "No se pudo preparar el registro de contraseñas de Nuvex. Revisa el acceso a la carpeta de datos de Nuvex y vuelve a intentarlo.")
                }
            }
            for migration in migrations {
                guard VPNModel.passwordStatus(id: migration.old.id, username: migration.new.username) == .missing else {
                    throw ErrorVPN(mensaje: "Ya existe una contraseña para el usuario corregido de \(migration.new.name). Escribe la contraseña en Ajustes para elegir cuál conservar.")
                }
                let password = try await VPNModel.leerDelLlavero(id: migration.old.id,
                    name: migration.old.name,
                    reason: "Migrar la contraseña guardada de \(migration.old.name) al usuario corregido")
                try VPNModel.guardarEnLlavero(password, profile: migration.new)
                stagedMigrations.append(migration.new)
                guard VPNModel.passwordStatus(id: migration.new.id, username: migration.new.username) == .saved else {
                    throw ErrorVPN(mensaje: "No se pudo verificar la contraseña migrada de \(migration.new.name).")
                }
            }
            if ajustes.esRestauracion {
                try await PersistenciaRestauracion.aplicar(
                    perfiles: { try Self.escribirPerfiles(json) },
                    ajustes: {
                        _ = try await ajustes.aplicar(en: Preferencias.shared, ids: Set(profiles.map(\.id)))
                    },
                    revertir: { try Self.escribirPerfiles(jsonAnterior) })
                pasoAjustes = .hecho
            } else {
                try Self.escribirPerfiles(json)
            }
            configurationSaved = true
            var keychainErrors: [String] = []
            var savedPasswordIDs = Set(migrations.map { $0.new.id })
            for profile in profiles {
                if let password = passwords[profile.id], !password.isEmpty {
                    do {
                        try VPNModel.guardarEnLlavero(password, profile: profile)
                        savedPasswordIDs.insert(profile.id)
                    }
                    catch { keychainErrors.append("No se guardó la contraseña de \(profile.name).") }
                }
            }
            // Un cambio de destino cuya contraseña nueva no se pudo escribir
            // no se aplica: se recupera la conexión anterior con su acceso.
            let destinoSinContrasena = plan.identidadCambiada.filter {
                !passwords[$0, default: ""].isEmpty && !savedPasswordIDs.contains($0)
            }
            if politica == .exigirNueva, !ajustes.esRestauracion, !destinoSinContrasena.isEmpty {
                var revertido = true
                do { try Self.escribirPerfiles(jsonAnterior) } catch { revertido = false }
                if revertido {
                    // Una contraseña nueva escrita para un destino que no se
                    // aplicó no debe quedar asociada al perfil anterior: su
                    // vínculo queda desconocido aunque no se pueda borrar.
                    // Con el mismo usuario reemplazó a la anterior, así que
                    // esa contraseña hay que volver a escribirla.
                    var vinculosRevertidos = vinculosPrevios
                    var reescribir: [String] = []
                    for id in savedPasswordIDs {
                        guard let previo = previousProfiles.first(where: { $0.id == id }) else { continue }
                        if plan.identidadCambiada.contains(id) {
                            vinculosRevertidos[id] = .desconocida
                            if let nuevo = profiles.first(where: { $0.id == id }) {
                                try? VPNModel.eliminarDelLlavero(profile: nuevo)
                                if nuevo.username == previo.username { reescribir.append(previo.name) }
                            }
                        } else {
                            vinculosRevertidos[id] = IdentidadCredencial(previo)
                        }
                    }
                    do { try RegistroVinculos.escribir(vinculosRevertidos, en: VPNModel.archivoVinculos) }
                    catch { Log.escribir("credenciales estado=vinculos_no_guardados") }
                    let nombres = profiles.filter { destinoSinContrasena.contains($0.id) }.map(\.name)
                    let detalle = "No se aplicó el cambio de \(nombres.joined(separator: ", ")): no se pudo guardar la contraseña nueva en el Llavero. Se conserva la conexión anterior."
                        + (reescribir.isEmpty ? "" : " Vuelve a escribir la contraseña de \(reescribir.joined(separator: ", ")).")
                    let estadosPrevios = Dictionary(uniqueKeysWithValues: previousProfiles.map {
                        ($0.id, VPNModel.passwordStatus(id: $0.id, username: $0.username))
                    })
                    return .revertido(estados: estadosPrevios, vinculos: vinculosRevertidos, detalle: detalle)
                }
                keychainErrors.append("No se pudo recuperar la conexión anterior; Nuvex no usará la contraseña guardada con el destino nuevo.")
            }
            var vinculosNuevos = vinculosPrevios
            for previo in plan.retirar {
                do { try VPNModel.eliminarDelLlavero(profile: previo) }
                catch {
                    keychainErrors.append("No se pudo retirar la contraseña anterior de \(previo.name). Nuvex no la usará con el servidor nuevo.")
                }
            }
            // Mientras no haya contraseña nueva, el vínculo sigue en el destino
            // anterior: si la entrada no se pudo retirar, no se usará.
            for id in plan.identidadCambiada where !savedPasswordIDs.contains(id) {
                if vinculosNuevos[id] == nil, let previo = previousProfiles.first(where: { $0.id == id }) {
                    vinculosNuevos[id] = IdentidadCredencial(previo)
                }
            }
            if !ajustes.esRestauracion {
                do { pasoAjustes = try await ajustes.aplicar(en: Preferencias.shared, ids: Set(profiles.map(\.id))) }
                catch { pasoAjustes = .fallo(error.localizedDescription) }
            }
            if keychainErrors.isEmpty {
                for migration in migrations {
                    do { try VPNModel.eliminarDelLlavero(profile: migration.old) }
                    catch { keychainErrors.append("No se pudo retirar la entrada antigua del Llavero de \(migration.new.name).") }
                }
                for previous in previousProfiles where !profiles.contains(where: {
                    $0.id == previous.id && $0.username == previous.username
                }) && !migrations.contains(where: { $0.old.id == previous.id }) {
                    do { try VPNModel.eliminarDelLlavero(profile: previous) }
                    catch { keychainErrors.append(error.localizedDescription) }
                }
            }
            for profile in profiles {
                do { try VPNModel.actualizarEtiquetaDelLlavero(profile: profile) }
                catch {
                    // La etiqueta es metadato descriptivo: su fallo no debe
                    // invalidar una contraseña que sigue siendo utilizable.
                    Log.escribir("no se actualizó la etiqueta del Llavero de \(profile.id): \(error.localizedDescription)")
                }
            }
            let statuses = Dictionary(uniqueKeysWithValues: profiles.map {
                ($0.id, VPNModel.passwordStatus(id: $0.id, username: $0.username))
            })
            for profile in profiles where savedPasswordIDs.contains(profile.id) {
                if statuses[profile.id] != .saved {
                    // Se escribió una contraseña nueva que no se pudo
                    // confirmar: nunca se restaura el destino anterior.
                    keychainErrors.append("No se pudo confirmar la contraseña de \(profile.name) en el Llavero.")
                    vinculosNuevos[profile.id] = .desconocida
                } else {
                    vinculosNuevos[profile.id] = IdentidadCredencial(profile)
                }
            }
            vinculosNuevos = RegistroVinculos.completar(vinculosNuevos, perfiles: profiles, estados: statuses)
            let anteriores = RegistroVinculos.completarPendientes(vinculosNuevos, pendientes: pendientesRegistro,
                                                                  perfiles: profiles, estados: statuses)
            vinculosNuevos = anteriores.vinculos
            var porRegistrar: [String: IdentidadCredencial] = [:]
            do { try RegistroVinculos.escribir(vinculosNuevos, en: VPNModel.archivoVinculos) }
            catch {
                // En disco queda el pre-registro: las contraseñas nuevas
                // figuran como desconocidas. La memoria aplica lo mismo y
                // conserva qué destino tenían para registrarlo después.
                Log.escribir("credenciales estado=vinculos_no_guardados")
                for (id, identidad) in vinculosNuevos where identidad != .desconocida
                    && (preRegistro[id] == .desconocida || anteriores.vigentes[id] != nil) {
                    porRegistrar[id] = identidad
                }
                vinculosNuevos = preRegistro
                for id in porRegistrar.keys { vinculosNuevos[id] = .desconocida }
            }
            let pendientes = profiles.filter { plan.pendientes.contains($0.id) && !savedPasswordIDs.contains($0.id) }
            let sinRegistrar = profiles.filter { porRegistrar[$0.id] != nil }.map(\.name)
            let pasoContrasenas: ResumenGuardado.Paso = !keychainErrors.isEmpty
                ? .fallo(keychainErrors.joined(separator: " ") + " Vuelve a pulsar Guardar para reintentarlo.")
                : !sinRegistrar.isEmpty
                    ? .pendiente("La contraseña de \(sinRegistrar.joined(separator: ", ")) está en el Llavero, pero Nuvex no pudo anotar a qué servidor pertenece y no la usará hasta conseguirlo. Lo reintentará al abrir Ajustes o al guardar; si cierras Nuvex antes, vuelve a escribirla.")
                : !pendientes.isEmpty
                    ? .pendiente("Añade la contraseña de \(pendientes.map(\.name).joined(separator: ", ")): cambió su servidor o usuario y Nuvex no reutiliza la anterior.")
                : savedPasswordIDs.isEmpty ? .noAplica : .hecho
            let prepararAhora = canInstallNow && keychainErrors.isEmpty
            let pasoAyudante: ResumenGuardado.Paso = !shouldInstall ? .noAplica
                : prepararAhora ? .enCurso
                : .pendiente(keychainErrors.isEmpty
                    ? "Hay una VPN conectada; Nuvex lo preparará la próxima vez que conectes."
                    : "Primero vuelve a guardar la contraseña; después se preparará la conexión.")
            let resumen = ResumenGuardado(conexiones: .hecho, contrasenas: pasoContrasenas,
                ayudante: pasoAyudante, ajustes: pasoAjustes)
            return .guardado(.init(resumen: resumen, estados: statuses, vinculos: vinculosNuevos,
                                   porRegistrar: porRegistrar, contrasenasGuardadas: savedPasswordIDs,
                                   erroresLlavero: keychainErrors, prepararAhora: prepararAhora))
        } catch {
            var rollbackFailed = false
            let recuperacionFallida = error is PersistenciaRestauracion.RecuperacionFallida
            // Las contraseñas se escriben después de guardar las conexiones:
            // si no se llegó ahí, los vínculos anteriores siguen siendo ciertos.
            if !configurationSaved, preRegistro != vinculosPrevios {
                do { try RegistroVinculos.escribir(vinculosPrevios, en: VPNModel.archivoVinculos) }
                catch { Log.escribir("credenciales estado=vinculos_no_restaurados") }
            }
            if !configurationSaved && !recuperacionFallida {
                for profile in stagedMigrations.reversed() {
                    do { try VPNModel.eliminarDelLlavero(profile: profile) }
                    catch { rollbackFailed = true }
                }
            }
            let failure = error.localizedDescription + (rollbackFailed ?
                " También quedó una entrada nueva en el Llavero; revisa la contraseña de esta conexión antes de reintentar." : "")
            return .fallido(detalle: failure, recuperacionFallida: recuperacionFallida)
        }
    }

    private static func escribirPerfiles(_ json: String) throws {
        let resultado = try VPNModel.ejecutar(args: ["config", "set-all", json])
        guard resultado.codigo == 0 else {
            let detalle = resultado.error.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ErrorVPN(mensaje: detalle.isEmpty ? "No se guardaron las conexiones (código \(resultado.codigo))." : detalle)
        }
    }
}
