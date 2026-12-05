# Guía de estilo de Nuvex

Esta guía documenta la interfaz de Nuvex. Para una pantalla nueva, parte del control estándar de SwiftUI o AppKit y conserva sus estados y dimensiones. Usa los tokens de Nuvex para la composición y para la semántica propia de una conexión.

- **Referencia principal:** [Diseñar para macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) y los [recursos oficiales de Apple](https://developer.apple.com/design/resources/).
- **Exploración anterior:** [Calm Security](docs/calm-security.md) conserva la auditoría y la evidencia de aquella iteración aislada.
- **Tokens y componentes:** [`Nuvex/Sources/Nuvex/Diseno.swift`](Nuvex/Sources/Nuvex/Diseno.swift). Es la única fuente de colores, tipografía, espaciado, radios y movimiento.
- **Referencia visual interactiva:** [`Nuvex/Sources/Nuvex/GuiaEstilo.swift`](Nuvex/Sources/Nuvex/GuiaEstilo.swift), solo en compilaciones de depuración (ver [Cómo verla](#cómo-ver-la-referencia-visual)).
- **Capturas de referencia:** [`docs/guia-estilo/`](docs/guia-estilo/).

> Nuvex es una app nativa en SwiftUI, no una web. Los *design tokens* son constantes de Swift (`Paleta`, `Tipo`, `Espacio`, `Radio`, `Borde`, `Movimiento`, `Tamano`) en lugar de variables CSS. Cumplen la misma función: cada valor tiene un nombre semántico y se define una sola vez.

| Claro | Oscuro |
| --- | --- |
| ![Panel en claro](docs/guia-estilo/panel-claro.png) | ![Panel en oscuro](docs/guia-estilo/panel-oscuro.png) |

## Índice

0. [Referencias y decisiones](#0-referencias-y-decisiones)
1. [Identidad visual](#1-identidad-visual)
2. [Paleta de colores](#2-paleta-de-colores)
3. [Tipografía](#3-tipografía)
4. [Espaciado y dimensiones](#4-espaciado-y-dimensiones)
5. [Bordes y geometría](#5-bordes-y-geometría)
6. [Materiales Liquid Glass](#6-materiales-liquid-glass)
7. [Profundidad](#7-profundidad)
8. [Componentes](#8-componentes)
9. [Estados interactivos](#9-estados-interactivos)
10. [Iconografía](#10-iconografía)
11. [Animaciones y microinteracciones](#11-animaciones-y-microinteracciones)
12. [Diseño adaptable](#12-diseño-adaptable)
13. [Accesibilidad](#13-accesibilidad)
14. [Reglas para pantallas nuevas](#14-reglas-para-pantallas-nuevas)
15. [Control de calidad visual](#15-control-de-calidad-visual)
16. [Flujos y complejidad progresiva](#16-flujos-y-complejidad-progresiva)

---

## 0. Referencias y decisiones

**Referencias oficiales consultadas para la revisión de experiencia (28 de octubre de 2026):**

- [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding): primer resultado con valores predeterminados y aprendizaje en contexto.
- [Settings](https://developer.apple.com/design/human-interface-guidelines/settings): resolver automáticamente lo fiable y reducir decisiones de configuración.
- [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback): estado y recuperación en la interfaz; interrupciones proporcionales al problema.
- [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) y [Materials](https://developer.apple.com/design/human-interface-guidelines/materials): legibilidad, controles accesibles y adaptación a las preferencias del sistema.

Estas referencias orientan las decisiones de producto. Las API y los respaldos del sistema se verifican contra el SDK disponible; no se presupone una API por su aspecto visual.

**Principios adoptados**

- La ventana es el contenedor exterior. Nada envuelve la app en un panel redondeado propio.
- **Presupuesto de tarjetas: cero.** Un contenedor con borde solo existe cuando su límite tiene significado. Secciones, listas, formularios y pasos no son tarjetas.
- Liquid Glass vive en el cromo del sistema y en los controles compactos: barra lateral, barra de herramientas, menús, el panel de la barra de menús, popovers y botones. El plano del contenido permanece tranquilo y opaco.
- **Nunca vidrio sobre vidrio.** El vidrio no puede muestrear otro vidrio.
- Solo lleva tinte la acción principal.
- La jerarquía no puede depender de la transparencia: con «Reducir transparencia» la composición debe sostenerse.

**Mapa de paneles**

| Pantalla | Estructura | Vidrio | Contenido |
| --- | --- | --- | --- |
| Panel de la barra de menús | Menú transitorio con lista de VPN | La ventana `MenuBarExtra` (del sistema) | Filas, avisos y elementos de menú, planos |
| Ajustes | `NavigationSplitView`: barra lateral + detalle | Barra lateral y barra de acciones (sistema) | `Form` agrupado del sistema |
| Bienvenida, novedades, exportar, importar | Ventanas auxiliares | Ninguno propio | Texto y controles sobre el fondo de ventana del sistema |
| Código de verificación | `NSPanel` flotante con altura según el contenido | Apariencia estándar del sistema | Cabecera centrada, campo redondeado y botones estándar junto a la tarea |

**Auditoría de contenedores**

| Antes | Ahora | Motivo |
| --- | --- | --- |
| Círculos de estado de vidrio dentro del panel | Relleno opaco | Vidrio sobre vidrio |
| Barra de guardado de vidrio con botones de vidrio | Barra del sistema (`safeAreaBar`) con efecto de borde | Vidrio sobre vidrio; se usa el componente nativo |
| Avisos del panel en tarjetas tintadas | Filas en línea: símbolo en la columna de los círculos y texto | El borde no añadía información |
| Pasos de la bienvenida en tarjetas | Filas con símbolo, sin contenedor | Aspecto de panel web |
| Novedades dentro de una tarjeta | Texto entre separadores | Contenido plano |
| Resumen del guardado en una tarjeta propia | `GroupBox` nativo | Componente del sistema |
| Cápsula alrededor de «+ −» en la barra lateral | Botones sin borde | Contenedor falso |
| Logotipo en la cabecera del panel | Solo el título | Los logotipos no van en el cromo |
| Cabecera de la conexión fuera del formulario | Primera sección del formulario | Comparte márgenes y desplazamiento con Ayudante y Cuenta de Google |
| Novedades entre dos separadores | Cabecera y notas en un solo desplazamiento; «Continuar» en la barra de acciones | Menos líneas; el texto se funde bajo la barra del sistema |
| Estados vacíos del panel compuestos a mano | Componente `EstadoVacio` | Misma jerarquía en los tres casos |
| Secciones de la guía separadas por líneas | Número, título y 64 pt de aire (`Espacio.seccion`) | Aspecto editorial, sin divisores |
| Botones de vidrio (`.glass`, `.glassProminent`) en formularios, filas y diálogos | Botones estándar (`.bordered`, `.borderedProminent`) con la forma que elige macOS | El vidrio es para lo que flota; los botones del contenido son los de Ajustes del Sistema |
| Fondo grafito propio (`#16171A`) y niebla `#F5F5F7` | Fondo de ventana y de formulario del sistema | Coincide con Ajustes del Sistema y sigue Aumentar contraste sin código propio |

**Fase de pulido** (esta versión). Lo que impedía el nivel premium y cómo se resolvió:

| Problema | Decisión |
| --- | --- |
| `textoTerciario` en claro daba 3,0:1 y se veía apagado | `#838388` (3,5:1) y `#808085` en oscuro (4,6:1): supera 3:1 en todas las superficies |
| Salto pequeño entre el título de portada y los de sección; entradillas al tamaño del cuerpo | `Tipo.portada` (26 pt) y `Tipo.entradilla` (15 pt) |
| Botón destructivo gris, igual que los demás | `estiloBoton(.destructivo)`: texto `errorTexto` con el borde del sistema |
| Pastillas con márgenes sueltos (`+ 1`) | `Tamano.pastilla` (18 pt), `puntoPastilla` y márgenes compensados ópticamente |
| Guía con aspecto de documento técnico (separadores, rótulos en mayúsculas, muestras huecas) | Portada editorial con principios, secciones numeradas sin separadores, muestras en los planos reales y texto en «Aa» |
| Capturas con los botones principales y los interruptores atenuados | Las capturas fijan `controlActiveState = .key`, como una ventana activa |

## 1. Identidad visual

**Filosofía.** Nuvex vive en la barra de menús y se usa a diario durante unos segundos. Debe sentirse como una parte de macOS: tranquila, precisa y confiable. La calidad se nota en los detalles (alineaciones, bordes de un píxel, transiciones cortas), no en la cantidad de efectos.

**Principios**

1. **Nativo primero.** Usa los controles, formularios, menús, diálogos, barras y materiales del sistema. Compón lo específico de una VPN a partir de esos elementos y deja a macOS el foco y los estados de interacción.
2. **Composición antes que efectos.** La jerarquía la dan la alineación, el espacio, la tipografía y el peso; no los bordes ni las sombras.
3. **Vidrio para el cromo; opaco para el contenido.**
4. **El estado es lo primero.** En cada pantalla se entiende de un vistazo qué está conectado, qué falla y qué hacer.
5. **Sobriedad.** Sin neón, sin degradados llamativos y sin sombras duras. Solo la marca lleva degradado: el logotipo y los iconos de Ajustes, con el degradado del sistema.

**Identidad propia de Nuvex**

- Fondos, materiales y forma de los controles del sistema: Nuvex no fija un fondo propio.
- Círculos de estado al estilo del Centro de control, con el acento al conectar.
- Iconos de Ajustes en cuadrados de color con reflejo superior; todas las conexiones comparten un tono.
- El logotipo hexagonal en degradado cian–índigo, reservado para los momentos de marca: bienvenida, novedades, actualización y estado vacío.

## 2. Paleta de colores

Todos los colores están en `Paleta`. Los de superficie y borde se resuelven según la apariencia y se refuerzan con **Aumentar contraste**. Los de estado son los colores del sistema; los valores de las tablas son los que resuelve macOS 27.

Las ventanas y los formularios usan el fondo del sistema (`#FFFFFF` y `#1E1E1E` en macOS 27). La única superficie propia, `superficie`, solo aparece en las muestras de la referencia visual (`#FFFFFF` y `#1F2023`). La profundidad la dan el sistema y las secciones del `Form`.

### Marca

Solo para la marca. Nunca para indicar estados.

| Token | HEX | Uso |
| --- | --- | --- |
| `Paleta.marcaCian` | `#35C5FA` | Inicio del degradado del logotipo |
| `Paleta.marcaAzul` | `#5278F7` | Centro del degradado |
| `Paleta.marcaIndigo` | `#7650EC` | Final del degradado |

### Superficies

| Token | Claro | Oscuro | Uso |
| --- | --- | --- | --- |
| Fondo de ventana del sistema | `#FFFFFF` | `#1E1E1E` | Ventanas propias y formularios agrupados (`formularioNuvex()`). Lo pone macOS; Nuvex no lo sustituye |
| `Paleta.superficie` | `#FFFFFF` | `#1F2023` | Muestras de la referencia visual |
| `Paleta.relleno` | `#000000` 5 % | `#FFFFFF` 7 % | Fila bajo el puntero, fichas |
| `Paleta.rellenoIntenso` | `#000000` 9 % | `#FFFFFF` 12 % | Fila pulsada, círculo neutro, pista de progreso |

### Bordes

| Token | Claro | Oscuro | Con «Aumentar contraste» |
| --- | --- | --- | --- |
| `Paleta.borde` | `#000000` 8 % | `#FFFFFF` 9 % | ×2,5 |
| `Paleta.bordeFuerte` | `#000000` 14 % | `#FFFFFF` 16 % | ×2 |


### Acento y estados (símbolos, indicadores, rellenos)

| Token | Claro | Oscuro | Significado |
| --- | --- | --- | --- |
| `Paleta.acento` | Acento del sistema (`#007AFF` por omisión) | Acento del sistema | Acción principal, conectado, foco, selección |
| `Paleta.exito` | `#34C759` | `#30D158` | Conectada, guardado, verificado |
| `Paleta.aviso` | `#FF8D28` | `#FF9230` | Requiere atención |
| `Paleta.error` | `#FF383C` | `#FF4245` | Falló |
| `Paleta.precaucion` | `#FFCC00` | `#FFD600` | Intermedio (fuerza «aceptable» de una frase) |
| `Paleta.info` | `#0088FF` | `#0091FF` | Información programada |

Estos colores **no se usan para texto** en claro: el naranja da 2,3:1 sobre blanco.

### Texto

Sobre **vidrio** (panel de la barra de menús, barra lateral), el texto usa los estilos jerárquicos del sistema (`.primary`, `.secondary`) para conservar la vibración. Sobre **superficies opacas** (formularios y ventanas) usa estos tonos, con el contraste medido en la referencia visual:

| Token | Claro | Oscuro | Contraste (claro / oscuro) | Uso |
| --- | --- | --- | --- | --- |
| `.primary` | — | — | — | Títulos, nombres, valores |
| `Paleta.textoSecundario` | `#6E6E73` | `#A1A1A6` | 5,1:1 / 6,5:1 sobre la ventana; 4,8:1 / 5,1:1 sobre las secciones de un formulario | Descripciones, pies de sección, metadatos |
| `Paleta.textoTerciario` | `#838388` | `#808085` | 3,8:1 / 4,2:1 sobre la ventana; 3,3:1 como mínimo en secciones oscuras | Solo lo que repite algo visible: atajos, números de sección, «Sin cambios». Nunca información nueva |
| `Paleta.exitoTexto` | `#1E7B34` | `#30DB5B` | 5,3:1 / 8,9:1 sobre `superficie` | Texto de éxito |
| `Paleta.avisoTexto` | `#B25000` | `#FFB340` | 5,2:1 / 9,1:1 | Texto de atención |
| `Paleta.errorTexto` | `#D70015` | `#FF6961` | 5,4:1 / 5,8:1 | Texto de error |
| `Paleta.infoTexto` | `#0040DD` | `#409CFF` | 7,6:1 / 5,8:1 | Texto informativo |

`Paleta.texto(color)` devuelve el tono legible de un color de estado. Lo usan `Pastilla` y las cabeceras. El naranja legible en claro (`#B25000`) se eligió más pardo que el de alto contraste de Apple (`#C93400`) para que no se confunda con el rojo de error.

### Iconos y conexiones

| Token | Claro | Oscuro | Uso |
| --- | --- | --- | --- |
| `Paleta.neutro` | `#8E8E93` | `#98989D` | General, Actualización, pastilla neutra |
| `Paleta.grafito` | `#3A3B40` | `#4A4B50` | Automatización |
| `Paleta.iconoAyudante` | índigo del sistema | índigo del sistema | Ayudante de red |
| `Paleta.iconoCorreo` | rojo del sistema | rojo del sistema | Cuenta de Google |
| `Paleta.conexion` | azul del sistema | azul del sistema | Todas las conexiones (`ColorConexion.para(id)`); el color queda para el estado |

## 3. Tipografía

SF Pro, mediante los estilos de texto del sistema (`Tipo`). Respetan el tamaño de texto de macOS. Ningún tamaño de letra se escribe a mano, salvo el de un símbolo dentro de una forma fija.

| Token | Estilo base | Tamaño | Interlineado | Peso | Uso |
| --- | --- | --- | --- | --- | --- |
| `Tipo.portada` | `.largeTitle` | 26 pt | 32 pt | Bold | Portada de un documento largo (la guía). Una por página |
| `Tipo.pantalla` | `.title` | 22 pt | 26 pt | Bold | Título de una pantalla completa (bienvenida, novedades) y de las secciones de la guía |
| `Tipo.entradilla` | `.title3` | 15 pt | 20 pt | Regular | Una o dos frases bajo el título de una pantalla, siempre en `textoSecundario` |
| `Tipo.titulo` | `.title2` | 17 pt | 22 pt | Semibold | Cabecera de un detalle (conexión, Ayudante, Cuenta de Google, actualización) |
| `Tipo.encabezado` | `.headline` | 13 pt | 16 pt | Bold | Título del panel y de diálogos; secciones de notas |
| `Tipo.cuerpoEnfasis` | `.body` | 13 pt | 16 pt | Medium | Título de un paso, función en Permisos, mensaje del panel del código |
| `Tipo.cuerpo` | `.body` | 13 pt | 16 pt | Regular | Texto general; nombre de una conexión en el panel |
| `Tipo.apoyo` | `.callout` | 12 pt | 15 pt | Regular | Explicaciones, detalle de un paso, barra de acciones |
| `Tipo.estadoFila` | `.subheadline` | 11 pt | 14 pt | Regular | Estado bajo el nombre de una fila del panel, con la densidad del Centro de control |
| `Tipo.nota` | `.caption` | 10 pt | 13 pt | Regular | Detalles del túnel, avisos del panel, subtítulos |
| `Tipo.etiqueta` | `.caption2` | 10 pt | 13 pt | Semibold | Pastillas, rótulos en mayúsculas |
| `Tipo.mono` / `Tipo.monoNota` | `.body` / `.caption` monoespaciada | 13 / 10 pt | 16 / 13 pt | Regular | Servidores, comandos, huellas |
| `Tipo.simboloVacio` | `.title2` | 17 pt | — | — | Símbolo de un estado vacío |

**Jerarquía.**
- Una vista tiene como máximo tres niveles: título, cuerpo y notas. La entradilla pertenece al título.
- Escala de contraste por niveles: portada 26 → pantalla 22 → título 17 → cuerpo 13 → nota 10. Cada salto es de al menos 4 pt o un cambio de peso; dos niveles contiguos nunca se distinguen solo por el color.
- Los metadatos técnicos (tokens, hex, rutas) van en `Tipo.monoNota` y `textoSecundario`: se leen como etiqueta, no como texto.
- La cabecera de un detalle (17 pt semibold) domina sobre las etiquetas del formulario (13 pt) sin competir con el título de la ventana.
- Los números que cambian (cronómetro, duraciones, bytes, códigos) usan `.monospacedDigit()`.

## 4. Espaciado y dimensiones

Retícula de 2 pt (`Espacio`):

| Token | Valor | Uso típico |
| --- | --- | --- |
| `Espacio.xxs` | 2 | Título–subtítulo |
| `Espacio.xs` | 4 | Margen vertical de un aviso del panel |
| `Espacio.s` | 6 | Margen exterior del panel; indicador–texto |
| `Espacio.m` | 8 | Margen interior de filas y elementos de menú |
| `Espacio.l` | 12 | Columna de círculos–texto; icono–texto en cabeceras |
| `Espacio.xl` | 16 | Separación entre bloques y entre los pasos de la bienvenida |
| `Espacio.xxl` | 20 | Margen horizontal de la barra de acciones (= margen de las secciones del formulario) |
| `Espacio.xxxl` | 24 | Margen lateral de diálogos |
| `Espacio.bloque` | 32 | Margen superior de diálogos; columna de símbolos de la bienvenida |
| `Espacio.pantalla` | 40 | Margen de pantallas completas |
| `Espacio.seccion` | 64 | Entre secciones de una página larga; sustituye al separador |

**Alineaciones verificadas**

- **Panel:** el margen exterior `s` más el margen de fila `m` suman 14 pt. El título, los círculos, los símbolos de los avisos y los elementos de menú comparten ese borde izquierdo. El texto de los avisos se alinea con los nombres: `m + circuloEstado + l`.
- **Ajustes:** la cabecera de la conexión es la primera sección del formulario, así que su icono se alinea con el texto de las secciones. Los extremos de la barra de acciones coinciden con los bordes de las secciones. Esto se cumple hasta los 704 pt de `columnaFormulario` (con margen `xxl`) y también cuando el formulario se centra en ventanas anchas.
- **Primer uso:** cabecera, campos y opciones pertenecen al mismo `Form`. La acción principal permanece en la barra inferior y el contenido se desplaza al abrir opciones avanzadas. Al conectar, el formulario sigue a la vista y desactivado; el progreso, el resultado y sus acciones ocupan la barra inferior. Solo una conexión confirmada muestra la pantalla de confirmación.

### Tamaños de componentes (`Tamano`)

| Token | Valor | Uso |
| --- | --- | --- |
| `Tamano.panel` | 340 | Ancho del panel: estado legible y acciones explícitas («Desconectar», «Reconectar») en una línea |
| `Tamano.codigoAnchoIdeal` / `codigoAnchoMinimo` | 360 / 300 | Ventana del código: ancho normal y mínimo en pantallas estrechas |
| `Tamano.codigoAltoIdeal` | 340 | Tamaño provisional antes de medir el contenido real. El panel se ajusta al mensaje y al área visible |
| `Tamano.columnaFormulario` | 704 | Ancho máximo de las secciones de un `Form` agrupado en macOS 27 (medido). La barra de acciones usa la misma columna |
| `Tamano.filaPanel` | 40 | Alto mínimo de una fila del panel |
| `Tamano.circuloEstado` | 28 | Círculo de cada VPN; columna de símbolos de los avisos |
| `Tamano.iconoLista` | 22 | Icono de la barra lateral y de listas |
| `Tamano.iconoCabecera` | 40 | Icono de la cabecera de un detalle |
| `Tamano.logoTarjeta` / `logoPantalla` | 56 / 72 | Logotipo en la actualización / en pantallas completas |
| `Tamano.indicador` | 7 | Punto de estado |
| `Tamano.pastilla` / `puntoPastilla` | 18 / 6 | Alto mínimo de una pastilla y su punto |
| `Tamano.botonIcono` | 18 | Área de un botón de solo icono sin borde (copiar) |
| `Tamano.simboloPequeno` / `simboloCirculo` / `simboloDestacado` | 10 / 12 / 44 | Chevron, símbolo del círculo, símbolo de resultado |

Ventanas: añadir conexión, 520 × 620 ideal y mínimo 520 × 520, redimensionable; código, 360 pt de ancho inicial y altura según el contenido; novedades, 480 × 540; exportar, 520 × 600; importar, 540 × 560; Ajustes, mínimo 780 × 580. La ventana del código usa nivel flotante, por debajo de menús y alertas. Al abrir se centra en el área visible, escalona solicitudes simultáneas y ajusta la altura sin mover el borde superior cuando hay espacio.

## 5. Bordes y geometría

Todas las esquinas son continuas (`RoundedRectangle.nuvex(_:)`).

| Token | Valor | Uso |
| --- | --- | --- |
| `Radio.xs` | 4 | Barras pequeñas |
| `Radio.s` | 6 | Elementos de menú (alto ≤ 24 pt) |
| `Radio.m` | 10 | Filas del panel |
| `Radio.l` | 14 | Muestras de la referencia visual |
| `Radio.xl` | 20 | Contenedores grandes (reservado) |
| `Radio.xxl` | 26 | Hojas propias (reservado) |
| `Radio.icono(lado)` | lado × 0,2237 | Iconos cuadrados, en la proporción de los iconos de macOS |
| `Capsule()` | — | Botones y pastillas |

- **Concentricidad:** radio interior = radio exterior − margen. Si unas esquinas anidadas se ven pellizcadas o abiertas, la interior no es concéntrica.
- **Grosores (`Borde`):** `fino` 0,5 pt (un píxel en Retina) y `regular` 1 pt.
- **Trazo de las superficies:** centrado (`stroke`), no `strokeBorder`. Con radios grandes, la forma interior continua deja muescas de un píxel en los lados.

## 6. Materiales Liquid Glass

**Mapa de vidrio de Nuvex**

| Superficie | Material | Lo aporta |
| --- | --- | --- |
| Ventana del panel de la barra de menús | Liquid Glass | macOS (`MenuBarExtra` `.window`) |
| Barra lateral de Ajustes | Liquid Glass (grande, no cambia de claro a oscuro) | macOS (`NavigationSplitView`) |
| Barra de acciones de una conexión | Efecto de borde de desplazamiento | macOS (`safeAreaBar`, a través de `.barraAcciones`) |
| Botones del contenido | Sin vidrio propio: `.borderedProminent` (principal) / `.bordered` | macOS (`estiloBoton`) |
| Menús, popovers, diálogos | Liquid Glass | macOS |
| Filas, círculos, avisos, formularios, textos | **Opacos** | — |

Nuvex no define vidrio propio: todo el Liquid Glass lo aporta un componente del sistema. Si alguna vez hiciera falta un control flotante a medida, se añadiría junto con la pantalla que lo use.

**Reglas de uso**

- Nunca vidrio sobre vidrio. Dentro de una superficie de vidrio, los controles son opacos (los círculos del panel) o botones del sistema.
- El tinte se reserva para la acción principal o un elemento con función distinta, y usa colores del sistema.
- No se usa la variante `clear`: Nuvex no pone vidrio sobre fotografías ni vídeo.
- No se fuerzan fondos propios en barras o barras de herramientas: bloquean el vidrio y el efecto de borde.
- En macOS el vidrio se atenúa cuando la ventana pierde el foco. Es el comportamiento esperado, no un fallo.

## 7. Profundidad

Nuvex no define planos ni sombras propios. La profundidad la dan el sistema (ventanas, menús, popovers y el vidrio del cromo) y las secciones del `Form` agrupado. Para agrupar un resumen se usa `GroupBox`.

## 8. Componentes

### Botones

```swift
Button("Guardar", action: guardar)
    .estiloBoton(.principal)             // botón con tinte del sistema (borderedProminent)
    .keyboardShortcut("s", modifiers: .command)

Button("Revertir", action: revertir)
    .estiloBoton(.secundario)            // botón con borde del sistema (bordered)

Button("Ahora no", action: cerrar)
    .buttonStyle(.link)

Button("Eliminar conexión…", role: .destructive, action: eliminar)
    .estiloBoton(.destructivo)           // texto rojo legible, borde del sistema
```

| Variante | Cuándo | Reglas |
| --- | --- | --- |
| `.principal` | La acción que completa la vista | Una por vista; `.keyboardShortcut(.defaultAction)` si es la acción por omisión |
| `.secundario` | Alternativas y acciones de fila | — |
| `.link` | Salir, ver más, abrir el registro | Nunca para cambiar datos |
| `.destructivo` | Eliminar, olvidar | `role: .destructive`, confirmación previa y nunca la acción por omisión. Usa el botón con borde del sistema (el de sus vecinos en un formulario) con el texto en `errorTexto`; el sistema añade un fondo rojo muy tenue |
| Icono (`.borderless`) | Copiar | `.help` y `.accessibilityLabel` obligatorios |

Tamaños: `.small` en el panel, normal en formularios, `.large` en diálogos.

### Barra de acciones

```swift
formulario
    .barraAcciones {
        HStack { mensaje; Spacer(); revertir; guardar }
    }
```

En macOS 26 o posterior es `safeAreaBar(edge: .bottom)`: el formulario se desvanece bajo la barra y los botones son los estándar del sistema. En macOS 14 y 15 es una barra con `.bar` y un separador.

### Campos

- En formularios: `TextField`/`SecureField` del sistema, con `prompt:` de ejemplo.
- En un panel auxiliar, el código de verificación usa `TextField` con `.roundedBorder` y el anillo de foco del sistema. `@FocusState` indica qué campo recibe el foco inicial.
- La validación va debajo del campo, con un `Label` en `Paleta.avisoTexto`, y solo después de escribir o de intentar guardar.

### Selects, interruptores y segmentos

`Picker` (menú), `Toggle` (interruptor) y `Picker` segmentado del sistema, dentro de un `Form`. No se personalizan: macOS los convierte en vidrio al interactuar.

### Formularios

```swift
Form {
    Section { cabecera }                       // icono + título + estado + acción
    Section { … } header: { Text("Cuenta") } footer: {
        Text("…").foregroundStyle(Paleta.textoSecundario)
    }
}
.formularioNuvex()
```

### Avisos en línea

Sin contenedor: el símbolo de estado y el texto. En el panel, el símbolo ocupa la columna de los círculos y el texto se alinea con los nombres; la acción, si la hay, es un botón secundario pequeño.

```swift
Label {
    Text("No se pudo leer el estado.").foregroundStyle(Paleta.errorTexto)
} icon: {
    Image(systemName: "xmark.octagon.fill").foregroundStyle(Paleta.error)
}
```

### Agrupar un resumen

`GroupBox` del sistema; por ejemplo, un resumen con varios resultados independientes.

### Onboarding de automatización

La preparación de agentes expone una sola acción principal, **Configurar**. Ese
consentimiento instala o actualiza los componentes gestionados, crea reglas
acotadas y revocables, activa el inicio con la sesión y ejecuta el diagnóstico.
Los detalles técnicos se resumen por agente como **Listo** o con el único paso
pendiente. Nunca se presentan instalación, autorización y comprobación como
acciones consecutivas que la persona deba descubrir por separado.

### Estados vacíos

`EstadoVacio` ocupa el lugar de una lista vacía o que no se pudo leer: icono, título en `Tipo.encabezado`, explicación en `Tipo.apoyo` y `textoSecundario`, una acción de recuperación y, si hace falta, acceso secundario al diagnóstico. Centrado y sin contenedor.

```swift
EstadoVacio("No hay conexiones visibles",
            detalle: "Activa «Mostrar en la barra de menús» en Ajustes.", simbolo: "eye.slash") {
    Button("Abrir Ajustes…") { abrirAjustes() }.estiloBoton(.secundario)
}
```

El símbolo es jerárquico y secundario; solo el estado «sin conexiones» usa el logotipo, porque es un momento de marca. La acción es principal solo si es el único camino posible (añadir la primera conexión).

### Pastillas e indicadores

```swift
Pastilla(texto: "Beta", color: Paleta.aviso)                    // texto en avisoTexto
Pastilla(texto: "Conectada", color: Paleta.exito, conIndicador: true)
Indicador(color: Paleta.exito)                                   // 7 pt; anima el cambio de color
```

La pastilla mide 18 pt de alto, con fondo del color al 14 % y texto en su tono legible. Con punto, el margen izquierdo baja de 8 a 6 pt: el lado curvo pesa menos y así el conjunto queda centrado a la vista. VoiceOver la lee como un solo elemento.

### Iconos cuadrados

```swift
IconoCuadrado(simbolo: "lock.fill", color: ColorConexion.para(perfil.id))            // 22 pt
IconoCuadrado(simbolo: "shield.lefthalf.filled", color: Paleta.iconoAyudante,
              lado: Tamano.iconoCabecera)                                            // 40 pt
```

### Fila de VPN (panel)

`FilaVPN` tiene:
- un círculo opaco de 28 pt: `rellenoIntenso` en neutro, acento al conectar y el color del estado al 16 % cuando requiere atención;
- el nombre en `cuerpo` y el estado en `estadoFila` con cifras tabulares: la densidad de los módulos del Centro de control;
- un accesorio a la derecha con la acción explícita y un botón de detalles cuando corresponde. Los atajos `⌘1…⌘9` siguen disponibles.

Cuando está desconectada, toda la fila es un botón con `EstiloFila` y el texto «Conectar». En los demás estados, la acción tiene un botón explícito: Desconectar, Reconectar, Cancelar, Añadir o Completar. El círculo es un indicador decorativo y no duplica controles para VoiceOver. «Código…» trae al frente la ventana de verificación existente. Los detalles se abren con un botón accesible, sin depender de un gesto sobre el texto.

### Navegación

- **Barra lateral:** `List` con `.listStyle(.sidebar)`: primero la sección «Conexiones», que termina con la fila «Añadir conexión», y debajo «Nuvex» (Códigos por correo, Automatización y General); iconos cuadrados de 22 pt. Las filas solo llevan indicador cuando requieren atención; General muestra además un globo cuando hay una versión nueva. Las páginas que se abren desde General (Actualización de software, Ayudante, Copias y Diagnóstico) mantienen General seleccionado y vuelven con ⌘[. El botón para volver está en la barra de todas las páginas, activo solo en esas, para que el título y la barra no cambien de sitio ni de altura. Las filas de General que abren algo llevan su icono cuadrado.
- **Desplegables:** usa `Desplegable` (`Diseno.swift`), no `DisclosureGroup` directamente: el título también abre y cierra, como la flecha, y el contenido se alinea a la izquierda.
- **Un problema, un botón:** cada aviso dice qué pasa y ofrece la acción que lo resuelve con un verbo concreto («Reparar comando», «Preparar ayudante…», «Desconectar»). Si es seguro, Nuvex lo arregla sin preguntar; si faltan datos de la persona, el botón lleva al campo exacto. No uses «Revisar…» cuando Nuvex sabe qué hacer, ni «Descartar» para ocultar un estado en duda.
- **Palabras de la persona:** sin códigos de error, nombres de protocolos ni términos internos («cliente OAuth», «realm», «capacidades»). El código va al registro o a «Detalles».
- **Diagnóstico:** `ListaDiagnostico`: primero los fallos, cada uno con su reparación; las comprobaciones correctas, plegadas.
- **General:** arriba un solo estado de salud («Todo listo» o lo primero que falta, con su botón), después los interruptores, Actualizaciones y un `DisclosureGroup` «Avanzado».
- **Elementos de menú del panel:** `ElementoMenu`, con resaltado de acento en `Radio.s` y atajo alineado a la derecha.

### Diálogos, menús, popovers y tooltips

- Confirmaciones con `confirmationDialog`: el título es una pregunta y el mensaje explica la consecuencia.
- Las ventanas propias usan el fondo de ventana del sistema y siguen el orden icono o logotipo, título, contenido y botones al pie (`.large`, el principal a la derecha).
- Menús, popovers y tooltips (`.help`) son los del sistema.

### Copiar

`BotonCopiar(texto:etiqueta:)`: el icono cambia a una marca verde durante 1,2 s con una transición del símbolo.

## 9. Estados interactivos

| Estado | Tratamiento |
| --- | --- |
| **Hover** | Filas del panel: `relleno` en `Radio.m` (`EstiloFila`, animación `rapida`). Elementos de menú: acento con texto blanco. Botones del sistema: su propio brillo |
| **Active / pulsado** | `EstiloFila`: `rellenoIntenso`. Botones del sistema: compresión del vidrio |
| **Focus** | Anillo del sistema con «Acceso total con teclado» |
| **Seleccionado** | Selección del sistema en la barra lateral |
| **Disabled** | Controles del sistema: atenuación nativa. `EstiloFila`: 45 %. El motivo se explica con `.help` |
| **Loading** | `ProgressView` pequeño y un texto en gerundio; el botón que lo inició queda desactivado |
| **Error** | Símbolo en `error` y texto en `errorTexto`, seleccionable |
| **Success** | Símbolo en `exito` y confirmación en `exitoTexto` o `textoSecundario` |
| **Atención** | Símbolo en `aviso` y texto en `avisoTexto`, con la acción que lo resuelve |

| Situación de una VPN | Símbolo | Círculo | Texto |
| --- | --- | --- | --- |
| Conectada | `lock.fill` blanco | Acento | `Conectada · 1 h 12 min` |
| Conectando | `lock.open.fill` | `rellenoIntenso` + anillo de acento | `Conectando… 0:14` |
| Desconectada | `lock.open.fill` | `rellenoIntenso` | `Desconectada` |
| Se desconectó o falta un dato | triángulo, `key.fill`, `slider.horizontal.3` en `aviso` | `aviso` al 16 % | En `avisoTexto` |
| Error | triángulo en `error` | `error` al 16 % | En `errorTexto` |
| Estado sin comprobar | `questionmark` | Relleno neutro | `Estado sin comprobar`, sin reutilizar el color de un estado anterior |

## 10. Iconografía

- **SF Symbols** en variante rellena para estados y objetos, y en contorno para acciones de utilidad (`doc.on.doc`, `chevron.right`).
- **Peso:** semibold dentro de formas; junto a texto, el del texto.
- **Tamaños:** junto a texto, heredan el estilo. Dentro de formas fijas: 10 pt (chevron), 12 pt (círculo), 50 % del lado (iconos cuadrados) y 44 pt (resultado).
- **Renderizado:** monocromo; `.hierarchical` en los símbolos grandes de resultado.
- **Bienvenida:** `server.rack`, `lock.shield` y `menubar.arrow.up.rectangle` en el acento, a `Tipo.titulo`.
- **Barra de menús:** `IconoBarra` dibuja el icono Hexa de 18 pt (tres nodos unidos por un hexágono) en tres capas independientes. **Núcleo:** verde si hay al menos una conexión confirmada, aunque haya un aviso, otra conectando o un código; gris al 38 % si algo quizá sigue arriba sin confirmar (sin comprobar, desconectando la última, desconexión atascada); vacío en lo demás. **Contorno:** un tramo lo recorre solo mientras hay trabajo real (conectar o recuperar). **Esquina:** una sola insignia, por prioridad sobre › «!» › «?» › número («+» a partir de 10). El verde sigue a la barra: `#34891E` en la clara (3,8 : 1) y `#4CC232` en la oscura (7,2 : 1). El núcleo crece una vez (~0,5 s) cuando un intento queda conectado y se encoge (0,4 s) al confirmarse la desconexión de la última; con «Reducir movimiento» no hay transiciones y el contorno usa un fotograma fijo. Las reglas viven en `IconoBarra.estado(_:)`, una función pura.
- **Logotipo:** `LogoNuvex` aparece solo en bienvenida, novedades, actualización, el estado vacío del panel y la portada de la guía. Nunca en barras ni cabeceras.

## 11. Animaciones y microinteracciones

| Token | Curva y duración | Uso |
| --- | --- | --- |
| `Movimiento.rapida` | `snappy`, 0,18 s | Hover, pulsación, foco |
| `Movimiento.estandar` | `snappy`, 0,25 s | Detalles, cambios de estado, barra de acciones, color del indicador y del círculo |
| `Movimiento.suave` | `smooth`, 0,35 s | Cambio de paso en la bienvenida |
| `Movimiento.reducida` | `easeInOut`, 0,15 s | Sustituye a las anteriores con «Reducir movimiento» |
| `Movimiento.aparicion(reducir:)` | Fundido con un desplazamiento de 4 pt; solo fundido con «Reducir movimiento» | Detalles de una fila |

- Usa `.animacion(_:value:)` en lugar de `.animation(_:value:)`, porque respeta «Reducir movimiento».
- Los símbolos que cambian lo hacen con `.contentTransition(.symbolEffect(.replace))`.
- El mensaje de la barra de acciones cambia con `.contentTransition(.opacity)`.
- El anillo de «Conectando» gira a 0,9 s por vuelta; con «Reducir movimiento» se muestra completo y estático.
- Nada se anima en bucle salvo un progreso real, y ninguna animación retrasa una acción.

## 12. Diseño adaptable

- **Panel:** 340 pt de ancho; la cabecera resume el conjunto («1 conectada · 1 conectando») sin ocultar las VPN activas; con más de 8 conexiones, la lista se desplaza dentro de 8 filas de alto.
- **Ajustes:** barra lateral de 210–300 pt y detalle flexible; mínimo 780 × 580. Revisado a 780 × 580, 820 × 640 y 1180 × 820. Las secciones crecen hasta 704 pt y después se centran; la barra de acciones sigue la misma columna.
- **Permisos en General:** resumen de acciones para funciones utilizadas; hasta tres filas con función, motivo y acción concreta. El despliegue nativo muestra las restantes y la autorización conjunta. Una función opcional sin configurar no se marca como permiso faltante; un estado desconocido conserva esa incertidumbre.
- **Diálogos:** altura según el contenido. La ventana del código permanece en el nivel flotante estándar mientras la operación esté activa. Su estado ocupa un renglón (`LineaEstado`): símbolo, texto, detalle opcional y una sola acción a la derecha, sobre un fondo tenue según el tono (neutro `Paleta.relleno`, aviso y éxito al 12 %). Los textos largos envuelven y el contenido se desplaza cuando no cabe en la pantalla. Los botones quedan junto al campo y al mensaje vigente.
- **Truncado:** nombres y servidores en una línea; valores técnicos largos con truncado central.
- **Versiones:** macOS 14 o posterior. Las API de macOS 26 (vidrio y `safeAreaBar`) se comprueban solo en `Diseno.swift`, con respaldo en 14 y 15. La app se compila con el SDK de las herramientas seleccionadas (macOS 27.2 en la Mac de desarrollo); `SDKROOT` lo sustituye.

## 13. Accesibilidad

- **Contraste:** todo texto informativo sobre superficies opacas supera 4,5:1 en ambas apariencias; lo mide la sección «Texto y contraste» de la referencia visual. `textoTerciario` y los colores de estado base solo se usan para elementos que no se leen como información.
- **Aumentar contraste:** bordes y rellenos multiplican su opacidad; los colores del sistema usan su variante de alto contraste.
- **El color nunca va solo:** todo estado lleva símbolo y texto.
- **Teclado:** `⌘1…⌘9` conectan; `⌘,` abre Ajustes; `⌘S` guarda; `Return` y `Esc` activan la acción por omisión y la de cancelar. El campo del código recibe el foco al abrirse. Con «Acceso total con teclado», los botones y las filas reciben el anillo de foco del sistema.
- **VoiceOver:**
  - los botones de solo icono tienen `.accessibilityLabel`, y los iconos decorativos se ocultan;
  - cada fila de VPN expone su nombre y su estado;
  - la confirmación del primer uso tiene un encabezado semántico; la etiqueta de la barra distingue un estado sin comprobar de una conexión confirmada.
- **Reducir movimiento:** `.animacion` y `Movimiento.aparicion` cambian a fundidos.
- **Reducir transparencia:** el vidrio del sistema se vuelve más opaco. El contenido ya es opaco, así que la jerarquía no cambia.

## 14. Reglas para pantallas nuevas

1. Antes de dibujar, escribe el mapa de paneles: qué es navegación, qué es contenido y qué es transitorio.
2. **Presupuesto de tarjetas: cero.** Antes de añadir un rectángulo, pregúntate si quitarle relleno, borde, sombra y radio cambiaría la información. Si no, quítalo.
3. Usa componentes nativos (`Form`, `List`, `GroupBox`, `Picker`, `Toggle`, barras y menús). Dibuja a medida solo lo que no existe.
4. Vidrio solo a través de componentes del sistema. Nunca vidrio sobre vidrio ni vidrio en filas o tarjetas.
5. Usa los valores de `Diseno.swift`; la profundidad la dan los componentes del sistema. Prohibido en las vistas: colores literales, tamaños de letra fuera de símbolos en formas fijas, radios y márgenes numéricos, `.buttonStyle(.borderedProminent)`, `.formStyle(.grouped)` y `glassEffect` directos.
6. Texto sobre superficies opacas: `textoSecundario` y los tonos `*Texto`. Sobre vidrio: estilos jerárquicos.
7. Una sola acción con tinte por vista.
8. Define todos los estados: default, hover, pressed, focus, disabled, loading, error, success y atención.
9. Escribe en español neutro, en segunda persona, con botones que dicen lo que hacen.

## 15. Control de calidad visual

Antes de dar por terminada una pantalla:

1. `bash Nuvex/scripts/capturas.sh` y revisa **ambas apariencias** de las pantallas reales, no solo la referencia. Incluye Ajustes a 780 × 580 y 1180 × 820.
2. Comprueba alineaciones (bordes izquierdos compartidos), márgenes de la retícula, radios concéntricos y jerarquía tipográfica.
3. Abre la referencia visual (`--guia-estilo`) y verifica sobre la ventana real el hover, la pulsación, el desactivado, la barra de acciones y la confirmación de copiar. En las capturas, la barra de acciones se dibuja con su respaldo porque se renderizan fuera de pantalla.
4. Revisa «Texto y contraste»: ninguna fila informativa por debajo de AA.
5. Repite con la ventana inactiva y con «Reducir transparencia», «Aumentar contraste» y «Reducir movimiento».
6. Ejecuta las pruebas del repositorio: ningún cambio visual debe alterar el comportamiento.
7. Haz una segunda pasada y corrige lo que encuentres.

**Registro de revisiones.**

- *Refinamiento anterior:* el naranja legible se confundía con el rojo; `exitoTexto` en claro daba 4,4:1; la tabla tipográfica estaba desactualizada; un token sin uso; un anillo de foco propio duplicaba el del sistema; la barra de acciones no seguía la columna centrada en ventanas anchas.
- *Fase de pulido, primera pasada:* `strokeBorder` dejaba muescas en radios grandes (ahora trazo centrado); la sombra flotante dibujaba un halo gris en claro (r 32 → 28, 12 % → 10 %); los botones principales salían grises en las capturas (ventana inactiva); un texto con marcado se mostraba con las comillas invertidas; «16 %» se partía entre dos líneas (espacio duro); una columna de la tabla tipográfica se truncaba.
- *Fase de pulido, segunda pasada (incluida la ventana real):* la sombra amplia del plano flotante oscurecía la muestra vecina (orden de dibujo y plano flotante al final de la fila); las muestras de radio grande sobre un lado corto dejaban marcas en los lados (muestras cuadradas, cápsula circular); el detalle de `EstadoVacio` a 10 pt se leía débil (ahora `Tipo.apoyo`).

**Límites conocidos de las capturas.** Se dibujan fuera de pantalla: el vidrio usa su respaldo, y las barras de progreso, los interruptores y la selección de la barra lateral de AppKit se ven como en una ventana inactiva (la fila seleccionada sale negra). Esos tres casos se revisan en la ventana real.

## Cómo ver la referencia visual

Solo se compila en depuración y no lee conexiones, ajustes ni el Llavero.

```sh
cd Nuvex && swift build --build-system native --disable-sandbox
.build/debug/Nuvex --guia-estilo
```

`bash Nuvex/scripts/capturas.sh` la exporta como `guia-estilo-claro.png` y `guia-estilo-oscuro.png` junto al resto de capturas.

| Claro | Oscuro |
| --- | --- |
| ![Guía de estilo en claro](docs/guia-estilo/guia-estilo-claro.png) | ![Guía de estilo en oscuro](docs/guia-estilo/guia-estilo-oscuro.png) |


## 16. Flujos y complejidad progresiva

- **Añadir conexión:** formulario directo con servidor, usuario y contraseña. Nombre opcional derivado del servidor válido. Importar es una alternativa en la barra de acciones. **Conectar** guarda, prepara e inicia en una sola acción. El progreso, el resultado y los errores aparecen en la barra inferior, con los datos a la vista. No hay portada o tutorial obligatorio.
- **Comprobación del servidor:** `EstadoServidorVista` bajo el campo Servidor, en el alta y en Ajustes: «Comprobando el servidor…» y, al terminar, un título corto con su tono (éxito, aviso, error o información), una frase solo si hace falta y, si hay una, la acción que lo resuelve. Un certificado propio se presenta con `TarjetaCertificado`: una pregunta, una frase y un botón; emisor, validez y huellas quedan plegados en «Detalles del certificado». Solo los fallos seguros y un certificado sin decidir detienen Conectar; nunca se cambia el certificado ni el puerto sin una acción de la persona. Lo único que se aplica solo es lo demostrable: un intermedio que falta y que firma una autoridad de confianza («Nuvex completó el certificado del servidor.»).
- **Opciones del servidor:** el mismo componente `OpcionesServidor` en el alta y Ajustes. Certificado automático por defecto; huella, grupo de acceso, rutas y DNS disponibles en un desplegable. Un intermedio que Nuvex completó sigue siendo «Verificar automáticamente» y no abre el desplegable. Siempre se presenta plegado; una configuración personalizada lo indica en el título («· Personalizadas») y solo un aviso que pide revisarla lo abre. No se cambia un certificado o una ruta por inferencia.
- **Guardar y conectar:** resultado de la operación concreta. Un error de Llavero conserva la contraseña y detiene la preparación del ayudante. Cancelar el permiso no provoca otro diálogo automático. Tras guardar, se muestra Conectando, código pendiente, cancelación, error o conexión confirmada. Un rechazo de credenciales ofrece Revisar datos; no un reintento automático. No usar «Todo listo» ni «Conectada» como sinónimos de guardado.
- **Uso cotidiano:** acciones explícitas en la fila; progreso y cancelación durante conexión y reconexión. Mientras se desconecta, el control permanece bloqueado. Un error al consultar el estado se comunica como «Estado sin comprobar» y ofrece reintento.
- **Recuperación:** optativa en General, un intento automático ejecutado por conexión manual, con breve espera cancelable y permisos existentes. Una pérdida de red durante la espera no consume ese intento. Si falla, acción manual visible. Nunca reconectar después de una desconexión voluntaria ni reponer automáticamente el presupuesto de reintentos.
- **Cancelación:** incluye la espera de recuperación tanto en el panel como en Terminal. Una cancelación explícita impide reprogramar esa misma caída cuando vuelve la red. La detención de un túnel recién iniciado confirma el estado y bloquea cancelaciones duplicadas.
- **Gmail:** lectura opcional. Sin cuenta, se permite escribir el código y se ofrece acceso directo para configurar Gmail. Con el cliente de Nuvex basta con «Iniciar sesión con Google»; el cliente propio (importar el archivo o entrada manual) queda en «Avanzado» y nunca sustituye en silencio al elegido.
- **Automatización:** Configurar sigue siendo la acción principal y explica el alcance de su autorización. Diagnóstico usa `ListaDiagnostico` y los comandos de Terminal, un desplegable. Si el comando usa otra copia, **Reparar comando** sustituye a Configurar como acción principal. Las exclusiones, revocación y política existente permanecen accesibles.
- **Cierre y reapertura:** un formulario inicial interrumpido conserva su borrador en memoria durante la sesión. Reabrir recupera primero el código o borrador pendiente. Con perfiles guardados, muestra la conexión con error, en curso o activa; General queda como alternativa si no hay una conexión visible. No se conectan perfiles por abrir la app.

La matriz de comprobación y sus límites está en [Experiencia de usuario](docs/experiencia-de-usuario.md). Las capturas usan datos ficticios y respaldos de materiales; requieren revisión manual adicional de foco, teclado, VoiceOver y ajustes de accesibilidad en una ventana real.


### Verificación del refinamiento

La prueba de componentes envía Tab, Retorno y Escape a su propia ventana con
valores ficticios y verifica el foco editable. No usa inyección global de teclas
ni acredita un recorrido humano. Las pruebas de paleta comprueban contraste AA
de los textos informativos opacos en claro y oscuro. El campo de código usa
`.animacion` para respetar Reducir movimiento también en su transición de foco.

La comprobación real con servidor y permisos existentes corresponde a la copia
instalada, y se registra por separado en `docs/experiencia-de-usuario.md`. No
sustituye la validación interactiva de esta compilación local.
