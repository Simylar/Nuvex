# Nuvex 4.0.1 — Resumen técnico de release

Las novedades para quien usa la app están en `CHANGELOG.md`. Este documento
registra el alcance, la validación y las limitaciones; no acredita por sí solo
su publicación.

## Alcance desde 4.0.0

- **Sin Python en ejecución.** `/usr/bin/python3` solo funciona con las
  herramientas de desarrollo de Apple; sin ellas, `nuvexctl list` fallaba y
  **Conectar** quedaba desactivado. `Nuvex/Sources/nuvex-config` sustituye a
  `nuvexconfig.py` y `nuvexconnect.py`, y `/usr/bin/perl` (incluido en macOS) toma el
  bloqueo del instalador, sobre el mismo archivo.
- **Entorno reforzado** en la app, `nuvex`, `nuvex-config` y `nuvex-sondeo`.
- **openfortivpn 1.24.2**, con los tres cambios propios: el aviso de código (dos
  líneas) y la confianza limitada a la opción elegida.
- **Sparkle 2.11.1.**
- **Registro con fecha** en formato fijo.
- **INSTALAR.md** nuevo, con la descarga y la primera apertura.

## Actualización desde 4.0.0

- El motor cambia, así que macOS pide una vez la autorización de administrador
  para actualizar el ayudante. `HELPER_VERSION` sigue en 4: el ayudante hace lo
  mismo.
- El formato de `profiles.json` y su huella no cambian. Volver a 4.0.0 es
  posible.

## Diferencias aceptadas frente al configurador en Python

- Un `profiles.json` editado a mano con `"version": true` ya no se acepta.
- Si un perfil tiene varios errores, el que se informa puede ser otro.

## Comprobaciones físicas pendientes

- Primera instalación en una Mac sin herramientas de desarrollo: descarga,
  apertura con Gatekeeper, alta y túnel. Las pruebas solo simulan su ausencia.
- Actualizar con Sparkle una 4.0.0 real: un diálogo de administrador y un túnel.
