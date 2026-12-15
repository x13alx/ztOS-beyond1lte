# pilote-b1lte : pilotage automatique du téléphone par la console série,
# sans personne au clavier. Écrit pour ztOS beyond1lte, 2026-12-14 (0.6,
# shell 1, consigne s01 point 5 ; décision de x13alx du 2026-12-14 : les shells
# pilotent le téléphone eux-mêmes, il suit et intervient au besoin).
# Même méthode que releve-systeme.ps1 (connexion en metro, script envoyé à
# « bash -s », session fermée par exit), plus : le redémarrage et l'attente
# du retour, un journal horodaté de chaque action, un filet qui refuse les
# commandes interdites.
#
#   $env:ZT_MDP = (mot de passe de test, donné par x13alx ; jamais écrit)
#   powershell -ExecutionPolicy Bypass -File scripts\pilote-b1lte.ps1 -Action etat
#   ... -Action lancer -Script chemin\essai.sh [-Sudo] [-Attente 300] [-Nom essai]
#   ... -Action commande -Commande 'systemctl is-active zchg-b1lte' [-Sudo]
#   ... -Action redemarrer [-Retour 300]
#   ... -Action verifier -Script chemin\essai.sh     (le filet seul, sans téléphone)
#   ... -Action autotest                              (le filet essayé sur ses exemples)
#
# PERMIS sans redemander (LISEZ-MOI des shells, consigne s01) : relevés, essais
# qui ne gardent rien, redémarrages, relances de services.
# INTERDIT sans accord exprès de x13alx : écritures matérielles (règle 11),
# partitions de démarrage (règle 2), EFS et sauvegardes (règle 4), toute
# écriture sur une partition (règle 12). Le filet ci-dessous refuse les
# commandes qui y ressemblent ; il n'a PAS d'option pour passer outre. Ce
# n'est pas une preuve : un script reste à relire avant d'être envoyé.
#
# Sorties, dans -Dossier (défaut : releves\pilote du dépôt, ignoré par Git,
# règle 3) :
#   journal.txt                      une ligne horodatée par action
#   AAAAMMJJ-HHMMSS-<nom>.txt        ce que le téléphone a renvoyé, chaque
#                                    ligne précédée de son heure
# Le mot de passe vient de $env:ZT_MDP : il n'est ni affiché, ni écrit ; un
# script qui le contient est refusé, et s'il apparaissait dans ce que le
# téléphone renvoie, il serait remplacé par ***.
# Le script envoyé doit finir par « echo FIN_PILOTE » (ajouté s'il manque).
#
# Codes : 0 fait ; 1 arrêt (port, connexion, délai) ; 2 refus du filet.
param(
	[ValidateSet('etat', 'lancer', 'seance', 'commande', 'redemarrer', 'telechargement', 'verifier', 'autotest')]
	[string]$Action = 'etat',
	[string]$Script = '',
	[string]$Commande = '',
	[string]$Nom = '',
	[int]$Attente = 300,
	[int]$Retour = 300,
	[string]$Dossier = '',
	[string]$Accord = '',
	[string]$Reponses = '',
	[switch]$Sudo
)
$ErrorActionPreference = 'Stop'
$Borne = 'FIN_PILOTE'
if (-not $Dossier) { $Dossier = Join-Path (Split-Path -Parent $PSScriptRoot) 'releves\pilote' }
$mdp = $env:ZT_MDP

