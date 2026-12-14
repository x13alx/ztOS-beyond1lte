#!/bin/bash
# Contrôles de l'installation de ztOS 0.5.2 en gardant les données
# (docs/procedures/installation-052.md). Écrit pour ztOS beyond1lte,
# 2026-12-12. Tourne dans WSL, depuis la racine du dépôt.
#
#   bash scripts/verdict-052.sh sauver-retour    poste : copie l'image du système 0.5.1 (forme B) dans les sauvegardes
#   bash scripts/verdict-052.sh retour           poste : les fichiers du retour à la 0.5.1 (forme B)
#   bash scripts/verdict-052.sh archive          poste : archive Odin du BOOT #103 et copie de l'image 0.5.2
#   bash scripts/verdict-052.sh paire            poste : les fichiers de la 0.5.2, et la paire BOOT/système
#   bash scripts/verdict-052.sh recovery-avant   téléphone en recovery, AVANT le mot de confirmation
#   bash scripts/verdict-052.sh recovery-apres IMAGE
#                                                téléphone en recovery, APRÈS l'écriture du système ;
#                                                IMAGE : l'image écrite (aucune par défaut : arrêt), son
#                                                empreinte lue dans le SHA256SUMS.txt de son dossier
#                                                (2026-12-13, accord de x13alx : plus de chemin en dur)
#   bash scripts/verdict-052.sh recovery-retour  idem, après la réécriture du système 0.5.1 (retour)
#
# Chaque commande écrit UNE ligne : « VERDICT <commande> OK : … » (code 0) ou
# « VERDICT <commande> ARRET : … » (code 1). Le détail va dans
# releves/installation-052/ (ignoré par Git, règle 3).
#
# Les empreintes attendues ont UNE source : le bloc « empreintes-052 » de
# docs/procedures/installation-052.md. Une empreinte « À REMPLIR » arrête la
# commande qui en a besoin.
#
# Téléphone : LECTURE SEULE. recovery-avant et recovery-apres passent par le
# telnet de la recovery (172.16.42.1:23) et n'y lancent que des lectures ; aucun
# verrou n'est changé, rien n'est monté, rien n'est écrit. Les partitions sont
# cherchées par leur PARTNAME et leur taille (règle 12).
# Poste : sauver-retour et archive créent des fichiers NEUFS dans les
# sauvegardes, jamais par-dessus un fichier existant (règle 4).
#
# Variables : ZV_SAUV (dossier des sauvegardes ; défaut
# $SAUVEGARDES/S10-beyond1lte, SAUVEGARDES valant ~/sauvegardes s'il n'est
# pas donné), ZV_CONSTR (clone de la
# construction), ZV_IMG (image du système construite), ZV_HOST (recovery),
# ZV_DOC (la procédure, pour les essais).
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SAUV=${ZV_SAUV:-${SAUVEGARDES:-$HOME/sauvegardes}/S10-beyond1lte}
CONSTR=${ZV_CONSTR:-$HOME/src/wt052-construction}
IMG=${ZV_IMG:-$HOME/src/b1-image-formeb/ztos-beyond1lte-system.img}
HOST=${ZV_HOST:-172.16.42.1}
DOC=${ZV_DOC:-$D/docs/procedures/installation-052.md}
BOOT=$CONSTR/releves/phase2d/b1lte-sysdata.img
USERDATA_OCTETS=119126622208	# PARTNAME=userdata, relevé du 2026-11-22
SYSTEM_OCTETS=5976883200	# PARTNAME=system, relevé du 2026-12-12
OUT=$D/releves/installation-052
CMD=${1:-}
LOG=/dev/null

ok() { echo "VERDICT $CMD OK : $*"; echo "== OK : $*" >> "$LOG"; exit 0; }
arret() { echo "VERDICT $CMD ARRET : $*"; echo "== ARRET : $*" >> "$LOG"; exit 1; }

