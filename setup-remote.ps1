#Requires -RunAsAdministrator
<#
  在「被管理的 Windows 電腦」上執行：啟用 OpenSSH Server，只允許金鑰登入，並限制連入來源。
  會把「動手前的狀態」記錄到 %ProgramData%\ssh\pcx-state.json，remove-remote.ps1 依此完整還原。
    .\setup-remote.ps1 -PublicKey "ssh-ed25519 AAAA... pcx"
    .\setup-remote.ps1 -PublicKey .\id.pub -AllowFrom 192.168.1.0/24,100.64.0.0/10 -DisablePasswordLogin
  -AllowFrom: LocalSubnet (預設) | 網段/IP，可用逗號分隔 | Any
  -Offline: 這台電腦不能上網，只用同資料夾內附的 OpenSSH-*.msi 安裝 (pcx invite windows 預設會加)
#>
param(
    [Parameter(Mandatory)][string]$PublicKey,   # 公鑰內容，或 .pub 檔路徑
    [string]$AllowFrom = 'LocalSubnet',
    [switch]$DisablePasswordLogin,
    [switch]$Offline,             # pcx invite 內附離線安裝檔時加上：缺少安裝檔就報錯，不改連 Windows Update
    [switch]$SkipInstall          # OpenSSH Server 已裝好：完全不做安裝，只設定金鑰、防火牆與 shell
)
$ErrorActionPreference = 'Stop'

# 關閉主控台的「快速編輯」：在視窗內點一下會進入「選取」模式並暫停整個安裝 (看起來像卡住)
try {
    Add-Type -Namespace Pcx -Name Con -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
'@
    $hIn = [Pcx.Con]::GetStdHandle(-10); $m = 0
    if ([Pcx.Con]::GetConsoleMode($hIn, [ref]$m)) { [void][Pcx.Con]::SetConsoleMode($hIn, (($m -band (-bnot 0x40)) -bor 0x80)) }
} catch { }

# 0. 安裝記錄：整個過程 (含診斷資訊) 寫到腳本旁的 pcx-install-*.log，資料夾不能寫時改放 %TEMP%
$logName = 'pcx-install-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date)
$LogFile = Join-Path $PSScriptRoot $logName
try { [IO.File]::WriteAllText($LogFile, '') } catch { $LogFile = Join-Path $env:TEMP $logName }
try { Start-Transcript -LiteralPath $LogFile -Force | Out-Null } catch { $LogFile = $null }
Write-Host "pcx PC2 安裝程式 (2026-12 版，支援離線安裝)$(if ($LogFile) { "；安裝記錄即時寫入: $LogFile" })"

# 讀記錄檔最後幾行 (CBS.log 等可能被系統鎖住，用共用模式讀)
function Get-LogTail([string]$path, [int]$lines = 40) {
    if (-not (Test-Path -LiteralPath $path)) { return "(找不到 $path)" }
    try {
        $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
        try {
            $len = [Math]::Min($fs.Length, 200KB); [void]$fs.Seek(-$len, 'End')
            $buf = New-Object byte[] $len; [void]$fs.Read($buf, 0, $len)
        } finally { $fs.Dispose() }
        $text = [Text.Encoding]::UTF8.GetString($buf) -replace "`0", ''
        return (@($text -split "`r?`n") | Select-Object -Last $lines) -join "`n"
    } catch { return "(無法讀取 $path : $($_.Exception.Message))" }
}

# 診斷資訊：先收集在記憶體，結束時接在記錄檔最後 (不印在畫面上，畫面保持簡潔)
$Diag = New-Object System.Collections.Generic.List[string]
function Write-Diag([string]$title, [scriptblock]$block) {
    if (-not $LogFile) { return }
    try { $text = (& $block 2>&1 | Out-String -Width 200).TrimEnd() } catch { $text = "(失敗: $($_.Exception.Message))" }
    $Diag.Add("===== $title =====`r`n$text`r`n")
}
# 結束記錄：停止 transcript，接上診斷資訊，並在畫面上指出記錄檔位置
function Close-Log([string]$hint) {
    if (-not $LogFile) { return }
    try { Stop-Transcript | Out-Null } catch { }
    try { [IO.File]::AppendAllText($LogFile, "`r`n" + ($Diag -join "`r`n"), (New-Object Text.UTF8Encoding $false)) } catch { }
    Write-Host "  記錄: $LogFile$hint"
}

