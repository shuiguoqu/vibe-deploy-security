#!/bin/bash
# vibe-deploy-security-skills: scan.sh
# 用法: bash scan.sh [--fix]

set -euo pipefail

RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

FIX_MODE=false
[[ "${1:-}" == "--fix" ]] && FIX_MODE=true

P0=0   # 不修不能上线
P1=0   # 上线当天修
PASS=0

# 输出函数
p0()   { echo -e "${RED}${BOLD}[P0]${NC} $1"; ((P0++)); }
p0_detail() { echo -e "     ${RED}$1${NC}"; }
p1()   { echo -e "${YELLOW}[P1]${NC} $1"; ((P1++)); }
p1_detail() { echo -e "     ${YELLOW}$1${NC}"; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; ((PASS++)); }
info() { echo -e "     ${BLUE}$1${NC}"; }
fix()  { echo -e "     ${CYAN}修复: $1${NC}"; }
header(){ echo -e "\n${BOLD}── $1 ──${NC}"; }

echo -e "${BOLD}"
echo "┌─────────────────────────────────────────────┐"
echo "│   vibe-deploy-security-skills  安全扫描     │"
echo "│   P0 = 不修不能上线  P1 = 上线当天修        │"
echo "└─────────────────────────────────────────────┘"
echo -e "${NC}"
echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
echo "主机: $(hostname) / $(curl -s4 --max-time 3 ifconfig.me 2>/dev/null || echo '无法获取公网IP')"
echo ""

# ── 1. 数据库端口 ──────────────────────────────────────────────────
header "数据库端口"

for PORT in 5432 3306 6379 27017 5984; do
  case $PORT in
    5432) DB="PostgreSQL" ;;
    3306) DB="MySQL/MariaDB" ;;
    6379) DB="Redis" ;;
    27017) DB="MongoDB" ;;
    5984) DB="CouchDB" ;;
  esac

  if ss -tlnp 2>/dev/null | grep -qE "0\.0\.0\.0:${PORT}\b"; then
    p0 "${DB} :${PORT} 绑定到 0.0.0.0 — 公网可访问"
    p0_detail "当前: -p ${PORT}:${PORT}"
    fix "改为: -p 127.0.0.1:${PORT}:${PORT}"
    info "风险: 自动扫描器通常在24小时内发现并攻击"
  elif ss -tlnp 2>/dev/null | grep -qE ":${PORT}\b"; then
    ok "${DB} :${PORT} 已绑定 127.0.0.1"
  fi
done

# ── 2. 防火墙 ──────────────────────────────────────────────────────
header "防火墙"

