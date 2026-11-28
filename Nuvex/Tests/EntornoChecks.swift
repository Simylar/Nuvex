import Foundation
import Security

/// Comprobaciones del entorno aislado: las pruebas y las muestras no usan el
/// hogar, las preferencias, el Llavero ni el ayudante de la Mac real.
@main
struct EntornoChecks {
    @MainActor
    static func main() throws {
        guard case .aislado(let raiz) = EntornoNuvex.modo else {
            preconditionFailure("las pruebas deben compilar con -D NUVEX_PRUEBAS")
        }
        // Los hijos que deben detenerse anuncian su carpeta para que el script
        // la retire: una terminación por fatalError no ejecuta atexit.
        if let modo = CommandLine.arguments.dropFirst().first {
            print("raiz=\(raiz)")
            fflush(stdout)
            try hijo(modo)
            print("el hijo «\(modo)» no se detuvo")
            exit(0)
        }

        comprobarRutas(raiz)
        comprobarPreferencias(raiz)
        comprobarLlavero()
        try comprobarProcesosPermitidos()
        print("Entorno: rutas, preferencias, Llavero en memoria y procesos aislados comprobados")
    }

    private static func comprobarRutas(_ raiz: String) {
        precondition(raiz.hasPrefix("/private/tmp/nvx-"), "la raíz aislada debe ser corta y temporal: \(raiz)")
        let atributos = try? FileManager.default.attributesOfItem(atPath: raiz)
        precondition((atributos?[.posixPermissions] as? Int) == 0o700, "la raíz aislada debe ser privada")
        let hogar = raiz + "/hogar"
        precondition(EntornoNuvex.hogar == hogar && Paths.userHome == hogar)
        precondition(Paths.environment["HOME"] == hogar && Paths.environment["XDG_CONFIG_HOME"] == hogar + "/.config")
        precondition(Paths.perfiles == hogar + "/.config/nuvex/profiles.json")
        precondition(Log.ruta.hasPrefix(hogar + "/Library/Logs/"))
        precondition(Preferencias.directorio.path.hasPrefix(hogar + "/"))
        // Igual que RutaControl.socket(home:): debe caber en sockaddr_un.
        let socket = hogar + "/Library/Application Support/Nuvex/control.sock"
        precondition(socket.utf8.count < 104, "el socket aislado supera el límite de una dirección Unix: \(socket)")

        let marca = "comprobación \(UUID().uuidString)"
        Log.escribir(marca)
        let registro = (try? String(contentsOfFile: Log.ruta, encoding: .utf8)) ?? ""
        precondition(registro.contains(marca), "el registro aislado debe escribirse dentro de la raíz")
    }

    private static func comprobarPreferencias(_ raiz: String) {
        precondition(EntornoNuvex.defaults !== UserDefaults.standard)
        let clave = "comprobacion.\(UUID().uuidString)"
        EntornoNuvex.defaults.set(true, forKey: clave)
        precondition(EntornoNuvex.defaults.bool(forKey: clave))
        precondition(UserDefaults.standard.object(forKey: clave) == nil, "no se escribe en el dominio real")
        CFPreferencesAppSynchronize((raiz + "/preferencias") as CFString)
        precondition(FileManager.default.fileExists(atPath: raiz + "/preferencias.plist"),
                     "las preferencias aisladas se guardan dentro de la raíz")

        let propia = EntornoNuvex.preferenciasDePrueba("Entorno.prueba")
        propia.set(7, forKey: "valor")
        precondition(EntornoNuvex.preferenciasDePrueba("Entorno.prueba").integer(forKey: "valor") == 7,
                     "el mismo nombre reabre las mismas preferencias")
        precondition(EntornoNuvex.defaults.object(forKey: "valor") == nil, "cada prueba tiene su archivo")
    }

    private static func comprobarLlavero() {
        let servicio = "nuvex.prueba.\(UUID().uuidString)"
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: servicio, kSecAttrAccount as String: "persona"]
        var nada: CFTypeRef?
        precondition(LlaveroSistema.copiar(base, &nada) == errSecItemNotFound)
        precondition(LlaveroSistema.estadoSinLeer(servicio: servicio, cuenta: "persona", entorno: [:]) == 44)
        precondition(AccesoLlavero.comprobar(servicio: servicio, cuenta: "persona") == .ausente)
        precondition(LlaveroSistema.actualizar(base, [kSecValueData as String: Data("x".utf8)]) == errSecItemNotFound)
        precondition(LlaveroSistema.borrar(base) == errSecItemNotFound)

