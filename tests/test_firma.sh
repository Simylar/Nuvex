#!/usr/bin/env bash
# Entorno reforzado: los programas que manejan contraseñas y códigos no cargan
# bibliotecas ajenas, y siguen funcionando con las suyas.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/Nuvex/Nuvex.app"
RECURSOS="$APP/Contents/Resources"
[ -x "$RECURSOS/nuvex-config" ] || { echo "Compila Nuvex antes de esta prueba" >&2; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

for binario in "$APP" "$RECURSOS/nuvex-config" "$RECURSOS/bin/nuvex" "$RECURSOS/nuvex-sondeo"; do
  codesign --verify --strict "$binario"
  [[ "$(codesign -dv "$binario" 2>&1)" =~ flags=0x[0-9a-f]+\([a-z,-]*runtime ]] \
    || { echo "Sin entorno reforzado: $binario" >&2; exit 1; }
done
# Solo cargan bibliotecas de otro firmante la app (Sparkle) y el sondeo (OpenSSL).
for binario in "$RECURSOS/nuvex-config" "$RECURSOS/bin/nuvex"; do
  if [[ "$(codesign -d --entitlements - "$binario" 2>/dev/null)" == *com.apple.security* ]]; then
    echo "Permisos de más en $binario" >&2; exit 1
  fi
done
permisos="$(codesign -d --entitlements - "$APP" 2>/dev/null | grep -o 'com\.apple\.security[a-z.-]*' | sort -u)"
[ "$permisos" = com.apple.security.cs.disable-library-validation ] \
  || { echo "Permisos inesperados en la app: $permisos" >&2; exit 1; }

# macOS solo hace cumplir el entorno reforzado con la protección del sistema
# (SIP) activa. Hay ejecutores de CI que la tienen desactivada: allí se comprueba
# la firma, no el rechazo, y se dice. Con SIP activa todo es obligatorio.
sip="$(csrutil status 2>/dev/null || true)"
rechaza=true
case "$sip" in *'status: disabled'*) rechaza=false ;; esac

cat > "$tmp/ajena.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
__attribute__((constructor)) static void entrar(void) {
  FILE *f = fopen(getenv("NUVEX_MARCA"), "w");
  if (f) fclose(f);
}
C
cc -dynamiclib "$tmp/ajena.c" -o "$tmp/ajena.dylib"
printf 'int main(void) { return 0; }\n' > "$tmp/control.c"
cc "$tmp/control.c" -o "$tmp/control"
intentar() {
  rm -f "$tmp/marca"
  XDG_CONFIG_HOME="$tmp/config" NUVEX_MARCA="$tmp/marca" DYLD_INSERT_LIBRARIES="$tmp/ajena.dylib" "$@" \
    >"$tmp/salida" 2>&1 </dev/null || true
  [ -e "$tmp/marca" ]
}
intentar "$tmp/control" || { echo "La biblioteca de prueba no funciona" >&2; exit 1; }
rechazar() {
  if intentar "$@" && $rechaza; then echo "Cargó una biblioteca ajena: $1" >&2; exit 1; fi
  # Tiene que haberse ejecutado: su salida lo demuestra.
  grep -q "$esperado" "$tmp/salida" || { echo "No se ejecutó $1" >&2; cat "$tmp/salida" >&2; exit 1; }
}
esperado='^\[\]$' rechazar "$RECURSOS/nuvex-config" list
esperado='Uso: nuvex' rechazar "$RECURSOS/bin/nuvex" --help
esperado='uso: nuvex-sondeo' rechazar "$RECURSOS/nuvex-sondeo"

[ "$(XDG_CONFIG_HOME="$tmp/config" "$RECURSOS/nuvex-config" list)" = '[]' ]
# El sondeo carga su OpenSSL: sin argumentos explica su uso, no falla al cargar.
"$RECURSOS/nuvex-sondeo" >"$tmp/sondeo" 2>&1 || true
if grep -qi 'library not loaded\|dyld' "$tmp/sondeo"; then cat "$tmp/sondeo" >&2; exit 1; fi
# Un programa firmado como la app carga Sparkle; sin el permiso de bibliotecas,
# no. Así se sabe que hace falta y que la comprobación detecta el fallo.
printf '%s\n' '#include <dlfcn.h>' \
  'int main(int n, char **a) { return n == 2 && dlopen(a[1], RTLD_NOW) ? 0 : 1; }' > "$tmp/cargar.c"
cc "$tmp/cargar.c" -o "$tmp/cargar"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Sparkle"
codesign --force --options runtime --entitlements "$ROOT/Nuvex/Resources/bibliotecas.entitlements" \
  --sign - "$tmp/cargar" 2>/dev/null
"$tmp/cargar" "$SPARKLE" || { echo "Sparkle no se carga con el entorno reforzado" >&2; exit 1; }
cp "$tmp/cargar" "$tmp/sin-permiso"
codesign --force --options runtime --sign - "$tmp/sin-permiso" 2>/dev/null
if "$tmp/sin-permiso" "$SPARKLE" && $rechaza; then echo "El permiso de bibliotecas ya no hace falta" >&2; exit 1; fi
if $rechaza; then
  echo "Entorno reforzado: correcto"
else
  echo "Entorno reforzado: firma correcta; rechazo sin comprobar porque SIP está desactivada en esta máquina"
fi
