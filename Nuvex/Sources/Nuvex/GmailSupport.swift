import Foundation

/// Parte de texto de un mensaje de Gmail. Gmail puede incluir el contenido en
/// `data` o dejarlo en un recurso separado identificado por `attachmentId`.
struct ParteTextoGmail: Equatable {
    enum Formato: Equatable {
        case plano
        case html
    }

    let formato: Formato
    let datos: String?
    let adjuntoID: String?
    let tamano: Int
}

/// Mensaje que debe inspeccionarse y el límite temporal que todavía necesita
/// validarse localmente. Los resultados de la consulta exacta ya fueron
/// filtrados por Gmail; el fallback sin consulta sí requiere ese límite.
struct CandidatoMensajeGmail: Equatable {
    let id: String
    let desdeMinima: Date?
}

/// Estado local de una espera de OTP. Gmail puede listar un mensaje nuevo
/// antes de que todas sus partes MIME estén disponibles. En ese caso se vuelve
/// a leer de forma acotada: al menos unas pocas veces y durante unos segundos,
/// sea cual sea el ritmo de consulta. Los mensajes definitivamente descartados
/// y los ya usados se excluyen desde el primer momento.
struct RegistroInspeccionGmail {
    static let maximoLecturasSinCodigo = 3
    /// Margen mínimo desde la primera lectura antes de dejar de releer: con
    /// consultas cada segundo, tres lecturas no bastarían para que Gmail
    /// termine de propagar el mensaje.
    /// Se mide con un reloj monotónico: un ajuste de la hora del sistema no
    /// acorta ni alarga el margen.
    static let margenSinCodigo: Duration = .seconds(10)

    private var lecturasSinCodigo: [String: Int] = [:]
    private var primeraLectura: [String: ContinuousClock.Instant] = [:]
    private var descartados: Set<String> = []

    mutating func registrarSinCodigo(_ ids: Set<String>, ahora: ContinuousClock.Instant = .now) {
        for id in ids {
            lecturasSinCodigo[id, default: 0] += 1
            if primeraLectura[id] == nil { primeraLectura[id] = ahora }
        }
    }

    mutating func descartar(_ ids: Set<String>) {
        descartados.formUnion(ids)
    }

    func excluidos(usados: Set<String>, ahora: ContinuousClock.Instant = .now) -> Set<String> {
        usados
            .union(descartados)
            .union(lecturasSinCodigo.compactMap { id, lecturas in
                let desde = (primeraLectura[id] ?? ahora).duration(to: ahora)
                return lecturas >= Self.maximoLecturasSinCodigo && desde >= Self.margenSinCodigo ? id : nil
            })
    }

    func lecturas(de id: String) -> Int { lecturasSinCodigo[id, default: 0] }
}

/// Lógica pura del lector de Gmail, separada de la red para poder probar los
/// árboles MIME y la política de reintentos sin una cuenta real.
enum SoporteGmail {
    /// Un correo OTP legítimo es pequeño. El límite evita descargar o procesar
    /// adjuntos inesperados como si fueran el cuerpo del mensaje.
    static let maximoBytesTexto = 256 * 1_024

    /// Combina la consulta exacta con el respaldo de mensajes recientes sin
    /// perder el origen de cada ID. Esto evita volver a descartar por una
    /// marca temporal distinta un mensaje que Gmail ya aceptó con `after:`.
    static func candidatos(filtrados: [String], recientes: [String],
                           excluidos: Set<String>, desdeMinimaRecientes: Date) -> [CandidatoMensajeGmail] {
        var vistos = excluidos
        var resultado: [CandidatoMensajeGmail] = []
        for id in filtrados where vistos.insert(id).inserted {
            resultado.append(CandidatoMensajeGmail(id: id, desdeMinima: nil))
        }
        for id in recientes where vistos.insert(id).inserted {
            resultado.append(CandidatoMensajeGmail(id: id, desdeMinima: desdeMinimaRecientes))
        }
        return resultado
    }

