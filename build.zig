const std = @import("std");
const build_zon = @import("build.zig.zon");
const Translator = @import("translate_c").Translator;

pub fn build(b: *std.Build) !void {
    const sem_ver = try std.SemanticVersion.parse(build_zon.version);
    const version_str = try getVersionStr(b, sem_ver);

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const embed_daemon = b.option(bool, "embed_daemon", "Build greeter with embedded daemon") orelse true;
    const preview = b.option(bool, "preview", "Preview build") orelse false;
    const x11_support = b.option(bool, "x11", "Enable X11 session support") orelse true;
    const x11_cmd = b.option([]const u8, "x11_cmd", "X server command (default: /bin/X)");

    const translate_c = b.dependency("translate_c", .{});
    const translator: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/c.h"),
        .target = target,
        .optimize = optimize,
    });

    const zgsld = b.dependency("zgsld", .{
        .target = target,
        .optimize = optimize,
        .embed_daemon = embed_daemon,
        .x11 = x11_support,
    });
    const clap = b.dependency("clap", .{ .target = target, .optimize = optimize });

    const zigini = b.dependency("zigini", .{});

    const build_options = b.addOptions();
    build_options.addOption([]const u8, "version", version_str);
    build_options.addOption(bool, "embed_daemon", embed_daemon);
    build_options.addOption(bool, "preview", preview);
    build_options.addOption(bool, "x11_support", x11_support);
    build_options.addOption(?[]const u8, "x11_cmd", x11_cmd);
    const build_options_mod = build_options.createModule();

    const exe = b.addExecutable(.{
        .name = if (embed_daemon) "zgsld-agetty" else "zgsld-agetty-greeter",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "zgsld-greeter", .module = zgsld.module("greeter") },
                .{ .name = "zigini", .module = zigini.module("zigini") },
                .{ .name = "build_options", .module = build_options_mod },
                .{ .name = "clap", .module = clap.module("clap") },
                .{ .name = "c", .module = translator.mod },
            },
            .link_libc = true,
        }),
    });

    b.installArtifact(exe);

    const man_pages = b.option(
        enum { auto, enabled, disabled },
        "man-pages",
        "Generate and install the man page (default: auto)",
    ) orelse .auto;
    if (man_pages != .disabled) {
        if (b.findProgram(.{ .names = &.{"scdoc"} })) |program| {
            const man_section = if (embed_daemon) "8" else "1";
            const man_name = b.fmt("{s}.{s}", .{ exe.name, man_section });
            const scdoc = b.addSystemCommand(&.{program});
            scdoc.setStdIn(.{ .lazy_path = b.path(b.fmt("man/{s}.scd", .{man_name})) });
            const man = b.addInstallFile(
                scdoc.captureStdOut(.{ .basename = man_name }),
                b.fmt("share/man/man{s}/{s}", .{ man_section, man_name }),
            );
            b.getInstallStep().dependOn(&man.step);
        } else if (man_pages == .enabled) {
            const fail = b.addFail("scdoc is required when -Dman-pages=enabled");
            b.getInstallStep().dependOn(&fail.step);
        }
    }

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.addPassthruArgs();

    const test_step = b.step("test", "Run unit tests");
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "zgsld", .module = zgsld.module("greeter") },
                .{ .name = "zigini", .module = zigini.module("zigini") },
                .{ .name = "build_options", .module = build_options_mod },
            },
            .link_libc = true,
        }),
    });
    const run_tests = b.addRunArtifact(tests);
    test_step.dependOn(&run_tests.step);

    const fmt_step = b.step("fmt", "Format source files");
    const fmt_cmd = b.addFmt(.{ .paths = b.pathList(&.{ "build.zig", "build.zig.zon", "src" }) });
    fmt_step.dependOn(&fmt_cmd.step);
}

fn getVersionStr(b: *std.Build, version: std.SemanticVersion) ![]const u8 {
    const version_str = b.fmt("{d}.{d}.{d}", .{ version.major, version.minor, version.patch });

    const git_describe_raw = switch (b.runFallible(&[_][]const u8{
        "git",
        "-C",
        b.root.root_dir.path orelse ".",
        "describe",
        "--match",
        "*.*.*",
        "--tags",
    }, .{ .stderr_behavior = .ignore })) {
        .success => |stdout| stdout,
        else => return version_str,
    };
    var git_describe = std.mem.trim(u8, git_describe_raw, " \n\r");
    git_describe = std.mem.trimStart(u8, git_describe, "v");

    switch (std.mem.count(u8, git_describe, "-")) {
        0 => {
            if (!std.mem.eql(u8, version_str, git_describe)) {
                std.debug.print("version '{s}' does not match git tag: '{s}'\n", .{ version_str, git_describe });
                std.process.exit(1);
            }
            return version_str;
        },
        2 => {
            // Untagged development build (e.g. 0.10.0-dev.2025+ecf0050a9).
            var it = std.mem.splitScalar(u8, git_describe, '-');
            const tagged_ancestor = std.mem.trimStart(u8, it.first(), "v");
            const commit_height = it.next().?;
            const commit_id = it.next().?;

            const ancestor_ver = try std.SemanticVersion.parse(tagged_ancestor);
            if (version.order(ancestor_ver) != .gt) {
                std.debug.print("version '{f}' must be greater than tagged ancestor '{f}'\n", .{ version, ancestor_ver });
                std.process.exit(1);
            }

            // Check that the commit hash is prefixed with a 'g' (a Git convention).
            if (commit_id.len < 1 or commit_id[0] != 'g') {
                std.debug.print("Unexpected `git describe` output: {s}\n", .{git_describe});
                return version_str;
            }

            // The version is reformatted in accordance with the https://semver.org specification.
            return b.fmt("{s}-dev.{s}+{s}", .{ version_str, commit_height, commit_id[1..] });
        },
        else => {
            std.debug.print("Unexpected `git describe` output: {s}\n", .{git_describe});
            return version_str;
        },
    }
}
