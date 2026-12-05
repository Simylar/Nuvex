import AppKit
import SwiftUI

/// Icono «Hexa» de la barra de menús (trazo de 2,1 pt), compuesto por tres
/// capas independientes:
/// - **Núcleo**: verde si hay al menos una conexión confirmada; gris si algo
///   quizá sigue arriba pero no está confirmado; vacío en lo demás.
/// - **Contorno**: un tramo lo recorre solo mientras hay trabajo real
///   (conectar o recuperar una caída).
/// - **Esquina**: una sola insignia, por prioridad sobre › «!» › «?» › cifra.
///
/// Sin núcleo verde el icono es una plantilla que macOS tiñe según la barra.
/// Con él se dibuja con el color de la barra (claro u oscuro), porque una
/// plantilla no admite color.
@MainActor
enum IconoBarra {
    struct Estado: Hashable {
        enum Nucleo: Hashable { case vacio, verde, gris }
        enum Esquina: Hashable {
            case ninguna
            /// Espera un código: sobre recortado.
            case sobre
            /// Algo requiere a la persona.
            case atencion
            /// Estado sin comprobar.
            case duda
            /// Varias conectadas (hasta 9; más se muestra «+»).
            case cifra(Int)
        }
        /// Transición única del núcleo verde, con su fotograma.
        enum Transicion: Hashable {
            /// Crece desde el centro al confirmarse una conexión.
            case encender(Int)
            /// Se encoge hasta desaparecer al confirmarse la desconexión de la última.
            case apagar(Int)
        }

        var nucleo: Nucleo = .vacio
        var esquina: Esquina = .ninguna
        /// Fotograma del tramo que recorre el contorno (0–11); nil, contorno fijo.
        var contorno: Int?
        var transicion: Transicion?

        /// Solo el núcleo verde necesita color; lo demás es plantilla.
        var tieneColor: Bool {
            if case .apagar = transicion { return true }
            return nucleo == .verde
        }

        static let desconectado = Estado()
        static let conectado = Estado(nucleo: .verde)
    }

    /// Lo que el icono necesita saber del modelo, ya interpretado.
    struct Entrada: Equatable {
        /// Conexiones confirmadas (sin las que se están desconectando ni las
        /// que no se pudieron comprobar).
        var conectadas = 0
        /// Un intento de conexión o una recuperación en curso.
        var conectando = false
        var esperandoCodigo = false
        /// Una desconexión en curso dentro de su plazo.
        var desconectando = false
        /// Una desconexión que no terminó en su plazo o no se pudo confirmar.
        var desconexionAtascada = false
        /// El estado de alguna conexión no se pudo comprobar.
        var sinComprobar = false
        /// Sin comprobar durante más de un minuto, o el ayudante no responde.
        var sinComprobarPersistente = false
        /// Una caída que la persona aún no vio.
        var caidaSinVer = false
        /// Un fallo de conexión pendiente de revisar.
        var fallo = false
        /// Algo impide conectar hasta que la persona actúe (permiso de
        /// macOS, ayudante sin autorizar, sesión de Gmail perdida,
        /// configuración ilegible).
        var bloqueo = false

        var requiereAtencion: Bool {
            caidaSinVer || bloqueo || fallo || desconexionAtascada || sinComprobarPersistente
        }
    }

    /// Reglas del icono: una función pura, sin animaciones (las añade la
    /// etiqueta de la barra).
    static func estado(_ e: Entrada) -> Estado {
        var estado = Estado()
        if e.conectadas > 0 {
            estado.nucleo = .verde
        } else if e.sinComprobar || e.desconexionAtascada || e.desconectando {
            // Algo quizá sigue arriba, pero no está confirmado.
            estado.nucleo = .gris
        }
        if e.esperandoCodigo { estado.esquina = .sobre }
        else if e.requiereAtencion { estado.esquina = .atencion }
        else if e.sinComprobar { estado.esquina = .duda }
        else if e.conectadas > 1 { estado.esquina = .cifra(e.conectadas) }
        if e.conectando { estado.contorno = 0 }
        return estado
    }

    static let fotogramasContorno = 12
    static let intervalo = Duration.milliseconds(75)
    static let segundosIntervalo = 0.075
    /// Escala y opacidad del núcleo en cada fotograma (75 ms): crece en
    /// ~0,5 s con un leve rebote; se apaga en ~0,4 s acelerando.
    private static let escalasEncender: [(CGFloat, CGFloat)] =
        [(0.15, 0.3), (0.6, 0.72), (0.87, 0.9), (1.0, 1), (1.04, 1), (1.01, 1)]
    private static let escalasApagar: [(CGFloat, CGFloat)] =
        [(1, 1), (0.96, 0.96), (0.84, 0.84), (0.64, 0.64), (0.36, 0.36)]
    static var fotogramasEncender: Int { escalasEncender.count }
    static var fotogramasApagar: Int { escalasApagar.count }

