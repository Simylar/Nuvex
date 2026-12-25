# Arquitectura, permisos y operación de Nuvex

Este documento describe la implementación del árbol de trabajo de Nuvex. No sustituye
la guía de publicación ni promete ejecución durante la suspensión física de
macOS.

## Componentes y límites de confianza

| Componente | Responsabilidad | Privilegio y datos |
| --- | --- | --- |
| App `Nuvex` | Interfaz, estado, Gmail, Llavero y coordinación | Sesión del usuario; no es root |
| `nuvex` | CLI para Terminal, Codex y Claude Code | No recibe contraseñas; el OTP entra por stdin |
| Socket Unix | Protocolo JSON por líneas | Carpeta 0700, socket 0600, mismo UID y ejecutable oficial |
| `nuvexctl.sh` | Lista, conecta, detiene y aplica perfiles; genera el ayudante y su instalador | Acciones acotadas; nunca guarda la contraseña |
| `nuvex-config` | Valida y guarda `profiles.json`; entrega contraseña y código al ayudante | Sesión del usuario; secretos solo por tuberías, sin argumentos ni disco |
| Ayudante de red | Ejecuta el motor y operaciones de red necesarias | Instalado como root; valida perfiles, hashes y acciones |
| `openfortivpn` | Túnel Fortinet SSL VPN | Recibe contraseña y OTP por tubería privada |
| Gmail API | Encuentra el OTP y puede mover el correo usado a la papelera | OAuth `gmail.readonly` por defecto, `gmail.modify` opcional; cliente del propio usuario |

La interfaz no llama directamente a operaciones privilegiadas. El ayudante no
expone una API general y el socket de automatización no acepta binarios
arbitrarios del mismo usuario.

### Sin herramientas de desarrollo

En una Mac sin las herramientas de Apple, `/usr/bin/python3`, los compiladores
y otros programas de `/usr/bin` son lanzadores que solo ofrecen instalarlas.
Nada de lo que se ejecuta en uso normal puede llamarlos: `nuvex-config`
sustituyó en 4.0.1 a los dos scripts de Python, y el instalador toma su bloqueo
con `/usr/bin/perl`, que macOS incluye (también lo usa `shasum`). `tests/test_nuvexconfig.py` lo comprueba con
`DEVELOPER_DIR=/no/existe`. La huella de las conexiones es la misma que
calculaba Python, así que el cambio por sí solo no invalida un ayudante.

### Entorno reforzado

La app, `nuvex`, `nuvex-config` y `nuvex-sondeo` se firman con
`--options runtime`: macOS ignora `DYLD_INSERT_LIBRARIES` y no deja adjuntar un
depurador. La app y el sondeo llevan además
`com.apple.security.cs.disable-library-validation`, porque Sparkle y OpenSSL no
están firmados por el mismo equipo de Apple. `openfortivpn` conserva su firma
ad hoc: se ejecuta desde una carpeta de root, con su hash fijado en el ayudante
y el entorno que limpia `sudo`. `build.sh` se detiene si falta y
`tests/test_firma.sh` intenta insertar una biblioteca ajena. No equivale a la
notarización.

### Capas dentro de la app

`VPNModel` publica el estado en el hilo principal y aplica efectos.
`VPNModel.swift` contiene solo el estado publicado y el arranque; cada tarea
vive en su extensión:

| Archivo | Responsabilidad |
| --- | --- |
| `VPNModel+Estado.swift` | Sondeo con `list`, vigencia de cada respuesta, transiciones, reconciliación tras cambios de red y estados dudosos |
| `VPNModel+Conexion.swift` | Requisitos para conectar, inicio del intento y resolución de su resultado |
| `VPNModel+Detencion.swift` | Cancelar un intento y desconectar, con plazo, reintento y confirmación compartida |
| `VPNModel+Recuperacion.swift` | Recuperación automática de una caída confirmada |
| `VPNModel+Codigo.swift` | Enlace de la ventana del código con Gmail y la cuenta de Google; lo aprendido de cada intento |
| `VPNModel+Ayudante.swift` | Preparación del ayudante de red |
| `VPNModel+Configuracion.swift` | Carga, guardado y restauración de conexiones |
| `VPNModel+Avisos.swift` | VoiceOver, aviso general, caídas, autoría de asistentes y apertura de la corrección |

Swift no deja que una extensión de otro archivo use miembros `private`, así
que el estado interno es visible en el módulo. `tests/test_modelo_encapsulado.sh`
conserva la regla anterior: fuera de esos archivos nadie lee el estado que era
privado, nadie escribe el que era de solo lectura ni llama a pasos internos.

Las decisiones viven en tipos de dominio sin AppKit ni procesos, que
`tests/test_dominio.sh` prueba sin la Mac:

- `SeguimientoCaidas` convierte consultas sucesivas en eventos: túnel activo
  o caída confirmada. Una desconexión pedida o un intento en curso nunca
  cuentan como caída.
- `ResolucionIntento` decide qué significa el final de un proceso de conexión
  según lo ocurrido mientras tanto: cancelación, intento posterior o consulta
  que ya confirmó el túnel.
- `CoordinadorGuardado` escribe perfiles, contraseñas y vínculos fuera del hilo
  principal y devuelve una salida (guardado, revertido o fallido) que el
  modelo aplica.

`CuentaGoogle` escribe y borra su entrada del Llavero fuera del hilo
principal, una operación a la vez. Mientras dura, no se inicia sesión ni se
cambia el cliente.

## Flujo de conexión y código

1. Nuvex valida que el perfil, la contraseña y el ayudante estén listos.
2. Lee la contraseña del Llavero; la confirmación inicial con Touch ID se
   comparte para Nuvex, no para otros procesos.
3. Inicia `nuvexctl connect` y entrega la contraseña por stdin.
4. El motor emite `NUVEX_OTP_REQUIRED` si necesita un segundo factor.
5. Se abre un panel flotante, por debajo de menús y alertas, redimensionable y
   limitado al `visibleFrame` de la pantalla activa. Su contenido puede desplazarse;
   **Código…** en la fila trae al frente la misma ventana sin crear otra solicitud.
6. Compiten tres fuentes: entrada manual, `nuvex codigo` y Gmail. La primera
   respuesta válida cierra las demás.
7. El intento se confirma consultando de nuevo el estado del túnel. No se
   considera conectado solo porque el proceso haya terminado con código cero.

