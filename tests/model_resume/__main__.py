"""Resume native model processing after atomically replacing its source file."""

import json
import os
import selectors
import subprocess
import tempfile
import time
from pathlib import Path

from tests.model_loader.__main__ import fixtures
from tests.support import Failure, Parser, checked, run


def exercise(
    command: list[str], root: Path, options: list[str], target_form: str | None
) -> None:
    root.mkdir()
    complete, broken, _, invalid = fixtures(root)
    source = (
        invalid
        if "--invalid" in options
        else broken
        if "--broken" in options
        else complete
    )
    environment = os.environ | {
        "PREFORM_CRASH_DSN": "",
        "XDG_CONFIG_HOME": str(root / "config"),
        "XDG_DATA_HOME": str(root / "data"),
        "XDG_CACHE_HOME": str(root / "cache"),
    }
    environment.setdefault("QT_QPA_PLATFORM", "offscreen")
    process = subprocess.Popen(
        [
            *command,
            "--source-url",
            source.as_uri(),
            "--source-path",
            str(source),
            *([] if target_form is None else ["--target-form", target_form]),
            *options,
        ],
        env=environment,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    assert process.stderr is not None
    output: list[str] = []
    replaced = False
    deadline = time.monotonic() + 120
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(process.stderr, selectors.EVENT_READ)
            while process.poll() is None:
                if time.monotonic() > deadline:
                    raise Failure("resume_timeout", options=options)
                if not selector.select(timeout=1):
                    continue
                line = process.stderr.readline()
                if not line:
                    break
                output.append(line)
                if not line.startswith("info: {"):
                    continue
                message = json.loads(line.removeprefix("info: "))
                if message.get("event") != "reader_ready":
                    continue
                if replaced:
                    raise Failure("duplicate_reader_ready")
                replacement = root / "replacement.stl"
                replacement.write_bytes(
                    b"The original mesh file is no longer available"
                )
                os.replace(replacement, source)
                replaced = True
        stdout, remaining = process.communicate(timeout=5)
        output.append(remaining)
        checked(
            subprocess.CompletedProcess(
                process.args, process.returncode, stdout, "".join(output)
            ),
            "model_resume_" + "_".join(option.removeprefix("--") for option in options),
        )
        if replaced != ("--invalid" not in options):
            raise Failure("source_replacement_protocol", options=options)
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--target-form")
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    command += [
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
        "--qml",
        Path(__file__).with_name("main.qml").resolve().as_uri(),
    ]
    with tempfile.TemporaryDirectory(prefix="preform-model-resume-") as directory:
        for index, options in enumerate(
            (
                [],
                ["--broken"],
                ["--broken", "--ignore-repair"],
                ["--cancel-processing"],
                ["--invalid"],
                ["--inches"],
                ["--broken", "--inches"],
                ["--staged"],
                ["--staged", "--broken"],
                ["--staged", "--broken", "--ignore-repair"],
                ["--staged", "--broken", "--cancel-repair"],
                ["--staged", "--cancel-postprocess"],
                ["--staged", "--cancel-assemble"],
                ["--staged", "--invalid"],
            )
        ):
            exercise(command, Path(directory) / str(index), options, args.target_form)


if __name__ == "__main__":
    run("model_resume", main)
