const std = @import("std");

// Resources

pub const ChatParticipant = struct {
    id: u64,
    name: []const u8,
    kind: enum { User, Bot },
};

pub const Chat = struct {
    id: u64,
    participants: std.AutoArrayHashMapUnmanaged(u64, ChatParticipant) = .empty,
    messages: std.ArrayListUnmanaged(ChatMessage) = .empty,
};

pub const ChatMessage = struct {};

// Components