El ayudante privilegiado admite una sola orden de inicio o detención por cuenta
y conexión a la vez (`HELPER_VERSION=4`). Cada orden toma con `/usr/bin/lockf`
el bloqueo del núcleo sobre `operacion.lock` en `/var/run/nuvex/<uid>/<conexión>`;
el sistema lo libera aunque el proceso que lo tiene muera. Bajo el bloqueo, el
inicio comprueba que no haya túnel activo, lanza el motor, espera hasta 5 s a
que `ps` lo muestre con la ruta del motor y lo registra; un motor que no se
reconoce se detiene. El PID vuelve al inicio desde esa misma operación
bloqueada, y cada motor escribe en su propio registro (`motor.<pid>.log`). La
espera del túnel ocurre fuera del bloqueo: en cada vuelta el inicio comprueba
que su motor sigue registrado, vivo, con la ruta del motor y con la hora de
inicio leída al registrarlo (un PID reciclado no lo suplanta), así que un
vigilante cuyo intento se detuvo no adopta el siguiente ni lee su «Tunnel is
up». Los pasos internos se rechazan si no los invoca `lockf`. Si el bloqueo no
se obtiene en 30 s, la orden termina con «otra operación sobre esta VPN sigue en
curso».

La app identifica cada intento con un UUID (`connect … --intento ID`, que llega
al ayudante como `start ID`). Cancelar ejecuta `stop … --intento ID`: deja ese
intento vetado (aunque su inicio aún no haya tomado el bloqueo, en cuyo caso
termina con el código 8 sin arrancar el motor) y detiene el motor solo si es el
de ese intento. Los vetos sin usar caducan a los 10 minutos. `stop` sin
identificador conserva el comportamiento de **Desconectar**. Solo después la
app consulta `list`: la cancelación se anuncia si el túnel no quedó activo; si
sigue activo se pide detenerlo una vez más y, si tampoco se confirma, la
cancelación queda como no confirmada. Con el túnel caído, la fila muestra «No se
pudo confirmar la cancelación»; con el túnel activo, la fila muestra la conexión
real y el aviso general lo explica, y una solicitud de Terminal que esperaba ese
intento recibe `cancelada`, no un éxito.

Si el servidor rechaza la verificación después de pedir el código, Nuvex compara
cuándo lo pidió con la hora en que Gmail recibió el correo (o, si se escribió a
mano, con cuándo se envió). Pasado el plazo por defecto de Fortinet, 60 s, el
retraso se presenta como causa probable con la demora y **Reintentar**: «El
correo con el código llegó tarde» si se conoce la hora del correo, o el título
genérico con el tiempo transcurrido si se escribió a mano. La hora de Gmail se
descarta si no es coherente con los relojes de la Mac (más de 30 s antes de
pedirse o después de usarse). Para el protocolo 2 sigue siendo
`autenticacion_rechazada`.

Las tres fuentes usan `ExtractorCodigo.normalizar`: retira separadores de una
agrupación numérica y conserva los guiones de códigos alfanuméricos, incluidos
los extraídos por un patrón personalizado. Los controles internos se rechazan
en vez de transformarse silenciosamente en otro código.

### Confianza en el certificado del servidor

Cada perfil elige una sola forma de confiar en el servidor, y el motor solo usa
esa:

| Opción (`trust`) | Argumento del motor | Qué acepta |
| --- | --- | --- |
| Verificar automáticamente (`system`) | `--ca-file=/etc/ssl/cert.pem` | Una cadena hasta una autoridad pública incluida en macOS y un nombre que coincide con el servidor |
| Verificar automáticamente, con la cadena completada (`intermediate:<DER en base64>`) | `--ca-file=/var/run/nuvex/<uid>/<id>/autoridades.pem` | Lo mismo que `system`, con un intermedio que el servidor no envía y que Nuvex verificó al guardarlo. El ayudante escribe ese archivo en cada inicio: `/etc/ssl/cert.pem` de ese momento más el intermedio |
| Huella (`sha256:<hex>`) | `--trusted-cert=<hex>` | Solo el certificado con esa huella SHA-256 exacta |

El motor incluido no carga las rutas por defecto de OpenSSL
(`SSL_CTX_set_default_verify_paths`). Esas rutas dependen de la máquina que
compiló el motor (`OPENSSLDIR`) y de `SSL_CERT_FILE`/`SSL_CERT_DIR`, así que el
mismo perfil confiaría en autoridades distintas en cada Mac, y una huella no
sería exclusiva: un certificado válido para otra autoridad también se aceptaría.
Sin `--ca-file` no hay autoridades y solo la huella puede validar el servidor.
Los certificados añadidos al Llavero no se usan. `tests/test_motor_confianza.sh`
lo comprueba con una copia del motor y un servidor TLS local.

Un intermedio guardado no añade autoridades: el motor no usa
`X509_V_FLAG_PARTIAL_CHAIN`, así que la cadena tiene que terminar en una raíz
autofirmada del archivo del sistema. `nuvex-config` solo comprueba la forma
(un certificado en base64 canónico cuyo emisor no es él mismo, comparando
bytes); la comprobación que cuenta la hace OpenSSL: al generar el ayudante,
`nuvexctl.sh` pregunta a `nuvex-sondeo --comprobar-intermedio` si no es su
propio emisor, si es una autoridad y si llega a una raíz de `/etc/ssl/cert.pem`
con el nivel de seguridad de TLS. Si no, esa conexión queda fuera del ayudante
(«el certificado intermedio guardado ya no es válido») y las demás se preparan
igual. Así el intermedio solo ayuda a construir una cadena que las
autoridades del sistema ya aceptarían. El perfil lo guarda dentro de
`trust`, así que la huella de configuración del ayudante lo cubre y viaja con
las copias y exportaciones. La antigua opción `bundle` («Certificado incluido
(Prepa)», un conjunto fijo de autoridades con el intermedio RapidSSL TLS RSA CA
G1) desaparece: `nuvex-config` la convierte al leer, guardar o importar en
`intermediate:` con ese intermedio, y el paquete ya no incluye
`prepa-ca-bundle.pem`; la instalación completa del ayudante lo retira de
`/Library/PrivilegedHelperTools/Nuvex`.

El motor conecta por IPv4: usa la primera dirección IPv4 del nombre. El alta y
Ajustes no guardan una dirección IPv6 nueva. Una conexión ya guardada o
importada con IPv6 no invalida la configuración ni impide cambiar sus otros
datos, pero Ajustes la señala siempre y no ofrece conectarla.

### Comprobación del servidor antes de conectar

Al escribir el servidor en el alta o en una conexión de Ajustes, la app lo
comprueba sin credenciales ni privilegios con `nuvex-sondeo`, un ejecutable
pequeño que se compila con `build.sh` junto al motor, enlazado a sus mismas
bibliotecas de OpenSSL (`Nuvex/Sondeo/nuvex-sondeo.c`). No forma parte del
ayudante ni de su huella.

1. **Leer** (`LecturaServidor`): una dirección pegada del navegador se queda en
   servidor y puerto. Se descartan usuario, contraseña, parámetros y
   fragmento; `/remote/…` se ignora y una ruta de un solo segmento se propone
   como grupo de acceso, rellenado y señalado en Opciones del servidor si el
   campo estaba vacío. El esquema solo sirve para reconocerla: nunca se
   contacta por `http://`. Se aplica al pegar, al salir del campo y al pulsar
   Conectar o Guardar, no mientras se teclea.
