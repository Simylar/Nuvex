#!/bin/bash
# Nuvex: configuracion no secreta, estado y puente al motor Fortinet incluido.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENGINE_SOURCE="${SCRIPT_DIR}/openfortivpn"
SSL_SOURCE="${SCRIPT_DIR}/libssl.3.dylib"
CRYPTO_SOURCE="${SCRIPT_DIR}/libcrypto.3.dylib"
INSTALLED_RESOURCES="/Applications/Nuvex.app/Contents/Resources"
# Configuración y puente con el ayudante. Viaja en la app: nada de lo que se
# ejecuta aquí puede depender de Python ni de las herramientas de desarrollo.
CONFIG_TOOL="${SCRIPT_DIR}/nuvex-config"
if [ ! -x "$CONFIG_TOOL" ]; then CONFIG_TOOL="${SCRIPT_DIR}/Nuvex/Nuvex.app/Contents/Resources/nuvex-config"; fi
if [ ! -x "$CONFIG_TOOL" ]; then CONFIG_TOOL="$INSTALLED_RESOURCES/nuvex-config"; fi
if [ ! -x "$ENGINE_SOURCE" ]; then
  ENGINE_SOURCE="${SCRIPT_DIR}/Nuvex/Nuvex.app/Contents/Resources/openfortivpn"
  SSL_SOURCE="${SCRIPT_DIR}/Nuvex/Nuvex.app/Contents/Resources/libssl.3.dylib"
  CRYPTO_SOURCE="${SCRIPT_DIR}/Nuvex/Nuvex.app/Contents/Resources/libcrypto.3.dylib"
fi
if [ ! -x "$ENGINE_SOURCE" ]; then
  ENGINE_SOURCE="${SCRIPT_DIR}/vendor/openfortivpn/openfortivpn"
fi
if { [ ! -x "$ENGINE_SOURCE" ] || [ ! -r "$SSL_SOURCE" ] || [ ! -r "$CRYPTO_SOURCE" ]; } \
   && [ -x "$INSTALLED_RESOURCES/openfortivpn" ] \
   && [ -r "$INSTALLED_RESOURCES/libssl.3.dylib" ] \
   && [ -r "$INSTALLED_RESOURCES/libcrypto.3.dylib" ]; then
  ENGINE_SOURCE="$INSTALLED_RESOURCES/openfortivpn"
  SSL_SOURCE="$INSTALLED_RESOURCES/libssl.3.dylib"
  CRYPTO_SOURCE="$INSTALLED_RESOURCES/libcrypto.3.dylib"
fi
# El sondeo viaja junto al motor y usa su mismo OpenSSL.
SONDEO_SOURCE="$(dirname "$ENGINE_SOURCE")/nuvex-sondeo"
ENGINE_DIR="/Library/PrivilegedHelperTools/Nuvex"
ENGINE="${ENGINE_DIR}/openfortivpn"
HELPER="${ENGINE_DIR}/helper-$(id -u)"
HELPER_VERSION=4
INSTALLER_SCRIPT="${SCRIPT_DIR}/install_helper.applescript"
if [ ! -r "$INSTALLER_SCRIPT" ]; then
  INSTALLER_SCRIPT="${SCRIPT_DIR}/Nuvex/scripts/install_helper.applescript"
fi

config() { "$CONFIG_TOOL" "$@"; }
die() { printf 'nuvex: %s\n' "$*" >&2; exit 1; }
PROFILES=$(config ids) || die "no se pudo leer la configuración"
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
valid_profile() { case " $PROFILES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
profile() { config get "$1" "$2"; }
profile_enabled() { [ "$(profile "$1" enabled)" = true ]; }
profile_keychain() { printf 'nuvex.%s\n' "$1"; }
profile_state_dir() { printf '/var/run/nuvex/%s/%s\n' "$(id -u)" "$1"; }
source_hash() { shasum -a 256 "$ENGINE_SOURCE" | awk '{print $1}'; }
file_hash() { shasum -a 256 "$1" | awk '{print $1}'; }
config_hash() { config fingerprint; }

# Consulta privilegiada de los túneles. Sin ayudante no existe ningún túnel de
# Nuvex (primer uso); con ayudante, un fallo de sudo o del propio ayudante no
# equivale a «sin túneles»: se informa aparte para no confundirlo con un
# resultado válido.
STATUS_UNAVAILABLE_MARKER=NUVEX_STATUS_UNAVAILABLE
PS_TOOL=/bin/ps
STATUS_UNAVAILABLE_EXIT=4
query_tunnels() {
  [ -x "$HELPER" ] || return 0
  sudo -n "$HELPER" __all__ list-status 2>/dev/null
}

# 0: hay un túnel activo · 1: no hay túneles · 2: no se pudo comprobar.
active_tunnel() {
  local statuses
  [ -x "$HELPER" ] || return 1
  statuses=$(query_tunnels) || return 2
  [ -n "$statuses" ]
}

# Comprobación sin privilegios para cuando el ayudante no responde: procesos
# del motor visibles para cualquier usuario. none · active · unknown.
engine_processes() {
  local commands
  commands=$("$PS_TOOL" -axo comm= 2>/dev/null) || { printf 'unknown\n'; return; }
  [ -n "$commands" ] || { printf 'unknown\n'; return; }
  # Sin tubería: con pipefail, el cierre anticipado de grep -q haría fallar
  # printf (SIGPIPE) y una lista larga con el motor se leería como «none».
  if /usr/bin/grep -qE '(^|/)openfortivpn$' <<<"$commands"; then
    printf 'active\n'
  else
    printf 'none\n'
  fi
}

require_no_active_tunnel() {
  local state=0
  active_tunnel || state=$?
  case "$state" in
    0) die "desconecta la VPN activa antes de cambiar las conexiones" ;;
    2) printf '%s\n' "$STATUS_UNAVAILABLE_MARKER" >&2
       die "no se pudo comprobar si hay una VPN activa; revisa el ayudante de red antes de cambiar las conexiones" ;;
  esac
}

cmd_config() {
  local changed
  case "${1:-}" in
    set-all)
      if [ "$#" -eq 2 ]; then
        if changed=$(config changed "$2" 2>/dev/null); then
          if [ "$changed" = true ]; then
            require_no_active_tunnel
          fi
        fi
      fi
      ;;
    set|set-profile|delete)
      require_no_active_tunnel
      ;;
  esac
  config "$@"
}

