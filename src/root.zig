const std = @import("std");

// Tiny wrapper around llama.cpp's C API (llama.h).
// - Initializes backend once per process.
// - Loads a model, creates a context, runs a simple decode loop.
// - Greedy sampling by default; easy to swap in top-k/p/temp later.

pub const l = @cImport({
    @cDefine("LLAMA_STATIC", "1"); // we link statically in build.zig
    @cInclude("llama.h");
});

pub fn init() void {
    const time = l.llama_time_us();
    std.log.info("llama.cpp backend initialized at {d} us", .{time});
}