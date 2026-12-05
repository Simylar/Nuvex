import Foundation

/// Evita que el temporizador de un intento anterior afecte a una reconexión
/// posterior del mismo perfil.
enum VigenciaIntentoConexion {
    static func corresponde(_ intento: Date, al inicioActual: Date?) -> Bool {
        inicioActual == intento
    }
}

// MARK: - Modelo de datos

struct VPNStatus: Decodable, Identifiable {
    let id: String
    let name: String
    let connected: Bool
    let pid: Int
    // El motor no conoce estos datos; la app los completa leyendo el sistema
    // (ver DetallesTunel) mientras la VPN esta conectada.
    var ip: String
    var iface: String
    var networks: [String]
    let enabled: Bool
    let configured: Bool
    let helperReady: Bool
    var inicio: Date? = nil
}

enum EstadoMotor {
    /// Solo una respuesta válida del motor puede confirmar que se detuvieron
    /// todos los túneles solicitados. Una consulta fallida nunca cuenta como éxito.
    static func confirmaDesconexion(_ ids: Set<String>, codigo: Int32, salida: String) -> Bool {
        guard !ids.isEmpty, codigo == 0, let datos = salida.data(using: .utf8),
              let lista = try? JSONDecoder().decode([VPNStatus].self, from: datos) else { return false }
        return ids.allSatisfy { id in lista.first(where: { $0.id == id })?.connected == false }
    }
}

/// Interpreta la respuesta de `nuvexctl list`. Distingue una lista válida
/// (con o sin túneles, incluido el primer uso sin ayudante) de una consulta
/// fallida. Una consulta fallida nunca se convierte en «todo desconectado».
enum ConsultaEstadoMotor {
    /// Marcador de `nuvexctl.sh` cuando el ayudante existe pero no respondió.
    static let marcadorNoDisponible = "NUVEX_STATUS_UNAVAILABLE"

    enum Fallo: Error, Equatable {
        /// El ayudante está instalado, pero sudo o el propio ayudante rechazaron
        /// la consulta: hay que prepararlo de nuevo, no basta con reintentar.
        case ayudanteNoResponde
        /// El motor no respondió o devolvió algo que no se puede interpretar.
        case respuestaNoValida(String)

        var mensaje: String {
            switch self {
            case .ayudanteNoResponde:
                return "El ayudante de red no respondió. El estado de las VPN no está confirmado."
            case .respuestaNoValida(let detalle):
                return detalle.isEmpty ? "No se pudo consultar el estado de las conexiones." : detalle
            }
        }
    }

    static func interpretar(codigo: Int32, salida: String, error: String) -> Result<[VPNStatus], Fallo> {
        if error.contains(marcadorNoDisponible) { return .failure(.ayudanteNoResponde) }
        guard codigo == 0, let datos = salida.data(using: .utf8),
              let lista = try? JSONDecoder().decode([VPNStatus].self, from: datos) else {
            let detalle = error.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
                .replacingOccurrences(of: "nuvex: ", with: "")
            return .failure(.respuestaNoValida(detalle.isEmpty
                ? "El servicio de conexión no respondió. Vuelve a intentarlo." : detalle))
        }
        return .success(lista)
    }
}

/// Interpretación única del estado de una conexión. La usan el panel, Ajustes,
/// el alta, el icono, los avisos y el control remoto para no divergir.
///
/// Prioridad: las operaciones que Nuvex conoce localmente (desconectar, el
/// código pendiente, conectar o la espera de recuperación) siguen siendo
/// cancelables aunque falle la consulta. Todo lo que depende del motor
/// (conectada, caída o desconectada) queda «sin comprobar» si la última
/// consulta falló.
enum EstadoEfectivo: Equatable {
    case desconectando
    /// La desconexión no terminó en su plazo o no se pudo confirmar.
    case desconexionSinConfirmar
    case esperandoCodigo(desde: Date?)
    case conectando(desde: Date?)
    case recuperando
    case sinComprobar(Motivo)
    case conectada(desde: Date?)
    case caida(Date, alSuspender: Bool = false)
    case error(Fallo)
    case faltaConfigurar
    case faltaContrasena
    /// La contraseña guardada corresponde a otro servidor o usuario.
    case credencialDeOtroDestino
    case desconectada(requiereAyudante: Bool)

    enum Motivo: Equatable {
        case ayudanteNoResponde
        case consultaFallida
        /// Cambió la red o la Mac despertó: se está consultando de nuevo.
        case comprobando
    }

    /// Una sola acción útil por fila, con un destino preciso.
    enum Accion: Equatable {
        case conectar
        case desconectar
        case cancelar
        case introducirCodigo
        case reconectar
        /// Vuelve a pedir una desconexión que no se confirmó.
        case reintentarDesconexion
        case comprobar
        case prepararAyudante
        case reintentar(String)
        case ajustes(String)
        case ninguna

        var titulo: String {
            switch self {
            case .conectar: return "Conectar"
            case .desconectar: return "Desconectar"
            case .cancelar: return "Cancelar"
            case .introducirCodigo: return "Código…"
            case .reconectar: return "Reconectar"
            case .reintentarDesconexion: return "Reintentar"
            case .comprobar: return "Comprobar"
            case .prepararAyudante: return "Preparar…"
            case .reintentar(let titulo), .ajustes(let titulo): return titulo
            case .ninguna: return ""
            }
        }
    }

    struct Entrada {
        var estado: EstadoUI
        var configurada: Bool
        var ayudanteListo: Bool
        var contrasena: PasswordStatus?
        var credencialVigente = true
        var consulta: Motivo?
        var desconectando = false
        var desconexionAtascada = false
        var esperandoCodigo = false
        var recuperando = false
        var conectandoDesde: Date?
        var caida: Date?
        var caidaAlSuspender = false
        var inicioTunel: Date?
    }

    static func calcular(_ e: Entrada) -> EstadoEfectivo {
        if e.desconexionAtascada { return .desconexionSinConfirmar }
        if e.desconectando { return .desconectando }
        if e.esperandoCodigo { return .esperandoCodigo(desde: e.conectandoDesde) }
        if e.recuperando { return .recuperando }
        if e.estado == .conectando { return .conectando(desde: e.conectandoDesde) }
        if let motivo = e.consulta { return .sinComprobar(motivo) }
        switch e.estado {
        case .conectada: return .conectada(desde: e.inicioTunel)
        case .error(let fallo): return .error(fallo)
        case .conectando, .desconectada: break
        }
        if let caida = e.caida { return .caida(caida, alSuspender: e.caidaAlSuspender) }
        if !e.configurada { return .faltaConfigurar }
        if e.contrasena == .missing { return .faltaContrasena }
        if !e.credencialVigente { return .credencialDeOtroDestino }
        return .desconectada(requiereAyudante: !e.ayudanteListo)
    }

