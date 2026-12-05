import Foundation

/// Secuencias del dominio sin la Mac: caídas de red y el final de un intento
/// de conexión (cancelar mientras conecta, otro intento, éxito tardío).
@main
struct DominioChecks {
    static func main() {
        guard case .aislado = EntornoNuvex.modo else {
            preconditionFailure("las pruebas deben compilar con -D NUVEX_PRUEBAS")
        }
        comprobarRedQueCae()
        comprobarAusenciaAislada()
        comprobarDesconexionPedida()
        comprobarIntentoEnCurso()
        comprobarAvisoUnico()
        comprobarCancelarMientrasConecta()
        comprobarFinalesTardios()
        comprobarCaidasQueSeCalman()
        print("Dominio: caídas de red y finales de intento comprobados sin la Mac")
    }

    static let nunca: (String) -> Bool = { _ in false }

    /// Avisos que se calman: la caída vista no avisa, la de hace 12 horas se
    /// olvida y la confirmada justo al despertar se atribuye a la suspensión.
    static func comprobarCaidasQueSeCalman() {
        var caidas = SeguimientoCaidas()
        let t0 = Date(timeIntervalSince1970: 50_000)
        _ = caidas.observar([("a", true), ("b", true)], activosAntes: [], enCurso: nunca, ahora: t0)
        _ = caidas.observar([("a", false), ("b", true)], activosAntes: ["a", "b"], enCurso: nunca, ahora: t0)
        _ = caidas.observar([("a", false), ("b", true)], activosAntes: ["b"], enCurso: nunca, trasDespertar: true, ahora: t0)
        precondition(caidas.desconexiones["a"] == t0 && caidas.caidaAlSuspender("a"), "caída al suspender la Mac")
        precondition(caidas.haySinVer(ahora: t0), "una caída nueva avisa")
        caidas.marcarVistas()
        precondition(!caidas.haySinVer(ahora: t0) && caidas.desconexiones["a"] == t0,
                     "vista: deja de avisar pero sigue para Reconectar")
        let t1 = t0.addingTimeInterval(60)
        _ = caidas.observar([("a", true), ("b", false)], activosAntes: ["a", "b"], enCurso: nunca, ahora: t1)
        _ = caidas.observar([("a", true), ("b", false)], activosAntes: ["a"], enCurso: nunca, ahora: t1)
        precondition(caidas.haySinVer(ahora: t1) && !caidas.caidaAlSuspender("b"),
                     "otra caída posterior vuelve a avisar y no es por suspender")
        let tarde = t1.addingTimeInterval(SeguimientoCaidas.vigencia)
        precondition(!caidas.haySinVer(ahora: tarde), "a las 12 horas ya no avisa")
        precondition(caidas.caducar(ahora: tarde) == ["b"] && caidas.desconexiones.isEmpty,
                     "y la fila vuelve a «Desconectada»")
        caidas.simularCaida("c", fecha: t0, alSuspender: true)
        caidas.olvidar("c")
        caidas.simularCaida("c", fecha: t0)
        precondition(!caidas.caidaAlSuspender("c"), "olvidar borra también el motivo")
    }

    static func comprobarRedQueCae() {
        var caidas = SeguimientoCaidas()
        let t0 = Date(timeIntervalSince1970: 1_000)
        var eventos = caidas.observar([("a", true)], activosAntes: [], enCurso: nunca, ahora: t0)
        precondition(eventos == [.conectada("a")])
        eventos = caidas.observar([("a", false)], activosAntes: ["a"], enCurso: nunca, ahora: t0)
        precondition(eventos.isEmpty && caidas.faltas["a"] == 1 && caidas.desconexiones.isEmpty,
                     "una ausencia aún no es una caída")
        let t1 = t0.addingTimeInterval(5)
        eventos = caidas.observar([("a", false)], activosAntes: [], enCurso: nunca, ahora: t1)
        precondition(eventos == [.caida("a", t1)] && caidas.desconexiones["a"] == t1, "dos ausencias seguidas son una caída")
        // La caída sigue pendiente en las consultas siguientes con su hora original.
        eventos = caidas.observar([("a", false)], activosAntes: [], enCurso: nunca, ahora: t1.addingTimeInterval(5))
        precondition(eventos == [.caida("a", t1)])
        eventos = caidas.observar([("a", true)], activosAntes: [], enCurso: nunca)
        precondition(eventos == [.conectada("a")] && caidas.desconexiones.isEmpty && caidas.faltas.isEmpty,
                     "volver a conectar resuelve la caída")
    }

    static func comprobarAusenciaAislada() {
        var caidas = SeguimientoCaidas()
        _ = caidas.observar([("a", false)], activosAntes: ["a"], enCurso: nunca)
        _ = caidas.observar([("a", true)], activosAntes: [], enCurso: nunca)
        let eventos = caidas.observar([("a", false)], activosAntes: ["a"], enCurso: nunca)
        precondition(eventos.isEmpty && caidas.faltas["a"] == 1, "una ausencia aislada no se acumula")
    }

