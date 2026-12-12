#!/usr/bin/env bash
# ============================================================================
#  vpsprobe.sh  v3 - VPS / 机场节点 / 邮局体检脚本
#
#  用法:
#    bash vpsprobe.sh                # 快速: 系统/CPU/磁盘/延迟丢包/TCP延迟/IP/带宽
#    bash vpsprobe.sh -a             # 全量: +回程路由 +流媒体 +邮件端口 +黑名单
#    bash vpsprobe.sh --no-net       # 跳过带宽测试(省流量)
#    bash vpsprobe.sh --ping 30      # 延迟采样次数(默认10, 晚高峰建议30-60)
#    bash vpsprobe.sh --long         # 长时间丢包监测(3分钟, 看稳定性)
#    bash vpsprobe.sh --mail         # 只追加邮件端口/PTR/黑名单
#    bash vpsprobe.sh --route        # 只追加回程路由
#    bash vpsprobe.sh --media        # 只追加流媒体解锁
#    bash vpsprobe.sh --json x.json  # 额外输出 JSON
#
#  延迟测试说明:
#   - ICMP 部分: min/avg/max/mdev(抖动) + 丢包率, 按丢包分级告警
#   - TCP 部分 : 三次握手耗时, 绕开 ICMP 限速, 更接近真实代理体验
#   - ping0.cc 有人机验证无法直接调, 结尾给链接手动复核
# ============================================================================

set -o pipefail

VERSION="3.0.0"

# ---------------------------- CONFIG 区 ----------------------------
PING_TARGETS=(
  "电信-广东|202.96.128.86"
  "联通-广东|221.5.88.88"
  "移动-广东|211.136.192.6"
  "电信-上海|61.129.42.6"
  "联通-北京|123.125.99.1"
  "移动-北京|211.136.25.153"
  "阿里DNS|223.5.5.5"
  "Cloudflare|1.1.1.1"
)
TCP_TARGETS=(
  "百度|www.baidu.com:443"
  "腾讯|www.qq.com:443"
  "阿里|www.taobao.com:443"
  "B站|www.bilibili.com:443"
  "GitHub|github.com:443"
)
SPEED_TARGETS=(
  "Cloudflare|https://speed.cloudflare.com/__down?bytes=104857600"
  "阿里云镜像|https://mirrors.aliyun.com/ubuntu-releases/22.04/ubuntu-22.04.5-live-server-amd64.iso"
  "腾讯云镜像|https://mirrors.cloud.tencent.com/ubuntu-releases/22.04/ubuntu-22.04.5-live-server-amd64.iso"
)
DNSBL_ZONES=(
  "Spamhaus-ZEN|zen.spamhaus.org"
  "SpamCop|bl.spamcop.net"
  "Barracuda|b.barracudacentral.org"
  "SORBS|dnsbl.sorbs.net"
)
MAIL_PORTS=(25 465 587 110 143 993 995)
PING_COUNT=10
TCP_SAMPLES=3
SPEED_MAXTIME=18
DD_SIZE_MB=1024
DD_BLOCK_4K=256000
SYSBENCH_PRIME=20000
REPORT="/root/vpsprobe-$(date +%Y%m%d-%H%M).md"
PING0_URL="https://ping0.cc/ip"
# -------------------------------------------------------------------

C_R="\033[0m"; C_B="\033[1m"; C_G="\033[32m"; C_Y="\033[33m"; C_C="\033[36m"; C_M="\033[35m"; C_RD="\033[31m"

DO_NET=1; DO_ROUTE=0; DO_MEDIA=0; DO_MAIL=0; DO_LONG=0; JSON_OUT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -a|--all)  DO_ROUTE=1; DO_MEDIA=1; DO_MAIL=1 ;;
    --no-net)  DO_NET=0 ;;
    --route)   DO_ROUTE=1 ;;
    --media)   DO_MEDIA=1 ;;
    --mail)    DO_MAIL=1 ;;
    --long)    DO_LONG=1; PING_COUNT=60 ;;
    --ping)    PING_COUNT="${2:-10}"; shift ;;
    --json)    JSON_OUT="${2:-vpsprobe.json}"; shift ;;
    -V|--version) echo "vpsprobe $VERSION"; exit 0 ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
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

# 丢包分级: 0% -> 绿, <5% -> 黄, >=5% -> 红
loss_color() {
  local p="${1:-0}"
  if   [[ $p -eq 0 ]]; then echo "$C_G"
  elif [[ $p -lt 5 ]]; then echo "$C_Y"
  else echo "$C_RD"; fi
}