    var accion: Accion {
        switch self {
        case .desconectando: return .ninguna
        case .desconexionSinConfirmar: return .reintentarDesconexion
        case .esperandoCodigo: return .introducirCodigo
        case .conectando, .recuperando: return .cancelar
        case .sinComprobar(.ayudanteNoResponde): return .prepararAyudante
        case .sinComprobar(.consultaFallida): return .comprobar
        case .sinComprobar(.comprobando): return .ninguna
        case .conectada: return .desconectar
        case .caida: return .reconectar
        case .error(let fallo):
            switch fallo.accion {
            case .reintentar(let titulo): return .reintentar(titulo)
            case .ajustes(let titulo): return .ajustes(titulo)
            // Un estado en duda se resuelve consultando el túnel, no ocultándolo.
            case .ninguna: return .comprobar
            }
        case .faltaConfigurar: return .ajustes("Completar…")
        case .faltaContrasena: return .ajustes("Añadir…")
        case .credencialDeOtroDestino: return .ajustes("Contraseña…")
        case .desconectada: return .conectar
        }
    }

    /// Hay una operación local que la persona puede cancelar.
    var enCurso: Bool {
        switch self {
        case .esperandoCodigo, .conectando, .recuperando: return true
        default: return false
        }
    }

    var sinComprobar: Bool { if case .sinComprobar = self { return true } else { return false } }

    /// La persona tiene algo que resolver en esta conexión.
    var requiereAtencion: Bool {
        switch self {
        case .error, .caida, .credencialDeOtroDestino, .faltaContrasena, .faltaConfigurar,
             .desconexionSinConfirmar: return true
        default: return false
        }
    }

    /// Texto de estado compartido por la fila, Ajustes y VoiceOver.
    /// `autoria`: el asistente que conectó o desconectó por última vez.
    func descripcion(ahora: Date = Date(), autoria: Autoria? = nil) -> String {
        func cronometro(_ base: String, _ desde: Date?) -> String {
            guard let desde else { return base + "…" }
            let segundos = max(0, Int(ahora.timeIntervalSince(desde)))
            return "\(base)… \(segundos / 60):\(String(format: "%02d", segundos % 60))"
        }
        switch self {
        case .desconectando: return "Desconectando…"
        case .desconexionSinConfirmar: return "No se pudo confirmar la desconexión"
        case .esperandoCodigo(let desde): return cronometro("Esperando el código", desde)
        case .conectando(let desde): return cronometro("Conectando", desde)
        case .recuperando: return "Reconectando en unos segundos…"
        case .sinComprobar(.ayudanteNoResponde): return "Estado sin comprobar: el ayudante no responde"
        case .sinComprobar(.consultaFallida): return "Estado sin comprobar"
        case .sinComprobar(.comprobando): return "Comprobando el estado…"
        case .conectada(let desde):
            let base = autoria?.accion == .conecto ? "Conectada por \(autoria!.origen)" : "Conectada"
            guard let desde else { return base }
            return "\(base) · \(Formato.duracion(desde: desde, hasta: ahora))"
        case .caida(let fecha, let alSuspender):
            let ayer = Calendar.current.isDate(fecha, inSameDayAs: ahora.addingTimeInterval(-86_400))
            return "Se desconectó \(ayer ? "ayer " : "")a las \(fecha.formatted(date: .omitted, time: .shortened))"
                + (alSuspender ? " al suspender la Mac" : "")
        case .error(let fallo): return fallo.titulo
        case .faltaConfigurar: return "Falta el servidor o el usuario"
        case .faltaContrasena: return "Falta la contraseña"
        case .credencialDeOtroDestino: return "La contraseña guardada es de otro servidor"
        case .desconectada(let requiereAyudante):
            if requiereAyudante { return "Se pedirá autorización de macOS al conectar" }
            if let autoria, autoria.accion == .desconecto, let hace = autoria.vigente(ahora: ahora) {
                return "Desconectada por \(autoria.origen) · \(hace)"
            }
            return "Desconectada"
        }
    }

    /// Anuncio para VoiceOver solo en cambios importantes del intento, no en
    /// cada sondeo ni en cada segundo del cronómetro.
    static func anuncio(de anterior: EstadoEfectivo?, a nuevo: EstadoEfectivo, nombre: String) -> String? {
        func categoria(_ e: EstadoEfectivo?) -> Int {
            switch e {
            case .esperandoCodigo: return 1
            case .conectada: return 2
            case .error, .caida: return 3
            case .sinComprobar: return 4
            case .conectando, .recuperando: return 5
            default: return 0
            }
        }
        guard categoria(anterior) != categoria(nuevo) else { return nil }
        switch nuevo {
        case .esperandoCodigo: return "\(nombre): el servidor pidió un código de verificación"
        case .conectada: return anterior?.enCurso == true ? "\(nombre) conectada" : nil
        case .error(let fallo): return "\(nombre): \(fallo.titulo)"
        case .caida: return "\(nombre) se desconectó"
        case .sinComprobar(.comprobando): return nil
        case .sinComprobar: return "No se pudo comprobar el estado de \(nombre)"
        default: return nil
        }
    }
}

extension EstadoEfectivo {
    /// Valor del protocolo 2 (`EstadoConexionRemota.rawValue`) y texto de error.
    /// «Sin comprobar» viaja como `error` para que los clientes anteriores lo
    /// interpreten sin conocer un estado nuevo.
    var estadoRemoto: (estado: String, error: String?) {
        switch self {
        case .esperandoCodigo: return ("esperando_codigo", nil)
        case .conectando, .recuperando: return ("conectando", nil)
        case .conectada, .desconectando: return ("conectada", nil)
        case .caida: return ("caida", nil)
        case .error(let fallo): return ("error", fallo.titulo)
        case .sinComprobar, .credencialDeOtroDestino, .desconexionSinConfirmar: return ("error", descripcion())
        case .faltaConfigurar, .faltaContrasena, .desconectada: return ("desconectada", nil)
        }
    }
}

/// Decisiones del control remoto, separadas de la E/S del socket para
/// probarlas. Un estado sin confirmar nunca produce «ya estaba…».
enum DecisionRemota {
    enum Conectar: Equatable { case estadoNoConfirmado, yaConectada, iniciar }
    enum Desconectar: Equatable { case estadoNoConfirmado, yaDesconectada, detener }

    static func conectar(confirmado: Bool, conectada: Bool) -> Conectar {
        guard confirmado else { return .estadoNoConfirmado }
        return conectada ? .yaConectada : .iniciar
    }

    /// Sin confirmar, detener es seguro e idempotente; el resultado exige
    /// después una consulta válida.
    static func desconectar(confirmado: Bool, conectada: Bool, enCurso: Bool) -> Desconectar {
        if conectada || enCurso || !confirmado { return .detener }
        return .yaDesconectada
    }
}

// MARK: - Identidad de la credencial

