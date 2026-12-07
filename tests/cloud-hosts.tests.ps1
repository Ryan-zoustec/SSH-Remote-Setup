#Requires -Version 7
<#
  雲端 (公網) 主機相關行為的隔離測試 (不連到任何真正的電腦、不碰真正的 ~/.ssh 與 ~\.pcx)。
  執行: pwsh -NoProfile -File tests\cloud-hosts.tests.ps1
  做法: HOME / USERPROFILE 指到暫存資料夾，PCX_SSH_EXE 指向 tests\fake-ssh.ps1，PCX_KEYSCAN_FILE 指向假的 ssh-keyscan 輸出。
        公網位址一律用 RFC 5737 文件網段 (203.0.113.0/24)，不會有任何主機回應。
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..' | Resolve-Path
$pcx = Join-Path $root 'pcx.ps1'
$fake = Join-Path $PSScriptRoot 'fake-ssh.ps1' | Resolve-Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("pcx-cloud-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$fail = 0
$hostsFile = Join-Path $tmp '.pcx/hosts.json'
$knownHosts = Join-Path $tmp '.ssh/known_hosts'
$scanFile = Join-Path $tmp 'keyscan.txt'

function Reset-Env {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force (Join-Path $tmp '.pcx'), (Join-Path $tmp '.ssh'), (Join-Path $tmp 'keys') | Out-Null
    $cfg = @"
# >>> pcx tst-cloud-down >>>
Host tst-cloud-down
    HostName 203.0.113.5
    User ubuntu
    Port 22
    IdentityFile "x"
# <<< pcx tst-cloud-down <<<
"@
    Set-Content (Join-Path $tmp '.ssh/config') $cfg -Encoding utf8NoBOM
    @{ 'tst-cloud-down' = @{ os = 'linux'; admin = $true; addr = '203.0.113.5'; user = 'ubuntu'; port = '22' } } |
        ConvertTo-Json -Depth 8 | Set-Content $hostsFile -Encoding utf8NoBOM
}
function Invoke-Pcx([string[]]$argv) {
    $psi = [Diagnostics.ProcessStartInfo]::new('pwsh')
    foreach ($x in @('-NoProfile', '-File', $pcx) + $argv) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $tmp
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $utf8 = [Text.UTF8Encoding]::new($false)
    $psi.StandardInputEncoding = $utf8; $psi.StandardOutputEncoding = $utf8; $psi.StandardErrorEncoding = $utf8
    $psi.Environment['HOME'] = $tmp; $psi.Environment['USERPROFILE'] = $tmp
    $psi.Environment['PCX_SSH_EXE'] = "$fake"; $psi.Environment['PCX_UTF8_OUT'] = '1'
    $psi.Environment['PCX_NO_PING'] = '1'; $psi.Environment['PCX_NO_ARP'] = '1'
    $psi.Environment['PCX_KEYSCAN_FILE'] = $scanFile
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $p.StandardInput.Close()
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
# 產生一把測試用主機金鑰，回傳 @{ Pub = 'ssh-ed25519 AAAA...'; Fp = 'SHA256:...' }
function New-TestHostKey([string]$file) {
    ssh-keygen -t ed25519 -N '' -C 'test' -f $file -q
    $pub = (Get-Content "$file.pub" -Raw).Trim() -replace '\s+test$', ''
    $fp = [regex]::Match(((ssh-keygen -l -E sha256 -f "$file.pub") -join ' '), 'SHA256:[A-Za-z0-9+/]+').Value
    @{ Pub = $pub; Fp = $fp }
}

try {
    Reset-Env
    # --- 連不上的公網 linux 主機：診斷提示雲端安全群組，不提 Windows 的 REPAIR.cmd，也不掃描別人的網段 ---
    $r = Invoke-Pcx @('status', 'tst-cloud-down', '-Scan')
    Check 'status: 公網位址提示雲端安全群組 (CLOUD_HINT)' ($r.Out -match '\[diag:CLOUD_HINT\]' -and $r.Out -match '安全群組') $r
    Check 'status: linux 主機不提示 REPAIR.cmd' ($r.Out -notmatch 'REPAIR\.cmd') $r
    Check 'status -Scan: 公網位址拒絕掃描同網段' ($r.Out -match '\[diag:SCAN_SKIPPED\].*公網位址' -and $r.Out -notmatch '掃描 203\.0\.113\.1-254') $r
    Check 'status: 公網位址不建議 -Scan' ($r.Out -notmatch 'SCAN_HINT') $r
    $r = Invoke-Pcx @('doctor', 'tst-cloud-down')
    Check 'doctor: linux 連不上時提示 systemctl / 序列主控台，不提 REPAIR.cmd' ($r.Code -eq 1 -and $r.Out -match 'systemctl status ssh' -and $r.Out -notmatch 'REPAIR\.cmd') $r

    # --- add -HostKey：指紋相符才註冊，並寫入 known_hosts、改用嚴格比對 ---
    $k = New-TestHostKey (Join-Path $tmp 'keys/host1')
    Set-Content $scanFile "203.0.113.20 $($k.Pub)" -Encoding ascii
    $r = Invoke-Pcx @('add', 'tst-hk', 'ubuntu@203.0.113.20', '-HostKey', $k.Fp)
    Check 'add -HostKey 相符: 註冊成功' ($r.Code -eq 0 -and (Get-Reg).ContainsKey('tst-hk') -and $r.Out -match '指紋相符') $r
    Check 'add -HostKey 相符: ssh 設定改用 StrictHostKeyChecking yes' ((Get-Cfg) -match '(?s)Host tst-hk.*?StrictHostKeyChecking yes') $r
    Check 'add -HostKey 相符: known_hosts 寫入驗證過的金鑰' ((Test-Path $knownHosts) -and (Get-Content $knownHosts -Raw).Contains("203.0.113.20 $($k.Pub)")) $r
    Check 'add 公網 linux + 免密碼 sudo: 提醒等同 root' ($r.Out -match '等同 root') $r

    # 非 22 埠：known_hosts 用 [主機]:埠 格式
    $r = Invoke-Pcx @('add', 'tst-hk2', 'ubuntu@203.0.113.6', '-Port', '2222', '-HostKey', ($k.Fp -replace '^SHA256:', ''))
    Check 'add -HostKey (不含 SHA256: 前綴、非 22 埠): 成功並寫入 [主機]:埠' ($r.Code -eq 0 -and (Get-Content $knownHosts -Raw).Contains("[203.0.113.6]:2222 $($k.Pub)")) $r

    # 指紋不符：拒絕，不寫設定也不寫 known_hosts
    $before = Get-Content $knownHosts -Raw
    $r = Invoke-Pcx @('add', 'tst-bad', 'ubuntu@203.0.113.7', '-HostKey', 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')
    Check 'add -HostKey 不符: HOSTKEY_MISMATCH 並列出主機提供的指紋' ($r.Code -eq 1 -and $r.Out -match '\[errorRequest:HOSTKEY_MISMATCH\]' -and $r.Out.Contains($k.Fp)) $r
    Check 'add -HostKey 不符: 沒有註冊、沒有寫 ssh 設定與 known_hosts' (-not (Get-Reg).ContainsKey('tst-bad') -and (Get-Cfg) -notmatch 'tst-bad' -and (Get-Content $knownHosts -Raw) -eq $before) $r

    # 讀不到主機金鑰
    Set-Content $scanFile '' -Encoding ascii
    $r = Invoke-Pcx @('add', 'tst-noscan', 'ubuntu@203.0.113.8', '-HostKey', $k.Fp)
    Check 'add -HostKey 讀不到金鑰: HOSTKEY_SCAN_FAILED，不註冊' ($r.Code -eq 1 -and $r.Out -match 'HOSTKEY_SCAN_FAILED' -and (Get-Cfg) -notmatch 'tst-noscan') $r

    $r = Invoke-Pcx @('add', 'tst-hkj', 'ubuntu@10.0.0.5', '-HostKey', $k.Fp, '-Jump', 'u@203.0.113.9')
    Check 'add -HostKey 搭配 -Jump: 明確拒絕' ($r.Code -ne 0 -and $r.Out -match '-HostKey 目前不能和 -Jump' -and (Get-Cfg) -notmatch 'tst-hkj') $r

    $r = Invoke-Pcx @('add', 'tst-fmt', 'ubuntu@203.0.113.8', '-HostKey', 'abc')
    Check 'add -HostKey 格式錯誤: 拒絕' ($r.Code -ne 0 -and $r.Out -match '格式不正確') $r

    # --- 沒給 -HostKey 的公網主機：印出自動信任的指紋請使用者比對 ---
    $k2 = New-TestHostKey (Join-Path $tmp 'keys/host2')
    Add-Content $knownHosts "203.0.113.10 $($k2.Pub)"
    $r = Invoke-Pcx @('add', 'tst-tofu', 'ubuntu@203.0.113.10')
    Check 'add 公網主機未驗證: [hint:HOSTKEY_TOFU] 顯示指紋' ($r.Code -eq 0 -and $r.Out -match '\[hint:HOSTKEY_TOFU\]' -and $r.Out.Contains($k2.Fp)) $r
    Check 'add 未驗證: 維持 accept-new' ((Get-Cfg) -match '(?s)Host tst-tofu.*?StrictHostKeyChecking accept-new') $r
    $r = Invoke-Pcx @('add', 'tst-lan', 'u@127.0.0.1', '-Force')
    Check 'add 區網位址: 不顯示 HOSTKEY_TOFU 與 root 提醒' ($r.Code -eq 0 -and $r.Out -notmatch 'HOSTKEY_TOFU' -and $r.Out -notmatch '等同 root') $r

    # --- 跳板機與 -Key ---
    $r = Invoke-Pcx @('add', 'tst-j', 'ubuntu@10.0.0.6', '-Jump', 'ec2-user@203.0.113.11', '-Key', (Join-Path $tmp 'keys/host1'))
    Check 'add -Jump user@host + -Key: 提醒跳板機不會用 -Key' ($r.Out -match '連到跳板機 .* 時不會使用 -Key') $r
    $r = Invoke-Pcx @('add', 'tst-j2', 'ubuntu@10.0.0.7', '-Jump', 'tst-hk', '-Key', (Join-Path $tmp 'keys/host1'))
    Check 'add -Jump <已註冊名稱>: 不提醒，ProxyJump 指向該名稱' ($r.Out -notmatch '時不會使用 -Key' -and (Get-Cfg) -match '(?s)Host tst-j2.*?ProxyJump tst-hk') $r

    # --- 埠號範圍 ---
    $r = Invoke-Pcx @('add', 'tst-port', 'u@203.0.113.12', '-Port', '70000')
    Check 'add -Port 70000: 拒絕' ($r.Code -ne 0 -and (Get-Cfg) -notmatch 'tst-port') $r

    # --- harden 的 linux 腳本：支援 sshd 服務名稱、檢查 Include、bash 語法 ---
    $src = Get-Content $pcx -Raw
    $hs = [regex]::Match($src, "(?s)'harden' \{.*?\`$script = @'\r?\n(.*?)\r?\n'@").Groups[1].Value
    Check 'harden (linux): reload ssh 失敗時改用 sshd' ($hs -match 'systemctl reload ssh 2>/dev/null \|\| \$S systemctl reload sshd') $null
    Check 'harden (linux): 沒有 Include sshd_config.d 時停下 (不寫入無效設定)' ($hs -match 'Include\[\[:space:\]\]\+/etc/ssh/sshd_config\\\.d/' -and $hs.IndexOf('Include') -lt $hs.IndexOf('tee "$D/00-pcx.conf"')) $null
    $gitBash = 'C:\Program Files\Git\bin\bash.exe'
    if (Test-Path $gitBash) {
        $f = Join-Path $tmp 'harden.sh'; [IO.File]::WriteAllText($f, ($hs -replace "`r`n", "`n"))
        $out = & $gitBash -n ($f -replace '\\', '/') 2>&1 | Out-String
        Check 'harden (linux) 腳本 bash -n 語法正確' ($LASTEXITCODE -eq 0) ([pscustomobject]@{ Out = $out; Code = $LASTEXITCODE })
    }
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($fail) { Write-Host "`n$fail 項失敗" -ForegroundColor Red; exit 1 }
Write-Host "`n全部通過" -ForegroundColor Green
