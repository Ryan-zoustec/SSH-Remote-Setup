#Requires -Version 7
<#
  pcx mcp 的隔離測試 (不連到任何電腦、不碰真正的 ~/.ssh 與 ~\.pcx)。
  執行: pwsh -NoProfile -File tests\mcp.tests.ps1
  做法: HOME / USERPROFILE 指到暫存資料夾，PCX_SSH_EXE 指向 tests\fake-ssh.ps1 (假的 ssh，內建一個簡單的 stdio MCP)。
        名稱用 tst-* 、位址用 192.0.2.x (RFC 5737 測試網段)。
#>
$ErrorActionPreference = 'Stop'
$pcx = Join-Path $PSScriptRoot '..' 'pcx.ps1' | Resolve-Path
$fake = Join-Path $PSScriptRoot 'fake-ssh.ps1' | Resolve-Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("pcx-mcp-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$fail = 0
$hostsFile = Join-Path $tmp '.pcx/hosts.json'

function Reset-Env {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force (Join-Path $tmp '.pcx'), (Join-Path $tmp '.ssh') | Out-Null
    '{"tst-l":{"os":"linux","admin":true},"tst-w":{"os":"windows","admin":true}}' | Set-Content $hostsFile -Encoding utf8NoBOM
}
# 以子行程執行 pcx.ps1，stdout / stderr 分開收集；-In 為 stdin 內容 (沒有就給空的 stdin)
function Invoke-Pcx([string[]]$argv, [string]$In = '', [hashtable]$EnvVars = @{}) {
    $psi = [Diagnostics.ProcessStartInfo]::new('pwsh')
    foreach ($x in @('-NoProfile', '-File', $pcx) + $argv) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $utf8 = [Text.UTF8Encoding]::new($false)
    $psi.StandardInputEncoding = $utf8; $psi.StandardOutputEncoding = $utf8; $psi.StandardErrorEncoding = $utf8
    $psi.Environment['HOME'] = $tmp; $psi.Environment['USERPROFILE'] = $tmp
    $psi.Environment['PCX_SSH_EXE'] = "$fake"; $psi.Environment['PCX_UTF8_OUT'] = '1'
    foreach ($k in $EnvVars.Keys) { $psi.Environment[$k] = $EnvVars[$k] }
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $p.StandardInput.Write($In); $p.StandardInput.Close()
    if (-not $p.WaitForExit(90000)) { $p.Kill($true); throw "逾時: pcx $($argv -join ' ')" }
    [pscustomobject]@{ Code = $p.ExitCode; Out = $o.Result; Err = $e.Result }
}
function Check([string]$what, [bool]$ok, $r) {
    if ($ok) { Write-Host "PASS  $what" -ForegroundColor Green }
    else {
        Write-Host "FAIL  $what" -ForegroundColor Red
        if ($r) { Write-Host "      exit=$($r.Code)`n--- stdout ---`n$($r.Out)`n--- stderr ---`n$($r.Err)" }
        $script:fail++
    }
}
function Get-Reg { Get-Content $hostsFile -Raw | ConvertFrom-Json -AsHashtable }
$addEnv = @{ PCX_MCP_STDIN = '1' }
$init = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}'
$list = '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'

