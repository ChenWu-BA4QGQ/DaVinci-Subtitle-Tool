"""Build a self-contained, universal Mac installer; leave only its ZIP output."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
import tempfile
import zipfile


RUNTIMES = {
    'arm64': ('aarch64', '353d5f1b4fd2715e7053f12f068435d5bbad16b91e057006b5d01e0925709a7e'),
    'x86_64': ('x86_64', '37c38fda76fec1fbf310adcbafb7f0d96af13b5511bf8ea954c3aa8eec185734'),
}


def run(*args):
    subprocess.run([str(a) for a in args], check=True)


def build(work, output, downloads):
    source = Path(__file__).resolve().parent
    app = work / '安装达芬奇字幕工具.app'
    contents = app / 'Contents'
    payload = contents / 'Resources/Payload'
    (contents / 'MacOS').mkdir(parents=True)
    payload.mkdir(parents=True)
    for name in ('subtitle_helper.py', 'subtitle_import.py', 'DaVinci Subtitle Export.lua', 'DaVinci Subtitle Replace.lua'):
        shutil.copy2(source / name, payload / name)
    picker = payload / 'SubtitleFilePicker.app'
    (picker / 'Contents/MacOS').mkdir(parents=True)
    for architecture, (triplet, digest) in RUNTIMES.items():
        archive = downloads / f'python-{architecture}.tar.gz'
        if not archive.exists():
            url = f'https://github.com/astral-sh/python-build-standalone/releases/download/20261026/cpython-3.12.16%2B20261026-{triplet}-apple-darwin-install_only_stripped.tar.gz'
            run('/usr/bin/curl', '-fsSL', '--retry-all-errors', '--retry', '3', url, '-o', archive)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise ValueError(f'{architecture} Python checksum mismatch')
        runtime = payload / 'runtime' / architecture
        runtime.mkdir(parents=True)
        run('/usr/bin/tar', '-xzf', archive, '--strip-components=1', '-C', runtime)
        # Interpreter bytecode is regenerated only when requested; do not ship caches.
        for cache in runtime.rglob('__pycache__'):
            shutil.rmtree(cache)
        run('/usr/bin/xcrun', 'swiftc', '-target', f'{architecture}-apple-macosx11.0',
            '-module-cache-path', work / f'module-cache-{architecture}', source / 'MacInstaller.swift',
            '-o', work / f'Installer-{architecture}')
        run('/usr/bin/xcrun', 'swiftc', '-target', f'{architecture}-apple-macosx11.0',
            '-module-cache-path', work / f'module-cache-{architecture}', source / 'SubtitleFilePicker.swift',
            '-o', work / f'Picker-{architecture}')
    run('/usr/bin/lipo', '-create', work / 'Installer-arm64', work / 'Installer-x86_64',
        '-output', contents / 'MacOS/Installer')
    run('/usr/bin/lipo', '-create', work / 'Picker-arm64', work / 'Picker-x86_64',
        '-output', picker / 'Contents/MacOS/SubtitleFilePicker')
    for bundle, executable, identifier, title, accessory in (
        (app, 'Installer', 'com.davinci-subtitle-tool.installer', '达芬奇字幕工具安装', False),
        (picker, 'SubtitleFilePicker', 'com.davinci-subtitle-tool.file-picker', '字幕文件选择', True),
    ):
        with (bundle / 'Contents/Info.plist').open('wb') as f:
            plistlib.dump({'CFBundleExecutable': executable, 'CFBundleIdentifier': identifier,
                          'CFBundleName': title, 'CFBundlePackageType': 'APPL',
                          'CFBundleShortVersionString': '1.0', 'CFBundleVersion': '1',
                          'LSMinimumSystemVersion': '11.0', 'LSUIElement': accessory,
                          'NSHighResolutionCapable': True}, f)
    run('/usr/bin/codesign', '--force', '--sign', '-', picker)
    run('/usr/bin/codesign', '--force', '--deep', '--sign', '-', app)
    run('/usr/bin/codesign', '--verify', '--deep', '--strict', app)
    output.parent.mkdir(parents=True, exist_ok=True)
    # Write explicit UTF-8 filenames and retain executable bits and symlinks.
    with zipfile.ZipFile(output, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in [app, *sorted(app.rglob('*'))]:
            name = str(path.relative_to(app.parent))
            if path.is_symlink():
                import os
                entry = zipfile.ZipInfo(name)
                entry.create_system = 3
                entry.external_attr = (stat.S_IFLNK | 0o777) << 16
                archive.writestr(entry, os.readlink(path))
            else:
                archive.write(path, name + ('/' if path.is_dir() else ''))
    print(f'Created: {output} ({output.stat().st_size / 1024 / 1024:.1f} MiB)')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--downloads', type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='subtitle-mac-build-') as temp:
        work = Path(temp)
        downloads = args.downloads or work
        build(work, args.output.resolve(), downloads)
