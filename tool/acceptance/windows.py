"""Run from the repository root after flutter build windows --release --no-pub."""
import argparse
import ctypes
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import tempfile
import time
import zipfile
from contextlib import closing
from pathlib import Path

BUILD = Path("build").resolve()
RELEASE = BUILD / "windows/x64/runner/Release"
VERSION = next(line.split()[1] for line in Path("pubspec.yaml").read_text(encoding="utf8").splitlines()
               if line.startswith("version:"))
NAME = f"AppPublisher-{VERSION}-Windows-x64.zip"
SCHEMA = 8
MARKER = b"synthetic-only-m9"
EXE = "app_publisher.exe"


def signature_fixture(root):
    # Only sign a temporary, code-free package created from this literal manifest.
    sdk = Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ["ANDROID_HOME"])
    build_tools = max((sdk / "build-tools").glob("*/lib/apksigner.jar")).parent.parent
    android = max((sdk / "platforms").glob("*/android.jar"))
    java = Path(os.environ["JAVA_HOME"]) / "bin"
    manifest = root / "AndroidManifest.xml"
    manifest.write_text("""<manifest xmlns:android="http://schemas.android.com/apk/res/android"
      package="org.example.m9" android:versionCode="25" android:versionName="2.5">
      <uses-sdk android:minSdkVersion="24" />
      <application android:hasCode="false" android:label="M9" /></manifest>""", encoding="utf-8")
    subprocess.run([build_tools / "aapt2.exe", "link", "-I", android,
                    "--manifest", manifest, "-o", "unsigned.apk"], cwd=root, check=True)
    env = dict(os.environ, M9_TEST_PASS=os.urandom(16).hex())
    subprocess.run([java / "keytool.exe", "-genkeypair", "-alias", "test", "-keyalg", "RSA",
                    "-keystore", "temporary.p12", "-storepass:env", "M9_TEST_PASS",
                    "-dname", "CN=Offline test", "-validity", "1"], env=env, cwd=root, check=True)
    subprocess.run([java / "java.exe", "-jar", build_tools / "lib/apksigner.jar",
                    "sign", "--ks", "temporary.p12", "--ks-pass", "env:M9_TEST_PASS",
                    "--out", "signed.apk", "unsigned.apk"], env=env, cwd=root, check=True)
    (root / "temporary.p12").unlink()
    # Adding an entry invalidates the signature without corrupting the ZIP.
    shutil.copyfile(root / "signed.apk", root / "invalid.apk")
    with zipfile.ZipFile(root / "invalid.apk", "a") as archive:
        archive.writestr("assets/not-signed", b"test")


def seed(root):
    # Separate Flutter processes also check cross-session DPAPI retrieval.
    for read in ("0", "1"):
        subprocess.run(
            [shutil.which("flutter"), "test", "--no-pub", "tool/acceptance/windows_seed.dart"],
            env=dict(os.environ, M9_TEST_DIR=str(root), M9_READ_BACK=read),
            check=True,
        )
        if read == "0":
            vault_file, = (root / "credentials").glob("*.dat")
            assert MARKER not in vault_file.read_bytes()


def fixture(root, version):
    # Every version starts from the untouched offline seed, never an upgraded database.
    folder = root / f"v{version}/AppPublisher/packages"
    shutil.copytree(root / "seed", folder)
    with closing(sqlite3.connect(folder / "library.sqlite")) as db:
        if version < 8:
            db.executescript("""
                ALTER TABLE draft_targets DROP COLUMN package_override;
                ALTER TABLE draft_targets DROP COLUMN action_override;
            """)
        if version < 7:
            db.executescript("""
                DROP TABLE reviews;
                ALTER TABLE draft_targets DROP COLUMN origin;
            """)
        if version == 5:
            db.executescript("""
                DROP TABLE remote_steps;
                ALTER TABLE accounts DROP COLUMN online;
                CREATE TABLE prior AS SELECT app,binding,market,identifier,account,
                  account_revision,remote,dual,first_hash,second_hash,action,notes FROM draft_targets;
                DROP TABLE draft_targets;
                ALTER TABLE prior RENAME TO draft_targets;
                CREATE TABLE prior AS SELECT app,revision,notes FROM drafts;
                DROP TABLE drafts;
                ALTER TABLE prior RENAME TO drafts;
                CREATE TABLE prior AS SELECT id,app,revision,created,payload FROM mock_confirmations;
                DROP TABLE mock_confirmations;
                ALTER TABLE prior RENAME TO mock_confirmations;
            """)
        db.execute(f"PRAGMA user_version={version}")
        cols = {r[1] for r in db.execute("PRAGMA table_info(draft_targets)")}
        for field in ("package_override", "action_override"):
            assert (field in cols) == (version == 8)
        assert ("origin" in cols) == (version >= 7)
    (folder / "incoming.part").write_bytes(b"incomplete")
    return folder


