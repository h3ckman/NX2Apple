"""tools/custom_engine.py: what an app gets stamped with, and publishing the engine for its Custom channel. No network, no real gh, and the
keychain is a dictionary. Signatures are real (macOS makes and checks them), so those tests need a Mac with Swift."""
import base64
import contextlib
import io
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import custom_engine as C
import release_manifest as R

PIN, NEXT_PIN = 'a' * 40, 'b' * 40
SWIFT = sys.platform == 'darwin' and shutil.which('swift') is not None
KEY = base64.b64encode(bytes(range(32))).decode()


def git(root, *a):
    return subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', *a], cwd=root, check=True, capture_output=True, text=True).stdout.strip()


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='test-custom-engine-'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.root = self.tmp / 'repo'
        (self.root / 'frontend/Sources/NXCore').mkdir(parents=True)
        self.source('https://github.com/someone/nxnative.git')
        self.pub(KEY)
        self.interface(1)

    def source(self, text): (self.root / '.engine-source').write_text(text + '\n')
    def pub(self, key): (self.root / C.PUB).write_text(f'# comment\n{key}\n')
    def interface(self, n):
        (self.root / R.INTERFACE_FILE).write_text(f'package enum EngineManifest {{\n    package static let appInterface = {n}\n}}\n')

    def run_tool(self, *args):
        """(exit code, everything it printed)"""
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out): code = C.main([*args, '--root', str(self.root)])
        return code, out.getvalue()


class Stamp(Case):
    def setUp(self):
        super().setUp()
        self.plist = self.tmp / 'Info.plist'
        self.plist.write_bytes(plistlib.dumps({'CFBundleName': 'NX2Apple', 'NSHighResolutionCapable': True}))
        git(self.root, 'init', '-q'); git(self.root, 'add', '.'); git(self.root, 'commit', '-qm', 'one')

    def values(self): return plistlib.loads(self.plist.read_bytes())

    def test_the_app_gets_the_repository_the_key_and_the_time(self):
        code, _ = self.run_tool('stamp', str(self.plist))
        self.assertEqual(code, 0)
        v = self.values()
        self.assertEqual(v['NX2AppleEngineRepository'], 'someone/nxnative')
        self.assertEqual(v['NX2AppleEnginePublicKey'], KEY)
        self.assertRegex(v['NX2AppleEngineBuilt'], r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')
        self.assertEqual(v['CFBundleName'], 'NX2Apple'); self.assertIs(v['NSHighResolutionCapable'], True)

    def test_the_time_is_the_commits_so_an_old_checkout_makes_no_new_engine(self):
        date = '2026-01-02T03:04:05Z'
        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-q', '--amend', '-m', 'old'], cwd=self.root, check=True,
                       env={**C.P.clean_env(), 'GIT_COMMITTER_DATE': date})
        self.run_tool('stamp', str(self.plist)); self.assertEqual(self.values()['NX2AppleEngineBuilt'], date)
        self.source('https://github.com/someone/nxnative.git\n')
        self.run_tool('stamp', str(self.plist)); self.assertGreater(self.values()['NX2AppleEngineBuilt'], date, 'changed since: it is of now')

    def test_the_names_are_the_ones_the_app_reads(self):
        swift = (ROOT / 'frontend/Sources/NXCore/CustomEngine.swift').read_text()
        for name in (C.REPOSITORY_KEY, C.PUBLIC_KEY_KEY, C.BUILT_KEY): self.assertIn(f'"{name}"', swift)
        self.assertIn(f'static let tag = "{C.TAG}"', swift)

    def test_a_checkout_without_a_key_changes_nothing(self):
        (self.root / C.PUB).unlink()
        before = self.plist.read_bytes()
        code, out = self.run_tool('stamp', str(self.plist))
        self.assertEqual(code, 0); self.assertEqual(self.plist.read_bytes(), before); self.assertIn('no Custom channel', out)

    def test_a_key_with_an_address_that_is_not_on_github_stops_the_build(self):
        self.source('https://example.com/nxnative.git')
        code, out = self.run_tool('stamp', str(self.plist))
        self.assertEqual(code, 2); self.assertIn('example.com', out)

    def test_a_malformed_key_stops_the_build(self):
        self.pub('bm90IGEga2V5')
        self.assertEqual(self.run_tool('stamp', str(self.plist))[0], 2)

    def test_both_ways_to_build_the_mac_app_stamp_it_before_they_sign_it(self):
        for name in ('tools/try-local', '.github/workflows/build-mac-app.yml'):
            text = (ROOT / name).read_text()
            self.assertEqual(len(re.findall(r'custom_engine\.py stamp "\$(?:app|APP)/Contents/Info\.plist"', text)), 1, name)
            self.assertLess(text.index('custom_engine.py stamp'), text.index('codesign --force --deep --sign -'), name)


