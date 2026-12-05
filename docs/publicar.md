# Publicar versiones de Nuvex

Nuvex se actualiza con [Sparkle](https://sparkle-project.org). Cada versión se publica en GitHub Releases y la app la descubre mediante `appcast.xml`, servido desde GitHub Pages. Sparkle verifica la firma EdDSA de cada actualización antes de instalarla.

## Configuración única

En la Mac desde la que publicas:

```sh
Nuvex/scripts/configurar-publicacion.sh
```

El script crea dos claves en tu llavero de inicio de sesión:

- **Identidad «Nuvex Release»**: certificado autofirmado de firma de código, válido 10 años. Mantiene el requisito designado entre versiones. El acceso efectivo a cada entrada sigue dependiendo del Llavero: en macOS 27.2 se observó una petición de autorización pese a conservar ese requisito; no garantiza actualizaciones sin diálogos.
- **Clave EdDSA de Sparkle**: firma cada actualización. Su parte pública se guarda en `Nuvex/Resources/sparkle_ed_public_key` y viaja con el código.

Deja una copia de cada una en el Escritorio. Guárdalas en tu gestor de contraseñas y bórralas del Escritorio. **Si se pierden**, las apps ya instaladas no aceptarán versiones firmadas con claves nuevas y habrá que reinstalar Nuvex a mano.

Para publicar desde otra Mac, importa ambas copias:

```sh
security import Nuvex-Release-certificado.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
Nuvex/.build/artifacts/sparkle/Sparkle/bin/generate_keys -f Nuvex-EdDSA-clave-privada.txt
```

## Publicación automática con GitHub Actions

`.github/workflows/publicar.yml` publica cada versión cuando se sube una etiqueta `vX.Y.Z`. Usa tres secretos del repositorio, que guarda `configurar-publicacion.sh`:

- `NUVEX_CERTIFICADO_P12` y `NUVEX_CERTIFICADO_FRASE`: el certificado «Nuvex Release» y su frase, que se importan en un llavero temporal que se borra al terminar.
- `SPARKLE_ED_PRIVATE_KEY`: la clave que firma cada ZIP y delta; esas firmas se registran en el appcast. Llega a `generate_appcast` por la entrada estándar.
- `NUVEX_CLIENTE_GOOGLE_JSON`: el archivo del cliente de Google «App de escritorio» de Nuvex. El flujo lo escribe en un archivo temporal y `build.sh` lo incorpora a Info.plist; `publicar.sh` rechaza una versión que no lo incluya. Este secreto no lo guarda `configurar-publicacion.sh`: súbelo una vez con `gh secret set NUVEX_CLIENTE_GOOGLE_JSON --repo Simylar/Nuvex < ~/.config/nuvex/cliente-google.json`.

El cliente de Google nunca se sube al repositorio. Para compilar en tu Mac con él, guarda el archivo en `~/.config/nuvex/cliente-google.json` (o indica otra ruta con `NUVEX_CLIENTE_GOOGLE`). Sin ese archivo la app compila igual y pide un cliente propio para leer Gmail. Google no trata como confidencial el secreto de un cliente de escritorio, que viaja dentro de la app; PKCE protege cada inicio de sesión.

El flujo pasa las pruebas, compila, firma, crea el GitHub Release y actualiza `appcast.xml` en la rama `gh-pages`. Una etiqueta cuyo mensaje contenga «beta» se publica en el canal beta. El artefacto incluye `release-manifest.txt`, que fija versión, build, commit, bundle, canal, motor, Xcode, SDK y Swift, y `SHA256SUMS` para verificar localmente el ZIP, los deltas, las notas y el appcast.

`.github/workflows/pruebas.yml` pasa las mismas pruebas en cada pull request y en cada cambio de `main`, sin secretos y con permiso de solo lectura. Como el repositorio es público, los ejecutores estándar de GitHub Actions no tienen coste. En esos ejecutores nadie usa la sesión gráfica y macOS no activa la app, así que `test_interaccion.sh` avisa y omite allí solo las comprobaciones de foco y teclado; el resto de la verificación de interfaz sí se ejecuta. Por eso `publicar.sh --simular`, que pasa la suite completa en tu Mac sobre el commit exacto, sigue siendo obligatorio antes de publicar.

### Xcode y SDK fijados

`Nuvex/TOOLCHAIN` fija el Xcode y el SDK de macOS con los que se valida la app. Ambos flujos usan la imagen `xcode-27` de GitHub, que incluye varias versiones de Xcode, y eligen la fijada mediante `DEVELOPER_DIR`, porque la versión predeterminada de la imagen puede ser otra. `Nuvex/scripts/herramientas.sh --comprobar` detiene el flujo y `publicar.sh` si no coinciden. `build.sh` guarda las versiones en `Info.plist` (`NuvexXcode`, `NuvexSDK` y `NuvexSwift`), y `publicar.sh` comprueba que el paquete declare las mismas.

Para cambiar de Xcode, actualiza `Nuvex/TOOLCHAIN` en el mismo cambio en que se vuelve a revisar la app (`docs/experiencia-de-usuario.md`). Si la imagen de GitHub todavía no incluye esa versión, publica desde tu Mac con `--local`.

### Cambios del ayudante

Un ayudante ya instalado solo se reemplaza si cambian el motor, las bibliotecas, la configuración o `HELPER_VERSION` en `nuvexctl.sh`. Si se cambia lo que el ayudante hace sin subir esa versión, quien actualiza seguiría con el anterior. `tests/test_nuvexconfig.py` guarda la huella del ayudante generado para cada `HELPER_VERSION` y falla si el ayudante cambia sin una versión nueva. Subirla pide a cada persona la autorización de administrador una vez, así que debe anunciarse en el CHANGELOG.

## Publicar una versión

1. Sube la versión en `Nuvex/VERSION` (formato X.Y.Z).
2. En `CHANGELOG.md`, escribe la sección `## [X.Y.Z] - AAAA-MM-DD` con las novedades en lenguaje para quien usa la app. Es lo que verá en «Actualización de software» y en «Novedades».
3. Haz commit en `main`.
4. Comprueba que todo funciona sin subir nada:

   ```sh
   Nuvex/scripts/publicar.sh --simular
   ```

5. Cuando se autorice la publicación, sube primero el commit exacto que se simuló:

   ```sh
   git push origin main
   ```

6. Publica:

   ```sh
   Nuvex/scripts/publicar.sh
   ```

   El script repite las comprobaciones y sube la etiqueta; GitHub Actions hace el resto. Sigue el progreso con `gh run watch`. Con `--beta`, la versión solo llega a quienes activan «Recibir versiones beta». Con `--local`, se compila y publica desde tu Mac sin GitHub Actions.

El script exige el árbol limpio, una versión SemVer mayor que la última etiqueta, las notas en el CHANGELOG, el Xcode y el SDK de `Nuvex/TOOLCHAIN` y todas las pruebas en verde. La comparación aplica las reglas de SemVer también si existen etiquetas prerelease, sin depender del orden particular de `sort -V`. También se niega a publicar si el motor `openfortivpn` cambió sin cambios en `vendor/openfortivpn`, en el OpenSSL fijado ni en el macOS mínimo, porque un motor distinto obliga a todos a reautorizar el ayudante. Si nada de eso cambió, reutiliza el motor publicado en la versión anterior; `motor.sha256` registra su hash, su versión de OpenSSL y su receta (`<hash> openssl-<versión> receta-macos-<mínimo>`), y uno anterior sin receta se considera de otra receta. Antes de firmar comprueba que `LSMinimumSystemVersion` sea el mínimo de `Nuvex/scripts/plataforma.sh` y que ningún binario del paquete exija más.

Al comenzar, el script congela el commit y calcula el build como `100 + git rev-list --count HEAD`. Después de compilar verifica que `Info.plist` declare exactamente ese commit, build, versión, canal `publicada`, bundle ID y herramientas. Si HEAD o el árbol cambian durante las pruebas o el empaquetado, cancela el proceso: cualquier corrección requiere un commit nuevo y una simulación nueva.

Cada intento limpia primero su directorio de salida y descarga de nuevo el appcast publicado; así no puede subir residuos de una simulación anterior. Al generar el appcast conserva las notas de todas las versiones cuyos ZIP se usan para crear deltas y restaura la URL propia de cada versión histórica.

Antes de subir archivos, valida el appcast ya corregido: la entrada exacta de la nueva versión debe existir una sola vez, sin colisiones de versión o compilación, coincidir con su canal, apuntar al ZIP esperado mediante HTTPS, declarar su tamaño real y tener firma EdDSA. Cada delta también debe pertenecer a la publicación actual, declarar origen, tamaño y firma, existir en disco y estar referenciado exactamente desde el appcast.

El canal actual autentica criptográficamente el ZIP completo y cada delta. El
XML del appcast se entrega mediante HTTPS, pero no activa todavía
`SURequireSignedFeed`; por tanto, su contenido completo no tiene una firma
end-to-end. Sparkle considera esa protección adicional opcional. Adoptarla
requiere probar en conjunto `SURequireSignedFeed`,
`SUVerifyUpdateBeforeExtraction`, las notas firmadas y la rotación de claves
antes de exigirla a instalaciones existentes.

## Qué ve quien tiene Nuvex instalado

- Nuvex busca una vez al día. Si hay versión nueva, aparece un aviso en el panel y en el Centro de notificaciones, sin ventanas inesperadas.
- «Actualización de software» muestra los detalles y las notas de la versión instalada. Si hay una nueva, muestra además su versión, tamaño, novedades y el botón «Actualizar ahora», con el progreso de descarga e instalación.
- Antes de descargar, Nuvex valida los metadatos, HTTPS y el espacio disponible; tras reiniciar confirma que arrancó la compilación anunciada. Si debe esperar una conexión o un guardado, lo explica y continúa automáticamente.
- Las VPN activas siguen conectadas durante la actualización. Si hay una conexión o un código en curso, el reinicio espera a que termine.
- Al abrirse, la versión nueva muestra sus novedades.

## Canales de distribución

La identidad autofirmada **Nuvex Release** conserva el requisito designado de las instalaciones privadas existentes y Sparkle autentica cada ZIP y delta con EdDSA. Este canal es adecuado para actualizaciones controladas de esas instalaciones, pero no equivale a Developer ID ni supera por sí solo Gatekeeper en una Mac nueva.

Para distribución general a otras Mac se necesita una variante firmada con **Developer ID Application**, Hardened Runtime, timestamp seguro y notarización de Apple. Esa transición debe probar por separado el acceso al Llavero y los permisos, porque cambia el requisito de código respecto a la identidad autofirmada. No sustituyas la identidad del canal privado sin una estrategia explícita de migración.
