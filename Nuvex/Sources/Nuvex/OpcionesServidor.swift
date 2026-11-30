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
        perfil.trust != "system" || !perfil.realm.isEmpty || !perfil.manageRoutes || !perfil.manageDNS
    }

    var body: some View {
        Section {
            Desplegable(personalizadas ? "Opciones del servidor · Personalizadas" : "Opciones del servidor", abierto: $expandida) {
                Picker("Certificado del servidor", selection: confianza) {
                    Text("Verificar automáticamente").tag("system")
                    Text("Certificado incluido (Prepa)").tag("bundle")
                    Text("Huella que te dio tu organización").tag("sha256")
                }
                if perfil.trust.hasPrefix("sha256:") {
                    TextField("Huella", text: huella, prompt: Text("Pega la huella completa"))
                        .font(Tipo.mono)
                    if !Validacion.huellaValida(perfil.trust) {
                        Text("Introduce la huella completa que te dio tu organización.")
                            .font(Tipo.apoyo).foregroundStyle(Paleta.avisoTexto)
                    }
                }
                Text(descripcionCertificado)
                    .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Grupo de acceso", text: $perfil.realm, prompt: Text("Opcional; tu organización lo llama «realm»"))
                if let grupoDeDireccion, !grupoDeDireccion.isEmpty, perfil.realm == grupoDeDireccion {
                    Text("Tomado de la dirección que pegaste. Confírmalo con tu organización.")
                        .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Acceder a las redes de esta VPN", isOn: $perfil.manageRoutes)
                Toggle("Resolver direcciones con esta VPN", isOn: $perfil.manageDNS)
                Text("Estas opciones controlan las rutas y el DNS. Cámbialas solo si tu organización te lo indica o si varias VPN interfieren entre sí.")
                    .font(Tipo.apoyo).foregroundStyle(Paleta.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Text("Certificado, grupo de acceso, rutas y DNS. Se abren solas si alguna ya está personalizada.")
                .foregroundStyle(Paleta.textoSecundario)
        }
        .onAppear { expandida = personalizadas || solicitud > 0 }
        .onChange(of: solicitud) { _, _ in expandida = true }
    }

    private var descripcionCertificado: String {
        switch perfil.trust {
        case "system": return "Nuvex comprueba que una autoridad pública incluida en macOS emitió el certificado del servidor y que corresponde a esta dirección."
        case "bundle": return "Usa un conjunto fijo de autoridades incluido en Nuvex, con el certificado intermedio que el servidor de Prepa no envía. Úsalo solo si tu organización te lo indica."
        default: return "Confirma esta huella con tu organización. Nuvex solo aceptará ese certificado; si el servidor lo cambia, tendrás que actualizarla."
        }
    }

    private var confianza: Binding<String> {
        Binding(get: { perfil.trust.hasPrefix("sha256:") ? "sha256" : perfil.trust },
                set: { perfil.trust = $0 == "sha256" ? "sha256:" : $0 })
    }

    private var huella: Binding<String> {
        Binding(get: { String(perfil.trust.dropFirst(7)) },
                set: { perfil.trust = "sha256:" + $0.filter { "0123456789abcdefABCDEF".contains($0) }.lowercased() })
    }
}
