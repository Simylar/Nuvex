#!/usr/bin/env bash
# Compila el OpenSSL fijado en plataforma.sh para el macOS mínimo de Nuvex y
# escribe en la salida estándar la carpeta donde quedó (lib, include, pkgconfig
# y LICENSE.txt). La compilación se guarda en .build-cache y se reutiliza.
#
# El código se descarga de la publicación oficial y se rechaza si su SHA-256 no
# coincide. NUVEX_OPENSSL_FUENTE permite usar un archivo ya descargado, que se
# comprueba igual.
set -euo pipefail
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPTS/plataforma.sh"
ROOT="$(cd "$SCRIPTS/../.." && pwd)"
CACHE="$ROOT/.build-cache/openssl"
PREFIJO="$CACHE/$OPENSSL_FIJADO-macos$MACOS_MINIMO-arm64"
LISTO="$PREFIJO/.nuvex-listo"
RECETA="openssl-$OPENSSL_FIJADO $OPENSSL_SHA256 macos-$MACOS_MINIMO arm64 rutas-raiz-1"

if [ -f "$LISTO" ] && [ "$(cat "$LISTO")" = "$RECETA" ]; then
  printf '%s\n' "$PREFIJO"
  exit 0
fi

printf '==> Compilando OpenSSL %s para macOS %s (una sola vez)\n' "$OPENSSL_FIJADO" "$MACOS_MINIMO" >&2
mkdir -p "$CACHE"
FUENTE="${NUVEX_OPENSSL_FUENTE:-$CACHE/openssl-$OPENSSL_FIJADO.tar.gz}"
if [ ! -f "$FUENTE" ]; then
  [ -z "${NUVEX_OPENSSL_FUENTE:-}" ] || { echo "No existe NUVEX_OPENSSL_FUENTE: $FUENTE" >&2; exit 1; }
  DESCARGA="$(mktemp "$CACHE/descarga-XXXXXX")"
  curl -fsSL --retry 3 \
    "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_FIJADO/openssl-$OPENSSL_FIJADO.tar.gz" \
    -o "$DESCARGA" || { rm -f "$DESCARGA"; echo "No se pudo descargar OpenSSL $OPENSSL_FIJADO" >&2; exit 1; }
  mv "$DESCARGA" "$FUENTE"
fi
if [ "$(shasum -a 256 "$FUENTE" | cut -d' ' -f1)" != "$OPENSSL_SHA256" ]; then
  [ -n "${NUVEX_OPENSSL_FUENTE:-}" ] || rm -f "$FUENTE"
  echo "El código de OpenSSL $OPENSSL_FIJADO no coincide con su SHA-256 fijado; se descarta" >&2
  exit 1
fi

TRABAJO="$(mktemp -d "$CACHE/compilacion-XXXXXX")"
trap 'rm -rf "$TRABAJO"' EXIT
tar -xzf "$FUENTE" -C "$TRABAJO"
rm -rf "$PREFIJO"
export MACOSX_DEPLOYMENT_TARGET="$MACOS_MINIMO"
# Las rutas que OpenSSL lleva grabadas (openssl.cnf, módulos y motores)
# apuntan a carpetas que solo root puede crear, junto al motor instalado: el
# motor, que corre como root, nunca carga configuración ni módulos ajenos, y
# la app no lleva rutas de la Mac donde se compiló. Se instala en una carpeta
# de trabajo y se mueve a la caché. Nuvex siempre indica los certificados de
# confianza (--ca-file o la huella).
RAIZ_GRABADA="/Library/PrivilegedHelperTools/Nuvex/openssl"
(
  cd "$TRABAJO/openssl-$OPENSSL_FIJADO"
  ./Configure darwin64-arm64-cc shared no-tests \
    --prefix="$RAIZ_GRABADA" --libdir=lib \
    --openssldir=/Library/PrivilegedHelperTools/Nuvex/ssl \
    "-mmacosx-version-min=$MACOS_MINIMO" >&2
  make -j"$(sysctl -n hw.ncpu)" >&2
  make install_sw DESTDIR="$TRABAJO/destino" >&2
  cp LICENSE.txt "$TRABAJO/destino$RAIZ_GRABADA/LICENSE.txt"
)
mv "$TRABAJO/destino$RAIZ_GRABADA" "$PREFIJO"
if grep -rlF "$ROOT" "$PREFIJO/lib" >/dev/null 2>&1; then
  echo "OpenSSL lleva grabada la ruta de compilación" >&2
  exit 1
fi
for biblioteca in libssl.3.dylib libcrypto.3.dylib; do
  minimo="$(minimo_de_binario "$PREFIJO/lib/$biblioteca")"
  [ "$minimo" = "$MACOS_MINIMO" ] \
    || { echo "OpenSSL quedó para macOS $minimo y se esperaba $MACOS_MINIMO" >&2; exit 1; }
done
printf '%s\n' "$RECETA" > "$LISTO"
printf '%s\n' "$PREFIJO"
