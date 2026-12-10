ax 便携式 AI Agent 盘
=====================

本文里的 D: 只是示例。插到别的电脑上盘符可能变（Windows），Linux 下的设备名也会变
（sdb1 / sdc1 …）。永远按卷标 Ventoy 认盘，不要按设备名或盘符认。

【Windows】
  1. 插盘，打开盘根目录。
  2. 双击 Start-DSH.cmd（工作目录固定为盘内 workspace\）。
  3. 启动器会等到 3080 端口真正能应答，然后自动打开带 token 的地址。
     如果浏览器没弹出，看黑窗口里打印的 URL，或读 state\logs\dsh-url.txt。
  4. 首次 5~10 秒（要加载盘内 profile）；服务保持运行后再点约 0.5 秒。
  5. 停止：Stop-DSH.cmd。

  说明：
    - 不会再出现“DSH failed to start”这种误报——以前是管道缓冲导致读不到地址。
    - 如果提示“端口被占用”：多半是上次没有正常退出。先运行 Stop-DSH.cmd 再启动。
    - 日志：state\logs\dsh-start.out、dsh-start.err、ax-launch.log。

【Linux】
  1. 插盘。Ubuntu 桌面版会自动挂载到 /run/media/<用户名>/Ventoy，不需要手动 mount。
       查看挂载点：lsblk -f        （看 Ventoy 那一行最右的 MOUNTPOINTS 列）
       或直接看：  ls /run/media/$USER/Ventoy
     应该能看到 bin  linux-x64  runtime  state  workspace 这些目录。
  2. 启动（普通用户身份，不要用 sudo）：
       cd /run/media/$USER/Ventoy && sh Linux-Start.sh
  3. 把终端打印的地址贴进浏览器：
       http://127.0.0.1:3080/?token=...
  4. 验证服务确实在听：
       curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3080/
     返回 401 就是正常（未带 token 的请求会被拒），不是报错。
  5. 停止：在这个终端里按 Ctrl+C。

  只有系统没有自动挂载时，才手动挂（设备名必须自己用 lsblk 查，别照抄）：
       sudo mkdir -p /mnt/ax
       sudo mount -o uid=$(id -u),gid=$(id -g),exec /dev/sdX1 /mnt/ax
       cd /mnt/ax && sh Linux-Start.sh
     用完卸载：sudo umount /mnt/ax

  注意：
    - 不要用 sudo 跑 DSH/Linux-Start.sh：盘内状态会被写成 root 所有，
      之后普通用户和 Windows 侧可能读不了、改不动。以 root 运行脚本会给出警告。
    - 设备名不固定（可能是 sdb1，也可能是 sdc1）；按卷标 Ventoy + 容量约 59G 认盘，
      不要按 sdb/sdc 去猜，认错了可能动到系统盘。
    - 若出现 getcwd() failed: Input/output error，先 cd / 再重新执行；
      通常是 sudo 切换目录或挂载点刚变化导致，不影响启动。

【跨系统验收（这一步通过才算真的可用）】
  Windows 启动一次 → 正常使用 → Stop-DSH → Linux 启动一次 → 停 →
  回 Windows 再启动：会话历史、Bot 团队、工作区应当还是同一份。
  状态只有一份：state/dsh，不按平台分置。
  如果侧栏出现两个工作区条目（一个 D:\workspace、一个 /run/media/.../workspace），
  说明工作区 key 补丁没生效，需要反馈。

【性能（2026-12-08 修复）】
  冷启动从 81.5 秒降到约 3 秒，分两步修好：

  1) Windows Defender 逐文件扫描（占 60~70 秒）
     盘上 runtime 有 4.3 万个 .js，Defender 每个都要扫 20~36ms。
     解决：双击 Add-Exclusion.cmd（需要一次 UAC），把本盘加入排除。
     撤销：Remove-Exclusion.cmd。

  2) 启动器 ax.cmd 的双反斜杠路径错误（占 10.8 秒）
     盘根目录时 ROOT 以 \ 结尾，拼出 D:\\state 这样的双反斜杠路径，
     在 exFAT 上单个文件探测要 2.7 秒，4 次自检 = 10.8 秒。
     已改为先去掉结尾反斜杠。副作用修复：自检临时文件不再残留。

  随时可复测：双击 Measure-Start.cmd，看 state\logs\startup-timing.txt。
  正常值：port ready 3~7 秒（第一次开机后可能略高，属于文件缓存冷启动）。
