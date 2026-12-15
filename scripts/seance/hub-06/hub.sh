#!/bin/bash
# hub.sh : la séance du hub de capteurs pour zshub (ztOS 0.6, ligne 9 ;
# docs/etudes/capteurs-06.md, 6), à la place de la partie hub de
# seance/capteurs.sh (pilote de B0, retiré). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12.
#
# Tourne sur le téléphone (bash, utilisateur avec sudo), depuis le dossier
# téléchargé par la voie W (w-hub.sh au PC ; empreintes vérifiées avant).
#
#   bash hub.sh pose IP_PC   DONNÉES (accord de x13alx) : le correctif, pris au PC
#                            (extrait du boot.img d'origine HWC1), vérifié
#                            (taille, empreinte épinglée), posé UNE FOIS dans
#                            /var/lib/ztos/firmware/brcm/ ; déjà là et juste :
#                            rien ; déjà là et différent : ARRET
#   bash hub.sh sim          LECTURE SEULE, BOOT HUB=1 : le nœud usi
#                            « disabled » et non créé, zshub chargé en sim, son
#                            journal (W1 à W7 avec leurs valeurs, « nothing
#                            written »), la copie du correctif dans /run
#   bash hub.sh on           ÉCRITURE (accord de x13alx à ce moment ; W1 à W10) :
#                            zshub retiré (inerte en sim) puis rechargé en
#                            mode=on : l'USI16 créé, le hub allumé ; ses trois
#                            capteurs lus trois fois (proximité : compte, seuil,
#                            décision du hub), la matrice de montage, la
#                            boussole si elle vient ; au clavier (HUB_AXES=1,
#                            par défaut si l'entrée est un terminal), le sens
#                            des axes, téléphone tenu de quatre façons ; puis
#                            « rendre »
#   bash hub.sh rendre       zshub retiré (le hub éteint, l'USI16 remis à
#                            zéro par exynos-usi) ; le nœud n'existe plus
#
# Le témoin /var/lib/ztos/hub.on n'est JAMAIS posé ici : c'est une décision
# de x13alx à part. Chaque lancement ajoute une partie à ~/hub.txt, terminée par
# « FIN MODE ». Une ligne « ARRET » arrête la séance : on note, x13alx décide.
# Jamais : devmem, i2c*, gpioget, gpioset, /sys/class/gpio, veille. Aucun
# identifiant dans la sortie (règle 3).
set -u
R=${HUB_RACINE:-}			# racine du système (vide sur le téléphone ; essais)
SORTIE=${HUB_SORTIE:-$HOME}
ATTENTE=${HUB_ATTENTE:-20}		# s, pour les appareils IIO en mode on
if [ -t 0 ]; then AXES=${HUB_AXES:-1}; else AXES=${HUB_AXES:-0}; fi
MATRICE='-1, 0, 0; 0, -1, 0; 0, 0, 1'	# celle de l'arbre : celle de B0 (61-s10e-sensors.rules l.3, e4852ec), la seule mesurée sur ce hub
SEUIL_G=3000				# 0,73 g à 4096 par g : l'axe tenu vers le ciel
SUDO=${HUB_SUDO-sudo}
OUT=$SORTIE/hub.txt
NOMFW=brcm/bcm4775-shub.patch
SUMS_HUB=${HUB_SUMS:-1ee83ff2209f8e545119aa3bb63953b633a3ccd8b164a370c4259d651caf2fe5}	# boot.img HWC1, décalage 41 933 984
TAILLE_HUB=${HUB_TAILLE:-909779}	# HUB_SUMS, HUB_TAILLE : essais seulement
POSE=$R/var/lib/ztos/firmware/$NOMFW
COPIE=$R/run/ztos/firmware/$NOMFW
DT=$R/proc/device-tree/soc@0/usi@109700c0
USI=$R/sys/bus/platform/devices/109700c0.usi
MODP=$R/sys/module/zshub/parameters/mode

narret=0
arret() { echo "ARRET $*"; narret=$((narret + 1)); }
ok() { echo "OK $*"; }
note() { echo "NOTE $*"; }
titre() { echo; echo "== $*"; }
sha() { sha256sum < "$1" | cut -d' ' -f1; }
journal() {	# les lignes du noyau de ce démarrage qui parlent de zshub
	{ dmesg 2>/dev/null || $SUDO dmesg 2>/dev/null; } | grep -E 'zshub' || true
}
dt_status() { tr -d '\0' < "$DT/status" 2>/dev/null; }
iio() {	# iio NOM : le dossier de l'appareil IIO de ce nom
	local d
	for d in "$R"/sys/bus/iio/devices/iio:device*; do
		[ "$(cat "$d/name" 2>/dev/null)" = "$1" ] && { echo "$d"; return 0; }
	done
	return 1
}

