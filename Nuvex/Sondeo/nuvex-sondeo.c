/*
 * nuvex-sondeo: comprueba un servidor Fortinet como lo hará el motor, sin
 * credenciales ni privilegios.
 *
 * Repite lo que hace openfortivpn (vendor/openfortivpn/src/tunnel.c) antes de
 * enviar el usuario: resuelve el nombre solo por IPv4 y usa la primera
 * dirección, negocia TLS 1.2 o superior con la misma lista de cifrados y SNI,
 * carga solo las autoridades de --ca-file (nunca las rutas por defecto de
 * OpenSSL) y acepta el certificado con la misma regla: cadena válida y nombre
 * que coincide, o huella SHA-256 exacta. --intermedio añade a esas autoridades
 * el intermedio guardado con la conexión, como hace el ayudante.
 *
 * Si el servidor no envía su intermedio, lo pide por HTTP a la dirección que
 * indica su certificado (caIssuers) y lo da por bueno solo si el certificado
 * del servidor queda verificado hasta una de las autoridades cargadas, con su
 * nombre y el nivel de seguridad del saludo TLS. Nunca se acepta un
 * certificado autofirmado como intermedio, ni se contacta una dirección local
 * (la de la propia Mac o de la red privada): esa dirección la elige un
 * certificado que aún no es de confianza.
 *
 * --comprobar-intermedio, sin red, responde si un intermedio guardado sigue
 * siendo válido con esas autoridades; nuvexctl.sh lo pregunta antes de
 * entregarlo al motor.
 *
 * Solo si el certificado se acepta pide /remote/info y /remote/login, sin
 * cookies ni credenciales y sin seguir redirecciones, para reconocer una VPN
 * Fortinet.
 *
 * Escribe una línea JSON por etapa ({"etapa":"..."}) y una final con
 * "fin":true. tests/test_sondeo.sh lo compara con el motor.
 */
#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <netinet/in.h>

#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/pkcs7.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>

/* Igual que el motor sin --cipher-list ni --insecure-ssl. */
#define CIFRADOS "HIGH:!aNULL:!kRSA:!PSK:!SRP:!MD5:!RC4"
#define SHA256LEN 32
#define MAX_RESPUESTA 32768
/* Un intermedio ocupa unos 2 KB; con margen para un PKCS#7 con varios. */
#define MAX_INTERMEDIO 65536

static const char *host;
static int puerto = 443;
static const char *ca_file;
static const char *huella;
static const char *direccion;
static const char *intermedio;
/* Solo pruebas: permite descargar el intermedio de 127.0.0.1. */
static int aia_locales;
static int plazo = 6;
static struct sockaddr_in destino;
/* Certificado aceptado: las peticiones de reconocimiento exigen el mismo. */
static unsigned char huella_aceptada[32];

static volatile sig_atomic_t resolviendo;
static volatile sig_atomic_t descargando;

static void sin_respuesta_dns(int senal)
{
	(void)senal;
	static const char fin[] = "{\"fin\":true,\"red\":\"sinResolver\"}\n";
	/* El certificado ya se informó: sin intermedio, queda rechazado. */
	static const char sin_intermedio[] = "{\"fin\":true,\"red\":\"ok\",\"tls\":\"ok\"}\n";

	if (descargando) {
		(void)!write(STDOUT_FILENO, sin_intermedio, sizeof(sin_intermedio) - 1);
		_exit(0);
	}
	if (resolviendo) {
		(void)!write(STDOUT_FILENO, fin, sizeof(fin) - 1);
		_exit(0);
	}
	_exit(4);
}

static void etapa(const char *nombre)
{
	printf("{\"etapa\":\"%s\"}\n", nombre);
	fflush(stdout);
}

/* Texto JSON: escapa comillas, barras y controles; deja pasar UTF-8. */
static void json_texto(FILE *f, const char *s)
{
	fputc('"', f);
	for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
		if (*p == '"' || *p == '\\')
			fprintf(f, "\\%c", *p);
		else if (*p < 0x20 || *p == 0x7f)
			fprintf(f, "\\u%04x", *p);
		else
			fputc(*p, f);
	}
	fputc('"', f);
}

static void campo_texto(FILE *f, const char *clave, const char *valor, int *primero)
{
	if (!valor)
		return;
	fprintf(f, "%s\"%s\":", *primero ? "" : ",", clave);
	json_texto(f, valor);
	*primero = 0;
}

/* Primer valor de un campo del nombre (CN, O), en UTF-8. */
static char *nombre_campo(X509_NAME *nombre, int nid)
{
	int i = X509_NAME_get_index_by_NID(nombre, nid, -1);
	unsigned char *utf8 = NULL;
	char *copia;

	if (i < 0)
		return NULL;
	if (ASN1_STRING_to_UTF8(&utf8, X509_NAME_ENTRY_get_data(X509_NAME_get_entry(nombre, i))) < 0)
		return NULL;
	copia = strdup((char *)utf8);
	OPENSSL_free(utf8);
	return copia;
}

static long long segundos(const ASN1_TIME *t)
{
	struct tm tm;

	if (!t || ASN1_TIME_to_tm(t, &tm) != 1)
		return 0;
	return (long long)timegm(&tm);
}

