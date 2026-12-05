{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.services.zgsld-agetty;
  tty = "tty${toString cfg.vt}";
  x11Support = cfg.package.x11Support or true;
  desktopSession = cfg.session.desktop != null;
  commandUsesX11 = !desktopSession && cfg.session.type == "x11";
  x11Desktops = x11Support && config.services.xserver.enable;
  desktops = config.services.displayManager.sessionData.desktops;
  xserver = config.services.xserver.displayManager;
  # NixOS supplies shell fragments; zgsld supplies the display number itself.
  x11Args = lib.filter (arg: builtins.match ":[0-9]+" arg == null) xserver.xserverArgs;
  x11Command = lib.concatStringsSep " " ([ (lib.escapeShellArg xserver.xserverBin) ] ++ x11Args);
  configFile = (pkgs.formats.ini { }).generate "zgsld-agetty.ini" (
    {
      daemon = {
        vt = toString cfg.vt;
        session_service_name = "zgsld-agetty";
      }
      // lib.optionalAttrs desktopSession {
        wayland_dir = "${desktops}/share/wayland-sessions";
      }
      // lib.optionalAttrs (desktopSession && x11Desktops) {
        x11_dir = "${desktops}/share/xsessions";
      }
      // lib.optionalAttrs (cfg.session.logoutCommand != null) {
        logout_command = cfg.session.logoutCommand;
      };
      greeter = {
        user = cfg.greeterUser;
        service_name = "zgsld-agetty-greeter";
      };
      session =
        lib.optionalAttrs (cfg.session.command != null) {
          command = cfg.session.command;
          type = cfg.session.type;
        }
        // lib.optionalAttrs desktopSession {
          desktop = cfg.session.desktop;
        };
    }
    // lib.optionalAttrs ((commandUsesX11 && x11Support) || (desktopSession && x11Desktops)) {
      x11.command = x11Command;
      x11.startup_timeout_seconds = cfg.x11.startupTimeoutSeconds;
    }
  );
in
{
  options.services.zgsld-agetty = {
    enable = lib.mkEnableOption "the standalone zgsld terminal greeter and session manager";

    package = lib.mkOption {
      type = lib.types.package;
      description = "Standalone zgsld-agetty package to run.";
    };

    vt = lib.mkOption {
      type = lib.types.ints.between 1 63;
      default = 1;
      description = "VT to use for the greeter and user sessions.";
    };

    x11.startupTimeoutSeconds = lib.mkOption {
      type = lib.types.ints.between 1 4294967295;
      default = 10;
      description = "Maximum time in seconds to wait for the X server to become ready.";
    };

    greeterUser = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "greeter";
      description = "System user that runs the greeter.";
    };

    session = {
      command = lib.mkOption {
        type = lib.types.nullOr lib.types.nonEmptyStr;
        default = null;
        example = lib.literalExpression ''"''${pkgs.sway}/bin/sway"'';
        description = "Session command to run after successful authentication.";
      };

      desktop = lib.mkOption {
        type = lib.types.nullOr lib.types.nonEmptyStr;
        default = null;
        example = "niri";
        description = "Desktop session ID without the .desktop extension.";
      };

      logoutCommand = lib.mkOption {
        type = lib.types.nullOr lib.types.nonEmptyStr;
        default = null;
        description = "Command to run as the session user after the session ends.";
      };

      type = lib.mkOption {
        type = lib.types.enum [
          "tty"
          "wayland"
          "x11"
        ];
        default = "tty";
        description = "Type of user session to start when session.command is set.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = desktopSession || cfg.session.command != null;
        message = "Set session.desktop or session.command under services.zgsld-agetty.";
      }
      {
        assertion = cfg.package.embed-daemon or true;
        message = "services.zgsld-agetty requires a standalone package.";
      }
      {
        assertion = !commandUsesX11 || x11Support;
        message = "services.zgsld-agetty.session.type = \"x11\" requires an X11-enabled package.";
      }
      {
        assertion = !commandUsesX11 || config.services.xserver.enable;
        message = "services.zgsld-agetty.session.type = \"x11\" requires services.xserver.enable = true.";
      }
    ];

    services.displayManager.enable = lib.mkDefault true;
    services.xserver.displayManager.lightdm.enable = false;
    systemd.defaultUnit = "graphical.target";
    systemd.services."autovt@${tty}".enable = false;

    users.users.${cfg.greeterUser} = {
      isSystemUser = true;
      group = cfg.greeterUser;
    };
    users.groups.${cfg.greeterUser} = { };

    security.pam.services = {
      zgsld-agetty = {
        startSession = true;
        enableGnomeKeyring = lib.mkDefault config.services.gnome.gnome-keyring.enable;
      };
      zgsld-agetty-greeter = {
        startSession = true;
        setLoginUid = false;
        unixAuth = false;
      };
    };

    systemd.services.zgsld-agetty = {
      description = "Standalone zgsld terminal greeter and session manager";
      aliases = [ "display-manager.service" ];
      wantedBy = [ "graphical.target" ];
      wants = [ "systemd-user-sessions.service" ];
      after = [
        "systemd-user-sessions.service"
        "getty@${tty}.service"
        "plymouth-quit-wait.service"
      ];
      conflicts = [ "getty@${tty}.service" ];
      restartIfChanged = false;
      serviceConfig = {
        Type = "idle";
        ExecStart = utils.escapeSystemdExecArgs [
          (lib.getExe cfg.package)
          "--config"
          configFile
        ];
        Restart = "on-failure";
        RestartSec = "1s";
      };
    };
  };
}
