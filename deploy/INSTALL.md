# 安装与运维手册

适用于本 fork（`mydengs/workbuddy2api-panel`，基于上游 `linguo2625469/workbuddy2api-panel`）。

本 fork 相对上游的**唯一功能性改动**：国际版（global）登录链接对齐官方 `platform=workbuddy-ai` 形态，
详见文末[本 fork 的改动](#本-fork-的改动)。其余功能与上游一致。

---

## 1. 前置条件

- Docker（20.10+）与可用的 docker 权限；或直接跑单文件二进制
- 一个或多个已注册的 CodeBuddy 账号
- 开放一个端口（默认 7863），生产建议置于 HTTPS 反代之后

---

## 2. 一键安装（推荐）

```bash
curl -fsSL https://raw.githubusercontent.com/mydengs/workbuddy2api-panel/main/install.sh | bash
```

或先下载再带参数执行：

```bash
curl -fsSLO https://raw.githubusercontent.com/mydengs/workbuddy2api-panel/main/install.sh
chmod +x install.sh
./install.sh -d /opt/workbuddy2api -p 7863 -k '你的api_key'
```

脚本会：拉镜像 → 以镜像内置配置为基底生成 `config.json`（已带 `balance_refresh_enabled=true`）
→ 修正 `auths/`、`data/` 属主为 10001 → 起容器 → 等 `/healthz` 就绪 → 打印面板地址与 api_key，
并写入 `<数据目录>/安装信息.txt`。

参数：

| 参数 | 说明 | 默认 |
|---|---|---|
| `-d, --dir` | 数据目录 | `/opt/workbuddy2api` |
| `-p, --port` | 宿主机端口 | `7863` |
| `-k, --api-key` | 指定密钥 | 随机生成 |
| `-i, --image` | 镜像 | `ghcr.io/mydengs/workbuddy2api-panel:latest` |
| `-n, --name` | 容器名 | `wb2api-panel` |

---

## 3. 手动安装

### 3.1 镜像（免克隆免构建）

```bash
mkdir -p /opt/workbuddy2api/{auths,data}
cd /opt/workbuddy2api

# 以镜像内置配置为基底（含 balance_refresh_enabled=true 等推荐默认）
docker run --rm --entrypoint sh ghcr.io/mydengs/workbuddy2api-panel:latest \
  -c 'cat /app/config.json' > config.json
# 改 api_key（不改则沿用 test_key，任何人都能调用你的网关）
sed -i 's/"api_key": *"[^"]*"/"api_key": "换成你的强随机串"/' config.json
chmod 644 config.json
chown -R 10001:10001 auths data

docker run -d --name wb2api-panel --restart unless-stopped \
  -p 7863:7863 -e TZ=Asia/Shanghai \
  -v /opt/workbuddy2api/config.json:/app/config.json \
  -v /opt/workbuddy2api/auths:/app/auths \
  -v /opt/workbuddy2api/data:/app/data \
  ghcr.io/mydengs/workbuddy2api-panel:latest

curl -s http://127.0.0.1:7863/healthz
```

### 3.2 Docker Compose（源码构建）

```bash
git clone https://github.com/mydengs/workbuddy2api-panel.git
cd workbuddy2api-panel
cp config.example.json config.json
docker compose up -d --build
```

### 3.3 单文件二进制

从 Releases 取 `wb2api`（或 `go build ./cmd/server`），直接运行；首启会自动生成
`config.json`（含随机 api_key，日志打印一次）。

---

## 4. 首次使用

1. 打开 `http://<IP>:7863/panel/`
2. 顶部输入框填 `config.json` 里的 `api_key` → 点「进入」
3. 「添加账号」→ 选**国际版**（global）→ 复制登录链接，在浏览器打开并登录
4. 面板会每 3 秒轮询一次，登录完成后自动落盘 `auths/workbuddy-<uid>.json` 并热加载进池（免重启）
5. 下游客户端：`Base URL = http://<IP>:7863/v1`，`Authorization: Bearer <api_key>`

> 面板与 `/v1` 用的是**同一把** api_key，没有独立的登录密码。

---

## 5. 关键配置项

改 `config.json` 后重启容器生效（面板「配置」页保存则热生效）。

| 配置 | 默认 | 说明 |
|---|---|---|
| `api_key` | 空 | 网关鉴权，空 = 不鉴权（公网务必设置） |
| `schedule.balance_refresh_enabled` | `true` | **必须为 true**，否则 credits 恒 0 → 付费模型全部 503 |
| `schedule.balance_refresh_minutes` | `5` | 余额刷新间隔 |
| `pool.credit_floor` | `100` | 积分低于此值的账号不参与付费模型选号 |
| `schedule.checkin_enabled` 等 | `true` | 签到 / 旅行 / 活跃 / 保活 / 夜猫子，各自独立开关 |
| `prompt.mode` | `passthrough` | `custom`/`append` 会用网关自有提示词替换 system |
| `session_sticky.enabled` | `true` | 同一会话绑定同一账号，多轮不跳号 |
| `pool.max_in_flight` | `3` | 单账号并发上限 |

**同一批账号只让一个实例跑定时任务**：两个实例（例如 manager + panel）同时开签到/旅行，
会重复签到并互相触发冷却。

---

## 6. 排障

| 现象 | 原因 | 处理 |
|---|---|---|
| `503 no_healthy_account`，但 `/healthz` 显示 healthy | credits=0 被 `credit_floor` 挡住，且余额刷新未开 | 开 `schedule.balance_refresh_enabled`；`docker logs \| grep "credit floor"` 确认 |
| 登录成功但 `auths/` 没有新文件 | 落盘发生在面板轮询 `login/poll` 成功那一次；只打开登录链接、没开面板页就不会落盘 | 手动补一次：`curl -H "Authorization: Bearer <key>" "http://127.0.0.1:7863/panel/api/login/poll?state=<state>"` |
| `auths/*.json.tmp permission denied` | 挂载目录属主不是容器内 uid 10001 | `chown -R 10001:10001 auths data`，或 compose 里设 `user: "$(id -u):$(id -g)"` |
| 签到返回 `code 10001 签到活动未开启或已过期` | CN 签到端点对 global 账号的固定返回 | 无害，忽略 |
| `/healthz` 报 healthy 但模型不可用 | healthz 只统计账号池，不校验积分/模型锁 | 看 `/status` 的 credits 与 `cooling`，或面板「模型锁池」页 |
| 面板打不开 | 端口未放行 / 容器反复重启 | `docker ps -a`、`docker logs --tail 50 wb2api-panel` |

---

## 7. 升级、备份、迁移

```bash
# 升级
docker pull ghcr.io/mydengs/workbuddy2api-panel:latest
docker rm -f wb2api-panel && 重跑 install.sh（config/auths/data 都在宿主机目录，不受影响）

# 备份（含明文账号凭证，务必妥善保管）
tar czf wb2api-backup-$(date +%F).tar.gz -C /opt workbuddy2api/{config.json,auths,data}

# 迁移到新服务器：拷上面这个包 + 重跑 install.sh，不要重复登录
```

---

## 本 fork 的改动

### 国际版登录链接对齐官方形态

腾讯 2026-12 改版后，官方桌面/Web 端登录页为：

```
https://www.workbuddy.ai/login/?platform=workbuddy-ai&state=<state>&version=<ver>
```

上游面板固定用 `?platform=CLI` 申请 state，返回的 authUrl 也带 CLI，登录页因此走
CLI 设备授权 UI，与官方客户端指纹不一致。

实测上游 `/v2/plugin/auth/state` **只透传 platform、不校验取值**
（`CLI` / `workbuddy-ai` / `web` 均返回 `code=0` 且 authUrl 原样回填），
token 端点只认 state，故改 platform 不影响授权有效性。

改动（`internal/panel/login.go`）：

1. global 域 `?platform=CLI` → `?platform=workbuddy-ai`
2. authUrl 补 `version=5.12.4`（服务端不回填，需网关侧补齐）
3. `/login?` → `/login/?`，直接给出最终形态，省掉一次 301

CN 域（`copilot.tencent.com`）保持 `platform=CLI` 不变。

验证：

```bash
# 1) 链接形态
curl -s -X POST -H "Authorization: Bearer <key>" -H 'Content-Type: application/json' \
  -d '{"realm":"global"}' http://127.0.0.1:7863/panel/api/login/start
# 期望: .../login/?platform=workbuddy-ai&state=...&version=5.12.4

# 2) state 有效性（未登录时应返回 login ing，而不是 unknown state）
curl -s -H "Authorization: Bearer <key>" \
  'http://127.0.0.1:7863/panel/api/login/poll?state=<state>'
```

腾讯再发新版时，更新 `internal/panel/login.go` 里的 `globalLoginVersion` 即可。