helper_components_current() {
  [ -x "$HELPER" ] || return 1
  [ ! -L "$ENGINE_DIR" ] && [ ! -L "$HELPER" ] && [ ! -L "$ENGINE" ] || return 1
  [ "$(stat -f '%u' "$ENGINE_DIR")" = 0 ] || return 1
  [ "$(stat -f '%u' "$HELPER")" = 0 ] || return 1
  [ "$(stat -f '%u' "$ENGINE")" = 0 ] || return 1
  [ "$(stat -f '%Lp' "$ENGINE_DIR")" = 755 ] || return 1
  [ "$(stat -f '%Lp' "$HELPER")" = 755 ] || return 1
  [ "$(stat -f '%Lp' "$ENGINE")" = 755 ] || return 1
  [ "$(sed -n '2s/^# config-sha256: //p' "$HELPER")" = "$(config_hash)" ] || return 1
  [ "$(sed -n '3s/^# engine-sha256: //p' "$HELPER")" = "$(source_hash)" ] || return 1
  [ -r "$SSL_SOURCE" ] && [ -r "$CRYPTO_SOURCE" ] || return 1
  [ "$(sed -n '4s/^# ssl-sha256: //p' "$HELPER")" = "$(file_hash "$SSL_SOURCE")" ] || return 1
  [ "$(sed -n '5s/^# crypto-sha256: //p' "$HELPER")" = "$(file_hash "$CRYPTO_SOURCE")" ] || return 1
  [ -x "$ENGINE" ] || return 1
  [ "$(file_hash "$ENGINE")" = "$(source_hash)" ] || return 1
  for component in libssl.3.dylib libcrypto.3.dylib; do
    [ -f "$ENGINE_DIR/$component" ] && [ ! -L "$ENGINE_DIR/$component" ] || return 1
  done
  [ "$(file_hash "$ENGINE_DIR/libssl.3.dylib")" = "$(file_hash "$SSL_SOURCE")" ] || return 1
  [ "$(file_hash "$ENGINE_DIR/libcrypto.3.dylib")" = "$(file_hash "$CRYPTO_SOURCE")" ]
}

helper_is_current() {
  helper_components_current || return 1
  [ "$(sed -n '6s/^# helper-version: //p' "$HELPER")" = "$HELPER_VERSION" ]
}

require_profile() {
  valid_profile "$1" || die "perfil desconocido"
  profile_enabled "$1" || die "perfil desactivado"
  [ -n "$(profile "$1" username)" ] || die "falta el usuario de $1"
  [ -n "$(profile "$1" server)" ] || die "falta el servidor de $1"
  [ -x "$ENGINE_SOURCE" ] || die "falta el motor VPN incluido; ejecuta build.sh"
  [ -r "$SSL_SOURCE" ] && [ -r "$CRYPTO_SOURCE" ] || die "faltan las bibliotecas TLS incluidas"
}

# Tres resultados distintos: sin ayudante (primer uso, ningún túnel posible),
# consulta válida (con o sin túneles) y consulta fallida. Esta última sale con
# un código propio y un marcador en stderr; nunca devuelve una lista que
# parezca «todo desconectado».
cmd_list() {
  local statuses ready=false
  if [ ! -x "$HELPER" ]; then
    config status-json false </dev/null
    return
  fi
  if ! statuses=$(query_tunnels); then
    printf '%s\n' "$STATUS_UNAVAILABLE_MARKER" >&2
    printf 'nuvex: el ayudante de red no respondió; el estado de las VPN no está confirmado\n' >&2
    exit "$STATUS_UNAVAILABLE_EXIT"
  fi
  helper_is_current && ready=true
  printf '%s\n' "$statuses" | config status-json "$ready"
}

profile_engine_args() {
  local p="$1" server trust
  server=$(profile "$p" server)
  server="${server#https://}"
  server="${server%/}"
  trust=$(profile "$p" trust)
  printf '%s\n' '--config=/dev/null' "--username=$(profile "$p" username)" '--pppd-use-peerdns=0'
  [ -z "$(profile "$p" realm)" ] || printf '%s\n' "--realm=$(profile "$p" realm)"
  [ "$(profile "$p" manageRoutes)" = true ] || printf '%s\n' '--no-routes'
  [ "$(profile "$p" manageDNS)" = true ] || printf '%s\n' '--no-dns'
  case "$trust" in
    sha256:*) printf '%s\n' "--trusted-cert=${trust#sha256:}" ;;
    system) printf '%s\n' '--ca-file=/etc/ssl/cert.pem' ;;
    # El ayudante escribe ese archivo antes de cada conexión: las autoridades
    # del sistema de ese momento más el intermedio guardado con la conexión.
    intermediate:*) printf '%s\n' "--ca-file=$(profile_state_dir "$p")/autoridades.pem" ;;
  esac
  printf '%s\n' "$server"
}

# Un intermedio guardado llega al motor solo si OpenSSL confirma que no es su
# propio emisor, que es una autoridad y que llega a una raíz del sistema. Lo
# que comprueba nuvex-config es solo su forma.
intermediate_ok() {
  [ -x "$SONDEO_SOURCE" ] || return 1
  /usr/bin/env -i "$SONDEO_SOURCE" --ca-file /etc/ssl/cert.pem --comprobar-intermedio "$1" >/dev/null 2>&1
}

cmd_gen_helper() {
  local out="${1:-/tmp/nuvex-helper}" p a trust
  [ -x "$ENGINE_SOURCE" ] || die "falta compilar openfortivpn"
  for p in $PROFILES; do profile_enabled "$p" && require_profile "$p"; done
  {
    printf '#!/bin/bash\n# config-sha256: %s\n# engine-sha256: %s\n# ssl-sha256: %s\n# crypto-sha256: %s\n# helper-version: %s\n' \
      "$(config_hash)" "$(source_hash)" \
      "$(file_hash "$SSL_SOURCE")" "$(file_hash "$CRYPTO_SOURCE")" "$HELPER_VERSION"
    printf 'PROFILE_IDS=%s\n' "$(shq "$PROFILES")"
    cat <<'HEAD'
set -euo pipefail
PROFILE="${1:-}"
ACTION="${2:-}"
HEAD
    printf 'case "$PROFILE" in\n  __all__) [ "$ACTION" = list-status ] || exit 2 ;;\n'
    for p in $PROFILES; do printf '  %s) ;;\n' "$p"; done
    cat <<'HEAD'
  *) exit 2 ;;
esac
case "$ACTION" in start|stop|status|ip|list-status) ;; launch-locked|stop-locked|forget-locked)
  # Pasos internos: solo los lanza este mismo ayudante bajo lockf. sudo
  # descarta NUVEX_BLOQUEO del entorno de quien lo invoca.
  [ "${NUVEX_BLOQUEO:-}" = 1 ] || exit 2
  case "$(ps -p "$PPID" -o comm= 2>/dev/null || true)" in */lockf|lockf) ;; *) exit 2 ;; esac ;;
  *) exit 2 ;;
