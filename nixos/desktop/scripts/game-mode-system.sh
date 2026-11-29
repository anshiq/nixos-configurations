# game-mode-system on | off | status
# The root half of game mode, run through pkexec by `game-mode` (polkit action
# org.nixos.game-mode, desktop/game-mode.nix). Takes no other input.
#
#   on   remember the current CPU governor and which maintenance timers/daemons
#        are active, then: governor "performance", stop those timers and fwupd.
#   off  put back exactly what `on` recorded, nothing else.
#
# The AMD GPU performance level is deliberately left on "auto": forcing it to
# "high" on this Raven APU hung the GPU (amdgpu "ring gfx timeout", failed
# reset, frozen screen) seconds after a game started. "auto" still clocks up
# to the top level under load.
#
# The state lives in /run (tmpfs): a reboot restores every setting by itself,
# and nothing here is written to disk.

state_dir=/run/game-mode
state="$state_dir/system.json"

# Background maintenance that can kick in mid-game (disk-heavy or CPU-heavy).
# nix-daemon itself is left alone: stopping it would kill a running build.
timers=(nix-gc.timer nix-optimise.timer fstrim.timer fwupd-refresh.timer logrotate.timer)
daemons=(fwupd.service)

if [ "$(id -u)" -ne 0 ]; then
  echo "game-mode-system: must run as root (use: game-mode on|off)" >&2
  exit 1
fi

governors() {
  for f in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_governor; do
    [ -e "$f" ] || continue
    printf '%s\t%s\n' "$f" "$(cat "$f")"
  done | jq -Rn '[inputs | split("\t") | {path: .[0], value: .[1]}]'
}

active_units() {
  for u in "$@"; do
    if systemctl is-active --quiet "$u"; then printf '%s\n' "$u"; fi
  done | jq -Rn '[inputs]'
}

# Write a sysfs value, tolerating knobs the kernel refuses.
put() {
  { printf '%s' "$2" > "$1"; } 2>/dev/null || echo "game-mode-system: could not set $1 to $2" >&2
}

case "${1:-}" in
  on)
    if [ -e "$state" ]; then
      echo "game-mode-system: already on"
      exit 0
    fi
    install -d -m 0755 "$state_dir"
    jq -n \
      --argjson governors "$(governors)" \
      --argjson timers "$(active_units "${timers[@]}")" \
      --argjson daemons "$(active_units "${daemons[@]}")" \
      '{governors: $governors, timers: $timers, daemons: $daemons}' > "$state.tmp"
    mv -f "$state.tmp" "$state"
    chmod 0644 "$state"

    while IFS= read -r f; do
      if grep -qw performance "$(dirname "$f")/scaling_available_governors" 2>/dev/null; then
        put "$f" performance
      fi
    done < <(jq -r '.governors[].path' "$state")
    while IFS= read -r u; do
      systemctl stop "$u" || echo "game-mode-system: could not stop $u" >&2
    done < <(jq -r '.timers[], .daemons[]' "$state")
    echo "game-mode-system: on"
    ;;

  off)
    if [ ! -e "$state" ]; then
      echo "game-mode-system: already off"
      exit 0
    fi
    while IFS=$'\t' read -r f v; do put "$f" "$v"; done < <(jq -r '.governors[] | [.path, .value] | @tsv' "$state")
    # fwupd is D-Bus activated: it comes back by itself when asked for, so
    # only the timers are started again.
    while IFS= read -r u; do
      systemctl start "$u" || echo "game-mode-system: could not start $u" >&2
    done < <(jq -r '.timers[]' "$state")
    rm -f "$state"
    echo "game-mode-system: off"
    ;;

  status)
    if [ -e "$state" ]; then echo on; else echo off; fi
    ;;

  *)
    echo "usage: game-mode-system on | off | status" >&2
    exit 1
    ;;
esac