def close_window(process):
    user = ctypes.windll.user32

    @ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)
    def close(hwnd, _):
        pid = ctypes.c_ulong()
        user.GetWindowThreadProcessId(ctypes.c_void_p(hwnd), ctypes.byref(pid))
        if pid.value == process.pid:
            user.PostMessageW(ctypes.c_void_p(hwnd), 0x10, 0, 0)
        return True

    user.EnumWindows(close, 0)
    assert process.wait(timeout=8) == 0


def check_offline(db, version):
    assert not db.execute("SELECT 1 FROM accounts WHERE demo IS NOT 1 OR credential IS NOT NULL").fetchall()
    assert not db.execute("SELECT 1 FROM bindings WHERE demo IS NOT 1").fetchall()
    assert not db.execute("SELECT 1 FROM credential_cleanup").fetchall()
    if version >= 6:
        assert not db.execute("SELECT 1 FROM accounts WHERE online IS NOT 0").fetchall()
        for table in ("drafts", "draft_targets", "mock_confirmations"):
            assert not db.execute(f"SELECT 1 FROM {table} WHERE live IS NOT 0").fetchall()
    for (payload,) in db.execute("SELECT payload FROM mock_confirmations"):
        assert json.loads(payload)["environment"] == "simulation"


def check_artifact(name, data):
    for marker in (MARKER, b"fixture-secret", b"fixture-access-token", b"signature=private-url"):
        assert marker not in data, f"Test data in {name}"
    # A PEM validation pattern is part of the app, a key body must never be.
    assert not re.search(rb"-----BEGIN [A-Z ]*PRIVATE KEY-----\s+[a-zA-Z0-9+/=\s]{32,}-----END", data), name
    profile = Path(os.environ["USERPROFILE"])
    for path in (str(profile), profile.as_posix()):
        for encoding in ("utf8", "utf-16le"):
            assert path.encode(encoding) not in data, f"Rebuild outside the user profile: {name}"


def check_draft(db, version):
    assert db.execute("SELECT notes FROM drafts").fetchall() == [("保留通用说明",)]
    assert db.execute("""
        SELECT b.market,t.action,t.notes,t.package_override,t.action_override
        FROM draft_targets t JOIN bindings b ON b.id=t.binding AND b.account=t.account
        JOIN packages p ON p.hash=t.first_hash AND p.app=t.app AND p.cached=1
    """).fetchall() == [("honor", "manual", "仅荣耀", int(version < 8), 1)]
    assert db.execute("SELECT count(*) FROM bindings").fetchone() == (3,)


def boot(root, label, version=None, *, crash=False):
    fresh = version is None
    local = root / ("fresh" if fresh else f"v{version}")
    local.mkdir(exist_ok=True)
    folder = local / "AppPublisher/packages"
    path = folder / "library.sqlite"
    assert root.resolve().parent == BUILD and root.name.startswith("m9-smoke-")
    assert path.resolve() == path and path.is_relative_to(root)
    assert not (folder / "credentials").exists()
    if fresh:
        assert not folder.exists()
    else:
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
            current = db.execute("PRAGMA user_version").fetchone()[0]
            assert current in (version, SCHEMA)
            check_offline(db, current)
    actual = None
    jobs = None
    startup = subprocess.STARTUPINFO()
    startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startup.wShowWindow = subprocess.SW_HIDE
    process = subprocess.Popen(
        [str(root / EXE)], cwd=root, startupinfo=startup,
        env=dict(os.environ, LOCALAPPDATA=str(local)),
    )
    try:
        for tick in range(200):
            time.sleep(0.12)
            assert process.poll() is None, (label, process.returncode)
            if not path.exists():
                continue
            with closing(sqlite3.connect(path.as_uri()+"?mode=ro", uri=True)) as db:
                actual = db.execute("PRAGMA user_version").fetchone()[0]
                if actual != SCHEMA:
                    continue
                jobs = db.execute("SELECT market,phase,paused FROM release_jobs ORDER BY id").fetchall()
                # Minimize read locks on the running queue until the expected transition.
                if not fresh:
                    phase = "unknown" if crash else "submitted"
                    if jobs != [("huawei", "queued", 1), ("tencent", phase, 0)]:
                        continue
                calls = db.execute("SELECT job,step FROM simulated_calls ORDER BY job,attempt").fetchall()
                reviews = db.execute("SELECT job,source FROM reviews").fetchall()
                check_offline(db, actual)
                if fresh:
                    assert not jobs and not calls and not reviews
                else:
                    check_draft(db, version)
                    assert calls == [(2, "single"), (2, "review")], calls
                    assert reviews == ([] if crash else [(2, "simulation")])
                    assert not (folder / "incoming.part").exists()
                    assert db.execute("SELECT cached FROM packages").fetchall() == [(1,)]
                if tick < 12 and not crash:
                    continue
                assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
                assert not db.execute("PRAGMA foreign_key_check").fetchall()
            if crash:
                process.kill()
                process.wait(timeout=5)
            else:
                close_window(process)
            print(label, jobs, calls, reviews, "exit", process.returncode, flush=True)
            return
        raise TimeoutError(f"{label}: schema={actual}, jobs={jobs}, tick={tick}")
    finally:
        if process.poll() is None:
            process.kill()
            process.wait(timeout=5)


