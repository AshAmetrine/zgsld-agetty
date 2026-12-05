ZGSLD-AGETTY(8) "https://github.com/ashametrine/zgsld-agetty"

# NAME

zgsld-agetty - a simple display manager

# SYNOPSIS

*zgsld-agetty* [_options_]

# DESCRIPTION

*zgsld-agetty* runs the ZGSLD daemon and terminal greeter from one executable.
The greeter prompts for login credentials, and the daemon starts the configured
session after authentication.

# OPTIONS

*-c*, *--config* _path_
	Read the INI configuration from _path_. The path must be absolute.

*-h*, *--help*
	Print usage information and exit.

*-v*, *--version*
	Print the version and exit.

# FILES

_/etc/zgsld-agetty/config.ini_
	Default INI configuration file.
