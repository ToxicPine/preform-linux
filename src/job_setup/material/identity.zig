//! Owning material-name/version pair carried through printer changes.
const std = @import("std");
const qt = @import("libqt6zig");
const allocator = std.heap.c_allocator;
const Type = qt.qmetatype_enums.Type;

pub const Identity = struct {
    code: qt.QVariant,
    name: ?qt.QVariant = null,

    /// A code-only request can be resolved exactly. A named request additionally
    /// supports native remembered-version fallback when that code is unavailable.
    pub fn parse(value: qt.QVariant) !Identity {
        if (std.mem.eql(u8, value.typeName(), "QJSValue")) {
            const native = (qt.QJSValue{ .ptr = @ptrCast(value.data().?) }).toVariant();
            defer native.delete();
            return parseNative(native);
        }
        return parseNative(value);
    }
    fn parseNative(value: qt.QVariant) !Identity {
        if (value.typeId() == Type.QString) return .{ .code = qt.QVariant.new3(value) };
        if (value.typeId() != Type.QVariantMap) return error.InvalidMaterialSelectionIdentity;
        var fields = value.toMap(allocator);
        defer {
            for (fields.keys()) |key| allocator.free(key);
            for (fields.values()) |field| field.delete();
            fields.deinit(allocator);
        }
        if (fields.count() != 2) return error.InvalidMaterialSelectionIdentity;
        const code = fields.get("versionedMaterialCode") orelse return error.InvalidMaterialSelectionIdentity;
        const name = fields.get("materialName") orelse return error.InvalidMaterialSelectionIdentity;
        if (code.typeId() != Type.QString or name.typeId() != Type.QString) return error.InvalidMaterialSelectionIdentity;
        const text = name.toString(allocator);
        defer allocator.free(text);
        if (text.len == 0) return error.InvalidMaterialSelectionIdentity;
        return .{ .code = qt.QVariant.new3(code), .name = qt.QVariant.new3(name) };
    }
    pub fn deinit(self: Identity) void {
        self.code.delete();
        if (self.name) |name| name.delete();
    }
};
