#!/bin/bash
# Essai à vide des contrôles de l'installation de la 0.5.2
# (docs/procedures/installation-052.md, section 7). WSL, sans téléphone, sans
# root, quelques secondes. Écrit pour ztOS beyond1lte, 2026-12-12.
#
#   bash scripts/test-verdict-052.sh
#
# Tout se passe dans un dossier temporaire : fausses sauvegardes, faux clone de
# construction, fausse procédure, fausse racine du téléphone. Les vraies
# sauvegardes et la vraie procédure ne sont jamais ouvertes en écriture.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
V=$D/scripts/verdict-052.sh
S=$D/scripts/telephone/verdict-052-systeme.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
bon() { OK=$((OK + 1)); }
mauvais() { KO=$((KO + 1)); echo "KO : $*"; }
# attend CODE MOTIF CMD... : code de sortie, une seule ligne, qui contient MOTIF
attend() {
	local c=$1 m=$2 o r; shift 2
	o=$("$@" 2>&1); r=$?
	if [ "$r" = "$c" ] && [ "$(grep -c . <<<"$o")" = 1 ] && grep -q -- "$m" <<<"$o"; then bon
	else mauvais "$* -> code $r, « $o » (attendu $c, « $m »)"; fi
}
sha() { sha256sum < "$1" | cut -d' ' -f1; }

# --- le poste ------------------------------------------------------------
SV=$T/sauv C=$T/constr IMG=$T/wsl/system.img DOC=$T/doc.md
mkdir -p "$SV/odin" "$C/releves/phase2d" "$C/scripts" "$T/wsl" "$T/odin-src"
head -c 3000 /dev/urandom > "$IMG"			# l'image 0.5.1 dans WSL
for f in vbmeta recovery boot; do head -c 500 /dev/urandom > "$T/odin-src/$f.img"; done
tar --format=ustar -C "$T/odin-src" -cf "$SV/odin/ztos-0.5.2-installation.tar" vbmeta.img recovery.img boot.img
: > "$SV/odin/SHA256SUMS.txt"
doc() {	# doc LIGNES... : la fausse procédure, bloc d'empreintes
	{ echo "texte"; echo "<!-- empreintes-052 -->"; echo '```text'; printf '%s\n' "$@"; echo '```'; echo "<!-- fin-empreintes-052 -->"; } > "$DOC"
}
BASE=("$(sha "$SV/odin/ztos-0.5.2-installation.tar")  odin/ztos-0.5.2-installation.tar"
	"$(sha "$T/odin-src/vbmeta.img")  vbmeta-nous.img"
	"$(sha "$T/odin-src/recovery.img")  recovery-98.img"
	"$(sha "$T/odin-src/boot.img")  boot-97.img"
	"$(sha "$IMG")  systeme/ztos-0.5.1-formeb-system.img")
doc "${BASE[@]}" "À REMPLIR  boot-103.img" "À REMPLIR  systeme/ztos-0.5.2-formeb-system.img" "À REMPLIR  odin/ztos-0.5.2-boot-103.tar"
export ZV_SAUV=$SV ZV_CONSTR=$C ZV_IMG=$IMG ZV_DOC=$DOC ZV_HOST=127.0.0.1
cd "$T" || exit 1

attend 2 usage bash "$V" rien
attend 1 "retour ARRET : absent : .*ztos-0.5.1-formeb-system.img" bash "$V" retour
attend 0 "sauver-retour OK : image 0.5.1 forme B sauvée" bash "$V" sauver-retour
[ "$(sha "$SV/systeme/ztos-0.5.1-formeb-system.img")" = "$(sha "$IMG")" ] && bon || mauvais "copie de sauver-retour"
attend 0 "sauver-retour OK : déjà sauvée" bash "$V" sauver-retour
attend 0 "retour OK : retour prêt" bash "$V" retour
attend 1 "archive ARRET : empreinte de boot-103.img : À REMPLIR" bash "$V" archive
attend 1 "paire ARRET : absent : .*ztos-0.5.2-boot-103.tar" bash "$V" paire

