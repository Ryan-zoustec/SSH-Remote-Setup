# pcx: let an AI CLI on PC1 operate PC2

English ｜ [繁體中文](README.md)

PC2 only runs OpenSSH (no AI installed, nobody needs to be signed in). On PC1 you run `pcx <name> "<command>"` and get back the full output plus a final `[exit code: N]` line.
The same commands work over a LAN, a direct Ethernet cable, a VPN, a cloud VM or a jump host.

- **PC1**: the computer you are using. Requires Windows, PowerShell 7 (`pwsh`) and the OpenSSH client.
- **PC2**: the computer being operated: Windows or Ubuntu/Debian (or a cloud VM that already has SSH).

Other docs (Traditional Chinese): [AI-GUIDE.md](AI-GUIDE.md) (rules for AI agents) and [DEVELOPMENT.md](DEVELOPMENT.md) (design and development notes). The built-in help (`pcx help`) and all script messages are in Traditional Chinese.

## Setup

### Easiest: the windowed wizard (Windows PC2)

Double-click `WIZARD.cmd` (or run `pcx gui`) to open the windowed wizard: action buttons on the left, the list of registered hosts in the middle (target, admin rights, password login, online state), and the `pcx` commands each step runs, with their output, at the bottom. The window stays responsive while a step runs, and a Stop button cancels it. Only one wizard runs at a time: double-clicking `WIZARD.cmd` again brings the open window to the front instead of starting a second one. If you prefer a command-line Q&A, or the window will not open, double-click `WIZARD-TEXT.cmd` (`pcx wizard`) for the text version.

Both versions do the same things: the wizard asks step by step and runs the commands for you: installing pcx, choosing the network setup, generating the install folder, telling you to run `INSTALL.cmd` on PC2, registering and testing, offering to disable password login, and writing `AGENTS.md`. For hosts already registered, its menu can check whether they are online, harden, teardown (you must type the host name to confirm) or forget them. The windowed version can also manage the selected host's remote MCP servers (see below). The wizard never asks for or stores any password. If PC2 runs Ubuntu, the wizard points you to `pcx guide` instead.

### Manual (about 3 steps)

**1. PC1: install pcx and generate the install folder for PC2**

```powershell
.\pcx.ps1 install                 # one-time; after reopening the terminal, pcx works from any folder
pcx invite windows                # or: pcx invite ubuntu
```

`invite` creates a plain-text folder `pcx-pc2-windows` / `pcx-pc2-ubuntu` in the current directory (scripts, your public key `pcx.pub` and a `README.txt`, with no encoding or obfuscation). For Windows, PC2 is assumed to have no internet access by default: PC1 downloads Microsoft's official OpenSSH Server installer (the Win32-OpenSSH MSI, about 7 MB; checked against the SHA256 published by GitHub and Microsoft's digital signature, cached in `~\.pcx\cache`) into the folder, and PC2 checks it against `openssh-msi.sha256` before installing, with no network needed. Add `-Arch arm64` for an ARM PC2, `-NoBundle` if PC2 can reach the internet and you prefer the built-in Windows optional feature, or `-SkipInstall` if OpenSSH Server is already installed on PC2 and only the key and firewall need setting up. Add `-SingleFile` to produce a single file instead (no bundled installer), or `-Out <name>` to choose the output name.

**2. PC2: copy the whole folder over and run it**

- Windows: double-click `INSTALL.cmd`. It requests administrator rights through UAC by itself (right-click "Run as administrator" also works). If OpenSSH Server is not installed yet, it is installed offline from the installer bundled in the folder (about 1 minute). Folders made with `-NoBundle` download it from Windows Update instead, printing progress every 30 seconds and stopping with an explanation after 20 minutes. Don't click inside the window while it runs: console selection pauses the program. Every run leaves `pcx-install-<date-time>.log` in the folder (screen output plus environment and, on failure, diagnostics: Windows Update/WSUS settings, the tail of the DISM/CBS logs, sshd state and events); if the install has problems, send it back to PC1.
- Ubuntu: `bash install.sh` (runs through sudo).

At the end it prints the IP and a ready-to-copy `pcx add ...` command.

**3. PC1: register and test**

```powershell
pcx add pc2 admin@192.168.1.50    # register, test the connection and check admin/sudo rights on PC2
pcx pc2 "hostname"                # done when it prints PC2's name and [exit code: 0]
pcx harden pc2                    # recommended: disable password login on PC2 once the key works
pcx agents                        # optional: add "use pcx for remote work" to AGENTS.md in this folder
```