esac
ENGINE='/Library/PrivilegedHelperTools/Nuvex/openfortivpn'
STATE="/var/run/nuvex/$(id -u "${SUDO_USER:-root}")/${PROFILE}"
# SUDO_USER se establece por sudo; rechazar cualquier invocacion directa de root.
[ -n "${SUDO_USER:-}" ] || exit 2
PIDFILE="${STATE}/openfortivpn.pid"
LOCK="${STATE}/operacion.lock"
# Identidad del intento que pidió la app: permite cancelar justo ese intento,
# también si la cancelación llega antes de que el inicio tome el bloqueo.
TOKEN="${3:-}"
case "$ACTION" in
  start|stop)
    case "$TOKEN" in
      '') ;;
      *[!A-Za-z0-9-]*) exit 2 ;;
      *) [ "${#TOKEN}" -ge 8 ] && [ "${#TOKEN}" -le 64 ] || exit 2 ;;
    esac ;;
esac
# Una sola orden de inicio o detención por cuenta y conexión a la vez. lockf
# usa un bloqueo del núcleo sobre un archivo estable: se libera solo si el
# proceso termina y no lo heredan el motor ni sus hijos. Dos inicios no
# arrancan dos motores, y una detención espera a que el inicio en curso deje su
# motor reconocible antes de buscarlo.
with_lock() {
  local status=0
  mkdir -p "$STATE"
  chmod 700 "$STATE"
  /usr/bin/lockf -k -t 30 "$LOCK" /usr/bin/env NUVEX_BLOQUEO=1 /bin/bash "$0" "$PROFILE" "$@" || status=$?
  if [ "$status" = 75 ]; then
    echo 'otra operación sobre esta VPN sigue en curso' >&2
    return 7
  fi
  return "$status"
}
# PIDFILE: «PID [TOKEN]». Cada motor escribe en su propio registro, así un
# intento nunca lee el «Tunnel is up» de otro.
registered() { [ -r "$PIDFILE" ] && cat "$PIDFILE" || true; }
log_of() { printf '%s/motor.%s.log\n' "$STATE" "$1"; }
live_pid() {
  [ -r "$PIDFILE" ] || return 1
  local pid command
  pid=$(registered); pid="${pid%% *}"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  command=$(ps -p "$pid" -o command= 2>/dev/null || true)
  case "$command" in "${ENGINE}"*) printf '%s\n' "$pid" ;; *) return 1 ;; esac
}
if [ "$ACTION" = list-status ] && [ "$PROFILE" = __all__ ]; then
  for item in $PROFILE_IDS; do
    STATE="/var/run/nuvex/$(id -u "$SUDO_USER")/${item}"
    PIDFILE="${STATE}/openfortivpn.pid"
    pid=$(live_pid) || continue
    log=$(log_of "$pid")
    [ -r "$log" ] && grep -q 'Tunnel is up and running\.' "$log" || continue
    printf '%s %s\n' "$item" "$pid"
  done
  exit 0
fi
[ "$ACTION" != list-status ] || exit 2
if [ "$ACTION" = status ]; then
  pid=$(live_pid) || exit 1
  log=$(log_of "$pid")
  [ -r "$log" ] && grep -q 'Tunnel is up and running\.' "$log" || exit 1
  printf '%s\n' "$pid"
  exit 0
fi
if [ "$ACTION" = ip ]; then exit 0; fi
if [ "$ACTION" = stop ]; then
  with_lock stop-locked "$TOKEN"
  exit $?
fi
if [ "$ACTION" = forget-locked ]; then
  # Solo se olvida el registro del intento que termina, no el de uno posterior.
  [ "$(registered)" = "${3:-}" ] && rm -f "$PIDFILE"
  exit 0
fi
if [ "$ACTION" = stop-locked ]; then
  find "$STATE" -maxdepth 1 -name 'cancelado.*' -mmin +10 -delete 2>/dev/null || true
  if [ -n "$TOKEN" ]; then
    # Cancelar un intento concreto: si aún no arrancó, ya no arrancará; si
    # arrancó, se detiene solo si es ese intento.
    (umask 077; : > "${STATE}/cancelado.${TOKEN}")
    actual=$(registered)
    [ "${actual#* }" = "$TOKEN" ] || exit 0
  fi
  pid=$(live_pid) || exit 0
  kill "$pid"
  for i in {1..10}; do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null || true
  rm -f "$PIDFILE"
  exit 0
fi
if [ "$ACTION" = start ]; then
  # El PID vuelve desde la propia operación bloqueada, por un archivo de esta
  # solicitud: leer PIDFILE después podría devolver el de otro intento.
  request="${TOKEN:-local-$$}"
  launched="${STATE}/lanzado.${request}"
  with_lock launch-locked "$request" "$TOKEN" || exit $?
  # «PID hora-de-inicio», ambos tomados bajo el bloqueo.
  launch=$(cat "$launched" 2>/dev/null || true)
  rm -f "$launched"
  pid="${launch%% *}"
  started="${launch#* }"
  [ "$started" != "$launch" ] || started=''
  case "$pid" in ''|*[!0-9]*) echo 'el motor no se registró' >&2; exit 5 ;; esac
  mine="$pid${TOKEN:+ $TOKEN}"
  # PID y ruta no bastan: otro motor puede heredar un PID reciclado. La hora
  # de inicio, leída al registrarlo, completa su identidad.
  LOGFILE=$(log_of "$pid")
  forget() { with_lock forget-locked "$mine" || true; }
  # Sigue siendo este intento: registrado, vivo y con la ruta del motor.
  still_mine() {
    [ "$(registered)" = "$mine" ] || return 1
    [ -n "$started" ] && [ "$(ps -p "$pid" -o lstart= 2>/dev/null || true)" = "$started" ] || return 1
    case "$(ps -p "$pid" -o state=,command= 2>/dev/null | sed 's/^ *//' || true)" in
      Z*) return 1 ;;
      *" ${ENGINE}"*) return 0 ;;
      *) return 1 ;;
    esac
  }
  # Un PID ajeno reciclado nunca se toca: solo se detiene el motor.
  stop_mine() {
    [ -n "$started" ] && [ "$(ps -p "$pid" -o lstart= 2>/dev/null || true)" = "$started" ] || return 0
    case "$(ps -p "$pid" -o command= 2>/dev/null || true)" in "${ENGINE}"*) kill "$pid" 2>/dev/null || true ;; esac
  }
  asked=0
  for i in {1..300}; do
    if [ "$asked" = 0 ] && grep -q 'NUVEX_OTP_REQUIRED' "$LOGFILE" 2>/dev/null; then
      printf 'NUVEX_OTP_REQUIRED\n' >&2
      asked=1
    fi
    if ! still_mine; then
      if [ "$(registered)" != "$mine" ]; then
        # Ya no está registrado: nadie más podría detenerlo.
        stop_mine
        echo 'el intento se detuvo' >&2
        exit 5
      fi
      if grep -q 'Gateway certificate validation failed' "$LOGFILE" 2>/dev/null; then
        printf 'NUVEX_TLS_VERIFY_FAILED\n' >&2
      fi
      tail -n 8 "$LOGFILE" >&2 2>/dev/null || true
      forget
      exit 5
    fi
    if grep -q 'Tunnel is up and running\.' "$LOGFILE" 2>/dev/null; then exit 0; fi
    sleep 1
  done
  echo 'la VPN no establecio el tunel en 300 segundos' >&2
  stop_mine
  forget
  exit 5
