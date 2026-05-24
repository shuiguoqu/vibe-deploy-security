#!/bin/bash
# vibe-deploy-security: monitor.sh
# 持续监控脚本，检测矿机/异常进程，通过飞书/Telegram/邮件报警
#
# 安装:
#   1. 复制到服务器: scp alerts/monitor.sh root@你的服务器:/root/security_monitor.sh
#   2. 配置下方的报警渠道
#   3. 加入 crontab: crontab -e
#      */5 * * * * /root/security_monitor.sh
#
# 报警渠道选择（填写一个或多个）:
#   - 飞书 Webhook: FEISHU_WEBHOOK=https://open.feishu.cn/open-apis/bot/v2/hook/xxx
#   - Telegram: TELEGRAM_TOKEN + TELEGRAM_CHAT_ID
#   - 邮件: 需要安装 mailutils，填写 ALERT_EMAIL

# ─── 配置区（修改这里）─────────────────────────────────────────────
FEISHU_WEBHOOK=""          # 飞书机器人 Webhook URL
TELEGRAM_TOKEN=""          # Telegram Bot Token
TELEGRAM_CHAT_ID=""        # Telegram Chat ID
ALERT_EMAIL=""             # 邮件地址（需要服务器已配置 mail）
OPENCLAW_CHANNEL="feishu"  # 如果使用 openclaw: feishu / empty 禁用

# 阈值配置
LOAD_THRESHOLD=10          # CPU 负载报警阈值（超过核数×2 才报警）
EXPECTED_CONTAINERS=3      # 期望运行的容器数量（根据你的项目调整）
CHECK_INTERVAL_SECS=300    # 发送飞书通知的最小间隔（秒），避免刷屏

# 状态文件
STATE_DIR="/tmp/vibe-security-monitor"
mkdir -p "$STATE_DIR"
LAST_ALERT_FILE="$STATE_DIR/last_alert_time"
ALERT_LOG="/var/log/vibe_security_monitor.log"
# ─── 配置区结束 ────────────────────────────────────────────────────