# attendu NOM : pose A, l'empreinte notée dans le bloc de la procédure ; arrêt si À REMPLIR
# (jamais dans $(...) : arret doit pouvoir sortir du script)
attendu() {
	local l
	l=$(sed -n '/^<!-- empreintes-052 -->$/,/^<!-- fin-empreintes-052 -->$/p' "$DOC" | grep -E "^([0-9a-f]{64}|À REMPLIR) +$1\$")
	[ "$(grep -c . <<<"$l")" = 1 ] || arret "empreinte de $1 absente ou en double dans $DOC"
	case $l in "À REMPLIR"*) arret "empreinte de $1 : À REMPLIR dans la procédure" ;; esac
	A=${l%% *}
}
sha() { sha256sum < "$1" | cut -d' ' -f1; }
membre() { tar -xOf "$1" "$2" 2>/dev/null | sha256sum | cut -d' ' -f1; }
court() { echo "${1:0:8}…${1: -4}"; }
# fichier CHEMIN NOM : le fichier existe et porte l'empreinte NOM de la procédure
fichier() {
	[ -f "$1" ] || arret "absent : $1"
	local a s
	attendu "$2"; a=$A
	s=$(sha "$1")
	echo "$2 : $s ($1)" >> "$LOG"
	[ "$s" = "$a" ] || arret "$2 : $(court "$s") au lieu de $(court "$a") ($1)"
}
# odin ARCHIVE MEMBRES... : l'archive ne contient que ces fichiers, dans cet ordre
odin() {
	local a=$1; shift
	[ "$(tar -tf "$a" 2>/dev/null | tr '\n' ' ')" = "$* " ] || arret "$(basename "$a") contient « $(tar -tf "$a" 2>/dev/null | tr '\n' ' ')», attendu « $* »"
}

# telephone ETIQUETTE COMMANDES : envoie des lectures au telnet de la recovery ;
# pose R (jamais dans $(...), comme attendu)
telephone() {
	local f t brut fin pid i
	f=$OUT/$1-$(date +%Y%m%d-%H%M%S).txt
	# La recovery ne ferme pas le telnet après « exit » : nc attendait ses
	# 10 min (relevé de x13alx, 2026-12-12). nc écrit donc le brut lui-même
	# (sans tampon), on le lit chaque seconde et on l'arrête dès « ==== FIN »
	# reçu ; l'entrée reste ouverte jusque-là (au plus 15 min), puis se ferme.
	# Le brut est dans un dossier temporaire de WSL, pas sur le disque de Windows
	# (lu pendant que nc l'écrit, un tel fichier restait vu vide : essai du
	# 2026-12-13).
	t=$(mktemp -d) || arret "mktemp"
	brut=$t/brut fin=$t/fin
	: > "$brut"
	{ printf '%s\n' "$2"; i=0; while [ ! -e "$fin" ] && [ "$i" -lt 900 ]; do sleep 1; i=$((i + 1)); done; } |
		nc -w 600 "$HOST" 23 > "$brut" 2>/dev/null &
	pid=$!
	i=0
	while [ "$i" -lt 900 ] && kill -0 "$pid" 2>/dev/null; do
		tr -d '\r' < "$brut" | grep -q '^==== FIN' && break
		sleep 1; i=$((i + 1))
	done
	: > "$fin"
	kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
	tr -d '\r' < "$brut" | LC_ALL=C tr -cd '\11\12\40-\176\200-\377' > "$f"
	rm -rf "${t:?}"
	echo "relevé brut : $f" >> "$LOG"
	grep -q '^==== FIN' "$f" || arret "telnet de la recovery muet ou coupé ($HOST:23 ; recovery 1.2 : « shell par USB » allumé sur son accueil ?) ; relevé : $f"
	R=$(sed -n '/^==== DEBUT/,/^==== FIN/p' "$f")
}
# lectures communes aux deux passages en recovery (busybox ash, sans écriture)
LECTURES='echo ==== DEBUT
echo "noyau $(uname -v)"
nu=0; ns=0; pu=; ps=
for u in /sys/class/block/sd*/uevent; do
  grep -qx PARTNAME=userdata "$u" && { nu=$((nu+1)); pu=$(sed -n "s/^DEVNAME=//p" "$u"); }
  grep -qx PARTNAME=system "$u" && { ns=$((ns+1)); ps=$(sed -n "s/^DEVNAME=//p" "$u"); }
done
echo "userdata $nu $pu $(( $(cat /sys/class/block/$pu/size 2>/dev/null || echo 0) * 512 ))"
echo "system $ns $ps $(( $(cat /sys/class/block/$ps/size 2>/dev/null || echo 0) * 512 ))"
n=0; rw=; for f in /sys/class/block/sd*/ro; do n=$((n+1)); [ "$(cat $f)" = 1 ] || rw="$rw ${f%/ro}"; done
echo "ro $n${rw:+ ecrivables:$rw}"
/bin/zdata etat >/dev/null 2>&1; echo "zdata $?"
echo "ioerr $(dmesg | grep -c -i "I/O error")"'

