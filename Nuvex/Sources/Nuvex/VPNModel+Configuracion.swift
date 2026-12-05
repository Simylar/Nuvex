import AppKit

/// Carga y guardado de las conexiones: perfiles, estado de las contraseñas,
/// vínculos de credenciales, restauración de copias y resultado de cada
/// guardado (las decisiones viven en `CoordinadorGuardado`).
extension VPNModel {
    func cargarConfiguracion() {
        #if DEBUG
        if esMuestra { return }
        #endif
        guard !cargandoConfiguracion, !guardandoConfiguracion else { return }
        cargandoConfiguracion = true
        let errorAnterior = errorCargaConfiguracion
        errorCargaConfiguracion = nil
        let pendientesRegistro = vinculosPorRegistrar
        Task.detached(priority: .utility) {
            let result = try? Self.ejecutar(args: ["config", "list"])
            guard let result, result.codigo == 0,
                  let data = result.salida.data(using: .utf8),
                  let profiles = try? JSONDecoder().decode([VPNProfile].self, from: data) else {
                // nuvexconfig.py rechaza versiones de profiles.json que no conoce:
                // los guardó una Nuvex más nueva y no deben sobrescribirse.
                let masNuevos = result?.error.contains("versión de configuración no compatible") == true
                await MainActor.run {
                    self.cargandoConfiguracion = false
                    self.datosMasNuevos = masNuevos
                    self.avisar(masNuevos
                        ? "Tus conexiones las guardó una versión más nueva de Nuvex. Actualiza Nuvex para usarlas; no se modificarán."
                        : "No se pudo leer la configuración.", accion: masNuevos ? .buscarActualizacion : nil)
                    self.errorCargaConfiguracion = self.ultimoError
                }
                return
            }
            let statuses = Dictionary(uniqueKeysWithValues: profiles.map {
                ($0.id, Self.passwordStatus(id: $0.id, username: $0.username))
            })
            let lectura = RegistroVinculos.leerRegistro(Self.archivoVinculos)
            if lectura == .danado {
                // No se adivina a qué destino pertenece cada contraseña: se
                // pedirán de nuevo antes de usarlas.
                Log.escribir("credenciales estado=registro_danado")
                RegistroVinculos.apartar(Self.archivoVinculos)
            }
            var vinculos = RegistroVinculos.inicial(lectura, perfiles: profiles, estados: statuses)
            let completado = RegistroVinculos.completarPendientes(vinculos, pendientes: pendientesRegistro,
                                                                  perfiles: profiles, estados: statuses)
            var siguenPendientes = completado.vigentes
            if lectura != .valido(vinculos) || !completado.vigentes.isEmpty {
                do {
                    try RegistroVinculos.escribir(completado.vinculos, en: Self.archivoVinculos)
                    vinculos = completado.vinculos
                    siguenPendientes = [:]
                } catch {
                    // Sin escribir, memoria y disco siguen tratándolas como desconocidas.
                    Log.escribir("credenciales estado=vinculos_no_guardados")
                }
            }
            await MainActor.run {
                self.cargandoConfiguracion = false
                if self.ultimoError == errorAnterior { self.ultimoError = nil }
                self.errorCargaConfiguracion = nil
                let primeraCarga = !self.configuracionCargada
                self.profiles = profiles
                self.passwordStatuses = statuses
                self.vinculos = vinculos
                self.vinculosPorRegistrar = siguenPendientes
                self.configuracionCargada = true
                self.datosMasNuevos = false
                self.chequeo?.revisar(self)
                // Una app de barra de menús no abre ventanas por sí sola: sin
                // conexiones, la bienvenida explica dónde está y qué hacer.
                if primeraCarga && profiles.isEmpty { Bienvenida.mostrar(modelo: self) }
            }
        }
    }

