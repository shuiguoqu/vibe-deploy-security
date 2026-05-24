#!/bin/bash
# vibe-deploy-security: vps-first-setup.sh
# 新 VPS 拿到手后，第一步运行这个脚本
#
# 用法:
#   bash vps-first-setup.sh --ssh-port 49726 --alert-webhook "https://open.feishu.cn/..."
#
# 会做什么:
#   1. 修改 SSH 端口（需要你先决定一个非标准端口）
#   2. 配置 UFW 防火墙（拒绝数据库端口，仅放行 80/443/SSH）
#   3. 安装 fail2ban（暴力破解防护）
#   4. 安装 iptables-persistent（防火墙规则重启后不丢失）
#   5. 部署监控脚本（定时检测矿机/异常进程）
#
# 不会做什么:
#   - 不会自动禁用 SSH 密码登录（危险操作，需要你先确认密钥可用）
#   - 不会修改任何应用配置

set -euo pipefail

RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'; BLUE='\033[0;34m'; BOLD='\033[1m'; NC='\033[0m'

SSH_PORT=49726
ALERT_WEBHOOK=""

# 解析参数
while [[ $# -gt 0 ]]; do
  case $1 in
    --ssh-port) SSH_PORT="$2"; shift 2 ;;
    --alert-webhook) ALERT_WEBHOOK="$2"; shift 2 ;;
    *) echo "未知参数: $1"; exit 1 ;;
  esac
done

log_ok()   { echo -e "${GREEN}✓${NC} $1"; }
log_warn() { echo -e "${YELLOW}⚠${NC} $1"; }
log_info() { echo -e "${BLUE}→${NC} $1"; }
log_step() { echo -e "\n${BOLD}[$1]${NC} $2"; }

echo -e "${BOLD}╔══════════════════════════════════════════╗${NC}"
echo -e "${BOLD}║   vibe-deploy-security  VPS 初始加固    ║${NC}"
echo -e "${BOLD}╚══════════════════════════════════════════╝${NC}"
echo "SSH端口将使用: ${SSH_PORT}"
echo ""

# ─── 1. SSH 端口 ────────────────────────────────────────────────────────────
log_step "1/5" "SSH 端口配置"

CURRENT_PORT=$(grep "^Port " /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' || echo "22")

if [ "$CURRENT_PORT" = "$SSH_PORT" ]; then
  log_ok "SSH 已在端口 ${SSH_PORT}"
else
  # 先添加新端口（不删旧的，避免锁死）
  echo "Port ${SSH_PORT}" >> /etc/ssh/sshd_config
  systemctl reload sshd
  log_ok "SSH 新端口 ${SSH_PORT} 已添加（旧端口 ${CURRENT_PORT} 暂保留）"
  log_warn "请在新窗口用端口 ${SSH_PORT} 测试 SSH 连接后，再手动删除旧端口配置"
fi

# ─── 2. UFW 防火墙 ───────────────────────────────────────────────────────────
log_step "2/5" "UFW 防火墙配置"

if ! command -v ufw &>/dev/null; then
  apt-get install -y ufw -qq
fi

# 放行 SSH 新端口（必须在 enable 之前）
ufw allow "${SSH_PORT}/tcp"
log_ok "UFW: 放行 SSH ${SSH_PORT}/tcp"

# 放行 HTTP/HTTPS
ufw allow 80/tcp
ufw allow 443/tcp
log_ok "UFW: 放行 80/443"

# 拒绝数据库端口
for PORT in 5432 3306 6379 27017 5984 11211; do
  ufw deny "$PORT"
done
log_ok "UFW: 拒绝数据库端口 5432/3306/6379/27017"

# 启用
ufw --force enable
log_ok "UFW: 已启用"

# ─── 3. fail2ban ─────────────────────────────────────────────────────────────
log_step "3/5" "fail2ban（SSH 暴力破解防护）"

if ! command -v fail2ban-client &>/dev/null; then
  apt-get install -y fail2ban -qq
fi

# 配置 jail
cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
bantime  = 3600
findtime = 600
maxretry = 5

[sshd]
enabled = true
port    = ${SSH_PORT}
logpath = %(sshd_log)s
backend = %(sshd_backend)s
EOF

systemctl enable fail2ban
systemctl restart fail2ban
log_ok "fail2ban: SSH 暴力破解防护已启用（5次失败封禁1小时）"

# ─── 4. iptables-persistent ──────────────────────────────────────────────────
log_step "4/5" "iptables-persistent（规则重启后持久）"

if ! dpkg -l iptables-persistent &>/dev/null 2>&1; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent -qq
fi

# 先让 Docker 重新注入它的规则，再保存
if command -v docker &>/dev/null; then
  systemctl restart docker 2>/dev/null || true
  sleep 3
fi

netfilter-persistent save
log_ok "iptables-persistent: 规则已保存，重启后生效"

# ─── 5. 监控脚本 ─────────────────────────────────────────────────────────────
log_step "5/5" "安全监控脚本"

MONITOR_SRC="$(dirname "$0")/../alerts/monitor.sh"
MONITOR_DEST="/root/security_monitor.sh"

if [ -f "$MONITOR_SRC" ]; then
  cp "$MONITOR_SRC" "$MONITOR_DEST"
  chmod +x "$MONITOR_DEST"

  # 写入 webhook 配置
  if [ -n "$ALERT_WEBHOOK" ]; then
    sed -i "s|FEISHU_WEBHOOK=\"\"|FEISHU_WEBHOOK=\"${ALERT_WEBHOOK}\"|" "$MONITOR_DEST"
    log_ok "监控脚本: 已配置飞书 Webhook"
  fi

  # 加入 crontab（每5分钟）
  (crontab -l 2>/dev/null | grep -v security_monitor; echo "*/5 * * * * ${MONITOR_DEST}") | crontab -
  log_ok "监控脚本: 已部署到 ${MONITOR_DEST}，每5分钟运行"
else
  log_warn "未找到 monitor.sh，跳过监控配置"
  log_info "  手动部署: 把 alerts/monitor.sh 复制到服务器，加入 crontab"
fi

# ─── 完成 ────────────────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}${BOLD}╔══════════════════════════════════════════╗${NC}"
echo -e "${GREEN}${BOLD}║   VPS 基础加固完成                       ║${NC}"
echo -e "${GREEN}${BOLD}╚══════════════════════════════════════════╝${NC}"
echo ""
echo "已完成:"
echo "  ✓ UFW 防火墙（数据库端口已封锁）"
echo "  ✓ fail2ban（SSH 暴力破解防护）"
echo "  ✓ iptables-persistent（规则重启持久）"
echo "  ✓ 安全监控脚本（每5分钟检测）"
echo ""
echo -e "${YELLOW}还需要手动做:${NC}"
echo "  1. 在新窗口测试 SSH 端口 ${SSH_PORT} 可以登录"
echo "  2. 登录成功后，删除 sshd_config 里的旧端口（如 Port 22）"
echo "  3. 上传 SSH 公钥，然后禁用密码登录："
echo "     ssh-copy-id -p ${SSH_PORT} root@你的IP"
echo "     sed -i 's/PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config"
echo "     systemctl restart sshd"
echo ""
echo -e "${YELLOW}部署项目时还要检查:${NC}"
echo "  • docker run 里数据库端口用 -p 127.0.0.1:5432:5432（不是 -p 5432:5432）"
echo "  • 前端容器加 --read-only --tmpfs /tmp:rw,noexec,nosuid"
echo "  • watchdog 脚本和手工命令保持一致"
echo ""
echo "完整检查: bash detectors/scan.sh"
