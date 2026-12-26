#!/usr/bin/env python3
"""Escanea un IPA descifrado de CODM y saca la información útil para AimSense.

Uso: python3 tools/ipa_scan.py <ruta.ipa> <carpeta_salida>

Genera <carpeta_salida>/hallazgos.md y <carpeta_salida>/extractos/ con los
archivos pequeños relevantes (Info.plist, cadenas de localización, configs).
Solo usa la biblioteca estándar de Python.
"""
import os
import plistlib
import re
import sys
import zipfile
from collections import Counter

KEYWORDS = [
    "hud", "minimap", "mini_map", "ammo", "reload", "nameplate", "name_plate",
    "crosshair", "scope", "enemy", "marker", "outline", "highlight", "hitmarker",
    "scoreboard", "sensitivity", "field_of_view", "fov", "joystick", "aim",
    "red_dot", "reddot", "health", "weapon", "battle_royale", "multiplayer",
    "fire_button", "auto_fire", "ads", "iron_sight", "damage_text", "kill_feed",
]
TEXT_EXT = (".json", ".xml", ".csv", ".txt", ".yaml", ".yml", ".ini", ".cfg", ".plist")
MAX_EXTRACT_PER_FILE = 2 * 1024 * 1024
MAX_EXTRACT_TOTAL = 30 * 1024 * 1024
PRINTABLE = re.compile(rb"[\x20-\x7e]{5,}")
UTF16 = re.compile(rb"(?:[\x20-\x7e]\x00){5,}")


def kw_hit(name):
    low = name.lower()
    return [k for k in KEYWORDS if k in low]


def fmt_size(n):
    for u in ("B", "KB", "MB", "GB"):
        if n < 1024 or u == "GB":
            return "%.1f %s" % (n, u) if u != "B" else "%d B" % n
        n /= 1024.0
    return str(n)


def dump_plist(data):
    try:
        p = plistlib.loads(data)
    except Exception as e:
        return {"_error": str(e)}
    if isinstance(p, dict):
        out = {}
        for k, v in p.items():
            if isinstance(v, (bytes, bytearray)):
                out[k] = "<%d bytes>" % len(v)
            elif isinstance(v, list) and len(v) > 20:
                out[k] = v[:20] + ["... %d más" % (len(v) - 20)]
            else:
                out[k] = v
        return out
    return {"_tipo": type(p).__name__}


def read_strings(data):
    """Devuelve un dict clave->texto de un archivo .strings (texto o binario)."""
    if data[:6] == b"bplist":
        try:
            p = plistlib.loads(data)
            return p if isinstance(p, dict) else {}
        except Exception:
            return {}
    text = None
    for enc in ("utf-8-sig", "utf-16", "latin-1"):
        try:
            text = data.decode(enc)
            break
        except Exception:
            continue
    if text is None:
        return {}
    pairs = re.findall(r'"((?:[^"\]|\.)*)"\s*=\s*"((?:[^"\]|\.)*)"\s*;', text)
    if pairs:
        return {a: b for a, b in pairs}
    lines = [l.strip().strip('"') for l in text.splitlines() if l.strip() and not l.strip().startswith(("/*", "//"))]
    return {l: l for l in lines[:500]}


