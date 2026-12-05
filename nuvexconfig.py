#!/usr/bin/env python3
"""Validated, password-free configuration shared by Nuvex and nuvexctl."""

import base64
import binascii
import hashlib
import json
import os
import re
import sys
import tempfile
from pathlib import Path


CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME", str(Path.home() / ".config"))) / "nuvex"
CONFIG_FILE = CONFIG_DIR / "profiles.json"
FIELDS = {"name", "server", "username", "trust", "realm", "manageRoutes", "manageDNS", "enabled"}
BOOLEAN_FIELDS = {"enabled", "manageRoutes", "manageDNS"}
PROFILE_ID = re.compile(r"[a-z][a-z0-9-]{0,47}\Z")
# «intermediate:<DER en base64>»: autoridades del sistema más un intermedio que
# el servidor no envía y que Nuvex verificó al guardarlo. El ayudante los une en
# cada conexión; el motor sigue exigiendo una cadena hasta una raíz del sistema.
INTERMEDIATE_PREFIX = "intermediate:"
INTERMEDIATE_MAX = 8192
# RapidSSL TLS RSA CA G1 (DigiCert): lo que aportaba el antiguo «Certificado
# incluido (Prepa)». Una conexión con «bundle» pasa a usarlo junto con las
# autoridades del sistema.
INTERMEDIO_PREPA = (
    "MIIEszCCA5ugAwIBAgIQCyWUIs7ZgSoVoE6ZUooO+jANBgkqhkiG9w0BAQsFADBhMQswCQYDVQQG"
    "EwJVUzEVMBMGA1UEChMMRGlnaUNlcnQgSW5jMRkwFwYDVQQLExB3d3cuZGlnaWNlcnQuY29tMSAw"
    "HgYDVQQDExdEaWdpQ2VydCBHbG9iYWwgUm9vdCBHMjAeFw0xNzExMDIxMjI0MzNaFw0yNzExMDIx"
    "MjI0MzNaMGAxCzAJBgNVBAYTAlVTMRUwEwYDVQQKEwxEaWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3"
    "dy5kaWdpY2VydC5jb20xHzAdBgNVBAMTFlJhcGlkU1NMIFRMUyBSU0EgQ0EgRzEwggEiMA0GCSqG"
    "SIb3DQEBAQUAA4IBDwAwggEKAoIBAQC/uVklRBI1FuJdUEkFCuDL/I3aJQiaZ6aibRHjap/ap9zy"
    "1aYNrphe7YcaNwMoPsZvXDR+hNJOo9gbgOYVTPq8gXc84I75YKOHiVA4NrJJQZ6p2sJQyqx60HkE"
    "IjzIN+1LQLfXTlpuznToOa1hyTD0yyitFyOYwURM+/CI8FNFMpBhw22hpeAQkOOLmsqT5QZJYeik"
    "7qlvn8gfD+XdDnk3kkuuu0eG+vuyrSGr5uX5LRhFWlv1zFQDch/EKmd163m6z/ycx/qLa9zyvILc"
    "7cQpb+k7TLra9WE17YPSn9ANjG+ECo9PDW3N9lwhKQCNvw1gGoguyCQu7HE7BnW8eSSFAgMBAAGj"
    "ggFmMIIBYjAdBgNVHQ4EFgQUDNtsgkkPSmcKuBTuesRIUojrVjgwHwYDVR0jBBgwFoAUTiJUIBiV"
    "5uNu5g/6+rkS7QYXjzkwDgYDVR0PAQH/BAQDAgGGMB0GA1UdJQQWMBQGCCsGAQUFBwMBBggrBgEF"
    "BQcDAjASBgNVHRMBAf8ECDAGAQH/AgEAMDQGCCsGAQUFBwEBBCgwJjAkBggrBgEFBQcwAYYYaHR0"
    "cDovL29jc3AuZGlnaWNlcnQuY29tMEIGA1UdHwQ7MDkwN6A1oDOGMWh0dHA6Ly9jcmwzLmRpZ2lj"
    "ZXJ0LmNvbS9EaWdpQ2VydEdsb2JhbFJvb3RHMi5jcmwwYwYDVR0gBFwwWjA3BglghkgBhv1sAQEw"
    "KjAoBggrBgEFBQcCARYcaHR0cHM6Ly93d3cuZGlnaWNlcnQuY29tL0NQUzALBglghkgBhv1sAQIw"
    "CAYGZ4EMAQIBMAgGBmeBDAECAjANBgkqhkiG9w0BAQsFAAOCAQEAGUSlOb4K3WtmSlbmE50UYBHX"
    "M0SKXPqHMzk6XQUpCheF/4qU8aOhajsyRQFDV1ih/uPIg7YHRtFiCTq4G+zb43X1T77nJgSOI9pq"
    "/TqCwtukZ7u9VLL3JAq3Wdy2moKLvvC8tVmRzkAe0xQCkRKIjbBG80MSyDX/R4uYgj6ZiNT/Zg6G"
    "I6RofgqgpDdssLc0XIRQEotxIZcKzP3pGJ9FCbMHmMLLyuBd+uCWvVcF2ogYAawufChS/PT61D9r"
    "qzPRS5I2uqa3tmIT44JhJgWhBnFMb7AGQkvNq9KNS9dd3GWc17H/dXa1enoxzWjE0hBdFjxPhUb0"
    "W3wi8o34/m8Fxw=="
)


