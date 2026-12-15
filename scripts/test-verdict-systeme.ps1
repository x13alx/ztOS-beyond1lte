# Essai à vide de scripts\verdict-052-systeme.ps1, SANS téléphone et sans port
# série : ses deux modes d'essai (-Attendu, -Rejoue). Écrit pour ztOS
# beyond1lte, 2026-12-14 (0.6, shell 2 : les deux défauts du 2026-12-13).
# Dans PowerShell, depuis la racine du dépôt :
#
#   powershell -ExecutionPolicy Bypass -File scripts\test-verdict-systeme.ps1
#
# Rien n'est écrit hors d'un dossier temporaire, effacé à la fin.
$ErrorActionPreference = 'Stop'
$racine = Split-Path -Parent $PSScriptRoot
$ps1 = Join-Path $PSScriptRoot 'verdict-052-systeme.ps1'
$t = Join-Path ([System.IO.Path]::GetTempPath()) ("zverdict-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $t | Out-Null
$ok = 0; $ko = 0
function Test-Cas([string]$nom, [bool]$vrai, [string]$vu = '') {
	if ($vrai) { $script:ok++; Write-Host "OK  $nom" } else { $script:ko++; Write-Host "KO  $nom  (vu : $vu)" }
}
# lance le script dans un autre PowerShell : rend @(code, sortie)
function Invoke-Verdict([string[]]$arguments) {
	$s = & powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 @arguments 2>&1 | Out-String
	return @($LASTEXITCODE, $s.Trim())
}
try {
	# --- défaut 1 : VERSION_ID attendu = ZTOS_VERSION plus « -ZTOS_STAGE » ---
	$vf = @{}
	foreach ($l in (Get-Content -Encoding utf8 (Join-Path $racine 'VERSION'))) {
		if ($l -match '^(ZTOS_[A-Z]+)=(.*)$') { $vf[$Matches[1]] = $Matches[2] }
	}
	$vid = $vf['ZTOS_VERSION'] + $(if ($vf['ZTOS_STAGE']) { '-' + $vf['ZTOS_STAGE'] } else { '' })
	$r = Invoke-Verdict @('-Attendu')
	Test-Cas "-Attendu : VERSION_ID de VERSION avec son étape ($vid), BOOT $($vf['ZTOS_BOOT'])" ($r[0] -eq 0 -and $r[1] -eq "attendu : VERSION_ID=$vid BOOT=$($vf['ZTOS_BOOT']) image=$($vf['ZTOS_BOOT'])") $r[1]
	if ($vf['ZTOS_STAGE']) {
		Test-Cas "-Attendu : l'étape n'est pas perdue (« -$($vf['ZTOS_STAGE']) »)" ($r[1] -match ("VERSION_ID=" + [regex]::Escape($vf['ZTOS_VERSION']) + "-" + $vf['ZTOS_STAGE'] + " ")) $r[1]
	}
	$r = Invoke-Verdict @('-Attendu', '-Version', '0.5.1-alpha', '-Boot', '97', '-BootImage', '94')
	Test-Cas "-Attendu : valeurs données à la main gardées (0.5.1-alpha, 97, 94)" ($r[0] -eq 0 -and $r[1] -eq 'attendu : VERSION_ID=0.5.1-alpha BOOT=97 image=94') $r[1]
	$r = Invoke-Verdict @('-Attendu', '-Version', '0.5.1-alpha')
	Test-Cas "-Attendu : -Version seule, le BOOT vient de VERSION" ($r[0] -eq 0 -and $r[1] -eq "attendu : VERSION_ID=0.5.1-alpha BOOT=$($vf['ZTOS_BOOT']) image=$($vf['ZTOS_BOOT'])") $r[1]

	# --- défaut 2 : le verdict derrière les invites de suite de bash ---
	# (verdicts d'essai sans accent : la sortie du PowerShell lancé passe par
	# la page de codes de la console, qui n'est pas la même partout)
	$bon = 'VERDICT systeme OK : ztOS 0.5.3.3-alpha, noyau #114 (7.3.7-ztos0.5.3-beyond1lte), / erofs ro (sda25 = system), 0 unite en echec'
	# forme vue dans les deux relevés bruts du 2026-12-13 : invite, invites de
	# suite, puis la séquence OSC 3008 que bash envoie avant chaque commande
	# (identifiants remplacés par des faux), et le verdict collé derrière
	$e = [string][char]27
	$osc = $e + ']3008;start=00000000-0000-0000-0000-000000000000;type=command;machineid=0;user=u;hostname=h;bootid=0;pid=1;cwd=/home/u' + $e + '\'
	$cas = @(
		@{ nom = 'verdict seul sur sa ligne'; texte = "[u@h ~]`$ `r`n$bon`r`n[u@h ~]`$ "; code = 0; attendu = $bon },
		@{ nom = 'invite, 89 invites « > », OSC 3008, verdict (relevé du 2026-12-13, 10 h 14)'; texte = "$e[?2004l[u@h ~]`$ " + ('> ' * 89) + $osc + "$bon`r`n" + $e + ']3008;end=0;exit=success' + $e + "\[u@h ~]`$ "; code = 0; attendu = $bon },
		@{ nom = 'OSC 3008 seule devant le verdict (relevé du 2026-12-13, 0 h 05)'; texte = "$osc$bon`r`n"; code = 0; attendu = $bon },
		@{ nom = 'invite puis OSC, sans invites de suite (PS2 vidé)'; texte = "[u@h ~]`$ $osc$bon`r`n"; code = 0; attendu = $bon },
		@{ nom = 'ligne vide puis verdict (script du téléphone corrigé)'; texte = "[u@h ~]`$ $osc`r`n$bon`r`n"; code = 0; attendu = $bon },
		@{ nom = 'OSC finie par BEL, couleurs CSI autour du verdict'; texte = $e + ']0;titre' + [char]7 + "$e[0m$bon`r`n"; code = 0; attendu = $bon },
		@{ nom = 'verdict pas encore fini (pas de retour à la ligne) : pas rendu'; texte = "[u@h ~]`$ $osc" + 'VERDICT systeme OK : ztOS 0.5'; code = 1; attendu = 'VERDICT systeme ARRET : pas de verdict dans' },
		@{ nom = 'verdict derrière 89 invites « > », sans OSC'; texte = "[u@h ~]`$ " + ('> ' * 89) + "$bon`r`n[u@h ~]`$ "; code = 0; attendu = $bon },
		@{ nom = 'verdict derrière des invites sans espace'; texte = ('>' * 5) + "$bon`n"; code = 0; attendu = $bon },
		@{ nom = 'verdict ARRET derrière les invites : code 1'; texte = ('> ' * 3) + "VERDICT systeme ARRET : / est en ext4, attendu erofs`r`n"; code = 1; attendu = 'VERDICT systeme ARRET : / est en ext4, attendu erofs' },
		@{ nom = 'écho du script (mot au milieu d''une ligne) : pas pris pour un verdict'; texte = "ok() { echo `"VERDICT systeme OK : `$*`"; exit 0; }`r`n> arret() { echo `"VERDICT systeme ARRET : `$*`"; exit 1; }`r`n"; code = 1; attendu = 'VERDICT systeme ARRET : pas de verdict dans' },
		@{ nom = 'écho du script, puis le vrai verdict : le vrai est rendu'; texte = "> ok() { echo `"VERDICT systeme OK : `$*`"; exit 0; }`r`n> > $bon`r`n"; code = 0; attendu = $bon },
		@{ nom = 'écho des commentaires du script (« VERDICT systeme OK : … ») : pas pris'; texte = "# Une seule ligne utile : « VERDICT systeme OK : … » ou « VERDICT systeme`r`n# ARRET : … », code 0 ou 1.`r`n"; code = 1; attendu = 'VERDICT systeme ARRET : pas de verdict dans' },
		@{ nom = 'relevé sans verdict : ARRET, code 1'; texte = "metro@ztos:~`$ `r`n> > > "; code = 1; attendu = 'VERDICT systeme ARRET : pas de verdict dans' }
	)
	$i = 0
	foreach ($c in $cas) {
		$i++
		$f = Join-Path $t "brut-$i.txt"
		[System.IO.File]::WriteAllText($f, $c.texte, (New-Object System.Text.UTF8Encoding $false))
		$r = Invoke-Verdict @('-Rejoue', $f)
		Test-Cas ("-Rejoue : " + $c.nom) ($r[0] -eq $c.code -and $r[1].StartsWith($c.attendu)) ("code $($r[0]), « $($r[1]) »")
	}

	# --- le texte du script : invite vidée avant l'envoi, un seul motif ---
	$src = Get-Content -Raw -Encoding utf8 $ps1
	$a = $src.IndexOf("Send-Ligne 'set +o emacs +o vi; stty -echo; PS2='")
	$b = $src.IndexOf('Send-Ligne "bash -s $Version $Boot $BootImage <<')
	Test-Cas "PS2 vidé avant l'envoi du script" ($a -gt 0 -and $b -gt $a) "$a, $b"
	Test-Cas "aucun mode d'essai n'ouvre le port ni n'écrit de relevé (sorties avant New-Item et SerialPort)" ($src.IndexOf('if ($Rejoue)') -lt $src.IndexOf('New-Item -ItemType Directory') -and $src.IndexOf('if ($Attendu)') -lt $src.IndexOf('New-Item -ItemType Directory') -and $src.IndexOf('if ($Attendu)') -lt $src.IndexOf('System.IO.Ports.SerialPort'))
}
finally {
	Remove-Item -Recurse -Force -LiteralPath $t -Confirm:$false
}
Write-Host "== test-verdict-systeme : $ok OK, $ko KO"
if ($ko -eq 0) { exit 0 } else { exit 1 }
