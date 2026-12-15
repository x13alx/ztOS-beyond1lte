# Contrôle S de l'installation de ztOS 0.5.2 (docs/procedures/installation-052.md) :
# ouvre la console série du téléphone (gadget 1D6B:0104, pilote usbser), se
# connecte en metro avec le mot de passe tapé par x13alx dans CETTE fenêtre, envoie
# scripts/telephone/verdict-052-systeme.sh à « bash -s » (aucun sudo, lectures
# seulement), affiche la ligne VERDICT, puis ferme la session (exit).
# Écrit pour ztOS beyond1lte, 2026-12-12. Lancé par x13alx, dans PowerShell,
# depuis la racine du dépôt :
#
#   powershell -ExecutionPolicy Bypass -File scripts\verdict-052-systeme.ps1
#   retour à la 0.5.1 forme B (son image dit « #94 », écart E1 connu) :
#   powershell -ExecutionPolicy Bypass -File scripts\verdict-052-systeme.ps1 -Version 0.5.1-alpha -Boot 97 -BootImage 94
#
# PuTTY doit être FERMÉ (un seul programme peut tenir le port). Le mot de passe
# n'est ni affiché, ni écrit nulle part : seul ce que le téléphone renvoie est
# gardé, dans releves\installation-052\ (ignoré par Git, règle 3).
#
# 2026-12-13 (décision de x13alx, numéro à une seule source) : sans -Version ni
# -Boot, les valeurs attendues viennent du fichier VERSION du dépôt :
# VERSION_ID = ZTOS_VERSION, plus « -ZTOS_STAGE » s'il y a une étape (comme
# scripts/version.sh ; corrige l'écart « 0.5.2 » contre « 0.5.2-alpha »), et
# le numéro du BOOT = ZTOS_BOOT.
#
# 2026-12-14 (0.6, shell 2) : le script du téléphone n'affiche qu'UNE ligne, le
# verdict ; elle arrivait collée derrière l'invite de bash, ses invites de
# suite (« > », une par ligne du script envoyé) et une séquence d'échappement
# (OSC 3008, le contexte que bash annonce avant chaque commande), vu dans les
# deux relevés bruts du 2026-12-13 : pas reconnue, 7 min d'attente, puis « pas
# de verdict ». Trois corrections : l'invite de suite est vidée avant l'envoi
# (PS2=) ; le script du téléphone passe à la ligne avant son verdict ; et ici
# les séquences d'échappement sont retirées avant la recherche, qui accepte le
# verdict derrière une invite. Deux modes sans téléphone, pour
# scripts\test-verdict-systeme.ps1 :
#   -Attendu          affiche les valeurs attendues (VERSION), sans rien ouvrir
#   -Rejoue FICHIER   cherche le verdict dans un relevé brut déjà enregistré
param(
	[string]$Port = '',
	[string]$Version = '',
	[int]$Boot = 0,
	[int]$BootImage = 0,
	[switch]$Attendu,
	[string]$Rejoue = ''
)
# La ligne du verdict, une fois les séquences d'échappement retirées : en
# début de ligne, ou derrière une invite (« … $ » ou « … # ») et des invites de
# suite (« > > > VERDICT … »). Jamais au milieu d'une ligne de script renvoyée
# en écho : là, le mot est précédé d'autre chose. La ligne doit être finie
# (retour à la ligne reçu).
$MotifVerdict = '(?m)^(?:[^\n]{0,120}[$#] )?(?:> ?)*(VERDICT systeme (?:OK|ARRET)[^\n]*)\n'
function Get-Verdict([string]$t) {
	$e = [string][char]27
	$t = $t -replace "`r", ''
	$t = [regex]::Replace($t, $e + '\][^\x07\x1B]*(?:\x07|' + $e + '\\)', '')	# OSC … ST ou BEL
	$t = [regex]::Replace($t, $e + 'P[^\x1B]*' + $e + '\\', '')	# DCS … ST
	$t = [regex]::Replace($t, $e + '\[[0-9;?!]*[ -/]*[@-~]', '')	# CSI
	$t = [regex]::Replace($t, $e + '[78=>]', '')
	return [regex]::Match($t, $MotifVerdict).Groups[1].Value
}
if ($Rejoue) {
	$v = Get-Verdict (Get-Content -Raw -Encoding utf8 $Rejoue)
	if (-not $v) { Write-Host "VERDICT systeme ARRET : pas de verdict dans $Rejoue"; exit 1 }
	Write-Host $v
	if ($v -match '^VERDICT systeme OK') { exit 0 } else { exit 1 }
}
$ErrorActionPreference = 'Stop'
$racine = Split-Path -Parent $PSScriptRoot
if (-not $Version -or $Boot -eq 0) {
	$vf = @{}
	foreach ($l in (Get-Content -Encoding utf8 (Join-Path $racine 'VERSION'))) {
		if ($l -match '^(ZTOS_[A-Z]+)=(.*)$') { $vf[$Matches[1]] = $Matches[2] }
	}
	if (-not $vf['ZTOS_VERSION'] -or -not $vf['ZTOS_BOOT']) { Write-Host "VERDICT systeme ARRET : VERSION sans ZTOS_VERSION ou ZTOS_BOOT"; exit 1 }
	if (-not $Version) { $Version = $vf['ZTOS_VERSION'] + $(if ($vf['ZTOS_STAGE']) { '-' + $vf['ZTOS_STAGE'] } else { '' }) }
	if ($Boot -eq 0) { $Boot = [int]$vf['ZTOS_BOOT'] }
}
if ($BootImage -eq 0) { $BootImage = $Boot }
if ($Attendu) { Write-Host "attendu : VERSION_ID=$Version BOOT=$Boot image=$BootImage"; exit 0 }
$script =Join-Path $racine 'scripts\telephone\verdict-052-systeme.sh'
$dossier = Join-Path $racine 'releves\installation-052'
New-Item -ItemType Directory -Force $dossier | Out-Null
$brut = Join-Path $dossier ("systeme-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Write-Verdict([string]$ligne) {
	Write-Host $ligne
	Add-Content -Path $brut -Value "== $ligne" -Encoding utf8
}

