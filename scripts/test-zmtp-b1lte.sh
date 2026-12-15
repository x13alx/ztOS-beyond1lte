#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6 (shell 13)
#
# test-zmtp-b1lte : le VRAI zmtp-b1lte (overlay/usr/local/sbin) sur un faux
# gadget configfs (configs/c.1 avec ncm.usb0 et acm.GS0, comme
# zboot-usb-gadget), un faux contrôleur (/sys/class/udc/X/state), de faux
# systemctl, mount, umount et umtprd qui notent ce qu'on leur demande.
# Règles vérifiées à chaque cas : ncm.usb0 et acm.GS0 toujours là ; rien de
# montré tant que verrouillé ; seuls les dossiers de l'utilisateur ; retour à
# « charge seulement » au débranchement et sur toute erreur.
#   bash scripts/test-zmtp-b1lte.sh   (WSL ou Linux ; une dizaine de secondes)
set -u
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
Z=${ZMTP_ESSAI:-$ICI/devices/samsung-beyond1lte/overlay/usr/local/sbin/zmtp-b1lte}	# ZMTP_ESSAI : un mutant, pour la contre-épreuve
F=$ICI/devices/samsung-beyond1lte/couche.d/63-s13-mtp.sh
[ -f "$Z" ] && [ -f "$F" ] || { echo "absent : $Z ou $F"; exit 2; }
TOP=$(mktemp -d)
trap 'rm -rf "${TOP:?}"' EXIT
ok=0 ko=0
vrai() { local m=$1; shift; if "$@"; then ok=$((ok + 1)); echo "OK   $m"; else ko=$((ko + 1)); echo "KO   $m"; fi; }

bac() {	# bac NOM : un téléphone factice, câble « configured »
	B=$TOP/$1
	G=$B/gadget U=15400000.dwc3
	mkdir -p "$G/configs/c.1" "$G/functions/ncm.usb0" "$G/functions/acm.GS0" "$B/sys/class/udc/$U" "$B/run" "$B/bin" \
		"$B/home/u/Musique" "$B/home/u/Images" "$B/home/u/Documents" "$B/home/u/Téléchargements" "$B/data"
	ln -s "$G/functions/ncm.usb0" "$G/configs/c.1/ncm.usb0"
	ln -s "$G/functions/acm.GS0" "$G/configs/c.1/acm.GS0"
	echo "$U" > "$G/UDC"
	echo configured > "$B/sys/class/udc/$U/state"
	: > "$B/mounts" ; : > "$B/trace"
	touch -d '-2 seconds' "$B/run/verrou-t"	# le démarrage de la surveillance, avant tout
	cat > "$B/bin/systemctl" <<EOF
#!/bin/sh
echo "systemctl \$*" >> "$B/trace"
case "\$1" in
start) [ "\${ZF_START:-0}" = 0 ] || exit 1
       [ "\${ZF_SANSEP:-0}" = 1 ] || { sleep 0.2; : > "$B/ffs/ep1"; } ;;
stop) rm -f "$B/ffs/ep1" ;;
esac
exit 0
EOF
	cat > "$B/bin/mount" <<EOF
#!/bin/sh
echo "mount \$*" >> "$B/trace"
[ "\${ZF_MOUNT:-0}" = 0 ] || exit 32
echo "mtp $B/ffs functionfs rw 0 0" >> "$B/mounts"
EOF
	cat > "$B/bin/umount" <<EOF
#!/bin/sh
echo "umount \$*" >> "$B/trace"
grep -v " $B/ffs functionfs " "$B/mounts" > "$B/mounts.n"; mv "$B/mounts.n" "$B/mounts"
EOF
	cat > "$B/bin/umtprd" <<EOF
