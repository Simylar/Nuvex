import AppKit
import NuvexControl

/// Atiende al comando `nuvex` (la Terminal, Claude Code o Codex). Usa los
/// mismos pasos que el panel, aplica los permisos de Ajustes › Automatización
/// y deja constancia en el registro y, si se quiere, en un aviso.
@MainActor
final class ControlRemoto {
    private unowned let modelo: VPNModel
    private var servidor: ServidorSocket?
    private var operaciones = CoordinadorOperacionesRemotas()
    private var generacionServidor: UUID?
    private(set) var disponible = false

    init(modelo: VPNModel) {
        self.modelo = modelo
    }

    func iniciar() {
        guard servidor == nil else { return }
        let generacion = UUID()
        let servidor = ServidorSocket(ruta: RutaControl.socket(home: Paths.userHome),
                                      registro: { Log.escribir($0) },
                                      autorizarCliente: Self.esClienteOficial,
                                      alInterrumpirse: { [weak self] in
                                          Task { @MainActor in self?.recuperarServidor(generacion: generacion) }
                                      }) { [weak self] peticion, cliente, emisor in
            guard let self else { return .resultado(.sinApp, titulo: "Nuvex se está cerrando") }
            return await self.atender(peticion, cliente, emisor)
        }
        do {
            try servidor.iniciar()
            self.servidor = servidor
            generacionServidor = generacion
            disponible = true
        } catch {
            generacionServidor = nil
            disponible = false
            Log.escribir("no se inició el control por Terminal: \(error)")
        }
    }

    func detener() {
        servidor?.detener()
        servidor = nil
        generacionServidor = nil
        disponible = false
    }

    /// El socket normalmente sobrevive al reposo. Si falló al arrancar o dejó
    /// de estar disponible, el despertar ofrece un punto seguro para abrirlo
    /// de nuevo sin crear un segundo servidor.
    func reanudarSiHaceFalta() {
        guard !disponible || servidor?.estaDisponible != true else { return }
        detener()
        iniciar()
    }

    private func recuperarServidor(generacion: UUID) {
        guard generacionServidor == generacion else { return }
        servidor = nil
        generacionServidor = nil
        disponible = false
        Log.escribir("control estado=reinicio_automatico")
        iniciar()
    }

    private var preferencias: AjustesApp { Preferencias.shared.ajustes }

    /// Reloj y espera de las consultas. Las pruebas los sustituyen para
    /// controlar el tiempo y responder como el motor en cada espera.
    var reloj: () -> Date = Date.init
    var dormir: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    nonisolated private static func esClienteOficial(_ cliente: InfoCliente) -> Bool {
        guard !cliente.ejecutable.isEmpty,
              let incluido = Bundle.main.resourceURL?.appendingPathComponent("bin/nuvex") else { return false }
        let ejecutable = URL(fileURLWithPath: cliente.ejecutable).resolvingSymlinksInPath().standardizedFileURL.path
        let esperado = incluido.resolvingSymlinksInPath().standardizedFileURL.path
        return ejecutable == esperado
    }

    // MARK: Peticiones

    private func atender(_ peticion: Peticion, _ cliente: InfoCliente, _ emisor: Emisor) async -> Mensaje {
        let operacion = peticion.operacion.map {
            String($0.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(12))
        }.flatMap { $0.isEmpty ? nil : $0 } ?? "sin-id"
        Log.escribir("control op=\(operacion) origen=\(cliente.origen) comando=\(peticion.comando.rawValue) vpn=\(peticion.vpn == nil ? "no" : "si")")
        await esperarCarga()
        switch peticion.comando {
        case .estado:
            return await estado()
        case .diagnostico:
            let comprobaciones = await diagnostico(profundo: peticion.profundo == true)
            let salida = CodigoSalida.paraDiagnostico(comprobaciones)
            return .resultado(salida, motivo: salida == .ok ? nil : .diagnosticoIncompleto,
                              conexiones: conexiones().map(Self.redactada), comprobaciones: comprobaciones)
        case .conectar:
            return await conectar(peticion, cliente, emisor)
        case .desconectar:
            return await desconectar(peticion, cliente, emisor)
        case .codigo:
            return codigo(peticion, cliente)
        }
    }

