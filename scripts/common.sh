#!/bin/bash
# Internal session controller. The public entry points are start/status/stop.
set -u
set -o pipefail
umask 077
export LC_ALL=C

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
state="$HOME/.fire-tablet-usb-display"
session="$state/session"
tablet_ip=192.168.42.129
mac_ip=192.168.42.2
port=28252
runtime="$script_dir/runtime.pl"

say() { printf '%s\n' "$*"; }
fail() { say "$*" >&2; }
die() { fail "$*"; exit 1; }
timed() { perl "$runtime" timeout "$@" 9>&-; }

dependencies() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null || die "Missing dependency: $tool"
  done
}

# Return a category without printing device serials. Require a local USB
# transport even when there is exactly one authorized network ADB device.
device_state() {
  local devices row
  devices=$(timed 4 adb devices 2>/dev/null) || { say unavailable; return; }
  devices=$(awk 'found && NF >= 2 {print $1, $2} /^List of devices attached/ {found=1}' <<<"$devices")
  case "$devices" in
    '') say missing ;;
    *$'\n'*) say multiple ;;
    *)
      row=${devices#* }
      if [[ $row == device ]]; then
        if [[ $(timed 4 adb -d get-serialno 2>/dev/null | tr -d '\r') == "${devices%% *}" ]]; then
          say authorized
        else
          say 'no authorized USB transport'
        fi
      else
        case "$row" in
          unauthorized|offline) say "$row" ;;
          *) say 'not authorized' ;;
        esac
      fi
      ;;
  esac
}

select_device() {
  local result
  result=$(device_state)
  [[ $result == authorized ]] || { fail "ADB tablet: $result. Connect exactly one authorized USB device."; return 1; }
  serial=$(timed 4 adb -d get-serialno 2>/dev/null | tr -d '\r') || return 1
  [[ $serial =~ ^[[:alnum:]_.-]+$ ]]
}

ad() { timed 4 adb -s "$serial" "$@"; }
usb_mode() { ad shell 'getprop sys.usb.config; getprop sys.usb.state' 2>/dev/null | tr -d '\r'; }
mode_is() { [[ $(usb_mode) == "$1"$'\n'"$1" ]]; }
rndis_addresses() {
  ad shell ip -4 -o addr show dev rndis0 2>/dev/null |
    awk '{for (i=1; i<NF; i++) if ($i=="inet") print $(i+1)}'
}
no_rndis() {
  local links
  links=$(ad shell ip -o link show 2>/dev/null) || return 1
  [[ -n $links ]] && ! grep -Eq '^[0-9]+: rndis0[:@]' <<<"$links"
}

wait_usb() {
  local desired=$1 deadline=$((SECONDS + 15))
  while (( SECONDS < deadline )); do
    if mode_is "$desired"; then
      if [[ $desired == rndis,adb ]] || no_rndis; then return 0; fi
    fi
    sleep 0.25
  done
  return 1
}

valid_tablet_ip() {
  local addresses deadline=$((SECONDS + 8))
  while (( SECONDS < deadline )); do
    addresses=$(rndis_addresses) || addresses=
    if [[ -n $addresses ]]; then
      [[ $addresses == "$tablet_ip/24" ]]
      return
    fi
    sleep 0.25
  done
  return 1
}

