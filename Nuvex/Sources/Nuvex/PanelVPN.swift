import AppKit
import SwiftUI

// MARK: - Fila de una VPN

/// Fila compacta al estilo del Centro de control: cuando está desconectada,
/// toda la cabecera conecta; en los demás estados conserva controles separados.
struct FilaVPN: View {
    let vpn: VPNStatus
    let estado: EstadoUI
    let passwordStatus: PasswordStatus?
    let caidaEn: Date?
    /// Inicio del intento en curso y si espera el código, para mostrar el avance.
    var conectandoDesde: Date? = nil
    var esperandoCodigo = false
    var recuperando = false
    var desconectando = false
    var estadoSinConfirmar = false
    /// Estado ya interpretado por el modelo. Si falta (muestras y referencia
    /// visual), se calcula con la misma regla a partir de los datos anteriores.
    var efectivoDelModelo: EstadoEfectivo? = nil
    let atajo: Int?
    let bloqueada: Bool
    let alAlternar: () -> Void
    let alConfigurar: () -> Void
    /// El botón de un problema que se corrige en los ajustes: abre el campo
    /// concreto. Sin él, abre los ajustes de la conexión.
    var alCorregir: (() -> Void)? = nil
    var alCancelar: () -> Void = {}
    var alComprobar: () -> Void = {}
    var alPrepararAyudante: () -> Void = {}
    var alReintentarDesconexion: () -> Void = {}
    /// El asistente que conectó o desconectó esta VPN, si lo hubo.
    var autoria: Autoria? = nil
    /// El panel ya muestra una nota con Reintentar o Preparar… para todas las
    /// filas: no se repite el mismo botón en cada una.
    var accionGlobalVisible = false
    /// macOS debe autorizar antes el uso de las contraseñas: la fila espera
    /// al aviso «Permitir…» del panel en lugar de ofrecer Conectar.
    var esperandoPermiso = false
    /// Sustituye la descripción cuando el modelo sabe algo más del túnel.
    var avisoEstado: String? = nil

    @State private var hover = false
    /// Solo para muestras de depuración: dibuja la fila con los detalles abiertos.
    var detallesAbiertosAlInicio = false
    @State private var expandidaManual: Bool?
    private var expandida: Bool { expandidaManual ?? detallesAbiertosAlInicio }
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento

    private var efectivo: EstadoEfectivo {
        efectivoDelModelo ?? EstadoEfectivo.calcular(.init(
            estado: estado, configurada: vpn.configured, ayudanteListo: vpn.helperReady,
            contrasena: passwordStatus, consulta: estadoSinConfirmar ? .consultaFallida : nil,
            desconectando: desconectando, esperandoCodigo: esperandoCodigo, recuperando: recuperando,
            conectandoDesde: conectandoDesde, caida: caidaEn, inicioTunel: vpn.inicio))
    }

    private var simbolo: String {
        switch efectivo {
        case .sinComprobar: return "questionmark"
        case .conectada, .desconectando: return "lock.fill"
        case .conectando, .esperandoCodigo, .recuperando, .desconectada: return "lock.open.fill"
        case .caida, .error, .desconexionSinConfirmar: return "exclamationmark.triangle.fill"
        case .faltaContrasena, .credencialDeOtroDestino: return "key.fill"
        case .faltaConfigurar: return "slider.horizontal.3"
        }
    }

    private var tinte: Color {
        switch efectivo {
        case .sinComprobar: return .secondary
        case .error: return Paleta.error
        case .caida, .faltaContrasena, .faltaConfigurar, .credencialDeOtroDestino, .desconexionSinConfirmar: return Paleta.aviso
        default: return .primary
        }
    }

    /// El panel ya es vidrio del sistema: el círculo es un relleno opaco,
    /// como los controles del Centro de control. Acento al conectar.
    private var fondoCirculo: Color {
        switch efectivo {
        case .conectada, .desconectando: return Paleta.acento
        case .sinComprobar, .conectando, .esperandoCodigo, .recuperando, .desconectada: return Paleta.rellenoIntenso
        default: return tinte.opacity(0.16)
        }
    }

    private var circuloActivo: Bool {
        switch efectivo {
        case .conectada, .desconectando: return true
        default: return false
        }
    }

