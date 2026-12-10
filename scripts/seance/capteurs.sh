#!/bin/bash
# capteurs.sh : partie capteurs de la séance matérielle unique de la 0.5
# (décision de x13alx du 2026-12-06 ; docs/seances/seance-capteurs-05.md, section M).
#
# Tourne sur le téléphone (bash, utilisateur avec sudo), depuis /tmp/capteurs,
# où la voie W l'a téléchargé avec lectures-h2a.sh et lectures-k1.sh (les blocs
# h2a-lecture de procedure-capteurs.md et k1-lecture de procedure-camera.md,
# extraits tels quels au PC) ; empreintes vérifiées avant le lancement.
#
#   bash capteurs.sh avant           BOOT normal 0.5 : lectures seulement
#   bash capteurs.sh essai IP_PC     BOOT d'essai matériel : lectures, modules
#                                    téléchargés puis chargés en dry=1 seulement
#   bash capteurs.sh hub             ÉCRITURE (accord de x13alx à ce moment) :
#                                    chemin des micrologiciels vers /tmp, puis
#                                    sonde à vide du hub (dry=1)
#   bash capteurs.sh k3 [1|10]       ÉCRITURE (accord de x13alx) : torche au
#                                    niveau 1 (3 s) ou 10 (1 s), puis relecture
#   bash capteurs.sh lampe           ÉCRITURE (accord de x13alx) : pilote du flash
#                                    en vrai, tuile lampe de ztMETRO (60 s)
#
# Chaque lancement ajoute une partie à ~/capteurs.txt, terminée par
# « FIN MODE » (le mode avant repart d'un fichier neuf). Une ligne « ARRET »
# arrête la séance : on note, x13alx décide. Relevés bruts : ~/seance-capteurs/.
#
# Jamais : devmem à trois arguments, i2cget, i2cset, i2cdetect, gpioget,
# gpioset, /sys/class/gpio, écriture dans /sys/kernel/debug, veille. Aucune
# adresse MAC, aucun IMEI ni numéro de série dans la sortie (règle 3) : la
# ligne de commande du noyau n'est pas recopiée, seulement ses zboot.*.
set -u

R=${CAPTEURS_RACINE:-}			# racine du système (vide sur le téléphone ; tests)
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TMPC=${CAPTEURS_TMP:-/tmp}
SORTIE=${CAPTEURS_SORTIE:-$HOME}
PAUSE=${CAPTEURS_PAUSE:-60}		# entre avant-1 et avant-2, et pour les compteurs
DUREE_LAMPE=${CAPTEURS_LAMPE:-60}
OUT=$SORTIE/capteurs.txt
REL=$SORTIE/seance-capteurs
C=$TMPC/capteurs			# dossier téléchargé (scripts, modules, SHA256SUMS)
FW=$TMPC/capteurs-hub			# chemin des micrologiciels pour B3
PATCH=$FW/brcm/bcm4775-shub.patch	# brcm/ : SHUB_FW_NAME du pilote
SUMS_HUB=1ee83ff2209f8e545119aa3bb63953b633a3ccd8b164a370c4259d651caf2fe5	# capteurs-hub.md 4
TAILLE_HUB=909779
MODS_HUB="industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko"
MOD_FLASH=s2mpb02-flash-b1lte.ko
LED=$R/sys/class/leds/white:torch
FWP=$R/sys/module/firmware_class/parameters/path
# registres que le BOOT d'essai matériel pose au démarrage (F2 : bus du
# S2MPB02 ; B2 : SPI17 ; gpc0-4/5 : CAM=1 du BOOT unique) ; tout autre écart avec avant-1 arrête
POSES="gpp6.con gpp6.pud gpp6.drv gph0.con gph0.pud gph0.drv gpc0.con gpc0.pud gpc0.drv"
# SW_CONF posé par swconf.sh avec le « oui » de x13alx (zseance, reprise de fin de phase E)
[ "${CAPTEURS_SWCONF:-}" != 1 ] || POSES="$POSES sysreg_peric1.usi16_sw_conf sysreg_peric1.usi10_sw_conf"

narret=0
arret() { echo "ARRET $*"; narret=$((narret + 1)); }
ok() { echo "OK $*"; }
note() { echo "NOTE $*"; }
titre() { echo; echo "== $*"; }

usage() {
	echo "usage : bash capteurs.sh avant | essai IP_PC | hub | k3 [1|10] | lampe" >&2
	exit 2
}

