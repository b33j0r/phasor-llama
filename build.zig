const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const use_accelerate = b.option(bool, "accelerate", "Enable Apple Accelerate on macOS") orelse false;
    const use_metal = b.option(bool, "metal", "Enable Metal backend on macOS") orelse false;

    // phasor-actor module
    const phasor_actor_dep = b.dependency("phasor_actor", .{ .target = target, .optimize = optimize });
    const phasor_actor_mod = phasor_actor_dep.module("phasor-actor");

    // Llama module dependency with build options
    const llama_dep = b.dependency("llama", .{
        .target = target,
        .optimize = optimize,
        .accelerate = use_accelerate,
        .metal = use_metal,
    });
    const llama_module = llama_dep.module("llama");
    const llama_lib = llama_dep.artifact("llama_zig"); // Use the correct artifact name

    // Phasor wrapper module
    const phasor_mod = b.addModule("phasor-llama", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "llama", .module = llama_module },
            .{ .name = "phasor-actor", .module = phasor_actor_mod },
        },
    });

    // Demo executable
    const demo = b.addExecutable(.{
        .name = "phasor-llama-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "phasor-llama", .module = phasor_mod }},
        }),
    });
    demo.linkLibrary(llama_lib);

    // Link C++ runtime
    switch (target.result.os.tag) {
        .windows => {},
        .macos => demo.linkSystemLibrary("c++"),
        else => demo.linkSystemLibrary("stdc++"),
    }
    b.installArtifact(demo);

    const run = b.addRunArtifact(demo);
    run.step.dependOn(b.getInstallStep());
    if (b.args) |args| run.addArgs(args);
    b.step("run", "Run demo").dependOn(&run.step);

    // Tests
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "llama", .module = llama_module }},
        }),
    });
    tests.linkLibrary(llama_lib);

    // Link C++ runtime for tests
    switch (target.result.os.tag) {
        .windows => {},
        .macos => tests.linkSystemLibrary("c++"),
        else => tests.linkSystemLibrary("stdc++"),
    }
    b.step("test", "Run phasor-llama tests").dependOn(&b.addRunArtifact(tests).step);
}
