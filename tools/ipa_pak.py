#!/usr/bin/env python3
"""Mira por dentro de los .pak de CODM y del índice packorder.bin: cabecera,
marcas de UnityFS/compresión, cadenas de nombres de assets.

Uso: python3 tools/ipa_pak.py <ruta.ipa> <carpeta_salida>
"""
import os
import re
import sys
import zipfile

PRINTABLE = re.compile(rb"[\x20-\x7e]{6,}")
WANT = ("hud", "ammo", "minimap", "mini", "nameplate", "name_plate", "crosshair", "cross", "scope",
        "reddot", "red_dot", "marker", "hit", "aim", "fire", "joystick", "ads", "plate", "hp",
        "health", "enemy", "team", "score", "kill", "weapon", "bullet")


def hexdump(b, limit=192):
    out = []
    for i in range(0, min(len(b), limit), 16):
        chunk = b[i:i + 16]
        hx = " ".join("%02x" % c for c in chunk)
        tx = "".join(chr(c) if 32 <= c < 127 else "." for c in chunk)
        out.append("%06x  %-47s  %s" % (i, hx, tx))
    return out


def scan_pak(z, name, out_lines, sample_dir):
    info = z.getinfo(name)
    out_lines.append("### %s (%d B)" % (name.split("/")[-1], info.file_size))
    with z.open(name) as f:
        head = f.read(64)
        out_lines += ["```"] + hexdump(head) + ["```"]
        vals = None
        if len(head) >= 24:
            import struct
            vals = struct.unpack_from("<IIIIII", head, 8)
            out_lines.append("- campos: %s" % ", ".join(str(v) for v in vals))
            idx_off = vals[2]
            if 0 < idx_off < info.file_size:
                f.seek(max(0, idx_off - 64))
                blk = f.read(512)
                out_lines.append("- bytes en offset %d (índice?):" % idx_off)
                out_lines += ["```"] + hexdump(blk, 160) + ["```"]
                txt = [m.group().decode("ascii", "ignore") for m in PRINTABLE.finditer(blk)][:10]
                out_lines.append("- texto alrededor: %s" % ("; ".join(txt) or "ninguno"))
        f.seek(0)
        counts = {"UnityFS": 0, "Assets/": 0, "zstd": 0, "gzip": 0, "PK": 0}
        first_offsets = {}
        pos = 0
        chunk_size = 8 * 1024 * 1024
        prev_tail = b""
        while True:
            chunk = f.read(chunk_size)
            if not chunk:
                break
            data = prev_tail + chunk
            base = pos - len(prev_tail)
            for mark, key in ((b"UnityFS", "UnityFS"), (b"Assets/", "Assets/"),
                              (b"\x28\xb5\x2f\xfd", "zstd"), (b"\x1f\x8b\x08", "gzip"), (b"PK\x03\x04", "PK")):
                c = data.count(mark)
                counts[key] += c
                if c and key not in first_offsets:
                    first_offsets[key] = base + data.find(mark)
            prev_tail = data[-16:]
            pos += len(chunk)
        out_lines.append("- cuentas: %s" % ", ".join("%s=%d" % (k, v) for k, v in counts.items()))
        out_lines.append("- primeros offsets: %s" % ", ".join("%s@%d" % (k, v) for k, v in first_offsets.items()))
        if "UnityFS" in first_offsets:
            f.seek(first_offsets["UnityFS"])
            b = f.read(96)
            out_lines.append("- cabecera UnityFS:")
            out_lines += ["```"] + hexdump(b, 96) + ["```"]
        if vals and 0 < vals[2] < info.file_size:
            f.seek(vals[2])
            reg = f.read(4 * 1024 * 1024)
            strs = [m.group().decode("ascii", "ignore") for m in PRINTABLE.finditer(reg)]
            hits = [s for s in strs if any(k in s.lower() for k in WANT)]
            out_lines.append("- cadenas en la zona del índice: %d (útiles %d)" % (len(strs), len(hits)))
            for s in hits[:40]:
                out_lines.append("  - `%s`" % s[:140])
            open(os.path.join(sample_dir, "pak_strings_%s.txt" % name.split("/")[-1]), "w").write("\n".join(strs))
    out_lines.append("")


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    ipa, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    z = zipfile.ZipFile(ipa)
    names = z.namelist()
    md = ["# Dentro de los .pak y del índice", ""]

    order = next((n for n in names if n.endswith("packorder.bin")), None)
    if order:
        data = z.read(order)
        strs = [m.group().decode("ascii", "ignore") for m in PRINTABLE.finditer(data)]
        hits = [s for s in strs if any(k in s.lower() for k in WANT)]
        md.append("## packorder.bin (%d B)" % len(data))
        md.append("- cadenas: %d, con palabras útiles: %d" % (len(strs), len(hits)))
        for s in hits[:120]:
            md.append("- `%s`" % s[:140])
        md.append("- muestra: %s" % ("; ".join(strs[:20])))
        md.append("")
        open(os.path.join(out, "packorder_strings.txt"), "w").write("\n".join(strs))

    for n in [x for x in names if x.endswith(".pak")]:
        scan_pak(z, n, md, out)

    open(os.path.join(out, "pak.md"), "w").write("\n".join(md))
    print("\n".join(md[:160]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
