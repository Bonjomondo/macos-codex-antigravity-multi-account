# macOS Codex & Antigravity 2.x 双模多账号管理方案（双开并行 + 单实例切换）

在 **同一个 macOS 系统用户** 下同时支持两种可随时在设置中切换的多账号工作模式（Codex 桌面端 + Google Antigravity 2.x 桌面端）：

- **模式 A：`双开并行模式`（`dual`，默认）** — `Codex 1/2.app` + `Antigravity 1/2.app` 同屏双号同时在线，分别消耗各自额度，内置启动前自动同步、退出静默补齐、悬浮球一键双向同步与活跃任务防误杀守卫。
- **模式 B：`单实例切换模式`（`switcher`，参考 [`liuzhao1225/codex-account-switcher`](https://github.com/liuzhao1225/codex-account-switcher)）** — 平时只开一个 Codex 与一个 Antigravity，共享同一份 `~/.codex` 与 `~/.gemini`（**零同步、零重复记录**），点击账号即可安全原子切号、校验身份并自动回滚，支持实时 5h/7d 额度条、ChatGPT 订阅到期/续费状态与 Antigravity 双槽位钥匙串（`antigravity` / `antigravity-unified`）。
- **主实例零侵入 & 零依赖**：兼容 macOS 原生 `/usr/bin/python3`（3.9+）与 Xcode Command Line Tools `swiftc`，无任何第三方包依赖；原生安装的主程序与主钥匙串全程受原子回滚保护，随时可回滚卸载。

---

## 目录

1. [为什么简单双开会失效？（实机踩坑总结）](#1-为什么简单双开会失效实机踩坑总结)
2. [整体隔离架构](#2-整体隔离架构)
3. [前置条件与安装](#3-前置条件与安装)
4. [阶段一：部署 Codex 双开](#4-阶段一部署-codex-双开)
5. [阶段二：部署 Antigravity 2.x 双开](#5-阶段二部署-antigravity-2x-双开)
6. [双向增量同步、启动前自动同步与原生悬浮按钮](#6-双向增量同步启动前自动同步与原生悬浮按钮)
7. [单实例切换模式（`ai-switcher` + v2.0.0 设置切换）](#7-单实例切换模式ai-switcher--v200-设置切换)
8. [多实例并行防踩踏协作规范](#8-多实例并行防踩踏协作规范)
9. [上线验收清单（8 项实测）](#9-上线验收清单8-项实测)
10. [常见问题与卸载回滚](#10-常见问题与卸载回滚)

---

## 1. 为什么简单双开会失效？（实机踩坑总结）

在 macOS 上直接 `open -n` 或只传 `--user-data-dir` 会踩到以下 6 个真实陷阱，本仓库脚本已全部针对性规避：

| 问题 | 根因 | 本方案解法 |
| :--- | :--- | :--- |
| **Codex 找不到 `Codex.app`** | 许多 Mac 上 Codex 桌面端实际打包在 `/Applications/ChatGPT.app`（`CFBundleIdentifier = com.openai.codex`） | 通过 Bundle ID 自动识别 `Codex.app` 或 `ChatGPT.app`，支持 `CODEX_APP_PATH` 覆盖 |
| **Codex 副实例 MCP 误写主目录** | `~/.codex/config.toml` 中内置 `node_repl` 的 `CODEX_HOME` 与 `notify` 路径写死了绝对主路径 | 同步配置时剥离硬编码主路径与内置 MCP，由副实例登录后按自身 `CODEX_HOME` 自动生成 |
| **Codex 历史会话归属漏绑** | 部分早期会话未写 `thread-project-assignments`，或绑定了云端项目/异号 `creator_user_id` | 过滤云端绑定项目后，自动按 `cwd` 前缀匹配回挂载到对应左侧项目，支持可选重绑异号历史 |
| **Antigravity 只加 `--user-data-dir` 仍串号** | Antigravity 2.x 后端 `language_server` / Daemon 与 OAuth 读的是 `$HOME/.gemini` 与 macOS Keychain | 四层联动隔离：`HOME` + `--user-data-dir` + 私有钥匙串 + 无 `CFBundleURLTypes` 轻量启动器 |
| **Antigravity 副钥匙串命名 `login.keychain-db` 报 `rc=51` 失败** | macOS `securityd` 对 `login.keychain-db` 有特殊系统槽位绑定，在未切换系统用户下创建同名文件会导致 `SecKeychainUnlock` 密码校验报错 | 副钥匙串改用独立命名 `agy-profile-<id>.keychain-db`，所有 `security` 命令严格关在 `HOME=~/.ag-profile-<id>` 子进程内执行，主系统偏好 `com.apple.security.plist` 零写入 |
| **直接软链 Skills 导致并发写冲突** | 多 Agent 同时更新/安装技能或修改 `.env` 会互相污染 | 使用 APFS Copy-on-Write（`cp -cR`）解引用克隆为独立实目录，并过滤 `.env`/私钥文件 |

---

## 2. 整体隔离架构

| 实例 | 启动器 | 状态 / HOME 隔离目录 | GUI 数据目录 (`--user-data-dir`) | 认证凭证位置 |
| :--- | :--- | :--- | :--- | :--- |
| **Codex 主号** | 原有 `ChatGPT.app` / `Codex.app` | `~/.codex`（只读不动） | `~/Library/Application Support/Codex` | `~/.codex/auth.json` |
| **Codex 副号** | `~/Applications/Codex 2.app` | `~/.codex-2` | `~/Library/Application Support/Codex-2` | `~/.codex-2/auth.json` |
| **Antigravity 主号** | 原有 `/Applications/Antigravity.app` | `~`（`~/.gemini`，只读不动） | `~/Library/Application Support/Antigravity` | `~/Library/Keychains/login.keychain-db` |
| **Antigravity 副号** | `~/Applications/Antigravity 2.app` | `~/.ag-profile-2` | `~/.ag-profile-2/Library/Application Support/Antigravity` | `~/.ag-profile-2/Library/Keychains/agy-profile-2.keychain-db` |

> **关键设计原则**：
> 1. 所有操作与备份统一收敛在 `~/.ai-profiles/`（权限 `0700`）。
> 2. 永远 **一账号一目录**：不要在两个实例登录同一个 OpenAI 或同一个 Google 账号，否则 Refresh Token 轮换会让先刷新的实例把另一个挤下线。
> 3. **永远先停副实例再做增量同步**：两个脚本均内置基于 Electron `SingletonLock` 活体 PID 检测（Antigravity 额外检测专属 Daemon Hub 进程），副实例运行中会直接拒绝写库，防止 SQLite WAL 损坏。

---

## 3. 前置条件与安装

### 环境要求
- macOS（推荐 APFS 文件系统，macOS 14+ 支持原生 v2.0.0 双模 SwiftUI 助手，Apple Silicon / Intel 均可）
- Python **3.9+**（已内置纯 Python TOML fallback，兼容 macOS 自带 `/usr/bin/python3`）
- （可选，编译 `AI Profiles Sync.app` v2.0.0）Xcode Command Line Tools（`xcode-select --install`）
- 已安装 Codex 桌面端（`com.openai.codex`）和/或 Google Antigravity 桌面端（`com.google.antigravity`）

### 安装步骤

```bash
git clone https://github.com/Bonjomondo/macos-codex-antigravity-multi-account.git
cd macos-codex-antigravity-multi-account

# 审查脚本内容后执行安装（安装 codex-profile / agy-profile / ai-switcher 到 ~/.ai-profiles/bin 并软链至 ~/.local/bin，无需 sudo）
chmod +x install.sh
./install.sh

# 如需一并编译并启用原生双模菜单栏/悬浮球助手 v2.0.0（开机自启）：
./install.sh --with-sync-app
```

确保 `~/.local/bin` 在你的 `PATH` 中（如未添加，可写入 `~/.zshrc`）：

```bash
export PATH="$HOME/.local/bin:$PATH"
```

---

## 4. 阶段一：部署 Codex 双开

### 4.1 初始化并启动 `Codex 2`

```bash
# 1. 备份主实例非敏感配置，初始化 ~/.codex-2、迁移纯本地项目、APFS 克隆 Skills 并生成 ~/Applications/Codex 2.app
codex-profile init 2

# 2. 启动 Codex 2（也可在 Finder / Spotlight 直接打开 ~/Applications/Codex 2.app）
codex-profile launch 2
```

### 4.2 登录第 2 个 OpenAI 账号并体检

1. 在弹出的 **Codex 2** 窗口中登录你的**第 2 个 OpenAI 账号**。
2. 运行只读隔离体检，确认两个实例账号哈希完全不同、`config.toml` 无主目录残留：

```bash
codex-profile verify 2
```

### 4.3 （可选）迁移 Codex 历史会话记录

`init` 默认只迁移项目文件夹与 Skills，不迁移历史对话。如需把本地历史记录同步进 `Codex 2`：

```bash
# 先安全停止 Codex 2（不会影响主实例）
codex-profile stop 2

# 方案 A：仅导入当前副账号自己及早期未绑定账号的本地会话
codex-profile sync 2 --only history

# 方案 B：若你想先小批量试点 2 条会话测试续聊隔离
codex-profile sync 2 --only history --limit 2

# 方案 C：如果你之前在主窗口频繁切过号，希望把主实例全部本地历史一并重绑并同步过来
codex-profile sync 2 --only history --rebind-all-accounts

# 重新拉起并体检
codex-profile launch 2
codex-profile verify 2
```

**历史同步安全机制**：
- 同步前自动使用 SQLite `backup()` 对副实例做一致备份（保存在 `~/.ai-profiles/backups/`）。
- 主实例采用在线非阻塞 `sqlite3.backup()` 快照读取，自动跳过 `inProgress` 运行中会话。
- 按 `turn_id` 序列做四态比对：一致跳过、副实例超前则保护不覆盖、主实例单向追加则快进、**双边分叉则保留副实例原会话并将主实例分支另存为 `[主实例分叉]`**。

---

## 5. 阶段二：部署 Antigravity 2.x 双开

### 5.1 先做无敏感测试钥匙串验证（强烈建议）

在写入任何真实 Google 登录凭证前，先验证隔离 `HOME` 下的钥匙串读写是否 100% 不污染主用户：

```bash
agy-profile test-keychain 2
```

通过标志：
- `Isolated HOME default-keychain` 指向 `~/.ag-profile-2/Library/Keychains/agy-profile-2.keychain-db`；
- 探针条目写入/读取成功，且主用户下 `security find-generic-password` 不可见；
- 主用户 `~/Library/Preferences/com.apple.security.plist` 未被污染，主用户 `login.keychain-db` 字节大小与纳秒级修改时间完全不变。

### 5.2 初始化并启动 `Antigravity 2`

```bash
# 1. 初始化 ~/.ag-profile-2，迁移项目、APFS 克隆 Skills/Plugins、生成 ~/Applications/Antigravity 2.app
agy-profile init 2

# 2. 启动 Antigravity 2
agy-profile launch 2
```

### 5.3 登录第 2 个 Google 账号与实测校验

1. 点击 **Antigravity 2** 中的 **Sign in**，在浏览器中选择你的**第 2 个 Google 个人账号**完成 OAuth 授权。
   > **关于 `antigravity://` URL Scheme 回调的提示**：
   > - 如果授权走本地 `127.0.0.1` 端口回调，会直接回到 **Antigravity 2** 窗口；
   > - 如果你的版本弹出系统 `antigravity://` 协议且默认唤起了主窗口，可复制页面上的授权码/回调链接粘贴回副窗口，或在主窗口空闲时短暂退出主窗口完成这**唯一一次**首次登录（登录态持久保存在副钥匙串中，后续双开重启与自动刷新不再走浏览器回调）。
2. 登录成功并发起一次测试对话后，运行多层隔离审计：

```bash
agy-profile verify 2
```

确认输出包含：
- 主实例与副实例各自拥有独立的 Active Daemon Hub 端口与 PID，且 `installation_id` 不同；
- `Profile keychain service names` 中出现 `'gemini'`，而主用户的钥匙串列表与 `com.apple.security.plist` 保持原样未变。

### 5.4 （可选）迁移 Antigravity 历史会话与脑图

```bash
agy-profile stop 2
agy-profile sync 2 --only history
agy-profile launch 2
agy-profile verify 2
```

该命令会自动跳过主实例当前活跃（非 `CASCADE_RUN_STATUS_IDLE` 或带 `.db-wal`）的对话，将已空闲会话的 `.db`、`.pbtxt` 注释、`brain/` Artifacts 目录及 `conversations_fts` 全文索引写隔离克隆到 `~/.ag-profile-2`，并自动按 Protobuf 格式重建 `agyhub_summaries_proto.pb`。

---

## 6. 双向增量同步、启动前自动同步与原生悬浮按钮

为了在**严格保持账号与数据库隔离**的前提下实现接近无感的记录互通，工具链提供三层互补同步机制（全链路内置**活跃 Agent 任务防误杀守卫**、**APFS 秒级 CoW 滚动备份**、以及**会话分叉防覆盖保护**）：

### 6.1 启动前自动同步（无论先开主号还是先开副号）

`init` / `refresh-launcher` 会同时在 `~/Applications/` 生成主、副两对轻量启动器（均不修改 `/Applications/*.app` 原版包体与签名）：

- **`Codex 2.app` / `Antigravity 2.app`**：启动副号前自动执行 `<50ms` 差量快检；若有主号新空闲记录/新项目，先用只读快照拉取 `主 → 副` 再启动（**不影响正在运行的主号**）。
- **`Codex 1.app` / `Antigravity 1.app`**：启动主号前自动执行 `<50ms` 差量快检；若有副号新空闲记录/新项目，先用只读快照拉取 `副 → 主` 再拉起原版主程序（**不影响正在运行的副号**）。

### 6.2 原生 macOS 悬浮同步按钮 & 菜单栏助手（`AI Profiles Sync.app`）

提供纯原生 Swift 编译的轻量级悬浮同步助手（`<300KB`、零外部依赖，支持开机自启）：

```bash
# 编译、签名并加入开机登录项（LaunchAgent）
bash ~/.ai-profiles/src/build-sync-app.sh --enable-login-item
```

- **可拖拽/贴边迷你悬浮胶囊 + 顶部菜单栏图标**：实时显示 Codex 与 Antigravity 的待同步差量；点击弹出确认气泡，可一键执行「双向同步全部」「仅双向同步 Codex / Antigravity」或「主→副（不重启主号）」。
- **活跃任务保护守卫**：检测到任意一侧存在正在运行的 Agent 任务（Codex `inProgress` 或 Antigravity `CASCADE_RUN_STATUS_RUNNING`）时自动禁用该侧双向重启，绝不掐断正在执行的任务。
- **退出应用静默补齐**：监听 `NSWorkspace` 退出事件；当你 `Cmd+Q` 退出某一边且另一边未运行时，后台自动把退出侧的新空闲记录静默同步到未运行侧。

### 6.3 CLI 命令参考（双向 / 单向 / 差量查询）

```bash
# 极速只读查看运行状态、活跃任务与双向待同步条数（支持 --json）
codex-profile status 2
agy-profile status 2

# 一键双向同步（自动检查活跃任务 → 优雅停启 → APFS CoW 备份 → 双向合并 → 自动恢复原窗口）
codex-profile sync 2 --bidirectional --auto-restart
agy-profile sync 2 --bidirectional --auto-restart

# 单向同步（主 → 副，不打断运行中的主号）
codex-profile sync 2 --direction primary-to-profile --include-history --auto-restart
agy-profile sync 2 --direction primary-to-profile --include-history --auto-restart

# 重建 1.app / 2.app 启动器（包含启动前自动同步与代理桥接）
codex-profile refresh-launcher 2
agy-profile refresh-launcher 2

# 仅同步单项（projects / skills / config）
codex-profile sync 2 --only skills
agy-profile sync 2 --only skills
```

> **完整同步说明**：
> - **Codex 跨账号自动重绑**：同步本地副本时默认自动将 `creator_user_id` 规范为目标侧当前登录账号（避免主副不同账号互看时被过滤跳过；如需严格按原账号过滤可加 `--strict-same-account`）。
> - **Antigravity 完整子对话克隆**：自动同步 `conversation_summaries`、忽略 0 字节残留 `.db-wal` 误判，并递归克隆 `conversation_parents` 中的子 Agent 嵌套对话 `.db` 与 `brain/` 目录，同时跳过各实例自动生成的虚拟 Sidecar 项目。
> - **路径别名映射**：如果你在 Codex 中重命名或移动过旧项目目录，可在 `~/.ai-profiles/project-aliases.json` 添加路径别名映射：
> ```json
> [
>   {
>     "old_path": "~/Downloads/my-project-old-name",
>     "project_id": "<目标项目的 legacy UUID>"
>   }
> ]
> ```

---

## 7. 单实例切换模式（`ai-switcher` + v2.0.0 设置切换）

参考 [`liuzhao1225/codex-account-switcher`](https://github.com/liuzhao1225/codex-account-switcher) 实现，支持在同一桌面助手（`AI Profiles Sync.app` v2.0.0）中随时在 **双开并行 (`dual`)** 与 **单实例切换 (`switcher`)** 两种模式间无损切换。

### 7.1 两种模式对比

| 维度 | `dual`（双开并行模式） | `switcher`（单实例切换模式） |
| :--- | :--- | :--- |
| **同时在线** | 两个账号同时在线（`1.app` / `2.app`） | 单实例运行（只用主程序） |
| **项目与对话** | 需启动前自动同步或一键双向同步 | 共享同一份 `~/.codex` / `~/.gemini`，**零同步零重复** |
| **账号切换** | 无需切换 | 优雅停启 + 原子替换凭据 + 身份回读校验 + 失败自动回滚 |
| **实时额度** | 主/副号 5h/7d 紧凑额度条 | 完整 5h/7d 进度条、reset 倒计时、点数、ChatGPT 订阅到期/续费/欠费、AGY Gemini/Claude 分组额度 |
| **模式切换** | 点击顶部模式胶囊或「设置 → 运行模式」，原 `~/.codex-2` / `~/.ag-profile-2` 完整保留，随时可切回 | 同左 |

> 处于 `switcher` 模式时，`codex-profile` 与 `agy-profile` 会自动跳过启动前自动同步（避免单实例模式下产生无意义同步），且不会触碰双开副目录。

### 7.2 桌面助手 v2.0.0 主要功能

- **顶部一键切模式 + 设置页分段切换**：切换至 `switcher` 前可勾选「先将副号新记录同步回主号」与「自动关闭副号窗口」，并自动无损导入已有主副号凭据（**无需重新登录**）。
- **实时配额与订阅展示**：
  - Codex：通过隔离临时 `CODEX_HOME` 调用本地 `codex app-server`（`account/rateLimits/read`）读取实时 5h/7d 额度与 reset credits；通过 macOS 原生 `/usr/bin/curl --config -`（凭据经 stdin 传递，不暴露在 `argv`）查询 ChatGPT 订阅到期日、自动续费与欠费状态。
  - Antigravity：通过隔离临时 `HOME` + `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1` 调用 `agy usage --json`（零钥匙串污染），**同时兼容标准 `antigravity` 与统一登录 `antigravity-unified` 两个钥匙串槽位**。
- **管理账号与设置**：隔离浏览器 OAuth 新增登录、登记当前登录、备注编辑、排序、删除；可配置菜单栏显示剩余 `%`、额度窗口（`5h` / `7d`）、列表可见行数（`3` / `5` / `8`）、AGY 切号范围（`桌面端 + CLI` 或 `仅 CLI`）、低额度通知阈值、以及即将到期 Codex reset credit 自动消费开关。
- **安全与权限边界**：凭据保险库位于 `~/.ai-profiles/switcher/`（目录 `0700`、凭据文件 `0600`），写入系统钥匙串全程通过 `/usr/bin/security -i` stdin；切换前拦截活跃任务，身份回读不一致自动回滚全部槽位。

### 7.3 `ai-switcher` CLI 参考

```bash
# 查看或切换运行模式（dual | switcher）
ai-switcher mode
ai-switcher mode switcher
ai-switcher mode dual

# 无损导入现有主/副号凭据到保险库（零重登）
ai-switcher seed 2

# 查看当前模式、运行状态、活跃任务与全部账号缓存额度
ai-switcher status

# 刷新实时 5h/7d 额度与 ChatGPT 订阅状态（也可加 --dual 仅刷新双开主副号）
ai-switcher usage
ai-switcher usage --dual --profile 2

# 隔离浏览器登录新增账号 / 登记当前登录 / 原子切换（AGY 可加 --cli-only 仅切 CLI 与钥匙串）
ai-switcher add codex
ai-switcher add antigravity
ai-switcher register-current codex
ai-switcher switch codex <account-id>
ai-switcher switch antigravity <account-id> --cli-only

# 备注、排序与移除
ai-switcher note <account-id> "主力号"
ai-switcher move <account-id> up
ai-switcher remove <account-id>

# 读取或修改统一设置（持久化于 ~/.ai-profiles/settings.json）
ai-switcher settings
ai-switcher settings --set statusBarUsageWindow='"weekly"'
```

---

## 8. 多实例并行防踩踏协作规范

四个实例同时访问同一份本地源码时，建议配合以下工程实践：

1. **同一套项目规范（`AGENTS.md`）**：在项目根目录维护 `AGENTS.md`（Codex 与 Antigravity 均原生自动加载），避免规则漂移。
2. **跨账号/跨工具任务交接（`docs/HANDOFF.md`）**：某个账号额度耗尽或需要换模型时，让当前 Agent 更新 `docs/HANDOFF.md`（记录当前分支、已改文件、下一步待办），另一个实例直接读取继续。
3. **并行写代码必开 Git Worktree**：
   - **一写一审 / 排查日志**：直接打开同一项目主目录；
   - **两个 Agent 同时修改代码**：在 Codex 或 Antigravity 新建任务时选择 **Worktree** 模式，或手动执行 `git worktree add ../proj-feat-b -b feat/b`，共享同一 `.git` 仓库但隔离工作区。

---

## 9. 上线验收清单（8 项实测）

部署完成后，建议按以下清单逐项验证（不要只看到两个窗口就认为完成）：

- [ ] **双账号显示独立**：两个 Codex / 两个 Antigravity 窗口头像与账号信息各自对应不同账号。
- [ ] **双窗口并发模型请求**：主副窗口同时发起对话，均能正常返回且计费额度独立消耗。
- [ ] **无串号与主环境零污染**：运行 `codex-profile verify 2` 与 `agy-profile verify 2` 全绿通过。
- [ ] **历史续聊写隔离**：在副实例打开迁移的历史对话追加一条新消息，主实例不出现该消息，副实例重启后保留。
- [ ] **Token 长时刷新不互踢**：连续运行数小时经历自动 Token 刷新后，主副实例均保持各自登录态不掉线。
- [ ] **退出副实例不影响主实例**：`stop 2` 或手动关闭副窗口时，主实例正在执行的任务不受任何中断。
- [ ] **重启应用与重启 Mac 恢复**：重启电脑后重新点开 `Codex 2.app` 与 `Antigravity 2.app`，无需重新登录即可恢复使用。
- [ ] **工具链功能正常**：MCP、Skills、Git、SSH 及内置终端在副实例中均可正常工作。

---

## 10. 常见问题与卸载回滚

### Q1：可以开第 3 个、第 4 个实例吗？
可以。将参数 `2` 替换为任意合法 ID（字母、数字、`-`、`_`，最长 24 字符），例如 `codex-profile init 3` / `agy-profile init work`。

### Q2：主程序更新后，轻量启动器会失效吗？为什么以前 Antigravity 更新后副号会弹出重新登录？
轻量启动器内嵌的是 `exec "/Applications/..."` 调用主程序二进制，主程序自动更新后副实例会同步升级，且**副号私有钥匙串里的 OAuth 凭证本身不会因更新失效**。如果你曾遇到更新后副号要求重新登录，通常由以下两个独立原因叠加导致，新版 `agy-profile` 已一并根治：

1. **自动更新器绕过副号入口**：在副实例窗口内点击 `Restart to Update` 时，Squirrel.Mac 会直接重启 `/Applications/Antigravity.app`，不会带上 `HOME=~/.ag-profile-2` 与 `--user-data-dir`，导致拉起主实例或串环境。
   - **修复**：`agy-profile` 会在副实例 `app_storage.json` 中自动写入 `"autoCheckForUpdates": "false"`，由主实例统一负责应用升级；主程序更新完毕后，始终通过 `~/Applications/Antigravity 2.app` 或 `agy-profile launch 2` 打开副号。
2. **隔离 `HOME` 缺失代理变量导致 OAuth Token 刷新超时（假掉登录）**：如果本机依赖系统代理（如 Clash Verge / Surge 的系统代理模式而非 TUN）访问 `oauth2.googleapis.com`，主实例会从 `~/.zshrc` 读取 `HTTP_PROXY`/`HTTPS_PROXY`，而隔离后的 `~/.ag-profile-2` 原本没有 `.zshrc`，Go 编写的 `language_server` 又不会自动读取 macOS 系统代理，导致每次重启刷新 Token 时请求 `oauth2.googleapis.com/token` 超时（`startup_wait_timeout`），前端误判 `valid=false` 从而退回登录页。
   - **修复**：新版启动器会自动读取 macOS 当前系统代理（`scutil --proxy`）并生成不覆盖隔离 `HOME` 的 `.zshrc`/`.zprofile` 桥接，同时清洗从终端/沙箱意外继承的临时代理环境变量。

已安装旧版启动器的用户，执行以下命令即可无损升级启动器并自动恢复原有登录态（无需重装或重新登录）：

```bash
agy-profile stop 2
agy-profile refresh-launcher 2
agy-profile launch 2
```

### Q3：如何把启动器固定到 Dock？
打开 Finder 前往 `~/Applications/`（快捷键 `Cmd + Shift + G`），直接将 `Codex 1.app`、`Codex 2.app`、`Antigravity 1.app`、`Antigravity 2.app` 拖入 Dock 即可（以后无论先开主号还是先开副号，启动瞬间都会自动拉取另一边最新空闲记录）。

### Q4：如何完全卸载回滚？
不会修改任何主实例文件，随时可无痕清理：

```bash
# 仅移除启动器（保留副实例数据与登录态，日后重装 init 即可复用）
codex-profile stop 2 && codex-profile uninstall 2
agy-profile stop 2 && agy-profile uninstall 2

# 彻底删除启动器及副实例全部隔离数据（包括 ~/.codex-2、~/.ag-profile-2、GUI 数据与私有钥匙串）
codex-profile stop 2 && codex-profile uninstall 2 --purge
agy-profile stop 2 && agy-profile uninstall 2 --purge

# 如需同时卸载主号轻启动器与悬浮同步助手
rm -rf ~/Applications/"Codex 1.app" ~/Applications/"Antigravity 1.app" ~/Applications/"AI Profiles Sync.app"
launchctl bootout "gui/$(id -u)/local.ai-profiles.sync-hud" 2>/dev/null || true
rm -f ~/Library/LaunchAgents/local.ai-profiles.sync-hud.plist
```

---

## 致谢与 License

- 单实例切号交互、Command Line Tools `ViewState` 技巧、实时额度与订阅展示架构参考了 [`liuzhao1225/codex-account-switcher`](https://github.com/liuzhao1225/codex-account-switcher)（MIT License）。
- 本项目采用 **MIT License** — 欢迎自取、魔改与反馈真机适配报告。使用多账号功能请遵守各自服务商的用户协议。