/// Destino efectivo al que se envía la contraseña: servidor canónico y usuario.
/// Representaciones equivalentes de un servidor (esquema, mayúsculas del host,
/// puerto 443 implícito y barra final) comparten identidad; cambiar de host,
/// de puerto real o de usuario no.
struct IdentidadCredencial: Equatable, Hashable, Codable, Sendable {
    let servidor: String
    let usuario: String

    init(servidor: String, usuario: String) {
        self.servidor = Self.servidorCanonico(servidor)
        self.usuario = usuario.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(_ perfil: VPNProfile) {
        self.init(servidor: perfil.server, usuario: perfil.username)
    }

    /// Destino sin confirmar (registro dañado, escritura interrumpida o
    /// contraseña huérfana). No coincide con ningún perfil: la contraseña
    /// guardada no se usa hasta que la persona la vuelva a escribir.
    static let desconocida = IdentidadCredencial(crudo: "", usuario: "\u{0}")

    private init(crudo servidor: String, usuario: String) {
        self.servidor = servidor
        self.usuario = usuario
    }

    /// `vpn.Ejemplo.com`, `https://vpn.ejemplo.com/` y `vpn.ejemplo.com:443`
    /// se escriben igual: `vpn.ejemplo.com:443`.
    static func servidorCanonico(_ servidor: String) -> String {
        var texto = servidor.trimmingCharacters(in: .whitespacesAndNewlines)
        if texto.lowercased().hasPrefix("https://") { texto.removeFirst(8) }
        while texto.hasSuffix("/") { texto.removeLast() }
        var host = texto
        var puerto = "443"
        if texto.hasPrefix("["), let cierre = texto.firstIndex(of: "]") {
            host = String(texto[...cierre])
            let resto = texto[texto.index(after: cierre)...]
            if resto.hasPrefix(":") { puerto = String(resto.dropFirst()) }
        } else if let dosPuntos = texto.lastIndex(of: ":") {
            host = String(texto[..<dosPuntos])
            puerto = String(texto[texto.index(after: dosPuntos)...])
        }
        if let numero = Int(puerto) { puerto = String(numero) }
        while host.hasSuffix(".") && host.count > 1 { host.removeLast() }
        return host.lowercased() + ":" + puerto
    }
}

/// Vínculo entre la contraseña del Llavero y el destino para el que se escribió.
/// Vive fuera del Llavero (sin secretos) y protege contra enviar una contraseña
/// a un servidor distinto tras editar, importar o restaurar un perfil.
enum VinculoCredencial {
    enum Decision: Equatable {
        /// Mismo destino efectivo: se conserva la contraseña.
        case conservar
        /// Cambió el servidor o el usuario: hace falta una contraseña nueva.
        case requiereContrasenaNueva
        /// Perfil nuevo o sin contraseña previa.
        case sinContrasenaPrevia
    }

    /// Qué ocurre con la contraseña guardada al pasar de `anterior` a `nuevo`.
    static func decidir(anterior: VPNProfile?, nuevo: VPNProfile, vinculo: IdentidadCredencial?,
                        contrasenaGuardada: Bool) -> Decision {
        guard contrasenaGuardada else { return .sinContrasenaPrevia }
        // El vínculo guardado es la referencia. Si no existe (perfiles de
        // versiones anteriores), se usa el perfil vigente que la persona venía
        // usando con esa contraseña.
        guard let referencia = vinculo ?? anterior.map(IdentidadCredencial.init) else { return .sinContrasenaPrevia }
        return referencia == IdentidadCredencial(nuevo) ? .conservar : .requiereContrasenaNueva
    }

    /// La contraseña guardada puede usarse con el perfil actual.
    static func vigente(perfil: VPNProfile, vinculo: IdentidadCredencial?) -> Bool {
        guard let vinculo else { return true }
        return vinculo == IdentidadCredencial(perfil)
    }

    /// Texto junto al campo Contraseña cuando la guardada no sirve para el
    /// destino del formulario, o nil si se puede conservar.
    static func motivoContrasenaNueva(anterior: VPNProfile?, nuevo: VPNProfile, vinculo: IdentidadCredencial?,
                                      contrasenaGuardada: Bool) -> String? {
        guard decidir(anterior: anterior, nuevo: nuevo, vinculo: vinculo,
                      contrasenaGuardada: contrasenaGuardada) == .requiereContrasenaNueva else { return nil }
        let referencia = vinculo ?? anterior.map(IdentidadCredencial.init)
        let destino = IdentidadCredencial(nuevo)
        if let referencia, referencia.servidor != destino.servidor {
            return "Escribe la contraseña para este servidor. Nuvex no envía la contraseña guardada a otro servidor."
        }
        return "Escribe la contraseña del nuevo usuario."
    }
}

struct VPNProfile: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var server: String
    var username: String
    var trust: String
    var realm: String
    var manageRoutes: Bool
    var manageDNS: Bool
    var enabled: Bool

    /// «intermediate:<certificado>»: autoridades del sistema más el intermedio
    /// que el servidor no envía, que Nuvex obtuvo y verificó.
    static let prefijoIntermedio = "intermediate:"

    /// Nuvex decide la confianza: las autoridades del sistema, completadas si
    /// hizo falta. Para la persona es la misma opción.
    var confianzaAutomatica: Bool { trust == "system" || trust.hasPrefix(Self.prefijoIntermedio) }

    static func nuevo() -> VPNProfile {
        VPNProfile(id: "vpn-" + UUID().uuidString.lowercased(), name: "", server: "", username: "",
                   trust: "system", realm: "", manageRoutes: true, manageDNS: true, enabled: true)
    }

    var normalizado: VPNProfile {
        var copia = self
        copia.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        copia.server = server.trimmingCharacters(in: .whitespacesAndNewlines)
        return copia
    }

    var etiquetaLlavero: String { "Nuvex: \(name)" }

    /// Solo para altas desde la interfaz. Los perfiles importados conservan su
    /// validación estricta y un nombre escrito nunca se reemplaza.
    var conNombreSugerido: VPNProfile {
        var copia = normalizado
        guard Validacion.vacio(name), Validacion.servidorValido(copia.server) else { return copia }
        let direccion = copia.server.hasPrefix("https://") ? copia.server : "https://" + copia.server
        if let host = URLComponents(string: direccion)?.host {
            copia.name = String(host.unicodeScalars.prefix(60))
        }
        return copia
    }
}

/// Un intento automático por conexión iniciada por la persona. Una reconexión
/// exitosa no repone el presupuesto: evita bucles y bloqueos de la cuenta.
struct RecuperacionConexion {
    private var intentadas: Set<String> = []

    mutating func permitirNuevoIntento(_ id: String) { intentadas.remove(id) }

    func puedeIntentar(_ id: String) -> Bool { !intentadas.contains(id) }

    mutating func reservar(_ id: String, activada: Bool, disponible: Bool) -> Bool {
        guard activada, disponible else { return false }
        return intentadas.insert(id).inserted
    }
}