If the same PC2 (same user, address, port and jump host) is already registered under another name, `pcx add` refuses with `DUPLICATE_HOST`. Add `-Force` only if you really want both names.

**Updating pcx**: after `git pull`, run `pcx install` again from the project folder to copy the new version into `~\.pcx`.

## Built-in help and guide

The help text is built into `pcx.ps1`, so after `pcx install` you do not need this README:

```powershell
pcx guide            # shows how far setup has got (install → invite → PC2 install → add → rights → harden → agents) and the next command
pcx guide pc2        # same, and also checks whether pc2 is online
pcx help             # full manual
pcx help errors      # a single topic: setup admin errors env daily remove security ai notes
pcx gui              # Windows windowed wizard (same as WIZARD.cmd; for people, refused inside AI tools)
pcx wizard           # Windows text wizard (same as WIZARD-TEXT.cmd; for people, refused inside AI tools)
```

`pcx guide` only reads state. It never prompts and never changes anything, so an AI CLI can run it safely.

## Administrator / root rights

Many tasks need admin rights (installing services, changing settings, restarting services, `harden`, `teardown`). `pcx add` checks and records this; `pcx list` shows it.

| PC2 | How it works |
|---|---|
| Windows | Register with an **administrator account** on PC2 (the key is written to `administrators_authorized_keys`, which only applies to administrators). The SSH session is then already elevated, with no UAC prompt. For local administrator accounts, install sets `LocalAccountTokenFilterPolicy=1` (otherwise Windows filters remote logons of local accounts down to standard rights); the previous value is recorded and restored on removal. **This also gives full admin rights to other remote logons such as SMB/WinRM**, so make sure every local admin account has a strong password. |
| Ubuntu | SSH is non-interactive, so `sudo` fails if it asks for a password. Either ① add `-PasswordlessSudo` when generating the install folder (grants passwordless sudo, **equivalent to root**, revoked on removal), or ② leave it off and do root tasks yourself on PC2. AI agents always use `sudo -n` and never get your password. |

Without the needed rights, pcx raises `NO_ADMIN` (at registration), `ADMIN_REQUIRED` or `SUDO_PASSWORD_REQUIRED` (when running commands).

## When pcx cannot fix something: errorRequest

When pcx or the install scripts hit a problem they cannot solve, they print a fixed-format block:

```
[errorRequest:AUTH_REJECTED]
  問題: ...   (problem)
  需要: ...   (what you need to do)
```

Do what the "需要" (need) line says, then continue. An AI agent that sees this block stops and relays it to you. `[hint:...]` lines (such as `[hint:ENCODING]`) are only hints, not errors.

| Source | Codes |
|---|---|
| PC1 connection | `SSH_CLIENT_MISSING`, `HOST_NOT_REGISTERED`, `DUPLICATE_HOST`, `AUTH_REJECTED`, `UNREACHABLE`, `SSH_NOT_RUNNING`, `DNS_FAILED`, `HOSTKEY_CHANGED`, `HOSTKEY_MISMATCH`, `HOSTKEY_SCAN_FAILED`, `KEY_UNREADABLE`, `NETWORK_BLOCKED`, `CONNECT_FAILED` |
| Rights and execution | `NO_ADMIN`, `ADMIN_REQUIRED`, `SUDO_PASSWORD_REQUIRED`, `RUN_TIMEOUT` |
| Remote MCP | `MCP_NEEDS_USER`, `MCP_NOT_REGISTERED`, `MCP_TEST_FAILED`, `MCP_SCAN_FAILED` |
| harden / removal | `HARDEN_PRECHECK_FAILED`, `HARDEN_NO_ADMIN`, `HARDEN_NO_SUDO`, `HARDEN_FAILED`, `HARDEN_VERIFY_FAILED`, `HARDEN_NOT_EFFECTIVE`, `TEARDOWN_FAILED`, `UNINSTALL_PARTIAL` |
| Making the install folder (`pcx invite windows`) | `OPENSSH_MSI_DOWNLOAD_FAILED`, `OPENSSH_MSI_UNTRUSTED` |
| PC2 install (Windows) | `INVALID_ALLOW_FROM`, `WINDOWS_UPDATE_DISABLED`, `WINDOWS_CAPABILITY_QUERY_FAILED`, `WINDOWS_CAPABILITY_QUERY_TIMEOUT`, `OPENSSH_NOT_AVAILABLE`, `OPENSSH_MSI_ARCH_MISMATCH`, `OPENSSH_MSI_HASH_MISMATCH`, `OPENSSH_MSI_MISSING`, `OPENSSH_NOT_INSTALLED`, `OPENSSH_INSTALL_FAILED`, `OPENSSH_INSTALL_TIMEOUT`, `SSHD_START_FAILED`, `SETUP_UNEXPECTED_ERROR`, `NO_IP_ADDRESS` |
| PC2 install (Ubuntu) | `INVALID_ALLOW_FROM`, `NOT_DEBIAN`, `NO_SYSTEMD`, `APT_FAILED`, `APT_UPGRADE_FAILED`, `SSHD_START_FAILED`, `SUDOERS_INVALID`, `NO_IP_ADDRESS` |

