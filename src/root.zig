const core = @import("core/root.zig");

pub const config = core.config;
pub const vulkan = core.vulkan;

pub const Device = core.Device;
pub const Instance = core.Instance;
pub const PhysicalDevice = core.PhysicalDevice;

pub const StructStorage = core.storage.Struct;
pub const TrackingStorage = core.storage.Tracking;
