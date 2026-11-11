"""Verify pinned project-row contracts, atomic bindings and QObject lifetimes."""

import copy
import json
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
    with tempfile.TemporaryDirectory(prefix="morpfer-project-data-") as directory:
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
                capture_output=True,
                text=True,
                check=False,
                timeout=60,
            ),
            "project_data",
            silent_stderr=True,
        )
        contracts = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]
        for file, name in (
            ("volume", "BuildVolumeDisplayData"),
            ("item", "SceneItemDisplayData"),
            ("edit", "MeshEditDisplayData"),
        ):
            expected = copy.deepcopy(contracts["PreForm::UI::" + name])
            # MOC kept the namespace-relative spelling. The probe also checks
            # identity, flags and ownership against the pinned SDK enum itself.
            for property in expected["properties"]:
                if property["type"] == "Core::ModelLocking":
                    property["type"] = "PreForm::Core::ModelLocking"
            check_contract(expected, json.loads((root / (file + ".json")).read_text()))


if __name__ == "__main__":
    run("project_data", main)