See `pcx help errors` for what each code means.

## Network setups

| Setup | How |
|---|---|
| LAN | Default (`-AllowFrom LocalSubnet`) |
| Direct Ethernet cable | Give both machines static IPs on the same subnet (e.g. 192.168.50.1 / .2); everything else is the same |
| VPN (Tailscale, etc.) | `pcx invite windows -AllowFrom 100.64.0.0/10`, then `pcx add` with the VPN IP or name |
| Specific source subnet | `pcx invite ubuntu -AllowFrom 192.168.1.0/24` |
| Cloud VM | Usually already has SSH and a key: `pcx add vm1 ubuntu@PUBLIC_IP -Key C:\keys\vm.pem`, no invite needed |
| Through a jump host | `pcx add pc2 admin@INTERNAL_IP -Jump user@jumphost` |
| Port other than 22 | Add `-Port 2222` to `pcx add` |

In the cloud, never open port 22 to the whole internet: restrict the security group to your fixed IP, or use a VPN.

### Cloud servers (VPS, AWS, GCP, Azure and other Linux hosts with a public IP)

A cloud server usually already has SSH and the private key you downloaded when you created it, so you can run `pcx add` directly. After that it works like a LAN Ubuntu PC2: bash syntax and `sudo -n`.

```powershell
pcx add vm1 ubuntu@203.0.113.10 -Key C:\keys\vm.pem -HostKey SHA256:xxxxxxxx   # fingerprint from the cloud console or the server's boot log
pcx vm1 "uname -a"
pcx harden vm1                                                                  # disable password login once the key works
```

- **Host key check**: with `-HostKey`, pcx reads the server's host keys and compares fingerprints first. It registers the host and writes `known_hosts` (strict checking from then on) only on a match. On a mismatch it reports `HOSTKEY_MISMATCH` and writes nothing. Without `-HostKey`, the first connection trusts the key automatically, and for a public address pcx prints `[hint:HOSTKEY_TOFU]` with the fingerprint for you to compare. `-HostKey` cannot be combined with `-Jump` yet.
- **Jump host with a key**: `-Key` applies only to the final host. If the jump host needs the key too, register it first (`pcx add bastion user@jumphost -Key ...`) and use `-Jump bastion`.
- **Key only**: `pcx harden` supports Debian/Ubuntu (`ssh` service) and Amazon Linux, RHEL and Fedora (`sshd` service). On older distributions whose `sshd_config` does not include `sshd_config.d`, it stops and explains instead of writing a setting that would have no effect.
- **Privileges**: default image accounts (ubuntu, ec2-user and so on) usually have passwordless sudo, which gives the AI root. pcx warns about this when you register the host. If only ordinary operations are needed, create a less privileged account for pcx.
- **Private key**: keep the `.pem` where only you can read it. If other Windows accounts can read it, ssh refuses it and pcx reports `KEY_UNREADABLE`.
- **When it cannot connect**: for a public address `pcx status` adds `[diag:CLOUD_HINT]` (security group, stopped or rebuilt instance, fail2ban). For Linux hosts it points to `systemctl status ssh/sshd` and the provider's serial console instead of REPAIR.cmd. `-Scan` never scans a public range, because those are other people's hosts.
- Cloud servers do not need `invite`. If you still use `pcx invite ubuntu`, add `-AllowFrom <PC1 public IP>`; otherwise the pcx key only accepts connections from private ranges.

## Daily use

