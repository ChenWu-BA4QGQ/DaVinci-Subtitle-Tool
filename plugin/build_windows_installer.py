"""Build the offline Windows x64 ZIP with the CPython embeddable package."""
import argparse
import hashlib
from pathlib import Path
import tempfile
import zipfile


RUNTIME_SHA256 = '4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3'


def build(runtime, output):
    if hashlib.sha256(runtime.read_bytes()).hexdigest() != RUNTIME_SHA256:
        raise ValueError('Expected the original CPython 3.12.10 Windows x64 embeddable ZIP')
    source = Path(__file__).resolve().parent
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        pending = Path(temp) / output.name
        with zipfile.ZipFile(pending, 'w', zipfile.ZIP_DEFLATED) as package:
            with zipfile.ZipFile(runtime) as python:
                for name in python.namelist():
                    data = python.read(name)
                    if name == 'python312._pth':
                        data = data.rstrip() + b'\r\n..\r\n'
                    package.writestr('runtime/' + name, data)
            for name in (
                'DaVinci Subtitle Export.lua', 'DaVinci Subtitle Replace.lua',
                'subtitle_helper.py', 'subtitle_import.py', 'windows_helper.py',
                'install_windows.ps1', 'start_helper.ps1',
            ):
                package.write(source / name, name)
            package.writestr('Install.bat', (
                '@echo off\r\nsetlocal DisableDelayedExpansion\r\n'
                '"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" '
                '-NoProfile -ExecutionPolicy Bypass -File "%~dp0install_windows.ps1"\r\n'
                'set "installExit=%errorlevel%"\r\n'
                'if not "%installExit%"=="0" echo Installation failed. Please keep the error message.\r\n'
                'pause\r\n'
                'exit /b %installExit%\r\n'
            ))
            package.writestr('使用说明.txt', (
                '达芬奇字幕工具 · Windows 64 位\r\n\r\n'
                '1. 完整解压 ZIP，双击 Install.bat。包内已包含 Python，可离线安装。\r\n'
                '2. 打开或重启达芬奇后，双击桌面上的“启动字幕工具”，等待就绪提示。\r\n'
                '3. 在达芬奇的「工作区 → 脚本」中运行 DaVinci Subtitle Export 或 DaVinci Subtitle Replace。\r\n'
                '4. 关闭达芬奇后，助手完成手上的任务并退出。下次打开达芬奇后，需要再双击启动。\r\n'
            ).encode('utf-8-sig'))
        with zipfile.ZipFile(pending) as package:
            if package.testzip() is not None:
                raise ValueError('Invalid output ZIP')
        pending.replace(output)
    print(f'Created: {output} ({output.stat().st_size / 1024 / 1024:.1f} MiB)')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--runtime', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    build(args.runtime, args.output)
