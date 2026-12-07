# pcx：讓 PC1 的 AI CLI 操作 PC2

[English](README.en.md) ｜ 繁體中文

PC2 只開 OpenSSH（不裝 AI、不登入帳號）。PC1 用 `pcx <名稱> "<指令>"` 送指令，讀回完整輸出與最後一行 `[exit code: N]`。
區網、網線直連、VPN、雲端 VM、跳板機都用同一套指令。

- **PC1**：你正在用的電腦。需要 Windows、PowerShell 7（`pwsh`）與 OpenSSH 用戶端。
- **PC2**：要被操作的電腦，Windows 或 Ubuntu/Debian（也可以是已經有 SSH 的雲端 VM）。

其他文件：[AI-GUIDE.md](AI-GUIDE.md)（給 AI 的操作守則）、[DEVELOPMENT.md](DEVELOPMENT.md)（設計與開發紀錄）。

## 設定

### 最簡單：視窗精靈（PC2 是 Windows）

雙擊 `WIZARD.cmd`（或執行 `pcx gui`）會開啟視窗版精靈：左邊是動作按鈕、中間是已註冊電腦清單（連線目標、管理員權限、密碼登入、在線狀態）、下方顯示每一步實際執行的 `pcx` 指令與輸出。執行中視窗不會卡住，可隨時按「停止」。精靈同時只會開一個：已經開著時再雙擊 `WIZARD.cmd`，會把原本的視窗帶到前景，不會再開新的。喜歡命令列問答，或視窗開不起來時，改雙擊 `WIZARD-TEXT.cmd`（`pcx wizard`）使用文字版。

