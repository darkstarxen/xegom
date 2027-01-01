const std = @import("std");
const glfw = @import("glfw");
const math = @import("math");
const xegom = @import("xegom");
const builtin = @import("builtin");

const Io = std.Io;
const vk = xegom.vulkan;

const Device = xegom.Device;
const Instance = xegom.Instance;
const PhysicalDevice = xegom.PhysicalDevice;
const DedicatedAllocator = xegom.DedicatedAllocator;

const Mat4 = math.Mat4(f32);
const Vec2 = math.Vec2(f32);
const Vec3 = math.Vec3(f32);
const Quat = math.Quaternion(f32);

const Surface = struct {
    const Self = @This();

    const Dispatch = vk.InstanceWrapperWithCustomDispatch(struct {
        vkDestroySurfaceKHR: ?vk.PfnDestroySurfaceKHR = null,
        vkGetPhysicalDeviceSurfaceCapabilitiesKHR: ?vk.PfnGetPhysicalDeviceSurfaceCapabilitiesKHR = null,
    });

    dispatch: Dispatch,
    window: *glfw.Window,
    handle: vk.SurfaceKHR,
    resolution: math.Vec2(i32),

    fn resizeCallback(window: *glfw.Window, width: i32, height: i32) callconv(.c) void {
        const surface = window.getUserPointer(Self) orelse return;
        surface.resolution.set(.x, width);
        surface.resolution.set(.y, height);
    }

    fn charCallback(window: *glfw.Window, codepoint: u32) callconv(.c) void {
        const surface = window.getUserPointer(Self) orelse return;
        _ = surface;

        if ((codepoint == 'q') or (codepoint == 'Q')) {
            window.setShouldClose(true);
            std.log.info("Window destruction requested", .{});
        }
    }

    fn init(instance: Instance, title: [:0]const u8, width: i32, height: i32, resizable: bool) !Self {
        glfw.windowHint(.client_api, .no_api);
        glfw.windowHint(.resizable, resizable);

        const window = try glfw.Window.create(width, height, title, null, null);
        errdefer window.destroy();

        var handle = vk.SurfaceKHR.null;
        try glfw.createWindowSurface(instance.handle, window, null, &handle);

        return .{
            .handle = handle,
            .window = window,
            .resolution = .init(width, height),
            .dispatch = instance.getWrapper(Dispatch.Dispatch),
        };
    }

    fn deinit(surface: Self, instance: Instance) void {
        surface.dispatch.destroySurfaceKHR(instance.handle, surface.handle, null);
        surface.window.destroy();
    }

    fn listen(surface: *Self) void {
        surface.window.setUserPointer(surface);
        _ = surface.window.setCharCallback(charCallback);
        _ = surface.window.setFramebufferSizeCallback(resizeCallback);
    }

    fn getPhysicalDeviceCapabilities(surface: Self, physical_device: PhysicalDevice) !vk.SurfaceCapabilitiesKHR {
        return surface.dispatch.getPhysicalDeviceSurfaceCapabilitiesKHR(physical_device.handle, surface.handle);
    }
};

const Application = struct {
    const Self = @This();

    surface: Surface,
    instance: Instance,

    fn init(title: [:0]const u8, width: i32, height: i32, resizable: bool, allocator: std.mem.Allocator) !Self {
        try glfw.init();
        errdefer glfw.terminate();

        var builder = try Instance.Builder.init(.load(vkGetInstanceProcAddr), allocator);
        defer builder.deinit();

        try builder.addLayer("VK_LAYER_KHRONOS_validation");
        std.debug.assert(builder.setVersion(vk.API_VERSION_1_1));
        std.debug.assert(builder.enable(Instance.Extension.khr_get_physical_device_properties_2));
        for (try glfw.getRequiredInstanceExtensions()) |extension| std.debug.assert(builder.enable(std.mem.span(extension)));

        var instance = try builder.build(.{ .version = 0, .name = title });
        errdefer instance.deinit(null);

        var surface = try Surface.init(instance, title, width, height, resizable);
        errdefer surface.deinit(instance);

        return .{
            .surface = surface,
            .instance = instance,
        };
    }

    fn deinit(application: Self) void {
        application.surface.deinit(application.instance);
        glfw.terminate();

        application.instance.deinit(null);
    }
};

fn lookAt(eye: Vec3, center: Vec3, up: Vec3) Mat4 {
    var f = center.sub(eye).normalize();
    const s = f.cross(up).normalize();
    const u = s.cross(f);

    var r = Mat4.identity;
    r.columns[0] = .from(s.raw);
    r.columns[1] = .from(u.raw);
    r.columns[2] = .from(f.scale(-1).raw);

    r.columns[0].set(.w, -s.dot(eye));
    r.columns[1].set(.w, -u.dot(eye));
    r.columns[2].set(.w, f.dot(eye));

    return r.transpose();
}

fn translation(v: Vec3) Mat4 {
    var r = Mat4.identity;
    r.columns[3] = .from(v.raw);
    r.columns[3].set(.w, 1);

    return r;
}

fn perspective(fovy_rad: f32, aspect: f32, near: f32, far: f32) Mat4 {
    var r = Mat4.splat(0);
    const k = far / (near - far);
    const g = 1.0 / std.math.tan(fovy_rad * 0.5);

    r.columns[0].set(.x, g / aspect);
    r.columns[1].set(.y, -g);
    r.columns[2].set(.z, k);
    r.columns[2].set(.w, -1);
    r.columns[3].set(.z, near * k);

    return r;
}

