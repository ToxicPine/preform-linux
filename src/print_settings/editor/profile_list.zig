//! The original typed profile sequence, retaining the SDK's real element type.
const Sequence = @import("../../qt/object_list.zig").List("PreForm::PrintSettings::QmlPrintSetting");
pub const name = Sequence.name;
pub const register = Sequence.register;
pub const fromObjects = Sequence.fromObjects;
