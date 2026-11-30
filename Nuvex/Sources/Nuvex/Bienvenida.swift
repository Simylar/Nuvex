import AppKit
import Combine
import SwiftUI

@MainActor
enum Bienvenida {
    private static var ventana: NSWindow?
    private static var borrador = BorradorBienvenida()
    private static var observadorConexion: AnyCancellable?

    /// `nueva`: la persona pidió añadir otra conexión (panel, ⌘N o Ajustes).
    /// Sin ella se reanuda el alta pendiente, como al reabrir la app.
    static func mostrar(modelo: VPNModel, nueva: Bool = false) {
        let id = borrador.perfil.id
        let cumplido = borrador.conexionCompletada || (nueva && borrador.cumplido(
            guardado: modelo.profiles.contains { $0.id == id },
            enCurso: modelo.estados[id] == .conectando
                || modelo.vpns.first { $0.id == id }.map { modelo.estadoEfectivo($0).enCurso } == true))
        if let ventana, ventana.isVisible, !cumplido {
            NSApp.activate(ignoringOtherApps: true)
            ventana.makeKeyAndOrderFront(nil)
            return
        }
        if cumplido {
            borrador = BorradorBienvenida()
        }
        let actual = borrador
        // Sigue la finalización aunque la ventana se haya cerrado. Una caída
        // posterior no convierte un primer uso terminado en un borrador pendiente.
        observadorConexion = modelo.$estados.sink { estados in
            if estados[actual.perfil.id] == .conectada { actual.conexionCompletada = true }
        }
        let ventana = ventana ?? crearVentana()
        Self.ventana = ventana
        ventana.contentViewController = NSHostingController(
            rootView: BienvenidaView(modelo: modelo, borrador: borrador, verificacion: borrador.verificacion,
                                     cerrar: { ventana.close() }))
        ventana.center()
        NSApp.activate(ignoringOtherApps: true)
        ventana.makeKeyAndOrderFront(nil)
    }

    static func reanudarSiPendiente(modelo: VPNModel) -> Bool {
        guard borrador.tieneAvance, !borrador.conexionCompletada else { return false }
        mostrar(modelo: modelo)
        return true
    }

    private static func crearVentana() -> NSWindow {
        let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        ventana.title = "Añadir conexión"
        ventana.minSize = NSSize(width: 520, height: 520)
        ventana.isReleasedWhenClosed = false
        return ventana
    }
}

