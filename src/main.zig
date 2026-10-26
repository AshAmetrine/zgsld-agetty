const std = @import("std");
const build_options = @import("build_options");
const zgsld_mod = @import("zgsld");
const ZgsldConfig = zgsld_mod.Config;
const Zgsld = zgsld_mod.Zgsld;
const greeter_mod = @import("greeter.zig");
const Greeter = greeter_mod.Greeter;
const Config = @import("Config.zig");
const clap = @import("clap");

const log = std.log.scoped(.zgsld_agetty);

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;

    if (!build_options.standalone and !build_options.preview and !init.environ_map.contains("ZGSLD_SOCK")) {
        _ = try parseArgs(allocator, init.io, init.minimal.args);

        log.err("This greeter should be run by zgsld", .{});
        std.process.exit(1);
    }

    const zgsld = Zgsld.init(.{
        .process = .fromInit(init),
        .vtable = &.{
            .run = run,
            .configure = configure,
        },
    });

    if (build_options.preview) {
        try zgsld.runPreview(.{
            .authenticate_steps = &zgsld_mod.preview.password_auth_steps,
            .post_auth_steps = &zgsld_mod.preview.change_auth_token_steps,
        });
    } else {
        try zgsld.run();
    }
}

fn run(ctx: Zgsld.GreeterContext) !void {
    var config_reader = Config.Reader.init(ctx.process.gpa);
    defer config_reader.deinit();
    const config = try loadConfig(&config_reader, ctx.process.io, ctx.process.args);

    var greeter = try Greeter.init(
        ctx.process.gpa,
        ctx.ipc,
        config.session.command,
        config.session.type,
    );
    try greeter.run(ctx.process.io);
}

fn configure(ctx: Zgsld.ConfigureContext) !void {
    if (!build_options.standalone) unreachable;

    var config_reader = Config.Reader.init(ctx.process.gpa);
    defer config_reader.deinit();
    const parsed = try loadConfig(&config_reader, ctx.process.io, ctx.process.args);

    const arena_allocator = ctx.arena_allocator;

    if (parsed.greeter.user) |user| {
        ctx.config.greeter.user = try arena_allocator.dupe(u8, user);
    }
    if (parsed.session.service_name) |name| {
        ctx.config.session.service_name = try arena_allocator.dupe(u8, name);
    }
    if (parsed.greeter.service_name) |name| {
        ctx.config.greeter.service_name = try arena_allocator.dupe(u8, name);
    }
    if (build_options.x11_support) {
        if (parsed.x11.command) |cmd| {
            ctx.config.x11.command = try arena_allocator.dupe(u8, cmd);
        }
    }
    ctx.config.vt = try ZgsldConfig.Vt.parse(parsed.daemon.vt);
}

fn loadConfig(reader: *Config.Reader, io: std.Io, args: std.process.Args) !Config {
    const path = try parseArgs(reader.arena.child_allocator, io, args);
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
    // The standalone daemon launches the greeter from the greeter user's home.
    if (build_options.standalone and !std.fs.path.isAbsolute(path)) {
        log.err("Standalone configuration paths must be absolute", .{});
        return error.RelativeConfigPath;
    }
    return path;
}
