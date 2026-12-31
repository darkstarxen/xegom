const root = @This();
const std = @import("std");
const core = @import("core/root.zig");

const vk = core.vulkan;

const assert = std.debug.assert;

const Pool = core.pool.Struct(struct { size: vk.DeviceSize, handle: vk.DeviceMemory }, .{ .bits = 6 });
const MemoryPool = struct {
    const Self = @This();

    raw: Pool,
    property: vk.MemoryPropertyFlags,

    pub fn init(pool: *Self, property: vk.MemoryPropertyFlags) void {
        pool.raw = .empty;
        pool.property = property;
    }
};

pub const Indexer = packed struct(u37) { type_index: u5, index: Pool.Indexer };
pub const Dispatch = vk.DeviceWrapperWithCustomDispatch(struct {
    vkMapMemory: ?vk.PfnMapMemory = null,
    vkFreeMemory: ?vk.PfnFreeMemory = null,
    vkUnmapMemory: ?vk.PfnUnmapMemory = null,
    vkAllocateMemory: ?vk.PfnAllocateMemory = null,
    vkBindImageMemory: ?vk.PfnBindImageMemory = null,
    vkBindBufferMemory: ?vk.PfnBindBufferMemory = null,
});

device: vk.Device,
dispatch: Dispatch,
pools: []MemoryPool,
allocator: std.mem.Allocator,

pub fn init(device: core.Device, allocator: std.mem.Allocator) !root {
    const memory_propeties = device.physical_device.getMemoryProperties();
    const pools = try allocator.alloc(MemoryPool, memory_propeties.memory_type_count);

    for (pools, 0..) |*pool, index| {
        pool.init(memory_propeties.memory_types[index].property_flags);
    }

    return .{
        .pools = pools,
        .allocator = allocator,
        .device = device.handle,
        .dispatch = device.getWrapper(Dispatch.Dispatch),
    };
}

pub fn deinit(allocator: root) void {
    defer allocator.allocator.free(allocator.pools);
    for (allocator.pools) |*pool| pool.raw.deinit(allocator.allocator);
}

pub fn alloc(allocator: root, size: vk.DeviceSize, bits: u32, usage: vk.MemoryPropertyFlags) !Indexer {
    const type_index, const pool = for (allocator.pools, 0..) |*pool, i| {
        const index: u5 = @intCast(i);
        if ((bits & (@as(u32, 1) << index)) == 0) continue;
        if (pool.property.contains(usage)) break .{ index, &pool.raw };
    } else return error.MemoryTypeNotFound;

    const handle = try allocator.dispatch.allocateMemory(allocator.device, &.{
        .allocation_size = size,
        .memory_type_index = type_index,
    }, null);
    errdefer allocator.dispatch.freeMemory(allocator.device, handle, null);

    return .{
        .type_index = type_index,
        .index = try pool.append(allocator.allocator, .{ .size = size, .handle = handle }),
    };
}

pub fn free(allocator: root, indexer: Indexer) void {
    assert(indexer.type_index < allocator.pools.len);

    const pool = &allocator.pools[indexer.type_index].raw;
    defer pool.remove(indexer.index);

    const handle = pool.items(.handle, indexer.index)[indexer.index.index];
    allocator.dispatch.freeMemory(allocator.device, handle, null);
}

pub fn getSize(allocator: root, indexer: Indexer) vk.DeviceSize {
    assert(indexer.type_index < allocator.pools.len);

    const pool = &allocator.pools[indexer.type_index].raw;
    return pool.items(.size, indexer.index)[indexer.index.index];
}

pub fn getProperty(allocator: root, indexer: Indexer) vk.MemoryPropertyFlags {
    assert(indexer.type_index < allocator.pools.len);
    return allocator.pools[indexer.type_index].property;
}

pub fn map(allocator: root, indexer: Indexer) ![]u8 {
    assert(indexer.type_index < allocator.pools.len);

    const pool = &allocator.pools[indexer.type_index].raw;
    const memory = pool.get(indexer.index);
    const ptr: [*]u8 = if (try allocator.dispatch.mapMemory(
        allocator.device,
        memory.handle,
        0,
        memory.size,
        .{},
    )) |ptr|
        @ptrCast(@alignCast(ptr))
    else
        return error.MapFailed;

    return ptr[0..memory.size];
}

pub fn unmap(allocator: root, indexer: Indexer) void {
    assert(indexer.type_index < allocator.pools.len);

    const pool = &allocator.pools[indexer.type_index].raw;
    const handle = pool.items(.handle, indexer.index)[indexer.index.index];
    allocator.dispatch.unmapMemory(allocator.device, handle);
}

pub fn bind(allocator: root, indexer: Indexer, offset: vk.DeviceSize, resource: anytype) !void {
    assert(indexer.type_index < allocator.pools.len);

    const pool = &allocator.pools[indexer.type_index].raw;
    const handle = pool.items(.handle, indexer.index)[indexer.index.index];
    return switch (@TypeOf(resource)) {
        vk.Image => allocator.dispatch.bindImageMemory(
            allocator.device,
            resource,
            handle,
            offset,
        ),
        vk.Buffer => allocator.dispatch.bindBufferMemory(
            allocator.device,
            resource,
            handle,
            offset,
        ),
        else => unreachable,
    };
}
