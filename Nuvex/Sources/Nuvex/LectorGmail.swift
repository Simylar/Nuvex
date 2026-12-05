import Foundation

/// Lee de Gmail el código de verificación que envía el servidor VPN. Solo
/// lectura: no marca, mueve ni borra correos. El traslado opcional ocurre tras
/// confirmar el uso del código y el túnel. Nunca registra el código ni el
/// contenido del correo.
enum LectorGmail {
    struct Hallazgo: Equatable {
        let id: String
        let codigo: String
        let remitente: String
        let asunto: String
        let fecha: Date
    }

    /// Correos ya usados en esta sesión: un código no se usa dos veces. Las
    /// reservas guardadas en los ajustes protegen lo mismo tras reiniciar.
    @MainActor private static var usados: Set<String> = []
    /// Esperas en curso por filtro (remitente), para detectar conexiones que
    /// pueden recibir el mismo correo. `intento` es el inicio del intento.
    @MainActor private static var esperando: [UUID: (filtro: String, intento: Date)] = [:]
    /// Intentos recientes por filtro que terminaron sin usar un correo, con su
    /// fin: su código puede llegar tarde y no debe atribuirse a otro intento.
    @MainActor private static var finSinCorreo: [String: [Date: Date]] = [:]
    /// Solicitudes de código abiertas (filtro e inicio del intento), aunque su
    /// búsqueda en Gmail ya terminara: mientras el panel espera, un correo
    /// tardío puede ser suyo. La aporta el modelo a partir de `SolicitudCodigo`.
    @MainActor static var solicitudesAbiertas: () -> [(filtro: String, intento: Date)] = { [] }

    #if DEBUG
    /// Cuenta y red simuladas para las verificaciones: el sondeo real se
    /// ejercita sin Llavero, sin Google y sin tocar la cuenta compartida.
    struct Simulacion: Sendable {
        let sesion: UUID
        /// Cuenta de Google simulada; sin ella, cada sesión es otra cuenta.
        var cuenta: String? = nil
        let responder: @Sendable (URL) async -> (estado: Int, cuerpo: Data, retryAfter: String?)
    }
    @MainActor static var simulacion: Simulacion?
    #endif

    /// Sesión de Google con la que se consulta.
    @MainActor private static var sesionVigente: UUID {
        #if DEBUG
        if let simulacion { return simulacion.sesion }
        #endif
        return CuentaGoogle.shared.idSesion
    }

    /// Cuenta con la que se consulta. Las reservas se asocian a ella y no a la
    /// sesión: reiniciar Nuvex abre otra sesión con la misma cuenta.
    @MainActor private static var cuentaVigente: String {
        #if DEBUG
        if let simulacion { return simulacion.cuenta ?? simulacion.sesion.uuidString }
        #endif
        return CuentaGoogle.shared.correoGuardado ?? ""
    }

    @MainActor private static func exclusionGuardada(cuenta: String) -> ExclusionReservasGmail {
        ExclusionReservasGmail(reservas: Preferencias.shared.ajustes.reservasGmail, cuenta: cuenta)
    }

    /// Guarda la huella del mensaje antes de entregar su código. Si no se
    /// puede guardar, el código se entrega igual: la reserva en memoria evita
    /// repetirlo mientras Nuvex siga abierto.
    @MainActor private static func reservarEnAjustes(_ mensaje: String, cuenta: String) -> Preferencias.ReservaCorreo {
        Preferencias.shared.reservarCorreoGmail(cuenta: cuenta, mensaje: mensaje)
    }

    #if DEBUG
    /// Lo que se pierde al cerrar Nuvex. Las reservas de los ajustes quedan.
    @MainActor static func reiniciarDeMuestra() {
        usados = []
        esperando = [:]
        finSinCorreo = [:]
        cabecerasConocidas = (nil, [:])
    }
    #endif

    private static func tokenVigente() async throws -> String {
        #if DEBUG
        if await MainActor.run(body: { simulacion }) != nil { return "simulado" }
        #endif
        return try await CuentaGoogle.shared.tokenAcceso()
    }

    private enum Decision {
        case reservado(Hallazgo, guardado: Bool)
        case ambiguo(AtribucionCodigo.Motivo)
        case ninguno
    }

