# SSH-Remote-Setup 開發資訊

> 用途：記錄這個工具的目標、架構、設計決策、已驗證與未驗證的部分、已知限制，方便日後維護或交接。
> 使用說明見 [README.md](README.md)；給 AI 的操作指引見 [AI-GUIDE.md](AI-GUIDE.md)。
> 最後整理日期：2026-11-23。目前沒有版本號。

## 1. 目標與範圍

- 讓 **PC1** 上的 AI CLI（Codex，可用自訂別名 `cloude` 啟動）能透過 SSH 操作 **PC2**，並讀回完整輸出與結束碼。
- PC2 只需開 OpenSSH，不安裝 AI、不登入任何帳號。
- 環境：區網、網線直連、VPN、雲端 VM、跳板機；PC2 以 Windows 為主，可能是 Ubuntu。
- 要求：設定與操作盡量簡單；用完可**一鍵完整移除**；遇到無法自行解決的狀況要明確提出需求（`errorRequest`）。
- 不在範圍：手機直接執行 `pcx`、一對多廣播指令（使用者明確表示不需要）、自動升級 OpenSSH、即時串流輸出（評估後省略）。

## 2. 檔案一覽

| 檔案 | 在哪台執行 | 作用 |
|---|---|---|
| `pcx.ps1` | PC1（PowerShell 7） | 主程式：安裝、產生 PC2 安裝資料夾、註冊、執行指令、傳檔、檢測、清理、移除 |
| `WIZARD.cmd` | PC1（雙擊） | 啟動 `pcx gui` 視窗精靈（隱藏主控台） |
| `WIZARD-TEXT.cmd` | PC1（雙擊） | 啟動 `pcx wizard` 文字互動精靈（備援） |
| `pcx-gui.ps1` | PC1 | 視窗精靈本體（WinForms），由 `pcx gui` 以 dot-source 載入，不單獨執行 |
| `setup-remote.ps1` | PC2 Windows（管理員） | 安裝/啟動 OpenSSH Server、防火牆、寫入公鑰、預設 shell，並記錄原狀態 |
| `remove-remote.ps1` | PC2 Windows（管理員） | 依記錄的原狀態還原所有變更 |
| `setup-remote.sh` | PC2 Ubuntu | 安裝 `openssh-server`、ufw、公鑰、可選免密碼 sudo，並記錄原狀態 |
| `remove-remote.sh` | PC2 Ubuntu | 依記錄的原狀態還原所有變更 |
| `README.md` | — | 使用者說明 |
| `AI-GUIDE.md` | — | 給 AI 的逐步指引與規則 |
| `DEVELOPMENT.md` | — | 本文件 |

使用說明內建於 `pcx.ps1`（`$GuideText` 各節，與 README / AI-GUIDE 內容一致；改文件時要一併更新）：`pcx help [主題]` 印出完整說明，`pcx guide [名稱]` 是唯讀的引導流程，依 PC1 環境、全域指令、金鑰、`hosts.json`（含 `admin`、`hardened` 欄位；`hardened` 由 `pcx harden` 驗證成功後寫入）與 `AGENTS.md` 判斷進度並印出下一步。`pcx wizard`（`WIZARD.cmd` 雙擊啟動）是 Windows 互動精靈：以 `Read-Host` 問答，每一步用子行程呼叫 `pcx <功能>`（子行程 stdin 為空，不會吃到使用者輸入），輸出含 `[errorRequest:` 時停下說明；偵測到 stdin 被重導（AI 工具）就拒絕執行，測試時可設 `PCX_WIZARD_STDIN=1` 以管線餵答案。PC2 選 Ubuntu 時改顯示 `pcx guide`。

`pcx gui`（`WIZARD.cmd` 雙擊啟動）是同一套流程的 WinForms 視窗版，程式在 `pcx-gui.ps1`，由 `pcx.ps1` 以 dot-source 載入，所以直接沿用 `Get-Hosts`、`Get-HostTargets`、`Find-SameHost` 等函式做清單與重複主機防呆。每個步驟一樣以子行程執行 `pcx <功能>`（stdin 立即關閉，`Confirm-Yes` 一律當成「否」，所以 teardown 由視窗先要求輸入名稱再帶 `-Yes`）。子行程輸出不用 `DataReceived` 事件（那在別的執行緒，PowerShell 腳本區塊不能在那裡跑），而是 UI 執行緒上的 `Windows.Forms.Timer` 每 100 ms 輪詢 `ReadLineAsync`，視窗不會凍結；步驟完成後以 continuation 腳本區塊接續下一步。子行程設 `PCX_UTF8_OUT=1`，`pcx.ps1` 開頭據此把 `[Console]::OutputEncoding` 設成 UTF-8，避免沒有主控台視窗時字碼頁不確定造成中文亂碼。`WIZARD.cmd` 用 `start ... -WindowStyle Hidden` 啟動，載入失敗時 `pcx gui` 會跳對話框建議改用 `WIZARD-TEXT.cmd`。

