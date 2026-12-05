# Experiencia de usuario: revisión e implementación

La [auditoría Calm Security](calm-security.md) documenta la exploración anterior
del panel, la verificación y Ajustes.

## Nuvex 4.0: un problema, un botón

Una auditoría de Codex contó 109 avisos distintos: 40 se resolvían con un clic,
39 solo llevaban a otra pantalla, 30 solo informaban y 24 usaban jerga. El
criterio aprobado: si es seguro, Nuvex lo arregla solo; si hace falta un clic,
el botón repara; si faltan datos de la persona, va al campo exacto; y ningún
«Descartar» oculta un problema sin resolverlo.

### Fase A: los que más estorban

- **Comando nuvex**: `IntegracionAsistentes.clasificarDestino` solo reconoce
  como copia de Nuvex un enlace a `….app/Contents/Resources/bin/nuvex` cuyo
  paquete tiene el identificador de la app; si el paquete ya no existe, basta
  el nombre de Nuvex (`huerfano`). El reemplazo crea un enlace temporal y lo
  renombra, así que nunca queda ausente a medias. Al arrancar y al comprobar la
  salud, un enlace huérfano se repara sin preguntar si la automatización no
  está bloqueada. Con otra copia existente, General y Automatización ofrecen
  **Reparar comando**, que solo cambia el enlace: las reglas de los agentes
  autorizan la ruta estable y no se tocan. Un archivo ajeno se muestra en
  Finder y nunca se reemplaza. La sustitución usa `renamex_np` con `RENAME_SWAP`:
  si lo retirado no era el enlace identificado, se devuelve a su sitio. Queda
  un riesgo residual aceptado: si otro proceso vuelve a escribir en ese mismo
  instante, nada se borra y el error indica dónde quedó el archivo.
- **Diagnóstico**: `ListaDiagnostico` (Automatización y General ›
  Diagnóstico) muestra primero lo que falla, cada fallo con su reparación
  (`ReparacionDiagnostico`), y pliega «N comprobaciones correctas». Las filas
  van alineadas: icono, nombre con el área debajo y estado a la derecha. Pedir
  confirmación, no permitir a los asistentes, excluir una conexión o no abrir
  Nuvex al iniciar sesión son decisiones, no fallos. `Desplegable` alinea a la
  izquierda su contenido, que un formulario centraba.
- **Estado en duda**: una cancelación sin confirmar, un túnel ya activo o una
  conexión sin confirmar ya no ofrecen «Descartar». Nuvex consulta el túnel una
  vez: sin túnel, la fila vuelve a «Desconectada»; con túnel, se ve conectada
  («El túnel sigue activo») con **Desconectar**. Si la consulta falla, queda
  **Comprobar**. «Comprobando…» sustituye a «Desconectando…» cuando solo se
  consulta.
- **Aviso general del panel**: deja de decir «Revisa los permisos». Muestra la
  primera frase del problema y la acción que lo resuelve (`AccionAviso`):
  preparar el ayudante, comprobar, desconectar, buscar actualización o abrir
  Ajustes; el resto va en «Detalles del problema».
- **Ayudante**: sin una consulta válida se muestra «Sin comprobar» con
  **Comprobar**, no «Sin instalar». La notificación tras actualizar ofrece
  **Preparar ayudante…** y su clic abre la página del ayudante.
- **Datos de una versión más nueva**: el panel ofrece **Buscar actualización…**
  en lugar de «Volver a cargar».

### Fase B: cada «Revisar…» se convierte en su reparación

- **Campo exacto**: `EstadoEfectivo.campo(perfil:)` traduce el problema de una
  fila en el dato que lo corrige (`CampoConexion`). El botón de la fila nombra
  ese dato («Completar…», «Contraseña…», «Servidor…», «Opciones…») y abre la
  conexión con el campo enfocado mediante `VPNModel.campoDestino`; «Opciones…»
  despliega las opciones del servidor. Un almacén ilegible (`.almacen`) abre
  General, donde está **Empezar de nuevo…**. Los fallos del Llavero llevan el
  código `.credencial`, así que también van a la contraseña.
- **General y Permisos** comparten las reparaciones directas
  (`PendienteCapacidad.Destino.reparacion` → `DiagnosticoLocal.reparar`):
  ayudante sin vigencia → **Preparar ayudante…**; ayudante sin consultar →
  **Comprobar**, sin diálogos; asistente sin preparar → **Preparar Codex** o
  **Preparar Claude Code** (habilidad y acceso), salvo si tiene una
  configuración ajena, que solo se muestra; sesión de Google caducada →
  **Iniciar sesión con Google**; falta el permiso para leer la cuenta →
  **Permitir…**; remitente vacío → **Añadir remitente…** con el campo
  enfocado. En «Todas las capacidades», cada fila solo tiene botón si algo
  falta, y es esa reparación.
- **Panel**: el aviso de convivencia nombra las conexiones que comparten rutas o
  DNS y ofrece **Opciones de «…»…**; sin conexiones visibles, el botón abre la
  conexión oculta.
- **Notificación de reconexión fallida**: si el fallo se corrige en los ajustes,
  ofrece **Corregir…** (abre el campo) en lugar de **Reintentar**, que no lo
  arreglaría.
- **Bienvenida**: tras un fallo, el botón nombra lo que se corrige («Cambiar
  contraseña», «Corregir servidor», «Opciones del servidor») y lleva a ese
  campo; si el ayudante no responde, ofrece **Preparar ayudante…** en lugar de
  volver a consultar.

### Fase C: palabras de la persona

- Los códigos de macOS, del Llavero, del motor y de Google ya no aparecen en el
  texto: se escriben en el registro (`llavero comprobar…`, `llavero leer…`,
  `install-helper codigo=…`, `almacen desbloquear…`) o en
  `ProblemaGmail.codigoDiagnostico`. El error del ayudante muestra primero una
  frase y deja el detalle en «Detalles del problema».
- Sin «cliente OAuth», «JSON», «Gmail API» como nombre propio, «realm» como
  etiqueta, «SSL VPN», «firma», «vigente», «capacidades» ni «autorización
  conjunta». El grupo de acceso conserva «realm» solo como pista en el campo,
  porque así lo llama la organización.
- General › **Permisos**: «Todas las funciones y autorizar todo»,
  **Autorizar todo…** y **Retirar autorización…**, con confirmaciones que
  explican la consecuencia en lenguaje llano.
- El protocolo de `nuvex`/`NuvexControl` conserva su estructura, motivos y
  códigos de salida. Cambian algunos textos descriptivos que viajan en sus
  respuestas (túnel rechazado, contraseña ilegible), algo que el contrato
  permite.

### Cliente de Google de Nuvex

- Leer Gmail ya no exige crear un proyecto en Google Cloud: con el cliente que
  trae la compilación, Códigos por correo ofrece directamente **Iniciar sesión
  con Google**. El cliente propio (importar o entrada manual) pasa a
  **Avanzado › Usar un cliente propio…**.
- La sesión guarda con qué cliente se abrió (`integrado`) y se renueva con ese
  mismo cliente. Un cliente propio de una versión anterior se conserva y nunca
  se sustituye en silencio; **Usar el cliente de Nuvex…** pide confirmación,
  retira su acceso y obliga a iniciar sesión de nuevo.
- No se abre otra sesión encima de una cuenta que no se pudo leer. Cancelar
  mientras se guarda el primer inicio borra la sesión recién escrita.
- Una compilación sin el archivo del cliente funciona como antes (pide un
  cliente propio). Las versiones publicadas lo exigen.
- Pendiente de validación manual: el inicio de sesión real con la cuenta de
  Google, la pantalla de consentimiento y el aviso «Google no verificó esta
  app».

### Verificar el servidor, fase A: política de certificados clara

- El motor solo confía en las autoridades de la opción elegida: ni el OpenSSL
  de la máquina que compiló ni variables de entorno añaden otras. Con una
  huella, solo se acepta ese certificado, como ya decía la interfaz.
- Los textos de **Opciones del servidor** dicen lo que el motor comprueba:
  autoridades públicas incluidas en macOS y nombre del servidor; un conjunto
  fijo de autoridades con el intermedio de Prepa para el certificado incluido;
  y que una huella hay que
  actualizarla si el servidor cambia de certificado.
- El alta y Ajustes explican que Nuvex conecta por IPv4 si se escribe una
  dirección IPv6, en lugar de fallar al conectar. Una conexión ya guardada con
  IPv6 se puede seguir editando, pero Ajustes muestra el aviso sin esperar a
  que se toque el campo y no ofrece conectarla.
- Medido sin credenciales con las dos conexiones reales: la de huella sigue
  validando por su huella (su certificado de fábrica no coincide con el
  nombre) y la de certificado incluido valida solo con sus autoridades.
- Pruebas: `tests/test_motor_confianza.sh` (servidor TLS local; falla con el
  motor anterior) y validación IPv6 en `InterfazChecks`. El cambio del motor
  exige volver a autorizar el ayudante, ya previsto en 4.0. Pendiente de
  validación manual: conectar de verdad las dos conexiones con el motor nuevo.

### Verificar el servidor, fase B: comprobar y explicar

- Bajo el campo Servidor, en el alta y en cada conexión de Ajustes, Nuvex
  comprueba el servidor mientras se rellena el resto («Comprobando el
  servidor…»). Sin usuario, contraseña ni ayudante.
- Cada resultado es un título corto y, solo si hace falta, una frase con qué
  hacer: «VPN Fortinet encontrada»; «Esta dirección no es una VPN Fortinet»;
  «No existe ningún servidor con esta dirección»; intermedio que falta,
  caducado o dirección que no coincide, con **Opciones del servidor**;
  «El servidor no responde», o «La VPN está en el puerto 10443» con **Usar el
  puerto 10443**; y «No se pudo comprobar ahora», que deja conectar.
- Pegar una dirección del navegador deja servidor y puerto en el campo y
  propone el grupo de acceso de la ruta en Opciones del servidor, abiertas y
  con la nota «Tomado de la dirección que pegaste».
- **Conectar** espera la comprobación («Comprobando el servidor antes de
  conectar…»). Si el nombre no existe o no es una VPN Fortinet, no pide la
  autorización de administrador («Corrige el servidor para continuar») y
  lleva al campo Servidor. En Ajustes, **Guardar** hace lo mismo cuando cambia el servidor o
  la confianza.
- Medido sin credenciales con las dos conexiones reales: las dos se reconocen
  como VPN Fortinet con su confianza actual; con «Verificar automáticamente»,
  una se explicaría como certificado de fábrica y la otra como intermedio que
  falta, lo que corresponde a las fases C y D.
- Completar el intermedio queda para la fase D; hasta entonces avisa y deja
  conectar.
- Pruebas: `tests/test_sondeo.sh` (sondeo frente al motor con servidores
  locales; detecta una expectativa falsa en ambos) y
  `tests/test_verificacion_servidor.sh` (lectura, veredictos, espera de
  Conectar, sondeo real con servidor local y límite de tiempo). Muestras
  `alta-servidor-*` en claro y oscuro con resultados fijos. Pendiente de
  validación manual: escribir y pegar direcciones reales en la app, VoiceOver
  y el comportamiento con la red cambiando.

## Gmail sin códigos repetidos y cuenta de Google dañada — 5 de diciembre de 2026

Dos casos que la revisión de la rama dejó anotados sin cambiar:

- **Un código no se repite tras reiniciar.** La búsqueda mira desde 30 s antes
  del intento, y los correos usados solo se recordaban en memoria: reiniciar
  Nuvex y volver a conectar enseguida podía proponer el código anterior (o dos
  códigos, y entonces se pedía escribirlo). Ahora `ajustes.json` guarda durante
  24 h una huella de cada correo usado (sal local, cuenta y mensaje; nunca el
  código ni el contenido). Ese correo se descarta antes de descargarlo. La
  comprobación y la reserva van juntas bajo un bloqueo entre instancias, y
  guardar otro ajuste conserva las reservas del disco. Si los ajustes no se
  pueden escribir, el código se entrega igual y la protección dura hasta
  cerrar Nuvex. Registro: `mensaje_ya_reservado`, `reserva_guardada`,
  `reserva_no_guardada`.
- **Cuenta de Google dañada.** Si solo se dañaba su entrada cifrada, Nuvex
  pedía **Permitir…**, que no lo arregla, y bloqueaba iniciar sesión, importar
  y olvidar: no había salida. Ahora se distingue del almacén ilegible. Ajustes
  dice «No se pudo leer tu cuenta de Google. Configúrala de nuevo para leer
  códigos.» con **Configurar de nuevo…**. Tras confirmarlo, se borra solo esa
  entrada y, con el cliente de Nuvex, se abre el inicio de sesión. El borrado
  es condicional: si otra instancia ya la sustituyó, se conserva. Las
  conexiones y sus contraseñas no cambian, y los códigos se pueden seguir
  escribiendo. General, la ventana del código y Permisos muestran el mismo
  problema; registro `cuenta de Google entrada=danada`.

Revisión de Codex en dos rondas, cinco hallazgos medios, todos corregidos con
pruebas. Eran dos carreras entre instancias: una reserva con datos en memoria
anteriores y el borrado de una cuenta recién sustituida. Otros dos casos
escribían sobre ajustes guardados por otra instancia o sobre un archivo ya
ilegible o más nuevo. El último era una cuenta que se descifra pero no es una
cuenta y quedaba sin salida. Verificación: pruebas puras, simulación de reinicio con Gmail
simulado, dos instancias sobre el mismo archivo, almacén real aislado con la
entrada alterada y comprobaciones de mutación (cada prueba falla sin su
arreglo). Pendiente: comprobarlo en la Mac real.

## Ventana del código: que el código llegue solo — 4 de diciembre de 2026

Se aplica la selección aprobada en la propuesta de la ventana del código (8 de
10 cambios). Causa del fallo observado: la sesión de Google ya vivía en el
almacén cifrado, pero se leía sin diálogo al arrancar y, tras una
actualización, nadie la volvía a leer cuando el almacén se desbloqueaba
(«Permitir…» del panel o la contraseña al conectar). La ventana mostraba
entonces «Recupera el acceso al Llavero en Cuenta de Google» y un rodeo de
cinco pasos con el plazo del código corriendo.