@unittest.skipUnless(SWIFT, 'needs macOS with Swift (CryptoKit)')
class Keys(Case):
    def setUp(self):
        super().setUp()
        self.keychain = {}
        def save(repo, key):
            if repo in self.keychain: raise C.Fail('there is a key already')
            self.keychain[repo] = key
        for name, f in (('save_key', save), ('saved_key', self.keychain.get)):
            p = mock.patch.object(C, name, f); p.start(); self.addCleanup(p.stop)

    def test_keygen_keeps_the_private_half_in_the_keychain_and_never_shows_it(self):
        (self.root / C.PUB).unlink()
        code, out = self.run_tool('keygen')
        self.assertEqual(code, 0, out)
        private = self.keychain['someone/nxnative']
        self.assertEqual(len(base64.b64decode(private)), 32)
        self.assertNotIn(private, out)
        self.assertNotIn(private, (self.root / C.PUB).read_text())
        public = R.read_pub(self.root / C.PUB)
        data = self.tmp / 'data'; data.write_bytes(b'exact bytes')
        sig = C.sign(data, private, public)
        self.assertEqual(len(base64.b64decode(sig, validate=True)), 64); self.assertFalse(sig.endswith('\n'))
        with self.assertRaises(C.Fail): C.sign(data, private, KEY)   # not the key of the file the app was built with

    def test_a_swift_that_does_not_run_is_named_as_the_problem(self):
        with mock.patch.object(C.subprocess, 'run', lambda *a, **k: subprocess.CompletedProcess(a, 72, '', 'xcrun: error: no developer tools')):
            with self.assertRaisesRegex(C.Fail, 'no developer tools'): C.new_key_pair()
            with self.assertRaisesRegex(C.Fail, 'no developer tools'): C.verified('a', 'b', KEY)

    def test_keygen_never_replaces_a_key(self):
        code, _ = self.run_tool('keygen')
        self.assertEqual(code, 2, 'the checkout has a public key')
        self.assertEqual(self.keychain, {})
        (self.root / C.PUB).unlink(); self.keychain['someone/nxnative'] = 'old'
        self.assertEqual(self.run_tool('keygen')[0], 2, 'the keychain has a private key')
        self.assertEqual(self.keychain, {'someone/nxnative': 'old'}); self.assertFalse((self.root / C.PUB).exists())


