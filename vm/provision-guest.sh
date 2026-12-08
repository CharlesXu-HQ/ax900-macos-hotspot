#!/bin/bash
set -euo pipefail
test "$(uname -s)" = Linux
test "$(uname -m)" = aarch64
test "$(hostname)" = ax900-lab
cd /home/lab
APT=(sudo env DEBIAN_FRONTEND=noninteractive apt-get
  -o Dir::Etc::sourcelist=/home/lab/apt-sources.list
  -o Dir::Etc::sourceparts=-
  -o Acquire::Retries=2)
"${APT[@]}" update
# Keep packaged AP services inactive until the hardware checks have passed.
sudo systemctl mask hostapd.service
"${APT[@]}" install -y --no-install-recommends build-essential \
  "linux-headers-$(uname -r)" "linux-modules-extra-$(uname -r)" \
  hostapd dnsmasq-base iw rfkill usbutils socat
tar --no-same-owner -xzf vendor-driver.tar.gz
cd aic8800_linux_driver/drivers/aic8800
make -j2
modinfo aic_load_fw/aic_load_fw.ko
modinfo aic8800_fdrv/aic8800_fdrv.ko