# --- le filet : motifs refusés (une raison par motif) ---
$Refus = @(
	@('\bdd\b[^\n]*\bof\s*=\s*/dev/', 'dd vers un peripherique (regles 2 et 12)'),
	@('/dev/block/sd[a-z]+[0-9]+', 'partition nommee en dur (regle 12)'),
	@('>\s*/dev/(block|sd[a-z]|mmcblk|disk)', 'ecriture dans un peripherique de stockage'),
	@('\b(mkfs(\.\w+)?|mke2fs|mkswap|blkdiscard|sgdisk|gdisk|parted|fdisk|sfdisk|wipefs|resize2fs|tune2fs|e2fsck|fsck(\.\w+)?|badblocks|fstrim)\b', 'outil de partition ou de systeme de fichiers'),
	@('\b(sboot|up_param|bootloader|vbmeta|keystorage|cm\.bin)\b', 'partition de demarrage nommee (regle 2)'),
	@('\b(zflash|ecrire-userdata|heimdall|fastboot|odin)\b', 'outil de flash'),
	@('\breboot\b[^\n]*\b(download|bootloader|fastboot)\b', 'redemarrage vers le mode de telechargement'),
	@('\bi2cset\b', 'ecriture I2C (regle 11)'),
	# w1@ADRESSE REGISTRE rN est une lecture (le pointeur de registre) : permise
	@('\bi2ctransfer\b[^\n]*\bw([2-9]|[0-9]{2,})@', 'ecriture I2C par i2ctransfer (regle 11)'),
	@('\bi2ctransfer\b[^\n]*\bw1@(?>\S+)\s+(?>\S+)(?!\s+r[0-9])', 'ecriture I2C par i2ctransfer, un octet sans lecture (regle 11)'),
	@('\bdevmem2?\s+\S+\s+\S+\s+\S', 'ecriture par devmem (regle 11)'),
	@('(>|\btee\b)[^\n|;&]*/sys/(class/power_supply|bus/i2c|kernel/debug|class/regulator|devices/platform/[^\s]*(max77705|s2mp|acpm|tmu))', 'ecriture dans un fichier du noyau qui regle le materiel (regle 11)'),
	@('\bmount\b[^\n]*/efs', 'montage de /efs'),
	@('(>|>>|\btee\b)[^\n|;&]*/efs\b', 'ecriture dans /efs (regle 4)'),
	@('\b(rm|mv|cp|install|ln|chmod|chown|truncate|shred|sed\s+-i)\b[^\n|;&]*\s/efs\b', 'modification de /efs (regle 4)'),
	@('\b(rm|mv|truncate|shred)\b[^\n|;&]*[Ss]auvegardes', 'sauvegardes (regle 4)')
)
function Test-Filet([string]$texte) {
	# les commentaires entiers ne comptent pas ; rend la liste des refus
	$trouve = @()
	$n = 0
	foreach ($l in ($texte -split "`n")) {
		$n++
		if ($mdp -and $l.Contains($mdp)) { $trouve += ("ligne {0} : le mot de passe est ecrit dans le script" -f $n); continue }
		if ($env:ZT_PIN -and $l -match ('(^|[^0-9])' + [regex]::Escape($env:ZT_PIN) + '([^0-9]|$)')) { $trouve += ("ligne {0} : le code PIN est ecrit dans le script (balise @ZT_PIN@)" -f $n); continue }
		if ($l -match '^\s*#') { continue }
		foreach ($r in $Refus) {
			if ($l -match $r[0]) { $trouve += ("ligne {0} : {1} : {2}" -f $n, $r[1], $l.Trim()) }
		}
	}
	return , $trouve
}

function Write-Journal([string]$quoi, [string]$resultat, [string]$sortie) {
	New-Item -ItemType Directory -Force $Dossier | Out-Null
	if ($mdp) { $quoi = $quoi.Replace($mdp, '***'); $resultat = $resultat.Replace($mdp, '***') }
	$ligne = "{0} | {1} | {2} | {3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $quoi, $resultat, $sortie
	Add-Content -Path (Join-Path $Dossier 'journal.txt') -Value $ligne -Encoding utf8
}
function Stop-Pilote([string]$quoi, [string]$pourquoi, [int]$code) {
	Write-Host "ARRET : $pourquoi"
	Write-Journal $quoi ("ARRET : " + $pourquoi) ''
	exit $code
}

