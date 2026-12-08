# AX900 macOS Hotspot

让 UGREEN AX900 USB 无线网卡在 Apple Silicon Mac 上提供独立 Wi-Fi 热点：手机连接后，可以访问指定的 Mac 服务，也可以通过 Mac 的现有网络上网。

**当前是经过实机验证的实验实现，不是原生 macOS 无线驱动，也不是克隆后即可使用的通用安装器。** 一键启动依赖已经准备好的 Linux 虚拟机；磁盘、密钥、密码和第三方驱动不随仓库上传。

## 解决什么问题

当上游 Wi-Fi 开启客户端隔离，手机无法直接访问同一 Wi-Fi 下的 Mac 时，使用 USB 网卡建立独立接入网络。Mac 自带 Wi-Fi 继续用于上网，两条连接各司其职。

```text
手机 / 平板
    |
    | WPA2 Wi-Fi: AX900-Mac-Test
    v
UGREEN AX900 USB 网卡
    | USB passthrough
    v
Ubuntu ARM64 VM (QEMU + Apple HVF)
    |-- hostapd: Wi-Fi AP
    |-- dnsmasq: DHCP + DNS, 192.168.77.1
    |-- socat: TCP 8080 -> Mac 的 127.0.0.1:18890
    `-- iptables: IPv4 forwarding + NAT
              |
              v
        QEMU 用户态网络 -> Mac 当前网络 -> 互联网
```

## 当前能力

- 桌面“启动 AX900 热点”和“停止 AX900 热点”应用，无需手动打开终端。
- 自动启动专用 VM、恢复热点服务、防火墙、DNS 和上网转发。
- 重复启动复用健康实例；并发操作使用文件锁保护。
- 正常关闭虚拟机，只移除本项目的测试服务，不强杀未知进程。
- 识别本设备安装盘模式，并使用正常弹出切换，绝不格式化磁盘。
- 保留原生 Objective-C 只读 USB 探测工具与测试，方便排查芯片和设备描述符。

## 已验证环境

| 项目 | 实测值 |
| --- | --- |
| Mac | Apple M5 Pro / macOS 26.6.2 |
| 网卡 | UGREEN AX900，AIC8800D80，U03 修订 |
| USB 模式 | `A69C:5723` -> `A69C:8D80` -> `368B:8D85` |
| QEMU | 11.1.4，HVF，2 vCPU / 2 GiB RAM |
| 客户机 | Ubuntu 22.04 ARM64，内核 `5.15.0-203-generic` |
| 无线 | WPA2-PSK / CCMP，2.4 GHz，信道 6，20 MHz |
| 结果 | 手机访问 Mac 测试页成功；手机经 Mac 访问百度成功；完整停启通过 |

这些是 2026-12-08 的测试结果，不代表其他 AX900 批次、内核或 macOS 版本已经兼容。

## 使用

已有本地 VM 的机器：

```sh
make test
bash vm/build-launchers.sh
/usr/bin/python3 vm/hotspot.py start
/usr/bin/python3 vm/hotspot.py status
/usr/bin/python3 vm/hotspot.py stop
```

之后也可直接双击桌面应用。热点密码保存在本机 `vm/state/hostapd.conf`，不会写进仓库；`info` 子命令会在本地显示连接信息，请勿把输出贴到公开日志。

新机器先阅读 [环境准备](docs/SETUP.md)。当前无线接口名在脚本中按实测网卡固定，迁移到另一张网卡时需要检查并调整。启动器构建时记录控制器所在路径，移动项目后需要重新构建。

## 安全边界

- 不安装 macOS 内核扩展，不降低 SIP 或系统安全策略，不修改 Mac 的系统共享、防火墙或现有 Wi-Fi 配置。
- 不改 Docker Desktop；使用独立 QEMU 虚拟机。Linux 驱动和固件仅用于客户机，固件按厂商正常路径加载到设备 RAM。
- 管理 SSH 仅监听 Mac 回环地址 `127.0.0.1:22089`，使用专用密钥。
- 手机只能访问客户机的 DHCP、DNS、ICMP 和指定 Mac 测试端口；其他 Mac 本地服务不自动开放。
- 上网转发只开放公网方向，阻断转发到私网、上游 LAN、回环和私有隧道地址；IPv6 转发关闭。
- 不会自动继承 Mac 应用层 HTTP 代理配置，也不是用于绕过组织网络安全政策的工具。

## 限制

Mac 必须保持联网和不休眠；未设置开机自启。睡眠唤醒、USB 意外拔出、上游切网、吞吐量和长时间稳定性尚未系统验证。上游仍可能需要门户登录或遵守网络管理要求。

当前实现保留了本机验证时的接口名、Node 版本路径和 Homebrew 布局；不是跨机器自动适配的软件包。

## 项目内容

- [方案与取舍](docs/ARCHITECTURE.md)
- [环境准备与第三方依赖](docs/SETUP.md)
- [详细验证记录与运维](vm/README.md)
- `src/probe.m`：原生只读 USB 探测与解析测试。
- `vm/hotspot.py`：Mac 启停控制器。
- `vm/guest-start.sh` / `vm/enable-internet.sh`：客户机服务和转发配置。
- `vm/*.applescript` / `vm/build-launchers.sh`：桌面入口源码与构建。
- `vm/examples/`：脱敏配置模板，不包含可用密码或 SSH 公钥。

仓库不包含厂商驱动、固件、Windows 安装包、Ubuntu 镜像、VM 磁盘、SSH 密钥、抓包或原始日志。第三方组件请从原始来源获取并遵循各自许可；本仓库不替它们授予再分发许可。
