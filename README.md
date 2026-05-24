# vibe-deploy-security-skills

> **Vibe Coding 时代的部署安全急救包。**  
> 给用 AI 写了项目、但不懂运维的人。

---

## 这里的故事

一个信息科技老师用 Claude 做了一个学生练题系统，跑起来了，学生真的在用。

然后服务器被挖矿了。**四次。**

每次都以为修好了。

第三次修完的第二天早上，又被打了——因为自动重启脚本（watchdog）还在用旧命令，每5分钟自动把漏洞复活一次。

> **Kill 进程，只是止血。  
> 改配置，才是治疗。  
> 更新自动化脚本，才是不复发。**

这套工具是从这四次失败里提炼出来的，加上 Docker 官方安全文档、OWASP Docker Security Cheat Sheet 里适合个人 VPS 的部分，做成了普通人能直接执行的版本。

→ [四次真实攻击的完整记录](stories/real-attacks.md)

---

## 三分钟检查：你的服务器现在安全吗？

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/shuiguoqu/vibe-deploy-security-skills/main/detectors/scan.sh)
```

输出示例：

```
[P0] PostgreSQL 5432 绑定到 0.0.0.0 — 公网可访问
     当前：-p 5432:5432
     修复：-p 127.0.0.1:5432:5432
     风险：自动扫描器通常在24小时内发现并攻击

[P0] watchdog.sh: frontend 容器缺少 /tmp noexec
     风险：重启后漏洞自动复活

[P1] SSH 仍在端口 22
[P1] UFW 未显式 deny 5432

[OK] 数据库密码非弱密码
[OK] CPU 负载正常
```

**P0 = 不修不能上线 / P1 = 上线当天修 / OK = 通过**

---

## 根据你现在的处境，选入口

### 🆕 刚拿到一台新 VPS

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/shuiguoqu/vibe-deploy-security-skills/main/hardening/vps-first-setup.sh) \
  --ssh-port 你选的端口 \
  --alert-webhook "https://open.feishu.cn/..."
```

做什么：改 SSH 端口、启用 UFW、装 fail2ban、配监控报警。

→ [vps-first-setup.sh 说明](hardening/vps-first-setup.sh)

---

### 🏗 项目要部署了，让 Claude 帮你操作

在 Claude Code 里说："帮我部署到服务器，IP 是 XX，SSH 端口是 XX"

Claude 会：审查现有配置 → 配防火墙 → 生成含安全参数的 watchdog → 装监控 → 跑 scan.sh 验收

→ [/vibe-deploy skill](skills/vibe-deploy.md)

---

### 📡 已上线，想配置监控报警

```bash
curl -fsSL https://raw.githubusercontent.com/shuiguoqu/vibe-deploy-security-skills/main/alerts/monitor.sh \
  -o /root/security_monitor.sh
# 编辑里面的 FEISHU_WEBHOOK
nano /root/security_monitor.sh
(crontab -l 2>/dev/null; echo "*/5 * * * * /root/security_monitor.sh") | crontab -
```

→ [monitor.sh 配置说明](alerts/monitor.sh)

---

### 🚨 CPU 异常 / 疑似被攻击

立刻运行：

```bash
uptime && lsof 2>/dev/null | grep deleted | grep -vE '\.so\.|log|pipe|socket|docker|node' | head -5
```

把输出发给 Claude，说"帮我用 vibe-incident 处理"。

→ [急救手册（按步骤）](checklist/emergency-response.md)  
→ [/vibe-incident skill](skills/vibe-incident.md)  
→ [已知攻击模式库](knowledge/attack-patterns.md)

---

## 六条不犯第二次的规律

```
规律1：数据库端口绑 0.0.0.0 = 被打只是时间问题（通常24小时内）
修复：-p 127.0.0.1:5432:5432，不是 -p 5432:5432
来源：Docker 官方 — 端口绑定安全实践

规律2：前端容器 /tmp 可执行 = 攻击者的工作台
修复：--tmpfs /tmp:rw,noexec,nosuid
来源：OWASP Docker Security Cheat Sheet — Filesystem restrictions

规律3：修了现场，没修制度（最贵的教训）
修复：每次手工改了什么，立刻更新 watchdog/docker-compose
真实代价：watchdog 把漏洞自动复活了三次

规律4：守护进程比矿机本体更危险
命令：lsof | grep deleted | grep -v .so
原理：守护进程删除自身文件后继续运行，kill 矿机无效

规律5：UFW deny 不一定阻止 Docker expose 的端口
原因：Docker 直接写 iptables，绕过 UFW
双重保险：端口绑定 127.0.0.1 + UFW deny

规律6：iptables-persistent 可能保存损坏的规则
不要混用 iptables -F 和 UFW，会导致 SSH 断连
```

---

## 权威来源映射

这套工具里的建议，对应到以下公认来源：

| 本工具的规则 | 对应权威来源 |
|-------------|------------|
| 数据库端口绑 127.0.0.1 | [Docker 端口绑定安全实践](https://docs.docker.com/engine/network/#published-ports) |
| /tmp noexec + read-only 容器 | [OWASP Docker Security Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html) |
| no-new-privileges（进阶） | [CIS Docker Benchmark](https://docs.docker.com/dhi/core-concepts/cis/) |
| UFW + Docker iptables 冲突 | [Baeldung: Docker published ports ignoring UFW](https://www.baeldung.com/linux/docker-container-published-port-ignoring-ufw-rules) |
| Rootless Docker（进阶） | [Docker Rootless mode 官方文档](https://docs.docker.com/engine/security/rootless/) |

---

## 文件结构

```
vibe-deploy-security-skills/
├── skills/
│   ├── vibe-deploy.md      ← /vibe-deploy：AI 辅助 SSH 部署
│   └── vibe-incident.md    ← /vibe-incident：安全事件急救+溯源
├── skill/
│   └── skill.md            ← /vibe-security：部署前配置审查
├── detectors/
│   └── scan.sh             ← 一键扫描，P0/P1 分级输出
├── alerts/
│   └── monitor.sh          ← 持续监控 + 飞书/Telegram 报警
├── hardening/
│   └── vps-first-setup.sh  ← 新 VPS 一键加固
├── checklist/
│   ├── pre-deploy.md       ← 部署前人工检查清单
│   └── emergency-response.md ← 急救手册
├── knowledge/
│   └── attack-patterns.md  ← 攻击模式库（每次事件后更新）
└── stories/
    └── real-attacks.md     ← 四次真实攻击完整记录
```

---

## 安装到 Claude Code

```bash
git clone https://github.com/shuiguoqu/vibe-deploy-security-skills
```

在 `~/.claude/settings.json` 里添加：

```json
{
  "skillsDirectories": [
    "./vibe-deploy-security-skills/skills",
    "./vibe-deploy-security-skills/skill"
  ]
}
```

然后在 Claude Code 里直接使用：

```
/vibe-security   ← 部署前，审查你的配置文件
/vibe-deploy     ← 让 Claude SSH 帮你完成整个部署
/vibe-incident   ← 服务器异常时，急救 + 溯源 + 修复
```

---

*从4次被矿机攻击里提炼。如果帮你少踩了一个坑，欢迎 ⭐*