#!/bin/sh
echo "umtprd \$*" >> "$B/trace"
EOF
	chmod +x "$B/bin/"*
}
zm() {	# zm ACTION : le vrai script, dans le bac
	env ZM_GADGET="$G" ZM_SYS="$B/sys" ZM_RUN="$B/run" ZM_FFS="$B/ffs" ZM_UMTPRD="$B/bin/umtprd" \
		ZM_SYSTEMCTL="$B/bin/systemctl" ZM_MOUNT="$B/bin/mount" ZM_UMOUNT="$B/bin/umount" ZM_MONTE="$B/mounts" \
		ZM_HOME="$B/home/u" ZM_USER="$(id -un)" ZM_DEFAUT="$B/data/usb-transfert.defaut" ZM_PERIODE=0.1 \
		ZM_ATTENTE=20 ZF_START="${ZF_START:-0}" ZF_SANSEP="${ZF_SANSEP:-0}" ZF_MOUNT="${ZF_MOUNT:-0}" \
		ZM_PREUVE="$B/preuve" ZM_PREUVE_UID="${ZM_PREUVE_UID:-$(id -u)}" \
		ZM_CTL="$B/user/*/ztmetro.ctl" ZM_SANS_SETPRIV="${ZM_SANS_SETPRIV:-1}" \
		ZM_TOURS="${ZM_TOURS:-0}" bash "$Z" "$@" > "$B/sortie" 2>&1
}
code_ok() { touch "$B/preuve"; }	# zrn-passcoded : code accepté (preuve de root)
cable_ok() { [ -L "$G/configs/c.1/ncm.usb0" ] && [ -L "$G/configs/c.1/acm.GS0" ] && [ "$(cat "$G/UDC")" = "$U" ]; }
etat() { cat "$B/run/etat" 2>/dev/null; }
mtp() { [ -L "$G/configs/c.1/ffs.mtp" ]; }
note() { grep -q -- "$1" "$B/trace"; }

echo "== Z1 : au démarrage, câble branché : charge seulement, verrouillé"
bac z1
ZM_TOURS=2 zm surveiller
vrai "Z1 charge seulement, aucune fonction MTP, gadget du câble intact" bash -c '[ "$(cat "'"$B"'/run/etat")" = charge ]'
vrai "Z1 (suite) MTP absent, ncm et acm là" eval '! mtp && cable_ok && [ ! -e "$B/run/verrou" ]'

echo "== Z2 : transfert sans ordinateur au bout du câble"
bac z2; echo "not attached" > "$B/sys/class/udc/$U/state"
zm transfert; c=$?
vrai "Z2 refusé (code $c), état debranche, rien ajouté ni lancé" eval '[ $c != 0 ] && [ "$(etat)" = debranche ] && ! mtp && ! note "systemctl start" && cable_ok'

echo "== Z3 : transfert, téléphone verrouillé (par défaut)"
bac z3
zm transfert; c=$?
vrai "Z3 fonction MTP ajoutée, ncm et acm gardés, même contrôleur" eval '[ $c = 0 ] && mtp && cable_ok'
vrai "Z3 état transfert-verrouille ; umtprd démarré, jamais « unlock »" eval '[ "$(etat)" = transfert-verrouille ] && note "systemctl start zmtp-umtprd.service" && ! note "umtprd -cmd:unlock"'
C=$B/run/umtprd.conf
vrai "Z3 configuration : 4 dossiers de l'utilisateur, tous « rw,locked », rien d'autre" eval '[ "$(grep -c "^storage " "$C")" = 4 ] && [ "$(grep "^storage " "$C" | grep -vc ",locked,uid=")" = 0 ] && ! grep -q "^storage \"/\"" "$C" && [ "$(grep "^storage " "$C" | grep -vc "\"$B/home/u/")" = 0 ]'
vrai "Z3 configuration en 0600, functionfs monté en 0600" eval '[ "$(stat -c %a "$C")" = 600 ] && note "mode=0600"'

echo "== Z4 : déverrouillage (code accepté), puis verrouillage"
code_ok; zm deverrou
vrai "Z4 déverrouillé : « umtprd -cmd:unlock », état transfert" eval 'note "umtprd -cmd:unlock" && [ "$(etat)" = transfert ]'
zm verrou
vrai "Z4 verrouillé : « umtprd -cmd:lock », état transfert-verrouille, MTP gardé" eval 'note "umtprd -cmd:lock" && [ "$(etat)" = transfert-verrouille ] && mtp && cable_ok'

echo "== Z5 : débranchement pendant le transfert (la surveillance)"
bac z5
echo deverrouille > "$B/run/verrou"; code_ok
zm transfert
echo "not attached" > "$B/sys/class/udc/$U/state"
( ZM_TOURS=3 zm surveiller )
vrai "Z5 retour à charge : MTP retiré, umtprd arrêté, functionfs démonté, état debranche, câble intact" eval '! mtp && note "systemctl stop zmtp-umtprd.service" && ! grep -q functionfs "$B/mounts" && [ "$(etat)" = debranche ] && cable_ok'
vrai "Z5 la surveillance remet « verrouillé » à son démarrage" eval '[ ! -e "$B/run/verrou" ]'

