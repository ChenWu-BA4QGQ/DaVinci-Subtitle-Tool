"""Run the shared subtitle queue while the chosen Resolve session is open."""
import argparse
from contextlib import redirect_stderr, redirect_stdout
import errno
from pathlib import Path
import traceback

from subtitle_helper import process_once


def watch_requests(root, wait_for_resolve):
    while not wait_for_resolve(0):
        try:
            process_once(root)
        except OSError:
            # A file held open by Resolve or another application may be retryable.
            traceback.print_exc()
        if wait_for_resolve(500):
            break


def run(root, resolve_pid, ready_file):
    import ctypes
    from ctypes import wintypes
    import msvcrt

    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    kernel.CloseHandle.restype = wintypes.BOOL
    synchronize = 0x00100000
    resolve = kernel.OpenProcess(synchronize, False, resolve_pid)
    if not resolve:
        raise ctypes.WinError(ctypes.get_last_error())

    def resolve_exited(timeout):
        result = kernel.WaitForSingleObject(resolve, timeout)
        if result == 0:  # WAIT_OBJECT_0
            return True
        if result == 258:  # WAIT_TIMEOUT
            return False
        raise ctypes.WinError(ctypes.get_last_error())

    try:
        with (root / 'helper.lock').open('a+b') as lock:
            lock.seek(0)
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError as error:
                if error.errno != errno.EACCES:
                    raise
                ready_file.touch()  # The existing helper already owns the queue.
                return
            if resolve_exited(0):
                raise RuntimeError('达芬奇已关闭，请重新打开后启动字幕工具。')
            for name in ('requests', 'responses', 'archive', 'failures'):
                (root / name).mkdir(exist_ok=True)
            ready_file.touch()
            watch_requests(root, resolve_exited)
    finally:
        kernel.CloseHandle(resolve)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--root', type=Path, required=True)
    parser.add_argument('--resolve-pid', type=int, required=True)
    parser.add_argument('--ready-file', type=Path, required=True)
    args = parser.parse_args()
    with (args.root / 'helper.log').open('a', encoding='utf-8', buffering=1) as log:
        with redirect_stdout(log), redirect_stderr(log):
            try:
                run(args.root, args.resolve_pid, args.ready_file)
            except Exception:
                traceback.print_exc()
                return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
