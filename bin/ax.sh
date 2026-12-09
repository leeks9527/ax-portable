#!/bin/sh
# =====================================================================
# ax.sh — 便携式 AI Agent 启动器（类 Unix 入口）
#
# 职责（对应《便携式 AI Agent 运行环境实施方案》V1.1 第 5.1 节）：
#   1. 由脚本自身位置反推盘根，不依赖盘符或挂载点；
#   2. 读取 profiles/<name>.ini，校验并解析声明式配置；
#   3. 只在自身进程环境中注入重定向变量（不写宿主环境、不写 shell 启动文件）；
#   4. 自检通过后 exec 转交 agent，退出码与信号语义原样传递。
#
# 配置格式为严格 key=value（说明见 profiles/_template.ini 与 README.md）。
# 依赖 POSIX sh 与常见系统命令；缺失的工具只影响对应自检项，对应项会显式“跳过”。
# =====================================================================

AX_VERSION="0.1.0"
set -u

CR=$(printf '\r')
root_ok=0
fail_count=0
warn_count=0
pass_count=0
skip_count=0
verbose=0
log_file=""
conflict_names=""
env_names=""
section=""
agent_name=""
agent_bin_raw=""
agent_args_raw=""
agent_requires=""
agent_port=""
ax_k=""
ax_v=""

# 通用重定向变量：profile 的 [env] 不得覆盖这些名字（V1.1 5.3）。
core_vars="AGENT_ROOT AX_PROFILE AX_PLATFORM PATH TMPDIR TEMP TMP XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME APPDATA LOCALAPPDATA npm_config_cache npm_config_prefix npm_config_tmp UV_CACHE_DIR UV_PYTHON_INSTALL_DIR MISE_CONFIG_DIR MISE_DATA_DIR MISE_CACHE_DIR MISE_STATE_DIR MISE_TMP_DIR HF_HOME OLLAMA_MODELS GIT_CONFIG_GLOBAL HISTFILE"

ph_root='{{ROOT}}'
ph_platform='{{PLATFORM}}'
ph_runtime='{{RUNTIME}}'
ph_ext='{{SCRIPT_EXT}}'

err()  { printf 'ax: %s\n' "$*" >&2; }
warn() { printf '[警告] %s\n' "$*" >&2; }
note() { [ "${AX_QUIET:-0}" = 1 ] || printf '%s\n' "$*"; }

log_line() {
    [ -n "$log_file" ] || return 0
    printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || printf '?')" "$*" \
        >>"$log_file" 2>/dev/null || true
}

die() {
    ax_code=$1
    shift
    log_line "失败($ax_code): $*"
    err "$*"
    exit "$ax_code"
}

usage() {
    cat <<'EOF'
用法:
  ax <profile> [agent 参数...]      加载 profile 并启动 agent
  ax --check <profile>              只做自检，不启动
  ax --dry-run <profile> [参数...]  打印将注入的变量与最终命令，不启动
  ax --list                         列出可用的 agent profile
  ax --help | --version

选项必须写在 profile 名称之前；profile 名称之后的参数原样传给 agent。
例如 ax mock --exit 7 中的 --exit 7 属于 mock agent，不属于 ax。

环境变量:
  AX_PLATFORM=<id>   覆盖平台标识（测试或指定档位时用）
  AX_QUIET=1         只输出警告与错误

退出码: 0 成功 / 1 用法错误 / 2 配置错误 / 3 自检失败 / 其它为 agent 自身退出码。
EOF
}

