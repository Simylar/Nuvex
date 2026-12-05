import AppKit

/// Conectar: requisitos, inicio del intento, resolución de su resultado y
/// entradas desde el aviso, el guardado y los enlaces `nuvex://`.
extension VPNModel {
    /// La acción del botón circular de cada fila.
    func alternar(_ vpn: VPNStatus) {
        switch estado(vpn) {
        case .conectada: desconectar(vpn)
        case .conectando: break
        case .desconectada, .error: conectar(vpn)
        }
    }

    /// `desdeAsistente`: lo pidió un asistente o la Terminal (`nuvex`), que no
    /// esperan diálogos nuevos de macOS antes de llamar al servidor.
    func conectar(_ vpn: VPNStatus, desdeAsistente: Bool = false) {
        // Sin perfiles y vínculos cargados no se sabe para qué destino es la
        // contraseña guardada.
        guard configuracionCargada, errorCargaConfiguracion == nil,
              profiles.contains(where: { $0.id == vpn.id }) else {
            ultimoError = "Espera a que se carguen tus conexiones antes de conectar."
            return
        }
        guard errorConsulta == nil else {
            avisar("Vuelve a comprobar el estado antes de conectar.", accion: .comprobarEstado)
            refrescar()
            return
        }
        guard !vpn.connected, estado(vpn) != .conectando,
              !desconectando.contains(vpn.id), !instalandoAyudante else { return }
        // Conectar por cuenta propia borra quién conectó o desconectó antes;
        // si lo pidió un asistente, `ControlRemoto` lo anota al confirmarse.
        autorias.removeValue(forKey: vpn.id)
        autoriasPendientes.removeValue(forKey: vpn.id)
        recuperando.remove(vpn.id)
        recuperacion.permitirNuevoIntento(vpn.id)
        caidas.retirarSolicitud(vpn.id)
        guard !guardandoConfiguracion else {
            ultimoError = "Espera a que termine de guardarse la configuración antes de conectar."
            return
        }
        guard vpn.enabled, vpn.configured else {
            estados[vpn.id] = .error(Fallo(titulo: "Falta configurar la conexión",
                                           detalle: "Completa el servidor y el usuario en Ajustes.",
                                           accion: .ajustes("Completar…"), codigo: .incompleta))
            return
        }
        guard credencialVigente(vpn.id) else {
            estados[vpn.id] = .error(.credencialDeOtroDestino)
            return
        }
        guard estado(vpn) != .conectando else { return }
        caidas.olvidar(vpn.id)
        canceladas.remove(vpn.id)
        cancelacionesSinConfirmar.remove(vpn.id)
        if !vpn.helperReady {
            instalarAyudante(conectarDespues: vpn)
            return
        }
        iniciarConexion(vpn, desdeAsistente: desdeAsistente)
    }

    func iniciarConexion(_ vpn: VPNStatus, automaticamente: Bool = false, desdeAsistente: Bool = false) {
        guard estado(vpn) != .conectando else { return }
        intentosIniciados[vpn.id, default: 0] &+= 1
        let inicioIntento = Date()
        caidas.nuevoIntento(vpn.id)
        let usoCorreo = prepararUsoCorreo(para: vpn.id) { mensaje in
            Task { await CuentaGoogle.shared.moverCorreoUsado(mensaje) }
        }
        sinCodigoPorConfirmar[vpn.id] = nil
        lecturaPorConfirmar[vpn.id] = nil
        estados[vpn.id] = .conectando
        inicioConexion[vpn.id] = inicioIntento
        canceladas.remove(vpn.id)
        cancelacionesSinConfirmar.remove(vpn.id)
        cancelando.remove(vpn.id)
        ultimoError = nil
        #if DEBUG
        if esMuestra { return }
        #endif
        IntentosConexion.preparar(vpn.id)
        Task.detached(priority: .userInitiated) {
            let peticion = PeticionCodigoIntento()
            // Un asistente o Terminal no esperan diálogos de macOS: si hace
            // falta la persona, el intento termina y lo explica.
            let resultado = await Self.conectarProceso(id: vpn.id, name: vpn.name,
                                                       sinInteraccion: automaticamente || desdeAsistente,
                antesDeConectar: { vigente in
                    // Ni una recuperación automática ni un asistente abren
                    // diálogos nuevos: la ventana del código ofrece Permitir….
                    guard !automaticamente, !desdeAsistente else { return }
                    await self.prepararLecturaCorreo(vpn.id, vigente: vigente)
                },
                alPedirCodigo: {
                    peticion.pidio = true
                    peticion.pedidoEn = Date()
                    self.registrarPeticionCodigo(vpn.id, intento: inicioIntento)
                },
                alEntregarCodigo: { entrega in
                    peticion.llegadaCorreo = entrega.llegada
                    usoCorreo.registrarEntrega(entrega.mensaje)
                })
            await MainActor.run {
                self.finalizarIntentoConexion(vpn, inicioIntento: inicioIntento, resultado: resultado,
                                              usoCorreo: usoCorreo, automaticamente: automaticamente,
                                              pidioCodigo: peticion.pidio,
                                              lecturaCorreo: peticion.lecturaCorreo)
            }
        }
    }