fi
# launch-locked: con el bloqueo tomado, arranca el motor y lo registra.
# La solicitud y el intento viajan por separado: el identificador interno de
# una solicitud sin intento nunca se confunde con un intento de la app.
request="${3:-}"
TOKEN="${4:-}"
case "$request" in ''|*[!A-Za-z0-9-]*) exit 2 ;; esac
case "$TOKEN" in *[!A-Za-z0-9-]*) exit 2 ;; esac
find "$STATE" -maxdepth 1 \( -name 'cancelado.*' -o -name 'lanzado.*' \) -mmin +10 -delete 2>/dev/null || true
if [ -n "$TOKEN" ] && [ -e "${STATE}/cancelado.${TOKEN}" ]; then
  rm -f "${STATE}/cancelado.${TOKEN}"
  echo 'intento cancelado' >&2
  exit 8
fi
if live_pid >/dev/null 2>&1; then echo 'la VPN ya esta activa' >&2; exit 6; fi
rm -f "$PIDFILE" "${STATE}"/motor.*.log "${STATE}/openfortivpn.log"
LOGFILE="${STATE}/arranque.log"
rm -f "$LOGFILE"
(umask 077; : > "$LOGFILE")
IFS= read -r PASSWORD || exit 3
[ -n "$PASSWORD" ] || exit 3
HEAD
    printf "INTERMEDIO=''\n"
    printf 'case "$PROFILE" in\n'
    for p in $PROFILES; do
      if ! profile_enabled "$p"; then
        printf '  %s) echo "perfil desactivado" >&2; exit 2 ;;\n' "$p"
        continue
      fi
      trust=$(profile "$p" trust)
      if [[ "$trust" == intermediate:* ]] && ! intermediate_ok "${trust#intermediate:}"; then
        # Solo esta conexión queda fuera; las demás se siguen preparando.
        printf '  %s) echo "el certificado intermedio guardado ya no es válido; abre la conexión en Ajustes" >&2; exit 2 ;;\n' "$p"
        continue
      fi
      printf '  %s)' "$p"
      case "$trust" in intermediate:*) printf ' INTERMEDIO=%s;' "$(shq "${trust#intermediate:}")" ;; esac
      printf ' set --'
      while IFS= read -r a; do printf ' %s' "$(shq "$a")"; done < <(profile_engine_args "$p")
      printf ' ;;\n'
    done
    printf 'esac\n'
    cat <<'CA'
if [ -n "$INTERMEDIO" ]; then
  # Autoridades del sistema de hoy más el intermedio que el servidor no envía.
  # Sin PARTIAL_CHAIN, el motor sigue exigiendo llegar a una raíz del sistema.
  CA_FILE="${STATE}/autoridades.pem"
  { cat /etc/ssl/cert.pem
    printf '%s\n' '-----BEGIN CERTIFICATE-----'
    printf '%s\n' "$INTERMEDIO" | /usr/bin/fold -w 64
    printf '%s\n' '-----END CERTIFICATE-----'
  } > "${CA_FILE}.nuevo" && /bin/mv -f "${CA_FILE}.nuevo" "$CA_FILE" \
    || { echo 'no se pudieron preparar las autoridades del servidor' >&2; exit 4; }
fi
CA
    cat <<'TAIL'
# La contraseña y el código viajan por stdin, nunca en argumentos ni logs.
{ printf '%s\n' "$PASSWORD"; cat; } 2>/dev/null | /usr/bin/nohup "$ENGINE" "$@" >"$LOGFILE" 2>&1 &
pid=$!
unset PASSWORD
# Se libera el bloqueo solo cuando el motor ya es reconocible por live_pid
# (nohup ya lo ejecutó); si no llega a serlo, se detiene.
for i in {1..50}; do
  case "$(ps -p "$pid" -o command= 2>/dev/null || true)" in "${ENGINE}"*) break ;; esac
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.1
done
case "$(ps -p "$pid" -o command= 2>/dev/null || true)" in
  "${ENGINE}"*) ;;
  *)
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      echo 'el motor no arrancó' >&2
      exit 5
    fi
    ;;
esac
# El descriptor del motor sigue abierto: renombrar no corta su registro.
mv -f "$LOGFILE" "$(log_of "$pid")"
printf '%s\n' "$pid${TOKEN:+ $TOKEN}" > "$PIDFILE"
printf '%s %s\n' "$pid" "$(ps -p "$pid" -o lstart= 2>/dev/null || true)" > "${STATE}/lanzado.${request}"
exit 0
TAIL
  } > "$out"
  chmod 755 "$out"
  printf '%s\n' "$out"
}

pending_installation_blocked() {
  if [ "$1" = active ]; then
    die "una preparación anterior del ayudante quedó a medias y hay una VPN de Nuvex en marcha que no se puede desconectar mientras tanto. Reinicia la Mac y vuelve a preparar el ayudante"
  fi
  die "una preparación anterior del ayudante quedó a medias y no se pudo comprobar si hay una VPN en uso. Vuelve a preparar el ayudante. Si sigue sin poder comprobarse, reinicia la Mac y vuelve a intentarlo"
}

# Se prepara una copia privada y se verifica cada archivo antes de instalarlo.
# La contraseña de administrador la solicita macOS, no Nuvex.
# Avisos sobre reglas de otras cuentas que el instalador revisó. Se muestran
# también cuando la preparación falla: la recuperación de reglas se ejecuta
# igualmente al terminar el instalador.
rule_notices() {
  case "$1" in *NUVEX_REGLA_SIN_IDENTIDAD*)
    printf '. Se archivaron reglas de Nuvex cuya cuenta ya no corresponde al mismo usuario de esta Mac' ;;
  esac
  case "$1" in *NUVEX_REGLA_EN_ESPERA*)
    printf '. macOS no pudo confirmar la cuenta de algunas reglas. Quedaron inactivas y se volverán a comprobar al preparar el ayudante. Si una de esas cuentas usa Nuvex, puede prepararlo desde ella' ;;
  esac
}

