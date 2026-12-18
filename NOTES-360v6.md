# 360V6 定制说明(相对上游 laipeng668/openwrt-ci-roc 的改动)

本仓库于 2026-12-17 基于上游最新 master 重新组装,修复了上游源码仓库分支调整
(`laipeng668/openwrt-6.x` 的 `main-nss` 分支被移除)导致的 workflow 报
"branch not found" 的问题,并按需求切换到 **6.18 内核** 与 **PassWall 翻墙套件**。
2026-12-18 根据首次 CI 运行(run 50049813807)的失败分析又修复了两个问题:
**内核实际停在 6.12(开关失效)** 与 **Go 版本不够编译 hysteria**。

## 内核与源码(6.18)

- 源码:`laipeng668/immortalwrt.git @ openwrt-25.12` + `CONFIG_TESTING_KERNEL=y`
  → kernel **6.18.68**;
- **关键修复(2026-12-18)**:上游树的 `config/Config-build.in` 中 `TESTING_KERNEL`
  依赖隐藏符号 `HAS_TESTING_KERNEL`,但该符号**全树没有任何地方定义**,导致
  `make defconfig` 总是丢弃 `CONFIG_TESTING_KERNEL=y`,qualcommax 永远停在默认
  `KERNEL_PATCHVER=6.12`——首次 CI 运行编出来的内核实为 6.12.121。上游自己的
  JDCloud-6.18 工作流同样受此影响(其 12-10 的 "JDCloud-6.18" release 实为 6.12
  固件,他的仓库里也没有任何强制切换逻辑)。`Roc-script.sh` 现在会向
  `config/Config-build.in` 补上缺失的定义(`config HAS_TESTING_KERNEL / bool /
  default y`),使开关真正生效;树中已备好 `target/linux/qualcommax/{config-6.18,
  patches-6.18}`,6.18 的补丁与内核配置片段是齐全的;
- 该仓库对 `qihoo_360v6`(360V6)的设备支持齐全:设备定义、DTS
  (`ipq6000-360v6.dts`,含 `ipq6018-512m.dtsi`/`ipq6018-nss.dtsi`)、
  ath11k 校准、升级脚本均在;NSS feed、`nss-firmware-ipq60xx`、
  `kmod-qca-nss-crypto` 默认包齐全;
- manifest:`immortalwrt-qualcommax-ipq60xx.manifest`;
- NSS 固件版本:显式钉住 `CONFIG_NSS_FIRMWARE_VERSION_12_5=y`(与上游 laipeng 的
  JDCloud.config 一致;nss_packages feed 走 `NSS-12.5-K6.x` 分支,其默认也是 12.5)。

## 翻墙套件(PassWall)

- 主套件:**luci-app-passwall**(Openwrt-Passwall,社区最活跃的 OpenWrt 翻墙插件,
  上游 CI 仓库原生支持),启用核/协议:
  - **Xray** → VLESS-Reality(当前 TCP 防封主流)、VMess、Trojan 等;
  - **Hysteria2** → QUIC 混淆,抗 QoS/封锁;
  - 透明代理:nftables 模式;GeoData:Geoview。
  - (TUIC v5:当前 passwall-packages 包列表中**无 tuic-client**,
    故 `INCLUDE_tuic_client` 关闭,与上游 General.config 一致);
- 软件包由 `Roc-script.sh` 按 .config 条件化拉取(与上游相同逻辑):
  `Openwrt-Passwall/openwrt-passwall` + `openwrt-passwall-packages`(后者统一替换
  feed 内置的 xray-core/sing-box/hysteria 等核心库);
- **golang 用 sbwml 27.x(Go 1.27.5)**:Xray-core 26.11.9 的 go.mod 要求
  `go >= 1.27`,hysteria 2.14.1 的 go.work 要求 `go >= 1.26`;首次 CI 失败
  正是因为 25.x(Go 1.25.14)编不了 hysteria;
- **Nikki / Momo 默认停用**:配置块保留在 `configs/General.config` 中(已注释),
  `Roc-script.sh` 也保留了按配置自动拉取 + geo 数据下载的完整逻辑——取消注释
  `CONFIG_PACKAGE_nikki=y` / `CONFIG_PACKAGE_momo=y` 即可随时切回。

## 保留的定制文件

| 文件 | 说明 |
| --- | --- |
| `scripts/Roc-script.sh` | 你的精简版脚本 + 新架构兼容(接受 Build-OpenWrt.yml 传入的配置参数、结尾 `./scripts/feeds install -a`、生成 `third-party-sources.txt`),并新增与上游一致的 PassWall 条件化拉取、Nikki/Momo 条件化拉取。**2026-12-18 新增**:向 `config/Config-build.in` 补上缺失的 `HAS_TESTING_KERNEL` Kconfig 定义,使 `CONFIG_TESTING_KERNEL=y` 真正生效(6.18 切换的关键)。原精简版中未被使用的 `git_sparse_clone` 死代码已移除(其功能由带重试的 `clone_repository` 覆盖)。 |
| `configs/IPQ60XX.config` | 仅保留 `qihoo_360v6`(360V6)机型。保留 `CONFIG_ATH11K_MEM_PROFILE_512M=y`(ath11k WiFi 侧 512MB 档位,新树仍有效)并新增 `CONFIG_IPQ_MEM_PROFILE_512=y`(NSS/IPQ 侧 512MB 内存与 SKB 回收档位);NSS 固件钉住 12.5(见上)。 |
| `configs/IPQ60XX_noWifi.config` | 无 WiFi 版本,符号处理同上;`-` 前缀的设备包排除语法在新树 `include/image.mk` 的 `merge_packages` 中仍然支持。 |
| `configs/General.config` | 你的精简版通用配置,ZRAM/LuCI 基础组件/iperf3/coremark 保留;Nikki/Momo 块注释停用;PassWall 块(Xray+Hysteria2,TUIC 关闭)。 |

