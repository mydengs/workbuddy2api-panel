#!/usr/bin/env bash
# workbuddy2api-panel 一键部署脚本（Docker）
#
#   curl -fsSL https://raw.githubusercontent.com/mydengs/workbuddy2api-panel/main/install.sh | bash
#
# 或先下载再跑（可传参数）：
#   ./install.sh -d /opt/workbuddy2api -p 7863 -k <自定义api_key>
#
# 做的事：拉镜像 → 生成 config.json → 修正挂载目录属主 → 起容器 → 等就绪 → 打印访问信息
set -euo pipefail

IMAGE="${WB_IMAGE:-ghcr.io/mydengs/workbuddy2api-panel:latest}"
DIR="${WB_DIR:-/opt/workbuddy2api}"
PORT="${WB_PORT:-7863}"
NAME="${WB_NAME:-wb2api-panel}"
KEY="${WB_API_KEY:-}"

usage() {
  cat <<'EOF'
用法: install.sh [选项]

  -d, --dir DIR        数据目录（默认 /opt/workbuddy2api）
  -p, --port PORT      宿主机端口（默认 7863）
  -k, --api-key KEY    指定 api_key（默认随机生成）
  -i, --image IMAGE    镜像（默认 ghcr.io/mydengs/workbuddy2api-panel:latest）
  -n, --name NAME      容器名（默认 wb2api-panel）
  -h, --help           显示帮助

环境变量同名可覆盖：WB_DIR / WB_PORT / WB_API_KEY / WB_IMAGE / WB_NAME
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -d|--dir) DIR="$2"; shift 2 ;;
    -p|--port) PORT="$2"; shift 2 ;;
    -k|--api-key) KEY="$2"; shift 2 ;;
    -i|--image) IMAGE="$2"; shift 2 ;;
    -n|--name) NAME="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1"; usage; exit 1 ;;
  esac
done

command -v docker >/dev/null 2>&1 || { echo "[错误] 未找到 docker，请先安装 Docker"; exit 1; }
docker info >/dev/null 2>&1 || { echo "[错误] docker 未运行或当前用户无权限（试试 sudo）"; exit 1; }

if [ -z "$KEY" ]; then
  KEY="wb_$(head -c 20 /dev/urandom | od -An -tx1 | tr -d ' \n')"
fi

echo "[1/5] 拉取镜像: $IMAGE"
docker pull "$IMAGE" >/dev/null

echo "[2/5] 准备数据目录: $DIR"
mkdir -p "$DIR/auths" "$DIR/data"

if [ -f "$DIR/config.json" ]; then
  echo "      config.json 已存在，保留原配置（如需重置请先备份并删除）"
else
  # 以镜像内置配置为基底：它已带 balance_refresh_enabled=true 等推荐默认值
  docker run --rm --entrypoint sh "$IMAGE" -c 'cat /app/config.json' > "$DIR/config.json"
  sed -i "s/\"api_key\"[[:space:]]*:[[:space:]]*\"[^\"]*\"/\"api_key\": \"$KEY\"/" "$DIR/config.json"
  # 余额后台刷新必须开：否则 credits 恒为 0，被 pool.credit_floor 挡住 → 全部 503
  sed -i 's/"balance_refresh_enabled"[[:space:]]*:[[:space:]]*false/"balance_refresh_enabled": true/' "$DIR/config.json"
  chmod 644 "$DIR/config.json"
fi

echo "[3/5] 修正挂载目录属主（容器内以 uid 10001 运行）"
chown -R 10001:10001 "$DIR/auths" "$DIR/data" 2>/dev/null || \
  echo "     [警告] chown 失败（非 root？），登录后若报 auths/*.json.tmp permission denied，请手动 chown -R 10001:10001 $DIR"

echo "[4/5] 启动容器: $NAME"
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --restart unless-stopped \
  -p "${PORT}:7863" -e TZ=Asia/Shanghai \
  -v "$DIR/config.json:/app/config.json" \
  -v "$DIR/auths:/app/auths" \
  -v "$DIR/data:/app/data" \
  "$IMAGE" >/dev/null

echo "[5/5] 等待服务就绪"
READY=0
HEALTH_CODE="000"
for _ in $(seq 1 30); do
  # 注意：无账号时 /healthz 返回 503（服务正常但池子为空），所以只判「有没有 HTTP 响应」，
  # 不能用 curl -f（-f 会把 503 当失败，导致刚装好的实例永远判不就绪）。
  HEALTH_CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${PORT}/healthz" 2>/dev/null || echo 000)
  if [ "$HEALTH_CODE" != "000" ]; then READY=1; break; fi
  sleep 1
done

ACTUAL_KEY=$(sed -n 's/.*"api_key"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$DIR/config.json" | head -1)
IP=$(curl -fsS --max-time 5 https://api.ipify.org 2>/dev/null || echo "<服务器公网IP>")

{
  echo "WorkBuddy2API 部署信息"
  echo "时间: $(date '+%F %T %Z')"
  echo
  echo "面板:      http://${IP}:${PORT}/panel/"
  echo "API Base:  http://${IP}:${PORT}/v1"
  echo "API Key:   ${ACTUAL_KEY}"
  echo
  echo "目录:      ${DIR}"
  echo "容器:      ${NAME}   (${PORT} -> 7863)"
  echo "镜像:      ${IMAGE}"
  echo
  echo "常用命令:"
  echo "  日志  docker logs -f --tail 100 ${NAME}"
  echo "  重启  docker restart ${NAME}"
  echo "  停止  docker stop ${NAME}"
  echo "  升级  docker pull ${IMAGE} && docker rm -f ${NAME} && 重跑本脚本"
  echo
  echo "备份（含账号凭证，注意保管）:"
  echo "  tar czf ${DIR}-backup-\$(date +%F).tar.gz -C $(dirname "$DIR") $(basename "$DIR")/data $(basename "$DIR")/auths $(basename "$DIR")/config.json"
  if [ "$READY" -eq 1 ]; then
    echo
    echo "健康检查: 服务已响应（HTTP ${HEALTH_CODE}）"
    if [ "$HEALTH_CODE" = "503" ]; then
      echo "          503 = 服务正常但账号池为空，打开面板「添加账号」登录后即变为 200"
    fi
  else
    echo
    echo "健康检查: 30 秒内无响应，请执行 docker logs --tail 50 ${NAME} 查看"
  fi
} | tee "$DIR/安装信息.txt"
