# vibe-deploy-security：完整架构设计

## 核心定位

**一个普通人从"AI 帮我写了个项目"到"跑在服务器上不被攻击"的全程导航系统。**

不是安全工具箱。是陪伴者。

---

## 用户旅程地图

```
阶段 0：立项        阶段 1：开发        阶段 2：部署        阶段 3：运行中      阶段 4：被攻击后
─────────────────────────────────────────────────────────────────────────────────────────
"我要做一个         "代码差不多了，     "我要把它放到       "跑起来了，         "服务器好慢，
 小工具/系统"        准备部署"           VPS 上"             偶尔有点慢"          是不是被攻击了？"

    ↓                    ↓                    ↓                    ↓                    ↓
/vibe-arch          /vibe-security       /vibe-deploy         /vibe-monitor        /vibe-incident
(架构安全设计)      (部署前审查)         (SSH上去帮我部署)    (持续监控+报警)      (急救+溯源+加固)
```

---

## 五个 Skill 的职责边界

### `/vibe-arch` — 架构阶段安全设计
**触发时机：** 用户说"我想做一个 XX 系统，用 XX 技术栈"  
**做什么：** 在架构图里直接标注安全风险，而不是等上线后再说  
**核心产出：**
- 数据库该不该暴露端口（根据架构决定）
- 哪些容器对外、哪些只对内
- 需要什么监控、报警机制
- 生成项目专属的 `security-baseline.md`（后续所有 skill 的参照）

---

### `/vibe-security` — 部署前审查（现有，升级）
**触发时机：** 代码写完，准备第一次部署  
**做什么：** 扫描实际配置文件，对照 `security-baseline.md`  
**核心产出：**
- 🔴/🟡/🟢 优先级修复清单
- 直接可执行的修复命令
- 生成 `deploy-checklist.md`（本次部署的具体清单）

---

### `/vibe-deploy` — AI 辅助部署（新增，核心）
**触发时机：** 用户说"帮我部署到服务器"，提供 SSH 信息  
**做什么：** Claude 通过 SSH 实际操作服务器，按安全流程部署  
**核心流程：**
```
连接服务器 → 运行 vps-first-setup.sh → 
传输代码 → 构建镜像（含安全参数）→ 
运行 scan.sh 验证 → 部署监控脚本 → 
生成 watchdog.sh（含所有安全参数）→ 验收测试
```
**关键约束：** 每一步操作前告知用户，SSH 相关操作必须先确认备用连接

---

### `/vibe-monitor` — 运行期监控（新增）
**触发时机：** 项目上线后，用户想配置持续监控  
**做什么：** 安装并配置 monitor.sh + 报警渠道  
**核心产出：**
- 配置好的 cron 任务
- 飞书/Telegram 报警测试通过
- 生成 `runbook.md`（异常时人工处理手册）

---

### `/vibe-incident` — 安全事件响应（新增，最有价值）
**触发时机：** 服务器异常、CPU 高、收到报警  
**做什么：** 急救 + 溯源 + 修复 + 加固  
**核心流程：**
```
确认症状 → 对照 real-attacks.md 匹配已知攻击模式 →
定位守护进程（lsof | grep deleted）→
按顺序清除（守护进程→本体→文件）→
找根因（哪个端口/参数导致的）→
修复根因 + 更新 watchdog →
验证修复有效 →
更新 real-attacks.md（把这次攻击加进去）
```

---

## 知识库结构（所有 skill 共享）

```
knowledge/
├── attack-patterns.md    ← 已知攻击模式库（持续更新）
├── fix-recipes.md        ← 修复方案库（按攻击类型索引）
└── threat-feed.md        ← 最新威胁情报（定期更新）
```

**设计原则：** 每次 `/vibe-incident` 处理完一次攻击，自动提示用户更新 `attack-patterns.md`。
这样 skill 会随着真实攻击经历越来越聪明。

---

## 与现有文件的映射

| 现有文件 | 归属 Skill | 状态 |
|---------|-----------|------|
| skill/skill.md | /vibe-security | 升级 |
| checklist/pre-deploy.md | /vibe-security | 保留 |
| checklist/emergency-response.md | /vibe-incident | 保留 |
| detectors/scan.sh | /vibe-security + /vibe-deploy | 保留 |
| alerts/monitor.sh | /vibe-monitor | 保留 |
| hardening/vps-first-setup.sh | /vibe-deploy | 保留 |
| stories/real-attacks.md | /vibe-incident 知识库 | 升级为 attack-patterns.md |

---

## 用户安装和使用方式

### 方式一：Claude Code skill（主推）
```bash
# 克隆到本地
git clone https://github.com/shuiguoqu/vibe-deploy-security-skills ~/.claude/skills/vibe-deploy

# 在 Claude Code 里使用
/vibe-arch    # 立项时
/vibe-security # 部署前
/vibe-deploy  # 部署时
/vibe-incident # 被攻击时
```

### 方式二：standalone 脚本（无需 Claude Code）
```bash
# 快速扫描
bash <(curl -fsSL https://raw.githubusercontent.com/.../detectors/scan.sh)

# 新 VPS 加固
bash <(curl -fsSL https://raw.githubusercontent.com/.../hardening/vps-first-setup.sh) --ssh-port 49726
```

### 方式三：公众号文章 + 扫码安装
每篇公众号文章对应一个使用场景，文末附安装命令。