兩個版本功能相同：精靈會一步步詢問並代為執行：安裝 pcx、選連線環境、產生安裝資料夾、提示你到 PC2 執行 `INSTALL.cmd`、註冊並測試、詢問是否關閉密碼登入、寫入 `AGENTS.md`。已註冊的電腦也能從選單檢查在線、harden、teardown（要輸入電腦名稱確認）或 forget。視窗版另外可管理選取電腦的遠端 MCP（見[使用 PC2 上的 MCP](#使用-pc2-上的-mcp)）。精靈不會詢問或儲存任何密碼；PC2 是 Ubuntu 時，精靈會改帶你看 `pcx guide`。

### 手動（約 3 步）

**1. PC1：安裝並產生給 PC2 的安裝資料夾**

```powershell
.\pcx.ps1 install                 # 一次性；重開終端機後任何地方都能用 pcx
pcx invite windows                # 或 pcx invite ubuntu
```

`invite` 會在目前資料夾產生明文資料夾 `pcx-pc2-windows` / `pcx-pc2-ubuntu`（腳本、你的公鑰 `pcx.pub` 與 `README.txt`，沒有任何編碼）。Windows 版預設把 PC2 視為不能上網：PC1 會從 GitHub 下載 Microsoft 官方的 OpenSSH Server 安裝檔（Win32-OpenSSH MSI，約 7 MB，核對 GitHub 公布的 SHA256 與 Microsoft 數位簽章，快取在 `~\.pcx\cache`）放進資料夾，PC2 安裝時再比對 `openssh-msi.sha256`，完全不需要網路。ARM 版 PC2 加 `-Arch arm64`；PC2 能上網、想用 Windows 內建選用功能時加 `-NoBundle`；PC2 已裝好 OpenSSH Server、只需設定金鑰與防火牆時加 `-SkipInstall`。加 `-SingleFile` 改產生單一檔案（不內附安裝檔），`-Out <名稱>` 指定輸出名稱。

**2. PC2：把整個資料夾複製過去後執行**

- Windows：雙擊 `INSTALL.cmd`，會自動跳出 UAC 要求系統管理員權限（右鍵「以系統管理員身分執行」也可以）。尚未安裝 OpenSSH Server 時，會用資料夾內附的安裝檔離線安裝（約 1 分鐘）；用 `-NoBundle` 產生的資料夾則改從 Windows Update 下載，畫面每 30 秒回報一次進度，超過 20 分鐘會停下來並說明原因。執行中請勿點選視窗內容，命令視窗的「選取」會讓程式暫停。每次執行都會在資料夾內留下 `pcx-install-日期時間.log`（畫面輸出加上環境與失敗時的診斷資訊：Windows Update/WSUS 設定、DISM/CBS 記錄尾段、sshd 狀態與事件），安裝有問題時把它傳回 PC1 判斷。
- Ubuntu：`bash install.sh`（會用 sudo 執行）。

畫面最後會印出可直接複製的 `pcx add ...` 指令與 IP。

**3. PC1：註冊並測試**

```powershell
pcx add pc2 admin@192.168.1.50    # 註冊並測試連線，同時檢查 PC2 有沒有管理員/sudo 權限
pcx pc2 "hostname"                # 回傳 PC2 名稱與 [exit code: 0] 就完成了
pcx harden pc2                    # 建議：確認金鑰可用後，關閉 PC2 的密碼登入
pcx agents                        # 選用：在目前資料夾的 AGENTS.md 寫入「請用 pcx 操作遠端」
```

同一台 PC2（帳號、位址、埠、跳板機都相同）已經用別的名稱註冊過時，`pcx add` 會拒絕並提出 `DUPLICATE_HOST`；確定要兩個名稱並存才加 `-Force`。

**更新 pcx**：`git pull` 後在專案資料夾再執行一次 `pcx install`，會把新版複製到 `~\.pcx`。

## 內建說明與引導

使用說明已內建在 `pcx.ps1` 裡，`pcx install` 之後不需要這份 README 也能查：

```powershell
pcx guide            # 檢查目前做到哪一步（安裝 → invite → PC2 安裝 → add → 權限 → harden → agents），並印出下一步
pcx guide pc2        # 同上，並實際檢測 pc2 是否在線
pcx help             # 完整中文使用說明
pcx help errors      # 只看某一節；主題：setup admin errors env daily remove security ai notes
pcx gui              # Windows 視窗精靈（同 WIZARD.cmd；給人用，AI 工具中會被拒絕）
pcx wizard           # Windows 文字互動精靈（同 WIZARD-TEXT.cmd；給人用，AI 工具中會被拒絕）
```

`pcx guide` 只讀取狀態、不會詢問輸入也不會修改任何東西，AI CLI 也能安全執行。

## 管理員 / root 權限

很多操作需要管理員權限（裝服務、改設定、重啟服務、`harden`、`teardown`）。`pcx add` 會檢查並記錄，`pcx list` 看得到。

| PC2 | 怎麼處理 |
|---|---|
| Windows | 用 PC2 的**管理員帳號**註冊（金鑰寫在 `administrators_authorized_keys`，只對管理員帳號有效），SSH 工作階段就是已提升的管理員權限，不會有 UAC 提示。本機管理員帳號安裝時會設定 `LocalAccountTokenFilterPolicy=1`（否則 Windows 會把本機帳號的遠端登入降成一般權限），原值會記錄，移除時還原。**這也會讓 SMB/WinRM 等遠端登入取得完整管理員權限**，請確保本機管理員帳號都有強密碼。 |
| Ubuntu | SSH 是非互動式，`sudo` 要密碼就會失敗。兩種做法：① 產生安裝資料夾時加 `-PasswordlessSudo`（授權免密碼 sudo，**等同 root**，移除時自動撤銷）；② 不加，需要 root 的操作請自己在 PC2 做。AI 一律用 `sudo -n`，不會也不應該取得你的密碼。 |

沒有權限時 pcx 會提出 `NO_ADMIN`（註冊時）、`ADMIN_REQUIRED` 或 `SUDO_PASSWORD_REQUIRED`（執行時）。

## 遇到無法自行解決的狀況：errorRequest

pcx 與安裝腳本遇到自己解決不了的問題時，會印出固定格式的區塊：

```
[errorRequest:AUTH_REJECTED]
  問題: ...
  需要: ...
```

請照「需要」欄位處理後再繼續；AI 看到時會停下來把內容轉告你。`[hint:...]` 只是提示（例如 `[hint:ENCODING]`），不是錯誤。

| 來源 | 代碼 |
|---|---|
| PC1 連線 | `SSH_CLIENT_MISSING`、`HOST_NOT_REGISTERED`、`DUPLICATE_HOST`、`AUTH_REJECTED`、`UNREACHABLE`、`SSH_NOT_RUNNING`、`DNS_FAILED`、`HOSTKEY_CHANGED`、`HOSTKEY_MISMATCH`、`HOSTKEY_SCAN_FAILED`、`KEY_UNREADABLE`、`NETWORK_BLOCKED`、`CONNECT_FAILED` |
| 權限與執行 | `NO_ADMIN`、`ADMIN_REQUIRED`、`SUDO_PASSWORD_REQUIRED`、`RUN_TIMEOUT` |
| 遠端 MCP | `MCP_NEEDS_USER`、`MCP_NOT_REGISTERED`、`MCP_TEST_FAILED`、`MCP_SCAN_FAILED` |
| harden / 移除 | `HARDEN_PRECHECK_FAILED`、`HARDEN_NO_ADMIN`、`HARDEN_NO_SUDO`、`HARDEN_FAILED`、`HARDEN_VERIFY_FAILED`、`HARDEN_NOT_EFFECTIVE`、`TEARDOWN_FAILED`、`UNINSTALL_PARTIAL` |
| 產生安裝資料夾（`pcx invite windows`） | `OPENSSH_MSI_DOWNLOAD_FAILED`、`OPENSSH_MSI_UNTRUSTED` |
| PC2 安裝（Windows） | `INVALID_ALLOW_FROM`、`WINDOWS_UPDATE_DISABLED`、`WINDOWS_CAPABILITY_QUERY_FAILED`、`WINDOWS_CAPABILITY_QUERY_TIMEOUT`、`OPENSSH_NOT_AVAILABLE`、`OPENSSH_MSI_ARCH_MISMATCH`、`OPENSSH_MSI_HASH_MISMATCH`、`OPENSSH_MSI_MISSING`、`OPENSSH_NOT_INSTALLED`、`OPENSSH_INSTALL_FAILED`、`OPENSSH_INSTALL_TIMEOUT`、`SSHD_START_FAILED`、`SETUP_UNEXPECTED_ERROR`、`NO_IP_ADDRESS` |
| PC2 安裝（Ubuntu） | `INVALID_ALLOW_FROM`、`NOT_DEBIAN`、`NO_SYSTEMD`、`APT_FAILED`、`APT_UPGRADE_FAILED`、`SSHD_START_FAILED`、`SUDOERS_INVALID`、`NO_IP_ADDRESS` |

各代碼的說明見 `pcx help errors`。

## 各種環境

| 環境 | 做法 |
|---|---|
| 區網 | 預設（`-AllowFrom LocalSubnet`） |
| 網線直連 | 兩邊手動設同網段固定 IP（例如 192.168.50.1 / .2），其餘相同 |
| VPN（Tailscale 等） | `pcx invite windows -AllowFrom 100.64.0.0/10`，`pcx add` 用 VPN 的 IP 或名稱 |
| 指定來源網段 | `pcx invite ubuntu -AllowFrom 192.168.1.0/24` |
| 雲端 VM | 通常已有 SSH 與金鑰：`pcx add vm1 ubuntu@公網IP或網域 -Key C:\keys\vm.pem -HostKey SHA256:...`，不需要 invite |
| 經跳板機 | `pcx add pc2 admin@內網IP -Jump user@跳板機`；跳板機也要用金鑰時，先 `pcx add bastion user@跳板機 -Key ...`，再 `-Jump bastion` |
| 非 22 埠 | `pcx add` 加 `-Port 2222` |

### 雲端主機（VPS、AWS、GCP、Azure 等有公網 IP 的 linux）

雲端主機通常已經有 SSH 與建立時下載的私鑰，直接 `pcx add` 就能用，之後跟區網的 Ubuntu 一樣用 bash 語法與 `sudo -n`。

```powershell
pcx add vm1 ubuntu@203.0.113.10 -Key C:\keys\vm.pem -HostKey SHA256:xxxxxxxx   # 指紋從雲端主控台或主機的開機記錄取得
pcx vm1 "uname -a"
pcx harden vm1                                                                  # 確認金鑰可用後關閉密碼登入
```

- **主機金鑰驗證**：加 `-HostKey` 時，pcx 先讀取主機金鑰並比對指紋，相符才註冊並寫入 `known_hosts`（之後嚴格比對）；不符會提出 `HOSTKEY_MISMATCH`，什麼都不寫。沒加時第一次連線會自動信任，公網主機會印出 `[hint:HOSTKEY_TOFU]` 與指紋，請自己和主控台比對。`-HostKey` 目前不能和 `-Jump` 一起用。
- **限制來源**：安全群組只允許 PC1 的公網 IP；不要把 SSH 埠對全網際網路開放。家用 IP 常變時改走 VPN。
- **只用金鑰**：`pcx harden` 會關閉密碼登入，支援 Debian/Ubuntu（`ssh` 服務）與 Amazon Linux、RHEL、Fedora（`sshd` 服務）。舊版發行版的 `sshd_config` 沒有載入 `sshd_config.d` 時會停下並說明，不會寫入無效設定。
- **權限**：映像檔的預設帳號（ubuntu、ec2-user 等）多半有免密碼 sudo，等同把 root 交給 AI；pcx 註冊時會提醒。只需要一般操作時，建議另建權限較低的帳號給 pcx 用。
- **私鑰**：`.pem` 放在只有你能讀的位置；Windows 上其他帳號也能讀時，ssh 會拒用並回報 `KEY_UNREADABLE`。
- **連不上時**：`pcx status` 對公網位址會提示 `[diag:CLOUD_HINT]`（安全群組、主機是否停止或重建、fail2ban）；linux 主機不會叫你執行 REPAIR.cmd，而是提示 `systemctl status ssh/sshd` 與雲端主控台的序列主控台。`-Scan` 不會掃描公網網段（那是別人的主機）。
- 雲端主機不需要 `invite`。若仍要用 `pcx invite ubuntu`，記得加 `-AllowFrom <PC1 公網IP>`，否則 pcx 金鑰只接受私有網段來源。

## 日常操作

```powershell
pcx pc2 "Get-Service sshd"            # Windows 用 PowerShell 語法；Ubuntu 用 bash
pcx pc2 -File .\fix.ps1               # 在 PC2 執行本機腳本（Ubuntu 用 .sh）
pcx put pc2 .\app.zip C:/temp/app.zip # 上傳（檔案或資料夾；Windows 遠端路徑用 C:/temp/x 形式）
pcx get pc2 /var/log/syslog .\syslog  # 下載
pcx list                              # 已註冊的電腦、連線目標、作業系統與 admin 狀態；同一台有多個名稱會標出
pcx status                            # 平行檢測所有已註冊電腦是否在線；連不上的會自動診斷原因（有離線時結束碼為 1）
pcx clean                             # 清理「遠端存取已不存在」的註冊；離線的預設保留，確定不用再加 -IncludeOffline
pcx forget pc2                        # 只刪 PC1 本機的註冊紀錄，不連到 PC2（會先列出並確認；舊名 pcx remove 仍可用）
pcx doctor pc2                        # 完整診斷（唯讀）：網路 + PC2 的 sshd 服務、防火牆規則、封鎖規則、金鑰
pcx version                           # 版號 (git 提交編號) 與已安裝的 pcx 是否和專案資料夾一致
```

- 遠端指令預設最多執行 120 秒（`-RunTimeout` 可調），連線逾時 60 秒（`-Timeout`）。
- stdin 會被關閉，在等輸入的指令不會卡住，而是回報 `RUN_TIMEOUT`；請用非互動寫法（`apt -y`、`sudo -n`）。
- 中文 Windows 的輸出若亂碼，加 `-Encoding 950`。

## 連不上時：診斷與修復

`pcx status` 遇到連不上的電腦，會在 PC1 上自動判斷原因（不需要登入 PC2）：

| 診斷 | 意思 | 怎麼辦 |
|---|---|---|
| `[diag:PORT_CLOSED]` | 主機在線，但 22 埠沒有程式在等待 | sshd 停了，或服務登記不見了（例如執行過 `sc.exe delete sshd`）。到 PC2 執行 `REPAIR.cmd` 選 1 |
| `[diag:PORT_FILTERED]` | 主機在線（ping 或 ARP 有回應），但 22 埠逾時 | 多半是 PC2 防火牆：pcx 規則被停用、規則只套用「私人」網路而網路被設成「公用」、來源限制、封鎖規則。到 PC2 執行 `REPAIR.cmd` |
| `[diag:NO_RESPONSE]` | 完全沒回應 | 關機、睡眠、換網路，或 IP 變了 |
| `[diag:IP_CHANGED]` | 依註冊時記下的電腦名稱或 MAC，找到可能的新 IP | 確認後照提示 `pcx add <名稱> <帳號>@<新 IP>`（MCP 登記會保留） |
| `[diag:KEY_REJECTED]` | sshd 有回應，但拒絕金鑰 | PC2 重裝 OpenSSH 後還沒執行 `INSTALL.cmd`，或帳號不對 |

- `pcx status <名稱> -Scan`：另外掃描同網段（/24）找開著 22 埠的電腦，並用 MAC／電腦名稱比對哪一台是它。電腦名稱與 MAC 是在 `pcx add` 時記下的，舊的註冊重新 `pcx add` 一次就會有。
- `pcx doctor <名稱>`：連得上時，另外在 PC2 上**唯讀**檢查 sshd 服務登記、開機自動啟動、`sshd -t`、22 埠、防火牆規則（啟用、網路設定檔、來源是否被改過、群組原則是否忽略本機規則）、會擋下 22 埠的封鎖規則、pcx 金鑰與權限。
- `pcx repair <名稱>`：連得上時，經你確認後修復可安全修復的項目（開機自動啟動、防火牆規則的啟用／網路設定檔／來源、金鑰檔權限）。不刪除任何東西、不重啟正在使用的 sshd；封鎖規則只回報，不會自動改。AI 呼叫時要加 `-Yes`，必須先取得你的同意。
- 視窗精靈：「檢查是否在線」會把診斷結果簡短顯示在清單上；選取電腦後按「診斷連線問題 (doctor)」，有可自動修復的項目會問你要不要修。

**連不上時只能在 PC2 本機修**：對安裝資料夾裡的 `REPAIR.cmd` 按右鍵「以系統管理員身分執行」。它先診斷（不改任何東西），再讓你選：

1. **自動修復**：sshd 服務登記不見了就用原本的 `sshd.exe` 補回、設成開機自動啟動並啟動、修正防火牆規則。
2. **移除並重裝 OpenSSH**：先列出會動到的東西，要輸入 `YES` 才會進行。`C:\ProgramData\ssh` 只會**改名備份**成 `ssh.old-日期時間`；主機金鑰、授權金鑰與 pcx 安裝紀錄會從備份複製回來（PC1 不會出現主機金鑰變更警告），`sshd_config` 回到預設值。Windows 內建的 OpenSSH 不會被移除（離線電腦無法重新下載）；離線安裝版用內附的 MSI 重裝。最後重新套用 pcx 的設定。
   絕不使用 `sc.exe delete sshd`：刪掉內建 OpenSSH 的服務登記後，MSI 重裝會失敗（1603），離線電腦也無法從 Windows Update 補回。

舊的安裝資料夾沒有 `REPAIR.cmd`：在 PC1 執行 `pcx invite windows` 重新產生即可。

### 誤刪了註冊

`pcx forget` / `clean` / `teardown` 會先列出要刪的電腦（含 MCP 登記）並要你確認，刪除後印出一行復原指令，例如：

```
若是誤刪 Roan，用這一行復原 (金鑰仍在 PC2 上時不需要密碼): pcx add Roan User@192.168.0.38
  Roan 的 MCP 登記也一併刪除了；需要時請由你本人在終端機重新登記:
    pcx mcp add Roan unity 'uvx --from mcpforunityserver==10.1.0 mcp-for-unity --transport stdio'
```

所有移除紀錄都附加在 `~\.pcx\removed.jsonl`，上一版註冊檔在 `~\.pcx\hosts.json.bak`。MCP 登記不會自動恢復，要由你本人重新登記。

### 已安裝的 pcx 與專案資料夾不一致

直接打 `pcx`（包含 AI 工具與 MCP 用戶端）用的是 `~\.pcx` 裡的已安裝副本。`git pull` 之後沒有再 `pcx install`，就會跑到舊版；用舊副本 `pcx invite` 產生的安裝資料夾也會混入舊腳本。`pcx version`、`pcx status`、`pcx guide` 與視窗精靈會比對兩邊的檔案，不一致時提示 `[hint:VERSION_MISMATCH]`（視窗精靈會直接問你要不要更新）。`pcx install` 會記下專案資料夾的位置，之後在任何資料夾都能比對。

版號就是 git 提交編號短碼（例如 `03ce194`，有 tag 時一併顯示）：`pcx help` 第二行、`pcx version` 與視窗精靈的標題列都看得到。已安裝的副本沒有 `.git`，所以 `pcx install` 會把提交編號寫進 `~\.pcx\version.json`；找不到時顯示「未知」。
## 使用 PC2 上的 MCP

`pcx mcp` 讓 PC1 的 AI 工具（Claude Code、Codex 等 MCP 用戶端）使用**裝在 PC2 上的 stdio 版 MCP**：pcx 經 SSH 在 PC2 啟動它，把 stdin/stdout 原樣接回 PC1。不開任何連接埠，也不改 PC2 的設定。

```powershell
pcx mcp scan pc2                             # 唯讀掃描 pc2 已有的 MCP 設定，輸入編號並逐一確認後登記
pcx mcp add pc2 blender "uvx blender-mcp"   # 或手動登記 (要你在一般終端機親自輸入 y；AI 工具裡會被拒絕)
pcx mcp test pc2 blender                     # 啟動一次，送 initialize 與 tools/list，列出工具
pcx mcp config pc2 blender                   # 印出 Claude Code / Codex / JSON 設定檔要填的內容 (不會改任何設定檔)
pcx mcp list                                 # 列出登記；pcx mcp remove pc2 blender 刪除
```

**視窗精靈**：在 `pcx gui` 選一台電腦，下方會列出它的 MCP 登記（等同 `pcx mcp list <名稱>`）。左邊「選取電腦的 MCP」有：

- **掃描遠端 MCP**：唯讀掃描（`pcx mcp scan <名稱> -Json`），結果以表格列出；勾選要登記的項目、可改代號，按「登記勾選的項目」後逐一跳出確認視窗。
- **手動登記 MCP**：輸入代號與 PC2 上的啟動指令，同樣跳出確認視窗。
- **測試 MCP**：`pcx mcp test`，列出工具數；雙擊清單中的 MCP 也會測試。
- **複製用戶端設定**：顯示 Claude Code、Codex、JSON 三種寫法，各有「複製」按鈕（`pcx mcp config -Json`，不會改任何設定檔）。
- **移除 MCP 登記**：確認後執行 `pcx mcp remove`。

登記的確認視窗會顯示電腦、代號、指令與執行權限，預設按鈕是「否」，必須由你親手按「是」才會寫入；精靈的子行程本身不能登記（`pcx mcp add` 在 stdin 被重導時一律拒絕）。

- `scan` 讀取 PC2 上 SSH 帳號自己的 Claude Desktop、Claude Code（含各專案）、Cursor、Windsurf、VS Code、Gemini CLI、Codex 設定檔，不寫入也不啟動任何 MCP。參數疑似含金鑰或 token 的項目以 `***` 隱藏、不能自動登記；環境變數只列名稱，pcx 不會帶入；HTTP 版只列出。在 AI 工具中執行只會列出建議的 `pcx mcp add` 指令。
- 只能啟動登記過的代號；登記是防誤用的關卡，不是安全邊界（能執行 pcx 的 AI 本來就能在 PC2 下任意指令）。
- MCP 以 SSH 帳號的權限執行：Windows PC2 是**已提升的管理員**，Ubuntu 是安裝時的帳號。只登記你信任的 MCP。
- 啟動指令用 PC2 的 shell 語法（Windows 是 PowerShell，Ubuntu 是 bash），程式要在 PC2 的 PATH 裡。
- SSH 啟動的程式看不到 PC2 的桌面。Blender 這類 GUI 軟體要先在 PC2 開好軟體與外掛，MCP 會在 PC2 本機連到外掛的 127.0.0.1 埠。
- PC2 的 PowerShell profile 或 `.bashrc` 若會印文字，會弄壞 MCP 連線；`pcx mcp test` 會提示 `[hint:MCP_STDOUT_NOISE]`。
- `forget` / `teardown` / `clean` / `uninstall` 移除電腦時一併刪除它的登記；重新 `pcx add` 同名電腦會保留登記。
- 只提供 HTTP 的 MCP 目前不支援：需要連接埠轉發，而 pcx 金鑰的 `restrict` 會擋。詳見 `pcx help mcp`。

## 一鍵移除

| 想做的事 | 指令 |
|---|---|
| 只移除某台 PC2 的遠端存取，並取消註冊 | `pcx teardown pc2` |
| 只刪 PC1 上的某個名稱，不動 PC2 | `pcx forget pc2` |
| **全部清乾淨（所有 PC2 + PC1）** | `pcx uninstall -All -Yes` |
| 只清 PC1，不動 PC2 | `pcx uninstall -Yes` |
| 連 OpenSSH Server 也一併卸載 | `teardown` / `uninstall` 加 `-UninstallServer` |
| 遠端移除失敗也照樣清 PC1 | `uninstall` 加 `-Force`（PC2 會留著你的金鑰授權） |
| PC1 已不在手邊，直接在 PC2 移除 | Windows：雙擊資料夾裡的 `REMOVE.cmd`　Ubuntu：`bash remove.sh` |
| PC2 的 SSH 壞了，想修好或重裝 | 在 PC2 執行 `REPAIR.cmd`（見「連不上時：診斷與修復」） |

`teardown` 與 `forget` 會先列出要移除的內容並要你確認（`-Yes` 略過；AI 呼叫時必須先取得你的同意），刪除後印出一行復原指令。同一台主機有多個名稱時，`teardown` 會另外警告，成功後所有指向它的名稱都會取消註冊；只想刪掉多出來的名稱請用 `forget`。

PC2 依安裝時記下的「原本狀態」還原：只移除 pcx 自己的金鑰（其他金鑰保留）、還原防火牆規則、密碼登入設定、預設 shell 與 `LocalAccountTokenFilterPolicy`、撤銷免密碼 sudo；SSH 若是 pcx 裝的或原本沒在執行就停用，原本就在用的雲端 VM 不會被關掉。
PC1 會刪除 `pcx` 指令、`~\.pcx`、專用金鑰 `id_ed25519_pcx`、`~/.ssh/config` 裡 pcx 的區塊。

## 安全性與 OpenSSH 更新

- 密碼登入在安裝時維持原樣（避免金鑰沒生效時把自己鎖在外面）。`pcx add` 確認金鑰可用後，執行 `pcx harden <名稱>` 關閉密碼登入；它會先確認金鑰登入成功才動手，事後再確認金鑰仍可登入，並以不帶金鑰的連線確認 PC2 已不再提供 `password` / `keyboard-interactive`（沒關掉會回報 `HARDEN_NOT_EFFECTIVE`，不會標記為已關閉）。Ubuntu 的設定寫在 `/etc/ssh/sshd_config.d/00-pcx.conf`：sshd 對同一設定採用最先讀到的值，檔名排在最前面才不會被 `50-cloud-init.conf` 之類的檔案蓋過。用舊版 pcx harden 過的 Ubuntu，請重新執行一次 `pcx harden`。
- 來源限制（`-AllowFrom`，預設 `LocalSubnet`）分三層：
  1. **金鑰**：pcx 的公鑰在 PC2 上寫成 `from="<來源>",restrict ssh-ed25519 ... pcx`。私鑰就算外流，也不能從其他來源使用；`restrict` 關閉連接埠轉發、agent/X11 轉發與 pty（pcx 本來就不用這些）。`LocalSubnet` 在這裡代表私有網段（`10/8`、`172.16/12`、`192.168/16`、`169.254/16` 與 IPv6 的 `fc00::/7`、`fe80::/10`），PC2 換網路也不會被鎖在外面。
  2. **sshd（Ubuntu）**：在 `sshd_config` 最後加上 `Match Address` 區塊，不在允許來源的連線一律不接受密碼登入。ufw 沒啟用也有效，移除時還原。
  3. **防火牆**：Windows 一律設定防火牆規則；Ubuntu **只有在 ufw 已啟用時**才加規則。ufw 沒啟用（桌面版預設）時 22 埠仍對所有來源開放，但第 1、2 層照樣生效；這台電腦其他帳號的金鑰登入則不受限制，要在網路層擋掉請自行啟用 ufw。
  - `-AllowFrom Any` 會略過第 1、2 層的來源限制（`restrict` 仍會加上）。經跳板機時，跳板機若也是用 pcx 安裝的 PC2，因為 `restrict` 禁止轉發，無法當跳板。
  - 已經安裝過的 PC2 要套用新的限制，請用新版 `pcx invite` 重新產生安裝資料夾，在 PC2 再執行一次 `INSTALL.cmd` / `install.sh`（會更新同一把金鑰那一行，不會重複新增）。
- 不用時執行 `pcx teardown <名稱>`，SSH 就不會一直開著，這是最有效的防護。
- 腳本**不會自動升級** OpenSSH，只會在安裝結束時印出版本；Ubuntu 若有可用更新會提醒。
  - Ubuntu：評估後自行 `sudo apt install --only-upgrade openssh-server`；要在安裝時一起升級可加 `pcx invite ubuntu -UpgradeServer`（非互動、保留現有設定檔，但會重啟 sshd，並可能連帶升級 openssl/libc）。
  - Windows：OpenSSH 由 Windows Update 維護，請定期更新 Windows。
- 發現 OpenSSH 重大漏洞時，請對照 OpenSSH 官方公告與你的發行版安全追蹤（例如 [Ubuntu CVE](https://ubuntu.com/security/cves)、[Debian Security Tracker](https://security-tracker.debian.org/tracker/)）確認影響範圍。例如 2026 年 11 月公開的 [CVE-2026-123158](https://security-tracker.debian.org/tracker/CVE-2026-123158)（SSHole）主要影響使用 musl 且沒有 PAM 的系統（如 Alpine），緩解方式之一是關閉密碼登入，也就是 `pcx harden` 做的事。

## 注意

- 登入後的權限：Windows 是管理員，Ubuntu 是安裝時執行 `install.sh` 的帳號（加了 `-PasswordlessSudo` 就等同 root）。
- 專用金鑰 `~/.ssh/id_ed25519_pcx` 沒有加密碼（為了免輸入）。私鑰外洩就等於 PC2 被控制，請妥善保管；安裝時金鑰已加上 `from=` 來源限制（見上方「安全性」）；跨網路使用時建議搭配 VPN。
- PC1 的 AI 沙盒（例如 Codex）預設可能擋網路，`ssh` 會被擋（`NETWORK_BLOCKED`、`KEY_UNREADABLE`），需放寬沙盒或用核准模式。
- 網線直連沒設固定 IP 時，系統會自動配 `169.254.x.x`；安裝完成畫面會標註，建議改設固定 IP。
- Windows PC2 的 SSH 預設 shell 會設成 PowerShell 7（沒有就用 Windows PowerShell），所以遠端指令用 PowerShell 語法。
- 設定檔位置：已註冊電腦在 `~\.pcx\hosts.json`；連線設定在 `~\.ssh\config` 中的 `# >>> pcx <名稱> >>>` 區塊。
