#!/bin/bash
set -euo pipefail
test "$(uname -s)" = Linux
test "$(hostname)" = ax900-lab
test "$(id -u)" = 0
WLAN=wlx6c1ff7f99520
for attempt in $(seq 1 30); do
  if ip link show "$WLAN" >/dev/null 2>&1; then break; fi
  sleep 2
done
if ! ip link show "$WLAN" >/dev/null 2>&1; then
  echo 'AX900 wireless interface not found. Insert the AX900 USB dongle and retry.' >&2
  exit 1
fi
chmod 600 /home/lab/hostapd.conf
sysctl -w net.ipv4.ip_forward=0 net.ipv6.conf.all.forwarding=0
ip addr replace 192.168.77.1/24 dev "$WLAN"
ip link set "$WLAN" up
iptables -S AX900_LOCAL >/dev/null 2>&1 || iptables -N AX900_LOCAL
iptables -F AX900_LOCAL
iptables -A AX900_LOCAL -p udp --dport 67 -j ACCEPT
iptables -A AX900_LOCAL -p tcp --dport 8080 -j ACCEPT
iptables -A AX900_LOCAL -p icmp -j ACCEPT
iptables -A AX900_LOCAL -j DROP
iptables -C INPUT -i "$WLAN" -j AX900_LOCAL 2>/dev/null || \
  iptables -I INPUT 1 -i "$WLAN" -j AX900_LOCAL
ip6tables -C INPUT -i "$WLAN" -j DROP 2>/dev/null || \
  ip6tables -I INPUT 1 -i "$WLAN" -j DROP

start_service() {
  local unit=$1
  shift
  if ! systemctl is-active --quiet "$unit"; then
    systemd-run --unit="$unit" --collect "$@"
  fi
}
start_service ax900-ap /usr/sbin/hostapd /home/lab/hostapd.conf
start_service ax900-dhcp /usr/sbin/dnsmasq --keep-in-foreground --conf-file=/home/lab/dnsmasq.conf
start_service ax900-mac-proxy /usr/bin/socat \
  TCP-LISTEN:8080,bind=192.168.77.1,reuseaddr,fork TCP:10.0.2.2:18890
bash /home/lab/enable-internet.sh
for attempt in $(seq 1 20); do
  if hostapd_cli -i "$WLAN" status | grep -qx 'state=ENABLED'; then exit 0; fi
  sleep 1
done
echo 'Hostapd did not reach ENABLED state.' >&2
exit 1
