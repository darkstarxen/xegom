const std = @import("std");
const zon = @import("build.zig.zon");

const name = @tagName(zon.name);
const version = std.SemanticVersion.parse(zon.version) catch unreachable;

pub fn build(b: *std.Build) void {
    const config = b.addOptions();
    setup(config) catch @panic("Failed to setup config");
    config.addOption(std.SemanticVersion, "version", version);

    const vulkan = b.dependency("vulkan", .{
        .registry = b.dependency("vulkan_headers", .{}).path("registry/vk.xml"),
    }).module("vulkan-zig");

    const target = b.standardTargetOptions(.{});
    const mod = b.addModule(name, .{
        .target = target,
        .root_source_file = b.path("src/root.zig"),
        .imports = &.{
            .{ .name = "vulkan", .module = vulkan },
            .{ .name = "config", .module = config.createModule() },
        },
    });

    if (b.isRoot()) {
        const optimize = b.standardOptimizeOption(.{});
        const zglfw = b.dependency("zglfw", .{
            .shared = true, // due to bionic libc problems
            .target = target,
            .optimize = optimize,
        });

        const math = b.dependency("math", .{}).module("math");
        const exe = b.addExecutable(.{
            .name = "xcube",
            .linkage = .dynamic, // due to bionic libc problems
            .root_module = b.createModule(.{
                .link_libc = true,
                .target = target,
                .optimize = optimize,
                .root_source_file = b.path("src/main.zig"),
                .imports = &.{
                    .{ .name = name, .module = mod },
                    .{ .name = "math", .module = math },
                    .{ .name = "glfw", .module = zglfw.module("root") },
                },
            }),
        });
        exe.root_module.linkLibrary(zglfw.artifact("glfw"));
        exe.root_module.linkSystemLibrary("vulkan", .{});

        const check = b.addExecutable(.{
            .name = "xcube",
            .root_module = exe.root_module,
        });

        const check_step = b.step("check", "Check if 'xcube' compiles");
        check_step.dependOn(&check.step);

        const run_cmd = b.addRunArtifact(exe);
        run_cmd.addPassthruArgs();

        b.installArtifact(exe);
        run_cmd.step.dependOn(b.getInstallStep());

        const run_step = b.step("run", "Run the app");
        run_step.dependOn(&run_cmd.step);

        const mod_test = b.addTest(.{ .root_module = mod });
        const exe_test = b.addTest(.{ .root_module = exe.root_module });

        const run_mod_tests = b.addRunArtifact(mod_test);
        const run_exe_tests = b.addRunArtifact(exe_test);

        const test_step = b.step("test", "Run tests");
        test_step.dependOn(&run_mod_tests.step);
        test_step.dependOn(&run_exe_tests.step);
    }
}

fn setup(config: *std.Build.Step.Options) !void {
    try config.contents.print(
        config.step.owner.allocator,
        "pub const {f} = {};\n",
        .{ std.zig.fmtId("name"), zon.name },
    );
}
