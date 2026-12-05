#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
temporal="$(mktemp -d)"
trap 'rm -rf "$temporal"' EXIT

raiz_falsa="$temporal/repositorio/Nuvex"
mkdir -p "$raiz_falsa/scripts" "$raiz_falsa/Resources" \
  "$raiz_falsa/.build/artifacts/sparkle/Sparkle/bin" \
  "$temporal/bin" "$temporal/home/Desktop" "$temporal/tmp"
cp "$ROOT/Nuvex/scripts/configurar-publicacion.sh" "$raiz_falsa/scripts/"

printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$OPENSSL_PRUEBA"\n' > "$temporal/bin/brew"
printf '#!/usr/bin/env bash\nif [ "${1:-}" = find-identity ]; then printf "  1) ABC \\"Nuvex Release\\"\\n"; fi\n' \
  > "$temporal/bin/security"
printf '#!/usr/bin/env bash\ncase "${1:-}" in\n  auth) exit 0 ;;\n  secret) [ "${3:-}" != SPARKLE_ED_PRIVATE_KEY ] ;;\n  *) exit 0 ;;\nesac\n' > "$temporal/bin/gh"
printf '#!/usr/bin/env bash\ncase "${1:-}" in\n  -p) printf "clave-publica-prueba\\n" ;;\n  -x) printf "clave-privada-prueba\\n" > "$2" ;;\n  *) exit 1 ;;\nesac\n' \
  > "$raiz_falsa/.build/artifacts/sparkle/Sparkle/bin/generate_keys"
chmod 755 "$temporal/bin/brew" "$temporal/bin/security" "$temporal/bin/gh" \
  "$raiz_falsa/.build/artifacts/sparkle/Sparkle/bin/generate_keys"
printf 'certificado de prueba\n' > "$temporal/home/Desktop/Nuvex-Release-certificado.p12"

if HOME="$temporal/home" TMPDIR="$temporal/tmp" OPENSSL_PRUEBA="$temporal/openssl" \
  FRASE_CERTIFICADO='frase-de-prueba-no-real' PATH="$temporal/bin:$PATH" \
  bash "$raiz_falsa/scripts/configurar-publicacion.sh" >/dev/null 2>&1; then
  echo 'La configuración simulada debía fallar al guardar la clave EdDSA' >&2
  exit 1
fi

if find "$temporal/tmp" -mindepth 1 -print -quit | grep -q .; then
  echo 'La clave privada temporal no se limpió después del fallo simulado' >&2
  exit 1
fi

# En ejecuciones disparadas por una etiqueta, actions/checkout puede sustituir
# localmente el objeto anotado por una referencia ligera al mismo commit. Git
# rechaza restaurarla sin --force, aunque ambas apunten al mismo commit.
remoto_tags="$temporal/remoto-tags.git"
origen_tags="$temporal/origen-tags"
checkout_tags="$temporal/checkout-tags"
git init --bare --quiet "$remoto_tags"
git init --quiet "$origen_tags"
git -C "$origen_tags" config user.name 'Prueba Nuvex'
git -C "$origen_tags" config user.email 'prueba@nuvex.invalid'
printf 'nuvex\n' > "$origen_tags/README.md"
git -C "$origen_tags" add README.md
git -C "$origen_tags" commit --quiet -m inicial
git -C "$origen_tags" tag -a v9.9.9 -m 'Nuvex 9.9.9'
git -C "$origen_tags" remote add origin "$remoto_tags"
git -C "$origen_tags" push --quiet origin HEAD:main refs/tags/v9.9.9
git -C "$remoto_tags" symbolic-ref HEAD refs/heads/main
git clone --quiet "$remoto_tags" "$checkout_tags"
commit_tag="$(git -C "$checkout_tags" rev-parse 'refs/tags/v9.9.9^{commit}')"
git -C "$checkout_tags" tag -f v9.9.9 "$commit_tag" >/dev/null
[ "$(git -C "$checkout_tags" cat-file -t refs/tags/v9.9.9)" = commit ]
if git -C "$checkout_tags" fetch --tags --quiet origin 2>/dev/null; then
  echo 'El escenario debía reproducir el rechazo del tag anotado sin --force' >&2
  exit 1
fi
git -C "$checkout_tags" fetch --force --tags --quiet origin
[ "$(git -C "$checkout_tags" cat-file -t refs/tags/v9.9.9)" = tag ]

