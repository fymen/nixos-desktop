# Called once per Honk start attempt, with the wired interface as its argument.
wired=$1
addresses=$(ip -4 -o address show dev "$wired" scope global -tentative -dadfailed) || exit 1
[[ -n $addresses ]] || exit 1

link=$(ip -o link show dev "$wired") || exit 1
flags=${link#*<}
flags=${flags%%>*}
[[ ,$flags, == *,UP,* && ,$flags, == *,LOWER_UP,* ]] || exit 1

# Look for a destination that actually uses the default route. Skip whole
# more-specific prefixes rather than depending on any one probe address.
# These lookups read the routing table without sending traffic.
destination=$((1 << 24))
while (( destination < (224 << 24) )); do
  printf -v probe '%d.%d.%d.%d' \
    "$((destination >> 24))" "$((destination >> 16 & 255))" \
    "$((destination >> 8 & 255))" "$((destination & 255))"
  route=$(ip -4 -o route get fibmatch "$probe") || exit 1
  if [[ $route == default\ * ]]; then
    # A multipath default can list the wired interface without selecting it.
    selected=$(ip -4 -o route get "$probe") || exit 1
    [[ " $selected " == *" dev $wired "* && " $selected " != *" linkdown "* ]]
    exit "$?"
  fi

  read -r prefix address _ <<< "$route"
  case $prefix in
    local|broadcast|unicast) prefix=$address ;;
  esac
  [[ $prefix =~ ^([0-9]+\.){3}[0-9]+(/([0-9]{1,2}))?$ ]] || exit 1
  bits=${BASH_REMATCH[3]:-32}
  (( bits >= 1 && bits <= 32 )) || exit 1
  size=$((1 << (32 - bits)))
  destination=$(((destination / size + 1) * size))
done
exit 1
