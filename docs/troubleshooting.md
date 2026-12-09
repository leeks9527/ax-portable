# 故障排查

按现象查。每条都写明**怎么判断**、**怎么修**。日志位置统一在 `state/logs/`。

## 启动类

### 双击后一直停在 `Starting DSH ...`

- 看 `state/logs/dsh-start.err` 是否为空。
- 若提示 `port 3080 is already in use`：上次没退干净 → 运行 `Stop-DSH.cmd` 再启动。
- 若什么都没有、且窗口很久不动：新版启动器会等端口就绪（最长 120 秒）。
  打开 `state/logs/dsh-start.out`，看是否已经出现 `dsh web: http://…`。
  出现了却打不开浏览器，直接把该地址粘进浏览器。

### 黑窗口提示 `DSH failed to start`

0.1.0 的已知误报：旧启动器用管道抓地址，缓冲导致 20 秒内读不到。
0.2.0 已改为 cmd 内重定向 + 端口探测。若仍出现，按上一条看 `dsh-start.out`。

### 冷启动要几十秒

Windows Defender 逐文件扫描。`.js` 每个约 20–36 ms，而 `runtime` 有 4.3 万个文件。

- 修复：双击 `Add-Exclusion.cmd`（管理员），把本盘加入排除。
- 换新电脑要重新加一次（排除项按机器保存）。
- 验证：`Measure-Start.cmd`，正常 `port ready` 应在 3–7 秒。

### 时间差 8 小时 / 会话排序乱

双系统 RTC 解释不同：Linux 按 UTC 读写，Windows 当本地时间读。

- 修复：`Fix-Clock-Windows.cmd`（管理员，一次性），设 `RealTimeIsUniversal=1` 并校时。
- 旧文件的时间戳改不回来，新会话正常。

## 会话与 Bot 类

### 界面反复报 `state: 请求失败（HTTP 404）`，Bot 团队起不来

`state/logs/dsh-start.err` 里若出现：

```
corrupt session log "...--run-media-...--": header id "..." and cwd identify "...--AX_WORKSPACE_KEY-ax--..."
```

说明某个会话目录按**路径**命名，而当前进程用 **key** 规则，workspace 插件拒绝加载，
后面的 session-controller / ui-deliverables / ds-bot 全部 pending。

- 新版启动器会自动把不合规目录移入 `state/quarantine/`。
- 仍失败：`Repair-Sessions.cmd` 手动隔离。

### 报错「新建会话失败 … ENOENT … mkdir 'D:\state\dsh\bot\workspace'」

工作区注册表 `state/dsh/storages/workspace.json` 里存的是**另一个系统的绝对路径**。

- 新版启动器启动前自动调用 `bin/normalize-workspace.mjs` 归一化。
- 手动修复：

```bat
runtime\win-x64\node\node.exe bin\normalize-workspace.mjs --home state\dsh
```

### 看不到聊天记录

会话在 `state/dsh/sessions/--AX_WORKSPACE_KEY-ax--/` 下。
该目录被删除或隔离后，界面就看不到历史。做清理前先备份整个 `state/`。

## Key 与模型类

### 每次启动都要重新输入 API Key

两个原因，按顺序查：

1. **名字不一致**：加密库里的名称必须等于提供商的 `apiKeyEnv`。
   跑 `Check-Keys.cmd` 看库里有哪些名称，再对照 DSH 里显示的
   「留空使用环境认证（XXX_API_KEY）」。
   常见坑：Provider ID `moonshotai-cn` 会派生成 `MOONSHOTAI_CN_API_KEY`，
   而厂商标准名是 `MOONSHOT_API_KEY`。
2. **在界面输入框里填过 Key**：那只对本次运行有效。删掉该提供商重新添加，
   密钥框留空。

### 添加了提供商但仍然用不了

- `Check-Keys.cmd` 确认名称在注入列表里。
- 看 `state/logs/key-inject.log`，确认最近一次启动注入的名称。
- 本地模型（Ollama 等）不需要 Key，确认协议选的是 OpenAI Chat Completions、
  地址带 `/v1`。

### 想用本机跑的大模型

`Local-Models.cmd` 扫描 11434 / 1234 / 8080 / 8000 / 5000 端口，
按提示在 DSH 里建「自定义模型 API」，密钥留空。

## 其他

### 侧栏出现两个工作区条目

说明 `AX_WORKSPACE_KEY` 没有生效。检查：

- Windows：`ax.cmd` 是否从 `profiles/dsh.ini` 读到了 `[env]`；
- Linux：`Linux-Start.sh` 是否导出（0.2.0 已显式兜底）；
- `state/logs/ax-launch.log` 里 Linux 侧应有 `环境: AX_WORKSPACE_KEY=ax` 一行。

### 交接或借用前想清干净

`Clean-Stick.cmd`：清会话、团队、日志、临时文件、回收站。
注意它会重置 Bot 团队，下次启动自动建空团队。