    /// Repite localmente las restricciones de la consulta de Gmail. El
    /// fallback sin `q` nunca procesa el cuerpo de mensajes ajenos al perfil.
    static func coincide(remitenteCabecera: String, asuntoCabecera: String,
                         config: ConfigCorreo) -> Bool {
        let remitente: String
        if let inicio = remitenteCabecera.firstIndex(of: "<"),
           let fin = remitenteCabecera.firstIndex(of: ">"), inicio < fin {
            remitente = String(remitenteCabecera[remitenteCabecera.index(after: inicio)..<fin])
        } else {
            remitente = remitenteCabecera.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard remitente.caseInsensitiveCompare(
            config.remitente.trimmingCharacters(in: .whitespacesAndNewlines)
        ) == .orderedSame else { return false }
        let asunto = config.asunto.trimmingCharacters(in: .whitespacesAndNewlines)
        return asunto.isEmpty || asuntoCabecera.range(
            of: asunto, options: [.caseInsensitive, .diacriticInsensitive]
        ) != nil
    }

    static func partesTexto(en carga: [String: Any]) -> [ParteTextoGmail] {
        var resultado: [ParteTextoGmail] = []

        func recorrer(_ parte: [String: Any]) {
            let tipo = (parte["mimeType"] as? String ?? "").lowercased()
            if tipo == "text/plain" || tipo == "text/html" {
                let cuerpo = parte["body"] as? [String: Any] ?? [:]
                let tamano = cuerpo["size"] as? Int ?? 0
                if tamano <= maximoBytesTexto {
                    resultado.append(ParteTextoGmail(
                        formato: tipo == "text/plain" ? .plano : .html,
                        datos: cuerpo["data"] as? String,
                        adjuntoID: cuerpo["attachmentId"] as? String,
                        tamano: tamano
                    ))
                }
            }
            (parte["parts"] as? [[String: Any]])?.forEach(recorrer)
        }

        recorrer(carga)
        return resultado
    }

    static func texto(datosBase64URL: [String], formato: ParteTextoGmail.Formato) -> String {
        var fragmentos: [String] = []
        var bytesAcumulados = 0
        for codificado in datosBase64URL {
            guard codificado.utf8.count <= maximoBytesTexto * 2,
                  let datos = ExtractorCodigo.decodificarBase64URL(codificado),
                  datos.count <= maximoBytesTexto else { continue }
            guard bytesAcumulados + datos.count <= maximoBytesTexto else { break }
            bytesAcumulados += datos.count
            fragmentos.append(String(decoding: datos, as: UTF8.self))
        }
        let texto = fragmentos.joined(separator: "\n")
        return formato == .html ? ExtractorCodigo.textoDesdeHTML(texto) : texto
    }

    /// Conserva la prioridad del texto plano, pero permite probar la variante
    /// HTML cuando el cuerpo plano existe y no contiene ningún código.
    static func extraerCodigo(asunto: String, cuerpo: String, patron: String) -> String? {
        ExtractorCodigo.extraer(de: asunto + "\n" + cuerpo, patron: patron)
    }

    /// A partir de cuándo el correo «tarda más de lo habitual»: el doble de lo
    /// que suele tardar, nunca antes de 15 s para no avisar por un sondeo lento.
    static func umbralTardanza(habitual: Int) -> TimeInterval {
        max(TimeInterval(habitual) * 2, 15)
    }

    /// Hasta cuándo se consulta cada segundo: casi todos los códigos llegan
    /// en ese margen.
    static let sondeoAgil: TimeInterval = 20

    /// Sondeo normal cuando Gmail respondió correctamente pero el mensaje aún
    /// no llega. Cada segundo mientras suele llegar el código: un sondeo cuesta
    /// dos listas y, con las cabeceras recordadas, casi nada más. Después
    /// reduce consultas conforme pasa el tiempo.
    static func pausaSinCorreo(segundosTranscurridos: TimeInterval) -> TimeInterval {
        segundosTranscurridos < sondeoAgil ? 1 : segundosTranscurridos < 30 ? 3
            : segundosTranscurridos < 90 ? 5 : 8
    }

    /// Backoff exponencial truncado con jitter para fallos transitorios. Un
    /// `Retry-After` válido siempre se respeta; el llamador lo acota al tiempo
    /// que todavía queda en la operación.
    static func pausaTrasError(fallosConsecutivos: Int, problema: ProblemaGmail,
                               retryAfter: TimeInterval? = nil, jitter: TimeInterval) -> TimeInterval {
        if let retryAfter, retryAfter > 0 {
            // El límite total de la operación se aplica al dormir. Acortar aquí
            // la indicación del servidor provocaría una petición prematura.
            return max(1, retryAfter)
        }
        let exponente = min(max(fallosConsecutivos - 1, 0), 5)
        let base = min(30, pow(2, Double(exponente)))
        let minimo: TimeInterval = problema == .limite ? 5 : 1
        return min(30, max(minimo, base) + min(max(jitter, 0), 1))
    }

    /// `Retry-After` admite segundos o una fecha HTTP. La fecha se interpreta
    /// en GMT y las respuestas vencidas piden un reintento inmediato acotado.
    static func retryAfter(_ valor: String?, ahora: Date = Date()) -> TimeInterval? {
        guard let valor = valor?.trimmingCharacters(in: .whitespacesAndNewlines), !valor.isEmpty else { return nil }
        if let segundos = TimeInterval(valor) { return max(0, segundos) }
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.timeZone = TimeZone(secondsFromGMT: 0)
        formato.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formato.date(from: valor).map { max(0, $0.timeIntervalSince(ahora)) }
    }
}

/// Lee únicamente el formato de cliente de escritorio descargado de Google.
/// No interpreta URLs del archivo ni las utiliza como destinos de red.
struct ClienteGoogleImportado: Decodable {
    let id: String
    let secreto: String