pose() {
	local ip=$1 t
	titre "pose du correctif dans les données"
	t=$(mktemp) || { arret "mktemp"; return; }
	if ! curl -fsS --max-time 60 -o "$t" "http://$ip:8765/hub-correctif/bcm4775-shub.patch"; then
		arret "téléchargement du correctif (voie W, $ip:8765)"; rm -f "$t"; return
	fi
	if [ "$(stat -c %s "$t")" != "$TAILLE_HUB" ] || [ "$(sha "$t")" != "$SUMS_HUB" ]; then
		arret "correctif reçu : taille ou empreinte autre que celles épinglées"; rm -f "$t"; return
	fi
	ok "correctif reçu : $TAILLE_HUB octets, empreinte épinglée"
	if [ -e "$POSE" ]; then
		if [ -f "$POSE" ] && [ ! -L "$POSE" ] && [ "$(sha "$POSE")" = "$SUMS_HUB" ]; then
			ok "déjà posé, identique : rien d'écrit"
		else
			arret "$POSE existe et diffère : rien d'écrit, x13alx décide"
		fi
		rm -f "$t"; return
	fi
	$SUDO install -d -m 755 "${POSE%/*}" &&
		$SUDO install -m 644 "$t" "$POSE.new" &&
		[ "$(sha "$POSE.new")" = "$SUMS_HUB" ] &&
		$SUDO mv -f "$POSE.new" "$POSE" ||
		{ $SUDO rm -f "$POSE.new"; arret "pose dans ${POSE%/*}"; rm -f "$t"; return; }
	rm -f "$t"
	ok "posé : $POSE (relu, empreinte épinglée) ; copié dans /run au prochain démarrage par zshub-b1lte"
}

sim() {
	local j
	titre "zshub en simulation (lecture seule)"
	[ -d "$DT" ] || { arret "pas de nœud usi@109700c0 : ce BOOT n'est pas HUB=1"; return; }
	[ "$(dt_status)" = disabled ] && ok "nœud usi@109700c0 : disabled" || arret "nœud usi@109700c0 : « $(dt_status) » au lieu de disabled"
	[ ! -e "$USI" ] && ok "USI16 non créé (rien écrit au démarrage)" || arret "USI16 créé : W1 et W2 écrits"
	[ ! -e "$R/var/lib/ztos/hub.on" ] && ok "pas de hub.on" || arret "hub.on posé"
	case $(cat "$MODP" 2>/dev/null) in
	sim) ok "zshub chargé, mode=sim" ;;
	'') arret "zshub non chargé (zshub-b1lte : journalctl -u zshub-b1lte)" ;;
	*) arret "zshub en mode $(cat "$MODP")" ;;
	esac
	[ -f "$COPIE" ] && [ "$(sha "$COPIE")" = "$SUMS_HUB" ] && ok "correctif dans /run : empreinte épinglée" ||
		arret "correctif absent de /run ou faux"
	j=$(journal)
	echo "$j" | sed 's/^/    /'
	for m in 'W1 exynos-usi would set SW_CONF 0x10821048 to mode 2' 'W2 exynos-usi would clear bit 0 (RESET) of USI_CON 0x109700c4' \
		'W3 spi-s3c64xx would reset and set up spi' 'would set gpg0-2: function 0x1, pull 1, drive 3' \
		'would set gpa1-7: function 0xf, pull 1, drive 3' 'nothing written; mode=on needs' 'mode=sim done (0)'; do
		grep -qF -- "$m" <<<"$j" && ok "journal : $m" || arret "journal sans « $m »"
	done
}

lire() {	# les trois capteurs, trois fois
	local i d
	for i in 1 2 3; do
		d=$(iio zshub-light) && note "lumière $i : $(cat "$d/in_illuminance_input" 2>&1)"
		d=$(iio zshub-accel) && note "accéléromètre $i : $(cat "$d/in_accel_x_raw" "$d/in_accel_y_raw" "$d/in_accel_z_raw" 2>&1 | paste -sd' ')"
		d=$(iio zshub-prox) && note "proximité $i : compte $(cat "$d/in_proximity_raw" 2>&1), seuil $(cat "$d/in_proximity_nearlevel" 2>&1), hub $(cat "$d/in_proximity1_near_raw" 2>&1)"
		d=$(iio zshub-compass) && note "boussole $i : $(cat "$d/in_rot_from_north_magnetic_tilt_comp_raw" 2>&1) millidegrés"
		sleep 1
	done
}