log()   { echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$ALERT_LOG"; }
stamp() { date '+%Y-%m-%d %H:%M:%S'; }

# 判断是否可以发送通知（防止同一问题刷屏）
can_alert() {
  local KEY="$1"
  local KEY_FILE="$STATE_DIR/last_${KEY}"
  local NOW
  NOW=$(date +%s)

  if [ -f "$KEY_FILE" ]; then
    local LAST
    LAST=$(cat "$KEY_FILE")
    if [ $((NOW - LAST)) -lt $CHECK_INTERVAL_SECS ]; then
      return 1  # 太频繁，跳过
    fi
  fi
  echo "$NOW" > "$KEY_FILE"
  return 0
}

# 发送报警
send_alert() {
  local TITLE="$1"
  local BODY="$2"
  local LEVEL="${3:-WARNING}"  # INFO / WARNING / CRITICAL
  local EMOJI="⚠️"
  [ "$LEVEL" = "CRITICAL" ] && EMOJI="🚨"
  [ "$LEVEL" = "INFO" ]     && EMOJI="ℹ️"

  local MSG="${EMOJI} ${TITLE}\n\n${BODY}\n\n主机: $(hostname)\n时间: $(stamp)"
  log "ALERT [${LEVEL}]: ${TITLE}"

  # 飞书
  if [ -n "$FEISHU_WEBHOOK" ]; then
    curl -s -X POST "$FEISHU_WEBHOOK" \
      -H "Content-Type: application/json" \
      -d "{\"msg_type\":\"text\",\"content\":{\"text\":\"$(echo -e "$MSG" | sed 's/"/\\"/g')\"}}" \
      >/dev/null 2>&1 || true
  fi

  # Telegram
  if [ -n "$TELEGRAM_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ]; then
    curl -s "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" \
      -d "chat_id=${TELEGRAM_CHAT_ID}" \
      -d "text=$(echo -e "$MSG")" \
      >/dev/null 2>&1 || true
  fi

  # openclaw (如果已安装)
  if [ -n "$OPENCLAW_CHANNEL" ] && command -v openclaw &>/dev/null; then
    openclaw agent --deliver --channel "$OPENCLAW_CHANNEL" --agent main \
      -m "$(echo -e "$MSG")" >/dev/null 2>&1 || true
  fi

  # 邮件
  if [ -n "$ALERT_EMAIL" ] && command -v mail &>/dev/null; then
    echo -e "$MSG" | mail -s "[vibe-security] ${TITLE}" "$ALERT_EMAIL" 2>/dev/null || true
  fi
}

# ─────────────────────────────────────────────────────────────────
# 检测 1: 矿机文件
# ─────────────────────────────────────────────────────────────────
for MINER_PATH in /tmp/mysql /tmp/x86 /tmp/i386 /tmp/.d /tmp/.ffaaxx /dev/lib/softirq /dev/lib/ggjmamho; do
  if [ -f "$MINER_PATH" ]; then
    if can_alert "miner_file_$(echo $MINER_PATH | tr '/' '_')"; then
      send_alert "🔴 发现矿机文件" \
        "路径: ${MINER_PATH}\n大小: $(ls -lh ${MINER_PATH} | awk '{print $5}')\n\n立即处理:\npkill -9 -f ggjmamho\npkill -9 -f softirq\nrm -f ${MINER_PATH}" \
        "CRITICAL"
    fi
  fi
done

# ─────────────────────────────────────────────────────────────────
# 检测 2: 矿机进程（含已知矿池 IP）
# ─────────────────────────────────────────────────────────────────
MINER_PROC=$(ps aux 2>/dev/null | grep -E '45\.125\.66\.|45\.94\.31\.|xmrig|randomx' | grep -v grep | head -3 || true)
if [ -n "$MINER_PROC" ]; then
  if can_alert "miner_proc"; then
    send_alert "🔴 发现矿机进程" \
      "进程信息:\n${MINER_PROC}\n\n立即处理:\nps aux | grep -E 'xmrig|randomx|softirq' | awk '{print \$2}' | xargs kill -9" \
      "CRITICAL"
  fi
fi

# ─────────────────────────────────────────────────────────────────
# 检测 3: 隐藏进程（已删除文件仍在运行）
# ─────────────────────────────────────────────────────────────────
DELETED_EXECS=$(lsof 2>/dev/null | grep -E ' deleted' \
  | grep -vE '\.so\.|log|pipe|socket|anon_inode|inotify|memfd|tmp/|proc' \
  | grep -vE 'docker|containerd|node|python|ruby|php' \
  | head -5 || true)
if [ -n "$DELETED_EXECS" ]; then
  if can_alert "deleted_exec"; then
    send_alert "⚠️ 发现已删除但仍运行的可执行文件" \
      "这是常见的矿机隐藏手法（删除文件后进程仍在）:\n${DELETED_EXECS}\n\n排查: lsof | grep deleted" \
      "WARNING"
  fi
fi

# ─────────────────────────────────────────────────────────────────
# 检测 4: CPU 负载
# ─────────────────────────────────────────────────────────────────
LOAD=$(awk '{print $1}' /proc/loadavg)
CPU_COUNT=$(nproc 2>/dev/null || echo "2")
THRESHOLD_AUTO=$(echo "$CPU_COUNT * 3" | bc 2>/dev/null || echo "$LOAD_THRESHOLD")
# 取配置值和自动计算值中较大的一个
EFFECTIVE_THRESHOLD=$(( LOAD_THRESHOLD > THRESHOLD_AUTO ? LOAD_THRESHOLD : THRESHOLD_AUTO ))

if awk "BEGIN {exit !($LOAD > $EFFECTIVE_THRESHOLD)}"; then
  if can_alert "high_load"; then
    TOP_PROCS=$(ps aux --sort=-%cpu 2>/dev/null | head -6 | tail -5 | awk '{printf "%s %s %s%%\n", $1, $11, $3}')
    send_alert "⚠️ CPU 负载异常" \
      "当前 load: ${LOAD}（阈值: ${EFFECTIVE_THRESHOLD}，CPU核数: ${CPU_COUNT}）\n\n占用最高的进程:\n${TOP_PROCS}" \
      "WARNING"
  fi
fi

# ─────────────────────────────────────────────────────────────────
# 检测 5: 容器数量异常
# ─────────────────────────────────────────────────────────────────
if command -v docker &>/dev/null && docker ps &>/dev/null; then
  RUNNING=$(docker ps --format '{{.Names}}' 2>/dev/null | wc -l)
  if [ "$RUNNING" -lt "$EXPECTED_CONTAINERS" ]; then
    if can_alert "container_count"; then
      NAMES=$(docker ps --format '{{.Names}}' 2>/dev/null | tr '\n' ', ')
      ALL=$(docker ps -a --format '{{.Names}}\t{{.Status}}' 2>/dev/null | head -10)
      send_alert "⚠️ 容器数量不足" \
        "期望: ${EXPECTED_CONTAINERS} 个，实际运行: ${RUNNING} 个\n运行中: ${NAMES}\n\n全部容器:\n${ALL}\n\n恢复: bash /root/exam_watchdog.sh" \
        "WARNING"
    fi
  fi
fi

# ─────────────────────────────────────────────────────────────────
# 检测 6: /dev/lib 目录（正常系统不应存在）
# ─────────────────────────────────────────────────────────────────
if [ -d /dev/lib ] && [ "$(ls -A /dev/lib 2>/dev/null)" ]; then
  if can_alert "devlib"; then
    FILES=$(ls -la /dev/lib/ 2>/dev/null)
    send_alert "🔴 /dev/lib 目录存在可疑文件" \
      "正常 Linux 系统不存在 /dev/lib 目录，这是已知矿机存放位置:\n${FILES}\n\n清理: rm -rf /dev/lib" \
      "CRITICAL"
  fi
fi

# ─────────────────────────────────────────────────────────────────
# 检测 7: 数据库端口公网暴露（动态检查）
# ─────────────────────────────────────────────────────────────────
for PORT in 5432 3306 6379; do
  if ss -tlnp 2>/dev/null | grep -qE "0\.0\.0\.0:${PORT}\b"; then
    if can_alert "exposed_port_${PORT}"; then
      send_alert "🔴 数据库端口 ${PORT} 暴露公网" \
        "端口 ${PORT} 绑定到 0.0.0.0，外网可直接连接！\n\n紧急封锁: ufw deny ${PORT}\n根本修复: 在启动命令中改为 -p 127.0.0.1:${PORT}:${PORT}" \
        "CRITICAL"
    fi
  fi
done

log "监控完成 load=${LOAD} containers=${RUNNING:-N/A}"
