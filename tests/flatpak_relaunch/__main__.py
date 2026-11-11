"""Verify the Flatpak launcher's restart request against an isolated real session bus."""

from __future__ import annotations

import asyncio
import json
import os
import subprocess
from pathlib import Path

from dbus_next import Message, MessageType
from dbus_next.aio import MessageBus

from tests.support import Failure, Parser, checked, run

# The package wrapper's own arguments come first and are not the user's.
PACKAGED = ["--resources", "packaged.rcc", "--vendor-library", "packaged.so"]
STARTED_WITH = [
    "first.form",
    "--",
    "part with spaces.form",
    "λ.form",
    "--resources",
    "operand.form",
]


async def launch(
    command: list[str], address: str, step: str, expected_exit: int
) -> str:
    child = await asyncio.create_subprocess_exec(
        *command,
        env=os.environ | {"DBUS_SESSION_BUS_ADDRESS": address},
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
    )
    try:
        stdout, stderr = await asyncio.wait_for(child.communicate(), 45)
    except BaseException:
        if child.returncode is None:
            child.kill()
            await child.wait()
        raise
    return checked(
        subprocess.CompletedProcess(
            command, child.returncode or 0, stdout.decode(), stderr.decode()
        ),
        step,
        expected_exit=expected_exit,
        silent_stderr=expected_exit == 0,
    )


async def verify(binary: Path, runner: Path | None, address: str) -> None:
    bus = await MessageBus(bus_address=address).connect()
    await bus.request_name("org.freedesktop.portal.Flatpak")
    expected_argv = [
        os.fsencode(argument) + b"\0"
        for argument in ["/app/bin/preform-linux", *STARTED_WITH]
    ]
    observed: list[Message] = []
    response = "ok"

    def handle(message: Message) -> Message | None:
        if message.message_type != MessageType.METHOD_CALL or message.member != "Spawn":
            return None
        observed.append(message)
        if response == "FlatpakRestartRejected":
            return Message.new_error(
                message, "org.freedesktop.DBus.Error.AccessDenied", ""
            )
        if response == "invalid_type":
            return Message.new_method_return(message, "s", ["invalid"])
        return Message.new_method_return(
            message, "u", [0 if response == "FlatpakRestartInvalidReply" else 42]
        )

    bus.add_message_handler(handle)
    program = [str(binary.resolve())]
    if runner is not None:
        program.insert(0, str(runner.resolve()))
    try:
        for response in (
            "ok",
            "FlatpakRestartRejected",
            "FlatpakRestartInvalidReply",
            "invalid_type",
        ):
            diagnostic = await launch(
                [*program, *PACKAGED, "--restart-in-new-sandbox", *STARTED_WITH],
                address,
                response,
                0 if response == "ok" else 1,
            )
            expected = (
                "FlatpakRestartInvalidReply" if response == "invalid_type" else response
            )
            if response != "ok" and json.loads(diagnostic) != {
                "event": "flatpak_restart_failed",
                "code": expected,
            }:
                raise Failure("restart_diagnostic_mismatch", mode=response)
            if not observed:
                raise Failure("spawn_not_requested", mode=response)
            message = observed.pop()
            if (
                observed
                or message.path != "/org/freedesktop/portal/Flatpak"
                or message.interface != "org.freedesktop.portal.Flatpak"
                or message.signature != "ayaaya{uh}a{ss}ua{sv}"
                or message.body
                != [os.fsencode(Path.cwd()) + b"\0", expected_argv, {}, {}, 2, {}]
            ):
                raise Failure(
                    "spawn_contract_mismatch",
                    mode=response,
                    path=message.path,
                    interface=message.interface,
                    signature=message.signature,
                    cwd=list(message.body[0]),
                    argv=[list(item) for item in message.body[1]],
                    flags=message.body[4],
                    message_count=len(observed) + 1,
                )
        # Only the launcher's leading option is a request: a desktop start and
        # a file operand of the same name are not.
        for arguments in ([], ["--", "--restart-in-new-sandbox"]):
            diagnostic = await launch(
                [*program, *PACKAGED, *arguments], address, "desktop_start", 2
            )
            if (
                json.loads(diagnostic)
                != {
                    "event": "test_failure",
                    "case": "flatpak_relaunch",
                    "code": "launcher_request_absent",
                }
                or observed
            ):
                raise Failure("desktop_start_requested_restart", arguments=arguments)
    finally:
        bus.disconnect()
        await bus.wait_for_disconnect()
    diagnostic = await launch(
        [*program, "--restart-in-new-sandbox"],
        "unix:path=" + str(Path.cwd() / "absent-session-bus"),
        "session_bus_unavailable",
        1,
    )
    if json.loads(diagnostic) != {
        "event": "flatpak_restart_failed",
        "code": "FlatpakSessionBusUnavailable",
    }:
        raise Failure("session_bus_diagnostic_mismatch")


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    with subprocess.Popen(
        ["dbus-daemon", "--session", "--nofork", "--print-address=1"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    ) as daemon:
        try:
            if daemon.stdout is None:
                raise Failure("session_bus_pipe_missing")
            address = daemon.stdout.readline().strip()
            if not address:
                raise Failure("session_bus_unavailable")
            asyncio.run(verify(args.binary, args.runner, address))
        finally:
            daemon.terminate()
            daemon.wait(timeout=5)


if __name__ == "__main__":
    run("flatpak_relaunch", main)
