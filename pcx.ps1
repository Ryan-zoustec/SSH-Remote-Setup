#Requires -Version 7
<#
  pcx - 在 PC1 上用一個指令管理並操作遠端電腦 (Windows / Ubuntu / 雲端 VM)。

  pcx gui                              Windows 視窗精靈 (雙擊 WIZARD.cmd 開啟)：按鈕操作新增 PC2、檢查在線、harden、teardown、forget、遠端 MCP
  pcx wizard                           Windows 文字互動精靈：一步步詢問並代為執行 (也可雙擊 WIZARD-TEXT.cmd)
  pcx guide [名稱]                     引導流程：檢查目前做到哪一步，並告訴你下一個要執行的指令 (從這裡開始)
  pcx help [主題]                      完整中文使用說明；主題: setup admin errors env daily remove security ai notes
  pcx install                          安裝成全域指令 (只需一次)
  pcx invite windows|ubuntu            產生「給 PC2 的明文資料夾」(腳本 + 你的公鑰，無編碼/混淆；加 -SingleFile 改為單一檔案)
  pcx add <名稱> <user@主機>           註冊一台電腦並測試連線 (同時檢查遠端是否具管理員/sudo 權限)
  pcx <名稱> "<指令>"                  在遠端執行指令，回傳完整輸出與 [exit code: N]
  pcx <名稱> -File script.ps1|.sh      在遠端執行本機的腳本檔
  pcx put <名稱> <本機路徑> <遠端路徑>  上傳檔案或資料夾
  pcx get <名稱> <遠端路徑> <本機路徑>  下載檔案或資料夾
  pcx harden <名稱>                    確認金鑰可用後，關閉 PC2 的密碼登入 (只留金鑰)
  pcx list                             列出已註冊的電腦 (含連線目標與 admin 狀態)
  pcx forget <名稱>                    只刪 PC1 本機的註冊紀錄，不連到 PC2 (會先列出並確認，-Yes 略過；舊名 pcx remove 仍可用)
  pcx status [名稱]                    檢測已註冊的電腦是否存活 (平行檢測；連不上的會自動診斷原因，例如 22 埠被擋、sshd 沒跑、IP 變了；有離線時結束碼為 1)
  pcx status <名稱> -Scan              另外掃描同網段，找 IP 變動後的同一台電腦 (比對 MAC / 電腦名稱)
  pcx doctor <名稱>                    完整診斷：網路 + (連得上時) PC2 的 sshd 服務、防火牆規則、封鎖規則、金鑰 (唯讀)
  pcx repair <名稱>                    修復 PC2 上可安全修復的項目 (開機自動啟動、防火牆規則等，先列出並確認)；連不上時請到 PC2 執行 REPAIR.cmd
  pcx version                          版號 (git 提交編號) 與已安裝的 pcx 是否和專案資料夾一致 (git pull 後忘了 pcx install 會提示)
  pcx clean                            一鍵清理：取消註冊「遠端存取已不存在」的電腦 (離線的預設保留，加 -IncludeOffline 才一併清)
  pcx teardown <名稱>                  一鍵移除 PC2 上的遠端存取 (金鑰、防火牆、SSH 設定都還原)，並取消註冊
  pcx uninstall -All -Yes              一鍵全部移除：所有 PC2 的遠端存取 + PC1 上的 pcx 與金鑰
  pcx agents                           在目前資料夾的 AGENTS.md 加入給 AI 的使用說明
  pcx mcp add <名稱> <代號> "<遠端指令>" 登記一個可在遠端啟動的 stdio MCP (要由你在終端機親自確認)
  pcx mcp scan <名稱>                  唯讀掃描 PC2 上 Claude/Cursor/VS Code/Codex 等的 MCP 設定，勾選後登記
  pcx mcp list|remove|test|config ...  查看/刪除登記、測試握手並列出工具、印出 MCP 用戶端設定
  pcx mcp run <名稱> <代號>            給 MCP 用戶端呼叫：經 SSH 啟動已登記的 MCP，原樣轉接 stdin/stdout

  add 的選項:    -Port 22  -Key <已有的私鑰，例如雲端 VM 的 .pem>  -Jump <user@跳板機 或 已註冊的名稱>  -Force (同一台已用別的名稱註冊時仍要新增)
                 -HostKey SHA256:... (先比對主機金鑰指紋再連線；公網/雲端主機建議使用，指紋從雲端主控台取得)
  invite 的選項: -AllowFrom <LocalSubnet | 192.168.1.0/24 | 100.64.0.0/10 | Any>  -DisablePassword (安裝時就關閉密碼登入，建議改用 pcx harden)
                 -UpgradeServer (Ubuntu：順便升級 openssh-server)  -PasswordlessSudo (Ubuntu：授權免密碼 sudo，等同 root，請謹慎)  -Out <名稱>
                 Windows 預設內附 OpenSSH Server 安裝檔讓 PC2 離線安裝 (PC1 會從 GitHub 下載)；-Arch arm64 (ARM 版 PC2)  -NoBundle (PC2 能上網時不內附)  -SkipInstall (PC2 已裝好 OpenSSH，只設定金鑰與防火牆)
  執行的選項:    -RunTimeout 120 (遠端指令總逾時秒數)  -Timeout 60 (連線逾時)  -Encoding utf-8 (遠端輸出亂碼時改 950)
  teardown / uninstall 的選項: -UninstallServer  -Yes (不詢問)；uninstall 另有 -All  -Force (遠端失敗也繼續清本機)

  遇到 pcx 無法自行解決的狀況，會印出 [errorRequest:代碼] 區塊，說明問題與需要使用者做什麼。
#>
param(
    [Parameter(Position = 0)][string]$Cmd,
    [Parameter(Position = 1)][string]$A,
    [Parameter(Position = 2)][string]$B,
    [Parameter(Position = 3)][string]$C,
    [Parameter(Position = 4)][string]$D,
    [ValidateRange(1, 65535)][int]$Port = 22,
    [string]$Key,
    [string]$Jump,
    [string]$HostKey,
    [string]$AllowFrom = 'LocalSubnet',
    [switch]$DisablePassword,
    [switch]$UpgradeServer,
    [switch]$PasswordlessSudo,
    [switch]$SingleFile,
    [switch]$NoBundle,
    [switch]$SkipInstall,
    [ValidateSet('x64', 'arm64')][string]$Arch = 'x64',
    [string]$File,
    [string]$Out,
    [int]$Timeout = 60,
    [int]$RunTimeout = 120,
    [string]$Encoding = 'utf-8',
    [switch]$UninstallServer,
    [switch]$All,
    [switch]$IncludeOffline,
    [switch]$Yes,
    [switch]$Force,
    [switch]$Json,
    [switch]$Scan
)
$ErrorActionPreference = 'Stop'
# 視窗精靈 (pcx gui) 以子行程呼叫 pcx 並用 UTF-8 讀取輸出；沒有主控台視窗時預設字碼頁不可靠，所以由它設定這個環境變數
if ($env:PCX_UTF8_OUT) { try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { } }

$PcxDir     = Join-Path $HOME '.pcx'
$HostsFile  = Join-Path $PcxDir 'hosts.json'
$SshDir     = Join-Path $HOME '.ssh'
$SshConfig  = Join-Path $SshDir 'config'
$DefaultKey = Join-Path $SshDir 'id_ed25519_pcx'
$Verbs      = 'install', 'add', 'run', 'put', 'get', 'harden', 'list', 'status', 'clean', 'remove', 'forget', 'teardown', 'uninstall', 'invite', 'agents', 'help', 'guide', 'wizard', 'gui', 'mcp', 'doctor', 'repair', 'version'

# ---------------------------------------------------------------------------
# errorRequest：pcx 無法自行解決時，輸出固定格式的區塊，請使用者(或 AI 轉告使用者)處理
# ---------------------------------------------------------------------------
# pcx mcp run 的 stdout 是 MCP 的 JSON-RPC 通道，任何訊息都不能寫進去；這時 $script:ErrToStderr 為 $true，改寫到 stderr
$script:ErrToStderr = $false
function Write-ErrorRequest([string]$code, [string]$problem, [string]$need) {
    $lines = "[errorRequest:$code]", "  問題: $problem", "  需要: $need", '  (AI 請停止目前流程，把以上內容原樣轉告使用者，待使用者處理並回覆後再繼續。)'
    if ($script:ErrToStderr) { foreach ($l in $lines) { [Console]::Error.WriteLine($l) } }
    else { foreach ($l in $lines) { Write-Host $l } }
}

# 依 ssh/scp 的錯誤訊息判斷原因並輸出 errorRequest；有輸出則回傳 $true
function Write-SshErrorRequest([string]$text, [string]$name) {
    $h = if ($name) { $name } else { '目標電腦' }
    if ($text -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed') {
        Write-ErrorRequest 'HOSTKEY_CHANGED' "$h 的主機金鑰與先前記錄的不同 (可能是重灌/換機，也可能是被冒充)。" "請確認 $h 是否真的重灌或更換過。確認無誤後，執行 ssh-keygen -R <該電腦的 IP> 再重試；若不確定，請不要繼續連線。"
    } elseif ($text -match 'Load key .*(Permission denied|No such file|invalid format|error in libcrypto)|UNPROTECTED PRIVATE KEY|Bad permissions') {
        Write-ErrorRequest 'KEY_UNREADABLE' '讀不到或不能使用私鑰檔 (檔案不存在、權限不對，或目前執行身分(例如 Codex 沙盒)看不到你的使用者資料夾)。' '請用你自己的帳號在一般終端機執行 pcx；若是在 AI 工具裡，請放寬沙盒或核准該指令以你的身分執行。私鑰預設在 ~/.ssh/id_ed25519_pcx。'
    } elseif ($text -match 'connect to host .* port \d+: (Permission denied|Operation not permitted)|Unknown error|WSAStartup') {
        Write-ErrorRequest 'NETWORK_BLOCKED' '本機阻擋了這次網路連線 (常見於 AI 工具的沙盒，或防火牆/防毒軟體)。' '請放寬 AI 工具的沙盒網路限制，或在防火牆/防毒設定中允許 ssh.exe 對外連線。'
    } elseif ($text -match 'Could not resolve hostname') {
        Write-ErrorRequest 'DNS_FAILED' "解析不到 $h 的主機名稱。" '請確認主機名稱拼字，或改用 IP；VPN 或區網名稱解析(如 .local)可能尚未啟用。'
    } elseif ($text -match 'Permission denied') {
        Write-ErrorRequest 'AUTH_REJECTED' "$h 拒絕了這把金鑰。" "請依序確認: (1) 已在 PC2 執行『這台 PC1 產生』的安裝資料夾；(2) 登入的使用者名稱正確，Windows 版金鑰只授權給 PC2 的管理員帳號；(3) 若安裝時加了 -DisablePassword，金鑰必須正確才能登入；(4) 雲端主機請確認 -Key 是建立主機時下載的私鑰，帳號是映像檔的預設帳號 (常見為 ubuntu、ec2-user、admin、debian)。無法確定時請到 PC2 本機檢查 SSH 設定。"
    } elseif ($text -match 'refused') {
        Write-ErrorRequest 'SSH_NOT_RUNNING' "$h 在線，但 SSH 服務沒有執行或 22 埠不對。" '請在 PC2 重新執行安裝 (INSTALL.cmd / install.sh)，或確認 sshd 服務已啟動；非 22 埠請用 -Port 重新註冊。'
    } elseif ($text -match 'timed out|No route|unreachable|Network is|banner exchange|Connection closed|Connection reset') {
        Write-ErrorRequest 'UNREACHABLE' "連不到 $h (逾時或路徑不通)。" '請確認 PC2 已開機且沒有睡眠、IP 沒有變動、兩台在同一網路 (注意訪客 Wi-Fi 的裝置隔離、不同 VLAN)；若走 VPN/雲端，確認防火牆與安全群組允許你的來源。'
    } else { return $false }
    return $true
}

# 依遠端指令的輸出判斷是否因權限不足失敗；有輸出則回傳 $true
function Write-PrivilegeErrorRequest([string]$text, [string]$name, $info) {
    # PowerShell 執行原則擋下 profile.ps1 (或 .ps1 腳本) 時，錯誤 ID 是單獨的 "UnauthorizedAccess"，
    # 與管理員權限無關；這行若留著，每個非 0 的結束碼都會被誤判成 ADMIN_REQUIRED。
    $text = $text -replace '(?m)FullyQualifiedErrorId\s*:\s*UnauthorizedAccess\s*$', ''
    if ($text -match 'sudo: a password is required|sudo: no tty present|sudo: a terminal is required') {
        Write-ErrorRequest 'SUDO_PASSWORD_REQUIRED' "$name 上的 sudo 需要輸入密碼，pcx 是非互動式，無法代為輸入。" "請選擇其一: (1) 在 $name 設定免密碼 sudo (重新產生安裝資料夾時加 -PasswordlessSudo，注意等同給予 root 權限)；(2) 由你在 $name 本機自行執行該指令；(3) 改用不需要 root 的做法。我不會也不應該取得你的密碼。"
    } elseif ($text -match 'Access is denied|requested operation requires elevation|拒絕存取|需要提升|UnauthorizedAccess') {
        Write-ErrorRequest 'ADMIN_REQUIRED' "$name 上的這項操作需要管理員權限，目前登入的帳號沒有。SSH 連線無法跳出 UAC 提示。" '請改用 PC2 上的「管理員帳號」重新註冊 (pcx add <名稱> <管理員帳號>@<IP>)；一般使用者帳號無法透過 SSH 提升權限。'
    } else { return $false }
    return $true
}

# ---------------------------------------------------------------------------
function Get-Hosts {
    if (Test-Path $HostsFile) { return Get-Content $HostsFile -Raw | ConvertFrom-Json -AsHashtable }
    return @{}
}
function Save-Hosts($h) {
    New-Item -ItemType Directory -Force -Path $PcxDir | Out-Null
    # 每次寫入前留一份上一版 (hosts.json.bak)，誤刪註冊時可以從這裡找回
    if (Test-Path $HostsFile) { Copy-Item -LiteralPath $HostsFile -Destination "$HostsFile.bak" -Force -ErrorAction SilentlyContinue }
    # -Depth：預設只有 2 層，會把 mcp 登記 (名稱 > mcp > 代號 > 欄位) 截斷成字串
    $h | ConvertTo-Json -Depth 8 | Set-Content $HostsFile -Encoding utf8NoBOM
}
function Ensure-Key {
    if (-not (Test-Path $DefaultKey)) {
        New-Item -ItemType Directory -Force -Path $SshDir | Out-Null
        ssh-keygen -t ed25519 -N '' -C 'pcx' -f $DefaultKey -q
        if ($LASTEXITCODE -ne 0) { throw 'ssh-keygen 失敗' }
        Write-Host "已建立專用金鑰: $DefaultKey"
    }
}
function Remove-ConfigBlock($name) {
    if (-not (Test-Path $SshConfig)) { return }
    $txt = Get-Content $SshConfig -Raw
    if (-not $txt) { return }   # 空的 config (第一次 add 時) 沒有要移除的區塊
    $pat ="(?ms)^# >>> pcx $([regex]::Escape($name)) >>>.*?^# <<< pcx $([regex]::Escape($name)) <<<\r?\n?"
    Set-Content $SshConfig ([regex]::Replace($txt, $pat, '')) -Encoding utf8NoBOM -NoNewline
}
function Get-SshOpts {
    @('-o', 'BatchMode=yes', '-o', "ConnectTimeout=$Timeout", '-o', 'ServerAliveInterval=10',
      '-o', ('ServerAliveCountMax=' + [Math]::Max(1, [int]($Timeout / 10))))
}
# Windows 遠端：由 PC2 的預設 shell (PowerShell) 以 UTF-8 讀完整段 stdin，當成一個腳本區塊執行。
# 不可改用 powershell -Command -：它用系統字碼頁 (中文 Windows 為 950) 逐行解碼 UTF-8，
# 中文字的最後一個位元組會吃掉換行，把下一行併進註解或字串 (曾讓 harden 把 sshd_config 清成只剩兩行)。
function Get-WinStdinRemote {
    '$ProgressPreference = ''SilentlyContinue''; if ($PSStyle) { $PSStyle.OutputRendering = ''PlainText'' }; [Console]::InputEncoding = [Text.UTF8Encoding]::new($false); & ([scriptblock]::Create([Console]::In.ReadToEnd()))'
}
# ssh 執行檔。測試時可用環境變數 PCX_SSH_EXE 指向假的 ssh (.ps1 會以 pwsh 執行)，不連到任何電腦
function Get-SshLaunch {
    $e = $env:PCX_SSH_EXE
    if (-not $e) { return @{ Exe = 'ssh'; Pre = @() } }
    if ($e -like '*.ps1') { return @{ Exe = 'pwsh'; Pre = @('-NoProfile', '-File', $e) } }
    return @{ Exe = $e; Pre = @() }
}
function Assert-Ssh {
    if ($env:PCX_SSH_EXE) { return }
    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Write-ErrorRequest 'SSH_CLIENT_MISSING' '這台電腦找不到 ssh 指令 (OpenSSH 客戶端)。' '請安裝 OpenSSH 客戶端: 設定 > 應用程式 > 選用功能 > 新增功能 > OpenSSH 用戶端；安裝後重開終端機。'
        exit 1
    }
}
function Assert-Host($name) {
    $h = Get-Hosts
    if (-not $h.ContainsKey($name)) {
        Write-ErrorRequest 'HOST_NOT_REGISTERED' "找不到已註冊的電腦 '$name'。" "請先執行 pcx add $name <使用者>@<IP>；pcx list 可看已註冊的電腦。若你確定註冊過，可能是目前執行身分(例如 AI 沙盒)看不到 $PcxDir。"
        exit 1
    }
    return $h[$name]
}
# 給離線 PC2 用的 OpenSSH Server 安裝檔 (Microsoft 官方 Win32-OpenSSH MSI)：在 PC1 下載並驗證，快取於 ~\.pcx\cache
function Get-OpenSshMsi([string]$arch) {
    $tag = if ($arch -eq 'arm64') { 'ARM64' } else { 'Win64' }
    $cache = Join-Path $PcxDir 'cache'
    New-Item -ItemType Directory -Force -Path $cache | Out-Null
    $file = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/Win32-OpenSSH/releases/latest' -Headers @{ 'User-Agent' = 'pcx' } -TimeoutSec 30
        $asset = @($rel.assets | Where-Object { $_.name -like "OpenSSH-$tag-v*.msi" })[0]
        if (-not $asset) { throw "最新版 ($($rel.tag_name)) 沒有 OpenSSH-$tag 的 MSI" }
        $file = Join-Path $cache $asset.name
        $want = if ($asset.digest -match '^sha256:([0-9a-f]{64})$') { $Matches[1] } else { $null }
        if (-not (Test-Path $file) -or ($want -and (Get-FileHash $file -Algorithm SHA256).Hash -ne $want)) {
            Write-Host "從 GitHub 下載 OpenSSH Server 安裝檔 $($asset.name) ($([math]::Round($asset.size / 1MB, 1)) MB，版本 $($rel.tag_name)) ..."
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile "$file.part" -UseBasicParsing -TimeoutSec 300
            Move-Item "$file.part" $file -Force
            if ($want -and (Get-FileHash $file -Algorithm SHA256).Hash -ne $want) { Remove-Item $file -Force; throw '下載的檔案 SHA256 與 GitHub 公布的不符' }
        }
    } catch {
        $msg = $_.Exception.Message
        $file = Get-ChildItem $cache -Filter "OpenSSH-$tag-v*.msi" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
        if (-not $file) {
            Write-ErrorRequest 'OPENSSH_MSI_DOWNLOAD_FAILED' "無法下載給離線 PC2 用的 OpenSSH Server 安裝檔: $msg" "請確認 PC1 能連 github.com 後重試；或手動從 https://github.com/PowerShell/Win32-OpenSSH/releases 下載 OpenSSH-$tag-v*.msi 放到 $cache 再重跑；PC2 能上網 (或已裝好 OpenSSH Server) 時可加 -NoBundle 略過。"
            exit 1
        }
        Write-Warning "無法連線 GitHub ($msg)，改用快取的 $(Split-Path $file -Leaf)。"
    }
    # 必須是 Microsoft 簽章的檔案
    $sig = Get-AuthenticodeSignature -LiteralPath $file
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        Write-ErrorRequest 'OPENSSH_MSI_UNTRUSTED' "$file 的數位簽章不是有效的 Microsoft 簽章 ($($sig.Status))。" "請刪除這個檔案後重新執行 pcx invite windows，讓 pcx 重新下載。"
        exit 1
    }
    return [pscustomobject]@{ Path = $file; Name = (Split-Path $file -Leaf); Sha256 = (Get-FileHash $file -Algorithm SHA256).Hash }
}

