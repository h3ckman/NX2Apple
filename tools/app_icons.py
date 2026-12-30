#!/usr/bin/env python3
"""Make the iPhone app's icons from one drawing and one list entry each. How to add one: frontend-ios/Icons/README.md.

frontend-ios/Icons/icons.json lists them in the order both apps show, the default one first. For every <name>.svg next to it this writes

    frontend-ios/Icons/<name>.icon                              the Icon Composer document, which the iPhone app's project takes as it is
    frontend-ios/Sources/ShellUI/Resources/Icons/Icon-<name>.png    the preview both apps show, also the flat icon where Xcode cannot render one
    frontend-ios/LauncherTheme/.../BuiltInIcons.swift           the list with its titles, for both apps

The default icon, AppIcon, has no drawing here: it is edited in Icon Composer (frontend-ios/AppIcon.icon). Previews are drawn by Icon
Composer's own exporter, which comes with Xcode. previews.json holds the digest of the document each one was drawn from, so that --check
needs no Xcode.

    python3 tools/app_icons.py            # write what is new or changed
    python3 tools/app_icons.py --check    # exit 1 when something is out of date
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ICONS = Path('frontend-ios/Icons')
PREVIEWS = Path('frontend-ios/Sources/ShellUI/Resources/Icons')
SWIFT = Path('frontend-ios/LauncherTheme/Sources/LauncherTheme/BuiltInIcons.swift')
DIGESTS = ICONS / 'previews.json'
DEFAULT = 'AppIcon'
PREVIEW_SIZE = 192   # pixels: 64 points on the iPhone's densest screens, and enough for the flat 180 pixel icon
SVG = 'http://www.w3.org/2000/svg'
ET.register_namespace('', SVG)


class IconError(Exception):
    """Something in the list or a drawing that this tool cannot use. The text says what was expected."""


@dataclass(frozen=True, eq=False)
class Icon:
    name: str
    title: dict[str, str]

    @property
    def document(self) -> Path:
        return Path('frontend-ios/AppIcon.icon') if self.name == DEFAULT else ICONS / f'{self.name}.icon'

    @property
    def preview(self) -> Path:
        return PREVIEWS / f'Icon-{self.name}.png'


def load(root: Path) -> list[Icon]:
    languages = {p.stem for p in (root / 'frontend/l10n').glob('*.json')}
    icons: list[Icon] = []
    for entry in json.loads((root / ICONS / 'icons.json').read_text(encoding='utf-8')):
        icon = Icon(entry['name'], entry['title'])
        if not re.fullmatch('[A-Za-z][A-Za-z0-9]*', icon.name):
            raise IconError(f'{icon.name!r}: a name has only letters and digits and starts with a letter')
        if icon.name.lower() in (i.name.lower() for i in icons):
            raise IconError(f'{icon.name} is already in icons.json')
        missing = sorted(languages - {code for code, text in icon.title.items() if text.strip()})
        if missing:
            raise IconError(f"{icon.name} has no title in {', '.join(missing)}")
        if unknown := sorted(set(icon.title) - languages):
            raise IconError(f"{icon.name} has a title in {', '.join(unknown)}, which frontend/l10n does not have")
        if icon.name != DEFAULT and not (root / ICONS / f'{icon.name}.svg').is_file():
            raise IconError(f'{icon.name} is in icons.json, but there is no {icon.name}.svg')
        icons.append(icon)
    if not icons or icons[0].name != DEFAULT:
        raise IconError(f'icons.json starts with {DEFAULT}, the default icon')
    for drawing in sorted((root / ICONS).glob('*.svg')):
        if drawing.stem not in {i.name for i in icons}:
            raise IconError(f'{drawing.name} is not in icons.json')
    return icons


def rgb(code: str, brightness: float = 1) -> str:
    if not re.fullmatch('#[0-9A-Fa-f]{6}', code or ''):
        raise IconError(f'{code!r}: expected a color as #RRGGBB')
    return 'srgb:' + ','.join(f'{int(code[i:i + 2], 16) / 255 * brightness:.5f}' for i in (1, 3, 5)) + ',1.00000'


def background(rect: ET.Element, svg: ET.Element, brightness: float) -> dict:
    """The background's fill for Icon Composer: one color, or a gradient from top to bottom."""
    fill = rect.get('fill', '')
    if not (reference := re.fullmatch(r'url\(#(.+)\)', fill)):
        return {'solid': rgb(fill, brightness)}
    gradient = next((g for g in svg.iter(f'{{{SVG}}}linearGradient') if g.get('id') == reference[1]), None)
    stops = [] if gradient is None else [s.get('stop-color', '') for s in gradient.iter(f'{{{SVG}}}stop')]
    if len(stops) != 2:
        raise IconError(f'the background fill {fill} must be a linearGradient with two stops, the top and the bottom color')
    return {'linear-gradient': [rgb(s, brightness) for s in stops]}


