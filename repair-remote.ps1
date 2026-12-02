#Requires -RunAsAdministrator
<#
  在「被管理的 Windows 電腦 (PC2)」上診斷並修復 pcx 的 SSH 連線。由 pcx invite windows 產生的 REPAIR.cmd 呼叫，
  也可由 PC1 的 pcx doctor / pcx repair 經 SSH 送來執行 (只做 Check / Fix)。

    .\repair-remote.ps1                         互動選單：先診斷，再選擇「自動修復」或「移除並重裝 OpenSSH」
    .\repair-remote.ps1 -Mode Check             只診斷 (唯讀，不改任何東西)
    .\repair-remote.ps1 -Mode Fix [-Yes]        修復可安全修復的項目 (補回 sshd 服務登記、開機自動啟動、啟動服務、防火牆規則)
    .\repair-remote.ps1 -Mode Reinstall -PublicKey .\pcx.pub [-AllowFrom LocalSubnet] [-Offline] [-Yes]
                                                移除並重裝 OpenSSH (只能在 PC2 本機執行)

  安全守則 (這些是刻意的設計，請勿改掉)：
  - 絕不使用 sc.exe delete sshd：Windows 內建的 OpenSSH (選用功能) 被刪掉服務登記後，離線電腦無法重新下載，
    而且 MSI 重裝會因檔案仍在而失敗 (1603)。服務登記遺失時，這裡會用原本的 sshd.exe 自動補回。
  - 不刪除任何資料夾：C:\ProgramData\ssh 只會「改名備份」為 ssh.old-日期時間。
  - 重裝前會列出會動到的東西，必須輸入 YES 才會進行 (-Yes 可略過，給已經確認過的人用)。
  - 主機金鑰、授權金鑰與 pcx 安裝紀錄會從備份複製回來，PC1 不會出現「主機金鑰變了」的警告；sshd_config 會回到預設值。
#>
param(
    [ValidateSet('Menu', 'Check', 'Fix', 'Reinstall')][string]$Mode = 'Menu',
    [string]$PublicKey,
    [string]$AllowFrom = '',
    [switch]$Offline,
    [switch]$Yes,
    [switch]$Machine        # 輸出機器可讀的 PCXCHK 行 (PC1 的 pcx doctor/repair 使用，內容以 base64 編碼避免字碼頁問題)
)
$ErrorActionPreference = 'Continue'

$sshDir    = Join-Path $env:ProgramData 'ssh'
$stateFile = Join-Path $sshDir 'pcx-state.json'
$ruleName  = 'OpenSSH-Server-In-TCP'
$here      = if ($PSScriptRoot) { $PSScriptRoot } else { $null }   # 經 SSH 以 stdin 執行時沒有腳本位置

function Write-Line([string]$level, [string]$code, [string]$text) {
    if ($Machine) {
        $b = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($text))
        [Console]::Out.WriteLine("PCXCHK $level $code $b")
    } else {
        $color = switch ($level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'FAIL' { 'Red' } default { 'Gray' } }
        $tag = if ($level -eq 'INFO') { '  ' } else { "[$level] " }
        Write-Host ($tag + $text) -ForegroundColor $color
    }
}

