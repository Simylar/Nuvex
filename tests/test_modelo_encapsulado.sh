#!/usr/bin/env bash
# VPNModel reparte sus operaciones en VPNModel+*.swift. Swift no permite que
# esas extensiones usen miembros `private` de otro archivo, así que el estado
# interno del modelo es visible en todo el módulo. Esta prueba conserva la
# regla anterior: fuera del modelo nadie lee el estado que era privado, nadie
# escribe el que era de solo lectura y nadie llama a sus pasos internos.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT" <<'EOF'
import pathlib, re, sys

raiz = pathlib.Path(sys.argv[1])
# Antes `private`: ni se leen ni se escriben fuera del modelo.
privados = """anunciosProgramados autoriasPendientes caidasAnotadas comprobandoEstados
conexionPendiente consultasIniciadas contadorDesconexiones cuentaGmailConectada desenlacesGoogle
episodioReconciliacion estadosAnunciados fijandoAviso generacionConsultada generacionRecuperacion
generacionRed iniciosGoogle intentosDesconexion intentosIniciados lecturaPorConfirmar
notificarDesconexion ofertasGmail permiteRecuperacion reconciliacionProgramada
reconexionesDesdeAviso recuperacion redDisponible refrescoPendiente revisionEstado
sinCodigoPorConfirmar timer usosCorreo
agotarConfirmacionSiNoAparece anunciarCambiosImportantes aplicarGuardado confirmarConexionExterna
finalizarRefresco iniciarConexion notificarCaidaSiHaceFalta programarAnuncios
programarComprobacion programarRecuperacion""".split()
# Antes `private(set)`: se leen, pero solo el modelo los cambia.
soloLectura = """accionAviso autorias caidas cancelacionesSinConfirmar canceladas cancelando
cargandoConfiguracion comprobacionVisible configuracionCargada consultaAplicada
consultasTerminadas datosMasNuevos desconectando desconexionesAtascadas errorCargaConfiguracion
esperandoCodigo guardadosIniciados reconciliando recuperando refrescando vinculos
vinculosPorRegistrar""".split()

# Solo se vigilan los accesos a través de una referencia al modelo, aunque el
# acceso ocupe varias líneas.
receptor = r"(?:modelo|model|m|vpnModel|self\s*\.\s*modelo)"
miembro = lambda nombres: r"\s*\??\s*\.\s*(" + "|".join(nombres) + r")\b"
lectura = re.compile(r"(?<![\w.])" + receptor + miembro(privados))
# Mutadores: los de la biblioteca estándar y cualquier `mutating func` de Nuvex.
mutadores = set("""insert remove removeValue removeAll removeFirst removeLast removeSubrange update
updateValue append formUnion formIntersection formSymmetricDifference subtract toggle sort
reverse shuffle merge popFirst popLast replaceSubrange swapAt""".split())
for fuente in (raiz / "Nuvex/Sources").rglob("*.swift"):
    mutadores.update(re.findall(r"\bmutating\s+func\s+(\w+)", fuente.read_text(encoding="utf-8")))
mutacion = (r"\s*(?:=(?!=)|[-+*/%&|^]+=|(?:\[[^\]]*\]\s*)?=(?!=)|\s*\.\s*(?:"
            + "|".join(sorted(mutadores)) + r")\b|(?:\[[^\]]*\]|\.\w+)+\s*(?:=(?!=)|[-+*/%&|^]+=))")
escritura = re.compile(r"(?<![\w.$&])" + receptor + miembro(soloLectura) + mutacion)
# Un binding (`$modelo.x`) o un `inout` (`&modelo.x`) también permiten cambiarlo.
referencia = re.compile(r"(?<![&\w])[$&]" + receptor + miembro(soloLectura))

def sinComentarios(texto):
    """Quita comentarios y cadenas conservando los saltos de línea."""
    def blanco(m): return re.sub(r"[^\n]", " ", m.group(0))
    return re.sub(r'/\*.*?\*/|//[^\n]*|"""(?:.|\n)*?"""|"(?:\\.|[^"\\\n])*"', blanco, texto, flags=re.S)

fallos = []
fuentes = sorted((raiz / "Nuvex/Sources/Nuvex").glob("*.swift")) + sorted((raiz / "Nuvex/Tests").glob("*.swift"))
for archivo in fuentes:
    if archivo.name == "VPNModel.swift" or archivo.name.startswith("VPNModel+"):
        continue
    codigo = sinComentarios(archivo.read_text(encoding="utf-8"))
    for patron, motivo in ((lectura, "usa estado interno"), (escritura, "modifica estado de solo lectura"),
                           (referencia, "expone para modificar estado de solo lectura")):
        for c in patron.finditer(codigo):
            numero = codigo.count("\n", 0, c.start()) + 1
            fallos.append(f"{archivo.relative_to(raiz)}:{numero}: {motivo} de VPNModel: {c.group(1)}")

if fallos:
    print("\n".join(fallos), file=sys.stderr)
    print("Usa las operaciones del modelo (o un gancho ...DeMuestra) en lugar de tocar su estado.", file=sys.stderr)
    sys.exit(1)
print(f"Estado interno de VPNModel protegido ({len(privados) + len(soloLectura)} miembros, {len(fuentes)} archivos)")
EOF
