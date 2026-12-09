# 准备 U 盘（Ventoy）

本项目的运行只需要**一块 exFAT 格式的 U 盘**。
我们实测用的制作方式是 **Ventoy**（它把 U 盘做成「exFAT 数据分区 + VTOYEFI 小分区」，
顺带还能放 ISO 启动盘）。不用 Ventoy 也能用，但用 Ventoy 有两个好处：

- 数据分区天然是 exFAT，正好满足本项目的跨系统要求；
- 以后想在这块盘上放系统 ISO（装系统、救援）也能直接放进去。

> 实测版本：Ventoy **1.1.18**，Ventoy 分区表为 **MBR**，数据分区 exFAT、约 59 GB。

---

## 一、下载

- 官网：<https://www.ventoy.net/cn/download.html>
- 或 GitHub Releases：<https://github.com/ventoy/Ventoy/releases>

Windows 下载 `ventoy-*-windows.zip`，Linux 下载 `ventoy-*-linux.tar.gz`。

---

## 二、Windows 制作

1. 解压后运行 **`Ventoy2Disk.exe`**（可能需要「以管理员身份运行」）。
2. **Device** 下拉框里选你的 U 盘。
   ⚠️ 这一步最容易出事：先看容量和盘符，确认不是你的系统盘或移动硬盘。
   不确定就把别的盘先拔掉，只留目标 U 盘。
3. **Option → Partition Style** 选 **MBR**（兼容老机器；只在新机器用也可选 GPT）。
4. 点 **Install**，会提示将清空整块盘两次，确认后等待完成。
5. 完成后 U 盘会出现两个分区：
   - `Ventoy`（exFAT，数据区，容量最大）
   - `VTOYEFI`（FAT，约 32 MB，引导用，**不要动**）

> 如果 U 盘以前做过启动盘（有多个分区），Ventoy 会提示先清理，按提示做即可。

---

## 三、Linux 制作

图形界面可用 `VentoyGUI`（部分发行版包含）；命令行方式：

```bash
# 1. 找到 U 盘设备名（务必确认，写错会清空系统盘）
lsblk -f

# 2. 解压并进入目录
tar -xzf ventoy-1.1.18-linux.tar.gz
cd ventoy-1.1.18

# 3. 安装（会清空整块盘）
sudo sh Ventoy2Disk.sh -i /dev/sdX        # 把 sdX 换成你的 U 盘
```

常用参数：

| 参数 | 含义 |
|---|---|
| `-i /dev/sdX` | 安装 Ventoy（清空整盘） |
| `-I /dev/sdX` | 强制重新安装（已有 Ventoy 时） |
| `-u /dev/sdX` | 升级 Ventoy（保留数据） |
| `-l` | 只显示设备列表 |

---

## 四、把本项目放进去

1. 打开 U 盘的 `Ventoy` 分区。
2. 把仓库里的内容按下面结构放进去：

```
Ventoy 分区根目录/
├─ Start-DSH.cmd   Linux-Start.sh   Set-Keys.cmd   ...   ← 操作脚本
├─ bin/            configs/         patches/                ← 启动器与配置
├─ runtime/win-x64/                                         ← Windows 运行时
├─ linux-x64/                                               ← Linux 运行时
├─ state/dsh/                                               ← 首次启动自动生成
└─ workspace/                                               ← 首次启动自动生成
```

3. `state/` 与 `workspace/` 不用手动建，首次启动会自动创建。
4. 首次使用先跑一次 `Add-Exclusion.cmd`（Windows，管理员），
   否则冷启动会被 Defender 拖到 80 秒左右。

---

## 五、校验

插到目标电脑上，确认：

```text
Windows：能看到 Start-DSH.cmd、bin、runtime
Linux  ：/run/media/<用户>/Ventoy 下能看到同样内容
```

然后按 [操作手册](operation-guide.md) 启动。

---

## 六、常见问题

**Q：不用 Ventoy 行不行？**
行。任何 **exFAT** 格式的 U 盘都可以，把文件放根目录即可。
用 NTFS 或 FAT32 会出问题：NTFS 在 Linux 侧需要额外驱动、
FAT32 单文件上限 4 GB（运行时里的 Node 就可能超）。

**Q：能不能把盘分两个区，一个放运行时一个放数据？**
不建议。本项目假定**单一 exFAT 分区**，`state` 与 `runtime` 同盘；
分区分裂会让路径与状态管理复杂化。

**Q：Ventoy 升级会不会丢数据？**
用 `-u` 升级参数不会动 `Ventoy` 分区里的文件；重装（`-I`）会清空。

**Q：`VTOYEFI` 分区能删吗？**
不要删。它是 Ventoy 的引导分区；删了 Ventoy 就坏了（虽然对本项目的运行没直接影响）。

**Q：U 盘要多大？**
最小 16 GB 能跑（只放一种系统的运行时），推荐 **32 GB 以上**；
实测用的盘是 128 GB，其中 exFAT 分区 59 GB、剩余空间保留未用。