# commun RELEVE : contrôles partagés ; pose NOYAU, PS
commun() {
	local r=$1 l
	NOYAU=$(sed -n 's/^noyau //p' <<<"$r")
	case $NOYAU in "#98 "*|"#102 "*|"#104 "*|"#115 "*) ;; *) arret "noyau de la recovery « ${NOYAU%% SMP*} », attendu #98, #102, #104 ou #115 : est-ce bien notre recovery ?" ;; esac	# #115 : recovery 1.3 (2026-12-14)
	l=$(grep '^userdata ' <<<"$r")
	[ "$(cut -d' ' -f2 <<<"$l")" = 1 ] && [ "$(cut -d' ' -f4 <<<"$l")" = "$USERDATA_OCTETS" ] ||
		arret "partition userdata non conforme (« $l », attendu une seule, $USERDATA_OCTETS octets)"
	l=$(grep '^system ' <<<"$r")
	[ "$(cut -d' ' -f2 <<<"$l")" = 1 ] && [ "$(cut -d' ' -f4 <<<"$l")" = "$SYSTEM_OCTETS" ] ||
		arret "partition system non conforme (« $l », attendu une seule, $SYSTEM_OCTETS octets)"
	PS=$(cut -d' ' -f3 <<<"$l")
	l=$(grep '^ro ' <<<"$r")
	[[ $l =~ ^ro\ [0-9]+$ ]] || arret "verrou : $l"
	[ "$(sed -n 's/^ioerr //p' <<<"$r")" = 0 ] || arret "erreurs d'entrée-sortie au journal du noyau (relevé dans $OUT)"
	[ "$(sed -n 's/^zdata //p' <<<"$r")" = 0 ] ||
		arret "zdata etat ne dit pas « ZDATA valide » (code $(sed -n 's/^zdata //p' <<<"$r")) : les données NE SERAIENT PAS gardées"
}

case $CMD in
sauver-retour|retour|archive|paire|recovery-avant|recovery-apres|recovery-retour) ;;
*) echo "usage : verdict-052.sh sauver-retour | retour | archive | paire | recovery-avant | recovery-apres | recovery-retour" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
LOG=$OUT/$CMD-$(date +%Y%m%d-%H%M%S).log
[ -f "$DOC" ] || arret "procédure absente : $DOC"
RETOUR_SYS=$SAUV/systeme/ztos-0.5.1-formeb-system.img
NEUF_SYS=$SAUV/systeme/ztos-0.5.2-formeb-system.img
INST=$SAUV/odin/ztos-0.5.2-installation.tar
TAR103=$SAUV/odin/ztos-0.5.2-boot-103.tar

case $CMD in
sauver-retour)
	attendu systeme/ztos-0.5.1-formeb-system.img; a=$A
	if [ -e "$RETOUR_SYS" ]; then
		[ "$(sha "$RETOUR_SYS")" = "$a" ] || arret "$RETOUR_SYS existe et n'a pas l'empreinte attendue : rien touché"
		ok "déjà sauvée : $RETOUR_SYS ($(court "$a"))"
	fi
	[ -f "$IMG" ] || arret "image de la forme B absente : $IMG"
	[ "$(sha "$IMG")" = "$a" ] || arret "$IMG n'est plus l'image de la 0.5.1 forme B ($(court "$a")) : déjà remplacée par une construction ?"
	mkdir -p "$SAUV/systeme" || arret "dossier $SAUV/systeme"
	cp --update=none "$IMG" "$RETOUR_SYS.part" && [ "$(sha "$RETOUR_SYS.part")" = "$a" ] &&
		mv --no-clobber "$RETOUR_SYS.part" "$RETOUR_SYS" || arret "copie vers $RETOUR_SYS en échec"
	ok "image 0.5.1 forme B sauvée : $RETOUR_SYS ($(court "$a"))"
	;;
retour)
	fichier "$INST" odin/ztos-0.5.2-installation.tar
	odin "$INST" vbmeta.img recovery.img boot.img
	for m in vbmeta.img:vbmeta-nous.img recovery.img:recovery-98.img boot.img:boot-97.img; do
		s=$(membre "$INST" "${m%%:*}"); attendu "${m#*:}"; a=$A
		[ "$s" = "$a" ] || arret "${m%%:*} de l'archive : $(court "$s") au lieu de $(court "$a")"
	done
	fichier "$RETOUR_SYS" systeme/ztos-0.5.1-formeb-system.img
	ok "retour prêt : $(basename "$INST") (vbmeta, recovery #98, BOOT #97) et $(basename "$RETOUR_SYS")"
	;;
