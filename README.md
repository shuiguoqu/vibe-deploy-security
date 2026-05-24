# vibe-deploy-security

**你用 AI 写了个项目，现在要部署。这个工具陪你从第一行代码到上线后不被挖矿。**

---

## 这是什么

一套 Claude Code skill 集合，为**没有运维背景的 vibe-coder** 设计。

不是安全教程，不是工具大全。是**陪伴者**——在你不知道自己不知道什么的时候，告诉你该检查什么、该怎么做。

背景：一个信息技术老师用 AI 做了一个学生练题系统，部署在 VPS 上。服务器被加密货币矿机攻击了 **4次**，每次都以为修好了，其实没有。这套工具是从这4次失败里提炼出来的。

→ [查看完整攻击经历](stories/real-attacks.md)  
→ [查看设计理念](skill/SKILL-DESIGN.md)

---

## 根据你现在的处境，选一个入口

### 🏗 我刚开始，想把项目部署到 VPS
```bash
# 先扫描你的配置
bash <(curl -fsSL https://raw.githubusercontent.com/shuiguoqu/vibe-deploy-security-skills/main/detectors/scan.sh)

# 或者用 Claude Code skill
/vibe-security
```
→ [部署前检查清单](checklist/pre-deploy.md)

---

### 🚀 我要部署了，让 AI 帮我操作
在 Claude Code 里说："帮我部署到服务器，服务器 IP 是 XX，SSH 端口是 XX"

Claude 会：连接服务器 → 配置防火墙 → 加安全参数 → 部署监控 → 验收测试

→ [/vibe-deploy skill](skills/vibe-deploy.md)

---

### 🆕 我刚拿到一台新 VPS
```bash
# 一键加固（需要先决定一个 SSH 端口，别用 22）
bash <(curl -fsSL https://raw.githubusercontent.com/shuiguoqu/vibe-deploy-security-skills/main/hardening/vps-first-setup.sh) \
  --ssh-port 49726 \
  --alert-webhook "https://open.feishu.cn/..."
```
→ [vps-first-setup.sh](hardening/vps-first-setup.sh)

---

### 📡 项目上线了，想配置监控和报警
```bash
# 部署监控脚本（每5分钟检测，异常时推送飞书/Telegram）
curl -fsSL https://raw.githubusercontent.com/.../alerts/monitor.sh -o /root/security_monitor.sh
# 编辑配置飞书 Webhook
nano /root/security_monitor.sh
# 加入 crontab
(crontab -l 2>/dev/null; echo "*/5 * * * * /root/security_monitor.sh") | crontab -
```
→ [monitor.sh 配置说明](alerts/monitor.sh)

---

### 🚨 我的服务器 CPU 很高，疑似被攻击了
```
立刻运行：
```
```bash
uptime && lsof 2>/dev/null | grep deleted | grep -vE '\.so\.|log|pipe|socket|docker|node' | head -5
```

然后把输出发给 Claude，说"帮我用 vibe-incident 处理"。

→ [急救手册](checklist/emergency-response.md)  
→ [/vibe-incident skill](skills/vibe-incident.md)  
→ [已知攻击模式库](knowledge/attack-patterns.md)

---

## 核心知识：六条不犯第二次的规律

```
1. 数据库端口绑 0.0.0.0 = 被打只是时间问题（24小时内）
   修复：-p 127.0.0.1:5432:5432，不是 -p 5432:5432

2. 前端容器 /tmp 可执行 = 攻击者的工作台
   修复：--tmpfs /tmp:rw,noexec,nosuid

3. 修了现场，没修制度（最贵的教训）
   修复：每次手工改了什么，立刻更新 watchdog/docker-compose

4. 守护进程比矿机本体更危险
   命令：lsof | grep deleted | grep -v .so

5. UFW deny 不一定阻止 Docker expose 的端口
   双重保险：端口绑定 127.0.0.1 + UFW deny

6. iptables-persistent 可能保存损坏的规则
   不要混用 iptables -F 和 UFW
```

---

## 文件结构

```
vibe-deploy-security/
├── skills/                    ← Claude Code skill 定义
│   ├── vibe-deploy.md         ← AI 辅助部署（含安全流程）
│   └── vibe-incident.md       ← 安全事件响应（急救+溯源）
├── skill/
│   ├── skill.md               ← /vibe-security（部署前审查）
│   └── SKILL-DESIGN.md        ← 设计文档和用户画像
├── checklist/
│   ├── pre-deploy.md          ← 人工检查清单
│   └── emergency-response.md  ← 急救手册（按步骤）
├── detectors/
│   └── scan.sh                ← 一键扫描7类安全风险
├── alerts/
│   └── monitor.sh             ← 持续监控+飞书/Telegram报警
├── hardening/
│   └── vps-first-setup.sh     ← 新 VPS 一键加固
├── knowledge/
│   └── attack-patterns.md     ← 已知攻击模式库（持续更新）
└── stories/
    └── real-attacks.md        ← 4次真实攻击完整记录
```

---

## 安装到 Claude Code

```bash
git clone https://github.com/shuiguoqu/vibe-deploy-security-skills

# 在 ~/.claude/settings.json 里添加 skills 路径：
# "skillsDirectories": ["./vibe-deploy-security-skills/skills", "./vibe-deploy-security-skills/skill"]
```

使用：
```
/vibe-security   ← 部署前，扫描你的配置文件
/vibe-deploy     ← 让 Claude SSH 帮你完成整个部署流程
/vibe-incident   ← 服务器异常时，急救+溯源+修复
```

---

*从4次被矿机攻击里提炼。如果帮你少踩了一个坑，欢迎 ⭐*
