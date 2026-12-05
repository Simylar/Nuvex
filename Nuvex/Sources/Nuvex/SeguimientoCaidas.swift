import Foundation

/// Dominio puro: decide, consulta a consulta, cuándo una conexión se cayó sin
/// que la persona lo pidiera. No conoce AppKit, procesos ni avisos; el modelo
/// aplica los efectos de cada evento.
///
/// Una ausencia aislada no es una caída: hacen falta dos consultas seguidas
/// sin el túnel. Una desconexión pedida y un intento en curso nunca cuentan.
struct SeguimientoCaidas: Equatable {
    /// Caídas confirmadas pendientes de recuperar o descartar, con su hora.
    private(set) var desconexiones: [String: Date] = [:]
    /// Consultas seguidas en las que faltó un túnel que estaba activo.
    private(set) var faltas: [String: Int] = [:]
    /// Hora de la caída ya avisada: el mismo aviso no se repite.
    private var notificadas: [String: Date] = [:]
    /// Desconexiones pedidas por la persona cuyo resultado aún no se observó.
    private var solicitadas: Set<String> = []
    /// Hora de la caída que la persona ya vio al abrir el panel: deja de
    /// avisar en el icono, pero la fila conserva Reconectar.
    private var vistas: [String: Date] = [:]
    /// Hora de las caídas confirmadas justo después de despertar la Mac.
    private var alSuspender: [String: Date] = [:]
    /// Pasado este plazo una caída deja de avisar y la fila vuelve a «Desconectada».
    static let vigencia: TimeInterval = 12 * 3600

    enum Evento: Equatable {
        /// El túnel está activo: se resuelven la caída y su recuperación.
        case conectada(String)
        /// Caída confirmada (nueva o pendiente de una consulta anterior):
        /// programar la recuperación o avisar.
        case caida(String, Date)
    }

    /// Aplica una consulta válida. `anteriores` son los túneles activos de la
    /// consulta previa y `enCurso` indica un intento de conexión vigente.
    /// `trasDespertar`: la Mac despertó hace poco; una caída confirmada ahora
    /// se atribuye a la suspensión.
    mutating func observar(_ consulta: [(id: String, conectada: Bool)], activosAntes: Set<String>,
                           enCurso: (String) -> Bool, trasDespertar: Bool = false,
                           ahora: Date = Date()) -> [Evento] {
        var eventos: [Evento] = []
        for (id, conectada) in consulta {
            if conectada {
                faltas.removeValue(forKey: id)
                notificadas.removeValue(forKey: id)
                desconexiones.removeValue(forKey: id)
                eventos.append(.conectada(id))
                continue
            }
            if solicitadas.remove(id) != nil {
                faltas.removeValue(forKey: id)
                continue
            }
            // Un intento nuevo no hereda una caída parcialmente observada.
            guard !enCurso(id) else { continue }
            if let caida = desconexiones[id] {
                eventos.append(.caida(id, caida))
                continue
            }
            if activosAntes.contains(id) || faltas[id] != nil {
                faltas[id, default: 0] += 1
                if faltas[id] == 2 {
                    desconexiones[id] = ahora
                    if trasDespertar { alSuspender[id] = ahora }
                    eventos.append(.caida(id, ahora))
                }
            }
        }
        return eventos
    }

    /// La caída ocurrió al suspender la Mac.
    func caidaAlSuspender(_ id: String) -> Bool {
        guard let fecha = desconexiones[id] else { return false }
        return alSuspender[id] == fecha
    }

    /// Abrir el panel cuenta como haber visto las caídas actuales.
    mutating func marcarVistas() {
        vistas = desconexiones
    }

    /// Hay una caída vigente que la persona aún no vio.
    func haySinVer(ahora: Date = Date()) -> Bool {
        desconexiones.contains { id, fecha in vistas[id] != fecha && ahora.timeIntervalSince(fecha) < Self.vigencia }
    }

    /// Las caídas de hace más de 12 horas se olvidan: la fila vuelve a
    /// «Desconectada». Devuelve las que caducaron.
    mutating func caducar(ahora: Date = Date()) -> [String] {
        let viejas = desconexiones.filter { ahora.timeIntervalSince($0.value) >= Self.vigencia }.map(\.key)
        viejas.forEach { olvidar($0) }
        return viejas
    }

    /// true la primera vez que se avisa de esta caída.
    mutating func marcarAvisada(_ id: String, fecha: Date) -> Bool {
        guard notificadas[id] != fecha else { return false }
        notificadas[id] = fecha
        return true
    }

    func desconexionSolicitada(_ id: String) -> Bool { solicitadas.contains(id) }

    /// La persona pidió desconectar: la ausencia siguiente no es una caída.
    mutating func solicitarDesconexion(_ id: String) {
        solicitadas.insert(id)
        desconexiones.removeValue(forKey: id)
    }

    mutating func retirarSolicitud(_ id: String) { solicitadas.remove(id) }

    /// La detención se confirmó con el estado real del túnel.
    mutating func confirmarDesconexion(_ id: String) {
        solicitadas.remove(id)
        desconexiones.removeValue(forKey: id)
        faltas.removeValue(forKey: id)
    }

    /// Empieza un intento: no hereda ausencias ni avisos del anterior.
    mutating func nuevoIntento(_ id: String) {
        faltas.removeValue(forKey: id)
        notificadas.removeValue(forKey: id)
    }

    /// La recuperación consume la caída que la motivó.
    mutating func consumirCaida(_ id: String) { desconexiones.removeValue(forKey: id) }

    /// La persona descartó el aviso, canceló la recuperación o conecta de
    /// nuevo: se olvida todo lo observado de esa conexión.
    mutating func olvidar(_ id: String) {
        desconexiones.removeValue(forKey: id)
        faltas.removeValue(forKey: id)
        notificadas.removeValue(forKey: id)
        vistas.removeValue(forKey: id)
        alSuspender.removeValue(forKey: id)
    }

    #if DEBUG || NUVEX_PRUEBAS
    /// Muestras y verificaciones: una caída ya confirmada.
    mutating func simularCaida(_ id: String, fecha: Date = Date(), alSuspender suspension: Bool = false) {
        desconexiones[id] = fecha
        if suspension { alSuspender[id] = fecha }
    }
    #endif
}
