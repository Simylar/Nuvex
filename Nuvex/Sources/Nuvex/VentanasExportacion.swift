import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declarado en el Info.plist: doble clic en un .nuvexvpn abre la importación.
    static let exportacionNuvex = UTType(exportedAs: "local.gertcode.nuvex.exportacion", conformingTo: .data)
}

/// Ventana sencilla para una vista SwiftUI desde código AppKit.
@MainActor
private enum Ventanas {
    static var abiertas: [String: NSWindow] = [:]

    static func mostrar<V: View>(_ clave: String, titulo: String, vista: V, tamano: NSSize) {
        let ventana = abiertas[clave] ?? {
            let v = NSWindow(contentRect: NSRect(origin: .zero, size: tamano), styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
            v.isReleasedWhenClosed = false
            return v
        }()
        abiertas[clave] = ventana
        ventana.title = titulo
        ventana.contentViewController = NSHostingController(rootView: vista)
        ventana.center()
        NSApp.activate(ignoringOtherApps: true)
        ventana.makeKeyAndOrderFront(nil)
    }

    static func cerrar(_ clave: String) { abiertas[clave]?.close() }
}

/// Escribe el archivo exportado con permisos privados, de forma atómica.
private func escribirPrivado(_ datos: Data, en url: URL) throws {
    try datos.write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

// MARK: - Exportar

@MainActor
enum VentanaExportar {
    static func mostrar(modelo: VPNModel, preseleccion: String? = nil) {
        Ventanas.mostrar("exportar", titulo: "Exportar conexiones",
                         vista: VistaExportar(modelo: modelo, cerrar: { Ventanas.cerrar("exportar") },
                                              seleccion: Set(preseleccion.map { [$0] } ?? modelo.profiles.map(\.id))),
                         tamano: NSSize(width: 520, height: 600))
    }
}

struct VistaExportar: View {
    @ObservedObject var modelo: VPNModel
    let cerrar: () -> Void
    @State var seleccion: Set<String>
    @State private var incluirContrasenas = false
    @State private var incluirCorreo = true
    @State private var frase = ""
    @State private var repetir = ""
    @State private var exportando = false
    @State private var error: String?
    @State private var guardado: (url: URL, contrasenas: Int, faltantes: Int)?
    /// Destino elegido cuando la exportación se detuvo por un cambio.
    @State private var reintento: URL?

    private var fuerza: Int { CifradoExportacion.fuerza(frase) }
    private var puedeExportar: Bool {
        !seleccion.isEmpty && frase.count >= CifradoExportacion.longitudMinima && frase == repetir && !exportando
    }

    var body: some View {
        Form {
            if let guardado {
                Section {
                    Label("Conexiones exportadas", systemImage: "checkmark.circle.fill").foregroundStyle(Paleta.exitoTexto)
                    Text(resumen(guardado)).foregroundStyle(Paleta.textoSecundario).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([guardado.url]) }
                            .estiloBoton(.secundario)
                        Spacer()
                        Button("Listo", action: cerrar).estiloBoton(.principal).keyboardShortcut(.defaultAction)
                    }
                }
            } else {
                Section("Conexiones") {
                    ForEach(modelo.profiles) { perfil in
                        Toggle(isOn: Binding(get: { seleccion.contains(perfil.id) },
                                             set: { if $0 { seleccion.insert(perfil.id) } else { seleccion.remove(perfil.id) } })) {
                            Label { VStack(alignment: .leading, spacing: Espacio.xxs / 2) {
                                Text(perfil.name)
                                Text(perfil.server).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                            } } icon: { IconoCuadrado(simbolo: "lock.fill", color: ColorConexion.para(perfil.id)) }
                        }
                    }
                }
                Section {
                    Toggle("Incluir contraseñas", isOn: $incluirContrasenas)
                    Toggle("Incluir el código por correo", isOn: $incluirCorreo)
                } footer: {
                    Text(incluirContrasenas
                         ? "macOS pedirá Touch ID o la contraseña del equipo para leerlas del Llavero. Viajan cifradas dentro del archivo."
                         : "Sin contraseñas, el archivo solo lleva servidores, usuarios y opciones: sirve para compartir la configuración. Quien lo importe escribirá su contraseña. La cuenta de Google nunca se exporta.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
                Section {
                    SecureField("Frase", text: $frase, prompt: Text("Al menos \(CifradoExportacion.longitudMinima) caracteres"))
                    SecureField("Repítela", text: $repetir)
                    if !frase.isEmpty {
                        HStack(spacing: Espacio.m) {
                            ForEach(0..<3, id: \.self) { nivel in
                                Capsule().fill(nivel < fuerza ? colorFuerza : Paleta.rellenoIntenso).frame(height: Espacio.xs)
                            }
                            Text(textoFuerza).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario).frame(width: 90, alignment: .trailing)
                        }
                    }
                    if !repetir.isEmpty && frase != repetir {
                        Label("Las frases no coinciden.", systemImage: "exclamationmark.triangle.fill")
                            .font(Tipo.apoyo).foregroundStyle(Paleta.avisoTexto)
                    }
                } header: {
                    Text("Frase para cifrar el archivo")
                } footer: {
                    Text("El archivo siempre va cifrado. Sin la frase nadie puede abrirlo, tampoco Nuvex: guárdala en tu gestor de contraseñas. Una frase de varias palabras es fácil de recordar y difícil de adivinar.")
                        .foregroundStyle(Paleta.textoSecundario)
                }
                if let error {
                    Section { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(Paleta.errorTexto).textSelection(.enabled) }
                }
                Section {
                    HStack {
                        Button("Cancelar", action: cerrar).estiloBoton(.secundario).keyboardShortcut(.cancelAction)
                        Spacer()
                        if exportando { ProgressView().controlSize(.small) }
                        if let reintento {
                            Button("Reintentar") { escribir(en: reintento) }
                                .estiloBoton(.principal)
                                .keyboardShortcut(.defaultAction)
                                .disabled(!puedeExportar)
                                .accessibilityHint("Vuelve a exportar en \(reintento.lastPathComponent)")
                        } else {
                            Button("Exportar…", action: exportar)
                                .estiloBoton(.principal)
                                .keyboardShortcut(.defaultAction)
                                .disabled(!puedeExportar)
                        }
                    }
                }
            }
        }
        .formularioNuvex()
        .frame(width: 520, height: 600)
    }

    private var colorFuerza: Color { [Paleta.error, Paleta.aviso, Paleta.precaucion, Paleta.exito][fuerza] }
    private var textoFuerza: String { ["Demasiado corta", "Débil", "Aceptable", "Muy buena"][fuerza] }

    private func resumen(_ guardado: (url: URL, contrasenas: Int, faltantes: Int)) -> String {
        var texto = "Se guardó \(guardado.url.lastPathComponent)"
        if guardado.contrasenas > 0 { texto += " con \(guardado.contrasenas) contraseña\(guardado.contrasenas == 1 ? "" : "s")" }
        texto += "."
        if guardado.faltantes > 0 { texto += " \(guardado.faltantes) conexión(es) no tenían una contraseña guardada para su servidor y usuario." }
        return texto + " Para importarlo, ábrelo con Nuvex en la otra Mac."
    }

    private func exportar() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.exportacionNuvex]
        panel.nameFieldStringValue = "Conexiones Nuvex \(Date().formatted(.iso8601.year().month().day())).nuvexvpn"
        panel.message = "El archivo va cifrado con tu frase."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        escribir(en: url)
    }

    /// Escribe el archivo. Si las conexiones cambiaron mientras se leían las
    /// contraseñas, no escribe nada y conserva selección y destino para reintentar.
    private func escribir(en url: URL) {
        let ids = seleccion
        let antes = modelo.instantaneaExportacion(ids)
        let perfiles = antes.perfiles
        let correo = incluirCorreo ? Preferencias.shared.ajustes.correo.filter { ids.contains($0.key) } : [:]
        let fraseUsada = frase
        let conContrasenas = incluirContrasenas
        exportando = true
        error = nil
        reintento = nil
        Task {
            defer { exportando = false }
            do {
                var contrasenas: [String: String]?
                if conContrasenas {
                    // Una contraseña que no consta de este servidor y usuario
                    // no se exporta: al importarla se vincularía a otro destino.
                    contrasenas = try await ExportacionCoherente.leer(
                        antes: antes, actual: { modelo.instantaneaExportacion(ids) },
                        lector: { lote in
                            try await VPNModel.leerParaExportar(
                                lote, razon: "Exportar las contraseñas de \(perfiles.count) conexión(es) de Nuvex")
                        })
                }
                let contenido = ContenidoExportado(creado: Date(), app: InfoVersion.actual.corta, conexiones: perfiles,
                                                   contrasenas: contrasenas, correo: correo.isEmpty ? nil : correo)
                let datos = try await Task.detached(priority: .userInitiated) {
                    try CifradoExportacion.cifrar(contenido, frase: fraseUsada)
                }.value
                try escribirPrivado(datos, en: url)
                Log.escribir("exportadas \(perfiles.count) conexiones\(conContrasenas ? " con contraseñas" : "")")
                frase = ""
                repetir = ""
                guardado = (url, contrasenas?.count ?? 0, conContrasenas ? perfiles.count - (contrasenas?.count ?? 0) : 0)
            } catch let cambio as ExportacionCoherente.Cambio {
                Log.escribir("exportacion estado=cambio_durante_lectura")
                self.error = cambio.localizedDescription
                reintento = url
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Importar

@MainActor
enum VentanaImportar {
    static func mostrar(modelo: VPNModel, archivo: URL? = nil) {
        Ventanas.mostrar("importar", titulo: "Importar conexiones",
                         vista: VistaImportar(modelo: modelo, cerrar: { Ventanas.cerrar("importar") }, archivo: archivo),
                         tamano: NSSize(width: 540, height: 560))
    }
}

struct ElementoImportacion: Identifiable {
    let perfil: VPNProfile
    let contrasena: String?
    let correo: ConfigCorreo?
    /// Conexión instalada con el mismo id, si la hay.
    let existente: VPNProfile?
    var accion: AccionImportacion
    var motivoInvalido: String?
    var id: String { perfil.id }
}

struct VistaImportar: View {
    @ObservedObject var modelo: VPNModel
    let cerrar: () -> Void
    @State var archivo: URL?
    @State private var frase = ""
    @State private var abriendo = false
    @State private var elementos: [ElementoImportacion]?
    @State private var importando = false
    @State private var error: String?
    @State private var terminado: String?
    @State private var importacionCompleta = false
    @State private var ayudanteImportacion: ResumenGuardado.Paso = .noAplica
    @State private var idsFinales: [String: String] = [:]
    /// Conexiones importadas, para ofrecer la acción siguiente de cada una.
    @State private var importadas: [(id: String, nombre: String)] = []

    private var busy: Bool { modelo.guardandoConfiguracion || modelo.instalandoAyudante }

    var body: some View {
        Form {
            if let terminado {
                Section {
                    Label(importacionCompleta ? "Importación completa" : "Importación con pendientes",
                          systemImage: importacionCompleta ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(importacionCompleta ? Paleta.exitoTexto : Paleta.avisoTexto)
                    Text(terminado).foregroundStyle(Paleta.textoSecundario).fixedSize(horizontal: false, vertical: true)
                }
                if !importadas.isEmpty {
                    Section("Siguiente paso") {
                        ForEach(importadas, id: \.id) { importada in
                            accionPosterior(importada.id, nombre: importada.nombre)
                        }
                    }
                }
                Section {
                    HStack { Spacer(); Button("Listo", action: cerrar).estiloBoton(.principal).keyboardShortcut(.defaultAction) }
                }
            } else if let elementos {
                vistaPrevia(elementos)
            } else {
                Section {
                    LabeledContent("Archivo") {
                        HStack {
                            Text(archivo?.lastPathComponent ?? "Ninguno").foregroundStyle(Paleta.textoSecundario).lineLimit(1).truncationMode(.middle)
                            Button("Elegir…", action: elegir)
                        }
                    }
                    SecureField("Frase", text: $frase, prompt: Text("La que se usó al exportar"))
                        .onSubmit(abrir)
                } footer: {
                    Text("Nada cambia hasta que revises las conexiones y pulses Importar.").foregroundStyle(Paleta.textoSecundario)
                }
                if let error {
                    Section { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(Paleta.errorTexto).textSelection(.enabled) }
                }
                Section {
                    HStack {
                        Button("Cancelar", action: cerrar).estiloBoton(.secundario).keyboardShortcut(.cancelAction)
                        Spacer()
                        if abriendo { ProgressView().controlSize(.small) }
                        Button("Abrir", action: abrir)
                            .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                            .disabled(archivo == nil || frase.isEmpty || abriendo)
                    }
                }
            }
        }
        .formularioNuvex()
        .frame(width: 540, height: 560)
    }

    @ViewBuilder
    private func vistaPrevia(_ lista: [ElementoImportacion]) -> some View {
        Section {
            ForEach(lista.indices, id: \.self) { indice in
                let elemento = lista[indice]
                HStack(alignment: .top, spacing: Espacio.m) {
                    IconoCuadrado(simbolo: "lock.fill", color: ColorConexion.para(elemento.perfil.id))
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text(elemento.perfil.name)
                        Text([elemento.perfil.server, elemento.perfil.username,
                              elemento.contrasena == nil ? "sin contraseña" : "con contraseña",
                              elemento.correo == nil ? nil : "código por correo"]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                        if let motivo = elemento.motivoInvalido {
                            Text(motivo).font(Tipo.nota).foregroundStyle(Paleta.errorTexto)
                        } else {
                            // Qué se aplicará, qué pasa con la contraseña y qué quedará pendiente.
                            let fila = VistaPreviaImportacion.fila(
                                perfil: elemento.perfil, accion: elemento.accion, existente: elemento.existente,
                                traeContrasena: elemento.contrasena != nil,
                                contrasenaActual: modelo.passwordStatuses[elemento.perfil.id],
                                vinculo: modelo.vinculos[elemento.perfil.id])
                            Text(fila.aplicar).font(Tipo.nota)
                                .fixedSize(horizontal: false, vertical: true)
                            if elemento.accion != .omitir {
                                Label(fila.credencial, systemImage: "key")
                                    .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let pendiente = fila.pendiente {
                                Label("Pendiente: \(pendiente)", systemImage: "exclamationmark.circle")
                                    .font(Tipo.nota).foregroundStyle(Paleta.avisoTexto)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Spacer()
                    Picker("", selection: Binding(get: { elementos?[indice].accion ?? .omitir },
                                                  set: { elementos?[indice].accion = $0 })) {
                        if elemento.existente != nil {
                            Text("Reemplazar «\(elemento.existente!.name)»").tag(AccionImportacion.reemplazar)
                            Text("Importar como copia").tag(AccionImportacion.copia)
                        } else {
                            Text("Añadir").tag(AccionImportacion.agregar)
                        }
                        Text("Omitir").tag(AccionImportacion.omitir)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(elemento.motivoInvalido != nil)
                }
            }
        } header: {
            Text("Conexiones del archivo")
        } footer: {
            Text("Reemplazar actualiza la conexión que ya tienes con ese mismo origen. Si cambia su servidor o usuario y el archivo no trae contraseña, la guardada se retira y no se usa con el destino nuevo.")
                .foregroundStyle(Paleta.textoSecundario)
        }
        if let activa = modelo.vpns.first(where: \.connected) {
            Section { Label("Desconecta «\(activa.name)» para importar: las conexiones no pueden cambiar con una VPN activa.",
                            systemImage: "lock.fill").foregroundStyle(Paleta.avisoTexto) }
        }
        if let error {
            Section { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(Paleta.errorTexto).textSelection(.enabled) }
        }
        Section {
            HStack {
                Button("Cancelar", action: cerrar).estiloBoton(.secundario).keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                let cuenta = lista.filter { $0.accion != .omitir && $0.motivoInvalido == nil }.count
                Button(cuenta == 1 ? "Importar 1 conexión" : "Importar \(cuenta) conexiones", action: importar)
                    .estiloBoton(.principal).keyboardShortcut(.defaultAction)
                    .disabled(cuenta == 0 || busy || importando || modelo.hayAlgunaConectada)
            }
        }
    }

    private func elegir() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.exportacionNuvex, .data]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK { archivo = panel.url; error = nil }
    }

    private func abrir() {
        guard let archivo, !frase.isEmpty else { return }
        let fraseUsada = frase
        abriendo = true
        error = nil
        Task {
            defer { abriendo = false }
            do {
                let datos = try Data(contentsOf: archivo)
                let contenido = try await Task.detached(priority: .userInitiated) {
                    try CifradoExportacion.descifrar(datos, frase: fraseUsada)
                }.value
                frase = ""
                elementos = contenido.conexiones.map { perfil in
                    let existente = modelo.profiles.first { $0.id == perfil.id }
                    let mismoNombre = modelo.profiles.contains { $0.id != perfil.id && $0.name == perfil.name }
                    return ElementoImportacion(perfil: perfil, contrasena: contenido.contrasenas?[perfil.id],
                                               correo: contenido.correo?[perfil.id], existente: existente,
                                               accion: existente != nil ? .reemplazar : (mismoNombre ? .omitir : .agregar),
                                               motivoInvalido: Validacion.motivo(perfil))
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func importar() {
        guard let elementos else { return }
        var perfiles = modelo.profiles
        var contrasenas: [String: String] = [:]
        var correo: [String: ConfigCorreo] = [:]
        idsFinales = [:]
        for elemento in elementos where elemento.motivoInvalido == nil {
            var perfil = elemento.perfil.normalizado
            switch elemento.accion {
            case .omitir: continue
            case .agregar:
                perfiles.append(perfil)
            case .reemplazar:
                if let i = perfiles.firstIndex(where: { $0.id == perfil.id }) { perfiles[i] = perfil } else { perfiles.append(perfil) }
            case .copia:
                perfil = VPNProfile(id: VPNProfile.nuevo().id, name: perfil.name + " (importada)", server: perfil.server,
                                    username: perfil.username, trust: perfil.trust, realm: perfil.realm,
                                    manageRoutes: perfil.manageRoutes, manageDNS: perfil.manageDNS, enabled: perfil.enabled)
                perfiles.append(perfil)
            }
            idsFinales[elemento.perfil.id] = perfil.id
            if let contrasena = elemento.contrasena { contrasenas[perfil.id] = contrasena }
            if let config = elemento.correo { correo[perfil.id] = config }
        }
        guard perfiles.count <= 64 else { error = "Nuvex admite hasta 64 conexiones."; return }
        error = nil
        importando = true
        let ids = Set(idsFinales.values)
        let sinContrasena = elementos.filter { idsFinales[$0.perfil.id] != nil && $0.contrasena == nil }.count
        // Importar aplica el cambio y retira la contraseña de un destino
        // distinto: la conexión queda pendiente de «Añadir contraseña».
        modelo.guardarPerfiles(perfiles, passwords: contrasenas, ajustes: .importarCorreo(correo),
                               politica: .retirarAnterior) { resultado in
            terminarImportacion(resultado, ids: ids, sinContrasena: sinContrasena)
        }
    }

    private func terminarImportacion(_ resultado: ResultadoGuardado, ids: Set<String>, sinContrasena: Int) {
        importando = false
        guard resultado.confirmaImportacion(ids) else {
            error = resultado.avisos.first ?? "No se pudieron importar las conexiones."
            return
        }
        ayudanteImportacion = resultado.resumen.ayudante
        Log.escribir("importadas \(ids.count) conexiones")
        terminado = (ids.count == 1 ? "Se importó 1 conexión." : "Se importaron \(ids.count) conexiones.")
            + (sinContrasena > 0 ? " \(sinContrasena == 1 ? "Una no traía" : "\(sinContrasena) no traían") contraseña." : "")
            + (resultado.avisos.isEmpty ? "" : " Pendientes: " + resultado.avisos.joined(separator: " "))
        importadas = modelo.profiles.filter { ids.contains($0.id) }.map { ($0.id, $0.name) }
        // Completa solo si cada conexión importada puede conectar ya.
        importacionCompleta = resultado.completo && importadas.allSatisfy { disponibilidad($0.id) == .lista }
        elementos = nil
    }

    /// Una acción por conexión importada: la que falta para poder conectar.
    private func disponibilidad(_ id: String) -> VistaPreviaImportacion.Disponibilidad {
        VistaPreviaImportacion.disponibilidad(estado: modelo.passwordStatuses[id],
                                              credencialVigente: modelo.credencialVigente(id),
                                              ayudante: ayudanteImportacion)
    }

    @ViewBuilder
    private func accionPosterior(_ id: String, nombre: String) -> some View {
        let estado = disponibilidad(id)
        let falta = estado == .faltaContrasena
        LabeledContent {
            Button(falta ? "Añadir contraseña…" : "Abrir conexión") {
                AperturaAjustes.abrir(modelo, conexion: id, pagina: .conexion(id))
                cerrar()
            }
            .accessibilityLabel(falta ? "Añadir la contraseña de \(nombre)" : "Abrir la conexión \(nombre)")
        } label: {
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text(nombre)
                Text(estado == .lista ? "Lista para conectar desde la barra de menús."
                     : falta ? "Falta la contraseña para conectar."
                     : "Revisa la conexión: no se pudo confirmar que esté preparada.")
                    .font(Tipo.nota).foregroundStyle(estado == .lista ? Paleta.textoSecundario : Paleta.avisoTexto)
            }
        }
    }
}