fn quatToMat4(quat: Quat) Mat4 {
    const x = quat.get(.x);
    const y = quat.get(.y);
    const z = quat.get(.z);
    const w = quat.get(.w);

    const qq = Quat.from(quat.raw.multiply(quat.raw));

    const xx = qq.get(.x);
    const xy = x * y;
    const xz = x * z;
    const xw = x * w;

    const yy = qq.get(.y);
    const yz = y * z;
    const yw = y * w;

    const zz = qq.get(.z);
    const zw = z * w;

    var result = Mat4_.identity();
    result.columns[0][0] = 1 - 2 * (yy + zz);
    result.columns[0][1] = 2 * (xy + zw);
    result.columns[0][2] = 2 * (xz - yw);

    result.columns[1][0] = 2 * (xy - zw);
    result.columns[1][1] = 1 - 2 * (xx + zz);
    result.columns[1][2] = 2 * (yz + xw);

    result.columns[2][0] = 2 * (xz + yw);
    result.columns[2][1] = 2 * (yz - xw);
    result.columns[2][2] = 1 - 2 * (xx + yy);

    return .from(.as(result.columns[0]), .as(result.columns[1]), .as(result.columns[2]), .as(result.columns[3]));
}

fn rotate(mat: Mat4, vec: Vec3, radians: f32) Mat4 {
    var r = Mat4_{
        .columns = .{ mat.columns[0], mat.columns[1], mat.columns[2], mat.columns[3] },
    };
    r = r.rotate_(radians, vec);

    return .from(.as(r.columns[0]), .as(r.columns[1]), .as(r.columns[2]), .as(r.columns[3]));
}

pub const Mat4_ = struct {
    const Self = @This();
    var done = false;

    // 4x4 float matrix stored as 4 Column Vectors for native SIMD operations
    columns: [4]@Vector(4, f32),

    pub fn splat(v: f32) @Vector(4, f32) {
        return @splat(v);
    }

    pub fn lookAt_(eye: Vec3, center: Vec3, up: Vec3) Self {
        const r = lookAt(eye, center, up);

        return .{
            .columns = .{
                r.columns[0].raw.elements,
                r.columns[1].raw.elements,
                r.columns[2].raw.elements,
                r.columns[3].raw.elements,
            },
        };
    }

    pub fn rotate_(self: Self, radians: f32, v: Vec3) Self {
        const a = radians;
        const c = @cos(a);
        const s = @sin(a);

        const axis = v.raw.normalize();
        const temp = axis.scale(1 - c);

        var rotation = Self{ .columns = @splat(@splat(0)) };
        rotation.columns[0][0] = c + temp.elements[0] + axis.elements[0];
        rotation.columns[0][1] = temp.elements[0] * axis.elements[1] + s * axis.elements[2];
        rotation.columns[0][2] = temp.elements[0] * axis.elements[2] - s * axis.elements[1];

        rotation.columns[1][0] = temp.elements[1] * axis.elements[0] - s * axis.elements[2];
        rotation.columns[1][1] = c + temp.elements[1] * axis.elements[1];
        rotation.columns[1][2] = temp.elements[1] * axis.elements[2] + s * axis.elements[0];

        rotation.columns[2][0] = temp.elements[2] * axis.elements[0] + s * axis.elements[1];
        rotation.columns[2][1] = temp.elements[2] * axis.elements[1] - s * axis.elements[0];
        rotation.columns[2][2] = c + temp.elements[2] * axis.elements[2];

        var result = Self{ .columns = @splat(@splat(0)) };
        result.columns[0] = self.columns[0] * splat(rotation.columns[0][0]) + self.columns[1] * splat(rotation.columns[0][1]) + self.columns[2] * splat(rotation.columns[0][2]);

        result.columns[1] = self.columns[0] * splat(rotation.columns[1][0]) + self.columns[1] * splat(rotation.columns[1][1]) + self.columns[2] * splat(rotation.columns[1][2]);

        result.columns[2] = self.columns[0] * splat(rotation.columns[2][0]) + self.columns[1] * splat(rotation.columns[2][1]) + self.columns[2] * splat(rotation.columns[2][2]);

        result.columns[3] = self.columns[3];

        return result;
    }

    /// Create an Identity Matrix
    pub fn identity() Self {
        return .{
            .columns = .{
                .{ 1.0, 0.0, 0.0, 0.0 },
                .{ 0.0, 1.0, 0.0, 0.0 },
                .{ 0.0, 0.0, 1.0, 0.0 },
                .{ 0.0, 0.0, 0.0, 1.0 },
            },
        };
    }

    /// Convert a Quaternion into an OpenGL 4x4 Rotation Matrix
    pub fn fromQuaternion_(q: Quat) Self {
        const r = quatToMat4(q);

        return .{
            .columns = .{
                r.columns[0].raw.elements,
                r.columns[1].raw.elements,
                r.columns[2].raw.elements,
                r.columns[3].raw.elements,
            },
        };
    }

    /// Create an OpenGL Translation Matrix
    pub fn translation_(v: Vec3) Self {
        const r = translation(v);

        return .{
            .columns = .{
                r.columns[0].raw.elements,
                r.columns[1].raw.elements,
                r.columns[2].raw.elements,
                r.columns[3].raw.elements,
            },
        };
    }

    /// Matrix-Matrix Multiplication (A * B) - Combines transformations
    pub fn mul(self: Self, other: Self) Self {
        const a = Mat4.from(.as(self.columns[0]), .as(self.columns[1]), .as(self.columns[2]), .as(self.columns[3]));
        const b = Mat4.from(.as(other.columns[0]), .as(other.columns[1]), .as(other.columns[2]), .as(other.columns[3]));
        const r = a.multiply(b);

        return .{
            .columns = .{
                r.columns[0].raw.elements,
                r.columns[1].raw.elements,
                r.columns[2].raw.elements,
                r.columns[3].raw.elements,
            },
        };
    }

    /// Matrix-Vector Multiplication (Transforms a 4D vertex coordinate)
    pub fn mulVec4(self: Self, v: @Vector(4, f32)) @Vector(4, f32) {
        return @as(@Vector(4, f32), @splat(v[0])) * self.columns[0] +
            @as(@Vector(4, f32), @splat(v[1])) * self.columns[1] +
            @as(@Vector(4, f32), @splat(v[2])) * self.columns[2] +
            @as(@Vector(4, f32), @splat(v[3])) * self.columns[3];
    }

    /// Standard OpenGL Perspective Projection Matrix
    pub fn perspective_(fovy_rad: f32, aspect: f32, near: f32, far: f32) Self {
        const r = perspective(fovy_rad, aspect, near, far);

        return .{
            .columns = .{
                r.columns[0].raw.elements,
                r.columns[1].raw.elements,
                r.columns[2].raw.elements,
                r.columns[3].raw.elements,
            },
        };
    }
};

