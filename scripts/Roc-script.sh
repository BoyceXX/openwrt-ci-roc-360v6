#!/usr/bin/env bash
# 精简版编译准备脚本(保留自 BoyceXX/openwrt-ci-roc-360v6 定制版)
#
# 与上游 Roc-script.sh 的差异:
#   - 固定移除一批非核心包(argon/wechatpush/appfilter/frp/ariang/OAF 等);
#   - 固定用 sbwml 25.x 替换 golang;
#   - PassWall 按 .config 按需拉取(与上游相同的条件化逻辑);
#   - Nikki/Momo 按 .config 按需拉取(在 General.config 中启用时才会克隆);
#   - 兼容 Build-OpenWrt.yml 的调用方式(会传入设备配置和 General 配置两个参数)。
#   - 结尾执行 ./scripts/feeds install -a 完成 feeds 包链接
#     (上游同样在 Roc-script.sh 结尾执行该命令,Build-OpenWrt.yml 只负责 update)。
#   - 生成 third-party-sources.txt(Format: Repository<BS>Branch<BS>Commit),
#     Build-OpenWrt.yml 的 Organize Files 步骤要求该文件存在且非空。
set -euo pipefail
export GIT_TERMINAL_PROMPT=0
git config --global --unset-all http.https://github.com/.extraheader 2>/dev/null || true

# ---------------------------------------------------------------
# 修复:让 CONFIG_TESTING_KERNEL 真正生效(切换 6.18 内核)
# ---------------------------------------------------------------
# 上游树(laipeng668/immortalwrt@openwrt-25.12)的 config/Config-build.in 中:
#     config TESTING_KERNEL
#         depends on HAS_TESTING_KERNEL
# 但隐藏符号 HAS_TESTING_KERNEL 在全树任何地方都没有定义,导致
# make defconfig 总是把 CONFIG_TESTING_KERNEL=y 丢弃,qualcommax 永远
# 停在默认 KERNEL_PATCHVER=6.12(上游自己的 JDCloud-6.18 workflow 同样
# 受此影响,实际编出来的仍是 6.12)。
# 树里已备好 target/linux/qualcommax/{config-6.18,patches-6.18},
# 这里补上缺失的定义,让开关正常工作:
# TESTING_KERNEL=y 在 defconfig 后保留 → include/kernel-version.mk 把
# KERNEL_PATCHVER 切到 KERNEL_TESTING_PATCHVER=6.18(kernel-6.18=6.18.68)。
if [ -f config/Config-build.in ] && ! grep -q "^config HAS_TESTING_KERNEL" config/Config-build.in; then
  cat >> config/Config-build.in <<'EOF'

# 360v6 custom (Roc-script.sh): 补上缺失的 HAS_TESTING_KERNEL 定义,
# 使 CONFIG_TESTING_KERNEL 能通过 defconfig 切换到 6.18 测试内核
config HAS_TESTING_KERNEL
	bool
	default y
EOF
fi

# 位置参数(由 Build-OpenWrt.yml 传入): $1 = 设备配置文件路径, $2 = General 配置文件路径
WORKSPACE="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
DEVICE_CONFIG_FILE="${1:-${CONFIG_FILE:-}}"
GENERAL_CONFIG_FILE="${2:-${GENERAL_CONFIG_FILE:-configs/General.config}}"

THIRD_PARTY_SOURCES_FILE="${THIRD_PARTY_SOURCES_FILE:-$PWD/third-party-sources.txt}"
mkdir -p "$(dirname "$THIRD_PARTY_SOURCES_FILE")"
printf 'Repository\tBranch\tCommit\n' > "$THIRD_PARTY_SOURCES_FILE"

resolve_config_file() {
  local config_file="$1"

  if [ -f "$config_file" ]; then
    printf '%s\n' "$config_file"
  elif [ -f "$WORKSPACE/$config_file" ]; then
    printf '%s\n' "$WORKSPACE/$config_file"
  else
    echo "Error: configuration file was not found: $config_file" >&2
    return 1
  fi
}

CONFIG_FILES=()
if [ -n "$DEVICE_CONFIG_FILE" ]; then
  CONFIG_FILES+=("$(resolve_config_file "$DEVICE_CONFIG_FILE")")
elif [ -f .config ]; then
  # Keep direct invocations compatible with an existing OpenWrt .config.
  CONFIG_FILES+=("$PWD/.config")
else
  echo "Error: pass the device config as the first argument or CONFIG_FILE" >&2
  exit 1
fi
CONFIG_FILES+=("$(resolve_config_file "$GENERAL_CONFIG_FILE")")

config_symbol_enabled() {
  local symbol="$1"

  awk -v symbol="$symbol" '
    { sub(/\r$/, "") }
    $0 == symbol "=y" || $0 == symbol "=m" { enabled = 1; next }
    $0 == symbol "=n" || $0 == "# " symbol " is not set" { enabled = 0 }
    END { exit(enabled ? 0 : 1) }
  ' "${CONFIG_FILES[@]}"
}

