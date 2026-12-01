import AppKit
import SwiftUI

/// Código de verificación encontrado por una fuente automática.
struct CodigoRecibido: Equatable, Sendable {
    let codigo: String
    /// Quién lo envió, para mostrarlo ("noreply@empresa.com").
    let remitente: String
    var mensaje: MensajeCodigoGmail? = nil
    /// Hora en que Gmail recibió el correo, para detectar un correo tardío.
    var llegada: Date? = nil
}

/// Pide el código de verificación de una conexión. Compiten varias fuentes y
/// gana la primera: la persona escribiéndolo, el lector de correo y un
/// asistente o la Terminal con `nuvex code`. No guarda el código.
@MainActor
final class SolicitudCodigo: ObservableObject, Identifiable {
    enum EstadoCorreo: Equatable {
        case noConfigurado
        /// `aviso`: un problema pasajero mientras se sigue buscando.
        case buscando(desde: Date, cuenta: String, aviso: ProblemaGmail? = nil)
        case encontrado(remitente: String)
        case sinResultado(String)
        /// No se pudo leer el correo; la persona puede resolverlo y reintentar.
        case problema(ProblemaGmail)
        /// Llegó un código que no se puede atribuir a este intento: no se
        /// envía ni se rellena; la persona escribe el suyo.
        case ambiguo(String)
    }

    /// Fuente automática de códigos (la añade la lectura de Gmail).
    /// Distingue una conexión sin lector de un problema antes de iniciar la búsqueda.
    typealias Lector = @MainActor (_ perfilID: String, _ desde: Date,
                                   _ alCambiar: @escaping @MainActor (ProblemaGmail?) -> Void)
        -> InicioLectura
    enum InicioLectura {
        case noConfigurado
        case problema(ProblemaGmail)
        case disponible(cuenta: String, tarea: Task<LectorGmail.Resultado, Never>)
        /// La conexión no lee Gmail, pero hay una cuenta conectada: se busca el
        /// correo de Fortinet solo para proponerlo. Nunca se envía solo.
        case descubrir(cuenta: String, tarea: Task<LectorGmail.Resultado, Never>)
    }
    static var lector: Lector?
    /// Un código que llegó a Gmail sin que la conexión lo leyera: su remitente
    /// y los segundos desde que el servidor lo pidió.
    static var alDetectarCorreo: (@MainActor (_ perfilID: String, _ remitente: String, _ segundos: Int?) -> Void)?
    /// La persona aceptó leer de Gmail los próximos códigos de la conexión.
    static var alActivarLectura: (@MainActor (_ perfilID: String) -> Bool)?
    /// La persona desmarcó leerlos: no se vuelve a proponer.
    static var alRechazarLectura: (@MainActor (_ perfilID: String) -> Void)?
    /// Segundos que suele tardar el correo de la conexión, si se conocen.
    static var segundosHabituales: (@MainActor (_ perfilID: String) -> Int?)?

    /// Solicitudes abiertas, por conexión, para que `nuvex code` pueda responder.
    /// Cada cambio se anuncia con `.solicitudCodigoCambio`.
    private(set) static var abiertas: [String: SolicitudCodigo] = [:]

    let perfilID: String
    let nombre: String
    let inicio: Date
    @Published var codigo = ""
    @Published private(set) var estadoCorreo: EstadoCorreo = .noConfigurado
    /// Código del correo a punto de enviarse; se puede detener.
    @Published private(set) var envioAutomatico: CodigoRecibido?
    /// El código llegó a Gmail sin que la conexión lo leyera: se propone, y se
    /// ofrece leer los próximos (`leerSiempre`).
    @Published private(set) var propuestoDelCorreo = false
    @Published var leerSiempre = true
    /// La búsqueda en curso solo propone el código.
    private(set) var descubriendo = false
    /// Lo que suele tardar el correo de esta conexión.
    private(set) var habitual: Int?
    /// El correo tarda más del doble de lo habitual: se invita a escribirlo.
    @Published private(set) var tardando = false
    private var vigilancia: Task<Void, Never>?
    /// Cuándo pidió el servidor el código.
    private let pedido = Date()

    private var continuacion: CheckedContinuation<EntregaCodigo?, Never>?
    private var codigoDelCorreo: CodigoRecibido?
    private var tareas: [Task<Void, Never>] = []
    private var lectura: Task<LectorGmail.Resultado, Never>?
    private var tareaLectura: Task<Void, Never>?

