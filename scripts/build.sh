#!/usr/bin/env bash
# FanchmWrt -> 红米 AX6（Redmi AX6 / qualcommax ipq807x）固件构建脚本（GitHub Actions 内执行）
#
# 产物：*-redmi_ax6-stock-squashfs-factory.ubi（U-Boot Web 刷入用）、...-sysupgrade.bin（以后 LuCI 升级用）
# 分区布局：redmi_ax6-stock（适配 Skylakc 社区 U-Boot/MIBIB 的合并单 rootfs 大分区，
#           详见 docs/ax6-partition-layout.md；不要与 OpenWrt 官方 redmi_ax6 布局混刷）
# 额外集成：OpenClash（vernesong/OpenClash 源码包注入）、中文界面、UPnP（fanchmwrt 默认已含
#          luci-app-upnp，补中文 + nftables 守护进程）、miniupnpd 私网 IP 日志降级、
#          默认 LAN 10.0.0.1 + failsafe、首启中文、软件源清华主源 + 南大备用
set -euo pipefail

WORKSPACE="${GITHUB_WORKSPACE:-$PWD}"
SOURCE_REPO="${SOURCE_REPO:-https://github.com/fanchmwrt/fanchmwrt}"
SOURCE_REF="${INPUT_SOURCE_REF:-fanchmwrt-25.12.6}"
OPENCLASH_REPO="${OPENCLASH_REPO:-https://github.com/vernesong/OpenClash.git}"
OPENCLASH_REF="${OPENCLASH_REF:-e553e82e01c697aefbe1555261a503f425e00ccd}"
BUILD_ROOT="$WORKSPACE/openwrt"

# 固件内 /etc/apk/repositories.d/distfeeds.list 指向的软件源（%U）
FEED_PRESET="${INPUT_FEED_REPO:-openwrt-tuna}"
case "$FEED_PRESET" in
	openwrt-tuna) VERSION_REPO="https://mirrors.tuna.tsinghua.edu.cn/openwrt/releases/25.12.6" ;;
	openwrt-nju)  VERSION_REPO="https://mirror.nju.edu.cn/openwrt/releases/25.12.6" ;;
	upstream)     VERSION_REPO="https://downloads.openwrt.org/releases/25.12.6" ;;
	*)            VERSION_REPO="$FEED_PRESET" ;;
esac
TARGET_DIR="bin/targets/qualcommax/ipq807x"
# Skylakc U-Boot 的 ax6-uboot-mibib.bin 分区表：单个合并 rootfs = 0xa00000 起 0x6640000 字节
IMAGE_LIMIT=$((0x6640000))

log() { printf '\n=== %s ===\n' "$*"; }

log "源码: $SOURCE_REPO @ $SOURCE_REF"
git clone --depth 1 --branch "$SOURCE_REF" "$SOURCE_REPO" "$BUILD_ROOT"
cd "$BUILD_ROOT"

log "注入 AX6 stock 布局补丁（适配 Skylakc U-Boot/MIBIB 的合并单 rootfs 分区）"
git apply --verbose "$WORKSPACE/patches/100-ax6-stock-layout.patch"
[ -f target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq8071-ax6-stock.dts ] || {
	echo "::error title=补丁未生效::缺少 ipq8071-ax6-stock.dts"
	exit 1
}
grep -q 'Device/redmi_ax6-stock' target/linux/qualcommax/image/ipq807x.mk || {
	echo "::error title=补丁未生效::ipq807x.mk 中没有 redmi_ax6-stock"
	exit 1
}

log "注入 OpenClash 包（luci-app-openclash @ ${OPENCLASH_REF:0:7}）"
# 不在任何 feed 里：单独浅取到工作区（不放进 openwrt 顶层，避免被 feed 扫描），只拷包目录
oc_tmp="$WORKSPACE/openclash-src"
rm -rf "$oc_tmp"
git init -q "$oc_tmp"
git -C "$oc_tmp" fetch --depth 1 "$OPENCLASH_REPO" "$OPENCLASH_REF"
git -C "$oc_tmp" checkout -q FETCH_HEAD
mkdir -p package/luci-app-openclash
cp -a "$oc_tmp/luci-app-openclash/." package/luci-app-openclash/
# OpenClash 的 Makefile 直接调用 po2lmo（由 luci-base/host 提供）但没声明主机依赖，
# 补上 PKG_BUILD_DEPENDS，避免并行编译时 luci-base/host 还没构建完导致 po2lmo 找不到
if ! grep -q 'luci-base/host' package/luci-app-openclash/Makefile; then
	sed -i '/^include \$(INCLUDE_DIR)\/package\.mk$/a PKG_BUILD_DEPENDS += luci-base/host' package/luci-app-openclash/Makefile
fi
grep -n 'PKG_BUILD_DEPENDS' package/luci-app-openclash/Makefile

log "feeds update / install"
./scripts/feeds update -a
./scripts/feeds install -a