target_device_package_enabled() {
  local package_name="$1"

  awk -v package_name="$package_name" '
    { sub(/\r$/, "") }
    /^CONFIG_TARGET_DEVICE_PACKAGES_[^=]+="/ {
      packages = $0
      sub(/^[^"]*"/, "", packages)
      sub(/"$/, "", packages)
      count = split(packages, values, /[[:space:]]+/)
      for (i = 1; i <= count; i++) {
        if (values[i] == package_name) {
          found = 1
        }
      }
    }
    END { exit(found ? 0 : 1) }
  ' "${CONFIG_FILES[@]}"
}

package_enabled() {
  local package_name

  for package_name in "$@"; do
    if config_symbol_enabled "CONFIG_PACKAGE_$package_name" || target_device_package_enabled "$package_name"; then
      return 0
    fi
  done

  return 1
}

clone_with_retry() {
  local target_dir="$1"
  local attempt
  shift

  for ((attempt = 1; attempt <= GIT_CLONE_RETRY_COUNT; attempt++)); do
    rm -rf "$target_dir"
    if git clone "$@" "$target_dir"; then
      return 0
    fi

    if [ "$attempt" -lt "$GIT_CLONE_RETRY_COUNT" ]; then
      echo "Git clone failed; retrying ($((attempt + 1))/$GIT_CLONE_RETRY_COUNT): ${*: -1}" >&2
      sleep $((attempt * 2))
    fi
  done

  echo "Error: git clone failed after $GIT_CLONE_RETRY_COUNT attempts: ${*: -1}" >&2
  return 1
}

record_git_revision() {
  local repo_url="$1"
  local branch="$2"
  local checkout_dir="$3"
  local commit
  local revision

  commit="$(git -C "$checkout_dir" rev-parse HEAD)"
  printf -v revision '%s\t%s\t%s' "$repo_url" "$branch" "$commit"
  grep -Fqx -- "$revision" "$THIRD_PARTY_SOURCES_FILE" || printf '%s\n' "$revision" >> "$THIRD_PARTY_SOURCES_FILE"
}

clone_repository() {
  local repo_url="$1"
  local branch="$2"
  local target_dir="$3"

  clone_with_retry "$target_dir" \
    --depth=1 \
    --no-tags \
    --branch "$branch" \
    --single-branch \
    "$repo_url"
  record_git_revision "$repo_url" "$branch" "$target_dir"
}

GIT_CLONE_RETRY_COUNT="${GIT_CLONE_RETRY_COUNT:-3}"

# 移除要替换的包(只删除你确定要替换/不用的)
rm -rf feeds/luci/applications/luci-app-argon-config
rm -rf feeds/luci/applications/luci-app-wechatpush
rm -rf feeds/luci/applications/luci-app-appfilter
rm -rf feeds/luci/applications/luci-app-frpc
rm -rf feeds/luci/applications/luci-app-frps
rm -rf feeds/luci/themes/luci-theme-argon
rm -rf feeds/packages/net/open-app-filter
rm -rf feeds/packages/net/ariang
rm -rf feeds/packages/net/frp
rm -rf feeds/packages/lang/golang

# Golang:固定 27.x = Go 1.27.5。
# 注意:passwall-packages 自带的 Xray-core 26.11.9 的 go.mod 要求 go >= 1.27,
# 用 25.x(Go 1.25.14)会导致 "golang 版本太低" 编译错误;26.x(Go 1.26)也不够。
rm -rf feeds/packages/lang/golang
git clone --depth 1 -b 27.x https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang
record_git_revision https://github.com/sbwml/packages_lang_golang 27.x feeds/packages/lang/golang

# -----------------------------
# 重要:不再单独删除 feeds/packages/net 的"核心库"
# PassWall 需要的核心库(xray-core/sing-box/hysteria 等)统一由下面的
# openwrt-passwall-packages 仓库替换提供
# -----------------------------

### PassWall(多核翻墙:Xray / Hysteria2 / TUIC 等)###

if package_enabled luci-app-passwall luci-app-passwall2; then
  # 移除 OpenWrt Feeds 自带的核心库
  rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall-packages main package/passwall-packages
fi

if package_enabled luci-app-passwall; then
  rm -rf feeds/luci/applications/luci-app-passwall
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall main package/luci-app-passwall
fi

if package_enabled luci-app-passwall2; then
  rm -rf feeds/luci/applications/luci-app-passwall2
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall2 main package/luci-app-passwall2
fi

### Nikki(MiHoMo):仅当 General.config 启用 CONFIG_PACKAGE_nikki 时拉取 ###
if package_enabled nikki; then
  rm -rf package/nikki
  clone_repository https://github.com/nikkinikki-org/OpenWrt-nikki.git main package/nikki

  FILES_DIR="$PWD/files/etc/nikki/run"
  mkdir -p "$FILES_DIR"

  wget -qO "$FILES_DIR/geoip.metadb" \
    "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb" \
    || { echo "ERROR: geoip.metadb download failed"; exit 1; }

  wget -qO "$FILES_DIR/geosite.dat" \
    "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat" \
    || { echo "ERROR: geosite.dat download failed"; exit 1; }

  printf '%s\n' "https://github.com/MetaCubeX/meta-rules-dat	release-latest	geoip.metadb+geosite.dat" >> "$THIRD_PARTY_SOURCES_FILE"

  echo "=== Nikki geo files ==="
  ls -la "$FILES_DIR"
fi

### Momo(sing-box):仅当 General.config 启用 CONFIG_PACKAGE_momo 时拉取 ###
if package_enabled momo; then
  rm -rf package/momo
  clone_repository https://github.com/nikkinikki-org/OpenWrt-momo.git main package/momo
fi

# 完成 feeds 包链接(必须在移除/替换 feeds 包之后执行)
./scripts/feeds install -a