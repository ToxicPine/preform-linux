"""Verify announcement migration, dismissal, persistence and original Qt contract."""

import configparser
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
    parser.add_argument("--vendor-library", type=Path)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    if args.vendor_library:
        command += ["--vendor-library", str(args.vendor_library.resolve())]
    expected = json.loads(
        args.resources.with_name("desktop-contracts.json").read_text()
    )["classes"]["PreForm::LibPreForm::WhatsNewRegistry"]
    with tempfile.TemporaryDirectory(prefix="morpfer-announcement-") as directory:
        for previous in (None, "72", "73", "74", "invalid"):
            root = Path(directory) / (previous or "fresh")
            settings = root / "config/Morpfer/Morpfer.conf"
            settings.parent.mkdir(parents=True)
            if previous is not None:
                settings.write_text(
                    "[PreFormAnnouncementRegistry]\n"
                    f"neverShowCurrentAnnouncementAgain={previous}\n"
                )
            contract = root / "contract.json"
            checked(
                subprocess.run(
                    [
                        *command,
                        "--resources",
                        str(args.resources.resolve()),
                        "--qml",
                        Path(__file__).with_name("main.qml").resolve().as_uri(),
                        "--expected-show",
                        str(previous in ("72", "invalid")).lower(),
                        "--contract-url",
                        contract.as_uri(),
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
                "whats_new_" + (previous or "fresh"),
                silent_stderr=True,
            )
            check_contract(expected, json.loads(contract.read_text()))
            persisted = configparser.ConfigParser()
            persisted.read(settings)
            group = persisted["PreFormAnnouncementRegistry"]
            if (
                group.getint("neverShowCurrentAnnouncementAgain") != 73
                or group.getint("neverShowCurrentBetaAnnouncementAgain") != 4
            ):
                raise Failure("announcement_not_persisted", previous=previous)


if __name__ == "__main__":
    run("whats_new", main)
