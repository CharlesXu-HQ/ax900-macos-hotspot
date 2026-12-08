# AX900 Linux VM feasibility spike

This is a hardware experiment, not a finished hotspot product.

## Scope

Let a phone connect to the AX900 and reach a selected Mac-local service,
without depending on peer connectivity on the upstream Wi-Fi. Following the
successful phone test, the user also requested internet sharing through the Mac.
No macOS kernel extension, reduced security, Docker changes,
automatic startup, or broad host filesystem sharing.

## Chosen approach

Use a standalone QEMU ARM64 guest with Apple HVF acceleration. The alternative
Docker Desktop USB/IP route requires both a USB/IP bridge and adapting its
managed Linux kernel. A native macOS DriverKit route needs signing capabilities
not available to this user and has an unproven Wi-Fi/AP integration path.

Guest: Ubuntu 22.04 ARM64, 2 vCPUs, 2 GiB RAM, 12 GiB sparse disk. Management
SSH listens on Mac loopback port 22089 only, using a project-specific key.
Guest outbound networking uses QEMU user networking. Wireless clients now use
guest IPv4 forwarding and masquerading to this uplink. Private/LAN destinations
are blocked for forwarded clients. Mac access remains an explicitly scoped
proxy to a test endpoint, not unrestricted access to all Mac services.

## Checks in order

1. Verify the official image SHA256 and boot the guest.
2. See only the target USB device in the guest; verify A69C:8D80.
3. Build the vendor Linux driver against the running guest kernel.
4. Load the vendor firmware into device RAM and verify runtime enumeration
  and a wireless interface. USB re-enumeration was initially an unproven gate.
5. Verify AP capability, configure WPA2 and DHCP, and start the hotspot.
6. Connect a real phone and fetch the Mac test endpoint through that hotspot.

Stop at a failed hardware gate instead of claiming hotspot success. Never
flash persistent device storage. Do not capture unrelated USB devices.

## Existing native probe evidence

The previous native probe switched the installer disk A69C:5723 into
A69C:8D80 using a normal disk eject. A read-only chip register request at
0x40500000 returned 0xF9078820, identifying revision U03. Firmware has not
been loaded by that probe. The later VM hotspot tests are recorded below.

## Local controls

- Double-click `~/Desktop/启动 AX900 热点.app` to start the complete hotspot.
- Double-click `~/Desktop/停止 AX900 热点.app` to shut it down cleanly.
- CLI equivalents: `/usr/bin/python3 vm/hotspot.py start`, `stop`, or `status`
  from the project root.
- Low-level VM boot only: `bash vm/start.sh` (foreground, no hotspot setup).
- Run a guest command: `bash vm/ssh.sh uname -a`.
- Shut the guest down: `bash vm/ssh.sh sudo poweroff`.
- Logs, private key, disk and QMP socket are in ignored `vm/state/`.
- Downloaded base image and checksum manifest are in ignored `vm/images/`.
- Cloud-init seed is machine-specific and ignored; it disables password login.

No VM is automatically started at Mac login. Keep the Mac awake and connected
to its upstream network. The launchers use this project at its current absolute
path; do not move or delete the project without rebuilding them.

The controller checks process identity and uses a lock to avoid overlapping
start/stop operations. Starting an already healthy hotspot does not restart it.
It detaches QEMU, waits for SSH, copies the saved configuration, restores guest
services/firewall/NAT, and verifies the Mac proof endpoint. If the dongle is in
installer-disk mode, it normally ejects only the disk under USB A69C:5723; it
does not erase disks. Stopping requests a normal guest poweroff, verifies QEMU
has exited, and removes only this project's Mac proof service. It never kills
an unrelated process or force-kills a hung VM.

Rebuild the two desktop applications: `bash vm/build-launchers.sh`.
Run parser/controller tests and shell syntax checks: `make test`.
The proof server currently uses the existing Node installation at
`~/.nvm/versions/node/v22.19.0/bin/node`; update `hotspot.py` if that version
is removed. The controller itself uses `/usr/bin/python3`.

## Internet sharing

`enable-internet.sh` runs as root **inside the prepared guest**, after the AP,
DHCP and Mac proxy services have been started and `dnsmasq.conf` copied to
`/home/lab/`. It changes only guest firewall rules and runtime IPv4 forwarding.
Run it from the Mac with:

```sh
bash vm/ssh.sh 'sudo bash /home/lab/enable-internet.sh'
```

Clients must reconnect to receive the new DHCP gateway and DNS, both
192.168.77.1. DNS is forwarded to QEMU's 10.0.2.3 resolver. The connection path
is phone -> AX900 -> Linux VM NAT -> QEMU -> Mac upstream network. macOS
Internet Sharing and host firewall settings are not changed. This does not
configure inheritance of a Mac application's HTTP proxy settings.

