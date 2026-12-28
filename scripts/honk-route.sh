# Called once per Honk start attempt, with the wired interface as its argument.
wired=$1
addresses=$(ip -4 -o address show dev "$wired" scope global -tentative -dadfailed) || exit 1
[[ -n $addresses ]] || exit 1

# Ask the kernel which FIB entry it would use. This sends no traffic.
route=$(ip -4 -o route get fibmatch 198.51.100.1) || exit 1
[[ $route == "default "* && " $route " == *" dev $wired "* && " $route " != *" linkdown "* ]]
