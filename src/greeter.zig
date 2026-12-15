const std = @import("std");
const build_options = @import("build_options");
const c = @import("c");
const zgsld = @import("zgsld-greeter");
const ipc = zgsld.ipc;
const issue = @import("issue.zig");

const Config = @import("Config.zig");

pub const Greeter = struct {
    allocator: std.mem.Allocator,
    ipc_conn: *ipc.Connection,
    session: Config.Session,
    termios: c.struct_termios,

    pub fn init(
        allocator: std.mem.Allocator,
        ipc_conn: *ipc.Connection,
        session: Config.Session,
    ) !Greeter {
        return .{
            .allocator = allocator,
            .ipc_conn = ipc_conn,
            .session = session,
            .termios = try tcgetattr(std.posix.STDIN_FILENO),
        };
    }

    pub fn run(self: *Greeter, io: std.Io) !void {
        const capabilities = self.ipc_conn.capabilities;
        const desktop = if (capabilities.desktop_sessions) self.session.desktop else null;
        const supports_command = if (capabilities.custom_sessions) |custom|
            self.session.type != .x11 or custom.x11
        else
            false;
        if (desktop == null and (!supports_command or self.session.command.len == 0)) {
            std.log.err("No configured session is supported by the daemon", .{});
            return error.NoSupportedSession;
        }

        const shell_command = if (desktop == null)
            try self.allocator.print("exec {s}", .{self.session.command})
        else
            null;
        defer if (shell_command) |command| self.allocator.free(command);
        const session_argv: []const []const u8 = if (shell_command) |command|
            &.{ "/bin/sh", "-c", command }
        else
            &.{};
        const request: ipc.SessionRequest = if (desktop) |id|
            .{ .desktop = id }
        else
            .{ .custom = .{
                .session_type = if (self.session.type == .x11) .x11 else .command,
                .argv = session_argv,
            } };

        const terminal_signals = TerminalSignals.init(self.termios);
        defer terminal_signals.deinit();

        const original_termios = self.termios;
        defer self.setTermios(original_termios) catch {};
        if (!build_options.preview) {
            var termios = original_termios;
            termios.c_lflag &= ~@as(c.tcflag_t, c.ISIG);
            try self.setTermios(termios);
        }

        var stdout_buf: [512]u8 = undefined;
        var stdin_buf: [512]u8 = undefined;
        defer std.crypto.secureZero(u8, &stdin_buf);
        var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
        var stdin_reader = std.Io.File.stdin().reader(io, &stdin_buf);
        const io_handles: IoHandles = .{
            .stdin = &stdin_reader.interface,
            .stdout = &stdout_writer.interface,
        };

        var hostname_buf: [std.posix.HOST_NAME_MAX]u8 = undefined;
        const hostname = try std.posix.gethostname(&hostname_buf);

        // Clear the terminal
        try io_handles.stdout.writeAll("\x1b[2J\x1b[H");

        try issue.writeIssue(self.allocator, io, io_handles.stdout);

        while (true) {
            while (!(try self.tryAuth(io, io_handles, hostname))) {}

            if (request == .custom) {
                try self.ipc_conn.writeEvent(io, &.{
                    .set_session_env = .{
                        .key = "XDG_SESSION_TYPE",
                        .value = @tagName(self.session.type),
                    },
                });
            }
            try self.ipc_conn.writeEvent(io, &.{ .start_session = request });

            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            defer arena.deinit();
            const event = try self.ipc_conn.readEvent(io, arena.allocator());
            switch (event) {
                .session_accepted => return,
                .err => |info| {
                    std.log.err("Session rejected ({t}): {s}", .{ info.code, info.message });
                    try self.ipc_conn.writeEvent(io, &.login_cancel);
                    const reply = try self.ipc_conn.readEvent(io, arena.allocator());
                    switch (reply) {
                        .login_cancelled => {},
                        else => return error.UnexpectedEvent,
                    }
                },
                else => return error.UnexpectedEvent,
            }
        }
    }

    fn tryAuth(self: *Greeter, io: std.Io, io_handles: IoHandles, hostname: []const u8) !bool {
        const username_raw = try io_handles.prompt("{s} login: ", .{hostname});
        if (username_raw.len == 0) return false;
        const username_z = try self.allocator.dupeSentinel(u8, username_raw, 0);
        defer self.allocator.free(username_z);

        try self.ipc_conn.writeEvent(io, &.{
            .start_auth = .{
                .user = username_z,
            },
        });

        const original_termios = self.termios;
        defer self.setTermios(original_termios) catch {};

        while (true) {
            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            defer arena.deinit();
            const event = try self.ipc_conn.readEvent(io, arena.allocator());
            switch (event) {
                .auth_message => |info| {
                    const prefix = if (info.is_error) "error: " else "";
                    try io_handles.stdout.print("\n{s}{s}\n", .{ prefix, info.message });
                    try io_handles.stdout.flush();
                },
                .auth_prompt => |req| {
                    try self.setEcho(req.echo);

                    const user_input = try io_handles.prompt("{s}", .{req.message});
                    defer std.crypto.secureZero(u8, user_input);

                    const resp_event = ipc.Event{ .auth_response = user_input };
                    try self.ipc_conn.writeEvent(io, &resp_event);
                },
                .auth_result => |result| {
                    if (result == .success) return true;
                    try io_handles.stdout.writeAll("\nLogin incorrect\n");
                    return false;
                },
                else => return error.UnexpectedEvent,
            }
        }
    }

    fn setEcho(self: *Greeter, echo: bool) !void {
        if ((self.termios.c_lflag & c.ECHO != 0) == echo) return;
        var termios = self.termios;
        if (echo) {
            termios.c_lflag |= c.ECHO;
        } else {
            termios.c_lflag &= ~@as(c.tcflag_t, c.ECHO);
        }
        termios.c_lflag |= c.ECHONL;
        try self.setTermios(termios);
    }

    fn setTermios(self: *Greeter, termios: c.struct_termios) !void {
        // Only local flags change while the greeter runs.
        if (self.termios.c_lflag == termios.c_lflag) return;
        try tcsetattr(std.posix.STDIN_FILENO, termios);
        self.termios = termios;
    }
};

