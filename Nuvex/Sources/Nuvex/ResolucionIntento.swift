import Foundation

/// Dominio puro: qué significa el final de un proceso de conexión según lo
/// que pasó mientras tanto (una cancelación, otro intento, una consulta que
/// ya confirmó el túnel). El modelo aplica los efectos de la decisión.
enum ResolucionIntento {
    /// Cómo terminó el proceso de este intento.
    enum Final: Equatable {
        case exito
        /// Se pidió cancelar y no se pudo confirmar la detención.
        case cancelacionSinConfirmar
        /// Se canceló y el túnel no quedó activo.
        case cancelada
        case fallo
    }

    /// Lo que el modelo sabe de esa conexión al recibir el final.
    struct Contexto: Equatable {
        /// El seguimiento del correo de este intento sigue siendo el vigente.
        var usoVigente: Bool
        /// Hay una detención aparte en marcha (Desconectar o cancelar tras
        /// terminar el proceso).
        var desconectando: Bool
        /// El intento en curso es este y no uno posterior.
        var intentoVigente: Bool
        /// Ningún intento figura en curso: otra consulta o detención lo retiró.
        var sinIntento: Bool
        /// Una consulta ya confirmó el túnel activo.
        var conectadaConfirmada: Bool
        /// La persona canceló este intento.
        var cancelada: Bool
    }

    enum Decision: Equatable {
        /// Otro intento sustituyó a este: solo se cierra su correo.
        case reemplazado
        /// El túnel ya se confirmó por consulta: se confirma el correo.
        case confirmadoAntes
        /// La cancelación pendiente se resuelve aunque el intento se retirara.
        case cancelacionSinConfirmarTardia
        case canceladaTardia
        /// Final de un intento ya retirado que no cambia nada visible.
        case sinEfecto
        /// Éxito del proceso: «conectando» hasta que la consulta lo confirme.
        case esperarConfirmacion
        case cancelacionSinConfirmar
        case cancelada
        case error
    }

    /// Una detención confirmada por el propio proceso se aplica si el intento
    /// sigue siendo este o ya no hay ninguno: invalida consultas anteriores.
    static func aplicaDetencion(_ contexto: Contexto) -> Bool {
        contexto.sinIntento || contexto.intentoVigente
    }

    static func decidir(_ final: Final, _ contexto: Contexto) -> Decision {
        guard contexto.usoVigente else { return .reemplazado }
        guard contexto.intentoVigente else {
            // `list` puede haber confirmado antes de volver el proceso.
            if final == .exito, contexto.conectadaConfirmada, !contexto.cancelada, !contexto.desconectando {
                return .confirmadoAntes
            }
            if final != .exito, contexto.sinIntento, !contexto.desconectando {
                // Una cancelación sigue siendo de esta persona aunque otra
                // consulta haya retirado el intento: su resultado se muestra.
                switch final {
                case .cancelacionSinConfirmar: return .cancelacionSinConfirmarTardia
                case .cancelada: return .canceladaTardia
                default: return .sinEfecto
                }
            }
            return .sinEfecto
        }
        switch final {
        case .exito: return .esperarConfirmacion
        case .cancelacionSinConfirmar: return .cancelacionSinConfirmar
        case .cancelada: return .cancelada
        case .fallo: return .error
        }
    }
}
