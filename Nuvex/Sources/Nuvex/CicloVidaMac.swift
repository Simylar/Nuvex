import AppKit
import Network

/// Observa únicamente transiciones que requieren reconciliar estado. No
/// intenta ejecutar trabajo durante la suspensión real: macOS detiene CPU y
/// red; Nuvex reanuda y verifica al despertar.
@MainActor
final class CicloVidaMac {
    private weak var modelo: VPNModel?
    private var observadores: [NSObjectProtocol] = []
    private var inicioSuspension: Date?
    private var monitorRed: MonitorRed?

    init(modelo: VPNModel) {
        self.modelo = modelo
    }

    func iniciar() {
        guard observadores.isEmpty else { return }
        let centro = NSWorkspace.shared.notificationCenter
        observadores.append(centro.addObserver(forName: NSWorkspace.willSleepNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.inicioSuspension = Date()
                Log.escribir("ciclo estado=suspension_inminente")
            }
        })
        observadores.append(centro.addObserver(forName: NSWorkspace.didWakeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reanudar(origen: "despertar") }
        })
        observadores.append(centro.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.escribir("ciclo estado=sesion_activa")
                self?.modelo?.refrescar()
            }
        })
        monitorRed = MonitorRed { [weak self] disponible, recuperada in
            Task { @MainActor in
                self?.modelo?.actualizarDisponibilidadRed(disponible)
                if recuperada { self?.reanudar(origen: "red_recuperada", reiniciarCorreo: true) }
            }
        }
        monitorRed?.iniciar()
    }

    func detener() {
        let centro = NSWorkspace.shared.notificationCenter
        observadores.forEach(centro.removeObserver)
        observadores.removeAll()
        monitorRed?.detener()
        monitorRed = nil
    }

    private func reanudar(origen: String, reiniciarCorreo: Bool = true) {
        let duracion = inicioSuspension.map { max(0, Int(Date().timeIntervalSince($0))) }
        inicioSuspension = nil
        let sufijo = duracion.map { " suspension_s=\($0)" } ?? ""
        Log.escribir("ciclo estado=\(origen)\(sufijo)")
        if duracion != nil { modelo?.ultimoDespertar = Date() }
        modelo?.control?.reanudarSiHaceFalta()
        // Tras dormir o recuperar la red, una recuperación pendiente espera a
        // una consulta iniciada después de este momento.
        modelo?.marcarReconciliacionPendiente()
        if reiniciarCorreo { SolicitudCodigo.reanudarLecturasInterrumpidas() }
    }
}

/// Lo que distingue una red de otra para Nuvex. macOS también avisa cuando
/// solo cambia la calidad del enlace Wi‑Fi («LQM: good» ↔ «LQM: moderate»;
/// en la Mac de pruebas, en parejas cada 25–35 s). Eso no es un cambio de red
/// y no debe invalidar la consulta de estado en curso. Cualquier otra
/// diferencia que macOS describa sí cuenta.
struct FirmaRed: Equatable, Sendable {
    var disponible: Bool
    var interfaces: [String]
    var puertas: [String]
    var ipv4: Bool, ipv6: Bool, dns: Bool
    var cara: Bool, limitada: Bool
    /// Descripción de macOS sin la calidad del enlace. Solo en memoria.
    var descripcion = ""

    static func sinCalidadEnlace(_ descripcion: String) -> String {
        descripcion.replacingOccurrences(of: #",?\s*LQM:\s*[A-Za-z-]+"#, with: "", options: .regularExpression)
    }
}

extension FirmaRed {
    init(_ ruta: NWPath) {
        self.init(disponible: ruta.status == .satisfied,
                  interfaces: ruta.availableInterfaces.map { "\($0.name)/\($0.type)" },
                  puertas: ruta.gateways.map { "\($0)" }.sorted(),
                  ipv4: ruta.supportsIPv4, ipv6: ruta.supportsIPv6, dns: ruta.supportsDNS,
                  cara: ruta.isExpensive, limitada: ruta.isConstrained,
                  descripcion: Self.sinCalidadEnlace(ruta.debugDescription))
    }
}

/// NWPathMonitor consume muy pocos recursos y solo se usa para adelantar la
/// recuperación después de una pérdida de red; no reemplaza los timeouts ni
/// los reintentos de cada operación.
final class MonitorRed: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let cola = DispatchQueue(label: "local.gertcode.nuvex.red", qos: .utility)
    private let cerrojo = NSLock()
    private var anterior: FirmaRed?
    private let alCambiar: @Sendable (Bool, Bool) -> Void

    init(alCambiar: @escaping @Sendable (Bool, Bool) -> Void) {
        self.alCambiar = alCambiar
    }

    func iniciar() {
        monitor.pathUpdateHandler = { [weak self] ruta in self?.recibir(FirmaRed(ruta)) }
        monitor.start(queue: cola)
    }

    /// Avisa solo si la red cambió de verdad: disponibilidad, interfaces,
    /// puertas de enlace o capacidades. `recuperada` marca la vuelta tras una
    /// pérdida.
    func recibir(_ firma: FirmaRed) {
        cerrojo.lock()
        let previa = anterior
        anterior = firma
        cerrojo.unlock()
        guard firma != previa else { return }
        alCambiar(firma.disponible, previa.map { !$0.disponible } == true && firma.disponible)
    }

    func detener() {
        monitor.cancel()
    }
}
