#Requires -Version 7
<#
  版號顯示的隔離測試：pcx install 寫入 version.json、已安裝的副本 (沒有 .git) 讀得到提交編號與 tag、
  pcx help / pcx version / 視窗精靈標題列顯示版號、找不到時顯示「未知」。
  不碰真正的 ~\.pcx、PATH 與 npm 資料夾：HOME / USERPROFILE / APPDATA 指到暫存資料夾，PATH 先放暫存的 npm 資料夾 (讓 pcx install 把入口檔放那裡)。
  執行: pwsh -NoProfile -File tests\version-display.tests.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..' | Resolve-Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("pcx-ver-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$pwshExe = (Get-Process -Id $PID).Path
$fail = 0
function Check([string]$what, [bool]$ok, $detail) {
    if ($ok) { Write-Host "PASS  $what" -ForegroundColor Green }
    else { Write-Host "FAIL  $what" -ForegroundColor Red; if ($null -ne $detail) { Write-Host "      $detail" }; $script:fail++ }
}

$src   = Join-Path $tmp 'src'      # 模擬專案資料夾 (git)
$plain = Join-Path $tmp 'plain'    # 模擬沒有 .git 的來源 (例如下載的 zip)
$work  = Join-Path $tmp 'work'     # 執行指令時的目前資料夾 (不是專案資料夾)
$npm   = Join-Path $tmp 'appdata/npm'
$inst  = Join-Path $tmp '.pcx'
New-Item -ItemType Directory -Force $src, $plain, $work, $npm | Out-Null
$files = Get-ChildItem $root -File | Where-Object { $_.Extension -in '.ps1', '.sh' -or $_.Name -like 'WIZARD*.cmd' }
$files | Copy-Item -Destination $src
$files | Copy-Item -Destination $plain

