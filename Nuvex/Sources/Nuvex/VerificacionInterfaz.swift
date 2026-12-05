#if DEBUG
import AppKit
import SwiftUI
import NuvexControl

/// Pruebas de componentes con eventos dirigidos exclusivamente a esta ventana.
/// No equivalen a un recorrido humano ni activan permisos de Accesibilidad.
@MainActor
enum VerificacionInterfaz {
    static func ejecutar() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let estilosEnGeneral: [VPNNotifications.Estilo] = [.noDisponible, .sinAutorizar, .desactivados,
                                                           .alertas, .banners, .sinPresentacion].filter(\.requiereAccion)
        precondition(estilosEnGeneral == [.sinAutorizar, .desactivados, .sinPresentacion],
                     "General solo muestra el estilo de los avisos cuando el aviso no se vería")
        let modelo = VPNModel(muestra: ())
        precondition(modelo.conexionParaReabrir == "norte", "la reapertura debe priorizar el error visible")
        modelo.estados["pendiente"] = .conectando
        precondition(modelo.estado(id: "pendiente") == .conectando,
                     "un intento recién guardado se muestra antes del siguiente sondeo")
        comprobarCancelacionDeRecuperacion(modelo)
        comprobarDesconexionConfirmada()
        comprobarIconoDelModelo()
        comprobarObservacionDelModelo()
        comprobarCancelacionSinConfirmar()
        comprobarEstadoDudoso()
        comprobarAvisoConAccion()
        comprobarComandoNuvex()
        comprobarUsoCorreoEnModelo()
        comprobarAprendizajeCodigo()
        comprobarPermisoEnDiagnostico()
        comprobarMonitorRed()
        comprobarCaidasYReintentos()
        comprobarReconciliacionLlavero()
        comprobarConsultaFallidaConDatosPrevios()
        comprobarCredencialDeOtroDestino()
        comprobarConsultasTrasCambioDeRed()
        comprobarEsperaDeControlRemoto()
        comprobarConectarRemoto()
        comprobarRetornoGmail()
        let borrador = BorradorBienvenida()
        var cierres = 0
        let vista = BienvenidaView(modelo: modelo, borrador: borrador, cerrar: { cierres += 1 })
        let host = NSHostingView(rootView: vista)
        let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
                               styleMask: [.titled, .closable], backing: .buffered, defer: false)
        ventana.isReleasedWhenClosed = false
        ventana.contentView = host
        ventana.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // En los ejecutores de GitHub Actions nadie usa la sesión gráfica y
        // macOS puede negarse a activar la app: sin ventana activa no hay foco
        // ni teclado que comprobar. Solo ahí se omiten, y se dice; en cualquier
        // otro entorno siguen siendo obligatorias.
        let sinFoco = !NSApp.isActive && ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
        if sinFoco {
            print("Aviso: macOS no activó la app en GitHub Actions; el foco y el teclado se comprueban solo en local")
        } else {
            comprobarTecladoBienvenida(ventana, host: host, borrador: borrador, cierres: { cierres })
        }
        ventana.orderOut(nil)
        comprobarAltaEnCurso()
        comprobarDesplegable()
        comprobarOpcionesPlegadas()
        comprobarCabeceraAjustes(teclado: !sinFoco)
        comprobarTarjetaCertificado()
        var origenComprobado = false
        Task {
            await comprobarOrigenCodigo()
            origenComprobado = true
        }
        let limite = Date().addingTimeInterval(5)
        while !origenComprobado && Date() < limite {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(origenComprobado, "la comprobación del origen del código debe terminar")
        var resolverComprobado = false
        Task {
            await comprobarResolverAqui()
            await comprobarPermitirAqui()
            resolverComprobado = true
        }
        let limiteResolver = Date().addingTimeInterval(10)
        while !resolverComprobado && Date() < limiteResolver {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(resolverComprobado, "la comprobación de «Resolver aquí» debe terminar")
        var lectorComprobado = false
        Task {
            await comprobarLectorGmail()
            lectorComprobado = true
        }
        let limiteLector = Date().addingTimeInterval(15)
        while !lectorComprobado && Date() < limiteLector {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(lectorComprobado, "la comprobación del lector de Gmail debe terminar")
        if sinFoco {
            print("Componentes de interfaz: modelo, alta y origen del código comprobados; foco y teclado omitidos en GitHub Actions")
            return
        }
        comprobarTecladoCodigo()
        print("Componentes de interfaz: foco editable, navegación, Retorno y Escape comprobados con eventos locales; sin VPN ni Llavero reales")
    }

    private static func comprobarTecladoBienvenida(_ ventana: NSWindow, host: NSView, borrador: BorradorBienvenida,
                                                   cierres: () -> Int) {
        precondition(ventana.firstResponder is NSTextView, "el servidor debe recibir foco de edición (activa: \(NSApp.isActive), clave: \(ventana.isKeyWindow), respondedor: \(String(describing: ventana.firstResponder.map { type(of: $0) })))")
        let inicial = (ventana.firstResponder as? NSView).map { $0.convert($0.bounds, to: host) }
        let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: ventana.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
            isARepeat: false, keyCode: 48)!
        ventana.sendEvent(tab)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(ventana.firstResponder is NSTextView, "Tab debe alcanzar otro campo editable")
        let siguiente = (ventana.firstResponder as? NSView).map { $0.convert($0.bounds, to: host) }
        precondition(inicial != nil && siguiente != nil && inicial != siguiente,
                     "la navegación debe cambiar de campo, aunque se comparta el editor")
        let retorno = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: ventana.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        _ = ventana.performKeyEquivalent(with: retorno)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(borrador.intento && borrador.paso == .formulario,
                     "Retorno debe validar sin guardar datos incompletos ni conectar")
        precondition(borrador.password.isEmpty && borrador.perfil.server.isEmpty)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: ventana.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        _ = ventana.performKeyEquivalent(with: escape)
        precondition(cierres() == 1, "Escape debe ofrecer salir del formulario")
    }

    private static func comprobarTecladoCodigo() {
        let id = "verificacion-teclado"
        let nombre = "Conexión de muestra"
        let lectorOriginal = SolicitudCodigo.lector
        defer { SolicitudCodigo.lector = lectorOriginal }
        for cancelar in [false, true] {
            var mostrarAviso: (@MainActor (ProblemaGmail?) -> Void)?
            if cancelar {
                SolicitudCodigo.lector = { _, _, alCambiar in
                    mostrarAviso = alCambiar
                    return .disponible(cuenta: "muestra@example.invalid", tarea: Task {
                        try? await Task.sleep(for: .seconds(10))
                        return .sinCorreo
                    })
                }
            }
            var completado = false
            var entrega: EntregaCodigo?
            Task {
                entrega = await SolicitudCodigo.obtener(perfilID: id, nombre: nombre, inicio: Date(), limite: .seconds(5))
                completado = true
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let ventana = NSApp.windows.first(where: { $0.isVisible && $0.title == "Código para «\(nombre)»" }) as? NSPanel,
                  let editor = ventana.firstResponder as? NSTextView else {
                preconditionFailure("El campo del panel de código debe recibir el foco")
            }
            if let mostrarAviso, let pantalla = ventana.screen {
                let marco = ventana.frame
                mostrarAviso(.sinRed)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                precondition(ventana.frame.height > marco.height && pantalla.visibleFrame.contains(ventana.frame),
                             "el aviso debe ampliar el panel dentro de la pantalla")
                precondition(ventana.firstResponder === editor, "redimensionar debe conservar el foco")
                mostrarAviso(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                precondition(ventana.frame == marco, "al quitar el aviso, el panel debe recuperar su tamaño")
                print("Panel de código: ajuste dinámico y foco comprobados en la sesión gráfica")
            }
            func pulsar(_ caracter: String, codigo: UInt16) {
                let evento = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: ventana.windowNumber, context: nil,
                    characters: caracter, charactersIgnoringModifiers: caracter, isARepeat: false, keyCode: codigo)!
                _ = ventana.performKeyEquivalent(with: evento)
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            pulsar("\r", codigo: 36)
            precondition(!completado && SolicitudCodigo.abiertas[id] != nil, "Retorno vacío debe conservar la solicitud")
            let muestra = "AB12-CD"
            editor.insertText(muestra, replacementRange: editor.selectedRange())
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            precondition(SolicitudCodigo.abiertas[id]?.codigo == muestra)
            if cancelar {
                pulsar("\u{1b}", codigo: 53)
            } else {
                pulsar("\r", codigo: 36)
            }
            precondition(completado && entrega?.codigo == (cancelar ? nil : muestra))
            precondition(SolicitudCodigo.abiertas[id] == nil && !ventana.isVisible)
        }
    }

    /// «Permitir aquí mismo»: el permiso de macOS para la sesión de Google se
    /// da desde la ventana y la búsqueda sigue sola; si macOS no lo da, se
    /// explica y se puede reintentar. Una ventana que esperaba la cuenta sigue
    /// sola cuando la sesión vuelve, se resuelva donde se resuelva.
    private static func comprobarPermitirAqui() async {
        let lector = SolicitudCodigo.lector, puede = SolicitudCodigo.puedePermitirGmail
        let permitir = SolicitudCodigo.permitirGmail
        defer {
            SolicitudCodigo.lector = lector
            SolicitudCodigo.puedePermitirGmail = puede
            SolicitudCodigo.permitirGmail = permitir
        }
        let recibido = CodigoRecibido(codigo: "135790", remitente: "noreply@example.invalid", llegada: Date())
        var legible = false, conceder = false, lecturas = 0, peticiones = 0
        var problema = ProblemaGmail.llaveroNoDisponible
        SolicitudCodigo.lector = { _, _, _ in
            lecturas += 1
            guard legible else { return .problema(problema) }
            return .disponible(cuenta: "persona@example.invalid", tarea: Task { .codigo(recibido) })
        }
        SolicitudCodigo.puedePermitirGmail = { !legible }
        SolicitudCodigo.permitirGmail = {
            peticiones += 1
            await Task.yield()
            if conceder { legible = true }
            return conceder
        }
        let permitida = await SolicitudCodigo.leerDeMuestra(perfilID: "permitir-aqui") { solicitud in
            precondition(solicitud.estadoCorreo == .problema(.llaveroNoDisponible) && solicitud.permisoResuelve)
            solicitud.permitirLectura()
            solicitud.permitirLectura()
            precondition(solicitud.permitiendo, "un segundo clic no abre otro diálogo")
            Task { @MainActor in
                while solicitud.permitiendo { await Task.yield() }
                precondition(peticiones == 1 && lecturas == 1
                             && solicitud.estadoCorreo == .problema(.llaveroNoDisponible)
                             && solicitud.avisoInicio?.contains("macOS no dio el permiso") == true,
                             "si macOS no da el permiso, se explica y no se busca")
                conceder = true
                solicitud.permitirLectura()
            }
        }
        precondition(permitida?.codigo == "135790" && peticiones == 2 && lecturas == 2,
                     "tras permitir, la búsqueda sigue sola y el código se envía")

        // La cuenta vuelve por otro camino (Permitir… del panel, Ajustes):
        // la ventana sigue buscando sin pulsar nada. Lo que no depende de la
        // cuenta no se toca.
        legible = false
        lecturas = 0
        let reanudada = await SolicitudCodigo.leerDeMuestra(perfilID: "cuenta-disponible") { solicitud in
            precondition(solicitud.estadoCorreo == .problema(.llaveroNoDisponible))
            legible = true
            SolicitudCodigo.cuentaDisponible()
            if case .buscando = solicitud.estadoCorreo {} else { preconditionFailure("debe seguir buscando sola") }
        }
        precondition(reanudada?.codigo == "135790" && lecturas == 2)
        legible = false
        lecturas = 0
        problema = .apiDesactivada
        _ = await SolicitudCodigo.leerDeMuestra(perfilID: "cuenta-ajena") { solicitud in
            SolicitudCodigo.cuentaDisponible()
            precondition(lecturas == 1 && solicitud.estadoCorreo == .problema(.apiDesactivada),
                         "un problema ajeno a la cuenta no se reintenta solo")
            precondition(!SolicitudCodigo.dependeDeLaCuenta(.apiDesactivada)
                         && SolicitudCodigo.dependeDeLaCuenta(.sesionCaducada))
            solicitud.cancelarMuestra()
        }
    }

    /// «Resolver aquí»: Google se arregla desde la ventana del código y la
    /// búsqueda sigue sola en la misma solicitud. Un desenlace ajeno,
    /// cancelado, fallido o tardío no busca ni conecta nada.
    private static func comprobarResolverAqui() async {
        let lector = SolicitudCodigo.lector, iniciar = SolicitudCodigo.iniciarGoogle
        let puede = SolicitudCodigo.puedeIniciarGoogle, guardada = SolicitudCodigo.cuentaGuardada
        let ofrecer = SolicitudCodigo.ofrecerGmail, activar = SolicitudCodigo.alActivarLectura
        let permitida = SolicitudCodigo.lecturaPermitida, rechazar = SolicitudCodigo.alRechazarLectura
        defer {
            SolicitudCodigo.alRechazarLectura = rechazar
            SolicitudCodigo.lecturaPermitida = permitida
            SolicitudCodigo.lector = lector
            SolicitudCodigo.iniciarGoogle = iniciar
            SolicitudCodigo.puedeIniciarGoogle = puede
            SolicitudCodigo.cuentaGuardada = guardada
            SolicitudCodigo.ofrecerGmail = ofrecer
            SolicitudCodigo.alActivarLectura = activar
        }
        let recibido = CodigoRecibido(codigo: "246810", remitente: "noreply@example.invalid", llegada: Date())
        var sesionValida = false, sinLectura = false, lecturas = 0
        var pistas: [String?] = [], intentos: [UUID] = [], abrirFalla = false
        SolicitudCodigo.lector = { _, _, _ in
            lecturas += 1
            if sinLectura { return .noConfigurado }
            if !sesionValida { return .problema(.sesionCaducada) }
            return .disponible(cuenta: "persona@example.invalid", tarea: Task { .codigo(recibido) })
        }
        SolicitudCodigo.puedeIniciarGoogle = { true }
        SolicitudCodigo.cuentaGuardada = { "persona@example.invalid" }
        SolicitudCodigo.iniciarGoogle = { pista in
            guard !abrirFalla else { return nil }
            pistas.append(pista)
            intentos.append(UUID())
            return intentos.last
        }
        func buscando(_ solicitud: SolicitudCodigo) -> Bool {
            if case .buscando = solicitud.estadoCorreo { return true }
            return false
        }

        // Sesión caducada: un clic, la misma cuenta propuesta y la búsqueda
        // sigue sola al volver, sin otro Conectar.
        let recuperada = await SolicitudCodigo.leerDeMuestra(perfilID: "resolver-aqui") { solicitud in
            precondition(solicitud.estadoCorreo == .problema(.sesionCaducada) && solicitud.resuelveAqui(.sesionCaducada))
            precondition(!solicitud.resuelveAqui(.apiDesactivada), "lo que no se arregla iniciando sesión sigue en Ajustes")
            solicitud.iniciarSesionGoogle()
            solicitud.iniciarSesionGoogle()
            precondition(intentos.count == 1 && solicitud.inicioGoogle == intentos[0]
                         && pistas == ["persona@example.invalid"], "un segundo clic no abre otro inicio")
            SolicitudCodigo.recibirDesenlace(.init(intento: UUID(), resultado: .autorizado))
            precondition(solicitud.inicioGoogle != nil && solicitud.estadoCorreo == .problema(.sesionCaducada),
                         "el inicio de otra ventana o de Ajustes no cambia esta")
            SolicitudCodigo.recibirDesenlace(.init(intento: intentos[0], resultado: .cancelado))
            precondition(solicitud.inicioGoogle == nil && solicitud.avisoInicio != nil
                         && solicitud.estadoCorreo == .problema(.sesionCaducada) && lecturas == 1,
                         "cancelar en Google no vuelve a buscar")
            solicitud.iniciarSesionGoogle()
            SolicitudCodigo.recibirDesenlace(.init(intento: intentos[1], resultado: .fallido))
            precondition(solicitud.inicioGoogle == nil && solicitud.avisoInicio != nil && lecturas == 1)
            abrirFalla = true
            solicitud.iniciarSesionGoogle()
            precondition(solicitud.inicioGoogle == nil && solicitud.avisoInicio?.contains("No se pudo abrir") == true)
            abrirFalla = false
            // Un inicio desde Ajustes sustituye al de la ventana sin desenlace:
            // deja de esperarlo. El fin de un inicio (nil) no basta para eso.
            solicitud.iniciarSesionGoogle()
            SolicitudCodigo.inicioEnCurso(nil)
            precondition(solicitud.inicioGoogle != nil)
            SolicitudCodigo.inicioEnCurso(solicitud.inicioGoogle)
            precondition(solicitud.inicioGoogle != nil)
            SolicitudCodigo.inicioEnCurso(UUID())
            precondition(solicitud.inicioGoogle == nil && solicitud.avisoInicio?.contains("otro inicio") == true)
            solicitud.iniciarSesionGoogle()
            sesionValida = true
            SolicitudCodigo.recibirDesenlace(.init(intento: intentos.last!, resultado: .autorizado))
            precondition(buscando(solicitud) && solicitud.reanudada == "Sesión recuperada." && solicitud.avisoInicio == nil)
        }
        precondition(recuperada?.codigo == "246810", "la misma solicitud recibe el código")

        // Si la solicitud terminó mientras tanto, volver de Google no busca
        // ni reconecta: la VPN solo se conecta con un nuevo Conectar.
        sesionValida = false
        var tardio: UUID?
        let terminada = await SolicitudCodigo.leerDeMuestra(perfilID: "resolver-tardio") { solicitud in
            solicitud.iniciarSesionGoogle()
            tardio = solicitud.inicioGoogle
            solicitud.cancelarMuestra()
        }
        precondition(terminada == nil)
        let antes = lecturas
        sesionValida = true
        SolicitudCodigo.recibirDesenlace(.init(intento: tardio!, resultado: .autorizado))
        precondition(lecturas == antes, "una solicitud terminada no vuelve a buscar")

        // Sin cuenta: «Leerlo de Gmail…» inicia sesión y activa la lectura de
        // esta conexión; si no se puede guardar, no busca y lo explica.
        sinLectura = true
        SolicitudCodigo.ofrecerGmail = { _ in sinLectura }
        var guardar = false
        SolicitudCodigo.alActivarLectura = { _ in
            guard guardar else { return false }
            sinLectura = false
            return true
        }
        let sinGuardar = await SolicitudCodigo.leerDeMuestra(perfilID: "ofrece-sin-guardar") { solicitud in
            precondition(solicitud.estadoCorreo == .noConfigurado && solicitud.ofreceGmail)
            solicitud.iniciarSesionGoogle()
            SolicitudCodigo.recibirDesenlace(.init(intento: solicitud.inicioGoogle!, resultado: .autorizado))
            precondition(!buscando(solicitud) && solicitud.avisoInicio != nil, "sin guardar la lectura no se busca")
            solicitud.cancelarMuestra()
        }
        precondition(sinGuardar == nil)
        guardar = true
        let ofrecida = await SolicitudCodigo.leerDeMuestra(perfilID: "ofrece-gmail") { solicitud in
            solicitud.iniciarSesionGoogle()
            SolicitudCodigo.recibirDesenlace(.init(intento: solicitud.inicioGoogle!, resultado: .autorizado))
            precondition(!sinLectura && buscando(solicitud) && solicitud.reanudada == "Gmail conectado." && !solicitud.ofreceGmail)
        }
        precondition(ofrecida?.codigo == "246810")
        // «Prefiero escribirlo yo» mientras Google seguía abierto manda.
        sinLectura = true
        var rechazo = false
        SolicitudCodigo.lecturaPermitida = { _ in !rechazo }
        let rechazoDurante = await SolicitudCodigo.leerDeMuestra(perfilID: "ofrece-rechazo-durante") { solicitud in
            solicitud.iniciarSesionGoogle()
            rechazo = true
            SolicitudCodigo.recibirDesenlace(.init(intento: solicitud.inicioGoogle!, resultado: .autorizado))
            precondition(sinLectura && !buscando(solicitud) && !solicitud.ofreceGmail && solicitud.avisoInicio != nil,
                         "una decisión posterior no se pisa al volver de Google")
            solicitud.cancelarMuestra()
        }
        precondition(rechazoDurante == nil)

        // La ventana se cerró (tiempo agotado, Cancelar) mientras se iniciaba
        // sesión: autorizar activa igualmente la lectura que la persona
        // eligió, sin buscar ni reconectar. Cancelar, otro inicio posterior o
        // un rechazo entretanto no la activan.
        rechazo = false
        var activadas: [String] = []
        SolicitudCodigo.alActivarLectura = { id in activadas.append(id); return true }
        func cerradaDuranteGoogle(_ id: String) async -> UUID {
            var intento: UUID?
            let cerrada = await SolicitudCodigo.leerDeMuestra(perfilID: id) { solicitud in
                solicitud.iniciarSesionGoogle()
                intento = solicitud.inicioGoogle
                solicitud.cancelarMuestra()
            }
            precondition(cerrada == nil && intento != nil)
            return intento!
        }
        let autorizada = await cerradaDuranteGoogle("cerrada-autoriza")
        let lecturasAntes = lecturas
        SolicitudCodigo.recibirDesenlace(.init(intento: autorizada, resultado: .autorizado))
        SolicitudCodigo.recibirDesenlace(.init(intento: autorizada, resultado: .autorizado))
        precondition(activadas == ["cerrada-autoriza"] && lecturas == lecturasAntes,
                     "la decisión se aplica una vez, sin volver a buscar")
        let cancelada = await cerradaDuranteGoogle("cerrada-cancela")
        SolicitudCodigo.recibirDesenlace(.init(intento: cancelada, resultado: .cancelado))
        let sustituida = await cerradaDuranteGoogle("cerrada-sustituida")
        SolicitudCodigo.inicioEnCurso(UUID())
        SolicitudCodigo.recibirDesenlace(.init(intento: sustituida, resultado: .autorizado))
        let rechazadaDespues = await cerradaDuranteGoogle("cerrada-rechazada")
        rechazo = true
        SolicitudCodigo.recibirDesenlace(.init(intento: rechazadaDespues, resultado: .autorizado))
        precondition(activadas == ["cerrada-autoriza"], "solo un inicio autorizado y vigente activa la lectura")
        rechazo = false
        // «Resolver aquí» con la sesión caducada no cambia la conexión.
        sinLectura = false
        sesionValida = false
        let caducadaCerrada = await cerradaDuranteGoogle("cerrada-caducada")
        SolicitudCodigo.recibirDesenlace(.init(intento: caducadaCerrada, resultado: .autorizado))
        precondition(activadas == ["cerrada-autoriza"])
        SolicitudCodigo.alActivarLectura = { _ in true }

        // «No, lo escribo yo» lo recuerda en la conexión y retira la oferta;
        // mientras Google está abierto no se ofrece.
        sinLectura = true
        SolicitudCodigo.ofrecerGmail = { _ in sinLectura }
        var rechazadas: [String] = [], guardaRechazo = false
        SolicitudCodigo.alRechazarLectura = { id in rechazadas.append(id); return guardaRechazo }
        let declinada = await SolicitudCodigo.leerDeMuestra(perfilID: "ofrece-declina") { solicitud in
            solicitud.iniciarSesionGoogle()
            solicitud.rechazarOfertaGmail()
            precondition(rechazadas.isEmpty && solicitud.ofreceGmail, "con Google abierto se espera su desenlace")
            SolicitudCodigo.recibirDesenlace(.init(intento: solicitud.inicioGoogle!, resultado: .cancelado))
            // Sin poder guardarlo (ajustes de solo lectura), la oferta sigue y se explica.
            solicitud.rechazarOfertaGmail()
            precondition(solicitud.ofreceGmail && solicitud.avisoInicio?.contains("No se pudo guardar") == true)
            rechazadas.removeAll()
            guardaRechazo = true
            solicitud.rechazarOfertaGmail()
            precondition(rechazadas == ["ofrece-declina"] && !solicitud.ofreceGmail && solicitud.avisoInicio == nil)
            solicitud.codigo = "135790"
            solicitud.enviar()
        }
        precondition(declinada?.codigo == "135790", "se sigue escribiendo el código a mano")
        SolicitudCodigo.lecturaPermitida = permitida
        // La oferta sigue a la cuenta: aparece cuando el Llavero termina sin
        // cuenta y desaparece al conectar una, sin buscar por su cuenta.
        var disponible = false
        SolicitudCodigo.ofrecerGmail = { _ in disponible }
        let seguida = await SolicitudCodigo.leerDeMuestra(perfilID: "ofrece-sigue-cuenta") { solicitud in
            precondition(!solicitud.ofreceGmail)
            disponible = true
            let antes = lecturas
            SolicitudCodigo.actualizarOfertas()
            precondition(solicitud.ofreceGmail && lecturas == antes)
            disponible = false
            SolicitudCodigo.actualizarOfertas()
            precondition(!solicitud.ofreceGmail && solicitud.estadoCorreo == .noConfigurado && lecturas == antes)
            solicitud.cancelarMuestra()
        }
        precondition(seguida == nil)
        // Rechazada la lectura, no se ofrece.
        sinLectura = true
        SolicitudCodigo.ofrecerGmail = { _ in false }
        let rechazada = await SolicitudCodigo.leerDeMuestra(perfilID: "ofrece-rechazada") { solicitud in
            precondition(!solicitud.ofreceGmail)
            solicitud.cancelarMuestra()
        }
        precondition(rechazada == nil)
    }

    private static func comprobarOrigenCodigo() async {
        let mensaje = MensajeCodigoGmail(id: "abc123", sesion: UUID())
        let recibido = CodigoRecibido(codigo: "123456", remitente: "muestra@example.invalid", mensaje: mensaje)
        for modo in 0...3 {
            let entrega = await SolicitudCodigo.obtenerDeMuestra(recibido) { solicitud in
                solicitud.detenerEnvio()
                switch modo {
                case 0: solicitud.enviar()
                case 1: solicitud.codigo = "654321"; solicitud.enviar()
                case 2: precondition(solicitud.recibirExterno("123456"))
                default: solicitud.cancelar()
                }
            }
            if modo == 0 { precondition(entrega?.mensaje == mensaje && entrega?.codigo == "123456") }
            else if modo < 3 { precondition(entrega != nil && entrega?.mensaje == nil) }
            else { precondition(entrega == nil) }
        }

        // Una conexión que no lee Gmail: el código se propone, nunca se envía
        // solo, y aceptar leerlo activa la lectura para las próximas veces.
        let detectar = SolicitudCodigo.alDetectarCorreo, activar = SolicitudCodigo.alActivarLectura
        let rechazar = SolicitudCodigo.alRechazarLectura
        defer {
            SolicitudCodigo.alDetectarCorreo = detectar
            SolicitudCodigo.alActivarLectura = activar
            SolicitudCodigo.alRechazarLectura = rechazar
        }
        let llegada = Date().addingTimeInterval(3)
        let propuesto = CodigoRecibido(codigo: "123456", remitente: ConfigCorreo.fortinet.remitente,
                                       mensaje: mensaje, llegada: llegada)
        for modo in 0...4 {
            var detectados: [(String, Int?)] = []
            var activaciones = 0, rechazos = 0
            SolicitudCodigo.alDetectarCorreo = { _, remitente, segundos in detectados.append((remitente, segundos)) }
            SolicitudCodigo.alActivarLectura = { _ in activaciones += 1; return true }
            SolicitudCodigo.alRechazarLectura = { _ in rechazos += 1; return true }
            let entrega = await SolicitudCodigo.proponerDeMuestra(propuesto) { solicitud in
                precondition(solicitud.propuestoDelCorreo && solicitud.codigo == "123456" && solicitud.envioAutomatico == nil)
                precondition(solicitud.leerSiempre, "leer los próximos códigos se ofrece marcado")
                switch modo {
                case 0: solicitud.enviar()
                case 1: solicitud.leerSiempre = false; solicitud.enviar()
                case 2: solicitud.codigo = "654321"; solicitud.enviar()
                case 3: solicitud.leerSiempre = false; solicitud.codigo = "654321"; solicitud.enviar()
                default: solicitud.cancelar()
                }
            }
            precondition(detectados.count == 1 && detectados[0].0 == ConfigCorreo.fortinet.remitente
                         && (detectados[0].1 ?? -1) >= 2, "se recuerda que el código llegó por correo")
            switch modo {
            case 0: precondition(activaciones == 1 && rechazos == 0 && entrega?.codigo == "123456" && entrega?.mensaje == mensaje)
            case 1: precondition(activaciones == 0 && rechazos == 1 && entrega?.codigo == "123456" && entrega?.mensaje == nil,
                                 "sin aceptar la lectura, el correo no sigue sus reglas y no se vuelve a proponer")
            case 2: precondition(activaciones == 0 && rechazos == 0 && entrega?.codigo == "654321" && entrega?.mensaje == nil)
            case 3: precondition(activaciones == 0 && rechazos == 1 && entrega?.codigo == "654321",
                                 "desmarcar se recuerda aunque se envíe otro código")
            default: precondition(activaciones == 0 && rechazos == 0 && entrega == nil)
            }
        }
        // Si no se pudo guardar la lectura, el código se usa igual, sin el correo.
        SolicitudCodigo.alActivarLectura = { _ in false }
        let sinGuardar = await SolicitudCodigo.proponerDeMuestra(propuesto) { $0.enviar() }
        precondition(sinGuardar?.codigo == "123456" && sinGuardar?.mensaje == nil)
    }

    /// Lo que pidió el servidor al conectar decide si se muestra la sección del código.
    /// Gmail simulado: peticiones que recibió y respuestas por mensaje.
    private actor GmailSimulado {
        var peticiones: [URL] = []
        var fallosPendientes: Int
        let fallo: (estado: Int, cuerpo: Data)
        let filtrados: [String], recientes: [String]
        let mensajes: [String: (remitente: String, asunto: String)]
        let borrados: Set<String>
        /// Recibidos hace una hora, antes de cualquier intento de la prueba.
        let antiguos: Set<String>
        /// Como Gmail: más peticiones simultáneas que estas reciben un 429.
        let limiteSimultaneas: Int?
        /// Búsquedas con filtro que aún no ven el correo: llega en un sondeo posterior.
        var busquedasSinCorreo: Int
        /// `Retry-After` que acompaña al 429 por saturación.
        let retryAfter: String?
        /// Respuesta fija a toda petición de cabeceras (p. ej. un permiso retirado).
        let falloCabeceras: (estado: Int, cuerpo: Data)?
        /// Respuesta fija a las cabeceras de mensajes concretos, con su plazo.
        let cabecerasFijas: [String: (estado: Int, retryAfter: String?)]
        var enCurso = 0
        var maximoSimultaneas = 0

        init(filtrados: [String], recientes: [String], mensajes: [String: (remitente: String, asunto: String)],
             borrados: Set<String> = [], antiguos: Set<String> = [], limiteSimultaneas: Int? = nil,
             busquedasSinCorreo: Int = 0, retryAfter: String? = nil, falloCabeceras: (Int, Data)? = nil,
             cabecerasFijas: [String: (estado: Int, retryAfter: String?)] = [:],
             fallos: Int = 0, fallo: (Int, Data) = (503, Data())) {
            self.busquedasSinCorreo = busquedasSinCorreo
            self.retryAfter = retryAfter
            self.falloCabeceras = falloCabeceras
            self.cabecerasFijas = cabecerasFijas
            self.filtrados = filtrados
            self.recientes = recientes
            self.mensajes = mensajes
            self.borrados = borrados
            self.antiguos = antiguos
            self.limiteSimultaneas = limiteSimultaneas
            self.fallosPendientes = fallos
            self.fallo = fallo
        }

        func responderConEspera(_ url: URL) async -> (estado: Int, cuerpo: Data, retryAfter: String?) {
            if url.query?.contains("format=metadata") == true, let fija = cabecerasFijas[url.lastPathComponent] {
                peticiones.append(url)
                return (fija.estado, Data(), fija.retryAfter)
            }
            let (estado, cuerpo) = await responder(url)
            return (estado, cuerpo, estado == 429 ? retryAfter : nil)
        }

        func responder(_ url: URL) async -> (estado: Int, cuerpo: Data) {
            peticiones.append(url)
            if let falloCabeceras, url.query?.contains("format=metadata") == true { return falloCabeceras }
            if fallosPendientes > 0 { fallosPendientes -= 1; return fallo }
            // Solo cuentan las cabeceras: las dos listas iniciales van juntas.
            let deCabeceras = url.query?.contains("format=metadata") == true
            if deCabeceras { enCurso += 1 }
            maximoSimultaneas = max(maximoSimultaneas, enCurso)
            let saturado = deCabeceras && (limiteSimultaneas.map { enCurso > $0 } ?? false)
            try? await Task.sleep(for: .milliseconds(20))
            if deCabeceras { enCurso -= 1 }
            if saturado {
                let error: [String: Any] = ["code": 429, "errors": [["reason": "rateLimitExceeded"]]]
                return (429, try! JSONSerialization.data(withJSONObject: ["error": error]))
            }
            func json(_ objeto: Any) -> (estado: Int, cuerpo: Data) {
                (200, try! JSONSerialization.data(withJSONObject: objeto))
            }
            let partes = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let id = url.lastPathComponent
            if id == "messages" {
                let filtrada = partes?.queryItems?.contains { $0.name == "q" } == true
                if filtrada, busquedasSinCorreo > 0 { busquedasSinCorreo -= 1; return json(["messages": []]) }
                return json(["messages": (filtrada ? filtrados : recientes).map { ["id": $0] }])
            }
            guard !borrados.contains(id), let mensaje = mensajes[id] else { return (404, Data()) }
            let recibido = Date().addingTimeInterval(antiguos.contains(id) ? -3_600 : 0)
            return json(["internalDate": String(Int(recibido.timeIntervalSince1970 * 1000)),
                         "payload": ["headers": [["name": "From", "value": mensaje.remitente],
                                                 ["name": "Subject", "value": mensaje.asunto]]]])
        }

        /// Mensajes cuyo contenido completo se descargó.
        var completos: Set<String> {
            Set(peticiones.filter { $0.query?.contains("format=full") == true }.map(\.lastPathComponent))
        }

        /// Peticiones de cabeceras recibidas.
        var cabeceras: Int { peticiones.filter { $0.query?.contains("format=metadata") == true }.count }
        /// Mensajes cuyas cabeceras se pidieron, en orden.
        var consultadas: [String] {
            peticiones.filter { $0.query?.contains("format=metadata") == true }.map(\.lastPathComponent)
        }
    }

    /// El sondeo real contra un Gmail simulado: correos recién llegados que la
    /// búsqueda aún no indexa, mensajes ajenos y borrados, fallos pasajeros y
    /// definitivos. Sin red, Llavero ni cuenta de Google.
    private static func comprobarLectorGmail() async {
        let abiertas = LectorGmail.solicitudesAbiertas
        defer {
            LectorGmail.simulacion = nil
            LectorGmail.solicitudesAbiertas = abiertas
        }
        LectorGmail.solicitudesAbiertas = { [] }
        func usar(_ gmail: GmailSimulado, sesion: UUID = UUID(), cuenta: String? = nil) {
            LectorGmail.simulacion = .init(sesion: sesion, cuenta: cuenta) { url in await gmail.responderConEspera(url) }
        }
        func unico(_ nombre: String) -> String { "\(nombre)-\(UUID().uuidString.prefix(8))" }

        // El correo aún no aparece en la búsqueda con filtro: se encuentra
        // entre los recientes. Los ajenos se descartan por sus cabeceras, sin
        // descargar su contenido, y uno borrado entre medias no detiene nada.
        let remitente = "codigos-\(UUID().uuidString.prefix(6))@vpn.example.invalid"
        let config = ConfigCorreo(remitente: remitente, asunto: "AuthCode", espera: 15)
        let (ajeno, borrado, propio) = (unico("ajeno"), unico("borrado"), unico("propio"))
        let recientes = GmailSimulado(
            filtrados: [], recientes: [ajeno, borrado, propio],
            mensajes: [ajeno: ("Otra <otra@example.invalid>", "AuthCode: 111111"),
                       borrado: ("Fortinet <\(remitente)>", "AuthCode: 222222"),
                       propio: ("Fortinet <\(remitente)>", "AuthCode: 043051")],
            borrados: [borrado])
        usar(recientes)
        let inicio = Date()
        let encontrado = await LectorGmail.esperar(config, desde: inicio)
        guard case .codigo(let leido) = encontrado, leido.codigo == "043051", leido.remitente == remitente else {
            preconditionFailure("el correo reciente se lee desde el primer sondeo: \(encontrado)")
        }
        precondition(Date().timeIntervalSince(inicio) < 2, "sin esperar a que Gmail lo indexe")
        let completos = await recientes.completos
        precondition(completos == [propio], "solo se descarga el contenido del correo que coincide")

        // Un fallo pasajero se avisa y se recupera en el mismo intento.
        let propio2 = unico("propio")
        let pasajero = GmailSimulado(filtrados: [propio2], recientes: [],
                                     mensajes: [propio2: ("Fortinet <\(remitente)>", "AuthCode: 765432")], fallos: 1)
        usar(pasajero)
        var avisos: [ProblemaGmail?] = []
        let recuperado = await LectorGmail.esperar(config, desde: Date()) { avisos.append($0) }
        if case .codigo(let recibido) = recuperado { precondition(recibido.codigo == "765432") }
        else { preconditionFailure("un fallo pasajero no termina la búsqueda: \(recuperado)") }
        precondition(avisos == [.servidor(503), nil], "se avisa del fallo y de la recuperación")

        // Un fallo definitivo termina en seguida y explica qué falta.
        let error: [String: Any] = ["code": 403, "errors": [["reason": "insufficientPermissions"]]]
        let permiso = try! JSONSerialization.data(withJSONObject: ["error": error])
        let definitivo = GmailSimulado(filtrados: [], recientes: [], mensajes: [:], fallos: 2, fallo: (403, permiso))
        usar(definitivo)
        let antes = Date()
        let sinPermiso = await LectorGmail.esperar(ConfigCorreo(remitente: "otro-\(remitente)", espera: 15), desde: Date())
        precondition(sinPermiso == .problema(.sinPermiso) && Date().timeIntervalSince(antes) < 2)

        // Como en un buzón real: dos correos ajenos recién llegados y el resto
        // antiguo. Las cabeceras se piden en lotes que Gmail no frena; antes
        // de entregar el código se revisan todas, cada una una sola vez.
        let nuevosAjenos = (0..<2).map { _ in unico("nuevo") }
        let antiguos = (0..<23).map { _ in unico("antiguo") }
        var buzon: [String: (remitente: String, asunto: String)] = [:]
        for id in nuevosAjenos + antiguos { buzon[id] = ("Boletín <boletin@example.invalid>", "Novedades") }
        func conCodigo(_ id: String, _ codigo: String) -> [String: (remitente: String, asunto: String)] {
            buzon.merging([id: ("Fortinet <\(remitente)>", "AuthCode: \(codigo)")]) { _, nuevo in nuevo }
        }
        func unaVez(_ ids: [String]) -> Bool { Set(ids).count == ids.count }
        let cuenta = UUID()
        let propio3 = unico("propio")
        let ordenado = GmailSimulado(filtrados: [propio3], recientes: nuevosAjenos + antiguos,
                                     mensajes: conCodigo(propio3, "314159"), antiguos: Set(antiguos),
                                     limiteSimultaneas: LectorGmail.cabecerasPorLote)
        usar(ordenado, sesion: cuenta)
        var avisosLote: [ProblemaGmail?] = []
        let rapido = Date()
        let enLote = await LectorGmail.esperar(config, desde: Date()) { avisosLote.append($0) }
        guard case .codigo(let deLote) = enLote, deLote.codigo == "314159" else {
            preconditionFailure("el código se lee en el primer sondeo: \(enLote)")
        }
        precondition(avisosLote.isEmpty && Date().timeIntervalSince(rapido) < 2, "Gmail no frena a Nuvex")
        let (simultaneas, pedidas) = (await ordenado.maximoSimultaneas, await ordenado.consultadas)
        precondition(simultaneas <= LectorGmail.cabecerasPorLote, "nunca más peticiones a la vez que un lote")
        precondition(pedidas.count == 25 && unaVez(pedidas), "todas revisadas una vez: \(pedidas.count)")

        // La conexión siguiente con la misma cuenta no vuelve a pedir las
        // cabeceras que ya conoce.
        let propio4 = unico("propio")
        let siguiente = GmailSimulado(filtrados: [propio4], recientes: nuevosAjenos + antiguos,
                                      mensajes: conCodigo(propio4, "271828"), antiguos: Set(antiguos))
        usar(siguiente, sesion: cuenta)
        let segunda = await LectorGmail.esperar(config, desde: Date())
        if case .codigo(let otra) = segunda { precondition(otra.codigo == "271828") }
        else { preconditionFailure("la segunda conexión también lee su código: \(segunda)") }
        let repetidas = await siguiente.cabeceras
        precondition(repetidas == 0, "las cabeceras conocidas no se piden otra vez: \(repetidas)")

        // Un código aún sin indexar detrás de un correo antiguo ya conocido
        // (Gmail no lo listó en orden): solo se pide la suya y se lee.
        let propio6 = unico("propio")
        let parcial = GmailSimulado(filtrados: [], recientes: [antiguos[0], propio6],
                                    mensajes: conCodigo(propio6, "112358"), antiguos: Set(antiguos))
        usar(parcial, sesion: cuenta)
        let sinIndexar = await LectorGmail.esperar(config, desde: Date())
        if case .codigo(let leido) = sinIndexar { precondition(leido.codigo == "112358") }
        else { preconditionFailure("el código sin indexar se lee con la caché parcial: \(sinIndexar)") }
        let soloSuya = await parcial.consultadas
        precondition(soloSuya == [propio6], "solo se pide la cabecera nueva: \(soloSuya)")

        // Tras reiniciar Nuvex, el correo cuyo código ya se entregó sigue
        // dentro del margen de 30 s de la búsqueda: no se descarga ni se
        // propone otra vez, aunque la sesión sea otra y la cuenta se escriba
        // con otras mayúsculas. Los ajustes guardan solo una huella.
        let persona = "persona-\(UUID().uuidString.prefix(6))@example.invalid"
        let usadoAntes = unico("usado")
        let primero = GmailSimulado(filtrados: [usadoAntes], recientes: [],
                                    mensajes: [usadoAntes: ("Fortinet <\(remitente)>", "AuthCode: 161803")])
        usar(primero, cuenta: persona)
        guard case .codigo(let antesDeReiniciar) = await LectorGmail.esperar(config, desde: Date()),
              antesDeReiniciar.codigo == "161803" else { preconditionFailure("el primer código se lee") }
        let guardadas = Preferencias.shared.ajustes.reservasGmail
        precondition(guardadas?.contiene(cuenta: persona, mensaje: usadoAntes) == true, "la reserva se guarda")
        let enDisco = String(decoding: try! JSONEncoder().encode(Preferencias.shared.ajustes), as: UTF8.self)
        precondition(!enDisco.contains(usadoAntes) && !enDisco.contains("161803") && !enDisco.contains(persona),
                     "los ajustes no guardan el mensaje, el código ni la cuenta")
        LectorGmail.reiniciarDeMuestra()
        let nuevo = unico("nuevo")
        let reiniciado = GmailSimulado(filtrados: [usadoAntes, nuevo], recientes: [usadoAntes, nuevo],
                                       mensajes: [usadoAntes: ("Fortinet <\(remitente)>", "AuthCode: 161803"),
                                                  nuevo: ("Fortinet <\(remitente)>", "AuthCode: 141421")])
        usar(reiniciado, cuenta: persona.uppercased())
        let trasReiniciar = await LectorGmail.esperar(config, desde: Date())
        guard case .codigo(let leidoTras) = trasReiniciar, leidoTras.codigo == "141421" else {
            preconditionFailure("tras reiniciar se usa solo el correo nuevo: \(trasReiniciar)")
        }
        let descargados = await reiniciado.completos
        precondition(descargados == [nuevo], "el correo ya usado no se vuelve a descargar: \(descargados)")

        // La reserva es de esa cuenta: el mismo identificador en otra cuenta
        // es otro mensaje y se lee.
        LectorGmail.reiniciarDeMuestra()
        let otraCuenta = GmailSimulado(filtrados: [usadoAntes], recientes: [],
                                       mensajes: [usadoAntes: ("Fortinet <\(remitente)>", "AuthCode: 173205")])
        usar(otraCuenta, cuenta: "otra-\(persona)")
        let deOtra = await LectorGmail.esperar(config, desde: Date())
        guard case .codigo(let leidoOtra) = deOtra, leidoOtra.codigo == "173205" else {
            preconditionFailure("otra cuenta no hereda las reservas: \(deOtra)")
        }

        // Mientras no hay código, cada sondeo pide un lote y se detiene en el
        // primer correo antiguo.
        let vacio = GmailSimulado(filtrados: [], recientes: nuevosAjenos + antiguos, mensajes: buzon,
                                  antiguos: Set(antiguos))
        usar(vacio)
        // Remitente propio: una espera cancelada cuenta como intento anterior.
        let configVacia = ConfigCorreo(remitente: "vacio-\(remitente)", asunto: "AuthCode", espera: 15)
        let esperaVacia = Task { await LectorGmail.esperar(configVacia, desde: Date()) }
        try? await Task.sleep(for: .milliseconds(500))
        let unLote = await vacio.consultadas
        esperaVacia.cancel()
        _ = await esperaVacia.value
        precondition(unLote.count == LectorGmail.cabecerasPorLote,
                     "sin código, un lote por sondeo: \(unLote.count)")

        // El código llega en un sondeo posterior: ninguna cabecera se pide
        // dos veces y solo se descarga el correo del código.
        let propio7 = unico("propio")
        let tardio = GmailSimulado(filtrados: [propio7], recientes: nuevosAjenos + antiguos,
                                   mensajes: conCodigo(propio7, "132134"), antiguos: Set(antiguos),
                                   busquedasSinCorreo: 1)
        usar(tardio)
        let antesSegundo = Date()
        let enSegundo = await LectorGmail.esperar(config, desde: Date())
        if case .codigo(let leido) = enSegundo { precondition(leido.codigo == "132134") }
        else { preconditionFailure("el código del segundo sondeo se lee: \(enSegundo)") }
        let trasSegundo = Date().timeIntervalSince(antesSegundo)
        precondition(trasSegundo < 2, "mientras suele llegar, se consulta cada segundo: \(trasSegundo)")
        let tramos = [0, 19.9, 20, 29.9, 30, 89.9, 90, 200].map { SoporteGmail.pausaSinCorreo(segundosTranscurridos: $0) }
        precondition(tramos == [1, 1, 3, 3, 5, 5, 8, 8], "cada segundo los primeros 20 s; después, menos: \(tramos)")
        let entreSondeos = await tardio.consultadas
        precondition(unaVez(entreSondeos), "ninguna cabecera se pide dos veces: \(entreSondeos.count)")
        let descargadosTardio = await tardio.completos
        precondition(descargadosTardio == [propio7], "solo se descarga el correo del código")

        // Otro código detrás del primer correo antiguo (Gmail no listó en
        // orden): se revisa antes de entregar, y con dos códigos no se elige.
        // Remitente propio: un resultado ambiguo cuenta como intento anterior.
        let (propioA, propioB) = (unico("propio"), unico("propio"))
        let remitenteOrden = "orden-\(remitente)"
        let desordenado = GmailSimulado(
            filtrados: [propioA], recientes: Array(antiguos.prefix(5)) + [propioB],
            mensajes: buzon.merging([propioA: ("Fortinet <\(remitenteOrden)>", "AuthCode: 100001"),
                                     propioB: ("Fortinet <\(remitenteOrden)>", "AuthCode: 200002")]) { _, nuevo in nuevo },
            antiguos: Set(antiguos))
        usar(desordenado)
        let dosCodigos = await LectorGmail.esperar(
            ConfigCorreo(remitente: remitenteOrden, asunto: "AuthCode", espera: 15), desde: Date())
        guard case .ambiguo(.variosCodigos) = dosCodigos else {
            preconditionFailure("con otro código sin revisar no se entrega ninguno: \(dosCodigos)")
        }

        // Si esa revisión final no se completa, tampoco se entrega el código:
        // se avisa y se reintenta.
        let (propioC, inaccesible) = (unico("propio"), unico("caido"))
        let remitenteFinal = "final-\(remitente)"
        let sinCompletar = GmailSimulado(
            filtrados: [propioC], recientes: Array(antiguos.prefix(5)) + [inaccesible],
            mensajes: buzon.merging([propioC: ("Fortinet <\(remitenteFinal)>", "AuthCode: 300003")]) { _, nuevo in nuevo },
            antiguos: Set(antiguos), cabecerasFijas: [inaccesible: (503, nil)])
        usar(sinCompletar)
        var avisosFinal: [ProblemaGmail?] = []
        let esperaFinal = Task {
            await LectorGmail.esperar(ConfigCorreo(remitente: remitenteFinal, asunto: "AuthCode", espera: 15),
                                      desde: Date()) { avisosFinal.append($0) }
        }
        let topeFinal = Date().addingTimeInterval(3)
        while avisosFinal.isEmpty, Date() < topeFinal { try? await Task.sleep(for: .milliseconds(20)) }
        esperaFinal.cancel()
        let incompleta = await esperaFinal.value
        if case .codigo = incompleta { preconditionFailure("sin completar la revisión no se entrega el código") }
        precondition(avisosFinal.first == .some(.servidor(503)), "se avisa del fallo: \(avisosFinal)")

        // Gmail frena parte de un lote: se repiten esas cabeceras una a una y
        // el código se lee en el mismo sondeo, sin avisar.
        let propio8 = unico("propio")
        let frenado = GmailSimulado(filtrados: [propio8], recientes: nuevosAjenos + antiguos.prefix(3),
                                    mensajes: conCodigo(propio8, "161803"), antiguos: Set(antiguos),
                                    limiteSimultaneas: 1)
        usar(frenado)
        var avisosFreno: [ProblemaGmail?] = []
        let antesFreno = Date()
        let sinEsperar = await LectorGmail.esperar(config, desde: Date()) { avisosFreno.append($0) }
        guard case .codigo(let trasFreno) = sinEsperar, trasFreno.codigo == "161803" else {
            preconditionFailure("un freno pasajero no detiene la lectura: \(sinEsperar)")
        }
        precondition(avisosFreno.isEmpty && Date().timeIntervalSince(antesFreno) < 2, "sin esperar al reintento")

        // Si el freno persiste, un reciente sin revisar podría llevar otro
        // código: no se entrega el de la búsqueda; se avisa y se reintenta.
        let (propio9, otroPropio) = (unico("propio"), unico("propio"))
        let soloFreno = GmailSimulado(
            filtrados: [propio9], recientes: [otroPropio] + nuevosAjenos + antiguos,
            mensajes: conCodigo(propio9, "577215").merging([otroPropio: ("Fortinet <\(remitente)>", "AuthCode: 141421")]) { a, _ in a },
            antiguos: Set(antiguos), limiteSimultaneas: 0)
        usar(soloFreno)
        var avisosSolo: [ProblemaGmail?] = []
        let espera = Task { await LectorGmail.esperar(config, desde: Date()) { avisosSolo.append($0) } }
        let tope = Date().addingTimeInterval(3)
        while avisosSolo.isEmpty, Date() < tope { try? await Task.sleep(for: .milliseconds(20)) }
        espera.cancel()
        let conFreno = await espera.value
        if case .codigo = conFreno { preconditionFailure("con recientes sin revisar no se entrega un código") }
        precondition(avisosSolo.first == .some(.limite), "el freno de Gmail se avisa: \(avisosSolo)")
        let descargadosFreno = await soloFreno.completos
        precondition(descargadosFreno.isEmpty, "nada se descarga mientras falte revisar")

        // Si Gmail pide esperar, no se repite al momento: lo decide la espera
        // general del sondeo.
        let propio10 = unico("propio")
        let conPlazo = GmailSimulado(filtrados: [propio10], recientes: nuevosAjenos + antiguos,
                                     mensajes: conCodigo(propio10, "236067"), antiguos: Set(antiguos),
                                     limiteSimultaneas: 1, retryAfter: "1")
        usar(conPlazo)
        var avisosPlazo: [ProblemaGmail?] = []
        let esperaPlazo = Task { await LectorGmail.esperar(config, desde: Date()) { avisosPlazo.append($0) } }
        let topePlazo = Date().addingTimeInterval(3)
        while avisosPlazo.isEmpty, Date() < topePlazo { try? await Task.sleep(for: .milliseconds(20)) }
        let pedidasConPlazo = await conPlazo.cabeceras
        esperaPlazo.cancel()
        _ = await esperaPlazo.value
        precondition(avisosPlazo.first == .some(.limite) && pedidasConPlazo == LectorGmail.cabecerasPorLote,
                     "con Retry-After no se repite al momento: \(pedidasConPlazo)")

        // Un error de servidor y un freno con plazo en el mismo lote: manda
        // el plazo de Gmail, no el primer error.
        let (caido, conEspera) = (unico("caido"), unico("frenado"))
        let mixto = GmailSimulado(filtrados: [], recientes: [caido, conEspera], mensajes: [:],
                                  cabecerasFijas: [caido: (503, nil), conEspera: (429, "2")])
        usar(mixto)
        var avisosMixtos: [ProblemaGmail?] = []
        let esperaMixta = Task { await LectorGmail.esperar(config, desde: Date()) { avisosMixtos.append($0) } }
        let topeMixto = Date().addingTimeInterval(3)
        while avisosMixtos.isEmpty, Date() < topeMixto { try? await Task.sleep(for: .milliseconds(20)) }
        esperaMixta.cancel()
        _ = await esperaMixta.value
        precondition(avisosMixtos.first == .some(.limite), "manda el plazo más largo: \(avisosMixtos)")

        // Un permiso retirado al leer cabeceras termina en seguida, sin
        // reintentar ni entregar el código de la búsqueda.
        let propio11 = unico("propio")
        let sinPermisoCabeceras = GmailSimulado(filtrados: [propio11], recientes: nuevosAjenos,
                                                mensajes: conCodigo(propio11, "662607"), falloCabeceras: (403, permiso))
        usar(sinPermisoCabeceras)
        let antesPermiso = Date()
        let retirado = await LectorGmail.esperar(config, desde: Date())
        precondition(retirado == .problema(.sinPermiso) && Date().timeIntervalSince(antesPermiso) < 1,
                     "un permiso retirado no se reintenta: \(retirado)")
        let pedidasSinPermiso = await sinPermisoCabeceras.cabeceras
        precondition(pedidasSinPermiso == nuevosAjenos.count, "sin repetir cabeceras: \(pedidasSinPermiso)")
    }

    /// macOS avisa de cambios internos de la ruta sin que cambie la red
    /// (observado: parejas cada 25–35 s con la misma Wi‑Fi). Solo un cambio
    /// real invalida la consulta de estado en curso.
    private static func comprobarMonitorRed() {
        final class Avisos: @unchecked Sendable {
            private let cerrojo = NSLock()
            private var lista: [(Bool, Bool)] = []
            func agregar(_ aviso: (Bool, Bool)) { cerrojo.lock(); lista.append(aviso); cerrojo.unlock() }
            var todos: [(Bool, Bool)] { cerrojo.lock(); defer { cerrojo.unlock() }; return lista }
        }
        let avisos = Avisos()
        let monitor = MonitorRed { avisos.agregar(($0, $1)) }
        var wifi = FirmaRed(disponible: true, interfaces: ["en0/wifi"], puertas: ["puerta-a"],
                            ipv4: true, ipv6: true, dns: true, cara: false, limitada: false)
        monitor.recibir(wifi)
        monitor.recibir(wifi)
        monitor.recibir(wifi)
        precondition(avisos.todos.count == 1, "los avisos sin cambios no son un cambio de red")
        var otraRed = wifi
        otraRed.puertas = ["puerta-b"]
        monitor.recibir(otraRed)
        var conTunel = otraRed
        conTunel.interfaces.append("ppp0/other")
        monitor.recibir(conTunel)
        precondition(avisos.todos.count == 3, "otra red o un túnel nuevo sí lo son")
        // Lo observado en la Mac: solo cambia la calidad del enlace Wi‑Fi.
        let base = "satisfied (Path is satisfied), interface: en0[802.11], ipv4, ipv6, dns, uses wifi"
        precondition(FirmaRed.sinCalidadEnlace(base + ", LQM: good") == FirmaRed.sinCalidadEnlace(base + ", LQM: moderate"),
                     "la calidad del enlace no distingue una red de otra")
        precondition(FirmaRed.sinCalidadEnlace(base + ", LQM: good")
                     != FirmaRed.sinCalidadEnlace(base.replacingOccurrences(of: "en0[802.11]", with: "en7[ethernet]") + ", LQM: good"),
                     "otro cambio descrito por macOS sí cuenta")
        var descrita = conTunel
        descrita.descripcion = FirmaRed.sinCalidadEnlace(base + ", LQM: good")
        monitor.recibir(descrita)
        descrita.descripcion = FirmaRed.sinCalidadEnlace(base + ", LQM: moderate")
        monitor.recibir(descrita)
        precondition(avisos.todos.count == 4, "un cambio de calidad del enlace no es un cambio de red")
        wifi.disponible = false
        monitor.recibir(wifi)
        wifi.disponible = true
        monitor.recibir(wifi)
        precondition(avisos.todos.count == 6)
        let ultimos = avisos.todos.suffix(2)
        precondition(ultimos.first! == (false, false) && ultimos.last! == (true, true),
                     "perder la red y recuperarla se avisa, y la vuelta cuenta como recuperada")
    }

    /// Tras actualizar, el diagnóstico avisa del permiso pendiente de las
    /// contraseñas y ofrece Permitir…, en lugar de decir que todo está listo
    /// mientras conectar desde Terminal se detiene por el Llavero.
    private static func comprobarPermisoEnDiagnostico() {
        let pendiente = ControlRemoto.permisoContrasenas(requierePermiso: true, ilegible: false)
        precondition(pendiente.0 == .contrasenas && !pendiente.1.ok && pendiente.2 == .permitirContrasenas,
                     "un permiso pendiente es un fallo con Permitir…")
        precondition(pendiente.1.detalle.contains("Permitir…"), "explica cómo resolverlo")
        let concedido = ControlRemoto.permisoContrasenas(requierePermiso: false, ilegible: false)
        precondition(concedido.1.ok && concedido.2 == nil, "sin permiso pendiente no hay nada que hacer")
        let ilegible = ControlRemoto.permisoContrasenas(requierePermiso: false, ilegible: true)
        precondition(!ilegible.1.ok && ilegible.2 == nil,
                     "un archivo ilegible no se arregla con Permitir…; General ofrece empezar de nuevo")
        precondition(ReparacionDiagnostico.permitirContrasenas.titulo == "Permitir…")
        // Una contraseña que aún pide permiso por su cuenta (Llavero de 3.x)
        // se detecta igual que al conectar desde Terminal.
        precondition(ControlRemoto.pidePermisoContrasena(.requiereInteraccion)
                     && ControlRemoto.pidePermisoContrasena(.cancelado))
        precondition(!ControlRemoto.pidePermisoContrasena(.disponible) && !ControlRemoto.pidePermisoContrasena(nil))
    }

    private static func comprobarAprendizajeCodigo() {
        let id = "codigo-muestra"
        let servidor = "vpn.example.invalid:10443"
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-codigo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let memoria = Preferencias(url: carpeta.appendingPathComponent("ajustes.json"))
        let modelo = VPNModel(sinArrancar: ())
        modelo.esMuestra = true
        modelo.memoriaCodigo = memoria
        modelo.profiles = [VPNProfile(id: id, name: "Muestra", server: servidor, username: "persona", trust: "system",
                                      realm: "", manageRoutes: true, manageDNS: true, enabled: true)]
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: id, name: "Muestra", connected: conectada, pid: 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        func empezar() -> (Date, UsoCorreoGmail) {
            let inicio = Date()
            modelo.inicioConexion[id] = inicio
            modelo.estados[id] = .conectando
            return (inicio, modelo.prepararUsoCorreo(para: id) { _ in })
        }
        /// Un intento completo; `confirmar`: una consulta ve el túnel activo.
        func intento(_ resultado: Result<Void, ErrorVPN>, pidio: Bool, confirmar: Bool = true,
                     lectura: LecturaCorreoIntento? = nil) {
            let (inicio, uso) = empezar()
            if pidio { modelo.registrarPeticionCodigo(id, intento: inicio) }
            modelo.finalizarIntentoConexion(estado(false), inicioIntento: inicio, resultado: resultado, usoCorreo: uso,
                                            pidioCodigo: pidio, lecturaCorreo: lectura)
            if confirmar, case .success = resultado { modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [:]) }
        }
        func seccion() -> SeccionCodigo { memoria.ajustes.seccionCodigo(de: id, servidor: servidor) }
        precondition(seccion() == .oculta, "antes del primer Conectar no se muestra")
        intento(.failure(ErrorVPN(mensaje: "rechazada")), pidio: false)
        precondition(seccion() == .oculta, "un fallo sin código no enseña nada")
        intento(.success(()), pidio: true)
        precondition(seccion() == .pideCodigo)
        intento(.failure(ErrorVPN(mensaje: "rechazada")), pidio: false)
        precondition(seccion() == .pideCodigo, "un fallo no borra lo aprendido")
        // Sin código, pero sin túnel confirmado: no se aprende todavía.
        intento(.success(()), pidio: false, confirmar: false)
        precondition(seccion() == .pideCodigo, "el código cero del proceso no basta")
        modelo.aplicarEstadosConsultados([estado(false)], consultasCorreo: [:])
        precondition(seccion() == .pideCodigo)
        // Un intento reemplazado no cambia lo aprendido por el vigente.
        let (anterior, usoAnterior) = empezar()
        let (vigente, _) = empezar()
        _ = vigente
        modelo.registrarPeticionCodigo(id, intento: anterior)
        modelo.finalizarIntentoConexion(estado(false), inicioIntento: anterior, resultado: .success(()),
                                        usoCorreo: usoAnterior, pidioCodigo: false)
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [:])
        precondition(seccion() == .pideCodigo, "un intento sustituido no enseña nada")
        // Confirmado sin código: la sección desaparece.
        intento(.success(()), pidio: false)
        precondition(seccion() == .oculta, "la última conexión sin código oculta la sección")
        // Al cambiar de servidor no se sabe qué pide el nuevo.
        intento(.success(()), pidio: true)
        precondition(memoria.ajustes.seccionCodigo(de: id, servidor: "otra.example.invalid") == .oculta)

        // «Funcionó hoy» y «Suele llegar en N s» solo tras un túnel confirmado
        // por el intento vigente que usó el código leído de Gmail.
        func leida() -> Date? { memoria.ajustes.ultimaLectura(de: id, servidor: servidor) }
        let leido = LecturaCorreoIntento(segundos: 4)
        intento(.failure(ErrorVPN(mensaje: "código rechazado")), pidio: true, lectura: leido)
        precondition(leida() == nil, "un código rechazado no cuenta como lectura correcta")
        intento(.success(()), pidio: true, confirmar: false, lectura: leido)
        precondition(leida() == nil, "el código cero del proceso no basta")
        modelo.aplicarEstadosConsultados([estado(false)], consultasCorreo: [:])
        precondition(leida() == nil, "sin túnel en la consulta no se registra")
        let (sustituido, usoSustituido) = empezar()
        modelo.registrarPeticionCodigo(id, intento: sustituido)
        modelo.finalizarIntentoConexion(estado(false), inicioIntento: sustituido, resultado: .success(()),
                                        usoCorreo: usoSustituido, pidioCodigo: true, lecturaCorreo: leido)
        _ = empezar()
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [:])
        precondition(leida() == nil, "un intento sustituido no registra la lectura")
        intento(.success(()), pidio: true, lectura: leido)
        precondition(leida() != nil && memoria.ajustes.segundosHabituales(de: id, servidor: servidor) == 4)
        let primera = leida()
        intento(.success(()), pidio: true)
        precondition(leida() == primera, "escribir el código a mano no cuenta como lectura de Gmail")
        // Cancelado mientras se confirmaba el túnel: aunque la consulta lo vea
        // activo antes de detenerlo, no cuenta como lectura correcta.
        let (cancelado, usoCancelado) = empezar()
        modelo.registrarPeticionCodigo(id, intento: cancelado)
        let acumulado = Acumulador()
        IntentosConexion.preparar(id)
        IntentosConexion.registrar(id, proceso: nil, acumulado: acumulado)
        modelo.finalizarIntentoConexion(estado(false), inicioIntento: cancelado, resultado: .success(()),
                                        usoCorreo: usoCancelado, pidioCodigo: true,
                                        lecturaCorreo: LecturaCorreoIntento(segundos: 30))
        precondition(modelo.conexionEnCurso(id), "el túnel aún se está confirmando")
        modelo.cancelarConexion(id)
        IntentosConexion.retirar(id, acumulado: acumulado)
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [:])
        precondition(leida() == primera && memoria.ajustes.segundosHabituales(de: id, servidor: servidor) == 4,
                     "un intento cancelado no cuenta como lectura")
        // El proceso ya terminó y la detención sigue en marcha cuando la
        // consulta ve el túnel: tampoco cuenta.
        let (detenido, usoDetenido) = empezar()
        modelo.registrarPeticionCodigo(id, intento: detenido)
        modelo.finalizarIntentoConexion(estado(false), inicioIntento: detenido, resultado: .success(()),
                                        usoCorreo: usoDetenido, pidioCodigo: true,
                                        lecturaCorreo: LecturaCorreoIntento(segundos: 30))
        modelo.marcarCancelacionEnCurso(id, conDetencion: true)
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [:])
        precondition(leida() == primera && memoria.ajustes.segundosHabituales(de: id, servidor: servidor) == 4,
                     "una cancelación en marcha no cuenta como lectura")
        modelo.marcarDesconectandoDeMuestra(id, false)
    }

    private static func comprobarCaidasYReintentos() {
        let perfil = VPNProfile(id: "recuperacion-muestra", name: "Muestra", server: "vpn.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: perfil.id, name: perfil.name, connected: conectada, pid: 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        func preparar(_ modelo: VPNModel) {
            modelo.esMuestra = true
            modelo.confirmarConfiguracionDeMuestra()
            modelo.profiles = [perfil]
            modelo.passwordStatuses[perfil.id] = .saved
            modelo.vpns = [estado(true)]
            modelo.estados[perfil.id] = .conectada
            modelo.actualizarDisponibilidadRed(true)
        }
        func consultar(_ modelo: VPNModel) {
            let lista = [estado(false)]
            modelo.procesarTransiciones(lista)
            modelo.vpns = lista
            modelo.aplicarEstadosConsultados(lista, consultasCorreo: [:])
        }

        var avisosManuales = 0
        let manual = VPNModel(sinArrancar: (), permiteRecuperacion: { true }, notificarDesconexion: { _, _ in avisosManuales += 1 })
        preparar(manual)
        consultar(manual) // Primera ausencia: todavía no es una caída confirmada.
        manual.conectar(estado(false))
        precondition(manual.conexionEnCurso(perfil.id))
        consultar(manual)
        consultar(manual)
        precondition(avisosManuales == 0 && manual.desconexiones.isEmpty)
        manual.inicioConexion.removeValue(forKey: perfil.id)
        manual.estados[perfil.id] = .error(.interpretar("fallo de prueba"))
        manual.actualizarDisponibilidadRed(true)
        consultar(manual)
        precondition(manual.recuperando.isEmpty && manual.desconexiones.isEmpty && avisosManuales == 0,
                     "un fallo manual no reactiva el contador de una caída anterior")

        let descartada = VPNModel(sinArrancar: (), permiteRecuperacion: { false },
            notificarDesconexion: { _, _ in preconditionFailure("una caída descartada no reaparece") })
        preparar(descartada)
        consultar(descartada)
        descartada.descartarAviso(perfil.id)
        consultar(descartada)
        precondition(descartada.desconexiones.isEmpty)

        for impedimento in ["red", "consulta", "guardado", "preferencia"] {
            var activada = true
            var avisos = 0
            let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { activada },
                notificarDesconexion: { _, _ in avisos += 1 })
            preparar(modelo)
            consultar(modelo)
            consultar(modelo)
            let caida = modelo.desconexiones[perfil.id]!
            precondition(modelo.recuperando.contains(perfil.id) && avisos == 0)
            switch impedimento {
            case "red": modelo.actualizarDisponibilidadRed(false)
            case "consulta": modelo.errorConsulta = "Fallo simulado"
            case "guardado": modelo.guardandoConfiguracion = true
            default: activada = false
            }
            modelo.ejecutarRecuperacionProgramada(estado(false), caida: caida)
            consultar(modelo)
            precondition(modelo.recuperando.isEmpty && modelo.desconexiones[perfil.id] == caida && avisos == 1,
                         "abortar la espera conserva la caída y emite un solo aviso")
            activada = true
            modelo.errorConsulta = nil
            modelo.guardandoConfiguracion = false
            modelo.actualizarDisponibilidadRed(true)
            consultar(modelo)
            precondition(modelo.recuperando.contains(perfil.id), "al desaparecer el impedimento puede programarse la recuperación")
            modelo.ejecutarRecuperacionProgramada(estado(false), caida: caida)
            precondition(modelo.inicioConexion[perfil.id] != nil && modelo.desconexiones.isEmpty && avisos == 1,
                         "la espera abortada no debe haber consumido el intento")
        }
    }

    /// Una consulta fallida al ayudante con datos previos no es una caída, ni
    /// un éxito, ni un permiso para conectar o recuperar.
    private static func comprobarConsultaFallidaConDatosPrevios() {
        let perfil = VPNProfile(id: "consulta-muestra", name: "Muestra", server: "vpn.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: perfil.id, name: perfil.name, connected: conectada, pid: conectada ? 9 : 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        var avisos = 0
        let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { true }, notificarDesconexion: { _, _ in avisos += 1 })
        modelo.esMuestra = true
        modelo.confirmarConfiguracionDeMuestra()
        modelo.profiles = [perfil]
        modelo.passwordStatuses[perfil.id] = .saved
        modelo.actualizarDisponibilidadRed(true)
        func valida(_ lista: [VPNStatus]) {
            modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success(lista))
        }
        valida([estado(true)])
        precondition(modelo.estadoEfectivo(modelo.vpns[0]) == .conectada(desde: nil))

        // El ayudante deja de responder varias veces seguidas.
        for _ in 0..<3 { modelo.aplicarConsultaFallida(.ayudanteNoResponde) }
        precondition(modelo.vpns[0].connected, "se conservan los últimos datos conocidos")
        precondition(modelo.estadoEfectivo(modelo.vpns[0]) == .sinComprobar(.ayudanteNoResponde),
                     "una VPN que figuraba activa no se presenta como conectada sin confirmar")
        precondition(modelo.desconexiones.isEmpty && avisos == 0 && modelo.recuperando.isEmpty,
                     "una consulta fallida no cuenta como caída ni programa recuperación")
        precondition(modelo.requiereAtencion)
        modelo.conectar(estado(false))
        precondition(!modelo.conexionEnCurso(perfil.id) && modelo.ultimoError != nil,
                     "no se conecta con un estado conocido como fallido")

        // Al recuperarse la consulta, una sola ausencia no basta para una caída.
        valida([estado(false)])
        precondition(modelo.desconexiones.isEmpty && avisos == 0)
        modelo.aplicarConsultaFallida(.respuestaNoValida("tiempo agotado"))
        precondition(modelo.estadoEfectivo(modelo.vpns[0]) == .sinComprobar(.consultaFallida))
        valida([estado(false)])
        precondition(modelo.desconexiones[perfil.id] != nil && avisos == 0 && modelo.recuperando.contains(perfil.id),
                     "dos consultas válidas confirman la caída; la fallida intermedia no suma ni resta")
        modelo.cancelarConexion(perfil.id)
        precondition(modelo.recuperando.isEmpty && modelo.desconexiones.isEmpty)
    }

    /// Una consulta iniciada antes de un cambio de red o de despertar no
    /// decide nada: ni filas, ni caídas, ni avisos, ni la respuesta a Terminal.
    private static func comprobarConsultasTrasCambioDeRed() {
        let perfil = VPNProfile(id: "red-muestra", name: "Muestra", server: "vpn.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: perfil.id, name: perfil.name, connected: conectada, pid: conectada ? 9 : 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        var avisos = 0
        let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { true }, notificarDesconexion: { _, _ in avisos += 1 })
        modelo.esMuestra = true
        modelo.confirmarConfiguracionDeMuestra()
        modelo.profiles = [perfil]
        modelo.passwordStatuses[perfil.id] = .saved
        func espera() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        modelo.esperaComprobacionVisible = 0.02
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        precondition(modelo.estadoEfectivo(modelo.vpns[0]) == .conectada(desde: nil))

        // 1. La consulta anterior responde después del cambio: se descarta.
        let anterior = modelo.comenzarConsulta()!
        let terminadas = modelo.consultasTerminadas
        modelo.marcarReconciliacionPendiente()
        modelo.actualizarDisponibilidadRed(true)
        // Desconectar otra VPN también cambia la red: mientras la consulta
        // llega a tiempo, la fila conserva su estado y su botón, sin «?».
        precondition(modelo.reconciliando && modelo.estadoEfectivo(modelo.vpns[0]) == .conectada(desde: nil)
                     && modelo.estadoEfectivo(modelo.vpns[0]).accion == .desconectar,
                     "un cambio de red breve no hace parpadear las demás filas")
        precondition(modelo.estadoEfectivo(modelo.vpns[0], sinPlazo: true) == .sinComprobar(.comprobando),
                     "Terminal no recibe el estado anterior como actual durante el plazo visual")
        let objetivo = modelo.siguienteConsulta
        modelo.aplicarRespuesta(anterior, .success([estado(false)]))
        precondition(modelo.vpns[0].connected && modelo.desconexiones.isEmpty && avisos == 0,
                     "una respuesta obsoleta no cambia filas ni cuenta caídas")
        precondition(modelo.consultaAplicada < objetivo, "una respuesta obsoleta no satisface a Terminal")
        espera()
        precondition(modelo.consultasTerminadas - terminadas <= 2,
                     "varios avisos de red seguidos se agrupan en una sola consulta nueva")
        precondition(modelo.estadoEfectivo(modelo.vpns[0]) == .sinComprobar(.comprobando)
                     && modelo.estadoEfectivo(modelo.vpns[0]).accion == .ninguna,
                     "si la comprobación tarda, el estado anterior ya no se presenta como actual")

        // 2. La consulta nueva falla: sigue pendiente de comprobar, sin caída.
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .failure(.respuestaNoValida("tiempo agotado")))
        precondition(modelo.reconciliando && modelo.estadoEfectivo(modelo.vpns[0]) == .sinComprobar(.consultaFallida))
        precondition(modelo.desconexiones.isEmpty && avisos == 0 && modelo.consultaAplicada >= objetivo,
                     "Terminal recibe la respuesta fallida vigente como no confirmada")

        // 3. Una respuesta válida de la generación vigente confirma el estado.
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        precondition(!modelo.reconciliando && !modelo.comprobacionVisible
                     && modelo.estadoEfectivo(modelo.vpns[0]) == .conectada(desde: nil))
        // Un temporizador de un episodio anterior no muestra la comprobación
        // de uno nuevo antes de su propio plazo.
        modelo.esperaComprobacionVisible = 0.3
        let anteriorEpisodio = modelo.comenzarConsulta()!
        modelo.marcarReconciliacionPendiente()
        modelo.aplicarRespuesta(anteriorEpisodio, .success([estado(true)]))
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        precondition(!modelo.reconciliando)
        modelo.esperaComprobacionVisible = 5
        modelo.marcarReconciliacionPendiente()
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        precondition(modelo.reconciliando && !modelo.comprobacionVisible,
                     "el temporizador del episodio anterior no activa el nuevo")
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        modelo.esperaComprobacionVisible = 0.02

        // 4. Orden inverso: la anterior llega antes del cambio y sí se aplica;
        //    después, el cambio vuelve a exigir una consulta nueva.
        let previa = modelo.comenzarConsulta()!
        modelo.aplicarRespuesta(previa, .success([estado(false)]))
        precondition(modelo.faltas[perfil.id] == 1 && modelo.desconexiones.isEmpty, "una ausencia aún no es una caída")
        let enVuelo = modelo.comenzarConsulta()!
        modelo.marcarReconciliacionPendiente()
        modelo.aplicarRespuesta(enVuelo, .success([estado(false)]))
        precondition(modelo.desconexiones.isEmpty, "la segunda ausencia de una consulta obsoleta no confirma la caída")
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(false)]))
        precondition(modelo.desconexiones[perfil.id] != nil && modelo.recuperando.contains(perfil.id),
                     "la consulta vigente sí confirma la caída y programa un solo intento")

        // 5. Recuperación cancelada: una respuesta obsoleta posterior no la reactiva.
        modelo.cancelarConexion(perfil.id)
        precondition(modelo.recuperando.isEmpty && modelo.desconexiones.isEmpty)
        let tardia = modelo.comenzarConsulta()!
        modelo.marcarReconciliacionPendiente()
        modelo.aplicarRespuesta(tardia, .success([estado(false)]))
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(false)]))
        precondition(modelo.recuperando.isEmpty && modelo.desconexiones.isEmpty,
                     "cancelar elimina la caída; ni la consulta tardía ni la nueva la reactivan")
        espera()
    }

    /// `nuvex estado` con motor y reloj controlados: la respuesta depende de
    /// una consulta vigente posterior a la petición, nunca del estado previo.
    /// El regreso de Google responde al inicio de sesión lanzado desde la
    /// conexión. OAuth simulado: Llavero y tokens ficticios y la redirección
    /// local real de Nuvex, sin navegador ni cuenta de Google.
    private static func comprobarRetornoGmail() {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-retorno-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: carpeta) }
        try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let cliente = Data(#"{"clienteID":"muestra.apps.googleusercontent.com","secreto":"ficticio"}"#.utf8)

        struct Escenario {
            let cuenta: CuentaGoogle
            let origen: OrigenGmail
            let preferencias: Preferencias
            var paginas: [PaginaAjustes] { paginasCaja.valor }
            let paginasCaja: Caja<[PaginaAjustes]>
            let guardados: Caja<Set<String>>
            let navegador: Caja<URL?>
        }
        final class Caja<T> { var valor: T; init(_ v: T) { valor = v } }
        func escenario(_ nombre: String,
                       escritor: @escaping @MainActor (Data) async -> Bool = { _ in true }) -> Escenario {
            let navegador = Caja<URL?>(nil)
            let cuenta = CuentaGoogle(lectorLlavero: { _ in (cliente, errSecSuccess) },
                escritorLlavero: escritor, borradorLlavero: { true },
                pedirTokens: { _ in ["refresh_token": "ficticio", "access_token": "ficticio", "expires_in": 3600] },
                abrirNavegador: { navegador.valor = $0; return true }, revocarToken: { _ in nil },
                clienteNuvex: nil)
            let origen = OrigenGmail(desenlaces: cuenta.$desenlace.eraseToAnyPublisher())
            let paginas = Caja<[PaginaAjustes]>([]), guardados = Caja<Set<String>>(["a", "b"])
            let preferencias = Preferencias(url: carpeta.appendingPathComponent("\(nombre).json"))
            origen.abrir = { paginas.valor.append($0) }
            origen.perfilGuardado = { guardados.valor.contains($0) }
            origen.preferencias = { preferencias }
            return Escenario(cuenta: cuenta, origen: origen, preferencias: preferencias,
                             paginasCaja: paginas, guardados: guardados, navegador: navegador)
        }
        /// Responde en la redirección local como lo haría Google y espera el desenlace.
        func responder(_ e: Escenario, _ parametros: String) {
            let anterior = e.cuenta.desenlace
            let limite = Date().addingTimeInterval(5)
            while e.navegador.valor == nil && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            guard let url = e.navegador.valor,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let redireccion = items.first(where: { $0.name == "redirect_uri" })?.value,
                  let estado = items.first(where: { $0.name == "state" })?.value,
                  let destino = URL(string: "\(redireccion)/?\(parametros)&state=\(estado)") else {
                preconditionFailure("el inicio de sesión simulado debe abrir la autorización")
            }
            URLSession.shared.dataTask(with: destino).resume()
            while e.cuenta.desenlace == anterior && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(e.cuenta.desenlace != anterior, "la redirección simulada debe terminar el intento")
        }

        // Éxito normal: vuelve a A con la lectura de FortiToken activada.
        let normal = escenario("normal")
        normal.origen.configurar(desde: "a")
        normal.origen.vincular(intento: normal.cuenta.iniciarSesion())
        responder(normal, "code=muestra")
        precondition(normal.cuenta.desenlace?.resultado == .autorizado)
        precondition(normal.preferencias.ajustes.correo["a"] == .fortinet && normal.paginas.last == .conexion("a")
                     && normal.origen.perfilID == nil, "autorizar vuelve a la conexión con la lectura activada")

        // A → B durante la espera: el resultado de A no activa B ni A.
        let cambio = escenario("cambio")
        cambio.origen.configurar(desde: "a")
        cambio.origen.vincular(intento: cambio.cuenta.iniciarSesion())
        cambio.origen.configurar(desde: "b")
        responder(cambio, "code=muestra")
        precondition(cambio.cuenta.desenlace?.resultado == .autorizado)
        precondition(cambio.preferencias.ajustes.correo.isEmpty && cambio.origen.perfilID == "b"
                     && cambio.paginas == [.cuentaGoogle, .cuentaGoogle],
                     "el regreso de A no activa la lectura en B")

        // A se elimina mientras espera: no se crea una configuración huérfana.
        let eliminada = escenario("eliminada")
        eliminada.origen.configurar(desde: "a")
        eliminada.origen.vincular(intento: eliminada.cuenta.iniciarSesion())
        eliminada.guardados.valor.remove("a")
        precondition(!eliminada.origen.activo, "el aviso de la cuenta desaparece con la conexión")
        responder(eliminada, "code=muestra")
        precondition(eliminada.preferencias.ajustes.correo.isEmpty && eliminada.origen.perfilID == nil
                     && eliminada.paginas == [.cuentaGoogle], "una conexión eliminada no recibe configuración")

        // Cancelar en Google: vuelve a A sin activar la lectura.
        let denegada = escenario("denegada")
        denegada.origen.configurar(desde: "a")
        denegada.origen.vincular(intento: denegada.cuenta.iniciarSesion())
        responder(denegada, "error=access_denied")
        precondition(denegada.cuenta.desenlace?.resultado == .cancelado)
        precondition(denegada.preferencias.ajustes.correo.isEmpty && denegada.paginas.last == .conexion("a"))

        // Cancelar en Nuvex: mismo regreso, sin lectura.
        let cancelada = escenario("cancelada")
        cancelada.origen.configurar(desde: "a")
        cancelada.origen.vincular(intento: cancelada.cuenta.iniciarSesion())
        cancelada.cuenta.cancelarInicio()
        precondition(cancelada.preferencias.ajustes.correo.isEmpty && cancelada.paginas.last == .conexion("a"))

        // Cancelar mientras se guarda la sesión: se deshace antes de anunciarlo
        // y vuelve a A sin lectura ni cuenta conectada.
        let pendienteEscritura = Caja<CheckedContinuation<Bool, Never>?>(nil)
        let escritos = Caja<[Data]>([])
        let guardando = escenario("guardando", escritor: { datos in
            escritos.valor.append(datos)
            return await withCheckedContinuation { pendienteEscritura.valor = $0 }
        })
        guardando.origen.configurar(desde: "a")
        guardando.origen.vincular(intento: guardando.cuenta.iniciarSesion())
        let limiteEscritura = Date().addingTimeInterval(5)
        while guardando.navegador.valor == nil && Date() < limiteEscritura { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard let url = guardando.navegador.valor,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let redireccion = items.first(where: { $0.name == "redirect_uri" })?.value,
              let estado = items.first(where: { $0.name == "state" })?.value,
              let destino = URL(string: "\(redireccion)/?code=muestra&state=\(estado)") else {
            preconditionFailure("el inicio de sesión simulado debe abrir la autorización")
        }
        URLSession.shared.dataTask(with: destino).resume()
        while pendienteEscritura.valor == nil && Date() < limiteEscritura { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(pendienteEscritura.valor != nil && guardando.cuenta.escribiendoLlavero)
        let desenlacePrevio = guardando.cuenta.desenlace
        guardando.cuenta.cancelarInicio()
        precondition(guardando.cuenta.desenlace == desenlacePrevio, "la cancelación espera a la escritura")
        pendienteEscritura.valor?.resume(returning: true)
        pendienteEscritura.valor = nil
        // Otra pulsación mientras se restaura la cuenta anterior.
        while pendienteEscritura.valor == nil && Date() < limiteEscritura { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(escritos.valor.count == 2)
        guardando.cuenta.cancelarInicio()
        precondition(guardando.cuenta.desenlace == desenlacePrevio, "la reversión termina antes de anunciar la cancelación")
        pendienteEscritura.valor?.resume(returning: true)
        while guardando.cuenta.desenlace == desenlacePrevio && Date() < limiteEscritura {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(guardando.cuenta.desenlace?.resultado == .cancelado && escritos.valor.count == 2
                     && escritos.valor.last.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["tokenRenovacion"] == nil
                     && guardando.cuenta.correo == nil,
                     "cancelar durante la escritura restaura la cuenta anterior")
        precondition(guardando.preferencias.ajustes.correo.isEmpty && guardando.paginas.last == .conexion("a"))

        // Volver sin activar y autorizar después: el resultado tardío no activa nada.
        let abandonada = escenario("abandonada")
        abandonada.origen.configurar(desde: "a")
        abandonada.origen.vincular(intento: abandonada.cuenta.iniciarSesion())
        abandonada.origen.volver(activarLectura: false)
        responder(abandonada, "code=muestra")
        precondition(abandonada.preferencias.ajustes.correo.isEmpty && abandonada.paginas == [.cuentaGoogle, .conexion("a")])

        // No se puede guardar la lectura: sigue en la cuenta con «Reintentar».
        let bloqueada = escenario("bloqueada")
        let futuro = carpeta.appendingPathComponent("futuro.json")
        try? Data(#"{"version":\#(AjustesApp.versionActual + 1),"correo":{}}"#.utf8).write(to: futuro)
        let soloLectura = Preferencias(url: futuro)
        precondition(soloLectura.soloLectura != nil)
        bloqueada.origen.preferencias = { soloLectura }
        bloqueada.origen.configurar(desde: "a")
        bloqueada.origen.vincular(intento: bloqueada.cuenta.iniciarSesion())
        responder(bloqueada, "code=muestra")
        precondition(bloqueada.origen.perfilID == "a" && bloqueada.origen.errorRetorno != nil
                     && bloqueada.paginas == [.cuentaGoogle], "un fallo al activar la lectura se explica")
        bloqueada.origen.volver(activarLectura: true, preferencias: bloqueada.preferencias)
        precondition(bloqueada.origen.perfilID == nil && bloqueada.paginas.last == .conexion("a")
                     && bloqueada.preferencias.ajustes.correo["a"] == .fortinet, "el reintento activa la lectura")
    }

    /// `nuvex conectar` solo informa éxito, y solo avisa, con una observación
    /// vigente del túnel en el momento de responder.
    private static func comprobarConectarRemoto() {
        let perfil = VPNProfile(id: "conectar-muestra", name: "Muestra", server: "vpn.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: perfil.id, name: perfil.name, connected: conectada, pid: conectada ? 9 : 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        enum Nueva { case valida, fallida, pendiente, caida, sinTunel, cancelando }
        /// Conecta y, en la primera espera, observa el túnel y cambia la red
        /// antes de que Terminal reciba la respuesta. `nueva`: qué hace la
        /// consulta posterior, que llega en la tercera espera.
        func recorrido(cambioDeRed: Bool, nueva: Nueva) -> (Mensaje, avisos: Int, tic: Int) {
            let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { false }, notificarDesconexion: { _, _ in })
            modelo.esMuestra = true
            modelo.confirmarConfiguracionDeMuestra()
            modelo.profiles = [perfil]
            modelo.passwordStatuses[perfil.id] = .saved
            modelo.usarVinculosDeMuestra([perfil.id: IdentidadCredencial(perfil)])
            modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(false)]))
            modelo.conectar(estado(false))
            precondition(modelo.conexionEnCurso(perfil.id), "el intento de muestra debe quedar en curso")
            let control = ControlRemoto(modelo: modelo)
            var ahora = Date(timeIntervalSince1970: 0)
            var tic = 0
            control.reloj = { ahora }
            control.dormir = { duracion in
                ahora = ahora.addingTimeInterval(Double(duracion.components.seconds)
                                                 + Double(duracion.components.attoseconds) / 1e18)
                tic += 1
                if tic == 1, nueva == .cancelando { modelo.marcarCancelacionEnCurso(perfil.id) }
                if tic == 1, nueva != .sinTunel {
                    modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
                    if cambioDeRed { modelo.marcarReconciliacionPendiente() }
                }
                if cambioDeRed, nueva == .caida, tic == 2 || tic == 3 {
                    modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(false)]))
                }
                if tic == 3, cambioDeRed {
                    switch nueva {
                    case .valida: modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
                    case .fallida: modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .failure(.respuestaNoValida("muestra")))
                    case .pendiente, .caida, .sinTunel, .cancelando: break
                    }
                }
            }
            var avisos = 0
            var respuesta: Mensaje?
            Task { @MainActor in
                respuesta = await control.esperarConexion(estado(false), segundos: 10, enviar: { _ in }) { avisos += 1 }
            }
            while respuesta == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            return (respuesta!, avisos, tic)
        }
        func conectada(_ m: Mensaje) -> Bool { m.conexiones?.first?.estado == .conectada }

        // Éxito normal: túnel observado con una consulta vigente.
        let normal = recorrido(cambioDeRed: false, nueva: .valida)
        precondition(normal.0.ok && normal.0.motivo == .conectada && conectada(normal.0)
                     && normal.avisos == 1 && normal.tic == 1)

        // Red cambiada antes de responder; la consulta nueva confirma después.
        let confirmada = recorrido(cambioDeRed: true, nueva: .valida)
        precondition(confirmada.0.ok && conectada(confirmada.0) && confirmada.avisos == 1 && confirmada.tic == 3,
                     "solo la consulta posterior al cambio de red permite informar éxito")

        // La consulta nueva falla: al vencer, estado sin confirmar y sin aviso.
        let fallida = recorrido(cambioDeRed: true, nueva: .fallida)
        precondition(!fallida.0.ok && fallida.0.motivo == .estadoNoConfirmado && !conectada(fallida.0)
                     && fallida.avisos == 0, "un sondeo fallido no confirma la conexión")

        // La consulta nueva no llega: al vencer, tampoco se informa éxito.
        let pendiente = recorrido(cambioDeRed: true, nueva: .pendiente)
        precondition(!pendiente.0.ok && pendiente.0.motivo == .estadoNoConfirmado && !conectada(pendiente.0)
                     && pendiente.avisos == 0, "un estado invalidado por la red no produce éxito")

        let caida = recorrido(cambioDeRed: true, nueva: .caida)
        precondition(!caida.0.ok && caida.0.motivo == .desconectada && caida.0.estado == .caida
                     && caida.0.conexiones?.first?.estado == .caida && caida.avisos == 0 && caida.tic == 3
                     && caida.0.detalle?.contains("sigue intentándolo") != true,
                     "dos consultas vigentes sin túnel informan la caída sin esperar al límite ni anunciar éxito")

        // Se pidió cancelar y un sondeo ve el túnel antes de que acabe la
        // detención: nunca es un éxito ni produce aviso.
        let cancelando = recorrido(cambioDeRed: false, nueva: .cancelando)
        precondition(!cancelando.0.ok && cancelando.avisos == 0 && !conectada(cancelando.0),
                     "una cancelación en curso no puede responder «conectada»")

        let enCurso = recorrido(cambioDeRed: false, nueva: .sinTunel)
        precondition(!enCurso.0.ok && enCurso.0.motivo == .tiempoAgotado && enCurso.0.estado == .conectando
                     && enCurso.avisos == 0, "un intento que sigue en curso conserva el resultado de espera")
    }

    private static func comprobarEsperaDeControlRemoto() {
        let perfil = VPNProfile(id: "control-muestra", name: "Muestra", server: "vpn.example.invalid:443",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: perfil.id, name: perfil.name, connected: conectada, pid: conectada ? 9 : 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { false }, notificarDesconexion: { _, _ in })
        modelo.esMuestra = true
        modelo.confirmarConfiguracionDeMuestra()
        modelo.profiles = [perfil]
        modelo.passwordStatuses[perfil.id] = .saved
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        let control = ControlRemoto(modelo: modelo)
        var ahora = Date(timeIntervalSince1970: 0)
        control.reloj = { ahora }
        /// En cada espera avanza el reloj y el «motor» puede responder.
        func preguntar(_ motor: @escaping @MainActor (Int) -> Void) -> Mensaje {
            var tic = 0
            control.dormir = { duracion in
                ahora = ahora.addingTimeInterval(Double(duracion.components.attoseconds) / 1e18
                                                 + Double(duracion.components.seconds))
                tic += 1
                motor(tic)
            }
            var respuesta: Mensaje?
            Task { @MainActor in respuesta = await control.estado() }
            while respuesta == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            return respuesta!
        }
        func conectada(_ mensaje: Mensaje) -> Bool { mensaje.conexiones?.first?.estado == .conectada }

        // 1. Consulta vencida: el motor no responde. Con un estado previo
        //    conectado, no se informa «conectada».
        let vencida = preguntar { _ in }
        precondition(vencida.motivo == .estadoNoConfirmado && !conectada(vencida) && ahora.timeIntervalSince1970 >= 8,
                     "sin respuesta a tiempo, el estado anterior no se presenta como actual")

        // 2. Respuesta obsoleta: la consulta en curso al llegar la petición
        //    termina tras un cambio de red; no satisface a Terminal.
        let enCurso = modelo.comenzarConsulta()!
        let obsoleta = preguntar { tic in
            if tic == 1 {
                modelo.marcarReconciliacionPendiente()
                modelo.aplicarRespuesta(enCurso, .success([estado(true)]))
            }
        }
        precondition(obsoleta.motivo == .estadoNoConfirmado && !conectada(obsoleta),
                     "una respuesta obsoleta no confirma el estado para Terminal")

        // 3. Confirmación válida posterior: una consulta nueva responde a tiempo.
        let valida = preguntar { tic in
            if tic == 3 { modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)])) }
        }
        precondition(valida.ok && conectada(valida), "una respuesta vigente sí confirma la conexión")

        // 3b. Respuesta válida invalidada antes de consumirse: la red cambia
        //     mientras Terminal espera y ninguna consulta nueva responde.
        let invalidada = preguntar { tic in
            if tic == 1 {
                modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
                modelo.marcarReconciliacionPendiente()
            }
        }
        precondition(invalidada.motivo == .estadoNoConfirmado && !conectada(invalidada),
                     "un cambio de red posterior a la respuesta la invalida para Terminal")
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        precondition(!modelo.reconciliando)

        // 4. Desconexión pendiente con el túnel ya detenido: no se informa «conectada».
        modelo.marcarDesconectandoDeMuestra(perfil.id, true)
        let deteniendo = preguntar { tic in
            if tic == 1 { modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(false)])) }
        }
        precondition(deteniendo.ok && deteniendo.conexiones?.first?.estado == .desconectada)
        modelo.marcarDesconectandoDeMuestra(perfil.id, false)

        // 5. Terminal espera una conexión mientras se desconecta en la Mac: el
        //    túnel aún activo no es un éxito de su solicitud.
        modelo.aplicarRespuesta(modelo.comenzarConsulta()!, .success([estado(true)]))
        modelo.marcarDesconectandoDeMuestra(perfil.id, true)
        control.dormir = { _ in ahora = ahora.addingTimeInterval(0.3) }
        var espera: Mensaje?
        Task { @MainActor in
            espera = await control.esperarConexion(estado(true), segundos: 5, enviar: { _ in }, alConectar: {})
        }
        while espera == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        precondition(espera?.ok == false && espera?.motivo == .operacionEnCurso,
                     "mientras se desconecta, Terminal no recibe «conectada»")
        modelo.marcarDesconectandoDeMuestra(perfil.id, false)
    }

    /// Una contraseña escrita para otro servidor no se usa al conectar ni al
    /// recuperar, y el panel ofrece escribirla.
    private static func comprobarCredencialDeOtroDestino() {
        let perfil = VPNProfile(id: "credencial-muestra", name: "Muestra", server: "vpn.nueva.example.invalid",
            username: "persona", trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        let vpn = VPNStatus(id: perfil.id, name: perfil.name, connected: false, pid: 0, ip: "", iface: "",
                            networks: [], enabled: true, configured: true, helperReady: true)
        let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { true }, notificarDesconexion: { _, _ in })
        modelo.esMuestra = true
        modelo.confirmarConfiguracionDeMuestra()
        modelo.profiles = [perfil]
        modelo.vpns = [vpn]
        modelo.passwordStatuses[perfil.id] = .saved
        modelo.usarVinculosDeMuestra([perfil.id: IdentidadCredencial(servidor: "vpn.anterior.example.invalid", usuario: "persona")])
        precondition(!modelo.credencialVigente(perfil.id))
        precondition(modelo.estadoEfectivo(vpn) == .credencialDeOtroDestino)
        modelo.conectar(vpn)
        precondition(!modelo.conexionEnCurso(perfil.id) && modelo.estado(id: perfil.id) == .error(.credencialDeOtroDestino),
                     "no se envía la contraseña guardada a otro servidor")
        modelo.descartarAviso(perfil.id)
        modelo.simularCaida(perfil.id)
        modelo.actualizarDisponibilidadRed(true)
        modelo.procesarTransiciones([vpn])
        precondition(modelo.recuperando.isEmpty, "la recuperación tampoco usa una contraseña de otro destino")
        modelo.usarVinculosDeMuestra([perfil.id: IdentidadCredencial(servidor: "https://VPN.nueva.example.invalid:443/", usuario: "persona")])
        precondition(modelo.credencialVigente(perfil.id), "una forma equivalente del servidor conserva la contraseña")
    }

    private static func comprobarReconciliacionLlavero() {
        let defaults = EntornoNuvex.preferenciasDePrueba("NuvexVerificacionLlavero.\(UUID().uuidString)")
        defaults.set(true, forKey: ChequeoActualizacion.claveLlaveroPendiente)
        let migracion = Migraciones.Resultado(versionNueva: false, anterior: nil, copia: nil)
        let chequeo = ChequeoActualizacion(migracion: migracion, defaults: defaults)
        let perfiles = ["uno", "dos"].map {
            VPNProfile(id: $0, name: "Muestra", server: "vpn.example.invalid:443", username: "persona",
                trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
        }
        chequeo.confirmarAccesosLlavero(perfiles: [], accesos: [:], configuracionCargada: false)
        precondition(chequeo.llaveroPendiente, "una carga pendiente no equivale a no tener contraseñas")
        chequeo.confirmarAccesosLlavero(perfiles: perfiles,
            accesos: ["uno": .disponible], configuracionCargada: true)
        precondition(chequeo.llaveroPendiente, "comprobar solo una entrada no acredita todas")
        chequeo.confirmarAccesosLlavero(perfiles: perfiles,
            accesos: ["uno": .disponible, "dos": .requiereInteraccion], configuracionCargada: true)
        precondition(chequeo.llaveroPendiente)
        chequeo.confirmarAccesosLlavero(perfiles: perfiles,
            accesos: ["uno": .disponible, "dos": .disponible], configuracionCargada: true)
        precondition(!chequeo.llaveroPendiente && !defaults.bool(forKey: ChequeoActualizacion.claveLlaveroPendiente))
        let recargado = ChequeoActualizacion(migracion: migracion, defaults: defaults)
        precondition(!recargado.llaveroPendiente, "el diagnóstico no debe reponer el aviso ya resuelto")
    }

    private static func comprobarUsoCorreoEnModelo() {
        let id = "correo-muestra"
        let mensaje = MensajeCodigoGmail(id: "abc123", sesion: UUID())
        func estado(_ conectada: Bool) -> VPNStatus {
            VPNStatus(id: id, name: "Muestra", connected: conectada, pid: 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: true)
        }
        for seAdelantaList in [false, true] {
            for desaparece in [false, true] {
                let modelo = VPNModel(sinArrancar: ())
                modelo.esMuestra = true
                let inicio = Date()
                modelo.inicioConexion[id] = inicio
                modelo.estados[id] = .conectando
                let uso = modelo.prepararUsoCorreo(para: id) { _ in
                    preconditionFailure("una caída o un perfil ausente no autoriza trasladar el mensaje anterior")
                }
                uso.registrarEntrega(mensaje)
                if seAdelantaList {
                    modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [:])
                    precondition(modelo.inicioConexion[id] == nil)
                }
                modelo.finalizarIntentoConexion(estado(false), inicioIntento: inicio, resultado: .success(()), usoCorreo: uso)
                let consulta = uso.consultaPendiente!
                modelo.aplicarEstadosConsultados(desaparece ? [] : [estado(false)], consultasCorreo: [id: consulta])
                precondition(uso.consultaPendiente == nil, "la caída debe invalidar incluso la rama donde list llegó primero")
                modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [id: consulta])
            }
        }

        let modelo = VPNModel(sinArrancar: ())
        modelo.esMuestra = true
        var trasladados = 0
        let anterior = modelo.prepararUsoCorreo(para: id) { _ in preconditionFailure("intento reemplazado") }
        anterior.registrarEntrega(mensaje)
        anterior.confirmarProceso()
        let consultaAnterior = anterior.consultaPendiente!
        let actual = modelo.prepararUsoCorreo(para: id) { _ in trasladados += 1 }
        actual.registrarEntrega(mensaje)
        actual.confirmarProceso()
        modelo.estados[id] = .conectando
        modelo.aplicarEstadosConsultados([estado(false)], consultasCorreo: [id: consultaAnterior])
        precondition(actual.consultaPendiente != nil, "una respuesta negativa de otro intento no cancela el actual")
        let consultaActual = actual.consultaPendiente!
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [id: consultaActual])
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [id: consultaActual])
        precondition(trasladados == 1)

        let cancelado = modelo.prepararUsoCorreo(para: id) { _ in preconditionFailure("intento cancelado") }
        cancelado.registrarEntrega(mensaje)
        cancelado.confirmarProceso()
        let consultaCancelada = cancelado.consultaPendiente!
        modelo.inicioConexion[id] = Date()
        modelo.estados[id] = .conectando
        let acumulado = Acumulador()
        IntentosConexion.preparar(id)
        IntentosConexion.registrar(id, proceso: nil, acumulado: acumulado)
        modelo.cancelarConexion(id)
        IntentosConexion.retirar(id, acumulado: acumulado)
        modelo.aplicarEstadosConsultados([estado(true)], consultasCorreo: [id: consultaCancelada])
        precondition(cancelado.consultaPendiente == nil)
    }

    private static func comprobarCancelacionDeRecuperacion(_ muestra: VPNModel) {
        let modelo = VPNModel(sinArrancar: (), permiteRecuperacion: { true })
        modelo.esMuestra = true
        modelo.confirmarConfiguracionDeMuestra()
        let perfil = muestra.profiles.first { $0.id == "prepa" }!
        modelo.profiles = [perfil]
        modelo.vpns = muestra.vpns.filter { $0.id == perfil.id }
        modelo.passwordStatuses[perfil.id] = .saved
        modelo.simularCaida(perfil.id)
        modelo.actualizarDisponibilidadRed(true)
        precondition(modelo.recuperando.isEmpty,
                     "al volver la red se reconcilia el estado antes de programar una recuperación")
        modelo.procesarTransiciones(modelo.vpns)
        precondition(modelo.recuperando.contains(perfil.id))
        precondition(modelo.conexionEnCurso(perfil.id),
                     "Terminal debe detectar la espera automática como operación cancelable")
        modelo.cancelarConexion(perfil.id)
        precondition(!modelo.conexionEnCurso(perfil.id) && !modelo.ocupado)
        precondition(modelo.canceladas.contains(perfil.id) && modelo.desconexiones[perfil.id] == nil)
        modelo.actualizarDisponibilidadRed(false)
        modelo.actualizarDisponibilidadRed(true)
        precondition(modelo.recuperando.isEmpty,
                     "recuperar la red no debe reconectar después de una cancelación explícita")
    }

    /// Una cancelación cuya detención no se confirmó nunca se oculta: con el
    /// túnel caído queda en la fila; con el túnel activo, en el aviso general y
    /// para la solicitud remota que esperaba ese intento.
    private static func comprobarCancelacionSinConfirmar() {
        let sinConfirmar = ErrorVPN(mensaje: Fallo.cancelacionSinConfirmar.detalle, fallo: .cancelacionSinConfirmar)
        func json(_ conectada: Bool) -> String {
            #"[{"id":"oficina","name":"Oficina","connected":\#(conectada),"pid":\#(conectada ? 42 : 0),"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true}]"#
        }
        for conectada in [false, true] {
            for obsoleto in [false, true] {
                let modelo = VPNModel(muestra: ())
                let vpn = try! JSONDecoder().decode([VPNStatus].self, from: Data(json(conectada).utf8))[0]
                modelo.vpns = [vpn]
                let inicio = Date()
                modelo.inicioConexion[vpn.id] = obsoleto ? nil : inicio
                modelo.estados[vpn.id] = .conectando
                let uso = modelo.prepararUsoCorreo(para: vpn.id) { _ in preconditionFailure("intento cancelado") }
                modelo.finalizarIntentoConexion(vpn, inicioIntento: inicio, resultado: .failure(sinConfirmar),
                                                usoCorreo: uso, automaticamente: true)
                precondition(modelo.cancelacionesSinConfirmar.contains(vpn.id),
                             "la cancelación sin confirmar se registra también si el intento quedó obsoleto")
                precondition(modelo.ultimoError?.contains(Fallo.cancelacionSinConfirmar.titulo) == true)
                precondition(!modelo.canceladas.contains(vpn.id), "no se anuncia como cancelada")
                precondition(modelo.inicioConexion[vpn.id] == nil && !modelo.conexionEnCurso(vpn.id))
                if conectada {
                    precondition(modelo.estado(vpn) == .conectada, "la fila muestra el estado real del túnel")
                } else {
                    precondition(modelo.estado(vpn) == .error(.cancelacionSinConfirmar))
                }
            }
        }
        // El resultado tardío del intento no resuelve una detención aparte
        // que sigue en marcha; sin ella, sí.
        for conDetencion in [true, false] {
            let modelo = VPNModel(muestra: ())
            let vpn = try! JSONDecoder().decode([VPNStatus].self, from: Data(json(true).utf8))[0]
            modelo.vpns = [vpn]
            let inicio = Date()
            modelo.inicioConexion[vpn.id] = inicio
            modelo.estados[vpn.id] = .conectando
            let uso = modelo.prepararUsoCorreo(para: vpn.id) { _ in }
            modelo.marcarCancelacionEnCurso(vpn.id, conDetencion: conDetencion)
            modelo.finalizarIntentoConexion(vpn, inicioIntento: inicio, resultado: .success(()), usoCorreo: uso)
            precondition(modelo.cancelando.contains(vpn.id) == conDetencion,
                         "solo el resultado de su propio stop resuelve la cancelación")
        }

        // Una desconexión confirmada después retira el aviso pendiente.
        let modelo = VPNModel(muestra: ())
        modelo.vpns = try! JSONDecoder().decode([VPNStatus].self, from: Data(json(true).utf8))
        modelo.registrarCancelacionSinConfirmar("oficina")
        precondition(modelo.aplicarDesconexionConfirmada("oficina", consulta: .init(salida: json(false), error: "", codigo: 0)))
        precondition(modelo.cancelacionesSinConfirmar.isEmpty)
    }

    /// Tras una cancelación sin confirmar, consultar el túnel resuelve la
    /// fila: sin túnel vuelve a «Desconectada»; con túnel, se ve conectada
    /// para desconectarla. Una consulta fallida deja «Comprobar».
    private static func comprobarEstadoDudoso() {
        func json(_ conectada: Bool) -> String {
            #"[{"id":"oficina","name":"Oficina","connected":\#(conectada),"pid":\#(conectada ? 42 : 0),"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true}]"#
        }
        func modelo() -> VPNModel {
            let modelo = VPNModel(muestra: ())
            modelo.vpns = try! JSONDecoder().decode([VPNStatus].self, from: Data(json(false).utf8))
            modelo.registrarCancelacionSinConfirmar("oficina")
            precondition(modelo.estadoEfectivo(modelo.vpns[0]).accion == .comprobar, "no se ofrece «Descartar»")
            return modelo
        }
        let detenida = modelo()
        precondition(detenida.resolverEstadoDudoso("oficina", consulta: .init(salida: json(false), error: "", codigo: 0)))
        precondition(detenida.estado(detenida.vpns[0]) == .desconectada && detenida.ultimoError == nil
                     && detenida.cancelacionesSinConfirmar.isEmpty)
        precondition(detenida.canceladas.contains("oficina"), "Terminal recibe la cancelación confirmada")
        let anterior = modelo()
        precondition(!anterior.resolverEstadoDudoso("oficina", consulta: .init(salida: json(false), error: "", codigo: 0), intento: 7),
                     "la consulta de otro intento no resuelve este fallo")
        precondition(anterior.estadoEfectivo(anterior.vpns[0]).accion == .comprobar)
        let activa = modelo()
        precondition(activa.resolverEstadoDudoso("oficina", consulta: .init(salida: json(true), error: "", codigo: 0)))
        precondition(activa.estado(activa.vpns[0]) == .conectada && activa.estadoEfectivo(activa.vpns[0]).accion == .desconectar,
                     "con el túnel activo se ofrece Desconectar")
        precondition(activa.cancelacionesSinConfirmar.contains("oficina"), "Terminal sigue sabiendo que no se canceló")
        precondition(activa.ultimoError == nil)
        let sinRespuesta = modelo()
        precondition(!sinRespuesta.resolverEstadoDudoso("oficina", consulta: .init(salida: "", error: "fallo", codigo: 1)))
        precondition(sinRespuesta.estadoEfectivo(sinRespuesta.vpns[0]).accion == .comprobar, "sigue en duda")
        precondition(!sinRespuesta.resolverEstadoDudoso("oficina", consulta: nil))
    }

    /// El aviso general lleva la acción que lo resuelve; otro error la retira.
    private static func comprobarAvisoConAccion() {
        let modelo = VPNModel(muestra: ())
        modelo.avisar("No se pudo instalar el ayudante.", accion: .prepararAyudante)
        precondition(modelo.accionAviso == .prepararAyudante)
        modelo.ultimoError = "Otro problema."
        precondition(modelo.accionAviso == nil, "un error nuevo no hereda la acción anterior")
        modelo.avisar("x", accion: .comprobarEstado)
        modelo.ultimoError = nil
        precondition(modelo.accionAviso == nil)
    }

    /// Solo un enlace a un paquete de Nuvex es de Nuvex; el reemplazo es atómico.
    private static func comprobarComandoNuvex() {
        let archivos = FileManager.default
        let raiz = archivos.temporaryDirectory.appendingPathComponent("nuvex-comando-\(UUID().uuidString)")
        defer { try? archivos.removeItem(at: raiz) }
        func paquete(_ nombre: String, identificador: String) -> String {
            let contenido = raiz.appendingPathComponent("\(nombre).app/Contents")
            let bin = contenido.appendingPathComponent("Resources/bin")
            try! archivos.createDirectory(at: bin, withIntermediateDirectories: true)
            let plist = ["CFBundleIdentifier": identificador, "CFBundlePackageType": "APPL"]
            try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: contenido.appendingPathComponent("Info.plist"))
            let ejecutable = bin.appendingPathComponent("nuvex")
            try! Data("#!/bin/sh\n".utf8).write(to: ejecutable)
            try! archivos.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ejecutable.path)
            return ejecutable.path
        }
        let id = EntornoNuvex.identificadorPublicado
        let esta = paquete("Nuvex", identificador: id)
        let otra = paquete("Nuvex Desarrollo", identificador: id)
        let ajena = paquete("Otra", identificador: "com.ejemplo.otra")
        typealias I = IntegracionAsistentes
        precondition(I.clasificarDestino(esta, incluido: esta, identificador: id) == .instalado)
        precondition(I.clasificarDestino(otra, incluido: esta, identificador: id) == .otraCopia(otra))
        precondition(I.clasificarDestino(ajena, incluido: esta, identificador: id) == .ajeno,
                     "un paquete de otra app no es una copia de Nuvex aunque tenga bin/nuvex")
        let borrada = raiz.appendingPathComponent("Nuvex Vieja.app/Contents/Resources/bin/nuvex").path
        precondition(I.clasificarDestino(borrada, incluido: esta, identificador: id) == .huerfano(borrada))
        let borradaAjena = raiz.appendingPathComponent("Otra Vieja.app/Contents/Resources/bin/nuvex").path
        precondition(I.clasificarDestino(borradaAjena, incluido: esta, identificador: id) == .ajeno)
        precondition(I.clasificarDestino("/usr/local/bin/nuvex", incluido: esta, identificador: id) == .ajeno)
        precondition(I.clasificarDestino("Nuvex.app/Contents/Resources/bin/nuvex", incluido: esta, identificador: id) == .ajeno,
                     "un destino relativo no se reemplaza")
        // Reemplazo atómico: el enlace existe antes y después, sin restos.
        let carpeta = raiz.appendingPathComponent("bin")
        let enlace = carpeta.appendingPathComponent("nuvex")
        try! I.enlazar(enlace, a: URL(fileURLWithPath: otra), reemplazando: nil)
        precondition(try! archivos.destinationOfSymbolicLink(atPath: enlace.path) == otra)
        precondition((try? I.enlazar(enlace, a: URL(fileURLWithPath: esta), reemplazando: nil)) == nil,
                     "crear un comando ausente no pisa lo que apareció entretanto")
        precondition((try? I.enlazar(enlace, a: URL(fileURLWithPath: esta), reemplazando: ajena)) == nil,
                     "si el enlace cambió desde que se identificó, no se sustituye")
        precondition(try! archivos.destinationOfSymbolicLink(atPath: enlace.path) == otra)
        try! I.enlazar(enlace, a: URL(fileURLWithPath: esta), reemplazando: otra)
        precondition(try! archivos.destinationOfSymbolicLink(atPath: enlace.path) == esta)
        precondition(try! archivos.contentsOfDirectory(atPath: carpeta.path) == ["nuvex"], "no quedan enlaces temporales")
    }

    /// Las operaciones viven en extensiones de `VPNModel` (VPNModel+*.swift),
    /// pero el estado sigue publicado por el modelo: cada cambio hecho por
    /// ellas avisa a las vistas que lo observan.
    private static func comprobarObservacionDelModelo() {
        let m = VPNModel(muestra: ())
        var avisos = 0
        let suscripcion = m.objectWillChange.sink { avisos += 1 }
        func avisa(_ motivo: String, _ cambio: () -> Void) {
            let antes = avisos
            cambio()
            precondition(avisos > antes, "las vistas se enteran: \(motivo)")
        }
        avisa("aviso general") { m.avisar("Prueba", accion: .comprobarEstado) }
        precondition(m.accionAviso == .comprobarEstado, "el aviso conserva su acción")
        avisa("desconexión en curso") { m.marcarDesconectandoDeMuestra("oficina", true) }
        precondition(m.desconectando.contains("oficina"))
        avisa("desconexión atascada") { m.marcarDesconexionAtascadaDeMuestra("oficina") }
        avisa("caída") { m.simularCaida("prepa") }
        avisa("consulta fallida") { m.simularSinComprobar(desde: Date()) }
        avisa("caídas vistas") { m.marcarCaidasVistas() }
        avisa("aviso descartado") { m.descartarAviso("norte") }
        precondition(m.estados["norte"] == nil, "descartar retira el error de la fila")
        suscripcion.cancel()
    }

    /// Lo que el modelo le dice al icono: caídas vistas y caducadas, plazo
    /// de «sin comprobar», desconexión atascada con su reintento, bloqueos y
    /// quién conectó o desconectó.
    private static func comprobarIconoDelModelo() {
        func estado(_ id: String, conectada: Bool = false, ayudante: Bool = true) -> VPNStatus {
            VPNStatus(id: id, name: id.capitalized, connected: conectada, pid: conectada ? 1 : 0, ip: "", iface: "",
                      networks: [], enabled: true, configured: true, helperReady: ayudante)
        }
        let cuenta = CuentaGoogle.shared
        func icono(_ m: VPNModel, permiso: Bool = false, ahora: Date = Date()) -> IconoBarra.Estado {
            IconoBarra.estado(m.entradaIcono(ahora: ahora, requierePermiso: permiso, cuenta: cuenta))
        }
        let m = VPNModel(muestra: ())
        // La muestra trae una caída de «Laboratorio» a las 10:31 de hoy: sin
        // retirarla, el resultado dependería de la hora a la que se ejecuta.
        m.descartarAviso("lab")
        m.vpns = [estado("a", conectada: true), estado("b")]
        m.estados = [:]
        precondition(icono(m) == .conectado, "una conectada: núcleo verde")
        precondition(icono(m, permiso: true) == .init(nucleo: .verde, esquina: .atencion),
                     "macOS espera tu permiso: «!» sin perder el verde")

        // Avisos que se calman: abrir el panel cuenta como visto.
        let hace = Date().addingTimeInterval(-600)
        m.simularCaida("b", fecha: hace)
        precondition(icono(m).esquina == .atencion, "una caída sin ver avisa")
        m.marcarCaidasVistas()
        precondition(icono(m) == .conectado, "la caída vista no avisa")
        precondition(m.estadoEfectivo(m.vpns[1]).accion == .reconectar, "la fila conserva Reconectar")
        m.simularCaida("b", fecha: Date())
        precondition(icono(m).esquina == .atencion, "una caída nueva vuelve a avisar")
        precondition(!m.caidas.haySinVer(ahora: Date().addingTimeInterval(SeguimientoCaidas.vigencia + 1)),
                     "a las 12 horas la caída deja de avisar")
        m.descartarAviso("b")

        // Sin comprobar no es una caída: «?» el primer minuto, «!» después.
        m.simularSinComprobar(desde: Date())
        precondition(icono(m) == .init(nucleo: .gris, esquina: .duda), "sin comprobar: núcleo gris con «?»")
        precondition(!m.requiereAtencion, "un fallo pasajero no pide atención")
        m.simularSinComprobar(desde: Date().addingTimeInterval(-61))
        precondition(icono(m) == .init(nucleo: .gris, esquina: .atencion), "más de un minuto: «!»")
        m.errorConsulta = nil
        m.falloConsulta = nil
        precondition(m.sinComprobarDesde == nil, "una consulta válida reinicia el plazo")
        m.simularSinComprobar(desde: Date(), ayudante: true)
        precondition(icono(m).esquina == .atencion, "si el ayudante no responde, «!» enseguida")
        m.errorConsulta = nil
        m.falloConsulta = nil

        // Desconexión que no termina: plazo, Reintentar y resultado.
        m.plazoDesconexion = 0.05
        let a = m.vpns[0]
        guard let primero = m.comenzarDesconexion(a) else { preconditionFailure("la desconexión empieza") }
        precondition(m.comenzarDesconexion(a) == nil, "una pulsación duplicada no lanza otra desconexión")
        precondition(icono(m) == .init(nucleo: .gris), "desconectando la última: gris, sin aviso")
        let limite = Date().addingTimeInterval(2)
        while !m.desconexionesAtascadas.contains("a") && Date() < limite {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(m.estadoEfectivo(a) == .desconexionSinConfirmar, "pasado el plazo, la desconexión no está confirmada")
        precondition(m.estadoEfectivo(a).accion == .reintentarDesconexion
                     && m.estadoEfectivo(a).descripcion() == "No se pudo confirmar la desconexión")
        precondition(icono(m) == .init(nucleo: .gris, esquina: .atencion), "atascada: gris con «!»")
        guard let segundo = m.comenzarDesconexion(a) else { preconditionFailure("una atascada admite Reintentar") }
        precondition(segundo == primero + 1 && m.desconexionesAtascadas.isEmpty)
        m.terminarDesconexion(a, intento: primero, resultado: nil, consulta: nil)
        precondition(m.desconectando.contains("a") && m.desconexionesAtascadas.isEmpty,
                     "el fallo del intento anterior no pisa el reintento")
        m.terminarDesconexion(a, intento: segundo, resultado: nil, consulta: nil)
        precondition(m.desconexionesAtascadas.contains("a") && !m.desconectando.contains("a"),
                     "un reintento fallido sigue sin confirmar")
        let detenida = #"[{"id":"a","name":"A","connected":false,"pid":0,"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true},{"id":"b","name":"B","connected":false,"pid":0,"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true}]"#
        guard let tercero = m.comenzarDesconexion(a) else { preconditionFailure("se puede reintentar otra vez") }
        m.terminarDesconexion(a, intento: tercero, resultado: nil, consulta: .init(salida: detenida, error: "", codigo: 0))
        precondition(m.desconexionesAtascadas.isEmpty && !m.desconectando.contains("a")
                     && m.estado(id: "a") == .desconectada, "confirmada, desaparece el aviso")
        precondition(icono(m) == .desconectado)

        // Un resultado tardío de un intento ya resuelto no pisa lo posterior.
        m.vpns = [estado("a", conectada: true), estado("b")]
        m.terminarDesconexion(a, intento: segundo, resultado: nil,
                              consulta: .init(salida: detenida, error: "", codigo: 0))
        precondition(m.vpns[0].connected && m.desconexionesAtascadas.isEmpty,
                     "la confirmación tardía no desconecta una conexión nueva")
        guard let cuarto = m.comenzarDesconexion(m.vpns[0]) else { preconditionFailure("nueva desconexión") }
        precondition(cuarto > tercero, "numeración única: un plazo viejo no reconoce la nueva desconexión")
        // Un sondeo que ve el túnel detenido resuelve la atascada aunque su
        // orden siga en curso, sin contarla como caída.
        m.marcarDesconexionAtascadaDeMuestra("a")
        m.aplicarRespuesta(m.comenzarConsulta()!, .success([estado("a"), estado("b")]))
        precondition(m.desconexionesAtascadas.isEmpty && !m.desconectando.contains("a") && m.desconexiones.isEmpty,
                     "el sondeo confirma la desconexión atascada")
        m.terminarDesconexion(m.vpns[0], intento: cuarto, resultado: nil, consulta: nil)
        precondition(m.desconexionesAtascadas.isEmpty, "el fallo tardío de esa orden ya no cuenta")

        // Quién conectó o desconectó.
        m.vpns = [estado("a", conectada: true), estado("b")]
        m.registrarAutoria("a", .conecto, origen: "Codex")
        let fila = m.estadoEfectivo(m.vpns[0]).descripcion(autoria: m.autorias["a"])
        precondition(fila == "Conectada por Codex", "la fila dice quién la conectó: \(fila)")
        m.registrarAutoria("a", .conecto, origen: "Terminal")
        precondition(m.autorias["a"] == nil, "Terminal es la propia persona: no se anota")
        m.registrarAutoria("b", .desconecto, origen: "Claude Code", fecha: Date().addingTimeInterval(-180))
        let cerrada = m.estadoEfectivo(m.vpns[1]).descripcion(autoria: m.autorias["b"])
        precondition(cerrada == "Desconectada por Claude Code · hace 3 min", "quién la desconectó: \(cerrada)")
        precondition(m.estadoEfectivo(m.vpns[1]).descripcion(ahora: Date().addingTimeInterval(3600),
                                                             autoria: m.autorias["b"]) == "Desconectada",
                     "a la hora vuelve a «Desconectada»")
        precondition(icono(m) == .conectado, "quién desconectó no avisa en el icono")
        _ = m.comenzarDesconexion(m.vpns[0])
        precondition(m.autorias["a"] == nil, "desconectar tú borra quién la conectó")

        // El ayudante sin autorizar es un bloqueo, como en el panel.
        precondition(!m.profiles.isEmpty)
        m.vpns = [estado("a", ayudante: false)]
        precondition(icono(m).esquina == .atencion, "ayudante sin autorizar: «!»")
    }

    private static func comprobarDesconexionConfirmada() {
        let modelo = VPNModel(muestra: ())
        let id = "oficina"
        modelo.inicioConexion[id] = Date()
        modelo.estados[id] = .conectando
        modelo.simularCaida(id)
        let salida = #"[{"id":"oficina","name":"Oficina","connected":false,"pid":0,"ip":"","iface":"","networks":[],"enabled":true,"configured":true,"helperReady":true}]"#
        precondition(!modelo.aplicarDesconexionConfirmada(id, consulta: nil))
        precondition(!modelo.aplicarDesconexionConfirmada(id,
            consulta: .init(salida: salida, error: "", codigo: 1)))
        precondition(!modelo.aplicarDesconexionConfirmada(id,
            consulta: .init(salida: "[]", error: "", codigo: 0)))
        precondition(modelo.vpns.first { $0.id == id }!.connected && modelo.conexionEnCurso(id),
                     "una respuesta fallida no debe declarar cancelado un túnel")
        precondition(modelo.aplicarDesconexionConfirmada(id,
            consulta: .init(salida: salida, error: "", codigo: 0)))
        precondition(modelo.estado(id: id) == .desconectada && !modelo.conexionEnCurso(id))
        precondition(modelo.desconexiones[id] == nil,
                     "una detención confirmada no debe conservar una caída recuperable")
    }

    /// El alta conserva el formulario a la vista mientras conecta; el progreso,
    /// el resultado y sus acciones ocupan la barra inferior. No pulsa Cancelar:
    /// sin un intento real, cancelar pediría al ayudante detener el túnel.
    /// SwiftUI dibuja los textos y botones de la barra sin vistas de AppKit,
    /// así que se comprueban los campos, el indicador y las acciones de teclado.
    private static func comprobarAltaEnCurso() {
        let modelo = VPNModel(muestra: ())
        let borrador = BorradorBienvenida()
        borrador.perfil.server = "alta.example.invalid"
        borrador.perfil.username = "usuario.muestra"
        borrador.perfil.name = "Alta de muestra"
        borrador.paso = .guardada
        let id = borrador.perfil.id
        modelo.estados[id] = .conectando
        var cierres = 0
        let host = NSHostingView(rootView: BienvenidaView(modelo: modelo, borrador: borrador, cerrar: { cierres += 1 }))
        let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
                               styleMask: [.titled, .closable], backing: .buffered, defer: false)
        ventana.isReleasedWhenClosed = false
        ventana.contentView = host
        ventana.makeKeyAndOrderFront(nil)
        defer { ventana.orderOut(nil) }
        /// Espera a que la vista cumpla la condición, con un plazo máximo.
        func esperar(_ condicion: () -> Bool) -> Bool {
            let limite = Date().addingTimeInterval(3)
            while Date() < limite {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                if condicion() { return true }
            }
            return false
        }
        /// El campo del servidor, solo si se ve dentro de la ventana.
        func servidor() -> NSTextField? {
            descendientes(host).compactMap { $0 as? NSTextField }.first {
                $0.stringValue == "alta.example.invalid" && !$0.isHiddenOrHasHiddenAncestor
                    && host.visibleRect.intersects($0.convert($0.bounds, to: host))
            }
        }
        func progreso() -> Bool {
            descendientes(host).contains { $0 is NSProgressIndicator && !$0.isHiddenOrHasHiddenAncestor }
        }
        func pulsar(_ caracter: String, codigo: UInt16) {
            let evento = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: ventana.windowNumber, context: nil, characters: caracter,
                charactersIgnoringModifiers: caracter, isARepeat: false, keyCode: codigo)!
            _ = ventana.performKeyEquivalent(with: evento)
        }

        precondition(esperar { servidor()?.isEnabled == false && progreso() },
                     "el formulario debe seguir a la vista, desactivado, con el progreso en la barra")

        modelo.estados[id] = .error(Fallo(titulo: "Revisa el servidor", detalle: "El servidor no respondió.",
                                          accion: .ajustes("Revisar datos")))
        precondition(esperar { servidor()?.isEnabled == false && !progreso() },
                     "un error mantiene los datos a la vista y retira el progreso")
        pulsar("\r", codigo: 36)
        // El foco no se comprueba: esta ventana de prueba no llega a ser la activa.
        precondition(esperar { borrador.paso == .formulario && servidor()?.isEnabled == true },
                     "Retorno debe volver a los datos, ya editables")

        borrador.paso = .guardada
        modelo.estados[id] = .conectada
        precondition(esperar { servidor() == nil }, "una conexión confirmada conserva su pantalla de confirmación")
        pulsar("\r", codigo: 36)
        precondition(esperar { cierres == 1 }, "Retorno debe cerrar la confirmación")
        print("Alta: formulario visible al conectar, error con Revisar datos y confirmación comprobados con eventos locales")
    }

    /// El título de un desplegable lo abre y lo cierra, no solo la flecha.
    /// La tarjeta del certificado: confiar usa la huella mostrada, y «Usar
    /// esta huella» solo actúa si la de la organización coincide.
    private static func comprobarTarjetaCertificado() {
        let huella = String(repeating: "7f3a91c2", count: 8)
        let ficha = FichaCertificado(tipo: .propio, explicacion: "Es el certificado de fábrica de FortiGate.",
                                     emitidoPor: "Fortinet (certificado de fábrica)", validoHasta: "enero de 2056",
                                     huella: huella)
        func pulsar(_ titulo: String, inicial: String?) -> (confiadas: [String], boton: NSRect) {
            var confiadas: [String] = []
            let host = NSHostingView(rootView: Form {
                Section {
                    TarjetaCertificado(ficha: ficha, alConfiar: { confiadas.append($0) },
                                       huellaOrganizacionInicial: inicial)
                }
            }.formularioNuvex())
            let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
            ventana.isReleasedWhenClosed = false
            ventana.contentView = host
            ventana.makeKeyAndOrderFront(nil)
            defer { ventana.orderOut(nil) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            // El botón de la tarjeta, el control más alto bajo su texto (los
            // detalles van debajo): se pulsa con eventos locales en su centro,
            // como lo haría el ratón. Se busca por su anillo de foco, que
            // existe aunque esté desactivado.
            let botones = descendientes(host)
                .filter { String(describing: type(of: $0)) == "_FocusRingView" }
                .map { $0.convert($0.bounds, to: nil) }
                .filter { $0.height >= 18 && $0.height <= 34 && $0.width < host.bounds.width * 0.6 }
            guard let marco = botones.max(by: { $0.minY < $1.minY }) else {
                preconditionFailure("la tarjeta debe mostrar «\(titulo)»")
            }
            let punto = NSPoint(x: marco.midX, y: marco.midY)
            for tipo in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let evento = NSEvent.mouseEvent(with: tipo, location: punto, modifierFlags: [], timestamp: 0,
                                                windowNumber: ventana.windowNumber, context: nil,
                                                eventNumber: 0, clickCount: 1, pressure: tipo == .leftMouseDown ? 1 : 0)!
                ventana.sendEvent(evento)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            return (confiadas, marco)
        }
        precondition(pulsar("Confiar en este servidor", inicial: nil).confiadas == [huella],
                     "confiar debe usar la huella del certificado mostrado")
        let coincide = pulsar("Usar esta huella", inicial: huella.uppercased())
        precondition(coincide.confiadas == [huella],
                     "una huella de la organización que coincide se usa tal cual la guarda Nuvex")
        // El mismo botón, en el mismo sitio, desactivado: pulsarlo no confía.
        let distinta = pulsar("Usar esta huella", inicial: String(repeating: "0", count: 64))
        precondition(distinta.boton == coincide.boton, "la pulsación debe caer en «Usar esta huella»")
        precondition(distinta.confiadas.isEmpty, "una huella que no coincide no se puede usar")
    }

    private static func comprobarDesplegable() {
        final class Estado: ObservableObject { @Published var abierto = false }
        struct Prueba: View {
            @ObservedObject var estado: Estado
            var body: some View {
                Form {
                    Section {
                        Desplegable("Avanzado de muestra", abierto: $estado.abierto) { Text("Fila interior") }
                    }
                }
                .formularioNuvex()
            }
        }
        let estado = Estado()
        let host = NSHostingView(rootView: Prueba(estado: estado))
        let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 240),
                               styleMask: [.titled, .closable], backing: .buffered, defer: false)
        ventana.isReleasedWhenClosed = false
        ventana.contentView = host
        ventana.makeKeyAndOrderFront(nil)
        defer { ventana.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        // La fila del desplegable ocupa el ancho de la sección; la flecha es su
        // único control enfocable, a la izquierda.
        let vistas = descendientes(host)
        let enfocables = vistas.filter { String(describing: type(of: $0)) == "KeyViewProxy" }
        precondition(enfocables.count == 1, "el desplegable debe seguir teniendo un solo control enfocable")
        guard let fila = vistas.map({ $0.convert($0.bounds, to: nil) })
            .filter({ $0.width > host.bounds.width * 0.8 && $0.height >= 24 && $0.height < 80 })
            .min(by: { $0.height < $1.height }) else {
            preconditionFailure("la fila del desplegable debe estar a la vista")
        }
        // En el extremo derecho del título, lejos de la flecha.
        let punto = NSPoint(x: fila.maxX - 40, y: fila.midY)
        func pulsar() {
            for tipo in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let evento = NSEvent.mouseEvent(with: tipo, location: punto, modifierFlags: [], timestamp: 0,
                                                windowNumber: ventana.windowNumber, context: nil,
                                                eventNumber: 0, clickCount: 1, pressure: tipo == .leftMouseDown ? 1 : 0)!
                ventana.sendEvent(evento)
            }
        }
        func esperar(_ condicion: () -> Bool) -> Bool {
            let limite = Date().addingTimeInterval(2)
            while Date() < limite {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                if condicion() { return true }
            }
            return false
        }
        pulsar()
        precondition(esperar { estado.abierto }, "pulsar el título debe abrir el desplegable")
        pulsar()
        precondition(esperar { !estado.abierto }, "pulsar el título otra vez debe cerrarlo")
        print("Desplegable: el título abre y cierra con un clic local")
    }

    /// «Opciones del servidor» empieza plegada aunque esté personalizada; el
    /// título lo indica. Solo un aviso que pide revisarlas la abre.
    private static func comprobarOpcionesPlegadas() {
        final class Aviso: ObservableObject { @Published var solicitud = 0 }
        struct Prueba: View {
            @State var perfil: VPNProfile
            @ObservedObject var aviso: Aviso
            var body: some View {
                Form { OpcionesServidor(perfil: $perfil, solicitud: aviso.solicitud) }.formularioNuvex()
            }
        }
        let perfil = VPNProfile(id: "plegada", name: "Plegada", server: "vpn.example.invalid", username: "muestra",
                                trust: "sha256:" + String(repeating: "a", count: 64), realm: "grupo",
                                manageRoutes: true, manageDNS: true, enabled: true)
        /// Abre la vista y dice si el grupo de acceso se ve tras cada paso.
        func abrir(solicitudInicial: Int, pasos: [(Aviso) -> Void] = []) -> [Bool] {
            let aviso = Aviso()
            aviso.solicitud = solicitudInicial
            let host = NSHostingView(rootView: Prueba(perfil: perfil, aviso: aviso))
            let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
            ventana.isReleasedWhenClosed = false
            ventana.contentView = host
            ventana.orderFront(nil)
            defer { ventana.orderOut(nil) }
            func visible() -> Bool {
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                return descendientes(host).contains {
                    ($0 as? NSTextField)?.stringValue == "grupo" && !$0.isHiddenOrHasHiddenAncestor
                }
            }
            var resultados = [visible()]
            for paso in pasos {
                paso(aviso)
                resultados.append(visible())
            }
            return resultados
        }
        precondition(abrir(solicitudInicial: 0, pasos: [{ $0.solicitud += 1 }]) == [false, true],
                     "las opciones personalizadas empiezan plegadas y un aviso posterior las abre")
        precondition(abrir(solicitudInicial: 1) == [true],
                     "un aviso que pide revisar las opciones las abre al aparecer")
    }

    /// La cabecera de Ajustes no cambia de altura ni de sitio al pasar de
    /// General a sus páginas (Diagnóstico) o a una conexión: el botón para
    /// volver está siempre y solo se activa en las páginas de General.
    private static func comprobarCabeceraAjustes(teclado: Bool) {
        let modelo = VPNModel(muestra: ())
        let borradores = BorradoresAjustes()
        let controlador = NSHostingController(rootView: ConfigurationView(modelo: modelo, borradores: borradores))
        controlador.sceneBridgingOptions = [.toolbars, .title]
        let ventana = NSWindow(contentViewController: controlador)
        ventana.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        ventana.setContentSize(NSSize(width: 820, height: 640))
        ventana.isReleasedWhenClosed = false
        ventana.makeKeyAndOrderFront(nil)
        defer { ventana.orderOut(nil) }
        func esperar() { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
        esperar()
        precondition(ventana.toolbarStyle == .unified, "Ajustes debe usar la barra de una fila")
        /// Altura útil bajo la barra y botones para volver que hay en ella.
        func medir(_ pagina: PaginaAjustes) -> (alto: CGFloat, volver: Int) {
            borradores.seleccion = pagina
            esperar()
            let volver = (ventana.toolbar?.items ?? []).filter { $0.toolTip == "Volver a General" }.count
            return (ventana.contentLayoutRect.height, volver)
        }
        /// Pulsa el botón con eventos locales y devuelve la página resultante;
        /// un botón desactivado no cambia de página.
        func pulsarVolver(desde pagina: PaginaAjustes) -> PaginaAjustes? {
            borradores.seleccion = pagina
            esperar()
            guard let vista = ventana.toolbar?.items.first(where: { $0.toolTip == "Volver a General" })?.view else {
                preconditionFailure("el botón para volver debe estar en la barra")
            }
            let centro = vista.convert(NSPoint(x: vista.bounds.midX, y: vista.bounds.midY), to: nil)
            for tipo in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let evento = NSEvent.mouseEvent(with: tipo, location: centro, modifierFlags: [], timestamp: 0,
                                                windowNumber: ventana.windowNumber, context: nil,
                                                eventNumber: 0, clickCount: 1, pressure: tipo == .leftMouseDown ? 1 : 0)!
                ventana.sendEvent(evento)
            }
            esperar()
            return borradores.seleccion
        }
        let conexionID = modelo.profiles[0].id
        let paginas: [PaginaAjustes] = [.general, .diagnostico, .conexion(conexionID), .ayudante]
        let medidas = paginas.map(medir)
        precondition(Set(medidas.map(\.alto)).count == 1,
                     "la barra de Ajustes debe conservar su altura al cambiar de página: \(medidas.map(\.alto))")
        precondition(medidas.allSatisfy { $0.volver == 1 },
                     "el botón para volver debe estar una vez en todas las páginas de Ajustes")
        precondition(pulsarVolver(desde: .conexion(conexionID)) == .conexion(conexionID),
                     "volver a General está desactivado en las conexiones")
        precondition(pulsarVolver(desde: .ayudante) == .general, "el botón vuelve a General desde Ayudante")
        guard teclado else { return }
        // ⌘[ es el atajo del botón: solo actúa cuando el botón está activo.
        func volverConTeclado(desde pagina: PaginaAjustes) -> PaginaAjustes? {
            borradores.seleccion = pagina
            esperar()
            let evento = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: ventana.windowNumber, context: nil, characters: "[",
                charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33)!
            _ = ventana.performKeyEquivalent(with: evento)
            esperar()
            return borradores.seleccion
        }
        precondition(volverConTeclado(desde: .diagnostico) == .general, "⌘[ vuelve a General desde Diagnóstico")
        precondition(volverConTeclado(desde: .conexion(conexionID)) == .conexion(conexionID),
                     "volver a General está desactivado fuera de sus páginas")
    }

    private static func descendientes(_ vista: NSView) -> [NSView] {
        [vista] + vista.subviews.flatMap(descendientes)
    }
}
#endif