# Como die, sin punto final: Nuvex añade el suyo al mostrar el detalle.
install_failed() {
  die "${1#nuvex: }$(rule_notices "$authorization")"
}

cmd_install_helper() {
  local temp username file digest installer_digest helper_only=false active_status authorization notices
  local pending_install=false
  [ ! -e "$ENGINE_DIR/.instalacion-pendiente" ] || pending_install=true
  if helper_is_current && query_tunnels >/dev/null; then
    if [ "$pending_install" = false ]; then
      printf 'El ayudante ya está actualizado.\n'
      return
    fi
    helper_only=true
  fi
  [ -r "$INSTALLER_SCRIPT" ] || die "falta el instalador de macOS"
  # Tres casos, como en list: sin ayudante (primer uso), consulta válida (con
  # o sin túneles) y consulta fallida. Una consulta fallida nunca equivale a
  # «sin túneles»: no se reemplaza nada que pueda estar en uso. Una lista
  # válida vacía solo cuenta túneles ya establecidos; un intento que arranca o
  # espera el código también usa el motor, así que se miran los procesos.
  if [ "$helper_only" = false ] && [ -x "$HELPER" ]; then
    local query_ok=false engines
    if active_status=$(query_tunnels); then query_ok=true; fi
    if [ "$query_ok" = true ] && [ -n "$active_status" ]; then
      helper_components_current || die "desconecta las VPN activas antes de actualizar el motor o la configuración"
      helper_only=true
    else
      engines=$(engine_processes)
      if [ "$engines" = none ] && [ "$query_ok" = true ]; then
        :
      elif helper_components_current; then
        # Motor, bibliotecas y configuración ya coinciden: basta con reponer el
        # ayudante y su autorización sin tocar lo que pueda estar en uso.
        helper_only=true
      elif [ "$engines" = none ]; then
        :
      elif [ "$engines" = active ] && [ "$query_ok" = true ]; then
        die "hay una VPN de Nuvex conectándose o esperando el código; termina o cancela ese intento y vuelve a preparar el ayudante"
      elif [ "$engines" = active ]; then
        printf '%s\n' "$STATUS_UNAVAILABLE_MARKER" >&2
        if [ "$pending_install" = true ]; then pending_installation_blocked active; fi
        die "hay una VPN de Nuvex en marcha que no se puede comprobar; desconéctala o reinicia la Mac y vuelve a preparar el ayudante"
      else
        [ "$query_ok" = true ] || printf '%s\n' "$STATUS_UNAVAILABLE_MARKER" >&2
        if [ "$pending_install" = true ]; then pending_installation_blocked unknown; fi
        die "no se pudo comprobar si hay una VPN activa; reinicia la Mac y vuelve a preparar el ayudante"
      fi
    fi
  fi
  local old_helper="/usr/local/libexec/nuvex/helper-$(id -u)" old_profile
  if [ -x "$old_helper" ]; then
    for old_profile in sicert prepa; do
      if sudo -n "$old_helper" "$old_profile" status >/dev/null 2>&1; then
        die "desconecta la VPN $old_profile antes de migrar el ayudante"
      fi
    done
  fi
  username=$(id -un)
  [[ "$username" =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]] || die "nombre de usuario no compatible"
  temp=$(mktemp -d "${TMPDIR:-/tmp}/nuvex-install.XXXXXX")
  chmod 700 "$temp"
  # El trap se ejecuta cuando la función ya terminó y sus variables locales
  # desaparecieron; fijar la ruta ahora evita un error con set -u.
  trap "rm -rf -- $(shq "$temp")" EXIT
  cmd_gen_helper "$temp/helper" >/dev/null
  cp "$ENGINE_SOURCE" "$temp/openfortivpn"
  cp "$SSL_SOURCE" "$temp/libssl.3.dylib"
  cp "$CRYPTO_SOURCE" "$temp/libcrypto.3.dylib"

  {
    printf '#!/bin/bash\nset -euo pipefail\n'
    printf 'STAGE=%s\nTARGET=%s\nHELPER=%s\nUSERNAME=%s\n' \
      "$(shq "$temp")" "$(shq "$ENGINE_DIR")" "$(shq "$HELPER")" "$(shq "$username")"
    printf 'HELPER_ONLY=%s\n' "$(shq "$helper_only")"
    # Rutas fijas del sistema; las pruebas solo sustituyen las de nuvexctl.
    printf 'SUDOERS_DIR=%s\nPS_TOOL=%s\nINSTALL_LOCK=%s\n' /etc/sudoers.d /bin/ps /private/etc/.nuvex-install.lock
    printf 'ID_TOOL=%s\n' /usr/bin/id
    cat <<'INSTALL'
[ "$(id -u)" = 0 ] || exit 1
# --- bloqueo de instalación ---
# Bloqueo del núcleo (flock) sobre un archivo estable, el mismo que usaban las
# versiones anteriores. Lo toma perl en el descriptor 9, que es de este
# instalador y de sus órdenes: dura hasta que termina el último, aunque se
# interrumpa. Con lockf se soltaría si terminara solo el lockf que lo lanza.
[ -e "$INSTALL_LOCK" ] || [ -L "$INSTALL_LOCK" ] || (umask 077; : > "$INSTALL_LOCK") 2>/dev/null || true
lock_status=1
if [ ! -L "$INSTALL_LOCK" ] && [ -f "$INSTALL_LOCK" ] && { exec 9< "$INSTALL_LOCK"; } 2>/dev/null; then
  lock_status=0
  # shellcheck disable=SC2016
  /usr/bin/env -i /usr/bin/perl -e '
    open(my $f, "<&=", 9) or exit 1;
    my @s = stat($f) or exit 1;
    exit 1 unless -f _ && $s[4] == $> && ($s[2] & 07777) == 0600;
    exit(flock($f, 2 | 4) ? 0 : $!{EWOULDBLOCK} ? 75 : 1);' || lock_status=$?
fi
case "$lock_status" in
  0) ;;
  75) printf 'NUVEX_INSTALACION_EN_CURSO\n' >&2; exit 1 ;;
  *) printf 'NUVEX_BLOQUEO_NO_DISPONIBLE\n' >&2; exit 1 ;;