【文件说明】
  根目录：
    Start-DSH.cmd / Start-DSH.ps1     Windows 启动（双击 .cmd 即可，.ps1 是实际逻辑）
    Stop-DSH.cmd  / Stop-DSH.ps1      Windows 停止（pid → 端口占用者 → runtime 三级兜底）
    Measure-Start.cmd / .ps1          冷启动计时，报告写到 state\logs\startup-timing.txt
    Add-Exclusion.cmd                 一次性：把本盘加入 Defender 排除（需 UAC）。不加则冷启动约 80 秒
    Remove-Exclusion.cmd              撤销上面的排除
    Clean-Stick.cmd                   交接前清理个人痕迹


    Set-Key.cmd / Set-Key.ps1        录入 API Key 到盘内加密库（掩码输入，Windows/Linux 共用）
    Set-Keys.cmd / Set-Keys.ps1       批量录入多厂商 Key（一次口令，菜单选择厂商）
    Fix-Clock-Windows.cmd            修复双系统时间差 8 小时（需管理员；只改 Windows 侧）
    Local-Models.cmd / .ps1          扫描本机本地大模型服务（Ollama/LM Studio/llama.cpp/vLLM）
    Repair-Sessions.cmd              修复跨系统后会话目录不一致导致的启动失败
    Linux-Start.sh                    Linux 启动（自动挂载后直接 sh 运行，不要 sudo）
    Update.cmd                        自助更新：查最新版 → 备份 → 重打补丁 → 401 验证 → 失败回滚
    Check-Update.cmd                  已并入 Update.cmd（有更新才动手，已是最新不做改动）
    README.txt                        本说明

  bin\：
    ax.cmd / ax.sh / ax-linux.sh      启动器核心：自检、环境重定向、拉起 agent
    vault.mjs                         密钥加解密（双层 AEAD）
    version-check.mjs                 版本检查逻辑
    get-dsh-version.mjs               读取当前 DSH 版本
    patches.mjs                       便携补丁（Node 版；Update 自动调用，可 --check 校验）

  profiles\：
    dsh.ini                           Windows 档：入口路径、端口 3080、环境变量
    dsh-linux.ini                     Linux 档
    compat.ini / _template.ini        兼容性表与模板，普通使用不用改

  runtime\win-x64\
    node\                             Node 24 运行时
    dsh\                              DSH 本体与依赖（4.3 万个文件，启动主要读这里）
    bin\dsh.cmd                       DSH 入口

  linux-x64\                          Linux 运行时（node + dsh）
  state\dsh\                          共享状态（Windows / Linux 同一份）
    profiles\                         DSH profile（含 DS Bot 插件与依赖）
    sessions\                         会话历史
    storages\                         会话缓存、工作区列表
    bot\                              DS Bot 团队数据
  state\logs\                         启动日志（排错先看这里）
  workspace\                          固定工作区
  cache\  tmp\                        缓存与临时文件，可随时清空
  iso\                                Ventoy 用 ISO 目录（本项目未使用）
【隐私清理（2026-12-08）】
  已从盘内清除：会话历史、会话缓存、Bot 团队数据、启动日志、临时文件、匿名标识、回收站内容。
  清理前的完整备份在本机（不在盘内）：
    C:\Users\<你的用户名>\.dsh\bot\workspace\_ax-fix\backup\stick-state-20261208
  复查结果：盘内文本文件中已无本机用户名 / 本机路径、无会话内容、无明文密钥。

  仍会看到、但属正常：
    System Volume Information、$RECYCLE.BIN —— Windows 自己建的，删不干净也不算隐私。
    若某次用完发现还有痕迹，双击 Clean-Stick.cmd 再清一次即可（下次启动自动建空团队）。

  换人或对外交付前：双击 Clean-Stick.cmd。
  注意：Defender 排除是按机器设置的；换一台电脑要再跑一次 Add-Exclusion.cmd 才能回到 3 秒启动。