2. **Encontrar**: resuelve el nombre solo por IPv4 y usa la primera dirección,
   como el motor, y conecta con plazo. Distingue «no existe» (con red
   disponible según `NWPathMonitor`), «solo IPv6», «no se pudo resolver»,
   «rechazada» y «sin respuesta». Si no se escribió puerto y el 443 no
   responde, prueba el 10443 y propone **Usar el puerto 10443** solo si ahí
   hay una VPN Fortinet con un certificado aceptado.
3. **Confiar**: repite el saludo del motor (TLS 1.2 o superior, sus cifrados,
   SNI, solo las autoridades de `--ca-file` o la huella tal como la guarda el
   perfil) y su regla de aceptación. Informa del resultado de la verificación, si el nombre
   coincide, emisor, validez, huella, si la cadena llegó incompleta (código
   20/21 con un solo certificado y AIA) o si es de fábrica de Fortinet.
   Con `--intermedio`, añade a las autoridades el intermedio guardado, como
   el archivo que prepara el ayudante.
3b. **Completar**: si la cadena no llega a una autoridad (20/21), el nombre
   coincide y el certificado indica una dirección `http://` de caIssuers, pide
   ese archivo (HTTP/1.0, sin cookies ni redirecciones, 64 KB como máximo, con
   un único plazo para resolver, conectar y leer) y acepta DER, PEM o PKCS#7.
   Solo contacta direcciones públicas: nunca la propia Mac, la red privada,
   enlace local ni multidifusión, en IPv4 o IPv6, porque esa dirección la
   elige un certificado que aún no es de confianza. Un candidato autofirmado o
   que no es autoridad se descarta; el resto se da por bueno solo si
   `X509_verify_cert` con propósito de servidor TLS y el nivel de seguridad
   del saludo construye la cadena hasta las autoridades cargadas pasando por
   él. Entonces informa `via:
   "intermedio"` con el certificado en base64 y sigue con Reconocer.
4. **Reconocer**: solo con el certificado aceptado, `GET /remote/info` y
   `GET /remote/login`, sin cookies, credenciales ni redirecciones, y cada
   conexión debe presentar el mismo certificado ya aceptado. Es
   FortiGate si `/remote/info` devuelve `<info><api …>` o `/remote/login`
   redirige a sí mismo o menciona Fortinet; «no es una VPN Fortinet» exige
   dos respuestas HTTP completas, 2xx o 4xx, sin esas señales: una
   redirección, un error del servidor o una respuesta cortada son dudosos y
   solo avisan. «No existe» exige una respuesta negativa definitiva del DNS
   también para IPv6; cualquier otro fallo es «no se pudo resolver».

`VerificacionServidor` coordina el sondeo fuera de `VPNModel`: espera 0,7 s
tras la última tecla, cancela la comprobación anterior y detiene su proceso,
comparte resultados cinco minutos entre formularios, repite al pulsar
Conectar un resultado más antiguo y los descarta si cambian el servidor, la
confianza o la red (cualquier cambio de ruta o de interfaces). El sondeo se ejecuta sin variables de entorno heredadas y
con un límite de 20 s; sin resultado, el estado es «No se pudo comprobar
ahora» y no se guarda. En el entorno aislado no se contacta con nadie.

Un certificado rechazado de fábrica, autofirmado o de una autoridad propia
(códigos 2, 18, 19, 20 y 21, salvo un intermedio que falta) lleva una
`FichaCertificado` con su huella. La vista ofrece confiar en ella: la conexión
pasa a `sha256:<huella>`, la confianza por huella ya existente, y se repite la
comprobación. Mientras falte esa decisión, `pideDecision` detiene Conectar y
Guardar antes de la autorización. Con una huella guardada, un certificado
distinto se presenta como «cambió» con ambas huellas; el motor lo rechaza y
`Fallo.conHuellaFijada` lo explica igual en la fila. Nada cambia la huella sin
una acción de la persona.

Conectar (alta) y Guardar con un servidor o confianza cambiados (Ajustes)
esperan la comprobación en curso, o la adelantan si aún esperaba a que se
terminara de escribir. Solo dos fallos seguros detienen la acción antes del
diálogo de administrador: el nombre no existe con red disponible, o responde
con un certificado válido pero no es una VPN Fortinet. Ese fallo se vuelve a
comprobar en cada pulsación, por si era pasajero. Cualquier otro resultado,
certificados rechazados incluidos, avisa con su causa y deja continuar; el
motor repite siempre su propia validación.

Un intermedio completado se aplica solo: el veredicto lleva
`trustCompletada` y el alta o Ajustes cambian la confianza de «system» (o de
otro intermedio, si el servidor lo renovó) a `intermediate:…`, con «VPN
Fortinet encontrada · Nuvex completó el certificado del servidor.». Nunca
sustituye una huella, y vuelve a «system» si cambia el servidor.
`VerificacionServidor` guarda el mismo resultado para la confianza nueva, así
que el cambio no repite la comprobación. En Opciones del servidor sigue siendo
«Verificar automáticamente».

