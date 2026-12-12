#!/usr/bin/env bash
# ============================================================================
#  vpsprobe install.sh - 多源回退安装器
#
#  一键安装:
#    bash <(curl -fsSL https://cdn.jsdelivr.net/gh/USER/REPO@main/install.sh)
#
#  自定义安装目录:
#    bash <(curl -fsSL ...) -d /opt/bin
# ============================================================================

set -euo pipefail

INSTALL_DIR="/usr/local/bin"
BIN_NAME="vpsprobe"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--dir) INSTALL_DIR="${2:-/usr/local/bin}"; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1"; exit 1 ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# 按顺序尝试，第一个成功即停
# 发布前把 USER/REPO 换成你自己的
# ---------------------------------------------------------------------------
GH_USER="NIUMI1"
GH_REPO="vpsprobe"
R2_DOMAIN="https://pub-xxxxxxxx.r2.dev"

SOURCES=(
  "https://cdn.jsdelivr.net/gh/${GH_USER}/${GH_REPO}@main/vpsprobe.sh"
  "https://raw.githubusercontent.com/${GH_USER}/${GH_REPO}/main/vpsprobe.sh"
  "https://ghproxy.net/https://raw.githubusercontent.com/${GH_USER}/${GH_REPO}/main/vpsprobe.sh"
  "https://gh-proxy.com/https://raw.githubusercontent.com/${GH_USER}/${GH_REPO}/main/vpsprobe.sh"
  "${R2_DOMAIN}/vpsprobe.sh"
)

TMP="$(mktemp /tmp/vpsprobe.XXXXXX)"
trap 'rm -f "$TMP"' EXIT

ok=0
for url in "${SOURCES[@]}"; do
  printf '  → 尝试: %s\n' "$url"
  if curl -fsSL --max-time 25 -o "$TMP" "$url" 2>/dev/null && [[ -s "$TMP" ]]; then
    if head -1 "$TMP" | grep -q '^#!/usr/bin/env bash'; then
      ok=1
      printf '  \033[32m✓ 下载成功\033[0m\n'
      break
    else
      printf '  \033[33m内容校验失败，换下一个源\033[0m\n'
    fi
  else
    printf '  \033[33m失败\033[0m\n'
  fi
done

if [[ $ok -ne 1 ]]; then
  printf '\n\033[31m所有源都失败了。手动下载后执行:\033[0m\n'
  printf '  curl -fsSL <url> -o vpsprobe.sh && chmod +x vpsprobe.sh && mv vpsprobe.sh %s/%s\n' "$INSTALL_DIR" "$BIN_NAME"
  exit 1
fi

mkdir -p "$INSTALL_DIR"
install -m 0755 "$TMP" "$INSTALL_DIR/$BIN_NAME"

printf '\n\033[32m已安装: %s/%s\033[0m\n' "$INSTALL_DIR" "$BIN_NAME"
printf '验证: %s --version\n' "$BIN_NAME"
printf '用法: %s -a\n' "$BIN_NAME"