    init(from decoder: Decoder) throws {
        struct Escritorio: Decodable {
            let client_id: String
            let client_secret: String
        }
        enum Clave: String, CodingKey { case installed }
        let contenedor = try decoder.container(keyedBy: Clave.self)
        let cliente = try contenedor.decode(Escritorio.self, forKey: .installed)
        let id = cliente.client_id.trimmingCharacters(in: .whitespacesAndNewlines)
        let secreto = cliente.client_secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.hasSuffix(".apps.googleusercontent.com"), !secreto.isEmpty,
              id.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }),
              secreto.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "El archivo no contiene un cliente de escritorio válido."))
        }
        self.id = id
        self.secreto = secreto
    }
}

/// Decide si un código hallado en Gmail pertenece sin duda al intento que lo
/// espera. Ante cualquier duda no se envía solo: la persona lo escribe.
enum AtribucionCodigo {
    enum Motivo: Equatable, Sendable {
        /// Llegaron códigos distintos durante este intento.
        case variosCodigos
        /// Otra conexión espera un código del mismo remitente.
        case filtroCompartido
        /// Un intento reciente con el mismo filtro terminó sin usar su correo,
        /// que puede llegar tarde.
        case intentoAnterior

        var mensaje: String {
            switch self {
            case .variosCodigos:
                return "Llegaron varios códigos y no se puede saber cuál es de este intento. Escribe el que corresponda."
            case .filtroCompartido:
                return "Otra conexión espera un código del mismo remitente. Escribe el código de esta conexión."
            case .intentoAnterior:
                return "El correo pudo enviarse para un intento anterior. Escribe el código de este intento."
            }
        }

        var diagnostico: String {
            switch self {
            case .variosCodigos: return "varios_codigos"
            case .filtroCompartido: return "filtro_compartido"
            case .intentoAnterior: return "intento_anterior"
            }
        }
    }

