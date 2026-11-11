"""Verify the native tour contract, page snapshots and original onboarding view."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--screenshot", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-onboarding-") as directory:
        root = Path(directory)
        checked(
            subprocess.run(
                [
                    *command,
                    "--qml",
                    (Path(__file__).parent / "main.qml").resolve().as_uri(),
                    "--resources",
                    str(args.resources.resolve()),
                    "--vendor-library",
                    str(args.vendor_library.resolve()),
                    "--test-root",
                    root.as_uri() + "/",
                    *(
                        ["--screenshot", str(args.screenshot.resolve())]
                        if args.screenshot
                        else []
                    ),
                ],
                env=os.environ
                | {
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
                    "QT_LOGGING_RULES": os.environ.get("QT_LOGGING_RULES", "")
                    + ";qml.debug=false;qml.info=false",
                },
                capture_output=True,
                text=True,
                timeout=420,
                check=False,
            ),
            "onboarding_main",
            silent_stderr=True,
        )
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        for name, filename in (
            ("OnboardingController", "controller.json"),
            ("OnboardingStepModel", "step.json"),
        ):
            expected = contracts["PreForm::UI::Onboarding::" + name]
            actual = json.loads((root / filename).read_text())
            check_contract(expected, actual)
            if expected["enums"] != actual["enums"]:
                raise Failure(
                    "qt_enum_mismatch",
                    expected=expected["enums"],
                    actual=actual["enums"],
                )


if __name__ == "__main__":
    run("onboarding", main)
