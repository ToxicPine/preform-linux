"""Verify original URL constants, overloads, PKCE and native feedback identities."""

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
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-urls-") as directory:
        root = Path(directory)
        for case in ("main", "login"):
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--vendor-library",
                        str(args.vendor_library.resolve()),
                        "--qml",
                        Path(__file__).with_name(case + ".qml").resolve().as_uri(),
                        "--test-root",
                        root.as_uri() + "/",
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
                    },
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                ),
                "external_urls_" + case,
                silent_stderr=True,
            )
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::Core::UI::PreFormURLs"],
            json.loads((root / "contract.json").read_text()),
            type_aliases={"Core::Workspace": "PreForm::Core::Workspace"},
        )
        expected = json.loads(Path(__file__).with_name("expected.json").read_text())
        actual = json.loads((root / "values.json").read_text())
        if actual.keys() != expected.keys():
            raise Failure("url_property_set_mismatch")
        for name, value in expected.items():
            if actual[name] != value:
                raise Failure(
                    "url_constant_mismatch",
                    property=name,
                    expected=value,
                    actual=actual[name],
                )


if __name__ == "__main__":
    run("external_urls", main)