    func finalizarIntentoConexion(_ vpn: VPNStatus, inicioIntento: Date,
                                  resultado: Result<Void, ErrorVPN>, usoCorreo: UsoCorreoGmail,
                                  automaticamente: Bool = false, pidioCodigo: Bool = false,
                                  lecturaCorreo: LecturaCorreoIntento? = nil) {
        let id = vpn.id
        let final: ResolucionIntento.Final
        switch resultado {
        case .success: final = .exito
        case .failure(let e) where e.fallo == .cancelacionSinConfirmar: final = .cancelacionSinConfirmar
        case .failure(let e) where e.fallo?.codigo == .cancelada: final = .cancelada
        case .failure: final = .fallo
        }
        func contexto() -> ResolucionIntento.Contexto {
            .init(usoVigente: usosCorreo[id] === usoCorreo, desconectando: desconectando.contains(id),
                  intentoVigente: VigenciaIntentoConexion.corresponde(inicioIntento, al: inicioConexion[id]),
                  sinIntento: inicioConexion[id] == nil, conectadaConfirmada: estados[id] == .conectada,
                  cancelada: canceladas.contains(id))
        }
        guard contexto().usoVigente else { usoCorreo.cancelar(); return }
        // El resultado de este intento resuelve la cancelación pedida, salvo
        // que siga en marcha una detención aparte: esa la resuelve su `stop`.
        if !desconectando.contains(id) { cancelando.remove(id) }
        if case .failure(let e) = resultado, let consulta = e.detencionConfirmada,
           ResolucionIntento.aplicaDetencion(contexto()) {
            // Invalida las consultas anteriores a la detención: ninguna puede
            // volver a mostrar conectado un túnel ya detenido.
            _ = aplicarDesconexionConfirmada(id, consulta: .init(salida: consulta.salida, error: "",
                                                                 codigo: consulta.codigo))
        }
        switch ResolucionIntento.decidir(final, contexto()) {
        case .reemplazado:
            usoCorreo.cancelar()
            return
        case .confirmadoAntes:
            // El servidor aceptó la contraseña sin pedir un código y el túnel
            // ya está confirmado: la sección del código deja de mostrarse.
            if !pidioCodigo { registrarPeticionCodigo(id, pide: false) }
            if let lecturaCorreo { registrarLecturaCorreo(id, segundos: lecturaCorreo.segundos) }
            usoCorreo.confirmarProceso()
            refrescar()
            return
        case .cancelacionSinConfirmarTardia:
            usoCorreo.cancelar()
            registrarCancelacionSinConfirmar(id)
            refrescar()
            return
        case .canceladaTardia:
            usoCorreo.cancelar()
            canceladas.insert(id)
            return
        case .sinEfecto:
            usoCorreo.cancelar()
            return
        case .esperarConfirmacion:
            if !pidioCodigo { sinCodigoPorConfirmar[id] = inicioIntento }
            if let lecturaCorreo { lecturaPorConfirmar[id] = (inicioIntento, lecturaCorreo.segundos) }
            usoCorreo.confirmarProceso()
            // El ayudante ya vio el túnel activo, pero el estado público
            // se confirma con `list`. Se conserva «conectando» para no
            // abrir un hueco falso de «desconectada» entre ambas cosas.
            reconexionesDesdeAviso.remove(id)
            agotarConfirmacionSiNoAparece(vpn, intento: inicioIntento)
        case .cancelacionSinConfirmar:
            usoCorreo.cancelar()
            inicioConexion.removeValue(forKey: id)
            reconexionesDesdeAviso.remove(id)
            registrarCancelacionSinConfirmar(id)
        case .cancelada:
            usoCorreo.cancelar()
            inicioConexion.removeValue(forKey: id)
            estados.removeValue(forKey: id)
            reconexionesDesdeAviso.remove(id)
            canceladas.insert(id)
        case .error:
            guard case .failure(let e) = resultado else { return }
            usoCorreo.cancelar()
            inicioConexion.removeValue(forKey: id)
            let fallo = Fallo.conHuellaFijada(e.falloParaFila, trust: profiles.first { $0.id == id }?.trust)
            estados[id] = .error(fallo)
            if fallo.accion == .ninguna { programarComprobacion(id) }
            let avisarAutomaticamente = automaticamente &&
                (EntornoNuvex.defaults.object(forKey: "avisarDesconexion") as? Bool ?? true)
            if reconexionesDesdeAviso.remove(id) != nil || avisarAutomaticamente {
                VPNNotifications.shared.reconexionFallida(id: id, name: vpn.name, fallo: fallo)
            }
        }
        refrescar()
    }

