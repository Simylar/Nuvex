# Nuvex 3.5.0 — Resumen técnico de release

Las novedades para quien usa la app están en `CHANGELOG.md`. Este documento
registra el alcance, la validación y las limitaciones; no acredita por sí solo
su publicación. El commit, build, hashes, herramientas y canal definitivos se
obtienen de `release-manifest.txt` y `SHA256SUMS` generados por la simulación
del commit exacto, sin copiarlos a mano aquí.

## Alcance desde 3.4.0

- Compilación con el SDK de macOS 27.2 y controles del sistema en botones,
  formularios, fondos y panel del código. El mínimo sigue siendo macOS 14.
- Ajustes empieza por las conexiones; panel con resumen del conjunto; alta que
  conserva el formulario visible mientras conecta.
- `nuvex conectar` solo informa éxito con un estado vigente y confirmado, sin
  valores nuevos en el protocolo 2.
- Cuenta de Google vuelve a la conexión desde la que se inició la autorización.
- Preparación del ayudante serializada entre cuentas, comprobación privilegiada
  de intentos en curso y reglas de sudo con nombre `nuvex-<uid>` verificadas con
  la identidad de la cuenta.
- Publicación con Xcode y SDK fijados (`Nuvex/TOOLCHAIN`) y pruebas en cada
  pull request.
- Un rechazo posterior a la petición del código se muestra como «Verificación
  no completada» con Reintentar. Los rechazos de autenticación, túnel o
  servidor ofrecen además «Reintentar sin cambios» como acción secundaria.

## Actualización desde 3.4.0 y ayudante

El ayudante generado por esta versión es idéntico al de 3.4.0 (misma
`HELPER_VERSION=3` y misma huella del generador), y no cambian el motor ni la
huella de la configuración. Por eso, al actualizar con Sparkle, el ayudante
instalado sigue al día y no se abre el diálogo de administrador.

- Una cuenta cuyo nombre no lleva punto conserva su regla `nuvex-<cuenta>`, que
  sudo sigue aceptando. Mientras el ayudante responda, «Preparar» indica que ya
  está actualizado y no la toca. Solo se sustituye por `nuvex-<uid>` cuando el
  ayudante se reinstala o se repara: por ejemplo, si cambian el motor, OpenSSL
  o `HELPER_VERSION`, o si deja de responder.
- Con 3.4.0, una cuenta con punto nunca pudo usar el ayudante, porque sudo
  ignora esos archivos. Nuvex muestra que el ayudante no responde y ofrece
  prepararlo. Con los componentes al día solo se repone el ayudante y su
  regla, sin tocar el motor ni las reglas de otras cuentas.
- Si la persona cancela el diálogo, se informa del error y no cambia nada.

`tests/test_nuvexconfig.py` cubre esos casos con rutas, cuentas y diálogos
ficticios. También fija la huella del ayudante por `HELPER_VERSION`, de modo que
un cambio futuro del ayudante no pueda publicarse sin subir esa versión.

## Verificación automatizada

Con la preparación de la versión pasaron las 57 pruebas de Python, las 15 suites
de `tests/*.sh` (incluidas `test_interfaz.sh` y `test_interaccion.sh`) y
`git diff --check`. Hay dos regresiones nuevas del ayudante:

- La huella compara el ayudante que genera esta versión con el registrado para
  `HELPER_VERSION=3`, que coincide con el de 3.4.0.
- La prueba de actualización instala el ayudante y los componentes que prepara
  el instalador de 3.4.0 (`git show v3.4.0:nuvexctl.sh`) y los comprueba con
  las verificaciones reales de esta versión.

Se comprobó que fallan si cambian `HELPER_VERSION`, el ayudante generado o la
sustitución de la regla. La compilación local declara Xcode 27.2, el SDK 27.2 y Swift 6.4.2. Las rondas
de mejora y sus pruebas están en `docs/experiencia-de-usuario.md`. La simulación
de publicación vuelve a compilar y probar el commit congelado y comprueba el
Xcode, el SDK y Swift declarados por el paquete.

## Validación real

Una instalación real de 3.4.0 se actualizó con Sparkle al candidato simulado
desde `main`. Sparkle usó el delta y verificó su firma EdDSA. El requisito de
firma coincide con el de 3.4.0, el ayudante siguió al día sin diálogo de
administrador y la regla de sudo no cambió. El motor arrancó con el ayudante y
alcanzó el servidor. Esa conexión no terminó porque el correo con el código
llegó casi cuatro minutos tarde; el arreglo de Reintentar sale de ese caso.

Tras actualizar, el Llavero vuelve a pedir acceso por cada elemento: sin
Team ID, macOS identifica cada compilación por su `cdhash`. No es una
regresión de 3.5.0; se aborda en 4.0.

## Comprobaciones físicas o externas pendientes

- Actualizar con un túnel activo y confirmar un túnel real con 3.5.0.
- Abrir el candidato en macOS 14: arranque, alta, panel, Ajustes y panel del
  código, en claro y oscuro.
- Recorrido real del regreso desde Google a la conexión de origen.
- VoiceOver en el alta, el panel y Ajustes.
- La publicación en la imagen `xcode-27` solo se comprueba al publicar.
  `.github/workflows/pruebas.yml` ya pasa en esa imagen con el SDK 27.2. Allí
  macOS no activa la app, así que el foco y el teclado de `test_interaccion.sh`
  se comprueban solo en local, con la simulación de publicación.

No registres correos, OTP, tokens ni destinos privados.

## Compatibilidad y distribución

Se mantienen `local.gertcode.nuvex`, el protocolo 2, los perfiles y las entradas
del Llavero. No se cambia la identidad «Nuvex Release» ni la clave pública de
Sparkle, y `vendor/openfortivpn` no cambia, así que la publicación reutiliza el
motor publicado según la política de OpenSSL. `motor.sha256` y
`release-manifest.txt` declaran el OpenSSL con el que se compiló ese motor
(3.6.5), no el de la máquina que publica. El canal sigue siendo autofirmado y no
notarizado.
