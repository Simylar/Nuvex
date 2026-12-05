import AppKit

/// Detener un túnel: cancelar un intento en curso y desconectar uno activo,
/// con su plazo, reintento y confirmación compartida.
extension VPNModel {
    /// Cancela un intento de conexión en curso. Detiene el túnel a medio
    /// establecer; las VPN ya conectadas no se tocan.
    func cancelarConexion(_ id: String) {
        if recuperando.remove(id) != nil {
            // La desconexión explícita debe impedir que otro cambio de red
            // vuelva a programar la recuperación de esta misma caída.
            caidas.olvidar(id)
            canceladas.insert(id)
            VPNNotifications.shared.clear(id: id)
            return
        }
        // La operación real prevalece sobre la representación visual: si un
        // error de consulta cambió la fila, la espera de OTP aún debe poder
        // cancelarse y limpiar su proceso.
        guard conexionEnCurso(id) else { return }
        usosCorreo[id]?.cancelar()
        // Un intento cancelado no cuenta como lectura correcta aunque una
        // consulta vea el túnel antes de detenerlo.
        lecturaPorConfirmar[id] = nil
        Log.escribir("cancelando el intento de conectar \(id)")
        SolicitudCodigo.abiertas[id]?.cancelar()
        switch IntentosConexion.cancelar(id) {
        case .antesDelProceso:
            inicioConexion.removeValue(forKey: id)
            estados.removeValue(forKey: id)
            reconexionesDesdeAviso.remove(id)
            canceladas.insert(id)
            refrescar()
            return
        case .procesoEnCurso:
            cancelando.insert(id)
            return
        case .noEncontrado:
            break
        }
        // El proceso puede haber terminado justo antes de que `list` confirme
        // el túnel. En ese intervalo ya no hay proceso que cancelar: se detiene
        // explícitamente el túnel que acaba de iniciar.
        guard desconectando.insert(id).inserted else { return }
        cancelando.insert(id)
        Task.detached(priority: .userInitiated) {
            let detencion = try? Self.ejecutar(args: ["stop", id])
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.desconectando.remove(id)
                self.cancelando.remove(id)
                self.inicioConexion.removeValue(forKey: id)
                if self.aplicarDesconexionConfirmada(id, consulta: consulta) {
                    self.canceladas.insert(id)
                } else {
                    let detalle = detencion?.error.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.registrarCancelacionSinConfirmar(id, detalle: detalle?.isEmpty == false ? detalle : nil)
                }
                self.refrescar()
            }
        }
    }

    /// La persona pidió cancelar y no se confirmó la detención. El error queda
    /// en la fila si el túnel no aparece y en el aviso general si sigue activo,
    /// donde `estado(_:)` muestra la conexión real.
    func registrarCancelacionSinConfirmar(_ id: String, detalle: String? = nil) {
        let fallo = detalle.map { Fallo(titulo: Fallo.cancelacionSinConfirmar.titulo, detalle: $0, accion: .ninguna) }
            ?? Fallo.cancelacionSinConfirmar
        cancelacionesSinConfirmar.insert(id)
        estados[id] = .error(fallo)
        ultimoError = "\(fallo.titulo). \(fallo.detalle)"
        programarComprobacion(id)
    }

    func desconectar(_ vpn: VPNStatus) {
        guard let intento = comenzarDesconexion(vpn) else { return }
        Task.detached(priority: .userInitiated) {
            let resultado = try? Self.ejecutar(args: ["stop", vpn.id])
            let consulta = try? Self.ejecutar(args: ["list"])
            await MainActor.run {
                self.terminarDesconexion(vpn, intento: intento, resultado: resultado, consulta: consulta)
            }
        }
    }

    /// Registra un intento de desconexión y su plazo; nil si es un duplicado.
    /// Una desconexión atascada admite un reintento aunque la anterior siga
    /// en curso.
    func comenzarDesconexion(_ vpn: VPNStatus) -> Int? {
        let reintento = desconexionesAtascadas.contains(vpn.id)
        guard reintento || (!caidas.desconexionSolicitada(vpn.id) && !desconectando.contains(vpn.id)) else { return nil }
        desconectando.insert(vpn.id)
        desconexionesAtascadas.remove(vpn.id)
        autorias.removeValue(forKey: vpn.id)
        contadorDesconexiones += 1
        let intento = contadorDesconexiones
        intentosDesconexion[vpn.id] = intento
        usosCorreo[vpn.id]?.cancelar()
        recuperando.remove(vpn.id)
        caidas.solicitarDesconexion(vpn.id)
        let plazo = plazoDesconexion
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(plazo))
            guard let self, self.intentosDesconexion[vpn.id] == intento, self.desconectando.contains(vpn.id) else { return }
            self.desconexionesAtascadas.insert(vpn.id)
            Log.escribir("desconexion estado=atascada plazo_s=\(Int(plazo))")
        }
        return intento
    }

    /// Resultado de un intento de desconexión. Uno confirmado vale aunque lo
    /// haya relevado un reintento; uno fallido solo cuenta si es el vigente.
    func terminarDesconexion(_ vpn: VPNStatus, intento: Int, resultado: Resultado?, consulta: Resultado?) {
        let vigente = intentosDesconexion[vpn.id] == intento
        // Si ya no hay desconexión pendiente (otro intento o un sondeo la
        // resolvió y quizá se volvió a conectar), este resultado no aplica.
        guard desconectando.contains(vpn.id) else { refrescar(); return }
        if aplicarDesconexionConfirmada(vpn.id, consulta: consulta) {
            desconectando.remove(vpn.id)
            desconexionesAtascadas.remove(vpn.id)
            intentosDesconexion.removeValue(forKey: vpn.id)
        } else if vigente {
            desconectando.remove(vpn.id)
            desconexionesAtascadas.insert(vpn.id)
            caidas.retirarSolicitud(vpn.id)
            let detail = resultado?.error.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            avisar(detail.isEmpty ? "No se pudo confirmar la desconexión de «\(vpn.name)»." : detail,
                   accion: .desconectar(vpn.id))
        }
        refrescar()
    }

    /// Cancelar un túnel recién iniciado y desconectar uno activo deben
    /// invalidar por igual cualquier consulta anterior a su detención.
    func aplicarDesconexionConfirmada(_ id: String, consulta: Resultado?) -> Bool {
        guard let consulta,
              EstadoMotor.confirmaDesconexion([id], codigo: consulta.codigo, salida: consulta.salida),
              let datos = consulta.salida.data(using: .utf8),
              let lista = try? JSONDecoder().decode([VPNStatus].self, from: datos),
              let estado = lista.first(where: { $0.id == id }) else { return false }
        revisionEstado += 1
        if let indice = vpns.firstIndex(where: { $0.id == id }) { vpns[indice] = estado }
        caidas.confirmarDesconexion(id)
        recuperando.remove(id)
        inicioConexion.removeValue(forKey: id)
        cancelacionesSinConfirmar.remove(id)
        estados[id] = .desconectada
        return true
    }
}
