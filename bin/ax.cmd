@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem =====================================================================
rem  ax.cmd - portable AI agent launcher (Windows entry)
rem
rem  Same behaviour as bin/ax.sh:
rem    1. derive the stick root from this script's own location (no drive letter);
rem    2. read profiles/<name>.ini (strict key=value, see _template.ini);
rem    3. inject redirect variables into this process only (no setx / registry);
rem    4. run self-checks, then hand over to the agent in the foreground and
rem       return the agent's exit code unchanged.
rem
rem  NOTE: this file is deliberately ASCII-only. cmd.exe mis-parses UTF-8
rem  batch lines after a code-page switch, so Windows messages are English.
rem  ax.sh keeps Chinese messages; the docs are Chinese.
rem =====================================================================

set "OLDCP="
for /f "tokens=2 delims=:" %%a in ('chcp') do set "OLDCP=%%a"
set "OLDCP=%OLDCP: =%"
chcp 65001 >nul

set "AX_VERSION=0.1.0"
set "MODE=run"
set "PROFILE_NAME="
set "USER_ARGS="
set "AX_EXIT=0"
set "PASSES=0"
set "WARNS=0"
set "FAILS=0"
set "SKIPS=0"
set "VERBOSE=0"
set "CONFLICTS=0"
set "LOGFILE="
set "ENV_NAMES="
set "SECTION="
set "AGENT_NAME="
set "AGENT_BIN_RAW="
set "AGENT_ARGS_RAW="
set "AGENT_REQUIRES="
set "AGENT_PORT="
set "AGENT_BIN="
set "AGENT_ARGS="
set "COREVARS=AGENT_ROOT,AX_PROFILE,AX_PLATFORM,PATH,TMPDIR,TEMP,TMP,XDG_CONFIG_HOME,XDG_DATA_HOME,XDG_CACHE_HOME,XDG_STATE_HOME,APPDATA,LOCALAPPDATA,npm_config_cache,npm_config_prefix,npm_config_tmp,UV_CACHE_DIR,UV_PYTHON_INSTALL_DIR,MISE_CONFIG_DIR,MISE_DATA_DIR,MISE_CACHE_DIR,MISE_STATE_DIR,MISE_TMP_DIR,HF_HOME,OLLAMA_MODELS,GIT_CONFIG_GLOBAL,HISTFILE"
set "SCRIPT_EXT=.cmd"

rem ---- platform id ----
set "ARCH=%PROCESSOR_ARCHITECTURE%"
if defined PROCESSOR_ARCHITEW6432 set "ARCH=%PROCESSOR_ARCHITEW6432%"
if /i "%ARCH%"=="ARM64" (set "PLATFORM=win-arm64") else (set "PLATFORM=win-x64")
if defined AX_PLATFORM set "PLATFORM=%AX_PLATFORM%"

rem ---- derive root from this script's own location ----
set "AX_SELF=%~f0"
for %%I in ("%~dp0..") do set "ROOT=%%~fI"
rem ---- normalise: a drive-root ROOT ends with a backslash, which turns every
rem %ROOT%\x into D:\\x. Doubled separators cost ~2.7s per file probe on exFAT.
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
if not exist "%ROOT%\bin\*" goto err_root
if not exist "%ROOT%\profiles\*" goto err_root

rem ---- arguments: launcher options must come before the profile ----
:parse_args
if "%~1"=="" goto args_done
if /i "%~1"=="--check" goto opt_check
if /i "%~1"=="--dry-run" goto opt_dryrun
if /i "%~1"=="-n" goto opt_dryrun
if /i "%~1"=="--list" goto opt_list
if /i "%~1"=="--help" goto opt_help
if /i "%~1"=="-h" goto opt_help
if /i "%~1"=="--version" goto opt_version
if /i "%~1"=="-V" goto opt_version
if /i "%~1"=="--" goto opt_sep
set "FIRST=%~1"
if "%FIRST:~0,1%"=="-" goto err_option
goto have_profile

