# The chrome b on nothing, rendered in Cycles: blender -b -P chrome.py -- <out.png> <px> <samples>. Needs b.npz here; run by draw.py.
import sys, bpy, bmesh, numpy as np
from mathutils import Vector
OUT, PX, SPP = sys.argv[sys.argv.index('--') + 1:][:3]; PX, SPP = int(PX), int(SPP)
bpy.ops.wm.read_factory_settings(use_empty=True); sc = bpy.context.scene
K = 1.30 / 751; CX, CY = 262, 372; R = 84           # the letter is 65 % of the 2-wide tile; units: thousandths of an em
def lin(h, a=1.0):
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(((x + .055) / 1.055) ** 2.4 if x > .04045 else x / 12.92 for x in c) + (a,)
def link(me, name):
    o = bpy.data.objects.new(name, me); sc.collection.objects.link(o); return o
def mat(name, color='FFFFFF', rough=.4, metal=0, trans=0, ior=1.5, coat=0, emit=None, power=0, film=0, sss=0, sheen=0, spec=.5):
    m = bpy.data.materials.new(name); m.use_nodes = True; p = m.node_tree.nodes['Principled BSDF']; i = p.inputs
    i['Base Color'].default_value = lin(color); i['Roughness'].default_value = rough; i['Metallic'].default_value = metal
    i['Transmission Weight'].default_value = trans; i['IOR'].default_value = ior; i['Coat Weight'].default_value = coat; i['Coat Roughness'].default_value = .02
    i['Specular IOR Level'].default_value = spec
    if emit: i['Emission Color'].default_value = lin(emit); i['Emission Strength'].default_value = power
    if film: i['Thin Film Thickness'].default_value = film; i['Thin Film IOR'].default_value = 1.6
    if sss: i['Subsurface Weight'].default_value = sss; i['Subsurface Radius'].default_value = (.1, .1, .16); i['Subsurface Scale'].default_value = .5
    if sheen: i['Sheen Weight'].default_value = sheen; i['Sheen Roughness'].default_value = .35
    return m
def letter(m):
    z = np.load('b.npz'); v = z['v'].copy(); v[:, 0] = (v[:, 0] - CX) * K; v[:, 1] = (v[:, 1] - CY) * K; v[:, 2] = (v[:, 2] + R) * K
    me = bpy.data.meshes.new('b'); me.from_pydata(v.tolist(), [], z['f'].tolist()); me.update()
    bm = bmesh.new(); bm.from_mesh(me); bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(me); bm.free()
    me.polygons.foreach_set('use_smooth', [True] * len(me.polygons)); me.materials.append(m); o = link(me, 'b'); q = o.modifiers.new('s', 'SMOOTH'); q.factor = .5; q.iterations = 90; return o
def area(loc, size, power, color='FFFFFF', look=(0, 0, 0), camera=False, size_y=None):
    l = bpy.data.lights.new('a', 'AREA'); l.shape = 'RECTANGLE'; l.size = size; l.size_y = size_y or size; l.energy = power; l.color = lin(color)[:3]
    o = bpy.data.objects.new('a', l); sc.collection.objects.link(o); o.location = loc
    o.rotation_euler = (Vector(look) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler(); o.visible_camera = camera; return o
def studio(top='FFFFFF', low='101830', front=.35, base=.6, key=9, side=5, fill=1.6, tint='FFFFFF', sharp=.06, seen=1.0):
    """Everything glossy mirrors this: a wide softbox above, a strip on each side, a thin bounce from below, a calm darker front."""
    w, h = 1024, 512; V, U = np.mgrid[0:h, 0:w]; th = (U + .5) / w * 2 * np.pi - np.pi; ph = (V + .5) / h * np.pi - np.pi / 2
    x, y, z = np.cos(ph) * np.cos(th), np.cos(ph) * np.sin(th), np.sin(ph); lo, hi, tn = (np.array(lin(c)[:3]) for c in (low, top, tint))
    t = np.clip((y + 1) / 2, 0, 1)[..., None]; t = t * t * (3 - 2 * t); c = (lo + (hi - lo) * t) * base
    c = c * (1 - (1 - front) * np.exp(-((1 - z) / .10) ** 2))[..., None]
    box = lambda a, m, r: 1 / (1 + np.exp(-(r - np.abs(a - m)) / sharp * 4))
    yy, xx = y / (np.abs(z) + .35), x / (np.abs(z) + .35); up = (z > -.2)
    c += (box(xx, 0, 1.15) * box(yy, 1.05, .32) * up * key)[..., None] * tn
    c += (box(xx, 1.35, .16) * box(yy, .1, .95) * up * side)[..., None] * tn
    c += (box(xx, -1.45, .10) * box(yy, -.1, .8) * up * side * .6)[..., None] * tn
    c += (box(xx, 0, .9) * box(yy, -1.35, .07) * up * fill)[..., None] * tn
    im = bpy.data.images.new('env', w, h, float_buffer=True); im.colorspace_settings.name = 'Linear Rec.709'
    im.pixels.foreach_set(np.concatenate([c, np.ones((h, w, 1))], 2).astype('f4').ravel())
    W = bpy.data.worlds.new('w'); sc.world = W; W.use_nodes = True; N, L = W.node_tree.nodes, W.node_tree.links
    e = N.new('ShaderNodeTexEnvironment'); e.image = im; L.new(e.outputs[0], N['Background'].inputs[0]); N['Background'].inputs[1].default_value = seen
view = 'Khronos PBR Neutral'
studio(top='F2F6FF', low='0A2FB8', base=.85, front=.85, key=5, side=2.4, sharp=.4); letter(mat('m', 'F8FAFF', .07, metal=1))
c = bpy.data.cameras.new('c'); cam = bpy.data.objects.new('c', c); sc.collection.objects.link(cam); sc.camera = cam
cam.location = (0, 0, 9); c.lens = 36 * 9 / 2; c.sensor_width = 36   # frames the 2-wide tile at z = 0
r = sc.render; r.engine = 'CYCLES'; y = sc.cycles; y.samples = SPP; y.use_denoising = True; y.denoiser = 'OPENIMAGEDENOISE'
y.max_bounces = 16; y.transmission_bounces = 14; y.glossy_bounces = 8; y.caustics_refractive = True; y.caustics_reflective = False; y.blur_glossy = .3; y.sample_clamp_indirect = 6
r.resolution_x = r.resolution_y = PX; sc.view_settings.view_transform = view

r.image_settings.file_format = 'PNG'; r.image_settings.color_mode = 'RGBA'; r.film_transparent = True; r.filepath = OUT
p = bpy.context.preferences.addons['cycles'].preferences; p.compute_device_type = 'METAL'; p.get_devices()
for d in p.devices: d.use = d.type == 'METAL'
y.device = 'GPU'; bpy.ops.render.render(write_still=True)
