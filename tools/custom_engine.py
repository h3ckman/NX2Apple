#!/usr/bin/env python3
"""The Custom engine channel: an app that follows the engine of another nxnative repository, for a fork that builds its own.

A checkout has the channel when it holds both
  .engine-source                 the address of the nxnative repository its engine is built from (tools/engine.py reads the same line), on GitHub
  frontend/engine-custom.pub     the public half of the key that signs that repository's engines
Without the second file nothing here does anything, and the app has Stable and Experimental only.

The app (frontend/Sources/NXCore/CustomEngine.swift) then reads its engine updates from the pre-release `engine-custom` of the repository in
.engine-source: latest.json, latest.json.sig and the engine zip, as the other two channels do (tools/release_manifest.py). It installs only an
engine signed with that key and newer than the one it has. An engine is as new as the commit it was built from, in the app and on the release,
so an app built again from an old checkout does not pass for a new one.

Subcommands (macOS for all but stamp, which only needs Python):
  keygen                       make the key pair: the private half goes into the login keychain, the public one into frontend/engine-custom.pub.
                               The private half is never shown. Without it no new engine can be published for the apps already built, so
                               back up the keychain item
  stamp INFO_PLIST             write the repository, the key and the commit's time into an app's Info.plist (tools/try-local and build-mac-app.yml call it)
  publish [--dry-run DIR]      build the engine of this checkout, sign it and put it on the release. The checkout must be committed and pushed.
                               --dry-run writes the files to DIR and uploads nothing, from any checkout
      --allow-older            publish an engine on an older upstream commit than the published one (to take a bad one back)
      --same-interface         the upstream commits that speak to the front ends need no change in the launcher. Otherwise raise
                               EngineManifest.appInterface with that change, and older apps refuse the engine instead of failing with it
"""
import argparse
import datetime
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bump_candidates
import patches as P
import release_manifest as R

Fail = R.Fail
say, gh = R.say, R.gh

REPO = Path(__file__).resolve().parent.parent
PUB = 'frontend/engine-custom.pub'
CHANNEL, TAG = 'custom', 'engine-custom'
REPOSITORY_KEY, PUBLIC_KEY_KEY, BUILT_KEY = 'NX2AppleEngineRepository', 'NX2AppleEnginePublicKey', 'NX2AppleEngineBuilt'
KEYCHAIN_SERVICE = 'NX2Apple engine signing key'
KEYCHAIN = []                                   # another keychain file than the login one, for a test by hand
SWIFT_TOOLS = REPO / 'frontend' / 'tools'


def changed(root):
    """Whether tracked files differ from the commit."""
    return bool(P.git('status', '--porcelain', '--untracked-files=no', cwd=root).stdout.strip())


def checkout_time(root):
    """How new the engine of this checkout is: the time of its commit, or now when it has changes that are in none."""
    t = datetime.datetime.now(datetime.timezone.utc)
    if not changed(root): t = datetime.datetime.fromtimestamp(int(P.git('log', '-1', '--format=%ct', cwd=root).stdout), datetime.timezone.utc)
    return t.strftime('%Y-%m-%dT%H:%M:%SZ')


def repository(root):
    """`owner/name` of the engine's repository."""
    url = P.engine_source(root)
    repo = P.github_repo(url)
    if repo is None: raise Fail(f'the Custom channel needs an engine repository on GitHub, {P.ENGINE_SOURCE} names {url}')
    return repo


# ---- the key ----

def swift(script, *args, inp=None, answers=(0,)):
    r = subprocess.run(['swift', str(SWIFT_TOOLS / script), *map(str, args)], input=inp, capture_output=True, text=True)
    if r.returncode not in answers: raise Fail(f'{script} failed: {r.stderr.strip()[-600:]}')
    return r


def new_key_pair():
    private, public = swift('sign_ed25519.swift', 'keygen').stdout.split()
    return private, public


def verified(path, sig_path, public):
    return swift('verify_ed25519.swift', public, path, sig_path, answers=(0, 1)).returncode == 0


def sign(path, private, public):
    """The detached signature of the file's exact bytes, checked against `public` before anyone gets it."""
    signature = swift('sign_ed25519.swift', 'sign', path, inp=private + '\n').stdout.strip()
    with tempfile.NamedTemporaryFile('w', suffix='.sig') as f:
        f.write(signature); f.flush()
        if not verified(path, f.name, public): raise Fail(f'the key in the keychain is not the one of {PUB}')
    return signature


def saved_key(repo):
    """The private half from the keychain, None when it holds none for this repository."""
    r = subprocess.run(['security', 'find-generic-password', '-s', KEYCHAIN_SERVICE, '-a', repo, '-w', *KEYCHAIN], capture_output=True, text=True)
    return r.stdout.strip() or None if r.returncode == 0 else None


