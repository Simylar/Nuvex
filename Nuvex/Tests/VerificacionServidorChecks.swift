import Foundation

/// Comprobación del servidor al añadir o editar una conexión: lectura de la
/// dirección pegada, interpretación del sondeo y espera de Conectar. El
/// sondeo real se prueba contra servidores locales en tests/test_sondeo.sh.
@main
struct VerificacionServidorChecks {
    @MainActor
    static func main() async {
        comprobarLectura()
        comprobarDireccion()
        comprobarInforme()
        comprobarVeredictos()
        await comprobarVerificacion()
        await comprobarSondeoReal()
        print("Verificación del servidor: comprobaciones superadas")
    }

    static func comprobarLectura() {
        precondition(LecturaServidor.leer("vpn.empresa.com") == nil, "un nombre normal no se toca")
        precondition(LecturaServidor.leer("vpn.empresa.com:10443") == nil)
        precondition(LecturaServidor.leer("  ") == nil)
        precondition(LecturaServidor.leer("ftp://vpn.empresa.com") == nil, "solo direcciones web")

        let pegada = LecturaServidor.leer("https://vpn.escuela.edu.mx:10443/alumnos?lang=es")
        precondition(pegada?.servidor == "vpn.escuela.edu.mx:10443")
        precondition(pegada?.grupo == "alumnos")

        let login = LecturaServidor.leer("https://vpn.empresa.com/remote/login?lang=en")
        precondition(login?.servidor == "vpn.empresa.com" && login?.grupo == nil)
        precondition(LecturaServidor.leer("https://vpn.empresa.com/remote/saml/start")?.grupo == nil)
        precondition(LecturaServidor.leer("vpn.empresa.com:10443/")?.servidor == "vpn.empresa.com:10443")
        precondition(LecturaServidor.leer("http://vpn.empresa.com")?.servidor == "vpn.empresa.com",
                     "http:// solo sirve para reconocer el nombre")
        precondition(LecturaServidor.leer("vpn.empresa.com/a/b")?.grupo == nil)

        // Nada de usuarios, contraseñas ni tokens de la dirección.
        let conDatos = LecturaServidor.leer("https://ana:secreto@vpn.empresa.com/remote/login?token=abc123#x")
        precondition(conDatos?.servidor == "vpn.empresa.com")
        for dato in ["ana", "secreto", "abc123"] {
            precondition(!(conDatos.map { "\($0)" }?.contains(dato) ?? true), dato)
            precondition(!(conDatos?.servidor.contains(dato) ?? true), dato)
        }
        for texto in ["https://vpn.escuela.edu.mx:10443/alumnos?lang=es", "https://vpn.empresa.com/remote/login",
                      "vpn.empresa.com:10443/"] {
            precondition(Validacion.servidorValido(LecturaServidor.leer(texto)!.servidor), texto)
        }
    }

    static func comprobarDireccion() {
        let d = DireccionServidor("https://Vpn.Empresa.com:10443/")
        precondition(d?.host == "vpn.empresa.com" && d?.puerto == 10443 && d?.puertoEscrito == true)
        let simple = DireccionServidor("vpn.empresa.com")
        precondition(simple?.puerto == 443 && simple?.puertoEscrito == false)
        precondition(DireccionServidor("[2001:db8::1]:443") == nil, "IPv6 no se sondea")
        precondition(DireccionServidor("vpn empresa") == nil)
        precondition(DireccionServidor("") == nil)
    }

    /// Salida real del sondeo con datos ficticios.
    static let lineasFabrica = [
        #"{"etapa":"buscar"}"#,
        #"{"etapa":"certificado"}"#,
        #"{"fin":false,"cert":{"aceptado":false,"via":"ninguna","verificacion":19,"nombre":false,"autofirmado":false,"cadena":3,"aia":false,"noAntes":1640142663,"noDespues":2715477247,"huella":"aa","sujeto":"FGT60F0000000000","emisor":"fortinet-subca2001","emisorOrganizacion":"Fortinet"}}"#,
        #"{"fin":true,"red":"ok","tls":"ok"}"#,
    ]