    private struct FalloPeticion: Error {
        let problema: ProblemaGmail
        let retryAfter: TimeInterval?
    }

    private struct Busqueda {
        let hallazgos: [Hallazgo]
        /// Mensajes recientes cuyo contenido todavía no expuso un código. Se
        /// releen de forma acotada por si Gmail aún propagaba sus partes MIME.
        let sinCodigo: Set<String>
        /// Mensajes que no pertenecen al intento, separados para que el
        /// diagnóstico pueda explicar el filtro sin registrar sus datos.
        let descartadosCabecera: Set<String>
        let descartadosFecha: Set<String>
        /// Mensajes cuyo código ya se entregó en una sesión anterior de Nuvex.
        let yaReservados: Set<String>

        var descartados: Set<String> { descartadosCabecera.union(descartadosFecha) }
    }

    private enum MotivoDescarte {
        case cabecera
        case fecha
    }

    private enum Lectura {
        case hallazgo(Hallazgo)
        case sinCodigo
        case descartada(MotivoDescarte)
    }

    enum Resultado: Equatable, Sendable {
        case codigo(CodigoRecibido)
        /// Se agotó la espera sin que llegara el correo.
        case sinCorreo
        /// No se pudo consultar Gmail. Si no es definitivo, es el último
        /// problema que hubo antes de agotarse la espera.
        case problema(ProblemaGmail)
        /// Hay un código, pero no se puede atribuir a este intento: se
        /// conserva la entrada manual y no se envía nada.
        case ambiguo(AtribucionCodigo.Motivo)
    }

    /// Espera el correo con el código hasta el límite de la configuración.
    /// `alCambiar` informa de problemas pasajeros (nil cuando se resuelven);
    /// los definitivos terminan la espera al momento.
    static func esperar(_ config: ConfigCorreo, desde: Date,
                        alCambiar: @escaping @MainActor (ProblemaGmail?) -> Void = { _ in }) async -> Resultado {
        let filtro = AtribucionCodigo.filtro(remitente: config.remitente)
        let clave = UUID()
        await MainActor.run { esperando[clave] = (filtro, desde) }
        let resultado = await buscarCodigo(config, desde: desde, filtro: filtro, clave: clave, alCambiar: alCambiar)
        await MainActor.run {
            esperando[clave] = nil
            if case .codigo = resultado { return }
            // Se guarda por intento: reanudar uno no borra el fin de otro, y al
            // reanudar el mismo intento su propio fin no cuenta como anterior.
            let ahora = Date()
            var fines = finSinCorreo[filtro, default: [:]].filter {
                $0.value > ahora.addingTimeInterval(-AtribucionCodigo.ventanaTardia)
            }
            fines[desde] = ahora
            finSinCorreo[filtro] = fines
        }
        return resultado
    }

