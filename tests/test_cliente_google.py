import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "Nuvex/scripts/cliente_google.py"
BUILD = ROOT / "Nuvex/build.sh"
PUBLICAR_YML = ROOT / ".github/workflows/publicar.yml"


def ejecutar(contenido: bytes):
    """Devuelve el proceso y el Info.plist resultante."""
    with tempfile.TemporaryDirectory() as carpeta:
        ruta = Path(carpeta) / "cliente.json"
        ruta.write_bytes(contenido)
        info = Path(carpeta) / "Info.plist"
        info.write_bytes(plistlib.dumps({"CFBundleName": "Nuvex"}))
        resultado = subprocess.run([sys.executable, "-I", str(SCRIPT), str(ruta), str(info)],
                                   capture_output=True, text=True, check=False)
        return resultado, plistlib.loads(info.read_bytes())


def cliente(identificador="prueba.apps.googleusercontent.com", secreto="ficticio-<&>"):
    return json.dumps({"installed": {"client_id": identificador, "client_secret": secreto,
                                     "redirect_uris": ["http://localhost"]}}).encode()


class ClienteGoogleTests(unittest.TestCase):
    def test_anade_el_cliente_a_info_plist_sin_imprimirlo(self):
        resultado, info = ejecutar(cliente())
        self.assertEqual(resultado.returncode, 0, resultado.stderr)
        self.assertEqual(resultado.stdout + resultado.stderr, "")
        self.assertEqual(info, {"CFBundleName": "Nuvex",
                                "NuvexGoogleCliente": "prueba.apps.googleusercontent.com",
                                "NuvexGoogleSecreto": "ficticio-<&>"})

    def test_rechaza_archivos_que_no_son_de_escritorio_sin_mostrar_valores(self):
        casos = [
            json.dumps({"web": {"client_id": "a.apps.googleusercontent.com",
                                "client_secret": "secreto-web"}}).encode(),
            cliente(identificador="otro.example.invalid", secreto="secreto-invalido"),
            cliente(secreto="con espacio"),
            cliente(secreto=""),
            cliente(secreto=None),
            cliente(secreto=12345),
            cliente(secreto=True),
            cliente(identificador=["x.apps.googleusercontent.com"]),
            json.dumps({"installed": "texto"}).encode(),
            b"no es json",
            b"x" * (128 * 1024 + 1),
        ]
        for contenido in casos:
            resultado, info = ejecutar(contenido)
            self.assertNotEqual(resultado.returncode, 0)
            self.assertEqual(resultado.stdout, "")
            self.assertEqual(info, {"CFBundleName": "Nuvex"})
            for valor in ("secreto-web", "secreto-invalido", "con espacio", "otro.example.invalid"):
                self.assertNotIn(valor, resultado.stderr)

    def test_el_cliente_llega_al_compilar_y_no_al_repositorio(self):
        build = BUILD.read_text()
        self.assertIn("NUVEX_CLIENTE_GOOGLE", build)
        # Los valores no pasan por variables del shell, que bash -x mostraría.
        self.assertIn('scripts/cliente_google.py "$CLIENTE_GOOGLE" "$APP/Contents/Info.plist"', build)
        self.assertNotIn("$(python3 scripts/cliente_google.py", build)
        flujo = PUBLICAR_YML.read_text()
        self.assertIn("secrets.NUVEX_CLIENTE_GOOGLE_JSON", flujo)
        rastreados = subprocess.run(["git", "-C", str(ROOT), "ls-files"], capture_output=True,
                                    text=True, check=True).stdout.splitlines()
        for archivo in rastreados:
            nombre = Path(archivo).name
            self.assertFalse(nombre.startswith("client_secret") or nombre == "cliente-google.json",
                             f"{archivo} parece un cliente de Google en el repositorio")
            ruta = ROOT / archivo
            if ruta.is_file() and ruta.stat().st_size < 2 * 1024 * 1024:
                self.assertNotIn(b"GOCSPX" + b"-", ruta.read_bytes(), f"{archivo} contiene un secreto de Google")


if __name__ == "__main__":
    unittest.main()