`tests/test_sondeo.sh` compara el sondeo con una copia del motor sobre
servidores HTTPS de 127.0.0.1 (válido, intermedio que falta, caducado, otro
nombre, otra autoridad, de fábrica con y sin huella, comodín, web normal,
puerto cerrado y servidor mudo) y la cadena completada con un servidor HTTP
local que publica el intermedio (DER o PKCS#7), la raíz, un intermedio ajeno,
uno con RSA de 1024 bits o nada: el motor acepta con el archivo que prepara el
ayudante y rechaza sin él o con el débil. Para contactar ese servidor local,
las pruebas pasan `--aia-locales pruebas`, que la app nunca usa. `tests/test_verificacion_servidor.sh` prueba
la lectura, cada veredicto, la espera de Conectar y el lector de la app con el
sondeo real en local.

### Lector de Gmail

- Qué pidió cada servidor se aprende al conectar: `conectarProceso` avisa al
  ver `NUVEX_OTP_REQUIRED` y se registra si el intento sigue vigente. «Sin
  código» se registra cuando una consulta `list` confirma el túnel de ese mismo
  intento (o ya lo había confirmado), nunca por el código cero del proceso. Se guarda en
  `codigoServidor` de `ajustes.json`, por conexión y con el servidor normalizado;
  `AjustesApp.seccionCodigo` decide la sección de Ajustes. Sin cambios en el
  perfil, el motor ni el ayudante.
- Sin lector configurado y con una cuenta de Google utilizable,
  `SolicitudCodigo` recibe `.descubrir`: espera el correo de FortiToken con
  `ConfigCorreo.descubrimiento` (60 s), entra en la atribución de solicitudes
  abiertas y solo rellena el campo. El origen del mensaje se entrega (y puede
  ir a la papelera) solo si la persona acepta leer Gmail en esa conexión.
  Rechazarla (`lecturaRechazada`) detiene la búsqueda para ese servidor.
- `enviarCorreoPapelera` vive en `ajustes.json`, desactivado de serie y sin
  ampliar el alcance de sesiones existentes. `CuentaGoogle` guarda los scopes
  concedidos en el Llavero; su ausencia en datos antiguos equivale a solo lectura.
  La solicitud de modificación requiere una decisión explícita desde Ajustes.
- `EntregaCodigo` conserva el origen solo cuando se envía el código encontrado.
  `UsoCorreoGmail` pertenece a un intento. Tras la entrega y el éxito del proceso,
  habilita una consulta nueva del túnel, identificada por la revisión de esa
  entrega. Cancelar, fallar o agotar la confirmación invalida el uso. Las consultas
  anteriores a esos requisitos, de otro intento o de una entrega reemplazada no
  autorizan mover el correo aunque sus respuestas lleguen después.
- Un estado desconectado o un perfil ausente en una consulta vigente cancela el
  uso pendiente. El propio uso impone un plazo de 30 segundos con reloj continuo
  después del éxito del proceso, aunque el estado público ya estuviera conectado.
- Después de confirmar, `CuentaGoogle` vuelve a comprobar la opción y la sesión
  antes de `POST messages/{id}/trash`. Cambiar de cuenta o sesión invalida la
  referencia. No hay borrado definitivo, cola persistente ni reintentos de
  traslado. Un fallo se muestra en Códigos por correo sin cambiar el estado VPN.
- La preparación diferencia lector no configurado de cuenta ausente, Llavero
  inaccesible, sesión caducada, inicio OAuth pendiente y remitente vacío. La
  ventana muestra el problema desde la primera solicitud, ofrece la acción
  correspondiente y permite seguir escribiendo el código manualmente.
- La consulta combina remitente, asunto opcional y el inicio del intento con
  30 segundos de margen por el redondeo de Gmail.
- Se examinan hasta diez candidatos y se elige el más reciente por
  `internalDate`, no por el orden incidental de procesamiento.
- En paralelo a la consulta se listan los 25 mensajes más recientes, por el
  retraso del índice de búsqueda. Sus cabeceras (`format=metadata`) se piden en
  lotes de `LectorGmail.cabecerasPorLote` (5): Gmail responde 429 si una cuenta
  supera sus peticiones simultáneas. Las cabeceras leídas se guardan en memoria
  por sesión de Google (`cabecerasConocidas`, hasta 500) y no se repiten entre
  sondeos ni conexiones. Las desconocidas se piden en el orden de la lista
  (del más nuevo al más antiguo); tras un lote con un mensaje anterior al
  intento, el resto espera al sondeo siguiente. Cada sondeo pide al menos un
  lote, así que ningún reciente queda sin revisar aunque Gmail no listara en
  orden. Un mensaje cuya fecha no se vio nunca se descarta. Si el sondeo
  encuentra un código, antes de entregarlo se piden los restantes
  (`hastaElFinal`): uno fuera de orden podría traer otro código y
  `AtribucionCodigo` debe verlos todos. Con la caché, normalmente no hace
  falta ninguna petición.
- Ante un error de sesión, permiso o cuenta en una cabecera, el sondeo se
  detiene sin reintentar. Las frenadas sin `Retry-After` se repiten una a una
  tras medio segundo; con `Retry-After`, el plazo lo aplica la espera general,
  que recibe el error con el plazo más largo del lote.
  Si alguna sigue sin leerse, el sondeo falla entero aunque la consulta
  filtrada tenga un código: ese reciente podría traer otro y la atribución
  dejaría de ser segura.
- Se recorren árboles MIME `multipart/*`. Las partes `text/plain` se prueban
  primero y, si no contienen un código, se prueba HTML; si Gmail entrega el
  texto con `attachmentId`, se obtiene mediante `messages.attachments.get`. El
  cuerpo acumulado está limitado a 256 KiB.
- La extracción requiere un patrón explícito o un OTP inequívoco. No se
  registran contenido, dirección, asunto ni código.
- Un ID de mensaje usado se conserva en memoria durante la sesión para no
  reutilizarlo. El filtro temporal evita correos antiguos después de reiniciar.
- Un sondeo correcto espera 1 s durante los primeros 20 s (`SoporteGmail.sondeoAgil`), cuando suele llegar el código, y después 3, 5 y 8 segundos. Cada sondeo cuesta dos listas más las cabeceras aún desconocidas: normalmente un lote, varios si ninguno es anterior al intento o en la revisión final antes de entregar un código. Reanudar una búsqueda reinicia el tramo de 1 s dentro del límite total de la solicitud. Un mensaje del remitente que aún no muestra el código (Gmail puede listarlo antes de propagar sus partes MIME) se relee al menos tres veces y durante 10 s (`RegistroInspeccionGmail.margenSinCodigo`, medidos con `ContinuousClock` para que un ajuste de la hora no lo cambie) antes de excluirlo, sea cual sea el ritmo de consulta. Red, cuota y errores 5xx
  aplican backoff exponencial truncado y jitter. `Retry-After` se respeta sin
  acortarlo; el límite total de la operación evita esperas ilimitadas.
- 401 invalida solo el token de acceso. La renovación OAuth está serializada
  para que dos conexiones no usen el refresh token simultáneamente. Cerrar la
  sesión o reemplazar el cliente cancela la renovación y descarta respuestas
  tardías antes de revocar el token.
- Todos los consumidores de una renovación comparten también la traducción de
  errores. Retirar una tarea ya terminada no invalida la sesión: la vigencia se
  comprueba por su identidad, y una respuesta antigua no vuelve a guardar tokens
  ni cambia el estado de otro inicio OAuth.
- La cuenta se carga fuera del actor principal. Durante esa consulta no se
  reemplaza ni borra la cuenta, no se inicia OAuth y la renovación espera su
  resultado; cancelar el consumidor no cancela la lectura compartida. Las
  muestras pueden inyectar una lectura inmediata sin usar el Llavero real.
- Se solicita lectura inicial sin interacción. En macOS 27.2 el Llavero
  clásico mostraba la petición de autorización pese a
  `LAContext.interactionNotAllowed` y a `kSecUseAuthenticationUIFail`
  (comprobado en la Mac el 1 de diciembre de 2026: tras actualizar, el diálogo
  aparecía al arrancar). Solo lo evita `SecKeychainSetUserInteractionAllowed(false)`,
  que afecta a todo el proceso; `PuertaInteraccionLlavero` (ver «Almacén») lo
  aplica únicamente durante cada operación silenciosa. No se modifican ACL,
  credenciales ni el backend.
- Errores permanentes (sesión revocada, cliente inválido, scope o API) detienen
  el sondeo y muestran una acción concreta; los transitorios siguen hasta el
  límite configurado.

## Automatización: Codex y Claude Code

La integración usa tres piezas deliberadamente pequeñas:

1. El CLI local `nuvex`, con salida humana o JSON, motivos y códigos de salida
   estables, timeouts y diagnóstico.
2. Una habilidad `nuvex-vpn/SKILL.md` instalada en `~/.codex/skills` y
   `~/.claude/skills`, que enseña descubrimiento, permisos y recuperación.
3. Reglas opcionales, explícitas y revocables que sacan únicamente
   `~/.local/bin/nuvex` del sandbox de Bash: un archivo propio de Codex y dos
   entradas acotadas en los ajustes de Claude Code.

No se añade MCP: las capacidades son acciones locales, acotadas y ya tienen un
contrato CLI seguro. Mantener además un servidor MCP duplicaría transporte,
autorización y ciclo de vida sin exponer una capacidad nueva. Los servidores
MCP locales también necesitarían configuración y una política de herramientas;
no resolverían la suspensión real ni la ausencia de una sesión iniciada.

**Configurar** instala o actualiza el comando y las habilidades detectadas,
crea únicamente las reglas acotadas de los agentes cuya habilidad quedó bajo
gestión de Nuvex, activa el inicio con la sesión y ejecuta el diagnóstico real.
No reemplaza ni autoriza una habilidad ajena. Después de una actualización,
solo sincroniza las habilidades que ya administraba y no concede permisos
nuevos. Cada petición lleva un identificador opaco de operación para
correlacionar el registro; clientes anteriores del protocolo 2 siguen siendo
compatibles.

Cuando el sandbox del agente impide abrir apps o acceder al socket, el CLI sale
con código 7. Desde Ajustes, la persona puede autorizar una regla persistente
para la ruta exacta del CLI. Codex la ejecuta fuera del sandbox por prefijo;
Claude Code combina `permissions.allow` con `sandbox.excludedCommands`. Nuvex
preserva las demás reglas, no habilita modos globales y permite revocar lo que
añadió.

## Almacén cifrado de secretos

Sin firma de Apple, macOS asocia cada entrada del Llavero a la huella de la
compilación que la creó, y tras cada actualización pide permiso de nuevo por
cada entrada. Desde la 4.0, las contraseñas y la sesión de Google viven en
`~/.config/nuvex/secretos.json` (0600, carpeta 0700), cifradas con AES-GCM
(CryptoKit) y una clave maestra de 256 bits guardada en el Llavero como
servicio `nuvex-almacen`, cuenta `clave-maestra`. Tras actualizar, macOS pide
permiso una sola vez, para la clave.

- `LlaveroSistema` (en `AlmacenSecretos.swift`) conserva la forma de las
  funciones del Llavero: las contraseñas genéricas `nuvex.*` van al almacén y el
  resto llega a `LlaveroBase`, el único código que llama a `SecItem*` (en
  `EntornoNuvex.swift`, con el Llavero en memoria en el entorno aislado).
- El índice (servicio, cuenta y nombre visible) está en claro: saber si hay una
  contraseña guardada no pide permisos. Cada secreto se autentica con su
  servicio y su cuenta, así que un sellado copiado a otra entrada no se abre.
- La escritura es atómica: archivo temporal 0600, `fsync` y `rename`. Cada
  cambio (leer, modificar, escribir) y el alta de la clave van bajo `flock`
  sobre `.secretos.lock`, que vale entre hilos, instancias y procesos.
- Una clave del Llavero que no abre ninguno de los secretos guardados se trata
  como incorrecta: ni se lee ni se escribe con ella.
- El archivo guarda una huella (HMAC-SHA256) de su clave. Antes de cada
  escritura cifrada se comprueba, bajo el mismo `flock`, que la clave en memoria
  es la del archivo; en un almacén sin secretos, que es la del Llavero. Si otra
  instancia apartó el almacén y creó otra clave, la clave en memoria se olvida y
  la escritura se repite una vez con la del Llavero. Si la del Llavero no se
  puede comprobar (por ejemplo, pide permiso en una operación sin interacción),
  no se escribe. La comprobación usa el mismo contexto de autorización que la
  operación.
- El hilo principal nunca espera un diálogo: sin la clave en memoria, la pide
  sin interacción y no espera a otro hilo que la esté pidiendo; si hace falta
  permiso, responde `errSecInteractionNotAllowed` y la acción se ofrece aparte.
  Fuera del hilo principal, una operación silenciosa tampoco espera a otra que
  tiene un diálogo abierto: responde lo mismo al momento.
- Todas las operaciones del Llavero pasan por `LlaveroBase` y su
  `PuertaInteraccionLlavero`. Una operación silenciosa (contexto con
  `interactionNotAllowed`) desactiva la interacción de todo el proceso solo
  mientras dura y nunca a la vez que una que puede preguntar a la persona: si
  hay una en curso, responde `errSecInteractionNotAllowed` sin tocar el
  Llavero; la interactiva espera a que terminen las silenciosas en curso y,
  mientras espera, no entran otras. Si macOS no acepta desactivar la
  interacción, la silenciosa no corre. Si no acepta restaurarla, la puerta lo
  reintenta sola cada medio segundo (hasta 20 veces; después anota
  `llavero interaccion=sin_restaurar` en el registro) y cada interactiva lo
  reintenta antes de correr: sin interacción restaurada, no corre. Crear la clave maestra dentro de una
  operación silenciosa usa su mismo contexto. Sin interacción, macOS responde
  `errSecAuthFailed`, que Nuvex trata igual.
  `AlmacenChecks` lo cubre con un diálogo simulado que queda abierto.
- La clave se crea al guardar el primer secreto o al copiar uno de 3.x, nunca
  si ya hay secretos cifrados. Si falta la clave o el archivo no se puede leer
  (o es de un formato posterior), lecturas y escrituras devuelven
  `errSecDecode`: la app muestra «No se pudieron abrir tus contraseñas» y no
  sobrescribe nada. `apartarIlegible()` (archivo roto, clave perdida o
  incorrecta, nunca una clave que solo pide permiso) lo renombra a
  `secretos-ilegible-<fecha>.json`, solo tras confirmarlo la persona.
- Migración desde cualquier 3.x, sin pasos previos: un secreto que sigue en el
  Llavero se lee allí la primera vez que se necesita, se cifra, se comprueba y se
  guarda con su nombre visible; el original se conserva. Actualizar un secreto que aún no se copió
  responde «no encontrado», de modo que quien guarda lo añade al almacén sin
  leer el original. Borrar lo retira del almacén, lo anota como retirado para que
  la copia de 3.x no reaparezca y borra también esa copia; si macOS no lo
  permite, devuelve el error para poder reintentarlo. La
  primera migración puede pedir un permiso por secreto antiguo; las siguientes
  actualizaciones, solo el de la clave.
- La copia previa a actualizar incluye `secretos.json`; restaurar una copia no
  lo devuelve a su sitio.
- `nuvexctl.sh connect` sin `--password-stdin` (uso manual desde Terminal) se
  niega si existe el almacén: la copia de 3.x podría estar desfasada y probarla
  bloquearía la cuenta. `nuvex conectar` sigue funcionando a través de la app.

## Modelo de permisos

| Autorización | Quién la controla | Persistencia | Cuándo reaparece |
| --- | --- | --- | --- |
| Contraseña VPN | Almacén cifrado de Nuvex + clave maestra en el Llavero | Una entrada del Llavero para todas | ACL de la clave revocada o compilación distinta: un solo permiso |
| Confirmación inicial | Nuvex + LocalAuthentication | Marca local de Nuvex | Tras revocarla; reactivar el interruptor conserva una confirmación ya completada |
| Ayudante de red | macOS/admin + sudoers acotado | Mientras binario/configuración coincidan | Motor, perfil firmado o ayudante cambian |
| Avisos | TCC/Notificaciones de macOS | Decisión del sistema | Solo si se revoca; Nuvex la pide desde Ajustes |
| Gmail | Google OAuth | Refresh token en el almacén cifrado | Revocación, cliente borrado o app OAuth en prueba |
| Inicio de sesión | `SMAppService.mainApp` | Registro de macOS | Si el usuario lo desactiva o macOS exige aprobación |
| Asistentes | Política interna de Nuvex | `ajustes.json` | Solo al cambiarla; puede limitarse por conexión |
| Sandbox de agentes | Codex o Claude Code | Regla exacta y revocable para el CLI | Si se revoca, se mueve la ruta o una política administrada la prohíbe |

`Conectar sin preguntar` es el perfil global de confianza interno para
operaciones rutinarias, combinado con la lista de conexiones permitidas. No
sustituye TCC, el diálogo de administrador, Touch ID, Google OAuth ni las
aprobaciones del agente. La app registra categorías de avisos al iniciar, pero
solicita autorización únicamente al pulsar **Autorizar…** en Ajustes.

### Autorización conjunta en General

`SeccionPermisosNuvex` reúne el alcance y las acciones. La autorización conjunta
reutiliza la confirmación inicial y `IntegracionAsistentes.configurar()`, guarda
la política `permitir` y un recibo explícito de capacidades en `ajustes.json`
(esquema 3). Las exclusiones por conexión permanecen. No activa inicio de sesión,
solicita avisos, instala el ayudante ni inicia OAuth automáticamente: se muestran
sus estados y las acciones existentes. La marca global no otorga permisos del
sistema. Las capacidades futuras requieren un identificador nuevo y una nueva
decisión; el arranque no instala ni autoriza integraciones nuevas.

`EstadoCapacidades` calcula las acciones pendientes de perfiles habilitados,
contraseñas, confirmación inicial, ayudante y funciones opcionales configuradas.
General muestra tres acciones y permite desplegar el resto con los detalles y
la autorización conjunta. El acceso interactivo desde una acción se limita a
esa contraseña; el control detallado conserva la comprobación de todas. Un
estado desconocido o una sesión guardada no acredita autorización externa.
Tras una consulta vigente de todas las entradas, General retira el aviso de
cambio de firma si cada contraseña está disponible o se confirmó su ausencia.
Una consulta parcial, desconocida o con intervención pendiente no lo retira.

Revocar guarda primero `noPermitir`, elimina el recibo, invalida una confirmación
inicial en curso y retira las reglas gestionadas de todos los agentes. Informa
de limpiezas parciales. Conserva contraseñas, túneles y permisos externos. Un
cambio individual posterior se respeta y puede volver parcial el estado global.
Una revocación de una regla en el agente no implica que su política general
rechace el comando: el bloqueo efectivo de Nuvex reside en su política interna.

`AutorizacionCapacidades` conserva la operación en la aplicación aunque se
cierre o cambie la vista de General. Evita solicitudes duplicadas y comprueba
una generación después de la espera: una confirmación tardía no prepara reglas
ni restaura una autorización revocada. Las vistas observan ese mismo estado y
actualizan sus comprobaciones al terminar. Los resultados de consultas antiguas
del Llavero se descartan cuando cambian los perfiles o comienza otra consulta.
Un fallo al leer `ajustes.json` bloquea su modificación; solo un archivo ausente
inicia valores de serie. No interpretar errores de acceso como ajustes vacíos.
Un archivo de cero bytes también es un error. La versión del esquema debe ser
un entero positivo antes de recorrer migraciones; un valor negativo o no
numérico se rechaza sin reemplazar el archivo.

`ConfirmacionInicial` comparte una sola tarea de autenticación entre operaciones
concurrentes; su generación impide que una respuesta tardía restaure una marca
revocada. Para lo que ya está en el almacén, el acceso del Llavero es el de la
clave maestra; los secretos que siguen en 3.x conservan su acceso por entrada.
`AccesoLlavero` comprueba sin interacción: disponible ahora, ausente, requiere
interacción, cancelado o fallo. Un error de autenticación no permite distinguir
con certeza una ACL denegada de un Llavero bloqueado. La prueba interactiva
recorre todas las contraseñas guardadas. Se retiró la lectura alternativa de
secretos mediante `/usr/bin/security`: cambiar de ejecutable podía producir un
segundo diálogo y otra decisión de confianza. Entradas antiguas autorizadas solo
a esa herramienta pueden necesitar permitir expresamente a la app firmada.

`ChequeoActualizacion` compara certificado y requisito designado (incluido el
identificador). Un cambio solo es un indicio; no prueba que macOS haya revocado
el acceso. El CLI comprueba la contraseña de la VPN solicitada en lugar de
bloquearlas todas por la marca de cambio de firma. La identidad desconocida no
se presenta como estable.

`CuentaGoogle` lee el Llavero sin diálogos al arrancar y diferencia una entrada
ausente de una bloqueada/corrupta. La recuperación explícita conserva el cliente
existente; no exige otro consentimiento OAuth por un error local. El estado
«sesión guardada» no demuestra que el scope o el servicio sigan disponibles.
Un HTTP 403 sin motivo explícito ya no se clasifica como falta de scope.
Cerrar u olvidar la cuenta solo cambia el estado después de persistirlo en el
Llavero. Si falla la escritura o el borrado, conserva el estado anterior y
explica el fallo, evitando que una sesión aparentemente cerrada reaparezca al
reiniciar. Si se cierra localmente pero Google no confirma la revocación remota,
lo indica y remite al panel de la cuenta; no oculta el fallo de red.
Olvidar cuenta (antes «Cerrar sesión») retira el token de renovación, el correo y los scopes de esa
sesión. El cliente se conserva; «Olvidar cuenta y cliente…» (solo con un
cliente propio y sin el de Nuvex) retira también el cliente. Cambiar de cuenta
pide a Google elegir cuenta y revoca el token anterior solo después de guardar
una cuenta distinta.
La ventana del código puede iniciar sesión con `login_hint` de la cuenta
guardada. Solo la ventana que lanzó un intento consume su desenlace
(`SolicitudCodigo.recibirDesenlace`), y solo mientras su solicitud siga
abierta: entonces vuelve a buscar en la misma solicitud; si terminó, no busca
ni reconecta. Un inicio lanzado desde **Leerlo de Gmail…** cuya ventana se
cerró queda en `activacionesPendientes`: si Google lo autoriza y la conexión no
rechazó la lectura entretanto, se activa para el próximo Conectar; otro inicio
lo descarta. Desde Ajustes, `OrigenGmail` sigue su propio intento.
En depuración, `LectorGmail.Simulacion` sustituye la cuenta y la red para que
`test_interaccion.sh` ejercite el sondeo real sin Google ni Llavero; las
compilaciones de distribución no la incluyen.
Los intentos de inicio OAuth tienen identidad propia y se cancelan al cambiar
de cliente. Sus respuestas y errores tardíos no pueden reemplazar ni cancelar
un inicio posterior. Lo mismo se aplica a errores de renovación: un
`invalid_grant` de una operación invalidada no caduca la cuenta actual. Las
pruebas simulan esas respuestas sin usar Google ni abrir el navegador.
Una revocación remota pendiente tampoco puede borrar el cliente o publicar
avisos de la sesión anterior si ya comenzó un nuevo inicio OAuth. La revocación
admite un sustituto en pruebas para reproducir esa reentrada sin tocar Google.

## Recuperación de una conexión

**General › Recuperación** guarda `reconectarAutomaticamente` en preferencias de
macOS, desactivado por defecto. No modifica las autorizaciones de asistentes.
Dos consultas válidas consecutivas sin un túnel antes activo confirman su caída.
Cuando haya red, `RecuperacionConexion` reserva como máximo un intento por perfil
hasta la siguiente conexión manual. El intento se reserva al ejecutarse, después de validar la espera; una caída
de red durante la espera no lo consume. La reserva sobrevive a una recuperación
exitosa durante la sesión: otra caída no inicia un bucle. Cerrar la app termina
el seguimiento; abrirla no conecta perfiles por sí solo.

Antes de programar y ejecutar el intento se comprueban estado, perfil habilitado,
ayudante vigente y operaciones incompatibles. La preparación exige una contraseña
guardada y ninguna confirmación inicial pendiente. La espera de tres segundos es
cancelable. La lectura del Llavero es silenciosa (`PuertaInteraccionLlavero`): una ACL
revocada o un Llavero bloqueado producen una acción manual, sin diálogo automático.
No se instala el ayudante en segundo plano. El servidor todavía puede pedir un
código, con la misma ventana y lector opcional existentes.

Un fallo queda en la fila con reintento explícito. Los avisos de recuperación
respetan la preferencia de avisar de desconexiones. Cancelar el código o el intento
vuelve a un estado neutral; agotar la espera conserva un fallo recuperable.
La desconexión voluntaria se confirma con `list`, impide duplicados y nunca activa
recuperación. Una revisión de estado descarta consultas iniciadas antes de esa
confirmación. Las respuestas de conexión también deben pertenecer al intento
actual para no reemplazar un intento posterior.
Iniciar una conexión manual o descartar una caída limpia su contador anterior;
los sondeos durante un intento no acumulan nuevas faltas. Si la espera automática
se interrumpe por red, consulta, guardado o preferencia, se conserva la caída y se
envía como máximo un aviso, respetando la preferencia de notificaciones. Las
consultas válidas posteriores pueden reprogramar la espera cuando desaparezca
el impedimento, sin consumir el intento antes de ejecutarlo.

La espera de recuperación forma parte de `conexionEnCurso`, de modo que una
desconexión solicitada por Terminal también la cancela. Cancelar retira la caída
pendiente; un cambio de red posterior no la reprograma. Cancelar un túnel cuyo
proceso ya terminó comparte `aplicarDesconexionConfirmada` con Desconectar y
bloquea órdenes de detención duplicadas durante la comprobación.

## Guardado, importación y restauración

`VPNModel.guardarPerfiles` valida y planifica en el hilo principal, delega la
escritura en `CoordinadorGuardado` y devuelve un `ResultadoGuardado` propio de cada
operación, con los ID confirmados y pasos separados de perfiles, contraseñas,
lector y ayudante. El alta inicial, Ajustes e importación esperan su propio resultado; no infieren éxito del
estado global ni de ID que ya existían. Una carga fallida de perfiles bloquea
su modificación. Los formularios conservan los datos ante errores y solo limpian
la contraseña introducida cuando su escritura se confirma. Un rechazo conserva la vista previa y
muestra el error; un guardado parcial enumera lo pendiente.

El primer uso consume ese resultado y, solo si es completo y la contraseña está
guardada o disponible, pasa a `conectarTrasGuardar`. Puede iniciar antes del
siguiente sondeo usando la confirmación del ayudante de ese guardado; el éxito
del túnel sigue dependiendo de `list`. Si falla la escritura en el Llavero, la
preparación del ayudante queda pendiente y no abre otro diálogo. Cancelar una
autorización nunca encadena un segundo intento automático.

`PreparacionRestauracion` valida todos los archivos antes de crear la copia
previa o escribir perfiles. `AjustesDelGuardado.restaurarCorreo` recupera solo
el lector y conserva las decisiones de seguridad actuales. No revive políticas,
recibos ni exclusiones de una copia antigua. `PersistenciaRestauracion`
compensa el cambio de perfiles si fallan los ajustes; la limpieza del Llavero
espera a que ambos se hayan persistido. Si falla también la compensación, se
recarga el estado efectivo y se solicita revisar la copia previa. No hay un
diario duradero que garantice atomicidad ante un corte de energía entre archivos.

## Ciclo de vida de macOS

El servidor Unix usa `DispatchSourceRead` y escucha no bloqueante. Cancelar la
fuente cierra el descriptor cuando termina su manejador; evita cerrar desde el
hilo principal un descriptor que otro hilo tiene bloqueado en `accept`. Los
clientes aceptados conservan lectura bloqueante. Las pruebas cubren clientes
que demoran su escritura y veinte cierres con reinicio inmediato del servicio.

| Estado | Comportamiento real |
| --- | --- |
| App minimizada/no visible | Continúan socket, sondeo de estado y Gmail si hay una solicitud |
| Sesión bloqueada | Procesos y túnel pueden continuar; no se pueden aceptar diálogos interactivos |
| Pantalla apagada | Igual que sesión activa mientras el sistema no duerma |
| App cerrada | Un túnel ya creado puede continuar; al ejecutar el CLI, este abre Nuvex en segundo plano y espera hasta 15 s por el socket |
| Pérdida de red | Gmail aplica backoff; al recuperarse se adelantan reconciliación y lectura pendiente |
| Aviso de ruta sin cambios | `MonitorRed` compara disponibilidad, interfaces, puertas de enlace, capacidades y la descripción de macOS sin la calidad del enlace Wi‑Fi (`FirmaRed`); si no cambian, no se reconcilia ni se descarta la consulta en curso |
| Suspensión real | CPU y red locales no ejecutan trabajo; no se consulta Gmail ni se atienden agentes |
| Reactivación | Se reinicia el socket si falló, se consulta el túnel y se reanuda una lectura transitoria |
| Reinicio | El inicio automático puede abrir Nuvex al iniciar sesión; no se supone que un intento incompleto sobreviva |

Nuvex no mantiene la Mac despierta indefinidamente. Evitar reposo durante cada
espera OTP gastaría energía y no resolvería reinicios ni pérdida de red. Una
operación verdaderamente disponible mientras la Mac duerme requiere un
servicio remoto siempre activo que custodie autorización y, posiblemente,
credenciales. Eso añade infraestructura, costo, superficie de ataque, gestión
de secretos y controles de revocación; no forma parte de la arquitectura local.

Un LaunchAgent separado mediante `SMAppService.agent` permitiría que el motor
de automatización sobreviviera al cierre explícito de la app, pero hoy
duplicaría el dueño de perfiles, operaciones, socket, OAuth y Llavero. También
introduciría otra identidad de código capaz de provocar autorizaciones y no
aportaría ejecución durante reposo. `SMAppService.mainApp` más el arranque en
segundo plano desde el CLI cubre el caso observado con menor superficie; XPC es
adecuado para separar privilegios, no para prometer persistencia durante sueño.

## Recuperación y observabilidad

El registro `~/Library/Logs/Nuvex.log` rota a 2 MiB, conserva una generación y
tiene modo 0600. Los eventos nuevos usan pares `clave=valor` para Gmail, ciclo
de vida y control remoto. Incluyen operación, clase de fallo, intento y demora,
pero nunca OTP, contraseña, token OAuth, cuerpo, asunto o dirección de correo.

`nuvex diagnostico` revisa control, ayudante, política, Touch ID, firma,
Llavero y cada perfil sin conectar. Antes de responder comprueba, sin mostrar
diálogos, si macOS pide permiso para la clave de las contraseñas
(«Contraseñas · Permiso para usar las contraseñas», con **Permitir…** en la
app) y si alguna conexión no podría leer la suya, con la misma comprobación que
`conectar` usa para responder «El Llavero requiere tu intervención». `--profundo` además lee cada contraseña
como lo haría `conectar` desde Terminal, sin Touch ID ni diálogos de macOS: si
hace falta la persona, lo explica en lugar de pedirlo. Ajustes también comprueba el enlace del CLI
y las habilidades instaladas. El servidor del socket reinicia la escucha si
`accept` termina inesperadamente. Un cliente que conecta y cierra sin pedir
nada (el sondeo de `ClienteControl.disponibilidad` que hace `nuvex` antes de
cada orden) se cierra sin anotarlo como rechazo; un cliente vivo sin
identidad comprobable sigue rechazado. Al despertar o recuperar la red también
detecta una ruta de socket perdida y la recrea, sin abrir dos escuchas.

## Pruebas y límites

### Entorno aislado

`EntornoNuvex` decide una sola vez, al arrancar, si Nuvex usa la Mac real o un
entorno aislado. Es el único punto que lee el hogar registrado por macOS, que
habla con el Llavero y que elige las preferencias.

| Proceso | Entorno |
| --- | --- |
| App publicada (`build.sh`, identificador `local.gertcode.nuvex`) | Mac real: rutas, Llavero, preferencias y socket de siempre |
| Pruebas (`tests/*.sh`, compiladas con `-D NUVEX_PRUEBAS`) | Aislado siempre |
| Depuración (`swift build`), capturas y `--verificar-interfaz` | Aislado; fuera de las muestras, `NUVEX_ENTORNO=real` usa la Mac real |
| Ejecutable publicado con otro identificador | No arranca |

El entorno aislado vive en `/private/tmp/nvx-XXXXXX` (permisos 0700, ruta corta
para que quepa el socket de control). Allí están el hogar, el registro,
`ajustes.json`, los perfiles, el socket y un archivo de preferencias propio. El
Llavero es un almacén en memoria con los mismos códigos de estado. Al terminar,
la carpeta se borra; `NUVEX_CONSERVAR_ENTORNO=1` la conserva para revisarla.

Desde el entorno aislado, ejecutar el ayudante, `openfortivpn`, `sudo`,
`osascript` o `security` (también a través de un intérprete), pedir Touch ID o
cambiar el inicio de sesión detiene el proceso con `fatalError`. Los avisos de
macOS no se publican. `tests/test_entorno.sh` comprueba ese comportamiento y
revisa el código para que ningún archivo vuelva a usar el Llavero, el hogar, las
preferencias o un proceso sin pasar por `EntornoNuvex`.

En el entorno aislado no se crea el actualizador de Sparkle, que usa las
preferencias y cachés de la Mac real. El comando `nuvex` de depuración tampoco
habla con la app instalada: necesita `NUVEX_SOCKET` con el socket de una Nuvex
aislada (por ejemplo, conservada con `NUVEX_CONSERVAR_ENTORNO=1`) o
`NUVEX_ENTORNO=real` para usar la Nuvex instalada.

Queda fuera de este control `tests/test_actualizacion_e2e.sh`. El instalador de
Sparkle se lanza mediante `launchd` y no hereda un hogar temporal, así que crea
su caché y su dominio de preferencias con el identificador de prueba
`mx.edu.iebo.nuvex.prueba.actualizacion-e2e` en el hogar real. Además,
`generate_appcast` guarda en `~/Library/Caches/Sparkle_generate_appcast` una
entrada por cada paquete de prueba, nombrada con su SHA-256. La prueba solo
borra esas rutas propias al empezar y al terminar, y la carpeta de
`generate_appcast` únicamente si la creó ella y quedó vacía.

Las pruebas automatizadas cubren extracción y fallback a HTML, árboles MIME
inline y con `attachmentId`, tamaño acumulado máximo, clasificación de errores,
backoff y `Retry-After`, protocolo compatible, socket privado, detección de una
ruta de socket perdida, clientes rechazados, concurrencia remota y geometría en
pantallas pequeñas/secundarias.

Requieren validación manual o infraestructura externa: OAuth y correo reales,
VPN Fortinet real, suspensión física, bloqueo de sesión, revocaciones TCC,
multimonitor, tamaño de texto, firma de distribución, notarización y ejecución
real desde versiones instaladas de Codex y Claude Code.
