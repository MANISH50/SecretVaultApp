# Builds the RC-1 Sparrow (an original two-seat training helicopter) for the Core art pack.
#
#   blender -b --factory-startup -P tools/blender/sparrow.py -- --out dlc/core/heli --ao 1024
#
# Writes sparrow.gltf + sparrow.bin + sparrow_ao.png (a baked ambient-occlusion map) and
# the Godot .import files. Axes: Blender +Y = the nose (Godot -Z), +Z = up, +X = right.
# Node names the game looks for: Body, Interior, Screen, RotorHead, Blade1, Blade2,
# TailRotor. Material names start with paint / glass / metal / rubber / interior / panel /
# rotor; the game gives each its own look and uses the baked map for shading.
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from godot_uid import uid_for  # noqa: E402

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default):
    return argv[argv.index(name) + 1] if name in argv else default


OUT = os.path.abspath(arg("--out", "dlc/core/heli"))
AO = int(arg("--ao", "1024"))
SAMPLES = int(arg("--samples", "48"))

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
world = bpy.data.worlds.new("World")
scene.world = world
world.light_settings.distance = 0.6

MATS = {}


def mat(name, col, rough=0.5, metal=0.0, alpha=1.0):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (col[0], col[1], col[2], 1.0)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
        m.blend_method = "BLEND"
    MATS[name] = m
    return m


PAINT = mat("paint", (0.85, 0.6, 0.12), 0.35)
GLASS = mat("glass", (0.1, 0.13, 0.15), 0.05, 0.0, 0.3)
METAL = mat("metal", (0.6, 0.6, 0.62), 0.35, 0.85)
DARK = mat("dark", (0.12, 0.12, 0.13), 0.5, 0.5)
RUBBER = mat("rubber", (0.04, 0.04, 0.04), 0.85)
INTERIOR = mat("interior", (0.18, 0.18, 0.2), 0.85)
PANEL = mat("panel", (0.06, 0.06, 0.07), 0.6)
ROTOR = mat("rotor", (0.1, 0.1, 0.11), 0.45, 0.3)
TIP = mat("paint_tip", (0.9, 0.85, 0.75), 0.4)
# Parts outside the Body mesh get their own materials, so only the Body carries the baked
# ambient-occlusion texture (these parts have no texture coordinates).
SEAT = mat("interior_seat", (0.16, 0.16, 0.18), 0.9)
TRIM = mat("dark_trim", (0.1, 0.1, 0.11), 0.5, 0.3)
HUBMETAL = mat("metal_hub", (0.6, 0.6, 0.62), 0.35, 0.85)


