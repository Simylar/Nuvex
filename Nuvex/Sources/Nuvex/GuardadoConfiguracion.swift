import Foundation

/// Resultado de esta solicitud, independiente de errores de otras ventanas.
struct ResultadoGuardado: Sendable {
    let id: UUID
    let resumen: ResumenGuardado
    let idsConfirmados: Set<String>

    var completo: Bool { resumen.conexiones == .hecho && !resumen.hayProblemas && !resumen.enCurso }
    func confirmaImportacion(_ ids: Set<String>) -> Bool {
        resumen.conexiones == .hecho && !ids.isEmpty && ids.isSubset(of: idsConfirmados)
    }
    var avisos: [String] {
        resumen.pasos.compactMap {
            switch $0.paso {
            case .fallo(let mensaje), .pendiente(let mensaje): return mensaje
            default: return nil
            }
        }
    }
}

/// Cómo tratar una contraseña guardada cuando cambia el destino efectivo.
enum PoliticaCredencial: Sendable {
    /// Alta y edición: hay que escribir la contraseña antes de aplicar el cambio.
    case exigirNueva
    /// Importación y restauración: el cambio se aplica, la contraseña anterior
    /// se retira y la conexión queda pendiente de «Añadir contraseña».
    case retirarAnterior
}

/// Decisiones sobre las contraseñas de un guardado, calculadas antes de
/// escribir nada. Nunca se reutiliza una contraseña para otro servidor o usuario.
struct PlanCredenciales: Equatable, Sendable {
    /// Rechazo completo: no se escribe nada.
    var rechazo: String?
    /// Perfiles anteriores (id y usuario) cuya entrada hay que retirar porque
    /// el destino cambió y no llegó una contraseña nueva.
    var retirar: [VPNProfile] = []
    /// Conexiones cuyo destino efectivo cambia en este guardado.
    var identidadCambiada: Set<String> = []
    /// Conexiones que quedarán sin contraseña utilizable.
    var pendientes: Set<String> = []

    static func calcular(anteriores: [VPNProfile], nuevos: [VPNProfile], contrasenas: [String: String],
                         estados: [String: PasswordStatus], vinculos: [String: IdentidadCredencial],
                         politica: PoliticaCredencial) -> PlanCredenciales {
        var plan = PlanCredenciales()
        for nuevo in nuevos {
            guard let anterior = anteriores.first(where: { $0.id == nuevo.id }) else { continue }
            // Una conexión cuyo destino no cambia en este guardado conserva su
            // estado: si su contraseña ya estaba bloqueada, sigue bloqueada,
            // pero no impide guardar otras conexiones.
            guard IdentidadCredencial(anterior) != IdentidadCredencial(nuevo) else { continue }
            plan.identidadCambiada.insert(nuevo.id)
            let tieneNueva = !(contrasenas[nuevo.id] ?? "").isEmpty
            let decision = VinculoCredencial.decidir(anterior: anterior, nuevo: nuevo, vinculo: vinculos[nuevo.id],
                                                     contrasenaGuardada: estados[nuevo.id] != .missing)
            guard decision == .requiereContrasenaNueva, !tieneNueva else { continue }
            switch politica {
            case .exigirNueva:
                let servidorCambia = IdentidadCredencial.servidorCanonico(anterior.server)
                    != IdentidadCredencial.servidorCanonico(nuevo.server)
                plan.rechazo = servidorCambia
                    ? "Al cambiar el servidor de \(nuevo.name), escribe su contraseña. Nuvex no envía la contraseña guardada a otro servidor."
                    : "Al cambiar el usuario de \(nuevo.name), escribe la contraseña del nuevo usuario."
                return plan
            case .retirarAnterior:
                plan.pendientes.insert(nuevo.id)
                // Con otro usuario la entrada nueva no existe; la anterior la
                // retira la limpieza general. Con el mismo usuario, la misma
                // entrada quedaría asociada al servidor nuevo.
                if anterior.username == nuevo.username { plan.retirar.append(anterior) }
            }
        }
        return plan
    }
}

/// Vínculos credencial↔destino en disco, sin secretos. No forma parte de las
/// copias de seguridad: debe reflejar el Llavero actual, no uno anterior.
enum RegistroVinculos {
    enum Lectura: Equatable {
        /// Nunca se creó: instalación de una versión anterior.
        case ausente
        case valido([String: IdentidadCredencial])
        /// Existe pero no se pudo leer: no se adivina ningún vínculo.
        case danado
    }

    static func leer(_ url: URL) -> [String: IdentidadCredencial]? {
        if case .valido(let vinculos) = leerRegistro(url) { return vinculos }
        return nil
    }