/// Seleccionar una tarea al reabrir nunca inicia ni cambia una VPN.
///
/// Criterio al pulsar el icono de Nuvex en el Dock o Finder sin ventanas:
/// 1. un código pendiente; 2. el borrador del alta sin terminar; 3. sin
/// conexiones, el alta; 4. la conexión que requiere atención (fallo, caída,
/// contraseña pendiente o de otro servidor); 5. la que está en curso; 6. la
/// conectada; 7. la primera visible; 8. si no hay ninguna visible, General.
/// Los pasos 1–3 los resuelve `DelegadoApp`; aquí, del 4 al 7.
enum ReaperturaNuvex {
    static func conexion(perfiles: [VPNProfile], efectivos: [String: EstadoEfectivo]) -> String? {
        let visibles = perfiles.filter(\.enabled)
        func primera(_ cumple: (EstadoEfectivo) -> Bool) -> String? {
            visibles.first { efectivos[$0.id].map(cumple) ?? false }?.id
        }
        return primera(\.requiereAtencion)
            ?? primera { $0.enCurso || $0 == .desconectando }
            ?? primera { if case .conectada = $0 { return true } else { return false } }
            ?? visibles.first?.id
    }


    static func conexion(perfiles: [VPNProfile], estados: [String: EstadoUI], enCurso: Set<String>) -> String? {
        let visibles = perfiles.filter(\.enabled)
        return visibles.first(where: { if case .error = estados[$0.id] { return true }; return false })?.id
            ?? visibles.first(where: { enCurso.contains($0.id) })?.id
            ?? visibles.first(where: { estados[$0.id] == .conectada })?.id
            ?? visibles.first?.id
    }
}

enum PasswordStatus: Equatable {
    case saved
    case missing
    case error(Int32)
}

/// Fallo de conexión explicado para personas: un título corto para la fila
/// del panel, un detalle completo y la acción que lo resuelve.
/// Campo de la página de una conexión que resuelve un problema: Ajustes la
/// abre con ese campo visible, desplegado y con el foco.
enum CampoConexion: Hashable { case nombre, servidor, usuario, contrasena, remitente, opciones }

struct DestinoCampo: Equatable {
    let id: String
    let campo: CampoConexion
}

extension EstadoEfectivo {
    /// El dato que hay que corregir para resolver este estado, si es uno.
    func campo(perfil: VPNProfile?) -> CampoConexion? {
        switch self {
        case .faltaConfigurar: return perfil.map(Validacion.primerCampo) ?? .servidor
        case .faltaContrasena, .credencialDeOtroDestino: return .contrasena
        case .error(let fallo):
            switch fallo.codigo {
            case .autenticacion, .credencial: return .contrasena
            case .servidorNoEncontrado: return .servidor
            case .certificado, .tunelRechazado: return .opciones
            case .incompleta: return perfil.map(Validacion.primerCampo) ?? .servidor
            default: return nil
            }
        default: return nil
        }
    }
}

/// Lo que resuelve un error general del panel. Cada caso es una acción
/// concreta; nunca «Revisa los permisos» sin decir cuáles.
enum AccionAviso: Equatable {
    case prepararAyudante
    case comprobarEstado
    case buscarActualizacion
    case desconectar(String)
    case abrirAjustes(String?)

    var titulo: String {
        switch self {
        case .prepararAyudante: return "Preparar ayudante…"
        case .comprobarEstado: return "Comprobar"
        case .buscarActualizacion: return "Buscar actualización…"
        case .desconectar: return "Desconectar"
        case .abrirAjustes: return "Abrir Ajustes…"
        }
    }
}

struct Fallo: Equatable {
    enum Codigo: String, Equatable {
        case cancelada
        case certificado
        case tunelRechazado
        case autenticacion
        case verificacionIncompleta
        case servidorNoEncontrado
        case servidorNoResponde
        case ayudante
        case tunelActivo
        case agotado
        case credencial
        case almacen
        /// Falta el servidor o el usuario.
        case incompleta
        case desconocido
    }

    enum Accion: Equatable {
        case reintentar(String)
        case ajustes(String)
        case ninguna
    }
    let titulo: String
    let detalle: String
    let accion: Accion
    let codigo: Codigo

    init(titulo: String, detalle: String, accion: Accion, codigo: Codigo = .desconocido) {
        self.titulo = titulo
        self.detalle = detalle
        self.accion = accion
        self.codigo = codigo
    }

    /// Rechazos del servidor que suelen deberse a un dato, pero que también
    /// pueden ser pasajeros. La acción principal sigue llevando a Ajustes, y
    /// reintentar sin cambios queda como acción secundaria.
    var permiteReintentar: Bool {
        guard case .ajustes = accion else { return false }
        switch codigo {
        case .autenticacion, .tunelRechazado, .servidorNoEncontrado: return true
        default: return false
        }
    }

    /// El perfil apunta a otro servidor o usuario que la contraseña guardada.
    static let credencialDeOtroDestino = Fallo(
        titulo: "Vuelve a escribir la contraseña",
        detalle: "Nuvex no puede confirmar que la contraseña guardada sea de este servidor y usuario. Escríbela en Ajustes; Nuvex no envía una contraseña a un destino distinto.",
        accion: .ajustes("Contraseña…"), codigo: .credencial)

    /// La persona canceló el intento; no es un error que mostrar.
    static let canceladaPorPersona = Fallo(titulo: "Conexión cancelada", detalle: "Cancelaste el intento de conexión.",
                                           accion: .reintentar("Conectar"), codigo: .cancelada)

    /// Precisa una verificación incompleta cuando el código llegó tarde. El
    /// servidor Fortinet acepta el código del correo durante 60 s por defecto
    /// (`two-factor-email-expiry`), aunque cada servidor puede cambiarlo; por
    /// eso el retraso se presenta como causa probable, no segura. La hora del
    /// correo viene del reloj de Gmail: si no es coherente con los relojes de
    /// esta Mac (llegó antes de pedirse o después de usarse), se descarta.
    /// Sin tiempos fiables se conserva el fallo genérico.
    static func conCodigoTardio(_ fallo: Fallo, solicitado: Date?, entregado: Date?, llegadaCorreo: Date?) -> Fallo {
        guard fallo.codigo == .verificacionIncompleta, let solicitado else { return fallo }
        if let llegada = llegadaCorreo,
           llegada >= solicitado.addingTimeInterval(-toleranciaReloj),
           entregado.map({ llegada <= $0.addingTimeInterval(toleranciaReloj) }) ?? true {
            let retraso = llegada.timeIntervalSince(solicitado)
            guard retraso > plazoCodigoCorreo else { return fallo }
            return Fallo(titulo: "El correo con el código llegó tarde",
                         detalle: "El correo tardó \(duracion(retraso)) en llegar desde que el servidor pidió el código. Los servidores suelen aceptarlo durante 1 minuto, así que probablemente ya había caducado. Reintenta para recibir un código nuevo; no hace falta cambiar nada.",
                         accion: .reintentar("Reintentar"), codigo: .verificacionIncompleta)
        }
        guard let entregado else { return fallo }
        let retraso = entregado.timeIntervalSince(solicitado)
        guard retraso > plazoCodigoCorreo else { return fallo }
        // Escrito a mano: no se sabe cuándo llegó el correo, solo cuánto
        // tardó en enviarse. Se conserva el título genérico.
        return Fallo(titulo: fallo.titulo,
                     detalle: "Pasaron \(duracion(retraso)) desde que el servidor pidió el código hasta que se envió. Los servidores suelen aceptarlo durante 1 minuto, así que probablemente ya había caducado. Reintenta para recibir un código nuevo.",
                     accion: .reintentar("Reintentar"), codigo: .verificacionIncompleta)
    }