esac
# --- fin del bloqueo de instalación ---
[ -d "$STAGE" ] && [ ! -L "$STAGE" ] || exit 1
ROOT_STAGE=$(mktemp -d /private/var/tmp/nuvex-stage.XXXXXX)
chmod 700 "$ROOT_STAGE"
trap 'rm -rf "$ROOT_STAGE"' EXIT
for component in openfortivpn helper libssl.3.dylib libcrypto.3.dylib; do
  [ -f "$STAGE/$component" ] && [ ! -L "$STAGE/$component" ] || exit 1
  /usr/bin/install -o root -g wheel -m 600 "$STAGE/$component" "$ROOT_STAGE/$component"
done
INSTALL
    for file in openfortivpn helper libssl.3.dylib libcrypto.3.dylib; do
      digest=$(shasum -a 256 "$temp/$file" | awk '{print $1}')
      printf '[ "$(/usr/bin/shasum -a 256 "$ROOT_STAGE/%s" | /usr/bin/awk '\''{print $1}'\'')" = %s ] || exit 1\n' \
        "$file" "$(shq "$digest")"
    done
    cat <<'INSTALL'
# --- reglas de Nuvex ---
PENDING_INSTALL="$TARGET/.instalacion-pendiente"
RESTORE_ON_EXIT=false
NEW_HELPER=""
rule=""

# Una regla de Nuvex se llama nuvex-<uid> (o, en versiones anteriores,
# nuvex-<cuenta>) y autoriza solo el ayudante de ese uid. sudo ignora los
# archivos con un punto en el nombre: una cuenta como «juan.perez» necesita el
# nombre por uid para que su regla cuente.
MANAGED_RULE_PATTERN='^([A-Za-z_][A-Za-z0-9_.-]*) ALL=\(root\) NOPASSWD: (.+)/helper-([0-9]+)$'
managed_rule() {
  local path="$1" name="${2#nuvex-}" content
  [ -f "$path" ] && [ ! -L "$path" ] || return 1
  [ "$(/usr/bin/stat -f '%u:%Lp' "$path")" = "$EUID:440" ] || return 1
  content=$(/bin/cat "$path") || return 1
  [[ "$content" =~ $MANAGED_RULE_PATTERN ]] || return 1
  [ "${BASH_REMATCH[2]}" = "$TARGET" ] || return 1
  [ "$name" = "${BASH_REMATCH[3]}" ] || [ "$name" = "${BASH_REMATCH[1]}" ]
}

# 0: macOS confirma que la cuenta tiene ese uid. 1: macOS confirma otra
# identidad (la cuenta tiene otro uid o el uid pertenece a otra cuenta).
# 2: no se pudo confirmar; `id` no distingue una cuenta eliminada de un
# directorio de red que no responde.
account_identity() {
  local actual
  if actual=$("$ID_TOOL" -u "$1" 2>/dev/null); then
    [ "$actual" = "$2" ] && return 0
    return 1
  fi
  if actual=$("$ID_TOOL" -un "$2" 2>/dev/null) && [ -n "$actual" ] && [ "$actual" != "$1" ]; then
    return 1
  fi
  return 2
}

account_matches_uid() { account_identity "$1" "$2"; }

# `do shell script` entrega la salida estándar si el instalador termina bien
# y solo la de errores si falla; el aviso debe llegar en los dos casos.
rule_marker() {
  printf '%s\n' "$1"
  printf '%s\n' "$1" >&2
}

# Una regla con una identidad que ya no corresponde queda guardada con un
# nombre que sudo ignora y que la recuperación automática no volverá a activar.
archive_unverified_rule() {
  local archived
  archived=$(/usr/bin/mktemp "$SUDOERS_DIR/.$2.sin-identidad.XXXXXX") || return 1
  if ! /bin/mv -f "$1" "$archived"; then
    /bin/rm -f "$archived"
    return 1
  fi
  rule_marker NUVEX_REGLA_SIN_IDENTIDAD
}

# Si macOS no pudo confirmar la cuenta, la regla sigue inactiva con un nombre
# único que sudo ignora y que no coincide con las reglas activas ni apartadas:
# no cuenta como instalación pendiente, no sustituye a otra regla en espera y
# se vuelve a comprobar en cada preparación, hasta reponerla o archivarla.
WAITING_PREFIX=".nuvex.espera."
keep_waiting_rule() {
  local waiting
  case "${1##*/}" in "$WAITING_PREFIX"*)
    rule_marker NUVEX_REGLA_EN_ESPERA
    return 0 ;;
  esac
  for waiting in "$SUDOERS_DIR/$WAITING_PREFIX"*; do
    # Una copia idéntica ya en espera basta.
    if [ -f "$waiting" ] && [ ! -L "$waiting" ] && /usr/bin/cmp -s "$1" "$waiting"; then
      /bin/rm -f "$1" || return 1
      rule_marker NUVEX_REGLA_EN_ESPERA
      return 0
    fi
  done
  waiting=$(/usr/bin/mktemp "$SUDOERS_DIR/${WAITING_PREFIX}XXXXXX") || return 1
  if ! /bin/mv -f "$1" "$waiting"; then
    /bin/rm -f "$waiting"
    return 1
  fi
  rule_marker NUVEX_REGLA_EN_ESPERA
}

# Una regla en espera vuelve siempre con el nombre por uid de su contenido.
waiting_rule_name() {
  local content
  content=$(/bin/cat "$1") || return 1
  [[ "$content" =~ $MANAGED_RULE_PATTERN ]] || return 1
  printf 'nuvex-%s' "${BASH_REMATCH[3]}"
}

# Los nombres en disco son el registro: se pueden recuperar también tras un
# reinicio o una interrupción entre mover dos reglas.
restore_rules() {
  local paused name active current account uid identity restored=true
  for paused in "$SUDOERS_DIR"/.nuvex-*.pausa "$SUDOERS_DIR/$WAITING_PREFIX"*; do
    # Se retira un único sufijo: una cuenta puede llamarse «ana.espera».
    case "${paused##*/}" in
      "$WAITING_PREFIX"*) name=$(waiting_rule_name "$paused") || continue ;;
      *) name=${paused##*/.}; name=${name%.pausa} ;;
    esac
    managed_rule "$paused" "$name" || continue
    account=${BASH_REMATCH[1]}
    uid=${BASH_REMATCH[3]}
    current="$SUDOERS_DIR/nuvex-$uid"
    # Solo una regla vigente del mismo uid sustituye a la apartada.
    if managed_rule "$current" "nuvex-$uid" && account_matches_uid "${BASH_REMATCH[1]}" "$uid"; then
      /bin/rm -f "$paused" || restored=false
      continue
    fi
    identity=0
    account_identity "$account" "$uid" || identity=$?
    case "$identity" in
      1) archive_unverified_rule "$paused" "$name" || restored=false; continue ;;
      2) keep_waiting_rule "$paused" "$name" || restored=false; continue ;;
    esac
    # Vuelve con su nombre, salvo uno que sudo ignoraría por llevar un punto.
    active="$SUDOERS_DIR/$name"
    case "$name" in *.*) active="$current" ;; esac
    if [ -e "$active" ] || [ -L "$active" ]; then
      if managed_rule "$active" "${active##*/}" && [ "${BASH_REMATCH[3]}" = "$uid" ] &&
         account_matches_uid "${BASH_REMATCH[1]}" "$uid"; then
        /bin/rm -f "$paused" || restored=false
      else
        restored=false
      fi
    else
      /bin/mv -f "$paused" "$active" || restored=false
    fi
  done
  [ "$restored" = true ]
}