防多開：`pcx-gui.ps1` 開視窗前先取得具名 Mutex `Local\pcx-gui-<使用者 SID>`（`Enter-GuiSingleInstance`）。`Local\` 讓每個登入工作階段各自一把鎖，加上 SID 讓不同使用者互不影響（遠端桌面 / 快速切換使用者時各自可開一個精靈）。取不到鎖代表同工作階段已有精靈：`Show-GuiExistingInstance` 以 `FindWindow` 找標題為 `$GuiTitle` 的主視窗，最小化時還原、有開著的對話框就帶到該對話框（`GetLastActivePopup`），再 `SetForegroundWindow` 後以 exit 0 結束；等 5 秒仍找不到（前一個還在啟動）才跳「精靈已經開著了」提示。Mutex 是核心物件，精靈當掉或被結束時作業系統會自動釋放；若當時還有其他 handle，`WaitOne` 會擲出 `AbandonedMutexException`，此時鎖已歸新行程，視為取得成功。鎖在 `finally` 釋放。改主視窗標題時一律改 `$GuiTitle`，否則找不到既有視窗。`pcx gui`（終端機）與 `WIZARD.cmd` 共用同一把鎖。

視窗精靈的遠端 MCP：選取電腦後，電腦清單下方的第二個 ListView 直接讀 `hosts.json` 顯示 `mcp` 登記（等同 `pcx mcp list`，不連線）。掃描、測試、設定、移除都以子行程執行 `pcx mcp ...`；掃描與設定加 `-Json`，精靈用 `ConvertFrom-Json` 解析後顯示在表格 / 設定視窗（這兩步以 `Quiet` 執行：輸出不逐行印到輸出區，失敗時才補印）。登記是例外：子行程的 stdin 被重導，`pcx mcp add` 必定拒絕，所以精靈在自己的行程呼叫 `Save-McpEntry`，前面一律先跳 `Confirm-GuiMcpRegister` 確認視窗（內容同 `Register-Mcp`，預設按鈕「否」）。能點按鈕的就是使用者本人，這與終端機輸入 y 等價；AI 不能開精靈（`pcx gui` 在 stdin 被重導時拒絕）。

`pcx invite` 會把 `setup-*` / `remove-*` 原樣複製成「給 PC2 的明文資料夾」（`pcx-pc2-windows` 或 `pcx-pc2-ubuntu`，內含 `pcx.pub`、`INSTALL.cmd` / `install.sh`、`REMOVE.cmd` / `remove.sh`、`README.txt`）。Windows 資料夾另含 `OpenSSH-<Win64|ARM64>-v*.msi` 與 `openssh-msi.sha256`：PC2 預設視為離線，`Get-OpenSshMsi` 在 PC1 從 GitHub releases API 取最新 Win32-OpenSSH MSI，核對 API 的 `digest` (SHA256) 與 Microsoft Authenticode 簽章，快取於 `~\.pcx\cache`；`setup-remote.ps1` 沒有 sshd 服務時先比對 SHA256 再 `msiexec /i ... ADDLOCAL=Server /qn`，停用 MSI 自帶、對所有來源開放的防火牆規則，並在狀態檔記 `installMethod=msi` 與 `msiProductCode` 供移除。`-NoBundle` 改走 Windows Update。`-SingleFile` 才會產生 base64 內嵌的單一檔案（不內附 MSI）。

## 3. 架構與資料流

```
PC1: AI CLI ──呼叫──> pcx.ps1 ──ssh/scp──> PC2: sshd ──> 指令
                         │                    ▲
                         └─ ~/.ssh/config 別名 + 專用金鑰 id_ed25519_pcx
