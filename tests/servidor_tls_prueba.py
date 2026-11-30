"""Servidor HTTPS de prueba en 127.0.0.1 para tests/test_sondeo.sh.

Uso: servidor_tls_prueba.py MODO CADENA.pem CLAVE.pem
Modos:
  fortinet  responde como un FortiGate sin credenciales: /remote/login redirige
            a ?lang=en y /remote/info devuelve el XML <info><api …/></info>.
  web       una página web cualquiera: 404 en /remote/….
  redirige  una web que redirige todo a otra página: no basta para decir que
            no es una VPN Fortinet.
  trozos    una web que responde 404 por trozos (chunked), completa.
  cortada   igual, pero cierra TLS limpiamente antes del trozo final.
  mudo      acepta la conexión y nunca responde (servidor lento).
Escribe el puerto elegido en la primera línea de la salida y sigue en marcha
hasta que se le detenga. No usa la red: solo la interfaz de bucle local.
"""

import http.server
import socket
import ssl
import sys
import threading
import time


class Fortinet(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def responder(self, estado, cuerpo=b"", tipo="text/html", ubicacion=None):
        self.send_response(estado)
        if ubicacion:
            self.send_header("Location", ubicacion)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(cuerpo)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(cuerpo)

    def do_GET(self):
        if self.path == "/remote/info":
            self.responder(200, b'<?xml version="1.0" encoding="UTF-8"?><info><api encmethod="0" '
                                b'salt="00000000" remoteauthtimeout="30" sso_port="8020"/></info>',
                           "text/xml")
        elif self.path == "/remote/login":
            self.responder(303, ubicacion="/remote/login?lang=en")
        else:
            self.responder(404)

    def do_POST(self):
        self.responder(404)


class Web(Fortinet):
    def do_GET(self):
        if self.path == "/":
            self.responder(200, b"<html><body>Bienvenido a la web de la empresa</body></html>")
        else:
            self.responder(404, b"<html><body>No encontrado</body></html>")


class Redirige(Fortinet):
    def do_GET(self):
        self.responder(302, ubicacion="https://localhost/inicio")


class Trozos(Fortinet):
    cortar = False

    def do_GET(self):
        self.wfile.write(b"HTTP/1.1 404 Not Found\r\nContent-Type: text/html\r\n"
                         b"Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
                         b"14\r\n<html>No encontrado\r\n")
        if not self.cortar:
            self.wfile.write(b"0\r\n\r\n")
        self.wfile.flush()
        self.close_connection = True
        try:
            self.connection.unwrap()  # cierre TLS limpio (close_notify)
        except (OSError, ssl.SSLError):
            pass


class Cortada(Trozos):
    cortar = True


def mudo(sock):
    conexiones = []
    while True:
        cliente, _ = sock.accept()
        conexiones.append(cliente)  # se mantiene abierta, sin responder


def main():
    modo, cadena, clave = sys.argv[1:4]
    if modo == "mudo":
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        sock.listen(8)
        print(sock.getsockname()[1], flush=True)
        mudo(sock)
        return
    manejador = {"fortinet": Fortinet, "web": Web, "redirige": Redirige,
                  "trozos": Trozos, "cortada": Cortada}[modo]
    servidor = http.server.ThreadingHTTPServer(("127.0.0.1", 0), manejador)
    contexto = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    contexto.load_cert_chain(cadena, clave)
    servidor.socket = contexto.wrap_socket(servidor.socket, server_side=True)
    print(servidor.server_address[1], flush=True)
    threading.Thread(target=servidor.serve_forever, daemon=True).start()
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    main()
