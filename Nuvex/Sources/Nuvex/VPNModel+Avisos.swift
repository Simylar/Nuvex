import AppKit

/// Avisos para la persona: anuncios de VoiceOver, aviso general con su
/// acción, notificación de caídas, autoría de los asistentes y apertura de
/// lo que corrige cada problema.
extension VPNModel {
    /// Agrupa los cambios de un mismo ciclo y anuncia solo los importantes.
    func programarAnuncios() {
        guard !anunciosProgramados else { return }
        anunciosProgramados = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.anunciosProgramados = false
                self.anunciarCambiosImportantes()
            }
        }
    }

    private func anunciarCambiosImportantes() {
        #if DEBUG
        if esMuestra { return }
        #endif
        var textos: [String] = []
        for vpn in vpnsVisibles {
            let nuevo = estadoEfectivo(vpn)
            let anterior = estadosAnunciados.updateValue(nuevo, forKey: vpn.id)
            // El primer estado observado al abrir la app no es un cambio.
            guard anterior != nil,
                  let texto = EstadoEfectivo.anuncio(de: anterior, a: nuevo, nombre: vpn.name) else { continue }
            textos.append(texto)
        }
        guard !textos.isEmpty, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: textos.joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func notificarCaidaSiHaceFalta(_ vpn: VPNStatus, fecha: Date) {
        guard caidas.marcarAvisada(vpn.id, fecha: fecha) else { return }
        notificarDesconexion(vpn, fecha)
    }

    func avisar(_ texto: String?, accion: AccionAviso?) {
        fijandoAviso = true
        ultimoError = texto
        accionAviso = texto == nil ? nil : accion
        fijandoAviso = false
    }

    /// Abre lo que corrige el problema de la conexión: el campo concreto o,
    /// si el almacén no se puede leer, General.
    func abrirCorreccion(_ id: String?) {
        guard let id, let vpn = vpns.first(where: { $0.id == id }) else {
            AperturaAjustes.abrir(self, conexion: id)
            return
        }
        let efectivo = estadoEfectivo(vpn)
        if case .error(let fallo) = efectivo, fallo.codigo == .almacen {
            AperturaAjustes.abrir(self, pagina: .general)
            return
        }
        AperturaAjustes.abrir(self, conexion: id, campo: efectivo.campo(perfil: profiles.first { $0.id == id }))
    }

    func reconectarDesdeAviso(_ id: String) {
        guard let vpn = vpns.first(where: { $0.id == id }) else { return }
        reconexionesDesdeAviso.insert(id)
        conectar(vpn)
        // conectar(_:) puede rechazarlo sin intentarlo (por ejemplo, sin servidor).
        let enCurso = estados[id] == .conectando || instalandoAyudante
        if !enCurso, case .error(let fallo) = estados[id] {
            reconexionesDesdeAviso.remove(id)
            VPNNotifications.shared.reconexionFallida(id: id, name: vpn.name, fallo: fallo)
        }
    }

    /// El intento en curso lo pidió `origen`: al confirmarse el túnel se
    /// anota «Conectada por…».
    func atribuirIntento(_ id: String, origen: String) {
        guard Autoria.registrable(origen) else { return }
        autoriasPendientes[id] = origen
    }

    /// Un asistente conectó o desconectó la VPN (solo Codex y Claude Code).
    func registrarAutoria(_ id: String, _ accion: Autoria.Accion, origen: String, fecha: Date = Date()) {
        guard Autoria.registrable(origen) else { autorias.removeValue(forKey: id); return }
        autorias[id] = Autoria(accion: accion, origen: origen, fecha: fecha)
    }

    /// Abrir el panel cuenta como haber visto las caídas actuales: el icono
    /// deja de avisar, la fila conserva Reconectar.
    func marcarCaidasVistas() { caidas.marcarVistas() }

    /// Descarta el aviso de caída o el error de una fila.
    func descartarAviso(_ id: String) {
        recuperando.remove(id)
        caidas.olvidar(id)
        if case .error = estados[id] { estados.removeValue(forKey: id) }
    }
}