const Vertex = struct { pos: Vec3, color: Vec3 };
const UniformBufferObject = struct { model: Mat4, view: Mat4, proj: Mat4 };

/// Fixes the bionic libc TLS alignment error, by adding
/// this threadlocal variable it forces the compiler and linker
/// to have the TLS alignment as per the bionic libc requiremnt.
/// The export keyword is used to force the compiler and the linker
/// to keep it instead of throwing it away as dead code.
const __boinic_tls_align__ = extern struct {
    export threadlocal var __padding__: u8 align(@sizeOf(usize) * 8) = 0;

    done: bool = true,
};

comptime {
    _ = if (builtin.target.isBionicLibC()) __boinic_tls_align__{};
}

extern fn vkGetDeviceProcAddr(vk.Device, [*:0]const u8) callconv(vk.vulkan_call_conv) vk.PfnVoidFunction;
extern fn vkGetInstanceProcAddr(?vk.Instance, [*:0]const u8) callconv(vk.vulkan_call_conv) vk.PfnVoidFunction;

pub fn main(init: std.process.Init) !void {
    var application = try Application.init(
        "xcube",
        800,
        600,
        init.minimal.args.vector.len > 1,
        init.gpa,
    );
    defer application.deinit();

    var plugin = try Plugin.init(application.instance, init.gpa);
    defer plugin.deinit();

    application.surface.listen();
    try plugin.run(init.gpa, init.io, &application.surface);
}