@unittest.skipUnless(SWIFT, 'needs macOS with Swift (CryptoKit)')
class Publish(Case):
    """`publish` on a checkout whose GitHub is a dictionary of release assets."""
    def setUp(self):
        super().setUp()
        private, public = C.new_key_pair()
        self.pub(public)
        git(self.root, 'init', '-q', '-b', 'custom'); git(self.root, 'add', '.'); git(self.root, 'commit', '-qm', 'one')
        git(self.root, 'remote', 'add', 'origin', 'https://github.com/someone/NX2Apple.git')
        self.push()
        self.assets, self.calls, self.commits, self.fail_upload = None, [], [], None
        self.engine(PIN, date='2026-12-20T00:00:00Z')
        for name, f in (('saved_key', lambda repo: private), ('gh', self.gh), ('build_engine', self.build_engine)):
            p = mock.patch.object(C, name, f); p.start(); self.addCleanup(p.stop)
        p = mock.patch.object(R, 'gh', self.gh); p.start(); self.addCleanup(p.stop)

    def push(self, remote='origin'): git(self.root, 'update-ref', f'refs/remotes/{remote}/custom', 'HEAD')

    def engine(self, pin, series='0' * 12, date='2026-12-20T00:00:00Z'):
        self.eid, self.pin, self.date = f'{pin}-{series}', pin, date

    def build_engine(self, root, work):
        z = Path(work) / 'tree.zip'
        with zipfile.ZipFile(z, 'w') as f:
            f.writestr('.engine-id', self.eid + '\n'); f.writestr('.upstream-ref', self.pin + '\n'); f.writestr('.upstream-date', self.date + '\n')
        return z

    def gh(self, *a, check=True):
        self.calls.append(a)
        done = lambda code=0, out='', err='': subprocess.CompletedProcess(a, code, out, err)
        if a[:2] == ('release', 'view'):
            if self.assets is None: return done(1, err='release not found')
            if '--json' not in a: return done()
            return done(out=json.dumps({'assets': [{'name': n, 'digest': 'sha256:' + R.hashlib.sha256(b).hexdigest()} for n, b in self.assets.items()]}))
        if a[:2] == ('release', 'create'): self.assets = {}
        if a[:2] == ('release', 'upload'):
            f = Path(a[3])
            self.assets[f.name] = b'cut off' if f.name == self.fail_upload else f.read_bytes()
        if a[:2] == ('release', 'download'):
            for name in (a[i + 1] for i, x in enumerate(a) if x == '-p'):
                if name in self.assets: (Path(a[a.index('-D') + 1]) / name).write_bytes(self.assets[name])
        if a[:2] == ('release', 'delete-asset'): del self.assets[a[3]]
        if a[0] == 'api': return done(out=''.join(json.dumps(m) + '\n' for m in self.commits))
        return done()

    def published(self): return json.loads(self.assets[R.MANIFEST])
    def names(self): return sorted(self.assets)

    def test_the_first_publish_creates_a_prerelease_with_a_signed_manifest(self):
        code, out = self.run_tool('publish')
        self.assertEqual(code, 0, out)
        create = [c for c in self.calls if c[:2] == ('release', 'create')]
        self.assertEqual(len(create), 1); self.assertEqual(create[0][2], 'engine-custom')
        self.assertIn('--prerelease', create[0]); self.assertIn('--latest=false', create[0])
        self.assertTrue(all('someone/nxnative' in c for c in self.calls if c[0] == 'release'), 'never another repository')
        self.assertEqual(self.names(), [f'NX2Apple-engine-{self.eid}.zip', 'latest.json', 'latest.json.sig'])
        m = self.published()
        self.assertEqual((m['channel'], m['engine_id'], m['pin'], m['interface'], m['upstream_date']), ('custom', self.eid, PIN, 1, self.date))
        self.assertEqual(m['sources'], ['https://github.com/someone/nxnative/releases/download/engine-custom/'])
        self.assertEqual(m['engine']['asset'], f'NX2Apple-engine-{self.eid}.zip')
        self.assertRegex(m['built'], r'Z$')
        (self.tmp / 'm').write_bytes(self.assets['latest.json']); (self.tmp / 's').write_bytes(self.assets['latest.json.sig'])
        self.assertTrue(C.verified(self.tmp / 'm', self.tmp / 's', R.read_pub(self.root / C.PUB)))
        notes = create[0][create[0].index('--notes') + 1]
        for text in (f'https://github.com/someone/nxnative/commit/{PIN}', f'https://github.com/someone/NX2Apple/commit/{git(self.root, "rev-parse", "HEAD")}'):
            self.assertIn(text, notes, 'the release says what it was made from')

    def test_the_next_engine_replaces_the_one_before(self):
        self.run_tool('publish'); first = f'NX2Apple-engine-{self.eid}.zip'
        self.engine(PIN, series='1' * 12)   # the same upstream commit, other patches
        self.calls.clear()
        code, out = self.run_tool('publish')
        self.assertEqual(code, 0, out)
        self.assertNotIn(first, self.names()); self.assertEqual(len(self.names()), 3)
        order = [c[1] for c in self.calls if c[:2] in (('release', 'upload'), ('release', 'delete-asset'))]
        self.assertEqual(order, ['upload', 'upload', 'upload', 'delete-asset'], 'the old engine goes when nothing names it any more')

    def test_other_files_on_the_release_are_left_alone(self):
        self.run_tool('publish'); self.assets['notes.txt'] = b'mine'
        self.engine(PIN, series='1' * 12); self.run_tool('publish')
        self.assertIn('notes.txt', self.names())

    def test_a_publish_that_stopped_halfway_is_repaired_by_the_next(self):
        for damaged in ('latest.json.sig', 'latest.json', 'zip'):
            self.assets = None
            self.run_tool('publish'); good = dict(self.assets)
            name = f'NX2Apple-engine-{self.eid}.zip' if damaged == 'zip' else damaged
            for wreck in ('missing', 'cut off'):
                self.assets = dict(good)
                if wreck == 'missing': del self.assets[name]
                else: self.assets[name] = b'cut off'
                code, out = self.run_tool('publish')
                self.assertEqual(code, 0, out)
                for f in ('latest.json', 'latest.json.sig'): (self.tmp / f).write_bytes(self.assets[f])
                self.assertTrue(C.verified(self.tmp / 'latest.json', self.tmp / 'latest.json.sig', R.read_pub(self.root / C.PUB)), (damaged, wreck))
                self.assertEqual(R.hashlib.sha256(self.assets[f'NX2Apple-engine-{self.eid}.zip']).hexdigest(), self.published()['engine']['sha256'])

    def test_a_raised_interface_is_published_for_the_same_engine(self):
        self.run_tool('publish')
        self.interface(2); git(self.root, 'commit', '-qam', 'two'); self.push()
        self.assertEqual(self.run_tool('publish')[0], 0); self.assertEqual(self.published()['interface'], 2)

    def test_an_older_checkout_is_never_published_over_a_newer_one(self):
        self.run_tool('publish')
        old = '2020-01-01T00:00:00Z'
        git(self.root, 'checkout', '-q', '--orphan', 'older')
        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-qm', 'old'], cwd=self.root, check=True,
                       env={**C.P.clean_env(), 'GIT_COMMITTER_DATE': old, 'GIT_AUTHOR_DATE': old})
        self.push(); self.engine(PIN, series='1' * 12)
        code, out = self.run_tool('publish', '--allow-older')
        self.assertEqual(code, 2); self.assertIn('older commit', out)

    def test_the_same_engine_is_not_published_twice(self):
        self.run_tool('publish'); self.calls.clear()
        code, out = self.run_tool('publish')
        self.assertEqual(code, 0); self.assertIn('already', out)
        self.assertFalse([c for c in self.calls if c[:2] == ('release', 'upload')])

    def test_an_engine_on_an_older_upstream_commit_needs_a_word(self):
        self.run_tool('publish')
        self.engine(NEXT_PIN, date='2026-12-01T00:00:00Z')
        code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('--allow-older', out); self.assertEqual(self.published()['pin'], PIN)
        self.assertEqual(self.run_tool('publish', '--allow-older')[0], 0); self.assertEqual(self.published()['pin'], NEXT_PIN)

    def test_commits_that_speak_to_the_front_ends_ask_whether_the_app_follows(self):
        self.run_tool('publish')
        self.engine(NEXT_PIN, date='2026-12-25T00:00:00Z')
        self.commits = [{'sha': 'c' * 40, 'message': 'host/save: new record\n\nFront-ends: read the full record\n'},
                        {'sha': 'd' * 40, 'message': 'gfx: a fix\n'}, {'sha': 'e' * 40, 'message': 'gfx: more\n\nFront-ends: none\n'}]
        code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('ccccccc', out); self.assertNotIn('ddddddd', out); self.assertNotIn('eeeeeee', out)
        self.assertIn('appInterface', out); self.assertIn('--same-interface', out)
        self.assertEqual(self.run_tool('publish', '--same-interface')[0], 0)

    def test_a_raised_interface_answers_that_question(self):
        self.run_tool('publish')
        self.engine(NEXT_PIN, date='2026-12-25T00:00:00Z')
        self.commits = [{'sha': 'c' * 40, 'message': 'x\n\nBreaking: other arguments\n'}]
        self.interface(2); git(self.root, 'commit', '-qam', 'two'); self.push()
        code, out = self.run_tool('publish')
        self.assertEqual(code, 0, out); self.assertEqual(self.published()['interface'], 2)

    def test_only_a_clean_and_pushed_checkout_is_published(self):
        (self.root / '.engine-source').write_text('https://github.com/someone/nxnative.git\n\n')
        code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('commit', out)
        git(self.root, 'commit', '-qam', 'not pushed')
        code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('push', out); self.assertIsNone(self.assets)
        self.push(remote='upstream')
        self.assertEqual(self.run_tool('publish')[0], 2, 'the notes link to origin')

    def test_a_dry_run_uploads_nothing_and_leaves_the_files(self):
        out_dir = self.tmp / 'out'
        code, out = self.run_tool('publish', '--dry-run', str(out_dir))
        self.assertEqual(code, 0, out); self.assertIsNone(self.assets)
        self.assertEqual(sorted(p.name for p in out_dir.iterdir()), [f'NX2Apple-engine-{self.eid}.zip', 'latest.json', 'latest.json.sig'])

    def test_a_github_that_does_not_answer_is_not_an_empty_release(self):
        with mock.patch.object(C, 'gh', lambda *a, **k: subprocess.CompletedProcess(a, 1, '', 'error connecting to api.github.com')):
            code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('error connecting', out)

    def test_a_file_that_arrived_damaged_fails_the_publish(self):
        self.fail_upload = 'latest.json'
        code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('latest.json', out)

    def test_without_the_private_key_nothing_is_built_or_uploaded(self):
        with mock.patch.object(C, 'saved_key', lambda repo: None): code, out = self.run_tool('publish')
        self.assertEqual(code, 2); self.assertIn('keygen', out); self.assertIsNone(self.assets)


if __name__ == '__main__':
    unittest.main()
