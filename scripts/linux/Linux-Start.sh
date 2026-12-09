#!/bin/sh
# Linux-Start.sh - start the portable DSH on Linux (workspace fixed on the disk)
#
# 用法：sh <挂载点>/Linux-Start.sh     不要用 sudo。
# 用 sudo 跑会让 DSH 以 root 身份写盘内状态，之后普通用户/Windows 侧可能读不了或改不动。

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
mkdir -p "$ROOT/workspace" || exit 1
cd "$ROOT/workspace" || exit 1

# 端口从 profiles/dsh-linux.ini 读，取不到用 3080
PORT=$(sed -n 's/^[[:space:]]*port[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$ROOT/profiles/dsh-linux.ini" 2>/dev/null | tail -n 1)
[ -n "$PORT" ] || PORT=3080

if [ "$(id -u)" = "0" ]; then
    echo '[警告] 正在以 root 运行。盘内状态会被写成 root 所有，普通用户和 Windows 侧可能无法再改。' >&2
    echo '       建议退出后改用普通用户：sh '"$ROOT"'/Linux-Start.sh' >&2
fi

if command -v curl >/dev/null 2>&1; then
    CODE=$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/" 2>/dev/null)
    case "$CODE" in
        200|401|403)
            echo "DSH 已经在运行：http://127.0.0.1:$PORT"
            echo "如果浏览器没打开，用上次打印的带 token 的地址；或先停掉旧进程再启动。"
            exit 0
            ;;
    esac
fi

if [ -f "$ROOT/state/keys/vault.json" ]; then
    if [ -z "${AX_VAULT_PASSPHRASE:-}" ]; then
        printf 'Vault passphrase: ' >&2
        stty -echo 2>/dev/null || true
        IFS= read -r AX_VAULT_PASSPHRASE
        stty echo 2>/dev/null || true
        printf '\n' >&2
        export AX_VAULT_PASSPHRASE
    fi
    NODE="$ROOT/linux-x64/node/bin/node"
    VAULT_ENV=$("$NODE" "$ROOT/bin/vault.mjs" shell) || {
        echo 'vault unlock failed (wrong passphrase?)' >&2
        exit 1
    }
    eval "$VAULT_ENV"
fi

# 跨系统会话归组：DSH 的补丁用 AX_WORKSPACE_KEY 决定会话目录名。
# 这里显式兜底导出一次，避免某些启动路径（sudo、子进程）丢掉它之后
# 在 Linux 侧写出按路径命名的会话目录，回到 Windows 就被判成 corrupt。
AX_WORKSPACE_KEY="${AX_WORKSPACE_KEY:-ax}"
export AX_WORKSPACE_KEY

# 工作区注册表里存的是绝对路径，另一个系统写下的路径在这边不存在，
# 会导致“新建会话失败：ENOENT … bot\workspace”。启动前按当前系统改写一次。
if [ -x "$ROOT/linux-x64/node/bin/node" ] && [ -f "$ROOT/bin/normalize-workspace.mjs" ]; then
    "$ROOT/linux-x64/node/bin/node" "$ROOT/bin/normalize-workspace.mjs" --home "$ROOT/state/dsh" \
        || echo "[警告] 工作区路径归一化失败，会话可能打不开" >&2
fi

AX_RUNTIME_ROOT="$ROOT" exec sh "$ROOT/bin/ax.sh" dsh-linux