    /// Guarda una sola conexión conservando las demás tal como están.
    func guardarConexion(_ perfil: VPNProfile, password: String?,
                         alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)? = nil) {
        var lista = profiles
        if let i = lista.firstIndex(where: { $0.id == perfil.id }) { lista[i] = perfil }
        else { lista.append(perfil) }
        var passwords: [String: String] = [:]
        if let password, !password.isEmpty { passwords[perfil.id] = password }
        guardarPerfiles(lista, passwords: passwords, alFinalizar: alFinalizar)
    }

    nonisolated static var archivoVinculos: URL {
        URL(fileURLWithPath: Paths.userHome + "/Library/Application Support/Nuvex/credenciales.json")
    }

    func eliminarConexion(_ id: String) {
        guardarPerfiles(profiles.filter { $0.id != id }, passwords: [:])
    }

    /// Vuelve a la configuración de una copia de seguridad. Antes guarda una
    /// copia del estado actual, para poder deshacerlo.
    func restaurarCopia(_ copia: CopiaSeguridad,
                       alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)? = nil) {
        func rechazar(_ detalle: String) {
            ultimoError = detalle
            alFinalizar?(ResultadoGuardado(id: UUID(), resumen: .init(conexiones: .fallo(detalle)), idsConfirmados: []))
        }
        guard !ocupado, !hayAlgunaConectada, !datosMasNuevos, Preferencias.shared.soloLectura == nil else {
            rechazar("Termina las operaciones y desconecta las VPN antes de restaurar. Los perfiles y ajustes actuales deben poder modificarse.")
            return
        }
        do {
            let preparacion = try PreparacionRestauracion.leer(en: copia.url)
            _ = try Migraciones.crearCopia(etiqueta: "antes-de-restaurar", base: Preferencias.directorio,
                                           perfiles: URL(fileURLWithPath: Paths.perfiles))
            guardarPerfiles(preparacion.perfiles, passwords: [:], ajustes: preparacion.ajustes,
                            politica: .retirarAnterior, alFinalizar: alFinalizar)
        } catch {
            rechazar("No se inició la restauración: \(error.localizedDescription)")
        }
    }

    func guardarPerfiles(_ profiles: [VPNProfile], passwords: [String: String],
                         ajustes: AjustesDelGuardado = .conservar,
                         politica: PoliticaCredencial = .exigirNueva,
                         alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)? = nil) {
        let operacion = UUID()
        func rechazar(_ detalle: String) {
            ultimoError = detalle
            alFinalizar?(ResultadoGuardado(id: operacion,
                resumen: ResumenGuardado(conexiones: .fallo(detalle)), idsConfirmados: []))
        }
        guard configuracionCargada, errorCargaConfiguracion == nil, !cargandoConfiguracion else {
            rechazar("Primero vuelve a cargar tus conexiones. Nuvex no puede modificarlas sin comprobar los datos guardados.")
            return
        }
        guard !guardandoConfiguracion, !instalandoAyudante, !hayConectando,
              recuperando.isEmpty, desconectando.isEmpty else {
            rechazar("Espera a que termine la operación en curso antes de cambiar las conexiones.")
            return
        }
        guard !datosMasNuevos else {
            rechazar("Tus conexiones las guardó una versión más nueva de Nuvex. Actualiza Nuvex para cambiarlas.")
            return
        }
        let profiles = profiles.map(\.normalizado)
        do { try Validacion.validarColeccion(profiles) }
        catch { rechazar(error.localizedDescription); return }
        let migrations = profiles.compactMap { profile -> (old: VPNProfile, new: VPNProfile)? in
            // Solo se corrigen los espacios del usuario: mismo servidor y una
            // contraseña cuyo destino está confirmado.
            guard let previous = self.profiles.first(where: { $0.id == profile.id }),
                  previous.username != profile.username,
                  previous.username.trimmingCharacters(in: .whitespacesAndNewlines) == profile.username,
                  IdentidadCredencial.servidorCanonico(previous.server) == IdentidadCredencial.servidorCanonico(profile.server),
                  VinculoCredencial.vigente(perfil: previous, vinculo: vinculos[profile.id]),
                  passwords[profile.id, default: ""].isEmpty else { return nil }
            return (previous, profile)
        }
        // La contraseña guardada pertenece a un servidor y un usuario. Un cambio
        // de destino exige una contraseña nueva (alta y edición) o retira la
        // anterior (importación y restauración); nunca la reutiliza.
        let plan = PlanCredenciales.calcular(anteriores: self.profiles, nuevos: profiles, contrasenas: passwords,
                                             estados: passwordStatuses, vinculos: vinculos, politica: politica)
        if let rechazo = plan.rechazo {
            rechazar(rechazo)
            return
        }
        if politica == .exigirNueva {
            for profile in profiles {
                if let previous = self.profiles.first(where: { $0.id == profile.id }),
                   previous.username != profile.username,
                   passwords[profile.id, default: ""].isEmpty,
                   !migrations.contains(where: { $0.new.id == profile.id }) {
                    rechazar("Al cambiar el usuario de \(profile.name), escribe la contraseña del nuevo usuario.")
                    return
                }
            }
        }
        let vinculosPrevios = vinculos
        // Una contraseña nueva sustituye a la que quedó sin registrar.
        let pendientesRegistro = vinculosPorRegistrar.filter { passwords[$0.key, default: ""].isEmpty }
        if profiles != self.profiles, let active = vpns.first(where: { $0.connected }) {
            rechazar("Desconecta \(active.name) antes de cambiar las conexiones. Puedes actualizar las contraseñas sin desconectarte.")
            return
        }
        guard let data = try? JSONEncoder().encode(profiles),
              let json = String(data: data, encoding: .utf8),
              let anteriores = try? JSONEncoder().encode(self.profiles),
              let jsonAnterior = String(data: anteriores, encoding: .utf8) else {
            rechazar("No se pudieron preparar las conexiones para guardarlas.")
            return
        }
        let previousProfiles = self.profiles
        // Sin conexiones no hace falta pedir autorización para el ayudante.
        let shouldInstall = !profiles.isEmpty &&
            (profiles != previousProfiles || vpns.isEmpty || vpns.contains { !$0.helperReady })
        let canInstallNow = !hayAlgunaConectada
        guardandoConfiguracion = true
        guardadosIniciados &+= 1
        mensajeConfiguracion = nil
        resumenGuardado = ResumenGuardado(conexiones: .enCurso)
        ultimoError = nil
        // Antes de escribir una contraseña, su vínculo queda «desconocido» en
        // disco. Si el guardado se interrumpe o no se confirma, esa contraseña
        // no se usará con ningún destino hasta volver a escribirla.
        var vinculosEnCurso = vinculosPrevios
        for profile in profiles where !passwords[profile.id, default: ""].isEmpty
            || migrations.contains(where: { $0.new.id == profile.id }) {
            vinculosEnCurso[profile.id] = .desconocida
        }
        let preRegistro = vinculosEnCurso
        let coordinador = CoordinadorGuardado(
            profiles: profiles, passwords: passwords, ajustes: ajustes, politica: politica, migrations: migrations,
            plan: plan, vinculosPrevios: vinculosPrevios, pendientesRegistro: pendientesRegistro,
            preRegistro: preRegistro, previousProfiles: previousProfiles, json: json, jsonAnterior: jsonAnterior,
            shouldInstall: shouldInstall, canInstallNow: canInstallNow)
        Task.detached(priority: .userInitiated) {
            let salida = await coordinador.ejecutar()
            await MainActor.run {
                self.aplicarGuardado(salida, operacion: operacion, profiles: profiles, previousProfiles: previousProfiles,
                                     ajustes: ajustes, shouldInstall: shouldInstall, canInstallNow: canInstallNow,
                                     alFinalizar: alFinalizar)
            }
        }
    }

    /// Aplica en el hilo principal el resultado del coordinador de guardado.
    private func aplicarGuardado(_ salida: CoordinadorGuardado.Salida, operacion: UUID, profiles: [VPNProfile],
                                 previousProfiles: [VPNProfile], ajustes: AjustesDelGuardado,
                                 shouldInstall: Bool, canInstallNow: Bool,
                                 alFinalizar: (@MainActor @Sendable (ResultadoGuardado) -> Void)?) {
        guardandoConfiguracion = false
        switch salida {
        case .revertido(let estadosPrevios, let vinculosRevertidos, let detalle):
            mensajeConfiguracion = nil
            passwordStatuses = estadosPrevios
            vinculos = vinculosRevertidos
            let resumen = ResumenGuardado(conexiones: .fallo(detalle))
            resumenGuardado = resumen
            ultimoError = detalle
            refrescar()
            alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: []))
        case .fallido(let failure, let recuperacionFallida):
            mensajeConfiguracion = nil
            let resumen = ResumenGuardado(conexiones: recuperacionFallida ? .pendiente(failure) : .fallo(failure))
            resumenGuardado = resumen
            avisar(recuperacionFallida ? failure : "No se guardaron los cambios: \(failure)", accion: .abrirAjustes(nil))
            if recuperacionFallida { cargarConfiguracion() }
            alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: []))
        case .guardado(let g):
            let keychainErrors = g.erroresLlavero
            let resumen = g.resumen
            resumenGuardado = resumen
            let keychainError = keychainErrors.isEmpty ? nil :
                "Se guardaron las conexiones, pero hubo errores en el Llavero: \(keychainErrors.joined(separator: " "))"
            avisar(keychainError, accion: .abrirAjustes(nil))
            mensajeConfiguracion = keychainErrors.isEmpty ?
                (shouldInstall ? (canInstallNow ? "Cambios guardados. Aplicando…" :
                    "Cambios guardados. Nuvex preparará el ayudante al volver a conectar.") :
                    "Cambios guardados.") : nil
            mensajeAyudante = nil
            for previo in previousProfiles where !ajustes.esRestauracion && !profiles.contains(where: { $0.id == previo.id }) {
                Preferencias.shared.olvidarConexion(previo.id)
            }
            self.profiles = profiles
            passwordStatuses = g.estados
            vinculos = g.vinculos
            vinculosPorRegistrar = g.porRegistrar
            for id in g.contrasenasGuardadas { estados.removeValue(forKey: id) }
            for id in EstadoUI.erroresResueltos(estados, antes: previousProfiles, despues: profiles) {
                estados.removeValue(forKey: id)
            }
            refrescar()
            if shouldInstall && g.prepararAhora {
                instalarAyudante(desdeGuardado: true, errorPrevio: keychainError, alTerminar: { paso in
                    var final = resumen
                    final.ayudante = paso
                    alFinalizar?(ResultadoGuardado(id: operacion, resumen: final, idsConfirmados: Set(profiles.map(\.id))))
                })
            } else {
                alFinalizar?(ResultadoGuardado(id: operacion, resumen: resumen, idsConfirmados: Set(profiles.map(\.id))))
            }
        }
    }
}