```

1. `pcx invite` 在 PC1 建立專用 ed25519 金鑰（註解固定為 `pcx`），把公鑰與腳本放進資料夾。
2. 使用者把資料夾搬到 PC2 執行，PC2 開 SSH 並授權這把公鑰。
3. `pcx add` 寫入 `~/.ssh/config` 的區塊並測試連線；偵測作業系統（`uname -s`）與管理員/sudo 狀態，寫入 `hosts.json`。
4. `pcx <名稱> "<指令>"` 以 `ssh -T` 執行，stdin 關閉，有總逾時；輸出後印 `[exit code: N]`。

### 狀態存放位置

| 位置 | 內容 |
|---|---|
| PC1 `~\.pcx\hosts.json` | `{名稱: {os, admin, hardened, addr, user, port, computer, mac, mcp}}`；`addr/user/port` 讓 ssh 設定區塊遺失時仍能給出復原指令，`computer`（遠端 `hostname`）與 `mac`（PC1 的 ARP 表）供 IP 變動時比對；每次寫入前留 `hosts.json.bak` |
| PC1 `~\.pcx\` | `pcx install` 複製的腳本；`pcx.cmd` 捷徑（優先放 `%APPDATA%\npm`，否則放此處並加入使用者 PATH） |
| PC1 `~/.ssh/config` | 以 `# >>> pcx 名稱 >>>` 到 `# <<< pcx 名稱 <<<` 包住的區塊 |
| PC1 `~/.ssh/id_ed25519_pcx(.pub)` | 專用金鑰（無密碼） |
| PC2 Windows `%ProgramData%\ssh\pcx-state.json` | `installedServer, wasRunning, firewallExisted, prevRemoteAddress, prevEnabled, prevDefaultShell, setDefaultShell, passwordDisabled, tokenFilterSet, prevTokenFilter` (後兩者：LocalAccountTokenFilterPolicy 是否由 pcx 設定、原值；原本不存在記為 null，移除時刪除) |
| PC2 Windows 其他 | `administrators_authorized_keys`、防火牆規則 `OpenSSH-Server-In-TCP`、`sshd_config.pcx-bak`、暫時的排程工作 `pcx-remove` / `pcx-restart` |
| PC2 Ubuntu `/etc/ssh/pcx-state` | `installed_server`、`was_active`、`ufw=規則`、`sshd_match`、`password_disabled`、`sudoers` |
| PC2 Ubuntu 其他 | `~/.ssh/authorized_keys`、`/etc/ssh/sshd_config.d/00-pcx.conf`（舊版為 `99-remote.conf`，移除時一併刪除）、`/etc/ssh/sshd_config` 最後以 `# >>> pcx >>>` / `# <<< pcx <<<` 包住的 `Match Address` 區塊、`/etc/sudoers.d/pcx` |

## 4. pcx 指令對照

| 指令 | 說明 |
|---|---|
| `install` | 複製腳本到 `~\.pcx`，建立 `pcx.cmd` |
| `invite windows\|ubuntu` | 產生給 PC2 的資料夾；選項 `-AllowFrom`、`-DisablePassword`、`-UpgradeServer`、`-PasswordlessSudo`、`-SingleFile`、`-Out`、`-Arch`、`-NoBundle`、`-SkipInstall` |
| `add 名稱 user@主機` | 註冊並測試；選項 `-Port`、`-Key`、`-Jump`；同一台（位址+埠+帳號+跳板機）已用別的名稱註冊時回報 `DUPLICATE_HOST`，`-Force` 才並存 |
| `<名稱> "<指令>"` / `-File` | 遠端執行；`-RunTimeout`（預設 120）、`-Timeout`（連線，預設 60）、`-Encoding` |
| `put` / `get` | 以 `scp -r` 傳檔 |
| `harden 名稱` | 確認金鑰可登入後關閉密碼登入，再驗證一次 |
| `list` / `status` / `clean` | 列出（含連線目標、admin，並標出同一台主機的多個名稱）、平行檢測存活（連不上的再用 `Get-NetDiag` 診斷：ping、ARP、TCP、電腦名稱/MAC 比對；`-Scan` 掃 /24）、清理已失效的註冊 |
| `forget`（舊名 `remove`）/ `teardown` / `uninstall` | 只刪本機註冊、不連 PC2 / 移除遠端存取（同一台的其他名稱先警告確認，成功後一併取消註冊）/ 全部移除（同一台只 teardown 一次）。forget 與 teardown 都先列出並確認（`-Yes` 略過），刪除前寫入 `removed.jsonl`，刪除後印出復原指令 |
| `agents` | 在 `AGENTS.md` 寫入給 AI 的使用規則 |
| `mcp scan\|config -Json` | 給視窗精靈：scan 輸出 `{host, os, notes, candidates[{index, name, code, where, status(ok/registered/secret/http/nocommand), display, command, masked, envKeys, registeredAs}]}`，只列出不登記；`command` 只在 `ok` 時提供完整指令（機密項目不外洩）。config 輸出 `{server, claudeCode, codex, json}` |
| `mcp scan` | 唯讀：把已知 MCP 設定檔 (Claude Desktop、`~/.claude.json` 含 projects、Cursor、Windsurf、VS Code、Gemini CLI、Codex TOML) 以 base64 傳回 PC1 解析，PC2 不需 jq/python；超過 5 MB 略過。參數疑似機密以 `***` 隱藏且不可自動登記，env 只列名稱；組指令時依 PC2 shell 加引號 (`Join-McpCommand`)；登記沿用 `Register-Mcp` 的逐一確認 |
| `mcp add\|list\|remove\|test\|config\|run` | 遠端 stdio MCP：登記存在 `hosts.json` 的 `<名稱>.mcp.<代號> = {command, added}`；`add` 要人親自輸入 y（stdin 被重導時拒絕，測試用 `PCX_MCP_STDIN=1`）；`test` 送 initialize + tools/list（預設 30 秒，`-RunTimeout` 可調）；`config` 只印設定；`run` 給 MCP 用戶端呼叫 |

