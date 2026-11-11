"""Verify desktop settings defaults, notifications, persistence, and invalid data."""

import configparser
import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run
from tests.support.meta_contract import check_contract


class Settings(configparser.ConfigParser):
    def optionxform(self, optionstr: str) -> str:
        return optionstr


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--fixture-root", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    args = parser.parse_args()
    command = [
        str(args.binary.resolve()),
        "--qml",
        Path(__file__).with_name("main.qml").as_uri(),
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
    ]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    with tempfile.TemporaryDirectory(prefix="preform-ui-preferences-") as directory:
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

        def execute(mode: str) -> None:
            checked(
                subprocess.run(
                    [
                        *command,
                        "--mode",
                        mode,
                        "--contract",
                        (root / "contract.json").as_uri(),
                    ],
                    env=environment,
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=120,
                ),
                "ui_preferences_" + mode,
                silent_stderr=True,
            )

        execute("write")
        expected = json.loads(
            args.resources.with_name("desktop-contracts.json").read_text()
        )["classes"]["PreForm::UI::UiPreferencesRegistry"]
        actual = json.loads((root / "contract.json").read_text())
        check_contract(expected, actual)
        if (
            actual["class_info"] != expected["class_info"]
            or actual["enums"] != expected["enums"]
        ):
            raise Failure(
                "qt_enum_declarations_mismatch",
                expected_class_info=expected["class_info"],
                actual_class_info=actual["class_info"],
                expected_enums=expected["enums"],
                actual_enums=actual["enums"],
            )
        if (
            not actual["enum_types_resolved"]
            or actual["enum_value"] != 1
            or actual["enum_key"] != "Medium"
        ):
            raise Failure(
                "qt_typed_enum_resolution_failed",
                resolved=actual["enum_types_resolved"],
                value=actual["enum_value"],
                key=actual["enum_key"],
            )
        execute("read")
        configurations = list((root / "config").rglob("Morpfer.conf"))
        if len(configurations) != 1:
            raise Failure("settings_file_count", count=len(configurations))
        path = configurations[0]
        settings = Settings()
        try:
            settings.read(path)
        except configparser.Error as error:
            raise Failure("settings_parse_failed", type=type(error).__name__) from None
        section = settings["UiPreferencesRegistry"]
        if section["dynamicDetailLevel"] != "High":
            raise Failure("enum_storage_format")
        if "loginScreenDismissedUntil" not in section:
            raise Failure("login_dismissal_missing")
        section["embeddedServerPort"] = "invalid"
        section["dynamicDetailLevel"] = "Unrecognized"
        section["chordalToleranceUm"] = "nan"
        section["angleToleranceDeg"] = "-1"
        with path.open("w") as stream:
            settings.write(stream)
        execute("invalid")

        def subcase(entry: str, name: str, extra: list[str]) -> None:
            case_root = root / name
            invocation = command.copy()
            invocation[invocation.index("--qml") + 1] = (
                Path(__file__).parent / entry / "main.qml"
            ).as_uri()
            checked(
                subprocess.run(
                    [*invocation, *extra],
                    env=environment
                    | {
                        "XDG_CONFIG_HOME": str(case_root / "config"),
                        "XDG_DATA_HOME": str(case_root / "data"),
                        "XDG_CACHE_HOME": str(case_root / "cache"),
                        "LANGUAGE": "en",
                        "LC_ALL": "C.UTF-8",
                    },
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=180,
                ),
                "ui_preferences_" + name,
                silent_stderr=True,
            )

        language_contract = root / "language-contract.json"
        for code in (
            "en",
            "de",
            "es",
            "fr",
            "it",
            "ja",
            "zh",
            "zh-Hant",
            "zh-Hans",
            "unsupported",
        ):
            name = "language-" + code
            path = root / name / "config" / "Morpfer" / "Morpfer.conf"
            path.parent.mkdir(parents=True)
            path.write_text("[General]\nuserPreferredLanguage=" + code + "\n")
            expected_code = {"zh-Hans": "zh", "unsupported": "en"}.get(code, code)
            options = [
                "--contract",
                language_contract.as_uri(),
                "--expected-language",
                expected_code,
                "--mode",
                "write-language" if code == "en" else "read-language",
            ]
            subcase("language", name, options)
            if code == "en":
                saved = Settings()
                saved.read(path)
                if saved["General"]["userPreferredLanguage"] != "de":
                    raise Failure("language_not_persisted")
                options[options.index("--expected-language") + 1] = "de"
                options[options.index("--mode") + 1] = "read-language"
                subcase("language", name, options)
        check_contract(
            json.loads(args.resources.with_name("desktop-contracts.json").read_text())[
                "classes"
            ]["PreForm::LibPreForm::PreFormLanguageSettings"],
            json.loads(language_contract.read_text()),
        )
        subcase("dialog", "dialog", [])


if __name__ == "__main__":
    run("ui_preferences", main)
