"""Verify native preset registry persistence and reference loading across processes."""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

from tests.support import Failure, Parser, checked
from tests.support import run as run_case


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--vendor-library", type=Path, required=True)
    parser.add_argument("--runner", type=Path)
    args = parser.parse_args()
    command = [str(args.binary.resolve())]
    if args.runner is not None:
        command.insert(0, str(args.runner.resolve()))
    command += [
        "--resources",
        str(args.resources.resolve()),
        "--vendor-library",
        str(args.vendor_library.resolve()),
        "--qml",
        Path(__file__).with_name("main.qml").resolve().as_uri(),
    ]

    def run(profile: Path, phase: str) -> None:
        environment = os.environ.copy()
        environment.update(
            XDG_DATA_HOME=str(profile / "data"),
            XDG_CONFIG_HOME=str(profile / "config"),
            XDG_CACHE_HOME=str(profile / "cache"),
            PREFORM_CRASH_DSN="",
        )
        environment.setdefault("QT_QPA_PLATFORM", "offscreen")
        completed = subprocess.run(
            [*command, "--registry-phase", phase],
            env=environment,
            capture_output=True,
            text=True,
            timeout=120,
            check=False,
        )
        checked(completed, "presets-" + phase)

    with tempfile.TemporaryDirectory(prefix="preform-presets-") as directory:
        root = Path(directory)
        profile = root / "profile"
        run(profile, "draft")
        if list(profile.rglob("presets.json")):
            raise Failure("draft_wrote_store")
        run(profile, "save")
        stores = list(profile.rglob("presets.json"))
        if len(stores) != 1:
            raise Failure("preset_store_count", stores=[str(path) for path in stores])
        store = stores[0]
        saved = json.loads(store.read_text())
        if saved["version"] != 1 or len(saved["Custom"]) != 1:
            raise Failure("stored_document_shape")
        record = saved["Custom"][0]
        if record["name"] != "Updated custom preset":
            raise Failure("replacement_name_not_persisted")
        settings = store.parent / "réglages"
        settings.mkdir()
        for field, name in [
            ("GlobalSettings", "global.json"),
            ("ModelSettings", "模型.json"),
        ]:
            (settings / name).write_text(json.dumps(record[field], ensure_ascii=False))
            record[field] = f"réglages/{name}"
        store.write_text(json.dumps(saved, ensure_ascii=False))
        before = store.read_bytes()
        run(profile, "references")
        if store.read_bytes() != before:
            raise Failure("reference_load_rewrote_store")
        run(profile, "delete")
        if json.loads(store.read_text())["Custom"]:
            raise Failure("deletion_not_persisted")
        run(profile, "empty")
        blocked = root / "blocked"
        blocked_store = blocked / store.relative_to(profile)
        blocked_store.mkdir(parents=True)
        run(blocked, "blocked")
        if not blocked_store.is_dir():
            raise Failure("blocked_store_replaced")
        corrupt = root / "corrupt"
        corrupt_store = corrupt / store.relative_to(profile)
        corrupt_store.parent.mkdir(parents=True)
        original = b'{"version":1,"Custom":[broken'
        corrupt_store.write_bytes(original)
        run(corrupt, "corrupt")
        if corrupt_store.read_bytes() != original:
            raise Failure("corrupt_store_modified")


if __name__ == "__main__":
    run_case("preset_registry", main)