結束碼：`124` 逾時、`255` ssh 連線層失敗、`3` harden 前置條件不足（遠端腳本內）、`1` 一般失敗。

## 5. 設計決策與理由

| 決策 | 理由 |
|---|---|
| 以 OpenSSH 為通道，不自製常駐程式 | 標準、可稽核，PC2 不需額外程式；任何 SSH 客戶端都能用 |
| 專用金鑰、不重用使用者既有金鑰 | 可單獨撤銷與清理；`pcx` 只刪註解為 `pcx` 的授權行 |
| 預設輸出「明文資料夾」，不用 base64 | base64 + `[scriptblock]::Create` 是惡意程式常見手法，易被 AMSI/防毒誤判；明文可被人與防毒檢視 |
| 安裝時記錄「原本狀態」，移除依此還原 | 避免關掉原本就在用的 SSH、或蓋掉使用者原有的防火牆/設定 |
| 遠端移除用排程工作（Windows）/ `setsid`（Ubuntu）延遲執行 | 移除會停掉正在使用的 SSH 連線，必須脫離該連線才不會中途中斷 |
| 密碼登入預設不關，改由 `pcx harden` 關閉 | 避免金鑰沒生效時鎖死；`harden` 先驗證金鑰，事後驗證金鑰仍可登入，並以 `PubkeyAuthentication=no` 連線讀 `Permission denied (...)` 確認伺服器不再提供 password / keyboard-interactive |
| Ubuntu 的 sshd drop-in 用 `00-pcx.conf` | sshd 對同一設定採用最先讀到的值，`sshd_config.d/*.conf` 依檔名排序；用 `99-` 會被 `50-cloud-init.conf` 的 `PasswordAuthentication yes` 蓋過 |
| 金鑰加 `from="<來源>",restrict` | 私鑰外流也無法從允許來源以外使用，且禁止轉發；`LocalSubnet` 對應私有網段而不是當下的網段，避免 PC2 換網路後被鎖在外面 |
| Ubuntu 在 `sshd_config` 最後加 `Match Address` 區塊 | 不依賴 ufw：不在允許來源的連線不接受密碼登入。Match 區塊必須在檔案最後（放在 drop-in 會把主設定檔後面的內容變成條件式），寫入後以 `sshd -t` 檢查，失敗就移除 |
| 防火牆預設只允許區網（`LocalSubnet`），可用 `-AllowFrom` 指定 | 降低暴露面；雲端/VPN 時由使用者明確指定來源 |
| 公網位址不做 `-Scan` | 雲端主機的同 /24 網段是別人的主機，掃描等於對陌生主機做連接埠掃描，也可能違反雲端業者的使用條款。私有位址判斷：10/8、172.16/12、192.168/16、100.64/10、127/8、169.254/16、IPv6 ULA / link-local |
| `add -HostKey` 先用 ssh-keyscan 比對指紋，相符才寫 `known_hosts` 並設 `StrictHostKeyChecking yes` | 公網上第一次連線的 `accept-new` 有被冒充的風險；沒給 `-HostKey` 時維持 `accept-new`，公網主機印出 `[hint:HOSTKEY_TOFU]` 指紋請使用者比對。經跳板機時 PC1 讀不到目標主機金鑰，所以不支援 |
| Linux harden 重新載入 `ssh`，失敗再試 `sshd`；`sshd_config` 沒有 `Include sshd_config.d` 時停下 | Debian/Ubuntu 的服務叫 `ssh`，Amazon Linux/RHEL/Fedora 叫 `sshd`；CentOS 7、Amazon Linux 2 等舊版不讀 drop-in，寫了也不會生效 |
| 不自動升級 OpenSSH，預設只檢查並提醒；`-UpgradeServer` 才升級 | 升級會重啟 sshd、可能連帶升級相依套件，不應在使用者不知情時發生 |
| 遠端指令一律 `-T`、關閉 stdin、有總逾時 | 避免遠端等輸入（sudo 密碼、確認提示）卡住 AI |
| 輸出一次性擷取，不即時串流 | 見第 8 節 |
| 同一台主機不重複註冊（`DUPLICATE_HOST`） | teardown 是針對整台主機（金鑰、防火牆、sshd 設定），同一台有兩個名稱時移除其中一個，另一個也會失效。比對依據是 `~/.ssh/config` 區塊的 HostName/Port/User/ProxyJump；同一台分別用 IP 與電腦名稱註冊時偵測不到 |
| `errorRequest` 固定格式 | 讓 AI 能機器判讀「需要人處理」並停下轉告，不自行繞過 |
| Windows 預設 shell 一律設定（pwsh 7，沒有就 Windows PowerShell） | 否則 OpenSSH 預設是 cmd.exe，PowerShell 語法會失敗 |
| 遠端 MCP 採 stdio（`ssh -T <名稱> <指令>`），不做 `ssh -L` 通道 | pcx 金鑰帶 `restrict`，會擋連接埠轉發；stdio 不開埠、不改 PC2、生命週期跟著用戶端。設計評估見 2026-12-01 的評估文件；HTTP 版 MCP 的 `pcx tunnel` 留待之後 |
| `mcp run` 的 stdin/stdout 直接繼承給 ssh，只重導 stderr | 位元組原樣、即時通過，不經 PowerShell 管線；stderr 即時轉出並留最後 40 行給錯誤分類。stdout 是 JSON-RPC 通道，pcx 的訊息（含 errorRequest）此時一律寫 stderr（`$script:ErrToStderr`） |
| `mcp run` 不套用 `-RunTimeout` | MCP 是長時間連線；用戶端關閉 stdin 時結束，斷線靠 ServerAlive 偵測 |
| `mcp add` 需要人確認 | 防誤用的關卡，不是安全邊界：能執行 pcx 的 AI 本來就能在 PC2 下任意指令 |
| `hosts.json` 以 `ConvertTo-Json -Depth 8` 寫入；重新 `add` 保留 `mcp` | 預設深度 2 會把巢狀的 mcp 登記截斷成字串 |

