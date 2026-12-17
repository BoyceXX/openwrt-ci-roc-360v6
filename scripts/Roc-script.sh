#!/usr/bin/env bash
# 精简版编译准备脚本(保留自 BoyceXX/openwrt-ci-roc-360v6 定制版)
#
# 与上游 Roc-script.sh 的差异:
#   - 不做基于 .config 的条件化软件包拉取:固定移除一批非核心包,
#     固定拉取 Nikki(MiHoMo)、Momo(sing-box) 及 geo 数据。
#   - 兼容 Build-OpenWrt.yml 的调用方式(会传入设备配置和 General 配置两个参数,
#     本脚本不依赖这两个参数,仅保留接口兼容)。
#   - 结尾执行 ./scripts/feeds install -a 完成 feeds 包链接
#     (上游同样在 Roc-script.sh 结尾执行该命令,Build-OpenWrt.yml 只负责 update)。
#   - 生成 third-party-sources.txt(Format: Repository<BS>Branch<BS>Commit),
#     Build-OpenWrt.yml 的 Organize Files 步骤要求该文件存在且非空。
set -euo pipefail
export GIT_TERMINAL_PROMPT=0
git config --global --unset-all http.https://github.com/.extraheader 2>/dev/null || true

# 位置参数(由 Build-OpenWrt.yml 传入,本脚本不使用,保留以免误用):
#   $1 = 设备配置文件路径, $2 = General 配置文件路径

THIRD_PARTY_SOURCES_FILE="${THIRD_PARTY_SOURCES_FILE:-$PWD/third-party-sources.txt}"
mkdir -p "$(dirname "$THIRD_PARTY_SOURCES_FILE")"
printf 'Repository\tBranch\tCommit\n' > "$THIRD_PARTY_SOURCES_FILE"

# 记录第三方仓库实际拉取的 commit,供发布产物核对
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

# -----------------------------
# 加固版 Git 稀疏克隆:只取指定目录到 openwrt/package/
# 用法:git_sparse_clone <branch> <repo_url> <path1> [path2...]
# -----------------------------
git_sparse_clone() {
  local branch="$1"
  local repourl="$2"
  shift 2

  local repodir
  repodir="$(basename "$repourl")"
  repodir="${repodir%.git}"

  rm -rf "$repodir"
  git clone --depth=1 -b "$branch" --single-branch --filter=blob:none --sparse "$repourl" "$repodir"

  pushd "$repodir" >/dev/null
  git sparse-checkout set "$@"
  popd >/dev/null

  mkdir -p package
  for p in "$@"; do
    if [ -e "$repodir/$p" ]; then
      mv -f "$repodir/$p" package/
    else
      echo "WARN: sparse path not found in repo: $repourl -> $p"
    fi
  done

  rm -rf "$repodir"
}

# 可选:如果你确实不需要 ariang,就不要再拉它;否则保留这行
# git_sparse_clone ariang https://github.com/laipeng668/packages net/ariang

# Golang:固定 25.x(给 Nikki/Momo 编译用)
rm -rf feeds/packages/lang/golang
git clone --depth 1 -b 25.x https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang
record_git_revision https://github.com/sbwml/packages_lang_golang 25.x feeds/packages/lang/golang

# -----------------------------
# 重要:不再删除 feeds/packages/net 的“核心库”
# 否则会导致依赖(v2ray-geoip/geosite 或 geodata)缺失,出现 warning/编译失败
# -----------------------------
# (这里不需要 PassWall/OpenClash 相关操作,全部删掉)

# -----------------------------
# Nikki(MiHoMo): 拉包 + 预下载 Geo 数据到 OpenWrt 的 files/(随固件打包)
# -----------------------------
rm -rf package/nikki
git clone --depth=1 -b main https://github.com/nikkinikki-org/OpenWrt-nikki.git package/nikki
record_git_revision https://github.com/nikkinikki-org/OpenWrt-nikki.git main package/nikki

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

# -----------------------------
# Momo(sing-box)
# -----------------------------
rm -rf package/momo
git clone --depth=1 -b main \
  https://github.com/nikkinikki-org/OpenWrt-momo.git \
  package/momo
record_git_revision https://github.com/nikkinikki-org/OpenWrt-momo.git main package/momo

# 完成 feeds 包链接(必须在移除/替换 feeds 包之后执行)
./scripts/feeds install -a