finish_installation() {
  if ! restore_rules || ! /bin/rm -f "$PENDING_INSTALL"; then
    printf 'NUVEX_REGLAS_PENDIENTES\n' >&2
    return 1
  fi
}

cleanup() {
  if [ "$RESTORE_ON_EXIT" = true ]; then finish_installation || :; fi
  [ -z "$rule" ] || /bin/rm -f "$rule"
  [ -z "$NEW_HELPER" ] || /bin/rm -f "$NEW_HELPER"
  /bin/rm -rf "$ROOT_STAGE"
}
trap cleanup EXIT

[ ! -L "$TARGET" ] && [ ! -L "$PENDING_INSTALL" ] || exit 1
if [ -e "$TARGET" ]; then
  [ -d "$TARGET" ] && [ "$(/usr/bin/stat -f '%u' "$TARGET")" = "$EUID" ] || exit 1
fi

write_rule() {
  local helper_uid="${HELPER##*/helper-}" active legacy="$SUDOERS_DIR/nuvex-$USERNAME" path
  [[ "$helper_uid" =~ ^[0-9]+$ ]] && [ "$HELPER" = "$TARGET/helper-$helper_uid" ] || return 1
  active="$SUDOERS_DIR/nuvex-$helper_uid"
  for path in "$active" "$legacy"; do
    if [ -e "$path" ] || [ -L "$path" ]; then
      managed_rule "$path" "${path##*/}" || { printf 'NUVEX_REGLAS_PENDIENTES\n' >&2; return 1; }
    fi
  done
  rule=$(/usr/bin/mktemp "$SUDOERS_DIR/.nuvex.XXXXXX")
  printf '%s ALL=(root) NOPASSWD: %s\n' "$USERNAME" "$HELPER" > "$rule"
  chmod 440 "$rule"
  /usr/sbin/visudo -cf "$rule" >/dev/null
  account_matches_uid "$USERNAME" "$helper_uid" || { printf 'NUVEX_CUENTA_NO_VERIFICADA\n' >&2; return 1; }
  /bin/mv "$rule" "$active"
  rule=""
  # La regla con el nombre de la cuenta queda sustituida por la del uid.
  /bin/rm -f "$legacy"
}
# --- fin de las reglas de Nuvex ---
if [ "$HELPER_ONLY" = true ]; then
  [ -d "$TARGET" ] && [ ! -L "$TARGET" ] || exit 1
  [ -f "$HELPER" ] && [ ! -L "$HELPER" ] || exit 1
  [ "$(/usr/bin/stat -f '%u' "$TARGET")" = 0 ] || exit 1
  [ "$(/usr/bin/stat -f '%u' "$HELPER")" = 0 ] || exit 1
  [ "$(/usr/bin/sed -n '2s/^# config-sha256: //p' "$HELPER")" = \
    "$(/usr/bin/sed -n '2s/^# config-sha256: //p' "$ROOT_STAGE/helper")" ] || exit 1
  for component in openfortivpn libssl.3.dylib libcrypto.3.dylib; do
    [ -f "$TARGET/$component" ] && [ ! -L "$TARGET/$component" ] || exit 1
    /usr/bin/cmp -s "$TARGET/$component" "$ROOT_STAGE/$component" || exit 1
  done
  NEW_HELPER=$(/usr/bin/mktemp "$TARGET/.helper.XXXXXX")
  /usr/bin/install -o root -g wheel -m 755 "$ROOT_STAGE/helper" "$NEW_HELPER"
  /bin/mv -f "$NEW_HELPER" "$HELPER"
  write_rule
  finish_installation
  exit 0
