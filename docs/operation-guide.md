# 操作手册（手把手）

面向第一次使用的人。照着做即可，不需要懂代码。

---

## 一、准备

### 先做盘（Ventoy）

需要一块 **exFAT** U 盘。我们实测用 Ventoy 制作（数据分区天然 exFAT，还能放 ISO）：

1. 下载 <https://www.ventoy.net/cn/download.html> 并解压。
2. Windows：运行 `Ventoy2Disk.exe` → `Device` 选目标 U 盘（**先核对容量**）→
   `Option → Partition Style` 选 MBR → `Install` → 确认清空。
   Linux：`sudo sh Ventoy2Disk.sh -i /dev/sdX`（先 `lsblk -f` 确认设备名）。
3. 完成后出现 `Ventoy`（exFAT，放本项目）与 `VTOYEFI`（引导，不要动）。
4. 不是非用 Ventoy 不可，但**必须 exFAT**：NTFS 在 Linux 要额外驱动，
   FAT32 单文件上限 4 GB 放不下运行时。

完整步骤见 [`ventoy.md`](ventoy.md)。

### 你需要的

1. 一块 U 盘（建议 USB 3.0 以上，容量 ≥ 32 GB）。
2. 一台 Windows 10/11 或 Ubuntu 20.04+ 的电脑。
3. 已按 [README 的「安装运行时」](../README.md#安装运行时) 放好 `runtime/`、`linux-x64/`
   与 `state/dsh/profiles/`。

### 目录长什么样

```
U盘/
├─ Start-DSH.cmd           ← Windows 双击这个
├─ Linux-Start.sh          ← Linux 用这个
├─ Set-Keys.cmd            ← 录入 API Key
├─ ...
├─ bin/  profiles/  runtime/  linux-x64/
├─ state/                  ← 会话、团队、加密库、日志
└─ workspace/              ← 固定工作区
```

> 盘符在不同电脑上可能不同（`D:`、`E:`…），下文用「盘根」代替。

---

## 二、Windows

### 第一次（只做一次）

1. **加 Defender 排除**（强烈建议）
   双击 `Add-Exclusion.cmd` → 弹 UAC → 点「是」。
   不加也能用，但冷启动约 80 秒；加了约 3 秒。

2. **录入 API Key**
   双击 `Set-Keys.cmd`：

   - 第一次会要求设一个**口令**（建议 6 个词的随机短语，自己记住）
   - 然后从菜单选厂商（1 DeepSeek、2 OpenAI、6 Moonshot……），
     把 Key 粘贴进去（输入是掩码，屏幕不显示）
   - 存完一把问 `Add another?`，回车继续，输入 `n` 结束
   - 最后会列出库里现有的**名称**

3. **修双系统时间**（只有同机装 Ubuntu 时才需要）
   双击 `Fix-Clock-Windows.cmd` → UAC 同意 → 重启一次。

### 日常

1. 双击 **`Start-DSH.cmd`**
2. 输入一次口令（解锁加密库）
3. 浏览器自动打开；若没打开，看黑窗口里 `dsh web: http://…` 那行，粘进浏览器
4. 用完双击 **`Stop-DSH.cmd`**

> 第二次启动约 0.5 秒（服务仍在跑时）。

---

## 三、Linux（Ubuntu）

### 第一次

1. 插盘。桌面版一般会自动挂载到 `/run/media/<用户名>/Ventoy`。
   确认一下：

   ```bash
   lsblk -f          # 找 LABEL 为 Ventoy、exFAT 的那一行
   ls /run/media/$USER/Ventoy
   ```

   能看到 `bin linux-x64 runtime state workspace` 就对了。

2. 启动（**不要用 sudo**）：

   ```bash
   cd /run/media/$USER/Ventoy
   sh Linux-Start.sh
   ```

3. 终端会打印 `http://127.0.0.1:3080/?token=…`，粘进浏览器。

4. 验证服务在听：

   ```bash
   curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3080/
   ```

   返回 `401` 是正常的（未带 token 的请求会被拒）。

5. 停止：在该终端按 `Ctrl+C`。

### 如果系统没有自动挂载

```bash
lsblk -f                                    # 先确认设备名，别照抄 sdX1
sudo mkdir -p /mnt/ax
sudo mount -o uid=$(id -u),gid=$(id -g),exec /dev/sdX1 /mnt/ax
cd /mnt/ax && sh Linux-Start.sh
sudo umount /mnt/ax                          # 用完卸载
```

⚠️ 认盘按**卷标 Ventoy**，不要按 `sdb`/`sdc` 猜，认错可能动到系统盘。

---

## 四、在 DSH 里加模型提供商

1. 打开界面 → **设置 → 模型 → 添加模型提供商**
2. 内置目录里有的厂家（DeepSeek、OpenAI、Moonshot、Z.AI……）直接选；
   没有的（如 LongCat）选「**自定义模型 API**」。
3. 关键一步：**密钥输入框留空**。
   它下方会显示「留空使用环境认证（XXX_API_KEY）」，那个名字必须与
   `Check-Keys.cmd` 列出的名称**完全一致**。
4. 填 API 地址（如 `https://api.moonshot.cn/v1`）、选模型，保存。

> 直接往输入框里填 Key 也能用，但**只对本次运行有效**——盘上不存明文，
> 重启就要重填。这就是必须走加密库的原因。

### 自定义提供商的名称怎么算

`Provider ID` → 全大写 → 非字母数字变下划线 → 末尾补 `_API_KEY`

| Provider ID | 环境变量名 |
|---|---|
| `longcat` | `LONGCAT_API_KEY` |
| `longcat-key` | `LONGCAT_KEY_API_KEY` |
| `moonshotai-cn` | `MOONSHOTAI_CN_API_KEY` |

---

## 五、用本机的大模型

1. 本机先跑起服务（例如 `ollama serve`）。
2. 双击 `Local-Models.cmd`，它会打印端口、地址与可用模型。
3. DSH → 设置 → 模型 → 添加提供商 → 自定义模型 API：
   - Provider ID：`ollama`
   - 协议：OpenAI Chat Completions
   - 地址：`http://127.0.0.1:11434/v1`
   - 密钥：留空
   - 点「获取可用模型」→ 勾选 → 创建

本地模型只存在于跑它的那台电脑。

---

## 六、跨系统切换

Windows 与 Linux 共用 `state/dsh`，会话与 Bot 团队是同一份。

来回切换时启动器会自动处理两件事：

1. 把工作区路径改写成当前系统可用（避免「打不开会话」）；
2. 把不符合命名规则的会话目录挪进 `state/quarantine/`（避免 Bot 团队 404）。

如果仍然出问题：

- 会话打不开 → `Repair-Sessions.cmd`
- 时间乱 → `Fix-Clock-Windows.cmd`
- 想彻底重来 → `Clean-Stick.cmd`（会清空会话与团队，先备份 `state/`）

---

## 七、交接给别人前

1. 备份 `state/`（若要保留自己的会话）
2. 双击 `Clean-Stick.cmd`
3. 确认盘根没有你的截图、文档等个人文件
4. 可选：`Remove-Exclusion.cmd` 撤掉本机的 Defender 排除

---

## 八、自查清单

- [ ] `Start-DSH.cmd` 双击能起来，黑窗口没有 `failed`
- [ ] `curl http://127.0.0.1:3080/` 返回 401
- [ ] `Check-Keys.cmd` 能列出至少一把 Key
- [ ] DSH 里模型提供商可用，不再提示输入 Key
- [ ] `Measure-Start.cmd` 冷启动 3–7 秒（Windows）
- [ ] Linux `sh Linux-Start.sh` 能起来，浏览器可访问
- [ ] 两侧会话、Bot 团队是同一份

---

## 九、更新

Windows 上双击 `Update.cmd`：

- 先查 npm 最新版；只更新有变化的一项。已最新会直接退出，不启动服务。
- 更新前自动停 DSH，并备份到 `state\backup\update-<时间戳>\`。
- 自动重打 4 个便携补丁（`bin/patches.mjs`，Node 版），启动验证 HTTP 401 后停服。
- 失败自动回滚；日志在 `state\logs\update-<时间戳>.log`。
- 只用盘内 Node，**不需要 Python**。
- **备份不要手动删**；确认新版本稳定后再按需清理旧备份。
