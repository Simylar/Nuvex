import AppKit

/// Preparación del ayudante de red (`install-helper`) y su resultado en el
/// aviso, la fila y el resumen del guardado.
extension VPNModel {
    func instalarAyudante(desdeGuardado: Bool = false, conectarDespues vpn: VPNStatus? = nil,
                         errorPrevio: String? = nil,
                         alTerminar: (@MainActor @Sendable (ResumenGuardado.Paso) -> Void)? = nil) {
        guard !guardandoConfiguracion else {
            alTerminar?(.pendiente("Espera a que termine de guardarse la configuración antes de preparar el ayudante."))
            return
        }
        guard !instalandoAyudante else {
            if desdeGuardado { resumenGuardado?.ayudante = .pendiente("Nuvex lo preparará la próxima vez que conectes.") }
            alTerminar?(.pendiente("La preparación del ayudante sigue en curso."))
            return
        }
        instalandoAyudante = true
        mensajeAyudante = nil
        ultimoError = errorPrevio
        Task.detached(priority: .utility) {
            do {
                let result = try Self.ejecutar(args: ["install-helper"])
                await MainActor.run {
                    self.instalandoAyudante = false
                    self.mensajeAyudante = result.codigo == 0
                        ? result.salida.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                    let detail = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "nuvex: ", with: "")
                    // Primera frase para la persona; el detalle técnico queda
                    // en «Detalles del problema» y en el registro.
                    if result.codigo != 0 { Log.escribir("install-helper codigo=\(result.codigo) \(detail)") }
                    let installError = detail.isEmpty ?
                        "No se pudo preparar el ayudante de red. Vuelve a intentarlo." :
                        "No se pudo preparar el ayudante de red. \(detail)."
                    if result.codigo == 0 {
                        self.ultimoError = errorPrevio
                    } else {
                        self.avisar([errorPrevio, installError].compactMap { $0 }.joined(separator: " "),
                                    accion: .prepararAyudante)
                    }
                    if desdeGuardado {
                        self.mensajeConfiguracion = result.codigo == 0 ? "Cambios guardados y aplicados." :
                            "La configuración se guardó; el ayudante se actualizará al conectar."
                        self.resumenGuardado?.ayudante = result.codigo == 0 ? .hecho
                            : .fallo(installError + " Nuvex volverá a pedirlo al conectar.")
                    }
                    if result.codigo != 0, let vpn {
                        self.estados[vpn.id] = .error(Fallo(titulo: "No se preparó el ayudante",
                                                            detalle: installError,
                                                            accion: .reintentar("Reintentar")))
                    }
                    self.refrescar()
                    if result.codigo == 0, let vpn {
                        self.iniciarConexion(vpn)
                    }
                    alTerminar?(result.codigo == 0 ? .hecho : .fallo(installError))
                }
            } catch {
                await MainActor.run {
                    self.instalandoAyudante = false
                    self.avisar([errorPrevio, error.localizedDescription].compactMap { $0 }.joined(separator: " "),
                                accion: .prepararAyudante)
                    if desdeGuardado {
                        self.mensajeConfiguracion = "La configuración se guardó; el ayudante se actualizará al conectar."
                        self.resumenGuardado?.ayudante = .fallo(error.localizedDescription)
                    }
                    alTerminar?(.fallo(error.localizedDescription))
                }
            }
        }
    }
}
