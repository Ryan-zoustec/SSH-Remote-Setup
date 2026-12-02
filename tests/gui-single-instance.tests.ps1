#Requires -Version 7
<#
  視窗精靈 (pcx gui) 防多開的隔離測試：具名 Mutex 的取得 / 釋放 / 異常結束後自動釋放，以及第二次啟動時把既有視窗帶到前景後結束。
  不連到任何電腦、不碰真正的 ~/.ssh 與 ~\.pcx (HOME / USERPROFILE 指到暫存資料夾)。
  執行: pwsh -NoProfile -File tests\gui-single-instance.tests.ps1     (只能在 Windows 執行)
  注意：最後一段會短暫持有真正的精靈鎖並執行 pcx gui；若你已開著精靈，它會被帶到前景，且「帶到前景」那一項會略過 (關掉精靈後重跑可完整測試)。
#>
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { Write-Host 'SKIP  視窗精靈只在 Windows 上測試'; exit 0 }
$repo = Join-Path $PSScriptRoot '..' | Resolve-Path
$pwshExe = (Get-Process -Id $PID).Path

function New-Psi([string[]]$argv, [hashtable]$envs) {
    $psi = [Diagnostics.ProcessStartInfo]::new($pwshExe)
    foreach ($x in $argv) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false
    foreach ($k in $envs.Keys) { $psi.Environment[$k] = $envs[$k] }
    return $psi
}

# ---- 外層：準備暫存 HOME 後，以新的 pwsh 執行內層 ----
if (-not $env:PCX_GUI_TEST_INNER) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("pcx-gui-si-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force (Join-Path $tmp '.pcx'), (Join-Path $tmp '.ssh') | Out-Null
    '{}' | Set-Content (Join-Path $tmp '.pcx/hosts.json') -Encoding utf8NoBOM
    $p = [Diagnostics.Process]::Start((New-Psi @('-NoProfile', '-Sta', '-File', $PSCommandPath) @{
        HOME = $tmp; USERPROFILE = $tmp; PCX_GUI_TEST_INNER = $tmp }))
    if (-not $p.WaitForExit(180000)) { $p.Kill($true); Write-Host 'FAIL  逾時' -ForegroundColor Red; $code = 1 } else { $code = $p.ExitCode }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    exit $code
}

# ---- 內層：載入 pcx.ps1 與精靈的函式 (去掉最後啟動視窗的部分) ----
$tmp = $env:PCX_GUI_TEST_INNER
Set-Location $tmp
$pcx = (Join-Path $repo 'pcx.ps1')
$null = . $pcx list
$PcxSelf = $pcx
$guiText = Get-Content (Join-Path $repo 'pcx-gui.ps1') -Raw
$guiText = $guiText -replace '(?m)^#Requires.*$', ''
$cut = $guiText.LastIndexOf("`ntry {")
. ([scriptblock]::Create($guiText.Substring(0, $cut)))
$ErrorActionPreference = 'Stop'

# 子行程角色：probe = 試著取得鎖 (取得 exit 0，被擋 exit 3)；holder = 取得後一直持有直到被結束
if ($env:PCX_GUI_TEST_ROLE -eq 'show') {   # show = 從另一個行程把指定標題的視窗帶到前景 (找到 exit 0，找不到 exit 4)
    if (Show-GuiExistingInstance $env:PCX_GUI_TEST_TITLE 3000) { exit 0 } else { exit 4 }
}
if ($env:PCX_GUI_TEST_ROLE) {
    $m = Enter-GuiSingleInstance $env:PCX_GUI_TEST_MUTEX
    if ($env:PCX_GUI_TEST_ROLE -eq 'holder') {
        if (-not $m) { exit 3 }
        [Console]::Out.WriteLine('ready'); [Console]::Out.Flush()
        Start-Sleep -Seconds 120; exit 0
    }
    if ($m) { $m.ReleaseMutex(); $m.Dispose(); exit 0 } else { exit 3 }
}

