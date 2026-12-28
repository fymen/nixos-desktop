#!/usr/bin/env bash
set -euo pipefail
probe=$1
wired=enp3s0
address='2: enp3s0    inet 10.0.0.2/24 scope global dynamic enp3s0'
default='default via 10.0.0.1 dev enp3s0 proto dhcp metric 100'

ip() {
  case "$*" in
    "-4 -o address show dev $wired scope global -tentative -dadfailed")
      [[ $addresses != missing ]] || return 1
      printf '%s\n' "$addresses"
      ;;
    '-4 -o route get fibmatch 198.51.100.1')
      [[ -n $route ]] || return 1
      printf '%s\n' "$route"
      ;;
    *) printf 'Unexpected ip arguments: %s\n' "$*" >&2; return 2 ;;
  esac
}

check() {
  local name=$1 addresses=$2 route=$3 expected=$4 actual=0
  (source "$probe" "$wired") || actual=$?
  if [[ $actual != "$expected" ]]; then
    printf '%s: expected %s, got %s\n' "$name" "$expected" "$actual" >&2
    exit 1
  fi
}

check already-ready "$address" "$default" 0
check dhcp-pending "" "" 1
check address-before-route "$address" "" 1
check dhcp-completed "$address" "$default" 0
check other-interface "$address" 'default via 10.0.1.1 dev enp3s0f1' 1
check specific-route "$address" '198.51.100.0/24 via 10.0.0.1 dev enp3s0' 1
check link-down "$address" "$default linkdown" 1
for attempt in {1..3}; do
  check "offline-$attempt" missing "" 1
done
