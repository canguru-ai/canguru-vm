# Read-only check of one IMAP mailbox: does the login work, what rights it has, how much mail is there.
# Reads no message: no subject, sender or body. Only counts, folder count, rights and the newest arrival date.
# Uso: irm https://raw.githubusercontent.com/canguru-ai/canguru-vm/main/mailcheck.ps1 | iex
# Pide el buzon y la contrasena (no se ve en pantalla). No guarda nada.

& {
$ErrorActionPreference = 'Stop'
$User = "$env:MAILCHECK_USER".Trim()
while ($User -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { $User = (Read-Host -Prompt 'Buzon (correo completo)').Trim() }
$Server = "$env:MAILCHECK_HOST".Trim(); if (-not $Server) { $Server = 'mail.' + $User.Split('@')[1] }

$client = New-Object Net.Sockets.TcpClient($Server, 993)
$ssl = New-Object Net.Security.SslStream($client.GetStream(), $false)
$ssl.ReadTimeout = 20000; $ssl.WriteTimeout = 20000
$ssl.AuthenticateAsClient($Server)
$r = New-Object IO.StreamReader($ssl, [Text.Encoding]::ASCII)
$w = New-Object IO.StreamWriter($ssl, [Text.Encoding]::ASCII); $w.NewLine = "`r`n"; $w.AutoFlush = $true
$script:n = 0
function Cmd($text) {
    $script:n++; $tag = "c$($script:n)"
    $w.WriteLine("$tag $text")
    $lines = @()
    while ($true) { $l = $r.ReadLine(); if ($null -eq $l) { break }; if ($l.StartsWith("$tag ")) { return @{ ok = $l.StartsWith("$tag OK"); last = $l; lines = $lines } }; $lines += $l }
    return @{ ok = $false; last = '(sin respuesta)'; lines = $lines }
}
$greeting = $r.ReadLine()
$out = [ordered]@{ Servidor = $Server; Saludo = ($greeting -replace '^\* OK (\[[^\]]*\] )?', ''); TLS = "$($ssl.SslProtocol)" }

if ($env:MAILCHECK_NOLOGIN -eq '1') { [void](Cmd 'LOGOUT'); [pscustomobject]$out | Format-List; return }

$sec = Read-Host -Prompt "Contrasena de $User" -AsSecureString
$pw = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
$q = { param($s) '"' + ($s -replace '\\', '\\' -replace '"', '\"') + '"' }
$login = Cmd ("LOGIN " + (& $q $User) + " " + (& $q $pw))
$pw = $null; $sec = $null
$out.Login = if ($login.ok) { 'correcto' } else { 'FALLA: ' + ($login.last -replace '^c\d+ ', '') }
if ($login.ok) {
    $caps = (Cmd 'CAPABILITY').lines -join ' '
    $out.ACL = if ($caps -match '\bACL\b') { 'si' } else { 'no (el servidor no da permisos por carpeta)' }
    if ($caps -match '\bACL\b') { $mr = Cmd 'MYRIGHTS INBOX'; $out.'Permisos en INBOX' = (($mr.lines | ? { $_ -like '* MYRIGHTS*' }) -replace '^\* MYRIGHTS \S+ ', '') }
    $names = @((Cmd 'LIST "" "*"').lines | ? { $_ -like '* LIST*' } | % { if ($_ -match ' "([^"]*)"$') { $matches[1] } elseif ($_ -match ' (\S+)$') { $matches[1] } })
    $out.Carpetas = $names.Count
    $out.'Correos por carpeta' = ($names | % { $s = Cmd ('STATUS "' + $_ + '" (MESSAGES)'); $m = (($s.lines -join ' ') -replace '.*MESSAGES (\d+).*', '$1'); "$_ $m" }) -join ', '
    $st = Cmd 'STATUS INBOX (MESSAGES UNSEEN RECENT)'
    $out.'INBOX' = (($st.lines | ? { $_ -like '* STATUS*' }) -replace '^\* STATUS \S+ ', '')
    $ex = Cmd 'EXAMINE INBOX'   # solo lectura: no marca nada como leido
    $exists = (($ex.lines | ? { $_ -match '^\* (\d+) EXISTS' }) -replace '^\* (\d+) EXISTS.*', '$1')
    if ([int]"0$exists" -gt 0) {
        $f = Cmd 'FETCH * (INTERNALDATE)'   # solo la fecha de llegada del ultimo correo; FETCH de INTERNALDATE no marca como leido
        $out.'Ultimo correo llego' = (($f.lines | ? { $_ -match 'INTERNALDATE' }) -replace '.*INTERNALDATE "([^"]+)".*', '$1')
    } else { $out.'Ultimo correo llego' = '(INBOX vacio)' }
    # Cuantos correos llegaron cada dia de la ultima semana (SEARCH devuelve solo numeros)
    $en = [Globalization.CultureInfo]::InvariantCulture
    $out.'Llegadas por dia (INBOX)' = (0..6 | % { $d = (Get-Date).Date.AddDays(-$_); $sr = Cmd ('SEARCH ON ' + $d.ToString('d-MMM-yyyy', $en)); $c = @((($sr.lines | ? { $_ -like '* SEARCH*' }) -replace '^\* SEARCH ?', '').Split(' ') | ? { $_ }).Count; $d.ToString('dd/MM') + ' ' + $c }) -join ', '
    $old = Cmd ('SEARCH BEFORE ' + (Get-Date).Date.AddDays(-6).ToString('d-MMM-yyyy', $en))
    $out.'Mas antiguos (INBOX)' = @((($old.lines | ? { $_ -like '* SEARCH*' }) -replace '^\* SEARCH ?', '').Split(' ') | ? { $_ }).Count
}
[void](Cmd 'LOGOUT'); $ssl.Dispose(); $client.Dispose()
Write-Host "`n== Resultado (sin datos de correos; se puede mandar)" -ForegroundColor Cyan
[pscustomobject]$out | Format-List
}
