import Darwin
import Foundation

/// Comprobaciones del protocolo y del socket de control con un servidor real.
@main
struct ControlChecks {
    /// Los clientes de prueba no heredan el hogar real: reciben uno temporal.
    static func entornoHijo() -> [String: String] {
        let hogar = NSTemporaryDirectory() + "nvx-hogar-\(getpid())"
        try? FileManager.default.createDirectory(atPath: hogar, withIntermediateDirectories: true)
        var entorno = ProcessInfo.processInfo.environment
        entorno["HOME"] = hogar
        entorno["CFFIXED_USER_HOME"] = hogar
        return entorno
    }

    static func main() async throws {
        // Modo auxiliar: informa la disponibilidad que ve un proceso aislado.
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--sondear" {
            print(ClienteControl.disponibilidad(ruta: CommandLine.arguments[2]))
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--cliente" {
            let respuesta = try ClienteControl.enviar(
                Peticion(comando: .diagnostico, profundo: true),
                ruta: CommandLine.arguments[2]
            )
            print(respuesta.detalle ?? "")
            return
        }

        let conexiones = [
            ConexionInfo(id: "vpn-1", nombre: "Oficina central", estado: .desconectada, permitida: true, codigoPorCorreo: false),
            ConexionInfo(id: "vpn-2", nombre: "Prepa · Sedes", estado: .conectada, ip: "10.0.0.2", permitida: true, codigoPorCorreo: true),
            ConexionInfo(id: "vpn-3", nombre: "Cliente Norte", estado: .desconectada, permitida: false, codigoPorCorreo: false),
            ConexionInfo(id: "vpn-4", nombre: "Cliente Sur", estado: .desconectada, permitida: true, codigoPorCorreo: false),
        ]

        // Búsqueda por id, nombre sin acentos ni mayúsculas y prefijo único.
        precondition(Busqueda.buscar("vpn-2", en: conexiones) == .una(conexiones[1]))
        precondition(Busqueda.buscar("oficina central", en: conexiones) == .una(conexiones[0]))
        precondition(Busqueda.buscar("OFICINA", en: conexiones) == .una(conexiones[0]))
        precondition(Busqueda.buscar("prepa sedes", en: conexiones) == .una(conexiones[1]))
        precondition(Busqueda.buscar("prepa", en: conexiones) == .una(conexiones[1]))
        precondition(Busqueda.buscar("norte", en: conexiones) == .una(conexiones[2]))
        if case .varias(let opciones) = Busqueda.buscar("cliente", en: conexiones) {
            precondition(opciones.count == 2)
        } else { preconditionFailure("«cliente» es ambiguo") }
        precondition(Busqueda.buscar("casa", en: conexiones) == .ninguna)
        precondition(Busqueda.buscar("  ", en: conexiones) == .ninguna)

        // Una conexión no puede recibir dos operaciones remotas simultáneas;
        // reservar varias para --todas es atómico.
        var operaciones = CoordinadorOperacionesRemotas()
        precondition(operaciones.reservar(["vpn-1"]))
        precondition(operaciones.estaOcupada("vpn-1"))
        precondition(!operaciones.reservar(["vpn-1", "vpn-2"]))
        precondition(!operaciones.estaOcupada("vpn-2"))
        operaciones.liberar(["vpn-1"])
        precondition(operaciones.reservar(["vpn-1", "vpn-2"]))
        operaciones.liberar(["vpn-1", "vpn-2"])

