"""Verify launcher argument boundaries, diagnostics, exit status and relaunch."""

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NoReturn


def fail(code: str) -> NoReturn:
    json.dump(
        {"event": "test_failure", "case": "appimage_launcher", "code": code}, sys.stderr
    )
    sys.stderr.write("\n")
    raise SystemExit(1)


def require(condition: bool, code: str) -> None:
    if not condition:
        fail(code)


class Parser(argparse.ArgumentParser):
    def error(self, message: str) -> NoReturn:
        fail("invalid_arguments")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("launcher", type=Path)
    parser.add_argument("--shell", required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="appimage launcher ") as directory:
        root = Path(directory)
        capture = root / "arguments.json"
        bubblewrap = root / "bwrap"
        bubblewrap.write_text(
            f"#!{sys.executable}\n"
            "import json, os, sys\n"
            "from pathlib import Path\n"
            "Path(os.environ['CAPTURE']).write_text(json.dumps(sys.argv[1:]))\n"
            "sys.exit(int(os.environ['CHILD_STATUS']))\n"
        )
        bubblewrap.chmod(0o755)
        relaunched = root / "relaunched.json"
        image = root / "image"
        image.write_text(
            f"#!{sys.executable}\n"
            "import json, os, sys\n"
            "from pathlib import Path\n"
            "Path(os.environ['RELAUNCHED']).write_text(json.dumps(sys.argv[1:]))\n"
            "sys.exit(int(os.environ['IMAGE_STATUS']))\n"
        )
        image.chmod(0o755)
        arguments = ["", "two words", "a\nb", "'\"$()\\*;", "日本語"]
        environment = os.environ | {
            "APPDIR": directory,
            "CAPTURE": str(capture),
            "RELAUNCHED": str(relaunched),
            "IMAGE_STATUS": "41",
            # The launcher alone decides whether its sandbox may ask for a restart.
            "MORPFER_RELAUNCH_STATUS": "1",
        }
        environment.pop("APPIMAGE", None)
        for status, packaged in (
            (0, False),
            (73, False),
            (75, False),
            (0, True),
            (75, True),
        ):
            result = subprocess.run(
                [args.shell, str(args.launcher), *arguments],
                env=environment
                | {"CHILD_STATUS": str(status)}
                | ({"APPIMAGE": str(image)} if packaged else {}),
                capture_output=True,
                check=False,
            )
            restarts = packaged and status == 75
            require(
                result.returncode == (41 if restarts else status),
                "child_status_mismatch",
            )
            require(not result.stdout and not result.stderr, "unexpected_output")
            require(relaunched.exists() == restarts, "relaunch_mismatch")
            if restarts:
                require(
                    json.loads(relaunched.read_text()) == arguments,
                    "relaunch_arguments_changed",
                )
                relaunched.unlink()
            actual = json.loads(capture.read_text())
            separator = actual.index("--")
            require(
                actual[separator + 1 :] == [str(root / "entrypoint"), *arguments],
                "argument_boundaries_changed",
            )
            require(
                actual[:6]
                == [
                    "--die-with-parent",
                    "--proc",
                    "/proc",
                    "--dev-bind",
                    "/dev",
                    "/dev",
                ],
                "process_or_device_mount_mismatch",
            )
            protocol = (
                ["--setenv", "MORPFER_RELAUNCH_STATUS", "75"]
                if packaged
                else ["--unsetenv", "MORPFER_RELAUNCH_STATUS"]
            )
            mounts_start = 6 + len(protocol)
            require(actual[6:mounts_start] == protocol, "relaunch_protocol_mismatch")
            host_store = Path("/nix/store").is_dir()
            store_arguments = (
                [
                    "--overlay-src",
                    "/nix/store",
                    "--overlay-src",
                    str(root / "nix/store"),
                    "--ro-overlay",
                    "/nix/store",
                ]
                if host_store
                else ["--ro-bind", str(root / "nix/store"), "/nix/store"]
            )
            store_start = separator - len(store_arguments)
            require(
                actual[store_start:separator] == store_arguments,
                "private_store_mount_mismatch",
            )
            mounts = actual[mounts_start:store_start]
            require(len(mounts) % 3 == 0, "invalid_host_mount_arguments")
            require(
                not host_store
                or ["--bind-try", "/nix", "/nix"]
                in [mounts[index : index + 3] for index in range(0, len(mounts), 3)],
                "host_nix_profiles_hidden",
            )
            for index in range(0, len(mounts), 3):
                option, source, destination = mounts[index : index + 3]
                require(
                    option == "--bind-try"
                    and source == destination
                    and source not in ("/dev", "/proc")
                    and (source != "/nix" or host_store),
                    "host_mount_mismatch",
                )
        for appdir in (None, ""):
            environment = os.environ.copy()
            environment.pop("APPDIR", None)
            if appdir is not None:
                environment["APPDIR"] = appdir
            result = subprocess.run(
                [args.shell, str(args.launcher)],
                env=environment,
                capture_output=True,
                check=False,
            )
            require(result.returncode == 1, "missing_appdir_status")
            require(not result.stdout, "unexpected_stdout")
            require(
                json.loads(result.stderr)
                == {"event": "appimage_error", "code": "appdir_missing"},
                "missing_appdir_diagnostic",
            )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        fail(type(error).__name__)
