"""Verify saved support profiles, native settings, persistence and Qt contracts."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-support-profiles-") as directory:
        root = Path(directory)
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
            "QT_QPA_PLATFORM": "offscreen",
            "QT_QUICK_BACKEND": "software",
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
            "QML_IMPORT_PATH": os.pathsep.join(
                filter(
                    None,
                    (
                        str(args.fixture_root.resolve()),
                        os.environ.get("QML_IMPORT_PATH"),
                    ),
                )
            ),
        }

        def execute(mode: str, diagnostic: bool = False) -> None:
            result = subprocess.run(
                [
                    *command,
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--qml",
                    Path(__file__).with_name("main.qml").resolve().as_uri(),
                    "--test-root",
                    root.as_uri() + "/",
                    "--mode",
                    mode,
                ],
                env=environment,
                capture_output=True,
                text=True,
                timeout=150,
                check=False,
            )
            if diagnostic and result.returncode == 0:
                details = [json.loads(line) for line in result.stderr.splitlines()]
                if (
                    len(details) != 1
                    or details[0].get("event") != "support_profile_registry_unavailable"
                ):
                    raise Failure("profile_registry_diagnostic", diagnostics=details)
                result.stderr = ""
            checked(result, "support_profiles_" + mode, silent_stderr=True)

        execute("create")
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            expected["PreForm::LibPreForm::SupportProfilesController"],
            json.loads((root / "contract.json").read_text()),
        )
        record = json.loads((root / "result.json").read_text())
        path = Path(record["path"])
        original = path.read_text()
        execute("reload")
        legacy = json.loads(original)
        del legacy["version"]
        path.write_text(json.dumps(legacy))
        execute("reload")
        flagged = json.loads(original)
        metadata = flagged["Custom"][0]["metadata"]
        metadata["dynamic_feature_flag"] = "preform-flag-supportProfiles"
        path.write_text(json.dumps(flagged))
        execute("metadata_update")
        if json.loads(path.read_text())["Custom"][0]["metadata"] != metadata:
            raise Failure("updated_profile_metadata_changed")
        for malformed in (
            "{",
            '{"version":2,"Custom":[]}',
            '{"version":1,"Custom":[{}]}',
        ):
            path.write_text(malformed)
            execute("unavailable", diagnostic=True)
            if path.read_text() != malformed:
                raise Failure("corrupt_registry_overwritten")


if __name__ == "__main__":
    run("support_profiles", main)