trim() {
    ax_s=$1
    ax_s=${ax_s#"${ax_s%%[![:space:]]*}"}
    ax_s=${ax_s%"${ax_s##*[![:space:]]}"}
    printf '%s' "$ax_s"
}

# 解析 {{ROOT}} / {{PLATFORM}} / {{SCRIPT_EXT}} 占位符（纯 POSIX 参数展开，无 sed）。
subst() {
    ax_s=$1
    while :; do
        case $ax_s in
            *"$ph_root"*)
                ax_s=${ax_s%%"$ph_root"*}$ROOT${ax_s#*"$ph_root"} ;;
            *) break ;;
        esac
    done
    while :; do
        case $ax_s in
            *"$ph_platform"*)
                ax_s=${ax_s%%"$ph_platform"*}$PLATFORM${ax_s#*"$ph_platform"} ;;
            *) break ;;
        esac
    done
    while :; do
        case $ax_s in
            *"$ph_runtime"*)
                ax_s=${ax_s%%"$ph_runtime"*}"$RUNTIME_ROOT/$PLATFORM"${ax_s#*"$ph_runtime"} ;;
            *) break ;;
        esac
    done
    while :; do
        case $ax_s in
            *"$ph_ext"*)
                ax_s=${ax_s%%"$ph_ext"*}$SCRIPT_EXT${ax_s#*"$ph_ext"} ;;
            *) break ;;
        esac
    done
    printf '%s' "$ax_s"
}

# 读取一个变量的当前值（优先 printenv，避免 eval 处理值中的空格）。
env_value() {
    if command -v printenv >/dev/null 2>&1; then
        printenv "$1" 2>/dev/null || true
    else
        eval "printf '%s' \"\${$1-}\""
    fi
}

