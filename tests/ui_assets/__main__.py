"""Reject missing or ambiguous inline assets when updating the desktop input."""

from tests.support import Failure, run
from tools.extract_ui_assets import droplet_template

SVG = (
    b"<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' "
    b"viewBox='0 0 16 16'><g fill='none'><path fill='%1' d='M0 0h1v1z'/>"
    b"<path fill='#000' d='M1 1h1v1z'/></g></svg>"
)


def main() -> None:
    # Inlining can repeat identical literals. Distinct templates require review.
    if droplet_template(b"prefix\0" + SVG + b"\0other\0" + SVG + b"\0") != SVG:
        raise Failure("inline_asset_changed")
    for label, blob in (
        ("absent", b""),
        ("different_viewbox", SVG.replace(b"0 0 16 16", b"0 0 24 24") + b"\0"),
        ("ambiguous", SVG + b"\0" + SVG.replace(b"M0 0", b"M2 2") + b"\0"),
    ):
        try:
            droplet_template(blob)
        except ValueError:
            continue
        raise Failure("inline_asset_not_rejected", case=label)


if __name__ == "__main__":
    run("ui_assets", main)