    private var colorDescripcion: Color {
        switch efectivo {
        case .error: return Paleta.errorTexto
        case .caida, .faltaContrasena, .faltaConfigurar, .credencialDeOtroDestino, .desconexionSinConfirmar: return Paleta.avisoTexto
        default: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            encabezado

            if expandida && puedeExpandir {
                detalles
                    // Alineados con el nombre: margen + círculo + separación.
                    .padding(.leading, Espacio.m + Tamano.circuloEstado + Espacio.l)
                    .padding(.trailing, Espacio.l)
                    .padding(.bottom, Espacio.m)
                    .transition(Movimiento.aparicion(reducir: reducirMovimiento))
            }
        }
        // Una fila que conecta entera ya resalta con su estilo de botón.
        .background(RoundedRectangle.nuvex(Radio.m).fill(hover && !conectaDesdeFila ? Paleta.relleno : .clear))
        .onHover { hover = $0 }
        .animacion(Movimiento.rapida, value: hover)
        .accessibilityElement(children: .contain)
        .contextMenu { menuContextual }
    }

    /// Las acciones secundarias quedan a un clic secundario, sin competir con
    /// la acción principal de la fila.
    @ViewBuilder
    private var menuContextual: some View {
        if efectivo.accion == .introducirCodigo {
            Button("Cancelar la conexión", action: alCancelar)
        }
        if reintentoSecundario {
            Button("Reintentar sin cambios", action: alAlternar).disabled(bloqueada)
        }
        if puedeExpandir {
            Button(expandida ? "Ocultar detalles" : "Mostrar detalles", action: alternarDetalles)
        }
        Button("Ajustes de «\(vpn.name)»…", action: alConfigurar)
    }

    @ViewBuilder
    private var encabezado: some View {
        if conectaDesdeFila {
            Button(action: alAlternar) {
                contenidoEncabezado
            }
            .buttonStyle(EstiloFila())
            .disabled(bloqueada)
            .accessibilityLabel("Conectar \(vpn.name)")
            .accessibilityValue(descripcion(.now))
            .modifier(AtajoNumerico(numero: atajo))
        } else {
            contenidoEncabezado
        }
    }

    private var contenidoEncabezado: some View {
        HStack(spacing: Espacio.l) {
            circulo
            textos
            accesorio
        }
        .padding(.horizontal, Espacio.m)
        .padding(.vertical, Espacio.s)
        .frame(minHeight: Tamano.filaPanel)
        .contentShape(Rectangle())
    }

