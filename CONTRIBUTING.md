# 贡献说明

- 补丁必须**幂等**，并提供 `--check`；重复执行不产生二次修改。
- 补丁锚点必须精确；上游版本变化时应显式失败，不得静默跳过。
- 不要提交密钥、会话、日志、个人路径、盘序列号或任何用户数据。
- 版本升级需同时更新：`docs/architecture.md`、`CHANGELOG.md`、补丁锚点。
- 测试至少覆盖：Windows 启动、Linux 启动、exFAT 会话写入、vault 解密/篡改。
- 提交信息使用 `type(scope): summary`，例如 `fix(vault): reject tampered ct2`。

## 本地验证

```bash
python patches/patch_dsh.py --check   # 若脚本提供 check
python patches/patch_workspace_key.py --check
node scripts/windows/get-dsh-version.mjs
node tools/version-check.mjs --text
```
