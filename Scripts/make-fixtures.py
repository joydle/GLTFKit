#!/usr/bin/env python3
"""Generate GLTFKit's sample models from code, so every byte in the repo is ours to license.

Writes two plain (uncompressed) GLBs:

  shapes.glb  a textured crate, a gold sphere, a plastic sphere and an emissive ring:
              PBR materials, an embedded PNG, a REPEAT sampler
  rig.glb     a skinned, animated tentacle whose vertices are stored in centimetres and whose
              inverse bind matrices scale them to metres, as a quantized rig does. Its
              bind-pose box is 100x what is drawn, which is what SceneBounds exists for.
              Two clips, "Wave" first and "Idle" second: the loader must pick Idle.

Scripts/make-fixtures.sh turns these into the Draco / meshopt / WebP / KTX2 variants.
Standard library only.
"""
import json
import math
import struct
import sys
import zlib
from pathlib import Path

# ── PNG ──────────────────────────────────────────────────────────────────────


def png(width, height, pixel):
    """RGBA8 PNG; `pixel(x, y)` returns (r, g, b, a) in 0..255."""
    rows = bytearray()
    for y in range(height):
        rows.append(0)  # filter: none
        for x in range(width):
            rows.extend(pixel(x, y))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))


def tiles_texture():
    """Warm tiles with mortar lines: reads as a texture at a glance, and its colours are
    distinct enough that a broken transcode (KTX2) shows."""
    palette = [(214, 112, 64), (232, 176, 72), (86, 156, 148), (60, 96, 140), (196, 84, 96)]
    size, cells = 256, 4

    def pixel(x, y):
        cx, cy = x * cells // size, y * cells // size
        lx, ly = (x * cells) % size, (y * cells) % size
        if lx < 6 or ly < 6:
            return (40, 34, 30, 255)
        r, g, b = palette[(cx * 3 + cy * 2) % len(palette)]
        shade = 0.85 + 0.15 * ((lx + ly) / (2 * size))
        return (int(r * shade), int(g * shade), int(b * shade), 255)

    return png(size, size, pixel)