    /// Desfase admitido entre el reloj de Gmail y el de esta Mac.
    static let toleranciaReloj: TimeInterval = 30

    /// Plazo por defecto del servidor para aceptar el código del correo.
    static let plazoCodigoCorreo: TimeInterval = 60

    /// «45 s», «3 min 47 s» o «4 min».
    static func duracion(_ segundos: TimeInterval) -> String {
        let total = max(0, Int(segundos.rounded()))
        let minutos = total / 60, resto = total % 60
        if minutos == 0 { return "\(resto) s" }
        return resto == 0 ? "\(minutos) min" : "\(minutos) min \(resto) s"
    }

    /// El almacén cifrado existe pero no se puede abrir con la clave del
    /// Llavero. Nuvex no lo sobrescribe; la persona decide qué hacer.
    static let almacenIlegible = Fallo(
        titulo: "No se pudieron abrir tus contraseñas",
        detalle: "El archivo cifrado con tus contraseñas no se puede abrir con la clave guardada en el Llavero. Nuvex no lo modifica para no perder nada; en General puedes empezar de nuevo.",
        accion: .ajustes("Abrir General…"), codigo: .almacen)

    static let cancelacionSinConfirmar = Fallo(
        titulo: "No se pudo confirmar la cancelación",
        detalle: "Nuvex pidió detener el intento, pero el túnel no confirmó que se detuviera. Nuvex vuelve a comprobarlo.",
        accion: .ninguna)

    /// Con una huella fijada, el único certificado que la VPN rechaza es otro
    /// distinto del aceptado: se dice así y se lleva a revisarlo.
    static func conHuellaFijada(_ fallo: Fallo, trust: String?) -> Fallo {
        guard fallo.codigo == .certificado, let trust, trust.hasPrefix("sha256:") else { return fallo }
        return Fallo(titulo: "El certificado del servidor cambió",
                     detalle: "Revísalo antes de aceptarlo.",
                     accion: .ajustes("Revisar…"), codigo: .certificado)
    }

    /// Clasifica la salida del motor (openfortivpn y nuvexctl). La salida
    /// original queda en el registro para diagnóstico.
    static func interpretar(_ salida: String, codigoCancelado: Bool = false) -> Fallo {
        if codigoCancelado {
            return Fallo(titulo: "Conexión cancelada",
                         detalle: "No se introdujo el código de verificación.",
                         accion: .reintentar("Conectar"), codigo: .cancelada)
        }
        func tiene(_ texto: String) -> Bool { salida.localizedCaseInsensitiveContains(texto) }
        if tiene("NUVEX_TLS_VERIFY_FAILED") || tiene("Gateway certificate validation failed") {
            return Fallo(titulo: "Certificado no verificado",
                         detalle: "El certificado del servidor no coincide con la confianza TLS de esta conexión. Revísala o actualiza el ayudante.",
                         accion: .ajustes("Opciones…"), codigo: .certificado)
        }
        if tiene("tunnel mode is allowed") {
            return Fallo(titulo: "El servidor rechazó el túnel",
                         detalle: "El servidor no abrió la VPN para tu usuario. Comprueba el grupo de acceso en Opciones del servidor o pregunta a tu organización si tu usuario puede usar la VPN.",
                         accion: .ajustes("Opciones…"), codigo: .tunelRechazado)
        }
        let rechazada = tiene("Could not authenticate to gateway") || tiene("Authentication failed")
        // El servidor solo pide el código después de aceptar usuario y
        // contraseña. openfortivpn da el mismo error si después rechaza el
        // código, falla la petición o falla el hostcheck, así que no se afirma
        // cuál fue: reintentar pide un código nuevo sin cambiar datos.
        if rechazada && tiene("NUVEX_OTP_REQUIRED") {
            return Fallo(titulo: "Verificación no completada",
                         detalle: "El servidor aceptó el usuario y la contraseña y pidió el código, pero no completó el acceso. El código pudo caducar o llegar tarde, o la conexión se interrumpió. Reintenta para recibir un código nuevo.",
                         accion: .reintentar("Reintentar"), codigo: .verificacionIncompleta)
        }
        if rechazada {
            return Fallo(titulo: "Autenticación rechazada",
                         detalle: "Revisa el usuario, la contraseña y el código si se solicitó. Si son correctos, consulta si el servidor exige un certificado de cliente u otro método de acceso.",
                         accion: .ajustes("Contraseña…"), codigo: .autenticacion)
        }
        if tiene("getaddrinfo") {
            return Fallo(titulo: "No se encuentra el servidor",
                         detalle: "No se pudo resolver la dirección del servidor. Revisa cómo está escrita o tu conexión a Internet.",
                         accion: .ajustes("Servidor…"), codigo: .servidorNoEncontrado)
        }
        if tiene("timed out") || tiene("Connection refused") || tiene("Network is unreachable")
            || tiene("no establecio el tunel") {
            return Fallo(titulo: "El servidor no responde",
                         detalle: "No hubo respuesta del servidor. Puede estar caído o bloqueado por la red actual.",
                         accion: .reintentar("Reintentar"), codigo: .servidorNoResponde)
        }
        if tiene("instala o actualiza el ayudante") {
            return Fallo(titulo: "El ayudante necesita actualizarse",
                         detalle: "Nuvex o la configuración cambiaron desde que se instaló el ayudante de red. Nuvex pedirá autorización a macOS para actualizarlo.",
                         accion: .reintentar("Preparar"), codigo: .ayudante)
        }
        if tiene("otra operación sobre esta VPN sigue en curso") {
            return Fallo(titulo: "Otra operación sigue en curso",
                         detalle: "Esta VPN se está conectando o desconectando desde otro lugar, como la Terminal. Espera a que termine y vuelve a intentarlo.",
                         accion: .reintentar("Reintentar"), codigo: .desconocido)
        }
        if tiene("la VPN ya esta activa") {
            return Fallo(titulo: "Ya hay un túnel activo",
                         detalle: "Esta VPN ya tiene un túnel en marcha. Nuvex comprueba su estado para que puedas desconectarla.",
                         accion: .ninguna, codigo: .tunelActivo)
        }
        return Fallo(titulo: "No se pudo conectar",
                     detalle: "Comprueba tu conexión a Internet y vuelve a intentarlo. Si el problema continúa, abre el registro para consultar el diagnóstico.",
                     accion: .reintentar("Reintentar"), codigo: .desconocido)
    }
}

