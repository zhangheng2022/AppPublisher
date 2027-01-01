"""Exercise the isolated desktop_exit entry only, never an installed application."""
import ctypes as c
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time
from contextlib import closing

user = c.windll.user32


class GuiThreadInfo(c.Structure):
    _fields_ = [("size", c.c_uint), ("flags", c.c_uint), ("active", c.c_void_p),
                ("focus", c.c_void_p), ("other", c.c_void_p * 4), ("caret", c.c_long * 4)]


def focused():
    # Check the application's own input queue, even on a background CI desktop.
    info = GuiThreadInfo()
    info.size = c.sizeof(info)
    thread = user.GetWindowThreadProcessId(hwnd, None)
    assert user.GetGUIThreadInfo(thread, c.byref(info))
    return info.active == hwnd.value and user.IsChild(hwnd, c.c_void_p(info.focus))


def wait_for(condition):
    for _ in range(300):
        if condition():
            return
        if process.poll() is not None:
            raise RuntimeError(f"Unexpected exit: {process.returncode}")
        time.sleep(0.05)
    raise TimeoutError(condition)


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    bundle = root / "test"
    shutil.copytree("build/windows/x64/runner/Debug", bundle)
    exe = bundle / "app_publisher.exe"
    (bundle / "version.txt").write_text("1.0.0+1")
    marker = root / "startup"
    env = dict(os.environ, APP_PUBLISHER_OFFLINE="1", LOCALAPPDATA=directory,
               APP_PUBLISHER_EXIT_MARKER=str(marker),
               TMP=directory, TEMP=directory)
    started = time.monotonic()
    process = subprocess.Popen([exe], env=env)
    try:
        try:
            wait_for((root / "step-1").exists)
        except TimeoutError as error:
            stage = marker.read_text() if marker.exists() else "before Dart"
            raise TimeoutError(f"Startup stage: {stage} ({time.monotonic()-started:.2f}s)") from error
        print(f"Draft exit fixture ready in {time.monotonic()-started:.2f}s")
        windows = []

        @c.WINFUNCTYPE(c.c_bool, c.c_void_p, c.c_void_p)
        def collect(handle, _):
            pid = c.c_ulong()
            hwnd = c.c_void_p(handle)
            user.GetWindowThreadProcessId(hwnd, c.byref(pid))
            if pid.value == process.pid and user.IsWindowVisible(hwnd):
                windows.append(hwnd)
            return True

        def visible():
            user.EnumWindows(collect, 0)
            return bool(windows)

        wait_for(visible)
        hwnd, = windows

        def hide():
            user.PostMessageW(hwnd, 0x112, 0xF060, 0)  # SC_CLOSE
            wait_for(lambda: not user.IsWindowVisible(hwnd))

        hide()
        subprocess.run([exe], env=env, check=True, timeout=10)
        wait_for(lambda: user.IsWindowVisible(hwnd))
        hide()
        # Same WM_CLOSE posted by the tray's Exit command.
        user.PostMessageW(hwnd, 0x10, 0, 0)
        wait_for((root / "step-2").exists)
        wait_for(lambda: user.IsWindowVisible(hwnd))
        wait_for(focused)
        user.PostMessageW(hwnd, 0x10, 0, 0)
        assert process.wait(timeout=10) == 0
        db = Path((root / "step-3").read_text()) / "library.sqlite"
        assert db.is_relative_to(root)
        with closing(sqlite3.connect(db)) as conn:
            assert conn.execute("SELECT notes FROM drafts WHERE live=1").fetchone() == ("未保存的通用说明",)
        print("Tray hide, second launch, failed exit, restore and save passed")
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