static int con_aia(X509 *cert)
{
	AUTHORITY_INFO_ACCESS *aia = X509_get_ext_d2i(cert, NID_info_access, NULL, NULL);
	int hay = 0;

	if (!aia)
		return 0;
	for (int i = 0; i < sk_ACCESS_DESCRIPTION_num(aia); i++)
		if (OBJ_obj2nid(sk_ACCESS_DESCRIPTION_value(aia, i)->method) == NID_ad_ca_issuers)
			hay = 1;
	AUTHORITY_INFO_ACCESS_free(aia);
	return hay;
}

/* Base64 estricto, sin saltos de línea. Devuelve el certificado o NULL. */
static X509 *desde_base64(const char *texto)
{
	size_t largo = strlen(texto);
	unsigned char *der;
	const unsigned char *p;
	int n, relleno = 0;
	X509 *x;

	if (largo == 0 || largo % 4 || largo > 4 * (MAX_INTERMEDIO / 3))
		return NULL;
	for (size_t i = 0; i < largo; i++) {
		char c = texto[i];

		if (c == '=') {
			if (i < largo - 2)
				return NULL;
			relleno++;
		} else if (relleno || !((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
		                        || (c >= '0' && c <= '9') || c == '+' || c == '/')) {
			return NULL;
		}
	}
	der = malloc(largo);
	if (!der)
		return NULL;
	n = EVP_DecodeBlock(der, (const unsigned char *)texto, (int)largo);
	if (n < 0) {
		free(der);
		return NULL;
	}
	n -= relleno;
	p = der;
	x = d2i_X509(NULL, &p, n);
	/* Exactamente un certificado, sin datos de más. */
	if (x && p != der + n) {
		X509_free(x);
		x = NULL;
	}
	free(der);
	return x;
}

/* El certificado en DER y base64, como lo guarda la conexión. */
static char *a_base64(X509 *x)
{
	unsigned char *der = NULL;
	int n = i2d_X509(x, &der);
	char *texto;

	if (n <= 0)
		return NULL;
	texto = malloc((size_t)(4 * ((n + 2) / 3) + 1));
	if (texto)
		EVP_EncodeBlock((unsigned char *)texto, der, n);
	OPENSSL_free(der);
	return texto;
}

/* Primera dirección http:// de caIssuers, o NULL. */
static char *direccion_aia(X509 *cert)
{
	AUTHORITY_INFO_ACCESS *aia = X509_get_ext_d2i(cert, NID_info_access, NULL, NULL);
	char *url = NULL;

	if (!aia)
		return NULL;
	for (int i = 0; i < sk_ACCESS_DESCRIPTION_num(aia) && !url; i++) {
		ACCESS_DESCRIPTION *d = sk_ACCESS_DESCRIPTION_value(aia, i);
		const ASN1_IA5STRING *uri;

		if (OBJ_obj2nid(d->method) != NID_ad_ca_issuers || d->location->type != GEN_URI)
			continue;
		uri = d->location->d.uniformResourceIdentifier;
		if (uri->length > 7 && uri->length < 512 && strncasecmp((const char *)uri->data, "http://", 7) == 0
		    && memchr(uri->data, '\0', (size_t)uri->length) == NULL)
			url = strndup((const char *)uri->data, (size_t)uri->length);
	}
	AUTHORITY_INFO_ACCESS_free(aia);
	return url;
}

/*
 * Solo direcciones públicas: la dirección viene de un certificado que aún no
 * es de confianza, así que nunca se usa para alcanzar la propia Mac ni la red
 * local. Una autoridad del sistema publica sus intermedios en Internet.
 */
static int es_publica(const struct sockaddr *direccion)
{
	if (direccion->sa_family == AF_INET) {
		uint32_t a = ntohl(((const struct sockaddr_in *)direccion)->sin_addr.s_addr);

		return !((a >> 24) == 0 || (a >> 24) == 10 || (a >> 24) == 127 || (a >> 16) == 0xa9fe
		         || (a >> 20) == 0xac1 || (a >> 16) == 0xc0a8 || (a >> 22) == 0x191
		         || (a >> 8) == 0xc00000 || (a >> 28) >= 0xe);
	}
	if (direccion->sa_family == AF_INET6) {
		const unsigned char *b = ((const struct sockaddr_in6 *)direccion)->sin6_addr.s6_addr;
		static const unsigned char mapeada[12] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff };
		static const unsigned char cero[16];

		if (memcmp(b, mapeada, 12) == 0) {
			struct sockaddr_in v4 = { .sin_family = AF_INET };

			memcpy(&v4.sin_addr, b + 12, 4);
			return es_publica((const struct sockaddr *)&v4);
		}
		return !(memcmp(b, cero, 15) == 0                 /* :: y ::1 */
		         || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) /* fe80::/10 */
		         || (b[0] & 0xfe) == 0xfc                   /* fc00::/7 */
		         || b[0] == 0xff                            /* multidifusión */
		         || (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8));
	}
	return 0;
}

/*
 * GET por HTTP/1.0 sin cookies ni credenciales y sin seguir redirecciones.
 * Devuelve el cuerpo de una respuesta 200 (en *cuerpo, a liberar) o -1.
 */
