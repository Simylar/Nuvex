import Foundation

/// Comprobaciones de la lectura de códigos de correo y del PKCE de OAuth.
@main
struct CorreoChecks {
    @MainActor
    /// Los detalles de diagnóstico se pueden compartir sin direcciones ni secretos.
    static func comprobarRedaccion() {
        let original = "Fallo hacia 10.20.30.40:443 (ruta 172.16.0.0/12) y fe80::1 o 2001:db8:0:0:0:0:0:1; "
            + "cuenta persona@empresa.com, token ya29.abcdefghijklmnopqrstuvwxyz0123456789ABCD en /Users/persona/Library a las 12:30:45"
        let redactado = Redaccion.texto(original)
        for secreto in ["10.20.30.40", "172.16.0.0", "fe80::1", "2001:db8", "persona@empresa.com",
                        "abcdefghijklmnopqrstuvwxyz0123456789ABCD", "/Users/persona"] {
            precondition(!redactado.contains(secreto), secreto)
        }
        precondition(redactado.contains("12:30:45"), "una hora no es una dirección")
        precondition(redactado.contains("[dirección IP]") && redactado.contains("[correo]") && redactado.contains("~/Library"))
        precondition(Redaccion.texto("No se pudo conectar con vpn.empresa.com") == "No se pudo conectar con vpn.empresa.com")
        // IPv6 abreviada, correos con acentos y carpetas con espacios.
        let dificil = Redaccion.texto("rutas 2001:db8:: y 2001:db8::1 y ::1, josé@empresa.com, /Users/Ana Lopez/Library/x")
        for secreto in ["2001", "db8", "::1", "josé", "Ana", "Lopez"] {
            precondition(!dificil.contains(secreto), secreto)
        }
        precondition(dificil.contains("~/Library/x"))
        precondition(Redaccion.texto(NSHomeDirectory() + "/Library") == "~/Library")
        precondition(Redaccion.texto("Área · Ajustes") == "Área · Ajustes")
    }

