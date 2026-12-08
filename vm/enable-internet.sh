#!/bin/bash
set -euo pipefail
test "$(uname -s)" = Linux
test "$(hostname)" = ax900-lab
test "$(id -u)" = 0
WLAN=wlx6c1ff7f99520
UPLINK=enp0s1
SUBNET=192.168.77.0/24
ip link show "$WLAN" >/dev/null
ip link show "$UPLINK" >/dev/null
dnsmasq --test --conf-file=/home/lab/dnsmasq.conf

# Rebuild only our chains, with forwarding disabled until filtering is ready.
sysctl -w net.ipv4.ip_forward=0
iptables -S AX900_FORWARD >/dev/null 2>&1 || iptables -N AX900_FORWARD
iptables -F AX900_FORWARD
iptables -A AX900_FORWARD -i "$UPLINK" -o "$WLAN" -d "$SUBNET" \
  -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
# Do not expose QEMU's host-loopback gateway, upstream LAN or private tunnels.
for network in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 \
  169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4; do
  iptables -A AX900_FORWARD -d "$network" -j DROP
done
iptables -A AX900_FORWARD -i "$WLAN" -o "$UPLINK" -s "$SUBNET" \
  -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT
iptables -A AX900_FORWARD -j DROP
iptables -C FORWARD -i "$WLAN" -j AX900_FORWARD 2>/dev/null || \
  iptables -I FORWARD 1 -i "$WLAN" -j AX900_FORWARD
iptables -C FORWARD -o "$WLAN" -j AX900_FORWARD 2>/dev/null || \
  iptables -I FORWARD 1 -o "$WLAN" -j AX900_FORWARD
iptables -t nat -C POSTROUTING -s "$SUBNET" -o "$UPLINK" -j MASQUERADE 2>/dev/null || \
  iptables -t nat -A POSTROUTING -s "$SUBNET" -o "$UPLINK" -j MASQUERADE
for protocol in udp tcp; do
  iptables -C AX900_LOCAL -p "$protocol" --dport 53 -j ACCEPT 2>/dev/null || \
    iptables -I AX900_LOCAL 1 -p "$protocol" --dport 53 -j ACCEPT
done
systemctl restart ax900-dhcp.service
sysctl -w net.ipv4.ip_forward=1
systemctl is-active ax900-ap.service ax900-dhcp.service ax900-mac-proxy.service
