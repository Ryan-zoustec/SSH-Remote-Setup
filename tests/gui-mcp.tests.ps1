#Requires -Version 7
<#
  視窗精靈 (pcx gui) MCP 功能的隔離測試：真的建立 WinForms 視窗並操作按鈕對應的函式，子行程照常執行 pcx mcp。
  不連到任何電腦、不碰真正的 ~/.ssh 與 ~\.pcx (HOME / USERPROFILE 指到暫存資料夾，PCX_SSH_EXE 指向 tests\fake-ssh.ps1)。
  確認視窗 (Ask-GuiYesNo / Show-GuiMsg) 換成依序回答的替身；精靈自己的對話框 (掃描結果、用戶端設定) 由計時器自動操作。
  執行: pwsh -NoProfile -File tests\gui-mcp.tests.ps1     (只能在 Windows 執行)
  設定 PCX_GUI_SHOT=<png 路徑> 會另外存一張主視窗截圖。
#>
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { Write-Host 'SKIP  視窗精靈只在 Windows 上測試'; exit 0 }
$repo = Join-Path $PSScriptRoot '..' | Resolve-Path

# ---- 外層：準備暫存環境後，以新的 pwsh 執行內層 ($HOME 在行程啟動時決定，所以要開新行程) ----
if (-not $env:PCX_GUI_TEST_INNER) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("pcx-gui-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force (Join-Path $tmp '.pcx'), (Join-Path $tmp '.ssh') | Out-Null
    '{"tst-w":{"os":"windows","admin":true},"tst-l":{"os":"linux","admin":false}}' | Set-Content (Join-Path $tmp '.pcx/hosts.json') -Encoding utf8NoBOM
    $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($x in @('-NoProfile', '-Sta', '-File', $PSCommandPath)) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false
    $psi.Environment['HOME'] = $tmp; $psi.Environment['USERPROFILE'] = $tmp
    $psi.Environment['PCX_SSH_EXE'] = (Join-Path $PSScriptRoot 'fake-ssh.ps1' | Resolve-Path).Path
    $psi.Environment['PCX_GUI_TEST_INNER'] = $tmp
    $p = [Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(300000)) { $p.Kill($true); Write-Host 'FAIL  逾時' -ForegroundColor Red; $code = 1 } else { $code = $p.ExitCode }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    exit $code
}

# ---- 內層 ----
$tmp = $env:PCX_GUI_TEST_INNER
Set-Location $tmp
$fail = 0
function Check([string]$what, [bool]$ok, $detail) {
    if ($ok) { Write-Host "PASS  $what" -ForegroundColor Green }
    else { Write-Host "FAIL  $what" -ForegroundColor Red; if ($detail) { Write-Host "      $detail" }; $script:fail++ }
}
function Get-Reg { (Get-Content (Join-Path $tmp '.pcx/hosts.json') -Raw | ConvertFrom-Json -AsHashtable) }

# 載入 pcx.ps1 的函式 (以不會改任何東西的 list 指令 dot-source)，再載入精靈 (去掉最後啟動視窗的部分)
$pcx = (Join-Path $repo 'pcx.ps1')
$null = . $pcx list
$PcxSelf = $pcx
$guiText = Get-Content (Join-Path $repo 'pcx-gui.ps1') -Raw
$guiText = $guiText -replace '(?m)^#Requires.*$', ''
$cut = $guiText.LastIndexOf("`ntry {")
. ([scriptblock]::Create($guiText.Substring(0, $cut)))
$ErrorActionPreference = 'Stop'

# 替身：確認視窗依序回答 $script:Answers，訊息記錄在 $script:Msgs
$script:Answers = [Collections.Generic.Queue[bool]]::new()
$script:Asked = [Collections.Generic.List[string]]::new()
$script:Msgs = [Collections.Generic.List[string]]::new()
function Ask-GuiYesNo([string]$text, [bool]$defaultYes = $true, [string]$icon = 'Question') {
    $script:Asked.Add($text)
    if ($script:Answers.Count) { return $script:Answers.Dequeue() }
    return $false
}
function Show-GuiMsg([string]$text, [string]$title = 'pcx', [string]$icon = 'Information') { $script:Msgs.Add($text) }

