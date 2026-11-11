"""Verify dialog folder contracts, URL handling and encoded settings across restarts."""

import base64
import configparser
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
    parser.add_argument("--vendor-library", type=Path)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-file-dialog-") as directory:
        root = Path(directory)
        environment = os.environ | {
            "PREFORM_CRASH_DSN": "",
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
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")

        def phase(name: str) -> None:
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--qml",
                        Path(__file__).with_name("main.qml").resolve().as_uri(),
                        "--test-root",
                        root.as_uri() + "/",
                        "--file-dialog-phase",
                        name,
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=90,
                    check=False,
                ),
                "file_dialog_" + name,
                silent_stderr=True,
            )

        phase("write")
        phase("restore")
        files = list((root / "config").rglob("*.conf"))
        matches: list[Path] = []
        for path in files:
            if "fileDialogDefaultFolder2" in path.read_text():
                matches.append(path)
        if len(matches) != 1:
            raise Failure("dialog_settings_file_count", count=len(matches))
        path = matches[0]
        settings = configparser.ConfigParser()
        settings.read(path)
        encoded = settings["PreFormFileDialogRegistry"][
            "fileDialogDefaultFolder2"
        ].strip('"')
        if base64.b64decode(encoded).decode() != "/tmp/模型 folder":
            raise Failure("dialog_folder_encoding")
        for name, text in (
            ("legacy", "file:///tmp/legacy%20folder"),
            ("malformed", "/tmp"),
        ):
            value = base64.b64encode(text.encode()).decode()
            if name == "malformed":
                value = "!!" + value + "@@"
            path.write_text(
                "".join(
                    "fileDialogDefaultFolder2=" + value + "\n"
                    if line.startswith("fileDialogDefaultFolder2=")
                    else line
                    for line in path.read_text().splitlines(keepends=True)
                )
            )
            before = path.read_bytes()
            phase(name)
            if path.read_bytes() != before:
                raise Failure("reading_rewrote_dialog_settings", phase=name)
        contract = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contract["PreForm::UI::FileDialogRegistry"],
            json.loads((root / "contract.json").read_text()),
            superclass="QObject",
        )


if __name__ == "__main__":
    run("file_dialog_registry", main)
