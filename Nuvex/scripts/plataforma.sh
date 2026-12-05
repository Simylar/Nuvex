# Plataforma de Nuvex: una sola fuente para el macOS mínimo y el OpenSSL que
# viaja dentro de la app. Lo cargan build.sh, openssl.sh, publicar.sh y las
# pruebas. Package.swift debe declarar el mismo mínimo (tests/test_plataforma.sh).

# Todas las Mac con Apple Silicon pueden instalar macOS 26 y Apple publica
# parches de seguridad para él. Ningún binario de la app puede exigir más.
MACOS_MINIMO="26.0"

# OpenSSL 3.5 es la rama con soporte extendido (hasta el 8 de abril de 2030).
# Se compila desde el código oficial con este hash, comprobado en GitHub y en
# openssl-library.org: no depende del macOS para el que compile Homebrew.
OPENSSL_FIJADO="3.5.10"
OPENSSL_SHA256="809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03"

# Identifica cómo se compila el motor. Si cambia, el motor publicado anterior
# no se reutiliza: sus bytes ya no corresponden a esta receta.
RECETA_MOTOR="macos-$MACOS_MINIMO"

# macOS mínimo que declara un binario Mach-O: «minos» de LC_BUILD_VERSION o
# «version» del antiguo LC_VERSION_MIN_MACOSX. En un binario universal, el
# mayor de todas sus arquitecturas. Vacío si no declara ninguno; falla si el
# binario no se puede inspeccionar.
minimo_de_binario() {
  local carga
  carga="$(otool -arch all -l "$1" 2>/dev/null)" || return 1
  printf '%s\n' "$carga" | awk '
    $1 == "cmd" { comando = $2; next }
    comando == "LC_BUILD_VERSION" && $1 == "minos" { print $2; comando = "" }
    comando == "LC_VERSION_MIN_MACOSX" && $1 == "version" { print $2; comando = "" }
  ' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1
}

# Verdadero si la versión $1 es mayor que $2 (comparación numérica por partes).
version_mayor() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$1" ]
}

# Falla si algún binario de la app exige un macOS posterior a MACOS_MINIMO.
verificar_minimo_de_app() {
  local app="$1" archivo minimo fallos=0
  while IFS= read -r -d '' archivo; do
    file -b "$archivo" | grep -q 'Mach-O' || continue
    # Se llama con «||», que desactiva errexit: cada fallo se comprueba aquí.
    if ! minimo="$(minimo_de_binario "$archivo")" || [ -z "$minimo" ]; then
      printf 'No se pudo comprobar su macOS mínimo: %s\n' "${archivo#"$app"/}" >&2
      fallos=1
    elif version_mayor "$minimo" "$MACOS_MINIMO"; then
      printf 'Exige macOS %s (mínimo de Nuvex: %s): %s\n' "$minimo" "$MACOS_MINIMO" "${archivo#"$app"/}" >&2
      fallos=1
    fi
  done < <(find "$app" -type f -print0)
  return "$fallos"
}
