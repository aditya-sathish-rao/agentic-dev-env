# The machine's remote-access doors, declared as data that the health command reads.
#
# macOS switches Remote Login and Screen Sharing on in System Settings and records
# nothing readable about the result except the launchd job that the switch loads.
# So the expected state is declared here, written to /etc/remote-access.conf at
# activation, and read back by scripts/verify-mini.sh, which fails when the machine
# disagrees with it in either direction.
#
# Declaring is not managing. This module switches neither door: Screen Sharing's
# authorization lives in the authorization database rather than in a file
# nix-darwin owns, and the mini's Screen Sharing is the hand-made recovery path the
# host-split plan keeps for a machine whose SSH or vault is broken. A rebuild must
# not be able to shut that path without saying so, which is what the declaration
# plus the failing health check gives. See ADR-0018.
#
# Both default to closed: a door nobody opened cannot be forgotten about, and a
# machine that has one open by hand says so here.
{ config, lib, ... }:
let
  cfg = config.remoteAccess;
  state = on: if on then "on" else "off";
in
{
  options.remoteAccess = {
    remoteLogin = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Remote Login (sshd, launchd's com.openssh.sshd) is expected to be
        switched on. This declares the door; it does not switch it. The headless
        module enables sshd on a headless host, and `nix run .#verify-mini` fails
        when the machine disagrees with this value.
      '';
    };
    screenSharing = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Screen Sharing (launchd's com.apple.screensharing) is expected to be
        switched on. This declares the door; it does not switch it, because Screen
        Sharing's authorization is set outside nix-darwin. `nix run .#verify-mini`
        fails when the machine disagrees with this value.
      '';
    };
  };

  config.environment.etc."remote-access.conf".text = ''
    # The machine's declared remote-access doors. Written by
    # modules/darwin/remote-access.nix and read by scripts/verify-mini.sh.
    # `on` means the door is expected to be open, `off` that it is expected closed.
    remote-login ${state cfg.remoteLogin}
    screen-sharing ${state cfg.screenSharing}
  '';
}
