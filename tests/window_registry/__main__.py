"""Verify window settings across application restarts in an isolated profile."""

from __future__ import annotations

import configparser
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked, run


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="preform-window-") as directory:
        environment = os.environ.copy()
        environment["XDG_CONFIG_HOME"] = directory
        command = [
            str(args.binary.resolve()),
            "--resources",
            str(args.resources.resolve()),
            "--qml",
            Path(__file__).with_name("main.qml").resolve().as_uri(),
            "--test-phase",
        ]
        for phase in ["seed", "restore", "clamp"]:
            if phase == "clamp":
                profiles = list(Path(directory).rglob("*.conf"))
                if len(profiles) != 1:
                    raise Failure("settings_profile_count", count=len(profiles))
                settings = configparser.ConfigParser()
                settings.read(profiles[0])
                for key in ["x", "y", "width", "height"]:
                    settings["MainWindow"][key] = "100000"
                with profiles[0].open("w") as stream:
                    settings.write(stream)
            result = subprocess.run(
                [*command, phase],
                env=environment,
                check=False,
                capture_output=True,
                text=True,
                timeout=20,
            )
            checked(result, "window-" + phase)


if __name__ == "__main__":
    run("window_registry", main)