# une construction remplace l'image de WSL : sauver-retour refuse ensuite
cp "$IMG" "$T/img051"; head -c 4000 /dev/urandom > "$IMG"
mv "$SV/systeme/ztos-0.5.1-formeb-system.img" "$T/sauve"
attend 1 "sauver-retour ARRET : .*n'est plus l'image de la 0.5.1" bash "$V" sauver-retour
mv "$T/sauve" "$SV/systeme/ztos-0.5.1-formeb-system.img"
# une copie sauvée altérée : refus, rien touché
cp "$SV/systeme/ztos-0.5.1-formeb-system.img" "$T/garde"; printf x >> "$SV/systeme/ztos-0.5.1-formeb-system.img"
attend 1 "sauver-retour ARRET : .*existe et n'a pas l'empreinte" bash "$V" sauver-retour
attend 1 "retour ARRET : systeme/ztos-0.5.1-formeb-system.img : " bash "$V" retour
cp "$T/garde" "$SV/systeme/ztos-0.5.1-formeb-system.img"
# un fichier de trop dans l'archive du retour
cp "$SV/odin/ztos-0.5.2-installation.tar" "$T/inst"
tar --format=ustar -C "$T/odin-src" -rf "$SV/odin/ztos-0.5.2-installation.tar" boot.img
BASE[0]="$(sha "$SV/odin/ztos-0.5.2-installation.tar")  odin/ztos-0.5.2-installation.tar"
doc "${BASE[@]}" "À REMPLIR  boot-103.img"
attend 1 "retour ARRET : ztos-0.5.2-installation.tar contient" bash "$V" retour
cp "$T/inst" "$SV/odin/ztos-0.5.2-installation.tar"
BASE[0]="$(sha "$SV/odin/ztos-0.5.2-installation.tar")  odin/ztos-0.5.2-installation.tar"
# doublon dans le bloc
doc "${BASE[@]}" "${BASE[1]}"
attend 1 "retour ARRET : empreinte de vbmeta-nous.img absente ou en double" bash "$V" retour

# la 0.5.2 construite : archive, puis paire (faux controle-installation)
head -c 700 /dev/urandom > "$C/releves/phase2d/b1lte-sysdata.img"
cat > "$C/scripts/controle-installation-b1lte.sh" <<'EOF'
[ -f "$1" ] && [ -f "$2" ] || exit 1
[ "${FAUX_CONTROLE:-ok}" = ok ] || { echo "controle-installation : faux refus" >&2; exit 1; }
echo "systeme : ztOS 0.5.2 alpha, noyau 7.3.7-ztos0.5.2-beyond1lte #103"
echo CONTROLE_INSTALLATION_OK
EOF
B=("$(sha "$C/releves/phase2d/b1lte-sysdata.img")  boot-103.img" "$(sha "$IMG")  systeme/ztos-0.5.2-formeb-system.img")
doc "${BASE[@]}" "${B[@]}" "À REMPLIR  odin/ztos-0.5.2-boot-103.tar"
attend 0 "archive OK : ztos-0.5.2-boot-103.tar [0-9a-f]\{64\}" bash "$V" archive
[ "$(tar -tf "$SV/odin/ztos-0.5.2-boot-103.tar")" = boot.img ] && bon || mauvais "archive : contenu"
grep -q ' ztos-0.5.2-boot-103.tar$' "$SV/odin/SHA256SUMS.txt" && bon || mauvais "archive : SHA256SUMS.txt"
attend 1 "archive ARRET : .*existe déjà : rien touché" bash "$V" archive
attend 1 "paire ARRET : empreinte de odin/ztos-0.5.2-boot-103.tar : À REMPLIR" bash "$V" paire
doc "${BASE[@]}" "${B[@]}" "$(sha "$SV/odin/ztos-0.5.2-boot-103.tar")  odin/ztos-0.5.2-boot-103.tar"
attend 0 "paire OK : .*vont ensemble : systeme : ztOS 0.5.2 alpha" bash "$V" paire
attend 1 "paire ARRET : controle-installation-b1lte.sh refuse la paire" env FAUX_CONTROLE=non bash "$V" paire
# l'image 0.5.2 sauvée altérée
printf x >> "$SV/systeme/ztos-0.5.2-formeb-system.img"
attend 1 "paire ARRET : systeme/ztos-0.5.2-formeb-system.img : " bash "$V" paire
# telnet injoignable : arrêt net, une ligne (le port 23 de 127.0.0.1 est fermé)
attend 1 "recovery-avant ARRET : telnet de la recovery muet" timeout 20 bash "$V" recovery-avant
# la recovery ne ferme pas le telnet après « ==== FIN » (relevé de x13alx du
# 2026-12-12) : le relevé doit finir dès « ==== FIN » reçu, pas après 10 min ;
# la recovery #104 est reconnue (053-defauts)
mkdir -p "$T/faux-nc"
cat > "$T/faux-nc/nc" <<'EOF'
#!/bin/sh
echo $$ > "$(dirname "$0")/pid"
printf '/ # echo ==== FIN\r\n==== DEBUT\r\nnoyau #104 SMP PREEMPT Sat Dec 12\r\n==== FIN\r\n/ # '
exec sleep 300
EOF
chmod 755 "$T/faux-nc/nc"
d=$(date +%s); o=$(PATH="$T/faux-nc:$PATH" timeout 60 bash "$V" recovery-avant 2>&1); c=$?; d=$(( $(date +%s) - d ))
[ "$c" != 124 ] && [ "$d" -le 10 ] && bon || mauvais "telnet resté ouvert après ==== FIN : $d s, code $c"
grep -q 'muet' <<<"$o" && mauvais "relevé complet pris pour muet : $o" || bon
grep -q 'attendu #98' <<<"$o" && mauvais "recovery #104 refusée : $o" || bon
kill -0 "$(cat "$T/faux-nc/pid")" 2>/dev/null && mauvais "faux nc resté en marche" || bon
# la recovery 1.3 (#115, 2026-12-14) est reconnue ; un autre numéro (#116) non
for n in 115 116; do
	sed "s/noyau #104 /noyau #$n /" "$T/faux-nc/nc" > "$T/faux-nc/nc.$n" && chmod 755 "$T/faux-nc/nc.$n"
	mkdir -p "$T/faux-nc-$n" && cp "$T/faux-nc/nc.$n" "$T/faux-nc-$n/nc"
	o=$(PATH="$T/faux-nc-$n:$PATH" timeout 60 bash "$V" recovery-avant 2>&1)
	if [ "$n" = 115 ]; then
		grep -q 'attendu #98' <<<"$o" && mauvais "recovery #115 (1.3) refusée : $o" || bon
	else
		grep -qF 'noyau de la recovery « #116 », attendu #98, #102, #104 ou #115' <<<"$o" && bon || mauvais "recovery #116 acceptée : $o"
	fi
	kill "$(cat "$T/faux-nc-$n/pid")" 2>/dev/null || true
