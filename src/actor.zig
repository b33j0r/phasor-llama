const std = @import("std");
const root = @import("root.zig");
const Channel = root.Channel;

pub fn Actor(comptime _: type) type {
    return struct {};
}
