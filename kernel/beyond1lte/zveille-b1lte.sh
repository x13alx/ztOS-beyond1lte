#!/bin/sh
# zveille-b1lte : crochet de veille (systemd-sleep, appelé « pre suspend »
# puis « post suspend ») pour les deux chiens de garde relancés en espace
# utilisateur. Écrit pour ztOS beyond1lte, 2026-12-06 (branche systeme-05,
# docs/etudes/etude-veille.md, marche V1, demande de x13alx) : SIMULATION SEULEMENT.
# Il n'est installé dans aucune image (suspend.target reste masqué par
# scripts/build-b1lte-image.sh) ; essayé sur le PC par
# scripts/test-zveille-b1lte.sh.
#
# Pourquoi : la veille gèle les tâches. La boucle de wdt-pet.sh (WTCNT tous
# les 5 s) s'arrête, et le chien de garde qu'uniLoader a armé (0x10050000,
# 30 s, WTCON 0xff39) réinitialise le téléphone. La relance du chien de garde
# du chargeur (wdt-pet.sh ou zchg) s'arrête aussi.
#
# Modes (ligne de commande du noyau) :
#   zboot.essai=051 (BOOT d'essai unique) et séance « veille » prise à ce
#     démarrage (/run/ztos-seance/active) : écritures réelles, comme essai ;
#   sans zboot.veille, ou tout autre valeur : SIMULATION, journal seulement
#     (« ecrirait ») ; seuls /run/zveille.wdt et /run/zveille.wlan (fichiers)
#     sont écrits ;
#   zboot.veille=essai : écritures réelles. build-boot-b1lte.sh ne le met
#     que dans un BOOT d'essai (VEILLE=essai, profil root, nom en -veille ;
#     marches V2 et V3 de docs/seances/seance-energie-05.md, accord de x13alx du
#     2026-12-06) et le refuse partout ailleurs. Posé dans
#     /usr/lib/systemd/system-sleep/ à la main, pour la séance seulement.
#
# Chien de garde du SoC (cluster 0, 0x10050000), d'après Samsung
# (drivers/watchdog/s3c2410_wdt.c de l'arbre du S10) :
#   - pre : une relance (WTCNT <- WTDAT, s3c2410wdt_keepalive, l.1102 et
#     l.1166), valeurs gardées (WTCON, WTDAT, l.1105-1106 et l.1169-1170),
#     dans /run/zveille.wdt ; puis ARRÊT : WTCON sans ENABLE (bit 5) ni RSTEN
#     (bit 0), comme __s3c2410wdt_stop (l.468-470) : 0xff39 -> 0xff18.
#     Samsung n'arrête pas : sur le 9820 (drv_data_exynos9_v1, l.232-243),
#     pas de coupure automatique par le PMU, le domaine du chien de garde
#     s'éteint dans SYS_SLEEP. En s2idle (marche V2), il reste alimenté et
#     compterait : d'où l'arrêt, ici seulement ;
#   - post : comme s3c2410wdt_dev_resume (l.1134-1136, l.1194-1196) :
#     WTDAT, puis WTCNT <- WTDAT, puis WTCON, valeurs gardées en pre.
#   Seulement s'il est celui d'uniLoader (WTCON bits 5 et 0, WTDAT non nul),
#   comme wdt_pet dans wdt-pet.sh ; sinon, rien.
#
# Chien de garde du chargeur (MAX77705, CNFG_06 0xbd bits 1:0 WDTCLR = 01),
# d'après drivers/battery_v2/max77705_charger.c : suspend et resume ne font
# rien (l.2754-2762) ; prepare ne règle que l'AUTOIBUS (l.2734-2752, non
# repris). La relance vient du sondage de sec_battery (get_charger_health,
# l.302-303) ; une expiration pendant la veille se lit au réveil, CHG_DTLS
# 0x0b (l.202-215), santé WATCHDOG_TIMER_EXPIRE (l.406-408). Ici :
#   - pre et post : UNE relance (la même écriture que charger_kick de
#     wdt-pet.sh), seulement au nom de celui qui relance déjà : wdt-pet.sh
#     (dry, off ou sans zboot.chg, sans /run/zboot.nopet), ou zchg vivant
#     (man, reel, on : /run/zchg.pid). zchg arrêté : pas de relance (la
#     charge s'arrête d'elle-même, comme sans veille) ;
#   - post : CHG_DTLS (DETAILS_01 0xb4, bits 3:0) relu ; 0x0b journalisé.
#   Rien n'est désactivé : CNFG_00 (WDTEN) n'est pas écrit.
#
# Tactile (S6SY761 sur 1-0048 ; correction A, décision de x13alx du 2026-12-06,
# après V2 : docs/journal.md, « V2 faite, veille réussie, tactile perdu au
# réveil ») : nos rails tsp_io et tsp_avdd n'ont pas de pilote de régulateur,
# s6sy761 ne coupe donc rien à la veille, puis exige au réveil l'événement de
# fin de démarrage d'une puce jamais remise sous tension : -19. Ici :
#   - pre : ztouch off (déliaison, rails coupés par zacpm-b1lte), AVANT le
#     chien de garde ;
#   - post : ztouch on (rails, liaison, 3 essais sur -110), APRÈS le
#     réarmement du chien de garde et la relance du chargeur.
#   Un échec ou une absence de ztouch est journalisé et ne change rien au
#   reste : le réarmement ne dépend jamais du tactile. En simulation :
#   « ecrirait ztouch off|on » seulement.
#
# Wi-Fi (correction (a), décision de x13alx du 2026-12-06, après la reprise de
# V2 : docs/journal.md) : brcmfmac lié refuse la veille (D3 sans réponse du
# micrologiciel, brcmf_pcie_pm_enter_D3, -5) ; beyondx délie de même avant
# chaque veille (zrn-sleepd l.964-969, l.1091-1092). Ici :
#   - pre, après ztouch off, avant le chien de garde : SEULEMENT si brcmfmac
#     est lié à 0000:01:00.0 : wlp1s0 down, déliaison (timeout 20 s), marque
#     /run/zveille.wlan ;
#   - post, EN DERNIER : liaison (timeout 30 s) si la marque existe, marque
#     effacée.
#   Jamais de modprobe : zwlan-b1lte reste seul à charger (et sa garde, ses
#   interrupteurs) ; un Wi-Fi coupé, bloqué ou jamais chargé n'est pas lié.
#   Un blocage pendant la liaison n'est pas compté par la garde du Wi-Fi
#   (décision de x13alx). Un échec est journalisé, rien d'autre n'en dépend.
#   En simulation : « ecrirait wifi unbind|bind » seulement.
#
# zboot.chg=afc (charge rapide, étude de la 0.5) : traité comme reel pour la
# relance du chien de garde du chargeur (zchg vivant, sinon personne).