```powershell
pcx pc2 "Get-Service sshd"            # PowerShell syntax on Windows, bash on Ubuntu
pcx pc2 -File .\fix.ps1               # run a local script on PC2 (.sh for Ubuntu)
pcx put pc2 .\app.zip C:/temp/app.zip # upload a file or folder (write Windows remote paths as C:/temp/x)
pcx get pc2 /var/log/syslog .\syslog  # download
pcx list                              # registered hosts, targets, OS and admin status; flags names that point to the same host
pcx status                            # check all registered hosts in parallel (about 5 s; exit code 1 if any is offline)
pcx clean                             # unregister hosts whose remote access is gone; offline ones are kept unless -IncludeOffline
pcx forget pc2                        # delete only PC1's local registration, without connecting to PC2 (old name: pcx remove)
```

- Remote commands run for at most 120 seconds by default (`-RunTimeout`); the connect timeout is 60 seconds (`-Timeout`).
- stdin is closed, so a command waiting for input does not hang; it reports `RUN_TIMEOUT` instead. Use non-interactive forms (`apt -y`, `sudo -n`).
- If output from a Chinese-locale Windows PC2 is garbled, add `-Encoding 950`.

## When a PC2 cannot be reached: diagnose and repair

When `pcx status` cannot reach a host, it diagnoses the cause from PC1 (no login to PC2 needed): `[diag:PORT_CLOSED]` (host is up but nothing listens on port 22: sshd stopped or its service registration is gone), `[diag:PORT_FILTERED]` (ping/ARP answers but port 22 times out: usually PC2's firewall, e.g. the pcx rule disabled, a rule limited to "Private" while the network is "Public", the source restriction, or a block rule), `[diag:NO_RESPONSE]`, `[diag:IP_CHANGED]` (the computer name or MAC recorded at `pcx add` now resolves to another IP; the re-register command is printed and keeps MCP registrations) and `[diag:KEY_REJECTED]`. `pcx status <name> -Scan` also scans the /24 for open SSH ports.

- `pcx doctor <name>`: when reachable, a read-only check on PC2 of the sshd service registration, start type, `sshd -t`, port 22, the firewall rule (enabled, profile, source, ignored local rules), block rules that cover port 22, and the pcx key and its ACL.
- `pcx repair <name>`: when reachable, fixes the safe items after you confirm (start type, firewall rule, key file ACL). It deletes nothing and does not restart the sshd you are connected through. AI tools must pass `-Yes`, and only after the user agrees.
- When PC2 is not reachable, run `REPAIR.cmd` from the PC2 folder (right-click, Run as administrator). It diagnoses first, then offers (1) automatic repair (re-registers a missing sshd service from the existing `sshd.exe`, sets it to Automatic, starts it, fixes the firewall rule) or (2) remove and reinstall OpenSSH. Option 2 lists everything it will touch and requires typing `YES`; `C:\ProgramData\ssh` is only renamed to `ssh.old-<timestamp>`, host keys, authorized keys and the pcx state are copied back (no host-key warning on PC1), the built-in Windows OpenSSH is never uninstalled, and `sc.exe delete sshd` is never used. Regenerate old folders with `pcx invite windows` to get `REPAIR.cmd`.
- `pcx forget` / `clean` / `teardown` list what they will remove (including MCP registrations) and ask first (`-Yes` skips). Afterwards they print a one-line restore command such as `pcx add Roan User@192.168.0.38`; records are appended to `~\.pcx\removed.jsonl` and the previous registry is kept as `~\.pcx\hosts.json.bak`. MCP registrations must be re-added by you.
- `pcx version` (also `status`, `guide` and the wizard) warns with `[hint:VERSION_MISMATCH]` when the installed copy in `~\.pcx` differs from the project folder, e.g. after `git pull` without `pcx install`. Its version number is the short git commit id (e.g. `03ce194`, plus the tag if there is one), shown on the second line of `pcx help`, in `pcx version` and in the wizard's title bar. The installed copy has no `.git`, so `pcx install` writes the commit id to `~\.pcx\version.json`; without it the version shows as unknown (未知).
## Using MCP servers on PC2

`pcx mcp` lets AI tools on PC1 (Claude Code, Codex and other MCP clients) use a **stdio MCP server installed on PC2**: pcx starts it over SSH and passes stdin/stdout through unchanged. No port is opened and PC2's settings are not changed.

```powershell
pcx mcp scan pc2                             # read-only scan of MCP configs already on pc2; pick numbers and confirm each to register
pcx mcp add pc2 blender "uvx blender-mcp"   # or register by hand (you must type y yourself in a normal terminal; refused inside AI tools)
pcx mcp test pc2 blender                     # start it once, send initialize and tools/list, list the tools
pcx mcp config pc2 blender                   # print what to put in Claude Code / Codex / JSON config files (changes no files)
pcx mcp list                                 # list registrations; pcx mcp remove pc2 blender deletes one
```

**Windowed wizard**: select a host in `pcx gui` and its MCP registrations appear below the host list (same as `pcx mcp list <name>`). The "MCP for the selected host" buttons on the left are:

- **Scan remote MCP**: read-only scan (`pcx mcp scan <name> -Json`) shown as a table. Tick the entries to register, edit their codes if you like, then press "Register ticked entries"; each one asks for confirmation.
- **Register MCP by hand**: enter a code and the command to run on PC2; it asks for the same confirmation.
- **Test MCP**: runs `pcx mcp test` and reports the number of tools. Double-clicking an MCP in the list also tests it.
- **Copy client config**: shows the Claude Code, Codex and JSON forms, each with a Copy button (`pcx mcp config -Json`; changes no files).
- **Remove MCP registration**: runs `pcx mcp remove` after you confirm.

The confirmation dialog shows the host, code, command and the account it runs as. Its default button is No, so nothing is registered unless you click Yes yourself. The wizard's child processes cannot register anything, because `pcx mcp add` always refuses when stdin is redirected.

- `scan` reads the SSH account's own Claude Desktop, Claude Code (including per-project), Cursor, Windsurf, VS Code, Gemini CLI and Codex config files on PC2; it writes nothing and starts no MCP server. Entries whose arguments look like keys or tokens are shown as `***` and cannot be registered automatically; environment variables are listed by name only and pcx does not pass them; HTTP entries are only listed. Run inside an AI tool, it only prints suggested `pcx mcp add` commands.
- Only registered names can be started. Registration guards against mistakes; it is not a security boundary (an AI that can run pcx can already run any command on PC2).
- The MCP server runs with the SSH account's rights: an **elevated administrator** on Windows PC2, the install account on Ubuntu. Register only servers you trust.
- Write the start command in PC2's shell syntax (PowerShell on Windows, bash on Ubuntu); the program must be on PC2's PATH.
- Programs started over SSH cannot see PC2's desktop. For GUI software such as Blender, open the software and its add-on on PC2 first; the MCP server connects to the add-on's 127.0.0.1 port on PC2.
- If PC2's PowerShell profile or `.bashrc` prints text, it breaks the MCP connection; `pcx mcp test` reports `[hint:MCP_STDOUT_NOISE]`.
- `forget` / `teardown` / `clean` / `uninstall` delete a host's registrations with it; re-running `pcx add` for the same name keeps them.
- HTTP-only MCP servers are not supported yet: they need port forwarding, which the `restrict` option on the pcx key blocks. See `pcx help mcp`.

## Removal

| Goal | Command |
|---|---|
| Remove remote access from one PC2 and unregister it | `pcx teardown pc2` |
| Delete one name on PC1 only, leave PC2 alone | `pcx forget pc2` |
| **Remove everything (all PC2s + PC1)** | `pcx uninstall -All -Yes` |
| Clean PC1 only, leave PC2s alone | `pcx uninstall -Yes` |
| Also uninstall OpenSSH Server | Add `-UninstallServer` to `teardown` / `uninstall` |
| Clean PC1 even if remote removal fails | Add `-Force` to `uninstall` (PC2 keeps authorizing your key) |
| PC1 is gone; remove directly on PC2 | Windows: double-click `REMOVE.cmd` in the folder. Ubuntu: `bash remove.sh` |

If several names point to the same host, `teardown` warns and asks for confirmation first (`-Yes` skips it), and on success unregisters every name for that host. To drop just an extra name, use `forget`.

PC2 is restored from the original state recorded at install time: only pcx's own key is removed (other keys stay), and the firewall rule, password-login setting, default shell and `LocalAccountTokenFilterPolicy` are restored, and passwordless sudo is revoked. SSH is disabled only if pcx installed it or it was not running before, so a cloud VM that already used SSH keeps it.
On PC1, the `pcx` command, `~\.pcx`, the dedicated key `id_ed25519_pcx` and pcx's blocks in `~/.ssh/config` are deleted.

## Security and OpenSSH updates

- Password login is left unchanged at install time (so you cannot lock yourself out if the key does not work). Once `pcx add` confirms the key works, run `pcx harden <name>` to disable password login. It verifies key login before changing anything. Afterwards it checks that key login still works, and connects once without a key to confirm that PC2 no longer offers `password` or `keyboard-interactive` (if it still does, you get `HARDEN_NOT_EFFECTIVE` and the host is not marked as hardened). On Ubuntu the setting goes in `/etc/ssh/sshd_config.d/00-pcx.conf`: sshd uses the first value it reads for a setting, so the file must sort first or files such as `50-cloud-init.conf` override it. If you hardened an Ubuntu PC2 with an older pcx, run `pcx harden` again.
- Source restriction (`-AllowFrom`, default `LocalSubnet`) works in three layers:
  1. **Key**: pcx's public key is written on PC2 as `from="<sources>",restrict ssh-ed25519 ... pcx`. Even if the private key leaks, it cannot be used from any other source, and `restrict` disables port forwarding, agent/X11 forwarding and pty (pcx uses none of these). Here `LocalSubnet` means the private ranges (`10/8`, `172.16/12`, `192.168/16`, `169.254/16`, plus IPv6 `fc00::/7` and `fe80::/10`), so PC2 moving to another network does not lock you out.
  2. **sshd (Ubuntu)**: a `Match Address` block is appended to `sshd_config` so connections from outside the allowed sources cannot use password login. This works even when ufw is inactive and is undone on removal.
  3. **Firewall**: on Windows a firewall rule is always set. On Ubuntu a rule is added **only if ufw is already active**. When ufw is inactive (the desktop default), port 22 stays open to every source, but layers 1 and 2 still apply; key logins for other accounts on that machine are not restricted, so enable ufw yourself to block at the network level.
  - `-AllowFrom Any` skips the source limits in layers 1 and 2 (`restrict` is still added). A pcx-installed PC2 cannot serve as a jump host, because `restrict` forbids forwarding.
  - To apply the new limits to a PC2 that is already installed, regenerate the install folder with the new `pcx invite` and run `INSTALL.cmd` / `install.sh` on PC2 again (it updates the existing key line instead of adding a second one).
- Run `pcx teardown <name>` when you no longer need access so SSH is not left open. This is the most effective protection.
- The scripts **never upgrade** OpenSSH automatically; they only print the version at the end of install, and Ubuntu also mentions available updates.
  - Ubuntu: upgrade yourself after reviewing, with `sudo apt install --only-upgrade openssh-server`, or add `-UpgradeServer` to `pcx invite ubuntu` to upgrade during install (non-interactive and keeps your config files, but restarts sshd and may pull in openssl/libc upgrades).
  - Windows: OpenSSH is maintained by Windows Update, so keep Windows updated.
- When a serious OpenSSH vulnerability is announced, check the official OpenSSH advisory and your distribution's tracker (for example [Ubuntu CVE](https://ubuntu.com/security/cves) or the [Debian Security Tracker](https://security-tracker.debian.org/tracker/)) to see whether you are affected. For example, [CVE-2026-123158](https://security-tracker.debian.org/tracker/CVE-2026-123158) ("SSHole"), disclosed in November 2026, mainly affects musl-based systems without PAM (such as Alpine); one mitigation is disabling password login, which is what `pcx harden` does.

## Notes

- Rights after login: an administrator on Windows; on Ubuntu, the account that ran `install.sh` (root-equivalent with `-PasswordlessSudo`).
- The dedicated key `~/.ssh/id_ed25519_pcx` has no passphrase (so no typing is needed). Anyone holding the private key controls PC2, so protect it. The key is installed with a `from=` source limit (see Security above); across networks, pair pcx with a VPN.
- AI sandboxes on PC1 (such as Codex) may block network access by default, which stops `ssh` (`NETWORK_BLOCKED`, `KEY_UNREADABLE`). Loosen the sandbox or use an approval mode.
- On a direct cable without static IPs, the OS assigns `169.254.x.x`; the install summary marks these, and static IPs are recommended.
- The SSH default shell on a Windows PC2 is set to PowerShell 7 (or Windows PowerShell if 7 is missing), so remote commands use PowerShell syntax.
- Config locations: registered hosts in `~\.pcx\hosts.json`; connection settings in `~\.ssh\config` blocks marked `# >>> pcx <name> >>>`.
