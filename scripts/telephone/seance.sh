#!/bin/sh
# seance.sh : le fichier de séance du BOOT d'essai unique de la 0.5.1
# (docs/seances/boot-unique-051.md), à la place de zboot.veille=essai et
# zboot.chg=afc. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-06.
#
#   sh seance.sh prendre NOM   NOM : afc repos rtc capteurs camera bt micro
#   sh seance.sh rendre NOM    plus rien d'actif
#   sh seance.sh etat
#
# UN DÉMARRAGE = UNE SÉANCE : la première prise est seule permise jusqu'au
# redémarrage (sans Odin), même rendue. C'est ce qui garde séparés la veille
# et les 9 V, la veille et le hub, le C2 réel et le reste.
# /run/ztos-seance (effacé au redémarrage) :
#   prise    « NOM boot_id » : reste jusqu'au redémarrage
#   active   « NOM boot_id » : lu par zchg (afc) et zveille-b1lte (veille)
# Refus (code 1, rien d'écrit) : « veille », toujours (décision de x13alx du
# 2026-12-07 : validée sur #78, jamais sur ce BOOT) ; pas zboot.essai=051 ; une autre séance déjà
# prise ; un module d'essai d'une autre séance chargé ; bt.on posé (sauf bt) ;
# suspend.target non masquée.
# Aucune écriture matérielle.
set -u
R=${SEANCE_RACINE:-}	# essais sur le PC seulement
D=$R/run/ztos-seance
SUDO=sudo
[ -z "$R" ] || SUDO=
non() { echo "seance : REFUS : $*" >&2; exit 1; }
id=$(cat "$R/proc/sys/kernel/random/boot_id") && [ -n "$id" ] || non "boot_id illisible"
prise=$(cat "$D/prise" 2>/dev/null)
active=$(cat "$D/active" 2>/dev/null)
NOM=${2:-}
case ${1:-} in
etat) echo "prise : ${prise:-aucune}"; echo "active : ${active:-aucune}"; exit 0 ;;
prendre | rendre) ;;
*) echo "usage : sh seance.sh prendre NOM | rendre NOM | etat" >&2; exit 2 ;;
esac
# modules d'essai permis à cette séance (noms de /proc/modules)
case $NOM in
veille | afc | micro) OK= ;;
repos) OK=zrepos_b1lte ;;
rtc) OK=zrtc_b1lte ;;
capteurs) OK="bcm4775_shub s2mpb02_flash_b1lte" ;;
camera) OK="cam_avant_b1lte s2mpb02_flash_b1lte" ;;
bt) OK=hci_uart ;;
*) non "séance « $NOM » inconnue" ;;
esac
if [ "$1" = rendre ]; then
	[ -z "$active" ] || [ "$active" = "$NOM $id" ] || non "la séance active est « $active »"
	$SUDO rm -f "$D/active" || non "$D/active non retiré"
	echo "seance : $NOM rendue ; une autre séance : après un redémarrage"
	exit 0
fi
[ "$NOM" != veille ] || non "pas de veille sur le BOOT d'essai unique : elle est déjà validée sur #78 (décision de x13alx, 2026-12-07)"
case " $(cat "$R/proc/cmdline") " in *" zboot.essai=051 "*) ;; *) non "ce n'est pas le BOOT d'essai unique (zboot.essai=051 absent)" ;; esac
[ -z "$prise" ] || [ "$prise" = "$NOM $id" ] || non "« ${prise%% *} » déjà prise à ce démarrage : redémarrer d'abord"
for m in zrepos_b1lte zrtc_b1lte bcm4775_shub s2mpb02_flash_b1lte cam_avant_b1lte hci_uart; do
	case " $OK " in *" $m "*) continue ;; esac
	grep -q "^$m " "$R/proc/modules" && non "module $m chargé : redémarrer d'abord"
done
[ "$NOM" = bt ] || [ ! -e "$R/etc/ztos/bt.on" ] || non "/etc/ztos/bt.on posé (bt.sh retour d'abord)"
# masquée = lien vers /dev/null (seul état sûr : sinon la veille est possible)
[ "$(readlink "$R/etc/systemd/system/suspend.target")" = /dev/null ] ||
	non "suspend.target n'est pas masquée (defaire.sh d'abord)"
$SUDO mkdir -p "$D" && printf '%s %s\n' "$NOM" "$id" | $SUDO tee "$D/prise" > /dev/null &&
	printf '%s %s\n' "$NOM" "$id" | $SUDO tee "$D/active" > /dev/null || non "$D non écrit"
[ "$(cat "$D/prise")" = "$NOM $id" ] && [ "$(cat "$D/active")" = "$NOM $id" ] || non "relecture différente"
echo "seance : $NOM prise pour ce démarrage"
