import AppKit
import SwiftUI

/// Páginas de Ajustes. La barra lateral muestra las conexiones, «Códigos por
/// correo» (`cuentaGoogle`), Automatización y General; el resto son páginas de
/// General y, mientras se ven, General sigue marcada en la barra lateral.
enum PaginaAjustes: Hashable {
    case general
    case actualizacion
    case automatizacion
    case cuentaGoogle
    case ayudante
    case copias
    case diagnostico
    case conexion(String)

    /// Página que pertenece a General y se abre desde ella.
    var deGeneral: Bool {
        switch self {
        case .actualizacion, .ayudante, .copias, .diagnostico: return true
        case .general, .automatizacion, .cuentaGoogle, .conexion: return false
        }
    }
}

/// Borradores de Ajustes. Viven fuera de la ventana para que cerrarla no
/// pierda los cambios sin guardar; las contraseñas escritas sí se descartan.
@MainActor
final class BorradoresAjustes: ObservableObject {
    @Published var drafts: [VPNProfile] = []
    @Published var passwords: [String: String] = [:]
    @Published var seleccion: PaginaAjustes? = .general
    /// Conexiones en las que se pulsó Guardar con datos incompletos.
    @Published var intentos: Set<String> = []
    /// Campos editados ("id.campo"): sus avisos se muestran después de escribir.
    @Published var tocados: Set<String> = []
    @Published var editandoContrasena: Set<String> = []
    private var ultimosGuardados: [VPNProfile] = []

    /// Incorpora los perfiles guardados sin pisar ediciones pendientes ni
    /// conexiones nuevas que aún no se guardaron.
    func sincronizar(con guardados: [VPNProfile]) {
        let anteriores = ultimosGuardados
        var resultado: [VPNProfile] = []
        for guardado in guardados {
            let base = guardado.normalizado
            if let borrador = drafts.first(where: { $0.id == guardado.id }),
               let previo = anteriores.first(where: { $0.id == guardado.id }),
               borrador != previo.normalizado, borrador != base {
                resultado.append(borrador)
            } else {
                resultado.append(base)
            }
        }
        for borrador in drafts where !guardados.contains(where: { $0.id == borrador.id })
            && !anteriores.contains(where: { $0.id == borrador.id }) {
            resultado.append(borrador)
        }
        drafts = resultado
        ultimosGuardados = guardados
        if case .conexion(let id) = seleccion, !drafts.contains(where: { $0.id == id }) {
            seleccion = drafts.first.map { .conexion($0.id) } ?? .general
        }
    }

    func descartar(_ id: String) {
        drafts.removeAll { $0.id == id }
        Preferencias.shared.olvidarConexion(id)
        limpiar(id)
        if seleccion == .conexion(id) { seleccion = drafts.first.map { .conexion($0.id) } ?? .general }
    }

    func revertir(_ id: String, a guardado: VPNProfile) {
        if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i] = guardado.normalizado }
        limpiar(id)
    }

    func limpiar(_ id: String) {
        passwords[id] = nil
        intentos.remove(id)
        editandoContrasena.remove(id)
        tocados = tocados.filter { !$0.hasPrefix(id + ".") }
    }

    func tieneCambios(_ perfil: VPNProfile, guardados: [VPNProfile]) -> Bool {
        guard let guardado = guardados.first(where: { $0.id == perfil.id }) else { return true }
        return perfil != guardado || !(passwords[perfil.id] ?? "").isEmpty
    }
}

// MARK: - Ventana de Ajustes