function ConvertTo-B64([string]$path, [switch]$Lf) {
    $t = Get-Content -LiteralPath $path -Raw
    if ($Lf) { $t = $t -replace "`r`n", "`n" }
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($t))
}
function Get-OutEncoding {
    [Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
    try { if ($Encoding -match '^\d+$') { [Text.Encoding]::GetEncoding([int]$Encoding) } else { [Text.Encoding]::GetEncoding($Encoding) } }
    catch { [Text.Encoding]::UTF8 }
}
# 執行 ssh/scp：有總逾時、stdin 一律關閉 (遠端若在等輸入會直接得到 EOF，不會卡住)
function Invoke-Capture {
    param([string[]]$CmdArgs, [string]$StdIn, [int]$TimeoutSec = $RunTimeout, [string]$Exe = 'ssh')
    if ($Exe -eq 'ssh') { $l = Get-SshLaunch; $Exe = $l.Exe; $CmdArgs = @($l.Pre) + @($CmdArgs) }
    $psi = [Diagnostics.ProcessStartInfo]::new($Exe)
    foreach ($x in $CmdArgs) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $enc = Get-OutEncoding
    $psi.StandardOutputEncoding = $enc; $psi.StandardErrorEncoding = $enc
    $psi.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    $p = [Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    try { if ($StdIn) { $p.StandardInput.Write($StdIn) }; $p.StandardInput.Close() } catch { }
    $done = $p.WaitForExit($TimeoutSec * 1000)
    if (-not $done) { try { $p.Kill($true) } catch { } }
    [void]$ot.Wait(3000); [void]$et.Wait(3000)
    [pscustomobject]@{
        Code     = $(if ($done) { $p.ExitCode } else { 124 })
        Out      = $(if ($ot.IsCompleted) { $ot.Result } else { '' })
        Err      = $(if ($et.IsCompleted) { $et.Result } else { '' })
        TimedOut = (-not $done)
    }
}
# 不帶金鑰連線，回傳伺服器在 "Permission denied (...)" 裡列出的可用認證方式 (例如 publickey,password)；讀不到則回傳 $null
function Get-OfferedAuth([string]$name) {
    $a = @('-o', 'BatchMode=yes', '-o', "ConnectTimeout=$Timeout", '-o', 'PubkeyAuthentication=no', '-o', 'GSSAPIAuthentication=no', '-T', $name, 'exit')
    $r = Invoke-Capture -CmdArgs $a -TimeoutSec ($Timeout + 15)
    if (($r.Out + $r.Err) -match 'Permission denied \(([^)]*)\)') { return $Matches[1] }
    return $null
}
# 印出結果，並在失敗時輸出對應的 errorRequest；回傳結束碼
function Show-Result($r, $name, $info) {
    $text = ($r.Out + $r.Err)
    if ($r.Out) { [Console]::Out.Write($r.Out); if (-not $r.Out.EndsWith("`n")) { [Console]::Out.WriteLine() } }
    if ($r.Err) { [Console]::Out.Write($r.Err); if (-not $r.Err.EndsWith("`n")) { [Console]::Out.WriteLine() } }
    if ($text.Contains([string][char]0xFFFD) -and $Encoding -eq 'utf-8') {
        Write-Host '[hint:ENCODING] 輸出疑似亂碼 (遠端不是 UTF-8)。可加 -Encoding 950 重試。'
    }
    if ($r.TimedOut) {
        Write-ErrorRequest 'RUN_TIMEOUT' "$name 上的指令超過 $RunTimeout 秒仍未結束，已中止。可能在等待輸入 (sudo 密碼、確認提示)，或工作本身太久。" '請改用不需要互動的指令寫法 (例如 apt 加 -y、sudo 加 -n)，或用 -RunTimeout 調高逾時秒數。'
    } elseif ($r.Code -eq 255) {
        [void](Write-SshErrorRequest $text $name)
    } elseif ($r.Code -ne 0) {
        [void](Write-PrivilegeErrorRequest $text $name $info)
    }
    [Console]::Out.WriteLine("[exit code: $($r.Code)]")
    return [int]$r.Code
}
# 把「移除腳本」從 PC1 送到 PC2，以排程/背景方式延遲執行 (因為移除會關掉正在使用的 SSH 連線)
function Invoke-Teardown($name) {
    $info = Assert-Host $name
    $o = Get-SshOpts
    if ($info.os -eq 'linux') {
        $b64 = ConvertTo-B64 (Join-Path $PSScriptRoot 'remove-remote.sh') -Lf
        $flags = if ($UninstallServer) { ' --uninstall-server' } else { '' }
        $tpl = @'
f="$(mktemp)"
echo '@@B64@@' | base64 -d > "$f"
setsid -f bash "$f" --delayed@@FLAGS@@ >/dev/null 2>&1 </dev/null
echo "已排程移除，約 3 秒後 PC2 的 SSH 會關閉。"
'@
        $remote = 'bash -s'
    } else {
        $b64 = ConvertTo-B64 (Join-Path $PSScriptRoot 'remove-remote.ps1')
        $flags = if ($UninstallServer) { ' -UninstallServer' } else { '' }
        $tpl = @'
$f = Join-Path $env:ProgramData 'pcx-remove.ps1'
[IO.File]::WriteAllText($f, [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('@@B64@@')), (New-Object Text.UTF8Encoding $true))
$act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "' + $f + '" -Delayed@@FLAGS@@')
Register-ScheduledTask -TaskName 'pcx-remove' -Action $act -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask -TaskName 'pcx-remove'
Write-Host '已排程移除，約 3 秒後 PC2 的 SSH 會關閉。'
'@
        $remote = Get-WinStdinRemote
    }
    $launcher =($tpl -replace "`r`n", "`n").Replace('@@B64@@', $b64).Replace('@@FLAGS@@', $flags)
    $r = Invoke-Capture -CmdArgs (@($o) + @('-T', $name, $remote)) -StdIn $launcher -TimeoutSec 60
    Write-Host ($r.Out + $r.Err).Trim()
    if ($r.Code -ne 0) {
        $text = $r.Out + $r.Err
        if (-not (Write-SshErrorRequest $text $name) -and -not (Write-PrivilegeErrorRequest $text $name $info)) {
            Write-ErrorRequest 'TEARDOWN_FAILED' "$name 的遠端移除沒有成功 (離線、或遠端帳號沒有管理員/sudo 權限)。" "請讓 $name 連得上後重試；或到 $name 本機執行安裝資料夾裡的 REMOVE.cmd / remove.sh。"
        }
        return $false
    }
    return $true
}
$StateLabel = @{
    'online'       = '在線'
    'key-rejected' = '在線，但金鑰被拒 (遠端存取多半已被移除)'
    'ssh-off'      = '主機在線，但 SSH 未開 (遠端存取多半已被移除)'
    'offline'      = '離線 / 連不上 (可能關機或換了網路)'
    'error'        = '其他錯誤'
}
# 同時檢測多台 (平行)，回傳 Name / State / Ms / Detail
function Test-Hosts([string[]]$names, [int]$timeout) {
    $l = Get-SshLaunch
    $names | ForEach-Object -ThrottleLimit 8 -Parallel {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $launch = $using:l
        $exe = $launch.Exe; $pre = @($launch.Pre)
        $o = (& $exe @pre -o BatchMode=yes -o ConnectTimeout=$using:timeout $_ 'echo pcx-ok' 2>&1 | ForEach-Object { $_.ToString() }) -join ' '
        $code = $LASTEXITCODE
        $sw.Stop()
        $state = if ($code -eq 0 -and $o -match 'pcx-ok') { 'online' }
                 elseif ($o -match 'Permission denied')    { 'key-rejected' }
                 elseif ($o -match 'refused')              { 'ssh-off' }
                 elseif ($o -match 'timed out|No route|Could not resolve|unreachable|Network is|banner exchange|Connection closed') { 'offline' }
                 else { 'error' }
        [pscustomobject]@{ Name = $_; State = $state; Ms = $sw.ElapsedMilliseconds; Detail = $o }
    } | Sort-Object Name
}
# 從 known_hosts 清掉該電腦 (須在移除 ssh config 區塊之前呼叫)
function Forget-KnownHost($name) {
    $hn = & ssh -G $name 2>$null | Where-Object { $_ -match '^hostname ' } | Select-Object -First 1
    if ($hn) { ssh-keygen -R ($hn -replace '^hostname ', '') *> $null }
}
# 讀 ~/.ssh/config 裡 pcx 的區塊，回傳 名稱 -> 連線目標 @{ host; user; port; jump }
function Get-HostTargets {
    $map = @{}
    if (-not (Test-Path $SshConfig)) { return $map }
    $txt = Get-Content $SshConfig -Raw
    if (-not $txt) { return $map }
    foreach ($m in [regex]::Matches($txt, '(?ms)^# >>> pcx (\S+) >>>\r?\n(.*?)^# <<< pcx \1 <<<')) {
        $t = @{ host = ''; user = ''; port = '22'; jump = ''; key = '' }
        foreach ($line in ($m.Groups[2].Value -split '\r?\n')) {
            if     ($line -match '^\s*HostName\s+(\S+)')  { $t.host = $Matches[1].ToLower() }
            elseif ($line -match '^\s*IdentityFile\s+"?([^"]+)"?\s*$') { $t.key = $Matches[1] }
            elseif ($line -match '^\s*User\s+(\S+)')      { $t.user = $Matches[1] }
            elseif ($line -match '^\s*Port\s+(\d+)')      { $t.port = $Matches[1] }
            elseif ($line -match '^\s*ProxyJump\s+(\S+)') { $t.jump = $Matches[1].ToLower() }
        }
        $map[$m.Groups[1].Value] = $t
    }
    return $map
}
function New-HostTarget([string]$hostName, [string]$user, [string]$port, [string]$jump) {
    @{ host = "$hostName".ToLower(); user = "$user"; port = $(if ($port) { "$port" } else { '22' }); jump = "$jump".ToLower() }
}
function Format-Target($t) {
    $s = if ($t.user) { "$($t.user)@$($t.host)" } else { $t.host }
    if ($t.port -ne '22') { $s += ":$($t.port)" }
    if ($t.jump) { $s += " (經 $($t.jump))" }
    return $s
}
# 找出指向同一台主機 (位址 + 埠 + 跳板機相同) 的其他已註冊名稱；-SameUser 時帳號也要相同
# 只比對註冊時填的位址，同一台用 IP 與電腦名稱分別註冊時偵測不到
function Find-SameHost($t, [string]$except, [switch]$SameUser) {
    if (-not $t -or -not $t.host) { return @() }
    $all = Get-HostTargets; $reg = Get-Hosts
    @($all.Keys | Where-Object { $_ -ne $except -and $reg.ContainsKey($_) } | Where-Object {
        $o = $all[$_]
        $o.host -eq $t.host -and $o.port -eq $t.port -and $o.jump -eq $t.jump -and (-not $SameUser -or $o.user -eq $t.user)
    } | Sort-Object)
}
# 確認提示：只有明確回答 y 才算同意。stdin 為空或已到 EOF 時 Read-Host 不回傳任何值，一律當成「否」
function Confirm-Yes([string]$prompt) {
    $v = Read-Host $prompt
    return ("$v" -match '^[yY]')
}
# ---------------------------------------------------------------------------
# 移除註冊前的提示與復原：forget / clean / teardown 會先印出「會刪掉什麼」，刪掉後印出一行復原指令，
# 並把被刪的紀錄附加到 ~\.pcx\removed.jsonl (誤刪時可查回 IP、帳號與 MCP 登記)。
# MCP 登記不會自動恢復：依規則必須由使用者本人重新 pcx mcp add。
# ---------------------------------------------------------------------------
function Get-RestoreLines([string]$name, $t, $info) {
    if ((-not $t -or -not $t.host) -and $info -and $info.addr) { $t = New-HostTarget $info.addr $info.user $info.port '' }
    $lines = @()
    if ($t -and $t.host) {
        $cmd = "pcx add $name $(if ($t.user) { "$($t.user)@$($t.host)" } else { $t.host })"
        if ($t.port -and "$($t.port)" -ne '22') { $cmd += " -Port $($t.port)" }
        if ($t.jump) { $cmd += " -Jump $($t.jump)" }
        if ($t.key -and (($t.key -replace '\\', '/') -ne ($DefaultKey -replace '\\', '/'))) { $cmd += " -Key `"$($t.key)`"" }
        $lines += $cmd
    }
    if ($info -and $info['mcp']) {
        foreach ($k in ($info['mcp'].Keys | Sort-Object)) { $lines += "pcx mcp add $name $k '$(([string]$info['mcp'][$k]['command']) -replace "'", "''")'" }
    }
    return $lines
}
# 印出「將移除」的內容 (含 MCP 登記)
function Show-RemovalPreview([string[]]$names) {
    $h = Get-Hosts; $tg = Get-HostTargets
    foreach ($n in $names) {
        $t = $tg[$n]; $info = $h[$n]
        $tgt = if ($t -and $t.host) { Format-Target $t } elseif ($info -and $info.addr) { $info.addr } else { '(連線目標不明)' }
        $mcp = if ($info -and $info['mcp'] -and $info['mcp'].Count) { "，MCP 登記: $(@($info['mcp'].Keys | Sort-Object) -join ', ')" } else { '' }
        Write-Host "  - $n ($tgt$mcp)"
    }
}
# 移除前呼叫：記錄到 removed.jsonl，回傳每台的復原指令
function Save-RemovedRecord([string[]]$names, [string]$reason) {
    $h = Get-Hosts; $tg = Get-HostTargets
    $out = [ordered]@{}
    foreach ($n in $names) {
        $lines = @(Get-RestoreLines $n $tg[$n] $h[$n])
        $out[$n] = $lines
        $rec = [ordered]@{ time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); reason = $reason; name = $n; target = $tg[$n]; info = $h[$n]; restore = $lines }
        try {
            New-Item -ItemType Directory -Force -Path $PcxDir | Out-Null
            Add-Content -LiteralPath (Join-Path $PcxDir 'removed.jsonl') -Value ($rec | ConvertTo-Json -Depth 8 -Compress) -Encoding utf8NoBOM
        } catch { }
    }
    return $out
}
function Write-RestoreHint($restore) {
    foreach ($n in $restore.Keys) {
        $lines = @($restore[$n])
        if (-not $lines.Count) { continue }
        Write-Host "若是誤刪 $n，用這一行復原 (金鑰仍在 PC2 上時不需要密碼): $($lines[0])" -ForegroundColor Cyan
        if ($lines.Count -gt 1) {
            Write-Host "  $n 的 MCP 登記也一併刪除了；需要時請由你本人在終端機重新登記:" -ForegroundColor Cyan
            foreach ($l in $lines[1..($lines.Count - 1)]) { Write-Host "    $l" -ForegroundColor Cyan }
        }
    }
    if ($restore.Count) { Write-Host "(所有移除紀錄: $(Join-Path $PcxDir 'removed.jsonl')；上一版註冊檔: $HostsFile.bak)" -ForegroundColor DarkGray }
}

# ---------------------------------------------------------------------------
# 連線診斷 (只在 PC1 上做，不需要登入 PC2)：ping、ARP、TCP 連接埠、電腦名稱與 MAC 位址比對
# ---------------------------------------------------------------------------
function Test-TcpPort([string]$addr, [int]$port, [int]$ms = 3000) {
    # Windows 收到 RST 會重試約 1~2 秒才回報拒絕，所以逾時不能設太短，否則「拒絕」會被誤判成「逾時」
    $c = [Net.Sockets.TcpClient]::new()
    try {
        if (-not $c.ConnectAsync($addr, $port).Wait($ms)) { return 'timeout' }
        return 'open'
    } catch {
        $e = $_.Exception
        while ($e -and $e -isnot [Net.Sockets.SocketException]) { $e = $e.InnerException }
        $code = if ($e) { [string]$e.SocketErrorCode } else { '' }
        if ($code -eq 'ConnectionRefused') { return 'refused' }
        if ($code -in 'HostUnreachable', 'NetworkUnreachable', 'HostDown') { return 'unreachable' }
        if ($code -eq 'TimedOut') { return 'timeout' }
        return 'error'
    } finally { $c.Dispose() }
}
function Resolve-PcxAddr([string]$h, [int]$ms = 2000) {
    $ip = $null
    if ([Net.IPAddress]::TryParse($h, [ref]$ip)) { return @($ip.ToString()) }
    try {
        $t = [Net.Dns]::GetHostAddressesAsync($h)
        if ($t.Wait($ms)) { return @($t.Result | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.ToString() }) }
    } catch { }
    return @()
}
# 私有 / 本機位址 (區網、VPN、CGNAT 100.64/10、loopback、link-local)；其餘視為公網 (例如雲端主機)
function Test-PrivateAddr([string]$ip) {
    $a = $null
    if (-not [Net.IPAddress]::TryParse($ip, [ref]$a)) { return $false }
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    if ($a.AddressFamily -eq 'InterNetworkV6') { return ([Net.IPAddress]::IsLoopback($a) -or $a.IsIPv6LinkLocal -or $a.IsIPv6UniqueLocal) }
    $b = $a.GetAddressBytes()
    return ($b[0] -eq 10 -or $b[0] -eq 127 -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168) -or
            ($b[0] -eq 169 -and $b[1] -eq 254) -or ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127))
}
# 讀取主機公開的主機金鑰 (ssh-keyscan)；測試時可用 PCX_KEYSCAN_FILE 指向假的輸出，不連到任何電腦
function Get-HostKeyScan([string]$hostName, [int]$port) {
    $out = if ($env:PCX_KEYSCAN_FILE) { Get-Content -LiteralPath $env:PCX_KEYSCAN_FILE } else { & ssh-keyscan -T 10 -p $port -t ed25519,ecdsa,rsa $hostName 2>$null }
    @($out | Where-Object { $_ -and $_ -notmatch '^\s*#' -and @($_ -split '\s+').Count -ge 3 })
}
# known_hosts 格式的一行 (主機 類型 金鑰) → SHA256 指紋；讀不到回傳 $null
function Get-KeyFingerprint([string]$line) {
    $p = @($line -split '\s+')
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('pcx-hk-' + [guid]::NewGuid().ToString('N') + '.pub')
    try {
        [IO.File]::WriteAllText($tmp, "$($p[1]) $($p[2])`n")
        $o = (& ssh-keygen -l -E sha256 -f $tmp 2>$null) -join ' '
        if ($o -match '(SHA256:[A-Za-z0-9+/]+)') { return $Matches[1] }
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    return $null
}
# 區網鄰居表 (ARP) 裡這個 IP 的 MAC；沒有或已失效回傳 $null
function Get-PcxNeighbor([string]$ip) {
    if ($env:PCX_NO_ARP -or -not (Get-Command Get-NetNeighbor -ErrorAction SilentlyContinue)) { return $null }
    $n = Get-NetNeighbor -IPAddress $ip -ErrorAction SilentlyContinue |
        Where-Object { $_.LinkLayerAddress -and $_.LinkLayerAddress -notmatch '^(00-)+00$' -and [string]$_.State -notin 'Unreachable', 'Incomplete' } | Select-Object -First 1
    if ($n) { return [pscustomobject]@{ Mac = ([string]$n.LinkLayerAddress).ToUpper(); State = [string]$n.State } }
    return $null
}
function Find-IpByMac([string]$mac) {
    if (-not $mac -or $env:PCX_NO_ARP -or -not (Get-Command Get-NetNeighbor -ErrorAction SilentlyContinue)) { return @() }
    @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { ([string]$_.LinkLayerAddress).ToUpper() -eq $mac.ToUpper() -and [string]$_.State -notin 'Unreachable', 'Incomplete' } | ForEach-Object { $_.IPAddress } | Select-Object -Unique)
}
function Test-PcxPing([string]$ip) {
    if ($env:PCX_NO_PING) { return $false }
    try { return [bool](Test-Connection -TargetName $ip -Count 1 -TimeoutSeconds 1 -Quiet -ErrorAction SilentlyContinue) } catch { return $false }
}
# 診斷一台連不上 (或 SSH 失敗) 的電腦，回傳要印出的提示行 (每行以 [diag:代碼] 開頭)
function Get-NetDiag([string]$name, [string]$state, [string]$detail) {
    $t = (Get-HostTargets)[$name]; $info = (Get-Hosts)[$name]
    if ((-not $t -or -not $t.host) -and $info -and $info.addr) { $t = New-HostTarget $info.addr $info.user $info.port '' }
    if (-not $t -or -not $t.host) { return @("[diag:NO_TARGET] ~/.ssh/config 裡找不到 $name 的連線設定 (pcx 區塊不見了)。請用 pcx add $name <帳號>@<IP> 重新註冊 (MCP 登記會保留)。") }
    if ($t.jump) { return @("[diag:VIA_JUMP] $name 經跳板機 $($t.jump) 連線，PC1 無法直接檢測；請先確認跳板機在線，再到跳板機上檢查 $($t.host):$($t.port)。") }
    $port = [int]$t.port
    $lines = @()
    # Linux (含雲端主機) 沒有 REPAIR.cmd，改提示 systemctl / 雲端主控台
    $linux = $info -and $info.os -eq 'linux'
    if ($detail -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed') {
        $spec = if ($port -ne 22) { "'[$($t.host)]:$port'" } else { $t.host }
        return @("[diag:HOSTKEY_CHANGED] $name 的主機金鑰和先前記錄的不同 (重裝 OpenSSH、重灌、雲端主機重建，或連到了另一台/冒充的電腦)。確認是同一台後 (雲端主機請和主控台顯示的指紋比對)，在 PC1 執行 ssh-keygen -R $spec 再 pcx status $name。")
    }
    $ips = @(Resolve-PcxAddr $t.host)
    if (-not $ips.Count) { return @("[diag:DNS] 解析不到 $($t.host)。請改用 IP 註冊 (pcx add $name <帳號>@<IP>)。") }
    $ip = $ips[0]
    $public = -not (Test-PrivateAddr $ip)
    $tcp = Test-TcpPort $ip $port
    if ($tcp -eq 'open') {
        if ($state -eq 'key-rejected') {
            $lines += if ($linux) {
                "[diag:KEY_REJECTED] $ip`:$port 有 sshd 回應，但拒絕了 PC1 的金鑰：主機上 ~/.ssh/authorized_keys 沒有這把金鑰 (雲端主機重建或換了金鑰對、金鑰被移除)，或註冊的帳號不對 ($($t.user)；雲端映像檔的預設帳號常見為 ubuntu、ec2-user、admin、debian)。請用正確的私鑰與帳號重新註冊: pcx add $name <帳號>@$($t.host) -Key <私鑰>。"
            } else {
                "[diag:KEY_REJECTED] $ip`:$port 有 sshd 回應，但拒絕了 PC1 的金鑰：PC2 上的 pcx 金鑰被移除 (例如重裝 OpenSSH 後還沒執行 INSTALL.cmd)，或註冊的帳號不對 ($($t.user))。請在 PC2 執行安裝資料夾裡的 INSTALL.cmd (或 REPAIR.cmd 檢查)。"
            }
        } elseif ($state -ne 'online') {
            $lines += if ($linux) {
                "[diag:SSH_HANDSHAKE] $ip`:$port 連得上，但 SSH 交握失敗 (那個埠可能不是 sshd，或 sshd 異常；fail2ban 等封鎖工具也可能在交握時斷線)。請在主機上執行 sudo systemctl status ssh (或 sshd) 檢查。"
            } else {
                "[diag:SSH_HANDSHAKE] $ip`:$port 連得上，但 SSH 交握失敗 (那個埠可能不是 sshd，或 sshd 異常)。請在 PC2 執行 REPAIR.cmd 診斷。"
            }
        }
        return $lines
    }
    if ($tcp -eq 'refused') {
        if ($linux) { return @("[diag:PORT_CLOSED] $ip 在線，但 $port 埠沒有程式在等待連線：sshd 沒有執行，或註冊的埠號不對。請在主機上執行 sudo systemctl status ssh (或 sshd)；雲端主機連不進去時，可用雲端業者網頁主控台的序列主控台/瀏覽器 SSH 登入檢查。") }
        return @("[diag:PORT_CLOSED] $ip 在線，但 $port 埠沒有程式在等待連線：sshd 服務停止、服務登記不見了 (例如執行過 sc.exe delete sshd) 或啟動失敗。請在 PC2 執行 REPAIR.cmd，選 1 自動修復 (服務登記遺失會自動補回)。")
    }
    # 逾時 / 不通：分辨「主機在線但埠被擋」與「主機不見了」
    $ping = Test-PcxPing $ip
    $nb = Get-PcxNeighbor $ip
    $alive = $ping -or ($nb -and $nb.State -in 'Reachable', 'Delay', 'Probe', 'Permanent')
    $how = @(if ($ping) { 'ping 有回應' }; if ($nb -and $nb.State -ne 'Stale') { "區網 ARP 有回應 (MAC $($nb.Mac))" }) -join '、'
    if ($alive) {
        $lines += if ($linux) {
            "[diag:PORT_FILTERED] $ip 在線 ($how)，但 $port 埠沒有回應 (逾時)：多半是防火牆擋下 (主機內的 ufw/firewalld、雲端安全群組，或來源限制不包含 PC1)。請在主機上執行 sudo ufw status (或 sudo firewall-cmd --list-all) 檢查。"
        } else {
            "[diag:PORT_FILTERED] $ip 在線 ($how)，但 $port 埠沒有回應 (逾時)：多半是 PC2 的防火牆擋下。常見原因：pcx 的防火牆規則被停用、規則只套用在「私人」網路而 PC2 目前的網路被設成「公用」、規則的來源限制不包含 PC1，或有封鎖規則蓋過允許規則。請在 PC2 執行 REPAIR.cmd，它會指出是哪一項並可自動修復。"
        }
        if ($info -and $info.mac -and $nb -and $nb.Mac -ne $info.mac) {
            $lines += "[diag:IP_CHANGED] 注意: $ip 現在的 MAC ($($nb.Mac)) 和註冊時 ($($info.mac)) 不同，這個 IP 可能已經是另一台電腦。"
        }
    } else {
        $lines += "[diag:NO_RESPONSE] $ip 完全沒有回應 (ping、ARP、$port 埠都沒有)：PC2 關機/睡眠、換了網路，或 IP 變了。(Windows 預設不回應 ping，所以這裡只能當參考)"
    }
    if ($public) {
        $lines += "[diag:CLOUD_HINT] $ip 是公網位址 (例如雲端主機)：也請確認 (1) 雲端安全群組/防火牆允許 PC1 目前的公網 IP (家用或行動網路的 IP 常會變)；(2) 主機沒有被停止或重建 (重建後公網 IP 可能改變，請到雲端主控台查看)；(3) fail2ban 等工具沒有封鎖 PC1 的 IP。"
    }
    # 找可能的新 IP：電腦名稱解析、MAC 位址
    $cands = [ordered]@{}
    if ($info -and $info.computer) {
        foreach ($x in @(Resolve-PcxAddr $info.computer)) { if ($x -ne $ip) { $cands[$x] = "電腦名稱 $($info.computer)" } }
    }
    if ($info -and $info.mac) {
        foreach ($x in @(Find-IpByMac $info.mac)) { if ($x -ne $ip) { $cands[$x] = $(if ($cands[$x]) { $cands[$x] + ' 與 MAC 相同' } else { "MAC $($info.mac) 相同" }) } }
    }
    foreach ($x in $cands.Keys) {
        $lines += "[diag:IP_CHANGED] $name 可能換了 IP: $x (依$($cands[$x]))。確認後重新註冊: $(@(Get-RestoreLines $name (New-HostTarget $x $t.user $t.port '') $null)[0]) (MCP 登記會保留)"
    }
    if (-not $cands.Count -and $ip -match '^\d+\.\d+\.\d+\.\d+$' -and -not $public -and -not $Scan) {
        $lines += "[diag:SCAN_HINT] 若懷疑 IP 變了，可掃描同網段找開著 $port 埠的電腦: pcx status $name -Scan"
    }
    return $lines
}
# 掃描註冊 IP 所在的 /24 網段，找開著 SSH 埠的電腦，並用 MAC / 電腦名稱比對是不是同一台
function Invoke-SubnetScan([string]$name) {
    $t = (Get-HostTargets)[$name]; $info = (Get-Hosts)[$name]
    if ((-not $t -or -not $t.host) -and $info -and $info.addr) { $t = New-HostTarget $info.addr $info.user $info.port '' }
    $ip = if ($t -and $t.host) { @(Resolve-PcxAddr $t.host)[0] } else { $null }
    if (-not $ip -or $ip -notmatch '^(\d+\.\d+\.\d+)\.\d+$' -or $t.jump) { return @("[diag:SCAN_SKIPPED] $name 不是區網 IPv4 位址 (或經跳板機)，無法掃描。") }
    $prefix = $Matches[1]; $port = [int]$t.port
    # 公網位址 (例如雲端主機) 的同網段是別人的主機，掃描等於對陌生主機做連接埠掃描 (也可能違反雲端業者的使用條款)，一律不做
    if (-not (Test-PrivateAddr $ip)) { return @("[diag:SCAN_SKIPPED] $name 的位址 $ip 是公網位址 (例如雲端主機)，同網段是別人的主機，pcx 不會掃描。雲端主機換了 IP 請到雲端主控台查看新 IP，再 pcx add $name <帳號>@<新 IP> 重新註冊。") }
    $mine = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object IPAddress)
    Write-Host "掃描 $prefix.1-254 的 $port 埠 (約 3~5 秒) ..."
    $open = @(1..254 | ForEach-Object { "$prefix.$_" } | Where-Object { $_ -notin $mine } | ForEach-Object -ThrottleLimit 64 -Parallel {
        $c = [Net.Sockets.TcpClient]::new()
        try { if ($c.ConnectAsync($_, $using:port).Wait(800)) { $_ } } catch { } finally { $c.Dispose() }
    } | Sort-Object { [version]$_ })
    if (-not $open.Count) { return @("[diag:SCAN_NONE] $prefix.0/24 沒有任何電腦開著 $port 埠。PC2 可能關機、不在這個網段，或 sshd/防火牆有問題 (到 PC2 執行 REPAIR.cmd)。") }
    $lines = @()
    foreach ($x in $open) {
        $why = @()
        $nb = Get-PcxNeighbor $x
        if ($info -and $info.mac -and $nb -and $nb.Mac -eq $info.mac) { $why += 'MAC 相同' }
        if ($info -and $info.computer -and (@(Resolve-PcxAddr $info.computer) -contains $x)) { $why += "電腦名稱 $($info.computer)" }
        $tag = if ($x -eq $ip) { '(就是註冊的 IP)' } elseif ($why.Count) { "← 很可能就是 $name ($($why -join '、'))" } else { '' }
        $lines += "[diag:SCAN_OPEN] $x`:$port 開著 $tag"
        if ($x -ne $ip -and $why.Count) { $lines += "             確認後重新註冊: $(@(Get-RestoreLines $name (New-HostTarget $x $t.user $t.port '') $null)[0])" }
    }
    if (-not ($info -and ($info.mac -or $info.computer))) { $lines += "[diag:SCAN_NOTE] $name 註冊時沒有記下 MAC 與電腦名稱 (舊版 pcx)，無法自動比對；可用 ssh -o HostName=<IP> $name hostname 逐一確認，或重新 pcx add 後就會記下。" }
    return $lines
}

# ---------------------------------------------------------------------------
# 版本檢查：已安裝的 pcx (~\.pcx) 與專案資料夾的檔案是否一致
# 直接打 pcx (或 AI 工具) 用的是已安裝的副本；git pull 後沒有 pcx install，就會跑到舊版，
# 用舊副本 pcx invite 產生的安裝資料夾也會混入舊腳本。
# ---------------------------------------------------------------------------
$PcxFiles = 'pcx.ps1', 'pcx-gui.ps1', 'setup-remote.ps1', 'remove-remote.ps1', 'repair-remote.ps1', 'setup-remote.sh', 'remove-remote.sh', 'WIZARD.cmd', 'WIZARD-TEXT.cmd'
function Get-FullPath([string]$p) { if ($p -and (Test-Path -LiteralPath $p)) { return (Resolve-Path -LiteralPath $p).Path.TrimEnd('\', '/') } return $null }
function Get-PcxSourceDir {
    $inst = Get-FullPath $PcxDir
    $self = Get-FullPath $PSScriptRoot
    if ($self -and $self -ne $inst) { return $self }    # 直接執行專案資料夾裡的 pcx.ps1
    $here = Get-FullPath (Get-Location).Path
    if ($here -and $here -ne $inst -and (Test-Path (Join-Path $here 'pcx.ps1')) -and (Test-Path (Join-Path $here 'setup-remote.ps1'))) { return $here }
    $sf = Join-Path $PcxDir 'source.json'
    if (Test-Path $sf) {
        try { $p = (Get-Content $sf -Raw | ConvertFrom-Json).path; if ($p -and (Test-Path (Join-Path $p 'pcx.ps1'))) { return (Get-FullPath $p) } } catch { }
    }
    return $null
}
function Get-VersionDrift {
    $inst = Get-FullPath $PcxDir
    if (-not $inst -or -not (Test-Path (Join-Path $inst 'pcx.ps1'))) { return $null }
    $src = Get-PcxSourceDir
    if (-not $src -or $src -eq $inst) { return $null }
    $diff = @()
    foreach ($f in $PcxFiles) {
        $a = Join-Path $src $f; $b = Join-Path $inst $f
        if (-not (Test-Path -LiteralPath $a)) { continue }
        if (-not (Test-Path -LiteralPath $b) -or (Get-FileHash -LiteralPath $a).Hash -ne (Get-FileHash -LiteralPath $b).Hash) { $diff += $f }
    }
    if (-not $diff.Count) { return $null }
    [pscustomobject]@{
        Source    = $src
        Installed = $inst
        Files     = $diff
        Running   = $(if ((Get-FullPath $PSScriptRoot) -eq $inst) { 'installed' } else { 'project' })
        SrcNewer  = ((Get-Item (Join-Path $src 'pcx.ps1')).LastWriteTime -gt (Get-Item (Join-Path $inst 'pcx.ps1')).LastWriteTime)
    }
}
# 專案資料夾的 git 狀態 (不 fetch，只看本機已知的 origin/main)
function Get-PcxGitInfo([string]$dir) {
    if (-not $dir -or -not (Test-Path (Join-Path $dir '.git')) -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
    $branch = (git -C $dir rev-parse --abbrev-ref HEAD 2>$null)
    $behind = (git -C $dir rev-list --count 'HEAD..origin/main' 2>$null)
    $commit = (git -C $dir rev-parse --short HEAD 2>$null)
    $tags = @(git -C $dir tag --points-at HEAD 2>$null | Where-Object { $_ })
    $dirty = [bool](git -C $dir status --porcelain --untracked-files=no 2>$null)
    [pscustomobject]@{ Branch = "$branch".Trim(); Behind = $(if ("$behind" -match '^\d+$') { [int]$behind } else { $null }); Commit = "$commit".Trim()
        Tag = $(if ($tags.Count) { $tags -join ', ' } else { $null }); Dirty = $dirty }
}

# 版號 (git 提交編號短碼 + tag)：pcx install 會寫入 ~\.pcx\version.json，因為安裝的副本沒有 .git。
# 讀取順序：執行中 pcx.ps1 所在資料夾是 git 專案就直接問 git → 旁邊的 version.json → 舊版安裝留下的 source.json → 「未知」
$PcxVersionFile = 'version.json'
function Get-PcxVersion([string]$dir = $PSScriptRoot) {
    $v = [ordered]@{ Commit = $null; Tag = $null; Dirty = $false; Branch = $null; From = 'unknown' }
    $vf = Join-Path $dir $PcxVersionFile
    if ($g = Get-PcxGitInfo $dir) {
        $v.Commit = $g.Commit; $v.Tag = $g.Tag; $v.Dirty = $g.Dirty; $v.Branch = $g.Branch; $v.From = 'git'
    } elseif (Test-Path -LiteralPath $vf) {
        try {
            $j = Get-Content -LiteralPath $vf -Raw | ConvertFrom-Json
            $v.Commit = $j.commit; $v.Tag = $j.tag; $v.Dirty = [bool]$j.dirty; $v.Branch = $j.branch; $v.From = 'file'
        } catch { }
    } elseif (Test-Path -LiteralPath (Join-Path $dir 'source.json')) {
        try { $j = Get-Content -LiteralPath (Join-Path $dir 'source.json') -Raw | ConvertFrom-Json; $v.Commit = $j.commit; $v.Branch = $j.branch; $v.From = 'source' } catch { }
    }
    if (-not $v.Commit) { $v.Commit = $null; $v.From = 'unknown' }
    [pscustomobject]$v
}
# 例: 03ce194 / 03ce194 (v1.2) / 03ce194 (含未提交的修改) / 未知
function Format-PcxVersion($v = (Get-PcxVersion)) {
    if (-not $v -or -not $v.Commit) { return '未知' }
    $extra = @()
    if ($v.Tag) { $extra += $v.Tag }
    if ($v.Dirty) { $extra += '含未提交的修改' }
    if ($extra.Count) { "$($v.Commit) ($($extra -join ', '))" } else { "$($v.Commit)" }
}
function Write-VersionHint([switch]$ForInvite, [switch]$Brief) {
    $d = $null
    try { $d = Get-VersionDrift } catch { return }
    if (-not $d) { return }
    if ($Brief) { Write-Host "[hint:VERSION_MISMATCH] 已安裝的 pcx 與專案資料夾 $($d.Source) 不一致 ($($d.Files -join ', '))；詳情: pcx version" -ForegroundColor Yellow; return }
    Write-Host "[hint:VERSION_MISMATCH] 已安裝的 pcx ($($d.Installed)) 和專案資料夾 ($($d.Source)) 的檔案不一致: $($d.Files -join ', ')" -ForegroundColor Yellow
    if ($d.Running -eq 'installed') { Write-Host '  目前執行的是「已安裝的副本」。' -ForegroundColor Yellow }
    else { Write-Host '  目前執行的是專案資料夾的版本；但直接打 pcx (包含 AI 工具與 MCP 用戶端) 用的是已安裝的副本。' -ForegroundColor Yellow }
    $g = Get-PcxGitInfo $d.Source
    if ($g -and $g.Branch -and $g.Branch -ne 'main') { Write-Host "  專案資料夾目前在分支 $($g.Branch)，不是 main。" -ForegroundColor Yellow }
    if ($g -and $g.Behind) { Write-Host "  專案資料夾比本機記錄的 origin/main 落後 $($g.Behind) 個提交，請先 git pull。" -ForegroundColor Yellow }
    if ($d.SrcNewer) { Write-Host "  更新已安裝的副本: cd `"$($d.Source)`"; pwsh -NoProfile -File .\pcx.ps1 install" -ForegroundColor Yellow }
    else { Write-Host '  已安裝的副本比專案資料夾新：專案資料夾可能還沒 git pull，或切在別的分支。確認後再 pcx install。' -ForegroundColor Yellow }
    if ($ForInvite -and $d.Running -eq 'installed') { Write-Host '  注意: 這次產生的安裝資料夾會使用「已安裝副本」的腳本，不是專案資料夾的。' -ForegroundColor Yellow }
}

# ---------------------------------------------------------------------------
# PC2 健康檢查 (pcx doctor / repair)：把 repair-remote.ps1 經 SSH 以 stdin 送到 PC2 執行，讀回 PCXCHK 行
# ---------------------------------------------------------------------------
function Get-RepairPayload([string]$mode) {
    $code = (Get-Content (Join-Path $PSScriptRoot 'repair-remote.ps1') -Raw) -replace '(?m)^#Requires.*\r?\n', ''
    $code = ($code -replace "`r`n", "`n")
    $extra = if ($mode -eq 'Fix') { ' -Yes' } else { '' }
    return "& {`n$code`n} -Mode $mode -Machine$extra`n"
}
$LinuxCheck = @'
chk() { printf 'PCXCHK %s %s %s\n' "$1" "$2" "$(printf '%s' "$3" | base64 | tr -d '\n')"; }
svc=ssh; systemctl list-unit-files ssh.service >/dev/null 2>&1 || svc=sshd
if systemctl is-active --quiet "$svc"; then chk OK SSHD_RUNNING "$svc 服務執行中"; else chk FAIL SSHD_STOPPED "$svc 服務沒有在執行"; fi
if systemctl is-enabled --quiet "$svc" 2>/dev/null || systemctl is-enabled --quiet ssh.socket 2>/dev/null; then chk OK SSHD_ENABLED "$svc 開機自動啟動"; else chk WARN SSHD_NOT_AUTOMATIC "$svc 沒有設定開機自動啟動 (sudo systemctl enable $svc)"; fi
S=""; [ "$(id -u)" -ne 0 ] && sudo -n true 2>/dev/null && S="sudo -n"
if [ -n "$S" ] || [ "$(id -u)" -eq 0 ]; then
  if out=$($S /usr/sbin/sshd -t 2>&1); then chk OK SSHD_CONFIG 'sshd 設定檢查 (sshd -t) 通過'; else chk FAIL SSHD_CONFIG_INVALID "sshd -t 失敗: $out"; fi
  if command -v ufw >/dev/null 2>&1; then
    st=$($S ufw status 2>/dev/null | head -n1)
    case "$st" in *inactive*) chk INFO UFW 'ufw 未啟用 (22 埠不受 ufw 限制)';; *active*) chk INFO UFW "ufw 已啟用，22 埠規則: $($S ufw status 2>/dev/null | grep -E '^22|OpenSSH' | tr '\n' ';')";; esac
  fi
else chk INFO NO_SUDO '沒有免密碼 sudo，略過 sshd -t 與 ufw 檢查'; fi
grep -qs ' pcx$' "$HOME/.ssh/authorized_keys" && chk OK PCX_KEY 'pcx 金鑰已授權' || chk WARN PCX_KEY_MISSING 'authorized_keys 裡沒有 pcx 的金鑰'
echo "PCXCHK-SUMMARY"
'@
# 回傳 @{ Ok; Items = @(@{Level;Code;Text}); Raw; Code }
function Invoke-RemoteCheck([string]$name, $info, [string]$mode = 'Check') {
    $o = @(Get-SshOpts) + @('-T', $name)
    if ($info.os -eq 'linux') { $r = Invoke-Capture -CmdArgs ($o + @('bash -s')) -StdIn ($LinuxCheck -replace "`r`n", "`n") -TimeoutSec 60 }
    else { $r = Invoke-Capture -CmdArgs ($o + @(Get-WinStdinRemote)) -StdIn (Get-RepairPayload $mode) -TimeoutSec 120 }
    $items = @()
    foreach ($l in (($r.Out + "`n" + $r.Err) -split "`r?`n")) {
        if ($l -match '^PCXCHK (\S+) (\S+) (\S*)\s*$') {
            $txt = try { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[3])) } catch { $Matches[3] }
            $items += [pscustomobject]@{ Level = $Matches[1]; Code = $Matches[2]; Text = $txt }
        }
    }
    [pscustomobject]@{ Ok = ($r.Code -in 0, 2 -and ($r.Out -match 'PCXCHK-SUMMARY')); Items = $items; Raw = ($r.Out + $r.Err); Code = $r.Code; R = $r }
}
function Show-CheckItems($items) {
    foreach ($x in $items) {
        $tag = if ($x.Level -eq 'INFO') { '      ' } else { "[$($x.Level)]".PadRight(6) }
        $color = switch ($x.Level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'FAIL' { 'Red' } default { 'Gray' } }
        Write-Host "  $tag $($x.Text)" -ForegroundColor $color
    }
}

# ---------------------------------------------------------------------------
# pcx mcp：經 SSH 啟動 PC2 上已登記的 stdio MCP。登記存在 hosts.json 的 <名稱>.mcp.<代號> = @{ command; added }
# ---------------------------------------------------------------------------
function Get-McpEntry([string]$name, [string]$code) {
    $info = Assert-Host $name
    $reg = $info['mcp']
    if (-not $code -or -not $reg -or -not $reg.ContainsKey($code)) {
        $have = if ($reg -and $reg.Count) { "$name 已登記: $(@($reg.Keys | Sort-Object) -join ', ')" } else { "$name 還沒有任何登記" }
        Write-ErrorRequest 'MCP_NOT_REGISTERED' "找不到 $name 上代號為 '$code' 的 MCP 登記 ($have)。" "請由使用者在一般終端機執行 pcx mcp add $name <代號> `"<PC2 上的啟動指令>`" 登記後再試；pcx mcp list 可看已登記的項目。"
        exit 1
    }
    return @{ Info = $info; Command = [string]$reg[$code]['command'] }
}
# 啟動 ssh 執行遠端 MCP；-Capture 時三個資料流都重導 (給 mcp test)，否則 stdin/stdout 直接繼承 (給 mcp run，位元組原樣通過)
function Start-McpSsh([string]$name, [string]$command, [switch]$Capture) {
    $l = Get-SshLaunch
    $psi = [Diagnostics.ProcessStartInfo]::new($l.Exe)
    foreach ($x in (@($l.Pre) + @(Get-SshOpts) + @('-T', $name, $command))) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardError = $true
    $psi.StandardErrorEncoding = Get-OutEncoding
    if ($Capture) {
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
        $psi.StandardInputEncoding = [Text.UTF8Encoding]::new($false); $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    }
    return [Diagnostics.Process]::Start($psi)
}
# 登記要由人親自確認：stdin 被重導 (AI 工具) 時一律拒絕。測試可設 PCX_MCP_STDIN=1，改從 stdin 逐行讀答案
function Test-McpHuman { return (-not [Console]::IsInputRedirected) -or [bool]$env:PCX_MCP_STDIN }
function Read-McpLine([string]$prompt) {
    if ([Console]::IsInputRedirected) { Write-Host -NoNewline "$prompt "; $v = [Console]::In.ReadLine(); Write-Host $v; return "$v".Trim() }
    return "$(Read-Host $prompt)".Trim()
}
# 顯示要登記的內容並詢問 y/N；同意才寫入 hosts.json。回傳是否已登記
# MCP 會以哪個身分在 PC2 執行 (登記前提醒用；文字版與視窗精靈共用)
function Get-McpRunAs($info) {
    if ($info.os -eq 'linux') { if ($info.admin) { return '安裝時的帳號 (有免密碼 sudo，等同 root)' } else { return '安裝時的帳號' } }
    if ($info.admin) { return '已提升的管理員' } else { return '登入的帳號' }
}
# 寫入登記。呼叫前必須已由使用者本人確認 (文字版：終端機輸入 y；視窗精靈：確認視窗按「是」)
function Save-McpEntry([string]$name, [string]$code, [string]$command) {
    $h = Get-Hosts
    if (-not $h[$name]['mcp']) { $h[$name]['mcp'] = @{} }
    $h[$name]['mcp'][$code] = @{ command = $command; added = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
    Save-Hosts $h
}
function Register-Mcp([string]$name, [string]$code, [string]$command) {
    $info = (Get-Hosts)[$name]
    $who = Get-McpRunAs $info
    $old = if ($info['mcp'] -and $info['mcp'].ContainsKey($code)) { $info['mcp'][$code]['command'] }
    Write-Host "電腦: $name ($($info.os))"
    Write-Host "代號: $code"
    Write-Host "指令: $command"
    if ($old) { Write-Host "取代: $old" -ForegroundColor Yellow }
    Write-Host "這個 MCP 會以 $who 的權限在 $name 上執行，AI 工具可以使用它提供的所有工具。" -ForegroundColor Yellow
    if ((Read-McpLine '確定登記? (y/N)') -notmatch '^[yY]') { Write-Host '已取消。'; return $false }
    Save-McpEntry $name $code $command
    Write-Host "已登記 $name/$code。下一步: pcx mcp test $name $code 確認可用，再用 pcx mcp config $name $code 取得用戶端設定。"
    return $true
}
# 把 command + args 組成 PC2 shell 可直接執行的一行 (Windows: PowerShell；linux: bash)
function Join-McpCommand([string]$os, [string]$cmd, [string[]]$argv) {
    if ($os -eq 'linux') {
        $q = { param($s) if ($s -match '^[A-Za-z0-9_./:=+,@%-]+$') { $s } else { "'" + ($s -replace "'", "'\''") + "'" } }
        return (@($cmd) + @($argv) | ForEach-Object { & $q $_ }) -join ' '
    }
    # PowerShell：@ 開頭會被當成 splatting、-- 可能被吃掉，這些都加引號
    $q = { param($s) if ($s -match '^[A-Za-z0-9_][A-Za-z0-9_./:=+,\\-]*$' -or $s -match '^--?[A-Za-z][A-Za-z0-9-]*$') { $s } else { "'" + ($s -replace "'", "''") + "'" } }
    $first = & $q $cmd
    $rest = @($argv | ForEach-Object { & $q $_ })
    $line = (@($first) + $rest) -join ' '
    if ($first.StartsWith("'")) { $line = "& $line" }
    return $line
}
# 看起來像機密的參數 (金鑰、token、密碼) 換成 ***；回傳 @{ Args; Masked }
function Hide-McpSecrets([string[]]$argv) {
    $out = @(); $masked = $false; $nextSecret = $false
    foreach ($a in $argv) {
        if ($nextSecret) { $out += '***'; $masked = $true; $nextSecret = $false; continue }
        if ($a -match '^(--?[A-Za-z0-9_-]*(key|token|secret|password|passwd|auth)[A-Za-z0-9_-]*)=(.+)$') { $out += "$($Matches[1])=***"; $masked = $true; continue }
        if ($a -match '^--?[A-Za-z0-9_-]*(key|token|secret|password|passwd|auth)[A-Za-z0-9_-]*$') { $out += $a; $nextSecret = $true; continue }
        if ($a -match '^(sk-|ghp_|gho_|github_pat_|xox[bp]-|AKIA)[A-Za-z0-9_-]{8,}' -or $a -match '^[A-Za-z0-9_\-]{40,}$') { $out += '***'; $masked = $true; continue }
        $out += $a
    }
    return @{ Args = $out; Masked = $masked }
}
# 唯讀掃描腳本：只讀取已知的 MCP 設定檔，原樣以 base64 傳回 PC1 解析 (PC2 不需要 jq/python)
$McpScanFiles = @(
    @{ Label = 'Claude Desktop'; Win = '%APPDATA%\Claude\claude_desktop_config.json'; Linux = '$HOME/.config/Claude/claude_desktop_config.json' }
    @{ Label = 'Claude Code';    Win = '%USERPROFILE%\.claude.json';                  Linux = '$HOME/.claude.json' }
    @{ Label = 'Cursor';         Win = '%USERPROFILE%\.cursor\mcp.json';              Linux = '$HOME/.cursor/mcp.json' }
    @{ Label = 'Windsurf';       Win = '%USERPROFILE%\.codeium\windsurf\mcp_config.json'; Linux = '$HOME/.codeium/windsurf/mcp_config.json' }
    @{ Label = 'VS Code';        Win = '%APPDATA%\Code\User\mcp.json';                Linux = '$HOME/.config/Code/User/mcp.json' }
    @{ Label = 'Gemini CLI';     Win = '%USERPROFILE%\.gemini\settings.json';         Linux = '$HOME/.gemini/settings.json' }
    @{ Label = 'Codex';          Win = '%USERPROFILE%\.codex\config.toml';            Linux = '$HOME/.codex/config.toml' }
)
function Get-McpScanScript([string]$os) {
    if ($os -eq 'linux') {
        $list = ($McpScanFiles | ForEach-Object { '"' + $_.Linux + '"' }) -join ' '
        return @"
for f in $list; do
  [ -f "`$f" ] || continue
  s=`$(stat -c %s "`$f" 2>/dev/null || echo 0)
  if [ "`$s" -gt 5242880 ]; then printf 'PCXSCAN-SKIP\t%s\t%s\n' "`$f" "`$s"
  elif [ ! -r "`$f" ]; then printf 'PCXSCAN-SKIP\t%s\tunreadable\n' "`$f"
  else printf 'PCXSCAN-FILE\t%s\t%s\n' "`$f" "`$(base64 -w0 < "`$f")"; fi
done
echo PCXSCAN-END
"@
    }
    $list = ($McpScanFiles | ForEach-Object { "'" + $_.Win + "'" }) -join ', '
    return @"
foreach (`$p in @($list)) {
    `$x = [Environment]::ExpandEnvironmentVariables(`$p)
    if (-not (Test-Path -LiteralPath `$x -PathType Leaf)) { continue }
    `$n = (Get-Item -LiteralPath `$x).Length
    if (`$n -gt 5MB) { "PCXSCAN-SKIP``t`$x``t`$n"; continue }
    try { "PCXSCAN-FILE``t`$x``t" + [Convert]::ToBase64String([IO.File]::ReadAllBytes(`$x)) } catch { "PCXSCAN-SKIP``t`$x``tunreadable" }
}
'PCXSCAN-END'
"@
}
# 從設定檔內容取出 MCP 伺服器；回傳 @{ Name; Command; Args; EnvKeys; Url; Where }
function Get-McpFromConfig([string]$label, [string]$path, [string]$text) {
    $found = @()
    if ($path -match '\.toml$') {
        # Codex：[mcp_servers.<名稱>] 區段裡的 command / args / url，以及 [mcp_servers.<名稱>.env]
        $str = '"((?:[^"\\]|\\.)*)"|''([^'']*)'''
        $unq = { param($m) if ($m.Groups[1].Success) { $m.Groups[1].Value -replace '\\(["\\])', '$1' } else { $m.Groups[2].Value } }
        foreach ($sec in [regex]::Matches($text, '(?ms)^\s*\[mcp_servers\.("?)([^\]"]+)\1\]\s*$(.*?)(?=^\s*\[(?!mcp_servers\.\2\.)|\z)')) {
            $body = $sec.Groups[3].Value; $nm = $sec.Groups[2].Value
            $main = ($body -split '(?m)^\s*\[')[0]
            $e = @{ Name = $nm; Command = $null; Args = @(); EnvKeys = @(); Url = $null; Where = "$label ($path)" }
            if ($main -match "(?m)^\s*command\s*=\s*($str)") { $e.Command = & $unq ([regex]::Match($Matches[1], $str)) }
            if ($main -match "(?m)^\s*url\s*=\s*($str)") { $e.Url = & $unq ([regex]::Match($Matches[1], $str)) }
            if ($main -match '(?ms)^\s*args\s*=\s*\[(.*?)\]') { $e.Args = @([regex]::Matches($Matches[1], $str) | ForEach-Object { & $unq $_ }) }
            if ($body -match '(?ms)^\s*\[mcp_servers\.[^\]]+\.env\]\s*$(.*)') { $e.EnvKeys = @([regex]::Matches($Matches[1], '(?m)^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=') | ForEach-Object { $_.Groups[1].Value }) }
            elseif ($main -match '(?m)^\s*env\s*=\s*\{(.*?)\}') { $e.EnvKeys = @([regex]::Matches($Matches[1], '([A-Za-z_][A-Za-z0-9_]*)\s*=') | ForEach-Object { $_.Groups[1].Value }) }
            $found += $e
        }
        return $found
    }
    $j = $text | ConvertFrom-Json -AsHashtable -Depth 100
    $groups = @()
    foreach ($k in 'mcpServers', 'servers') { if ($j[$k] -is [Collections.IDictionary]) { $groups += @{ Map = $j[$k]; Where = "$label ($path)" } } }
    # Claude Code 的 ~/.claude.json：各專案自己的 mcpServers
    if ($j['projects'] -is [Collections.IDictionary]) {
        foreach ($pk in $j['projects'].Keys) {
            $pm = $j['projects'][$pk]['mcpServers']
            if ($pm -is [Collections.IDictionary] -and $pm.Count) { $groups += @{ Map = $pm; Where = "$label 專案 $pk" } }
        }
    }
    foreach ($g in $groups) {
        foreach ($nm in $g.Map.Keys) {
            $s = $g.Map[$nm]
            if (-not ($s -is [Collections.IDictionary])) { continue }
            $found += @{ Name = $nm; Command = $s['command']; Args = @($s['args'] | Where-Object { $null -ne $_ } | ForEach-Object { "$_" })
                         EnvKeys = @($(if ($s['env'] -is [Collections.IDictionary]) { $s['env'].Keys })); Url = $(if ($s['url']) { $s['url'] } elseif ($s['serverUrl']) { $s['serverUrl'] } else { $s['httpUrl'] }); Where = $g.Where }
        }
    }
    return $found
}
function Show-Usage {
    $self = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
    $t = Get-Content $self -Raw
    if ($t -match '(?s)<#(.*?)#>') { $Matches[1].TrimEnd() }
}

# ---------------------------------------------------------------------------
# 內建使用說明 (與 README.md / AI-GUIDE.md 內容一致；不依賴外部檔案，pcx install 後也能用)
#   pcx help            指令速查 + 完整使用說明
#   pcx help <主題>     只看某一節；pcx guide 與 pcx help 相同
# ---------------------------------------------------------------------------
$GuideOrder = 'setup', 'admin', 'errors', 'env', 'daily', 'mcp', 'remove', 'security', 'ai', 'notes'
$GuideTitle = [ordered]@{
    setup    = '設定流程 (約 3 步)'
    admin    = '管理員 / root 權限'
    errors   = '遇到無法自行解決的狀況：errorRequest'
    env      = '各種連線環境與參數'
    daily    = '日常操作'
    mcp      = '使用遠端電腦上的 MCP (pcx mcp)'
    remove   = '一鍵移除'
    security = '安全性與 OpenSSH 更新'
    ai       = '給 AI 的操作守則'
    notes    = '注意事項'
}
$GuideText = @{
setup = @'
最簡單：在 Windows 的 PC1 雙擊 WIZARD.cmd (或執行 pcx gui)，視窗精靈會一步步問你並代為執行下面的步驟；
喜歡文字介面可改雙擊 WIZARD-TEXT.cmd (pcx wizard)。PC2 是 Ubuntu 時精靈會改帶你看 pcx guide。想自己打指令就照以下步驟，隨時可用 pcx guide 看進度。

PC1 = 你正在用的電腦 (Windows，需要 PowerShell 7 與 OpenSSH 客戶端)。
PC2 = 要被操作的電腦 (Windows 或 Ubuntu)。PC2 只開 OpenSSH，不裝 AI、不登入帳號。

1) PC1：安裝並產生給 PC2 的安裝資料夾
     .\pcx.ps1 install            一次性；重開終端機後任何地方都能用 pcx
                                  (目前這個終端機請用 & <資料夾>\pcx.ps1 代替 pcx)
     pcx invite windows           或 pcx invite ubuntu
   會產生明文資料夾 pcx-pc2-windows / pcx-pc2-ubuntu (腳本 + 你的公鑰 + README.txt，沒有任何編碼)。
   Windows 版另含 Microsoft 官方 OpenSSH Server 安裝檔 (約 7 MB)，PC2 不需要網路就能安裝。
   加 -SingleFile 改產生單一檔案；-Out <名稱> 指定輸出名稱。

2) PC2：把整個資料夾複製過去 (隨身碟、雲端硬碟、scp 皆可) 後執行
     Windows：雙擊 INSTALL.cmd (會自動跳出 UAC 要求系統管理員權限)
     Ubuntu ：bash install.sh
   畫面最後會印出 PC2 的 IP 與可直接複製的 pcx add 指令。

3) PC1：註冊並測試
     pcx add pc2 admin@192.168.1.50   註冊並測試連線，同時檢查 PC2 有沒有管理員/sudo 權限
     pcx pc2 "hostname"               回傳 PC2 名稱與 [exit code: 0] 就完成了
     pcx harden pc2                   建議：確認金鑰可用後，關閉 PC2 的密碼登入
     pcx agents                       (選用) 在目前資料夾的 AGENTS.md 寫入「請用 pcx 操作遠端」

雲端 VM 若已有 SSH 與 .pem 金鑰，可跳過 1、2 步：pcx add vm1 ubuntu@公網IP -Key C:\keys\vm.pem
'@
admin = @'
很多操作需要管理員權限 (裝服務、改設定、重啟服務)。pcx add 會檢查並記錄，pcx list 看得到。

  Windows：用 PC2 的「管理員帳號」登入，SSH 工作階段就是已提升的管理員權限，不會有 UAC 提示。
           安裝時若是本機管理員帳號，會設定 LocalAccountTokenFilterPolicy=1 (解除 UAC 對本機帳號遠端登入的限制)，
           否則 SSH 登入只會拿到降級的權限；原值會記錄，移除時還原。注意：這也讓 SMB/WinRM 等遠端登入取得完整管理員權限。
           一般使用者帳號無法透過 SSH 提升權限，這種情況 pcx 會提出 ADMIN_REQUIRED / NO_ADMIN。
  Ubuntu ：SSH 是非互動式，sudo 要密碼就會失敗。兩種做法：
           (1) 產生安裝資料夾時加 -PasswordlessSudo (授權免密碼 sudo，等同 root，移除時自動撤銷)
           (2) 不加，需要 root 的操作請自己在 PC2 做。
           AI 一律用 sudo -n，不會也不應該取得你的密碼。
'@
errors = @'
pcx 與安裝腳本遇到自己解決不了的問題 (沒權限、連不上、金鑰被拒、主機金鑰變更、沙盒擋網路、
Windows Update 失敗、apt 被鎖住等)，會印出固定格式的區塊：

  [errorRequest:AUTH_REJECTED]
    問題: ...
    需要: ...

請照「需要」欄位處理後再繼續；AI 看到時會停下來把內容轉告你。
([hint:...] 只是提示，例如 [hint:ENCODING] 代表輸出亂碼，可加 -Encoding 950 重試。)

常見代碼：
  HOST_NOT_REGISTERED     還沒 pcx add，或執行身分 (AI 沙盒) 看不到 ~\.pcx
  DUPLICATE_HOST          同一台 (帳號+位址+埠+跳板機) 已用別的名稱註冊；沿用舊名稱，或 forget 後再 add，確定要並存才加 -Force
  CONNECT_FAILED          pcx add 連線失敗，原因不在已知清單內 (看上方 ssh 訊息)
  AUTH_REJECTED           PC2 拒絕金鑰：沒在 PC2 執行「這台 PC1 產生」的安裝檔、使用者名稱錯、或非管理員帳號
  UNREACHABLE             連不到 (關機/睡眠、IP 變了、不同網段、訪客 Wi-Fi 隔離、雲端安全群組)
  SSH_NOT_RUNNING         主機在線但 sshd 沒跑或埠不對 (重新執行安裝檔，或 -Port 重新註冊)
  DNS_FAILED              主機名稱解析不到，改用 IP
  HOSTKEY_CHANGED         PC2 主機金鑰變了 (重灌/換機/被冒充)；確認後 ssh-keygen -R <IP>
  HOSTKEY_MISMATCH        add -HostKey：主機提供的指紋和你給的不同 (可能被冒充或抄錯)；沒有註冊
  HOSTKEY_SCAN_FAILED     add -HostKey：讀不到主機金鑰 (連不上、埠不對、安全群組擋下)
  KEY_UNREADABLE          讀不到私鑰 (權限、檔案不存在、沙盒看不到使用者資料夾)
  NETWORK_BLOCKED         本機擋了連線 (AI 沙盒、防火牆、防毒)
  SSH_CLIENT_MISSING      PC1 沒有 ssh (設定 > 選用功能 > OpenSSH 用戶端)
  ADMIN_REQUIRED          Windows 操作需要管理員帳號
  SUDO_PASSWORD_REQUIRED  Ubuntu 的 sudo 要密碼 (見 pcx help admin)
  NO_ADMIN                註冊的帳號沒有管理員/免密碼 sudo
  RUN_TIMEOUT             遠端指令超過 -RunTimeout 秒 (多半在等輸入；改非互動寫法或調高逾時)
  HARDEN_*                關閉密碼登入的前檢/執行/驗證失敗；HARDEN_NOT_EFFECTIVE = 設定已寫入但伺服器仍提供密碼登入
  INVALID_ALLOW_FROM      -AllowFrom 格式不對 (LocalSubnet、Any，或 IP / CIDR，逗號分隔)
  TEARDOWN_FAILED / UNINSTALL_PARTIAL   遠端移除失敗
  REPAIR_NEEDS_LOCAL      連不上，無法從 PC1 修復；到 PC2 執行 REPAIR.cmd
  REPAIR_FAILED / DOCTOR_FAILED / REPAIR_NOT_SUPPORTED   修復或檢查沒有完成 (repair 目前只支援 Windows PC2)
  [diag:...] (pcx status/doctor 的診斷，不是錯誤)  PORT_CLOSED=sshd 沒在執行  PORT_FILTERED=主機在線但 22 埠被擋
             NO_RESPONSE=完全沒回應  IP_CHANGED=可能換了 IP  KEY_REJECTED=金鑰被拒  HOSTKEY_CHANGED=主機金鑰變了
             CLOUD_HINT=公網位址，請查雲端安全群組/主機狀態  SCAN_SKIPPED=公網位址或跳板機不掃描
  [hint:HOSTKEY_TOFU] 公網主機第一次連線時自動信任了主機金鑰，請和雲端主控台的指紋比對 (下次可用 -HostKey)
  [hint:VERSION_MISMATCH] 已安裝的 pcx 與專案資料夾不一致 (pcx version 看詳情，專案資料夾執行 pcx install 更新)
  MCP_NEEDS_USER          pcx mcp add 要由使用者在一般終端機親自執行並確認
  MCP_NOT_REGISTERED      這台電腦沒有這個 MCP 代號的登記 (pcx mcp list)
  MCP_TEST_FAILED         pcx mcp test 沒有得到正確回應 (程式不存在、不是 stdio MCP、逾時)
  MCP_SCAN_FAILED         pcx mcp scan 讀不到 PC2 上的設定檔
  PC2 安裝腳本的問題：
    Windows  WINDOWS_UPDATE_DISABLED / WINDOWS_CAPABILITY_QUERY_FAILED / WINDOWS_CAPABILITY_QUERY_TIMEOUT / OPENSSH_NOT_AVAILABLE /
             OPENSSH_MSI_ARCH_MISMATCH / OPENSSH_MSI_HASH_MISMATCH / OPENSSH_MSI_MISSING / OPENSSH_NOT_INSTALLED / OPENSSH_INSTALL_FAILED / OPENSSH_INSTALL_TIMEOUT /
             SSHD_START_FAILED / SETUP_UNEXPECTED_ERROR / NO_IP_ADDRESS (詳情在 PC2 資料夾的 pcx-install-*.log)
  產生安裝資料夾 (pcx invite windows)：OPENSSH_MSI_DOWNLOAD_FAILED / OPENSSH_MSI_UNTRUSTED
    Ubuntu   NOT_DEBIAN / NO_SYSTEMD / APT_FAILED / APT_UPGRADE_FAILED / SSHD_START_FAILED / SUDOERS_INVALID / NO_IP_ADDRESS
'@
env = @'
  區網                預設就是區網 (防火牆只允許 LocalSubnet，Ubuntu 需 ufw 已啟用；金鑰的 from= 限私有網段)
  網線直連            兩邊手動設同網段固定 IP (例如 192.168.50.1 / .2)，其餘相同
  VPN (Tailscale 等)  pcx invite windows -AllowFrom 100.64.0.0/10；pcx add 用 VPN 的 IP 或名稱
  指定來源網段        pcx invite ubuntu -AllowFrom 192.168.1.0/24
  雲端 VM             pcx add vm1 ubuntu@公網IP或網域 -Key C:\keys\vm.pem -HostKey SHA256:...  (通常不需要 invite)
  經跳板機            pcx add pc2 admin@內網IP -Jump user@跳板機；跳板機也要金鑰時先 pcx add bastion ... -Key，再 -Jump bastion
  非 22 埠            加 -Port 2222

雲端主機 (VPS / AWS / GCP / Azure 等有公網 IP 的 linux)：
  - 安全群組/防火牆只允許 PC1 的公網 IP (家用 IP 會變時改走 VPN)；不要把 SSH 埠對全網際網路開放。
  - 只用金鑰登入；確認可連線後 pcx harden 關閉密碼登入 (Ubuntu/Debian 用 ssh 服務，Amazon Linux/RHEL 用 sshd，都支援)。
  - 用 -HostKey 比對雲端主控台顯示的主機金鑰指紋；沒給時第一次連線會自動信任並印出 [hint:HOSTKEY_TOFU]，請自行比對。
  - 映像檔預設帳號 (ubuntu、ec2-user 等) 多半有免密碼 sudo，等同把 root 交給 AI；只需一般操作時建議另建低權限帳號。
  - .pem 放在只有你能讀的位置 (Windows 上其他帳號可讀時 ssh 會拒用，回報 KEY_UNREADABLE)。
  - 不需要 invite；若仍要用 pcx invite ubuntu，記得加 -AllowFrom <PC1 公網IP>，否則金鑰只接受私有網段來源。
  - pcx status -Scan 不會掃描公網網段 (那是別人的主機)。

參數一覽：
  add       -Port 22  -Key <私鑰>  -Jump <user@跳板機|已註冊的名稱>  -HostKey SHA256:...  -Force (同一台已用別的名稱註冊時仍要新增)
  invite    -AllowFrom <LocalSubnet | 網段 | 100.64.0.0/10 | Any>  -DisablePassword  -UpgradeServer
            -PasswordlessSudo (僅 Ubuntu，等同 root)  -SingleFile  -Out <名稱>  -Arch x64|arm64  -NoBundle  -SkipInstall (僅 Windows)
  執行      -RunTimeout 120 (遠端指令總逾時秒數)  -Timeout 60 (連線逾時)  -Encoding utf-8 (亂碼改 950)
  status/clean   -Timeout 5  -IncludeOffline  -Yes  -Scan (status：掃描同網段)
  teardown/uninstall   -UninstallServer  -Yes (不詢問)；uninstall 另有 -All  -Force (遠端失敗也繼續清本機)
'@
daily = @'
  pcx pc2 "Get-Service sshd"              Windows 遠端用 PowerShell 語法；Ubuntu 用 bash
  pcx pc2 -File .\fix.ps1                 在 PC2 執行本機腳本 (遠端是 linux 則用 .sh)
  pcx put pc2 .\app.zip C:/temp/app.zip   上傳 (Windows 遠端路徑用 C:/temp/x 形式)
  pcx get pc2 /var/log/syslog .\syslog    下載
  pcx list                                已註冊的電腦、連線目標、作業系統與 admin/sudo 狀態 (同一台有多個名稱會標出)
  pcx status [名稱]                       平行檢測是否存活：在線 / 金鑰被拒 / SSH 未開 / 離線；連不上的自動診斷原因 ([diag:...])
  pcx status <名稱> -Scan                 另外掃描同網段，找 IP 變動後的同一台 (比對註冊時記下的 MAC / 電腦名稱)
  pcx doctor <名稱>                       完整診斷 (唯讀)：網路 + PC2 的 sshd 服務、防火牆規則、封鎖規則、金鑰
  pcx repair <名稱>                       連得上時修復可安全修復的項目 (先列出並確認)；連不上時到 PC2 執行 REPAIR.cmd
  pcx version                             版號 (git 提交編號) 與已安裝的 pcx 是否和專案資料夾一致
  pcx clean                               清理「遠端存取已不存在」的註冊；離線的預設保留，確定不用再加 -IncludeOffline
  pcx forget <名稱>                       只刪 PC1 本機的註冊紀錄，不連到 PC2 (先列出並確認，-Yes 略過；刪除後印出一行復原指令)
  pcx agents                              在目前資料夾的 AGENTS.md 寫入給 AI 的用法

輸出最後一行 [exit code: N] 是遠端指令的結束碼，非 0 代表失敗。
遠端指令預設最多 120 秒 (-RunTimeout 可調)，stdin 會被關閉，等輸入的指令不會卡住而是回報逾時；
所以請用非互動寫法 (apt -y、sudo -n)。中文 Windows 輸出若亂碼，加 -Encoding 950。
'@
mcp = @'
讓 PC1 的 AI 工具使用「裝在 PC2 上的 MCP」：pcx 經 SSH 在 PC2 啟動 stdio 版 MCP，把它的 stdin/stdout 原樣接給 PC1 的 MCP 用戶端。
不開任何連接埠、不改 PC2 設定 (pcx 金鑰的 restrict 只禁止轉發，不影響這種用法)。

  pcx mcp scan pc2                             唯讀掃描 pc2 上已有的 MCP 設定 (Claude Desktop、Claude Code、Cursor、Windsurf、
                                               VS Code、Gemini CLI、Codex)，列出候選；你輸入編號並逐一確認後才登記
  pcx mcp add pc2 blender "uvx blender-mcp"   手動登記：代號 blender = 在 pc2 上執行的啟動指令 (會顯示內容並要你輸入 y)
  pcx mcp list [pc2]                           列出登記
  pcx mcp test pc2 blender                     實際啟動一次：送 initialize 與 tools/list，列出工具後結束 (預設 30 秒逾時，-RunTimeout 可調)
  pcx mcp config pc2 blender                   印出 MCP 用戶端 (Claude Code、Codex、JSON 設定檔) 要填的內容，不會改任何設定檔
  (scan 與 config 加 -Json 改輸出 JSON，給程式/視窗精靈解析；-Json 時 scan 只列出、不登記)
  pcx mcp remove pc2 blender                   刪除登記
  pcx mcp run pc2 blender                      給 MCP 用戶端呼叫的入口，不是給人執行的

- scan 只讀取 SSH 帳號自己的設定檔 (不寫入、不啟動 MCP)；參數疑似含金鑰/token 的項目以 *** 隱藏且不能自動登記，
  環境變數只列名稱不列值，pcx 也不會帶入 (要先在 PC2 上設定)；HTTP 版項目只列出、不能登記。在 AI 工具中執行只會列出建議指令。
- 只能啟動已登記的代號。登記要由你在一般終端機親自執行並輸入 y；在 AI 工具中 (stdin 被重導) 會被拒絕 (MCP_NEEDS_USER)。
  這是防誤用的關卡，不是安全邊界：能執行 pcx 的 AI 本來就能在 PC2 下任意指令。
- MCP 以 SSH 帳號的權限執行：Windows PC2 是已提升的管理員，Ubuntu 是安裝時的帳號。只登記你信任的 MCP。
- 遠端指令的語法依 PC2 的 shell：Windows 是 PowerShell，Ubuntu 是 bash。指令要能在 PC2 找到 (例如 uvx、npx 已在 PATH)。
- SSH 啟動的程式看不到 PC2 使用者的桌面，MCP 不能自己開 GUI 視窗；要操作 Blender 等軟體，請先在 PC2 開好軟體與它的外掛，
  MCP 會在 PC2 本機連到 127.0.0.1 上的外掛埠。
- stdout 必須只有 JSON-RPC。PC2 的 PowerShell profile 或 .bashrc 若會印文字，會弄壞連線；pcx mcp test 會偵測並提示 [hint:MCP_STDOUT_NOISE]。
- mcp run 沒有總逾時，MCP 用戶端關閉時就結束；網路斷線約 60 秒內偵測到 (ServerAlive)。錯誤訊息一律寫到 stderr。
- 視窗精靈 (pcx gui) 選取電腦後，下方會列出它的 MCP 登記，並有「掃描遠端 MCP」「手動登記 MCP」「測試 MCP」「複製用戶端設定」
  「移除 MCP 登記」按鈕。登記一樣要你在確認視窗親手按「是」(預設按鈕是「否」)。
- pcx forget / teardown / clean / uninstall 移除電腦時，該電腦的 MCP 登記一併刪除；重新 pcx add 同名電腦會保留登記。
- 只提供 HTTP 的 MCP 目前不支援 (需要連接埠轉發，pcx 金鑰的 restrict 會擋)。
'@
remove = @'
  只移除某台 PC2 的遠端存取          pcx teardown pc2   (同一台還有其他名稱時會警告，確認後一併取消註冊)
  只刪 PC1 的註冊、不動 PC2          pcx forget pc2
  全部清乾淨 (所有 PC2 + PC1)        pcx uninstall -All -Yes
  只清 PC1，不動 PC2                 pcx uninstall -Yes
  連 OpenSSH Server 也一併卸載       加 -UninstallServer
  PC2 的 SSH 壞了 (連不上)            Windows：資料夾裡的 REPAIR.cmd：先診斷，再選「自動修復」或「移除並重裝 OpenSSH」
                                     (設定資料夾只改名備份、要輸入 YES；絕不使用 sc.exe delete)
  PC1 已不在手邊，直接在 PC2 移除    Windows：資料夾裡的 REMOVE.cmd (右鍵以系統管理員身分執行)
                                     Ubuntu ：bash remove.sh

PC2 依安裝時記下的「原本狀態」還原：只移除 pcx 自己的金鑰 (其他金鑰保留)、還原防火牆規則與密碼登入設定、
還原預設 shell；SSH 若是 pcx 裝的或原本沒在執行就停用，原本就在用的雲端 VM 不會被關掉。
PC1 會刪除 pcx 指令、~\.pcx、專用金鑰 id_ed25519_pcx、~/.ssh/config 裡 pcx 的區塊。
forget / clean / teardown 會先列出要刪的電腦 (含 MCP 登記) 並確認，刪除後印出一行復原指令 (pcx add <名稱> <帳號>@<IP>)；
紀錄附加在 ~\.pcx\removed.jsonl，上一版註冊檔在 ~\.pcx\hosts.json.bak。MCP 登記要由你本人重新 pcx mcp add。
'@
security = @'
- 密碼登入在安裝時維持原樣 (避免金鑰沒生效時把自己鎖在外面)。pcx add 確認金鑰可用後，執行
  pcx harden <名稱> 關閉密碼登入；它會先確認金鑰登入成功才動手，事後再驗證金鑰仍可登入，
  並以不帶金鑰的連線確認伺服器已不再提供 password / keyboard-interactive。
- Windows PC2 會設定 LocalAccountTokenFilterPolicy=1，本機管理員帳號的所有遠端登入 (含 SMB/WinRM) 都是完整管理員權限；
  請確保本機管理員帳號都有強密碼，用完 pcx teardown 或 REMOVE.cmd 會還原成原值。
- 來源限制 (-AllowFrom，預設 LocalSubnet) 分三層：
    1) 金鑰：authorized_keys 的 pcx 金鑰加上 from="<來源>",restrict，私鑰外流也無法從其他來源使用，且不能做連接埠轉發。
       LocalSubnet 在這裡代表私有網段 (10/8、172.16/12、192.168/16、169.254/16 與 IPv6 對應網段)，PC2 換網路也不會被鎖在外面。
    2) sshd (Ubuntu)：sshd_config 最後加上 Match Address 區塊，不在允許來源的連線不接受密碼登入；ufw 沒啟用也有效。
    3) 防火牆：Windows 一律設定；Ubuntu 只有 ufw 已啟用時才加規則 (沒啟用時 22 埠仍對所有來源開放，但第 1、2 層仍有效)。
  -AllowFrom Any 會略過第 1、2 層的來源限制 (restrict 仍會加上)。
- 不用時執行 pcx teardown <名稱>，SSH 就不會一直開著，這是最有效的防護。
- 腳本不會自動升級 OpenSSH，只會在安裝結束時印出版本；Ubuntu 若有可用更新會提醒。
    Ubuntu ：評估後自行 sudo apt install --only-upgrade openssh-server；
             或 pcx invite ubuntu -UpgradeServer (非互動、保留設定檔，但會重啟 sshd，可能連帶升級 openssl/libc)。
    Windows：OpenSSH 由 Windows Update 維護，請定期更新 Windows。
- 發現 OpenSSH 重大漏洞時，請對照官方公告與發行版的安全追蹤確認影響範圍。
  例如 CVE-2026-123158 (SSHole) 主要影響 musl 且無 PAM 的系統 (如 Alpine)，緩解方式之一是關閉密碼登入 (pcx harden)。
'@
ai = @'
(完整版見 AI-GUIDE.md；以下為重點)
- pcx gui / pcx wizard 是給人用的精靈，AI 不要執行它們 (非互動終端機會被拒絕)；AI 用 pcx guide 看進度。
- 操作 PC2 一律用 pcx <名稱> "<指令>"，不要改用其他連線方式；先 pcx status <名稱> 確認在線。
- 讀最後一行 [exit code: N]，非 0 就是失敗，不可假裝成功。
- 出現 [errorRequest:代碼]：立刻停止，把「問題」與「需要」原樣轉告使用者，等回覆後才繼續；
  不要猜原因、不要繞過、不要重複重試。[hint:...] 可自行依提示調整。
- 不輸入、猜測或儲存任何密碼；不讀取或顯示私鑰 (只有 .pub 可以顯示)。需要 root 時用 sudo -n。
- PC2 的安裝必須由使用者自己在 PC2 執行；連線前先問清楚：PC2 作業系統、連線環境、IP 與使用者名稱、
  是否為已有 .pem 的雲端 VM。
- 不要用 -AllowFrom Any、-PasswordlessSudo，除非使用者明確要求並了解風險。
- 會修改設定、刪除檔案、重啟服務或關機的指令，先向使用者確認；pcx harden / teardown / uninstall / forget / clean / repair 也要先取得同意
  (這些指令在 AI 工具中沒有 -Yes 會自動取消)。連不上時先看 pcx status 的 [diag:...] 與 pcx doctor，不要自己拼湊移除/重裝 OpenSSH 的指令；
  需要在 PC2 修復時請使用者執行 REPAIR.cmd。看到 [hint:VERSION_MISMATCH] 時告訴使用者，不要自行 pcx install。
- 先唯讀診斷，再提修復建議；修改前先備份，修改後立刻驗證。回報：執行了什麼、結束碼、關鍵輸出、下一步建議。
- AI 沙盒 (例如 Codex) 可能擋網路或 ssh，請使用者放寬沙盒或核准，不要繞過。
- 遠端 MCP：AI 不執行 pcx mcp add (要使用者親自登記)；可以用 pcx mcp scan / list / test / config (scan 是唯讀，只會列出建議)。不要自己改 MCP 用戶端設定檔，
  把 pcx mcp config 的輸出交給使用者。
'@
notes = @'
- 登入後的權限：Windows 是管理員，Ubuntu 是 invite 時使用的帳號 (加了 -PasswordlessSudo 就等同 root)。
  私鑰外洩就等於 PC2 被控制，請妥善保管。專用金鑰沒有加密碼 (為了免輸入)，跨網路使用建議搭配 VPN 或來源限制。
- 網線直連沒設固定 IP 時，系統會自動配 169.254.x.x；安裝完成畫面會標註，建議改設固定 IP。
- Windows PC2 的 SSH 預設 shell 會設成 PowerShell 7 (沒有就用 Windows PowerShell)，遠端指令用 PowerShell 語法。
- 設定檔位置：已註冊電腦 ~\.pcx\hosts.json；連線設定 ~\.ssh\config 中的 # >>> pcx <名稱> >>> 區塊。
'@
}
function Show-Guide([string]$topic) {
    if ($topic) {
        $t = $topic.ToLower()
        "== $($GuideTitle[$t]) ==`n"
        $GuideText[$t].TrimEnd()
        return
    }
    'pcx - 讓 PC1 (含 AI CLI) 透過 SSH 操作遠端電腦 PC2 (Windows / Ubuntu / 雲端 VM)'
    "版本: $(Format-PcxVersion)   (pcx version 看詳情)"
    ''
    '== 指令速查 =='
    Show-Usage
    foreach ($k in $GuideOrder) {
        ''
        "== $($GuideTitle[$k])  (pcx help $k) =="
        ''
        $GuideText[$k].TrimEnd()
    }
    ''
    "只看某一節: pcx help <主題>   主題: $($GuideOrder -join ', ')"
}

# ---------------------------------------------------------------------------
# pcx guide：引導流程。偵測目前進度，把各功能串成一條路線並指出「下一步」要執行的指令。
# 不會詢問輸入、不會自動修改任何東西 (AI CLI 也能安全執行)；加名稱時會實際檢測該台連線。
# ---------------------------------------------------------------------------
function Show-Wizard([string]$name) {
    $ok = '[v]'; $no = '[ ]'
    $mark = { param($cond) if ($cond) { $ok } else { $no } }
    # 只記下第一個未完成步驟的指令，作為「下一步」
    $setNext = { param($cmd, $why) if (-not $script:wizNext) { $script:wizNext = @($cmd, $why) } }
    $script:wizNext = $null

    'pcx 引導流程 (pcx guide [名稱])  —  [v] 已完成  [ ] 尚未完成'
    ''
    # 步驟 1：PC1 環境
    $psOk  = $PSVersionTable.PSVersion.Major -ge 7
    $sshOk = [bool](Get-Command ssh -ErrorAction SilentlyContinue)
    "$(& $mark ($psOk -and $sshOk)) 1. PC1 環境：PowerShell $($PSVersionTable.PSVersion) / OpenSSH 客戶端 $(if ($sshOk) { '有' } else { '沒有' })"
    if (-not $sshOk) { & $setNext '安裝 OpenSSH 用戶端 (設定 > 應用程式 > 選用功能 > 新增功能)，重開終端機' '沒有 ssh 無法連線' }

    # 步驟 2：安裝成全域指令
    $shimOk = (Test-Path (Join-Path $env:APPDATA 'npm\pcx.cmd')) -or (Test-Path (Join-Path $PcxDir 'pcx.cmd'))
    $instOk = $shimOk -and (Test-Path (Join-Path $PcxDir 'pcx.ps1'))
    "$(& $mark $instOk) 2. 安裝 pcx 全域指令 (pcx install)"
    if (-not $instOk) { & $setNext "& `"$(Join-Path $PSScriptRoot 'pcx.ps1')`" install" '之後任何資料夾都能直接打 pcx (需重開終端機)' }

    # 步驟 3：產生給 PC2 的安裝資料夾
    $keyOk  = Test-Path $DefaultKey
    $kits   = @(Get-ChildItem -Directory -Filter 'pcx-pc2-*' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    $h      = Get-Hosts
    "$(& $mark ($keyOk -or $h.Count)) 3. 產生給 PC2 的安裝資料夾 (pcx invite windows|ubuntu)$(if ($kits) { "  目前資料夾已有: $($kits -join ', ')" })"
    if (-not $keyOk -and $h.Count -eq 0) { & $setNext 'pcx invite windows   (或 pcx invite ubuntu；VPN 加 -AllowFrom 100.64.0.0/10，見 pcx help env)' '產生明文資料夾給 PC2；雲端 VM 已有 .pem 可跳過，直接 pcx add ... -Key <pem>' }

    # 步驟 4：PC2 執行安裝 (只能由使用者在 PC2 做)
    "$(& $mark $h.Count) 4. 在 PC2 執行安裝：Windows 右鍵 INSTALL.cmd「以系統管理員身分執行」/ Ubuntu bash install.sh"
    if ($h.Count -eq 0) { & $setNext '把 pcx-pc2-* 資料夾複製到 PC2 並執行安裝 (需由你在 PC2 操作)，記下畫面最後印出的 IP' 'PC2 要先開 SSH 並授權 PC1 的金鑰' }

    # 步驟 5：註冊並測試
    "$(& $mark $h.Count) 5. 註冊並測試連線 (pcx add <名稱> <user@IP>)  已註冊 $($h.Count) 台"
    foreach ($k in ($h.Keys | Sort-Object)) {
        $v = $h[$k]
        "      - {0,-14} {1,-8} 管理員/sudo: {2,-4} 密碼登入: {3}" -f $k, $v.os, $(if ($v.admin) { '有' } else { '沒有' }), $(if ($v.hardened) { '已關閉' } else { '未關閉' })
    }
    if ($h.Count -eq 0) { & $setNext 'pcx add pc2 <使用者>@<PC2 的 IP>   (非 22 埠 -Port N；跳板機 -Jump user@host)' '註冊後會自動測試連線並檢查管理員/sudo 權限' }

    # 指定名稱：實際檢測
    $targets = if ($name) { Assert-Host $name | Out-Null; @($name) } else { @($h.Keys | Sort-Object) }
    if ($name) {
        Assert-Ssh
        $res = Test-Hosts @($name) 5
        $st = $res[0].State
        "      檢測 ${name}: $($StateLabel[$st]) ($($res[0].Ms) ms)"
        if ($st -ne 'online') { & $setNext "pcx status $name" "$name 目前不在線；請確認 PC2 開機、IP 未變、在同一網路 (詳見 pcx help errors)" }
    }

    # 步驟 6：權限
    $noAdmin = @($targets | Where-Object { -not $h[$_].admin })
    "$(& $mark ($h.Count -and -not $noAdmin.Count)) 6. 管理員 / sudo 權限$(if ($noAdmin.Count) { "  沒有: $($noAdmin -join ', ')" })"
    if ($noAdmin.Count) { & $setNext "需要管理員操作時：Windows 改用管理員帳號重新 pcx add；Ubuntu 見 pcx help admin" "$($noAdmin -join ', ') 不能做裝服務/改設定/harden/teardown；只做一般操作可略過此步" }

    # 步驟 7：關閉密碼登入
    $soft = @($targets | Where-Object { -not $h[$_].hardened })
    "$(& $mark ($h.Count -and -not $soft.Count)) 7. 關閉密碼登入，只留金鑰 (pcx harden <名稱>)$(if ($soft.Count) { "  未關閉: $($soft -join ', ')" })"
    if ($soft.Count) { & $setNext "pcx harden $($soft[0])" '確認金鑰可用後才動手，事後再驗證一次 (見 pcx help security)' }

    # 步驟 8：讓 AI 知道怎麼用
    $agentsOk = (Test-Path 'AGENTS.md') -and ((Get-Content 'AGENTS.md' -Raw) -match 'pcx')
    "$(& $mark $agentsOk) 8. (選用) 在目前資料夾的 AGENTS.md 寫入 AI 用法 (pcx agents)"

    ''
    '日常操作：pcx <名稱> "<指令>"、pcx <名稱> -File 腳本、pcx put/get、pcx status、pcx list   (pcx help daily)'
    '想要一步步問答、代為執行：雙擊 WIZARD.cmd 開視窗精靈 (pcx gui)；文字版 pcx wizard (WIZARD-TEXT.cmd)'
    '用完收尾：pcx teardown <名稱> 移除某台；pcx uninstall -All -Yes 全部清乾淨          (pcx help remove)'
    '遇到 [errorRequest:代碼]：照「需要」處理後再繼續                                   (pcx help errors)'
    ''
    if ($script:wizNext) {
        "下一步: $($script:wizNext[0])"
        "  原因: $($script:wizNext[1])"
    } elseif (-not $agentsOk -and $h.Count) {
        '下一步: (選用) pcx agents，或直接開始使用 pcx <名稱> "<指令>"'
    } else {
        '設定已全部完成，可以直接使用 pcx <名稱> "<指令>"。'
    }
}

# ---------------------------------------------------------------------------
# pcx wizard：Windows 互動精靈。一步步詢問，代為執行 PC1 端的指令 (install / invite / add / harden / agents …)。
# 守則同 AI-GUIDE：不碰密碼與私鑰；PC2 的安裝由使用者自己在 PC2 做；會改變 PC2 的動作先確認；errorRequest 會停下說明。
# PC2 是 Ubuntu 時不走精靈，改用 pcx guide。
# ---------------------------------------------------------------------------
function Read-Answer([string]$prompt, [string]$default = '') {
    $p = if ($default) { "$prompt [$default]" } else { $prompt }
    if ([Console]::IsInputRedirected) { Write-Host -NoNewline "$p`: "; $v = [Console]::In.ReadLine(); Write-Host $v }
    else { $v = Read-Host $p }
    if ($null -eq $v) { Write-Host "`n(輸入已結束，精靈離開)"; exit 1 }
    $v = $v.Trim()
    if ($v -eq '' -and $default) { return $default }
    return $v
}
function Read-YesNo([string]$prompt, [bool]$default = $true) {
    $d = if ($default) { 'Y/n' } else { 'y/N' }
    while ($true) {
        $v = Read-Answer "$prompt ($d)"
        if ($v -eq '') { return $default }
        if ($v -match '^[yY]') { return $true }
        if ($v -match '^[nN]') { return $false }
    }
}
function Read-Menu([string]$title, [string[]]$items, [string]$default = '1') {
    Write-Host $title
    for ($i = 0; $i -lt $items.Count; $i++) { Write-Host ("  {0}) {1}" -f ($i + 1), $items[$i]) }
    while ($true) {
        $v = Read-Answer '請選擇' $default
        if ($v -match '^[qQ]$') { return 0 }
        if ($v -match '^\d+$' -and [int]$v -ge 1 -and [int]$v -le $items.Count) { return [int]$v }
        Write-Host "請輸入 1-$($items.Count)，或 q 離開。"
    }
}
# 以子行程執行 pcx 的某個功能 (沿用原本的程式路徑與錯誤處理)，畫面即時顯示；回傳結束碼，輸出存在 $script:WizOut
function Invoke-PcxStep([string[]]$argv) {
    Write-Host ("`n> pcx " + (($argv | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')) -ForegroundColor Cyan
    $lines = @(@() | & pwsh -NoProfile -File $PSCommandPath @argv 2>&1 | ForEach-Object { $s = "$_"; Write-Host $s; $s })
    $script:WizOut = $lines -join "`n"
    return $LASTEXITCODE
}
function Stop-OnErrorRequest([int]$code) {
    if ($code -eq 0) { return $false }
    if ($script:WizOut -match '\[errorRequest:') { Write-Host "`n上面的 [errorRequest] 說明了問題與需要你處理的事。處理完後可重新執行 pcx wizard。" -ForegroundColor Yellow }
    else { Write-Host "`n這一步失敗了 (結束碼 $code)，請看上方訊息。" -ForegroundColor Yellow }
    return $true
}
function Read-HostName([hashtable]$h) {
    while ($true) {
        $n = Read-Answer '幫這台 PC2 取個名稱 (英數字、- 、_)' 'pc2'
        if ($n -notmatch '^[A-Za-z0-9_-]+$' -or $n -in $Verbs) { Write-Host '名稱只能用英數字、- 、_，且不可與 pcx 的指令同名。'; continue }
        if ($h.ContainsKey($n) -and -not (Read-YesNo "$n 已經註冊過，要覆蓋嗎?" $false)) { continue }
        return $n
    }
}
# 防呆：這組 帳號@位址:埠 已經用別的名稱註冊過時，提示並回傳已存在的名稱
function Find-WizardDuplicate([string]$name, [string]$user, [string]$ip, [string]$port, [string]$jump) {
    $t = New-HostTarget $ip $user $port $jump
    $dup = @(Find-SameHost $t $name -SameUser)
    if (-not $dup.Count) { return $null }
    Write-Host "`n$(Format-Target $t) 已經註冊為 $($dup -join ', ')。同一台電腦不需要兩個名稱：之後對其中一個 teardown，另一個也會跟著失效。" -ForegroundColor Yellow
    return $dup[0]
}

function Start-WizardNewHost {
    $os = Read-Menu "`nPC2 是什麼系統?" @('Windows', 'Ubuntu')
    if ($os -eq 0) { return }
    if ($os -eq 2) {
        Write-Host "`nUbuntu 的 PC2 請照 pcx guide 的步驟進行 (每一步會告訴你下一個指令)："
        [void](Invoke-PcxStep @('guide'))
        Write-Host "`n完整說明: pcx help setup"
        return
    }
    $conn = Read-Menu "`nPC1 和 PC2 怎麼連線?" @(
        '同一個區網 (家裡/公司同一個路由器)',
        '網線直連 (兩台用網路線直接接)',
        'VPN (例如 Tailscale)',
        '指定來源網段 (例如 192.168.1.0/24)',
        '經跳板機',
        '雲端 VM，已經有 SSH 與 .pem 金鑰')
    if ($conn -eq 0) { return }
    $h = Get-Hosts

    if ($conn -eq 6) {
        $name = Read-HostName $h
        $user = Read-Answer '登入的使用者名稱' 'Administrator'
        $ip   = Read-Answer 'VM 的公網 IP 或網域'
        while (-not (Test-Path -LiteralPath ($pem = Read-Answer '.pem 私鑰檔的路徑'))) { Write-Host '找不到這個檔案，請再輸入一次。' }
        $port = Read-Answer 'SSH 埠' '22'
        if ($d = Find-WizardDuplicate $name $user $ip $port '') {
            if (Read-YesNo "直接沿用 $d (不另外建立 $name)?" $true) { Complete-WizardHost $d }
            return
        }
        if (Stop-OnErrorRequest (Invoke-PcxStep @('add', $name, "$user@$ip", '-Key', $pem, '-Port', $port))) { return }
        Complete-WizardHost $name
        return
    }

    $allow = switch ($conn) { 3 { '100.64.0.0/10' } 4 { $null } default { 'LocalSubnet' } }
    if ($conn -eq 3) { Write-Host 'VPN 預設允許 Tailscale 網段 100.64.0.0/10。'; if (-not (Read-YesNo '使用這個網段?' $true)) { $allow = $null } }
    while (-not $allow) {
        $v = Read-Answer '允許連入的來源網段 (CIDR，例如 192.168.1.0/24)'
        if ($v -match '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$') { $allow = $v } else { Write-Host '格式不對，請輸入像 192.168.1.0/24 的網段。' }
    }
    if ($conn -eq 2) { Write-Host "`n提醒：網線直連請先在兩台手動設定同網段的固定 IP (例如 192.168.50.1 / 192.168.50.2)。" }

    # 產生安裝資料夾 (若已產生過且 PC2 已安裝，可直接跳到註冊)
    $outName = 'pcx-pc2-windows'
    $kit = Join-Path (Get-Location) $outName
    $skipKit = (Test-Path $kit) -and (Test-Path $DefaultKey) -and (Read-YesNo "`n這裡已經有 $outName。PC2 已經用它安裝完成了嗎? (是 = 直接跳到註冊)" $false)
    if (-not $skipKit) {
        Write-Host "`n接下來會在 $(Get-Location) 產生資料夾 $outName (明文腳本 + PC1 的公鑰，不含私鑰)。來源限制: $allow"
        if (-not (Read-YesNo '產生安裝資料夾?' $true)) { return }
        if (Stop-OnErrorRequest (Invoke-PcxStep @('invite', 'windows', '-AllowFrom', $allow))) { return }
        if (Read-YesNo '要開啟檔案總管顯示這個資料夾嗎?' $true) { Start-Process explorer.exe "/select,`"$kit`"" }

        Write-Host "`n===== 請你到 PC2 操作 (這一步只能由你做) =====" -ForegroundColor Green
        Write-Host "  1. 把整個 $outName 資料夾複製到 PC2 (隨身碟、雲端硬碟皆可)"
        Write-Host '  2. 在 PC2 對 INSTALL.cmd 按右鍵，選「以系統管理員身分執行」'
        Write-Host '  3. 等畫面最後印出 IP，記下來'
        Write-Host '  (要登入的帳號必須是 PC2 的「管理員帳號」，否則之後無法做需要管理員的操作)'
        if (-not (Read-YesNo "`nPC2 安裝完成了嗎?" $true)) { Write-Host '完成後重新執行 pcx wizard，選「新增一台 PC2」，在同一個資料夾會問你是否直接跳到註冊。'; return }
    }

    $name = Read-HostName $h
    while ($true) {
        $user = Read-Answer 'PC2 的管理員帳號名稱'
        $ip   = Read-Answer 'PC2 畫面印出的 IP (或電腦名稱)'
        $argv = @('add', $name, "$user@$ip")
        $jump = ''
        if ($conn -eq 5) { $jump = Read-Answer '跳板機 (使用者@主機)'; $argv += @('-Jump', $jump) }
        $port = Read-Answer 'SSH 埠' '22'
        if ($port -ne '22') { $argv += @('-Port', $port) }
        if ($d = Find-WizardDuplicate $name $user $ip $port $jump) {
            if (Read-YesNo "直接沿用 $d (不另外建立 $name)?" $true) { Complete-WizardHost $d; return }
            if (-not (Read-YesNo '要重新輸入帳號/IP 嗎?' $true)) { return }
            continue
        }
        $code = Invoke-PcxStep $argv
        if ($code -eq 0) { break }
        [void](Stop-OnErrorRequest $code)
        if (-not (Read-YesNo '要修正後重新輸入帳號/IP 再試一次嗎?' $true)) { return }
    }
    Complete-WizardHost $name
}

# 註冊成功後：測試、harden、agents
function Complete-WizardHost([string]$name) {
    Write-Host "`n測試在 $name 上執行 hostname ..."
    if (Stop-OnErrorRequest (Invoke-PcxStep @($name, 'hostname'))) { return }
    $info = (Get-Hosts)[$name]
    if ($info.hardened) { Write-Host "`n$name 已經關閉密碼登入。" }
    elseif (-not $info.admin) { Write-Host "`n$name 這個帳號沒有管理員/sudo 權限，先略過「關閉密碼登入」。(pcx help admin)" }
    else {
        Write-Host "`n建議關閉 $name 的密碼登入，只留金鑰：會先確認金鑰可登入才動手，結束後再驗證一次。"
        if (Read-YesNo "現在關閉 $name 的密碼登入?" $true) { [void](Stop-OnErrorRequest (Invoke-PcxStep @('harden', $name))) }
        else { Write-Host "之後可執行: pcx harden $name" }
    }
    if (Read-YesNo "`n要在目前資料夾 ($(Get-Location)) 的 AGENTS.md 寫入給 AI 的用法嗎?" $false) { [void](Invoke-PcxStep @('agents')) }
    Write-Host "`n完成！之後可以這樣用：" -ForegroundColor Green
    Write-Host "  pcx $name `"Get-Service sshd`"        在 PC2 執行指令 (Windows 用 PowerShell 語法)"
    Write-Host "  pcx put $name .\a.zip C:/temp/a.zip  上傳；pcx get 下載"
    Write-Host "  pcx status                          檢查是否在線"
    Write-Host "  pcx teardown $name                  用完移除 PC2 的遠端存取"
}

function Select-WizardHost([hashtable]$h) {
    $names = @($h.Keys | Sort-Object)
    $tg = Get-HostTargets
    $i = Read-Menu "`n選一台電腦:" ($names | ForEach-Object { '{0}  ({1}, {2})' -f $_, $h[$_].os, $(if ($tg[$_]) { Format-Target $tg[$_] } else { '?' }) })
    if ($i -eq 0) { return $null }
    return $names[$i - 1]
}

function Start-Wizard {
    if (-not $IsWindows) { Write-Host '互動精靈只在 Windows 上使用；請改用 pcx guide。'; exit 1 }
    if ([Console]::IsInputRedirected -and -not $env:PCX_WIZARD_STDIN) {
        Write-Host '偵測到不是互動式終端機 (例如 AI 工具在執行)。互動精靈需要你親自回答問題；AI 請改用 pcx guide。'
        exit 1
    }
    Write-Host '==============================================' -ForegroundColor Green
    Write-Host ' pcx 互動精靈：讓這台電腦 (PC1) 操作另一台 PC2' -ForegroundColor Green
    Write-Host ' 隨時輸入 q 或按 Ctrl+C 離開。不會詢問或儲存任何密碼。' -ForegroundColor Green
    Write-Host '==============================================' -ForegroundColor Green

    # 環境
    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Write-ErrorRequest 'SSH_CLIENT_MISSING' '這台電腦找不到 ssh 指令 (OpenSSH 客戶端)。' '請安裝 OpenSSH 客戶端: 設定 > 應用程式 > 選用功能 > 新增功能 > OpenSSH 用戶端；安裝後重開終端機再執行精靈。'
        exit 1
    }
    # 安裝全域指令
    $shimOk = (Test-Path (Join-Path $env:APPDATA 'npm\pcx.cmd')) -or (Test-Path (Join-Path $PcxDir 'pcx.cmd'))
    if (-not ($shimOk -and (Test-Path (Join-Path $PcxDir 'pcx.ps1')))) {
        Write-Host "`n還沒安裝 pcx 全域指令 (安裝後任何資料夾都能直接打 pcx)。"
        if (Read-YesNo '現在安裝?' $true) { if (Stop-OnErrorRequest (Invoke-PcxStep @('install'))) { exit 1 } }
    }

    while ($true) {
        $h = Get-Hosts
        $items = @('新增一台 PC2 (完整流程)')
        if ($h.Count) { $items += @('檢查已註冊的電腦是否在線', '關閉某台的密碼登入 (harden)', '移除某台 PC2 的遠端存取 (teardown)', '只刪本機的註冊名稱，不動 PC2 (forget)') }
        $items += '顯示目前進度 (pcx guide)'
        $c = Read-Menu "`n要做什麼? (q 離開)" $items
        if ($c -eq 0) { Write-Host '再見。'; return }
        switch ($items[$c - 1]) {
            '新增一台 PC2 (完整流程)'      { Start-WizardNewHost }
            '檢查已註冊的電腦是否在線'      { [void](Invoke-PcxStep @('status')) }
            '關閉某台的密碼登入 (harden)'   {
                $n = Select-WizardHost $h
                if ($n -and (Read-YesNo "關閉 $n 的密碼登入 (只留金鑰)?" $true)) { [void](Stop-OnErrorRequest (Invoke-PcxStep @('harden', $n))) }
            }
            '移除某台 PC2 的遠端存取 (teardown)' {
                $n = Select-WizardHost $h
                if ($n) {
                    Write-Host "會移除 $n 上 pcx 的金鑰、防火牆規則與 SSH 設定 (依安裝前狀態還原)，並取消本機註冊。"
                    $tg = Get-HostTargets; $others = @(Find-SameHost $tg[$n] $n)
                    if ($others.Count) {
                        Write-Host "注意: $($others -join ', ') 也指向同一台主機，移除後 $($others -join ', ') 也會失效，並一併取消註冊。" -ForegroundColor Yellow
                        Write-Host "如果只是想刪掉多出來的名稱，請改選「只刪本機的註冊名稱，不動 PC2 (forget)」。"
                    }
                    if ((Read-Answer "確定請輸入電腦名稱 $n") -ceq $n) { [void](Stop-OnErrorRequest (Invoke-PcxStep @('teardown', $n, '-Yes'))) }
                    else { Write-Host '名稱不符，已取消。' }
                }
            }
            '只刪本機的註冊名稱，不動 PC2 (forget)' {
                $n = Select-WizardHost $h
                if ($n -and (Read-YesNo "只刪除 PC1 上 $n 的註冊紀錄 (不連到 PC2，PC2 的設定不變；MCP 登記也會一併刪除)?" $false)) { [void](Stop-OnErrorRequest (Invoke-PcxStep @('forget', $n, '-Yes'))) }
            }
            '顯示目前進度 (pcx guide)'      { [void](Invoke-PcxStep @('guide')) }
        }
    }
}

# ---- 未帶指令 / help / guide ----------------------------------------------
if (-not $Cmd -or $Cmd -eq 'help') {
    if ($A -and -not $GuideText.ContainsKey($A.ToLower())) {
        Write-Host "沒有這個主題: $A"; Write-Host "可用主題: $($GuideOrder -join ', ')"; exit 1
    }
    Show-Guide $A; exit 0
}
if ($Cmd -eq 'guide') { Show-Wizard $A; Write-VersionHint -Brief; exit 0 }
if ($Cmd -eq 'wizard') { Write-VersionHint; Start-Wizard; exit 0 }
if ($Cmd -eq 'gui') {
    # 視窗精靈：pcx-gui.ps1 以 dot-source 載入，沿用本檔的函式；步驟仍以子行程執行 pcx <功能>
    if (-not $IsWindows) { Write-Host '視窗精靈只在 Windows 上使用；請改用 pcx guide。'; exit 1 }
    if ([Console]::IsInputRedirected -and -not $env:PCX_WIZARD_STDIN) {
        Write-Host '偵測到不是互動式終端機 (例如 AI 工具在執行)。視窗精靈要由你親自操作；AI 請改用 pcx guide。'
        exit 1
    }
    $gui = Join-Path $PSScriptRoot 'pcx-gui.ps1'
    if (-not (Test-Path $gui)) { Write-Host "找不到 $gui。請到專案資料夾執行 pcx install 更新，或改用 pcx wizard (文字版)。"; exit 1 }
    $PcxSelf = $PSCommandPath
    try { . $gui }
    catch {
        # 視窗精靈由 WIZARD.cmd 以隱藏主控台啟動，錯誤要用對話框顯示，否則使用者什麼都看不到
        $msg = "視窗精靈無法啟動，可改用文字版精靈 (WIZARD-TEXT.cmd 或 pcx wizard)。`n`n$($_.Exception.Message)"
        Write-Host $msg
        try { Add-Type -AssemblyName System.Windows.Forms; [void][Windows.Forms.MessageBox]::Show($msg, 'pcx', 'OK', 'Error') } catch { }
        exit 1
    }
    exit 0
}

# ---- 非內建動詞 => 視為「pcx <名稱> "<指令>"」 -------------------------------
if ($Cmd -notin $Verbs) { $B = $A; $A = $Cmd; $Cmd = 'run' }

if ($Cmd -eq 'mcp' -and $A -eq 'run') { $script:ErrToStderr = $true }
if ($Cmd -in 'add', 'run', 'put', 'get', 'harden', 'status', 'clean', 'teardown') { Assert-Ssh }

switch ($Cmd) {

'install' {
    New-Item -ItemType Directory -Force -Path $PcxDir | Out-Null
    # 來源：執行中的 pcx.ps1 所在資料夾。若是透過全域指令 (~\.pcx 的副本) 執行，改用目前資料夾裡的 pcx.ps1 (例如 git pull 後的專案資料夾)
    $src = (Resolve-Path $PSScriptRoot).Path
    if ($src -eq (Resolve-Path $PcxDir).Path) {
        $here = (Get-Location).Path
        $remembered = Get-PcxSourceDir
        if ((Test-Path (Join-Path $here 'pcx.ps1')) -and $here -ne $src) { $src = $here }
        elseif ($remembered -and $remembered -ne $src) { $src = $remembered; Write-Host "使用上次安裝時記下的專案資料夾: $src" }
        else { Write-Warning "目前執行的是已安裝的副本 ($PcxDir)，沒有可更新的來源。要更新，請到專案資料夾執行 pcx install，或執行: pwsh -NoProfile -File <專案資料夾>\pcx.ps1 install" }
    }
    if ($src -ne (Resolve-Path $PcxDir).Path) {
        Copy-Item (Join-Path $src '*.ps1'), (Join-Path $src '*.sh'), (Join-Path $src 'WIZARD*.cmd') -Destination $PcxDir -Force
        # 記下來源：之後 pcx version / status / 視窗精靈會比對已安裝的副本與這個資料夾是否一致
        $gi = Get-PcxGitInfo $src
        [ordered]@{ path = $src; installed = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); branch = $(if ($gi) { $gi.Branch }); commit = $(if ($gi) { $gi.Commit }) } |
            ConvertTo-Json | Set-Content (Join-Path $PcxDir 'source.json') -Encoding utf8NoBOM
        # 版本檔：安裝的副本沒有 .git，pcx help / version / 視窗精靈從這裡讀版號；來源不是 git 資料夾時寫入空值 (顯示「未知」)
        [ordered]@{ commit = $(if ($gi -and $gi.Commit) { $gi.Commit }); tag = $(if ($gi) { $gi.Tag }); dirty = $(if ($gi) { $gi.Dirty } else { $false })
            branch = $(if ($gi) { $gi.Branch }); installed = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') } |
            ConvertTo-Json | Set-Content (Join-Path $PcxDir $PcxVersionFile) -Encoding utf8NoBOM
        Write-Host "已從 $src 複製最新版到 $PcxDir (版本 $(Format-PcxVersion (Get-PcxVersion $PcxDir))$(if ($gi) { "，分支 $($gi.Branch)" }))"
        if ($gi -and $gi.Branch -ne 'main') { Write-Warning "專案資料夾目前在分支 $($gi.Branch)，不是 main；安裝的是這個分支的版本。" }
        if ($gi -and $gi.Behind) { Write-Warning "專案資料夾比本機記錄的 origin/main 落後 $($gi.Behind) 個提交；要最新版請先 git pull 再 pcx install。" }
    }
    $npm = Join-Path $env:APPDATA 'npm'
    if (($env:Path -split ';') -contains $npm -and (Test-Path $npm)) { $shimDir = $npm } else { $shimDir = $PcxDir }
    $shim = "@echo off`r`npwsh -NoProfile -File `"%USERPROFILE%\.pcx\pcx.ps1`" %*"
    Set-Content (Join-Path $shimDir 'pcx.cmd') $shim -Encoding ascii
    # PowerShell 會優先使用同資料夾的 pcx.ps1。cmd 的 %* 遇到換行就截斷參數，多行指令會只剩第一行，
    # 所以從 PowerShell 呼叫時改走這個 .ps1 入口，參數原樣傳入。
    $psShim = @'
if ($PSVersionTable.PSVersion.Major -ge 7) { & "$HOME\.pcx\pcx.ps1" @args }
else { pwsh -NoProfile -File "$HOME\.pcx\pcx.ps1" @args }
exit $LASTEXITCODE
'@
    # shimDir 是 ~\.pcx 時，那裡的 pcx.ps1 就是本體，PowerShell 會直接用它，不可覆蓋
    if ($shimDir -ne $PcxDir) { Set-Content (Join-Path $shimDir 'pcx.ps1') $psShim -Encoding utf8BOM }
    if ($shimDir -eq $PcxDir) {
        $up = [Environment]::GetEnvironmentVariable('Path', 'User')
        if (($up -split ';') -notcontains $PcxDir) { [Environment]::SetEnvironmentVariable('Path', "$up;$PcxDir", 'User') }
    }
    Write-Host "已安裝。重新開啟終端機後，可在任何位置使用: pcx help"
}

'invite' {
    $os = $A
    if ($os -notin 'windows', 'ubuntu') { throw '用法: pcx invite windows|ubuntu [-AllowFrom ...] [-DisablePassword] [-UpgradeServer] [-PasswordlessSudo] [-Out 名稱]' }
    Ensure-Key
    Write-VersionHint -ForInvite
    $pub = (Get-Content "$DefaultKey.pub" -Raw).Trim()
    foreach ($a in @($AllowFrom -split '\s*,\s*' | Where-Object { $_ })) {
        if ($a -notin 'LocalSubnet', 'Any' -and $a -notmatch '^[0-9A-Fa-f:.]+(/\d{1,3})?$') {
            Write-ErrorRequest 'INVALID_ALLOW_FROM' "來源限制格式不正確: $a" '請用 LocalSubnet、Any，或 IP / CIDR 網段 (例如 192.168.1.0/24)，多個以逗號分隔。'
            exit 1
        }
    }
    if ($AllowFrom -eq 'Any') { Write-Warning 'AllowFrom=Any 會讓任何來源都連得到 22 埠。請確認雲端安全群組已限制來源，或改用 VPN。' }
    if ($PasswordlessSudo -and $os -eq 'windows') { Write-Warning '-PasswordlessSudo 只對 Ubuntu 有效，已忽略。' }
    if ($PasswordlessSudo -and $os -eq 'ubuntu') { Write-Warning '-PasswordlessSudo 會讓持有 PC1 金鑰的人在 PC2 取得完整 root 權限，不需密碼。' }

    if (-not $SingleFile) {
        # 預設：明文資料夾 (腳本原樣放入，沒有任何編碼或混淆，防毒與人都看得懂)
        if (-not $Out) { $Out = "pcx-pc2-$os" }
        $dir = Join-Path (Get-Location) $Out
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $utf8 = New-Object Text.UTF8Encoding $false
        [IO.File]::WriteAllText((Join-Path $dir 'pcx.pub'), "$pub`n", $utf8)
        if ($os -eq 'windows') {
            # PC2 用的是 Windows PowerShell 5.1：無 BOM 的 UTF-8 會被當成 ANSI (cp950) 讀取，中文吃掉引號導致語法錯誤，所以一律寫成 UTF-8 with BOM
            $bom = New-Object Text.UTF8Encoding $true
            foreach ($f in 'setup-remote.ps1', 'remove-remote.ps1', 'repair-remote.ps1') {
                [IO.File]::WriteAllText((Join-Path $dir $f), (Get-Content (Join-Path $PSScriptRoot $f) -Raw -Encoding utf8), $bom)
            }
            # PC2 預設視為離線：內附 OpenSSH Server 安裝檔與其 SHA256，PC2 不需要連 Windows Update
            Get-ChildItem $dir -Filter 'OpenSSH-*.msi' -ErrorAction SilentlyContinue | Remove-Item -Force
            Remove-Item (Join-Path $dir 'openssh-msi.sha256') -Force -ErrorAction SilentlyContinue
            if (-not $NoBundle -and -not $SkipInstall) {
                $msi = Get-OpenSshMsi $Arch
                Copy-Item -LiteralPath $msi.Path (Join-Path $dir $msi.Name) -Force
                [IO.File]::WriteAllText((Join-Path $dir 'openssh-msi.sha256'), "$($msi.Sha256)  $($msi.Name)`n", $utf8)
            }
            $flag = if ($DisablePassword) { ' -DisablePasswordLogin' } else { '' }
            if ($SkipInstall) { $flag += ' -SkipInstall' } elseif (-not $NoBundle) { $flag += ' -Offline' }
            $bat = @'
@echo off
chcp 65001 >nul
net session >nul 2>&1
if errorlevel 1 (
  echo 需要系統管理員權限，正在要求提升權限 ^(請在 UAC 視窗按「是」^)...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" >nul 2>&1
  if errorlevel 1 (
    echo 無法提升權限。請按 Win+X 開啟「終端機 ^(系統管理員^)」，cd 到這個資料夾後執行 .\%~nx0
    pause
  )
  exit /b
)
@@CMD@@
pause
'@
            $inst = $bat.Replace('@@CMD@@', 'powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-remote.ps1" -PublicKey "%~dp0pcx.pub" -AllowFrom "' + $AllowFrom + '"' + $flag)
            $rem  = $bat.Replace('@@CMD@@', 'powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0remove-remote.ps1"')
            # REPAIR.cmd：在 PC2 本機診斷並修復 (自動修復 / 移除並重裝 OpenSSH)，參數與 INSTALL.cmd 相同，重裝時沿用
            $offFlag = if (-not $NoBundle -and -not $SkipInstall) { ' -Offline' } else { '' }
            $rep  = $bat.Replace('@@CMD@@', 'powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0repair-remote.ps1" -PublicKey "%~dp0pcx.pub" -AllowFrom "' + $AllowFrom + '"' + $offFlag)
            [IO.File]::WriteAllText((Join-Path $dir 'INSTALL.cmd'), (($inst -replace "`r?`n", "`r`n")), $utf8)
            [IO.File]::WriteAllText((Join-Path $dir 'REMOVE.cmd'),  (($rem  -replace "`r?`n", "`r`n")), $utf8)
            [IO.File]::WriteAllText((Join-Path $dir 'REPAIR.cmd'),  (($rep  -replace "`r?`n", "`r`n")), $utf8)
            $how = '在 PC2 對 INSTALL.cmd 按右鍵「以系統管理員身分執行」；要移除就執行 REMOVE.cmd；連不上時執行 REPAIR.cmd 診斷與修復。'
        } else {
            foreach ($f in 'setup-remote.sh', 'remove-remote.sh') {
                [IO.File]::WriteAllText((Join-Path $dir $f), ((Get-Content (Join-Path $PSScriptRoot $f) -Raw) -replace "`r`n", "`n"), $utf8)
            }
            $flag = if ($DisablePassword) { '--no-password' } else { '' }
            if ($UpgradeServer) { $flag += ' --upgrade' }
            if ($PasswordlessSudo) { $flag += ' --sudo-nopasswd' }
            $instSh = "#!/usr/bin/env bash`ncd `"`$(dirname `"`$0`")`"`nsudo env ALLOW_FROM='$AllowFrom' bash ./setup-remote.sh ./pcx.pub $flag`n"
            $remSh  = "#!/usr/bin/env bash`ncd `"`$(dirname `"`$0`")`"`nsudo bash ./remove-remote.sh`n"
            [IO.File]::WriteAllText((Join-Path $dir 'install.sh'), $instSh, $utf8)
            [IO.File]::WriteAllText((Join-Path $dir 'remove.sh'),  $remSh,  $utf8)
            $how = '在 PC2 執行: bash install.sh；要移除就執行: bash remove.sh。'
        }
        $pwLine = if ($DisablePassword) { '已關閉密碼登入，只能用金鑰登入' } else { '密碼登入維持原樣；確認金鑰可用後，在 PC1 執行 pcx harden <名稱> 再關閉密碼登入' }
        $sudoLine = if ($PasswordlessSudo -and $os -eq 'ubuntu') { "`n  4. 授權此帳號免密碼 sudo (等同 root)；移除時會一併撤銷" }
                    elseif ($os -eq 'windows') { "`n  4. 本機管理員帳號：設定 LocalAccountTokenFilterPolicy=1，讓 SSH 登入取得完整管理員權限 (也適用 SMB/WinRM 等遠端登入；移除時還原原值)" } else { '' }
        $sshdLine = if ($os -eq 'ubuntu' -and $AllowFrom -notmatch '(^|,)\s*Any\s*(,|$)') { "`n  5. sshd 設定：不在允許來源的連線一律不接受密碼登入 (即使 ufw 沒啟用也有效)；移除時還原" } else { '' }
        $bundleNote = if ($os -eq 'windows' -and $SkipInstall) { ' (略過：這台電腦須已裝好 OpenSSH Server，只做下面的設定)' } elseif ($os -eq 'windows' -and -not $NoBundle) { " (若尚未安裝：使用資料夾內附的 Microsoft 官方 OpenSSH 安裝檔 $($msi.Name)，先比對 openssh-msi.sha256 再安裝，不需要網路)" } elseif ($os -eq 'windows') { ' (若尚未安裝：從 Windows Update 下載，PC2 需要能上網)' } else { '' }
        $logLine = if ($os -eq 'windows') { "`n安裝記錄: 每次執行 INSTALL.cmd 都會在這個資料夾留下 pcx-install-日期時間.log (畫面輸出 + 環境與失敗時的診斷資訊，只存在本機)。安裝有問題時，把這個檔案傳給 PC1 判斷。" } else { '' }
        $repairLine = if ($os -eq 'windows') { "連不上時 (例如 sshd 服務停了、服務登記不見了、防火牆規則被停用或網路被設成公用): 對 REPAIR.cmd 按右鍵「以系統管理員身分執行」。它會先診斷 (不改任何東西)，再讓你選「自動修復」或「移除並重裝 OpenSSH」(設定資料夾只改名備份、需輸入 YES 確認，絕不使用 sc.exe delete)。" } else { '' }
        $stamp = (Get-FileHash (Join-Path $PSScriptRoot 'pcx.ps1')).Hash.Substring(0, 8).ToLower()
        $readme = @"
這個資料夾是由 pcx 產生，用來讓另一台電腦 (PC1) 透過 SSH 管理這台電腦。內容全部是明文，可直接用文字編輯器檢視。

會做的事:
  1. 安裝並啟動 OpenSSH Server$bundleNote
  2. 防火牆只允許指定來源連入 22 埠 (來源: $AllowFrom；Ubuntu 需 ufw 已啟用)
  3. 把 pcx.pub (PC1 的公鑰) 加入授權金鑰，並加上 from= (只接受來自上述來源的連線；LocalSubnet 代表私有網段) 與 restrict (關閉轉發)；$pwLine$sudoLine$sshdLine
不會做的事: 不連到任何網路伺服器、不收集資料、不安裝其他程式。

使用: $how
移除會依安裝前的狀態還原所有變更。$logLine
$repairLine
(pcx 版本 $stamp，產生於 $(Get-Date -Format 'yyyy-MM-dd HH:mm'))
"@
        [IO.File]::WriteAllText((Join-Path $dir 'README.txt'), $readme, $utf8)
        $Out = $dir
        $how2 = $how
    } elseif ($os -eq 'windows') {
        Write-Warning '-SingleFile 不內附 OpenSSH 安裝檔：PC2 必須已裝好 OpenSSH Server 或能連 Windows Update。離線 PC2 請改用資料夾模式 (不加 -SingleFile)。'
        $strip = { param($p) [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(((Get-Content (Join-Path $PSScriptRoot $p) -Raw) -replace '(?m)^#Requires.*\r?\n', ''))) }
        $b64  = & $strip 'setup-remote.ps1'
        $rm64 = & $strip 'remove-remote.ps1'
        $flag = if ($DisablePassword) { ' -DisablePasswordLogin' } else { '' }
        $tpl = @'
#Requires -RunAsAdministrator
# 由 pcx invite 產生。以「系統管理員 PowerShell」執行:
#   安裝: .\檔名.ps1        一鍵移除: .\檔名.ps1 -Remove
param([switch]$Remove)
if ($Remove) {
    $r = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('@@RM64@@'))
    & ([scriptblock]::Create($r))
    Remove-Item -LiteralPath $PSCommandPath -Force
} else {
    $s = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('@@B64@@'))
    & ([scriptblock]::Create($s)) -PublicKey '@@KEY@@' -AllowFrom '@@ALLOW@@'@@FLAG@@
}
'@
        $content = $tpl.Replace('@@B64@@', $b64).Replace('@@RM64@@', $rm64).Replace('@@KEY@@', $pub).Replace('@@ALLOW@@', $AllowFrom).Replace('@@FLAG@@', $flag)
        if (-not $Out) { $Out = 'pcx-setup-windows.ps1' }
        Set-Content -LiteralPath $Out $content -Encoding utf8BOM   # Windows PowerShell 5.1 需要 BOM
    } else {
        $b64  = ConvertTo-B64 (Join-Path $PSScriptRoot 'setup-remote.sh') -Lf
        $rm64 = ConvertTo-B64 (Join-Path $PSScriptRoot 'remove-remote.sh') -Lf
        $flag = if ($DisablePassword) { '--no-password' } else { '' }
        if ($UpgradeServer) { $flag += ' --upgrade' }
        if ($PasswordlessSudo) { $flag += ' --sudo-nopasswd' }
        $tpl = @'
#!/usr/bin/env bash
# 由 pcx invite 產生。  安裝: bash 檔名      一鍵移除: bash 檔名 remove
set -e
tmp="$(mktemp)"
if [ "${1:-}" = "remove" ]; then
base64 -d > "$tmp" <<'B64R'
@@RM64@@
B64R
  sudo bash "$tmp"; rm -f "$tmp" "$0"; exit 0
fi
base64 -d > "$tmp" <<'B64'
@@B64@@
B64
sudo env ALLOW_FROM='@@ALLOW@@' bash "$tmp" '@@KEY@@' @@FLAG@@
rm -f "$tmp"
'@
        $content = ($tpl -replace "`r`n", "`n").Replace('@@B64@@', $b64).Replace('@@RM64@@', $rm64).Replace('@@KEY@@', $pub).Replace('@@ALLOW@@', $AllowFrom).Replace('@@FLAG@@', $flag)
        if (-not $Out) { $Out = 'pcx-setup-ubuntu.sh' }
        [IO.File]::WriteAllText((Join-Path (Get-Location) $Out), $content, (New-Object Text.UTF8Encoding $false))
    }
    Write-Host "已產生: $Out"
    if (-not $SingleFile) { Write-Host "把整個資料夾複製到 PC2 (隨身碟、雲端硬碟、scp 皆可)。$how2" }
    else { Write-Host '把這個檔案複製到 PC2 (隨身碟、雲端硬碟、scp 皆可)，執行方式見檔案開頭註解。' }
    Write-Host '執行後會印出 IP。接著在 PC1: pcx add <名稱> <user@IP>；確認可連線後建議執行 pcx harden <名稱> 關閉密碼登入。'
}

'add' {
    $name = $A; $target = $B
    if (-not $name -or -not $target) { throw '用法: pcx add <名稱> <user@主機> [-Port 22] [-Key 私鑰] [-Jump user@跳板機|已註冊的名稱] [-HostKey SHA256:...]' }
    if ($name -notmatch '^[A-Za-z0-9_-]+$' -or $name -in $Verbs) { throw "名稱只能用英數字、- 、_，且不可與指令同名: $name" }

    if ($target -match '^(.+)@(.+)$') { $user = $Matches[1]; $hostName = $Matches[2] } else { $user = $null; $hostName = $target }

    # 防呆：同一台 (位址 + 埠 + 帳號 + 跳板機) 已經用別的名稱註冊過，就不再多建一個名稱
    $newT = New-HostTarget $hostName $user $Port $Jump
    $dup = @(Find-SameHost $newT $name -SameUser)
    if ($dup.Count -and -not $Force) {
        Write-ErrorRequest 'DUPLICATE_HOST' "$(Format-Target $newT) 已經註冊為 $($dup -join ', ')，不需要再用 $name 註冊一次。同一台電腦有兩個名稱時，對其中一個執行 pcx teardown 會移除整台的遠端存取，另一個名稱也會跟著失效。" "請直接使用 pcx $($dup[0]) `"<指令>`"。想改名請先 pcx forget $($dup[0])，再 pcx add $name $target；確定要兩個名稱並存才加 -Force。"
        exit 1
    }
    $same = @(Find-SameHost $newT $name)
    if ($same.Count) {
        Write-Host "提醒: $($same -join ', ') 也指向同一台主機 ($($newT.host))。對其中任何一個執行 pcx teardown，都會移除這台主機的遠端存取，其他名稱也會失效。" -ForegroundColor Yellow
    }

    if ($Key) { $idFile = (Resolve-Path $Key).Path } else { Ensure-Key; $idFile = $DefaultKey }
    # ProxyJump 連到跳板機時只套用跳板機自己的 ssh 設定，不會用這裡的 -Key
    if ($Jump -and $Key -and -not (Get-Hosts).ContainsKey($Jump)) {
        Write-Host "提醒: 連到跳板機 $Jump 時不會使用 -Key 指定的私鑰 (只用於最後的目標主機)。若跳板機也需要這把金鑰，請先 pcx add bastion <帳號>@<跳板機> -Key <私鑰> 註冊跳板機，再用 -Jump bastion。" -ForegroundColor Yellow
    }

    # -HostKey：先讀主機公開的金鑰、比對使用者從雲端主控台取得的指紋，相符才寫入 known_hosts 並要求嚴格比對；
    # 沒給時沿用 accept-new (第一次連線自動記下，之後變了就拒絕)
    $knownHosts = Join-Path $SshDir 'known_hosts'
    $hostSpec = if ($Port -ne 22) { "[$hostName]:$Port" } else { $hostName }
    $verified = @()
    if ($HostKey) {
        if ($Jump) { throw '-HostKey 目前不能和 -Jump 一起使用 (PC1 無法直接讀取跳板機後方主機的金鑰)。請不加 -HostKey 註冊，再到跳板機上用 ssh-keygen -lf 確認目標主機的指紋。' }
        $want = ($HostKey.Trim() -replace '^SHA256:', '').TrimEnd('=')
        if ($want -notmatch '^[A-Za-z0-9+/]{20,}$') { throw "-HostKey 格式不正確: $HostKey (應為 SHA256:xxxx，例如雲端主控台或 ssh-keygen -lf 顯示的指紋)" }
        New-Item -ItemType Directory -Force -Path $SshDir | Out-Null
        $scanned = @(Get-HostKeyScan $hostName $Port)
        if (-not $scanned.Count) {
            Write-ErrorRequest 'HOSTKEY_SCAN_FAILED' "讀不到 $hostSpec 的主機金鑰 (連不上，或那個埠不是 sshd)，無法比對 -HostKey。" '請確認位址、埠號與雲端安全群組允許 PC1 的公網 IP 後重試。'
            exit 1
        }
        $seen = @()
        foreach ($line in $scanned) {
            $fp = Get-KeyFingerprint $line
            if (-not $fp) { continue }
            $seen += "$fp ($(@($line -split '\s+')[1]))"
            if (($fp -replace '^SHA256:', '').TrimEnd('=') -ceq $want) { $verified += $line }
        }
        if (-not $verified.Count) {
            Write-ErrorRequest 'HOSTKEY_MISMATCH' "$hostSpec 提供的主機金鑰指紋與 -HostKey 不符，可能連到了冒充的主機 (或指紋抄錯、主機已重建)。主機提供的指紋: $($seen -join '、')" '請到雲端主控台 (或主機的開機記錄) 重新確認指紋；確認無誤前不要連線。沒有註冊、也沒有寫入 known_hosts。'
            exit 1
        }
        Write-Host "主機金鑰指紋相符: SHA256:$want"
    }


    $lines = @("# >>> pcx $name >>>", "Host $name", "    HostName $hostName")
    if ($user) { $lines += "    User $user" }
    $lines += "    Port $Port", "    IdentityFile `"$($idFile -replace '\\', '/')`"", '    IdentitiesOnly yes',
              "    StrictHostKeyChecking $(if ($verified.Count) { 'yes' } else { 'accept-new' })", '    ServerAliveInterval 15'
    if ($Jump) { $lines += "    ProxyJump $Jump" }
    $lines += "# <<< pcx $name <<<"

    New-Item -ItemType Directory -Force -Path $SshDir | Out-Null
    if (-not (Test-Path $SshConfig)) { New-Item -ItemType File -Path $SshConfig | Out-Null }
    # 重新註冊同名電腦但這次連不上時，要把原本 (可能仍有效) 的連線設定放回去，不能讓一次失敗的 add 把舊註冊弄壞
    $oldBlock = $null
    $cfgTxt = Get-Content $SshConfig -Raw
    if ($cfgTxt -and $cfgTxt -match "(?ms)^# >>> pcx $([regex]::Escape($name)) >>>.*?^# <<< pcx $([regex]::Escape($name)) <<<") { $oldBlock = $Matches[0] }
    Remove-ConfigBlock $name
    $existing = Get-Content $SshConfig -Raw
    if ($existing -and -not $existing.EndsWith("`n")) { Add-Content $SshConfig '' }
    Add-Content $SshConfig ($lines -join "`n")
    if ($verified.Count) {
        # 舊紀錄 (例如主機重建前) 先移除，再寫入剛驗證過的金鑰
        if (Test-Path $knownHosts) { & ssh-keygen -R $hostSpec -f $knownHosts *> $null }
        $kh = @($verified | ForEach-Object { $p = @($_ -split '\s+'); "$hostSpec $($p[1]) $($p[2])" })
        $existing = if (Test-Path $knownHosts) { Get-Content $knownHosts -Raw } else { '' }
        if ($existing -and -not $existing.EndsWith("`n")) { Add-Content $knownHosts '' }
        Add-Content $knownHosts ($kh -join "`n")
    }

    Write-Host "測試連線到 $target ..."
    $r = Invoke-Capture -CmdArgs (@(Get-SshOpts) + @('-T', $name, 'uname -s')) -TimeoutSec ($Timeout + 15)
    $text = $r.Out + $r.Err
    if ($r.Code -eq 255 -or $r.TimedOut) {
        Remove-ConfigBlock $name
        if ($oldBlock) {
            $existing = Get-Content $SshConfig -Raw
            if ($existing -and -not $existing.EndsWith("`n")) { Add-Content $SshConfig '' }
            Add-Content $SshConfig $oldBlock
        }
        Write-Host $text.Trim()
        if (-not (Write-SshErrorRequest $text $name)) {
            Write-ErrorRequest 'CONNECT_FAILED' "連線到 $target 失敗，原因不在已知的清單內 (見上方 ssh 訊息)。" '請把上方訊息交給可協助的人判斷，或確認 PC2 的 SSH 設定與網路。'
        }
        if ((Get-Hosts).ContainsKey($name)) { Write-Host "$name 原本的註冊沒有變動 (這次連線失敗，沒有覆蓋)。" }
        $probe = New-HostTarget $hostName $user $Port $Jump
        if (-not $Jump) {
            $ips = @(Resolve-PcxAddr $hostName)
            if ($ips.Count) {
                $tcp = Test-TcpPort $ips[0] $Port
                $pub = -not (Test-PrivateAddr $ips[0])
                $msg = if ($pub -and $tcp -eq 'refused') {
                    "[diag:PORT_CLOSED] $($ips[0]) 在線，但 $Port 埠沒有程式在等待連線：sshd 沒有執行，或埠號不對 (請確認 -Port)。"
                } elseif ($pub -and $tcp -eq 'timeout') {
                    "[diag:PORT_FILTERED_OR_OFFLINE] $($ips[0]):$Port 沒有回應：雲端安全群組/防火牆沒有允許 PC1 目前的公網 IP、主機已停止，或位址/埠號不對。請到雲端主控台確認。"
                } else { switch ($tcp) {
                    'refused' { "[diag:PORT_CLOSED] $($ips[0]) 在線，但 $Port 埠沒有程式在等待連線 (sshd 沒有執行或服務登記不見了)。請在 PC2 執行 REPAIR.cmd。" }
                    'timeout' { "[diag:PORT_FILTERED_OR_OFFLINE] $($ips[0]):$Port 沒有回應：PC2 關機/IP 不對，或 PC2 防火牆擋下 (規則被停用、網路被設成「公用」、來源限制)。PC2 開著的話請在 PC2 執行 REPAIR.cmd 診斷。" }
                    default { $null }
                } }
                if ($msg) { Write-Host $msg }
            }
        }
        exit 1
    }
    $os = if ($r.Code -eq 0 -and $text -match 'Linux') { 'linux' } else { 'windows' }

    # 管理員 / sudo 檢查
    # 注意：不可用 $a 當變數名稱。PowerShell 變數不分大小寫，$a 就是腳本參數 [string]$A，
    # 指派物件會被轉成字串，.Out 永遠是空的，結果一律判定為「沒有」。
    if ($os -eq 'linux') {
        $adm = Invoke-Capture -CmdArgs (@(Get-SshOpts) + @('-T', $name, 'sudo -n true 2>&1 && echo PCX_SUDO_OK')) -TimeoutSec 30
        $isAdmin = ($adm.Out -match 'PCX_SUDO_OK')
    } else {
        $adm = Invoke-Capture -CmdArgs (@(Get-SshOpts) + @('-T', $name, 'whoami /groups')) -TimeoutSec 30
        # 用 SID 判斷，不受語系影響：S-1-5-32-544 = Administrators，S-1-16-12288 = 高完整性 (已提升)
        $isAdmin = ($adm.Out -match 'S-1-5-32-544') -and ($adm.Out -match 'S-1-16-12288')
    }
    # 記下電腦名稱與 MAC：之後 IP 變了，pcx status / doctor 可以靠它們找到新 IP
    $computer = $null; $mac = $null
    $hn = Invoke-Capture -CmdArgs (@(Get-SshOpts) + @('-T', $name, 'hostname')) -TimeoutSec 30
    if ($hn.Code -eq 0) { $computer = @(($hn.Out -split '\r?\n') | Where-Object { $_ -match '^[A-Za-z0-9][A-Za-z0-9.-]*$' })[-1] }
    if (-not $Jump) { $ip0 = @(Resolve-PcxAddr $hostName)[0]; if ($ip0) { $nb = Get-PcxNeighbor $ip0; if ($nb) { $mac = $nb.Mac } } }
    # 重新註冊同名電腦時保留它的 MCP 登記
    $h = Get-Hosts; $prev = $h[$name]
    $h[$name] = @{ os = $os; admin = [bool]$isAdmin; addr = $hostName; user = "$user"; port = "$Port" }
    if ($computer) { $h[$name].computer = $computer }
    if ($mac) { $h[$name].mac = $mac }    if ($prev -and $prev.mcp -and $prev.mcp.Count) { $h[$name].mcp = $prev.mcp; Write-Host "保留 $name 原有的 MCP 登記: $(@($prev.mcp.Keys | Sort-Object) -join ', ')" }
    Save-Hosts $h
    Write-Host "連線成功 ($os，管理員權限: $(if ($isAdmin) { '有' } else { '沒有' }))。現在可執行: pcx $name `"hostname`""
    # 公網主機沒有用 -HostKey 驗證時，印出第一次連線自動記下的指紋，請使用者和雲端主控台比對
    $isPublic = (-not $Jump) -and [bool](@(Resolve-PcxAddr $hostName) | Where-Object { -not (Test-PrivateAddr $_) })
    if (-not $verified.Count -and $isPublic -and (Test-Path $knownHosts)) {
        $fps = @(& ssh-keygen -l -F $hostSpec -f $knownHosts 2>$null | Where-Object { $_ -match 'SHA256:' } | ForEach-Object { if ($_ -match '(SHA256:\S+).*\((\w+)\)\s*$') { "$($Matches[1]) ($($Matches[2]))" } else { $_ } })
        if ($fps.Count) {
            Write-Host "[hint:HOSTKEY_TOFU] $hostName 是公網位址，第一次連線時已自動信任它的主機金鑰: $($fps -join '、')"
            Write-Host "  請和雲端主控台 (或主機的開機記錄) 顯示的指紋比對；不同就可能連到了冒充的主機，請立刻 pcx forget $name。下次可加 -HostKey SHA256:... 先驗證再連線。"
        }
    }
    if ($os -eq 'linux' -and $isAdmin -and $isPublic) {
        Write-Host "提醒: $name 的這個帳號有免密碼 sudo，透過 pcx 操作等同 root (雲端映像檔的預設帳號多半如此)。若只需要一般操作，建議在主機上另建權限較低的帳號給 pcx 使用。"
    }
    if (-not $isAdmin) {
        if ($os -eq 'linux') {
            Write-ErrorRequest 'NO_ADMIN' "$name 上這個帳號沒有『免密碼 sudo』，需要 root 的操作 (安裝套件、重啟服務、pcx harden/teardown) 會失敗。" '若需要，請讓 PC2 設定免密碼 sudo (重新產生安裝資料夾時加 -PasswordlessSudo，等同給予 root 權限)；不需要 root 的操作可以照常使用。'
        } else {
            Write-ErrorRequest 'NO_ADMIN' "$name 上這個帳號沒有管理員(已提升)權限，改設定、裝服務、pcx harden/teardown 會失敗。SSH 無法跳出 UAC 提示。" '若需要管理員操作：(1) 若這個帳號是 PC2 的管理員，請用最新版 pcx invite 產生的安裝資料夾在 PC2 重新執行 INSTALL.cmd (會設定 LocalAccountTokenFilterPolicy)，再重新 pcx add；(2) 否則改用 PC2 上的管理員帳號重新註冊 (pcx add <名稱> <管理員帳號>@<IP>)。'
        }
    }
}

'run' {
    $name = $A; $command = $B
    $info = Assert-Host $name
    if (-not $command -and -not $File) { throw '用法: pcx <名稱> "<指令>"  或  pcx <名稱> -File script' }
    $o = @(Get-SshOpts) + @('-T', $name)
    # 腳本走 stdin。Windows：由 PC2 的預設 shell (pcx 安裝時設為 PowerShell) 讀完整段 stdin，
    # 當成一個腳本區塊執行。這樣跨行的 if/foreach 區塊與 exit N 的結束碼都正確；
    # 舊做法 powershell -Command - 是逐行讀取，跨行區塊會不執行，結束碼也會遺失。
    $remote = if ($info.os -eq 'linux') { 'bash -s' } else { Get-WinStdinRemote }
    if ($File) {
        $r = Invoke-Capture -CmdArgs ($o + @($remote)) -StdIn (Get-Content -LiteralPath $File -Raw)
    } elseif ($command -match '[\r\n]') {
        # 多行指令當成 ssh 參數時，Windows OpenSSH 只會執行第一行，其餘被靜默丟掉；改走 stdin
        $r = Invoke-Capture -CmdArgs ($o + @($remote)) -StdIn $command
    } else {
        $r = Invoke-Capture -CmdArgs ($o + @($command))
    }
    exit (Show-Result $r $name $info)
}

'put' {
    $info = Assert-Host $A
    if (-not $B -or -not $C) { throw '用法: pcx put <名稱> <本機路徑> <遠端路徑>' }
    $r = Invoke-Capture -Exe 'scp' -CmdArgs (@('-r') + @(Get-SshOpts) + @($B, "${A}:$C"))
    exit (Show-Result $r $A $info)
}

'get' {
    $info = Assert-Host $A
    if (-not $B -or -not $C) { throw '用法: pcx get <名稱> <遠端路徑> <本機路徑>' }
    $r = Invoke-Capture -Exe 'scp' -CmdArgs (@('-r') + @(Get-SshOpts) + @("${A}:$B", $C))
    exit (Show-Result $r $A $info)
}

'harden' {
    $name = $A
    if (-not $name) { throw '用法: pcx harden <名稱>' }
    $info = Assert-Host $name
    $o = @(Get-SshOpts) + @('-T', $name)
    # 先確認金鑰登入確實可用，避免關掉密碼後鎖死自己
    $pre = Invoke-Capture -CmdArgs ($o + @('echo pcx-ok')) -TimeoutSec ($Timeout + 15)
    if ($pre.Code -ne 0 -or $pre.Out -notmatch 'pcx-ok') {
        Write-Host ($pre.Out + $pre.Err).Trim()
        if (-not (Write-SshErrorRequest ($pre.Out + $pre.Err) $name)) {
            Write-ErrorRequest 'HARDEN_PRECHECK_FAILED' "無法用金鑰登入 $name，所以不會關閉密碼登入 (否則可能把自己鎖在外面)。" '請先讓金鑰登入正常 (pcx status 可檢測)，再重試 pcx harden。'
        }
        exit 1
    }
    if ($info.os -eq 'linux') {
        $script = @'
S=""
if [ "$(id -u)" -ne 0 ]; then
  if sudo -n true 2>/dev/null; then S="sudo -n"; else echo "[errorRequest:HARDEN_NO_SUDO]"; echo "  問題: 這個帳號沒有免密碼 sudo，無法修改 sshd 設定。"; echo "  需要: 請在 PC2 本機執行: printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | sudo tee /etc/ssh/sshd_config.d/00-pcx.conf && (sudo systemctl reload ssh || sudo systemctl reload sshd)"; exit 3; fi
fi
# 檔名用 00- 開頭：sshd 對同一設定採用「最先讀到的值」，用 99- 會被 50-cloud-init.conf 等檔案的 PasswordAuthentication yes 蓋過
D=/etc/ssh/sshd_config.d
# 較舊的發行版 (CentOS 7、Amazon Linux 2、RHEL 8 等) 的 sshd_config 沒有 Include sshd_config.d，寫進去不會生效
if ! $S grep -Eqi '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' /etc/ssh/sshd_config; then
  echo "[errorRequest:HARDEN_FAILED]"; echo "  問題: 這台的 /etc/ssh/sshd_config 沒有載入 sshd_config.d (較舊的發行版)，pcx 不直接改主設定檔，密碼登入未變動。"; echo "  需要: 請在主機上把 /etc/ssh/sshd_config 的 PasswordAuthentication 與 KbdInteractiveAuthentication (或 ChallengeResponseAuthentication) 改成 no，sudo sshd -t 檢查後 sudo systemctl reload sshd。"; exit 4
fi
printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | $S tee "$D/00-pcx.conf" >/dev/null
if ! $S /usr/sbin/sshd -t; then
  $S rm -f "$D/00-pcx.conf"
  echo "[errorRequest:HARDEN_FAILED]"; echo "  問題: 寫入 00-pcx.conf 後 sshd 設定檢查失敗 (見上方訊息)，已還原，密碼登入未變動。"; echo "  需要: 請在 PC2 本機執行 sudo sshd -t 查看設定錯誤。"; exit 4
fi
$S rm -f "$D/99-remote.conf"   # 舊版 pcx 的檔名
grep -qxF 'password_disabled=1' /etc/ssh/pcx-state 2>/dev/null || echo 'password_disabled=1' | $S tee -a /etc/ssh/pcx-state >/dev/null
# Debian/Ubuntu 的服務叫 ssh；Amazon Linux、RHEL、Fedora 等叫 sshd
if $S systemctl reload ssh 2>/dev/null || $S systemctl reload sshd; then echo "已關閉密碼登入 (只留金鑰)。"; else
  echo "[errorRequest:HARDEN_FAILED]"; echo "  問題: 設定已寫入 $D/00-pcx.conf，但重新載入 SSH 服務 (ssh / sshd) 失敗，尚未生效。"; echo "  需要: 請在主機上執行 sudo systemctl status ssh (或 sshd) 查看原因並重新載入。"; exit 4
fi
'@
        $remote = 'bash -s'
    } else {
        $script = @'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Host '[errorRequest:HARDEN_NO_ADMIN]'; Write-Host '  問題: 這個帳號不是管理員，無法修改 sshd 設定。'; Write-Host '  需要: 請改用管理員帳號重新註冊後再執行 pcx harden，或在 PC2 本機修改 sshd_config。'; exit 3 }
$cfg = Join-Path $env:ProgramData 'ssh\sshd_config'
# 密碼與 keyboard-interactive 都關掉 (設定行不存在時插在第一個 Match 之前，確保是全域設定)
$orig = @(Get-Content $cfg)
if ($orig.Count -lt 3) { Write-Host '[errorRequest:HARDEN_FAILED]'; Write-Host "  問題: 讀到的 sshd_config 只有 $($orig.Count) 行，看起來不完整，為避免寫壞設定已中止，密碼登入未變動。"; Write-Host '  需要: 請到 PC2 本機檢查 C:\ProgramData\ssh\sshd_config。'; exit 4 }
$cfgLines = $orig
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
# 只會取代或插入行，行數變少代表處理出錯；Match 區塊 (管理員金鑰的位置) 也必須保留
$origMatch = @($orig | Where-Object { $_ -match '^\s*Match\s' }).Count
$newMatch = @($cfgLines | Where-Object { $_ -match '^\s*Match\s' }).Count
if ($cfgLines.Count -lt $orig.Count -or $newMatch -ne $origMatch) { Write-Host '[errorRequest:HARDEN_FAILED]'; Write-Host '  問題: 產生的新設定比原本少了內容，為避免鎖死已中止，密碼登入未變動。'; Write-Host '  需要: 請回報這個問題，並到 PC2 本機確認 C:\ProgramData\ssh\sshd_config 內容正常。'; exit 4 }
# 先用 sshd -t 驗證新設定，通過才取代
$tmp = "$cfg.pcx-new"
$cfgLines | Set-Content $tmp -Encoding ascii
$sshd = Join-Path $env:WINDIR 'System32\OpenSSH\sshd.exe'
if (-not (Test-Path $sshd)) { $svcPath = (Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue).PathName; if ($svcPath) { $sshd = $svcPath.Trim('"') } }
if (-not (Test-Path $sshd)) { $c = Get-Command sshd.exe -ErrorAction SilentlyContinue; if ($c) { $sshd = $c.Source } }
if (Test-Path $sshd) {
    $chk = & $sshd -t -f $tmp 2>&1
    if ($LASTEXITCODE -ne 0) { Remove-Item $tmp -Force; Write-Host ($chk | Out-String); Write-Host '[errorRequest:HARDEN_FAILED]'; Write-Host '  問題: 新的 sshd 設定沒通過 sshd -t 檢查 (見上方訊息)，已中止，密碼登入未變動。'; Write-Host '  需要: 請到 PC2 本機檢查 C:\ProgramData\ssh\sshd_config。'; exit 4 }
}
Copy-Item $cfg "$cfg.pcx-bak" -Force
Move-Item $tmp $cfg -Force
$sf = Join-Path $env:ProgramData 'ssh\pcx-state.json'
if (Test-Path $sf) { $s = Get-Content $sf -Raw | ConvertFrom-Json; $s.passwordDisabled = $true; $s | ConvertTo-Json | Set-Content $sf -Encoding utf8 }
$act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -Command "Start-Sleep 3; Restart-Service sshd; Unregister-ScheduledTask -TaskName pcx-restart -Confirm:$false"'
Register-ScheduledTask -TaskName 'pcx-restart' -Action $act -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask -TaskName 'pcx-restart'
Write-Host '已設定關閉密碼登入，sshd 約 3 秒後重啟。'
'@
        $remote = Get-WinStdinRemote
    }
    $r = Invoke-Capture -CmdArgs ($o + @($remote)) -StdIn (($script -replace "`r`n", "`n")) -TimeoutSec 60
    Write-Host ($r.Out + $r.Err).Trim()
    if ($r.Code -ne 0) {
        if (($r.Out + $r.Err) -notmatch 'errorRequest') {
            Write-ErrorRequest 'HARDEN_FAILED' "關閉 $name 的密碼登入沒有成功 (結束碼 $($r.Code))。" "請查看上方訊息；必要時到 $name 本機修改 sshd 設定 (PasswordAuthentication no) 並重啟 SSH 服務。"
        }
        exit 1
    }
    # 確認金鑰仍可登入 (sshd 重啟需要幾秒)
    Start-Sleep -Seconds 8
    $post = Invoke-Capture -CmdArgs ($o + @('echo pcx-ok')) -TimeoutSec ($Timeout + 15)
    if ($post.Out -notmatch 'pcx-ok') {
        Write-ErrorRequest 'HARDEN_VERIFY_FAILED' "已送出設定，但重新連線 $name 失敗 (sshd 可能仍在重啟，或設定有誤)。" "請稍後執行 pcx status $name 確認；若持續連不上，需要到 $name 本機移除 /etc/ssh/sshd_config.d/00-pcx.conf (Ubuntu)，或用 sshd_config.pcx-bak 還原 sshd_config (Windows)，並重啟 SSH 服務。"
        exit 1
    }
    # 確認密碼登入「真的」關了：以不帶金鑰的方式連線，讀伺服器回報的可用認證方式
    $methods = Get-OfferedAuth $name
    $h = Get-Hosts
    if ($null -eq $methods) {
        Write-ErrorRequest 'HARDEN_VERIFY_FAILED' "金鑰登入正常，但無法確認 $name 是否仍提供密碼登入 (讀不到伺服器回報的認證方式)。" "請在 PC1 執行 ssh -o PubkeyAuthentication=no -o BatchMode=yes $name exit，看最後一行 Permission denied (...) 括號內是否還有 password；有的話請到 $name 本機檢查 sshd 設定。"
        exit 1
    }
    if ($methods -match 'password|keyboard-interactive') {
        if ($h.ContainsKey($name)) { $h[$name].hardened = $false; Save-Hosts $h }
        Write-ErrorRequest 'HARDEN_NOT_EFFECTIVE' "$name 的設定已寫入，但伺服器仍提供: $methods (密碼登入沒有關掉；可能有其他設定檔或 Match 區塊覆蓋)。" "請到 $name 本機執行 sudo sshd -T | grep -i passwordauthentication (Windows 看 C:\ProgramData\ssh\sshd_config)，找出仍開啟密碼登入的設定後再重試 pcx harden。"
        exit 1
    }
    if ($h.ContainsKey($name)) { $h[$name].hardened = $true; Save-Hosts $h }
    "完成：$name 只接受金鑰登入 (伺服器提供的認證方式: $methods)，並確認金鑰登入仍可使用。"
}

'list' {
    $h = Get-Hosts
    if ($h.Count -eq 0) { '(尚未註冊任何電腦。用 pcx add <名稱> <user@主機>)'; break }
    $tg = Get-HostTargets
    $h.GetEnumerator() | Sort-Object Key | ForEach-Object {
        $t = $tg[$_.Key]
        $line = '{0,-16} {1,-8} {2,-28} admin/sudo: {3}' -f $_.Key, $_.Value.os, $(if ($t) { Format-Target $t } else { '(ssh 設定中找不到)' }), $(if ($_.Value.admin) { '有' } elseif ($null -eq $_.Value.admin) { '未檢查' } else { '沒有' })
        $same = @(Find-SameHost $t $_.Key)
        if ($same.Count) { $line += "   [與 $($same -join ', ') 同一台主機]" }
        $line
    }
}

{ $_ -in 'forget', 'remove' } {
    # 只刪 PC1 本機的註冊紀錄 (hosts.json、~/.ssh/config 區塊、known_hosts)，不連到 PC2、不改 PC2 任何設定
    if (-not $A) { throw '用法: pcx forget <名稱>' }
    $h = Get-Hosts; $tg = Get-HostTargets
    if (-not $h.ContainsKey($A) -and -not $tg.ContainsKey($A)) {
        Write-ErrorRequest 'HOST_NOT_REGISTERED' "找不到已註冊的電腦 '$A'。" 'pcx list 可看已註冊的電腦。'
        exit 1
    }
    Write-Host '將刪除 PC1 上這台的註冊 (不會連到 PC2、不改 PC2 任何設定)：'
    Show-RemovalPreview @($A)
    if (-not $Yes) {
        if (-not (Confirm-Yes '確定? (y/N)')) { '已取消，註冊沒有變動。(由程式或 AI 呼叫時要加 -Yes，請先取得使用者同意)'; exit 0 }
    }
    $restore = Save-RemovedRecord @($A) 'forget'
    $same = @(Find-SameHost $tg[$A] $A)
    if (-not $same.Count) { Forget-KnownHost $A }   # 還有別的名稱指向同一台時，保留主機金鑰紀錄
    Remove-ConfigBlock $A
    $h.Remove($A); Save-Hosts $h
    "已取消 $A 的本機註冊 (沒有連到 PC2；私鑰保留)。"
    Write-RestoreHint $restore
    if ($same.Count) { "這台主機仍可用 $($same -join ', ') 操作。" }
    else { '注意: PC2 上的遠端存取 (金鑰、防火牆、SSH) 仍保留。若不再使用，請到 PC2 執行 REMOVE.cmd / remove.sh，或重新 pcx add 後再 pcx teardown。' }
}

'status' {
    $h = Get-Hosts
    $names = if ($A) { Assert-Host $A | Out-Null; @($A) } else { @($h.Keys) }
    if ($names.Count -eq 0) { '(尚未註冊任何電腦。用 pcx add <名稱> <user@主機>)'; break }
    $t = if ($PSBoundParameters.ContainsKey('Timeout')) { $Timeout } else { 5 }
    $res = Test-Hosts $names $t
    $res | ForEach-Object { '{0,-14} {1,-8} {2,6} ms  {3}' -f $_.Name, $h[$_.Name].os, $_.Ms, $StateLabel[$_.State] }
    $bad = @($res | Where-Object State -ne 'online').Count
    "`n在線 $($res.Count - $bad) / $($res.Count)"
    # 連不上的逐台診斷原因 (只在 PC1 上做：ping / ARP / TCP 連接埠 / 電腦名稱與 MAC)
    $failed = @($res | Where-Object State -ne 'online')
    if ($failed.Count) {
        ''
        '診斷 (連不上的電腦):'
        foreach ($x in $failed) {
            "  $($x.Name):"
            foreach ($l in @(Get-NetDiag $x.Name $x.State $x.Detail)) { "    $l" }
            if ($Scan) { foreach ($l in @(Invoke-SubnetScan $x.Name)) { "    $l" } }
        }
        '  (連得上但想檢查 PC2 的服務與防火牆設定: pcx doctor <名稱>)'
    } elseif ($Scan -and $A) {
        foreach ($l in @(Invoke-SubnetScan $A)) { "    $l" }
    }
    if (-not $Json) { Write-VersionHint -Brief }
    if ($bad) { exit 1 }
}

'doctor' {
    # 完整診斷 (唯讀)：PC1 端的網路檢查 + 連得上時在 PC2 上檢查 sshd 服務、防火牆規則、封鎖規則、金鑰
    $name = $A
    if (-not $name) { throw '用法: pcx doctor <名稱> [-Scan]' }
    $info = Assert-Host $name
    Assert-Ssh
    $t = Get-HostTargets
    Write-Host "== $name ($(if ($t[$name]) { Format-Target $t[$name] } elseif ($info.addr) { $info.addr } else { '連線目標不明' })) =="
    $res = @(Test-Hosts @($name) $(if ($PSBoundParameters.ContainsKey('Timeout')) { $Timeout } else { 8 }))[0]
    Write-Host "連線: $($StateLabel[$res.State]) ($($res.Ms) ms)"
    $diag = if ($res.State -ne 'online') { @(Get-NetDiag $name $res.State $res.Detail) } else { @() }
    foreach ($l in $diag) { Write-Host "  $l" }
    if ($Scan) { foreach ($l in @(Invoke-SubnetScan $name)) { Write-Host "  $l" } }
    if ($res.State -ne 'online' -and $info.os -eq 'linux') {
        Write-Host "`n連不上，無法檢查主機內部設定。請在主機本機 (雲端主機可用業者網頁主控台的序列主控台/瀏覽器 SSH) 執行："
        Write-Host '  sudo systemctl status ssh (或 sshd)、sudo sshd -t、sudo ufw status (或 sudo firewall-cmd --list-all)、檢查 ~/.ssh/authorized_keys。'
        exit 1
    }
    if ($res.State -ne 'online') {
        Write-Host "`n連不上，無法檢查 PC2 內部設定。請在 PC2 本機執行安裝資料夾裡的 REPAIR.cmd (右鍵以系統管理員身分執行)："
        Write-Host '  它會檢查 sshd 服務登記/啟動、設定檔、22 埠、防火牆規則 (停用、網路設定檔、來源、封鎖規則)、金鑰，並可自動修復或移除重裝。'
        Write-Host '  沒有 REPAIR.cmd 的舊資料夾：在 PC1 執行 pcx invite windows 重新產生後複製過去。'
        exit 1
    }
    Write-Host "`nPC2 內部檢查 (唯讀):"
    $chk = Invoke-RemoteCheck $name $info 'Check'
    if (-not $chk.Ok) {
        Write-Host $chk.Raw.Trim()
        if (-not (Write-SshErrorRequest $chk.Raw $name)) { [void](Write-PrivilegeErrorRequest $chk.Raw $name $info) }
        Write-ErrorRequest 'DOCTOR_FAILED' "無法在 $name 上完成檢查 (結束碼 $($chk.Code))。" "請查看上方訊息；也可以在 $name 本機執行 REPAIR.cmd。"
        exit 1
    }
    Show-CheckItems $chk.Items
    $fail = @($chk.Items | Where-Object Level -eq 'FAIL'); $warn = @($chk.Items | Where-Object Level -eq 'WARN')
    $fixable = @($chk.Items | Where-Object { $_.Level -in 'FAIL', 'WARN' -and $_.Text -match '可自動修復' })
    Write-Host "`n結果: $($fail.Count) 個問題、$($warn.Count) 個提醒。"
    if ($fixable.Count) { Write-Host "可自動修復 $($fixable.Count) 項：經你同意後執行 pcx repair $name" }
    Write-VersionHint -Brief
    if ($fail.Count) { exit 1 }
}

'repair' {
    # 經 SSH 修復 PC2 上可安全修復的項目；連不上時只能到 PC2 執行 REPAIR.cmd
    $name = $A
    if (-not $name) { throw '用法: pcx repair <名稱> [-Yes]' }
    $info = Assert-Host $name
    Assert-Ssh
    $res = @(Test-Hosts @($name) 8)[0]
    if ($res.State -ne 'online') {
        foreach ($l in @(Get-NetDiag $name $res.State $res.Detail)) { Write-Host "  $l" }
        Write-ErrorRequest 'REPAIR_NEEDS_LOCAL' "$name 目前連不上 ($($StateLabel[$res.State]))，無法從 PC1 修復。" "請到 $name 本機，對安裝資料夾裡的 REPAIR.cmd 按右鍵「以系統管理員身分執行」：選 1 自動修復；仍不行再選 2 移除並重裝 OpenSSH (設定資料夾只改名備份，會先列出細節並要求輸入 YES)。沒有 REPAIR.cmd 的舊資料夾請先在 PC1 執行 pcx invite windows 重新產生。"
        exit 1
    }
    if ($info.os -eq 'linux') {
        Write-ErrorRequest 'REPAIR_NOT_SUPPORTED' "pcx repair 目前只支援 Windows 的 PC2。" "請用 pcx doctor $name 看檢查結果，再依提示在 $name 上處理 (例如 sudo systemctl enable ssh)。"
        exit 1
    }
    $chk = Invoke-RemoteCheck $name $info 'Check'
    if (-not $chk.Ok) { Write-Host $chk.Raw.Trim(); Write-ErrorRequest 'DOCTOR_FAILED' "無法在 $name 上完成檢查 (結束碼 $($chk.Code))。" "請查看上方訊息；也可以在 $name 本機執行 REPAIR.cmd。"; exit 1 }
    $todo = @($chk.Items | Where-Object { $_.Level -in 'FAIL', 'WARN' -and $_.Text -match '可自動修復' })
    Show-CheckItems @($chk.Items | Where-Object Level -in 'FAIL', 'WARN')
    if (-not $todo.Count) { "`n沒有可以自動修復的項目。"; exit 0 }
    Write-Host "`n將在 $name 上修復 (不刪除任何東西，不重啟正在使用的 sshd)："
    foreach ($x in $todo) { Write-Host "  - $(($x.Text -split '→ 可自動修復: ')[-1])" }
    if (-not $Yes) {
        if (-not (Confirm-Yes '確定? (y/N)')) { '已取消，沒有變動。(由程式或 AI 呼叫時要加 -Yes，請先取得使用者同意)'; exit 0 }
    }
    $fix = Invoke-RemoteCheck $name $info 'Fix'
    Show-CheckItems @($fix.Items | Where-Object { $_.Code -in 'FIXED', 'FIX_FAILED', 'RECHECK' -or $_.Level -eq 'FAIL' })
    $left = @($fix.Items | Where-Object { $_.Level -eq 'FAIL' -and $_.Code -ne 'FIX_FAILED' })
    if (-not $fix.Ok -or @($fix.Items | Where-Object Code -eq 'FIX_FAILED').Count) {
        Write-ErrorRequest 'REPAIR_FAILED' "$name 上有項目沒有修好 (見上方)。" "請在 $name 本機執行 REPAIR.cmd；必要時選「移除並重裝 OpenSSH」。"
        exit 1
    }
    "`n修復完成。$(if ($left.Count) { "仍有 $($left.Count) 個問題需要你處理 (見上方，例如封鎖規則不會自動改動)。" } else { '重新檢查沒有發現問題。' })"
}

'version' {
    $inst = Join-Path $PcxDir 'pcx.ps1'
    "版本        : $(Format-PcxVersion)"
    "執行中的 pcx: $(Join-Path $PSScriptRoot 'pcx.ps1')"
    "已安裝的副本: $(if (Test-Path $inst) { "$inst  (版本 $(Format-PcxVersion (Get-PcxVersion $PcxDir))，更新於 $((Get-Item $inst).LastWriteTime.ToString('yyyy-MM-dd HH:mm')))" } else { '(尚未安裝，執行 pcx install)' })"
    $src = Get-PcxSourceDir
    "專案資料夾  : $(if ($src) { $src } else { '(找不到；在專案資料夾執行 pcx version，或重新 pcx install 讓它記住來源)' })"
    $g = Get-PcxGitInfo $src
    if ($g) { "  git: 分支 $($g.Branch)  提交 $($g.Commit)$(if ($null -ne $g.Behind) { "  比 origin/main 落後 $($g.Behind) (依本機最後一次 fetch)" })" }
    $d = Get-VersionDrift
    if ($d) { ''; Write-VersionHint; exit 1 }
    elseif ((Test-Path $inst) -and $src) { '已安裝的副本與專案資料夾一致。' }
}

'clean' {
    $h = Get-Hosts
    if ($h.Count -eq 0) { '沒有已註冊的電腦，不需要清理。'; break }
    $t = if ($PSBoundParameters.ContainsKey('Timeout')) { $Timeout } else { 5 }
    $res = Test-Hosts @($h.Keys) $t
    $res | ForEach-Object { '{0,-14} {1}' -f $_.Name, $StateLabel[$_.State] }
    $stale = @('key-rejected', 'ssh-off'); if ($IncludeOffline) { $stale += 'offline' }
    $drop = @($res | Where-Object { $_.State -in $stale } | Select-Object -ExpandProperty Name)
    $held = @($res | Where-Object { $_.State -eq 'offline' -and -not $IncludeOffline } | Select-Object -ExpandProperty Name)
    if ($held.Count) { Write-Host "`n保留 (離線、可能只是關機；它們可能仍留有你的金鑰，移除註冊後就無法再用 pcx teardown): $($held -join ', ')。確定不再使用請加 -IncludeOffline。" }
    if ($drop.Count -eq 0) { "`n沒有需要清理的項目。"; break }
    Write-Host "`n將取消註冊 (本機設定與 known_hosts 紀錄): $($drop -join ', ')"
    Show-RemovalPreview $drop
    Write-Host '注意: 「金鑰被拒 / SSH 未開」也可能只是 PC2 正在重裝或修復 OpenSSH；若是這樣請選 N，修好後 pcx status 就會恢復在線。' -ForegroundColor Yellow
    if (-not $Yes) { if (-not (Confirm-Yes '確定? (y/N)')) { '已取消。'; exit 0 } }
    $restore = Save-RemovedRecord $drop 'clean'
    foreach ($n in $drop) { Forget-KnownHost $n; Remove-ConfigBlock $n; $h.Remove($n) }
    Save-Hosts $h
    "已清理 $($drop.Count) 台，剩餘 $($h.Count) 台。"
    Write-RestoreHint $restore
}

'teardown' {
    if (-not $A) { throw '用法: pcx teardown <名稱> [-UninstallServer] [-Yes]' }
    [void](Assert-Host $A)
    $t = (Get-HostTargets)[$A]
    $others = @(Find-SameHost $t $A)
    if ($others.Count) {
        Write-Host "注意: $($others -join ', ') 也指向同一台主機 ($($t.host))。teardown 會移除這台主機上 pcx 的金鑰、防火牆規則與 SSH 設定，移除後 $($others -join ', ') 也會失效，並會一併取消註冊。" -ForegroundColor Yellow
        Write-Host "若只是要刪掉多出來的名稱，請改用 pcx forget <名稱> (不連到 PC2)。"
        if (-not $Yes) { if (-not (Confirm-Yes '確定要繼續 teardown? (y/N)')) { '已取消。'; exit 0 } }
    } elseif (-not $Yes) {
        Write-Host "將移除 $A 上 pcx 的金鑰、防火牆規則與 SSH 設定 (依安裝前狀態還原)，並取消 PC1 上的註冊："
        Show-RemovalPreview @($A)
        if (-not (Confirm-Yes '確定? (y/N)')) { '已取消。(由程式或 AI 呼叫時要加 -Yes，請先取得使用者同意)'; exit 0 }
    }
    if (Invoke-Teardown $A) {
        $gone = @($A) + $others
        $restore = Save-RemovedRecord $gone 'teardown'
        foreach ($n in $gone) { Forget-KnownHost $n; Remove-ConfigBlock $n }
        $h = Get-Hosts; foreach ($n in $gone) { $h.Remove($n) }; Save-Hosts $h
        "已移除 $A 的遠端存取並取消註冊。"
        if ($others.Count) { "同一台主機的 $($others -join ', ') 也已取消註冊。" }
        Write-Host "(PC2 上的金鑰已移除，之後要再用需要在 PC2 重新執行 INSTALL.cmd，再執行: $(@($restore[$A])[0]))" -ForegroundColor DarkGray
        $mc = @($restore[$A] | Select-Object -Skip 1)
        if ($mc.Count) { Write-Host "($A 的 MCP 登記也已刪除；重新註冊後由你本人登記: $($mc -join ' ； '))" -ForegroundColor DarkGray }
    } else { exit 1 }
}

'uninstall' {
    $h = Get-Hosts
    $names = @($h.Keys)
    $shims = @((Join-Path $env:APPDATA 'npm\pcx.cmd'), (Join-Path $env:APPDATA 'npm\pcx.ps1'), (Join-Path $PcxDir 'pcx.cmd'))
    Write-Host '即將執行:'
    if ($All -and $names.Count) { Write-Host "  - 移除這些遠端電腦上的 SSH 存取: $($names -join ', ')" }
    elseif ($names.Count)       { Write-Host "  - 不會動遠端電腦 ($($names -join ', '))，它們仍開著 SSH。要一併移除請加 -All" }
    Write-Host "  - 刪除本機: pcx 指令、$PcxDir、專用金鑰 id_ed25519_pcx、~/.ssh/config 中的 pcx 區塊"
    if (-not $Yes) {
        if (-not (Confirm-Yes '確定要執行? (y/N)')) { '已取消。'; exit 0 }
    }
    $failed = @()
    if ($All) {
        Assert-Ssh
        $tg = Get-HostTargets; $seen = @{}
        foreach ($n in $names) {
            # 同一台主機只 teardown 一次 (第二次會因為遠端存取已移除而失敗)
            $t = $tg[$n]; $k = if ($t -and $t.host) { "$($t.host)|$($t.port)|$($t.jump)" } else { "name:$n" }
            if ($seen.ContainsKey($k)) { Write-Host "$n 與 $($seen[$k]) 是同一台主機，已一併處理。"; continue }
            $seen[$k] = $n
            if (-not (Invoke-Teardown $n)) { $failed += $n }
        }
    }
    if ($failed.Count -and -not $Force) {
        Write-ErrorRequest 'UNINSTALL_PARTIAL' "這些電腦的遠端移除失敗: $($failed -join ', ')。本機設定與金鑰先保留，避免之後無法再移除它們。" '請處理上方各電腦的 errorRequest 後重試；若確定要忽略 (遠端仍會留有你的金鑰授權)，可加 -Force 只清除本機。'
        exit 1
    }
    foreach ($n in $names) { Forget-KnownHost $n; Remove-ConfigBlock $n }
    foreach ($s in $shims) { Remove-Item -LiteralPath $s -Force -ErrorAction SilentlyContinue }
    Remove-Item "$DefaultKey", "$DefaultKey.pub" -Force -ErrorAction SilentlyContinue
    $up = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($up) {
        $new = (($up -split ';') | Where-Object { $_ -and $_ -ne $PcxDir }) -join ';'
        if ($new -ne $up) { [Environment]::SetEnvironmentVariable('Path', $new, 'User') }
    }
    Remove-Item -LiteralPath $PcxDir -Recurse -Force -ErrorAction SilentlyContinue
    '已全部移除。'
}

'mcp' {
    $sub = "$A".ToLower(); $name = $B; $code = $C
    $usage = '用法: pcx mcp add|scan|list|remove|test|config|run ...  (pcx help mcp)'
    if ($sub -notin 'add', 'scan', 'list', 'remove', 'test', 'config', 'run') { throw $usage }

    if ($sub -eq 'run') {
        # 給 MCP 用戶端呼叫。stdout 只能有遠端 MCP 的 JSON-RPC，pcx 自己的訊息全部寫到 stderr
        $e = Get-McpEntry $name $code
        Assert-Ssh
        $p = Start-McpSsh $name $e.Command
        # ssh 的 stderr (含遠端 MCP 的記錄) 即時轉給用戶端，同時留最後一段給錯誤分類
        $tail = [Collections.Generic.Queue[string]]::new()
        while ($null -ne ($line = $p.StandardError.ReadLine())) {
            [Console]::Error.WriteLine($line)
            $tail.Enqueue($line); if ($tail.Count -gt 40) { [void]$tail.Dequeue() }
        }
        $p.WaitForExit()
        if ($p.ExitCode -eq 255) { [void](Write-SshErrorRequest ($tail -join "`n") $name) }
        exit $p.ExitCode
    }

    if ($sub -eq 'list') {
        $h = Get-Hosts
        $names = if ($name) { [void](Assert-Host $name); @($name) } else { @($h.Keys | Sort-Object) }
        $rows = foreach ($n in $names) {
            $reg = $h[$n]['mcp']
            if ($reg) { foreach ($k in ($reg.Keys | Sort-Object)) { '{0,-14} {1,-16} {2}' -f $n, $k, $reg[$k]['command'] } }
        }
        if (-not $rows) { '(沒有 MCP 登記。登記: pcx mcp add <名稱> <代號> "<PC2 上的啟動指令>")'; break }
        $rows
        break
    }

    if (-not $name) { throw $usage }

    if ($sub -eq 'add') {
        $command = $D
        $info = Assert-Host $name
        if (-not $code -or $code -notmatch '^[A-Za-z0-9_-]+$') { throw "代號只能用英數字、- 、_: $code" }
        if (-not $command -or $command -match '[\r\n]') { throw '用法: pcx mcp add <名稱> <代號> "<PC2 上的啟動指令>" (指令只能一行)' }
        if (-not (Test-McpHuman)) {
            Write-ErrorRequest 'MCP_NEEDS_USER' "登記遠端 MCP 會讓 AI 工具能在 $name 上啟動這個程式，必須由使用者本人確認。" "請使用者在一般終端機 (不是 AI 工具裡) 自己執行: pcx mcp add $name $code `"$command`""
            exit 1
        }
        [void](Register-Mcp $name $code $command)
        break
    }

    if ($sub -eq 'scan') {
        # 唯讀：只讀 PC2 上已知的 MCP 設定檔 (不寫入、不執行任何 MCP)，在 PC1 解析後列出候選
        $info = Assert-Host $name
        Assert-Ssh
        $remote = if ($info.os -eq 'linux') { 'bash -s' } else { Get-WinStdinRemote }
        $r = Invoke-Capture -CmdArgs (@(Get-SshOpts) + @('-T', $name, $remote)) -StdIn ((Get-McpScanScript $info.os) -replace "`r`n", "`n") -TimeoutSec 60
        if ($r.Code -ne 0 -or $r.Out -notmatch 'PCXSCAN-END') {
            Write-Host ($r.Out + $r.Err).Trim()
            if (-not ($r.Code -eq 255 -and (Write-SshErrorRequest ($r.Out + $r.Err) $name))) {
                Write-ErrorRequest 'MCP_SCAN_FAILED' "無法讀取 $name 上的 MCP 設定檔 (結束碼 $($r.Code))。" "請確認 $name 在線 (pcx status $name)；仍失敗請把上方訊息交給可協助的人判斷，或改用 pcx mcp add 手動登記。"
            }
            exit 1
        }
        $cands = [Collections.Generic.List[object]]::new(); $notes = @()
        foreach ($line in ($r.Out -split '\r?\n')) {
            $f = $line -split "`t"
            if ($f[0] -eq 'PCXSCAN-SKIP') { $notes += "略過 $($f[1]) ($(if ($f[2] -eq 'unreadable') { '讀不到' } else { '超過 5 MB' }))"; continue }
            if ($f[0] -ne 'PCXSCAN-FILE' -or $f.Count -lt 3) { continue }
            $path = $f[1]
            $pl = $path.Replace('\', '/').ToLower()
            $label = ($McpScanFiles | Where-Object { $pl.EndsWith(($_.Linux -replace '^\$HOME', '').ToLower()) -or $pl.EndsWith(($_.Win -replace '^%[^%]+%', '').Replace('\', '/').ToLower()) } | Select-Object -First 1).Label
            if (-not $label) { $label = '設定檔' }
            try {
                $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($f[2])).TrimStart([char]0xFEFF)
                foreach ($e in (Get-McpFromConfig $label $path $text)) {
                    # 同一個啟動指令出現在多個設定檔時合併
                    $dup = $cands | Where-Object { $_.Command -eq $e.Command -and (($_.Args -join "`0") -eq ($e.Args -join "`0")) -and $_.Url -eq $e.Url } | Select-Object -First 1
                    if ($dup) { $dup.Where += "；$($e.Where)"; continue }
                    $cands.Add($e)
                }
            } catch { $notes += "無法解析 $path ($($_.Exception.Message -split "`n" | Select-Object -First 1))" }
        }
        $reg = $info['mcp']
        # 先整理成結構化的候選清單；-Json 時原樣輸出 (給視窗精靈)，否則印成文字
        $items = @(); $usable = @{}; $i = 0
        foreach ($e in $cands) {
            $i++
            $h2 = Hide-McpSecrets $e.Args
            $code0 = ($e.Name -replace '[^A-Za-z0-9_-]', '-').Trim('-'); if (-not $code0) { $code0 = "mcp$i" }
            $it = [ordered]@{ index = $i; name = "$($e.Name)"; code = $code0; where = "$($e.Where)"; status = ''; display = ''; command = $null
                              masked = $h2.Masked; envKeys = @($e.EnvKeys | ForEach-Object { "$_" }); registeredAs = @() }
            if ($e.Url -and -not $e.Command) { $it.status = 'http'; $it.display = "$($e.Url)" }
            elseif (-not $e.Command) { $it.status = 'nocommand' }
            else {
                $line = Join-McpCommand $info.os $e.Command $e.Args
                $it.display = (Join-McpCommand $info.os $e.Command $h2.Args).Replace("'***'", '***')
                $same = if ($reg) { @($reg.Keys | Where-Object { $reg[$_]['command'] -eq $line }) } else { @() }
                if ($same.Count) { $it.status = 'registered'; $it.registeredAs = @($same) }
                elseif ($h2.Masked) { $it.status = 'secret' }
                else { $it.status = 'ok'; $it.command = $line; $usable["$i"] = $it }
            }
            $items += $it
        }
        if ($Json) {
            # 只列出、不登記 (登記一律要使用者本人確認)
            [ordered]@{ host = $name; os = "$($info.os)"; notes = @($notes); candidates = @($items) } | ConvertTo-Json -Depth 6
            break
        }
        "掃描 $name 上的 MCP 設定檔 (唯讀，沒有修改 $name、沒有啟動任何 MCP)："
        $notes | ForEach-Object { "  $_" }
        if (-not $items.Count) { "沒有找到 MCP 設定。可用 pcx mcp add $name <代號> `"<啟動指令>`" 手動登記。"; break }
        foreach ($it in $items) {
            ''
            "[$($it.index)] $($it.name)    來源: $($it.where)"
            if ($it.status -eq 'http') { "    HTTP 版 ($($it.display))：目前不支援，略過"; continue }
            if ($it.status -eq 'nocommand') { '    沒有 command，略過'; continue }
            "    指令: $($it.display)"
            if ($it.masked) { '    參數含疑似機密 (已以 *** 隱藏)，不能自動登記；請自行用 pcx mcp add 輸入完整指令' }
            if ($it.envKeys.Count) { "    需要環境變數: $($it.envKeys -join ', ') (值未顯示)；pcx 不會帶入這些變數，請先在 $name 上設定，否則可能無法啟動" }
            if ($it.status -eq 'registered') { "    已登記為 $($it.registeredAs -join ', ')" }
        }
        ''
        if (-not $usable.Count) { '沒有可登記的新項目。'; break }
        if (-not (Test-McpHuman)) {
            # AI 工具裡只列出，不登記
            '要登記，請使用者在一般終端機執行 pcx mcp scan ' + $name + ' 並選擇編號，或直接執行:'
            foreach ($k in ($usable.Keys | Sort-Object { [int]$_ })) { $e = $usable[$k]; "  pcx mcp add $name $($e.code) `"$($e.command -replace '"', '`"')`"" }
            break
        }
        $pick = Read-McpLine '輸入要登記的編號 (例如 1,3；直接 Enter 不登記):'
        foreach ($k in @($pick -split '[,\s]+' | Where-Object { $_ })) {
            if (-not $usable.ContainsKey($k)) { Write-Host "略過 $k (不在可登記的清單)"; continue }
            $e = $usable[$k]
            $c = Read-McpLine "[$k] 代號 (Enter 使用 $($e.code)):"
            if (-not $c) { $c = $e.code }
            if ($c -notmatch '^[A-Za-z0-9_-]+$') { Write-Host "代號只能用英數字、- 、_，略過 $k"; continue }
            [void](Register-Mcp $name $c $e.command)
        }
        break
    }

    if ($sub -eq 'remove') {
        [void](Get-McpEntry $name $code)
        $h = Get-Hosts
        $h[$name]['mcp'].Remove($code)
        if ($h[$name]['mcp'].Count -eq 0) { $h[$name].Remove('mcp') }
        Save-Hosts $h
        "已刪除 $name/$code 的登記 (只刪 PC1 的紀錄；記得也從 MCP 用戶端設定移除)。"
        break
    }

    if ($sub -eq 'config') {
        [void](Get-McpEntry $name $code)
        $self = Join-Path $PcxDir 'pcx.ps1'
        if (-not (Test-Path $self)) { $self = $PSCommandPath }
        $srv = "$name-$code"
        $argv = @('-NoProfile', '-File', $self, 'mcp', 'run', $name, $code)
        # 直接呼叫 pwsh，不經 pcx.cmd：cmd 會改寫 % ^ & 等字元
        $cfgClaude = "claude mcp add $srv -- pwsh -NoProfile -File `"$self`" mcp run $name $code"
        $cfgJson = @{ mcpServers = @{ $srv = [ordered]@{ command = 'pwsh'; args = $argv } } } | ConvertTo-Json -Depth 5
        $cfgCodex = @("[mcp_servers.$srv]", 'command = "pwsh"', ('args = [' + (($argv | ForEach-Object { "'$_'" }) -join ', ') + ']')) -join "`n"
        if ($Json) { [ordered]@{ server = $srv; claudeCode = $cfgClaude; codex = $cfgCodex; json = $cfgJson } | ConvertTo-Json -Depth 3; break }
        "MCP 用戶端設定 (pcx 不會自動修改任何設定檔)："
        ''
        'Claude Code:'
        "  $cfgClaude"
        ''
        'JSON 設定檔 (mcpServers；Claude Desktop、Cursor 等):'
        $cfgJson
        ''
        'Codex (~/.codex/config.toml):'
        $cfgCodex
        break
    }

    if ($sub -eq 'test') {
        $e = Get-McpEntry $name $code
        Assert-Ssh
        $limit = if ($PSBoundParameters.ContainsKey('RunTimeout')) { $RunTimeout } else { 30 }
        $deadline = [DateTime]::UtcNow.AddSeconds($limit)
        Write-Host "啟動 $name/$code : $($e.Command)"
        $p = Start-McpSsh $name $e.Command -Capture
        $errTask = $p.StandardError.ReadToEndAsync()
        $noise = [Collections.Generic.List[string]]::new()
        $script:mcpPending = $null
        # 讀到 id 相符的 JSON-RPC 回應為止；回傳 回應 / 'eof' / 'timeout'
        $waitFor = {
            param($id)
            while ($true) {
                if (-not $script:mcpPending) { $script:mcpPending = $p.StandardOutput.ReadLineAsync() }
                $ms = [int][Math]::Max(0, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
                if (-not $script:mcpPending.Wait($ms)) { return 'timeout' }
                $line = $script:mcpPending.Result; $script:mcpPending = $null
                if ($null -eq $line) { return 'eof' }
                if (-not $line.Trim()) { continue }
                $msg = $null
                try { $msg = $line | ConvertFrom-Json -AsHashtable -Depth 64 } catch { }
                if (-not ($msg -is [Collections.IDictionary]) -or $msg['jsonrpc'] -ne '2.0') { $noise.Add($line); continue }
                if ($msg.ContainsKey('id') -and "$($msg['id'])" -eq "$id" -and -not $msg.ContainsKey('method')) { return $msg }
            }
        }
        $send = { param($obj) $p.StandardInput.Write(($obj | ConvertTo-Json -Depth 10 -Compress) + "`n"); $p.StandardInput.Flush() }
        $fail = $null; $init = $null; $tools = $null
        try {
            & $send @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'pcx'; version = '1' } } }
            $init = & $waitFor 1
            if ($init -is [string]) { $fail = "initialize 沒有回應 ($(if ($init -eq 'eof') { '遠端程式已結束' } else { "超過 $limit 秒" }))" }
            elseif ($init['error']) { $fail = "initialize 回傳錯誤: $($init['error'] | ConvertTo-Json -Compress -Depth 5)" }
            else {
                & $send @{ jsonrpc = '2.0'; method = 'notifications/initialized' }
                & $send @{ jsonrpc = '2.0'; id = 2; method = 'tools/list'; params = @{} }
                $tools = & $waitFor 2
                if ($tools -is [string]) { $fail = "tools/list 沒有回應 ($(if ($tools -eq 'eof') { '遠端程式已結束' } else { "超過 $limit 秒" }))" }
                elseif ($tools['error']) { $fail = "tools/list 回傳錯誤: $($tools['error'] | ConvertTo-Json -Compress -Depth 5)" }
            }
        } catch { $fail = "與遠端程式通訊失敗: $($_.Exception.Message)" }
        try { $p.StandardInput.Close() } catch { }
        if (-not $p.WaitForExit(3000)) { try { $p.Kill($true) } catch { } ; [void]$p.WaitForExit(3000) }
        [void]$errTask.Wait(3000)
        $errText = if ($errTask.IsCompleted) { $errTask.Result.Trim() } else { '' }
        if ($noise.Count) {
            Write-Host "[hint:MCP_STDOUT_NOISE] stdout 出現 $($noise.Count) 行不是 JSON-RPC 的內容，MCP 用戶端可能因此失敗。常見原因：PC2 的 PowerShell profile 或 .bashrc 印出文字、MCP 把記錄寫到 stdout。前幾行:"
            $noise | Select-Object -First 5 | ForEach-Object { "  $_" }
        }
        if ($fail) {
            if ($errText) { "--- stderr ---"; $errText }
            if (-not ($p.HasExited -and $p.ExitCode -eq 255 -and (Write-SshErrorRequest $errText $name))) {
                Write-ErrorRequest 'MCP_TEST_FAILED' "$name/$code 測試失敗: $fail" "請確認啟動指令在 $name 上可直接執行 (可先用 pcx $name `"<指令> --help`" 之類的方式檢查程式是否存在)，以及它是 stdio 版 MCP；GUI 軟體的 MCP 需要軟體與外掛先在 $name 上開好。必要時用 -RunTimeout 調高逾時 (第一次 uvx/npx 下載套件會比較久)。"
            }
            exit 1
        }
        $si = $init['result']['serverInfo']
        "MCP 伺服器: $($si['name']) $($si['version'])  (協定 $($init['result']['protocolVersion']))"
        $list = @($tools['result']['tools'])
        "工具 $($list.Count) 個:"
        foreach ($t in $list) {
            $d = "$($t['description'])" -split '\r?\n' | Select-Object -First 1
            if ($d.Length -gt 80) { $d = $d.Substring(0, 80) + '...' }
            '  {0,-28} {1}' -f $t['name'], $d
        }
        "測試成功。用戶端設定: pcx mcp config $name $code"
        break
    }
}

'agents' {
    $f = Join-Path (Get-Location) 'AGENTS.md'
    if ((Test-Path $f) -and ((Get-Content $f -Raw) -match 'pcx')) { 'AGENTS.md 已含 pcx 說明，未修改。'; break }
    $txt = @'

## 遠端電腦 (pcx)
- 要操作遠端電腦時，一律使用 `pcx <名稱> "<指令>"`，不要自行改用其他連線方式。`pcx list` 可看有哪些電腦、作業系統與 admin/sudo 狀態。
- 輸出最後一行 `[exit code: N]` 是遠端指令的結束碼，非 0 代表失敗，請讀取並處理輸出的錯誤訊息。
- 輸出中出現 `[errorRequest:代碼]` 區塊時，代表 pcx 無法自行解決：請立刻停止，把「問題」與「需要」原樣轉告使用者，等使用者處理並回覆後才繼續，不要自行繞過。
- Windows 遠端用 PowerShell 語法；linux 遠端用 bash 語法。需要 root 時用 `sudo -n`，不要嘗試輸入密碼。
- 傳檔用 `pcx put/get`；多行腳本用 `pcx <名稱> -File 檔案`。
- 會修改設定、刪除檔案、重啟服務或關機的指令，先向使用者確認再執行。
'@
    Add-Content -LiteralPath $f $txt -Encoding utf8NoBOM
    "已寫入 $f"
}
}