    static func comprobarInforme() {
        var informe = InformeSondeo()
        precondition(informe.incorporar(lineasFabrica[0]) == .buscar)
        precondition(informe.incorporar(lineasFabrica[1]) == .certificado)
        precondition(!informe.completo)
        precondition(informe.incorporar(lineasFabrica[2]) == nil)
        precondition(informe.cert?.emisorOrganizacion == "Fortinet" && !informe.completo)
        informe.incorporar(lineasFabrica[3])
        precondition(informe.completo && informe.red == "ok" && informe.tls == "ok" && informe.fortinet == nil)
        precondition(informe.incorporar("basura") == nil && informe.incorporar("{\"etapa\":\"otra\"}") == nil)

        var forti = InformeSondeo()
        forti.incorporar(#"{"fin":true,"red":"ok","tls":"ok","fortinet":"si","senales":["info","login"]}"#)
        precondition(forti.fortinet == "si" && forti.senales == ["info", "login"])
    }

    static func certificado(aceptado: Bool = true, via: String = "autoridad", verificacion: Int = 0,
                            nombre: Bool = true, autofirmado: Bool = false, cadena: Int = 2, aia: Bool = true,
                            sujeto: String = "vpn.empresa.com", emisor: String = "Prueba CA",
                            organizacion: String? = "DigiCert Inc",
                            huella: String = String(repeating: "c", count: 64)) -> InformeSondeo.Certificado {
        InformeSondeo.Certificado(aceptado: aceptado, via: via, verificacion: verificacion, nombre: nombre,
                                  autofirmado: autofirmado, cadena: cadena, aia: aia,
                                  noAntes: 1_700_000_000, noDespues: 1_804_204_799, huella: huella,
                                  sujeto: sujeto, emisor: emisor, emisorOrganizacion: organizacion)
    }

    static func informe(red: String = "ok", tls: String? = "ok", fortinet: String? = nil,
                        cert: InformeSondeo.Certificado? = nil) -> InformeSondeo {
        InformeSondeo(red: red, tls: tls, fortinet: fortinet, senales: [], cert: cert)
    }

    static func comprobarVeredictos() {
        let d = DireccionServidor("vpn.empresa.com")!
        func v(_ i: InformeSondeo?, trust: String = "system", alterno: InformeSondeo? = nil, red: Bool = true,
               direccion: DireccionServidor? = nil, grupo: String? = nil) -> VeredictoServidor {
            VeredictoServidor.interpretar(direccion: direccion ?? d, trust: trust, informe: i, alterno: alterno,
                                          redDisponible: red, grupo: grupo)
        }

        let valido = v(informe(fortinet: "si", cert: certificado()))
        precondition(valido.tono == .ok && !valido.bloquea)
        precondition(valido.titulo == "VPN Fortinet encontrada" && valido.detalle.isEmpty, valido.detalle)
        let otroPuerto = v(informe(fortinet: "si", cert: certificado()), direccion: DireccionServidor("vpn.empresa.com:10443"),
                           grupo: "alumnos")
        precondition(otroPuerto.titulo == "VPN Fortinet encontrada en el puerto 10443")
        // El grupo de acceso se señala en Opciones del servidor, no aquí.
        precondition(!otroPuerto.detalle.contains("alumnos"))
        // Cadena completada con un intermedio verificado: se dice en una frase y
        // el veredicto lleva la confianza que guardará la conexión.
        let der = Data([0x30, 0x82, 0x01, 0x00] + [UInt8](repeating: 0x41, count: 256)).base64EncodedString()
        var conIntermedio = certificado(via: "intermedio")
        conIntermedio.intermedio = der
        let completado = v(informe(fortinet: "si", cert: conIntermedio))
        precondition(completado.tono == .ok && completado.titulo == "VPN Fortinet encontrada")
        precondition(completado.detalle == "Nuvex completó el certificado del servidor.")
        precondition(completado.trustCompletada == "intermediate:" + der && !completado.pideDecision)
        let yaCompletado = v(informe(fortinet: "si", cert: certificado()), trust: "intermediate:" + der)
        precondition(yaCompletado.detalle == "Nuvex completó el certificado del servidor."
                     && yaCompletado.trustCompletada == nil)
        conIntermedio.intermedio = "no es base64"
        precondition(v(informe(fortinet: "si", cert: conIntermedio)).trustCompletada == nil,
                     "un intermedio ilegible nunca llega al perfil")
        precondition(Validacion.huellaValida("intermediate:" + der) && !Validacion.huellaValida("intermediate:")
                     && !Validacion.huellaValida("intermediate:" + der + "\n"))
        let porHuella = v(informe(fortinet: "si", cert: certificado(via: "huella", nombre: false)), trust: "sha256:" + String(repeating: "a", count: 64))
        precondition(porHuella.tono == .ok && porHuella.titulo == "VPN Fortinet encontrada")
        precondition(porHuella.detalle == "Confías en este servidor.")

        // Fallos seguros: detienen Conectar antes de la autorización.
        let web = v(informe(fortinet: "no", cert: certificado()))
        precondition(web.tono == .error && web.bloquea && web.titulo == "Esta dirección no es una VPN Fortinet")
        let noExiste = v(informe(red: "noExiste", tls: nil))
        precondition(noExiste.bloquea && noExiste.titulo == "No existe ningún servidor con esta dirección")
        // Sin red, «no existe» no se puede afirmar.
        let sinRed = v(informe(red: "noExiste", tls: nil), red: false)
        precondition(!sinRed.bloquea && sinRed.tono == .info && sinRed.titulo == "No se pudo comprobar ahora")
        precondition(sinRed.detalle == "Puedes conectar igualmente.")

        // Dudas: avisan y dejan conectar.
        for dudoso in [v(nil), v(informe(red: "sinResolver", tls: nil)), v(informe(red: "soloIPv6", tls: nil)),
                       v(informe(red: "sinRespuesta", tls: nil)), v(informe(tls: "fallo")),
                       v(informe(fortinet: "dudoso", cert: certificado()))] {
            precondition(!dudoso.bloquea, dudoso.titulo)
        }
        precondition(v(nil).titulo == "No se pudo comprobar ahora")
        precondition(v(informe(red: "soloIPv6", tls: nil)).titulo == "No se podrá conectar desde esta red")
        precondition(v(informe(red: "sinRespuesta", tls: nil)).titulo == "El servidor no responde")
        precondition(v(informe(red: "sinRespuesta", tls: nil)).detalle.contains("vpn.empresa.com:puerto"))
        precondition(v(informe(red: "sinRespuesta", tls: nil), red: false).tono == .info)

        // Puerto alterno: solo con una VPN Fortinet y certificado aceptado.
        let alterno = v(informe(red: "sinRespuesta", tls: nil), alterno: informe(fortinet: "si", cert: certificado()))
        precondition(alterno.accion == .usarPuerto(10443) && alterno.titulo == "La VPN está en el puerto 10443")
        let alternoDudoso = v(informe(red: "rechazada", tls: nil), alterno: informe(cert: certificado(aceptado: false)))
        precondition(alternoDudoso.accion == nil)

        // Certificado propio: ficha para decidir, sin confiar por su cuenta.
        let fabrica = v(informe(cert: certificado(aceptado: false, via: "ninguna", verificacion: 19, nombre: false,
                                                  cadena: 3, aia: false, sujeto: "FGT60F", emisor: "fortinet-subca2001",
                                                  organizacion: "Fortinet")))
        precondition(fabrica.titulo == "¿Confías en este servidor?" && fabrica.accion == nil)
        precondition(fabrica.pideDecision && !fabrica.bloquea && fabrica.tono == .aviso)
        precondition(fabrica.ficha == FichaCertificado(
            tipo: .propio, explicacion: "Certificado de fábrica de FortiGate, sin el nombre vpn.empresa.com.",
            emitidoPor: "Fortinet (certificado de fábrica)", validoHasta: "marzo de 2027",
            huella: String(repeating: "c", count: 64)), String(describing: fabrica.ficha))
        precondition(fabrica.detalle == FichaCertificado.introduccion)
        let autofirmado = v(informe(cert: certificado(aceptado: false, verificacion: 18, nombre: true, autofirmado: true,
                                                      organizacion: nil)))
        precondition(autofirmado.titulo == "¿Confías en este servidor?" && autofirmado.pideDecision)
        precondition(autofirmado.ficha?.emitidoPor == "Prueba CA")
        // Una autoridad propia, con la cadena completa: también se decide.
        let propia = v(informe(cert: certificado(aceptado: false, verificacion: 20, cadena: 2, aia: true,
                                                 organizacion: "Empresa interna")))
        precondition(propia.pideDecision && propia.ficha?.explicacion == "Emitido por Empresa interna, una autoridad propia.")
        // Sin una huella legible no se puede ofrecer confiar: solo avisa.
        let sinHuella = v(informe(cert: certificado(aceptado: false, verificacion: 18, autofirmado: true, huella: "aa")))
        precondition(!sinHuella.pideDecision && sinHuella.ficha == nil && sinHuella.accion == .opciones)
        // De fábrica o autofirmado, pero con otra causa de rechazo: no se ofrece confiar.
        let fabricaSinIntermedio = v(informe(cert: certificado(aceptado: false, verificacion: 20, nombre: false,
                                                               cadena: 1, aia: true, organizacion: "Fortinet")))
        precondition(!fabricaSinIntermedio.pideDecision
                     && fabricaSinIntermedio.titulo == "El servidor no envía su certificado completo")
        let fabricaCaducado = v(informe(cert: certificado(aceptado: false, verificacion: 10, nombre: false,
                                                          organizacion: "Fortinet")))
        precondition(!fabricaCaducado.pideDecision && fabricaCaducado.titulo == "El certificado del servidor caducó")
        let autofirmadoCaducado = v(informe(cert: certificado(aceptado: false, verificacion: 10, autofirmado: true)))
        precondition(!autofirmadoCaducado.pideDecision)

        // Certificados que la VPN rechazará y no se arreglan confiando: avisan.
        let incompleto = v(informe(cert: certificado(aceptado: false, verificacion: 20, cadena: 1, aia: true,
                                                     emisor: "RapidSSL TLS RSA CA G1")))
        precondition(incompleto.titulo == "El servidor no envía su certificado completo")
        // Nuvex ya intentó completarlo: no hay opción que elegir, solo avisar.
        precondition(incompleto.detalle == "Nuvex no pudo completarlo. Avisa a tu organización."
                     && incompleto.accion == nil && incompleto.trustCompletada == nil)
        let incompleto21 = v(informe(cert: certificado(aceptado: false, verificacion: 21, cadena: 1, aia: true)))
        precondition(incompleto21.titulo == "El servidor no envía su certificado completo")
        precondition(v(informe(cert: certificado(aceptado: false, verificacion: 7))).titulo
                     == "La VPN no aceptará el certificado de este servidor")
        let caducado = v(informe(cert: certificado(aceptado: false, verificacion: 10)))
        precondition(caducado.titulo == "El certificado del servidor caducó")
        precondition(v(informe(cert: certificado(aceptado: false, verificacion: 9))).titulo
                     == "El certificado del servidor aún no es válido")
        let otroNombre = v(informe(cert: certificado(aceptado: false, nombre: false, sujeto: "otro.example")))
        precondition(otroNombre.titulo == "Revisa la dirección del servidor")
        precondition(otroNombre.detalle.contains("otro.example"))
        let huellaDistinta = v(informe(cert: certificado(aceptado: false, verificacion: 19, nombre: false,
                                                         organizacion: "Fortinet")),
                               trust: "sha256:" + String(repeating: "b", count: 64))
        precondition(huellaDistinta.titulo == "El certificado del servidor no es el elegido")
        precondition(huellaDistinta.ficha?.tipo == .distinta(anterior: String(repeating: "b", count: 64))
                     && !huellaDistinta.pideDecision)
        for aviso in [caducado, otroNombre, huellaDistinta] {
            precondition(aviso.tono == .aviso && !aviso.bloquea && aviso.accion == .opciones && !aviso.pideDecision,
                         aviso.titulo)
        }

        // Huellas copiadas de cualquier sitio.
        let h = String(repeating: "ab", count: 32)
        precondition(FichaCertificado.normalizada(h.uppercased()) == h)
        let conPuntos = stride(from: 0, to: 64, by: 2).map { i -> String in
            let a = h.index(h.startIndex, offsetBy: i); return String(h[a..<h.index(a, offsetBy: 2)]) }
        precondition(FichaCertificado.normalizada("SHA256 Fingerprint=" + conPuntos.joined(separator: ":").uppercased()) == h)
        precondition(FichaCertificado.normalizada("sha256:" + h) == h)
        precondition(FichaCertificado.normalizada("  " + h + "\n") == h)
        precondition(FichaCertificado.normalizada(conPuntos.joined(separator: " ")) == h)
        // Nada de extraer una huella de un texto mayor ni de admitir otros caracteres.
        for mala in ["abc", "", String(h.prefix(32)) + "zz" + String(h.suffix(32)), h + " " + h,
                     "huella: " + h, h + "0", "sha256:" + h.dropLast()] {
            precondition(FichaCertificado.normalizada(String(mala)) == nil, String(mala))
        }
        precondition(FichaCertificado.agrupada("0123456789abcdef") == "0123 4567 89ab cdef")

        // Con una huella fijada, el rechazo del motor es un certificado cambiado.
        let rechazo = Fallo.interpretar("Gateway certificate validation failed")
        let cambio = Fallo.conHuellaFijada(rechazo, trust: "sha256:" + h)
        precondition(cambio.titulo == "El certificado del servidor cambió" && cambio.codigo == .certificado
                     && cambio.accion == .ajustes("Revisar…"))
        precondition(Fallo.conHuellaFijada(rechazo, trust: "system") == rechazo)
        let otro = Fallo.interpretar("Could not authenticate to gateway")
        precondition(Fallo.conHuellaFijada(otro, trust: "sha256:" + h) == otro)
        precondition(VeredictoServidor.mesYAnio(1_804_204_799) == "marzo de 2027")
    }

    /// El lector de la app con el sondeo compilado, contra servidores HTTPS de
    /// 127.0.0.1 que prepara tests/test_verificacion_servidor.sh.
    static func comprobarSondeoReal() async {
        let entorno = ProcessInfo.processInfo.environment
        guard let ruta = entorno["NUVEX_SONDEO"], let raiz = entorno["NUVEX_SONDEO_RAIZ"],
              let puerto = entorno["NUVEX_SONDEO_PUERTO"].flatMap(Int.init),
              let incompleto = entorno["NUVEX_SONDEO_INCOMPLETO"].flatMap(Int.init),
              let intermedio = entorno["NUVEX_SONDEO_INTERMEDIO"],
              let mudo = entorno["NUVEX_SONDEO_MUDO"].flatMap(Int.init) else {
            preconditionFailure("faltan el sondeo y los servidores de prueba")
        }
        // La raíz de prueba hace de autoridades del sistema.
        var sondeo = SondeoProceso(ejecutable: URL(fileURLWithPath: ruta), autoridades: raiz)
        precondition(sondeo.argumentos(host: "h", puerto: 1, trust: "system")?.contains("--aia-locales") == false,
                     "la app nunca permite descargar de direcciones locales")
        sondeo.aiaLocalesParaPruebas = true
        final class Etapas: @unchecked Sendable {
            private let cerrojo = NSLock()
            private var lista: [EtapaSondeo] = []
            func agregar(_ e: EtapaSondeo) { cerrojo.withLock { lista.append(e) } }
            var todas: [EtapaSondeo] { cerrojo.withLock { lista } }
        }
        let etapas = Etapas()
        let informe = await sondeo.ejecutar(host: "localhost", puerto: puerto, trust: "system",
                                            alEtapa: { etapas.agregar($0) })
        precondition(informe?.red == "ok" && informe?.cert?.aceptado == true && informe?.fortinet == "si",
                     String(describing: informe))
        precondition(etapas.todas == [.buscar, .certificado, .reconocer], "\(etapas.todas)")
        // Con las autoridades reales del sistema, el certificado de prueba no vale.
        let real = SondeoProceso(ejecutable: URL(fileURLWithPath: ruta))
        let sistema = await real.ejecutar(host: "localhost", puerto: puerto, trust: "system", alEtapa: { _ in })
        precondition(sistema?.cert?.aceptado == false && sistema?.fortinet == nil)
        precondition(sondeo.argumentos(host: "h", puerto: 1, trust: "sha256:corta") == nil)
        precondition(sondeo.argumentos(host: "h", puerto: 1, trust: "otro") == nil)
        // «bundle» ya no existe: nuvexconfig.py lo convierte antes de llegar aquí.
        precondition(sondeo.argumentos(host: "h", puerto: 1, trust: "bundle") == nil)
        precondition(sondeo.argumentos(host: "h", puerto: 1, trust: "intermediate:no-es-base64") == nil)

        // El servidor que no envía su intermedio: Nuvex lo completa y el
        // veredicto lleva la confianza que guardará la conexión.
        let etapasIncompleto = Etapas()
        let completado = await sondeo.ejecutar(host: "localhost", puerto: incompleto, trust: "system",
                                               alEtapa: { etapasIncompleto.agregar($0) })
        precondition(completado?.cert?.aceptado == true && completado?.cert?.via == "intermedio"
                     && completado?.cert?.intermedio == intermedio && completado?.fortinet == "si",
                     String(describing: completado))
        precondition(etapasIncompleto.todas == [.buscar, .certificado, .completar, .reconocer], "\(etapasIncompleto.todas)")
        let direccion = DireccionServidor("localhost:\(incompleto)")!
        let veredicto = VeredictoServidor.interpretar(direccion: direccion, trust: "system", informe: completado,
                                                      redDisponible: true)
        precondition(veredicto.tono == .ok && veredicto.detalle == "Nuvex completó el certificado del servidor.")
        precondition(veredicto.trustCompletada == "intermediate:" + intermedio)
        // Con la confianza guardada, el motor (y el sondeo) aceptan la cadena sin descargar nada.
        let guardada = await sondeo.ejecutar(host: "localhost", puerto: incompleto, trust: veredicto.trustCompletada!,
                                             alEtapa: { _ in })
        precondition(guardada?.cert?.via == "autoridad" && guardada?.cert?.intermedio == nil && guardada?.fortinet == "si")
        precondition(sondeo.argumentos(host: "h", puerto: 1, trust: veredicto.trustCompletada!)?
            .suffix(6) == ["--ca-file", raiz, "--intermedio", intermedio, "--aia-locales", "pruebas"])
        // Con otras autoridades, el mismo intermedio no basta.
        let ajeno = await real.ejecutar(host: "localhost", puerto: incompleto, trust: "system", alEtapa: { _ in })
        precondition(ajeno?.cert?.aceptado == false && ajeno?.cert?.intermedio == nil)
        // La huella llega al sondeo tal como la recibe el motor.
        precondition(real.argumentos(host: "h", puerto: 1, trust: "sha256:" + String(repeating: "A", count: 64))?
            .last == String(repeating: "A", count: 64))

        // Un servidor que no responde se corta en el límite de la app.
        var corto = sondeo
        corto.limite = 1
        let inicio = ContinuousClock.now
        let colgado = await corto.ejecutar(host: "localhost", puerto: mudo, trust: "system", alEtapa: { _ in })
        precondition(colgado == nil && ContinuousClock.now - inicio < .seconds(5))

        // Cancelar la comprobación detiene el sondeo en curso sin esperar su límite.
        var largo = sondeo
        largo.limite = 15
        let inicioCancelado = ContinuousClock.now
        let cancelada = Task { await largo.ejecutar(host: "localhost", puerto: mudo, trust: "system", alEtapa: { _ in }) }
        try? await Task.sleep(for: .milliseconds(300))
        cancelada.cancel()
        let resultadoCancelado = await cancelada.value
        precondition(resultadoCancelado == nil && ContinuousClock.now - inicioCancelado < .seconds(4),
                     "cancelar no detuvo el sondeo")
    }

    /// Sondeo ficticio: cuenta llamadas y responde tras una pausa.
    final class Ficticio: EjecutorSondeo, @unchecked Sendable {
        private let cerrojo = NSLock()
        private var cuenta = 0
        var respuesta: InformeSondeo?
        var pausa: Duration

        init(_ respuesta: InformeSondeo?, pausa: Duration = .milliseconds(50)) {
            self.respuesta = respuesta
            self.pausa = pausa
        }

        var llamadas: Int { cerrojo.lock(); defer { cerrojo.unlock() }; return cuenta }

        private func registrar() -> InformeSondeo? {
            cerrojo.withLock { cuenta += 1; return respuesta }
        }

        func ejecutar(host: String, puerto: Int, trust: String,
                      alEtapa: @escaping @Sendable (EtapaSondeo) -> Void) async -> InformeSondeo? {
            let respuesta = registrar()
            alEtapa(.certificado)
            try? await Task.sleep(for: pausa)
            return respuesta
        }
    }

    @MainActor
    static func esperar(_ condicion: () -> Bool, _ motivo: String) async {
        for _ in 0..<200 where !condicion() { try? await Task.sleep(for: .milliseconds(10)) }
        precondition(condicion(), motivo)
    }

    @MainActor
    static func comprobarVerificacion() async {
        // En el entorno aislado nadie contacta con un servidor.
        precondition(VerificacionServidor.ejecutorPorDefecto == nil)
        precondition(!VerificacionServidor().activa)

        let ok = informe(fortinet: "si", cert: certificado())
        let ficticio = Ficticio(ok)
        let verificacion = VerificacionServidor(ejecutor: ficticio)
        precondition(verificacion.activa && verificacion.estado == .inactiva)

        // Servidores que no se sondean dejan el estado vacío.
        verificacion.solicitar(servidor: "vpn empresa", trust: "system", pausa: .zero)
        verificacion.solicitar(servidor: "[2001:db8::1]", trust: "system", pausa: .zero)
        verificacion.solicitar(servidor: "vpn.uno.example", trust: "sha256:corta", pausa: .zero)
        precondition(verificacion.estado == .inactiva && ficticio.llamadas == 0)

        // Al escribir: una sola comprobación tras la pausa, con su etapa.
        verificacion.solicitar(servidor: "vpn.uno.example", trust: "system", pausa: .milliseconds(80))
        verificacion.solicitar(servidor: "vpn.uno.example", trust: "system", pausa: .milliseconds(80))
        precondition(verificacion.estado == .comprobando(.buscar))
        await esperar({ verificacion.estado.veredicto != nil }, "la comprobación termina")
        precondition(ficticio.llamadas == 1 && verificacion.estado.veredicto?.tono == .ok)

        // Otro formulario con los mismos datos reutiliza el resultado.
        let otra = VerificacionServidor(ejecutor: ficticio)
        otra.solicitar(servidor: "vpn.uno.example", trust: "system", pausa: .zero)
        precondition(otra.estado.veredicto?.tono == .ok && ficticio.llamadas == 1)
        let confirmado = await verificacion.confirmar(servidor: "vpn.uno.example", trust: "system")
        precondition(confirmado?.tono == .ok && ficticio.llamadas == 1, "Conectar no repite una comprobación válida")

        // Cambiar el servidor descarta la comprobación anterior.
        verificacion.solicitar(servidor: "vpn.dos.example", trust: "system", pausa: .milliseconds(500))
        verificacion.solicitar(servidor: "vpn.tres.example", trust: "system", pausa: .zero)
        await esperar({ verificacion.estado.veredicto != nil }, "la nueva comprobación termina")
        try? await Task.sleep(for: .milliseconds(600))
        precondition(ficticio.llamadas == 2, "la comprobación cancelada no se ejecuta")

        // Conectar con la comprobación aún en la pausa: la adelanta y espera.
        let lenta = Ficticio(ok, pausa: .milliseconds(150))
        let conectar = VerificacionServidor(ejecutor: lenta)
        conectar.solicitar(servidor: "vpn.cuatro.example", trust: "system", pausa: .seconds(5))
        let inicio = ContinuousClock.now
        let esperado = await conectar.confirmar(servidor: "vpn.cuatro.example", trust: "system")
        precondition(esperado?.tono == .ok && lenta.llamadas == 1)
        precondition(ContinuousClock.now - inicio < .seconds(3), "Conectar no espera la pausa de escritura")

        // Un fallo seguro se vuelve a comprobar al pulsar Conectar, por si era pasajero.
        let web = Ficticio(informe(fortinet: "no", cert: certificado()))
        let bloqueo = VerificacionServidor(ejecutor: web)
        bloqueo.solicitar(servidor: "web.cinco.example", trust: "system", pausa: .zero)
        await esperar({ bloqueo.estado.veredicto != nil }, "la comprobación de la web termina")
        precondition(bloqueo.estado.veredicto?.bloquea == true && web.llamadas == 1)
        let repetido = await bloqueo.confirmar(servidor: "web.cinco.example", trust: "system")
        precondition(repetido?.bloquea == true && web.llamadas == 2)
        web.respuesta = ok
        let corregido = await bloqueo.confirmar(servidor: "web.cinco.example", trust: "system")
        precondition(corregido?.bloquea == false && web.llamadas == 3, "un fallo pasajero no se queda bloqueado")

        // Sin respuesta del sondeo: no se bloquea y no se guarda para otros.
        let mudo = Ficticio(nil)
        let sinRespuesta = VerificacionServidor(ejecutor: mudo)
        let nada = await sinRespuesta.confirmar(servidor: "vpn.seis.example", trust: "system")
        precondition(nada?.bloquea == false && nada?.tono == .info)
        let otraVez = VerificacionServidor(ejecutor: mudo)
        otraVez.solicitar(servidor: "vpn.seis.example", trust: "system", pausa: .zero)
        await esperar({ otraVez.estado.veredicto != nil }, "se vuelve a intentar")
        precondition(mudo.llamadas == 2)

        // Puerto sin escribir que no responde: se prueba el 10443 una vez.
        let cerrado = Ficticio(informe(red: "sinRespuesta", tls: nil))
        let puertos = VerificacionServidor(ejecutor: cerrado)
        puertos.solicitar(servidor: "vpn.siete.example", trust: "system", pausa: .zero)
        await esperar({ puertos.estado.veredicto != nil }, "termina con el puerto alterno")
        precondition(cerrado.llamadas == 2)
        let escrito = Ficticio(informe(red: "sinRespuesta", tls: nil))
        let conPuerto = VerificacionServidor(ejecutor: escrito)
        conPuerto.solicitar(servidor: "vpn.ocho.example:4443", trust: "system", pausa: .zero)
        await esperar({ conPuerto.estado.veredicto != nil }, "termina sin probar otro puerto")
        precondition(escrito.llamadas == 1, "un puerto escrito no se cambia")

        // La cadena completada: el formulario pasa a esa confianza sin repetir
        // la comprobación ni volver a «Comprobando…».
        var conIntermedio = certificado(via: "intermedio")
        conIntermedio.intermedio = Data([0x30] + [UInt8](repeating: 0x41, count: 300)).base64EncodedString()
        let incompleto = Ficticio(informe(fortinet: "si", cert: conIntermedio))
        let completar = VerificacionServidor(ejecutor: incompleto)
        completar.solicitar(servidor: "vpn.diez.example", trust: "system", pausa: .zero)
        await esperar({ completar.estado.veredicto != nil }, "la comprobación completa la cadena")
        let completada = completar.estado.veredicto?.trustCompletada
        precondition(completada == "intermediate:" + conIntermedio.intermedio! && incompleto.llamadas == 1)
        completar.solicitar(servidor: "vpn.diez.example", trust: completada!, pausa: .milliseconds(80))
        precondition(completar.estado.veredicto?.trustCompletada == completada && incompleto.llamadas == 1)
        let alGuardar = await completar.confirmar(servidor: "vpn.diez.example", trust: completada!)
        precondition(alGuardar?.tono == .ok && incompleto.llamadas == 1)

        // Olvidar libera a quien espera.
        let colgado = VerificacionServidor(ejecutor: Ficticio(ok, pausa: .seconds(5)))
        async let espera = colgado.confirmar(servidor: "vpn.nueve.example", trust: "system")
        try? await Task.sleep(for: .milliseconds(50))
        colgado.olvidar()
        let liberado = await espera
        precondition(liberado == nil && colgado.estado == .inactiva)
    }
}