- **Un solo permiso.** Cuando la clave del almacén queda disponible, la sesión
  se relee en silencio. El aviso del panel dice «…tus contraseñas y tu cuenta
  de Google» si alguna conexión lee Gmail.
- **Antes de conectar.** Tras leer la contraseña y antes de llamar al
  servidor, una conexión que lee Gmail comprueba la sesión y, si hace falta,
  macOS pide el permiso ahí. Nunca en recuperaciones automáticas ni en
  conexiones pedidas por un asistente o la Terminal; cancelar la conexión
  mientras tanto evita el diálogo.
- **Permitir aquí mismo.** Si aun así falta, el renglón dice «Nuvex necesita
  tu permiso para leer Gmail» con **Permitir…**; si macOS no lo da, se explica
  y se puede reintentar o escribir el código. Varias ventanas o conexiones
  que lo piden a la vez comparten un solo diálogo; tras un rechazo hace falta
  otra acción de la persona. Un desbloqueo que llega durante una lectura se
  atiende al terminarla.
- **Sigue buscando sola.** Las ventanas con un problema de la cuenta se
  reanudan cuando la sesión vuelve a estar conectada, venga de donde venga.
  «Volver a buscar» queda solo para lo que se arregla fuera de Nuvex (Gmail API,
  remitente) y para «sin resultado».
- **Queda anotado.** `gmail estado=problema tipo=…`,
  `gmail estado=permiso_antes_de_conectar concedido=si|no`,
  `gmail estado=permiso_no_concedido` y `cuenta de Google llavero codigo=…`,
  sin datos personales.
- **Estado en una línea.** Símbolo, texto, detalle y una sola acción a la
  derecha, con fondo tenue según el tono (neutro, aviso, éxito).
- **Palabras de persona.** El subtítulo es «El servidor pidió un código de
  verificación.»; Ajustes usa **Permitir…** en lugar de «Recuperar acceso…».
- No elegidos: Gmail al frente mientras busca y cuánto queda.

Revisión de Codex: cuatro hallazgos medios (cancelación durante la espera,
diálogos encadenados, diálogo en conexiones de asistentes, desbloqueo perdido
durante una lectura), corregidos con pruebas. Límite conocido: si el diálogo
de macOS ya está abierto, cancelar la conexión espera a que se responda.

Verificación: pruebas de la cuenta (relectura al desbloquear, un permiso como
mucho, permiso compartido, desbloqueo durante una lectura, almacén ilegible),
de la ventana (permitir con éxito y con rechazo,
doble clic, reanudación por la cuenta y no por problemas ajenos) e inspección
de muestras en claro y oscuro. Validado en la Mac real con 3.5.0 (207): tras
instalar, la sesión de Google no se pudo leer al arrancar (anotado en el
registro) y un solo **Permitir…** del panel la recuperó sin más diálogos;
General quedó en «Todo listo». Pendiente: la ventana del código en una
conexión real, **Permitir…** dentro de la ventana y VoiceOver.

## Icono Hexa inteligente — 4 de diciembre de 2026

Se aplica la selección aprobada en la propuesta del icono (10 de 17 cambios).
El icono se compone de tres capas: núcleo, contorno y una sola insignia.

- **Núcleo honesto, una insignia**: el verde se mantiene mientras haya una
  conexión confirmada, también con una caída, otra conectando o un código. La
  esquina muestra una sola cosa: sobre › «!» › «?» › número.
- **Sin comprobar**: núcleo gris con «?». No es una caída: el «!» aparece al
  minuto, o enseguida si el ayudante no responde. Una recuperación en curso
  anima el contorno en lugar de avisar.
- **Verde según la barra** (`#34891E` / `#4CC232`, 3,8 : 1 y 7,2 : 1; antes
  2,8 : 1 en la barra clara) y **el núcleo se enciende** una vez al confirmarse
  un intento, también al reconectar tras una caída; no al reabrir ni al
  despertar.
- **El núcleo se apaga**: al desconectar la última, el núcleo queda gris hasta
  que Nuvex confirma la detención y entonces se encoge. Si queda otra
  conectada, el verde sigue y solo baja el número.
- **Desconexión que no termina**: a los 10 s (cinco veces la más lenta medida,
  2 s) el núcleo queda gris con «!» y la fila dice «No se pudo confirmar la
  desconexión» con **Reintentar**. Un reintento invalida el resultado fallido
  del anterior; si la consulta ve el túnel detenido, se da por terminada.
- **El icono sabe qué te falta**: «!» mientras macOS espera el permiso de las
  contraseñas, el ayudante no está autorizado, Gmail perdió la sesión de una
  conexión que lee códigos o no se pudo leer la configuración. El permiso se
  consulta al arrancar, sin diálogos.
- **Avisos que se calman**: abrir el panel cuenta como haber visto las caídas;
  la fila conserva Reconectar y dice «ayer» o «al suspender la Mac» (caída
  confirmada en los 3 minutos tras despertar). A las 12 horas vuelve a
  «Desconectada». El registro anota `caida suspension=si|no`, sin nombres.
- **Quién conectó / desconectó**: si Codex o Claude Code usaron `nuvex`, la
  fila dice «Conectada por Codex» o «Desconectada por Codex · hace 3 min»
  durante una hora. Se borra al conectar o desconectar desde Nuvex. Terminal
  no se anota: es la propia persona.

Pruebas: `tests/test_icono.sh` comprueba una regla por fila de la tabla, las
transiciones y el contraste del verde; `--verificar-interfaz` (en
`test_interaccion.sh`) cubre el modelo: caída vista y caducada, plazo de
«sin comprobar», desconexión atascada con reintento y autoría. Las muestras
`panel-icono-*` e `iconos-barra-*` son renderizados; no validan la animación
real en la barra, VoiceOver ni una desconexión real.

Validación en la barra real con 3.5.0 (206): con el permiso de contraseñas
pendiente, la etiqueta del icono decía «1 conectada, requiere atención» y
pasó a «1 conectada» al pulsar Permitir…. Claude Code desconectó SICERT
(«1 desconectando» unos 2 s, luego «sin VPN conectadas»; la fila decía
«Desconectada por Claude Code · ahora») y la volvió a conectar en unos 3 s.
La persona confirmó el núcleo verde y «Conectada por Claude Code». No se
validaron VoiceOver, una desconexión atascada ni una caída real.

## Nuvex 4.0, fase 4: Ajustes con un solo estado e icono Hexa

Se aplica la propuesta aprobada: Ajustes con un estado único de salud y un
icono nuevo para la barra de menús.

- **Salud**: `EstadoSalud.calcular` da prioridad al almacén ilegible, después
  al permiso pendiente del Llavero y por último al primer pendiente de
  `EstadoCapacidades`, sin contar los de acceso al Llavero por contraseña, que
  sustituye el almacén cifrado. `SaludNuvex` comprueba el estado fuera del hilo
  principal y sin interacción: consultarlo no abre diálogos de macOS.
- **Permiso tras actualizar**: el panel muestra «Nuvex se actualizó» con
  **Permitir…**, y General muestra el mismo problema como estado. Las filas y
  la página de cada conexión dicen «Esperando tu permiso» y no ofrecen
  Conectar hasta que se concede, de modo que no se encadena un diálogo por
  conexión.
