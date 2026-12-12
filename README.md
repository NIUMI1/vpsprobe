# vpsprobe

VPS / 机场节点 / 邮局体检脚本。纯 bash，核心功能零依赖。

## 快速开始

```bash
# 安装（多源自动回退）
bash <(curl -fsSL https://cdn.jsdelivr.net/gh/USER/REPO@main/install.sh)

# 直接跑，不安装
bash <(curl -fsSL https://cdn.jsdelivr.net/gh/USER/REPO@main/vpsprobe.sh)
```

## 用法

```bash
vpsprobe                       # 快速：系统/CPU/磁盘/延迟丢包/TCP延迟/IP/带宽
vpsprobe -a                    # 全量：+回程路由 +流媒体 +邮件端口 +黑名单
vpsprobe --no-net              # 跳过带宽测试（省流量）
vpsprobe --ping 30             # 延迟采样次数（默认 10）
vpsprobe --long                # 长时间丢包监测（60 采样，看晚高峰稳定性）
vpsprobe --mail                # 邮件端口 25/465/587 + PTR + 黑名单
vpsprobe --route               # 回程路由（NextTrace）
vpsprobe --media               # 流媒体/AI 解锁
vpsprobe --json out.json       # 输出 JSON，便于批量对比
vpsprobe --version
```

## 检测项

| 模块 | 内容 |
|---|---|
| 系统 | 发行版、内核、架构、虚拟化、CPU 型号/主频、内存、Swap、磁盘 |
| CPU | sysbench 单核/多核 events/s |
| 磁盘 | 顺序读写 1M、4K 随机读写（O_DIRECT） |
| 延迟 | ICMP min/avg/max/mdev（抖动）+ 丢包分级 |
| TCP | 三次握手耗时，绕开 ICMP 限速，更贴近真实代理体验 |
| 带宽 | curl 下载 Cloudflare / 阿里云 / 腾讯云镜像 |
| IP | ip-api 标记（代理/机房/移动）、ipinfo 类型、PTR 反解 |
| 纯净度 | Spamhaus / SpamCop / Barracuda / SORBS 四路 DNSBL |
| 邮局 | 25/587/465 出站连通性、本地监听、25 banner |
| 路由 | NextTrace 三网回程（可选） |
| 流媒体 | YouTube Premium 区域、Netflix、ChatGPT 区域（可选） |

输出同时写 `/root/vpsprobe-YYYYmmdd-HHMM.md`，Markdown 格式可直接贴。

## 说明

- **ping0.cc 有人机验证**（CF Turnstile + 阿里云滑块），脚本无法直接调用；纯净度用 DNSBL + ip-api + ipinfo 组合判定，结尾打印 ping0 链接供手动复核
- ICMP 不可达的目标不参与丢包统计，避免把「禁 ping」误判成「线路差」
- 入站 25 端口脚本无法自测，需从外部 telnet 或用 mxtoolbox 验证

## 适配平台

Debian / Ubuntu 优先（自动 apt 装 sysbench、iputils-ping）。CentOS / Alma 需手动装 `sysbench iputils jq`。

## 自定义

脚本顶部 `CONFIG 区` 集中了所有可调项：

```bash
PING_TARGETS=(...)   # 延迟测试目标
TCP_TARGETS=(...)    # TCP 握手目标
SPEED_TARGETS=(...)  # 测速文件 URL
DNSBL_ZONES=(...)    # 黑名单源
PING_COUNT=10        # 默认采样数
```

新增检测项：照 `mod_xxx()` 结构写一个函数，在 `main()` 里调用即可。

## License

MIT