static int descargar_en_plazo(const char *url, unsigned char **cuerpo);

static int descargar(const char *url, unsigned char **cuerpo)
{
	int n;

	/* Un solo plazo para resolver, conectar, pedir y leer. Si vence, la
	 * alarma da el certificado por rechazado. */
	descargando = 1;
	alarm((unsigned)plazo + 2);
	n = descargar_en_plazo(url, cuerpo);
	alarm(0);
	descargando = 0;
	return n;
}

static int descargar_en_plazo(const char *url, unsigned char **cuerpo)
{
	char anfitrion[256], puerto_texto[8] = "80", ruta[512], peticion[1024];
	const char *resto = url + 7, *barra, *dos_puntos, *fin_host;
	struct addrinfo pistas = { .ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM };
	struct addrinfo *res = NULL, *a;
	unsigned char *datos;
	int s = -1, n, total = 0, estado = 0;

	*cuerpo = NULL;
	barra = strchr(resto, '/');
	fin_host = barra ? barra : resto + strlen(resto);
	snprintf(ruta, sizeof(ruta), "%s", barra ? barra : "/");
	if (resto[0] == '[') {
		const char *cierre = memchr(resto, ']', (size_t)(fin_host - resto));

		if (!cierre || (size_t)(cierre - resto - 1) >= sizeof(anfitrion))
			return -1;
		memcpy(anfitrion, resto + 1, (size_t)(cierre - resto - 1));
		anfitrion[cierre - resto - 1] = '\0';
		dos_puntos = cierre + 1 < fin_host && cierre[1] == ':' ? cierre + 1 : NULL;
	} else {
		dos_puntos = memchr(resto, ':', (size_t)(fin_host - resto));
		size_t largo = (size_t)((dos_puntos ? dos_puntos : fin_host) - resto);

		if (largo == 0 || largo >= sizeof(anfitrion))
			return -1;
		memcpy(anfitrion, resto, largo);
		anfitrion[largo] = '\0';
		for (size_t i = 0; i < largo; i++)
			if (!((anfitrion[i] >= 'a' && anfitrion[i] <= 'z') || (anfitrion[i] >= 'A' && anfitrion[i] <= 'Z')
			      || (anfitrion[i] >= '0' && anfitrion[i] <= '9') || anfitrion[i] == '.' || anfitrion[i] == '-'))
				return -1;
	}
	if (dos_puntos) {
		size_t largo = (size_t)(fin_host - dos_puntos - 1);

		if (largo == 0 || largo >= sizeof(puerto_texto) || strspn(dos_puntos + 1, "0123456789") < largo)
			return -1;
		memcpy(puerto_texto, dos_puntos + 1, largo);
		puerto_texto[largo] = '\0';
	}
	for (const char *c = ruta; *c; c++)
		if ((unsigned char)*c <= 0x20 || *c == 0x7f || *c == '#')
			return -1;

	n = getaddrinfo(anfitrion, puerto_texto, &pistas, &res);
	if (n != 0)
		return -1;
	for (a = res; a && s < 0; a = a->ai_next) {
		struct pollfd p = { .events = POLLOUT };
		int error = 0, banderas;
		socklen_t largo = sizeof(error);

		if (!aia_locales && !es_publica(a->ai_addr))
			continue;
		s = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
		if (s < 0)
			continue;
		banderas = fcntl(s, F_GETFL, 0);
		fcntl(s, F_SETFL, banderas | O_NONBLOCK);
		if (connect(s, a->ai_addr, a->ai_addrlen) != 0) {
			p.fd = s;
			if (errno != EINPROGRESS || poll(&p, 1, plazo * 1000) != 1
			    || getsockopt(s, SOL_SOCKET, SO_ERROR, &error, &largo) != 0 || error) {
				close(s);
				s = -1;
				continue;
			}
		}
		fcntl(s, F_SETFL, banderas);
	}
	freeaddrinfo(res);
	if (s < 0)
		return -1;
	{
		struct timeval tv = { .tv_sec = plazo, .tv_usec = 0 };
#ifdef SO_NOSIGPIPE
		int uno = 1;

		setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &uno, sizeof(uno));
#endif
		setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
		setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	}
	n = snprintf(peticion, sizeof(peticion),
	             "GET %s HTTP/1.0\r\nHost: %s%s%s\r\nUser-Agent: nuvex-sondeo\r\nAccept: */*\r\n\r\n",
	             ruta, anfitrion, dos_puntos ? ":" : "", dos_puntos ? puerto_texto : "");
	datos = malloc(MAX_INTERMEDIO + 1);
	if (!datos || n <= 0 || n >= (int)sizeof(peticion) || write(s, peticion, (size_t)n) != n) {
		free(datos);
		close(s);
		return -1;
	}
	while (total < MAX_INTERMEDIO) {
		n = (int)read(s, datos + total, (size_t)(MAX_INTERMEDIO - total));
		if (n <= 0)
			break;
		total += n;
	}
	close(s);
	datos[total] = '\0';
	{
		unsigned char *separador = NULL;

		for (int i = 0; i + 3 < total; i++)
			if (memcmp(datos + i, "\r\n\r\n", 4) == 0) {
				separador = datos + i;
				break;
			}
		if (total >= MAX_INTERMEDIO || !separador
		    || sscanf((const char *)datos, "HTTP/1.%*d %d", &estado) != 1 || estado != 200) {
			free(datos);
			return -1;
		}
		n = total - (int)(separador + 4 - datos);
		memmove(datos, separador + 4, (size_t)n);
	}
	*cuerpo = datos;
	return n;
}

