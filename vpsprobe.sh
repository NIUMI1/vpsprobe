#!/usr/bin/env bash
# ============================================================================
#  vpsprobe.sh  v4 - VPS / 机场 / 邮局体检脚本
#
#  一条命令直接跑（无需安装）:
#    curl -fsSL https://raw.githubusercontent.com/NIUMI1/vpsprobe/main/vpsprobe.sh | bash
#
#  用法:
#    vpsprobe.sh              # 快速模式: 系统/磁盘/延迟/TCP/IP, 约 40-60 秒, 零安装
#    vpsprobe.sh -a           # 全量: +CPU +带宽 +路由 +流媒体 +邮件
#    vpsprobe.sh --cpu        # 只加 CPU 测试
#    vpsprobe.sh --no-net     # 不测带宽
#    vpsprobe.sh --ping 30    # 延迟采样次数
#    vpsprobe.sh --long       # 60 采样, 看晚高峰稳定性
#    vpsprobe.sh --deps       # 安装依赖(sysbench/iputils-ping), 需手动触发
#
#  设计原则: 默认不装任何东西, 所有外部命令带超时, 绝不卡死
# ============================================================================

set -o pipefail

VERSION="4.0.0"

# ---------------------------- CONFIG 区 ----------------------------
PING_TARGETS=(
  "电信-广东|202.96.128.86"
  "联通-广东|221.5.88.88"
  "移动-广东|211.136.192.6"
  "阿里DNS|223.5.5.5"
  "Cloudflare|1.1.1.1"
)
TCP_TARGETS=(
  "百度|www.baidu.com:443"
  "腾讯|www.qq.com:443"
  "阿里|www.taobao.com:443"
  "GitHub|github.com:443"
)
SPEED_TARGETS=(
  "Cloudflare|https://speed.cloudflare.com/__down?bytes=52428800"
  "阿里云镜像|https://mirrors.aliyun.com/ubuntu-releases/22.04/ubuntu-22.04.5-live-server-amd64.iso"
)
DNSBL_ZONES=(
  "Spamhaus|zen.spamhaus.org"
  "SpamCop|bl.spamcop.net"
  "Barracuda|b.barracudacentral.org"
)
MAIL_PORTS=(25 465 587 110 143 993 995)

PING_COUNT=5
TCP_SAMPLES=2
DD_SIZE_MB=256
DD_BLOCK_4K=64000
SPEED_MAXTIME=15
APT_TIMEOUT=120
REPORT="/root/vpsprobe-$(date +%Y%m%d-%H%M).md"
# -------------------------------------------------------------------

C_R="\033[0m"; C_B="\033[1m"; C_G="\033[32m"; C_Y="\033[33m"; C_C="\033[36m"; C_M="\033[35m"; C_RD="\033[31m"

DO_NET=0; DO_ROUTE=0; DO_MEDIA=0; DO_MAIL=0; DO_CPU=0; DO_DEPS=0; JSON_OUT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -a|--all)  DO_NET=1; DO_ROUTE=1; DO_MEDIA=1; DO_MAIL=1; DO_CPU=1
               DD_SIZE_MB=1024; DD_BLOCK_4K=256000; PING_COUNT=10 ;;
    --cpu)     DO_CPU=1 ;;
    --no-net)  DO_NET=0 ;;
    --net)     DO_NET=1 ;;
    --route)   DO_ROUTE=1 ;;
    --media)   DO_MEDIA=1 ;;
    --mail)    DO_MAIL=1 ;;
    --deps)    DO_DEPS=1 ;;
    --long)    PING_COUNT=60 ;;
    --ping)    PING_COUNT="${2:-5}"; shift ;;
    --json)    JSON_OUT="${2:-vpsprobe.json}"; shift ;;
    -V|--version) echo "vpsprobe $VERSION"; exit 0 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1"; exit 1 ;;
  esac
  shift
done