/// Result exige que el tipo de fallo conforme a Error, y String no lo hace.
struct ErrorVPN: LocalizedError {
    let mensaje: String
    var fallo: Fallo? = nil
    /// Salida y código de la consulta `list` que confirmó que el túnel quedó detenido.
    var detencionConfirmada: (salida: String, codigo: Int32)? = nil
    var errorDescription: String? { mensaje }

    var falloParaFila: Fallo {
        fallo ?? Fallo(titulo: "No se pudo conectar", detalle: mensaje, accion: .reintentar("Reintentar"))
    }
}

/// Estado en el que puede encontrarse una VPN desde el punto de vista de la
/// interfaz. `conectando` no viene del motor: lo mantiene la app mientras el
/// proceso de conexion esta en marcha, porque puede tardar (sobre todo cuando
/// hay que esperar al codigo del correo).
enum EstadoUI: Equatable {
    case desconectada
    case conectando
    case conectada
    case error(Fallo)

    /// Conexiones cuyo error de configuración queda sin efecto con un guardado
    /// que cambió el dato del que depende. Sin borrarlo, Ajustes no ofrecería
    /// Conectar después de la corrección; Conectar vuelve a comprobarlo todo.
    static func erroresResueltos(_ estados: [String: EstadoUI], antes: [VPNProfile],
                                 despues: [VPNProfile]) -> Set<String> {
        let anteriores = Dictionary(antes.map { ($0.id, $0) }, uniquingKeysWith: { primero, _ in primero })
        var resueltos = Set<String>()
        for perfil in despues {
            guard case .error(let fallo)? = estados[perfil.id], let previo = anteriores[perfil.id],
                  fallo.seCorrige(de: previo, a: perfil) else { continue }
            resueltos.insert(perfil.id)
        }
        return resueltos
    }
}

extension Fallo {
    /// El cambio de `antes` a `despues` afecta al dato que provocó este fallo
    /// de configuración. Los fallos de contraseña o del Llavero no se corrigen
    /// así y se conservan hasta repararlos.
    func seCorrige(de antes: VPNProfile, a despues: VPNProfile) -> Bool {
        guard case .ajustes = accion else { return false }
        let servidor = antes.server != despues.server
        switch codigo {
        case .certificado: return servidor || antes.trust != despues.trust
        case .servidorNoEncontrado: return servidor
        case .tunelRechazado: return servidor || antes.realm != despues.realm || antes.username != despues.username
        default: return false
        }
    }
}

/// Qué se guardó y qué quedó pendiente al guardar conexiones. Guardar tiene
/// pasos independientes que pueden fallar por separado.
struct ResumenGuardado: Equatable, Sendable {
    enum Paso: Equatable, Sendable {
        case hecho
        case enCurso
        /// Se hará más adelante; el texto dice cuándo.
        case pendiente(String)
        case fallo(String)
        case noAplica
    }

    var conexiones: Paso
    var contrasenas: Paso = .noAplica
    var ayudante: Paso = .noAplica
    var ajustes: Paso = .noAplica

    var pasos: [(titulo: String, paso: Paso)] {
        [("Conexiones", conexiones), ("Lectura de códigos", ajustes), ("Contraseñas en el Llavero", contrasenas), ("Ayudante de red", ayudante)]
            .filter { $0.paso != .noAplica }
    }

    var hayProblemas: Bool {
        pasos.contains { if case .fallo = $0.paso { return true }; if case .pendiente = $0.paso { return true }; return false }
    }

    var enCurso: Bool { pasos.contains { $0.paso == .enCurso } }

    /// Una línea para la barra de guardado.
    var resumen: String {
        if case .fallo = conexiones { return "No se guardaron los cambios" }
        if case .pendiente = conexiones { return "Revisa el estado de las conexiones antes de continuar" }
        if case .fallo = ajustes { return "Conexiones guardadas; falta guardar la lectura de códigos" }
        if case .fallo = contrasenas { return "Conexión guardada, pero falta una contraseña en el Llavero" }
        if case .fallo = ayudante { return "Conexión guardada; falta preparar el ayudante de red" }
        if case .pendiente = ayudante { return "Conexión guardada; el ayudante se preparará al volver a conectar" }
        if enCurso { return "Cambios guardados. Aplicando…" }
        return ayudante == .hecho ? "Cambios guardados y aplicados." : "Cambios guardados."
    }
}

// MARK: - Validación compartida por Ajustes y la bienvenida

enum Validacion {
    static func validarColeccion(_ perfiles: [VPNProfile]) throws {
        guard perfiles.count <= 64, Set(perfiles.map(\.id)).count == perfiles.count else {
            throw ErrorVPN(mensaje: "La configuración debe tener hasta 64 conexiones con identificadores únicos.")
        }
        for perfil in perfiles {
            guard perfil.id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil else {
                throw ErrorVPN(mensaje: "La configuración contiene un identificador de conexión inválido.")
            }
            // La sesión de Google se guarda como «nuvex.google» / «cuenta»: una
            // conexión con ese mismo destino compartiría su secreto.
            guard !(perfil.id == "google" && perfil.username == "cuenta") else {
                throw ErrorVPN(mensaje: "La conexión «\(perfil.name)» usa un identificador reservado por Nuvex. Impórtala con otro identificador.")
            }
            if let motivo = motivo(perfil) { throw ErrorVPN(mensaje: motivo) }
        }
    }
    // Misma regla que nuvexconfig.py para que el aviso aparezca antes de guardar.
    static func servidorValido(_ servidor: String) -> Bool {
        let patron = #"^(?:https://)?(?:[A-Za-z0-9][A-Za-z0-9.-]*|\[[0-9a-fA-F:]+\])(?::([0-9]{1,5}))?/?$"#
        guard let regex = try? NSRegularExpression(pattern: patron),
              let match = regex.firstMatch(in: servidor, range: NSRange(servidor.startIndex..., in: servidor))
        else { return false }
        if let rango = Range(match.range(at: 1), in: servidor), let puerto = Int(servidor[rango]) {
            return (1...65535).contains(puerto)
        }
        return true
    }

    /// El motor solo conecta por IPv4. El formulario no acepta direcciones
    /// IPv6; la configuración guardada no se bloquea por ellas, para no
    /// impedir cambios en las demás conexiones.
    static let avisoIPv6 = "Nuvex conecta por IPv4. Escribe el nombre del servidor o su dirección IPv4."

    static func esIPv6(_ servidor: String) -> Bool {
        servidor.trimmingCharacters(in: .whitespaces).contains("[")
    }

