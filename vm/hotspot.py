#!/usr/bin/python3
"""Local controller for this dedicated AX900 guest; no host network changes."""
import argparse
import configparser
import fcntl
import json
from pathlib import Path
import plistlib
import re
import shlex
import socket
import subprocess
import sys
import time
import urllib.request

ROOT = Path(__file__).resolve().parent
STATE = ROOT / "state"
QEMU = "/opt/homebrew/bin/qemu-system-aarch64"
NODE = Path.home() / ".nvm/versions/node/v22.19.0/bin/node"
PROOF_LABEL = "local.ax900-lab.test"


def run(args, check=True, timeout=30):
    result = subprocess.run([str(a) for a in args], capture_output=True,
                            text=True, timeout=timeout)
    if check and result.returncode:
        raise RuntimeError(result.stderr.strip() or result.stdout.strip() or
                           "Command failed: " + str(args[0]))
    return result


def ssh(command, check=True, timeout=30):
    return run(["/bin/bash", ROOT / "ssh.sh", command], check, timeout)


def owned_vm_command(command):
    args = shlex.split(command)
    disk = "file=" + str(STATE / "disk.qcow2")
    return (bool(args) and args[0] == QEMU and
            any(args[i:i + 2] == ["-name", "ax900-local-link"] for i in range(len(args))) and
            any(disk in arg.split(",") for arg in args))


def vm_pid():
    try:
        pid = int((STATE / "qemu.pid").read_text().strip())
    except (FileNotFoundError, ValueError):
        return None
    if pid < 2:
        return None
    process = run(["/bin/ps", "-p", pid, "-o", "command="], check=False)
    return pid if process.returncode == 0 and owned_vm_command(process.stdout) else None


def walk(nodes):
    for node in nodes:
        yield node
        yield from walk(node.get("IORegistryEntryChildren", []))


def installer_disks(tree):
    return sorted({child["BSD Name"] for node in walk(tree)
                   if (node.get("idVendor"), node.get("idProduct")) == (0xA69C, 0x5723)
                   for child in walk([node])
                   if re.fullmatch(r"disk\d+", child.get("BSD Name", ""))})


def launch_vm():
    tree = plistlib.loads(run(["/usr/sbin/ioreg", "-a", "-r", "-c",
                              "IOUSBHostDevice"]).stdout.encode())
    for disk in installer_disks(tree):
        # Normal eject of this dongle's installer, never erase or forced unmount.
        run(["/usr/sbin/diskutil", "eject", "/dev/" + disk])
        time.sleep(2)
    with socket.socket() as probe:
        probe.settimeout(1)
        if probe.connect_ex(("127.0.0.1", 22089)) == 0:
            raise RuntimeError("Port 22089 is occupied by another process; nothing was stopped.")
    (STATE / "qemu.pid").unlink(missing_ok=True)
    with (STATE / "stderr.log").open("ab", buffering=0) as log:
        child = subprocess.Popen(["/bin/bash", ROOT / "start.sh"],
                                 stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                                 start_new_session=True)
    time.sleep(1)
    if child.poll() is not None:
        raise RuntimeError("VM failed to start. See " + str(STATE / "stderr.log"))


def wait_for_ssh():
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        if ssh("true", check=False).returncode == 0:
            return
        if not vm_pid():
            raise RuntimeError("VM exited during boot. See " + str(STATE / "stderr.log"))
        time.sleep(2)
    raise RuntimeError("VM SSH did not become ready within 90 seconds.")


def proof_job():
    job = run(["/bin/launchctl", "list", PROOF_LABEL], check=False)
    if job.returncode == 0 and str(ROOT / "mac-test.mjs") not in job.stdout:
        raise RuntimeError("The proof service label belongs to another command; refusing to change it.")
    return job.returncode == 0


def ensure_proof():
    if not proof_job():
        if not NODE.is_file():
            raise RuntimeError("The configured Node executable is missing: " + str(NODE))
        run(["/bin/launchctl", "submit", "-l", PROOF_LABEL,
             "-o", STATE / "mac-test.log", "-e", STATE / "mac-test-error.log",
             "--", NODE, ROOT / "mac-test.mjs"])
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    for attempt in range(10):
        try:
            with opener.open("http://127.0.0.1:18890/healthz", timeout=2) as response:
                if json.load(response).get("test") == "ax900-local-link-20261208":
                    return
        except (OSError, ValueError):
            pass
        time.sleep(0.5)
    raise RuntimeError("Mac proof server is not healthy; check port 18890 and mac-test-error.log.")


def remove_proof():
    if proof_job():
        run(["/bin/launchctl", "remove", PROOF_LABEL])


def healthy():
    return ssh("systemctl is-active --quiet ax900-ap ax900-dhcp ax900-mac-proxy && "
               "test \"$(cat /proc/sys/net/ipv4/ip_forward)\" = 1 && "
               "sudo hostapd_cli -i wlx6c1ff7f99520 status | grep -qx state=ENABLED && "
               "curl -fsS --max-time 4 http://192.168.77.1:8080/healthz >/dev/null",
               check=False).returncode == 0


def connection_info():
    config = configparser.ConfigParser(interpolation=None)
    config.read_string("[ap]\n" + (STATE / "hostapd.conf").read_text())
    return ("Wi-Fi: " + config["ap"]["ssid"] + "\nPassword: " +
            config["ap"]["wpa_passphrase"] + "\nMac: http://192.168.77.1:8080")


def start():
    existing = vm_pid()
    if existing:
        ensure_proof()
        if healthy():
            print("AX900-Mac-Test is already running.")
            return
    try:
        if not existing:
            launch_vm()
        wait_for_ssh()
        ensure_proof()
        run(["/usr/bin/scp", "-F", "/dev/null", "-P", "22089",
             "-i", STATE / "id_ed25519", "-o", "IdentitiesOnly=yes",
             "-o", "UserKnownHostsFile=" + str(STATE / "known_hosts"),
             "-o", "StrictHostKeyChecking=yes", ROOT / "guest-start.sh",
             ROOT / "enable-internet.sh", ROOT / "dnsmasq.conf",
             STATE / "hostapd.conf", "lab@127.0.0.1:/home/lab/"])
        ssh("sudo bash /home/lab/guest-start.sh", timeout=100)
        if not healthy():
            raise RuntimeError("Hotspot services did not pass their readiness checks.")
    except Exception:
        if not existing:
            try:
                stop()
            except Exception as cleanup_error:
                print("Cleanup needs attention: " + str(cleanup_error), file=sys.stderr)
        raise
    print("AX900-Mac-Test started. Mac access and internet forwarding are ready.")


def stop():
    if vm_pid():
        # SSH can exit 255 during a successful guest shutdown. Never kill by stale PID.
        ssh("sudo /sbin/poweroff", check=False)
        deadline = time.monotonic() + 40
        while vm_pid() and time.monotonic() < deadline:
            time.sleep(1)
        if vm_pid():
            raise RuntimeError("Guest did not shut down cleanly; no force-kill was attempted.")
    remove_proof()
    print("AX900 hotspot stopped. Mac upstream network was not changed.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["start", "stop", "status", "info"])
    args = parser.parse_args()
    if sys.platform != "darwin":
        raise RuntimeError("Run this controller on the Mac, not inside the guest.")
    with (STATE / "control.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("A hotspot operation is already in progress. Please wait.")
        if args.action == "info":
            print(connection_info())
        elif args.action == "status":
            print("RUNNING" if vm_pid() and healthy() else "STOPPED_OR_NOT_READY")
        else:
            {"start": start, "stop": stop}[args.action]()


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