const Plugin = struct {
    const Self = @This();

    var device_wrapper: vk.DeviceWrapper = undefined;
    var physical_device_dispatch: PhysicalDevice.Dispatch = undefined;

    device: Device,
    renderer: Renderer,
    dev: vk.DeviceProxy,
    allocator: DedicatedAllocator,

    fn init(instance: Instance, allocator: std.mem.Allocator) !Self {
        const physical_devices = try instance.enumeratePhysicalDevices(allocator);
        defer allocator.free(physical_devices);

        physical_device_dispatch = instance.getWrapper(PhysicalDevice.Dispatch.Dispatch);
        var builder = try Device.Builder.init(
            .from(physical_devices[0], &physical_device_dispatch),
            allocator,
        );
        defer builder.deinit();

        std.debug.assert(builder.enable(Device.Extension.khr_swapchain));
        try builder.addQueueInfo(.{
            .queue_count = 1,
            .queue_family_index = 0,
            .p_queue_priorities = &.{1},
        });

        const device = try builder.build();
        errdefer device.deinit(null);

        var memory_allocator = try DedicatedAllocator.init(device, allocator);
        errdefer memory_allocator.deinit();

        device_wrapper = device.getWrapper(@TypeOf(device_wrapper.dispatch));
        const renderer = try Renderer.init(device, memory_allocator);

        return .{
            .device = device,
            .renderer = renderer,
            .dev = renderer.device,
            .allocator = memory_allocator,
        };
    }

    fn deinit(plugin: Self) void {
        plugin.renderer.deinit(plugin.allocator);
        plugin.allocator.deinit();
        plugin.device.deinit(null);
    }

    fn run(plugin: *Self, allocator: std.mem.Allocator, io: std.Io, surface: *const Surface) !void {
        const IMAGE_FROMAT = vk.Format.b8g8r8a8_unorm;
        const render_pass = try plugin.createRenderPass(IMAGE_FROMAT);
        defer plugin.dev.destroyRenderPass(render_pass, null);

        const descriptor_set_layout = try plugin.createDescriptorSetLayout();
        defer plugin.dev.destroyDescriptorSetLayout(descriptor_set_layout, null);

        const pipeline_layout = try plugin.dev.createPipelineLayout(&vk.PipelineLayoutCreateInfo{
            .set_layout_count = 1,
            .p_set_layouts = &.{descriptor_set_layout},
        }, null);
        defer plugin.dev.destroyPipelineLayout(pipeline_layout, null);

        const command_pool = try plugin.createCommandPool();
        defer plugin.dev.destroyCommandPool(command_pool, null);

        var swapchain = vk.SwapchainKHR.null;
        defer plugin.dev.destroySwapchainKHR(swapchain, null);

        var swapchain_images: []vk.Image = &.{};
        defer allocator.free(swapchain_images);

        var swapchain_image_views: []vk.ImageView = &.{};
        defer allocator.free(swapchain_image_views);
        defer for (swapchain_image_views) |view| plugin.dev.destroyImageView(view, null);

        var swapchain_frame_buffers: []vk.Framebuffer = &.{};
        defer allocator.free(swapchain_frame_buffers);
        defer for (swapchain_frame_buffers) |buffer| plugin.dev.destroyFramebuffer(buffer, null);

        var command_buffers: []vk.CommandBuffer = &.{};
        defer allocator.free(command_buffers);
        defer if (command_buffers.len > 0) plugin.dev.freeCommandBuffers(command_pool, command_buffers);

        var descriptor_pool = vk.DescriptorPool.null;
        defer plugin.dev.destroyDescriptorPool(descriptor_pool, null);

        var descriptor_sets: []vk.DescriptorSet = &.{};
        defer allocator.free(descriptor_sets);
        defer if (descriptor_sets.len > 0) plugin.dev.freeDescriptorSets(descriptor_pool, descriptor_sets) catch {};

        var pipeline = vk.Pipeline.null;
        defer plugin.dev.destroyPipeline(pipeline, null);

        var aspect: f32 = 0;
        var frame_count: f32 = 0;
        var extent = math.Vec2(u32).splat(0);
        var resolution = math.Vec2(i32).splat(0);
        const start = std.Io.Clock.now(.awake, io);
        while (!surface.window.shouldClose()) {
            glfw.pollEvents();

            if (!resolution.compare(.eq, surface.resolution).reduce(.And)) {
                resolution = surface.resolution;
                const capabilities = try surface.getPhysicalDeviceCapabilities(plugin.device.physical_device);

                extent.set(.x, capabilities.current_extent.width);
                extent.set(.y, capabilities.current_extent.height);

                const width: f32 = @floatFromInt(extent.get(.x));
                const height: f32 = @floatFromInt(extent.get(.y));
                aspect = width / height;
                plugin.dev.destroyPipeline(pipeline, null);

                pipeline = try plugin.createPipeline(render_pass, pipeline_layout, capabilities);
                swapchain = try plugin.createSwapchain(surface.handle, swapchain, capabilities, IMAGE_FROMAT);
                plugin.renderer.swapchain = swapchain;

                allocator.free(swapchain_images);
                swapchain_images = try plugin.dev.getSwapchainImagesAllocKHR(swapchain, allocator);

                for (swapchain_image_views) |view| plugin.dev.destroyImageView(view, null);
                swapchain_image_views = try allocator.realloc(swapchain_image_views, swapchain_images.len);

                for (swapchain_image_views, swapchain_images) |*view, image| {
                    const info = vk.ImageViewCreateInfo{
                        .image = image,
                        .view_type = .@"2d",
                        .format = IMAGE_FROMAT,
                        .components = .{
                            .a = .identity,
                            .b = .identity,
                            .g = .identity,
                            .r = .identity,
                        },
                        .subresource_range = .{
                            .aspect_mask = .{
                                .color = true,
                            },
                            .base_mip_level = 0,
                            .level_count = 1,
                            .base_array_layer = 0,
                            .layer_count = 1,
                        },
                    };
                    view.* = try plugin.dev.createImageView(&info, null);
                }

                for (swapchain_frame_buffers) |buffer| plugin.dev.destroyFramebuffer(buffer, null);
                swapchain_frame_buffers = try allocator.realloc(swapchain_frame_buffers, swapchain_image_views.len);

                for (swapchain_frame_buffers, swapchain_image_views) |*buffer, view| {
                    const attachments = [_]vk.ImageView{view};
                    const frmae_buffer_create_info = vk.FramebufferCreateInfo{
                        .layers = 1,
                        .render_pass = render_pass,

                        .p_attachments = &attachments,
                        .attachment_count = @intCast(attachments.len),

                        .width = capabilities.current_extent.width,
                        .height = capabilities.current_extent.height,
                    };
                    buffer.* = try plugin.dev.createFramebuffer(&frmae_buffer_create_info, null);
                }

                if (command_buffers.len > 0) plugin.dev.freeCommandBuffers(command_pool, command_buffers);
                command_buffers = try allocator.realloc(command_buffers, swapchain_frame_buffers.len);
                try plugin.allocateCommandBuffers(command_pool, command_buffers);

                if (descriptor_sets.len > 0) plugin.dev.freeDescriptorSets(descriptor_pool, descriptor_sets) catch {};
                plugin.dev.destroyDescriptorPool(descriptor_pool, null);

                descriptor_pool = try plugin.createDescriptorPool(@intCast(swapchain_images.len));
                descriptor_sets = try allocator.realloc(descriptor_sets, swapchain_images.len);
                try plugin.allocateDescriptorSets(descriptor_pool, descriptor_set_layout, descriptor_sets, allocator);

                for (descriptor_sets) |set| {
                    const buffer_info = [_]vk.DescriptorBufferInfo{
                        .{
                            .offset = 0,
                            .range = @sizeOf(UniformBufferObject),
                            .buffer = plugin.renderer.cube.model.uniform.handle,
                        },
                    };
                    plugin.dev.updateDescriptorSets(&.{
                        .{
                            .descriptor_count = 1,
                            .descriptor_type = .uniform_buffer,
                            .dst_set = set,
                            .dst_array_element = 0,
                            .dst_binding = 0,
                            .p_buffer_info = &buffer_info,
                            .p_image_info = undefined,
                            .p_texel_buffer_view = undefined,
                        },
                    }, null);
                }

                for (command_buffers, swapchain_frame_buffers, descriptor_sets) |buffer, frame, set| {
                    try plugin.dev.resetCommandBuffer(buffer, .{});
                    try plugin.dev.beginCommandBuffer(buffer, &.{});

                    const clear_color = [_]vk.ClearValue{
                        .{
                            .color = .{
                                .float_32 = .{
                                    0, 0, 0, 1,
                                },
                            },
                        },
                    };
                    const render_pass_begin_info = vk.RenderPassBeginInfo{
                        .render_pass = render_pass,
                        .framebuffer = frame,
                        .render_area = .{
                            .offset = .{
                                .x = 0,
                                .y = 0,
                            },
                            .extent = capabilities.current_extent,
                        },
                        .p_clear_values = &clear_color,
                        .clear_value_count = @intCast(clear_color.len),
                    };
                    plugin.dev.cmdBeginRenderPass(buffer, &render_pass_begin_info, .@"inline");
                    plugin.dev.cmdBindPipeline(buffer, .graphics, pipeline);

                    try plugin.renderer.cube.model.load(plugin.dev, buffer);
                    plugin.dev.cmdBindDescriptorSets(buffer, .graphics, pipeline_layout, 0, &.{set}, null);

                    Cube.draw(plugin.dev, buffer);
                    plugin.dev.cmdEndRenderPass(buffer);
                    try plugin.dev.endCommandBuffer(buffer);
                }
            }

            const time = getTime(start, io);
            plugin.renderer.cube.update(time, aspect);
            try plugin.renderer.render(command_buffers);

            frame_count += 1;
            if (frame_count == 1000) {
                surface.window.setShouldClose(true);
                std.debug.print("total time {}s\n", .{time});
            }
            if (time > 0) std.debug.print("frame({}), fps({})", .{ frame_count, frame_count / time });
            if (frame_count != 1000) {
                std.debug.print("\r", .{});
            } else {
                std.debug.print("\n", .{});
            }
        }

        try plugin.dev.deviceWaitIdle();
    }

    fn createSwapchain(self: Self, surface: vk.SurfaceKHR, old: vk.SwapchainKHR, capabilities: vk.SurfaceCapabilitiesKHR, format: vk.Format) !vk.SwapchainKHR {
        defer self.dev.destroySwapchainKHR(old, null);

        const image_count = capabilities.min_image_count + 1;
        return self.dev.createSwapchainKHR(&.{
            .old_swapchain = old,
            .surface = surface,

            .present_mode = .fifo_khr,
            .image_sharing_mode = .exclusive,

            .image_format = format,
            .image_color_space = .srgb_nonlinear_khr,

            .clipped = .true,
            .composite_alpha = .{
                .opaque_khr = true,
            },

            .image_array_layers = 1,
            .image_usage = .{
                .color_attachment = true,
            },

            .image_extent = capabilities.current_extent,
            .pre_transform = capabilities.current_transform,
            .min_image_count = if ((capabilities.max_image_count > 0) and (image_count > capabilities.max_image_count))
                capabilities.max_image_count
            else
                image_count,
        }, null);
    }

    fn createRenderPass(self: Self, format: vk.Format) !vk.RenderPass {
        const color_attachments = [_]vk.AttachmentDescription{
            .{
                .format = format,
                .samples = .{
                    .@"1" = true,
                },
                .load_op = .clear,
                .store_op = .store,
                .stencil_load_op = .dont_care,
                .stencil_store_op = .dont_care,
                .initial_layout = .undefined,
                .final_layout = .present_src_khr,
            },
        };
        const color_attachment_refs = [_]vk.AttachmentReference{
            .{
                .attachment = 0,
                .layout = .color_attachment_optimal,
            },
        };
        const subpasses = [_]vk.SubpassDescription{
            .{
                .pipeline_bind_point = .graphics,
                .p_color_attachments = &color_attachment_refs,
                .color_attachment_count = @intCast(color_attachment_refs.len),
            },
        };

        return self.dev.createRenderPass(&.{
            .p_attachments = &color_attachments,
            .attachment_count = @intCast(color_attachments.len),

            .p_subpasses = &subpasses,
            .subpass_count = @intCast(subpasses.len),
        }, null);
    }

    fn createShaderModule(self: Self, comptime name: []const u8) !vk.ShaderModule {
        const bytes = @embedFile(name);
        return self.dev.createShaderModule(&.{
            .p_code = @ptrCast(@alignCast(bytes)),
            .code_size = bytes.len,
        }, null);
    }

    fn createPipeline(self: Self, render_pass: vk.RenderPass, layout: vk.PipelineLayout, capabilities: vk.SurfaceCapabilitiesKHR) !vk.Pipeline {
        const vertex_shader_module = try self.createShaderModule("vert.spv");
        defer self.dev.destroyShaderModule(vertex_shader_module, null);

        const fragment_shader_module = try self.createShaderModule("frag.spv");
        defer self.dev.destroyShaderModule(fragment_shader_module, null);

        const shader_stages = [_]vk.PipelineShaderStageCreateInfo{
            .{
                .stage = .{
                    .vertex = true,
                },
                .p_name = "main",
                .module = vertex_shader_module,
            },
            .{
                .stage = .{
                    .fragment = true,
                },
                .p_name = "main",
                .module = fragment_shader_module,
            },
        };
        const binding_descriptions = [_]vk.VertexInputBindingDescription{
            .{
                .binding = 0,
                .input_rate = .vertex,
                .stride = @intCast(@sizeOf(Vertex)),
            },
        };
        const attribute_description = [_]vk.VertexInputAttributeDescription{
            .{
                .binding = 0,
                .location = 0,
                .format = .r32g32b32_sfloat,
                .offset = @offsetOf(Vertex, "pos"),
            },
            .{
                .binding = 0,
                .location = 1,
                .format = .r32g32b32_sfloat,
                .offset = @offsetOf(Vertex, "color"),
            },
        };
        const vertex_input = vk.PipelineVertexInputStateCreateInfo{
            .p_vertex_binding_descriptions = &binding_descriptions,
            .vertex_binding_description_count = @intCast(binding_descriptions.len),

            .p_vertex_attribute_descriptions = &attribute_description,
            .vertex_attribute_description_count = @intCast(attribute_description.len),
        };
        const input_assemblie = vk.PipelineInputAssemblyStateCreateInfo{
            .topology = .triangle_list,
            .primitive_restart_enable = .false,
        };
        const viewports = [_]vk.Viewport{
            .{
                .x = 0,
                .y = 0,
                .min_depth = 0,
                .max_depth = 1,
                .width = @floatFromInt(capabilities.current_extent.width),
                .height = @floatFromInt(capabilities.current_extent.height),
            },
        };
        const scissors = [_]vk.Rect2D{
            .{
                .offset = .{
                    .x = 0,
                    .y = 0,
                },
                .extent = capabilities.current_extent,
            },
        };
        const viewport_state = vk.PipelineViewportStateCreateInfo{
            .p_viewports = &viewports,
            .viewport_count = @intCast(viewports.len),

            .p_scissors = &scissors,
            .scissor_count = @intCast(scissors.len),
        };
        const rasterizer = vk.PipelineRasterizationStateCreateInfo{
            .polygon_mode = .fill,
            .line_width = 1,
            .cull_mode = .{
                .back = true,
            },
            .front_face = .counter_clockwise,
            .rasterizer_discard_enable = .false,
            .depth_bias_enable = .false,
            .depth_bias_constant_factor = 0,
            .depth_bias_clamp = 0,
            .depth_bias_slope_factor = 0,
            .depth_clamp_enable = .false,
        };
        const multisampling = vk.PipelineMultisampleStateCreateInfo{
            .rasterization_samples = .{
                .@"1" = true,
            },
            .sample_shading_enable = .false,
            .min_sample_shading = 0,
            .alpha_to_coverage_enable = .false,
            .alpha_to_one_enable = .false,
        };
        const color_blend_attachments = [_]vk.PipelineColorBlendAttachmentState{
            .{
                .color_write_mask = .{
                    .r = true,
                    .b = true,
                    .g = true,
                    .a = true,
                },
                .blend_enable = .false,
                .alpha_blend_op = .add,
                .color_blend_op = .add,
                .dst_alpha_blend_factor = .zero,
                .dst_color_blend_factor = .zero,
                .src_alpha_blend_factor = .zero,
                .src_color_blend_factor = .zero,
            },
        };
        const color_blending = vk.PipelineColorBlendStateCreateInfo{
            .p_attachments = &color_blend_attachments,
            .attachment_count = @intCast(color_blend_attachments.len),

            .blend_constants = .{ 0, 0, 0, 0 },
            .logic_op = .clear,
            .logic_op_enable = .false,
        };

        var pipelines = [_]vk.Pipeline{.null};
        const result = try self.dev.createGraphicsPipelines(.null, &.{
            vk.GraphicsPipelineCreateInfo{
                .render_pass = render_pass,
                .layout = layout,

                .subpass = 0,
                .base_pipeline_index = 0,

                .p_stages = &shader_stages,
                .stage_count = @intCast(shader_stages.len),

                .p_vertex_input_state = &vertex_input,
                .p_input_assembly_state = &input_assemblie,
                .p_viewport_state = &viewport_state,
                .p_rasterization_state = &rasterizer,
                .p_multisample_state = &multisampling,
                .p_color_blend_state = &color_blending,
            },
        }, null, &pipelines);
        if (result != .success) {
            std.log.debug("{}", .{result});

            return error.PipelineCreationFailed;
        }

        return pipelines[0];
    }

    fn createCommandPool(self: Self) !vk.CommandPool {
        return self.dev.createCommandPool(&.{
            .flags = .{
                .reset_command_buffer = true,
            },
            .queue_family_index = 0,
        }, null);
    }

    fn allocateDescriptorSets(self: Self, pool: vk.DescriptorPool, layout: vk.DescriptorSetLayout, sets: []vk.DescriptorSet, allocator: std.mem.Allocator) !void {
        const layouts = try allocator.alloc(vk.DescriptorSetLayout, sets.len);
        defer allocator.free(layouts);

        for (layouts) |*l| {
            l.* = layout;
        }

        return self.dev.allocateDescriptorSets(&vk.DescriptorSetAllocateInfo{
            .descriptor_pool = pool,
            .p_set_layouts = layouts.ptr,
            .descriptor_set_count = @intCast(sets.len),
        }, sets.ptr);
    }

    fn allocateCommandBuffers(self: Self, pool: vk.CommandPool, buffers: []vk.CommandBuffer) !void {
        return self.dev.allocateCommandBuffers(&.{
            .command_pool = pool,
            .level = .primary,
            .command_buffer_count = @intCast(buffers.len),
        }, buffers.ptr);
    }

    fn createDescriptorSetLayout(self: Self) !vk.DescriptorSetLayout {
        const bindings = [_]vk.DescriptorSetLayoutBinding{
            .{
                .binding = 0,
                .descriptor_type = .uniform_buffer,
                .descriptor_count = 1,
                .stage_flags = .{
                    .vertex = true,
                },
            },
        };
        return self.dev.createDescriptorSetLayout(&vk.DescriptorSetLayoutCreateInfo{
            .p_bindings = &bindings,
            .binding_count = @intCast(bindings.len),
        }, null);
    }

    fn createDescriptorPool(self: Self, count: u32) !vk.DescriptorPool {
        const pool_sizes = [_]vk.DescriptorPoolSize{
            .{
                .type = .uniform_buffer,
                .descriptor_count = count,
            },
        };

        return self.dev.createDescriptorPool(&vk.DescriptorPoolCreateInfo{
            .max_sets = count,

            .p_pool_sizes = &pool_sizes,
            .pool_size_count = @intCast(pool_sizes.len),
            .flags = .{
                .free_descriptor_set = true,
            },
        }, null);
    }
};

