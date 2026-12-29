#!/usr/bin/env python3
"""Saca del IPA lo que necesita Il2CppDumper y, después, filtra su volcado
para quedarse con las clases y offsets que tocan la mira.

Uso:
  tools/il2cpp_clases.py saca <codm.ipa> <carpeta dump>
  tools/il2cpp_clases.py filtra <dump.cs> <salida.md>
"""
import os
import re
import struct
import sys
import zipfile

BINARIO = "Payload/cod.app/cod"
METADATA = "Payload/cod.app/Data/Managed/Metadata/global-metadata.dat"
CLAVES = re.compile(r"(Aim|Recoil|Crosshair|Sight|Fov|Target|Weapon|Bullet|Player|Actor|Avatar|Camera|Enemy|Hitbox)")


def saca(ipa, destino):
    os.makedirs(destino, exist_ok=True)
    with zipfile.ZipFile(ipa) as z:
        b = z.read(BINARIO)
        if b[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
            _, _, off, size, _ = struct.unpack(">iiIII", b[8:28])
            b = b[off:off + size]
        with open(os.path.join(destino, "cod"), "wb") as f:
            f.write(b)
        with open(os.path.join(destino, "global-metadata.dat"), "wb") as f:
            f.write(z.read(METADATA))
    print("extraido a", destino, len(b) >> 20, "MB")


def filtra(dump, salida):
    with open(dump, encoding="utf-8", errors="ignore") as f:
        lineas = f.readlines()
    bloques = []
    i = 0
    while i < len(lineas):
        ln = lineas[i]
        if " class " in ln and CLAVES.search(ln) and not ln.lstrip().startswith("//"):
            j = i
            bloque = []
            while j < len(lineas):
                bloque.append(lineas[j])
                if lineas[j].rstrip() == "}":
                    break
                j += 1
            bloques.append("".join(bloque))
            i = j + 1
            continue
        i += 1
    texto = "".join(bloques)
    with open(salida, "w", encoding="utf-8") as g:
        g.write("# Clases del volcado IL2CPP que tocan la mira (%d)\n\n```cs\n" % len(bloques))
        g.write(texto[:400000])
        g.write("\n```\n")
    print("filtradas", len(bloques), "clases,", len(texto) >> 10, "KB")


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        return 1
    if sys.argv[1] == "saca":
        saca(sys.argv[2], sys.argv[3])
    elif sys.argv[1] == "filtra":
        filtra(sys.argv[2], sys.argv[3])
    else:
        print(__doc__)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
