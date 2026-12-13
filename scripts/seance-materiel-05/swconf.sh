#!/bin/bash
# swconf.sh : SW_CONF de l'USI10 (I2C, bus du S2MPB02 : flash, caméra) et de
# l'USI16 (SPI, hub de capteurs). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-07.
#
#   bash swconf.sh sim    LECTURES-H2A   lectures seules           -> ~/swconf-sim.txt
#   bash swconf.sh ecrire LECTURES-H2A   BOOT d'essai seulement ; liste, « oui »
#                                        tapé, écriture, relecture -> ~/swconf-ecrire.txt
#   bash swconf.sh retour LECTURES-H2A   les valeurs du départ (~/swconf-depart.txt),
#                                        liste, « oui »            -> ~/swconf-retour.txt
#
# Décision de x13alx du 2026-12-07 : l'écriture ne se fait qu'après la liste
# affichée et un « oui » tapé sur le téléphone. Valeurs (règle 11) :
#   mode : usi_v2_mode du DT relevé (releves/06-live.dts l.8928-8935, « i2c » ;
#     l.9025-9032, « spi ») ;
#   codage : I2C 1<<2, SPI 1<<1, UART 1<<0, le mot entier écrit au probe
#     (Samsung k9820 a412cfaf, drivers/soc/samsung/usi_v2.c l.18-20, 33-37,
#     writel(data->mode, data->base)) ;
#   adresses : le même DT, et exynos9820.dts l.2278-2280 et 2374-2376 ;
#   USI_CON (base + 0xc4) <- 0, qui relâche USI_RESET (bit 0), comme Samsung au
#     probe du bus (i2c-exynos5.c l.552-557, spi-s3c64xx.c l.1416-1430).
# Lu au départ (BOOT #73, 2026-12-07) : les deux SW_CONF à 0x00000000.
# Après l'écriture, le pilote du bus I2C, sondé pendant que le bloc était en
# remise à zéro, est délié puis relié (sysfs) : il refait son initialisation.
# Pas celui de SPI17 : le relier reposerait les broches gph0-0..3 pendant que
# le son, déjà chargé, écrit le même registre sans verrou (gph0-6 et 7, bus de
# ses amplis) : c'est ce que la voie D de docs/etudes/gph0-son-hub.md interdit. Fait
# une fois le 2026-12-07, sans dégât (gph0.con relu 0x00002222). Le pilote SPI
# refait son initialisation à chaque réveil d'exécution.
# I2C_CAM2 (2026-12-07, accord de x13alx) : le bus du capteur avant,
# hsi2c@10880000, n'a pas de SW_CONF (ce n'est pas un bloc USI à trois modes)
# mais il a le même USI_CON : lu à 0x1 sur le BOOT #83 (bloc jamais relâché, 0
# interruption, « exynos5-hsi2c 10880000.i2c: tx timeout », identité du
# S5K3J1 « erreur -110 »). Valeurs (règle 11) : releves/06-live.dts
# l.9267-9290, hsi2c@10880000, « samsung,usi-i2c-v2 », status okay ; Samsung
# k9820 a412cfaf, drivers/i2c/busses/i2c-exynos5.c l.211-214 (USI_CON 0xC4,
# USI_RESET) et l.550-557, exynos_usi_init() : writel(USI_RESET, regs +
# USI_CON), soit 0, au probe (l.1226) et au réveil (l.1387). USI_OPTION (0xC8)
# y est défini mais jamais écrit : il n'est pas touché ici (lu à 0x1). Écrit
# seulement si ce BOOT a le bus 10880000.i2c ; puis ce pilote délié et relié.
# Un bus n'est délié et relié que si un de ses registres vient d'être écrit.
# Variables de test : SWCONF_OUI (la réponse), SWCONF_SYS (à la place de /sys).
MODE=${1:-}
case $MODE in sim | ecrire | retour) ;; *) echo "usage : bash swconf.sh sim | ecrire | retour [LECTURES-H2A]" >&2; exit 2 ;; esac
SORTIE=$HOME/swconf-$MODE.txt
DEPART=$HOME/swconf-depart.txt
SYS=${SWCONF_SYS:-/sys}
# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(exec setsid tee "$SORTIE") 2>&1
# R=CONFORME posé seulement à la fin de chaque mode ; ARRET par stop ; un
# signal ou une sortie avant : INTERROMPU (2026-12-11 ; avant : ARRET)
R=INTERROMPU SIGNAL=''
trap 'rc=$?; [ "$R" != INTERROMPU ] || [ -n "$SIGNAL" ] || echo "interrompu : sortie avant la fin (code $rc)"; echo "== resultat : $R"; echo FIN; sync' EXIT
trap 'echo "interrompu : signal INT"; SIGNAL=INT R=INTERROMPU; exit 130' INT
trap 'echo "interrompu : signal TERM"; SIGNAL=TERM R=INTERROMPU; exit 143' TERM
trap 'echo "interrompu : signal HUP"; SIGNAL=HUP R=INTERROMPU; exit 129' HUP
stop() { echo "ARRET $*"; R=ARRET; exit 1; }
echo "== swconf.sh $MODE : $(date '+%F %T')"
# shellcheck disable=SC1090
. "${2:-$HOME/seance-auto/capteurs/lectures-h2a.sh}" || stop "lectures-h2a.sh illisible"
sudo -v || stop "sudo refuse"
accord() {
	local r
	echo "== ACCORD DEMANDE : $*"
	if [ -n "${SWCONF_OUI+x}" ]; then r=$SWCONF_OUI
	else printf '\nTaper oui pour faire ces ecritures (autre chose : arret, rien ecrit) : ' > /dev/tty; read -r r < /dev/tty
		# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
		case $r in oui | non | '') ;; *) echo "reponse : $r"; printf 'Ni oui ni non. Taper oui ou non : ' > /dev/tty; read -r r < /dev/tty ;; esac
	fi
	echo "reponse : $r"
	[ "$r" = oui ] || stop "accord non donne : rien n'est ecrit"
}
# ecrit ADRESSE VALEUR MASQUE : écrit, relit, compare sous le masque
ecrit() {
	sudo devmem "$1" 32 "$2" || stop "ecriture de $1 refusee"
	r "relu" "$1" || stop "$1 illisible apres l'ecriture"
	[ $(( v & $3 )) = $(( $2 & $3 )) ] || stop "$1 relu $v, $2 attendu"
	echo "ecrit $1 <- $2 : relu $v"
}
#        nom   SW_CONF    mode USI_CON    porte PCLK porte IPCLK appareil     pilote
USI="usi10 0x10821038 4 i2c 0x109200c4 0x108020ec 0x108020e8 10920000.i2c exynos5-hsi2c
usi16 0x10821048 2 spi 0x109700c4 0x1080210c 0x10802108 10970000.spi s3c64xx-spi
i2c_cam2 - - i2c 0x108800c4 0x10802048 0x10802044 10880000.i2c exynos5-hsi2c"

