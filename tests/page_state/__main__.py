"""Verify original page transitions and the SDK account/OAuth boundary."""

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
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-page-state-") as directory:
        root = Path(directory)
        checked(
            subprocess.run(
                [
                    *command,
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--output-root",
                    str(root),
                ],
                env=os.environ
                | {
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "XDG_DATA_HOME": str(root / "data"),
                    "XDG_CACHE_HOME": str(root / "cache"),
                },
                capture_output=True,
                text=True,
                check=False,
                timeout=90,
            ),
            "page_state",
            silent_stderr=True,
        )
        contracts = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::LibPreForm::PreFormAppState::PageStateManager"],
            json.loads((root / "contract.json").read_text()),
        )


if __name__ == "__main__":
    run("page_state", main)