echo "== Z6 : un dossier lien qui sort du dossier personnel, un nom XDG avec « .. »"
bac z6
rmdir "$B/home/u/Musique"; ln -s /etc "$B/home/u/Musique"
mkdir -p "$B/home/u/.config"; printf 'XDG_PICTURES_DIR="$HOME/../../etc"\n' > "$B/home/u/.config/user-dirs.dirs"
zm transfert
C=$B/run/umtprd.conf
vrai "Z6 ni /etc ni « .. » : 2 dossiers montrés (Documents, Téléchargements)" eval '[ "$(grep -c "^storage " "$C")" = 2 ] && ! grep -q "/etc" "$C"'

echo "== Z7 : erreurs : chacune remet le gadget du câble seul"
for e in sansep start mount; do
	bac z7-$e
	case $e in sansep) export ZF_SANSEP=1 ;; start) export ZF_START=1 ;; mount) export ZF_MOUNT=1 ;; esac
	zm transfert; c=$?
	unset ZF_SANSEP ZF_START ZF_MOUNT
	vrai "Z7 $e : refus (code $c), MTP absent, état « erreur … », câble intact, umtprd arrêté" eval '[ $c != 0 ] && ! mtp && case "$(etat)" in erreur*) true ;; *) false ;; esac && cable_ok && ! [ -e "$B/ffs/ep1" ]'
done

echo "== Z8 : réglage par défaut « transfert » (Paramètres)"
bac z8; : > "$B/data/usb-transfert.defaut"
echo "not attached" > "$B/sys/class/udc/$U/state"
( ZM_TOURS=3 zm surveiller )
echo configured > "$B/sys/class/udc/$U/state"
( ZM_TOURS=3 zm surveiller )
vrai "Z8 défaut transfert, mais verrouillé (surveillance redémarrée) : charge seulement" eval '! mtp && [ "$(etat)" = charge ]'

echo "== Z10 : M12, « deverrou » sans la preuve de root (toute appli peut le lancer)"
bac z10
zm transfert; zm deverrou
vrai "Z10 sans preuve : jamais « unlock », état transfert-verrouille" eval '! note "umtprd -cmd:unlock" && [ "$(etat)" = transfert-verrouille ]'
code_ok; zm verrou; zm deverrou
vrai "Z10 preuve plus ancienne que le dernier verrou : refusée" eval '! note "umtprd -cmd:unlock" && [ "$(etat)" = transfert-verrouille ]'
code_ok; ZM_PREUVE_UID=0 zm deverrou
vrai "Z10 preuve qui n'est pas à root : refusée" eval '[ "$(id -u)" = 0 ] || { ! note "umtprd -cmd:unlock" && [ "$(etat)" = transfert-verrouille ]; }'
zm deverrou
vrai "Z10 preuve de root récente : « unlock », état transfert" eval 'note "umtprd -cmd:unlock" && [ "$(etat)" = transfert ]'

echo "== Z11 : M2, un nom de dossier piégé (saut de ligne et guillemets)"
bac z11
p=$(printf '%s/home/u/a\nstorage "' "$B"); mkdir -p "$p/\" \"racine\" \"rw"
rmdir "$B/home/u/Musique"; ln -s "$p/\" \"racine\" \"rw" "$B/home/u/Musique"
zm transfert
C=$B/run/umtprd.conf
vrai "Z11 dossier piégé refusé : 3 dossiers, aucune ligne « storage \"/\" », rien hors du dossier personnel" eval '[ "$(grep -c "^storage " "$C")" = 3 ] && ! grep -q "^storage \"/\"" "$C" && [ "$(grep "^storage " "$C" | grep -vc "\"$B/home/u/")" = 0 ] && [ "$(grep -c "racine" "$C")" = 0 ]'

echo "== Z11b : M2b, la même règle sous LC_ALL=C (unité sans locale)"
for L in C C.UTF-8; do
	bac z11b-$L
	LC_ALL=$L zm transfert
	C=$B/run/umtprd.conf
	vrai "Z11b LC_ALL=$L : les 4 dossiers, « Téléchargements » compris" eval '[ "$(grep -c "^storage " "$C")" = 4 ] && grep -q "Téléchargements" "$C"'
done
bac z11c
p=$(printf '%s/home/u/b\nstorage "' "$B"); mkdir -p "$p/\" \"racine\" \"rw"
rmdir "$B/home/u/Images"; ln -s "$p/\" \"racine\" \"rw" "$B/home/u/Images"
LC_ALL=C zm transfert
vrai "Z11b LC_ALL=C : le dossier piégé reste refusé" eval '[ "$(grep -c "^storage " "$B/run/umtprd.conf")" = 3 ] && ! grep -q "racine" "$B/run/umtprd.conf"'