# --- autotest et verifier : sans téléphone ---
if ($Action -eq 'autotest') {
	$refuses = @(
		'dd if=/dev/zero of=/dev/block/by-name/system', 'cat x > /dev/block/sda25', 'i2cset -y 5 0x69 0xb7 0x10',
		'i2ctransfer -y 5 w2@0x66 0x12 0x01', 'i2ctransfer -y 5 w1@0x66 0x12', 'devmem 0x15c40000 32 1', 'busybox devmem 0x10 8 0xff', 'mkfs.ext4 /dev/sda1',
		'echo 0 > /sys/class/power_supply/max77705-charger/constant_charge_current', 'mount -o remount,rw /efs',
		'rm -f /efs/imei/x', 'echo x > /efs/y', 'systemctl reboot --reboot-argument=download', 'zflash ecrire-userdata',
		'blkdiscard /dev/x', 'cat sboot.bin', 'echo 1 | tee /sys/bus/i2c/devices/5-0066/x', 'rm -rf /mnt/Sauvegardes/efs'
	)
	$permis = @(
		'cat /sys/class/power_supply/max170xx_battery/temp', 'devmem 0x15c40008 32', 'i2cget -y 5 0x69 0xb3',
		'i2ctransfer -y 5 w1@0x36 0x08 r2', 'sudo -n systemctl restart zchg-b1lte', 'journalctl -b -n 50', 'ls -l /efs',
		'# dd if=x of=/dev/sda', 'systemctl reboot', 'dd if=/dev/zero of=/tmp/essai bs=1M count=1', 'cat /proc/partitions',
		'echo 3 > /proc/sys/vm/drop_caches'
	)
	$ko = 0; $ok = 0
	$garde = $mdp; $mdp = 'motdepasse-d-essai'
	if ((Test-Filet 'echo motdepasse-d-essai | sudo -S id').Count -ge 1) { $ok++ } else { $ko++; Write-Host 'KO  mot de passe dans le script : devait etre refuse' }
	$mdp = $garde
	foreach ($c in $refuses) { if ((Test-Filet $c).Count -ge 1) { $ok++ } else { $ko++; Write-Host "KO  devait etre refuse : $c" } }
	foreach ($c in $permis) { if ((Test-Filet $c).Count -eq 0) { $ok++ } else { $ko++; Write-Host "KO  devait etre permis : $c" } }
	Write-Host "== $ok OK, $ko KO"
	if ($ko -eq 0) { exit 0 } else { exit 1 }
}

$texte = ''
$quoi = $Action
if ($Action -eq 'lancer' -or $Action -eq 'verifier' -or $Action -eq 'seance') {
	if (-not $Script -or -not (Test-Path -LiteralPath $Script)) { Write-Host "ARRET : script absent ($Script)"; exit 1 }
	$texte = (Get-Content -Raw -Encoding utf8 -LiteralPath $Script) -replace "`r", ''
	if (-not $Nom) { $Nom = [IO.Path]::GetFileNameWithoutExtension($Script) }
	$empreinte = (Get-FileHash -Algorithm SHA256 -LiteralPath $Script).Hash.Substring(0, 12).ToLower()
	$quoi = "$Action $Nom ($empreinte)"
}
elseif ($Action -eq 'commande') {
	if (-not $Commande) { Write-Host 'ARRET : -Commande vide'; exit 1 }
	$texte = $Commande
	if (-not $Nom) { $Nom = 'commande' }
	$quoi = "commande : $Commande"
}
elseif ($Action -eq 'redemarrer') {
	$texte = "sudo -n systemctl reboot`n"
	if (-not $Nom) { $Nom = 'redemarrer' }
}
elseif ($Action -eq 'telechargement') {
	# Redémarrage vers le mode téléchargement (Odin), le seul que le filet
	# refuse d'ordinaire : jamais sans l'accord exprès de x13alx pour ce passage,
	# nommé ici (-Accord) et écrit au journal ; la commande est fixée, aucun
	# texte libre. (2026-12-15, x13alx : « Redémarre le téléphone en mode
	# téléchargement depuis ztOS, par la commande ».)
	if ($Accord -notmatch '^max-\d{8}-\d{4}$') { Write-Host "ARRET : -Accord max-AAAAMMJJ-HHMM attendu (accord exprès de x13alx pour ce passage)"; exit 2 }
	$texte = "sudo -n systemctl reboot --reboot-argument=download`n"
	if (-not $Nom) { $Nom = 'telechargement' }
	$quoi = "telechargement (accord $Accord)"
}
elseif ($Action -eq 'etat') {
	$texte = "cat /proc/sys/kernel/random/boot_id; uname -r; grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release; cut -d' ' -f1 /proc/uptime; systemctl is-system-running; systemctl --failed --no-legend --plain | cut -d' ' -f1`n"
	if (-not $Nom) { $Nom = 'etat' }
}
if ($Sudo) { $quoi += ' [sudo]' }
if ($texte -notmatch "(?m)^\s*echo $Borne\s*$") { $texte = $texte.TrimEnd("`n") + "`necho $Borne`n" }
$refus = Test-Filet $texte
# le seul refus levé, et seulement pour l'action telechargement à texte fixé
if ($Action -eq 'telechargement' -and $texte -eq "sudo -n systemctl reboot --reboot-argument=download`necho $Borne`n") {
	$refus = @($refus | Where-Object { $_ -notmatch 'redemarrage vers le mode de telechargement' })
}
if ($refus.Count -gt 0) {
	foreach ($r in $refus) { Write-Host "REFUS : $r" }
	Write-Journal $quoi ("REFUS du filet : " + ($refus -join ' ; ')) ''
	exit 2
}
if ($Action -eq 'verifier') { Write-Host "FILET OK : $Script"; exit 0 }

