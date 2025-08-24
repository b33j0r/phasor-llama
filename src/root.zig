const std = @import("std");
const llama = @import("llama");

const actor = @import("actor.zig");
const channel = @import("channel.zig");
const responder = @import("responder.zig");

pub const Actor = actor.Actor;
pub const Channel = channel.Channel;
pub const Responder = responder.ResponderActor;
pub const Command = responder.Command;
pub const Result = responder.Result;
pub const createResponder = responder.createResponder;

// Force the semantic analyzer to see the submodules.
comptime {
    _ = actor;
    _ = channel;
}

pub const Model = llama.Model;
pub const Ctx = llama.Ctx;
pub const backendInit = llama.backendInit;
pub const backendFree = llama.backendFree;
