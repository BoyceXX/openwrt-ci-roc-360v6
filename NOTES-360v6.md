# 360V6 定制说明(相对上游 laipeng668/openwrt-ci-roc 的改动)

本仓库于 2026-12-17 基于上游最新 master 重新组装,修复了上游源码仓库分支调整
(`laipeng668/openwrt-6.x` 的 `main-nss` 分支被移除,现仅存 `25.12-nss`)
导致的 workflow 报"branch not found"的问题。

## 保留的定制文件

| 文件 | 说明 |
| --- | --- |
| `scripts/Roc-script.sh` | 你的精简版脚本:移除 argon/wechatpush/appfilter/frp/ariang 等包,固定替换 golang 为 sbwml 25.x(Go 1.25.14),固定拉取 Nikki(MiHoMo)+Momo(sing-box)及 geo 数据。为适配上游新的 `Build-OpenWrt.yml` 架构,新增了两处兼容逻辑:① 结尾执行 `./scripts/feeds install -a`(新架构中该命令由 DIY 脚本负责);② 生成 `third-party-sources.txt`(新架构的产物整理步骤要求该文件非空)。原有行为全部保留。 |
| `configs/IPQ60XX.config` | 仅保留 `qihoo_360v6`(360V6)机型的设备配置。保留你原有的 `CONFIG_ATH11K_MEM_PROFILE_512M=y`(新树中仍有效)与 `CONFIG_NSS_FIRMWARE_VERSION_11_4=y`(由 nss_packages feed 提供,且为默认值),并新增 `CONFIG_IPQ_MEM_PROFILE_512=y`(新树 `config/Config-ipq.in` 的 NSS/IPQ 侧 512MB 内存与 SKB 回收档位,与 ath11k 侧档位互补)。 |
| `configs/IPQ60XX_noWifi.config` | 无 WiFi 版本,符号处理同上;`-` 前缀的设备包排除语法在新树 `include/image.mk` 的 `merge_packages` 中仍然支持。 |
| `configs/General.config` | 你的精简版通用配置(Nikki+Momo+ZRAM+必要 LuCI 组件)。**注意:此文件不在你原先列的"三个文件"里,但它是精简固件的必要配套**(选了 Nikki/Momo 等包、剔除了上游默认的 PassWall/Aurora 等),故一并保留。 |

## Workflow 变化

- `IPQ60XX-LibWrt.yml` / 新增 `IPQ60XX-LibWrt-NoWifi.yml`:改为调用上游新的可复用工作流
  `Build-OpenWrt.yml`(带克隆重试、ccache/staging 缓存、旧产物与旧缓存自动清理等),
  源码固定为 `laipeng668/openwrt-6.x.git @ 25.12-nss`(kernel 6.12 + NSS),
  仅 release 说明文字按你的精简固件定制。
- `Trigger-All-Workflows.yml`:改为只触发你的两个 360V6 构建(支持手动勾选),
  定时任务保持你原来的每周五 20:00 UTC(北京时间周六 04:00)。
- 上游其余工作流(IPQ807X/JDCloud/x86-64/Build-Packages)原样保留。**注意**:
  `Roc-script.sh` 是全局共用的精简版,如果你手动运行这些上游工作流,
  frp 等被移除的包会导致其编译失败,它们仅作为上游同步的参照,不建议触发。

## 已验证项

- `laipeng668/openwrt-6.x` 现存分支仅 `25.12-nss**(kernel 6.12,qihoo_360v6 设备定义齐全);
- `sbwml/packages_lang_golang@25.x`、`nikkinikki-org/OpenWrt-nikki@main`、
  `nikkinikki-org/OpenWrt-momo@main`、`laipeng668/nss-packages@NSS-LibWrt` 分支均存在;
- Nikki/Momo 的包名(`nikki`、`luci-app-nikki`、`luci-i18n-nikki-zh-cn`、`momo`、
  `luci-app-momo`、`luci-i18n-momo-zh-cn`)与 General.config 的选择匹配
  (zh_Hans → zh-cn 别名由 luci.mk 的 `LUCI_LC_ALIAS` 保证);
- `Roc-script.sh` 已在本地骨架目录完整演练(克隆 golang/Nikki/Momo、下载 geo 数据、
  生成 third-party-sources.txt 全部成功);
- 所有 workflow YAML 语法校验通过。