## 6. errorRequest 代碼

格式：`[errorRequest:代碼]` + `問題` + `需要`。AI 規則：立即停止、原樣轉告使用者、待回覆才繼續。`[hint:...]` 只是提示，AI 可自行處理。

| 來源 | 代碼 |
|---|---|
| `pcx.ps1` | `OPENSSH_MSI_DOWNLOAD_FAILED` `OPENSSH_MSI_UNTRUSTED` `HOST_NOT_REGISTERED` `DUPLICATE_HOST` `SSH_CLIENT_MISSING` `HOSTKEY_CHANGED` `HOSTKEY_MISMATCH` `HOSTKEY_SCAN_FAILED` `KEY_UNREADABLE` `NETWORK_BLOCKED` `DNS_FAILED` `AUTH_REJECTED` `SSH_NOT_RUNNING` `UNREACHABLE` `CONNECT_FAILED` `SUDO_PASSWORD_REQUIRED` `ADMIN_REQUIRED` `NO_ADMIN` `RUN_TIMEOUT` `HARDEN_PRECHECK_FAILED` `HARDEN_FAILED` `HARDEN_VERIFY_FAILED` `HARDEN_NOT_EFFECTIVE` `INVALID_ALLOW_FROM` `TEARDOWN_FAILED` `UNINSTALL_PARTIAL` `MCP_NEEDS_USER` `MCP_NOT_REGISTERED` `MCP_TEST_FAILED` `MCP_SCAN_FAILED` `DOCTOR_FAILED` `REPAIR_NEEDS_LOCAL` `REPAIR_FAILED` `REPAIR_NOT_SUPPORTED`（另有提示 `[hint:MCP_STDOUT_NOISE]` `[hint:VERSION_MISMATCH]` `[hint:HOSTKEY_TOFU]`；診斷行 `[diag:PORT_CLOSED|PORT_FILTERED|NO_RESPONSE|IP_CHANGED|KEY_REJECTED|HOSTKEY_CHANGED|SSH_HANDSHAKE|NO_TARGET|DNS|VIA_JUMP|CLOUD_HINT|SCAN_*]`） |
| `setup-remote.ps1` | `INVALID_ALLOW_FROM` `WINDOWS_UPDATE_DISABLED` `WINDOWS_CAPABILITY_QUERY_FAILED` `WINDOWS_CAPABILITY_QUERY_TIMEOUT` `OPENSSH_NOT_AVAILABLE` `OPENSSH_MSI_ARCH_MISMATCH` `OPENSSH_MSI_HASH_MISMATCH` `OPENSSH_MSI_MISSING` `OPENSSH_NOT_INSTALLED` `OPENSSH_INSTALL_FAILED` `OPENSSH_INSTALL_TIMEOUT` `SSHD_START_FAILED` `SETUP_UNEXPECTED_ERROR` `NO_IP_ADDRESS` |
| `setup-remote.sh` | `INVALID_ALLOW_FROM` `NOT_DEBIAN` `NO_SYSTEMD` `APT_FAILED` `APT_UPGRADE_FAILED` `SSHD_START_FAILED` `SUDOERS_INVALID` `NO_IP_ADDRESS` |
| harden 遠端腳本 | `HARDEN_NO_SUDO` `HARDEN_NO_ADMIN` `HARDEN_FAILED`（Ubuntu：`sshd -t` 失敗，已還原） |

