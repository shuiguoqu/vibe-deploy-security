#!/bin/bash
# vibe-deploy-security: scan.sh
# 运行在目标服务器上，快速扫描最常见的安全漏洞
# 用法: bash scan.sh [--fix]  （加 --fix 自动修复低风险项）

set -euo pipefail

RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

FIX_MODE=false
[[ "${1:-}" == "--fix" ]] && FIX_MODE=true

CRITICAL=0
WARN=0
PASS=0

crit()  { echo -e "${RED}[CRITICAL]${NC} $1"; ((CRITICAL++)); }
warn()  { echo -e "${YELLOW}[ WARN   ]${NC} $1"; ((WARN++)); }
pass()  { echo -e "${GREEN}[  OK    ]${NC} $1"; ((PASS++)); }
info()  { echo -e "${BLUE}[ INFO   ]${NC} $1"; }
header(){ echo -e "\n${BOLD}=== $1 ===${NC}"; }

echo -e "${BOLD}"
echo "╔══════════════════════════════════════════════╗"
echo "║     vibe-deploy-security  快速安全扫描       ║"
echo "╚══════════════════════════════════════════════╝"
echo -e "${NC}"
echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
echo "主机: $(hostname) / $(curl -s4 --max-time 3 ifconfig.me 2>/dev/null || echo '无法获取公网IP')"

# ─────────────────────────────────────────────────────────────────
header "1. 数据库端口暴露检测"
# ─────────────────────────────────────────────────────────────────

for PORT in 5432 3306 6379 27017 5984; do
  DB_NAME=""
  case $PORT in
    5432) DB_NAME="PostgreSQL" ;;
    3306) DB_NAME="MySQL" ;;
    6379) DB_NAME="Redis" ;;
    27017) DB_NAME="MongoDB" ;;
    5984) DB_NAME="CouchDB" ;;
  esac

  # 检查是否绑定到 0.0.0.0
  if ss -tlnp 2>/dev/null | grep -qE "0\.0\.0\.0:${PORT}\b"; then
    crit "${DB_NAME} 端口 ${PORT} 绑定到 0.0.0.0 — 公网可访问！"
    info "  修复: 在 docker run 参数里改为 -p 127.0.0.1:${PORT}:${PORT}"
  elif ss -tlnp 2>/dev/null | grep -qE ":${PORT}\b"; then
    pass "${DB_NAME} 端口 ${PORT} 已绑定 127.0.0.1（内网安全）"
  fi
done

# ─────────────────────────────────────────────────────────────────
header "2. 防火墙规则检测"
# ─────────────────────────────────────────────────────────────────

