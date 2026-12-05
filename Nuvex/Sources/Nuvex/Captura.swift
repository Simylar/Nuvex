#if DEBUG
import AppKit
import SwiftUI

/// Solo en compilaciones de depuración: `Nuvex --captura <carpeta>` dibuja las
/// vistas principales con datos de ejemplo y guarda PNG en claro y oscuro.
/// No ejecuta el motor ni lee el Llavero.
@MainActor
enum Captura {
    /// Estado de salud y Avanzado: tras actualizar (falta el permiso de las
    /// contraseñas) y con todo listo, en ambas apariencias y tamaños.
    static func capturarSalud(modelo: VPNModel, borradores: BorradoresAjustes, en carpeta: String) {
        let defaults = EntornoNuvex.defaults
        defaults.set(true, forKey: "avanzadoAbierto")
        // Uso ya confirmado: así se ve «Todo listo» como en el prototipo.
        let confirmado = defaults.bool(forKey: SecurityPreferences.authorizedKey)
        defaults.set(true, forKey: SecurityPreferences.authorizedKey)
        defer { defaults.set(confirmado, forKey: SecurityPreferences.authorizedKey) }
        for oscuro in [false, true] {
            let sufijo = oscuro ? "oscuro" : "claro"
            SaludNuvex.shared.simular(requierePermiso: false)
            borradores.seleccion = .general
            for (ancho, alto) in [(CGFloat(780), CGFloat(580)), (CGFloat(1180), CGFloat(820))] {
                guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: ancho, height: alto),
                        nombre: "ajustes-general-avanzado-\(Int(ancho))-\(sufijo)", en: carpeta, oscuro: oscuro)
            }
            borradores.seleccion = .diagnostico
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 900),
                    nombre: "ajustes-diagnostico-\(sufijo)", en: carpeta, oscuro: oscuro)
            SaludNuvex.shared.simular(requierePermiso: true)
            guardar(PanelVPN(modelo: modelo).background(.background),
                    nombre: "panel-tras-actualizar-\(sufijo)", en: carpeta, oscuro: oscuro)
            borradores.seleccion = .general
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 780, height: 580),
                    nombre: "ajustes-general-tras-actualizar-\(sufijo)", en: carpeta, oscuro: oscuro)
            borradores.seleccion = .conexion("oficina")
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                    nombre: "ajustes-conexion-tras-actualizar-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        SaludNuvex.shared.simular(requierePermiso: false)
        defaults.removeObject(forKey: "avanzadoAbierto")
    }

    static func ejecutar(en carpeta: String) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Diseno.vidrioDelSistema = false
        let modelo = VPNModel(muestra: ())
        let borradores = BorradoresAjustes()
        borradores.sincronizar(con: modelo.profiles)

        for oscuro in [false, true] {
            let sufijo = oscuro ? "oscuro" : "claro"
            guardar(PanelVPN(modelo: modelo).background(.background), nombre: "panel-\(sufijo)", en: carpeta, oscuro: oscuro)

            borradores.seleccion = .general
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 780, height: 580),
                    nombre: "ajustes-permisos-minimo-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 1180, height: 820),
                    nombre: "ajustes-permisos-amplio-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(Form { SeccionPermisosNuvex(modelo: modelo, detalleExpandido: true, abrir: { _ in }) }
                .formularioNuvex().frame(width: 540, height: 1250),
                    nombre: "ajustes-permisos-detalle-\(sufijo)", en: carpeta, oscuro: oscuro)

            borradores.seleccion = .conexion("oficina")
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                    nombre: "ajustes-conexion-\(sufijo)", en: carpeta, oscuro: oscuro)
            // Tamaño mínimo y ventana amplia: la composición debe sostenerse en ambos.
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 780, height: 580),
                    nombre: "ajustes-conexion-minimo-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 1180, height: 820),
                    nombre: "ajustes-conexion-amplio-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(BienvenidaView(modelo: modelo, borrador: BorradorBienvenida(), cerrar: {}).background(.background),
                    nombre: "bienvenida-\(sufijo)", en: carpeta, oscuro: oscuro)
            // Conectar con datos incompletos: cada aviso junto a su campo.
            let incompleto = BorradorBienvenida()
            incompleto.perfil.server = "vpn empresa"
            incompleto.intento = true
            guardar(BienvenidaView(modelo: modelo, borrador: incompleto, cerrar: {}).background(.background),
                    nombre: "alta-campos-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        for oscuro in [false, true] {
            let sufijo = oscuro ? "oscuro" : "claro"
            let borrador = BorradorBienvenida()
            borrador.perfil.server = "vpn.empresa.example"
            borrador.perfil.username = "persona"
            borrador.password = "ficticia"
            borrador.perfil.trust = "sha256:" + String(repeating: "a", count: 64)
            guardar(BienvenidaView(modelo: modelo, borrador: borrador, cerrar: {})
                .frame(width: 520, height: 760),
                    nombre: "alta-avanzada-\(sufijo)", en: carpeta, oscuro: oscuro)
            borrador.error = "No se pudo guardar la contraseña. Desbloquea el Llavero y vuelve a guardar."
            guardar(BienvenidaView(modelo: modelo, borrador: borrador, cerrar: {})
                .frame(width: 520, height: 620),
                    nombre: "alta-error-\(sufijo)", en: carpeta, oscuro: oscuro)
            borrador.perfil = borrador.perfil.conNombreSugerido
            let modeloAlta = VPNModel(muestra: ())
            modeloAlta.profiles = [borrador.perfil]
            func estadoAlta(conectada: Bool, ayudante: Bool = true) -> VPNStatus {
                VPNStatus(id: borrador.perfil.id, name: "Oficina", connected: conectada, pid: conectada ? 1 : 0,
                          ip: "", iface: "", networks: [], enabled: true, configured: true, helperReady: ayudante)
            }
            modeloAlta.vpns = [estadoAlta(conectada: true)]
            borrador.paso = .guardada
            borrador.resumen = .init(conexiones: .hecho, contrasenas: .hecho, ayudante: .hecho)
            guardar(BienvenidaView(modelo: modeloAlta, borrador: borrador, cerrar: {}),
                    nombre: "alta-preparada-\(sufijo)", en: carpeta, oscuro: oscuro)
            modeloAlta.vpns = [estadoAlta(conectada: false, ayudante: false)]
            borrador.resumen?.ayudante = .fallo("Autorización cancelada")
            guardar(BienvenidaView(modelo: modeloAlta, borrador: borrador, cerrar: {}),
                    nombre: "alta-permiso-pendiente-\(sufijo)", en: carpeta, oscuro: oscuro)
            modeloAlta.vpns = [estadoAlta(conectada: false)]
            modeloAlta.estados[borrador.perfil.id] = .conectando
            guardar(BienvenidaView(modelo: modeloAlta, borrador: borrador, cerrar: {}),
                    nombre: "alta-conectando-\(sufijo)", en: carpeta, oscuro: oscuro)
            modeloAlta.estados[borrador.perfil.id] = .error(Fallo.interpretar("Could not authenticate to gateway"))
            guardar(BienvenidaView(modelo: modeloAlta, borrador: borrador, cerrar: {}),
                    nombre: "alta-autenticacion-\(sufijo)", en: carpeta, oscuro: oscuro)
            muestrasVerificacion(modelo: modelo, sufijo: sufijo, carpeta: carpeta, oscuro: oscuro)
            // Estados nuevos del icono en el panel: quién conectó, una
            // desconexión sin confirmar y una caída de anoche al suspender.
            let iconos = VPNModel(muestra: ())
            iconos.vpns = iconos.vpns.map { vpn in
                var copia = VPNStatus(id: vpn.id, name: vpn.name, connected: vpn.id == "lab" || vpn.connected, pid: 1,
                                      ip: vpn.ip, iface: vpn.iface, networks: vpn.networks, enabled: vpn.enabled,
                                      configured: vpn.configured, helperReady: vpn.helperReady)
                copia.inicio = vpn.inicio
                return copia
            }
            iconos.estados = [:]
            iconos.registrarAutoria("oficina", .conecto, origen: "Codex")
            iconos.registrarAutoria("norte", .desconecto, origen: "Codex", fecha: Date().addingTimeInterval(-180))
            iconos.marcarDesconexionAtascadaDeMuestra("lab")
            let anoche = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.date(
                bySettingHour: 19, minute: 16, second: 0, of: Date())!)!
            iconos.simularCaida("sur", fecha: max(anoche, Date().addingTimeInterval(-11 * 3600)), alSuspender: true)
            guardar(PanelVPN(modelo: iconos).background(.background),
                    nombre: "panel-icono-\(sufijo)", en: carpeta, oscuro: oscuro)
            let sinEstado = VPNModel(muestra: ())
            sinEstado.errorConsulta = "Fallo simulado"
            guardar(PanelVPN(modelo: sinEstado).background(.background),
                    nombre: "panel-estado-desconocido-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(FilaVPN(vpn: modelo.vpns[1], estado: .conectando, passwordStatus: .saved, caidaEn: nil,
                            esperandoCodigo: true, atajo: 1, bloqueada: false,
                            alAlternar: {}, alConfigurar: {})
                .frame(width: Tamano.panel).background(.background),
                    nombre: "fila-codigo-\(sufijo)", en: carpeta, oscuro: oscuro)
            // Rechazos tras pedir el código y de autenticación, con detalles abiertos.
            for (nombreFila, salida) in [("verificacion-incompleta", "NUVEX_OTP_REQUIRED\nCould not authenticate to gateway"),
                                         ("autenticacion", "Could not authenticate to gateway")] {
                guardar(FilaVPN(vpn: modelo.vpns[2], estado: .error(Fallo.interpretar(salida)), passwordStatus: .saved,
                                caidaEn: nil, atajo: 3, bloqueada: false,
                                alAlternar: {}, alConfigurar: {}, detallesAbiertosAlInicio: true)
                    .frame(width: Tamano.panel).background(.background),
                        nombre: "fila-\(nombreFila)-\(sufijo)", en: carpeta, oscuro: oscuro)
            }
            guardar(AjustesCuentaGoogle().frame(width: 540, height: 640),
                    nombre: "google-primer-uso-\(sufijo)", en: carpeta, oscuro: oscuro)
            // Copia con el cliente de Nuvex: basta con iniciar sesión.
            let conClienteNuvex = CuentaGoogle(lectorLlavero: { _ in (nil, errSecItemNotFound) },
                escritorLlavero: { _ in false }, borradorLlavero: { false },
                clienteNuvex: ClienteGoogle(id: "muestra.apps.googleusercontent.com", secreto: "ficticio"))
            guardar(AjustesCuentaGoogle(cuenta: conClienteNuvex).frame(width: 540, height: 640),
                    nombre: "google-cliente-nuvex-\(sufijo)", en: carpeta, oscuro: oscuro)
            // Solo la cuenta guardada está dañada: se configura de nuevo.
            let danada = CuentaGoogle(lectorLlavero: { _ in (nil, CuentaGoogle.estadoEntradaDanada) },
                escritorLlavero: { _ in false }, borradorLlavero: { false },
                clienteNuvex: ClienteGoogle(id: "muestra.apps.googleusercontent.com", secreto: "ficticio"))
            guardar(AjustesCuentaGoogle(cuenta: danada).frame(width: 540, height: 640),
                    nombre: "google-cuenta-danada-\(sufijo)", en: carpeta, oscuro: oscuro)
            // Configurar Gmail desde una conexión: aviso con la vuelta a ella.
            // Sin modelo cargado, la conexión de muestra cuenta como guardada.
            let perfilGuardado = OrigenGmail.shared.perfilGuardado
            OrigenGmail.shared.perfilGuardado = { $0 == "oficina" }
            OrigenGmail.shared.configurar(desde: "oficina")
            guardar(AjustesCuentaGoogle().frame(width: 540, height: 700),
                    nombre: "google-desde-conexion-\(sufijo)", en: carpeta, oscuro: oscuro)
            OrigenGmail.shared.volver(activarLectura: false)
            OrigenGmail.shared.perfilGuardado = perfilGuardado
        }
        let modeloAtencion = VPNModel(muestra: ())
        modeloAtencion.usarActualizacionesDeMuestra(Actualizaciones(
            muestra: .error("La última actualización no se completó."),
            puedeBuscar: true, requiereAtencion: true))
        guardar(PanelVPN(modelo: modeloAtencion).background(.background),
                nombre: "panel-actualizacion-atencion", en: carpeta, oscuro: false)
        borradores.seleccion = .general
        guardar(ConfigurationView(modelo: modeloAtencion, borradores: borradores)
            .frame(width: 820, height: 640),
                nombre: "ajustes-actualizacion-atencion", en: carpeta, oscuro: false)
        // Página de General: título de la 3.5 y General marcada con su globo.
        borradores.seleccion = .actualizacion
        guardar(ConfigurationView(modelo: modeloAtencion, borradores: borradores)
            .frame(width: 820, height: 640),
                nombre: "ajustes-actualizacion-pagina", en: carpeta, oscuro: false)
        borradores.seleccion = .conexion("norte")
        if let i = borradores.drafts.firstIndex(where: { $0.id == "norte" }) {
            borradores.drafts[i].server = "remote.norte.example:443"
        }
        guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                nombre: "ajustes-cambios-claro", en: carpeta, oscuro: false)
        if let i = borradores.drafts.firstIndex(where: { $0.id == "norte" }),
           let guardado = modelo.profiles.first(where: { $0.id == "norte" }) {
            borradores.drafts[i] = guardado
        }
        for oscuro in [false, true] {
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                    nombre: "ajustes-autenticacion-\(oscuro ? "oscuro" : "claro")", en: carpeta, oscuro: oscuro)
        }
        borradores.seleccion = .general
        guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                nombre: "ajustes-general-claro", en: carpeta, oscuro: false)
        borradores.seleccion = .automatizacion
        guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 720),
                nombre: "ajustes-automatizacion-claro", en: carpeta, oscuro: false)
        // Diagnóstico con un problema y su reparación; lo correcto, plegado y desplegado.
        DiagnosticoLocal.muestraConProblema = true
        for oscuro in [false, true] {
            for abiertas in [false, true] {
                DiagnosticoLocal.muestraCorrectasAbiertas = abiertas
                guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 780, height: 1400),
                        nombre: "ajustes-diagnostico-problema\(abiertas ? "-abierto" : "")-\(oscuro ? "oscuro" : "claro")",
                        en: carpeta, oscuro: oscuro)
            }
        }
        DiagnosticoLocal.muestraConProblema = false
        DiagnosticoLocal.muestraCorrectasAbiertas = false
        for oscuro in [false, true] {
            guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 900, height: 1080),
                    nombre: "ajustes-automatizacion-completo-\(oscuro ? "oscuro" : "claro")",
                    en: carpeta, oscuro: oscuro)
        }
        borradores.seleccion = .cuentaGoogle
        guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                nombre: "ajustes-cuenta-google-claro", en: carpeta, oscuro: false)
        for oscuro in [false, true] {
            for (ancho, alto) in [(CGFloat(780), CGFloat(580)), (CGFloat(1180), CGFloat(820))] {
                guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: ancho, height: alto),
                        nombre: "ajustes-cuenta-google-\(Int(ancho))-\(oscuro ? "oscuro" : "claro")",
                        en: carpeta, oscuro: oscuro)
            }
        }
        capturarPapelera(en: carpeta)
        capturarEditorCorreo(en: carpeta)
        capturarCuentaLectura(modelo: modelo, en: carpeta)
        borradores.seleccion = .ayudante
        guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                nombre: "ajustes-ayudante-claro", en: carpeta, oscuro: false)
        capturarSalud(modelo: modelo, borradores: borradores, en: carpeta)
        let notas = """
        ### Mejoras
        - Instalación más clara y confiable.
        - Diagnósticos útiles sin mostrar información sensible.

        ### Seguridad
        - Verificación obligatoria de la firma antes de instalar.
        """
        let instalada = InfoVersion(corta: "3.1.2", compilacion: 130,
                                    canal: "publicada", commit: "90c7bca")
        let version = VersionDisponible(version: "3.2.0", compilacion: "140", tamano: 12_400_000,
                                        fecha: Date(), notas: notas)
        let estados: [(String, EstadoActualizacion)] = [
            ("aldia", .alDia),
            ("buscando", .buscando),
            ("disponible", .disponible(version)),
            ("descargando", .descargando(version, recibido: 5_100_000, total: 12_400_000)),
            ("preparando", .preparando(version, progreso: 0.72)),
            ("lista", .lista(version)),
            ("programada", .programada(version)),
            ("esperando", .esperando(version, detalle: "Esperando a que termine de guardarse la configuración…")),
            ("instalando", .instalando(version)),
            ("error", .error("La actualización no superó la verificación de seguridad y no se instaló. Inténtalo de nuevo más tarde.")),
        ]
        for (nombre, estado) in estados {
            guardar(ActualizacionSoftwareView(actualizaciones: Actualizaciones(muestra: estado),
                                              instalada: instalada).frame(width: 520, height: 640),
                    nombre: "actualizacion-\(nombre)", en: carpeta, oscuro: false)
        }
        let instaladaActualizada = InfoVersion(corta: version.version, compilacion: 140,
                                               canal: "publicada", commit: "d4e5f6a")
        let registroInstalacion = InstalacionActualizacionPendiente(
            versionOrigen: instalada.corta, compilacionOrigen: instalada.compilacion,
            versionEsperada: version.version,
            compilacionEsperada: instaladaActualizada.compilacion, iniciada: Date())
        let verificada = ResultadoInstalacionActualizacion.verificada(registroInstalacion)
        guardar(ActualizacionSoftwareView(
            actualizaciones: Actualizaciones(muestra: .alDia, verificacionInicial: verificada),
            instalada: instaladaActualizada).frame(width: 520, height: 640),
                nombre: "actualizacion-instalacion-verificada", en: carpeta, oscuro: false)
        let incompleta = ResultadoInstalacionActualizacion.incompleta(
            registroInstalacion, instalada: instalada)
        guardar(ActualizacionSoftwareView(
            actualizaciones: Actualizaciones(muestra: .error(incompleta.mensaje),
                                              verificacionInicial: incompleta),
            instalada: instalada).frame(width: 520, height: 640),
                nombre: "actualizacion-instalacion-incompleta", en: carpeta, oscuro: false)
        guardar(ActualizacionSoftwareView(
            actualizaciones: Actualizaciones(muestra: .disponible(version),
                                              verificacionInicial: incompleta),
            instalada: instalada).frame(width: 520, height: 640),
                nombre: "actualizacion-incompleta-con-version", en: carpeta, oscuro: false)
        let errorConfiguracion = "La configuración de actualizaciones no es válida. Instala nuevamente la versión publicada de Nuvex."
        guardar(ActualizacionSoftwareView(
            actualizaciones: Actualizaciones(muestra: .error(errorConfiguracion),
                                              puedeBuscar: false),
            instalada: instalada).frame(width: 520, height: 640),
                nombre: "actualizacion-error-sin-busqueda", en: carpeta, oscuro: false)
        guardar(ActualizacionSoftwareView(actualizaciones: Actualizaciones(muestra: .disponible(version)),
                                          instalada: instalada).frame(width: 520, height: 640),
                nombre: "actualizacion-disponible-oscuro", en: carpeta, oscuro: true)
        guardar(NovedadesView(version: "3.2.0", notas: notas, cerrar: {}), nombre: "novedades", en: carpeta, oscuro: false)
        guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central",
                                                    correo: .buscando(desde: Date().addingTimeInterval(-12), cuenta: "persona@example.com"))),
                nombre: "codigo-buscando", en: carpeta, oscuro: false)
        guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", codigo: "482913",
                                                    correo: .encontrado(remitente: "noreply@empresa.com"), automatico: true)),
                nombre: "codigo-recibido-oscuro", en: carpeta, oscuro: true)
        guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central",
                                                    correo: .buscando(desde: Date().addingTimeInterval(-40), cuenta: "persona@example.com",
                                                                      aviso: .sinRed))),
                nombre: "codigo-sin-red", en: carpeta, oscuro: false)
        guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.apiDesactivada))),
                nombre: "codigo-api-desactivada", en: carpeta, oscuro: false)
        guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.sesionCaducada))),
                nombre: "codigo-sesion-caducada-oscuro", en: carpeta, oscuro: true)
        // «Resolver aquí»: el problema de Google se arregla en la ventana.
        for (sufijo, oscuro) in [("claro", false), ("oscuro", true)] {
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.sesionCaducada),
                                                        resolverAqui: true)),
                    nombre: "codigo-resolver-aqui-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.sesionCaducada),
                                                        resolverAqui: true, iniciando: true)),
                    nombre: "codigo-resolver-esperando-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central",
                                                        correo: .buscando(desde: Date().addingTimeInterval(-3), cuenta: "persona@example.com"),
                                                        reanudada: "Sesión recuperada.")),
                    nombre: "codigo-resolver-reanudada-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .noConfigurado, ofrece: true)),
                    nombre: "codigo-ofrece-gmail-\(sufijo)", en: carpeta, oscuro: oscuro)
            // «Permitir aquí mismo»: falta el permiso de macOS para la sesión.
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.llaveroNoDisponible),
                                                        resolverAqui: true)),
                    nombre: "codigo-permitir-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.llaveroNoDisponible),
                                                        resolverAqui: true, permitiendo: true)),
                    nombre: "codigo-permitiendo-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", correo: .problema(.sinPermiso),
                                                    resolverAqui: true,
                                                    aviso: "Se canceló el inicio de sesión. Puedes volver a intentarlo o escribir el código.")),
                nombre: "codigo-resolver-cancelado", en: carpeta, oscuro: false)
        for (sufijo, oscuro) in [("claro", false), ("oscuro", true)] {
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central",
                                                        correo: .buscando(desde: Date().addingTimeInterval(-2), cuenta: "persona@example.com"),
                                                        habitual: 4)),
                    nombre: "codigo-habitual-\(sufijo)", en: carpeta, oscuro: oscuro)
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central",
                                                        correo: .buscando(desde: Date().addingTimeInterval(-16), cuenta: "persona@example.com"),
                                                        habitual: 4, tardando: true)),
                    nombre: "codigo-tardando-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        for (sufijo, oscuro) in [("claro", false), ("oscuro", true)] {
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central", codigo: "482913",
                                                        correo: .encontrado(remitente: ConfigCorreo.fortinet.remitente),
                                                        propuesto: true)),
                    nombre: "codigo-propuesto-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        for (sufijo, oscuro) in [("claro", false), ("oscuro", true)] {
            guardar(PanelCodigoView(solicitud: .muestra(nombre: "Oficina central",
                                                        correo: .ambiguo(AtribucionCodigo.Motivo.filtroCompartido.mensaje))),
                    nombre: "codigo-ambiguo-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        modelo.resumenGuardado = ResumenGuardado(conexiones: .hecho, contrasenas: .hecho,
                                                 ayudante: .fallo("No se pudo instalar el ayudante: se canceló la autorización de macOS. Nuvex volverá a pedirlo al conectar."))
        guardar(ListaResumenGuardado(modelo: modelo, resumen: modelo.resumenGuardado!).padding(16).frame(width: 380).background(.background),
                nombre: "guardado-resumen", en: carpeta, oscuro: false)
        borradores.seleccion = .conexion("oficina")
        guardar(ConfigurationView(modelo: modelo, borradores: borradores).frame(width: 820, height: 640),
                nombre: "ajustes-guardado-pendiente", en: carpeta, oscuro: false)
        modelo.resumenGuardado = nil
        guardar(VistaExportar(modelo: modelo, cerrar: {}, seleccion: Set(modelo.profiles.prefix(3).map(\.id))),
                nombre: "exportar-claro", en: carpeta, oscuro: false)
        for oscuro in [false, true] {
            guardar(HojaIconos(), nombre: "iconos-barra-\(oscuro ? "oscuro" : "claro")", en: carpeta, oscuro: oscuro)
            guardar(GuiaEstiloView(desplazable: false), nombre: "guia-estilo-\(oscuro ? "oscuro" : "claro")",
                    en: carpeta, oscuro: oscuro)
        }
    }

    /// Comprobación del servidor bajo el campo, con resultados fijos y
    /// servidores ficticios: no se contacta con nadie.
    private static func muestrasVerificacion(modelo: VPNModel, sufijo: String, carpeta: String, oscuro: Bool) {
        // Huella ficticia, como la de un certificado de fábrica.
        let huella = "7f3a91c24be0d8152c6ea0f493b75d18e2a90c47b6f13e85a9d261c0f87b2e94"
        func cert(aceptado: Bool = true, via: String? = nil, verificacion: Int = 0, nombre: Bool = true, cadena: Int = 2,
                  emisor: String = "DigiCert Global G2", organizacion: String? = "DigiCert Inc",
                  vence: Double = 1_804_204_799) -> InformeSondeo.Certificado {
            InformeSondeo.Certificado(aceptado: aceptado, via: via ?? (aceptado ? "autoridad" : "ninguna"),
                                      verificacion: verificacion, nombre: nombre, autofirmado: false, cadena: cadena,
                                      aia: true, noAntes: 1_780_000_000, noDespues: vence, huella: huella,
                                      sujeto: "FGT60F0000000000", emisor: emisor, emisorOrganizacion: organizacion)
        }
        func informe(red: String = "ok", fortinet: String? = nil, cert: InformeSondeo.Certificado? = nil) -> InformeSondeo {
            InformeSondeo(red: red, tls: red == "ok" ? "ok" : nil, fortinet: fortinet, senales: [], cert: cert)
        }
        let fabrica = cert(aceptado: false, verificacion: 19, nombre: false, cadena: 3,
                           emisor: "fortinet-subca2001", organizacion: "Fortinet", vence: 2_714_083_199)
        let veredictoFabrica = VeredictoServidor.interpretar(
            direccion: DireccionServidor("vpn.oficina.example")!, trust: "system",
            informe: informe(cert: fabrica), redDisponible: true)
        // Un servidor que no envía su intermedio; el certificado es ficticio.
        var intermedioCompletado = cert(via: "intermedio", verificacion: 0, cadena: 1,
                                        emisor: "RapidSSL TLS RSA CA G1", organizacion: "DigiCert Inc")
        intermedioCompletado.intermedio = Data([0x30, 0x82, 0x01, 0x2c] + [UInt8](repeating: 0x4e, count: 300))
            .base64EncodedString()
        let casos: [(String, String, EstadoVerificacion, String?)] = [
            ("comprobando", "vpn.empresa.example", .comprobando(.certificado), nil),
            ("valido", "vpn.empresa.example", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("vpn.empresa.example")!, trust: "system",
                informe: informe(fortinet: "si", cert: cert()), redDisponible: true)), nil),
            ("completado", "vpn.escuela.example", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("vpn.escuela.example")!, trust: "system",
                informe: informe(fortinet: "si", cert: intermedioCompletado), redDisponible: true)), nil),
            ("pegado", "vpn.escuela.example:10443", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("vpn.escuela.example:10443")!, trust: "system",
                informe: informe(fortinet: "si", cert: cert(emisor: "Sectigo RSA", organizacion: "Sectigo Limited")),
                redDisponible: true, grupo: "alumnos")), "alumnos"),
            ("fabrica", "vpn.oficina.example", .lista(veredictoFabrica), nil),
            ("comparar", "vpn.oficina.example", .lista(veredictoFabrica), nil),
            ("confiado", "vpn.oficina.example", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("vpn.oficina.example")!, trust: "sha256:" + huella,
                informe: informe(fortinet: "si", cert: cert(via: "huella", nombre: false, cadena: 3,
                                                            emisor: "fortinet-subca2001", organizacion: "Fortinet",
                                                            vence: 2_714_083_199)),
                redDisponible: true)), nil),
            ("noforti", "empresa.example", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("empresa.example")!, trust: "system",
                informe: informe(fortinet: "no", cert: cert()), redDisponible: true)), nil),
            ("interno", "vpn.intranet.example", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("vpn.intranet.example")!, trust: "system",
                informe: informe(red: "sinResolver"), redDisponible: true)), nil),
            ("puerto", "vpn.empresa.example", .lista(VeredictoServidor.interpretar(
                direccion: DireccionServidor("vpn.empresa.example")!, trust: "system",
                informe: informe(red: "sinRespuesta"), alterno: informe(fortinet: "si", cert: cert()),
                redDisponible: true)), nil),
        ]
        for (nombre, servidor, estado, grupo) in casos {
            let borrador = BorradorBienvenida()
            borrador.perfil.server = servidor
            borrador.perfil.username = "persona"
            borrador.password = "ficticia"
            if nombre == "comparar" { borrador.huellaOrganizacionMuestra = huella }
            if nombre == "confiado" { borrador.perfil.trust = "sha256:" + huella }
            if nombre == "completado", let completada = estado.veredicto?.trustCompletada {
                borrador.perfil.trust = completada
            }
            if let grupo {
                borrador.perfil.realm = grupo
                borrador.grupoDeDireccion = grupo
            }
            guardar(BienvenidaView(modelo: modelo, borrador: borrador,
                                   verificacion: VerificacionServidor(estadoFijo: estado), cerrar: {})
                .frame(width: 520, height: grupo == nil && !["fabrica", "comparar"].contains(nombre) ? 700 : 940),
                    nombre: "alta-servidor-\(nombre)-\(sufijo)", en: carpeta, oscuro: oscuro)
        }
        // Conexión guardada cuyo servidor presenta otro certificado.
        let anterior = "0c47b6f13e85a9d261c0f87b2e947f3a91c24be0d8152c6ea0f493b75d18e2a9"
        let cambio = VeredictoServidor.interpretar(
            direccion: DireccionServidor("vpn.oficina.example")!, trust: "sha256:" + anterior,
            informe: informe(cert: fabrica), redDisponible: true)
        guardar(Form {
            Section {
                LabeledContent("Servidor", value: "vpn.oficina.example")
                EstadoServidorVista(estado: .lista(cambio), huellaGuardada: anterior, alConfiar: { _ in })
            }
        }
        .formStyle(.grouped).frame(width: 560, height: 520),
                nombre: "ajustes-servidor-cambio-\(sufijo)", en: carpeta, oscuro: oscuro)
    }

    private static func capturarPapelera(en carpeta: String) {
        let temporal = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-papelera-muestra-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporal) }
        let preferencias = Preferencias(url: temporal.appendingPathComponent("ajustes.json"))
        let continuar = DispatchSemaphore(value: 0)
        defer { continuar.signal() }
        let comprobando = CuentaGoogle(lectorSegundoPlano: { _ in
            continuar.wait()
            return (nil, errSecInteractionNotAllowed)
        }, clienteNuvex: nil)
        for oscuro in [false, true] {
            guardar(AjustesCuentaGoogle(cuenta: comprobando, preferencias: preferencias)
                .frame(width: 540, height: 580),
                nombre: "google-comprobando-\(oscuro ? "oscuro" : "claro")", en: carpeta, oscuro: oscuro)
        }
        let datos = Data(#"{"clienteID":"muestra.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"persona@example.com","permisos":["https://www.googleapis.com/auth/gmail.modify"]}"#.utf8)
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (datos, 0) },
            escritorLlavero: { _ in false }, borradorLlavero: { false },
            pedirTokens: { _ in throw ErrorGoogle.respuesta("invalid_grant") }, clienteNuvex: nil)
        for activar in [false, true] {
            preferencias.modificar { $0.enviarCorreoPapelera = activar }
            for oscuro in [false, true] {
                for (ancho, alto) in [(CGFloat(540), CGFloat(580)), (CGFloat(880), CGFloat(820))] {
                    guardar(AjustesCuentaGoogle(cuenta: cuenta, preferencias: preferencias)
                        .frame(width: ancho, height: alto),
                        nombre: "google-papelera-\(activar ? "activa" : "inactiva")-\(Int(ancho))-\(oscuro ? "oscuro" : "claro")",
                        en: carpeta, oscuro: oscuro)
                }
            }
        }
        let soloLectura = CuentaGoogle(lectorLlavero: { _ in
            (Data(#"{"clienteID":"muestra.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"persona@example.com"}"#.utf8), 0)
        }, escritorLlavero: { _ in false }, borradorLlavero: { false }, clienteNuvex: nil)
        for oscuro in [false, true] {
            guardar(AjustesCuentaGoogle(cuenta: soloLectura, preferencias: preferencias)
                .frame(width: 540, height: 580),
                nombre: "google-papelera-permiso-pendiente-\(oscuro ? "oscuro" : "claro")", en: carpeta, oscuro: oscuro)
        }
        var caducidadComprobada = false
        Task {
            _ = try? await cuenta.tokenAcceso() // Renovación ficticia: no contacta Google.
            caducidadComprobada = true
        }
        let limite = Date().addingTimeInterval(5)
        while !caducidadComprobada && Date() < limite {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(caducidadComprobada)
        for oscuro in [false, true] {
            guardar(AjustesCuentaGoogle(cuenta: cuenta, preferencias: preferencias)
                .frame(width: 540, height: 580),
                nombre: "google-papelera-sesion-caducada-\(oscuro ? "oscuro" : "claro")", en: carpeta, oscuro: oscuro)
        }
    }

    /// La cuenta con su resultado: «Sesión guardada» hasta leer un código en
    /// esta sesión y «Funciona» después, con las conexiones que la usan.
    private static func capturarCuentaLectura(modelo: VPNModel, en carpeta: String) {
        let temporal = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-cuenta-lectura-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporal) }
        let preferencias = Preferencias(url: temporal.appendingPathComponent("ajustes.json"))
        preferencias.modificar {
            $0.correo["oficina"] = .fortinet
            $0.correo["sur"] = .fortinet
            $0.registrarLectura(de: "oficina", servidor: "vpn.empresa.com:443", segundos: 4, fecha: Date())
        }
        let datos = Data(#"{"clienteID":"muestra.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"persona@example.com"}"#.utf8)
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (datos, 0) },
            escritorLlavero: { _ in false }, borradorLlavero: { false },
            pedirTokens: { _ in throw ErrorGoogle.sinSesion }, clienteNuvex: nil)
        for caso in ["guardada", "funciona"] {
            if caso == "funciona" { cuenta.registrarLecturaCorrecta(sesion: cuenta.idSesion) }
            for oscuro in [false, true] {
                for (ancho, alto) in [(CGFloat(540), CGFloat(520)), (CGFloat(880), CGFloat(640))] {
                    guardar(AjustesCuentaGoogle(modelo: modelo, cuenta: cuenta, preferencias: preferencias)
                        .frame(width: ancho, height: alto),
                        nombre: "google-cuenta-\(caso)-\(Int(ancho))-\(oscuro ? "oscuro" : "claro")",
                        en: carpeta, oscuro: oscuro)
                }
            }
        }
    }

    private static func capturarEditorCorreo(en carpeta: String) {
        let temporal = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-editor-correo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporal) }
        let datos = Data(#"{"clienteID":"muestra.apps.googleusercontent.com","secreto":"ficticio","tokenRenovacion":"ficticio","correo":"persona@example.com"}"#.utf8)
        let cuenta = CuentaGoogle(lectorLlavero: { _ in (datos, 0) },
            escritorLlavero: { _ in false }, borradorLlavero: { false },
            pedirTokens: { _ in throw ErrorGoogle.sinSesion }, clienteNuvex: nil)
        let servidor = "vpn.example.invalid"
        for caso in ["guardada", "pide-codigo", "correo-detectado", "solo-lectura", "personalizada", "con-lectura"] {
            let url = temporal.appendingPathComponent("\(caso)/ajustes.json")
            let preferencias = Preferencias(url: url)
            switch caso {
            case "pide-codigo":
                preferencias.modificar { $0.registrarPeticion(de: "muestra", servidor: servidor, pideCodigo: true) }
            case "correo-detectado":
                preferencias.modificar {
                    $0.registrarCorreo(de: "muestra", servidor: servidor, remitente: ConfigCorreo.fortinet.remitente, segundos: 4)
                }
            case "personalizada":
                preferencias.modificar { $0.correo["muestra"] = ConfigCorreo(remitente: "noreply@empresa.example", asunto: "Código de acceso") }
            case "con-lectura":
                preferencias.modificar {
                    $0.correo["muestra"] = .fortinet
                    $0.registrarLectura(de: "muestra", servidor: servidor, segundos: 4,
                                        fecha: Date().addingTimeInterval(-86_400))
                }
            default:
                preferencias.modificar { $0.correo["muestra"] = .fortinet }
            }
            if caso == "solo-lectura" {
                guard let datos = try? Data(contentsOf: url),
                      var json = try? JSONSerialization.jsonObject(with: datos) as? [String: Any] else {
                    preconditionFailure("no se prepararon los ajustes ficticios")
                }
                json["version"] = 999
                try! JSONSerialization.data(withJSONObject: json).write(to: url)
                preferencias.cargar()
            }
            for oscuro in [false, true] {
                guardar(Form {
                    AvisoCodigoCorreo(perfilID: "muestra", servidor: servidor, preferencias: preferencias)
                    SeccionCodigoCorreo(perfilID: "muestra", servidor: servidor,
                        preferencias: preferencias, cuenta: cuenta)
                }.formularioNuvex().frame(width: 540, height: 580),
                    nombre: "editor-correo-\(caso)-\(oscuro ? "oscuro" : "claro")", en: carpeta, oscuro: oscuro)
            }
        }
    }

    private static func guardar<V: View>(_ vista: V, nombre: String, en carpeta: String, oscuro: Bool) {
        // Como una ventana activa: los controles con tinte, las barras de
        // progreso y la selección se dibujan como en uso, no atenuados. No se
        // activa la app de verdad para no quitar el foco a quien la ejecuta.
        // La imagen solo recoge la vista, no la ventana: se le da el fondo de
        // ventana del sistema que macOS pinta en las ventanas reales.
        let host = NSHostingView(rootView: vista.background(Paleta.ventana)
            .environment(\.controlActiveState, .key).id(nombre))
        host.appearance = NSAppearance(named: oscuro ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let ventana = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        ventana.appearance = host.appearance
        ventana.contentView = host
        ventana.orderFrontRegardless()
        ventana.makeFirstResponder(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let url = URL(fileURLWithPath: carpeta).appendingPathComponent(nombre + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        ventana.orderOut(nil)
    }
}

/// Estados del icono sobre una barra de menús, a 1x y ampliados.
private struct HojaIconos: View {
    @Environment(\.colorScheme) private var apariencia
    private let estados: [(String, IconoBarra.Estado)] = {
        typealias E = IconoBarra.Estado
        return [
            ("Sin conexión", .desconectado), ("Conectando", E(contorno: 0)), ("", E(contorno: 4)),
            ("Código", E(esquina: .sobre)), ("Enciende", E(nucleo: .verde, transicion: .encender(1))),
            ("Conectada", .conectado), ("Varias", E(nucleo: .verde, esquina: .cifra(2))),
            ("Desconectando", E(nucleo: .gris)), ("Se apaga", E(transicion: .apagar(3))),
            ("Sin comprobar", E(nucleo: .gris, esquina: .duda)), ("Atención", E(esquina: .atencion)),
            ("Caída y otra activa", E(nucleo: .verde, esquina: .atencion)),
        ]
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                ForEach(Array(estados.enumerated()), id: \.offset) { _, par in icono(par.1) }
            }
            .padding(.horizontal, 12).frame(height: 24)
            .background(.bar)
            HStack(alignment: .top, spacing: 20) {
                ForEach(Array(estados.enumerated()), id: \.offset) { _, par in
                    VStack(spacing: 6) {
                        icono(par.1).scaleEffect(4).frame(width: 72, height: 72)
                        Text(par.0).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(20)
        .background(.background)
    }

    private func icono(_ estado: IconoBarra.Estado) -> some View {
        Image(nsImage: IconoBarra.imagen(estado, oscuro: apariencia == .dark))
            .renderingMode(estado.tieneColor ? .original : .template)
            .foregroundStyle(.primary)
    }
}

extension VPNModel {
    convenience init(muestra: Void) {
        self.init(sinArrancar: ())
        esMuestra = true
        confirmarConfiguracionDeMuestra()
        func estado(_ id: String, _ nombre: String, conectada: Bool = false, ip: String = "", iface: String = "",
                    rutas: Int = 0, inicio: Date? = nil, configurada: Bool = true) -> VPNStatus {
            VPNStatus(id: id, name: nombre, connected: conectada, pid: conectada ? 1 : 0, ip: ip, iface: iface,
                      networks: Array(repeating: "10.0.0.0/8", count: rutas), enabled: true,
                      configured: configurada, helperReady: true, inicio: inicio)
        }
        vpns = [
            estado("oficina", "Oficina central", conectada: true, ip: "10.0.0.7", iface: "ppp0", rutas: 14,
                   inicio: Date().addingTimeInterval(-72 * 60)),
            estado("prepa", "Prepa · Sedes"),
            estado("norte", "Cliente Norte"),
            estado("lab", "Laboratorio"),
            estado("sur", "Sucursal Sur"),
        ]
        func perfil(_ id: String, _ nombre: String, _ servidor: String, _ usuario: String) -> VPNProfile {
            VPNProfile(id: id, name: nombre, server: servidor, username: usuario, trust: "system", realm: "",
                       manageRoutes: true, manageDNS: true, enabled: true)
        }
        profiles = [
            perfil("oficina", "Oficina central", "vpn.empresa.com:443", "usuario.demo"),
            perfil("prepa", "Prepa · Sedes", "acceso.prepa.example:10443", "cuenta.demo"),
            perfil("norte", "Cliente Norte", "remote.norte.example", "consultor02"),
            perfil("lab", "Laboratorio", "lab.example:8443", "invitado"),
            perfil("sur", "Sucursal Sur", "sur.example:443", "usuario.demo"),
        ]
        passwordStatuses = ["oficina": .saved, "prepa": .saved, "norte": .saved, "lab": .saved, "sur": .missing]
        estados = ["norte": .error(Fallo.interpretar("Could not authenticate to gateway")), "prepa": .conectando]
        inicioConexion = ["prepa": Date().addingTimeInterval(-14)]
        simularCaida("lab", fecha: Calendar.current.date(bySettingHour: 10, minute: 31, second: 0, of: Date()) ?? Date())
    }
}
#endif
