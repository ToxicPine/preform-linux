"""Verify recent-file ordering, Qt contracts, persistence and the original menu."""

import base64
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
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="morpfer-recent-files-") as directory:
        root = Path(directory)
        environment = os.environ | {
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
        }
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")

        def phase(name: str) -> None:
            menu = name == "menu"
            checked(
                subprocess.run(
                    [
                        *command,
                        *(
                            ["--vendor-library", str(args.vendor_library.resolve())]
                            if menu
                            else []
                        ),
                        "--resources",
                        str(args.resources.resolve()),
                        "--qml",
                        Path(__file__)
                        .with_name("menu.qml" if menu else "main.qml")
                        .resolve()
                        .as_uri(),
                        "--test-root",
                        root.as_uri() + "/",
                        "--phase",
                        name,
                    ],
                    env=environment,
                    cwd=root,
                    capture_output=True,
                    text=True,
                    timeout=90,
                    check=False,
                ),
                "recent_files_" + name,
                silent_stderr=True,
            )

        phase("write")
        contracts = json.loads(
            args.resources.resolve().with_name("desktop-contracts.json").read_text()
        )["classes"]
        check_contract(
            contracts["PreForm::LibPreForm::RecentFilesRegistry"],
            json.loads((root / "contract.json").read_text()),
        )
        expected = [
            root.as_uri() + "/relative/form.form",
            "file:///tmp/final 模型.form",
            "file:///tmp/recent-6.form",
            *(f"file:///tmp/recent-{index}.form" for index in range(19, 8, -1)),
        ]
        observed = json.loads((root / "urls.json").read_text())["urls"]
        if observed != expected:
            raise Failure(
                "typed_recent_list_mismatch", expected=expected, actual=observed
            )
        paths = [
            path
            for path in (root / "config").rglob("*.conf")
            if "recentFileUrls_2" in path.read_text()
        ]
        if len(paths) != 1:
            raise Failure("recent_settings_file_count", count=len(paths))
        path = paths[0]

        def persisted() -> str:
            settings = configparser.ConfigParser(interpolation=None)
            settings.read(path)
            return settings["RecentFilesRegistry"]["recentFileUrls_2"].strip('"')

        actual = [base64.b64decode(value).decode() for value in persisted().split("&")]
        if actual != expected:
            raise Failure("recent_settings_encoding", expected=expected, actual=actual)
        before = path.read_bytes()
        phase("restore")
        if path.read_bytes() != before:
            raise Failure("reading_rewrote_recent_settings")
        phase("clear")
        if persisted() != "":
            raise Failure("cleared_recent_settings_not_empty")
        seeded = [
            "file:///tmp/seed.form",
            "file:///tmp/seed.form",
            "relative/saved.form",
            "https://example.test/missing.form",
            *(f"file:///tmp/seed-{index}.form" for index in range(20)),
        ]
        encoded = "&&".join(
            "!!" + base64.b64encode(value.encode()).decode() + "@@" for value in seeded
        )
        path.write_text(
            "".join(
                "recentFileUrls_2=" + encoded + "\n"
                if line.startswith("recentFileUrls_2=")
                else line
                for line in path.read_text().splitlines(keepends=True)
            )
        )
        before = path.read_bytes()
        phase("seed")
        observed = json.loads((root / "urls.json").read_text())["urls"]
        if observed != seeded[:14]:
            raise Failure("seeded_recent_list_mismatch", actual=observed)
        if path.read_bytes() != before:
            raise Failure("reading_rewrote_seeded_recent_settings")
        phase("deduplicate")
        observed = json.loads((root / "urls.json").read_text())["urls"]
        if observed != [seeded[0], *seeded[2:14]]:
            raise Failure("restored_duplicate_removal", actual=observed)
        phase("menu")


if __name__ == "__main__":
    run("recent_files", main)