fn getTime(start: Io.Timestamp, io: Io) f32 {
    const ns_per_s: f32 = @floatFromInt(std.time.ns_per_s);
    const ns: f32 = @floatFromInt(start.untilNow(io, .awake).toNanoseconds());
    return (ns / ns_per_s);
}

const Buffer = struct {
    const Self = @This();

    ptr: []u8,
    handle: vk.Buffer,
    memory: DedicatedAllocator.Indexer,

    fn init(
        allocator: DedicatedAllocator,
        device: vk.DeviceProxy,
        size: vk.DeviceSize,
        usage: vk.BufferUsageFlags,
        mode: vk.SharingMode,
        memory_usage: vk.MemoryPropertyFlags,
    ) !Self {
        const handle = try device.createBuffer(&.{
            .size = size,
            .usage = usage,
            .sharing_mode = mode,
        }, null);
        errdefer device.destroyBuffer(handle, null);

        const requirements = device.getBufferMemoryRequirements(handle);
        const memory = try allocator.alloc(requirements.size, requirements.memory_type_bits, memory_usage);
        errdefer allocator.free(memory);

        try allocator.bind(memory, 0, handle);

        return .{
            .handle = handle,
            .memory = memory,
            .ptr = try allocator.map(memory),
        };
    }

    fn deinit(self: Self, device: vk.DeviceProxy, allocator: DedicatedAllocator) void {
        defer allocator.free(self.memory);

        allocator.unmap(self.memory);
        device.destroyBuffer(self.handle, null);
    }
};