    /// Un `list` normal confirma el túnel en milisegundos. Si el motor deja de
    /// responder después de informar éxito, se termina con un error explícito
    /// en lugar de mantener «conectando» indefinidamente.
    private func agotarConfirmacionSiNoAparece(_ vpn: VPNStatus, intento: Date) {
        Task { [weak self] in
            try? await Task.sleep(for: UsoCorreoGmail.esperaConfirmacion)
            guard let self,
                  VigenciaIntentoConexion.corresponde(intento, al: self.inicioConexion[vpn.id]),
                  self.estados[vpn.id] == .conectando else { return }
            self.usosCorreo[vpn.id]?.cancelar()
            self.inicioConexion.removeValue(forKey: vpn.id)
            self.estados[vpn.id] = .error(Fallo(
                titulo: "No se pudo confirmar el estado",
                detalle: "El ayudante informó que el túnel inició, pero Nuvex no pudo confirmarlo al consultar su estado.",
                accion: .ninguna))
            self.refrescar()
            self.programarComprobacion(vpn.id)
        }
    }

    func conexionEnCurso(_ id: String) -> Bool {
        recuperando.contains(id) || inicioConexion[id] != nil || estados[id] == .conectando || SolicitudCodigo.abiertas[id] != nil
    }

    func conectar(id: String) {
        guard let vpn = vpns.first(where: { $0.id == id }) else { return }
        conectar(vpn)
    }

    /// El ayudante acaba de confirmar este guardado; no se exige esperar al
    /// siguiente sondeo para iniciar. El túnel sigue confirmándose con `list`.
    func conectarTrasGuardar(id: String, resultado: ResultadoGuardado) {
        guard resultado.completo, resultado.confirmaImportacion([id]),
              let perfil = profiles.first(where: { $0.id == id }), perfil.enabled else { return }
        let ayudanteConfirmado = resultado.resumen.ayudante == .hecho || ayudanteListo == true
        guard ayudanteConfirmado else {
            estados[id] = .error(Fallo(titulo: "Falta preparar la conexión",
                detalle: "Tus datos están guardados. Pulsa Conectar para autorizar el ayudante de red.",
                accion: .reintentar("Conectar"), codigo: .ayudante))
            return
        }
        let anterior = vpns.first(where: { $0.id == id })
        // La lista anterior puede seguir reflejando el ayudante previo al guardado.
        let actual = VPNStatus(id: id, name: perfil.name, connected: anterior?.connected ?? false,
            pid: anterior?.pid ?? 0, ip: anterior?.ip ?? "", iface: anterior?.iface ?? "", networks: anterior?.networks ?? [],
            enabled: perfil.enabled, configured: Validacion.motivo(perfil) == nil, helperReady: true,
            inicio: anterior?.inicio)
        conectar(actual)
    }

    func solicitarDesdeEnlace(_ url: URL) {
        guard url.scheme == "nuvex", url.host == "connect" else { return }
        let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil else { return }
        if let vpn = vpns.first(where: { $0.id == id }) { confirmarConexionExterna(vpn) }
        else { conexionPendiente = id; refrescar() }
    }

    func confirmarConexionExterna(_ vpn: VPNStatus) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "¿Conectar a «\(vpn.name)»?"
        alert.informativeText = "Otra app o un enlace pidió iniciar esta VPN con Nuvex."
        alert.addButton(withTitle: "Conectar")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn { conectar(vpn) }
    }
}
