# 架构说明

## 1. 分区

```
Part1  exFAT   ~59 GiB   Ventoy 数据区；运行时 + 状态 + 工作区
Part2  FAT32   32 MiB    VTOYEFI（Ventoy 引导，不作为 keyfile 存储）
盘尾   未分配  ~60 GiB   保留，不使用
```

方案刻意不使用 Part3/Part4：Linux 内核的 exFAT 驱动允许执行文件，
Node 与 DSH 可直接从 exFAT 运行（已在真实 exFAT 镜像验证）。

## 2. 目录

```
<USB>/
├── bin/                  ax 启动器、vault、版本检测
├── profiles/             dsh.ini（Windows）/ dsh-linux.ini（Linux）
├── runtime/win-x64/      Windows Node + DSH
├── linux-x64/            Linux Node + DSH
├── state/dsh/            共享 DSH_HOME
│   ├── sessions/         会话（按 AX_WORKSPACE_KEY 归组）
│   ├── storages/         workspace / projection cache
│   ├── profiles/web/     DSH profile + DS Bot
│   ├── bot/              DS Bot 团队状态
│   └── .credentials.yaml 不存在（写盘已关闭）
├── state/agents/         记忆/技能
├── state/keys/           vault.json（密文）、keyfile.path（路径）
├── workspace/            固定工作区
├── tmp/ cache/           exFAT 上的临时/缓存
├── Start-DSH.cmd/.ps1
├── Stop-DSH.cmd/.ps1
├── Linux-Start.sh
└── Check-Update.cmd
```

## 3. 启动链

### Windows

```
Start-DSH.cmd
  → Start-DSH.ps1（可选 vault 解锁 → 注入进程环境）
  → bin\ax.cmd dsh
      → 解析 profiles\dsh.ini
      → 注入 DSH_HOME/AGENTS_HOME/AX_WORKSPACE_KEY…
      → runtime\win-x64\bin\dsh.cmd web --no-open
  → 常驻；URL 写入 state/logs/dsh-url.txt
```

### Linux

```
Linux-Start.sh（cd workspace；可选 vault 解锁）
  → bin/ax.sh dsh-linux
      → 解析 profiles/dsh-linux.ini
      → {{RUNTIME}} → <USB>/linux-x64
      → linux-x64/bin/dsh web --no-open
```

## 4. 状态模型

**只有一份 DSH_HOME**：`state/dsh`。Windows 与 Linux 不各自保存会话/记忆。
平台差异只在运行时二进制：`runtime/win-x64` 与 `linux-x64`。

工作区固定为盘内 `workspace/`，因此状态里不再出现宿主用户目录。

`AX_WORKSPACE_KEY` 让会话目录与 workspace registry 按固定 key 归组：

- 未设置：保持上游行为（按绝对 cwd）。
- 设置：会话目录 `--AX_WORKSPACE_KEY-<key>--`；workspace 记录带 `key` 字段。
- 已有会话不迁移；DSH_HOME 结构不变。

## 5. 补丁层

| 补丁 | 目标 | 作用 |
|---|---|---|
| `patch_dsh.py` | attachment-local / session-persistence-jsonl / credentials-local | exFAT 无硬链接：link→copy；跳过 0600 |
| `patch_credentials_nowrite.py` | credentials-local | 禁止把 API Key 写入磁盘 |
| `patch_workspace_key.py` | workspace / session-persistence | 按 key 归组 |
| `patch_dsbot_exfat.py` | ds-bot home-lock / ledger | 锁的 EISDIR 回退 |

补丁按精确锚点替换；上游版本变化会显式失败，不会静默改错。

## 6. DS Bot

DS Bot 0.4.7 作为 profile bundle 加载：

- profile `package.json` 的 `dsh.profile.bundles` 含 `ds-bot`；
- 团队状态在 `state/dsh/bot/`；
- 记忆/技能在 `state/agents/`；
- 因此总管家、建 Bot、派活、记忆能力随盘走。

## 7. 版本

- Node 24.21.0
- DSH 0.2.2-rc.5（npm `latest`）
- DS Bot 0.4.7（npm `latest`）
- Ventoy 1.1.18

升级后必须重打补丁并重新验收。
