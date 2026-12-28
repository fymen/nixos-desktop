# Called once per Honk start attempt, with the wired interface as its argument.
wired=$1
addresses=$(ip -4 -o address show dev "$wired" scope global -tentative -dadfailed) || exit 1
[[ -n $addresses ]] || exit 1

link=$(ip -o link show dev "$wired") || exit 1
flags=${link#*<}
flags=${flags%%>*}
[[ ,$flags, == *,UP,* && ,$flags, == *,LOWER_UP,* ]] || exit 1

# The FIB entry establishes that this is a default route. A second lookup
# checks the selected next hop for multipath routes. Neither sends traffic.
route=$(ip -4 -o route get fibmatch 198.51.100.1) || exit 1
[[ $route == default\ * ]] || exit 1
selected=$(ip -4 -o route get 198.51.100.1) || exit 1
[[ " $selected " == *" dev $wired "* && " $selected " != *" linkdown "* ]]