# val NOM FICHIER : valeur (3e colonne) de la ligne NOM d'une sortie de lecture
val() { awk -v n="$1" '$1 == n { print $3; exit }' "$2"; }
# varies A B : noms dont la valeur diffère entre deux sorties de lecture
varies() {
	awk 'NR == FNR { if ($2 ~ /^0x/) a[$1] = $3; next }
		$2 ~ /^0x/ && ($1 in a) && a[$1] != $3 { print $1 }' "$1" "$2"
}
# irq_pinctrl : somme des compteurs des lignes pinctrl de /proc/interrupts,
# puis leur nombre
irq_pinctrl() {
	awk '/pinctrl/ { n++; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) s += $i }
		END { print s + 0, n + 0 }' "$R/proc/interrupts"
}
lie() { [ -e "$R/sys/bus/platform/drivers/$1/$2" ]; }
dt() { [ -d "$R/proc/device-tree/soc@0/$1" ]; }
boot_essai() {
	lie samsung-pinctrl 10430000.pinctrl && lie samsung-pinctrl 10830000.pinctrl &&
		dt spi@10970000 && dt i2c@10920000
}
# seance NOM : BOOT d'essai unique (zboot.essai=051) : prend la séance de ce
# démarrage ; ailleurs, rien
seance() {
	grep -qw 'zboot\.essai=051' "$R/proc/cmdline" || return 0
	sh "${ZSEANCE:-/usr/local/sbin/zseance-b1lte}" prendre "$1"
}
boot_normal() {
	! lie samsung-pinctrl 10430000.pinctrl && ! lie samsung-pinctrl 10830000.pinctrl &&
		! dt spi@10970000 && ! dt i2c@10920000
}
charge() { grep -q "^$1 " "$R/proc/modules" 2>/dev/null; }
nlignes() { sudo dmesg | wc -l; }
# depuis N : lignes du journal du noyau après les N premières
depuis() { sudo dmesg | tail -n +$(($1 + 1)); }

entete() {
	echo "== capteurs.sh $1 ($(date '+%F %T'))"
	echo "noyau : $(uname -r) $(uname -v)"
	grep '^VERSION=' "$R/etc/os-release" 2>/dev/null
	echo "zboot : $(tr ' ' '\n' < "$R/proc/cmdline" | grep '^zboot\.' | paste -sd' ')"
}

batterie() {
	local f c=
	for f in "$R/sys/class/power_supply/max170xx_battery/capacity" "$R/sys/class/power_supply/battery/capacity"; do
		[ -r "$f" ] && { c=$(cat "$f"); break; }
	done
	if [ -z "$c" ]; then note "batterie : niveau illisible"
	elif [ "$c" -lt 40 ] || [ "$c" -gt 80 ]; then arret "batterie à $c % (séance entre 40 et 80 %)"
	else ok "batterie à $c %"; fi
	f=$R/sys/class/power_supply/max77705-charger/online
	[ -r "$f" ] && echo "chargeur : online=$(cat "$f")"
}