if (-not $Port) {
	$p = Get-CimInstance Win32_PnPEntity | Where-Object { $_.PNPDeviceID -match 'VID_1D6B&PID_0104' -and $_.Name -match '\(COM\d+\)' }
	if (@($p).Count -ne 1) { Write-Verdict "VERDICT systeme ARRET : port série du téléphone introuvable ($(@($p).Count) trouvé(s)) ; console série allumée dans Paramètres ?"; exit 1 }
	$Port = [regex]::Match(@($p)[0].Name, 'COM\d+').Value
}
$texte = (Get-Content -Raw -Encoding utf8 $script) -replace "`r", ''
if ($texte -match "(?m)^ZV052FIN$") { Write-Verdict "VERDICT systeme ARRET : le script contient la borne ZV052FIN"; exit 1 }

$sp = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
$sp.Encoding = [System.Text.Encoding]::UTF8
$sp.NewLine = "`n"
$sp.ReadTimeout = 500
$sp.DtrEnable = $true
try { $sp.Open() } catch { Write-Verdict "VERDICT systeme ARRET : $Port ne s'ouvre pas (PuTTY encore ouvert ?)"; exit 1 }

$recu = New-Object System.Text.StringBuilder
function Wait-Motif([string]$motif, [int]$secondes) {
	$fin = (Get-Date).AddSeconds($secondes)
	while ((Get-Date) -lt $fin) {
		try { $c = $sp.ReadExisting() } catch { $c = '' }
		if ($c) { [void]$recu.Append($c); Add-Content -Path $brut -Value $c -NoNewline -Encoding utf8 }
		if ($recu.ToString() -match $motif) { return $true }
		Start-Sleep -Milliseconds 200
	}
	return $false
}
function Send-Ligne([string]$l) { $sp.Write($l + "`r") }

try {
	Send-Ligne ''
	if (-not (Wait-Motif 'login:\s*$|\$\s*$' 15)) { Write-Verdict "VERDICT systeme ARRET : pas d'invite login: sur $Port (console série allumée ? ztOS démarré ?)"; exit 1 }
	if ($recu.ToString() -match 'login:\s*$') {
		[void]$recu.Clear()
		Send-Ligne 'metro'
		if (-not (Wait-Motif '(Password|Mot de passe)\s*:\s*$' 15)) { Write-Verdict "VERDICT systeme ARRET : pas de demande de mot de passe"; exit 1 }
		$mdp = Read-Host -AsSecureString 'Mot de passe de metro (rien ne s''affiche)'
		$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($mdp)
		try { $sp.Write([Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) + "`r") }
		finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
		[void]$recu.Clear()
		if (-not (Wait-Motif '\$\s*$' 30)) { Write-Verdict "VERDICT systeme ARRET : connexion refusée (mot de passe ?)"; exit 1 }
	}
	Write-Host "connecté ; envoi du relevé (lectures seulement)…"
	[void]$recu.Clear()
	# Édition de ligne coupée (readline) AVANT d'envoyer le script : sinon chaque
	# tabulation du script lance la complétion de bash (« Display all …
	# possibilities? »), qui avale la suite et fige la session sans rien
	# afficher (défaut vu par x13alx le 2026-12-12). Les tabulations passent alors
	# telles quelles. PS2 vidé : plus d'invite « > » à chaque ligne du script
	# envoyé, la ligne du verdict arrive seule sur sa ligne.
	Send-Ligne 'set +o emacs +o vi; stty -echo; PS2='
	Start-Sleep -Milliseconds 500
	Send-Ligne "bash -s $Version $Boot $BootImage <<'ZV052FIN'"
	foreach ($l in ($texte -split "`n")) { Send-Ligne $l; Start-Sleep -Milliseconds 15 }
	Send-Ligne 'ZV052FIN'
	Write-Host "relevé en cours sur le téléphone (au plus 7 min ; l'attente de fin de démarrage compte)…"
	# fin dès la ligne VERDICT reçue, sans attendre la fin de la session
	$v = ''
	$fin = (Get-Date).AddSeconds(420)
	while (-not $v -and (Get-Date) -lt $fin) {
		[void](Wait-Motif 'VERDICT systeme (OK|ARRET)[^\n]*\n' 5)
		$v = Get-Verdict $recu.ToString()
		if (-not $v) { Start-Sleep -Milliseconds 500 }
	}
	$ok = [bool]$v
	try { Send-Ligne 'stty echo; set -o emacs'; Send-Ligne 'exit' } catch { }
	if (-not $ok -or -not $v) { Write-Verdict "VERDICT systeme ARRET : pas de verdict du téléphone en 7 min (relevé brut : $brut)"; exit 1 }
	Write-Host $v
	Write-Host "relevé brut : $brut"
	if ($v -match '^VERDICT systeme OK') { exit 0 } else { exit 1 }
}
finally {
	# fermeture sans attendre le téléphone : DTR baissé, tampons vidés ; la
	# session est fermée par « exit » ci-dessus
	try { $sp.DtrEnable = $false; $sp.DiscardInBuffer(); $sp.DiscardOutBuffer() } catch { }
	try { $sp.BaseStream.Close() } catch { }
	try { $sp.Close() } catch { }
}