archive)
	attendu boot-103.img; b=$A; attendu systeme/ztos-0.5.2-formeb-system.img; s=$A
	[ -f "$BOOT" ] || arret "BOOT absent : $BOOT"
	[ "$(sha "$BOOT")" = "$b" ] || arret "$BOOT n'a pas l'empreinte notée pour boot-103.img"
	[ -f "$IMG" ] || arret "image absente : $IMG"
	[ "$(sha "$IMG")" = "$s" ] || arret "$IMG n'a pas l'empreinte notée pour l'image 0.5.2"
	[ ! -e "$TAR103" ] || arret "$TAR103 existe déjà : rien touché"
	[ ! -e "$NEUF_SYS" ] || arret "$NEUF_SYS existe déjà : rien touché"
	t=$(mktemp -d) || arret "mktemp"
	cp "$BOOT" "$t/boot.img" &&
		tar --format=ustar --owner=0 --group=0 --numeric-owner --mode=0644 -C "$t" -cf "$TAR103.part" boot.img &&
		[ "$(tar -tf "$TAR103.part")" = boot.img ] && [ "$(membre "$TAR103.part" boot.img)" = "$b" ] &&
		mv --no-clobber "$TAR103.part" "$TAR103" || { rm -rf "${t:?}"; arret "archive $TAR103 en échec"; }
	rm -rf "${t:?}"
	mkdir -p "$SAUV/systeme" && cp --update=none "$IMG" "$NEUF_SYS.part" && [ "$(sha "$NEUF_SYS.part")" = "$s" ] &&
		mv --no-clobber "$NEUF_SYS.part" "$NEUF_SYS" || arret "copie vers $NEUF_SYS en échec"
	(cd "$SAUV/odin" && sha256sum "$(basename "$TAR103")" >> SHA256SUMS.txt) || arret "SHA256SUMS.txt"
	ok "$(basename "$TAR103") $(sha "$TAR103") (à noter dans la procédure) ; $(basename "$NEUF_SYS") copiée"
	;;
paire)
	fichier "$TAR103" odin/ztos-0.5.2-boot-103.tar
	odin "$TAR103" boot.img
	attendu boot-103.img; b=$A
	[ "$(membre "$TAR103" boot.img)" = "$b" ] || arret "boot.img de l'archive n'est pas boot-103.img"
	fichier "$NEUF_SYS" systeme/ztos-0.5.2-formeb-system.img
	t=$(mktemp -d) || arret "mktemp"
	tar -xOf "$TAR103" boot.img > "$t/boot.img"
	(cd "$CONSTR" && bash scripts/controle-installation-b1lte.sh "$NEUF_SYS" "$t/boot.img") >> "$LOG" 2>&1
	c=$?
	rm -rf "${t:?}"
	[ "$c" = 0 ] || arret "controle-installation-b1lte.sh refuse la paire : $(tail -n 1 "$LOG")"
	ok "$(basename "$TAR103") (BOOT $(court "$b")) et $(basename "$NEUF_SYS") vont ensemble : $(grep '^systeme : ' "$LOG" | tail -n 1)"
	;;
recovery-avant)
	telephone recovery-avant "$LECTURES
echo \"etape \$(cat /run/zrecovery.etape 2>/dev/null)\"
echo ==== FIN
exit"; r=$R
	echo "$r" >> "$LOG"
	commun "$r"
	ok "recovery ${NOYAU%% SMP*}, userdata et system conformes ($PS), données de ztOS valides : elles seront gardées ; tout en lecture seule"
	;;
