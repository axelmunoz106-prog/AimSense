#!/usr/bin/env python3
"""Segunda pasada sobre el IPA de CODM: nombres de clases y símbolos, objetos de
los assets de recursos y contenedores de los bundles, filtrando lo útil para
AimSense.

Uso: python3 tools/ipa_deep.py <ruta.ipa> <carpeta_salida>
"""
import os
import re
import sys
import time
import zipfile

KEY = [
    "aim", "hud", "minimap", "mini_map", "ammo", "reload", "nameplate", "name_plate",
    "plate", "crosshair", "scope", "enemy", "marker", "outline", "highlight",
    "hitmarker", "hit_marker", "scoreboard", "sensitivity", "fov", "joystick",
    "red_dot", "reddot", "hit_feedback", "fire", "ads", "iron_sight", "damage",
    "target", "lock", "recoil", "spread", "spray", "enemy_color", "team_color",
    "safe_area", "resolution", "quality", "graphics", "long_shot", "kill_feed",
    "compass", "radar", "health", "armor", "score", "battle_royale", "multiplayer",
    "practice", "training", "sandbox", "gamemode", "game_mode",
]
PRINTABLE = re.compile(rb"[\x20-\x7e]{4,}")


def kw(text):
    low = text.lower()
    return any(k in low for k in KEY)


def fmt(size):
    for u in ("B", "KB", "MB", "GB"):
        if size < 1024 or u == "GB":
            return "%.1f %s" % (size, u) if u != "B" else "%d B" % size
        size /= 1024.0
    return str(size)


def metadata_tokens(data, limit=400):
    """La tabla de cadenas de IL2CPP termina cada nombre en 0: se sacan tokens
    limpios (sin los bloques concatenados de literales)."""
    hits = []
    seen = set()
    for m in PRINTABLE.finditer(data):
        raw = m.group()
        for part in raw.split(b"\x00"):
            if len(part) < 4 or len(part) > 90:
                continue
            s = part.decode("ascii", "ignore").strip()
            if not s or s in seen:
                continue
            if kw(s):
                seen.add(s)
                hits.append(s)
                if len(hits) >= limit:
                    return hits
    return hits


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
    names = z.namelist()
    app = next((n.split("/")[0] + "/" + n.split("/")[1] + "/" for n in names
                if n.startswith("Payload/") and n.count("/") >= 2 and n.split("/")[1].endswith(".app")), None)
    w("# Análisis a fondo del IPA de CODM")
    w("")
    if not app:
        w("Sin Payload/*.app")
        open(os.path.join(out, "deep.md"), "w").write("\n".join(md))
        return 0

    # 1) Info.plist del juego -> defaults de orientación
    w("## Orientación y arranque")
    try:
        import plistlib
        info = plistlib.loads(z.read(app + "Info.plist"))
        for k in ("UISupportedInterfaceOrientations", "UIRequiresFullScreen",
                  "UIStatusBarHidden", "UIViewControllerBasedStatusBarAppearance",
                  "LSRequiresIPhoneOS", "UILaunchStoryboardName"):
            if k in info:
                w("- %s: `%s`" % (k, info[k]))
    except Exception as e:
        w("- error plist: %s" % e)
    w("")

    # 2) lproj en/es presentes
    w("## Localización")
    lp = sorted({n.split("/")[-1] for n in names if n.startswith(app) and ".lproj/" in n})
    w("- archivos de idioma: %s" % ", ".join(lp[:40]))
    for lang in ("en.lproj", "es.lproj", "Base.lproj"):
        files = [n for n in names if "/%s/" % lang in n and n.startswith(app)]
        if files:
            w("- %s: %s" % (lang, ", ".join("%s (%s)" % (n.split("/")[-1], fmt(z.getinfo(n).file_size)) for n in files[:12])))
    w("")

    # 3) Tokens de global-metadata.dat
    meta = next((n for n in names if n.endswith("global-metadata.dat")), None)
    if meta:
        t0 = time.time()
        data = z.read(meta)
        toks = metadata_tokens(data, limit=500)
        todo = [t for t in toks if any(k in t.lower() for k in ("aim", "hud", "minimap", "ammo", "nameplate", "crosshair", "scope", "sensitivity", "recoil", "hitmarker", "marker", "reddot", "red_dot", "joystick", "fov"))]
        w("## Nombres de IL2CPP (global-metadata.dat, %.0f s)" % (time.time() - t0))
        w("- tokens con palabras clave: %d (los más directos: %d)" % (len(toks), len(todo)))
        for t in todo[:220]:
            w("- `%s`" % t)
        w("")
        open(os.path.join(ext, "metadata_tokens.txt"), "w").write("\n".join(todo))

    # 4) SymbolMap
    sym = next((n for n in names if n.endswith("SymbolMap-64")), None)
    if sym:
        data = z.read(sym)
        syms = sorted({m.group().decode("ascii", "ignore") for m in PRINTABLE.finditer(data) if kw(m.group().decode("ascii", "ignore"))})
        w("## SymbolMap-64 (%d coincidencias)" % len(syms))
        for s in syms[:200]:
            w("- `%s`" % s[:150])
        w("")
        open(os.path.join(ext, "symbolmap.txt"), "w").write("\n".join(syms))

    # 5) Objetos de los assets de recursos y bundles, con UnityPy
    w("## Objetos de assets (UnityPy)")
    try:
        import UnityPy
    except Exception as e:
        w("- UnityPy no disponible: %s" % e)
        UnityPy = None
    targets = []
    for n in names:
        if n.startswith(app + "Data/") and (
                n.endswith("resources.assets") or n.endswith("globalgamemanagers.assets")
                or n.endswith(".pak") or n.endswith(".bundle") or n.endswith(".assets")):
            targets.append(n)
    w("- archivos candidatos: %d" % len(targets))
    for n in targets[:20]:
        info = z.getinfo(n)
        if info.file_size > 3 * 1024 * 1024 * 1024:
            w("- %s — %s (demasiado grande, se salta)" % (n[len(app):], fmt(info.file_size)))
            continue
        t0 = time.time()
        tmp = os.path.join(out, "_tmp_" + os.path.basename(n))
        hits = []
        try:
            with z.open(n) as src, open(tmp, "wb") as dst:
                while True:
                    b = src.read(1 << 20)
                    if not b:
                        break
                    dst.write(b)
            env = UnityPy.load(tmp)
            cnt = 0
            for obj in env.objects:
                cnt += 1
                try:
                    nm = obj.peek_name() if hasattr(obj, "peek_name") else None
                except Exception:
                    nm = None
                if nm and kw(nm):
                    hits.append((nm, obj.type.name))
                if cnt > 40000:
                    break
            cont = []
            try:
                cont = [k for k in env.container.keys() if kw(k)]
            except Exception:
                pass
            w("- %s — %s, %d objetos, %d nombres útiles, %d contenedores útiles (%.0f s)"
              % (n[len(app):], fmt(info.file_size), cnt, len(hits), len(cont), time.time() - t0))
            for nm, tp in hits[:60]:
                w("  - %s (%s)" % (nm, tp))
            for k in cont[:60]:
                w("  - contenedor: %s" % k)
        except Exception as e:
            w("- %s — error: %s (%.0f s)" % (n[len(app):], e, time.time() - t0))
        finally:
            try:
                os.remove(tmp)
            except Exception:
                pass
    w("")
    open(os.path.join(out, "deep.md"), "w").write("\n".join(md))
    print("\n".join(md[:160]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
