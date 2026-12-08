#!/usr/bin/env python3
"""Draw ThrowBack Client's app icon and write app/ThrowBack.icns for Mac OS X 10.5.

The icon is a glossy red globe, drawn here from scratch as SVG and rendered with
rsvg-convert (librsvg; on a modern Mac, `brew install librsvg`). Then:

  python3 -I tools/make-icon.py              # writes app/ThrowBack.icns
  python3 -I tools/make-icon.py --png DIR    # also keeps the rendered PNGs in DIR

16 and 32 px are drawn from simplified versions so they stay readable.

Modern iconutil writes element types Leopard can't read (ic04/ic05, ic07, ic11 and up),
so this script writes the .icns itself, using only the types 10.5 understands:
  is32+s8mk (16), il32+l8mk (32), it32+t8mk (128): 24-bit RGB, packed, with 8-bit masks
  ic08 (256), ic09 (512): JPEG 2000, as Leopard's own icons store them
The RGB of the packed types is not premultiplied, as in Leopard's own icons. JPEG 2000 is
made with sips (macOS only). Only the Python standard library is used otherwise.
"""
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "app", "ThrowBack.icns")

# ------------------------------------------------------------------------------------ art

PITCH = math.radians(22)     # north pole tipped toward the viewer
ROLL = math.radians(-20)     # and leaning to the right
SPIN = math.radians(14)      # meridians turned off-centre

# per drawing: centre x, centre y, radius, meridian step, parallels, line width,
# line opacity, rim width, floor shadow (rx factor, ry, opacity)
DETAIL = {
    "full": (256.0, 240.0, 214.0, 30, (-60, -30, 0, 30, 60), 5.0, 0.55, 3, (0.78, 22, 0.42)),
    "32": (256.0, 244.0, 230.0, 45, (-45, 0, 45), 16.0, 0.7, 14, (0.7, 12, 0.3)),
    "16": (256.0, 250.0, 242.0, 90, (0,), 32.0, 0.9, 28, (0, 0, 0)),
}