:opt_check
set "MODE=check"
shift
goto parse_args
:opt_dryrun
set "MODE=dryrun"
shift
goto parse_args
:opt_list
set "MODE=list"
shift
goto parse_args
:opt_help
set "MODE=help"
shift
goto parse_args
:opt_version
set "MODE=version"
shift
goto parse_args
:opt_sep
shift
if "%~1"=="" goto args_done
goto have_profile

:have_profile
set "PROFILE_NAME=%~1"
shift
goto collect_args
:collect_args
if "%~1"=="" goto args_done
set "USER_ARGS=%USER_ARGS% "%~1""
shift
goto collect_args
:args_done

if /i "%MODE%"=="help" goto do_help
if /i "%MODE%"=="version" goto do_version
if /i "%MODE%"=="list" goto do_list
if "%PROFILE_NAME%"=="" goto err_usage

rem ---- profile name: no path traversal; letters, digits, _ and - only ----
echo %PROFILE_NAME%|findstr /r /c:"^[A-Za-z0-9_][A-Za-z0-9_-]*$" >nul
if errorlevel 1 goto err_profile_name

set "CFG=%ROOT%\profiles\%PROFILE_NAME%.ini"
if exist "%CFG%" goto cfg_found
if exist "%ROOT%\profiles\%PROFILE_NAME%.toml" goto err_toml
goto err_nocfg

:cfg_found
if /i "%PROFILE_NAME%"=="compat" goto err_compat_ini
if "%PROFILE_NAME:~0,1%"=="_" goto err_template_ini
rem ---- declarative config: [agent] and [env], strict key=value ----
for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%CFG%") do call :cfg_line "%%A" "%%B"

if not defined AGENT_BIN_RAW goto err_nobin
set "V=%AGENT_BIN_RAW%"
call :subst
set "AGENT_BIN=%V%"
set "V=%AGENT_ARGS_RAW%"
call :subst
set "AGENT_ARGS=%V%"

rem ---- bin must use {{ROOT}}; absolute paths are forbidden ----
set "BINRAW=%AGENT_BIN_RAW%"
if "%BINRAW:~0,1%"=="\" goto err_bin_abs
if "%BINRAW:~1,1%"==":" goto err_bin_abs
set "BINCHK=%BINRAW:{{ROOT}}=__FOUND__%"
if "%BINCHK%"=="%BINRAW%" goto err_bin_ph

if not defined AGENT_PORT goto port_checked
set "PORTNUM=0"
set /a PORTNUM=%AGENT_PORT% 2>nul
if %PORTNUM% LSS 1 goto err_port
if %PORTNUM% GTR 65535 goto err_port
:port_checked

if /i "%MODE%"=="check" goto do_check
if /i "%MODE%"=="dryrun" goto do_dryrun

rem ===================== normal run =====================
call :mkdirs
set "LOGFILE=%ROOT%\state\logs\ax-launch.log"
set "VERBOSE=0"
call :run_checks
if %FAILS% GEQ 1 goto err_selfcheck
call :inject_all
rem Conflict warnings go to the log only: Windows always has TEMP/APPDATA,
rem so printing them on every start would hide real business changes.
if not "%AX_QUIET%"=="1" (
    echo ax %AX_VERSION% ^| profile=%PROFILE_NAME% ^| platform=%PLATFORM%
    echo root: %ROOT%
    if defined AGENT_NAME (echo start: %AGENT_NAME%) else (echo start: %AGENT_BIN%)
)
call :log_start
goto launch

rem ===================== check only =====================
:do_check
call :mkdirs
set "VERBOSE=1"
call :run_checks
echo.
echo RESULT: pass %PASSES% / warn %WARNS% / fail %FAILS% / skip %SKIPS%
if %FAILS% GEQ 1 (
    echo ax: self-check failed ^(%FAILS% item^(s^)^); nothing started 1>&2
    set "AX_EXIT=3"
    goto finish
)
set "AX_EXIT=0"
goto finish