WDT=0x10050000
ETAT=/run/zveille.wdt
ZTOUCH=/usr/local/bin/ztouch
WLAN=/run/zveille.wlan
WDEV=0000:01:00.0
WDRV=/sys/bus/pci/drivers/brcmfmac
CMDLINE=$(cat /proc/cmdline)
MODE=dry
case " $CMDLINE " in *" zboot.veille=essai "*) MODE=essai ;; esac
# BOOT d'essai unique de la 0.5.1 (docs/seances/boot-unique-051.md) : zboot.essai=051 ET
# la séance « veille » de CE démarrage (seance.sh, boot_id relu)
case " $CMDLINE " in *" zboot.essai=051 "*)
	[ "$(cat /run/ztos-seance/active 2>/dev/null)" = "veille $(cat /proc/sys/kernel/random/boot_id)" ] && MODE=essai ;;
esac
# 0.6, ligne 10 (docs/versions/06-veille.md, 2026-12-12) : appelé par
# zveille autour de chaque gel. Le chien de garde du SoC au noyau
# (s3c2410_wdt lié, K2) : ce crochet n'y touche JAMAIS (le pilote l'arrête à
# la veille et le relance au réveil), quel que soit le mode. Avec, en plus,
# « legere » dans /var/lib/ztos/veille.on : MODE=veille, écritures réelles
# pour le tactile, le Wi-Fi et la relance du chargeur (les mêmes que
# l'essai V2-V3 du 2026-12-06).
KWDT=
[ -e /sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog ] && KWDT=1
[ "$KWDT" ] && [ "$MODE" = dry ] && grep -qw legere /var/lib/ztos/veille.on 2>/dev/null && MODE=veille
CHG_MODE=$(echo " $CMDLINE " | sed -n 's/.* zboot\.chg=\([^ ]*\) .*/\1/p')