// Use libc's header layout. Zig 0.17's std.posix.termios is too small for glibc.
fn tcgetattr(fd: std.posix.fd_t) std.posix.TermiosGetError!c.struct_termios {
    var termios = std.mem.zeroes(c.struct_termios);
    while (true) {
        switch (std.posix.errno(c.tcgetattr(fd, &termios))) {
            .SUCCESS => return termios,
            .INTR => continue,
            .BADF => unreachable,
            .NOTTY => return error.NotATerminal,
            else => |err| return std.posix.unexpectedErrno(err),
        }
    }
}

fn tcsetattr(fd: std.posix.fd_t, termios: c.struct_termios) std.posix.TermiosSetError!void {
    while (true) {
        switch (std.posix.errno(c.tcsetattr(fd, c.TCSAFLUSH, &termios))) {
            .SUCCESS => return,
            .INTR => continue,
            .BADF, .INVAL => unreachable,
            .NOTTY => return error.NotATerminal,
            .IO => return error.ProcessOrphaned,
            else => |err| return std.posix.unexpectedErrno(err),
        }
    }
}

const TerminalSignals = struct {
    const signals = [_]std.posix.SIG{ .INT, .TERM, .HUP, .QUIT };
    var original_termios: c.struct_termios = undefined;

    previous: [signals.len]std.posix.Sigaction,

    fn init(termios: c.struct_termios) TerminalSignals {
        original_termios = termios;
        var self: TerminalSignals = undefined;
        const action: std.posix.Sigaction = .{
            .handler = .{ .handler = handleSignal },
            .mask = std.posix.sigfillset(),
            .flags = 0,
        };
        for (signals, &self.previous) |sig, *previous| {
            std.posix.sigaction(sig, &action, previous);
        }
        return self;
    }

    fn deinit(self: *const TerminalSignals) void {
        for (signals, &self.previous) |sig, *previous| {
            std.posix.sigaction(sig, previous, null);
        }
    }

    fn handleSignal(sig: std.posix.SIG) callconv(.c) void {
        // Avoid error tracing inside the signal handler.
        _ = c.tcflush(std.posix.STDIN_FILENO, c.TCIFLUSH);
        _ = c.tcsetattr(std.posix.STDIN_FILENO, c.TCSANOW, &original_termios);
        const action: std.posix.Sigaction = .{
            .handler = .{ .handler = std.posix.SIG.DFL },
            .mask = std.posix.sigemptyset(),
            .flags = 0,
        };
        std.posix.sigaction(sig, &action, null);
        // The signal is blocked until this handler returns.
        if (std.c.raise(sig) != 0) std.c._exit(@intCast(128 + @backingInt(sig)));
    }
};

const IoHandles = struct {
    stdin: *std.Io.Reader,
    stdout: *std.Io.Writer,

    fn prompt(self: IoHandles, comptime fmt: []const u8, args: anytype) ![]u8 {
        while (true) {
            try self.stdout.print(fmt, args);
            try self.stdout.flush();

            var too_long = false;
            while (true) {
                const line = (self.stdin.takeDelimiter('\n') catch |err| switch (err) {
                    error.StreamTooLong => {
                        too_long = true;
                        std.crypto.secureZero(u8, self.stdin.buffered());
                        self.stdin.tossBuffered();
                        continue;
                    },
                    else => return err,
                }) orelse return error.EndOfStream;
                if (!too_long) return line;

                std.crypto.secureZero(u8, line);
                try self.stdout.writeAll("\nInput too long. Please try again.\n");
                break;
            }
        }
    }
};
