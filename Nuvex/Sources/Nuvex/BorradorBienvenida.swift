import Combine
import Foundation

/// Conserva el formulario durante la sesión, incluso si se cierra la ventana
/// mientras macOS autoriza el ayudante. La contraseña nunca se persiste aquí.
@MainActor
final class BorradorBienvenida: ObservableObject {
    enum Paso { case formulario, preparando, guardada }
    @Published var paso: Paso = .formulario
    @Published var perfil = VPNProfile.nuevo()
    @Published var password = ""
    @Published var intento = false
    @Published var error: String?
    @Published var resumen: ResumenGuardado?
    var conexionCompletada = false
    /// «Usaré … de la dirección que pegaste», mientras el servidor siga así.
    @Published var lectura: String?
    var servidorLeido: String?
    /// Grupo de acceso tomado de la dirección pegada, para que se confirme.
    @Published var grupoDeDireccion: String?
    /// La comprobación del servidor sigue con el borrador al reabrir la ventana.
    lazy var verificacion = VerificacionServidor()

    @discardableResult
    func completar(_ resultado: ResultadoGuardado, contrasenaDisponible: Bool = false) -> Bool {
        error = nil
        resumen = resultado.resumen
        guard resultado.confirmaImportacion([perfil.id]) else {
            error = resultado.avisos.first ?? "No se pudo guardar la conexión. Vuelve a intentarlo."
            paso = .formulario
            return false
        }
        guard resultado.resumen.contrasenas == .hecho ||
                (resultado.resumen.contrasenas == .noAplica && contrasenaDisponible) else {
            switch resultado.resumen.contrasenas {
            case .pendiente(let detalle), .fallo(let detalle): error = "La conexión se guardó. " + detalle
            default: error = "La conexión se guardó, pero su contraseña no. Permite el acceso al Llavero y vuelve a guardar."
            }
            paso = .formulario
            return false
        }
        password = ""
        paso = .guardada
        return resultado.completo
    }

    /// «Añadir conexión» empieza un borrador nuevo si este ya cumplió su
    /// función: la conexión quedó guardada y nada está en curso. Lo escrito sin
    /// guardar y una conexión que se está preparando se conservan.
    func cumplido(guardado: Bool, enCurso: Bool) -> Bool {
        conexionCompletada || (guardado && paso != .preparando && !enCurso)
    }

    var tieneAvance: Bool {
        paso != .formulario || !perfil.server.isEmpty || !perfil.username.isEmpty
            || !perfil.name.isEmpty || !password.isEmpty || perfil.trust != "system"
            || !perfil.realm.isEmpty || !perfil.manageRoutes || !perfil.manageDNS
    }
}
