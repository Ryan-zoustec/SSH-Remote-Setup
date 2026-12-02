#Requires -Version 7
<#
  測試用的假 ssh (由 PCX_SSH_EXE 指定)，不連到任何電腦。
  忽略 -o 選項與主機名稱，只看最後一個參數 (遠端指令) 決定行為：
    uname -s / sudo -n ...   模擬 pcx add 的連線測試 (Linux、有免密碼 sudo)
    fake-mcp                 簡單的 stdio MCP：回應 initialize 與 tools/list，stdin 結束就離開
    noisy-mcp                同上，但先在 stdout 印一行非 JSON 文字 (模擬 profile/.bashrc 輸出)
    hang-mcp                 讀取輸入但從不回應 (測逾時)
    dead-mcp                 程式不存在 (結束碼 127)
    conn-fail                連線逾時 (結束碼 255，訊息與真的 ssh 相同)
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
$cmd = $args[-1]
$hostArg = if ($args.Count -ge 2) { "$($args[-2])" } else { '' }
function Out([string]$s) { [Console]::Out.Write($s + "`n"); [Console]::Out.Flush() }

# pcx mcp scan：讀完 stdin 的掃描腳本 (存到 PCX_FAKE_LOG 供測試檢查)，回傳假的設定檔內容
if ($cmd -eq 'bash -s' -or $cmd -match 'ReadToEnd') {
    $script = [Console]::In.ReadToEnd()
    if ($env:PCX_FAKE_LOG) { [IO.File]::WriteAllText($env:PCX_FAKE_LOG, $script) }
    # pcx doctor / repair：回傳固定的 PCXCHK 結果 (文字以 base64 編碼，與 repair-remote.ps1 -Machine 相同)
    if ($script -match '\} -Mode (Check|Fix) -Machine') {
        $mode = $Matches[1]
        $b = { param($s) [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
        Out ("PCXCHK OK SSHD_RUNNING " + (& $b 'sshd 服務執行中'))
        if ($mode -eq 'Fix') {
            Out ("PCXCHK OK FIXED " + (& $b '已修正防火牆規則: Profile'))
            Out ("PCXCHK INFO RECHECK " + (& $b '修復後重新檢查:'))
            Out ("PCXCHK OK SSHD_RUNNING " + (& $b 'sshd 服務執行中'))
            Out 'PCXCHK-SUMMARY fail=0 warn=0 fixable=0'
        } else {
            Out ("PCXCHK FAIL FIREWALL_PROFILE_MISMATCH " + (& $b '規則只套用在「Private」網路  → 可自動修復: 讓規則套用在所有網路設定檔 (來源限制不變)'))
            Out 'PCXCHK-SUMMARY fail=1 warn=0 fixable=1'
        }
        exit 0
    }
    if ($script -notmatch 'PCXSCAN-END') { [Console]::Error.WriteLine('fake-ssh: unexpected script'); exit 1 }
    $win = $cmd -ne 'bash -s'
    $home2 = if ($win) { 'C:\Users\t' } else { '/home/t' }
    $p = { param($w, $l) if ($win) { "$home2\$w" } else { "$home2/$l" } }
    $files = [ordered]@{
        (& $p 'AppData\Roaming\Claude\claude_desktop_config.json' '.config/Claude/claude_desktop_config.json') = @'
{ "mcpServers": {
    "blender": { "command": "uvx", "args": ["blender-mcp"] },
    "fs": { "command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "C:\\Users\\a b"] },
    "gh": { "command": "node", "args": ["server.js", "--api-key", "sk-abcdefghijklmnop1234"], "env": { "GITHUB_TOKEN": "ghp_SECRETVALUE123456" } },
    "remote": { "url": "https://example.com/mcp" }
} }
'@
        (& $p '.claude.json' '.claude.json') = '{"numStartups":3,"projects":{"D:/proj":{"mcpServers":{"unity":{"command":"unity-mcp","args":[]}}}}}'
        (& $p '.cursor\mcp.json' '.cursor/mcp.json') = "// cursor`n{ `"mcpServers`": { `"blender`": { `"command`": `"uvx`", `"args`": [`"blender-mcp`"] } } }"
        (& $p '.gemini\settings.json' '.gemini/settings.json') = '{ not json'
        (& $p '.codex\config.toml' '.codex/config.toml') = @'
model = "x"

[mcp_servers.docs]
command = "uvx"
args = ["docs-mcp", "--root", 'D:\docs']

[mcp_servers.docs.env]
DOCS_KEY = "abc"
'@
    }
    foreach ($k in $files.Keys) { Out ("PCXSCAN-FILE`t$k`t" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($files[$k]))) }
    Out "PCXSCAN-SKIP`t$home2/big.json`t9999999"
    Out 'PCXSCAN-END'
    exit 0
}

switch -Regex ($cmd) {
    # pcx status：依主機名稱 (倒數第二個參數) 模擬不同結果
    '^echo pcx-ok$' {
        $h = $hostArg
        if ($h -like '*-down') { [Console]::Error.WriteLine("ssh: connect to host 192.0.2.1 port 22: Connection timed out"); exit 255 }
        if ($h -like '*-refused') { [Console]::Error.WriteLine("ssh: connect to host 127.0.0.1 port 22: Connection refused"); exit 255 }
        if ($h -like '*-rejected') { [Console]::Error.WriteLine("t@127.0.0.1: Permission denied (publickey,password)."); exit 255 }
        Out 'pcx-ok'; exit 0
    }
    '^hostname$' { Out 'TST-HOST'; exit 0 }
    '^uname -s$' {
        if ($hostArg -like '*-down') { [Console]::Error.WriteLine('ssh: connect to host 198.51.100.7 port 22: Connection timed out'); exit 255 }
        Out 'Linux'; exit 0
    }
    '^sudo -n' { Out 'PCX_SUDO_OK'; exit 0 }
    '^conn-fail$' { [Console]::Error.WriteLine('ssh: connect to host 192.0.2.9 port 22: Connection timed out'); exit 255 }
    '^dead-mcp$' { [Console]::Error.WriteLine('bash: line 1: dead-mcp: command not found'); exit 127 }
    '^hang-mcp$' { while ($null -ne [Console]::In.ReadLine()) { }; exit 0 }
    '^(fake|noisy)-mcp$' {
        [Console]::Error.WriteLine('fake-mcp started')
        if ($cmd -eq 'noisy-mcp') { Out 'Welcome to PC2 (profile output)' }
        while ($null -ne ($line = [Console]::In.ReadLine())) {
            if (-not $line.Trim()) { continue }
            $m = $line | ConvertFrom-Json -AsHashtable
            if (-not $m.ContainsKey('id')) { continue }   # 通知不需回應
            $res = switch ($m['method']) {
                'initialize' { @{ protocolVersion = '2025-06-18'; capabilities = @{ tools = @{} }; serverInfo = @{ name = 'fake-mcp'; version = '0.1' } } }
                'tools/list' { @{ tools = @(@{ name = 'render'; description = "算圖：輸出中文 ✓`n第二行"; inputSchema = @{ type = 'object' } }, @{ name = 'echo'; description = 'echo text'; inputSchema = @{ type = 'object' } }) } }
                default { $null }
            }
            if ($null -eq $res) { Out (@{ jsonrpc = '2.0'; id = $m['id']; error = @{ code = -32601; message = 'not found' } } | ConvertTo-Json -Compress -Depth 10) }
            else { Out (@{ jsonrpc = '2.0'; id = $m['id']; result = $res } | ConvertTo-Json -Compress -Depth 10) }
        }
        exit 0
    }
    default { [Console]::Error.WriteLine("fake-ssh: unknown command: $cmd"); exit 1 }
}