fi
# --- comprobación privilegiada ---
# Se repite ya con la autorización de macOS: entre la primera comprobación y
# este punto pudo empezar un intento. El motor es compartido por todas las
# cuentas de la Mac: mientras se reemplaza, se apartan las reglas de sudo de
# Nuvex de todas ellas (sudo ignora los nombres con punto), de modo que no
# puede arrancar ningún ayudante con esas reglas, incluido uno anterior.
# Si se interrumpió un reemplazo, las reglas esperan a que los componentes
# vuelvan a estar completos antes de habilitar nuevos arranques.
/usr/bin/install -d -o root -g wheel -m 755 "$TARGET"
[ "$(/usr/bin/stat -f '%u' "$TARGET")" = "$EUID" ] || exit 1
chmod 755 "$TARGET"
if [ ! -e "$PENDING_INSTALL" ]; then
  RESTORE_ON_EXIT=true
  for paused in "$SUDOERS_DIR"/.nuvex-*.pausa; do
    name=${paused##*/.}
    if managed_rule "$paused" "${name%.pausa}"; then RESTORE_ON_EXIT=false; break; fi
  done
  : > "$PENDING_INSTALL"
fi
for rule_file in "$SUDOERS_DIR"/nuvex-*; do
  rule_name=${rule_file##*/}
  managed_rule "$rule_file" "$rule_name" || continue
  paused="$SUDOERS_DIR/.$rule_name.pausa"
  if [ -e "$paused" ] || [ -L "$paused" ]; then
    managed_rule "$paused" "$rule_name" || { printf 'NUVEX_REGLAS_PENDIENTES\n' >&2; exit 1; }
  fi
  /bin/mv -f "$rule_file" "$paused"
done
# El resultado llega a nuvexctl por el error de la autorización: root no
# escribe en STAGE, cuya ruta controla la cuenta que instala.
# Con una instalación anterior a medias, las reglas siguen apartadas aunque
# esta se detenga: una VPN en marcha ya no se puede desconectar desde Nuvex.
if [ "$RESTORE_ON_EXIT" = false ]; then printf 'NUVEX_INSTALACION_PENDIENTE\n' >&2; fi
PROCESSES=$("$PS_TOOL" -axo command=) || PROCESSES=""
if [ -z "$PROCESSES" ]; then
  printf 'NUVEX_ESTADO_SIN_COMPROBAR\n' >&2
  exit 1
fi
if /usr/bin/grep -qE "^$TARGET/openfortivpn( |\$)|$TARGET/helper-[0-9]+ [^ ]+ start( |\$)" <<<"$PROCESSES"; then
  printf 'NUVEX_MOTOR_EN_USO\n' >&2
  exit 1
fi
# --- fin de la comprobación privilegiada ---
for component in openfortivpn "$(basename "$HELPER")" libssl.3.dylib libcrypto.3.dylib prepa-ca-bundle.pem; do
  [ ! -L "$TARGET/$component" ] || exit 1
done
RESTORE_ON_EXIT=false
/usr/bin/install -o root -g wheel -m 755 "$ROOT_STAGE/openfortivpn" "$TARGET/openfortivpn"
/usr/bin/install -o root -g wheel -m 755 "$ROOT_STAGE/helper" "$HELPER"
/usr/bin/install -o root -g wheel -m 644 "$ROOT_STAGE/libssl.3.dylib" "$TARGET/libssl.3.dylib"
/usr/bin/install -o root -g wheel -m 644 "$ROOT_STAGE/libcrypto.3.dylib" "$TARGET/libcrypto.3.dylib"
# Nuvex 4 ya no usa el certificado incluido de versiones anteriores.
/bin/rm -f "$TARGET/prepa-ca-bundle.pem"
write_rule
finish_installation
INSTALL
  } > "$temp/install.sh"
  chmod 700 "$temp/install.sh"
  if [ "${1:-}" = '--dry-run' ]; then
    trap - EXIT
    printf '%s\n' "$temp/install.sh"
    return
  fi
  installer_digest=$(shasum -a 256 "$temp/install.sh" | awk '{print $1}')
  if ! authorization=$(/usr/bin/osascript "$INSTALLER_SCRIPT" "$temp/install.sh" "$installer_digest" 2>&1); then
    case "$authorization" in
      *NUVEX_INSTALACION_PENDIENTE*NUVEX_MOTOR_EN_USO*) install_failed "$(pending_installation_blocked active 2>&1)" ;;
      *NUVEX_INSTALACION_PENDIENTE*NUVEX_ESTADO_SIN_COMPROBAR*) install_failed "$(pending_installation_blocked unknown 2>&1)" ;;
      *NUVEX_MOTOR_EN_USO*)
        install_failed "una VPN de Nuvex empezó a conectarse mientras se preparaba el ayudante. Se conservó el motor. Termina o cancela ese intento y vuelve a prepararlo" ;;
      *NUVEX_ESTADO_SIN_COMPROBAR*)
        install_failed "no se pudo comprobar si hay una VPN en uso. Se conservó el motor. Vuelve a preparar el ayudante" ;;
      *NUVEX_INSTALACION_EN_CURSO*)
        install_failed "ya se está preparando el ayudante de red en esta Mac. Espera a que termine y vuelve a intentarlo" ;;
      *NUVEX_BLOQUEO_NO_DISPONIBLE*)
        install_failed "macOS no permitió reservar la instalación del ayudante. Vuelve a prepararlo" ;;
      *NUVEX_REGLAS_PENDIENTES*)
        install_failed "no se pudieron reponer todas las autorizaciones del ayudante. Revisa las reglas de Nuvex con la persona administradora de la Mac" ;;
      *NUVEX_CUENTA_NO_VERIFICADA*)
        install_failed "macOS no confirmó la cuenta para la que se preparó el ayudante. Vuelve a prepararlo desde la cuenta que lo va a usar" ;;
    esac
    install_failed "se canceló o falló la autorización de macOS"
  fi
  helper_is_current || die "el ayudante no quedó instalado correctamente"
  query_tunnels >/dev/null || die "el ayudante quedó instalado, pero macOS no permite usarlo; vuelve a prepararlo"
  printf 'Ayudante instalado y listo para conectar.\n'
  notices=$(rule_notices "$authorization")
  [ -z "$notices" ] || printf '%s.\n' "${notices#. }"
}

cmd_connect() {
  local p="$1" password
  require_profile "$p"
  helper_is_current || die "instala o actualiza el ayudante desde Configuración"
  if [ "${2:-}" = '--password-stdin' ]; then
    # `--intento ID` identifica el intento para poder cancelarlo con `stop`.
    if [ "${3:-}" = '--intento' ]; then
      valid_attempt "${4:-}" || die "identificador de intento no válido"
      config connect "$HELPER" "$p" app "$4"
    else
      config connect "$HELPER" "$p" app
    fi
  else
    # Desde Nuvex 4 las contraseñas están cifradas en el almacén de la app y
    # la copia del Llavero puede estar desfasada: probarla podría bloquear la
    # cuenta por intentos fallidos.
    [ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/nuvex/secretos.json" ] ||
      die "las contraseñas de Nuvex están cifradas en la app; conecta con «nuvex conectar» o desde la app"
    password=$(security find-generic-password -s "$(profile_keychain "$p")" -a "$(profile "$p" username)" -w) || die "falta la contraseña en el Llavero"
    [ -n "$password" ] || die "contraseña vacía"
    printf '%s\n' "$password" | config connect "$HELPER" "$p" terminal
  fi
  unset password
  printf 'conectada\n'
}

valid_attempt() {
  case "$1" in ''|*[!A-Za-z0-9-]*) return 1 ;; esac
  [ "${#1}" -ge 8 ] && [ "${#1}" -le 64 ]
}

cmd_stop() {
  valid_profile "$1" || die "perfil desconocido"
  [ -x "$HELPER" ] || die "falta el ayudante"
  if [ "${2:-}" = '--intento' ]; then
    # Cancela solo ese intento, aunque su inicio aún no haya llegado al ayudante.
    valid_attempt "${3:-}" || die "identificador de intento no válido"
    sudo -n "$HELPER" "$1" stop "$3"
  else
    sudo -n "$HELPER" "$1" stop
  fi
  printf 'desconectada\n'
}

case "${1:-list}" in
  list) cmd_list ;;
  config) shift; cmd_config "$@" ;;
  connect) shift; [ $# -ge 1 ] || die "falta perfil"; cmd_connect "$@" ;;
  stop) shift; [ $# -ge 1 ] || die "falta perfil"; cmd_stop "$@" ;;
  gen-helper) cmd_gen_helper "${2:-/tmp/nuvex-helper}" ;;
  install-helper) shift; cmd_install_helper "${1:-}" ;;
  *) die "comando desconocido" ;;
esac