新增代碼時：在對應位置加分支，並同步更新 README 的代碼清單。

## 7. 安全模型

- 登入後的權限：Windows 為管理員（金鑰寫入 `administrators_authorized_keys`），Ubuntu 為安裝時的帳號；加 `-PasswordlessSudo` 等同 root。**PC1 私鑰外洩 = 所有已授權的 PC2 被控制**。
- 專用金鑰沒有密碼（為了免互動）。安裝時在 PC2 的授權行加上 `from="<來源>",restrict`，私鑰外流也只能從允許的來源使用；跨網路使用建議搭配 VPN，並可自行用 `ssh-keygen -p` 加密碼（需搭配 ssh-agent，目前 `pcx` 未整合）。
- 所有 PC2 共用同一把金鑰；雲端 VM 可用 `-Key` 指定各自金鑰。
- 公鑰不是機密，zip 與安裝資料夾裡只有公鑰。
- 2026-11 的 OpenSSH 漏洞 CVE-2026-123158（SSHole）：編號已在 Debian Security Tracker（https://security-tracker.debian.org/tracker/CVE-2026-123158）與 Red Hat CVE 頁面（https://access.redhat.com/security/cve/cve-2026-123158）收錄。依公開報導，主要影響 musl 且無 PAM 的系統（如 Alpine），緩解方式為關閉密碼認證；本工具的 `harden` 對應此緩解。影響範圍細節仍以 OpenSSH 官方公告為準。
- 防毒/EDR：開啟 SSH、改防火牆、以 SYSTEM 排程工作執行腳本等行為，在管理嚴格的環境仍可能被攔截或通報，需先取得 IT 同意。

- Windows PC2 以本機管理員帳號安裝時設定 `LocalAccountTokenFilterPolicy=1`，否則 UAC 遠端限制會讓 SSH 拿到降級 token（`pcx add` 判為 NO_ADMIN）。代價：該機所有本機管理員帳號的網路登入（SMB/WinRM 等）都是完整權限；網域帳號不受此原則影響故不設定。

## 8. 已知限制

| 項目 | 說明 |
|---|---|
| 非即時輸出 | 遠端指令結束後才一次輸出（逾時時保留已讀到的部分）。對 AI 工具無影響，對人看進度不便；若要改，需用 `Process` 的非同步讀取並同步存檔給錯誤分類用 |
| 一般使用者帳號 | Windows 版金鑰只授權管理員帳號；非管理員帳號無法登入或提權 |
| 共用金鑰 | 見第 7 節；目前沒有「新增第二把金鑰」或輪替金鑰的指令（例如給手機用的金鑰需手動加入） |
| `pcx.cmd` 捷徑 | 經 cmd 傳遞參數，含 `%`、`^`、`&` 的指令可能被改寫；複雜指令請用 `-File` |
| 中文 Windows 輸出 | 遠端 cp950 與 UTF-8 不一致時亂碼，需 `-Encoding 950`；ssh.exe 自己的錯誤訊息會以八進位跳脫顯示（僅外觀） |
| 長輸出 | 不截斷，可能塞滿 AI 上下文 |
| Windows 離線/受管環境 | `Add-WindowsCapability` 需連 Windows Update（WSUS、離線、1809 以前、LTSC 都可能失敗），已有 errorRequest 但無自動替代方案 |
| 睡眠 / DHCP | PC2 睡眠會離線，不支援網路喚醒；IP 變動需重新註冊 |
| 手機 | `pcx` 是 PowerShell 7 腳本，不能在手機執行；手機可用 SSH 客戶端直接連 PC2（用獨立金鑰），或經 PC1 跳板 |
| `status` 的測試 | 平行檢測使用 ssh 自己的設定位置，無法用「隔離 HOME」測試註冊於 `~/.ssh/config` 的主機 |

## 9. 測試紀錄

### 已驗證（在開發用的 PC1 上）

