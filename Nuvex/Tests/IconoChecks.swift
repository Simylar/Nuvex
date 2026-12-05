import AppKit

/// Comprobaciones del icono Hexa: la tabla de reglas (una prueba por fila),
/// las transiciones del núcleo, el dibujo de cada capa y el contraste del
/// verde en ambas barras.
@main
@MainActor
struct IconoChecks {
    typealias E = IconoBarra.Estado
    typealias Entrada = IconoBarra.Entrada

    static func main() {
        reglas()
        transiciones()
        dibujo()
        print("Icono: reglas, transiciones, capas, plantillas y verde según la barra comprobados")
    }

    // MARK: Tabla de reglas

    static func reglas() {
        func es(_ entrada: Entrada, _ esperado: E, _ caso: String) {
            let obtenido = IconoBarra.estado(entrada)
            precondition(obtenido == esperado, "\(caso): \(obtenido) ≠ \(esperado)")
        }
        es(Entrada(), .desconectado, "sin conexión: Hexa vacío")
        es(Entrada(conectadas: 1), E(nucleo: .verde), "una conectada: núcleo verde")
        es(Entrada(conectadas: 2), E(nucleo: .verde, esquina: .cifra(2)), "varias: núcleo verde y cifra")
        es(Entrada(conectadas: 12), E(nucleo: .verde, esquina: .cifra(12)), "diez o más: la cifra se dibuja «+»")
        es(Entrada(conectando: true), E(contorno: 0), "conectando: solo el contorno se anima")
        es(Entrada(conectadas: 1, conectando: true), E(nucleo: .verde, contorno: 0),
           "conectando otra: el núcleo verde no desaparece")
        es(Entrada(conectadas: 1, esperandoCodigo: true), E(nucleo: .verde, esquina: .sobre),
           "código: sobre, con el verde de la que sigue conectada")
        es(Entrada(esperandoCodigo: true, caidaSinVer: true), E(esquina: .sobre), "el sobre va antes que «!»")
        es(Entrada(conectadas: 1, caidaSinVer: true), E(nucleo: .verde, esquina: .atencion),
           "caída con otra activa: verde y «!»")
        es(Entrada(conectadas: 2, caidaSinVer: true), E(nucleo: .verde, esquina: .atencion), "«!» va antes que la cifra")
        es(Entrada(), .desconectado, "una caída ya vista no avisa")
        es(Entrada(sinComprobar: true), E(nucleo: .gris, esquina: .duda), "sin comprobar: núcleo gris con «?»")
        es(Entrada(sinComprobar: true, sinComprobarPersistente: true), E(nucleo: .gris, esquina: .atencion),
           "sin comprobar más de 1 min o sin ayudante: «!»")
        es(Entrada(conectadas: 1, sinComprobar: true), E(nucleo: .verde, esquina: .duda),
           "una confirmada y otra sin comprobar: verde con «?»")
        es(Entrada(conectadas: 2, sinComprobar: true), E(nucleo: .verde, esquina: .duda), "«?» va antes que la cifra")
        es(Entrada(conectando: true, sinComprobar: true), E(nucleo: .gris, esquina: .duda, contorno: 0),
           "una recuperación en curso anima el contorno en vez de avisar")
        es(Entrada(desconectando: true), E(nucleo: .gris), "desconectando la última: núcleo gris, sin aviso")
        es(Entrada(conectadas: 1, desconectando: true), E(nucleo: .verde),
           "desconectando con otra activa: el verde sigue")
        es(Entrada(desconexionAtascada: true), E(nucleo: .gris, esquina: .atencion),
           "desconexión que no termina: gris con «!»")
        es(Entrada(conectadas: 1, desconexionAtascada: true), E(nucleo: .verde, esquina: .atencion),
           "atascada con otra activa: verde con «!»")
        es(Entrada(bloqueo: true), E(esquina: .atencion), "algo te bloquea: «!»")
        es(Entrada(conectadas: 1, bloqueo: true), E(nucleo: .verde, esquina: .atencion), "bloqueo con una activa")
        es(Entrada(fallo: true), E(esquina: .atencion), "un fallo de conexión: «!»")
        precondition(!Entrada(sinComprobar: true).requiereAtencion, "un fallo pasajero de la consulta no es atención")
        precondition(!Entrada(conectando: true, sinComprobar: true).requiereAtencion)
    }

    // MARK: Transiciones

    static func transiciones() {
        typealias C = IconoBarra.Clase
        let t = IconoBarra.transicion
        precondition(t(["a": .intento], ["a": .conectada]) == .encender(0), "un intento confirmado enciende el núcleo")
        precondition(t(["a": .conectada, "b": .intento], ["a": .conectada, "b": .conectada]) == .encender(0),
                     "también con otra ya conectada")
        precondition(t(["a": .otra], ["a": .conectada]) == nil, "reabrir o despertar no es un intento")
        precondition(t([:], ["a": .conectada]) == nil, "el primer estado al abrir la app no anima")
        precondition(t(["a": .bajando], ["a": .otra]) == .apagar(0), "la última desconectada apaga el núcleo")
        precondition(t(["a": .bajando, "b": .conectada], ["a": .otra, "b": .conectada]) == nil,
                     "si queda otra conectada, el núcleo sigue verde")
        precondition(t(["a": .bajando], ["a": .bajando]) == nil, "mientras espera la confirmación no se apaga")
        precondition(t(["a": .bajando, "b": .bajando], ["a": .otra, "b": .bajando]) == nil,
                     "con otra aún bajando, se apaga una sola vez, al confirmarse la última")
        precondition(t(["a": .otra, "b": .bajando], ["a": .otra, "b": .otra]) == .apagar(0))
        precondition(t(["a": .conectada], ["a": .otra]) == nil, "una caída no es una desconexión pedida")
    }

