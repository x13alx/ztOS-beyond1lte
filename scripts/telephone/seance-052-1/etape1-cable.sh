#!/bin/bash
# etape1-cable.sh : séance de relevés 052-1, étape 1, câble branché (console
# série). Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-12. Lancé par le collage, après « sudo -v » tapé à la main :
#   sudo -n bash ~/releve-052/etape1-cable.sh
# LECTURE SEULE (règle 1) ; les gardes sont dans commun.sh. Les relevés vont
# dans ~/releve-052/sortie/1*.txt, puis sont affichés pour le journal de PuTTY.
. "$(dirname "$0")/commun.sh"

echo "== étape 1 (câble branché) : lecture seule ; durée attendue : moins d'une minute"
[ "$(cable)" = 1 ] || echo "AVERTISSEMENT : le chargeur ne voit pas d'entrée valide (online = $(cable)) ; le relevé « cable » est fait quand même"

{
	section "1.0 contexte"
	date '+%F %T %Z'
	uname -r
	grep -E '^(VERSION|ZTOS_KERNEL)=' /etc/os-release
	echo "zbatt : online=$(cable) capacity=$(cat /run/zbatt/capacity 2>/dev/null) status=$(cat /run/zbatt/status 2>/dev/null) current_now=$(cat /run/zbatt/current_now 2>/dev/null) voltage_now=$(cat /run/zbatt/voltage_now 2>/dev/null)"
	echo "devmem : ${VRAI_DEVMEM:-ABSENT} ; i2ctransfer : ${VRAI_I2CTRANSFER:-ABSENT} ; zmesure-b1lte : $(command -v zmesure-b1lte || echo ABSENT)"
	echo "tiers : $(cd "$D" && sha256sum tiers/releve-max77705.sh tiers/zbt-b1lte | tr '\n' ' ')"
} 2>&1 | masque > "$S/1.0-contexte.txt"

echo "-- a. MAX77705, câble branché"
releve_max cable "$S/1a-max77705-cable.txt"
echo "-- b. Bluetooth : zbt-b1lte lire"
releve_bt "$S/1b-bt-lire.txt"
echo "-- c. mesures de référence (câble branché : 3 mesures à 10 s)"
{
	section "zmesure-b1lte etat (journal du système, s'il existe)"
	ZM_LOG=/var/log/ztos/mesures zmesure-b1lte etat
	section "3 mesures, journal dans la séance"
	for i in 1 2 3; do ZM_LOG=$S/mesures-cable zmesure-b1lte mesure; [ $i = 3 ] || sleep 10; done
	cat "$S/mesures-cable/mesures.csv"
} 2>&1 | masque > "$S/1c-zmesure-cable.txt"
mesures_systeme "$S/1c-systeme-cable.txt"
echo "-- d. ce démarrage (pour comparer au suivant)"
releve_demarrage "$S/1d-demarrage-avant.txt"
echo "-- e. fonds d'écran : ztos-media-fetch et zcommons-fetch"
{
	for u in ztos-media zcommons-walls; do
		section "$u.service : état"
		systemctl status "$u.service" --no-pager -l 2>&1 | head -25
		section "$u.service : unité"
		systemctl cat "$u.service" 2>&1
		section "$u.service : journal, tous démarrages (200 dernières lignes)"
		jnl -u "$u.service" -o short-monotonic | tail -200
	done
	section "fichiers d'état (/run)"
	for f in /run/ztos-media.status /run/zcommons-walls.status; do echo "$f : $(cat "$f" 2>&1)"; done
	section "chemins visés : montage et droit d'écriture (test -w, rien n'est écrit)"
	for p in /usr/local/share /usr/local/share/backgrounds /usr/local/share/backgrounds/ztos /usr/local/share/sounds/ztos /var/tmp /usr/local/lib/omonullos/wallpapers; do
		if [ -e "$p" ]; then w=non; [ -w "$p" ] && w=oui
			echo "$p : $(findmnt -no SOURCE,FSTYPE,OPTIONS -T "$p" | cut -c1-80) ; écrivable : $w"
		else echo "$p : absent"; fi
	done
	df -Pk /usr/local/share /var/tmp 2>&1
	section "marques et contenu"
	ls -la --time-style=full-iso /usr/local/share/backgrounds/ztos/.ztos-media /usr/local/share/backgrounds/ztos/.commons 2>&1
	cat /usr/local/share/backgrounds/ztos/.ztos-media 2>&1
	for d in /usr/local/share/backgrounds /usr/local/share/backgrounds/* /usr/local/share/sounds/ztos; do
		[ -d "$d" ] && echo "$d : $(find "$d" -type f | wc -l) fichiers, $(du -sk "$d" | cut -f1) Kio"
	done
	ls -la /usr/local/lib/omonullos/wallpapers 2>&1
	python3 -c 'import PIL; print("Pillow", PIL.__version__)' 2>&1
	grep -E '^media' /etc/ztos-build 2>&1
	section "règles polkit qui les nomment"
	grep -lE 'ztos-media|zcommons' /etc/polkit-1/rules.d/* /usr/share/polkit-1/rules.d/* 2>&1
	section "côté ztMETRO ($UTIL)"
	ls -la --time-style=full-iso "$MAISON/.config/ztmetro" 2>&1
	grep -rihE 'wallpaper|fond|background' "$MAISON/.config/ztmetro" 2>/dev/null | cut -c1-200 | head -20
	echo "vignettes : $(find "$MAISON/.cache/ztmetro/wallpaper-thumbs" -type f 2>/dev/null | wc -l) fichiers"
	find "$MAISON" -xdev -newer /etc/ztos-build -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) \
		-not -path '*/wallpaper-thumbs/*' -not -path '*/releve-052/*' 2>/dev/null | head -20
	section "journal de ce démarrage : lignes qui les nomment"
	jnl -b -o short-monotonic | grep -iE 'commons|ztos-media|wallpaper|backgrounds' | tail -60
} 2>&1 | masque > "$S/1e-fonds.txt"

rends
echo
echo "================ SORTIE DE L'ÉTAPE 1 ================"
for f in "$S"/1*.txt; do echo; echo "################ ${f##*/}"; cat "$f"; done
echo
echo "================ FIN DE L'ÉTAPE 1 ($(date '+%T')) ================"
echo "Suite : débrancher le câble, puis sur le téléphone : sudo bash ~/releve-052/sans-cable.sh"