【故障处理】
  1) 界面反复报 "state: 请求失败（HTTP 404）"、Bot 团队起不来
     state\logs\dsh-start.err 里若出现 "corrupt session log"：
       原因：某个会话目录是按路径命名的（--run-media-...--），而当前用
       AX_WORKSPACE_KEY=ax 的进程会把它判成不属于自己。
     现在 Start-DSH.cmd 启动前会自动把这类目录移到 state\quarantine\，
     仍卡住就手动双击 Repair-Sessions.cmd。
  2) 看不到聊天记录
     会话存放在 state\dsh\sessions\--AX_WORKSPACE_KEY-ax--\ 下；
     若这个目录被清掉，界面就看不到历史。清理前先备份 state 目录。
  3) 报错 “新建会话失败 … ENOENT … mkdir 'D:\state\dsh\bot\workspace'”
     原因：工作区注册表 state\dsh\storages\workspace.json 里存的是绝对路径，
     另一个系统写下的路径在当前系统不存在，DS Bot 建会话目录就失败。
     现在两个启动器都会在启动前调用 bin\normalize-workspace.mjs 按当前系统改写，
     Windows / Linux 来回切不用手动处理。仍有问题就手动运行：
       <盘>:\runtime\win-x64\node\node.exe <盘>:\bin\normalize-workspace.mjs --home <盘>:\state\dsh
  4) 冷启动又变慢（几十秒）
     检查 Defender 排除是否还在：Add-Exclusion.cmd 在这台机器上是否跑过。
     换机器后需要重新跑一次（排除是按机器设置的）。
  5) 启动后黑窗口提示 "port 3080 is already in use"
     上一次没退干净：先运行 Stop-DSH.cmd 再启动。

【更新】
  双击 Update.cmd 即可：先查 npm 最新版，只更新有变化的那一项；更新前自动备份到
  state\backup\update-<时间戳>\，失败自动回滚；验证 HTTP 401 后会把 DSH 停掉。
  更新前建议关掉 DSH（Update.cmd 会自动先停服务）；已是最新时不会启动服务。
  一键检查也已指向 Update.cmd（Check-Update.cmd 不再单独“只检查”）。
  日志：state\logs\update-<时间戳>.log。失败先看日志，备份不要手动删。
  更新工具只用盘内 Node，不需要 Python 或其它环境。

【双系统时间同步（重要）】
  现象：先进 Ubuntu 时间是对的，回到 Windows 就慢 8 小时（甚至更乱），
        会话时间戳跟着乱，“最近会话”排序异常。
  原因：主板 RTC 里存的是 UTC（Linux 正常按 UTC 读写），
        Windows 却把 RTC 当“本地时间”读，于是显示时间比真实时间慢 8 小时。
  修法：在 Windows 侧声明 RTC 存 UTC，Ubuntu 不用动。
        双击 Fix-Clock-Windows.cmd（需管理员，一次性），它会：
          - 设 RealTimeIsUniversal=1
          - 重启时间服务并联网校时
        然后重启一次，Windows 与 Ubuntu 就一致了。
  已写出的旧时间戳改不回来（属于历史记录），之后新建的会话正常。
  两系统都建议开启自动同步时间。
【协作层】
  已装 DS Bot 0.4.9（与 DSH 0.2.2-rc.5 配套），Windows/Linux 共用同一 profile。
  第一次打开后按 DS Bot 的界面创建/配置你的 Bot 团队。

