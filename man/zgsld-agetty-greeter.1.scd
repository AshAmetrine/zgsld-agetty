zgsld-agetty-greeter(1)

# NAME

zgsld-agetty-greeter - terminal greeter for a separate ZGSLD daemon

# SYNOPSIS

*zgsld-agetty-greeter* [_options_]

# DESCRIPTION

Configure ZGSLD to launch *zgsld-agetty-greeter*. The greeter prompts for login
credentials and connects to the daemon for authentication and session launch.

# OPTIONS

*-c*, *--config* _path_
	Read the INI configuration from _path_.

*-h*, *--help*
	Print usage information and exit.

*-v*, *--version*
	Print the version and exit.

# FILES

_/etc/zgsld-agetty/config.ini_
	Default INI configuration file.
