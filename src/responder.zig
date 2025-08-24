//! `Responder` is an `Actor` that handles LLM commands and results.

const std = @import("std");
const root = @import("root.zig");
const Actor = root.Actor;
const Channel = root.Channel;
const llama = @import("llama");

pub const Command = union(enum) {
    Generate: struct {
        prompt: []const u8,
        max_tokens: u32,
    },
};

pub const Result = union(enum) {
    Partial: struct {
        text: []const u8,
    },
    Complete: struct {
        text: []const u8,
    },
    Error: struct {
        message: []const u8,
    },
};

pub const ResponderActor = Actor(Command, Result);

// Global state for the responder - this is a simplification for the demo
// In a more complex system, we'd want to pass this through a context struct
var g_model: ?*llama.Model = null;
var g_ctx: ?*llama.Ctx = null;
var g_allocator: ?std.mem.Allocator = null;

pub fn createResponder(allocator: std.mem.Allocator, model: *llama.Model, ctx: *llama.Ctx) ResponderActor {
    // Store in globals for the worker to access
    g_model = model;
    g_ctx = ctx;
    g_allocator = allocator;

    const Helpers = struct {
        pub fn responderWork(inbox: Channel(Command).Receiver, outbox: Channel(Result).Sender) void {
            while (inbox.next()) |command| {
                switch (command) {
                    .Generate => |gen| {
                        handleGenerate(gen.prompt, gen.max_tokens, outbox) catch |err| {
                            const error_msg = switch (err) {
                                error.OutOfMemory => "Out of memory",
                                error.TokenizeFailed => "Failed to tokenize prompt",
                                error.EvalFailed => "Failed to evaluate model",
                                error.NoLogits => "No logits available",
                                else => "Unknown error",
                            };
                            _ = outbox.send(Result{ .Error = .{ .message = error_msg } }) catch {};
                        };
                    },
                }
            }
        }

        fn handleGenerate(prompt: []const u8, max_tokens: u32, outbox: Channel(Result).Sender) !void {
            _ = g_model orelse return error.NoModel;
            const ctx_ptr = g_ctx orelse return error.NoContext;
            const alloc = g_allocator orelse return error.NoAllocator;

            // Custom generation that sends partial results through the channel
            try generateWithStreaming(ctx_ptr, alloc, prompt, @intCast(max_tokens), outbox);
        }

        fn generateWithStreaming(
            generation_ctx: *llama.Ctx,
            alloc: std.mem.Allocator,
            prompt: []const u8,
            max_new_tokens: i32,
            outbox: Channel(Result).Sender,
        ) !void {
            std.debug.assert(generation_ctx.model_ptr != null);

            // 1) tokenize prompt (usually add BOS once)
            var tb = try generation_ctx.tokenize(alloc, prompt, false, false);
            defer tb.deinit();

            // 2) evaluate full prompt in chunks
            const batch_size: usize = 64;
            var i: usize = 0;
            while (i < tb.items.len) : (i += @min(tb.items.len - i, batch_size)) {
                const n = @as(i32, @intCast(@min(tb.items.len - i, batch_size)));
                const batch = llama.c.llama_batch_get_one(&tb.items[i], n);

                if (llama.c.llama_decode(generation_ctx.ptr.?, batch) != 0)
                    return error.EvalFailed;
            }

            // 3) stream tokens and send as partial results
            var produced: i32 = 0;
            const eos = getTokenEos(generation_ctx.model_ptr.?);
            // var token_buffer = std.ArrayListUnmanaged(u8).empty;
            // defer token_buffer.deinit(allocator);

            while (produced < max_new_tokens) : (produced += 1) {
                const next = try greedyPick(generation_ctx);
                if (next == eos) break;

                // Get token piece and send as partial result
                var buf: [8 * 1024]u8 = undefined;
                const vocab = llama.c.llama_model_get_vocab(generation_ctx.model_ptr.?);
                const n = llama.c.llama_token_to_piece(
                    vocab,
                    next,
                    &buf,
                    @as(i32, @intCast(buf.len)),
                    0,
                    true,
                );
                if (n > 0) {
                    const piece = buf[0..@as(usize, @intCast(n))];

                    // Send partial result
                    _ = outbox.send(Result{ .Partial = .{ .text = piece } }) catch {};
                }

                // feed back one token; let positions auto-track (pos == NULL)
                var t = next;
                const batch = llama.c.llama_batch_get_one(&t, 1);
                if (llama.c.llama_decode(generation_ctx.ptr.?, batch) != 0)
                    return error.EvalFailed;
            }

            // Send completion signal
            _ = outbox.send(Result{ .Complete = .{ .text = "" } }) catch {};
        }

        /// Argmax over the last logits.
        fn greedyPick(generation_ctx: *const llama.Ctx) !llama.c.llama_token {
            const logits_ptr = llama.c.llama_get_logits(generation_ctx.ptr.?);
            if (logits_ptr == null) return error.NoLogits;

            const vocab_n = @as(usize, @intCast(getNVocab(generation_ctx.model_ptr.?)));
            var best_id: usize = 0;
            var best: f32 = -3.4028235e38;

            var idx: usize = 0;
            while (idx < vocab_n) : (idx += 1) {
                const v = logits_ptr[idx];
                if (v > best) {
                    best = v;
                    best_id = idx;
                }
            }
            return @as(llama.c.llama_token, @intCast(best_id));
        }

        fn getNVocab(model_ptr: *llama.c.llama_model) i32 {
            const vocab = llama.c.llama_model_get_vocab(model_ptr);
            return llama.c.llama_n_vocab(vocab);
        }

        fn getTokenEos(model_ptr: *llama.c.llama_model) llama.c.llama_token {
            if (@hasDecl(llama.c, "llama_token_eos")) {
                const vocab = llama.c.llama_model_get_vocab(model_ptr);
                return llama.c.llama_token_eos(vocab);
            }
            return 2;
        }
    };

    return ResponderActor.init(allocator, Helpers.responderWork);
}