# Code PIN de la carte (2026-12-14, accord de x13alx) : un script peut porter la
# balise @ZT_PIN@, remplacée à l'envoi seulement par $env:ZT_PIN (4 à 8
# chiffres). Le code n'est jamais dans le script, ni au journal, ni dans la
# sortie gardée (masqué en ***, comme le mot de passe).
$pin = $env:ZT_PIN
if ($texte.Contains('@ZT_PIN@')) {
	if ($pin -notmatch '^[0-9]{4,8}$') { Stop-Pilote $quoi 'balise @ZT_PIN@ sans ZT_PIN valable (4 a 8 chiffres)' 1 }
	$texte = $texte.Replace('@ZT_PIN@', $pin)
	$quoi += ' [pin]'
}

if (-not $mdp) { Write-Host 'ARRET : ZT_MDP absent'; exit 1 }

function Find-Port {
	$p = Get-CimInstance Win32_PnPEntity | Where-Object { $_.PNPDeviceID -match 'VID_1D6B&PID_0104' -and $_.Name -match '\(COM\d+\)' }
	if (@($p).Count -ne 1) { return '' }
	return [regex]::Match(@($p)[0].Name, 'COM\d+').Value
}

$script:sp = $null
$script:recu = New-Object System.Text.StringBuilder
$script:garde = $false
$script:reste = ''
$script:sortie = ''
function Save-Recu([string]$c) {
	# chaque ligne complète part dans le fichier, précédée de son heure
	$t = $script:reste + ($c -replace "`r", '')
	# bruit du terminal : marques OSC de systemd (3008), mode de collage
	$t = $t -replace "\x1b\][0-9]+;[^\x1b\x07]*(\x1b\\|\x07)", '' -replace "\x1b\[\?2004[hl]", ''
	$t = $t.Replace($mdp, '***')
	if ($pin) { $t = $t.Replace($pin, '***') }
	$lignes = $t -split "`n"
	$script:reste = $lignes[$lignes.Count - 1]
	if ($lignes.Count -gt 1) {
		$h = Get-Date -Format 'HH:mm:ss'
		$bloc = ($lignes[0..($lignes.Count - 2)] | ForEach-Object { "$h $_" }) -join "`n"
		# (une autre fenêtre peut lire le fichier au même instant : quelques essais)
		for ($e = 0; $e -lt 20; $e++) { try { Add-Content -Path $script:sortie -Value $bloc -Encoding utf8 -ErrorAction Stop; break } catch { Start-Sleep -Milliseconds 50 } }
	}
}
function Wait-Motif([string]$motif, [int]$secondes) {
	$fin = (Get-Date).AddSeconds($secondes)
	while ((Get-Date) -lt $fin) {
		try { $c = $script:sp.ReadExisting() } catch { $c = '' }
		if ($c) { [void]$script:recu.Append($c); if ($script:garde) { Save-Recu $c } }
		if ($script:recu.ToString() -match $motif) { return $true }
		Start-Sleep -Milliseconds 200
	}
	return $false
}
function Send-Ligne([string]$l) { $script:sp.Write($l + "`r") }
function Open-Port([string]$port) {
	$script:sp = New-Object System.IO.Ports.SerialPort $port, 115200, 'None', 8, 'One'
	$script:sp.Encoding = [System.Text.Encoding]::UTF8
	$script:sp.NewLine = "`n"; $script:sp.ReadTimeout = 500; $script:sp.DtrEnable = $true
	try { $script:sp.Open(); return $true } catch { return $false }
}
function Close-Port {
	if ($null -eq $script:sp) { return }
	try { $script:sp.DtrEnable = $false; $script:sp.DiscardInBuffer(); $script:sp.DiscardOutBuffer() } catch { }
	try { $script:sp.BaseStream.Close() } catch { }
	try { $script:sp.Close() } catch { }
	$script:sp = $null
}
function Enter-Session([bool]$avecSudo) {
	# rend '' si la session est ouverte (et sudo validé), sinon la raison
	[void]$script:recu.Clear()
	# un port tout juste revenu peut refuser l'écriture : une raison, pas une exception
	try { Send-Ligne '' } catch { return "ecriture refusee par le port" }
	if (-not (Wait-Motif 'login:\s*$|\$\s*$' 15)) { return "pas d'invite" }
	if ($script:recu.ToString() -match 'login:\s*$') {
		[void]$script:recu.Clear()
		Send-Ligne 'metro'
		if (-not (Wait-Motif '(Password|Mot de passe)\s*:\s*$' 15)) { return 'pas de demande de mot de passe' }
		$script:sp.Write($mdp + "`r")
		[void]$script:recu.Clear()
		if (-not (Wait-Motif '\$\s*$' 30)) { return 'connexion refusee' }
	}
	if ($avecSudo) {
		[void]$script:recu.Clear()
		Send-Ligne 'sudo -k; sudo -v'
		if (-not (Wait-Motif '(\[sudo\]|[Pp]assword|[Mm]ot de passe)[^\n]*:\s*$' 15)) { return 'pas de demande de sudo' }
		$script:sp.Write($mdp + "`r")
		[void]$script:recu.Clear()
		$vu = Wait-Motif '\$\s*$|[Ss]orry|incorrect|[Pp]assword[^\n]*:\s*$' 30
		if (-not $vu -or $script:recu.ToString() -match '[Ss]orry|incorrect|[Pp]assword[^\n]*:\s*$') {
			try { $script:sp.Write([string][char]3); Send-Ligne 'exit' } catch { }
			return 'sudo refuse'
		}
	}
	return ''
}
function Send-Script([string]$t, [int]$delai, [bool]$avecSudo, [bool]$fermer) {
	# rend $true si la borne est revenue ; $fermer : la session est fermée ensuite
	[void]$script:recu.Clear()
	Send-Ligne 'set +o emacs +o vi; stty -echo'
	Start-Sleep -Milliseconds 500
	[void]$script:recu.Clear()
	$script:reste = ''
	$script:garde = $true
	Send-Ligne "bash -s <<'ZPILOTEFIN'"
	foreach ($l in ($t -split "`n")) { Send-Ligne $l; Start-Sleep -Milliseconds 15 }
	Send-Ligne 'ZPILOTEFIN'
	$ok = Wait-Motif ("(?m)^" + $Borne + "\r?\n") $delai
	$script:garde = $false
	if ($script:reste) { Save-Recu "`n" }
	try {
		Send-Ligne 'stty echo; set -o emacs'
		if ($fermer) { if ($avecSudo) { Send-Ligne 'sudo -k' }; Send-Ligne 'exit' }
	} catch { }
	return $ok
}

