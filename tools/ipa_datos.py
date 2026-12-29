#!/usr/bin/env python3
"""Saca del IPA descifrado de CODM los textos que dicen cómo guarda la cuenta
de invitado y qué usa para apuntar, para no trabajar a ciegas.

Uso: tools/ipa_datos.py <codm.ipa> <carpeta de salida>
Escribe <carpeta>/datos.md y resume por pantalla.
"""
import os
import re
import sys
import zipfile

BINARIO = "Payload/cod.app/cod"
METADATA = "Payload/cod.app/Data/Managed/Metadata/global-metadata.dat"

CTA = ["guest", "account", "login", "sign in", "signin", "session", "token",
       "openudid", "idfv", "deviceid", "device_id", "device-id", "userid",
       "user_id", "playerid", "player_id", "keychain", "nsuserdefaults",
       "ksec", "com.activision", "callofduty", "auth", "uuid", "identif",
       "Library/Preferences", "Documents/", "Application Support", "Caches/"]
APUNTADO = ["aim assist", "aimassist", "aimbot", "autoaim", "recoil", "crosshair",
            "aimtarget", "aim locked", "aimlock", "bullet", "spread", "hitbox",
            "ads sens", "sensitivity", "fov"]

RE_STR = re.compile(rb"[\x20-\x7e]{5,}")


def leer(z, nombre, limite=400 * 1024 * 1024):
    try:
        info = z.getinfo(nombre)
    except KeyError:
        return b""
    with z.open(info) as f:
        return f.read(min(info.file_size, limite))


def buscar(blob, claves, tope=500):
    vistos = {}
    for m in RE_STR.finditer(blob):
        s = m.group().decode("latin-1", "ignore").strip()
        if len(s) > 160:
            continue
        low = s.lower()
        for k in claves:
            if k.lower() in low:
                vistos.setdefault(s, k)
                break
        if len(vistos) >= tope:
            break
    return vistos


def seccion(titulo, vistos, f):
    f.write("\n## %s (%d)\n\n" % (titulo, len(vistos)))
    for s, k in sorted(vistos.items(), key=lambda x: x[0].lower()):
        f.write("- `%s`  _(%s)_\n" % (s.replace("`", "'"), k))


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 1
    ipa, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    with zipfile.ZipFile(ipa) as z:
        nombres = z.namelist()
        print("entradas:", len(nombres))
        binario = leer(z, BINARIO)
        meta = leer(z, METADATA)
    print("binario %d MB, metadata %d MB" % (len(binario) >> 20, len(meta) >> 20))

    cta_bin = buscar(binario, CTA)
    cta_meta = buscar(meta, CTA)
    aim_bin = buscar(binario, APUNTADO, tope=300)
    aim_meta = buscar(meta, APUNTADO, tope=300)

    ruta = os.path.join(out, "datos.md")
    with open(ruta, "w", encoding="utf-8") as f:
        f.write("# Datos sacados del IPA (cuenta de invitado y apuntado)\n")
        f.write("\nBinario `%s` (%d MB) y `%s` (%d MB).\n" % (
            BINARIO, len(binario) >> 20, METADATA, len(meta) >> 20))
        seccion("Cuenta e invitado en el binario", cta_bin, f)
        seccion("Cuenta e invitado en global-metadata", cta_meta, f)
        seccion("Apuntado en el binario", aim_bin, f)
        seccion("Apuntado en global-metadata", aim_meta, f)
    print("escrito", ruta)
    print("cuenta: bin %d, meta %d | apuntado: bin %d, meta %d" % (
        len(cta_bin), len(cta_meta), len(aim_bin), len(aim_meta)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