- 所有腳本語法：`pcx.ps1`、`setup-remote.ps1`、`remove-remote.ps1`（PowerShell 解析器 0 錯誤）、`setup-remote.sh`、`remove-remote.sh`（`bash -n`）。
- 在隔離的暫存 `HOME`/`APPDATA`（不碰真正的 `~/.ssh`）：
  - `invite windows|ubuntu`（資料夾與 `-SingleFile`）：結構、LF 換行、`pcx.pub` 註解、`INSTALL.cmd` / `install.sh` 內容、內嵌腳本可解碼且語法正確。
  - `install` → `uninstall -Yes`：檔案與使用者 PATH 皆清乾淨。
  - `status`、`clean`（假電腦）：離線判定、預設保留離線、`-IncludeOffline` 才清。
  - errorRequest 路徑：`HOST_NOT_REGISTERED`、`SSH_NOT_RUNNING`、`DNS_FAILED`、`UNREACHABLE`、`RUN_TIMEOUT`；結束碼 255、124、1 正確；`list` 顯示 admin 欄位。
  - 用真實 ssh 的「連線被拒」「逾時」訊息確認分類規則可比對。
- 發現並修正的錯誤：`ServerAliveCountMax` 參數優先序錯誤；`Show-Result` 回傳值混入輸出導致 `exit` 為 0。
- 打包：`SSH-Remote-Setup.zip` 解壓後 7 個檔案逐一比對雜湊一致，且 `pcx.ps1 help` 可執行。**此 zip 是 2026-11-11 的內容，不含本文件**，更新檔案後需重新壓縮並重算 `.sha256`。

### 尚未驗證（需在真正的 PC2 上實測）

- `pcx add`（含 OS 偵測、管理員/sudo 偵測）、`harden`、`teardown`、`uninstall -All`、`put` / `get`、`-File`。
- Windows：實際安裝 OpenSSH、防火牆、`administrators_authorized_keys` 權限、預設 shell、`harden` 以排程工作重啟 sshd、`REMOVE.cmd` 的還原。
- Ubuntu：`apt` 安裝/升級、ufw 規則、`-PasswordlessSudo`、`setsid` 延遲移除、`sudoers.d` 撤銷。
- 開著 Defender / 防毒的 PC2 是否攔截；`INSTALL.cmd` 的 `chcp 65001` 在不同語系下的顯示。
- Codex 沙盒下執行 `pcx`（沙盒使用者可能看不到 `~/.ssh` 與 `~\.pcx`、可能擋網路）。

## 10. 維護與測試方法

