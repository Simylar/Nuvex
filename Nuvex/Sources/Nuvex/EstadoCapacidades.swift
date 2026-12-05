import Foundation

struct PendienteCapacidad: Identifiable, Equatable {
    enum Destino: Equatable {
        /// Abre la conexión con el campo que hay que completar, enfocado.
        case campo(String, CampoConexion)
        case ayudante, cuentaGoogle, automatizacion, contrasenas(String), confirmacionInicial
        /// macOS pide autorización para preparar el ayudante.
        case prepararAyudante
        /// Consulta de nuevo el estado, sin diálogos.
        case comprobarAyudante
        case recuperarCuentaGoogle
        case iniciarSesionGoogle
        /// Prepara la habilidad y el acceso de un asistente detectado.
        case prepararIntegracion(String)
        /// Vuelve a apuntar el comando nuvex a esta copia, sin tocar permisos.
        case repararComando
        /// Muestra en Finder el archivo nuvex ajeno que Nuvex no modifica.
        case mostrarComando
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
    /// Estado detallado del comando; si falta, se deduce de `comandoListo`.
    var comando: ResumenAutomatizacion.Comando?
    var agentes: [String: Bool] = [:]
    /// Asistentes con una configuración que Nuvex no modifica: no se ofrece prepararlos.
    var agentesAjenos: Set<String> = []
    /// Conexiones cuya contraseña guardada se escribió para otro servidor o usuario.
    var credencialesDeOtroDestino: Set<String> = []

    var pendientes: [PendienteCapacidad] {
        let visibles = perfiles.filter(\.enabled)
        var lista: [PendienteCapacidad] = []
        for perfil in visibles {
            if let motivo = Validacion.motivo(perfil) {
                lista.append(.init(id: "perfil.\(perfil.id)", funcion: "Conectar \(perfil.name)",
                    detalle: motivo, accion: "Completar conexión…", destino: .campo(perfil.id, Validacion.primerCampo(perfil))))
                continue
            }
            let acceso = accesos[perfil.id]
            if acceso == .ausente || (acceso == nil && contrasenas[perfil.id] == .missing) {
                lista.append(.init(id: "password.\(perfil.id)", funcion: "Conectar \(perfil.name)",
                    detalle: "No hay contraseña guardada.", accion: "Añadir contraseña…", destino: .campo(perfil.id, .contrasena)))
            } else if credencialesDeOtroDestino.contains(perfil.id) {
                lista.append(.init(id: "password.\(perfil.id)", funcion: "Conectar \(perfil.name)",
                    detalle: "La contraseña guardada es de otro servidor o usuario.", accion: "Añadir contraseña…",
                    destino: .campo(perfil.id, .contrasena)))
            } else if let acceso, acceso != .disponible {
                lista.append(.init(id: "llavero.\(perfil.id)", funcion: "Usar la contraseña de \(perfil.name)",
                    detalle: acceso.descripcion, accion: "Comprobar acceso…", destino: .contrasenas(perfil.id)))
            }
        }
        if !visibles.isEmpty, ayudanteListo != true {
            // Solo se prepara si se confirmó que hace falta; si no se pudo
            // consultar, primero se comprueba sin diálogos.
            lista.append(ayudanteListo == false
                ? .init(id: "ayudante", funcion: "Crear los túneles VPN",
                        detalle: "El ayudante de red necesita prepararse de nuevo. macOS pedirá tu autorización.",
                        accion: "Preparar ayudante…", destino: .prepararAyudante)
                : .init(id: "ayudante", funcion: "Crear los túneles VPN",
                        detalle: "Nuvex aún no pudo consultar el ayudante de red.",
                        accion: "Comprobar", destino: .comprobarAyudante))
        }
        if !visibles.isEmpty, confirmacionPendiente {
            lista.append(.init(id: "confirmacion", funcion: "Usar contraseñas guardadas",
                detalle: "Falta la confirmación inicial de Nuvex.", accion: "Confirmar uso…", destino: .confirmacionInicial))
        }
        let lectores = visibles.filter { correo[$0.id] != nil }
        for perfil in lectores where correo[perfil.id]?.remitente.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            lista.append(.init(id: "remitente.\(perfil.id)", funcion: "Leer el código de \(perfil.name)",
                detalle: ProblemaGmail.remitenteNoConfigurado.detalle, accion: "Añadir remitente…", destino: .campo(perfil.id, .remitente)))
        }
        if !lectores.isEmpty, let problemaCuenta {
            let (accion, destino): (String, PendienteCapacidad.Destino) = {
                switch problemaCuenta {
                case .llaveroNoDisponible: return ("Permitir…", .recuperarCuentaGoogle)
                case .cuentaDanada: return ("Configurar de nuevo…", .cuentaGoogle)
                case .sesionCaducada: return ("Iniciar sesión con Google", .iniciarSesionGoogle)
                case .sinCuenta: return ("Conectar cuenta…", .cuentaGoogle)
                default: return ("Ver cuenta…", .cuentaGoogle)
                }
            }()
            lista.append(.init(id: "gmail", funcion: "Leer códigos desde Gmail",
                detalle: problemaCuenta.titulo, accion: accion, destino: destino))
        }
        if automatizacionSolicitada {
            let estadoComando = comando ?? comandoListo.map { $0 ? .instalado : .ausente }
            switch estadoComando {
            case .otraCopia?:
                lista.append(.init(id: "comando", funcion: "El comando nuvex usa otra copia de Nuvex",
                    detalle: "Codex y Claude Code llamarían a esa copia. Repararlo no cambia sus permisos.",
                    accion: "Reparar comando", destino: .repararComando))
            case .ausente?:
                lista.append(.init(id: "comando", funcion: "Falta el comando nuvex",
                    detalle: "La Terminal, Codex y Claude Code lo usan para conectar tus VPN.",
                    accion: "Instalar comando", destino: .repararComando))
            case .ajeno?:
                lista.append(.init(id: "comando", funcion: "Hay otro programa llamado nuvex",
                    detalle: "Está en la carpeta .local/bin de tu usuario y Nuvex no lo modifica. Muévelo o cámbiale el nombre para usar el de Nuvex.",
                    accion: "Mostrar en Finder", destino: .mostrarComando))
            case .noIncluido?:
                lista.append(.init(id: "comando", funcion: "Esta copia de Nuvex no incluye el comando",
                    detalle: "Abre la Nuvex instalada en Aplicaciones para usar la Terminal y los asistentes.",
                    accion: "Ver automatización", destino: .automatizacion))
            case .instalado?, nil:
                // Sin comprobar todavía: no se anuncia un problema que no se vio.
                break
            }
            for agente in agentes.keys.sorted() where agentes[agente] == false {
                let nombre = agente == "codex" ? "Codex" : "Claude Code"
                lista.append(agentesAjenos.contains(agente)
                    ? .init(id: "agente.\(agente)", funcion: "Usar \(nombre)",
                            detalle: "\(nombre) tiene una configuración que Nuvex no modifica.",
                            accion: "Ver automatización", destino: .automatizacion)
                    : .init(id: "agente.\(agente)", funcion: "Usar \(nombre)",
                            detalle: "Falta preparar \(nombre) para usar el comando de Nuvex.",
                            accion: "Preparar \(nombre)", destino: .prepararIntegracion(agente)))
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