    static func leerRegistro(_ url: URL) -> Lectura {
        guard FileManager.default.fileExists(atPath: url.path) else { return .ausente }
        guard let datos = try? Data(contentsOf: url),
              let vinculos = try? JSONDecoder().decode([String: IdentidadCredencial].self, from: datos)
        else { return .danado }
        return .valido(vinculos)
    }

    /// Copia el archivo dañado para diagnóstico. El original sigue en su
    /// sitio hasta que lo reemplace la escritura atómica de los vínculos
    /// desconocidos: una interrupción nunca lo convierte en «ausente».
    static func apartar(_ url: URL) {
        let destino = url.deletingPathExtension().appendingPathExtension("danado.json")
        try? FileManager.default.removeItem(at: destino)
        try? FileManager.default.copyItem(at: url, to: destino)
    }

    /// Vínculos con los que arrancar según lo leído. Solo una instalación sin
    /// registro adopta el destino actual de cada perfil.
    static func inicial(_ lectura: Lectura, perfiles: [VPNProfile],
                        estados: [String: PasswordStatus]) -> [String: IdentidadCredencial] {
        switch lectura {
        case .ausente: return completar([:], perfiles: perfiles, estados: estados, migracion: true)
        case .valido(let vinculos): return completar(vinculos, perfiles: perfiles, estados: estados)
        case .danado: return completar([:], perfiles: perfiles, estados: estados)
        }
    }

    static func escribir(_ vinculos: [String: IdentidadCredencial], en url: URL) throws {
        let codificador = JSONEncoder()
        codificador.outputFormatting = [.sortedKeys, .prettyPrinted]
        let datos = try codificador.encode(vinculos)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try datos.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Completa los perfiles que pueden tener contraseña y no tienen vínculo.
    /// En la migración desde una versión anterior, su contraseña se escribió
    /// para el perfil vigente, la única referencia disponible. Después, una
    /// contraseña sin vínculo (por ejemplo, de una conexión eliminada cuya
    /// entrada no se pudo borrar) no se adjudica a nadie.
    /// Vínculos cuya contraseña se guardó en esta sesión pero cuyo registro no
    /// se pudo escribir. Se completan sin volver a pedir la contraseña solo si
    /// el perfil conserva ese destino, la contraseña sigue guardada y el
    /// registro aún la tiene como desconocida. `vigentes`: los que cumplen.
    static func completarPendientes(_ vinculos: [String: IdentidadCredencial],
                                    pendientes: [String: IdentidadCredencial],
                                    perfiles: [VPNProfile], estados: [String: PasswordStatus])
        -> (vinculos: [String: IdentidadCredencial], vigentes: [String: IdentidadCredencial]) {
        var resultado = vinculos
        var vigentes: [String: IdentidadCredencial] = [:]
        for (id, identidad) in pendientes {
            guard identidad != .desconocida,
                  let perfil = perfiles.first(where: { $0.id == id }), IdentidadCredencial(perfil) == identidad,
                  estados[id] == .saved, vinculos[id] == .desconocida else { continue }
            vigentes[id] = identidad
            resultado[id] = identidad
        }
        return (resultado, vigentes)
    }

    static func completar(_ vinculos: [String: IdentidadCredencial], perfiles: [VPNProfile],
                          estados: [String: PasswordStatus], migracion: Bool = false) -> [String: IdentidadCredencial] {
        var resultado = vinculos.filter { id, _ in perfiles.contains { $0.id == id } }
        for perfil in perfiles where resultado[perfil.id] == nil && estados[perfil.id] != .missing {
            // Sin estado leído o con error del Llavero también puede haber una contraseña.
            resultado[perfil.id] = migracion ? IdentidadCredencial(perfil) : .desconocida
        }
        return resultado
    }
}

enum AjustesDelGuardado: Sendable {
    case conservar
    case importarCorreo([String: ConfigCorreo])
    case restaurarCorreo([String: ConfigCorreo]?)

    var esRestauracion: Bool {
        if case .restaurarCorreo = self { return true }
        return false
    }

