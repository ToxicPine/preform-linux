"""Verify deferred autosave, recovery metadata, shutdown and safe file ownership."""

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
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-auto-save-") as directory:
        root = Path(directory)

        def execute(
            label: str,
            qml: str,
            profile: Path,
            *,
            environment: dict[str, str] | None = None,
            arguments: tuple[str, ...] = (),
            expected_exit: int = 0,
            directory_warning: bool = False,
            vendor: bool = False,
        ) -> None:
            profile.mkdir(parents=True, exist_ok=True)
            sentinel = profile / "recovery.form"
            sentinel.write_bytes(b"working-directory sentinel")
            stderr = checked(
                subprocess.run(
                    [
                        *command,
                        *(
                            ["--vendor-library", str(args.vendor_library.resolve())]
                            if vendor
                            else []
                        ),
                        "--resources",
                        str(args.resources.resolve()),
                        "--qml",
                        Path(__file__).with_name(qml + ".qml").resolve().as_uri(),
                        "--test-root",
                        profile.as_uri() + "/",
                        *arguments,
                    ],
                    cwd=profile,
                    env=os.environ
                    | {
                        "TZ": "UTC",
                        "PREFORM_CRASH_DSN": "",
                        "PREFORM_ENV_DATA_DIRECTORY": str(profile / "runtime-data"),
                        "FORMLABS_DISABLE_AUTOSAVE": "0",
                        "XDG_CONFIG_HOME": str(profile / "config"),
                        "XDG_DATA_HOME": str(profile / "data"),
                        "XDG_CACHE_HOME": str(profile / "cache"),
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
                    | (environment or {}),
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                label,
                expected_exit=expected_exit,
                silent_stderr=not directory_warning,
            )
            if directory_warning:
                events = [json.loads(line) for line in stderr.splitlines()]
                if (
                    len(events) != 1
                    or events[0].get("event") != "auto_save_unavailable"
                    or events[0].get("code") != "directory_unavailable"
                ):
                    raise Failure("unexpected_directory_diagnostic", events=events)
            if sentinel.read_bytes() != b"working-directory sentinel":
                raise Failure("working_directory_file_changed", case=label)

        unit = root / "unit-λ spaces"
        execute("auto_save_unit", "main", unit)
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::LibPreForm::AutoSaveManager"],
            json.loads((unit / "contract.json").read_text()),
        )
        observed_path = json.loads((unit / "path.json").read_text())["path"]
        if observed_path != str(unit / "runtime-data/autosave/recovery.form"):
            raise Failure("recovery_path_mismatch", actual=observed_path)
        disabled = root / "disabled"
        recovery = disabled / "runtime-data/autosave/recovery.form"
        recovery.parent.mkdir(parents=True)
        recovery.write_bytes(b"preserve existing recovery")
        execute(
            "auto_save_disabled",
            "blocked",
            disabled,
            environment={"FORMLABS_DISABLE_AUTOSAVE": "1"},
        )
        if recovery.read_bytes() != b"preserve existing recovery":
            raise Failure("disabled_recovery_file_changed")
        invalid = root / "invalid-directory"
        invalid.mkdir()
        blocker = invalid / "blocker"
        blocker.write_bytes(b"not a directory")
        execute(
            "auto_save_invalid_directory",
            "blocked",
            invalid,
            environment={"PREFORM_ENV_DATA_DIRECTORY": str(blocker)},
            directory_warning=True,
        )
        execute(
            "auto_save_empty_directory",
            "blocked",
            root / "empty-directory",
            environment={"PREFORM_ENV_DATA_DIRECTORY": ""},
            directory_warning=True,
        )
        shutdown = root / "shutdown"
        recovery = shutdown / "runtime-data/autosave/recovery.form"
        execute("auto_save_clean_shutdown", "snapshot", shutdown)
        if recovery.exists():
            raise Failure("normal_shutdown_retained_recovery")
        execute(
            "auto_save_abrupt_shutdown",
            "snapshot",
            shutdown,
            arguments=("--crash",),
            expected_exit=73,
        )
        if not recovery.is_file():
            raise Failure("abrupt_shutdown_lost_recovery")
        execute("auto_save_recovery", "snapshot", shutdown, arguments=("--recover",))
        if recovery.exists():
            raise Failure("recovered_shutdown_retained_file")
        native = root / "native-form"
        recovery = native / "runtime-data/autosave/recovery.form"
        execute(
            "auto_save_native_form",
            "roundtrip",
            native,
            vendor=True,
            arguments=(
                "--source-url",
                Path(__file__).with_name("tetrahedron.stl").resolve().as_uri(),
            ),
            expected_exit=73,
        )
        if not recovery.is_file() or recovery.stat().st_size <= 16:
            raise Failure("native_recovery_form_missing")
        execute(
            "auto_save_native_recovery",
            "roundtrip",
            native,
            vendor=True,
            arguments=("--recover",),
        )
        if recovery.exists():
            raise Failure("native_recovery_file_retained")
        original = root / "original-ui"
        execute(
            "auto_save_original_ui",
            "original",
            original,
            vendor=True,
            arguments=(
                "--source-url",
                Path(__file__).with_name("tetrahedron.stl").resolve().as_uri(),
            ),
            expected_exit=73,
        )
        execute(
            "auto_save_original_ui_recovery",
            "roundtrip",
            original,
            vendor=True,
            arguments=("--recover",),
        )
        if (original / "runtime-data/autosave/recovery.form").exists():
            raise Failure("original_ui_recovery_file_retained")


if __name__ == "__main__":
    run("auto_save", main)
