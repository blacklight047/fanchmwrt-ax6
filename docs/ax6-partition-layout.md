# 红米 AX6 分区布局说明（为什么必须用 `redmi_ax6-stock`）

> 结论：红米 AX6（RA69，IPQ8071A，128 MB NAND）存在两套互不兼容的分区布局。
> Skylakc 社区 U-Boot（`ax6-uboot-mibib.bin` + `uboot-ax6.bin`，U-Boot Web 显示 `uboot2.0 version:21.12.26`）
> 属于**合并单 rootfs 大分区**，对应 ImmortalWrt 的 `redmi_ax6-stock`；
> 而 **fanchmwrt / OpenWrt 官方源码里的 `redmi_ax6` 是 `ubi_kernel` + 扩展 `rootfs` 布局**，两者不能混刷。
> 本仓库通过 `patches/100-ax6-stock-layout.patch` 给 fanchmwrt 补上 `redmi_ax6-stock`，构建目标为
> `CONFIG_TARGET_qualcommax_ipq807x_DEVICE_redmi_ax6-stock=y`。

## 1. 两套布局对照

| | 布局 A：OpenWrt / fanchmwrt 官方 `redmi_ax6` | 布局 B：`redmi_ax6-stock`（本仓库 / Skylakc U-Boot） |
|---|---|---|
| 设备定义 | fanchmwrt `Device/redmi_ax6` | 补丁新增 `Device/redmi_ax6-stock`（移植自 ImmortalWrt `openwrt-25.12`） |
| DTS | `ipq8071-ax6.dts`（`#include ipq8071-ax3600.dtsi`，固定 `fixed-partitions`） | 新增 `ipq8071-ax6-stock.dts`：`#include ipq8071-ax6.dts`，删除固定分区，改用 `compatible = "qcom,smem-part"` |
| compatible | `redmi,ax6` | `redmi,ax6-stock`、`qcom,ipq8074` |
| 内核/rootfs 分区 | `ubi_kernel` @ `0xa00000` 大小 `0x23c0000`（36.06 MiB）+ `rootfs` @ `0x2dc0000` 大小 `0x5220000`（82.13 MiB，AX6 128 MB 覆盖值） | 分区表来自 MIBIB/SMEM：**单个合并 `rootfs`** @ `0xa00000` 大小 `0x6640000`（102.25 MiB）+ `rsvd0` @ `0x7040000` 大小 `0x80000` |
| FIT bootargs | `root=/dev/ubiblock0_0`（fanchmwrt 官网 `fanchmwrt25.12.6-1.0.5-...-redmi_ax6-squashfs-factory.ubi` 实测） | `root=/dev/ubiblock0_1`（ImmortalWrt `redmi_ax6-stock` 实测） |
| 内核大小限制 | `KERNEL_SIZE := 36608k`（37,486,592 字节，需塞进 `ubi_kernel`） | `KERNEL_SIZE :=`（清空，内核与 rootfs 同处 102.25 MiB UBI 分区） |
| sysupgrade | `CI_KERN_UBIPART="ubi_kernel"`、`CI_ROOT_UBIPART/CI_DATA_UBIPART="rootfs"`，强制单槽启动标志 | `CI_UBIPART="rootfs"`，`nand_do_upgrade` 写入合并大分区 |
| 镜像名 | `*-qualcommax-ipq807x-redmi_ax6-squashfs-*.ubi/bin` | `*-qualcommax-ipq807x-redmi_ax6-stock-squashfs-*.ubi/bin` |

> ImmortalWrt 25.12 同时提供 `redmi_ax6` 和 `redmi_ax6-stock` 两个 profile，所以它在 Skylakc U-Boot 下刷 `-stock` 能启动；
> fanchmwrt 只内置了 `redmi_ax6` 一个 profile（官网下载页也是这个布局），因此在 Skylakc U-Boot 下刷 fanchmwrt 官方 `redmi_ax6`
> 或本项目 v1 编译出的 `redmi_ax6` 都会起不来（联网拿不到 IP，10.0.0.1 不通）。

## 2. Skylakc U-Boot/MIBIB 的实际分区表