def compose(name: str, text: str) -> dict[str, str]:
    """The files of the Icon Composer document for a drawing: icon.json and one SVG for each layer."""
    try:
        svg = ET.fromstring(text)
    except ET.ParseError as error:
        raise IconError(f'{name}.svg is not a valid SVG: {error}') from error
    try:
        box = [float(v) for v in svg.get('viewBox', '').split()]
    except ValueError:
        box = []
    if len(box) != 4 or box[2] != box[3]:
        raise IconError(f'{name}.svg needs a square viewBox')
    for tag, why in (('text', 'its font may be missing on another Mac, so turn it into outlines'), ('image', 'only shapes stay sharp at every size')):
        if next(svg.iter(f'{{{SVG}}}{tag}'), None) is not None:
            raise IconError(f'{name}.svg has a {tag} element: {why}')
    defs = svg.findall(f'{{{SVG}}}defs')
    shapes = [e for e in svg if e.tag not in (f'{{{SVG}}}defs', f'{{{SVG}}}title', f'{{{SVG}}}desc')]
    if len(shapes) < 2:
        raise IconError(f'{name}.svg needs a background and at least one shape on it')
    files, layers = {}, []
    for shape in shapes[1:]:
        layer = shape.get('id', '')
        if not re.fullmatch('[a-z][a-z0-9-]*', layer) or f'Assets/{layer}.svg' in files:
            raise IconError(f'{name}.svg: every shape on the background needs its own id in small letters, found {layer!r}')
        try:
            tint = float(shape.get('data-tint', '1'))
        except ValueError:
            tint = -1
        if not 0 <= tint <= 1:
            raise IconError(f'{name}.svg: data-tint of {layer} is a gray from 0 (black) to 1 (white)')
        drawn = copy.deepcopy(shape)
        drawn.attrib.pop('data-tint', None)
        drawn.tail = None
        asset = ET.Element(f'{{{SVG}}}svg', {'width': '1024', 'height': '1024', 'viewBox': svg.get('viewBox')})
        used = ET.tostring(drawn, encoding='unicode')
        fills = [copy.deepcopy(d) for group in defs for d in group if f"#{d.get('id')})" in used]
        if fills:
            ET.SubElement(asset, f'{{{SVG}}}defs').extend(fills)
        asset.append(drawn)
        files[f'Assets/{layer}.svg'] = ET.tostring(asset, encoding='unicode') + '\n'
        layers.append({'fill-specializations': [{'value': 'automatic'}, {'appearance': 'tinted', 'value': {'solid': f'extended-gray:{tint:.5f},1.00000'}}],
                       'glass': True, 'image-name': f'{layer}.svg', 'name': layer})
    document = {
        'fill-specializations': [{'value': background(shapes[0], svg, 1)}, {'appearance': 'dark', 'value': background(shapes[0], svg, 0.45)}],
        'groups': [{'layers': layers[::-1], 'lighting': 'individual', 'name': 'art', 'shadow': {'kind': 'neutral', 'opacity': 0.5},
                    'specular': True, 'translucency': {'enabled': False, 'value': 0}}],
        'supported-platforms': {'squares': ['iOS']},
    }
    files['icon.json'] = json.dumps(document, indent=2) + '\n'
    return files


def swift(icons: list[Icon]) -> str:
    def text(value: str) -> str:
        return json.dumps(value, ensure_ascii=False)
    lines = ['// Generated by tools/app_icons.py from frontend-ios/Icons/icons.json. Do not edit.', '', 'extension BuiltInIcon {',
             '    /// In the order both apps show them, the default one first.', '    public static let all: [BuiltInIcon] = [']
    for icon in icons:
        titles = ', '.join(f'{text(code)}: {text(icon.title[code])}' for code in sorted(icon.title))
        lines.append(f'        BuiltInIcon(name: {text(icon.name)}, titles: [{titles}]),')
    return '\n'.join([*lines, '    ]', '}', ''])


def digest(files: dict[str, str]) -> str:
    parts = hashlib.sha256(f'{PREVIEW_SIZE}\0'.encode())
    for path in sorted(files):
        parts.update(f'{path}\0{files[path]}\0'.encode())
    return parts.hexdigest()


