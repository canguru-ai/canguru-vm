# Puesta en marcha de una VM de cliente para canguru.ai. Una sola vez.
# Uso: PowerShell como administrador en la VM: irm https://raw.githubusercontent.com/canguru-ai/canguru-vm/main/setup.ps1 | iex
# Pide el nombre corto del cliente y la clave de Tailscale (o Intro para entrar con el navegador).
# Sin preguntas: $env:CANGURU_CLIENT = '<cliente>'; $env:CANGURU_TAILSCALE = 'browser'.
# Hace: 1) cuenta local "canguru", administradora solo de esta VM; 2) OpenSSH Server, solo con llave;
#       3) Tailscale en modo desatendido. No toca nada fuera de esta VM.
# Se puede volver a pegar: cada paso comprueba si ya esta hecho.
# Todo va dentro de & { ... }: se ejecuta como un solo bloque aunque se pegue linea a linea.

& {
$ErrorActionPreference = 'Stop'

$TailscaleToken = $null
$PublicKey        = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILCdbX1Si7a23FctwkxsFVs7QKRtjAk0gP2VDH16pE4i canguru-ai'
$Account          = 'canguru'
$AdminsSid        = 'S-1-5-32-544'   # Administradores (igual en cualquier idioma)
$SystemSid        = 'S-1-5-18'

function Paso($t) { Write-Host "`n== $t" -ForegroundColor Cyan }

$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Abre PowerShell como administrador y vuelve a pegar.' }
# Cliente: da el nombre en la red (canguru-<cliente>) y la etiqueta (tag:<cliente>).
$Client = "$env:CANGURU_CLIENT".Trim().ToLower()
while ($Client -notmatch '^[a-z0-9][a-z0-9-]{1,30}$') { $Client = (Read-Host -Prompt 'Nombre corto del cliente (minusculas, sin espacios)').Trim().ToLower() }
$TailscaleName = "canguru-$Client"
$TailscaleTag  = "tag:$Client"

# Clave de Tailscale: se pega cuando se pide (no se ve) o Intro para entrar con el navegador. Nunca en un fichero.
if ($env:CANGURU_TAILSCALE -eq 'browser') { $TailscaleToken = '' } else {
    do {
        $sec = Read-Host -Prompt 'Pega la clave de Tailscale (tskey-auth-...) o pulsa Intro para entrar con el navegador' -AsSecureString
        $TailscaleToken = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)).Trim()
        if ($TailscaleToken -and $TailscaleToken -notlike 'tskey-*') { Write-Host 'Eso no es una clave de Tailscale. Prueba otra vez.' -ForegroundColor Yellow }
    } until (-not $TailscaleToken -or $TailscaleToken -like 'tskey-*')
    $sec = $null
}

# ---- 1. Cuenta canguru --------------------------------------------------------------
Paso '1/3 Cuenta canguru'
if (-not (Get-LocalUser -Name $Account -ErrorAction SilentlyContinue)) {
    # Contrasena aleatoria que nadie conoce: la entrada es solo con llave.
    $bytes = New-Object byte[] 36; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $pw = ConvertTo-SecureString ([Convert]::ToBase64String($bytes) + 'aA1!') -AsPlainText -Force
    New-LocalUser -Name $Account -Password $pw -FullName 'canguru.ai' -Description 'Cuenta de canguru.ai (solo esta VM)' -PasswordNeverExpires -AccountNeverExpires | Out-Null
    Remove-Variable pw, bytes
    Write-Host 'Cuenta creada.'
} else { Write-Host 'La cuenta ya existe.' }
try {
    Add-LocalGroupMember -SID $AdminsSid -Member $Account
    Write-Host 'Anadida a Administradores de esta VM.'
} catch {
    if ($_.FullyQualifiedErrorId -like 'MemberExists*') { Write-Host 'Ya es administradora de esta VM.' } else { throw }
}

# ---- 2. OpenSSH Server, solo con llave ---------------------------------------------------
Paso '2/3 OpenSSH Server'
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*'
if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null; Write-Host 'Instalado.' } else { Write-Host 'Ya instalado.' }

$cfgDir = Join-Path $env:ProgramData 'ssh'
$cfg    = Join-Path $cfgDir 'sshd_config'
if (-not (Test-Path $cfg)) { Start-Service sshd; Start-Sleep 3; Stop-Service sshd }   # crea la configuracion y las llaves del equipo

