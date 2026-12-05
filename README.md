# ZGSLD AGETTY

A small and simple terminal greeter for [zgsld](https://github.com/AshAmetrine/zgsld) with a familiar login prompt inspired by `agetty` and `/bin/login`.

## Preview

Run a preview with `zig build -Dpreview run`. It simulates login and password
change without using system credentials or starting a session.

## Installation

### NixOS

```nix
inputs.zgsld-agetty.url = "github:AshAmetrine/zgsld-agetty";
```

Import `zgsld-agetty.nixosModules.default` in your host's modules.

```nix
{ pkgs, ... }:
{
  services.zgsld-agetty = {
    enable = true;
    session.type = "tty";
    session.command = "${pkgs.bashInteractive}/bin/bash";
  };
}
```

You can also set `session.desktop` to an installed desktop ID such as `niri`.

### From source

#### Dependencies

- Zig 0.17.1
- pam (embedded daemon only)
- `scdoc` (optional: man pages)

Run `zig build` to build `zgsld-agetty`, or `zig build -Dembed_daemon=false` to
build `zgsld-agetty-greeter`. Find the executable in `zig-out/bin` or set an
installation prefix with `--prefix`.

## Usage

### Configuration

The default configuration file is `/etc/zgsld-agetty/config.ini`.

**Command**

This example starts a session using a command. `type` can be `tty` (the default), `wayland` or `x11`.

```ini
[session]
type = tty
command = /bin/sh
```

**Desktop ID**

This example starts a session by desktop ID.
The daemon must be able to find `niri.desktop` in one of its session directories.

```ini
[session]
desktop = niri
```

Run `zgsld-agetty` for the embedded daemon, or configure an external ZGSLD daemon to launch `zgsld-agetty-greeter`.

See `man zgsld-agetty` or `man zgsld-agetty-greeter` for command options.
