"""Prepare the offline verifier before the Flutter desktop build."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "build/apk-verifier"
URL = "https://dl.google.com/dl/android/maven2/com/android/tools/build/apksig/9.3.1/apksig-9.3.1.jar"
SHA256 = "562cd0a88890960d2ece48e116c61f12872222f1dcc306890799382bc019b201"


def main():
    jdk = Path(os.environ["JAVA_HOME"])
    if not (jdk / "jmods/java.base.jmod").is_file() or 'JAVA_VERSION="21.' not in (jdk / "release").read_text():
        raise RuntimeError("Set JAVA_HOME to a full JDK 21 for the target platform")
    OUTPUT.parent.mkdir(exist_ok=True)
    if OUTPUT.resolve() != OUTPUT:
        raise RuntimeError("Refusing to replace a redirected build directory")
    with tempfile.TemporaryDirectory(dir=OUTPUT.parent) as tmp:
        bundle = Path(tmp) / "apk-verifier"
        bundle.mkdir()
        jar = bundle / "apksig.jar"
        cached = OUTPUT / jar.name
        if cached.is_file() and hashlib.sha256(cached.read_bytes()).hexdigest() == SHA256:
            shutil.copyfile(cached, jar)
        else:
            with urllib.request.urlopen(URL, timeout=60) as response:
                jar.write_bytes(response.read())
        if hashlib.sha256(jar.read_bytes()).hexdigest() != SHA256:
            raise RuntimeError("Unexpected apksig digest")
        subprocess.run([jdk / "bin/javac", "-proc:none", "-cp", jar, "-d", bundle,
                        Path(__file__).with_name("VerifyApk.java")], check=True)
        # Let the installer compress the modules together for a smaller download.
        subprocess.run([jdk / "bin/jlink", "--add-modules", "java.base,jdk.crypto.ec",
                        "--strip-debug", "--no-header-files", "--no-man-pages",
                        "--output", bundle / "runtime"], check=True)
        if OUTPUT.exists():
            OUTPUT.rename(Path(tmp) / "previous")
        bundle.rename(OUTPUT)


if __name__ == "__main__":
    main()