## Workflow 变化

- `IPQ60XX-LibWrt.yml` / `IPQ60XX-LibWrt-NoWifi.yml`:调用上游可复用工作流
  `Build-OpenWrt.yml`(带克隆重试、ccache/staging 缓存、旧产物与旧缓存自动清理等),
  源码 `laipeng668/immortalwrt.git @ openwrt-25.12` + `CONFIG_TESTING_KERNEL=y`(6.18,
  经 Roc-script.sh 补全 `HAS_TESTING_KERNEL` 后真正生效),
  release 说明按你的固件定制。
- `Trigger-All-Workflows.yml`:只触发你的两个 360V6 构建(支持手动勾选),
  定时任务保持每周五 20:00 UTC(北京时间周六 04:00)。
- 上游其余工作流(IPQ807X/JDCloud/x86-64/Build-Packages)原样保留。**注意**:
  `Roc-script.sh` 是全局共用的,如果你手动运行这些上游工作流,被移除的
  frp 等包可能导致其编译失败,它们仅作为上游同步的参照,不建议触发。

## 已验证项(2026-12-18,基于首次 CI 运行日志 + 源码排查)

- **首次 CI 运行(run 50049813807,commit 8918291)失败分析**:
  - 内核实际编译的是 **6.12.121**:`CONFIG_TESTING_KERNEL` 被 defconfig 丢弃
    (根因:`HAS_TESTING_KERNEL` 未定义)——已修复;
  - 唯一编译失败的软件包是 **hysteria**(要求 `go >= 1.26`,当时只有 1.25.14)——
    已用 sbwml 27.x(Go 1.27.5)修复;
  - NSS 四件套(qca-nss-drv/crypto/ecm/clients)在**下载阶段**曾瞬时失败
    (源码首次未拉取成功),编译阶段经 git.codelinaro.org 回退下载后
    **全部编译成功**(14:00 后零报错)——无需处理;
  - `readline` 的 "configure: cross-compiling ... is not supported" 是交叉编译
    的正常提示,不是错误;
  - "Not overriding core package 'xray-core'/'geoview'" 警告为 feed 与克隆包
    同名共存时的正常现象,构建实际使用的就是 passwall-packages 版本;
- **2026-12-18 构建成功(IPQ60XX 主构建)**:release 正文确认**内核 6.18.68**
  (`HAS_TESTING_KERNEL` 修复生效,6.18 真正落地),NSS 四件套与 PassWall
  (hysteria/Xray,Go 1.27.5)全部编译通过;固件位于滚动 release `IPQ60XX`
  (上游自 2026-03 起改为固定 tag + `allowUpdates` + `replacesArtifacts` 的
  滚动发布,不再每次生成时间戳 release 页面);NoWifi 构建状态待确认;
- `laipeng668/immortalwrt @ openwrt-25.12`:kernel-6.12 与 kernel-6.18(6.18.68)
  均在;`target/linux/qualcommax/{config-6.18,patches-6.18}` 均已备好;
  `qihoo_360v6` 设备定义/DTS/校准/升级脚本齐全;NSS feed 与默认包齐全;
- `laipeng668/nss-packages @ NSS-12.5-K6.x`(该线 feed 默认分支):
  NSS 固件版本选项含 11_4/12_1/12_2/12_5,默认 12_5;
- `CONFIG_ATH11K_MEM_PROFILE_512M`/`CONFIG_ATH11K_NSS_SUPPORT` 在该仓库
  `package/kernel/mac80211/ath.mk` 中仍然有效;`CONFIG_IPQ_MEM_PROFILE_512`
  由 `config/Config-ipq.in` 提供;PassWall 相关 INCLUDE 符号与上游 General.config 一致;
- `Openwrt-Passwall/openwrt-passwall`(10k+ star)与 `openwrt-passwall-packages`
  均活跃(2026-12-16 仍有提交),main 分支存在;
- `sbwml/packages_lang_golang@27.x`(Go **1.27.5**)——Xray-core 26.11.9 的 go.mod
  要求 `go >= 1.27`,必须用 27.x;25.x(Go 1.25.14)正是首次失败的原因;
- `nikkinikki-org/OpenWrt-nikki@main`、`nikkinikki-org/OpenWrt-momo@main` 分支均存在;
- `Roc-script.sh` 语法检查通过;所有 workflow YAML 语法校验通过;
  完整编译验证需在 GitHub Actions 触发一次构建(约 1-2 小时)。