function Write-FailureDiag([string]$code) {
    if ($code -match 'CAPABILITY|OPENSSH|WINDOWS_UPDATE') {
        Write-Diag 'Windows Update 服務' { Get-Service wuauserv, bits, TrustedInstaller -ErrorAction SilentlyContinue | Format-Table Name, Status, StartType -AutoSize }
        Write-Diag 'Windows Update 原則 (WSUS)' { Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue | Format-List }
        Write-Diag '選用功能來源原則 (Servicing)' { Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Servicing' -ErrorAction SilentlyContinue | Format-List }
        Write-Diag 'WinHTTP Proxy' { netsh winhttp show proxy }
        Write-Diag 'DISM.log 最後 60 行' { Get-LogTail (Join-Path $env:windir 'Logs\DISM\dism.log') 60 }
        Write-Diag 'CBS.log 最後 60 行' { Get-LogTail (Join-Path $env:windir 'Logs\CBS\CBS.log') 60 }
    }
    Write-Diag 'sshd 服務與 22 埠' {
        Get-Service sshd, ssh-agent -ErrorAction SilentlyContinue | Format-Table Name, Status, StartType -AutoSize
        Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { "22 埠由 PID $($_.OwningProcess) ($((Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName)) 監聽" }
    }
    Write-Diag 'OpenSSH 事件記錄 (最近 20 筆)' { Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 20 -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, LevelDisplayName, Message -Wrap }
}

Write-Diag '環境' {
    $os = Get-CimInstance Win32_OperatingSystem
    "時間       : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    "電腦/帳號  : $env:COMPUTERNAME / $env:USERDOMAIN\$env:USERNAME"
    "Windows    : $($os.Caption) $($os.Version) (build $($os.BuildNumber)) $($os.OSArchitecture) 語系 $((Get-Culture).Name)"
    "PowerShell : $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
    "腳本位置   : $PSCommandPath"
    "參數       : AllowFrom=$AllowFrom DisablePasswordLogin=$DisablePasswordLogin Offline=$Offline SkipInstall=$SkipInstall"
    "已提升權限 : $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
    Get-Service sshd, wuauserv -ErrorAction SilentlyContinue | Format-Table Name, Status, StartType -AutoSize
    Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize
}

if (Test-Path -LiteralPath $PublicKey) { $PublicKey = (Get-Content -LiteralPath $PublicKey -Raw).Trim() }
if ($PublicKey -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-\S+) \S+') {
    throw '公鑰格式不正確，請提供 ssh-ed25519 / ssh-rsa / ecdsa 開頭的整行內容 (.pub 檔)。'
}
$addr = @($AllowFrom -split '\s*,\s*' | Where-Object { $_ })
foreach ($a in $addr) {
    if ($a -notin 'LocalSubnet', 'Any' -and $a -notmatch '^[0-9A-Fa-f:.]+(/\d{1,3})?$') {
        Write-Host '[errorRequest:INVALID_ALLOW_FROM]' -ForegroundColor Red
        Write-Host "  問題: 來源限制格式不正確: $a"
        Write-Host '  需要: 請用 LocalSubnet、Any，或 IP / CIDR 網段 (例如 192.168.1.0/24)，多個以逗號分隔。'
        exit 1
    }
}
# 金鑰的 from= 來源清單：LocalSubnet => 私有網段 (網路變動也不會被鎖在外面)；含 Any => 不限制
$privateNets = '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '169.254.0.0/16', '127.0.0.0/8', 'fc00::/7', 'fe80::/10', '::1/128'
$srcNets = @()
if ($addr -notcontains 'Any') {
    foreach ($a in $addr) { if ($a -eq 'LocalSubnet') { $srcNets += $privateNets } else { $srcNets += $a } }
}
if ($addr -contains 'Any') { Write-Warning 'AllowFrom=Any：任何來源都連得到 22 埠。請確認雲端安全群組已限制來源，或改用 VPN。' }

$sshDir    = Join-Path $env:ProgramData 'ssh'
$stateFile = Join-Path $sshDir 'pcx-state.json'
$ruleName  = 'OpenSSH-Server-In-TCP'

