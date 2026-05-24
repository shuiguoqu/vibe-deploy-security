# 攻击模式知识库

> 这个文件是活的。每次用 `/vibe-incident` 处理完一次攻击，把新发现追加进来。
> 它让你每次被攻击都比上次更快响应。

**最后更新：** 2026-05-23  
**记录的攻击次数：** 4  
**覆盖的攻击类型：** PostgreSQL 公网暴露、容器逃逸、守护进程持久化

---

## 快速识别表

| 症状 | 最可能的攻击模式 | 第一个检查命令 |
|------|----------------|--------------|
| load > 核数×2，陌生进程 | 矿机（模式A） | `lsof \| grep deleted \| grep -v .so` |
| TTFB 从 200ms → 60s | 容器感染（模式B） | `docker exec 前端容器 ls /tmp` |
| load 异常但 ps 看不到矿机 | 守护进程（模式A变种） | `lsof \| grep deleted` |
| kill 了矿机，1秒后回来 | 守护进程未清除 | `pkill -9 -f ggjmamho && pkill -9 -f rondo` |

---

## 模式 A：PostgreSQL 公网暴露 + XMRig 守护进程

**首次发现：** 2026-05-18  
**最后出现：** 2026-05-23（第4次）  
**攻击频率：** 高（全网自动化扫描，暴露即被打）

### 攻击链

```
PostgreSQL 5432 公网 + 弱密码
    ↓ SQL 命令执行（COPY TO/FROM PROGRAM）
下载 /dev/lib/ggjmamho（守护进程，进程名 rondo）
    ↓ 启动
下载 /dev/lib/softirq（矿机本体，XMRig RandomX）
    ↓ 连接
矿池 45.125.66.100:444，账号 react
    ↓ 同时
备用链：前端容器 /tmp/bins.sh → /tmp/x86 或 /tmp/i386
```

### 指纹

```
文件路径：/dev/lib/ggjmamho, /dev/lib/softirq
进程名：rondo（守护进程）, softirq（无括号，非内核线程）
矿池：45.125.66.100:444, 45.94.31.89:443
矿工：react / 3cthDeQ5
矿币：门罗币（Monero），RandomX 算法
```

### 为什么 kill 了还会回来

```
ggjmamho（守护进程）
  └─ 每隔几秒检测 softirq 是否存活
       └─ 不在了？重新下载并启动
            └─ 所以 kill softirq 没用，必须先 kill ggjmamho
```

### 隐藏手法

- ggjmamho 运行后**自己删除文件**，但进程继续运行
- 进程名伪装为 `rondo`（普通名，不显眼）
- `softirq` 名字模仿内核线程 `[ksoftirqd]`（有括号的是内核，没括号的是伪装）
- 躲在 `/dev/lib/`（正常系统不存在这个目录，不容易被注意）

### 识别命令

```bash
# 找守护进程（文件已删但进程在跑）
lsof 2>/dev/null | grep deleted | grep -vE '\.so\.|log|pipe|socket|anon_inode|memfd|docker|containerd|node|python'

# 找矿池连接
ss -tnp | grep -E '45\.125\.66\.|45\.94\.31\.'

# 找恶意文件目录
ls /dev/lib/ 2>/dev/null
```

### 清除命令（按顺序）

```bash
# 1. 先 kill 守护进程
pkill -9 -f ggjmamho
pkill -9 -f rondo
pkill -9 -u lxd 2>/dev/null || true

# 2. 再 kill 矿机本体
pkill -9 -f softirq
sleep 5 && ps aux | grep -E 'softirq|ggjmamho' | grep -v grep

# 3. 删文件
rm -rf /dev/lib/
rm -f /tmp/mysql /tmp/x86 /tmp/i386 /tmp/bins.sh /tmp/.d /tmp/.ffaaxx
```

### 根本修复

```bash
# 封锁数据库端口
ufw deny 5432 && ufw deny 6379 && ufw --force enable

# watchdog 里数据库容器必须绑定 127.0.0.1
# 改：-p 5432:5432
# 为：-p 127.0.0.1:5432:5432
```

---

## 模式 B：前端容器 /tmp 可执行 + i386 矿机

**首次发现：** 2026-05-22 上午  
**攻击频率：** 中（需要先扫到开放的前端服务）

### 攻击链

```
前端容器（Next.js/Node）无 noexec
    ↓ 攻击脚本（可能通过 SSRF/XSS/npm 包）
写入 /tmp/bins.sh
    ↓ 执行
下载 /tmp/x86 或 /tmp/i386（针对 x86 架构的 XMRig）
    ↓ 运行
TTFB 从 200ms 暴增到 60s（容器 CPU 被占满，但服务没有崩）
```

### 指纹

```
文件路径：/tmp/bins.sh, /tmp/x86, /tmp/i386
症状：响应变慢（60s TTFB），但容器状态显示 running
特点：矿机在容器内运行，没有逃逸到宿主机
```

### 识别命令

```bash
# 检查前端容器 /tmp
docker exec 前端容器名 ls -la /tmp/

# 检查前端容器的 CPU 占用
docker stats 前端容器名 --no-stream
```

### 清除命令

```bash
# 重启容器（加上安全参数）
docker rm -f 前端容器名
docker run ... --read-only --tmpfs /tmp:rw,noexec,nosuid ... 前端镜像名
```

### 根本修复

前端容器启动参数必须包含：
```bash
--read-only \
--tmpfs /tmp:rw,noexec,nosuid \
--tmpfs /app/.next/cache:rw    # Next.js 项目额外需要
```

---

## 反思：四次攻击的升级路径

这是一个真实的攻防升级过程，记录在这里是为了理解攻击者的策略：

| 轮次 | 攻击者适应了什么 | 我们没想到什么 |
|------|----------------|--------------|
| 第1次 | 扫描 + 弱密码字典 | 端口暴露 = 被打只是时间问题 |
| 第2次 | 找到容器 /tmp 可写 | 容器隔离不代表安全 |
| 第3次 | 发现我只改密码没封端口 | 每次修复后，攻击者会再探测 |
| 第4次 | 守护进程已预先部署 | 清表面没用，要找根 |

**规律：** 攻击者的工具是自动化的，每次你没有彻底修复，他的扫描器就会在下次扫到时重新利用。

---

## 追加新攻击的模板

每次 `/vibe-incident` 处理完，把下面这个模板填写后追加到本文件：

```markdown
## 模式 X：[攻击名称]

**首次发现：** YYYY-MM-DD
**攻击频率：** 高/中/低

### 攻击链
[描述入侵路径]

### 指纹
文件路径：
进程名：
网络特征：

### 识别命令
[粘贴能快速识别的命令]

### 清除命令
[按顺序]

### 根本修复
[让这个入口永久关闭的方法]

### 和已知模式的不同点
[记录新发现，这是最有价值的部分]
```