- **Ajustes**: la barra lateral muestra Conexiones con «Añadir conexión» al
  final, y debajo Nuvex con «Códigos por correo» y General. General reúne el
  estado, tres interruptores, Actualizaciones y Avanzado, que agrupa Terminal y
  asistentes, el ayudante, las copias y el diagnóstico. Las subpáginas
  Copias y Diagnóstico mantienen General seleccionado y vuelven con ⌘[.
- **Icono Hexa**: `IconoBarra` dibuja los estados sin conexión, conectando
  (12 fotogramas), código, desconectando (6 fotogramas), conectada, varias
  (insignia con el número, «+» a partir de 10) y atención. Solo el núcleo es
  verde (#3FA227); el resto es plantilla y lo colorea macOS. Con «Reducir
  movimiento» se usa un fotograma fijo.


### Verificar el servidor, fase C: certificado propio en un clic

- Criterio: la persona decide con el mínimo esfuerzo; lo técnico queda
  plegado. Un certificado de fábrica, autofirmado o de una autoridad propia
  muestra bajo Servidor «¿Confías en este servidor?», una frase («Usa un
  certificado propio, algo habitual en VPN de empresa. Confía solo si es la
  dirección que te dio tu organización.») y **Confiar en este servidor**.
- **Detalles del certificado**, plegado: tipo, emisor, validez y huella en
  bloques, y **Comparar con la huella de mi organización**, que acepta la
  huella con espacios, dos puntos, mayúsculas o la etiqueta de OpenSSL.
  **Usar esta huella** solo se activa si coincide; si no, «No coincide. No
  conectes y avisa a tu organización».
- Confiar guarda la huella del certificado mostrado (la confianza por huella
  que ya existía) y repite la comprobación: «VPN Fortinet encontrada ·
  Confías en este servidor». Nuvex nunca confía por su cuenta.
- Sin decidir, **Conectar** no pide la autorización de administrador:
  «Indica si confías en este servidor para continuar». En Ajustes, **Guardar**
  hace lo mismo si cambia el servidor o la confianza.
- Conexión guardada con huella cuyo servidor presenta otro certificado:
  «El certificado del servidor cambió», «Suele ser una renovación. Acéptalo
  solo si tu organización confirma el cambio.» y **Aceptar el nuevo
  certificado**; las huellas anterior y nueva, plegadas. Nada se reemplaza
  sin esa acción. Si el motor lo rechaza al conectar, la fila dice lo mismo
  con **Revisar…**.
- Una huella pegada a mano que no coincide solo avisa («El certificado del
  servidor no es el elegido»); no se ofrece confiar en otro.
- Pruebas: veredictos, ficha, normalización de huellas y fallo del motor en
  `tests/test_verificacion_servidor.sh`; en `tests/test_interaccion.sh`,
  **Confiar en este servidor** y **Usar esta huella** pulsados con eventos
  locales (coincide y no coincide). Muestras `alta-servidor-fabrica`,
  `-comparar`, `-confiado` y `ajustes-servidor-cambio` en claro y oscuro.
  Pendiente de validación manual: VoiceOver y el flujo con una conexión real.

### Verificar el servidor, fase D: completar la cadena

- Criterio: lo demostrable se resuelve solo. Si el servidor no envía su
  certificado intermedio, Nuvex lo obtiene de la dirección que indica su
  certificado y lo acepta solo si comprueba que lo firma una autoridad de
  confianza de macOS. Bajo Servidor: «VPN Fortinet encontrada · Nuvex completó
  el certificado del servidor.». No hay nada que elegir ni que pulsar.
- La conexión guarda ese intermedio con su confianza. En **Opciones del
  servidor** sigue siendo «Verificar automáticamente» y no cuenta como
  personalizada. Si después el servidor renueva su intermedio, abrir la
  conexión en Ajustes lo completa de nuevo y basta con **Guardar**.
- Si no se puede demostrar (el archivo no existe, es una raíz o lo firma otra
  autoridad): «El servidor no envía su certificado completo · Nuvex no pudo
  completarlo. Avisa a tu organización.».
- «Certificado incluido (Prepa)» desaparece. Las conexiones que lo usaban
  pasan a la verificación automática con el intermedio que aportaba, sin
  pedir nada; el primer Conectar de 4.0 ya vuelve a autorizar el ayudante.
- Simplificación frente al prototipo aprobado: no se muestra la opción
  «Certificados del sistema + intermedio verificado» ni la explicación de
  RapidSSL y DigiCert; para la persona es la misma verificación automática.
- Pruebas: `tests/test_sondeo.sh` (cadena completada frente al motor, con y
  sin el archivo que prepara el ayudante; DER y PKCS#7; raíz, intermedio
  ajeno, 404 y base64 inválido), `tests/test_verificacion_servidor.sh`
  (sondeo real de punta a punta, veredicto y caché al cambiar de confianza) y
  `tests/test_nuvexconfig.py` (migración, validación del intermedio y archivo
  de autoridades del ayudante). Muestra `alta-servidor-completado` en claro y
  oscuro. Pendiente de validación manual: conectar la conexión migrada con el
  ayudante nuevo, y VoiceOver.

### Verificar el servidor, fase E: el primer Conectar decide lo del código

- Criterio: la sección «Código de verificación» solo aparece en las conexiones
  que lo piden. Antes de conectar no se puede saber sin enviar la contraseña,
  así que Nuvex lo aprende al pulsar **Conectar** y lo recuerda por conexión en
  `ajustes.json` (`codigoServidor`), junto al servidor: si cambia el servidor,
  vuelve a no saberse. El perfil y el ayudante no cambian.
- Lo último que hizo el servidor manda: si pidió código, la sección aparece; si
  la conexión se completó sin código y una consulta confirmó el túnel, desaparece.
  Un fallo antes del código, un túnel sin confirmar o un intento sustituido por
  otro no enseñan nada. Las conexiones que ya leen Gmail conservan la sección.
- Si el servidor pide un código, la conexión no lee Gmail y hay una cuenta de
  Google conectada, Nuvex busca durante un minuto el correo de FortiToken del
  intento. Si llega, la ventana del código lo rellena con «Llegó a tu Gmail
  desde …» y **Leerlo de Gmail las próximas veces** marcado; nunca lo envía
  solo. Con la casilla marcada, **Enviar código** activa la lectura. Sin correo,
  con dudas de atribución o con un problema de Gmail, no muestra nada. Si la
  persona desmarca la casilla o pulsa **Prefiero escribirlo yo**, Nuvex deja de
  buscarlo para esa conexión y ese servidor hasta que vuelva a activar la lectura.
- En Ajustes: «Este servidor te envía el código por correo · Llegó a tu Gmail
  desde …, N s después de pedirlo» con **Leerlo de Gmail** si no se activó;
  «El servidor pide un código · Lo escribes al conectar» con **Me llega por
  correo…** si no llegó por correo; y, con la lectura activa, «Se lee de Gmail
  · Activado» con el remitente y **Prefiero escribirlo yo**, que deja la
  sección a la vista.
- Diferencias con el prototipo aprobado: **Leerlo de Gmail** del aviso usa el
  estilo secundario, porque la acción principal de la página es Conectar; el
  subtítulo «No llegó por correo» se omite porque, sin cuenta de Google, Nuvex
  no lo sabe; y el aviso de FortiToken en el móvil (`ftm_push`) no se distingue:
  no pide escribir nada y la sección se oculta igual que sin código.
- Pruebas: `tests/test_correo.sh` (reglas de lo aprendido, conservación en
  `ajustes.json` y valores ilegibles) y `tests/test_interaccion.sh` (propuesta
  del correo sin envío automático, activación y papelera solo con la lectura
  aceptada, sin volver a proponer tras rechazarla, y aprendizaje solo del
  intento vigente con el túnel confirmado). Muestras
  `editor-correo-pide-codigo`, `editor-correo-correo-detectado` y
  `codigo-propuesto` en claro y oscuro. Pendiente de validación manual:
  conectar SICERT y Prepa con la cuenta de Google real, y VoiceOver.
- **Validación manual (30 de noviembre de 2026)**: SICERT y Prepa conectaron
  con el ayudante nuevo; Prepa leyó su código de Gmail sin intervención.

### Cabecera estable y opciones plegadas — 30 de noviembre de 2026

Tras probar la versión instalada:

- **Opciones del servidor** siempre empieza plegada; el título dice
  «· Personalizadas» cuando lo están. Solo un aviso que pide revisarlas
  («Opciones…», certificado o túnel rechazado) las abre.
- **Cabecera de Ajustes**: el botón para volver a General ya no aparece solo en
  las páginas de Avanzado. Estaba ahí y no en General ni en las conexiones, así
  que la barra crecía 20 puntos y el contenido saltaba al cambiar de página.
  Ahora está en todas, como en Ajustes del Sistema, y solo se activa (también
  con ⌘[) en Actualización, Ayudante, Copias y Diagnóstico.
- **Pruebas** (`test_interaccion.sh`): `comprobarOpcionesPlegadas` comprueba
  que unas opciones personalizadas empiezan plegadas y que un aviso, al
  aparecer o después, las abre. `comprobarCabeceraAjustes` mide la altura útil
  en General, Diagnóstico, una conexión y Ayudante en una ventana de muestra
  con barra real, y pulsa el botón con clics locales: no hace nada en una
  conexión y vuelve desde Ayudante; con foco, ⌘[ también. Con el código
  anterior las dos fallan (alturas 608 y 588 puntos), igual que sin
  `.disabled` o sin reabrir tras un aviso. Las muestras de `capturas.sh` no
  incluyen la barra de la ventana.

### Gmail al instante y sencillo — 1 de diciembre de 2026

Fase 1 de la propuesta «Gmail más inteligente», con datos del registro real
(13 de octubre a 30 de noviembre de 2026: 73 códigos, mediana de 4 s, 31 de
ellos entre 9 y 10 s porque el índice de búsqueda de Gmail tardaba y los
recientes solo se revisaban a partir de los 6 s).

- **Al instante**: la búsqueda filtrada y los 25 correos recientes se piden a
  la vez desde la primera consulta. De los recientes solo se leen cabeceras
  (remitente, asunto, fecha); el cuerpo se descarga si coinciden. La ventana
  del código dice «Suele llegar en N s.» y, pasado el doble (mínimo 15 s),
  «Está tardando más de lo habitual. Puedes escribirlo a mano.» con el foco en
  el campo.
- **Gmail sencillo**: la conexión muestra el resultado y pliega Detalles
  (remitente, asunto, espera, patrón, Probar) aunque estén personalizados. La
  cuenta conserva la cabecera; su fila muestra la dirección, «Leyó un código
  hoy · usada por…» y la pastilla «Funciona» (lectura correcta en esta sesión)
  o «Sesión guardada». **Cambiar de cuenta…** pide elegir cuenta en Google y
  retira el acceso de la anterior al cambiar; **Olvidar cuenta…** está en
  Detalles con confirmación que nombra las conexiones.
- **Lo que se guarda**: segundos habituales (media ponderada) y fecha de la
  última lectura, solo cuando el túnel del intento vigente se confirma.
  Campo opcional en `codigoServidor`, sin cambiar la versión del esquema.
- **Pruebas**: `test_correo.sh` cubre la media, la fecha, su conservación al
  releer y con ajustes anteriores, el umbral y los textos «hoy/ayer/hace N
  días». `test_interaccion.sh` (`comprobarAprendizajeCodigo`) comprueba que un
  código rechazado, un túnel sin confirmar, un intento sustituido o un código
  escrito a mano no registran lectura. Muestras: `codigo-habitual`,
  `codigo-tardando`, `editor-correo-con-lectura`, `google-cuenta-guardada` y
  `google-cuenta-funciona`.
- **Revisión de Codex** (7 hallazgos medios o bajos, todos corregidos):
  cancelar un intento descarta su lectura pendiente; un correo borrado entre
  la lista y la lectura (404) se omite sin detener el sondeo; «Suele llegar»
  usa solo lecturas confirmadas (`segundosLectura`), no el tiempo visto al
  proponer el código; mientras Google retira el acceso de la cuenta anterior
  no empieza otro inicio, y si no lo confirma se avisa; una cuenta caducada se
  puede olvidar; «Leyó un código…» no se hereda al cambiar de cuenta (fecha
  `desde` en la sesión cifrada). `test_security_preferences.sh`
  (`comprobarCambioDeCuenta`) cubre el cambio de cuenta con OAuth simulado.
  Sin prueba automática: la cancelación durante la confirmación del túnel.
- **Diferencias con la propuesta**: en lugar de la API de historial se
  revisan los recientes desde la primera consulta (mismo efecto visible, sin
  estado nuevo). «Volver a buscar» no amplía el plazo: el límite global de la
  ventana ya lo acota. El bucle de red del lector no tiene prueba automática;
  sí sus reglas (`SoporteGmail.candidatos` y `coincide`).

### Resolver aquí — 1 de diciembre de 2026

Fase 2 de «Gmail más inteligente». Hoy, una sesión caducada obligaba a ir a
Ajustes, iniciar sesión, volver y pulsar «Volver a buscar» (3 clics y dos
ventanas); ahora es 1 clic y el paso en Google.

- **Sesión caducada, permiso o cuenta que falta** en una conexión que lee
  Gmail: «Google pidió que vuelvas a iniciar sesión.» (o «…autorizar la
  lectura de Gmail.», «Inicia sesión con Google para leer el código.») con
  **Iniciar sesión con Google…**, con `login_hint` de la cuenta guardada.
  Mientras tanto: «Completa el inicio de sesión en el navegador.». Al volver:
  «Sesión recuperada. Buscando…» en la misma solicitud. Cancelar o un fallo
  en Google lo dicen bajo el botón y no vuelven a buscar.
- **Sin cuenta**: «¿Te llega por correo? Nuvex puede leerlo de Gmail.» con
  **Leerlo de Gmail…** (enlace, no acción principal). Al autorizar activa la
  lectura con el formato de FortiToken; si no se puede guardar, no busca y lo
  explica. No aparece si la conexión rechazó la lectura ni si el Llavero aún
  no devolvió la cuenta.
- **Lo que no cambia**: PKCE, `state` y la identidad de cada intento. Solo la
  ventana que lanzó el inicio consume su desenlace y solo con la solicitud
  abierta; una solicitud terminada no vuelve a buscar ni reconecta (el
  **Conectar** de la conexión es la acción explícita). La API desactivada, el
  cliente no válido o el Llavero siguen llevando a Ajustes.
- **Pruebas**: `test_interaccion.sh` (`comprobarResolverAqui`) recorre
  cancelar, fallar, no poder abrir Google, el desenlace de otro intento, el
  doble clic, la reanudación con entrega del código, el desenlace tardío, la
  oferta sin cuenta (con y sin guardar la lectura) y la lectura rechazada.
  Sin `reintentarCorreo()` la prueba falla. Muestras: `codigo-resolver-aqui`,
  `codigo-resolver-esperando`, `codigo-resolver-reanudada`,
  `codigo-resolver-cancelado` y `codigo-ofrece-gmail`.
- **Ajustes tras la revisión**:
  - Un inicio desde Ajustes que sustituye al de la ventana ya no la deja
    esperando: `idInicio` se publica y la ventana lo explica. Esto lo detecté
    yo antes de la revisión de Codex.
  - Codex encontró 2 hallazgos medios. Primero, un «Prefiero escribirlo yo»
    elegido mientras Google seguía abierto manda al volver. Segundo, la oferta
    se recalcula cuando cambian la cuenta o las preferencias, sin empezar a
    buscar. Los dos están cubiertos en `comprobarResolverAqui`.
- **Diferencias con el prototipo**: se conservan **Cancelar** y **Enviar
  código** bajo el aviso (el prototipo solo mostraba el botón de Google), para
  poder seguir escribiendo el código a mano.

### Pendientes de Gmail — 1 de diciembre de 2026

Cierre de lo que quedó abierto tras las fases 1 y 2.

- **«No, lo escribo yo»** junto a **Leerlo de Gmail…** en la oferta sin
  cuenta. Lo recuerda como **Prefiero escribirlo yo** (la conexión no vuelve
  a preguntar; se cambia en Ajustes). Mientras Google está abierto no se
  ofrece: se espera su desenlace. Si la elección no se puede guardar (por
  ejemplo, ajustes de solo lectura), la oferta sigue y lo explica: «No se pudo
  guardar tu elección. Escribe el código igualmente.» (hallazgo medio de
  Codex, cubierto en `comprobarResolverAqui`).
- **La decisión sobrevive a la ventana**: si la ventana se cierra (tiempo
  agotado, **Cancelar**) mientras se inicia sesión desde **Leerlo de Gmail…**,
  autorizar activa igualmente la lectura en esa conexión. No busca ni
  reconecta; la usa el próximo **Conectar**. Cancelar en Google, otro inicio
  posterior o un rechazo entretanto no la activan. «Resolver aquí» con la
  sesión caducada no cambia la conexión.
- **Lo que se decide no hacer**: la API de historial de Gmail daría lo mismo
  que revisar los recientes desde el primer sondeo, con más estado que
  guardar; **Volver a buscar** no amplía el límite de 280 s porque el ayudante
  abandona el intento a los 300 s.
- **Pruebas nuevas** (`test_interaccion.sh`):
  - `comprobarLectorGmail` ejecuta el sondeo real contra un Gmail simulado
    (`LectorGmail.Simulacion`, solo en depuración, sin red, Llavero ni
    cuenta). Comprueba que un correo aún sin indexar se lee en el primer
    sondeo, que de los ajenos solo se piden cabeceras, que un borrado (404) no
    detiene nada, que un fallo pasajero se avisa y se recupera, y que uno
    definitivo termina en seguida.
  - `comprobarAprendizajeCodigo` cancela un intento mientras se confirma el
    túnel: no cuenta como lectura aunque la consulta lo vea activo. Con la
    detención aún en marcha (el proceso ya terminó), una consulta que ve el
    túnel tampoco la cuenta: `aplicarEstadosConsultados` lo comprueba con
    `cancelando`, una protección nueva.
  - `comprobarResolverAqui` cubre «No, lo escribo yo» y la activación con la
    ventana cerrada (autorizar, cancelar, otro inicio, rechazo entretanto y
    sesión caducada).
  - Cada caso se comprobó rompiendo a propósito el código que protege.
- **Accesibilidad**: los dos enlaces llevan una pista con el nombre de la
  conexión. VoiceOver real sigue pendiente de validación manual.

### Prueba real con «Prepa en Línea» — 1 de diciembre de 2026

Versión instalada en la Mac con la conexión real que recibe el código por
Gmail. El código llegó solo, sin escribirlo, 8 s después de **Conectar**, y el
correo pasó a la papelera. De esos 8 s, 6 fueron espera: Nuvex pidió a la vez
las cabeceras de los 25 correos recientes, Gmail respondió 429 («límite») y el
sondeo entero se reintentó, aunque la búsqueda con filtro ya tenía el código.
Además repetía las mismas cabeceras en cada sondeo (unas 50 peticiones para un
código).

Corrección:

- Las cabeceras se piden en lotes de cinco, del correo más nuevo al más
  antiguo. Tras un lote con un correo anterior al intento, el resto espera al
  sondeo siguiente: cada sondeo avanza un lote y ninguno queda sin revisar,
  aunque Gmail no listara en orden. Antes de entregar un código se revisan
  todos, por si alguno trajera otro; con las cabeceras ya conocidas, la
  siguiente conexión no hace ninguna petición de más.
- Las cabeceras vistas se recuerdan mientras la app sigue abierta con la misma
  cuenta: ni el sondeo siguiente ni la próxima conexión las vuelven a pedir.
- Si Gmail frena alguna, se repite una a una en seguida, salvo que Gmail pida
  esperar; entonces manda el plazo más largo. Si el freno sigue, no se entrega ningún código, porque el correo
  sin revisar podría traer otro, y se avisa y reintenta como antes. Un permiso
  retirado termina en seguida, sin reintentos.
- Codex revisó el cambio tres veces antes del commit. Señaló que versiones
  anteriores entregaban el código de la búsqueda con recientes sin revisar,
  daban por antiguos correos cuya fecha no habían visto, podían no avanzar
  nunca si Gmail listaba fuera de orden, reintentaban errores de permiso,
  ignoraban `Retry-After` o perdían el plazo más largo. Todo quedó corregido
  y probado.
- `comprobarLectorGmail` usa un Gmail simulado que responde 429 si recibe más
  peticiones simultáneas que las permitidas. Comprueba el código en el primer
  sondeo sin avisos, cinco peticiones simultáneas como máximo, un lote por
  sondeo mientras no hay código, ninguna cabecera repetida entre sondeos ni
  conexiones, un código sin indexar detrás de un correo antiguo conocido, que
  un segundo código fuera de orden vuelve ambiguo el intento, que sin
  completar esa revisión no se entrega el código, la repetición
  tras un freno pasajero, que un freno persistente no entrega código ni
  descarga correos, que `Retry-After` no se salta y manda el plazo más largo,
  y que un permiso retirado en las cabeceras termina sin reintentos.
  Cada punto se comprobó rompiendo a propósito el código que lo protege.

Segunda prueba real, con la corrección: sin ningún freno de Gmail y el
código encontrado 4 s después de empezar la búsqueda; 24 cabeceras, ninguna
repetida. El correo aún no había llegado en la primera consulta y la segunda
esperó 3 s. Por eso el sondeo pasa a consultar cada segundo durante los
primeros 20 s (`SoporteGmail.sondeoAgil`), cuando suelen llegar los códigos:
cada consulta cuesta dos listas y, con las cabeceras recordadas, casi nada
más. `comprobarLectorGmail` comprueba que un código que aparece en la segunda
consulta se lee en menos de 2 s. Un correo del remitente que aún no muestra el
código se relee al menos tres veces y durante 10 s: con consultas cada
segundo, tres lecturas solas dejarían a Gmail solo unos 3 s para terminar de
propagarlo (antes eran unos 9 s).

Quedan pendientes, vistos en la misma prueba: el diagnóstico normal no detecta
que falta el permiso del Llavero tras actualizar (conectar desde la Terminal
fallaba con «El Llavero requiere tu intervención» y el diagnóstico decía que
todo estaba listo), el registro anota consultas descartadas «por cambio de
red» repetidas con la VPN desconectada, y una consulta de la Terminal fue
rechazada una vez como «cliente no autorizado (pid 0)» antes de funcionar.

### Pendientes de las pruebas reales — 1 de diciembre de 2026

- **Diagnóstico y Llavero.** `nuvex diagnostico` no consultaba
  `SaludNuvex.requierePermiso`, el mismo indicador con el que General ofrece
  **Permitir…**. Ahora añade «Contraseñas · Permiso para usar las
  contraseñas» (con **Permitir…** como reparación) y, por conexión, la misma
  comprobación sin interacción que usa `conectar` (Codex señaló las
  contraseñas que siguen en el Llavero de 3.x). Ambos se refrescan sin
  diálogos antes de responder. Las comprobaciones de acceso comparten una
  generación: una lectura anterior no pisa un permiso recién concedido.
- **«Cliente no autorizado (pid 0)».** Era el sondeo de
  `ClienteControl.disponibilidad`: `nuvex` conecta y cierra antes de cada
  orden, y la app ya no podía identificarlo. Ahora se cierra sin anotarlo; un
  cliente vivo sin identidad sigue rechazado. `ControlChecks` lo reproduce.
- **«Cambio de red».** Un observador de solo lectura con `NWPathMonitor`
  mostró avisos en parejas cada 25–35 s con estado, interfaces, puertas de
  enlace y capacidades idénticos: solo cambiaba la calidad del enlace Wi‑Fi
  («LQM: good» ↔ «moderate»). `MonitorRed` compara ahora esa firma
  (`FirmaRed`), junto con la descripción de macOS sin la calidad del enlace,
  y solo avisa de cambios reales; `comprobarMonitorRed` lo cubre.
  Las líneas de pruebas que aparecían en el registro real son de días
  anteriores: hoy las pruebas escriben en su `EntornoNuvex`.
- **`nuvex diagnostico --profundo` sin diálogos** (decidido con el usuario):
  leía cada contraseña tras pedir Touch ID y podía mostrar el diálogo del
  Llavero (Codex lo señaló). Ahora usa la misma lectura sin interacción que
  `conectar` desde Terminal y, si falta un permiso, lo explica. No hay prueba
  automática de la lectura real: necesita el ayudante y el Llavero de la Mac.
- **El diálogo del Llavero aparecía igual al arrancar.** Al probar lo anterior
  en la Mac (compilación 205), el diagnóstico profundo agotó su espera: la
  lectura de la cuenta de Google al arrancar, marcada sin interacción, había
  abierto el diálogo de la clave maestra y lo esperaba con el cerrojo de la
  clave; todo lo demás esperaba detrás. Una sonda de solo lectura, autorizada
  por el usuario, confirmó que en el Llavero clásico ni `LAContext` ni
  `kSecUseAuthenticationUIFail` evitan el diálogo y que
  `SecKeychainSetUserInteractionAllowed(false)` responde al momento. Ahora
  `PuertaInteraccionLlavero` lo aplica solo durante cada operación silenciosa,
  y una silenciosa no espera a un diálogo abierto. Tras actualizar, Nuvex ya
  no debería abrir el diálogo por su cuenta: General ofrece **Permitir…**.
- `test_interaccion.sh` con teclado no pudo ejecutarse: macOS no dio el foco a
  la ventana de prueba mientras la Mac estaba en uso (también falla sin estos
  cambios). Se validó en modo sin foco (`GITHUB_ACTIONS=true`).

### Diferencias con el prototipo

- Se conservan el campo Nombre, «Mostrar en la barra de menús»,
  «Personalizar remitente y formato…» y «Probar».
- Avanzado añade los botones Restaurar… y Detalles…, que abren las subpáginas.
- El estilo de los avisos solo aparece en General cuando requiere una acción:
  sin autorizar, desactivados o solo en el Centro de notificaciones. Banners,
  el estilo por defecto de macOS, no cuenta (30 de noviembre de 2026); en
  Diagnóstico se muestra sin color de aviso, con «Cambiar a Alertas…».
  La frecuencia y la sección de permisos completa pasan a Diagnóstico.
- Se retiran los botones −/⋯ de la barra lateral. Importar pasa a Copias.
- «Códigos por correo» sigue pidiendo el archivo del cliente OAuth, porque el
  cliente propio de Nuvex aún no existe.
- La contraseña guardada se describe como «Guardada en el Llavero».
- «Todo listo» dice «Tus contraseñas y el ayudante de red están listos.»: el
  estado de salud no consulta el actualizador, así que no afirma que las
  actualizaciones estén al día. La fila «Actualización de software» de General
  solo dice «Al día» cuando la última búsqueda lo confirmó.
- Tras probar la 4.0 (revisión de la propuesta del 28 de noviembre de 2026):
  Automatización vuelve a la barra lateral, debajo de Códigos por correo, con
  el nombre que ya usan la skill, las reglas de los agentes y el CLI.
  Actualización de software sigue dentro de General, con el título de la 3.5,
  y el globo de una versión nueva aparece en su fila y en General. Las filas
  de General que abren algo llevan icono, y el título de cada desplegable
  también lo abre y lo cierra.

### Revisión previa al commit

Codex revisó la fase dos veces. Se corrigió lo siguiente:

- «Comprobar acceso…» lee la contraseña indicada en lugar de desbloquear solo
  la clave del almacén.
- El almacén avisa cuando la clave queda disponible o se aparta, desde
  cualquier pantalla, y la salud se vuelve a consultar. Así, Conectar no queda
  bloqueado tras conceder el permiso en otra página.
- Solo se publica la consulta del almacén más reciente.
- Una comprobación interactiva en curso bloquea las pulsaciones repetidas.

`comprobarAvisoDisponibilidad` cubre el aviso y se verificó por mutación.

### Verificación

- **Pruebas automáticas**: `test_configuracion` cubre la prioridad de
  `EstadoSalud`. `test_icono` cubre el tamaño de 18 pt, la condición de
  plantilla, que todos los estados y fotogramas sean distintos, el color del
  núcleo en ambas apariencias y la caché. Además se ejecutó la suite completa.
- **Inspección de renderizados** (`Nuvex/scripts/capturas.sh`, datos
  ficticios): hoja de iconos clara y oscura, General con Avanzado a 780 y
  1180 pt en ambas apariencias, Diagnóstico, panel, General y conexión tras
  actualizar, y Códigos por correo.
- **Límites de las muestras**: fuera de pantalla, el indicador de la barra
  lateral sale blanco o hueco, Eliminar conserva el recuadro de fila y no se
  representan la barra de herramientas ni el icono sobre la barra de menús
  real.
- **Validación manual pendiente** (fase 6): ver el icono a color sobre barras
  claras, oscuras y translúcidas; el diálogo único del Llavero tras actualizar
  desde 3.4 y 3.5; VoiceOver y teclado en General y en la página de cada
  conexión.

## Mejora integral de estado, alta y automatización — noviembre de 2026

Trabajo local en cuatro fases, cada una integrada, probada y revisada por un
segundo agente antes de la siguiente. No se instaló, publicó ni distribuyó una
versión, no se cambió ninguna VPN real y no se tocaron cuentas ni contraseñas
de la persona.

### Cambios por fase

| Fase | Tarea de la persona | Cambio |
| --- | --- | --- |
| 1. Estado y credenciales | Saber si está conectada y no enviar su contraseña a otro servidor | `nuvexctl list` distingue consulta fallida (código 4), lista vacía válida y primer uso. Una sola interpretación del estado (`EstadoEfectivo`) para panel, Ajustes y Terminal; las respuestas antiguas o vencidas se presentan como «estado sin comprobar» (`estado_no_confirmado` en el protocolo 2, sin valores nuevos). Cada contraseña queda vinculada a servidor canónico y usuario (`credenciales.json`, sin secretos); si cambia el destino se pide antes de aplicar y, si falla la escritura, se conserva el acceso anterior. La recuperación optativa hace un intento y reconcilia el estado tras reanudar |
| 2. Alta, barra de menús y Ajustes | Añadir una conexión y entender qué falla | Un solo formulario de alta desde el panel, ⌘N y Ajustes, con el error junto a cada campo y foco en el primero. El panel antepone los avisos que bloquean (código, ayudante, consulta) y relega los informativos; una acción por fila; búsqueda con más de ocho conexiones conservando los atajos. Permisos agrupados por tarea: Conectar, Recibir códigos, Terminal y asistentes. Reapertura según el criterio documentado en `ReaperturaNuvex` |
| 3. Gmail, códigos y Automatización | Recibir el código del intento correcto y preparar asistentes en una acción | La lectura se liga al intento. Si el código puede ser de otro intento o de otra conexión del mismo remitente, no se rellena ni se envía: se explica y la entrada manual sigue disponible. Se mantienen límites, backoff y papelera. Automatización prepara cada componente por separado, muestra el resultado de cada uno y «Reintentar lo pendiente» aplica solo lo pendiente y sus requisitos, sin restaurar accesos revocados después |
| 4. Importación, diagnóstico y actualización | Traer conexiones compartidas y pedir ayuda sin exponer datos | Vista previa por perfil: qué se aplica, qué pasa con la contraseña y qué queda pendiente, con «Añadir contraseña…» o «Abrir conexión» al terminar. La exportación compartida no lleva secretos, y la que incluye contraseñas omite las que no constan de su servidor y usuario. «Importación completa» solo si cada conexión puede conectar ya. Diagnóstico agrupado por áreas (red, conexiones, contraseñas, automatización, app) y redactado en nombres, detalles y conexiones: correos, direcciones IP, tokens largos y carpetas de usuario. Sparkle explica cuándo se instala y que un fallo de descarga o verificación no instala nada |

### Métricas antes y después

| Medida | Antes | Después |
| --- | --- | --- |
| Campos obligatorios para una conexión | 3 (servidor, usuario, contraseña) | 3, sin cambio |
| Acciones para conectar una conexión nueva desde Ajustes | 2 (guardar y después conectar) | 1 (Conectar, en el mismo formulario del primer uso) |
| Errores de alta visibles a la vez | Uno global en la barra inferior | Cada uno junto a su campo, y el recuento si hay más de uno |
| Ayudante que no responde | Comprobar en cada fila y averiguar la causa | Un aviso prioritario con una acción: Preparar… |
| Código de correo ambiguo | Podía rellenarse el código de otro intento | Ninguno enviado; entrada manual inmediata con el motivo |
| Importación que cambia servidor o usuario | La contraseña anterior podía reutilizarse para el nuevo destino | Se aplica sin la contraseña y queda pendiente; un clic en «Añadir contraseña…» |
| Automatización con un componente fallido | Repetir la configuración completa | «Reintentar lo pendiente», sin tocar lo ya listo ni lo revocado |

### Verificación

- Pruebas automáticas: todas las suites de `tests/*.sh` y 45 pruebas de Python.
  Regresiones nuevas para el estado no confirmado, el plan y el registro de
  credenciales (migración, huérfanas, registro dañado), la alta por campo, la
  reapertura y la búsqueda, la atribución de códigos, la redacción, la
  preparación por componente y el reintento acotado, y la vista previa de
  importación. `bash tests/test_interaccion.sh` comprobó eventos locales en
  ventanas de muestra.
- Inspección de renderizados: `bash Nuvex/scripts/capturas.sh` antes y
  después (95 y 99 vistas, en claro y oscuro, tamaños mínimo y amplio). Se
  añadieron la alta con errores por campo y el código ambiguo.
- Revisión: tras cada fase, un segundo agente hizo una revisión adversaria en
  solo lectura. Se contrastaron y corrigieron sus hallazgos, entre ellos
  carreras entre la comprobación de ambigüedad y la reserva del correo, filtros
  de Gmail que se solapaban por asunto, un reintento que podía restaurar un
  acceso revocado, una exportación que podía trasladar una contraseña a otro
  destino y textos de Sparkle que prometían una reversión no comprobada.

### Límites y validación pendiente

- VoiceOver, el foco con teclado en las ventanas reales, los diálogos de macOS
  y una conexión VPN real requieren una prueba manual.
- `nuvexctl connect` usado directamente, sin la app, no consulta los vínculos de
  contraseña.
- La redacción es conservadora: una versión con cuatro números (1.2.3.4) se
  muestra como dirección IP y una huella SHA-256 como dato oculto.
- La atribución de códigos agrupa por remitente: dos conexiones del mismo
  remitente que esperan a la vez reciben ambas la entrada manual.

### Segunda ronda: coherencia, estado y reparación del ayudante

Una revisión integral detectó seis problemas. Cada uno se confirmó en el código
antes de corregirlo.

| Hallazgo | Corrección | Evidencia |
| --- | --- | --- |
| 1. Exportación con contraseñas | La contraseña exportada y la identidad de su perfil se leen de una misma instantánea. Si un guardado está en curso o algo cambia durante la lectura, no se escribe ningún archivo, se conserva la selección y el botón pasa a «Reintentar». Se mantienen la confirmación única, el cifrado y la exportación sin contraseñas | Lector falso que se detiene a mitad de la lectura, junto con el caso normal (`test_configuracion.sh`) |
| 2. Consultas de estado antiguas | Cada consulta lleva su revisión y su generación de red. Un cambio de red o una reanudación invalidan las anteriores. Si la respuesta vigente tarda más de 3 s, las filas muestran «Comprobando el estado…»; antes, conservan su último estado confirmado y sus botones, para que desconectar una VPN (que cambia la red) no haga parpadear las demás. La recuperación y Terminal esperan siempre la respuesta vigente. Una respuesta antigua no cambia filas, avisos, caídas, confirmación del túnel ni uso del correo, y tampoco responde a Terminal. Los disparadores duplicados se agrupan en una consulta. Cancelar e Introducir código siguen disponibles | `--verificar-interfaz`: respuesta retrasada, cambio de red o reanudación, consulta posterior en ambos órdenes, consulta nueva fallida y recuperación ya cancelada |
| 3. Reparación del ayudante | `install-helper` establece primero el estado. Si la consulta de túneles responde, se reinstala o, con túneles activos, solo se repara la autorización. Si falla y los componentes están al día, también se repara solo la autorización. Si no se puede comprobar y hay un motor activo o indeterminado, se detiene y lo explica sin reemplazar motor, bibliotecas ni configuración protegida | Ocho casos con sustitutos y rutas temporales (`--dry-run`, sin el instalador real): ayudante ausente, consulta fallida, lista vacía válida y túnel activo |
| 4. Vínculo pendiente | Si falla la escritura final de `credenciales.json`, el resultado del guardado lo indica, la memoria y el disco aplican la misma política y el vínculo se completa al recargar o guardar, sin volver a pedir la contraseña mientras siga en el Llavero | Por separado: fallo de preparación, fallo de la escritura final y recarga posterior |
| 5. Automatización | La cabecera muestra el permiso efectivo (bloqueada, con confirmación o sin intervención) y cuántas conexiones están excluidas. «Abrir Nuvex al iniciar sesión» es una opción independiente y cada asistente se puede preparar por separado. Se conservan «Reintentar lo pendiente», las revocaciones y la configuración ajena | Política bloqueada, confirmación, conexiones excluidas, inicio desactivado y reintento tras revocar |
| 6. Gmail por conexión | Desde la conexión o el panel de código se abre Cuenta de Google con «Volver a «X»». Al autorizar vuelve con la lectura activada; al cancelar o resolver el error, vuelve sin cambios. FortiToken sigue siendo la opción sencilla y el remitente y el formato quedan en «Detalles», plegado. Una edición no válida no se guarda. La prueba usa la configuración guardada de esa conexión | OAuth simulado y validación de campos (`test_correo.sh`) |

En la misma ronda también se corrigió lo siguiente:

- La alta desde «+» ya no da por cumplido el formulario con una conexión
  anterior.
- La lectura de Gmail considera las solicitudes abiertas de otras conexiones.
- Terminal no informa «desconectando» como conectada.
- `ControlRemoto` tiene ahora una prueba con motor y reloj controlables:
  consulta vencida, respuesta antigua, estado conectado previo y confirmación
  válida posterior.
- La prueba Python del estado JSON usa una ruta temporal, con un caso aparte
  para un ayudante instalado que no responde.

Una revisión adversaria posterior encontró siete puntos y se corrigieron seis:

- `engine_processes` ya no usa una tubería. Con `pipefail`, una lista de
  procesos larga podía leerse como «sin motor». La regresión con 6000
  procesos falla con la versión anterior.
- Una contraseña nueva que no se pudo confirmar en el Llavero queda con su
  vínculo desconocido y no recupera el destino anterior.
- Terminal no da por vigente una respuesta si la red cambió antes de
  consumirla. Se espera a la consulta nueva y, si no llega, el estado queda sin
  confirmar.
- Si al volver de Google no se puede activar la lectura, Nuvex sigue en la
  cuenta con el motivo y «Reintentar».
- Cancelar en Google vuelve a la conexión en lugar de presentarse como un
  problema.
- La cabecera de Automatización solo cuenta las conexiones activadas, como
  Terminal.

No se cambió un punto: las consultas que siguen a detener o cancelar. Esas
consultas confirman una detención pedida por la persona, y un cambio de red no
reactiva un túnel detenido, porque la recuperación solo actúa sobre caídas
observadas.

Verificación de esta ronda:

- Pruebas automáticas: compilación, las 47 pruebas de Python, las suites de
  `tests/*.sh`, `bash tests/test_interaccion.sh` y `git diff --check`.
- Inspección de renderizados: 103 vistas en claro y oscuro, comparadas con las
  anteriores. Se añadieron la cabecera de Automatización con su permiso, el
  editor con remitente personalizado y Cuenta de Google abierta desde una
  conexión.
- Sin validación real: no se probaron VoiceOver, el foco en las ventanas
  reales, los diálogos de macOS, una autorización real en Google ni una
  reparación del ayudante sobre la instalación de la persona.

### Tercera ronda: intentos en curso, éxito remoto y regreso de Google

Una revisión independiente dejó tres casos abiertos. Se confirmaron en el
código vigente y se corrigieron.

| Caso | Corrección | Evidencia |
| --- | --- | --- |
| Reparar el ayudante con una VPN arrancando | `list-status` solo cuenta túneles establecidos, así que una lista vacía ya no basta. La instalación completa exige también que no haya ningún `openfortivpn` en marcha. Con un intento en curso solo se repara el ayudante si los componentes están al día; si no, se detiene y explica cómo continuar. Ya con la autorización de macOS, el instalador aparta las reglas de sudo de Nuvex de todas las cuentas, porque el motor es compartido. Después comprueba de nuevo el motor y cualquier arranque de un ayudante, y repone las reglas si hay algo en marcha o no se puede comprobar. Root avisa a `nuvexctl` mediante el error de la autorización, sin escribir en la carpeta temporal de la cuenta | `tests/test_nuvexconfig.py` con rutas y procesos ficticios: lista vacía con motor arrancando, ausencia confirmada, procesos ilegibles y un intento que empieza entre la comprobación inicial y el reemplazo. La comprobación privilegiada se ejecuta con un `sudoers.d` de dos cuentas y un `ps` temporales, e incluye el arranque de otra cuenta; nunca corre el instalador real |
| `nuvex conectar` con un estado invalidado | La espera de `conectar` solo informa éxito y solo avisa con una observación vigente: sin fallo de consulta y sin un cambio de red o reanudación pendiente. Al vencer, distingue un intento que sigue en curso (`tiempo_agotado`) de un túnel que quedó sin confirmar (`estado_no_confirmado`). Conserva el plazo, la cancelación y la entrada del código, y no añade valores al protocolo 2 | `--verificar-interfaz` con motor y reloj controlados: éxito normal, cambio de red antes de responder con consulta nueva válida, fallida o pendiente. Con la condición anterior, la prueba falla |
| Regreso de Google a otra VPN | Cada inicio de sesión tiene su intento. `CuentaGoogle` publica cómo terminó (autorizado, cancelado o fallido) y `OrigenGmail` solo atiende al intento lanzado desde su recorrido. Abrir la configuración desde otra conexión, volver sin activar o eliminar la conexión deja sin efecto el resultado tardío. Solo se activa la lectura en una conexión que sigue guardada. El consentimiento de Google se conserva aparte | OAuth simulado con la redirección local real de Nuvex y Llavero y tokens ficticios: éxito normal, A → B durante la espera, eliminación de A, cancelación en Google y en Nuvex, abandono del recorrido y reintento cuando no se puede guardar. Si no se desvincula el intento al cambiar de conexión, la prueba falla |

Verificación de esta ronda:

- Pruebas automáticas: compilación de depuración, las 49 pruebas de Python,
  las suites de `tests/*.sh`, `bash tests/test_interaccion.sh` y
  `git diff --check`.
- Inspección de renderizados: Cuenta de Google abierta desde una conexión, en
  claro y oscuro. No cambió ninguna otra pantalla.
- Revisión adversaria: la de esta ronda encontró dos puntos en la comprobación
  privilegiada, y ambos se corrigieron: los arranques de otras cuentas y el aviso de root a través
  de la carpeta temporal. No encontró fallos en `conectar` ni en el regreso de
  Google.
- Validación simulada, no real: no se reparó el ayudante instalado, no se
  conectó una VPN real ni se autorizó una cuenta de Google real.

### Cierre de la reparación concurrente y la caída en Terminal

- La instalación completa y la reparación limitada comparten un bloqueo de
  la Mac, adquirido después de la autorización de macOS. Si otra operación
  está en curso, Nuvex pide esperar. La instalación completa sigue comprobando
  los arranques, incluidos los ayudantes anteriores. Solo aparta reglas con
  el formato y permisos que instala Nuvex. Las reglas apartadas y la marca
  de instalación pendiente sobreviven a una interrupción abrupta. Al volver
  a preparar el ayudante, Nuvex completa o verifica los componentes antes de
  restaurar esas reglas, incluso si el ayudante de la cuenta actual ya responde.
- Cuando dos consultas vigentes confirman una caída y el intento terminó,
  `nuvex conectar` devuelve `caida` con motivo `desconectada`, sin esperar a
  que venza el plazo ni avisar de éxito. Si el intento sigue en curso al vencer,
  conserva la indicación de espera. Si terminó sin un resultado concluyente,
  devuelve `estado_no_confirmado`. El protocolo 2 conserva sus valores.
- Las regresiones del instalador usan dos cuentas ficticias y archivos
  temporales. Comprueban exclusión mutua, interrupción, recuperación de la
  otra cuenta y conservación de una regla ajena. La prueba de Terminal usa
  motor y reloj simulados. Pasaron las 51 pruebas de Python, `test_control.sh`,
  `test_interaccion.sh`, la compilación de depuración y `git diff --check`.
  La instalación real y macOS 14 siguen pendientes de comprobación en equipo
  de prueba.
- Si una preparación anterior quedó a medias y hay una VPN de Nuvex en
  marcha, sus reglas siguen apartadas y no se puede desconectar desde Nuvex.
  El instalador lo distingue y Nuvex pide reiniciar la Mac en lugar de
  «termina o cancela ese intento».
- La regla de sudo de cada cuenta se llama ahora `nuvex-<uid>`. sudo ignora
  los archivos de `sudoers.d` con un punto, así que una cuenta como
  `juan.perez` nunca quedaba autorizada con `nuvex-<cuenta>`. Al preparar el
  ayudante se sustituye la regla anterior de la cuenta. Las de otras cuentas
  conservan su nombre, salvo las que llevan un punto, que vuelven con el
  nombre por uid. Solo cuentan como reglas de Nuvex las que autorizan el
  ayudante del mismo uid o de la misma cuenta que indica su nombre.
- Evidencia: pruebas con `write_rule` real, un `sudoers.d` temporal con
  cuentas con y sin punto, una regla falsificada que se conserva y una
  instalación pendiente con el motor en uso. `visudo -c` valida la regla sin
  privilegios. Pasaron las 53 pruebas de Python, las suites de `tests/*.sh`,
  `test_interaccion.sh` y `git diff --check`.
- Antes de publicar una regla nueva o recuperada, el instalador comprueba
  con macOS que la cuenta corresponda al UID del ayudante. Solo se archivan
  las reglas apartadas cuya identidad macOS contradice: la cuenta tiene otro
  UID o el UID pertenece a otra cuenta. Si la consulta falla (`id` no
  distingue una cuenta eliminada de un directorio de red sin respuesta), la
  regla queda inactiva en espera con un nombre único (`.nuvex.espera.*`), que
  no sustituye a otra regla en espera ni cuenta como instalación a medias. Se
  vuelve a comprobar en cada preparación y, una vez confirmada, se repone con
  el nombre por UID; si macOS contradice su identidad, se archiva. Una regla
  vigente y verificada para ese UID
  sustituye a la apartada. Se reponen las reglas verificadas de otras cuentas
  y el aviso distingue las reglas archivadas de las que esperan confirmación.
  El instalador emite esos avisos también por la salida de errores, que es lo
  único que macOS entrega si falla, y Nuvex los añade al error de la
  preparación. Una cuenta cuya regla quedó archivada o en espera ve al abrir
  Nuvex que el ayudante no responde y la acción «Preparar…», que repone solo
  su regla.
- La comprobación inicial y la privilegiada comparten el mensaje cuando
  una instalación pendiente bloquea la reparación. Con un motor detectado
  que Nuvex no puede detener, se pide reiniciar antes de preparar de nuevo.
  Si el estado no se pudo comprobar, se indica esa incertidumbre y se ofrece
  reintentar primero. Las regresiones usan identidades, procesos y rutas
  ficticias, sin instalar el ayudante real.

## Revisión nativa de macOS 27

La primera versión configurable (`21822ce`) ya usaba `MenuBarExtra`, una lista
lateral con `Label`, formularios y botones estándar. El primer panel de código
(`9069083`) usaba una composición centrada y un `TextField` redondeado.
Se recuperó esa composición a partir del panel anterior a las exploraciones
(`1d5f804)), con los controles estándar y las mejoras vigentes de
solicitudes simultáneas, recuperación de foco y un
marco limitado a la pantalla. La referencia de diseño es macOS. Enlace,
Selector y Trayecto quedan como exploraciones cerradas.
[Diseñar para macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) ·
[Modernize your AppKit app](https://developer.apple.com/videos/play/wwdc2026/289/).

| Superficie | Conservar | Sustituir o simplificar |
| --- | --- | --- |
| Ventanas y diálogos | `Settings`, `NSWindow`, `NSPanel` y confirmaciones del sistema. El panel flotante conserva la solicitud al cambiar de app y ofrece volver a ella por perfil. | Usar fondo y controles estándar en el panel de código, con una sola cabecera de tarea. |
| Barra lateral y listas | `NavigationSplitView`, `List(.sidebar)`, selección y acciones de cada conexión. | Los iconos cuadrados tintados y el color manual de selección pueden delegarse a `Label`, SF Symbols y la barra lateral del sistema. |
| Formularios | `Form`, `Section`, `DisclosureGroup`, `SecureField` y validaciones en contexto. | Usar el fondo del sistema donde el formulario lo permita. El campo de código ya delega borde, foco y tipografía a macOS. |
| Barra de menús | `MenuBarExtra(.window)` permite mostrar a la vez acciones y estados de varias VPN. El icono identifica a Nuvex. | Evaluar botones estándar para comandos y un `ProgressView` para el anillo animado. La fila compuesta sigue teniendo sentido cuando combina estado, acción y detalles de una VPN. |
| Botones, color y materiales | Roles de botones, atajos, color de acento del sistema, etiquetas semánticas y estilo de sistema en la navegación. | Evitar imponer una cápsula de vidrio a cada acción. En el panel de código la acción por omisión y el fondo los proporciona el sistema. |

La intervención se limita a la verificación. `Enviar código` entrega el mismo
valor al intento vigente y `Cancelar` conserva su acción. SwiftUI mide el bloque
del campo, el mensaje y los botones. AppKit ajusta la altura y la limita a la
pantalla. Si el bloque no cabe, puede desplazarse. Los avisos de correo describen
el problema y permiten seguir introduciendo el código a mano. Los diagnósticos
técnicos conservan su contexto en Ajustes.
[TextField](https://developer.apple.com/documentation/swiftui/textfield) ·
[NSHostingController.sizingOptions](https://developer.apple.com/documentation/swiftui/nshostingcontroller/sizingoptions).

En macOS 27.2 se capturó directamente el panel compilado, en claro y oscuro.
A 360 pt de ancho abrió con 180 pt de alto para entrada manual, 208 pt
durante la búsqueda y 269 pt con un aviso de sesión caducada. Un nombre
largo y un aviso se ajustaron a 300 × 301 pt. La prueba gráfica verificó
que un aviso amplía el panel y, al desaparecer, recupera su altura y conserva
el foco. También se probaron Retorno vacío, un código alfanumérico y Escape
con datos ficticios. Quedan pendientes VoiceOver y la revisión en macOS 14.

### Fases 0 y 1: SDK de macOS 27 y controles del sistema

**Fase 0.** `build.sh`, `capturas.sh` y las pruebas compilaban con el SDK de
macOS 26.5 aunque la Mac de desarrollo tiene macOS 27.2. Ahora usan el SDK de
las herramientas seleccionadas (`xcrun --sdk macosx --show-sdk-path`, 27.2) y
`SDKROOT` lo sigue sustituyendo. El binario declara `minos 14.0` y `sdk 27.2`.
El motor se reutilizó de la caché sin recompilar, así que el ayudante instalado
sigue siendo válido. La publicación en GitHub Actions usaba entonces el SDK del
ejecutor `macos-26`. Desde la preparación de 3.5.0 usa la imagen `xcode-27` con
el Xcode y el SDK fijados en `Nuvex/TOOLCHAIN`.

**Fase 1.** `estiloBoton` usa `.borderedProminent` y `.bordered` en lugar de
`.glassProminent` y `.glass`. El sistema elige la forma según el tamaño y los
botones del contenido dejan de ser vidrio sobre el vidrio del panel. Ventanas y
formularios usan el fondo del sistema en lugar del grafito `#16171A` y la
niebla `#F5F5F7`: desaparecen `Paleta.fondo`, `Paleta.fondoFormulario` y
`fondoVentana()`. `Paleta.ventana` queda como referencia para medir contraste.

Superficies medidas en macOS 27.2: ventana `#FFFFFF` / `#1E1E1E`; formulario
agrupado `#FFFFFF` con secciones `#F9F9F9` en claro y `#282828` con secciones
`#313131` en oscuro. Los textos informativos superan 4,5:1 en todas; el mínimo
es `infoTexto` sobre una sección oscura (4,59:1). La prueba de interfaz añade el
fondo de formulario del sistema (`underPageBackgroundColor`).

Las capturas dibujan solo la vista, sin la ventana. Por eso el panel del código
salía sin fondo en oscuro. `Captura.guardar` pinta ahora el fondo de ventana del
sistema detrás de cada vista.

### Fase 2: panel de la barra de menús

El nombre de cada fila pasa de `cuerpoEnfasis` a `cuerpo` y el estado, de
`apoyo` (12 pt) a `Tipo.estadoFila` (`.subheadline`, 11 pt), la densidad de los
módulos del Centro de control. El panel mide 340 pt en lugar de 360: los
botones de fila caben en una línea. La cabecera resume el conjunto con
`Formato.resumenPanel`. Antes, una VPN conectando ocultaba la activa
(«Conectando…»); ahora dice «1 conectada · 1 conectando». Cada VPN cuenta una
sola vez (`Formato.conteoPanel`). El orden de prioridad es desconectando,
conectando y conectada. Una cancelación conserva `.conectando` hasta
confirmarse y no debe sumar dos veces. La descripción del icono para VoiceOver
usa el mismo conteo, por ejemplo «Nuvex, 1 conectada, 1 conectando». Antes
decía solo «conectando» aunque hubiera otra activa. La prueba de interfaz cubre
estas combinaciones. La revisión de Codex detectó el doble conteo y la
diferencia entre la cabecera y el icono.

La navegación con flechas por «Añadir conexión…», «Ajustes de Nuvex…» y «Salir
de Nuvex» queda pendiente. Con eventos locales, la ventana de prueba no llega a
ser la ventana activa, y sin ella SwiftUI no entrega el foco. No se pudo
comprobar si un cambio funcionaba, así que no se añadió. Hay que revisarlo a mano
en el panel real, con «Navegación con teclado» activada y desactivada.

### Fase 3: Ajustes

La barra lateral empieza por las conexiones, que son la tarea diaria; General,
Actualización, Ayudante de red, Automatización y Cuenta de Google pasan a una
sección «Nuvex» debajo. Todas las conexiones usan el mismo tono
(`Paleta.conexion`, azul del sistema). Antes, uno de diez tonos elegido por el
identificador podía coincidir con el verde de «conectada» o el naranja de
aviso; ahora el color queda para el estado.

Los pies de sección dicen lo indispensable. La contraseña guardada se lee
«En el Llavero» y desaparece el pie que lo repetía. El pie de recuperación
pasa a «Un solo intento cuando vuelva la red. Si falla, conecta desde la barra
de menús.» y el de permisos, a «Tu decisión se conserva al reiniciar y
actualizar. Los permisos de macOS y de Google se retiran en su propio
servicio.». En Automatización, el subtítulo dice lo primero que falta y cómo
resolverlo: instalar el comando, un comando ajeno o de otra copia, una
compilación sin comando, permitir Nuvex en los ítems de inicio, abrirlo con la
sesión o preparar un asistente concreto (o revisar su configuración ajena).
Cuando está lista nombra solo los asistentes detectados, por ejemplo «Codex y
Claude Code pueden usar el comando oficial.». «Actualizar» deja de ser la
acción con tinte cuando ya no falta nada. La muestra de depuración simula el
inicio de sesión para no depender del registro real de macOS. Los textos salen de
`ResumenAutomatizacion` (`Modelos.swift`), y la prueba de interfaz cubre cada
caso: comando ausente, ajeno, de otra copia o no incluido; inicio de sesión
inactivo o pendiente de permiso; asistente sin preparar o con configuración
ajena, y el estado listo con dos, uno o ningún asistente detectado.

La revisión de Codex detectó que el primer texto pedía instalar el comando
aunque no se pudiera (compilación sin comando o comando ajeno) y que el estado
listo nombraba asistentes no instalados. Ambos casos se corrigieron. El orden
de la barra lateral, la selección guardada y el icono no tuvieron hallazgos.
Quedan para revisión manual el foco con teclado en la barra lateral, VoiceOver
y «Aumentar contraste». En las capturas fuera de pantalla, el título de sección
de la barra lateral sale muy oscuro en modo oscuro, como ya pasaba antes. Hay
que comprobarlo en la ventana real.

### Fase 5: icono de la barra de menús

Todos los estados son imágenes de plantilla y macOS las tiñe según la barra,
como los iconos del sistema. Conectada es el hexágono relleno con la marca
recortada; conectando, el contorno tenue con un tramo opaco que avanza; y
atención, una insignia rellena con la exclamación recortada. Antes, conectada
y conectando eran verdes y atención usaba una insignia naranja, que no se
adaptaban a una barra tintada ni a «Aumentar contraste».

### Fase 4: alta

Al pulsar **Conectar**, el formulario sigue a la vista y desactivado, así que
la persona ve qué datos se están usando. La barra inferior muestra el paso en
curso y su resultado: «Guardando la conexión…», «Autoriza la conexión en
macOS», «Conectando con <servidor>…», el código, un error, una cancelación o
una conexión guardada sin conectar, con sus acciones (Cancelar, Introducir
código, Revisar datos, Reintentar, Conectar, Editar datos o Cerrar). Solo una
conexión confirmada, con el estado comprobado y sin autorización pendiente,
conserva la pantalla de confirmación. Antes, una pantalla centrada sustituía
el formulario desde el primer momento y un error obligaba a volver a él para
ver los datos. La ventana del código no cambia en esta fase.

La prueba de interacción abre el alta con un intento de muestra. Comprueba que
el servidor sigue visible y desactivado mientras conecta, con el indicador de
progreso, que un error mantiene los datos y que Retorno («Revisar datos») los
vuelve editables. También comprueba que una conexión confirmada muestra su
pantalla y Retorno la cierra. Espera cada condición con un plazo máximo en
lugar de pausas fijas. Con la versión anterior, la prueba falla. No pulsa
Cancelar: sin un intento real, cancelar pediría al ayudante detener un túnel.
SwiftUI dibuja los textos de la barra sin vistas de AppKit, así que su
redacción se revisa en las capturas. El foco al volver a los datos tampoco se
comprueba, porque la ventana de prueba no llega a ser la activa.

La revisión de Codex detectó que, mientras conectaba, «Conectando con…» tapaba
un estado sin comprobar. Ahora la autorización pendiente y el estado sin
comprobar tienen prioridad, como en la pantalla de resultado. Quedan para
revisión manual VoiceOver, que no anuncia los cambios de la barra (tampoco lo
hacía antes), el foco tras «Revisar datos» y textos muy largos a 520 pt.

### Fase 6: limpieza del sistema de diseño

Se retiró lo que ninguna pantalla usaba y solo aparecía en la referencia
visual: la escala `Elevacion`, `Sombra`, el modificador `.superficie(_:)`, el
vidrio a medida (`NivelVidrio`, `.vidrio` y `.grupoVidrio`), `EstiloPresion` y
los colores `superficieElevada`, `superficieFlotante`, `brillo` y `bordeLuz`.
La referencia visual pierde las secciones «Profundidad» y «Liquid Glass», y
sus muestras usan un fondo propio. `STYLE_GUIDE.md` describe solo lo que
existe: la profundidad y el vidrio los aportan los componentes del sistema. Las
pantallas de la app no cambian.

## Revisión de octubre de 2026

Revisión y refinamiento del 28–29 de octubre de 2026. No se instaló, publicó ni
distribuyó una versión. La prueba VPN autorizada se realizó con la copia
instalada, 3.3.0 (159); los cambios locales se comprobaron por separado.

## Dirección y fundamentos

Nuvex se organiza alrededor de tres tareas: añadir una conexión, conectarse y
recuperarse de un problema. La configuración avanzada conserva sus capacidades,
pero deja de ser una condición para entender el uso cotidiano.

Se consultaron las referencias oficiales de Apple sobre
[primer uso](https://developer.apple.com/design/human-interface-guidelines/onboarding),
[configuración](https://developer.apple.com/design/human-interface-guidelines/settings),
[respuesta de la interfaz](https://developer.apple.com/design/human-interface-guidelines/feedback),
[accesibilidad](https://developer.apple.com/design/human-interface-guidelines/accessibility)
y [materiales](https://developer.apple.com/design/human-interface-guidelines/materials).
Las decisiones derivadas son: valores predeterminados fiables, ayuda junto a la
tarea, estado y recuperación en contexto, controles nativos y opciones que se
revelan cuando hacen falta. No se añadieron dependencias ni cambios de esquema.

## Vistas de referencia

| Primer uso en claro | Primer uso en oscuro |
| --- | --- |
| ![Añadir conexión en claro](guia-estilo/primer-uso-claro.png) | ![Añadir conexión en oscuro](guia-estilo/primer-uso-oscuro.png) |

| Panel en claro | Panel en oscuro |
| --- | --- |
| ![Panel en claro](guia-estilo/panel-claro.png) | ![Panel en oscuro](guia-estilo/panel-oscuro.png) |

## Fricciones y resolución por flujo

| Tarea | Fricción comprobada en el código anterior | Dirección e implementación |
| --- | --- | --- |
| Añadir la primera conexión | Portada y lista de pasos obligatorias antes del formulario; nombre requerido; elección de TLS expuesta desde el inicio | Formulario directo. Solo servidor, usuario y contraseña indispensables. Nombre automático a partir del servidor válido. Importación como alternativa junto a Conectar; esa acción guarda, prepara e inicia sin un segundo clic |
| Usar un servidor con requisitos especiales | La bienvenida no permitía huella ni realm y remitía a otra pantalla antes de conectar | `OpcionesServidor` compartido con Ajustes: certificado, huella, grupo de acceso, rutas y DNS disponibles en el mismo flujo. Se abre si ya hay personalización |
| Entender un guardado parcial | La bienvenida miraba cambios de un indicador global y la existencia del perfil; podía anunciar preparación completa sin todos los requisitos | `BorradorBienvenida` consume `ResultadoGuardado` de esa solicitud. Si falla la contraseña conserva los datos y no encadena una autorización del ayudante. Si falla el ayudante, detiene la secuencia. Si todo se prepara, conecta automáticamente y mantiene el resultado en la misma ventana; una conexión ya completada no vuelve a tratarse como primer uso pendiente al desconectarse después |
| Recuperar lo escrito | Reabrir la bienvenida recreaba todos sus estados | Borrador en memoria durante la sesión, incluido un guardado en curso. No se persisten contraseñas fuera del Llavero |
| Conectar y desconectar | Acciones implícitas en círculos; clic sobre el nombre para detalles; sin protección suficiente frente a desconexiones duplicadas | Acciones textuales, detalles mediante botón accesible y atajos conservados. Panel de 360 pt y estado a 12 pt para sostener legibilidad con las nuevas acciones. Estado de desconexión en curso y confirmación con una respuesta válida del motor |
| Saber si sigue conectado | Una consulta fallida dejaba visible el estado previo como si fuera actual | Panel y Ajustes muestran Estado sin comprobar y ofrecen consultar de nuevo. La conexión no se inicia usando un estado conocido como fallido |
| Recuperar una caída | Aviso y reconexión únicamente manual | Opción de un intento automático ejecutado, desactivada por defecto. La espera no consume el intento si la red vuelve a fallar. Espera cancelable de tres segundos, red disponible, perfil vigente y permisos existentes. Sin bucles ni conexión al arrancar |
| Completar un código | La ventana existente podía quedar detrás de otras y el panel solo permitía cancelar | Código… trae al frente la misma solicitud. Cancelación neutral; vencimiento de la espera comunicado como fallo recuperable |
| Activar lectura de Gmail | Copiar ID y secreto; selector desactivado de lectura en perfiles sin cuenta | Importar JSON de cliente de escritorio, conservar entrada manual y explicar que es opcional. Acceso directo desde la conexión para configurar Gmail. Reemplazar una sesión configurada requiere confirmación |
| Usar asistentes | Rutas y comandos en el recorrido normal aunque ya existía una acción de configuración integrada | Se conserva Configurar y su alcance; comandos y diagnóstico bajo desplegables, con revocación y exclusiones visibles |
| Proteger los datos | Un fallo de carga no era una precondición explícita del guardado | Se bloquea modificar perfiles hasta poder leerlos. Se evitan cargas simultáneas y cargas durante guardados |
| Reabrir Nuvex | Una app de barra de menús puede estar funcionando sin una ventana visible | Reabrir recupera primero el código o borrador pendiente; después prioriza una conexión con error, en curso o activa. No inicia una VPN por el mero hecho de abrir la app |

## Qué se resuelve automáticamente

- El nombre de una conexión nueva puede derivarse del servidor válido. Un nombre
  escrito, un perfil existente y una importación conservan su validación.
- El servidor admite su puerto predeterminado sin pedirlo por separado. Se
  conservan rutas y DNS habilitados de serie y la verificación del sistema.
- Se reutilizan ayudante y autorizaciones vigentes. No se vuelve a configurar
  Google por un error local del Llavero ni se amplían permisos de asistentes.
- Una recuperación consentida emplea el Llavero sin interacción. Si no puede
  leer la contraseña, solicita una acción manual en vez de mostrar un diálogo
  automático o reintentar indefinidamente.
- Los avisos de operaciones rutinarias de asistentes están desactivados de
  serie. Una elección explícita anterior se conserva; el panel sigue mostrando
  el estado y los fallos importantes permanecen visibles.
- La cuenta de Google puede prepararse a partir del JSON, sin copiar secretos.
  Su importación no concede acceso al correo.
- Los resultados y respuestas tardías se vinculan a la operación o al intento
  correspondiente. Un resultado antiguo no reemplaza otro intento posterior.

## Intervenciones que siguen siendo necesarias

| Intervención | Motivo |
| --- | --- |
| Servidor, usuario y contraseña | Nuvex no conoce las credenciales ni el servidor de cada organización |
| Confiar en un certificado propio, huella o grupo especial | No se puede inferir confianza ni pertenencia de forma segura; un intermedio que falta sí se completa solo si se demuestra |
| Autorizar el ayudante y, cuando corresponda, el Llavero o Touch ID | Son controles de macOS; Nuvex explica el propósito y reutiliza decisiones válidas |
| Crear un cliente propio e iniciar sesión en Google | Requisito del servicio actual. No hay un cliente compartido o verificado incluido; Google debe conceder el permiso de lectura |
| Elegir lectura de Gmail por conexión | Evita activar acceso sensible solo por tener una cuenta guardada |
| Activar recuperación, avisos, inicio de sesión o asistentes | Son decisiones independientes de la persona; se conservan políticas y exclusiones existentes |
| Desconectar túneles antes de cambiar perfiles que requieren actualizar el ayudante | Restricción de integridad y compatibilidad del motor existente |
| Eliminar, olvidar una cuenta, reemplazar una sesión o exportar contraseñas | Consecuencias importantes que conservan protección o confirmación |

## Verificación de la primera etapa

- Compilación SwiftPM de depuración y compilación completa del paquete local
  mediante `Nuvex/build.sh`, con firma ad hoc para no utilizar una identidad de
  publicación. El paquete solo se generó dentro del repositorio.
- 42 pruebas de Python: configuración, ayudante y OTP simulados, metadatos de
  actualización, versiones y comprobador de estado. Sin servidores VPN reales.
- Pruebas Swift y shell de interfaz, configuración, correo, preferencias de
  seguridad, núcleo, exportación, iconos, autorización de agentes, control,
  ciclo de app, publicación y versiones; prueba de actualización firmada.
- Regresiones añadidas: nombre automático y preservación del nombre escrito,
  rechazo de servidores inválidos, IPv6 y límite del nombre; presupuesto de
  recuperación; guardado parcial y contraseña conservada; resultados de otra
  operación que no acreditan éxito; cliente Google de escritorio válido y
  rechazo de archivos web, truncados, vacíos o con campos inválidos; avisos de
  asistentes silenciosos de serie con conservación de preferencias explícitas.
- Prueba de actualización E2E con servidor local y claves efímeras: instalación
  válida, fallo de red y firma inválida; se conserva la versión anterior cuando
  corresponde. Solo usa copias temporales, sin cambiar `/Applications`.
- Revisión del diff y comprobación de espacios con `git diff --check`.
- Capturas nativas con modelos ficticios en `.build-cache/capturas-ux/`.
  Incluyen primer uso, opciones especiales, error de guardado, preparación
  completa y pendiente, panel, estado desconocido, código, Google, asistentes y
  Ajustes a 780 × 580 y 1180 × 820, en claro y oscuro.

Los servicios de cuenta y permisos usan sustitutos de muestra durante las
capturas. No leen contraseñas reales ni ejecutan el diagnóstico del comando
instalado. El material se representa mediante su respaldo, no mediante la
composición de vidrio de una ventana interactiva. Los avisos de XPC de AppKit
en el renderizado y las advertencias de caché/deprecación de SwiftPM no impidieron
la compilación ni la generación de imágenes.

## Verificación del refinamiento

### Código y componentes locales

- Compilación de depuración y del paquete local, sin instalarlo. En esta etapa
  pasaron 42 pruebas de Python y las suites de interfaz, configuración, núcleo,
  seguridad, iconos y componentes de ventana.
- Regresiones de configuración: avance conservado; contraseña existente
  reutilizada solo si se conoce su disponibilidad; cancelación o fallo del
  ayudante que impide continuar automáticamente; preparación completa que permite
  pasar a conectar.
- Regresiones de interfaz: prioridad de reapertura, perfiles ocultos excluidos,
  recuperación aplazada sin consumir el intento y contraste AA de los textos
  informativos sobre las cuatro superficies opacas en claro y oscuro.
- `tests/test_interaccion.sh`: ventana de muestra, foco editable inicial, Tab
  entre campos, Retorno que valida y Escape que solicita cerrar. Se envían eventos
  locales exclusivamente a esa ventana. No es una prueba humana ni una prueba
  completa de navegación o VoiceOver.
- Capturas actualizadas: formulario con Conectar, progreso cancelable, conexión
  confirmada, permiso pendiente y rechazo de autenticación con Revisar datos.
  Inspección visual en claro y oscuro, sin considerarla interacción real.
- El foco del campo del código respeta Reducir movimiento. La etiqueta accesible
  de la barra no anuncia como conectada una VPN cuyo estado no se pudo comprobar.

Durante el desarrollo se ejecutó accidentalmente un binario anterior después de
una compilación fallida del verificador. Se detuvo exclusivamente ese proceso y
se comprobó que la app instalada seguía respondiendo y conservaba su conexión.
El script definitivo usa `set -euo pipefail` y solo ejecuta el verificador si la
compilación termina correctamente.

### Comprobaciones reales con la copia instalada

Con autorización explícita se ejecutó la desconexión y reconexión de la VPN
que ya estaba activa, dejando de nuevo esa conexión activa. El comando oficial
confirmó, por separado:

1. Resultado de desconexión con código cero y estado desconectada.
2. Solicitud real de código de verificación, lectura desde Gmail y resultado
   final conectado con código cero.
3. Diagnóstico sin diálogos: control, ayudante, política, confirmación inicial,
   firma, metadatos del Llavero y perfiles disponibles.

No se conservaron en Git ni en este documento el servidor, usuario, dirección
interna, remitente o código. Esta prueba acredita el túnel y la integración actual
con Gmail en la copia instalada. No acredita el flujo nuevo de la compilación
local ni acceso a un recurso interno: no se recibió un host y puerto autorizado.
Tampoco prueba permisos revocados; se reutilizaron las autorizaciones existentes.

### Límites observados del entorno

El sondeo sin solicitar permisos informó: acceso de Accesibilidad no concedido,
captura de pantalla no concedida, VoiceOver desactivado y preferencias de reducción
de movimiento, transparencia y aumento de contraste desactivadas. No se activó
ninguna de esas opciones. No se suspendió la Mac ni se cambió su red: esas acciones
afectan el equipo y requieren coordinación presencial.

## Revisión antes del commit — 29 de octubre de 2026

La revisión encontró y corrigió dos casos de cancelación:

- La espera de recuperación no contaba como conexión en curso para Terminal.
  Una petición de desconexión podía responder que ya estaba desconectada y dejar
  el reintento pendiente. Ahora la espera es cancelable por ambas interfaces y
  cancelar elimina la caída pendiente, evitando que otra actualización de red
  vuelva a programarla.
- Al cancelar después de terminar el proceso de conexión, faltaba aplicar la
  misma protección contra consultas antiguas que al desconectar. Ambas rutas
  comparten la aplicación de un estado de detención confirmado; durante su
  comprobación se bloquean órdenes de cancelación duplicadas.

Las regresiones usan modelos y respuestas ficticias: reconocen la espera como
operación en curso, la cancelan, simulan pérdida y recuperación de disponibilidad
de red y comprueban que no se reprograme. También rechazan confirmaciones ausentes,
fallidas o sin el perfil y solo actualizan el estado con una detención confirmada.
No sustituyen una interrupción física de red ni un servidor real.

Pasaron la compilación de depuración, la compilación completa local con firma
ad hoc, 42 pruebas de Python y las 15 suites Swift/shell, incluidas actualizaciones
firmadas y E2E sobre copias temporales. `git diff --check` no encontró errores.
Se revisaron nuevamente los renderizados de primer uso y panel; siguen siendo
muestras, no validación interactiva. No se instaló ni publicó una versión.

## Matriz y límites de validación

| Escenario | Evidencia disponible | Pendiente |
| --- | --- | --- |
| Primer inicio | Resultados y fallos probados; componentes con eventos locales; renderizados | Recorrido humano con datos reales en la compilación local |
| Uso habitual | VPN real desconectada y reconectada en la copia instalada | Acceso a recurso interno autorizado y convivencia de varias VPN |
| Permisos existentes | Reconexión y lectura real de Gmail satisfactorias; diagnóstico instalado correcto | Administrador, Touch ID, Llavero bloqueado/revocado y permisos de una instalación nueva |
| Fallos y lentitud | Regresiones y estados de error/cancelación; espera de recuperación que no consume el intento | Servidor caído, cancelación real durante OTP y red interrumpida en la compilación local |
| Cierre y reapertura | Prioridad probada y borrador fuera de la vista | Cerrar/reabrir físicamente cada ventana con la compilación local |
| Reposo y red | Observadores existentes y regresión de presupuesto | Reposo/despertar y cambio de red físicos |
| Claro y oscuro | Renderizados inspeccionados y contraste de paleta probado | Vidrio compuesto en ventana activa/inactiva y otras pantallas |
| Teclado y VoiceOver | Eventos locales de foco, Tab, Retorno y Escape; etiquetas revisadas | Recorrido completo con teclado, Acceso total con teclado y VoiceOver real |
| Preferencias de accesibilidad | Adaptación revisada en código y transición de foco corregida | Reducir movimiento/transparencia, Aumentar contraste y tamaño de texto en ventana real |

## Comprobaciones breves que requieren a la persona

Para validar la compilación nueva sin instalarla, en un momento en que puedas
interrumpir el trabajo, sal de la copia instalada y abre el paquete local
`Nuvex/Nuvex.app` desde Finder. Evita ejecutar ambas copias simultáneamente.
Al terminar, sal de la copia local y vuelve a abrir `/Applications/Nuvex.app`.
La firma local ad hoc puede hacer que macOS solicite acceso al Llavero. Para
añadir un perfil nuevo, primero desconecta las VPN activas: el motor lo exige
para actualizar el ayudante.

1. **Primer uso:** abre Añadir conexión, recorre los campos con Tab y pulsa
   Retorno vacío: debe avisar y enfocar el dato faltante. Introduce un perfil
   autorizado y pulsa Conectar una vez. Cancela un permiso cuando aparezca:
   debe conservar el avance sin repetirlo. Reabre y continúa cuando quieras.
2. **Reapertura:** cierra la ventana durante un intento o error y vuelve a abrir
   Nuvex desde Finder. Debe recuperar el código/borrador pendiente o mostrar la
   conexión relevante. Cerrar la ventana no cancela; Cancelar sí detiene el intento.
3. **VoiceOver y teclado:** activa VoiceOver con ⌘F5 y, si hace falta, Acceso total
   con teclado. Recorre campos, opciones, botones y detalles; deben anunciar nombre,
   estado y acción. Con el menú abierto, comprueba ⌘1–⌘9; en Ajustes, ⌘, y ⌘S;
   en el formulario, Retorno y Escape; ⌘W debe cerrar la ventana.
4. **Apariencia:** cambia a claro/oscuro y alterna Reducir movimiento, Reducir
   transparencia y Aumentar contraste en Accesibilidad › Pantalla. Comprueba foco,
   legibilidad, menús y progreso; restaura después tus preferencias.
5. **Red y reposo:** con una VPN autorizada y guardando tu trabajo, activa la
   recuperación opcional, interrumpe/restaura la red y después prueba reposo y
   despertar. Debe mostrar el estado efectivo, permitir cancelar y ejecutar como
   máximo un intento automático. No debe conectar tras una desconexión voluntaria.
6. **Acceso interno:** proporciona un host y puerto sin credenciales para usar
   el comprobador de [validación en vivo](validacion-en-vivo.md). Un túnel activo
   por sí solo no demuestra acceso a ese servicio.

Gmail conserva su arquitectura y configuración actual. La alternativa de un
cliente OAuth de Nuvex se documenta en [una propuesta separada](gmail-cliente-nuvex.md),
sin implementación ni servicios externos.

No se afirma una prueba de usabilidad con personas. Las versiones mínimas de
macOS 14/15 siguen pendientes de comprobación.

## Papelera opcional de Gmail — 29 de octubre de 2026

Cuenta de Google incorpora un interruptor nativo para enviar el correo usado a
la papelera. Se mantiene desactivado en instalaciones nuevas y al actualizar.
La elección se guarda en `ajustes.json`; los permisos concedidos quedan con la
cuenta en el Llavero. Activar con una sesión de solo lectura explica y confirma
la ampliación antes de abrir Google. Cancelar el consentimiento conserva la
sesión anterior y deja la opción pendiente de autorización. Una concesión sin
lectura de Gmail no reemplaza la sesión anterior.

La comprobación del uso está separada de la lectura: requiere entregar el código
del mensaje, finalizar el proceso y confirmar el túnel del mismo intento. La
prueba desde Ajustes, otro código manual, Terminal, cancelaciones y errores no
autorizan un traslado. El aviso de un traslado fallido aparece en Cuenta de
Google, se puede ocultar y no cambia el resultado de la VPN. Un traslado correcto
de otra conexión no oculta un fallo anterior.

Verificación local:

- Compilaciones de depuración y del paquete local con firma ad hoc, sin instalar.
- 42 pruebas de Python y las 15 suites Swift/shell. Las pruebas de actualización,
  ciclo de app y control que requieren sockets o inspección de procesos se
  completaron fuera del aislamiento, usando únicamente copias temporales y datos
  ficticios. La prueba de componentes conserva sus eventos locales de teclado.
- Regresiones de preferencia ausente, activada y desactivada; persistencia y claves
  desconocidas; entrega y proceso en distinto orden, una sola acción,
  cancelación y separación de intentos; scopes solicitados y concesión parcial;
  sesión antigua, cambio de sesión y desactivación durante la renovación; fallos
  de red y permiso sin cerrar la sesión de lectura.
- HTTP simulado mediante `URLProtocol`: POST de un solo mensaje a `messages.trash`,
  cuerpo vacío, respuesta con el ID correcto y etiqueta TRASH; rechazo de falta
  de permiso, sesión caducada, cuota, servidor y confirmaciones incompletas. No
  se realizan peticiones a Gmail en estas pruebas.
- Renderizados en `.build-cache/capturas-papelera/`: Cuenta de Google en Ajustes
  a 780 × 580 y 1180 × 820, y detalle a 540 × 580 y 880 × 820. Se revisaron claro
  y oscuro, opción activa/inactiva y autorización pendiente, con cuentas ficticias.

Pendiente: consentimiento OAuth con una cuenta real, traslado y recuperación de
un correo real después de una conexión VPN real, VoiceOver y recorrido completo
con teclado en este nuevo apartado. Los renderizados usan respaldos de materiales
y no acreditan interacción, diálogos de Google ni el comportamiento de versiones
anteriores de macOS. No se instaló ni publicó una versión ni se modificaron
correos o VPN reales.

No hay cola persistente ni reintentos del traslado. Una petición ya enviada puede
completarse tras desactivar la opción; un fallo de red puede dejar su resultado
indeterminado. La [guía de Gmail](gmail.md) explica permisos, recuperación y límites.

### Revisión previa al commit

La revisión detectó que una consulta de estado iniciada durante la espera del
código podía contarse como confirmación para mover el mensaje al llegar tarde.
Ahora la consulta captura una revisión solo después de entregar el código y
confirmar el proceso. Una respuesta anterior, de otra VPN/intento o de una entrega
reemplazada no puede autorizar el traslado. La cancelación invalida también una
consulta que ya estuviera en curso. Si el estado público se confirmó antes de
terminar el proceso, su resultado satisfactorio solicita una consulta nueva.

La regresión usa estados y mensajes ficticios para esas secuencias, sin Gmail ni
VPN reales. Esta corrección no modifica la pantalla ni amplía los permisos.
Después de corregirla pasaron nuevamente las suites de correo, preferencias de
seguridad y componentes de interfaz, la compilación de depuración y el paquete
local con firma ad hoc. `git diff --check` no encontró errores. Las 42 pruebas de
Python y las 15 suites completas corresponden a la validación previa descrita
arriba; no se repitió toda la batería para esta corrección localizada.

### Caída antes de confirmar el correo y cierre de sesión

Una revisión adicional reprodujo con un modelo ficticio la secuencia en que
`list` observa el túnel antes de terminar el proceso, retira `inicioConexion` y
la siguiente consulta ya muestra una caída. El uso del correo quedaba pendiente.
Ahora una consulta vigente desconectada o sin el perfil lo invalida; una respuesta
de otro intento no cancela el uso actual. El propio uso vence a los 30 segundos
del éxito del proceso con un reloj continuo, incluso si el estado público se
adelantó y el temporizador de la fila ya no aplica. Las respuestas duplicadas no
renuevan ese plazo. Una conexión posterior no recupera un traslado cancelado.

Se separaron la aplicación de estados y la finalización del intento en métodos
del modelo utilizados por el flujo real y por el verificador. Las regresiones
ejercitan ambas secuencias de respuesta, perfil ausente, respuesta de otro intento,
confirmación única y cancelación mediante un intento ficticio sin proceso.
El plazo se comprueba con reloj inyectado, sin esperar 30 segundos reales.

Cerrar sesión limpia también los scopes del registro del Llavero; antes quedaban
como metadatos sin habilitar acceso, porque no existía una sesión conectada.
Olvidar compara el registro ya limpiado antes de retirar el cliente. Las pruebas
comprueban persistencia, recarga, borrado y conservación de la cuenta si falla
la escritura. El apartado de papelera explica ahora si falta preparar la cuenta,
recuperar el Llavero, iniciar sesión, completar el navegador o autorizar el permiso.

La prueba de componentes también usa las acciones reales de `SolicitudCodigo`
con un código ficticio y sin ventana: Revisar y enviar el mismo código conserva
el origen; cambiarlo, responder por Terminal o cancelar lo descarta.

Pasaron las suites de correo, seguridad, interacción, núcleo, configuración e
interfaz, y las compilaciones de depuración y del paquete local con firma ad hoc.
Se regeneraron las capturas y se revisó la sesión caducada en claro y oscuro,
junto con permiso pendiente y Ajustes a tamaño mínimo. `git diff --check` pasó.
Las pruebas siguen sin usar Gmail ni VPN reales y no acreditan VoiceOver.

## Revisión posterior a 3.3.0 — 30 de octubre de 2026

Se contrastó una revisión externa con las fuentes y pruebas locales, sin tomar
sus conclusiones como evidencia por sí solas. Una regresión nueva falló antes
de corregir la renovación compartida de Google: varios consumidores de un mismo
`invalid_grant` recibían resultados distintos. La renovación tiene ahora un
camino común, devuelve el mismo resultado a todos y diferencia la limpieza normal
de la tarea de un cambio de sesión. Las pruebas incluyen éxito, falta de red,
caducidad y respuestas obsoletas tras invalidar la sesión. La clasificación del
lector ya reconocía errores OAuth formateados; el defecto no implicaba que toda
respuesta de caducidad se tratara siempre como un fallo de servidor.

Se corrigieron también las interacciones del contador de caídas con una conexión
manual y con la espera de recuperación. El contador se limpia al iniciar o
descartar y no aumenta durante un intento. Abortar la espera conserva la caída,
notifica una vez conforme a la preferencia y permite reevaluar los impedimentos
en consultas posteriores sin gastar el intento. Las regresiones usan el modelo
real con motor y avisos sustituidos por datos de muestra; cubren red, consulta,
guardado, desactivación de recuperación y fallo manual antes del segundo sondeo.

General reconcilia el aviso de firma con su consulta vigente de las contraseñas,
incluidas las realizadas después de una comprobación individual. Se retira el
aviso solo cuando todas las entradas tienen un resultado suficiente; un estado
desconocido o con intervención pendiente lo conserva. Las pruebas comprueban la
marca persistida con un dominio aislado de preferencias, sin leer el Llavero real.

El editor de lectura de Gmail tenía un problema anterior a este rango: dejaba
interactuar con ajustes bloqueados y escribía desde perfiles aún sin guardar.
Ahora deshabilita esos controles, explica el motivo y comunica fallos de escritura.
La persistencia rechaza también las solicitudes de borradores. No se añadió una
poda indiscriminada de claves, porque podría interferir con otros borradores.
Los lectores ya guardados siguen conservando su configuración.

Verificación: 42 pruebas de Python y las 15 suites Swift/shell, compilación de
depuración y paquete local con firma ad hoc, y revisión del diff. Las pruebas de
sockets, procesos y actualización que lo requieren se ejecutan fuera del
aislamiento con copias temporales. Los renderizados de edición guardada, borrador
y solo lectura se revisan en claro y oscuro, con cuentas ficticias. Las capturas
quedan en `.build-cache/capturas-revision-340/`.

No se verificaron todavía OAuth/papelera reales, caídas físicas de red, diálogos
del Llavero ni VoiceOver. No se instaló ni publicó una versión y no se cambió el
identificador de la app. El candidato se prepara como 3.4.0, con sus novedades
en `CHANGELOG.md` y los pendientes de salida en `docs/release-3.4.0.md`.

### Validación local del candidato y espera del Llavero

El candidato 3.4.0 (163), `07c46d5`, se instaló sobre 3.3.0 mediante el instalador
recuperable, conservando el túnel activo y la configuración. Se comprobó el
mismo requisito de firma de ambas instalaciones. La prueba de lectura obtuvo un
código enmascarado y una conexión posterior recibió el OTP desde Gmail y confirmó
el túnel. No se activaron papelera ni recuperación automática y no se provocó un
corte de red. Esto no valida el traslado de mensajes ni la recuperación automática.

La apertura de General dejó de responder mientras leía `nuvex.google` mediante
`SecItemCopyMatching`; la persona confirmó que macOS mostraba un diálogo del
Llavero. La corrección posterior lleva esa lectura fuera del actor principal,
muestra «Comprobando la cuenta…» y bloquea reemplazar, olvidar, cerrar o iniciar
la cuenta durante la consulta. La renovación espera a que termine; cancelar un
consumidor no pierde la lectura compartida ni renueva después de su cancelación.
Las regresiones simulan una lectura detenida, éxito, denegación y cancelación.
Los renderizados del nuevo estado se revisan en claro y oscuro a 540 × 580.

En macOS 27.2 no se acreditó la supresión de diálogos del Llavero clásico pese
a las políticas de no interacción probadas con entradas ficticias. Las consultas
experimentales se detuvieron y sus Llaveros temporales se retiraron. No se
incorporaron APIs antiguas de supresión global ni cambios de ACL o backend al
código de la app. La espera de la cuenta deja de bloquear la app; que Gmail pueda
arrancar sin intervención en esa condición sigue pendiente y no se declara
resuelto por compilar o por aprobar pruebas simuladas.

### Prueba autorizada de papelera y recuperación

En 3.4.0 (164), `1ef10d7`, se concedió modificación de Gmail con intervención de
la persona. Se activó temporalmente la recuperación y se interrumpió solo el
túnel de la conexión de prueba, mediante el ayudante ya instalado. Nuvex inició
un intento automático y solicitó el código sin una nueva orden de conexión.
La lectura agotó sus 120 segundos; al volver a buscar se encontró el correo
nuevo. La comparación en memoria confirmó que se utilizó su código, sin
registrarlo. El servidor rechazó la autenticación y el correo permaneció en
Recibidos. No se determinó la causa del rechazo.

Después de que la persona revisara el acceso y autorizara un único intento
nuevo, la conexión manual obtuvo otro código de Gmail y confirmó el túnel.
Nuvex envió a la papelera el mensaje de ese intento satisfactorio. Se seleccionó
solo ese mensaje en Gmail, se recuperó con «Mover a Recibidos» y se comprobó su
presencia en la bandeja. Los mensajes anteriores y el del intento fallido se
conservaron. La recuperación automática quedó desactivada y la VPN conectada;
se conservó la elección de papelera activada por la persona.

La prueba no acredita una recuperación totalmente desatendida ante entrega
tardía del correo, pérdida física de Internet, suspensión ni un recurso interno
concreto. La espera y el rechazo se registran como resultados observados, sin
atribuirlos a una caducidad del código que el servidor no confirmó.