def defaults():
    return {"version": 2, "profiles": []}


def _tlv(data, pos):
    """Etiqueta, inicio del contenido y final de un elemento DER."""
    if pos + 2 > len(data):
        raise ValueError
    tag, length, pos = data[pos], data[pos + 1], pos + 2
    if length & 0x80:
        count = length & 0x7F
        if not 1 <= count <= 2 or pos + count > len(data):
            raise ValueError
        length = int.from_bytes(data[pos:pos + count], "big")
        pos += count
    if pos + length > len(data):
        raise ValueError
    return tag, pos, pos + length


def intermediate_der(trust):
    """El certificado de «intermediate:…», o None si no es un intermedio válido.

    Solo comprueba la forma: un único certificado X.509 en DER cuyo emisor no
    es él mismo. Un autofirmado sería una autoridad nueva, no un intermedio.
    La firma la verifican el sondeo al guardarlo y el motor al conectar.
    """
    if not trust.startswith(INTERMEDIATE_PREFIX):
        return None
    text = trust[len(INTERMEDIATE_PREFIX):]
    try:
        der = base64.b64decode(text, validate=True)
        if not 256 <= len(der) <= INTERMEDIATE_MAX or base64.b64encode(der).decode() != text:
            return None
        tag, start, end = _tlv(der, 0)
        if tag != 0x30 or end != len(der):
            return None
        tag, pos, tbs_end = _tlv(der, start)
        if tag != 0x30:
            return None
        fields = []
        while pos < tbs_end and len(fields) < 6:
            tag, content, end = _tlv(der, pos)
            fields.append((tag, der[pos:end]))
            pos = end
        if fields and fields[0][0] == 0xA0:
            fields.pop(0)
        if len(fields) < 5 or [tag for tag, _ in fields[:5]] != [0x02, 0x30, 0x30, 0x30, 0x30]:
            return None
        issuer, subject = fields[2][1], fields[4][1]
        return der if issuer != subject else None
    except (ValueError, binascii.Error):
        return None


def migrate(profile):
    """Formato anterior de una conexión, ya en el actual."""
    if isinstance(profile, dict) and profile.get("trust") == "bundle":
        profile["trust"] = INTERMEDIATE_PREFIX + INTERMEDIO_PREPA
    return profile


def validate(profile, *, require_trimmed_username=False):
    if not isinstance(profile, dict) or set(profile) != FIELDS | {"id"} or not isinstance(profile["id"], str) or not PROFILE_ID.fullmatch(profile["id"]):
        raise ValueError("estructura de perfil inválida")
    for field in ("name", "server", "username", "trust", "realm"):
        if not isinstance(profile[field], str):
            raise ValueError(field + " debe ser texto")
        if any(ord(c) < 32 or ord(c) == 127 for c in profile[field]):
            raise ValueError(field + " contiene caracteres de control")
    if not profile["name"].strip() or len(profile["name"]) > 60:
        raise ValueError("nombre inválido")
    if len(profile["username"]) > 128 or len(profile["server"]) > 255 or len(profile["realm"]) > 128:
        raise ValueError("usuario, servidor o realm demasiado largo")
    if require_trimmed_username and profile["username"] != profile["username"].strip():
        raise ValueError("el usuario no puede empezar ni terminar con espacios")
    if profile["server"]:
        match = re.fullmatch(r"(?:https://)?(?:[A-Za-z0-9][A-Za-z0-9.-]*|\[[0-9a-fA-F:]+\])(?::([0-9]{1,5}))?/?", profile["server"])
        if not match or (match.group(1) and not 1 <= int(match.group(1)) <= 65535):
            raise ValueError("servidor inválido; usa host:puerto o https://host:puerto/")
    if (profile["trust"] != "system" and not re.fullmatch(r"sha256:[0-9a-fA-F]{64}", profile["trust"])
            and intermediate_der(profile["trust"]) is None):
        raise ValueError("confianza inválida; usa system, sha256:<huella hexadecimal> o intermediate:<certificado>")
    if any(not isinstance(profile[field], bool) for field in BOOLEAN_FIELDS):
        raise ValueError("enabled, manageRoutes y manageDNS deben ser booleanos")


