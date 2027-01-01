const core = @import("core/root.zig");

pub const config = core.config;
pub const vulkan = core.vulkan;
pub const affinity = core.affinity;

pub const Device = core.Device;
pub const Instance = core.Instance;
pub const PhysicalDevice = core.PhysicalDevice;

pub const Pool = core.pool.Pool;
pub const PoolOptions = core.pool.PoolOptions;
pub const StructStorage = core.storage.Struct;
pub const TrackingStorage = core.storage.Tracking;

pub const DedicatedAllocator = @import("DedicatedAllocator.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
