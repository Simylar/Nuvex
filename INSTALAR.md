# Instalar Nuvex

Nuvex es una app de la barra de menús para conectarte a servidores **Fortinet SSL VPN**. No necesitas FortiClient, Homebrew ni las herramientas de desarrollo de Apple.

**Qué necesitas:** una Mac con **Apple Silicon** (M1 o posterior), **macOS 26** o posterior, una cuenta que pueda autorizar cambios de administrador y los datos de tu VPN: servidor, usuario y contraseña.

## 1. Descargar

1. Abre la [última versión de Nuvex](https://github.com/Simylar/Nuvex/releases/latest) y descarga el archivo **Nuvex-X.Y.Z.zip**. Los demás archivos de esa página son para las actualizaciones automáticas.
2. Ábrelo con doble clic si el navegador no lo descomprimió ya.
3. Arrastra **Nuvex** a la carpeta **Aplicaciones** antes de abrirla. Desde Descargas no podría actualizarse sola.

## 2. Abrir la primera vez

Nuvex está firmada por su autor, pero no pasa por la revisión de pago de Apple (notarización). Por eso macOS la detiene la primera vez y hay que permitirla a mano:

1. Abre **Nuvex** desde Aplicaciones. macOS avisa de que no pudo verificar que la app no contenga software malicioso. Pulsa **Listo** (o **Aceptar**), no la opción de moverla a la papelera.
2. Abre **Ajustes del Sistema › Privacidad y seguridad** y baja hasta el apartado **Seguridad**.
3. Junto al mensaje sobre Nuvex, pulsa **Abrir de todos modos** (en español de España, **Abrir igualmente**) y confirma con Touch ID o tu contraseña.

Solo hace falta una vez; las actualizaciones que instala Nuvex no lo repiten. Permítela únicamente si la descargaste de la página anterior. En una Mac administrada por tu organización, esa opción puede estar desactivada: pide ayuda a quien la administra.

<details>
<summary>Comprobar la descarga (opcional)</summary>

Cada versión publica `SHA256SUMS`. Este comando muestra la huella de tu archivo; debe ser igual a la de la línea con el mismo nombre:

```sh
shasum -a 256 ~/Downloads/Nuvex-*.zip
```

</details>

## 3. Añadir tu VPN y conectar

1. Nuvex abre directamente **Añadir conexión**. Escribe el servidor, el usuario y la contraseña. Puedes pegar la dirección completa del navegador, y el nombre es opcional.
2. Pulsa **Conectar**. La primera vez, macOS pide autorización de administrador para instalar el ayudante de red, la parte que crea la conexión.
3. Si el servidor pide un código, escríbelo cuando Nuvex lo solicite. Si te llega a Gmail, Nuvex puede leerlo por ti ([cómo funciona](docs/gmail.md)).

Desde entonces, conecta y desconecta desde el icono de la barra de menús. Si tienes un archivo exportado desde otra Mac, **Importar…** recupera sus conexiones.

**Opciones del servidor** aparece plegado: solo hace falta si tu organización te dio un grupo de acceso (realm), la huella de un certificado o indicaciones sobre rutas y DNS.

## Actualizar

Nuvex busca versiones nuevas y las muestra en **Ajustes › General › Actualización de software**. Tus conexiones, contraseñas y ajustes se conservan ([dónde está cada dato](docs/datos.md)) y las VPN activas siguen conectadas durante la instalación.

Después de actualizar, macOS puede pedir dos permisos:

- **Usar las contraseñas guardadas**: pulsa **Permitir…** en Nuvex y elige **Permitir siempre**.
- **Autorización de administrador**: solo si la versión cambia el motor VPN o el ayudante. Las novedades de la versión lo indican.

## Si algo no funciona

| Qué ves | Qué hacer |
| --- | --- |
| macOS dice que no pudo verificar la app | Sigue [Abrir la primera vez](#2-abrir-la-primera-vez). |
| No aparece **Abrir de todos modos** | Intenta abrir Nuvex otra vez y vuelve a **Privacidad y seguridad**. macOS solo la ofrece durante un rato después del intento. |
| **Conectar** está desactivado o no aparecen tus conexiones | Actualiza a la 4.0.1 o posterior. Las anteriores necesitaban las herramientas de desarrollo de Apple. |
| Usuario o contraseña rechazados | Revísalos antes de repetir: algunos servidores bloquean la cuenta tras varios intentos. |
| Otra cosa | **Ajustes › General › Diagnóstico** muestra qué falta, con un botón para resolverlo. |

El registro está en `~/Library/Logs/Nuvex.log`. No contiene contraseñas ni códigos, pero puede incluir nombres de tus conexiones: revísalo antes de compartirlo.

## Detalles técnicos

- **Ayudante de red.** Se instala en `/Library/PrivilegedHelperTools/Nuvex`, con una regla limitada en `/etc/sudoers.d/` para no pedir la contraseña de administrador en cada conexión. Solo acepta las conexiones configuradas y acciones predefinidas, y comprueba el hash del motor antes de usarlo. Cambiar el servidor, el usuario o el certificado de una conexión requiere volver a autorizarlo; cambiar solo la contraseña, no.
- **Contraseñas y códigos.** Las contraseñas se guardan cifradas, con la clave en el Llavero de macOS. Llegan al motor por una tubería privada, nunca como argumentos ni en `~/.config/nuvex/profiles.json`. Los códigos no se guardan.
- **Certificados.** La verificación TLS nunca se desactiva. Cada conexión confía solo en lo elegido: las autoridades de macOS o la huella de un certificado concreto.
- **Varias VPN a la vez.** Si dos anuncian las mismas redes o administran el DNS, pueden entrar en conflicto. Ajusta rutas y DNS en **Opciones del servidor**.
- **Límites.** Funciona con usuario, contraseña y código. Los portales que exigen inicio de sesión web (SAML) o certificado de cliente no están incluidos.

El diseño completo está en [Arquitectura y operación](docs/arquitectura-y-operacion.md). Para compilar Nuvex desde el código, consulta el [README](README.md#compilar-desde-el-código).