# 找 sshd.exe：服務登記的路徑 > 內建選用功能 > 離線 MSI 版
function Get-SshdCandidates {
    $list = @()
    $svc = Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue
    if ($svc -and $svc.PathName) { $list += ($svc.PathName -replace '^"([^"]+)".*$', '$1' -replace '^(\S+\.exe).*$', '$1') }
    $list += (Join-Path $env:windir 'System32\OpenSSH\sshd.exe')
    $list += (Join-Path $env:ProgramFiles 'OpenSSH\sshd.exe')
    return @($list | Where-Object { $_ } | Select-Object -Unique)
}
function Get-SshdBinary { @(Get-SshdCandidates | Where-Object { Test-Path -LiteralPath $_ })[0] }
function Get-InstallKind([string]$bin) {
    if (-not $bin) { return 'none' }
    if ($bin -like "$env:windir*") { return 'builtin' }
    return 'msi'
}
function Get-SshdPort {
    $cfg = Join-Path $sshDir 'sshd_config'
    if (Test-Path -LiteralPath $cfg) {
        $m = Select-String -LiteralPath $cfg -Pattern '^\s*Port\s+(\d+)' | Select-Object -First 1
        if ($m) { return [int]$m.Matches[0].Groups[1].Value }
    }
    return 22
}
function Get-PcxState {
    if (Test-Path -LiteralPath $stateFile) { try { return (Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json) } catch { } }
    return $null
}
function Get-ExpectedAllow {
    if ($AllowFrom) { return @($AllowFrom -split '\s*,\s*' | Where-Object { $_ }) }
    $s = Get-PcxState
    if ($s -and ($s.PSObject.Properties.Name -contains 'allowFrom') -and $s.allowFrom) { return @($s.allowFrom) }
    return @()
}
function Test-InSshSession { return [bool]($env:SSH_CLIENT -or $env:SSH_CONNECTION) }