# 自動操作精靈的對話框：標題符合 $script:DriveTitle 的視窗出現時執行 $script:DriveAction，然後關閉它
$script:DriveTitle = $null; $script:DriveAction = $null; $script:DriveError = $null; $script:Driven = $false
$drv = [Windows.Forms.Timer]::new(); $drv.Interval = 150
$drv.Add_Tick({
    if (-not $script:DriveAction) { return }
    foreach ($fm in @([Windows.Forms.Application]::OpenForms)) {
        if ($fm -ne $script:GuiUI.Form -and $fm.Visible -and $fm.Text -like $script:DriveTitle) {
            $a = $script:DriveAction; $script:DriveAction = $null
            try { & $a $fm; $script:Driven = $true } catch { $script:DriveError = "$_" } finally { $fm.Close() }
            return
        }
    }
})
$drv.Start()
function Find-Ctl($root, [type]$t) {
    foreach ($c in $root.Controls) { if ($c -is $t) { $c }; Find-Ctl $c $t }
}
function Wait-Gui([int]$sec = 60) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 } while ($script:GuiJob -and $sw.Elapsed.TotalSeconds -lt $sec)
    for ($i = 0; $i -lt 10; $i++) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
    if ($script:GuiJob) { throw "步驟逾時: $($script:GuiJob.Argv -join ' ')" }
}
function Select-Host([string]$n) { foreach ($it in $script:GuiUI.List.Items) { $it.Selected = ($it.Name -eq $n) }; [Windows.Forms.Application]::DoEvents() }
function Select-Mcp([string]$c) { foreach ($it in $script:GuiUI.McpList.Items) { $it.Selected = ($it.Name -eq $c) }; [Windows.Forms.Application]::DoEvents() }
function Get-McpRows { @($script:GuiUI.McpList.Items | ForEach-Object { $_.Name }) }