Skylakc 项目（<https://github.com/Skylakc/Redmi-AX6-Auto-Flash-Script>）第 2B 步：

```
mtd erase /dev/mtd1
mtd write /tmp/ax6-uboot-mibib.bin /dev/mtd1     # MIBIB（分区表）
mtd erase /dev/mtd7
mtd write /tmp/uboot-ax6.bin /dev/mtd7           # APPSBL（U-Boot，web failsafe）
```

对 `ax6-uboot-mibib.bin` 解码（每项 = 16 字节名字 + start/size/attr，单位 128 KiB erase block，表起始 `0x800`，文件内有 2 份相同副本）：

| # | 分区名 | 起始 | 大小 |
|---|---|---|---|
| 0 | `0:SBL1` | `0x00000000` | `0x00100000` (1 MiB) |
| 1 | `0:MIBIB` | `0x00100000` | `0x00100000` (1 MiB) |
| 2 | `0:QSEE` | `0x00200000` | `0x00300000` (3 MiB) |
| 3 | `0:DEVCFG` | `0x00500000` | `0x00080000` (512 KiB) |
| 4 | `0:RPM` | `0x00580000` | `0x00080000` (512 KiB) |
| 5 | `0:CDT` | `0x00600000` | `0x00080000` (512 KiB) |
| 6 | `0:APPSBLENV` | `0x00680000` | `0x00080000` (512 KiB) |
| 7 | `0:APPSBL` | `0x00700000` | `0x00100000` (1 MiB) |
| 8 | `0:ART` | `0x00800000` | `0x00080000` (512 KiB) |
| 9 | `bdata` | `0x00880000` | `0x00080000` (512 KiB) |
| 10 | `crash` | `0x00900000` | `0x00080000` (512 KiB) |
| 11 | `crash_syslog` | `0x00980000` | `0x00080000` (512 KiB) |
| 12 | **`rootfs`** | **`0x00a00000`** | **`0x06640000` (102.25 MiB)** |
| 13 | `rsvd0` | `0x07040000` | `0x00080000` (512 KiB) |

没有 `ubi_kernel`，也没有 `rootfs_1`，只有一个合并后的 102.25 MiB `rootfs` 大分区。
`uboot-ax6.bin` 的 `bootipq` 逻辑是 `ubi part fs && ubi read ... kernel`，从该 UBI 分区读取 `kernel` 卷，
内核再以 `root=/dev/ubiblock0_1` 挂载 `rootfs` squashfs 卷。ImmortalWrt `redmi_ax6-stock` 的 DTS 用 `qcom,smem-part`
（运行时从 SMEM/MIBIB 读分区），FIT 为 `compatible = "redmi,ax6-stock"`、`root=/dev/ubiblock0_1`，不写死 `ubi_kernel`。

## 3. fanchmwrt / OpenWrt 官方 `redmi_ax6` 的实际布局

`fanchmwrt/fanchmwrt @ fanchmwrt-25.12.6` 的 `target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq8071-ax6.dts`：

```dts
#include "ipq8071-ax3600.dtsi"
compatible = "redmi,ax6", "qcom,ipq8074";
&rootfs {
    reg = <0x2dc0000 0x5220000>;
};
```

`ipq8071-ax3600.dtsi` 固定分区：

```dts
partition@a00000 {
    label = "ubi_kernel";
    reg = <0xa00000 0x23c0000>;   /* 36.06 MiB */
};
rootfs: partition@2dc0000 {
    label = "rootfs";
    reg = <0x2dc0000 0xd240000>;  /* AX6 128MB 在 ax6.dts 覆盖为 0x5220000 = 82.13 MiB */
};
```

