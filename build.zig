const std = @import("std");

const Opts = struct {
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    use_accelerate: bool,
    use_metal: bool, // ObjC shim only in this 0.15 flow; ship default.metallib yourself if you enable it.
};

const LlamaCppDep = struct {
    b: *std.Build,
    opts: Opts,

    pub const root_dir = "vendor/llama.cpp";
    pub const ggml_dir = "vendor/llama.cpp/ggml";
    pub const include_dir = "vendor/llama.cpp/include";

    pub fn init(b: *std.Build, opts: Opts) LlamaCppDep {
        return .{ .b = b, .opts = opts };
    }

    pub fn compile(self: *LlamaCppDep) *std.Build.Step.Compile {
        const b = self.b;

        const lib = b.addLibrary(.{
            .name = "llama_zig",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/root.zig"), // tiny/empty Zig OK
                .target = self.opts.target,
                .optimize = self.opts.optimize,
            }),
            .linkage = .static,
        });

        // Includes & common macros
        lib.addIncludePath(b.path(include_dir)); // vendor/llama.cpp/include (llama.h, llama-cpp.h)
        lib.addIncludePath(b.path(ggml_dir ++ "/include")); // vendor/llama.cpp/ggml/include
        lib.addIncludePath(b.path(ggml_dir ++ "/src")); // <-- for ggml-impl.h and ggml-cpu/* headers
        lib.addIncludePath(b.path(root_dir ++ "/src")); // <-- for unicode.h, llama-*.h in src/
        lib.root_module.addCMacro("GGML_USE_K_QUANTS", "1");
        lib.root_module.addCMacro("GGML_VERSION", "\"phasor-build\"");
        lib.root_module.addCMacro("GGML_COMMIT", "\"local\"");

        // -------------------------
        // -------------------------
        // ggml core: compile C where available; add extra TUs if present

        // required core
        mustAddOneOf(b, lib, &.{
            ggml_dir ++ "/src/ggml.c",
            ggml_dir ++ "/src/ggml.cpp",
        });
        mustAddOneOf(b, lib, &.{
            ggml_dir ++ "/src/ggml-alloc.c",
            ggml_dir ++ "/src/ggml-alloc.cpp",
        });

        addIfExists(b, lib, ggml_dir ++ "/src/ggml-backend.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-backend.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-backend-impl.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-backend-impl.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-backend-reg.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-backend-reg.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-quants.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-quants.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-threads.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-threads.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-threading.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-threading.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-common.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-common.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-blas.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-blas.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-cpu.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-cpu.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-opt.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/ggml-opt.cpp", &.{"-std=c++17"});
        addIfExists(b, lib, ggml_dir ++ "/src/gguf.c", &.{});
        addIfExists(b, lib, ggml_dir ++ "/src/gguf.cpp", &.{"-std=c++17"});

        // -------------------------
        // llama front (vendor/llama.cpp/src/*.cpp)
        const CPP: []const []const u8 = &.{"-std=c++17"};
        addCpp(b, lib, root_dir ++ "/src/llama.cpp", CPP, true);
        addCpp(b, lib, root_dir ++ "/src/llama-impl.cpp", CPP, true);
        addCpp(b, lib, root_dir ++ "/src/llama-io.cpp", CPP, true);
        addCpp(b, lib, root_dir ++ "/src/llama-model.cpp", CPP, true);
        addCpp(b, lib, root_dir ++ "/src/llama-vocab.cpp", CPP, true);

        addCpp(b, lib, root_dir ++ "/src/llama-arch.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-adapter.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-batch.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-chat.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-context.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-cparams.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-grammar.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-graph.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-hparams.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-kv-cache.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-kv-cache-iswa.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-memory.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-memory-hybrid.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-memory-recurrent.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-mmap.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-model-loader.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-model-saver.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-quant.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/llama-sampling.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/unicode.cpp", CPP, false);
        addCpp(b, lib, root_dir ++ "/src/unicode-data.cpp", CPP, false);

        // Accelerate (macOS)
        if (self.opts.use_accelerate and self.opts.target.result.os.tag == .macos) {
            lib.root_module.addCMacro("GGML_USE_ACCELERATE", "1");
            lib.linkFramework("Accelerate");
        }

        // Metal (ObjC shim only on 0.15)
        if (self.opts.use_metal and self.opts.target.result.os.tag == .macos) {
            const m = ggml_dir ++ "/src/ggml-metal.m";
            if (!fileExists(m)) @panic("missing ggml-metal.m");
            lib.root_module.addCMacro("GGML_USE_METAL", "1");
            lib.addCSourceFile(.{ .file = b.path(m), .flags = &.{"-fobjc-arc"} });
            lib.linkFramework("Metal");
            lib.linkFramework("Foundation");
        }

        // C++ runtime
        switch (self.opts.target.result.os.tag) {
            .windows => {},
            .macos => lib.linkSystemLibrary("c++"), // libc++
            else => lib.linkSystemLibrary("stdc++"), // libstdc++
        }

        b.installArtifact(lib);
        return lib;
    }
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const use_accelerate = b.option(bool, "accelerate", "Enable Apple Accelerate on macOS") orelse false;
    const use_metal = b.option(bool, "metal", "Enable Metal backend on macOS (shader supplied at runtime)") orelse false;

    const opts = Opts{
        .target = target,
        .optimize = optimize,
        .use_accelerate = use_accelerate,
        .use_metal = use_metal,
    };

    // 1) low-level C/C++ lib (llama.cpp + ggml)
    var llama_dep = LlamaCppDep.init(b, opts);
    const llama_lib = llama_dep.compile();

    // 2) phasor-llama Zig library (depends on llama_lib)
    const phasor_mod = b.addModule("phasor-llama", .{
        .root_source_file = b.path("src/root.zig"), // re-export your API; import lib/llama/llama.zig inside
        .target = target,
        .optimize = optimize,
    });
    phasor_mod.addIncludePath(b.path(LlamaCppDep.include_dir));
    phasor_mod.addIncludePath(b.path(LlamaCppDep.ggml_dir ++ "/include"));
    phasor_mod.addIncludePath(b.path(LlamaCppDep.ggml_dir ++ "/src"));
    phasor_mod.addIncludePath(b.path(LlamaCppDep.root_dir ++ "/src"));
    phasor_mod.linkLibrary(llama_lib);
    phasor_mod.addCMacro("LLAMA_STATIC", "1");

    const phasor_lib = b.addLibrary(.{
        .name = "phasor-llama",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .linkage = .static,
    });
    phasor_lib.addIncludePath(b.path(LlamaCppDep.include_dir));
    phasor_lib.addIncludePath(b.path(LlamaCppDep.ggml_dir ++ "/include"));
    phasor_lib.addIncludePath(b.path(LlamaCppDep.ggml_dir ++ "/src"));
    phasor_lib.addIncludePath(b.path(LlamaCppDep.root_dir ++ "/src"));
    phasor_lib.linkLibrary(llama_lib);
    switch (target.result.os.tag) {
        .windows => {},
        .macos => phasor_lib.linkSystemLibrary("c++"),
        else => phasor_lib.linkSystemLibrary("stdc++"),
    }
    b.installArtifact(phasor_lib);

    // 3) demo exe — imports the module; links only the Zig lib
    const demo = b.addExecutable(.{
        .name = "phasor-llama-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "phasor-llama", .module = phasor_mod }},
        }),
    });
    demo.linkLibrary(phasor_lib);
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

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    tests.linkLibrary(phasor_lib);
    switch (target.result.os.tag) {
        .windows => {},
        .macos => tests.linkSystemLibrary("c++"),
        else => tests.linkSystemLibrary("stdc++"),
    }
    b.step("test", "Run phasor-llama tests").dependOn(&b.addRunArtifact(tests).step);
}

