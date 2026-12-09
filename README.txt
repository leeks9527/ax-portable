====================================================
 ax 便携式 AI Agent 盘 — 使用说明
====================================================

这个盘里装的是 DeepSeek Harness (DSH) + DS Bot 团队。
插到电脑上就能用，会话和 Bot 团队都存在盘里，换电脑、换系统都还在。


〇、先做盘（Ventoy）
----------------------------------------------------
本项目只需要一块 exFAT 格式的 U 盘。我们实测用 Ventoy 制作，好处是
数据分区天然是 exFAT，以后还能直接放系统 ISO。

  Windows：
    1. 下载 https://www.ventoy.net/cn/download.html ，解压
    2. 运行 Ventoy2Disk.exe
    3. Device 里选你的 U 盘 —— 先看容量核对，别选成系统盘！
    4. Option -> Partition Style 选 MBR
    5. 点 Install，确认清空，等完成
    完成后 U 盘会有两个分区：Ventoy（exFAT，放本项目）、VTOYEFI（别动）

  Linux：
    lsblk -f                                # 先确认设备名，别照抄
    tar -xzf ventoy-1.1.18-linux.tar.gz && cd ventoy-1.1.18
    sudo sh Ventoy2Disk.sh -i /dev/sdX      # 会清空整盘

  然后把本项目的脚本、bin/、configs/、runtime/ 放进 Ventoy 分区根目录。

  注意：不是非用 Ventoy 不可，但必须 exFAT。
        NTFS 在 Linux 上要额外驱动；FAT32 单文件上限 4GB，放不下运行时。

  详细步骤（参数表、常见问题）见 docs/ventoy.md。

一、Windows 怎么用
----------------------------------------------------
第一次（只做一次）：
  1. 双击 Add-Exclusion.cmd，弹 UAC 点“是”。
     作用：让 Windows Defender 不逐个扫描盘里的文件。
     不做也能用，但启动要 80 秒左右；做了约 3 秒。
  2. 双击 Set-Keys.cmd，录入 API Key：
     - 第一次要设一个“口令”（几 个词的短语，自己记住）
     - 从菜单选厂商编号，把 Key 粘贴进去（屏幕不显示）
     - 存完一把问 Add another?，回车继续，输 n 结束

以后每次：
  1. 双击 Start-DSH.cmd
  2. 输入一次口令
  3. 浏览器自动打开（没打开就看黑窗口里 dsh web: 那一行，粘进浏览器）
  4. 用完双击 Stop-DSH.cmd

如果时间差 8 小时（同机装过 Ubuntu 才会）：
  双击 Fix-Clock-Windows.cmd，UAC 同意，然后重启一次。


二、Ubuntu 怎么用
----------------------------------------------------
  1. 插盘。桌面版一般会自动挂到 /run/media/你的用户名/Ventoy
     确认： lsblk -f        （找卷标 Ventoy、exFAT 的那行）
  2. 启动（不要用 sudo）：
       cd /run/media/$USER/Ventoy
       sh Linux-Start.sh
  3. 终端会打印 http://127.0.0.1:3080/?token=... ，粘进浏览器
  4. 确认服务在听（返回 401 是正常的）：
       curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3080/
  5. 停止：在这个终端按 Ctrl+C

没自动挂载才手动挂（设备名自己用 lsblk 查，别照抄）：
       sudo mkdir -p /mnt/ax
       sudo mount -o uid=$(id -u),gid=$(id -g),exec /dev/sdX1 /mnt/ax
       cd /mnt/ax && sh Linux-Start.sh
       sudo umount /mnt/ax          (用完)

注意：认盘按卷标 Ventoy，不要按 sdb/sdc 猜，认错可能动到系统盘。


三、模型和 API Key
----------------------------------------------------
一条规则：加密库里 Key 的“名字”，必须和 DSH 里提供商的
“密钥环境变量名”完全一致。名字不一样，就会一直要你输 Key。

怎么填：
  1. Set-Keys.cmd 把 Key 存进加密库（菜单里有 30 多家厂商）
  2. DSH → 设置 → 模型 → 添加提供商
     密钥输入框【留空】，下面会显示“留空使用环境认证（XXX_API_KEY）”
  3. 保存后重启，只输口令，不再要 Key