# 無法自行解決時，輸出固定格式的 errorRequest，請使用者處理
function Stop-WithErrorRequest([string]$code, [string]$problem, [string]$need) {
    Write-Host "[errorRequest:$code]" -ForegroundColor Red
    Write-Host "  問題: $problem"
    Write-Host "  需要: $need"
    Write-FailureDiag $code
    Close-Log ' (含診斷資訊，可整個檔案傳給 PC1 判斷)'
    exit 1
}

# 沒預料到的錯誤：同樣收集診斷資訊並指出記錄檔
trap {
    Write-Host "[errorRequest:SETUP_UNEXPECTED_ERROR]" -ForegroundColor Red
    Write-Host "  問題: 安裝途中發生未預期的錯誤: $($_.Exception.Message) (第 $($_.InvocationInfo.ScriptLineNumber) 行)"
    Write-Host '  需要: 請把下面的記錄檔傳給 PC1 判斷。'
    $err = $_
    Write-Diag '錯誤詳細' { $err | Format-List * -Force; $err.ScriptStackTrace }
    Write-FailureDiag 'SETUP_UNEXPECTED_ERROR'
    Close-Log ''
    exit 1
}

# 在背景工作中執行，逾時就停下來 (Get/Add-WindowsCapability 在 Windows Update 不通時可能無限期卡在進度條)
function Invoke-WithTimeout([string]$label, [scriptblock]$block, [object[]]$argList, [int]$timeoutSec) {
    $job = Start-Job -ScriptBlock $block -ArgumentList $argList
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        while (-not (Wait-Job $job -Timeout 30)) {
            if ($sw.Elapsed.TotalSeconds -ge $timeoutSec) { return @{ TimedOut = $true } }
            Write-Host ("  {0} 進行中... 已經過 {1:0} 分 {2:00} 秒 (上限 {3} 分鐘)" -f $label, [math]::Floor($sw.Elapsed.TotalMinutes), $sw.Elapsed.Seconds, [int]($timeoutSec / 60))
        }
        $out = Receive-Job $job -ErrorAction Stop
        return @{ TimedOut = $false; Output = $out }
    } finally { Remove-Job $job -Force -ErrorAction SilentlyContinue }
}
$wuHelp = '這一步要從 Windows Update 下載 OpenSSH Server。若這台電腦不能上網，請在 PC1 用新版 pcx invite windows 重新產生資料夾 (會內附 OpenSSH 安裝檔，可離線安裝)。否則請確認：(1) 這台電腦能上網；(2) 服務「Windows Update」(wuauserv) 沒有被停用；(3) 沒有被公司 WSUS / 群組原則擋住 (選用功能無法從 WSUS 取得)。也可以改用「設定 > 系統 > 選用功能 > 新增功能 > OpenSSH 伺服器」手動安裝，或離線安裝 Win32-OpenSSH (github.com/PowerShell/Win32-OpenSSH 的 MSI)，裝好後再重新執行 INSTALL.cmd (會略過下載)。'

