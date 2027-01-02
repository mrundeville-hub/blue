# Draws Resources/appicons, the other icons of Settings → Appearance. The tiles and the glass are Apple's own: Icon Composer renders them.
# Needs Xcode, Blender and Python with numpy, scipy, scikit-image and pillow.
# Run: python3 scripts/icons/draw.py [folder]
import json, os, re, subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageChops, ImageFilter
from scipy.ndimage import gaussian_filter
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else HERE + '/../../Resources/appicons')
os.makedirs(OUT, exist_ok=True); os.chdir(tempfile.mkdtemp())
def run(*a): subprocess.run(a, check=True, stdout=subprocess.DEVNULL)

def color(h): return 'srgb:' + ','.join('%.5f' % (int(h[i:i + 2], 16) / 255) for i in (0, 2, 4)) + ',1.00000'
def fill(f):
    if isinstance(f, str): return {'solid': color(f)}
    return {'linear-gradient': [color(c) for c in f], 'orientation': {'start': {'x': .5, 'y': 0}, 'stop': {'x': .5, 'y': 1}}}
def tile(name, ground, shape=None, ink=None, clear=0, blur=None, shadow=('layer-color', .5), picture=None):
    """An Icon Composer document and its picture, the tile filling the canvas."""
    os.makedirs(f'{name}.icon/Assets'); groups = []
    if shape:
        os.link(shape, f'{name}.icon/Assets/{shape}')
        groups = [{'layers': [{'image-name': shape, 'name': shape, 'glass': True, 'fill': fill(ink), 'position': {'scale': 1, 'translation-in-points': [0, 0]}}],
                   'shadow': {'kind': shadow[0], 'opacity': shadow[1]}, 'specular': True, 'lighting': 'individual', 'translucency': {'enabled': clear > 0, 'value': clear}} | ({'blur-material': blur} if blur else {})]
    if picture:   # lies under the word instead of a plain ground
        os.link(picture, f'{name}.icon/Assets/{picture}')
        groups.append({'layers': [{'image-name': picture, 'name': picture, 'glass': False, 'position': {'scale': 1, 'translation-in-points': [0, 0]}}],
                       'shadow': {'kind': 'none', 'opacity': 0}, 'specular': False, 'translucency': {'enabled': False, 'value': 0}})
    json.dump({'fill': fill(ground), 'groups': groups, 'supported-platforms': {'circles': ['watchOS'], 'squares': 'shared'}}, open(f'{name}.icon/icon.json', 'w'))
    run('/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool', f'{name}.icon', '--export-image', '--output-file', f'{name}.png',
        '--platform', 'macOS', '--rendition', 'Default', '--width', '1024', '--height', '1024', '--scale', '1')
    return Image.open(f'{name}.png').convert('RGBA')
def shade(alpha, down, blur, share, ink):
    s = Image.new('RGBA', alpha.size, ink + (0,)); s.putalpha(ImageChops.offset(alpha, 0, down).filter(ImageFilter.GaussianBlur(blur)).point(lambda v: int(v * share))); return s
def lay(tile, thing):
    for down, blur, share in ((16, 16, .45), (5, 4, .36)):
        s = shade(thing.getchannel('A'), down, blur, share, (0, 10, 60)); s.putalpha(ImageChops.multiply(s.getchannel('A'), tile.getchannel('A'))); tile = Image.alpha_composite(tile, s)
    return Image.alpha_composite(tile, thing)
def save(name, tile):
    """In the Dock an icon is 824 of 1024 with a soft shadow, as in scripts/make-icon.swift."""
    c = Image.new('RGBA', (1024, 1024)); c.paste(tile.resize((824, 824), Image.LANCZOS), (100, 100))
    Image.alpha_composite(shade(c.getchannel('A'), 10, 11, .3, (0, 0, 0)), c).resize((512, 512), Image.LANCZOS).save('out.png')
    run('sips', '-s', 'format', 'heic', '-s', 'formatOptions', '85', 'out.png', '--out', f'{OUT}/{name}.heic')

def mask():
    """The word, white on black."""
    svg = open('word.svg').read().replace('fill="#ffffff"', 'fill="#000"'); at = svg.index('<g'); open('mask.svg', 'w').write(svg[:at] + '<rect width="1024" height="1024" fill="#fff"/>' + svg[at:])
    run('qlmanage', '-t', '-s', '1024', '-o', '.', 'mask.svg'); ImageChops.invert(Image.open('mask.svg.png').convert('RGB').convert('L')).save('mask.png')