# ---------------------------------------------------------------------
# 1. 由脚本位置反推盘根（含符号链接解析，不依赖 readlink -f）
# ---------------------------------------------------------------------
ax_self=$0
case $ax_self in
    */*) ;;
    *) ax_found=$(command -v "$ax_self" 2>/dev/null || true); [ -n "${ax_found:-}" ] && ax_self=$ax_found ;;
esac
while [ -h "$ax_self" ]; do
    ax_link=$(readlink "$ax_self" 2>/dev/null || true)
    [ -n "$ax_link" ] || break
    case $ax_link in
        /*) ax_self=$ax_link ;;
        *) ax_self=$(dirname "$ax_self")/$ax_link ;;
    esac
done
ax_self_dir=$(dirname "$ax_self")
ROOT=$(CDPATH= cd -- "$ax_self_dir/.." 2>/dev/null && pwd -P) ||
    die 3 "无法定位盘根目录（脚本位置: $ax_self）"

# ---------------------------------------------------------------------
# 2. 平台识别（V1.1 4.6 的档位键；glibc 细分档位见 profiles/compat.ini，
#    原型未接入 glibc 版本探测，见 README 偏差说明）
# ---------------------------------------------------------------------
ax_os=$(uname -s 2>/dev/null || printf unknown)
ax_arch=$(uname -m 2>/dev/null || printf unknown)
case $ax_os in
    Linux*)   PLATFORM="linux-$ax_arch" ;;
    Darwin*)  PLATFORM="darwin-$ax_arch" ;;
    MINGW*|MSYS*|CYGWIN*) PLATFORM="msys-$ax_arch" ;;
    *)        PLATFORM=$(printf '%s-%s' "$ax_os" "$ax_arch" | tr '[:upper:]' '[:lower:]') ;;
esac
case $ax_arch in
    x86_64|amd64) PLATFORM=$(printf '%s' "$PLATFORM" | sed 's/-x86_64$/-x64/;s/-amd64$/-x64/') ;;
    arm64|aarch64) PLATFORM=$(printf '%s' "$PLATFORM" | sed 's/-arm64$/-arm64/;s/-aarch64$/-arm64/') ;;
esac
case ${AX_PLATFORM:-} in
    '') ;;
    *) PLATFORM=$AX_PLATFORM ;;
esac
SCRIPT_EXT=""
# 运行时根：默认盘内 runtime/；Linux/macOS 运行时位于原生分区时由 AX_RUNTIME_ROOT 指定
RUNTIME_ROOT=${AX_RUNTIME_ROOT:-"$ROOT/runtime"}

# ---------------------------------------------------------------------
# 3. 参数解析：选项必须在 profile 之前，其后参数原样透传
# ---------------------------------------------------------------------
mode=run
while [ $# -gt 0 ]; do
    case $1 in
        --check)      mode=check;  shift ;;
        --dry-run|-n) mode=dryrun; shift ;;
        --list)       mode=list;   shift ;;
        --help|-h)    mode=help;   shift ;;
        --version|-V) mode=version; shift ;;
        --)           shift; break ;;
        -*) die 1 "未知选项: $1（用 --help 查看用法）" ;;
        *) break ;;
    esac
done

list_profiles() {
    printf '可用的 agent profile（%s/profiles）:\n' "$ROOT"
    printf '  %-12s %s\n' "名称" "显示名"
    ax_n=0
    for ax_f in "$ROOT"/profiles/*.ini; do
        [ -f "$ax_f" ] || continue
        case $(basename "$ax_f") in
            _*|compat.ini) continue ;;
        esac
        grep -q '^bin=' "$ax_f" 2>/dev/null || continue
        ax_base=$(basename "$ax_f" .ini)
        ax_disp=$(sed -n 's/^name=//p' "$ax_f" 2>/dev/null | head -n 1)
        printf '  %-12s %s\n' "$ax_base" "${ax_disp:-$ax_base}"
        ax_n=$((ax_n + 1))
    done
    [ "$ax_n" -gt 0 ] || printf '  （未找到可启动的 profile）\n'
}

case $mode in
    help)    usage; exit 0 ;;
    version) printf 'ax %s (prototype)\n' "$AX_VERSION"; exit 0 ;;
    list)    list_profiles; exit 0 ;;
esac

[ $# -gt 0 ] || { usage >&2; exit 1; }
profile=$1
shift
case $profile in
    ''|[!A-Za-z0-9_]*) die 2 "profile 名称非法: '$profile'（只允许字母、数字、下划线、连字符）" ;;
    *[!A-Za-z0-9_-]*) die 2 "profile 名称非法: '$profile'（只允许字母、数字、下划线、连字符）" ;;
esac
cfg="$ROOT/profiles/$profile.ini"
if [ ! -f "$cfg" ]; then
    if [ -f "$ROOT/profiles/$profile.toml" ]; then
        die 2 "只找到 $profile.toml：原型配置格式为 key=value 的 .ini，偏差说明见 prototype/README.md"
    fi
    die 2 "未找到配置: $cfg（用 --list 查看可用 profile）"
fi
case $profile in
    compat) die 2 "profiles/compat.ini 是兼容档位表，不是 agent 配置" ;;
    _*)     die 2 "profiles/$profile.ini 是模板；复制为新的 <name>.ini 并填写 [agent].bin 后再用" ;;
esac

# ---------------------------------------------------------------------
# 4. 读取声明式配置
# ---------------------------------------------------------------------
parse_env() {
    ax_ek=$1
    ax_ev=$2
    case $ax_ek in
        ''|[!A-Za-z_]*) warn "[env] 非法变量名: '$ax_ek'（已忽略）"; return ;;
        *[!A-Za-z0-9_]*) warn "[env] 非法变量名: '$ax_ek'（已忽略）"; return ;;
    esac
    case " $core_vars " in
        *" $ax_ek "*) warn "[env] $ax_ek 与启动器通用变量同名，profile 不能覆盖，已忽略"; return ;;
    esac
    case " $env_names " in
        *" $ax_ek "*) warn "[env] $ax_ek 重复定义，后值覆盖前值" ;;
    esac
    env_names="$env_names $ax_ek"
    ax_ev=$(subst "$ax_ev")
    export "$ax_ek=$ax_ev" || warn "[env] 无法设置 $ax_ek"
}

while IFS='=' read -r ax_k ax_v; do
    ax_k=${ax_k%"$CR"}
    ax_v=${ax_v%"$CR"}
    ax_k=$(trim "$ax_k")
    ax_v=$(trim "$ax_v")
    [ -n "$ax_k" ] || continue
    case $ax_k in
        '#'*) continue ;;
        '['*) section=$ax_k; continue ;;
    esac
    case $section in
        '')
            warn "[$profile] 字段不在任何配置节内，已忽略: $ax_k" ;;
        '[agent]')
            case $ax_k in
                name)     agent_name=$ax_v ;;
                bin)      agent_bin_raw=$ax_v ;;
                args)     agent_args_raw=$ax_v ;;
                requires) agent_requires=$ax_v ;;
                port)     agent_port=$ax_v ;;
                *) warn "[$profile] 未知字段 [agent].$ax_k，已忽略" ;;
            esac ;;
        '[env]')
            parse_env "$ax_k" "$ax_v" ;;
        *)
            warn "[$profile] 未知配置节 $section，字段 $ax_k 已忽略" ;;
    esac
done < "$cfg"

if [ -z "$agent_bin_raw" ]; then
    case $profile in
        _*|compat) die 2 "profiles/$profile.ini 不是 agent 配置（模板/档位表没有 [agent].bin）" ;;
    esac
    die 2 "配置缺少 [agent].bin: $cfg"
fi
case $agent_bin_raw in
    /*)        die 2 "bin 不允许绝对路径（V1.1 原则四：配置零绝对路径）: $agent_bin_raw" ;;
    [A-Za-z]:*) die 2 "bin 不允许盘符绝对路径（V1.1 原则四：配置零绝对路径）: $agent_bin_raw" ;;
esac
case $agent_bin_raw in
    *"$ph_root"*|*"$ph_runtime"*) ;;
    *) die 2 "bin 必须使用 {{ROOT}} 或 {{RUNTIME}} 占位符: $agent_bin_raw" ;;
esac
AGENT_BIN=$(subst "$agent_bin_raw")
AGENT_ARGS=$(subst "$agent_args_raw")

if [ -n "$agent_port" ]; then
    case $agent_port in
        *[!0-9]*) die 2 "port 必须为 0-65535 的整数: $agent_port" ;;
    esac
    if [ "$agent_port" -lt 1 ] || [ "$agent_port" -gt 65535 ]; then
        die 2 "port 超出范围 1-65535: $agent_port"
    fi
fi

# ---------------------------------------------------------------------
# 5. 目录骨架（V1.1 4.4 / 8.2；缺失时创建，失败由自检报告）
# ---------------------------------------------------------------------
ensure_dir() {
    [ -d "$1" ] || mkdir -p "$1" 2>/dev/null || warn "无法创建目录: $1"
}

mkdirs() {
    for ax_d in \
        state state/xdg/config state/xdg/data state/xdg/state state/win/appdata \
        state/mise state/mise/state state/git state/history state/logs \
        cache cache/xdg cache/win/localappdata cache/npm cache/npm-global \
        cache/uv cache/mise cache/hf cache/models \
        tmp workspace iso
    do
        ensure_dir "$ROOT/$ax_d"
    done
}

# ---------------------------------------------------------------------
# 6. 自检（V1.1 5.4 表 10 中可离线判断的项）
# ---------------------------------------------------------------------
ck_pass() { pass_count=$((pass_count + 1)); [ "$verbose" = 1 ] && printf '[通过] %s\n' "$*"; return 0; }
ck_warn() { warn_count=$((warn_count + 1)); printf '[警告] %s\n' "$*"; return 0; }
ck_fail() { fail_count=$((fail_count + 1)); printf '[失败] %s\n' "$*"; return 0; }
ck_skip() { skip_count=$((skip_count + 1)); [ "$verbose" = 1 ] && printf '[跳过] %s\n' "$*"; return 0; }

probe_writable() {
    ax_dir=$ROOT/$1
    ax_label=$2
    if [ ! -d "$ax_dir" ]; then
        ck_fail "$ax_label 目录不存在: $1（目录骨架未建立）"
        return 0
    fi
    ax_probe=$ax_dir/.ax-probe-$$
    if ( : >"$ax_probe" ) 2>/dev/null; then
        rm -f "$ax_probe" 2>/dev/null || true
        ck_pass "$ax_label 可写"
    else
        ck_fail "$ax_label 不可写: $ax_dir（检查挂载是否为只读、权限或 exFAT 访问问题）"
    fi
}

check_port() {
    if [ -z "$agent_port" ]; then
        ck_skip "profile 未声明 port，跳过端口占用检查"
        return 0
    fi
    ax_busy=0
    if command -v ss >/dev/null 2>&1; then
        ss -ltn 2>/dev/null | awk 'NR>1 {print $4}' | grep -Eq "[:.]$agent_port$" && ax_busy=1
    elif command -v lsof >/dev/null 2>&1; then
        lsof -nP -iTCP:"$agent_port" -sTCP:LISTEN >/dev/null 2>&1 && ax_busy=1
    elif command -v netstat >/dev/null 2>&1; then
        netstat -an 2>/dev/null | grep -i 'listen' | grep -Eq "[:.]$agent_port[[:space:]]" && ax_busy=1
    else
        ck_skip "无 ss/lsof/netstat，跳过端口占用检查"
        return 0
    fi
    if [ "$ax_busy" = 1 ]; then
        ck_fail "端口 $agent_port 已被占用（换端口或先停占用进程）"
    else
        ck_pass "端口 $agent_port 空闲"
    fi
}

check_fs() {
    ax_fs=""
    case $ax_os in
        Linux*)
            if df -PT "$ROOT" >/dev/null 2>&1; then
                ax_fs=$(df -PT "$ROOT" 2>/dev/null | tail -n 1 | awk '{print $2}')
            fi ;;
        Darwin*)
            ax_fs=$(stat -f %T "$ROOT" 2>/dev/null || true) ;;
        *) ax_fs="" ;;
    esac
    ax_low=$(printf '%s' "$ax_fs" | tr '[:upper:]' '[:lower:]')
    case $ax_low in
        '') ck_skip "无法识别根目录文件系统类型（平台或工具受限）" ;;
        *exfat*) ck_warn "根目录位于 exFAT（$ax_fs）：运行时目录不要放在该分区（V1.1 4.5）" ;;
        *) ck_pass "根目录文件系统: $ax_fs" ;;
    esac
}

check_case() {
    ax_c1=$ROOT/tmp/.ax-case-probe-$$
    ax_c2=$ROOT/tmp/.AX-CASE-PROBE-$$
    if ( : >"$ax_c1" ) 2>/dev/null; then
        if [ -e "$ax_c2" ]; then
            ck_pass "文件系统大小写不敏感（NTFS/exFAT 常态，workspace 命名注意冲突）"
        else
            ck_pass "文件系统大小写敏感"
        fi
        rm -f "$ax_c1" "$ax_c2" 2>/dev/null || true
    else
        ck_skip "无法在 tmp 创建大小写探测文件"
    fi
}

check_space() {
    if command -v df >/dev/null 2>&1; then
        ax_avail=$(df -Pk "$ROOT" 2>/dev/null | tail -n 1 | awk '{print $4}')
        case $ax_avail in
            ''|*[!0-9]*) ck_skip "无法读取剩余空间" ;;
            *)
                if [ "$ax_avail" -lt 102400 ]; then
                    ck_warn "剩余空间不足 100 MB（${ax_avail} KB）：按 V1.1 5.5 触发缓存回收"
                else
                    ck_pass "剩余空间 ${ax_avail} KB"
                fi ;;
        esac
    else
        ck_skip "无 df，跳过剩余空间检查"
    fi
}

run_checks() {
    verbose=$1
    root_ok=0
    if [ -d "$ROOT/bin" ] && [ -d "$ROOT/profiles" ]; then
        root_ok=1
        ck_pass "根目录可达（bin/、profiles/ 均存在）"
    else
        ck_fail "根目录不可达: $ROOT（缺 bin/ 或 profiles/，请确认盘已挂载、目录结构完整）"
        return 0
    fi

    probe_writable state "state"
    probe_writable cache "cache"
    probe_writable tmp "tmp"
    probe_writable workspace "workspace"

    ck_pass "profile 合法: $profile（[agent].bin 已解析）"

    if [ ! -e "$AGENT_BIN" ]; then
        ck_fail "运行时入口不存在: $AGENT_BIN（补齐 runtime/$PLATFORM 或修正 bin 字段）"
    elif [ -d "$AGENT_BIN" ]; then
        ck_fail "bin 指向目录而非可执行文件: $AGENT_BIN"
    elif [ ! -x "$AGENT_BIN" ]; then
        ck_fail "入口没有可执行位: $AGENT_BIN（chmod +x；exFAT 会丢失权限位）"
    else
        ck_pass "运行时入口存在且可执行"
    fi

    if [ -n "$agent_requires" ]; then
        ax_old_ifs=$IFS
        IFS=','
        for ax_r in $agent_requires; do
            ax_r=$(trim "$ax_r")
            [ -n "$ax_r" ] || continue
            if [ -d "$RUNTIME_ROOT/$PLATFORM/$ax_r" ]; then
                ck_pass "运行时依赖存在: $ax_r"
            else
                ck_fail "缺少运行时依赖: runtime/$PLATFORM/$ax_r（V1.1 表 9 requires 字段）"
            fi
        done
        IFS=$ax_old_ifs
    else
        ck_pass "未声明运行时依赖（requires 为空）"
    fi

    if [ ! -f "$ROOT/bin/ax.sh" ]; then
        ck_fail "类 Unix 入口缺失: bin/ax.sh"
    elif [ ! -x "$ROOT/bin/ax.sh" ]; then
        ck_warn "bin/ax.sh 没有可执行位（chmod +x）"
    else
        ck_pass "入口 ax.sh 存在且可执行"
    fi
    if [ ! -f "$ROOT/bin/ax.cmd" ]; then
        ck_warn "Windows 入口缺失: bin/ax.cmd（跨平台盘建议保留）"
    fi

    check_port
    check_fs
    check_case
    check_space
    ck_skip "时钟偏差检查需要联网，离线自检不覆盖（V1.1 表 10）"
}

# ---------------------------------------------------------------------
# 7. 进程级环境注入（V1.1 5.2 / 5.6：覆盖而不合并，冲突只告警）
# ---------------------------------------------------------------------
inject() {
    ax_in_name=$1
    ax_in_new=$2
    ax_in_old=$(env_value "$ax_in_name")
    if [ -n "$ax_in_old" ] && [ "$ax_in_old" != "$ax_in_new" ]; then
        conflict_names="$conflict_names $ax_in_name"
        log_line "冲突: 宿主 $ax_in_name=$ax_in_old -> 本次覆盖为 $ax_in_new"
    fi
    export "$ax_in_name=$ax_in_new"
}

inject_all() {
    inject AGENT_ROOT "$ROOT"
    inject AX_PROFILE "$profile"
    inject AX_PLATFORM "$PLATFORM"
    inject TMPDIR "$ROOT/tmp"
    inject TEMP "$ROOT/tmp"
    inject TMP "$ROOT/tmp"
    inject XDG_CONFIG_HOME "$ROOT/state/xdg/config"
    inject XDG_DATA_HOME "$ROOT/state/xdg/data"
    inject XDG_CACHE_HOME "$ROOT/cache/xdg"
    inject XDG_STATE_HOME "$ROOT/state/xdg/state"
    inject APPDATA "$ROOT/state/win/appdata"
    inject LOCALAPPDATA "$ROOT/cache/win/localappdata"
    inject npm_config_cache "$ROOT/cache/npm"
    inject npm_config_prefix "$ROOT/cache/npm-global"
    inject npm_config_tmp "$ROOT/tmp/npm"
    inject UV_CACHE_DIR "$ROOT/cache/uv"
    inject UV_PYTHON_INSTALL_DIR "$RUNTIME_ROOT/$PLATFORM/python"
    inject MISE_CONFIG_DIR "$ROOT/state/mise"
    inject MISE_DATA_DIR "$ROOT/state/mise/data"
    inject MISE_CACHE_DIR "$ROOT/cache/mise"
    inject MISE_STATE_DIR "$ROOT/state/mise/state"
    inject MISE_TMP_DIR "$ROOT/tmp/mise"
    inject HF_HOME "$ROOT/cache/hf"
    inject OLLAMA_MODELS "$ROOT/cache/models"
    inject GIT_CONFIG_GLOBAL "$ROOT/state/git/config"
    inject HISTFILE "$ROOT/state/history/sh_history"
    # V1.1 5.6：盘内运行时目录置于 PATH 最前，宿主 PATH 原样保留在后
    PATH="$RUNTIME_ROOT/$PLATFORM/bin:$ROOT/runtime/$PLATFORM/node/bin:$PATH"
    export PATH
}

# ---------------------------------------------------------------------
# 8. 主流程
# ---------------------------------------------------------------------
case $mode in
    check)
        mkdirs
        run_checks 1
        printf '\n结论: 通过 %d · 警告 %d · 失败 %d · 跳过 %d\n' \
            "$pass_count" "$warn_count" "$fail_count" "$skip_count"
        if [ "$fail_count" -gt 0 ]; then
            err "自检未通过（$fail_count 项失败）"
            exit 3
        fi
        exit 0 ;;
    dryrun)
        inject_all
        printf '# ax %s 试运行（不会启动进程）\n' "$AX_VERSION"
        printf '# 盘根: %s\n' "$ROOT"
        printf '# profile: %s（%s）\n' "$profile" "${agent_name:-$profile}"
        printf '# 平台: %s\n' "$PLATFORM"
        printf '\n[将注入的环境变量]\n'
        for ax_n in $core_vars $env_names; do
            printf '  %s=%s\n' "$ax_n" "$(env_value "$ax_n")"
        done
        printf '\n[将确认/创建的目录]\n'
        printf '  %s/{state,cache,tmp,workspace,iso}\n' "$ROOT"
        printf '\n[命令]\n  %s' "$AGENT_BIN"
        set -f
        for ax_a in $AGENT_ARGS; do printf ' %s' "$ax_a"; done
        for ax_a in "$@"; do printf ' "%s"' "$ax_a"; done
        set +f
        printf '\n\n[cwd] %s（保持不变，agent 直接读写宿主项目）\n' "$(pwd)"
        exit 0 ;;
    run)
        mkdirs
        log_file="$ROOT/state/logs/ax-launch.log"
        run_checks 0
        if [ "$fail_count" -gt 0 ]; then
            err "自检未通过（$fail_count 项失败），已拒绝启动；用 --check 查看完整自检"
            exit 3
        fi
        inject_all
        # 5.6 规则四的告警只写日志：Windows 固有 TEMP/APPDATA 等每次都会“冲突”，
        # 控制台不再重复提示，避免噪声掩盖真正的业务修改。
        note "$(printf 'ax %s · profile=%s · 平台=%s' "$AX_VERSION" "$profile" "$PLATFORM")"
        note "$(printf '根目录: %s' "$ROOT")"
        note "$(printf '启动: %s' "${agent_name:-$AGENT_BIN}")"
        log_line "启动: profile=$profile platform=$PLATFORM bin=$AGENT_BIN user_args=$#"
        log_line "环境: AX_WORKSPACE_KEY=${AX_WORKSPACE_KEY:-<unset>} DSH_HOME=${DSH_HOME:-<unset>}"
        set -f
        set -- $AGENT_ARGS "$@"
        set +f
        exec "$AGENT_BIN" "$@"
        ;;
esac

die 1 "内部错误: 未知模式 $mode"