def main():
    if os.name != "nt" or not __debug__:
        raise RuntimeError("Use Windows and Python without -O")
    parser = argparse.ArgumentParser()
    parser.add_argument("--sdk", action="store_true", help="Also verify a synthetic APK with local Android build tools")
    args = parser.parse_args()
    assert (RELEASE / "data/app.so").stat().st_mtime_ns >= max(
        p.stat().st_mtime_ns for p in (Path("pubspec.yaml"), Path("pubspec.lock"),
                                      *Path("lib").rglob("*.dart"))
    ), "Rebuild Windows Release from current sources before packaging"
    with tempfile.TemporaryDirectory(dir=BUILD, prefix="m9-smoke-") as temp:
        root = Path(temp)
        if args.sdk:
            signature_fixture(root)
        seed(root)
        bundle = root / NAME
        required = {EXE, "sqlite3.dll", "flutter_windows.dll", "data/app.so",
                    "data/icudtl.dat", "url_launcher_windows_plugin.dll",
                    "desktop_drop_plugin.dll", "file_selector_windows_plugin.dll",
                    "flutter_secure_storage_windows_plugin.dll"}
        # Exclude build metadata (native_assets.json references the developer machine).
        files = set(required)
        # The JNI plugin only emits its bundled library on supported builds.
        if (RELEASE / "dartjni.dll").is_file():
            files.add("dartjni.dll")
        unexpected = {p.name for p in RELEASE.glob("*.dll")} - files
        assert not unexpected, f"Review unexpected runtime libraries: {unexpected}"
        for path in (RELEASE / "data/flutter_assets").rglob("*"):
            if not path.is_file():
                continue
            assert path.resolve().is_relative_to(RELEASE)
            assert path.suffix in {".ttf", ".otf", ".frag"} or path.name in {
                "AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json", "NOTICES.Z"
            }, "Review unexpected Flutter asset before packaging"
            files.add(path.relative_to(RELEASE).as_posix())
        with zipfile.ZipFile(bundle, "w", zipfile.ZIP_DEFLATED) as archive:
            for name in sorted(files):
                archive.write(RELEASE / name, name)
        with zipfile.ZipFile(bundle) as archive:
            assert archive.testzip() is None
            assert set(archive.namelist()) == files
            for name in files:
                check_artifact(name, archive.read(name))
            archive.extractall(root)
        boot(root, "empty")
        for version in (5, 6, 7, 8):
            folder = fixture(root, version)
            boot(root, f"v{version} start", version, crash=version == 5)
            boot(root, f"v{version} restart", version)
            assert MARKER not in (folder / "library.sqlite").read_bytes()
        shutil.copytree(folder, root / "backup")
        folder.rename(root / "before-restore")
        shutil.copytree(root / "backup", folder)
        boot(root, "restore whole library", 8)
        digest = hashlib.sha256(bundle.read_bytes()).hexdigest()
        output = BUILD / "m9-candidate"
        output.mkdir(exist_ok=True)
        shutil.copyfile("docs/m9-windows-checklist.md", output / "CHECKLIST.md")
        bundle.replace(output / NAME)
        (output / (NAME + ".sha256")).write_text(f"{digest}  {NAME}\n", encoding="ascii")
        print(NAME, digest)


if __name__ == "__main__":
    main()
