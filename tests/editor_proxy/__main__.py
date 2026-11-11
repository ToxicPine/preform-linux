"""Verify the original proxy contract and SDK profiles through Qt's real model pipeline."""

import json
import os
import subprocess
import tempfile
from pathlib import Path
from uuid import UUID

from tests.support import Parser, checked, run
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
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-editor-proxy-") as directory:
        root = Path(directory)
        library = root / "library"
        library.mkdir()
        for mode in ("seed", "verify"):
            checked(
                subprocess.run(
                    [
                        *command,
                        "--qml",
                        Path(__file__).with_name("main.qml").resolve().as_uri(),
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--test-root",
                        root.as_uri() + "/",
                        "--mode",
                        mode,
                    ],
                    env=os.environ
                    | {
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
                        "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                        + ";qml.debug=false;qml.info=false",
                    },
                    capture_output=True,
                    text=True,
                    timeout=240,
                    check=False,
                ),
                f"editor_proxy_{mode}",
                silent_stderr=True,
            )
            if mode == "seed":
                seed = json.loads((root / "seed.fps").read_text())
                cases = (
                    ("older", "2024-01-02T03:04:05.000"),
                    ("newer", "2025-01-02T03:04:05.000"),
                    ("tie A", "2026-01-02T03:04:05.123"),
                    ("tie B", "2026-01-02T03:04:05.123"),
                    ("undated A", None),
                    ("undated Z", None),
                )
                for index, (name, modified) in enumerate(cases):
                    profile = json.loads(json.dumps(seed))
                    metadata = profile["metadata"]
                    metadata.update(id="{" + str(UUID(int=index + 1)) + "}", name=name)
                    if modified is None:
                        metadata.pop("last_modified", None)
                    else:
                        metadata["last_modified"] = modified
                    (library / f"{index}.fps").write_text(json.dumps(profile) + "\n")
        name = "PreForm::PrintSettings::Editor::PrintSettingsSortFilterProxyModel"
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"][name]
        actual = json.loads((root / "contract.json").read_text())
        check_contract(expected, actual, superclass="QSortFilterProxyModel")


if __name__ == "__main__":
    run("editor_proxy", main)
