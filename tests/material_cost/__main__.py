"""Verify recovered material-price storage and SLA arithmetic without a display."""

import subprocess
import tempfile
from pathlib import Path

from tests.support import Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--zig", default="zig")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    source = root / "src/materials/cost.zig"
    test_source = Path(__file__).with_name("main.zig")
    with tempfile.TemporaryDirectory(prefix="preform-material-cost-") as directory:
        checked(
            subprocess.run(
                [
                    args.zig,
                    "test",
                    "--cache-dir",
                    str(Path(directory) / "cache"),
                    "--dep",
                    "material_cost",
                    "-Mroot=" + str(test_source),
                    "-Mmaterial_cost=" + str(source),
                ],
                capture_output=True,
                text=True,
                check=False,
                timeout=120,
            ),
            "material_cost",
        )


if __name__ == "__main__":
    run("material_cost", main)