    private static func buscarCodigo(_ config: ConfigCorreo, desde: Date, filtro: String, clave: UUID,
                                     alCambiar: @escaping @MainActor (ProblemaGmail?) -> Void) async -> Resultado {
        let limite = Date().addingTimeInterval(TimeInterval(max(config.espera, 15)))
        let comienzo = Date()
        let operacion = String(UUID().uuidString.prefix(8)).lowercased()
        var ultimo: ProblemaGmail?
        var fallosConsecutivos = 0
        var inspeccion = RegistroInspeccionGmail()
        while Date() < limite, !Task.isCancelled {
            var pausa = SoporteGmail.pausaSinCorreo(segundosTranscurridos: Date().timeIntervalSince(comienzo))
            do {
                let (sesion, cuenta) = await MainActor.run { (sesionVigente, cuentaVigente) }
                let token = try await tokenVigente()
                let (excluir, guardadas) = await MainActor.run { (usados, exclusionGuardada(cuenta: cuenta)) }
                // Desde el primer sondeo se miran también los correos recién
                // llegados: el índice de búsqueda de Gmail tarda unos segundos
                // en incluirlos y la consulta con filtro aún no los ve.
                let busqueda = try await buscar(config, desde: desde,
                                                excluir: inspeccion.excluidos(usados: excluir),
                                                reservados: guardadas, sesion: sesion, token: token)
                inspeccion.registrarSinCodigo(busqueda.sinCodigo)
                inspeccion.descartar(busqueda.descartados)
                if !busqueda.descartados.isEmpty {
                    Log.escribir("gmail op=\(operacion) estado=mensajes_descartados "
                        + "cabecera=\(busqueda.descartadosCabecera.count) "
                        + "fecha=\(busqueda.descartadosFecha.count)")
                }
                if !busqueda.yaReservados.isEmpty {
                    inspeccion.descartar(busqueda.yaReservados)
                    Log.escribir("gmail op=\(operacion) estado=mensaje_ya_reservado cantidad=\(busqueda.yaReservados.count)")
                }
                if !busqueda.sinCodigo.isEmpty {
                    let mayor = busqueda.sinCodigo.map { inspeccion.lecturas(de: $0) }.max() ?? 0
                    Log.escribir("gmail op=\(operacion) estado=mensaje_sin_codigo "
                        + "cantidad=\(busqueda.sinCodigo.count) "
                        + "lectura=\(mayor)/\(RegistroInspeccionGmail.maximoLecturasSinCodigo)")
                }
                fallosConsecutivos = 0
                if ultimo != nil {
                    ultimo = nil
                    await alCambiar(nil)
                    Log.escribir("gmail op=\(operacion) estado=recuperado")
                }
                // Vigencia, ambigüedad y reserva se deciden en una sola
                // operación del actor principal: dos VPN simultáneas no pueden
                // consumir el mismo correo ni cambiar la decisión entre medias,
                // y una respuesta de una sesión anterior no decide nada.
                let decision = await MainActor.run { () -> Decision in
                    guard !Task.isCancelled, sesionVigente == sesion, cuentaVigente == cuenta else { return .ninguno }
                    // Las reservas se releen aquí: otra instancia pudo guardar
                    // una mientras se descargaba el mensaje.
                    let guardadas = exclusionGuardada(cuenta: cuenta)
                    let disponibles = busqueda.hallazgos.filter { !usados.contains($0.id) && !guardadas.contiene($0.id) }
                    let otros = AtribucionCodigo.otrosIntentos(
                        filtro: filtro, intento: desde,
                        enBusqueda: esperando.filter { $0.key != clave }.map(\.value),
                        abiertas: solicitudesAbiertas())
                    let anterior = finSinCorreo[filtro, default: [:]]
                        .filter { $0.key != desde }.values.max()
                    if let motivo = AtribucionCodigo.ambiguedad(
                        codigos: disponibles.map(\.codigo), otrosIntentosEsperando: otros,
                        finIntentoAnterior: anterior, desde: desde) {
                        return .ambiguo(motivo)
                    }
                    // La reserva guardada es la que decide: otra instancia de
                    // Nuvex pudo usar el mismo correo hace un instante.
                    for hallazgo in disponibles {
                        usados.insert(hallazgo.id)
                        switch reservarEnAjustes(hallazgo.id, cuenta: cuenta) {
                        case .yaReservada:
                            Log.escribir("gmail op=\(operacion) estado=mensaje_ya_reservado cantidad=1")
                        case .reservada:
                            return .reservado(hallazgo, guardado: true)
                        case .noGuardada:
                            return .reservado(hallazgo, guardado: false)
                        }
                    }
                    return .ninguno
                }
                switch decision {
                case .ninguno:
                    break
                case .ambiguo(let motivo):
                    Log.escribir("gmail op=\(operacion) estado=codigo_ambiguo motivo=\(motivo.diagnostico)")
                    return .ambiguo(motivo)
                case .reservado(let hallazgo, let guardado):
                    Log.escribir("gmail op=\(operacion) estado=\(guardado ? "reserva_guardada" : "reserva_no_guardada")")
                    Log.escribir("gmail op=\(operacion) estado=codigo_encontrado segundos=\(Int(Date().timeIntervalSince(comienzo)))")
                    let mensaje = await MainActor.run { () -> MensajeCodigoGmail? in
                        #if DEBUG
                        if simulacion != nil { return nil }
                        #endif
                        CuentaGoogle.shared.registrarLecturaCorrecta(sesion: sesion)
                        return Preferencias.shared.soloLectura == nil && Preferencias.shared.ajustes.enviarCorreoPapelera
                            && CuentaGoogle.shared.idSesion == sesion && CuentaGoogle.shared.puedeModificarCorreo
                            ? MensajeCodigoGmail(id: hallazgo.id, sesion: sesion) : nil
                    }
                    return .codigo(CodigoRecibido(codigo: hallazgo.codigo, remitente: hallazgo.remitente,
                                                  mensaje: mensaje, llegada: hallazgo.fecha))
                }
            } catch {
                if Task.isCancelled { return .sinCorreo }
                let problema = problema(de: error)
                fallosConsecutivos += 1
                let retryAfter = (error as? FalloPeticion)?.retryAfter
                pausa = SoporteGmail.pausaTrasError(
                    fallosConsecutivos: fallosConsecutivos,
                    problema: problema,
                    retryAfter: retryAfter,
                    jitter: Double.random(in: 0...1)
                )
                // Registra los cambios de clase y algunos hitos, no cada
                // sondeo fallido. Nunca incluye token, asunto ni correo.
                if problema != ultimo || [1, 2, 4, 8].contains(fallosConsecutivos) {
                    Log.escribir("gmail op=\(operacion) estado=fallo tipo=\(problema.codigoDiagnostico) intento=\(fallosConsecutivos) reintento_s=\(Int(pausa.rounded(.up)))")
                }
                if problema.definitivo { return .problema(problema) }
                if problema != ultimo {
                    ultimo = problema
                    await alCambiar(problema)
                }
            }
            let restante = limite.timeIntervalSinceNow
            guard restante > 0 else { break }
            do {
                try await Task.sleep(for: .seconds(min(pausa, restante)))
            } catch {
                return .sinCorreo
            }
        }
        Log.escribir("gmail op=\(operacion) estado=agotado segundos=\(Int(Date().timeIntervalSince(comienzo)))")
        return ultimo.map(Resultado.problema) ?? .sinCorreo
    }