- **隔離測試**（避免動到真正的 `~/.ssh`）：先設定 `$env:USERPROFILE` 與 `$env:HOME` 為暫存資料夾，再以 `pwsh -File` 執行；`pcx.ps1` 以 `$HOME` 決定 `~\.pcx` 與 `~\.ssh` 位置。注意 `ssh.exe` 讀的是真正的設定位置。
- **自動測試**：`pwsh -NoProfile -File tests\duplicate-host.tests.ps1`（隔離 HOME，不連線；涵蓋重複註冊、`list` 標示、teardown 警告、`forget`）。
- **遠端 MCP 測試**：`pwsh -NoProfile -File tests\mcp.tests.ps1`（隔離 HOME；環境變數 `PCX_SSH_EXE` 指向 `tests\fake-ssh.ps1`，它模擬 ssh 與一個 stdio MCP，不連線）。涵蓋登記與拒絕、scan (各設定檔格式、合併、引號、機密隱藏、唯讀腳本檢查、勾選登記)、stdout 只有 JSON-RPC、中文原樣、結束碼、逾時、連線失敗分類、設定輸出、重新 add 保留登記。`PCX_SSH_EXE` 影響 `Invoke-Capture`、`mcp` 與 `status` 的平行檢測。
- **視窗精靈 MCP 測試**：`pwsh -NoProfile -File tests\gui-mcp.tests.ps1`（只在 Windows；同樣隔離 HOME 並用 `fake-ssh.ps1`）。真的建立主視窗，確認視窗換成依序回答的替身，掃描結果 / 用戶端設定對話框由計時器自動操作。涵蓋按鈕啟用狀態、清單切換、確認「否」不登記、掃描勾選改代號登記、機密 / HTTP 不可勾、測試、複製到剪貼簿（會還原原本內容）、移除，以及子行程執行 `pcx mcp add` 必被拒絕。設 `PCX_GUI_SHOT=<png>` 可另存主視窗截圖。
- **視窗精靈防多開測試**：`pwsh -NoProfile -File tests\gui-single-instance.tests.ps1`（只在 Windows；隔離 HOME）。以子行程驗證：已持有鎖時另一個行程取不到、不同名稱互不影響、正常釋放與被強制結束後都能再開、abandoned Mutex 視為取得、從另一個行程還原最小化的視窗，以及已有精靈時再執行 `pcx gui` 會立刻 exit 0。你自己開著精靈時，最後的「帶到前景」那項會略過（你的精靈會被帶到前景），關掉精靈重跑即可完整測試。
- **遠端 MCP 尚未實機驗證**：Windows PC2 的 PowerShell 預設 shell (`pwsh -c`) 是否原樣轉送位元組、profile 是否印出文字、用戶端關閉後遠端程序是否結束；Ubuntu 也未測。
- **版號顯示測試**：`pwsh -NoProfile -File tests\version-display.tests.ps1`（隔離 HOME / USERPROFILE / APPDATA，PATH 先放暫存的 npm 資料夾，不動真正的 `~\.pcx` 與 PATH）。在暫存資料夾建 git 專案並打 tag，驗證 `pcx install` 寫入 `version.json`（提交編號短碼、tag、是否含未提交修改）、已安裝副本的 `pcx help` / `pcx version` / 視窗精靈標題列顯示版號、專案資料夾有未提交修改時標示、舊版安裝改讀 `source.json`、找不到或損毀時顯示「未知」、從沒有 `.git` 的來源安裝會寫入空值。
- **診斷 / 修復 / 復原 / 版本測試**：`pwsh -NoProfile -File tests\diagnose-repair.tests.ps1`（隔離 HOME，`fake-ssh.ps1` 依主機名稱模擬在線／逾時／拒絕／金鑰被拒，網路診斷只連 127.0.0.1 與 192.0.2.1；`PCX_NO_PING` / `PCX_NO_ARP` 關掉 ping 與 ARP 讓結果固定）。涵蓋 `[diag:]` 各分類與 IP 變動比對、`doctor`/`repair` 的 PCXCHK 解碼與確認、`forget` 確認與復原指令／`removed.jsonl`／`hosts.json.bak`、`teardown` 確認、`add` 失敗保留原註冊、`version` 比對（含 `source.json`）、`invite` 內附 `REPAIR.cmd`；`repair-remote.ps1` 以語法樹確認沒有 `sc.exe delete` / `Remove-Service`、Windows PowerShell 5.1 可解析，並在本機唯讀跑一次 `-Mode Check -Machine` 檢查輸出格式。`Test-Hosts`（status）現在也會用 `PCX_SSH_EXE`。
- **修復腳本實機驗證（2026-12-02）**：`pcx doctor` 對 Roan、Larry（Windows 11，內建 OpenSSH）唯讀檢查成功；Larry 上 Codex 沙盒的封鎖規則只針對特定使用者 (LocalUser)，據此排除只限特定程式或使用者的封鎖規則。`-Mode Fix` / `Reinstall` 尚未在實機上執行。
- **語法檢查**：`[System.Management.Automation.Language.Parser]::ParseFile(...)`；`.sh` 轉 LF 後 `bash -n`。
- **修改腳本後**：`pcx invite` 會讀同資料夾的 `setup-remote.*` / `remove-remote.*`，改完請重新產生 PC2 資料夾；`pcx install` 過的機器需在專案資料夾再執行一次 `pcx install` 同步 `~\.pcx` 的副本（全域指令執行的是 `~\.pcx` 的副本，所以 `install` 會改用目前資料夾的 `pcx.ps1` 當來源；舊版沒有這個行為，需用 `pwsh -NoProfile -File .\pcx.ps1 install`）。
- **換行**：`.sh` 一律 LF。產生資料夾與 Windows 的 `.cmd`（CRLF）由 `pcx invite` 處理。
- **新增 errorRequest**：同步更新本文件第 6 節與 README。

## 11. 開發背景紀錄

- Codex CLI 以 `npm install -g @openai/codex` 安裝（開發時為 0.167.1）；為了用 `cloude` 啟動，建立 `%APPDATA%\npm\cloude.cmd`（內容為呼叫 `codex`）。
- Codex 在 Windows 的沙盒（`[windows] sandbox = "elevated"`）會替工作目錄加存取權限（ACL）；在 `C:\Windows\System32` 啟動會因無法修改系統資料夾權限而失敗（`setup refresh had errors`），在使用者資料夾啟動則會對家目錄大量授權。建議在專案資料夾啟動，需要完整權限時改用放寬沙盒並搭配核准模式。
- 開發過程中的主要演進：單一安裝檔 → 加入還原狀態記錄與一鍵移除 → 檢測與清理 → 明文資料夾取代 base64 → 修正管理員/預設 shell/網線直連/逾時/鎖死風險並加入 `errorRequest`。

## 12. 待辦 / 可能的後續

- 在真正的 PC2（Windows 與 Ubuntu 各一）完整跑過第 9 節「尚未驗證」清單。
- 新增 `pcx addkey`（替手機或第二台 PC1 加入額外金鑰，並可單獨撤銷）。
- 每台電腦各用一把金鑰的選項；金鑰輪替。
- 整合 ssh-agent 以支援有密碼的金鑰。
- 輸出截斷選項（避免長輸出塞滿 AI 上下文）。
- 視需要改為即時串流輸出。
