import SwiftUI

/// La misma configuración de servidor en el alta y en Ajustes. Ningún modo
/// relaja la verificación del certificado; se conserva la selección existente.
struct OpcionesServidor: View {
    @Binding var perfil: VPNProfile
    /// Cambia cada vez que un aviso de certificado o de túnel pide abrirlas,
    /// aunque la persona las haya cerrado después de la vez anterior.
    var solicitud = 0
    /// Grupo de acceso tomado de una dirección pegada: se señala para confirmarlo.
    var grupoDeDireccion: String?
    @State private var expandida = false

    private var personalizadas: Bool {
        !perfil.confianzaAutomatica || !perfil.realm.isEmpty || !perfil.manageRoutes || !perfil.manageDNS
    }

    var body: some View {
        Section {
            Desplegable(personalizadas ? "Opciones del servidor · Personalizadas" : "Opciones del servidor", abierto: $expandida) {
                Picker("Certificado del servidor", selection: confianza) {
                    Text("Verificar automáticamente").tag("system")
                    Text("Este certificado (huella)").tag("sha256")
                }
                if perfil.trust.hasPrefix("sha256:") {
                    TextField("Huella", text: huella, prompt: Text("Pega la huella completa"))
                        .font(Tipo.mono)
                    if !Validacion.huellaValida(perfil.trust) {
                        Text("Pega la huella completa del certificado: son 64 caracteres.")
                            .font(Tipo.apoyo).foregroundStyle(Paleta.avisoTexto)
                    }
                }
                Text(descripcionCertificado)
                    .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Grupo de acceso", text: $perfil.realm, prompt: Text("Opcional; tu organización lo llama «realm»"))
                if let grupoDeDireccion, !grupoDeDireccion.isEmpty, perfil.realm == grupoDeDireccion {
                    Text("Tomado de la dirección que pegaste.")
                        .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Acceder a las redes de esta VPN", isOn: $perfil.manageRoutes)
                Toggle("Resolver direcciones con esta VPN", isOn: $perfil.manageDNS)
                Text("Cámbialas solo si tu organización te lo indica.")
                    .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Text("Certificado, grupo de acceso, rutas y DNS.")
                .foregroundStyle(Paleta.textoSecundario)
        }
        // Siempre empiezan plegadas; el título dice si están personalizadas.
        // Solo un aviso que pide revisarlas las abre.
        .onAppear { expandida = solicitud > 0 }
        .onChange(of: solicitud) { _, _ in expandida = true }
    }

    private var descripcionCertificado: String {
        perfil.trust.hasPrefix("sha256:")
            ? "Solo se acepta el certificado con esta huella. Si cambia, Nuvex te avisará."
            : "La opción habitual: Nuvex comprueba el certificado por ti."
    }

    private var confianza: Binding<String> {
        // La cadena completada por Nuvex sigue siendo «Verificar automáticamente».
        Binding(get: { perfil.trust.hasPrefix("sha256:") ? "sha256" : "system" },
                set: { perfil.trust = $0 == "sha256" ? "sha256:" : $0 })
    }

    private var huella: Binding<String> {
        Binding(get: { String(perfil.trust.dropFirst(7)) },
                set: { perfil.trust = "sha256:" + $0.filter { "0123456789abcdefABCDEF".contains($0) }.lowercased() })
    }
}
