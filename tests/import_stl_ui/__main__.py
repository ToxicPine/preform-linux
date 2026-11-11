"""Run the recovered mesh-import QML state machine against native project history."""

import subprocess
import sys
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form")
    args = parser.parse_args()
    command = [
        sys.executable,
        "-m",
        "tests.support.qml",
        "--binary",
        str(args.binary.resolve()),
        "--qml",
        str(Path(__file__).with_name("main.qml")),
    ]
    if args.runner is not None:
        command += ["--runner", str(args.runner.resolve())]
    command += [
        "--",
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
    ]
    if args.target_form is not None:
        command += ["--target-form", args.target_form]
    with tempfile.TemporaryDirectory(prefix="preform-import-stl-ui-") as directory:
        for case in (
            "stl",
            "obj",
            "multiple",
            "multiple_group",
            "empty_group",
            "invalid",
            "change_target",
        ):
            root = Path(directory) / case
            root.mkdir()
            complete, _, obj, invalid = fixtures(root)
            source = (
                obj if case == "obj" else invalid if case == "invalid" else complete
            )
            arguments = ["--case", case, "--source-url", source.as_uri()]
            if case.startswith("multiple"):
                second = root / "second"
                second.mkdir()
                _, _, second_obj, _ = fixtures(second, 20)
                arguments += ["--second-url", second_obj.as_uri()]
            checked(
                subprocess.run(
                    [*command, *arguments],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=150,
                ),
                "import_stl_ui_" + case,
            )


if __name__ == "__main__":
    run("import_stl_ui", main)
