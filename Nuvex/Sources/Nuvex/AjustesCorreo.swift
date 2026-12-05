import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Página «Cuenta de Google»

/// Conexión desde la que se empezó a configurar Gmail, para volver a ella al
/// autorizar, cancelar o resolver un problema. Solo vive durante la sesión.
/// El recorrido queda ligado al inicio de sesión que se lanza desde él: el
/// resultado de otro intento, o de uno que la persona abandonó, no activa la
/// lectura en ninguna conexión.
@MainActor
final class OrigenGmail: ObservableObject {
    static let shared = OrigenGmail(desenlaces: CuentaGoogle.shared.$desenlace.eraseToAnyPublisher())
    @Published private(set) var perfilID: String?
    /// Inicio de sesión lanzado desde este recorrido.
    private(set) var intento: UUID?
    /// La lectura no se pudo activar al volver: se sigue en la cuenta con el
    /// motivo y la opción de reintentarlo.
    @Published private(set) var errorRetorno: String?
    /// En las pruebas, evita abrir la ventana de Ajustes.
    var abrir: (PaginaAjustes) -> Void = { AppActual.abrirAjustes(pagina: $0) }
    /// Solo se configura la lectura de una conexión que sigue guardada.
    var perfilGuardado: (String) -> Bool = { id in AppActual.modelo?.profiles.contains { $0.id == id } ?? false }
    var preferencias: () -> Preferencias = { .shared }
    private var suscripcion: AnyCancellable?

    init(desenlaces: AnyPublisher<RetornoGmail.Desenlace?, Never>) {
        suscripcion = desenlaces.compactMap { $0 }.sink { [weak self] desenlace in
            MainActor.assumeIsolated { self?.resolver(desenlace) }
        }
    }

    /// Empieza un recorrido nuevo. Sustituye al anterior, incluido un inicio
    /// de sesión que siga pendiente: su resultado ya no vuelve a ninguna conexión.
    func configurar(desde perfilID: String) {
        self.perfilID = perfilID
        intento = nil
        errorRetorno = nil
        abrir(.cuentaGoogle)
    }

    /// Liga al recorrido el inicio de sesión lanzado desde la cuenta.
    func vincular(intento: UUID?) {
        guard perfilID != nil, let intento else { return }
        self.intento = intento
        errorRetorno = nil
    }

    func resolver(_ desenlace: RetornoGmail.Desenlace) {
        switch RetornoGmail.decidir(desenlace, intentoDelRecorrido: intento) {
        case .volver(let activar):
            volver(activarLectura: activar)
        case .quedarse:
            // Un fallo de este intento deja el recorrido listo para otro.
            if desenlace.intento == intento { intento = nil }
        }
    }

    /// Vuelve a la conexión. `activarLectura`: la conexión pasa a leer Gmail
    /// con el formato de FortiToken si aún no tenía la lectura configurada.
    /// Si no se puede guardar, no vuelve: conserva el origen y explica el fallo.
    /// Si la conexión ya no existe, termina el recorrido sin crear nada.
    func volver(activarLectura: Bool, preferencias: Preferencias? = nil) {
        guard let id = perfilID else { return }
        guard perfilGuardado(id) else {
            perfilID = nil
            intento = nil
            errorRetorno = nil
            return
        }
        let preferencias = preferencias ?? self.preferencias()
        if activarLectura && preferencias.ajustes.correo[id] == nil {
            guard preferencias.modificarCorreo(de: id, perfilGuardado: true, { $0 = .fortinet }) else {
                errorRetorno = "Google quedó autorizado, pero no se pudo activar la lectura en «\(nombre ?? "la conexión")». Vuelve a intentarlo."
                return
            }
        }
        perfilID = nil
        intento = nil
        errorRetorno = nil
        abrir(.conexion(id))
    }

    var nombre: String? {
        perfilID.flatMap { id in AppActual.modelo?.profiles.first { $0.id == id }?.name }
    }

    /// El aviso de la cuenta solo se muestra mientras la conexión exista.
    var activo: Bool { perfilID.map(perfilGuardado) ?? false }
}