recovery-apres|recovery-retour)
	if [ "$CMD" = recovery-apres ]; then
		# l'image écrite, donnée en argument (jamais de chemin en dur) ;
		# l'empreinte attendue : sa ligne dans le SHA256SUMS.txt de son
		# dossier (les sauvegardes), et le fichier doit la porter
		SYSIMG=${2:-}
		[ -n "$SYSIMG" ] || arret "image du système à donner : verdict-052.sh recovery-apres CHEMIN/ztos-<version>-<commit>-system.img (aucune par défaut)"
		[ -f "$SYSIMG" ] || arret "absent : $SYSIMG"
		NOM=$(basename "$SYSIMG")
		l=$(grep -E "^[0-9a-f]{64} [ *]$NOM\$" "$(dirname "$SYSIMG")/SHA256SUMS.txt" 2>/dev/null | sort -u)
		[ "$(grep -c . <<<"$l")" = 1 ] || arret "$NOM absente du SHA256SUMS.txt de son dossier, ou notée avec deux empreintes"
		a=${l%% *}
		s=$(sha "$SYSIMG")
		echo "$NOM : $s ($SYSIMG)" >> "$LOG"
		[ "$s" = "$a" ] || arret "$NOM : $(court "$s") au lieu de $(court "$a") (SHA256SUMS.txt)"
		V=$(sed -n 's/^ztos-\([0-9][0-9.]*[0-9]\)-.*/\1/p' <<<"$NOM"); V=${V:-$NOM}
	else
		SYSIMG=$RETOUR_SYS NOM=systeme/ztos-0.5.1-formeb-system.img V=0.5.1
		attendu "$NOM"; a=$A
		[ -f "$SYSIMG" ] || arret "absent : $SYSIMG"
	fi
	len=$(stat -c %s "$SYSIMG")
	telephone "$CMD" "$LECTURES
echo \"etape \$(cat /run/zrecovery.etape 2>/dev/null)\"
echo \"fin-reinstall \$(grep -c '^== reinstall termine' /run/zrecovery-travail.log 2>/dev/null)\"
echo \"donnees-touchees \$(grep -c -E 'creer-userdata|effacer-userdata|donnees effacees|creation des donnees' /run/zrecovery-travail.log 2>/dev/null)\"
echo \"mode \$(sed -n 's/^== reinstall //p' /run/zrecovery-travail.log 2>/dev/null | grep -v '^termine' | cut -d' ' -f1 | tail -n 1)\"
echo \"end-complet \$(grep -c 'END complet' /run/zflash.journal 2>/dev/null)\"
[ \"\$ns\" = 1 ] && echo \"sha-system \$(head -c $len /dev/\$ps | sha256sum | cut -d' ' -f1)\"
echo ==== FIN
exit"; r=$R
	echo "$r" >> "$LOG"
	commun "$r"
	[ "$(sed -n 's/^fin-reinstall //p' <<<"$r")" -ge 1 ] 2>/dev/null || arret "la réinstallation n'est pas terminée (pas de « reinstall termine » au journal du travail)"
	[ "$(sed -n 's/^end-complet //p' <<<"$r")" -ge 1 ] 2>/dev/null || arret "zflash n'a pas dit « END complet »"
	# l'interrupteur « garder mes données » de la recovery 1.2 (#104) : allumé
	# (défaut quand les données sont valides) -> « reinstall garder-donnees »,
	# données intactes ; éteint -> « reinstall effacer-donnees », données
	# effacées puis recréées (l'écran l'a annoncé). Le mode est lu au journal
	# du travail, et dit dans le verdict.
	m=$(sed -n 's/^mode //p' <<<"$r")
	case $m in
	garder-donnees)
		[ "$(sed -n 's/^donnees-touchees //p' <<<"$r")" = 0 ] || arret "« garder mes données » allumé, mais le journal du travail montre une création ou un effacement des données"
		[ "$(sed -n 's/^etape //p' <<<"$r")" = donnees-gardees ] || arret "étape « $(sed -n 's/^etape //p' <<<"$r") », attendu donnees-gardees (« garder mes données » allumé)"
		d="données gardées (« garder mes données » allumé)" ;;
	effacer-donnees)
		[ "$(sed -n 's/^etape //p' <<<"$r")" = donnees-creees ] || arret "étape « $(sed -n 's/^etape //p' <<<"$r") », attendu donnees-creees (« garder mes données » éteint)"
		d="DONNÉES EFFACÉES puis recréées (« garder mes données » éteint)" ;;
	*) arret "mode de la réinstallation illisible au journal du travail (« ${m:-rien} »)" ;;
	esac
	s=$(sed -n 's/^sha-system //p' <<<"$r")
	[ "$s" = "$a" ] || arret "les $len premiers octets de system ($PS) : $(court "${s:-rien}") au lieu de $(court "$a")"
	ok "système $V identique à l'image dans $PS ($(court "$a")), $d, END complet, tout en lecture seule"
	;;
esac
