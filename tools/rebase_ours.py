#!/usr/bin/env python3
"""Move our branch onto NX2Apple's latest main, in one command.

  python3 tools/rebase_ours.py      on the branch to move, with nothing uncommitted

`upstream` is the original NX2Apple and `origin` our fork. It fetches upstream/main, tags the branch as it was (backup/<branch>/<time>), rebases it, drops every patch that the pinned nxnative
already has, checks that our patches are on top of main's, and compares the result with what the two sides changed. It never pushes. The checks run at the push (pre-push).

patches/series is merged by itself: main's patches first, then ours. Any other conflict stops the rebase. Resolve it, run
`git rebase --continue`, then run this again: it finishes the remaining steps.

Our engine changes are commits in our fork of nxnative (.engine-source), and .upstream-ref names one of its commits. To take a newer nxnative, rebase
that fork's branch, push it, then run `python3 tools/engine.py bump --to custom` here. When NX2Apple itself moves to another nxnative, this stops at
.upstream-ref: rebase the fork onto the commit it names first.
"""
import argparse, sys, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E
import patches as P

SERIES = 'patches/series'
MAIN = 'upstream/main'
MAIN_ENGINE = 'https://github.com/seedds/nxnative.git'   # where main's pin is: main has no .engine-source


def text(repo, *a):
    return P.git(*a, cwd=repo).stdout.strip()


def git_path(repo, name):
    return Path(repo, text(repo, 'rev-parse', '--git-path', name))


def merge_series(base, theirs, ours):
    """main's lines without the ones we removed, then the lines we added."""
    removed = set(base) - set(ours)
    return [l for l in theirs if l not in removed] + [l for l in ours if l not in base and l not in theirs]


def resolve_series(repo):
    base, theirs, ours = (P.git('show', f':{stage}:{SERIES}', cwd=repo).stdout.splitlines() for stage in (1, 2, 3))
    (repo / SERIES).write_text('\n'.join(merge_series(base, theirs, ours)) + '\n', encoding='utf-8')
    P.git('add', SERIES, cwd=repo)


def rebase(repo):
    """Rebase onto main. Returns the files of a conflict that needs a person, [] when the rebase is done."""
    r = P.git('rebase', MAIN, cwd=repo, check=False)
    while r.returncode:
        files = text(repo, 'diff', '--name-only', '--diff-filter=U').splitlines()
        if files != [SERIES]:
            if not files: raise P.Fail('the rebase stopped: ' + (r.stderr or r.stdout).strip()[-1500:])
            return files
        resolve_series(repo)
        r = P.git('-c', 'core.editor=true', 'rebase', '--continue', cwd=repo, check=False)
    return []


def landed_patches(repo):
    """The patches the pinned nxnative already has."""
    eng, sha = E.scratch_root(repo), E.pin(repo)
    E.fetch(eng, sha, repo)
    # Main's patches are made for its own pin, each on top of the ones before it. Building that engine once gives `git am -3` the files
    # it needs to see that a patch changes nothing on ours.
    with P.Scratch(repo, MAIN) as main_tree:
        main_pin = E.pin(main_tree.dir)
        if not E.have_commit(eng, main_pin): P.git('fetch', '--quiet', '--no-tags', '--depth', '1', MAIN_ENGINE, main_pin, cwd=eng)
        with P.Scratch(eng, main_pin) as s:
            P.apply_series(s.dir, P.load(main_tree.dir))
    with P.Scratch(eng, sha) as s:
        _, landed, conflicts = P.apply_series(s.dir, P.load(repo))
    if conflicts:
        patch, message = conflicts[0]
        raise P.Fail(f'{patch.file} does not apply to the pinned nxnative {sha[:12]}. Fix it in engine/ (patches/README.md), then run this again.\n{message}')
    return [p.file for p in landed]


def drop(repo, names):
    lines = (repo / SERIES).read_text(encoding='utf-8').splitlines()
    (repo / SERIES).write_text('\n'.join(l for l in lines if l.split('#', 1)[0].strip() not in names) + '\n', encoding='utf-8')
    P.git('rm', '-q', '--', *(f'patches/{n}' for n in names), cwd=repo)
    P.git('add', SERIES, cwd=repo)
    P.git('commit', '-q', '-m', 'patches: drop what the pinned nxnative already has\n\n' + '\n'.join(names), cwd=repo)


