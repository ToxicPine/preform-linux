"""Extract the pinned desktop tour's text, media and presentation specifications."""

from __future__ import annotations

import json
import struct
from pathlib import Path
from typing import NamedTuple

from cli import Parser, run
from macho_contracts import MachoImage


class Spec(NamedTuple):
    title: int
    text: int
    media: int
    target: int
    alignment: int
    arrow: int
    highlight: int
    distance: float


# Constructor 0x1008dbd8c builds sixteen 120-byte page specifications. Target
# records carry arrow/highlight enums and an optional float popup distance.
SPECS = (
    Spec(0x10CA5841B, 0x10CA58428, 0x10CA585BC, 0, 2, 0, 0, -1.0),
    Spec(0x10CA585DF, 0x10CA585F5, 0x10CA586BF, 0x10CA586E2, 0, 2, 2, -1.0),
    Spec(0x10CA586FC, 0x10CA5870C, 0x10CA587E8, 0x10CA58815, 0, 1, 2, -1.0),
    Spec(0x10CA5882B, 0x10CA58831, 0x10CA5885B, 0x10CA5887E, 0, 1, 2, -1.0),
    Spec(0x10CA83FA8, 0x10CA5888C, 0x10CA58973, 0x10CA58997, 0, 1, 2, -1.0),
    Spec(0x10CA8517C, 0x10CA589A6, 0x10CA58ACD, 0x10CA58AF3, 0, 1, 2, -1.0),
    Spec(0x10CA58B04, 0x10CA58B0B, 0x10CA58BD0, 0x10CA58BF4, 0, 1, 2, -1.0),
    Spec(0x10CA58C03, 0x10CA58C0E, 0x10CA58CB2, 0, 2, 0, 0, -1.0),
    Spec(0x10CA58CDA, 0x10CA58CE8, 0x10CA58D54, 0x10CA58D78, 2, 2, 1, -1.0),
    Spec(0x10CA58D88, 0x10CA58D92, 0x10CA58DFE, 0x10CA58E25, 0, 2, 1, 24.0),
    Spec(0x10CA58E3E, 0x10CA58E46, 0x10CA58EFD, 0, 2, 0, 0, -1.0),
    Spec(0x10CA58F23, 0x10CA58F31, 0x10CA59016, 0x10CA5903B, 2, 2, 2, -1.0),
    Spec(0x10CA59057, 0x10CA59065, 0x10CA5910F, 0x10CA5913A, 2, 1, 2, -1.0),
    Spec(0x10CA59147, 0x10CA59155, 0x10CA5922C, 0x10CA59256, 0, 2, 1, -1.0),
    Spec(0x10CA59266, 0x10CA5927B, 0x10CA59385, 0x10CA593AC, 0, 1, 2, -1.0),
    Spec(0x10CA593BE, 0x10CA593D8, 0x10CA595EE, 0, 2, 0, 0, -1.0),
)


def pages(image: MachoImage) -> list[dict[str, str | int | float]]:
    contract = image.metaobject(0x10CD7EE68)
    if contract["class"] != "PreForm::UI::Onboarding::OnboardingStepModel":
        raise ValueError
    # The QObject copy constructor maps the spec's vertical-alignment enum to
    # actual Qt alignment flags and uses -1 for an unspecified popup distance.
    alignments = struct.unpack("<3i", image.read(0x107AF2E08, 12))
    if set(alignments) != {32, 64, 128}:
        raise ValueError

    def text(address: int) -> str:
        if not address:
            return ""
        payload = image.read(address, 4096)
        end = payload.index(b"\0")
        return payload[:end].decode()

    result: list[dict[str, str | int | float]] = []
    for spec in SPECS:
        media = text(spec.media)
        if not media.startswith("qrc:/img/onboarding/") or not media.endswith(
            (".gif", ".png")
        ):
            raise ValueError
        result.append(
            {
                "title": text(spec.title),
                "text": text(spec.text),
                "imageUrl": media if media.endswith(".png") else "",
                "videoUrl": media if media.endswith(".gif") else "",
                "vAlign": alignments[spec.alignment],
                "arrowDirection": spec.arrow,
                "targetItemName": text(spec.target),
                "targetHighlight": spec.highlight,
                "targetPopupDistance": spec.distance,
            }
        )
    return result


def main() -> None:
    parser = Parser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    data = pages(MachoImage(args.binary))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    run(main)