echo "== Z12 : M11, une action tuée a laissé son verrou"
bac z12
mkdir "$B/run/op"; echo 999999 > "$B/run/op/pid"
zm transfert; c=$?
vrai "Z12 verrou d'un mort repris : l'action passe (code $c)" eval '[ $c = 0 ] && mtp && [ ! -d "$B/run/op" ]'
bac z12b
mkdir "$B/run/op"; echo $$ > "$B/run/op/pid"
zm transfert; c=$?
vrai "Z12 verrou d'un vivant gardé : l'action attend puis renonce (code $c)" eval '[ $c != 0 ] && ! mtp'

echo "== Z13 : M10, « transfert par défaut », branché verrouillé, puis code accepté"
bac z13; : > "$B/data/usb-transfert.defaut"
zm charge
code_ok; zm deverrou
vrai "Z13 au déverrouillage, le réglage par défaut s'applique : transfert" eval 'mtp && [ "$(etat)" = transfert ] && cable_ok'

echo "== Z14 : M1b, un chargeur (« powered ») n'est pas un ordinateur"
bac z14; echo powered > "$B/sys/class/udc/$U/state"
zm transfert; c=$?
vrai "Z14 transfert refusé sur un chargeur (code $c)" eval '[ $c != 0 ] && ! mtp && [ "$(etat)" = debranche ]'

echo "== Z15 : ztMETRO prévenu par « usb » sur sa file (0422 du shell 4), jamais par un lien"
bac z15
mkdir -p "$B/user/1000" "$B/user/1001" "$B/cible"
mkfifo "$B/user/1000/ztmetro.ctl"
: > "$B/cible/fichier"; ln -s "$B/cible/fichier" "$B/user/1001/ztmetro.ctl"
( timeout 10 cat "$B/user/1000/ztmetro.ctl" > "$B/recu" ) &
lecteur=$!
sleep 0.3
zm transfert
sleep 0.3; kill "$lecteur" 2>/dev/null; wait "$lecteur" 2>/dev/null
vrai "Z15 « usb » reçu par la file de la session, à chaque état publié" eval 'grep -qx usb "$B/recu"'
vrai "Z15 un ztmetro.ctl qui est un lien : rien écrit au bout" eval '[ ! -s "$B/cible/fichier" ]'
# setpriv --clear-groups demande d'être root (comme zmtp-b1lte sur le téléphone) :
# ce cas n'est joué qu'en root, sinon il est dit sauté
if ! command -v setpriv > /dev/null || [ "$(id -u)" != 0 ]; then
	echo "AV   Z15 setpriv : sauté (banc sans root ; sur le téléphone, zmtp-b1lte est root)"
else
	bac z15b; mkdir -p "$B/user/1000"; mkfifo "$B/user/1000/ztmetro.ctl"
	( timeout 10 cat "$B/user/1000/ztmetro.ctl" > "$B/recu" ) & lecteur=$!
	sleep 0.3; ZM_SANS_SETPRIV=0 zm charge; sleep 0.3; kill "$lecteur" 2>/dev/null; wait "$lecteur" 2>/dev/null
	vrai "Z15 par setpriv sous l'identité du propriétaire du tube : « usb » reçu" eval 'grep -qx usb "$B/recu"'
fi

echo "== Z9 : le fragment de couche (pose, puis contrôle sur une racine factice)"
R=$TOP/racine DEVSRC=$ICI/devices/samsung-beyond1lte
mkdir -p "$R/usr/local/sbin" "$R/etc/systemd/system" "$R/etc/polkit-1/rules.d" "$R/usr/bin"
cp "$Z" "$R/usr/local/sbin/"; cp "$DEVSRC"/overlay/etc/systemd/system/zmtp-* "$R/etc/systemd/system/"
printf '#!/bin/sh\n' > "$R/usr/bin/umtprd"; chmod 755 "$R/usr/bin/umtprd"
dans_R() { :; }; pas_lien() { [ ! -L "$1" ]; }; die() { echo "die: $*"; return 1; }; step() { :; }; unset UMTP_ZTOS
want() { mkdir -p "$R/etc/systemd/system/$1.wants"; ln -sfT "/etc/systemd/system/$2.service" "$R/etc/systemd/system/$1.wants/$2.service"; }
# shellcheck source=/dev/null
. "$F"
pose_s13_mtp
vrai "Z9 pose puis controle_s13_mtp : conforme (service lié dans multi-user.target)" controle_s13_mtp "$R"
rm "$R/etc/systemd/system/multi-user.target.wants/zmtp-b1lte.service"
vrai "Z9 contre-épreuve : sans le lien .wants, le contrôle refuse" eval '! controle_s13_mtp "$R"'

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
