#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
QEMU=/opt/homebrew/bin/qemu-system-aarch64
FIRMWARE=/opt/homebrew/share/qemu/edk2-aarch64-code.fd
STATE="$PWD/state"
test -f "$STATE/disk.qcow2"
test -f "$STATE/seed.iso"
if test -f "$STATE/qemu.pid" && kill -0 "$(cat "$STATE/qemu.pid")" 2>/dev/null; then
  echo 'The AX900 test VM is already running.' >&2
  exit 1
fi
if lsof -nP -iTCP:22089 -sTCP:LISTEN >/dev/null 2>&1; then
  echo 'Local port 22089 is occupied; no VM started.' >&2
  exit 1
fi
# Keep QEMU in the foreground to avoid Objective-C's post-fork restriction.
exec "$QEMU" \
  -name ax900-local-link \
  -machine virt -accel hvf -cpu host -smp 2 -m 2048 \
  -bios "$FIRMWARE" \
  -drive "if=virtio,format=qcow2,file=$STATE/disk.qcow2" \
  -drive "if=virtio,format=raw,readonly=on,file=$STATE/seed.iso" \
  -netdev user,id=mgmt,hostfwd=tcp:127.0.0.1:22089-:22 \
  -device virtio-net-pci,netdev=mgmt,mac=52:54:00:a9:00:01 \
  -device qemu-xhci,id=xhci \
  -device usb-host,id=ax900-loader,vendorid=0xa69c,productid=0x8d80 \
  -device usb-host,id=ax900-runtime,vendorid=0x368b,productid=0x8d85 \
  -display none -serial "file:$STATE/serial.log" \
  -qmp "unix:$STATE/qmp.sock,server=on,wait=off" \
  -pidfile "$STATE/qemu.pid" -D "$STATE/qemu.log"