【API Key（加密，不落盘明文）】
  本盘不会把 Key 写进磁盘（credentials-local 写盘已关闭）。
  vault 使用双层标准 AEAD：ChaCha20-Poly1305 内层 + AES-256-GCM 外层，
  两把独立密钥来自 scrypt(N=2^17) 的 64 字节输出；可选 keyfile 作为第二因子。
  篡改任意一层会认证失败，无法解密。

  1) 设置 Key（只需一次）：
     双击 Set-Key.cmd，按提示输入口令和 Key（都是掩码输入，不回显、不落明文）。
     它会调用 vault 把 Key 加密写进 state\keys\vault.json，Windows 与 Linux 共用。
     - 口令自己选好并记住：每次启动只需输入它一次，不用再输 Key。
     - 之后想换 Key：再双击 Set-Key.cmd，输入同一个口令即可覆盖。
     命令行等价写法（高级用户）：
       set AX_VAULT_PASSPHRASE=你的口令
       set AX_VAULT_VALUE=sk-...
       <盘>:\runtime\win-x64\node\node.exe <盘>:\bin\vault.mjs set DEEPSEEK_API_KEY
     Linux：
       export AX_VAULT_PASSPHRASE=你的口令
       export AX_VAULT_VALUE=sk-...
       <盘>/linux-x64/node/bin/node <盘>/bin/vault.mjs set DEEPSEEK_API_KEY

  1b) 想加别家的 Key（OpenAI / OpenRouter / Moonshot / ZAI / NVIDIA …）：
     加密库是通用的「名称 = 值」存储，不限于 DeepSeek，多把可以共存。
       双击 Set-Key.cmd                     默认名称 DEEPSEEK_API_KEY
       双击 Set-Key.cmd OPENAI_API_KEY      直接指定名称
     名称要用 DSH 认的环境变量名（大多是 <PROVIDER>_API_KEY）。DSH 内置识别的包括：
       DEEPSEEK_API_KEY、OPENAI_API_KEY、OPENROUTER_API_KEY、MOONSHOT_API_KEY、
       ZAI_API_KEY、NVIDIA_API_KEY、TOGETHER_API_KEY、CLOUDFLARE_API_KEY、
       QWEN_TOKEN_PLAN_API_KEY 等。
     启动时 Start-DSH / Linux-Start 会一次性把所有已存名称注入 DSH 进程环境，
     不需要逐个配置。
     查看已存名称（不显示值）：输口令后运行
       <盘>:\runtime\win-x64\node\node.exe <盘>\bin\vault.mjs list
     删除某一把：把 list 换成 remove <名称>。
     若那家服务还需要自定义 baseURL / 模型名 / 非标准变量名，那属于 DSH 的
     provider 配置（在界面里配），不是加密库的职责。
     一次录多把（推荐）：双击 Set-Keys.cmd —— 输一次口令，然后从菜单选厂商
     （或选 c 自定义名称），逐把掩码输入值，可连续添加多把。
     注意：厂商靠“变量名”区分，不是靠 Key 内容猜；名称不填就默认 DeepSeek。

  1c) 用插盘电脑本地跑的大模型（Ollama / LM Studio / llama.cpp / vLLM）：
     盘本身不带模型（没 GPU、56G 也放不下），但 DSH 可以直接调本机的推理服务。
     1. 在本机先跑起服务（如 ollama serve），双击 Local-Models.cmd 扫描；
        它会列出端口、地址和可用模型。
     2. DSH 界面 → 设置 → 模型 → 添加模型提供商 → 选“自定义模型 API”：
        Provider ID 取个小写名（如 ollama）
        API 协议选 OpenAI Chat Completions
        API 地址填扫描到的地址（如 http://127.0.0.1:11434/v1）
        API 密钥留空（本地服务不需要）
        点“获取可用模型”，勾选后创建。
     注意：本地模型只存在于跑它的那台电脑；换电脑、换系统都要各自装服务。

  1d) 内置目录里没有的厂商（例如 LongCat）怎么接：
     凭据名不是随便起的，由 Provider ID 派生：
        环境变量名 = Provider ID 全大写 + 非字母数字转下划线 + 末尾加 _API_KEY
        例：Provider ID = longcat      → LONGCAT_API_KEY
            Provider ID = longcat-key  → LONGCAT_KEY_API_KEY
     步骤：
       1. 先用 Set-Keys.cmd 选 c，把值存到上面算出来的名字下；
       2. DSH → 设置 → 模型 → 添加模型提供商 → 自定义模型 API：
          Provider ID 用同一个 id，协议按厂商文档选（多数选 OpenAI Chat Completions），
          填 API 地址和模型 ID，密钥留空（留空即用环境认证，界面会显示它认的变量名）。
     注意：随便起名不会被识别；名字对不上时界面会提示“未检测到环境变量”。

  1f) 重要：不要在“设置 → 模型”的密钥框里填 Key
     界面上填的密钥只存在内存里，重启就没了（补丁禁止把凭据写成明文文件）。
     正确做法：
       1. 用 Set-Keys.cmd 把 Key 存进加密库（会按厂商变量名存，如 MOONSHOT_API_KEY）；
       2. 设置 → 模型 → 添加/编辑该提供商，只填 API 地址和模型；
       3. 密钥框留空 —— 界面会显示“留空使用环境认证（XXX_API_KEY）”；
       4. 重启后只输一次口令，提供商即可用。
     判断标准：重启后如果又要你填 Key，说明这一步是在界面填的，没走加密库。
     名字必须两边一致：加密库里的名称 == 该提供商的“密钥环境变量名（apiKeyEnv）”。
     界面按 Provider ID 派生，例如 Provider ID 填 moonshotai-cn 会派生成
     MOONSHOTAI_CN_API_KEY；而厂商目录的标准名是 MOONSHOT_API_KEY。对不上就永远找不到。
     核对办法：双击 Check-Keys.cmd，它会列出加密库里的名称；
     再对照 DSH 里该提供商显示的“留空使用环境认证（XXX）”，两边写成同一个即可。

  2) 更强的第二因子（可选，推荐）：keyfile 放手机或另一块 U 盘，不要放本盘。
       node <盘>/bin/vault.mjs keygen <另一块盘>:/ax-vault.key
       把路径写进 state/keys/keyfile.path（或设 AX_VAULT_KEYFILE）。
     之后解密必须同时有口令 + keyfile；缺一不可。

  3) 每次启动 Start-DSH / Linux-Start 只提示一次口令，Key 只注入进程环境。

