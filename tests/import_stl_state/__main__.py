"""Verify the desktop mesh state, private processing, and undoable adoption."""

import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form")
    parser.add_argument("--case")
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
    cases = (
        "normal",
        "obj",
        "repair",
        "ignore_repair",
        "invalid",
        "small_mm",
        "small_inches",
        "large_fit",
        "large_ignore",
        "headless",
        "cancel_read",
        "cancel_postprocess",
        "change_target",
        "reset",
        "group",
        "empty_group",
        "multiple_normal",
        "multiple_repair",
        "multiple_invalid",
        "multiple_cancel_read",
        "multiple_cancel_running",
        "multiple_cancel_postprocess",
        "multiple_change_target",
        "multiple_reset",
        "multiple_group",
        "multiple_empty_group",
    )
    selected = [name for name in cases if args.case in (None, name)]
    if not selected:
        raise Failure("unknown_case", name=args.case)
    with tempfile.TemporaryDirectory(prefix="preform-import-stl-state-") as directory:
        for name in selected:
            mode = name.removeprefix("multiple_")
            root = Path(directory) / name
            root.mkdir()
            size = (
                1
                if mode.startswith("small_")
                else 1000
                if mode.startswith("large_")
                else 10
            )
            complete, broken, obj, invalid = fixtures(root, size)
            source = (
                obj
                if mode == "obj"
                else broken
                if mode in ("repair", "ignore_repair")
                else invalid
                if mode == "invalid"
                else complete
            )
            arguments = ["--source-url", source.as_uri(), "--case", name]
            if name.startswith("multiple_"):
                second = root / "second"
                second.mkdir()
                _, _, second_obj, _ = fixtures(second, 20)
                if mode == "cancel_running":
                    # Keep parsing active after the first file reports progress.
                    # The case owns this large fixture; no shared generated asset.
                    data = complete.read_bytes()
                    second_obj = second / "large.stl"
                    second_obj.write_bytes(
                        data[:80] + struct.pack("<I", 400_000) + data[84:] * 100_000
                    )
                arguments += ["--second-url", second_obj.as_uri()]
            checked(
                subprocess.run(
                    [*command, *arguments],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=150,
                ),
                "import_stl_state_" + name,
            )


if __name__ == "__main__":
    run("import_stl_state", main)