const Model = struct {
    const Self = @This();

    index: Buffer,
    vertex: Buffer,
    uniform: Buffer,

    fn init(device: vk.DeviceProxy, allocator: DedicatedAllocator, vertices: []const Vertex, indices: []const u16) !Self {
        const indices_size = @sizeOf(u16) * indices.len;
        var index = try Buffer.init(
            allocator,
            device,
            indices_size,
            .{ .index_buffer = true },
            .exclusive,
            .{
                .host_visible = true,
                .host_coherent = true,
            },
        );
        errdefer index.deinit(device, allocator);

        const vertices_size = @sizeOf(Vertex) * vertices.len;
        var vertex = try Buffer.init(
            allocator,
            device,
            vertices_size,
            .{ .vertex_buffer = true },
            .exclusive,
            .{
                .host_visible = true,
                .host_coherent = true,
            },
        );
        errdefer vertex.deinit(device, allocator);

        const uniform_size = @sizeOf(UniformBufferObject);
        var uniform = try Buffer.init(
            allocator,
            device,
            uniform_size,
            .{ .uniform_buffer = true },
            .exclusive,
            .{
                .host_visible = true,
                .host_coherent = true,
            },
        );
        errdefer uniform.deinit(device, allocator);

        var data: [*]const u8 = @ptrCast(@alignCast(indices.ptr));
        @memcpy(index.ptr[0..indices_size], data[0..indices_size]);

        data = @ptrCast(@alignCast(vertices.ptr));
        @memcpy(vertex.ptr[0..vertices_size], data[0..vertices_size]);

        return .{
            .index = index,
            .vertex = vertex,
            .uniform = uniform,
        };
    }

    fn load(self: Self, device: vk.DeviceProxy, command_buffer: vk.CommandBuffer) !void {
        device.cmdBindVertexBuffers(
            command_buffer,
            0,
            &.{self.vertex.handle},
            &.{0},
        );
        device.cmdBindIndexBuffer(command_buffer, self.index.handle, 0, .uint16);
    }

    fn update(self: Self, uniform: UniformBufferObject) void {
        const bytes = std.mem.asBytes(&uniform);
        @memcpy(self.uniform.ptr[0..bytes.len], bytes);
    }

    fn deinit(self: Self, device: vk.DeviceProxy, allocator: DedicatedAllocator) void {
        self.index.deinit(device, allocator);
        self.vertex.deinit(device, allocator);
        self.uniform.deinit(device, allocator);
    }
};