        var alta = base
        alta[kSecValueData as String] = Data("secreto-ficticio".utf8)
        alta[kSecAttrLabel as String] = "Nuvex: muestra"
        precondition(LlaveroSistema.agregar(alta) == errSecSuccess)
        precondition(LlaveroSistema.agregar(alta) == errSecDuplicateItem)
        precondition(LlaveroSistema.estadoSinLeer(servicio: servicio, cuenta: "persona", entorno: [:]) == 0)
        precondition(LlaveroSistema.estadoSinLeer(servicio: servicio, cuenta: "otra", entorno: [:]) == 44,
                     "la cuenta forma parte de la clave")
        precondition(AccesoLlavero.comprobar(servicio: servicio, cuenta: "persona") == .disponible)

        var lectura = base
        lectura[kSecReturnData as String] = true
        lectura[kSecMatchLimit as String] = kSecMatchLimitOne
        var datos: CFTypeRef?
        precondition(LlaveroSistema.copiar(lectura, &datos) == errSecSuccess)
        precondition((datos as? Data) == Data("secreto-ficticio".utf8))

        precondition(LlaveroSistema.actualizar(base, [kSecValueData as String: Data("nuevo".utf8),
                                                      kSecAttrLabel as String: "Nuvex: renombrada"]) == errSecSuccess)
        precondition(AlmacenSecretos.compartido.etiqueta(servicio: servicio, cuenta: "persona") == "Nuvex: renombrada")
        // El secreto vive cifrado en el almacén: el Llavero solo guarda la clave maestra.
        precondition(LlaveroBase.estadoSinLeer(servicio: servicio, cuenta: "persona", entorno: [:]) == 44)
        precondition(LlaveroBase.estadoSinLeer(servicio: AlmacenSecretos.servicioClaveMaestra,
                                               cuenta: AlmacenSecretos.cuentaClaveMaestra, entorno: [:]) == 0)
        precondition(AlmacenSecretos.compartido.ruta.path.hasPrefix(EntornoNuvex.hogar),
                     "el almacén de las pruebas vive en el hogar aislado")
        datos = nil
        precondition(LlaveroSistema.copiar(lectura, &datos) == errSecSuccess && (datos as? Data) == Data("nuevo".utf8))
        precondition(LlaveroSistema.copiar([kSecAttrService as String: servicio], &nada) == errSecParam,
                     "una consulta sin clase no se interpreta")

        precondition(LlaveroSistema.borrar(base) == errSecSuccess)
        precondition(LlaveroSistema.copiar(base, &nada) == errSecItemNotFound)
    }

    private static func comprobarProcesosPermitidos() throws {
        let eco = try Proceso.ejecutar("/bin/sh", args: ["-c", "printf aislado"], limite: 5)
        precondition(eco.codigo == 0 && eco.salida == "aislado", "un intérprete sin programas de la Mac real se permite")
        let hogar = try Proceso.ejecutar("/bin/sh", args: ["-c", "printf %s \"$HOME\""],
                                         entorno: Paths.environment, limite: 5)
        precondition(hogar.salida == EntornoNuvex.hogar, "los procesos heredan el hogar aislado")
        let heredado = try Proceso.ejecutar("/bin/sh", args: ["-c", "printf %s \"$HOME|$XDG_CONFIG_HOME\""], limite: 5)
        precondition(heredado.salida == EntornoNuvex.hogar + "|" + EntornoNuvex.hogar + "/.config",
                     "sin entorno explícito, el hijo tampoco recibe el hogar real: \(heredado.salida)")
    }

    /// Cada modo debe terminar el proceso antes de volver.
    @MainActor
    private static func hijo(_ modo: String) throws {
        switch modo {
        case "ayudante": _ = try Proceso.ejecutar("/Applications/Nuvex.app/Contents/Resources/nuvexctl.sh", args: ["list"], limite: 5)
        case "sudo": _ = try Proceso.ejecutar("/usr/bin/sudo", args: ["-n", "true"], limite: 5)
        case "shell": _ = try Proceso.ejecutar("/bin/sh", args: ["-c", "sudo -n true"], limite: 5)
        case "env": _ = try Proceso.ejecutar("/usr/bin/env", args: ["osascript", "-e", "beep"], limite: 5)
        case "guion":
            // Nombre relativo, como `sh accion.sh`: también se revisa su contenido.
            try Data("#!/bin/sh\nlaunchctl list >/dev/null\n".utf8)
                .write(to: URL(fileURLWithPath: EntornoNuvex.hogar + "/accion.sh"))
            FileManager.default.changeCurrentDirectoryPath(EntornoNuvex.hogar)
            _ = try Proceso.ejecutar("/bin/sh", args: ["accion.sh"], limite: 5)
        case "llavero-cli": _ = try Proceso.ejecutar("/usr/bin/security", args: ["list-keychains"], limite: 5)
        case "inicio-sesion": try InicioDeSesion.cambiar(true)
        default: preconditionFailure("modo desconocido \(modo)")
        }
    }
}