def interesting_strings(data, limit=400):
    found = []
    seen = set()

    def add(s):
        if s in seen or len(found) >= limit:
            return
        low = s.lower()
        if any(k in low for k in KEYWORDS):
            seen.add(s)
            found.append(s[:160])

    for m in PRINTABLE.finditer(data):
        add(m.group().decode("ascii", "ignore"))
    for m in UTF16.finditer(data):
        add(m.group().decode("utf-16le", "ignore"))
    return found


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    ipa, out = sys.argv[1], sys.argv[2]
    ext = os.path.join(out, "extractos")
    os.makedirs(ext, exist_ok=True)
    md = []
    w = md.append

    z = zipfile.ZipFile(ipa)
    infos = z.infolist()
    total = sum(i.file_size for i in infos)
    w("# Hallazgos del IPA de CODM")
    w("")
    w("- IPA: `%s` (%s comprimido, %s descomprimido, %d entradas)"
      % (os.path.basename(ipa), fmt_size(os.path.getsize(ipa)), fmt_size(total), len(infos)))
    w("")

    # --- Estructura general ---
    roots = Counter()
    for i in infos:
        parts = i.filename.split("/")
        roots["/".join(parts[:3]) if len(parts) > 3 else i.filename] += i.file_size
    w("## Carpetas más pesadas")
    for k, v in roots.most_common(15):
        w("- %s — %s" % (k, fmt_size(v)))
    w("")

    app_prefix = next((i.filename.split("/")[1] for i in infos
                       if i.filename.startswith("Payload/") and i.filename.count("/") >= 2
                       and i.filename.split("/")[1].endswith(".app")), None)
    if not app_prefix:
        w("No se encontró Payload/*.app")
        open(os.path.join(out, "hallazgos.md"), "w").write("\n".join(md))
        return 0
    app = "Payload/%s/" % app_prefix

    # --- Info.plist ---
    w("## Info.plist de la app")
    try:
        info = dump_plist(z.read(app + "Info.plist"))
        for k in ("CFBundleIdentifier", "CFBundleName", "CFBundleShortVersionString",
                  "CFBundleVersion", "MinimumOSVersion", "UISupportedInterfaceOrientations",
                  "UISupportedInterfaceOrientations~ipad", "UIRequiresFullScreen",
                  "UIRequiredDeviceCapabilities", "CFBundleURLTypes", "UIDeviceFamily",
                  "UIStatusBarHidden", "UIViewControllerBasedStatusBarAppearance"):
            if k in info:
                w("- **%s**: `%s`" % (k, info[k]))
        open(os.path.join(ext, "Info.plist.json"), "w").write(
            __import__("json").dumps(info, indent=1, default=str))
    except Exception as e:
        w("- error: %s" % e)
    w("")

    # --- Extensiones ---
    plugs = sorted({i.filename.split("/")[3] for i in infos
                    if i.filename.startswith(app + "PlugIns/") and i.filename.count("/") >= 4
                    and i.filename.split("/")[3].endswith(".appex")})
    w("## Extensiones")
    for p in plugs:
        w("- %s" % p)
        try:
            pi = dump_plist(z.read(app + "PlugIns/%s/Info.plist" % p))
            for k in ("CFBundleIdentifier", "NSExtension"):
                if k in pi:
                    w("  - %s: `%s`" % (k, pi[k]))
        except Exception as e:
            w("  - sin Info.plist: %s" % e)
    if not plugs:
        w("- ninguna")
    w("")

    # --- Localización ---
    lproj = [i for i in infos if ".lproj/" in i.filename]
    w("## Localización (%d archivos en .lproj)" % len(lproj))
    strings_hits = {}
    for i in lproj:
        base = os.path.basename(i.filename)
        if base.endswith(".strings") and any(x in i.filename for x in ("en.lproj", "es.lproj", "Base.lproj")):
            try:
                d = read_strings(z.read(i.filename))
            except Exception:
                continue
            sel = {k: v for k, v in d.items() if kw_hit(k) or kw_hit(v)}
            if sel:
                strings_hits[i.filename] = sel
    if strings_hits:
        for f, d in strings_hits.items():
            w("- `%s`: %d cadenas útiles" % (f, len(d)))
            for k in list(d)[:25]:
                w("  - `%s` = `%s`" % (k[:60], str(d[k])[:80]))
        open(os.path.join(ext, "strings.txt"), "w").write(
            "\n".join("[%s]\n%s = %s" % (f, k, v) for f, d in strings_hits.items() for k, v in d.items()))
    else:
        w("- sin .strings de texto con palabras clave (pueden estar dentro de los assets de Unity)")
    w("")

    # --- Datos de Unity ---
    data = [i for i in infos if i.filename.startswith(app + "Data/")]
    w("## Datos del juego (Data/)")
    w("- archivos: %d, total %s" % (len(data), fmt_size(sum(i.file_size for i in data))))
    exts = Counter(os.path.splitext(i.filename)[1].lower() for i in data)
    w("- por extensión: %s" % ", ".join("%s×%d" % (k or "(sin)", v) for k, v in exts.most_common(12)))
    w("")
    w("### Archivos de Unity más pesados")
    for i in sorted(data, key=lambda x: -x.file_size)[:15]:
        w("- %s — %s" % (i.filename[len(app):], fmt_size(i.file_size)))
    w("")
    named = [i for i in data if kw_hit(i.filename.split("/")[-1])]
    w("### Nombres de asset con palabras clave (%d)" % len(named))
    for i in named[:80]:
        w("- %s — %s" % (i.filename[len(app):], fmt_size(i.file_size)))
    w("")

    # --- Configs de texto ---
    text_cfg = [i for i in data if os.path.splitext(i.filename)[1].lower() in TEXT_EXT
                and i.file_size <= MAX_EXTRACT_PER_FILE]
    w("## Configuraciones de texto (%d candidatas)" % len(text_cfg))
    extracted = 0
    budget = MAX_EXTRACT_TOTAL
    for i in sorted(text_cfg, key=lambda x: -x.file_size):
        if extracted >= 40 or budget <= 0:
            break
        rel = i.filename[len(app):].replace("/", "_")
        dst = os.path.join(ext, "data_" + rel)
        try:
            b = z.read(i.filename)
        except Exception:
            continue
        open(dst, "wb").write(b)
        budget -= len(b)
        extracted += 1
        hits = interesting_strings(b[:200000], limit=40) if i.filename.endswith((".json", ".xml", ".txt", ".csv", ".ini", ".cfg")) else []
        w("- `%s` (%s)%s" % (i.filename[len(app):], fmt_size(i.file_size),
                             (" — " + "; ".join(hits[:6])) if hits else ""))
    w("")

    # --- global-metadata.dat (IL2CPP) ---
    meta = next((i for i in data if i.filename.endswith("global-metadata.dat")), None)
    if meta:
        w("## global-metadata.dat")
        w("- %s" % fmt_size(meta.file_size))
        try:
            b = z.read(meta.filename)
            hits = interesting_strings(b, limit=300)
            w("- cadenas con palabras clave: %d" % len(hits))
            for h in hits[:120]:
                w("  - `%s`" % h)
            open(os.path.join(ext, "metadata_strings.txt"), "w").write("\n".join(hits))
        except Exception as e:
            w("- error leyendo: %s" % e)
        w("")
    else:
        w("## global-metadata.dat: no encontrado")
        w("")

    open(os.path.join(out, "hallazgos.md"), "w").write("\n".join(md))
    print("\n".join(md[:120]))
    print("...\nEscrito en", os.path.join(out, "hallazgos.md"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
