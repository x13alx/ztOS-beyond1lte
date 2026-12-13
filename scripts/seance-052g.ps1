# Lanceur de la séance groupée de la 0.5.2 (docs/procedures/seance-052-groupee.md).
# Ouvre la console série du téléphone (gadget 1D6B:0104), se connecte en metro
# avec le mot de passe tapé par x13alx dans CETTE fenêtre, fait « sudo -v » avec le
# même mot de passe, puis lance les parties demandées, l'une après l'autre :
#
#   powershell -ExecutionPolicy Bypass -File scripts\seance-052g.ps1 systeme socle-s0 mfc cam max77705 vibreur bt-c
#
# Parties : depot (dépose le paquet, releves\seance-052g\depot.txt), archive
# (affiche la sortie de la séance en base64), reference-1 et reference-3
# (collages du relevé de référence, releves\reference-052\), et toute partie
# de run.sh (« sudo -n bash /home/metro/seance-052g/run.sh PARTIE »).
# Une ligne par contrôle est affichée ; une QUESTION du téléphone est posée ici
# (o/n). Un verdict ARRET arrête la liste. Après bt-on ou bt-off, le téléphone
# redémarre : la session n'est pas fermée.
# Écrit pour ztOS beyond1lte, 2026-12-12. PuTTY doit être FERMÉ. Le mot de passe
# n'est ni affiché ni écrit : seul ce que le téléphone renvoie est gardé, dans
# releves\seance-052g\ (ignoré par Git, règle 3).
param(
	[Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)][string[]]$Parties,
	[string]$Port = ''
)
$ErrorActionPreference = 'Stop'
$racine = Split-Path -Parent $PSScriptRoot
$dossier = Join-Path $racine 'releves\seance-052g'
New-Item -ItemType Directory -Force $dossier | Out-Null
$brut = Join-Path $dossier ("console-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$connues = 'depot', 'archive', 'reference-1', 'reference-3', 'avant', 'socle-s0', 'systeme', 'mfc', 'cam', 'max77705', 'max-rebranche',
	'vibreur', 'bt-c', 'bt-on', 'bt-d', 'bt-off', 'bt-f', 'fin', 'recovery-retour', 'micro-gain', 'micro-veille',
	'modem-prepare', 'modem-sim', 'modem-reel', 'modem-reprise', 'modem-tiroir', 'modem-mesures', 'modem-arret'
# Un ECART de ces parties arrête aussi la liste : le modem peut être resté en
# marche, x13alx décide de la suite (puis modem-arret) ; parties-052-micro-modem.md 4.
$arretSurEcart = 'modem-prepare', 'modem-sim', 'modem-reel', 'modem-reprise', 'modem-tiroir'
# Durée maximale d'une partie (s) ; modem-mesures dure une heure (T10).
function Get-Duree([string]$p) { if ($p -eq 'modem-mesures') { return 4800 }; return 900 }
foreach ($p in $Parties) { if ($connues -notcontains $p) { Write-Host "ARRET : partie inconnue « $p » (max-sans-cable se tape dans le terminal du téléphone)"; exit 2 } }

function Write-Ligne([string]$l) { Write-Host $l; Add-Content -Path $brut -Value "== $l" -Encoding utf8 }
function Get-Envoi([string]$p) {
	switch ($p) {
		'depot' { return @{ f = (Join-Path $dossier 'depot.txt'); fin = 'PAQUET [0-9a-f]{64} DEPOSE ET VERIFIE|FAILED|No such file'; s = 180 } }
		'archive' { return @{ f = (Join-Path $dossier 'archive.txt'); fin = '=== FIN ARCHIVE'; s = 180 } }
		'reference-1' { return @{ f = (Join-Path $racine 'releves\reference-052\collage-1.txt'); fin = "FIN DE L.ÉTAPE 1|FIN DE L.ETAPE 1|ARR[EÊ]T"; s = 300 } }
		'reference-3' { return @{ f = (Join-Path $racine 'releves\reference-052\collage-3.txt'); fin = 'FIN DU RELEV'; s = 300 } }
	}
	return $null
}
foreach ($p in $Parties) { $e = Get-Envoi $p; if ($e -and -not (Test-Path $e.f)) { Write-Host "ARRET : $($e.f) absent (construire.sh pas lancé ?)"; exit 2 } }

if (-not $Port) {
	$c = Get-CimInstance Win32_PnPEntity | Where-Object { $_.PNPDeviceID -match 'VID_1D6B&PID_0104' -and $_.Name -match '\(COM\d+\)' }
	if (@($c).Count -ne 1) { Write-Ligne "ARRET : port série du téléphone introuvable ($(@($c).Count) trouvé(s)) ; console série allumée ? câble branché ?"; exit 1 }
	$Port = [regex]::Match(@($c)[0].Name, 'COM\d+').Value
}
$sp = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
$sp.Encoding = [System.Text.Encoding]::UTF8
$sp.ReadTimeout = 500
$sp.DtrEnable = $true
try { $sp.Open() } catch { Write-Ligne "ARRET : $Port ne s'ouvre pas (PuTTY encore ouvert ?)"; exit 1 }

$recu = New-Object System.Text.StringBuilder
function Read-Console { try { $c = $sp.ReadExisting() } catch { $c = '' }; if ($c) { [void]$recu.Append($c); Add-Content -Path $brut -Value $c -NoNewline -Encoding utf8 } }
function Wait-Motif([string]$motif, [int]$secondes) {
	$fin = (Get-Date).AddSeconds($secondes)
	while ((Get-Date) -lt $fin) { Read-Console; if ($recu.ToString() -match $motif) { return $true }; Start-Sleep -Milliseconds 200 }
	return $false
}
function Send-Ligne([string]$l) { $sp.Write($l + "`r") }
function Send-Secret($s) {
	$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
	try { $sp.Write([Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) + "`r") } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

$redemarre = $false
try {
	Send-Ligne ''
	if (-not (Wait-Motif 'login:\s*$|\$\s*$' 15)) { Write-Ligne "ARRET : pas d'invite sur $Port (ztOS démarré ? console série allumée ?)"; exit 1 }
	$mdp = Read-Host -AsSecureString 'Mot de passe de metro (rien ne s''affiche)'
	if ($recu.ToString() -match 'login:\s*$') {
		[void]$recu.Clear(); Send-Ligne 'metro'
		if (-not (Wait-Motif '(Password|Mot de passe)\s*:\s*$' 15)) { Write-Ligne 'ARRET : pas de demande de mot de passe'; exit 1 }
		Send-Secret $mdp; [void]$recu.Clear()
		if (-not (Wait-Motif '\$\s*$' 30)) { Write-Ligne 'ARRET : connexion refusée (mot de passe ?)'; exit 1 }
	}
	[void]$recu.Clear(); Send-Ligne 'sudo -v'
	if (Wait-Motif '(\[sudo\][^\r\n]*|[Pp]assword[^\r\n]*|Mot de passe[^\r\n]*):\s*$' 8) { [void]$recu.Clear(); Send-Secret $mdp }
	if (-not (Wait-Motif '\$\s*$' 20) -or $recu.ToString() -match 'incorrect|Sorry|Désolé') { Write-Ligne 'ARRET : sudo -v refusé'; exit 1 }
	Send-Ligne 'stty -echo'; Start-Sleep -Milliseconds 500; Read-Console

	foreach ($p in $Parties) {
		[void]$recu.Clear()
		Write-Ligne "-- partie $p"
		$e = Get-Envoi $p
		if ($e) {
			$texte = (Get-Content -Raw -Encoding utf8 $e.f) -replace "`r", ''
			foreach ($l in ($texte -split "`n")) { Send-Ligne $l; Start-Sleep -Milliseconds 15 }
			if (-not (Wait-Motif $e.fin $e.s)) { Write-Ligne "ARRET : $p sans fin en $($e.s) s (relevé brut : $brut)"; break }
			$m = [regex]::Match($recu.ToString(), $e.fin).Value
			Write-Ligne "$p : $m"
			if ($m -match 'FAILED|No such file|ARR') { break }
			continue
		}
		Send-Ligne "sudo -n bash /home/metro/seance-052g/run.sh $p"
		$v = $null; $vues = 0; $consignes = 0; $fin = (Get-Date).AddSeconds((Get-Duree $p))
		while ((Get-Date) -lt $fin) {
			Read-Console
			$t = $recu.ToString()
			# consignes à x13alx des parties du shell 11 (« >>> PARLE NORMALEMENT <<< »…), affichées aussitôt
			$k = [regex]::Matches($t, "(?m)^>>>[^\r\n]*\r?\n")
			while ($consignes -lt $k.Count) { Write-Host ("  " + $k[$consignes].Value.TrimEnd()) -ForegroundColor Yellow; $consignes++ }
			$q = [regex]::Matches($t, "(?m)^QUESTION $([regex]::Escape($p))\.\S+ : ([^\r\n]*)\r?\n")
			if ($q.Count -gt $vues) {
				$vues = $q.Count
				$r = Read-Host ("  " + $q[$q.Count - 1].Groups[1].Value)
				Send-Ligne $r
			}
			$v = [regex]::Match($t, "(?m)^VERDICT $([regex]::Escape($p)) (OK|ECART|ARRET)[^\r\n]*").Value
			if ($v) { break }
			if ($t -match '(?m)^(REFUS|usage) ') { break }
			Start-Sleep -Milliseconds 200
		}
		foreach ($c in [regex]::Matches($recu.ToString(), "(?m)^(CONTROLE|ECRITURE) [^\r\n]*")) { Write-Host "  $($c.Value)" }
		if (-not $v) { Write-Ligne "ARRET : $p sans verdict (relevé brut : $brut)"; break }
		Write-Ligne $v
		if ($p -eq 'bt-on' -and $v -notmatch ' ARRET') { $redemarre = $true; Write-Ligne 'le téléphone S''ÉTEINT dans 10 s : poser la SIM du modem, puis rallumer'; break }
		if ($p -eq 'bt-off' -and $v -notmatch ' ARRET') { $redemarre = $true; Write-Ligne 'le téléphone redémarre dans 10 s'; break }
		if ($p -eq 'bt-on' -or $p -eq 'bt-off') { break }
		if ($v -match ' ARRET') { break }
		if ($v -match ' ECART' -and $arretSurEcart -contains $p) { Write-Ligne "$p en ECART : liste arrêtée, x13alx décide (modem peut-être en marche : modem-arret)"; break }
	}
	if (-not $redemarre) { Send-Ligne 'stty echo'; Send-Ligne 'exit'; Start-Sleep -Milliseconds 500 }
	Write-Host "relevé brut : $brut"
}
finally { $sp.Close() }
