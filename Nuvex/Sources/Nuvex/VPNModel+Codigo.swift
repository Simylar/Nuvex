import AppKit
import Combine

/// El código de verificación: enlace de la ventana del código con Gmail y
/// la cuenta de Google, y lo que se aprende de cada intento.
extension VPNModel {
    /// Conecta la ventana del código (`SolicitudCodigo`) y la lectura de
    /// Gmail con este modelo y con la cuenta de Google. Lo llama el
    /// inicializador una sola vez, después de arrancar y cargar.
    func enlazarCodigoConGmail() {
        NotificationCenter.default.addObserver(forName: .solicitudCodigoCambio, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.esperandoCodigo = Set(SolicitudCodigo.abiertas.keys)
            }
        }
        arrancar()
        cargarConfiguracion()
        LectorGmail.solicitudesAbiertas = {
            SolicitudCodigo.abiertas.values.compactMap { solicitud in
                let remitente = Preferencias.shared.ajustes.correo[solicitud.perfilID]?.remitente
                    ?? (solicitud.descubriendo ? ConfigCorreo.fortinet.remitente : nil)
                return remitente.map { (AtribucionCodigo.filtro(remitente: $0), solicitud.inicio) }
            }
        }
        // El panel del código busca en Gmail si la conexión lo tiene configurado.
        // Si no, y hay una cuenta conectada, busca el correo de Fortinet solo
        // para proponerlo: así se aprende que el servidor lo envía por correo.
        SolicitudCodigo.lector = { [weak self] perfilID, desde, alCambiar in
            guard let config = Preferencias.shared.ajustes.correo[perfilID] else {
                guard let servidor = self?.profiles.first(where: { $0.id == perfilID })?.server,
                      self?.memoriaCodigo.ajustes.proponerDesdeCorreo(de: perfilID, servidor: servidor) == true,
                      CuentaGoogle.shared.correo != nil, CuentaGoogle.shared.problemaParaLeerCorreo == nil
                else { return .noConfigurado }
                return .descubrir(cuenta: CuentaGoogle.shared.correo ?? "Gmail",
                                  tarea: Task { await LectorGmail.esperar(ConfigCorreo.descubrimiento, desde: desde,
                                                                          alCambiar: { _ in }) })
            }
            guard !config.remitente.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .problema(.remitenteNoConfigurado)
            }
            // Mientras se relee la sesión, la búsqueda la espera en lugar de
            // mostrar un problema que está a punto de resolverse.
            if let problema = CuentaGoogle.shared.problemaParaLeerCorreo, !CuentaGoogle.shared.comprobandoLlavero {
                return .problema(problema)
            }
            return .disponible(cuenta: CuentaGoogle.shared.correo ?? "Gmail",
                              tarea: Task { await LectorGmail.esperar(config, desde: desde, alCambiar: alCambiar) })
        }
        SolicitudCodigo.alDetectarCorreo = { [weak self] id, remitente, segundos in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return }
            self.memoriaCodigo.modificar { $0.registrarCorreo(de: id, servidor: servidor, remitente: remitente, segundos: segundos) }
        }
        SolicitudCodigo.segundosHabituales = { [weak self] id in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return nil }
            return self.memoriaCodigo.ajustes.segundosHabituales(de: id, servidor: servidor)
        }
        SolicitudCodigo.alRechazarLectura = { [weak self] id in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return false }
            return self.memoriaCodigo.modificar { $0.rechazarLectura(de: id, servidor: servidor, olvidarCorreo: false) }
        }
        SolicitudCodigo.alActivarLectura = { [weak self] id in
            guard let self, self.profiles.contains(where: { $0.id == id }) else { return false }
            if self.memoriaCodigo.ajustes.correo[id] != nil { return true }
            return self.memoriaCodigo.modificarCorreo(de: id, perfilGuardado: true) { $0 = .fortinet }
        }
        // «Resolver aquí»: la ventana del código inicia sesión en Google y,
        // al volver, sigue buscando en la misma solicitud si sigue abierta.
        SolicitudCodigo.iniciarGoogle = { [weak self] pista in
            CuentaGoogle.shared.iniciarSesion(
                modificarCorreo: self?.memoriaCodigo.ajustes.enviarCorreoPapelera ?? false, pista: pista)
        }
        SolicitudCodigo.puedeIniciarGoogle = { CuentaGoogle.shared.listaParaIniciar }
        SolicitudCodigo.puedePermitirGmail = { CuentaGoogle.shared.necesitaPermiso }
        SolicitudCodigo.permitirGmail = { await CuentaGoogle.shared.permitirLectura() }
        // `$estado` avisa antes del cambio: se reanuda cuando ya es visible.
        cuentaGmailConectada = CuentaGoogle.shared.$estado.removeDuplicates().sink { estado in
            guard case .conectada = estado else { return }
            Task { @MainActor in SolicitudCodigo.cuentaDisponible() }
        }
        SolicitudCodigo.cuentaGuardada = { CuentaGoogle.shared.correoGuardado }
        SolicitudCodigo.ofrecerGmail = { [weak self] id in
            guard let self, CuentaGoogle.shared.listaParaIniciar, CuentaGoogle.shared.correo == nil,
                  let servidor = self.profiles.first(where: { $0.id == id })?.server else { return false }
            return self.memoriaCodigo.ajustes.proponerDesdeCorreo(de: id, servidor: servidor)
        }
        desenlacesGoogle = CuentaGoogle.shared.$desenlace.compactMap { $0 }.sink { desenlace in
            MainActor.assumeIsolated { SolicitudCodigo.recibirDesenlace(desenlace) }
        }
        iniciosGoogle = CuentaGoogle.shared.$idInicio.sink { intento in
            MainActor.assumeIsolated { SolicitudCodigo.inicioEnCurso(intento) }
        }
        SolicitudCodigo.lecturaPermitida = { [weak self] id in
            guard let self, let servidor = self.profiles.first(where: { $0.id == id })?.server else { return false }
            return self.memoriaCodigo.ajustes.correo[id] != nil
                || self.memoriaCodigo.ajustes.proponerDesdeCorreo(de: id, servidor: servidor)
        }
        // objectWillChange avisa antes del cambio: se recalcula después.
        ofertasGmail = CuentaGoogle.shared.objectWillChange
            .merge(with: memoriaCodigo.objectWillChange)
            .sink { _ in Task { @MainActor in SolicitudCodigo.actualizarOfertas() } }
    }

    func prepararUsoCorreo(para id: String,
                          alConsumir: @escaping @MainActor (MensajeCodigoGmail) -> Void) -> UsoCorreoGmail {
        usosCorreo[id]?.cancelar()
        let uso = UsoCorreoGmail(alConsumir: alConsumir)
        usosCorreo[id] = uso
        return uso
    }

    /// Lo que pidió el servidor de la conexión al conectar. Decide si Ajustes
    /// muestra la sección del código.
    func registrarPeticionCodigo(_ id: String, pide: Bool) {
        guard let servidor = profiles.first(where: { $0.id == id })?.server else { return }
        memoriaCodigo.modificar { $0.registrarPeticion(de: id, servidor: servidor, pideCodigo: pide) }
    }

    /// Un código leído de Gmail abrió el túnel: Ajustes muestra cuándo funcionó
    /// y lo que suele tardar el correo.
    func registrarLecturaCorreo(_ id: String, segundos: Int?) {
        guard let servidor = profiles.first(where: { $0.id == id })?.server else { return }
        memoriaCodigo.modificar { $0.registrarLectura(de: id, servidor: servidor, segundos: segundos, fecha: Date()) }
    }

    /// El servidor pidió un código en este intento. Un intento ya sustituido
    /// por otro no cambia lo aprendido.
    func registrarPeticionCodigo(_ id: String, intento: Date) {
        guard VigenciaIntentoConexion.corresponde(intento, al: inicioConexion[id]) else { return }
        sinCodigoPorConfirmar[id] = nil
        registrarPeticionCodigo(id, pide: true)
    }

    /// Antes de llamar al servidor: si la conexión lee el código de Gmail y
    /// la sesión de Google necesita el permiso de macOS, se pide ahora, con
    /// el plazo del código aún sin correr. La contraseña recién leída suele
    /// haberlo resuelto ya: entonces solo se espera la relectura silenciosa.
    func prepararLecturaCorreo(_ id: String, cuenta: CuentaGoogle = .shared,
                               vigente: @Sendable () -> Bool = { true }) async {
        guard Preferencias.shared.ajustes.correo[id] != nil else { return }
        await cuenta.esperarComprobacion()
        // Cancelar la conexión mientras tanto evita el diálogo.
        guard vigente(), cuenta.necesitaPermiso else { return }
        let concedido = await cuenta.permitirLectura()
        Log.escribir("gmail estado=permiso_antes_de_conectar concedido=\(concedido ? "si" : "no")")
    }
}

/// Si el servidor pidió un código durante un intento de conexión.
@MainActor
final class PeticionCodigoIntento {
    var pidio = false
    /// Cuándo pidió el servidor el código.
    var pedidoEn: Date?
    /// Llegada del correo del que salió el código entregado, si salió de uno.
    var llegadaCorreo: Date?

    var lecturaCorreo: LecturaCorreoIntento? {
        guard let llegadaCorreo else { return nil }
        return LecturaCorreoIntento(segundos: pedidoEn.map { max(0, Int(llegadaCorreo.timeIntervalSince($0).rounded())) })
    }
}

/// El código del intento salió de Gmail; `segundos`: lo que tardó el correo.
struct LecturaCorreoIntento: Equatable, Sendable {
    let segundos: Int?
}
