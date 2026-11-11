"""Verify native CAD tessellation through SDK tasks and the original desktop UI."""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--geometry", choices=("sphere", "cylinder", "pair"))
    parser.add_argument(
        "--mode",
        choices=(
            "full",
            "raw",
            "state",
            "batch",
            "original",
            "invalid",
            "split",
            "combined",
            "split-raw",
            "combined-raw",
        ),
    )
    args = parser.parse_args()
    runtime = args.vendor_library.resolve().parent / "hoops"
    if not runtime.is_dir():
        raise Failure("missing_cad_runtime", path=str(runtime))
    source = Path(__file__).parent
    cases = [
        (geometry, mode)
        for geometry in ("sphere", "cylinder")
        for mode in ("full", "raw", "state", "batch", "original", "invalid")
    ] + [("pair", mode) for mode in ("split", "combined", "split-raw", "combined-raw")]
    cases = [
        (geometry, mode)
        for geometry, mode in cases
        if (args.geometry is None or args.geometry == geometry)
        and (args.mode is None or args.mode == mode)
    ]
    if not cases:
        raise Failure("incompatible_cad_case_options")
    with tempfile.TemporaryDirectory(prefix="morpfer-import-cad-") as directory:
        for geometry, mode in cases:
            root = Path(directory) / geometry / mode
            binary = root / "bin" / "preform-linux"
            binary.parent.mkdir(parents=True)
            shutil.copy2(args.binary.resolve(), binary)
            # HOOPS resolves beside the executable. Each case owns its
            # executable and inputs; the pinned CAD runtime stays shared.
            (binary.parent / "hoops").symlink_to(runtime, target_is_directory=True)
            first = root / "first.step"
            second = root / "second.step"
            shutil.copyfile(source / geometry / "source.step", first)
            shutil.copyfile(first, second)
            command = [str(binary)]
            if args.runner:
                command.insert(0, str(args.runner.resolve()))
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        source.joinpath("main.qml").resolve().as_uri(),
                        "--source-url",
                        first.as_uri(),
                        "--second-url",
                        second.as_uri(),
                        "--geometry",
                        geometry,
                        "--mode",
                        mode,
                    ],
                    env=os.environ
                    | {
                        "PREFORM_CRASH_DSN": "",
                        "QML_IMPORT_PATH": str(args.fixture_root.resolve())
                        + os.pathsep
                        + os.environ.get("QML_IMPORT_PATH", ""),
                        "XDG_CONFIG_HOME": str(root / "config"),
                        "XDG_DATA_HOME": str(root / "data"),
                        "XDG_CACHE_HOME": str(root / "cache"),
                    },
                    capture_output=True,
                    text=True,
                    timeout=270,
                    check=False,
                ),
                "import_cad_" + geometry + "_" + mode,
                silent_stderr=True,
            )


if __name__ == "__main__":
    run("import_cad", main)
