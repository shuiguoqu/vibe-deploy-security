# 部署前安全清单

> 这份清单来自真实教训：一个信息技术老师的服务器被挖矿木马攻击了4次，
> 每次都只修了表面，没修制度。把它变成一份检查清单，希望你不需要经历这些。

---

## 使用方式

**零基础用户（Vibe-coder）：** 直接把你的 `docker-compose.yml` 或 `watchdog.sh` 发给 Claude，
说"帮我用 vibe-security 检查"，Claude 会逐项核对并帮你修复。

**有基础的开发者：** 直接对照下面的清单自查，每项旁边有参考命令。

---

## 🔴 严重风险（不修不能上线）

### DB-1｜数据库端口不能暴露公网

**检查：**
```bash
# docker-compose.yml 或启动命令里，数据库端口的写法：
# 危险：ports: "5432:5432"  或  -p 5432:5432
# 安全：ports: "127.0.0.1:5432:5432"  或  -p 127.0.0.1:5432:5432
grep -E '^\s*-?\s*"?[0-9]+:543[0-9]|[0-9]+:3306|[0-9]+:6379|[0-9]+:27017' docker-compose.yml
```

**修复：** 在端口前加 `127.0.0.1:`，让数据库只对本机可见。

**为什么：** PostgreSQL 5432 暴露公网 + 弱密码，5分钟内就会被字典攻击打穿。
攻击者拿到数据库权限就能执行系统命令，植入矿机。

---

### DB-2｜不能用默认数据库密码

**检查：**
```bash
# 在 .env、docker-compose.yml、watchdog 脚本中查找
grep -E 'PASSWORD=postgres|PASSWORD=root|PASSWORD=123|PASSWORD=admin|PASSWORD=password' .env docker-compose.yml *.sh 2>/dev/null
```

**修复：** 生成强密码（至少16位，含大小写+数字+符号）：
```bash
openssl rand -base64 16
```

**为什么：** `postgres`/`postgres` 是黑客字典第一页。密码弱，端口封堵也是白封。

---

### FW-1｜防火墙必须明确拒绝数据库端口

**检查：**
```bash
ufw status verbose | grep -E '5432|3306|6379|27017'
# 应该看到 DENY，如果没有就是漏洞
```

**修复：**
```bash
ufw deny 5432
ufw deny 3306
ufw deny 6379
ufw deny 27017
ufw --force enable
```

**为什么：** 即使 docker-compose 里绑定了 127.0.0.1，Docker 有时会绕过 UFW 直接操作 iptables。
双重防护，才可靠。

---

### SSH-1｜SSH 端口不能是 22

**检查：**
```bash
grep '^Port' /etc/ssh/sshd_config
```

**修复：**
```bash
# 1. 先在 sshd_config 加新端口（不删22）
echo "Port 49726" >> /etc/ssh/sshd_config   # 49726 只是示例，用一个你记得的数字
# 2. 防火墙放行新端口
ufw allow 49726/tcp
# 3. 重启 SSH
systemctl restart sshd
# 4. 新窗口测试新端口能登录成功后，才能继续下一步
# 5. 关闭旧端口
ufw deny 22
```

**⚠️ 注意：** 步骤4必须在新窗口验证成功之后才能执行步骤5，
否则你会永久锁死服务器。

---

## 🟡 重要风险（上线24小时内修复）

### CONT-1｜面向公网的容器必须限制写权限

**检查：** 找到 frontend / web / nginx 这类直接服务用户请求的容器：
```bash
# docker-compose.yml 里应该有这些标志
grep -A5 'frontend\|web\|nginx' docker-compose.yml | grep -E 'read.only|tmpfs|noexec'
```

**修复（docker run 方式）：**
```bash
docker run \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid \
  --tmpfs /app/.next/cache:rw \
  ...你的其他参数...
```

**修复（docker-compose 方式）：**
```yaml
services:
  frontend:
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid
      - /app/.next/cache:rw
```

**为什么：** 即使攻击者突破了前端容器（XSS、RCE漏洞），
`noexec` 让他无法在 /tmp 执行下载回来的恶意程序。
这是真实案例中让矿机无法持久化的关键防线。

---

### SSH-2｜禁用密码登录，改用密钥

**前提：** 必须先确认密钥登录可以正常使用，再禁用密码。

**检查：**
```bash
grep 'PasswordAuthentication' /etc/ssh/sshd_config
# 应该是 no，如果是 yes 或被注释就有风险
```

**修复：**
```bash
# 1. 先上传你的公钥
ssh-copy-id -p 你的SSH端口 root@你的服务器IP
# 2. 新窗口验证密钥登录成功
# 3. 才能修改配置
sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
sed -i 's/PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
systemctl restart sshd
```

---

### WATCH-1｜watchdog/自动化脚本必须和手工操作保持一致

**这是最容易被忽视的漏洞。**

每次你手工加了安全参数（比如加了 `--read-only`），
必须同步更新自动化脚本（watchdog.sh、docker-compose.yml、systemd unit）。

否则：服务崩溃 → watchdog 自动重启 → 重启时没有安全参数 → 漏洞回来了。

**检查：** 对比手工启动命令和 watchdog 里的命令是否一致：
```bash
# 在 watchdog 脚本里搜 frontend 启动命令
grep -A20 'restart_frontend\|start_frontend' /root/watchdog.sh 2>/dev/null
# 验证是否有 --read-only 和 noexec
```

---

## 🟢 建议配置（有则更好）

### MON-1｜设置负载监控报警

服务器被挖矿最明显的症状是 CPU 暴涨。配置一个 cron 定期检测：

```bash
# 参考 alerts/monitor.sh 里的完整脚本
# 安装后加入 crontab:
# */5 * * * * /root/security_monitor.sh
```

### MON-2｜配置报警通知渠道

即使配了监控，没有通知就等于没配。
支持飞书、Telegram、邮件。参考 `alerts/monitor.sh`。

### LOCK-1｜锁定不必要的系统用户

```bash
# 检查有哪些非必要用户有登录 shell
grep -v 'nologin\|false' /etc/passwd | grep -v '^root'
# 锁定不需要登录的用户（以 lxd 为例）
usermod -s /usr/sbin/nologin lxd
passwd -l lxd
```

### SNAP-1｜移除不用的 snap 包

```bash
snap list  # 看有什么
snap remove lxd  # lxd 是已知攻击入口，不用就删
```

---

## 部署前自检命令（一键）

把这段命令复制到服务器上运行，快速扫描最关键的几项：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/shuiguoqu/vibe-deploy-security-skills/main/detectors/scan.sh)
```

或者用本地版本：
```bash
bash detectors/scan.sh
```