say() { echo "zboot| veille[$MODE]: $*" > /dev/kmsg 2>/dev/null; }
hex() { printf '0x%08x' "$1"; }

# w32 <adresse> <valeur> <raison> : une écriture du chien de garde du SoC
w32() {
	if [ "$MODE" = dry ]; then
		say "ecrirait $(hex "$1") <- $(hex "$2") : $3"
		return 0
	fi
	devmem "$1" 32 "$2"
	say "ecrit $(hex "$1") <- $(hex "$2") : $3"
}

# chargeur : bus I2C, relance, lecture
bus() {
	b=$(ls -d /sys/bus/platform/devices/15d60000.i2c/i2c-* 2>/dev/null | head -n1)
	echo "${b##*/i2c-}"
}
# qui relance le chien de garde du chargeur dans ce démarrage
relanceur() {
	case "$CHG_MODE" in
	man|reel|afc|on)
		if [ -s /run/zchg.pid ] && kill -0 "$(cat /run/zchg.pid)" 2>/dev/null; then echo zchg
		elif [ "$CHG_MODE" != on ] && [ ! -e /run/zboot.chg-zchg ] && [ ! -e /run/zboot.nopet ]; then echo wdt-pet
		else echo aucun
		fi ;;
	*) if [ -e /run/zboot.nopet ]; then echo aucun; else echo wdt-pet; fi ;;
	esac
}
kick() {	# kick <moment>
	r=$(relanceur)
	if [ "$r" = aucun ]; then
		say "chargeur : pas de relance $1 (personne ne relance : zchg arrete ou /run/zboot.nopet)"
		return 0
	fi
	B=$(bus)
	[ -n "$B" ] || { say "chargeur : pas de bus I2C"; return 0; }
	c=$(i2cget -y "$B" 0x69 0xbd 2>/dev/null) || { say "chargeur : CNFG_06 illisible"; return 0; }
	n=$(( (c & ~3) | 1 ))
	if [ "$MODE" = dry ]; then
		say "chargeur : ecrirait 0x69:0xbd $(printf 0x%02x $((c))) -> $(printf 0x%02x $n) (relance $1, au nom de $r)"
		return 0
	fi
	i2cset -y "$B" 0x69 0xbd "$n" 2>/dev/null &&
		say "chargeur : relance $1 (au nom de $r)" ||
		say "chargeur : relance $1 refusee"
}
dtls() {
	B=$(bus)
	d=$( [ -n "$B" ] && i2cget -y "$B" 0x69 0xb4 2>/dev/null ) || { echo -1; return; }
	echo $((d & 0xf))
}

# tactile off|on : rend toujours 0 (rien ne doit en dépendre)
tactile() {
	if [ "$MODE" = dry ]; then
		say "ecrirait ztouch $1"
		return 0
	fi
	if [ ! -x "$ZTOUCH" ]; then
		say "tactile : $ZTOUCH absent, rien"
		return 0
	fi
	if "$ZTOUCH" "$1" >/dev/null 2>&1; then
		say "tactile : ztouch $1 fait"
	else
		say "tactile : ztouch $1 en echec (code $?)"
	fi
	return 0
}