try {
    $form = New-GuiMainForm
    $form.Show()
    Wait-Gui

    # --- 清單 ---
    Check '未選電腦時 MCP 按鈕停用' (-not $script:GuiUI.BtnMcpScan.Enabled -and -not $script:GuiUI.BtnMcpTest.Enabled) $null
    Select-Host 'tst-w'
    Check '選電腦後可掃描 / 手動登記，未選 MCP 時不能測試' ($script:GuiUI.BtnMcpScan.Enabled -and $script:GuiUI.BtnMcpAdd.Enabled -and -not $script:GuiUI.BtnMcpTest.Enabled) $null
    Check '沒有登記時顯示提示' ((Get-McpRows).Count -eq 0 -and $script:GuiUI.McpLabel.Text -match '還沒有') $script:GuiUI.McpLabel.Text

    # --- 登記必須由確認視窗按「是」 ---
    $script:Answers.Enqueue($false)
    $r = Confirm-GuiMcpRegister 'tst-w' 'fake' 'fake-mcp'
    Check '確認視窗按「否」不登記' (-not $r -and -not (Get-Reg)['tst-w']['mcp']) $null
    Check '確認視窗顯示指令與權限提醒' ($script:Asked[-1] -match '代號: fake' -and $script:Asked[-1] -match '指令: fake-mcp' -and $script:Asked[-1] -match '已提升的管理員') $script:Asked[-1]
    $script:Answers.Enqueue($true)
    $r = Confirm-GuiMcpRegister 'tst-w' 'fake' 'fake-mcp'
    Update-GuiMcpList
    Check '確認視窗按「是」才登記，清單更新' ($r -and (Get-Reg)['tst-w']['mcp']['fake']['command'] -eq 'fake-mcp' -and (Get-McpRows) -contains 'fake') $null
    Check '清單標題顯示數量' ($script:GuiUI.McpLabel.Text -match 'tst-w 的 MCP 登記 \(1 個') $script:GuiUI.McpLabel.Text
    Select-Host 'tst-l'
    Check '切換電腦時清單跟著換' ((Get-McpRows).Count -eq 0) $null
    Select-Host 'tst-w'

    # --- 掃描：勾選一項、改代號、確認後登記；機密 / HTTP 項目不可勾 ---
    $script:Answers.Enqueue($true)    # 確認登記 bl
    $script:Answers.Enqueue($false)   # 不要立刻測試
    $script:DriveTitle = '掃描結果*'
    $script:ScanRows = $null
    $script:DriveAction = {
        param($fm)
        $g = @(Find-Ctl $fm ([Windows.Forms.DataGridView]))[0]
        $script:ScanRows = @($g.Rows | ForEach-Object { @{ Name = "$($_.Cells['McpName'].Value)"; RO = $_.ReadOnly; Note = "$($_.Cells['Note'].Value)" } })
        $row = @($g.Rows | Where-Object { $_.Cells['McpName'].Value -eq 'blender' })[0]
        $row.Cells['Pick'].Value = $true; $row.Cells['Code'].Value = 'bl'
        @(Find-Ctl $fm ([Windows.Forms.Button]) | Where-Object Text -like '登記勾選*')[0].PerformClick()
    }
    $script:GuiUI.BtnMcpScan.PerformClick()
    Wait-Gui
    Check '掃描對話框已自動操作' ($script:Driven -and -not $script:DriveError) $script:DriveError
    $rows = @($script:ScanRows)
    $byName = @{}; foreach ($x in $rows) { $byName[$x.Name] = $x }
    Check '掃描結果列出各設定檔的項目' ($byName.Contains('blender') -and $byName.Contains('unity') -and $byName.Contains('gh') -and $byName.Contains('remote')) ($rows.Name -join ',')
    Check '機密參數、HTTP 項目不可勾選' ($byName['gh'].RO -and $byName['remote'].RO -and -not $byName['unity'].RO) $null
    Check '掃描結果不含機密值' (-not ($rows.Note -join ' ' -match 'sk-abc|ghp_SECRET')) $null
    Check '勾選並確認後以自訂代號登記' ((Get-Reg)['tst-w']['mcp']['bl']['command'] -eq 'uvx blender-mcp' -and (Get-McpRows) -contains 'bl') $null
    Check '掃描時沒有逐行把 JSON 印到輸出區' ($script:GuiUI.Log.Text -notmatch '"candidates"' -and $script:GuiUI.Log.Text -match 'pcx mcp scan tst-w -Json') $null

    # --- 測試 ---
    Select-Mcp 'fake'
    Check '選取 MCP 後可測試 / 複製設定 / 移除' ($script:GuiUI.BtnMcpTest.Enabled -and $script:GuiUI.BtnMcpConfig.Enabled -and $script:GuiUI.BtnMcpRemove.Enabled) $null
    $script:Msgs.Clear()
    $script:GuiUI.BtnMcpTest.PerformClick()
    [Windows.Forms.Application]::DoEvents()
    Check '執行中 MCP 按鈕停用' (-not $script:GuiUI.BtnMcpTest.Enabled -and -not $script:GuiUI.BtnMcpScan.Enabled) $null
    Wait-Gui
    Check '測試成功並顯示工具數' ([bool]($script:Msgs -match 'tst-w/fake 測試成功，提供 2 個工具')) ($script:Msgs -join ' | ')

    # --- 複製用戶端設定 ---
    $script:DriveTitle = 'MCP 用戶端設定*'; $script:Driven = $false
    $script:CfgText = $null; $script:Clip = $null
    $script:DriveAction = {
        param($fm)
        $script:CfgText = (@(Find-Ctl $fm ([Windows.Forms.TextBox])) | ForEach-Object Text) -join "`n"
        $old = try { [Windows.Forms.Clipboard]::GetText() } catch { '' }
        @(Find-Ctl $fm ([Windows.Forms.Button]) | Where-Object Text -eq '複製')[0].PerformClick()
        $script:Clip = [Windows.Forms.Clipboard]::GetText()
        if ($old) { [Windows.Forms.Clipboard]::SetText($old) } else { [Windows.Forms.Clipboard]::Clear() }
    }
    $script:GuiUI.BtnMcpConfig.PerformClick()
    Wait-Gui
    Check '設定視窗含 Claude Code、Codex、JSON' ($script:CfgText -match 'claude mcp add tst-w-fake -- pwsh' -and $script:CfgText -match '\[mcp_servers\.tst-w-fake\]' -and $script:CfgText -match '"mcpServers"') $script:CfgText
    Check '按「複製」把 Claude Code 指令放到剪貼簿' ($script:Clip -match '^claude mcp add tst-w-fake -- pwsh .* mcp run tst-w fake$') $script:Clip

    if ($env:PCX_GUI_SHOT) {
        Select-Mcp 'bl'
        $bmp = [Drawing.Bitmap]::new($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, [Drawing.Rectangle]::new(0, 0, $form.Width, $form.Height))
        $bmp.Save($env:PCX_GUI_SHOT); $bmp.Dispose()
    }

    # --- 移除 ---
    Select-Mcp 'fake'
    $script:Answers.Enqueue($false)
    $script:GuiUI.BtnMcpRemove.PerformClick(); Wait-Gui
    Check '移除時按「否」不刪' ((Get-Reg)['tst-w']['mcp'].ContainsKey('fake')) $null
    $script:Answers.Enqueue($true)
    $script:GuiUI.BtnMcpRemove.PerformClick(); Wait-Gui
    Check '移除時按「是」刪除並更新清單' (-not (Get-Reg)['tst-w']['mcp'].ContainsKey('fake') -and (Get-McpRows) -notcontains 'fake' -and (Get-McpRows) -contains 'bl') $null

    # --- 子行程永遠不能登記 (精靈的子行程 stdin 被重導) ---
    $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($x in @('-NoProfile', '-File', $pcx, 'mcp', 'add', 'tst-w', 'x', 'x-mcp')) { $psi.ArgumentList.Add($x) }
    $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
    $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false); $psi.Environment['PCX_UTF8_OUT'] = '1'
    $p = [Diagnostics.Process]::Start($psi); $p.StandardInput.Write("y`n"); $p.StandardInput.Close()
    $o = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
    Check '精靈這種子行程執行 pcx mcp add 會被拒絕' ($p.ExitCode -eq 1 -and $o -match 'MCP_NEEDS_USER' -and -not (Get-Reg)['tst-w']['mcp'].ContainsKey('x')) $o
}
catch { Check "未預期的錯誤: $_ $($_.InvocationInfo.PositionMessage)" $false $null }
finally {
    $drv.Stop()
    if ($script:GuiUI.Timer) { $script:GuiUI.Timer.Stop() }
    if ($form) { $form.Dispose() }
}
if ($fail) { Write-Host "`n$fail 項失敗" -ForegroundColor Red; exit 1 }
Write-Host "`n全部通過" -ForegroundColor Green
