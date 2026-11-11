#pragma once
// Host-only stand-in for the generated SDK registry: the validator is
// exercised through injected functions, never through these offsets.
#include <cstddef>
namespace preform::offsets {
inline constexpr std::size_t create_json_validator = 0;
inline constexpr std::size_t destroy_json_validator = 0;
inline constexpr std::size_t json_from_variant_map = 0;
inline constexpr std::size_t destroy_json_value = 0;
inline constexpr std::size_t validate_json = 0;
} // namespace preform::offsets
