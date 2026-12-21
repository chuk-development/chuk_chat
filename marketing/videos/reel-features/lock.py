"""Render 96 RGBA frames with Blender 4.5 in background mode.

blender -b --factory-startup --python-exit-code 1 -P marketing/videos/reel-features/lock.py
Append -- 0 48 95 to render just those frames.
"""

import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

repo = Path(__file__).resolve().parents[3]
output = repo / "_scratch/features/lock"
output.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = "CYCLES"
sc.render.resolution_x = sc.render.resolution_y = 840
sc.render.resolution_percentage = 100
sc.render.film_transparent = True
sc.render.image_settings.file_format = "PNG"
sc.render.image_settings.color_mode = "RGBA"
sc.render.image_settings.compression = 18
sc.render.fps = 30
sc.render.use_persistent_data = True
sc.cycles.samples = 16
sc.cycles.max_bounces = 4
sc.cycles.use_denoising = True
sc.cycles.denoiser = "OPENIMAGEDENOISE"
sc.view_settings.view_transform = "AgX"
sc.view_settings.look = "AgX - Medium High Contrast"
prefs = bpy.context.preferences.addons["cycles"].preferences
if "OPTIX" in {device[0] for device in prefs.get_device_types(bpy.context)}:
    prefs.compute_device_type = "OPTIX"
    prefs.refresh_devices()
    if any(d.type == "OPTIX" for d in prefs.devices):
        for d in prefs.devices:
            d.use = d.type == "OPTIX"
        sc.cycles.device = "GPU"
        sc.cycles.denoiser = "OPTIX"

sc.world = bpy.data.worlds.new("Studio")
sc.world.color = (0.10, 0.11, 0.15)


def rig(name, parent=None):
    ob = bpy.data.objects.new(name, None)
    sc.collection.objects.link(ob)
    ob.parent = parent
    return ob


base = rig("Padlock")
shackle = rig("Shackle", base)


def material(name, color, metal, rough, emit=0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    ports = m.node_tree.nodes.get("Principled BSDF").inputs
    for key, value in [
        ("Base Color", (*color, 1)),
        ("Metallic", metal),
        ("Roughness", rough),
        ("Emission Color", (*color, 1)),
        ("Emission Strength", emit),
    ]:
        ports[key].default_value = value
    return m


graphite = material("Graphite", (0.063, 0.071, 0.103), 0.84, 0.30)
steel = material("Polished stainless", (0.71, 0.74, 0.8), 1, 0.098)
edge = material("Titanium trim", (0.33, 0.37, 0.45), 0.97, 0.176)
rubber = material("Gasket", (0.004, 0.006, 0.009), 0.2, 0.46)
inlay = material("CC enamel", (0.96, 0.975, 1), 0.3, 0.175, 2.0)


# Sweep a rounded rectangular profile through each layer of the housing.
def body(name, sections, mat):
    verts, faces = [], []
    count = 4 * 25
    for layer, (y, inset) in enumerate(sections):
        r = 0.404 - inset
        for corner in range(4):
            cx, cz = [(1.09, 0.61), (-1.09, 0.61), (-1.09, -0.61), (1.09, -0.61)][
                corner
            ]
            for i in range(25):
                a = (corner + i / 24) * math.pi / 2
                verts.append((cx + r * math.cos(a), y, cz + r * math.sin(a) - 0.86))
        if layer:
            for j in range(count):
                v = (layer - 1) * count + j
                w = (layer - 1) * count + (j + 1) % count
                faces.append((v, v + count, w + count, w))
    faces.append(tuple(range(count)))
    faces.append(tuple(reversed(range(len(verts) - count, len(verts)))))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    sc.collection.objects.link(ob)
    ob.parent = base
    ob.data.materials.append(mat)
    for face in mesh.polygons:
        face.use_smooth = True
    return ob


def lip(y, r, back=False):
    points = []
    for i in range(21):
        a = math.pi * i / 40
        points.append(
            (y + (-1 if back else 1) * r * (1 - math.cos(a)), r * (1 - math.sin(a)))
        )
    return points[::-1] if back else points


body("Outer shell", lip(-0.542, 0.137) + lip(0.542, 0.137, True), graphite)
body("Rear trim", lip(0.293, 0.015) + lip(0.349, 0.015, True), edge)
body(
    "Face rim",
    lip(-0.554, 0.027) + [(-0.527, 0.0), (-0.492, 0.0), (-0.47, 0.025)],
    edge,
)
body("Front gasket", [(-0.573, 0.054), (-0.523, 0.054)], rubber)
body(
    "Inset graphite",
    [(y, r + 0.078) for y, r in lip(-0.608, 0.045)] + [(-0.516, 0.078)],
    graphite,
)


def ferrule(x, z, r, depth, mat, parent=base):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=96, radius=r, depth=depth, location=(x, 0, z)
    )
    ob = bpy.context.object
    ob.parent = parent
    ob.data.materials.append(mat)
    bevel = ob.modifiers.new("Soft rim", "BEVEL")
    bevel.width = min(0.016, 0.36 * depth)
    bevel.segments = 4
    for p in ob.data.polygons:
        p.use_smooth = True
    ob.modifiers.new("Weighted normals", "WEIGHTED_NORMAL")


