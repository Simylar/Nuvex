#!/usr/bin/env bash
# Las pruebas y las muestras no pueden tocar la Mac real: hogar, preferencias,
# Llavero, ayudante, inicio de sesión ni avisos. Este script lo comprueba en el
# código (para que no vuelva un acceso directo) y en ejecución.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/Nuvex/Sources/Nuvex"
CHECKS="$ROOT/Nuvex/Tests"
fallos=0

falla() { echo "entorno: $*" >&2; fallos=$((fallos + 1)); }

# Solo EntornoNuvex.swift puede usar cada acceso directo; EntornoChecks.swift
# compara con el dominio real para demostrar que no se escribe en él.
solo_en_entorno() {
  local patron="$1" descripcion="$2"; shift 2
  local encontrados
  encontrados="$(grep -rnE "$patron" "$@" --include='*.swift' | grep -vE "/Entorno(Nuvex|Checks)\.swift:" || true)"
  if [ -n "$encontrados" ]; then
    falla "$descripcion fuera de EntornoNuvex.swift:"
    echo "$encontrados" >&2
  fi
}

solo_en_entorno 'SecItem(CopyMatching|Add|Update|Delete)' 'acceso directo al Llavero' "$APP" "$CHECKS"
solo_en_entorno '/usr/bin/security' 'consulta del Llavero con security' "$APP"
solo_en_entorno 'getpwuid' 'hogar real' "$APP"
solo_en_entorno 'UserDefaults\.standard|UserDefaults = \.standard|UserDefaults\(suiteName' 'preferencias reales' "$APP" "$CHECKS"

sin_almacen="$(grep -rn '@AppStorage(' "$APP" --include='*.swift' | grep -v 'store: EntornoNuvex.defaults' || true)"
[ -z "$sin_almacen" ] || { falla '@AppStorage sin el almacén del entorno:'; echo "$sin_almacen" >&2; }

fuera_de() {
  local patron="$1" archivo="$2" descripcion="$3" encontrados
  encontrados="$(grep -rn "$patron" "$APP" --include='*.swift' | grep -v "/$archivo:" || true)"
  [ -z "$encontrados" ] || { falla "$descripcion fuera de $archivo:"; echo "$encontrados" >&2; }
}
fuera_de 'SMAppService' 'Soporte.swift' 'inicio de sesión de macOS'
fuera_de 'UNUserNotificationCenter' 'Notificaciones.swift' 'centro de avisos'

# Cada proceso de la app se autoriza justo antes de crearse.
while IFS=: read -r archivo linea _; do
  [ "${archivo##*/}" = EntornoNuvex.swift ] && continue
  desde=$((linea > 3 ? linea - 3 : 1))
  if ! sed -n "${desde},${linea}p" "$archivo" | grep -q 'EntornoNuvex.autorizarProceso'; then
    falla "proceso sin autorizar en ${archivo#"$ROOT"/}:$linea"
  fi
done < <(grep -rn 'Process()' "$APP" --include='*.swift')

# Y recibe el hogar aislado aunque no se indique entorno: cada Process() tiene
# su entornoProceso en las líneas siguientes.
while IFS=: read -r archivo linea _; do
  [ "${archivo##*/}" = EntornoNuvex.swift ] && continue
  if ! sed -n "${linea},$((linea + 6))p" "$archivo" | grep -q 'EntornoNuvex.entornoProceso'; then
    falla "proceso sin entorno aislado en ${archivo#"$ROOT"/}:$linea"
  fi
done < <(grep -rn 'Process()' "$APP" --include='*.swift')

sin_entorno="$(grep -rn '\.environment = ' "$APP" --include='*.swift' | grep -v '/EntornoNuvex.swift:' | grep -v 'EntornoNuvex.entornoProceso' || true)"
[ -z "$sin_entorno" ] || { falla 'proceso con entorno sin pasar por EntornoNuvex.entornoProceso:'; echo "$sin_entorno" >&2; }

# Toda prueba que compile código de la app lo hace en el entorno aislado.
for prueba in "$ROOT"/tests/test_*.sh; do
  python3 -I - "$prueba" <<'PY' || fallos=$((fallos + 1))