/*
 * Un intermedio de verdad: no es su propio emisor, es una autoridad y llega
 * por sí mismo a una raíz de las autoridades cargadas, con el nivel de
 * seguridad del saludo TLS. Así, aunque el motor lo cargue con las
 * autoridades, solo ayuda a construir cadenas que esas raíces ya aceptan.
 */
static int intermedio_valido(X509_STORE *autoridades, X509 *x, int nivel)
{
	X509_STORE_CTX *v;
	int ok;

	if (X509_check_issued(x, x) == X509_V_OK || X509_check_ca(x) <= 0)
		return 0;
	v = X509_STORE_CTX_new();
	ok = v && X509_STORE_CTX_init(v, autoridades, x, NULL)
	     && (X509_VERIFY_PARAM_set_auth_level(X509_STORE_CTX_get0_param(v), nivel), 1)
	     && X509_verify_cert(v) == 1 && sk_X509_num(X509_STORE_CTX_get0_chain(v)) >= 2;
	X509_STORE_CTX_free(v);
	ERR_clear_error();
	return ok;
}

/* Certificados de la respuesta: DER, PEM o PKCS#7 (.p7c). */
static STACK_OF(X509) *leer_certificados(const unsigned char *datos, int largo)
{
	STACK_OF(X509) *lista = sk_X509_new_null();
	const unsigned char *p = datos;
	X509 *x;

	if (!lista)
		return NULL;
	x = d2i_X509(NULL, &p, largo);
	if (x) {
		sk_X509_push(lista, x);
		return lista;
	}
	BIO *bio = BIO_new_mem_buf(datos, largo);

	while (bio && sk_X509_num(lista) < 8 && (x = PEM_read_bio_X509(bio, NULL, NULL, NULL)))
		sk_X509_push(lista, x);
	BIO_free(bio);
	ERR_clear_error();
	if (sk_X509_num(lista) > 0)
		return lista;
	p = datos;
	PKCS7 *p7 = d2i_PKCS7(NULL, &p, largo);

	if (p7 && OBJ_obj2nid(p7->type) == NID_pkcs7_signed && p7->d.sign && p7->d.sign->cert)
		for (int i = 0; i < sk_X509_num(p7->d.sign->cert) && i < 8; i++)
			sk_X509_push(lista, X509_dup(sk_X509_value(p7->d.sign->cert, i)));
	PKCS7_free(p7);
	ERR_clear_error();
	return lista;
}

/*
 * El intermedio que completa la cadena del servidor, verificado con las
 * mismas autoridades y la misma regla que el motor, o NULL.
 */
static X509 *completar(SSL_CTX *ctx, X509 *cert, STACK_OF(X509) *enviada)
{
	char *url = direccion_aia(cert);
	unsigned char *cuerpo = NULL;
	STACK_OF(X509) *candidatos = NULL;
	X509 *elegido = NULL;
	int largo;

	if (!url)
		return NULL;
	largo = descargar(url, &cuerpo);
	free(url);
	if (largo > 0)
		candidatos = leer_certificados(cuerpo, largo);
	free(cuerpo);
	for (int i = 0; candidatos && i < sk_X509_num(candidatos) && !elegido; i++) {
		X509 *c = sk_X509_value(candidatos, i);
		STACK_OF(X509) *intermedios = enviada ? sk_X509_dup(enviada) : sk_X509_new_null();
		X509_STORE_CTX *v = X509_STORE_CTX_new();

		/* Un autofirmado sería una autoridad nueva, no un intermedio. La
		 * cadena se verifica con el nivel de seguridad del saludo TLS. */
		if (intermedios && v
		    && intermedio_valido(SSL_CTX_get_cert_store(ctx), c, SSL_CTX_get_security_level(ctx))
		    && sk_X509_push(intermedios, c)
		    && X509_STORE_CTX_init(v, SSL_CTX_get_cert_store(ctx), cert, intermedios)
		    && X509_STORE_CTX_set_default(v, "ssl_server")
		    && (X509_VERIFY_PARAM_set_auth_level(X509_STORE_CTX_get0_param(v),
		                                         SSL_CTX_get_security_level(ctx)), 1)
		    && X509_verify_cert(v) == 1) {
			STACK_OF(X509) *cadena = X509_STORE_CTX_get0_chain(v);

			/* Solo si la cadena verificada pasa por él. */
			for (int j = 1; cadena && j < sk_X509_num(cadena); j++)
				if (X509_cmp(sk_X509_value(cadena, j), c) == 0)
					elegido = X509_dup(c);
		}
		X509_STORE_CTX_free(v);
		sk_X509_free(intermedios);
	}
	sk_X509_pop_free(candidatos, X509_free);
	ERR_clear_error();
	return elegido;
}