    /// Tiempo durante el que un correo de un intento terminado puede llegar tarde.
    static let ventanaTardia: TimeInterval = 120

    /// Clave del filtro: el remitente. El asunto se compara por inclusión y
    /// puede estar vacío, así que dos conexiones del mismo remitente pueden
    /// aceptar el mismo correo aunque configuren asuntos distintos.
    static func filtro(remitente: String) -> String {
        remitente.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Otros intentos con el mismo filtro que pueden recibir el correo: los
    /// que buscan en Gmail y los que siguen con su solicitud de código abierta,
    /// aunque su búsqueda ya terminara. Un mismo intento cuenta una vez.
    static func otrosIntentos(filtro: String, intento: Date,
                              enBusqueda: [(filtro: String, intento: Date)],
                              abiertas: [(filtro: String, intento: Date)]) -> Int {
        Set((enBusqueda + abiertas).filter { $0.filtro == filtro && $0.intento != intento }.map(\.intento)).count
    }

    /// nil: el código se puede usar. `codigos` son los de los correos aún no
    /// usados que llegaron durante este intento.
    static func ambiguedad(codigos: [String], otrosIntentosEsperando: Int,
                           finIntentoAnterior: Date?, desde: Date) -> Motivo? {
        guard !codigos.isEmpty else { return nil }
        if Set(codigos).count > 1 { return .variosCodigos }
        if otrosIntentosEsperando > 0 { return .filtroCompartido }
        if let fin = finIntentoAnterior, fin > desde.addingTimeInterval(-ventanaTardia) { return .intentoAnterior }
        return nil
    }
}

/// Una edición incompleta no reemplaza un lector que funciona: solo se guarda
/// una configuración válida; mientras tanto se explica qué falta.
enum ValidacionCorreo {
    enum Campo: Hashable { case remitente, patron }

    static func errores(_ config: ConfigCorreo) -> [Campo: String] {
        var errores: [Campo: String] = [:]
        let remitente = config.remitente.trimmingCharacters(in: .whitespacesAndNewlines)
        if remitente.isEmpty {
            errores[.remitente] = "Indica quién envía el código; Nuvex solo busca sus correos."
        } else if remitente.contains(" ") || remitente.split(separator: "@").count != 2
                    || !remitente.split(separator: "@").last!.contains(".") {
            errores[.remitente] = "Escribe la dirección completa del remitente, por ejemplo noreply@empresa.com."
        }
        if !ExtractorCodigo.patronValido(config.patron) {
            errores[.patron] = "La expresión regular no es válida."
        }
        return errores
    }
}

/// Cómo se dice cuándo funcionó la lectura: «hoy», «ayer», «hace 3 días».
enum TextoLectura {
    /// «A», «A y B», «A, B y C».
    static func lista(_ nombres: [String]) -> String {
        guard nombres.count > 1 else { return nombres.first ?? "" }
        return nombres.dropLast().joined(separator: ", ") + " y " + nombres.last!
    }

    static func cuando(_ fecha: Date, ahora: Date = Date(), calendario: Calendar = .current) -> String {
        if calendario.isDate(fecha, inSameDayAs: ahora) { return "hoy" }
        let dias = calendario.dateComponents([.day], from: calendario.startOfDay(for: fecha),
                                             to: calendario.startOfDay(for: ahora)).day ?? 0
        switch dias {
        case ..<0: return "hoy"
        case 1: return "ayer"
        case 2...30: return "hace \(dias) días"
        default:
            return "el " + fecha.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "es")))
        }
    }
}

/// Lo que el lector necesita para descartar mensajes ya usados sin volver a
/// leer los ajustes en cada candidato.
struct ExclusionReservasGmail: Sendable {
    let reservas: ReservasGmail?
    let cuenta: String

    func contiene(_ mensaje: String) -> Bool {
        reservas?.contiene(cuenta: cuenta, mensaje: mensaje) ?? false
    }
}