    /// Traduce cualquier error de la cuenta o de la API a un problema explicable.
    static func problema(de error: Error) -> ProblemaGmail {
        if let fallo = error as? FalloPeticion { return fallo.problema }
        if let problema = ProblemaGmail.clasificar(error) { return problema }
        switch error {
        case ErrorGoogle.caducada: return .sesionCaducada
        case ErrorGoogle.sinSesion, ErrorGoogle.sinCliente: return .sinCuenta
        case ErrorGoogle.respuesta(let detalle):
            // «Google rechazó la petición (invalid_client). …»
            if let inicio = detalle.firstIndex(of: "("), let fin = detalle.firstIndex(of: ")"), inicio < fin {
                return ProblemaGmail.clasificarToken(String(detalle[detalle.index(after: inicio)..<fin]))
            }
            return .servidor(0)
        default:
            return .servidor(0)
        }
    }

    /// El correo más reciente que cumple la configuración (últimos 7 días),
    /// para comprobarla desde Ajustes.
    static func probar(_ config: ConfigCorreo) async throws -> Hallazgo? {
        let token = try await CuentaGoogle.shared.tokenAcceso()
        var consulta = "from:(\(config.remitente.trimmingCharacters(in: .whitespaces))) newer_than:7d"
        let asunto = config.asunto.trimmingCharacters(in: .whitespaces)
        if !asunto.isEmpty { consulta += " subject:(\(asunto))" }
        var hallazgos: [Hallazgo] = []
        for id in try await listar(consulta, token: token) {
            if case .hallazgo(let hallazgo) = try await leer(
                id, config: config, desdeMinima: nil, token: token
            ) { hallazgos.append(hallazgo) }
        }
        return hallazgos.max { $0.fecha < $1.fecha }
    }

    /// Peticiones de cabeceras simultáneas. Gmail limita las peticiones
    /// concurrentes por cuenta y responde 429 si se pasan; el lote pequeño
    /// mantiene la consulta rápida sin provocar ese freno.
    static let cabecerasPorLote = 5

    /// Cabeceras ya consultadas en la sesión de Google vigente. Un mensaje de
    /// Gmail no cambia de remitente, asunto ni fecha: no se vuelven a pedir en
    /// cada sondeo ni en cada conexión. Se olvidan al cambiar de cuenta.
    @MainActor private static var cabecerasConocidas: (sesion: UUID?, valores: [String: CabecerasGmail]) = (nil, [:])