    /// Espera el código. Devuelve nil si se cancela o se agota el tiempo.
    static func obtener(perfilID: String, nombre: String, inicio: Date, limite: Duration = .seconds(280),
                        alAgotarse: @escaping @MainActor () -> Void = {}) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: perfilID, nombre: nombre, inicio: inicio)
        abiertas[perfilID] = solicitud
        NotificationCenter.default.post(name: .solicitudCodigoCambio, object: perfilID)
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.empezar(limite: limite, alAgotarse: alAgotarse)
        }
    }

    #if DEBUG
    /// Ejercita las acciones reales con un código ficticio, sin ventana ni red.
    static func obtenerDeMuestra(_ recibido: CodigoRecibido,
                                 accion: (SolicitudCodigo) -> Void) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: "verificacion-correo", nombre: "Muestra", inicio: Date())
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.usarDelCorreo(recibido)
            accion(solicitud)
        }
    }

    /// Igual, con un código que llegó a Gmail en una conexión que no lo lee.
    static func proponerDeMuestra(_ recibido: CodigoRecibido,
                                  accion: (SolicitudCodigo) -> Void) async -> EntregaCodigo? {
        let solicitud = SolicitudCodigo(perfilID: "verificacion-correo", nombre: "Muestra", inicio: Date())
        return await withCheckedContinuation { continuacion in
            solicitud.continuacion = continuacion
            solicitud.descubriendo = true
            solicitud.proponerDelCorreo(recibido)
            accion(solicitud)
        }
    }

    /// Solicitud de ejemplo para las capturas: no abre ventanas ni espera.
    static func muestra(nombre: String, codigo: String = "", correo: EstadoCorreo, automatico: Bool = false,
                        propuesto: Bool = false, habitual: Int? = nil, tardando: Bool = false) -> SolicitudCodigo {
        let solicitud = SolicitudCodigo(perfilID: "muestra", nombre: nombre, inicio: Date())
        solicitud.codigo = codigo
        solicitud.estadoCorreo = correo
        solicitud.habitual = habitual
        solicitud.tardando = tardando
        if automatico { solicitud.envioAutomatico = CodigoRecibido(codigo: codigo, remitente: "noreply@empresa.com") }
        solicitud.propuestoDelCorreo = propuesto
        return solicitud
    }
    #endif

    private init(perfilID: String, nombre: String, inicio: Date) {
        self.perfilID = perfilID
        self.nombre = nombre
        self.inicio = inicio
    }

    private func empezar(limite: Duration, alAgotarse: @escaping @MainActor () -> Void) {
        empezarLectura()
        // El ayudante abandona el intento a los 300 s; se cierra un poco antes.
        tareas.append(Task { [weak self] in
            try? await Task.sleep(for: limite)
            guard !Task.isCancelled else { return }
            Log.escribir("se agotó el tiempo para escribir el código de \(self?.perfilID ?? "")")
            alAgotarse()
            self?.resolver(nil)
        })
        VentanaCodigo.mostrar(self)
    }

    /// Busca el código en el correo. Se puede repetir tras resolver un problema.
    private func empezarLectura() {
        lectura?.cancel()
        tareaLectura?.cancel()
        let alCambiar: @MainActor (ProblemaGmail?) -> Void = { [weak self] aviso in
            guard let self, case .buscando(let desde, let cuenta, _) = self.estadoCorreo else { return }
            self.estadoCorreo = .buscando(desde: desde, cuenta: cuenta, aviso: aviso)
        }
        let cuenta: String
        let tarea: Task<LectorGmail.Resultado, Never>
        descubriendo = false
        propuestoDelCorreo = false
        tardando = false
        vigilancia?.cancel()
        vigilancia = nil
        switch Self.lector?(perfilID, inicio, alCambiar) ?? .noConfigurado {
        case .noConfigurado: estadoCorreo = .noConfigurado; return
        case .problema(let problema): estadoCorreo = .problema(problema); return
        case .disponible(let nombre, let lectura): cuenta = nombre; tarea = lectura
        case .descubrir(let nombre, let lectura): cuenta = nombre; tarea = lectura; descubriendo = true
        }
        let comienzo = Date()
        estadoCorreo = .buscando(desde: comienzo, cuenta: cuenta)
        lectura = tarea
        habitual = descubriendo ? nil : Self.segundosHabituales?(perfilID)
        if let habitual {
            let umbral = SoporteGmail.umbralTardanza(habitual: habitual)
            vigilancia = Task { [weak self] in
                try? await Task.sleep(for: .seconds(umbral))
                guard let self, !Task.isCancelled,
                      case .buscando(let desde, _, _) = self.estadoCorreo, desde == comienzo else { return }
                self.tardando = true
            }
        }
        tareaLectura = Task { [weak self] in
            let resultado = await tarea.value
            guard let self, !Task.isCancelled, self.continuacion != nil else { return }
            if self.descubriendo {
                // Sin correo, con un problema o con dudas, no se dice nada:
                // la persona no pidió leer Gmail en esta conexión.
                if case .codigo(let recibido) = resultado { self.proponerDelCorreo(recibido) }
                else { self.estadoCorreo = .noConfigurado }
                return
            }
            switch resultado {
            case .codigo(let recibido):
                self.usarDelCorreo(recibido)
            case .sinCorreo:
                self.estadoCorreo = .sinResultado("No llegó el correo con el código. Escríbelo a mano o vuelve a buscar.")
            case .problema(let problema):
                self.estadoCorreo = .problema(problema)
            case .ambiguo(let motivo):
                self.estadoCorreo = .ambiguo(motivo.mensaje)
            }
        }
    }

    /// Reinicia sondeos afectados por reposo o pérdida de conectividad. El
    /// límite global de la solicitud sigue vigente y cancelará esta tarea.
    static func reanudarLecturasInterrumpidas() {
        for solicitud in abiertas.values where solicitud.continuacion != nil {
            switch solicitud.estadoCorreo {
            case .buscando, .sinResultado:
                solicitud.empezarLectura()
            case .problema(let problema) where !problema.definitivo:
                solicitud.empezarLectura()
            case .noConfigurado, .encontrado, .problema, .ambiguo:
                break
            }
        }
    }

    /// Vuelve a buscar en el correo (tras iniciar sesión, activar la API…).
    func reintentarCorreo() {
        guard continuacion != nil else { return }
        envioAutomatico = nil
        codigoDelCorreo = nil
        empezarLectura()
    }

    private func usarDelCorreo(_ recibido: CodigoRecibido) {
        let recibido = CodigoRecibido(codigo: Self.limpiar(recibido.codigo), remitente: recibido.remitente,
                                      mensaje: recibido.mensaje, llegada: recibido.llegada)
        guard ExtractorCodigo.codigoValido(recibido.codigo) else { return }
        codigo = recibido.codigo
        estadoCorreo = .encontrado(remitente: recibido.remitente)
        envioAutomatico = recibido
        codigoDelCorreo = recibido
        Log.escribir("código de \(perfilID) recibido por correo")
        tareas.append(Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, !Task.isCancelled, self.envioAutomatico == recibido else { return }
            self.resolver(recibido.codigo, mensaje: recibido.mensaje, llegada: recibido.llegada)
        })
    }

    /// Rellena el código sin enviarlo: la persona lo confirma con un clic.
    private func proponerDelCorreo(_ recibido: CodigoRecibido) {
        let recibido = CodigoRecibido(codigo: Self.limpiar(recibido.codigo), remitente: recibido.remitente,
                                      mensaje: recibido.mensaje, llegada: recibido.llegada)
        guard ExtractorCodigo.codigoValido(recibido.codigo) else { estadoCorreo = .noConfigurado; return }
        if codigo.isEmpty { codigo = recibido.codigo }
        estadoCorreo = .encontrado(remitente: recibido.remitente)
        codigoDelCorreo = recibido
        propuestoDelCorreo = true
        Log.escribir("código de \(perfilID) encontrado en Gmail sin lectura configurada")
        Self.alDetectarCorreo?(perfilID, recibido.remitente,
                               recibido.llegada.map { Int($0.timeIntervalSince(pedido).rounded()) })
    }

    // MARK: Acciones

    func enviar() {
        let limpio = Self.limpiar(codigo)
        guard ExtractorCodigo.codigoValido(limpio) else { return }
        var delCorreo = codigoDelCorreo?.codigo == limpio ? codigoDelCorreo : nil
        // Desmarcar la casilla se recuerda aunque se envíe otro código.
        if propuestoDelCorreo, !leerSiempre { Self.alRechazarLectura?(perfilID) }
        if propuestoDelCorreo, delCorreo != nil {
            // Solo quien acepta leer Gmail en esta conexión deja que el correo
            // usado siga las reglas de la lectura (por ejemplo, la papelera).
            if !(leerSiempre && Self.alActivarLectura?(perfilID) == true) { delCorreo?.mensaje = nil }
        }
        resolver(limpio, mensaje: delCorreo?.mensaje, llegada: delCorreo?.llegada)
    }

    func cancelar() { resolver(nil) }

    /// Detiene el envío automático para revisar o cambiar el código.
    func detenerEnvio() { envioAutomatico = nil }

    /// Respuesta de `nuvex code` (un asistente o la Terminal).
    func recibirExterno(_ texto: String) -> Bool {
        let limpio = Self.limpiar(texto)
        guard ExtractorCodigo.codigoValido(limpio), continuacion != nil else { return false }
        Log.escribir("código de \(perfilID) recibido desde la Terminal")
        resolver(limpio)
        return true
    }

    private func resolver(_ resultado: String?, mensaje: MensajeCodigoGmail? = nil, llegada: Date? = nil) {
        guard let continuacion else { return }
        self.continuacion = nil
        tareas.forEach { $0.cancel() }
        tareas.removeAll()
        vigilancia?.cancel()
        vigilancia = nil
        lectura?.cancel()
        lectura = nil
        tareaLectura?.cancel()
        tareaLectura = nil
        codigo = ""
        envioAutomatico = nil
        codigoDelCorreo = nil
        propuestoDelCorreo = false
        if Self.abiertas[perfilID] === self { Self.abiertas[perfilID] = nil }
        NotificationCenter.default.post(name: .solicitudCodigoCambio, object: perfilID)
        VentanaCodigo.cerrar(self)
        continuacion.resume(returning: resultado.map { EntregaCodigo(codigo: $0, mensaje: mensaje, llegada: llegada) })
    }

    /// Misma regla que el lector y la Terminal, sin alterar tokens alfanuméricos.
    nonisolated static func limpiar(_ texto: String) -> String {
        ExtractorCodigo.normalizar(texto)
    }
}

