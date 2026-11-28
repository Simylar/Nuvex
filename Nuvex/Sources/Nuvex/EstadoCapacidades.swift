import Foundation

struct PendienteCapacidad: Identifiable, Equatable {
    enum Destino: Equatable {
        case conexion(String), ayudante, cuentaGoogle, automatizacion, contrasenas(String), confirmacionInicial
    }
    let id: String
    let funcion: String
    let detalle: String
    let accion: String
    let destino: Destino

    /// Tarea de la persona a la que pertenece: Ajustes agrupa por ella.
    enum Tarea: Int, CaseIterable, Comparable {
        case conectar, codigos, automatizar
        var titulo: String {
            switch self {
            case .conectar: return "Conectar"
            case .codigos: return "Recibir códigos"
            case .automatizar: return "Terminal y asistentes"
            }
        }
        static func < (a: Tarea, b: Tarea) -> Bool { a.rawValue < b.rawValue }
    }

    var tarea: Tarea {
        if id == "gmail" || id.hasPrefix("remitente.") { return .codigos }
        if id == "comando" || id.hasPrefix("agente.") { return .automatizar }
        return .conectar
    }
}

/// Solo las funciones configuradas generan pendientes. Una función opcional
/// desactivada por la persona no es un permiso faltante.
struct EstadoCapacidades {
    var perfiles: [VPNProfile] = []
    var ayudanteListo: Bool?
    var contrasenas: [String: PasswordStatus] = [:]
    var accesos: [String: AccesoLlavero] = [:]
    var correo: [String: ConfigCorreo] = [:]
    var problemaCuenta: ProblemaGmail?
    var confirmacionPendiente = false
    var automatizacionSolicitada = false
    var comandoListo: Bool?
    var agentes: [String: Bool] = [:]
    /// Conexiones cuya contraseña guardada se escribió para otro servidor o usuario.
    var credencialesDeOtroDestino: Set<String> = []

    var pendientes: [PendienteCapacidad] {
        let visibles = perfiles.filter(\.enabled)
        var lista: [PendienteCapacidad] = []
        for perfil in visibles {
            if let motivo = Validacion.motivo(perfil) {
                lista.append(.init(id: "perfil.\(perfil.id)", funcion: "Conectar \(perfil.name)",
                    detalle: motivo, accion: "Completar conexión…", destino: .conexion(perfil.id)))
                continue
            }
            let acceso = accesos[perfil.id]
            if acceso == .ausente || (acceso == nil && contrasenas[perfil.id] == .missing) {
                lista.append(.init(id: "password.\(perfil.id)", funcion: "Conectar \(perfil.name)",
                    detalle: "No hay contraseña guardada.", accion: "Añadir contraseña…", destino: .conexion(perfil.id)))
            } else if credencialesDeOtroDestino.contains(perfil.id) {
                lista.append(.init(id: "password.\(perfil.id)", funcion: "Conectar \(perfil.name)",
                    detalle: "La contraseña guardada es de otro servidor o usuario.", accion: "Añadir contraseña…",
                    destino: .conexion(perfil.id)))
            } else if let acceso, acceso != .disponible {
                lista.append(.init(id: "llavero.\(perfil.id)", funcion: "Usar la contraseña de \(perfil.name)",
                    detalle: acceso.descripcion, accion: "Comprobar acceso…", destino: .contrasenas(perfil.id)))
            }
        }
        if !visibles.isEmpty, ayudanteListo != true {
            lista.append(.init(id: "ayudante", funcion: "Crear los túneles VPN",
                detalle: ayudanteListo == false ? "El ayudante no está vigente; revisa su instalación o configuración."
                    : "El estado del ayudante aún no pudo comprobarse.",
                accion: "Revisar ayudante…", destino: .ayudante))
        }
        if !visibles.isEmpty, confirmacionPendiente {
            lista.append(.init(id: "confirmacion", funcion: "Usar contraseñas guardadas",
                detalle: "Falta la confirmación inicial de Nuvex.", accion: "Confirmar uso…", destino: .confirmacionInicial))
        }
        let lectores = visibles.filter { correo[$0.id] != nil }
        for perfil in lectores where correo[perfil.id]?.remitente.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            lista.append(.init(id: "remitente.\(perfil.id)", funcion: "Leer el código de \(perfil.name)",
                detalle: ProblemaGmail.remitenteNoConfigurado.detalle, accion: "Añadir remitente…", destino: .conexion(perfil.id)))
        }
        if !lectores.isEmpty, let problemaCuenta {
            lista.append(.init(id: "gmail", funcion: "Leer códigos desde Gmail",
                detalle: problemaCuenta.titulo, accion: "Revisar cuenta…", destino: .cuentaGoogle))
        }
        if automatizacionSolicitada {
            if comandoListo != true {
                lista.append(.init(id: "comando", funcion: "Usar la Terminal y los asistentes",
                    detalle: "El comando de esta copia de Nuvex no está preparado o no pudo comprobarse.",
                    accion: "Revisar automatización…", destino: .automatizacion))
            }
            for agente in agentes.keys.sorted() where agentes[agente] == false {
                lista.append(.init(id: "agente.\(agente)", funcion: "Usar \(agente == "codex" ? "Codex" : "Claude Code")",
                    detalle: "La integración necesita revisarse; las demás funciones pueden seguir disponibles.",
                    accion: "Revisar integración…", destino: .automatizacion))
            }
        }
        // Agrupadas por tarea; dentro de cada una se conserva el orden.
        return lista.enumerated().sorted { ($0.element.tarea, $0.offset) < ($1.element.tarea, $1.offset) }.map(\.element)
    }
}

