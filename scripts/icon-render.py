# Real 3D render of the app icon in Blender Cycles (Klein blue under frosted glass).
#   tile: a thin frosted-glass icon tile over a Klein-blue glow that fades paler toward the edges
#   card: a Klein-blue icon tile with a small luminous frosted-glass card floating on it
# Run: /Applications/Blender.app/Contents/MacOS/Blender -b -P scripts/icon-render.py -- <out.png> <tile|card> [samples]
import sys, math, bpy, bmesh

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = argv[0] if argv else "/tmp/icon-render.png"
DESIGN = argv[1] if len(argv) > 1 else "tile"
SAMPLES = int(argv[2]) if len(argv) > 2 else 256

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

def lin(hexstr):
    c = [int(hexstr[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(((x + 0.055) / 1.055) ** 2.4 if x > 0.04045 else x / 12.92 for x in c) + (1.0,)

def slab(name, size, z, thickness, rim, n=5.0, steps=256):
    """Superellipse slab |x|^n + |y|^n = r^n (n≈5 ≈ Apple's continuous-corner icon shape), extruded,
    top and bottom rims rounded by a Bevel modifier."""
    import bmesh as _bm
    me = bpy.data.meshes.new(name)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    bm = _bm.new()
    r = size / 2
    ring = []
    for k in range(steps):
        t = 2 * math.pi * k / steps
        c, s_ = math.cos(t), math.sin(t)
        x = r * math.copysign(abs(c) ** (2 / n), c)
        y = r * math.copysign(abs(s_) ** (2 / n), s_)
        ring.append(bm.verts.new((x, y, z - thickness / 2)))
    face = bm.faces.new(ring)
    ext = _bm.ops.extrude_face_region(bm, geom=[face])
    _bm.ops.translate(bm, vec=(0, 0, thickness), verts=[v for v in ext["geom"] if isinstance(v, _bm.types.BMVert)])
    _bm.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.to_mesh(me)
    bm.free()
    if rim > 0:
        bev = ob.modifiers.new("rim", 'BEVEL')
        bev.width = rim
        bev.segments = 10
        bev.limit_method = 'ANGLE'
        bev.angle_limit = math.radians(60)
        bev.harden_normals = False
    for poly in me.polygons:
        poly.use_smooth = True
    bpy.context.view_layer.objects.active = ob
    try:
        bpy.ops.object.shade_auto_smooth(angle=math.radians(40))
    except Exception:
        pass
    return ob

def material(name, ob):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    ob.data.materials.append(m)
    return m.node_tree, m.node_tree.nodes.get("Principled BSDF")

def inp(node, names, value):
    for n in names:
        if n in node.inputs:
            node.inputs[n].default_value = value
            return

def radial(nt, center_hex, edge_hex, scale):
    """Radial gradient color: center → edge."""
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (scale, scale, scale)
    gr = nt.nodes.new("ShaderNodeTexGradient")
    gr.gradient_type = 'SPHERICAL'
    rp = nt.nodes.new("ShaderNodeValToRGB")
    rp.color_ramp.elements[0].color = lin(edge_hex)
    rp.color_ramp.elements[1].position = 0.8
    rp.color_ramp.elements[1].color = lin(center_hex)
    nt.links.new(tc.outputs["Object"], mp.inputs["Vector"])
    nt.links.new(mp.outputs["Vector"], gr.inputs["Vector"])
    nt.links.new(gr.outputs["Fac"], rp.inputs["Fac"])
    return rp.outputs["Color"]

def glossy_glass(ob, roughness, tint=(1, 1, 1, 1)):
    nt, p = material("FrostedGlass", ob)
    inp(p, ["Base Color"], tint)
    inp(p, ["Roughness"], roughness)
    inp(p, ["IOR"], 1.5)
    inp(p, ["Transmission Weight", "Transmission"], 1.0)
    inp(p, ["Coat Weight", "Coat"], 1.0)  # crisp clear-coat edge highlights over the frost
    inp(p, ["Coat Roughness"], 0.03)

def lit_surface(ob, color_out, nt, p, glow):
    nt.links.new(color_out, p.inputs["Base Color"])
    nt.links.new(color_out, p.inputs["Emission Color"] if "Emission Color" in p.inputs else p.inputs["Emission"])
    inp(p, ["Emission Strength"], glow)
    inp(p, ["Roughness"], 0.45)

if DESIGN == "tile":
    back = slab("Back", size=2.6, z=0.0, thickness=0.05, rim=0)
    nt, p = material("Klein", back)
    lit_surface(back, radial(nt, "002FA7", "3567E0", 0.6), nt, p, glow=1.5)
    glass = slab("Glass", size=2.0, z=0.12, thickness=0.12, rim=0.05)
    glossy_glass(glass, roughness=0.28, tint=lin("C9D6FF"))  # blue-tinted frost keeps the IKB saturated
else:
    tile = slab("Tile", size=2.0, z=0.0, thickness=0.08, rim=0)
    nt, p = material("Klein", tile)
    lit_surface(tile, radial(nt, "0B3FD6", "5A86F2", 0.7), nt, p, glow=1.2)
    glow = slab("InnerGlow", size=0.62, z=0.19, thickness=0.01, rim=0, corner=0.5)
    gnt, gp = material("Glow", glow)
    inp(gp, ["Base Color"], (1, 1, 1, 1))
    inp(gp, ["Emission Color", "Emission"], (1, 1, 1, 1))
    inp(gp, ["Emission Strength"], 2.2)
    card = slab("Card", size=1.06, z=0.34, thickness=0.16, rim=0.07, corner=0.27)
    glossy_glass(card, roughness=0.24)

# Bright studio: white world, a soft key from the upper left and two strip lights for rim highlights.
world = bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
bg.inputs["Color"].default_value = (1, 1, 1, 1)
bg.inputs["Strength"].default_value = 0.22
def area(loc, rot, size, size_y, energy, shape='RECTANGLE'):
    bpy.ops.object.light_add(type='AREA', location=loc)
    l = bpy.context.object
    l.data.shape = shape
    l.data.size = size
    if shape == 'RECTANGLE':
        l.data.size_y = size_y
    l.data.energy = energy
    l.rotation_euler = tuple(math.radians(a) for a in rot)
# (no big key light: its round reflection looked cheap; rims come from the strips, sheen from the world)
area((0, 3.2, 1.2), (-70, 0, 0), 5, 0.3, 220)
area((-3.2, 0, 1.2), (0, -70, 0), 0.3, 5, 150)
area((0, 0, 6), (0, 0, 0), 9, 9, 60)  # very large, soft top fill: an even glassy sheen, no hotspot

bpy.ops.object.camera_add(location=(0, 0, 10))
cam = bpy.context.object
cam.data.type = 'ORTHO'
cam.data.ortho_scale = 2.0
scene.camera = cam

scene.render.engine = 'CYCLES'
scene.cycles.samples = SAMPLES
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 24
scene.cycles.transmission_bounces = 24
scene.render.film_transparent = True
scene.render.resolution_x = scene.render.resolution_y = 1024
scene.view_settings.view_transform = 'Standard'
scene.render.image_settings.file_format = 'PNG'
scene.render.image_settings.color_mode = 'RGBA'
scene.render.filepath = OUT
try:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = 'METAL'
    prefs.get_devices()
    for d in prefs.devices:
        d.use = True
    scene.cycles.device = 'GPU'
except Exception as e:
    print("GPU unavailable, using CPU:", e)
bpy.ops.render.render(write_still=True)
print("RENDERED", OUT)