def expected(root: Path) -> tuple[dict[Path, str], dict[Icon, str]]:
    """The text files to write, and the digest of every icon's document."""
    texts, digests = {}, {}
    for icon in (icons := load(root)):
        if icon.name == DEFAULT:
            folder = root / icon.document
            files = {p.relative_to(folder).as_posix(): p.read_text(encoding='utf-8') for p in folder.rglob('*') if p.suffix in ('.json', '.svg')}
        else:
            files = compose(icon.name, (root / ICONS / f'{icon.name}.svg').read_text(encoding='utf-8'))
            texts.update({icon.document / path: text for path, text in files.items()})
        digests[icon] = digest(files)
    texts[SWIFT] = swift(icons)
    return texts, digests


def drawn(root: Path) -> dict[str, str]:
    return json.loads((root / DIGESTS).read_text(encoding='utf-8')) if (root / DIGESTS).is_file() else {}


def leftovers(root: Path, texts: dict[Path, str], digests: dict[Icon, str]) -> list[Path]:
    """Generated files no icon has any more."""
    previews = {icon.preview for icon in digests}
    found = [p.relative_to(root) for folder in (root / ICONS).glob('*.icon') for p in folder.rglob('*') if p.is_file() and p.name != '.DS_Store']
    return [p for p in found if p not in texts] + [q for p in (root / PREVIEWS).glob('Icon-*.png') if (q := p.relative_to(root)) not in previews]


def stale(root: Path) -> list[Path]:
    texts, digests = expected(root)
    old = [p for p, text in texts.items() if not (root / p).is_file() or (root / p).read_text(encoding='utf-8') != text]
    old += [icon.preview for icon, now in digests.items() if drawn(root).get(icon.name) != now or not (root / icon.preview).is_file()]
    return old + leftovers(root, texts, digests)


def render(document: Path, output: Path) -> None:
    """Draws a document as iOS shows it, with Icon Composer's exporter."""
    developer = subprocess.run(['xcode-select', '-p'], capture_output=True, text=True, check=True).stdout.strip()
    tool = Path(developer).parent / 'Applications/Icon Composer.app/Contents/Executables/ictool'
    if not tool.is_file():
        raise IconError(f'drawing the previews needs Xcode 26 or later with Icon Composer, not found at {tool}')
    size = str(PREVIEW_SIZE)
    result = subprocess.run([tool, document, '--export-image', '--output-file', output, '--platform', 'iOS', '--rendition', 'Default',
                             '--width', size, '--height', size, '--scale', '1'], capture_output=True, text=True, check=False)
    if result.returncode or not output.is_file():
        raise IconError(f'Icon Composer could not draw {document.name}: {(result.stdout + result.stderr).strip()[-400:]}')
    # It writes 16 bits per color in Display P3. As 8-bit sRGB the file is less than half as large.
    subprocess.run(['/usr/bin/sips', '--matchTo', '/System/Library/ColorSync/Profiles/sRGB Profile.icc', output, '--out', output],
                   stdout=subprocess.DEVNULL, check=True)


def write(root: Path) -> list[Path]:
    changed = stale(root)
    texts, digests = expected(root)
    for path in leftovers(root, texts, digests):
        (root / path).unlink()
    for folder in (root / ICONS).glob('*.icon'):
        if not any(p.is_file() and p.name != '.DS_Store' for p in folder.rglob('*')):
            shutil.rmtree(folder)
    for path, text in texts.items():
        (root / path).parent.mkdir(parents=True, exist_ok=True)
        (root / path).write_text(text, encoding='utf-8')
    before = drawn(root)
    (root / PREVIEWS).mkdir(parents=True, exist_ok=True)
    for icon, now in digests.items():
        if before.get(icon.name) != now or not (root / icon.preview).is_file():
            render(root / icon.document, root / icon.preview)
    (root / DIGESTS).write_text(json.dumps({icon.name: now for icon, now in digests.items()}, indent=2) + '\n', encoding='utf-8')
    return changed


def main(arguments: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--check', action='store_true', help='write nothing, exit 1 when something is out of date')
    options = parser.parse_args(arguments)
    try:
        if options.check:
            if old := stale(ROOT):
                print('out of date, run python3 tools/app_icons.py: ' + ', '.join(map(str, old)), file=sys.stderr)
                return 1
            return 0
        for path in write(ROOT):
            print(path)
    except IconError as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