def validate_data(data, *, require_trimmed_usernames=False):
    if not isinstance(data, dict) or data.get("version") != 2 or set(data) != {"version", "profiles"}:
        raise ValueError("versión de configuración no compatible")
    profiles = data["profiles"]
    if not isinstance(profiles, list) or len(profiles) > 64:
        raise ValueError("configura entre 0 y 64 conexiones")
    for profile in profiles:
        validate(profile, require_trimmed_username=require_trimmed_usernames)
    ids = [profile["id"] for profile in profiles]
    if len(ids) != len(set(ids)):
        raise ValueError("los identificadores de conexión deben ser únicos")


def load():
    if not CONFIG_FILE.exists():
        return defaults()
    data = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    if isinstance(data, dict) and data.get("version") == 1 and set(data) == {"version", "profiles"}:
        if not isinstance(data["profiles"], list) or not all(isinstance(p, dict) for p in data["profiles"]):
            raise ValueError("configuración anterior inválida")
        data = {"version": 2, "profiles": [
            dict({key: value for key, value in profile.items() if key != "otp"},
                 realm="", manageRoutes=True, manageDNS=True)
            for profile in data["profiles"]
        ]}
    if isinstance(data, dict) and isinstance(data.get("profiles"), list):
        for profile in data["profiles"]:
            migrate(profile)
    validate_data(data)
    return data


def save(data):
    validate_data(data, require_trimmed_usernames=True)
    CONFIG_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(CONFIG_DIR, 0o700)
    fd, path = tempfile.mkstemp(prefix=".profiles-", dir=CONFIG_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as out:
            json.dump(data, out, ensure_ascii=False, indent=2)
            out.write("\n")
            out.flush()
            os.fsync(out.fileno())
        os.chmod(path, 0o600)
        os.replace(path, CONFIG_FILE)
    finally:
        if os.path.exists(path):
            os.unlink(path)


def main(args):
    data = load()
    profiles = {p["id"]: p for p in data["profiles"]}
    command = args[0] if args else "list"
    if command == "list" and len(args) == 1:
        print(json.dumps(data["profiles"], ensure_ascii=False))
    elif command == "ids" and len(args) == 1:
        print(" ".join(p["id"] for p in data["profiles"]))
    elif command == "status-json" and len(args) == 2 and args[1] in ("true", "false"):
        connected = {}
        for line in sys.stdin:
            parts = line.split()
            if len(parts) == 2 and PROFILE_ID.fullmatch(parts[0]) and parts[1].isdigit():
                connected[parts[0]] = int(parts[1])
        print(json.dumps([{
            "id": profile["id"], "name": profile["name"],
            "connected": profile["id"] in connected,
            "enabled": profile["enabled"],
            "configured": bool(profile["username"] and profile["server"]),
            "helperReady": args[1] == "true", "pid": connected.get(profile["id"], 0),
            "ip": "", "iface": "", "networks": [],
        } for profile in data["profiles"]], ensure_ascii=False))
    elif command == "get" and len(args) == 3:
        profile = profiles[args[1]]
        value = profile[args[2]] if args[2] in FIELDS else None
        if value is None:
            raise ValueError("campo inválido")
        print(str(value).lower() if isinstance(value, bool) else value)
    elif command == "set" and len(args) == 4:
        profile = profiles[args[1]]
        field, value = args[2:]
        if field not in FIELDS:
            raise ValueError("campo inválido")
        if field in BOOLEAN_FIELDS and value not in ("true", "false"):
            raise ValueError(field + " debe ser true o false")
        profile[field] = value == "true" if field in BOOLEAN_FIELDS else value
        validate(migrate(profile))
        save(data)
        print("guardado")
    elif command == "set-profile" and len(args) == 3:
        candidate = migrate(json.loads(args[2]))
        if not isinstance(candidate, dict) or candidate.get("id") != args[1]:
            raise ValueError("perfil inválido")
        validate(candidate)
        if args[1] in profiles:
            profiles[args[1]].update(candidate)
        else:
            data["profiles"].append(candidate)
        save(data)
        print("guardado")
    elif command == "delete" and len(args) == 2:
        if args[1] not in profiles:
            raise ValueError("conexión desconocida")
        data["profiles"] = [profile for profile in data["profiles"] if profile["id"] != args[1]]
        save(data)
        print("eliminada")
    elif command == "set-all" and len(args) == 2:
        candidates = json.loads(args[1])
        if isinstance(candidates, list):
            for candidate in candidates:
                migrate(candidate)
        data["profiles"] = candidates
        save(data)
        print("guardado")
    elif command == "fingerprint" and len(args) == 1:
        canonical = json.dumps(data, sort_keys=True, separators=(",", ":")).encode()
        print(hashlib.sha256(canonical).hexdigest())
    else:
        raise ValueError("uso: list | ids | status-json true|false | get ID CAMPO | set ID CAMPO VALOR | set-profile ID JSON | delete ID | set-all JSON | fingerprint")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, KeyError, json.JSONDecodeError) as error:
        print("nuvexconfig: " + str(error), file=sys.stderr)
        sys.exit(1)
