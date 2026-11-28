import AppKit
import NuvexControl
import SwiftUI

/// Instala el comando `nuvex` y la habilidad para Claude Code y Codex sin
/// tocar nada que no haya creado Nuvex.
enum IntegracionAsistentes {
    static let marca = "<!-- nuvex-vpn: gestionado por Nuvex."
    private static let home = URL(fileURLWithPath: Paths.userHome, isDirectory: true)

    struct Destino: Identifiable {
        let id: String
        let nombre: String
        /// Una herramienta puede tener más de una raíz activa. Codex Desktop
        /// aísla su hogar, mientras Codex CLI conserva `~/.codex`.
        let raices: [URL]

        func carpeta(en raiz: URL) -> URL {
            raiz.appendingPathComponent("skills/nuvex-vpn", isDirectory: true)
        }

        func archivo(en raiz: URL) -> URL { carpeta(en: raiz).appendingPathComponent("SKILL.md") }
    }

    enum Estado: Equatable {
        case sinHerramienta, ausente, instalada, desactualizada, ajena
    }

    static let destinos = [
        Destino(id: "claude", nombre: "Claude Code", raices: [
            home.appendingPathComponent(".claude", isDirectory: true),
        ]),
        Destino(id: "codex", nombre: "Codex", raices: AutorizacionAgentes.raicesCodex(home: home)),
    ]

