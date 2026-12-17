# fanchmwrt-ax6

红米 AX6（Redmi AX6 / RA69，Qualcomm IPQ8071A，`qualcommax/ipq807x`）的 fanchmwrt 固件 GitHub Actions 构建脚手架。

- 基座：`https://github.com/fanchmwrt/fanchmwrt` 分支 `fanchmwrt-25.12.6`（`r33311-981c978eff`，即 OpenWrt 25.12.6）
- 目标：`CONFIG_TARGET_qualcommax_ipq807x_DEVICE_redmi_ax6-stock=y`（**stock 布局**，适配 Skylakc 社区 U-Boot/MIBIB 的合并单 rootfs 大分区）
- 产物：`openwrt-25.12.6-qualcommax-ipq807x-redmi_ax6-stock-squashfs-factory.ubi`（U-Boot Web 刷入）+ `...-redmi_ax6-stock-squashfs-sysupgrade.bin`（之后 LuCI 升级用）+ manifest / profiles.json / sha256sums 等

## 分区布局（重要，必读）

红米 AX6 有两套互不兼容的分区布局，详见 [`docs/ax6-partition-layout.md`](docs/ax6-partition-layout.md)：

- **`redmi_ax6`（OpenWrt / fanchmwrt 官方源码原有）**：固定分区 `ubi_kernel` @ `0xa00000`（36.06 MiB）+ `rootfs` @ `0x2dc0000`（82.13 MiB），FIT `root=/dev/ubiblock0_0`。需要匹配的 OpenWrt/自定义 bootloader。
- **`redmi_ax6-stock`（本仓库实际构建）**：分区表来自 MIBIB/SMEM，Skylakc 的 `ax6-uboot-mibib.bin` 把 NAND 合并为单个 `rootfs` @ `0xa00000` 大小 `0x6640000`（102.25 MiB）+ `rsvd0`；DTS `ipq8071-ax6-stock.dts`，`qcom,smem-part`，FIT `root=/dev/ubiblock0_1`；sysupgrade 写入单一 `rootfs` 分区。

> 历史问题：v1 按 `redmi_ax6` 构建，fanchmwrt 官网固件也是这个布局，和 Skylakc U-Boot 的合并单 rootfs 分区不匹配，刷入后无法启动（无 IP、10.0.0.1 不通）。
> 现已改为 `redmi_ax6-stock`，通过 `patches/100-ax6-stock-layout.patch` 给 fanchmwrt 补上该设备（DTS、`ipq807x.mk`、01_leds、02_network、platform.sh、bootcount、11-ath11k-caldata、uboot-envtools）。

## 与 fanchmwrt 默认的核对结果

核对 `fanchmwrt/fanchmwrt @ fanchmwrt-25.12.6` 后，各项的实际情况：

| 需求 | fanchmwrt 默认有没有 | 本脚手架的处理 |
|---|---|---|
| OpenClash | 无（不在任何 feed） | `build.sh` 按提交号浅拉 `vernesong/OpenClash`，把 `luci-app-openclash` 放进 `package/` |
| UPnP | `luci-app-upnp` 已在 `DEFAULT_PACKAGES.router`；`firewall4` 已默认 | 只补 `luci-i18n-upnp-zh-cn`、`miniupnpd-nftables` |
| 私网 IP 日志降级 | 无（pinned packages feed 的 miniupnpd 2.3.9 没补丁） | `patches/900-quiet-private-ip-log.patch` 构建时注入 feed |
| 中文界面 | 只有 fwx 插件自带的中文；无基础界面中文，未设默认语言 | `packages.txt` 加 `luci-i18n-{base,firewall,package-manager,upnp}-zh-cn`，`files/etc/uci-defaults/35-luci-lang-zh-cn` 首启设 `luci.main.lang=zh_cn` |
| 默认 LAN 10.0.0.1 | 无（`config_generate` 默认 192.168.1.1） | `files/etc/board.d/99-lan-ip` + `files/lib/preinit/05_preinit_ip` |
| 国内软件源 | 默认 `downloads.openwrt.org` | `make VERSION_REPO=清华` 作主源，`files/etc/uci-defaults/36-apk-mirror-fallback` 首启追加南大备用 |
| Web 服务器 | `uhttpd`（无 nginx） | 不动 |
| 主题 | `luci-theme-fanchmwrt` | 不动 |
| 分区布局 | 仅 `redmi_ax6`（`ubi_kernel` @0xa00000 + 扩展 `rootfs` @0x2dc0000） | `patches/100-ax6-stock-layout.patch` 补出 `redmi_ax6-stock`（合并单 `rootfs` @0xa00000，适配 Skylakc U-Boot/MIBIB） |