static const char *resolver(void)
{
	struct addrinfo pistas = { .ai_family = AF_INET, .ai_socktype = SOCK_STREAM };
	struct addrinfo *res = NULL;
	int r;

	memset(&destino, 0, sizeof(destino));
	destino.sin_family = AF_INET;
	destino.sin_port = htons((unsigned short)puerto);
	if (direccion) {
		return inet_pton(AF_INET, direccion, &destino.sin_addr) == 1 ? NULL : "error";
	}
	resolviendo = 1;
	alarm((unsigned)plazo + 4);
	r = getaddrinfo(host, NULL, &pistas, &res);
	if (r == 0) {
		/* Como el motor: la primera dirección IPv4. */
		destino.sin_addr = ((struct sockaddr_in *)res->ai_addr)->sin_addr;
		freeaddrinfo(res);
		resolviendo = 0;
		alarm(0);
		return NULL;
	}
	if (r == EAI_NONAME
#ifdef EAI_NODATA
	    || r == EAI_NODATA
#endif
	   ) {
		struct addrinfo cualquiera = { .ai_family = AF_INET6, .ai_socktype = SOCK_STREAM };

		res = NULL;
		r = getaddrinfo(host, NULL, &cualquiera, &res);
		resolviendo = 0;
		alarm(0);
		if (r == 0) {
			freeaddrinfo(res);
			return "soloIPv6";
		}
		/* Solo una respuesta negativa definitiva afirma que no existe. */
		if (r == EAI_NONAME
#ifdef EAI_NODATA
		    || r == EAI_NODATA
#endif
		   )
			return "noExiste";
		return "sinResolver";
	}
	resolviendo = 0;
	alarm(0);
	return "sinResolver";
}

/* Conexión TCP con plazo. Devuelve el socket o -1 con el motivo en *motivo. */
static int conectar(const char **motivo)
{
	int s = socket(AF_INET, SOCK_STREAM, 0);
	int banderas, error = 0;
	socklen_t largo = sizeof(error);
	struct pollfd p;
	struct timeval tv = { .tv_sec = plazo, .tv_usec = 0 };

	if (s < 0) {
		*motivo = "error";
		return -1;
	}
	banderas = fcntl(s, F_GETFL, 0);
	fcntl(s, F_SETFL, banderas | O_NONBLOCK);
	if (connect(s, (struct sockaddr *)&destino, sizeof(destino)) != 0) {
		if (errno != EINPROGRESS) {
			*motivo = errno == ECONNREFUSED ? "rechazada" : "sinRespuesta";
			close(s);
			return -1;
		}
		p.fd = s;
		p.events = POLLOUT;
		if (poll(&p, 1, plazo * 1000) != 1) {
			*motivo = "sinRespuesta";
			close(s);
			return -1;
		}
		getsockopt(s, SOL_SOCKET, SO_ERROR, &error, &largo);
		if (error) {
			*motivo = error == ECONNREFUSED ? "rechazada" : "sinRespuesta";
			close(s);
			return -1;
		}
	}
	fcntl(s, F_SETFL, banderas);
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
#ifdef SO_NOSIGPIPE
	int uno = 1;

	setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &uno, sizeof(uno));
#endif
	return s;
}

static SSL_CTX *contexto(void)
{
	SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());

	if (!ctx)
		return NULL;
	/* Sin SSL_CTX_set_default_verify_paths: solo las autoridades elegidas. */
	if (ca_file && !SSL_CTX_load_verify_locations(ctx, ca_file, NULL)) {
		SSL_CTX_free(ctx);
		return NULL;
	}
	if (intermedio) {
		/* Como el archivo que prepara el ayudante: autoridades + intermedio. */
		X509 *x = desde_base64(intermedio);
		int ok = x && intermedio_valido(SSL_CTX_get_cert_store(ctx), x, SSL_CTX_get_security_level(ctx))
		         && X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx), x) == 1;

		X509_free(x);
		if (!ok) {
			SSL_CTX_free(ctx);
			return NULL;
		}
	}
	if (!SSL_CTX_set_cipher_list(ctx, CIFRADOS)
	    || !SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION)) {
		SSL_CTX_free(ctx);
		return NULL;
	}
	return ctx;
}

static SSL *saludar(SSL_CTX *ctx, int s)
{
	SSL *ssl = SSL_new(ctx);

	if (!ssl)
		return NULL;
	SSL_set_fd(ssl, s);
	SSL_set_mode(ssl, SSL_MODE_AUTO_RETRY);
	SSL_set_tlsext_host_name(ssl, host);
	if (SSL_connect(ssl) != 1) {
		SSL_free(ssl);
		return NULL;
	}
	return ssl;
}

struct respuesta {
	int estado;
	/* La respuesta llegó entera: cierre limpio o tamaño anunciado completo. */
	int completa;
	char ubicacion[512];
	char cuerpo[MAX_RESPUESTA + 1];
};

/* Quita en el sitio la codificación por trozos (chunked) de un cuerpo de
 * `largo` bytes: las marcas de Fortinet pueden quedar partidas entre dos
 * trozos. Devuelve 0 si el cuerpo terminó con el trozo final vacío. */
