const std = @import("std");

threadlocal var current: ?u32 = null;

pub fn get() u32 {
    return if (current) |affinity| affinity else affinity: {
        const tid = std.Thread.getCurrentId();
        const raw: u64 = switch (@typeInfo(std.Thread.Id)) {
            .int => @intCast(tid),
            .pointer => @intFromPtr(tid),
            else => @intFromPtr(&current),
        };

        current = @truncate(std.hash.Wyhash.hash(0, std.mem.asBytes(&raw)));

        break :affinity current.?;
    };
}

test {
    const affinity = get();
    try std.testing.expect(current != null);
    try std.testing.expect(affinity == current.?);
}