# ---------------------------------------------------------------------------
# 診斷：回傳發現的問題清單，每項 @{ Level; Code; Text; Fix (可自動修復時的說明) }
# ---------------------------------------------------------------------------
function Get-Findings {
    $f = New-Object System.Collections.Generic.List[object]
    $add = { param($lv, $code, $text, $fix) $f.Add([pscustomobject]@{ Level = $lv; Code = $code; Text = $text; Fix = $fix }) }

    # 1. sshd 服務登記與程式檔
    $svc = Get-Service sshd -ErrorAction SilentlyContinue
    $bin = Get-SshdBinary
    $kind = Get-InstallKind $bin
    if (-not $svc) {
        if ($bin) {
            & $add 'FAIL' 'SSHD_SERVICE_MISSING' "OpenSSH 程式還在 ($bin)，但 sshd 服務的登記不見了 (常見原因：執行過 sc.exe delete sshd)。" "用原本的 $bin 重新登記 sshd 服務 (開機自動啟動)"
        } else {
            & $add 'FAIL' 'OPENSSH_NOT_INSTALLED' '這台電腦沒有 OpenSSH Server (找不到 sshd.exe，也沒有 sshd 服務)。' $null
        }
    } else {
        $wmi = Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue
        $svcBin = @(Get-SshdCandidates)[0]
        if ($wmi -and $svcBin -and -not (Test-Path -LiteralPath $svcBin)) {
            & $add 'FAIL' 'SSHD_BINARY_MISSING' "sshd 服務登記的程式不存在: $svcBin (OpenSSH 檔案被刪除或移動)。" $null
        } else {
            & $add 'OK' 'SSHD_SERVICE' "sshd 服務已登記 ($(if ($kind -eq 'builtin') { 'Windows 內建 OpenSSH' } else { '離線安裝版 OpenSSH' }): $bin)"
        }
        if ([string]$svc.StartType -ne 'Automatic') {
            & $add 'WARN' 'SSHD_NOT_AUTOMATIC' "sshd 的啟動類型是 $($svc.StartType)，重開機後不會自動啟動。" '改為開機自動啟動'
        }
        if ([string]$svc.Status -ne 'Running') {
            & $add 'FAIL' 'SSHD_STOPPED' "sshd 服務沒有在執行 (目前: $($svc.Status))。" '啟動 sshd 服務'
        } else {
            & $add 'OK' 'SSHD_RUNNING' 'sshd 服務執行中'
        }
    }

    # 2. 設定檔檢查 (sshd -t)
    if ($bin) {
        $cfg = Join-Path $sshDir 'sshd_config'
        if (Test-Path -LiteralPath $cfg) {
            $out = (& $bin -t 2>&1 | Out-String).Trim()
            if ($LASTEXITCODE -ne 0) {
                if ($out -match 'no hostkeys available') {
                    & $add 'WARN' 'SSHD_NO_HOSTKEYS' '還沒有主機金鑰 (第一次啟動 sshd 服務時會自動產生)。' $null
                } else {
                    & $add 'FAIL' 'SSHD_CONFIG_INVALID' "sshd 設定檢查 (sshd -t) 失敗，sshd 會無法啟動: $out" $null
                }
            } else { & $add 'OK' 'SSHD_CONFIG' 'sshd 設定檢查 (sshd -t) 通過' }
        } else {
            & $add 'WARN' 'SSHD_CONFIG_MISSING' "找不到 $cfg (第一次啟動 sshd 服務時會用預設值建立)。" $null
        }
    }

    # 3. 連接埠
    $port = Get-SshdPort
    $listen = @(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
    if ($listen.Count) {
        $names = @($listen | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Select-Object -Unique)
        if ($names -notcontains 'sshd') { & $add 'FAIL' 'PORT_TAKEN' "$port 埠被其他程式佔用: $($names -join ', ')，sshd 無法使用這個埠。" $null }
        else { & $add 'OK' 'PORT_LISTEN' "sshd 正在 $port 埠等待連線" }
    } elseif ($svc -and [string]$svc.Status -eq 'Running') {
        & $add 'FAIL' 'PORT_NOT_LISTENING' "sshd 服務在執行，但沒有在 $port 埠等待連線。" $null
    }

    # 4. 防火牆
    $profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction SilentlyContinue)
    $nets = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)
    $cats = @($nets | ForEach-Object { switch ([string]$_.NetworkCategory) { 'DomainAuthenticated' { 'Domain' } default { [string]$_ } } } | Select-Object -Unique)
    if ($nets.Count) { & $add 'INFO' 'NETWORK' ("目前網路: " + (($nets | ForEach-Object { "$($_.InterfaceAlias) = $($_.NetworkCategory)" }) -join '; ')) $null }
    foreach ($p in $profiles) {
        if ($p.Enabled -and ($cats -contains [string]$p.Name) -and [string]$p.AllowLocalFirewallRules -eq 'False') {
            & $add 'FAIL' 'FIREWALL_LOCAL_RULES_IGNORED' "群組原則設定 $($p.Name) 設定檔「不套用本機防火牆規則」，pcx 的允許規則不會生效。" $null
        }
    }
    $rule = Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
    $expected = @(Get-ExpectedAllow)
    if (-not $rule) {
        & $add 'FAIL' 'FIREWALL_RULE_MISSING' "找不到防火牆規則 $ruleName (允許連入 $port 埠)。" '重新建立允許規則 (來源依安裝時的設定)'
    } else {
        $addr = @((Get-NetFirewallAddressFilter -AssociatedNetFirewallRule $rule).RemoteAddress)
        $pf = Get-NetFirewallPortFilter -AssociatedNetFirewallRule $rule
        $prof = [string]$rule.Profile
        & $add 'INFO' 'FIREWALL_RULE' "防火牆規則 $ruleName : 啟用=$($rule.Enabled) 動作=$($rule.Action) 設定檔=$prof 來源=$($addr -join ',') 埠=$($pf.LocalPort)" $null
        if ([string]$rule.Enabled -ne 'True') { & $add 'FAIL' 'FIREWALL_RULE_DISABLED' "防火牆規則 $ruleName 被停用了。" '重新啟用規則' }
        if ([string]$rule.Action -ne 'Allow') { & $add 'FAIL' 'FIREWALL_RULE_BLOCK' "防火牆規則 $ruleName 的動作是 $($rule.Action)，不是允許。" '改回允許' }
        if ($prof -ne 'Any' -and $cats.Count) {
            $miss = @($cats | Where-Object { $prof -notmatch $_ })
            if ($miss.Count) { & $add 'FAIL' 'FIREWALL_PROFILE_MISMATCH' "規則只套用在「$prof」網路，但目前的網路是「$($cats -join ', ')」，連線會被擋下 (常見於網路被設成「公用」)。若這是可信任的網路，也可以改把它設為「私人網路」。" '讓規則套用在所有網路設定檔 (來源限制不變)' }
        }
        if ($expected.Count -and (($expected | Sort-Object) -join ',') -ne (($addr | Sort-Object) -join ',') -and -not ($expected -contains 'Any' -and $addr -contains 'Any')) {
            & $add 'WARN' 'FIREWALL_SOURCE_CHANGED' "規則的來源被改過: 目前是 $($addr -join ',')，安裝時設定的是 $($expected -join ',')。" "把來源改回 $($expected -join ',')"
        }
        if ($pf -and [string]$pf.LocalPort -ne 'Any' -and @($pf.LocalPort) -notcontains [string]$port) {
            & $add 'WARN' 'FIREWALL_PORT_MISMATCH' "規則允許的埠是 $($pf.LocalPort)，sshd 使用的是 $port。" $null
        }
    }
    # 封鎖規則優先於允許規則
    $blocks = @(Get-NetFirewallRule -PolicyStore ActiveStore -Direction Inbound -Action Block -Enabled True -ErrorAction SilentlyContinue | Where-Object {
        $pfb = $_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
        if (-not ($pfb -and ([string]$pfb.Protocol -in 'TCP', 'Any') -and (([string]$pfb.LocalPort -eq 'Any') -or (@($pfb.LocalPort) -contains [string]$port)))) { return $false }
        # 只針對特定程式的封鎖規則 (例如某個 App 首次連網時按了「封鎖」) 不會影響 sshd
        $afb = $_ | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue
        $prog = if ($afb) { [string]$afb.Program } else { 'Any' }
        if (-not ($prog -eq 'Any' -or $prog -match 'sshd\.exe$')) { return $false }
        # 只針對特定使用者 (LocalUser，例如 AI 沙盒帳號) 的封鎖規則不影響以 SYSTEM 執行的 sshd
        $sfb = $_ | Get-NetFirewallSecurityFilter -ErrorAction SilentlyContinue
        $lu = if ($sfb) { [string]$sfb.LocalUser } else { 'Any' }
        $lu -eq 'Any' -or $lu -match 'S-1-5-18'
    })
    foreach ($b in $blocks) {
        & $add 'FAIL' 'FIREWALL_BLOCK_RULE' "有封鎖規則會擋下 $port 埠 (封鎖優先於允許): $($b.DisplayName) [$($b.Name)]，來源: $($b.PolicyStoreSourceType)。請確認後自行停用 (修復不會自動改動你的封鎖規則)。" $null
    }

    # 5. pcx 金鑰與安裝紀錄
    $keyFile = Join-Path $sshDir 'administrators_authorized_keys'
    if (-not (Test-Path -LiteralPath $keyFile) -or -not (Select-String -LiteralPath $keyFile -Pattern '\spcx\s*$' -Quiet)) {
        & $add 'WARN' 'PCX_KEY_MISSING' "$keyFile 裡沒有 pcx 的金鑰，PC1 會被拒絕登入 (請重新執行 INSTALL.cmd)。" $null
    } else {
        $bad = @((Get-Acl -LiteralPath $keyFile).Access | Where-Object { $_.AccessControlType -eq 'Allow' } | ForEach-Object {
            try { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { [string]$_.IdentityReference }
        } | Where-Object { $_ -notin 'S-1-5-18', 'S-1-5-32-544' })
        if ($bad.Count) { & $add 'FAIL' 'KEY_FILE_ACL' "$keyFile 的權限太寬 (除了 Administrators 與 SYSTEM 還有其他人)，sshd 會忽略這個檔案。" '把權限限制為 Administrators 與 SYSTEM' }
        else { & $add 'OK' 'PCX_KEY' 'pcx 金鑰已授權' }
    }
    if (-not (Get-PcxState)) { & $add 'WARN' 'PCX_STATE_MISSING' "找不到 pcx 的安裝紀錄 ($stateFile)；REMOVE.cmd 將無法還原安裝前的狀態。" $null }
    return $f
}