    static var plantilla: String? {
        Bundle.main.url(forResource: "nuvex-vpn-SKILL", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { AutorizacionAgentes.personalizarHabilidad($0, comando: comandoParaAgentes) }
    }

    static func estado(_ destino: Destino) -> Estado {
        let archivos = FileManager.default
        let raices = destino.raices.filter { archivos.fileExists(atPath: $0.path) }
        guard !raices.isEmpty else { return .sinHerramienta }
        let estados = raices.map { estado(destino, en: $0, archivos: archivos) }
        if estados.contains(.ajena) { return .ajena }
        if estados.allSatisfy({ $0 == .instalada }) { return .instalada }
        if estados.contains(.desactualizada) { return .desactualizada }
        return .ausente
    }

    static func instalar(_ destino: Destino) throws {
        guard let plantilla else { throw CocoaError(.fileNoSuchFile) }
        let archivos = FileManager.default
        let raices = destino.raices.filter { archivos.fileExists(atPath: $0.path) }
        guard !raices.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        guard !raices.contains(where: { estado(destino, en: $0, archivos: archivos) == .ajena })
        else { throw CocoaError(.fileWriteFileExists) }
        for raiz in raices {
            let carpeta = destino.carpeta(en: raiz)
            try archivos.createDirectory(at: carpeta, withIntermediateDirectories: true)
            try plantilla.write(to: destino.archivo(en: raiz), atomically: true, encoding: .utf8)
        }
    }

    static func quitar(_ destino: Destino) throws {
        let archivos = FileManager.default
        for raiz in destino.raices where archivos.fileExists(atPath: raiz.path) {
            try ArchivoGestionado.quitar(carpeta: destino.carpeta(en: raiz),
                                         archivo: destino.archivo(en: raiz), marca: marca)
        }
    }

    // MARK: Comando

    static let enlace = home.appendingPathComponent(".local/bin/nuvex")
    /// Ruta estable del usuario real. No depende de HOME, que los agentes
    /// pueden redirigir a su propio contenedor.
    static let comandoParaAgentes = enlace.path

    /// El ejecutable dentro de esta app.
    static var comandoIncluido: URL? {
        Bundle.main.resourceURL.map { $0.appendingPathComponent("bin/nuvex") }
            .flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }

    enum EstadoComando: Equatable {
        case noIncluido
        case ausente
        case instalado
        /// Apunta a otra copia de Nuvex.
        case otraCopia(String)
        /// Hay un archivo que no creó Nuvex.
        case ajeno
    }

    static func estadoComando() -> EstadoComando {
        guard let incluido = comandoIncluido else { return .noIncluido }
        guard let destino = try? FileManager.default.destinationOfSymbolicLink(atPath: enlace.path) else {
            return FileManager.default.fileExists(atPath: enlace.path) ? .ajeno : .ausente
        }
        if destino == incluido.path { return .instalado }
        return destino.contains("Nuvex") && destino.hasSuffix("/bin/nuvex") ? .otraCopia(destino) : .ajeno
    }

    static func instalarComando() throws {
        guard let incluido = comandoIncluido else { throw CocoaError(.fileNoSuchFile) }
        switch estadoComando() {
        case .ajeno: throw CocoaError(.fileWriteFileExists)
        case .otraCopia: try FileManager.default.removeItem(at: enlace)
        case .instalado: return
        default: break
        }
        try FileManager.default.createDirectory(at: enlace.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: enlace, withDestinationURL: incluido)
    }

    static func quitarComando() throws {
        switch estadoComando() {
        case .instalado, .otraCopia:
            // Una regla fuera del sandbox nunca debe quedar apuntando a una
            // ruta que Nuvex ya no administra.
            for destino in destinos { try revocar(destino) }
            try FileManager.default.removeItem(at: enlace)
        default: break
        }
    }

    // MARK: Autorización persistente del agente

    static func estadoAutorizacion(_ destino: Destino) -> AutorizacionAgentes.Estado {
        guard estadoComando() == .instalado else { return .noDisponible }
        let archivos = FileManager.default
        let raices = destino.raices.filter { archivos.fileExists(atPath: $0.path) }
        guard !raices.isEmpty else { return .noDisponible }
        let estados = raices.map { estadoAutorizacion(destino, en: $0) }
        if estados.contains(.ajena) { return .ajena }
        if estados.allSatisfy({ $0 == .instalada }) { return .instalada }
        if estados.allSatisfy({ $0 == .ausente }) { return .ausente }
        return .parcial
    }

    static func autorizar(_ destino: Destino) throws {
        guard estadoComando() == .instalado else { throw CocoaError(.fileNoSuchFile) }
        let archivos = FileManager.default
        let raices = destino.raices.filter { archivos.fileExists(atPath: $0.path) }
        guard !raices.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        guard !raices.contains(where: { estadoAutorizacion(destino, en: $0) == .ajena })
        else { throw CocoaError(.fileWriteFileExists) }
        for raiz in raices {
            switch destino.id {
            case "codex":
                try AutorizacionAgentes.instalarCodex(raiz: raiz, comando: comandoParaAgentes)
            case "claude":
                try AutorizacionAgentes.instalarClaude(raiz: raiz, comando: comandoParaAgentes)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }

    static func revocar(_ destino: Destino) throws {
        let archivos = FileManager.default
        for raiz in destino.raices where archivos.fileExists(atPath: raiz.path) {
            switch destino.id {
            case "codex": try AutorizacionAgentes.quitarCodex(raiz: raiz)
            case "claude":
                try AutorizacionAgentes.quitarClaude(raiz: raiz, comando: comandoParaAgentes)
            default: break
            }
        }
    }

    private static func estado(_ destino: Destino, en raiz: URL,
                               archivos: FileManager) -> Estado {
        switch ArchivoGestionado.estado(carpeta: destino.carpeta(en: raiz),
                                        archivo: destino.archivo(en: raiz),
                                        marca: marca, archivos: archivos) {
        case .ausente: return .ausente
        case .gestionado(let actual): return actual == plantilla ? .instalada : .desactualizada
        case .ajeno: return .ajena
        }
    }

    private static func estadoAutorizacion(_ destino: Destino,
                                            en raiz: URL) -> AutorizacionAgentes.Estado {
        switch destino.id {
        case "codex":
            return AutorizacionAgentes.estadoCodex(raiz: raiz, comando: comandoParaAgentes)
        case "claude":
            return AutorizacionAgentes.estadoClaude(raiz: raiz, comando: comandoParaAgentes)
        default:
            return .noDisponible
        }
    }

    /// Prepara de una vez el comando y las habilidades de los asistentes que
    /// ya estén instalados. Conserva archivos ajenos y no cambia la política
    /// de autorización elegida por la persona.
    static func preparar() throws {
        try instalarComando()
        for destino in destinos {
            switch estado(destino) {
            case .ausente, .desactualizada:
                try instalar(destino)
            case .sinHerramienta, .instalada, .ajena:
                // Una habilidad ajena se conserva y no impide preparar el
                // resto de herramientas detectadas.
                continue
            }
        }
    }

    /// Componentes de la automatización, en orden de dependencia. Lo ajeno se
    /// conserva y nunca recibe permisos.
    static func componentes() -> [PreparacionAutomatizacion.Componente] {
        var lista = [PreparacionAutomatizacion.Componente(
            id: "comando", nombre: "Comando nuvex",
            omitir: {
                switch estadoComando() {
                case .noIncluido: return "Esta copia de Nuvex no incluye el comando."
                case .ajeno: return "Ya hay otro archivo nuvex que no creó Nuvex; se conserva."
                default: return nil
                }
            },
            listo: { estadoComando() == .instalado },
            aplicar: instalarComando)]
        for destino in destinos {
            lista.append(.init(
                id: "habilidad.\(destino.id)", nombre: "Habilidad para \(destino.nombre)", requiere: "comando",
                omitir: {
                    switch estado(destino) {
                    case .sinHerramienta: return "\(destino.nombre) no está instalado en esta Mac."
                    case .ajena: return "Hay una habilidad que no gestiona Nuvex; se conserva."
                    default: return nil
                    }
                },
                listo: { estado(destino) == .instalada },
                aplicar: { try instalar(destino) }))
            lista.append(.init(
                id: "acceso.\(destino.id)", nombre: "Acceso de \(destino.nombre) al comando",
                requiere: "habilidad.\(destino.id)",
                omitir: {
                    switch estadoAutorizacion(destino) {
                    case .noDisponible: return "\(destino.nombre) no permite configurar este acceso."
                    case .ajena: return "Hay una regla que no gestiona Nuvex; se conserva."
                    default: return nil
                    }
                },
                listo: { estadoAutorizacion(destino) == .instalada },
                aplicar: { try autorizar(destino) }))
        }
        return lista
    }

    struct PreparacionIncompleta: LocalizedError {
        let pendientes: [String]
        var errorDescription: String? { "Quedó pendiente: \(pendientes.joined(separator: ", "))." }
    }

    /// Onboarding completo y explícito: un solo clic instala los componentes
    /// gestionados y autoriza únicamente el CLI de Nuvex para los agentes cuya
    /// habilidad quedó instalada. Un fallo no detiene el resto.
    static func configurar() throws {
        let pendientes = PreparacionAutomatizacion.ejecutar(componentes()).filter(\.estado.pendiente)
        guard pendientes.isEmpty else { throw PreparacionIncompleta(pendientes: pendientes.map(\.descripcion)) }
    }

    /// Al actualizar Nuvex, sincroniza solamente habilidades que la propia app
    /// ya gestionaba. No instala integraciones nuevas ni concede permisos.
    static func actualizarGestionados() throws {
        for destino in destinos where estado(destino) == .desactualizada {
            try instalar(destino)
        }
    }

    /// Ejecuta el comando instalado contra el socket real de esta app. Así el
    /// diagnóstico cubre enlace, ejecutable, autorización y versión del
    /// protocolo, no solo la existencia de archivos.
    static func comprobarComando() async -> Comprobacion {
        let estado = estadoComando()
        guard estado == .instalado else {
            return Comprobacion(nombre: "Comando nuvex", ok: false, detalle: descripcionComando(estado))
        }
        return await Task.detached(priority: .utility) {
            do {
                let resultado = try Proceso.ejecutar(enlace.path, args: ["estado", "--json"],
                                                     entorno: Paths.environment, limite: 15)
                let mensajes = resultado.salida.split(separator: "\n").compactMap { linea in
                    try? Linea.decodificar(Mensaje.self, de: Data(linea.utf8))
                }
                guard resultado.codigo == CodigoSalida.ok.rawValue,
                      mensajes.last?.tipo == .resultado, mensajes.last?.salida == .ok else {
                    let detalle = resultado.error.trimmingCharacters(in: .whitespacesAndNewlines)
                    return Comprobacion(nombre: "Comando nuvex", ok: false,
                                        detalle: detalle.isEmpty ? "Se ejecutó, pero no respondió correctamente" : detalle)
                }
                return Comprobacion(nombre: "Comando nuvex", ok: true,
                                    detalle: "Instalado y comunicado con esta copia de Nuvex")
            } catch {
                return Comprobacion(nombre: "Comando nuvex", ok: false,
                                    detalle: "No respondió: \(error.localizedDescription)")
            }
        }.value
    }

    private static func descripcionComando(_ estado: EstadoComando) -> String {
        switch estado {
        case .noIncluido: return "Esta compilación no incluye el comando"
        case .ausente: return "No instalado"
        case .instalado: return "Instalado"
        case .otraCopia: return "Apunta a otra copia de Nuvex"
        case .ajeno: return "Ya existe un comando ajeno que Nuvex no modifica"
        }
    }
}

// MARK: - Página de Ajustes

struct AjustesAutomatizacion: View {
    @ObservedObject var modelo: VPNModel
    @ObservedObject private var preferencias = Preferencias.shared
    @State private var estadoComando: IntegracionAsistentes.EstadoComando = ModoDemostracion.activo ? .instalado : IntegracionAsistentes.estadoComando()
    @State private var estados: [String: IntegracionAsistentes.Estado] = [:]
    @State private var autorizaciones: [String: AutorizacionAgentes.Estado] = [:]
    @State private var comprobaciones: [Comprobacion]?
    @State private var error: String?
    @State private var errorPreferencias: String?
    @State private var comprobando = false
    /// Resultado por componente de la última preparación desde esta pantalla.
    @State private var pasos: [PasoPreparacion]?
    @State private var inicioActivo = false
    private var hayPendiente: Bool { pasos?.contains { $0.estado.pendiente } == true }

    private var comandoResumen: ResumenAutomatizacion.Comando {
        switch estadoComando {
        case .instalado: return .instalado
        case .ausente: return .ausente
        case .otraCopia: return .otraCopia
        case .noIncluido: return .noIncluido
        case .ajeno: return .ajeno
        }
    }

    /// La muestra de depuración no depende del registro real de inicio de sesión.
    private var inicioResumen: ResumenAutomatizacion.Inicio {
        if ModoDemostracion.activo || InicioDeSesion.activo { return .activo }
        return InicioDeSesion.requiereAprobacion ? .requiereAprobacion : .inactivo
    }

    private var asistentesResumen: [ResumenAutomatizacion.Asistente] {
        IntegracionAsistentes.destinos.map { destino in
            let habilidad = estados[destino.id] ?? .sinHerramienta
            let acceso = autorizaciones[destino.id] ?? .noDisponible
            return .init(nombre: destino.nombre, detectado: habilidad != .sinHerramienta,
                         preparado: habilidad == .instalada && acceso == .instalada,
                         ajeno: habilidad == .ajena || acceso == .ajena)
        }
    }

    /// Lo primero que falta, con la acción que lo resuelve; nil si está lista.
    private var pendienteAutomatizacion: String? {
        ResumenAutomatizacion.pendiente(comando: comandoResumen, asistentes: asistentesResumen)
    }

    /// Solo cuentan las conexiones activadas: Terminal no ofrece las demás.
    private var disponibilidad: ResumenAutomatizacion.Disponibilidad {
        let habilitadas = modelo.profiles.filter(\.enabled)
        return ResumenAutomatizacion.disponibilidad(
            politica: { switch preferencias.ajustes.politicaAsistentes {
                case .noPermitir: return .noPermitir
                case .preguntar: return .preguntar
                case .permitir: return .permitir
            } }(), conexiones: habilitadas.count,
            excluidas: habilitadas.filter { preferencias.ajustes.bloqueadasParaAsistentes.contains($0.id) }.count,
            inicio: inicioResumen)
    }

    private var resumenLista: String { ResumenAutomatizacion.lista(asistentes: asistentesResumen) }

    private var automatizacionLista: Bool { pendienteAutomatizacion == nil }

    private var politica: Binding<PoliticaAsistentes> {
        Binding(get: { preferencias.ajustes.politicaAsistentes },
                set: { nueva in modificarPreferencias { $0.politicaAsistentes = nueva } })
    }

    private func preparable(_ destino: IntegracionAsistentes.Destino) -> Bool {
        let habilidad = estados[destino.id] ?? .sinHerramienta
        let acceso = autorizaciones[destino.id] ?? .noDisponible
        return habilidad != .sinHerramienta && habilidad != .ajena && acceso != .ajena && acceso != .noDisponible
    }

    private func refrescar() {
        inicioActivo = ModoDemostracion.activo || InicioDeSesion.activo
        if ModoDemostracion.activo {
            estadoComando = .instalado
            estados = ["codex": .instalada, "claude": .instalada]
            autorizaciones = ["codex": .instalada, "claude": .instalada]
            return
        }
        estadoComando = IntegracionAsistentes.estadoComando()
        estados = Dictionary(uniqueKeysWithValues: IntegracionAsistentes.destinos.map { ($0.id, IntegracionAsistentes.estado($0)) })
        autorizaciones = Dictionary(uniqueKeysWithValues: IntegracionAsistentes.destinos.map {
            ($0.id, IntegracionAsistentes.estadoAutorizacion($0))
        })
    }

    private func intentar(_ accion: () throws -> Void) {
        do { try accion(); error = nil } catch { self.error = "No se pudo completar: \(error.localizedDescription)" }
        refrescar()
    }

    private func modificarPreferencias(_ cambio: (inout AjustesApp) -> Void) {
        errorPreferencias = preferencias.modificar(cambio)
            ? nil
            : "No se pudo guardar el cambio. Revisa los permisos del archivo de ajustes e inténtalo de nuevo."
    }

    private func comprobarPreparacion() async {
        comprobando = true
        defer { comprobando = false }
        refrescar()
        if ModoDemostracion.activo {
            comprobaciones = [Comprobacion(nombre: "Integraciones", ok: true, detalle: "Configuradas para esta muestra.")]
            return
        }
        let base = modelo.control?.diagnostico() ?? ControlRemoto.porAreas([(.automatizacion,
            Comprobacion(nombre: "Control remoto", ok: false,
                         detalle: "El servicio de automatización todavía no está disponible."))])
        var extras: [Comprobacion] = [await IntegracionAsistentes.comprobarComando()]
        extras.append(contentsOf: IntegracionAsistentes.destinos.compactMap(comprobacionHabilidad))
        extras.append(contentsOf: IntegracionAsistentes.destinos.compactMap(comprobacionAutorizacion))
        extras.append(Comprobacion(
            nombre: "Abrir al iniciar sesión", ok: InicioDeSesion.activo,
            detalle: InicioDeSesion.activo ? "Activado" : InicioDeSesion.requiereAprobacion
                ? "Pendiente de aprobación en Ajustes del Sistema" : "Desactivado"
        ))
        comprobaciones = ControlRemoto.ordenarPorArea(base + ControlRemoto.porAreas(extras.map { (.automatizacion, $0) }))
    }

    /// Una sola acción: aplica cada componente por separado y, al repetirla,
    /// solo lo que quedó pendiente. `solo`: preparar una integración concreta.
    /// Abrir al iniciar sesión es una elección aparte y no se incluye.
    private func configurarAutomaticamente(solo elegido: Set<String>? = nil) {
        // Con pendientes, el botón es «Reintentar lo pendiente»: solo eso.
        let reintento = elegido ?? (hayPendiente ? Set(pasos?.filter(\.estado.pendiente).map(\.id) ?? []) : nil)
        let resultado = PreparacionAutomatizacion.ejecutar(IntegracionAsistentes.componentes(), solo: reintento)
        pasos = resultado
        let pendientes = resultado.filter(\.estado.pendiente)
        error = pendientes.isEmpty ? nil
            : "Quedó pendiente: \(pendientes.map(\.nombre).joined(separator: ", ")). Lo demás se aplicó; pulsa «Reintentar lo pendiente»."
        refrescar()
        Task { await comprobarPreparacion() }
    }

    var body: some View {
        Form {
            if let aviso = preferencias.soloLectura {
                Section { Label(aviso, systemImage: "lock.fill").foregroundStyle(Paleta.avisoTexto) }
            }
            Section {
                HStack(spacing: Espacio.l) {
                    IconoCuadrado(simbolo: "wand.and.stars", color: Paleta.acento,
                                  lado: Tamano.iconoCabecera)
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        // Primero lo que falta instalar; si está instalada, lo
                        // que los asistentes pueden hacer ahora mismo.
                        Text(automatizacionLista ? disponibilidad.titulo : "Configura la automatización")
                            .font(Tipo.encabezado)
                        Text(pendienteAutomatizacion.map { $0 } ?? "\(disponibilidad.detalle) \(resumenLista)")
                            .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(hayPendiente ? "Reintentar lo pendiente" : automatizacionLista ? "Actualizar" : "Configurar") {
                        configurarAutomaticamente()
                    }
                        // Con tinte solo si falta algo; si ya está lista, una acción secundaria.
                        .estiloBoton(automatizacionLista && !hayPendiente ? .secundario : .principal)
                        .disabled(comprobando || estadoComando == .noIncluido || estadoComando == .ajeno)
                }
                .padding(.vertical, Espacio.xs)
                if let pasos {
                    ForEach(pasos) { paso in ResultadoPaso(paso: paso) }
                }
                Toggle(isOn: Binding(get: { inicioActivo },
                                     set: { valor in intentar { try InicioDeSesion.cambiar(valor) } })) {
                    VStack(alignment: .leading, spacing: Espacio.xxs) {
                        Text("Abrir Nuvex al iniciar sesión")
                        Text("Opcional. Sin ella, los asistentes solo pueden usar Nuvex mientras esté abierta.")
                            .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                    }
                }
                .disabled(ModoDemostracion.activo)
                if InicioDeSesion.requiereAprobacion {
                    LabeledContent {
                        Button("Abrir Ajustes del Sistema…") { InicioDeSesion.abrirAjustesDelSistema() }
                    } label: {
                        Label("Permite Nuvex en los ítems de inicio", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Paleta.avisoTexto)
                    }
                }
            } footer: {
                Text("Los asistentes solo pueden usar el comando oficial. Puedes retirar su acceso cuando quieras.")
                    .foregroundStyle(Paleta.textoSecundario)
            }
            Section {
                Picker("Terminal y asistentes", selection: politica) {
                    Text("No permitir").tag(PoliticaAsistentes.noPermitir)
                    Text("Pedir confirmación en la Mac").tag(PoliticaAsistentes.preguntar)
                    Text("Conectar sin preguntar").tag(PoliticaAsistentes.permitir)
                }
                Toggle("Avisar cuando un asistente conecte o desconecte", isOn: Binding(
                    get: { preferencias.ajustes.avisarAccionesAsistentes },
                    set: { valor in modificarPreferencias { $0.avisarAccionesAsistentes = valor } }))
                if let errorPreferencias {
                    Label(errorPreferencias, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Paleta.errorTexto)
                }
            } header: {
                Text("Permisos")
            } footer: {
                Text("Con «Conectar sin preguntar», un asistente puede conectar tus VPN aunque no estés frente a la Mac.")
                    .foregroundStyle(Paleta.textoSecundario)
            }
            .disabled(preferencias.soloLectura != nil)

            if !modelo.profiles.isEmpty {
                Section {
                    ForEach(modelo.profiles) { perfil in
                        Toggle(isOn: Binding(
                            get: { !preferencias.ajustes.bloqueadasParaAsistentes.contains(perfil.id) },
                            set: { permitida in
                                modificarPreferencias {
                                    if permitida { $0.bloqueadasParaAsistentes.remove(perfil.id) }
                                    else { $0.bloqueadasParaAsistentes.insert(perfil.id) }
                                }
                            })) {
                            Label { Text(perfil.name) } icon: {
                                IconoCuadrado(simbolo: "lock.fill", color: ColorConexion.para(perfil.id))
                            }
                        }
                    }
                } header: {
                    Text("Conexiones disponibles para asistentes")
                }
                .disabled(preferencias.ajustes.politicaAsistentes == .noPermitir || preferencias.soloLectura != nil)
            }

            Section {
                LabeledContent("Comando nuvex") {
                    Text(descripcion(estadoComando))
                        .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                }
                ForEach(IntegracionAsistentes.destinos) { destino in
                    LabeledContent {
                        if autorizaciones[destino.id] == .instalada {
                            Button("Revocar") { intentar { try IntegracionAsistentes.revocar(destino) } }
                        } else if preparable(destino) {
                            // Prepara solo esta integración (y el comando si falta).
                            Button("Preparar") { configurarAutomaticamente(solo: ["acceso.\(destino.id)"]) }
                                .accessibilityLabel("Preparar \(destino.nombre)")
                                .disabled(comprobando || estadoComando == .noIncluido || estadoComando == .ajeno)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: Espacio.xxs) {
                            Text(destino.nombre)
                            Text(descripcionAgente(destino))
                                .font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                        }
                    }
                }
                if let error {
                    Text(error).foregroundStyle(Paleta.errorTexto).textSelection(.enabled)
                }
            } header: {
                Text("Agentes")
            } footer: {
                Text("Cada asistente muestra su estado y permite retirar su acceso por separado.")
                    .foregroundStyle(Paleta.textoSecundario)
            }

            Section {
                DisclosureGroup("Diagnóstico y comprobaciones") {
                    Button { Task { await comprobarPreparacion() } } label: {
                        if comprobando { ProgressView().controlSize(.small) }
                        else { Text("Volver a comprobar") }
                    }
                    .disabled(comprobando)
                    if let comprobaciones {
                        ForEach(Array(comprobaciones.enumerated()), id: \.offset) { indice, comprobacion in
                            // Un título por área; el nombre se muestra sin repetirla.
                            let partes = comprobacion.nombre.components(separatedBy: " · ")
                            let area = partes.count > 1 ? partes[0] : nil
                            let previa = indice > 0 ? comprobaciones[indice - 1].nombre.components(separatedBy: " · ").first : nil
                            if let area, area != previa {
                                Text(area).font(Tipo.cuerpoEnfasis).accessibilityAddTraits(.isHeader)
                                    .padding(.top, Espacio.s)
                            }
                            Label {
                                VStack(alignment: .leading, spacing: Espacio.xxs) {
                                    Text(area == nil ? comprobacion.nombre : partes.dropFirst().joined(separator: " · "))
                                    Text(comprobacion.detalle).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                                }
                            } icon: {
                                Image(systemName: comprobacion.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(comprobacion.ok ? Paleta.exito : Paleta.aviso)
                            }
                        }
                    }
                }
            } header: {
                Text("Opciones avanzadas")
            } footer: {
                Text("Comprueba localmente permisos, ayudante, Llavero, conexiones, comando y habilidades. No intenta conectar ninguna VPN.")
                    .foregroundStyle(Paleta.textoSecundario)
            }

            Section {
                DisclosureGroup("Comandos de Terminal") {
                    ForEach(["~/.local/bin/nuvex estado", "~/.local/bin/nuvex conectar oficina", "~/.local/bin/nuvex desconectar --todas", "~/.local/bin/nuvex diagnostico"], id: \.self) { ejemplo in
                        HStack {
                            Text(ejemplo).font(Tipo.mono).textSelection(.enabled)
                            Spacer()
                            BotonCopiar(texto: ejemplo, etiqueta: "Copiar \(ejemplo)")
                        }
                    }
                }
            }
        }
        .formularioNuvex()
        .navigationTitle("Terminal y asistentes")
        .onAppear(perform: refrescar)
        .task { await comprobarPreparacion() }
    }

    private func descripcion(_ estado: IntegracionAsistentes.EstadoComando) -> String {
        switch estado {
        case .noIncluido: return "Esta compilación no incluye el comando."
        case .ausente: return "No instalado"
        case .instalado: return "Instalado"
        case .otraCopia: return "Apunta a otra copia de Nuvex; instálalo para usar esta."
        case .ajeno: return "Ya existe otro comando con ese nombre. Revisa el diagnóstico antes de configurarlo."
        }
    }

    private func descripcion(_ estado: IntegracionAsistentes.Estado, _ destino: IntegracionAsistentes.Destino) -> String {
        switch estado {
        case .sinHerramienta: return "\(destino.nombre) no está instalado en esta Mac."
        case .ausente: return "No instalada"
        case .instalada: return "Instalada"
        case .desactualizada: return "Hay una versión más nueva de la habilidad."
        case .ajena: return "Ya existe una habilidad nuvex-vpn que no creó Nuvex; no se modifica."
        }
    }

    private func descripcion(_ estado: AutorizacionAgentes.Estado,
                             _ destino: IntegracionAsistentes.Destino) -> String {
        switch estado {
        case .noDisponible: return "Instala primero el comando y \(destino.nombre)."
        case .ausente: return "Pedirá autorización del agente al salir de su sandbox."
        case .parcial: return "La regla está incompleta o pertenece a otra versión; puedes repararla."
        case .instalada: return "Autorizado para las operaciones rutinarias del CLI de Nuvex."
        case .ajena: return "La configuración existente no tiene una estructura segura para modificarla."
        }
    }

    private func descripcionAgente(_ destino: IntegracionAsistentes.Destino) -> String {
        let habilidad = estados[destino.id] ?? .sinHerramienta
        let acceso = autorizaciones[destino.id] ?? .noDisponible
        if habilidad == .sinHerramienta { return "No detectado en esta Mac" }
        if habilidad == .ajena { return "Tiene una skill ajena que Nuvex no modifica" }
        if acceso == .ajena { return "Su configuración existente no se puede modificar con seguridad" }
        if habilidad == .instalada && acceso == .instalada { return "Listo para usar Nuvex" }
        if habilidad == .desactualizada { return "La skill necesita actualizarse" }
        if habilidad == .ausente { return "Falta configurar la skill" }
        if acceso == .parcial { return "La autorización necesita repararse" }
        return "Falta autorizar el CLI de Nuvex"
    }

    private func comprobacionHabilidad(_ destino: IntegracionAsistentes.Destino) -> Comprobacion? {
        let estado = IntegracionAsistentes.estado(destino)
        guard estado != .sinHerramienta else { return nil }
        return Comprobacion(nombre: "Habilidad para \(destino.nombre)", ok: estado == .instalada,
                            detalle: descripcion(estado, destino))
    }

    private func comprobacionAutorizacion(_ destino: IntegracionAsistentes.Destino) -> Comprobacion? {
        let estado = IntegracionAsistentes.estadoAutorizacion(destino)
        guard estado != .noDisponible else { return nil }
        return Comprobacion(nombre: "Acceso persistente para \(destino.nombre)", ok: estado == .instalada,
                            detalle: descripcion(estado, destino))
    }
}

/// Una línea por componente tras preparar la automatización.
private struct ResultadoPaso: View {
    let paso: PasoPreparacion

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Espacio.xxs) {
                Text(paso.nombre)
                Text(detalle).font(Tipo.nota).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        } icon: {
            Image(systemName: simbolo).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }

    private var detalle: String {
        switch paso.estado {
        case .hecho: return "Aplicado ahora"
        case .listo: return "Ya estaba listo"
        case .omitido(let motivo), .bloqueado(let motivo): return motivo
        case .fallo(let motivo): return "No se pudo aplicar: \(motivo)"
        }
    }

    private var simbolo: String {
        switch paso.estado {
        case .hecho, .listo: return "checkmark.circle.fill"
        case .omitido: return "minus.circle"
        case .fallo, .bloqueado: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch paso.estado {
        case .hecho, .listo: return Paleta.exito
        case .omitido: return .secondary
        case .fallo, .bloqueado: return Paleta.aviso
        }
    }
}
