# 急救手册：发现服务器异常时怎么办

> 适用场景：服务器 CPU 异常高、学生反映系统慢、收到负载报警

---

## 第一步：先判断，再操作（2分钟）

```bash
# 看负载（2核机器正常应 < 1.0，> 4.0 就有问题）
uptime

# 看 CPU 占用最高的进程
ps aux --sort=-%cpu | head -10
```

**判断标准：**
- load > 核数×2，且有陌生进程 → 跳第二步
- 服务能访问但很慢 → 先看容器状态（跳第四步）
- SSH 连不上 → 先用 VNC/控制台连，参考「SSH 断了怎么办」

---

## 第二步：确认是否矿机（3分钟）

```bash
# 检查已知矿机文件路径
ls /dev/lib/ 2>/dev/null
ls -la /tmp/mysql /tmp/x86 /tmp/i386 2>/dev/null

# 检查矿池网络连接（关键：这个不会伪装）
ss -tnp | grep -E '45\.125\.66\.|45\.94\.31\.'

# 找已删除但仍在运行的进程（守护进程常用手法）
lsof | grep deleted | grep -vE '\.so\.|log|pipe|socket|anon_inode|memfd|docker|containerd|node|python'
```

**如果确认是矿机：不要只 kill 矿机进程本体，先找守护进程。**

---

## 第三步：按顺序清除（不要跳步骤）

### 3.1 先限速，买时间（可选，服务还要对外的话）
```bash
# 把矿机进程的 CPU 限制到 1 核以下，让服务器喘口气
# 先找矿机 PID
ps aux | grep -E 'softirq|ggjmamho|xmrig|/tmp/mysql' | grep -v grep
# cpulimit -p <PID> -l 10
```

### 3.2 找并 kill 守护进程（根节点）
```bash
# 找守护进程（关键步骤，跳过这步 kill 矿机没用）
lsof | grep deleted | grep -vE '\.so\.|log|pipe|socket|anon_inode|memfd'

# 找到进程名后 kill（例如 ggjmamho / rondo）
pkill -9 -f ggjmamho
pkill -9 -f rondo

# 也 kill 掉 lxd 用户的所有进程（矿机常以 lxd 用户运行）
pkill -9 -u lxd 2>/dev/null || true
```

### 3.3 Kill 矿机本体
```bash
pkill -9 -f softirq
pkill -9 -f xmrig
# 等 3 秒，确认没有重生
sleep 3
ps aux | grep -E 'softirq|xmrig|ggjmamho' | grep -v grep
```

### 3.4 删除恶意文件
```bash
rm -rf /dev/lib/
rm -f /tmp/mysql /tmp/x86 /tmp/i386 /tmp/.d /tmp/.ffaaxx /tmp/bins.sh
```

### 3.5 确认服务正常
```bash
docker ps
curl -sk https://你的域名/ | head -c 100
```

---

## 第四步：修漏洞（这步不做，明天再来一次）

### 必须做：封锁数据库端口
```bash
ufw deny 5432
ufw deny 6379
ufw deny 3306
ufw --force enable
```

### 必须做：检查 watchdog/启动脚本里的安全参数
```bash
# 找 watchdog 脚本
find /root /home -name '*.sh' | xargs grep -l 'docker run' 2>/dev/null

# 确认 frontend 容器的启动参数里有没有 noexec
grep -A20 'restart_frontend\|frontend' /root/exam_watchdog.sh | grep noexec
# 如果没有，加上：--read-only --tmpfs /tmp:rw,noexec,nosuid
```

### 必须做：确认数据库端口绑定到 127.0.0.1
```bash
# 看当前容器端口绑定
docker ps --format 'table {{.Names}}\t{{.Ports}}'
# postgres 应该显示 127.0.0.1:5432->5432/tcp，不能是 0.0.0.0:5432
```

---

## SSH 断了怎么办

**最可能的原因：iptables 规则把自己的端口封掉了**

1. 用 VPS 控制台的 VNC/远程控制登录
2. 运行：
   ```bash
   # 查当前 SSH 端口
   grep '^Port' /etc/ssh/sshd_config
   
   # 放行 SSH 端口（例如 49726）
   iptables -I INPUT 1 -p tcp --dport 49726 -j ACCEPT
   ufw allow 49726/tcp
   ```
3. 用新窗口测试 SSH 能连上
4. 保存规则：
   ```bash
   netfilter-persistent save
   ```

**绝对不要在单一连接里运行 `ufw disable` 或 `iptables -F`，除非你有 VNC 备用连接。**

---

## 事后复盘：填这个表

| 问题 | 答案 |
|------|------|
| 入侵入口是什么？ | |
| 守护进程叫什么名字？ | |
| 矿池地址是什么？ | |
| watchdog 脚本里哪个参数缺失？ | |
| 这次手工修复了什么？ | |
| 自动化脚本有没有同步更新？ | ← **最容易忘的一步** |

---

## 一键诊断（把这行发给 Claude）

```
我的服务器 CPU 异常，帮我诊断。
服务器信息：[公网IP或域名]，SSH端口：[端口]
运行结果：
$(uptime; ps aux --sort=-%cpu | head -8; ss -tnp | grep -v LISTEN; lsof 2>/dev/null | grep deleted | grep -vE '\.so\.|log|pipe|socket|anon_inode|memfd|docker|containerd|node' | head -10)
```
