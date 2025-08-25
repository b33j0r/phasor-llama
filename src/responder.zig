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

    /// Worker entrypoint. Consumes commands until the inbox is closed.
    pub fn work(self: *ResponderContext, inbox: Channel(Command).Receiver, outbox: Channel(Result).Sender) void {
        // Create the pipeline with the new iterator-based interface
        const pipeline = llama.Pipeline{
            .allocator = self.allocator,
            .ctx = self.ctx,
            .sampler = self.sampler,
        };

        // Drain commands.
        while (inbox.next()) |cmd| {
            switch (cmd) {
                .Generate => |g| {
                    // Use the new iterator-based generation
                    var iterator = pipeline.generate(g.prompt) catch |err| {
                        // Emit an error and continue processing subsequent commands.
                        _ = outbox.send(.{
                            .Error = .{ .message = std.fmt.allocPrint(
                                self.allocator,
                                "generate failed: {any}",
                                .{err},
                            ) catch "generate failed" },
                        }) catch {};
                        continue;
                    };
                    defer iterator.deinit();

                    // Synchronously iterate through the generated pieces
                    while (iterator.next() catch null) |piece| {
                        // Own the bytes we send across the channel
                        const buf = self.allocator.alloc(u8, piece.len) catch break;
                        @memcpy(buf, piece);

                        // Send partial result
                        _ = outbox.send(.{ .Partial = .{ .text = buf } }) catch {
                            self.allocator.free(buf);
                            break;
                        };
                    }

                    // Send complete result with the full accumulated text
                    const full_text = iterator.full();
                    if (full_text.len > 0) {
                        const buf = self.allocator.alloc(u8, full_text.len) catch continue;
                        @memcpy(buf, full_text);
                        _ = outbox.send(.{ .Complete = .{ .text = buf } }) catch {
                            self.allocator.free(buf);
                        };
                    } else {
                        _ = outbox.send(.{ .Complete = .{ .text = &[_]u8{} } }) catch {};
                    }
                },
            }
        }
    }
};