为什么不能在界面里直接填？因为盘上不允许存明文 Key，
界面填的只对本次运行有效，重启就没了。

查现在存了什么名字：双击 Check-Keys.cmd（只显示名字，不显示值）。

自定义厂商（内置目录里没有的）名称怎么算：
  Provider ID → 全大写 → 非字母数字变下划线 → 末尾加 _API_KEY
  例如 longcat      → LONGCAT_API_KEY
       moonshotai-cn → MOONSHOTAI_CN_API_KEY


四、用本机的大模型
----------------------------------------------------
盘里没有模型，但可以调插盘这台电脑已经装好的推理服务。

  Ollama       http://127.0.0.1:11434/v1
  LM Studio    http://127.0.0.1:1234/v1
  llama.cpp    http://127.0.0.1:8080/v1
  vLLM         http://127.0.0.1:8000/v1

  1. 本机先启动服务（比如 ollama serve）
  2. 双击 Local-Models.cmd 扫描，记下地址和模型名
  3. DSH → 设置 → 模型 → 添加提供商 → 自定义模型 API
     Provider ID 用小写名，协议选 OpenAI Chat Completions，
     填地址，密钥留空，点“获取可用模型”，勾选后创建


五、出了问题看这里
----------------------------------------------------
  启动后黑窗口提示 port 3080 is already in use
      上次没退干净：先 Stop-DSH.cmd 再启动

  冷启动几十秒
      没加 Defender 排除：跑 Add-Exclusion.cmd

  打不开会话 / 新建会话失败
      跨系统路径问题：启动器会自动修；还不行就跑 Repair-Sessions.cmd

  界面一直报 404、Bot 团队起不来
      会话目录不一致：启动器会自动隔离；还不行跑 Repair-Sessions.cmd

  一直要输 API Key
      Check-Keys.cmd 看名字，和 DSH 里显示的名字对齐
      （见上面第三条）

  想看启动到底慢在哪
      双击 Measure-Start.cmd，结果在 state\logs\startup-timing.txt


六、交接给别人前
----------------------------------------------------
  1. 要保留自己的会话，先把整个 state 目录备份出去
  2. 双击 Clean-Stick.cmd（会清会话、团队、日志、临时文件、回收站）
  3. 检查盘根没有自己的截图、文档等文件


七、文件都是干什么的
----------------------------------------------------
  Start-DSH.cmd / .ps1     Windows 启动
  Stop-DSH.cmd / .ps1      Windows 停止
  Linux-Start.sh           Linux 启动
  Set-Keys.cmd             批量录入多厂商 Key
  Set-Key.cmd              录入单把 Key（可指定名称）
  Check-Keys.cmd           查看加密库里的名称
  Local-Models.cmd         扫描本机本地模型服务
  Measure-Start.cmd        冷启动计时
  Add-Exclusion.cmd        加 Defender 排除（管理员）
  Remove-Exclusion.cmd     撤销排除（管理员）
  Fix-Clock-Windows.cmd    修双系统 8 小时时间差（管理员）
  Repair-Sessions.cmd      修复会话目录不一致
  Clean-Stick.cmd          交接前清理
  Check-Update.cmd         检查 DSH / DS Bot 新版本

  bin/                     启动器核心
  configs/                 平台配置（端口 3080 等）
  patches/                 exFAT 与跨平台补丁
  runtime/win-x64/         Windows 运行时（Node + DSH + DS Bot）
  linux-x64/               Linux 运行时
  state/dsh/               会话、Bot 团队、记忆（唯一一份，双系统共用）
  state/keys/vault.json    加密后的 Key（没有明文）
  state/logs/              启动日志
  workspace/               固定工作区


八、安全
----------------------------------------------------
  盘上不存 API Key 明文，只有密文。
  Key 只在启动时解一次，注入进程环境。
  口令别设太简单；盘丢了请当作已泄露并尽快换 Key。


====================================================
仓库与许可：见 README.md、LICENSE、NOTICE
====================================================