process_start() { ps -ww -p "$1" -o lstart= 2>/dev/null; }
owned() {
  local recorded_start cmd
  [[ -f $session/bridge ]] || return 1
  {
    IFS= read -r bridge_pid &&
    IFS= read -r bridge_log &&
    IFS= read -r recorded_start
  } <"$session/bridge" || return 1
  [[ $bridge_pid =~ ^[1-9][0-9]*$ &&
     $bridge_log == "$session"/log.* &&
     ${bridge_log##*/} =~ ^log\.[[:alnum:]]+$ &&
     -n $recorded_start ]] || return 1
  [[ $(process_start "$bridge_pid") == "$recorded_start" ]] || return 1
  cmd=$(ps -ww -p "$bridge_pid" -o command= 2>/dev/null) || return 1
  [[ $cmd == "perl "*"runtime.pl bridge $session/bridge $bridge_log "* ]] &&
    [[ $(ps -p "$bridge_pid" -o uid= 2>/dev/null | tr -d ' ') == "$UID" ]]
}

no_bridge() {
  local name result
  for name in tetherkit-cli TetherKit; do
    result=0
    pgrep -x "$name" >/dev/null || result=$?
    [[ $result == 1 ]] || return 1
  done
}

launch_bridge() {
  local started pid
  bridge_log=$(mktemp "$session/log.XXXXXXXX") || return 1
  # The log path is an identity token; the supervisor never reads the log.
  # shellcheck disable=SC2094
  perl "$runtime" bridge "$session/bridge" "$bridge_log" sudo -n "$tetherkit" \
    --vid 1949 --pid 2005 --lang en --no-color --stats 0 \
    </dev/null >"$bridge_log" 2>&1 9>&- &
  pid=$!
  started=$(process_start "$pid") || return 1
  [[ -n $started ]] || return 1
  printf '%s\n' "$pid" "$bridge_log" "$started" >"$session/bridge.tmp" &&
    mv -f "$session/bridge.tmp" "$session/bridge"
}

route_interface() { route -n get -inet "$tablet_ip" 2>/dev/null | awk '$1=="interface:" {print $2}'; }
defaults() {
  local table selected
  table=$(netstat -rn -f inet | perl "$script_dir/network.pl" defaults) || return 1
  if [[ -n $table ]]; then
    selected=$(route -n get -inet default 2>/dev/null |
      awk '$1=="gateway:" || $1=="interface:" {print $1, $2}') || return 1
    [[ -n $selected ]] || return 1
  else
    selected=
  fi
  printf '%s\n%s\n' "$table" "$selected"
}

clear_subnet() {
  netstat -rn -f inet | perl "$script_dir/network.pl" routes &&
    ifconfig -a | perl "$script_dir/network.pl" interfaces
}

# The two names must come from this launch, be new, and be reciprocal peers.
read_pair() {
  local output old
  local pattern='^(feth[0-9]+) (feth[0-9]+)$'
  output=$(sed -nE 's/^.*virtual interface pair ready: system side (feth[0-9]+) <-> driver side (feth[0-9]+) \(MTU [0-9]+\).*$/\1 \2/p' "$bridge_log" | sort -u) || return 1
  [[ $output =~ $pattern ]] || return 1
  iface=${BASH_REMATCH[1]} peer=${BASH_REMATCH[2]}
  [[ $iface != "$peer" ]] || return 1
  old=$(cat "$session/before") || return 1
  [[ " $old " != *" $iface "* && " $old " != *" $peer "* ]]
}

peer_of() { ifconfig "$1" 2>/dev/null | awk '$1=="peer:" {print $2}'; }
paired() { [[ $(peer_of "$iface") == "$peer" && $(peer_of "$peer") == "$iface" ]]; }
address_is_set() {
  ifconfig "$iface" 2>/dev/null |
    awk -v ip="$mac_ip" '$1=="inet" && $2==ip && $3=="netmask" && $4=="0xffffff00" {found=1} END {exit !found}'
}
await_bridge() {
  local deadline=$((SECONDS + 10))
  while (( SECONDS < deadline )); do
    owned || return 1
    if read_pair && paired && grep -Fq "==== interface ready: $iface ====" "$bridge_log"; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

mac_ping() { timed 4 ping -n -c 1 -W 1000 -S "$mac_ip" "$tablet_ip" >/dev/null 2>&1; }
tablet_ping() { ad shell ping -c 1 -W 2 "$mac_ip" >/dev/null 2>&1; }
load_pair() {
  [[ -f $session/pair ]] || return 1
  IFS=' ' read -r iface peer <"$session/pair" || return 1
  [[ $iface =~ ^feth[0-9]+$ && $peer =~ ^feth[0-9]+$ && $iface != "$peer" ]]
}
healthy_session() {
  [[ -f $session/ready ]] && owned && load_pair && paired && address_is_set &&
    mode_is rndis,adb && [[ $(rndis_addresses) == "$tablet_ip/24" ]] &&
    [[ $(route_interface) == "$iface" ]] && mac_ping && tablet_ping
}

wait_gone() {
  local list deadline=$((SECONDS + 10))
  while (( SECONDS < deadline )); do
    list=$(ifconfig -l) || return 1
    if ! owned && [[ " $list " != *" $1 "* && " $list " != *" $2 "* ]]; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

stop_session() {
  local iface='' peer='' saved_serial original serial bridge_log bridge_pid
  [[ -d $session ]] || { say 'No managed session is active.'; return 0; }
  if [[ ! -f $session/tablet ]]; then
    # Startup publishes this record before any USB or network mutations.
    rm -f "$session/tablet.tmp" && rmdir "$session"
    return
  fi
  {
    IFS= read -r saved_serial && IFS= read -r original
  } <"$session/tablet" || return 1
  [[ $saved_serial =~ ^[[:alnum:]_.-]+$ && $original == adb ]] ||
    { fail 'Session has an invalid tablet record.'; return 1; }
  load_pair || { iface=; peer=; }
  if owned; then
    if [[ -z $iface ]]; then
      if read_pair; then
        printf '%s %s\n' "$iface" "$peer" >"$session/pair" || return 1
      else
        iface='' peer=''
      fi
    fi
    printf '%s\n' "$bridge_log" >"$session/bridge.stop.tmp" &&
      mv -f "$session/bridge.stop.tmp" "$session/bridge.stop" || return 1
  fi
  wait_gone "$iface" "$peer" || { fail 'Bridge process or interfaces still present. Session retained.'; return 1; }
  no_bridge || { fail 'An unmanaged TetherKit process is present or process inspection failed. USB restoration deferred.'; return 1; }

  if ! select_device || [[ $serial != "$saved_serial" ]]; then
    fail 'Mac bridge is stopped. Reconnect and authorize the original tablet, then run stop or start to restore USB mode.'
    return 1
  fi
  if ! mode_is "$original" || ! no_rndis; then
    if ! mode_is rndis,adb && ! mode_is "$original"; then
      fail 'Mac bridge is stopped. Tablet USB mode is transitional or unsupported. Session retained.'
      return 1
    fi
    # ADB can drop during the mode transition, so verify its result separately.
    ad shell svc usb setFunctions none >/dev/null 2>&1 || true
    wait_usb "$original" || { fail 'Mac bridge is stopped. ADB-only USB restoration could not be verified.'; return 1; }
  fi
  local log
  for log in "$session"/log.*; do
    [[ -f $log ]] || continue
    mv -f "$log" "$state/last.log" || return 1
  done
  rm -f "$session"/{before,bridge,bridge.tmp,bridge.stop,bridge.stop.tmp,pair,pair.tmp,ready,tablet,tablet.tmp} &&
    rmdir "$session" || return 1
  say 'Stopped. Tablet USB configuration and state are adb; rndis0 is absent.'
}

rollback() {
  local code=$?
  trap - EXIT
  if (( code != 0 )); then
    fail 'Startup failed. Cleaning up the managed session.'
    stop_session || fail 'Cleanup is pending. Run status and retry stop.'
  fi
  exit "$code"
}

start_session() {
  local serial original_defaults current_defaults tetherkit iface peer bridge_log bridge_pid
  dependencies sudo tetherkit-cli ping route netstat
  tetherkit=$(command -v tetherkit-cli)
  [[ $tetherkit == /* ]] || die 'TetherKit must resolve to an absolute executable path.'
  select_device || exit 1
  if [[ -d $session ]]; then
    if [[ $(head -n 1 "$session/tablet" 2>/dev/null) == "$serial" ]] && healthy_session; then
      say "Already running. Connect spacedesk to $mac_ip."
      return
    fi
    stop_session || die 'Could not recover the previous session.'
  fi
  no_bridge || die 'Close any unmanaged TetherKit session before starting.'
  if ! { mode_is adb && no_rndis; }; then
    die 'Expected ADB-only USB configuration and state, with rndis0 absent.'
  fi
  clear_subnet || die 'Could not establish that the USB display subnet is available.'
  original_defaults=$(defaults) || die 'Could not read the original IPv4 default routes.'
  sudo -v 9>&- || die 'Administrator authorization is required for TetherKit and ifconfig.'
  # Recheck the inputs after interactive authentication.
  if ! { select_device && mode_is adb && no_rndis && no_bridge; }; then
    die 'USB or TetherKit state changed during authorization.'
  fi
  current_defaults=$(defaults) && [[ $current_defaults == "$original_defaults" ]] ||
    die 'IPv4 default routing changed during authorization. Retry on a stable connection.'

  mkdir "$session" || die 'Could not create the session.'
  trap rollback EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  if ! { printf '%s\n%s\n' "$serial" adb >"$session/tablet.tmp" &&
    mv -f "$session/tablet.tmp" "$session/tablet"; }; then
    die 'Could not journal tablet USB state.'
  fi
  ifconfig -l >"$session/before" || die 'Could not snapshot existing interfaces.'
  ad shell svc usb setFunctions rndis >/dev/null 2>&1 || true
  wait_usb rndis,adb || die 'Timed out waiting for rndis,adb configuration and state.'
  valid_tablet_ip || die "Expected exactly $tablet_ip/24 on rndis0."
  launch_bridge || die 'Could not register the TetherKit supervisor.'
  await_bridge || die "TetherKit did not produce a verified interface pair. Inspect $session/log.* or $state/last.log."
  if ! { printf '%s %s\n' "$iface" "$peer" >"$session/pair.tmp" &&
    mv -f "$session/pair.tmp" "$session/pair"; }; then
    die 'Could not journal the interface pair.'
  fi
  clear_subnet || die 'An overlapping route appeared during startup.'
  if ! { owned && paired; }; then
    die 'TetherKit or its interface pair changed before configuration.'
  fi
  sudo -n ifconfig "$iface" inet "$mac_ip" netmask 255.255.255.0 up 9>&- ||
    die 'Static IPv4 configuration failed.'
  if ! { address_is_set && [[ $(route_interface) == "$iface" ]] && mac_ping && tablet_ping; }; then
    die 'USB route or bidirectional connectivity check failed.'
  fi
  current_defaults=$(defaults) && [[ $current_defaults == "$original_defaults" ]] ||
    die 'IPv4 default routing changed during startup.'
  if ! { owned && paired; }; then die 'TetherKit exited during startup.'; fi
  touch "$session/ready" || die 'Could not mark the verified session ready.'
  say "USB display link ready on $iface. Connect spacedesk to $mac_ip."
  trap - EXIT INT TERM HUP
}

status() {
  local result serial modes addresses iface peer route dev_ip sockets local_status remote_status bridge_log bridge_pid
  dependencies route ping lsof
  result=$(device_state)
  say "ADB tablet: $result"
  if [[ $result == authorized ]] && select_device; then
    modes=$(usb_mode) || modes=
    if [[ $modes == *$'\n'* ]]; then
      say "Tablet USB configuration: ${modes%%$'\n'*}"
      say "Tablet USB state: ${modes#*$'\n'}"
    else
      say 'Tablet USB configuration and state: unavailable'
    fi
    addresses=$(rndis_addresses) || addresses=
    say "Tablet rndis0 IPv4: ${addresses:-unavailable}"
  else
    say 'Tablet USB configuration, state and rndis0: unavailable'
  fi

  if owned; then
    say 'Owned TetherKit supervisor: running'
  elif [[ -d $session ]]; then
    say 'Owned TetherKit supervisor: stopped or stale; cleanup may be pending'
  else
    say 'Owned TetherKit supervisor: no managed session'
  fi
  route=$(route_interface) || route=
  say "Route to $tablet_ip: ${route:-unavailable}"
  local_status='not tested'
  remote_status='not tested'
  if load_pair; then
    dev_ip=$(ifconfig "$iface" 2>/dev/null | awk '$1=="inet" {print $2}') || dev_ip=
    say "System-facing interface: $iface (${dev_ip:-IPv4 unavailable})"
    if owned && paired && [[ $route == "$iface" ]] && address_is_set; then
      if mac_ping; then local_status=reachable; else local_status=unreachable; fi
      if [[ ${addresses:-} == "$tablet_ip/24" && ${serial:-} == "$(head -n 1 "$session/tablet" 2>/dev/null)" ]]; then
        if tablet_ping; then remote_status=reachable; else remote_status=unreachable; fi
      fi
    fi
  else
    say 'System-facing interface: unavailable'
  fi
  say "Mac to tablet: $local_status"
  say "Tablet to Mac: $remote_status"
  sockets=$(timed 4 lsof -nP -a -i4TCP:"$port" -FnT 2>/dev/null) || sockets=
  if awk -v endpoint="$mac_ip:$port" -v wildcard="*:$port" '
    /^n/ {name=substr($0,2)}
    $0=="TST=LISTEN" && (name==endpoint || name==wildcard) {found=1}
    END {exit !found}' <<<"$sockets"; then
    say "spacedesk TCP $port listener: visible on USB address or wildcard"
  else
    say "spacedesk TCP $port listener: not visible on USB address or wildcard"
  fi
  if awk -v endpoint="$mac_ip:$port->$tablet_ip:" '
    /^n/ {name=substr($0,2)}
    $0=="TST=ESTABLISHED" && index(name,endpoint)==1 && substr(name,length(endpoint)+1) ~ /^[0-9]+$/ {found=1}
    END {exit !found}' <<<"$sockets"; then
    say 'spacedesk USB connection: established'
  else
    say 'spacedesk USB connection: not visible'
  fi
}

dependencies perl adb ifconfig ps
[[ $EUID != 0 ]] || die 'Run as your normal macOS user. Startup requests sudo when needed.'
case "${1:-}" in
  status)
    if [[ -e $state || -L $state ]]; then
      perl "$runtime" private "$state" || die 'Session directory is not private to this user.'
    fi
    status
    ;;
  start|stop)
    dependencies pgrep
    mkdir -p "$state" || die 'Could not create the private session directory.'
    perl "$runtime" private "$state" || die 'Session directory is not private to this user (expected mode 0700).'
    [[ ! -L $state/lock ]] || die 'Invalid session lock.'
    exec 9>>"$state/lock"
    exec perl "$runtime" lock /bin/bash "$script_dir/common.sh" "locked-$1"
    ;;
  locked-start) start_session ;;
  locked-stop) stop_session ;;
  *) die 'Use scripts/start.sh, scripts/status.sh or scripts/stop.sh.' ;;
esac