static int deshacer_trozos(char *cuerpo, size_t largo)
{
	size_t lee = 0, escribe = 0;

	for (;;) {
		size_t tamano = 0;
		int digitos = 0;

		while (lee < largo && isxdigit((unsigned char)cuerpo[lee])) {
			if (tamano > MAX_RESPUESTA)
				return -1;
			tamano = tamano * 16 + (size_t)(isdigit((unsigned char)cuerpo[lee])
			                                 ? cuerpo[lee] - '0'
			                                 : tolower((unsigned char)cuerpo[lee]) - 'a' + 10);
			lee++;
			digitos++;
		}
		if (!digitos)
			return -1;
		/* Extensiones del trozo («;nombre=valor») hasta el fin de línea. */
		while (lee + 1 < largo && !(cuerpo[lee] == '\r' && cuerpo[lee + 1] == '\n'))
			lee++;
		if (lee + 1 >= largo)
			return -1;
		lee += 2;
		if (tamano == 0) {
			/* Cabeceras finales opcionales, hasta la línea vacía que cierra
			 * la respuesta: sin ella, la respuesta llegó cortada. */
			while (!(lee + 1 < largo && cuerpo[lee] == '\r' && cuerpo[lee + 1] == '\n')) {
				while (lee + 1 < largo && !(cuerpo[lee] == '\r' && cuerpo[lee + 1] == '\n'))
					lee++;
				if (lee + 1 >= largo)
					return -1;
				lee += 2;
			}
			cuerpo[escribe] = '\0';
			return 0;
		}
		if (tamano > largo - lee || largo - lee - tamano < 2)
			return -1;
		memmove(cuerpo + escribe, cuerpo + lee, tamano);
		escribe += tamano;
		lee += tamano;
		if (cuerpo[lee] != '\r' || cuerpo[lee + 1] != '\n')
			return -1;
		lee += 2;
	}
}

/* GET sin cookies ni credenciales. No sigue redirecciones. */
static int pedir(SSL_CTX *ctx, const char *ruta, struct respuesta *r)
{
	const char *motivo;
	char peticion[1024], anfitrion[300];
	char *datos = r->cuerpo, *fin, *linea;
	int s, n, total = 0;
	SSL *ssl;

	memset(r, 0, sizeof(*r));
	s = conectar(&motivo);
	if (s < 0)
		return -1;
	ssl = saludar(ctx, s);
	if (!ssl) {
		close(s);
		return -1;
	}
	{
		/* Otro saludo puede llegar a otro servidor (un balanceador): solo
		 * cuenta si presenta el mismo certificado ya aceptado. */
		X509 *otro = SSL_get1_peer_certificate(ssl);
		unsigned char d[32];
		unsigned int largo_d = 0;
		int mismo = otro && X509_digest(otro, EVP_sha256(), d, &largo_d) > 0
		            && largo_d == 32 && memcmp(d, huella_aceptada, 32) == 0;

		X509_free(otro);
		if (!mismo) {
			SSL_free(ssl);
			close(s);
			return -1;
		}
	}
	if (puerto == 443)
		snprintf(anfitrion, sizeof(anfitrion), "%s", host);
	else
		snprintf(anfitrion, sizeof(anfitrion), "%s:%d", host, puerto);
	n = snprintf(peticion, sizeof(peticion),
	             "GET %s HTTP/1.1\r\nHost: %s\r\nUser-Agent: Mozilla/5.0 SV1\r\n"
	             "Accept: */*\r\nConnection: close\r\n\r\n", ruta, anfitrion);
	if (SSL_write(ssl, peticion, n) != n)
		goto cerrar;
	int limpio = 0;

	while (total < MAX_RESPUESTA) {
		n = SSL_read(ssl, datos + total, MAX_RESPUESTA - total);
		if (n <= 0) {
			int e = SSL_get_error(ssl, n);

			limpio = e == SSL_ERROR_ZERO_RETURN
			         || (e == SSL_ERROR_SYSCALL && ERR_peek_error() == 0 && n == 0);
			break;
		}
		total += n;
	}
	datos[total] = '\0';
	if (sscanf(datos, "HTTP/1.%*d %d", &r->estado) != 1)
		r->estado = 0;
	fin = strstr(datos, "\r\n\r\n");
	if (fin) {
		long anunciado = -1;
		int por_trozos = 0;
		char *cl;

		*fin = '\0';
		for (cl = strstr(datos, "\r\n"); cl; cl = strstr(cl + 2, "\r\n"))
			if (strncasecmp(cl + 2, "Content-Length:", 15) == 0)
				anunciado = strtol(cl + 17, NULL, 10);
			else if (strncasecmp(cl + 2, "Transfer-Encoding:", 18) == 0)
				por_trozos = 1;
		long cuerpo = (long)(total - (fin + 4 - datos));

		if (!por_trozos)
			r->completa = total < MAX_RESPUESTA
			              && (anunciado >= 0 ? cuerpo >= anunciado : limpio);
		for (linea = strstr(datos, "\r\n"); linea; linea = strstr(linea + 2, "\r\n")) {
			if (strncasecmp(linea + 2, "Location:", 9) == 0) {
				char *v = linea + 11, *corte = strstr(v, "\r\n");
				size_t largo = corte ? (size_t)(corte - v) : strlen(v);

				while (*v == ' ' && largo) {
					v++;
					largo--;
				}
				if (largo >= sizeof(r->ubicacion))
					largo = sizeof(r->ubicacion) - 1;
				memcpy(r->ubicacion, v, largo);
				break;
			}
		}
		memmove(datos, fin + 4, (size_t)cuerpo + 1);
		/* Por trozos solo está entera si llegó el trozo final vacío; se busca
		 * en el cuerpo ya decodificado. Si no se puede decodificar, no está
		 * entera y el veredicto queda en duda, nunca en «no». */
		if (por_trozos)
			r->completa = total < MAX_RESPUESTA && limpio
			              && deshacer_trozos(datos, (size_t)cuerpo) == 0;
	} else {
		datos[0] = '\0';
	}
cerrar:
	SSL_shutdown(ssl);
	SSL_free(ssl);
	close(s);
	return 0;
}