# WAN 侧是私网（光猫 NAT）时，miniupnpd 每次查询外部 IP 都打一条 WARNING，
# 表现为日志刷屏。把这几条日志降到 DEBUG（默认 -v0 下 setlogmask 会丢弃），
# 只有开 LuCI 的"附加日志"(log_output=1，即 -d) 时才看得到。
log "注入 miniupnpd 日志降噪补丁"
UPNP_MK="feeds/packages/net/miniupnpd/Makefile"
UPNP_VER="$(sed -n 's/^PKG_VERSION:=//p' "$UPNP_MK" 2>/dev/null | head -1)"
if [ "$UPNP_VER" = "2.3.9" ]; then
	mkdir -p feeds/packages/net/miniupnpd/patches
	cp "$WORKSPACE/patches/900-quiet-private-ip-log.patch" feeds/packages/net/miniupnpd/patches/
	echo "miniupnpd $UPNP_VER：补丁已注入"
else
	echo "::warning title=UPnP 日志补丁未注入::miniupnpd 版本为 ${UPNP_VER:-未知}，补丁只对 2.3.9 验证过（日志可能继续刷屏）"
fi

log "注入 files/ 覆盖层（默认 LAN 10.0.0.1 / 首启中文 / 南大备用源）"
mkdir -p files
cp -a "$WORKSPACE/files/." files/

log "生成 .config"
cat > .config <<'EOF'
CONFIG_TARGET_qualcommax=y
CONFIG_TARGET_qualcommax_ipq807x=y
CONFIG_TARGET_qualcommax_ipq807x_DEVICE_redmi_ax6-stock=y
CONFIG_CCACHE=y
EOF

# 固件内软件源：走 make 命令行变量 VERSION_REPO（见下方 make 调用）。
# 不用 CONFIG_VERSION_REPO，因为它的 prompt 挂在 IMAGEOPT/VERSIONOPT 后，defconfig 会重置为默认值。

while IFS= read -r pkg || [ -n "$pkg" ]; do
	pkg="${pkg%%#*}"
	pkg="$(printf '%s' "$pkg" | tr -d '[:space:]')"
	[ -z "$pkg" ] && continue
	printf 'CONFIG_PACKAGE_%s=y\n' "$pkg" >> .config
done < "$WORKSPACE/packages.txt"

make defconfig

# 默认 LAN 不走 kconfig（TARGET_PREINIT_IP 之类会被 defconfig 重置），改用 files/ 覆盖层：
#   files/etc/board.d/99-lan-ip    -> 写进 board.json，config_generate 据此生成 network
#   files/lib/preinit/05_preinit_ip -> failsafe 地址同步 10.0.0.1

# dnsmasq-full 与 dnsmasq 冲突：fanchmwrt 默认包已是 dnsmasq-full，
# 若 defconfig 仍带出 dnsmasq=y，显式关掉，防止镜像打包时报冲突
if grep -qx 'CONFIG_PACKAGE_dnsmasq-full=y' .config && grep -qx 'CONFIG_PACKAGE_dnsmasq=y' .config; then
	sed -i 's/^CONFIG_PACKAGE_dnsmasq=y$/# CONFIG_PACKAGE_dnsmasq is not set/' .config
	echo "已关闭与 dnsmasq-full 冲突的 dnsmasq"
fi

log "包选择校验"
missing=0
while IFS= read -r pkg || [ -n "$pkg" ]; do
	pkg="${pkg%%#*}"
	pkg="$(printf '%s' "$pkg" | tr -d '[:space:]')"
	[ -z "$pkg" ] && continue
	if ! grep -qxF "CONFIG_PACKAGE_$pkg=y" .config; then
		echo "::warning title=包未选中::$pkg 在本版本源码中不存在或依赖未满足，已跳过"
		missing=$((missing + 1))
	fi
done < "$WORKSPACE/packages.txt"

# 关键项缺失就直接失败，避免产出一个"看起来成功但没功能"的固件
for critical in luci-app-openclash luci-app-upnp miniupnpd-nftables dnsmasq-full \
	luci-compat ruby ruby-yaml bash curl unzip luci-i18n-base-zh-cn luci-i18n-upnp-zh-cn; do
	if ! grep -qxF "CONFIG_PACKAGE_$critical=y" .config; then
		echo "::error title=关键包缺失::$critical 未进入固件"
		exit 1
	fi
done
echo "非关键包缺省数量: $missing"
echo "固件软件源: $VERSION_REPO"

log "预下载源码包"
make -j"$(nproc)" download || make -j"$(nproc)" download || true

log "编译（-j$(nproc)）"
make -j"$(nproc)" V=s VERSION_REPO="$VERSION_REPO" 2>&1 | tee "$WORKSPACE/build.log"