def bands_texture():
    """Vertical colour ramp with darker rings, for the tentacle."""
    width, height = 16, 256

    def pixel(x, y):
        t = y / (height - 1)
        r, g, b = (int(70 + 160 * t), int(40 + 60 * t), int(150 - 60 * t))
        if (y // 16) % 2 == 0:
            r, g, b = int(r * 0.78), int(g * 0.78), int(b * 0.78)
        return (r, g, b, 255)

    return png(width, height, pixel)


# ── GLB writer ───────────────────────────────────────────────────────────────


class GLB:
    def __init__(self):
        self.bin = bytearray()
        self.doc = {"asset": {"version": "2.0", "generator": "GLTFKit make-fixtures.py"},
                    "bufferViews": [], "accessors": []}

    def view(self, data, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        view = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            view["target"] = target
        self.bin.extend(data)
        self.doc["bufferViews"].append(view)
        return len(self.doc["bufferViews"]) - 1

    def accessor(self, values, kind, component, target=None, minmax=False, normalized=False):
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[kind]
        fmt = {5126: "f", 5123: "H", 5121: "B"}[component]
        flat = [v for item in values for v in (item if isinstance(item, (list, tuple)) else [item])]
        data = struct.pack("<%d%s" % (len(flat), fmt), *flat)
        accessor = {"bufferView": self.view(data, target), "componentType": component,
                    "count": len(flat) // width, "type": kind}
        if normalized:
            accessor["normalized"] = True
        if minmax:
            columns = [flat[i::width] for i in range(width)]
            accessor["min"] = [min(c) for c in columns]
            accessor["max"] = [max(c) for c in columns]
        self.doc["accessors"].append(accessor)
        return len(self.doc["accessors"]) - 1

    def image(self, data):
        self.doc.setdefault("images", []).append(
            {"bufferView": self.view(data), "mimeType": "image/png"})
        self.doc.setdefault("samplers", [{"magFilter": 9729, "minFilter": 9987,
                                          "wrapS": 10497, "wrapT": 10497}])
        self.doc.setdefault("textures", []).append(
            {"source": len(self.doc["images"]) - 1, "sampler": 0})
        return len(self.doc["textures"]) - 1

    def mesh(self, positions, normals, uvs, indices, material, extra=None):
        attributes = {
            "POSITION": self.accessor(positions, "VEC3", 5126, 34962, minmax=True),
            "NORMAL": self.accessor(normals, "VEC3", 5126, 34962),
            "TEXCOORD_0": self.accessor(uvs, "VEC2", 5126, 34962),
        }
        attributes.update(extra or {})
        primitive = {"attributes": attributes, "material": material,
                     "indices": self.accessor(indices, "SCALAR", 5123, 34963)}
        self.doc.setdefault("meshes", []).append({"primitives": [primitive]})
        return len(self.doc["meshes"]) - 1

    def write(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.doc["buffers"] = [{"byteLength": len(self.bin)}]
        js = json.dumps(self.doc, separators=(",", ":")).encode()
        while len(js) % 4:
            js += b" "
        total = 12 + 8 + len(js) + 8 + len(self.bin)
        out = struct.pack("<III", 0x46546C67, 2, total)
        out += struct.pack("<II", len(js), 0x4E4F534A) + js
        out += struct.pack("<II", len(self.bin), 0x004E4942) + bytes(self.bin)
        Path(path).write_bytes(out)
        print(f"wrote {path} ({len(out):,} bytes)")


# ── geometry ─────────────────────────────────────────────────────────────────


def cube(size):
    h = size / 2
    faces = [((1, 0, 0), (0, 0, -1), (0, 1, 0)), ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
             ((0, 1, 0), (1, 0, 0), (0, 0, -1)), ((0, -1, 0), (1, 0, 0), (0, 0, 1)),
             ((0, 0, 1), (1, 0, 0), (0, 1, 0)), ((0, 0, -1), (-1, 0, 0), (0, 1, 0))]
    pos, nor, uv, idx = [], [], [], []
    for n, u, v in faces:
        base = len(pos)
        for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            pos.append(tuple(h * (n[i] + su * u[i] + sv * v[i]) for i in range(3)))
            nor.append(n)
            uv.append(((su + 1) / 2, (1 - sv) / 2))
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    return pos, nor, uv, idx


def sphere(radius, rings=24, sectors=48):
    pos, nor, uv, idx = [], [], [], []
    for r in range(rings + 1):
        phi = math.pi * r / rings
        for s in range(sectors + 1):
            theta = 2 * math.pi * s / sectors
            n = (math.sin(phi) * math.cos(theta), math.cos(phi), math.sin(phi) * math.sin(theta))
            pos.append(tuple(radius * c for c in n))
            nor.append(n)
            uv.append((s / sectors, r / rings))
    for r in range(rings):
        for s in range(sectors):
            a, b = r * (sectors + 1) + s, (r + 1) * (sectors + 1) + s
            idx += [a, a + 1, b, a + 1, b + 1, b]
    return pos, nor, uv, idx


def torus(major, minor, rings=48, sides=16):
    pos, nor, uv, idx = [], [], [], []
    for r in range(rings + 1):
        u = 2 * math.pi * r / rings
        for s in range(sides + 1):
            v = 2 * math.pi * s / sides
            n = (math.cos(v) * math.cos(u), math.sin(v), math.cos(v) * math.sin(u))
            centre = (major * math.cos(u), 0, major * math.sin(u))
            pos.append(tuple(centre[i] + minor * n[i] for i in range(3)))
            nor.append(n)
            uv.append((r / rings, s / sides))
    for r in range(rings):
        for s in range(sides):
            a, b = r * (sides + 1) + s, (r + 1) * (sides + 1) + s
            idx += [a, b, a + 1, a + 1, b, b + 1]
    return pos, nor, uv, idx


# ── models ───────────────────────────────────────────────────────────────────


def shapes(path):
    g = GLB()
    tiles = g.image(tiles_texture())
    g.doc["materials"] = [
        {"name": "Tiles", "pbrMetallicRoughness": {"baseColorTexture": {"index": tiles},
                                                    "metallicFactor": 0, "roughnessFactor": 0.7}},
        {"name": "Gold", "pbrMetallicRoughness": {"baseColorFactor": [1.0, 0.77, 0.34, 1],
                                                   "metallicFactor": 1, "roughnessFactor": 0.25}},
        {"name": "Plastic", "pbrMetallicRoughness": {"baseColorFactor": [0.13, 0.55, 0.62, 1],
                                                      "metallicFactor": 0, "roughnessFactor": 0.4}},
        {"name": "Glow", "emissiveFactor": [1.0, 0.45, 0.12],
         "pbrMetallicRoughness": {"baseColorFactor": [0.2, 0.1, 0.05, 1],
                                  "metallicFactor": 0, "roughnessFactor": 0.6}},
    ]
    crate = g.mesh(*cube(1.0), material=0)
    gold = g.mesh(*sphere(0.5), material=1)
    plastic = g.mesh(*sphere(0.5), material=2)
    ring = g.mesh(*torus(0.55, 0.1), material=3)
    g.doc["nodes"] = [
        {"name": "Crate", "mesh": crate, "translation": [-1.3, 0.5, 0],
         "rotation": [0, math.sin(0.2), 0, math.cos(0.2)]},
        {"name": "Gold", "mesh": gold, "translation": [0, 0.5, 0.2]},
        {"name": "Plastic", "mesh": plastic, "translation": [1.3, 0.5, 0]},
        {"name": "Ring", "mesh": ring, "translation": [0, 0.75, -1.1],
         "rotation": [math.sin(math.pi / 4), 0, 0, math.cos(math.pi / 4)]},
    ]
    g.doc["scenes"] = [{"nodes": [0, 1, 2, 3]}]
    g.doc["scene"] = 0
    g.write(path)


JOINTS, SEGMENT = 4, 0.5  # four joints, half a metre apart


def rig(path):
    """Vertices in CENTIMETRES; the inverse bind matrices scale by 0.01, so the drawn mesh is
    2 m tall while the geometry's own box is 200 units."""
    g = GLB()
    bands = g.image(bands_texture())
    g.doc["materials"] = [{"name": "Skin", "pbrMetallicRoughness": {
        "baseColorTexture": {"index": bands}, "metallicFactor": 0, "roughnessFactor": 0.55}}]

    rings, sides, height = 32, 24, 200.0
    pos, nor, uv, idx, joints, weights = [], [], [], [], [], []
    for r in range(rings + 1):
        y = height * r / rings
        radius = 16.0 * (1 - 0.75 * r / rings)  # tapers towards the tip
        metres = y / 100
        t = min(metres / SEGMENT, JOINTS - 1)
        j = min(int(t), JOINTS - 2)
        f = t - j
        for s in range(sides + 1):
            a = 2 * math.pi * s / sides
            pos.append((radius * math.cos(a), y, radius * math.sin(a)))
            nor.append((math.cos(a), 0.0, math.sin(a)))
            uv.append((s / sides, 1 - r / rings))
            joints.append((j, j + 1, 0, 0))
            weights.append((1 - f, f, 0.0, 0.0))
    for r in range(rings):
        for s in range(sides):
            a, b = r * (sides + 1) + s, (r + 1) * (sides + 1) + s
            idx += [a, b, a + 1, a + 1, b, b + 1]

    extra = {"JOINTS_0": g.accessor(joints, "VEC4", 5121, 34962),
             "WEIGHTS_0": g.accessor(weights, "VEC4", 5126, 34962)}
    mesh = g.mesh(pos, nor, uv, idx, material=0, extra=extra)

    # IBM_j = T(0, -0.5 j, 0) · S(0.01), column-major.
    ibms = []
    for j in range(JOINTS):
        ibms.append((0.01, 0, 0, 0, 0, 0.01, 0, 0, 0, 0, 0.01, 0, 0, -SEGMENT * j, 0, 1))
    ibm = g.accessor(ibms, "MAT4", 5126)

    nodes = [{"name": "Tentacle", "mesh": mesh, "skin": 0}]
    for j in range(JOINTS):
        node = {"name": f"Joint{j}", "translation": [0, 0 if j == 0 else SEGMENT, 0]}
        if j < JOINTS - 1:
            node["children"] = [j + 2]
        nodes.append(node)
    g.doc["nodes"] = nodes
    g.doc["skins"] = [{"joints": list(range(1, JOINTS + 1)), "inverseBindMatrices": ibm,
                       "skeleton": 1}]
    g.doc["scenes"] = [{"nodes": [0, 1]}]
    g.doc["scene"] = 0

    # Two clips: Wave first, Idle second. The loader loops the idle one.
    keys = 13
    times = g.accessor([2.0 * k / (keys - 1) for k in range(keys)], "SCALAR", 5126, minmax=True)
    animations = []
    for name, amplitude, axis in (("Wave", 0.45, 2), ("Idle", 0.18, 0)):
        channels, samplers = [], []
        for j in range(JOINTS):
            values = []
            for k in range(keys):
                angle = amplitude * math.sin(2 * math.pi * k / (keys - 1) - 0.9 * j)
                q = [0.0, 0.0, 0.0, math.cos(angle / 2)]
                q[axis] = math.sin(angle / 2)
                values.append(tuple(q))
            samplers.append({"input": times, "output": g.accessor(values, "VEC4", 5126)})
            channels.append({"sampler": j, "target": {"node": j + 1, "path": "rotation"}})
        animations.append({"name": name, "channels": channels, "samplers": samplers})
    g.doc["animations"] = animations
    g.write(path)


if __name__ == "__main__":
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out.mkdir(parents=True, exist_ok=True)
    shapes(out / "shapes.glb")
    rig(out / "rig.glb")