def cut(sheet):
    """The word cut out of a sheet of paper; Klein blue lies under it."""
    hole = Image.open('mask.png'); n = 1024; r = np.random.default_rng(3)
    fine = gaussian_filter(r.normal(0, 1, (n, n)), 1.2); fibre = np.asarray(Image.fromarray(r.normal(0, 1, (n // 8, n // 2)).astype('f4')).resize((n, n), Image.BICUBIC))
    def grain(im, k): return Image.fromarray(np.clip(np.asarray(im.convert('RGB'), float) + (fine / fine.std() * k + fibre / fibre.std() * k * .35)[..., None], 0, 255).astype('u1')).convert('RGBA')
    t = np.linspace(0, 1, n)[:, None, None]; under = grain(Image.fromarray(np.broadcast_to(np.array([10, 62, 214]) * (1 - t) + np.array([0, 40, 150]) * t, (n, n, 3)).astype('u1')), 3)
    for down, blur, share in ((26, 14, .55), (9, 5, .5)):
        edge = ImageChops.offset(ImageChops.invert(hole), down // 3, down).filter(ImageFilter.GaussianBlur(blur)); under = Image.composite(Image.new('RGBA', (n, n), (0, 10, 60, 255)), under, edge.point(lambda v: int(v * share)))
    out = Image.composite(under, grain(sheet, 3.2), hole); rim = ImageChops.subtract(ImageChops.offset(hole, 0, 3), hole).filter(ImageFilter.GaussianBlur(.6))
    out = Image.composite(Image.new('RGBA', (n, n), (255, 255, 255, 255)), out, rim.point(lambda v: int(v * .8))); out.putalpha(sheet.getchannel('A')); return out

run('swift', HERE + '/letters.swift'); mask(); run(sys.executable, HERE + '/mesh.py'); run(sys.executable, HERE + '/materials.py'); run('blender', '-b', '-P', HERE + '/chrome.py', '--', os.getcwd() + '/chrome-b.png', '1024', '96')
KLEIN, PAPER = ['1C56F5', '001C86'], ['FFFFFF', 'E9ECF4']
save('white', tile('white', PAPER, 'word.svg', ['1450F0', '002FA7']))
save('glass', tile('glass', KLEIN, 'word.svg', 'FFFFFF', .55, .4))
save('sky', tile('sky', ['7DB4FF', '1246E8'], 'word.svg', 'FFFFFF', .35))
save('night', tile('night', ['1B1D26', '050507'], 'word.svg', ['A9C7FF', '3E78FF'], .15))
save('b-glass', tile('b-glass', KLEIN, 'b.svg', 'FFFFFF', .6, .4))
save('b-white', tile('b-white', PAPER, 'b.svg', ['1F62FF', '002FA7']))
save('chrome', lay(tile('chrome', KLEIN), Image.open('chrome-b.png').convert('RGBA')))
# These go with the themes.
LIGHT = ['FFFFFF', 'F2F3F8']
for name, ink, shadow in (('opal', ['20242E', '0B0D13'], .25), ('mist', ['1D4E78', '0C2F4E'], .3), ('graphite', ['FFFFFF', 'C4C8D0'], .45), ('forest', ['FFFFFF', 'E3F1EA'], .45), ('sea', LIGHT, .7),
                          ('dusk', ['FFFFFF', 'FFF1EC'], .35), ('rose', ['B22E5B', '8C1A43'], .25), ('orbit', LIGHT, .5)):
    save(name, tile(name, '000000', 'word.svg', ink, shadow=('neutral', shadow), picture=f'ground-{name}.png'))
save('sand', tile('sand', '000000', picture='ground-sand.png'))   # the word is pressed into it
save('paper', cut(tile('paper', 'F1EBDF')))
# Code editors' themes: the ground and four colors of their code, nothing else.
def flat(name, ground, *inks):
    svg = open('word.svg').read(); at = svg.index('<g'); inks = iter(inks)
    open(f'{name}.svg', 'w').write(svg[:at] + f'<rect width="1024" height="1024" fill="#{ground}"/>' + re.sub('<path ', lambda _: f'<path fill="#{next(inks)}" ', svg[at:]))
    run('qlmanage', '-t', '-s', '1024', '-o', '.', f'{name}.svg'); out = Image.open(f'{name}.svg.png').convert('RGBA'); out.putalpha(EDGE); save(name, out)
EDGE = tile('edge', '000000').getchannel('A')
for line in """tokyo-night 1A1B26 7AA2F7 BB9AF7 7DCFFF 9ECE6A
catppuccin 1E1E2E CBA6F7 89B4FA A6E3A1 FAB387
latte EFF1F5 8839EF 1E66F5 40A02B FE640B
dracula 282A36 BD93F9 FF79C6 8BE9FD 50FA7B
nord 2E3440 88C0D0 81A1C1 A3BE8C EBCB8B
gruvbox 282828 FABD2F FB4934 B8BB26 83A598
one-dark 282C34 61AFEF C678DD 98C379 E5C07B
rose-pine 191724 EBBCBA EB6F92 C4A7E7 9CCFD8
everforest 2D353B A7C080 DBBC7F E67E80 7FBBB3
kanagawa 1F1F28 7E9CD8 957FB8 98BB6C E6C384
monokai 272822 A6E22E F92672 E6DB74 66D9EF
solarized 002B36 2AA198 268BD2 859900 B58900""".splitlines(): flat(*line.split())