struct ConfigurationView: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject var borradores: BorradoresAjustes
    @ObservedObject private var salud = SaludNuvex.shared
    @State private var pendingDeletion: String?

    private var busy: Bool { modelo.guardandoConfiguracion || modelo.instalandoAyudante }

    var body: some View {
        NavigationSplitView {
            // La barra lateral es la navegación de Ajustes: no se oculta. El
            // botón se quita en su propia columna; en la vista dividida no surte
            // efecto y dejaba una franja vacía bajo el título.
            barraLateral
                .navigationSplitViewColumnWidth(min: 210, ideal: 235, max: 300)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detalle.volverAGeneral(borradores)
        }
        .background(BarraDeUnaFila())
        .frame(minWidth: 780, minHeight: 580)
        .onAppear {
            borradores.sincronizar(con: modelo.profiles)
            aplicarDestino(modelo.settingsTargetID)
            aplicarPagina(modelo.paginaDestino)
            if borradores.seleccion == nil {
                borradores.seleccion = borradores.drafts.first.map { .conexion($0.id) } ?? .general
            }
            modelo.cargarConfiguracion()
        }
        .task { await salud.refrescar(modelo) }
        .onDisappear {
            // Las contraseñas escritas no se conservan con la ventana cerrada.
            borradores.passwords.removeAll()
            borradores.editandoContrasena.removeAll()
        }
        .onChange(of: modelo.profiles) { _, nuevos in borradores.sincronizar(con: nuevos) }
        .onChange(of: modelo.settingsTargetID) { _, id in aplicarDestino(id) }
        .onChange(of: modelo.paginaDestino) { _, pagina in aplicarPagina(pagina) }
        .confirmationDialog(tituloEliminacion, isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )) {
            Button("Eliminar", role: .destructive) {
                if let id = pendingDeletion { eliminar(id) }
                pendingDeletion = nil
            }
        } message: {
            Text(mensajeEliminacion)
        }
    }

    private func aplicarDestino(_ id: String?) {
        guard let id else { return }
        if borradores.drafts.contains(where: { $0.id == id }) { borradores.seleccion = .conexion(id) }
        modelo.settingsTargetID = nil
    }

    private func aplicarPagina(_ pagina: PaginaAjustes?) {
        guard let pagina else { return }
        borradores.seleccion = pagina
        modelo.paginaDestino = nil
    }

    private var tituloEliminacion: String {
        let nombre = borradores.drafts.first { $0.id == pendingDeletion }?.name ?? ""
        return nombre.isEmpty ? "¿Eliminar esta conexión?" : "¿Eliminar «\(nombre)»?"
    }

    private var mensajeEliminacion: String {
        guard let id = pendingDeletion, modelo.profiles.contains(where: { $0.id == id }) else {
            return "Se descartará la conexión que aún no guardaste."
        }
        return "Se borrarán la conexión y su contraseña del Llavero. No se puede deshacer."
    }

    private func eliminar(_ id: String) {
        if modelo.profiles.contains(where: { $0.id == id }) {
            borradores.limpiar(id)
            modelo.eliminarConexion(id)
        } else {
            borradores.descartar(id)
        }
    }

    private func puedeEliminar(_ id: String) -> Bool {
        guard modelo.profiles.contains(where: { $0.id == id }) else { return true }
        return !busy && !modelo.hayAlgunaConectada
    }

    // MARK: Barra lateral

    /// En las páginas de General, General sigue marcada en la barra lateral.
    private var seleccionLateral: Binding<PaginaAjustes?> {
        Binding(get: { borradores.seleccion.map { $0.deGeneral ? .general : $0 } },
                set: { borradores.seleccion = $0 })
    }

    private var barraLateral: some View {
        List(selection: seleccionLateral) {
            Section("Conexiones") {
                ForEach(borradores.drafts) { perfil in
                    filaLateral(perfil)
                        .tag(PaginaAjustes.conexion(perfil.id))
                        .contextMenu { menuContextual(perfil) }
                }
                // Misma alta que el primer uso, el panel y ⌘N: guarda y conecta.
                Button { Bienvenida.mostrar(modelo: modelo, nueva: true) } label: {
                    Label { Text("Añadir conexión") } icon: { IconoCuadrado(simbolo: "plus", color: Paleta.neutro) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Paleta.textoSecundario)
                .disabled(borradores.drafts.count >= 64 || busy)
            }
            Section("Nuvex") {
                Label { Text("Códigos por correo") } icon: { IconoCuadrado(simbolo: "envelope.fill", color: Paleta.iconoCorreo) }
                    .foregroundStyle(colorTextoLateral(.cuentaGoogle))
                    .tag(PaginaAjustes.cuentaGoogle)
                Label { Text("Automatización") } icon: { IconoCuadrado(simbolo: "terminal.fill", color: Paleta.grafito) }
                    .foregroundStyle(colorTextoLateral(.automatizacion))
                    .tag(PaginaAjustes.automatizacion)
                FilaGeneralLateral(actualizaciones: modelo.actualizaciones, atencion: !salud.estado(modelo).listo,
                                   color: colorTextoLateral(.general))
                    .tag(PaginaAjustes.general)
            }
        }
        .listStyle(.sidebar)
    }

    /// Las etiquetas dibujadas a medida no heredan siempre el color de texto
    /// de la selección de una barra lateral (en especial al capturarla fuera
    /// de pantalla). Se usa el color semántico de AppKit para mantener el
    /// contraste con cualquier color de acento y estado de la ventana.
    private func colorTextoLateral(_ pagina: PaginaAjustes) -> Color {
        Color(nsColor: seleccionLateral.wrappedValue == pagina ? .alternateSelectedControlTextColor : .labelColor)
    }

    private func filaLateral(_ perfil: VPNProfile) -> some View {
        let pagina = PaginaAjustes.conexion(perfil.id)
        let cambios = borradores.tieneCambios(perfil, guardados: modelo.profiles)
        let guardado = modelo.profiles.contains { $0.id == perfil.id }
        let subtitulo: String = {
            if !guardado { return "Sin guardar" }
            if cambios { return "Cambios sin guardar" }
            if !perfil.enabled { return "Oculta · " + (perfil.server.isEmpty ? "sin servidor" : perfil.server) }
            return perfil.server.isEmpty ? "Sin servidor" : perfil.server
        }()
        return HStack(spacing: Espacio.m) {
            IconoCuadrado(simbolo: "lock.fill", color: ColorConexion.para(perfil.id))
            VStack(alignment: .leading, spacing: 0) {
                Text(perfil.name.isEmpty ? "Nueva conexión" : perfil.name).lineLimit(1)
                Text(subtitulo)
                    .font(Tipo.nota)
                    .foregroundStyle(Color(nsColor: borradores.seleccion == pagina
                                           ? .alternateSelectedControlTextColor : .secondaryLabelColor))
                    .lineLimit(1)
            }
            Spacer(minLength: Espacio.xs)
            if requiereAtencion(perfil.id) {
                Indicador(color: Paleta.aviso).accessibilityLabel("Necesita atención")
            }
        }
        .foregroundStyle(colorTextoLateral(pagina))
    }

    /// Solo se marca lo que necesita a la persona; una conexión activa ya se
    /// ve en su página y en la barra de menús.
    private func requiereAtencion(_ id: String) -> Bool {
        guard let vpn = modelo.vpns.first(where: { $0.id == id }), !vpn.connected else { return false }
        if modelo.desconexiones[id] != nil || modelo.passwordStatuses[id] == .missing || !vpn.configured { return true }
        if case .error = modelo.estado(vpn) { return true }
        return false
    }

    @ViewBuilder
    private func menuContextual(_ perfil: VPNProfile) -> some View {
        if let vpn = modelo.vpns.first(where: { $0.id == perfil.id }), vpn.enabled {
            if vpn.connected {
                Button("Desconectar") { modelo.desconectar(vpn) }
            } else {
                Button("Conectar") { modelo.conectar(vpn) }
                    .disabled(borradores.tieneCambios(perfil, guardados: modelo.profiles) || busy)
            }
            Divider()
        }
        if modelo.profiles.contains(where: { $0.id == perfil.id }) {
            Button("Exportar…") { VentanaExportar.mostrar(modelo: modelo, preseleccion: perfil.id) }
        }
        Button("Eliminar…", role: .destructive) { pendingDeletion = perfil.id }
            .disabled(!puedeEliminar(perfil.id))
    }

    // MARK: Detalle

    @ViewBuilder
    private var detalle: some View {
        switch borradores.seleccion {
        case .conexion(let id):
            if let indice = borradores.drafts.firstIndex(where: { $0.id == id }) {
                DetalleConexion(modelo: modelo, borradores: borradores,
                                perfil: $borradores.drafts[indice],
                                alEliminar: { pendingDeletion = id },
                                puedeEliminar: puedeEliminar(id))
                    .id(id)
            } else {
                AjustesGenerales(modelo: modelo, borradores: borradores)
            }
        case .actualizacion:
            Group {
                if let actualizaciones = modelo.actualizaciones {
                    ActualizacionSoftwareView(actualizaciones: actualizaciones)
                } else {
                    Text("Nuvex \(InfoVersion.actual.descripcion)").foregroundStyle(Paleta.textoSecundario)
                }
            }
            .navigationTitle("Actualización de software")
        case .ayudante:
            AjustesAyudante(modelo: modelo)
        case .automatizacion:
            AjustesAutomatizacion(modelo: modelo)
        case .copias:
            Form { SeccionCopias(modelo: modelo) }
                .formularioNuvex()
                .navigationTitle("Copias de seguridad")
        case .diagnostico:
            AjustesDiagnostico(modelo: modelo, borradores: borradores)
        case .cuentaGoogle:
            AjustesCuentaGoogle(modelo: modelo)
        case .general, nil:
            AjustesGenerales(modelo: modelo, borradores: borradores)
        }
    }
}

/// La ventana de Ajustes usa el estilo de preferencias, que pone los botones
/// en una fila aparte bajo el título; `windowToolbarStyle` no lo cambia en esta
/// escena. Con el estilo unificado, el botón para volver de las páginas de
/// General comparte fila con el título, como en Ajustes del Sistema.
private struct BarraDeUnaFila: NSViewRepresentable {
    final class Vista: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.styleMask.contains(.titled) else { return }
            window.toolbarStyle = .unified
        }
    }
    func makeNSView(context: Context) -> Vista { Vista() }
    func updateNSView(_ vista: Vista, context: Context) {}
}

// MARK: - General

