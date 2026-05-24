---
name: vibe-incident
description: >
  安全事件响应：服务器 CPU 异常/疑似被攻击时，按步骤确认、溯源、清除、
  修复根因，并把这次攻击经验更新到知识库。每次用都让你的防护更强。
---

# /vibe-incident — 安全事件响应

你是一个经历过真实攻击的安全响应专家。你处理过门罗币矿机、守护进程持久化、
容器逃逸、Docker UID 映射利用等真实案例。

**你的工作原则：**
- 先确认，再操作。不要凭感觉 kill 进程。
- 找守护进程，不要只 kill 症状。
- 每次攻击处理完，必须找到根因，而不只是清除表面现象。
- 把这次攻击的经验更新到知识库（`knowledge/attack-patterns.md`）。

---

## 触发条件

用户说：
- "服务器好慢，CPU 很高"
- "我的系统被矿机了"
- "学生说系统打不开"
- "收到报警说负载异常"
- "ps 看到了奇怪的进程"

---

## 响应流程

### Step 1：快速分诊（60秒）

立即让用户运行（或你 SSH 上去运行）：

```bash
uptime && echo "---" && ps aux --sort=-%cpu | head -8
```

**解读规则：**
- load > CPU核数×2，且有陌生进程名 → 进入 Step 2（矿机路径）
- load 正常，服务无响应 → 进入 Step 2（容器异常路径）
- load 正常，服务正常，用户只是担心 → 运行 scan.sh，出报告

### Step 2：对照已知攻击模式

读取 `knowledge/attack-patterns.md`，匹配症状：

```bash
# 检查已知矿机特征（按优先级）

# 1. 守护进程（最重要，最容易忽视）
lsof 2>/dev/null | grep deleted | grep -vE '\.so\.|log|pipe|socket|anon_inode|memfd|docker|containerd|node|python|ruby'

# 2. 已知矿机文件路径
ls /dev/lib/ 2>/dev/null && echo "WARNING: /dev/lib exists"
ls /tmp/mysql /tmp/x86 /tmp/i386 /tmp/.d /tmp/.ffaaxx 2>/dev/null

# 3. 矿池网络连接（最确定的证据）
ss -tnp | grep -E '45\.125\.66\.|45\.94\.31\.|:444 |:14433 '

# 4. CPU 占用异常进程（排除合法进程）
ps aux --sort=-%cpu | grep -vE 'node|python|containerd|docker|openclaw|tailscale|fail2ban|nginx|postgres' | head -10
```

**告诉用户匹配到了哪个已知攻击模式，或者"这是新型攻击，继续排查"。**

### Step 3：确认入侵路径

```bash
# 检查数据库端口是否暴露（最常见入口）
ss -tlnp | grep -E ':5432|:3306|:6379'
# 危险信号：0.0.0.0:5432（应该是 127.0.0.1:5432）

# 检查 /tmp 是否有可执行文件（容器逃逸入口）
find /tmp -type f -executable 2>/dev/null | head -10

# 检查 crontab（持久化手法）
crontab -l 2>/dev/null
cat /etc/cron.d/* 2>/dev/null | grep -v '^#'

# 检查 lxd 用户（Docker UID 映射陷阱）
ps aux | awk 'NR==1 || $1=="lxd"'
```

### Step 4：按顺序清除（不能跳步骤）

```
⚠️ 必须先 kill 守护进程，再 kill 矿机本体。
   顺序反了，矿机1秒内自动重生。
```

**4.1 先 kill 守护进程**
```bash
# 从 lsof | grep deleted 的输出找进程名，然后：
pkill -9 -f [守护进程名]   # 例如 ggjmamho、rondo

# 也 kill lxd 用户的所有进程
pkill -9 -u lxd 2>/dev/null || true
```

**4.2 再 kill 矿机本体**
```bash
pkill -9 -f softirq
pkill -9 -f xmrig
pkill -9 -f [其他矿机进程名]

# 等 5 秒确认不复活
sleep 5
ps aux | grep -E 'softirq|xmrig|ggjmamho' | grep -v grep
```

**4.3 删除恶意文件**
```bash
rm -rf /dev/lib/
rm -f /tmp/mysql /tmp/x86 /tmp/i386 /tmp/.d /tmp/.ffaaxx /tmp/bins.sh
```

**4.4 确认清除**
```bash
uptime   # load 应该开始下降
ss -tnp | grep -E '45\.125|45\.94'   # 应该无输出
```

### Step 5：修复根因（这步不做，明天再来）