porte cmu_peric1.sysreg_pclk 0x10802094 || stop "porte de SYSREG_PERIC1 fermee : rien n'est lu"

if [ "$MODE" = sim ]; then
	while read -r n a m t c _; do
		[ "$a" != - ] || { echo "sim : $n n'a pas de SW_CONF ; comme Samsung, $c (USI_CON) <- 0x0 (USI_RESET relache), si ce BOOT a le bus"; continue; }
		r "$n.sw_conf" "$a" || stop "$n illisible"
		case $((v)) in
		"$m") echo "$n : deja $t, rien a ecrire" ;;
		0) echo "sim : ecrirait $a (SW_CONF de l'$n) : $v -> 0x$m ($t)" ;;
		*) stop "$n : SW_CONF $v, ni 0 ni $t" ;;
		esac
		echo "sim : ensuite, comme Samsung, $c (USI_CON) <- 0x0 (USI_RESET relache)"
	done <<<"$USI"
	echo "aucune ecriture faite"
	R=CONFORME; exit 0
fi

[ -d "$SYS/bus/platform/devices/10920000.i2c" ] && [ -d "$SYS/bus/platform/devices/10970000.spi" ] ||
	stop "ce BOOT n'a pas les bus 10920000.i2c et 10970000.spi : rien n'est ecrit"
# tout est lu avant la moindre écriture ; une porte fermée arrête
L='' D=''
while read -r n a m t c pp pi dev drv; do
	if [ "$a" = - ]; then	# I2C_CAM2 : USI_CON seul, et seulement si ce BOOT a le bus
		[ -d "$SYS/bus/platform/devices/$dev" ] || { echo "$n : pas de $dev sur ce BOOT, rien a faire"; continue; }
		porte "$n.pclk" "$pp" && porte "$n.ipclk" "$pi" || stop "$n : horloge fermee, USI_CON n'est pas lu"
		r "$n.usi_con" "$c" || stop "$n : USI_CON illisible"; u=$v
		D="$D$c=$u
