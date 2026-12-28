#!/usr/bin/env bash
# Run the dispatcher with shell functions standing in for both system commands.
set -euo pipefail
uuid=00000000-0000-4000-8000-000000000001
profile=$(printf '%s' "$uuid" | sha256sum)
profile=${profile%% *}

nmcli() {
  case "$*" in
    *GENERAL.CON-UUID*) echo "$uuid" ;;
    *key-mgmt*) echo "$auth" ;;
    *) return 1 ;;
  esac
}

iptables() {
  case "$3" in
    -C) return 0 ;; # A previous allow rule is still installed.
    -D|-I) echo "$*" ;;
    *) return 1 ;;
  esac
}

wifi=testwifi0
subnet=192.0.2.0/24
rule="-i $wifi -s $subnet -p tcp -m multiport --dports 445,8096 -j nixos-fw-accept"
revoke="-w 5 -D nixos-fw $rule"
allow="-w 5 -I nixos-fw 1 $rule"
check() {
  local auth=$3 actual
  actual=$(source scripts/laptop-media.sh "$1" "$wifi" "$subnet" "$wifi" "$2")
  if [[ $actual != "$4" ]]; then
    printf 'Unexpected firewall changes for %s (%s)\n%s\n' "$2" "$auth" "$actual" >&2
    exit 1
  fi
}

check "$profile" up sae "$revoke"$'\n'"$allow"
check "$profile" reload wpa-psk "$revoke"$'\n'"$allow"
check other-profile up sae "$revoke"
check "$profile" up none "$revoke"
check "$profile" pre-down sae "$revoke"
check "$profile" down sae "$revoke"
check "$profile" pre-up sae "$revoke"