extension Notification.Name {
    static let solicitudCodigoCambio = Notification.Name("NuvexSolicitudCodigoCambio")
}

// MARK: - Ventana

@MainActor
enum VentanaCodigo {
    private static var paneles: [String: NSPanel] = [:]
    private static var delegados: [String: Delegado] = [:]

    static func traerAlFrente(_ id: String) {
        guard let panel = paneles[id] else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Cerrar la ventana con el botón rojo equivale a Cancelar.
    private final class Delegado: NSObject, NSWindowDelegate {
        weak var solicitud: SolicitudCodigo?
        let indice: Int
        private(set) var altoContenido: CGFloat?

        init(_ solicitud: SolicitudCodigo, indice: Int) {
            self.solicitud = solicitud
            self.indice = indice
        }

        @MainActor
        func medir(_ alto: CGFloat, panel: NSPanel) {
            guard alto > 0, alto != altoContenido else { return }
            let indiceInicial = altoContenido == nil ? indice : nil
            altoContenido = alto
            VentanaCodigo.ajustar(panel, altoContenido: alto, indice: indiceInicial)
        }
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated { solicitud?.cancelar() }
        }

        func windowDidChangeScreen(_ notification: Notification) {
            guard let panel = notification.object as? NSPanel else { return }
            MainActor.assumeIsolated {
                VentanaCodigo.ajustar(panel, altoContenido: altoContenido)
            }
        }
    }

