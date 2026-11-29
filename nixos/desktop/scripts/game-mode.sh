# game-mode on [--freeze UNIT]... | off | status [--json] | preview --json
#
# Frees CPU and RAM for gaming, and puts everything back afterwards.
#
#   on      1. root half (game-mode-system, through pkexec: one password
#              prompt): CPU governor "performance" (GPU left on auto), maintenance
#              timers (nix-gc, nix-optimise, fstrim, fwupd-refresh, logrotate)
#              and fwupd stopped. Cancelling the prompt changes nothing.
#           2. stop the running Docker containers, then the rootless daemon
#           3. stop background user services (KDE Connect, speech-dispatcher,
#              gvfs volume monitors)
#           4. Hyprland: animations off (and blur/shadow, if they were on)
#           5. freeze the app scopes named with --freeze (none by default);
#              Hyprland's "app not responding" dialog is off while they are
#   off     undo exactly what `on` recorded (same containers started again,
#           same services, apps thawed, Hyprland options and root settings
#           restored).
#   status  on/off; --json for the settings app.
#   preview --json: what `on` would touch right now, with memory use, and the
#           app scopes that can be frozen.
#
# State: $XDG_RUNTIME_DIR/game-mode.json (gone on logout/reboot, like every
# change made here). The root half keeps its own in /run/game-mode/.
#
# Set by the Nix wrapper (desktop/scripts/default.nix):
#   system_helper  store path of game-mode-system

runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
state="$runtime/game-mode.json"
system_state=/run/game-mode/system.json
pkexec=/run/wrappers/bin/pkexec
export DOCKER_HOST="${DOCKER_HOST:-unix://$runtime/docker.sock}"

# Background user services stopped while on (matched against running units).
service_patterns=(
  'app-org.kde.kdeconnect.daemon@*.service'
  'speech-dispatcher.service'
  'gvfs-*-volume-monitor.service'
)

say() { printf 'game-mode: %s\n' "$*"; }
warn() { printf 'game-mode: %s\n' "$*" >&2; }

# ---- inspection -------------------------------------------------------------

docker_active() { systemctl --user is-active --quiet docker.service; }

# [{id, name}] of running containers ([] when the daemon is down).
running_containers() {
  if docker_active; then
    timeout 15 docker ps --no-trunc --format '{{.ID}}\t{{.Names}}' 2>/dev/null || true
  fi | jq -Rn '[inputs | select(. != "") | split("\t") | {id: .[0], name: .[1]}]'
}

running_services() {
  systemctl --user list-units --type=service --state=running --plain --no-legend --no-pager "${service_patterns[@]}" 2>/dev/null |
    awk '{print $1}' | jq -Rn '[inputs | select(. != "")]'
}

# The scope this script runs in (the settings app's own, when it calls us):
# never offered for freezing.
own_scope() {
  sed -n 's|^0::.*/||p' /proc/self/cgroup
}

# [{unit, name}] of graphical app scopes (app-*.scope) that can be frozen.
app_scopes() {
  local own
  own=$(own_scope)
  systemctl --user list-units --type=scope --state=running --plain --no-legend --no-pager 'app-*.scope' 2>/dev/null |
    awk '{print $1}' | { grep -vxF "$own" || true; } |
    jq -Rn '[inputs | select(. != "") | {
      unit: .,
      name: (sub("^app-"; "") | sub("\\.scope$"; "") | sub("-[0-9]+$"; "")
             | if test("^ghostty-surface") then "Ghostty terminal"
               else (split(".") | last) end)
    }]' || echo '[]'
}

# {unit: bytes} for the given units.
memory_of() {
  [ $# -gt 0 ] || { echo '{}'; return; }
  systemctl --user show -p Id,MemoryCurrent --no-pager -- "$@" 2>/dev/null |
    awk -F= '/^Id=/{id=$2} /^MemoryCurrent=/{if ($2 ~ /^[0-9]+$/ && $2 < 1e18) print id "\t" $2}' |
    jq -Rn '[inputs | split("\t") | {key: .[0], value: (.[1] | tonumber)}] | from_entries'
}

hypr_bool() {
  hyprctl getoption "$1" -j 2>/dev/null | jq -r 'if has("bool") then .bool else (.int // empty) end' 2>/dev/null || true
}

hypr_set() {
  hyprctl eval "hl.config({ $1 })" >/dev/null 2>&1 || warn "could not set Hyprland option: $1"
}

user_on() { [ -e "$state" ] && [ "$(jq -r '.user // false' "$state" 2>/dev/null)" = true ]; }
system_on() { [ -e "$system_state" ]; }

status_json() {
  local user=false system=false
  user_on && user=true
  system_on && system=true
  if [ -e "$state" ] && [ "$user" = true ]; then
    jq -c --argjson system "$system" '{
      on: true, user: true, system: $system, since: .since,
      containers: [.docker.containers[].name], services: .services, frozen: .frozen
    }' "$state"
  else
    jq -cn --argjson system "$system" '{
      on: $system, user: false, system: $system, since: null,
      containers: [], services: [], frozen: []
    }'
  fi
}