    static func huellaValida(_ trust: String) -> Bool {
        // «bundle» llega de exportaciones anteriores; nuvexconfig.py lo convierte al guardar.
        if trust == "system" || trust == "bundle" { return true }
        if trust.hasPrefix(VPNProfile.prefijoIntermedio) { return intermedioValido(trust) }
        guard trust.hasPrefix("sha256:") else { return false }
        let huella = trust.dropFirst(7)
        return huella.count == 64 && huella.allSatisfy { "0123456789abcdefABCDEF".contains($0) }
    }

    /// Misma forma que exige nuvexconfig.py: un certificado en base64 canónico.
    /// La firma ya la comprobó el sondeo y la vuelve a exigir el motor.
    static func intermedioValido(_ trust: String) -> Bool {
        let texto = String(trust.dropFirst(VPNProfile.prefijoIntermedio.count))
        guard let der = Data(base64Encoded: texto), der.base64EncodedString() == texto else { return false }
        return (256...8192).contains(der.count) && der.first == 0x30
    }

    private static func contieneControles(_ texto: String) -> Bool {
        texto.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    static func vacio(_ texto: String) -> Bool {
        texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// El primer campo con error, en el orden del formulario.
    static func primerCampo(_ perfil: VPNProfile) -> CampoConexion {
        let errores = errores(perfil)
        if errores[.servidor] != nil { return .servidor }
        if errores[.usuario] != nil { return .usuario }
        if errores[.nombre] != nil { return .nombre }
        return .opciones
    }

    /// Campos del alta, en el orden en que aparecen y reciben el foco.
    enum Campo: CaseIterable, Hashable { case servidor, usuario, nombre, opciones }

    /// Avisos por campo para mostrarlos junto a cada uno. En el alta el nombre
    /// es opcional: un servidor no válido se señala en el servidor, no en el nombre.
    static func errores(_ perfil: VPNProfile, nombreOpcional: Bool = false) -> [Campo: String] {
        let normalizado = perfil.normalizado
        var errores: [Campo: String] = [:]
        if perfil.enabled && vacio(normalizado.server) {
            errores[.servidor] = "Escribe el servidor Fortinet, por ejemplo vpn.empresa.com."
        } else if normalizado.server.unicodeScalars.count > 255 {
            errores[.servidor] = "El servidor admite hasta 255 caracteres."
        } else if !vacio(normalizado.server) && !servidorValido(normalizado.server) {
            errores[.servidor] = "Escribe la dirección del servidor, por ejemplo vpn.empresa.com. Añade :puerto solo si te lo indicaron."
        } else if esIPv6(normalizado.server) {
            errores[.servidor] = avisoIPv6
        }
        if perfil.enabled && vacio(normalizado.username) {
            errores[.usuario] = "Escribe tu usuario de la VPN."
        } else if normalizado.username.unicodeScalars.count > 128 {
            errores[.usuario] = "El usuario admite hasta 128 caracteres."
        } else if contieneControles(normalizado.username) {
            errores[.usuario] = "El usuario contiene caracteres no permitidos."
        }
        if vacio(perfil.name) {
            if !nombreOpcional { errores[.nombre] = "Falta el nombre de la conexión." }
        } else if perfil.name.unicodeScalars.count > 60 {
            errores[.nombre] = "El nombre admite hasta 60 caracteres."
        } else if contieneControles(perfil.name) {
            errores[.nombre] = "El nombre contiene caracteres no permitidos."
        }
        if errores.isEmpty, let motivo = motivo(perfil), !(nombreOpcional && vacio(perfil.name)) {
            errores[.opciones] = motivo
        }
        return errores
    }

    /// Primer motivo por el que la conexión no se puede guardar, o nil.
    static func motivo(_ perfil: VPNProfile) -> String? {
        let normalizado = perfil.normalizado
        if vacio(perfil.name) { return "Falta el nombre de la conexión." }
        if perfil.name.unicodeScalars.count > 60 { return "El nombre admite hasta 60 caracteres." }
        if contieneControles(perfil.name) { return "El nombre contiene caracteres no permitidos." }
        if perfil.enabled && vacio(normalizado.server) { return "Falta el servidor." }
        if normalizado.server.unicodeScalars.count > 255 { return "El servidor admite hasta 255 caracteres." }
        if !vacio(normalizado.server) && !servidorValido(normalizado.server) {
            return "Escribe la dirección del servidor, por ejemplo vpn.empresa.com. Añade :puerto solo si te lo indicaron."
        }
        if perfil.enabled && vacio(normalizado.username) { return "Falta el usuario." }
        if normalizado.username.unicodeScalars.count > 128 { return "El usuario admite hasta 128 caracteres." }
        if contieneControles(normalizado.username) { return "El usuario contiene caracteres no permitidos." }
        if perfil.realm.unicodeScalars.count > 128 { return "El grupo de acceso admite hasta 128 caracteres." }
        if contieneControles(perfil.realm) { return "El grupo de acceso tiene caracteres no permitidos." }
        if !huellaValida(perfil.trust) {
            return perfil.trust.hasPrefix("sha256:")
                ? "La huella SHA-256 debe tener 64 caracteres hexadecimales."
                : "Selecciona un método válido de confianza TLS."
        }
        return nil
    }
}

/// Filtro del panel con muchas conexiones. Los atajos ⌘1…⌘9 siguen ligados a
/// la posición de cada conexión en la lista completa, aunque se filtre.
enum BusquedaConexiones {
    /// Con más filas de las que caben sin desplazar, el panel ofrece buscar.
    static let umbral = 8

    static func filtrar(_ vpns: [VPNStatus], servidores: [String: String] = [:],
                        texto: String) -> [(atajo: Int, vpn: VPNStatus)] {
        let numeradas = vpns.enumerated().map { (atajo: $0.offset + 1, vpn: $0.element) }
        let consulta = normalizar(texto)
        guard !consulta.isEmpty else { return numeradas }
        return numeradas.filter {
            normalizar($0.vpn.name).contains(consulta) || normalizar(servidores[$0.vpn.id] ?? "").contains(consulta)
        }
    }

    private static func normalizar(_ texto: String) -> String {
        texto.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

enum Formato {
    /// Separa la primera frase de un mensaje del resto, que va en Detalles.
    static func primeraFrase(_ texto: String) -> (frase: String, resto: String?) {
        let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let fin = limpio.range(of: ". ") else { return (limpio, nil) }
        let frase = String(limpio[..<fin.lowerBound]) + "."
        let resto = String(limpio[fin.upperBound...]).trimmingCharacters(in: .whitespaces)
        return (frase, resto.isEmpty ? nil : resto)
    }

    /// "ahora", "12 min", "1 h 12 min", "2 d 3 h".
    static func duracion(desde inicio: Date, hasta fin: Date = Date()) -> String {
        let minutos = max(0, Int(fin.timeIntervalSince(inicio) / 60))
        if minutos < 1 { return "ahora" }
        if minutos < 60 { return "\(minutos) min" }
        let horas = minutos / 60
        if horas < 24 { return minutos % 60 == 0 ? "\(horas) h" : "\(horas) h \(minutos % 60) min" }
        return horas % 24 == 0 ? "\(horas / 24) d" : "\(horas / 24) d \(horas % 24) h"
    }

    /// Cuenta cada VPN en una sola categoría. Prioridad: desconectando (una
    /// cancelación conserva `.conectando` hasta confirmarse), conectando y
    /// conectada.
    static func conteoPanel(conectadas: Set<String>, conectando: Set<String>,
                            desconectando: Set<String>) -> (conectadas: Int, conectando: Int, desconectando: Int) {
        let enCurso = conectando.subtracting(desconectando)
        return (conectadas.subtracting(desconectando).subtracting(enCurso).count, enCurso.count, desconectando.count)
    }

    /// Resumen de la cabecera del panel, fiel al conjunto: una VPN que conecta
    /// o se desconecta no oculta las que siguen activas.
    static func resumenPanel(conectadas: Int, conectando: Int, desconectando: Int, hayVisibles: Bool,
                             separador: String = " · ") -> String {
        var partes: [String] = []
        if conectadas > 0 { partes.append(conectadas == 1 ? "1 conectada" : "\(conectadas) conectadas") }
        if conectando > 0 { partes.append("\(conectando) conectando") }
        if desconectando > 0 { partes.append("\(desconectando) desconectando") }
        if partes.isEmpty { return hayVisibles ? "Sin conexiones activas" : "" }
        return partes.joined(separator: separador)
    }
}

// MARK: - Cabecera de Automatización

/// Textos de la cabecera de Automatización a partir de estados simples, para
/// probarlos sin el sistema de archivos ni los servicios de macOS.
enum ResumenAutomatizacion {
    enum Comando: Equatable { case instalado, ausente, otraCopia, noIncluido, ajeno }
    enum Inicio: Equatable { case activo, requiereAprobacion, inactivo }

    struct Asistente: Equatable {
        let nombre: String
        /// La herramienta está instalada en esta Mac.
        let detectado: Bool
        /// Habilidad y autorización instaladas por Nuvex.
        let preparado: Bool
        /// Tiene una habilidad o una regla que Nuvex no modifica.
        let ajeno: Bool
    }

    /// Lo primero que falta instalar, con la acción que lo resuelve; nil si la
    /// integración está instalada. Abrir al iniciar sesión es otra elección:
    /// no forma parte de la instalación (ver `disponibilidad`).
    static func pendiente(comando: Comando, asistentes: [Asistente]) -> String? {
        switch comando {
        case .instalado: break
        case .ausente: return "Falta instalar el comando nuvex."
        case .otraCopia: return "El comando nuvex usa otra copia de Nuvex. Repáralo para que la Terminal y los asistentes usen esta."
        case .noIncluido: return "Esta copia de Nuvex no incluye el comando nuvex."
        case .ajeno: return "Hay otro programa llamado nuvex que Nuvex no modifica."
        }
        guard let asistente = asistentes.first(where: { $0.detectado && !$0.preparado }) else { return nil }
        return asistente.ajeno
            ? "\(asistente.nombre) tiene una configuración que Nuvex no modifica."
            : "Falta preparar \(asistente.nombre)."
    }

    /// Qué pueden hacer ahora los asistentes, según la política efectiva, las
    /// conexiones excluidas y si Nuvex se abre al iniciar sesión.
    struct Disponibilidad: Equatable {
        enum Nivel: Equatable { case bloqueada, confirmacion, sinIntervencion }
        let nivel: Nivel
        let titulo: String
        let detalle: String
    }

    /// Política de Terminal y asistentes (`PoliticaAsistentes`), sin depender de las preferencias.
    enum Politica: Equatable { case noPermitir, preguntar, permitir }

    static func disponibilidad(politica: Politica, conexiones: Int, excluidas: Int,
                               inicio: Inicio) -> Disponibilidad {
        let permitidas = max(conexiones - excluidas, 0)
        if politica == .noPermitir {
            return .init(nivel: .bloqueada, titulo: "Automatización bloqueada",
                         detalle: "Los asistentes no pueden conectar ni desconectar. Cámbialo en Ajustes de Nuvex › Automatización.")
        }
        if conexiones > 0 && permitidas == 0 {
            return .init(nivel: .bloqueada, titulo: "Automatización bloqueada",
                         detalle: "Todas las conexiones están excluidas para los asistentes.")
        }
        let exclusion = excluidas > 0 ? " Excluidas: \(excluidas) de \(conexiones) conexiones." : ""
        if politica == .preguntar {
            return .init(nivel: .confirmacion, titulo: "Automatización con confirmación",
                         detalle: "Cada conexión o desconexión de un asistente se confirma en esta Mac." + exclusion)
        }
        let presencia = inicio == .activo
            ? "Los asistentes pueden conectar sin preguntar, también después de reiniciar."
            : "Los asistentes pueden conectar sin preguntar mientras Nuvex esté abierta."
        return .init(nivel: .sinIntervencion, titulo: "Automatización sin intervención", detalle: presencia + exclusion)
    }

    /// Estado listo: nombra solo los asistentes detectados. Llegan en el orden
    /// de `IntegracionAsistentes.destinos` (Claude Code, Codex) y se nombran al
    /// revés, como en el texto aprobado: «Codex y Claude Code…».
    static func lista(asistentes: [Asistente]) -> String {
        let nombres = asistentes.filter(\.detectado).map(\.nombre).reversed()
        guard let ultimo = nombres.last else { return "El comando nuvex está listo. No se detectó ningún asistente." }
        if nombres.count == 1 { return "\(ultimo) puede usar el comando oficial." }
        return nombres.dropLast().joined(separator: ", ") + " y \(ultimo) pueden usar el comando oficial."
    }
}

/// Un asistente (Codex o Claude Code) conectó o desconectó una VPN mediante
/// `nuvex`. La fila lo dice hasta que la persona conecta o desconecta por su
/// cuenta; «Desconectada por…» se muestra durante una hora.
struct Autoria: Equatable {
    enum Accion: Equatable { case conecto, desconecto }
    let accion: Accion
    let origen: String
    let fecha: Date

    static let vigencia: TimeInterval = 3600

    /// «hace 3 min» mientras sigue vigente; nil al cumplirse la hora.
    func vigente(ahora: Date) -> String? {
        let segundos = ahora.timeIntervalSince(fecha)
        guard segundos < Self.vigencia else { return nil }
        let minutos = max(0, Int(segundos / 60))
        return minutos == 0 ? "ahora" : "hace \(minutos) min"
    }

    /// Solo los asistentes dejan constancia: Terminal es la propia persona.
    static func registrable(_ origen: String) -> Bool { origen == "Codex" || origen == "Claude Code" }
}