    // MARK: Dibujo

    static func dibujo() {
        let estados: [E] = [
            .desconectado, .conectado, E(nucleo: .gris), E(nucleo: .gris, esquina: .duda),
            E(esquina: .sobre), E(esquina: .atencion), E(nucleo: .verde, esquina: .atencion),
            E(nucleo: .verde, esquina: .duda), E(nucleo: .verde, esquina: .sobre),
        ] + (2...10).map { E(nucleo: .verde, esquina: .cifra($0)) }
            + (0..<IconoBarra.fotogramasContorno).map { E(contorno: $0) }
            + (0..<IconoBarra.fotogramasEncender).map { E(nucleo: .verde, transicion: .encender($0)) }
            + (0..<IconoBarra.fotogramasApagar).map { E(transicion: .apagar($0)) }
        var huellas: [E: Data] = [:]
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
        // Los estados de base y los fotogramas del contorno son todos
        // distintos. Algunos fotogramas de encender y apagar coinciden con
        // «conectada» a propósito (escala 1).
        let base = estados.filter { $0.transicion == nil }
        precondition(Set(base.map { huellas[$0]! }).count == base.count, "cada estado y fotograma es distinto")
        precondition(huellas[E(nucleo: .verde, transicion: .encender(0))] != huellas[.conectado], "encender empieza distinto")
        precondition(huellas[E(transicion: .apagar(IconoBarra.fotogramasApagar - 1))] != huellas[.conectado],
                     "apagar termina distinto")

        // Verde según la barra: 3 : 1 o más sobre la barra clara y la oscura.
        let barras: [(oscuro: Bool, fondo: (Double, Double, Double), esperado: (Int, Int, Int))] = [
            (false, (0xEC, 0xEC, 0xF0), (0x34, 0x89, 0x1E)),
            (true, (0x26, 0x26, 0x2B), (0x4C, 0xC2, 0x32)),
        ]
        for barra in barras {
            let imagen = IconoBarra.imagen(.conectado, oscuro: barra.oscuro)
            let nucleo = color(imagen, x: 9, y: 9)
            precondition(abs(nucleo.r - barra.esperado.0) < 6 && abs(nucleo.g - barra.esperado.1) < 6
                         && abs(nucleo.b - barra.esperado.2) < 6 && nucleo.a > 250,
                         "núcleo verde (\(barra.oscuro ? "oscuro" : "claro")): \(nucleo)")
            let contraste = relacion(barra.esperado, barra.fondo)
            precondition(contraste >= 3, "contraste del verde ≥ 3 : 1 (\(barra.oscuro ? "oscura" : "clara")): \(contraste)")
            let nodo = color(imagen, x: 9, y: 2.5)
            let tinta = barra.oscuro ? 255 : 0
            precondition(abs(nodo.r - tinta) < 6 && nodo.a > 250, "contorno con el color de la barra: \(nodo)")
        }

        // Núcleo gris: tenue, de la tinta de la barra (plantilla).
        let gris = color(IconoBarra.imagen(E(nucleo: .gris)), x: 9, y: 9)
        precondition(gris.a > 70 && gris.a < 130, "núcleo gris al 38 %: \(gris)")
        let borde = color(IconoBarra.imagen(E(nucleo: .gris)), x: 7.2, y: 9)
        precondition(abs(borde.a - gris.a) < 8, "núcleo gris uniforme, sin anillo: \(borde.a) vs \(gris.a)")
        precondition(color(IconoBarra.imagen(.desconectado), x: 9, y: 9).a == 0, "sin conexión el núcleo queda vacío")

        // Insignias: el disco se dibuja y el glifo se recorta (transparente).
        for esquina: E.Esquina in [.atencion, .duda, .cifra(2)] {
            let imagen = IconoBarra.imagen(E(esquina: esquina))
            precondition(color(imagen, x: 12.1, y: 14.3).a > 200, "la insignia \(esquina) se dibuja")
            precondition(color(imagen, x: 14.3, y: 14.3).a < 255 || color(imagen, x: 14.3, y: 13).a < 255,
                         "el glifo de \(esquina) se recorta")
        }
        precondition(color(IconoBarra.imagen(E(esquina: .atencion)), x: 14.3, y: 13).a == 0, "«!» recortado")

        // Encender empieza pequeño; apagar termina pequeño.
        precondition(color(IconoBarra.imagen(E(nucleo: .verde, transicion: .encender(0))), x: 10.5, y: 9).a == 0,
                     "el núcleo crece desde el centro")
        let primero = color(IconoBarra.imagen(E(transicion: .apagar(0))), x: 10.5, y: 9)
        precondition(primero.a > 250, "apagar empieza con el núcleo completo")
        precondition(IconoBarra.imagen(E(transicion: .apagar(0))).isTemplate == false, "se apaga en verde")

        precondition(IconoBarra.imagen(.conectado) !== IconoBarra.imagen(.conectado, oscuro: true),
                     "la versión con color se redibuja según la apariencia")
        precondition(IconoBarra.imagen(.desconectado) === IconoBarra.imagen(.desconectado, oscuro: true),
                     "las plantillas no dependen de la apariencia")
    }

    /// Relación de contraste WCAG entre dos colores sRGB de 0–255.
    static func relacion(_ a: (Int, Int, Int), _ b: (Double, Double, Double)) -> Double {
        func lineal(_ c: Double) -> Double { let c = c / 255; return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func luminancia(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * lineal(r) + 0.7152 * lineal(g) + 0.0722 * lineal(b) }
        let la = luminancia(Double(a.0), Double(a.1), Double(a.2)), lb = luminancia(b.0, b.1, b.2)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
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