publicador="$ROOT/Nuvex/scripts/publicar.sh"
linea_limpieza="$(grep -nF 'rm -rf "$SALIDA"' "$publicador" | head -1 | cut -d: -f1)"
linea_motor="$(grep -nF 'if [ -n "$ANTERIOR" ] && git diff' "$publicador" | cut -d: -f1)"
linea_version_motor="$(grep -nF '[ "$OPENSSL_PREVIO" = "$OPENSSL_FIJADO" ] && [ "$RECETA_PREVIA" = "$RECETA_MOTOR" ]' "$publicador" | cut -d: -f1)"
linea_extraccion_motor="$(grep -nF 'MOTOR_EXTRAIDO="$(mktemp -d' "$publicador" | cut -d: -f1)"
linea_notas="$(grep -nF 'for paquete in "$SALIDA"/Nuvex-*.zip' "$publicador" | cut -d: -f1)"
linea_appcast="$(grep -nF 'git fetch --quiet origin gh-pages' "$publicador" | head -1 | cut -d: -f1)"
linea_appcast_obligatorio="$(grep -nF 'no se pudo recuperar el appcast publicado' "$publicador" | cut -d: -f1)"
linea_generacion="$(grep -nF '"$SPARKLE_BIN/generate_appcast" "${OPCIONES[@]}" "$SALIDA"' "$publicador" | tail -1 | cut -d: -f1)"
linea_ajuste="$(grep -nF 'scripts/ajustar_appcast.py' "$publicador" | cut -d: -f1)"
linea_validacion="$(grep -nF 'scripts/verificar_appcast.py' "$publicador" | cut -d: -f1)"
linea_congelado="$(grep -nF 'verificar_candidato_congelado' "$publicador" | tail -1 | cut -d: -f1)"
linea_sumas="$(grep -nF 'SUMAS="$SALIDA/SHA256SUMS"' "$publicador" | cut -d: -f1)"
linea_publicacion="$(grep -nF 'gh release create "$ETIQUETA"' "$publicador" | cut -d: -f1)"
[ "$linea_limpieza" -lt "$linea_motor" ]
[ "$linea_motor" -lt "$linea_version_motor" ]
[ "$linea_version_motor" -lt "$linea_extraccion_motor" ]
[ "$linea_appcast" -lt "$linea_appcast_obligatorio" ]
[ "$linea_appcast_obligatorio" -lt "$linea_notas" ]
[ "$linea_notas" -lt "$linea_generacion" ]
[ "$linea_generacion" -lt "$linea_ajuste" ]
[ "$linea_ajuste" -lt "$linea_validacion" ]
[ "$linea_validacion" -lt "$linea_congelado" ]
[ "$linea_congelado" -lt "$linea_sumas" ]
[ "$linea_sumas" -lt "$linea_publicacion" ]
! grep -qF '|| rm -f "$SALIDA/appcast.xml"' "$publicador"
grep -qF '[ "$COMPILACION" = "$COMPILACION_ESPERADA" ]' "$publicador"
grep -qF '[ "$COMMIT_PAQUETE" = "$COMMIT_CORTO" ]' "$publicador"
grep -qF '[ "$ARQUITECTURAS" = arm64 ]' "$publicador"
grep -qF 'git fetch --force --tags --quiet origin' "$publicador"
grep -qF '"$MANIFIESTO" "$SUMAS"' "$publicador"
# Al reutilizar el motor publicado se declara el OpenSSL con el que se compiló.
grep -qF 'OPENSSL_MOTOR="$OPENSSL_PREVIO"' "$publicador"
grep -qF 'OPENSSL_VERSION="${OPENSSL_MOTOR:-' "$publicador"
linea_openssl_motor="$(grep -nF 'OPENSSL_MOTOR="$OPENSSL_PREVIO"' "$publicador" | cut -d: -f1)"
linea_openssl_version="$(grep -nF 'OPENSSL_VERSION="${OPENSSL_MOTOR:-' "$publicador" | cut -d: -f1)"
[ "$linea_extraccion_motor" -lt "$linea_openssl_motor" ]
[ "$linea_openssl_motor" -lt "$linea_openssl_version" ]
# El motor reutilizado solo es válido con el mismo OpenSSL fijado y la misma
# receta (macOS mínimo); motor.sha256 registra ambas.
grep -qF 'OPENSSL_VERSION="${OPENSSL_MOTOR:-$OPENSSL_FIJADO}"' "$publicador"
grep -qF 'openssl-$OPENSSL_VERSION receta-$RECETA_MOTOR"' "$publicador"
! grep -qF 'brew list --versions openssl@3' "$publicador"
grep -qF 'source "$RAIZ_APP/scripts/plataforma.sh"' "$publicador"
grep -qF 'verificar_minimo_de_app "$APP"' "$publicador"
grep -qF "Print :LSMinimumSystemVersion" "$publicador"
grep -qF -- '--minimo-sistema "$MACOS_MINIMO"' "$publicador"
eval "$(grep -F 'campo_motor() {' "$publicador")"
[ "$(campo_motor "abc openssl-3.5.10 receta-macos-26.0" openssl-)" = 3.5.10 ]
[ "$(campo_motor "abc openssl-3.5.10 receta-macos-26.0" receta-)" = macos-26.0 ]
[ -z "$(campo_motor "abc openssl-3.6.2" receta-)" ]
[ -z "$(campo_motor "abc" openssl-)" ]

# Herramientas fijadas: la publicación las exige antes de compilar, comprueba
# las que declara el paquete y las registra en el manifiesto.
linea_herramientas="$(grep -nF 'scripts/herramientas.sh" --comprobar' "$publicador" | cut -d: -f1)"
linea_primera_compilacion="$(grep -nF '"$RAIZ_APP/build.sh"' "$publicador" | head -1 | cut -d: -f1)"
[ "$linea_herramientas" -lt "$linea_primera_compilacion" ]
grep -qF 'Print :$campo' "$publicador"
grep -qF '"sdk=$(herramienta sdk)"' "$publicador"
grep -qF '<key>NuvexSDK</key><string>$(herramienta sdk)</string>' "$ROOT/Nuvex/build.sh"
for flujo in publicar pruebas; do
  grep -qF 'runs-on: xcode-27' "$ROOT/.github/workflows/$flujo.yml"
  grep -qF 'Nuvex/scripts/herramientas.sh --comprobar' "$ROOT/.github/workflows/$flujo.yml"
done
grep -qE '^xcode=[0-9]+\.[0-9]+(\.[0-9]+)?$' "$ROOT/Nuvex/TOOLCHAIN"
grep -qE '^sdk=[0-9]+\.[0-9]+(\.[0-9]+)?$' "$ROOT/Nuvex/TOOLCHAIN"

# herramientas.sh con Xcode, xcrun y Swift simulados.
herramientas_bin="$temporal/herramientas-bin"
mkdir -p "$herramientas_bin"
cat > "$herramientas_bin/xcodebuild" <<'FALSO'
#!/usr/bin/env bash
[ -n "${XCODE_PRUEBA:-}" ] || exit 1
printf 'Xcode %s\nBuild version 00X00\n' "$XCODE_PRUEBA"
FALSO
cat > "$herramientas_bin/xcrun" <<'FALSO'
#!/usr/bin/env bash
case "$*" in
  "--sdk macosx --show-sdk-path") printf '/SDKs/MacOSX%s.sdk\n' "$SDK_PRUEBA" ;;
  "--sdk /SDKs/MacOSX$SDK_PRUEBA.sdk --show-sdk-version") printf '%s\n' "$SDK_PRUEBA" ;;
  "swift --version") printf 'Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9)\nTarget: arm64-apple-macosx\n' ;;
  *) exit 1 ;;
