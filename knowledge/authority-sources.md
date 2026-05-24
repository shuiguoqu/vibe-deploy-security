# 权威来源完整索引

> 本文件列出 vibe-deploy-security-skills 每条规则对应的权威来源，用于核实建议的依据。

---

## 端口绑定安全

**规则：数据库容器必须用 `-p 127.0.0.1:PORT:PORT`，不能用 `-p PORT:PORT`**

- [Docker 官方文档 — Published ports](https://docs.docker.com/engine/network/#published-ports)
  > "By default, when you publish a port, Docker creates a firewall rule that maps a port on the host to a container port. This can expose your container to the internet unintentionally."
- 关键摘要：`-p 5432:5432` 默认绑定到 `0.0.0.0`，意味着任何可以访问该主机的人都能访问该端口。`-p 127.0.0.1:5432:5432` 将访问限制为本地连接。

---

## 容器文件系统安全

**规则：面向公网的容器必须加 `--read-only --tmpfs /tmp:rw,noexec,nosuid`**

- [OWASP Docker Security Cheat Sheet — Filesystem restrictions](https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html)
  > "Use read-only filesystem. This can prevent malicious processes from writing back-doors or modifying the application."
  > "Use --tmpfs for writable areas: mount /tmp with noexec to prevent execution of uploaded binaries."
- 关键摘要：攻击者利用可写可执行的 `/tmp` 上传矿机二进制文件并直接执行。`noexec` 选项阻止这种攻击路径。

---

## no-new-privileges（进阶）

**规则：添加 `--security-opt no-new-privileges` 防止容器进程提权**

- [CIS Docker Benchmark v1.6.0 — 5.4 Ensure that privileged containers are not used](https://docs.docker.com/dhi/core-concepts/cis/)
- [OWASP Docker Security Cheat Sheet — Linux Security Modules](https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html)
  > "no-new-privileges: Ensure that the container process cannot gain additional privileges."
- 关键摘要：防止容器内进程通过 `setuid` 二进制文件或内核漏洞提升权限。

---

## UFW 与 Docker iptables 冲突

**规则：仅靠 UFW `deny PORT` 不足以阻止 Docker 暴露的端口；必须双重防护**

- [Baeldung — Docker Container's Published Port Ignoring UFW Rules](https://www.baeldung.com/linux/docker-container-published-port-ignoring-ufw-rules)
  > "Docker directly modifies iptables rules, which are evaluated before UFW rules."
- [Docker 官方文档 — Docker and iptables](https://docs.docker.com/engine/network/packet-filtering-firewalls/)
  > "On Linux, Docker manipulates iptables rules to provide network isolation."
- 关键摘要：UFW 规则在 `INPUT` 链中，而 Docker 规则在 `DOCKER` 链中，位于 `FORWARD` 阶段。Docker 绕过 UFW，直接在 `DOCKER-USER` 和 `DOCKER` 链中写入规则。**正确方案：端口绑定 127.0.0.1（阻止到达 Docker）+ UFW deny（纵深防御）。**

---

## Rootless Docker（进阶）

**规则：生产环境考虑使用 Rootless Docker，避免 root 权限运行 Docker 守护进程**

- [Docker 官方文档 — Rootless mode](https://docs.docker.com/engine/security/rootless/)
  > "Rootless mode allows running the Docker daemon and containers as a non-root user to mitigate potential vulnerabilities in the daemon and the container runtime."
- 关键摘要：如果攻击者突破容器，Rootless 模式限制了他们在宿主机上的操作权限。

---

## SSH 加固

**规则：禁用密码登录（`PasswordAuthentication no`），改用密钥；修改默认端口 22**

- [OpenSSH 官方文档 — sshd_config](https://man.openbsd.org/sshd_config)
- [CIS Benchmarks for Linux — SSH configuration](https://www.cisecurity.org/cis-benchmarks)
  > "Ensure SSH PasswordAuthentication is disabled"
  > "Ensure SSH default port is not 22"
- 关键摘要：SSH 默认端口 22 是互联网上被自动扫描最频繁的端口。弱密码 SSH 是最常见的入侵向量之一。

---

## 守护进程检测技术

**规则：`lsof | grep deleted` 是发现隐藏守护进程的关键命令**

- 原理：攻击者的守护进程在启动后删除自身的磁盘文件，但进程仍在运行（文件描述符还开着）。`lsof` 列出所有打开的文件描述符，`grep deleted` 过滤出已删除但仍被进程持有的条目。
- 参考：Linux `/proc/[pid]/exe` 机制 — 进程的可执行文件路径，即使源文件已删除仍可通过 `/proc` 访问。
- 实战命令：
  ```bash
  lsof 2>/dev/null | grep deleted | grep -vE '\.so\.|log|pipe|socket|docker|node|python'
  ```

---

## fail2ban

**规则：安装 fail2ban 自动封禁暴力破解 SSH 的 IP**

- [fail2ban 官方文档](https://github.com/fail2ban/fail2ban)
- 关键摘要：自动监控 `/var/log/auth.log`，对连续登录失败的 IP 添加 iptables 封禁规则，默认封禁 10 分钟。

---

## iptables-persistent 风险

**规则：不要混用 `iptables -F` 和 UFW，可能导致 SSH 断连**

- 参考：已知问题 — `iptables-persistent` 在保存规则时可能记录损坏状态，重启后恢复损坏规则，导致所有连接被拒绝，包括 SSH。
- 安全操作顺序：
  1. 先通过服务商 VNC/控制台建立备用连接
  2. 修改 UFW/iptables 规则
  3. 在新窗口测试 SSH 连接
  4. 确认成功后再关闭旧连接