private struct AjustesGenerales: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject var borradores: BorradoresAjustes
    @ObservedObject private var salud = SaludNuvex.shared
    @AppStorage("avisarDesconexion", store: EntornoNuvex.defaults) private var avisarDesconexion = true
    @AppStorage("reconectarAutomaticamente", store: EntornoNuvex.defaults) private var reconectarAutomaticamente = false
    @AppStorage("avanzadoAbierto", store: EntornoNuvex.defaults) private var avanzadoAbierto = false
    @State private var inicioActivo = false
    @State private var inicioPendiente = false
    @State private var errorInicio: String?
    @State private var errorConfirmacion: String?

    private func leerInicio() {
        inicioActivo = InicioDeSesion.activo
        inicioPendiente = InicioDeSesion.requiereAprobacion
    }

    private func abrir(_ pagina: PaginaAjustes) { borradores.seleccion = pagina }

    var body: some View {
        Form {
            if borradores.drafts.isEmpty {
                Section {
                    HStack(spacing: Espacio.l) {
                        LogoNuvex(lado: 40)
                        VStack(alignment: .leading, spacing: Espacio.xxs) {
                            Text("Aún no hay conexiones").font(Tipo.encabezado)
                            Text("Añade el servidor de tu VPN Fortinet, tu usuario y tu contraseña.")
                                .foregroundStyle(Paleta.textoSecundario)
                        }
                        Spacer()
                        Button("Añadir conexión…") { Bienvenida.mostrar(modelo: modelo, nueva: true) }
                            .estiloBoton(.principal)
                    }
                    .padding(.vertical, Espacio.xs)
                }
            } else {
                Section {
                    FilaSalud(modelo: modelo, salud: salud, resolver: resolver)
                    if let errorConfirmacion {
                        Text(errorConfirmacion).font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                    }
                }
            }
            Section {
                Toggle("Abrir Nuvex al iniciar sesión", isOn: Binding(
                    get: { inicioActivo },
                    set: { activar in
                        do { try InicioDeSesion.cambiar(activar); errorInicio = nil }
                        catch {
                            Log.escribir("inicio de sesión: \(error.localizedDescription)")
                            errorInicio = InicioDeSesion.requiereAprobacion ? nil :
                                "macOS no permitió el cambio. Vuelve a intentarlo o revísalo en Ajustes del Sistema › General › Ítems de inicio."
                        }
                        leerInicio()
                    }))
                if inicioPendiente {
                    LabeledContent {
                        Button("Abrir Ajustes del Sistema…") { InicioDeSesion.abrirAjustesDelSistema() }
                    } label: {
                        Text("macOS necesita que lo apruebes en Ítems de inicio.").foregroundStyle(Paleta.avisoTexto)
                    }
                }
                if let errorInicio {
                    Text(errorInicio).foregroundStyle(Paleta.errorTexto).textSelection(.enabled)
                }
                Toggle("Avisar si una VPN se desconecta", isOn: $avisarDesconexion)
                if avisarDesconexion { EstiloAvisos(soloSiRequiereAccion: true) }
                Toggle(isOn: $reconectarAutomaticamente) {
                    Text("Reconectar si se cae la conexión")
                    Text("Un intento cuando vuelva la red.")
                }
            }
            Section {
                FilaActualizaciones(actualizaciones: modelo.actualizaciones) { abrir(.actualizacion) }
            }
            Section {
                Desplegable("Avanzado", abierto: $avanzadoAbierto) {
                    FilaAvanzado(titulo: "Ayudante de red", detalle: "Crea el túnel con permisos de administrador.",
                                 simbolo: "shield.lefthalf.filled", color: Paleta.iconoAyudante,
                                 valor: estadoAyudante) { abrir(.ayudante) }
                    FilaConIcono(titulo: "Copias de seguridad", simbolo: "archivebox.fill") {
                        Button("Restaurar…") { abrir(.copias) }
                        Button("Exportar…") { VentanaExportar.mostrar(modelo: modelo) }
                            .disabled(modelo.profiles.isEmpty)
                    }
                    FilaConIcono(titulo: "Diagnóstico", simbolo: "waveform.path.ecg") {
                        Button("Detalles…") { abrir(.diagnostico) }
                        Button("Abrir registro") { Log.mostrar() }
                    }
                }
            }
        }
        .formularioNuvex()
        .navigationTitle("General")
        .onAppear(perform: leerInicio)
        .task { await salud.refrescar(modelo) }
    }

    private var estadoAyudante: String {
        if modelo.motivoSinComprobar == .ayudanteNoResponde { return "No responde" }
        switch modelo.ayudanteListo {
        case true?: return "Al día"
        case false?: return modelo.profiles.isEmpty ? "Sin instalar" : "Necesita actualizarse"
        case nil: return "Sin comprobar"
        }
    }

    private func resolver(_ destino: PendienteCapacidad.Destino) {
        switch destino {
        case .campo(let id, let campo):
            modelo.campoDestino = DestinoCampo(id: id, campo: campo)
            abrir(.conexion(id))
        case .ayudante: abrir(.ayudante)
        case .cuentaGoogle: abrir(.cuentaGoogle)
        case .automatizacion: abrir(.automatizacion)
        case .recuperarCuentaGoogle:
            abrir(.cuentaGoogle)
            AccionesCuentaGoogle.recuperar()
        case .iniciarSesionGoogle:
            abrir(.cuentaGoogle)
            AccionesCuentaGoogle.iniciarSesion()
        case .repararComando, .mostrarComando, .prepararAyudante, .comprobarAyudante, .prepararIntegracion:
            guard let reparacion = destino.reparacion else { return }
            errorConfirmacion = nil
            salud.resolver(modelo) {
                errorConfirmacion = await DiagnosticoLocal.reparar(reparacion, modelo: modelo)
            }
        case .contrasenas(let id):
            errorConfirmacion = nil
            guard let perfil = modelo.profiles.first(where: { $0.id == id }) else { return }
            salud.resolver(modelo) {
                do {
                    _ = try await VPNModel.leerDelLlavero(id: perfil.id, name: perfil.name,
                        reason: "Comprobar el acceso de Nuvex a la contraseña de \(perfil.name)")
                } catch { errorConfirmacion = error.localizedDescription }
            }
        case .confirmacionInicial:
            errorConfirmacion = nil
            salud.resolver(modelo) {
                do { try await VPNModel.confirmarUsoInicial(razon: "Confirmar el uso de las contraseñas guardadas en Nuvex") }
                catch { errorConfirmacion = error.localizedDescription }
            }
        }
    }
}

/// Fila de General que abre su página: icono, título, explicación y estado.
private struct FilaAvanzado<Valor: View>: View {
    let titulo: String
    var detalle: String?
    let simbolo: String
    let color: Color
    let valorAccesible: String
    let valor: Valor
    let accion: () -> Void

    init(titulo: String, detalle: String? = nil, simbolo: String, color: Color, valor: String,
         accion: @escaping () -> Void) where Valor == Text {
        self.init(titulo: titulo, detalle: detalle, simbolo: simbolo, color: color, valorAccesible: valor,
                  accion: accion) { Text(valor).foregroundStyle(Paleta.textoSecundario) }
    }

    init(titulo: String, detalle: String? = nil, simbolo: String, color: Color, valorAccesible: String,
         accion: @escaping () -> Void, @ViewBuilder valor: () -> Valor) {
        self.titulo = titulo
        self.detalle = detalle
        self.simbolo = simbolo
        self.color = color
        self.valorAccesible = valorAccesible
        self.valor = valor()
        self.accion = accion
    }