    @MainActor private static func cabecerasGuardadas(sesion: UUID) -> [String: CabecerasGmail] {
        cabecerasConocidas.sesion == sesion ? cabecerasConocidas.valores : [:]
    }

    @MainActor private static func guardarCabeceras(_ nuevas: [String: CabecerasGmail], sesion: UUID) {
        if cabecerasConocidas.sesion != sesion || cabecerasConocidas.valores.count > 500 {
            cabecerasConocidas = (sesion, [:])
        }
        cabecerasConocidas.valores.merge(nuevas) { _, nueva in nueva }
    }

    private static func buscar(_ config: ConfigCorreo, desde: Date, excluir: Set<String>,
                               reservados: ExclusionReservasGmail,
                               sesion: UUID, token: String) async throws -> Busqueda {
        let consulta = ExtractorCodigo.consultaGmail(remitente: config.remitente, asunto: config.asunto, desde: desde)
        var hallazgos: [Hallazgo] = []
        var sinCodigo: Set<String> = []
        var descartadosCabecera: Set<String> = []
        var descartadosFecha: Set<String> = []
        async let filtradosPendientes = listar(consulta, token: token)
        async let recientesPendientes = listar(nil, maximo: 25, token: token)
        let (filtrados, recientes) = try await (filtradosPendientes, recientesPendientes)
        // Lo ya usado se descarta antes de pedir cabeceras o contenido.
        let yaReservados = Set((filtrados + recientes).filter { !excluir.contains($0) && reservados.contiene($0) })
        let candidatos = SoporteGmail.candidatos(
            filtrados: filtrados, recientes: recientes, excluidos: excluir.union(yaReservados),
            desdeMinimaRecientes: desde.addingTimeInterval(-30)
        )
        let adicionales = candidatos.filter { $0.desdeMinima != nil }
        func procesar(_ lista: [CandidatoMensajeGmail], _ cabeceras: [String: CabecerasGmail?]) async throws {
            for candidato in lista {
                if candidato.desdeMinima != nil, cabeceras[candidato.id] == nil {
                    // Detrás de un correo anterior al intento: no se revisa
                    // ahora, pero tampoco se excluye; si la búsqueda lo
                    // indexa, se lee.
                    continue
                }
                if case .some(.none) = cabeceras[candidato.id] { descartadosCabecera.insert(candidato.id); continue }
                if let desdeMinima = candidato.desdeMinima, let cabecera = cabeceras[candidato.id] ?? nil {
                    guard SoporteGmail.coincide(remitenteCabecera: cabecera.remitente, asuntoCabecera: cabecera.asunto,
                                                config: config) else {
                        descartadosCabecera.insert(candidato.id); continue
                    }
                    guard cabecera.fecha >= desdeMinima else { descartadosFecha.insert(candidato.id); continue }
                }
                let lectura: Lectura
                do {
                    lectura = try await leer(candidato.id, config: config, desdeMinima: candidato.desdeMinima, token: token)
                } catch where desaparecido(error) {
                    descartadosCabecera.insert(candidato.id); continue
                }
                switch lectura {
                case .hallazgo(let hallazgo):
                    hallazgos.append(hallazgo)
                case .sinCodigo:
                    sinCodigo.insert(candidato.id)
                case .descartada(.cabecera):
                    descartadosCabecera.insert(candidato.id)
                case .descartada(.fecha):
                    descartadosFecha.insert(candidato.id)
                }
            }
        }
        let recorrido = try await cabecerasRecientes(orden: recientes, candidatos: adicionales, hastaElFinal: false,
                                                     sesion: sesion, token: token)
        var consultados = recorrido.consultados
        defer {
            if !adicionales.isEmpty {
                Log.escribir("gmail estado=fallback_recientes candidatos=\(adicionales.count) consultados=\(consultados)")
            }
        }
        // Un reciente sin revisar podría llevar otro código: elegir uno sin
        // verlo podría entregar el equivocado. El sondeo se reintenta entero.
        if let fallo = recorrido.fallo { throw fallo }
        try await procesar(candidatos, recorrido.cabeceras)
        // Antes de entregar un código se revisan también los recientes que
        // quedaron para el sondeo siguiente: si Gmail no listara en orden,
        // uno podría traer otro código y la atribución sería ambigua. Con las
        // cabeceras ya conocidas, casi nunca hace falta pedir ninguna.
        let faltan = adicionales.filter { recorrido.cabeceras[$0.id] == nil }
        if !hallazgos.isEmpty, !faltan.isEmpty {
            let resto = try await cabecerasRecientes(orden: recientes, candidatos: faltan, hastaElFinal: true,
                                                     sesion: sesion, token: token)
            consultados += resto.consultados
            if let fallo = resto.fallo { throw fallo }
            try await procesar(faltan, resto.cabeceras)
        }
        return Busqueda(hallazgos: hallazgos.sorted { $0.fecha > $1.fecha },
                        sinCodigo: sinCodigo,
                        descartadosCabecera: descartadosCabecera,
                        descartadosFecha: descartadosFecha,
                        yaReservados: yaReservados)
    }