# wifi off|on : rend toujours 0 (rien ne doit en dépendre)
wifi() {
	case "$1" in
	off)
		[ -e "$WDRV/$WDEV" ] || { say "wifi : brcmfmac pas lie, rien"; return 0; }
		if [ "$MODE" = dry ]; then
			: > "$WLAN"	# comme /run/zveille.wdt : seul fichier écrit
			say "ecrirait wifi unbind ($WDEV)"
			return 0
		fi
		ip link set wlp1s0 down 2>/dev/null
		if timeout 20 sh -c "echo $WDEV > $WDRV/unbind" 2>/dev/null && [ ! -e "$WDRV/$WDEV" ]; then
			: > "$WLAN"
			say "wifi : delie ($WDEV)"
		else
			say "wifi : deliaison en echec (la veille sera sans doute refusee)"
		fi ;;
	on)
		[ -e "$WLAN" ] || return 0	# pas délié en pre : rien à relier
		rm -f "$WLAN"
		if [ "$MODE" = dry ]; then
			say "ecrirait wifi bind ($WDEV)"
			return 0
		fi
		if timeout 30 sh -c "echo $WDEV > $WDRV/bind" 2>/dev/null && [ -e "$WDRV/$WDEV" ]; then
			say "wifi : relie ($WDEV)"
		else
			say "wifi : liaison en echec (Wi-Fi absent jusqu'au redemarrage)"
		fi ;;
	esac
	return 0
}

case "$1" in
pre)
	tactile off
	wifi off
	con=$(devmem $WDT 32); dat=$(devmem $((WDT + 4)) 32)
	if [ "$KWDT" ]; then
		say "pre : chien de garde du SoC au noyau (s3c2410_wdt), rien ici"
	elif [ -s "$ETAT" ]; then
		say "pre : $ETAT deja la (pre sans post ?) ; valeurs gardees : $(cat "$ETAT")"
	elif [ $((con & 0x21)) -ne $((0x21)) ] || [ $((dat)) -eq 0 ]; then
		say "pre : chien de garde du SoC pas celui d'uniLoader (WTCON $(hex "$con"), WTDAT $(hex "$dat")), rien"
	else
		echo "$((con)) $((dat))" > "$ETAT"
		w32 $((WDT + 8)) "$dat" "WTCNT, relance avant la veille (s3c2410wdt_keepalive)"
		w32 $WDT $(( con & ~0x21 )) "WTCON sans ENABLE ni RSTEN (__s3c2410wdt_stop)"
	fi
	kick "avant la veille"
	say "pre $2 : fait"
	;;
post)
	if [ "$KWDT" ]; then
		say "post : chien de garde du SoC au noyau (s3c2410_wdt), rien ici"
	elif [ -s "$ETAT" ]; then
		read -r con dat < "$ETAT"
		w32 $((WDT + 4)) "$dat" "WTDAT (s3c2410wdt_dev_resume)"
		w32 $((WDT + 8)) "$dat" "WTCNT <- WTDAT"
		w32 $WDT "$con" "WTCON, valeur d'avant la veille"
		rm -f "$ETAT"
		[ "$MODE" != dry ] && say "post : WTCON $(hex "$(devmem $WDT 32)"), WTDAT $(hex "$(devmem $((WDT + 4)) 32)")"
	else
		say "post : rien a reprendre pour le chien de garde du SoC"
	fi
	kick "au reveil"
	d=$(dtls)
	case $d in
	-1) say "chargeur : DETAILS_01 illisible" ;;
	11) say "chargeur : chien de garde expire pendant la veille (CHG_DTLS 0x0b) : charge arretee" ;;
	*) say "chargeur : CHG_DTLS $(printf 0x%02x "$d")" ;;
	esac
	tactile on
	wifi on
	say "post $2 : fait"
	;;
*)
	say "appel inconnu : $*"; exit 1 ;;
esac
exit 0
