import Foundation

@main
struct ConfiguracionChecks {
    /// Exportar con contraseñas: perfil, vínculo y contraseña salen juntos.
    @MainActor
    static func comprobarExportacionCoherente() async throws {
        typealias E = ExportacionCoherente
        var perfil = VPNProfile(id: "exp", name: "Oficina", server: "vpn-a.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        let otra = VPNProfile(id: "otra", name: "Otra", server: "vpn-c.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        var guardados = 0
        var guardando = false
        func instantanea() -> E.Instantanea {
            .init(perfiles: [perfil, otra], vinculos: ["exp": IdentidadCredencial(perfil), "otra": .desconocida],
                  guardados: guardados, guardando: guardando)
        }
        // Caso normal: sin cambios se exportan solo las contraseñas vigentes.
        var leidos: [String] = []
        let normal = try await E.leer(antes: instantanea(), actual: { instantanea() }) { lote in
            leidos = lote.map(\.id)
            return Dictionary(uniqueKeysWithValues: lote.map { ($0.id, "valor-ficticio") })
        }
        precondition(leidos == ["exp"] && normal == ["exp": "valor-ficticio"],
                     "una contraseña sin vínculo vigente no se lee ni se exporta")

        // El lector se pausa (como la autorización de macOS); entretanto otro
        // guardado cambia el servidor conservando id y usuario.
        let antes = instantanea()
        var reanudar: CheckedContinuation<Void, Never>?
        let exportacion = Task { @MainActor in
            try await E.leer(antes: antes, actual: { instantanea() }) { lote in
                await withCheckedContinuation { reanudar = $0 }
                return Dictionary(uniqueKeysWithValues: lote.map { ($0.id, "valor-del-servidor-nuevo") })
            }
        }
        while reanudar == nil { await Task.yield() }
        guardados += 1
        perfil.server = "vpn-b.example.invalid:443"
        reanudar?.resume()
        do {
            _ = try await exportacion.value
            preconditionFailure("no se exporta una contraseña con el servidor anterior")
        } catch is E.Cambio {}

        // Un guardado que empieza y aún no cambia el perfil también invalida la lectura.
        perfil.server = "vpn-a.example.invalid:443"
        let previo = instantanea()
        do {
            _ = try await E.leer(antes: previo, actual: { instantanea() }) { _ in
                guardados += 1
                return [:]
            }
            preconditionFailure("un guardado iniciado durante la lectura invalida la exportación")
        } catch is E.Cambio {}
        // Con un guardado en curso no se empieza a leer.
        guardando = true
        do {
            _ = try await E.leer(antes: instantanea(), actual: { instantanea() }) { _ in
                preconditionFailure("no se pide autorización durante un guardado"); }
            preconditionFailure("la exportación espera a que termine el guardado")
        } catch is E.Cambio {}
    }

    @MainActor
    static func main() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-configuracion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try await comprobarExportacionCoherente()
        // «Añadir conexión» tras guardar y cancelar empieza un alta nueva; lo
        // escrito sin guardar o una conexión que se prepara se conservan.
        let alta = BorradorBienvenida()
        precondition(!alta.cumplido(guardado: false, enCurso: false), "lo escrito sin guardar se conserva")
        precondition(alta.cumplido(guardado: true, enCurso: false), "guardar → cancelar → cerrar → + abre un alta nueva")
        precondition(!alta.cumplido(guardado: true, enCurso: true), "una conexión que se está preparando se reanuda")
        alta.paso = .preparando
        precondition(!alta.cumplido(guardado: true, enCurso: false))
        let perfil = VPNProfile(id: "vpn-a", name: "Oficina", server: "vpn.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        let preferenciasCorreo = Preferencias(url: base.appendingPathComponent("lector/ajustes.json"))
        precondition(!preferenciasCorreo.modificarCorreo(de: "borrador", perfilGuardado: false) { $0 = .fortinet })
        precondition(preferenciasCorreo.ajustes.correo.isEmpty
                     && !FileManager.default.fileExists(atPath: base.appendingPathComponent("lector/ajustes.json").path))
        precondition(preferenciasCorreo.modificarCorreo(de: perfil.id, perfilGuardado: true) { $0 = .fortinet })
        let recargado = Preferencias(url: base.appendingPathComponent("lector/ajustes.json"))
        precondition(recargado.ajustes.correo[perfil.id] == .fortinet && recargado.ajustes.correo["borrador"] == nil)
        let urlBloqueada = base.appendingPathComponent("solo-lectura.json")
        let datosBloqueados = Data(#"{"version":999,"correo":{}}"#.utf8)
        try datosBloqueados.write(to: urlBloqueada)
        let preferenciasFuturas = Preferencias(url: urlBloqueada)
        precondition(preferenciasFuturas.soloLectura != nil)
        precondition(!preferenciasFuturas.modificarCorreo(de: perfil.id, perfilGuardado: true) { $0 = .fortinet })
        let despuesDelRechazo = try Data(contentsOf: urlBloqueada)
        precondition(despuesDelRechazo == datosBloqueados)
        let urlFallo = base.appendingPathComponent("obstaculo/ajustes.json")
        let falloEscritura = Preferencias(url: urlFallo)
        try Data("archivo".utf8).write(to: base.appendingPathComponent("obstaculo"))
        precondition(!falloEscritura.modificarCorreo(de: perfil.id, perfilGuardado: true) { $0 = .fortinet })
        precondition(falloEscritura.ajustes.correo.isEmpty)
        // El primer uso conserva datos ante fallos y distingue guardar de
        // estar preparado: nunca infiere éxito de la existencia de un perfil.
        let borrador = BorradorBienvenida()
        borrador.perfil = perfil
        borrador.password = "contrasena-de-prueba"
        borrador.paso = .preparando
        borrador.completar(ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .fallo("Sin acceso al archivo")), idsConfirmados: []))
        precondition(borrador.paso == .formulario && !borrador.password.isEmpty)
        precondition(borrador.perfil == perfil)
        borrador.completar(ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .hecho, contrasenas: .fallo("Llavero bloqueado")),
            idsConfirmados: [perfil.id]))
        precondition(borrador.paso == .formulario && !borrador.password.isEmpty)
        borrador.completar(ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .hecho, contrasenas: .hecho), idsConfirmados: ["otra"]))
        precondition(borrador.paso == .formulario && !borrador.password.isEmpty)
        borrador.completar(ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .hecho, contrasenas: .hecho, ayudante: .fallo("Autorización cancelada")),
            idsConfirmados: [perfil.id]))
        precondition(borrador.paso == .guardada && borrador.password.isEmpty)
        precondition(borrador.resumen?.hayProblemas == true)

        precondition(!borrador.completar(ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .hecho, contrasenas: .hecho, ayudante: .fallo("Cancelado")),
            idsConfirmados: [perfil.id])), "cancelar el permiso no debe generar otro diálogo automático")
        let completo = ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .hecho, contrasenas: .hecho, ayudante: .hecho), idsConfirmados: [perfil.id])
        precondition(borrador.completar(completo), "guardar y preparar debe dar paso a conectar")
        let reutilizada = ResultadoGuardado(id: UUID(),
            resumen: .init(conexiones: .hecho, contrasenas: .noAplica, ayudante: .hecho), idsConfirmados: [perfil.id])
        precondition(!borrador.completar(reutilizada), "no se puede suponer que existe una contraseña")
        precondition(borrador.completar(reutilizada, contrasenaDisponible: true))
        precondition(borrador.tieneAvance)
        precondition(!BorradorBienvenida().tieneAvance)
        let avanzado = BorradorBienvenida()
        avanzado.perfil.manageDNS = false
        precondition(avanzado.tieneAvance, "las opciones especiales también son avance")

        let copia = base.appendingPathComponent("copia")
        try FileManager.default.createDirectory(at: copia, withIntermediateDirectories: true)
        let archivoPerfiles = copia.appendingPathComponent("profiles.json")
        let archivoAjustes = copia.appendingPathComponent("ajustes.json")
        struct Archivo: Encodable { let version = 2; let profiles: [VPNProfile] }
        try JSONEncoder().encode(Archivo(profiles: [perfil])).write(to: archivoPerfiles)
        var antiguos = AjustesApp()
        antiguos.autorizarCapacidades()
        antiguos.correo[perfil.id] = .fortinet
        try ArchivoAjustes.escribir(antiguos, sobre: [:]).write(to: archivoAjustes)
        let plan = try PreparacionRestauracion.leer(en: copia)
        precondition(plan.perfiles == [perfil])

        let preferencias = Preferencias(url: base.appendingPathComponent("actual/ajustes.json"))
        precondition(preferencias.modificar {
            $0.revocarCapacidades()
            $0.bloqueadasParaAsistentes = [perfil.id, "privada"]
            $0.avisarAccionesAsistentes = false
            $0.correo["otra"] = .fortinet
        })
        _ = try plan.ajustes.aplicar(en: preferencias, ids: [perfil.id])
        precondition(preferencias.ajustes.politicaAsistentes == .noPermitir)
        precondition(preferencias.ajustes.autorizacionRevocada && preferencias.ajustes.capacidadesAutorizadas.isEmpty)
        precondition(preferencias.ajustes.bloqueadasParaAsistentes == [perfil.id, "privada"])
        precondition(!preferencias.ajustes.avisarAccionesAsistentes)
        precondition(preferencias.ajustes.correo == [perfil.id: .fortinet])
        precondition(Preferencias(url: base.appendingPathComponent("actual/ajustes.json")).ajustes == preferencias.ajustes)

        let truncado = base.appendingPathComponent("ajustes-truncados.json")
        try Data().write(to: truncado)
        let bloqueadas = Preferencias(url: truncado)
        precondition(bloqueadas.soloLectura != nil, "un archivo vacío no debe sustituir las decisiones del usuario por valores iniciales")
        precondition(!bloqueadas.modificar { $0.autorizarCapacidades() })
        let intactos = try Data(contentsOf: truncado)
        precondition(intactos.isEmpty, "un archivo corrupto no se sobrescribe")
        for version in ["0", "-1", String(Int.min), "true", #""incorrecta""#] {
            let original = Data("{\"version\":\(version)}".utf8)
            try original.write(to: truncado)
            let malformadas = Preferencias(url: truncado)
            precondition(malformadas.soloLectura != nil, "una versión inválida se rechaza antes de migrar")
            precondition(!malformadas.modificar { $0.autorizarCapacidades() })
            let conservados = try Data(contentsOf: truncado)
            precondition(conservados == original)
        }

        // No se inicia una restauración con una copia corrupta o más nueva.
        for datos in [Data(), Data("invalido".utf8), Data(#"{"version":99}"#.utf8)] {
            try datos.write(to: archivoAjustes)
            do { _ = try PreparacionRestauracion.leer(en: copia); preconditionFailure("se esperaba rechazar la copia") }
            catch { }
        }
        try FileManager.default.removeItem(at: archivoAjustes)
        let sinAjustes = try PreparacionRestauracion.leer(en: copia)
        precondition(preferencias.modificar { $0.correo["otra"] = .fortinet })
        _ = try sinAjustes.ajustes.aplicar(en: preferencias, ids: [perfil.id])
        precondition(preferencias.ajustes.correo == [perfil.id: .fortinet])
        try JSONEncoder().encode(Archivo(profiles: [perfil, perfil])).write(to: archivoPerfiles)
        do { _ = try PreparacionRestauracion.leer(en: copia); preconditionFailure("se esperaban IDs únicos") }
        catch { }
        var invalido = perfil
        invalido.server = "host:99999"
        try JSONEncoder().encode(Archivo(profiles: [invalido])).write(to: archivoPerfiles)
        do { _ = try PreparacionRestauracion.leer(en: copia); preconditionFailure("se esperaba validar el servidor") }
        catch { }

        // El segundo archivo falla: los perfiles vuelven a sus bytes originales.
        let destino = base.appendingPathComponent("perfiles-actuales.json")
        let anterior = Data("anterior".utf8), nuevo = Data("nuevo".utf8)
        try anterior.write(to: destino)
        do {
            try await PersistenciaRestauracion.aplicar(perfiles: { try nuevo.write(to: destino) },
                ajustes: { throw CocoaError(.fileWriteNoPermission) }, revertir: { try anterior.write(to: destino) })
            preconditionFailure("se esperaba fallo de ajustes")
        } catch let error as CocoaError { precondition(error.code == .fileWriteNoPermission) }
        let recuperados = try Data(contentsOf: destino)
        precondition(recuperados == anterior)
        do {
            try await PersistenciaRestauracion.aplicar(perfiles: { try nuevo.write(to: destino) },
                ajustes: { throw CocoaError(.fileWriteNoPermission) }, revertir: { throw CocoaError(.fileWriteNoPermission) })
            preconditionFailure("se esperaba recuperación fallida")
        } catch is PersistenciaRestauracion.RecuperacionFallida { }
        let trasFalloRecuperacion = try Data(contentsOf: destino)
        precondition(trasFalloRecuperacion == nuevo)
        let noDebeEscribirse = base.appendingPathComponent("ajustes-no-aplicados")
        do {
            try await PersistenciaRestauracion.aplicar(perfiles: { throw CocoaError(.fileWriteNoPermission) },
                ajustes: { try nuevo.write(to: noDebeEscribirse) }, revertir: { preconditionFailure("no hubo perfiles guardados") })
            preconditionFailure("se esperaba fallo de perfiles")
        } catch let error as CocoaError { precondition(error.code == .fileWriteNoPermission) }
        precondition(!FileManager.default.fileExists(atPath: noDebeEscribirse.path))
        try await PersistenciaRestauracion.aplicar(perfiles: { try nuevo.write(to: destino) },
            ajustes: { _ = try await plan.ajustes.aplicar(en: preferencias, ids: [perfil.id]) },
            revertir: { preconditionFailure("no debe revertir una operación correcta") })
        let guardados = try Data(contentsOf: destino)
        precondition(guardados == nuevo)

        // Una importación rechazada no se confirma aunque el ID ya existiera.
        let rechazo = ResultadoGuardado(id: UUID(), resumen: .init(conexiones: .fallo("usuario sin contraseña")), idsConfirmados: [perfil.id])
        precondition(!rechazo.confirmaImportacion([perfil.id]) && !rechazo.completo)
        let indeterminado = ResultadoGuardado(id: UUID(), resumen: .init(conexiones: .pendiente("revisa la copia previa")), idsConfirmados: [])
        precondition(!indeterminado.completo && !indeterminado.confirmaImportacion([perfil.id]))
        precondition(indeterminado.resumen.resumen == "Revisa el estado de las conexiones antes de continuar")
        let completa = ResultadoGuardado(id: UUID(), resumen: .init(conexiones: .hecho, contrasenas: .hecho, ayudante: .hecho), idsConfirmados: [perfil.id])
        precondition(completa.confirmaImportacion([perfil.id]) && completa.completo)
        precondition(!completa.confirmaImportacion(["otra"]) && !completa.confirmaImportacion([]))
        for resumen in [ResumenGuardado(conexiones: .hecho, contrasenas: .fallo("llavero")),
                        ResumenGuardado(conexiones: .hecho, ayudante: .fallo("ayudante")),
                        ResumenGuardado(conexiones: .hecho, ajustes: .fallo("ajustes"))] {
            let parcial = ResultadoGuardado(id: UUID(), resumen: resumen, idsConfirmados: [perfil.id])
            precondition(parcial.confirmaImportacion([perfil.id]) && !parcial.completo && !parcial.avisos.isEmpty)
        }
        let futuro = base.appendingPathComponent("ajustes-futuros.json")
        try Data(#"{"version":99}"#.utf8).write(to: futuro)
        do {
            _ = try AjustesDelGuardado.importarCorreo([perfil.id: .fortinet]).aplicar(en: Preferencias(url: futuro), ids: [perfil.id])
            preconditionFailure("se esperaba informar que los ajustes no se guardaron")
        } catch { }

        // Reemplazar un archivo con metadatos antiguos conserva el modo privado.
        let privado = base.appendingPathComponent("privado.json")
        try anterior.write(to: privado)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: privado.path)
        try ArchivoAjustes.guardarAtomico(nuevo, en: privado)
        let modo = try FileManager.default.attributesOfItem(atPath: privado.path)[.posixPermissions] as? Int
        precondition(modo == 0o600)

        var estado = EstadoCapacidades(perfiles: [perfil], ayudanteListo: true,
            contrasenas: [perfil.id: .saved], accesos: [perfil.id: .disponible], problemaCuenta: .sinCuenta)
        precondition(estado.pendientes.isEmpty, "Gmail y automatización opcionales no son permisos faltantes")
        estado.correo = [perfil.id: .fortinet]
        precondition(estado.pendientes.map(\.id) == ["gmail"])
        precondition(estado.pendientes.first?.destino == .cuentaGoogle)
        // Cada problema de la cuenta lleva la acción que lo resuelve.
        estado.problemaCuenta = .sesionCaducada
        precondition(estado.pendientes.first?.destino == .iniciarSesionGoogle)
        estado.problemaCuenta = .llaveroNoDisponible
        precondition(estado.pendientes.first?.destino == .recuperarCuentaGoogle)
        // Una cuenta dañada no se arregla con «Permitir…»: lleva a configurarla de nuevo.
        estado.problemaCuenta = .cuentaDanada
        precondition(estado.pendientes.first.map { ($0.destino, $0.accion) } ?? (.cuentaGoogle, "")
                     == (.cuentaGoogle, "Configurar de nuevo…"))
        estado.problemaCuenta = .sinCuenta
        estado.correo = [perfil.id: ConfigCorreo(remitente: " ")]
        precondition(estado.pendientes.first { $0.id == "remitente.\(perfil.id)" }?.destino == .campo(perfil.id, .remitente))
        estado.correo = [perfil.id: .fortinet]
        estado.problemaCuenta = nil
        estado.accesos = [perfil.id: .requiereInteraccion]
        precondition(estado.pendientes.first?.destino == .contrasenas(perfil.id))
        estado.accesos = [perfil.id: .disponible]
        estado.confirmacionPendiente = true
        precondition(estado.pendientes.first?.destino == .confirmacionInicial)
        estado.confirmacionPendiente = false
        estado.ayudanteListo = nil
        // Sin poder consultarlo, primero se comprueba sin diálogos; solo se
        // prepara (con autorización de macOS) si se confirmó que hace falta.
        precondition(estado.pendientes.first?.destino == .comprobarAyudante)
        precondition(estado.pendientes.first?.accion == "Comprobar")
        estado.ayudanteListo = false
        precondition(estado.pendientes.first?.destino == .prepararAyudante)
        precondition(estado.pendientes.first?.accion == "Preparar ayudante…")
        estado.ayudanteListo = true
        estado.accesos = [perfil.id: .ausente]
        precondition(estado.pendientes.first?.destino == .campo(perfil.id, .contrasena), "prevalece la lectura efectiva sobre metadatos guardados")
        estado.accesos = [perfil.id: .disponible]
        // Contraseña de otro destino: se pide de nuevo, agrupada en Conectar.
        estado.credencialesDeOtroDestino = [perfil.id]
        precondition(estado.pendientes.first?.accion == "Añadir contraseña…")
        precondition(estado.pendientes.first?.tarea == .conectar)
        estado.credencialesDeOtroDestino = []
        // Las acciones se agrupan por tarea aunque se detecten en otro orden.
        var agrupado = estado
        agrupado.correo = [perfil.id: .fortinet]; agrupado.problemaCuenta = .sinCuenta
        agrupado.automatizacionSolicitada = true; agrupado.comandoListo = false
        agrupado.ayudanteListo = false
        precondition(agrupado.pendientes.map(\.tarea) == [.conectar, .codigos, .automatizar])

        // Un solo estado de salud: «Todo listo» o el problema más importante.
        precondition(EstadoSalud.calcular(almacenIlegible: false, requierePermiso: false, pendientes: []).listo)
        let tras = EstadoSalud.calcular(almacenIlegible: false, requierePermiso: true, pendientes: agrupado.pendientes)
        precondition(tras.problema?.accion == .permitirContrasenas && tras.problema?.boton == "Permitir…",
                     "tras actualizar, el permiso de las contraseñas va primero")
        precondition(tras.problema?.titulo == "Falta tu permiso para usar las contraseñas")
        let roto = EstadoSalud.calcular(almacenIlegible: true, requierePermiso: true, pendientes: agrupado.pendientes)
        precondition(roto.problema?.accion == .empezarDeNuevo, "un almacén ilegible prevalece sobre el permiso")
        let primero = EstadoSalud.calcular(almacenIlegible: false, requierePermiso: false, pendientes: agrupado.pendientes)
        precondition(primero.problema?.accion == .pendiente(agrupado.pendientes[0].destino))
        var porLlavero = estado
        porLlavero.accesos = [perfil.id: .requiereInteraccion]
        porLlavero.ayudanteListo = false
        let sinRepetir = EstadoSalud.calcular(almacenIlegible: false, requierePermiso: false, pendientes: porLlavero.pendientes)
        precondition(sinRepetir.problema?.accion == .pendiente(.prepararAyudante),
                     "el acceso pendiente por contraseña cede ante otro problema real")
        var desactivado = perfil
        desactivado.enabled = false
        estado.perfiles = [desactivado]
        estado.accesos = [perfil.id: .ausente]
        precondition(estado.pendientes.isEmpty, "una conexión desactivada no requiere atención")
        estado.perfiles = [perfil]
        estado.accesos = [perfil.id: .disponible]
        estado.automatizacionSolicitada = true
        estado.comandoListo = false
        estado.agentes = ["codex": false]
        precondition(Set(estado.pendientes.map(\.id)) == ["comando", "agente.codex"])
        // Un asistente se prepara en el sitio; uno con configuración ajena, no.
        precondition(estado.pendientes.first { $0.id == "agente.codex" }?.destino == .prepararIntegracion("codex"))
        estado.agentesAjenos = ["codex"]
        precondition(estado.pendientes.first { $0.id == "agente.codex" }?.destino == .automatizacion)
        estado.agentesAjenos = []
        // El comando se repara con un clic; lo ajeno solo se muestra.
        estado.agentes = [:]
        func comando(_ estado: EstadoCapacidades) -> PendienteCapacidad? { estado.pendientes.first { $0.id == "comando" } }
        estado.comando = .otraCopia
        precondition(comando(estado)?.destino == .repararComando && comando(estado)?.accion == "Reparar comando")
        estado.comando = .ausente
        precondition(comando(estado)?.destino == .repararComando && comando(estado)?.accion == "Instalar comando")
        estado.comando = .ajeno
        precondition(comando(estado)?.destino == .mostrarComando, "un archivo ajeno nunca se reemplaza")
        estado.comando = .instalado
        precondition(comando(estado) == nil)
        estado.comando = nil; estado.comandoListo = nil
        precondition(comando(estado) == nil, "sin comprobar no se anuncia un problema")
        try comprobarPlanCredenciales(base: base)
        print("Configuración: restauración, recuperación, permisos conservados, resultados de importación, acciones pendientes y credenciales por destino comprobados")
    }

    /// Cambio de destino en alta, edición, importación y restauración, con
    /// perfiles anteriores sin vínculo y fallos parciales.
    static func comprobarPlanCredenciales(base: URL) throws {
        func perfil(_ id: String = "oficina", servidor: String = "vpn.empresa.com", usuario: String = "ana",
                    nombre: String = "Oficina") -> VPNProfile {
            VPNProfile(id: id, name: nombre, server: servidor, username: usuario, trust: "system", realm: "",
                       manageRoutes: true, manageDNS: true, enabled: true)
        }
        let antes = perfil()
        let guardada: [String: PasswordStatus] = [antes.id: .saved]

        // Cambios de presentación o equivalentes del servidor: se conserva.
        for nuevo in [perfil(nombre: "Oficina central"), perfil(servidor: "https://VPN.empresa.com:443/")] {
            let plan = PlanCredenciales.calcular(anteriores: [antes], nuevos: [nuevo], contrasenas: [:], estados: guardada,
                                                 vinculos: [:], politica: .exigirNueva)
            precondition(plan.rechazo == nil && plan.retirar.isEmpty && plan.identidadCambiada.isEmpty)
        }
        // Edición con otro servidor y sin contraseña: se pide antes de escribir.
        let otroServidor = perfil(servidor: "vpn.otra.com")
        let rechazo = PlanCredenciales.calcular(anteriores: [antes], nuevos: [otroServidor], contrasenas: [:],
                                                estados: guardada, vinculos: [:], politica: .exigirNueva)
        precondition(rechazo.rechazo?.contains("escribe su contraseña") == true,
                     "la contraseña guardada no se envía a otro servidor")
        let conNueva = PlanCredenciales.calcular(anteriores: [antes], nuevos: [otroServidor], contrasenas: [antes.id: "x"],
                                                 estados: guardada, vinculos: [:], politica: .exigirNueva)
        precondition(conNueva.rechazo == nil && conNueva.identidadCambiada == [antes.id] && conNueva.retirar.isEmpty)
        let otroPuerto = PlanCredenciales.calcular(anteriores: [antes], nuevos: [perfil(servidor: "vpn.empresa.com:10443")],
                                                   contrasenas: [:], estados: guardada, vinculos: [:], politica: .exigirNueva)
        precondition(otroPuerto.rechazo != nil, "otro puerto también es otro destino")
        // Sin contraseña guardada no hay nada que proteger.
        let sinClave = PlanCredenciales.calcular(anteriores: [antes], nuevos: [otroServidor], contrasenas: [:],
                                                 estados: [antes.id: .missing], vinculos: [:], politica: .exigirNueva)
        precondition(sinClave.rechazo == nil && sinClave.retirar.isEmpty)
        // Llavero sin comprobar: se trata como guardada (no se arriesga el envío).
        let destinoDesconocido = PlanCredenciales.calcular(anteriores: [antes], nuevos: [otroServidor], contrasenas: [:],
                                                    estados: [antes.id: .error(-25308)], vinculos: [:], politica: .exigirNueva)
        precondition(destinoDesconocido.rechazo != nil)

        // Importación o restauración: se aplica, se retira la anterior y queda pendiente.
        let importacion = PlanCredenciales.calcular(anteriores: [antes], nuevos: [otroServidor], contrasenas: [:],
                                                    estados: guardada, vinculos: [:], politica: .retirarAnterior)
        precondition(importacion.rechazo == nil && importacion.retirar == [antes] && importacion.pendientes == [antes.id])
        let otroUsuario = PlanCredenciales.calcular(anteriores: [antes], nuevos: [perfil(usuario: "beto")], contrasenas: [:],
                                                    estados: guardada, vinculos: [:], politica: .retirarAnterior)
        precondition(otroUsuario.retirar.isEmpty && otroUsuario.pendientes == [antes.id],
                     "con otro usuario la entrada anterior la retira la limpieza general")
        let restauracionIgual = PlanCredenciales.calcular(anteriores: [antes], nuevos: [perfil(servidor: "VPN.EMPRESA.COM")],
                                                          contrasenas: [:], estados: guardada, vinculos: [:], politica: .retirarAnterior)
        precondition(restauracionIgual.retirar.isEmpty && restauracionIgual.pendientes.isEmpty,
                     "restaurar el mismo destino conserva la contraseña")
        // Guardado parcial anterior: el perfil ya apunta al servidor nuevo, pero
        // el vínculo sigue en el antiguo. Guardar otra cosa no lo valida.
        let parcial = PlanCredenciales.calcular(anteriores: [otroServidor], nuevos: [perfil(servidor: "vpn.otra.com", nombre: "Otra")],
                                                contrasenas: [:], estados: guardada,
                                                vinculos: [antes.id: IdentidadCredencial(antes)], politica: .exigirNueva)
        precondition(parcial.rechazo == nil && parcial.identidadCambiada.isEmpty,
                     "una contraseña ya bloqueada no impide guardar cambios que no tocan su destino")
        precondition(!VinculoCredencial.vigente(perfil: perfil(servidor: "vpn.otra.com", nombre: "Otra"),
                                                vinculo: IdentidadCredencial(antes)), "y sigue bloqueada")
        // Cambiar el destino de una conexión con vínculo desconocido sí exige escribirla.
        let vinculoDesconocido = PlanCredenciales.calcular(anteriores: [antes], nuevos: [otroServidor], contrasenas: [:],
                                                    estados: guardada, vinculos: [antes.id: .desconocida], politica: .exigirNueva)
        precondition(vinculoDesconocido.rechazo != nil)
        // Volver al servidor para el que se guardó la contraseña la conserva.
        let vuelta = PlanCredenciales.calcular(anteriores: [otroServidor], nuevos: [antes], contrasenas: [:],
                                               estados: guardada, vinculos: [antes.id: IdentidadCredencial(antes)],
                                               politica: .exigirNueva)
        precondition(vuelta.rechazo == nil && vuelta.pendientes.isEmpty)
        // Perfiles nuevos no tienen contraseña previa que proteger.
        let alta = PlanCredenciales.calcular(anteriores: [antes], nuevos: [antes, perfil("nueva", servidor: "vpn.otra.com")],
                                             contrasenas: [:], estados: guardada, vinculos: [:], politica: .exigirNueva)
        precondition(alta.rechazo == nil && alta.identidadCambiada.isEmpty)

        // Vista previa de importación: qué se aplica, qué credencial se conserva y qué queda pendiente.
        typealias V = VistaPreviaImportacion
        // Tras importar: «lista» solo con contraseña vigente, Llavero confirmado y ayudante preparado.
        precondition(V.disponibilidad(estado: .saved, credencialVigente: true, ayudante: .hecho) == .lista)
        precondition(V.disponibilidad(estado: .saved, credencialVigente: false, ayudante: .hecho) == .faltaContrasena)
        precondition(V.disponibilidad(estado: .missing, credencialVigente: true, ayudante: .noAplica) == .faltaContrasena)
        precondition(V.disponibilidad(estado: .error(-25308), credencialVigente: true, ayudante: .hecho) == .revisar)
        precondition(V.disponibilidad(estado: nil, credencialVigente: true, ayudante: .hecho) == .revisar)
        precondition(V.disponibilidad(estado: .saved, credencialVigente: true, ayudante: .fallo("cancelado")) == .revisar)
        let igual = V.fila(perfil: perfil(nombre: "Oficina 2"), accion: .reemplazar, existente: antes, traeContrasena: false,
                           contrasenaActual: .saved, vinculo: IdentidadCredencial(antes))
        precondition(igual.aplicar.contains("cambia el nombre") && igual.credencial.contains("Se conserva") && igual.pendiente == nil)
        let cambiaServidor = V.fila(perfil: otroServidor, accion: .reemplazar, existente: antes, traeContrasena: false,
                                    contrasenaActual: .saved, vinculo: IdentidadCredencial(antes))
        precondition(cambiaServidor.aplicar.contains("el servidor") && cambiaServidor.credencial.contains("no se usará")
                     && cambiaServidor.pendiente != nil)
        precondition(V.fila(perfil: otroServidor, accion: .reemplazar, existente: antes, traeContrasena: true,
                            contrasenaActual: .saved, vinculo: nil).pendiente == nil, "el archivo trae la contraseña")
        precondition(V.fila(perfil: antes, accion: .agregar, existente: nil, traeContrasena: false,
                            contrasenaActual: nil, vinculo: nil).pendiente != nil)
        precondition(V.fila(perfil: antes, accion: .copia, existente: antes, traeContrasena: true,
                            contrasenaActual: .saved, vinculo: nil).aplicar.contains("(importada)"))
        precondition(V.fila(perfil: antes, accion: .omitir, existente: antes, traeContrasena: false,
                            contrasenaActual: .saved, vinculo: nil).pendiente == nil)
        precondition(V.fila(perfil: antes, accion: .reemplazar, existente: antes, traeContrasena: false,
                            contrasenaActual: .saved, vinculo: .desconocida).pendiente != nil,
                     "una contraseña sin destino confirmado sigue pendiente")
        precondition(V.cambios(de: antes, a: perfil(servidor: "https://VPN.EMPRESA.COM:443/", usuario: " ana ")).isEmpty)

        // Registro: ida y vuelta sin secretos, y perfiles existentes sin vínculo.
        let url = base.appendingPathComponent("vinculos/credenciales.json")
        precondition(RegistroVinculos.leer(url) == nil)
        precondition(RegistroVinculos.leerRegistro(url) == .ausente)
        let completos = RegistroVinculos.inicial(.ausente, perfiles: [antes, perfil("sin-clave")],
                                                 estados: [antes.id: .saved, "sin-clave": .missing])
        precondition(completos == [antes.id: IdentidadCredencial(antes)],
                     "al migrar, un perfil existente con contraseña queda vinculado a su destino actual")
        // Fuera de la migración, una contraseña sin vínculo (huérfana de una
        // conexión eliminada y restaurada) no se adjudica al destino actual.
        let huerfana = RegistroVinculos.completar([:], perfiles: [otroServidor], estados: [otroServidor.id: .saved])
        precondition(huerfana == [otroServidor.id: .desconocida])
        precondition(!VinculoCredencial.vigente(perfil: otroServidor, vinculo: huerfana[otroServidor.id]))
        precondition(RegistroVinculos.completar([:], perfiles: [otroServidor], estados: [:])[otroServidor.id] == .desconocida,
                     "sin estado leído también puede haber una contraseña")
        // Un registro dañado no autoriza nada.
        precondition(RegistroVinculos.inicial(.danado, perfiles: [antes], estados: [antes.id: .saved]) == [antes.id: .desconocida])
        precondition(VinculoCredencial.motivoContrasenaNueva(anterior: antes, nuevo: antes, vinculo: .desconocida,
                                                              contrasenaGuardada: true) != nil)
        let conservados = RegistroVinculos.completar([antes.id: IdentidadCredencial(antes), "borrada": IdentidadCredencial(antes)],
                                                     perfiles: [otroServidor], estados: guardada)
        precondition(conservados == [antes.id: IdentidadCredencial(antes)],
                     "completar no sustituye un vínculo existente y olvida conexiones eliminadas")
        try RegistroVinculos.escribir(completos, en: url)
        precondition(RegistroVinculos.leer(url) == completos)
        let atributos = try FileManager.default.attributesOfItem(atPath: url.path)
        precondition((atributos[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let texto = try String(contentsOf: url, encoding: .utf8)
        precondition(texto.contains("vpn.empresa.com:443") && !texto.lowercased().contains("password"))
        precondition(RegistroVinculos.leerRegistro(url) == .valido(completos))
        try RegistroVinculos.escribir([antes.id: .desconocida], en: url)
        precondition(RegistroVinculos.leer(url) == [antes.id: .desconocida], "el vínculo desconocido sobrevive al reinicio")
        try Data("{".utf8).write(to: url)
        precondition(RegistroVinculos.leer(url) == nil, "un registro dañado no se interpreta como vínculos válidos")
        precondition(RegistroVinculos.leerRegistro(url) == .danado)
        RegistroVinculos.apartar(url)
        precondition(RegistroVinculos.leerRegistro(url) == .danado,
                     "el original sigue hasta reemplazarlo: una interrupción no lo convierte en migración")
        precondition(FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("danado.json").path))

        // Vínculo pendiente: la contraseña se guardó, pero el registro no.
        // a) Fallo al preparar el registro: no se puede escribir y nada cambia.
        let bloqueo = base.appendingPathComponent("bloqueo")
        try Data("archivo".utf8).write(to: bloqueo)
        let inaccesible = bloqueo.appendingPathComponent("credenciales.json")
        do {
            try RegistroVinculos.escribir([antes.id: .desconocida], en: inaccesible)
            preconditionFailure("el registro no debe poder prepararse en una ruta bloqueada")
        } catch {}
        // b) El pre-registro sí se escribió (desconocida) y falla la escritura
        //    final: en disco y en memoria la contraseña sigue sin destino.
        let registro = base.appendingPathComponent("pendiente/credenciales.json")
        try RegistroVinculos.escribir([antes.id: .desconocida], en: registro)
        let pendiente = [antes.id: IdentidadCredencial(antes)]
        precondition(!VinculoCredencial.vigente(perfil: antes, vinculo: RegistroVinculos.leer(registro)?[antes.id]),
                     "sin registro final no se usa la contraseña")
        // c) Recarga posterior: se completa sin pedir la contraseña solo si el
        //    destino y la contraseña siguen siendo los mismos.
        let recargado = RegistroVinculos.inicial(RegistroVinculos.leerRegistro(registro), perfiles: [antes],
                                                 estados: [antes.id: .saved])
        let completado = RegistroVinculos.completarPendientes(recargado, pendientes: pendiente, perfiles: [antes],
                                                              estados: [antes.id: .saved])
        precondition(completado.vigentes == pendiente && completado.vinculos == pendiente)
        try RegistroVinculos.escribir(completado.vinculos, en: registro)
        precondition(VinculoCredencial.vigente(perfil: antes, vinculo: RegistroVinculos.leer(registro)?[antes.id]))
        let cambiado = perfil(servidor: "otro.example.invalid")
        precondition(RegistroVinculos.completarPendientes(recargado, pendientes: pendiente, perfiles: [cambiado],
                                                          estados: [antes.id: .saved]).vigentes.isEmpty,
                     "si cambió el servidor, el vínculo pendiente no se aplica al nuevo destino")
        precondition(RegistroVinculos.completarPendientes(recargado, pendientes: pendiente, perfiles: [antes],
                                                          estados: [antes.id: .missing]).vigentes.isEmpty)
        precondition(RegistroVinculos.completarPendientes([antes.id: IdentidadCredencial(otroServidor)], pendientes: pendiente,
                                                          perfiles: [antes], estados: [antes.id: .saved]).vigentes.isEmpty,
                     "solo se completa un vínculo que el registro tiene como desconocido")
    }
}