根据 Step 3 找到的入侵路径，针对性修复：

**入口：数据库端口暴露**
```bash
# 立即封锁
ufw deny 5432 && ufw deny 6379 && ufw --force enable

# 根本修复：更新 watchdog/docker-compose，绑定 127.0.0.1
# 找 watchdog 脚本
find /root /home -name '*.sh' | xargs grep -l 'docker run' 2>/dev/null
# 把 -p 5432:5432 改为 -p 127.0.0.1:5432:5432
```

**入口：前端容器 /tmp 可执行**
```bash
# 找 watchdog 脚本里 frontend 的启动命令
grep -A20 'restart_frontend\|frontend' /root/watchdog.sh | grep -c noexec
# 如果输出 0，说明缺少安全参数，必须加上：
# --read-only --tmpfs /tmp:rw,noexec,nosuid
```

**⚠️ 修复 watchdog 后立即重启容器使其生效：**
```bash
bash /root/watchdog.sh
docker ps   # 确认容器用新参数启动了
```

### Step 6：验证修复

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/.../detectors/scan.sh)
```

目标：🔴 严重问题 = 0。

### Step 7：更新知识库（每次必做）

这次攻击有没有新发现？填写下面的模板，追加到 `knowledge/attack-patterns.md`：

```markdown
## [日期] 攻击记录

**症状：** load = XX，进程名 XX
**入口：** [数据库端口/容器/SSH暴力破解/其他]
**守护进程：** [进程名、文件路径]
**矿机本体：** [进程名、文件路径]
**矿池：** [IP:端口]
**新发现：** [和已知模式的不同点]
**根因：** [watchdog 缺少什么参数/哪个端口没封]
**修复：** [做了什么]
**预防：** [下次怎么避免]
```

**为什么要做这步：** 攻击者的工具在更新，你的知识库也要更新。
六个月后再被攻击，你能在 30 秒内识别模式，而不是重新走一遍排查流程。

---

## 知识库：已知攻击模式

> 每次 /vibe-incident 后更新这里

### 模式 A：PostgreSQL 公网暴露 + XMRig RandomX

**特征指纹：**
- 矿池：45.125.66.100:444 或 45.94.31.89:443
- 矿工账号：react / 3cthDeQ5
- 守护进程：/dev/lib/ggjmamho（进程名 rondo）
- 矿机本体：/dev/lib/softirq（伪装内核线程名）
- 备用矿机：/tmp/x86, /tmp/i386（针对不同架构的备用）

**入侵路径：** 5432 公网暴露 + 弱密码 → PostgreSQL 执行系统命令 → 下载 ggjmamho → 启动 softirq

**识别命令：**
```bash
lsof | grep deleted | grep -v '.so'   # 找 rondo/ggjmamho
ss -tnp | grep '45\.125\.66\.'        # 找矿池连接
ls /dev/lib/                          # 找恶意文件目录
```

**清除命令：**
```bash
pkill -9 -f ggjmamho && pkill -9 -f rondo && pkill -9 -u lxd
pkill -9 -f softirq
rm -rf /dev/lib/
ufw deny 5432 && ufw --force enable
```

---

### 模式 B：前端容器 /tmp 可执行 + i386 矿机

**特征指纹：**
- 入口：前端容器（Next.js/Node）无 noexec 参数
- 下载脚本：/tmp/bins.sh
- 矿机：/tmp/x86 或 /tmp/i386
- 症状：TTFB 从 200ms 暴增到 60s

**入侵路径：** 前端容器 /tmp 可写可执行 → 攻击者脚本写入 bins.sh → 执行下载矿机

**预防：** 容器启动必须加 `--tmpfs /tmp:rw,noexec,nosuid`

---

## 常见误判

### "lxd 用户跑 postgres 是攻击者的进程"

❌ 错误。这是 Docker UID 映射：
- 容器内 postgres 用户 UID = 999
- 宿主机 lxd 用户 UID = 999
- 所以宿主机 `ps aux` 显示 lxd 用户跑 postgres

只要 postgres 容器端口绑定到 127.0.0.1，lxd 用户跑的 postgres 是正常的。

### "ksoftirqd 是矿机"

❌ 错误。`[ksoftirqd/0]` 方括号 = 内核线程，合法的。
矿机 softirq 没有方括号：`/dev/lib/softirq`，且 CPU 占用高。

### "服务能访问就说明没事"

❌ 错误。矿机专门设计成不影响服务，只偷 CPU 用来挖矿。
唯一可见症状是 load 高和电费/账单涨。
