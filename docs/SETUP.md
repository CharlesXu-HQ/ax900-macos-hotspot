# 环境准备

这份说明用于恢复实验环境。**当前桌面入口是运行控制器，不是 VM 创建器。** 不要覆盖已有 `vm/state/`；其中包含本机磁盘、密钥和密码。

## 前提

- Apple Silicon Mac、Xcode Command Line Tools、Homebrew QEMU。
- `/usr/bin/python3` 和现有 Node.js；检查 `vm/hotspot.py` 中 `NODE` 是否指向有效安装。
- 本次使用 UGREEN AX900 / AIC8800D80 U03。其他样本先确认 USB ID 与驱动。
- 原生 probe 的 Makefile 目标为 macOS 26；仅运行 VM 不会加载 macOS 驱动。

## 外部文件

| 文件 | 来源 / 实测 SHA256 |
| --- | --- |
| Ubuntu ARM64 cloud image | [Ubuntu jammy 20261109](https://cloud-images.ubuntu.com/jammy/20261109/jammy-server-cloudimg-arm64.img) |
| Ubuntu 镜像 SHA256 | `e429865ad84a083a84fdbd51bf6fd6e4174bbb1610ba0d72ca01014c656d45bc` |
| 厂商 Linux 驱动 | [UGREEN 下载页](https://www.lulian.cn/download/462.html)，[已使用的压缩包](https://download.lulian.cn/2026-drive/UGREEN_AIC-AX900_LinuxDriver_V1.1.zip) |
| 驱动包 SHA256 | `85d3e0d62d82f874ad3aa3fe12061658aeca570adfeccff526c055a5e6218bd6` |

上述文件不进入 Git。驱动下载可能需要从厂商页面进入；不要运行随网卡提供的 Windows EXE。镜像可使用可信镜像站加速，但必须与 Ubuntu 官方校验清单核对。升级内核前应重新验证厂商模块能否编译和加载。

## 1. 准备本地状态

从项目根目录执行以下操作，仅适用于新的空环境：

```sh
mkdir -p vm/state vm/images vm/seed
chmod 700 vm/state vm/seed
ssh-keygen -t ed25519 -N '' -f vm/state/id_ed25519
```

专用 SSH 私钥只用于这个回环管理 VM，禁止上传。将下载并校验的 cloud image 放到 `vm/images/`，再创建 12 GiB 写时复制磁盘：

```sh
/opt/homebrew/bin/qemu-img create -f qcow2 -F qcow2 \
  -b "$PWD/vm/images/jammy-server-cloudimg-arm64.img" vm/state/disk.qcow2 12G
```

## 2. 制作 cloud-init seed

按 `vm/examples/user-data.example` 和 `meta-data.example` 准备本机 `vm/seed/user-data`、`vm/seed/meta-data`，用上一步生成的 `.pub` 内容替换模板占位符。保留用户名 `lab` 和主机名 `ax900-lab`，当前脚本会验证该身份。

```sh
hdiutil makehybrid -o vm/state/seed.iso -joliet -iso \
  -default-volume-name cidata vm/seed
```

不要添加 HFS 混合选项，本次测试中那种 seed 未被 cloud-init 正确识别。seed、磁盘和私钥必须配套；修改 seed 不等于会重新初始化已有磁盘。

## 3. 首次启动并构建客户机驱动

首次可运行 `bash vm/start.sh`，保持终端打开，在另一终端用 `bash vm/ssh.sh uname -a` 检查 SSH。

解压厂商 ZIP，将其 `aic8800_linux_driver` 目录打包为 `vendor-driver.tar.gz`，连同 `vm/provision-guest.sh`、`vm/apt-sources.list` 上传到客户机 `/home/lab/`。可使用如下 SCP 参数，文件名按实际准备的文件填写：

```sh
scp -F /dev/null -P 22089 -i vm/state/id_ed25519 \
  -o IdentitiesOnly=yes -o UserKnownHostsFile=vm/state/known_hosts \
  vm/provision-guest.sh vm/apt-sources.list vendor-driver.tar.gz lab@127.0.0.1:/home/lab/
bash vm/ssh.sh 'bash /home/lab/provision-guest.sh'
```

该脚本安装编译依赖并编译模块，不执行整个厂商安装脚本。确认编译成功后，在**客户机**安装模块和固件：

```sh
sudo cp -a /home/lab/aic8800_linux_driver/fw/aic8800D80 /lib/firmware/
cd /home/lab/aic8800_linux_driver/drivers/aic8800
sudo make install
sudo modprobe aic_load_fw
```

检查 `lsusb`、`iw dev`、`iw list` 和 `dmesg`，确认运行态设备和 AP 能力。必要时重启客户机验证自动加载，不要把客户机驱动安装到 Mac。

## 4. 配置本机热点

根据 `vm/examples/hostapd.conf.example` 准备 `vm/state/hostapd.conf`，填写实际无线接口和自己的强密码，权限设为 `600`。模板中的占位密码不可直接使用。

本次实现的接口名是 `wlx6c1ff7f99520`。不同网卡需要同步修改 `vm/dnsmasq.conf`、`vm/guest-start.sh`、`vm/enable-internet.sh` 和 `vm/hotspot.py` 的健康检查，避免使用不匹配的接口。保留客体上行接口 `enp0s1` 前也应先核实。

准备完成后运行：

```sh
make test
bash vm/build-launchers.sh
/usr/bin/python3 vm/hotspot.py start
```

## 5. 验收

1. 手机连接热点，IP 使用 DHCP，确认获得 `192.168.77.x` 地址。
2. 打开 `http://192.168.77.1:8080`，应返回 `AX900 -> Mac OK`。
3. 关闭手机移动数据后访问公网网站，同时检查客户机 FORWARD 计数。
4. 正常停止后确认本机端口 `22089`、`18890` 不再监听，再验证完整启动。

密码错误时先忘记热点再连接，保留 WPA2，不要改成开放热点。分享诊断信息前先去掉密钥、密码、设备标识和原始抓包。检查结果与已知限制见 [运行记录](../vm/README.md)。