## 额外集成清单

- **OpenClash**：`vernesong/OpenClash`（当前 pin `e553e82`，包版本 0.48.002）。依赖由包自身 `DEPENDS` 拉取：`bash`、`curl`、`ruby`、`ruby-yaml`、`unzip`、`dnsmasq-full`（fanchmwrt 默认已是 full）、`kmod-tun` / `kmod-inet-diag` / `kmod-nft-tproxy` / `ip-full`（fanchmwrt 默认已含）。构建脚本给 OpenClash Makefile 补了 `PKG_BUILD_DEPENDS += luci-base/host`，防止并行编译时 `po2lmo` 还没生成。
  - **注意**：`luci-app-openclash` 只含 LuCI 界面和脚本，**不含 clash/mihomo 内核二进制**；刷机后需在 OpenClash 页面「插件设置/内核更新」里下载，或自行上传到 `/etc/openclash/core/`。
- **中文界面**：`luci-i18n-base-zh-cn`、`luci-i18n-firewall-zh-cn`、`luci-i18n-package-manager-zh-cn`、`luci-i18n-upnp-zh-cn`；首启 `luci.main.lang=zh_cn`。
- **UPnP**：`luci-app-upnp`（默认已含）+ `luci-i18n-upnp-zh-cn` + `miniupnpd-nftables`；默认仍关闭，在 LuCI 里手动开。
- **私网 IP 日志降噪**：`patches/900-quiet-private-ip-log.patch` 把 miniupnpd 2.3.9 里 `private/reserved address ... is not suitable for external IP` 等几条降到 `LOG_DEBUG`（默认 `-v0` 的 `setlogmask` 丢弃，只有 LuCI 勾「附加日志」才可见）。版本不是 2.3.9 会 skip 并 warning。
- **默认 LAN**：`10.0.0.1/24`（`board.d/99-lan-ip` 写 board.json；`lib/preinit/05_preinit_ip` 让 failsafe 也是 `10.0.0.1`）。
- **软件源**：主源清华 `https://mirrors.tuna.tsinghua.edu.cn/openwrt/releases/25.12.6`（`make VERSION_REPO=` 传入，因 `CONFIG_VERSION_REPO` 会被 `defconfig` 重置）；首启 `36-apk-mirror-fallback` 按同路径追加南大 `https://mirror.nju.edu.cn/openwrt/...` 作备用。

## 默认账号

与 fanchmwrt/OpenWrt 默认一致：用户名 `root`，密码 `password`，LAN `http://10.0.0.1`。首次登录后请改密码。

## 刷机（Skylakc U-Boot，合并单 rootfs 布局）

U-Boot 来自 <https://github.com/Skylakc/Redmi-AX6-Auto-Flash-Script>（`ax6-uboot-mibib.bin` + `uboot-ax6.bin`，U-Boot Web `uboot2.0 version:21.12.26`）：

1. 断电 → 按住 Reset → 上电约 10 秒，网线接 LAN 口，电脑设为 `192.168.1.10/24`，浏览器开 `http://192.168.1.1` 进 U-Boot Web。
2. 上传 **`openwrt-25.12.6-qualcommax-ipq807x-redmi_ax6-stock-squashfs-factory.ubi`**（form 字段 `name="firmware"`）刷入并等待自动重启（首次启动 2–5 分钟）。
3. 电脑改回 DHCP，访问 `http://10.0.0.1`（`root` / `password`）；以后升级用 `*-redmi_ax6-stock-squashfs-sysupgrade.bin`（LuCI 或 SSH `sysupgrade`，走单一 `rootfs` 分区）。
4. **不要**在这套 U-Boot 上刷 `redmi_ax6`（无 `-stock`）镜像；如果以后换了别的 bootloader/MIBIB，请按对应布局重新构建。

## 校验与体积上限

- `build.sh` 打包后会校验：补丁生效（DTS 与 `Device/redmi_ax6-stock`）、`profiles.json` 含 `redmi_ax6-stock`、rootfs 内容（distfeeds 域名、`99-lan-ip` / `05_preinit_ip`、4 个 uci-defaults 文件、OpenClash、miniupnpd + luci-app-upnp 菜单、`uhttpd` 存在且无 `nginx`）。
- 镜像体积上限 `107,479,040` 字节（`0x6640000`，MIBIB 合并 `rootfs` 分区大小 102.25 MiB），超出直接 fail。

## 触发

推 `main`（改变 `packages.txt` / `files/` / `scripts/` / `patches/` / `docs/` / workflow）或在 Actions 页手动 `workflow_dispatch`。产物在 run 的 Artifacts `fanchmwrt-ax6-stock`。
