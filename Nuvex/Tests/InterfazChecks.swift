import Foundation
import AppKit
import SwiftUI

/// Comprobaciones de la lógica de interfaz que no depende de AppKit:
/// traducción de fallos del motor, validación de campos y duraciones.
@main
struct InterfazChecks {
    static func main() {
        let intentoAnterior = Date(timeIntervalSince1970: 1)
        let intentoNuevo = Date(timeIntervalSince1970: 2)
        precondition(VigenciaIntentoConexion.corresponde(intentoNuevo, al: intentoNuevo))
        precondition(!VigenciaIntentoConexion.corresponde(intentoAnterior, al: intentoNuevo),
                     "un temporizador anterior no debe afectar una reconexión")
        precondition(GeometriaVentanaCodigo.nivelVentana == .floating)
        precondition(GeometriaVentanaCodigo.esPanelFlotante)

        // La ventana del código permanece dentro del área visible, incluso en
        // una pantalla pequeña, secundaria o al escalonar varias solicitudes.
        func contiene(_ exterior: NSRect, _ interior: NSRect) -> Bool {
            interior.minX >= exterior.minX && interior.maxX <= exterior.maxX
                && interior.minY >= exterior.minY && interior.maxY <= exterior.maxY
        }
        let principal = NSRect(x: 0, y: 40, width: 1_280, height: 680)
        let marcoPrincipal = GeometriaVentanaCodigo.marco(
            areaVisible: principal, tamanoIdeal: NSSize(width: 360, height: 340), indice: 0)
        precondition(contiene(principal, marcoPrincipal))
        let esquina = NSPoint(x: marcoPrincipal.minX, y: marcoPrincipal.maxY)
        let marcoCompacto = GeometriaVentanaCodigo.marco(
            areaVisible: principal, tamanoIdeal: NSSize(width: 360, height: 180), indice: 0,
            esquinaSuperior: esquina)
        precondition(marcoCompacto.height == 180 && marcoCompacto.minX == esquina.x && marcoCompacto.maxY == esquina.y,
                     "un mensaje más corto debe reducir el panel sin mover su borde superior")
        let secundaria = NSRect(x: -1_024, y: 23, width: 1_024, height: 745)
        let marcoSecundario = GeometriaVentanaCodigo.marco(
            areaVisible: secundaria, tamanoIdeal: NSSize(width: 360, height: 560), indice: 3)
        precondition(contiene(secundaria, marcoSecundario))
        let pequena = NSRect(x: 100, y: 100, width: 320, height: 240)
        let marcoPequeno = GeometriaVentanaCodigo.marco(
            areaVisible: pequena, tamanoIdeal: NSSize(width: 360, height: 340), indice: 1,
            esquinaSuperior: esquina)
        precondition(contiene(pequena, marcoPequeno))

        let activa = #"[{"id":"vpn-a","name":"Oficina","connected":true,"pid":123,"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true}]"#
        let detenida = activa.replacingOccurrences(of: "\"connected\":true", with: "\"connected\":false")
        precondition(!EstadoMotor.confirmaDesconexion(["vpn-a"], codigo: 0, salida: activa))
        precondition(EstadoMotor.confirmaDesconexion(["vpn-a"], codigo: 0, salida: detenida))
        precondition(!EstadoMotor.confirmaDesconexion(["vpn-a"], codigo: 1, salida: detenida))
        precondition(!EstadoMotor.confirmaDesconexion(["vpn-a"], codigo: 0, salida: "respuesta incompleta"))
        precondition(!EstadoMotor.confirmaDesconexion(["vpn-a"], codigo: 0, salida: "[]"))

        // Fallos del motor → mensaje y acción para la fila del panel.
        let credenciales = Fallo.interpretar("ERROR:  Could not authenticate to gateway. Please check the password, client certificate, etc.\n")
        precondition(credenciales.titulo == "Autenticación rechazada")
        precondition(credenciales.accion == .ajustes("Contraseña…"))
        precondition(credenciales.codigo == .autenticacion)
        precondition(credenciales.permiteReintentar)
        // Rechazo después de pedir el código: el servidor aceptó la contraseña,
        // así que la acción es reintentar (código nuevo), no cambiar datos. El
        // motor no distingue código rechazado, fallo de red u hostcheck: el
        // título no debe atribuirlo al código.
        let codigoTardio = Fallo.interpretar("INFO:   Connected to gateway.\nWARN:   Unknown authentication result: 3\nINFO:   NUVEX_OTP_REQUIRED\nERROR:  Could not authenticate to gateway. Please check the password, client certificate, etc.\n")
        precondition(codigoTardio.codigo == .verificacionIncompleta)
        precondition(codigoTardio.titulo == "Verificación no completada")
        precondition(!codigoTardio.titulo.localizedCaseInsensitiveContains("código"))
        precondition(codigoTardio.accion == .reintentar("Reintentar"))
        precondition(!codigoTardio.permiteReintentar, "la acción principal ya reintenta")
        precondition(!codigoTardio.seCorrige(de: VPNProfile.nuevo(), a: VPNProfile.nuevo()))
        let otpCancelado = Fallo.interpretar("NUVEX_OTP_REQUIRED\nCould not authenticate to gateway", codigoCancelado: true)
        precondition(otpCancelado.codigo == .cancelada)
        // Con los tiempos del intento se nombra la causa: el correo llegó tarde.
        let pedido = Date(timeIntervalSince1970: 1_000_000)
        let correoTarde = Fallo.conCodigoTardio(codigoTardio, solicitado: pedido,
            entregado: pedido.addingTimeInterval(229), llegadaCorreo: pedido.addingTimeInterval(227))
        precondition(correoTarde.titulo == "El correo con el código llegó tarde")
        precondition(correoTarde.detalle.contains("3 min 47 s"), correoTarde.detalle)
        precondition(correoTarde.accion == .reintentar("Reintentar") && correoTarde.codigo == .verificacionIncompleta)
        let correoATiempo = Fallo.conCodigoTardio(codigoTardio, solicitado: pedido,
            entregado: pedido.addingTimeInterval(25), llegadaCorreo: pedido.addingTimeInterval(20))
        precondition(correoATiempo == codigoTardio, "un correo a tiempo conserva el fallo genérico")
        let escritoTarde = Fallo.conCodigoTardio(codigoTardio, solicitado: pedido,
            entregado: pedido.addingTimeInterval(90), llegadaCorreo: nil)
        precondition(escritoTarde.titulo == codigoTardio.titulo && escritoTarde.detalle.contains("1 min 30 s")
                     && escritoTarde.detalle.contains("probablemente"), "a mano solo se conoce el tiempo transcurrido")
        // Una hora de Gmail incoherente con los relojes locales no se usa.
        let relojAdelantado = Fallo.conCodigoTardio(codigoTardio, solicitado: pedido,
            entregado: pedido.addingTimeInterval(20), llegadaCorreo: pedido.addingTimeInterval(200))
        precondition(relojAdelantado == codigoTardio, "un correo «posterior» a su uso no prueba un retraso")
        let relojAtrasado = Fallo.conCodigoTardio(codigoTardio, solicitado: pedido,
            entregado: pedido.addingTimeInterval(90), llegadaCorreo: pedido.addingTimeInterval(-120))
        precondition(relojAtrasado.titulo == codigoTardio.titulo, "sin hora fiable se cae a lo transcurrido")
        precondition(Fallo.conCodigoTardio(codigoTardio, solicitado: nil, entregado: pedido, llegadaCorreo: pedido) == codigoTardio)
        precondition(Fallo.conCodigoTardio(credenciales, solicitado: pedido, entregado: pedido.addingTimeInterval(300),
                                           llegadaCorreo: pedido.addingTimeInterval(300)) == credenciales,
                     "solo se precisa una verificación incompleta")
        precondition(Fallo.duracion(45) == "45 s" && Fallo.duracion(240) == "4 min")
        let ocupado = Fallo.interpretar("otra operación sobre esta VPN sigue en curso")
        precondition(ocupado.titulo == "Otra operación sigue en curso" && ocupado.accion == .reintentar("Reintentar"))
        precondition(Fallo.cancelacionSinConfirmar.accion == .ninguna)
        // Un estado en duda nunca se «descarta»: se comprueba.
        precondition(EstadoEfectivo.error(.cancelacionSinConfirmar).accion == .comprobar)
        precondition(EstadoEfectivo.error(Fallo.interpretar("la VPN ya esta activa")).accion == .comprobar)
        precondition(Formato.primeraFrase("No se pudo instalar el ayudante: falta. Detalle técnico.") ==
                     ("No se pudo instalar el ayudante: falta.", "Detalle técnico."))
        precondition(Formato.primeraFrase("Una sola frase.") == ("Una sola frase.", nil))
        let tunel = Fallo.interpretar("ERROR:  Could not authenticate to the gateway. Please make sure tunnel mode is allowed by the gateway.")
        precondition(tunel.titulo == "El servidor rechazó el túnel")
        precondition(tunel.accion == .ajustes("Opciones…"))
        // El botón de la fila abre el dato que lo corrige, ya enfocado.
        precondition(EstadoEfectivo.error(tunel).campo(perfil: nil) == .opciones)
        precondition(EstadoEfectivo.error(credenciales).campo(perfil: nil) == .contrasena)
        precondition(EstadoEfectivo.error(Fallo.interpretar("getaddrinfo failed")).campo(perfil: nil) == .servidor)
        precondition(EstadoEfectivo.faltaContrasena.campo(perfil: nil) == .contrasena)
        precondition(EstadoEfectivo.error(.cancelacionSinConfirmar).campo(perfil: nil) == nil)
        precondition(tunel.permiteReintentar)
        precondition(!Fallo.interpretar("NUVEX_TLS_VERIFY_FAILED").permiteReintentar)
        precondition(!Fallo.credencialDeOtroDestino.permiteReintentar)
        precondition(!Fallo.interpretar("ERROR:  connect: Operation timed out").permiteReintentar)
        precondition(Fallo.interpretar("NUVEX_TLS_VERIFY_FAILED\nERROR: Gateway certificate validation failed").titulo == "Certificado no verificado")
        precondition(Fallo.interpretar("ERROR:  getaddrinfo: nodename nor servname provided, or not known").titulo == "No se encuentra el servidor")
        let sinRespuesta = Fallo.interpretar("ERROR:  connect: Operation timed out")
        precondition(sinRespuesta.accion == .reintentar("Reintentar"))
        precondition(sinRespuesta.codigo == .servidorNoResponde)
        let cancelado = Fallo.interpretar("Could not authenticate to gateway", codigoCancelado: true)
        precondition(cancelado.titulo == "Conexión cancelada")
        precondition(cancelado.codigo == .cancelada)
        let generico = Fallo.interpretar("NUVEX_OTP_REQUIRED\nnuvex: perfil desactivado\n")
        precondition(generico.titulo == "No se pudo conectar")
        precondition(generico.detalle.contains("Internet"))
        precondition(!generico.detalle.contains("perfil desactivado"))
        precondition(Fallo.interpretar("").detalle.contains("registro"))

        // Validación con las mismas reglas que nuvexconfig.py.
        for valido in ["vpn.empresa.com", "vpn.empresa.com:443", "https://vpn.empresa.com:10443/", "[fe80::1]:443"] {
            precondition(Validacion.servidorValido(valido), valido)
        }
        for invalido in ["vpn empresa", "vpn.empresa.com:0", "vpn.empresa.com:70000", "ftp://vpn", "-vpn.com"] {
            precondition(!Validacion.servidorValido(invalido), invalido)
        }
        // Una conexión no puede ocupar la entrada de la sesión de Google.
        func perfil(_ id: String, _ usuario: String) -> VPNProfile {
            VPNProfile(id: id, name: "Importada", server: "vpn.empresa.com", username: usuario, trust: "system",
                       realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        }
        precondition((try? Validacion.validarColeccion([perfil("google", "cuenta")])) == nil,
                     "la clave de Google queda reservada")
        precondition((try? Validacion.validarColeccion([perfil("google", "ana"), perfil("otra", "cuenta")])) != nil,
                     "solo se rechaza el destino exacto de la sesión de Google")
        // El motor conecta por IPv4: el formulario lo explica en el servidor,
        // pero una configuración guardada con IPv6 no bloquea las demás.
        var ipv6 = VPNProfile(id: "v6", name: "V6", server: "[2001:db8::1]:443", username: "ana", trust: "system",
                              realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        precondition(Validacion.esIPv6(ipv6.server))
        precondition(Validacion.errores(ipv6)[.servidor] == Validacion.avisoIPv6)
        precondition(Validacion.motivo(ipv6) == nil)
        ipv6.server = "vpn.empresa.com:10443"
        precondition(!Validacion.esIPv6(ipv6.server))
        precondition(Validacion.errores(ipv6).isEmpty)
        ipv6.server = "192.0.2.10"
        precondition(Validacion.errores(ipv6).isEmpty)
        precondition(Validacion.huellaValida("system"))
        precondition(Validacion.huellaValida("sha256:" + String(repeating: "a", count: 64)))
        precondition(!Validacion.huellaValida("sha256:" + String(repeating: "a", count: 63)))
        precondition(!Validacion.huellaValida("sha256:" + String(repeating: "g", count: 64)))
        precondition(!Validacion.huellaValida("sha256:" + String(repeating: "Ａ", count: 64)))
        precondition(!Validacion.huellaValida("otro"))

        var perfil = VPNProfile.nuevo()
        precondition(Validacion.motivo(perfil) == "Falta el nombre de la conexión.")
        perfil.name = "Oficina"
        precondition(Validacion.motivo(perfil) == "Falta el servidor.")
        perfil.enabled = false
        precondition(Validacion.motivo(perfil) == nil, "una conexión oculta puede guardarse incompleta")
        perfil.enabled = true
        perfil.server = " vpn.empresa.com:443 "
        perfil.username = "ana"
        precondition(Validacion.motivo(perfil) == nil)
        precondition(perfil.normalizado.server == "vpn.empresa.com:443")
        perfil.username = "  ana "
        precondition(perfil.normalizado.username == "ana")
        perfil.trust = "otro"
        precondition(Validacion.motivo(perfil) != nil)
        perfil.trust = "system"
        perfil.realm = String(repeating: "r", count: 129)
        precondition(Validacion.motivo(perfil)?.contains("grupo de acceso") == true)
        perfil.realm = ""
        perfil.name = "Oficina\nOtra"
        precondition(Validacion.motivo(perfil) != nil)
        perfil.name = String(repeating: "e\u{0301}", count: 31)
        precondition(Validacion.motivo(perfil)?.contains("60 caracteres") == true)
        perfil.name = "Oficina"
        perfil.username = "ana\nb"
        precondition(Validacion.motivo(perfil) != nil)
        perfil.username = "ana"
        precondition(Validacion.motivo(perfil) == nil)
        precondition(VPNProfile.nuevo().id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil)

        // El nombre automático solo se propone al crear desde la interfaz.
        var alta = VPNProfile.nuevo()
        alta.server = " https://vpn.empresa.com:10443/ "
        alta.username = " persona "
        precondition(alta.conNombreSugerido.name == "vpn.empresa.com")
        precondition(alta.conNombreSugerido.server == "https://vpn.empresa.com:10443/")
        precondition(alta.conNombreSugerido.username == "persona")
        precondition(alta.conNombreSugerido.trust == "system")
        alta.name = "Mi oficina"
        precondition(alta.conNombreSugerido.name == "Mi oficina")
        alta.name = ""
        alta.server = "vpn empresa"
        precondition(alta.conNombreSugerido.name.isEmpty)
        alta.server = String(repeating: "a", count: 61) + ".example"
        precondition(alta.conNombreSugerido.name.count == 60)
        alta.server = "[2001:db8::1]:443"
        precondition(!alta.conNombreSugerido.name.isEmpty)

        var recuperacion = RecuperacionConexion()
        precondition(!recuperacion.reservar("oficina", activada: false, disponible: true))
        precondition(!recuperacion.reservar("oficina", activada: true, disponible: false))
        precondition(recuperacion.reservar("oficina", activada: true, disponible: true))
        precondition(!recuperacion.reservar("oficina", activada: true, disponible: true))
        precondition(recuperacion.reservar("escuela", activada: true, disponible: true))
        recuperacion.permitirNuevoIntento("oficina")
        precondition(recuperacion.reservar("oficina", activada: true, disponible: true))
        precondition(!recuperacion.reservar("escuela", activada: true, disponible: true))

        // Una recuperación aplazada sin red no consume el único intento.
        var aplazada = RecuperacionConexion()
        precondition(aplazada.puedeIntentar("oficina"))
        precondition(!aplazada.reservar("oficina", activada: true, disponible: false))
        precondition(aplazada.puedeIntentar("oficina"))
        precondition(aplazada.reservar("oficina", activada: true, disponible: true))
        precondition(!aplazada.puedeIntentar("oficina"))

        var primera = alta
        primera.name = "Oficina"; primera.server = "vpn.example"; primera.username = "persona"
        var segunda = VPNProfile.nuevo()
        segunda.name = "Escuela"; segunda.server = "vpn.example"; segunda.username = "persona"
        let fallo = Fallo.interpretar("Operation timed out")
        precondition(ReaperturaNuvex.conexion(perfiles: [primera, segunda],
            estados: [primera.id: .conectada, segunda.id: .error(fallo)], enCurso: []) == segunda.id)
        precondition(ReaperturaNuvex.conexion(perfiles: [primera, segunda],
            estados: [primera.id: .conectada], enCurso: [segunda.id]) == segunda.id)
        segunda.enabled = false
        precondition(ReaperturaNuvex.conexion(perfiles: [segunda, primera],
            estados: [segunda.id: .error(fallo)], enCurso: []) == primera.id)
        precondition(ReaperturaNuvex.conexion(perfiles: [], estados: [:], enCurso: []) == nil)

        // Colores informativos opacos con las dos apariencias reales de AppKit.
        func luminancia(_ color: Color) -> Double {
            let rgb = NSColor(color).usingColorSpace(.sRGB)!
            func lineal(_ valor: Double) -> Double {
                valor <= 0.04045 ? valor / 12.92 : pow((valor + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * lineal(rgb.redComponent) + 0.7152 * lineal(rgb.greenComponent)
                + 0.0722 * lineal(rgb.blueComponent)
        }
        for apariencia in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: apariencia)!.performAsCurrentDrawingAppearance {
                for fondo in [Paleta.ventana, Color(nsColor: .underPageBackgroundColor), Paleta.superficie] {
                    for texto in [Paleta.textoSecundario, Paleta.avisoTexto, Paleta.errorTexto, Paleta.exitoTexto, Paleta.infoTexto] {
                        let a = luminancia(fondo), b = luminancia(texto)
                        precondition((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5,
                                     "el texto informativo debe alcanzar contraste AA")
                    }
                }
            }
        }

        // Duraciones que muestra el panel.
        let inicio = Date(timeIntervalSince1970: 0)
        precondition(Formato.duracion(desde: inicio, hasta: inicio.addingTimeInterval(30)) == "ahora")
        precondition(Formato.duracion(desde: inicio, hasta: inicio.addingTimeInterval(12 * 60)) == "12 min")
        precondition(Formato.duracion(desde: inicio, hasta: inicio.addingTimeInterval(72 * 60)) == "1 h 12 min")
        precondition(Formato.duracion(desde: inicio, hasta: inicio.addingTimeInterval(2 * 3600)) == "2 h")
        precondition(Formato.duracion(desde: inicio, hasta: inicio.addingTimeInterval(51 * 3600)) == "2 d 3 h")
        precondition(Formato.duracion(desde: inicio, hasta: inicio.addingTimeInterval(-60)) == "ahora")

        // Resumen de la cabecera del panel: una VPN que conecta o se
        // desconecta no oculta las que siguen activas.
        precondition(Formato.resumenPanel(conectadas: 0, conectando: 0, desconectando: 0, hayVisibles: false) == "")
        precondition(Formato.resumenPanel(conectadas: 0, conectando: 0, desconectando: 0, hayVisibles: true) == "Sin conexiones activas")
        precondition(Formato.resumenPanel(conectadas: 1, conectando: 0, desconectando: 0, hayVisibles: true) == "1 conectada")
        precondition(Formato.resumenPanel(conectadas: 1, conectando: 1, desconectando: 0, hayVisibles: true) == "1 conectada · 1 conectando",
                     "la cabecera no debe ocultar la VPN activa mientras otra conecta")
        precondition(Formato.resumenPanel(conectadas: 2, conectando: 0, desconectando: 1, hayVisibles: true) == "2 conectadas · 1 desconectando")
        precondition(Formato.resumenPanel(conectadas: 0, conectando: 2, desconectando: 0, hayVisibles: true) == "2 conectando")
        precondition(Formato.resumenPanel(conectadas: 1, conectando: 1, desconectando: 0, hayVisibles: false, separador: ", ")
                     == "1 conectada, 1 conectando", "la descripción del icono usa el mismo resumen")
        // Cada VPN cuenta una sola vez: cancelar conserva `.conectando` hasta confirmarse.
        let cancelada = Formato.conteoPanel(conectadas: [], conectando: ["a"], desconectando: ["a"])
        precondition(cancelada == (0, 0, 1), "una cancelación en curso cuenta solo como desconectando")
        let mezcla = Formato.conteoPanel(conectadas: ["a", "b"], conectando: ["b", "c"], desconectando: ["d"])
        precondition(mezcla == (1, 2, 1), "una VPN conectada que vuelve a conectar no cuenta dos veces")

        // Cabecera de Automatización: dice lo primero que falta y solo nombra
        // asistentes detectados.
        typealias RA = ResumenAutomatizacion
        let codex = RA.Asistente(nombre: "Codex", detectado: true, preparado: true, ajeno: false)
        let claude = RA.Asistente(nombre: "Claude Code", detectado: true, preparado: true, ajeno: false)
        let ausente = RA.Asistente(nombre: "Claude Code", detectado: false, preparado: false, ajeno: false)
        let sinPreparar = RA.Asistente(nombre: "Codex", detectado: true, preparado: false, ajeno: false)
        let ajeno = RA.Asistente(nombre: "Codex", detectado: true, preparado: false, ajeno: true)
        precondition(RA.pendiente(comando: .ausente, asistentes: [sinPreparar]) == "Falta instalar el comando nuvex.",
                     "el comando va primero")
        precondition(RA.pendiente(comando: .noIncluido, asistentes: []) == "Esta copia de Nuvex no incluye el comando nuvex.",
                     "no se pide instalar un comando que esta compilación no trae")
        precondition(RA.pendiente(comando: .ajeno, asistentes: []) == "Hay otro programa llamado nuvex que Nuvex no modifica.")
        precondition(RA.pendiente(comando: .otraCopia, asistentes: [])?.hasPrefix("El comando nuvex usa otra copia de Nuvex.") == true)
        precondition(RA.pendiente(comando: .instalado, asistentes: []) == nil,
                     "abrir al iniciar sesión es una elección aparte: no impide que la integración esté instalada")
        // Disponibilidad efectiva: política, exclusiones e inicio de sesión.
        let bloqueada = RA.disponibilidad(politica: .noPermitir, conexiones: 3, excluidas: 0, inicio: .activo)
        precondition(bloqueada.nivel == .bloqueada && bloqueada.titulo == "Automatización bloqueada")
        let todasExcluidas = RA.disponibilidad(politica: .permitir, conexiones: 2, excluidas: 2, inicio: .activo)
        precondition(todasExcluidas.nivel == .bloqueada && todasExcluidas.detalle.contains("excluidas"),
                     "si todas las conexiones están excluidas, no se anuncia como disponible")
        let confirmacion = RA.disponibilidad(politica: .preguntar, conexiones: 3, excluidas: 1, inicio: .activo)
        precondition(confirmacion.nivel == .confirmacion && confirmacion.detalle.contains("se confirma en esta Mac")
                     && confirmacion.detalle.contains("Excluidas: 1 de 3"))
        let libre = RA.disponibilidad(politica: .permitir, conexiones: 3, excluidas: 0, inicio: .activo)
        precondition(libre.nivel == .sinIntervencion && libre.detalle.contains("después de reiniciar"))
        let sinInicio = RA.disponibilidad(politica: .permitir, conexiones: 3, excluidas: 0, inicio: .inactivo)
        precondition(sinInicio.nivel == .sinIntervencion && sinInicio.detalle.contains("mientras Nuvex esté abierta"),
                     "sin abrir al iniciar sesión, no se promete disponibilidad sin presencia")
        precondition(RA.pendiente(comando: .instalado, asistentes: [claude, sinPreparar]) == "Falta preparar Codex.")
        precondition(RA.pendiente(comando: .instalado, asistentes: [ajeno]) == "Codex tiene una configuración que Nuvex no modifica.",
                     "una configuración ajena no se presenta como algo que Configurar resuelve")
        precondition(RA.pendiente(comando: .instalado, asistentes: [ausente, codex]) == nil,
                     "un asistente que no está en la Mac no impide que esté lista")
        // Los asistentes llegan en el orden de `destinos`: Claude Code y Codex.
        let claudeSinPreparar = RA.Asistente(nombre: "Claude Code", detectado: true, preparado: false, ajeno: false)
        precondition(RA.pendiente(comando: .instalado, asistentes: [claudeSinPreparar, sinPreparar]) == "Falta preparar Claude Code.",
                     "con dos pendientes se nombra el primero de `destinos`")
        precondition(RA.lista(asistentes: [claude, codex]) == "Codex y Claude Code pueden usar el comando oficial.",
                     "el texto aprobado nombra primero a Codex")
        precondition(RA.lista(asistentes: [ausente, codex]) == "Codex puede usar el comando oficial.",
                     "no se nombra un asistente que no está instalado")
        precondition(RA.lista(asistentes: [ausente]) == "El comando nuvex está listo. No se detectó ningún asistente.")

        comprobarEstadoEfectivo()
        comprobarIdentidadCredencial()
        comprobarAltaPorCampo()
        comprobarReaperturaYBusqueda()
        comprobarErroresResueltosAlGuardar()
        print("Interfaz: comprobaciones superadas")
    }

    /// Tras un error de configuración, guardar la corrección devuelve Conectar
    /// sin volver a escribir la contraseña. Los fallos del Llavero se conservan.
    static func comprobarErroresResueltosAlGuardar() {
        func perfil(_ id: String = "a", servidor: String = "vpn.empresa.com", usuario: String = "ana",
                    trust: String = "system", realm: String = "", rutas: Bool = true, dns: Bool = true,
                    nombre: String = "Oficina", visible: Bool = true) -> VPNProfile {
            VPNProfile(id: id, name: nombre, server: servidor, username: usuario, trust: trust, realm: realm,
                       manageRoutes: rutas, manageDNS: dns, enabled: visible)
        }
        typealias E = EstadoUI
        let antes = perfil()
        let huella = "sha256:" + String(repeating: "a", count: 64)
        let cambios: [String: VPNProfile] = [
            "servidor": perfil(servidor: "vpn2.empresa.com"), "usuario": perfil(usuario: "luis"),
            "confianza": perfil(trust: huella), "grupo": perfil(realm: "oficina"),
            "rutas": perfil(rutas: false), "dns": perfil(dns: false),
            "nombre": perfil(nombre: "Otra"), "visibilidad": perfil(visible: false),
        ]
        func resuelve(_ fallo: Fallo, _ cambio: String) -> Bool {
            E.erroresResueltos(["a": .error(fallo)], antes: [antes], despues: [cambios[cambio]!]) == ["a"]
        }
        // Cada fallo de configuración se resuelve solo con el dato del que depende.
        let esperados: [(Fallo, Set<String>)] = [
            (Fallo.interpretar("NUVEX_TLS_VERIFY_FAILED"), ["servidor", "confianza"]),
            (Fallo.interpretar("getaddrinfo failed"), ["servidor"]),
            (Fallo.interpretar("only tunnel mode is allowed"), ["servidor", "usuario", "grupo"]),
        ]
        for (fallo, resuelven) in esperados {
            guard case .ajustes = fallo.accion else { preconditionFailure("\(fallo.titulo) se corrige en Ajustes") }
            for cambio in cambios.keys {
                precondition(resuelve(fallo, cambio) == resuelven.contains(cambio), "\(fallo.titulo) · \(cambio)")
            }
        }
        // Contraseña, Llavero, autenticación, reintentos: ningún cambio de opciones los resuelve.
        let conservados = [
            Fallo(titulo: "Contraseña guardada no válida", detalle: "", accion: .ajustes("Cambiar…")),
            Fallo(titulo: "No se pudo usar la contraseña", detalle: "", accion: .ajustes("Revisar…")),
            Fallo(titulo: "Falta la contraseña", detalle: "", accion: .ajustes("Añadir…")),
            Fallo.credencialDeOtroDestino,
            Fallo.interpretar("Could not authenticate to gateway"),
            Fallo(titulo: "Sin respuesta", detalle: "", accion: .reintentar("Reintentar"), codigo: .certificado),
        ]
        for fallo in conservados {
            for cambio in cambios.keys {
                precondition(!resuelve(fallo, cambio), "\(fallo.titulo) no se corrige con \(cambio)")
            }
        }
        // Una conexión activa, nueva o eliminada no tiene un error que resolver.
        let certificado = Fallo.interpretar("NUVEX_TLS_VERIFY_FAILED")
        precondition(E.erroresResueltos(["a": .conectada], antes: [antes], despues: [cambios["confianza"]!]).isEmpty)
        precondition(E.erroresResueltos(["a": .error(certificado)], antes: [], despues: [cambios["confianza"]!]).isEmpty)
        precondition(E.erroresResueltos(["a": .error(certificado)], antes: [antes], despues: []).isEmpty)
        // Aplicado al estado, Ajustes vuelve a ofrecer Conectar.
        var estados: [String: EstadoUI] = ["a": .error(certificado), "b": .error(certificado)]
        func accion(_ id: String) -> EstadoEfectivo.Accion {
            EstadoEfectivo.calcular(.init(estado: estados[id] ?? .desconectada, configurada: true,
                                          ayudanteListo: true, contrasena: .saved)).accion
        }
        precondition(accion("a") != .conectar && accion("b") != .conectar)
        for id in E.erroresResueltos(estados, antes: [antes, perfil("b")],
                                      despues: [cambios["confianza"]!, perfil("b", rutas: false)]) {
            estados.removeValue(forKey: id)
        }
        precondition(accion("a") == .conectar, "corregir el certificado devuelve Conectar")
        precondition(accion("b") != .conectar, "cambiar las rutas no corrige un certificado")
    }

    /// Consulta fallida, prioridad del estado efectivo, acción única y
    /// compatibilidad del control remoto con clientes del protocolo 2.
    static func comprobarEstadoEfectivo() {
        typealias C = ConsultaEstadoMotor
        let valida = #"[{"id":"a","name":"A","connected":true,"pid":7,"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true}]"#
        guard case .success(let lista) = C.interpretar(codigo: 0, salida: valida, error: "") else {
            preconditionFailure("una lista válida debe interpretarse")
        }
        precondition(lista.first?.connected == true)
        guard case .success(let vacia) = C.interpretar(codigo: 0, salida: "[]", error: "") else {
            preconditionFailure("una lista vacía es un resultado válido")
        }
        precondition(vacia.isEmpty)
        func fallo(_ r: Result<[VPNStatus], C.Fallo>) -> C.Fallo? {
            if case .failure(let f) = r { return f } else { return nil }
        }
        precondition(fallo(C.interpretar(codigo: 4, salida: "", error: "NUVEX_STATUS_UNAVAILABLE\nnuvex: x")) ==
                     .ayudanteNoResponde, "el marcador del ayudante tiene su propio motivo")
        // Aunque una versión defectuosa devolviera una lista, el marcador manda.
        precondition(fallo(C.interpretar(codigo: 0, salida: valida, error: "NUVEX_STATUS_UNAVAILABLE")) == .ayudanteNoResponde)
        if case .failure(.respuestaNoValida(let detalle)) = C.interpretar(codigo: 1, salida: "", error: "nuvex: no se pudo leer la configuración\n") {
            precondition(detalle == "no se pudo leer la configuración")
        } else { preconditionFailure("un código distinto de cero no es una lista válida") }
        if case .success = C.interpretar(codigo: 0, salida: "no json", error: "") {
            preconditionFailure("una salida ilegible no cuenta como «sin túneles»")
        }

        typealias E = EstadoEfectivo
        let inicio = Date(timeIntervalSince1970: 1_000)
        func entrada(_ estado: EstadoUI = .desconectada) -> E.Entrada {
            E.Entrada(estado: estado, configurada: true, ayudanteListo: true, contrasena: .saved)
        }
        var e = entrada(.conectada)
        e.consulta = .consultaFallida
        precondition(E.calcular(e) == .sinComprobar(.consultaFallida),
                     "una VPN que figuraba conectada no se declara conectada sin consulta válida")
        precondition(E.calcular(e).accion == .comprobar)
        e.consulta = .ayudanteNoResponde
        precondition(E.calcular(e).accion == .prepararAyudante, "un ayudante que no responde lleva a prepararlo")
        var enCurso = entrada(.conectando)
        enCurso.consulta = .consultaFallida
        enCurso.conectandoDesde = inicio
        precondition(E.calcular(enCurso) == .conectando(desde: inicio) && E.calcular(enCurso).accion == .cancelar,
                     "un intento en curso sigue siendo cancelable aunque falle la consulta")
        enCurso.esperandoCodigo = true
        precondition(E.calcular(enCurso).accion == .introducirCodigo, "el código pendiente tiene prioridad")
        enCurso.desconectando = true
        precondition(E.calcular(enCurso) == .desconectando && E.calcular(enCurso).accion == .ninguna)
        var recuperando = entrada()
        recuperando.recuperando = true
        recuperando.caida = inicio
        precondition(E.calcular(recuperando) == .recuperando && E.calcular(recuperando).accion == .cancelar)
        var caida = entrada()
        caida.caida = inicio
        precondition(E.calcular(caida) == .caida(inicio) && E.calcular(caida).accion == .reconectar)
        caida.caidaAlSuspender = true
        precondition(E.calcular(caida) == .caida(inicio, alSuspender: true))
        // «ayer» y «al suspender la Mac» en la fila.
        let calendario = Calendar.current
        let hoy = calendario.date(bySettingHour: 8, minute: 0, second: 0, of: Date())!
        let anoche = calendario.date(byAdding: .hour, value: -12, to: hoy)!
        let hora = anoche.formatted(date: .omitted, time: .shortened)
        precondition(E.caida(anoche).descripcion(ahora: hoy) == "Se desconectó ayer a las \(hora)")
        precondition(E.caida(anoche, alSuspender: true).descripcion(ahora: hoy)
                     == "Se desconectó ayer a las \(hora) al suspender la Mac")
        precondition(!E.caida(hoy).descripcion(ahora: hoy.addingTimeInterval(60)).contains("ayer"))
        var atascada = entrada(.conectada)
        atascada.desconectando = true
        atascada.desconexionAtascada = true
        precondition(E.calcular(atascada) == .desconexionSinConfirmar && E.calcular(atascada).requiereAtencion
                     && E.calcular(atascada).estadoRemoto.estado == "error",
                     "desconexión sin confirmar: Reintentar, atención y error para Terminal")
        let fallo = Fallo.interpretar("Could not authenticate to gateway")
        var conError = entrada(.error(fallo))
        conError.caida = inicio
        precondition(E.calcular(conError) == .error(fallo) && E.calcular(conError).accion == .ajustes("Contraseña…"))
        var sinClave = entrada()
        sinClave.contrasena = .missing
        precondition(E.calcular(sinClave) == .faltaContrasena && E.calcular(sinClave).accion == .ajustes("Añadir…"))
        var otroDestino = entrada()
        otroDestino.credencialVigente = false
        precondition(E.calcular(otroDestino) == .credencialDeOtroDestino,
                     "una contraseña de otro servidor no se ofrece para conectar")
        var sinAyudante = entrada()
        sinAyudante.ayudanteListo = false
        precondition(E.calcular(sinAyudante) == .desconectada(requiereAyudante: true)
                     && E.calcular(sinAyudante).accion == .conectar)
        var conectada = entrada(.conectada)
        conectada.inicioTunel = inicio
        precondition(E.calcular(conectada).descripcion(ahora: inicio.addingTimeInterval(72 * 60)) == "Conectada · 1 h 12 min")
        precondition(E.conectando(desde: inicio).descripcion(ahora: inicio.addingTimeInterval(75)) == "Conectando… 1:15")

        // Protocolo 2: solo valores que los clientes anteriores ya conocen.
        let conocidos: Set<String> = ["conectada", "desconectada", "conectando", "esperando_codigo", "error", "caida"]
        let todos: [E] = [.desconectando, .esperandoCodigo(desde: nil), .conectando(desde: nil), .recuperando,
                          .sinComprobar(.consultaFallida), .sinComprobar(.ayudanteNoResponde), .conectada(desde: nil),
                          .caida(inicio), .error(fallo), .faltaConfigurar, .faltaContrasena, .credencialDeOtroDestino,
                          .desconectada(requiereAyudante: false)]
        for estado in todos { precondition(conocidos.contains(estado.estadoRemoto.estado)) }
        precondition(E.sinComprobar(.consultaFallida).estadoRemoto == ("error", "Estado sin comprobar"))
        precondition(E.conectada(desde: nil).estadoRemoto.estado == "conectada")

        // El CLI no responde «ya estaba…» con un estado sin confirmar.
        typealias D = DecisionRemota
        precondition(D.conectar(confirmado: false, conectada: true) == .estadoNoConfirmado)
        precondition(D.conectar(confirmado: true, conectada: true) == .yaConectada)
        precondition(D.conectar(confirmado: true, conectada: false) == .iniciar)
        precondition(D.desconectar(confirmado: false, conectada: false, enCurso: false) == .detener,
                     "un túnel que figuraba detenido se detiene igualmente y se confirma después")
        precondition(D.desconectar(confirmado: true, conectada: false, enCurso: false) == .yaDesconectada)
        precondition(D.desconectar(confirmado: true, conectada: false, enCurso: true) == .detener)

        // Anuncios: solo cambios de categoría, no cada sondeo ni cada segundo.
        precondition(E.anuncio(de: .conectando(desde: inicio), a: .esperandoCodigo(desde: inicio), nombre: "A") != nil)
        precondition(E.anuncio(de: .conectando(desde: inicio), a: .conectando(desde: inicio.addingTimeInterval(1)), nombre: "A") == nil)
        precondition(E.anuncio(de: .sinComprobar(.consultaFallida), a: .sinComprobar(.consultaFallida), nombre: "A") == nil,
                     "una consulta fallida repetida no se anuncia de nuevo")
        precondition(E.anuncio(de: .conectando(desde: inicio), a: .conectada(desde: nil), nombre: "A") == "A conectada")
        precondition(E.anuncio(de: .desconectada(requiereAyudante: false), a: .conectada(desde: nil), nombre: "A") == nil,
                     "una VPN conectada fuera del intento no se anuncia como logro")
    }

    /// Avisos por campo del alta y contraseña ligada a su destino.
    static func comprobarAltaPorCampo() {
        var perfil = VPNProfile.nuevo()
        perfil.server = "vpn empresa"
        // En el alta el nombre es opcional: el aviso va al servidor, no al nombre.
        let errores = Validacion.errores(perfil.conNombreSugerido, nombreOpcional: true)
        precondition(errores[.servidor]?.contains("vpn.empresa.com") == true, "servidor mal escrito")
        precondition(errores[.usuario] != nil && errores[.nombre] == nil && errores[.opciones] == nil)
        precondition(Validacion.errores(perfil)[.nombre] != nil, "en la edición el nombre es obligatorio")
        perfil.server = "vpn.example"; perfil.username = "persona"
        precondition(Validacion.errores(perfil.conNombreSugerido, nombreOpcional: true).isEmpty)
        perfil.name = "Oficina"; perfil.trust = "sha256:corta"
        precondition(Validacion.errores(perfil)[.opciones]?.contains("SHA-256") == true)

        // La contraseña guardada solo se ofrece para el mismo servidor y usuario.
        var anterior = VPNProfile.nuevo()
        anterior.name = "Oficina"; anterior.server = "vpn.example"; anterior.username = "persona"
        var nuevo = anterior
        nuevo.server = "https://VPN.example:443/"
        precondition(VinculoCredencial.motivoContrasenaNueva(anterior: anterior, nuevo: nuevo, vinculo: nil,
                                                              contrasenaGuardada: true) == nil, "representación equivalente")
        nuevo.server = "otra.example"
        precondition(VinculoCredencial.motivoContrasenaNueva(anterior: anterior, nuevo: nuevo, vinculo: nil,
                                                              contrasenaGuardada: true)?.contains("servidor") == true)
        nuevo = anterior; nuevo.username = "otra"
        precondition(VinculoCredencial.motivoContrasenaNueva(anterior: anterior, nuevo: nuevo, vinculo: nil,
                                                              contrasenaGuardada: true)?.contains("usuario") == true)
        precondition(VinculoCredencial.motivoContrasenaNueva(anterior: anterior, nuevo: nuevo, vinculo: nil,
                                                              contrasenaGuardada: false) == nil, "sin contraseña previa")
        // Perfil sin cambios, pero la contraseña se guardó para otro servidor.
        var otro = anterior; otro.server = "antigua.example"
        precondition(VinculoCredencial.motivoContrasenaNueva(anterior: anterior, nuevo: anterior,
            vinculo: IdentidadCredencial(otro), contrasenaGuardada: true)?.contains("servidor") == true)
    }

    /// Criterio de reapertura y búsqueda con atajos estables.
    static func comprobarReaperturaYBusqueda() {
        func perfil(_ nombre: String, activo: Bool = true) -> VPNProfile {
            var p = VPNProfile.nuevo(); p.name = nombre; p.server = nombre.lowercased() + ".example"
            p.username = "persona"; p.enabled = activo; return p
        }
        let a = perfil("Oficina"), b = perfil("Escuela"), c = perfil("Cliente"), oculta = perfil("Oculta", activo: false)
        let todos = [oculta, a, b, c]
        let ahora = Date()
        precondition(ReaperturaNuvex.conexion(perfiles: todos, efectivos: [
            a.id: .conectada(desde: ahora), b.id: .conectando(desde: ahora), c.id: .caida(ahora),
            oculta.id: .error(Fallo.interpretar("Operation timed out"))]) == c.id, "caída antes que en curso y conectada")
        precondition(ReaperturaNuvex.conexion(perfiles: todos, efectivos: [
            a.id: .conectada(desde: ahora), b.id: .conectando(desde: ahora)]) == b.id)
        precondition(ReaperturaNuvex.conexion(perfiles: todos, efectivos: [
            a.id: .desconectada(requiereAyudante: false), b.id: .conectada(desde: nil)]) == b.id)
        precondition(ReaperturaNuvex.conexion(perfiles: todos, efectivos: [
            b.id: .credencialDeOtroDestino]) == b.id)
        precondition(ReaperturaNuvex.conexion(perfiles: todos, efectivos: [:]) == a.id)
        precondition(ReaperturaNuvex.conexion(perfiles: [oculta], efectivos: [:]) == nil, "sin visibles → General")

        func vpn(_ p: VPNProfile) -> VPNStatus {
            VPNStatus(id: p.id, name: p.name, connected: false, pid: 0, ip: "", iface: "", networks: [],
                      enabled: true, configured: true, helperReady: true)
        }
        let lista = [a, b, c].map(vpn)
        let servidores = Dictionary(uniqueKeysWithValues: [a, b, c].map { ($0.id, $0.server) })
        precondition(BusquedaConexiones.filtrar(lista, texto: "").map(\.atajo) == [1, 2, 3])
        let filtrada = BusquedaConexiones.filtrar(lista, servidores: servidores, texto: " ESCUÉLA ")
        precondition(filtrada.map(\.vpn.id) == [b.id] && filtrada.first?.atajo == 2, "el atajo no cambia al filtrar")
        precondition(BusquedaConexiones.filtrar(lista, servidores: servidores, texto: "cliente.example").map(\.atajo) == [3])
        precondition(BusquedaConexiones.filtrar(lista, servidores: servidores, texto: "nada").isEmpty)
    }

    /// Representaciones equivalentes del servidor y cambios de destino.
    static func comprobarIdentidadCredencial() {
        typealias I = IdentidadCredencial
        for variante in ["vpn.Empresa.com", "https://vpn.empresa.com/", "vpn.empresa.com:443", " VPN.EMPRESA.COM:0443 ",
                         "https://vpn.empresa.com:443//", "vpn.empresa.com."] {
            precondition(I.servidorCanonico(variante) == "vpn.empresa.com:443", variante)
        }
        precondition(I.servidorCanonico("vpn.empresa.com:10443") == "vpn.empresa.com:10443")
        precondition(I.servidorCanonico("[2001:DB8::1]") == "[2001:db8::1]:443")
        precondition(I.servidorCanonico("[2001:db8::1]:8443") == "[2001:db8::1]:8443")
        precondition(I(servidor: "vpn.empresa.com", usuario: " ana ") == I(servidor: "https://VPN.empresa.com:443/", usuario: "ana"))
        precondition(I(servidor: "vpn.empresa.com", usuario: "ana") != I(servidor: "vpn.empresa.com:10443", usuario: "ana"))
        precondition(I(servidor: "vpn.empresa.com", usuario: "ana") != I(servidor: "otra.empresa.com", usuario: "ana"))

        func perfil(_ servidor: String, _ usuario: String = "ana", nombre: String = "Oficina") -> VPNProfile {
            VPNProfile(id: "oficina", name: nombre, server: servidor, username: usuario, trust: "system", realm: "",
                       manageRoutes: true, manageDNS: true, enabled: true)
        }
        typealias V = VinculoCredencial
        let antes = perfil("vpn.empresa.com")
        precondition(V.decidir(anterior: antes, nuevo: perfil("https://vpn.empresa.com:443/", nombre: "Otra"),
                               vinculo: nil, contrasenaGuardada: true) == .conservar,
                     "cambiar el nombre o la forma de escribir el servidor conserva la contraseña")
        precondition(V.decidir(anterior: antes, nuevo: perfil("vpn.otra.com"), vinculo: nil, contrasenaGuardada: true)
                     == .requiereContrasenaNueva)
        precondition(V.decidir(anterior: antes, nuevo: perfil("vpn.empresa.com:10443"), vinculo: nil, contrasenaGuardada: true)
                     == .requiereContrasenaNueva, "otro puerto es otro destino")
        precondition(V.decidir(anterior: antes, nuevo: perfil("vpn.otra.com"), vinculo: nil, contrasenaGuardada: false)
                     == .sinContrasenaPrevia)
        // El vínculo guardado manda sobre el perfil anterior: si un guardado
        // parcial dejó el perfil nuevo con la contraseña vieja, no se reutiliza.
        let vinculoViejo = I(antes)
        precondition(!V.vigente(perfil: perfil("vpn.otra.com"), vinculo: vinculoViejo))
        precondition(V.vigente(perfil: perfil("VPN.empresa.com:443"), vinculo: vinculoViejo))
        precondition(V.vigente(perfil: perfil("vpn.otra.com"), vinculo: nil), "sin vínculo (versión anterior) se conserva el uso")
        precondition(V.decidir(anterior: perfil("vpn.otra.com"), nuevo: perfil("vpn.otra.com", nombre: "X"),
                               vinculo: vinculoViejo, contrasenaGuardada: true) == .requiereContrasenaNueva)
    }
}