def save_key(repo, private):
    if saved_key(repo) is not None: raise Fail(f'the keychain already holds a key for {repo} ("{KEYCHAIN_SERVICE}")')
    # `security -i` takes the command from standard input, so the key is not in the list of running programs
    line = f'add-generic-password -s "{KEYCHAIN_SERVICE}" -a "{repo}" -w "{private}" {" ".join(KEYCHAIN)}\n'
    subprocess.run(['security', '-i'], input=line, capture_output=True, text=True)
    if saved_key(repo) != private: raise Fail('the keychain did not take the key: unlock the login keychain and try again')


def cmd_keygen(a):
    repo, pub = repository(a.root), a.root / PUB
    if pub.exists(): raise Fail(f'{PUB} exists: the apps built with it take only engines signed with that key. '
                                f'To start over, remove it and the keychain item "{KEYCHAIN_SERVICE}"')
    private, public = new_key_pair()
    save_key(repo, private)
    pub.write_text(f'# The public half of the key that signs the Custom engines of {repo} (Ed25519, base64 of the 32 raw bytes), one line.\n'
                   f'# The private half is in the keychain of the Mac that made it: python3 tools/custom_engine.py keygen\n{public}\n')
    say(f'the private half is in your login keychain ("{KEYCHAIN_SERVICE}", {repo}). Back it up: without it, apps already built get no new engine')
    say(f'the public half is in {PUB}: commit it, and the next app you build has the Custom channel')
    return 0


# ---- the app ----

def cmd_stamp(a):
    pub = a.root / PUB
    if not pub.is_file():
        say(f'no Custom channel: {PUB} is missing')
        return 0
    values = {REPOSITORY_KEY: repository(a.root), PUBLIC_KEY_KEY: R.read_pub(pub), BUILT_KEY: checkout_time(a.root)}
    plist = Path(a.plist)
    plist.write_bytes(plistlib.dumps({**plistlib.loads(plist.read_bytes()), **values}, sort_keys=False))
    say(f'Custom channel: engines of {values[REPOSITORY_KEY]}, the one in the app is of {values[BUILT_KEY]}')
    return 0


# ---- publishing ----

def published_commit(root):
    """(this checkout's repository on GitHub, its commit), refused unless the commit is there and is all of the checkout."""
    if changed(root):
        raise Fail('the checkout has changes that are not in a commit: the release must say what it was made from')
    head = P.git('rev-parse', 'HEAD', cwd=root).stdout.strip()
    if not P.git('branch', '-r', '--list', 'origin/*', '--contains', head, cwd=root).stdout.strip(): raise Fail(f'{head[:12]} is not on GitHub yet (remote origin): push it first')
    return P.github_repo(P.git('remote', 'get-url', 'origin', cwd=root).stdout.strip()), head


def build_engine(root, work):
    """The zip of this checkout's engine."""
    tool, out = [sys.executable, str(root / 'tools' / 'engine.py')], Path(work) / 'tree.zip'
    for args in (['-q', 'sync'], ['tree', '--out', str(Path(work) / 'tree'), '--zip', str(out)]):
        r = subprocess.run([*tool, *args], cwd=root, capture_output=True, text=True)
        if r.returncode: raise Fail(f'tools/engine.py {" ".join(args[:2])} failed: {(r.stderr or r.stdout).strip()[-1500:]}')
    return out


def release_assets(repo):
    """{name: 'sha256:<hex>'} of the release, None when there is none yet."""
    r = gh('release', 'view', TAG, '-R', repo, '--json', 'assets', check=False)
    if r.returncode == 0: return {x['name']: x.get('digest') for x in json.loads(r.stdout)['assets']}
    if 'release not found' in r.stderr: return None
    raise Fail(f'GitHub did not say what is published: {(r.stderr or r.stdout).strip()[-600:]}')


def published_manifest(repo, assets, public):
    """(the manifest on the release, whether an app can install what it names). (None, False) without a release or with a damaged manifest,
    which the next publish replaces."""
    if not assets or R.MANIFEST not in assets: return None, False
    with tempfile.TemporaryDirectory() as d:
        gh('release', 'download', TAG, '-R', repo, '-p', R.MANIFEST, '-p', R.SIGNATURE, '-D', d)
        manifest, sigfile = Path(d) / R.MANIFEST, Path(d) / R.SIGNATURE
        m = R.manifest_json(manifest)
        if not isinstance(m, dict) or not {'engine_id', 'pin', 'built', 'engine'} <= m.keys():
            say(f'the published {R.MANIFEST} is damaged and gets replaced')
            return None, False
        whole = sigfile.is_file() and verified(manifest, sigfile, public)
    return m, whole and assets.get(m['engine'].get('asset')) == 'sha256:' + m['engine'].get('sha256', '')


