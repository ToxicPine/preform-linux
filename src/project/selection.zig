//! Original per-volume selection anchor and replacement of the last Shift range.
const std = @import("std");
pub const Id = @import("rows.zig").Id;
pub const Set = std.AutoArrayHashMapUnmanaged(Id, void);
const allocator = std.heap.c_allocator;

pub const State = struct {
    anchor: ?Id = null,
    previous: Set = .{},

    pub fn deinit(self: *State) void {
        self.previous.deinit(allocator);
    }
    pub fn select(self: *State, id: Id) !Set {
        var result: Set = .{};
        errdefer result.deinit(allocator);
        try result.put(allocator, id, {});
        self.anchor = id;
        self.previous.clearRetainingCapacity();
        return result;
    }
    pub fn toggle(self: *State, id: Id, selected: *const Set) !Set {
        var result = try selected.clone(allocator);
        errdefer result.deinit(allocator);
        if (!result.swapRemove(id)) {
            try result.put(allocator, id, {});
            self.anchor = id;
            self.previous.clearRetainingCapacity();
        }
        return result;
    }
    pub fn until(self: *State, root: anytype, target: @TypeOf(root), selected: *const Set) !?Set {
        const anchor = find(root, self.anchor orelse return null) orelse return null;
        var range: Set = .{};
        defer range.deinit(allocator);
        // The pinned desktop groups an immediate child with its parent for
        // volume-level ranges, then trims the two boundary groups separately.
        const anchor_group = level(anchor);
        const target_group = level(target);
        const last = position(root, target_group) orelse return null;
        if (position(root, anchor_group)) |first| {
            if (anchor_group != anchor and anchor_group == target_group) {
                const a = position(anchor_group, anchor) orelse return null;
                const b = position(anchor_group, target) orelse return null;
                try appendRange(&range, anchor_group, @min(a, b), @max(a, b));
                try includeGroup(&range, anchor_group);
            } else {
                try appendRange(&range, root, @min(first, last), @max(first, last));
                if (target_group != target) try boundary(&range, target_group, target, first <= last);
                if (anchor_group != anchor) try boundary(&range, anchor_group, anchor, first > last);
            }
        } else try range.put(allocator, target.id, {});
        var result = try selected.clone(allocator);
        errdefer result.deinit(allocator);
        for (self.previous.keys()) |id| _ = result.swapRemove(id);
        for (range.keys()) |id| try result.put(allocator, id, {});
        self.previous.deinit(allocator);
        self.previous = range;
        range = .{};
        return result;
    }
};

fn find(node: anytype, id: Id) ?@TypeOf(node) {
    if (std.mem.eql(u8, &node.id, &id)) return node;
    for (node.children.items) |child| if (find(child, id)) |found| return found;
    return null;
}
fn level(node: anytype) @TypeOf(node) {
    const parent = node.parent orelse return node;
    return if (parent.parent == null) node else parent;
}
fn position(parent: anytype, node: @TypeOf(parent)) ?usize {
    for (parent.children.items, 0..) |child, index| if (std.mem.eql(u8, &child.id, &node.id)) return index;
    return null;
}
fn appendRange(result: *Set, parent: anytype, first: usize, last: usize) !void {
    for (parent.children.items[first .. last + 1]) |child| try result.put(allocator, child.id, {});
}
fn includeGroup(result: *Set, group: anytype) !void {
    if (group.children.items.len == 0) return;
    for (group.children.items) |child| if (!result.contains(child.id)) return;
    try result.put(allocator, group.id, {});
}
fn boundary(result: *Set, group: anytype, node: @TypeOf(group), prefix: bool) !void {
    _ = result.swapRemove(group.id);
    const index = position(group, node) orelse return;
    try appendRange(result, group, if (prefix) 0 else index, if (prefix) index else group.children.items.len - 1);
    try includeGroup(result, group);
}
