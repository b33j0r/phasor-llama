const std = @import("std");
const llama = @import("phasor-llama");

const post_writergate = @hasDecl(std.fs.File, "stdout");

pub fn main() !void {
    // var stdout_buffer: [1024]u8 = undefined;
    // var stdin_buffer: [1024]u8 = undefined;

    const stdout = if (post_writergate) std.fs.File.stdout().deprecatedWriter() else std.io.getStdOut().writer();
    const stdin = if (post_writergate) std.fs.File.stdin().deprecatedReader() else std.io.getStdIn().reader();

    const A = std.heap.c_allocator;

    const args = try std.process.argsAlloc(A);
    defer std.process.argsFree(A, args);

    var model_path: ?[]const u8 = null;
    var n_ctx: u32 = 4096;
    var n_predict: i32 = 1024;

    // tiny flag parser
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--model") and i + 1 < args.len) {
            model_path = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, a, "--ctx") and i + 1 < args.len) {
            n_ctx = std.fmt.parseInt(u32, args[i + 1], 10) catch n_ctx;
            i += 1;
        } else if (std.mem.eql(u8, a, "--n") and i + 1 < args.len) {
            n_predict = std.fmt.parseInt(i32, args[i + 1], 10) catch n_predict;
            i += 1;
        } else if (std.mem.eql(u8, a, "--help")) {
            printHelp();
            return;
        }
    }
    if (model_path == null) {
        model_path = "local/Llama-3.2-3B-Instruct-Q5_K_M.gguf";
        //model_path = "local/rocket-3b.Q5_0.gguf";
        std.log.info("using default model: {s}", .{model_path.?});
    }

    // llama.cpp backend + model/context setup
    var backend = llama.Llama.init();
    defer backend.deinit();

    var loader = llama.ModelLoader.default();

    var model = try loader.load();
    defer model.deinit();

    var ctx = try llama.Context.init(&model, n_ctx);
    defer ctx.deinit();

    var sampler = try llama.Sampler.default();
    defer sampler.deinit();

    // Create and spawn the Responder Actor
    var responder_ctx = llama.ResponderContext{
        .allocator = A,
        .ctx = &ctx,
        .sampler = &sampler,
    };
    var resp_actor = llama.ResponderActor.init(A, llama.ResponderContext.work);
    var actor_handle = try resp_actor.spawn(&responder_ctx, 16, 16);
    defer actor_handle.deinit();

    try stdout.print("Loaded. REPL ready. (n_predict={d}, ctx={d})\n", .{ n_predict, n_ctx });
    try stdout.print("Type your message and press Enter. Ctrl-D to exit.\n\n", .{});
    // try stdout.flush();

    var first_turn = true;

    while (true) {
        if (first_turn) {
            try stdout.print("user> ", .{});
            first_turn = false;
        } else {
            try stdout.print("\nuser> ", .{});
        }

        // Flush via the owner, not the AnyWriter vtable
        // try stdout.flush();

        // Read one logical line (EOF -> exit)
        const line = try stdin.readUntilDelimiterAlloc(A, '\n', 4096);
        defer A.free(line);

        const user = std.mem.trim(u8, line, " \r\t");
        if (user.len == 0) continue;

        // Simple "chat template"
        var prompt_buf: std.ArrayListUnmanaged(u8) = .empty;
        defer prompt_buf.deinit(A);

        var pw = prompt_buf.writer(A);
        try pw.print(
            "### System:\nYou are a helpful assistant.\n\n### User:\n{s}\n\n### Assistant:\n",
            .{user},
        );

        try stdout.print("assistant> ", .{});

        // Send generation command to the Actor
        const cmd = llama.Command{ .Generate = .{
            .prompt = prompt_buf.items,
        } };
        try actor_handle.inbox.send(cmd);

        // Receive and process streaming results
        var generation_complete = false;
        while (!generation_complete) {
            const result = actor_handle.outbox.recv() catch |err| switch (err) {
                error.Closed => break,
            };

            switch (result) {
                .Partial => |partial| {
                    try stdout.writeAll(partial.text);
                },
                .Complete => |_| {
                    generation_complete = true;
                },
                .Error => |err| {
                    try stdout.print("\nError: {s}\n", .{err.message});
                    generation_complete = true;
                },
            }
        }
        try stdout.writeByte('\n');
    }
}

fn printHelp() void {
    const s =
        \\Usage:
        \\  zig build run -- [--model /path/to/model.gguf] [--ctx 4096] [--n 128]
        \\
        \\Options:
        \\  --model   Model file path (default: local/gemma-3-270m-Q8_0.gguf)
        \\  --ctx     Context size (default: 4096)
        \\  --n       Max new tokens (default: 128)
        \\
        \\Notes:
        \\  • Greedy decoding (argmax) for simplicity.
        \\  • If you see context errors, lower --ctx or --n.
        \\
    ;
    std.debug.print("{s}", .{s});
}

// Read a single line (without trailing '\n') using std.Io Reader v2 APIs.
// Returns null on clean EOF with no data buffered.
fn readLineAlloc(r: *std.Io.Reader, alloc: std.mem.Allocator, max_len: usize) !?[]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);

    while (true) {
        // Ensure at least 1 byte buffered or hit EOF
        _ = r.peekGreedy(1) catch |err| switch (err) {
            error.EndOfStream => {
                if (out.items.len == 0) return null;
                break;
            },
            error.ReadFailed => return error.ReadFailed,
        };

        const buf = std.Io.Reader.buffered(r);
        if (buf.len == 0) break;

        if (std.mem.indexOfScalar(u8, buf, '\n')) |idx| {
            const chunk = buf[0..idx];
            if (out.items.len + chunk.len > max_len) return error.StreamTooLong;
            try out.appendSlice(alloc, chunk);
            std.Io.Reader.toss(r, idx + 1);
            break;
        } else {
            if (out.items.len + buf.len > max_len) return error.StreamTooLong;
            try out.appendSlice(alloc, buf);
            std.Io.Reader.tossBuffered(r);
        }
    }

    return try out.toOwnedSlice(alloc);
}