$fail = 0
function Check([string]$what, [bool]$ok, $detail) {
    if ($ok) { Write-Host "PASS  $what" -ForegroundColor Green }
    else { Write-Host "FAIL  $what" -ForegroundColor Red; if ($detail) { Write-Host "      $detail" }; $script:fail++ }
}
$inner = @{ HOME = $tmp; USERPROFILE = $tmp; PCX_GUI_TEST_INNER = $tmp }
function Invoke-Probe([string]$name) {
    $e = $inner.Clone(); $e.PCX_GUI_TEST_ROLE = 'probe'; $e.PCX_GUI_TEST_MUTEX = $name
    $p = [Diagnostics.Process]::Start((New-Psi @('-NoProfile', '-File', $PSCommandPath) $e))
    if (-not $p.WaitForExit(60000)) { $p.Kill($true); return -1 }
    return $p.ExitCode
}
function Start-Holder([string]$name) {
    $e = $inner.Clone(); $e.PCX_GUI_TEST_ROLE = 'holder'; $e.PCX_GUI_TEST_MUTEX = $name
    $psi = New-Psi @('-NoProfile', '-File', $PSCommandPath) $e
    $psi.RedirectStandardOutput = $true
    $p = [Diagnostics.Process]::Start($psi)
    $t = $p.StandardOutput.ReadLineAsync()
    if (-not $t.Wait(60000) -or $t.Result -ne 'ready') { $p.Kill($true); throw "holder 沒有取得鎖: $($t.Result)" }
    return $p
}
function Pump([int]$ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $ms) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
}

