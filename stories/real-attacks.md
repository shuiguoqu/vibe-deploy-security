# 真实攻击案例库

> 这些不是演示案例，是真实发生在一台 VPS 上的四次攻击，服务器运行着一个
> 信息技术老师给200名学生做的练题系统。服务器配置：2核4G，公网IP。
>
> 每次攻击的修复过程都有 Claude Code 全程参与，并且每次都揭示了上次没发现的漏洞。

---

## 攻击一：初次感染（2026-05-18）

### 发现方式
课间看手机监控，load average = 13.93（2核机器正常应为0.5）。
学生系统仍能正常访问，所以没有直接感知。

### 入侵路径
```
公网 5432 端口 + 密码 postgres/postgres
    → 攻击者通过 PostgreSQL SQL 执行系统命令
        → 下载 /tmp/mysql（XMRig 矿机）
            → 进程树：postgres(lxd) → init → init → /tmp/mysql
```

### 为什么 kill 了进程还会回来
矿机不是单进程，而是一个进程链：
- PID 262653: `/tmp/mysql`（矿机本体）
- PID 172400: `init`（中间层）
- PID 172356: `init`（watchdog层）

直接 kill 262653，172356 会在1秒内重新拉起。必须从根部斩断（kill 172356）。

### 当时的修复
1. kill 进程链根节点
2. rm /tmp/mysql
3. 改 PostgreSQL 密码
4. ❌ 没有封锁 5432 端口

### 留下的漏洞
5432 端口仍然对外暴露。改了密码没有封端口，就像换了锁但没把门关上。

---

## 攻击二：前端容器感染（2026-05-22 上午）

### 症状
TTFB（首字节时间）从正常的200ms暴增到60秒，学生页面加载极慢。

### 入侵路径
```
前端容器（Next.js）/tmp 目录可写可执行
    → 攻击者（可能通过网络爬虫/扫描器）上传 bins.sh
        → 执行 bins.sh → 下载 x86/i386（针对 i386 架构的矿机）
```

### 关键发现
前端容器没有 `--read-only` 和 `noexec`，攻击者可以在 `/tmp` 里自由写入并执行任意程序。

### 当时的修复
给前端容器加了 `--read-only --tmpfs /tmp:rw,noexec,nosuid`。

### 留下的漏洞
只修了手工运行的 docker 命令，**没有更新 watchdog 脚本**。

---

## 攻击三：第三次感染（2026-05-22 晚）

### 症状
load = 131，/dev/lib/softirq 进程在跑。

### 为什么修了还会被攻击
因为 PostgreSQL **5432 端口仍然暴露**（攻击一没有封端口）。
攻击者重新用数据库权限植入了新的矿机，路径换成了 `/dev/lib/softirq`（伪装成内核进程名）。

### 当时的修复
修改 docker-compose.yml，把 5432 改为 `127.0.0.1:5432:5432`。

### 留下的漏洞
**watchdog.sh 没有更新**。watchdog 5分钟重启一次容器，重启时用的是旧命令（没有 noexec），
等于每5分钟自动恢复漏洞环境。攻击者的自动扫描器立刻重新感染。

---

## 攻击四：守护进程持久化（2026-05-23）

### 症状
load = 51，运行了三天的矿机没有彻底清理干净。

### 入侵路径（最终还原完整链条）
```
PostgreSQL 5432 公网+弱密码（攻击一种下的根）
    → ggjmamho 守护进程（/dev/lib/ggjmamho，进程名 rondo）
        → 持续下载并重启 /dev/lib/softirq（矿机本体，XMRig RandomX）
            → 连接矿池 45.125.66.100:444，矿工账号 react
```

### 关键发现：持久化的真正原因

用常规 ps 查不到 ggjmamho，因为它将自己的文件删除后继续运行（进程名伪装为 rondo）。

找到它的命令：
```bash
lsof | grep deleted | grep -v '.so'
```

输出：
```
rondo  4454  root  txt  REG  ...  /dev/lib/ggjmamho (deleted)
```

**ggjmamho 的作用：** 不是矿机本身，而是矿机的"保姆"——softirq 被 kill 或删除后，
它会自动重新下载并启动。只要 ggjmamho 存在，softirq 永远杀不死。

### 为什么 watchdog 反而帮了攻击者
watchdog 每5分钟检测容器状态，一旦前端容器崩溃（被矿机占满内存 OOM kill），
就用旧命令（没有 noexec）重新启动。重启后攻击者的扫描器立刻发现 /tmp 可写，重新注入。

循环：矿机 → OOM → watchdog 重启 → 无 noexec → 立刻再次感染。

### 完整修复清单（终于彻底）

1. **kill ggjmamho（守护进程）**
   ```bash
   pkill -9 -f ggjmamho
   pkill -9 -f rondo
   ```

2. **kill 矿机本体**
   ```bash
   pkill -9 -f softirq
   rm -rf /dev/lib/
   ```

3. **锁定 lxd 用户**（Docker UID 映射让 lxd 用户=容器内 postgres 用户）
   ```bash
   usermod -s /usr/sbin/nologin lxd
   passwd -l lxd
   ```

4. **移除 snap lxd**
   ```bash
   snap remove lxd
   ```

5. **更新 watchdog.sh**，确保 frontend 容器包含所有安全参数：
   ```bash
   --read-only --tmpfs /tmp:rw,noexec,nosuid --tmpfs /app/.next/cache:rw
   ```

6. **UFW 封锁数据库端口**
   ```bash
   ufw deny 5432
   ufw deny 6379
   ```

7. **安装 iptables-persistent** 确保规则重启后不丢失
   ```bash
   apt install -y iptables-persistent
   netfilter-persistent save
   ```

---

## 攻击者信息

| 项目 | 详情 |
|------|------|
| 矿池地址 | 45.125.66.100:444 和 45.94.31.89:443 |
| 矿工账号 | react |
| 矿机类型 | XMRig RandomX（门罗币） |
| 守护进程 | ggjmamho（进程名 rondo） |
| 矿机本体 | softirq（进程名伪装为内核线程） |
| 备用矿机 | /tmp/x86, /tmp/i386（i386架构） |

---

## 核心教训：修了现场，没修制度

| 次数 | 修了什么 | 没修什么 |
|------|---------|---------|
| 第一次 | 杀进程+改密码 | 没封 5432 端口 |
| 第二次 | 加了 noexec | 没更新 watchdog |
| 第三次 | 封了 5432 端口 | 没更新 watchdog（noexec 没加进去） |
| 第四次 | 找到了守护进程 | 完整修复（但花了3天） |

**最核心的一条原则：**
> 手工修改了任何东西之后，立刻问自己：
> 「有没有自动化脚本会在下次重启时把这个改动覆盖掉？」

---

## 诊断速查

当你怀疑服务器被攻击时，按这个顺序排查：

```bash
# 1. 看负载
uptime

# 2. 看 CPU 占用前几的进程
ps aux --sort=-%cpu | head -10

# 3. 找已删除但仍在运行的文件（矿机常用手法）
lsof | grep deleted | grep -v '.so'

# 4. 找 /dev/lib（已知矿机存放目录）
ls -la /dev/lib/ 2>/dev/null

# 5. 找矿池连接
ss -tnp | grep -E '45\.125|45\.94'

# 6. 检查 lxd 用户进程
ps aux | grep ^lxd

# 7. 检查 watchdog 脚本是否有 noexec
grep -i 'noexec\|read.only' /root/watchdog.sh 2>/dev/null
```