have() { command -v "$1" >/dev/null 2>&1; }
IP=""

hdr() {
  printf "\n${C_C}%s${C_R}\n" "────────────────────────────────────────────────────────"
  printf "${C_B}${C_C}  %s${C_R}\n" "$1"
  printf "${C_C}%s${C_R}\n" "────────────────────────────────────────────────────────"
  printf "\n### %s\n\n" "$1" >> "$REPORT"
}
row() {
  printf "  %s${C_G}%s${C_R}\n" "$(printf '%s: ' "$1")" "$2"
  printf -- "- %s: %s\n" "$1" "$2" >> "$REPORT"
}
warn_row() {
  printf "  %s${C_Y}%s${C_R}\n" "$(printf '%s: ' "$1")" "$2"
  printf -- "- %s: %s\n" "$1" "$2" >> "$REPORT"
}
bad_row() {
  printf "  %s${C_RD}%s${C_R}\n" "$(printf '%s: ' "$1")" "$2"
  printf -- "- %s: %s\n" "$1" "$2" >> "$REPORT"
}

declare -A J
jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\n'; }
loss_color() {
  local p="${1:-0}"
  if   [[ $p -eq 0 ]]; then echo "$C_G"
  elif [[ $p -lt 5 ]]; then echo "$C_Y"
  else echo "$C_RD"; fi
}

# ------------------------------ 依赖安装（仅 --deps）-----------------------
mod_deps() {
  hdr "安装依赖"
  if ! have apt-get; then
    bad_row "状态" "非 Debian/Ubuntu 系统，请手动安装 sysbench iputils-ping"
    return
  fi
  row "说明" "最多等待 ${APT_TIMEOUT}s，超时会中断并继续"
  timeout "$APT_TIMEOUT" apt-get update -qq >/dev/null 2>&1 \
    && row "apt update" "OK" || warn_row "apt update" "超时或失败"
  timeout "$APT_TIMEOUT" apt-get install -y -qq sysbench iputils-ping >/dev/null 2>&1 \
    && row "apt install" "OK" || warn_row "apt install" "超时或失败"
}

