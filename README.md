# CDP-Vlan-Discovery

Ever wondered which switch port your cable ends up in? This little script listens for what your Cisco switch is announcing and tells you. No more tracing cables by hand.

## What you get

- **The switch:** name, port, native VLAN, voice VLAN, management IP, model, IOS version, capabilities, VTP domain and duplex
- **Your side:** link state, speed, duplex, MTU, MAC, driver, IP addresses, gateway, DNS and DHCP server
- **A simple menu** to pick your Ethernet adapter if you have more than one

## What you need

- Linux with Bash
- `tcpdump` and `ip` (iproute2)  to install : sudo apt install tcpdump
- sudo rights
- A Cisco device with CDP enabled on your port
- Optional: NetworkManager (DHCP server) and systemd-resolved (DNS)

## Usage

```bash
bash cdp-info.sh              # pick an adapter from the menu
bash cdp-info.sh eth0         # use a specific adapter
bash cdp-info.sh eth0 3       # wait for 3 CDP packets
```

Be patient: switches usually send CDP every 60 seconds.

## Example

The values below are made up.

```
CISCO SWITCH #1   [CDP detected]
----------------------------------------
Field            Value
----------------------------------------
Switch Name      SW-CORE-01
Switch Port      GigabitEthernet1/0/24
Native VLAN      100
Management IP    192.168.1.10
Model            Catalyst 9300 (C9300-24T)
```

## Nothing showing up?

- Check that the cable is plugged in and the link is up.
- Make sure CDP is enabled on the switch and on that port.
- Docks, unmanaged switches or virtual machines in between may stop CDP from reaching you.

## A word of caution

Only use it on networks you’re allowed to inspect. Before sharing output, hide real names, IP and MAC addresses.