【状态】
  只有一份：state/dsh（会话、storages、profiles、bot/ 团队状态）。
  Windows 与 Linux 共用，不按平台分置。
  工作区固定为盘内 workspace/。

【目录】
  bin\ax.cmd / bin\ax.sh     启动器
  profiles\dsh.ini / dsh-linux.ini
  runtime\win-x64\           Windows 运行时（Node + DSH + DS Bot）
  linux-x64\                 Linux 运行时（Node + DSH + DS Bot）
  state\dsh\                 共享状态 + DS Bot 团队
  workspace\                 固定工作区
  state\logs\                启动日志（排错先看这里）

【已打补丁】
  DSH 0.2.2-rc.5：附件 link→copy、POSIX 会话 link→copy、凭据检查/写盘关闭。
  DS Bot 0.4.9：home-lock / ledger 的硬链接锁增加 EISDIR 回退。
  升级 DSH 或 DS Bot 后必须重打补丁（D:\bin\patches.mjs，Node 版，Update 自动调用）。

【已知限制】
  - 侧栏按绝对路径分组的“合并”仍需 DSH 源码补丁（进行中）。
  - AX_WORKSPACE_KEY 只在进程环境里有值时才生效；若某次在 Linux 侧以
    不带该变量的方式启动 DSH，写出的会话目录会按路径命名，之后在 Windows
    侧（key 生效）会被判成 corrupt。已加两道防线：Linux-Start.sh 显式导出该
    变量；Start-DSH.cmd 启动前自动隔离不符合命名规则的会话目录。
  - exFAT 无权限位/ACL，无法做真正的系统访问拦截；只能主机侧收紧。
  - macOS 运行时未预置。
  - 最低系统：Windows 10 1809+ / Ubuntu 20.04+。

强口令（建议 6 词随机）+ 独立 keyfile + 本盘不存明文。