"
		if [ "$MODE" = ecrire ]; then
			[ $((u & 1)) = 0 ] || L="$L$c 0x0 0x1 USI_CON de l'$n : $u -> 0x0 (USI_RESET relache)
"
		else
			d=$(sed -n "s/^$c=//p" "$DEPART" 2>/dev/null | head -n 1)
			[ -z "$d" ] || [ $(( u & 1 )) = $(( d & 1 )) ] || L="$c $d 0x1 USI_CON de l'$n : $u -> $d (depart)
$L"
		fi
		continue
	fi
	porte "$n.pclk" "$pp" && porte "$n.ipclk" "$pi" || stop "$n : horloge fermee, USI_CON n'est pas lu"
	r "$n.sw_conf" "$a" || stop "$n illisible"; s=$v
	r "$n.usi_con" "$c" || stop "$n : USI_CON illisible"; u=$v
	D="$D$a=$s
$c=$u
"
	if [ "$MODE" = ecrire ]; then
		case $((s)) in 0 | "$m") ;; *) stop "$n : SW_CONF $s, ni 0 ni $t" ;; esac
		[ $((s)) = "$m" ] || L="$L$a 0x$m 0x7 SW_CONF de l'$n : $s -> 0x$m ($t)
"
		[ $((u & 1)) = 0 ] || L="$L$c 0x0 0x1 USI_CON de l'$n : $u -> 0x0 (USI_RESET relache)
"
	else
		for x in "$a $s 0x7 SW_CONF" "$c $u 0x1 USI_CON"; do
			set -- $x
			d=$(sed -n "s/^$1=//p" "$DEPART" 2>/dev/null | head -n 1)
			[ -n "$d" ] || continue
			# USI_CON d'abord (le bloc remis en remise à zéro), SW_CONF ensuite
			[ $(( $2 & $3 )) = $(( d & $3 )) ] || L="$(printf '%s %s %s %s de l%s%s : %s -> %s (depart)' "$1" "$d" "$3" "$4" "'" "$n" "$2" "$d")
$L"
		done
	fi
done <<<"$USI"

if [ -z "$L" ]; then
	if [ "$MODE" = ecrire ]; then echo "deja pose : rien a ecrire"; else echo "rien a rendre"; fi
	R=CONFORME; exit 0
fi
if [ "$MODE" = ecrire ] && [ ! -s "$DEPART" ]; then printf '%s' "$D" > "$DEPART"; echo "valeurs du depart gardees : $DEPART"
elif [ "$MODE" = ecrire ]; then	# un registre ajouté depuis (I2C_CAM2) : son départ, une fois
	while IFS='=' read -r a val; do
		[ -z "$a" ] || grep -q "^$a=" "$DEPART" || { echo "$a=$val" >> "$DEPART"; echo "depart ajoute : $a=$val"; }
	done <<<"$D"
fi
echo "-- ecritures prevues, dans cet ordre :"
while read -r a val _ quoi; do [ -z "$a" ] || echo "  $a <- $val   $quoi"; done <<<"$L"
[ "$MODE" != ecrire ] || echo "  puis le pilote exynos5-hsi2c delie et relie pour chaque bus I2C ecrit ; s3c64xx-spi laisse lie (voie D)"
accord "SYSREG_PERIC1 et USI_CON, liste ci-dessus"
while read -r a val masque _; do [ -z "$a" ] || ecrit "$a" "$val" "$masque"; done <<<"$L"
if [ "$MODE" = ecrire ]; then
	while read -r n a _ _ c _ _ dev drv; do
		# seulement un bus dont un registre vient d'être écrit
		case "
$L" in *"
$c "* | *"
$a "*) ;; *) continue ;; esac
		[ "$drv" != s3c64xx-spi ] || { echo "$dev : laisse lie a $drv (voie D : ses broches ne sont pas reposees sous le son)"; continue; }
		p=$SYS/bus/platform/drivers/$drv
		[ -e "$p/$dev" ] || { echo "$dev pas lie a $drv : laisse tel quel"; continue; }
		echo "$dev" | sudo tee "$p/unbind" > /dev/null && echo "$dev" | sudo tee "$p/bind" > /dev/null && [ -e "$p/$dev" ] ||
			stop "$dev : pilote $drv pas relie (voir dmesg)"
		echo "$dev delie puis relie a $drv"
	done <<<"$USI"
fi
R=CONFORME
