"""Build an installable portfolio APK; keep its dedicated signing key private."""

import argparse
import json
import os
import secrets
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser()
parser.add_argument("--flutter", default="flutter")
parser.add_argument("--debug", action="store_true")
args = parser.parse_args()
env = {**os.environ, "FLUTTER_SUPPRESS_ANALYTICS": "true"}
if not args.debug:
    folder = ROOT / ".artifacts/signing"
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    password = folder / "password"
    key = folder / "daymark-demo.jks"
    if not password.exists():
        with password.open("x") as f:
            f.write(secrets.token_urlsafe(32))
        password.chmod(0o600)
    env["DAYMARK_STORE_PASSWORD"] = password.read_text()
    env["DAYMARK_KEYSTORE"] = str(key)
    if not key.exists():
        subprocess.run(
            [
                str(Path(env["JAVA_HOME"]) / "bin/keytool") if env.get("JAVA_HOME") else "keytool",
                "-genkeypair",
                "-keystore",
                str(key),
                "-alias",
                "daymark-demo",
                "-storepass:env",
                "DAYMARK_STORE_PASSWORD",
                "-keypass:env",
                "DAYMARK_STORE_PASSWORD",
                "-dname",
                "CN=Daymark Portfolio, O=SemmAlexx, C=UA",
                "-keyalg",
                "RSA",
                "-keysize",
                "2048",
                "-validity",
                "3650",
            ],
            env=env,
            check=True,
            capture_output=True,
        )
        key.chmod(0o600)
subprocess.run(
    [
        args.flutter,
        "build",
        "apk",
        "--debug" if args.debug else "--release",
        "--target-platform",
        "android-arm64,android-x64",
    ],
    cwd=ROOT,
    env=env,
    check=True,
)
print(
    json.dumps(
        {
            "mode": "debug" if args.debug else "release",
            "purpose": "Installable original portfolio build; no Google Play/App Store publication or production signing is claimed.",
        }
    )
)