for x in (-0.858, 0.858):
    ferrule(x, 0.171, 0.293, 0.074, edge)
    ferrule(x, 0.201, 0.256, 0.052, rubber)
    ferrule(x, 0.225, 0.225, 0.027, steel)
    ferrule(x, 0.237, 0.213, 0.015, rubber)

# The longer left leg stays inside the body while the short leg clears the catch.
curve = bpy.data.curves.new("Bent steel", "CURVE")
curve.dimensions = "3D"
curve.bevel_depth = 0.202
curve.bevel_resolution = 10
curve.use_fill_caps = True
points = [(-0.858, 0, -0.8), (-0.858, 0, 0.91)]
for i in range(121):
    a = math.pi * (1 - i / 120)
    points.append((0.858 * math.cos(a), 0, 0.931 + 0.858 * math.sin(a)))
points.extend([(0.858, 0, 0.91), (0.858, 0, 0.065)])
spl = curve.splines.new("POLY")
spl.points.add(len(points) - 1)
for p, v in zip(spl.points, points):
    p.co = (*v, 1)
ob = bpy.data.objects.new("Rounded shackle", curve)
sc.collection.objects.link(ob)
ob.parent = shackle
ob.data.materials.append(steel)
ferrule(0.858, 0.062, 0.202, 0.048, steel, shackle)
ferrule(0.858, 0.025, 0.165, 0.057, edge, shackle)

# Import both original paths as a single aligned group, then center the ink.
before = set(sc.objects)
bpy.ops.import_curve.svg(filepath=str(repo / "assets/logo.svg"))
letters = [ob for ob in sc.objects if ob not in before]
bounds = [ob.matrix_world @ Vector(p) for ob in letters for p in ob.bound_box]
lo = Vector([min(p[i] for p in bounds) for i in range(3)])
hi = Vector([max(p[i] for p in bounds) for i in range(3)])
scale = 1.09 / (hi.y - lo.y)
for ob in letters:
    ob.parent = base
    ob.location = (ob.location - (lo + hi) / 2) * scale
    ob.location = (ob.location.x, -0.616, ob.location.y - 0.86)
    ob.rotation_euler = (math.pi / 2, 0, 0)
    ob.scale *= scale
    ob.data.materials.clear()
    ob.data.materials.append(inlay)
    ob.data.extrude = 0.013 / scale
    ob.data.bevel_depth = 0.004 / scale
    ob.data.bevel_resolution = 4
    ob.data.resolution_u = 18


def aim(ob, at):
    ob.rotation_euler = (Vector(at) - ob.location).to_track_quat("-Z", "Y").to_euler()


def strip(loc, w, h, energy, color=(1, 1, 1), roll=0):
    bpy.ops.object.light_add(type="AREA", location=loc)
    ob = bpy.context.object
    ob.data.shape = "RECTANGLE"
    ob.data.size = w
    ob.data.size_y = h
    ob.data.energy = energy
    ob.data.color = color
    aim(ob, (0, 0, 0.13))
    ob.rotation_euler.rotate_axis("Z", roll)
    return ob


strip((-4, 1.4, 2), 1.25, 8, 340, (0.42, 0.54, 1))
strip((3.7, 1.6, 0.7), 0.68, 6, 460, (0.23, 0.89, 1))
strip((-0.8, -1, 5), 4, 0.92, 420, (1, 0.94, 1))
strip((0.3, 0.5, -4), 4, 0.36, 120, (0.58, 0.53, 1))
strip((3, -3, 1), 0.5, 6, 145, (0.84, 0.85, 1), -0.33)
strip((-4, -3.6, 0.9), 2.3, 7, 230, (0.74, 0.8, 1), 0.4)
strip((-2.5, -4, -1), 0.19, 7, 45, (0.82, 0.74, 1), 0.43)
strip((0.1, -3.9, -2.5), 4, 0.38, 37, (0.72, 0.69, 1), 0.18)
strip((0, 3.8, 1.95), 6, 1, 175, (0.63, 0.65, 1))

bpy.ops.object.camera_add(location=(0, -12.3, 2.77))
sc.camera = bpy.context.object


def smooth(x):
    u = max(0, min(1, x))
    return u * u * (3 - 2 * u)


def pose(f):
    time = f / 95
    close = smooth((f - 39) / 9)
    bounce = max(f - 48, 0)
    lift = 0.715 * (1 - close) + 0.044 * abs(math.sin(bounce * 0.67)) * math.exp(
        -bounce * 0.25
    )
    shackle.location.z = lift
    base.rotation_euler = (
        0.04 * math.sin(time * math.pi),
        -0.16 * (1 - time) ** 2 + 0.02 * math.sin(time * math.tau),
        -0.78 + 1.01 * (1 - (1 - time) ** 2),
    )
    base.location.z = (
        -0.42 * lift
        + 0.06 * math.sin(time * math.pi)
        - 0.051 * math.sin(bounce * 0.62) * math.exp(-bounce * 0.21)
    )
    sc.camera.data.lens = 79 + 11 * close + 2 * smooth((f - 47) / 48)
    aim(sc.camera, (0, 0, 0.065))
    sc.render.filepath = str(output / f"{f:03d}.png")
    bpy.ops.render.render(write_still=True)


frames = (
    [int(i) for i in sys.argv[sys.argv.index("--") + 1 :]]
    if "--" in sys.argv
    else range(96)
)
for frame in frames:
    pose(frame)
