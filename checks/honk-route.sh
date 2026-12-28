#!/usr/bin/env bash
set -euo pipefail
probe=$1
wired=enp3s0
address='2: enp3s0    inet 10.0.0.2/24 scope global dynamic enp3s0'
default='default via 10.0.0.1 dev enp3s0 proto dhcp metric 100'
resolved='via 10.0.0.1 dev enp3s0 src 10.0.0.2 cache'
other='via 10.0.1.1 dev enp3s0f1 src 10.0.1.2 cache'
multipath='default nexthop via 10.0.0.1 dev enp3s0 weight 1 nexthop via 10.0.1.1 dev enp3s0f1 weight 1'

ip() {
  case "$*" in
    "-4 -o address show dev $wired scope global -tentative -dadfailed")
      [[ $addresses != missing ]] || return 1
      printf '%s\n' "$addresses"
      ;;
    '-4 -o route get fibmatch 1.0.0.0')
      [[ -n $route ]] || return 1
      printf '%s\n' "$route"
      ;;
    '-4 -o route get fibmatch 1.0.1.0')
      [[ -n $next_route ]] || return 1
      printf '%s\n' "$next_route"
      ;;
    '-4 -o route get fibmatch 1.0.1.1')
      [[ -n $after_host_route ]] || return 1
      printf '%s\n' "$after_host_route"
      ;;
    '-4 -o route get 1.0.0.0'|'-4 -o route get 1.0.1.0'|'-4 -o route get 1.0.1.1')
      [[ -n $selected ]] || return 1
      printf '%s %s\n' "${@: -1}" "$selected"
      ;;
    "-o link show dev $wired")
      printf '2: %s: <%s> mtu 1500\n' "$wired" "$flags"
      ;;
    *) printf 'Unexpected ip arguments: %s\n' "$*" >&2; return 2 ;;
  esac
}

check() {
  local name=$1 addresses=$2 route=$3 selected=$4 expected=$5 actual=0
  local flags=${6:-BROADCAST,MULTICAST,UP,LOWER_UP}
  local next_route=${7:-} after_host_route=${8:-}
  (source "$probe" "$wired") || actual=$?
  if [[ $actual != "$expected" ]]; then
    printf '%s: expected %s, got %s\n' "$name" "$expected" "$actual" >&2
    exit 1
  fi
}

check already-ready "$address" "$default" "$resolved" 0
check dhcp-pending "" "" "" 1
check address-before-route "$address" "" "" 1
check dhcp-completed "$address" "$default" "$resolved" 0
check other-interface "$address" 'default via 10.0.1.1 dev enp3s0f1' "$other" 1
specific='1.0.0.0/24 via 10.0.0.1 dev enp3s0'
link_up=BROADCAST,MULTICAST,UP,LOWER_UP
check specific-without-default "$address" "$specific" "$resolved" 1
check specific-and-default "$address" "$specific" "$resolved" 0 "$link_up" "$default"
check specific-and-other-default "$address" "$specific" "$other" 1 "$link_up" "$multipath"
check subnet-and-host-before-default "$address" "$specific" "$resolved" 0 \
  "$link_up" '1.0.1.0 via 10.0.0.1 dev enp3s0' "$default"
check multipath-other-selected "$address" "$multipath" "$other" 1
check multipath-wired-selected "$address" "$multipath" "$resolved" 0
check multipath-other-down "$address" "$multipath linkdown" "$resolved" 0
check link-down "$address" "$default linkdown" "$resolved" 1 BROADCAST,MULTICAST,UP
for attempt in {1..3}; do
  check "offline-$attempt" missing "" "" 1
done
