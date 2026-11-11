"""Verify desktop command forwards with native geometry and undo/redo."""

import json
import os
import struct
import subprocess
import tempfile
from pathlib import Path

from tests.project_load.__main__ import tetrahedron
from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract
from tests.support_tracker.__main__ import supported_fixture


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--reader-url", required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-project-commands-") as directory:
        root = Path(directory)
        bodies = root / "two-bodies.stl"
        tetrahedron(bodies)
        data = bodies.read_bytes()
        shifted = bytearray(data[84:])
        for face in range(4):
            for vertex in range(3):
                offset = face * 50 + 12 + vertex * 12
                coordinate = struct.unpack_from("<f", shifted, offset)[0]
                struct.pack_into("<f", shifted, offset, coordinate + 20)
        bodies.write_bytes(data[:80] + struct.pack("<I", 8) + data[84:] + shifted)
        supported = supported_fixture(args.reader_url, root)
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
        # The headless Wayland fixture has no wl_seat. Clipboard payload tests
        # use Qt's local backend; model mutation keeps the normal platform.
        cases: tuple[tuple[str, str, dict[str, str]], ...] = (
            ("mutations", "main.qml", {}),
            ("split", "split.qml", {}),
            ("printer", "printer.qml", {}),
            ("original", "original.qml", {}),
            (
                "supports",
                "supports.qml",
                {"QT_QPA_PLATFORM": "offscreen", "QT_QUICK_BACKEND": "software"},
            ),
            (
                "clipboard",
                "clipboard.qml",
                {"QT_QPA_PLATFORM": "offscreen", "QT_QUICK_BACKEND": "software"},
            ),
        )
        for name, qml, overrides in cases:
            checked(
                subprocess.run(
                    [
                        *command,
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--resources",
                        str(args.resources.resolve()),
                        "--qml",
                        Path(__file__).with_name(qml).resolve().as_uri(),
                        "--source-url",
                        Path(__file__).with_name("tetrahedron.stl").resolve().as_uri(),
                        "--test-root",
                        root.as_uri() + "/",
                        "--bodies-url",
                        bodies.as_uri(),
                        "--supported-url",
                        supported.as_uri(),
                    ],
                    env=environment | overrides,
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                "project_commands_" + name,
                silent_stderr=True,
            )
        expected = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]["PreForm::LibPreForm::ProjectCommands"]
        actual = json.loads((root / "contract.json").read_text())
        check_contract(
            expected,
            actual,
            type_aliases={
                name: "PreForm::" + name
                for name in (
                    "Core::Workspace",
                    "Core::QmlScene*",
                    "PrintSettings::QmlPrintSetting*",
                    "Printer::I_Printer*",
                )
            },
        )
        if actual["parameter_names"] != [
            method["argument_names"] for method in expected["methods"]
        ]:
            raise Failure("command_parameter_names_mismatch")


if __name__ == "__main__":
    run("project_commands", main)