function Show-Findings($f) {
    foreach ($x in $f) {
        $t = $x.Text
        if ($x.Fix -and $x.Level -ne 'OK') { $t += "  → 可自動修復: $($x.Fix)" }
        Write-Line $x.Level $x.Code $t
    }
    $fail = @($f | Where-Object Level -eq 'FAIL').Count; $warn = @($f | Where-Object Level -eq 'WARN').Count
    if ($Machine) { [Console]::Out.WriteLine("PCXCHK-SUMMARY fail=$fail warn=$warn fixable=$(@($f | Where-Object { $_.Fix -and $_.Level -in 'FAIL', 'WARN' }).Count)") }
    else { Write-Host "`n結果: $fail 個問題、$warn 個提醒。" }
}

# ---------------------------------------------------------------------------
# 修復：只做可以安全還原的動作，不刪除任何東西
# ---------------------------------------------------------------------------
function Register-SshdService([string]$bin) {
    # 與 Windows 內建 OpenSSH / Win32-OpenSSH 的 install-sshd.ps1 相同：LocalSystem、開機自動啟動
    New-Service -Name sshd -BinaryPathName ('"' + $bin + '"') -DisplayName 'OpenSSH SSH Server' -Description 'SSH protocol based service to provide secure encrypted communications between two untrusted hosts over unsecure networks.' -StartupType Automatic -ErrorAction Stop | Out-Null
}
function Invoke-Fixes($f) {
    $done = 0
    $codes = @($f | Where-Object { $_.Fix -and $_.Level -in 'FAIL', 'WARN' } | ForEach-Object Code)
    $port = Get-SshdPort
    if ($codes -contains 'SSHD_SERVICE_MISSING') {
        $bin = Get-SshdBinary
        try { Register-SshdService $bin; Write-Line 'OK' 'FIXED' "已用 $bin 補回 sshd 服務登記"; $done++ }
        catch { Write-Line 'FAIL' 'FIX_FAILED' "補回 sshd 服務登記失敗: $($_.Exception.Message)" }
    }
    if ($codes -contains 'SSHD_NOT_AUTOMATIC') {
        try { Set-Service sshd -StartupType Automatic -ErrorAction Stop; Write-Line 'OK' 'FIXED' 'sshd 已改為開機自動啟動'; $done++ }
        catch { Write-Line 'FAIL' 'FIX_FAILED' "設定開機自動啟動失敗: $($_.Exception.Message)" }
    }
    if ($codes -contains 'KEY_FILE_ACL') {
        $keyFile = Join-Path $sshDir 'administrators_authorized_keys'
        icacls $keyFile /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
        Write-Line 'OK' 'FIXED' '已把授權金鑰檔權限限制為 Administrators 與 SYSTEM'; $done++
    }
    $rule = Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
    $expected = @(Get-ExpectedAllow); if (-not $expected.Count) { $expected = @('LocalSubnet') }
    if ($codes -contains 'FIREWALL_RULE_MISSING') {
        try {
            New-NetFirewallRule -Name $ruleName -DisplayName 'OpenSSH Server (pcx)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort $port -RemoteAddress $expected -Profile Any -ErrorAction Stop | Out-Null
            Write-Line 'OK' 'FIXED' "已重新建立防火牆規則 (來源 $($expected -join ','))"; $done++
        } catch { Write-Line 'FAIL' 'FIX_FAILED' "建立防火牆規則失敗: $($_.Exception.Message)" }
    } elseif ($rule) {
        $set = @{}
        if ($codes -contains 'FIREWALL_RULE_DISABLED') { $set.Enabled = 'True' }
        if ($codes -contains 'FIREWALL_RULE_BLOCK') { $set.Action = 'Allow' }
        if ($codes -contains 'FIREWALL_PROFILE_MISMATCH') { $set.Profile = 'Any' }
        if ($codes -contains 'FIREWALL_SOURCE_CHANGED') { $set.RemoteAddress = $expected }
        if ($set.Count) {
            try { Set-NetFirewallRule -Name $ruleName @set -ErrorAction Stop; Write-Line 'OK' 'FIXED' "已修正防火牆規則: $(($set.Keys | Sort-Object) -join ', ')"; $done++ }
            catch { Write-Line 'FAIL' 'FIX_FAILED' "修正防火牆規則失敗: $($_.Exception.Message)" }
        }
    }
    # 最後才啟動服務 (服務登記補回後才能啟動)
    $svc = Get-Service sshd -ErrorAction SilentlyContinue
    if ($svc -and [string]$svc.Status -ne 'Running' -and ($codes -contains 'SSHD_STOPPED' -or $codes -contains 'SSHD_SERVICE_MISSING')) {
        try { Start-Service sshd -ErrorAction Stop; Write-Line 'OK' 'FIXED' 'sshd 服務已啟動'; $done++ }
        catch {
            Write-Line 'FAIL' 'FIX_FAILED' "sshd 服務無法啟動: $($_.Exception.Message)"
            $ev = Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 5 -ErrorAction SilentlyContinue | ForEach-Object { "$($_.TimeCreated) $($_.Message)" }
            if ($ev) { Write-Line 'INFO' 'EVENTS' ("OpenSSH 事件記錄 (最近 5 筆):`n" + ($ev -join "`n")) }
            Write-Line 'INFO' 'HINT' '若持續無法啟動，請在 PC2 本機執行 REPAIR.cmd 選「移除並重裝 OpenSSH」。'
        }
    }
    return $done
}