if command -v ufw &>/dev/null; then
  UFW_STATUS=$(ufw status 2>/dev/null)
  if echo "$UFW_STATUS" | grep -q "Status: active"; then
    pass "UFW 已启用"

    for PORT in 5432 3306 6379 27017; do
      if echo "$UFW_STATUS" | grep -qE "${PORT}.*DENY"; then
        pass "UFW DENY ${PORT}"
      else
        warn "UFW 未明确拒绝端口 ${PORT}"
        info "  修复: ufw deny ${PORT}"
        if $FIX_MODE; then
          ufw deny "$PORT" && info "  已自动修复: ufw deny ${PORT}"
        fi
      fi
    done

    # SSH 端口检查
    SSH_PORT=$(grep "^Port " /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' || echo "22")
    if [ "$SSH_PORT" = "22" ]; then
      warn "SSH 仍在默认端口 22，容易被扫描"
    else
      pass "SSH 端口已改为非标准端口: ${SSH_PORT}"
      if echo "$UFW_STATUS" | grep -qE "${SSH_PORT}.*ALLOW"; then
        pass "UFW 已放行 SSH 端口 ${SSH_PORT}"
      else
        crit "UFW 没有放行 SSH 端口 ${SSH_PORT} — 改端口后可能锁死服务器！"
        info "  修复: ufw allow ${SSH_PORT}/tcp"
      fi
    fi
  else
    warn "UFW 未启用（或未安装）"
    info "  修复: ufw --force enable && ufw allow 你的SSH端口/tcp"
  fi
else
  # 检查 iptables
  if iptables -L INPUT -n 2>/dev/null | grep -qE "DROP|REJECT"; then
    info "检测到 iptables 规则（非 UFW）— 请手工验证数据库端口是否封锁"
  else
    warn "未检测到有效防火墙规则"
  fi
fi

# ─────────────────────────────────────────────────────────────────
header "3. Docker 容器安全检测"
# ─────────────────────────────────────────────────────────────────

if command -v docker &>/dev/null && docker ps &>/dev/null; then
  CONTAINERS=$(docker ps --format '{{.Names}}' 2>/dev/null)
  if [ -z "$CONTAINERS" ]; then
    info "当前没有运行中的容器"
  fi

  while IFS= read -r CNAME; do
    [ -z "$CNAME" ] && continue

    # 检查是否为面向用户的容器（frontend / web / nginx / app）
    if echo "$CNAME" | grep -qiE 'frontend|web|nginx|app|node'; then
      READ_ONLY=$(docker inspect "$CNAME" --format='{{.HostConfig.ReadonlyRootfs}}' 2>/dev/null || echo "false")
      TMPFS=$(docker inspect "$CNAME" --format='{{range $k,$v := .HostConfig.Tmpfs}}{{$k}} {{end}}' 2>/dev/null || echo "")
      NOEXEC_OK=false
      echo "$TMPFS" | grep -q '/tmp' && echo "$TMPFS" | grep -q 'noexec' && NOEXEC_OK=true

      if [ "$READ_ONLY" = "true" ] && $NOEXEC_OK; then
        pass "${CNAME}: 已启用 --read-only + /tmp noexec"
      elif [ "$READ_ONLY" = "true" ]; then
        warn "${CNAME}: 有 --read-only 但 /tmp 未设 noexec"
        info "  修复: 添加 --tmpfs /tmp:rw,noexec,nosuid"
      else
        warn "${CNAME}: 未启用 --read-only，攻击者可在容器内写入并执行文件"
        info "  修复: 添加 --read-only --tmpfs /tmp:rw,noexec,nosuid"
      fi
    fi

    # 检查数据库容器端口
    if echo "$CNAME" | grep -qiE 'postgres|mysql|redis|mongo'; then
      PORTS=$(docker port "$CNAME" 2>/dev/null || echo "")
      if echo "$PORTS" | grep -qE '^[0-9]+.*->.*0\.0\.0\.0'; then
        # docker port 输出格式是 5432/tcp -> 0.0.0.0:5432
        crit "${CNAME}: 数据库端口绑定到 0.0.0.0"
        info "  修复: 在启动命令中改为 -p 127.0.0.1:PORT:PORT"
      fi
    fi
  done <<< "$CONTAINERS"
else
  info "Docker 未运行或未安装，跳过容器检测"
fi

# ─────────────────────────────────────────────────────────────────
header "4. 默认密码检测"
# ─────────────────────────────────────────────────────────────────

WEAK_PASSWORDS="postgres root 123456 admin password test 12345 qwerty"
SEARCH_FILES=$(find /root /home -maxdepth 4 -name "*.env" -o -name "docker-compose.yml" -o -name "*.sh" 2>/dev/null | head -20)

for FILE in $SEARCH_FILES; do
  [ -f "$FILE" ] || continue
  for WEAK in $WEAK_PASSWORDS; do
    if grep -qiE "PASSWORD[=:]\s*['\"]?${WEAK}['\"]?" "$FILE" 2>/dev/null; then
      crit "在 ${FILE} 中发现弱密码: PASSWORD=***${WEAK}***"
      info "  修复: 替换为强密码 → openssl rand -base64 16"
    fi
  done
done

# ─────────────────────────────────────────────────────────────────
header "5. 矿机/异常进程检测"
# ─────────────────────────────────────────────────────────────────

# 检查已知矿机文件路径
for MINER_PATH in /tmp/mysql /tmp/x86 /tmp/i386 /tmp/.d /tmp/.ffaaxx /dev/lib/softirq /dev/lib/ggjmamho; do
  if [ -f "$MINER_PATH" ]; then
    crit "发现已知矿机文件: ${MINER_PATH}"
    info "  检查: ls -la ${MINER_PATH} && lsof ${MINER_PATH}"
  fi
done

# 检查进程名中的矿机特征（排除真实内核线程 [ksoftirqd]）
MINER_PROCS=$(ps aux 2>/dev/null | grep -E '45\.125\.66\.|45\.94\.31\.|xmrig|randomx|monero' | grep -v grep || true)
if [ -n "$MINER_PROCS" ]; then
  crit "发现可疑矿机进程:"
  echo "$MINER_PROCS" | while read -r LINE; do info "  $LINE"; done
fi

# 检查 /dev/lib 是否有可执行文件（不正常）
if ls /dev/lib/ 2>/dev/null | grep -qvE '^$'; then
  warn "/dev/lib/ 目录存在文件（正常系统不应有此目录）:"
  ls -la /dev/lib/ 2>/dev/null | while read -r LINE; do info "  $LINE"; done
fi

# 检查被删除但仍在运行的可执行文件（持久化隐藏手法）
DELETED_EXECS=$(lsof 2>/dev/null | grep -E 'deleted' | grep -vE 'log|\.so|pipe|socket|anon_inode|inotify' | head -10 || true)
if [ -n "$DELETED_EXECS" ]; then
  warn "发现已删除但仍在运行的进程（可能是隐藏恶意程序）:"
  echo "$DELETED_EXECS" | while read -r LINE; do info "  $LINE"; done
  info "  参考命令: lsof | grep deleted | grep -v '\.so'"
fi

# 检查 CPU 负载
LOAD=$(awk '{print $1}' /proc/loadavg)
CPU_COUNT=$(nproc)
LOAD_THRESHOLD=$(echo "$CPU_COUNT * 2" | bc 2>/dev/null || echo "4")
if awk "BEGIN {exit !($LOAD > $LOAD_THRESHOLD)}"; then
  warn "CPU 负载偏高: load=${LOAD}, CPU核数=${CPU_COUNT}"
  info "  检查: ps aux --sort=-%cpu | head -10"
else
  pass "CPU 负载正常: load=${LOAD}, CPU核数=${CPU_COUNT}"
fi

# ─────────────────────────────────────────────────────────────────
header "6. SSH 配置检测"
# ─────────────────────────────────────────────────────────────────

if [ -f /etc/ssh/sshd_config ]; then
  PASSWD_AUTH=$(grep -E '^PasswordAuthentication' /etc/ssh/sshd_config | awk '{print $2}' || echo "yes")
  if [ "$PASSWD_AUTH" = "no" ]; then
    pass "SSH 密码登录已禁用（密钥登录）"
  else
    warn "SSH 仍允许密码登录（暴力破解风险）"
    info "  修复前提: 先确保密钥登录可用，再禁用密码"
  fi

  ROOT_LOGIN=$(grep -E '^PermitRootLogin' /etc/ssh/sshd_config | awk '{print $2}' || echo "yes")
  if [ "$ROOT_LOGIN" = "no" ] || [ "$ROOT_LOGIN" = "prohibit-password" ]; then
    pass "Root 登录: ${ROOT_LOGIN}"
  else
    warn "允许 root 密码登录（建议改为 prohibit-password）"
  fi
fi

# ─────────────────────────────────────────────────────────────────
header "7. Watchdog / 自动化脚本检测"
# ─────────────────────────────────────────────────────────────────

WATCHDOG_FILES=$(find /root /home -name "*watchdog*" -o -name "*monitor*" -o -name "*restart*" 2>/dev/null | grep '\.sh$' | head -5)
for WF in $WATCHDOG_FILES; do
  [ -f "$WF" ] || continue
  info "检查 watchdog 脚本: ${WF}"

  # 检查面向外网的容器是否包含安全参数
  if grep -q 'frontend\|web\|app' "$WF"; then
    if grep -A20 'frontend\|web\|app' "$WF" | grep -q 'noexec'; then
      pass "  ${WF}: frontend 容器包含 noexec 参数"
    else
      crit "  ${WF}: frontend 容器缺少 --tmpfs /tmp:rw,noexec,nosuid"
      info "  这会导致：服务重启后安全参数消失，矿机死灰复燃"
    fi

    if grep -A20 'frontend\|web\|app' "$WF" | grep -q 'read.only'; then
      pass "  ${WF}: frontend 容器包含 --read-only"
    else
      warn "  ${WF}: frontend 容器缺少 --read-only"
    fi
  fi

  # 检查数据库端口绑定
  if grep -qE '\-p [0-9]+:5432|\-p [0-9]+:3306' "$WF"; then
    if grep -qE '\-p 127\.0\.0\.1:[0-9]+:5432|\-p 127\.0\.0\.1:[0-9]+:3306' "$WF"; then
      pass "  ${WF}: 数据库端口绑定到 127.0.0.1"
    else
      crit "  ${WF}: 数据库端口未绑定到 127.0.0.1"
    fi
  fi
done

# ─────────────────────────────────────────────────────────────────
header "扫描结果汇总"
# ─────────────────────────────────────────────────────────────────

echo ""
echo -e "  ${RED}严重问题: ${CRITICAL}${NC}   ${YELLOW}警告: ${WARN}${NC}   ${GREEN}通过: ${PASS}${NC}"
echo ""

if [ "$CRITICAL" -gt 0 ]; then
  echo -e "${RED}${BOLD}⚠ 发现严重安全风险，请在部署前修复！${NC}"
  echo "  把上面的输出发给 Claude，说「帮我修复这些安全问题」"
elif [ "$WARN" -gt 0 ]; then
  echo -e "${YELLOW}${BOLD}▲ 有改进空间，建议上线后24小时内处理${NC}"
else
  echo -e "${GREEN}${BOLD}✓ 基础安全检查通过，可以部署${NC}"
fi

echo ""
echo "完整部署前清单: checklist/pre-deploy.md"
echo "持续监控脚本:   alerts/monitor.sh"
echo "真实攻击案例:   stories/real-attacks.md"