    private var textos: some View {
        VStack(alignment: .leading, spacing: Espacio.xxs / 2) {
            Text(vpn.name)
                .font(Tipo.cuerpo)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(vpn.name)
            TimelineView(.periodic(from: .now, by: efectivo.enCurso ? 1 : 30)) { contexto in
                Text(descripcion(contexto.date))
                    .font(Tipo.estadoFila)
                    .monospacedDigit()
                    .foregroundStyle(pidePermiso ? Paleta.avisoTexto : colorDescripcion)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // El cronómetro no se anuncia segundo a segundo.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(descripcion(.now))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func alternarDetalles() {
        withAnimation(reducirMovimiento ? Movimiento.reducida : Movimiento.estandar) { expandidaManual = !expandida }
    }

    private var puedeExpandir: Bool {
        switch efectivo {
        case .conectada, .error: return true
        default: return false
        }
    }

    /// Error que se corrige en Ajustes pero que también puede ser pasajero.
    private var reintentoSecundario: Bool {
        if case .error(let fallo) = efectivo { return fallo.permiteReintentar }
        return false
    }

    private var conectaDesdeFila: Bool {
        if case .desconectada = efectivo { return !esperandoPermiso }
        return false
    }

    private var pidePermiso: Bool {
        if case .desconectada = efectivo { return esperandoPermiso }
        return false
    }

    private var descripcion: (Date) -> String {
        { ahora in pidePermiso ? "Esperando tu permiso" : avisoEstado ?? efectivo.descripcion(ahora: ahora, autoria: autoria) }
    }

    private var circulo: some View {
        contenidoCirculo.accessibilityHidden(true)
    }

    private var contenidoCirculo: some View {
        ZStack {
            Image(systemName: simbolo)
                .font(.system(size: Tamano.simboloCirculo, weight: .semibold))
                .foregroundStyle(circuloActivo ? Color.white : tinte)
                .contentTransition(.symbolEffect(.replace))
            if efectivo.enCurso { AnilloGiratorio() }
        }
        .frame(width: Tamano.circuloEstado, height: Tamano.circuloEstado)
        .background(Circle().fill(fondoCirculo))
        .animacion(Movimiento.estandar, value: circuloActivo)
        .contentShape(Circle())
    }

    /// Una sola acción por fila, la que resuelve su estado (`EstadoEfectivo.accion`).
    @ViewBuilder
    private var accesorio: some View {
        switch efectivo.accion {
        case .conectar where pidePermiso:
            EmptyView()
        case .conectar:
            Text("Conectar")
                .font(Tipo.apoyo)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        case .ninguna:
            BotonFila(titulo: efectivo == .desconectando ? "Desconectando…" : "Comprobando…", accion: {}).disabled(true)
        case .desconectar:
            BotonFila(titulo: "Desconectar", accion: alAlternar)
                .disabled(bloqueada)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("Desconectar \(vpn.name)")
            chevron
        case .introducirCodigo:
            BotonFila(titulo: "Código…") { VentanaCodigo.traerAlFrente(vpn.id) }
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("Introducir el código para \(vpn.name)")
                .help("Trae al frente la ventana del código. Para cancelar, usa esa ventana o el menú contextual de la fila.")
        case .cancelar:
            BotonFila(titulo: "Cancelar", accion: alCancelar)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("Cancelar la conexión de \(vpn.name)")
                .help("Detiene este intento de conexión. Las demás VPN no se tocan.")
        case .comprobar where accionGlobalVisible, .prepararAyudante where accionGlobalVisible:
            EmptyView()
        case .comprobar:
            BotonFila(titulo: "Comprobar", accion: alComprobar)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("Comprobar el estado de \(vpn.name)")
                .help("Consulta de nuevo el estado del túnel antes de conectar o desconectar.")
        case .prepararAyudante:
            BotonFila(titulo: "Preparar…", accion: alPrepararAyudante)
                .disabled(bloqueada)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("Preparar de nuevo el ayudante de red")
                .help("El ayudante de red no respondió. macOS pedirá autorización para prepararlo de nuevo.")
        case .reintentarDesconexion:
            BotonFila(titulo: "Reintentar", accion: alReintentarDesconexion)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("Reintentar la desconexión de \(vpn.name)")
                .help("Nuvex no pudo confirmar que el túnel se detuvo. Vuelve a pedir la desconexión.")
        case .reconectar, .reintentar:
            BotonFila(titulo: efectivo.accion.titulo, accion: alAlternar)
                .disabled(bloqueada)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("\(efectivo.accion.titulo) \(vpn.name)")
            if case .error = efectivo { chevron }
        case .ajustes(let titulo):
            BotonFila(titulo: titulo, accion: alCorregir ?? alConfigurar)
                .modifier(AtajoNumerico(numero: atajo))
                .accessibilityLabel("\(titulo.replacingOccurrences(of: "…", with: "")) en los ajustes de \(vpn.name)")
            if case .error = efectivo { chevron }
        }
    }

    private var chevron: some View {
        Button {
            alternarDetalles()
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: Tamano.simboloPequeno, weight: .semibold))
                .rotationEffect(.degrees(expandida ? 90 : 0))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(expandida ? "Ocultar detalles" : "Mostrar detalles")
        .accessibilityLabel((expandida ? "Ocultar detalles de " : "Mostrar detalles de ") + vpn.name)
        .accessibilityValue(expandida ? "Expandido" : "Contraído")
    }

    @ViewBuilder
    private var detalles: some View {
        if case .error(let fallo) = efectivo {
            VStack(alignment: .leading, spacing: Espacio.s) {
                Text(fallo.detalle)
                    .font(Tipo.nota)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(spacing: Espacio.m) {
                    if fallo.permiteReintentar {
                        Button("Reintentar sin cambios", action: alAlternar)
                            .disabled(bloqueada)
                            .accessibilityLabel("Reintentar \(vpn.name) sin cambios")
                    }
                    Button("Mostrar registro") { Log.mostrar() }
                }
                .buttonStyle(.link)
                .font(Tipo.nota)
            }
        } else {
            Grid(alignment: .leading, horizontalSpacing: Espacio.l, verticalSpacing: Espacio.xs) {
                if !vpn.ip.isEmpty {
                    GridRow {
                        Text("IP").foregroundStyle(.secondary)
                        HStack(spacing: Espacio.xs) {
                            Text(vpn.ip).monospaced().textSelection(.enabled)
                            BotonCopiar(texto: vpn.ip, etiqueta: "Copiar IP")
                        }
                    }
                }
                if !vpn.iface.isEmpty {
                    GridRow { Text("Interfaz").foregroundStyle(.secondary); Text(vpn.iface).monospaced() }
                }
                if !vpn.iface.isEmpty {
                    GridRow { Text("Rutas").foregroundStyle(.secondary); Text("\(vpn.networks.count)").monospacedDigit() }
                }
                if let inicio = vpn.inicio {
                    GridRow {
                        Text("Desde").foregroundStyle(.secondary)
                        Text(inicio.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                    }
                }
                if vpn.ip.isEmpty && vpn.iface.isEmpty && vpn.inicio == nil {
                    Text("No se pudieron leer los detalles del túnel.").foregroundStyle(.secondary)
                }
            }
            .font(Tipo.nota)
        }
    }
}

private struct AtajoNumerico: ViewModifier {
    let numero: Int?
    func body(content: Content) -> some View {
        if let numero, (1...9).contains(numero), let tecla = String(numero).first {
            content.keyboardShortcut(KeyEquivalent(tecla), modifiers: .command)
        } else {
            content
        }
    }
}

private struct AnilloGiratorio: View {
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    @State private var girando = false

    var body: some View {
        Circle()
            .trim(from: 0, to: reducirMovimiento ? 1 : 0.28)
            .stroke(Paleta.acento, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: Tamano.circuloEstado + Espacio.xs, height: Tamano.circuloEstado + Espacio.xs)
            .rotationEffect(.degrees(girando ? 360 : 0))
            .animation(reducirMovimiento ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: girando)
            .onAppear { girando = true }
    }
}

private struct BotonFila: View {
    let titulo: String
    let accion: () -> Void
    var body: some View {
        Button(titulo, action: accion)
            .estiloBoton(.secundario)
            .controlSize(.small)
    }
}

// MARK: - Elementos de menú

/// Elemento con aspecto de menú de macOS: resaltado con el color de acento al
/// pasar el puntero y atajo alineado a la derecha.
private struct ElementoMenu: View {
    let titulo: String
    let atajo: String
    let tecla: KeyEquivalent?
    let accion: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: accion) {
            HStack {
                Text(titulo)
                Spacer()
                Text(atajo).foregroundStyle(hover ? Color.white.opacity(0.8) : Color.secondary)
            }
            .padding(.horizontal, Espacio.m)
            .padding(.vertical, Espacio.xs)
            .foregroundStyle(hover ? Color.white : Color.primary)
            .background(RoundedRectangle.nuvex(Radio.s).fill(hover ? Paleta.acento : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(AtajoOpcional(tecla: tecla))
        .onHover { hover = $0 }
    }
}

private struct AtajoOpcional: ViewModifier {
    let tecla: KeyEquivalent?
    func body(content: Content) -> some View {
        if let tecla { content.keyboardShortcut(tecla, modifiers: .command) } else { content }
    }
}

// MARK: - Panel

struct PanelVPN: View {
    @Environment(\.openSettings) private var openSettings
    @ObservedObject var modelo: VPNModel
    @ObservedObject private var salud = SaludNuvex.shared

    private var resumen: String {
        if modelo.errorConsulta != nil || modelo.errorCargaConfiguracion != nil { return "Requiere atención" }
        if modelo.instalandoAyudante { return "Preparando conexión…" }
        let conteo = modelo.conteoPanel
        return Formato.resumenPanel(conectadas: conteo.conectadas, conectando: conteo.conectando,
                                    desconectando: conteo.desconectando, hayVisibles: !modelo.vpnsVisibles.isEmpty)
    }

    private func abrirAjustes(_ id: String? = nil, campo: CampoConexion? = nil, pagina: PaginaAjustes? = nil) {
        if let id, let campo { modelo.campoDestino = DestinoCampo(id: id, campo: campo) }
        if let id { modelo.settingsTargetID = id }
        if let pagina { modelo.paginaDestino = pagina }
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    /// «Completar…», «Contraseña…», «Servidor…» u «Opciones…»: abre el dato
    /// que lo resuelve. El almacén ilegible se resuelve desde General.
    private func corregir(_ vpn: VPNStatus) {
        let efectivo = modelo.estadoEfectivo(vpn)
        if case .error(let fallo) = efectivo, fallo.codigo == .almacen {
            abrirAjustes(pagina: .general)
        } else {
            abrirAjustes(vpn.id, campo: efectivo.campo(perfil: modelo.profiles.first { $0.id == vpn.id }))
        }
    }

    private func resolverAviso(_ accion: AccionAviso?) {
        switch accion {
        case .prepararAyudante?: modelo.instalarAyudante()
        case .comprobarEstado?: modelo.refrescar()
        case .buscarActualizacion?: modelo.actualizaciones?.mostrar()
        case .desconectar(let id)?:
            if let vpn = modelo.vpns.first(where: { $0.id == id }) { modelo.desconectar(vpn) }
        case .abrirAjustes(let id)?: abrirAjustes(id)
        case nil: Log.mostrar()
        }
    }

    /// Un error que no corresponde a ninguna fila (por ejemplo, del ayudante).
    private var errorGeneral: String? {
        modelo.ultimoError
    }

    @State private var busqueda = ""

    private var conBusqueda: Bool { modelo.vpnsVisibles.count > BusquedaConexiones.umbral }
    private var filasFiltradas: [(atajo: Int, vpn: VPNStatus)] {
        BusquedaConexiones.filtrar(modelo.vpnsVisibles,
                                   servidores: Dictionary(uniqueKeysWithValues: modelo.profiles.map { ($0.id, $0.server) }),
                                   texto: conBusqueda ? busqueda : "")
    }
    /// Con la lista desplazable o filtrada, la fila que espera un código puede
    /// quedar fuera de la vista: se recuerda arriba.
    private var codigoFueraDeVista: VPNStatus? {
        guard conBusqueda else { return nil }
        return modelo.vpnsVisibles.first { modelo.esperandoCodigo.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Nuvex").font(Tipo.encabezado)
                Spacer()
                Text(resumen).font(Tipo.nota).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Espacio.m)
            .padding(.top, Espacio.s)
            .padding(.bottom, Espacio.s)
            // Al abrir el panel: ¿macOS debe autorizar antes las contraseñas?
            // Las caídas a la vista cuentan como vistas: el icono deja de
            // avisar y cada fila conserva Reconectar.
            .task {
                modelo.marcarCaidasVistas()
                await salud.refrescarAlmacen()
            }
            .onChange(of: modelo.desconexiones) { modelo.marcarCaidasVistas() }

            // Primero lo que espera a la persona o bloquea las conexiones; los
            // avisos informativos quedan debajo de la lista.
            prioritarios

            if modelo.errorCargaConfiguracion != nil {
                problemaConfiguracion
            } else if modelo.vpnsVisibles.isEmpty {
                vacio
            } else {
                if conBusqueda { buscador }
                let filas = filasFiltradas
                if filas.isEmpty {
                    Text("Ninguna conexión coincide con «\(busqueda)».")
                        .font(Tipo.nota).foregroundStyle(.secondary)
                        .padding(.horizontal, Espacio.m).padding(.vertical, Espacio.s)
                } else if filas.count <= BusquedaConexiones.umbral {
                    // Hasta 8 filas caben sin desplazamiento; con más, la lista
                    // se desplaza dentro de una altura fija.
                    lista(filas)
                } else {
                    ScrollView { lista(filas) }.frame(height: CGFloat(BusquedaConexiones.umbral) * Tamano.filaPanel)
                }
            }

            secundarios

            Divider().padding(.horizontal, Espacio.m).padding(.vertical, Espacio.s)
            if let actualizaciones = modelo.actualizaciones, actualizaciones.configuradas {
                ElementoMenu(titulo: "Buscar actualizaciones…", atajo: "", tecla: nil) { actualizaciones.mostrar() }
            }
            if !modelo.profiles.isEmpty {
                ElementoMenu(titulo: "Añadir conexión…", atajo: "⌘N", tecla: "n") { Bienvenida.mostrar(modelo: modelo, nueva: true) }
            }
            ElementoMenu(titulo: "Ajustes de Nuvex…", atajo: "⌘,", tecla: ",") { abrirAjustes() }
            ElementoMenu(titulo: "Salir de Nuvex", atajo: "⌘Q", tecla: "q") { NSApp.terminate(nil) }
        }
        .padding(Espacio.s)
        .frame(width: Tamano.panel)
    }

    private var problemaConfiguracion: some View {
        EstadoVacio("No se pudieron cargar tus conexiones",
                    detalle: modelo.datosMasNuevos
                        ? "Actualiza Nuvex para usar estos datos."
                        : "Tus datos guardados se conservan. Vuelve a cargarlos para continuar.",
                    simbolo: "exclamationmark.triangle") {
            if modelo.datosMasNuevos, let actualizaciones = modelo.actualizaciones {
                // Volver a cargar no puede resolverlo: hace falta la versión nueva.
                Button("Buscar actualización…") { actualizaciones.mostrar() }.estiloBoton(.principal)
            } else {
                Button("Volver a cargar") { modelo.cargarConfiguracion(); modelo.refrescar() }
                    .estiloBoton(.principal).disabled(modelo.cargandoConfiguracion)
            }
            Button("Mostrar registro") { Log.mostrar() }.estiloBoton(.secundario)
        }
        .padding(Espacio.xl)
    }

    private func lista(_ filas: [(atajo: Int, vpn: VPNStatus)]) -> some View {
        VStack(spacing: 0) {
            ForEach(filas, id: \.vpn.id) { fila in
                let vpn = fila.vpn
                FilaVPN(vpn: vpn,
                        estado: modelo.estado(vpn),
                        passwordStatus: modelo.passwordStatuses[vpn.id],
                        caidaEn: modelo.desconexiones[vpn.id],
                        conectandoDesde: modelo.inicioConexion[vpn.id],
                        esperandoCodigo: modelo.esperandoCodigo.contains(vpn.id),
                        recuperando: modelo.recuperando.contains(vpn.id),
                        desconectando: modelo.desconectando.contains(vpn.id),
                        estadoSinConfirmar: modelo.errorConsulta != nil,
                        efectivoDelModelo: modelo.estadoEfectivo(vpn),
                        atajo: fila.atajo,
                        bloqueada: modelo.instalandoAyudante || modelo.guardandoConfiguracion,
                        alAlternar: { modelo.alternar(vpn) },
                        alConfigurar: { abrirAjustes(vpn.id) },
                        alCorregir: { corregir(vpn) },
                        alCancelar: { modelo.cancelarConexion(vpn.id) },
                        alComprobar: { modelo.comprobarEstado(vpn.id) },
                        alPrepararAyudante: { modelo.instalarAyudante() },
                        alReintentarDesconexion: { modelo.desconectar(vpn) },
                        autoria: modelo.autorias[vpn.id],
                        accionGlobalVisible: modelo.errorConsulta != nil,
                        esperandoPermiso: salud.requierePermiso,
                        avisoEstado: vpn.connected && modelo.cancelacionesSinConfirmar.contains(vpn.id)
                            ? "El túnel sigue activo" : nil)
            }
        }
    }

    private var buscador: some View {
        HStack(spacing: Espacio.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Buscar conexión", text: $busqueda, prompt: Text("Buscar por nombre o servidor"))
                .textFieldStyle(.plain)
                .onExitCommand { busqueda = "" }
                .accessibilityLabel("Buscar conexión")
            if !busqueda.isEmpty {
                Button { busqueda = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Borrar búsqueda")
            }
        }
        .font(Tipo.nota)
        .padding(.horizontal, Espacio.m)
        .padding(.vertical, Espacio.xs)
    }

    /// Código pendiente, operaciones en curso y bloqueos, por ese orden.
    @ViewBuilder
    private var prioritarios: some View {
        if let vpn = codigoFueraDeVista {
            NotaConAccion(simbolo: "number.circle.fill", color: Paleta.acento,
                          texto: "«\(vpn.name)» espera un código de verificación.",
                          accion: "Introducir código") { VentanaCodigo.traerAlFrente(vpn.id) }
        }
        if modelo.instalandoAyudante {
            Nota(simbolo: nil, color: .secondary,
                 texto: "Preparando el ayudante de red. Autoriza el cambio en el diálogo de macOS.")
        } else if modelo.errorConsulta == nil && modelo.ayudanteListo == false && !modelo.profiles.isEmpty {
            NotaConAccion(simbolo: "shield.lefthalf.filled", color: Paleta.aviso,
                          texto: "El ayudante de red necesita tu autorización.",
                          accion: "Autorizar") { modelo.instalarAyudante() }
        }
        if modelo.motivoSinComprobar == .ayudanteNoResponde, !modelo.vpnsVisibles.isEmpty {
            NotaConAccion(simbolo: "exclamationmark.circle.fill", color: Paleta.aviso,
                          texto: "El ayudante de red no respondió y el estado de las VPN no está confirmado. Prepáralo de nuevo; macOS pedirá autorización.",
                          accion: "Preparar…", ocupado: modelo.instalandoAyudante) { modelo.instalarAyudante() }
        } else if modelo.errorConsulta != nil, !modelo.vpnsVisibles.isEmpty {
            NotaConAccion(simbolo: "exclamationmark.circle.fill", color: Paleta.aviso,
                          texto: "No se pudo comprobar el estado. Vuelve a intentarlo antes de conectar.",
                          accion: "Reintentar") { modelo.refrescar() }
        } else if let errorGeneral, modelo.errorCargaConfiguracion == nil {
            // El problema concreto, redactado, y la acción que lo resuelve.
            let partes = Formato.primeraFrase(Redaccion.texto(errorGeneral))
            VStack(alignment: .leading, spacing: Espacio.s) {
                NotaConAccion(simbolo: "exclamationmark.circle.fill", color: Paleta.aviso,
                              texto: partes.frase,
                              accion: modelo.accionAviso?.titulo ?? "Mostrar registro",
                              ocupado: modelo.accionAviso == .prepararAyudante && modelo.instalandoAyudante) {
                    resolverAviso(modelo.accionAviso)
                }
                if let resto = partes.resto {
                    Desplegable("Detalles del problema") {
                        Text(resto).font(Tipo.nota).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if modelo.accionAviso != nil {
                            Button("Mostrar registro") { Log.mostrar() }.buttonStyle(.link)
                        }
                    }
                    .font(Tipo.nota).padding(.horizontal, Espacio.m)
                }
            }
        }
        if salud.requierePermiso {
            AvisoPermiso(salud: salud, modelo: modelo)
        } else if let chequeo = modelo.chequeo {
            AvisosChequeo(chequeo: chequeo, modelo: modelo, parte: .llavero)
        }
        if let actualizaciones = modelo.actualizaciones {
            AvisoActualizacion(actualizaciones: actualizaciones, parte: .atencion)
        }
    }

    /// Avisos informativos: no impiden conectar y se consultan cuando convenga.
    @ViewBuilder
    private var secundarios: some View {
        if let aviso = modelo.avisoConvivencia {
            NotaConAccion(simbolo: "exclamationmark.triangle.fill", color: Paleta.aviso, texto: aviso.texto,
                          accion: "Opciones de «\(aviso.nombre)»…") {
                abrirAjustes(aviso.id, campo: .opciones)
            }
        }
        if let actualizaciones = modelo.actualizaciones {
            AvisoActualizacion(actualizaciones: actualizaciones, parte: .disponible)
        }
        if let chequeo = modelo.chequeo {
            AvisosChequeo(chequeo: chequeo, modelo: modelo, parte: .novedades)
        }
    }

    @ViewBuilder
    private var vacio: some View {
        Group {
            if modelo.cargandoConfiguracion || (!modelo.configuracionCargada && modelo.errorCargaConfiguracion == nil) {
                ProgressView("Cargando conexiones…")
            } else if modelo.errorConsulta != nil {
                EstadoVacio("No se pudo comprobar el estado",
                            detalle: modelo.motivoSinComprobar == .ayudanteNoResponde
                                ? "Tus conexiones se conservan. El ayudante de red no respondió; prepáralo de nuevo para consultar su estado."
                                : "Tus conexiones se conservan. Vuelve a intentarlo para consultar su estado.", simbolo: "network.slash") {
                    if modelo.motivoSinComprobar == .ayudanteNoResponde {
                        Button("Preparar…") { modelo.instalarAyudante() }.estiloBoton(.principal)
                            .disabled(modelo.instalandoAyudante)
                    } else {
                        Button("Reintentar") { modelo.refrescar() }.estiloBoton(.principal)
                    }
                    Button("Mostrar registro") { Log.mostrar() }.estiloBoton(.secundario)
                }
            } else if modelo.profiles.isEmpty {
                EstadoVacio("Aún no hay conexiones",
                            detalle: "Añade tu servidor Fortinet para conectarte desde aquí.",
                            icono: { LogoNuvex(lado: Tamano.iconoCabecera) }) {
                    Button("Añadir conexión…") { Bienvenida.mostrar(modelo: modelo, nueva: true) }.estiloBoton(.principal)
                }
            } else {
                let oculta = modelo.profiles.first { !$0.enabled }
                EstadoVacio("No hay conexiones visibles",
                            detalle: "Activa «Mostrar en la barra de menús» en la conexión.", simbolo: "eye.slash") {
                    Button(oculta.map { "Abrir «\($0.name)»…" } ?? "Abrir Ajustes…") { abrirAjustes(oculta?.id) }
                        .estiloBoton(.principal)
                }
            }
        }
        .padding(.horizontal, Espacio.xl)
        .padding(.vertical, Espacio.xxl)
    }
}

private struct Nota: View {
    let simbolo: String?
    let color: Color
    let texto: String
    var seleccionable = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Espacio.l) {
            Group {
                if let simbolo {
                    Image(systemName: simbolo).foregroundStyle(color)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(width: Tamano.circuloEstado)
            Text(texto)
                .foregroundStyle(simbolo != nil && color == Paleta.error ? Paleta.errorTexto : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(Seleccionable(activo: seleccionable))
        }
        .font(Tipo.nota)
        .padding(.horizontal, Espacio.m)
        .padding(.vertical, Espacio.s)
    }
}

/// Nota con un botón que resuelve lo que indica.
private struct NotaConAccion: View {
    let simbolo: String
    let color: Color
    let texto: String
    let accion: String
    var ocupado = false
    let alPulsar: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Espacio.l) {
            Image(systemName: simbolo).foregroundStyle(color)
                .frame(width: Tamano.circuloEstado)
            Text(texto)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if ocupado {
                ProgressView().controlSize(.mini)
            } else {
                Button(accion, action: alPulsar)
                    .estiloBoton(.secundario)
                    .controlSize(.small)
            }
        }
        .font(Tipo.nota)
        .padding(.horizontal, Espacio.m)
        .padding(.vertical, Espacio.xs)
    }
}

/// Tras actualizar Nuvex, macOS pide una sola vez el permiso de la clave que
/// protege todas las contraseñas guardadas.
private struct AvisoPermiso: View {
    @ObservedObject var salud: SaludNuvex
    @ObservedObject var modelo: VPNModel

    var body: some View {
        VStack(alignment: .leading, spacing: Espacio.s) {
            Text("Nuvex se actualizó").font(Tipo.cuerpoEnfasis)
            // Un solo permiso cubre también la sesión de Google: vive en el
            // mismo almacén cifrado que las contraseñas.
            Text(Preferencias.shared.ajustes.correo.isEmpty
                 ? "macOS pedirá permiso una vez para usar tus contraseñas guardadas."
                 : "macOS pedirá permiso una vez para usar tus contraseñas y tu cuenta de Google.")
                .font(Tipo.apoyo).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = salud.errorPermiso {
                Text(error).font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Espacio.m) {
                Button("Permitir…") { Task { await salud.permitir(modelo) } }
                    .estiloBoton(.principal)
                    .disabled(salud.ocupado)
                if salud.permitiendo { ProgressView().controlSize(.small) }
            }
        }
        .padding(Espacio.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle.nuvex(Radio.m).fill(Paleta.aviso.opacity(0.12)))
        .padding(.horizontal, Espacio.s)
        .padding(.bottom, Espacio.s)
        .accessibilityElement(children: .contain)
    }
}

/// Avisos del primer arranque de una versión nueva.
private struct AvisosChequeo: View {
    enum Parte { case llavero, novedades }
    @ObservedObject var chequeo: ChequeoActualizacion
    @ObservedObject var modelo: VPNModel
    let parte: Parte

    var body: some View {
        if parte == .llavero && chequeo.llaveroPendiente {
            NotaConAccion(simbolo: "key.fill", color: Paleta.aviso,
                          texto: chequeo.firmaEstable
                            ? "macOS no reconoce todavía esta versión de Nuvex. Pruébalo ahora y elige «Permitir siempre» para que el Llavero no vuelva a preguntar."
                            : "Esta es una copia de prueba de Nuvex: macOS pedirá acceso al Llavero después de cada actualización.",
                          accion: "Probar", ocupado: chequeo.probandoLlavero) { chequeo.probarLlavero(modelo) }
            if let error = chequeo.errorLlavero {
                Nota(simbolo: "exclamationmark.circle.fill", color: Paleta.error, texto: error, seleccionable: true)
            }
        }
        if parte == .novedades, let version = chequeo.novedades {
            NotaConAccion(simbolo: "sparkles", color: Paleta.acento,
                          texto: "Nuvex se actualizó a la versión \(version).", accion: "Novedades") {
                VentanaNovedades.mostrar(version: version)
                chequeo.novedadesVistas()
            }
        }
    }
}

private struct AvisoActualizacion: View {
    enum Parte { case atencion, disponible }
    @ObservedObject var actualizaciones: Actualizaciones
    let parte: Parte

    var body: some View {
        if parte == .atencion && actualizaciones.requiereAtencion {
            NotaConAccion(simbolo: "exclamationmark.triangle.fill", color: Paleta.aviso,
                          texto: "La última actualización necesita atención.", accion: "Revisar") {
                actualizaciones.mostrar()
            }
        } else if parte == .disponible, !actualizaciones.requiereAtencion, let version = actualizaciones.disponible {
            NotaConAccion(simbolo: "arrow.down.circle.fill", color: Paleta.acento,
                          texto: "Nuvex \(version) está disponible.", accion: "Ver") {
                actualizaciones.mostrar()
            }
        }
    }
}

private struct Seleccionable: ViewModifier {
    let activo: Bool
    func body(content: Content) -> some View {
        if activo { content.textSelection(.enabled) } else { content }
    }
}
