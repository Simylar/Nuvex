# Nuvex 4.0.0 — Resumen técnico de release

Las novedades para quien usa la app están en `CHANGELOG.md`. Este documento
registra el alcance, la validación y las limitaciones; no acredita por sí solo
su publicación. El commit, build, hashes, herramientas y canal definitivos se
obtienen de `release-manifest.txt` y `SHA256SUMS` generados por la publicación
del commit exacto, sin copiarlos a mano aquí.

## Alcance desde 3.5.0

- **macOS 26 como mínimo.** `Nuvex/scripts/plataforma.sh` fija el mínimo
  (26.0), OpenSSL 3.5.10 LTS y su SHA-256. La app, `nuvex`, el motor, el sondeo
  y las bibliotecas se compilan para 26.0; `build.sh` y `publicar.sh` fallan si
  un binario exige más. Sparkle declara 11.0. En 3.5.0 el motor exigía macOS
  27.2 aunque la app declaraba 14.0, porque venía del bottle de Homebrew.
- **OpenSSL propio.** `Nuvex/scripts/openssl.sh` lo compila desde el código
  oficial comprobado, con rutas grabadas bajo `/Library/PrivilegedHelperTools/Nuvex`
  (solo root) y sin rutas de la Mac que compila.
- **Contraseñas en un almacén cifrado** (`AlmacenSecretos`) con una sola clave
  maestra en el Llavero. Las de 3.x se copian la primera vez que se usan; los
  originales se conservan.
- **Servidor:** comprobación al añadirlo, certificado propio en un clic,
  intermedio completado tras verificarlo y un motor que solo confía en la
  opción elegida (`--ca-file` o huella).
- **Gmail:** cliente de Google incorporado, lectura inmediata de los recientes,
  resolución desde la ventana del código, reservas de códigos usados que
  sobreviven a reinicios y recuperación de una cuenta dañada.
- **Experiencia:** cada aviso con su acción, General con un solo estado,
  icono Hexa, textos sin jerga y diagnóstico profundo sin diálogos.
- **Interno:** `VPNModel` por responsabilidades y pruebas aisladas en
  `EntornoNuvex`.

## Actualización desde 3.5.0 y ayudante

- `HELPER_VERSION` pasa de 3 a 4 y el motor cambia (nuevo OpenSSL y receta),
  así que al actualizar macOS pide una vez la autorización de administrador
  para reinstalar el ayudante. Está anunciado en el CHANGELOG.
- `motor.sha256` pasa a declarar también la receta
  (`<hash> openssl-3.5.10 receta-macos-26.0`). El de 3.5.0 no la tiene, así que
  esta publicación compila un motor nuevo en lugar de reutilizar el anterior.
- El appcast declara `sparkle:minimumSystemVersion` 26.0 para 4.0.0: Sparkle no
  ofrece la actualización en macOS 14–25, que se quedan en 3.5.0.
- Si ya existe el almacén cifrado, `revertir.sh` se detiene al volver a 3.x y
  lo explica, porque 3.x no lo lee; `--aceptar-datos-incompatibles` lo
  permite de forma explícita. Sin almacén, la vuelta no se bloquea.

## Verificación automatizada

Con la versión 4.0.0 compilada pasan todas las suites de `tests/test_*.sh`
(incluidas `test_plataforma.sh`, `test_motor_confianza.sh`, `test_sondeo.sh`,
`test_interfaz.sh` y `test_interaccion.sh`), las pruebas de Python y
`git diff --check`. Las pruebas del motor y del sondeo se ejecutan con el mismo
OpenSSL 3.5.10 que viaja en la app. La compilación con mínimo 26.0 y el SDK
27.2 garantiza que no se usa ninguna API posterior a macOS 26 sin comprobar su
disponibilidad. Los scripts del ayudante compilan con el Python 3.9 del
sistema que usan en ejecución. Codex revisó cada fase.

## Comprobaciones físicas o externas pendientes

- Abrir el candidato en macOS 26: arranque, alta, panel, Ajustes y panel del
  código, en claro y oscuro. Apple ya no firma imágenes de restauración de
  macOS 26, así que requiere una Mac o una máquina virtual ya instalada.
- Actualizar con Sparkle una instalación real de 3.5.0 en macOS 27: un solo
  diálogo de administrador, contraseñas copiadas al almacén y un túnel real.
- Código real por Gmail con el cliente de Nuvex y VoiceOver en el alta, el
  panel y Ajustes.
- Confirmar el estado de verificación del cliente de Google de Nuvex. Sin
  verificar, Google muestra el aviso de app no verificada y limita su uso a
  100 personas.

No registres correos, OTP, tokens ni destinos privados.

## Compatibilidad y distribución

Se mantienen `local.gertcode.nuvex`, el protocolo 2, los perfiles y la
identidad «Nuvex Release» y la clave pública de Sparkle. El canal sigue siendo
autofirmado y no notarizado.
