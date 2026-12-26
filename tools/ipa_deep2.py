#!/usr/bin/env python3
"""Tercera pasada sobre el IPA de CODM: nombres de clases de MonoScript
relacionados con HUD/mira/objetivo, cabeceras de los bundles .pak y de los
archivos de datos raros (0db.bytes, SymbolMap) para ver su formato.

Uso: python3 tools/ipa_deep2.py <ruta.ipa> <carpeta_salida>
"""
import os
import re
import sys
import zipfile

PRINTABLE = re.compile(rb"[\x20-\x7e]{4,}")
WANT = [
    "aim", "crosshair", "cross_hair", "nameplate", "name_plate", "plate",
    "marker", "minimap", "mini_map", "ammo", "reload", "recoil", "scope", "sight",
    "target", "joystick", "hud", "sensitiv", "fov", "outline", "enemy", "teamcolor",
    "team_color", "healthbar", "health_bar", "hitmarker", "hit_marker", "hitfeedback",
    "safearea", "safe_area", "notch", "resolution", "graphic", "quality", "frame_rate",
    "framerate", "gyro", "touch", "control", "autofire", "auto_fire", "ads", "spray",
    "bullet", "weapon", "camera", "lockon", "lock_on", "locktarget", "tracking",
]


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    ipa, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    z = zipfile.ZipFile(ipa)
    names = z.namelist()
    app = next((n.split("/")[0] + "/" + n.split("/")[1] + "/" for n in names
                if n.startswith("Payload/") and n.count("/") >= 2 and n.split("/")[1].endswith(".app")), None)
    md = []
    w = md.append
    w("# Tercera pasada: clases, bundles y datos")
    w("")

    def hit(s):
        low = s.lower()
        return any(k in low for k in WANT)

    # 1) MonoScript de globalgamemanagers.assets: lista completa filtrada
    ggm = next((n for n in names if n.endswith("globalgamemanagers.assets")), None)
    if ggm:
        data = z.read(ggm)
        toks = sorted({m.group().decode("ascii", "ignore") for m in PRINTABLE.finditer(data) if hit(m.group().decode("ascii", "ignore"))})
        w("## Clases (MonoScript) en globalgamemanagers.assets: %d con palabras clave" % len(toks))
        for t in toks[:600]:
            w("- `%s`" % t[:120])
        w("")
        open(os.path.join(out, "clases.txt"), "w").write("\n".join(toks))

    # 2) Cabeceras de los .pak
    paks = [n for n in names if n.endswith(".pak")]
    w("## Bundles .pak (%d)" % len(paks))
    for n in paks:
        info = z.getinfo(n)
        with z.open(n) as f:
            head = f.read(64)
        txt = "".join(chr(b) if 32 <= b < 127 else "." for b in head)
        w("- %s — %s" % (n.split("/")[-1], info.file_size))
        w("  - cabecera: `%s`" % txt)
        w("  - hex: `%s`" % head[:32].hex())
    w("")

    # 3) 0db.bytes
    db = next((n for n in names if n.lower().endswith("0db.bytes")), None)
    if db:
        info = z.getinfo(db)
        with z.open(db) as f:
            head = f.read(4096)
        w("## 0db.bytes (%d B)" % info.file_size)
        w("- cabecera: `%s`" % "".join(chr(b) if 32 <= b < 127 else "." for b in head[:200]))
        hits = sorted({m.group().decode("ascii", "ignore") for m in PRINTABLE.finditer(head) if hit(m.group().decode("ascii", "ignore"))})
        w("- coincidencias en la cabecera: %s" % (", ".join(hits[:30]) or "ninguna"))
        w("")

    # 4) SymbolMap
    sym = next((n for n in names if "SymbolMap" in n), None)
    if sym:
        with z.open(sym) as f:
            head = f.read(512)
        w("## SymbolMap")
        w("- cabecera: `%s`" % "".join(chr(b) if 32 <= b < 127 else "." for b in head[:200]))
        w("")

    # 5) Archivos de datos con nombre corto en Data/Raw (posibles configs)
    small = [n for n in names if n.startswith(app + "Data/Raw/") and z.getinfo(n).file_size < 3 * 1024 * 1024
             and not n.lower().endswith((".wem", ".bnk", ".mp3", ".mp4"))]
    w("## Archivos pequeños en Data/Raw (%d)" % len(small))
    for n in small[:60]:
        w("- %s (%d B)" % (n[len(app):], z.getinfo(n).file_size))
    w("")

    open(os.path.join(out, "deep2.md"), "w").write("\n".join(md))
    print("\n".join(md[:200]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
