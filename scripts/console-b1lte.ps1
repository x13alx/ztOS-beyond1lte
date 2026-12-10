<#
.SYNOPSIS
  Rejoint la console de secours zboot du Galaxy S10 (beyond1lte) par USB.

.DESCRIPTION
  Écrit pour ztOS beyond1lte (phase 2c, novembre 2026). Lecture seule côté PC :
  ne modifie ni pilote, ni carte réseau, ni pare-feu.

  1. Attend que le téléphone réponde sur 172.16.42.1, port 23 (telnetd de
     zboot, via le réseau USB NCM ; le PC reçoit 172.16.42.2 par DHCP).
  2. Ouvre la console avec PuTTY (journal de session dans -LogDir) ou, à
     défaut, avec le client Telnet de Windows (journal avec -f).
  3. Si rien ne répond avant -Timeout : liste les cartes réseau en
     172.16.42.x, le gadget USB (VID 1D6B, PID 0104) et les ports COM.
     Le port COM (ACM) prouve que le gadget est vu, mais aucun shell n'y est
     attaché dans cette image : la console passe par telnet uniquement.

.PARAMETER Timeout
  Secondes d'attente avant le diagnostic (180 par défaut).

.PARAMETER Client
  auto (PuTTY s'il est installé, sinon telnet), putty ou telnet.

.PARAMETER LogDir
  Dossier des journaux de session (releves\phase2c du dépôt par défaut,
  ignoré par Git).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\console-b1lte.ps1
#>
param(
    [int]$Timeout = 180,
    [ValidateSet('auto', 'putty', 'telnet')]
    [string]$Client = 'auto',
    [string]$LogDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'releves\phase2c')
)

$PhoneIp = '172.16.42.1'
$Port = 23

function Test-Telnet {
    $tcp = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $tcp.BeginConnect($PhoneIp, $Port, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(1000) -and $tcp.Connected) { return $true }
        return $false
    } catch {
        return $false
    } finally {
        $tcp.Close()
    }
}

function Get-UsbNetAddress {
    Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like '172.16.42.*' }
}

function Show-Diagnostic {
    Write-Host ''
    Write-Host '--- Diagnostic ---'
    $addr = Get-UsbNetAddress
    if ($addr) {
        foreach ($a in $addr) {
            Write-Host ("Carte réseau : {0} ({1})" -f $a.InterfaceAlias, $a.IPAddress)
        }
    } else {
        Write-Host 'Aucune carte réseau en 172.16.42.x (NCM absent, ou DHCP pas encore servi).'
    }
    $gadget = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like 'USB\VID_1D6B&PID_0104*' }
    if ($gadget) {
        Write-Host 'Gadget zboot vu par Windows (VID 1D6B, PID 0104) :'
        $gadget | ForEach-Object { Write-Host ("  {0} [{1}] {2}" -f $_.FriendlyName, $_.Status, $_.Class) }
    } else {
        Write-Host 'Gadget zboot absent : le téléphone ne s''est pas présenté en USB.'
    }
    $com = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '\(COM\d+\)' }
    if ($com) {
        Write-Host 'Ports COM :'
        $com | ForEach-Object { Write-Host ("  {0}" -f $_.Name) }
        Write-Host '  (pas de shell sur le port ACM dans cette image : il sert seulement de preuve que le gadget est là)'
    } else {
        Write-Host 'Aucun port COM.'
    }
    Write-Host ''
    Write-Host 'Si rien n''apparaît : voir docs\phase2c-flash.md, section « Si l''USB ne répond pas ».'
}

if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir | Out-Null }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $LogDir "console-$stamp.log"

Write-Host ("Attente de {0}:{1} pendant {2} s (Ctrl+C pour arrêter)..." -f $PhoneIp, $Port, $Timeout)
$start = Get-Date
$seenNet = $false
while (((Get-Date) - $start).TotalSeconds -lt $Timeout) {
    if (-not $seenNet) {
        $addr = Get-UsbNetAddress
        if ($addr) {
            $seenNet = $true
            $t = [int]((Get-Date) - $start).TotalSeconds
            Write-Host ("[{0} s] Réseau USB : {1} = {2}" -f $t, $addr[0].InterfaceAlias, $addr[0].IPAddress)
        }
    }
    if (Test-Telnet) {
        $t = [int]((Get-Date) - $start).TotalSeconds
        Write-Host ("[{0} s] {1}:{2} répond." -f $t, $PhoneIp, $Port)
        $putty = Get-Command putty.exe -ErrorAction SilentlyContinue
        $telnet = Get-Command telnet.exe -ErrorAction SilentlyContinue
        $use = $Client
        if ($use -eq 'auto') {
            if ($putty) { $use = 'putty' } elseif ($telnet) { $use = 'telnet' } else { $use = 'none' }
        }
        if ($use -eq 'putty' -and $putty) {
            Write-Host "PuTTY, journal : $log"
            Start-Process -FilePath $putty.Source -ArgumentList @('-telnet', $PhoneIp, '-P', "$Port", '-sessionlog', "`"$log`"")
        } elseif ($use -eq 'telnet' -and $telnet) {
            Write-Host "Telnet, journal : $log"
            & $telnet.Source -f $log $PhoneIp $Port
        } else {
            Write-Host 'Ni PuTTY ni Telnet trouvés. Installer PuTTY : winget install PuTTY.PuTTY'
            Write-Host '(ou activer Telnet, en administrateur : dism /online /Enable-Feature /FeatureName:TelnetClient)'
        }
        exit 0
    }
    Start-Sleep -Seconds 2
}
Write-Host ("Pas de réponse de {0}:{1} après {2} s." -f $PhoneIp, $Port, $Timeout)
Show-Diagnostic
exit 1