    /// Solo cambia la configuración del lector. Las decisiones de seguridad
    /// actuales, incluidas las exclusiones, nunca se recuperan de una copia.
    @MainActor
    func aplicar(en preferencias: Preferencias, ids: Set<String>) throws -> ResumenGuardado.Paso {
        if case .conservar = self { return .noAplica }
        if case .importarCorreo(let correo) = self, correo.isEmpty { return .noAplica }
        guard preferencias.modificar({ actuales in
            switch self {
            case .conservar: break
            case .importarCorreo(let correo):
                for (id, config) in correo where ids.contains(id) { actuales.correo[id] = config }
            case .restaurarCorreo(let correo):
                actuales.correo = (correo ?? actuales.correo).filter { ids.contains($0.key) }
                actuales.codigoServidor = actuales.codigoServidor.filter { ids.contains($0.key) }
            }
        }) else {
            throw ErrorVPN(mensaje: "No se pudieron guardar los ajustes de lectura de códigos. Revisa el acceso al archivo de ajustes y vuelve a intentarlo.")
        }
        return .hecho
    }
}

struct PreparacionRestauracion {
    let perfiles: [VPNProfile]
    let ajustes: AjustesDelGuardado

    static func leer(en carpeta: URL) throws -> PreparacionRestauracion {
        struct Archivo: Decodable { let version: Int; let profiles: [VPNProfile] }
        let archivo = try JSONDecoder().decode(Archivo.self,
            from: Data(contentsOf: carpeta.appendingPathComponent("profiles.json")))
        guard archivo.version == 2 else {
            throw ErrorVPN(mensaje: "La copia usa una versión de conexiones no compatible.")
        }
        let perfiles = archivo.profiles.map(\.normalizado)
        try Validacion.validarColeccion(perfiles)
        let datos: Data?
        do { datos = try Data(contentsOf: carpeta.appendingPathComponent("ajustes.json")) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { datos = nil }
        var correo: [String: ConfigCorreo]?
        if let datos {
            let lectura = try ArchivoAjustes.leer(datos)
            guard !lectura.esMasNuevo else {
                throw ErrorVPN(mensaje: "Los ajustes de la copia requieren una versión más nueva de Nuvex.")
            }
            correo = lectura.ajustes.correo
        }
        return PreparacionRestauracion(perfiles: perfiles, ajustes: .restaurarCorreo(correo))
    }
}

/// Compensa el cambio de perfiles si no se pudo persistir el segundo archivo.
/// El Llavero solo se limpia después de completar ambos pasos.
enum PersistenciaRestauracion {
    struct RecuperacionFallida: LocalizedError {
        let errorDescription: String?
    }

    static func aplicar(perfiles: @Sendable () throws -> Void,
                        ajustes: @Sendable () async throws -> Void,
                        revertir: @Sendable () throws -> Void) async throws {
        try perfiles()
        do { try await ajustes() }
        catch {
            do { try revertir() }
            catch {
                throw RecuperacionFallida(errorDescription: "La restauración se interrumpió y no se pudieron recuperar los perfiles anteriores. Revisa la copia «Antes de restaurar» antes de conectar o volver a guardar.")
            }
            throw error
        }
    }
}

/// Qué hacer con cada conexión del archivo.
enum AccionImportacion: Hashable {
    case agregar
    case reemplazar
    case copia
    case omitir
}

/// Vista previa de una conexión importada: qué se aplicará, qué pasa con su
/// contraseña y qué quedará pendiente. Se calcula antes de escribir nada y
/// sigue las mismas reglas que el guardado (`PlanCredenciales`).
enum VistaPreviaImportacion {
    /// Qué le falta a una conexión ya importada para poder conectar.
    enum Disponibilidad: Equatable {
        case lista
        case faltaContrasena
        /// No se pudo confirmar el Llavero o el ayudante: hay que revisarla.
        case revisar
    }

    static func disponibilidad(estado: PasswordStatus?, credencialVigente: Bool,
                               ayudante: ResumenGuardado.Paso) -> Disponibilidad {
        if estado == .missing || !credencialVigente { return .faltaContrasena }
        guard estado == .saved else { return .revisar }
        switch ayudante {
        case .fallo, .pendiente, .enCurso: return .revisar
        case .hecho, .noAplica: return .lista
        }
    }

    struct Fila: Equatable {
        let aplicar: String
        let credencial: String
        /// Lo que la persona tendrá que hacer después, o nil.
        let pendiente: String?
    }