    static func mostrar(_ solicitud: SolicitudCodigo) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Tamano.codigoAnchoIdeal,
                                                height: Tamano.codigoAltoIdeal),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        // El código pertenece a una operación en curso: debe seguir visible
        // sobre las ventanas normales aunque la persona cambie de aplicación.
        // `.floating` no invade los niveles reservados de menús y alertas de
        // macOS, a diferencia de niveles globales más agresivos.
        panel.level = GeometriaVentanaCodigo.nivelVentana
        panel.isFloatingPanel = GeometriaVentanaCodigo.esPanelFlotante
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isRestorable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.title = "Código para «\(solicitud.nombre)»"
        let anterior = paneles[solicitud.perfilID]
        let indice = paneles.count - (anterior == nil ? 0 : 1)
        let delegado = Delegado(solicitud, indice: indice)
        let contenido = NSHostingController(rootView: PanelCodigoView(solicitud: solicitud) { [weak panel, weak delegado] alto in
            guard let panel else { return }
            delegado?.medir(alto, panel: panel)
        })
        // El panel limita el marco a la pantalla. SwiftUI mide el contenido desplazable.
        contenido.sizingOptions = []
        panel.contentViewController = contenido
        panel.delegate = delegado
        delegados[solicitud.perfilID] = delegado
        anterior?.close()
        paneles[solicitud.perfilID] = panel
        ajustar(panel, altoContenido: delegado.altoContenido, indice: indice)
        contenido.view.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private static func ajustar(_ panel: NSPanel, altoContenido: CGFloat?, indice: Int? = nil) {
        let punto = NSEvent.mouseLocation
        let pantalla = panel.screen
            ?? NSScreen.screens.first(where: { NSMouseInRect(punto, $0.frame, false) })
            ?? NSApp.keyWindow?.screen
            ?? NSScreen.main
        guard let area = pantalla?.visibleFrame else { return }
        let actual = panel.frame
        let ancho = indice == nil ? max(Tamano.codigoAnchoMinimo, actual.width) : Tamano.codigoAnchoIdeal
        let alto = altoContenido.map {
            panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: ancho, height: $0)).height
        } ?? Tamano.codigoAltoIdeal
        let marco = GeometriaVentanaCodigo.marco(
            areaVisible: area,
            tamanoIdeal: NSSize(width: ancho, height: alto),
            indice: indice ?? 0,
            esquinaSuperior: indice == nil ? NSPoint(x: actual.minX, y: actual.maxY) : nil
        )
        panel.minSize = NSSize(width: min(Tamano.codigoAnchoMinimo, marco.width), height: marco.height)
        panel.maxSize = NSSize(width: max(marco.width, min(Tamano.codigoAnchoIdeal, area.width - 2 * Espacio.xxxl)),
                               height: max(marco.height, area.height - 2 * Espacio.xxxl))
        if marco != actual { panel.setFrame(marco, display: true) }
    }

    static func cerrar(_ solicitud: SolicitudCodigo) {
        guard let panel = paneles.removeValue(forKey: solicitud.perfilID) else { return }
        panel.delegate = nil
        delegados[solicitud.perfilID] = nil
        panel.close()
    }
}