# ------------------------------- 系统 --------------------------------------
mod_sys() {
  hdr "系统信息"
  local os kern arch virt cpu cores mhz mem swap disk
  os=$( (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME") || echo unknown )
  kern=$(uname -r); arch=$(uname -m)
  virt=$(systemd-detect-virt 2>/dev/null || echo unknown)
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
  row "进程数" "$(ps -e --no-headers | wc -l)"
}

# ------------------------------- CPU ---------------------------------------
mod_cpu() {
  hdr "CPU 性能 (sysbench)"
  have sysbench || (apt-get update -qq && apt-get install -y -qq sysbench) >/dev/null 2>&1
  if have sysbench; then
    local s1 sn
    s1=$(sysbench cpu --cpu-max-prime=$SYSBENCH_PRIME --threads=1 run 2>/dev/null | awk -F': ' '/events per second/{print $2}')
    sn=$(sysbench cpu --cpu-max-prime=$SYSBENCH_PRIME --threads=$(nproc) run 2>/dev/null | awk -F': ' '/events per second/{print $2}')
    row "单核" "${s1:-失败} events/s"
    row "多核" "${sn:-失败} events/s"
    J[cpu_single]="${s1:-}"; J[cpu_multi]="${sn:-}"
  else
    bad_row "状态" "sysbench 安装失败，已跳过"
  fi
}

# ------------------------------- 磁盘 --------------------------------------
mod_disk() {
  hdr "磁盘 IO"
  local f=/tmp/.vpsprobe.dd w r w4 r4
  w=$(dd if=/dev/zero of=$f bs=1M count=$DD_SIZE_MB oflag=direct conv=fdatasync 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  r=$(dd if=$f of=/dev/null bs=1M iflag=direct 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  w4=$(dd if=/dev/zero of=$f bs=4k count=$DD_BLOCK_4K oflag=direct conv=fdatasync 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  r4=$(dd if=$f of=/dev/null bs=4k iflag=direct 2>&1 | tail -1 | awk -F', ' '{print $NF}')
  rm -f $f
  row "顺序写 1M" "${w:-n/a}"; row "顺序读 1M" "${r:-n/a}"
  row "4K 写" "${w4:-n/a}"; row "4K 读" "${r4:-n/a}"
  J[disk_w]="${w:-}"; J[disk_r]="${r:-}"
}

# ---------------------------- 延迟 / 丢包 / 抖动 ---------------------------
mod_ping() {
  hdr "ICMP 延迟 / 丢包 / 抖动 (${PING_COUNT} 采样)"
  if ! have ping; then (apt-get install -y -qq iputils-ping) >/dev/null 2>&1; fi
  if ! have ping; then bad_row "状态" "ping 不可用（需 iputils-ping）"; return; fi

  local t name ip out loss stats min avg max mdev col
  local best_name="" best_avg=99999
  local worst_loss=0 worst_name="" all_dead=1

  printf "  ${C_B}%-13s %9s %8s %10s %6s${C_R}\n" "目标" "平均" "最小" "抖动" "丢包"
  printf -- "| 目标 | 平均 | 最小 | 最大 | 抖动 | 丢包 |\n|---|---|---|---|---|---|\n" >> "$REPORT"

  for t in "${PING_TARGETS[@]}"; do
    name="${t%%|*}"; ip="${t##*|}"
    out=$(ping -c "$PING_COUNT" -i 0.3 -W 2 "$ip" 2>/dev/null)
    if [[ -z "$out" ]] || ! echo "$out" | grep -q 'rtt\|round-trip'; then
      printf "  %-13s ${C_RD}%s${C_R}\n" "$name" "超时/ICMP被禁"
      printf -- "| %s | - | - | - | - | 不可达 |\n" "$name" >> "$REPORT"
      loss=""   # 不可达不计入丢包统计，避免误判为线路差
    else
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
    fi
    # 统计最优/最差
    if [[ -n "$avg" ]] && awk -v a="$avg" -v b="$best_avg" 'BEGIN{exit !(a<b)}'; then
      best_avg="$avg"; best_name="$name"
    fi
    if [[ -n "$loss" ]] && [[ $loss -ge $worst_loss ]]; then
      worst_loss=$loss; worst_name="$name"
    fi
    min=""; avg=""; max=""; mdev=""
  done

  echo "" >> "$REPORT"
  if [[ -n "$best_name" ]]; then
    row "最优线路" "${best_name} ${best_avg}ms"
  fi
  if [[ $worst_loss -gt 0 ]]; then
    if [[ $worst_loss -ge 5 ]]; then
      bad_row "最大丢包" "${worst_name} ${worst_loss}%（线路质量差）"
    else
      warn_row "最大丢包" "${worst_name} ${worst_loss}%"
    fi
  else
    row "丢包" "全部 0%"
  fi

  # ICMP 被限速提示：全部目标都超时才提示
  if [[ "$all_dead" == "1" ]]; then
    warn_row "提示" "所有 ICMP 目标均超时，可能被上游限速，请看下面 TCP 延迟"
  fi
}

# ---------------------------- TCP 握手延迟 --------------------------------
mod_tcp() {
  hdr "TCP 握手延迟 (绕开 ICMP 限速)"
  local item name host port i total ok cnt avg col
  printf "  ${C_B}%-13s %10s %8s${C_R}\n" "目标" "平均" "成功"
  printf -- "| 目标 | 平均 | 采样成功 |\n|---|---|---|\n" >> "$REPORT"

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

# ------------------------------- 带宽 --------------------------------------
mod_net() {
  hdr "出口带宽 (curl)"
  local item name url sp mbps
  for item in "${SPEED_TARGETS[@]}"; do
    name="${item%%|*}"; url="${item#*|}"
    sp=$(curl -o /dev/null -sL --max-time $SPEED_MAXTIME -w '%{speed_download}' "$url" 2>/dev/null)
    if [[ -z "$sp" || "$sp" == "0" ]]; then
      bad_row "$name" "失败 / 超时"
    else
      mbps=$(awk -v s="$sp" 'BEGIN{printf "%.1f", s*8/1000000}')
      row "$name" "${mbps} Mbps"
      J["speed_${name}"]="$mbps"
    fi
  done
}

# ------------------------------- IP / 纯净度 ------------------------------
mod_ip() {
  hdr "IP 与纯净度"
  IP=$(curl -s --max-time 10 https://api.ipify.org 2>/dev/null)
  [[ -z "$IP" ]] && IP=$(curl -s --max-time 10 http://ifconfig.me 2>/dev/null)
  row "公网 IP" "${IP:-获取失败}"
  J[ip]="$IP"

  local api
  api=$(curl -s --max-time 12 "http://ip-api.com/json/${IP}?fields=status,country,regionName,city,isp,org,as,proxy,hosting,mobile" 2>/dev/null)
  if have python3 && [[ -n "$api" ]]; then
    row "地区" "$(printf '%s' "$api" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("country","")+" "+d.get("city",""))' 2>/dev/null)"
    row "ASN" "$(printf '%s' "$api" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("as",""))' 2>/dev/null)"
    local proxy hosting mobile
    proxy=$(printf '%s' "$api" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("proxy"))' 2>/dev/null)
    hosting=$(printf '%s' "$api" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("hosting"))' 2>/dev/null)
    mobile=$(printf '%s' "$api" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("mobile"))' 2>/dev/null)
    row "标记 代理/机房/移动" "${proxy}/${hosting}/${mobile}"
  fi

  local ii ctype
  ii=$(curl -s --max-time 12 "https://ipinfo.io/${IP}/json" 2>/dev/null)
  if have python3 && [[ -n "$ii" ]]; then
    ctype=$(printf '%s' "$ii" | python3 -c 'import sys,json;d=json.load(sys.stdin);print((d.get("company") or {}).get("type",""))' 2>/dev/null)
    [[ -n "$ctype" ]] && row "ipinfo 类型" "$ctype"
  fi

  local ptr
  ptr=$(getent hosts "$IP" 2>/dev/null | awk '{print $2}')
  [[ -z "$ptr" ]] && have dig && ptr=$(dig +short -x "$IP" 2>/dev/null | head -1)
  row "PTR 反解" "${ptr:-无}"
  J[ptr]="${ptr:-}"

  if [[ -n "$IP" ]]; then
    local rev bl zname zone res
    rev=$(echo "$IP" | awk -F. '{print $4"."$3"."$2"."$1}')
    for bl in "${DNSBL_ZONES[@]}"; do
      zname="${bl%%|*}"; zone="${bl##*|}"
      res=$(getent hosts "${rev}.${zone}" 2>/dev/null | awk '{print $1}' | head -1)
      if [[ -z "$res" ]]; then
        printf "  %-14s ${C_G}%s${C_R}\n" "$zname" "未列入"
        printf -- "- %s: 未列入\n" "$zname" >> "$REPORT"
      elif [[ "$res" == 127.255.255.* ]]; then
        warn_row "$zname" "查询被拒（换 DNS 重试）"
      else
        bad_row "$zname" "已列入黑名单 ($res)"
        J[dnsbl]="${J[dnsbl]:-}$zname,"
      fi
    done
  fi
  row "参考" "${PING0_URL}/${IP}"
}

# ------------------------------- 邮件端口 ----------------------------------
mod_mail() {
  hdr "邮件端口与邮局可用性"
  local p listen=""
  for p in "${MAIL_PORTS[@]}"; do
    if ss -tln 2>/dev/null | grep -qE ":${p}\s"; then listen+="${p} "; fi
  done
  row "本地监听" "${listen:-无}"

  timeout 8 bash -c 'exec 3<>/dev/tcp/gmail-smtp-in.l.google.com/25' >/dev/null 2>&1
  local rc=$?
  if [[ $rc -eq 0 ]]; then
    row "出站 25 (Gmail)" "可用"; J[port25_out]="open"
  elif [[ $rc -eq 124 ]]; then
    bad_row "出站 25 (Gmail)" "超时（极可能被封）"; J[port25_out]="timeout"
  else
    bad_row "出站 25 (Gmail)" "拒绝/不可达（被商家封锁）"; J[port25_out]="blocked"
  fi

  timeout 8 bash -c 'exec 3<>/dev/tcp/smtp.gmail.com/587' >/dev/null 2>&1 \
    && row "出站 587" "可用" || bad_row "出站 587" "不可用"
  timeout 8 bash -c 'exec 3<>/dev/tcp/smtp.gmail.com/465' >/dev/null 2>&1 \
    && row "出站 465" "可用" || bad_row "出站 465" "不可用"

  if [[ " $listen " == *" 25 "* ]]; then
    local banner
    banner=$(timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/25; head -1 <&3' 2>/dev/null)
    [[ -n "$banner" ]] && row "25 banner" "$banner"
  fi
  echo "" >> "$REPORT"
  echo "> 入站 25 是否从公网可达，脚本无法自测，用 mxtoolbox 或从外部 telnet 验证。" >> "$REPORT"
}

# ------------------------------- 路由 --------------------------------------
mod_route() {
  hdr "回程路由 (NextTrace)"
  if ! have nexttrace; then
    local v
    v=$(curl -s --max-time 15 https://api.github.com/repos/nxtrace/NTrace-core/releases/latest \
        | grep -o '"tag_name": *"[^"]*"' | head -1 | cut -d'"' -f4)
    [[ -n "$v" ]] && curl -sL --max-time 90 -o /usr/local/bin/nexttrace \
        "https://github.com/nxtrace/NTrace-core/releases/download/${v}/nexttrace_linux_amd64" 2>/dev/null
    chmod +x /usr/local/bin/nexttrace 2>/dev/null
  fi
  if ! have nexttrace; then bad_row "状态" "安装失败，跳过"; return; fi
  local t
  for t in "202.96.128.86 电信" "221.5.88.88 联通" "211.136.192.6 移动"; do
    printf "  ${C_Y}→ %s${C_R}\n" "$t"
    printf -- "- 回程 %s\n" "$t" >> "$REPORT"
    nexttrace -q 1 -m 18 "${t% *}" 2>/dev/null | sed 's/^/    /' >> "$REPORT"
  done
}

# ------------------------------- 流媒体 ------------------------------------
mod_media() {
  hdr "流媒体 / AI 解锁"
  local yt nf gpt
  yt=$(curl -s --max-time 12 "https://www.youtube.com/premium" | grep -o '"countryCode":"[A-Z]*"' | head -1 | cut -d'"' -f4)
  row "YouTube Premium" "${yt:-未知}"
  nf=$(curl -s -o /dev/null -w '%{http_code}' --max-time 12 "https://www.netflix.com/title/81280792")
  row "Netflix" "HTTP $nf"
  gpt=$(curl -s --max-time 12 "https://chat.openai.com/cdn-cgi/trace" | awk -F= '/^loc=/{print $2}')
  row "ChatGPT 区域" "${gpt:-不可达}"
}

# ------------------------------- 汇总 --------------------------------------
mod_summary() {
  hdr "结论"
  local flags=()
  [[ -n "${J[dnsbl]}" ]] && flags+=("IP 在黑名单: ${J[dnsbl]}")
  [[ "${J[port25_out]}" == "blocked" || "${J[port25_out]}" == "timeout" ]] && \
    flags+=("25 出站被封，不能自建邮局发信")
  if [[ ${#flags[@]} -eq 0 ]]; then
    row "状态" "未发现明显问题"
  else
    local f; for f in "${flags[@]}"; do bad_row "注意" "$f"; done
  fi
  row "报告" "$REPORT"
  row "纯净度复核" "${PING0_URL}/${J[ip]}"
}

# ------------------------------- main --------------------------------------
main() {
  : > "$REPORT"
  { echo "# VPS 体检报告"; echo ""; echo "- 时间: $(date '+%F %T %Z')"; echo "- 主机: $(hostname)"; } >> "$REPORT"

  printf "${C_M}${C_B}\n  vpsprobe v3  -  VPS / 机场 / 邮局体检\n${C_R}\n"
  printf "  报告: ${C_G}%s${C_R}\n" "$REPORT"

  mod_sys; mod_load; mod_cpu; mod_disk; mod_ping; mod_tcp; mod_ip
  [[ $DO_NET   -eq 1 ]] && mod_net
  [[ $DO_ROUTE -eq 1 ]] && mod_route
  [[ $DO_MEDIA -eq 1 ]] && mod_media
  [[ $DO_MAIL  -eq 1 ]] && mod_mail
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
