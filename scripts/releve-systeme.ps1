# Relevé en LECTURE SEULE depuis ztOS démarré, par la console série :
# se connecte en metro avec le mot de passe tapé par x13alx dans CETTE fenêtre,
# envoie un script de scripts\telephone\ à « bash -s » (aucun sudo), garde
# tout ce que le téléphone renvoie dans releves\systeme\ (ignoré par Git,
# règle 3), puis ferme la session (exit). Même méthode que
# verdict-052-systeme.ps1. Écrit pour ztOS beyond1lte, 2026-12-13.
#
#   powershell -ExecutionPolicy Bypass -File scripts\releve-systeme.ps1
#   (par défaut : scripts\telephone\releve-053-systeme.sh)
#
# PuTTY doit être FERMÉ (un seul programme peut tenir le port). Le mot de
# passe n'est ni affiché, ni écrit nulle part. Le script envoyé masque les
# numéros, les textes de SMS et les adresses MAC avant l'envoi.
param(
	[string]$Port = '',
	[string]$Script = 'releve-053-systeme.sh',
	[string]$Borne = 'FIN_RELEVE_053',
	[int]$Attente = 300,
	# -Sudo (accord de x13alx pour un relevé précis) : « sudo -v » avant l'envoi,
	# mot de passe tapé par x13alx dans cette fenêtre, jamais affiché ni écrit ;
	# le script envoyé n'emploie ensuite que « sudo -n ».
	[switch]$Sudo,
	# -Alerte MOTIF : à chaque nouvelle ligne du téléphone qui le contient,
	# -AlerteTexte s'affiche ici en grand, avec un bip (par exemple la carte
	# qui demande son code PIN pendant releve-053-essai-ipv4.sh).
	[string]$Alerte = '',
	[string]$AlerteTexte = 'TAPE LE CODE PIN MAINTENANT (dans Paramètres du téléphone)',
	# -AlerteLigne (séance du son des appels, 2026-12-13) : au lieu de
	# -AlerteTexte, le reste de la ligne qui suit le motif (ligne complète
	# seulement), pour qu'un même script donne plusieurs consignes.
	[switch]$AlerteLigne,
	# -Entete « NOM=valeur » : une ligne envoyée avant le script (par exemple
	# MARCHE=M1 pour seance-son-appel.sh) ; rien d'autre n'est accepté.
	[string]$Entete = ''
)
$ErrorActionPreference = 'Stop'
$racine = Split-Path -Parent $PSScriptRoot
# un chemin complet est pris tel quel (essai 6 : releves\essai6\, fabriqué par
# scripts/prepare-essai6-b1lte.sh, hors Git) ; sinon scripts\telephone\
if ([IO.Path]::IsPathRooted($Script)) { $fichier = $Script }
else { $fichier = Join-Path $racine ('scripts\telephone\' + $Script) }
$dossier = Join-Path $racine 'releves\systeme'
New-Item -ItemType Directory -Force $dossier | Out-Null
$brut = Join-Path $dossier ("{0}-{1}.txt" -f [IO.Path]::GetFileNameWithoutExtension($Script), (Get-Date -Format 'yyyyMMdd-HHmmss'))
function Write-Fin([string]$l) { Write-Host $l; Add-Content -Path $brut -Value "== $l" -Encoding utf8 }

if (-not (Test-Path $fichier)) { Write-Fin "RELEVE ARRET : $fichier absent"; exit 1 }
if (-not $Port) {
	$p = Get-CimInstance Win32_PnPEntity | Where-Object { $_.PNPDeviceID -match 'VID_1D6B&PID_0104' -and $_.Name -match '\(COM\d+\)' }
	if (@($p).Count -ne 1) { Write-Fin "RELEVE ARRET : port série du téléphone introuvable ($(@($p).Count) trouvé(s)) ; console série allumée dans Paramètres ?"; exit 1 }
	$Port = [regex]::Match(@($p)[0].Name, 'COM\d+').Value
}
$texte = (Get-Content -Raw -Encoding utf8 $fichier) -replace "`r", ''
if ($texte -match "(?m)^ZRELEVEFIN$") { Write-Fin "RELEVE ARRET : le script contient la borne ZRELEVEFIN"; exit 1 }
if ($Entete) {
	if ($Entete -notmatch '^[A-Z_]+=[A-Za-z0-9_]+$') { Write-Fin "RELEVE ARRET : -Entete « $Entete » refusé (NOM=valeur seulement)"; exit 1 }
	$texte = $Entete + "`n" + $texte
}

$sp = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
$sp.Encoding = [System.Text.Encoding]::UTF8
$sp.NewLine = "`n"
$sp.ReadTimeout = 500
$sp.DtrEnable = $true
try { $sp.Open() } catch { Write-Fin "RELEVE ARRET : $Port ne s'ouvre pas (PuTTY encore ouvert ?)"; exit 1 }

$recu = New-Object System.Text.StringBuilder
$script:alertesVues = 0
function Show-Alerte {
	if (-not $Alerte) { return }
	$motif = if ($AlerteLigne) { $Alerte + '([^\r\n]*)\r?\n' } else { $Alerte }
	$m = [regex]::Matches($recu.ToString(), $motif)
	$n = $m.Count
	if ($n -lt $script:alertesVues) { $script:alertesVues = 0 }	# $recu vidé
	while ($script:alertesVues -lt $n) {
		$t = if ($AlerteLigne) { $m[$script:alertesVues].Groups[1].Value.Trim() } else { $AlerteTexte }
		$script:alertesVues++
		Write-Host ''
		Write-Host ('  >>> ' + $t + ' <<<  ') -ForegroundColor Yellow -BackgroundColor DarkRed
		Write-Host ''
		try { [console]::Beep(1000, 400); [console]::Beep(1000, 400) } catch { }
	}
}
function Wait-Motif([string]$motif, [int]$secondes) {
	$fin = (Get-Date).AddSeconds($secondes)
	while ((Get-Date) -lt $fin) {
		try { $c = $sp.ReadExisting() } catch { $c = '' }
		if ($c) { [void]$recu.Append($c); Add-Content -Path $brut -Value $c -NoNewline -Encoding utf8; Show-Alerte }
		if ($recu.ToString() -match $motif) { return $true }
		Start-Sleep -Milliseconds 200
	}
	return $false
}
function Send-Ligne([string]$l) { $sp.Write($l + "`r") }

try {
	Send-Ligne ''
	if (-not (Wait-Motif 'login:\s*$|\$\s*$' 15)) { Write-Fin "RELEVE ARRET : pas d'invite login: sur $Port (console série allumée ? ztOS démarré ?)"; exit 1 }
	if ($recu.ToString() -match 'login:\s*$') {
		[void]$recu.Clear()
		Send-Ligne 'metro'
		if (-not (Wait-Motif '(Password|Mot de passe)\s*:\s*$' 15)) { Write-Fin "RELEVE ARRET : pas de demande de mot de passe"; exit 1 }
		$mdp = Read-Host -AsSecureString 'Mot de passe de metro (rien ne s''affiche)'
		$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($mdp)
		try { $sp.Write([Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) + "`r") }
		finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
		[void]$recu.Clear()
		if (-not (Wait-Motif '\$\s*$' 30)) { Write-Fin "RELEVE ARRET : connexion refusée (mot de passe ?)"; exit 1 }
	}
	if ($Sudo) {
		[void]$recu.Clear()
		Send-Ligne 'sudo -k; sudo -v'
		if (-not (Wait-Motif '(\[sudo\]|[Pp]assword|[Mm]ot de passe)[^\n]*:\s*$' 15)) { Write-Fin "RELEVE ARRET : pas de demande de mot de passe de sudo"; exit 1 }
		$mdp = Read-Host -AsSecureString 'Mot de passe de sudo (rien ne s''affiche)'
		$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($mdp)
		try { $sp.Write([Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) + "`r") }
		finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
		[void]$recu.Clear()
		$vu = Wait-Motif '\$\s*$|[Ss]orry|incorrect|[Pp]assword[^\n]*:\s*$' 30
		if (-not $vu -or $recu.ToString() -match '[Ss]orry|incorrect|[Pp]assword[^\n]*:\s*$') {
			try { $sp.Write([string][char]3); Send-Ligne 'exit' } catch { }
			Write-Fin "RELEVE ARRET : sudo refusé (mot de passe ?)"; exit 1
		}
	}
	Write-Host "connecté ; envoi du relevé (lectures seulement)…"
	[void]$recu.Clear()
	# édition de ligne coupée avant l'envoi (tabulations : voir verdict-052-systeme.ps1)
	Send-Ligne 'set +o emacs +o vi; stty -echo'
	Start-Sleep -Milliseconds 500
	Send-Ligne "bash -s <<'ZRELEVEFIN'"
	foreach ($l in ($texte -split "`n")) { Send-Ligne $l; Start-Sleep -Milliseconds 15 }
	Send-Ligne 'ZRELEVEFIN'
	Write-Host "relevé en cours (au plus $Attente s)…"
	$ok = Wait-Motif ("(?m)^" + $Borne + "\r?\n") $Attente
	try { Send-Ligne 'stty echo; set -o emacs'; Send-Ligne 'exit' } catch { }
	if (-not $ok) { Write-Fin "RELEVE ARRET : pas de fin du relevé en $Attente s (brut : $brut)"; exit 1 }
	Write-Fin "RELEVE OK : $brut"
	exit 0
}
finally {
	try { $sp.DtrEnable = $false; $sp.DiscardInBuffer(); $sp.DiscardOutBuffer() } catch { }
	try { $sp.BaseStream.Close() } catch { }
	try { $sp.Close() } catch { }
}
