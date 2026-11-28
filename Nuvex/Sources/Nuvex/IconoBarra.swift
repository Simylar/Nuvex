import AppKit
import SwiftUI

/// Icono «Hexa» de la barra de menús (trazo de 2,1 pt). Los estados
/// monocromos son plantillas que macOS tiñe según la barra; «Conectada» y
/// «Varias conectadas» llevan el núcleo verde y se dibujan con el color de la
/// barra (claro u oscuro), porque una plantilla no admite color.
@MainActor
enum IconoBarra {
    enum Estado: Hashable {
        case desconectado
        /// Fotograma de la animación (0–11).
        case conectando(Int)
        case esperandoCodigo
        /// Fotograma de la animación (0–5).
        case desconectando(Int)
        case conectado
        /// Varias conectadas: la cifra va en una insignia recortada (hasta 9).
        case varias(Int)
        case atencion

        /// Solo el núcleo verde necesita color; lo demás es plantilla.
        var tieneColor: Bool {
            switch self {
            case .conectado, .varias: return true
            default: return false
            }
        }
    }

    static let fotogramasConectando = 12
    static let fotogramasDesconectando = 6
    static let intervaloConectando = Duration.milliseconds(75)
    static let intervaloDesconectando = Duration.milliseconds(110)
    /// Verde del núcleo, el mismo en ambas apariencias.
    static let verdeNucleo = NSColor(srgbRed: 0x3F / 255, green: 0xA2 / 255, blue: 0x27 / 255, alpha: 1)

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
    private static let vertices: [NSPoint] = [(9, 2.5), (14.5, 5.5), (14.5, 12.5), (9, 15.5), (3.5, 12.5), (3.5, 5.5)].map(NSPoint.init)
    private static let nodos: [NSPoint] = [(9, 2.5), (14.5, 12.5), (3.5, 12.5)].map(NSPoint.init)
    private static let nucleo: [NSPoint] = [(9, 6.66), (10.98, 7.74), (10.98, 10.26), (9, 11.34), (7.02, 10.26), (7.02, 7.74)].map(NSPoint.init)

    /// Tramo opaco que recorre el contorno mientras conecta: medio lado por fotograma.
    private static let tramosConectando: [[NSPoint]] = [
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

    /// El contorno se borra lado a lado al desconectar (el primero, cerrado).
    private static let tramosDesconectando: [[NSPoint]] = [
        [(9, 2.5), (14.5, 5.5), (14.5, 12.5), (9, 15.5), (3.5, 12.5), (3.5, 5.5)],
        [(9, 2.5), (14.5, 5.5), (14.5, 12.5), (9, 15.5), (3.5, 12.5), (3.5, 5.75)],
        [(9, 2.5), (14.5, 5.5), (14.5, 12.5), (9, 15.5), (3.5, 12.5), (3.5, 12.25)],
        [(9, 2.5), (14.5, 5.5), (14.5, 12.5), (9, 15.5)],
        [(9, 2.5), (14.5, 5.5), (14.5, 12.25)],
        [(9, 2.5), (14.5, 5.5), (14.5, 5.75)],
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

    private static func dibujarNodos(_ color: NSColor) {
        color.setFill()
        nodos.forEach { circulo($0, radioNodo).fill() }
    }

    /// Contorno, nodos y, si se pide, el núcleo.
    private static func dibujarBase(_ color: NSColor, nucleoColor: NSColor? = nil) {
        color.setStroke()
        linea(vertices, cerrada: true, ancho: trazo).stroke()
        dibujarNodos(color)
        if let nucleoColor {
            let camino = linea(nucleo, cerrada: true, ancho: trazo)
            nucleoColor.setFill(); nucleoColor.setStroke()
            camino.fill(); camino.stroke()
        }
    }

    /// Recorta (borra) lo ya dibujado con la figura indicada.
    private static func recortar(_ figura: () -> Void) {
        NSGraphicsContext.current?.compositingOperation = .clear
        figura()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }

    private static func dibujar(_ estado: Estado, oscuro: Bool) -> NSImage {
        let imagen = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let tinta: NSColor = estado.tieneColor ? (oscuro ? .white : .black) : .black
            switch estado {
            case .desconectado:
                dibujarBase(tinta)
            case .conectando(let fotograma):
                tinta.withAlphaComponent(0.3).setStroke()
                linea(vertices, cerrada: true, ancho: trazo).stroke()
                tinta.setStroke()
                linea(tramosConectando[fotograma % fotogramasConectando], ancho: trazoTramo).stroke()
                dibujarNodos(tinta)
            case .desconectando(let fotograma):
                let indice = fotograma % fotogramasDesconectando
                tinta.setStroke()
                linea(tramosDesconectando[indice], cerrada: indice == 0, ancho: trazo).stroke()
                dibujarNodos(tinta)
            case .esperandoCodigo:
                // Sobre recortado en la esquina: espera el código.
                dibujarBase(tinta)
                recortar { NSBezierPath(roundedRect: NSRect(x: 9, y: 10.2, width: 10, height: 8.6), xRadius: 2.4, yRadius: 2.4).fill() }
                tinta.setFill()
                NSBezierPath(roundedRect: NSRect(x: 10, y: 11.2, width: 8, height: 5.8), xRadius: 1.4, yRadius: 1.4).fill()
                recortar {
                    let solapa = linea([NSPoint(x: 10.9, y: 12.3), NSPoint(x: 14, y: 14.6), NSPoint(x: 17.1, y: 12.3)], ancho: 1.15)
                    solapa.stroke()
                }
            case .atencion:
                dibujarBase(tinta)
                tinta.setStroke()
                linea([NSPoint(x: 9, y: 6.4), NSPoint(x: 9, y: 9.6)], ancho: trazo).stroke()
                tinta.setFill()
                circulo(NSPoint(x: 9, y: 12.2), 1.16).fill()
            case .conectado:
                dibujarBase(tinta, nucleoColor: verdeNucleo)
            case .varias(let cantidad):
                dibujarBase(tinta, nucleoColor: verdeNucleo)
                let centro = NSPoint(x: 14.3, y: 14.3)
                recortar { circulo(centro, 4.9).fill() }
                tinta.setFill()
                circulo(centro, 3.9).fill()
                recortar { dibujarCifra(cantidad > 9 ? "+" : "\(cantidad)", centro: centro) }
            }
            return true
        }
        imagen.isTemplate = !estado.tieneColor
        return imagen
    }

    /// Cifra de 6,4 pt en negrita, centrada en la insignia, con su línea base
    /// en y = 16,45 como en el diseño.
    private static func dibujarCifra(_ texto: String, centro: NSPoint) {
        let fuente = NSFont.systemFont(ofSize: 6.4, weight: .bold)
        let atributos: [NSAttributedString.Key: Any] = [.font: fuente, .foregroundColor: NSColor.black]
        let cadena = NSAttributedString(string: texto, attributes: atributos)
        let ancho = cadena.size().width
        // En un contexto invertido, `draw(at:)` coloca el origen arriba del texto.
        let origen = NSPoint(x: centro.x - ancho / 2, y: 16.45 - fuente.ascender)
        cadena.draw(at: origen)
    }
}
