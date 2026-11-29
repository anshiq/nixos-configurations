# Game mode, system side: the setuid pkexec wrapper and a polkit action for
# the root half of `game-mode` (desktop/scripts/game-mode-system.sh: CPU
# governor, maintenance timers; the GPU level is left on auto). The user command and the
# settings-app page live in desktop/home.nix and desktop/settings-app/.
#
# NixOS 26.11 no longer installs the setuid pkexec wrapper by default; it is
# turned on here so the settings app can ask for the password through the
# session's polkit agent (hyprpolkitagent).
{ pkgs, ... }:

let
  scripts = import ./scripts { inherit pkgs; };
  helper = "${scripts.game-mode-system}/bin/game-mode-system";

  # A dedicated action (instead of the generic org.freedesktop.policykit.exec)
  # for a clearer prompt and auth_admin_keep: the password is still required,
  # but `game-mode off` within ~5 minutes of `on` does not ask again. It only
  # covers this one store path.
  policy = pkgs.writeTextDir "share/polkit-1/actions/org.nixos.game-mode.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC
     "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
     "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
      <action id="org.nixos.game-mode">
        <description>Game mode</description>
        <message>Game mode needs your password to change CPU and system maintenance settings.</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin_keep</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">${helper}</annotate>
      </action>
    </policyconfig>
  '';
in
{
  security.polkit.enablePkexecWrapper = true;
  environment.systemPackages = [ policy ];
}