struct BienvenidaView: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject var borrador: BorradorBienvenida
    /// Comprueba el servidor sin credenciales mientras se rellena el resto.
    @ObservedObject var verificacion: VerificacionServidor
    let cerrar: () -> Void
    private enum Campo: Hashable { case servidor, usuario, password, nombre }
    @FocusState private var foco: Campo?
    @State private var cambiarContrasena = false
    /// Lo pide el botón tras un fallo: el campo que lo corrige.
    @State private var campoPedido: Campo?
    @State private var solicitudOpciones = 0
    /// Conectar espera a que termine la comprobación del servidor.
    @State private var esperandoComprobacion = false
    @State private var avisoComprobacion: String?

    init(modelo: VPNModel, borrador: BorradorBienvenida, verificacion: VerificacionServidor? = nil,
         cerrar: @escaping () -> Void) {
        self.modelo = modelo
        self.borrador = borrador
        self.verificacion = verificacion ?? borrador.verificacion
        self.cerrar = cerrar
    }

    private var busy: Bool { modelo.guardandoConfiguracion || modelo.instalandoAyudante || esperandoComprobacion }
    private var perfilParaGuardar: VPNProfile { borrador.perfil.conNombreSugerido }
    private var guardado: VPNProfile? { modelo.profiles.first { $0.id == borrador.perfil.id } }
    /// La contraseña guardada solo se reutiliza para el mismo servidor y usuario.
    private var contrasenaGuardada: Bool {
        modelo.passwordStatuses[borrador.perfil.id] == .saved && guardado != nil && motivoContrasenaNueva == nil
    }
    private var motivoContrasenaNueva: String? {
        VinculoCredencial.motivoContrasenaNueva(
            anterior: guardado, nuevo: perfilParaGuardar, vinculo: modelo.vinculos[borrador.perfil.id],
            contrasenaGuardada: modelo.passwordStatuses[borrador.perfil.id] == .saved)
    }
    private var errores: [Validacion.Campo: String] {
        Validacion.errores(perfilParaGuardar, nombreOpcional: Validacion.vacio(borrador.perfil.name))
    }
    /// Aviso junto al campo: tras pulsar Conectar, o al volver con un error.
    private func error(_ campo: Validacion.Campo) -> String? {
        borrador.intento ? errores[campo] : nil
    }
    private var errorContrasena: String? {
        guard borrador.intento, borrador.password.isEmpty, !contrasenaGuardada else { return nil }
        return motivoContrasenaNueva ?? "Escribe la contraseña de la VPN."
    }

    var body: some View {
        Group {
            switch borrador.paso {
            case .formulario: formulario
            // El formulario sigue a la vista mientras se guarda y conecta; el
            // progreso, el resultado y sus acciones ocupan la barra inferior.
            case .preparando: formularioEnCurso
            case .guardada:
                if estadoConexion == .conectada && !sinComprobar && !modelo.instalandoAyudante { guardada } else { formularioEnCurso }
            }
        }
        .frame(minWidth: 520, idealWidth: 520, minHeight: 520, idealHeight: 620)
        .onAppear { foco = .servidor }
        .task(id: borrador.perfil.server + "|" + borrador.perfil.trust) { comprobarServidor() }
        .onChange(of: borrador.perfil.server) { anterior, nuevo in
            // Pegar una dirección completa la lee al momento; al escribir, al
            // salir del campo, para no recortar lo que aún se está tecleando.
            if nuevo.count - anterior.count > 1 { leerDireccion() }
            avisoComprobacion = nil
            // El intermedio completado era de otro servidor.
            if borrador.perfil.trust.hasPrefix(VPNProfile.prefijoIntermedio) { borrador.perfil.trust = "system" }
        }
        .onChange(of: verificacion.estado) { _, estado in completarCadena(estado.veredicto) }
        .onChange(of: foco) { anterior, _ in
            if anterior == .servidor { leerDireccion() }
        }
        .onChange(of: borrador.paso) { _, paso in
            guard paso == .formulario else { return }
            foco = campoPedido ?? primerCampoConError ?? (contrasenaGuardada ? .servidor : .password)
            campoPedido = nil
        }
    }

    private var formulario: some View {
        campos
        .disabled(busy)
        .barraAcciones { barraFormulario }
    }

    private var formularioEnCurso: some View {
        campos
            .disabled(true)
            .barraAcciones { barraEnCurso }
    }

    private var tituloEnCurso: String {
        if borrador.paso == .preparando {
            return modelo.instalandoAyudante ? "Autoriza la conexión en macOS" : "Guardando la conexión…"
        }
        // La autorización pendiente y un estado sin comprobar tienen prioridad,
        // como en la pantalla de resultado.
        if estadoConexion == .conectando && !esperandoCodigo && !sinComprobar && !modelo.instalandoAyudante {
            return "Conectando con \(borrador.perfil.server)…"
        }
        return tituloResultado
    }

    private var detalleEnCurso: String {
        if borrador.paso == .preparando {
            return modelo.instalandoAyudante ? "Usa Touch ID o tu contraseña de administrador. Nuvex no la recibe." : "Comprobando qué hace falta para conectar."
        }
        return explicacionResultado
    }

    private var barraEnCurso: some View {
        HStack(alignment: .center, spacing: Espacio.m) {
            if borrador.paso == .preparando || estadoConexion == .conectando || modelo.instalandoAyudante {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: simboloResultado).symbolRenderingMode(.hierarchical).foregroundStyle(colorResultado)
            }
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text(tituloEnCurso).font(Tipo.cuerpoEnfasis)
                Text(detalleEnCurso).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if borrador.paso == .guardada || modelo.instalandoAyudante { accionesResultado }
        }
    }

    private var campos: some View {
        Form {
            Section {
                HStack(spacing: Espacio.l) {
                    LogoNuvex(lado: Tamano.iconoCabecera)
                    VStack(alignment: .leading, spacing: Espacio.xs) {
                        Text(primerUso ? "Conecta con tu trabajo o escuela" : "Añadir conexión").font(Tipo.titulo)
                        Text(primerUso
                             ? "Añade los datos de tu VPN Fortinet. Después podrás conectarte desde la barra de menús."
                             : "Escribe los datos de otra VPN Fortinet. Al conectar, quedará en la barra de menús.")
                            .foregroundStyle(Paleta.textoSecundario)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section {
                TextField("Servidor", text: $borrador.perfil.server, prompt: Text("vpn.empresa.com"))
                    .textContentType(.URL).focused($foco, equals: .servidor)
                    .onSubmit { foco = .usuario }
                    .accessibilityHint(error(.servidor) ?? "")
                if let aviso = error(.servidor) {
                    AvisoCampoAlta(aviso)
                } else {
                    EstadoServidorVista(estado: verificacion.estado, alAccion: accionVerificacion,
                                        alConfiar: confiar, huellaOrganizacionInicial: borrador.huellaOrganizacionMuestra)
                }
                TextField("Usuario", text: $borrador.perfil.username)
                    .textContentType(.username).focused($foco, equals: .usuario)
                    .onSubmit { foco = .password }
                    .accessibilityHint(error(.usuario) ?? "")
                if let aviso = error(.usuario) { AvisoCampoAlta(aviso) }
                if contrasenaGuardada && !cambiarContrasena && borrador.password.isEmpty {
                    LabeledContent("Contraseña") {
                        Text("Guardada en el Llavero").foregroundStyle(Paleta.textoSecundario)
                        Button("Cambiar…") { cambiarContrasena = true; foco = .password }
                    }
                } else {
                    SecureField("Contraseña", text: $borrador.password,
                                prompt: Text(contrasenaGuardada ? "En blanco conserva la guardada" : "Contraseña de la VPN"))
                        .textContentType(.password)
                        .focused($foco, equals: .password)
                        .onSubmit(guardar)
                        .accessibilityHint(errorContrasena ?? "")
                    if let aviso = errorContrasena { AvisoCampoAlta(aviso) }
                }
            } footer: {
                Text("Usa los datos que te dio tu organización. La contraseña se guarda en el Llavero de macOS. Si hace falta un código, te lo pediremos al conectar.")
                    .foregroundStyle(Paleta.textoSecundario)
            }
            Section {
                TextField("Nombre (opcional)", text: $borrador.perfil.name,
                          prompt: Text(perfilParaGuardar.name.isEmpty ? "Oficina" : perfilParaGuardar.name))
                    .focused($foco, equals: .nombre)
                    .accessibilityHint(error(.nombre) ?? "")
                if let aviso = error(.nombre) { AvisoCampoAlta(aviso) }
            } footer: {
                Text("Si lo dejas vacío, usaremos la dirección del servidor para reconocer la conexión.")
            }
            OpcionesServidor(perfil: $borrador.perfil, solicitud: solicitudOpciones,
                             grupoDeDireccion: borrador.grupoDeDireccion)
            if let aviso = error(.opciones) {
                Section { AvisoCampoAlta(aviso) }
            }
        }
        .formularioNuvex()
    }

    private var barraFormulario: some View {
            VStack(alignment: .leading, spacing: Espacio.s) {
                if esperandoComprobacion {
                    HStack(spacing: Espacio.m) {
                        ProgressView().controlSize(.small)
                        Text("Comprobando el servidor antes de conectar…")
                            .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    }
                    .accessibilityElement(children: .combine)
                } else if let mensaje = avisoComprobacion ?? mensajeFormulario {
                    Label(mensaje, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Paleta.avisoTexto).font(Tipo.apoyo)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Al conectar, guardaremos tus datos. macOS puede pedir autorización para preparar la red y acceder al Llavero.")
                    .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                HStack {
                    Button("Ahora no", action: cerrar).estiloBoton(.secundario)
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Importar…") { VentanaImportar.mostrar(modelo: modelo) }
                        .estiloBoton(.secundario)
                        .help("Recupera conexiones desde un archivo de Nuvex.")
                        .disabled(busy)
                    Button("Conectar", action: guardar)
                        .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                        .disabled(busy || !modelo.configuracionCargada || modelo.errorCargaConfiguracion != nil)
                }
            }
    }

    private var primerUso: Bool { modelo.profiles.isEmpty || modelo.profiles.map(\.id) == [borrador.perfil.id] }

    /// Los avisos de cada dato están junto a su campo; aquí solo queda el
    /// resultado del guardado y un resumen cuando hay varios campos que corregir.
    private var mensajeFormulario: String? {
        if let error = borrador.error { return error }
        guard borrador.intento else { return nil }
        let pendientes = errores.count + (errorContrasena == nil ? 0 : 1)
        return pendientes > 1 ? "Revisa los \(pendientes) campos señalados." : nil
    }

    private var primerCampoConError: Campo? {
        guard borrador.intento else { return nil }
        if errores[.servidor] != nil { return .servidor }
        if errores[.usuario] != nil { return .usuario }
        if errorContrasena != nil { return .password }
        if errores[.nombre] != nil { return .nombre }
        return nil
    }

    private func guardar() {
        guard !busy else { return }
        leerDireccion()
        borrador.intento = true
        borrador.error = nil
        avisoComprobacion = nil
        guard errores.isEmpty, !borrador.password.isEmpty || contrasenaGuardada else {
            // El foco va al primer campo que corregir; los datos se conservan.
            foco = primerCampoConError ?? foco
            return
        }
        guard verificacion.activa else { guardarYConectar(); return }
        // Antes de pedir la autorización de administrador: si el servidor no
        // existe o no es una VPN Fortinet, se corrige primero. Cualquier otra
        // duda deja conectar.
        let servidor = perfilParaGuardar.server, trust = perfilParaGuardar.trust
        esperandoComprobacion = true
        Task { @MainActor in
            let veredicto = await verificacion.confirmar(servidor: servidor, trust: trust)
            esperandoComprobacion = false
            // La cadena completada mientras tanto no cambia lo que se pidió.
            completarCadena(veredicto)
            guard perfilParaGuardar.server == servidor,
                  [trust, veredicto?.trustCompletada].contains(perfilParaGuardar.trust) else { return }
            if let veredicto, veredicto.bloquea {
                avisoComprobacion = "Corrige el servidor para continuar."
                foco = .servidor
                return
            }
            // La VPN rechazaría el certificado: primero la decisión de la persona.
            if let veredicto, veredicto.pideDecision {
                avisoComprobacion = "Indica si confías en este servidor para continuar."
                return
            }
            guardarYConectar()
        }
    }

    private func guardarYConectar() {
        borrador.perfil = perfilParaGuardar
        borrador.conexionCompletada = false
        borrador.paso = .preparando
        let conservarContrasena = contrasenaGuardada
        modelo.guardarConexion(borrador.perfil, password: borrador.password) { resultado in
            if borrador.completar(resultado, contrasenaDisponible: conservarContrasena) {
                modelo.conectarTrasGuardar(id: borrador.perfil.id, resultado: resultado)
            }
        }
    }

    private func comprobarServidor() {
        let perfil = borrador.perfil
        if errores[.servidor] != nil || Validacion.vacio(perfil.server) {
            verificacion.olvidar()
        } else {
            verificacion.solicitar(servidor: perfil.server, trust: perfil.trust, grupo: borrador.grupoDeDireccion)
        }
    }

    /// Una dirección copiada del navegador se queda en servidor y puerto; una
    /// ruta que parece un grupo de acceso se propone en Opciones del servidor.
    private func leerDireccion() {
        guard let lectura = LecturaServidor.leer(borrador.perfil.server) else { return }
        borrador.perfil.server = lectura.servidor
        if let grupo = lectura.grupo, Validacion.vacio(borrador.perfil.realm) {
            borrador.perfil.realm = grupo
            borrador.grupoDeDireccion = grupo
            solicitudOpciones += 1
        }
    }

    /// Nuvex completó la cadena del servidor con un intermedio verificado: la
    /// conexión lo guarda, sin preguntar. Nunca sustituye una huella elegida.
    private func completarCadena(_ veredicto: VeredictoServidor?) {
        guard let completada = veredicto?.trustCompletada, borrador.perfil.confianzaAutomatica,
              borrador.perfil.trust != completada else { return }
        borrador.perfil.trust = completada
    }

    /// Confiar en el certificado de la tarjeta: la conexión usará su huella.
    private func confiar(_ huella: String) {
        borrador.perfil.trust = "sha256:" + huella
        avisoComprobacion = nil
    }

    private func accionVerificacion(_ accion: VeredictoServidor.Accion) {
        switch accion {
        case .usarPuerto(let puerto):
            if let direccion = DireccionServidor(borrador.perfil.server) {
                borrador.perfil.server = "\(direccion.host):\(puerto)"
            }
        case .opciones:
            solicitudOpciones += 1
        }
    }

    private var estadoConexion: EstadoUI { modelo.estado(id: borrador.perfil.id) }
    private var esperandoCodigo: Bool { modelo.esperandoCodigo.contains(borrador.perfil.id) }
    private var sinComprobar: Bool { modelo.errorConsulta != nil }

    /// Tras un fallo que se corrige en el formulario, el botón nombra el dato.
    private func tituloCorregir(_ fallo: Fallo) -> String {
        switch fallo.codigo {
        case .autenticacion, .credencial: return "Cambiar contraseña"
        case .servidorNoEncontrado: return "Corregir servidor"
        case .certificado, .tunelRechazado: return "Opciones del servidor"
        default: return "Editar datos"
        }
    }

    private func corregir(_ fallo: Fallo) {
        switch fallo.codigo {
        case .autenticacion, .credencial:
            cambiarContrasena = true
            campoPedido = .password
        case .servidorNoEncontrado: campoPedido = .servidor
        case .certificado, .tunelRechazado: solicitudOpciones += 1
        default: break
        }
        borrador.paso = .formulario
    }

    private var simboloResultado: String {
        if sinComprobar { return "questionmark.circle" }
        if case .error = estadoConexion { return "exclamationmark.triangle.fill" }
        if estadoConexion == .conectada { return "checkmark.circle.fill" }
        return modelo.ayudanteListo == false ? "lock.shield" : "info.circle"
    }

    private var colorResultado: Color {
        if sinComprobar { return Paleta.aviso }
        if case .error = estadoConexion { return Paleta.error }
        if estadoConexion == .conectada { return Paleta.exito }
        return modelo.ayudanteListo == false ? Paleta.aviso : .secondary
    }

    private var tituloResultado: String {
        if modelo.instalandoAyudante { return "Autoriza la conexión en macOS" }
        if sinComprobar { return "No se pudo comprobar la conexión" }
        switch estadoConexion {
        case .conectada: return "Conectada a \(borrador.perfil.name)"
        case .conectando: return esperandoCodigo ? "Introduce el código de verificación" : "Conectando…"
        case .error(let fallo): return fallo.titulo
        case .desconectada:
            return modelo.canceladas.contains(borrador.perfil.id) ? "Conexión cancelada" : "Conexión guardada"
        }
    }

    private var explicacionResultado: String {
        if sinComprobar { return "Tus datos están guardados. Comprueba el estado antes de volver a conectar." }
        switch estadoConexion {
        case .conectada: return "La próxima vez, abre Nuvex en la barra de menús para conectar o desconectar."
        case .conectando:
            return esperandoCodigo ? "El servidor necesita un código. Puedes abrir la ventana para introducirlo."
                : "Puedes cancelar este intento. Tus datos guardados se conservan."
        case .error(let fallo): return fallo.detalle
        case .desconectada:
            return modelo.ayudanteListo == false
                ? "Falta autorizar el ayudante de red. Pulsa Conectar para volver a intentarlo cuando estés listo."
                : "Puedes volver a conectar o revisar los datos sin empezar de nuevo."
        }
    }

    private var guardada: some View {
        GeometryReader { geometria in
            ScrollView {
                VStack(spacing: Espacio.l) {
                    if estadoConexion == .conectando || modelo.instalandoAyudante {
                        ProgressView().controlSize(.large)
                    } else {
                        Image(systemName: simboloResultado)
                            .font(.system(size: Tamano.simboloDestacado))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(colorResultado)
                    }
                    Text(tituloResultado).font(Tipo.pantalla).multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(explicacionResultado).foregroundStyle(Paleta.textoSecundario)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    accionesResultado.controlSize(.large)
                }
                .padding(Espacio.pantalla)
                .frame(maxWidth: .infinity, minHeight: geometria.size.height)
            }
        }
    }

    @ViewBuilder
    private var accionesResultado: some View {
        HStack(spacing: Espacio.m) {
            if modelo.instalandoAyudante {
                Button("Cerrar ventana", action: cerrar).estiloBoton(.secundario)
            } else if estadoConexion == .conectando {
                Button("Cancelar") { modelo.cancelarConexion(borrador.perfil.id) }
                    .estiloBoton(.secundario).keyboardShortcut(.cancelAction)
                if esperandoCodigo {
                    Button("Introducir código") { VentanaCodigo.traerAlFrente(borrador.perfil.id) }
                        .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                }
            } else if estadoConexion == .conectada && !sinComprobar {
                Button("Cerrar", action: cerrar).estiloBoton(.principal)
                    .keyboardShortcut(.defaultAction)
            } else if sinComprobar {
                Button("Cerrar", action: cerrar).estiloBoton(.secundario).keyboardShortcut(.cancelAction)
                if modelo.motivoSinComprobar == .ayudanteNoResponde {
                    // Consultar de nuevo no basta: el ayudante debe prepararse.
                    Button("Preparar ayudante…") { modelo.instalarAyudante() }.estiloBoton(.principal)
                        .keyboardShortcut(.defaultAction).disabled(busy)
                } else {
                    Button("Comprobar estado") { modelo.refrescar() }.estiloBoton(.principal)
                        .keyboardShortcut(.defaultAction)
                }
            } else if case .error(let fallo) = estadoConexion {
                Button("Cerrar", action: cerrar).estiloBoton(.secundario).keyboardShortcut(.cancelAction)
                switch fallo.accion {
                case .ajustes:
                    Button(tituloCorregir(fallo)) { corregir(fallo) }
                        .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                case .reintentar(let titulo):
                    Button(titulo) { modelo.conectar(id: borrador.perfil.id) }
                        .estiloBoton(.principal).keyboardShortcut(.defaultAction).disabled(busy)
                case .ninguna:
                    Button("Comprobar estado") { modelo.refrescar() }
                        .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                }
            } else {
                Button("Editar datos") { borrador.paso = .formulario; foco = .servidor }
                    .estiloBoton(.secundario)
                Button("Conectar") { modelo.conectar(id: borrador.perfil.id) }
                    .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                    .disabled(busy || !modelo.vpns.contains { $0.id == borrador.perfil.id })
            }
        }
    }
}

/// Aviso de un campo del alta, justo debajo de él.
private struct AvisoCampoAlta: View {
    let texto: String
    init(_ texto: String) { self.texto = texto }
    var body: some View {
        Label(texto, systemImage: "exclamationmark.triangle.fill")
            .font(Tipo.apoyo)
            .foregroundStyle(Paleta.avisoTexto)
            .fixedSize(horizontal: false, vertical: true)
    }
}