def notes_to_front_ends(repo, old, new):
    """The commits of old..new whose message says that a front end has something to do: [(short sha, subject)]."""
    r = gh('api', '--paginate', f'repos/{repo}/compare/{old}...{new}?per_page=100', '--jq', '.commits[] | {sha, message: .commit.message}')
    speaks = lambda m: bump_candidates.breaking(m) or re.search(r'(?mi)^Front-ends:(?!\s*none\b)', m)
    return [(c['sha'][:7], c['message'].splitlines()[0]) for c in map(json.loads, r.stdout.splitlines()) if speaks(c['message'])]


def check_against(old, zip_path, built, repo, a):
    """Refuse what would surprise the apps that follow the release: a step back, or an engine their launcher may not know."""
    if built < old['built']:
        raise Fail(f'this checkout is an older commit ({built}) than the published engine ({old["built"]}), and no app would take it. '
                   'To take an engine back, commit the change that does it')
    pin, _ = R.engine_identity(zip_path)
    ok, why = R.publish_decision(R.zip_upstream_date(zip_path), old.get('upstream_date'))
    if not ok and not a.allow_older: raise Fail(f'{why}. To publish it anyway: --allow-older')
    if a.same_interface or R.app_interface(a.root) > (old.get('interface') or 0) or pin == old['pin']: return
    found = notes_to_front_ends(repo, old['pin'], pin)
    if found:
        raise Fail('these upstream commits speak to the front ends:\n' + '\n'.join(f'  {sha} {subject}' for sha, subject in found)
                   + '\nDid the launcher change for one of them? Then raise appInterface in ' + R.INTERFACE_FILE
                   + ', so that older apps ask for an update instead of failing. If not: --same-interface')


def cmd_publish(a):
    repo, public = repository(a.root), R.read_pub(a.root / PUB)
    app_repo, head = (None, None) if a.dry_run else published_commit(a.root)
    private = saved_key(repo)
    if private is None: raise Fail(f'the keychain holds no key for {repo}: it is on the Mac where you ran `tools/custom_engine.py keygen`')
    assets = release_assets(repo)
    old, whole = published_manifest(repo, assets, public)
    built = checkout_time(a.root)
    with tempfile.TemporaryDirectory(prefix='nx2apple-custom-engine-') as work:
        say('building the engine zip (a minute or two)')
        built_zip = build_engine(a.root, work)
        pin, eid = R.engine_identity(built_zip)
        if whole and old['engine_id'] == eid and old.get('interface') == R.app_interface(a.root) and not a.dry_run:
            say(f'{eid} is already published ({old["built"]})')
            return 0
        if old: check_against(old, built_zip, built, repo, a)

        out = Path(a.dry_run) if a.dry_run else Path(work) / 'out'
        out.mkdir(parents=True, exist_ok=True)
        # A name of its own: the manifest being replaced goes on naming a file that is still what it says
        engine_zip = Path(shutil.move(built_zip, out / f'NX2Apple-engine-{eid}.zip'))
        manifest, sigfile = out / R.MANIFEST, out / R.SIGNATURE
        manifest.write_bytes(R.build_manifest(engine_zip, built, CHANNEL, TAG, repo=repo, built=built,
                                              upstream_date=R.zip_upstream_date(engine_zip), root=a.root))
        sigfile.write_text(sign(manifest, private, public))
        files = [engine_zip, manifest, sigfile]
        say(f'{R.MANIFEST}: custom, engine_id {eid}, of {built}, signed')
        if a.dry_run:
            say(f'dry run: nothing uploaded, the files are in {out}')
            return 0
        source = f'https://github.com/{repo}/commit/{pin}'
        patches = f'https://github.com/{app_repo}/commit/{head}' if app_repo else head
        R.upload(files, TAG, repo, CHANNEL, f'The engine for NX2Apple\'s Custom channel, of {built}: {source} with the patches of {patches}.')

        there = release_assets(repo) or {}
        for f in files:
            if there.get(f.name) != 'sha256:' + R.sha256_file(f): raise Fail(f'{f.name} on the release is not the file that was sent: publish again')
        for name in there:
            if re.fullmatch(r'NX2Apple-engine-[0-9a-f]{40}-[0-9a-f]{12}\.zip', name) and name != engine_zip.name:
                gh('release', 'delete-asset', TAG, name, '-R', repo, '--yes')
    say(f'published: https://github.com/{repo}/releases/tag/{TAG}')
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument('--root', type=Path, default=REPO, help='the checkout (default: this one)')
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('keygen', parents=[common]).set_defaults(f=cmd_keygen)
    s = sub.add_parser('stamp', parents=[common]); s.add_argument('plist'); s.set_defaults(f=cmd_stamp)
    s = sub.add_parser('publish', parents=[common])
    s.add_argument('--dry-run', metavar='DIR'); s.add_argument('--allow-older', action='store_true'); s.add_argument('--same-interface', action='store_true')
    s.set_defaults(f=cmd_publish)
    a = ap.parse_args(argv)
    try:
        return a.f(a)
    except (Fail, P.Fail) as e:
        print(f'custom_engine.py: {e}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