def new_obj(name, bm, mats, parent=None, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for m in mats:
        me.materials.append(m)
    for p in me.polygons:
        p.use_smooth = smooth
    if hasattr(me, "use_auto_smooth"):
        me.use_auto_smooth = True
        me.auto_smooth_angle = math.radians(38.0)
    ob = bpy.data.objects.new(name, me)
    scene.collection.objects.link(ob)
    if parent is not None:
        ob.parent = parent
    return ob


def catmull(keys, t):
    """Catmull-Rom through key values (list of floats) at fractional index t."""
    n = len(keys)
    i = max(0, min(n - 2, int(math.floor(t))))
    u = t - i
    p0 = keys[max(i - 1, 0)]
    p1 = keys[i]
    p2 = keys[i + 1]
    p3 = keys[min(i + 2, n - 1)]
    return 0.5 * ((2 * p1) + (-p0 + p2) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u * u + (-p0 + 3 * p1 - 3 * p2 + p3) * u * u * u)


def superellipse(t, n):
    c, s = math.cos(t), math.sin(t)
    return (math.copysign(abs(c) ** (2.0 / n), c), math.copysign(abs(s) ** (2.0 / n), s))


def loft(sections, around=36, steps=6, face_mat=None):
    """sections: list of (y, zc, w, ht, hb, n). Returns a closed bmesh tube with caps."""
    bm = bmesh.new()
    keys = list(zip(*sections))
    rings = []
    total = (len(sections) - 1) * steps
    for j in range(total + 1):
        t = j / steps
        y, zc, w, ht, hb, n = (catmull(list(k), t) for k in keys)
        ring = []
        for k in range(around):
            a = 2 * math.pi * k / around
            sx, sz = superellipse(a, max(n, 1.2))
            z = zc + (ht if sz > 0 else hb) * sz
            ring.append(bm.verts.new((w * sx, y, z)))
        rings.append(ring)
    for j in range(len(rings) - 1):
        r0, r1 = rings[j], rings[j + 1]
        for k in range(around):
            k2 = (k + 1) % around
            bm.faces.new((r0[k], r0[k2], r1[k2], r1[k]))
    for ring, flip in ((rings[0], False), (rings[-1], True)):
        c = bm.verts.new(sum((v.co for v in ring), Vector()) / len(ring))
        for k in range(around):
            k2 = (k + 1) % around
            f = (ring[k2], ring[k], c) if not flip else (ring[k], ring[k2], c)
            bm.faces.new(f)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if face_mat:
        for f in bm.faces:
            f.material_index = face_mat(f.calc_center_median(), f)
    return bm


def tube(points, r, sides=10, caps=True):
    bm = bmesh.new()
    rings = []
    pts = [Vector(p) for p in points]
    for i, p in enumerate(pts):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        t = (b - a).normalized()
        n = t.cross(Vector((0, 0, 1)))
        if n.length < 0.1:
            n = t.cross(Vector((1, 0, 0)))
        n.normalize()
        bn = t.cross(n).normalized()
        rings.append([bm.verts.new(p + (n * math.cos(2 * math.pi * k / sides) + bn * math.sin(2 * math.pi * k / sides)) * r) for k in range(sides)])
    for i in range(len(rings) - 1):
        for k in range(sides):
            k2 = (k + 1) % sides
            bm.faces.new((rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k]))
    if caps:
        bm.faces.new(list(reversed(rings[0])))
        bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def slab(poly, thick, axis="x", offset=0.0):
    """Extrudes a 2D outline into a thin plate. axis = the plate's normal axis."""
    bm = bmesh.new()
    vs0, vs1 = [], []
    for (u, v) in poly:
        if axis == "x":
            p0, p1 = (offset - thick / 2, u, v), (offset + thick / 2, u, v)
        else:
            p0, p1 = (u, v, offset - thick / 2), (u, v, offset + thick / 2)
        vs0.append(bm.verts.new(p0))
        vs1.append(bm.verts.new(p1))
    bm.faces.new(vs0)
    bm.faces.new(list(reversed(vs1)))
    n = len(poly)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((vs0[i], vs1[i], vs1[j], vs0[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def box(center, size, rot=None):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
        if rot is not None:
            v.co = rot @ v.co
        v.co += Vector(center)
    return bm


def cyl(p0, p1, r0, r1, sides=16):
    bm = bmesh.new()
    a, b = Vector(p0), Vector(p1)
    t = (b - a).normalized()
    n = t.cross(Vector((1, 0, 0)))
    if n.length < 0.1:
        n = t.cross(Vector((0, 1, 0)))
    n.normalize()
    bn = t.cross(n)
    r_a = [bm.verts.new(a + (n * math.cos(2 * math.pi * k / sides) + bn * math.sin(2 * math.pi * k / sides)) * r0) for k in range(sides)]
    r_b = [bm.verts.new(b + (n * math.cos(2 * math.pi * k / sides) + bn * math.sin(2 * math.pi * k / sides)) * r1) for k in range(sides)]
    for k in range(sides):
        k2 = (k + 1) % sides
        bm.faces.new((r_a[k], r_a[k2], r_b[k2], r_b[k]))
    bm.faces.new(list(reversed(r_a)))
    bm.faces.new(r_b)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def smoothstep(a, b, x):
    t = max(0.0, min(1.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


# ----------------------------------------------------------------------------- fuselage
# (y, z centre, half width, top half-height, bottom half-height, squareness)
FUS = [
    (2.08, 0.02, 0.01, 0.01, 0.01, 2.0),
    (2.03, 0.04, 0.2, 0.24, 0.26, 2.0),
    (1.9, 0.08, 0.4, 0.44, 0.47, 2.0),
    (1.65, 0.14, 0.55, 0.62, 0.6, 2.1),
    (1.3, 0.18, 0.63, 0.75, 0.69, 2.2),
    (0.95, 0.2, 0.655, 0.79, 0.73, 2.25),
    (0.55, 0.21, 0.64, 0.79, 0.74, 2.3),
    (0.2, 0.23, 0.58, 0.73, 0.71, 2.4),
    (0.0, 0.26, 0.5, 0.66, 0.62, 2.6),
    (-0.35, 0.3, 0.43, 0.58, 0.5, 3.0),
    (-0.75, 0.34, 0.41, 0.52, 0.42, 3.0),
    (-1.05, 0.4, 0.3, 0.34, 0.28, 2.4),
    (-1.35, 0.45, 0.17, 0.17, 0.16, 2.0),
    (-2.6, 0.5, 0.13, 0.13, 0.13, 2.0),
    (-4.2, 0.53, 0.1, 0.1, 0.1, 2.0),
    (-5.3, 0.555, 0.075, 0.075, 0.075, 2.0),
    (-5.62, 0.56, 0.05, 0.05, 0.05, 2.0),
    (-5.66, 0.56, 0.01, 0.01, 0.01, 2.0),
]


def fus_mat(c, f):
    x, y, z = c
    # Windows: a big bubble with chin windows; door posts and a roof strip stay painted.
    if 0.14 < y < 1.98:
        zline = 0.02 + (-0.36 - 0.02) * smoothstep(0.95, 1.6, y)
        door_post = abs(y - 1.0) < 0.035 or abs(y - 0.16) < 0.03
        roof = abs(x) < 0.035 and y > 0.98 and z > 0.5
        if z > zline and not door_post and not roof and not (y < 0.45 and z > 0.75):
            return 1
    return 0


body_parts = []
body_parts.append(new_obj("Fuselage", loft(FUS, around=48, steps=6, face_mat=fus_mat), [PAINT, GLASS]))

# Inner lining of the cabin (seen from the seats instead of looking through the shell).
lin = [s for s in FUS if 0.05 <= s[0] <= 2.0]
lin = [(y, zc, w * 0.97, ht * 0.97, hb * 0.97, n) for (y, zc, w, ht, hb, n) in lin]


def lin_mat(c, f):
    return 1 if fus_mat(c, f) == 1 else 0


lbm = loft(lin, around=48, steps=4, face_mat=lin_mat)
glass_faces = [f for f in lbm.faces if f.material_index == 1]
bmesh.ops.delete(lbm, geom=glass_faces, context="FACES")
bmesh.ops.reverse_faces(lbm, faces=lbm.faces)
body_parts.append(new_obj("Lining", lbm, [INTERIOR]))

# Mast fairing, mast and engine details.
body_parts.append(new_obj("MastFairing", loft([
    (0.42, 0.86, 0.01, 0.01, 0.01, 2.0), (0.36, 0.9, 0.2, 0.15, 0.1, 2.0), (0.2, 1.05, 0.26, 0.3, 0.2, 2.0),
    (-0.05, 1.15, 0.24, 0.32, 0.25, 2.2), (-0.35, 1.0, 0.2, 0.2, 0.2, 2.2), (-0.6, 0.85, 0.12, 0.1, 0.1, 2.0),
    (-0.68, 0.82, 0.01, 0.01, 0.01, 2.0)], around=32, steps=5), [PAINT]))
body_parts.append(new_obj("Mast", cyl((0, 0.08, 1.2), (0, 0.08, 1.8), 0.065, 0.055), [METAL]))
body_parts.append(new_obj("Exhaust", cyl((0.3, -0.85, 0.2), (0.38, -1.15, 0.12), 0.05, 0.045), [DARK]))
for i in range(5):
    for sx in (-1, 1):
        body_parts.append(new_obj("Louvre", box((sx * 0.43, -0.25 - i * 0.11, 0.45), (0.02, 0.07, 0.22)), [DARK], smooth=False))
body_parts.append(new_obj("Antenna", cyl((0, 0.55, 0.96), (0, 0.4, 1.22), 0.008, 0.004, 6), [DARK]))
body_parts.append(new_obj("Pitot", cyl((0.0, 1.95, 0.34), (0.0, 2.22, 0.36), 0.012, 0.01, 8), [METAL]))
body_parts.append(new_obj("LandingLight", cyl((0, 1.98, -0.3), (0, 2.03, -0.3), 0.07, 0.07, 16), [METAL]))
for sx in (-1, 1):
    body_parts.append(new_obj("Handle", box((sx * 0.645, 0.55, 0.12), (0.02, 0.12, 0.025)), [METAL]))

# Tail: fin, stabiliser, guard.
body_parts.append(new_obj("FinUpper", slab([(-5.02, 0.6), (-5.28, 1.3), (-5.6, 1.34), (-5.62, 0.6)], 0.045, "x"), [PAINT], smooth=False))
body_parts.append(new_obj("FinLower", slab([(-5.12, 0.5), (-5.36, -0.02), (-5.58, -0.02), (-5.6, 0.5)], 0.04, "x"), [PAINT], smooth=False))
body_parts.append(new_obj("Stabiliser", slab([(-0.58, -4.46), (0.58, -4.46), (0.52, -4.82), (-0.52, -4.82)], 0.035, "z", 0.47), [PAINT], smooth=False))
body_parts.append(new_obj("TailGuard", tube([(0, -5.18, 0.42), (0, -5.32, 0.05), (0, -5.46, -0.22)], 0.018, 8), [METAL]))
body_parts.append(new_obj("TailGearbox", cyl((0.04, -5.35, 0.55), (0.13, -5.35, 0.55), 0.06, 0.05, 12), [METAL]))

# Skids and cross tubes.
TRACK = 0.95
YB = -1.043   # skid tube centre: its bottom (-1.08) is where the flight model puts the ground
for sx in (-1, 1):
    pts = [(sx * TRACK, -1.02, YB + 0.02)]
    for i in range(12):
        y = -0.9 + i * (1.9 / 11)
        pts.append((sx * TRACK, y, YB))
    for i in range(1, 6):
        a = i / 5 * math.pi * 0.5
        pts.append((sx * TRACK, 1.0 + math.sin(a) * 0.22, YB + (1 - math.cos(a)) * 0.24))
    body_parts.append(new_obj("Skid", tube(pts, 0.037, 12), [METAL]))
    body_parts.append(new_obj("SkidShoe", tube([(sx * TRACK, -0.7, YB - 0.016), (sx * TRACK, 0.7, YB - 0.016)], 0.02, 8), [DARK]))
for y in (0.78, -0.42):
    arch = []
    for i in range(15):
        u = -1 + 2 * i / 14
        x = u * TRACK
        z = YB + 0.02 + (1 - u * u) ** 0.6 * 0.5 + 0.02
        arch.append((x, y, z))
    body_parts.append(new_obj("CrossTube", tube(arch, 0.042, 12), [METAL]))
    for sx in (-1, 1):
        body_parts.append(new_obj("Strut", cyl((sx * 0.32, y, YB + 0.5), (sx * 0.28, y + 0.05, -0.45), 0.03, 0.03, 10), [METAL]))

# Join everything static into one Body mesh (one draw call per material).
bpy.ops.object.select_all(action="DESELECT")
for ob in body_parts:
    ob.select_set(True)
bpy.context.view_layer.objects.active = body_parts[0]
bpy.ops.object.join()
body = bpy.context.view_layer.objects.active
body.name = "Body"

# ----------------------------------------------------------------------------- interior
interior = bpy.data.objects.new("Interior", None)
scene.collection.objects.link(interior)
parts = []
for sx in (-0.32, 0.32):
    parts.append(new_obj("Seat", box((sx, 0.55, -0.33), (0.46, 0.46, 0.1)), [SEAT], interior))
    rot = Matrix.Rotation(math.radians(-10), 3, "X")
    parts.append(new_obj("SeatBack", box((sx, 0.29, -0.02), (0.46, 0.1, 0.62), rot), [SEAT], interior))
parts.append(new_obj("Floor", box((0, 0.95, -0.56), (1.15, 1.6, 0.04)), [SEAT], interior))
# Tilted back (top away from the pilot) so the screen faces up towards the pilot's eyes.
tilt = Matrix.Rotation(math.radians(-28), 3, "X")
pod_c = Vector((0, 1.36, 0.1))
parts.append(new_obj("Console", box(pod_c + tilt @ Vector((0, 0.06, 0)), (0.56, 0.16, 0.32), tilt), [PANEL], interior))
parts.append(new_obj("ConsoleHood", box(pod_c + tilt @ Vector((0, -0.02, 0.17)), (0.58, 0.14, 0.03), tilt), [TRIM], interior))
parts.append(new_obj("Pedestal", box((0, 1.42, -0.28), (0.2, 0.18, 0.62)), [PANEL], interior))
parts.append(new_obj("Cyclic", cyl((0.3, 0.88, -0.56), (0.3, 0.95, -0.06), 0.016, 0.014, 8), [TRIM], interior))
parts.append(new_obj("Collective", cyl((0.06, 0.4, -0.38), (0.06, 0.95, -0.3), 0.018, 0.016, 8), [TRIM], interior))
parts.append(new_obj("Pedals", box((0.3, 1.55, -0.5), (0.3, 0.06, 0.12)), [TRIM], interior))
# The console screen: the game draws the live gauges onto it.
sbm = bmesh.new()
w, h = 0.5, 0.5 * 400 / 760
vs = [sbm.verts.new(pod_c + tilt @ Vector(p)) for p in ((-w / 2, -0.022, -h / 2), (w / 2, -0.022, -h / 2), (w / 2, -0.022, h / 2), (-w / 2, -0.022, h / 2))]
f = sbm.faces.new(vs)
uv = sbm.loops.layers.uv.new()
for loop, c in zip(f.loops, ((0, 0), (1, 0), (1, 1), (0, 1))):
    loop[uv].uv = c
f.normal_update()
if f.normal.y > 0:
    f.normal_flip()
    for loop, c in zip(f.loops, ((1, 0), (0, 0), (0, 1), (1, 1))):
        loop[uv].uv = c
screen = new_obj("Screen", sbm, [mat("panel_screen", (0.02, 0.02, 0.02), 0.3)], interior, smooth=False)
# Canopy frame inside the bubble (door posts and roof strip as tubes).
hoop = []
for i in range(23):
    th = math.radians(-112 + 224 * i / 22)
    hoop.append((0.66 * math.sin(th), 1.0, 0.2 + 0.77 * math.cos(th)))
parts.append(new_obj("Frame", tube(hoop, 0.02, 8, caps=False), [TRIM], interior))

# ----------------------------------------------------------------------------- rotors
head = bpy.data.objects.new("RotorHead", None)
scene.collection.objects.link(head)
head.location = (0, 0.08, 1.85)
hub = new_obj("Hub", box((0, 0, 0), (0.56, 0.13, 0.1)), [HUBMETAL], head)
yoke = new_obj("HubCap", cyl((0, 0, 0.05), (0, 0, 0.13), 0.07, 0.04, 16), [HUBMETAL], head)
R = 3.85
for k, ang in ((1, 0.0), (2, math.pi)):
    bb = bmesh.new()
    sections = []
    n = 14
    for i in range(n + 1):
        r = 0.22 + (R - 0.22) * i / n
        chord = 0.18 if r > 0.6 else 0.12 + 0.06 * (r - 0.22) / 0.38
        if r > R - 0.15:
            chord *= 0.75
        sections.append((r, chord))
    rings = []
    for (r, c) in sections:
        ring = []
        for j in range(10):
            a = 2 * math.pi * j / 10
            x = math.cos(a) * c * 0.5
            z = math.sin(a) * 0.014 * (1.0 if math.cos(a) < 0 else 0.6)
            ring.append(bb.verts.new((r, x, z)))
        rings.append(ring)
    for i in range(len(rings) - 1):
        for j in range(10):
            j2 = (j + 1) % 10
            fc = bb.faces.new((rings[i][j], rings[i][j2], rings[i + 1][j2], rings[i + 1][j]))
            fc.material_index = 1 if sections[i][0] > R - 0.35 else 0
    bb.faces.new(list(reversed(rings[0])))
    bb.faces.new(rings[-1]).material_index = 1
    bmesh.ops.recalc_face_normals(bb, faces=bb.faces)
    blade = new_obj("Blade%d" % k, bb, [ROTOR, TIP], head)
    blade.rotation_euler = (0, 0, ang)

tail = bpy.data.objects.new("TailRotor", None)
scene.collection.objects.link(tail)
tail.location = (0.16, -5.35, 0.55)
new_obj("TailHub", cyl((-0.02, 0, 0), (0.03, 0, 0), 0.04, 0.04, 12), [HUBMETAL], tail)
for k, s in ((1, 1), (2, -1)):
    new_obj("TailBlade%d" % k, box((0, 0, s * 0.3), (0.015, 0.09, 0.5)), [ROTOR], tail)

# ----------------------------------------------------------------------------- bake AO
os.makedirs(OUT, exist_ok=True)
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = SAMPLES
# Ubuntu's Blender is built without OpenImageDenoise; with denoising on, every bake comes out black.
scene.cycles.use_denoising = False
bpy.ops.object.select_all(action="DESELECT")
body.select_set(True)
bpy.context.view_layer.objects.active = body
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.uv.smart_project(angle_limit=math.radians(60.0), island_margin=0.004)
bpy.ops.object.mode_set(mode="OBJECT")
img = bpy.data.images.new("sparrow_ao", AO, AO, alpha=False)
img.generated_color = (1, 1, 1, 1)
nodes_made = []
for m in body.data.materials:
    nt = m.node_tree
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = img
    nt.nodes.active = tn
    nodes_made.append((m, tn))
# Unused texture space stays white, so mipmaps never bleed dark seams onto the edges.
bpy.ops.object.bake(type="AO", margin=8, use_clear=False)
img.filepath_raw = os.path.join(OUT, "sparrow_ao.png")
img.file_format = "PNG"
img.save()
for m, tn in nodes_made:
    b = m.node_tree.nodes["Principled BSDF"]
    m.node_tree.links.new(tn.outputs["Color"], b.inputs["Base Color"])
print("AO baked:", img.filepath_raw)

# ----------------------------------------------------------------------------- export
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "sparrow.gltf"), export_format="GLTF_SEPARATE",
                          export_yup=True, export_apply=True, export_texcoords=True, export_normals=True,
                          export_materials="EXPORT", export_cameras=False, export_lights=False,
                          export_image_format="AUTO", export_texture_dir="")
# The exporter writes its own copy of the image next to the .gltf; keep one file name.
with open(os.path.join(OUT, "sparrow_ao.png.import"), "w") as fh:
    fh.write("""[remap]

importer="texture"
type="CompressedTexture2D"
uid="%s"

[deps]

source_file="res://dlc/core/heli/sparrow_ao.png"

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/normal_map=2
mipmaps/generate=true
detect_3d/compress_to=0
""" % uid_for("res://dlc/core/heli/sparrow_ao.png"))
with open(os.path.join(OUT, "sparrow.gltf.import"), "w") as fh:
    fh.write("""[remap]

importer="scene"
importer_version=1
type="PackedScene"
uid="%s"

[deps]

source_file="res://dlc/core/heli/sparrow.gltf"

[params]

nodes/root_type=""
nodes/root_name="Sparrow"
meshes/ensure_tangents=false
meshes/generate_lods=true
meshes/create_shadow_meshes=true
meshes/light_baking=0
animation/import=false
gltf/embedded_image_handling=1
""" % uid_for("res://dlc/core/heli/sparrow.gltf"))
tris = sum(len(o.data.polygons) for o in scene.objects if o.type == "MESH")
print("sparrow done: %d faces, out %s" % (tris, OUT))
