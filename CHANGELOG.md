# Changelog

本文件记录所有较大变更。版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## 0.2.1 — 2026-12-10

### Added

- **Windows 双击自助更新**：`Update.cmd` / `Update.ps1`。查 npm 最新版，只更新有变化的一项；自动备份、失败回滚；启动验证 HTTP 401 后停服。
- **补丁改为 Node 版** `bin/patches.mjs`，去掉 Python 依赖；`patches/*.py` 降为历史参考，不删除。
- `Start-DSH.ps1` 增加 `-NoBrowser`，`Stop-DSH.ps1` 增加 `-NoPrompt`，供更新工具自动化调用。

### Changed

- DS Bot 0.4.7 → 0.4.9；DSH 保持 0.2.2-rc.5。

## 0.2.0 — 2026-12-09

首个准备公开发布的版本。相比 0.1.0，重点是把**启动可靠性、密钥管理、跨系统一致性**做实。

### Added

- **多厂商密钥库**：`vault.mjs` 支持任意 `NAME=value`；
  `Set-Keys.cmd` 菜单式批量录入（30+ 厂商，一次口令、掩码输入），
  `Set-Key.cmd` 支持指定名称，`Check-Keys.cmd` 只列名称不显示值并给出注入诊断。
- **启动时自动解库**：Windows 启动器新增口令提示与 `vault env` 注入，
  与 Linux 侧行为一致；注入结果写入 `state/logs/key-inject.log` 便于排查。
- **工作区路径归一化** `bin/normalize-workspace.mjs`：启动前按当前系统改写
  `state/dsh/storages/workspace.json` 的绝对路径，修复跨系统
  「新建会话失败 ENOENT … bot\workspace」。
- **会话目录自动隔离**：启动前把不符合 `--AX_WORKSPACE_KEY-ax--` 的会话目录
  移入 `state/quarantine/`，避免 workspace 插件拒绝加载导致 Bot 团队 404。
- **本机大模型探测** `Local-Models.cmd`：扫描 Ollama / LM Studio / llama.cpp /
  vLLM / text-gen-webui，并给出 DSH 自定义提供商的填写方式。
- **双系统时间修正** `Fix-Clock-Windows.cmd`：声明 RTC 存 UTC，解决 Windows 慢 8 小时。
- **Defender 排除** `Add-Exclusion.cmd` / `Remove-Exclusion.cmd`。
- **冷启动计时** `Measure-Start.cmd`，输出分段耗时报告。
- **交接清理** `Clean-Stick.cmd`，清除会话、团队、日志、临时文件与回收站。
- 文档：重写 README，新增本文件、`docs/operation-guide.md`、`docs/troubleshooting.md`、`docs/ventoy.md`（制盘步骤）。

### Fixed

- **启动器误报失败**：旧版用管道重定向抓取服务地址，缓冲导致 20 秒轮询失败，
  打印 `DSH failed to start` 而实际已启动。改为 cmd 内重定向 + 端口探测。
- **ax.cmd 双反斜杠**：盘根目录时 `ROOT` 以 `\` 结尾，拼出 `D:\\state\...`，
  在 exFAT 上单个写探测耗时约 2.7 秒，4 次自检 10.8 秒。现已归一化，
  顺带修复自检临时文件残留。
- **`Stop-DSH` 停不干净**：改为 pid → 端口占用者 → 仅本盘 runtime 进程三级兜底。
- **`vault.json` 读取对 BOM 敏感**（工具脚本层面）。

### Performance

| 场景 | 修复前 | 修复后 |
|---|---:|---:|
| Windows 冷启动（Defender 实时防护开启） | ~81 秒 | ~14 秒 |
| Windows 冷启动（再加 Defender 盘符排除） | — | **~3 秒** |
| 自检 `ax --check` | ~10.8 秒 | ~0.5 秒 |
| 侧栏资源加载（服务已就绪） | — | 1 MB 约 4 ms |

### Verified

- Windows 10/11：DSH + DS Bot 启动，`dsh-start.err` 为空，Bot 团队可创建会话。
- Ubuntu 真机：`Linux-Start.sh` 启动成功，`AX_WORKSPACE_KEY=ax` 生效，
  状态写入同一份 `state/dsh`。
- 加密库：纯口令、口令 + keyfile、篡改检测、启动注入。
- 跨系统：Windows ↔ Linux 会话与团队保持同一份；工作区路径自动归一化。

### Known issues

- 升级 DSH / DS Bot 后必须重打 `patches/` 内的补丁（`AX_WORKSPACE_KEY`、exFAT 兼容）。
- exFAT 无 ACL / POSIX 权限，无法做系统级读取拦截。
- 界面「设置 → 模型」里直接输入的 Key 不持久（补丁禁止明文写盘），必须走加密库。
- macOS 运行时未预置。
- 本地模型依赖宿主机器，盘本身不携带权重。

## 0.1.0 — 2026-12-05

首个本地版本（未发布）。

### Added

- Ventoy MBR + 单 exFAT 分区布局；Windows / Linux 双运行时目录。
- DS Bot 作为共享 profile bundle，双系统加载。
- exFAT 兼容补丁：DSH 附件/会话 link→copy、凭据 0600 检查跳过、凭据写盘关闭、
  DS Bot home-lock / ledger 锁 EISDIR 回退。
- `AX_WORKSPACE_KEY` 工作区归组补丁。
- vault v3：ChaCha20-Poly1305 内层 + AES-256-GCM 外层，scrypt N=2^17，可选 keyfile。
- 常驻式 Windows 启动器、`Check-Update` / `version-check.mjs`。