# ---------------------------------------------------------------------------
# 移除並重裝：只能在 PC2 本機執行
# ---------------------------------------------------------------------------
function Invoke-Reinstall {
    if (Test-InSshSession) {
        Write-Line 'FAIL' 'REINSTALL_LOCAL_ONLY' '移除並重裝會中斷 SSH，只能在 PC2 本機執行 (REPAIR.cmd)。'
        return $false
    }
    if (-not $PublicKey) { $PublicKey = if ($here) { Join-Path $here 'pcx.pub' } else { '' } }
    $setup = if ($here) { Join-Path $here 'setup-remote.ps1' } else { '' }
    if (-not $setup -or -not (Test-Path -LiteralPath $setup) -or -not $PublicKey -or -not (Test-Path -LiteralPath $PublicKey)) {
        Write-Line 'FAIL' 'REINSTALL_KIT_MISSING' '重裝需要同一個資料夾裡的 setup-remote.ps1 與 pcx.pub (請用 PC1 執行 pcx invite windows 產生的資料夾)。'
        return $false
    }
    $bin = Get-SshdBinary
    $kind = Get-InstallKind $bin
    $msi = if ($here) { Get-ChildItem -LiteralPath $here -Filter 'OpenSSH-*.msi' -ErrorAction SilentlyContinue | Select-Object -First 1 } else { $null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = "$sshDir.old-$stamp"
    $oldState = Get-PcxState
    $allow = @(Get-ExpectedAllow); if (-not $allow.Count) { $allow = @('LocalSubnet') }

    Write-Host "`n=== 移除並重裝 OpenSSH：會做的事 ===" -ForegroundColor Cyan
    Write-Host '  1. 停止 sshd 服務'
    Write-Host "  2. 把設定資料夾 $sshDir 改名為 $(Split-Path $backup -Leaf) (備份，不會刪除)"
    switch ($kind) {
        'builtin' { Write-Host "  3. OpenSSH 程式: 這台用的是 Windows 內建 OpenSSH ($bin)。程式本身不移除 (離線電腦無法重新下載)；若服務登記遺失會自動補回" }
        'msi'     { if ($msi) { Write-Host "  3. OpenSSH 程式: 用 msiexec 移除離線安裝版 ($bin)，再用資料夾內附的 $($msi.Name) 重新安裝" } else { Write-Host "  3. OpenSSH 程式: 離線安裝版 ($bin)，資料夾內沒有安裝檔，所以不移除，只重設設定" } }
        default   { if ($msi) { Write-Host "  3. OpenSSH 程式: 目前沒有安裝，會用資料夾內附的 $($msi.Name) 安裝" } else { Write-Host '  3. OpenSSH 程式: 目前沒有安裝，會從 Windows Update 安裝 (需要網路)' } }
    }
    Write-Host '  4. 從備份複製回: 主機金鑰 (PC1 不會出現主機金鑰變更警告)、授權金鑰、pcx 安裝紀錄；sshd_config 回到預設值'
    Write-Host "  5. 重新執行 setup-remote.ps1：授權 PC1 的金鑰、防火牆只允許 $($allow -join ',')、預設 shell"
    Write-Host '  不會做: 不使用 sc.exe delete、不刪除任何資料夾、不動其他程式。' -ForegroundColor DarkGray
    if ($oldState -and $oldState.passwordDisabled) { Write-Host '  注意: sshd_config 回到預設值後密碼登入會重新開啟，完成後請在 PC1 重新執行 pcx harden <名稱>。' -ForegroundColor Yellow }
    if (-not $Yes) {
        $ans = Read-Host "`n確定要進行嗎? 請輸入 YES (大寫) 繼續，其他任何輸入都會取消"
        if ($ans -cne 'YES') { Write-Host '已取消，沒有做任何變更。'; return $false }
    }

    Write-Host "`n[1/5] 停止 sshd ..."
    Stop-Service sshd -Force -ErrorAction SilentlyContinue
    Write-Host "[2/5] 備份設定資料夾 → $backup"
    if (Test-Path -LiteralPath $sshDir) {
        try { Rename-Item -LiteralPath $sshDir -NewName (Split-Path $backup -Leaf) -ErrorAction Stop }
        catch { Write-Line 'FAIL' 'BACKUP_FAILED' "無法改名 $sshDir : $($_.Exception.Message) (檔案可能被其他程式開著)。已中止，沒有其他變更。"; return $false }
    }
    Write-Host '[3/5] 處理 OpenSSH 程式 ...'
    if ($kind -eq 'msi' -and $msi) {
        $code = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like 'OpenSSH*' -and $_.PSChildName -match '^\{' } | Select-Object -First 1 -ExpandProperty PSChildName
        if ($code) {
            $p = Start-Process msiexec.exe -ArgumentList @('/x', $code, '/qn', '/norestart') -Wait -PassThru -WindowStyle Hidden
            if ($p.ExitCode -notin 0, 3010, 1605) { Write-Line 'WARN' 'MSI_UNINSTALL' "msiexec 移除結束碼 $($p.ExitCode)，改為保留現有程式並只重設設定。" }
        }
    } elseif ($bin -and -not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        try { Register-SshdService $bin; Write-Host "  已用 $bin 補回 sshd 服務登記" }
        catch { Write-Line 'FAIL' 'FIX_FAILED' "補回 sshd 服務登記失敗: $($_.Exception.Message)" }
    }
    Write-Host '[4/5] 還原主機金鑰與 pcx 紀錄 ...'
    New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
    $restored = @()
    if (Test-Path -LiteralPath $backup) {
        foreach ($it in @(Get-ChildItem -LiteralPath $backup -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'ssh_host_*' -or $_.Name -in 'administrators_authorized_keys', 'pcx-state.json' })) {
            Copy-Item -LiteralPath $it.FullName -Destination (Join-Path $sshDir $it.Name) -Force
            $restored += $it.Name
        }
    }
    foreach ($k in @(Get-ChildItem -LiteralPath $sshDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'ssh_host_*' -or $_.Name -eq 'administrators_authorized_keys' })) {
        icacls $k.FullName /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
    }
    $newState = Join-Path $sshDir 'pcx-state.json'
    if (Test-Path -LiteralPath $newState) {
        # sshd_config 回到預設值：密碼登入的狀態要跟著更新，其餘 (安裝前的狀態) 保留給 REMOVE.cmd 使用
        try { $s = Get-Content -LiteralPath $newState -Raw | ConvertFrom-Json; $s | Add-Member -Force -NotePropertyName passwordDisabled -NotePropertyValue $false; if ($kind -eq 'msi' -and $msi) { $s | Add-Member -Force -NotePropertyName msiProductCode -NotePropertyValue $null }; $s | ConvertTo-Json | Set-Content -LiteralPath $newState -Encoding utf8 } catch { }
    }
    $bin2 = Get-SshdBinary
    if ($bin2) {
        $def = Join-Path (Split-Path $bin2) 'sshd_config_default'
        if ((Test-Path -LiteralPath $def) -and -not (Test-Path -LiteralPath (Join-Path $sshDir 'sshd_config'))) { Copy-Item -LiteralPath $def -Destination (Join-Path $sshDir 'sshd_config') }
    }
    if ($restored.Count) { Write-Host "  已從備份複製回: $($restored -join ', ')" }

    Write-Host '[5/5] 重新套用 pcx 設定 (setup-remote.ps1) ...'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $setup, '-PublicKey', $PublicKey, '-AllowFrom', ($allow -join ','))
    if ($Offline) { $argList += '-Offline' }
    & (Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe') @argList
    $ok = ($LASTEXITCODE -eq 0)
    if ($ok -and $kind -eq 'msi' -and $msi -and (Test-Path -LiteralPath $newState)) {
        try {
            $s = Get-Content -LiteralPath $newState -Raw | ConvertFrom-Json
            $pc = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -like 'OpenSSH*' -and $_.PSChildName -match '^\{' } | Select-Object -First 1 -ExpandProperty PSChildName
            $s | Add-Member -Force -NotePropertyName msiProductCode -NotePropertyValue $pc
            $s | ConvertTo-Json | Set-Content -LiteralPath $newState -Encoding utf8
        } catch { }
    }
    if (-not $ok) {
        Write-Line 'FAIL' 'REINSTALL_SETUP_FAILED' "setup-remote.ps1 沒有成功 (見上方 errorRequest)。舊設定在 $backup，可以改回原名還原。"
        return $false
    }
    Write-Host "`n重裝完成。舊設定備份在 $backup (確認一切正常後可自行刪除)。" -ForegroundColor Green
    Write-Host '在 PC1 執行 pcx status 確認；若 PC1 上的註冊不見了，用 pcx add <名稱> <帳號>@<IP> 重新註冊 (不需要密碼)。'
    return $true
}