# le sens des axes (avant la matrice : ceux du hub, d'Android) ; chaque
# position est validée par Entrée, puis lue
axes() {
	local d pos ax sg v x y z
	d=$(iio zshub-accel) || { arret "axes : pas d'accéléromètre"; return; }
	[ "$(cat "$d/in_mount_matrix" 2>/dev/null)" = "$MATRICE" ] && ok "matrice de montage : $MATRICE" ||
		arret "matrice de montage : « $(cat "$d/in_mount_matrix" 2>&1) » au lieu de « $MATRICE »"
	for pos in "z + à plat sur la table, écran vers le ciel" "y + debout, en portrait, haut vers le ciel" 		"x + couché sur le côté gauche (bord droit vers le ciel)" "x - couché sur le côté droit (bord gauche vers le ciel)"; do
		ax=${pos%% *}; pos=${pos#* }; sg=${pos%% *}; pos=${pos#* }
		echo "  >> téléphone $pos, puis Entrée"
		read -r _ || { arret "axes : pas de réponse au clavier"; return; }
		sleep 1
		x=$(cat "$d/in_accel_x_raw" 2>/dev/null); y=$(cat "$d/in_accel_y_raw" 2>/dev/null); z=$(cat "$d/in_accel_z_raw" 2>/dev/null)
		case $ax in x) v=$x ;; y) v=$y ;; z) v=$z ;; esac
		note "axes, $pos : $x $y $z"
		if [ -n "$v" ] && { { [ "$sg" = + ] && [ "$v" -gt "$SEUIL_G" ]; } || { [ "$sg" = - ] && [ "$v" -lt "-$SEUIL_G" ]; }; }; then
			ok "axes : $ax$sg comme Android"
		else
			arret "axes : $ax attendu $sg (> $SEUIL_G en valeur), lu « $v » : la matrice de l'arbre est à revoir"
		fi
	done
}

rendre() {
	titre "rendre : zshub retiré"
	if [ -d "$R/sys/module/zshub" ]; then
		$SUDO rmmod zshub && ok "zshub retiré" || arret "rmmod zshub"
	else
		ok "zshub déjà absent"
	fi
	[ ! -e "$USI" ] && ok "USI16 défait" || arret "USI16 toujours là"
}

on() {
	local n=0
	titre "zshub en réel (ÉCRITURE, accord de x13alx : W1 à W10)"
	[ "$(dt_status)" = disabled ] || { arret "nœud usi@109700c0 pas disabled"; return; }
	[ "$(cat "$MODP" 2>/dev/null)" = sim ] || { arret "zshub pas en sim : lancer d'abord « hub.sh sim »"; return; }
	[ -f "$COPIE" ] && [ "$(sha "$COPIE")" = "$SUMS_HUB" ] || { arret "correctif absent de /run ou faux"; return; }
	$SUDO rmmod zshub || { arret "rmmod zshub (sim)"; return; }
	$SUDO modprobe zshub mode=on || { arret "modprobe zshub mode=on"; rendre; return; }
	ok "zshub chargé en mode=on"
	[ -e "$USI" ] && ok "USI16 créé par le changement de l'arbre" || arret "USI16 non créé"
	while [ "$n" -lt "$ATTENTE" ] && ! iio zshub-light >/dev/null; do sleep 1; n=$((n + 1)); done
	if iio zshub-light >/dev/null && iio zshub-accel >/dev/null && iio zshub-prox >/dev/null; then
		ok "trois appareils IIO après $n s"
		sleep 3			# la boussole vient une fois le hub en marche
		iio zshub-compass >/dev/null && ok "boussole ajoutée" || note "pas de boussole (pas de magnétomètre annoncé ?)"
		lire
		if [ "$AXES" = 1 ]; then axes; else note "axes non contrôlés (HUB_AXES=1 au clavier)"; fi
	else
		arret "appareils IIO absents après $ATTENTE s"
	fi
	journal | sed 's/^/    /'
	rendre
}

mode=${1:-}
case $mode:$# in
pose:2) ;;
sim:1 | on:1 | rendre:1) ;;
*) echo "usage : hub.sh pose IP_PC | sim | on | rendre" >&2; exit 2 ;;
esac
{
	echo; echo "######## hub.sh $mode ($(date '+%F %T'))"
	case $mode in
	pose) pose "$2" ;;
	sim) sim ;;
	on) on ;;
	rendre) rendre ;;
	esac
	echo "FIN $mode ($narret arrêt(s))"
} 2>&1 | tee -a "$OUT"