def differences(repo, old, base, new_base, dropped):
    """The files of HEAD that are not what a merge of the two sides gives: a change that got lost, or a conflict resolved by hand."""
    r = P.git('merge-tree', '--write-tree', '--no-messages', '--name-only', f'--merge-base={base}', new_base, old, cwd=repo, check=False)
    if r.returncode not in (0, 1): raise P.Fail(f'git merge-tree failed: {r.stderr.strip()}')
    merged = r.stdout.splitlines()[0]
    out = set(text(repo, 'diff', '--name-only', merged, 'HEAD').splitlines()) - {SERIES} - {f'patches/{n}' for n in dropped}
    series = lambda rev: P.git('show', f'{rev}:{SERIES}', cwd=repo).stdout.splitlines()
    want = [l for l in merge_series(series(base), series(new_base), series(old)) if l.split('#', 1)[0].strip() not in dropped]
    if series('HEAD') != want: out.add(SERIES)
    return sorted(out)


def report_order(repo):
    """Say which patches are ours (main does not list them). False when one of them is below a patch of main's."""
    names = lambda rev: [n for l in P.git('show', f'{rev}:{SERIES}', cwd=repo).stdout.splitlines() if (n := l.split('#', 1)[0].strip())]
    mains, queue = set(names(MAIN)), names('HEAD')
    ours = [n for n in queue if n not in mains]
    top = queue[len(queue) - len(ours):]
    below = [n for n in ours if n not in top]
    if below:
        P.say(f'These patches of ours are not on top of main\'s in {SERIES}. Move them to the end:\n  ' + '\n  '.join(below))
        return False
    P.say('ours, on top: ' + (', '.join(ours) or 'none'))
    return True


def run(repo):
    branch = text(repo, 'branch', '--show-current')
    state = git_path(repo, 'rebase-ours')      # `<old head> <old base>` while a move is under way
    if git_path(repo, 'rebase-merge').exists():
        raise P.Fail('a rebase is still under way. Resolve the files, `git add` them, run `git rebase --continue`, then run this again.')
    if branch in ('', 'main'):
        raise P.Fail(f'switch to the branch with our patches first (now on {branch or "no branch"}).')
    dirty = text(repo, 'status', '--porcelain', '--untracked-files=no')
    if dirty: raise P.Fail('commit or restore these files first:\n' + dirty)
    P.git('fetch', '--quiet', 'upstream', 'main', cwd=repo)
    base, main_sha = text(repo, 'merge-base', 'HEAD', MAIN), text(repo, 'rev-parse', MAIN)
    if base != main_sha:
        old, backup = text(repo, 'rev-parse', 'HEAD'), f'backup/{branch}/{time.strftime("%Y-%m-%d-%H%M%S")}'
        P.git('tag', backup, cwd=repo)
        P.say(f'{branch} as it was: {backup}\nnew on main:\n  ' + text(repo, 'log', '--format=%h %s', f'{base}..{MAIN}').replace('\n', '\n  '))
        state.write_text(f'{old} {base}\n', encoding='utf-8')
        files = rebase(repo)
        if files:
            commit = text(repo, 'log', '-1', '--format=%h %s', 'REBASE_HEAD')
            moved = ''
            if '.upstream-ref' in files:
                moved = (f'\nNX2Apple moved to nxnative {text(repo, "show", ":2:.upstream-ref")}. Rebase our branch in the nxnative fork onto that commit, '
                         'push it, and write its new commit in .upstream-ref.')
            raise P.Fail(f'conflict in our commit {commit}:\n  ' + '\n  '.join(files) + moved +
                         '\nResolve the files, `git add` them, run `git rebase --continue`, then run this again. `git rebase --abort` goes back.')
    elif not state.is_file():
        P.say(f'{branch} is already on the latest main ({main_sha[:12]}).')
        return 0 if report_order(repo) else 1
    old, base = state.read_text(encoding='utf-8').split()
    dropped = landed_patches(repo)
    if dropped:
        drop(repo, dropped)
        P.say('dropped, nxnative already has them: ' + ', '.join(dropped))
    lost = differences(repo, old, base, MAIN, dropped)
    state.unlink()
    P.say(f'{branch}: {old[:12]} -> {text(repo, "rev-parse", "HEAD")[:12]}, on main {main_sha[:12]}. Nothing is pushed.')
    in_order = report_order(repo)
    if lost:
        P.say('Look at these files, they are not a plain merge of both sides (compare with '
              f'`git range-diff {base[:12]}..{old[:12]} {MAIN}..HEAD`):\n  ' + '\n  '.join(lost))
        return 1
    P.say('Nothing got lost: every file is what both sides changed.')
    return 0 if in_order else 1


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--repo', type=Path, default=P.REPO, help="the checkout (default: this script's)")
    a = ap.parse_args(argv)
    try: return run(a.repo.resolve())
    except P.Fail as e:
        P.say(f'rebase_ours: {e}')
        return 1


if __name__ == '__main__': sys.exit(main())