New-Item -ItemType Directory -Force $Dossier | Out-Null
$script:sortie = Join-Path $Dossier ("{0}-{1}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ($Nom -replace '[^A-Za-z0-9_-]', '_'))
$port = Find-Port
if (-not $port) { Stop-Pilote $quoi 'port serie introuvable (telephone eteint, debranche, ou console serie eteinte)' 1 }
if (-not (Open-Port $port)) { Stop-Pilote $quoi "$port ne s'ouvre pas (un autre programme le tient ?)" 1 }
try {
	$besoinSudo = [bool]$Sudo -or ($Action -eq 'redemarrer') -or ($Action -eq 'telechargement')
	$pb = Enter-Session $besoinSudo
	if ($pb) { Stop-Pilote $quoi $pb 1 }

	if ($Action -eq 'seance') {
		# Séance avec les réponses de x13alx (2026-12-15, marche M3 du shell 14) : le
		# script tourne EN ARRIÈRE-PLAN dans cette session (même tty, sudo validé),
		# sa sortie est gardée au fil de l'eau ; chaque nouvelle ligne « ID O » ou
		# « ID N » du fichier -Reponses (côté PC, écrite par le shell 1 sur la
		# réponse de x13alx) est écrite dans /dev/shm/zseance-son.reponse. Format fixé,
		# rien d'autre n'est envoyé.
		if (-not $Reponses) { Stop-Pilote $quoi '-Reponses (fichier du PC) attendu' 1 }
		if (-not (Test-Path -LiteralPath $Reponses)) { New-Item -ItemType File -Force $Reponses | Out-Null }
		$deja = @(Get-Content -LiteralPath $Reponses -ErrorAction SilentlyContinue).Count
		[void]$script:recu.Clear()
		Send-Ligne 'set +o emacs +o vi; stty -echo'
		Start-Sleep -Milliseconds 500
		[void]$script:recu.Clear()
		$script:reste = ''
		$script:garde = $true
		if ($Nom -notmatch '-suite$') {
			Send-Ligne "bash -s <<'ZPILOTEFIN' &"
			foreach ($l in ($texte -split "`n")) { Send-Ligne $l; Start-Sleep -Milliseconds 15 }
			Send-Ligne 'ZPILOTEFIN'
		}
		# (-Nom …-suite : on se raccroche à une séance déjà lancée dans cette
		# session, sans la relancer ; la sortie va dans un nouveau fichier)
		$fin = (Get-Date).AddSeconds($Attente)
		$ok = $false
		while ((Get-Date) -lt $fin) {
			if (Wait-Motif ("(?m)^" + $Borne + "\r?\n") 1) { $ok = $true; break }
			$toutes = @(Get-Content -LiteralPath $Reponses -ErrorAction SilentlyContinue)
			for ($k = $deja; $k -lt $toutes.Count; $k++) {
				$r = $toutes[$k].Trim()
				if ($r -match '^[A-Za-z0-9-]{1,20} [ON]$') {
					Send-Ligne ("echo '" + $r + "' > /dev/shm/zseance-son.reponse")
					Save-Recu ("== reponse envoyee : " + $r + "`n")
				}
				else { Save-Recu ("== reponse refusee (format) : " + $r + "`n") }
			}
			$deja = $toutes.Count
		}
		$script:garde = $false
		if ($script:reste) { Save-Recu "`n" }
		try { Send-Ligne 'wait; stty echo; set -o emacs'; Send-Ligne 'sudo -k'; Send-Ligne 'exit' } catch { }
		if (-not $ok) { Stop-Pilote $quoi "pas de fin en $Attente s" 1 }
		Write-Journal $quoi 'FAIT' $script:sortie
		Write-Host "FAIT : $script:sortie"
		exit 0
	}

	if ($Action -eq 'telechargement') {
		# l'ordre (sudo déjà validé), le port fermé et libéré, puis sa disparition
		Start-Sleep -Milliseconds 500
		Send-Ligne 'sudo -n systemctl reboot --reboot-argument=download'
		Start-Sleep -Seconds 1
		Close-Port
		$parti = $false
		$fin = (Get-Date).AddSeconds(120)
		while ((Get-Date) -lt $fin) { if (-not (Find-Port)) { $parti = $true; break }; Start-Sleep -Seconds 1 }
		if (-not $parti) { Stop-Pilote $quoi 'le port est toujours la 120 s apres l ordre (redemarrage refuse ?)' 1 }
		Write-Journal $quoi 'FAIT : port serie parti, port libere' ''
		Write-Host "FAIT : ordre envoye, port serie parti a $(Get-Date -Format HH:mm:ss), port libere"
		exit 0
	}

	if ($Action -ne 'redemarrer') {
		if (-not (Send-Script $texte $Attente $besoinSudo $true)) { Stop-Pilote $quoi "pas de fin en $Attente s" 1 }
		Write-Journal $quoi 'FAIT' $script:sortie
		Write-Host "FAIT : $script:sortie"
		exit 0
	}

	# --- redémarrage : l'identifiant du démarrage avant, l'ordre (même session,
	# sudo déjà validé), la disparition du port, son retour, une nouvelle
	# session, l'identifiant après ---
	$lire = "cat /proc/sys/kernel/random/boot_id`necho $Borne`n"
	if (-not (Send-Script $lire 30 $true $false)) { Stop-Pilote $quoi 'identifiant du demarrage illisible' 1 }
	$avant = ([regex]::Match($script:recu.ToString(), '[0-9a-f]{8}-[0-9a-f-]{27}')).Value
	$debut = Get-Date
	Start-Sleep -Milliseconds 500
	Send-Ligne 'sudo -n systemctl reboot'
	Start-Sleep -Seconds 1
	Close-Port
	$parti = $false
	$fin = (Get-Date).AddSeconds(180)
	while ((Get-Date) -lt $fin) { if (-not (Find-Port)) { $parti = $true; break }; Start-Sleep -Seconds 1 }
	if (-not $parti) { Stop-Pilote $quoi 'le port est toujours la 180 s apres l ordre de redemarrage' 1 }
	$revenu = ''
	$fin = (Get-Date).AddSeconds($Retour)
	while ((Get-Date) -lt $fin) { $revenu = Find-Port; if ($revenu) { break }; Start-Sleep -Seconds 2 }
	if (-not $revenu) { Stop-Pilote $quoi "le telephone n'est pas revenu en $Retour s (console serie eteinte, ou demarrage rate : a voir sur l'ecran)" 1 }
	# le port est là avant l'invite : essais répétés
	$pb = 'port non rouvert'
	$fin = (Get-Date).AddSeconds(120)
	while ((Get-Date) -lt $fin) {
		Start-Sleep -Seconds 3
		if (Open-Port $revenu) {
			$pb = Enter-Session $false
			if (-not $pb) { break }
			Close-Port
		}
	}
	if ($pb) { Stop-Pilote $quoi "revenu sur $revenu, mais pas de session : $pb" 1 }
	# le système fini de démarrer (au plus 120 s), puis son état
	$etat = "cat /proc/sys/kernel/random/boot_id; uname -r; systemctl is-system-running --wait >/dev/null 2>&1 & w=\$!; ( sleep 120; kill \$w 2>/dev/null ) & wait \$w; cut -d' ' -f1 /proc/uptime; systemctl is-system-running; systemctl --failed --no-legend --plain | cut -d' ' -f1`necho $Borne`n"
	if (-not (Send-Script $etat 180 $false $true)) { Stop-Pilote $quoi 'revenu, mais etat illisible' 1 }
	$apres = ([regex]::Match($script:recu.ToString(), '[0-9a-f]{8}-[0-9a-f-]{27}')).Value
	$duree = [int]((Get-Date) - $debut).TotalSeconds
	if (-not $apres -or $apres -eq $avant) { Stop-Pilote $quoi 'identifiant du demarrage inchange : le telephone n a pas redemarre' 1 }
	Write-Journal $quoi "FAIT : revenu en $duree s, nouveau demarrage" $script:sortie
	Write-Host "FAIT : redemarre, revenu en $duree s : $script:sortie"
	exit 0
}
finally {
	Close-Port
}