# ------------------------------ 系统 --------------------------------------
mod_sys() {
  hdr "系统信息"
  local os kern arch virt cpu cores mhz mem swap disk
  os=$( (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME") || echo unknown )
  kern=$(uname -r); arch=$(uname -m)
  virt=$(timeout 5 systemd-detect-virt 2>/dev/null || echo unknown)
  cpu=$(awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo | sed 's/  */ /g')
  cores=$(nproc)
  mhz=$(awk -F': ' '/cpu MHz/{printf "%.0f", $2; exit}' /proc/cpuinfo)
  mem=$(awk '/MemTotal/{printf "%.0f MB", $2/1024}' /proc/meminfo)
  swap=$(awk '/SwapTotal/{if($2>0) printf "%.0f MB", $2/1024}' /proc/meminfo)
  disk=$(df -h / | awk 'NR==2{print $2" (used "$3")"}')

  row "系统" "$os"; row "内核" "$kern"; row "架构" "$arch"; row "虚拟化" "$virt"
  row "CPU" "${cpu:-unknown}"; row "核心" "$cores 核 / ${mhz:-?} MHz"
  row "内存" "$mem"; row "Swap" "${swap:-无}"
  row "磁盘" "$disk"; row "主机名" "$(hostname)"

  J[os]="$os"; J[kernel]="$kern"; J[arch]="$arch"; J[virt]="$virt"
  J[cpu]="${cpu:-}"; J[cores]="$cores"; J[mem]="$mem"
}

mod_load() {
  hdr "负载"
  row "Uptime" "$(uptime -p 2>/dev/null || uptime)"
  row "Load" "$(cut -d' ' -f1-3 /proc/loadavg)"
  row "进程数" "$(ps -e --no-headers 2>/dev/null | wc -l)"
}

# ------------------------------ CPU（不装东西也能测）----------------------
mod_cpu() {
  hdr "CPU 性能"
  local done=0
  if have sysbench; then
    local s1
    s1=$(timeout 90 sysbench cpu --cpu-max-prime=20000 --threads=1 run 2>/dev/null \
         | awk -F': ' '/events per second/{print $2}')
    if [[ -n "$s1" ]]; then
      row "单核 (sysbench)" "${s1} events/s"
      J[cpu_single]="$s1"
      done=1
    fi
  fi
  # openssl 兜底：AES-256-GCM 吞吐，正好对应 Xray 加密
  if [[ $done -eq 0 ]] && have openssl; then
    local line val mb
    line=$(timeout 30 openssl speed -evp aes-256-gcm -seconds 2 2>/dev/null | grep '^aes-256-gcm' | head -1)
    if [[ -n "$line" ]]; then
      val=$(echo "$line" | awk '{print $NF}')
      mb=$(echo "$val" | sed 's/k$//' | awk '{printf "%.0f", $1/1000}')
      row "AES-256-GCM" "${mb} MB/s (16384B块)"
      J[cpu_aes]="${mb}"
      done=1
    fi
  fi
  if [[ $done -eq 0 ]]; then
    warn_row "状态" "无 sysbench/openssl，已跳过（可跑 --deps 安装）"
  fi
}

# ------------------------------ 磁盘 --------------------------------------
mod_disk() {
  hdr "磁盘 IO"
  local f=/tmp/.vp.dd w r w4 r4
  w=$(timeout 120 dd if=/dev/zero of=$f bs=1M count=$DD_SIZE_MB oflag=direct conv=fdatasync 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  r=$(timeout 120 dd if=$f of=/dev/null bs=1M iflag=direct 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  w4=$(timeout 120 dd if=/dev/zero of=$f bs=4k count=$DD_BLOCK_4K oflag=direct conv=fdatasync 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  r4=$(timeout 120 dd if=$f of=/dev/null bs=4k iflag=direct 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  rm -f $f
  row "顺序写" "${w:-n/a}"; row "顺序读" "${r:-n/a}"
  row "4K 写" "${w4:-n/a}"; row "4K 读" "${r4:-n/a}"
  J[disk_w]="${w:-}"; J[disk_r]="${r:-}"
}

# ------------------------------ 延迟 --------------------------------------
mod_ping() {
  hdr "ICMP 延迟 / 丢包 / 抖动 (${PING_COUNT} 采样)"
  if ! have ping; then
    warn_row "状态" "未安装 ping，已跳过（可跑 --deps 安装）"
    return
  fi
  local t name ip out loss stats min avg max mdev col
  local best_name="" best_avg=99999 worst_loss=0 worst_name="" all_dead=1

  printf "  ${C_B}%-13s %9s %8s %9s %6s${C_R}\n" "目标" "平均" "最小" "抖动" "丢包"
  printf -- "| 目标 | 平均 | 最小 | 最大 | 抖动 | 丢包 |\n|---|---|---|---|---|---|\n" >> "$REPORT"

  for t in "${PING_TARGETS[@]}"; do
    name="${t%%|*}"; ip="${t##*|}"
    out=$(timeout $((PING_COUNT + 10)) ping -c "$PING_COUNT" -i 0.2 -W 2 "$ip" 2>/dev/null)
    if [[ -z "$out" ]] || ! echo "$out" | grep -q 'rtt\|round-trip'; then
      printf "  %-13s ${C_RD}%s${C_R}\n" "$name" "超时/ICMP被禁"
      printf -- "| %s | - | - | - | - | 不可达 |\n" "$name" >> "$REPORT"
      continue
    fi
    loss=$(echo "$out" | grep -o '[0-9]*% packet loss' | head -1 | grep -o '^[0-9]*')
    loss="${loss:-0}"
    stats=$(echo "$out" | grep -E 'rtt|round-trip' | sed 's/^.*= *//; s/ ms$//')
    min=$(echo "$stats" | cut -d/ -f1)
    avg=$(echo "$stats" | cut -d/ -f2)
    max=$(echo "$stats" | cut -d/ -f3)
    mdev=$(echo "$stats" | cut -d/ -f4)
    col=$(loss_color "$loss")
    all_dead=0
    printf "  %-13s ${C_G}%8s${C_R} %7s ${C_Y}±%7s${C_R} ${col}%5s%%${C_R}\n" \
      "$name" "$avg" "$min" "$mdev" "$loss"
    printf -- "| %s | %s ms | %s ms | %s ms | ±%s ms | %s%% |\n" \
      "$name" "$avg" "$min" "$max" "$mdev" "$loss" >> "$REPORT"
    J["ping_${name}"]="${avg}ms/${loss}%"
    awk -v a="$avg" -v b="$best_avg" 'BEGIN{exit !(a<b)}' && { best_avg="$avg"; best_name="$name"; }
    [[ $loss -ge $worst_loss ]] && { worst_loss=$loss; worst_name="$name"; }
  done

  echo "" >> "$REPORT"
  [[ -n "$best_name" ]] && row "最优线路" "${best_name} ${best_avg}ms"
  if [[ $worst_loss -gt 0 ]]; then
    if [[ $worst_loss -ge 5 ]]; then bad_row "最大丢包" "${worst_name} ${worst_loss}%（线路差）"
    else warn_row "最大丢包" "${worst_name} ${worst_loss}%"; fi
  else
    [[ $all_dead -eq 0 ]] && row "丢包" "全部 0%"
  fi
  [[ $all_dead -eq 1 ]] && warn_row "提示" "ICMP 全部超时，看下面 TCP 延迟"
}

# ------------------------------ TCP 延迟 ----------------------------------
mod_tcp() {
  hdr "TCP 握手延迟 (绕开 ICMP 限速)"
  local item name host port i total ok cnt avg col
  printf "  ${C_B}%-13s %10s %8s${C_R}\n" "目标" "平均" "成功"
  printf -- "| 目标 | 平均 | 采样 |\n|---|---|---|\n" >> "$REPORT"
  for item in "${TCP_TARGETS[@]}"; do
    name="${item%%|*}"; host="${item#*|}"
    port="${host##*:}"; host="${host%:*}"
    total=0; ok=0
    for ((i=0; i<TCP_SAMPLES; i++)); do
      local t0 t1
      t0=$(date +%s%N)
      if timeout 5 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null; then
        t1=$(date +%s%N)
        total=$(( total + (t1 - t0) / 1000000 ))
        ok=$(( ok + 1 ))
      fi
    done
    if [[ $ok -gt 0 ]]; then
      avg=$(( total / ok ))
      col="$C_G"; [[ $avg -gt 200 ]] && col="$C_Y"; [[ $avg -gt 400 ]] && col="$C_RD"
      [[ $ok -lt $TCP_SAMPLES ]] && col="$C_Y"
      printf "  %-13s ${col}%7s ms${C_R} %5s/%s\n" "$name" "$avg" "$ok" "$TCP_SAMPLES"
      printf -- "| %s | %s ms | %s/%s |\n" "$name" "$avg" "$ok" "$TCP_SAMPLES" >> "$REPORT"
      J["tcp_${name}"]="${avg}ms"
    else
      printf "  %-13s ${C_RD}%s${C_R}\n" "$name" "不可达"
      printf -- "| %s | - | 0/%s |\n" "$name" "$TCP_SAMPLES" >> "$REPORT"
    fi
  done
}

# ------------------------------ 带宽 --------------------------------------
mod_net() {
  hdr "出口带宽"
  local item name url sp mbps
  for item in "${SPEED_TARGETS[@]}"; do
    name="${item%%|*}"; url="${item#*|}"
    sp=$(curl -o /dev/null -sL --max-time $SPEED_MAXTIME -w '%{speed_download}' "$url" 2>/dev/null)
    if [[ -z "$sp" || "$sp" == "0" ]]; then
      bad_row "$name" "失败/超时"
    else
      mbps=$(awk -v s="$sp" 'BEGIN{printf "%.1f", s*8/1000000}')
      row "$name" "${mbps} Mbps"
      J["speed_${name}"]="$mbps"
    fi
  done
}

# ------------------------------ IP / 纯净度 ------------------------------
mod_ip() {
  hdr "IP 与纯净度"
  IP=$(curl -s --max-time 8 https://api.ipify.org 2>/dev/null)
  [[ -z "$IP" ]] && IP=$(curl -s --max-time 8 http://ifconfig.me 2>/dev/null)
  row "公网 IP" "${IP:-获取失败}"
  J[ip]="$IP"

  local api
  api=$(curl -s --max-time 8 "http://ip-api.com/json/${IP}?fields=status,country,city,as,proxy,hosting,mobile" 2>/dev/null)
  if have python3 && [[ -n "$api" ]]; then
    row "地区" "$(printf '%s' "$api" | timeout 5 python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("country","")+" "+d.get("city",""))' 2>/dev/null)"
    row "ASN" "$(printf '%s' "$api" | timeout 5 python3 -c 'import sys,json;print(json.load(sys.stdin).get("as",""))' 2>/dev/null)"
    row "标记 代理/机房/移动" "$(printf '%s' "$api" | timeout 5 python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("proxy"),d.get("hosting"),d.get("mobile"))' 2>/dev/null)"
  fi

  local ptr
  ptr=$(getent hosts "$IP" 2>/dev/null | awk '{print $2}')
  row "PTR 反解" "${ptr:-无}"
  J[ptr]="${ptr:-}"

  if [[ -n "$IP" ]]; then
    local rev bl zname zone res
    rev=$(echo "$IP" | awk -F. '{print $4"."$3"."$2"."$1}')
    for bl in "${DNSBL_ZONES[@]}"; do
      zname="${bl%%|*}"; zone="${bl##*|}"
      res=$(timeout 5 getent hosts "${rev}.${zone}" 2>/dev/null | awk '{print $1}' | head -1)
      if [[ -z "$res" ]]; then
        printf "  %-12s ${C_G}%s${C_R}\n" "$zname" "未列入"
        printf -- "- %s: 未列入\n" "$zname" >> "$REPORT"
      elif [[ "$res" == 127.255.255.* ]]; then
        warn_row "$zname" "查询被拒"
      else
        bad_row "$zname" "已列入 ($res)"
        J[dnsbl]="${J[dnsbl]:-}$zname,"
      fi
    done
  fi
}

# ------------------------------ 邮件 --------------------------------------
mod_mail() {
  hdr "邮件端口"
  local p listen=""
  for p in "${MAIL_PORTS[@]}"; do
    ss -tln 2>/dev/null | grep -qE ":${p}\s" && listen+="${p} "
  done
  row "本地监听" "${listen:-无}"

  timeout 8 bash -c 'exec 3<>/dev/tcp/gmail-smtp-in.l.google.com/25' >/dev/null 2>&1
  local rc=$?
  if [[ $rc -eq 0 ]]; then row "出站 25" "可用"; J[port25_out]="open"
  elif [[ $rc -eq 124 ]]; then bad_row "出站 25" "超时（极可能被封）"; J[port25_out]="timeout"
  else bad_row "出站 25" "拒绝/不可达"; J[port25_out]="blocked"; fi

  timeout 8 bash -c 'exec 3<>/dev/tcp/smtp.gmail.com/587' >/dev/null 2>&1 \
    && row "出站 587" "可用" || bad_row "出站 587" "不可用"
  timeout 8 bash -c 'exec 3<>/dev/tcp/smtp.gmail.com/465' >/dev/null 2>&1 \
    && row "出站 465" "可用" || bad_row "出站 465" "不可用"
}

# ------------------------------ 路由 --------------------------------------
mod_route() {
  hdr "回程路由 (NextTrace)"
  if ! have nexttrace; then
    warn_row "状态" "未安装 nexttrace，已跳过"
    return
  fi
  local t
  for t in "202.96.128.86 电信" "221.5.88.88 联通" "211.136.192.6 移动"; do
    printf "  ${C_Y}→ %s${C_R}\n" "$t"
    printf -- "- 回程 %s\n" "$t" >> "$REPORT"
    timeout 60 nexttrace -q 1 -m 18 "${t% *}" 2>/dev/null | sed 's/^/    /' >> "$REPORT"
  done
}

# ------------------------------ 流媒体 ------------------------------------
mod_media() {
  hdr "流媒体 / AI"
  local yt nf gpt
  yt=$(curl -s --max-time 10 "https://www.youtube.com/premium" | grep -o '"countryCode":"[A-Z]*"' | head -1 | cut -d'"' -f4)
  row "YouTube Premium" "${yt:-未知}"
  nf=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "https://www.netflix.com/title/81280792")
  row "Netflix" "HTTP $nf"
  gpt=$(curl -s --max-time 10 "https://chat.openai.com/cdn-cgi/trace" | awk -F= '/^loc=/{print $2}')
  row "ChatGPT 区域" "${gpt:-不可达}"
}

# ------------------------------ 汇总 --------------------------------------
mod_summary() {
  hdr "结论"
  local flags=()
  [[ -n "${J[dnsbl]}" ]] && flags+=("IP 在黑名单: ${J[dnsbl]}")
  [[ "${J[port25_out]}" == "blocked" || "${J[port25_out]}" == "timeout" ]] && flags+=("25 出站被封，不能建邮局发信")
  if [[ ${#flags[@]} -eq 0 ]]; then row "状态" "未发现明显问题"
  else local f; for f in "${flags[@]}"; do bad_row "注意" "$f"; done; fi
  row "报告" "$REPORT"
  [[ -n "$IP" ]] && row "纯净度复核" "https://ping0.cc/ip/${IP}"
}

# ------------------------------ main --------------------------------------
main() {
  : > "$REPORT"
  { echo "# VPS 体检报告"; echo ""; echo "- 时间: $(date '+%F %T %Z')"; echo "- 版本: vpsprobe $VERSION"; echo "- 主机: $(hostname)"; } >> "$REPORT"

  printf "${C_M}${C_B}\n  vpsprobe v%s  -  VPS / 机场 / 邮局体检\n${C_R}\n" "$VERSION"
  printf "  报告: ${C_G}%s${C_R}\n" "$REPORT"

  [[ $DO_DEPS -eq 1 ]] && mod_deps
  mod_sys; mod_load; mod_disk; mod_ping; mod_tcp; mod_ip
  [[ $DO_CPU   -eq 1 ]] && mod_cpu
  [[ $DO_NET   -eq 1 ]] && mod_net
  [[ $DO_MAIL  -eq 1 ]] && mod_mail
  [[ $DO_ROUTE -eq 1 ]] && mod_route
  [[ $DO_MEDIA -eq 1 ]] && mod_media
  mod_summary

  if [[ -n "$JSON_OUT" ]]; then
    { echo "{"; local first=1 k
      for k in "${!J[@]}"; do
        [[ $first -eq 0 ]] && printf ",\n"
        first=0
        printf '  "%s": "%s"' "$k" "$(jesc "${J[$k]}")"
      done; printf "\n}\n"; } > "$JSON_OUT"
    printf "\n  JSON: ${C_G}%s${C_R}\n" "$JSON_OUT"
  fi
  printf "\n${C_G}${C_B}  完成${C_R}\n\n"
}

main