# 1. 安裝並啟動 OpenSSH Server (先記下原本狀態)
$svcBefore  = Get-Service sshd -ErrorAction SilentlyContinue
$wasRunning = [bool]($svcBefore -and $svcBefore.Status -eq 'Running')
if ($SkipInstall -and -not $svcBefore) {
    Stop-WithErrorRequest 'OPENSSH_NOT_INSTALLED' '指定了略過安裝 (-SkipInstall)，但這台電腦沒有 sshd 服務。' '請先裝好 OpenSSH Server (例如執行 Win32-OpenSSH 的 .msi)，或在 PC1 用 pcx invite windows (不加 -SkipInstall) 產生含安裝檔的資料夾。'
}
$msiFile    = Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'OpenSSH-*.msi' -ErrorAction SilentlyContinue | Select-Object -First 1
$installMethod = $null; $msiProductCode = $null; $fwRuleByInstaller = $false
if ($svcBefore) {
    # 已經有 sshd 服務 (內建選用功能或 Win32-OpenSSH MSI)：直接沿用
    Write-Host 'OpenSSH Server 已安裝，略過安裝。'
    $installedBefore = $true
} elseif ($msiFile) {
    # 離線安裝：使用 PC1 (pcx invite) 內附的 Microsoft 官方 OpenSSH MSI，不需要網路
    $msiHelp = '請在 PC1 重新執行 pcx invite windows 產生新的資料夾，整個資料夾 (含 .msi 與 openssh-msi.sha256) 原樣複製到這台電腦後再執行 INSTALL.cmd。'
    $osArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $msiArch = if ($msiFile.Name -match 'ARM64') { 'ARM64' } elseif ($msiFile.Name -match 'Win64') { 'AMD64' } else { 'x86' }
    if ($osArch -ne $msiArch) {
        $hint = if ($osArch -eq 'ARM64') { 'pcx invite windows -Arch arm64' } else { 'pcx invite windows' }
        Stop-WithErrorRequest 'OPENSSH_MSI_ARCH_MISMATCH' "內附的安裝檔 $($msiFile.Name) 是 $msiArch 版，這台電腦是 $osArch。" "請在 PC1 執行 $hint 重新產生資料夾。"
    }
    $sumFile = Join-Path $PSScriptRoot 'openssh-msi.sha256'
    $want = if (Test-Path -LiteralPath $sumFile) { ((Get-Content -LiteralPath $sumFile -Raw).Trim() -split '\s+')[0] } else { '' }
    $got = (Get-FileHash -LiteralPath $msiFile.FullName -Algorithm SHA256).Hash
    if (-not $want -or $got -ne $want) {
        Stop-WithErrorRequest 'OPENSSH_MSI_HASH_MISMATCH' "內附的 $($msiFile.Name) 與 openssh-msi.sha256 不符或缺少校驗檔 (檔案可能損毀或被替換)，為安全起見不安裝。" $msiHelp
    }
    $sig = Get-AuthenticodeSignature -LiteralPath $msiFile.FullName
    Write-Diag 'OpenSSH 安裝檔' { "檔案: $($msiFile.FullName)"; "SHA256: $got (與 openssh-msi.sha256 相符)"; "簽章: $($sig.Status) $($sig.SignerCertificate.Subject)" }
    $rulesBefore = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    $logDir = if ($LogFile) { Split-Path $LogFile } else { $env:TEMP }
    $msiLog = Join-Path $logDir ('pcx-openssh-msi-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
    Write-Host "離線安裝 OpenSSH Server ($($msiFile.Name)，不需要網路，約 1 分鐘) ..."
    $p = Start-Process msiexec.exe -ArgumentList @('/i', "`"$($msiFile.FullName)`"", 'ADDLOCAL=Server', '/qn', '/norestart', '/l*v', "`"$msiLog`"") -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit(600000)) {
        Write-Diag 'MSI 安裝記錄最後 60 行' { Get-Content -LiteralPath $msiLog -Tail 60 -ErrorAction SilentlyContinue }
        Stop-WithErrorRequest 'OPENSSH_INSTALL_TIMEOUT' 'OpenSSH Server 安裝程式 (msiexec) 超過 10 分鐘沒有結束。' "可能有其他安裝程式正在執行 (例如 Windows Update)。請重開機後再執行 INSTALL.cmd；MSI 安裝記錄: $msiLog"
    }
    if ($p.ExitCode -notin 0, 3010) {
        Write-Diag 'MSI 安裝記錄最後 60 行' { Get-Content -LiteralPath $msiLog -Tail 60 -ErrorAction SilentlyContinue }
        Stop-WithErrorRequest 'OPENSSH_INSTALL_FAILED' "OpenSSH Server 安裝程式 (msiexec) 失敗，結束碼 $($p.ExitCode)。" "1603 多半是權限或防毒攔截，1618 代表另有安裝程式執行中 (請稍後或重開機再試)。MSI 安裝記錄: $msiLog"
    }
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        Stop-WithErrorRequest 'OPENSSH_INSTALL_FAILED' 'MSI 安裝完成，但找不到 sshd 服務。' "MSI 安裝記錄: $msiLog"
    }
    $installedBefore = $false; $installMethod = 'msi'
    $msiProductCode = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like 'OpenSSH*' -and $_.PSChildName -match '^\{' } | Select-Object -First 1 -ExpandProperty PSChildName
    # 安裝程式自己加的防火牆規則可能對所有來源開放 22 埠：停用，改由下面 pcx 的規則限制來源
    foreach ($fr in @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $rulesBefore })) {
        if ($fr.Name -eq $ruleName) { $fwRuleByInstaller = $true; continue }
        if ($fr.Direction -eq 'Inbound' -and $fr.Enabled -eq 'True') {
            Set-NetFirewallRule -Name $fr.Name -Enabled False
            Write-Host "已停用安裝程式新增的防火牆規則: $($fr.DisplayName) (改由 pcx 規則限制來源)"
        }
    }
    Write-Host 'OpenSSH Server 安裝完成。'
} else {
    if ($Offline) {
        Stop-WithErrorRequest 'OPENSSH_MSI_MISSING' '這台電腦還沒有 OpenSSH Server，資料夾裡也找不到內附的安裝檔 (OpenSSH-*.msi)，而這台電腦不能連 Windows Update。' '請在 PC1 用新版 pcx invite windows 重新產生資料夾，確認裡面有 OpenSSH-*.msi 與 openssh-msi.sha256，再把整個資料夾複製過來執行 INSTALL.cmd。'
    }
    $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
    if ($wu -and $wu.StartType -eq 'Disabled') {
        Stop-WithErrorRequest 'WINDOWS_UPDATE_DISABLED' 'Windows Update 服務 (wuauserv) 被停用，無法下載 OpenSSH Server，安裝會一直卡住。' $wuHelp
    }
    $wsus = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name UseWUServer -ErrorAction SilentlyContinue
    if ($wsus -and $wsus.UseWUServer -eq 1) {
        Write-Warning '這台電腦的 Windows Update 由 WSUS 管理，下載選用功能可能失敗或卡住。若逾時，請依提示改用手動安裝。'
    }
    Write-Host '查詢 OpenSSH Server 選用功能 (可能需要 1~2 分鐘) ...'
    try {
        $r = Invoke-WithTimeout '查詢選用功能' { Get-WindowsCapability -Online -Name 'OpenSSH.Server*' | Select-Object -First 1 Name, @{ n = 'State'; e = { [string]$_.State } } } @() 300
    } catch { Stop-WithErrorRequest 'WINDOWS_CAPABILITY_QUERY_FAILED' "無法查詢 Windows 選用功能: $($_.Exception.Message)" '請確認 Windows Update 服務未被停用，並以系統管理員身分執行；重開機後再試。' }
    if ($r.TimedOut) { Stop-WithErrorRequest 'WINDOWS_CAPABILITY_QUERY_TIMEOUT' '查詢 Windows 選用功能超過 5 分鐘沒有回應。' $wuHelp }
    $cap = @($r.Output)[0]
    if (-not $cap) { Stop-WithErrorRequest 'OPENSSH_NOT_AVAILABLE' '這個 Windows 版本找不到 OpenSSH Server 選用功能 (需要 Windows 10 1809 / Server 2019 以上)。' '請升級 Windows，或手動安裝 Win32-OpenSSH 後再重新執行本安裝。' }
    $installedBefore = ($cap.State -eq 'Installed')
    if (-not $installedBefore) {
        Write-Host '從 Windows Update 下載並安裝 OpenSSH Server (通常 1~5 分鐘，網路慢時更久；請勿點選視窗內容，以免暫停) ...'
        try {
            $r = Invoke-WithTimeout '安裝 OpenSSH Server' { param($n) Add-WindowsCapability -Online -Name $n | Out-Null } @($cap.Name) 1200
        } catch { Stop-WithErrorRequest 'OPENSSH_INSTALL_FAILED' "安裝 OpenSSH Server 失敗: $($_.Exception.Message)" $wuHelp }
        if ($r.TimedOut) { Stop-WithErrorRequest 'OPENSSH_INSTALL_TIMEOUT' '安裝 OpenSSH Server 超過 20 分鐘仍未完成 (Windows Update 下載卡住)。' $wuHelp }
    }
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        Stop-WithErrorRequest 'OPENSSH_INSTALL_FAILED' '安裝程序已結束，但找不到 sshd 服務。' $wuHelp
    }
}
New-Item -ItemType Directory -Force -Path $sshDir | Out-Null