const Cube = struct {
    const Self = @This();

    const vertices = [_]Vertex{
        // Front face (Red)
        .{
            .color = .init(1, 0, 0),
            .pos = .init(-0.5, -0.5, 0.5),
        },
        .{
            .color = .init(1, 0, 0),
            .pos = .init(0.5, -0.5, 0.5),
        },
        .{
            .color = .init(1, 0, 0),
            .pos = .init(0.5, 0.5, 0.5),
        },
        .{
            .color = .init(1, 0, 0),
            .pos = .init(-0.5, 0.5, 0.5),
        },

        // Back face (Green)
        .{
            .color = .init(0, 1, 0),
            .pos = .init(-0.5, -0.5, -0.5),
        },
        .{
            .color = .init(0, 1, 0),
            .pos = .init(0.5, -0.5, -0.5),
        },
        .{
            .color = .init(0, 1, 0),
            .pos = .init(0.5, 0.5, -0.5),
        },
        .{
            .color = .init(0, 1, 0),
            .pos = .init(-0.5, 0.5, -0.5),
        },
    };

    const indices = [_]u16{
        0, 1, 2, 2, 3, 0, // front
        1, 5, 6, 6, 2, 1, // right
        7, 6, 5, 5, 4, 7, // back
        4, 0, 3, 3, 7, 4, // left
        4, 5, 1, 1, 0, 4, // top
        3, 2, 6, 6, 7, 3, // bottom
    };

    model: Model,

    fn init(device: vk.DeviceProxy, allocator: DedicatedAllocator) !Self {
        return .{
            .model = try .init(device, allocator, &vertices, &indices),
        };
    }

    fn update(self: Self, time: f32, aspect: f32) void {
        const rotation = quatToMat4(Vec3.init(0, 1, 1).getQuaternion(time * (45.0 * (std.math.pi / 180.0))));
        self.model.update(.{
            .model = translation(.splat(0)).multiply(rotation),
            .proj = perspective(45.0 * (std.math.pi / 180.0), aspect, 0.1, 10),
            .view = lookAt(.init(2, 2, 2), .init(0, 0, 0), .init(0, 0, 1)),
        });
    }

    fn draw(device: vk.DeviceProxy, command_buffer: vk.CommandBuffer) void {
        device.cmdDrawIndexed(
            command_buffer,
            @intCast(indices.len),
            1,
            0,
            0,
            0,
        );
    }

    fn deinit(self: Self, device: vk.DeviceProxy, allocator: DedicatedAllocator) void {
        self.model.deinit(device, allocator);
    }
};

