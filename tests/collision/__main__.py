"""Verify native collision geometry, cancellation, futures and Qt contracts."""

import copy
import json
import os
import struct
import subprocess
import tempfile
from pathlib import Path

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
    with tempfile.TemporaryDirectory(prefix="preform-collision-") as directory:
        root = Path(directory)
        mesh = root / "tetrahedron.stl"
        vertices = ((0, 0, 0), (10, 0, 0), (0, 10, 0), (0, 0, 10))
        faces = ((0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3))
        data = bytearray(80) + struct.pack("<I", len(faces))
        for a, b, c in faces:
            data.extend(
                struct.pack(
                    "<12fH", 0, 0, 0, *vertices[a], *vertices[b], *vertices[c], 0
                )
            )
        mesh.write_bytes(data)
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    (Path(__file__).parent / "main.qml").resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--mesh-url",
                    mesh.as_uri(),
                    "--test-root",
                    root.as_uri() + "/",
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
                timeout=420,
                check=False,
            ),
            "collision_main",
            silent_stderr=True,
        )
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, filename in (
            ("CollisionDetectionTaskFactory", "factory.json"),
            ("U_CollisionDetectionResult", "future.json"),
            ("CollisionDetectionResult", "result.json"),
        ):
            expected = copy.deepcopy(contracts["PreForm::CollisionDetection::" + name])
            actual = json.loads((root / filename).read_text())
            # MOC stores a local pointer spelling. Qt reflection resolves its
            # registered typedef to the same fully qualified pointer metatype.
            aliases = {
                "CollisionDetectionResult*": "PreForm::CollisionDetection::CollisionDetectionResult*"
            }
            for contract in (expected, actual):
                for prop in contract["properties"]:
                    if isinstance(prop["type"], str):
                        prop["type"] = aliases.get(prop["type"], prop["type"])
                for method in contract["methods"]:
                    method["types"] = [
                        aliases.get(kind, kind) if isinstance(kind, str) else kind
                        for kind in method["types"]
                    ]
            check_contract(expected, actual)


if __name__ == "__main__":
    run("collision", main)
