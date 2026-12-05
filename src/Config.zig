const std = @import("std");
const zigini = @import("zigini");
const Config = @This();

pub const SessionType = enum { x11, wayland, tty };
pub const Reader = zigini.Ini(Config);

pub const Session = struct {
    type: SessionType = .tty,
    command: []const u8 = "",
    desktop: ?[]const u8 = null,
};

session: Session = .{},
greeter: struct {
    user: ?[:0]const u8 = null,
    service_name: ?[:0]const u8 = null,
} = .{},
daemon: struct {
    vt: []const u8 = "current",
    session_service_name: ?[:0]const u8 = null,
    logout_command: ?[:0]const u8 = null,
    wayland_dir: ?[]const u8 = null,
    x11_dir: ?[]const u8 = null,
} = .{},
x11: struct {
    command: ?[]const u8 = null,
    startup_timeout_seconds: ?u32 = null,
} = .{},

pub fn load(reader: *Reader, io: std.Io, path: []const u8) !Config {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var file_reader = file.reader(io, &buffer);
    return reader.readToStruct(&file_reader.interface, .{ .comment_characters = "#" });
}
