#!/usr/bin/env bash
# Show the Cisco switch / port this machine is plugged into (via CDP).
# Usage: bash cdp-info.sh [interface] [packets]   (no interface = menu)
set -u

IFACE="${1:-}"
COUNT="${2:-1}"      # raise it if several CDP neighbours are expected
WAIT=$((65 * COUNT)) # CDP is sent every 60 s by default
SYS="${SYS:-/sys/class/net}"

command -v tcpdump >/dev/null || { echo "tcpdump is not installed" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"

read_sys() { cat "$SYS/$1/$2" 2>/dev/null; }
link_state() { [ "$(read_sys "$1" carrier)" = 1 ] && echo "connected" || echo "no link"; }
speed() {
    local s; s=$(read_sys "$1" speed)
    [ "${s:-0}" -gt 0 ] 2>/dev/null && echo "$s Mb/s" || echo "-"
}
driver() { basename "$(readlink -f "$SYS/$1/device/driver" 2>/dev/null)" 2>/dev/null; }

# Physical wired adapters only (no Wi-Fi, loopback, bridges or VPNs)
list_adapters() {
    local d
    for d in "$SYS"/*; do
        [ -e "$d/device" ] && [ ! -e "$d/wireless" ] && [ "$(cat "$d/type")" = 1 ] && basename "$d"
    done
}

if [ -z "$IFACE" ]; then
    mapfile -t ADAPTERS < <(list_adapters)
    [ "${#ADAPTERS[@]}" -gt 0 ] || { echo "No Ethernet adapter found." >&2; exit 1; }
    if [ "${#ADAPTERS[@]}" -eq 1 ]; then
        IFACE="${ADAPTERS[0]}"
    else
        echo "Ethernet adapters:"
        for i in "${!ADAPTERS[@]}"; do
            a="${ADAPTERS[$i]}"
            printf '  %d) %-18s %-10s %-11s %s\n' $((i + 1)) "$a" "$(link_state "$a")" "$(speed "$a")" "$(driver "$a")"
        done
        read -rp "Choose [1-${#ADAPTERS[@]}]: " n
        [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le "${#ADAPTERS[@]}" ] \
            || { echo "Invalid choice." >&2; exit 1; }
        IFACE="${ADAPTERS[$((n - 1))]}"
    fi
fi
[ -e "$SYS/$IFACE" ] || { echo "Interface $IFACE does not exist." >&2; exit 1; }

ip link set "$IFACE" up 2>/dev/null
sleep 2

info() { printf '%-16s %s\n' "$1" "${2:--}"; }
join() { paste -sd' ' -; }

printf '\nLOCAL NETWORK   [%s]\n' "$IFACE"
echo "----------------------------------------"
info "Link"        "$(link_state "$IFACE")"
info "Speed"       "$(speed "$IFACE")"
info "Duplex"      "$(read_sys "$IFACE" duplex)"
info "MTU"         "$(read_sys "$IFACE" mtu)"
info "MAC address" "$(read_sys "$IFACE" address)"
info "Driver"      "$(driver "$IFACE")"
info "IPv4"        "$(ip -4 -o addr show dev "$IFACE" 2>/dev/null | awk '{print $4}' | join)"
info "IPv6"        "$(ip -6 -o addr show dev "$IFACE" 2>/dev/null | awk '{print $4}' | join)"
GW=$(ip -4 route show default dev "$IFACE" 2>/dev/null | awk '{print $3; exit}')
info "Gateway"     "$GW"
info "DNS"         "$(resolvectl dns "$IFACE" 2>/dev/null | sed 's/^[^:]*: *//' | join)"
info "DHCP server" "$(nmcli -f DHCP4.OPTION device show "$IFACE" 2>/dev/null | awk '/dhcp_server_identifier/ {print $NF}')"
if [ -n "$GW" ]; then
    ping -c1 -W1 -I "$IFACE" "$GW" >/dev/null 2>&1 && info "Gateway ping" "OK" || info "Gateway ping" "no reply"
fi
echo

# CDP multicast + protocol ID 0x2000 (untagged or VLAN tagged)
FILTER='ether host 01:00:0c:cc:cc:cc and (ether[20:2] = 0x2000 or ether[24:2] = 0x2000)'

OUT=$(mktemp); ERR=$(mktemp)
trap 'rm -f "$OUT" "$ERR"' EXIT

echo "Listening on $IFACE (up to ${WAIT}s)..." >&2
timeout "$WAIT" tcpdump -i "$IFACE" -nn -e -vvv -l -s 1600 -c "$COUNT" "$FILTER" >"$OUT" 2>"$ERR"
RC=$?

if [ "$RC" -ne 0 ] && [ "$RC" -ne 124 ]; then
    cat "$ERR" >&2
    exit "$RC"
fi

awk '
function quoted(s) {
    return match(s, /\047.*\047/) ? substr(s, RSTART + 1, RLENGTH - 2) : ""
}
function ipv4(s) {
    return match(s, /IPv4 \(1\) [0-9.]+/) ? substr(s, RSTART + 9, RLENGTH - 9) : ""
}
function model(p) {
    sub(/^[Cc]isco +/, "", p)
    if (match(p, /^C9[2-6]00/)) return "Catalyst " substr(p, 2, 4) " (" p ")"
    return p
}
function row(k, v) { printf "%-16s %s\n", k, (v == "" ? "-" : v) }
function show() {
    if (name == "" && port == "") return
    if (!seen[name SUBSEP port]++) {
        printf "\nCISCO SWITCH #%d   [CDP detected]\n", ++n
        print "----------------------------------------"
        row("Field", "Value")
        print "----------------------------------------"
        row("Switch Name", name)
        row("Switch Port", port)
        row("Native VLAN", vlan)
        row("Management IP", mgmt != "" ? mgmt : addr)
        row("Model", model(plat))
        row("IOS version", ios)
        row("Capabilities", caps)
        row("VTP domain", vtp)
        row("Port duplex", duplex)
        row("Voice VLAN", voice)
    }
    name = port = vlan = mgmt = addr = plat = ios = caps = vtp = duplex = voice = section = ""
}
/CDPv[12]/                  { show() }
/Device-ID \(0x01\)/        { name = quoted($0) }
/Port-ID \(0x03\)/          { port = quoted($0) }
/\(0x[0-9a-f][0-9a-f]\), (value )?length/ { section = "" }
/Version String \(0x05\)/   { section = "ver" }
section == "ver" && ios == "" && match($0, /Version [0-9][^, ]*/) { ios = substr($0, RSTART + 8, RLENGTH - 8) }
/Capability \(0x04\)/       { caps = $0; sub(/.*\(0x[0-9a-fA-F]+\): */, "", caps) }
/VTP Management Domain \(0x09\)/ { vtp = quoted($0) }
/Duplex \(0x0b\)/           { duplex = $NF }
/\(0x0e\)/                  { if (match($0, /vlan [0-9]+/)) voice = substr($0, RSTART + 5, RLENGTH - 5) }
/Platform \(0x06\)/         { plat = quoted($0) }
/Native VLAN ID \(0x0a\)/   { vlan = $NF }
/Address \(0x02\)/          { section = "addr" }
/Management Addresses \(0x16\)/ { section = "mgmt" }
/IPv4 \(1\)/ {
    if (section == "mgmt") mgmt = ipv4($0)
    else if (section == "addr") addr = ipv4($0)
}
END {
    show()
    if (!n) { print "No CDP packet received."; exit 1 }
}
' "$OUT"