    /// Verde del núcleo según la barra: más oscuro en la clara (3,8 : 1) y
    /// más vivo en la oscura (7,2 : 1).
    static let verdeClaro = NSColor(srgbRed: 0x34 / 255, green: 0x89 / 255, blue: 0x1E / 255, alpha: 1)
    static let verdeOscuro = NSColor(srgbRed: 0x4C / 255, green: 0xC2 / 255, blue: 0x32 / 255, alpha: 1)
    static func verde(oscuro: Bool) -> NSColor { oscuro ? verdeOscuro : verdeClaro }

    private struct Clave: Hashable { let estado: Estado; let oscuro: Bool }
    private static var cache: [Clave: NSImage] = [:]

    /// `oscuro`: apariencia de la barra; solo cambia los estados con color.
    static func imagen(_ estado: Estado, oscuro: Bool = false) -> NSImage {
        let clave = Clave(estado: estado, oscuro: estado.tieneColor && oscuro)
        if let imagen = cache[clave] { return imagen }
        let imagen = dibujar(estado, oscuro: clave.oscuro)
        cache[clave] = imagen
        return imagen
    }

    // MARK: Geometría (lienzo de 18 pt, origen arriba a la izquierda)

    private static let trazo: CGFloat = 2.1
    private static let trazoTramo: CGFloat = 2.35
    private static let radioNodo: CGFloat = 2.35
    private static let opacidadGris: CGFloat = 0.38
    private static let vertices: [NSPoint] = [(9, 2.5), (14.5, 5.5), (14.5, 12.5), (9, 15.5), (3.5, 12.5), (3.5, 5.5)].map(NSPoint.init)
    private static let nodos: [NSPoint] = [(9, 2.5), (14.5, 12.5), (3.5, 12.5)].map(NSPoint.init)
    private static let nucleo: [NSPoint] = [(9, 6.66), (10.98, 7.74), (10.98, 10.26), (9, 11.34), (7.02, 10.26), (7.02, 7.74)].map(NSPoint.init)
    private static let centroInsignia = NSPoint(x: 14.3, y: 14.3)

    /// Tramo opaco que recorre el contorno: medio lado por fotograma.
    private static let tramosContorno: [[NSPoint]] = [
        [(9, 2.5), (14.5, 5.5), (14.5, 12.25)],
        [(11.86, 4.06), (14.5, 5.5), (14.5, 12.5), (11.86, 13.94)],
        [(14.5, 5.75), (14.5, 12.5), (9, 15.5)],
        [(14.5, 9), (14.5, 12.5), (9, 15.5), (6.14, 13.94)],
        [(14.5, 12.25), (14.5, 12.5), (9, 15.5), (3.5, 12.5), (3.5, 12.25)],
        [(11.86, 13.94), (9, 15.5), (3.5, 12.5), (3.5, 9)],
        [(9, 15.5), (3.5, 12.5), (3.5, 5.75)],
        [(6.14, 13.94), (3.5, 12.5), (3.5, 5.5), (6.14, 4.06)],
        [(3.5, 12.25), (3.5, 5.5), (9, 2.5)],
        [(3.5, 9), (3.5, 5.5), (9, 2.5), (11.86, 4.06)],
        [(3.5, 5.75), (3.5, 5.5), (9, 2.5), (14.5, 5.5), (14.5, 5.75)],
        [(6.14, 4.06), (9, 2.5), (14.5, 5.5), (14.5, 9)],
    ].map { $0.map(NSPoint.init) }

    private static func linea(_ puntos: [NSPoint], cerrada: Bool = false, ancho: CGFloat) -> NSBezierPath {
        let camino = NSBezierPath()
        camino.move(to: puntos[0])
        puntos.dropFirst().forEach { camino.line(to: $0) }
        if cerrada { camino.close() }
        camino.lineWidth = ancho
        camino.lineCapStyle = .round
        camino.lineJoinStyle = .round
        return camino
    }