# ---------------------------------------------------------------------------
switch ($Mode) {
    'Check' {
        Show-Findings (Get-Findings)
        exit 0
    }
    'Fix' {
        $f = Get-Findings
        Show-Findings $f
        $todo = @($f | Where-Object { $_.Fix -and $_.Level -in 'FAIL', 'WARN' })
        if (-not $todo.Count) { Write-Line 'INFO' 'NOTHING_TO_FIX' '沒有可以自動修復的項目。'; exit 0 }
        if (-not $Yes) {
            Write-Host "`n將修復:"; $todo | ForEach-Object { Write-Host "  - $($_.Fix)" }
            if ((Read-Host '確定? (y/N)') -notmatch '^[yY]') { Write-Host '已取消。'; exit 0 }
        }
        [void](Invoke-Fixes $f)
        Write-Line 'INFO' 'RECHECK' '修復後重新檢查:'
        $f2 = Get-Findings
        Show-Findings $f2
        if (@($f2 | Where-Object Level -eq 'FAIL').Count) { exit 2 }
        exit 0
    }
    'Reinstall' {
        if (Invoke-Reinstall) { exit 0 } else { exit 1 }
    }
    default {
        Write-Host 'pcx 修復工具：先檢查 SSH 相關設定 (不會改任何東西) ...' -ForegroundColor Cyan
        $f = Get-Findings
        Show-Findings $f
        $todo = @($f | Where-Object { $_.Fix -and $_.Level -in 'FAIL', 'WARN' })
        Write-Host "`n請選擇:"
        Write-Host "  1. 自動修復上面標示「可自動修復」的項目 ($($todo.Count) 項；不移除任何東西)"
        Write-Host '  2. 移除並重裝 OpenSSH (設定資料夾改名備份；會先列出細節並要求輸入 YES)'
        Write-Host '  3. 離開'
        $c = Read-Host '輸入 1 / 2 / 3'
        if ($c -eq '1') {
            if (-not $todo.Count) { Write-Host '沒有可以自動修復的項目。若仍連不上，可以選 2。' ; exit 0 }
            [void](Invoke-Fixes $f)
            Write-Host "`n修復後重新檢查:" -ForegroundColor Cyan
            Show-Findings (Get-Findings)
        } elseif ($c -eq '2') {
            [void](Invoke-Reinstall)
        } else { Write-Host '已離開，沒有做任何變更。' }
    }
}