if command -v ufw &>/dev/null; then
  UFW_STATUS=$(ufw status 2>/dev/null)
  if echo "$UFW_STATUS" | grep -q "Status: active"; then
    ok "UFW 已启用"

    for PORT in 5432 3306 6379 27017; do
      if echo "$UFW_STATUS" | grep -qE "${PORT}.*DENY"; then
        ok "UFW DENY ${PORT}"
      else
        p1 "UFW 未明确拒绝端口 ${PORT}"
        info "注意: Docker 可绕过 UFW 直接写 iptables，双重防护更安全"
        fix "ufw deny ${PORT}"
        $FIX_MODE && { ufw deny "$PORT" && info "已自动修复"; }
      fi
    done

    SSH_PORT=$(grep "^Port " /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' || echo "22")
    if [ "$SSH_PORT" = "22" ]; then
      p1 "SSH 仍在默认端口 22，容易被自动扫描"
      fix "在 /etc/ssh/sshd_config 修改 Port，并 ufw allow 新端口/tcp"
    else
      ok "SSH 端口已改为非标准端口: ${SSH_PORT}"
      if ! echo "$UFW_STATUS" | grep -qE "${SSH_PORT}.*ALLOW"; then
        p0 "UFW 没有放行 SSH 端口 ${SSH_PORT} — 改端口后可能锁死服务器"
        fix "ufw allow ${SSH_PORT}/tcp"
      fi
    fi
  else
    p1 "UFW 未启用"
    fix "ufw --force enable && ufw allow 你的SSH端口/tcp"
  fi
else
  if iptables -L INPUT -n 2>/dev/null | grep -qE "DROP|REJECT"; then
    info "检测到 iptables 规则（非 UFW）— 请手工验证数据库端口是否封锁"
  else
    p1 "未检测到有效防火墙规则"
  fi
fi

# ── 3. Docker 容器安全 ─────────────────────────────────────────────
header "Docker 容器安全"

if command -v docker &>/dev/null && docker ps &>/dev/null; then
  CONTAINERS=$(docker ps --format '{{.Names}}' 2>/dev/null)
  [ -z "$CONTAINERS" ] && info "当前没有运行中的容器"

  while IFS= read -r CNAME; do
    [ -z "$CNAME" ] && continue

    # 面向公网的前端容器
    if echo "$CNAME" | grep -qiE 'frontend|web|nginx|app|node'; then
      READ_ONLY=$(docker inspect "$CNAME" --format='{{.HostConfig.ReadonlyRootfs}}' 2>/dev/null || echo "false")
      TMPFS=$(docker inspect "$CNAME" --format='{{range $k,$v := .HostConfig.Tmpfs}}{{$k}} {{end}}' 2>/dev/null || echo "")
      NOEXEC_OK=false
      (echo "$TMPFS" | grep -q '/tmp') && (echo "$TMPFS" | grep -q 'noexec') && NOEXEC_OK=true

      if [ "$READ_ONLY" = "true" ] && $NOEXEC_OK; then
        ok "${CNAME}: --read-only + /tmp noexec ✓"
      elif [ "$READ_ONLY" != "true" ]; then
        p0 "${CNAME}: 缺少 --read-only，攻击者可写入可执行文件"
        fix "添加 --read-only --tmpfs /tmp:rw,noexec,nosuid"
        info "来源: OWASP Docker Security Cheat Sheet — Filesystem restrictions"
      else
        p1 "${CNAME}: 有 --read-only 但 /tmp 未设 noexec"
        fix "添加 --tmpfs /tmp:rw,noexec,nosuid"
      fi
    fi

    # 数据库容器端口
    if echo "$CNAME" | grep -qiE 'postgres|mysql|redis|mongo'; then
      PORTS=$(docker port "$CNAME" 2>/dev/null || echo "")
      if echo "$PORTS" | grep -qE '0\.0\.0\.0:[0-9]'; then
        p0 "${CNAME}: 数据库端口绑定到 0.0.0.0"
        fix "启动命令改为 -p 127.0.0.1:PORT:PORT"
      else
        ok "${CNAME}: 数据库端口绑定安全"
      fi
    fi
  done <<< "$CONTAINERS"
else
  info "Docker 未运行或未安装，跳过容器检测"
fi

# ── 4. Watchdog / 自动化脚本 ───────────────────────────────────────
header "Watchdog / 自动化脚本同步检查"

WATCHDOG_FILES=$(find /root /home -name "*watchdog*" -o -name "*monitor*" -o -name "*restart*" 2>/dev/null | grep '\.sh$' | head -5)
WATCHDOG_FOUND=false

for WF in $WATCHDOG_FILES; do
  [ -f "$WF" ] || continue
  WATCHDOG_FOUND=true
  info "检查: ${WF}"

  if grep -q 'frontend\|web\|app' "$WF"; then
    if grep -A20 'frontend\|web\|app' "$WF" | grep -q 'noexec'; then
      ok "  ${WF}: frontend 容器包含 noexec"
    else
      p0 "  ${WF}: frontend 容器缺少 --tmpfs /tmp:rw,noexec,nosuid"
      p0_detail "这会导致: 服务重启后安全参数消失，矿机死灰复燃"
      info "  教训: 第3次被打的根本原因就是这里"
    fi

    if grep -A20 'frontend\|web\|app' "$WF" | grep -q 'read.only'; then
      ok "  ${WF}: frontend 容器包含 --read-only"
    else
      p1 "  ${WF}: frontend 容器缺少 --read-only"
    fi
  fi

  if grep -qE '\-p [0-9]+:5432|\-p [0-9]+:3306' "$WF"; then
    if grep -qE '\-p 127\.0\.0\.1:[0-9]+:5432|\-p 127\.0\.0\.1:[0-9]+:3306' "$WF"; then
      ok "  ${WF}: 数据库端口绑定到 127.0.0.1"
    else
      p0 "  ${WF}: 数据库端口未绑定到 127.0.0.1"
      fix "  把 -p 5432:5432 改为 -p 127.0.0.1:5432:5432"
    fi
  fi
done

$WATCHDOG_FOUND || info "未发现 watchdog 脚本（如有请手工检查是否包含安全参数）"

# ── 5. 弱密码检测 ──────────────────────────────────────────────────
header "弱密码"

WEAK_PASSWORDS="postgres root 123456 admin password test 12345 qwerty"
SEARCH_FILES=$(find /root /home -maxdepth 4 \( -name "*.env" -o -name "docker-compose.yml" -o -name "*.sh" \) 2>/dev/null | head -20)

for FILE in $SEARCH_FILES; do
  [ -f "$FILE" ] || continue
  for WEAK in $WEAK_PASSWORDS; do
    if grep -qiE "PASSWORD[=:]\s*['\"]?${WEAK}['\"]?" "$FILE" 2>/dev/null; then
      p0 "在 ${FILE} 中发现弱密码"
      fix "替换为强密码: openssl rand -base64 16"
    fi
  done
done

# ── 6. 矿机 / 异常进程 ─────────────────────────────────────────────
header "矿机 / 异常进程"

for MINER_PATH in /tmp/mysql /tmp/x86 /tmp/i386 /tmp/.d /tmp/.ffaaxx /dev/lib/softirq /dev/lib/ggjmamho; do
  if [ -f "$MINER_PATH" ]; then
    p0 "发现已知矿机文件: ${MINER_PATH}"
    fix "立即运行 /vibe-incident 流程"
  fi
done

MINER_PROCS=$(ps aux 2>/dev/null | grep -E '45\.125\.66\.|45\.94\.31\.|xmrig|randomx|monero' | grep -v grep || true)
[ -n "$MINER_PROCS" ] && {
  p0 "发现可疑矿机进程"
  echo "$MINER_PROCS" | while read -r L; do info "  $L"; done
}

ls /dev/lib/ 2>/dev/null | grep -qvE '^$' && {
  p0 "/dev/lib/ 存在文件（正常系统不应有此目录）"
  info "这是已知矿机的藏身位置"
}

DELETED_EXECS=$(lsof 2>/dev/null | grep deleted | grep -vE 'log|\.so|pipe|socket|anon_inode|inotify|memfd|docker|containerd|node|python' | head -5 || true)
[ -n "$DELETED_EXECS" ] && {
  p0 "发现已删除但仍在运行的进程（守护进程隐藏手法）"
  echo "$DELETED_EXECS" | while read -r L; do info "  $L"; done
  info "  处理: 先 kill 守护进程，再 kill 矿机本体"
}

LOAD=$(awk '{print $1}' /proc/loadavg)
CPU_COUNT=$(nproc)
LOAD_THRESHOLD=$(echo "$CPU_COUNT * 2" | bc 2>/dev/null || echo "4")
if awk "BEGIN {exit !($LOAD > $LOAD_THRESHOLD)}"; then
  p1 "CPU 负载偏高: load=${LOAD}, 核数=${CPU_COUNT}"
  fix "ps aux --sort=-%cpu | head -10"
else
  ok "CPU 负载正常: load=${LOAD}"
fi

# ── 7. SSH 配置 ────────────────────────────────────────────────────
header "SSH 配置"

if [ -f /etc/ssh/sshd_config ]; then
  PASSWD_AUTH=$(grep -E '^PasswordAuthentication' /etc/ssh/sshd_config | awk '{print $2}' || echo "yes")
  if [ "$PASSWD_AUTH" = "no" ]; then
    ok "SSH 密码登录已禁用（密钥登录）"
  else
    p1 "SSH 仍允许密码登录（暴力破解风险）"
    info "修复前提: 先确认密钥登录可用，再禁用密码"
  fi

  ROOT_LOGIN=$(grep -E '^PermitRootLogin' /etc/ssh/sshd_config | awk '{print $2}' || echo "yes")
  if [ "$ROOT_LOGIN" = "no" ] || [ "$ROOT_LOGIN" = "prohibit-password" ]; then
    ok "PermitRootLogin: ${ROOT_LOGIN}"
  else
    p1 "允许 root 密码登录，建议改为 prohibit-password"
  fi
fi

# ── 结果汇总 ───────────────────────────────────────────────────────
echo ""
echo -e "${BOLD}────────────────────────────────────────────────${NC}"
echo -e "  ${RED}${BOLD}P0（必修）: ${P0}${NC}   ${YELLOW}P1（建议）: ${P1}${NC}   ${GREEN}通过: ${PASS}${NC}"
echo -e "${BOLD}────────────────────────────────────────────────${NC}"
echo ""

if [ "$P0" -gt 0 ]; then
  echo -e "${RED}${BOLD}存在 P0 严重风险，请在部署前修复。${NC}"
  echo ""
  echo "  把这份输出发给 Claude，说：「帮我修复上面的 P0 问题」"
elif [ "$P1" -gt 0 ]; then
  echo -e "${YELLOW}${BOLD}P0 全部通过，有 ${P1} 条 P1 建议，上线当天处理。${NC}"
else
  echo -e "${GREEN}${BOLD}✓ 全部通过，可以部署。${NC}"
fi

echo ""
echo "更多资源:"
echo "  部署前清单:  checklist/pre-deploy.md"
echo "  服务器被攻击: /vibe-incident skill"
echo "  攻击案例:    stories/real-attacks.md"