    static func comprobarDesconexionPedida() {
        var caidas = SeguimientoCaidas()
        caidas.simularCaida("a")
        caidas.solicitarDesconexion("a")
        precondition(caidas.desconexionSolicitada("a") && caidas.desconexiones.isEmpty,
                     "desconectar retira la caída pendiente")
        var eventos = caidas.observar([("a", false)], activosAntes: ["a"], enCurso: nunca)
        precondition(eventos.isEmpty && caidas.faltas.isEmpty && !caidas.desconexionSolicitada("a"),
                     "la ausencia pedida no cuenta")
        eventos = caidas.observar([("a", false)], activosAntes: [], enCurso: nunca)
        precondition(eventos.isEmpty && caidas.faltas.isEmpty, "después tampoco se acumula")

        // Una detención no confirmada devuelve la vigilancia a su estado previo.
        caidas.solicitarDesconexion("b")
        caidas.retirarSolicitud("b")
        _ = caidas.observar([("b", false)], activosAntes: ["b"], enCurso: nunca)
        precondition(caidas.faltas["b"] == 1)
        caidas.confirmarDesconexion("b")
        precondition(caidas.faltas["b"] == nil)
    }

    static func comprobarIntentoEnCurso() {
        var caidas = SeguimientoCaidas()
        caidas.simularCaida("a")
        let eventos = caidas.observar([("a", false)], activosAntes: ["a"], enCurso: { $0 == "a" })
        precondition(eventos.isEmpty && caidas.faltas.isEmpty, "un intento en curso no hereda la caída")
        caidas.consumirCaida("a")
        precondition(caidas.desconexiones.isEmpty)
    }

    static func comprobarAvisoUnico() {
        var caidas = SeguimientoCaidas()
        let fecha = Date(timeIntervalSince1970: 2_000)
        precondition(caidas.marcarAvisada("a", fecha: fecha))
        precondition(!caidas.marcarAvisada("a", fecha: fecha), "la misma caída se avisa una vez")
        precondition(caidas.marcarAvisada("a", fecha: fecha.addingTimeInterval(1)), "otra caída sí se avisa")
        caidas.nuevoIntento("a")
        precondition(caidas.marcarAvisada("a", fecha: fecha), "un intento nuevo no hereda el aviso")
    }

    static func contexto(uso: Bool = true, desconectando: Bool = false, vigente: Bool = true,
                         sinIntento: Bool = false, confirmada: Bool = false,
                         cancelada: Bool = false) -> ResolucionIntento.Contexto {
        .init(usoVigente: uso, desconectando: desconectando, intentoVigente: vigente, sinIntento: sinIntento,
              conectadaConfirmada: confirmada, cancelada: cancelada)
    }

    static func comprobarCancelarMientrasConecta() {
        typealias R = ResolucionIntento
        precondition(R.decidir(.cancelada, contexto()) == .cancelada)
        precondition(R.decidir(.cancelacionSinConfirmar, contexto()) == .cancelacionSinConfirmar)
        // Una consulta retiró el intento antes de que volviera el proceso.
        precondition(R.decidir(.cancelada, contexto(vigente: false, sinIntento: true)) == .canceladaTardia)
        precondition(R.decidir(.cancelacionSinConfirmar, contexto(vigente: false, sinIntento: true))
                     == .cancelacionSinConfirmarTardia, "la cancelación sigue siendo de la persona")
        // Si hay una detención aparte, su propio resultado lo resuelve.
        precondition(R.decidir(.cancelada, contexto(desconectando: true, vigente: false, sinIntento: true)) == .sinEfecto)
        // Otro intento sustituyó a este: su final no toca el nuevo.
        precondition(R.decidir(.cancelada, contexto(uso: false)) == .reemplazado)
        precondition(R.decidir(.fallo, contexto(vigente: false)) == .sinEfecto)
        precondition(!R.aplicaDetencion(contexto(vigente: false)), "una detención no invalida un intento posterior")
        precondition(R.aplicaDetencion(contexto(vigente: false, sinIntento: true)) && R.aplicaDetencion(contexto()))
    }

    static func comprobarFinalesTardios() {
        typealias R = ResolucionIntento
        precondition(R.decidir(.exito, contexto()) == .esperarConfirmacion,
                     "el éxito del proceso espera la confirmación de la consulta")
        precondition(R.decidir(.exito, contexto(vigente: false, confirmada: true)) == .confirmadoAntes)
        precondition(R.decidir(.exito, contexto(vigente: false, confirmada: true, cancelada: true)) == .sinEfecto,
                     "un éxito tardío no deshace la cancelación")
        precondition(R.decidir(.exito, contexto(desconectando: true, vigente: false, confirmada: true)) == .sinEfecto)
        precondition(R.decidir(.fallo, contexto()) == .error,
                     "un fallo vigente, como el código tardío, se muestra en la fila")
    }
}
