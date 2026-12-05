import AppKit

/// Estado observado de las conexiones: sondeo con `list`, vigencia de cada
/// respuesta, transiciones, reconciliación tras cambios de red y
/// comprobación de estados dudosos.
extension VPNModel {
    /// Idempotente: se llama al crear el modelo y tambien al abrir el panel.
    /// Debe arrancar al lanzar la app, no al abrir el menu, porque el icono de
    /// la barra ya refleja el estado antes de que el usuario haga clic.
    func arrancar() {
        guard timer == nil else { refrescar(); return }
        refrescar()
        let configured = EntornoNuvex.defaults.object(forKey: "intervaloRevision") as? Int ?? 5
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(max(2, min(60, configured))), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refrescar() }
        }
    }

    func actualizarIntervalo() {
        timer?.invalidate()
        timer = nil
        arrancar()
    }

    var hayAlgunaConectada: Bool { vpns.contains { $0.connected } }
    var conectadas: Int { vpns.filter { $0.connected }.count }
    var hayConectando: Bool { estados.values.contains(.conectando) }
    /// Conteo compartido por la cabecera del panel y la descripción del icono.
    /// Incluye un intento recién guardado que aún no llegó en el sondeo.
    var conteoPanel: (conectadas: Int, conectando: Int, desconectando: Int) {
        let ids = Set(vpns.map(\.id)).union(estados.keys)
        // Una desconexión sin confirmar sigue contando como «desconectando».
        return Formato.conteoPanel(
            conectadas: Set(vpns.filter(\.connected).map(\.id)),
            conectando: ids.filter { estado(id: $0) == .conectando || recuperando.contains($0) },
            desconectando: desconectando.union(desconexionesAtascadas))
    }
    /// Hay una operación que un reinicio de la app interrumpiría.
    var ocupado: Bool {
        hayConectando || !esperandoCodigo.isEmpty || !desconectando.isEmpty || !recuperando.isEmpty
            || guardandoConfiguracion || instalandoAyudante
    }
    var motivoBloqueoActualizacion: String {
        if guardandoConfiguracion { return "Esperando a que termine de guardar la configuración…" }
        if instalandoAyudante { return "Esperando a que termine la preparación del ayudante de red…" }
        if !esperandoCodigo.isEmpty { return "Esperando a que termine la verificación de una conexión…" }
        if !desconectando.isEmpty { return "Esperando a que termine la desconexión en curso…" }
        if !recuperando.isEmpty { return "Esperando a que termine la recuperación de la conexión…" }
        return "Esperando a que termine la conexión en curso…"
    }
    /// El icono de la barra muestra «!» (ver `IconoBarra.Entrada.requiereAtencion`).
    var requiereAtencion: Bool {
        entradaIcono(requierePermiso: SaludNuvex.shared.requierePermiso, cuenta: .shared).requiereAtencion
    }
    /// Las conexiones desactivadas se conservan pero no aparecen en el panel.
    var vpnsVisibles: [VPNStatus] { vpns.filter(\.enabled) }
    var ayudanteListo: Bool? { vpns.first?.helperReady }

    /// Dos o más VPN activas administran a la vez las rutas o el DNS. Nombra
    /// las conexiones y ofrece las opciones de la última de la lista.
    var avisoConvivencia: (texto: String, id: String, nombre: String)? {
        let activeIds = Set(vpns.filter { $0.connected }.map(\.id))
        guard activeIds.count > 1 else { return nil }
        let activeProfiles = profiles.filter { activeIds.contains($0.id) }
        let rutas = activeProfiles.filter(\.manageRoutes)
        let dns = activeProfiles.filter(\.manageDNS)
        var shared: [String] = []
        if rutas.count > 1 { shared.append("las rutas") }
        if dns.count > 1 { shared.append("el DNS") }
        let implicadas = activeProfiles.filter { (rutas.count > 1 && $0.manageRoutes) || (dns.count > 1 && $0.manageDNS) }
        guard !shared.isEmpty, let ultima = implicadas.last else { return nil }
        let citadas = implicadas.map { "«\($0.name)»" }
        let nombres = citadas.dropLast().joined(separator: ", ") + " y " + citadas[citadas.count - 1]
        return ("\(nombres) administran \(shared.joined(separator: " y ")) a la vez. Si sus redes se superponen, cambia las opciones de una de ellas.",
                ultima.id, ultima.name)
    }

    func estado(_ vpn: VPNStatus) -> EstadoUI {
        if let e = estados[vpn.id], e == .conectando { return .conectando }
        if vpn.connected { return .conectada }
        if let e = estados[vpn.id], case .error = e { return e }
        return .desconectada
    }

    func estado(id: String) -> EstadoUI {
        guard let vpn = vpns.first(where: { $0.id == id }) else { return estados[id] ?? .desconectada }
        return estado(vpn)
    }

    /// Motivo por el que el estado no está confirmado, o nil si la última
    /// consulta fue válida.
    var motivoSinComprobar: EstadoEfectivo.Motivo? {
        guard errorConsulta != nil else { return reconciliando && comprobacionVisible ? .comprobando : nil }
        return falloConsulta == .ayudanteNoResponde ? .ayudanteNoResponde : .consultaFallida
    }

    /// Estado que debe coincidir antes y después de leer contraseñas para exportar.
    func instantaneaExportacion(_ ids: Set<String>) -> ExportacionCoherente.Instantanea {
        .init(perfiles: profiles.filter { ids.contains($0.id) },
              vinculos: vinculos.filter { ids.contains($0.key) },
              guardados: guardadosIniciados, guardando: guardandoConfiguracion)
    }

    /// La contraseña guardada se escribió para el destino actual del perfil.
    func credencialVigente(_ id: String) -> Bool {
        guard let perfil = profiles.first(where: { $0.id == id }) else { return true }
        return VinculoCredencial.vigente(perfil: perfil, vinculo: vinculos[id])
    }

    /// Interpretación única del estado de una conexión (ver `EstadoEfectivo`).
    /// `sinPlazo`: Terminal no aplica el plazo visual de `comprobacionVisible`;
    /// durante un cambio de red ninguna conexión se le presenta con datos
    /// anteriores.
    func estadoEfectivo(_ vpn: VPNStatus, sinPlazo: Bool = false) -> EstadoEfectivo {
        let consulta = sinPlazo && errorConsulta == nil && reconciliando ? .comprobando : motivoSinComprobar
        return EstadoEfectivo.calcular(.init(
            estado: estado(vpn), configurada: vpn.configured, ayudanteListo: vpn.helperReady,
            contrasena: passwordStatuses[vpn.id], credencialVigente: credencialVigente(vpn.id),
            consulta: consulta, desconectando: desconectando.contains(vpn.id),
            desconexionAtascada: desconexionesAtascadas.contains(vpn.id),
            esperandoCodigo: esperandoCodigo.contains(vpn.id), recuperando: recuperando.contains(vpn.id),
            conectandoDesde: inicioConexion[vpn.id], caida: desconexiones[vpn.id],
            caidaAlSuspender: caidas.caidaAlSuspender(vpn.id), inicioTunel: vpn.inicio))
    }

    /// La tarea que tiene sentido revisar al reabrir; no inicia una conexión.
    var conexionParaReabrir: String? {
        ReaperturaNuvex.conexion(perfiles: profiles, efectivos: Dictionary(uniqueKeysWithValues:
            vpns.map { ($0.id, estadoEfectivo($0)) }))
    }

    // MARK: Consulta de estado

    /// Una consulta de `list` en curso y lo que había al iniciarla.
    struct ConsultaEnCurso {
        let numero: Int
        let revision: Int
        let generacion: Int
        let consultasCorreo: [String: UUID]
    }

    func refrescar() {
        #if DEBUG
        if esMuestra { consultasTerminadas &+= 1; return }
        #endif
        guard let consulta = comenzarConsulta() else { return }
        Task.detached(priority: .utility) {
            let interpretada: Result<[VPNStatus], ConsultaEstadoMotor.Fallo>
            do {
                let resultado = try Self.ejecutar(args: ["list"])
                interpretada = ConsultaEstadoMotor.interpretar(codigo: resultado.codigo, salida: resultado.salida,
                                                                error: resultado.error)
                if case .failure = interpretada {
                    Log.escribir("consulta estado=no_confirmado codigo=\(resultado.codigo) bytes_salida=\(resultado.salida.utf8.count) bytes_error=\(resultado.error.utf8.count)")
                }
            } catch {
                Log.escribir("fallo al ejecutar el motor: \(error)")
                interpretada = .failure(.respuestaNoValida("No se pudo consultar el estado de las conexiones."))
            }
            let completada = interpretada.map { DetallesTunel.completar($0) }
            await MainActor.run { self.aplicarRespuesta(consulta, completada) }
        }
    }

    /// nil si ya hay una consulta en curso: se encadena otra al terminar.
    func comenzarConsulta() -> ConsultaEnCurso? {
        guard !refrescando else {
            refrescoPendiente = true
            return nil
        }
        refrescando = true
        consultasIniciadas &+= 1
        return ConsultaEnCurso(numero: consultasIniciadas, revision: revisionEstado, generacion: generacionRed,
                               consultasCorreo: usosCorreo.compactMapValues { $0.consultaPendiente })
    }

    /// Aplica la respuesta solo si sigue vigente: iniciada después de la última
    /// desconexión confirmada y del último cambio de red o despertar. Una
    /// respuesta obsoleta, válida o fallida, no toca filas, avisos, caídas,
    /// túneles ni correos, y no cuenta como respuesta para Terminal.
    func aplicarRespuesta(_ consulta: ConsultaEnCurso, _ resultado: Result<[VPNStatus], ConsultaEstadoMotor.Fallo>) {
        guard revisionEstado == consulta.revision, generacionRed == consulta.generacion else {
            Log.escribir("consulta estado=descartada motivo=\(generacionRed == consulta.generacion ? "desconexion" : "cambio_red")")
            finalizarRefresco()
            return
        }
        consultaAplicada = max(consultaAplicada, consulta.numero)
        switch resultado {
        case .failure(let fallo):
            // Se conservan los últimos datos conocidos, pero no cuentan
            // como caída ni como éxito: la interfaz los marca sin comprobar.
            aplicarConsultaFallida(fallo)
        case .success(let lista):
            errorConsulta = nil
            falloConsulta = nil
            reconciliando = false
            comprobacionVisible = false
            // Una desconexión atascada cuyo túnel ya no está activo terminó:
            // es la desconexión pedida, no una caída.
            for id in desconexionesAtascadas where lista.first(where: { $0.id == id })?.connected != true {
                desconexionesAtascadas.remove(id)
                desconectando.remove(id)
                intentosDesconexion.removeValue(forKey: id)
                caidas.solicitarDesconexion(id)
            }
            procesarTransiciones(lista, generacion: consulta.generacion)
            vpns = lista
            chequeo?.revisar(self)
            if let id = conexionPendiente, let vpn = lista.first(where: { $0.id == id }) {
                conexionPendiente = nil
                confirmarConexionExterna(vpn)
            }
            aplicarEstadosConsultados(lista, consultasCorreo: consulta.consultasCorreo)
        }
        finalizarRefresco()
    }

    /// Aplica una respuesta válida de list. Una caída cancela únicamente la
    /// revisión consultada o el uso que acababa de observarse conectado.
    func aplicarEstadosConsultados(_ lista: [VPNStatus], consultasCorreo: [String: UUID]) {
        let presentes = Set(lista.map(\.id))
        for (id, consulta) in consultasCorreo where !presentes.contains(id) {
            if usosCorreo[id]?.consultaPendiente == consulta { usosCorreo[id]?.cancelar() }
        }
        for vpn in lista {
            let uso = usosCorreo[vpn.id]
            if vpn.connected {
                if let intento = sinCodigoPorConfirmar.removeValue(forKey: vpn.id),
                   VigenciaIntentoConexion.corresponde(intento, al: inicioConexion[vpn.id]) {
                    registrarPeticionCodigo(vpn.id, pide: false)
                }
                // Con una cancelación en marcha, ver el túnel no lo confirma.
                if let lectura = lecturaPorConfirmar.removeValue(forKey: vpn.id), !cancelando.contains(vpn.id),
                   VigenciaIntentoConexion.corresponde(lectura.intento, al: inicioConexion[vpn.id]) {
                    registrarLecturaCorreo(vpn.id, segundos: lectura.segundos)
                }
                uso?.confirmarTunel(consulta: consultasCorreo[vpn.id])
                estados[vpn.id] = .conectada
                inicioConexion.removeValue(forKey: vpn.id)
            } else {
                if let consulta = consultasCorreo[vpn.id], uso?.consultaPendiente == consulta {
                    uso?.cancelar()
                }
                if estados[vpn.id] == .conectada {
                    uso?.cancelar()
                    estados.removeValue(forKey: vpn.id)
                }
            }
        }
    }

    func aplicarConsultaFallida(_ fallo: ConsultaEstadoMotor.Fallo) {
        errorConsulta = fallo.mensaje
        falloConsulta = fallo
    }

    private func finalizarRefresco() {
        refrescando = false
        consultasTerminadas &+= 1
        programarAnuncios()
        guard refrescoPendiente else { return }
        refrescoPendiente = false
        refrescar()
    }

    /// `generacion` identifica el cambio de red anterior a la consulta; las
    /// pruebas y llamadas directas usan la vigente.
    func procesarTransiciones(_ lista: [VPNStatus], generacion: Int? = nil) {
        if let generacion { generacionConsultada = generacion } else { generacionConsultada = generacionRed }
        let porID = Dictionary(uniqueKeysWithValues: lista.map { ($0.id, $0) })
        let ahora = Date()
        let trasDespertar = ultimoDespertar.map { ahora.timeIntervalSince($0) < Self.ventanaDespertar } ?? false
        for _ in caidas.caducar(ahora: ahora) { Log.escribir("caida estado=caducada") }
        let eventos = caidas.observar(lista.map { ($0.id, $0.connected) },
                                      activosAntes: Set(vpns.filter(\.connected).map(\.id)),
                                      enCurso: { self.conexionEnCurso($0) }, trasDespertar: trasDespertar,
                                      ahora: ahora)
        for evento in eventos {
            switch evento {
            case .conectada(let id):
                if let origen = autoriasPendientes.removeValue(forKey: id) { registrarAutoria(id, .conecto, origen: origen) }
                recuperando.remove(id)
                reconexionesDesdeAviso.remove(id)
                VPNNotifications.shared.clear(id: id)
            case .caida(let id, let fecha):
                guard let vpn = porID[id] else { continue }
                if caidasAnotadas.updateValue(fecha, forKey: id) != fecha {
                    Log.escribir("caida suspension=\(caidas.caidaAlSuspender(id) ? "si" : "no")")
                }
                if !programarRecuperacion(vpn) { notificarCaidaSiHaceFalta(vpn, fecha: fecha) }
            }
        }
    }

    /// Invalida lo que se sabía y la consulta en curso. Varios avisos seguidos
    /// (red, despertar) se agrupan en una sola consulta nueva.
    func marcarReconciliacionPendiente() {
        generacionRed &+= 1
        if !reconciliando {
            // El plazo cuenta desde el primer aviso: una red que cambia sin
            // parar no aplaza indefinidamente la comprobación visible.
            reconciliando = true
            episodioReconciliacion &+= 1
            let episodio = episodioReconciliacion
            DispatchQueue.main.asyncAfter(deadline: .now() + esperaComprobacionVisible) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.reconciliando, self.episodioReconciliacion == episodio else { return }
                    self.comprobacionVisible = true
                }
            }
        }
        guard !reconciliacionProgramada else { return }
        reconciliacionProgramada = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reconciliacionProgramada = false
                self.refrescar()
            }
        }
    }

    /// Botón «Comprobar» de una fila. Un fallo que dejó el túnel en duda se
    /// resuelve consultando su estado real; en otro caso, se refresca todo.
    func comprobarEstado(_ id: String) {
        guard case .error(let fallo) = estados[id], fallo.accion == .ninguna else {
            refrescar()
            return
        }
        guard comprobandoEstados.insert(id).inserted else { return }
        #if DEBUG
        if esMuestra { comprobandoEstados.remove(id); return }
        #endif
        let intento = intentosIniciados[id, default: 0]
        Task.detached(priority: .userInitiated) {
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.comprobandoEstados.remove(id)
                self.resolverEstadoDudoso(id, consulta: consulta, intento: intento)
                self.refrescar()
            }
        }
    }

    /// Tras un fallo que deja el túnel en duda, una sola consulta automática:
    /// si aclara el estado, la persona no tiene nada que descartar.
    func programarComprobacion(_ id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.comprobarEstado(id) }
        }
    }

    /// Aplica la consulta a un fallo en duda: sin túnel, la fila vuelve a
    /// «Desconectada»; con túnel, muestra la conexión real para desconectarla.
    /// Si la consulta no confirma nada, el fallo sigue con «Comprobar».
    @discardableResult
    func resolverEstadoDudoso(_ id: String, consulta: Resultado?, intento: Int? = nil) -> Bool {
        guard case .error(let fallo) = estados[id], fallo.accion == .ninguna,
              intento == nil || intento == intentosIniciados[id, default: 0] else { return false }
        let deCancelacion = ultimoError?.hasPrefix(Fallo.cancelacionSinConfirmar.titulo) == true
        let cancelacionPendiente = cancelacionesSinConfirmar.contains(id)
        if aplicarDesconexionConfirmada(id, consulta: consulta) {
            estados.removeValue(forKey: id)
            // La cancelación quedó confirmada: Terminal la recibe como tal.
            if cancelacionPendiente { canceladas.insert(id) }
            if deCancelacion { avisar(nil, accion: nil) }
            return true
        }
        guard let consulta, consulta.codigo == 0, let datos = consulta.salida.data(using: .utf8),
              let lista = try? JSONDecoder().decode([VPNStatus].self, from: datos),
              let estado = lista.first(where: { $0.id == id }), estado.connected else { return false }
        revisionEstado += 1
        if let indice = vpns.firstIndex(where: { $0.id == id }) { vpns[indice] = estado }
        estados.removeValue(forKey: id)
        if deCancelacion { avisar(nil, accion: nil) }
        return true
    }
}