# 以隔離的環境執行 pcx (新行程，讓 $HOME 跟著 USERPROFILE 改)
function Invoke-Pcx([string]$script, [string[]]$argv, [string]$cwd = $work) {
    $psi = [Diagnostics.ProcessStartInfo]::new($pwshExe)
    foreach ($x in @('-NoProfile', '-File', $script) + $argv) { $psi.ArgumentList.Add($x) }
    $psi.WorkingDirectory = $cwd
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.Environment['HOME'] = $tmp; $psi.Environment['USERPROFILE'] = $tmp
    $psi.Environment['APPDATA'] = (Join-Path $tmp 'appdata')
    $psi.Environment['PATH'] = "$npm;$env:PATH"
    $p = [Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
    [pscustomobject]@{ Code = $p.ExitCode; Out = "$out$err" }
}
function Get-VersionLine([string]$text) { ($text -split "`r?`n" | Where-Object { $_ -match '^版本' } | Select-Object -First 1) }

try {
    # ---- 建立 git 專案資料夾並打 tag ----
    $g = @('-C', $src, '-c', 'user.name=pcx-test', '-c', 'user.email=pcx-test@example.invalid', '-c', 'commit.gpgsign=false', '-c', 'tag.gpgsign=false')
    git -C $src init -q -b main 2>$null; if ($LASTEXITCODE) { git -C $src init -q }
    git @g add -A; git @g commit -q -m 'test'; git @g tag v9.9-test
    $commit = (git -C $src rev-parse --short HEAD).Trim()

    # ---- 從 git 專案資料夾安裝 ----
    $r = Invoke-Pcx (Join-Path $src 'pcx.ps1') @('install') $src
    Check 'pcx install 成功' ($r.Code -eq 0) $r.Out
    Check 'pcx install 的訊息帶版號' ($r.Out -match [regex]::Escape("版本 $commit (v9.9-test)")) $r.Out
    Check '入口檔放在暫存的 npm 資料夾 (沒有動到真正的 PATH)' (Test-Path (Join-Path $npm 'pcx.cmd')) $null
    $vf = Join-Path $inst 'version.json'
    Check 'pcx install 寫入 ~\.pcx\version.json' (Test-Path $vf) $null
    $j = Get-Content $vf -Raw | ConvertFrom-Json
    Check 'version.json 的提交編號正確' ($j.commit -eq $commit) "commit=$($j.commit) 預期=$commit"
    Check 'version.json 的 tag 正確' ($j.tag -eq 'v9.9-test') "tag=$($j.tag)"
    Check 'version.json 沒有標成含未提交的修改' ($j.dirty -eq $false) "dirty=$($j.dirty)"
    Check '已安裝的資料夾沒有 .git (版號只能靠版本檔)' (-not (Test-Path (Join-Path $inst '.git'))) $null

    # ---- 已安裝的副本：pcx help / pcx version ----
    $instPcx = Join-Path $inst 'pcx.ps1'
    $r = Invoke-Pcx $instPcx @('help')
    $line = Get-VersionLine $r.Out
    Check 'pcx help 顯示提交編號與 tag' ($line -match [regex]::Escape("版本: $commit (v9.9-test)")) $line
    $r = Invoke-Pcx $instPcx @('version')
    $line = Get-VersionLine $r.Out
    Check 'pcx version 顯示提交編號與 tag' ($line -match [regex]::Escape("$commit (v9.9-test)")) $line
    Check 'pcx version 的已安裝副本那行也有版號' ($r.Out -match [regex]::Escape("(版本 $commit (v9.9-test)，更新於")) $r.Out

    # ---- 視窗精靈標題列 (只算標題，不開視窗) ----
    $guiLine = (Get-Content (Join-Path $inst 'pcx-gui.ps1') | Where-Object { $_ -match '^\$GuiTitle\s*=' } | Select-Object -First 1)
    $probe = Join-Path $tmp 'gui-title.ps1'
    Set-Content $probe -Encoding utf8BOM -Value @"
`$null = . '$instPcx' list
$guiLine
[Console]::Out.Write("TITLE=`$GuiTitle")
"@
    $r = Invoke-Pcx $probe @()
    $title = ($r.Out -split "`r?`n" | Where-Object { $_ -like 'TITLE=*' }) -replace '^TITLE=', ''
    Check '視窗精靈標題列帶版號' ($title -match [regex]::Escape("[版本 $commit (v9.9-test)]")) $r.Out

    # ---- 專案資料夾有未提交的修改：直接從 git 讀，標示出來 ----
    Add-Content (Join-Path $src 'pcx-gui.ps1') '# local change'
    $r = Invoke-Pcx (Join-Path $src 'pcx.ps1') @('help') $src
    $line = Get-VersionLine $r.Out
    Check '專案資料夾有未提交修改時標示「含未提交的修改」' ($line -match [regex]::Escape("$commit (v9.9-test, 含未提交的修改)")) $line
    git -C $src checkout -q -- pcx-gui.ps1

    # ---- 沒有 tag 時只顯示提交編號 ----
    git -C $src tag -d v9.9-test | Out-Null
    $r = Invoke-Pcx (Join-Path $src 'pcx.ps1') @('help') $src
    $line = Get-VersionLine $r.Out
    Check '沒有 tag 時只顯示提交編號' ($line -match "^版本: $commit\s+\(pcx version") $line

    # ---- 舊版安裝 (只有 source.json，沒有 version.json)：沿用 source.json 的提交編號 ----
    Remove-Item $vf
    $r = Invoke-Pcx $instPcx @('help')
    $line = Get-VersionLine $r.Out
    Check '舊版安裝沒有 version.json 時改讀 source.json 的提交編號' ($line -match "^版本: $commit\s") $line

    # ---- 什麼都沒有：顯示「未知」 ----
    Remove-Item (Join-Path $inst 'source.json')
    $r = Invoke-Pcx $instPcx @('help')
    $line = Get-VersionLine $r.Out
    Check '找不到版本資訊時 pcx help 顯示「未知」' ($line -match '^版本: 未知') $line
    $r = Invoke-Pcx $instPcx @('version')
    Check '找不到版本資訊時 pcx version 顯示「未知」' ((Get-VersionLine $r.Out) -match '未知') $r.Out
    Set-Content $vf '{ 這不是 JSON' -Encoding utf8NoBOM
    $r = Invoke-Pcx $instPcx @('help')
    Check 'version.json 損毀時不會出錯，顯示「未知」' ($r.Code -eq 0 -and (Get-VersionLine $r.Out) -match '^版本: 未知') $r.Out

    # ---- 從沒有 .git 的來源安裝：版本檔寫入空值，顯示「未知」(不會沿用上一次安裝的提交編號) ----
    $r = Invoke-Pcx (Join-Path $plain 'pcx.ps1') @('install') $plain
    Check '從沒有 .git 的資料夾安裝成功' ($r.Code -eq 0) $r.Out
    $j = Get-Content $vf -Raw | ConvertFrom-Json
    Check '沒有 .git 時 version.json 的提交編號為空' ($null -eq $j.commit) "commit=$($j.commit)"
    $r = Invoke-Pcx $instPcx @('help')
    Check '沒有 .git 安裝後 pcx help 顯示「未知」' ((Get-VersionLine $r.Out) -match '^版本: 未知') (Get-VersionLine $r.Out)
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($fail) { Write-Host "`n$fail 項失敗" -ForegroundColor Red; exit 1 }
Write-Host "`n全部通過" -ForegroundColor Green