done
# recovery-apres et l'interrupteur « garder mes données » de la recovery 1.2 :
# allumé -> données gardées ; éteint -> données effacées puis recréées, dit
# dans le verdict ; mode illisible -> arrêt (053-defauts)
mkdir -p "$T/faux-nc2"
cat > "$T/faux-nc2/nc" <<'EOF'
#!/bin/sh
sed 's/$/\r/' "$(dirname "$0")/reponse"
exec sleep 300
EOF
chmod 755 "$T/faux-nc2/nc"
apres() {	# apres MODE ETAPE TOUCHEES : la réponse d'une recovery après réinstallation
	printf '%s\n' '==== DEBUT' 'noyau #104 SMP PREEMPT' 'userdata 1 sda31 119126622208' 'system 1 sda25 5976883200' \
		'ro 37' 'zdata 0' 'ioerr 0' "etape $2" 'fin-reinstall 1' "donnees-touchees $3" "mode $1" 'end-complet 1' \
		"sha-system $(sha "$IMG")" '==== FIN' > "$T/faux-nc2/reponse"
}
# l'image en argument (2026-12-13) : empreinte du SHA256SUMS.txt de son dossier
N9=$SV/systeme/ztos-0.5.2.9-abc1234-system.img
cp "$IMG" "$N9"; echo "$(sha "$N9")  ztos-0.5.2.9-abc1234-system.img" >> "$SV/systeme/SHA256SUMS.txt"
apres garder-donnees donnees-gardees 0
attend 1 "recovery-apres ARRET : image du système à donner : .*aucune par défaut" env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres
attend 1 "recovery-apres ARRET : absent : " env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$SV/systeme/nulle-part.img"
cp "$IMG" "$SV/systeme/ztos-0.5.2.8-def5678-system.img"
attend 1 "recovery-apres ARRET : ztos-0.5.2.8-def5678-system.img absente du SHA256SUMS.txt" env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$SV/systeme/ztos-0.5.2.8-def5678-system.img"
echo "$(printf '%064d' 0)  ztos-0.5.2.8-def5678-system.img" >> "$SV/systeme/SHA256SUMS.txt"
attend 1 "recovery-apres ARRET : ztos-0.5.2.8-def5678-system.img : .* au lieu de " env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$SV/systeme/ztos-0.5.2.8-def5678-system.img"
attend 0 "recovery-apres OK : système 0.5.2.9 identique à l'image .*données gardées (« garder mes données » allumé)" env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$N9"
apres effacer-donnees donnees-creees 2
attend 0 "recovery-apres OK : .*DONNÉES EFFACÉES puis recréées (« garder mes données » éteint)" env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$N9"
apres garder-donnees donnees-creees 1
attend 1 "recovery-apres ARRET : « garder mes données » allumé, mais le journal" env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$N9"
apres '' donnees-gardees 0
attend 1 "recovery-apres ARRET : mode de la réinstallation illisible" env PATH="$T/faux-nc2:$PATH" timeout 30 bash "$V" recovery-apres "$N9"
# verdict-052-systeme.ps1 : l'édition de ligne de bash coupée AVANT l'envoi du
# script (sinon les tabulations lancent la complétion et figent la session :
# défaut vu par x13alx le 2026-12-12), fin dès la ligne VERDICT (053-defauts)
P1=$D/scripts/verdict-052-systeme.ps1
a=$(grep -n "Send-Ligne 'set +o emacs +o vi; stty -echo; PS2='" "$P1" | cut -d: -f1)
b=$(grep -n 'Send-Ligne "bash -s \$Version \$Boot \$BootImage <<' "$P1" | cut -d: -f1)
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && bon || mauvais "ps1 : édition de ligne pas coupée avant le script"
grep -q "Send-Ligne 'exit'" "$P1" && grep -q 'BaseStream.Close()' "$P1" && ! grep -q "Start-Sleep -Milliseconds 500\$" <(sed -n '/Send-Ligne .exit./,$p' "$P1") && bon || mauvais "ps1 : fin de session"
# 0.6 : le verdict est la seule ligne affichée, il arrivait derrière les invites
# de suite de bash (« > ») et une séquence OSC : invite vidée avant l'envoi
# (ci-dessus, PS2=), séquences retirées et invites acceptées par le .ps1 (joué
# pour de vrai par scripts/test-verdict-systeme.ps1, côté Windows), et une
# ligne vide avant le verdict dans le script du téléphone
grep -qF "(?:> ?)*(VERDICT systeme (?:OK|ARRET)[^\n]*)\n'" "$P1" && grep -qF '$v = Get-Verdict $recu.ToString()' "$P1" && grep -qF "'\][^\x07\x1B]*(?:\x07|'" "$P1" && ! grep -q "'(?m)^VERDICT systeme" "$P1" && bon || mauvais "ps1 : motif du verdict (invite, invites de suite, séquences d'échappement)"
# 0.6 : VERSION_ID attendu = ZTOS_VERSION plus « -ZTOS_STAGE », comme version.sh
grep -qF "\$vf['ZTOS_VERSION'] + \$(if (\$vf['ZTOS_STAGE']) { '-' + \$vf['ZTOS_STAGE'] } else { '' })" "$P1" && bon || mauvais "ps1 : VERSION_ID attendu sans l'étape"