    /// Si `nuvex` acaba de abrir la app, se espera a que lea la configuración.
    private func esperarCarga() async {
        let limite = Date().addingTimeInterval(8)
        while (!modelo.configuracionCargada || (modelo.vpns.isEmpty && !modelo.profiles.isEmpty)) && Date() < limite {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Pide una consulta nueva del túnel y espera su respuesta, válida o no.
    /// Las decisiones remotas no se toman con el último estado conocido: si la
    /// respuesta no llega a tiempo devuelve false y el estado no se confirma.
    @discardableResult
    private func consultaReciente(limite: TimeInterval = 8) async -> Bool {
        // Solo cuenta una respuesta vigente de una consulta iniciada después
        // de esta petición; las descartadas por un cambio de red no la cumplen.
        let objetivo = modelo.siguienteConsulta
        modelo.refrescar()
        let fin = reloj().addingTimeInterval(limite)
        // Un cambio de red posterior a la respuesta la invalida: se espera a la
        // consulta que ya programó la reconciliación.
        func vigente() -> Bool { modelo.consultaAplicada >= objetivo && !modelo.reconciliando }
        while !vigente() && reloj() < fin {
            await dormir(.milliseconds(100))
        }
        return vigente()
    }

    /// `nuvex estado`: solo con una respuesta vigente posterior a la petición.
    func estado() async -> Mensaje {
        let reciente = await consultaReciente()
        if let noConfirmado = estadoNoConfirmado(vpn: nil, nombre: nil, vencida: !reciente) { return noConfirmado }
        return .resultado(.ok, conexiones: conexiones())
    }

    /// Respuesta de compatibilidad con el protocolo 2: el motivo ya existente
    /// `estado_no_confirmado`, con la última información conocida marcada como error.
    private func estadoNoConfirmado(vpn: String?, nombre: String?, vencida: Bool = false) -> Mensaje? {
        guard modelo.errorConsulta != nil || modelo.reconciliando || vencida else { return nil }
        let ayudante = modelo.motivoSinComprobar == .ayudanteNoResponde
        return .resultado(ayudante ? .requierePersona : .error, vpn: vpn, motivo: .estadoNoConfirmado,
                          titulo: nombre.map { "No se pudo comprobar el estado de «\($0)»" }
                            ?? "No se pudo comprobar el estado de las VPN",
                          detalle: ayudante
                            ? "El ayudante de red no respondió. En la Mac, abre Nuvex y pulsa Preparar…; macOS pedirá autorización."
                            : modelo.errorConsulta == nil
                                ? "El estado del túnel no llegó a tiempo. Vuelve a intentarlo con: nuvex estado"
                                : "Nuvex no pudo consultar el túnel. Vuelve a intentarlo con: nuvex estado",
                          conexiones: conexiones(sinConfirmar: true).filter { vpn == nil || $0.id == vpn })
    }

    // MARK: Conectar

    private func conectar(_ peticion: Peticion, _ cliente: InfoCliente, _ emisor: Emisor) async -> Mensaje {
        let (info, fallo) = resolver(peticion.vpn)
        guard let info else { return fallo! }
        if let rechazo = await permiso(info, cliente, emisor, accion: "conectar") { return rechazo }
        let reciente = await consultaReciente()
        if let noConfirmado = estadoNoConfirmado(vpn: info.id, nombre: info.nombre, vencida: !reciente) { return noConfirmado }
        guard let vpn = modelo.vpns.first(where: { $0.id == info.id }) else {
            return .resultado(.error, vpn: info.id, motivo: .estadoNoConfirmado,
                              titulo: "No se pudo leer el estado de «\(info.nombre)»")
        }
        // Mientras se desconecta, el túnel aún aparece activo: no está «ya
        // conectada», y conectar ahora chocaría con la detención.
        if let enCurso = desconexionEnCurso(vpn) { return enCurso }
        if DecisionRemota.conectar(confirmado: estadoVigente, conectada: vpn.connected) == .yaConectada {
            return .resultado(.ok, vpn: vpn.id, estado: .conectada, motivo: .yaConectada,
                              titulo: "«\(vpn.name)» ya estaba conectada",
                              conexiones: conexiones().filter { $0.id == vpn.id })
        }
        if let impedimento = impedimento(vpn) { return impedimento }
        let ids = Set([vpn.id])
        guard operaciones.reservar(ids) else {
            return .resultado(.error, vpn: vpn.id, estado: .conectando, motivo: .operacionEnCurso,
                              titulo: "Ya hay una operación en curso para «\(vpn.name)»")
        }

        emisor.enviar(.evento(.estado, vpn: vpn.id, titulo: "Conectando «\(vpn.name)»…"))
        guard emisor.clienteConectado() else {
            operaciones.liberar(ids)
            return .resultado(.tiempoAgotado, vpn: vpn.id, motivo: .tiempoAgotado,
                              titulo: "La petición terminó antes de iniciar la conexión")
        }
        modelo.conectar(vpn, desdeAsistente: true)
        if modelo.conexionEnCurso(vpn.id) { modelo.atribuirIntento(vpn.id, origen: cliente.origen) }
        guard modelo.conexionEnCurso(vpn.id) else {
            operaciones.liberar(ids)
            return .resultado(.error, vpn: vpn.id, estado: .desconectada, motivo: .estadoNoConfirmado,
                              titulo: "La conexión no llegó a iniciarse")
        }
        guard peticion.esperar ?? true else {
            liberarCuandoTermine(ids, limite: 600)
            return .resultado(.ok, vpn: vpn.id, estado: .conectando, motivo: .conectando,
                              titulo: "Conectando «\(vpn.name)»")
        }
        var liberarAlSalir = true
        defer { if liberarAlSalir { operaciones.liberar(ids) } }
        let respuesta = await esperarConexion(vpn, segundos: TimeInterval(min(max(peticion.limite ?? 180, 10), 600)),
                                              enviar: emisor.enviar) {
            self.avisar(cliente, accion: "conectar", titulo: "\(cliente.origen) conectó «\(vpn.name)»")
        }
        if respuesta.motivo == .tiempoAgotado && modelo.conexionEnCurso(vpn.id) {
            // El límite solo deja de esperar al cliente; el intento continúa en
            // Nuvex, así que la conexión sigue reservada hasta que realmente acabe.
            liberarAlSalir = false
            liberarCuandoTermine(ids, limite: 600)
        }
        return respuesta
    }

    /// Estado del túnel confirmado por una consulta vigente: sin fallo y sin
    /// un cambio de red o reanudación pendiente de comprobar.
    private var estadoVigente: Bool { modelo.errorConsulta == nil && !modelo.reconciliando }

    /// Espera el resultado de un intento ya iniciado. Solo informa éxito, y
    /// solo avisa, con una observación vigente en el momento de responder.
    func esperarConexion(_ vpn: VPNStatus, segundos: TimeInterval, enviar: (Mensaje) -> Void,
                         alConectar: () -> Void) async -> Mensaje {
        let limite = reloj().addingTimeInterval(segundos)
        var avisoCodigo = false, avisoCorreo = false
        while reloj() < limite {
            await dormir(.milliseconds(300))
            if let solicitud = SolicitudCodigo.abiertas[vpn.id] {
                if !avisoCodigo {
                    avisoCodigo = true
                    let buscando = { if case .buscando = solicitud.estadoCorreo { return true } else { return false } }()
                    enviar(.evento(.codigoRequerido, vpn: vpn.id, titulo: "El servidor pidió un código de verificación",
                                   detalle: buscando
                                     ? "Nuvex lo está buscando en el correo."
                                     : "Pídeselo a la persona y envíalo con: printf '%s' CODIGO | nuvex codigo \"\(vpn.name)\""))
                }
                if case .encontrado(let remitente) = solicitud.estadoCorreo, !avisoCorreo {
                    avisoCorreo = true
                    enviar(.evento(.codigoCorreo, vpn: vpn.id, titulo: "Código recibido por correo de \(remitente)"))
                }
            }
            if let enCurso = desconexionEnCurso(vpn) { return enCurso }
            switch modelo.estado(id: vpn.id) {
            case .conectada where modelo.cancelacionesSinConfirmar.contains(vpn.id):
                // Se pidió cancelar desde la Mac y no se pudo detener: no es un
                // éxito de esta solicitud, aunque el túnel siga activo.
                return .resultado(.error, vpn: vpn.id, estado: .conectada, motivo: .cancelada,
                                  titulo: "Se canceló la conexión desde la Mac, pero la VPN sigue conectada",
                                  detalle: Fallo.cancelacionSinConfirmar.detalle)
            case .conectada where modelo.cancelando.contains(vpn.id) || modelo.canceladas.contains(vpn.id):
                // Una cancelación pedida o confirmada nunca termina en éxito:
                // se espera a que su resultado llegue a la fila.
                continue
            case .conectada where !estadoVigente:
                // Sondeo fallido o red cambiada: no se anuncia éxito con un
                // dato anterior; se espera la consulta nueva.
                continue
            case .conectada:
                alConectar()
                return .resultado(.ok, vpn: vpn.id, estado: .conectada, motivo: .conectada,
                                  titulo: "«\(vpn.name)» está conectada",
                                  conexiones: conexiones().filter { $0.id == vpn.id })
            case .error(let fallo):
                return .resultado(salida(de: fallo), vpn: vpn.id, estado: .error, motivo: motivo(de: fallo),
                                  titulo: fallo.titulo, detalle: fallo.detalle)
            case .desconectada where modelo.canceladas.contains(vpn.id):
                return .resultado(.error, vpn: vpn.id, estado: .desconectada, motivo: .cancelada,
                                  titulo: "Se canceló la conexión desde la Mac")
            case .desconectada where estadoVigente && !modelo.conexionEnCurso(vpn.id)
                && modelo.desconexiones[vpn.id] != nil:
                return .resultado(.error, vpn: vpn.id, estado: .caida, motivo: .desconectada,
                                  titulo: "«\(vpn.name)» se desconectó",
                                  detalle: "El túnel se cerró antes de completar la solicitud. Puedes volver a conectar.",
                                  conexiones: conexiones().filter { $0.id == vpn.id })
            default:
                continue
            }
        }
        // Ya terminó el intento, pero no hubo un resultado concluyente al vencer.
        if !modelo.conexionEnCurso(vpn.id),
           let noConfirmado = estadoNoConfirmado(vpn: vpn.id, nombre: vpn.name, vencida: true) {
            return noConfirmado
        }
        return .resultado(.tiempoAgotado, vpn: vpn.id, estado: .conectando, motivo: .tiempoAgotado,
                          titulo: "«\(vpn.name)» aún no termina de conectar",
                          detalle: SolicitudCodigo.abiertas[vpn.id] != nil
                            ? "Sigue esperando el código de verificación."
                            : "Nuvex sigue intentándolo. Consulta el estado con: nuvex estado")
    }

    /// Lo que impide conectar sin la persona delante.
    /// Una desconexión pedida (en la Mac u otra orden) que aún no termina.
    private func desconexionEnCurso(_ vpn: VPNStatus) -> Mensaje? {
        guard modelo.desconectando.contains(vpn.id) || modelo.desconexionesAtascadas.contains(vpn.id) else { return nil }
        return .resultado(.error, vpn: vpn.id, estado: .conectada, motivo: .operacionEnCurso,
                          titulo: "«\(vpn.name)» se está desconectando",
                          detalle: "Espera a que termine y vuelve a conectar.")
    }

    private func impedimento(_ vpn: VPNStatus) -> Mensaje? {
        if !vpn.enabled {
            return .resultado(.uso, vpn: vpn.id, motivo: .configuracionIncompleta, titulo: "«\(vpn.name)» está oculta",
                              detalle: "Actívala en Ajustes de Nuvex › \(vpn.name) › Mostrar en la barra de menús.")
        }
        if !vpn.configured {
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .configuracionIncompleta,
                              titulo: "A «\(vpn.name)» le falta el servidor o el usuario",
                              detalle: "Complétalos en Ajustes de Nuvex.")
        }
        if modelo.passwordStatuses[vpn.id] == .missing {
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .llaveroNoDisponible,
                              titulo: "Falta la contraseña de «\(vpn.name)»",
                              detalle: "Guárdala en Ajustes de Nuvex.")
        }
        if !modelo.credencialVigente(vpn.id) {
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .llaveroNoDisponible,
                              titulo: "La contraseña guardada de «\(vpn.name)» es de otro servidor",
                              detalle: "Cambió el servidor o el usuario. Escribe la contraseña en Ajustes de Nuvex; no se envía la anterior a otro destino.")
        }
        if !vpn.helperReady {
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .ayudanteNoDisponible,
                              titulo: "El ayudante de red no está vigente",
                              detalle: "En la Mac, revisa Ajustes › Ayudante. Puede faltar instalarlo o haber cambiado la configuración; macOS autoriza su instalación.")
        }
        if SecurityPreferences.needsInitialConfirmation() {
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .confirmacionRequerida,
                              titulo: "Falta la confirmación inicial con Touch ID",
                              detalle: "En la Mac, abre Ajustes › General › Permisos y capacidades o conecta una vez desde el menú de Nuvex.")
        }
        guard let perfil = modelo.profiles.first(where: { $0.id == vpn.id }) else {
            return .resultado(.error, vpn: vpn.id, motivo: .configuracionIncompleta,
                              titulo: "No se pudo comprobar el perfil")
        }
        // La marca de cambio de firma es orientativa. Solo la lectura de la
        // entrada concreta comprueba si esta conexión puede funcionar ahora.
        switch AccesoLlavero.comprobar(servicio: "nuvex.\(perfil.id)", cuenta: perfil.username) {
        case .disponible: break
        case .ausente:
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .llaveroNoDisponible,
                              titulo: "Falta la contraseña guardada", detalle: "Guárdala en Ajustes de Nuvex.")
        case .requiereInteraccion, .cancelado:
            return .resultado(.requierePersona, vpn: vpn.id, motivo: .llaveroNoDisponible,
                              titulo: "El Llavero requiere tu intervención",
                              detalle: "Desbloquea el Llavero y comprueba las contraseñas en Ajustes › General. macOS puede pedir permitir el acceso de Nuvex.")
        case .fallo(let codigo):
            return .resultado(.error, vpn: vpn.id, motivo: .llaveroNoDisponible,
                              titulo: "No se pudo comprobar el Llavero",
                              detalle: "Código \(codigo). Revisa el Llavero en la Mac; este error no demuestra que falte autorización.")
        }
        return nil
    }

    private func salida(de fallo: Fallo) -> CodigoSalida {
        if case .ajustes = fallo.accion { return .requierePersona }
        return .error
    }

    private func motivo(de fallo: Fallo) -> MotivoResultado {
        switch fallo.codigo {
        case .servidorNoResponde: return .servidorNoResponde
        case .servidorNoEncontrado: return .servidorNoEncontrado
        // Sin valores nuevos en el protocolo 2: la verificación incompleta sigue
        // siendo un rechazo de autenticación, pero reintentable (salida error).
        case .autenticacion, .verificacionIncompleta: return .autenticacionRechazada
        case .certificado: return .certificadoNoVerificado
        case .tunelRechazado: return .tunelRechazado
        case .tunelActivo: return .tunelActivo
        case .ayudante: return .ayudanteNoDisponible
        case .cancelada: return .cancelada
        case .agotado: return .tiempoAgotado
        default: return .errorConexion
        }
    }

    // MARK: Desconectar

    private func desconectar(_ peticion: Peticion, _ cliente: InfoCliente, _ emisor: Emisor) async -> Mensaje {
        let reciente = await consultaReciente()
        // Sin una consulta válida no se sabe si el túnel sigue activo: se pide
        // detenerlo igualmente (es seguro) y el resultado exige confirmación.
        let confirmado = reciente && modelo.errorConsulta == nil
        func detener(_ vpn: VPNStatus) -> Bool {
            DecisionRemota.desconectar(confirmado: confirmado, conectada: vpn.connected,
                                       enCurso: modelo.conexionEnCurso(vpn.id)) == .detener
        }
        let objetivo: [VPNStatus]
        if peticion.todas == true {
            objetivo = modelo.vpns.filter { detener($0) && ($0.enabled || $0.connected) }
            for vpn in objetivo {
                guard let info = conexiones().first(where: { $0.id == vpn.id }) else { continue }
                if let rechazo = await permiso(info, cliente, emisor, accion: "desconectar") { return rechazo }
            }
        } else {
            let (info, fallo) = resolver(peticion.vpn)
            guard let info else { return fallo! }
            if let rechazo = await permiso(info, cliente, emisor, accion: "desconectar") { return rechazo }
            objetivo = modelo.vpns.filter { $0.id == info.id && detener($0) }
            // Sin ningún estado conocido de esa conexión no se puede afirmar nada.
            if objetivo.isEmpty, !confirmado,
               let noConfirmado = estadoNoConfirmado(vpn: info.id, nombre: info.nombre, vencida: !reciente) {
                return noConfirmado
            }
            if objetivo.isEmpty {
                return .resultado(.ok, vpn: info.id, estado: .desconectada, motivo: .desconectada,
                                  titulo: "«\(info.nombre)» ya estaba desconectada")
            }
        }
        guard !objetivo.isEmpty else {
            // «No había VPN conectadas» solo se afirma con una consulta válida.
            if !confirmado, let noConfirmado = estadoNoConfirmado(vpn: nil, nombre: nil, vencida: !reciente) {
                return noConfirmado
            }
            return .resultado(.ok, titulo: "No había VPN conectadas")
        }
        let conectando = Set(objetivo.filter { modelo.conexionEnCurso($0.id) }.map(\.id))
        let idsAReservar = Set(objetivo.filter { !conectando.contains($0.id) }.map(\.id))
        if !idsAReservar.isEmpty, !operaciones.reservar(idsAReservar) {
            return .resultado(.error, motivo: .operacionEnCurso,
                              titulo: "Ya hay una operación en curso para una de las conexiones")
        }
        defer { operaciones.liberar(idsAReservar) }
        emisor.enviar(.evento(.estado, titulo: "Desconectando conexiones…"))
        guard emisor.clienteConectado() else {
            return .resultado(.tiempoAgotado, motivo: .tiempoAgotado,
                              titulo: "La petición terminó antes de desconectar")
        }
        objetivo.forEach { vpn in
            if conectando.contains(vpn.id) { modelo.cancelarConexion(vpn.id) }
            else { modelo.desconectar(vpn) }
        }
        let limite = Date().addingTimeInterval(20)
        let ids = Set(objetivo.map(\.id))
        while Date() < limite, ids.contains(where: { id in
            modelo.vpns.first(where: { $0.id == id })?.connected == true || modelo.conexionEnCurso(id)
                || modelo.desconectando.contains(id)
        }) {
            try? await Task.sleep(for: .milliseconds(300))
        }
        let nombres = objetivo.map { "«\($0.name)»" }.joined(separator: ", ")
        if ids.contains(where: modelo.conexionEnCurso) {
            return .resultado(.error, motivo: .errorConexion,
                              titulo: "No se pudo desconectar \(nombres)", detalle: modelo.ultimoError)
        }
        // `vpns` puede seguir mostrando una consulta anterior. Una respuesta
        // nueva del motor es necesaria antes de informar éxito al cliente.
        let consulta = await Task.detached(priority: .userInitiated) {
            try? VPNModel.ejecutar(args: ["list"])
        }.value
        guard let consulta,
              EstadoMotor.confirmaDesconexion(ids, codigo: consulta.codigo, salida: consulta.salida) else {
            return .resultado(.error, motivo: .estadoNoConfirmado,
                              titulo: "No se pudo confirmar la desconexión de \(nombres)",
                              detalle: "El motor no confirmó que todos los túneles estén detenidos. Consulta el estado antes de volver a intentarlo.")
        }
        objetivo.forEach { modelo.registrarAutoria($0.id, .desconecto, origen: cliente.origen) }
        avisar(cliente, accion: "desconectar", titulo: "\(cliente.origen) desconectó \(nombres)")
        return .resultado(.ok, estado: .desconectada, motivo: conectando.isEmpty ? .desconectada : .cancelada,
                          titulo: conectando.isEmpty ? "Desconectada: \(nombres)" : "Cancelada o desconectada: \(nombres)",
                          conexiones: conexiones())
    }

    // MARK: Código

    private func codigo(_ peticion: Peticion, _ cliente: InfoCliente) -> Mensaje {
        let (info, fallo) = resolver(peticion.vpn)
        guard let info else { return fallo! }
        guard preferencias.politicaAsistentes != .noPermitir, info.permitida else {
            return .resultado(.noPermitido, vpn: info.id, motivo: .noPermitido,
                              titulo: "Los asistentes no pueden usar «\(info.nombre)»")
        }
        guard let solicitud = SolicitudCodigo.abiertas[info.id] else {
            return .resultado(.error, vpn: info.id, motivo: .codigoNoEsperado,
                              titulo: "«\(info.nombre)» no está esperando ningún código")
        }
        guard let texto = peticion.codigo, solicitud.recibirExterno(texto) else {
            return .resultado(.uso, vpn: info.id, motivo: .codigoInvalido, titulo: "Falta el código",
                              detalle: "Envía un código imprimible de 4 a 64 caracteres por la entrada estándar: printf '%s' CODIGO | nuvex codigo \"\(info.nombre)\"")
        }
        return .resultado(.ok, vpn: info.id, estado: .conectando, motivo: .conectando,
                          titulo: "Código enviado a «\(info.nombre)»")
    }

    // MARK: Permisos

    private func permiso(_ info: ConexionInfo, _ cliente: InfoCliente, _ emisor: Emisor, accion: String) async -> Mensaje? {
        switch preferencias.decisionParaAsistente(conexion: info.id) {
        case .rechazarGlobal:
            return .resultado(.noPermitido, vpn: info.id, motivo: .noPermitido,
                              titulo: "Nuvex no permite \(accion) desde la Terminal ni los asistentes",
                              detalle: "Se activa en Ajustes de Nuvex › Automatización.")
        case .rechazarConexion:
            return .resultado(.noPermitido, vpn: info.id, motivo: .noPermitido,
                              titulo: "«\(info.nombre)» no está disponible para los asistentes",
                              detalle: "Se cambia en Ajustes de Nuvex › Automatización.")
        case .confirmar:
            emisor.enviar(.evento(.estado, vpn: info.id, titulo: "Esperando confirmación en la Mac"))
            guard emisor.clienteConectado() else {
                return .resultado(.tiempoAgotado, vpn: info.id, motivo: .tiempoAgotado,
                                  titulo: "La petición terminó antes de la confirmación")
            }
            NSApp.activate(ignoringOtherApps: true)
            let alerta = NSAlert()
            alerta.messageText = "\(cliente.origen) quiere \(accion) «\(info.nombre)»"
            alerta.informativeText = "La petición llegó desde la Terminal. Puedes cambiar este permiso en Ajustes de Nuvex › Automatización."
            alerta.addButton(withTitle: accion.prefix(1).uppercased() + accion.dropFirst())
            alerta.addButton(withTitle: "Rechazar")
            guard alerta.runModal() == .alertFirstButtonReturn else {
                return .resultado(.noPermitido, vpn: info.id, motivo: .noPermitido, titulo: "Se rechazó en la Mac")
            }
            emisor.enviar(.evento(.estado, vpn: info.id, titulo: "Confirmado en la Mac"))
            guard emisor.clienteConectado() else {
                return .resultado(.tiempoAgotado, vpn: info.id, motivo: .tiempoAgotado,
                                  titulo: "La petición terminó antes de la confirmación")
            }
            return nil
        case .permitir:
            return nil
        }
    }

    /// `--no-esperar` devuelve el control al cliente, pero conserva la reserva
    /// hasta que la conexión deje de estar arrancando o expire el límite.
    private func liberarCuandoTermine(_ ids: Set<String>, limite: TimeInterval) {
        Task { [weak self] in
            guard let self else { return }
            let fin = Date().addingTimeInterval(limite)
            while Date() < fin, ids.contains(where: { id in
                self.modelo.conexionEnCurso(id) || SolicitudCodigo.abiertas[id] != nil
            }) {
                try? await Task.sleep(for: .milliseconds(300))
            }
            self.operaciones.liberar(ids)
        }
    }

    private func avisar(_ cliente: InfoCliente, accion: String, titulo: String) {
        // El aviso visible puede usar el nombre elegido por la persona; el
        // registro solo conserva metadatos operativos y no nombres de clientes.
        Log.escribir("control origen=\(cliente.origen) estado=accion_completada accion=\(accion)")
        guard preferencias.avisarAccionesAsistentes else { return }
        VPNNotifications.shared.accionAsistente(titulo: titulo, cuerpo: "Abre Nuvex en la barra de menús para ver tus conexiones.")
    }

    // MARK: Estado

    private func resolver(_ consulta: String?) -> (ConexionInfo?, Mensaje?) {
        let lista = conexiones()
        guard let consulta, !consulta.trimmingCharacters(in: .whitespaces).isEmpty else {
            return (nil, .resultado(.uso, motivo: .noEncontrada,
                                    titulo: "Indica qué conexión", detalle: "Conexiones: " + nombres(lista)))
        }
        switch Busqueda.buscar(consulta, en: lista) {
        case .una(let info): return (info, nil)
        case .ninguna:
            return (nil, .resultado(.uso, motivo: .noEncontrada, titulo: "No hay ninguna conexión llamada «\(consulta)»",
                                    detalle: "Conexiones: " + nombres(lista), conexiones: lista))
        case .varias(let opciones):
            return (nil, .resultado(.uso, motivo: .ambigua, titulo: "«\(consulta)» coincide con varias conexiones",
                                    detalle: "Elige una: " + nombres(opciones), conexiones: opciones))
        }
    }

    private func nombres(_ lista: [ConexionInfo]) -> String {
        lista.isEmpty ? "ninguna configurada" : lista.map { "«\($0.nombre)»" }.joined(separator: ", ")
    }

    /// Estado de cada conexión visible según `EstadoEfectivo`, traducido a los
    /// valores del protocolo 2. «Sin comprobar» se comunica como `error` con su
    /// texto, para que los clientes anteriores lo sigan interpretando.
    /// `sinConfirmar`: la respuesta no se pudo confirmar (consulta fallida o
    /// vencida); ninguna conexión se presenta como conectada con datos anteriores.
    func conexiones(sinConfirmar: Bool = false) -> [ConexionInfo] {
        // Con la primera consulta fallida aún no hay estados: se usan los perfiles.
        let visibles: [(id: String, nombre: String, vpn: VPNStatus?)] = modelo.vpns.isEmpty
            ? modelo.profiles.filter(\.enabled).map { ($0.id, $0.name, nil) }
            : modelo.vpns.filter(\.enabled).map { ($0.id, $0.name, $0) }
        return visibles.map { item in
            var estado: EstadoConexionRemota = .desconectada
            var error: String?
            if let vpn = item.vpn {
                let efectivo = modelo.estadoEfectivo(vpn, sinPlazo: true)
                // Una desconexión pendiente no oculta lo que dijo la consulta:
                // si el túnel ya no está, no se informa «conectada».
                let remoto = efectivo == .desconectando && !vpn.connected
                    ? (estado: EstadoConexionRemota.desconectada.rawValue, error: nil) : efectivo.estadoRemoto
                estado = EstadoConexionRemota(rawValue: remoto.estado) ?? .error
                error = remoto.error
            } else if modelo.errorConsulta != nil {
                estado = .error
                error = "Estado sin comprobar"
            }
            if sinConfirmar && estado != .error {
                estado = .error
                error = "Estado sin comprobar"
            }
            let confirmada = estado == .conectada ? item.vpn : nil
            return ConexionInfo(id: item.id, nombre: item.nombre, estado: estado,
                                ip: confirmada.flatMap { $0.ip.isEmpty ? nil : $0.ip }, desde: confirmada?.inicio,
                                error: error,
                                permitida: preferencias.politicaAsistentes != .noPermitir
                                    && !preferencias.bloqueadasParaAsistentes.contains(item.id),
                                codigoPorCorreo: preferencias.correo[item.id] != nil)
        }
    }

    /// Áreas del diagnóstico, en el orden en que se revisan: primero lo que
    /// impide conectar.
    enum AreaDiagnostico: String, CaseIterable {
        case red = "Red", conexiones = "Conexiones", contrasenas = "Contraseñas"
        case automatizacion = "Automatización", app = "App"
    }

    /// Ordena por área, antepone el área al nombre y oculta direcciones,
    /// correos y tokens de los detalles. El protocolo no cambia.
    static func porAreas(_ entradas: [(AreaDiagnostico, Comprobacion)]) -> [Comprobacion] {
        AreaDiagnostico.allCases.flatMap { area in
            entradas.filter { $0.0 == area }.map {
                Comprobacion(nombre: "\(area.rawValue) · \(Redaccion.texto($0.1.nombre))", ok: $0.1.ok,
                             detalle: Redaccion.texto($0.1.detalle))
            }
        }
    }

    /// El diagnóstico se comparte: nombre, error e IP del túnel van redactados.
    static func redactada(_ conexion: ConexionInfo) -> ConexionInfo {
        var copia = conexion
        copia.nombre = Redaccion.texto(conexion.nombre)
        copia.error = conexion.error.map(Redaccion.texto)
        copia.ip = conexion.ip == nil ? nil : "[dirección IP]"
        return copia
    }

    /// Reordena una lista ya etiquetada por área sin alterar el orden interno.
    static func ordenarPorArea(_ lista: [Comprobacion]) -> [Comprobacion] {
        func indice(_ comprobacion: Comprobacion) -> Int {
            AreaDiagnostico.allCases.firstIndex { comprobacion.nombre.hasPrefix($0.rawValue + " · ") }
                ?? AreaDiagnostico.allCases.count
        }
        return lista.enumerated().sorted { (indice($0.element), $0.offset) < (indice($1.element), $1.offset) }.map(\.element)
    }

    func diagnostico() -> [Comprobacion] { entradasDiagnostico().map(\.comprobacion) }

    /// Lo que `impedimento` trata como «El Llavero requiere tu intervención».
    static func pidePermisoContrasena(_ acceso: AccesoLlavero?) -> Bool {
        acceso == .requiereInteraccion || acceso == .cancelado
    }

    /// Si Nuvex puede usar las contraseñas sin pedir nada. Tras actualizar,
    /// macOS pide permiso una vez para su clave; hasta entonces, conectar
    /// desde Terminal o un asistente se detiene con «El Llavero requiere tu
    /// intervención».
    static func permisoContrasenas(requierePermiso: Bool, ilegible: Bool)
        -> (AreaDiagnostico, Comprobacion, ReparacionDiagnostico?) {
        if ilegible {
            return (.contrasenas, Comprobacion(nombre: "Permiso para usar las contraseñas", ok: false,
                                               detalle: "No se puede abrir el archivo de contraseñas; en la Mac, revisa General"), nil)
        }
        if requierePermiso {
            return (.contrasenas, Comprobacion(nombre: "Permiso para usar las contraseñas", ok: false,
                                               detalle: "Pendiente tras actualizar: en la Mac, pulsa Permitir… en General o conecta desde el menú"),
                    .permitirContrasenas)
        }
        return (.contrasenas, Comprobacion(nombre: "Permiso para usar las contraseñas", ok: true,
                                           detalle: "Sin permiso pendiente"), nil)
    }

    /// Comprobaciones locales con la reparación que ofrece la app para cada
    /// fallo. Terminal recibe solo las comprobaciones: el protocolo no cambia.
    func entradasDiagnostico() -> [EntradaDiagnostico] {
        let noResponde = modelo.motivoSinComprobar == .ayudanteNoResponde
        let ayudanteOk = modelo.ayudanteListo == true && modelo.errorConsulta == nil
        let reparacionAyudante: ReparacionDiagnostico? = ayudanteOk || modelo.profiles.isEmpty ? nil
            : noResponde || modelo.ayudanteListo == false ? .prepararAyudante : .comprobarEstado
        let politica = preferencias.politicaAsistentes
        var lista: [(AreaDiagnostico, Comprobacion, ReparacionDiagnostico?)] = [
            (.app, Comprobacion(nombre: "Nuvex", ok: true, detalle: "Versión \(InfoVersion.actual.descripcion)"), nil),
            (.automatizacion, Comprobacion(nombre: "Control remoto", ok: disponible,
                         detalle: disponible ? "Disponible" : "No pudo iniciar; cierra otras copias de Nuvex y vuelve a abrir la app"), nil),
            (.red, Comprobacion(nombre: "Ayudante de red", ok: ayudanteOk,
                         detalle: noResponde
                            ? "No responde; en la Mac, abre Nuvex y pulsa Preparar…"
                            : ayudanteOk ? "Al día"
                            : modelo.ayudanteListo == false ? "Necesita prepararse de nuevo; macOS pedirá autorización"
                            : "Aún no se pudo consultar"), reparacionAyudante),
            // Pedir confirmación o no permitir son decisiones válidas, no fallos.
            (.automatizacion, Comprobacion(nombre: "Permiso para asistentes", ok: true,
                         detalle: ["noPermitir": "No permitido", "preguntar": "Pide confirmación en la Mac",
                                   "permitir": "Conectan sin preguntar"][politica.rawValue] ?? ""), nil),
            (.contrasenas, Comprobacion(nombre: "Confirmación inicial con Touch ID", ok: !SecurityPreferences.needsInitialConfirmation(),
                         detalle: SecurityPreferences.needsInitialConfirmation() ? "Pendiente: autoriza desde General en la Mac" : "Sin confirmación pendiente"),
             SecurityPreferences.needsInitialConfirmation() ? .confirmacionInicial : nil),
            Self.permisoContrasenas(requierePermiso: SaludNuvex.shared.requierePermiso,
                                    ilegible: SaludNuvex.shared.almacenIlegible),
            (.app, Comprobacion(nombre: "Firma de la app", ok: modelo.chequeo?.firmaEstable ?? false,
                         detalle: modelo.chequeo?.firmaEstable == true ? "Estable" : "Identidad estable no comprobada; el Llavero puede preguntar tras actualizar"), nil),
            (.app, Comprobacion(nombre: "Cambio de identidad de la app", ok: modelo.chequeo != nil && modelo.chequeo?.llaveroPendiente == false,
                         detalle: modelo.chequeo?.llaveroPendiente == true
                            ? "Identidad cambiada; comprueba el acceso a cada contraseña en General"
                            : "Sin cambio comprobado; esto no acredita acceso al Llavero"), nil),
        ]
        for vpn in modelo.vpns where vpn.enabled {
            var problemas: [String] = []
            if !vpn.configured { problemas.append("falta servidor o usuario") }
            switch modelo.passwordStatuses[vpn.id] {
            case .missing: problemas.append("falta la contraseña")
            case .error: problemas.append("no se pudo comprobar la entrada del Llavero")
            case .saved: break
            case nil: problemas.append("estado de contraseña desconocido")
            }
            // La misma comprobación sin interacción que hace conectar desde
            // Terminal: una contraseña que aún sigue en el Llavero de 3.x
            // puede pedir permiso aunque el almacén no lo pida.
            if modelo.passwordStatuses[vpn.id] == .saved,
               Self.pidePermisoContrasena(SaludNuvex.shared.accesos[vpn.id]) {
                problemas.append("macOS pide tu permiso para usar su contraseña; conecta una vez desde el menú de Nuvex")
            }
            if modelo.passwordStatuses[vpn.id] == .saved && !modelo.credencialVigente(vpn.id) {
                problemas.append("vuelve a escribir la contraseña en Ajustes: no se confirmó que sea de este servidor")
            }
            let correo = preferencias.correo[vpn.id] != nil ? "código por correo" : "código a mano si lo pide"
            // Excluirla de los asistentes es una decisión: se informa, no falla.
            let excluida = preferencias.bloqueadasParaAsistentes.contains(vpn.id) ? " · no disponible para asistentes" : ""
            lista.append((.conexiones, Comprobacion(nombre: "«\(vpn.name)»", ok: problemas.isEmpty,
                                      detalle: problemas.isEmpty
                                        ? "Configurada localmente · \(correo)\(excluida) · servidor y credenciales no probados"
                                        : problemas.joined(separator: ", ")),
                          problemas.isEmpty ? nil : .abrirConexion(vpn.id)))
        }
        // `porAreas` ordena por área: se ordena antes para conservar la
        // reparación de cada comprobación.
        let ordenada = AreaDiagnostico.allCases.flatMap { area in lista.filter { $0.0 == area } }
        return zip(Self.porAreas(ordenada.map { ($0.0, $0.1) }), ordenada).map {
            EntradaDiagnostico(comprobacion: $0, reparacion: $1.2)
        }
    }

    private func diagnostico(profundo: Bool) async -> [Comprobacion] {
        // Tras actualizar, macOS pide permiso para la clave de las contraseñas
        // y Terminal no puede mostrar ese diálogo: se comprueba al momento.
        await SaludNuvex.shared.refrescarAlmacen()
        await SaludNuvex.shared.refrescarAccesos(modelo)
        var lista = diagnostico()
        guard profundo else { return lista }
        // Lee cada contraseña igual que `conectar` desde Terminal: sin Touch ID
        // ni diálogos de macOS. Si hace falta la persona, se explica, no se pide.
        for vpn in modelo.vpns where vpn.enabled && vpn.configured {
            guard modelo.passwordStatuses[vpn.id] == .saved else { continue }
            do {
                _ = try await VPNModel.leerDelLlavero(id: vpn.id, name: vpn.name, sinInteraccion: true)
                lista += Self.porAreas([(.contrasenas, Comprobacion(nombre: "Lectura del Llavero · «\(vpn.name)»", ok: true,
                                          detalle: "Nuvex pudo leerla; el valor no se mostró ni se guardó"))])
            } catch {
                lista += Self.porAreas([(.contrasenas, Comprobacion(nombre: "Lectura del Llavero · «\(vpn.name)»", ok: false,
                                          detalle: error.localizedDescription))])
            }
        }
        return Self.ordenarPorArea(lista)
    }
}