preview_json() {
  local containers services apps units mem docker_mem=0
  containers=$(running_containers)
  services=$(running_services)
  apps=$(app_scopes)
  mapfile -t units < <(
    jq -r '.[]' <<<"$services"
    jq -r '.[].unit' <<<"$apps"
    systemctl --user list-units --type=scope --state=running --plain --no-legend --no-pager 'docker-*.scope' 2>/dev/null | awk '{print $1}'
    echo docker.service
  )
  mem=$(memory_of "${units[@]}")
  docker_mem=$(jq '[to_entries[] | select(.key | test("^docker[-.]")) | .value] | add // 0' <<<"$mem")
  jq -cn \
    --argjson containers "$containers" --argjson services "$services" \
    --argjson apps "$apps" --argjson mem "$mem" --argjson docker_mem "$docker_mem" \
    --argjson docker "$(docker_active && echo true || echo false)" \
    --argjson pkexec "$([ -x "$pkexec" ] && echo true || echo false)" \
    '{
      docker: {active: $docker, containers: [$containers[].name], memory: $docker_mem},
      services: [$services[] | {unit: ., memory: ($mem[.] // 0)}],
      apps: [$apps[] | . + {memory: ($mem[.unit] // 0)}],
      pkexec: $pkexec
    }'
}

# ---- on ---------------------------------------------------------------------

turn_on() {
  local freeze=("$@") u
  if user_on; then
    say "already on"
    return 0
  fi

  # Validate the requested scopes against what is really there before
  # asking for a password.
  local allowed
  allowed=$(app_scopes)
  for u in "${freeze[@]}"; do
    if ! jq -e --arg u "$u" 'any(.[]; .unit == $u)' <<<"$allowed" >/dev/null; then
      warn "not a freezable app scope: $u"
      return 1
    fi
  done

  # 1. Root half first: if the password prompt is cancelled, nothing else
  #    has been touched yet.
  if ! system_on; then
    if [ ! -x "$pkexec" ]; then
      warn "pkexec is not installed ($pkexec); run nixos-rebuild switch after enabling security.polkit.enablePkexecWrapper"
      return 1
    fi
    local rc=0
    "$pkexec" "$system_helper" on || rc=$?
    if [ "$rc" -ne 0 ]; then
      if [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ]; then
        warn "authentication cancelled or refused - nothing was changed"
      else
        warn "the system part failed (exit $rc) - nothing was changed"
      fi
      return 1
    fi
  fi

  # 2-5. Record everything first, so `off` can restore even if a step below
  #      fails half way.
  local containers timer_pending=false docker_was=false
  containers=$(running_containers)
  docker_active && docker_was=true
  if [ "$docker_was" = false ] &&
    [ "$(systemctl --user show -p SubState --value docker-delayed.timer 2>/dev/null)" = waiting ]; then
    timer_pending=true
  fi
  local frozen_json
  frozen_json=$(printf '%s\n' "${freeze[@]}" | jq -Rn '[inputs | select(. != "")]')
  local anr=null
  [ "${#freeze[@]}" -gt 0 ] && anr=$(hypr_bool misc:enable_anr_dialog)

  jq -n \
    --arg since "$(date -Iseconds)" \
    --argjson containers "$containers" \
    --argjson docker_was "$docker_was" \
    --argjson timer "$timer_pending" \
    --argjson services "$(running_services)" \
    --argjson frozen "$frozen_json" \
    --arg animations "$(hypr_bool animations:enabled)" \
    --arg blur "$(hypr_bool decoration:blur:enabled)" \
    --arg shadow "$(hypr_bool decoration:shadow:enabled)" \
    --arg anr "${anr:-null}" \
    '{
      user: true, since: $since,
      docker: {active: $docker_was, timer: $timer, containers: $containers},
      services: $services, frozen: $frozen,
      hypr: {animations: $animations, blur: $blur, shadow: $shadow, anr: $anr}
    }' > "$state.tmp"
  mv -f "$state.tmp" "$state"

  # Docker: containers first (clean shutdown, 15 s grace each), then the daemon.
  if [ "$timer_pending" = true ]; then
    systemctl --user stop docker-delayed.timer || warn "could not stop docker-delayed.timer"
  fi
  if [ "$docker_was" = true ]; then
    mapfile -t ids < <(jq -r '.[].id' <<<"$containers")
    if [ "${#ids[@]}" -gt 0 ]; then
      say "stopping ${#ids[@]} container(s)"
      timeout 180 docker stop -t 15 "${ids[@]}" >/dev/null || warn "some containers did not stop cleanly"
    fi
    systemctl --user stop docker.service || warn "could not stop the docker daemon"
  fi

  while IFS= read -r u; do
    systemctl --user stop -- "$u" || warn "could not stop $u"
  done < <(jq -r '.services[]' "$state")

  # Hyprland eye candy. Only options that are on get switched off.
  [ "$(jq -r '.hypr.animations' "$state")" = true ] && hypr_set 'animations = { enabled = false }'
  [ "$(jq -r '.hypr.blur' "$state")" = true ] && hypr_set 'decoration = { blur = { enabled = false } }'
  [ "$(jq -r '.hypr.shadow' "$state")" = true ] && hypr_set 'decoration = { shadow = { enabled = false } }'

  if [ "${#freeze[@]}" -gt 0 ]; then
    [ "$anr" = true ] && hypr_set 'misc = { enable_anr_dialog = false }'
    for u in "${freeze[@]}"; do
      systemctl --user freeze -- "$u" || warn "could not freeze $u"
    done
  fi

  say "on"
}

# ---- off --------------------------------------------------------------------

turn_off() {
  local failed=0 u

  if user_on; then
    # Thaw first: frozen apps get their CPU back before Docker competes for it.
    while IFS= read -r u; do
      systemctl --user thaw -- "$u" 2>/dev/null || true
    done < <(jq -r '.frozen[]' "$state")

    [ "$(jq -r '.hypr.animations' "$state")" = true ] && hypr_set 'animations = { enabled = true }'
    [ "$(jq -r '.hypr.blur' "$state")" = true ] && hypr_set 'decoration = { blur = { enabled = true } }'
    [ "$(jq -r '.hypr.shadow' "$state")" = true ] && hypr_set 'decoration = { shadow = { enabled = true } }'
    [ "$(jq -r '.hypr.anr' "$state")" = true ] && hypr_set 'misc = { enable_anr_dialog = true }'

    while IFS= read -r u; do
      systemctl --user start -- "$u" || warn "could not start $u"
    done < <(jq -r '.services[]' "$state")

    if [ "$(jq -r '.docker.active' "$state")" = true ]; then
      systemctl --user start docker.service || warn "could not start the docker daemon"
      for _ in $(seq 1 30); do
        timeout 5 docker info >/dev/null 2>&1 && break
        sleep 1
      done
      mapfile -t ids < <(jq -r '.docker.containers[].id' "$state")
      if [ "${#ids[@]}" -gt 0 ]; then
        say "starting ${#ids[@]} container(s)"
        for u in "${ids[@]}"; do
          timeout 60 docker start "$u" >/dev/null 2>&1 ||
            warn "could not start container $(jq -r --arg id "$u" '.docker.containers[] | select(.id == $id) | .name' "$state")"
        done
      fi
    fi
    if [ "$(jq -r '.docker.timer' "$state")" = true ]; then
      systemctl --user start docker-delayed.timer || warn "could not start docker-delayed.timer"
    fi

    # The user half is restored; keep a stub only while the root half is not.
    jq -n '{user: false}' > "$state.tmp" && mv -f "$state.tmp" "$state"
  fi

  if system_on; then
    local rc=0
    if [ -x "$pkexec" ]; then
      "$pkexec" "$system_helper" off || rc=$?
    else
      rc=127
    fi
    if [ "$rc" -ne 0 ]; then
      warn "CPU governor and system timers are still in game mode (authentication cancelled or failed). Run 'game-mode off' again to restore them."
      failed=1
    fi
  fi

  if [ "$failed" -eq 0 ]; then
    rm -f "$state"
    say "off"
  fi
  return "$failed"
}

# ---- main -------------------------------------------------------------------

case "${1:-status}" in
  on)
    shift
    freeze=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --freeze)
          [ $# -ge 2 ] || { warn "--freeze needs a unit"; exit 1; }
          freeze+=("$2")
          shift 2
          ;;
        *) warn "unknown option: $1"; exit 1 ;;
      esac
    done
    turn_on "${freeze[@]}"
    ;;
  off) turn_off ;;
  status)
    if [ "${2:-}" = --json ]; then
      status_json
    else
      status_json | jq -r 'if .on then "game mode: on" + (if .user and .system then "" elif .system then " (system part only - run: game-mode off)" else " (no root part)" end) else "game mode: off" end'
    fi
    ;;
  preview) preview_json ;;
  *)
    echo "usage: game-mode on [--freeze UNIT]... | off | status [--json] | preview --json" >&2
    exit 1
    ;;
esac
