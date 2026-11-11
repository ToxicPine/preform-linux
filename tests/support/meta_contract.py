"""Compare Qt reflection with contracts recovered from the pinned desktop binary."""

from collections.abc import Mapping
from typing import Any

from tests.support import Failure


def check_contract(
    expected: dict[str, Any],
    actual: dict[str, Any],
    *,
    superclass: str = "QObject",
    type_aliases: Mapping[str, str] | None = None,
) -> None:
    aliases = type_aliases or {}
    if actual["class"] != expected["class"] or actual["super"] != superclass:
        raise Failure(
            "qt_class_mismatch",
            expected=expected["class"],
            actual=actual["class"],
            superclass=actual["super"],
        )
    if len(actual["properties"]) != len(expected["properties"]):
        raise Failure("qt_property_count_mismatch")
    for original, observed in zip(
        expected["properties"], actual["properties"], strict=True
    ):
        for key in ("name", "flags", "notify"):
            expected_value = original[key]
            if key == "notify" and expected_value == 0xFFFFFFFF:
                expected_value = -1
            if expected_value != observed[key]:
                raise Failure(
                    "qt_property_mismatch",
                    property=original["name"],
                    field=key,
                    expected=original[key],
                    actual=observed[key],
                )
        key = "type_id" if isinstance(original["type"], int) else "type"
        expected_type = original["type"]
        # MOC stores local enum names; Qt reflection resolves their registered
        # metatype to the owning class's fully qualified name.
        if expected_type in {item["name"] for item in expected["enums"]}:
            scoped = expected["class"] + "::" + expected_type
            if observed[key] == scoped:
                expected_type = scoped
        if isinstance(expected_type, str):
            expected_type = aliases.get(expected_type, expected_type)
        observed_type = observed[key]
        if isinstance(observed_type, str):
            observed_type = aliases.get(observed_type, observed_type)
        if expected_type != observed_type:
            raise Failure(
                "qt_property_type_mismatch",
                property=original["name"],
                expected=original["type"],
                actual=observed[key],
            )
    builtins = {
        43: "void",
        10: "QString",
        11: "QStringList",
        12: "QByteArray",
        1: "bool",
        2: "int",
        6: "double",
        39: "QObject*",
        38: "float",
    }
    methods = [
        {
            "name": item["name"],
            "flags": item["flags"],
            "types": [
                builtins[value] if isinstance(value, int) else aliases.get(value, value)
                for value in item["types"]
            ],
        }
        for item in expected["methods"]
        if item["flags"] & 3 or item["flags"] & 12 == 4
    ]
    observed_methods = [
        item | {"types": [aliases.get(value, value) for value in item["types"]]}
        for item in actual["methods"]
    ]
    if observed_methods != methods:
        raise Failure("qt_methods_mismatch", expected=methods, actual=actual["methods"])
