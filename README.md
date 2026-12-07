# PonWrt wuziwei 底座定制 overlay（HG5382A & XG-040G-MD）

把本目录内容放入 wuziwei/ponwrt-AN7581 源码根目录后执行 `./wuziwei/build.sh .`，
或在 GitHub Actions 中使用 `.github/workflows/build-wuziwei-hg5382a-xg040g.yml`。

## 定制内容
1. 新增插件：omcproxy、miniupnpd-nftables（UPnP IGD & PCP/NAT-PMP）+ LuCI 界面
2. 修复 luci-app-upnp 客户端列表不显示：nft -j JSON 解析（上游 PR #9200/#9219）
   + getHostHints 同步调用（规避 ucode defer 失效，openwrt/luci#7878）
3. 精简预置 IPTV：删除 br-iptv（pon0.45+pon0.50）网桥、rtp2httpd（4022/iptv.m3u）、
   iptv 防火墙区域及放行规则
4. miniupnpd feeds 已是 2.3.11，CVE-2026-5720 已覆盖
5. 个人化：LAN 192.168.100.1、Asia/Shanghai 时区

## 文件清单
- wuziwei/build.sh                          一键编译脚本（含插件启用/设备裁剪/IPTV 精简）
- wuziwei/files/etc/uci-defaults/99-custom-settings   替换版（已去除 IPTV 预置）
- wuziwei/files/etc/uci-defaults/zzzz-personalize     LAN IP 与时区
- wuziwei/files-fixed/luci.upnp             UPnP 客户端列表修复版（覆盖 feeds 内同名文件）
- .github/workflows/build-wuziwei-hg5382a-xg040g.yml  GitHub Actions 编译线