// ---------- helpers --------------------------------------------------------

fn addCpp(b: *std.Build, lib: *std.Build.Step.Compile, path: []const u8, flags: []const []const u8, required: bool) void {
    if (!fileExists(path)) {
        if (required) @panic(std.fmt.allocPrint(std.heap.page_allocator, "required file missing: {s}", .{path}) catch "required file missing");
        return;
    }
    lib.addCSourceFile(.{ .file = b.path(path), .flags = flags });
}

fn mustAddOneOf(b: *std.Build, lib: *std.Build.Step.Compile, candidates: []const []const u8) void {
    var matched = false;
    for (candidates) |p| {
        if (fileExists(p)) {
            const flags: []const []const u8 = if (std.mem.endsWith(u8, p, ".cpp")) &.{"-std=c++17"} else &.{};
            lib.addCSourceFile(.{ .file = b.path(p), .flags = flags });
            matched = true;
            break;
        }
    }
    if (!matched) @panic(std.fmt.allocPrint(std.heap.page_allocator, "none present (required): {s}", .{candidates[0]}) catch "required file missing");
}

fn tryAddOneOf(b: *std.Build, lib: *std.Build.Step.Compile, candidates: []const []const u8) void {
    for (candidates) |p| {
        if (fileExists(p)) {
            const flags: []const []const u8 = if (std.mem.endsWith(u8, p, ".cpp")) &.{"-std=c++17"} else &.{};
            lib.addCSourceFile(.{ .file = b.path(p), .flags = flags });
            return;
        }
    }
}

fn fileExists(path: []const u8) bool {
    const f = std.fs.cwd().openFile(path, .{ .mode = .read_only }) catch return false;
    f.close();
    return true;
}

fn addIfExists(b: *std.Build, lib: *std.Build.Step.Compile, path: []const u8, flags: []const []const u8) void {
    if (fileExists(path)) lib.addCSourceFile(.{ .file = b.path(path), .flags = flags });
}