log "收集产物"
mkdir -p "$WORKSPACE/artifacts"
shopt -s nullglob
for f in "$TARGET_DIR"/*.ubi "$TARGET_DIR"/*.bin "$TARGET_DIR"/*.itb \
	"$TARGET_DIR"/*.manifest "$TARGET_DIR"/sha256sums "$TARGET_DIR"/profiles.json; do
	cp -v "$f" "$WORKSPACE/artifacts/"
done
cp -v .config "$WORKSPACE/artifacts/config.buildinfo" || true

log "固件内容校验（rootfs 暂存区）"
rootfs="$(ls -d build_dir/target-*/root-* 2>/dev/null | head -1 || true)"
if [ -z "$rootfs" ]; then
	echo "::warning title=未找到 rootfs::跳过固件内容校验"
else
	repo_host="$(printf '%s' "$VERSION_REPO" | sed -e 's|^[a-zA-Z][a-zA-Z0-9+.-]*://||' -e 's|/.*||')"
	distfeeds="$rootfs/etc/apk/repositories.d/distfeeds.list"
	if [ -f "$distfeeds" ]; then
		echo "distfeeds 前 2 行:"
		head -2 "$distfeeds"
		if ! grep -qF "$repo_host" "$distfeeds"; then
			echo "::error title=软件源未生效::distfeeds 里没有 $repo_host（期望 $VERSION_REPO）"
			exit 1
		fi
		echo "软件源 OK: $repo_host"
	else
		echo "::warning title=缺少 distfeeds::$distfeeds 不存在"
	fi
	for f in etc/board.d/99-lan-ip lib/preinit/05_preinit_ip \
		etc/uci-defaults/35-luci-lang-zh-cn etc/uci-defaults/36-apk-mirror-fallback; do
		[ -f "$rootfs/$f" ] || { echo "::error title=缺少文件::$f 没进固件"; exit 1; }
		echo "OK  $f"
	done
	grep -q '10.0.0.1' "$rootfs/etc/board.d/99-lan-ip" || { echo "::error title=LAN 地址未改动::board.d/99-lan-ip 里没有 10.0.0.1"; exit 1; }
	grep -q '10.0.0.1' "$rootfs/lib/preinit/05_preinit_ip" || { echo "::error title=failsafe 未改动::05_preinit_ip 里没有 10.0.0.1"; exit 1; }

	for f in etc/init.d/openclash etc/config/openclash usr/lib/lua/luci/controller/openclash.lua; do
		[ -e "$rootfs/$f" ] || { echo "::error title=OpenClash 未进固件::缺少 $f"; exit 1; }
	done
	echo "OK  OpenClash（init/config/controller 均在）"

	[ -e "$rootfs/usr/sbin/miniupnpd" ] || { echo "::error title=缺少 miniupnpd::/usr/sbin/miniupnpd 不在固件里"; exit 1; }
	[ -e "$rootfs/usr/share/luci/menu.d/luci-app-upnp.json" ] || { echo "::error title=缺少 luci-app-upnp::菜单定义不在固件里"; exit 1; }
	echo "OK  UPnP（miniupnpd + luci-app-upnp）"

	[ -e "$rootfs/usr/sbin/uhttpd" ] || { echo "::error title=缺少 uhttpd::默认 Web 服务器不在固件里"; exit 1; }
	[ ! -e "$rootfs/usr/sbin/nginx" ] || { echo "::error title=混入 nginx::要求只用 uhttpd，但固件里出现了 nginx"; exit 1; }
	echo "OK  Web 服务器 uhttpd（无 nginx）"
fi

grep -q 'redmi_ax6-stock' "$TARGET_DIR/profiles.json" 2>/dev/null || {
	echo "::error title=profile 不正确::profiles.json 中没有 redmi_ax6-stock"
	exit 1
}
echo "OK  profiles.json 包含 redmi_ax6-stock"

echo
echo "===== 镜像体积检查（上限 ${IMAGE_LIMIT} 字节 / 102.5 MiB，MIBIB rootfs 0x6640000）====="
ubi="$(ls "$TARGET_DIR"/*-redmi_ax6-stock-squashfs-factory.ubi 2>/dev/null | head -1 || true)"
if [ -n "$ubi" ]; then
	size=$(stat -c%s "$ubi")
	echo "$(basename "$ubi"): $size 字节"
	if [ "$size" -gt "$IMAGE_LIMIT" ]; then
		echo "::error title=镜像超出分区::$size > $IMAGE_LIMIT，刷机将失败"
		exit 1
	fi
	echo "剩余余量: $((IMAGE_LIMIT - size)) 字节"
else
	echo "::error title=缺少 factory.ubi::未找到 *-redmi_ax6-stock-squashfs-factory.ubi（U-Boot Web 刷入需要它）"
	exit 1
fi
ls "$TARGET_DIR"/*-redmi_ax6-stock-squashfs-sysupgrade.bin >/dev/null 2>&1 || {
	echo "::error title=缺少 sysupgrade.bin::未找到 *-redmi_ax6-stock-squashfs-sysupgrade.bin"
	exit 1
}