# Boot-time login screen: greetd running the Quickshell greeter in ./greeter,
# which looks like the Quickshell lock screen (quickshell/LockScreen.qml).
#
# Flow: greetd starts `cage` (a kiosk compositor that shows one window
# fullscreen) as the unprivileged `greeter` user; cage runs the Quickshell
# greeter; on a good password the greeter asks greetd to start the session
# (UWSM -> Hyprland, the "Hyprland (uwsm-managed)" session entry) and exits.
# Typing `root` as the username starts a root login shell on the text console
# instead (rootSessionCommand); `exit` there brings the greeter back.
#
# Palette and wallpaper: the greeter cannot read the user's home, so
# `greeter-sync` (desktop/greeter-sync.nix) publishes copies into sharedDir,
# which this module creates. Until the first sync it uses the wallpaper baked
# in below.
#
# Changing display managers: do NOT `nixos-rebuild switch` while logged in -
# that stops the old display manager (ending your session) and starts greetd on
# the same VT. Use `nixos-rebuild boot` and reboot.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:

let
  cfg = config.desktop.greeter;

  sharedDir = "/var/lib/quickshell-greeter";

  # Same image the desktop background and hyprlock use; shown by the greeter
  # until the user's own lock wallpaper has been published.
  fallbackWallpaper = ./wallpapers/shortcuts-latest.png;

  loginUsers = lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
  loginUser = lib.head loginUsers;

  # cage never configures libinput, and libinput leaves touchpad tapping off by
  # default, so a tap on the greeter's Restart / Shut down icons was no click
  # at all (Hyprland turns tapping on, which is why it works on the desktop).
  # The patch enables tap-to-click on touchpads; only the greeter uses this cage.
  cage = pkgs.cage.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./greeter/cage-tap-to-click.patch ];
    buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.libinput ];
  });

  startGreeter = pkgs.writeShellScript "start-quickshell-greeter" ''
    export QT_QPA_PLATFORM=wayland
    # Lets cage fall back to a software GL renderer on a machine/VM without
    # GPU acceleration; unused when real GL is available.
    export WLR_RENDERER_ALLOW_SOFTWARE=1
    export GREETER_USER=${lib.escapeShellArg loginUser}
    export GREETER_SESSION_CMD=${lib.escapeShellArg cfg.sessionCommand}
    export GREETER_ROOT_SESSION_CMD=${lib.escapeShellArg cfg.rootSessionCommand}
    export GREETER_SHARED_DIR=${sharedDir}
    # Absolute path: the Restart / Shut down buttons must not depend on PATH
    # inside the greetd session.
    export GREETER_SYSTEMCTL=${pkgs.systemd}/bin/systemctl
    export GREETER_FALLBACK_WALLPAPER=${fallbackWallpaper}
    # -m last: show the greeter on a single output. cage's default (extend)
    # stretches its one window across every monitor, so with an external
    # display the login screen is split half and half between them, and its
    # corner buttons can land outside the area either monitor shows.
    exec ${cage}/bin/cage -s -d -m last -- ${pkgs.quickshell}/bin/quickshell -p ${./greeter}
  '';
in
{
  options.desktop.greeter.sessionCommand = lib.mkOption {
    type = lib.types.str;
    # XDG_CURRENT_DESKTOP is "Hyprland:GNOME" on purpose: Electron/Chromium
    # apps only pick the Secret Service (gnome-keyring) when they recognise
    # the desktop, and otherwise warn "Your sign-in won't be saved on this
    # device". They accept a colon-separated list and use the first name they
    # know.
    default = "${config.programs.uwsm.package}/bin/uwsm start -e -D Hyprland:GNOME hyprland.desktop";
    description = ''
      Command (split on spaces, no quoting) that greetd runs as the user after
      a successful login. The default is the "Hyprland (uwsm-managed)"
      session entry's command, with GNOME added to XDG_CURRENT_DESKTOP so
      Chromium/Electron apps use the keyring.
    '';
  };

  options.desktop.greeter.rootSessionCommand = lib.mkOption {
    type = lib.types.str;
    default = "${utils.toShellPath config.users.users.root.shell} --login";
    defaultText = lib.literalExpression ''"''${root's login shell} --login"'';
    description = ''
      Command (split on spaces, no quoting) that greetd runs when `root` logs
      in: a login shell on the text console (the greeter's VT) instead of the
      desktop session - uwsm refuses to run as root, and root has no
      Hyprland/Quickshell config. `exit` returns to the login screen.
    '';
  };

  config = {
    assertions = [
      {
        assertion = loginUsers != [ ];
        message = "desktop/greeter.nix: no normal user is defined to log in as.";
      }
    ];

    services.greetd = {
      enable = true;
      settings.default_session.command = "${startGreeter}";
    };

    # The greeter's Restart / Shut down buttons run as the `greeter` user.
    # logind only allows that for an *active* session; state the permission
    # explicitly so the buttons do not depend on the session being active
    # (and never prompt, since the greeter has no polkit agent).
    # *-multiple-sessions: after a logout the user's session lingers
    # (KillUserProcesses=false), and logind then asks for that action instead.
    # *-ignore-inhibit: a leftover block inhibitor from such a session. Someone
    # at the login screen can hold the power button anyway.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (subject.user == "greeter" &&
            [ "org.freedesktop.login1.reboot",
              "org.freedesktop.login1.reboot-multiple-sessions",
              "org.freedesktop.login1.reboot-ignore-inhibit",
              "org.freedesktop.login1.power-off",
              "org.freedesktop.login1.power-off-multiple-sessions",
              "org.freedesktop.login1.power-off-ignore-inhibit" ].indexOf(action.id) >= 0) {
          return polkit.Result.YES;
        }
      });
    '';

    # Where greeter-sync (run as the user) drops theme.json and wallpaper for
    # the greeter to read: writable by the user, readable by everyone.
    systemd.tmpfiles.rules = [
      "d ${sharedDir} 0755 ${loginUser} ${config.users.users.${loginUser}.group} -"
    ];
  };
}
