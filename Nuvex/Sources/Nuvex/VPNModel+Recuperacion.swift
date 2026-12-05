import AppKit

/// Recuperación automática: solo de una caída confirmada, con red, ayudante
/// y datos vigentes, sin abrir diálogos y un intento por conexión.
extension VPNModel {
    /// Volver la red o despertar invalida lo que se sabía del túnel. Primero se
    /// reconcilia con una consulta nueva; solo una respuesta válida posterior
    /// puede programar la recuperación de una caída pendiente.
    func actualizarDisponibilidadRed(_ disponible: Bool) {
        let cambio = disponible != redDisponible
        redDisponible = disponible
        if cambio || disponible { marcarReconciliacionPendiente() }
    }

    /// Recupera solo una conexión cuya caída se confirmó. No instala el
    /// ayudante ni abre diálogos del Llavero en segundo plano.
    func programarRecuperacion(_ vpn: VPNStatus) -> Bool {
        let activada = permiteRecuperacion()
        let disponible = redDisponible && errorConsulta == nil && !vpn.connected && vpn.enabled && vpn.configured && vpn.helperReady
            && generacionConsultada == generacionRed
            && configuracionCargada && errorCargaConfiguracion == nil && !cargandoConfiguracion
            && passwordStatuses[vpn.id] == .saved && credencialVigente(vpn.id)
            && !guardandoConfiguracion && !instalandoAyudante && !conexionEnCurso(vpn.id)
            && !desconectando.contains(vpn.id) && !caidas.desconexionSolicitada(vpn.id)
        guard activada, disponible, recuperacion.puedeIntentar(vpn.id),
              !recuperando.contains(vpn.id) else { return false }
        guard let caida = desconexiones[vpn.id] else { return false }
        recuperando.insert(vpn.id)
        generacionRecuperacion[vpn.id] = generacionRed
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.ejecutarRecuperacionProgramada(vpn, caida: caida)
        }
        return true
    }

    func ejecutarRecuperacionProgramada(_ vpn: VPNStatus, caida: Date) {
        guard recuperando.contains(vpn.id), desconexiones[vpn.id] == caida else { return }
        recuperando.remove(vpn.id)
        let generacionProgramada = generacionRecuperacion.removeValue(forKey: vpn.id)
        guard permiteRecuperacion(), redDisponible,
              generacionProgramada == generacionRed, generacionConsultada == generacionRed,
              credencialVigente(vpn.id),
              errorConsulta == nil, !guardandoConfiguracion, !instalandoAyudante,
              configuracionCargada, errorCargaConfiguracion == nil, !cargandoConfiguracion,
              !conexionEnCurso(vpn.id), !desconectando.contains(vpn.id),
              let actual = vpns.first(where: { $0.id == vpn.id }), !actual.connected,
              actual.enabled, actual.configured, actual.helperReady,
              passwordStatuses[vpn.id] == .saved,
              profiles.contains(where: { $0.id == vpn.id && $0.enabled }),
              recuperacion.reservar(vpn.id, activada: true, disponible: true) else {
            // La espera no consume el intento si faltó un requisito. Conserva
            // la caída para reevaluarla en otra consulta, pero no pierde el aviso.
            notificarCaidaSiHaceFalta(vpn, fecha: caida)
            return
        }
        caidas.consumirCaida(vpn.id)
        VPNNotifications.shared.clear(id: vpn.id)
        iniciarConexion(actual, automaticamente: true)
    }
}
