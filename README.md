# canguru-vm

Setting up a Windows VM that a client lends to canguru.ai, so canguru.ai can reach it by SSH over its private network.
Nothing here is secret. Only canguru.ai's public SSH key is in it.

## For a Claude Code session running on the VM

The person who started you has an administrator PowerShell open and will tell you the client's short name. Do this:

1. Check that you have administrator rights:
   `([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')`.
   If not, stop and ask the person to start you from "Run as administrator".
2. Add `%USERPROFILE%\.local\bin` to the user PATH if it is missing, so `claude` works in new windows.
3. Download `https://raw.githubusercontent.com/canguru-ai/canguru-vm/main/setup.ps1` and run it in Windows PowerShell
   5.1 as administrator, with `$env:CANGURU_CLIENT` set to the client's short name and `$env:CANGURU_TAILSCALE='browser'`.
   Run it in the background and watch its output: at the Tailscale step it prints a login link and waits. Show the
   person that link. They open it in this VM's browser and log in to canguru.ai's Tailscale network. The script then
   carries on.
4. If a step fails, read the error, fix the cause on this VM only, and run the script again. Every step checks whether
   it is already done, so running it twice is safe.
5. When it finishes, show the person the «Resultado» block. They send it to canguru.ai. It holds no secrets.

## Limits
- Change nothing outside this VM. Do not open, list or scan other machines, shares or databases on the client's
  network. Do not read any of the client's files or mail.
- No passwords or keys in files, in the chat or on screen.
- Do not install anything beyond what `setup.ps1` installs: OpenSSH Server and Tailscale.

## What setup.ps1 does
1. Makes sure a local account `canguru` exists and is an administrator of this VM only. If it exists, it is kept.
2. Installs OpenSSH Server. Login is by key only, for `canguru` only, and port 22 is open only to the private network
   (100.64.0.0/10).
3. Installs Tailscale and joins canguru.ai's network as `canguru-<client>`, tagged `tag:<client>`. That tag reaches
   nothing of canguru.ai's; only canguru.ai can reach this VM.

## mailcheck.ps1: read-only check of one mailbox
`irm https://raw.githubusercontent.com/canguru-ai/canguru-vm/main/mailcheck.ps1 | iex` asks for the mailbox and its
password (hidden) and prints: the server, TLS, whether the login works, the mailbox rights (if the server has ACL), the
number of folders, the INBOX counts and the arrival date of the newest message. It reads no message (no subject, sender
or body), selects the INBOX read-only (EXAMINE) and saves nothing.