$base = "Local\pcx-gui-test-$([guid]::NewGuid().ToString('N'))"
$form = $null; $holder = $null; $keep = $null
try {
    # --- 鎖的名稱：每個工作階段 (Local\) + 每個使用者 (SID) 各自獨立 ---
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    Check 'Mutex 名稱使用 Local\ 命名空間並包含使用者 SID' ((Get-GuiMutexName) -eq "Local\pcx-gui-$sid") (Get-GuiMutexName)

    # --- 第一個取得，第二個 (另一個行程) 被擋 ---
    $m = Enter-GuiSingleInstance $base
    Check '第一個精靈取得鎖' ($null -ne $m) $null
    Check '已有精靈時，另一個行程取不到鎖' ((Invoke-Probe $base) -eq 3) $null
    Check '不同名稱 (另一個使用者 / 工作階段) 不受影響' ((Invoke-Probe "$base-other") -eq 0) $null

    # --- 正常結束後可以再開 ---
    $m.ReleaseMutex(); $m.Dispose(); $m = $null
    Check '精靈正常關閉後可以再開' ((Invoke-Probe $base) -eq 0) $null

    # --- 異常結束 (被強制結束)：作業系統釋放鎖 ---
    $holder = Start-Holder "$base-crash"
    Check '持有中的精靈會擋住新的' ((Invoke-Probe "$base-crash") -eq 3) $null
    $holder.Kill($true); $holder.WaitForExit(); $holder = $null
    Check '精靈被強制結束後可以再開' ((Invoke-Probe "$base-crash") -eq 0) $null

    # --- 異常結束且 Mutex 仍有其他 handle (abandoned)：視為取得成功 ---
    $holder = Start-Holder "$base-abandon"
    $keep = [Threading.Mutex]::new($false, "$base-abandon")   # 保持 Mutex 物件存在，讓它變成 abandoned
    $holder.Kill($true); $holder.WaitForExit(); $holder = $null
    $m2 = Enter-GuiSingleInstance "$base-abandon"
    Check 'abandoned Mutex 視為取得成功' ($null -ne $m2) $null
    if ($m2) { $m2.ReleaseMutex(); $m2.Dispose() }

    # --- 帶到前景 ---
    $mf = New-GuiMainForm; $mainTitle = $mf.Text; $mf.Dispose()   # 未顯示的視窗也可能被 FindWindow 找到，用完就丟
    Check '主視窗標題就是用來尋找既有視窗的 $GuiTitle' ($mainTitle -eq $GuiTitle) $mainTitle
    Check '找不到既有視窗時回傳 $false' (-not (Show-GuiExistingInstance "pcx-no-such-window-$([guid]::NewGuid())" 300)) $null
    $form = [Windows.Forms.Form]::new(); $form.Text = "pcx-si-test-$([guid]::NewGuid().ToString('N'))"
    $form.ShowInTaskbar = $true; $form.Show(); Pump 300
    $form.WindowState = 'Minimized'; Pump 300
    $found = Show-GuiExistingInstance $form.Text 2000
    Pump 500
    Check '找到既有視窗並還原最小化' ($found -and $form.WindowState -eq 'Normal') "found=$found state=$($form.WindowState)"
    $form.WindowState = 'Minimized'; Pump 300
    $e = $inner.Clone(); $e.PCX_GUI_TEST_ROLE = 'show'; $e.PCX_GUI_TEST_TITLE = $form.Text
    $p = [Diagnostics.Process]::Start((New-Psi @('-NoProfile', '-File', $PSCommandPath) $e))
    while (-not $p.HasExited) { Pump 100 }
    Pump 500
    Check '從另一個行程也能找到並還原既有視窗' ($p.ExitCode -eq 0 -and $form.WindowState -eq 'Normal') "exit=$($p.ExitCode) state=$($form.WindowState)"
    $form.Close(); $form.Dispose(); $form = $null

    # --- 端對端：已有精靈 (持有真正的鎖並開著同標題視窗) 時，再執行 pcx gui 會立刻結束、不開第二個視窗 ---
    $other = [PcxGui.Win32]::FindWindow([NullString]::Value, $GuiTitle) -ne [IntPtr]::Zero   # 你自己開著的精靈 (含沒有防多開的舊版)
    $real = Enter-GuiSingleInstance
    $form = [Windows.Forms.Form]::new(); $form.Text = $GuiTitle; $form.Show(); Pump 300
    $form.WindowState = 'Minimized'; Pump 300
    $e = $inner.Clone(); $e.PCX_WIZARD_STDIN = '1'
    $psi = New-Psi @('-NoProfile', '-Sta', '-File', $pcx, 'gui') $e
    $psi.RedirectStandardInput = $true
    $p = [Diagnostics.Process]::Start($psi); $p.StandardInput.Close()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt 30) { Pump 100 }
    if (-not $p.HasExited) { $p.Kill($true) }
    Pump 300
    Check '第二次執行 pcx gui 立刻結束 (exit 0)' ($p.HasExited -and $p.ExitCode -eq 0 -and $sw.Elapsed.TotalSeconds -lt 30) "exit=$($p.ExitCode) 秒數=$([int]$sw.Elapsed.TotalSeconds)"
    if ($real -and -not $other) {
        Check '第二次執行時把既有的精靈視窗帶到前景 (還原最小化)' ($form.WindowState -eq 'Normal') $form.WindowState
        $real.ReleaseMutex(); $real.Dispose()
    } else {
        if ($real) { $real.ReleaseMutex(); $real.Dispose() }
        Write-Host 'NOTE  你已開著精靈，無法確認是哪個視窗被帶到前景；略過「帶到前景」這項 (關掉精靈後重跑可完整測試)'
    }
}
catch { Check "未預期的錯誤: $_ $($_.InvocationInfo.PositionMessage)" $false $null }
finally {
    if ($holder -and -not $holder.HasExited) { $holder.Kill($true) }
    if ($keep) { $keep.Dispose() }
    if ($form) { $form.Dispose() }
}
if ($fail) { Write-Host "`n$fail 項失敗" -ForegroundColor Red; exit 1 }
Write-Host "`n全部通過" -ForegroundColor Green
