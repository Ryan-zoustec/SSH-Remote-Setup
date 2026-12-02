#Requires -Version 7
<#
  連線診斷、修復、移除註冊的復原提示、版本檢查的隔離測試 (不連到任何真正的電腦、不碰真正的 ~/.ssh 與 ~\.pcx)。
  執行: pwsh -NoProfile -File tests\diagnose-repair.tests.ps1
  做法: HOME / USERPROFILE 指到暫存資料夾，PCX_SSH_EXE 指向 tests\fake-ssh.ps1。
        網路診斷用真的 TCP 連線，但只連 127.0.0.1 (本機開一個監聽埠 / 一個沒人用的埠) 與 192.0.2.1 (RFC 5737 測試網段，不會有回應)。
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..' | Resolve-Path
$pcx = Join-Path $root 'pcx.ps1'
$repair = Join-Path $root 'repair-remote.ps1'
$fake = Join-Path $PSScriptRoot 'fake-ssh.ps1' | Resolve-Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("pcx-diag-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$fail = 0
$hostsFile = Join-Path $tmp '.pcx/hosts.json'

# 本機監聽埠 (模擬「22 埠有 sshd 回應」) 與一個沒人監聽的埠 (模擬「sshd 沒有執行」)
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $listener.Start()
$openPort = $listener.LocalEndpoint.Port
$probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $probe.Start(); $closedPort = $probe.LocalEndpoint.Port; $probe.Stop()

function Reset-Env {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force (Join-Path $tmp '.pcx'), (Join-Path $tmp '.ssh'), (Join-Path $tmp 'work') | Out-Null
    $cfg = @"
# >>> pcx tst-up >>>
Host tst-up
    HostName 127.0.0.1
    User t
    Port $openPort
    IdentityFile "x"
# <<< pcx tst-up <<<
# >>> pcx tst-refused >>>
Host tst-refused
    HostName 127.0.0.1
    User t
    Port $closedPort
    IdentityFile "x"
# <<< pcx tst-refused <<<
# >>> pcx tst-rejected >>>
Host tst-rejected
    HostName 127.0.0.1
    User t
    Port $openPort
    IdentityFile "x"
# <<< pcx tst-rejected <<<
# >>> pcx tst-down >>>
Host tst-down
    HostName 192.0.2.1
    User Admin
    Port 22
    IdentityFile "x"
# <<< pcx tst-down <<<
"@
    Set-Content (Join-Path $tmp '.ssh/config') $cfg -Encoding utf8NoBOM
    @{
        'tst-up'       = @{ os = 'windows'; admin = $true; mcp = @{ fake = @{ command = "fake-mcp --name 'x'"; added = '2026-12-01 10:00' } } }
        'tst-refused'  = @{ os = 'windows'; admin = $true }
        'tst-rejected' = @{ os = 'windows'; admin = $true }
        'tst-down'     = @{ os = 'windows'; admin = $true; addr = '192.0.2.1'; user = 'Admin'; computer = 'localhost' }
    } | ConvertTo-Json -Depth 8 | Set-Content $hostsFile -Encoding utf8NoBOM
}
function Invoke-Pcx([string[]]$argv, [string]$In = '', [string]$Cwd = $tmp, [string]$Script = $pcx) {
    $psi = [Diagnostics.ProcessStartInfo]::new('pwsh')
    foreach ($x in @('-NoProfile', '-File', $Script) + $argv) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $Cwd
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $utf8 = [Text.UTF8Encoding]::new($false)
    $psi.StandardInputEncoding = $utf8; $psi.StandardOutputEncoding = $utf8; $psi.StandardErrorEncoding = $utf8
    $psi.Environment['HOME'] = $tmp; $psi.Environment['USERPROFILE'] = $tmp
    $psi.Environment['PCX_SSH_EXE'] = "$fake"; $psi.Environment['PCX_UTF8_OUT'] = '1'
    $psi.Environment['PCX_NO_PING'] = '1'; $psi.Environment['PCX_NO_ARP'] = '1'
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $p.StandardInput.Write($In); $p.StandardInput.Close()
    if (-not $p.WaitForExit(120000)) { $p.Kill($true); throw "逾時: pcx $($argv -join ' ')" }
    [pscustomobject]@{ Code = $p.ExitCode; Out = $o.Result + $e.Result }
}
function Check([string]$what, [bool]$ok, $r) {
    if ($ok) { Write-Host "PASS  $what" -ForegroundColor Green }
    else {
        Write-Host "FAIL  $what" -ForegroundColor Red
        if ($r) { Write-Host "      exit=$($r.Code)`n$($r.Out)" }
        $script:fail++
    }
}
function Get-Reg { Get-Content $hostsFile -Raw | ConvertFrom-Json -AsHashtable }
function Get-Cfg { Get-Content (Join-Path $tmp '.ssh/config') -Raw }

try {
    # --- 語法與安全守則 ---
    foreach ($f in 'pcx.ps1', 'pcx-gui.ps1', 'repair-remote.ps1', 'setup-remote.ps1') {
        $errs = $null; [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $root $f), [ref]$null, [ref]$errs)
        Check "$f 語法 0 錯誤" ($errs.Count -eq 0) ([pscustomobject]@{ Out = ($errs -join "`n"); Code = '' })
    }
    if (Get-Command powershell.exe -ErrorAction SilentlyContinue) {
        # PC2 用的是 Windows PowerShell 5.1：repair-remote.ps1 不能用 PowerShell 7 才有的語法
        $chk = "`$e=`$null; [void][Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText('$repair',[Text.Encoding]::UTF8),[ref]`$null,[ref]`$e); `$e.Count"
        $n = powershell.exe -NoProfile -Command $chk
        Check 'repair-remote.ps1 在 Windows PowerShell 5.1 語法 0 錯誤' ("$n".Trim() -eq '0') ([pscustomobject]@{ Out = "$n"; Code = '' })
    }
    # 用語法樹找實際會執行的指令 (說明文字與字串裡提到 sc.exe delete 不算)
    $ast = [Management.Automation.Language.Parser]::ParseFile($repair, [ref]$null, [ref]$null)
    $scDel = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -match '^sc(\.exe)?$' -and ($n.CommandElements | Where-Object { "$_" -eq 'delete' }) }, $true))
    $rmSvc = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Remove-Service' }, $true))
    Check 'repair-remote.ps1 不會執行 sc.exe delete / Remove-Service (不破壞 sshd 服務登記)' ($scDel.Count -eq 0 -and $rmSvc.Count -eq 0) $null
    Check 'repair-remote.ps1 服務登記遺失時用 New-Service 補回' ((Get-Content $repair -Raw) -match 'New-Service -Name sshd') $null
    Check 'repair-remote.ps1 設定資料夾只改名備份 (沒有 Remove-Item 刪資料夾)' (-not ((Get-Content $repair -Raw) -match 'Remove-Item[^\r\n]*\$sshDir')) $null

    # --- repair-remote.ps1 -Mode Check -Machine 的輸出格式 (在這台電腦唯讀執行，不需要管理員) ---
    if (Get-Command powershell.exe -ErrorAction SilentlyContinue) {
        $noReq = Join-Path ([IO.Path]::GetTempPath()) ("pcx-rr-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.ps1')
        [IO.File]::WriteAllText($noReq, ((Get-Content $repair -Raw) -replace '(?m)^#Requires.*\r?\n', ''), [Text.UTF8Encoding]::new($true))
        $out = powershell.exe -NoProfile -ExecutionPolicy Bypass -File $noReq -Mode Check -Machine 2>&1 | Out-String
        Remove-Item $noReq -Force -ErrorAction SilentlyContinue
        $lines = @($out -split "`r?`n" | Where-Object { $_ -match '^PCXCHK ' })
        $decodable = @($lines | Where-Object { $_ -match '^PCXCHK (OK|WARN|FAIL|INFO) [A-Z_0-9]+ [A-Za-z0-9+/=]+$' }).Count -eq $lines.Count
        Check 'repair-remote.ps1 -Machine 只輸出 PCXCHK 行 (base64) 並以 PCXCHK-SUMMARY 結尾' ($lines.Count -gt 0 -and $decodable -and $out -match 'PCXCHK-SUMMARY fail=\d+ warn=\d+') ([pscustomobject]@{ Out = $out; Code = '' })
    }

    # --- pcx status：連不上的自動診斷 ---
    Reset-Env
    $r = Invoke-Pcx @('status')
    Check 'status: 有連不上的電腦時結束碼 1' ($r.Code -eq 1) $r
    Check 'status: 22 埠被拒 → PORT_CLOSED，指向 REPAIR.cmd' ($r.Out -match '(?s)tst-refused:\s+\[diag:PORT_CLOSED\].*?REPAIR\.cmd') $r
    Check 'status: 埠有回應但金鑰被拒 → KEY_REJECTED' ($r.Out -match '(?s)tst-rejected:\s+\[diag:KEY_REJECTED\]') $r
    Check 'status: 完全沒回應 → NO_RESPONSE' ($r.Out -match '(?s)tst-down:\s+\[diag:NO_RESPONSE\]') $r
    Check 'status: 電腦名稱解析到別的 IP → IP_CHANGED 並給重新註冊指令' ($r.Out -match '\[diag:IP_CHANGED\] tst-down 可能換了 IP: 127\.0\.0\.1' -and $r.Out -match 'pcx add tst-down Admin@127\.0\.0\.1') $r
    Check 'status: 在線的電腦不做診斷' ($r.Out -notmatch 'tst-up:') $r

    $r = Invoke-Pcx @('doctor', 'tst-refused')
    Check 'doctor: 連不上時說明要到 PC2 執行 REPAIR.cmd' ($r.Code -eq 1 -and $r.Out -match 'PORT_CLOSED' -and $r.Out -match 'REPAIR\.cmd') $r

    # --- doctor / repair (連得上時) ---
    $log = Join-Path $tmp 'fake.log'
    $env:PCX_FAKE_LOG = $log
    $r = Invoke-Pcx @('doctor', 'tst-up')
    Check 'doctor: 解碼並顯示 PC2 檢查結果，指出可自動修復' ($r.Code -eq 1 -and $r.Out -match '\[FAIL\].*規則只套用在「Private」' -and $r.Out -match '可自動修復 1 項') $r
    Check 'doctor: 送到 PC2 的是唯讀的 Check 模式，且已去掉 #Requires' ((Get-Content $log -Raw) -match '\} -Mode Check -Machine' -and (Get-Content $log -Raw) -notmatch '(?m)^#Requires') $null

    $r = Invoke-Pcx @('repair', 'tst-up')
    Check 'repair: 沒有 -Yes 且無人回答 → 取消，不送出修復' ($r.Code -eq 0 -and $r.Out -match '已取消' -and (Get-Content $log -Raw) -notmatch '\} -Mode Fix') $r
    $r = Invoke-Pcx @('repair', 'tst-up', '-Yes')
    Check 'repair -Yes: 送出 Fix 模式並回報修復結果' ($r.Code -eq 0 -and (Get-Content $log -Raw) -match '\} -Mode Fix -Machine -Yes' -and $r.Out -match '已修正防火牆規則' -and $r.Out -match '修復完成') $r
    $r = Invoke-Pcx @('repair', 'tst-refused', '-Yes')
    Check 'repair: 連不上時提出 REPAIR_NEEDS_LOCAL' ($r.Code -eq 1 -and $r.Out -match 'errorRequest:REPAIR_NEEDS_LOCAL' -and $r.Out -match 'REPAIR\.cmd') $r
    Remove-Item Env:\PCX_FAKE_LOG

    # --- forget：確認、復原指令、備份 ---
    Reset-Env
    $r = Invoke-Pcx @('forget', 'tst-up')
    Check 'forget: 沒有 -Yes 且無人回答 → 取消，註冊不變' ($r.Code -eq 0 -and $r.Out -match '已取消' -and (Get-Reg).ContainsKey('tst-up')) $r
    Check 'forget: 確認前列出會刪掉的 MCP 登記' ($r.Out -match 'MCP 登記: fake') $r
    $r = Invoke-Pcx @('forget', 'tst-up', '-Yes')
    Check 'forget -Yes: 刪除並印出含 IP 與帳號的一行復原指令' ($r.Code -eq 0 -and -not (Get-Reg).ContainsKey('tst-up') -and $r.Out -match "pcx add tst-up t@127\.0\.0\.1 -Port $openPort -Key") $r
    Check 'forget -Yes: 列出 MCP 重新登記指令 (由使用者本人執行)' ($r.Out -match "pcx mcp add tst-up fake 'fake-mcp --name ''x'''") $r
    $rec = Get-Content (Join-Path $tmp '.pcx/removed.jsonl') -Raw -ErrorAction SilentlyContinue
    Check 'forget -Yes: 移除紀錄寫入 removed.jsonl (含 MCP 登記)' ($rec -match '"name":"tst-up"' -and $rec -match 'fake-mcp') $null
    Check 'forget -Yes: 留下上一版 hosts.json.bak' ((Get-Content (Join-Path $tmp '.pcx/hosts.json.bak') -Raw) -match 'tst-up') $null

    $r = Invoke-Pcx @('teardown', 'tst-down')
    Check 'teardown: 沒有 -Yes 且無人回答 → 取消 (不連線)，註冊不變' ($r.Code -eq 0 -and $r.Out -match '已取消' -and (Get-Reg).ContainsKey('tst-down')) $r

    # --- add 失敗不破壞原本的註冊；成功時記下電腦名稱 ---
    $r = Invoke-Pcx @('add', 'tst-down', 'Admin@198.51.100.7')
    Check 'add: 重新註冊失敗時，原本的 ssh 設定區塊保留' ($r.Code -eq 1 -and (Get-Cfg) -match '(?s)# >>> pcx tst-down >>>.*HostName 192\.0\.2\.1' -and (Get-Cfg) -notmatch '198\.51\.100\.7') $r
    Check 'add: 重新註冊失敗時，hosts.json 的紀錄保留並告知' ((Get-Reg)['tst-down'].addr -eq '192.0.2.1' -and $r.Out -match '原本的註冊沒有變動') $r
    $r = Invoke-Pcx @('add', 'tst-new', 'u@127.0.0.1')
    $n = (Get-Reg)['tst-new']
    Check 'add: 成功時記下位址、帳號與電腦名稱 (供 IP 變動時比對)' ($r.Code -eq 0 -and $n.addr -eq '127.0.0.1' -and $n.user -eq 'u' -and $n.computer -eq 'TST-HOST') $r

    # --- 版本檢查 ---
    Reset-Env
    $inst = Join-Path $tmp '.pcx'
    foreach ($f in 'pcx.ps1', 'pcx-gui.ps1', 'setup-remote.ps1', 'remove-remote.ps1', 'repair-remote.ps1', 'setup-remote.sh', 'remove-remote.sh', 'WIZARD.cmd', 'WIZARD-TEXT.cmd') {
        Copy-Item (Join-Path $root $f) (Join-Path $inst $f)
    }
    $r = Invoke-Pcx @('version')
    Check 'version: 已安裝的副本與專案資料夾一致' ($r.Code -eq 0 -and $r.Out -match '一致' -and $r.Out -notmatch 'VERSION_MISMATCH') $r
    Add-Content (Join-Path $inst 'setup-remote.ps1') '# old'
    (Get-Item (Join-Path $inst 'pcx.ps1')).LastWriteTime = (Get-Date).AddDays(-3)
    $r = Invoke-Pcx @('version')
    Check 'version: 檔案不一致 → VERSION_MISMATCH，列出檔案並提示 pcx install' ($r.Code -eq 1 -and $r.Out -match 'VERSION_MISMATCH' -and $r.Out -match 'setup-remote\.ps1' -and $r.Out -match 'pcx\.ps1 install') $r
    # 從「已安裝的副本」執行、目前資料夾不是專案資料夾時，用 install 記下的 source.json 找到專案資料夾
    @{ path = "$root" } | ConvertTo-Json | Set-Content (Join-Path $inst 'source.json')
    $r = Invoke-Pcx @('status') -Script (Join-Path $inst 'pcx.ps1')
    Check 'status (已安裝的副本): 依 source.json 比對並提示版本不一致' ($r.Out -match 'VERSION_MISMATCH' -and $r.Out -match [regex]::Escape("$root")) $r

    # --- invite windows：內附 REPAIR.cmd 與 repair-remote.ps1 ---
    Reset-Env
    $r = Invoke-Pcx @('invite', 'windows', '-NoBundle', '-Out', 'kit') -Cwd (Join-Path $tmp 'work')
    $kit = Join-Path $tmp 'work/kit'
    Check 'invite: 產生 REPAIR.cmd 與 repair-remote.ps1' ($r.Code -eq 0 -and (Test-Path (Join-Path $kit 'REPAIR.cmd')) -and (Test-Path (Join-Path $kit 'repair-remote.ps1'))) $r
    $bytes = [IO.File]::ReadAllBytes((Join-Path $kit 'repair-remote.ps1'))
    Check 'invite: repair-remote.ps1 是 UTF-8 with BOM (Windows PowerShell 5.1 需要)' ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) $null
    $rc = Get-Content (Join-Path $kit 'REPAIR.cmd') -Raw
    Check 'invite: REPAIR.cmd 會要求管理員並帶入公鑰與來源限制' ($rc -match 'RunAs' -and $rc -match 'repair-remote\.ps1" -PublicKey "%~dp0pcx\.pub" -AllowFrom "LocalSubnet"' -and $rc -notmatch '-Offline') $null
    Check 'invite: README 說明 REPAIR.cmd 與 pcx 版本' ((Get-Content (Join-Path $kit 'README.txt') -Raw) -match 'REPAIR\.cmd' -and (Get-Content (Join-Path $kit 'README.txt') -Raw) -match 'pcx 版本 [0-9a-f]{8}') $null
}
finally {
    $listener.Stop()
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($fail) { Write-Host "`n$fail 項失敗" -ForegroundColor Red; exit 1 }
Write-Host "`n全部通過" -ForegroundColor Green