# --- le téléphone : verdict-052-systeme.sh dans une fausse racine ----------
R=$T/r
mkdir -p "$R/etc" "$R/usr/lib/modules/7.3.7-ztos0.5.2-beyond1lte" "$R/run/ztos/donnees"
for b in sda sda25 sda31 sdb; do mkdir -p "$R/sys/class/block/$b"; echo 1 > "$R/sys/class/block/$b/ro"; done
echo PARTNAME=system > "$R/sys/class/block/sda25/uevent"
echo PARTNAME=userdata > "$R/sys/class/block/sda31/uevent"
: > "$R/run/ztos/donnees/.ztos-initialise"; touch -d '2 days ago' "$R/run/ztos/donnees/.ztos-initialise"
osr() { printf 'NAME="ztOS"\nVERSION="%s alpha"\nVERSION_ID="%s"\nZTOS_KERNEL="%s"\n' "$1" "$1" "$2" > "$R/etc/os-release"; }
osr 0.5.2 "7.3.7-ztos0.5.2-beyond1lte #103"
cat > "$T/findmnt" <<'EOF'
#!/bin/bash
case "$*" in
*" /") echo "${F_RACINE:-erofs ro,relatime /dev/sda25}" ;;
*" /var") echo "${F_VAR:-/dev/sda31[/var]}" ;;
esac
EOF
cat > "$T/systemctl" <<'EOF'
#!/bin/bash
case "$1" in
is-system-running) echo "${S_ETAT:-running}" ;;
--failed) [ -z "${S_ECHEC:-}" ] || echo "$S_ECHEC loaded failed failed X" ;;
esac
EOF
chmod +x "$T/findmnt" "$T/systemctl"
tel() { env ZV_R="$R" ZV_FINDMNT="$T/findmnt" ZV_SYSTEMCTL="$T/systemctl" ZV_UNAME_R="${UR:-7.3.7-ztos0.5.2-beyond1lte}" \
	ZV_UNAME_V="${UV:-#103 SMP PREEMPT Sat Dec 12 2026}" ZV_UPTIME=600 ZV_ATTENTE=0 bash "$S" "$@"; }