esac
FALSO
chmod 755 "$herramientas_bin/xcodebuild" "$herramientas_bin/xcrun"
fijadas="$temporal/TOOLCHAIN"
printf '# prueba\nxcode=27.2\nsdk=27.2\n' > "$fijadas"
herramientas() {
  env -u SDKROOT PATH="$herramientas_bin:$PATH" NUVEX_HERRAMIENTAS="$fijadas" \
    bash "$ROOT/Nuvex/scripts/herramientas.sh" "$@"
}
salida="$(XCODE_PRUEBA=27.2 SDK_PRUEBA=27.2 herramientas --comprobar)"
[ "$salida" = $'xcode=27.2\nsdk=27.2\nswift=6.4.2' ]
if XCODE_PRUEBA=27.1 SDK_PRUEBA=27.2 herramientas --comprobar >/dev/null 2>"$temporal/error"; then
  echo 'Un Xcode distinto del fijado debía impedir la publicación' >&2
  exit 1
fi
grep -qF 'Nuvex se valida con Xcode 27.2' "$temporal/error"
if XCODE_PRUEBA=27.2 SDK_PRUEBA=27.0 herramientas --comprobar >/dev/null 2>&1; then
  echo 'Un SDK distinto del fijado debía impedir la publicación' >&2
  exit 1
fi
if SDK_PRUEBA=27.2 herramientas >/dev/null 2>"$temporal/error"; then
  echo 'Sin Xcode no se pueden identificar las herramientas' >&2
  exit 1
fi
grep -qF 'no se encontró Xcode' "$temporal/error"
# Sin --comprobar solo informa, aunque no coincidan.
[ "$(XCODE_PRUEBA=27.1 SDK_PRUEBA=27.0 herramientas | head -1)" = 'xcode=27.1' ]
printf 'xcode=27.2\n' > "$fijadas"
if XCODE_PRUEBA=27.2 SDK_PRUEBA=27.2 herramientas --comprobar >/dev/null 2>&1; then
  echo 'TOOLCHAIN sin sdk= debía rechazarse' >&2
  exit 1
fi
# Swift ausente: la causa también llega a quien publica. Va al final porque
# deja sin Swift al xcrun simulado.
sed -i '' 's/^  "swift --version").*/  "swift --version") exit 1 ;;/' "$herramientas_bin/xcrun"
if XCODE_PRUEBA=27.2 SDK_PRUEBA=27.2 herramientas >/dev/null 2>"$temporal/error"; then
  echo 'Sin Swift no se pueden identificar las herramientas' >&2
  exit 1
fi
grep -qF 'no se pudo leer la versión de Swift' "$temporal/error"

echo 'Publicación: candidato congelado, artefactos y checksums conservan el orden seguro'
echo 'Publicación: Xcode y SDK fijados, comprobados y registrados'
