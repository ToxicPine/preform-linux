"""Verify bounded source reads, cancellation, deterministic results and joining."""

import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--cxx", default="c++")
    args = parser.parse_args()
    assets = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory(prefix="morpfer-import-sources-") as directory:
        binary = Path(directory) / "source-jobs"
        checked(
            subprocess.run(
                [
                    args.cxx,
                    "-std=c++17",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-pthread",
                    "-I" + str(assets.parents[1] / "src"),
                    str(assets / "main.cpp"),
                    "-o",
                    str(binary),
                ],
                capture_output=True,
                text=True,
                timeout=120,
                check=False,
            ),
            "import_sources_compile",
            silent_stderr=True,
        )
        checked(
            subprocess.run(
                [str(binary)], capture_output=True, text=True, timeout=30, check=False
            ),
            "import_sources_runtime",
            silent_stderr=True,
        )


if __name__ == "__main__":
    run("import_sources", main)
