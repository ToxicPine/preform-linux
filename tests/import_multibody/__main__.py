"""Verify native multi-body metadata, original import choices and private scenes."""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Failure, Parser, checked, run

CASES = (
    "combined",
    "separate",
    "preserve",
    "headless",
    "force",
    "mixed",
    "group",
    "single",
    "invalid",
    "capture",
    "cancel_metadata",
    "cancel_running",
    "reset_overlap",
    "destroy_running",
    "change_target",
    "original_combined",
    "original_separate",
    "original_preserve",
    "original_cancel",
    "original_headless",
    "original_force",
)


def single_body_3mf(source: Path, destination: Path) -> None:
    namespace = "{http://schemas.microsoft.com/3dmanufacturing/core/2015/02}"
    with (
        zipfile.ZipFile(source) as original,
        zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED) as output,
    ):
        for name in original.namelist():
            data = original.read(name)
            if name.endswith(".model"):
                model = ET.fromstring(data)
                for tag, attribute in (("resources", "id"), ("build", "objectid")):
                    parent = model.find(namespace + tag)
                    if parent is None:
                        raise Failure("invalid_3mf_fixture")
                    for element in list(parent):
                        if element.get(attribute) == "2":
                            parent.remove(element)
                data = ET.tostring(model, encoding="utf-8", xml_declaration=True)
            output.writestr(name, data)


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--target-form", type=Path)
    parser.add_argument("--format", choices=("step", "3mf"))
    parser.add_argument("--case", choices=CASES)
    args = parser.parse_args()
    runtime = args.vendor_library.resolve().parent / "hoops"
    if not runtime.is_dir():
        raise Failure("missing_cad_runtime", path=str(runtime))
    assets = Path(__file__).parent
    formats = (args.format,) if args.format else ("step", "3mf")
    cases = (args.case,) if args.case else CASES
    with tempfile.TemporaryDirectory(prefix="morpfer-import-multibody-") as directory:
        for format_name in formats:
            for case in cases:
                root = Path(directory) / format_name / case
                binary = root / "bin" / "preform-linux"
                binary.parent.mkdir(parents=True)
                shutil.copy2(args.binary.resolve(), binary)
                (binary.parent / "hoops").symlink_to(runtime, target_is_directory=True)
                source = root / ("source." + format_name)
                template = assets / format_name / source.name
                if case == "single":
                    if format_name == "3mf":
                        single_body_3mf(template, source)
                    else:
                        shutil.copyfile(assets / "single" / "source.step", source)
                elif case != "invalid":
                    shutil.copyfile(template, source)
                second, *_ = fixtures(root, 10)
                arguments = [
                    "--source-url",
                    source.as_uri(),
                    "--second-url",
                    second.as_uri(),
                    "--case",
                    case,
                    "--format",
                    format_name,
                ]
                if args.target_form:
                    target = root / "initial.form"
                    shutil.copy2(args.target_form.resolve(), target)
                    arguments += ["--target-form", target.as_uri()]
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
                            assets.joinpath("main.qml").resolve().as_uri(),
                            *arguments,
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
                        timeout=180,
                        check=False,
                    ),
                    "import_multibody_" + format_name + "_" + case,
                    silent_stderr=True,
                )


if __name__ == "__main__":
    run("import_multibody", main)