        // Codificación de ida y vuelta, con fechas.
        let mensaje = Mensaje.resultado(.ok, vpn: "vpn-2", estado: .conectada, motivo: .conectada,
                                        conexiones: [conexiones[1]])
        let decodificado = try Linea.decodificar(Mensaje.self, de: Linea.codificar(mensaje).dropLast())
        precondition(decodificado == mensaje)
        let peticionConID = Peticion(comando: .estado)
        precondition(!(peticionConID.operacion ?? "").isEmpty)
        let peticionAntigua = try Linea.decodificar(Peticion.self,
            de: Data(#"{"version":2,"comando":"estado"}"#.utf8))
        precondition(peticionAntigua.operacion == nil, "clientes de protocolo 2 anteriores siguen siendo válidos")

        // Un estado sin confirmar viaja con valores que un cliente del protocolo 2
        // ya conoce: motivo `estado_no_confirmado` y la conexión como `error`.
        let noConfirmado = Mensaje.resultado(.error, vpn: "vpn-2", motivo: .estadoNoConfirmado,
            titulo: "No se pudo comprobar el estado de «Prepa · Sedes»",
            conexiones: [ConexionInfo(id: "vpn-2", nombre: "Prepa · Sedes", estado: .error,
                                      error: "Estado sin comprobar", permitida: true, codigoPorCorreo: true)])
        let lineaNoConfirmada = try Linea.codificar(noConfirmado)
        let textoNoConfirmado = String(decoding: lineaNoConfirmada, as: UTF8.self)
        precondition(textoNoConfirmado.contains(#""motivo":"estado_no_confirmado""#)
                     && textoNoConfirmado.contains(#""estado":"error""#) && !textoNoConfirmado.contains("conectada"),
                     "una consulta fallida no informa una VPN como conectada")
        let decodificadoNoConfirmado = try Linea.decodificar(Mensaje.self, de: lineaNoConfirmada.dropLast())
        precondition(decodificadoNoConfirmado == noConfirmado)
        let respuestaAntigua = try Linea.decodificar(Mensaje.self, de: Data(
            #"{"tipo":"resultado","salida":1,"motivo":"estado_no_confirmado","conexiones":[{"id":"a","nombre":"A","estado":"error","error":"Estado sin comprobar","permitida":true,"codigoPorCorreo":false}]}"#.utf8))
        precondition(respuestaAntigua.motivo == .estadoNoConfirmado && respuestaAntigua.salida == .error)
        // Un valor desconocido rompería a esos clientes: por eso no se añade.
        precondition((try? Linea.decodificar(ConexionInfo.self, de: Data(
            #"{"id":"a","nombre":"A","estado":"sin_comprobar","permitida":true,"codigoPorCorreo":false}"#.utf8))) == nil)
        precondition(CodigoSalida.paraDiagnostico([
            Comprobacion(nombre: "A", ok: true, detalle: "Bien"),
        ]) == .ok)
        precondition(CodigoSalida.paraDiagnostico([
            Comprobacion(nombre: "A", ok: true, detalle: "Bien"),
            Comprobacion(nombre: "B", ok: false, detalle: "Pendiente"),
        ]) == .requierePersona, "un diagnóstico incompleto no puede salir con cero")

        let homeRegistrado = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) }
        precondition(RutaControl.homeUsuarioActual == homeRegistrado,
                     "el CLI no debe heredar un HOME aislado del agente")

        // Una confirmación tardía no puede iniciar una operación después de
        // que el comando haya cerrado el socket.
        var par = [Int32](repeating: -1, count: 2)
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &par) == 0)
        let emisor = Emisor(fd: par[0])
        precondition(emisor.clienteConectado())
        close(par[1])
        precondition(!emisor.clienteConectado())
        close(par[0])

        // Servidor real en un socket temporal.
        let carpeta = NSTemporaryDirectory() + "nvx-\(getpid())"
        let ruta = carpeta + "/control.sock"
        defer { try? FileManager.default.removeItem(atPath: carpeta) }
        let servidor = ServidorSocket(ruta: ruta, autorizarCliente: { !$0.ejecutable.isEmpty }) { peticion, cliente, emisor in
            switch peticion.comando {
            case .estado:
                return .resultado(.ok, conexiones: conexiones)
            case .conectar:
                emisor.enviar(.evento(.estado, vpn: peticion.vpn, titulo: "Conectando…"))
                emisor.enviar(.evento(.codigoRequerido, vpn: peticion.vpn))
                return .resultado(.ok, vpn: peticion.vpn, estado: .conectada, motivo: .conectada,
                                  detalle: cliente.origen)
            case .diagnostico:
                if peticion.profundo == true {
                    return .resultado(.ok, detalle: String(cliente.pid))
                }
                try? await Task.sleep(for: .milliseconds(300))
                return .resultado(.ok)
            default:
                return .resultado(.uso)
            }
        }
        try servidor.iniciar()
        var atributos = stat()
        precondition(stat(ruta, &atributos) == 0)
        precondition(atributos.st_mode & 0o777 == 0o600, "el socket debe ser privado")
        precondition(ClienteControl.hayServidor(ruta: ruta))
        precondition(ClienteControl.disponibilidad(ruta: ruta) == .abierta)

        // Conectarse antes de escribir es válido: la escucha no bloqueante
        // no debe convertir la lectura del cliente en una lectura prematura.
        let demorado = socket(AF_UNIX, SOCK_STREAM, 0)
        precondition(demorado >= 0)
        var direccion = sockaddr_un()
        direccion.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &direccion.sun_path) { destino in
            destino.copyBytes(from: ruta.utf8)
        }
        let enlazado = withUnsafePointer(to: &direccion) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(demorado, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        precondition(enlazado == 0)
        var limiteLectura = timeval(tv_sec: 2, tv_usec: 0)
        precondition(setsockopt(demorado, SOL_SOCKET, SO_RCVTIMEO, &limiteLectura,
                               socklen_t(MemoryLayout<timeval>.size)) == 0)
        let canal = FileHandle(fileDescriptor: demorado, closeOnDealloc: true)
        try await Task.sleep(for: .milliseconds(50))
        try canal.write(contentsOf: Linea.codificar(Peticion(comando: .estado)))
        var respuestaDemorada = Data()
        while respuestaDemorada.last != 0x0A, respuestaDemorada.count < 16_384 {
            guard let byte = try canal.read(upToCount: 1), !byte.isEmpty else { break }
            respuestaDemorada.append(byte)
        }
        let mensajeDemorado = try Linea.decodificar(Mensaje.self, de: respuestaDemorada.dropLast())
        precondition(mensajeDemorado.ok)
        try canal.close()

        // La autorización real ocurre entre procesos. LOCAL_PEERPID puede
        // entregar cero aun cuando getsockopt informa éxito; el audit token
        // debe conservar un PID verificable para resolver el binario cliente.
        let procesoCliente = Process()
        let salidaCliente = Pipe()
        procesoCliente.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        procesoCliente.arguments = ["--cliente", ruta]
        procesoCliente.environment = entornoHijo()
        procesoCliente.standardOutput = salidaCliente
        procesoCliente.standardError = salidaCliente
        try procesoCliente.run()
        procesoCliente.waitUntilExit()
        let textoPID = String(decoding: salidaCliente.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(procesoCliente.terminationStatus == 0, "el cliente separado debe recibir respuesta")
        precondition(Int32(textoPID) == procesoCliente.processIdentifier,
                     "el servidor debe identificar el PID real del cliente: \(textoPID)")

        // Un sandbox sin red, como el de Codex, no se confunde con una Nuvex cerrada.
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/sandbox-exec") {
            let aislado = Process()
            aislado.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            aislado.arguments = ["-p", "(version 1)(allow default)(deny network*)",
                                 CommandLine.arguments[0], "--sondear", ruta]
            aislado.environment = entornoHijo()
            let salida = Pipe()
            aislado.standardOutput = salida
            try aislado.run()
            aislado.waitUntilExit()
            let visto = String(decoding: salida.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            precondition(visto == "bloqueada", "desde un sandbox se esperaba «bloqueada» y llegó «\(visto)»")
        }

        let segundo = ServidorSocket(ruta: ruta) { _, _, _ in .resultado(.ok) }
        do { try segundo.iniciar(); preconditionFailure("una segunda Nuvex no debe quitarle el socket a la primera") }
        catch ErrorControl.yaEnUso {}

        let estado = try ClienteControl.enviar(Peticion(comando: .estado), ruta: ruta)
        precondition(estado.ok && estado.conexiones?.count == 4)

        var eventos: [EventoControl] = []
        let conectar = try ClienteControl.enviar(Peticion(comando: .conectar, vpn: "vpn-1", esperar: true), ruta: ruta) {
            if let evento = $0.evento { eventos.append(evento) }
        }
        precondition(conectar.ok && conectar.estado == .conectada && conectar.motivo == .conectada)
        precondition(eventos == [.estado, .codigoRequerido])
        precondition(!(conectar.detalle ?? "").isEmpty, "se identifica el origen del cliente")

        let invalida = try ClienteControl.enviar(Peticion(comando: .codigo), ruta: ruta)
        precondition(invalida.salida == .uso)

        do {
            _ = try ClienteControl.enviar(Peticion(comando: .diagnostico), ruta: ruta, limiteRespuesta: 0.05)
            preconditionFailure("el cliente no debe esperar indefinidamente")
        } catch ErrorControl.tiempoAgotado {}
        try? await Task.sleep(for: .milliseconds(350))

        var incompatible = Peticion(comando: .estado)
        incompatible.version = Peticion.versionActual + 1
        let version = try ClienteControl.enviar(incompatible, ruta: ruta)
        precondition(version.salida == .uso && version.titulo == "Versión de protocolo no compatible")

        servidor.detener()
        precondition(!FileManager.default.fileExists(atPath: ruta))
        precondition(!ClienteControl.hayServidor(ruta: ruta))
        precondition(ClienteControl.disponibilidad(ruta: ruta) == .cerrada, "una Nuvex cerrada no es un sandbox")
        do { _ = try ClienteControl.enviar(Peticion(comando: .estado), ruta: ruta); preconditionFailure("sin servidor") }
        catch ErrorControl.sinServidor {}

        // El servidor puede restringirse al cliente oficial antes de atender
        // cualquier comando, aun cuando el proceso pertenezca al mismo usuario.
        let anotaciones = Anotaciones()
        let restringido = ServidorSocket(ruta: ruta, registro: { anotaciones.agregar($0) },
                                         autorizarCliente: { _ in false }) { _, _, _ in
            preconditionFailure("un cliente rechazado no debe llegar al manejador")
        }
        try restringido.iniciar()
        // Comprobar si la app está abierta no es un cliente rechazado: el
        // comando conecta y cierra sin pedir nada.
        for _ in 0..<3 { precondition(ClienteControl.disponibilidad(ruta: ruta) == .abierta) }
        usleep(300_000)
        // Si el servidor lo atiende antes de que cierre, verá su pid y lo
        // anotará con él: lo que no debe aparecer es un rechazo sin cliente.
        precondition(anotaciones.todas.filter { $0.contains("(pid 0)") }.isEmpty,
                     "un sondeo de disponibilidad no se anota como rechazo: \(anotaciones.todas)")
        let previos = anotaciones.todas.filter { $0.contains("no autorizado") }.count
        let rechazado = try ClienteControl.enviar(Peticion(comando: .estado), ruta: ruta)
        precondition(rechazado.salida == .noPermitido)
        let rechazos = anotaciones.todas.filter { $0.contains("no autorizado") }.dropFirst(previos)
        precondition(rechazos.count == 1 && !rechazos.first!.contains("(pid 0)"),
                     "un cliente real rechazado sí se anota, con su pid: \(Array(rechazos))")
        restringido.detener()

        // Un descriptor puede seguir abierto aunque el nodo del socket haya
        // desaparecido. Debe detectarse para que ControlRemoto pueda recrearlo.
        let recuperable = ServidorSocket(ruta: ruta) { _, _, _ in .resultado(.ok) }
        try recuperable.iniciar()
        precondition(recuperable.estaDisponible)
        unlink(ruta)
        precondition(!recuperable.estaDisponible, "un socket sin ruta ya no está disponible para clientes")
        recuperable.detener()

        // Detener no espera a accept ni deja un cierre tardío sobre un nuevo
        // descriptor cuando se recupera el servicio de inmediato.
        let reiniciable = ServidorSocket(ruta: ruta) { _, _, _ in .resultado(.ok) }
        for _ in 0..<20 {
            try reiniciable.iniciar()
            let respuesta = try ClienteControl.enviar(Peticion(comando: .estado), ruta: ruta)
            precondition(respuesta.ok)
            let inicioCierre = ContinuousClock.now
            reiniciable.detener()
            precondition(inicioCierre.duration(to: .now) < .seconds(1), "el cierre no debe bloquear")
            precondition(!FileManager.default.fileExists(atPath: ruta))
        }

        print("Control: comprobaciones superadas")
    }
}

/// Anotaciones del servidor, recogidas desde sus colas.
final class Anotaciones: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var lista: [String] = []
    func agregar(_ texto: String) { cerrojo.lock(); lista.append(texto); cerrojo.unlock() }
    var todas: [String] { cerrojo.lock(); defer { cerrojo.unlock() }; return lista }
}
