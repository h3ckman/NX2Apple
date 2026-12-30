#!/usr/bin/env python3
"""Keep unsigned device builds usable without an iOS Simulator runtime."""
import json
from pathlib import Path
import subprocess
import sys


def has_ios_runtime():
    try:
        result = subprocess.run(
            ['xcrun', 'simctl', 'list', 'runtimes', '--json'],
            capture_output=True, text=True, timeout=15, check=False,
        )
        if result.returncode:
            return False
        return any(
            runtime.get('isAvailable') is True
            and runtime.get('identifier', '').startswith('com.apple.CoreSimulator.SimRuntime.iOS-')
            for runtime in json.loads(result.stdout).get('runtimes', [])
        )
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return False


def prepare_icons(spec, package):
    """Use the existing Icon Composer documents where actool can render them, otherwise ordinary PNG resources."""
    if has_ios_runtime():
        return False
    spec, package = Path(spec), Path(package)
    icons = spec.parent / 'Gen' / 'LegacyIcons'
    icons.mkdir(parents=True, exist_ok=True)
    # The other icons' previews, drawn by tools/app_icons.py as iOS shows them.
    previews = sorted((package / 'Sources/ShellUI/Resources/Icons').glob('Icon-*.png'))
    # The player's own picture, when build_shell.sh was given one.
    own = sorted((spec.parent / 'Gen/Look').glob('Picture-*.png'))
    others = {p.stem: p for p in [*previews, *own] if p.stem != 'Icon-AppIcon'}
    for icon, picture in {'AppIcon': package / 'AppIcon.png', **others}.items():
        for name, size in (('60x60@2x', 120), ('60x60@3x', 180), ('76x76@2x', 152), ('83.5x83.5@2x', 167)):
            subprocess.run(
                ['/usr/bin/sips', '-z', str(size), str(size), str(picture), '--out', str(icons / f'{icon}{name}.png')],
                stdout=subprocess.DEVNULL, check=True,
            )

    def entries(indent, points):
        files = lambda icon: 'CFBundleIconFiles: [' + ', '.join(f'{icon}{p}' for p in points) + ']'
        chosen = [f'{indent}    {icon.removeprefix("Icon-")}: {{{files(icon)}}}' for icon in others]
        return [indent + '  CFBundlePrimaryIcon:', indent + '    ' + files('AppIcon'),
                *([indent + '  CFBundleAlternateIcons:', *chosen] if chosen else [])]

    lines = []
    for line in spec.read_text().splitlines():
        stripped = line.lstrip()
        indent = line[:len(line) - len(stripped)]
        if stripped.startswith(('- path: Gen/Assets.xcassets', 'ASSETCATALOG_COMPILER_APPICON_NAME:',
                                'ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS:', '- path: ${DM_SHELL_PACKAGE}/Icons', 'includes: ["*.icon"]')):
            continue
        if stripped.startswith('- path: ${DM_SHELL_PACKAGE}/AppIcon.icon'):
            lines.extend([indent + '- path: Gen/LegacyIcons', indent + '  buildPhase: resources'])
            continue
        lines.append(line)
        if stripped.startswith('CFBundleDisplayName:'):
            lines.extend([indent + 'CFBundleIcons:', *entries(indent, ['60x60']),
                          indent + 'CFBundleIcons~ipad:', *entries(indent, ['60x60', '76x76', '83.5x83.5'])])
    spec.write_text('\n'.join(lines) + '\n')
    return True


if __name__ == '__main__':
    if prepare_icons(*sys.argv[1:]):
        print('shell: no iOS Simulator runtime, using the static app icon')
