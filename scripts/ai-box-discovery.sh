#!/usr/bin/env bash
# Called only by the desktop firewall and by the isolated network test.
set -euo pipefail

tuple_set=ai_box_discovery_v4
input_chain=ai-box-discovery-in
output_chain=ai-box-discovery-out

# Idempotent on reload and stop. Remove only our own references and chains.
remove() {
    while iptables -w 5 -C nixos-fw -j "$input_chain" 2>/dev/null; do
        iptables -w 5 -D nixos-fw -j "$input_chain" || return 1
    done
    while iptables -w 5 -t mangle -C OUTPUT -j "$output_chain" 2>/dev/null; do
        iptables -w 5 -t mangle -D OUTPUT -j "$output_chain" || return 1
    done
    if iptables -w 5 -S "$input_chain" >/dev/null 2>&1; then
        iptables -w 5 -F "$input_chain" && iptables -w 5 -X "$input_chain" || return 1
    fi
    if iptables -w 5 -t mangle -S "$output_chain" >/dev/null 2>&1; then
        iptables -w 5 -t mangle -F "$output_chain" && iptables -w 5 -t mangle -X "$output_chain" || return 1
    fi
    if ipset list "$tuple_set" >/dev/null 2>&1; then
        ipset destroy "$tuple_set" || return 1
    fi
}

case "${1:-}" in
    stop) remove; exit ;;
    start) shift ;;
    *) exit 2 ;;
esac
(( $# >= 2 )) || exit 2
wired=$1
shift
[[ $wired =~ ^[a-zA-Z0-9_.:-]{1,15}$ ]] || exit 2
for source in "$@"; do
    [[ $source =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([1-9]|[12][0-9]|3[0-2])$ ]] || exit 2
done

remove
# Roll back partial installation; attach the permissive input hook last.
trap 'rc=$?; if (( rc )); then remove || true; fi' EXIT
ipset create "$tuple_set" hash:ip,port family inet timeout 10 maxelem 4096
iptables -w 5 -t mangle -N "$output_chain"
iptables -w 5 -t mangle -A "$output_chain" -o "$wired" -p udp \
    -d 255.255.255.255 --dport 39755 -m addrtype --src-type LOCAL \
    -j SET --add-set "$tuple_set" src,src --exist
iptables -w 5 -t mangle -A OUTPUT -j "$output_chain"
iptables -w 5 -N "$input_chain"
for source in "$@"; do
    iptables -w 5 -A "$input_chain" -i "$wired" -s "$source" -p udp --sport 39755 \
        -m addrtype --dst-type LOCAL -m pkttype --pkt-type unicast \
        -m set --match-set "$tuple_set" dst,dst -j nixos-fw-accept
done
iptables -w 5 -A nixos-fw -j "$input_chain"
