#!/usr/bin/env bash
# Herramientas de compilación de Nuvex.
#
# Uso: scripts/herramientas.sh [--comprobar]
#   (sin opciones)  Muestra Xcode, el SDK de macOS y Swift en uso (clave=valor).
#   --comprobar     Además falla si Xcode o el SDK no son los de Nuvex/TOOLCHAIN.
#
# El SDK es el de SDKROOT o, si no está definido, el de las herramientas
# seleccionadas con xcode-select o DEVELOPER_DIR, igual que en build.sh.
set -euo pipefail

RAIZ_APP="$(cd "$(dirname "$0")/.." && pwd)"
FIJADAS="${NUVEX_HERRAMIENTAS:-$RAIZ_APP/TOOLCHAIN}"
falla() { printf 'herramientas: %s\n' "$*" >&2; exit 1; }

COMPROBAR=false
case "${1:-}" in
  "") ;;
  --comprobar) COMPROBAR=true ;;
  *) falla "uso: $0 [--comprobar]" ;;
esac

sdk_ruta="${SDKROOT:-}"
[ -n "$sdk_ruta" ] || sdk_ruta="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)" \
  || falla "no se encontró el SDK de macOS"
sdk="$(xcrun --sdk "$sdk_ruta" --show-sdk-version 2>/dev/null)" && [ -n "$sdk" ] \
  || falla "no se pudo leer la versión del SDK en $sdk_ruta"
# Con pipefail, una herramienta que falla haría terminar la asignación sin
# explicar la causa; por eso cada lectura lleva su propio diagnóstico.
xcode="$(xcodebuild -version 2>/dev/null | sed -n 's/^Xcode //p' | head -1)" || xcode=""
[ -n "$xcode" ] || falla "no se encontró Xcode; selecciónalo con xcode-select o DEVELOPER_DIR"
swift="$(xcrun swift --version 2>/dev/null | sed -n 's/.*Apple Swift version \([0-9][0-9.]*\).*/\1/p' | head -1)" || swift=""
[ -n "$swift" ] || falla "no se pudo leer la versión de Swift"

if [ "$COMPROBAR" = true ]; then
  [ -r "$FIJADAS" ] || falla "falta $FIJADAS"
  esperado_xcode="$(sed -n 's/^xcode=//p' "$FIJADAS" | head -1)"
  esperado_sdk="$(sed -n 's/^sdk=//p' "$FIJADAS" | head -1)"
  [ -n "$esperado_xcode" ] && [ -n "$esperado_sdk" ] \
    || falla "$FIJADAS debe declarar xcode= y sdk="
  if [ "$xcode" != "$esperado_xcode" ] || [ "$sdk" != "$esperado_sdk" ]; then
    falla "Nuvex se valida con Xcode $esperado_xcode y el SDK de macOS $esperado_sdk, pero están en uso Xcode $xcode y el SDK $sdk. Selecciona Xcode $esperado_xcode con xcode-select o DEVELOPER_DIR, o actualiza Nuvex/TOOLCHAIN después de revisar la app"
  fi
fi

printf 'xcode=%s\nsdk=%s\nswift=%s\n' "$xcode" "$sdk" "$swift"
