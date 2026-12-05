const std = @import("std");
const build_options = @import("build_options");
const zgsld = @import("zgsld-greeter");
const agetty = @import("greeter.zig");
const Config = @import("Config.zig");
const clap = @import("clap");

const log = std.log.scoped(.zgsld_agetty);

pub fn main(init: std.process.Init) !void {
    if (build_options.preview) return greeterMain(init);
    try zgsld.dispatch(init, .{
        .greeter = greeterMain,
        .daemon = .{ .run = daemonMain },
    });
}

fn greeterMain(init: std.process.Init) !void {
    const path = try parseArgs(init.gpa, init.io, init.minimal.args);
    var config_reader = Config.Reader.init(init.gpa);
    defer config_reader.deinit();
    const parsed = try loadConfig(&config_reader, init.io, path);

    var connector = if (build_options.preview)
        zgsld.Connector.Preview.init(.fromInit(&init), .{
            .preview = .password_change,
        })
    else
        zgsld.Connector.Zgsld.init(.fromInit(&init));
    defer connector.deinit();

    const connection = try connector.interface.connect(init.io);
    var greeter = try agetty.Greeter.init(
        init.gpa,
        connection,
        parsed.session,
    );
    try greeter.run(init.io);
}

fn daemonMain(init: std.process.Init) !void {
    const path = try parseArgs(init.gpa, init.io, init.minimal.args);
    var config_reader = Config.Reader.init(init.gpa);
    defer config_reader.deinit();
    const parsed = try loadConfig(&config_reader, init.io, path);

    var config: zgsld.embedded.Config = .{};
    if (parsed.greeter.user) |user| config.greeter.user = user;
    if (parsed.daemon.session_service_name) |name| config.session.service_name = name;
    config.session.logout_command = parsed.daemon.logout_command;
    if (parsed.greeter.service_name) |name| config.greeter.service_name = name;
    const session_dirs: []const zgsld.embedded.Config.SessionDir = &.{
        .{ .path = parsed.daemon.wayland_dir orelse "", .kind = .wayland },
        .{ .path = parsed.daemon.x11_dir orelse "", .kind = .x11 },
    };
    if (parsed.daemon.wayland_dir != null or parsed.daemon.x11_dir != null) {
        config.session.session_dirs = session_dirs;
    }
    var x11_argv: [4][]const u8 = undefined;
    if (build_options.x11_support) {
        if (parsed.x11.command orelse build_options.x11_cmd) |command| {
            if (command.len == 0) {
                config.x11.command = &.{};
            } else {
                const script = try init.arena.allocator().print("exec {s} \"$@\"", .{command});
                x11_argv = .{ "/bin/sh", "-c", script, "zgsld-x11" };
                config.x11.command = &x11_argv;
            }
        }
        if (parsed.x11.startup_timeout_seconds) |timeout| {
            config.x11.startup_timeout_seconds = timeout;
        }
    }
    config.vt = try zgsld.embedded.Config.Vt.parse(parsed.daemon.vt);
    try zgsld.embedded.run(.fromInit(&init), config);
}

fn loadConfig(reader: *Config.Reader, io: std.Io, path: []const u8) !Config {
    if (build_options.preview) return .{ .session = .{ .type = .tty, .command = ":" } };
    return Config.load(reader, io, path) catch |err| {
        log.err("Failed to load configuration '{s}': {t}", .{ path, err });
        return err;
    };
}

fn parseArgs(allocator: std.mem.Allocator, io: std.Io, args: std.process.Args) ![]const u8 {
    const params_text =
        \\-h, --help                Shows all commands.
        \\-v, --version             Shows the version of zgsld-agetty.
        \\-c, --config <str>        INI configuration file (default: /etc/zgsld-agetty/config.ini)
    ;

    const params = comptime clap.parseParamsComptime(params_text);
    var diag = clap.Diagnostic{};
    var res = clap.parse(clap.Help, &params, clap.parsers.default, args, .{
        .diagnostic = &diag,
        .allocator = allocator,
    }) catch |err| {
        diag.reportToFile(io, .stderr(), err) catch {};
        return err;
    };
    defer res.deinit();

    if (res.args.help != 0) {
        try clap.helpToFile(io, .stderr(), clap.Help, &params, .{});
        std.process.exit(0);
    }

    if (res.args.version != 0) {
        var stderr_buf: [1024]u8 = undefined;
        var stderr_writer = std.Io.File.stderr().writer(io, &stderr_buf);
        const stderr = &stderr_writer.interface;

        try stderr.writeAll("zgsld-agetty version " ++ build_options.version ++ "\n");
        try stderr.flush();
        std.process.exit(0);
    }

    const path = res.args.config orelse "/etc/zgsld-agetty/config.ini";
    // The embedded daemon launches the greeter from the greeter user's home.
    if (build_options.embed_daemon and !std.Io.Dir.path.isAbsolute(path)) {
        log.err("configuration paths must be absolute when using the embedded daemon", .{});
        return error.RelativeConfigPath;
    }
    return path;
}
