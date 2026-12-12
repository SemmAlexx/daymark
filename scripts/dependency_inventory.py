"""Record installed upstream notices; no package sources or toolchains are copied."""

import hashlib
import importlib.metadata as metadata
import json
import re
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parent.parent


def main():
    packages = json.loads((ROOT / ".dart_tool/package_config.json").read_text())["packages"]

    def package_path(package):
        uri = urlparse(package["rootUri"])
        return (
            Path(unquote(uri.path))
            if uri.scheme == "file"
            else (ROOT / ".dart_tool" / package["rootUri"]).resolve()
        )

    sdk = package_path(next(p for p in packages if p["name"] == "flutter")).parent.parent
    records = {"pythonRuntime": [], "pythonDevelopment": [], "dartPackages": []}
    notices = [
        "Daymark 1.0 — third-party attribution",
        "Original application, API, UI and synthetic fixtures: MIT, copyright 2026 SemmAlexx. "
        "Dependencies retain their upstream terms. Source archives exclude environments, signing keys, "
        "SDKs and caches. The Android APK and browser evidence viewer bundle Flutter/Dart runtimes; "
        "their generated NOTICES.Z files and in-app open-source notices accompany those builds. "
        "Android OS SQLite and Android system components are provided by the operator's device. "
        "This inventory includes development-only dependencies and non-Android platform adapters, "
        "which are not all part of the shipped Android runtime.",
    ]
    runtime = {
        n
        for n, _ in re.findall(
            r"^([\w.-]+)==([^\s\\]+)", (ROOT / "backend/requirements.lock").read_text(), re.M
        )
    }
    for name, version in re.findall(
        r"^([\w.-]+)==([^\s\\]+)", (ROOT / "backend/requirements-dev.lock").read_text(), re.M
    ):
        d = metadata.distribution(name)
        assert d.version == version
        declaration = (
            d.metadata.get("License-Expression")
            or d.metadata.get("License")
            or ", ".join(
                x.split(" :: ")[-1]
                for x in d.metadata.get_all("Classifier", [])
                if x.startswith("License ::")
            )
        )
        texts = [
            d.locate_file(p)
            for p in d.files or []
            if ".dist-info/" in str(p)
            and any(s in str(p).lower() for s in ["license", "notice", "copying"])
            and d.locate_file(p).is_file()
        ]
        assert declaration or texts, name
        records["pythonRuntime" if name in runtime else "pythonDevelopment"].append(
            {
                "name": name,
                "version": version,
                "upstream": f"https://pypi.org/project/{name}/{version}/",
                "license": declaration or "See upstream notice texts",
            }
        )
        notices += [
            "\n" + "=" * 70,
            f"Python: {name} {version}",
            "Declaration: " + (declaration or "See below"),
            *[p.read_text(errors="replace") for p in texts],
        ]
    lock = (ROOT / "pubspec.lock").read_text()
    for package in packages:
        name = package["name"]
        if name == "daymark":
            continue
        folder = package_path(package)
        version = re.search(
            r"^version:\s*['\"]?([^\s'\"]+)", (folder / "pubspec.yaml").read_text(), re.M
        )
        texts = sorted(
            p
            for p in folder.iterdir()
            if p.is_file() and p.name.lower().startswith(("license", "notice", "copying"))
        )
        if not texts and folder.is_relative_to(sdk / "packages"):
            texts = [sdk / "LICENSE"]
        assert texts, "Missing upstream license: " + name
        block = re.search(r"^  " + re.escape(name) + r":\n(.*?)(?=^  \w|^sdks:)", lock, re.M | re.S)
        integrity = re.search(r"sha256:\s*['\"]?([0-9a-f]{64})", block[1]) if block else None
        records["dartPackages"].append(
            {
                "name": name,
                "version": version[1] if version else "Flutter SDK 3.44.5",
                "source": "pub.dev" if integrity else "Flutter SDK 3.44.5",
                "lockSha256": integrity[1] if integrity else None,
                "licenseFiles": [
                    {"name": p.name, "sha256": hashlib.sha256(p.read_bytes()).hexdigest()}
                    for p in texts
                ],
            }
        )
        notices += [
            "\n" + "=" * 70,
            "Dart/Flutter: " + name,
            *[p.read_text(errors="replace") for p in texts],
        ]
    for label, file in [
        ("Flutter SDK 3.44.5", sdk / "LICENSE"),
        ("Dart SDK 3.12.2", sdk / "bin/cache/dart-sdk/LICENSE"),
        ("Bundled Roboto fonts", ROOT / "assets/fonts/Roboto_LICENSE.txt"),
    ]:
        assert file.is_file(), label
        notices += ["\n" + "=" * 70, label, file.read_text()]
    (ROOT / "docs/DEPENDENCY_INVENTORY.json").write_text(json.dumps(records, indent=2) + "\n")
    (ROOT / "THIRD_PARTY_NOTICES.txt").write_text("\n\n".join(notices) + "\n")
    print({k: len(v) for k, v in records.items()})


if __name__ == "__main__":
    main()
