"""The iPhone app's icons are made from one drawing and one list entry each (frontend-ios/Icons/README.md)."""
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import app_icons  # noqa: E402

STAR = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#204060"/><stop offset="1" stop-color="#000000"/></linearGradient></defs>
<rect id="background" width="100" height="100" fill="url(#sky)"/>
<circle id="moon" cx="50" cy="50" r="30" fill="#FFFFFF" data-tint="0.4"/>
<g id="star"><path d="M50 20l10 20h-20z" fill="#FFEE88"/></g>
</svg>'''


class AppIconsTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        shutil.copytree(app_icons.ROOT / 'frontend-ios/Icons', self.root / 'frontend-ios/Icons')
        shutil.copytree(app_icons.ROOT / 'frontend-ios/AppIcon.icon', self.root / 'frontend-ios/AppIcon.icon')
        shutil.copytree(app_icons.ROOT / 'frontend/l10n', self.root / 'frontend/l10n')
        for path in (app_icons.SWIFT, app_icons.PREVIEWS):
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(app_icons.ROOT / app_icons.PREVIEWS, self.root / app_icons.PREVIEWS)
        shutil.copy(app_icons.ROOT / app_icons.SWIFT, self.root / app_icons.SWIFT)
        self.list = self.root / 'frontend-ios/Icons/icons.json'

    def render(self, document, output):
        output.write_bytes(b'\x89PNG\r\n\x1a\n' + document.name.encode())

    def add(self, name='Star', svg=STAR, **change):
        icons = json.loads(self.list.read_text(encoding='utf-8'))
        languages = [p.stem for p in (self.root / 'frontend/l10n').glob('*.json')]
        icons.append({'name': name, 'title': {code: f'Star {code}' for code in languages}} | change)
        self.list.write_text(json.dumps(icons), encoding='utf-8')
        if svg:
            (self.root / f'frontend-ios/Icons/{name}.svg').write_text(svg, encoding='utf-8')

    def test_committed_files_are_current(self):
        self.assertEqual(app_icons.main(['--check']), 0, 'run python3 tools/app_icons.py and commit the result')

    def test_one_drawing_and_one_entry_make_an_icon_everywhere(self):
        self.assertEqual(app_icons.stale(self.root), [])
        self.add()
        self.assertTrue(app_icons.stale(self.root))
        with mock.patch.object(app_icons, 'render', side_effect=self.render) as render:
            app_icons.write(self.root)
        self.assertEqual([c.args[0].name for c in render.call_args_list], ['Star.icon'], 'only the new icon is drawn again')
        self.assertEqual(app_icons.stale(self.root), [])
        self.assertIn('BuiltInIcon(name: "Star"', (self.root / app_icons.SWIFT).read_text(encoding='utf-8'))
        self.assertTrue((self.root / app_icons.PREVIEWS / 'Icon-Star.png').is_file())

    def test_the_document_has_the_background_and_a_layer_for_each_shape(self):
        self.add()
        with mock.patch.object(app_icons, 'render', side_effect=self.render):
            app_icons.write(self.root)
        folder = self.root / 'frontend-ios/Icons/Star.icon'
        document = json.loads((folder / 'icon.json').read_text(encoding='utf-8'))
        light, dark = document['fill-specializations']
        self.assertEqual(light['value']['linear-gradient'], ['srgb:0.12549,0.25098,0.37647,1.00000', 'srgb:0.00000,0.00000,0.00000,1.00000'])
        self.assertEqual(dark['appearance'], 'dark')
        self.assertNotEqual(dark['value'], light['value'])
        layers = document['groups'][0]['layers']
        self.assertEqual([l['name'] for l in layers], ['star', 'moon'], 'Icon Composer lists the front layer first')
        tints = [next(s['value']['solid'] for s in l['fill-specializations'] if s.get('appearance') == 'tinted') for l in layers]
        self.assertEqual(tints, ['extended-gray:1.00000,1.00000', 'extended-gray:0.40000,1.00000'])
        for layer in layers:
            self.assertTrue((folder / 'Assets' / layer['image-name']).is_file())
        self.assertNotIn('background', (folder / 'Assets/moon.svg').read_text(encoding='utf-8'))

    def test_an_icon_taken_off_the_list_leaves_nothing_behind(self):
        icons = json.loads(self.list.read_text(encoding='utf-8'))
        gone = icons.pop()['name']
        self.list.write_text(json.dumps(icons), encoding='utf-8')
        (self.root / f'frontend-ios/Icons/{gone}.svg').unlink()
        with mock.patch.object(app_icons, 'render', side_effect=self.render) as render:
            app_icons.write(self.root)
            render.assert_not_called()
        self.assertFalse((self.root / f'frontend-ios/Icons/{gone}.icon').exists())
        self.assertFalse((self.root / app_icons.PREVIEWS / f'Icon-{gone}.png').exists())
        self.assertEqual(app_icons.stale(self.root), [])

    def test_a_mistake_says_what_was_expected(self):
        def problem(expected, **entry):
            with self.subTest(expected):
                before = self.list.read_text(encoding='utf-8')
                self.add(**entry)
                with self.assertRaisesRegex(app_icons.IconError, expected):
                    app_icons.write(self.root)
                self.list.write_text(before, encoding='utf-8')
                if entry.get('svg', STAR):   # not for `controller`, which is Controller.svg on a Mac's disk
                    (self.root / f"frontend-ios/Icons/{entry.get('name', 'Star')}.svg").unlink()
        problem('letters and digits', name='my star')
        problem('already', name='controller', svg=None)
        problem('Star.svg', svg=None)
        problem('title in de', title={'en': 'Star'})
        problem('square', svg=STAR.replace('0 0 100 100', '0 0 100 90'))
        problem('one shape', svg=STAR[:STAR.index('<circle')] + '</svg>')
        problem('id', svg=STAR.replace(' id="moon"', ''))
        problem('data-tint', svg=STAR.replace('0.4', '4'))
        problem('text', svg=STAR.replace('</g>', '<text>Hi</text></g>'))
        problem('image', svg=STAR.replace('</g>', '<image href="a.png"/></g>'))
        (self.root / 'frontend-ios/Icons/Unlisted.svg').write_text(STAR, encoding='utf-8')
        with self.assertRaisesRegex(app_icons.IconError, 'Unlisted.svg is not in icons.json'):
            app_icons.write(self.root)

    def test_the_first_icon_is_the_default_one(self):
        self.assertEqual(app_icons.load(app_icons.ROOT)[0].name, 'AppIcon')


if __name__ == '__main__':
    unittest.main()
