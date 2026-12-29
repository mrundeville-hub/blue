# Draws Resources/appicons, the other icons of Settings → Appearance. The tiles and the glass are Apple's own: Icon Composer renders them.
# Needs Xcode, Blender and Python with numpy, scipy, scikit-image and pillow.
# Run: python3 scripts/icons/draw.py [folder]
import json, os, subprocess, sys, tempfile
from PIL import Image, ImageChops, ImageFilter
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else HERE + '/../../Resources/appicons')
os.makedirs(OUT, exist_ok=True); os.chdir(tempfile.mkdtemp())
def run(*a): subprocess.run(a, check=True, stdout=subprocess.DEVNULL)

def color(h): return 'srgb:' + ','.join('%.5f' % (int(h[i:i + 2], 16) / 255) for i in (0, 2, 4)) + ',1.00000'
def fill(f):
    if isinstance(f, str): return {'solid': color(f)}
    return {'linear-gradient': [color(c) for c in f], 'orientation': {'start': {'x': .5, 'y': 0}, 'stop': {'x': .5, 'y': 1}}}
def tile(name, ground, shape=None, ink=None, clear=0, blur=None):
    """An Icon Composer document and its picture, the tile filling the canvas."""
    os.makedirs(f'{name}.icon/Assets'); groups = []
    if shape:
        os.link(shape, f'{name}.icon/Assets/{shape}')
        groups = [{'layers': [{'image-name': shape, 'name': shape, 'glass': True, 'fill': fill(ink), 'position': {'scale': 1, 'translation-in-points': [0, 0]}}],
                   'shadow': {'kind': 'layer-color', 'opacity': .5}, 'specular': True, 'lighting': 'individual', 'translucency': {'enabled': clear > 0, 'value': clear}} | ({'blur-material': blur} if blur else {})]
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

run('swift', HERE + '/letters.swift'); run(sys.executable, HERE + '/mesh.py'); run('blender', '-b', '-P', HERE + '/chrome.py', '--', os.getcwd() + '/chrome-b.png', '1024', '96')
KLEIN, PAPER = ['1C56F5', '001C86'], ['FFFFFF', 'E9ECF4']
save('white', tile('white', PAPER, 'word.svg', ['1450F0', '002FA7']))
save('glass', tile('glass', KLEIN, 'word.svg', 'FFFFFF', .55, .4))
save('sky', tile('sky', ['7DB4FF', '1246E8'], 'word.svg', 'FFFFFF', .35))
save('night', tile('night', ['1B1D26', '050507'], 'word.svg', ['A9C7FF', '3E78FF'], .15))
save('b-glass', tile('b-glass', KLEIN, 'b.svg', 'FFFFFF', .6, .4))
save('b-white', tile('b-white', PAPER, 'b.svg', ['1F62FF', '002FA7']))
save('chrome', lay(tile('chrome', KLEIN), Image.open('chrome-b.png').convert('RGBA')))
