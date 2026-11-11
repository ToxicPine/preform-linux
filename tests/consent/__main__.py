"""Verify upstream consent properties and Qt settings across separate processes."""

from __future__ import annotations

import configparser
import os
import subprocess
import tempfile
from pathlib import Path
from typing import override

from tests.support import Failure, Parser, checked
from tests.support import run as run_case


class QtSettings(configparser.ConfigParser):
    @override
    def optionxform(self, optionstr: str) -> str:
        return optionstr


def profile(root: Path) -> tuple[Path, configparser.ConfigParser]:
    found: list[tuple[Path, configparser.ConfigParser]] = []
    for path in root.rglob("*.conf"):
        settings = QtSettings(interpolation=None)
        settings.read(path)
        if settings.has_section("DataCollectionConsent"):
            found.append((path, settings))
    if len(found) != 1:
        raise Failure("consent_profile_count", count=len(found))
    return found[0]


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="preform-consent-") as directory:
        root = Path(directory)
        environment = os.environ.copy()
        environment.update(
            PREFORM_CRASH_DSN="",
            XDG_CONFIG_HOME=directory,
            XDG_CACHE_HOME=str(root / "cache"),
            XDG_DATA_HOME=str(root / "data"),
        )
        command = [
            str(args.binary.resolve()),
            "--resources",
            str(args.resources.resolve()),
            "--vendor-library",
            str(args.vendor_library.resolve()),
            "--qml",
            Path(__file__).with_name("main.qml").resolve().as_uri(),
        ]
        if args.runner is not None:
            command.insert(0, str(args.runner.resolve()))
        phases = [
            ("fresh", "3.64.2"),
            ("refuse", "3.64.2"),
            ("restore_refusal", "3.64.2"),
            ("upgrade", "3.64.3"),
            ("separate", "3.64.3"),
            ("accept", "3.64.3"),
            ("accept_upgrade", "4.0.0"),
            ("corrupt", "4.0.0"),
        ]
        for phase, version in phases:
            if phase == "corrupt":
                path, settings = profile(root)
                settings["DataCollectionConsent"]["Analytics\\currentConsentStatus"] = (
                    "invalid-status"
                )
                with path.open("w") as stream:
                    settings.write(stream)
            result = subprocess.run(
                [*command, "--test-phase", phase, "--test-version", version],
                env=environment,
                check=False,
                capture_output=True,
                text=True,
                timeout=30,
            )
            checked(result, "consent-" + phase)
            if phase in {"fresh", "corrupt"}:
                continue
            _, settings = profile(root)
            consent = settings["DataCollectionConsent"]
            expected = {
                "refuse": ("refused", "refused", "refused"),
                "restore_refusal": ("refused", "refused", "refused"),
                "upgrade": ("refused", "refused", "accepted"),
                "separate": ("accepted", "refused", "accepted"),
                "accept": ("accepted", "accepted", "refused"),
                "accept_upgrade": ("accepted", "accepted", "refused"),
            }[phase]
            for group, status in zip(
                ["Analytics", "Diagnostics", "Models"], expected, strict=True
            ):
                if consent[group + "\\currentConsentStatus"] != status:
                    raise Failure(
                        "consent_answer_not_persisted",
                        phase=phase,
                        group=group,
                        expected=status,
                    )
                if consent[group + "\\preFormVersionOfStatusChange"] != version:
                    raise Failure(
                        "consent_version_not_persisted",
                        phase=phase,
                        group=group,
                        expected=version,
                    )
            if phase == "accept":
                if consent["Diagnostics\\previousConsentStatus"] != "refused":
                    raise Failure("diagnostic_consent_history")
                if consent["Models\\previousConsentStatus"] != "accepted":
                    raise Failure("model_consent_history")


if __name__ == "__main__":
    run_case("consent", main)