rem ===================== dry run =====================
:do_dryrun
call :inject_all
echo # ax %AX_VERSION% dry-run (nothing will be started)
echo # root: %ROOT%
if defined AGENT_NAME (echo # profile: %PROFILE_NAME% ^(%AGENT_NAME%^)) else (echo # profile: %PROFILE_NAME%)
echo # platform: %PLATFORM%
echo.
echo [environment]
for %%N in (%COREVARS%) do call :print_env %%N
if defined ENV_NAMES for %%N in (%ENV_NAMES%) do call :print_env %%N
echo.
echo [directories to ensure]
echo   %ROOT%\{state,cache,tmp,workspace,iso}
echo.
echo [command]
echo   "%AGENT_BIN%" %AGENT_ARGS% %USER_ARGS%
echo.
echo [cwd] %CD% (unchanged; the agent reads/writes the host project directly)
set "AX_EXIT=0"
goto finish

rem ===================== help / version / list =====================
:do_help
call :usage
set "AX_EXIT=0"
goto finish

:do_version
echo ax %AX_VERSION% (prototype)
set "AX_EXIT=0"
goto finish

:do_list
echo Available agent profiles in %ROOT%\profiles:
echo   NAME          DISPLAY NAME
set "FOUND=0"
for %%F in ("%ROOT%\profiles\*.ini") do call :list_one "%%~F"
if "%FOUND%"=="0" echo   (no startable profile found)
set "AX_EXIT=0"
goto finish

rem ===================== launch the agent =====================
:launch
for %%E in ("%AGENT_BIN%") do set "BINEXT=%%~xE"
if /i "%BINEXT%"==".cmd" goto launch_call
if /i "%BINEXT%"==".bat" goto launch_call
if /i "%BINEXT%"==".ps1" goto launch_ps1
if /i "%BINEXT%"==".sh" goto err_bin_sh
"%AGENT_BIN%" %AGENT_ARGS% %USER_ARGS%
set "RC=%ERRORLEVEL%"
goto launch_done

:launch_call
call "%AGENT_BIN%" %AGENT_ARGS% %USER_ARGS%
set "RC=%ERRORLEVEL%"
goto launch_done

:launch_ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%AGENT_BIN%" %AGENT_ARGS% %USER_ARGS%
set "RC=%ERRORLEVEL%"
goto launch_done

:launch_done
>>"%LOGFILE%" echo [%DATE% %TIME%] exit: rc=%RC%
set "AX_EXIT=%RC%"
goto finish

rem =====================================================================
rem  subroutines
rem =====================================================================

:usage
echo Usage:
echo   ax ^<profile^> [agent args...]      load profile and start the agent
echo   ax --check ^<profile^>              run self-checks only, do not start
echo   ax --dry-run ^<profile^> [args...]  print env vars and command, do not start
echo   ax --list                         list agent profiles
echo   ax --help ^| --version
echo.
echo Launcher options must come before the profile name. Everything after the
echo profile is passed to the agent unchanged (ax mock --exit 7 is an example).
echo.
echo Environment:
echo   AX_PLATFORM=^<id^>  override the platform id (testing / tier selection)
echo   AX_QUIET=1        print warnings and errors only
echo.
echo Exit codes: 0 ok / 1 usage / 2 config / 3 self-check / other = agent exit code.
goto :eof

:cfg_line
set "K=%~1"
set "V=%~2"
for /f "tokens=* delims= " %%x in ("%K%") do set "K=%%x"
for /f "tokens=* delims= " %%x in ("%V%") do set "V=%%x"
if "%K%"=="" goto :eof
if "%K:~0,1%"=="[" goto cfg_section
if "%SECTION%"=="" goto cfg_outside
if /i "%SECTION%"=="[agent]" goto cfg_agent
if /i "%SECTION%"=="[env]" goto cfg_env
call :warn "[%PROFILE_NAME%] unknown section %SECTION%, field %K% ignored"
goto :eof

:cfg_section
set "SECTION=%K%"
goto :eof

:cfg_outside
call :warn "[%PROFILE_NAME%] field outside any section ignored: %K%"
goto :eof

:cfg_agent
if /i "%K%"=="name" (set "AGENT_NAME=%V%" & goto :eof)
if /i "%K%"=="bin" (set "AGENT_BIN_RAW=%V%" & goto :eof)
if /i "%K%"=="args" (set "AGENT_ARGS_RAW=%V%" & goto :eof)
if /i "%K%"=="requires" (set "AGENT_REQUIRES=%V%" & goto :eof)
if /i "%K%"=="port" (set "AGENT_PORT=%V%" & goto :eof)
call :warn "[%PROFILE_NAME%] unknown field [agent].%K% ignored"
goto :eof

:cfg_env
echo %K%|findstr /r /c:"^[A-Za-z_][A-Za-z0-9_]*$" >nul
if errorlevel 1 (
    call :warn "[env] invalid variable name %K%, ignored"
    goto :eof
)
echo ,%COREVARS%,|findstr /i /c:",%K%," >nul
if not errorlevel 1 (
    call :warn "[env] %K% collides with a launcher variable; profile cannot override it"
    goto :eof
)
echo %ENV_NAMES%,|findstr /i /c:" %K%," >nul
if not errorlevel 1 call :warn "environment variable %K% defined twice; last wins"
set "ENV_NAMES=%ENV_NAMES% %K%"
call :subst
set "%K%=%V%"
goto :eof

rem Resolve {{ROOT}} / {{PLATFORM}} / {{SCRIPT_EXT}} in variable V (result in V).
rem %ROOT% is expanded at parse time, the !..! replacement runs at execution
rem time, which avoids cmd's nested-% pitfall. Guard: with delayed expansion,
rem a substitution on an undefined variable would expand to "search=replace"
rem instead of an empty string, so skip empty input.
:subst
if not defined V goto :eof
set "SUBST_TMP=%V%"
setlocal EnableDelayedExpansion
set "SUBST_TMP=!SUBST_TMP:{{ROOT}}=%ROOT%!"
set "SUBST_TMP=!SUBST_TMP:{{PLATFORM}}=%PLATFORM%!"
set "SUBST_TMP=!SUBST_TMP:{{SCRIPT_EXT}}=%SCRIPT_EXT%!"
endlocal & set "V=%SUBST_TMP%"
goto :eof

:mkdirs
for %%D in (state state\xdg\config state\xdg\data state\xdg\state state\win\appdata state\mise state\mise\state state\git state\history state\logs cache cache\xdg cache\win\localappdata cache\npm cache\npm-global cache\uv cache\mise cache\hf cache\models tmp workspace iso) do (
    if not exist "%ROOT%\%%D" mkdir "%ROOT%\%%D" >nul 2>&1
)
goto :eof

rem ---------------- self-checks ----------------
:run_checks
set "ROOT_OK=0"
if exist "%ROOT%\bin\*" if exist "%ROOT%\profiles\*" (
    set "ROOT_OK=1"
    call :ck_pass "root reachable (bin/ and profiles/ exist)"
) else (
    call :ck_fail "root not reachable: %ROOT% (missing bin\ or profiles\)"
)
if "%ROOT_OK%"=="0" goto :eof

call :probe_writable state "state"
call :probe_writable cache "cache"
call :probe_writable tmp "tmp"
call :probe_writable workspace "workspace"

call :ck_pass "profile valid: %PROFILE_NAME% ([agent].bin parsed)"

if not exist "%AGENT_BIN%" goto rchk_bin_missing
if exist "%AGENT_BIN%\" goto rchk_bin_dir
call :ck_pass "runtime entry exists: %AGENT_BIN%"
goto rchk_bin_done
:rchk_bin_missing
call :ck_fail "runtime entry missing: %AGENT_BIN% (add runtime\%PLATFORM% or fix bin)"
goto rchk_bin_done
:rchk_bin_dir
call :ck_fail "bin points to a directory, not an executable: %AGENT_BIN%"
:rchk_bin_done

if not defined AGENT_REQUIRES (
    call :ck_pass "no runtime dependency declared (requires empty)"
) else (
    for %%R in (%AGENT_REQUIRES%) do call :ck_require "%%R"
)

if not exist "%ROOT%\bin\ax.cmd" call :ck_fail "Windows entry missing: bin\ax.cmd"
if not exist "%ROOT%\bin\ax.sh" call :ck_warn "Unix entry missing: bin\ax.sh (keep it for a cross-platform stick)"

if not defined AGENT_PORT goto rchk_port_skip
netstat -ano -p tcp 2>nul | findstr /i "LISTENING" | findstr /c:":%AGENT_PORT% " >nul
if errorlevel 1 goto rchk_port_free
call :ck_fail "port %AGENT_PORT% is already in use (change port or stop the process)"
goto rchk_port_done
:rchk_port_free
call :ck_pass "port %AGENT_PORT% is free"
goto rchk_port_done
:rchk_port_skip
call :ck_skip "profile declares no port; port check skipped"
:rchk_port_done

call :check_fs
call :check_case
call :ck_skip "free-space check not implemented (localized fsutil output; see README)"
call :ck_skip "clock-skew check needs network; skipped offline (V1.1 table 10)"
goto :eof

:ck_require
set "REQ=%~1"
for /f "tokens=* delims= " %%x in ("%REQ%") do set "REQ=%%x"
if exist "%ROOT%\runtime\%PLATFORM%\%REQ%" (
    call :ck_pass "runtime dependency exists: %REQ%"
) else (
    call :ck_fail "missing runtime dependency: runtime\%PLATFORM%\%REQ% (V1.1 table 9 requires)"
)
goto :eof

:probe_writable
set "PDIR=%ROOT%\%~1"
set "PLABEL=%~2"
if not exist "%PDIR%" (
    call :ck_fail "%PLABEL% directory missing: %~1"
    goto :eof
)
set "PPROBE=%PDIR%\.ax-probe-%RANDOM%%RANDOM%.tmp"
echo probe>"%PPROBE%" 2>nul
if exist "%PPROBE%" (
    del /f /q "%PPROBE%" >nul 2>&1
    call :ck_pass "%PLABEL% writable"
) else (
    call :ck_fail "%PLABEL% not writable: %PDIR% (check read-only mount / permissions)"
)
goto :eof

:check_fs
set "DRV=%ROOT:~0,2%"
if not "%DRV:~1,1%"==":" (
    call :ck_skip "root is not a drive-letter path (UNC or mount point); filesystem check skipped"
    goto :eof
)
set "FSFILE=%ROOT%\tmp\.ax-fs-%RANDOM%.txt"
fsutil fsinfo volumeinfo %DRV%>"%FSFILE%" 2>nul
if errorlevel 1 (
    del /f /q "%FSFILE%" >nul 2>&1
    call :ck_skip "fsutil unavailable or denied; filesystem check skipped"
    goto :eof
)
findstr /i /c:"exFAT" "%FSFILE%" >nul
if not errorlevel 1 (
    del /f /q "%FSFILE%" >nul 2>&1
    call :ck_warn "root is on exFAT: runtime must not live there (V1.1 4.5)"
    goto :eof
)
findstr /i /c:"NTFS" "%FSFILE%" >nul
if not errorlevel 1 (
    del /f /q "%FSFILE%" >nul 2>&1
    call :ck_pass "root filesystem: NTFS"
    goto :eof
)
findstr /i /c:"FAT32" "%FSFILE%" >nul
if not errorlevel 1 (
    del /f /q "%FSFILE%" >nul 2>&1
    call :ck_warn "root is on FAT32: large files and runtimes are limited"
    goto :eof
)
del /f /q "%FSFILE%" >nul 2>&1
call :ck_skip "filesystem type not recognized"
goto :eof

:check_case
set "RN=%RANDOM%%RANDOM%"
set "CASE1=%ROOT%\tmp\ax-case-%RN%"
set "CASE2=%ROOT%\tmp\AX-CASE-%RN%"
echo x>"%CASE1%" 2>nul
if not exist "%CASE1%" (
    call :ck_skip "cannot create a case-sensitivity probe in tmp"
    goto :eof
)
if exist "%CASE2%" (
    call :ck_pass "filesystem is case-insensitive (normal for NTFS/exFAT; watch name collisions)"
) else (
    call :ck_pass "filesystem is case-sensitive"
)
del /f /q "%CASE1%" >nul 2>&1
del /f /q "%CASE2%" >nul 2>&1
goto :eof

:ck_pass
set /a PASSES+=1
if "%VERBOSE%"=="1" echo [PASS] %~1
goto :eof

:ck_warn
set /a WARNS+=1
echo [WARN] %~1
goto :eof

:ck_fail
set /a FAILS+=1
echo [FAIL] %~1
goto :eof

:ck_skip
set /a SKIPS+=1
if "%VERBOSE%"=="1" echo [SKIP] %~1
goto :eof

rem ---------------- environment injection ----------------
:inject_all
call :inject AGENT_ROOT "%ROOT%"
call :inject AX_PROFILE "%PROFILE_NAME%"
call :inject AX_PLATFORM "%PLATFORM%"
call :inject TMPDIR "%ROOT%\tmp"
call :inject TEMP "%ROOT%\tmp"
call :inject TMP "%ROOT%\tmp"
call :inject XDG_CONFIG_HOME "%ROOT%\state\xdg\config"
call :inject XDG_DATA_HOME "%ROOT%\state\xdg\data"
call :inject XDG_CACHE_HOME "%ROOT%\cache\xdg"
call :inject XDG_STATE_HOME "%ROOT%\state\xdg\state"
call :inject APPDATA "%ROOT%\state\win\appdata"
call :inject LOCALAPPDATA "%ROOT%\cache\win\localappdata"
call :inject npm_config_cache "%ROOT%\cache\npm"
call :inject npm_config_prefix "%ROOT%\cache\npm-global"
call :inject npm_config_tmp "%ROOT%\tmp\npm"
call :inject UV_CACHE_DIR "%ROOT%\cache\uv"
call :inject UV_PYTHON_INSTALL_DIR "%ROOT%\runtime\%PLATFORM%\python"
call :inject MISE_CONFIG_DIR "%ROOT%\state\mise"
call :inject MISE_DATA_DIR "%ROOT%\state\mise\data"
call :inject MISE_CACHE_DIR "%ROOT%\cache\mise"
call :inject MISE_STATE_DIR "%ROOT%\state\mise\state"
call :inject MISE_TMP_DIR "%ROOT%\tmp\mise"
call :inject HF_HOME "%ROOT%\cache\hf"
call :inject OLLAMA_MODELS "%ROOT%\cache\models"
call :inject GIT_CONFIG_GLOBAL "%ROOT%\state\git\config"
call :inject HISTFILE "%ROOT%\state\history\sh_history"
rem V1.1 5.6: put on-stick runtimes first on PATH, keep the host PATH after them.
set "PATH=%ROOT%\runtime\%PLATFORM%\bin;%ROOT%\runtime\%PLATFORM%\node\bin;%PATH%"
goto :eof

:inject
set "IN_NAME=%~1"
set "IN_VALUE=%~2"
set "IN_OLD="
call set "IN_OLD=%%%IN_NAME%%%"
if defined %IN_NAME% (
    if /i not "%IN_OLD%"=="%IN_VALUE%" call :conflict "%IN_NAME%" "%IN_OLD%" "%IN_VALUE%"
)
set "%IN_NAME%=%IN_VALUE%"
set "IN_NAME="
set "IN_VALUE="
set "IN_OLD="
goto :eof

:conflict
set /a CONFLICTS+=1
if not defined LOGFILE goto :eof
>>"%LOGFILE%" echo [%DATE% %TIME%] conflict: %~1 host value "%~2" overridden by "%~3"
goto :eof

:log_start
>>"%LOGFILE%" echo [%DATE% %TIME%] start: profile=%PROFILE_NAME% platform=%PLATFORM% bin=%AGENT_BIN% user_args=%USER_ARGS%
goto :eof

:print_env
set "PN=%~1"
set "PV="
call set "PV=%%%PN%%%"
echo   %PN%=%PV%
goto :eof

:warn
echo [WARN] %~1 1>&2
goto :eof

:list_one
set "LF=%~1"
set "LB=%~nx1"
set "LB=%LB:.ini=%"
if "%LB:~0,1%"=="_" goto :eof
if /i "%LB%"=="compat" goto :eof
findstr /r /c:"^bin=" "%LF%" >nul
if errorlevel 1 goto :eof
set "LDISP="
for /f "usebackq tokens=1,* delims==" %%A in ("%LF%") do if /i "%%A"=="name" set "LDISP=%%B"
if not defined LDISP set "LDISP=%LB%"
echo   %LB%  %LDISP%
set "FOUND=1"
goto :eof

rem =====================================================================
rem  error exits
rem =====================================================================

:err_root
echo [FAIL] root not reachable: %ROOT% (missing bin\ or profiles\; check the drive is mounted) 1>&2
set "AX_EXIT=3"
goto finish

:err_usage
call :usage 1>&2
set "AX_EXIT=1"
goto finish

:err_option
echo ax: unknown option %FIRST% (see --help) 1>&2
set "AX_EXIT=1"
goto finish

:err_profile_name
echo ax: invalid profile name: %PROFILE_NAME% (letters, digits, _ and - only) 1>&2
set "AX_EXIT=2"
goto finish

:err_toml
echo ax: found only %ROOT%\profiles\%PROFILE_NAME%.toml; this prototype uses .ini key=value (see prototype\README.md) 1>&2
set "AX_EXIT=2"
goto finish

:err_nocfg
echo ax: profile not found: %CFG% (use --list) 1>&2
set "AX_EXIT=2"
goto finish

:err_compat_ini
echo ax: profiles\compat.ini is the compatibility tier table, not an agent profile 1>&2
set "AX_EXIT=2"
goto finish

:err_template_ini
echo ax: profiles\%PROFILE_NAME%.ini is a template; copy it to a new name and fill in [agent].bin 1>&2
set "AX_EXIT=2"
goto finish

:err_nobin
call :warn "missing [agent].bin in %CFG%"
set "AX_EXIT=2"
goto finish

:err_bin_abs
echo ax: absolute bin path not allowed (V1.1 principle 4): %AGENT_BIN_RAW% 1>&2
set "AX_EXIT=2"
goto finish

:err_bin_ph
echo ax: bin must use the {{ROOT}} placeholder: %AGENT_BIN_RAW% 1>&2
set "AX_EXIT=2"
goto finish

:err_port
echo ax: port must be an integer in 1-65535: %AGENT_PORT% 1>&2
set "AX_EXIT=2"
goto finish

:err_bin_sh
echo ax: cannot run a .sh entry on Windows: %AGENT_BIN% (use .cmd/.exe or bin\ax.sh) 1>&2
set "AX_EXIT=2"
goto finish

:err_selfcheck
echo ax: self-check failed ^(%FAILS% item^(s^)^), nothing started; run --check for details 1>&2
>>"%LOGFILE%" echo [%DATE% %TIME%] self-check failed: fails=%FAILS%
set "AX_EXIT=3"
goto finish

rem =====================================================================
rem  single exit: restore code page, return the exit code unchanged
rem =====================================================================
:finish
if defined OLDCP chcp %OLDCP% >nul
endlocal & exit /b %AX_EXIT%