struct PanelCodigoView: View {
    @ObservedObject var solicitud: SolicitudCodigo
    var alMedir: (CGFloat) -> Void = { _ in }
    @FocusState private var enfocado: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: Espacio.l) {
                VStack(spacing: Espacio.xs) {
                    Text("Código para «\(solicitud.nombre)»")
                        .font(Tipo.encabezado)
                        .accessibilityAddTraits(.isHeader)
                    Text("El servidor pidió un código de verificación. Nuvex no lo guarda.")
                        .font(Tipo.apoyo)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                TextField("Código", text: $solicitud.codigo, prompt: Text("Escribe o pega el código"))
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .focused($enfocado)
                    .onSubmit { solicitud.enviar() }
                    .accessibilityLabel("Código de verificación para \(solicitud.nombre)")
                estadoCorreo
                HStack(spacing: Espacio.m) {
                    Button("Cancelar", role: .cancel) { solicitud.cancelar() }
                        .keyboardShortcut(.cancelAction)
                    Button("Enviar código") { solicitud.enviar() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!ExtractorCodigo.codigoValido(SolicitudCodigo.limpiar(solicitud.codigo)))
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Espacio.xxxl)
            .padding(.top, Espacio.s)
            .padding(.bottom, Espacio.xxl)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: { ceil($0.size.height) }, action: alMedir)
        }
        .frame(idealWidth: Tamano.codigoAnchoIdeal, idealHeight: Tamano.codigoAltoIdeal)
        .onAppear { enfocado = true }
        // Si el correo se retrasa, el campo queda listo para escribirlo.
        .onChange(of: solicitud.tardando) { _, tarda in if tarda { enfocado = true } }
    }

    @ViewBuilder
    private var estadoCorreo: some View {
        switch solicitud.estadoCorreo {
        case .noConfigurado:
            EmptyView()
        case .buscando(let desde, let cuenta, let aviso):
            VStack(alignment: .leading, spacing: Espacio.xs) {
                TimelineView(.periodic(from: desde, by: 1)) { contexto in
                    let segundos = max(0, Int(contexto.date.timeIntervalSince(desde)))
                    HStack(spacing: Espacio.s) {
                        ProgressView().controlSize(.small)
                        Text("Buscando en \(cuenta)… \(segundos / 60):\(String(format: "%02d", segundos % 60))")
                            .monospacedDigit()
                    }
                    .font(Tipo.apoyo)
                    .foregroundStyle(.secondary)
                }
                if let aviso {
                    Text("\(aviso.titulo). Reintentando…")
                        .font(Tipo.apoyo)
                } else if solicitud.tardando {
                    Text("Está tardando más de lo habitual. Puedes escribirlo a mano.")
                        .font(Tipo.apoyo)
                        .foregroundStyle(Paleta.avisoTexto)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let habitual = solicitud.habitual {
                    Text("Suele llegar en \(habitual) s.")
                        .font(Tipo.apoyo)
                        .foregroundStyle(.secondary)
                }
            }
        case .encontrado(let remitente):
            if solicitud.propuestoDelCorreo {
                VStack(spacing: Espacio.s) {
                    Label("Llegó a tu Gmail desde \(remitente)", systemImage: "envelope")
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Leerlo de Gmail las próximas veces", isOn: $solicitud.leerSiempre)
                        .toggleStyle(.checkbox)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(Tipo.apoyo)
            } else if solicitud.envioAutomatico != nil {
                VStack(spacing: Espacio.xs) {
                    Label("Código recibido de \(remitente). Enviando…", systemImage: "checkmark.circle")
                    Button("Revisar") { solicitud.detenerEnvio() }
                        .buttonStyle(.link)
                }
                .font(Tipo.apoyo)
            } else {
                Label("Código recibido de \(remitente)", systemImage: "checkmark.circle")
                    .font(Tipo.apoyo)
            }
        case .sinResultado(let mensaje):
            VStack(spacing: Espacio.xs) {
                Label(mensaje, systemImage: "envelope.badge")
                Button("Volver a buscar") { solicitud.reintentarCorreo() }
                    .buttonStyle(.link)
            }
            .font(Tipo.apoyo)
        case .ambiguo(let mensaje):
            Label(mensaje, systemImage: "questionmark.circle")
                .font(Tipo.apoyo)
                .fixedSize(horizontal: false, vertical: true)
        case .problema(let problema):
            VStack(spacing: Espacio.s) {
                Label(tituloCorreo(problema), systemImage: "exclamationmark.triangle")
                    .font(Tipo.cuerpoEnfasis)
                Text("Puedes introducir el código manualmente.")
                    .foregroundStyle(.secondary)
                VStack(spacing: Espacio.xs) {
                    switch problema.accion {
                    case .conexion:
                        Button("Revisar conexión") { AppActual.abrirAjustes(pagina: .conexion(solicitud.perfilID)) }
                    case .cuentaGoogle:
                        // Vuelve a la conexión al resolverlo; el código se puede seguir escribiendo aquí.
                        Button("Abrir Cuenta de Google") { OrigenGmail.shared.configurar(desde: solicitud.perfilID) }
                    case .activarAPI:
                        Button("Revisar acceso en Google…") { NSWorkspace.shared.open(ProblemaGmail.consolaGmailAPI) }
                    case .reintentar:
                        EmptyView()
                    }
                    Button("Volver a buscar") { solicitud.reintentarCorreo() }
                }
                .buttonStyle(.link)
            }
            .font(Tipo.apoyo)
        }
    }

    private func tituloCorreo(_ problema: ProblemaGmail) -> String {
        switch problema {
        case .apiDesactivada: "Gmail necesita configuración"
        case .clienteNoValido: "No se pudo usar la cuenta de Google"
        case .inicioPendiente: "Completa el inicio de sesión en el navegador"
        case .llaveroNoDisponible: "Recupera el acceso al Llavero en Cuenta de Google"
        default: problema.titulo
        }
    }
}