# Depuis la 0.5, la sortie du son ne s'arrête plus au repos : après le moindre
# son (un appui dans le Terminal en déclenche un), elle joue du silence, et
# WirePlumber ne la ferme qu'au bout de 30 s (node.pause-on-idle = false,
# session.suspend-timeout-seconds = 30 : overlay-son, 51-zrn-speakers.conf ;
# décision du 2026-12-06, docs/etudes/etude-sons-courts.md). 15 s d'attente ne
# pouvaient pas suffire (arrêts du 2026-12-07 après chaque « oui » ou « r »).
# On attend 120 s au plus, en disant toutes les 10 s qui tient la sortie.
son_coupe() {
	local f n t qui
	for ((t = 0; ; t++)); do
		n=0 qui=
		for f in "$R"/proc/asound/card*/pcm*p/sub*/status; do
			[ -r "$f" ] && grep -q '^state: RUNNING' "$f" || continue
			n=$((n + 1)); f=${f#"$R"/proc/asound/}; qui="$qui ${f%/status}"
		done
		[ $n != 0 ] && [ $t -lt 120 ] || break
		[ $t != 0 ] || echo "son en cours : la sortie se ferme 30 s apres le dernier son ; j'attends, 120 s au plus (NE TOUCHE A RIEN : chaque appui relance les 30 s)"
		if [ $((t % 10)) = 0 ]; then
			echo "  $t s : en cours :$qui"
			wpctl status 2>/dev/null | sed -n '/Streams:/,/^[[:space:]]*$/p' | grep -v '^[[:space:]]*$' | head -n 6 | sed 's/^/  /'
		fi
		sleep 1
	done
	if [ $n = 0 ]; then ok "son coupé (aucune sortie en cours)"
	else arret "son en cours ($n sortie(s)) : couper le son, puis relancer"; fi
}

charger_h2a() {
	[ -r "$ICI/lectures-h2a.sh" ] || { arret "lectures-h2a.sh absent de $ICI"; return 1; }
	# shellcheck disable=SC1091
	. "$ICI/lectures-h2a.sh"
	declare -F h2a_lire >/dev/null || { arret "h2a_lire non définie par lectures-h2a.sh"; return 1; }
}

# lecture FICHIER : h2a_lire dans ~/seance-capteurs/FICHIER, contrôlée
lecture() {
	local f=$REL/$1
	h2a_lire > "$f" 2>&1
	cat "$f"
	grep -q '^ARRET' "$f" && arret "h2a_lire ($1) : $(grep -c '^ARRET' "$f") ligne(s) ARRET"
	grep -qx '== fin' "$f" || arret "h2a_lire ($1) : pas de « == fin »"
	grep -qE '^FERMEE cmu_peric[01]\.gpio_pclk' "$f" && arret "porte GPIO fermée ($1)"
	return 0
}

# coherence FICHIER : contrôles de H2a-1 (gpp1, Wi-Fi sur gpg0)
coherence() {
	local f=$REL/$1 v w
	v=$(val gpp1.con "$f")
	if [ -n "$v" ] && [ $(( (v >> 16) & 0xff )) -eq $((0x22)) ]; then ok "gpp1.con : 0x22 en bits 23:16"
	else arret "gpp1.con « $v » : 0x22 attendu en bits 23:16"; fi
	if nmcli -t -f DEVICE,STATE dev 2>/dev/null | grep -qx 'wlan0:connected'; then
		v=$(val gpg0.con "$f"); w=$(val gpg0.dat "$f")
		if [ -n "$v" ] && [ -n "$w" ] && [ $(( (v >> 20) & 15 )) -eq 1 ] && [ $(( (w >> 5) & 1 )) -eq 1 ]; then
			ok "Wi-Fi allumé : gpg0-5 en sortie, à 1"
		else arret "Wi-Fi allumé mais gpg0.con « $v » / gpg0.dat « $w » (gpg0-5 sortie à 1 attendue)"; fi
	else note "Wi-Fi non connecté : contrôle de gpg0-5 sauté"; fi
}

# frequences FICHIER : FLASH_I2C_HZ et HUB_SPI_HZ tirés de la lecture ;
# affiche « FLASH HUB » (vide si inconnue ou hors bornes)
hz() { awk -F= -v n="$1" '$1 == n && $2 ~ /^[0-9]+$/ && $2 >= 1000000 && $2 <= 400000000 { print $2; exit }' "$2"; }

m_avant() {
	local a1=$REL/avant-1.txt a2=$REL/avant-2.txt fl hu sw s16 n irq
	titre "S0 : BOOT normal 0.5"
	boot_normal || { arret "ce BOOT a PERIC, SPI17 ou le bus du flash actifs : ce n'est pas le BOOT normal"; return; }
	ok "BOOT normal (pinctrl PERIC0 et PERIC1 non liés, ni spi@10970000 ni i2c@10920000)"
	n=$(sudo cat "$R/sys/kernel/debug/gpio" | grep -c '^gpiochip')
	echo "$n" > "$REL/gpiochip-normal.txt"; echo "gpiochip : $n"
	batterie; son_coupe
	titre "W0 : outils"
	for n in curl sha256sum modinfo; do
		if command -v "$n" >/dev/null; then ok "$n : $(command -v "$n")"; else arret "$n absent (on ne l'installe pas pendant la séance)"; fi
	done
	[ "$narret" = 0 ] || return
	titre "H2a-1 : PERIC0 et PERIC1 avant l'activation, avec K2 (lectures)"
	charger_h2a || return
	lecture avant-1.txt
	echo "(pause de $PAUSE s)"; sleep "$PAUSE"
	lecture avant-2.txt
	echo "-- varie entre avant-1 et avant-2 (ne compte pas ensuite) :"
	varies "$a1" "$a2" | tee "$REL/varie.txt"
	coherence avant-1.txt
	read -r irq n < <(irq_pinctrl)
	if [ "$n" = 0 ]; then ok "aucune ligne pinctrl dans /proc/interrupts"; else arret "$n ligne(s) pinctrl sur le BOOT normal"; fi
	titre "K1 : caméra avant (lectures)"
	if [ -r "$ICI/lectures-k1.sh" ]; then
		# shellcheck disable=SC1091
		. "$ICI/lectures-k1.sh"
		k1_lire > "$REL/k1.txt" 2>&1; cat "$REL/k1.txt"
		grep -q '^ARRET' "$REL/k1.txt" && arret "k1_lire : ligne ARRET"
		grep -qx '== fin' "$REL/k1.txt" || arret "k1_lire : pas de « == fin »"
		# recoupement : même adresse, même valeur que avant-1
		n=$(awk 'NR == FNR { if ($2 ~ /^0x/) a[$2] = $3; next }
			$2 ~ /^0x/ && ($2 in a) { n++; if (a[$2] != $3) e++ } END { print n + 0, e + 0 }' "$a1" "$REL/k1.txt")
		read -r irq sw <<<"$n"
		if [ "$irq" -gt 0 ] && [ "$sw" = 0 ]; then ok "recoupement K1 / avant-1 : $irq adresse(s), mêmes valeurs"
		else arret "recoupement K1 / avant-1 : $irq adresse(s), $sw écart(s)"; fi
	else arret "lectures-k1.sh absent de $ICI"; fi
	titre "Résumé pour le BOOT d'essai matériel (b1lte-root-05-materiel)"
	fl=$(hz USI10_IPCLK_HZ "$a1"); hu=$(hz USI16_IPCLK_HZ "$a1")
	[ "$fl" = "$(hz USI10_IPCLK_HZ "$a2")" ] || fl=
	[ "$hu" = "$(hz USI16_IPCLK_HZ "$a2")" ] || hu=
	sw=$(val sysreg_peric1.usi10_sw_conf "$a1"); s16=$(val sysreg_peric1.usi16_sw_conf "$a1")
	echo "FLASH_I2C_HZ=${fl:-INCONNU}"
	echo "HUB_SPI_HZ=${hu:-INCONNU}"
	if [ -n "$sw" ] && [ $(( sw & 7 )) -eq 4 ]; then ok "USI10 en I2C (SW_CONF $sw)"; else note "USI10 : SW_CONF « $sw », pas I2C : FLASH=1 attend une décision de x13alx"; fl=; fi
	if [ -n "$s16" ] && [ $(( s16 & 7 )) -eq 2 ]; then ok "USI16 en SPI (SW_CONF $s16, valeur 0x2 supposée)"; else note "USI16 : SW_CONF « $s16 », pas 0x2 : HUB=1 attend une décision de x13alx"; hu=; fi
	grep -E '^FERMEE (cmu_peric1\.usi1[06]|peric1\.usi1[06])' "$a1" | sed 's/^/NOTE porte /'
	if [ "$narret" = 0 ] && [ -n "$fl" ] && [ -n "$hu" ]; then
		echo "CONSTRUIRE : PERIC=1 FLASH=1 FLASH_I2C_HZ=$fl HUB=1 HUB_SPI_HZ=$hu BT=1 BT_UART_HZ=<BT_UART_HZ de ~/bt-lire.txt> scripts/build-boot-b1lte.sh b1lte-root-05-materiel root"
	else
		echo "CONSTRUIRE : rien (arrêt ou fréquence inconnue) ; décision de x13alx"
	fi
}

# telecharger IP : modules de SHA256SUMS (déjà vérifié à l'amorçage), puis le
# correctif du hub dans son dossier ; code 1 si les modules ne sont pas sûrs
telecharger() {
	local ip=$1 m l n=0 e=0 kr v
	l=$(sed -n 's/^[0-9a-f]\{64\}  \([A-Za-z0-9_.-]*\.ko\)$/\1/p' "$C/SHA256SUMS" | sort | paste -sd' ')
	[ "$l" = "$(echo $MODS_HUB $MOD_FLASH | tr ' ' '\n' | sort | paste -sd' ')" ] ||
		{ arret "SHA256SUMS nomme « $l » : les cinq modules du BOOT capteurs attendus"; return 1; }
	for m in $l; do
		curl -fsS --max-time 60 -o "$C/$m" "http://$ip:8765/capteurs/$m" || { arret "téléchargement de $m"; e=1; }
	done
	if [ $e = 0 ] && (cd "$C" && grep '\.ko$' SHA256SUMS | sha256sum -c --quiet); then ok "empreintes des 5 modules"
	else arret "empreintes des modules"; e=1; fi
	kr=$(uname -r)
	for m in $l; do
		[ -f "$C/$m" ] || continue
		v=$(modinfo -F vermagic "$C/$m" 2>/dev/null | cut -d' ' -f1)
		if [ "$v" = "$kr" ]; then n=$((n + 1)); else arret "$m : vermagic « $v », noyau « $kr »"; e=1; fi
	done
	[ $e = 0 ] && ok "vermagic des $n modules = $kr"
	[ $e = 0 ] || { rm -f "$C"/*.ko; echo "modules effacés : rien n'est chargé"; return 1; }
	mkdir -p "$FW/brcm"
	if curl -fsS --max-time 60 -o "$PATCH" "http://$ip:8765/hub-correctif/bcm4775-shub.patch" &&
		[ "$(sha256sum < "$PATCH" | cut -d' ' -f1)" = "$SUMS_HUB" ] && [ "$(stat -c %s "$PATCH")" = "$TAILLE_HUB" ]; then
		ok "correctif du hub : empreinte et taille du dépôt ($TAILLE_HUB octets)"
	else
		rm -rf "${FW:?}"; arret "correctif du hub : téléchargement, empreinte ou taille (B3 impossible)"
	fi
	return 0
}

# modules_surs NOMS... : empreintes refaites juste avant un insmod
modules_surs() {
	local m p=
	for m in "$@"; do p="$p|$m"; done
	(cd "$C" 2>/dev/null && grep -E "  (${p#|})\$" SHA256SUMS | sha256sum -c --quiet) &&
		[ "$(cd "$C" && grep -cE "  (${p#|})\$" SHA256SUMS)" = $# ]
}

m_essai() {
	local ip=$1 a1=$REL/avant-1.txt f=$REL/essai.txt n0 n s i g h l x
	titre "Essai : BOOT d'essai matériel b1lte-root-05-materiel (PERIC=1 FLASH=1 HUB=1 BT=1)"
	boot_essai || { arret "ce n'est pas le BOOT d'essai matériel (pinctrl PERIC0/PERIC1, spi@10970000, i2c@10920000)"; return; }
	seance capteurs || { arret "séance capteurs refusée"; return; }
	ok "BOOT d'essai matériel : pinctrl PERIC0 et PERIC1, spi@10970000, i2c@10920000"
	# BT=1 : UART_BT (serial@10840000) n'est pas un banc de GPIO et ne pose aucun
	# état de broches : le compte de gpiochip (BOOT normal + 17) n'en dépend pas
	if dt serial@10840000; then echo "BT=1 : serial@10840000 présent (sans effet sur les contrôles des capteurs)"
	else note "serial@10840000 absent : BOOT sans BT=1 (les contrôles des capteurs restent les mêmes)"; fi
	[ -r "$a1" ] || { arret "avant-1.txt absent : le mode avant n'a pas été fait sur le BOOT normal"; return; }
	batterie; son_coupe
	[ "$narret" = 0 ] || return
	titre "H2a-4 : sonde du pilote pinctrl"
	ls "$R/sys/bus/platform/drivers/samsung-pinctrl/"
	read -r s n < <(irq_pinctrl)
	if [ "$n" = 2 ] && [ "$s" = 0 ]; then ok "2 lignes pinctrl, compteurs à 0"; else arret "pinctrl : $n ligne(s), compteurs $s (2 et 0 attendus)"; fi
	sudo dmesg | grep -i -E 'nobody cared|irq request failed' && arret "erreur d'interruption au journal"
	g=$(sudo cat "$R/sys/kernel/debug/gpio" | grep -c '^gpiochip')
	h=$(cat "$REL/gpiochip-normal.txt" 2>/dev/null)
	if [ -n "$h" ] && [ "$g" = $((h + 17)) ]; then ok "gpiochip : $g (BOOT normal $h + 17)"; else arret "gpiochip : $g (BOOT normal « $h » + 17 attendu)"; fi
	titre "F2 et B2 : bus du flash et SPI17, sans module"
	if lie exynos5-hsi2c 10920000.i2c; then ok "10920000.i2c lié à exynos5-hsi2c"; else arret "10920000.i2c non lié"; fi
	if lie s3c64xx-spi 10970000.spi; then ok "10970000.spi lié à s3c64xx-spi"; else arret "10970000.spi non lié"; fi
	x=$(sudo cat "$R/sys/kernel/debug/devices_deferred" 2>/dev/null | grep -E '10920000|10970000')
	[ -z "$x" ] && ok "ni 10920000 ni 10970000 dans devices_deferred" || arret "en attente : $x"
	ls -d "$R"/sys/bus/i2c/devices/*-0059 >/dev/null 2>&1 && ok "client I2C 0x59 présent" || arret "aucun client …-0059"
	# voie D (gph0-son-hub.md 2.3) : les broches de SPI17 posées avant que le son
	# ne se charge, et plus jamais ensuite. Le pilote intégré, lié et sans
	# attente (contrôlé ci-dessus), les pose au démarrage ; il n'écrit rien au
	# journal sur ce noyau (2026-12-07 : arrêt à tort, la première ligne trouvée
	# était celle du son). L'arrêt ne vaut que si SPI17 est nommé APRÈS le son :
	# sonde tardive ou pilote relié, donc broches reposées sous le son.
	l=$(sudo dmesg | grep -n -i '10970000' | head -n 1 | cut -d: -f1)
	x=$(sudo dmesg | grep -n -i -E 'snd-zrn-abox-b1lte|zson-b1lte' | head -n 1 | cut -d: -f1)
	if [ -z "$l" ]; then note "voie D : SPI17 muet au journal ; ordre tenu par le pilote intégré, lié au démarrage, sans attente"
	elif [ -z "$x" ] || [ "$l" -lt "$x" ]; then ok "voie D : SPI17 nommé avant le son au journal"
	else arret "voie D : SPI17 nommé après le son au journal (ligne $l, son ligne $x)"; fi
	sudo dmesg | grep -i -E 'cs35l41.*(error|fail)' && arret "erreur des amplis"
	# compromis GPS (etude-gps.md 6.2) : un seul maître de SPI17 (E-G1)
	if [ -d "$R/sys/bus/spi/drivers/spidev" ] || charge spidev; then arret "spidev présent (E-G1 : un seul maître de SPI17)"
	else ok "E-G1 : pas de spidev"; fi
	titre "H2a-5 : lectures après l'activation"
	charger_h2a || return
	lecture essai.txt
	x=$(varies "$a1" "$f" | grep -vxF -f <(tr ' ' '\n' <<<"$POSES"; cat "$REL/varie.txt" 2>/dev/null))
	varies "$a1" "$f" | grep -xF -f <(tr ' ' '\n' <<<"$POSES") | sed 's/^/posé par le BOOT : /'
	# SW_CONF écrit : SPI17 sort de sa remise à zéro et tient ses quatre broches
	# (gph0-0..2 spi17-bus, gph0-3 spi17-cs-func, fonction 2, sans tirage :
	# releves/06-live.dts l.3236-3259) ; DAT montre leur niveau. Seuls les bits
	# 3:0 peuvent changer : gph0-6 et 7 sont le bus des amplis du son.
	if [ "${CAPTEURS_SWCONF:-}" = 1 ] && grep -qx gph0.dat <<<"$x"; then
		g=$(val gph0.dat "$a1"); h=$(val gph0.dat "$f")
		if [ $(( (g ^ h) & ~0xf )) = 0 ]; then
			echo "posé par SPI17 actif : gph0.dat $g -> $h (gph0-0..3 seulement)"
			x=$(grep -vx gph0.dat <<<"$x")
		fi
	fi
	[ -z "$x" ] && ok "aucun autre registre changé" || arret "registres changés hors gpp6/gph0 et hors avant-2 : $(paste -sd' ' <<<"$x")"
	read -r s n < <(irq_pinctrl)
	[ "$s" = 0 ] || arret "compteurs pinctrl à $s"
	[ "$narret" = 0 ] || return
	titre "W4 et W5 : modules et correctif par le Wi-Fi"
	telecharger "$ip" || return
	[ "$narret" = 0 ] || return
	titre "F3 : K2, registres du S2MPB02 laissés par S-Boot (dry=1)"
	charge s2mpb02_flash_b1lte && { arret "s2mpb02_flash_b1lte déjà chargé"; return; }
	modules_surs $MOD_FLASH || { arret "empreinte de $MOD_FLASH"; return; }
	n0=$(nlignes)
	sudo insmod "$C/$MOD_FLASH" || { arret "insmod $MOD_FLASH"; return; }
	depuis "$n0" | grep -E 's2mpb02|sboot:' | tee "$REL/k2.txt"
	x=$(cat "$R/sys/module/s2mpb02_flash_b1lte/parameters/dry" 2>/dev/null)
	[ "$x" = Y ] && ok "dry=Y" || arret "dry « $x » (Y attendu)"
	i=$(grep -cE 'sboot: 0x[0-9a-fA-F]{2} ' "$REL/k2.txt"); h=$(grep -cE 'sboot: (BUCK2|LDO5|LDO6|LDO13|LDO16) (on|off)' "$REL/k2.txt")
	[ "$i" = 12 ] && [ "$h" = 5 ] && ok "12 registres, 5 alimentations" || arret "$i registre(s), $h alimentation(s) (12 et 5 attendus)"
	grep -q 'dry: no write' "$REL/k2.txt" || arret "« dry: no write » absent"
	grep -qE 'read of 0x[0-9a-fA-F]+ failed' "$REL/k2.txt" && arret "lecture I2C en échec"
	grep -q 'already switched on' "$REL/k2.txt" && arret "flash déjà allumé par S-Boot : rien n'est éteint sans décision"
	[ -e "$LED/brightness" ] && ok "white:torch présent" || arret "white:torch absent"
	if [ "$narret" = 0 ]; then
		titre "F4 : niveau 1 puis 0 en dry=1 (rien n'est écrit dans le PMIC)"
		n0=$(nlignes)
		echo 1 | sudo tee "$LED/brightness" >/dev/null; sleep 1
		echo 0 | sudo tee "$LED/brightness" >/dev/null
		depuis "$n0" | grep 'dry: would write' | tee "$REL/k2-dry.txt"
		grep -q 'would write 0x14' "$REL/k2-dry.txt" && grep -q 'would write 0x12' "$REL/k2-dry.txt" &&
			ok "écritures simulées de 0x14 et 0x12 (à comparer à la simulation)" || arret "écritures simulées de 0x14 / 0x12 absentes"
		echo "(la LED doit être restée éteinte : x13alx regarde)"
	fi
	sudo rmmod s2mpb02_flash_b1lte && ok "pilote du flash retiré" || arret "rmmod s2mpb02_flash_b1lte"
	echo "Suite possible, chacune avec l'accord de x13alx : capteurs.sh hub ; capteurs.sh k3 ; capteurs.sh lampe"
}

m_hub() {
	local n0 x o f=$REL/h2b.txt s n
	titre "B3 : sonde à vide du hub (ÉCRITURE : chemin des micrologiciels)"
	boot_essai || { arret "ce n'est pas le BOOT d'essai matériel"; return; }
	seance capteurs || { arret "séance capteurs refusée"; return; }
	son_coupe
	charge bcm4775_shub && { arret "bcm4775_shub déjà chargé"; return; }
	# shellcheck disable=SC2086
	modules_surs $MODS_HUB || { arret "empreintes des modules du hub (refaire capteurs.sh essai)"; return; }
	[ -f "$PATCH" ] && [ "$(sha256sum < "$PATCH" | cut -d' ' -f1)" = "$SUMS_HUB" ] ||
		{ arret "correctif absent ou autre que celui du dépôt"; return; }
	[ -w "$FWP" ] || sudo test -w "$FWP" || { arret "$FWP absent : chemin des micrologiciels non réglable (décision de x13alx)"; return; }
	o=$(cat "$FWP")
	[ -z "$o" ] || { arret "chemin des micrologiciels déjà réglé (« $o ») : rien n'est changé"; return; }
	[ "$narret" = 0 ] || return
	printf %s "$FW" | sudo tee "$FWP" >/dev/null
	x=$(cat "$FWP")
	[ "$x" = "$FW" ] && ok "ÉCRIT : chemin des micrologiciels = $FW (jusqu'au redémarrage)" || { arret "chemin relu « $x »"; return; }
	n0=$(nlignes)
	for x in $MODS_HUB; do sudo insmod "$C/$x" || { arret "insmod $x"; break; }; done
	depuis "$n0" | grep -i shub | tee "$f"
	x=$(cat "$R/sys/module/bcm4775_shub/parameters/dry" 2>/dev/null); o=$(cat "$R/sys/module/bcm4775_shub/parameters/gnss" 2>/dev/null)
	[ "$x" = Y ] && [ "$o" = N ] && ok "dry=Y, gnss=N (E-G3 : canal GNSS éteint)" || arret "dry « $x », gnss « $o » (Y et N attendus)"
	n=$(grep -c 'left as is' "$f")
	[ "$n" = 5 ] && ok "5 gpio « left as is »" || arret "$n gpio « left as is » (5 attendus)"
	grep -q 'dry: patch asic 0x4775b0' "$f" && ok "E-G4 : correctif entier, AsicVersion 0x4775b0" || arret "« dry: patch asic 0x4775b0 » absent"
	grep -q 'dry: stopping before E1, nothing written' "$f" && ok "arrêt avant E1, rien écrit" || arret "« stopping before E1 » absent"
	[ -e "$R/dev/bcm4775-gnss" ] && arret "/dev/bcm4775-gnss créé (E-G3)"
	x=$(ls "$R/sys/bus/iio/devices" 2>/dev/null | paste -sd' ')
	[ -z "$x" ] && ok "aucun périphérique IIO" || arret "IIO : $x"
	grep -qi shub "$R/proc/interrupts" && arret "interruption du hub demandée (dry=1 : aucune attendue ; E-G5)"
	read -r s n < <(irq_pinctrl)
	[ "$s" = 0 ] && ok "compteurs pinctrl à 0" || arret "compteurs pinctrl à $s"
	charge spidev && arret "spidev chargé (E-G1)"
	sudo rmmod bcm4775_shub industrialio_triggered_buffer kfifo_buf industrialio && ok "modules du hub retirés" || arret "rmmod des modules du hub"
	note "chemin des micrologiciels laissé à $FW jusqu'au redémarrage (les autres micrologiciels sont cherchés ensuite aux chemins habituels)"
}

# reg NOM FICHIER : valeur de « sboot: 0xRR … = 0xVV » (dernière occurrence)
reg() { sed -n "s/.*sboot: $1 [^=]*= \(0x[0-9a-fA-F]*\).*/\1/p" "$2" | tail -n 1; }

m_k3() {
	local niv=${1:-1} d n0 a12 a14 a15 b12 b14 b15
	case $niv in 1) d=3 ;; 10) d=1 ;; *) usage ;; esac
	titre "K3 : torche au niveau $niv, $d s (ÉCRITURE dans le PMIC)"
	boot_essai || { arret "ce n'est pas le BOOT d'essai matériel"; return; }
	seance capteurs || { arret "séance capteurs refusée"; return; }
	[ -r "$REL/k2.txt" ] || { arret "k2.txt absent : capteurs.sh essai d'abord"; return; }
	charge s2mpb02_flash_b1lte && { arret "s2mpb02_flash_b1lte déjà chargé"; return; }
	modules_surs $MOD_FLASH || { arret "empreinte de $MOD_FLASH"; return; }
	a12=$(reg 0x12 "$REL/k2.txt"); a14=$(reg 0x14 "$REL/k2.txt"); a15=$(reg 0x15 "$REL/k2.txt")
	[ -n "$a12" ] && [ -n "$a14" ] && [ -n "$a15" ] || { arret "0x12, 0x14 ou 0x15 absent de k2.txt"; return; }
	echo "Téléphone écran contre la table, flash vers le plafond. Début dans 5 s."; sleep 5
	sudo insmod "$C/$MOD_FLASH" dry=0 || { arret "insmod dry=0"; return; }
	echo "$niv" | sudo tee "$LED/brightness" >/dev/null && echo "ÉCRIT : niveau $niv"
	sleep "$d"
	echo 0 | sudo tee "$LED/brightness" >/dev/null && echo "ÉCRIT : niveau 0"
	sudo rmmod s2mpb02_flash_b1lte || arret "rmmod après K3 (appui long si la LED reste allumée)"
	n0=$(nlignes)
	sudo insmod "$C/$MOD_FLASH" || { arret "relecture : insmod dry=1"; return; }
	depuis "$n0" | grep -E 'sboot: 0x1[245]' | tee "$REL/k3-$niv.txt"
	sudo rmmod s2mpb02_flash_b1lte || arret "rmmod après la relecture"
	b12=$(reg 0x12 "$REL/k3-$niv.txt"); b14=$(reg 0x14 "$REL/k3-$niv.txt"); b15=$(reg 0x15 "$REL/k3-$niv.txt")
	[ -n "$b12" ] && [ -n "$b14" ] && [ -n "$b15" ] || { arret "relecture incomplète"; return; }
	[ $(( b12 & 0xc0 )) -eq 0 ] && ok "0x12 = $b12 : éteinte (bits 7:6 à 0)" || arret "0x12 = $b12 : bits 7:6 non nuls"
	[ $(( b12 & ~0xc8 & 0xff )) -eq $(( a12 & ~0xc8 & 0xff )) ] && [ $(( b12 & 8 )) -eq 0 ] &&
		ok "0x12 : bit 3 à 0, autres bits comme en F3 ($a12)" || arret "0x12 = $b12 (F3 : $a12) : autre bit changé"
	[ $(( b14 & 0xf0 )) -eq $(( a14 & 0xf0 )) ] && ok "0x14 = $b14 : bits 7:4 inchangés" || arret "0x14 = $b14 (F3 : $a14) : bits 7:4 changés"
	if [ "$niv" = 1 ]; then [ $(( b14 & 15 )) -eq 2 ] && ok "0x14 : courant du niveau 1 (0x2)" || arret "0x14 = $b14 : 0x2 attendu en bits 3:0"
	else echo "0x14 bits 3:0 = $(printf 0x%x $(( b14 & 15 ))) (niveau 10, à comparer à la table du DT)"; fi
	[ $(( b15 )) -eq $(( a15 )) ] && ok "0x15 inchangé ($b15)" || arret "0x15 = $b15 (F3 : $a15)"
}

m_lampe() {
	local u t0 v p= vus= f=$R/etc/udev/rules.d/90-zb1lte-lampe.rules
	titre "F7 : lampe du centre de contrôle (ÉCRITURE : pilote du flash en vrai)"
	boot_essai || { arret "ce n'est pas le BOOT d'essai matériel"; return; }
	seance capteurs || { arret "séance capteurs refusée"; return; }
	[ -r "$REL/k3-1.txt" ] || { arret "K3 (niveau 1) pas fait : capteurs.sh k3 d'abord"; return; }
	[ -f "$f" ] || { arret "règle 90-zb1lte-lampe absente de l'image : droits à la main seulement avec l'accord de x13alx"; return; }
	charge s2mpb02_flash_b1lte && { arret "s2mpb02_flash_b1lte déjà chargé"; return; }
	modules_surs $MOD_FLASH || { arret "empreinte de $MOD_FLASH"; return; }
	sudo insmod "$C/$MOD_FLASH" dry=0 || { arret "insmod dry=0"; return; }
	sleep 1
	u=$(stat -c '%G %A' "$LED/brightness" 2>/dev/null)
	case $u in "video -rw-rw-"*) ok "brightness : $u (règle udev appliquée)" ;; *) arret "brightness : « $u » (groupe video en écriture attendu)" ;; esac
	id -nG metro 2>/dev/null | tr ' ' '\n' | grep -qx video && ok "metro dans le groupe video" || arret "metro hors du groupe video"
	if [ "$narret" = 0 ]; then
		echo "Ouvrir le centre de contrôle, toucher la tuile lampe (allumer), puis la retoucher (éteindre). $DUREE_LAMPE s."
		t0=$(date +%s)
		while [ $(( $(date +%s) - t0 )) -lt "$DUREE_LAMPE" ]; do
			v=$(cat "$LED/brightness" 2>/dev/null)
			[ "$v" = "$p" ] || { echo "+$(( $(date +%s) - t0 )) s : brightness $v"; vus="$vus $v"; p=$v; }
			sleep 0.5
		done
		case "$vus " in *" 4 0 "* | *" 4 "*" 0 "*) ok "tuile : 4 puis 0 vus" ;; *) arret "tuile : valeurs vues «$vus » (4 puis 0 attendus)" ;; esac
		[ "$p" = 0 ] || note "LED encore à $p à la fin : le retrait du pilote l'éteint"
	fi
	sudo rmmod s2mpb02_flash_b1lte && ok "pilote retiré (LED éteinte au retrait)" || arret "rmmod (appui long si la LED reste allumée)"
	[ -e "$LED" ] && arret "white:torch encore présent" || ok "white:torch retiré : la tuile redevient pâle"
}

mode=${1:-}
case $mode in
avant | hub | lampe) [ $# = 1 ] || usage ;;
essai) [ $# = 2 ] && [[ $2 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || usage ;;
k3) [ $# -le 2 ] && [[ ${2:-1} =~ ^(1|10)$ ]] || usage ;;
*) usage ;;
esac
mkdir -p "$REL"
if [ "$mode" = avant ] && [ -f "$OUT" ]; then mv "$OUT" "$REL/capteurs-$(date +%Y%m%d-%H%M%S).txt"; fi

principal() {
	entete "$mode"
	case $mode in
	avant) m_avant ;;
	essai) m_essai "$2" ;;
	hub) m_hub ;;
	k3) m_k3 "${2:-1}" ;;
	lampe) m_lampe ;;
	esac
	echo
	if [ "$narret" = 0 ]; then echo "VERDICT $mode : CONFORME"; else echo "VERDICT $mode : ARRET ($narret)"; fi
	echo "FIN $mode"
	[ "$narret" = 0 ]
}
principal "$@" 2>&1 | tee -a "$OUT"
exit "${PIPESTATUS[0]}"
