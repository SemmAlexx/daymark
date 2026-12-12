"""CI-only native Android proof, with an actual package force-stop between phases."""

import argparse
import base64
import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path

import httpx

ROOT = Path(__file__).resolve().parent.parent


def main():
    if os.environ.get("CI") != "true":
        raise SystemExit(
            "Native UI automation runs only in CI; local UI verification uses the connected computer tools."
        )
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", default="emulator-5554")
    args = parser.parse_args()
    output = ROOT / ".artifacts/android-native"
    output.mkdir(parents=True, exist_ok=False)
    home = ROOT / ".artifacts/native-receiver"
    home.mkdir(mode=0o700)
    server_log = (output / "reference.log").open("w")
    child = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "uvicorn",
            "backend.app:create_app",
            "--factory",
            "--host",
            "127.0.0.1",
            "--port",
            "8965",
        ],
        cwd=ROOT,
        env={**os.environ, "DAYMARK_HOME": str(home)},
        stdout=server_log,
        stderr=server_log,
    )
    proof = {
        "status": "running",
        "actualAndroidEmulator": True,
        "actualPackageForceStop": False,
        "device": args.device,
    }

    def save():
        (output / "verification.json").write_text(json.dumps(proof, indent=2) + "\n")

    token = ""
    try:
        with httpx.Client(trust_env=False, timeout=1) as client:
            for _ in range(150):
                if child.poll() is not None:
                    raise RuntimeError("Owned reference exited before readiness.")
                try:
                    if client.get("http://127.0.0.1:8965/health").status_code == 200:
                        break
                except httpx.HTTPError:
                    pass
                time.sleep(0.1)
            else:
                raise RuntimeError("Owned reference did not become ready.")
        token = (home / "reference-token").read_text()

        def phase(name, target, defines):
            folder = output / name
            folder.mkdir()
            env = {
                **os.environ,
                "DAYMARK_NATIVE_OUTPUT": str(folder),
                "FLUTTER_SUPPRESS_ANALYTICS": "true",
            }
            command = [
                "flutter",
                "drive",
                "--driver",
                "test_driver/native_driver.dart",
                "--target",
                target,
                "-d",
                args.device,
                "--keep-app-running",
                *["--dart-define=" + k + "=" + v for k, v in defines.items()],
            ]
            result = subprocess.run(
                command, check=False, cwd=ROOT, env=env, capture_output=True, text=True
            )
            text = (
                (result.stdout + result.stderr)
                .replace(token, "[REDACTED_LOCAL_TEST_TOKEN]")
                .replace(base64.b64encode(token.encode()).decode(), "[REDACTED]")
            )
            (folder / "drive.log").write_text(text)
            print("\n".join(text.splitlines()[-12:]), flush=True)
            if result.returncode:
                raise RuntimeError("Native Android phase failed: " + name)
            return json.loads((folder / "result.json").read_text())

        first = phase(
            "phase-one",
            "integration_test/mobile_flow_test.dart",
            {"DAYMARK_TEST_TOKEN": token, "DAYMARK_TEST_URL": "http://10.0.2.2:8965"},
        )["native"]
        # flutter drive normally uninstalls its package after a scenario.
        # Keep the actual installed app and database for the force-stop proof.
        native_db = [
            "adb",
            "-s",
            args.device,
            "shell",
            "run-as",
            "dev.semmalexx.daymark",
            "ls",
            "databases/daymark.sqlite",
        ]
        assert subprocess.check_output(native_db, text=True).strip() == "databases/daymark.sqlite"
        proof["firstPhaseAppKeptInstalled"] = True
        proof["workspaceRestoreUsed"] = False
        assert (
            first["actualAndroid"]
            and first["actualNativeSQLite"]
            and first["actualHttp"]
            and first["tokenExported"] is False
        )
        pdf = base64.b64decode(first.pop("pdfBase64"))
        assert hashlib.sha256(pdf).hexdigest() == first["firstPdfSha256"]
        (output / "daymark-actual-android-report.pdf").write_bytes(pdf)
        # The phase result is already synthetic; remove redundant PDF bytes from the public proof bundle.
        first_result = json.loads((output / "phase-one/result.json").read_text())
        first_result["native"] = first
        (output / "phase-one/result.json").write_text(json.dumps(first_result, indent=2) + "\n")
        subprocess.run(
            [
                "adb",
                "-s",
                args.device,
                "shell",
                "am",
                "force-stop",
                "dev.semmalexx.daymark",
            ],
            check=True,
        )
        proof["actualPackageForceStop"] = True
        assert subprocess.check_output(native_db, text=True).strip() == "databases/daymark.sqlite"
        save()
        second = phase(
            "phase-two",
            "integration_test/restart_test.dart",
            {
                "DAYMARK_EXPECTED_REPORT_HASH": first["firstReportHash"],
                "DAYMARK_EXPECTED_PDF_HASH": first["firstPdfSha256"],
            },
        )["restart"]
        assert (
            second["actualAndroidProcessRestart"]
            and second["firstReportHash"] == first["firstReportHash"]
        )
        api_level = subprocess.check_output(
            ["adb", "-s", args.device, "shell", "getprop", "ro.build.version.sdk"],
            text=True,
        ).strip()
        proof.update(
            {
                "status": "passed",
                "androidApiLevel": api_level,
                "nativeScenarios": 2,
                "nativeCheckpoints": first["checkCount"] + second["checkCount"],
                "phaseOne": first,
                "phaseTwo": second,
                "boundary": "Two actual Android emulator scenarios, native SQLite, real local HTTP receiver and real package force-stop/relaunch. No physical device, iOS, store publication or external client API is claimed.",
            }
        )
        save()
        print(
            json.dumps(
                {
                    "status": "passed",
                    "androidNativeScenarios": 2,
                    "nativeCheckpoints": proof["nativeCheckpoints"],
                    "actualPackageForceStop": True,
                }
            ),
            flush=True,
        )
    except BaseException:
        proof["status"] = "failed"
        save()
        raise
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=6)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=3)
        server_log.close()


if __name__ == "__main__":
    main()