    var body: some View {
        Button(action: accion) {
            HStack(spacing: Espacio.m) {
                IconoCuadrado(simbolo: simbolo, color: color)
                VStack(alignment: .leading, spacing: Espacio.xxs) {
                    Text(titulo).foregroundStyle(.primary)
                    if let detalle {
                        Text(detalle).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                    }
                }
                Spacer(minLength: Espacio.m)
                valor
                Image(systemName: "chevron.right").font(Tipo.nota).foregroundStyle(Paleta.textoTerciario)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, Espacio.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(titulo): \(valorAccesible)")
        .accessibilityHint(detalle ?? "")
    }
}

/// Fila de General con icono y sus botones a la derecha.
private struct FilaConIcono<Botones: View>: View {
    let titulo: String
    let simbolo: String
    @ViewBuilder let botones: Botones

    var body: some View {
        LabeledContent {
            HStack(spacing: Espacio.m) { botones }
        } label: {
            Label { Text(titulo) } icon: { IconoCuadrado(simbolo: simbolo, color: Paleta.neutro) }
        }
    }
}

/// General en la barra lateral: un punto si falta un permiso y un globo
/// cuando hay una versión nueva o la actualización requiere atención.
private struct FilaGeneralLateral: View {
    let actualizaciones: Actualizaciones?
    let atencion: Bool
    let color: Color

    var body: some View {
        if let actualizaciones {
            Contenido(actualizaciones: actualizaciones, atencion: atencion, color: color)
        } else {
            Fila(atencion: atencion, pendiente: false, color: color)
        }
    }

    private struct Contenido: View {
        @ObservedObject var actualizaciones: Actualizaciones
        let atencion: Bool
        let color: Color
        var body: some View {
            Fila(atencion: atencion, pendiente: actualizaciones.pendiente, color: color)
        }
    }

    private struct Fila: View {
        let atencion: Bool
        let pendiente: Bool
        let color: Color
        var body: some View {
            HStack {
                Label { Text("General") } icon: { IconoCuadrado(simbolo: "gearshape.fill", color: Paleta.neutro) }
                Spacer(minLength: Espacio.xs)
                if atencion {
                    Indicador(color: Paleta.aviso).accessibilityLabel("Necesita atención")
                }
            }
            .foregroundStyle(color)
            .badge(pendiente ? 1 : 0)
        }
    }
}

/// «Actualización de software» en General: abre su página y muestra si está
/// al día o un globo con la versión nueva.
private struct FilaActualizaciones: View {
    let actualizaciones: Actualizaciones?
    let abrirDetalle: () -> Void

    var body: some View {
        if let actualizaciones {
            Contenido(actualizaciones: actualizaciones, abrirDetalle: abrirDetalle)
        } else {
            FilaAvanzado(titulo: "Actualización de software", simbolo: "arrow.triangle.2.circlepath",
                         color: Paleta.neutro, valor: "Nuvex \(InfoVersion.actual.corta)", accion: abrirDetalle)
        }
    }

    private struct Contenido: View {
        @ObservedObject var actualizaciones: Actualizaciones
        let abrirDetalle: () -> Void

        /// Lo que se ve a la derecha: solo afirma «Al día» si se comprobó.
        private var estado: String {
            if let disponible = actualizaciones.disponible { return "Nuvex \(disponible) disponible" }
            if actualizaciones.requiereAtencion { return "Necesita tu atención" }
            switch actualizaciones.estado {
            case .buscando: return "Buscando…"
            case .alDia: return "Al día"
            case .error: return "No se pudo comprobar"
            default: return "Nuvex \(InfoVersion.actual.corta)"
            }
        }

        var body: some View {
            FilaAvanzado(titulo: "Actualización de software", simbolo: "arrow.triangle.2.circlepath",
                         color: Paleta.neutro, valorAccesible: estado, accion: abrirDetalle) {
                HStack(spacing: Espacio.s) {
                    Text(estado).foregroundStyle(Paleta.textoSecundario)
                    if actualizaciones.pendiente {
                        Text("1")
                            .font(Tipo.etiqueta).monospacedDigit()
                            .foregroundStyle(.primary)
                            .padding(.horizontal, Espacio.s).padding(.vertical, Espacio.xxs)
                            .background(Capsule().fill(Paleta.rellenoIntenso))
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

/// General › Avanzado › Diagnóstico: el detalle completo de permisos y
/// comprobaciones, la frecuencia de consulta y los archivos de Nuvex.
private struct AjustesDiagnostico: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject var borradores: BorradoresAjustes
    @AppStorage("intervaloRevision", store: EntornoNuvex.defaults) private var intervaloRevision = 5

    private var intervalos: [Int] { Array(Set([2, 5, 10, 30, 60, intervaloRevision])).sorted() }

    var body: some View {
        Form {
            Section("Comprobaciones") {
                ListaDiagnostico(modelo: modelo)
            }
            SeccionPermisosNuvex(modelo: modelo, detalleExpandido: true) { borradores.seleccion = $0 }
            Section("Avisos") {
                EstiloAvisos()
                Picker("Comprobar el estado", selection: $intervaloRevision) {
                    ForEach(intervalos, id: \.self) { segundos in Text("Cada \(segundos) s").tag(segundos) }
                }
                .onChange(of: intervaloRevision) { _, _ in modelo.actualizarIntervalo() }
            }
            Section("Archivos") {
                LabeledContent("Registro de Nuvex") {
                    Button("Mostrar en Consola") { Log.mostrar() }
                }
                LabeledContent("Archivo de conexiones") {
                    Button("Mostrar en Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Paths.perfiles)])
                    }
                    .disabled(!FileManager.default.fileExists(atPath: Paths.perfiles))
                }
            }
        }
        .formularioNuvex()
        .navigationTitle("Diagnóstico")
    }
}

private extension View {
    /// El botón para volver a General está en todas las páginas, como en
    /// Ajustes del Sistema, y solo se activa en las páginas de General ›
    /// Avanzado. Así la barra conserva su altura y el título no se desplaza
    /// al cambiar de página.
    func volverAGeneral(_ borradores: BorradoresAjustes) -> some View {
        toolbar {
            ToolbarItem(placement: .navigation) {
                Button { borradores.seleccion = .general } label: { Image(systemName: "chevron.backward") }
                    .help("Volver a General")
                    .accessibilityLabel("Volver a General")
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(borradores.seleccion?.deGeneral != true)
            }
        }
    }
}

/// Estilo actual de los avisos de Nuvex y cómo cambiarlo.
private struct EstiloAvisos: View {
    /// En General solo aparece cuando hace falta hacer algo.
    var soloSiRequiereAccion = false
    @State private var estilo: VPNNotifications.Estilo?

    private var requiereAccion: Bool { estilo?.requiereAccion ?? false }

    var body: some View {
        Group {
            if !soloSiRequiereAccion || requiereAccion { contenido }
        }
        .task { await leer() }
        // Al volver de Ajustes del Sistema se refleja el cambio.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await leer() }
        }
    }

    private var contenido: some View {
        LabeledContent {
            HStack(spacing: Espacio.m) {
                Button("Probar") { VPNNotifications.shared.prueba() }
                    .disabled(estilo == nil || estilo == .noDisponible || estilo == .desactivados || estilo == .sinAutorizar)
                if estilo == .sinAutorizar {
                    Button("Autorizar…") {
                        Task {
                            _ = await VPNNotifications.shared.solicitarAutorizacion()
                            await leer()
                        }
                    }
                } else if let estilo, estilo != .alertas && estilo != .noDisponible {
                    Button(estilo == .desactivados ? "Activar…" : "Cambiar a Alertas…") {
                        NSWorkspace.shared.open(VPNNotifications.ajustesDelSistema)
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text("Estilo de los avisos")
                switch estilo {
                case .sinAutorizar?:
                    Label("Pendiente: autoriza los avisos una sola vez", systemImage: "bell.badge.fill")
                        .font(Tipo.nota).foregroundStyle(Paleta.avisoTexto)
                case .noDisponible?:
                    Text("Sin comprobar: ejecuta una copia empaquetada de Nuvex.")
                        .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                case .alertas?:
                    Label("Alertas: se quedan hasta que los cierras", systemImage: "checkmark.circle.fill")
                        .font(Tipo.nota).foregroundStyle(Paleta.exitoTexto)
                case .banners?:
                    // Una preferencia válida, no un problema: sin color de aviso.
                    Label("Banners: desaparecen a los pocos segundos", systemImage: "bell.fill")
                        .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                case .sinPresentacion?:
                    Label("Solo en el Centro de notificaciones", systemImage: "exclamationmark.triangle.fill")
                        .font(Tipo.nota).foregroundStyle(Paleta.avisoTexto)
                case .desactivados?:
                    Label("Desactivados en Ajustes del Sistema", systemImage: "xmark.octagon.fill")
                        .font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                case nil:
                    Text("Comprobando…").font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                }
            }
        }
    }

    private func leer() async {
        estilo = await VPNNotifications.shared.estilo()
    }
}

// MARK: - Actualizaciones y copias

private struct SeccionCopias: View {
    @ObservedObject var modelo: VPNModel
    @State private var copias: [CopiaSeguridad] = []
    @State private var aRestaurar: CopiaSeguridad?
    @State private var error: String?
    @State private var restaurando = false
    @State private var resultadoRestauracion: ResultadoGuardado?

    private var esMuestra: Bool {
        #if DEBUG
        modelo.esMuestra
        #else
        false
        #endif
    }

    private func cargar() { copias = esMuestra ? [] : Migraciones.copias() }

    var body: some View {
        Section {
            if copias.isEmpty {
                Text("Aún no hay copias. Nuvex guarda una antes de cada actualización.")
                    .foregroundStyle(Paleta.textoSecundario)
            }
            ForEach(copias.prefix(5)) { copia in
                LabeledContent {
                    Button("Restaurar…") { aRestaurar = copia }
                        .disabled(modelo.hayAlgunaConectada || modelo.ocupado || restaurando)
                } label: {
                    VStack(alignment: .leading, spacing: Espacio.xxs / 2) {
                        Text(copia.fecha.formatted(date: .abbreviated, time: .shortened))
                        Text(descripcion(copia)).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                    }
                }
            }
            HStack {
                Button("Exportar cifradas…") { VentanaExportar.mostrar(modelo: modelo) }
                    .disabled(modelo.profiles.isEmpty)
                Button("Importar…") { VentanaImportar.mostrar(modelo: modelo) }
                Button("Crear copia ahora") {
                    do {
                        _ = try Migraciones.crearCopia(etiqueta: "manual", base: Preferencias.directorio,
                                                       perfiles: URL(fileURLWithPath: Paths.perfiles))
                        Migraciones.rotar(base: Preferencias.directorio)
                        error = nil
                    } catch {
                        Log.escribir("copia manual: \(error.localizedDescription)")
                        self.error = "No se pudo crear la copia de seguridad. Comprueba que queda espacio en el disco y vuelve a intentarlo."
                    }
                    cargar()
                }
                .disabled(esMuestra || modelo.ocupado || restaurando)
                Spacer()
                Button("Mostrar en Finder") {
                    let carpeta = Migraciones.carpetaCopias(Preferencias.directorio)
                    NSWorkspace.shared.open(FileManager.default.fileExists(atPath: carpeta.path) ? carpeta : Preferencias.directorio)
                }
                .disabled(esMuestra || !FileManager.default.fileExists(atPath: Preferencias.directorio.path))
            }
            if let error {
                Text(error).foregroundStyle(Paleta.errorTexto).textSelection(.enabled)
            }
            if restaurando {
                HStack(spacing: Espacio.s) { ProgressView().controlSize(.small); Text("Restaurando conexiones…") }
            }
            if let resultado = resultadoRestauracion {
                Label(resultado.completo ? "Restauración completa" : "Restauración con pendientes",
                      systemImage: resultado.completo ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(resultado.completo ? Paleta.exitoTexto : Paleta.avisoTexto)
                Text("Se conservaron tus autorizaciones actuales.").foregroundStyle(Paleta.textoSecundario)
                ForEach(resultado.avisos, id: \.self) { Text($0).foregroundStyle(Paleta.avisoTexto).textSelection(.enabled) }
            }
        } header: {
            Text("Copias de seguridad")
        } footer: {
            Text("Guardan conexiones y ajustes, sin contraseñas. Para una copia completa, exporta tus conexiones cifradas.")
                .foregroundStyle(Paleta.textoSecundario)
        }
        .onAppear(perform: cargar)
        .confirmationDialog("¿Restaurar esta copia?", isPresented: Binding(
            get: { aRestaurar != nil }, set: { if !$0 { aRestaurar = nil } })) {
            Button("Restaurar", role: .destructive) {
                if let copia = aRestaurar {
                    restaurando = true
                    error = nil
                    resultadoRestauracion = nil
                    modelo.restaurarCopia(copia) { resultado in
                        restaurando = false
                        if resultado.resumen.conexiones == .hecho { resultadoRestauracion = resultado }
                        else { error = resultado.avisos.first ?? "No se pudo completar la restauración." }
                        cargar()
                    }
                }
                aRestaurar = nil
                cargar()
            }
        } message: {
            Text("Se restaurarán las conexiones y su lectura de códigos, conservando tus autorizaciones actuales. Las conexiones que no estén en la copia se eliminarán junto con su contraseña. Antes se guarda una copia del estado actual, sin contraseñas.")
        }
    }

    private func descripcion(_ copia: CopiaSeguridad) -> String {
        let conexiones = copia.conexiones == 1 ? "1 conexión" : "\(copia.conexiones) conexiones"
        switch copia.etiqueta {
        case "manual": return "Manual · \(conexiones)"
        case "antes-de-restaurar": return "Antes de restaurar · \(conexiones)"
        case "vanterior": return "Antes de actualizar · \(conexiones)"
        case let etiqueta where etiqueta.hasPrefix("v"): return "Antes de actualizar desde \(etiqueta) · \(conexiones)"
        default: return conexiones
        }
    }
}

// MARK: - Ayudante de red

private struct AjustesAyudante: View {
    @ObservedObject var modelo: VPNModel

    private var noResponde: Bool { modelo.motivoSinComprobar == .ayudanteNoResponde }

    private var titulo: String {
        if noResponde { return "El ayudante no responde" }
        switch modelo.ayudanteListo {
        case true?: return "Ayudante instalado"
        case false?: return modelo.profiles.isEmpty ? "Sin instalar" : "El ayudante necesita actualizarse"
        // Sin consulta válida no se sabe si falta: no se afirma «Sin instalar».
        case nil: return modelo.profiles.isEmpty ? "Sin instalar" : "Sin comprobar"
        }
    }

    /// Hay conexiones, pero aún no se pudo consultar el ayudante.
    private var desconocido: Bool { !noResponde && modelo.ayudanteListo == nil && !modelo.profiles.isEmpty }

    private var subtitulo: String {
        if noResponde { return "No respondió a la consulta. Prepáralo de nuevo; macOS pedirá autorización." }
        if desconocido { return "Nuvex aún no pudo consultarlo. Compruébalo antes de prepararlo." }
        switch modelo.ayudanteListo {
        case true?:
            let n = modelo.profiles.count
            return n == 1 ? "Al día con 1 conexión" : "Al día con \(n) conexiones"
        case false? where !modelo.profiles.isEmpty:
            return "Se actualizará al guardar cambios o al conectar."
        default:
            return "Se instalará al guardar tu primera conexión."
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: Espacio.l) {
                    IconoCuadrado(simbolo: "shield.lefthalf.filled", color: Paleta.iconoAyudante, lado: Tamano.iconoCabecera)
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text(titulo).font(Tipo.titulo)
                        HStack(spacing: Espacio.s) {
                            Indicador(color: modelo.ayudanteListo == true && !noResponde ? Paleta.exito : Paleta.aviso)
                            Text(subtitulo).foregroundStyle(Paleta.textoSecundario)
                        }
                    }
                    Spacer()
                    if desconocido {
                        Button("Comprobar") { modelo.refrescar() }
                            .estiloBoton(.principal)
                    } else {
                        Button(noResponde ? "Preparar…" : modelo.ayudanteListo == true ? "Reinstalar…" : "Instalar…") { modelo.instalarAyudante() }
                            .estiloBoton(modelo.ayudanteListo == true && !noResponde ? .secundario : .principal)
                            .disabled(modelo.instalandoAyudante || modelo.guardandoConfiguracion || modelo.profiles.isEmpty)
                    }
                }
                .padding(.vertical, Espacio.xs)
                if modelo.instalandoAyudante {
                    HStack(spacing: Espacio.m) {
                        ProgressView().controlSize(.small)
                        Text("Esperando la autorización de macOS…").foregroundStyle(Paleta.textoSecundario)
                    }
                }
                if let mensaje = modelo.mensajeAyudante {
                    Label(mensaje, systemImage: "checkmark.circle.fill").foregroundStyle(Paleta.exitoTexto)
                }
                if let error = modelo.ultimoError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Paleta.errorTexto).textSelection(.enabled)
                }
            }
            Section("Qué hace") {
                Text("Crea el túnel y aplica rutas y DNS con permisos de administrador. Solo acepta las conexiones guardadas en Nuvex y las acciones previstas. macOS pide autorización al instalarlo o actualizarlo y decide si ofrece Touch ID.")
                    .foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Diagnóstico") {
                LabeledContent("Registro de Nuvex") {
                    Button("Mostrar en Consola") { Log.mostrar() }
                }
                LabeledContent("Archivo de conexiones") {
                    Button("Mostrar en Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Paths.perfiles)])
                    }
                    .disabled(!FileManager.default.fileExists(atPath: Paths.perfiles))
                }
            }
        }
        .formularioNuvex()
        .navigationTitle("Ayudante de red")
    }
}

// MARK: - Conexión

private struct DetalleConexion: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject var borradores: BorradoresAjustes
    @Binding var perfil: VPNProfile
    let alEliminar: () -> Void
    let puedeEliminar: Bool
    @ObservedObject private var salud = SaludNuvex.shared
    @FocusState private var foco: CampoConexion?
    @State private var solicitudOpciones = 0
    @State private var solicitudRemitente = 0
    @StateObject private var verificacion = VerificacionServidor()
    @State private var esperandoComprobacion = false
    @State private var avisoComprobacion: String?
    @State private var grupoDeDireccion: String?

    private var id: String { perfil.id }
    private var guardado: VPNProfile? { modelo.profiles.first { $0.id == id } }
    private var esNueva: Bool { guardado == nil }
    private var vpn: VPNStatus? { modelo.vpns.first { $0.id == id } }
    private var busy: Bool { modelo.guardandoConfiguracion || modelo.instalandoAyudante || esperandoComprobacion }

    private var password: Binding<String> {
        Binding(get: { borradores.passwords[id] ?? "" },
                set: { borradores.passwords[id] = $0 })
    }
    private var cambiosDePerfil: Bool { guardado.map { perfil != $0 } ?? true }
    /// Una dirección IPv6 nueva no se guarda; la ya guardada se conserva al
    /// cambiar otros datos (nombre, contraseña, activar o desactivar).
    private var servidorCambiado: Bool {
        guardado.map { IdentidadCredencial.servidorCanonico($0.server) != IdentidadCredencial.servidorCanonico(perfil.server) } ?? true
    }
    private var servidorIPv6Guardado: Bool { Validacion.esIPv6(guardado?.server ?? "") }
    private var hayCambios: Bool { cambiosDePerfil || !password.wrappedValue.isEmpty }
    private var usuarioCambiado: Bool { guardado.map { $0.username != perfil.username } ?? false }
    private var soloEspacios: Bool {
        guard let guardado, usuarioCambiado else { return false }
        return guardado.username.trimmingCharacters(in: .whitespacesAndNewlines) == perfil.username
            && IdentidadCredencial.servidorCanonico(guardado.server) == IdentidadCredencial.servidorCanonico(perfil.server)
    }
    /// La contraseña guardada no sirve para el servidor o el usuario del
    /// formulario (incluida una guardada para otro destino): hay que escribirla.
    private var motivoContrasenaNueva: String? {
        guard !esNueva, !soloEspacios else { return nil }
        return VinculoCredencial.motivoContrasenaNueva(
            anterior: guardado, nuevo: perfil, vinculo: modelo.vinculos[id],
            contrasenaGuardada: modelo.passwordStatuses[id] != .missing)
    }
    private var necesitaContrasena: Bool { motivoContrasenaNueva != nil }

    private var motivo: String? {
        if let motivo = Validacion.motivo(esNueva ? perfil.conNombreSugerido : perfil) { return motivo }
        if Validacion.esIPv6(perfil.server), servidorCambiado { return Validacion.avisoIPv6 }
        if password.wrappedValue.isEmpty, let motivoContrasenaNueva { return motivoContrasenaNueva }
        return bloqueoPorConexion
    }

    /// Cambiar conexiones exige reinstalar el ayudante, y eso no se permite
    /// con túneles activos. Solo la contraseña puede cambiarse conectada.
    private var bloqueoPorConexion: String? {
        guard cambiosDePerfil, let activa = modelo.vpns.first(where: \.connected) else { return nil }
        return "Desconecta «\(activa.name)» para guardar cambios de conexión. La contraseña sí se puede cambiar conectada."
    }

    private func aviso(_ campo: String) -> Bool {
        borradores.intentos.contains(id) || borradores.tocados.contains(id + "." + campo)
    }

    private func guardar() {
        leerDireccion()
        avisoComprobacion = nil
        guard motivo == nil else { borradores.intentos.insert(id); return }
        // Un servidor nuevo o cambiado se comprueba antes de pedir la
        // autorización de administrador; solo un fallo seguro lo detiene.
        guard servidorCambiado || perfil.trust != guardado?.trust, verificacion.activa else { guardarConexion(); return }
        let servidor = perfil.server, trust = perfil.trust
        esperandoComprobacion = true
        Task { @MainActor in
            let veredicto = await verificacion.confirmar(servidor: servidor, trust: trust)
            esperandoComprobacion = false
            // La cadena completada mientras tanto no cambia lo que se pidió.
            completarCadena(veredicto)
            guard perfil.server == servidor, [trust, veredicto?.trustCompletada].contains(perfil.trust) else { return }
            if let veredicto, veredicto.bloquea {
                avisoComprobacion = "Corrige el servidor para guardar."
                foco = .servidor
                return
            }
            if let veredicto, veredicto.pideDecision {
                avisoComprobacion = "Indica si confías en este servidor para guardar."
                return
            }
            guardarConexion()
        }
    }

    private var claveComprobacion: String { [perfil.id, perfil.server, perfil.trust].joined(separator: "|") }

    private func servidorCambio(_ anterior: String, _ nuevo: String) {
        borradores.tocados.insert(id + ".server")
        avisoComprobacion = nil
        if nuevo.count - anterior.count > 1 { leerDireccion() }
        // El intermedio completado era de otro servidor.
        if perfil.trust.hasPrefix(VPNProfile.prefijoIntermedio) { perfil.trust = "system" }
    }

    /// Nuvex completó la cadena del servidor con un intermedio verificado
    /// (nuevo o renovado): se guarda con la conexión. Nunca sustituye una huella.
    private func completarCadena(_ veredicto: VeredictoServidor?) {
        guard let completada = veredicto?.trustCompletada, perfil.confianzaAutomatica,
              perfil.trust != completada else { return }
        perfil.trust = completada
    }

    private func comprobarServidor() {
        let servidor = perfil.server.trimmingCharacters(in: .whitespaces)
        guard !Validacion.vacio(servidor), Validacion.servidorValido(servidor), !Validacion.esIPv6(servidor) else {
            verificacion.olvidar()
            return
        }
        verificacion.solicitar(servidor: servidor, trust: perfil.trust, grupo: grupoDeDireccion)
    }

    /// Igual que en el alta: una dirección pegada se queda en servidor y puerto.
    private func leerDireccion() {
        guard let leida = LecturaServidor.leer(perfil.server) else { return }
        perfil.server = leida.servidor
        if let grupo = leida.grupo, Validacion.vacio(perfil.realm) {
            perfil.realm = grupo
            grupoDeDireccion = grupo
            solicitudOpciones += 1
        }
    }

    /// La huella aceptada al guardar la conexión, mientras el formulario la conserve.
    private var huellaGuardada: String? {
        guard let trust = guardado?.trust, trust.hasPrefix("sha256:"), trust == perfil.trust else { return nil }
        return String(trust.dropFirst(7))
    }

    /// Confiar en el certificado de la tarjeta; se aplica al guardar.
    private func confiar(_ huella: String) {
        perfil.trust = "sha256:" + huella
        avisoComprobacion = nil
    }

    private func accionVerificacion(_ accion: VeredictoServidor.Accion) {
        switch accion {
        case .usarPuerto(let puerto):
            if let direccion = DireccionServidor(perfil.server) { perfil.server = "\(direccion.host):\(puerto)" }
        case .opciones:
            solicitudOpciones += 1
        }
    }

    private func guardarConexion() {
        let idGuardado = id
        modelo.guardarConexion(esNueva ? perfil.conNombreSugerido : perfil, password: password.wrappedValue) { resultado in
            guard resultado.confirmaImportacion([idGuardado]) else { return }
            if case .fallo = resultado.resumen.contrasenas { return }
            borradores.limpiar(idGuardado)
        }
    }

    private func revertir() {
        if let guardado { borradores.revertir(id, a: guardado) } else { borradores.descartar(id) }
    }

    var body: some View {
        formulario
            // Barra del sistema: el formulario se desvanece bajo ella al desplazarse.
            .barraAcciones { barraGuardado }
        .navigationTitle(perfil.name.isEmpty ? "Nueva conexión" : perfil.name)
        .onChange(of: perfil.name) { _, _ in borradores.tocados.insert(id + ".name") }
        .onChange(of: perfil.server, servidorCambio)
        .onChange(of: foco) { anterior, _ in if anterior == .servidor { leerDireccion() } }
        .task(id: claveComprobacion) { comprobarServidor() }
        .onChange(of: verificacion.estado) { _, estado in completarCadena(estado.veredicto) }
        .onChange(of: perfil.username) { _, _ in borradores.tocados.insert(id + ".username") }
        .onChange(of: perfil.trust) { _, _ in borradores.tocados.insert(id + ".trust") }
        .onAppear { aplicarCampo(modelo.campoDestino) }
        .onChange(of: modelo.campoDestino) { _, destino in aplicarCampo(destino) }
    }

    /// Lo pide un aviso («Completar…», «Contraseña…»): abre lo que haga falta y
    /// deja el cursor en el campo, sin pasar por la cabecera.
    private func aplicarCampo(_ destino: DestinoCampo?) {
        guard let destino, destino.id == id else { return }
        modelo.campoDestino = nil
        switch destino.campo {
        case .contrasena: borradores.editandoContrasena.insert(id)
        case .opciones: solicitudOpciones += 1
        case .remitente: solicitudRemitente += 1
        case .nombre, .servidor, .usuario: break
        }
        // El campo existe tras el siguiente ciclo de presentación.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            foco = destino.campo
        }
    }

    // MARK: Cabecera con estado y conexión

    private var cabecera: some View {
        HStack(spacing: Espacio.l) {
            IconoCuadrado(simbolo: "lock.fill", color: ColorConexion.para(id), lado: Tamano.iconoCabecera)
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text(perfil.name.isEmpty ? "Nueva conexión" : perfil.name)
                    .font(Tipo.titulo).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    let (color, texto) = estadoActual
                    HStack(spacing: Espacio.s) {
                        Indicador(color: color)
                        Text(texto)
                            .foregroundStyle(color == Paleta.error || color == Paleta.aviso
                                             ? Paleta.texto(color) : Paleta.textoSecundario)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: Espacio.m)
            botonConexion
        }
    }

    private var estadoActual: (Color, String) {
        if esNueva { return (Paleta.aviso, "Sin guardar") }
        guard let vpn else {
            if !perfil.enabled { return (.secondary, "Oculta en la barra de menús") }
            return modelo.errorConsulta != nil ? (Paleta.aviso, "Estado sin comprobar") : (.secondary, "Desconectada")
        }
        let efectivo = modelo.estadoEfectivo(vpn)
        if !perfil.enabled, case .desconectada = efectivo { return (.secondary, "Oculta en la barra de menús") }
        let color: Color
        switch efectivo {
        case .conectada: color = Paleta.exito
        case .conectando, .esperandoCodigo, .recuperando, .desconectando: color = Paleta.acento
        case .error: color = Paleta.error
        case .sinComprobar, .caida, .faltaContrasena, .faltaConfigurar, .credencialDeOtroDestino,
             .desconexionSinConfirmar: color = Paleta.aviso
        case .desconectada: color = .secondary
        }
        return (color, efectivo.descripcion(autoria: modelo.autorias[vpn.id]))
    }

    /// Misma acción que la fila del panel; en Ajustes, Conectar exige guardar
    /// antes los cambios y lo que se corrige en este formulario no lleva botón.
    @ViewBuilder
    private var botonConexion: some View {
        if let vpn, !esNueva, perfil.enabled || vpn.connected || modelo.conexionEnCurso(id) {
            let efectivo = modelo.estadoEfectivo(vpn)
            switch efectivo.accion {
            case .desconectar:
                Button("Desconectar") { modelo.desconectar(vpn) }.estiloBoton(.secundario)
            case .reintentarDesconexion:
                Button("Reintentar la desconexión") { modelo.desconectar(vpn) }.estiloBoton(.secundario)
            case .ninguna:
                Button(efectivo == .desconectando ? "Desconectando…" : "Comprobando…") {}.estiloBoton(.secundario).disabled(true)
            case .cancelar:
                Button(efectivo == .recuperando ? "Cancelar reconexión" : "Cancelar") { modelo.cancelarConexion(id) }
                    .estiloBoton(.secundario)
            case .introducirCodigo:
                Button("Código…") { VentanaCodigo.traerAlFrente(id) }.estiloBoton(.principal)
            case .comprobar:
                Button("Comprobar estado") { modelo.comprobarEstado(id) }.estiloBoton(.secundario)
            case .prepararAyudante:
                Button("Preparar ayudante…") { modelo.instalarAyudante() }.estiloBoton(.secundario)
                    .disabled(modelo.instalandoAyudante)
            case .ajustes:
                // El problema se corrige en este mismo formulario. Si también
                // puede ser pasajero, se ofrece reintentar sin cambios.
                if case .error(let fallo) = efectivo, fallo.permiteReintentar {
                    Button("Reintentar sin cambios") { modelo.conectar(vpn) }
                        .estiloBoton(.secundario)
                        .disabled(hayCambios || busy || !vpn.configured || modelo.passwordStatuses[id] == .missing
                                  || servidorIPv6Guardado)
                        .help(hayCambios ? "Guarda los cambios antes de conectar."
                              : servidorIPv6Guardado ? Validacion.avisoIPv6 : "Vuelve a conectar con los datos guardados.")
                }
            case .conectar, .reconectar, .reintentar:
                Button(efectivo.accion == .conectar ? "Conectar" : efectivo.accion.titulo) { modelo.conectar(vpn) }
                    .estiloBoton(.principal)
                    .disabled(hayCambios || busy || !vpn.configured || modelo.passwordStatuses[id] == .missing
                              || salud.requierePermiso || servidorIPv6Guardado)
                    .help(hayCambios ? "Guarda los cambios antes de conectar."
                          : servidorIPv6Guardado ? Validacion.avisoIPv6
                          : salud.requierePermiso ? "Permite primero el uso de tus contraseñas en General." : "")
            }
        }
    }

    /// Qué pasó y qué hacer, debajo del estado, cuando el último intento falló.
    private var explicacion: String? {
        guard !esNueva, let vpn, case .error(let fallo) = modelo.estadoEfectivo(vpn) else { return nil }
        return fallo.detalle.isEmpty ? nil : fallo.detalle
    }

    // MARK: Formulario

    private var formulario: some View {
        Form {
            // La cabecera es la primera sección, como en Ayudante y Cuenta de
            // Google: se desplaza con el contenido y comparte sus márgenes.
            Section {
                cabecera.padding(.vertical, Espacio.xs)
                if let explicacion {
                    Text(explicacion).font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            if !esNueva { AvisoCodigoCorreo(perfilID: id, servidor: guardado?.server ?? "") }
            Group {
                Section {
                    TextField(esNueva ? "Nombre (opcional)" : "Nombre", text: $perfil.name,
                              prompt: Text(esNueva ? perfil.conNombreSugerido.name : "Oficina"))
                        .focused($foco, equals: .nombre)
                    if !esNueva && aviso("name") && Validacion.vacio(perfil.name) {
                        AvisoCampo("Ponle un nombre para reconocerla en la barra de menús.")
                    }
                    TextField("Servidor", text: $perfil.server, prompt: Text("vpn.empresa.com"))
                        .textContentType(.URL)
                        .focused($foco, equals: .servidor)
                    if aviso("server") {
                        if perfil.enabled && Validacion.vacio(perfil.server) {
                            AvisoCampo("Indica el servidor Fortinet y, si corresponde, el puerto.")
                        } else if !Validacion.vacio(perfil.server)
                                    && !Validacion.servidorValido(perfil.server.trimmingCharacters(in: .whitespaces)) {
                            AvisoCampo("Escribe una dirección como vpn.empresa.com. Añade :puerto solo si te lo indicaron.")
                        }
                    }
                    // Sin esperar a que se toque el campo: una conexión guardada
                    // o importada con IPv6 no puede conectar.
                    if Validacion.esIPv6(perfil.server)
                        && Validacion.servidorValido(perfil.server.trimmingCharacters(in: .whitespaces)) {
                        AvisoCampo(Validacion.avisoIPv6)
                    }
                    EstadoServidorVista(estado: verificacion.estado, huellaGuardada: huellaGuardada,
                                        alAccion: accionVerificacion, alConfiar: confiar)
                    TextField("Usuario", text: $perfil.username, prompt: Text("usuario"))
                        .textContentType(.username)
                        .focused($foco, equals: .usuario)
                    if aviso("username") && perfil.enabled && Validacion.vacio(perfil.username) {
                        AvisoCampo("Indica el usuario de esta VPN.")
                    }
                    filaContrasena
                }
                SeccionCodigoCorreo(perfilID: id, perfilGuardado: !esNueva, servidor: guardado?.server ?? "",
                                    solicitudRemitente: solicitudRemitente)
                OpcionesServidor(perfil: $perfil, solicitud: solicitudOpciones, grupoDeDireccion: grupoDeDireccion)
                Section {
                    Toggle("Mostrar en la barra de menús", isOn: $perfil.enabled)
                } footer: {
                    Text("Si la ocultas, la conexión se conserva pero no podrás conectarla.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
                Section {
                    HStack {
                        Spacer()
                        Button(esNueva ? "Descartar conexión" : "Eliminar conexión…", role: .destructive, action: alEliminar)
                            .estiloBoton(.destructivo)
                            .disabled(!puedeEliminar)
                            .help(puedeEliminar ? "" : "Desconecta las VPN activas para eliminar conexiones.")
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .disabled(busy)
        }
        .formularioNuvex()
    }

    @ViewBuilder
    private var filaContrasena: some View {
        let editando = esNueva || necesitaContrasena || borradores.editandoContrasena.contains(id)
            || modelo.passwordStatuses[id] == .missing || !password.wrappedValue.isEmpty
        if editando {
            SecureField("Contraseña", text: password,
                        prompt: Text(esNueva || modelo.passwordStatuses[id] == .missing ? "Contraseña de la VPN" : "Nueva contraseña"))
                .focused($foco, equals: .contrasena)
            estadoCredencial
            if borradores.editandoContrasena.contains(id) && !esNueva && !necesitaContrasena {
                Button("Conservar la contraseña guardada") {
                    borradores.passwords[id] = nil
                    borradores.editandoContrasena.remove(id)
                }
                .buttonStyle(.link)
            }
        } else {
            // Como en el prototipo: el estado bajo «Contraseña» y Cambiar… a la derecha.
            LabeledContent {
                Button("Cambiar…") { borradores.editandoContrasena.insert(id) }
            } label: {
                Text("Contraseña")
                estadoCredencial
            }
        }
    }

    @ViewBuilder
    private var estadoCredencial: some View {
        if !password.wrappedValue.isEmpty {
            Label("Se guardará en el Llavero al pulsar Guardar", systemImage: "lock.fill")
                .foregroundStyle(Paleta.textoSecundario)
        } else if soloEspacios {
            Label("Se quitarán los espacios del usuario y se migrará la contraseña al guardar",
                  systemImage: "arrow.right.circle").foregroundStyle(Paleta.avisoTexto)
        } else if let motivoContrasenaNueva {
            Label(motivoContrasenaNueva, systemImage: "key.fill").foregroundStyle(Paleta.avisoTexto)
        } else if !esNueva {
            switch modelo.passwordStatuses[id] {
            case .saved where salud.requierePermiso:
                Label("Esperando tu permiso", systemImage: "key.fill")
                    .foregroundStyle(Paleta.avisoTexto)
            case .saved:
                Label("Guardada en el Llavero", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Paleta.textoSecundario)
                    .symbolRenderingMode(.multicolor)
            case .missing:
                Label("No hay contraseña guardada para este usuario", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Paleta.avisoTexto)
            case .error(let code):
                Label("No se pudo comprobar la contraseña. Desbloquea el Llavero y vuelve a conectar.", systemImage: "exclamationmark.triangle.fill")
                    .help("Diagnóstico del Llavero: \(code)")
                    .foregroundStyle(Paleta.errorTexto)
            case nil:
                HStack(spacing: Espacio.s) { ProgressView().controlSize(.small); Text("Comprobando…").foregroundStyle(Paleta.textoSecundario) }
            }
        }
    }

    // MARK: Barra de guardado

    private var barraGuardado: some View {
        HStack(spacing: Espacio.m) {
            mensajeBarra
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
            Button(esNueva ? "Descartar" : "Revertir", action: revertir)
                .estiloBoton(.secundario)
                .disabled(!hayCambios || busy)
            Button("Guardar", action: guardar)
                .estiloBoton(.principal)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!hayCambios || busy || bloqueoPorConexion != nil)
        }
        .animacion(Movimiento.estandar, value: hayCambios)
    }

    @ViewBuilder
    private var mensajeBarra: some View {
        Group {
            if modelo.guardandoConfiguracion {
                HStack(spacing: Espacio.s) { ProgressView().controlSize(.small); Text("Guardando…") }
                    .foregroundStyle(Paleta.textoSecundario)
            } else if modelo.instalandoAyudante {
                HStack(spacing: Espacio.s) { ProgressView().controlSize(.small); Text("Esperando la autorización de macOS…") }
                    .foregroundStyle(Paleta.textoSecundario)
            } else if esperandoComprobacion {
                HStack(spacing: Espacio.s) {
                    ProgressView().controlSize(.small)
                    Text("Comprobando el servidor antes de guardar…")
                }
                .foregroundStyle(Paleta.textoSecundario)
            } else if let avisoComprobacion {
                Label(avisoComprobacion, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Paleta.avisoTexto)
            } else if borradores.intentos.contains(id), let motivo {
                Label(motivo, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Paleta.avisoTexto)
            } else if !hayCambios, let resumen = modelo.resumenGuardado, resumen.hayProblemas {
                BarraResumenGuardado(modelo: modelo, resumen: resumen)
            } else if let error = modelo.ultimoError {
                Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(Paleta.errorTexto).textSelection(.enabled)
            } else if hayCambios, let bloqueo = bloqueoPorConexion {
                Label(bloqueo, systemImage: "lock.fill").foregroundStyle(Paleta.avisoTexto)
            } else if hayCambios {
                HStack(spacing: Espacio.s) {
                    Indicador(color: Paleta.aviso)
                    Text(cambiosDePerfil ? "Cambios sin guardar · macOS puede pedir autorización para aplicarlos"
                                         : "Contraseña nueva sin guardar")
                        .foregroundStyle(Paleta.textoSecundario)
                }
            } else if let mensaje = modelo.mensajeConfiguracion {
                Label(mensaje, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Paleta.textoSecundario)
                    .symbolRenderingMode(.multicolor)
            } else {
                Text("Sin cambios").foregroundStyle(Paleta.textoTerciario)
            }
        }
        .font(Tipo.apoyo)
        .lineLimit(2)
    }
}

/// Línea de la barra de guardado cuando algo quedó pendiente, con el
/// detalle de cada paso a un clic.
private struct BarraResumenGuardado: View {
    @ObservedObject var modelo: VPNModel
    let resumen: ResumenGuardado
    @State private var detalles = false

    var body: some View {
        HStack(spacing: Espacio.s) {
            Label(resumen.resumen, systemImage: grave ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(grave ? Paleta.errorTexto : Paleta.avisoTexto)
                .lineLimit(1)
            Button("Detalles") { detalles = true }
                .buttonStyle(.link)
                .popover(isPresented: $detalles, arrowEdge: .top) {
                    ListaResumenGuardado(modelo: modelo, resumen: resumen)
                        .padding(Espacio.xl)
                        .frame(width: 380)
                }
        }
    }

    private var grave: Bool { if case .fallo = resumen.conexiones { return true }; return false }
}

/// Cada paso del guardado con su estado y, si quedó algo pendiente, cómo
/// resolverlo. La usan Ajustes y la bienvenida.
struct ListaResumenGuardado: View {
    @ObservedObject var modelo: VPNModel
    let resumen: ResumenGuardado

    var body: some View {
        VStack(alignment: .leading, spacing: Espacio.m) {
            ForEach(resumen.pasos, id: \.titulo) { titulo, paso in
                HStack(alignment: .firstTextBaseline, spacing: Espacio.m) {
                    icono(paso).frame(width: 16)
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text(titulo).fontWeight(.medium)
                        if let detalle = detalle(paso) {
                            Text(detalle).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            if puedeAutorizar {
                Button("Autorizar el ayudante ahora") { modelo.instalarAyudante(desdeGuardado: true) }
                    .disabled(modelo.instalandoAyudante || modelo.guardandoConfiguracion)
            }
        }
    }

    private var puedeAutorizar: Bool {
        switch resumen.ayudante {
        case .fallo, .pendiente: return !modelo.hayAlgunaConectada
        default: return false
        }
    }

    @ViewBuilder
    private func icono(_ paso: ResumenGuardado.Paso) -> some View {
        switch paso {
        case .hecho: Image(systemName: "checkmark.circle.fill").foregroundStyle(Paleta.exito)
        case .enCurso: ProgressView().controlSize(.mini)
        case .pendiente: Image(systemName: "clock.fill").foregroundStyle(Paleta.aviso)
        case .fallo: Image(systemName: "xmark.circle.fill").foregroundStyle(Paleta.error)
        case .noAplica: EmptyView()
        }
    }

    private func detalle(_ paso: ResumenGuardado.Paso) -> String? {
        switch paso {
        case .hecho: return "Hecho."
        case .enCurso: return "En curso…"
        case .pendiente(let texto), .fallo(let texto): return texto
        case .noAplica: return nil
        }
    }
}

private struct AvisoCampo: View {
    let texto: String
    init(_ texto: String) { self.texto = texto }
    var body: some View {
        Label(texto, systemImage: "exclamationmark.triangle.fill")
            .font(Tipo.apoyo)
            .foregroundStyle(Paleta.avisoTexto)
    }
}