/// Un solo estado de salud para Ajustes y la barra de menús: «Todo listo» o
/// el problema más importante con la acción que lo resuelve. Nunca una lista
/// de permisos: el detalle completo vive en General › Avanzado › Diagnóstico.
struct EstadoSalud: Equatable {
    enum Accion: Equatable {
        /// Pide a macOS, una sola vez, el permiso de la clave de las contraseñas.
        case permitirContrasenas
        /// Aparta el almacén que no se puede abrir, tras confirmarlo.
        case empezarDeNuevo
        case pendiente(PendienteCapacidad.Destino)
    }

    struct Problema: Equatable {
        let titulo: String
        let detalle: String
        let boton: String
        let accion: Accion
    }

    let problema: Problema?

    var listo: Bool { problema == nil }

    static let tituloListo = "Todo listo"
    static let detalleListo = "Tus contraseñas y el ayudante de red están listos."

    /// Orden: lo que impide usar cualquier contraseña, después lo que impide
    /// conectar y, por último, lo opcional (códigos y automatización).
    static func calcular(almacenIlegible: Bool, requierePermiso: Bool,
                         pendientes: [PendienteCapacidad]) -> EstadoSalud {
        if almacenIlegible {
            return EstadoSalud(problema: .init(
                titulo: "No se pudieron abrir tus contraseñas",
                detalle: "La clave que las protege no coincide o falta. Nuvex no las modifica; puedes empezar de nuevo y volver a escribirlas.",
                boton: "Empezar de nuevo…", accion: .empezarDeNuevo))
        }
        if requierePermiso {
            return EstadoSalud(problema: .init(
                titulo: "Falta tu permiso para usar las contraseñas",
                detalle: "Nuvex se actualizó. macOS lo pide una sola vez para todas.",
                boton: "Permitir…", accion: .permitirContrasenas))
        }
        // Con el permiso ya resuelto, un acceso pendiente por contraseña es el
        // mismo problema dicho de otro modo: no se repite.
        guard let primero = pendientes.first(where: { !$0.id.hasPrefix("llavero.") }) ?? pendientes.first else {
            return EstadoSalud(problema: nil)
        }
        return EstadoSalud(problema: .init(titulo: primero.funcion, detalle: primero.detalle,
                                           boton: primero.accion, accion: .pendiente(primero.destino)))
    }
}