def globe_svg(detail):
    cx, cy, r, meridian_step, parallels, line_w, line_op, rim_w, floor = DETAIL[detail]

    def project(lon, lat):
        x = math.cos(lat) * math.sin(lon + SPIN)
        y = math.sin(lat)
        z = math.cos(lat) * math.cos(lon + SPIN)
        y, z = y * math.cos(PITCH) - z * math.sin(PITCH), y * math.sin(PITCH) + z * math.cos(PITCH)
        x, y = x * math.cos(ROLL) - y * math.sin(ROLL), x * math.sin(ROLL) + y * math.cos(ROLL)
        return cx + r * x, cy - r * y, z

    def front_runs(points):
        runs, cur = [], []
        for x, y, z in points:
            if z > 0:
                cur.append((x, y))
            elif cur:
                runs.append(cur)
                cur = []
        if cur:
            runs.append(cur)
        if len(runs) > 1 and points[0][2] > 0 and points[-1][2] > 0:
            runs = [runs[-1] + runs[0]] + runs[1:-1]      # a run that wraps past the start
        return runs

    n = 360
    circles = []
    for k in range(0, 180, meridian_step):            # each meridian with its opposite
        lon = math.radians(k)
        circles.append([project(lon if t < n // 2 else lon + math.pi,
                                math.radians(-90 + 360 * t / n) if t < n // 2
                                else math.radians(90 - 360 * (t - n // 2) / n))
                        for t in range(n + 1)])
    for lat in parallels:
        circles.append([project(math.radians(360 * t / n), math.radians(lat)) for t in range(n + 1)])
    lines = "".join('<path d="M' + " L".join(f"{x:.2f},{y:.2f}" for x, y in run) + '"/>'
                    for c in circles for run in front_runs(c))
    shadow_dy = 4 if detail == "full" else 0
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<defs>
  <filter id="soft" x="-30%" y="-60%" width="160%" height="220%"><feGaussianBlur stdDeviation="11"/></filter>
  <radialGradient id="body" cx="0.40" cy="0.30" r="0.78">
    <stop offset="0" stop-color="#ff6a52"/><stop offset="0.38" stop-color="#e2231f"/>
    <stop offset="0.78" stop-color="#9c0c10"/><stop offset="1" stop-color="#560307"/>
  </radialGradient>
  <radialGradient id="glow" cx="0.5" cy="0.98" r="0.62">
    <stop offset="0" stop-color="#ffb070" stop-opacity="0.85"/>
    <stop offset="0.55" stop-color="#ff6a3a" stop-opacity="0.25"/>
    <stop offset="1" stop-color="#ff6a3a" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="gloss" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#ffffff" stop-opacity="0.92"/>
    <stop offset="1" stop-color="#ffffff" stop-opacity="0.04"/>
  </linearGradient>
  <radialGradient id="fadeLimb" cx="{cx}" cy="{cy}" r="{r}" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fff"/><stop offset="0.7" stop-color="#fff"/>
    <stop offset="1" stop-color="#fff" stop-opacity="0.15"/>
  </radialGradient>
  <mask id="limb" maskUnits="userSpaceOnUse" x="0" y="0" width="512" height="512">
    <circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#fadeLimb)"/>
  </mask>
  <clipPath id="ball"><circle cx="{cx}" cy="{cy}" r="{r}"/></clipPath>
</defs>
<ellipse cx="{cx}" cy="{cy + r + 18}" rx="{r * floor[0]:.1f}" ry="{floor[1]}" fill="#000" opacity="{floor[2]}" filter="url(#soft)"/>
<circle cx="{cx}" cy="{cy + shadow_dy}" r="{r}" fill="#000" opacity="0.25" filter="url(#soft)"/>
<circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#body)"/>
<g clip-path="url(#ball)" mask="url(#limb)">
  <g fill="none" stroke="#5a0306" stroke-opacity="{line_op * 0.6:.2f}" stroke-width="{line_w}"
     stroke-linecap="round" transform="translate(0,{line_w * 0.45:.2f})">{lines}</g>
  <g fill="none" stroke="#ffa08c" stroke-opacity="{line_op}" stroke-width="{line_w}" stroke-linecap="round">{lines}</g>
</g>
<circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#glow)"/>
<ellipse cx="{cx}" cy="{cy - r * 0.50:.1f}" rx="{r * 0.70:.1f}" ry="{r * 0.44:.1f}" fill="url(#gloss)"/>
<circle cx="{cx}" cy="{cy}" r="{r - rim_w / 2:.1f}" fill="none" stroke="#3a0204" stroke-width="{rim_w}" stroke-opacity="0.85"/>
</svg>
'''


# ------------------------------------------------------------------------------- PNG in

def read_png_rgba(path):
    """Decode an 8-bit RGBA, non-interlaced PNG (what rsvg-convert writes)."""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: not a PNG")
    pos, idat = 8, b""
    while pos < len(data):
        length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if ctype == b"IHDR":
            w, h, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", body)
            if (depth, color, interlace) != (8, 6, 0):
                raise ValueError(f"{path}: need 8-bit RGBA, non-interlaced")
        elif ctype == b"IDAT":
            idat += body
        pos += 12 + length
    raw = zlib.decompress(idat)
    stride, bpp = w * 4, 4
    out = bytearray(stride * h)
    prev = bytearray(stride)
    for row in range(h):
        f = raw[row * (stride + 1)]
        line = bytearray(raw[row * (stride + 1) + 1:(row + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if f == 1:
                line[i] = (line[i] + a) & 0xFF
            elif f == 2:
                line[i] = (line[i] + b) & 0xFF
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 0xFF
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 0xFF
        out[row * stride:(row + 1) * stride] = line
        prev = line
    return w, h, bytes(out)


# ------------------------------------------------------------------------------ icns out

def pack_channel(data):
    """The icns run-length scheme: 0x00-0x7F = that many plus one literal bytes follow;
    0x80-0xFF = repeat the next byte (n - 125) times (3 to 130)."""
    out, i, n = bytearray(), 0, len(data)
    while i < n:
        run = 1
        while i + run < n and run < 130 and data[i + run] == data[i]:
            run += 1
        if run >= 3:
            out += bytes((run + 125, data[i]))
            i += run
            continue
        start = i
        while i < n and i - start < 128:
            if i + 2 < n and data[i] == data[i + 1] == data[i + 2]:
                break
            i += 1
        out.append(i - start - 1)
        out += data[start:i]
    return bytes(out)


def packed_rgb_and_mask(rgba):
    r, g, b, a = rgba[0::4], rgba[1::4], rgba[2::4], rgba[3::4]
    return pack_channel(r) + pack_channel(g) + pack_channel(b), a


def jpeg2000(png_path, tmp):
    out = os.path.join(tmp, os.path.basename(png_path) + ".jp2")
    subprocess.run(["sips", "-s", "format", "jp2", "-s", "formatOptions", "best",
                    png_path, "--out", out], check=True, stdout=subprocess.DEVNULL)
    data = open(out, "rb").read()
    if data[4:8] != b"jP  ":
        raise ValueError(f"{out}: sips did not write a JPEG 2000 file")
    return data


def write_icns(pngs, tmp, path):
    elements = []
    for size, rgb_type, mask_type in ((16, b"is32", b"s8mk"), (32, b"il32", b"l8mk"),
                                      (128, b"it32", b"t8mk")):
        w, h, rgba = read_png_rgba(pngs[size])
        assert (w, h) == (size, size), (pngs[size], w, h)
        rgb, mask = packed_rgb_and_mask(rgba)
        if rgb_type == b"it32":
            rgb = b"\0\0\0\0" + rgb
        elements += [(rgb_type, rgb), (mask_type, mask)]
    for size, kind in ((256, b"ic08"), (512, b"ic09")):
        elements.append((kind, jpeg2000(pngs[size], tmp)))
    body = b"".join(struct.pack(">4sI", t, len(d) + 8) + d for t, d in elements)
    with open(path, "wb") as f:
        f.write(struct.pack(">4sI", b"icns", len(body) + 8) + body)


def main():
    keep = None
    if len(sys.argv) == 3 and sys.argv[1] == "--png":
        keep = sys.argv[2]
    elif len(sys.argv) != 1:
        sys.exit(__doc__)
    if not shutil.which("rsvg-convert"):
        sys.exit("make-icon.py needs rsvg-convert (librsvg), e.g. `brew install librsvg`")
    tmp = tempfile.mkdtemp(prefix="throwback-icon.")
    try:
        pngs = {}
        for detail in ("full", "32", "16"):
            with open(os.path.join(tmp, f"globe-{detail}.svg"), "w") as f:
                f.write(globe_svg(detail))
        for size, detail in ((16, "16"), (32, "32"), (128, "full"), (256, "full"), (512, "full")):
            pngs[size] = os.path.join(tmp, f"ThrowBack-{size}.png")
            subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size),
                            os.path.join(tmp, f"globe-{detail}.svg"), "-o", pngs[size]], check=True)
        write_icns(pngs, tmp, OUT)
        if keep:
            os.makedirs(keep, exist_ok=True)
            for p in pngs.values():
                shutil.copy(p, keep)
        print(f"wrote {os.path.relpath(OUT, ROOT)} ({os.path.getsize(OUT)} bytes)")
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