const Renderer = struct {
    const Self = @This();

    cube: Cube,
    queue: vk.Queue,
    device: vk.DeviceProxy,
    swapchain: vk.SwapchainKHR,
    image_semaphore: vk.Semaphore,
    render_semaphore: vk.Semaphore,

    fn init(device: Device, allocator: DedicatedAllocator) !Self {
        const proxy = vk.DeviceProxy.init(
            device.handle,
            &Plugin.device_wrapper,
        );

        const image_semaphore = try proxy.createSemaphore(&.{}, null);
        errdefer proxy.destroySemaphore(image_semaphore, null);

        const render_semaphore = try proxy.createSemaphore(&.{}, null);
        errdefer proxy.destroySemaphore(render_semaphore, null);

        return .{
            .device = proxy,
            .swapchain = .null,
            .image_semaphore = image_semaphore,
            .queue = proxy.getDeviceQueue(0, 0),
            .cube = try .init(proxy, allocator),
            .render_semaphore = render_semaphore,
        };
    }

    fn deinit(self: Self, allocator: DedicatedAllocator) void {
        self.device.deviceWaitIdle() catch {};

        self.cube.deinit(self.device, allocator);
        self.device.destroySemaphore(self.image_semaphore, null);
        self.device.destroySemaphore(self.render_semaphore, null);
    }

    fn render(self: Self, command_buffers: []vk.CommandBuffer) !void {
        const next_image = try self.device.acquireNextImageKHR(
            self.swapchain,
            std.math.maxInt(u64),
            self.image_semaphore,
            .null,
        );
        const image_index = switch (next_image.result) {
            .suboptimal_khr => return,
            .success => next_image.image_index,
            else => |result| {
                std.log.debug("{}", .{result});

                return error.ImageAcquireFailed;
            },
        };

        try self.device.queueSubmit(self.queue, &.{.{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = &.{self.image_semaphore},

            .signal_semaphore_count = 1,
            .p_signal_semaphores = &.{self.render_semaphore},

            .p_wait_dst_stage_mask = &.{.{
                .color_attachment_output = true,
            }},

            .command_buffer_count = 1,
            .p_command_buffers = &.{command_buffers[image_index]},
        }}, .null);

        switch (try self.device.queuePresentKHR(self.queue, &.{
            .swapchain_count = 1,
            .p_swapchains = &.{self.swapchain},

            .wait_semaphore_count = 1,
            .p_wait_semaphores = &.{self.render_semaphore},

            .p_image_indices = &.{image_index},
        })) {
            .success => {},
            .suboptimal_khr => return,
            else => |result| {
                std.log.debug("{}", .{result});

                return error.PresentationFailed;
            },
        }

        try self.device.queueWaitIdle(self.queue);
    }
};