    private static func circulo(_ centro: NSPoint, _ radio: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: centro.x - radio, y: centro.y - radio, width: radio * 2, height: radio * 2))
    }

    /// Recorta (borra) lo ya dibujado con la figura indicada.
    private static func recortar(_ figura: () -> Void) {
        NSGraphicsContext.current?.compositingOperation = .clear
        figura()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }

    /// Núcleo relleno, escalado desde su centro. La opacidad se aplica a
    /// todo el núcleo a la vez: relleno y trazo no se superponen en un anillo.
    private static func dibujarNucleo(_ color: NSColor, escala: CGFloat = 1, opacidad: CGFloat = 1) {
        guard escala > 0, let contexto = NSGraphicsContext.current?.cgContext else { return }
        contexto.saveGState()
        contexto.setAlpha(opacidad)
        contexto.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { contexto.endTransparencyLayer(); contexto.restoreGState() }
        NSGraphicsContext.saveGraphicsState()
        let transformacion = NSAffineTransform()
        transformacion.translateX(by: 9, yBy: 9)
        transformacion.scale(by: escala)
        transformacion.translateX(by: -9, yBy: -9)
        transformacion.concat()
        let camino = linea(nucleo, cerrada: true, ancho: trazo)
        color.setFill(); color.setStroke()
        camino.fill(); camino.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func dibujar(_ estado: Estado, oscuro: Bool) -> NSImage {
        let imagen = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let tinta: NSColor = estado.tieneColor ? (oscuro ? .white : .black) : .black
            // Contorno: fijo, o tenue con el tramo que lo recorre.
            if let fotograma = estado.contorno {
                tinta.withAlphaComponent(0.3).setStroke()
                linea(vertices, cerrada: true, ancho: trazo).stroke()
                tinta.setStroke()
                linea(tramosContorno[fotograma % fotogramasContorno], ancho: trazoTramo).stroke()
            } else {
                tinta.setStroke()
                linea(vertices, cerrada: true, ancho: trazo).stroke()
            }
            tinta.setFill()
            nodos.forEach { circulo($0, radioNodo).fill() }

            // Núcleo.
            let verde = verde(oscuro: oscuro)
            switch estado.transicion {
            case .encender(let fotograma):
                let (escala, alfa) = escalasEncender[min(fotograma, escalasEncender.count - 1)]
                dibujarNucleo(verde, escala: escala, opacidad: alfa)
            case .apagar(let fotograma):
                let (escala, alfa) = escalasApagar[min(fotograma, escalasApagar.count - 1)]
                dibujarNucleo(verde, escala: escala, opacidad: alfa)
            case nil:
                switch estado.nucleo {
                case .verde: dibujarNucleo(verde)
                case .gris: dibujarNucleo(tinta, opacidad: opacidadGris)
                case .vacio: break
                }
            }

            // Esquina.
            switch estado.esquina {
            case .ninguna:
                break
            case .sobre:
                recortar { NSBezierPath(roundedRect: NSRect(x: 9, y: 10.2, width: 10, height: 8.6), xRadius: 2.4, yRadius: 2.4).fill() }
                tinta.setFill()
                NSBezierPath(roundedRect: NSRect(x: 10, y: 11.2, width: 8, height: 5.8), xRadius: 1.4, yRadius: 1.4).fill()
                recortar {
                    linea([NSPoint(x: 10.9, y: 12.3), NSPoint(x: 14, y: 14.6), NSPoint(x: 17.1, y: 12.3)], ancho: 1.15).stroke()
                }
            case .atencion:
                insignia(tinta) {
                    linea([NSPoint(x: 14.3, y: 12), NSPoint(x: 14.3, y: 14.7)], ancho: 1.35).stroke()
                    circulo(NSPoint(x: 14.3, y: 16.55), 0.75).fill()
                }
            case .duda:
                insignia(tinta) { dibujarTexto("?", tamano: 6.8, peso: .heavy, base: 16.6) }
            case .cifra(let cantidad):
                insignia(tinta) { dibujarTexto(cantidad > 9 ? "+" : "\(cantidad)", tamano: 6.4, peso: .bold, base: 16.45) }
            }
            return true
        }
        imagen.isTemplate = !estado.tieneColor
        return imagen
    }

    /// Insignia circular recortada del Hexa, con su glifo recortado dentro.
    private static func insignia(_ tinta: NSColor, glifo: () -> Void) {
        recortar { circulo(centroInsignia, 4.9).fill() }
        tinta.setFill()
        circulo(centroInsignia, 3.9).fill()
        recortar(glifo)
    }

    /// Texto centrado en la insignia, con su línea base en `base`.
    private static func dibujarTexto(_ texto: String, tamano: CGFloat, peso: NSFont.Weight, base: CGFloat) {
        let fuente = NSFont.systemFont(ofSize: tamano, weight: peso)
        let atributos: [NSAttributedString.Key: Any] = [.font: fuente, .foregroundColor: NSColor.black]
        let cadena = NSAttributedString(string: texto, attributes: atributos)
        let ancho = cadena.size().width
        // En un contexto invertido, `draw(at:)` coloca el origen arriba del texto.
        cadena.draw(at: NSPoint(x: centroInsignia.x - ancho / 2, y: base - fuente.ascender))
    }
}

extension IconoBarra {
    /// Qué hace cada conexión, a efectos de las transiciones del núcleo.
    enum Clase: Hashable { case intento, conectada, bajando, otra }

    /// El núcleo se enciende cuando un intento queda conectado y se apaga
    /// cuando se confirma la desconexión de la última conectada. Reabrir la
    /// app o volver de suspender no es un intento: no hay animación.
    static func transicion(de anterior: [String: Clase], a actual: [String: Clase]) -> Estado.Transicion? {
        if actual.contains(where: { $0.value == .conectada && anterior[$0.key] == .intento }) { return .encender(0) }
        let bajo = actual.contains { $0.value != .conectada && $0.value != .bajando && anterior[$0.key] == .bajando }
        // Solo al confirmarse la última: ni conectadas ni otras bajando.
        if bajo && !actual.values.contains(.conectada) && !actual.values.contains(.bajando) { return .apagar(0) }
        return nil
    }
}