/* Una línea con el certificado del servidor tal como lo ve el motor. */
static void informar(X509 *cert, STACK_OF(X509) *cadena, int aceptado, const char *via, long verificacion,
                     int nombre, const char *huella_hex, const char *intermedio_b64)
{
	char *sujeto_cn = nombre_campo(X509_get_subject_name(cert), NID_commonName);
	char *emisor_cn = nombre_campo(X509_get_issuer_name(cert), NID_commonName);
	char *emisor_o = nombre_campo(X509_get_issuer_name(cert), NID_organizationName);
	int primero = 0;

	printf("{\"fin\":false,\"cert\":{");
	fprintf(stdout, "\"aceptado\":%s,\"via\":\"%s\",\"verificacion\":%ld,\"nombre\":%s,"
	        "\"autofirmado\":%s,\"cadena\":%d,\"aia\":%s,\"noAntes\":%lld,\"noDespues\":%lld,\"huella\":\"%s\"",
	        aceptado ? "true" : "false", via, verificacion, nombre ? "true" : "false",
	        X509_check_issued(cert, cert) == X509_V_OK ? "true" : "false",
	        cadena ? sk_X509_num(cadena) : 0,
	        con_aia(cert) ? "true" : "false",
	        segundos(X509_get0_notBefore(cert)), segundos(X509_get0_notAfter(cert)),
	        huella_hex);
	campo_texto(stdout, "sujeto", sujeto_cn, &primero);
	campo_texto(stdout, "emisor", emisor_cn, &primero);
	campo_texto(stdout, "emisorOrganizacion", emisor_o, &primero);
	campo_texto(stdout, "intermedio", intermedio_b64, &primero);
	printf("}}\n");
	fflush(stdout);
	free(sujeto_cn);
	free(emisor_cn);
	free(emisor_o);
}

static int contiene(const char *texto, const char *buscado)
{
	return strcasestr(texto, buscado) != NULL;
}

static int uso(void)
{
	fprintf(stderr, "uso: nuvex-sondeo --host NOMBRE [--puerto N] [--ca-file ARCHIVO [--intermedio BASE64] | --trusted-cert HUELLA]\n"
	        "      nuvex-sondeo --ca-file ARCHIVO --comprobar-intermedio BASE64\n");
	return 2;
}

