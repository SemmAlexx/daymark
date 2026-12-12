"""Build only a read-only viewer of actual, successful Android CI evidence."""

import argparse
import hashlib
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--flutter", default="flutter")
    args = parser.parse_args()
    proof = json.loads((ROOT / "docs/ANDROID_VERIFICATION.json").read_text())
    snapshot = json.loads((ROOT / "assets/evidence.json").read_text())
    assert proof["status"] == "passed" and proof["actualAndroidEmulator"]
    assert proof["actualPackageForceStop"] and proof["nativeScenarios"] == 2
    assert snapshot["readOnly"] and snapshot["curation"]["actualAndroidEvidence"]
    assert snapshot["reports"] and snapshot["visits"]
    for report in snapshot["reports"]:
        data = (
            json.dumps(report["payload"], ensure_ascii=False, sort_keys=True, separators=(",", ":"))
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
            .encode()
        )
        assert hashlib.sha256(data).hexdigest() == report["hash"]
    subprocess.run(
        [
            args.flutter,
            "build",
            "web",
            "--release",
            "--no-web-resources-cdn",
            "--base-href",
            "/daymark/",
            "--dart-define=DAYMARK_SHOWCASE=true",
        ],
        cwd=ROOT,
        check=True,
    )
    site = ROOT / "build/web"
    (site / ".nojekyll").write_text("")
    assert (site / "main.dart.js").is_file()
    manifest = [
        {
            "name": p.relative_to(site).as_posix(),
            "bytes": p.stat().st_size,
            "sha256": hashlib.sha256(p.read_bytes()).hexdigest(),
        }
        for p in sorted(site.rglob("*"))
        if p.is_file()
    ]
    artifacts = ROOT / ".artifacts"
    artifacts.mkdir(exist_ok=True)
    (artifacts / "showcase-build.json").write_text(
        json.dumps({"actualAndroidSnapshot": True, "readOnly": True, "files": manifest}, indent=2)
        + "\n"
    )
    print(json.dumps({"readOnlyAndroidEvidence": True, "siteFiles": len(manifest)}))


if __name__ == "__main__":
    main()