attend 0 "VERDICT systeme OK : ztOS 0.5.2, noyau #103 .*données gardées (sda31, .* 4 disques et partitions en ro=1, 0 unité" tel 0.5.2 103
attend 1 "systeme ARRET : usage" tel 0.5.2
attend 1 "ARRET : os-release dit VERSION_ID « 0.5.2 », attendu 0.5.1" tel 0.5.1 103
# 0.6 : os-release porte l'étape (« 0.5.2-alpha ») ; l'attendu doit la porter aussi
osr 0.5.2-alpha "7.3.7-ztos0.5.2-beyond1lte #103"
attend 0 "VERDICT systeme OK : ztOS 0.5.2-alpha, noyau #103 " tel 0.5.2-alpha 103
attend 1 "ARRET : os-release dit VERSION_ID « 0.5.2-alpha », attendu 0.5.2 : l'étape manque dans la valeur attendue (donner « 0.5.2-alpha »)" tel 0.5.2 103
attend 1 "ARRET : os-release dit VERSION_ID « 0.5.2-alpha », attendu 0.5.20$" tel 0.5.20 103
osr 0.5.2 "7.3.7-ztos0.5.2-beyond1lte #103"
UV="#97 SMP" attend 1 "ARRET : noyau en marche « #97 », attendu #103" tel 0.5.2 103
osr 0.5.2 "7.3.7-ztos0.5.2-beyond1lte #102"
attend 1 "ARRET : ZTOS_KERNEL « 7.3.7-ztos0.5.2-beyond1lte #102 »" tel 0.5.2 103
osr 0.5.2 "7.3.7-ztos0.5.2-beyond1lte #103"
UR=7.3.7-ztos0.5.1-beyond1lte attend 1 "ARRET : ZTOS_KERNEL" tel 0.5.2 103
F_RACINE="ext4 rw,relatime /dev/sda25" attend 1 "ARRET : / est en « ext4 », attendu erofs" tel 0.5.2 103
F_RACINE="erofs rw /dev/sda25" attend 1 "ARRET : / n'est pas en lecture seule" tel 0.5.2 103
F_RACINE="erofs ro /dev/sda31" attend 1 "ARRET : / vient de sda31" tel 0.5.2 103
F_VAR="/dev/sda25[/var]" attend 1 "ARRET : /var vient de « sda25 »" tel 0.5.2 103
touch "$R/run/ztos/donnees/.ztos-initialise"
attend 1 "ARRET : données initialisées PENDANT ce démarrage" tel 0.5.2 103
rm "$R/run/ztos/donnees/.ztos-initialise"
attend 1 "ARRET : pas de témoin .ztos-initialise" tel 0.5.2 103
: > "$R/run/ztos/donnees/.ztos-initialise"; touch -d '2 days ago' "$R/run/ztos/donnees/.ztos-initialise"
echo 0 > "$R/sys/class/block/sda31/ro"
attend 1 "ARRET : écrivables : sda31" tel 0.5.2 103
echo 1 > "$R/sys/class/block/sda31/ro"
S_ECHEC=zboot-guards.service attend 1 "ARRET : unités en échec : zboot-guards.service" tel 0.5.2 103
S_ETAT=starting attend 1 "ARRET : démarrage pas fini après 0 s" tel 0.5.2 103
S_ETAT=degraded attend 1 "ARRET : état du système « degraded »" tel 0.5.2 103
# le retour à la 0.5.1 forme B : image qui dit #94, noyau #97
mkdir -p "$R/usr/lib/modules/7.3.7-ztos0.5.1-beyond1lte"
osr 0.5.1 "7.3.7-ztos0.5.1-beyond1lte #94"
UR=7.3.7-ztos0.5.1-beyond1lte UV="#97 SMP" attend 0 "VERDICT systeme OK : ztOS 0.5.1, noyau #97" tel 0.5.1 97 94
UR=7.3.7-ztos0.5.1-beyond1lte UV="#97 SMP" attend 1 "ARRET : ZTOS_KERNEL « 7.3.7-ztos0.5.1-beyond1lte #94 »" tel 0.5.1 97
# l'écho du script par le terminal ne peut pas passer pour le verdict : aucune
# ligne du script ne commence par « VERDICT systeme » (le PC ne prend que celles-là)
grep -q '^[[:space:]]*VERDICT systeme' "$S" && mauvais "une ligne du script commence par « VERDICT systeme »" || bon

echo "$OK OK, $KO KO"
[ "$KO" = 0 ] && echo VERDICT_052_TEST_OK
[ "$KO" = 0 ]
