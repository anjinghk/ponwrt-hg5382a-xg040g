#!/usr/bin/env bash
# ==============================================================================
# PonWrt (wuziwei/ponwrt-AN7581 底座) 一键编译脚本
# 设备：FiberHome HG5382A + Nokia XG-040G-MD (UBI)，一次编译同时产出两台固件
#
# 在 wuziwei 增强版（NPU/WED、maofan、ponwrt-net-tuning 等）之上做三处定制：
#   1) 新增插件：omcproxy（IPTV 组播代理）、miniupnpd-nftables（UPnP IGD +
#      PCP/NAT-PMP）及 LuCI 界面
#   2) 修复 luci-app-upnp 客户端列表不显示：
#        - miniupnpd 2.3.11 起 DNAT 规则带 counter 表达式，旧版 LuCI 正则
#          匹配不上 → 改用 nft -j JSON 解析（上游 luci PR #9200/#9219 方案）
#        - getHostHints 改为同步 ubus.call，规避新版 ucode 中 ubus.defer
#          回调失效问题（openwrt/luci#7878）
#      安全性：feeds 的 miniupnpd 已是 2.3.11，CVE-2026-5720（SOAPAction
#      整数下溢越界读，2.3.10 修复）已覆盖，无需额外补丁
#   3) 精简预置 IPTV：删除 br-iptv（pon0.45 + pon0.50）网桥、rtp2httpd
#      （4022 端口 / iptv.m3u）服务及其防火墙区域与放行规则（用户 VLAN
#      与预置不同），插件 omcproxy 保留可自行配置
#
# 用法：把本目录放到 wuziwei ponwrt 源码根目录下，然后
#         cd /path/to/ponwrt && ./wuziwei/build.sh .
# 加 V=s 可输出详细日志。
# ==============================================================================
set -euo pipefail

SRC="${1:-$PWD}"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OVERLAY="$SELF"
JOBS="${JOBS:-$(nproc)}"
V="${V:-}"

cd "$SRC"
if [ ! -x scripts/feeds ] || [ ! -f configs/an7581.config ]; then
    echo "错误：$SRC 不是 ponwrt 源码根目录（找不到 scripts/feeds 或 configs/an7581.config）" >&2
    exit 1
fi
for f in "$OVERLAY/files/etc/uci-defaults/99-custom-settings" \
         "$OVERLAY/files/etc/uci-defaults/zzzz-personalize" \
         "$OVERLAY/files-fixed/luci.upnp"; do
    [ -f "$f" ] || { echo "错误：缺少 $OVERLAY 里的 $f" >&2; exit 1; }
done

echo "==> [1/7] 更新并安装 feeds"
./scripts/feeds update -a
./scripts/feeds install -a

echo "==> [2/7] 运行上游定制脚本（wuziwei 自带插件与主题）"
bash ./scripts/customize.sh

echo "==> [3/7] 精简预置 IPTV（br-iptv / rtp2httpd / iptv.m3u）"
rm -f files/etc/hotplug.d/iface/95-iptv-m3u-ip
cp -f "$OVERLAY/files/etc/uci-defaults/99-custom-settings" files/etc/uci-defaults/99-custom-settings
cp -f "$OVERLAY/files/etc/uci-defaults/zzzz-personalize" files/etc/uci-defaults/zzzz-personalize
chmod +x files/etc/uci-defaults/99-custom-settings files/etc/uci-defaults/zzzz-personalize
# 调优脚本接口白名单与注释里移除 br-iptv（桥已不存在）
sed -i 's/|br-iptv|/|/' files/usr/libexec/ponwrt-net-tuning.sh 2>/dev/null || true
sed -i 's/（IPTV 已独立隔离在 br-iptv），确保/，确保/; s/（IPTV 已隔离在 br-iptv，防止/（防止/' files/usr/libexec/ponwrt-net-tuning.sh 2>/dev/null || true
# 诊断工具配置导出清单里移除 iptv / rtp2httpd（配置文件已不存在）
sed -i 's/ dhcp iptv rtp2httpd;/ dhcp;/' files/usr/libexec/airoha-pon-debug 2>/dev/null || true

echo "==> [4/7] 修复 luci-app-upnp 客户端列表（nft -j JSON + 同步 getHostHints）"
UPNP_UCODE="feeds/luci/applications/luci-app-upnp/root/usr/share/rpcd/ucode/luci.upnp"
cp -f "$OVERLAY/files-fixed/luci.upnp" "$UPNP_UCODE"
grep -q "get_nft_rules" "$UPNP_UCODE" && echo "    luci.upnp 已替换为 JSON 解析版"