# Llave de canguru.ai (las cuentas administradoras leen este fichero)
$keys = Join-Path $cfgDir 'administrators_authorized_keys'
if (-not (Test-Path $keys) -or -not (Select-String -Path $keys -SimpleMatch $PublicKey -Quiet)) {
    Add-Content -Path $keys -Value $PublicKey -Encoding ascii
}
icacls $keys /inheritance:r /grant "*${AdminsSid}:F" /grant "*${SystemSid}:F" | Out-Null

# Reglas al principio del fichero (en sshd_config gana la primera aparicion)
$marker = '# canguru.ai: inicio'
$text = Get-Content $cfg -Raw
if ($text -notmatch [regex]::Escape($marker)) {
    Copy-Item $cfg "$cfg.antes-de-canguru" -Force
    $block = @"
$marker
PubkeyAuthentication yes
PasswordAuthentication no
ChallengeResponseAuthentication no
PermitEmptyPasswords no
AllowUsers $Account
# canguru.ai: fin

"@
    Set-Content -Path $cfg -Value ($block + $text) -Encoding ascii
}
& (Join-Path $env:WINDIR 'System32\OpenSSH\sshd.exe') -t
if ($LASTEXITCODE -ne 0) { Copy-Item "$cfg.antes-de-canguru" $cfg -Force; throw 'La configuracion de sshd no es valida; se ha dejado la anterior.' }

# PowerShell como consola de las sesiones SSH
New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' -Force | Out-Null
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -PropertyType String -Force | Out-Null

# Cortafuegos: el puerto 22 solo desde la red de Tailscale
$ruleName = 'OpenSSH-Server-In-TCP'
if (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue) {
    Set-NetFirewallRule -Name $ruleName -Enabled True -Direction Inbound -Action Allow -RemoteAddress @('100.64.0.0/10', 'fd7a:115c:a1e0::/48')
} else {
    New-NetFirewallRule -Name $ruleName -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -RemoteAddress @('100.64.0.0/10', 'fd7a:115c:a1e0::/48') | Out-Null
}

Set-Service sshd -StartupType Automatic
Restart-Service sshd
Write-Host 'sshd en marcha, solo con llave, solo desde Tailscale.'

# ---- 3. Tailscale -------------------------------------------------------------------
Paso '3/3 Tailscale'
$ts = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
if (-not (Test-Path $ts)) {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $msi = Join-Path $env:TEMP "tailscale-setup-$arch.msi"
    Invoke-WebRequest -UseBasicParsing -Uri "https://pkgs.tailscale.com/stable/tailscale-setup-latest-$arch.msi" -OutFile $msi
    Start-Process msiexec.exe -ArgumentList '/i', "`"$msi`"", '/qn', '/norestart' -Wait
    Remove-Item $msi -Force
    for ($i = 0; $i -lt 30 -and -not (Test-Path $ts); $i++) { Start-Sleep 2 }
    Write-Host 'Instalado.'
} else { Write-Host 'Ya instalado.' }
for ($i = 0; $i -lt 30 -and (Get-Service Tailscale -ErrorAction SilentlyContinue).Status -ne 'Running'; $i++) { Start-Sleep 2 }
$tsArgs = @('up', "--hostname=$TailscaleName", '--unattended', "--advertise-tags=$TailscaleTag", '--reset')
if ($TailscaleToken) { $tsArgs += "--authkey=$TailscaleToken" }
else { Write-Host "Abre en el navegador de esta VM el enlace que sale abajo y entra con una cuenta administradora de la red de canguru.ai." -ForegroundColor Yellow }
& $ts @tsArgs
if ($LASTEXITCODE -ne 0) { throw "tailscale up ha fallado: revisa la clave o el inicio de sesion (etiqueta $TailscaleTag)." }
$TailscaleToken = $null

# ---- Resultado (mandar este bloque a canguru.ai; no contiene secretos) ----------------------------
Paso 'Resultado'
$hostKey = & (Join-Path $env:WINDIR 'System32\OpenSSH\ssh-keygen.exe') -lf (Join-Path $cfgDir 'ssh_host_ed25519_key.pub')
[pscustomobject]@{
    Equipo           = $env:COMPUTERNAME
    Sistema          = (Get-CimInstance Win32_OperatingSystem).Caption
    Arquitectura     = $env:PROCESSOR_ARCHITECTURE
    'IP Tailscale'   = (& $ts ip -4)
    'Nombre Tailscale' = $TailscaleName
    sshd             = (Get-Service sshd).Status
    'Huella SSH'     = $hostKey
} | Format-List
}
