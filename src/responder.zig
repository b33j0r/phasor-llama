const std = @import("std");
const root = @import("root.zig");
const Actor = root.Actor;
const Channel = root.Channel;
const llama = @import("llama");

pub const Command = union(enum) {
    /// Stream text from the model for `prompt`, up to `max_tokens`.
    Generate: struct {
        prompt: []const u8,
    },
};

pub const Result = union(enum) {
    Partial: struct {
        text: []u8,
    },
    Complete: struct {
        text: []u8,
    },
    Error: struct {
        message: []const u8,
    },
};

pub const ResponderActor = Actor(*ResponderContext, Command, Result);

pub const ResponderContext = struct {
    allocator: std.mem.Allocator,
    ctx: *llama.Context,
    sampler: *llama.Sampler,

    pub const Handler = struct {
        allocator: std.mem.Allocator,
        outbox: Channel(Result).Sender,
        ctx: *llama.Context,
        sampler: *llama.Sampler,

        /// Non-capturing callback passed into the llama pipeline for streaming tokens.
        pub fn onProgress(self: *Handler, part: []const u8) void {
            // Own the bytes we send across the channel.
            const buf = self.allocator.alloc(u8, part.len) catch return;
            @memcpy(buf, part);

            // Ignore send errors (e.g., receiver already closed) to keep the worker resilient.
            _ = self.outbox.send(.{ .Partial = .{ .text = buf } }) catch {
                self.allocator.free(buf);
            };
        }

        /// Non-capturing callback for the full response.
        pub fn onComplete(self: *Handler, full: []const u8) void {
            const buf = self.allocator.alloc(u8, full.len) catch return;
            @memcpy(buf, full);

            _ = self.outbox.send(.{ .Complete = .{ .text = buf } }) catch {
                self.allocator.free(buf);
            };
        }
    };

    /// Worker entrypoint. Consumes commands until the inbox is closed.
    pub fn work(self: *ResponderContext, inbox: Channel(Command).Receiver, outbox: Channel(Result).Sender) void {
        var handler = Handler{
            .allocator = self.allocator,
            .outbox = outbox,
            .ctx = self.ctx,
            .sampler = self.sampler,
        };

        // Specialize the pipeline with our callbacks.
        const pipeline = llama.Pipeline(Handler){
            .handler = &handler,
            .allocator = self.allocator,
            .ctx = self.ctx,
            .sampler = self.sampler,
            .max_tokens = 256, // default; per-request overrides via Command.Generate
        };

        // Drain commands.
        while (inbox.next()) |cmd| {
            switch (cmd) {
                .Generate => |g| {
                    // Best-effort error reporting to the receiver.
                    pipeline.generate(g.prompt) catch |err| {
                        // Emit an error and continue processing subsequent commands.
                        // We do not close the outbox here; lifecycle is owned by Actor.
                        _ = outbox.send(.{
                            .Error = .{ .message = std.fmt.allocPrint(
                                self.allocator,
                                "generate failed: {any}",
                                .{err},
                            ) catch "generate failed" },
                        }) catch {};
                    };
                },
            }
        }
    }
};
