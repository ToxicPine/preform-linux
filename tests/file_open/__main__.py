"""Verify file-event batching, login URLs, typed results and real launch arguments."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run
from tests.support.meta_contract import check_contract


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--rcc", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-file-open-") as directory:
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

        def execute(label: str, resources: Path, arguments: list[str]) -> None:
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        *arguments,
                    ],
                    cwd=root,
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=180,
                    check=False,
                ),
                label,
                silent_stderr=True,
            )

        execute(
            "file_open_events",
            args.resources,
            [
                "--qml",
                Path(__file__).with_name("main.qml").resolve().as_uri(),
                "--test-root",
                root.as_uri() + "/",
            ],
        )
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::LibPreForm::PreFormFileOpenEventCache"],
            json.loads((root / "contract.json").read_text()),
        )
        source = root / "input with spaces.stl"
        source.touch()
        literal = root / "--literal.form"
        literal.touch()
        template = Path(__file__).with_name("launch.qml").read_text()
        login = "preform://login?code=opaque&state=launch"
        cases = (
            ("files", [source.name, source.as_uri()], [source.as_uri()] * 2, ""),
            ("literal", ["--", literal.name], [literal.as_uri()], ""),
            ("login", [login], [], login),
            (
                "qt_arguments",
                ["-platform", "wayland", source.name],
                [source.as_uri()],
                "",
            ),
        )
        for label, arguments, expected, expected_login in cases:
            case = root / label
            case.mkdir()
            qml = template.replace(
                "property var expected: []",
                "property var expected: " + json.dumps(expected),
            )
            qml = qml.replace(
                'property string expectedLogin: ""',
                "property string expectedLogin: " + json.dumps(expected_login),
            )
            (case / "launch.qml").write_text(qml)
            qrc = case / "launch.qrc"
            qrc.write_text(
                '<RCC><qresource prefix="/qml"><file alias="MainWindowLoader.qml">launch.qml</file></qresource>'
                '<qresource prefix="/metadata"><file alias="resin-droplet.svg">../resin.svg</file></qresource></RCC>\n'
            )
            resources = case / "launch.rcc"
            checked(
                subprocess.run(
                    [
                        str(args.rcc.resolve()),
                        "--binary",
                        "--output",
                        str(resources),
                        str(qrc),
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                ),
                "file_open_resource_" + label,
                silent_stderr=True,
            )
            execute("file_open_launch_" + label, resources, arguments)


if __name__ == "__main__":
    run("file_open", main)
