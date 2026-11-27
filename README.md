# dns-docker

基于 Docker 的双层 DNS 架构：**AdGuardHome（前端过滤） + OxiDNS（后级分流）**，host 网络部署。

```
客户端 ──> AdGuardHome (:53)  ──> OxiDNS (:6553) ──┬─> 国内上游 (阿里/腾讯 UDP)
          [广告过滤/白名单/      [geo 分流/          └─> 国外 DoH (经 SOCKS5 代理)
           rewrites/客户端规则]   防污染回退/缓存]
```

## 为什么分两层

- **AdGuardHome** 负责客户端级过滤：订阅规则、自定义白名单、按来源 IP 的差异化规则、`rewrite`、查询日志与统计面板。
- **OxiDNS** 只做分流：国内域名走国内 UDP DNS，国外域名走加密 DoH（可挂 SOCKS5 穿透），并用 `geoip` 做污染回退判断；纯分流版内存占用极低（~30MB）。
- 各司其职、资源精简，广告过滤不占用分流层的内存。

## 目录结构

```
.
├── docker-compose.yaml                  # 两容器编排（host 网络）
├── update_docker.sh                     # 智能镜像更新（带 6h 冷却跳过）
├── clean-logs.sh                        # /var/log 日志清理工具
├── .env.example                         # OxiDNS API 凭据模板
├── oxidns/config/config.yaml.example    # OxiDNS 分流配置模板
└── adguardhome/confdir/AdGuardHome.yaml.example  # AGH 配置模板
```

## 快速开始

1. 复制模板为正式配置：
   ```bash
   cp .env.example oxidns/.env
   cp oxidns/config/config.yaml.example oxidns/config/config.yaml
   # AdGuardHome 建议先跑一次安装向导生成带 bcrypt 密码的配置，
   # 再把 AdGuardHome.yaml.example 里 dns 段的关键项合并进去
   ```
2. 编辑 `oxidns/.env` 设置管理账号密码；编辑 `oxidns/config/config.yaml`：
   - 把 `socks5: "127.0.0.1:7890"` 改成你的本机代理地址（没有代理就删掉该行）
   - 按需调整网关、上游 DNS
3. 启动：`docker compose up -d`
4. 把客户端 DNS 指向本机 `:53`；AGH 上游保持 `127.0.0.1:6553` 即可。

## 端口

| 端口 | 服务 |
|---|---|
| 53 (UDP/TCP) | AdGuardHome DNS 入口 |
| 3444 | AdGuardHome Web 管理 |
| 6553 (UDP/TCP) | OxiDNS 分流（仅 AGH 上游用）|
| 9199 | OxiDNS API / WebUI |

## 维护

- 更新镜像：`./update_docker.sh`（默认检查全部，6 小时内已确认最新会自动跳过）；强制检查加 `-f`；单服务可传 `adguardhome` 或 `oxidns`。
- 清理系统日志：`./clean-logs.sh`（dry-run），`./clean-logs.sh --apply 14`（实际清理，保留 14 天）。

## 隐私说明

本仓库仅含配置模板与脚本，**不含任何运行时数据**（查询日志、SQLite、规则库、密码）。请勿提交 `.env`、`config.yaml` 正式文件、`workdir/data/`、`oxidns/data/`——`.gitignore` 已默认排除。

## 依赖

- OxiDNS 镜像：`svenshi/oxidns`（建议 v1.7.1+，含 geosite/geoip/api/query_recorder 插件）
- AdGuardHome 镜像：`adguard/adguardhome:latest`