try {
    Reset-Env

    # --- add ---
    $r = Invoke-Pcx @('mcp', 'add', 'tst-l', 'fake', 'fake-mcp') -In "y`n"
    Check 'add: stdin 被重導 (AI 工具) 時拒絕並提出 MCP_NEEDS_USER' ($r.Code -eq 1 -and $r.Out -match 'errorRequest:MCP_NEEDS_USER' -and -not (Get-Reg)['tst-l'].mcp) $r

    $r = Invoke-Pcx @('mcp', 'add', 'tst-l', 'fake', 'fake-mcp') -In "n`n" -EnvVars $addEnv
    Check 'add: 回答 n 不登記' ($r.Code -eq 0 -and $r.Out -match '已取消' -and -not (Get-Reg)['tst-l'].mcp) $r

    $r = Invoke-Pcx @('mcp', 'add', 'tst-l', 'fake', 'fake-mcp') -In "y`n" -EnvVars $addEnv
    $reg = (Get-Reg)['tst-l']['mcp']
    Check 'add: 回答 y 登記，hosts.json 保留完整結構 (未被截斷)' ($r.Code -eq 0 -and $reg -is [Collections.IDictionary] -and $reg['fake']['command'] -eq 'fake-mcp') $r
    Check 'add: 顯示權限提醒' ($r.Out -match '權限') $r

    foreach ($c in 'noisy-mcp', 'hang-mcp', 'dead-mcp', 'conn-fail') {
        [void](Invoke-Pcx @('mcp', 'add', 'tst-l', ($c -replace '-(mcp|fail)$', ''), $c) -In "y`n" -EnvVars $addEnv)
    }
    $r = Invoke-Pcx @('mcp', 'add', 'tst-l', 'bad name', 'x') -In "y`n" -EnvVars $addEnv
    Check 'add: 代號格式錯誤時拒絕' ($r.Code -ne 0) $r
    $r = Invoke-Pcx @('mcp', 'add', 'tst-nope', 'x', 'x') -In "y`n" -EnvVars $addEnv
    Check 'add: 未註冊的電腦提出 HOST_NOT_REGISTERED' ($r.Code -eq 1 -and $r.Out -match 'HOST_NOT_REGISTERED') $r

    # --- list ---
    $r = Invoke-Pcx @('mcp', 'list')
    Check 'list: 列出登記' ($r.Code -eq 0 -and $r.Out -match 'tst-l\s+fake\s+fake-mcp' -and $r.Out -match 'conn') $r
    $r = Invoke-Pcx @('mcp', 'list', 'tst-w')
    Check 'list: 沒有登記的電腦顯示提示' ($r.Code -eq 0 -and $r.Out -match '沒有 MCP 登記') $r

    # --- run ---
    $r = Invoke-Pcx @('mcp', 'run', 'tst-l', 'fake') -In "$init`n{`"jsonrpc`":`"2.0`",`"method`":`"notifications/initialized`"}`n$list`n"
    $lines = @($r.Out -split "`n" | Where-Object { $_ })
    $allJson = $lines.Count -eq 2 -and -not @($lines | Where-Object { -not ($_ -match '^\{"' -and ($_ | ConvertFrom-Json)) }).Count
    Check 'run: stdout 只有 2 行 JSON-RPC 回應' ($r.Code -eq 0 -and $allJson) $r
    Check 'run: 中文與符號原樣通過' ($r.Out -match '算圖：輸出中文 ✓') $r
    Check 'run: 遠端 stderr 轉到 stderr' ($r.Err -match 'fake-mcp started' -and $r.Out -notmatch 'fake-mcp started') $r

    $r = Invoke-Pcx @('mcp', 'run', 'tst-l', 'nope') -In $init
    Check 'run: 未登記的代號，stdout 為空、errorRequest 寫到 stderr' ($r.Code -eq 1 -and -not $r.Out -and $r.Err -match 'errorRequest:MCP_NOT_REGISTERED') $r
    $r = Invoke-Pcx @('mcp', 'run', 'tst-nope', 'fake') -In $init
    Check 'run: 未註冊的電腦，stdout 為空' ($r.Code -eq 1 -and -not $r.Out -and $r.Err -match 'HOST_NOT_REGISTERED') $r
    $r = Invoke-Pcx @('mcp', 'run', 'tst-l', 'conn') -In $init
    Check 'run: 連線失敗傳回 255，UNREACHABLE 寫到 stderr' ($r.Code -eq 255 -and -not $r.Out -and $r.Err -match 'errorRequest:UNREACHABLE') $r
    $r = Invoke-Pcx @('mcp', 'run', 'tst-l', 'dead') -In $init
    Check 'run: 遠端程式的結束碼原樣傳回' ($r.Code -eq 127 -and -not $r.Out) $r

    # --- test ---
    $r = Invoke-Pcx @('mcp', 'test', 'tst-l', 'fake')
    Check 'test: 列出伺服器與工具' ($r.Code -eq 0 -and $r.Out -match 'fake-mcp 0\.1' -and $r.Out -match '工具 2 個' -and $r.Out -match 'render\s+算圖' -and $r.Out -notmatch '第二行') $r
    $r = Invoke-Pcx @('mcp', 'test', 'tst-l', 'noisy')
    Check 'test: stdout 有雜訊時提示 MCP_STDOUT_NOISE (仍成功)' ($r.Code -eq 0 -and $r.Out -match 'hint:MCP_STDOUT_NOISE' -and $r.Out -match 'profile output') $r
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Pcx @('mcp', 'test', 'tst-l', 'hang', '-RunTimeout', '3')
    Check 'test: 沒有回應時依 -RunTimeout 逾時並提出 MCP_TEST_FAILED' ($r.Code -eq 1 -and $r.Out -match 'MCP_TEST_FAILED' -and $r.Out -match '超過 3 秒' -and $sw.Elapsed.TotalSeconds -lt 30) $r
    $r = Invoke-Pcx @('mcp', 'test', 'tst-l', 'dead')
    Check 'test: 遠端程式不存在時提出 MCP_TEST_FAILED 並顯示 stderr' ($r.Code -eq 1 -and $r.Out -match 'MCP_TEST_FAILED' -and $r.Out -match 'command not found') $r
    $r = Invoke-Pcx @('mcp', 'test', 'tst-l', 'conn')
    Check 'test: 連線失敗提出 UNREACHABLE' ($r.Code -eq 1 -and $r.Out -match 'errorRequest:UNREACHABLE' -and $r.Out -notmatch 'MCP_TEST_FAILED') $r

    # --- config ---
    $r = Invoke-Pcx @('mcp', 'config', 'tst-l', 'fake')
    $json = if ($r.Out -match '(?s)(\{\s*"mcpServers".*?\n\})') { $Matches[1] | ConvertFrom-Json -AsHashtable }
    $srv = if ($json) { $json['mcpServers']['tst-l-fake'] }
    Check 'config: JSON 可解析，以 pwsh 直接呼叫 mcp run' ($r.Code -eq 0 -and $srv -and $srv['command'] -eq 'pwsh' -and ($srv['args'][-3..-1] -join ' ') -eq 'run tst-l fake') $r
    Check 'config: 含 Claude Code 與 Codex 寫法' ($r.Out -match 'claude mcp add tst-l-fake -- pwsh' -and $r.Out -match '\[mcp_servers\.tst-l-fake\]') $r
    $r = Invoke-Pcx @('mcp', 'config', 'tst-l', 'fake', '-Json')
    $cj = try { $r.Out | ConvertFrom-Json -AsHashtable } catch { $null }
    Check 'config -Json: 只輸出 JSON，含三種寫法' ($r.Code -eq 0 -and $cj -and $cj.server -eq 'tst-l-fake' -and $cj.claudeCode -match '^claude mcp add tst-l-fake -- pwsh' -and $cj.codex -match '^\[mcp_servers\.tst-l-fake\]' -and ($cj.json | ConvertFrom-Json -AsHashtable)['mcpServers']['tst-l-fake']['command'] -eq 'pwsh') $r

    # --- scan ---
    $log = Join-Path $tmp 'scan-script.txt'
    $r = Invoke-Pcx @('mcp', 'scan', 'tst-w') -EnvVars @{ PCX_FAKE_LOG = $log }
    $o = $r.Out
    Check 'scan: 成功並列出 Claude Desktop / Claude Code 專案 / Codex 的項目' ($r.Code -eq 0 -and $o -match '\] blender' -and $o -match '\] unity\s+來源: Claude Code 專案 D:/proj' -and $o -match '\] docs\s+來源: Codex') $r
    Check 'scan: 相同指令合併來源' ($o -match 'blender\s+來源: Claude Desktop .*；Cursor' -and ([regex]::Matches($o, '\] blender')).Count -eq 1) $r
    Check 'scan: Windows 指令加上 PowerShell 引號' ($o -match [regex]::Escape("指令: npx -y '@modelcontextprotocol/server-filesystem' 'C:\Users\a b'")) $r
    Check 'scan: 機密參數與環境變數值不外洩' ($o -notmatch 'sk-abc|ghp_SECRET|"abc"' -and $o -match '--api-key \*\*\*' -and $o -match '需要環境變數: GITHUB_TOKEN' -and $o -match '需要環境變數: DOCS_KEY') $r
    Check 'scan: HTTP 版標示不支援；解析失敗與過大檔案有說明' ($o -match 'HTTP 版 \(https://example.com/mcp\)' -and $o -match '無法解析 .*settings\.json' -and $o -match '超過 5 MB') $r
    Check 'scan: AI 工具中只列出建議指令，不登記' ($o -match "pcx mcp add tst-w blender `"uvx blender-mcp`"" -and $o -notmatch 'pcx mcp add tst-w gh ' -and -not (Get-Reg)['tst-w']['mcp']) $r
    $r = Invoke-Pcx @('mcp', 'scan', 'tst-w', '-Json') -In "1`n`ny`n" -EnvVars $addEnv
    $sj = try { $r.Out | ConvertFrom-Json -AsHashtable } catch { $null }
    $byName = @{}; if ($sj) { foreach ($c in $sj.candidates) { $byName[$c.name] = $c } }
    Check 'scan -Json: 只輸出 JSON，列出候選與狀態' ($r.Code -eq 0 -and $sj -and $sj.host -eq 'tst-w' -and $byName['blender'].status -eq 'ok' -and $byName['blender'].command -eq 'uvx blender-mcp' -and $byName['gh'].status -eq 'secret' -and $byName['remote'].status -eq 'http' -and $byName['docs'].envKeys -contains 'DOCS_KEY' -and @($sj.notes).Count -ge 2) $r
    Check 'scan -Json: 不含機密值、機密項目不給完整指令' ($r.Out -notmatch 'sk-abc|ghp_SECRET' -and -not $byName['gh'].command) $r
    Check 'scan -Json: 即使可互動也不登記' (-not (Get-Reg)['tst-w']['mcp']) $r
    $sent = Get-Content $log -Raw
    Check 'scan: 送到遠端的是唯讀腳本' ($sent -match 'ReadAllBytes' -and $sent -notmatch 'Set-Content|Add-Content|Out-File|Remove-Item|New-Item|Move-Item|Copy-Item|WriteAll|Start-Process|Invoke-Expression') $null

    $r = Invoke-Pcx @('mcp', 'scan', 'tst-w') -In "1,2,3,4`n`ny`nfiles`ny`n" -EnvVars $addEnv
    $reg = (Get-Reg)['tst-w']['mcp']
    Check 'scan: 使用者勾選後逐一確認登記，機密/HTTP 項目不可選' ($r.Code -eq 0 -and $reg['blender']['command'] -eq 'uvx blender-mcp' -and $reg['files']['command'] -eq "npx -y '@modelcontextprotocol/server-filesystem' 'C:\Users\a b'" -and $reg.Count -eq 2 -and $r.Out -match '略過 3') $r
    $r = Invoke-Pcx @('mcp', 'scan', 'tst-w')
    Check 'scan: 已登記的項目標示出來' ($r.Code -eq 0 -and $r.Out -match '已登記為 blender' -and $r.Out -match '已登記為 files') $r

    $r = Invoke-Pcx @('mcp', 'scan', 'tst-l') -EnvVars @{ PCX_FAKE_LOG = $log }
    Check 'scan: linux 用 bash 引號' ($r.Code -eq 0 -and $r.Out -match [regex]::Escape("指令: npx -y @modelcontextprotocol/server-filesystem 'C:\Users\a b'")) $r
    $sent = Get-Content $log -Raw
    Check 'scan: linux 掃描腳本唯讀' ($sent -match 'base64 -w0' -and $sent -notmatch '\brm\b|\bmv\b|\btee\b|sed -i|\bcp\b|>\s*"\$') $null
    $r = Invoke-Pcx @('mcp', 'scan', 'tst-nope')
    Check 'scan: 未註冊的電腦' ($r.Code -eq 1 -and $r.Out -match 'HOST_NOT_REGISTERED') $r

    # --- 重新 add 電腦保留登記；forget 一併刪除 ---
    $r = Invoke-Pcx @('add', 'tst-l', 'u@192.0.2.9')
    Check '重新 pcx add 同名電腦保留 MCP 登記' ($r.Code -eq 0 -and (Get-Reg)['tst-l']['mcp']['fake']['command'] -eq 'fake-mcp' -and $r.Out -match '保留') $r

    # --- remove ---
    $r = Invoke-Pcx @('mcp', 'remove', 'tst-l', 'fake')
    Check 'remove: 刪除登記' ($r.Code -eq 0 -and -not (Get-Reg)['tst-l']['mcp'].ContainsKey('fake')) $r
    $r = Invoke-Pcx @('mcp', 'remove', 'tst-l', 'fake')
    Check 'remove: 已刪除的代號提出 MCP_NOT_REGISTERED' ($r.Code -eq 1 -and $r.Out -match 'MCP_NOT_REGISTERED') $r

    $r = Invoke-Pcx @('forget', 'tst-l', '-Yes')
    Check 'forget: 電腦與其 MCP 登記一起刪除' ($r.Code -eq 0 -and -not (Get-Reg).ContainsKey('tst-l')) $r

    $r = Invoke-Pcx @('mcp', 'bogus')
    Check '未知的子指令顯示用法' ($r.Code -ne 0 -and ($r.Out + $r.Err) -match '用法: pcx mcp') $r
    $r = Invoke-Pcx @('help', 'mcp')
    Check 'pcx help mcp' ($r.Code -eq 0 -and $r.Out -match 'pcx mcp add') $r
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($fail) { Write-Host "`n$fail 項失敗" -ForegroundColor Red; exit 1 }
Write-Host "`n全部通過" -ForegroundColor Green
