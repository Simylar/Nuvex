#!/usr/bin/env bash
# El macOS mínimo y el OpenSSL fijado salen de una sola fuente
# (Nuvex/scripts/plataforma.sh) y ningún binario de la app exige más.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/Nuvex/scripts/plataforma.sh"
temporal="$(mktemp -d)"
trap 'rm -rf "$temporal"' EXIT

# Package.swift declara el mismo mínimo («26.0» → «.v26»).
grep -qF ".macOS(.v${MACOS_MINIMO%%.*})" "$ROOT/Nuvex/Package.swift"
[ "${MACOS_MINIMO#*.}" = 0 ]

# build.sh toma el mínimo, el OpenSSL y la receta de plataforma.sh.
compilador="$ROOT/Nuvex/build.sh"
grep -qF 'source scripts/plataforma.sh' "$compilador"
grep -qF 'OPENSSL_PREFIX="$(scripts/openssl.sh)"' "$compilador"
grep -qF '<key>LSMinimumSystemVersion</key><string>$MACOS_MINIMO</string>' "$compilador"
grep -qF 'cc -O2 -Wall -Werror "-mmacosx-version-min=$MACOS_MINIMO"' "$compilador"
grep -qF 'CFLAGS="-O2 -mmacosx-version-min=$MACOS_MINIMO" LDFLAGS="-mmacosx-version-min=$MACOS_MINIMO"' "$compilador"
grep -qF 'openssl-$OPENSSL_FIJADO $OPENSSL_SHA256 $RECETA_MOTOR' "$compilador"
grep -qF 'verificar_minimo_de_app "$APP"' "$compilador"
! grep -qF 'brew' "$compilador"

# OpenSSL se compila desde el código oficial comprobado, sin rutas de la Mac
# donde se compiló.
compilador_openssl="$ROOT/Nuvex/scripts/openssl.sh"
grep -qF '!= "$OPENSSL_SHA256"' "$compilador_openssl"
grep -qF '"-mmacosx-version-min=$MACOS_MINIMO"' "$compilador_openssl"
grep -qF 'grep -rlF "$ROOT" "$PREFIJO/lib"' "$compilador_openssl"
[[ "$OPENSSL_SHA256" =~ ^[0-9a-f]{64}$ ]]

# Comparación de versiones por partes.
version_mayor 26.1 26.0
version_mayor 27.0 26.4
version_mayor 26.0.1 26.0
! version_mayor 26.0 26.0
! version_mayor 14.0 26.0
! version_mayor 9.0 26.0

# verificar_minimo_de_app ignora lo que no es Mach-O y señala solo los
# binarios que exigen más que el mínimo.
printf 'int main(void){return 0;}\n' > "$temporal/vacio.c"
app="$temporal/Muestra.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
printf 'texto\n' > "$app/Contents/Resources/nota.txt"
cc -arch arm64 "-mmacosx-version-min=$MACOS_MINIMO" "$temporal/vacio.c" -o "$app/Contents/MacOS/igual"
cc -arch arm64 -mmacosx-version-min=14.0 "$temporal/vacio.c" -o "$app/Contents/Resources/anterior"
[ "$(minimo_de_binario "$app/Contents/MacOS/igual")" = "$MACOS_MINIMO" ]
[ -z "$(minimo_de_binario "$app/Contents/Resources/nota.txt")" ]
verificar_minimo_de_app "$app" 2>"$temporal/errores"
[ ! -s "$temporal/errores" ]
posterior="$((${MACOS_MINIMO%%.*} + 1)).0"
cc -arch arm64 "-mmacosx-version-min=$posterior" "$temporal/vacio.c" -o "$app/Contents/Resources/posterior"
! verificar_minimo_de_app "$app" 2>"$temporal/errores"
grep -qF "Exige macOS $posterior (mínimo de Nuvex: $MACOS_MINIMO): Contents/Resources/posterior" "$temporal/errores"
[ "$(wc -l < "$temporal/errores")" -eq 1 ]
rm "$app/Contents/Resources/posterior"

# El formato antiguo (LC_VERSION_MIN_MACOSX) también se lee.
cc -arch x86_64 -mmacosx-version-min=10.13 "$temporal/vacio.c" -o "$temporal/antiguo"
otool -l "$temporal/antiguo" | grep -qF 'cmd LC_VERSION_MIN_MACOSX'
[ "$(minimo_de_binario "$temporal/antiguo")" = 10.13 ]

# En un binario universal manda la arquitectura más exigente.
cc -arch x86_64 "-mmacosx-version-min=$posterior" "$temporal/vacio.c" -o "$temporal/intel"
lipo -create "$app/Contents/MacOS/igual" "$temporal/intel" -output "$app/Contents/MacOS/universal"
[ "$(minimo_de_binario "$app/Contents/MacOS/universal")" = "$posterior" ]
! verificar_minimo_de_app "$app" 2>"$temporal/errores"
grep -qF "Exige macOS $posterior (mínimo de Nuvex: $MACOS_MINIMO): Contents/MacOS/universal" "$temporal/errores"
rm "$app/Contents/MacOS/universal"

# Un Mach-O cuyo mínimo no se puede leer no se da por bueno.
head -c 200 "$app/Contents/MacOS/igual" > "$app/Contents/MacOS/con espacio"
! verificar_minimo_de_app "$app" 2>"$temporal/errores"
grep -qF 'No se pudo comprobar su macOS mínimo: Contents/MacOS/con espacio' "$temporal/errores"
rm "$app/Contents/MacOS/con espacio"
verificar_minimo_de_app "$app"

# Si la app está compilada, ella misma cumple su mínimo.
compilada="$ROOT/Nuvex/Nuvex.app"
if [ -d "$compilada" ]; then
  [ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$compilada/Contents/Info.plist")" = "$MACOS_MINIMO" ]
  verificar_minimo_de_app "$compilada"
  for binario in openfortivpn nuvex-sondeo; do
    for biblioteca in libssl.3.dylib libcrypto.3.dylib; do
      otool -L "$compilada/Contents/Resources/$binario" | grep -qF "@loader_path/$biblioteca"
    done
  done
fi

echo "Plataforma: macOS $MACOS_MINIMO y OpenSSL $OPENSSL_FIJADO en todos los binarios"