    static func fila(perfil: VPNProfile, accion: AccionImportacion, existente: VPNProfile?,
                     traeContrasena: Bool, contrasenaActual: PasswordStatus?,
                     vinculo: IdentidadCredencial?) -> Fila {
        let delArchivo = "Se guardará la contraseña del archivo en el Llavero."
        let sinContrasena = "El archivo no trae contraseña."
        let anadir = "Añadir la contraseña antes de conectar."
        switch accion {
        case .omitir:
            return Fila(aplicar: "No se importará.", credencial: "No cambia nada.", pendiente: nil)
        case .agregar, .copia:
            let aplicar = accion == .copia
                ? "Se añadirá como «\(perfil.name) (importada)»; la conexión actual no cambia."
                : "Se añadirá como conexión nueva."
            return Fila(aplicar: aplicar, credencial: traeContrasena ? delArchivo : sinContrasena,
                        pendiente: traeContrasena ? nil : anadir)
        case .reemplazar:
            guard let existente else {
                return fila(perfil: perfil, accion: .agregar, existente: nil, traeContrasena: traeContrasena,
                            contrasenaActual: contrasenaActual, vinculo: vinculo)
            }
            let cambios = cambios(de: existente, a: perfil)
            let aplicar = cambios.isEmpty
                ? "Reemplazará «\(existente.name)» sin cambiar sus datos."
                : "Reemplazará «\(existente.name)»: cambia \(lista(cambios))."
            if traeContrasena { return Fila(aplicar: aplicar, credencial: delArchivo, pendiente: nil) }
            switch VinculoCredencial.decidir(anterior: existente, nuevo: perfil, vinculo: vinculo,
                                             contrasenaGuardada: contrasenaActual != nil && contrasenaActual != .missing) {
            case .conservar:
                return Fila(aplicar: aplicar, credencial: "Se conserva la contraseña guardada.", pendiente: nil)
            case .requiereContrasenaNueva:
                return Fila(aplicar: aplicar,
                            credencial: "La contraseña guardada no se usará: es de otro servidor o usuario.",
                            pendiente: anadir)
            case .sinContrasenaPrevia:
                return Fila(aplicar: aplicar, credencial: "No hay contraseña guardada.", pendiente: anadir)
            }
        }
    }

    /// Datos que cambian, en el orden del formulario.
    static func cambios(de anterior: VPNProfile, a nuevo: VPNProfile) -> [String] {
        var cambios: [String] = []
        if IdentidadCredencial.servidorCanonico(anterior.server) != IdentidadCredencial.servidorCanonico(nuevo.server) {
            cambios.append("el servidor")
        }
        if anterior.username.trimmingCharacters(in: .whitespacesAndNewlines)
            != nuevo.username.trimmingCharacters(in: .whitespacesAndNewlines) { cambios.append("el usuario") }
        if anterior.name != nuevo.name { cambios.append("el nombre") }
        if anterior.trust != nuevo.trust || anterior.realm != nuevo.realm
            || anterior.manageRoutes != nuevo.manageRoutes || anterior.manageDNS != nuevo.manageDNS {
            cambios.append("las opciones del servidor")
        }
        if anterior.enabled != nuevo.enabled { cambios.append("la visibilidad en la barra de menús") }
        return cambios
    }

    private static func lista(_ partes: [String]) -> String {
        guard partes.count > 1 else { return partes.first ?? "" }
        return partes.dropLast().joined(separator: ", ") + " y " + partes.last!
    }
}

/// Exportar con contraseñas lee el Llavero después de una autorización de
/// macOS que puede tardar. Perfil, vínculo y contraseña deben salir juntos: si
/// durante la espera empezó un guardado o cambió alguno de ellos, el archivo
/// no se escribe y la persona puede reintentarlo.
enum ExportacionCoherente {
    struct Instantanea: Equatable, Sendable {
        let perfiles: [VPNProfile]
        let vinculos: [String: IdentidadCredencial]
        /// Guardados iniciados hasta ese momento y si había uno en curso.
        let guardados: Int
        let guardando: Bool
    }

    struct Cambio: LocalizedError, Equatable {
        var errorDescription: String? {
            "Las conexiones cambiaron mientras se exportaban. No se escribió ningún archivo; pulsa Reintentar."
        }
    }

    /// Perfiles cuya contraseña consta de su servidor y usuario actuales.
    static func exportables(_ instantanea: Instantanea) -> [VPNProfile] {
        instantanea.perfiles.filter {
            VinculoCredencial.vigente(perfil: $0, vinculo: instantanea.vinculos[$0.id])
        }
    }

    /// Lee las contraseñas de `antes` con `lector` (una sola autorización por
    /// lote) y comprueba con `actual` que nada relevante cambió entretanto.
    @MainActor static func leer(antes: Instantanea,
                     actual: @escaping @MainActor () -> Instantanea,
                     lector: ([VPNProfile]) async throws -> [String: String]) async throws -> [String: String] {
        guard !antes.guardando else { throw Cambio() }
        let leidas = try await lector(exportables(antes))
        let despues = actual()
        guard despues == antes else { throw Cambio() }
        let permitidas = Set(exportables(antes).map(\.id))
        return leidas.filter { permitidas.contains($0.key) }
    }
}