int main(int argc, char **argv)
{
	const char *motivo = NULL;
	SSL_CTX *ctx;
	SSL *ssl;
	X509 *cert;
	int s;
	unsigned char digest[SHA256LEN];
	unsigned int largo = 0;
	char huella_hex[2 * SHA256LEN + 1];
	const char *comprobar = NULL;

	for (int i = 1; i < argc; i += 2) {
		const char *a = argv[i];
		const char *v = i + 1 < argc ? argv[i + 1] : NULL;

		if (!v)
			return uso();
		if (strcmp(a, "--host") == 0)
			host = v;
		else if (strcmp(a, "--puerto") == 0)
			puerto = atoi(v);
		else if (strcmp(a, "--ca-file") == 0)
			ca_file = v;
		else if (strcmp(a, "--trusted-cert") == 0)
			huella = v;
		else if (strcmp(a, "--intermedio") == 0)
			intermedio = v;
		else if (strcmp(a, "--comprobar-intermedio") == 0)
			comprobar = v;
		else if (strcmp(a, "--aia-locales") == 0 && strcmp(v, "pruebas") == 0)
			aia_locales = 1;
		else if (strcmp(a, "--direccion") == 0)
			direccion = v;
		else if (strcmp(a, "--plazo") == 0)
			plazo = atoi(v);
		else
			return uso();
	}
	/* Sin red: lo usa nuvexctl.sh antes de entregar un intermedio al motor. */
	if (comprobar) {
		if (host || intermedio || huella || !ca_file)
			return uso();
		ctx = contexto();
		X509 *x = ctx ? desde_base64(comprobar) : NULL;
		int ok = x && intermedio_valido(SSL_CTX_get_cert_store(ctx), x, SSL_CTX_get_security_level(ctx));

		X509_free(x);
		SSL_CTX_free(ctx);
		return ok ? 0 : 1;
	}
	if (!host || !*host || strlen(host) > 253 || puerto < 1 || puerto > 65535 || plazo < 1 || plazo > 30)
		return uso();
	if (intermedio && !ca_file)
		return uso();
	signal(SIGALRM, sin_respuesta_dns);
	signal(SIGPIPE, SIG_IGN);

	etapa("buscar");
	motivo = resolver();
	if (motivo) {
		printf("{\"fin\":true,\"red\":\"%s\"}\n", motivo);
		return 0;
	}
	s = conectar(&motivo);
	if (s < 0) {
		printf("{\"fin\":true,\"red\":\"%s\"}\n", motivo);
		return 0;
	}

	etapa("certificado");
	ctx = contexto();
	if (!ctx) {
		close(s);
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"configuracion\"}\n");
		return 0;
	}
	ssl = saludar(ctx, s);
	if (!ssl) {
		unsigned long e = ERR_peek_last_error();
		const char *razon = e ? ERR_reason_error_string(e) : NULL;

		close(s);
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"fallo\"");
		if (razon) {
			printf(",\"tlsError\":");
			json_texto(stdout, razon);
		}
		printf("}\n");
		return 0;
	}
	cert = SSL_get1_peer_certificate(ssl);
	if (!cert) {
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"sinCertificado\"}\n");
		return 0;
	}

	/* La regla de ssl_verify_cert. */
	long verificacion = SSL_get_verify_result(ssl);
	int nombre = X509_check_host(cert, host, 0, 0, NULL) == 1;
	int por_autoridad = verificacion == X509_V_OK && nombre;
	int por_huella = 0;

	if (X509_digest(cert, EVP_sha256(), digest, &largo) > 0 && largo == SHA256LEN) {
		for (int i = 0; i < SHA256LEN; i++)
			sprintf(&huella_hex[2 * i], "%02x", digest[i]);
		huella_hex[2 * SHA256LEN] = '\0';
		por_huella = huella && strlen(huella) >= 2 * SHA256LEN
		             && memcmp(huella_hex, huella, 2 * SHA256LEN) == 0;
	} else {
		huella_hex[0] = '\0';
	}
	int aceptado = por_autoridad || por_huella;

	if (aceptado)
		memcpy(huella_aceptada, digest, sizeof(huella_aceptada));
	STACK_OF(X509) *enviada = X509_chain_up_ref(SSL_get_peer_cert_chain(ssl));

	informar(cert, enviada, aceptado, por_autoridad ? "autoridad" : por_huella ? "huella" : "ninguna",
	         verificacion, nombre, huella_hex, NULL);
	SSL_shutdown(ssl);
	SSL_free(ssl);
	close(s);

	/* Falta el intermedio: se completa solo si queda demostrado. */
	if (!aceptado && ca_file && nombre && (verificacion == 20 || verificacion == 21) && con_aia(cert)) {
		etapa("completar");
		X509 *x = completar(ctx, cert, enviada);
		char *texto = x ? a_base64(x) : NULL;

		if (texto) {
			aceptado = 1;
			memcpy(huella_aceptada, digest, sizeof(huella_aceptada));
			informar(cert, enviada, 1, "intermedio", X509_V_OK, nombre, huella_hex, texto);
		}
		free(texto);
		X509_free(x);
	}
	sk_X509_pop_free(enviada, X509_free);
	X509_free(cert);

	if (!aceptado) {
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"ok\"}\n");
		return 0;
	}

	etapa("reconocer");
	struct respuesta *info = calloc(1, sizeof(*info));
	struct respuesta *login = calloc(1, sizeof(*login));
	int con_info = 0, con_login = 0;

	if (!info || !login)
		return 3;
	if (pedir(ctx, "/remote/info", info) == 0 && info->estado == 200
	    && contiene(info->cuerpo, "<info") && contiene(info->cuerpo, "<api"))
		con_info = 1;
	if (pedir(ctx, "/remote/login", login) == 0) {
		if (login->estado >= 300 && login->estado < 400 && strstr(login->ubicacion, "/remote/login"))
			con_login = 1;
		else if (login->estado == 200
		         && (contiene(login->cuerpo, "/remote/") || contiene(login->cuerpo, "fortinet")
		             || contiene(login->cuerpo, "ftnt")))
			con_login = 1;
	}
	const char *fortinet;

	if (con_info || con_login)
		fortinet = "si";
	else if (info->completa && login->completa
	         && ((info->estado >= 200 && info->estado < 300) || (info->estado >= 400 && info->estado < 500))
	         && ((login->estado >= 200 && login->estado < 300) || (login->estado >= 400 && login->estado < 500)))
		/* Dos respuestas HTTP enteras, sin redirecciones ni errores del
		 * servidor y sin señales de Fortinet: es otra cosa. */
		fortinet = "no";
	else
		fortinet = "dudoso";
	printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"ok\",\"fortinet\":\"%s\",\"senales\":[%s%s%s]}\n",
	       fortinet, con_info ? "\"info\"" : "", con_info && con_login ? "," : "",
	       con_login ? "\"login\"" : "");
	free(info);
	free(login);
	SSL_CTX_free(ctx);
	return 0;
}