$state = $null
if (Test-Path $stateFile) { $state = Get-Content $stateFile -Raw | ConvertFrom-Json }
if (-not $state) {
    $rule = Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
    $prevAddr = $null; $prevEnabled = $null
    if ($rule) {
        $prevAddr = @((Get-NetFirewallAddressFilter -AssociatedNetFirewallRule $rule).RemoteAddress)
        $prevEnabled = [string]$rule.Enabled
    }
    $shellProp = Get-ItemProperty 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -ErrorAction SilentlyContinue
    $state = [pscustomobject]@{
        installedServer   = (-not $installedBefore)
        wasRunning        = $wasRunning
        firewallExisted   = ([bool]$rule -and -not $fwRuleByInstaller)
        installMethod     = $installMethod
        msiProductCode    = $msiProductCode
        prevRemoteAddress = $prevAddr
        prevEnabled       = $prevEnabled
        prevDefaultShell  = $(if ($shellProp) { $shellProp.DefaultShell } else { $null })
        setDefaultShell   = $false
        passwordDisabled  = $false
    }
}

try {
    Set-Service sshd -StartupType Automatic
    Start-Service sshd
} catch { Stop-WithErrorRequest 'SSHD_START_FAILED' "sshd 服務無法啟動: $($_.Exception.Message)" '請檢查 22 埠是否被其他程式佔用，或到事件檢視器 > OpenSSH 記錄查看原因。' }