import re, sys
ruta = sys.argv[1]
texto = open(ruta, encoding="utf-8").read().replace("\\\n", " ")
for orden in (l for l in texto.splitlines() if re.search(r"(^|\s)swiftc\s", l)):
    if "Sources/Nuvex/" in orden and not ("-D NUVEX_PRUEBAS" in orden and "Sources/Nuvex/EntornoNuvex.swift" in orden):
        print(f"entorno: {ruta}: compila la app sin -D NUVEX_PRUEBAS y EntornoNuvex.swift", file=sys.stderr)
        sys.exit(1)
PY
done

# La app publicada usa los datos reales solo con su identificador.
publicado="$(sed -n 's/.*identificadorPublicado = "\(.*\)"/\1/p' "$APP/EntornoNuvex.swift")"
grep -q "<string>$publicado</string>" "$ROOT/Nuvex/build.sh" \
  || falla "build.sh no publica el identificador $publicado que EntornoNuvex exige"

[ "$fallos" -eq 0 ] || exit 1

if [ -z "${SDKROOT:-}" ]; then
  SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
fi
CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT/.build-cache/clang}"
export SDKROOT CLANG_MODULE_CACHE_PATH
mkdir -p "$CLANG_MODULE_CACHE_PATH"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -D NUVEX_PRUEBAS "$APP/EntornoNuvex.swift" "$APP/AlmacenSecretos.swift" \
  "$APP/Modelos.swift" "$APP/Soporte.swift" "$APP/Preferencias.swift" \
  "$APP/Proceso.swift" "$APP/AccesoLlavero.swift" \
  "$CHECKS/EntornoChecks.swift" \
  -o "$tmp/entorno-checks"

salida="$("$tmp/entorno-checks")"
echo "$salida"
raiz_principal="$(printf '%s\n' "$salida" | sed -n 's/^raiz=//p')"
[ -z "$raiz_principal" ] || { echo 'entorno: el proceso principal no debía anunciar su raíz' >&2; exit 1; }

# Cada intento de usar la Mac real detiene el proceso al momento.
for modo in ayudante sudo shell env guion llavero-cli inicio-sesion; do
  # La subshell recoge el aviso de bash sobre la señal del hijo.
  if ( "$tmp/entorno-checks" "$modo" > "$tmp/$modo.out" 2> "$tmp/$modo.err"; exit $? ) 2>/dev/null; then
    echo "entorno: «$modo» terminó bien y debía detenerse" >&2
    cat "$tmp/$modo.out" >&2
    exit 1
  fi
  raiz="$(sed -n 's/^raiz=//p' "$tmp/$modo.out")"
  case "$raiz" in
    /private/tmp/nvx-??????) rm -rf -- "$raiz" ;;
    *) echo "entorno: «$modo» no anunció una raíz aislada válida" >&2; exit 1 ;;
  esac
  if grep -q 'no se detuvo' "$tmp/$modo.out" || ! grep -q 'Nuvex aislado: se intentó' "$tmp/$modo.err"; then
    echo "entorno: «$modo» no se detuvo por el entorno aislado" >&2
    cat "$tmp/$modo.err" >&2
    exit 1
  fi
done
echo 'Entorno: el ayudante, sudo, intérpretes, security y el inicio de sesión se detienen en pruebas'

# Sin -D NUVEX_PRUEBAS, un ejecutable que no es la app publicada no arranca:
# olvidar la marca no puede dejar una prueba con los datos reales.
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  "$APP/EntornoNuvex.swift" "$APP/AlmacenSecretos.swift" \
  "$APP/Modelos.swift" "$APP/Soporte.swift" "$APP/Preferencias.swift" \
  "$APP/Proceso.swift" "$APP/AccesoLlavero.swift" \
  "$CHECKS/EntornoChecks.swift" \
  -o "$tmp/entorno-sin-marca"
if ( "$tmp/entorno-sin-marca" > "$tmp/sin-marca.out" 2> "$tmp/sin-marca.err"; exit $? ) 2>/dev/null; then
  echo 'entorno: una prueba sin -D NUVEX_PRUEBAS no debía arrancar' >&2
  exit 1
fi
grep -q "Nuvex solo usa los datos de la Mac como local.gertcode.nuvex" "$tmp/sin-marca.err" || {
  echo 'entorno: la prueba sin marca se detuvo por otro motivo' >&2
  cat "$tmp/sin-marca.err" >&2
  exit 1
}
echo 'Entorno: sin la marca de pruebas, un ejecutable ajeno no usa los datos reales'
