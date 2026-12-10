# ax-portable · 把 AI Agent 装进一块 U 盘

一块 **exFAT U 盘**，插到任意一台 Windows / Linux 电脑上，双击就能启动
[DeepSeek Harness (DSH)](https://github.com/deepseek-ai/deepseek-harness) 与
[DS Bot](https://github.com/deepseek-ai/ds-bot) 多人协作团队。
会话、Bot 团队、记忆全部跟着盘走，**Windows 与 Linux 共用同一份状态**；
API Key 用口令加密存放，盘上不出现明文。

> 这个仓库只包含**启动器、配置与文档**，不含 Node / DSH / DS Bot 的二进制
> （运行时约 1.6 GB、8.6 万个文件，不适合放进 Git，获取方式见[安装运行时](#安装运行时)）。

---

## 目录

- [它能做什么](#它能做什么)
- [准备 U 盘（Ventoy）](#准备-u-盘ventoy)
- [工作原理](#工作原理)
- [快速开始（Windows）](#快速开始windows)
- [快速开始（Linux）](#快速开始linux)
- [API Key 管理](#api-key-管理)
- [使用本机的大模型](#使用本机的大模型)
- [双系统注意事项](#双系统注意事项)
- [文件说明](#文件说明)
- [常见问题](#常见问题)
- [设计取舍与已知限制](#设计取舍与已知限制)
- [安全说明](#安全说明)
- [参与贡献](#参与贡献)
- [许可](#许可)

---

## 它能做什么

- **插上就能用**：双击 `Start-DSH.cmd`（Windows）或 `sh Linux-Start.sh`（Linux），
  自动拉起本地服务并打开浏览器，工作目录固定在盘内 `workspace/`。
- **会话与团队跟着盘走**：`state/dsh/` 是唯一一份状态，Windows 与 Linux 共用；
  换电脑、换系统，聊天记录、Bot 团队、记忆都还在。
- **不同电脑、不同系统，同一个工作区**：会话目录按固定键 `ax` 归组，
  不按绝对路径分裂成多个工作区条目。
- **Key 加密存放**：口令 + scrypt(N=2^17) → 两层 AEAD（ChaCha20-Poly1305 内层、
  AES-256-GCM 外层），盘上只有密文。支持一次录入多家厂商的 Key。
- **界面自动注入**：启动时解一次口令，把 Key 注入进程环境，DSH 从环境读取。
- **不污染宿主系统**：TEMP / APPDATA / npm 缓存 / 历史文件等全部重定向到盘内
  `state/`、`cache/`、`tmp/`；退出后宿主机上几乎不留痕迹。
- **自带运维工具**：冷启动计时、Defender 排除、会话修复、工作区路径归一化、
  交接前清理、双系统时间修正。

## 准备 U 盘（Ventoy）

本项目只需要一块 **exFAT** U 盘。我们实测用的制作工具是 **Ventoy**
（数据分区天然 exFAT，顺带还能放系统 ISO）。不用 Ventoy 也能用，
但 **NTFS / FAT32 不行**：NTFS 在 Linux 侧要额外驱动，FAT32 单文件上限 4 GB。

实测环境：Ventoy **1.1.18**、分区表 **MBR**、数据分区 exFAT 约 59 GB。

**Windows**（会清空整盘，选错设备是唯一的高风险点）：

1. 下载 <https://www.ventoy.net/cn/download.html>，解压，运行 `Ventoy2Disk.exe`。
2. `Device` 选目标 U 盘——**先看容量核对**，不确定就拔掉其他盘。
3. `Option → Partition Style` 选 **MBR**。
4. `Install` → 确认清空 → 等待完成。完成后出现 `Ventoy`（exFAT）与 `VTOYEFI` 两个分区。
5. 把本项目的脚本、`bin/`、`configs/`、`runtime/` 等放进 `Ventoy` 分区根目录。

**Linux**：

```bash
lsblk -f                                  # 确认设备名，别照抄
tar -xzf ventoy-1.1.18-linux.tar.gz && cd ventoy-1.1.18
sudo sh Ventoy2Disk.sh -i /dev/sdX        # 清空整盘安装
```

`VTOYEFI` 是引导分区，**不要动**。升级 Ventoy 用 `-u`（保留数据），重装用 `-I`（清空）。

完整的下载地址、参数表、常见问题（能不能不分分区、U 盘多大、怎么校验）
见 **[docs/ventoy.md](docs/ventoy.md)**。

## 工作原理

```
U盘根目录/
├─ bin/            启动器核心（路径解析、自检、环境注入、拉起 agent）
├─ profiles/       每个平台一份 .ini：入口、端口、环境变量
├─ runtime/win-x64/  Windows 运行时（Node + DSH + DS Bot）
├─ linux-x64/        Linux 运行时（Node + DSH + DS Bot）
├─ state/dsh/        ★ 唯一共享状态：会话、storages、profiles、Bot 团队
├─ state/keys/       ★ 加密库 vault.json（密文）
├─ state/logs/       启动日志
├─ workspace/        固定工作区
├─ cache/ tmp/       缓存与临时文件（可随时清空）
└─ *.cmd / *.ps1 / *.sh  给用户用的操作脚本
```

启动链：`Start-DSH.cmd` → `Start-DSH.ps1`（归一化工作区路径、解加密库、拉起）→
`bin/ax.cmd`（自检、注入环境变量）→ `runtime/win-x64/bin/dsh.cmd`（DSH web）。
Linux 侧是 `Linux-Start.sh` → `bin/ax.sh` → `linux-x64/bin/dsh`。

### 为什么会话不会分裂成两个工作区

DSH 默认按**会话的绝对工作目录**给会话分组，Windows 是 `D:\workspace`、
Linux 是 `/run/media/<用户>/Ventoy/workspace`，于是同一份状态会显示成两个工作区。
本项目给 DSH 打了一个小补丁：设置环境变量 `AX_WORKSPACE_KEY=ax` 后，
会话目录名统一变成 `--AX_WORKSPACE_KEY-ax--`，两侧共用。
两个启动器都会显式导出这个变量。

## 快速开始（Windows）

1. 把运行时放进盘（见[安装运行时](#安装运行时)）。
2. 双击 **`Start-DSH.cmd`**。首次会问一次口令（未设置过则跳过），
   服务就绪后自动打开浏览器。
3. 第一次使用建议按顺序跑一次：
   - `Add-Exclusion.cmd`（管理员，**强烈建议**）——把本盘加入 Windows Defender 排除，
     否则冷启动约 80 秒；加完约 3 秒。
   - `Set-Keys.cmd` 录入 API Key（见下文）。
4. 停止：`Stop-DSH.cmd`。

> 换一台新电脑时，Defender 排除要重新加一次（排除项按机器保存）。

## 快速开始（Linux）

Ubuntu 桌面版插入 U 盘会自动挂载到 `/run/media/<用户名>/Ventoy`，**不需要手动挂载**。

```bash
cd /run/media/$USER/Ventoy
sh Linux-Start.sh          # 不要用 sudo
```

终端会打印带 token 的地址，粘进浏览器即可。停止：在该终端按 `Ctrl+C`。

只有系统没有自动挂载时，才手动挂（设备名用 `lsblk -f` 查，别照抄）：

```bash
sudo mkdir -p /mnt/ax
sudo mount -o uid=$(id -u),gid=$(id -g),exec /dev/sdX1 /mnt/ax
cd /mnt/ax && sh Linux-Start.sh
```

验证服务在听（返回 `401` 是正常的，代表需要 token）：

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3080/
```

## API Key 管理

### 一条规则先记住

**加密库里的名称，必须和 DSH 里该提供商的「密钥环境变量名（apiKeyEnv）」完全一致。**
名字对不上，DSH 就找不到 Key，会一直提示你输入。

- 厂商目录（内置）用的标准名：`DEEPSEEK_API_KEY`、`OPENAI_API_KEY`、
  `MOONSHOT_API_KEY`、`OPENROUTER_API_KEY`、`ZAI_API_KEY`、`GEMINI_API_KEY`……
- 自定义提供商由 UI 按 Provider ID 派生：`Provider ID` → 全大写、非字母数字转下划线、
  末尾补 `_API_KEY`。例如 `longcat` → `LONGCAT_API_KEY`，
  `moonshotai-cn` → `MOONSHOTAI_CN_API_KEY`。

### 录入（一次性）

- `Set-Keys.cmd`：菜单式批量录入（30+ 厂商，一次口令，可连续加多把）
- `Set-Key.cmd`：录入单把，可指定名称：`Set-Key.cmd OPENAI_API_KEY`
- `Check-Keys.cmd`：**只列名称不显示值**，并告诉你启动时会注入哪些、哪些缺失

值都是掩码输入，不回显、不进命令行、不落明文。

### 使用

在 DSH「设置 → 模型 → 添加模型提供商」里选厂商（或用「自定义模型 API」），
**密钥输入框留空**，界面会显示「留空使用环境认证（XXX_API_KEY）」，保存即可。
之后每次启动只输一次口令。

> 界面输入框里直接填 Key 只对本次运行有效，重启即失效——这是刻意设计：
> 盘上不允许出现明文凭据。见[安全说明](#安全说明)。

## 使用本机的大模型

盘本身不携带模型。若插盘这台电脑已经装了本地推理服务，DSH 可以直接调用：

| 服务 | 端口 | API 地址 |
|---|---|---|
| Ollama | 11434 | `http://127.0.0.1:11434/v1` |
| LM Studio | 1234 | `http://127.0.0.1:1234/v1` |
| llama.cpp | 8080 | `http://127.0.0.1:8080/v1` |
| vLLM | 8000 | `http://127.0.0.1:8000/v1` |

1. 先在本机启动服务（比如 `ollama serve`）。
2. 双击 `Local-Models.cmd` 扫描，记下地址和模型名。
3. DSH → 设置 → 模型 → 添加提供商 → **自定义模型 API**：
   Provider ID 用小写短名，协议选 OpenAI Chat Completions，填地址，
   密钥留空，点「获取可用模型」后勾选、创建。

本地模型只存在于跑它的那台电脑；换电脑或换系统都要各自安装。

## 双系统注意事项

同一台电脑 Windows + Ubuntu 时有三个坑，启动器已处理两个：

| 现象 | 原因 | 现在的处理 |
|---|---|---|
| 文件时间差 8 小时、会话排序乱 | RTC 存 UTC，Windows 当本地时间读 | 运行一次 `Fix-Clock-Windows.cmd`（管理员）声明 RTC 为 UTC |
| 「打不开会话 / 新建会话失败 ENOENT … bot\workspace」 | 工作区注册表里存的是另一个系统的绝对路径 | 两个启动器启动前自动调用 `bin/normalize-workspace.mjs` 归一化 |
| Bot 团队起不来、界面 404 | 会话目录名与文件内记录的工作区不一致 | 启动前自动把不合规的会话目录移入 `state/quarantine/`；也可手动 `Repair-Sessions.cmd` |

## 文件说明

### 给用户的操作脚本（放 U 盘根目录）

| 文件 | 平台 | 作用 |
|---|---|---|
| `Start-DSH.cmd` / `.ps1` | Windows | 启动。解析口令→解加密库→归一化路径→拉起服务→开浏览器 |
| `Stop-DSH.cmd` / `.ps1` | Windows | 停止。按 pid → 端口占用者 → 仅本盘 runtime 进程 三级兜底 |
| `Update.cmd` / `Update.ps1` | Windows | 双击自助更新：查 npm、只更新差异项、自动备份与失败回滚 |
| `Linux-Start.sh` | Linux | 启动。显式导出 `AX_WORKSPACE_KEY`、归一化路径、解加密库 |
| `Set-Keys.cmd` / `.ps1` | 通用 | 批量录入多家厂商 Key（菜单，掩码输入） |
| `Set-Key.cmd` / `.ps1` | 通用 | 录入单把 Key，可传名称 |
| `Check-Keys.cmd` / `.ps1` | 通用 | 列加密库名称、显示会注入哪些（不显示值） |
| `Local-Models.cmd` / `.ps1` | Windows | 扫描本机本地模型服务 |
| `Measure-Start.cmd` / `.ps1` | Windows | 冷启动分段计时，写入 `state/logs/startup-timing.txt` |
| `Add-Exclusion.cmd` / `Remove-Exclusion.cmd` | Windows | 加/撤 Defender 排除（管理员） |
| `Fix-Clock-Windows.cmd` | Windows | 修双系统 8 小时时间差（管理员，一次性） |
| `Repair-Sessions.cmd` | Windows | 手动修复会话目录不一致 |
| `Clean-Stick.cmd` | Windows | 交接前清理会话/团队/日志/临时文件/回收站 |
| `Check-Update.cmd` | Windows | 已并入 Update.cmd；保留为入口提示 |

### Update / 自助更新

双击 `Update.cmd`（Windows）即可。它会先查 npm 最新版，只更新有变化的一项；
更新前自动备份到 `state\backup\update-<时间戳>\`，失败自动回滚。更新后自动重打
4 个便携补丁（`bin/patches.mjs`，Node 版），启动验证 HTTP 401 后停服。

- 更新前建议关掉 DSH；工具也会先停服。
- 日志在 `state\logs\update-<时间戳>.log`。
- 只用盘内 Node，**不需要 Python**。
- 当前运行时：DSH `0.2.2-rc.5`、DS Bot `0.4.9`。

### 核心组件

| 路径 | 作用 |
|---|---|
| `bin/ax.cmd`、`bin/ax.sh` | 启动器核心：配置解析、自检、环境重定向、拉起 agent |
| `bin/ax-linux.sh` | Linux 上查找运行时的辅助脚本 |
| `bin/vault.mjs` | 加密库：`keygen / set / list / env / shell / remove` |
| `bin/normalize-workspace.mjs` | 把工作区路径改写成当前系统可用 |
| `bin/version-check.mjs`、`bin/get-dsh-version.mjs` | 版本检查 |
| `bin/patches.mjs` | 便携补丁（Node 版，自包含；Update.cmd 调用） |
| `configs/dsh.ini`、`configs/dsh-linux.ini` | 平台配置：入口、端口 3080、环境变量 |
| `configs/_template.ini`、`configs/compat.ini` | 模板与兼容性档位表 |
| `patches/` | 为 exFAT / 跨平台必须打的 DSH、DS Bot 补丁与说明 |

## 安装运行时

仓库不含二进制。准备一台联网电脑，按下面结构放入：

```
runtime/win-x64/node/node.exe            Windows Node 24.x
runtime/win-x64/bin/dsh.cmd              DSH 入口
runtime/win-x64/dsh/                     DSH 及其依赖（npm i @deepseek-ai/dsh）
linux-x64/node/bin/node                  Linux Node 24.x
linux-x64/bin/dsh                        DSH 入口
linux-x64/dsh/                           DSH 及其依赖
```

然后在对应的 `state/dsh/profiles/` 里安装 DS Bot 插件（`npm i ds-bot`），
并按 `patches/` 目录的说明打补丁——**升级 DSH 或 DS Bot 后必须重新打补丁**。
Windows 上可直接双击 `Update.cmd`，自动完成升级、备份、重打补丁和 401 验证。

## 常见问题

| 现象 | 处理 |
|---|---|
| 黑窗口提示 `DSH failed to start` | 旧版启动器的误报。当前版本会等到端口就绪再开浏览器；仍失败看 `state/logs/dsh-start.err` |
| 提示 `port 3080 is already in use` | 上次没退干净：先 `Stop-DSH.cmd` |
| 冷启动要几十秒 | Defender 未排除本盘：跑 `Add-Exclusion.cmd` |
| 一直提示输入 API Key | ① 加密库里名称与提供商 `apiKeyEnv` 不一致 → `Check-Keys.cmd` 对照；② 界面里填过 Key → 删掉重加，密钥框留空 |
| 打不开会话 / 新建会话失败 | 见[双系统注意事项](#双系统注意事项)，或跑 `Repair-Sessions.cmd` |
| 两侧工作区条目分裂成两个 | 启动器未导出 `AX_WORKSPACE_KEY`；检查 `configs/dsh-linux.ini` 与 `Linux-Start.sh` |
| 想清空个人内容再交接 | `Clean-Stick.cmd`（会重置 Bot 团队与会话） |

更多排错见 [`docs/troubleshooting.md`](docs/troubleshooting.md)。

## 设计取舍与已知限制

- **不做全盘加密**：exFAT 无权限位与 ACL，无法拦截系统读取；本项目只保证
  「Key 不以明文出现在盘上」。真正的隔离要靠物理保管与主机侧策略。
- **不自创加密算法**：使用标准 AEAD + 内存硬 KDF，口令强度仍是最大变量
  （建议 6 词随机短语；可选 keyfile 作为第二因子，且不要与本盘同放）。
- **会话归组依赖补丁**：`AX_WORKSPACE_KEY` 是 DSH 的小补丁，升级 DSH 后需重打。
- **界面输入的 Key 不持久**：刻意为之，代价是必须用加密库录入。
- **未预置 macOS 运行时**：结构与 Windows/Linux 相同，需要 macOS 版 Node 与 DSH。
- **最低系统**：Windows 10 1809+ / Ubuntu 20.04+（DSH 需 Node 24、glibc 2.28）。
- **本地模型不随盘**：盘没有 GPU，也放不下权重。

## 安全说明

- 盘上**不写 API Key 明文**；`state/keys/vault.json` 只有密文与参数。
- 加密：`scrypt(N=2^17, r=8, p=1)` 派生两把 32 字节密钥，分别用于
  ChaCha20-Poly1305（内层）与 AES-256-GCM（外层）；任一字节被改都会认证失败。
- 口令只在启动时输入，仅注入进程环境，不落盘。
- 已知弱点：口令太弱会被离线爆破；keyfile 若与密文放同一块盘，等于没有第二因子。
- 磁盘丢了不等于数据必然泄露——但请按丢失即风险处理并轮换 Key。

细节见 [`docs/security.md`](docs/security.md)。

## 参与贡献

欢迎 Issue / PR：新增平台运行时、改进启动性能、补充厂商适配。
提交前请确保不包含任何真实密钥、个人路径与机器信息。见 [`CONTRIBUTING.md`](CONTRIBUTING.md)。

## 许可

[MIT](LICENSE)。第三方组件（DSH、DS Bot、Node.js）遵循各自许可，见 [`NOTICE`](NOTICE)。