# 2. 防火牆：只允許指定來源連入 22 埠
if (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue) {
    Set-NetFirewallRule -Name $ruleName -Enabled True -RemoteAddress $addr
} else {
    New-NetFirewallRule -Name $ruleName -DisplayName 'OpenSSH Server (pcx)' -Enabled True `
        -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 -RemoteAddress $addr | Out-Null
}
# 其他「對所有來源開放」的 OpenSSH 規則 (例如先前手動安裝 Win32-OpenSSH MSI 時加的 OpenSSH SSH Server Preview (sshd)) 會讓上面的來源限制失效：停用並記錄，移除時恢復
$disabledRules = @(if ($state.PSObject.Properties.Name -contains 'disabledRules') { $state.disabledRules })
foreach ($fr in @(Get-NetFirewallRule -DisplayName 'OpenSSH*' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $ruleName -and $_.Direction -eq 'Inbound' -and $_.Action -eq 'Allow' -and $_.Enabled -eq 'True' })) {
    Set-NetFirewallRule -Name $fr.Name -Enabled False
    if ($disabledRules -notcontains $fr.Name) { $disabledRules += $fr.Name }
    Write-Host "已停用對所有來源開放的防火牆規則: $($fr.DisplayName) (改由 pcx 規則限制來源，移除時恢復)"
}
$state | Add-Member -Force -NotePropertyName disabledRules -NotePropertyValue $disabledRules

# 3. 寫入公鑰 (系統管理員群組使用 administrators_authorized_keys)
#    加上 from= (只接受來自允許來源的連線，私鑰外流也無法從別處使用) 與 restrict (關閉轉發/agent/X11/pty)
$keyFile = Join-Path $sshDir 'administrators_authorized_keys'
if (-not (Test-Path $keyFile)) { New-Item -ItemType File -Path $keyFile -Force | Out-Null }
$keyBody = ($PublicKey -split '\s+')[1]
$opts = if ($srcNets.Count) { 'from="' + ($srcNets -join ',') + '",restrict' } else { 'restrict' }
# 同一把金鑰已存在 (舊版沒有選項，或來源不同) 時先移除舊行再寫入
$keep = @(Get-Content $keyFile | Where-Object { $_ -and -not $_.Contains($keyBody) })
Set-Content -Path $keyFile -Value ($keep + "$opts $PublicKey") -Encoding ascii
icacls $keyFile /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

# 4. 預設 shell：有 PowerShell 7 就用它，否則用 Windows PowerShell (否則 SSH 預設會是 cmd.exe)
$pwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
$winps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
$shell = if (Test-Path $pwsh) { $pwsh } else { $winps }
New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' -Force | Out-Null
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value $shell -PropertyType String -Force | Out-Null
$state.setDefaultShell = $true

# 4b. 本機管理員帳號：讓 SSH 登入拿到完整 (已提升) 的管理員權限
#     Windows 預設會把「本機帳號的遠端登入」降成一般權限 (UAC 遠端限制)，設 LocalAccountTokenFilterPolicy=1 解除。
#     安全影響：此電腦所有本機管理員帳號的遠端登入 (SSH、SMB、WinRM 等) 都會是完整管理員權限。原值記入狀態檔，移除時還原。
$polPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
if ($env:USERDOMAIN -eq $env:COMPUTERNAME) {
    if (-not ($state.PSObject.Properties.Name -contains 'tokenFilterSet') -or -not $state.tokenFilterSet) {
        $prop = Get-ItemProperty -Path $polPath -Name LocalAccountTokenFilterPolicy -ErrorAction SilentlyContinue
        $prev = if ($prop) { [int]$prop.LocalAccountTokenFilterPolicy } else { $null }
        $state | Add-Member -Force -NotePropertyName prevTokenFilter -NotePropertyValue $prev
        $state | Add-Member -Force -NotePropertyName tokenFilterSet  -NotePropertyValue $true
    }
    New-ItemProperty -Path $polPath -Name LocalAccountTokenFilterPolicy -Value 1 -PropertyType DWord -Force | Out-Null
    Write-Host '已設定 LocalAccountTokenFilterPolicy=1：本機管理員帳號經 SSH 登入時具有完整管理員權限 (移除時會還原)。'
    Write-Host '  注意：這也適用於其他遠端登入方式 (SMB/WinRM)，請確保本機管理員帳號都有強密碼。' -ForegroundColor Yellow
}

# 5. 可選：關閉密碼登入
if ($DisablePasswordLogin) {
    $cfg = Join-Path $sshDir 'sshd_config'
    $cfgLines = @(Get-Content $cfg)
    foreach ($kv in @(@('PasswordAuthentication', 'PasswordAuthentication'), @('KbdInteractiveAuthentication', '(KbdInteractiveAuthentication|ChallengeResponseAuthentication)'))) {
        $out = New-Object System.Collections.Generic.List[string]; $hit = $false
        foreach ($l in $cfgLines) { if ($l -match ('^\s*#?\s*' + $kv[1] + '\s')) { $out.Add($kv[0] + ' no'); $hit = $true } else { $out.Add($l) } }
        if (-not $hit) {
            $o2 = New-Object System.Collections.Generic.List[string]; $done = $false
            foreach ($l in $out) { if (-not $done -and $l -match '^\s*Match\s') { $o2.Add($kv[0] + ' no'); $done = $true }; $o2.Add($l) }
            if (-not $done) { $o2.Add($kv[0] + ' no') }
            $out = $o2
        }
        $cfgLines = $out.ToArray()
    }
    $cfgLines | Set-Content $cfg -Encoding ascii
    $state.passwordDisabled = $true
    Restart-Service sshd
}

# 記下安裝時的來源限制：REPAIR.cmd / pcx doctor 用它判斷防火牆規則的來源是否被改過
$state | Add-Member -Force -NotePropertyName allowFrom -NotePropertyValue $addr
$state | ConvertTo-Json | Set-Content $stateFile -Encoding utf8

$sshd = (Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue).PathName
if ($sshd) { $sshd = $sshd.Trim('"') }
if ($sshd -and (Test-Path -LiteralPath $sshd)) {
    $upd = if ($sshd -like "$env:windir*") { '由 Windows Update 維護，請定期更新 Windows' } else { '離線安裝版，要更新請在 PC1 用新版 pcx invite 產生資料夾後重新安裝' }
    Write-Host "OpenSSH Server 版本: $((Get-Item -LiteralPath $sshd).VersionInfo.ProductVersion) ($upd)"
}

$all = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^127\.' } | Select-Object -ExpandProperty IPAddress)
if ($all.Count -eq 0) {
    Stop-WithErrorRequest 'NO_IP_ADDRESS' 'SSH 已安裝，但這台電腦目前沒有任何 IPv4 位址 (沒接網路?)。' '請接上網路或用網線直連 PC1，並替兩台設定同網段的固定 IP (例如 192.168.50.1 / 192.168.50.2)，再重新執行本安裝或自行查 IP。'
}
Write-Host "`n完成。從 PC1 註冊：" -ForegroundColor Green
$all | ForEach-Object {
    $note = if ($_ -like '169.254.*') { '   (自動配置位址：網線直連且沒設固定 IP 時才會出現，建議改設固定 IP)' } else { '' }
    Write-Host "  pcx add pc2 $env:USERNAME@$_$note"
}
Write-Host "`n提醒：此帳號 ($env:USERNAME) 必須是這台電腦的管理員，金鑰才會生效；SSH 無法跳出 UAC，一般帳號不能提升權限。"
Write-Diag '完成時狀態' { Get-Service sshd | Format-Table Name, Status, StartType -AutoSize; Get-NetFirewallRule -Name $ruleName | Get-NetFirewallAddressFilter | Format-List RemoteAddress }
Close-Log ''
