import AppKit

/// Comprobaciones del icono Hexa: cada estado, fotograma y apariencia se
/// dibuja, los monocromos son plantilla y el núcleo es verde.
@main
@MainActor
struct IconoChecks {
    static func main() {
        let estados: [IconoBarra.Estado] =
            [.desconectado, .esperandoCodigo, .conectado, .varias(2), .varias(3), .varias(12), .atencion]
            + (0..<IconoBarra.fotogramasConectando).map { .conectando($0) }
            + (0..<IconoBarra.fotogramasDesconectando).map { .desconectando($0) }
        var huellas: [IconoBarra.Estado: Data] = [:]
        for estado in estados {
            for oscuro in [false, true] {
                let imagen = IconoBarra.imagen(estado, oscuro: oscuro)
                precondition(imagen.size == NSSize(width: 18, height: 18), "18 pt en \(estado)")
                precondition(imagen.isTemplate == !estado.tieneColor, "solo el núcleo verde deja de ser plantilla: \(estado)")
                let datos = pixeles(imagen)
                precondition(datos.contains { $0 != 0 }, "\(estado) dibuja algo")
                if !oscuro { huellas[estado] = datos }
            }
        }
        precondition(Set(huellas.values).count == estados.count - 1, "cada estado y fotograma es distinto (10+ comparte la insignia «+»)")
        precondition(huellas[.varias(12)] == pixeles(IconoBarra.imagen(.varias(10))))

        // Núcleo #3FA227 en ambas apariencias; el contorno sigue a la barra.
        for oscuro in [false, true] {
            let imagen = IconoBarra.imagen(.conectado, oscuro: oscuro)
            let nucleo = color(imagen, x: 9, y: 9)
            precondition(abs(nucleo.r - 0x3F) < 6 && abs(nucleo.g - 0xA2) < 6 && abs(nucleo.b - 0x27) < 6 && nucleo.a > 250,
                         "núcleo verde (\(oscuro ? "oscuro" : "claro")): \(nucleo)")
            let nodo = color(imagen, x: 9, y: 2.5)
            let esperado = oscuro ? 255 : 0
            precondition(abs(nodo.r - esperado) < 6 && nodo.a > 250, "contorno con el color de la barra: \(nodo)")
        }
        // La insignia recorta la cifra: su centro queda transparente, no tapado.
        let insignia = IconoBarra.imagen(.varias(2))
        precondition(color(insignia, x: 14.3, y: 11.0).a > 200, "la insignia se dibuja")
        precondition(IconoBarra.imagen(.conectado) !== IconoBarra.imagen(.conectado, oscuro: true),
                     "la versión con color se redibuja según la apariencia")
        precondition(IconoBarra.imagen(.desconectado) === IconoBarra.imagen(.desconectado, oscuro: true),
                     "las plantillas no dependen de la apariencia")
        print("Icono: siete estados, fotogramas, plantillas y núcleo verde comprobados")
    }

    /// Píxeles RGBA a 2× (Retina).
    static func pixeles(_ imagen: NSImage) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 36 * 4, bitsPerPixel: 32)!
        rep.size = NSSize(width: 18, height: 18)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        imagen.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()
        return Data(bytes: rep.bitmapData!, count: 36 * 36 * 4)
    }

    /// Color en coordenadas del diseño (origen arriba a la izquierda).
    static func color(_ imagen: NSImage, x: CGFloat, y: CGFloat) -> (r: Int, g: Int, b: Int, a: Int) {
        let datos = pixeles(imagen)
        let px = Int(x * 2), py = Int(y * 2)
        let i = (py * 36 + px) * 4
        let a = Int(datos[i + 3])
        guard a > 0 else { return (0, 0, 0, 0) }
        // Sin premultiplicar.
        return (Int(datos[i]) * 255 / a, Int(datos[i + 1]) * 255 / a, Int(datos[i + 2]) * 255 / a, a)
    }
}