struct AjustesCuentaGoogle: View {
    /// Para «Usada por»: las conexiones que leen el código de Gmail.
    var modelo: VPNModel?
    @ObservedObject private var cuenta: CuentaGoogle
    @ObservedObject private var preferencias: Preferencias
    @State private var clienteID = ""
    @State private var secreto = ""
    @State private var cambiandoCliente = false
    @State private var confirmarOlvido = false
    @State private var errorImportacion: String?
    @State private var clientePendiente: (id: String, secreto: String)?
    @State private var confirmarPapelera = false
    @State private var errorPreferencia: String?
    @State private var detalles = false
    @State private var confirmarOlvidarCuenta = false
    @State private var confirmarConfigurarDeNuevo = false
    @ObservedObject private var origen = OrigenGmail.shared

    static let guia = URL(string: "https://github.com/Simylar/Nuvex/blob/main/docs/gmail.md")!

    init(modelo: VPNModel? = nil, cuenta: CuentaGoogle? = nil, preferencias: Preferencias? = nil) {
        self.modelo = modelo
        self.cuenta = cuenta ?? .shared
        self.preferencias = preferencias ?? .shared
    }


    var body: some View {
        Form {
            if origen.activo {
                Section {
                    LabeledContent {
                        Button("Volver a «\(origen.nombre ?? "la conexión")»") { origen.volver(activarLectura: false) }
                    } label: {
                        Label("Configurando el código de «\(origen.nombre ?? "la conexión")»", systemImage: "arrow.uturn.backward")
                    }
                    if let fallo = origen.errorRetorno {
                        LabeledContent {
                            Button("Reintentar") { origen.volver(activarLectura: true, preferencias: preferencias) }
                        } label: {
                            Text(fallo).foregroundStyle(Paleta.errorTexto).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } footer: {
                    Text("Al autorizar en Google volverás a la conexión con la lectura activada. Mientras tanto puedes escribir el código a mano al conectar.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
            }
            Section {
                HStack(spacing: Espacio.l) {
                    IconoCuadrado(simbolo: "envelope.fill", color: Paleta.iconoCorreo, lado: Tamano.iconoCabecera)
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text("Códigos por correo").font(Tipo.titulo)
                        Text("Nuvex lee el código de Gmail y lo escribe por ti.")
                            .foregroundStyle(Paleta.textoSecundario).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, Espacio.xs)
            }
            Section {
                LabeledContent {
                    accionPrincipal
                } label: {
                    Text(cuenta.correoGuardado ?? "Cuenta de Google")
                    Text(subtituloCuenta)
                }
                if conectada && !cuenta.comprobandoLlavero {
                    LabeledContent("Cambiar de cuenta…") {
                        Button("Cambiar…") {
                            origen.vincular(intento: cuenta.iniciarSesion(
                                modificarCorreo: preferencias.ajustes.enviarCorreoPapelera, elegirCuenta: true))
                        }
                        .disabled(cuenta.escribiendoLlavero || cuenta.revocandoAnterior)
                    }
                }
                if let error = cuenta.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Paleta.errorTexto).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if cuenta.requierePermisoContrasenas {
                    // Un único permiso de macOS para la clave de todas las contraseñas.
                    Button("Permitir…") { Task { await cuenta.permitirContrasenas() } }
                        .estiloBoton(.principal)
                        .accessibilityHint("macOS pedirá permiso una vez para usar tus contraseñas guardadas")
                }
                if let aviso = cuenta.avisoPapelera {
                    Label(aviso, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Paleta.avisoTexto)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Ocultar aviso") { cuenta.descartarAvisoPapelera() }
                        .buttonStyle(.link)
                }
                if let error = errorPreferencia ?? preferencias.soloLectura {
                    Text(error).foregroundStyle(Paleta.errorTexto)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Papelera, cliente y «Olvidar cuenta…»: plegados, porque casi
                // nadie los necesita y la fila de arriba ya dice si funciona.
                Desplegable("Detalles", abierto: $detalles, resumen: resumenDetalles) {
                    detallesCuenta
                }
            }

            if cuenta.comprobandoLlavero {
                Text("La comprobación no modifica la cuenta guardada.")
                    .foregroundStyle(Paleta.textoSecundario)
            } else if cuenta.estado == .sinCliente || cambiandoCliente {
                Section {
                    Text(cuenta.clienteNuvex == nil
                         ? "Google requiere un cliente de escritorio para permitir la lectura de códigos. Puedes importar el archivo que descargues de Google Cloud."
                         : "Solo hace falta si tu organización exige su propio proyecto de Google. Importa el archivo del cliente de escritorio y vuelve a iniciar sesión.")
                        .foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Importar archivo de Google…", action: importarCliente)
                        .estiloBoton(.principal)
                    Link("Cómo obtener el archivo…", destination: Self.guia)
                    Desplegable("Introducir los datos manualmente") {
                        TextField("ID de cliente", text: $clienteID, prompt: Text("123…apps.googleusercontent.com"))
                        SecureField("Secreto de cliente", text: $secreto)
                        Button("Guardar") {
                            proponerCliente(id: clienteID, secreto: secreto)
                        }
                        .disabled(clienteID.isEmpty || secreto.isEmpty || cuenta.escribiendoLlavero)
                    }
                    if let errorImportacion {
                        Text(errorImportacion).foregroundStyle(Paleta.avisoTexto)
                    }
                    if cambiandoCliente { Button("Cancelar") { cambiandoCliente = false } }
                } header: {
                    Text(cuenta.clienteNuvex == nil ? "Preparar la lectura de códigos · Opcional" : "Usar un cliente propio")
                } footer: {
                    Text("Puedes seguir conectándote y escribir el código cuando se solicite. Importar el archivo guarda el cliente en el Llavero; el acceso a Gmail se autoriza después en Google.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
            } else if cuenta.estado == .danada {
                Section {
                    Text("Puedes seguir conectándote y escribir el código cuando se solicite. Configurarla de nuevo no cambia tus conexiones ni sus contraseñas.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
            } else if case .llaveroNoDisponible = cuenta.estado {
                Section {
                    Text("Desbloquea el Llavero y permite el acceso de esta copia de Nuvex. Si macOS ofrece «Permitir siempre», esa decisión pertenece al Llavero. No hace falta volver a configurar Google.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
            }
        }
        .formularioNuvex()
        .navigationTitle("Códigos por correo")
        .confirmationDialog("¿Permitir mover los correos usados a la papelera?", isPresented: $confirmarPapelera) {
            Button(cuenta.puedeIniciarSesion ? "Activar y autorizar en Google…" : "Activar") {
                guard guardarPapelera(true) else { return }
                if case .llaveroNoDisponible = cuenta.estado { return }
                if cuenta.puedeIniciarSesion { origen.vincular(intento: cuenta.iniciarSesion(modificarCorreo: true)) }
            }
        } message: {
            Text("Google requiere un permiso que también permite modificar y enviar correo. Nuvex lo usará solo para leer códigos y enviar a la papelera el mensaje utilizado tras confirmar la VPN. No borrará mensajes definitivamente. Si cancelas Google, la opción quedará pendiente de autorización.")
        }
        .confirmationDialog(cuenta.clienteNuvex == nil ? "¿Olvidar la cuenta de Google?" : "¿Usar el cliente de Nuvex?",
                            isPresented: $confirmarOlvido) {
            if cuenta.clienteNuvex == nil {
                Button("Olvidar", role: .destructive) { Task { await cuenta.olvidarCliente() } }
            } else {
                Button("Usar el cliente de Nuvex") { Task { await cuenta.olvidarCliente() } }
            }
        } message: {
            Text(cuenta.clienteNuvex == nil
                 ? "Nuvex retirará su acceso a Gmail y borrará el cliente del Llavero. Las conexiones que leen el código del correo volverán a pedírtelo."
                 : "Nuvex retirará el acceso de tu cliente propio y lo borrará. Después inicia sesión con Google para seguir leyendo códigos; mientras tanto, las conexiones te pedirán el código.")
        }
        .confirmationDialog("¿Configurar de nuevo la cuenta de Google?", isPresented: $confirmarConfigurarDeNuevo) {
            Button("Borrar y configurar", role: .destructive) {
                Task {
                    guard await cuenta.configurarDeNuevo(), cuenta.listaParaIniciar,
                          cuenta.estado == .desconectada else { return }
                    origen.vincular(intento: cuenta.iniciarSesion(modificarCorreo: preferencias.ajustes.enviarCorreoPapelera))
                }
            }
        } message: {
            Text("Se eliminará la configuración de Google guardada en Nuvex. Si usabas un cliente propio, tendrás que importarlo otra vez. Tus conexiones y contraseñas VPN se conservan.")
        }
        .confirmationDialog("¿Olvidar \(cuenta.correoGuardado ?? "la cuenta de Google")?", isPresented: $confirmarOlvidarCuenta) {
            Button("Olvidar cuenta", role: .destructive) { Task { await cuenta.cerrarSesion() } }
        } message: {
            Text(mensajeOlvidarCuenta)
        }
        .confirmationDialog("¿Reemplazar la configuración de Google?", isPresented: Binding(
            get: { clientePendiente != nil },
            set: { if !$0 { clientePendiente = nil } })) {
            Button("Reemplazar") {
                if let cliente = clientePendiente { guardarCliente(id: cliente.id, secreto: cliente.secreto) }
                clientePendiente = nil
            }
        } message: {
            Text("Tendrás que volver a iniciar sesión en Google para leer códigos. Tus conexiones VPN se conservan.")
        }
        .onDisappear { secreto = ""; clientePendiente = nil }
    }

    /// Lo que hay dentro de «Detalles», para leerlo sin abrirlo.
    private var resumenDetalles: String {
        var partes = ["papelera"]
        if muestraCliente { partes.append(cuenta.usaClienteNuvex ? "cliente" : "cliente propio") }
        if puedeOlvidar { partes.append("olvidar cuenta") }
        return partes.joined(separator: ", ")
    }

    private var conectada: Bool {
        if case .conectada = cuenta.estado { return true }
        return false
    }

    private var muestraCliente: Bool {
        guard !cuenta.comprobandoLlavero, !cambiandoCliente else { return false }
        switch cuenta.estado {
        case .sinCliente, .llaveroNoDisponible, .danada: return false
        default: return true
        }
    }

    private var puedeOlvidar: Bool {
        cuenta.correoGuardado != nil && cuenta.estado != .esperandoNavegador
    }

    @ViewBuilder
    private var detallesCuenta: some View {
        Toggle("Enviar el correo a la papelera después de usar el código", isOn: Binding(
            get: { preferencias.ajustes.enviarCorreoPapelera },
            set: { activar in
                if activar && !cuenta.puedeModificarCorreo { confirmarPapelera = true }
                else { guardarPapelera(activar) }
            }))
            .disabled(preferencias.soloLectura != nil || cuenta.estado == .esperandoNavegador || cuenta.comprobandoLlavero || cuenta.escribiendoLlavero)
        if preferencias.ajustes.enviarCorreoPapelera && !cuenta.puedeModificarCorreo {
            Text(cuenta.mensajePapeleraPendiente)
                .foregroundStyle(Paleta.textoSecundario)
            if cuenta.puedeIniciarSesion && cuenta.correo != nil {
                Button("Autorizar la papelera…") { confirmarPapelera = true }
            }
        }
        Text("Solo se mueve tras confirmar la VPN. Puedes recuperarlo desde la papelera de Gmail.")
            .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
            .fixedSize(horizontal: false, vertical: true)
        if muestraCliente {
            if cuenta.usaClienteNuvex {
                LabeledContent("Cliente de Google") { Text("El de Nuvex") }
                Button("Usar un cliente propio…") { cambiandoCliente = true }
            } else {
                LabeledContent("Cliente propio") {
                    Text(cuenta.clienteID ?? "").font(Tipo.monoNota).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Cambiar cliente…") { cambiandoCliente = true }
                    Spacer()
                    if cuenta.clienteNuvex != nil {
                        Button("Usar el cliente de Nuvex…") { confirmarOlvido = true }
                    } else {
                        Button("Olvidar cuenta y cliente…", role: .destructive) { confirmarOlvido = true }
                            .estiloBoton(.destructivo)
                    }
                }
            }
        }
        if puedeOlvidar {
            Button("Olvidar cuenta…", role: .destructive) { confirmarOlvidarCuenta = true }
                .estiloBoton(.destructivo)
                .disabled(cuenta.escribiendoLlavero)
        }
    }

    /// «Leyó un código hoy · usada por Oficina y Sucursal»: lo comprobado,
    /// no solo lo guardado. Sin lecturas ni conexiones, el estado de la cuenta.
    private var subtituloCuenta: String {
        guard conectada, cuenta.correo != nil, !cuenta.comprobandoLlavero else { return subtitulo }
        var partes: [String] = []
        if let fecha = ultimaLecturaCuenta { partes.append("Leyó un código \(TextoLectura.cuando(fecha))") }
        if !usadaPor.isEmpty {
            let lista = TextoLectura.lista(usadaPor)
            partes.append(partes.isEmpty ? "Usada por \(lista)" : "usada por \(lista)")
        }
        return partes.isEmpty ? subtitulo : partes.joined(separator: " · ")
    }

    /// La lectura más reciente entre las conexiones que usan Gmail, solo si
    /// la hizo la cuenta actual: tras cambiar de cuenta no se hereda.
    private var ultimaLecturaCuenta: Date? {
        guard let modelo else { return nil }
        let ultima = modelo.profiles
            .filter { preferencias.ajustes.correo[$0.id] != nil }
            .compactMap { preferencias.ajustes.ultimaLectura(de: $0.id, servidor: $0.server) }
            .max()
        guard let ultima, let desde = cuenta.sesionDesde else { return ultima }
        return ultima >= desde ? ultima : nil
    }

    private var mensajeOlvidarCuenta: String {
        let base = "Nuvex retirará su acceso a Gmail en Google."
        guard !usadaPor.isEmpty else { return base }
        return base + " " + TextoLectura.lista(usadaPor)
            + (usadaPor.count == 1 ? " te pedirá" : " te pedirán") + " el código al conectar hasta que vuelvas a iniciar sesión."
    }

    @discardableResult
    private func guardarPapelera(_ activar: Bool) -> Bool {
        let guardado = preferencias.modificar { $0.enviarCorreoPapelera = activar }
        errorPreferencia = guardado ? nil : "No se pudo guardar la opción. Revisa el acceso a los ajustes y vuelve a intentarlo."
        return guardado
    }

    private func proponerCliente(id: String, secreto: String) {
        if cuenta.correo != nil { clientePendiente = (id, secreto) }
        else { guardarCliente(id: id, secreto: secreto) }
    }

    private func guardarCliente(id: String, secreto: String) {
        Task {
            // Los campos se conservan hasta confirmar el guardado.
            if await cuenta.guardarCliente(id: id, secreto: secreto) {
                clienteID = ""; self.secreto = ""; cambiandoCliente = false
            }
        }
    }

    private func importarCliente() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Selecciona el archivo del cliente de escritorio descargado de Google Cloud."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        errorImportacion = nil
        do {
            let atributos = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard atributos.isRegularFile == true, let bytes = atributos.fileSize, bytes <= 128 * 1024 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let datos = try Data(contentsOf: url)
            guard datos.count <= 128 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
            let cliente = try JSONDecoder().decode(ClienteGoogleImportado.self, from: datos)
            proponerCliente(id: cliente.id, secreto: cliente.secreto)
        } catch {
            errorImportacion = "No se pudo importar ese archivo. Elige el que descargaste de Google Cloud al crear la credencial de tipo «App de escritorio»."
        }
    }

    private var subtitulo: String {
        if cuenta.comprobandoLlavero { return "Leyendo la cuenta guardada en el Llavero." }
        switch cuenta.estado {
        case .sinCliente: return "Lee automáticamente los códigos de Gmail. Puedes configurarlo cuando quieras."
        case .llaveroNoDisponible: return "Nuvex necesita tu permiso para leer tu cuenta guardada. macOS lo pide una vez."
        case .danada: return "No se pudo leer tu cuenta de Google. Configúrala de nuevo para leer códigos."
        case .desconectada: return "Inicia sesión con la cuenta de Gmail donde llegan los códigos."
        case .esperandoNavegador: return "Completa el inicio de sesión en el navegador."
        case .conectada: return "Sesión guardada · el acceso a Gmail se comprueba al leer"
        case .caducada: return "La sesión caducó. Vuelve a iniciar sesión."
        }
    }

    private var usadaPor: [String] {
        guard let modelo else { return [] }
        return modelo.profiles.filter { preferencias.ajustes.correo[$0.id] != nil }.map(\.name)
    }

    /// «Funciona» solo tras leer un código en esta sesión; antes, «Sesión guardada».
    private var pastillaEstado: some View {
        let (texto, color): (String, Color) = cuenta.lecturaVerificada
            ? ("Funciona", Paleta.exitoTexto) : ("Sesión guardada", Paleta.textoSecundario)
        return Text(texto)
            .font(Tipo.nota.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, Espacio.m)
            .padding(.vertical, Espacio.xxs)
            .background(Capsule().fill(color.opacity(0.12)))
            .accessibilityLabel("Estado: \(texto)")
    }

    @ViewBuilder
    private var accionPrincipal: some View {
        if cuenta.comprobandoLlavero {
            ProgressView().controlSize(.small).accessibilityLabel("Comprobando la cuenta guardada")
        } else {
            switch cuenta.estado {
            case .sinCliente:
                EmptyView()
            case .llaveroNoDisponible:
                Button("Permitir…") { cuenta.recuperarDelLlavero() }
                    .estiloBoton(.principal)
            case .danada:
                Button("Configurar de nuevo…") { confirmarConfigurarDeNuevo = true }
                    .estiloBoton(.principal)
                    .disabled(cuenta.escribiendoLlavero)
            case .desconectada, .caducada:
                Button("Iniciar sesión con Google") {
                    origen.vincular(intento: cuenta.iniciarSesion(modificarCorreo: preferencias.ajustes.enviarCorreoPapelera))
                }
                    .estiloBoton(.principal)
            case .esperandoNavegador:
                HStack(spacing: Espacio.m) {
                    ProgressView().controlSize(.small)
                    Button("Cancelar") { cuenta.cancelarInicio() }
                }
            case .conectada:
                pastillaEstado
            }
        }
    }
}

// MARK: - Sección por conexión

/// «Código de verificación» en el detalle de una conexión. Se guarda al
/// momento en ajustes.json: no cambia la conexión ni reinstala el ayudante.
/// «Código de verificación» de una conexión guardada. Solo aparece si el
/// servidor pidió un código al conectar o si la conexión ya lo lee de Gmail.
/// Cuando el código llegó a Gmail, lo ofrece `AvisoCodigoCorreo`.
struct SeccionCodigoCorreo: View {
    let perfilID: String
    let perfilGuardado: Bool
    /// Servidor guardado: lo aprendido al conectar vale solo para él.
    let servidor: String
    @ObservedObject private var preferencias: Preferencias
    @ObservedObject private var cuenta: CuentaGoogle
    @State private var prueba: String?
    @State private var probando = false
    @State private var errorGuardado: String?
    /// Edición que aún no es válida: se muestra, pero no reemplaza al lector guardado.
    @State private var borrador: ConfigCorreo?
    @State private var personalizar = false
    /// Cambia cuando «Añadir remitente…» pide el campo.
    let solicitudRemitente: Int
    @FocusState private var remitenteEnfocado: Bool

    init(perfilID: String, perfilGuardado: Bool = true, servidor: String, solicitudRemitente: Int = 0,
         preferencias: Preferencias? = nil, cuenta: CuentaGoogle? = nil) {
        self.perfilID = perfilID
        self.perfilGuardado = perfilGuardado
        self.servidor = servidor
        self.solicitudRemitente = solicitudRemitente
        self.preferencias = preferencias ?? .shared
        self.cuenta = cuenta ?? .shared
    }

    private var config: ConfigCorreo? { preferencias.ajustes.correo[perfilID] }

    private var seccion: SeccionCodigo {
        perfilGuardado ? preferencias.ajustes.seccionCodigo(de: perfilID, servidor: servidor) : .oculta
    }

    private func guardar(_ cambio: (inout ConfigCorreo?) -> Void) {
        let guardado = preferencias.modificarCorreo(de: perfilID, perfilGuardado: perfilGuardado, cambio)
        errorGuardado = guardado ? nil : "No se pudo guardar la lectura de códigos. Revisa el acceso a los ajustes y vuelve a intentarlo."
        if guardado { prueba = nil }
    }

    /// Lo que se ve: la edición en curso o lo guardado.
    private var valor: ConfigCorreo? { borrador ?? config }
    private var errores: [ValidacionCorreo.Campo: String] { valor.map(ValidacionCorreo.errores) ?? [:] }

    /// Solo se guarda una configuración válida; si no lo es, se conserva el
    /// lector que funcionaba y se indica qué falta junto al campo.
    private func cambiar(_ cambio: @escaping (inout ConfigCorreo) -> Void) {
        var nueva = valor ?? ConfigCorreo(remitente: "")
        cambio(&nueva)
        if ValidacionCorreo.errores(nueva).isEmpty {
            borrador = nil
            guardar { $0 = nueva }
        } else {
            borrador = nueva
        }
    }

    private var esFortinet: Bool {
        guard let valor else { return false }
        return valor.remitente == ConfigCorreo.fortinet.remitente && valor.asunto == ConfigCorreo.fortinet.asunto
            && valor.patron.isEmpty
    }

    private func campo(_ ruta: WritableKeyPath<ConfigCorreo, String>) -> Binding<String> {
        Binding(get: { valor?[keyPath: ruta] ?? "" }, set: { nuevo in cambiar { $0[keyPath: ruta] = nuevo } })
    }

    /// «Me llega por correo…»: lee el formato de FortiToken y deja a la vista
    /// el remitente por si el correo llega de otra dirección.
    private func leerDeGmail() {
        borrador = nil
        guardar { $0 = .fortinet }
        guard errorGuardado == nil else { return }
        personalizar = true
        enfocarRemitente()
    }

    /// «Prefiero escribirlo yo». La sección sigue a la vista y Nuvex deja de
    /// proponer el código de Gmail al conectar.
    private func escribirloYo() {
        borrador = nil
        personalizar = false
        let guardado = perfilGuardado && preferencias.modificar {
            $0.rechazarLectura(de: perfilID, servidor: servidor, olvidarCorreo: true)
        }
        errorGuardado = guardado ? nil : "No se pudo guardar la lectura de códigos. Revisa el acceso a los ajustes y vuelve a intentarlo."
        if guardado { prueba = nil }
    }

    private func enfocarRemitente() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            remitenteEnfocado = true
        }
    }

    var body: some View {
        Group {
            switch seccion {
            case .oculta, .correoDetectado:
                EmptyView()
            case .pideCodigo:
                Section {
                    LabeledContent {
                        Button("Me llega por correo…", action: leerDeGmail)
                            .buttonStyle(.link)
                            .disabled(preferencias.soloLectura != nil)
                    } label: {
                        Text("El servidor pide un código")
                        Text("Lo escribes al conectar.")
                    }
                    errorVisible
                } header: {
                    Text("Código de verificación")
                }
            case .gmail:
                Section {
                    lectura.disabled(preferencias.soloLectura != nil)
                    errorVisible
                } header: {
                    Text("Código de verificación")
                }
            }
        }
        .onChange(of: perfilID) { _, _ in borrador = nil; personalizar = false; prueba = nil; errorGuardado = nil }
        .onChange(of: solicitudRemitente) { _, _ in
            personalizar = true
            enfocarRemitente()
        }
    }

    @ViewBuilder
    private var errorVisible: some View {
        if let error = preferencias.soloLectura ?? errorGuardado {
            Text(error).foregroundStyle(Paleta.errorTexto)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// «Suele llegar en 4 s · funcionó hoy»: lo que la conexión aprendió al
    /// leer sus códigos. Sin datos todavía, qué hará Nuvex.
    private var resultadoLectura: String {
        var partes: [String] = []
        if let segundos = preferencias.ajustes.segundosHabituales(de: perfilID, servidor: servidor) {
            partes.append("Suele llegar en \(segundos) s")
        }
        if let fecha = preferencias.ajustes.ultimaLectura(de: perfilID, servidor: servidor) {
            partes.append("funcionó \(TextoLectura.cuando(fecha))")
        }
        return partes.isEmpty ? "Nuvex lo lee de Gmail al conectar." : partes.joined(separator: " · ")
    }

    @ViewBuilder
    private var lectura: some View {
        LabeledContent {
            Label("Activado", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Paleta.exitoTexto)
        } label: {
            Text("Código automático con Gmail")
            Text(resultadoLectura)
        }
        if cuenta.correo == nil {
            LabeledContent {
                Button("Iniciar sesión…") { OrigenGmail.shared.configurar(desde: perfilID) }
            } label: {
                Label("Falta iniciar sesión en Gmail; mientras tanto escribirás el código al conectar.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(Tipo.apoyo).foregroundStyle(Paleta.avisoTexto)
            }
        }
        if let valor {
            // Remitente, formato y prueba quedan plegados aunque estén
            // personalizados: el resultado de arriba es lo que importa.
            Desplegable("Detalles", abierto: $personalizar, resumen: "remitente, prueba, espera") {
                TextField("Remitente", text: campo(\.remitente), prompt: Text("noreply@empresa.com"))
                    .focused($remitenteEnfocado)
                if let aviso = errores[.remitente] {
                    Label(aviso, systemImage: "exclamationmark.triangle.fill")
                        .font(Tipo.apoyo).foregroundStyle(Paleta.avisoTexto)
                        .accessibilityLabel("Remitente: \(aviso)")
                }
                TextField("Asunto contiene", text: campo(\.asunto), prompt: Text("Opcional"))
                Picker("Esperar el correo", selection: Binding(get: { valor.espera }, set: { nuevo in cambiar { $0.espera = nuevo } })) {
                    ForEach(Array(Set([60, 120, 180, valor.espera])).sorted(), id: \.self) { Text("Hasta \($0) s").tag($0) }
                }
                TextField("Patrón (expresión regular)", text: campo(\.patron), prompt: Text(#"Opcional, p. ej. Código: (\d{6})"#))
                    .font(Tipo.mono)
                if let aviso = errores[.patron] {
                    Label(aviso, systemImage: "exclamationmark.triangle.fill")
                        .font(Tipo.apoyo).foregroundStyle(Paleta.errorTexto)
                }
                if !esFortinet {
                    Button("Usar el formato de FortiToken (DoNotReply@notification.fortinet.net)") {
                        cambiar { $0 = ConfigCorreo.fortinet }
                    }
                    .buttonStyle(.link)
                }
                if borrador != nil {
                    Text("Los cambios no se guardan hasta corregirlos; sigue funcionando la configuración anterior.")
                        .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Probar con el último correo") { if let config { probar(config) } }
                        .disabled(probando || cuenta.correo == nil || config == nil)
                        .help("Busca en Gmail el último correo de esta conexión con la configuración guardada.")
                    if probando { ProgressView().controlSize(.small) }
                    if let prueba { Text(prueba).font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario).textSelection(.enabled) }
                }
            }
        }
        Button("Prefiero escribirlo yo", action: escribirloYo)
            .buttonStyle(.link)
    }

    private func probar(_ config: ConfigCorreo) {
        probando = true
        prueba = nil
        Task {
            defer { probando = false }
            do {
                if let hallazgo = try await LectorGmail.probar(config) {
                    let hace = hallazgo.fecha.formatted(.relative(presentation: .named))
                    prueba = "Encontrado: \(ExtractorCodigo.enmascarar(hallazgo.codigo)) · \(hace)"
                } else {
                    prueba = "No hay correos de ese remitente con un código en los últimos 7 días."
                }
            } catch {
                let problema = LectorGmail.problema(de: error)
                Log.escribir("gmail probar problema=\(problema.codigoDiagnostico)")
                prueba = "\(problema.titulo). \(problema.detalle)"
            }
        }
    }
}

/// Nuvex vio llegar a Gmail el código de una conexión que no lo lee: ofrece
/// leerlo las próximas veces con un clic.
struct AvisoCodigoCorreo: View {
    let perfilID: String
    let servidor: String
    @ObservedObject private var preferencias: Preferencias
    @State private var error: String?

    init(perfilID: String, servidor: String, preferencias: Preferencias? = nil) {
        self.perfilID = perfilID
        self.servidor = servidor
        self.preferencias = preferencias ?? .shared
    }

    var body: some View {
        if case .correoDetectado(let remitente, let segundos) =
            preferencias.ajustes.seccionCodigo(de: perfilID, servidor: servidor) {
            Section {
                HStack(spacing: Espacio.l) {
                    Image(systemName: "envelope.fill")
                        .foregroundStyle(Paleta.acento)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text("Este servidor te envía el código por correo")
                            .font(Tipo.cuerpoEnfasis)
                        Text(Self.detalle(remitente: remitente, segundos: segundos))
                            .font(Tipo.apoyo)
                            .foregroundStyle(Paleta.textoSecundario)
                            .textSelection(.enabled)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Espacio.m)
                    Button("Leerlo de Gmail") {
                        let guardado = preferencias.modificarCorreo(de: perfilID, perfilGuardado: true) { $0 = .fortinet }
                        error = guardado ? nil : "No se pudo guardar la lectura de códigos. Revisa el acceso a los ajustes y vuelve a intentarlo."
                    }
                    .estiloBoton(.secundario)
                    .disabled(preferencias.soloLectura != nil)
                }
                if let error = preferencias.soloLectura ?? error {
                    Text(error).foregroundStyle(Paleta.errorTexto)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onChange(of: perfilID) { _, _ in error = nil }
        }
    }

    static func detalle(remitente: String, segundos: Int?) -> String {
        guard let segundos else { return "Llegó a tu Gmail desde \(remitente) al conectar." }
        return "Llegó a tu Gmail desde \(remitente), \(segundos) s después de pedirlo."
    }
}