    private struct RecorridoRecientes {
        /// nil como valor: el mensaje desapareció (404).
        var cabeceras: [String: CabecerasGmail?] = [:]
        var consultados = 0
        /// Fallo pasajero que dejó recientes sin revisar.
        var fallo: Error?
    }

    /// Cabeceras de los recientes que la búsqueda aún no indexa. Usa las ya
    /// conocidas y pide el resto en lotes pequeños. Gmail los lista del más
    /// nuevo al más antiguo: tras un lote con uno anterior al intento, el
    /// resto espera al sondeo siguiente, salvo `hastaElFinal`, que los revisa
    /// todos antes de entregar un código. El orden solo decide qué se pide
    /// antes; nunca descarta un correo sin ver su fecha. Un 404 descarta ese
    /// mensaje; sesión, permiso o cuenta detienen el sondeo; un freno
    /// persistente, la red o el servidor quedan en `fallo`.
    private static func cabecerasRecientes(orden: [String], candidatos: [CandidatoMensajeGmail], hastaElFinal: Bool,
                                           sesion: UUID, token: String) async throws -> RecorridoRecientes {
        var recorrido = RecorridoRecientes()
        guard let desdeMinima = candidatos.compactMap(\.desdeMinima).min() else { return recorrido }
        let pendientes = Set(candidatos.map(\.id))
        let conocidas = await MainActor.run { cabecerasGuardadas(sesion: sesion) }
        // Las conocidas se usan sin pedirlas; las demás se piden en el orden
        // de la lista. Cada sondeo pide al menos un lote: aunque Gmail no
        // listara en orden, ningún reciente queda sin revisar para siempre.
        var porConsultar: [String] = []
        for id in orden where pendientes.contains(id) {
            if let cabecera = conocidas[id] { recorrido.cabeceras[id] = cabecera } else { porConsultar.append(id) }
        }
        func consultar(_ id: String) async -> Result<CabecerasGmail?, Error> {
            do { return .success(try await leerCabeceras(id, token: token)) }
            catch where desaparecido(error) { return .success(nil) }
            catch { return .failure(error) }
        }
        var nuevas: [String: CabecerasGmail] = [:]
        var lotes = porConsultar[...]
        while !lotes.isEmpty {
            let lote = Array(lotes.prefix(cabecerasPorLote))
            lotes = lotes.dropFirst(lote.count)
            recorrido.consultados += lote.count
            var respuestas = await withTaskGroup(of: (String, Result<CabecerasGmail?, Error>).self) { grupo in
                for id in lote { grupo.addTask { (id, await consultar(id)) } }
                var todas: [String: Result<CabecerasGmail?, Error>] = [:]
                for await (id, respuesta) in grupo { todas[id] = respuesta }
                return todas
            }
            // Sesión, permiso o cuenta: se detiene sin reintentar. Un freno
            // por peticiones simultáneas cede en cuanto bajan: se repiten las
            // fallidas una a una, salvo que Gmail pida esperar (Retry-After),
            // que queda para la espera general del sondeo.
            var fallidas: [String] = []
            var pideEsperar = false
            for id in lote {
                guard case .failure(let error) = respuestas[id] else { continue }
                if problema(de: error).definitivo { throw error }
                if (error as? FalloPeticion)?.retryAfter != nil { pideEsperar = true }
                fallidas.append(id)
            }
            if !fallidas.isEmpty, !pideEsperar {
                try await Task.sleep(for: .milliseconds(500))
                for id in fallidas { respuestas[id] = await consultar(id) }
            }
            var hayAnterior = false
            for id in lote {
                switch respuestas[id] {
                case .success(let cabecera):
                    recorrido.cabeceras[id] = cabecera
                    if let cabecera {
                        nuevas[id] = cabecera
                        if cabecera.fecha < desdeMinima { hayAnterior = true }
                    }
                case .failure(let error):
                    if problema(de: error).definitivo { throw error }
                    // Se conserva el que pide esperar más: la espera general
                    // no debe volver antes del plazo más largo de Gmail.
                    func plazo(_ fallo: Error?) -> TimeInterval { (fallo as? FalloPeticion)?.retryAfter ?? -1 }
                    if recorrido.fallo == nil || plazo(error) > plazo(recorrido.fallo) { recorrido.fallo = error }
                case nil:
                    break
                }
            }
            if recorrido.fallo != nil || (hayAnterior && !hastaElFinal) { break }
        }
        if !nuevas.isEmpty {
            let guardar = nuevas
            await MainActor.run { guardarCabeceras(guardar, sesion: sesion) }
        }
        return recorrido
    }