To disable client internet forwarding immediately:

```sh
bash vm/ssh.sh 'sudo sysctl -w net.ipv4.ip_forward=0'
```

The original DHCP-only configuration and pre-change firewall snapshot are in
the guest at `/home/lab/dnsmasq.local-only.conf` and
`/home/lab/iptables.before-internet.rules`. AP services and forwarding are still
runtime-only: the desktop start controller restores them on each VM boot.

## Observed status (2026-12-08, 22:03 Asia/Shanghai)

- QEMU 11.1.4 installed. Its required Homebrew dependencies were installed or
  upgraded; the previous OpenSSL 3 default CLI links were restored afterward.
- Image `jammy/20261109/jammy-server-cloudimg-arm64.img` downloaded via USTC
  and checked against Ubuntu's HTTPS checksum manifest:
  `e429865ad84a083a84fdbd51bf6fd6e4174bbb1610ba0d72ca01014c656d45bc`.
- Guest boots with kernel `5.15.0-203-generic`. The vendor driver builds and
  loads without source changes. Raw build output is kept locally and excluded
  from this repository.
- Firmware loading succeeded. This specific dongle changes from A69C:8D80
  to **368B:8D85**, not A69C:8D81. Both observed identities are matched by
  the startup script. Runtime interface: `wlx6c1ff7f99520`.
- AP service reports `AP-ENABLED`, SSID `AX900-Mac-Test`, WPA2-CCMP, channel 6,
  20 MHz. AP capability and service status do NOT prove client connectivity.
- DHCP range: 192.168.77.10-50; gateway and DNS are 192.168.77.1.
  IPv4 forwarding and subnet-scoped masquerading are enabled; IPv6 forwarding
  remains disabled. Guest wireless INPUT permits DHCP, DNS, ICMP and TCP 8080
  only; wireless IPv6 INPUT is dropped. Forwarded private/LAN destinations
  and unsolicited inbound connections are blocked.
- Mac test server listens on 127.0.0.1:18890. The guest proxy at
  http://192.168.77.1:8080 forwards ONLY to that endpoint. Both the direct
  guest-to-Mac request and guest-to-proxy-to-Mac request returned the proof.
- **Phone-to-Mac acceptance passed.** The user confirmed the Mac proof page;
  DHCP issued a lease and the Mac log recorded the phone browser request at
  21:56:07. Initial attempts reported `POSSIBLE-PSK-MISMATCH`; simplifying the
  test password and restarting the AP was followed by a successful connection.
  Current credentials remain in ignored, mode-600 `state/hostapd.conf`.
- Internet prerequisites verified: DNS via 192.168.77.1 resolves, and HTTPS
  from the guest with source 192.168.77.1 returns HTTP 200 through the NAT rule.
  That source-bound check does not exercise FORWARD.
- **Phone-to-internet acceptance passed.** The user confirmed Baidu opens.
  At 22:04:34 Asia/Shanghai the phone renewed DHCP and received both gateway
  and DNS 192.168.77.1. A subsequent check recorded 3,082 outbound and 2,656
  return packets on the WLAN/uplink FORWARD rules, with 331 connections
  matching masquerading. AP, DHCP/DNS and Mac proxy services remain active.
- A short EAPOL-only diagnostic capture was stopped. It remains private in
  the guest at `/home/lab/eapol.pcap` (mode 600); no capture is left running.

The VM is currently running in a detached session (PID recorded in
`state/qemu.pid`). `launchctl submit` did not start the VM reliably, so its
failed job was removed. QEMU `-daemonize` is also unsuitable here because
of macOS Objective-C fork safety; do not disable that safety check.
The Mac-only proof server is the temporary launchd job `local.ax900-lab.test`.
Stop it with `launchctl remove local.ax900-lab.test`; stop the VM with the SSH
poweroff command above. No login/startup plist was installed.

## One-click verification (2026-12-08)

- All 11 native parser checks and 7 controller tests pass, including the
  publication-time check that credentials are read from local configuration.
- Repeated start on a running hotspot returns without launching another VM.
- Stop completed a normal guest shutdown; ports 22089 and 18890 were closed.
- Opening the compiled desktop start app restored the VM and hotspot.
  The controller reported RUNNING, hostapd reported ENABLED, the Mac proxy
  returned its proof, and a guest HTTPS request returned HTTP 200.
- The phone's earlier Mac/internet acceptance passed before this restart.
  No phone was connected at the post-restart check; reconnect it to resume use.

This is still a hardware experiment, not a production-ready router. Sleep,
unexpected USB removal and upstream network changes have not been tested.