    /// Configurar Gmail desde una conexión, con un OAuth simulado: la secuencia
    /// de estados de la cuenta decide cuándo volver a la conexión.
    static func comprobarRecorridoGmailPorConexion() {
        typealias R = RetornoGmail
        let a = UUID(), b = UUID()
        // Autorizar el intento del recorrido: vuelve y activa la lectura.
        precondition(R.decidir(.init(intento: a, resultado: .autorizado), intentoDelRecorrido: a) == .volver(activarLectura: true))
        // Cancelar en Google o en Nuvex: vuelve sin activarla.
        precondition(R.decidir(.init(intento: a, resultado: .cancelado), intentoDelRecorrido: a) == .volver(activarLectura: false))
        // Un error se queda en la cuenta para resolverlo.
        precondition(R.decidir(.init(intento: a, resultado: .fallido), intentoDelRecorrido: a) == .quedarse)
        // El intento de otro recorrido, o sin recorrido, no cambia nada.
        precondition(R.decidir(.init(intento: a, resultado: .autorizado), intentoDelRecorrido: b) == .quedarse)
        precondition(R.decidir(.init(intento: a, resultado: .autorizado), intentoDelRecorrido: nil) == .quedarse)

        // Validación antes de guardar: una edición incompleta no rompe el lector.
        typealias V = ValidacionCorreo
        precondition(V.errores(.fortinet).isEmpty, "el formato de FortiToken es válido de serie")
        precondition(V.errores(ConfigCorreo(remitente: "")).keys.contains(.remitente))
        precondition(V.errores(ConfigCorreo(remitente: "noreply@")).keys.contains(.remitente),
                     "una dirección a medio escribir no se guarda")
        precondition(V.errores(ConfigCorreo(remitente: "noreply@empresa")).keys.contains(.remitente))
        precondition(V.errores(ConfigCorreo(remitente: " noreply@empresa.com ")).isEmpty)
        precondition(V.errores(ConfigCorreo(remitente: "noreply@empresa.com", patron: "(")).map(\.key) == [.patron])
        precondition(V.errores(ConfigCorreo(remitente: "noreply@empresa.com", patron: #"Código: (\d{6})"#)).isEmpty)
    }

    /// Un OTP que no se puede atribuir al intento conserva la entrada manual.
    static func comprobarAtribucionCodigo() {
        let desde = Date()
        typealias A = AtribucionCodigo
        precondition(A.ambiguedad(codigos: [], otrosIntentosEsperando: 1, finIntentoAnterior: desde, desde: desde) == nil)
        precondition(A.ambiguedad(codigos: ["123456"], otrosIntentosEsperando: 0, finIntentoAnterior: nil, desde: desde) == nil)
        precondition(A.ambiguedad(codigos: ["123456", "123456"], otrosIntentosEsperando: 0,
                                  finIntentoAnterior: nil, desde: desde) == nil, "el mismo código repetido no es ambiguo")
        precondition(A.ambiguedad(codigos: ["123456", "654321"], otrosIntentosEsperando: 0,
                                  finIntentoAnterior: nil, desde: desde) == .variosCodigos)
        precondition(A.ambiguedad(codigos: ["123456"], otrosIntentosEsperando: 1,
                                  finIntentoAnterior: nil, desde: desde) == .filtroCompartido)
        // Entrega tardía: un intento terminado hace poco sin usar su correo.
        precondition(A.ambiguedad(codigos: ["123456"], otrosIntentosEsperando: 0,
                                  finIntentoAnterior: desde.addingTimeInterval(-30), desde: desde) == .intentoAnterior)
        precondition(A.ambiguedad(codigos: ["123456"], otrosIntentosEsperando: 0,
                                  finIntentoAnterior: desde.addingTimeInterval(-600), desde: desde) == nil)
        // Otra conexión con el mismo filtro terminó mientras esta esperaba.
        precondition(A.ambiguedad(codigos: ["123456"], otrosIntentosEsperando: 0,
                                  finIntentoAnterior: desde.addingTimeInterval(40), desde: desde) == .intentoAnterior)
        precondition(A.filtro(remitente: " NoReply@Empresa.com ") == A.filtro(remitente: "noreply@empresa.com"))
        precondition(A.filtro(remitente: "a@empresa.com") != A.filtro(remitente: "b@empresa.com"))
        // Un asunto vacío acepta los correos de otro asunto del mismo remitente:
        // la clave no los separa.
        let general = ConfigCorreo(remitente: "noreply@empresa.com", asunto: "", espera: 60)
        precondition(SoporteGmail.coincide(remitenteCabecera: "noreply@empresa.com",
                                           asuntoCabecera: "Acceso VPN", config: general))
        // A agotó su búsqueda a los 60 s, pero su panel sigue esperando; B
        // empieza a los 190 s con el mismo remitente. A sigue contando.
        let a = desde, b = desde.addingTimeInterval(190)
        let filtro = A.filtro(remitente: "noreply@empresa.com")
        precondition(A.otrosIntentos(filtro: filtro, intento: b, enBusqueda: [],
                                     abiertas: [(filtro, a), (filtro, b)]) == 1,
                     "una solicitud abierta sin búsqueda activa también comparte el remitente")
        precondition(A.otrosIntentos(filtro: filtro, intento: b, enBusqueda: [(filtro, a)],
                                     abiertas: [(filtro, a)]) == 1, "el mismo intento cuenta una vez")
        precondition(A.otrosIntentos(filtro: filtro, intento: b, enBusqueda: [],
                                     abiertas: [(A.filtro(remitente: "otro@empresa.com"), a), (filtro, b)]) == 0)
        for motivo in [A.Motivo.variosCodigos, .filtroCompartido, .intentoAnterior] {
            precondition(motivo.mensaje.contains("Escribe") && !motivo.diagnostico.contains(" "))
        }
    }

    static func main() async throws {
        try comprobarPreferenciaPapelera()
        try comprobarCodigoObservado()
        try comprobarReservasGmail()
        await comprobarReservasEntreInstancias()
        comprobarUsoCorreo()
        comprobarAtribucionCodigo()
        comprobarRedaccion()
        comprobarRecorridoGmailPorConexion()
        try await comprobarPapeleraHTTP()
        // Importación del archivo de escritorio sin red ni secretos reales.
        let cliente = #"{"installed":{"client_id":"prueba.apps.googleusercontent.com","client_secret":"secreto-ficticio"}}"#
        let importado = try! JSONDecoder().decode(ClienteGoogleImportado.self, from: Data(cliente.utf8))
        precondition(importado.id == "prueba.apps.googleusercontent.com")
        precondition(importado.secreto == "secreto-ficticio")
        for invalido in ["{}", "{", cliente.replacingOccurrences(of: "installed", with: "web"),
                         cliente.replacingOccurrences(of: "secreto-ficticio", with: ""),
                         cliente.replacingOccurrences(of: "prueba.apps.googleusercontent.com", with: "cliente.example"),
                         cliente.replacingOccurrences(of: "secreto-ficticio", with: "secreto\\npartido")] {
            precondition((try? JSONDecoder().decode(ClienteGoogleImportado.self, from: Data(invalido.utf8))) == nil)
        }

        // Formatos habituales de códigos por correo.
        let casos: [(String, String?)] = [
            ("AuthCode: 123456", "123456"),
            // Correo real de FortiToken: el asunto y el cuerpo, con un cero inicial.
            ("AuthCode: 043051\nYour authentication token code is 043051.", "043051"),
            ("Your authentication token code is 043051.", "043051"),
            ("Tu código de verificación es 654321. Caduca en 5 minutos.", "654321"),
            ("Your FortiToken code is: 482913", "482913"),
            ("Su clave temporal: 4821", "4821"),
            ("Token valid for 10 minutes: 112233", "112233"),
            ("Acceso del 2026-10-17 a las 10:31. Use 135790 para continuar.", "135790"),
            ("Pedido 123456 y referencia 654321", nil),
            ("Hola, no hay ningún número aquí.", nil),
        ]
        for (texto, esperado) in casos {
            let obtenido = ExtractorCodigo.extraer(de: texto)
            precondition(obtenido == esperado, "«\(texto)» → \(obtenido ?? "nil"), se esperaba \(esperado ?? "nil")")
        }
        let html = "<html><style>p{color:red}</style><body><p>C&oacute;digo de acceso:</p><p><b>778899</b></p><p>Ref. 2026</p></body></html>"
        let texto = ExtractorCodigo.textoDesdeHTML(html)
        precondition(!texto.contains("<") && !texto.contains("color"))
        precondition(ExtractorCodigo.extraer(de: texto) == "778899")
        precondition(ExtractorCodigo.extraer(de: "PIN 9988, ref 112233", patron: #"PIN (\d+)"#) == "9988")
        precondition(ExtractorCodigo.codigoValido("A9-42"))
        for (entrada, esperado) in [("A9-42", "A9-42"), ("  A9-42  ", "A9-42"),
                                    ("000123", "000123"), ("482 913", "482913"),
                                    ("482-913", "482913"), ("12\n34", "12\n34")] {
            precondition(ExtractorCodigo.normalizar(entrada) == esperado)
        }
        precondition(ExtractorCodigo.extraer(de: "Token: A9-42", patron: #"Token: ([A-Z0-9-]+)"#) == "A9-42")
        precondition(ExtractorCodigo.extraer(de: "Código: 482-913", patron: #"Código: ([0-9-]+)"#) == "482913")
        precondition(!ExtractorCodigo.codigoValido(""))
        precondition(!ExtractorCodigo.codigoValido(String(repeating: "1", count: 65)))
        precondition(!ExtractorCodigo.codigoValido("123\n456"))
        precondition(ExtractorCodigo.extraer(de: String(repeating: "A", count: 65),
                                             patron: #"(A+)"#) == nil)
        precondition(ExtractorCodigo.patronValido(#"codigo (\d{6})"#))
        precondition(!ExtractorCodigo.patronValido("("))
        precondition(ExtractorCodigo.patronValido(""))
        precondition(ExtractorCodigo.enmascarar("482913") == "48••13")
        precondition(ExtractorCodigo.enmascarar("1234") == "••••")

        // La configuración de Fortinet que se propone por defecto encuentra ese correo.
        precondition(ConfigCorreo.fortinet.remitente == "DoNotReply@notification.fortinet.net")
        precondition(ExtractorCodigo.consultaGmail(remitente: ConfigCorreo.fortinet.remitente,
                                                   asunto: ConfigCorreo.fortinet.asunto, desde: Date(timeIntervalSince1970: 100))
                     == "from:(DoNotReply@notification.fortinet.net) after:70 subject:(AuthCode)")

        // Búsqueda de Gmail.
        let desde = Date(timeIntervalSince1970: 1_800_000_000)
        precondition(ExtractorCodigo.consultaGmail(remitente: " noreply@empresa.com ", asunto: "", desde: desde)
                     == "from:(noreply@empresa.com) after:1799999970")
        precondition(ExtractorCodigo.consultaGmail(remitente: "a@b.c", asunto: "AuthCode", desde: desde)
                     .hasSuffix("subject:(AuthCode)"))

        // PKCE: vector de ejemplo del RFC 7636, apéndice B.
        precondition(ExtractorCodigo.desafioPKCE("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                     == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let verificador = ExtractorCodigo.verificadorPKCE()
        precondition(verificador.count == 43 && verificador != ExtractorCodigo.verificadorPKCE())
        precondition(!verificador.contains("+") && !verificador.contains("/") && !verificador.contains("="))

        // Base64 url y correo del id_token.
        let carga = ExtractorCodigo.codificarBase64URL(Data(#"{"email":"samuel@gmail.com","sub":"1"}"#.utf8))
        precondition(ExtractorCodigo.correoDeIDToken("e30.\(carga).firma") == "samuel@gmail.com")
        precondition(ExtractorCodigo.correoDeIDToken("no-es-un-token") == nil)
        precondition(String(decoding: ExtractorCodigo.decodificarBase64URL("SG9sYQ")!, as: UTF8.self) == "Hola")

        // Gmail puede entregar una parte de texto inline o mediante
        // attachmentId, incluso sin que sea un archivo adjunto visible.
        let mime: [String: Any] = [
            "mimeType": "multipart/alternative",
            "parts": [
                ["mimeType": "text/plain", "body": ["attachmentId": "texto-1", "size": 42]],
                ["mimeType": "text/html", "body": ["data": ExtractorCodigo.codificarBase64URL(Data("<b>123456</b>".utf8)), "size": 13]],
                ["mimeType": "image/png", "body": ["attachmentId": "imagen", "size": 2_000]],
            ],
        ]
        let partes = SoporteGmail.partesTexto(en: mime)
        precondition(partes.count == 2)
        precondition(partes[0] == ParteTextoGmail(formato: .plano, datos: nil, adjuntoID: "texto-1", tamano: 42))
        precondition(SoporteGmail.texto(datosBase64URL: [
            ExtractorCodigo.codificarBase64URL(Data("AuthCode: 246810".utf8)),
        ], formato: .plano) == "AuthCode: 246810")
        precondition(SoporteGmail.extraerCodigo(asunto: "AuthCode", cuerpo: "Este cuerpo no incluye cifras",
                                                patron: "") == nil)
        precondition(SoporteGmail.extraerCodigo(asunto: "AuthCode", cuerpo: "<b>975310</b>",
                                                patron: "") == "975310",
                     "si la parte plana no tiene código se debe poder probar la variante HTML")
        let fragmentoGrande = ExtractorCodigo.codificarBase64URL(
            Data(String(repeating: "a", count: SoporteGmail.maximoBytesTexto / 2 + 1).utf8))
        let textoAcotado = SoporteGmail.texto(datosBase64URL: [fragmentoGrande, fragmentoGrande], formato: .plano)
        precondition(textoAcotado.utf8.count <= SoporteGmail.maximoBytesTexto,
                     "el límite se aplica al cuerpo completo, no a cada fragmento por separado")
        let demasiadoGrande: [String: Any] = [
            "mimeType": "text/plain",
            "body": ["attachmentId": "enorme", "size": SoporteGmail.maximoBytesTexto + 1],
        ]
        precondition(SoporteGmail.partesTexto(en: demasiadoGrande).isEmpty)
        let configFortinet = ConfigCorreo.fortinet
        precondition(SoporteGmail.coincide(
            remitenteCabecera: "Fortinet <donotreply@notification.fortinet.net>",
            asuntoCabecera: "AuthCode: acceso", config: configFortinet
        ))
        precondition(!SoporteGmail.coincide(
            remitenteCabecera: "otro@example.com", asuntoCabecera: "AuthCode: acceso",
            config: configFortinet
        ))
        precondition(!SoporteGmail.coincide(
            remitenteCabecera: "DoNotReply@notification.fortinet.net", asuntoCabecera: "Aviso general",
            config: configFortinet
        ))

        // La consulta exacta ya incorpora `after:` y no vuelve a comparar
        // internalDate. Solo los mensajes del fallback sin `q` necesitan el
        // límite local; IDs usados o repetidos quedan fuera desde el inicio.
        let limiteFallback = Date(timeIntervalSince1970: 1_800_000_000)
        let candidatos = SoporteGmail.candidatos(
            filtrados: ["exacto", "usado"],
            recientes: ["exacto", "reciente", "usado"],
            excluidos: ["usado"], desdeMinimaRecientes: limiteFallback
        )
        precondition(candidatos == [
            CandidatoMensajeGmail(id: "exacto", desdeMinima: nil),
            CandidatoMensajeGmail(id: "reciente", desdeMinima: limiteFallback),
        ])

        // Un mensaje nuevo sin código se relee de forma acotada: Gmail puede
        // haber listado su ID antes de terminar de propagar las partes MIME.
        // Con consultas cada segundo, el margen es de tiempo, no solo de
        // lecturas.
        var inspeccion = RegistroInspeccionGmail()
        let primera = ContinuousClock.now
        func tras(_ segundos: Int) -> ContinuousClock.Instant { primera.advanced(by: .seconds(segundos)) }
        precondition(!inspeccion.excluidos(usados: []).contains("nuevo"))
        inspeccion.registrarSinCodigo(["nuevo"], ahora: tras(0))
        inspeccion.registrarSinCodigo(["nuevo"], ahora: tras(1))
        precondition(!inspeccion.excluidos(usados: [], ahora: tras(2)).contains("nuevo"))
        inspeccion.registrarSinCodigo(["nuevo"], ahora: tras(2))
        precondition(!inspeccion.excluidos(usados: [], ahora: tras(3)).contains("nuevo"),
                     "tres lecturas en tres segundos no bastan para que Gmail termine de propagarlo")
        precondition(inspeccion.excluidos(usados: [], ahora: primera.advanced(by: RegistroInspeccionGmail.margenSinCodigo)).contains("nuevo"),
                     "un mensaje sin código no debe releerse indefinidamente")
        var lento = RegistroInspeccionGmail()
        lento.registrarSinCodigo(["nuevo"], ahora: tras(0))
        precondition(!lento.excluidos(usados: [], ahora: tras(60)).contains("nuevo"),
                     "una sola lectura no basta aunque pase el tiempo")
        inspeccion.descartar(["antiguo"])
        precondition(inspeccion.excluidos(usados: []).contains("antiguo"))
        precondition(inspeccion.excluidos(usados: ["usado"]).contains("usado"))

        // Sondeo normal y backoff truncado, con jitter y Retry-After.
        precondition(SoporteGmail.pausaSinCorreo(segundosTranscurridos: 0) == 1)
        precondition(SoporteGmail.pausaSinCorreo(segundosTranscurridos: 19.9) == 1)
        precondition(SoporteGmail.pausaSinCorreo(segundosTranscurridos: 20) == 3)
        precondition(SoporteGmail.pausaSinCorreo(segundosTranscurridos: 45) == 5)
        precondition(SoporteGmail.pausaSinCorreo(segundosTranscurridos: 120) == 8)
        precondition(SoporteGmail.pausaTrasError(fallosConsecutivos: 1, problema: .sinRed, jitter: 0) == 1)
        precondition(SoporteGmail.pausaTrasError(fallosConsecutivos: 4, problema: .sinRed, jitter: 0.5) == 8.5)
        precondition(SoporteGmail.pausaTrasError(fallosConsecutivos: 1, problema: .limite, jitter: 0) == 5)
        precondition(SoporteGmail.pausaTrasError(fallosConsecutivos: 8, problema: .limite, jitter: 1) == 30)
        precondition(SoporteGmail.pausaTrasError(fallosConsecutivos: 1, problema: .sinRed,
                                                retryAfter: 17, jitter: 0) == 17)
        precondition(SoporteGmail.pausaTrasError(fallosConsecutivos: 1, problema: .limite,
                                                retryAfter: 120, jitter: 0) == 120,
                     "Retry-After no se acorta; el límite global se aplica al dormir")
        precondition(SoporteGmail.retryAfter("12") == 12)
        let fechaHTTP = Date(timeIntervalSince1970: 1_800_000_030)
        precondition(SoporteGmail.retryAfter("Fri, 15 Jan 2027 08:00:30 GMT",
                                             ahora: Date(timeIntervalSince1970: 1_800_000_000)) == fechaHTTP.timeIntervalSince1970 - 1_800_000_000)

        // Errores de Gmail: cada uno con su explicación y su salida.
        func cuerpo(_ json: String) -> Data { Data(json.utf8) }
        precondition(ProblemaGmail.clasificar(estado: 403, cuerpo: cuerpo(#"{"error":{"code":403,"message":"Gmail API has not been used in project 123 before or it is disabled.","status":"PERMISSION_DENIED","details":[{"reason":"SERVICE_DISABLED"}]}}"#)) == .apiDesactivada)
        precondition(ProblemaGmail.clasificar(estado: 403, cuerpo: cuerpo(#"{"error":{"code":403,"errors":[{"reason":"accessNotConfigured"}]}}"#)) == .apiDesactivada)
        precondition(ProblemaGmail.clasificar(estado: 403, cuerpo: cuerpo(#"{"error":{"code":403,"message":"Request had insufficient authentication scopes.","status":"PERMISSION_DENIED","details":[{"reason":"ACCESS_TOKEN_SCOPE_INSUFFICIENT"}]}}"#)) == .sinPermiso)
        precondition(ProblemaGmail.clasificar(estado: 429, cuerpo: cuerpo("{}")) == .limite)
        precondition(ProblemaGmail.clasificar(estado: 403, cuerpo: cuerpo(#"{"error":{"errors":[{"reason":"userRateLimitExceeded"}]}}"#)) == .limite)
        precondition(ProblemaGmail.clasificar(estado: 403, cuerpo: cuerpo(#"{"error":{"code":403}}"#)) == .servidor(403),
                     "un 403 sin causa no demuestra que falte el permiso de lectura")
        precondition(ProblemaGmail.llaveroNoDisponible.definitivo)
        precondition(ProblemaGmail.llaveroNoDisponible.accion == .cuentaGoogle)
        precondition(ProblemaGmail.clasificar(estado: 500, cuerpo: cuerpo("no es json")) == .servidor(500))
        precondition(ProblemaGmail.clasificarToken("invalid_grant") == .sesionCaducada)
        precondition(ProblemaGmail.clasificarToken("invalid_client") == .clienteNoValido)
        precondition(ProblemaGmail.clasificar(URLError(.notConnectedToInternet)) == .sinRed)
        precondition(ProblemaGmail.sinRed.codigoDiagnostico == "sin_red")
        precondition(ProblemaGmail.apiDesactivada.definitivo && ProblemaGmail.sesionCaducada.definitivo)
        precondition(!ProblemaGmail.sinRed.definitivo && !ProblemaGmail.limite.definitivo)
        // Los códigos técnicos van al registro, no al texto que lee la persona.
        precondition(ProblemaGmail.servidor(0).detalle.hasPrefix("Google tuvo un problema momentáneo."))
        precondition(!ProblemaGmail.servidor(503).detalle.contains("503"))

        print("Correo: comprobaciones superadas")
    }

    /// La sección del código depende de lo que pidió el servidor al conectar.
    /// Los correos ya usados se reconocen tras reiniciar sin guardar el
    /// mensaje, el código ni la cuenta, y sin crecer sin límite.
    private static func comprobarReservasGmail() throws {
        let ahora = Date()
        var reservas = ReservasGmail.nuevas()
        precondition(reservas.valida && reservas.sal != ReservasGmail.nuevas().sal, "cada instalación tiene su sal")
        reservas.reservar(cuenta: " Persona@Example.invalid", mensaje: "18c0ffee", ahora: ahora)
        precondition(reservas.contiene(cuenta: "persona@example.invalid", mensaje: "18c0ffee", ahora: ahora))
        precondition(!reservas.contiene(cuenta: "otra@example.invalid", mensaje: "18c0ffee", ahora: ahora),
                     "la reserva es de una cuenta")
        precondition(!reservas.contiene(cuenta: "persona@example.invalid", mensaje: "18c0fff0", ahora: ahora))
        var otraSal = reservas
        otraSal.sal = ReservasGmail.nuevas().sal
        precondition(otraSal.huella(cuenta: "a", mensaje: "b") != reservas.huella(cuenta: "a", mensaje: "b"))
        // Reservar dos veces el mismo mensaje no duplica la entrada.
        reservas.reservar(cuenta: "persona@example.invalid", mensaje: "18c0ffee", ahora: ahora)
        precondition(reservas.entradas.count == 1)
        // Caduca y se poda; nunca pasa del máximo, quitando primero las más antiguas.
        let tarde = ahora.addingTimeInterval(ReservasGmail.vigencia)
        precondition(!reservas.contiene(cuenta: "persona@example.invalid", mensaje: "18c0ffee", ahora: tarde))
        reservas.reservar(cuenta: "persona@example.invalid", mensaje: "otro", ahora: tarde)
        precondition(reservas.entradas.count == 1)
        for numero in 0...ReservasGmail.maximo {
            reservas.reservar(cuenta: "persona@example.invalid", mensaje: "m\(numero)", ahora: tarde)
        }
        precondition(reservas.entradas.count == ReservasGmail.maximo)
        precondition(!reservas.contiene(cuenta: "persona@example.invalid", mensaje: "m0", ahora: tarde))
        precondition(reservas.contiene(cuenta: "persona@example.invalid", mensaje: "m\(ReservasGmail.maximo)", ahora: tarde))

        // Viajan en ajustes.json sin el identificador ni la cuenta, y una
        // versión anterior las conserva como clave desconocida.
        var ajustes = AjustesApp()
        ajustes.reservasGmail = reservas
        let datos = try ArchivoAjustes.escribir(ajustes, sobre: ["deOtraVersion": true])
        let texto = String(decoding: datos, as: UTF8.self)
        precondition(!texto.contains("persona@example.invalid") && !texto.contains("\"m0\""))
        let leidos = try ArchivoAjustes.leer(datos)
        precondition(leidos.ajustes.reservasGmail == reservas && leidos.crudo["deOtraVersion"] as? Bool == true)
        // Sin reservas no se escribe el bloque.
        let vacios = try ArchivoAjustes.escribir(AjustesApp(), sobre: [:])
        precondition(!String(decoding: vacios, as: UTF8.self).contains("reservasGmail"))
        // Un bloque dañado no impide leer el resto de los ajustes.
        for danado: Any in ["texto", ["sal": "", "entradas": []], ["sal": "x", "entradas": [["huella": "zz", "fecha": 0]]],
                            ["entradas": []]] {
            let crudo: [String: Any] = ["version": AjustesApp.versionActual, "avisarAccionesAsistentes": true,
                                        "reservasGmail": danado]
            let leido = try ArchivoAjustes.leer(try JSONSerialization.data(withJSONObject: crudo))
            precondition(leido.ajustes.reservasGmail == nil && leido.ajustes.avisarAccionesAsistentes)
        }
    }

    /// Dos copias de Nuvex con el mismo archivo: la reserva guardada decide,
    /// aunque una tenga en memoria ajustes anteriores, y guardar otro ajuste
    /// no borra las reservas de la otra.
    @MainActor
    private static func comprobarReservasEntreInstancias() async {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("nuvex-reservas-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let archivo = carpeta.appendingPathComponent("ajustes.json")
        let primera = Preferencias(url: archivo)
        let segunda = Preferencias(url: archivo)
        precondition(primera.reservarCorreoGmail(cuenta: "persona@example.invalid", mensaje: "m1") == .reservada)
        precondition(segunda.reservarCorreoGmail(cuenta: "Persona@example.invalid", mensaje: "m1") == .yaReservada,
                     "la otra instancia no usa el mismo correo")
        precondition(segunda.reservarCorreoGmail(cuenta: "persona@example.invalid", mensaje: "m2") == .reservada)
        // La primera guarda otro ajuste con sus datos en memoria: no borra «m2».
        precondition(primera.modificar { $0.avisarAccionesAsistentes = true })
        let tercera = Preferencias(url: archivo)
        precondition(tercera.ajustes.avisarAccionesAsistentes)
        precondition(tercera.ajustes.reservasGmail?.contiene(cuenta: "persona@example.invalid", mensaje: "m1") == true
                     && tercera.ajustes.reservasGmail?.contiene(cuenta: "persona@example.invalid", mensaje: "m2") == true,
                     "se conservan las reservas de ambas")
        // Reservar no deshace lo que otra instancia guardó después de que
        // esta cargara los ajustes.
        precondition(!segunda.ajustes.enviarCorreoPapelera && tercera.modificar { $0.enviarCorreoPapelera = true })
        precondition(segunda.reservarCorreoGmail(cuenta: "persona@example.invalid", mensaje: "m4") == .reservada)
        precondition(Preferencias(url: archivo).ajustes.enviarCorreoPapelera, "se conserva el ajuste de la otra")
        // Un archivo que ya no se puede leer, o que guardó una versión más
        // nueva, no se sobrescribe ni por una reserva ni por otro ajuste.
        for ajeno in [Data("{".utf8), Data(#"{"version":99}"#.utf8)] {
            try! ajeno.write(to: archivo)
            precondition(tercera.reservarCorreoGmail(cuenta: "persona@example.invalid", mensaje: "m3") == .noGuardada)
            precondition(!tercera.modificar { $0.avisarAccionesAsistentes.toggle() })
            precondition((try? Data(contentsOf: archivo)) == ajeno)
        }
    }

    private static func comprobarCodigoObservado() throws {
        let servidor = "VPN.example.invalid:10443 "
        var ajustes = AjustesApp()
        // Sin conectar todavía, no se sabe: no se muestra nada.
        precondition(ajustes.seccionCodigo(de: "a", servidor: servidor) == .oculta)
        ajustes.registrarPeticion(de: "a", servidor: servidor, pideCodigo: false)
        precondition(ajustes.seccionCodigo(de: "a", servidor: servidor) == .oculta)
        ajustes.registrarPeticion(de: "a", servidor: servidor, pideCodigo: true)
        precondition(ajustes.seccionCodigo(de: "a", servidor: "vpn.example.invalid:10443") == .pideCodigo)
        // Otro servidor, u otra conexión, no hereda lo aprendido.
        precondition(ajustes.seccionCodigo(de: "a", servidor: "otra.example.invalid") == .oculta)
        precondition(ajustes.seccionCodigo(de: "b", servidor: servidor) == .oculta)
        ajustes.registrarCorreo(de: "a", servidor: servidor, remitente: ConfigCorreo.fortinet.remitente, segundos: -3)
        precondition(ajustes.seccionCodigo(de: "a", servidor: servidor)
                     == .correoDetectado(remitente: ConfigCorreo.fortinet.remitente, segundos: 0))
        // Pedir otra vez el código conserva el correo visto; conectar sin código lo olvida.
        ajustes.registrarPeticion(de: "a", servidor: servidor, pideCodigo: true)
        precondition(ajustes.seccionCodigo(de: "a", servidor: servidor)
                     == .correoDetectado(remitente: ConfigCorreo.fortinet.remitente, segundos: 0))
        ajustes.registrarPeticion(de: "a", servidor: servidor, pideCodigo: false)
        precondition(ajustes.seccionCodigo(de: "a", servidor: servidor) == .oculta)
        precondition(ajustes.codigoServidor["a"]?.remitenteCorreo == nil)
        // Quien ya lee Gmail conserva la sección aunque el servidor no lo pida.
        ajustes.correo["a"] = .fortinet
        precondition(ajustes.seccionCodigo(de: "a", servidor: servidor) == .gmail)
        ajustes.registrarPeticion(de: "a", servidor: "", pideCodigo: true)
        precondition(ajustes.codigoServidor["a"]?.pideCodigo == false, "un servidor vacío no cambia lo aprendido")

        // «Prefiero escribirlo yo» deja la sección y deja de proponer Gmail;
        // activar la lectura otra vez manda sobre esa decisión.
        var rechazo = AjustesApp()
        precondition(rechazo.proponerDesdeCorreo(de: "c", servidor: servidor))
        rechazo.correo["c"] = .fortinet
        precondition(!rechazo.proponerDesdeCorreo(de: "c", servidor: servidor), "con lectura no hace falta proponer")
        rechazo.registrarCorreo(de: "c", servidor: servidor, remitente: ConfigCorreo.fortinet.remitente, segundos: 2)
        rechazo.rechazarLectura(de: "c", servidor: servidor, olvidarCorreo: true)
        precondition(rechazo.correo["c"] == nil && rechazo.seccionCodigo(de: "c", servidor: servidor) == .pideCodigo)
        precondition(!rechazo.proponerDesdeCorreo(de: "c", servidor: servidor))
        rechazo.registrarPeticion(de: "c", servidor: servidor, pideCodigo: false)
        rechazo.registrarPeticion(de: "c", servidor: servidor, pideCodigo: true)
        precondition(!rechazo.proponerDesdeCorreo(de: "c", servidor: servidor), "la decisión se conserva entre conexiones")
        precondition(rechazo.proponerDesdeCorreo(de: "c", servidor: "otra.example.invalid"), "otro servidor, otra decisión")
        // Desmarcar la casilla del panel conserva el aviso del correo en Ajustes.
        rechazo.registrarCorreo(de: "d", servidor: servidor, remitente: ConfigCorreo.fortinet.remitente, segundos: 2)
        rechazo.rechazarLectura(de: "d", servidor: servidor, olvidarCorreo: false)
        precondition(rechazo.seccionCodigo(de: "d", servidor: servidor)
                     == .correoDetectado(remitente: ConfigCorreo.fortinet.remitente, segundos: 2))
        precondition(!rechazo.proponerDesdeCorreo(de: "d", servidor: servidor))

        // Se guarda en ajustes.json, se conserva al releer y un valor ilegible
        // se olvida sin perder el resto de los ajustes.
        ajustes.registrarCorreo(de: "b", servidor: servidor, remitente: "noreply@example.invalid", segundos: 4)
        let leido = try ArchivoAjustes.leer(try ArchivoAjustes.escribir(ajustes, sobre: [:]))
        precondition(leido.ajustes.codigoServidor == ajustes.codigoServidor && leido.ajustes.correo == ajustes.correo)
        let roto = try ArchivoAjustes.leer(Data(#"{"version":3,"correo":{"a":{"remitente":"x@example.invalid"}},"codigoServidor":{"a":7}}"#.utf8))
        precondition(roto.ajustes.codigoServidor.isEmpty && roto.ajustes.correo["a"]?.remitente == "x@example.invalid")
        let mixto = try ArchivoAjustes.leer(Data(#"{"version":3,"codigoServidor":{"a":7,"b":{"servidor":"vpn.example.invalid","pideCodigo":true,"lecturaRechazada":true}}}"#.utf8))
        precondition(mixto.ajustes.codigoServidor["a"] == nil
                     && !mixto.ajustes.proponerDesdeCorreo(de: "b", servidor: "vpn.example.invalid"),
                     "una entrada ilegible no borra el rechazo de otra conexión")
        precondition(ConfigCorreo.descubrimiento.remitente == ConfigCorreo.fortinet.remitente
                     && ConfigCorreo.descubrimiento.espera < ConfigCorreo.fortinet.espera)

        // Cada lectura correcta afina «Suele llegar en N s» sin que un caso
        // aislado lo cambie de golpe, y guarda cuándo funcionó.
        var lectura = AjustesApp()
        let ayer = Date(timeIntervalSince1970: 1_800_000_000)
        lectura.registrarLectura(de: "e", servidor: servidor, segundos: 4, fecha: ayer)
        precondition(lectura.segundosHabituales(de: "e", servidor: servidor) == 4)
        precondition(lectura.ultimaLectura(de: "e", servidor: servidor) == ayer)
        precondition(lectura.seccionCodigo(de: "e", servidor: servidor) == .pideCodigo, "una lectura implica que el servidor pidió código")
        lectura.registrarLectura(de: "e", servidor: servidor, segundos: 10, fecha: ayer.addingTimeInterval(60))
        precondition(lectura.segundosHabituales(de: "e", servidor: servidor) == 6, "media ponderada: (4·2 + 10) / 3")
        lectura.registrarLectura(de: "e", servidor: servidor, segundos: nil, fecha: ayer.addingTimeInterval(120))
        precondition(lectura.segundosHabituales(de: "e", servidor: servidor) == 6, "sin segundos medidos se conserva la media")
        precondition(lectura.ultimaLectura(de: "e", servidor: servidor) == ayer.addingTimeInterval(120))
        lectura.registrarLectura(de: "e", servidor: servidor, segundos: -5, fecha: ayer)
        precondition(lectura.segundosHabituales(de: "e", servidor: servidor) == 4, "un reloj desfasado cuenta como cero")
        // Ver el correo otra vez no borra cuándo funcionó; otro servidor no lo hereda.
        lectura.registrarCorreo(de: "e", servidor: servidor, remitente: ConfigCorreo.fortinet.remitente, segundos: 3)
        precondition(lectura.ultimaLectura(de: "e", servidor: servidor) == ayer)
        precondition(lectura.segundosHabituales(de: "e", servidor: servidor) == 4,
                     "un correo propuesto sin confirmar no cambia lo habitual")
        var descubierto = AjustesApp()
        descubierto.registrarCorreo(de: "g", servidor: servidor, remitente: ConfigCorreo.fortinet.remitente, segundos: 12)
        precondition(descubierto.segundosHabituales(de: "g", servidor: servidor) == nil,
                     "sin una lectura que abriera el túnel no hay «Suele llegar»")
        descubierto.registrarLectura(de: "g", servidor: servidor, segundos: 3, fecha: ayer)
        precondition(descubierto.segundosHabituales(de: "g", servidor: servidor) == 3, "la primera lectura no hereda lo propuesto")
        precondition(lectura.ultimaLectura(de: "e", servidor: "otra.example.invalid") == nil
                     && lectura.segundosHabituales(de: "e", servidor: "otra.example.invalid") == nil)
        lectura.registrarLectura(de: "e", servidor: "", segundos: 9, fecha: ayer)
        precondition(lectura.segundosHabituales(de: "e", servidor: servidor) != 9, "un servidor vacío no cambia lo aprendido")
        // Se guarda como campo opcional: los ajustes anteriores siguen leyéndose.
        let releido = try ArchivoAjustes.leer(try ArchivoAjustes.escribir(lectura, sobre: [:]))
        precondition(releido.ajustes.ultimaLectura(de: "e", servidor: servidor) == ayer)
        precondition(releido.ajustes.codigoServidor == lectura.codigoServidor)
        let antiguo = try ArchivoAjustes.leer(Data(#"{"version":3,"codigoServidor":{"f":{"servidor":"vpn.example.invalid","pideCodigo":true,"segundosCorreo":5}}}"#.utf8))
        precondition(antiguo.ajustes.segundosHabituales(de: "f", servidor: "vpn.example.invalid") == nil
                     && antiguo.ajustes.codigoServidor["f"]?.segundosCorreo == 5
                     && antiguo.ajustes.ultimaLectura(de: "f", servidor: "vpn.example.invalid") == nil)

        // «Está tardando»: el doble de lo habitual, nunca antes de 15 s.
        precondition(SoporteGmail.umbralTardanza(habitual: 4) == 15 && SoporteGmail.umbralTardanza(habitual: 20) == 40)

        // «funcionó hoy / ayer / hace N días / el 3 de octubre».
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = TimeZone(identifier: "America/Mexico_City")!
        let ahora = calendario.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!
        func dias(_ n: Int) -> Date { calendario.date(byAdding: .day, value: -n, to: ahora)! }
        precondition(TextoLectura.cuando(ahora.addingTimeInterval(-3_600), ahora: ahora, calendario: calendario) == "hoy")
        precondition(TextoLectura.cuando(calendario.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23))!,
                                         ahora: ahora, calendario: calendario) == "ayer", "ayer por calendario, no por 24 h")
        precondition(TextoLectura.cuando(dias(3), ahora: ahora, calendario: calendario) == "hace 3 días")
        precondition(TextoLectura.cuando(dias(30), ahora: ahora, calendario: calendario) == "hace 30 días")
        precondition(TextoLectura.cuando(ahora.addingTimeInterval(600), ahora: ahora, calendario: calendario) == "hoy", "reloj adelantado")
        let antigua = TextoLectura.cuando(dias(59), ahora: ahora, calendario: calendario)
        precondition(antigua.hasPrefix("el ") && antigua.contains("octubre"), antigua)
        precondition(TextoLectura.lista([]) == "" && TextoLectura.lista(["A"]) == "A"
                     && TextoLectura.lista(["A", "B"]) == "A y B" && TextoLectura.lista(["A", "B", "C"]) == "A, B y C")
    }

    private static func comprobarPreferenciaPapelera() throws {
        precondition(!AjustesApp().enviarCorreoPapelera)
        let anterior = try ArchivoAjustes.leer(Data(#"{"version":3,"correo":{},"ajusteFuturo":42}"#.utf8))
        precondition(!anterior.ajustes.enviarCorreoPapelera)
        var ajustes = anterior.ajustes
        ajustes.enviarCorreoPapelera = true
        let datos = try ArchivoAjustes.escribir(ajustes, sobre: anterior.crudo)
        let recuperada = try ArchivoAjustes.leer(datos)
        precondition(recuperada.ajustes.enviarCorreoPapelera && recuperada.crudo["ajusteFuturo"] as? Int == 42)
        ajustes.enviarCorreoPapelera = false
        let desactivada = try ArchivoAjustes.leer(ArchivoAjustes.escribir(ajustes, sobre: recuperada.crudo))
        precondition(!desactivada.ajustes.enviarCorreoPapelera)
    }

    @MainActor
    private static func comprobarUsoCorreo() {
        let mensaje = MensajeCodigoGmail(id: "abc123", sesion: UUID())
        var movidos: [MensajeCodigoGmail] = []
        let uso = UsoCorreoGmail { movidos.append($0) }
        let antesDeEntregar = uso.consultaPendiente
        uso.registrarEntrega(mensaje)
        let antesDeConfirmarProceso = uso.consultaPendiente
        precondition(movidos.isEmpty, "encontrar y entregar no equivale a usar con éxito")
        uso.confirmarProceso()
        let consultaVigente = uso.consultaPendiente
        precondition(consultaVigente != nil && movidos.isEmpty, "código cero habilita la consulta, sin confirmar el túnel")
        uso.confirmarTunel(consulta: antesDeEntregar)
        uso.confirmarTunel(consulta: antesDeConfirmarProceso)
        precondition(movidos.isEmpty, "una consulta iniciada antes de entregar el código o de confirmar el proceso no mueve el correo")
        uso.confirmarTunel(consulta: consultaVigente)
        uso.confirmarTunel(consulta: consultaVigente)
        uso.confirmarProceso()
        precondition(movidos == [mensaje], "solo un traslado por intento")
        precondition(uso.consultaPendiente == nil)

        let invertido = UsoCorreoGmail { movidos.append($0) }
        invertido.confirmarProceso()
        let antesDeEntregaTardia = invertido.consultaPendiente
        invertido.registrarEntrega(mensaje)
        invertido.confirmarTunel(consulta: antesDeEntregaTardia)
        precondition(movidos.count == 1, "la entrega tardía también requiere una consulta nueva")
        invertido.confirmarTunel(consulta: invertido.consultaPendiente)
        precondition(movidos.count == 2)

        for confirmarProceso in [false, true] {
            let cancelado = UsoCorreoGmail { _ in preconditionFailure("un intento cancelado no mueve correo") }
            cancelado.registrarEntrega(mensaje)
            if confirmarProceso { cancelado.confirmarProceso() }
            let consultaAnterior = cancelado.consultaPendiente
            cancelado.cancelar()
            cancelado.confirmarTunel(consulta: consultaAnterior)
            cancelado.confirmarProceso()
            cancelado.registrarEntrega(mensaje)
            precondition(cancelado.consultaPendiente == nil)
        }
        let manual = UsoCorreoGmail { _ in preconditionFailure("un código sin origen Gmail no mueve correo") }
        manual.registrarEntrega(nil)
        manual.confirmarProceso()
        precondition(manual.consultaPendiente == nil)
        manual.confirmarTunel(consulta: consultaVigente)
        let otro = UsoCorreoGmail { movidos.append($0) }
        otro.registrarEntrega(MensajeCodigoGmail(id: "def456", sesion: mensaje.sesion))
        otro.confirmarProceso()
        otro.confirmarTunel(consulta: consultaVigente)
        precondition(movidos.count == 2, "una consulta de otra VPN o intento no confirma este uso")
        let consultaAntesDeReemplazar = otro.consultaPendiente
        otro.registrarEntrega(mensaje)
        otro.confirmarTunel(consulta: consultaAntesDeReemplazar)
        precondition(movidos.count == 2, "una entrega distinta invalida la consulta anterior")
        otro.confirmarTunel(consulta: otro.consultaPendiente)
        precondition(movidos == [mensaje, mensaje, mensaje])

        var ahora = ContinuousClock.now
        let vencido = UsoCorreoGmail(ahora: { ahora }) { _ in
            preconditionFailure("un uso vencido no puede mover el correo")
        }
        vencido.registrarEntrega(mensaje)
        vencido.confirmarProceso()
        let consultaAntesDeVencer = vencido.consultaPendiente
        ahora = ahora.advanced(by: .seconds(29))
        precondition(vencido.consultaPendiente != nil)
        vencido.confirmarProceso() // Una respuesta duplicada no renueva el plazo.
        ahora = ahora.advanced(by: .seconds(1))
        vencido.confirmarTunel(consulta: consultaAntesDeVencer)
        precondition(vencido.consultaPendiente == nil)
        vencido.registrarEntrega(mensaje)
        vencido.confirmarProceso()
        precondition(vencido.consultaPendiente == nil, "el vencimiento es definitivo para ese intento")
    }

    private static func comprobarPapeleraHTTP() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProtocoloPapeleraSimulado.self]
        let sesion = URLSession(configuration: config)
        defer { sesion.invalidateAndCancel() }
        try await PapeleraGmail.mover("abc123", token: "ficticio", sesion: sesion)
        for (id, esperado) in [("permiso", ProblemaGmail.sinPermiso), ("caducado", .sesionCaducada),
                               ("limite", .limite), ("servidor", .servidor(503)),
                               ("sinconfirmar", .servidor(0)), ("otromensaje", .servidor(0))] {
            do {
                try await PapeleraGmail.mover(id, token: "ficticio", sesion: sesion)
                preconditionFailure("debía rechazar \(id)")
            } catch let problema as ProblemaGmail { precondition(problema == esperado) }
        }
        do {
            try await PapeleraGmail.mover("../threads/otro", token: "ficticio", sesion: sesion)
            preconditionFailure("no debe permitir cambiar el recurso")
        } catch let problema as ProblemaGmail { precondition(problema == .servidor(0)) }
    }
}

private final class ProtocoloPapeleraSimulado: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.httpMethod == "POST" && request.httpBody == nil)
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer ficticio")
        precondition(request.url?.host == "gmail.googleapis.com")
        let path = request.url!.path
        precondition(path.hasPrefix("/gmail/v1/users/me/messages/") && path.hasSuffix("/trash"))
        let id = path.split(separator: "/").dropLast().last!
        let estado: Int
        let cuerpo: String
        switch id {
        case "permiso": estado = 403; cuerpo = #"{"error":{"errors":[{"reason":"insufficientPermissions"}]}}"#
        case "caducado": estado = 401; cuerpo = "{}"
        case "limite": estado = 429; cuerpo = "{}"
        case "servidor": estado = 503; cuerpo = "{}"
        case "sinconfirmar": estado = 200; cuerpo = #"{"id":"sinconfirmar","labelIds":["INBOX"]}"#
        case "otromensaje": estado = 200; cuerpo = #"{"id":"equivocado","labelIds":["TRASH"]}"#
        default: estado = 200; cuerpo = #"{"id":"abc123","labelIds":["TRASH"]}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: estado,
            httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(cuerpo.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