echo "==> [5/7] 生成配置（wuziwei 增强配置 + 插件 + 裁剪设备）"
./scripts/kconfig.pl + configs/an7581.config configs/release.config > .config
sed -i '/^CONFIG_KERNEL_DEBUG_INFO_REDUCED=/d' .config
printf 'CONFIG_KERNEL_DEBUG_INFO=y\n# CONFIG_KERNEL_DEBUG_INFO_REDUCED is not set\nCONFIG_KERNEL_DEBUG_INFO_BTF=y\nCONFIG_KERNEL_DEBUG_INFO_BTF_MODULES=y\nCONFIG_KERNEL_MODULE_ALLOW_BTF_MISMATCH=y\nCONFIG_KERNEL_KPROBES=y\nCONFIG_KERNEL_BPF_EVENTS=y\n' >> .config
# 新增插件（=y 打包进固件镜像；=m 只编译 .ipk 不入镜像）
printf 'CONFIG_PACKAGE_omcproxy=y\nCONFIG_PACKAGE_luci-app-omcproxy=y\nCONFIG_PACKAGE_miniupnpd-nftables=y\nCONFIG_PACKAGE_luci-app-upnp=y\n' >> .config
# 启用 wuziwei 底座自带但默认配置未开启的组件：Honk eBPF 透明代理、zram-swap、nfnetlink_queue
printf 'CONFIG_PACKAGE_honk=y\nCONFIG_PACKAGE_luci-app-honk=y\nCONFIG_PACKAGE_zram-swap=y\nCONFIG_PACKAGE_kmod-nfnetlink-queue=y\n' >> .config
# 移除 rtp2httpd 及其前任 msd_lite（rtp2httpd 取代 msd_lite，两者都是 IPTV 组播代理）
sed -i 's|^CONFIG_PACKAGE_rtp2httpd=y|# CONFIG_PACKAGE_rtp2httpd is not set|; s|^CONFIG_PACKAGE_luci-app-rtp2httpd=y|# CONFIG_PACKAGE_luci-app-rtp2httpd is not set|; s|^CONFIG_PACKAGE_luci-i18n-rtp2httpd-zh-cn=y|# CONFIG_PACKAGE_luci-i18n-rtp2httpd-zh-cn is not set|; s|^CONFIG_PACKAGE_msd_lite=y|# CONFIG_PACKAGE_msd_lite is not set|; s|^CONFIG_PACKAGE_luci-app-msd_lite=y|# CONFIG_PACKAGE_luci-app-msd_lite is not set|; s|^CONFIG_PACKAGE_luci-i18n-msd_lite-zh-cn=y|# CONFIG_PACKAGE_luci-i18n-msd_lite-zh-cn is not set|' .config
make defconfig
# 仅保留 HG5382A 与 XG-040G-MD 两个目标
for d in $(grep -oE 'CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_[a-z0-9_-]+=y' .config | \
           sed 's/CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_//;s/=y//' | \
           grep -vE '^(fiberhome_hg5382a|nokia_xg-040g-md-ubi|fiberhome_hg5585f-ct|fiberhome_hg5585f-cu)$'); do
    sed -i "s/^CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_${d}=y/# CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_${d} is not set/" .config
done
make defconfig
echo "    参与编译的设备："
grep -oE 'CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_[a-z0-9_-]+=y' .config | sed 's/^/    /'
echo "    插件核对："
grep -E 'CONFIG_PACKAGE_(omcproxy|luci-app-omcproxy|miniupnpd-nftables|luci-app-upnp|honk|luci-app-honk|zram-swap|kmod-nfnetlink-queue|rtp2httpd)=' .config | sed 's/^/    /' || true

echo "==> [6/7] 下载源码包"
make download -j"$JOBS"

echo "==> [7/7] 编译固件（HG5382A + XG-040G-MD + HG5585F CT/CU）"
[ -x staging_dir/host/bin/ccache ] && staging_dir/host/bin/ccache -z || true
if ! make -j"$JOBS" $V; then
    echo "并行编译失败，回退单线程详细模式"
    make -j1 V=s
fi
echo "==> 编译完成，固件位于 bin/targets/airoha/an7581/"