`ipq807x.mk` 的 `Device/redmi_ax6` 继承 `Device/xiaomi_ax3600`：`KERNEL_SIZE := 36608k`、`FitImage` + `UbiFit`。
实测 fanchmwrt 官网 `fanchmwrt25.12.6-1.0.5-qualcommax-ipq807x-redmi_ax6-squashfs-factory.ubi`（19,922,944 字节）内 FIT：
`compatible = "redmi,ax6"`、`bootargs-append = " root=/dev/ubiblock0_0"`，且 FIT 内包含 `ubi_kernel` 引用。
它需要 bootloader 把 kernel FIT 放进 `ubi_kernel`（`0xa00000`）并把 rootfs 放到扩展 `rootfs`（`0x2dc0000`）；
Skylakc 的 MIBIB 没有 `ubi_kernel`，所以刷入后无法启动（无 DHCP、10.0.0.1 打不开）。

## 4. 本仓库补丁内容（`patches/100-ax6-stock-layout.patch`）

`scripts/build.sh` 克隆 fanchmwrt 源码后立即 `git apply`：

1. 新增 `target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq8071-ax6-stock.dts`（照搬 ImmortalWrt `openwrt-25.12`）：
   - `model = "Redmi AX6 (stock layout)"`，`compatible = "redmi,ax6-stock", "qcom,ipq8074"`；
   - `chosen { bootargs-append = " root=/dev/ubiblock0_1"; };`
   - 删除固定分区，改为 `qcom,smem-part`；
   - 去掉 `dp2..dp5` 的 nvmem mac 引用。
2. `target/linux/qualcommax/image/ipq807x.mk` 新增：
   ```make
   define Device/redmi_ax6-stock
       $(call Device/redmi_ax6)
       DEVICE_VARIANT := (stock layout)
       KERNEL_SIZE :=
       ARTIFACTS :=
   endef
   TARGET_DEVICES += redmi_ax6-stock
   ```
   `DEVICE_DTS` 由 `Device/Default` 自动推导为 `ipq8071-ax6-stock`；产物为 `*-redmi_ax6-stock-squashfs-factory.ubi` / `...-sysupgrade.bin`。
3. `ipq807x/base-files/etc/board.d/01_leds`：`redmi,ax6-stock` 复用 AX6 的 LED 配置。
4. `ipq807x/base-files/etc/board.d/02_network`：`redmi,ax6-stock` 配成 3 LAN + 1 WAN（`lan1 lan2 lan3` / `wan`）。
5. `ipq807x/base-files/lib/upgrade/platform.sh`：新增 `redmi,ax6-stock)` 分支，`CI_UBIPART="rootfs"; nand_do_upgrade "$1"`。
6. `ipq807x/base-files/etc/init.d/bootcount`：`redmi,ax6-stock` 清理 OTA/启动标志。
7. `ipq807x/base-files/etc/hotplug.d/firmware/11-ath11k-caldata`：`redmi,ax6-stock` 从 `0:art` `0x1000` 提取 `0x20000` 校准数据。
8. `package/boot/uboot-tools/uboot-envtools/files/qualcommax_ipq807x`：`redmi,ax6-stock` 使用 `0:appsblenv` + `bdata` 保存 U-Boot 环境。

构建配置改为 `CONFIG_TARGET_qualcommax_ipq807x_DEVICE_redmi_ax6-stock=y`。
`build.sh` 额外校验：补丁生效、`profiles.json` 含 `redmi_ax6-stock`、产出 `*-redmi_ax6-stock-squashfs-factory.ubi` 与 `*-redmi_ax6-stock-squashfs-sysupgrade.bin`、
factory.ubi ≤ `IMAGE_LIMIT=0x6640000=107,479,040` 字节。

## 5. 刷机 / 升级注意

1. **U-Boot Web 只能刷 `*-redmi_ax6-stock-squashfs-factory.ubi`**：断电 → 按住 Reset → 上电约 10 秒，网线接 LAN，电脑 `192.168.1.10/24`，开 `http://192.168.1.1`。
2. 不要在这套 Skylakc U-Boot 上刷 fanchmwrt 官方 / 本项目 v1 的 `redmi_ax6`（无 `-stock`）镜像。
3. 系统起来后访问 `http://10.0.0.1`（`root` / `password`）；以后升级用 `*-redmi_ax6-stock-squashfs-sysupgrade.bin`。
4. 如果以后换了别的 bootloader/MIBIB，请按对应分区布局重新构建对应 profile。
