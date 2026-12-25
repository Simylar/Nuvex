import base64
import getpass
import hashlib
import json
import selectors
import time
import os
import pty
import shlex
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG_SOURCE = ROOT / "Nuvex" / "Sources" / "nuvex-config" / "main.swift"
CONTROL = ROOT / "nuvexctl.sh"
CONFIG = None
# Certificado público RapidSSL TLS RSA CA G1, que sustituye a «bundle».
RAPIDSSL_SHA256 = "4422e963ee53cd58cc9f85cd40bf5ffec0095fdf1a154535661c1c06bcadc69b"


def setUpModule():
    """Compila nuvex-config desde el código actual. NUVEX_PRUEBAS solo permite
    sustituir sudo; el ejecutable de la app no lo incluye."""
    global CONFIG
    folder = tempfile.TemporaryDirectory()
    unittest.addModuleCleanup(folder.cleanup)
    CONFIG = Path(folder.name) / "nuvex-config"
    cache = Path(os.environ.get("CLANG_MODULE_CACHE_PATH", ROOT / ".build-cache" / "clang"))
    cache.mkdir(parents=True, exist_ok=True)
    subprocess.run(["swiftc", "-swift-version", "6", "-D", "NUVEX_PRUEBAS", "-module-cache-path", str(cache),
                    str(CONFIG_SOURCE), "-o", str(CONFIG)], check=True)


class NuvexConfigurationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.env = dict(os.environ, XDG_CONFIG_HOME=self.tmp.name)
        self.seed_profiles()

    def seed_profiles(self):
        profiles = [
            {"id": "sicert", "name": "VPN de prueba A", "server": "vpn-a.example.org:443",
             "username": "test.a", "trust": "sha256:" + "a" * 64, "realm": "",
             "manageRoutes": True, "manageDNS": True, "enabled": True},
            {"id": "prepa", "name": "VPN de prueba B", "server": "vpn-b.example.org:443",
             "username": "test.b", "trust": "bundle", "realm": "",
             "manageRoutes": True, "manageDNS": True, "enabled": True},
        ]
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        path.parent.mkdir(mode=0o700, exist_ok=True)
        path.write_text(json.dumps({"version": 2, "profiles": profiles}))
        path.chmod(0o600)

    def write_control(self, replacements=None, name="control-test.sh"):
        """Copia nuvexctl.sh con rutas de prueba; la ruta de producción no cambia."""
        source = CONTROL.read_text()
        replacements = {'SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"':
                            f'SCRIPT_DIR={shlex.quote(str(ROOT))}',
                        'CONFIG_TOOL="${SCRIPT_DIR}/nuvex-config"':
                            f'CONFIG_TOOL={shlex.quote(str(CONFIG))}', **(replacements or {})}
        for original, replacement in replacements.items():
            self.assertEqual(source.count(original), 1, original)
            source = source.replace(original, replacement)
        control = Path(self.tmp.name) / name
        control.write_text(source)
        control.chmod(0o700)
        return control

    def run_config(self, *args, expected=0):
        result = subprocess.run([str(CONFIG), *args],
                                env=self.env, text=True, input="", capture_output=True)
        self.assertEqual(result.returncode, expected, result.stderr)
        return result.stdout

    def test_default_profiles_and_safe_roundtrip(self):
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        path.unlink()
        self.assertEqual(json.loads(self.run_config("list")), [])
        self.assertEqual(json.loads(self.run_config("status-json", "false")), [])
        self.assertEqual(self.run_config("ids"), "\n")
        self.seed_profiles()
        profiles = json.loads(self.run_config("list"))
        self.assertEqual([p["id"] for p in profiles], ["sicert", "prepa"])
        self.assertNotIn("otp", profiles[1])
        self.run_config("set", "sicert", "username", "test.user")
        self.assertEqual(self.run_config("get", "sicert", "username").strip(), "test.user")
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertNotIn("password", path.read_text().lower())

    def test_rejects_untrusted_input(self):
        self.run_config("set", "sicert", "server", "vpn.example; rm -rf /", expected=1)
        self.run_config("set", "sicert", "trust", "sha256:invalid", expected=1)
        self.run_config("set", "sicert", "name", "bad\nname", expected=1)
        self.assertEqual(self.run_config("get", "sicert", "server").strip(), "vpn-a.example.org:443")

    def test_legacy_username_whitespace_can_be_read_but_not_saved_again(self):
        profiles = json.loads(self.run_config("list"))
        profiles[0]["username"] = "test.user   "
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        path.parent.mkdir(exist_ok=True)
        path.write_text(json.dumps({"version": 2, "profiles": profiles}))

        self.assertEqual(self.run_config("get", "sicert", "username"), "test.user   \n")
        self.run_config("set-all", json.dumps(profiles), expected=1)
        profiles[0]["username"] = "test.user"
        self.run_config("set-all", json.dumps(profiles))
        self.assertEqual(self.run_config("get", "sicert", "username"), "test.user\n")

    def test_add_remove_and_migrate_profiles(self):
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        path.parent.mkdir(exist_ok=True)
        original = json.loads(self.run_config("list"))
        path.write_text(json.dumps({"version": 1, "profiles": [
            dict({key: value for key, value in profile.items()
                  if key not in ("realm", "manageRoutes", "manageDNS")},
                 otp=profile["id"] == "prepa") for profile in original
        ]}))
        migrated = json.loads(self.run_config("list"))
        self.assertEqual(migrated, original)
        third = dict(original[0], id="vpn-tercera", name="Tercera", trust="system")
        self.run_config("set-profile", third["id"], json.dumps(third))
        self.assertEqual(len(json.loads(self.run_config("list"))), 3)
        self.assertEqual(self.run_config("ids").strip(), "sicert prepa vpn-tercera")
        status = json.loads(self.run_config("status-json", "false"))
        self.assertEqual([p["id"] for p in status], ["sicert", "prepa", "vpn-tercera"])
        self.assertFalse(any(p["helperReady"] for p in status))
        self.run_config("delete", "sicert")
        self.assertEqual([p["id"] for p in json.loads(self.run_config("list"))], ["prepa", "vpn-tercera"])
        self.assertEqual(json.loads(path.read_text())["version"], 2)
        self.run_config("set-all", json.dumps([third, third]), expected=1)
        self.assertEqual(len(json.loads(self.run_config("list"))), 2)
        self.run_config("set-all", "[]")
        self.assertEqual(json.loads(self.run_config("list")), [])

    def intermedio_prepa(self):
        """El intermedio RapidSSL que sustituye a «bundle», en base64."""
        prefix, text = self.run_config("get", "prepa", "trust").strip().split(":")
        self.assertEqual(prefix, "intermediate")
        self.assertEqual(hashlib.sha256(base64.b64decode(text)).hexdigest(), RAPIDSSL_SHA256)
        return text

    def test_legacy_bundle_becomes_verified_intermediate(self):
        # «Certificado incluido (Prepa)» pasa a ser autoridades del sistema más
        # el intermedio RapidSSL que aportaba, al leer, guardar o importar.
        expected = "intermediate:" + self.intermedio_prepa()
        self.assertEqual(self.run_config("get", "prepa", "trust").strip(), expected)
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        self.assertEqual(json.loads(path.read_text())["profiles"][1]["trust"], "bundle")
        legacy = dict(json.loads(self.run_config("list"))[1], id="vpn-custom", trust="bundle")
        self.run_config("set-profile", legacy["id"], json.dumps(legacy))
        self.assertEqual(self.run_config("get", legacy["id"], "trust").strip(), expected)
        self.assertEqual([p["trust"] for p in json.loads(path.read_text())["profiles"]][1:], [expected] * 2)
        self.run_config("set", "sicert", "trust", "bundle")
        self.assertEqual(self.run_config("get", "sicert", "trust").strip(), expected)
        imported = json.loads(self.run_config("list"))
        imported[0]["trust"] = "bundle"
        self.run_config("set-all", json.dumps(imported))
        self.assertEqual(json.loads(self.run_config("list"))[0]["trust"], expected)

    def test_intermediate_trust_accepts_only_one_certificate_issued_by_another(self):
        intermedio = self.intermedio_prepa()
        der = base64.b64decode(intermedio)
        self.run_config("set", "sicert", "trust", "intermediate:" + intermedio)
        self.run_config("set", "sicert", "trust", "sha256:" + "a" * 64)
        root = subprocess.run(["/usr/bin/openssl", "x509", "-in", "/etc/ssl/cert.pem", "-outform", "DER"],
                              capture_output=True, check=True).stdout
        rejected = {
            "autofirmado": base64.b64encode(root).decode(),
            "con datos de más": base64.b64encode(der + b"\x00").decode(),
            "recortado": base64.b64encode(der[:-10]).decode(),
            "con saltos de línea": intermedio[:64] + "\n" + intermedio[64:],
            "sin relleno canónico": intermedio.rstrip("=") + "=",
            "vacío": "",
            "texto": "no es base64",
        }
        for name, text in rejected.items():
            with self.subTest(name):
                profile = dict(json.loads(self.run_config("list"))[0], trust="intermediate:" + text)
                self.run_config("set-profile", profile["id"], json.dumps(profile), expected=1)
        self.assertEqual(self.run_config("get", "sicert", "trust").strip(), "sha256:" + "a" * 64)

    def test_first_connection_can_be_prepared_from_empty_install(self):
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        path.unlink()
        profile = {"id": "vpn-first", "name": "VPN de prueba", "server": "vpn.example.org:443",
                   "username": "new.user", "trust": "system", "realm": "",
                   "manageRoutes": True, "manageDNS": True, "enabled": True}
        self.run_config("set-profile", profile["id"], json.dumps(profile))
        statuses = json.loads(self.run_config("status-json", "false"))
        self.assertEqual(len(statuses), 1)
        self.assertTrue(statuses[0]["configured"])
        self.assertFalse(statuses[0]["helperReady"])
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)

        helper = Path(self.tmp.name) / "helper"
        result = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)],
                                env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("vpn-first) set --", helper.read_text())
        self.assertEqual(subprocess.run(["/bin/bash", "-n", str(helper)]).returncode, 0)

    def motor_compilado(self, nombre, cuerpo):
        """Motor simulado compilado: el ayudante solo reconoce el motor si su
        orden empieza por la ruta del motor, como el openfortivpn real; un
        guion aparecería como `/bin/bash guion`."""
        fuente = Path(self.tmp.name) / f"{nombre}.c"
        fuente.write_text("#include <stdio.h>\n#include <unistd.h>\nint main(void) {\n"
                          "  char linea[256];\n" + cuerpo + "\n}\n")
        motor = Path(self.tmp.name) / nombre
        compilado = subprocess.run(["clang", "-o", str(motor), str(fuente)], capture_output=True, text=True)
        if compilado.returncode != 0:
            self.skipTest("hace falta clang para el motor simulado")
        return motor

    def test_helper_serializes_start_and_stop_per_profile(self):
        """Dos inicios simultáneos no arrancan dos motores, y una detención
        lanzada mientras arranca encuentra el motor y lo detiene."""
        app_engine = ROOT / "Nuvex" / "Nuvex.app" / "Contents" / "Resources" / "openfortivpn"
        if not app_engine.exists():
            self.skipTest("Build Nuvex before running helper test")
        base = Path(self.tmp.name)
        helper = base / "helper"
        result = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)],
                                env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        # Motor simulado: tarda en levantar el túnel para ensanchar la carrera.
        motor = self.motor_compilado("motor", '  sleep(1); puts("Tunnel is up and running."); fflush(stdout);\n'
                                              '  for (;;) pause();')
        estados = base / "estado"
        source = helper.read_text()
        for original, cambio in (
                ("ENGINE='/Library/PrivilegedHelperTools/Nuvex/openfortivpn'", f"ENGINE={shlex.quote(str(motor))}"),
                ('/var/run/nuvex/', f'{estados}/')):
            self.assertIn(original, source)
            source = source.replace(original, cambio)
        helper.write_text(source)
        env = dict(self.env, SUDO_USER=getpass.getuser())
        estado = estados / str(os.getuid()) / "prepa"

        def iniciar(intento=None):
            p = subprocess.Popen(["/bin/bash", str(helper), "prepa", "start"] + ([intento] if intento else []),
                                 env=env, text=True,
                                 stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            p.stdin.write("secreto\n")
            p.stdin.close()
            return p

        def detener(intento=None):
            return subprocess.run(["/bin/bash", str(helper), "prepa", "stop"] + ([intento] if intento else []),
                                  env=env, text=True, capture_output=True, timeout=30)

        def esperar_registro():
            for _ in range(100):
                if (estado / "openfortivpn.pid").exists():
                    return
                time.sleep(0.05)
            self.fail("el motor no llegó a registrarse")

        def motores():
            ps = subprocess.run(["/bin/ps", "-A", "-o", "command="], text=True, capture_output=True).stdout
            return [l for l in ps.splitlines() if l.startswith(str(motor))]

        try:
            primero, segundo = iniciar(), iniciar()
            codigos = sorted([primero.wait(timeout=30), segundo.wait(timeout=30)])
            self.assertEqual(codigos, [0, 6], (primero.stderr.read(), segundo.stderr.read()))
            self.assertEqual(len(motores()), 1, "dos inicios simultáneos arrancaron dos motores")
            self.assertEqual(detener().returncode, 0)
            self.assertEqual(motores(), [])

            # Detener mientras el túnel aún no sube: detiene el motor registrado.
            arranque = iniciar()
            esperar_registro()
            parada = detener()
            self.assertEqual(parada.returncode, 0, parada.stderr)
            # Un inicio nuevo antes de que el vigilante anterior termine: este
            # no puede borrar el registro del motor siguiente.
            siguiente = iniciar()
            self.assertEqual(siguiente.wait(timeout=30), 0, siguiente.stderr.read())
            self.assertEqual(arranque.wait(timeout=30), 5, "el inicio debía terminar al detenerse su motor")
            vivos = motores()
            self.assertEqual(len(vivos), 1, "la detención no encontró el motor que arrancaba")
            registrado = (estado / "openfortivpn.pid").read_text().strip()
            self.assertIn(registrado, subprocess.run(["/usr/bin/pgrep", "-f", str(motor)],
                                                     text=True, capture_output=True).stdout.split(),
                          "el vigilante anterior borró o cambió el registro del motor nuevo")
            self.assertEqual(detener().returncode, 0)
            self.assertEqual(motores(), [])

            # Cancelar un intento antes de que su inicio llegue al ayudante:
            # ese inicio ya no arranca el motor.
            vetado = "intento-a-0001"
            self.assertEqual(detener(vetado).returncode, 0)
            tardio = iniciar(vetado)
            self.assertEqual(tardio.wait(timeout=30), 8, tardio.stderr.read())
            self.assertEqual(motores(), [], "un intento cancelado arrancó el motor")
            # El veto es solo de ese intento; cancelar otro no detiene este.
            propio = iniciar("intento-b-0002")
            self.assertEqual(propio.wait(timeout=30), 0, propio.stderr.read())
            self.assertEqual(detener("intento-c-0003").returncode, 0)
            self.assertEqual(len(motores()), 1, "cancelar otro intento detuvo este")
            pid_b = (estado / "openfortivpn.pid").read_text().split()[0]
            self.assertTrue((estado / f"motor.{pid_b}.log").exists(), "cada motor escribe su propio registro")
            self.assertEqual(detener("intento-b-0002").returncode, 0)
            self.assertEqual(motores(), [])

            # El vigilante de un intento detenido no adopta el siguiente: no lee
            # su «Tunnel is up» ni da por bueno su PID.
            viejo = iniciar("intento-d-0004")
            esperar_registro()
            self.assertEqual(detener().returncode, 0)
            nuevo = iniciar("intento-e-0005")
            self.assertEqual(nuevo.wait(timeout=30), 0, nuevo.stderr.read())
            self.assertEqual(viejo.wait(timeout=30), 5, "el vigilante anterior adoptó el intento siguiente")
            self.assertEqual(len(motores()), 1)
            self.assertEqual(detener().returncode, 0)
            self.assertEqual(motores(), [])

            # Un intento cuyo identificador empieza por «local-» conserva su
            # identidad: su cancelación lo detiene.
            local = iniciar("local-12345678")
            self.assertEqual(local.wait(timeout=30), 0, local.stderr.read())
            self.assertEqual((estado / "openfortivpn.pid").read_text().split()[1:], ["local-12345678"])
            self.assertEqual(detener("local-12345678").returncode, 0)
            self.assertEqual(motores(), [])

            # Un identificador de intento con caracteres no admitidos se rechaza.
            for malo in ("corto", "con espacio 1234", "../../etc-1234"):
                self.assertEqual(detener(malo).returncode, 2, malo)

            # Un bloqueo del núcleo: si quien lo tiene muere, se libera solo.
            retenido = subprocess.Popen(["/usr/bin/lockf", "-k", str(estado / "operacion.lock"),
                                         "/bin/sleep", "60"])
            time.sleep(0.3)
            retenido.kill()
            retenido.wait()
            self.assertEqual(detener().returncode, 0)

            # Los pasos internos solo se aceptan bajo el bloqueo del propio ayudante.
            for paso in ("launch-locked", "stop-locked", "forget-locked"):
                directo = subprocess.run(["/bin/bash", str(helper), "prepa", paso, "1"],
                                         env=dict(env, NUVEX_BLOQUEO="1"), input="secreto\n",
                                         text=True, capture_output=True, timeout=10)
                self.assertEqual(directo.returncode, 2, paso)
            self.assertEqual(motores(), [])
        finally:
            for linea in motores():
                pid = subprocess.run(["/usr/bin/pgrep", "-f", str(motor)], text=True, capture_output=True).stdout
                for numero in pid.split():
                    os.kill(int(numero), 9)
                break

    def test_helper_quotes_names_and_keeps_password_out_of_arguments(self):
        app_engine = ROOT / "Nuvex" / "Nuvex.app" / "Contents" / "Resources" / "openfortivpn"
        if not app_engine.exists():
            self.skipTest("Build Nuvex before running helper test")
        self.run_config("set", "sicert", "username", "O'Brien")
        self.run_config("set", "prepa", "username", "test.user")
        helper = Path(self.tmp.name) / "helper"
        result = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)],
                                env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        syntax = subprocess.run(["/bin/bash", "-n", str(helper)], capture_output=True)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        source = helper.read_text()
        self.assertIn("O'\\''Brien", source)
        self.assertIn("--trusted-cert=", source)
        self.assertIn("--ca-file=", source)
        self.assertNotIn("ca-sha256", source)
        self.assertNotIn("prepa-ca-bundle", source)
        # La conexión con intermedio usa un archivo que el ayudante escribe en
        # cada inicio: autoridades del sistema de ese momento más el intermedio.
        state = f"/var/run/nuvex/{os.getuid()}/prepa/autoridades.pem"
        self.assertIn(f"'--ca-file={state}'", source)
        self.assertIn("INTERMEDIO='MII", source)
        self.assertIn('CA_FILE="${STATE}/autoridades.pem"', source)
        self.assertIn("cat /etc/ssl/cert.pem", source)
        # Ese fragmento, ejecutado aparte: deja un PEM legible con las
        # autoridades del sistema seguidas del intermedio guardado.
        start = source.index('if [ -n "$INTERMEDIO" ]; then')
        block = source[start:source.index("\nfi\n", start) + 4]
        state = Path(self.tmp.name) / "estado"
        state.mkdir()
        intermedio = self.intermedio_prepa()
        subprocess.run(["/bin/bash", "-c", f"set -euo pipefail\nSTATE={shlex.quote(str(state))}\n"
                        f"INTERMEDIO={intermedio}\n{block}"], check=True)
        bundle = (state / "autoridades.pem").read_text()
        system = Path("/etc/ssl/cert.pem").read_text()
        self.assertTrue(bundle.startswith(system))
        last = subprocess.run(["/usr/bin/openssl", "x509", "-outform", "DER"],
                              input=bundle[len(system):].encode(), capture_output=True, check=True).stdout
        self.assertEqual(last, base64.b64decode(intermedio))
        self.assertEqual(sorted(p.name for p in state.iterdir()), ["autoridades.pem"])
        self.assertIn("# ssl-sha256:", source)
        self.assertIn("# crypto-sha256:", source)
        self.assertIn("# helper-version: 4", source)
        self.assertIn("NUVEX_TLS_VERIFY_FAILED", source)
        self.assertNotIn("--password=", source)
        self.assertNotIn("--otp=", source)

    def test_helper_leaves_out_an_intermediate_that_openssl_rejects(self):
        # nuvex-config solo comprueba la forma; el motor recibe el intermedio
        # solo si el sondeo (OpenSSL del motor) confirma que llega a una raíz
        # del sistema. Si no, esa conexión queda fuera y las demás siguen.
        app_engine = ROOT / "Nuvex" / "Nuvex.app" / "Contents" / "Resources" / "openfortivpn"
        if not app_engine.exists():
            self.skipTest("Build Nuvex before running helper test")
        asked = Path(self.tmp.name) / "comprobado"
        rejects = Path(self.tmp.name) / "sondeo-rechaza"
        rejects.write_text(f'#!/bin/bash\nprintf "%s\\n" "$@" > {shlex.quote(str(asked))}\nexit 1\n')
        rejects.chmod(0o700)
        control = self.write_control({
            'SONDEO_SOURCE="$(dirname "$ENGINE_SOURCE")/nuvex-sondeo"': f"SONDEO_SOURCE={shlex.quote(str(rejects))}",
        })
        helper = Path(self.tmp.name) / "helper"
        result = subprocess.run([str(control), "gen-helper", str(helper)], env=self.env,
                                text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        source = helper.read_text()
        intermedio = self.intermedio_prepa()
        self.assertEqual(asked.read_text().split(), ["--ca-file", "/etc/ssl/cert.pem",
                                                     "--comprobar-intermedio", intermedio])
        self.assertNotIn("INTERMEDIO='MII", source)
        self.assertNotIn("autoridades.pem'", source)
        self.assertIn('  prepa) echo "el certificado intermedio guardado ya no es válido', source)
        self.assertIn("  sicert) set -- ", source)

    def test_control_uses_installed_components_without_local_build(self):
        source_dir = Path(self.tmp.name) / "source with (spaces)"
        source_dir.mkdir()
        resources = Path(self.tmp.name) / "installed app" / "Contents" / "Resources"
        resources.mkdir(parents=True)
        shutil.copy2(CONFIG, resources / "nuvex-config")
        engine = resources / "openfortivpn"
        engine.write_text("#!/bin/sh\nexit 0\n")
        engine.chmod(0o700)
        for name in ("libssl.3.dylib", "libcrypto.3.dylib"):
            (resources / name).write_text("test fixture\n")
        source = CONTROL.read_text().replace(
            'SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"',
            f'SCRIPT_DIR={shlex.quote(str(source_dir))}'
        ).replace(
            'INSTALLED_RESOURCES="/Applications/Nuvex.app/Contents/Resources"',
            f'INSTALLED_RESOURCES={shlex.quote(str(resources))}'
        )
        control = source_dir / "nuvexctl.sh"
        control.write_text(source)
        control.chmod(0o700)

        helper = Path(self.tmp.name) / "helper"
        result = subprocess.run([str(control), "gen-helper", str(helper)], env=self.env,
                                text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"# engine-sha256: {hashlib.sha256(engine.read_bytes()).hexdigest()}",
                      helper.read_text())

    def test_generated_helper_accepts_added_profile_and_installer_is_valid(self):
        self.run_config("set", "sicert", "username", "person")
        self.run_config("set", "prepa", "username", "person")
        profile = {"id": "vpn-tercera", "name": "Tercera", "server": "vpn.example.org:443",
                   "username": "person", "trust": "system", "realm": "oficina",
                   "manageRoutes": False, "manageDNS": False, "enabled": True}
        self.run_config("set-profile", profile["id"], json.dumps(profile))
        helper = Path(self.tmp.name) / "helper"
        generated = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)], env=self.env,
                                   text=True, capture_output=True)
        self.assertEqual(generated.returncode, 0, generated.stderr)
        source = helper.read_text()
        self.assertIn("vpn-tercera) set --", source)
        self.assertIn("--realm=oficina", source)
        self.assertIn("--no-routes", source)
        self.assertIn("--no-dns", source)
        self.assertIn("__all__) [ \"$ACTION\" = list-status ]", source)
        syntax = subprocess.run(["/bin/bash", "-n", str(helper)], capture_output=True)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        # El ayudante instalado en /Library y las VPN reales no deben influir:
        # se consulta un ayudante falso sin túneles a través de un sudo falso.
        fake_helper = Path(self.tmp.name) / "engine" / f"helper-{os.getuid()}"
        fake_helper.parent.mkdir()
        fake_helper.write_text("#!/bin/bash\nexit 0\n")
        fake_helper.chmod(0o700)
        ps = Path(self.tmp.name) / "ps-inactivo"
        ps.write_text("#!/bin/bash\necho /sbin/launchd\n")
        ps.chmod(0o700)
        control = self.write_control({
            'HELPER="${ENGINE_DIR}/helper-$(id -u)"': f'HELPER={shlex.quote(str(fake_helper))}',
            'PS_TOOL=/bin/ps': f'PS_TOOL={shlex.quote(str(ps))}',
        })
        bin_dir = Path(self.tmp.name) / "bin"
        bin_dir.mkdir()
        sudo_log = Path(self.tmp.name) / "sudo.log"
        sudo = bin_dir / "sudo"
        sudo.write_text("#!/bin/bash\n[ \"$1\" = -n ] && shift\n"
                        f"printf '%s\\n' \"$*\" >> {shlex.quote(str(sudo_log))}\n"
                        f"case \"$1\" in {shlex.quote(self.tmp.name)}/*) exec \"$@\" ;; esac\n"
                        "exit 1\n")
        sudo.chmod(0o700)
        env = dict(self.env, PATH=f"{bin_dir}:{os.environ['PATH']}")
        staged = subprocess.run([str(control), "install-helper", "--dry-run"], env=env,
                                text=True, capture_output=True)
        self.assertEqual(staged.returncode, 0, staged.stderr)
        self.assertIn(f"{fake_helper} __all__ list-status", sudo_log.read_text())
        installer = Path(staged.stdout.strip())
        self.addCleanup(lambda: __import__("shutil").rmtree(installer.parent, ignore_errors=True))
        self.assertEqual(subprocess.run(["/bin/bash", "-n", str(installer)]).returncode, 0)
        installer_source = installer.read_text()
        self.assertIn("/Library/PrivilegedHelperTools/Nuvex", installer_source)
        self.assertIn('"$ROOT_STAGE/helper"', installer_source)
        self.assertIn("HELPER_ONLY='false'", installer_source)
        self.assertIn('NEW_HELPER=$(/usr/bin/mktemp "$TARGET/.helper.XXXXXX")', installer_source)

    def test_installer_cleans_stage_after_success(self):
        if not (ROOT / "Nuvex" / "Nuvex.app").exists():
            self.skipTest("Build Nuvex before running installer test")
        self.run_config("set", "sicert", "username", "test.sicert")
        self.run_config("set", "prepa", "username", "test.prepa")
        control = self.write_control({
            'ENGINE_DIR="/Library/PrivilegedHelperTools/Nuvex"':
                f'ENGINE_DIR={shlex.quote(str(Path(self.tmp.name) / "engine"))}',
            # Simula una autorización exitosa sin instalar nada como root.
            '/usr/bin/osascript "$INSTALLER_SCRIPT" "$temp/install.sh" "$installer_digest"': 'true',
            'helper_is_current || die "el ayudante no quedó instalado correctamente"':
                'true # La copia privilegiada se omite en esta prueba.',
        })
        env = dict(self.env, TMPDIR=self.tmp.name)
        result = subprocess.run([str(control), "install-helper"], env=env,
                                text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Ayudante instalado", result.stdout)
        self.assertFalse(list(Path(self.tmp.name).glob("nuvex-install.*")))

    def test_active_tunnel_blocks_connection_changes_but_allows_unchanged_save(self):
        engine_dir = Path(self.tmp.name) / "engine"
        control = self.write_control({
            'ENGINE_DIR="/Library/PrivilegedHelperTools/Nuvex"':
                f'ENGINE_DIR={shlex.quote(str(engine_dir))}',
        })

        engine_dir.mkdir()
        helper = engine_dir / f"helper-{os.getuid()}"
        helper.write_text("#!/bin/bash\n"
                          "[ \"$1\" = __all__ ] && [ \"$2\" = list-status ] && echo 'prepa 123'\n")
        helper.chmod(0o700)
        bin_dir = Path(self.tmp.name) / "bin"
        bin_dir.mkdir()
        sudo = bin_dir / "sudo"
        sudo.write_text("#!/bin/bash\n[ \"$1\" = -n ] && shift\n\"$@\"\n")
        sudo.chmod(0o700)
        env = dict(self.env, PATH=f"{bin_dir}:{os.environ['PATH']}")
        profiles = json.loads(self.run_config("list"))
        changed = [dict(profile) for profile in profiles]
        changed[0]["name"] = "Nombre nuevo"

        rejected = subprocess.run([str(control), "config", "set-all", json.dumps(changed)],
                                  env=env, text=True, capture_output=True)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn("desconecta la VPN activa", rejected.stderr)
        self.assertEqual(json.loads(self.run_config("list")), profiles)
        rejected_field = subprocess.run([str(control), "config", "set", "sicert", "name", "Otro"],
                                        env=env, text=True, capture_output=True)
        self.assertNotEqual(rejected_field.returncode, 0)

        unchanged = subprocess.run([str(control), "config", "set-all", json.dumps(profiles)],
                                   env=env, text=True, capture_output=True)
        self.assertEqual(unchanged.returncode, 0, unchanged.stderr)

    def control_with_fake_helper(self, helper_body=None, sudo_body='[ "$1" = -n ] && shift\n"$@"\n',
                                 extra=None):
        """nuvexctl con un ayudante y un sudo falsos; sin helper_body no hay ayudante."""
        engine_dir = Path(self.tmp.name) / "engine"
        control = self.write_control({
            'ENGINE_DIR="/Library/PrivilegedHelperTools/Nuvex"':
                f'ENGINE_DIR={shlex.quote(str(engine_dir))}',
            **(extra or {}),
        })
        engine_dir.mkdir(exist_ok=True)
        if helper_body is not None:
            helper = engine_dir / f"helper-{os.getuid()}"
            helper.write_text("#!/bin/bash\n" + helper_body)
            helper.chmod(0o700)
        bin_dir = Path(self.tmp.name) / "bin"
        bin_dir.mkdir(exist_ok=True)
        sudo = bin_dir / "sudo"
        sudo.write_text("#!/bin/bash\n" + sudo_body)
        sudo.chmod(0o700)
        env = dict(self.env, PATH=f"{bin_dir}:{os.environ['PATH']}")
        return control, env

    def test_list_distinguishes_first_use_valid_and_failed_queries(self):
        # Primer uso: sin ayudante no puede existir un túnel de Nuvex.
        control, env = self.control_with_fake_helper()
        first = subprocess.run([str(control), "list"], env=env, text=True, capture_output=True)
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual([(p["connected"], p["helperReady"]) for p in json.loads(first.stdout)],
                         [(False, False), (False, False)])

        # Consulta válida con un túnel y otra sin túneles.
        control, env = self.control_with_fake_helper(
            "[ \"$1\" = __all__ ] && [ \"$2\" = list-status ] && echo 'prepa 123'\nexit 0\n")
        valid = subprocess.run([str(control), "list"], env=env, text=True, capture_output=True)
        self.assertEqual(valid.returncode, 0, valid.stderr)
        by_id = {p["id"]: p for p in json.loads(valid.stdout)}
        self.assertTrue(by_id["prepa"]["connected"])
        self.assertEqual(by_id["prepa"]["pid"], 123)
        self.assertFalse(by_id["sicert"]["connected"])

        control, env = self.control_with_fake_helper("exit 0\n")
        empty = subprocess.run([str(control), "list"], env=env, text=True, capture_output=True)
        self.assertEqual(empty.returncode, 0, empty.stderr)
        self.assertFalse(any(p["connected"] for p in json.loads(empty.stdout)))

        # Consulta fallida: sudo rechaza la regla o el ayudante falla. No debe
        # parecer una lista válida sin túneles.
        for helper, sudo in [
            ("echo 'prepa 123'\n", "exit 1\n"),
            ("exit 2\n", '[ "$1" = -n ] && shift\n"$@"\n'),
        ]:
            control, env = self.control_with_fake_helper(helper, sudo)
            failed = subprocess.run([str(control), "list"], env=env, text=True, capture_output=True)
            self.assertEqual(failed.returncode, 4, failed.stderr)
            self.assertEqual(failed.stdout, "")
            self.assertIn("NUVEX_STATUS_UNAVAILABLE", failed.stderr)

    def test_failed_helper_query_blocks_connection_changes(self):
        control, env = self.control_with_fake_helper("echo 'prepa 123'\n", "exit 1\n")
        profiles = json.loads(self.run_config("list"))
        changed = [dict(profile) for profile in profiles]
        changed[0]["name"] = "Nombre nuevo"
        rejected = subprocess.run([str(control), "config", "set-all", json.dumps(changed)],
                                  env=env, text=True, capture_output=True)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn("NUVEX_STATUS_UNAVAILABLE", rejected.stderr)
        self.assertIn("no se pudo comprobar si hay una VPN activa", rejected.stderr)
        self.assertEqual(json.loads(self.run_config("list")), profiles)
        deleted = subprocess.run([str(control), "config", "delete", "sicert"],
                                 env=env, text=True, capture_output=True)
        self.assertNotEqual(deleted.returncode, 0)
        self.assertEqual(json.loads(self.run_config("list")), profiles)
        # Guardar sin cambios no necesita consultar el ayudante.
        unchanged = subprocess.run([str(control), "config", "set-all", json.dumps(profiles)],
                                   env=env, text=True, capture_output=True)
        self.assertEqual(unchanged.returncode, 0, unchanged.stderr)

    def test_install_helper_does_not_skip_a_helper_that_sudo_rejects(self):
        source = CONTROL.read_text()
        self.assertIn("if helper_is_current && query_tunnels >/dev/null; then", source)
        self.assertIn('query_tunnels >/dev/null || die "el ayudante quedó instalado', source)

    def test_helper_requests_otp_after_password(self):
        app_engine = ROOT / "Nuvex" / "Nuvex.app" / "Contents" / "Resources" / "openfortivpn"
        if not app_engine.exists():
            self.skipTest("Build Nuvex before running helper test")
        self.run_config("set", "sicert", "username", "test.sicert")
        self.run_config("set", "prepa", "username", "test.prepa")
        helper_path = Path(self.tmp.name) / "generated-helper"
        result = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper_path)],
                                env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        fake = self.motor_compilado("fake-engine",
            '  if (!fgets(linea, sizeof linea, stdin)) return 1;\n'
            '  puts("NUVEX_OTP_REQUIRED"); fflush(stdout);\n'
            '  if (!fgets(linea, sizeof linea, stdin)) return 1;\n'
            '  puts("Tunnel is up and running."); fflush(stdout); sleep(1); return 0;')
        source = helper_path.read_text().replace(
            "ENGINE='/Library/PrivilegedHelperTools/Nuvex/openfortivpn'", f"ENGINE='{fake}'"
        ).replace(
            'STATE="/var/run/nuvex/$(id -u "${SUDO_USER:-root}")/${PROFILE}"',
            f'STATE="{self.tmp.name}/state/${{PROFILE}}"'
        )
        helper_path.write_text(source)
        env = dict(self.env, SUDO_USER=getpass.getuser())
        process = subprocess.Popen([str(helper_path), "prepa", "start"],
                                   stdin=subprocess.PIPE, stderr=subprocess.PIPE,
                                   stdout=subprocess.PIPE, text=True, env=env)
        process.stdin.write("test-password\n")
        process.stdin.flush()
        selector = selectors.DefaultSelector()
        selector.register(process.stderr, selectors.EVENT_READ)
        self.assertTrue(selector.select(5), "no se solicitó el código")
        self.assertEqual(process.stderr.readline().strip(), "NUVEX_OTP_REQUIRED")
        process.stdin.write("123456\n")
        process.stdin.close()
        self.assertEqual(process.wait(timeout=5), 0)
        process.stdout.close()
        process.stderr.close()
        selector.close()
        time.sleep(1.1)  # El motor simulado termina antes de borrar el directorio temporal.

    def test_failed_engine_does_not_leave_app_waiting_for_otp(self):
        if not (ROOT / "Nuvex" / "Nuvex.app").exists():
            self.skipTest("Build Nuvex before running helper test")
        self.run_config("set", "sicert", "username", "test.sicert")
        self.run_config("set", "prepa", "username", "test.prepa")
        helper = Path(self.tmp.name) / "helper"
        generated = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)], env=self.env,
                                   text=True, capture_output=True)
        self.assertEqual(generated.returncode, 0, generated.stderr)
        engine = Path(self.tmp.name) / "fake-engine"
        engine.write_text("#!/bin/bash\nprintf 'simulated VPN failure\\n' >&2\nexit 7\n")
        engine.chmod(0o700)
        source = helper.read_text().replace(
            "ENGINE='/Library/PrivilegedHelperTools/Nuvex/openfortivpn'",
            f"ENGINE={shlex.quote(str(engine))}"
        ).replace(
            'STATE="/var/run/nuvex/$(id -u "${SUDO_USER:-root}")/${PROFILE}"',
            f'STATE={shlex.quote(self.tmp.name)}/state/${{PROFILE}}'
        )
        helper.write_text(source)
        env = dict(self.bridge_env(), SUDO_USER=getpass.getuser())
        process = subprocess.Popen([str(CONFIG), "connect", str(helper), "sicert", "app"],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True, env=env)
        try:
            process.stdin.write("test-password\n")
            process.stdin.flush()
            self.assertNotEqual(process.wait(timeout=8), 0)
            self.assertIn("simulated VPN failure", process.stderr.read())
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            process.stdin.close()
            process.stdout.close()
            process.stderr.close()

    def test_generated_helper_allows_two_active_tunnels(self):
        self.run_config("set", "sicert", "username", "test.sicert")
        self.run_config("set", "prepa", "username", "test.prepa")
        helper = Path(self.tmp.name) / "helper"
        generated = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)], env=self.env,
                                   text=True, capture_output=True)
        self.assertEqual(generated.returncode, 0, generated.stderr)
        engine = self.motor_compilado("fake-engine",
            '  fgets(linea, sizeof linea, stdin);\n'
            '  puts("Tunnel is up and running."); fflush(stdout); sleep(10); return 0;')
        source = helper.read_text().replace(
            "ENGINE='/Library/PrivilegedHelperTools/Nuvex/openfortivpn'",
            f"ENGINE={shlex.quote(str(engine))}"
        ).replace(
            'STATE="/var/run/nuvex/$(id -u "${SUDO_USER:-root}")/${PROFILE}"',
            f'STATE={shlex.quote(self.tmp.name)}/state/${{PROFILE}}'
        )
        helper.write_text(source)
        env = dict(self.env, SUDO_USER=getpass.getuser())
        try:
            for profile in ("prepa", "sicert"):
                started = subprocess.run([str(helper), profile, "start"], input="secret\n",
                                         env=env, text=True, capture_output=True, timeout=5)
                self.assertEqual(started.returncode, 0, started.stderr)
            for profile in ("prepa", "sicert"):
                pid = int((Path(self.tmp.name) / "state" / profile / "openfortivpn.pid").read_text())
                os.kill(pid, 0)
        finally:
            for pidfile in Path(self.tmp.name).glob("state/*/openfortivpn.pid"):
                try:
                    os.kill(int(pidfile.read_text()), 15)
                except (OSError, ValueError):
                    pass

    def bridge_env(self, sudo='[ "$1" = -n ] || exit 97\nshift\nexec "$@"\n'):
        """Entorno del puente con un sudo falso que solo ejecuta el ayudante."""
        path = Path(self.tmp.name) / "sudo-puente"
        path.write_text("#!/bin/bash\n" + sudo)
        path.chmod(0o700)
        return dict(self.env, NUVEX_SUDO_PRUEBAS=str(path))

    def fake_helper(self, body, name="fake-helper"):
        helper = Path(self.tmp.name) / name
        helper.write_text("#!/bin/bash\n" + body)
        helper.chmod(0o755)
        return helper

    def bridge(self, helper, mode="app", source="secret\n", env=None, extra=()):
        return subprocess.run([str(CONFIG), "connect", str(helper), "prepa", mode, *extra], input=source,
                              env=env or self.bridge_env(), text=True, capture_output=True, timeout=10)

    def test_otp_is_requested_only_when_server_challenges(self):
        quiet = self.bridge(self.fake_helper('IFS= read -r password\n[ "$password" = secret ]\n'))
        self.assertEqual(quiet.returncode, 0, quiet.stderr)
        self.assertNotIn("NUVEX_OTP_REQUIRED", quiet.stderr)

        # Contraseña y código llegan por la entrada; la salida normal no se reenvía.
        challenge = self.fake_helper("IFS= read -r password\n"
                                     "printf 'NUVEX_OTP_REQUIRED\\n' >&2\n"
                                     "IFS= read -r token\necho salida-del-ayudante\n"
                                     'case "$*" in *secret*|*123456*) exit 8 ;; esac\n'
                                     '[ "$password" = secret ] && [ "$token" = 123456 ]\n')
        asked = self.bridge(challenge, source="secret\n123456\n")
        self.assertEqual(asked.returncode, 0, asked.stderr)
        self.assertEqual(asked.stderr.count("NUVEX_OTP_REQUIRED"), 1)
        self.assertEqual(asked.stdout, "")

    def test_bridge_does_not_wait_for_a_code_once_the_helper_ends(self):
        """El servidor puede cerrar mientras la persona busca el código."""
        helper = self.fake_helper("IFS= read -r password\nprintf 'NUVEX_OTP_REQUIRED\\n' >&2\n"
                                  "printf 'Sesión cerrada por el servidor' >&2\nexit 9\n")
        process = subprocess.Popen([str(CONFIG), "connect", str(helper), "prepa", "app"], env=self.bridge_env(),
                                   stdin=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            process.stdin.write("secret\n")
            process.stdin.flush()  # La entrada sigue abierta: aún no hay código.
            self.assertEqual(process.wait(timeout=8), 9)
            self.assertIn("Sesión cerrada por el servidor", process.stderr.read())
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            process.stdin.close()
            process.stderr.close()

    def test_terminal_mode_asks_for_the_code_without_showing_it(self):
        helper = self.fake_helper("IFS= read -r password\nprintf 'NUVEX_OTP_REQUIRED\\n' >&2\nIFS= read -r token\n"
                                  '[ "$password" = secret ] && [ "$token" = 123456 ] && echo CORRECTO >&2\n')
        env = self.bridge_env()
        order = f"printf 'secret\\n' | {shlex.quote(str(CONFIG))} connect {shlex.quote(str(helper))} prepa terminal"
        pid, terminal = pty.fork()
        if pid == 0:
            os.execve("/bin/sh", ["/bin/sh", "-c", order], env)
        screen, sent, limit = b"", False, time.monotonic() + 10
        try:
            with selectors.DefaultSelector() as ready:
                ready.register(terminal, selectors.EVENT_READ)
                while time.monotonic() < limit:
                    if not ready.select(timeout=0.5):
                        continue
                    try:
                        block = os.read(terminal, 1024)
                    except OSError:
                        break
                    if not block:
                        break
                    screen += block
                    if not sent and "Código solicitado por la VPN: ".encode() in screen:
                        os.write(terminal, b"123456\n")
                        sent = True
        finally:
            os.close(terminal)
            os.waitpid(pid, 0)
        self.assertTrue(sent, screen)
        self.assertIn(b"CORRECTO", screen)
        self.assertNotIn(b"123456", screen)

    def test_terminal_connect_refuses_stale_keychain_copy_once_the_store_exists(self):
        """Con el almacén cifrado, la copia del Llavero de 3.x puede estar
        desfasada: conectar con ella podría bloquear la cuenta."""
        control = self.write_control({"helper_is_current() {": "helper_is_current() { return 0; }\nhelper_is_current_original() {"})
        (Path(self.tmp.name) / "nuvex" / "secretos.json").write_text('{"formato":1,"elementos":[],"retirados":[]}')
        result = subprocess.run([str(control), "connect", "prepa"], env=self.env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("nuvex conectar", result.stderr)

    def test_connect_tool_forwards_the_attempt_id_to_the_helper(self):
        """El identificador del intento llega al ayudante para poder cancelarlo."""
        env = self.bridge_env('printf "%s|" "$@" >&2\n')
        self.assertEqual(self.bridge("/ayudante", extra=["intento-a-0001"], env=env).stderr,
                         "-n|/ayudante|prepa|start|intento-a-0001|")
        self.assertEqual(self.bridge("/ayudante", mode="terminal", env=env).stderr, "-n|/ayudante|prepa|start|")
        self.assertEqual(self.bridge("/ayudante", mode="otro", env=env).returncode, 2)
        malo = subprocess.run([str(self.write_control()), "stop", "prepa", "--intento", "../x"],
                              env=self.env, text=True, capture_output=True)
        self.assertNotEqual(malo.returncode, 0)

    def test_connection_failure_returns_without_waiting_for_optional_code(self):
        rejected = self.fake_helper("IFS= read -r password\n"
                                    'for i in {1..16}; do echo "detalle $i" >&2; done\n'
                                    "echo 'No se pudo iniciar el túnel' >&2\nexit 7\n")
        # La línea que sigue a la contraseña no se lee: el servidor no pidió código.
        reader, writer = os.pipe()
        os.write(writer, b"secret\nresto\n")
        os.close(writer)
        try:
            result = subprocess.run([str(CONFIG), "connect", str(rejected), "prepa", "app"], stdin=reader,
                                    env=self.bridge_env(), text=True, capture_output=True, timeout=10)
            self.assertEqual(os.read(reader, 64), b"resto\n", "se leyó un código sin desafío del servidor")
        finally:
            os.close(reader)
        self.assertEqual(result.returncode, 7)
        self.assertIn("detalle 16", result.stderr)
        self.assertIn("No se pudo iniciar el túnel", result.stderr)

    def test_connection_reports_missing_or_early_exiting_helper(self):
        missing = self.bridge("/ayudante", env=dict(self.env, NUVEX_SUDO_PRUEBAS="/no-existe/sudo"))
        self.assertEqual(missing.returncode, 5)
        self.assertIn("No se pudo iniciar el ayudante", missing.stderr)
        empty = self.bridge("/ayudante", source="")
        self.assertEqual(empty.returncode, 3)
        self.assertIn("Falta la contraseña", empty.stderr)
        # Rechaza el inicio con la entrada ya cerrada, antes de leer la contraseña.
        early = self.fake_helper("exec 0<&-\necho 'El ayudante rechazó el inicio.' >&2\nexit 7\n")
        for _ in range(20):
            result = self.bridge(early)
            self.assertEqual(result.returncode, 7)
            self.assertIn("El ayudante rechazó el inicio.", result.stderr)

    def test_fingerprint_matches_the_one_written_in_installed_helpers(self):
        """La huella se calculaba con json.dumps: si cambiara, macOS pediría
        reinstalar el ayudante a quien no ha tocado sus conexiones."""
        profiles = json.loads(self.run_config("list"))
        for name in ("Oficina «Ñandú» 🏢", 'a"b\\c/d', "e\u0301\u2028~\u00a0<&>"):
            profiles[0].update(name=name, realm="grupo/á", username="persona ñ", manageDNS=False)
            self.run_config("set-all", json.dumps(profiles))
            canonical = json.dumps({"version": 2, "profiles": profiles}, sort_keys=True, separators=(",", ":"))
            self.assertEqual(self.run_config("fingerprint").strip(), hashlib.sha256(canonical.encode()).hexdigest())

    def test_saved_file_is_private_and_readable_whatever_the_umask(self):
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        for umask in (0o000, 0o400, 0o777):
            result = subprocess.run(["/bin/bash", "-c", f'umask {umask:o}; "$0" set sicert name Otra', str(CONFIG)],
                                    env=self.env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(self.run_config("get", "sicert", "name"), "Otra\n")

    def test_unreadable_configuration_is_never_replaced(self):
        path = Path(self.tmp.name) / "nuvex" / "profiles.json"
        profiles = json.loads(self.run_config("list"))
        for content in ("", "{", '{"version":3,"profiles":[]}', '{"version":2}', '{"version":2,"profiles":[],"x":1}'):
            path.write_text(content)
            self.run_config("list", expected=1)
            self.run_config("set-all", json.dumps(profiles), expected=1)
            self.assertEqual(path.read_text(), content)
        path.write_text('{"version":3,"profiles":[]}')
        future = subprocess.run([str(CONFIG), "list"], env=self.env, text=True, capture_output=True)
        # VPNModel+Configuracion.swift reconoce este texto.
        self.assertIn("versión de configuración no compatible", future.stderr)

    def test_works_without_apple_developer_tools(self):
        """/usr/bin/python3 y los compiladores son lanzadores de Xcode: en una
        Mac sin esas herramientas fallan y Nuvex no podría conectar."""
        control, env = self.control_with_fake_helper()
        env = dict(env, DEVELOPER_DIR="/no/existe")
        shim = subprocess.run(["/usr/bin/python3", "-c", ""], env=env, capture_output=True)
        self.assertNotEqual(shim.returncode, 0, "la simulación ya no oculta las herramientas de desarrollo")
        helper = Path(self.tmp.name) / "helper"
        for args in (["list"], ["config", "set", "sicert", "name", "Otra"], ["gen-helper", str(helper)]):
            result = subprocess.run([str(control), *args], env=env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, f"{args}: {result.stderr}")
        code = "\n".join(line for line in CONTROL.read_text().splitlines() if not line.lstrip().startswith("#"))
        self.assertNotIn("python", code)

    def test_status_is_json_without_privileged_install(self):
        # Ruta temporal sin ayudante: el ayudante instalado en esta Mac no influye.
        control, env = self.control_with_fake_helper()
        result = subprocess.run([str(control), "list"], env=env,
                                text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        profiles = json.loads(result.stdout)
        self.assertEqual(len(profiles), 2)
        self.assertFalse(any(p["helperReady"] for p in profiles))

    def test_installed_helper_that_does_not_respond_is_not_first_use(self):
        control, env = self.control_with_fake_helper("exit 0\n", "exit 1\n")
        result = subprocess.run([str(control), "list"], env=env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 4, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertIn("NUVEX_STATUS_UNAVAILABLE", result.stderr)

    def prepare_helper(self, helper_body, sudo_body, components_current, processes):
        """install-helper --dry-run con sustitutos: nunca ejecuta el instalador.
        `processes`: lista de procesos que devuelve el ps falso, o None si falla."""
        ps = Path(self.tmp.name) / "ps-falso"
        ps.write_text("#!/bin/bash\n" + ("exit 1\n" if processes is None
                                          else "printf '%s\\n' " + " ".join(shlex.quote(p) for p in processes) + "\n"))
        ps.chmod(0o700)
        extra = {
            "PS_TOOL=/bin/ps": f"PS_TOOL={shlex.quote(str(ps))}",
            'helper_components_current() {\n  [ -x "$HELPER" ] || return 1':
                'helper_components_current() {\n  [ -x "$HELPER" ] || return 1\n  '
                + ("return 0" if components_current else "return 1"),
        }
        control, env = self.control_with_fake_helper(helper_body, sudo_body, extra)
        env = dict(env, TMPDIR=self.tmp.name)
        result = subprocess.run([str(control), "install-helper", "--dry-run"], env=env,
                                text=True, capture_output=True)
        installer = None
        if result.returncode == 0:
            installer = Path(result.stdout.strip()).read_text()
        return result, installer

    def test_helper_repair_never_replaces_engine_without_confirmed_status(self):
        refuses = '[ "$1" = -n ] && exit 1\n'
        # Primer uso: sin ayudante no puede haber túneles; instalación completa.
        result, installer = self.prepare_helper(None, refuses, False, [])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='false'", installer)
        # Lista válida vacía y ningún motor en marcha: instalación completa.
        allows = '[ "$1" = -n ] && shift\n"$@"\n'
        result, installer = self.prepare_helper("exit 0\n", allows, False, ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='false'", installer)
        # Lista válida vacía con un intento arrancando o esperando el código:
        # list-status aún no lo cuenta, pero el motor está en uso.
        starting = ["/sbin/launchd", f"/Library/PrivilegedHelperTools/Nuvex/openfortivpn"]
        result, installer = self.prepare_helper("exit 0\n", allows, False, starting)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("conectándose o esperando el código", result.stderr)
        self.assertNotIn("NUVEX_STATUS_UNAVAILABLE", result.stderr)
        self.assertIsNone(installer)
        # El mismo intento con los componentes al día: solo ayudante y autorización.
        result, installer = self.prepare_helper("exit 0\n", allows, True, starting)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='true'", installer)
        # Lista válida vacía, pero los procesos no se pueden leer: se detiene.
        result, installer = self.prepare_helper("exit 0\n", allows, False, None)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no se pudo comprobar si hay una VPN activa", result.stderr)
        self.assertIsNone(installer)
        # Túnel activo con componentes al día: solo ayudante y autorización.
        active = "echo 'prepa 123'\n"
        result, installer = self.prepare_helper(active, '[ "$1" = -n ] && shift\n"$@"\n', True, [])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='true'", installer)
        # Túnel activo y componentes distintos: no se reemplaza nada.
        result, installer = self.prepare_helper(active, '[ "$1" = -n ] && shift\n"$@"\n', False, [])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("desconecta las VPN activas", result.stderr)
        self.assertIsNone(installer)
        # Consulta fallida con componentes al día: solo se repone la autorización.
        result, installer = self.prepare_helper("exit 0\n", refuses, True, ["/usr/bin/openfortivpn"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='true'", installer)
        helper_only = installer.split('if [ "$HELPER_ONLY" = true ]; then', 1)[1]
        self.assertIn("write_rule", helper_only.split("exit 0", 1)[0])
        self.assertNotIn('"$TARGET/openfortivpn"', helper_only.split("exit 0", 1)[0])
        # Consulta fallida, componentes distintos y un motor en marcha: se detiene.
        result, installer = self.prepare_helper("exit 0\n", refuses, False,
                                                ["/sbin/launchd", "/Library/PrivilegedHelperTools/Nuvex/openfortivpn"])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("NUVEX_STATUS_UNAVAILABLE", result.stderr)
        self.assertIn("desconéctala o reinicia la Mac", result.stderr)
        self.assertIsNone(installer)
        # Lista larga con el motor al principio: grep termina antes de leerla
        # entera y aun así debe detectarse el motor.
        largo = ["/usr/local/bin/openfortivpn"] + [f"/usr/libexec/proceso-{n}" for n in range(6000)]
        result, installer = self.prepare_helper("exit 0\n", refuses, False, largo)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("desconéctala o reinicia la Mac", result.stderr)
        self.assertIsNone(installer)
        # Consulta fallida y tampoco se pueden leer los procesos: se detiene.
        result, installer = self.prepare_helper("exit 0\n", refuses, False, None)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no se pudo comprobar si hay una VPN activa", result.stderr)
        self.assertIsNone(installer)
        # Consulta fallida, pero sin ningún motor en marcha: la reparación completa es segura.
        result, installer = self.prepare_helper("exit 0\n", refuses, False, ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='false'", installer)

    @staticmethod
    def rule_content(account, uid, target):
        return f"{account} ALL=(root) NOPASSWD: {target}/helper-{uid}\n"

    @staticmethod
    def write_identities(path, extra=()):
        """`id` ficticio: `-u cuenta` da el uid y `-un uid` la cuenta. Lo que
        no aparece falla igual que una cuenta eliminada o un directorio que no
        responde."""
        accounts = [("persona", 501), ("otra", 502), ("juan.perez", 504), ("ana.luz", 505),
                    ("reasignada.muestra", 509), *extra]
        by_name = "".join(f"{a}) echo {u} ;;\n" for a, u in accounts)
        by_uid = "".join(f"{u}) echo {a} ;;\n" for a, u in accounts)
        path.write_text(
            '#!/bin/bash\ncase "$1" in\n'
            f'-u) case "$2" in\n{by_name}*) exit 1 ;;\nesac ;;\n'
            f'-un) case "$2" in\n{by_uid}*) exit 1 ;;\nesac ;;\n'
            '*) exit 1 ;;\nesac\n')
        path.chmod(0o700)

    def privileged_fixture(self):
        base = Path(tempfile.mkdtemp(dir=self.tmp.name))
        sudoers, target = base / "sudoers.d", base / "engine"
        sudoers.mkdir()
        identities = base / "id-ficticio"
        self.write_identities(identities)
        for account, uid in (("persona", 501), ("otra", 502)):
            rule = sudoers / f"nuvex-{account}"
            rule.write_text(self.rule_content(account, uid, target))
            rule.chmod(0o440)
        custom = sudoers / "nuvex-personalizada"
        custom.write_text("# Regla ajena al instalador\n")
        custom.chmod(0o440)
        return base

    def privileged_script(self, base, installer, processes, body, *, name="check", repair_only=False):
        """Reutiliza el bloqueo, las reglas y la comprobación de producción.
        Simula las escrituras privilegiadas conservando su orden."""
        sudoers, target = base / "sudoers.d", base / "engine"
        root_stage = base / f"root-stage-{name}"
        root_stage.mkdir()
        ps = base / f"ps-{name}"
        commands = None if processes is None else [
            line.replace("/Library/PrivilegedHelperTools/Nuvex", str(target)) for line in processes
        ]
        ps.write_text("#!/bin/bash\n" + ("exit 1\n" if processes is None else
                      "printf '%s\\n' " + " ".join(shlex.quote(p) for p in commands) + "\n"))
        ps.chmod(0o700)

        lock = installer.split("# --- bloqueo de instalación ---", 1)[1].split("# --- fin del bloqueo de instalación ---", 1)[0]
        rules = installer.split("# --- reglas de Nuvex ---", 1)[1].split("# --- fin de las reglas de Nuvex ---", 1)[0]
        check = installer.split("# --- comprobación privilegiada ---", 1)[1].split("# --- fin de la comprobación privilegiada ---", 1)[0]
        check = check.replace('/usr/bin/install -d -o root -g wheel -m 755 "$TARGET"',
                              '/bin/mkdir -p -m 755 "$TARGET"')
        script = base / f"{name}.sh"
        script.write_text(
            "set -euo pipefail\n"
            f"TARGET={shlex.quote(str(target))}\nSUDOERS_DIR={shlex.quote(str(sudoers))}\n"
            f"PS_TOOL={shlex.quote(str(ps))}\nROOT_STAGE={shlex.quote(str(root_stage))}\n"
            f"INSTALL_LOCK={shlex.quote(str(base / 'install.lock'))}\n"
            f"ID_TOOL={shlex.quote(str(base / 'id-ficticio'))}\n"
            + lock + rules + ("" if repair_only else check) + body)
        return script

    def run_privileged_check(self, installer, processes, new_rule=False):
        base = self.privileged_fixture()
        stage = base / "stage"
        stage.mkdir()
        script = self.privileged_script(base, installer, processes,
            '[ ! -e "$SUDOERS_DIR/nuvex-persona" ] && [ ! -e "$SUDOERS_DIR/nuvex-otra" ] && echo REGLAS_APARTADAS\n'
            + (self.simulate_new_rule() if new_rule else ""))
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True)
        return result, base / "sudoers.d", stage

    @staticmethod
    def simulate_new_rule():
        return 'USERNAME=persona\nHELPER="$TARGET/helper-501"\nwrite_rule\n'

    def assert_rules(self, sudoers, migrated=False):
        target = sudoers.parent / "engine"
        persona = "nuvex-501" if migrated else "nuvex-persona"
        self.assertEqual(sorted(p.name for p in sudoers.iterdir()), sorted(["nuvex-otra", persona, "nuvex-personalizada"]))
        self.assertEqual((sudoers / persona).read_text(), self.rule_content("persona", 501, target))
        self.assertEqual((sudoers / "nuvex-otra").read_text(), self.rule_content("otra", 502, target))
        self.assertEqual((sudoers / "nuvex-personalizada").read_text(), "# Regla ajena al instalador\n")

    def test_privileged_check_stops_attempt_started_after_first_check(self):
        # La primera comprobación no ve motores y genera la instalación completa.
        result, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False,
                                                ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='false'", installer)
        self.assertIn("SUDOERS_DIR=/etc/sudoers.d\nPS_TOOL=/bin/ps\n", installer)
        syntax = subprocess.run(["/bin/bash", "-n"], input=installer, text=True, capture_output=True)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        busy = [
            # Un arranque de esta cuenta, de otra cuenta (el motor es compartido)
            # o el propio motor, iniciados después de la primera comprobación.
            "/bin/bash /Library/PrivilegedHelperTools/Nuvex/helper-501 prepa start",
            "sudo -n /Library/PrivilegedHelperTools/Nuvex/helper-502 oficina start",
            "/Library/PrivilegedHelperTools/Nuvex/openfortivpn -c /var/run/nuvex/prepa.conf",
        ]
        for process in busy:
            check, sudoers, stage = self.run_privileged_check(installer, ["/sbin/launchd", process])
            self.assertNotEqual(check.returncode, 0)
            self.assertIn("NUVEX_MOTOR_EN_USO", check.stderr)
            self.assertNotIn("REGLAS_APARTADAS", check.stdout)
            self.assert_rules(sudoers)
            self.assertFalse(any(stage.iterdir()), "root no escribe en la carpeta de la cuenta")
        # Sin procesos legibles tampoco se reemplaza.
        check, sudoers, stage = self.run_privileged_check(installer, None)
        self.assertNotEqual(check.returncode, 0)
        self.assertIn("NUVEX_ESTADO_SIN_COMPROBAR", check.stderr)
        self.assert_rules(sudoers)
        self.assertFalse(any(stage.iterdir()))
        # Ausencia confirmada (una consulta de estado no es un arranque): las
        # reglas de todas las cuentas quedan apartadas durante el reemplazo y
        # vuelven al salir si no se llegó a escribir la nueva.
        idle = ["/sbin/launchd", "/usr/bin/openfortivpn-otro",
                "/bin/bash /Library/PrivilegedHelperTools/Nuvex/helper-502 __all__ list-status"]
        check, sudoers, stage = self.run_privileged_check(installer, idle)
        self.assertEqual(check.returncode, 0, check.stderr)
        self.assertIn("REGLAS_APARTADAS", check.stdout)
        self.assert_rules(sudoers)
        # Con la regla nueva escrita, se conserva esa y vuelve la de la otra cuenta.
        check, sudoers, _ = self.run_privileged_check(installer, idle, new_rule=True)
        self.assertEqual(check.returncode, 0, check.stderr)
        self.assert_rules(sudoers, migrated=True)
        # La parte que solo repone el ayudante no incluye esta comprobación.
        helper_only = installer.split('if [ "$HELPER_ONLY" = true ]; then', 1)[1].split("exit 0", 1)[0]
        self.assertNotIn("comprobación privilegiada", helper_only)

    def test_privileged_repairs_are_exclusive_and_restore_other_accounts_after_interruption(self):
        result, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False,
                                                ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        base = self.privileged_fixture()
        sudoers, target = base / "sudoers.d", base / "engine"
        first_script = self.privileged_script(base, installer, ["/sbin/launchd"],
            'RESTORE_ON_EXIT=false\nprintf "PAUSADO\\n"\nread -r continuar\n', name="primero")
        with subprocess.Popen(["/bin/bash", str(first_script)], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as first:
            try:
                with selectors.DefaultSelector() as ready:
                    ready.register(first.stdout, selectors.EVENT_READ)
                    self.assertTrue(ready.select(timeout=5), "el instalador no llegó a pausar las reglas")
                self.assertEqual(first.stdout.readline(), "PAUSADO\n")
                self.assertTrue((target / ".instalacion-pendiente").exists())
                self.assertFalse((sudoers / "nuvex-otra").exists())
                self.assertTrue((sudoers / "nuvex-personalizada").exists())
                for limited in (False, True):
                    second_script = self.privileged_script(base, installer, ["/sbin/launchd"],
                        self.simulate_new_rule() + "finish_installation\n", name=f"concurrente-{limited}",
                        repair_only=limited)
                    second = subprocess.run(["/bin/bash", str(second_script)], text=True,
                                            capture_output=True, timeout=5)
                    self.assertNotEqual(second.returncode, 0)
                    self.assertIn("NUVEX_INSTALACION_EN_CURSO", second.stderr)
                    self.assertFalse((sudoers / "nuvex-persona").exists())
            finally:
                if first.poll() is None:
                    first.kill()
                first.wait(timeout=5)
        self.assertTrue((sudoers / ".nuvex-otra.pausa").exists())
        blocked_script = self.privileged_script(base, installer,
            ["/Library/PrivilegedHelperTools/Nuvex/openfortivpn muestra"], "exit 0\n", name="aun-en-uso")
        blocked = subprocess.run(["/bin/bash", str(blocked_script)], text=True, capture_output=True, timeout=5)
        self.assertIn("NUVEX_MOTOR_EN_USO", blocked.stderr)
        self.assertTrue((target / ".instalacion-pendiente").exists())
        self.assertTrue((sudoers / ".nuvex-otra.pausa").exists())
        # La reparación posterior conserva la regla que acaba de escribir y
        # recupera la de la otra cuenta del registro que sobrevivió al cierre.
        restart = self.privileged_script(base, installer, ["/sbin/launchd"],
            self.simulate_new_rule() + "finish_installation\n", name="recuperacion", repair_only=True)
        result = subprocess.run(["/bin/bash", str(restart)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_rules(sudoers, migrated=True)
        self.assertFalse((target / ".instalacion-pendiente").exists())

    def test_install_lock_outlives_the_installer_and_rejects_foreign_files(self):
        _, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False, ["/sbin/launchd"])
        base = self.privileged_fixture()
        lock = base / "install.lock"

        def attempt(name, body="echo DENTRO\n"):
            script = self.privileged_script(base, installer, ["/sbin/launchd"], body, name=name, repair_only=True)
            return subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)

        # Una orden del instalador que siga escribiendo conserva el bloqueo,
        # aunque el instalador que la lanzó ya no exista.
        pending = base / "orden-en-curso"
        os.mkfifo(pending)

        def release():
            """Termina la orden pendiente; sin ella no hay nadie leyendo y falla."""
            try:
                os.close(os.open(pending, os.O_WRONLY | os.O_NONBLOCK))
            except OSError:
                pass

        self.addCleanup(release)
        orphan = attempt("huerfano", f"/bin/cat {shlex.quote(str(pending))} >/dev/null 2>&1 </dev/null &\nkill -9 $$\n")
        self.assertNotEqual(orphan.returncode, 0)
        self.assertEqual(lock.stat().st_mode & 0o777, 0o600)
        blocked = attempt("durante")
        self.assertIn("NUVEX_INSTALACION_EN_CURSO", blocked.stderr)
        self.assertNotIn("DENTRO", blocked.stdout)
        release()
        limit = time.monotonic() + 5
        for number in range(100):
            free = attempt(f"despues-{number}")
            if free.returncode == 0 or time.monotonic() > limit:
                break
            time.sleep(0.05)
        self.assertIn("DENTRO", free.stdout, free.stderr)

        lock.chmod(0o644)
        self.assertIn("NUVEX_BLOQUEO_NO_DISPONIBLE", attempt("permisos").stderr)
        lock.unlink()
        other = base / "otro-archivo"
        other.touch(mode=0o600)
        lock.symlink_to(other)
        self.assertIn("NUVEX_BLOQUEO_NO_DISPONIBLE", attempt("enlace").stderr)

    def test_current_helper_still_prepares_a_pending_installation(self):
        osascript = Path(self.tmp.name) / "osascript-finalizacion"
        osascript.write_text("#!/bin/bash\necho NUVEX_REGLA_SIN_IDENTIDAD\n")
        osascript.chmod(0o700)
        control, env = self.control_with_fake_helper("exit 0\n", extra={
            'helper_is_current() {\n  helper_components_current || return 1':
                'helper_is_current() {\n  return 0\n  helper_components_current || return 1',
            '/usr/bin/osascript "$INSTALLER_SCRIPT"': f'{shlex.quote(str(osascript))} "$INSTALLER_SCRIPT"',
        })
        env = dict(env, TMPDIR=self.tmp.name)
        args = [str(control), "install-helper", "--dry-run"]
        current = subprocess.run(args, env=env, text=True, capture_output=True)
        self.assertEqual(current.returncode, 0, current.stderr)
        self.assertIn("ya está actualizado", current.stdout)
        (Path(self.tmp.name) / "engine" / ".instalacion-pendiente").touch()
        recovery = subprocess.run(args, env=env, text=True, capture_output=True)
        self.assertEqual(recovery.returncode, 0, recovery.stderr)
        installer = Path(recovery.stdout.strip()).read_text()
        self.assertIn("HELPER_ONLY='true'", installer)
        completed = subprocess.run(args[:-1], env=env, text=True, capture_output=True)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("Ayudante instalado y listo", completed.stdout)
        self.assertIn("Se archivaron reglas", completed.stdout)
        self.assertTrue(completed.stdout.rstrip().endswith("de esta Mac."), completed.stdout)

    def test_rules_use_uid_names_that_sudo_reads_for_accounts_with_dots(self):
        result, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False,
                                                ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        base = self.privileged_fixture()
        sudoers, target = base / "sudoers.d", base / "engine"
        # Reglas de versiones anteriores: sudo ignora las que llevan un punto.
        for account, uid in (("juan.perez", 504), ("ana.luz", 505)):
            rule = sudoers / f"nuvex-{account}"
            rule.write_text(self.rule_content(account, uid, target))
            rule.chmod(0o440)
        # Instalación completa real (sin los componentes): aparta, escribe con
        # write_rule la regla de la cuenta que instala y repone las demás.
        script = self.privileged_script(base, installer, ["/sbin/launchd"],
            'USERNAME=juan.perez\nHELPER="$TARGET/helper-504"\nwrite_rule\nfinish_installation\n', name="uid")
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        names = sorted(p.name for p in sudoers.iterdir())
        self.assertEqual(names, ["nuvex-504", "nuvex-505", "nuvex-otra", "nuvex-persona", "nuvex-personalizada"])
        self.assertFalse([n for n in names if "." in n], "sudo ignoraría una regla con punto")
        self.assertEqual((sudoers / "nuvex-504").read_text(), self.rule_content("juan.perez", 504, target))
        self.assertEqual((sudoers / "nuvex-505").read_text(), self.rule_content("ana.luz", 505, target))
        self.assertEqual(oct((sudoers / "nuvex-504").stat().st_mode & 0o777), "0o440")
        self.assertEqual((sudoers / "nuvex-persona").read_text(), self.rule_content("persona", 501, target))
        self.assertFalse((target / ".instalacion-pendiente").exists())
        # Una regla con otro uid bajo el nombre de uid no se considera de Nuvex.
        forged = sudoers / "nuvex-506"
        forged.write_text(self.rule_content("persona", 501, target))
        forged.chmod(0o440)
        check = self.privileged_script(base, installer, ["/sbin/launchd"],
            '[ -e "$SUDOERS_DIR/nuvex-506" ] && echo CONSERVADA\n', name="ajena")
        result = subprocess.run(["/bin/bash", str(check)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("CONSERVADA", result.stdout)

    # Huella del ayudante generado con los perfiles de prueba, sin su cabecera,
    # para cada HELPER_VERSION. Un ayudante instalado solo se sustituye si
    # cambian sus componentes, la configuración o esa versión: un cambio del
    # ayudante que no la suba nunca llegaría a quien actualiza Nuvex.
    # La versión 3 es la que instaló Nuvex 3.4.0; la 4 (4.0, sin publicar aún) añade el
    # bloqueo por conexión y las autoridades con intermedio verificado.
    HELPER_FINGERPRINTS = {
        "3": "d0f289b4993f68c88104c29973715e9d7566f011d272e4787d6b482929710ecd",
        "4": "cef8f1e41d5972859cd15fcebf37f72472cf90a0cd5431ee2d0e33806412af87",
    }

    def test_helper_changes_require_a_new_helper_version(self):
        version = next(line.split("=", 1)[1] for line in CONTROL.read_text().splitlines()
                       if line.startswith("HELPER_VERSION="))
        helper = Path(self.tmp.name) / "helper"
        generated = subprocess.run([str(self.write_control(name="control-original.sh")), "gen-helper", str(helper)], env=self.env,
                                   text=True, capture_output=True)
        self.assertEqual(generated.returncode, 0, generated.stderr)
        lines = helper.read_text().splitlines(True)
        self.assertEqual(lines[5], f"# helper-version: {version}\n")
        digest = hashlib.sha256("".join(lines[6:]).encode()).hexdigest()
        self.assertIn(version, self.HELPER_FINGERPRINTS,
                      "registra la huella del ayudante de la nueva HELPER_VERSION")
        self.assertEqual(digest, self.HELPER_FINGERPRINTS[version],
                         "el ayudante generado cambió: sube HELPER_VERSION en nuvexctl.sh "
                         "y registra aquí su huella")

    def test_update_from_3_4_0_replaces_the_helper_and_ignored_rules(self):
        """3.4.0 llamaba a la regla nuvex-<cuenta>. Su ayudante (versión 3) se
        sustituye por el de la 4.0 con una autorización. La de una cuenta con punto, que sudo ignora, se
        sustituye al preparar solo el ayudante, sin tocar el motor ni otras cuentas."""
        if not (ROOT / "Nuvex" / "Nuvex.app").exists():
            self.skipTest("Build Nuvex before running update test")
        # El ayudante que generó 3.4.0, con las comprobaciones reales de esta
        # versión: solo se simula que root es el propietario de los archivos.
        legacy = subprocess.run(["git", "-C", str(ROOT), "show", "v3.4.0:nuvexctl.sh"],
                                text=True, capture_output=True)
        if legacy.returncode != 0:
            self.skipTest("hace falta la etiqueta v3.4.0 del repositorio")
        engine_dir = Path(self.tmp.name) / "engine"
        legacy_control = Path(self.tmp.name) / "nuvexctl-3.4.0.sh"
        legacy_source = legacy.stdout
        # 3.4.0 instalaba su certificado incluido, que ya no está en el repositorio:
        # se toma el de esa versión, sin depender de una app instalada.
        legacy_ca = Path(self.tmp.name) / "prepa-ca-bundle-3.4.0.pem"
        legacy_ca.write_bytes(subprocess.run(
            ["git", "-C", str(ROOT), "show", "v3.4.0:Nuvex/Resources/prepa-ca-bundle.pem"],
            capture_output=True, check=True).stdout)
        # Su configurador era un script de Python, que ya no está en el repositorio.
        legacy_config = Path(self.tmp.name) / "nuvexconfig-3.4.0.py"
        legacy_config.write_bytes(subprocess.run(["git", "-C", str(ROOT), "show", "v3.4.0:nuvexconfig.py"],
                                                 capture_output=True, check=True).stdout)
        for original, replacement in (
                ('CONFIG_TOOL="${SCRIPT_DIR}/nuvexconfig.py"', f'CONFIG_TOOL={shlex.quote(str(legacy_config))}'),
                ('SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"', f'SCRIPT_DIR={shlex.quote(str(ROOT))}'),
                ('  CA_SOURCE="${SCRIPT_DIR}/Nuvex/Resources/prepa-ca-bundle.pem"',
                 f'  CA_SOURCE={shlex.quote(str(legacy_ca))}'),
                ('ENGINE_DIR="/Library/PrivilegedHelperTools/Nuvex"', f'ENGINE_DIR={shlex.quote(str(engine_dir))}')):
            self.assertEqual(legacy_source.count(original), 1, original)
            legacy_source = legacy_source.replace(original, replacement)
        legacy_control.write_text(legacy_source)
        legacy_control.chmod(0o700)
        called = Path(self.tmp.name) / "autorizacion-pedida"
        unexpected = Path(self.tmp.name) / "osascript-no-esperado"
        unexpected.write_text(f"#!/bin/bash\n: > {shlex.quote(str(called))}\nexit 1\n")
        unexpected.chmod(0o700)
        # Ningún motor en marcha: el resultado no depende de los procesos de esta Mac.
        idle = Path(self.tmp.name) / "ps-sin-motor"
        idle.write_text("#!/bin/bash\necho /sbin/launchd\n")
        idle.chmod(0o700)
        control, env = self.control_with_fake_helper(
            None, '[ "$1" = -n ] && shift\n[ "$2 $3" = "__all__ list-status" ] && exit 0\nexit 1\n', {
                "PS_TOOL=/bin/ps": f"PS_TOOL={shlex.quote(str(idle))}",
                '  [ "$(stat -f \'%u\' "$ENGINE_DIR")" = 0 ] || return 1\n': "",
                '  [ "$(stat -f \'%u\' "$HELPER")" = 0 ] || return 1\n': "",
                '  [ "$(stat -f \'%u\' "$ENGINE")" = 0 ] || return 1\n': "",
                '/usr/bin/osascript "$INSTALLER_SCRIPT"': f'{shlex.quote(str(unexpected))} "$INSTALLER_SCRIPT"',
            })
        # El instalador de 3.4.0 prepara el ayudante y los componentes que
        # habría copiado en /Library; se instalan tal cual en la carpeta de prueba.
        env = dict(env, TMPDIR=self.tmp.name)
        staged = subprocess.run([str(legacy_control), "install-helper", "--dry-run"], env=env,
                                text=True, capture_output=True)
        self.assertEqual(staged.returncode, 0, staged.stderr)
        stage = Path(staged.stdout.strip()).parent
        helper = engine_dir / f"helper-{os.getuid()}"
        shutil.copy(stage / "helper", helper)
        for component in ("openfortivpn", "libssl.3.dylib", "libcrypto.3.dylib", "prepa-ca-bundle.pem"):
            shutil.copy(stage / component, engine_dir / component)
        for path in (engine_dir, helper, engine_dir / "openfortivpn"):
            path.chmod(0o755)
        # La 4.0 sube HELPER_VERSION (bloqueo por conexión en el ayudante): el
        # ayudante de 3.4.0 deja de estar al día y se prepara una instalación
        # completa, que pide la autorización de administrador una sola vez.
        current = subprocess.run([str(control), "install-helper", "--dry-run"], env=env,
                                 text=True, capture_output=True)
        self.assertEqual(current.returncode, 0, current.stderr)
        self.assertNotIn("ya está actualizado", current.stdout)
        self.assertIn("HELPER_ONLY='false'", Path(current.stdout.strip()).read_text())
        self.assertFalse(called.exists(), "un ensayo no pide la autorización de macOS")
        # Con una versión o un componente distintos, el ayudante deja de estar al
        # día: sin túneles ni motor en marcha se prepara la instalación completa.
        original = helper.read_text()
        for line, changed in (("# helper-version: 3", "# helper-version: 2"),
                              ("# engine-sha256: ", "# engine-sha256: 0")):
            self.assertEqual(original.count(line), 1, line)
            helper.write_text(original.replace(line, changed))
            stale = subprocess.run([str(control), "install-helper", "--dry-run"], env=env,
                                   text=True, capture_output=True)
            self.assertEqual(stale.returncode, 0, f"{changed}: {stale.stderr}")
            self.assertNotIn("ya está actualizado", stale.stdout, changed)
            installer = Path(stale.stdout.strip())
            self.assertTrue(installer.is_file(), changed)
            self.assertIn("HELPER_ONLY='false'", installer.read_text(), changed)
        helper.write_text(original)

        # Cuenta con punto: sudo no lee nuvex-juan.perez y la consulta falla.
        # Con los componentes al día solo se repone el ayudante y su regla.
        refuses = '[ "$1" = -n ] && exit 1\n'
        result, installer = self.prepare_helper("exit 0\n", refuses, True, ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("HELPER_ONLY='true'", installer)
        base = self.privileged_fixture()
        sudoers, target = base / "sudoers.d", base / "engine"
        legacy = sudoers / "nuvex-juan.perez"
        legacy.write_text(self.rule_content("juan.perez", 504, target))
        legacy.chmod(0o440)
        script = self.privileged_script(base, installer, ["/sbin/launchd"],
            'USERNAME=juan.perez\nHELPER="$TARGET/helper-504"\nwrite_rule\nfinish_installation\n',
            name="desde-3-4-0", repair_only=True)
        repaired = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertEqual(repaired.returncode, 0, repaired.stderr)
        self.assertEqual(sorted(p.name for p in sudoers.iterdir()),
                         ["nuvex-504", "nuvex-otra", "nuvex-persona", "nuvex-personalizada"])
        self.assertEqual((sudoers / "nuvex-504").read_text(), self.rule_content("juan.perez", 504, target))
        self.assertEqual((sudoers / "nuvex-persona").read_text(), self.rule_content("persona", 501, target))
        self.assertEqual((sudoers / "nuvex-otra").read_text(), self.rule_content("otra", 502, target))
        self.assertFalse((target / ".instalacion-pendiente").exists())

        # Si la persona cancela el diálogo, se informa y no se toca nada.
        canceled = Path(self.tmp.name) / "osascript-cancelado"
        canceled.write_text("#!/bin/bash\necho 'execution error: User canceled. (-128)' >&2\nexit 1\n")
        canceled.chmod(0o700)
        ps = Path(self.tmp.name) / "ps-falso"
        control, env = self.control_with_fake_helper("exit 0\n", refuses, {
            "PS_TOOL=/bin/ps": f"PS_TOOL={shlex.quote(str(ps))}",
            'helper_components_current() {\n  [ -x "$HELPER" ] || return 1':
                'helper_components_current() {\n  [ -x "$HELPER" ] || return 1\n  return 0',
            '/usr/bin/osascript "$INSTALLER_SCRIPT"': f'{shlex.quote(str(canceled))} "$INSTALLER_SCRIPT"',
        })
        cancel = subprocess.run([str(control), "install-helper"], env=dict(env, TMPDIR=self.tmp.name),
                                text=True, capture_output=True)
        self.assertNotEqual(cancel.returncode, 0)
        self.assertIn("se canceló o falló la autorización de macOS", cancel.stderr)

    def test_rule_recovery_never_publishes_missing_or_reassigned_accounts(self):
        result, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False,
                                                ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        base = self.privileged_fixture()
        sudoers, target = base / "sudoers.d", base / "engine"
        # reasignada.muestra tiene ahora otro uid; el 502 de antigua.muestra es
        # de «otra»; ausente.muestra no se encuentra (eliminada o directorio
        # sin respuesta: `id` no los distingue).
        cases = (("ausente.muestra", 506), ("reasignada.muestra", 507), ("antigua.muestra", 502))
        for account, uid in cases:
            rule = sudoers / f"nuvex-{account}"
            rule.write_text(self.rule_content(account, uid, target))
            rule.chmod(0o440)
        script = self.privileged_script(base, installer, ["/sbin/launchd"],
            "finish_installation\n", name="identidad")
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.count("NUVEX_REGLA_SIN_IDENTIDAD"), 2)
        # Si el instalador falla, `do shell script` solo entrega la salida de errores.
        self.assertIn("NUVEX_REGLA_SIN_IDENTIDAD", result.stderr)
        self.assertIn("NUVEX_REGLA_EN_ESPERA", result.stderr)
        # La limpieza de salida de esta comprobación vuelve a revisar la regla en espera.
        self.assertIn("NUVEX_REGLA_EN_ESPERA", result.stdout)
        for account, uid in cases[1:]:
            self.assertFalse((sudoers / f"nuvex-{account}").exists())
            archived, = sudoers.glob(f".nuvex-{account}.sin-identidad.*")
            self.assertEqual(archived.read_text(), self.rule_content(account, uid, target))
        self.assertFalse((sudoers / "nuvex-507").exists())
        # Sin confirmación, la regla sigue inactiva y no se archiva.
        waiting, = sudoers.glob(".nuvex.espera.*")
        self.assertEqual(waiting.read_text(), self.rule_content("ausente.muestra", 506, target))
        self.assertFalse((sudoers / "nuvex-ausente.muestra").exists())
        self.assertFalse((sudoers / "nuvex-506").exists())
        self.assertFalse(list(sudoers.glob(".nuvex-ausente.muestra.sin-identidad.*")))
        self.assertEqual((sudoers / "nuvex-otra").read_text(), self.rule_content("otra", 502, target))
        self.assertFalse((target / ".instalacion-pendiente").exists())

        # Una regla en espera no hace pasar la siguiente preparación por una
        # instalación a medias, y sigue en espera mientras macOS no responda.
        again = self.privileged_script(base, installer, ["/sbin/launchd"],
            "finish_installation\n", name="identidad-repetida")
        result = subprocess.run(["/bin/bash", str(again)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("NUVEX_INSTALACION_PENDIENTE", result.stderr)
        self.assertIn("NUVEX_REGLA_EN_ESPERA", result.stdout)
        self.assertTrue(waiting.exists())

        # Cuando macOS vuelve a confirmar la cuenta, la regla se repone con su uid.
        self.write_identities(base / "id-ficticio", [("ausente.muestra", 506)])
        recovered = self.privileged_script(base, installer, ["/sbin/launchd"],
            "finish_installation\n", name="identidad-confirmada", repair_only=True)
        result = subprocess.run(["/bin/bash", str(recovered)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("NUVEX_REGLA_EN_ESPERA", result.stdout)
        self.assertFalse(waiting.exists())
        self.assertEqual((sudoers / "nuvex-506").read_text(), self.rule_content("ausente.muestra", 506, target))
        self.assertEqual(oct((sudoers / "nuvex-506").stat().st_mode & 0o777), "0o440")

        # Si la cuenta resulta pertenecer a otro uid, la regla en espera se archiva.
        stale = sudoers / ".nuvex.espera.muestra"
        stale.write_text(self.rule_content("reasignada.muestra", 508, target))
        stale.chmod(0o440)
        result = subprocess.run(["/bin/bash", str(recovered)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("NUVEX_REGLA_SIN_IDENTIDAD", result.stdout)
        self.assertFalse(stale.exists())
        self.assertFalse((sudoers / "nuvex-508").exists())
        self.assertTrue(list(sudoers.glob(".nuvex-508.sin-identidad.*")))

    def test_waiting_rules_never_overwrite_each_other_or_lose_suffixes(self):
        result, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False,
                                                ["/sbin/launchd"])
        self.assertEqual(result.returncode, 0, result.stderr)
        base = self.privileged_fixture()
        sudoers, target = base / "sudoers.d", base / "engine"
        target.mkdir()
        # Dos cuentas sin confirmar reclaman el mismo uid en momentos distintos.
        first = sudoers / ".nuvex-510.pausa"
        first.write_text(self.rule_content("primera.muestra", 510, target))
        first.chmod(0o440)
        script = self.privileged_script(base, installer, ["/sbin/launchd"],
            "finish_installation\n", name="espera-1", repair_only=True)
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        second = sudoers / ".nuvex-510.pausa"
        second.write_text(self.rule_content("segunda.muestra", 510, target))
        second.chmod(0o440)
        # Una cuenta cuyo nombre termina en «.espera», ya confirmada.
        suffixed = sudoers / ".nuvex-ana.espera.pausa"
        suffixed.write_text(self.rule_content("ana.espera", 511, target))
        suffixed.chmod(0o440)
        self.write_identities(base / "id-ficticio", [("ana.espera", 511)])
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        contents = sorted(p.read_text() for p in sudoers.glob(".nuvex.espera.*"))
        self.assertEqual(contents, sorted([self.rule_content("primera.muestra", 510, target),
                                           self.rule_content("segunda.muestra", 510, target)]))
        self.assertFalse((sudoers / "nuvex-510").exists())
        self.assertFalse(list(sudoers.glob(".nuvex-*.pausa")))
        self.assertEqual((sudoers / "nuvex-511").read_text(), self.rule_content("ana.espera", 511, target))
        # Repetir no duplica las reglas en espera.
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(list(sudoers.glob(".nuvex.espera.*"))), 2)

        # Si cambió la cuenta durante la autorización, tampoco se crea una regla nueva.
        script = self.privileged_script(base, installer, ["/sbin/launchd"],
            'USERNAME=reasignada.muestra\nHELPER="$TARGET/helper-507"\nwrite_rule\n',
            name="inicio-identidad", repair_only=True)
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("NUVEX_CUENTA_NO_VERIFICADA", result.stderr)
        self.assertFalse((sudoers / "nuvex-507").exists())

    def test_pending_installation_with_engine_in_use_asks_to_restart(self):
        result, installer = self.prepare_helper("exit 0\n", '[ "$1" = -n ] && shift\n"$@"\n', False,
                                                ["/sbin/launchd"])
        base = self.privileged_fixture()
        target = base / "engine"
        target.mkdir()
        (target / ".instalacion-pendiente").touch()
        script = self.privileged_script(base, installer,
            ["/Library/PrivilegedHelperTools/Nuvex/openfortivpn muestra"], "exit 0\n", name="pendiente")
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("NUVEX_INSTALACION_PENDIENTE", result.stderr)
        self.assertIn("NUVEX_MOTOR_EN_USO", result.stderr)
        self.assertTrue((base / "sudoers.d" / ".nuvex-otra.pausa").exists())
        # Sin instalación pendiente, la misma situación no pide reiniciar.
        fresh = self.privileged_fixture()
        script = self.privileged_script(fresh, installer,
            ["/Library/PrivilegedHelperTools/Nuvex/openfortivpn muestra"], "exit 0\n", name="nueva")
        result = subprocess.run(["/bin/bash", str(script)], text=True, capture_output=True, timeout=5)
        self.assertIn("NUVEX_MOTOR_EN_USO", result.stderr)
        self.assertNotIn("NUVEX_INSTALACION_PENDIENTE", result.stderr)
        # nuvexctl explica que solo reiniciar lo resuelve.
        osascript = Path(self.tmp.name) / "osascript-pendiente"
        osascript.write_text("#!/bin/bash\nprintf 'NUVEX_INSTALACION_PENDIENTE\\nNUVEX_MOTOR_EN_USO\\n' >&2\nexit 1\n")
        osascript.chmod(0o700)
        ps = Path(self.tmp.name) / "ps-pendiente"
        ps.write_text("#!/bin/bash\necho /sbin/launchd\n")
        ps.chmod(0o700)
        control, env = self.control_with_fake_helper("exit 0\n", extra={
            "PS_TOOL=/bin/ps": f"PS_TOOL={shlex.quote(str(ps))}",
            '/usr/bin/osascript "$INSTALLER_SCRIPT"': f'{shlex.quote(str(osascript))} "$INSTALLER_SCRIPT"',
        })
        env = dict(env, TMPDIR=self.tmp.name)
        result = subprocess.run([str(control), "install-helper"], env=env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Reinicia la Mac", result.stderr)
        osascript.write_text("#!/bin/bash\nprintf 'NUVEX_INSTALACION_PENDIENTE\\nNUVEX_ESTADO_SIN_COMPROBAR\\n' >&2\nexit 1\n")
        result = subprocess.run([str(control), "install-helper"], env=env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no se pudo comprobar si hay una VPN en uso", result.stderr)
        self.assertNotIn("hay una VPN de Nuvex en marcha", result.stderr)

        # Antes de pedir autorización, el mismo estado debe tener el mismo mensaje.
        control, env = self.control_with_fake_helper("exit 0\n", "exit 1\n", {
            "PS_TOOL=/bin/ps": f"PS_TOOL={shlex.quote(str(ps))}",
            '/usr/bin/osascript "$INSTALLER_SCRIPT"': 'false "$INSTALLER_SCRIPT"',
        })
        (Path(self.tmp.name) / "engine" / ".instalacion-pendiente").touch()
        ps.write_text("#!/bin/bash\necho /Library/PrivilegedHelperTools/Nuvex/openfortivpn\n")
        result = subprocess.run([str(control), "install-helper"], env=env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Reinicia la Mac", result.stderr)
        self.assertNotIn("desconéctala o reinicia", result.stderr)
        ps.write_text("#!/bin/bash\nexit 1\n")
        result = subprocess.run([str(control), "install-helper"], env=env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no se pudo comprobar si hay una VPN en uso", result.stderr)
        self.assertNotIn("hay una VPN de Nuvex en marcha", result.stderr)

    def test_install_helper_explains_attempt_detected_with_privileges(self):
        osascript = Path(self.tmp.name) / "osascript-falso"
        # Como `do shell script`: el error de la autorización lleva la salida
        # de errores del instalador.
        osascript.write_text("#!/bin/bash\necho 'execution error: NUVEX_MOTOR_EN_USO (1)' >&2\nexit 1\n")
        osascript.chmod(0o700)
        ps = Path(self.tmp.name) / "ps-vacio"
        ps.write_text("#!/bin/bash\necho /sbin/launchd\n")
        ps.chmod(0o700)
        control, env = self.control_with_fake_helper("exit 0\n", extra={
            "PS_TOOL=/bin/ps": f"PS_TOOL={shlex.quote(str(ps))}",
            '/usr/bin/osascript "$INSTALLER_SCRIPT"': f'{shlex.quote(str(osascript))} "$INSTALLER_SCRIPT"',
        })
        env = dict(env, TMPDIR=self.tmp.name)
        result = subprocess.run([str(control), "install-helper"], env=env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("empezó a conectarse mientras se preparaba el ayudante", result.stderr)
        self.assertNotIn("se canceló o falló la autorización", result.stderr)

        # La recuperación de reglas también corre al detenerse el instalador:
        # sus avisos acompañan al error, sin punto final (lo añade Nuvex).
        osascript.write_text("#!/bin/bash\n{ echo NUVEX_MOTOR_EN_USO; echo NUVEX_REGLA_SIN_IDENTIDAD; "
                             "echo NUVEX_REGLA_EN_ESPERA; } >&2\nexit 1\n")
        result = subprocess.run([str(control), "install-helper"], env=env, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        lines = result.stderr.strip().splitlines()
        self.assertEqual(len(lines), 1, result.stderr)
        self.assertIn("Termina o cancela ese intento y vuelve a prepararlo. Se archivaron reglas", lines[0])
        self.assertIn("Quedaron inactivas", lines[0])
        self.assertFalse(lines[0].endswith("."), lines[0])
        self.assertNotIn("..", lines[0])


if __name__ == "__main__":
    unittest.main()