    /// El mensaje ya no existe: otro cliente lo borró o lo movió.
    private static func desaparecido(_ error: Error) -> Bool {
        guard let fallo = error as? FalloPeticion, case .servidor(404) = fallo.problema else { return false }
        return true
    }

    /// Remitente, asunto y fecha de recepción, sin el contenido del correo.
    private struct CabecerasGmail: Sendable {
        let remitente: String
        let asunto: String
        let fecha: Date
    }

    // MARK: API de Gmail

    private static let base = "https://gmail.googleapis.com/gmail/v1/users/me/messages"

    private static func listar(_ consulta: String?, maximo: Int = 10,
                               token: String) async throws -> [String] {
        var url = URLComponents(string: base)!
        var parametros = [URLQueryItem(name: "maxResults", value: String(maximo))]
        if let consulta { parametros.insert(URLQueryItem(name: "q", value: consulta), at: 0) }
        url.queryItems = parametros
        let json = try await pedir(url.url!, token: token)
        return (json["messages"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    private static func leerCabeceras(_ id: String, token: String) async throws -> CabecerasGmail {
        guard let mensaje = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(base)/\(mensaje)?format=metadata&metadataHeaders=From&metadataHeaders=Subject")
        else { return CabecerasGmail(remitente: "", asunto: "", fecha: .distantPast) }
        let json = try await pedir(url, token: token)
        let lista = (json["payload"] as? [String: Any])?["headers"] as? [[String: String]] ?? []
        func valor(_ nombre: String) -> String {
            lista.first { $0["name"]?.lowercased() == nombre }?["value"] ?? ""
        }
        let milisegundos = Double(json["internalDate"] as? String ?? "") ?? 0
        return CabecerasGmail(remitente: valor("from"), asunto: valor("subject"),
                              fecha: Date(timeIntervalSince1970: milisegundos / 1000))
    }

    private static func leer(_ id: String, config: ConfigCorreo,
                             desdeMinima: Date?, token: String) async throws -> Lectura {
        let json = try await pedir(URL(string: "\(base)/\(id)?format=full")!, token: token)
        guard let carga = json["payload"] as? [String: Any] else { return .sinCodigo }
        let cabeceras = Dictionary((carga["headers"] as? [[String: String]] ?? []).compactMap { cabecera -> (String, String)? in
            guard let nombre = cabecera["name"]?.lowercased(), let valor = cabecera["value"] else { return nil }
            return (nombre, valor)
        }, uniquingKeysWith: { primero, _ in primero })
        let asunto = cabeceras["subject"] ?? ""
        let remitente = cabeceras["from"] ?? ""
        let milisegundos = Double(json["internalDate"] as? String ?? "") ?? 0
        let fecha = Date(timeIntervalSince1970: milisegundos / 1000)
        guard SoporteGmail.coincide(remitenteCabecera: remitente, asuntoCabecera: asunto,
                                    config: config) else { return .descartada(.cabecera) }
        guard desdeMinima.map({ fecha >= $0 }) ?? true else { return .descartada(.fecha) }
        var codigo = ExtractorCodigo.extraer(de: asunto, patron: config.patron)
        if codigo == nil {
            for formato in [ParteTextoGmail.Formato.plano, .html] {
                let texto = try await cuerpo(carga, formato: formato, mensajeID: id, token: token)
                if let encontrado = SoporteGmail.extraerCodigo(
                    asunto: asunto, cuerpo: texto, patron: config.patron
                ) {
                    codigo = encontrado
                    break
                }
            }
        }
        guard let codigo else { return .sinCodigo }
        return .hallazgo(Hallazgo(id: id, codigo: codigo, remitente: direccion(remitente),
                                  asunto: asunto, fecha: fecha))
    }

    /// Texto del formato solicitado; si Gmail dejó una parte fuera del
    /// `payload`, se recupera con attachments.get. El llamador prueba HTML solo
    /// cuando ni el asunto ni el texto plano contienen un código válido.
    private static func cuerpo(_ carga: [String: Any], formato: ParteTextoGmail.Formato,
                               mensajeID: String, token: String) async throws -> String {
        let candidatas = SoporteGmail.partesTexto(en: carga).filter { $0.formato == formato }
        var codificadas: [String] = []
        for parte in candidatas {
            if let datos = parte.datos, !datos.isEmpty {
                codificadas.append(datos)
            } else if let adjuntoID = parte.adjuntoID, !adjuntoID.isEmpty,
                      let datos = try await leerAdjunto(adjuntoID, mensajeID: mensajeID, token: token) {
                codificadas.append(datos)
            }
        }
        return SoporteGmail.texto(datosBase64URL: codificadas, formato: formato)
    }

    private static func leerAdjunto(_ adjuntoID: String, mensajeID: String, token: String) async throws -> String? {
        guard let mensaje = mensajeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let adjunto = adjuntoID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(base)/\(mensaje)/attachments/\(adjunto)") else { return nil }
        let json = try await pedir(url, token: token)
        guard (json["size"] as? Int ?? 0) <= SoporteGmail.maximoBytesTexto else { return nil }
        return json["data"] as? String
    }

    /// «Fortinet <noreply@empresa.com>» → «noreply@empresa.com».
    private static func direccion(_ remitente: String) -> String {
        if let inicio = remitente.firstIndex(of: "<"), let fin = remitente.firstIndex(of: ">"), inicio < fin {
            return String(remitente[remitente.index(after: inicio)..<fin])
        }
        return remitente.trimmingCharacters(in: .whitespaces)
    }

    private static func pedir(_ url: URL, token: String) async throws -> [String: Any] {
        #if DEBUG
        if let simulacion = await MainActor.run(body: { simulacion }) {
            try Task.checkCancellation()
            let (estado, cuerpo, retryAfter) = await simulacion.responder(url)
            return try interpretar(estado: estado, datos: cuerpo, retryAfter: retryAfter)
        }
        #endif
        var peticion = URLRequest(url: url, timeoutInterval: 15)
        peticion.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (datos, respuesta) = try await URLSession.shared.data(for: peticion)
        let http = respuesta as? HTTPURLResponse
        if http?.statusCode == 401 {
            // Token de acceso caducado: la próxima consulta lo renueva. Si
            // la sesión entera caducó, la renovación lo dirá.
            await MainActor.run { CuentaGoogle.shared.invalidarAcceso() }
        }
        return try interpretar(estado: http?.statusCode ?? 0, datos: datos,
                               retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
    }

    private static func interpretar(estado: Int, datos: Data, retryAfter: String?) throws -> [String: Any] {
        guard estado == 200 else {
            if estado == 401 { throw FalloPeticion(problema: .servidor(401), retryAfter: nil) }
            throw FalloPeticion(problema: ProblemaGmail.clasificar(estado: estado, cuerpo: datos),
                                retryAfter: SoporteGmail.retryAfter(retryAfter))
        }
        return (try JSONSerialization.jsonObject(with: datos) as? [String: Any]) ?? [:]
    }
}
