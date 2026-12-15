#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/zacpm.py (commandes touch on|off)
#
# zacpm-b1lte : rails du tactile du Galaxy S10 (beyond1lte), LDO19M (tsp_io,
# 1,8 V) et LDO27M (tsp_avdd, 3,0 V) du PMIC S2MPS19, par le firmware APM
# (ACPM). Adapté pour ztOS beyond1lte (étape 6, décision a, 2026-11-21) :
# protocole de zacpm.py réécrit en shell busybox (pas de Python dans
# l'initramfs), limité aux deux registres du tactile, modes de Samsung.
# OÙ IL EST (mis à jour le 2026-12-03) : le MÊME fichier à deux endroits.
#   - dans l'initramfs des BOOT acpmread, acpmon, touchboot et root, en
#     /bin/zacpm-b1lte (build-boot-b1lte.sh) ; ztouch-b1lte (/bin/ztouch),
#     lancé en arrière-plan par pre-usb.sh, l'appelle et peut tourner
#     encore après le switch_root (un processus ouvert y survit) ;
#   - dans l'image ztOS, en /usr/bin/zacpm-b1lte (layer.sh, mode 755 ;
#     build-b1lte-image.sh refuse l'image sans lui ; controle_horloge vérifie
#     qu'il est identique à ce fichier) : ztouch.service, zclock-b1lte et
#     zgov-b1lte (DVFS).
# VERROU /run/zacpm-b1lte.lock commun aux deux : l'initramfs déplace son /run
# dans la nouvelle racine (mount --move, initramfs/init l.219), c'est le même
# tmpfs. Qui le trouve pris attend 5 s au plus (50 x 100 ms), tactile, RTC
# et DVFS, puis abandonne (code 1).
#
#   zacpm-b1lte touch on | touch off | etat
#   zacpm-b1lte rtc [fige | set | mode]
#   zacpm-b1lte dvfs mode | table | etat | set little|mid|big|g3d MHz
#   zacpm-b1lte codec mode | etat | on | off
#
# CODEC (ajout du 2026-12-06, marche M1 de docs/etudes/etude-micro.md) : voir
# « CODEC » plus bas.
# RTC DU PMIC (ajout du 2026-12-03, voie A de docs/etudes/etude-rtc.md, sections 5,
# 6.1 et 8, marche T0 ; décision de x13alx du 2026-12-03) : voir « RTC » plus bas.
# DVFS (ajout du 2026-12-03, voie A de docs/etudes/etude-dvfs.md, marche D0) : voir
# « DVFS » plus bas.
#
# Sources (« l.N » = releves/06-live.dts, hors dépôt ; LineageOS
# android_kernel_samsung_exynos9820, lineage-22.2, commit 5d7843b :
# « h:N » = include/linux/mfd/samsung/s2mps19-regulator.h,
# « rc:N » = drivers/regulator/s2mps19_regulator.c,
# « mh:N » = include/linux/mfd/samsung/s2mps19.h,
# « ts:N » = drivers/input/touchscreen/sec_ts/y771/sec_ts.c ;
# « zp:N » = zacpm.py de beyondx) :
#
# MODE (ligne de commande du noyau) :
#   (défaut, tout ce qui n'est pas read ou on) : SIMULATION. AUCUN accès
#     matériel : ni /dev/mem, ni SRAM, ni mailbox, ni PMIC. Les registres
#     sont supposés éteints avec la tension de Samsung (0x2c, 0x30), ou pris
#     dans ZACPM_SIM_* (test à vide sur PC seulement). Affiche chaque
#     commande ACPM qu'il enverrait.
#   zboot.acpm=read : lit les deux registres par l'ACPM (écrit donc dans la
#     SRAM partagée et la mailbox, mais jamais dans le PMIC) ; les écritures
#     PMIC sont seulement affichées. ACCORD DE MAX REQUIS.
#   zboot.acpm=on : écrit les bits d'allumage. ACCORD DE MAX REQUIS.
#
# ACPM (zp:49-65, 77-84, 203-285) :
#   mailbox 0x15900000, SRAM 0x02039000 + 0x30000, initdata 0x7000
#     (acpm_ipc, l.8712-8718) ; table des canaux : mot 2 de initdata,
#     nombre de canaux AP : mot 6 ; un canal = 18 mots (id, tx_rear 4,
#     tx_front 5, tx_base 6, rx_rear 10, rx_front 11, rx_base 12, q_len 13,
#     q_elem_size 14).
#   canal 2, speedy 0 : s2mps19mfd, l.12103-12104. Type 1 = PMIC.
#   commande : w0 = speedy<<12 | type<<8 | reg, séquence en bits 21:16 ;
#     w1 = fonction (0 lecture, 2 mise à jour) | valeur<<8 | masque<<16 ;
#     réponse : valeur en w1 bits 15:8, code de retour en bits 31:24.
#   envoi : 4 mots dans la file tx, tx_front avancé, INTGR0 (0x08) =
#     (1<<id)<<16 ; réponse : file rx, INTSR1 (0x28), acquittée par
#     INTCR1 (0x20) = 1<<id. Délai 0,6 s, 3 essais.
#
# REGISTRES (seuls autorisés, liste blanche) :
#   0x58 L19CTRL (h:114), LDO19M « tsp_io » (l.12143-12153) :
#     groupe 1 (rc:478) : 700 mV + VSEL x 25 mV (h:204-205) ; 1 800 mV
#     (l.12146-12147) -> VSEL 44 (0x2c).
#     Allumage : bits 7:6 = 10 (regulator-initial-mode 2, l.12150 ;
#     SEC_OPMODE_MIF = 2, mh:58-65 ; rc:93-104, 107-126) -> 0x80.
#   0x60 L27CTRL (h:122), LDO27M « tsp_avdd » (l.12154-12164) :
#     groupe 2 (rc:494) : 1 800 mV + VSEL x 25 mV (h:206-207) ; 3 000 mV
#     (l.12157-12158) -> VSEL 48 (0x30).
#     Allumage : bits 7:6 = 11 (regulator-initial-mode 3, l.12161 ;
#     SEC_OPMODE_ON = 3) -> 0xC0.
#   Extinction : bits 7:6 = 00 (s2m_disable_regmap, rc:129-140).
#   enable bits 7:6, VSEL bits 5:0 (h:217, 220-221). La TENSION N'EST JAMAIS
#   ÉCRITE : si VSEL n'est pas celui de Samsung, rien n'est touché.
#
# SÉQUENCE (sec_ts_power, ts:1668-1720 ; probe ts:2272-2281 ; reprise
# ts:3032-3048) :
#   allumage : tsp_io, 1 ms, tsp_avdd, 70 ms (avant que s6sy761 lise
#   l'événement de fin de démarrage). Extinction : tsp_avdd, 4 ms, tsp_io.
# Chaque écriture est relue ; si l'APM répond une erreur ou si la relecture
# diffère, l'ancienne valeur des bits 7:6 est remise. Si tsp_avdd échoue à
# l'allumage, tsp_io est remis dans son état de départ.
#
# RTC (« et:N » = docs/etudes/etude-rtc.md, section N ; « rtc19.c:N » =
# drivers/rtc/rtc-s2mps19.c du noyau Samsung k9820 a412cfa ; « acpm.py:N » =
# zacpm.py de beyondx b05e159) :
#   bloc RTC du S2MPS19, type ACPM 2 (core19.c:40-42), même canal 2 et
#   speedy 0 : w0 = 0<<12 | 2<<8 | reg (et:2.2, et:9 T0). L'heure est en UTC
#   (et:3), en binaire, 24 h (et:2.2) :
#     0x00 CTRL (bit 0 BCD, bit 1 MODEL24)   0x01 WTSR_SMPL   0x02 UPDATE
#     (bit 0 RUDR, bit 1 WUDR)   0x03 CAPSEL (bits 7:4 à 1 : initialisée)
#     0x04 MSEC   0x05 SEC  0x06 MIN  0x07 HOUR (bit 6 après-midi, bits 4:0
#     heure)  0x08 WEEK (un bit par jour, dimanche = bit 0)  0x09 DAY
#     0x0a MON (1-12)  0x0b YEAR (depuis 2000, bits 6:0) (rtc19.c:85-121).
#   LISTE BLANCHE : lecture de 0x00 à 0x0b seulement ; mise à jour de UPDATE
#   avec valeur = masque = RUDR (0x01) ou WUDR (0x02) seulement (mise à jour
#   MASQUÉE : les autres bits ne bougent pas, acpm.py:315-318) ; 0x05-0x0b
#   avec le masque 0xff (rtc set seulement). JAMAIS CTRL, WTSR_SMPL, CAPSEL,
#   OSCCTRL (0x1a), MSEC ni les alarmes (0x0c-0x19) : refus avant tout accès.
#   RTC PERDUE (rtc19.c:716-717) : CTRL sans MODEL24 ou en BCD, ou CAPSEL
#   sans ses bits 7:4 : arrêt (code 3) avant RUDR et avant toute écriture.
#   rtc       : CTRL à CAPSEL, RUDR (2 ms), MSEC à YEAR, UPDATE relu
#               (rtc19.c:161-191) ; « ZRTC_EPOCH=… » et « ZRTC_RUDR=… »
#               en fin de sortie (lus par zclock-b1lte). L'heure lue est
#               celle de l'INSTANT DU RUDR, pas celle de la fin de la
#               lecture (2026-12-12, 052-horloge : 9 commandes de 130 à
#               330 ms chacune suivent le RUDR) : l'heure du système est
#               prise juste avant et juste après la commande RUDR, et
#               « ZRTC_SYS=… » (seconde du milieu) est donné à zclock-b1lte
#               pour comparer au même instant, avec « ZRTC_SYS_MS=… » (le
#               milieu en ms) : zclock-b1lte demarrage y ajoute le temps
#               écoulé jusqu'au réglage de l'horloge (décision de x13alx du
#               2026-12-12 ; calcul seulement, aucun accès de plus).
#   rtc fige  : la même lecture SANS RUDR : la dernière heure figée ;
#               aucune écriture dans le PMIC, dans aucun mode (et:9 T1).
#   rtc set   : l'heure du système (date -u +%s, refusée hors de 2026-2099),
#               les 7 registres SEC à YEAR puis WUDR (rtc19.c:193-222,
#               acpm.py:327-336), puis relue avec RUDR (écart de 2 s au plus,
#               compté à l'instant du RUDR, comme rtc19.c:257).
#               WUDR AU CHANGEMENT DE SECONDE (2026-12-04, décision de x13alx ;
#               refait le 2026-12-12, 052-horloge) : c'est WUDR qui charge le
#               compteur (rtc19.c:218), et chaque commande ACPM prend 130 à
#               330 ms sur la racine ztOS : écrire les 8 après le changement
#               de seconde chargeait la RTC 2,2 à 2,5 s trop tard (relevé
#               forme-b-052, « WUDR a +2468 ms »). Donc : durée d'une
#               commande mesurée sur les 4 lectures de rtc_etat ; seconde
#               visée = la première qui commence après 7 écritures + une de
#               marge ; SEC à YEAR de cette seconde écrits AVANT elle ;
#               attente de cette seconde ; puis WUDR seul. Écritures finies
#               trop tard, ou réveil de plus de 50 ms en retard : nouvel
#               essai, octets recalculés (3 au plus ; ensuite WUDR n'est PAS
#               envoyé : compteur inchangé, code 1). Il faut date +%s.%N
#               (coreutils, racine ztOS) : sans lui, rien n'est écrit.
#               Mêmes registres, même masque, même ordre (SEC..YEAR puis
#               WUDR) ; seuls le moment de WUDR et la seconde visée changent.
#   rtc mode  : affiche le mode, sans rien lire.
#   MODE de la RTC, À PART de zboot.acpm (celui du tactile, déjà « on » sur
#   l'image root) : « off » si zboot.clock=off ou /etc/ztos/clock.off (rien
#   n'est lu ni écrit, code 4) ; sinon zboot.clock=dry|read|rudr|on sur la
#   ligne de commande du noyau ; sinon /etc/ztos/clock.on, clock.rudr ou
#   clock.read (dans cet ordre) ; sinon dry.
#     dry  : SIMULATION, aucun accès matériel (comme le tactile) ; registres
#            de ZACPM_SIM_RTC (12 octets, 0x00 à 0x0b, vus sans RUDR) et
#            ZACPM_SIM_RTC_NOW (7 octets, le compteur, chargé par RUDR),
#            sinon CTRL 0x02, CAPSEL 0xf0 et l'heure du système. Écritures
#            affichées (« ecrirait »).
#     read : lecture par l'ACPM (SRAM et mailbox, jamais le PMIC) ; RUDR et
#            écritures affichés seulement : l'heure lue est figée (T1).
#     rudr : RUDR réel (seule écriture PMIC : bit 0 de UPDATE, masqué) ;
#            rtc set affiché seulement (T2, T3).
#     on   : en plus, rtc set écrit les 7 registres et WUDR (T4).
#   Verrou partagé avec le tactile (voir « OÙ IL EST »).
#
# Messages en ASCII (console de l'écran sans UTF-8).

SRAM=$((0x02039000))
MBOX=$((0x15900000))
INITDATA=$((0x7000))
INTGR0=$((0x08)) INTCR1=$((0x20)) INTSR1=$((0x28))
MFD_CHANNEL=2 SPEEDY=0 TYPE_PMIC=1 TYPE_RTC=2
TYPE=$TYPE_PMIC
FUNC_READ=0 FUNC_UPDATE=2
EN_MASK=$((0xc0)) VSEL_MASK=$((0x3f))
RTC_UPDATE=2 RUDR=1 WUDR=2
LOCK=/run/zacpm-b1lte.lock
# zrtc-b1lte (module du noyau, canal 2 lui aussi, numéros de séquence 48 à
# 63 : ceux de zacpm sont donc 1 à 47) : pendant une opération, il dit
# « occupe » (paramètre du module, Y). Revue croisée du shell 13, défauts 1
# et 2 (06-s13-pret.md, « Revue du shell 11 »). Protocole, chacun écrit sa
# marque PUIS lit celle de l'autre : zacpm prend le verrou, puis lit occupe ;
# zrtc pose occupe, puis regarde le verrou ; celui qui voit l'autre recule.
ZRTC_OCCUPE=/sys/module/zrtc_b1lte/parameters/occupe
CLOCK_CONF=/etc/ztos

CMDLINE=$(cat /proc/cmdline 2>/dev/null)
MODE=dry
case " $CMDLINE " in
*" zboot.acpm=on "*) MODE=on ;;
*" zboot.acpm=read "*) MODE=read ;;
esac

say() {
	echo "zacpm[$MODE]: $*"
	echo "zboot| zacpm[$MODE]: $*" > /dev/kmsg 2>/dev/null
}
hex() { printf '0x%02x' "$1"; }
hex8() { printf '0x%08x' "$1"; }
# attend_us <microsecondes> : la SEULE attente du script. usleep s'il existe
# (busybox de l'initramfs) ; sinon sleep avec une fraction de seconde
# (coreutils de la racine ztOS, où busybox n'est lié que pour devmem et i2c* :
# corrigé le 2026-12-03, avant quoi toutes les attentes y étaient nulles).
if command -v usleep > /dev/null 2>&1; then ATTENTE=usleep; else ATTENTE=sleep; fi
attend_us() {
	if [ "$ATTENTE" = usleep ]; then usleep "$1"
	else sleep "$(printf '%d.%06d' $(($1 / 1000000)) $(($1 % 1000000)))"
	fi
}
pause() { say "pause $1 ms ($2)"; attend_us $(($1 * 1000)); }

# Liste blanche : reg -> NAME, SUPPLY, VSEL attendu, bits d'allumage.
rail() {
	case $(($1)) in
	88) NAME=LDO19M SUPPLY="tsp_io 1800 mV" VSEL=44 ONB=$((0x80)) ;;	# 0x58
	96) NAME=LDO27M SUPPLY="tsp_avdd 3000 mV" VSEL=48 ONB=$((0xc0)) ;;	# 0x60
	87) NAME=LDO18M SUPPLY="vdd_codec_1p2 1200 mV" VSEL=40 ONB=$((0xc0)) ;;	# 0x57 : voir CODEC
	*) return 1 ;;
	esac
}

# --- simulation (mode dry) : APM et PMIC simulés, aucun accès matériel ---
# ZACPM_SIM_58 / ZACPM_SIM_60 : valeurs de départ (défaut 0x2c / 0x30, rails
# éteints, tensions de Samsung). ZACPM_SIM_RET : code rendu par l'APM aux
# mises à jour (l'écriture est quand même appliquée : pire cas).
# ZACPM_SIM_NOANSWER=1 : l'APM ne répond jamais. Ces variables n'existent pas
# sur le téléphone.
SIM_88=$((${ZACPM_SIM_58:-0x2c}))
SIM_96=$((${ZACPM_SIM_60:-0x30}))
# CODEC (2026-12-06) : LDO17M allumé (0xec : VSEL 44, bits 7:6 = 11, toujours
# allumé chez Samsung), LDO18M éteint avec la tension de Samsung (0x28) ;
# ZACPM_SIM_56 / ZACPM_SIM_57 pour les autres cas (PC seulement)
SIM_86=$((${ZACPM_SIM_56:-0xec}))
SIM_87=$((${ZACPM_SIM_57:-0x28}))
SEQ=0

# --- accès réel (modes read et on) : /dev/mem par devmem de busybox ---
rd() { RV=$(devmem "$(hex8 "$1")" 32 2>/dev/null) && RV=$((RV)); }
wr() { devmem "$(hex8 "$1")" 32 "$(hex8 "$2")"; }
# Garde-fou SRAM : les trois premières pages de la SRAM de l'APM fautent
# (zp:67-69 ; zacpm.py ne la projette qu'à partir de SRAM_MAP_OFF 0x3000,
# zp:80, 193). Tout décalage hors de [0x3000, 0x30000 - 4] est refusé, SANS
# accès devmem ; SRAM_BAD fait abandonner l'échange en cours (acpm_call).
SRAM_LO=$((0x3000)) SRAM_HI=$((0x30000 - 4))
SRAM_BAD=
sram_ok() {	# sram_ok <décalage>
	[ "$1" -ge $SRAM_LO ] && [ "$1" -le $SRAM_HI ] && return 0
	say "decalage SRAM $(hex8 "$1") hors de [$(hex8 $SRAM_LO), $(hex8 $SRAM_HI)] : acces refuse"
	SRAM_BAD=1
	return 1
}
srd() { sram_ok "$1" || return 1; rd $((SRAM + $1)); }
swr() { sram_ok "$1" || return 1; wr $((SRAM + $1)) "$2"; }

find_channel() {
	srd $((INITDATA + 2 * 4)) || return 1; table=$RV
	srd $((INITDATA + 6 * 4)) || return 1; apmax=$RV
	if [ "$apmax" -le 0 ] || [ "$apmax" -ge 32 ] || [ "$table" -lt $((0x3000)) ] || [ "$table" -ge $((0x30000)) ]; then
		say "pas de table de canaux ACPM a initdata $(hex8 $INITDATA) (table $(hex8 "$table"), canaux $apmax) : arret"
		return 1
	fi
	i=0
	while [ $i -lt "$apmax" ]; do
		b=$((table + i * 72))
		srd $b || return 1
		if [ $((RV & 0xff)) -eq $MFD_CHANNEL ]; then
			CH_ID=$MFD_CHANNEL
			srd $((b + 16)) || return 1; TXR=$RV; srd $((b + 20)) || return 1; TXF=$RV
			srd $((b + 24)) || return 1; TXB=$RV; srd $((b + 40)) || return 1; RXR=$RV
			srd $((b + 44)) || return 1; RXF=$RV; srd $((b + 48)) || return 1; RXB=$RV
			srd $((b + 52)) || return 1; QLEN=$RV; srd $((b + 56)) || return 1; QSZ=$RV
			if [ "$QLEN" -lt 2 ] || [ "$QLEN" -gt 256 ] || [ "$QSZ" -lt 16 ] || [ "$QSZ" -gt 256 ]; then
				say "canal $MFD_CHANNEL inutilisable (q_len $QLEN, taille $QSZ) : arret"; return 1
			fi
			# pointeurs et files entières dans la SRAM accessible, avant tout échange
			for p in "TXR $TXR" "TXF $TXF" "RXR $RXR" "RXF $RXF" "TXB $TXB" "RXB $RXB" \
				"fin_TX $((TXB + QSZ * QLEN - 4))" "fin_RX $((RXB + QSZ * QLEN - 4))"; do
				set -- $p
				if [ "$2" -lt $SRAM_LO ] || [ "$2" -gt $SRAM_HI ]; then
					say "canal $MFD_CHANNEL : $1 = $(hex8 "$2") hors de [$(hex8 $SRAM_LO), $(hex8 $SRAM_HI)] : arret"
					return 1
				fi
			done
			return 0
		fi
		i=$((i + 1))
	done
	say "canal $MFD_CHANNEL absent parmi $apmax : arret"; return 1
}

consume_rx() {	# consume_rx <seq attendue, 0 = aucune>
	FOUND=
	srd "$RXF" || return 1; f=$RV; srd "$RXR" || return 1; r=$RV; i=$r
	# indices hors de la file : sinon la boucle ci-dessous ne finit jamais
	if [ "$f" -ge "$QLEN" ] || [ "$r" -ge "$QLEN" ]; then
		say "file rx : indices $r / $f pour q_len $QLEN : arret"; SRAM_BAD=1; return 1
	fi
	while [ "$i" -ne "$f" ]; do
		b=$((RXB + QSZ * i))
		srd $b
		if [ "$1" -ne 0 ] && [ $(((RV >> 16) & 0x3f)) -eq "$1" ]; then srd $((b + 4)); R1=$RV; FOUND=1; fi
		i=$(((i + 1) % QLEN))
	done
	[ "$r" -ne "$f" ] && swr "$RXR" "$f"
	wr $((MBOX + INTCR1)) $((1 << CH_ID))
}

send() {	# send <w0> <w1>
	srd "$TXF" || return 1; f=$RV
	if [ "$f" -ge "$QLEN" ]; then say "file tx : indice $f pour q_len $QLEN : arret"; SRAM_BAD=1; return 1; fi
	n=$(((f + 1) % QLEN)); k=0
	while srd "$TXR" && [ "$RV" -eq "$n" ]; do
		k=$((k + 1)); [ $k -gt 20 ] && return 1; attend_us 1000
	done
	b=$((TXB + QSZ * f))
	swr $b "$1"; swr $((b + 4)) "$2"; swr $((b + 8)) 0; swr $((b + 12)) 0
	swr "$TXF" $n
	wr $((MBOX + INTGR0)) $(((1 << CH_ID) << 16))
}

acpm_call() {	# acpm_call <w0> <w1> : R1 = mot 1 de la réponse
	t=0
	while [ $t -lt 3 ]; do
		consume_rx 0
		[ -n "$SRAM_BAD" ] && return 1
		SEQ=$((SEQ % 47 + 1))
		w0=$((($1 & ~(0x3f << 16)) | (SEQ << 16)))
		if [ -n "$SHOW" ]; then
			if [ $t -gt 0 ]; then e=" (essai $((t + 1)))"; else e=; fi
			say "  ecrit : commande w0=$(hex8 $w0) w1=$(hex8 "$2")$e"
		fi
		if ! send $w0 "$2"; then [ -n "$SRAM_BAD" ] && return 1; attend_us 2000; t=$((t + 1)); continue; fi
		k=0
		while [ $k -lt 600 ]; do
			rd $((MBOX + INTSR1)); p=$((RV & (1 << CH_ID)))
			srd "$RXR"; rr=$RV; srd "$RXF"
			[ -n "$SRAM_BAD" ] && return 1
			if [ $p -eq 0 ] && [ "$rr" -eq "$RV" ]; then attend_us 1000; k=$((k + 1)); continue; fi
			consume_rx $SEQ
			[ -n "$SRAM_BAD" ] && return 1
			[ -n "$FOUND" ] && return 0
			k=$((k + 1))
		done
		t=$((t + 1))
	done
	return 1
}

# rtc_permis <fonction> <reg> <valeur> <masque> : liste blanche de la RTC
# (type 2). Lecture : 0x00 à 0x0b. Mise à jour : UPDATE avec valeur = masque
# = RUDR ou WUDR ; SEC à YEAR (0x05-0x0b) avec le masque 0xff. Rien d'autre.
rtc_permis() {
	pr=$(($2))
	if [ "$1" -eq $FUNC_READ ]; then
		[ $pr -ge 0 ] && [ $pr -le 11 ]
		return
	fi
	[ "$1" -eq $FUNC_UPDATE ] || return 1
	if [ $pr -eq $RTC_UPDATE ]; then
		[ $(($3)) -eq $(($4)) ] && { [ $(($4)) -eq $RUDR ] || [ $(($4)) -eq $WUDR ]; }
		return
	fi
	[ $pr -ge 5 ] && [ $pr -le 11 ] && [ $(($4)) -eq 255 ] && [ $(($3)) -ge 0 ] && [ $(($3)) -le 255 ]
}

# ecrit_reel <reg> <valeur> <masque> : la mise à jour part-elle vraiment ?
# on : oui (après la liste blanche) ; rudr : seulement RUDR sur UPDATE ;
# dry, read : non (affichée, « ecrirait »).
ecrit_reel() {
	case $MODE in
	on) return 0 ;;
	rudr) [ $(($1)) -eq $RTC_UPDATE ] && [ $(($2)) -eq $RUDR ] && [ $(($3)) -eq $RUDR ] ;;
	*) return 1 ;;
	esac
}

# xfer <fonction> <reg> [valeur masque] : XV = valeur lue, XR = code APM.
# Retour 1 : pas de réponse ; 2 : refusé (liste blanche de la RTC).
xfer() {
	v=${3:-0} m=${4:-0}
	if [ "$TYPE" -eq $TYPE_RTC ] && ! rtc_permis "$1" "$2" "$v" "$m"; then
		say "RTC : fonction $1, reg $(hex "$2"), valeur $(hex "$v"), masque $(hex "$m") hors liste blanche : REFUSE, aucun acces"
		return 2
	fi
	w0=$(((SPEEDY & 0xf) << 12 | (TYPE & 0xf) << 8 | ($2 & 0xff)))
	w1=$((($1 & 0xff) | (v & 0xff) << 8 | (m & 0xff) << 16))
	XV=0 XR=0 SHOW= REEL=
	if [ "$1" -eq $FUNC_UPDATE ]; then
		if ! ecrit_reel "$2" "$v" "$m"; then
			say "  ecrirait : commande w0=$(hex8 $(((SEQ % 47 + 1) << 16 | w0))) w1=$(hex8 $w1) (reg $(hex "$2"), valeur $(hex "$v"), masque $(hex "$m"))"
		else
			# écriture réelle : affichée par acpm_call, une fois le numéro
			# de séquence connu (bits 21:16 de w0), à chaque essai
			SHOW=1 REEL=1
		fi
	fi
	case $MODE in
	dry)
		SEQ=$((SEQ % 47 + 1))
		[ "${ZACPM_SIM_NOANSWER:-}" = 1 ] && return 1
		if [ "$TYPE" -eq $TYPE_RTC ]; then sim_rtc "$1" "$2" "$v" "$m"; return 0; fi
		eval "cur=\$SIM_$(($2))"
		if [ "$1" -eq $FUNC_UPDATE ]; then
			eval "SIM_$(($2))=$(((cur & ~m) | (v & m)))"
			XR=$((${ZACPM_SIM_RET:-0}))
		else
			XV=$cur
		fi
		return 0 ;;
	esac
	[ "$1" -eq $FUNC_UPDATE ] && [ -z "$REEL" ] && return 0	# affichée seulement
	acpm_call $w0 $w1 || return 1
	XV=$(((R1 >> 8) & 0xff)) XR=$(((R1 >> 24) & 0xff))
}

# rdreg <reg> : RG = valeur ; 1 si pas de réponse ou erreur APM
rdreg() {
	xfer $FUNC_READ "$1" || { say "$NAME : pas de reponse de l'APM (lecture $(hex "$1"))"; return 1; }
	[ "$XR" -eq 0 ] || { say "$NAME : l'APM rend $XR a la lecture de $(hex "$1")"; return 1; }
	RG=$XV
}

# set_enable <reg> <1|0> : PREV = valeur avant
set_enable() {
	rail "$1" || { say "registre $(hex "$1") hors liste blanche : refuse"; return 1; }
	rdreg "$1" || return 1
	old=$RG PREV=$RG
	say "$NAME ($(hex "$1"), $SUPPLY) : lu $(hex "$old") (vsel $((old & VSEL_MASK)), bits 7:6 = $(((old >> 6) & 3)))"
	if [ $((old & VSEL_MASK)) -ne "$VSEL" ]; then
		say "$NAME : vsel $((old & VSEL_MASK)), Samsung $VSEL : RIEN N'EST ECRIT"
		return 1
	fi
	if [ "$2" = 1 ]; then bits=$ONB; else bits=0; fi
	want=$(((old & ~EN_MASK) | bits))
	if [ "$old" -eq "$want" ]; then
		say "$NAME : deja $(hex "$old"), aucune commande"
		return 0
	fi
	# valeur = bits 7:6 seulement, masque 0xC0, comme zp:305
	if ! xfer $FUNC_UPDATE "$1" $((want & EN_MASK)) $EN_MASK; then
		say "$NAME : pas de reponse de l'APM a l'ecriture : arret (etat inconnu, relire avec etat)"
		return 1
	fi
	ret=$XR
	if [ "$MODE" = read ]; then
		say "$NAME : $(hex "$old") -> $(hex "$want") (non ecrit, mode read)"
		return 0
	fi
	rdreg "$1" || return 1
	new=$RG
	if [ "$ret" -ne 0 ] || [ "$new" -ne "$want" ]; then
		say "$NAME : l'APM rend $ret, relu $(hex "$new"), attendu $(hex "$want") : retour a $(hex "$old")"
		restore "$1" "$old"
		return 1
	fi
	if [ "$MODE" = dry ]; then
		say "$NAME : $(hex "$old") -> $(hex "$want") (simulation, relu $(hex "$new"))"
	else
		say "$NAME : $(hex "$old") -> $(hex "$want") (relu $(hex "$new"))"
	fi
}

restore() {	# restore <reg> <ancienne valeur>
	rail "$1" || return 1
	xfer $FUNC_UPDATE "$1" $(($2 & EN_MASK)) $EN_MASK || { say "$NAME : pas de reponse au retour arriere"; return 1; }
	r=$XR
	rdreg "$1" || return 1
	say "$NAME : retour arriere, APM $r, relu $(hex "$RG") (avant : $(hex "$2"))"
}

# ======================================================================
# DVFS (ajout du 2026-12-03 : voie A de docs/etudes/etude-dvfs.md, marche D0,
# simulation). Requête de fréquence des trois grappes et du G3D par l'APM.
#
#   zacpm-b1lte dvfs mode                  le mode DVFS (dry, read, on, off)
#   zacpm-b1lte dvfs table                 fvmap : niveaux, init, niveaux permis
#   zacpm-b1lte dvfs etat                  fréquence actuelle, lue sur les PLL
#   zacpm-b1lte dvfs set <grappe> <MHz>    requête FREQ_REQ, puis relecture du PLL
#   grappe : little (cpucl0, domaine 2), mid (cpucl1, 3), big (cpucl2, 4),
#   g3d (10). Aucun autre domaine.
#
# Sources (« ed:N » = docs/etudes/etude-dvfs.md, section N ; « adv.c:N »,
# « adv.h:N », « fvmap.h:N », « sfr.c:N » = noyau Samsung k9820 a412cfa,
# voir ed « Sources » ; « acpm.py:N » = kernel/beyondx/zacpm.py de beyondx
# b05e159 ; « l.N » = releves/06-live.dts) :
#   commande : 4 mots {domaine, kHz, FREQ_REQ 0, 0} (adv.c:33-36), sur le
#     canal 0 (clock-controller@1a240000, l.7578-7582 ; acpm.py:56-61) ;
#     numéro de séquence en bits 21:16 du mot 0 (le domaine, <= 14, tient
#     dans les bits bas). acpm_call envoie toujours 0 dans les mots 2 et 3 :
#     seule FREQ_REQ (0) peut partir. JAMAIS SET_INIT_FREQ (a bloqué l'APM
#     de beyondx, acpm.py:87-89), MARGIN_REQ (tension) ni FREQ_GET (cassée
#     sur le 9820, ed 2.2 point 5) : aucune n'existe ici.
#   L'APM choisit la tension (table ASV de la puce) : AUCUNE TENSION N'EST
#     ENVOYÉE.
#   fvmap (lecture seule, aucun message) : SRAM + 0x1ec00 + 0xa400 = 0x29000
#     (ed 2.3 ; acpm.py:90-94, 339-354) ; en-tête de 24 octets par domaine
#     (fvmap.h:7-21) : num_of_lv octet 1, init_lv octet 8, o_ratevolt
#     octets 20-21 ; couples {kHz, µV} à 0x29000 + o_ratevolt, du plus haut
#     au plus bas.
#   PLL (lecture seule, devmem à deux arguments ; ed 3.2, sfr.c) :
#     little PLL_CON0_PLL_CPUCL0 0x1d020160, ou PLL_CON0_APLL_CPUCL0
#     0x1d020100 si le bit 0 de MUX_PLL_CPUCL0 0x1d021008 vaut 1 ; mid
#     0x1d030120 ; big 0x1d120120 ; g3d PLL_G3D 0x1a240140. Bit 31 = PLL en
#     marche ; f = 26 MHz x M / P / 2^S (M 25:16, P 13:8, S 2:0). Les blocs
#     des grappes sont lus grappes allumées (ni CPD ni hotplug, ed 3.2).
#   BIG n'utilise pas le HIU (ed 2.4) : jamais au-delà de 2 080 MHz.
#
# LISTE BLANCHE : grappe connue ; niveau présent dans la fvmap ; entre le
# plancher et le plafond (ed 5.4) :
#   grappe  plancher  plafond (défaut)        plafond maximal
#   little  442 MHz   1 053 (niveau S-Boot)   1 950 (max-freq, l.13209)
#   mid     507 MHz   1 222 (niveau S-Boot)   2 210 (zgov de beyondx)
#   big     520 MHz   1 378 (niveau S-Boot)   2 080 (max-freq, seuil du HIU)
#   g3d     156 MHz     572 (décision 2 GPU)    702 (gpu_max_clock, après G10b)
# Le plafond se relève, grappe par grappe, par $DV_CONF/dvfs.plafonds
# (lignes « grappe MHz », marche D5, accord exprès de x13alx) ; une valeur
# au-delà du plafond maximal est refusée (le défaut reste).
#
# MODE DVFS (propre à la DVFS : zboot.acpm=on, mis par le profil root pour
# le tactile, n'est PAS hérité ; ed 5.3) :
#   off  : « zboot.dvfs=off » ou $DV_CONF/dvfs.off (l'emporte toujours) :
#          rien n'est lu ni envoyé ;
#   on   : « zboot.dvfs=on » ou $DV_CONF/dvfs.on : requêtes envoyées
#          (marches D3 et G9, ACCORD EXPRÈS DE MAX) ;
#   read : « zboot.dvfs=read » ou $DV_CONF/dvfs.read : fvmap et PLL lus
#          (lecture seule, marches D1 et G4, ACCORD DE MAX) ; les requêtes
#          sont seulement affichées ;
#   dry  : (défaut) AUCUN accès matériel : fvmap et PLL simulés, requêtes
#          affichées. ZACPM_DVFS_DRY=1 (zgov-b1lte en simulation) force dry ;
#          cette variable ne peut que baisser le mode.
#   La ligne de commande passe avant les fichiers.
# Simulation (PC seulement) : ZACPM_SIM_FV_<grappe> = « kHz:µV ... » du plus
# haut au plus bas (défaut : table d'essai plus bas), ZACPM_SIM_INIT_<grappe>
# (kHz, défaut : le niveau de S-Boot), ZACPM_SIM_PLL_<grappe> (valeur brute du
# PLL), ZACPM_SIM_PLL_FIGE=1 (le PLL ne suit pas la requête).
#
# Codes de retour de dvfs : 0 fait ; 1 APM ou SRAM (pas de canal, pas de
# réponse, verrou) ; 2 refusé (usage, liste blanche, fvmap illisible) ;
# 3 le PLL ne confirme pas la requête ; 4 DVFS coupée (off).
# ======================================================================
DV_CONF=/etc/ztos
DV_CHANNEL=0 DV_FREQ_REQ=0
DV_FVMAP=$((0x1ec00 + 0xa400))

dvfs_mode() {
	if [ -e "$DV_CONF/dvfs.off" ]; then echo off; return; fi
	case " $CMDLINE " in
	*" zboot.dvfs=off "*) echo off; return ;;
	esac
	if [ "${ZACPM_DVFS_DRY:-}" = 1 ]; then echo dry; return; fi
	case " $CMDLINE " in
	*" zboot.dvfs=on "*) echo on ;;
	*" zboot.dvfs=read "*) echo read ;;
	*" zboot.dvfs=dry "*) echo dry ;;
	*)
		if [ -e "$DV_CONF/dvfs.on" ]; then echo on
		elif [ -e "$DV_CONF/dvfs.read" ]; then echo read
		else echo dry
		fi ;;
	esac
}

# dv_grappe <nom> : DID, DNOM, PLANCHER, PLAFOND, PLAFMAX, SBOOT (kHz), PLL_*
dv_grappe() {
	case $1 in
	little) DID=2 DNOM=cpucl0 PLANCHER=442000 SBOOT=1053000 PLAFOND=1053000 PLAFMAX=1950000
		PLL_REG=$((0x1d020160)) PLL_MUX=$((0x1d021008)) PLL_ALT=$((0x1d020100)) ;;
	mid) DID=3 DNOM=cpucl1 PLANCHER=507000 SBOOT=1222000 PLAFOND=1222000 PLAFMAX=2210000
		PLL_REG=$((0x1d030120)) PLL_MUX= PLL_ALT= ;;
	big) DID=4 DNOM=cpucl2 PLANCHER=520000 SBOOT=1378000 PLAFOND=1378000 PLAFMAX=2080000
		PLL_REG=$((0x1d120120)) PLL_MUX= PLL_ALT= ;;
	g3d) DID=10 DNOM=g3d PLANCHER=156000 SBOOT=156000 PLAFOND=572000 PLAFMAX=702000
		PLL_REG=$((0x1a240140)) PLL_MUX= PLL_ALT= ;;
	*) return 1 ;;
	esac
	# plafond relevé par dvfs.plafonds, jamais au-delà de PLAFMAX
	[ -f "$DV_CONF/dvfs.plafonds" ] || return 0
	dv_p=$(awk -v g="$1" '$1 == g { v = $2 } END { print v }' "$DV_CONF/dvfs.plafonds" 2>/dev/null)
	[ -n "$dv_p" ] || return 0
	case $dv_p in *[!0-9]*) dv_p=-1 ;; esac
	if [ "$dv_p" -lt 0 ] || [ $((dv_p * 1000)) -gt $PLAFMAX ] || [ $((dv_p * 1000)) -lt $PLANCHER ]; then
		say "$1 : plafond $dv_p de $DV_CONF/dvfs.plafonds hors de [$((PLANCHER / 1000)), $((PLAFMAX / 1000))] MHz : refuse, plafond $((PLAFOND / 1000)) MHz"
	else
		PLAFOND=$((dv_p * 1000))
	fi
}

# Table d'essai de la simulation (dry) : fréquences du 9820 pour g3d
# (gpu_dvfs_table, l.6988) ; pour les grappes, valeurs D'ESSAI autour des
# bornes connues (plancher, niveau de S-Boot, max-freq) : la vraie liste est
# celle de la fvmap de NOTRE puce (marche D1). Tensions inventées.
dv_sim_table() {
	case $1 in
	little) echo "1950000 1846000 1742000 1586000 1456000 1352000 1248000 1144000 1053000 949000 832000 715000 598000 442000" ;;
	mid) echo "2400000 2314000 2210000 2080000 1976000 1872000 1768000 1664000 1560000 1352000 1222000 1144000 1040000 936000 832000 728000 624000 507000" ;;
	big) echo "2730000 2600000 2496000 2314000 2210000 2080000 1976000 1872000 1768000 1664000 1560000 1378000 1248000 1144000 1040000 936000 832000 728000 520000" ;;
	g3d) echo "702000 650000 572000 433000 377000 325000 260000 200000 156000" ;;
	esac
}

# dv_fvmap <grappe> : FV_LV = « kHz:µV ... » (du plus haut au plus bas),
# FV_INIT = kHz du niveau init, FV_SRC. Lecture seule. 1 si illisible.
dv_fvmap() {
	FV_LV= FV_INIT=
	if [ "$DVM" = dry ]; then
		FV_SRC="SIMULEE (valeurs d'essai)"
		eval "FV_LV=\${ZACPM_SIM_FV_$1:-}"
		if [ -z "$FV_LV" ]; then
			for k in $(dv_sim_table "$1"); do FV_LV="$FV_LV $k:$((500000 + k / 4000 * 250))"; done
		fi
		eval "FV_INIT=\${ZACPM_SIM_INIT_$1:-$SBOOT}"
		return 0
	fi
	FV_SRC="lue dans la SRAM de l'APM ($(hex8 $((SRAM + DV_FVMAP + 24 * DID))))"
	h=$((DV_FVMAP + 24 * DID))
	srd $h || return 1; nlv=$(((RV >> 8) & 0xff))
	srd $((h + 8)) || return 1; ilv=$((RV & 0xff))
	srd $((h + 20)) || return 1; orv=$((RV & 0xffff))
	if [ "$nlv" -lt 1 ] || [ "$nlv" -gt 32 ] || [ "$ilv" -ge "$nlv" ] || [ $((orv & 3)) -ne 0 ]; then
		say "$1 : en-tete de fvmap illisible (niveaux $nlv, init $ilv, o_ratevolt $(hex8 $orv)) : arret"
		return 1
	fi
	k=0 prev=0
	while [ $k -lt "$nlv" ]; do
		srd $((DV_FVMAP + orv + 8 * k)) || return 1; f=$RV
		srd $((DV_FVMAP + orv + 8 * k + 4)) || return 1; u=$RV
		if [ "$f" -le 0 ] || { [ $k -gt 0 ] && [ "$f" -ge "$prev" ]; } || [ "$u" -lt 300000 ] || [ "$u" -gt 1500000 ]; then
			say "$1 : niveau $k de la fvmap incoherent ($f kHz, $u uV) : arret"
			return 1
		fi
		FV_LV="$FV_LV $f:$u"
		[ $k -eq "$ilv" ] && FV_INIT=$f
		prev=$f k=$((k + 1))
	done
}

# dv_permis : PERMIS = niveaux de la fvmap entre PLANCHER et PLAFOND, en kHz,
# du plus bas au plus haut
dv_permis() {
	PERMIS=
	for c in $FV_LV; do
		f=${c%%:*}
		[ "$f" -ge $PLANCHER ] && [ "$f" -le $PLAFOND ] && PERMIS="$f $PERMIS"
	done
	PERMIS=${PERMIS% }
}

# dv_pll_khz <valeur brute> : PLL_KHZ (0 si arrêté ou illisible)
dv_pll_khz() {
	PLL_KHZ=0
	[ $((($1 >> 31) & 1)) -eq 1 ] || return 0
	pm=$((($1 >> 16) & 0x3ff)) pp=$((($1 >> 8) & 0x3f)) ps=$(($1 & 7))
	[ "$pp" -gt 0 ] && PLL_KHZ=$((26000 * pm / (pp << ps)))
}

# dv_sim_code <kHz> : une valeur de PLL_CON0 qui donne kHz (simulation)
dv_sim_code() {
	pp=1
	while [ $pp -le 8 ]; do
		if [ $(($1 * pp % 26000)) -eq 0 ]; then echo $(((1 << 31) | ($1 * pp / 26000) << 16 | pp << 8)); return; fi
		pp=$((pp + 1))
	done
	echo 0
}

# dv_lit_pll <grappe> : PLL_KHZ, PLL_TXT. dry : simulé ; read, on : devmem
# à deux arguments (lecture).
dv_lit_pll() {
	if [ "$DVM" = dry ]; then
		eval "v=\${SIMPLL_$1:-}"
		if [ -z "$v" ]; then
			eval "v=\${ZACPM_SIM_PLL_$1:-}"
			# g3d : la valeur lue sur notre S10 (journal, « ztOS 0.4 installé »)
			[ -n "$v" ] || { [ "$1" = g3d ] && v=0x80600412; }
			[ -n "$v" ] || v=$(dv_sim_code $SBOOT)
			v=$((v)); eval "SIMPLL_$1=$v"
		fi
		a=$PLL_REG src=PLL
	else
		a=$PLL_REG src=PLL
		if [ -n "$PLL_MUX" ]; then
			rd "$PLL_MUX" || return 1
			if [ $((RV & 1)) -eq 1 ]; then a=$PLL_ALT src=APLL; fi
		fi
		rd "$a" || return 1; v=$RV
	fi
	dv_pll_khz "$v"
	PLL_TXT="$src $(hex8 "$a") = $(hex8 "$v") : M=$((($v >> 16) & 0x3ff)) P=$((($v >> 8) & 0x3f)) S=$(($v & 7)), $((PLL_KHZ / 1000)) MHz"
}

dv_table() {	# dv_table <grappe>
	dv_grappe "$1"
	dv_fvmap "$1" || return 2
	dv_permis
	n=0 lv=
	for c in $FV_LV; do n=$((n + 1)); lv="$lv $((${c%%:*} / 1000))/$((${c#*:} / 1000))"; done
	say "$1 ($DNOM, domaine $DID) : fvmap $FV_SRC, $n niveaux (MHz/mV) :$lv"
	if [ "$FV_INIT" != "$SBOOT" ]; then
		say "$1 : ATTENTION niveau init $((FV_INIT / 1000)) MHz, attendu $((SBOOT / 1000)) MHz (ed 3.1) : ARRET des marches (ed D1 point 3)"
	fi
	say "$1 : plancher $((PLANCHER / 1000)), plafond $((PLAFOND / 1000)) MHz (maximal $((PLAFMAX / 1000)))"
	echo "INIT $1 $((FV_INIT / 1000))"
	pl=
	for f in $PERMIS; do pl="$pl $((f / 1000))"; done
	echo "PERMIS $1$pl"
	[ -n "$PERMIS" ] || { say "$1 : aucun niveau permis"; return 2; }
}

dv_etat() {	# dv_etat <grappe>
	dv_grappe "$1"
	dv_lit_pll "$1" || return 1
	say "$1 : $PLL_TXT"
	echo "FREQ $1 $((PLL_KHZ / 1000))"
}

dv_set() {	# dv_set <grappe> <MHz>
	case $2 in ''|*[!0-9]*) say "frequence « $2 » illisible : refuse"; return 2 ;; esac
	if [ "$2" -gt 100000 ]; then say "frequence $2 MHz : refuse"; return 2; fi
	dv_grappe "$1"
	khz=$(($2 * 1000))
	dv_fvmap "$1" || return 2
	dv_permis
	dans=
	for c in $FV_LV; do [ "${c%%:*}" -eq $khz ] && dans=1; done
	pl=
	for f in $PERMIS; do pl="$pl $((f / 1000))"; done
	if [ -z "$dans" ]; then say "$1 $2 MHz : pas un niveau de la fvmap : REFUSE (permis :$pl)"; return 2; fi
	if [ $khz -lt $PLANCHER ] || [ $khz -gt $PLAFOND ]; then
		say "$1 $2 MHz : hors de [$((PLANCHER / 1000)), $((PLAFOND / 1000))] MHz : REFUSE (permis :$pl)"
		return 2
	fi
	dv_lit_pll "$1" || return 1
	avant=$PLL_KHZ
	say "$1 : avant $PLL_TXT"
	# {domaine, kHz, FREQ_REQ 0, 0} (adv.c:33-36), séquence en bits 21:16
	case $DVM in
	dry|read)
		say "  enverrait : commande w0=$(hex8 $(((SEQ % 47 + 1) << 16 | DID))) w1=$(hex8 $khz) w2=$(hex8 $DV_FREQ_REQ) w3=0x00000000 (canal $DV_CHANNEL, $DNOM, $2 MHz, FREQ_REQ)"
		SEQ=$((SEQ % 47 + 1))
		if [ "$DVM" = read ]; then say "$1 : mode read : rien n'est envoye"; echo "DEMANDE $1 $2 non-envoyee"; return 0; fi
		[ "${ZACPM_SIM_PLL_FIGE:-}" = 1 ] || eval "SIMPLL_$1=$(dv_sim_code $khz)" ;;
	on)
		SHOW=1
		if ! acpm_call $DID $khz; then
			say "$1 $2 MHz : pas de reponse de l'APM : arret (relire avec dvfs etat)"
			return 1
		fi
		say "$1 : reponse de l'APM, mot 1 = $(hex8 "$R1")"
		attend_us 1000 ;;
	esac
	dv_lit_pll "$1" || return 1
	ecart=$((PLL_KHZ - khz)); [ $ecart -lt 0 ] && ecart=$((-ecart))
	if [ $((ecart * 100)) -gt $khz ]; then
		say "$1 : apres $PLL_TXT : le PLL NE CONFIRME PAS $2 MHz (avant $((avant / 1000)) MHz)"
		return 3
	fi
	if [ "$DVM" = dry ]; then say "$1 : $((avant / 1000)) -> $2 MHz (simulation, PLL simule $((PLL_KHZ / 1000)) MHz)"
	else say "$1 : $((avant / 1000)) -> $2 MHz (PLL relu $((PLL_KHZ / 1000)) MHz)"; fi
	echo "DEMANDE $1 $2 ok"
}

dvfs_main() {	# dvfs_main <commande> [arguments]
	case "$1 $#" in
	"mode 1"|"table 1"|"etat 1"|"set 3") ;;
	*) echo "usage : zacpm-b1lte dvfs mode | table | etat | set little|mid|big|g3d MHz" >&2; return 2 ;;
	esac
	DVM=$(dvfs_mode) MODE=dvfs-$DVM
	[ "$1" = mode ] && { echo "$DVM"; return 0; }
	if [ "$DVM" = off ]; then
		say "DVFS coupee (zboot.dvfs=off ou $DV_CONF/dvfs.off) : rien n'est lu ni envoye"
		return 4
	fi
	if [ "$1" = set ] && ! dv_grappe "$2"; then
		say "grappe « $2 » hors liste blanche (little, mid, big, g3d) : REFUSE"
		return 2
	fi
	prend_verrou	# commun à touch et rtc : 5 s au plus, puis exit 1
	case $DVM in
	dry) say "DVFS SIMULATION : aucun acces materiel (ni /dev/mem, ni APM) ; fvmap et PLL simules" ;;
	read) say "DVFS LECTURE : fvmap et PLL lus ; aucune requete envoyee a l'APM" ;;
	on) say "DVFS ECRITURE : requetes FREQ_REQ sur le canal $DV_CHANNEL (liste blanche)" ;;
	esac
	case $1 in
	table) rc=0; for g in little mid big g3d; do dv_table $g || rc=$?; done; return $rc ;;
	etat) for g in little mid big g3d; do dv_etat $g || return 1; done ;;
	set)
		if [ "$DVM" = on ]; then
			# find_channel cherche le canal $MFD_CHANNEL : ici, celui de la DVFS
			MFD_CHANNEL=$DV_CHANNEL
			find_channel || return 1
		fi
		dv_set "$2" "$3" ;;
	esac
}

etat() {
	for reg in 0x58 0x60; do
		rail $reg; rdreg $reg || return 1
		say "$NAME ($reg, $SUPPLY) = $(hex "$RG") : vsel $((RG & VSEL_MASK)) (Samsung $VSEL), bits 7:6 = $(((RG >> 6) & 3))"
	done
}

# --- RTC (type 2) ---

# jours <année> <mois> <jour> : JOURS = jours depuis le 1970-01-01 (calendrier
# grégorien, algorithme « days_from_civil » de H. Hinnant)
jours() {
	jy=$1 jm=$2
	[ "$jm" -le 2 ] && jy=$((jy - 1))
	je=$((jy / 400)); jo=$((jy - je * 400))
	if [ "$jm" -gt 2 ]; then jm=$((jm - 3)); else jm=$((jm + 9)); fi
	jd=$(((153 * jm + 2) / 5 + $3 - 1))
	JOURS=$((je * 146097 + jo * 365 + jo / 4 - jo / 100 + jd - 719468))
}
# civil <jours> : CY CM CD (inverse de jours), CW = jour de la semaine (0 = dimanche)
civil() {
	cz=$(($1 + 719468)); ce=$((cz / 146097)); co=$((cz - ce * 146097))
	cy=$(((co - co / 1460 + co / 36524 - co / 146096) / 365))
	cj=$((co - (365 * cy + cy / 4 - cy / 100))); cp=$(((5 * cj + 2) / 153))
	CD=$((cj - (153 * cp + 2) / 5 + 1))
	if [ $cp -lt 10 ]; then CM=$((cp + 3)); else CM=$((cp - 9)); fi
	CY=$((cy + ce * 400)); [ $CM -le 2 ] && CY=$((CY + 1))
	CW=$((($1 % 7 + 11) % 7))
}
# rtc_code <epoch> : E_5 à E_11, les octets de SEC à YEAR (s2m_tm_to_data,
# rtc19.c:99-121 : 24 h, bit 6 à partir de 12 h, un bit par jour)
rtc_code() {
	civil $(($1 / 86400)); s=$(($1 % 86400))
	E_5=$((s % 60)) E_6=$((s / 60 % 60)) E_7=$((s / 3600))
	[ $E_7 -ge 12 ] && E_7=$((E_7 | 0x40))
	E_8=$((1 << CW)) E_9=$CD E_10=$CM E_11=$((CY - 2000))
}
# rtc_decode <sec> <min> <hour> <week> <day> <mon> <year> : D_EPOCH et D_UTC,
# masques de s2m_data_to_tm (rtc19.c:85-97) ; 1 si un champ est hors limites
# (jour absent du mois compris)
rtc_decode() {
	ds=$(($1 & 0x7f)) dm=$(($2 & 0x7f)) dh=$(($3 & 0x1f))
	dj=$(($5 & 0x1f)) dn=$(($6 & 0x0f)) da=$((2000 + ($7 & 0x7f)))
	D_UTC=$(printf '%04d-%02d-%02d %02d:%02d:%02d' $da $dn $dj $dh $dm $ds)
	[ $ds -le 59 ] && [ $dm -le 59 ] && [ $dh -le 23 ] && [ $dn -ge 1 ] && [ $dn -le 12 ] && [ $dj -ge 1 ] || return 1
	jours $da $dn $dj
	civil $JOURS
	[ $CY -eq $da ] && [ $CM -eq $dn ] && [ $CD -eq $dj ] || return 1
	D_EPOCH=$((JOURS * 86400 + dh * 3600 + dm * 60 + ds))
}

# Mode de la RTC (voir l'en-tête) : off > ligne de commande > fichiers > dry
clock_mode() {
	if [ -e "$CLOCK_CONF/clock.off" ]; then echo off; return; fi
	case " $CMDLINE " in
	*" zboot.clock=off "*) echo off ;;
	*" zboot.clock=on "*) echo on ;;
	*" zboot.clock=rudr "*) echo rudr ;;
	*" zboot.clock=read "*) echo read ;;
	*" zboot.clock=dry "*) echo dry ;;
	*)
		if [ -e "$CLOCK_CONF/clock.on" ]; then echo on
		elif [ -e "$CLOCK_CONF/clock.rudr" ]; then echo rudr
		elif [ -e "$CLOCK_CONF/clock.read" ]; then echo read
		else echo dry
		fi ;;
	esac
}

# Simulation de la RTC (mode dry) : SIMR_n = registres vus par l'APM,
# SIMC_5 à SIMC_11 = le compteur qui tourne. RUDR copie le compteur dans les
# registres, WUDR les registres dans le compteur ; les deux bits retombent
# seuls (rtc19.c:224-228).
sim_rtc_init() {
	rtc_code "$(date -u +%s)"
	set -- ${ZACPM_SIM_RTC:-0x02 0x00 0x00 0xf0 0x00 $E_5 $E_6 $E_7 $E_8 $E_9 $E_10 $E_11}
	si=0
	for sv; do eval "SIMR_$si=$((sv))"; si=$((si + 1)); done
	[ $si -eq 12 ] || { say "ZACPM_SIM_RTC : 12 octets attendus, $si donnes"; return 1; }
	set -- ${ZACPM_SIM_RTC_NOW:-$SIMR_5 $SIMR_6 $SIMR_7 $SIMR_8 $SIMR_9 $SIMR_10 $SIMR_11}
	si=5
	for sv; do eval "SIMC_$si=$((sv))"; si=$((si + 1)); done
	[ $si -eq 12 ] || { say "ZACPM_SIM_RTC_NOW : 7 octets attendus, $((si - 5)) donnes"; return 1; }
}
sim_rtc() {	# sim_rtc <fonction> <reg> <valeur> <masque>
	eval "cur=\$SIMR_$(($2))"
	if [ "$1" -ne $FUNC_UPDATE ]; then XV=$cur; return 0; fi
	XR=$((${ZACPM_SIM_RET:-0}))
	sn=$(((cur & ~$4) | ($3 & $4)))
	if [ $(($2)) -eq $RTC_UPDATE ]; then
		si=5
		while [ $si -le 11 ]; do
			[ $((sn & RUDR)) -ne 0 ] && eval "SIMR_$si=\$SIMC_$si"
			[ $((sn & WUDR)) -ne 0 ] && eval "SIMC_$si=\$SIMR_$si"
			si=$((si + 1))
		done
		sn=$((sn & ~(RUDR | WUDR)))
	fi
	eval "SIMR_$(($2))=$sn"
}

# rtc_rd <reg> : RG ; 1 pas de réponse ou erreur APM, 2 refusé
rtc_rd() {
	xfer $FUNC_READ "$1"; xr=$?
	[ $xr -eq 2 ] && return 2
	[ $xr -eq 0 ] || { say "RTC : pas de reponse de l'APM (lecture $(hex "$1"))"; return 1; }
	[ "$XR" -eq 0 ] || { say "RTC : l'APM rend $XR a la lecture de $(hex "$1")"; return 1; }
	RG=$XV
}
# rtc_maj <reg> <valeur> <masque> : mise à jour masquée (réelle ou affichée)
rtc_maj() {
	xfer $FUNC_UPDATE "$1" "$2" "$3"; xr=$?
	[ $xr -eq 2 ] && return 2
	[ $xr -eq 0 ] || { say "RTC : pas de reponse de l'APM (mise a jour de $(hex "$1"))"; return 1; }
	[ "$XR" -eq 0 ] || { say "RTC : l'APM rend $XR a la mise a jour de $(hex "$1")"; return 1; }
}

# rtc_etat : CTRL, WTSR_SMPL, UPDATE, CAPSEL lus ; 3 si la RTC est perdue
rtc_etat() {
	rtc_rd 0 || return; R_CTRL=$RG
	rtc_rd 1 || return; R_WTSR=$RG
	rtc_rd 2 || return; R_UPD=$RG
	rtc_rd 3 || return; R_CAPSEL=$RG
	say "RTC : CTRL $(hex $R_CTRL), WTSR_SMPL $(hex $R_WTSR), UPDATE $(hex $R_UPD), CAPSEL $(hex $R_CAPSEL)"
	if [ $((R_CTRL & 3)) -ne 2 ] || [ $((R_CAPSEL & 0xf0)) -ne 240 ]; then
		say "RTC PERDUE ou non initialisee : CTRL $(hex $R_CTRL) (attendu binaire, 24 h : bit 1 a 1, bit 0 a 0), CAPSEL $(hex $R_CAPSEL) (bits 7:4 a 1 attendus) : ARRET, rien n'est ecrit (CTRL et CAPSEL ne sont jamais ecrits)"
		return 3
	fi
}

# rtc_heure <1 avec RUDR | 0 sans> : D_EPOCH, D_UTC, RUDR_FAIT ; avec RUDR
# et date +%s.%N : L0, L1 = l'heure du système (ms) juste avant et juste
# après la commande RUDR (la RTC est figée entre les deux), LMS = leur
# milieu (ms), LSYS = sa seconde ; vides sinon (2026-12-12, 052-horloge)
rtc_heure() {
	RUDR_FAIT=non L0= L1= LMS= LSYS=
	if [ "$1" = 1 ]; then
		heure_ms && L0=$HMS
		rtc_maj $RTC_UPDATE $RUDR $RUDR || return 1
		if [ -n "$L0" ] && heure_ms; then L1=$HMS LMS=$(((L0 + L1) / 2)) LSYS=$((LMS / 1000)); else L0=; fi
		if [ -n "$REEL" ]; then RUDR_FAIT=oui; elif [ "$MODE" = dry ]; then RUDR_FAIT=simule; fi
		[ "$RUDR_FAIT" = non ] || pause 2 "RUDR : rtc19.c:156 attend 1 ms, zacpm.py 2 ms"
	fi
	hr=4
	while [ $hr -le 11 ]; do
		rtc_rd $hr || return 1
		eval "H_$hr=\$RG"
		hr=$((hr + 1))
	done
	if [ "$RUDR_FAIT" != non ]; then
		rtc_rd $RTC_UPDATE || return 1
		if [ $((RG & RUDR)) -eq 0 ]; then say "RTC : UPDATE relu $(hex $RG) (RUDR retombe)"
		else say "RTC : UPDATE relu $(hex $RG) : RUDR encore a 1"; fi
	fi
	if ! rtc_decode $H_5 $H_6 $H_7 $H_8 $H_9 $H_10 $H_11; then
		say "RTC : registres d'heure invalides ($(hex $H_5) $(hex $H_6) $(hex $H_7) $(hex $H_8) $(hex $H_9) $(hex $H_10) $(hex $H_11), soit $D_UTC) : arret"
		return 1
	fi
	case $RUDR_FAIT in
	oui) q="a jour (RUDR)" ;;
	simule) q="simulation (RUDR simule)" ;;
	*) q="FIGEE (sans RUDR : derniere heure figee)" ;;
	esac
	say "RTC : $D_UTC UTC, msec $(hex $H_4), epoch $D_EPOCH, $q"
	[ -z "$LSYS" ] || say "RTC : figee par RUDR entre $(hms $L0) et $(hms $L1) (systeme), duree $((L1 - L0)) ms"
}

rtc_lire() {	# rtc_lire <1|0>
	rtc_etat || return
	rtc_heure "$1" || return
	echo "ZRTC_EPOCH=$D_EPOCH"
	echo "ZRTC_RUDR=$RUDR_FAIT"
	[ -z "$LSYS" ] || echo "ZRTC_SYS=$LSYS"
	[ -z "$LMS" ] || echo "ZRTC_SYS_MS=$LMS"
}

# heure_ns : HS = secondes de l'heure du système, HN = nanosecondes (vide si
# date ne donne pas %N : busybox sans FEATURE_DATE_NANO) ; 1 si illisible
heure_ns() {
	hn=$(date -u +%s.%N)
	HS=${hn%%.*} HN=${hn#*.}
	case $HS in '' | *[!0-9]*) return 1 ;; esac
	case $HN in
	[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9])
		HN=${HN#"${HN%%[!0]*}"}; HN=${HN:-0} ;;	# sans zéros de tête (octal)
	*) HN= ;;
	esac
}
# heure_ms : HMS = l'heure du système en ms (et HS, HN) ; 1 sans %N
heure_ms() {
	heure_ns && [ -n "$HN" ] || return 1
	HMS=$((HS * 1000 + HN / 1000000))
}
# hms <ms> : hh:mm:ss.mmm (UTC), pour les messages
hms() {
	printf '%02d:%02d:%02d.%03d' $(($1 / 3600000 % 24)) $(($1 / 60000 % 60)) $(($1 / 1000 % 60)) $(($1 % 1000))
}
# attend_seconde <epoch> : attend que l'heure du système atteigne <epoch> ;
# HS, HN = l'heure au réveil. Avec %N : dort jusqu'au changement (+200 us),
# plafond : l'attente nécessaire + 0,5 s ; sans %N : regarde toutes les
# 10 ms, plafond 1,5 s. 1 si illisible ou au plafond (heure qui n'avance
# pas : rien n'est envoyé).
attend_seconde() {
	as_t=0 as_lim=
	while :; do
		heure_ns || return 1
		[ "$HS" -ge "$1" ] && return 0
		if [ -n "$HN" ]; then
			as_w=$(((($1 - HS) * 1000000000 - HN) / 1000 + 200))
			[ -n "$as_lim" ] || as_lim=$((as_w + 500000))
		else
			as_w=10000 as_lim=${as_lim:-1500000}
		fi
		as_t=$((as_t + as_w)); [ $as_t -gt "$as_lim" ] && return 1
		attend_us $as_w
	done
}
RETARD_MAX_NS=50000000	# réveil accepté jusqu'à 50 ms après le changement de seconde
# rtc_annonce <epoch> <précision> : E_5 à E_11 de <epoch>, et le message
rtc_annonce() {
	rtc_code "$1"
	say "RTC : ecriture de $(printf '%04d-%02d-%02d %02d:%02d:%02d' $CY $CM $CD $(($1 % 86400 / 3600)) $E_6 $E_5) UTC (epoch $1) $2 : SEC..YEAR = $(hex $E_5) $(hex $E_6) $(hex $E_7) $(hex $E_8) $(hex $E_9) $(hex $E_10) $(hex $E_11), puis WUDR"
}

# rtc_ecrire (2026-12-12, 052-horloge ; voir l'en-tête, « rtc set ») :
# SEC..YEAR de la seconde visée écrits AVANT elle, WUDR seul à son début.
rtc_ecrire() {
	now=$(date -u +%s)
	case $now in '' | *[!0-9]*) say "RTC : heure du systeme illisible : rien n'est ecrit"; return 2 ;; esac
	civil $((now / 86400))
	if [ $CY -lt 2026 ] || [ $CY -gt 2099 ]; then
		say "RTC : heure du systeme en $CY (hors de 2026-2099) : non sure, RIEN N'EST ECRIT"
		return 2
	fi
	if ! heure_ms; then
		say "RTC : date -u +%s.%N illisible ou sans nanosecondes : l'instant de WUDR ne peut pas etre vise, RIEN N'EST ECRIT"
		return 2
	fi
	t0=$HMS
	rtc_etat || return
	# durée d'une commande ACPM : les 4 lectures de rtc_etat
	heure_ms || { say "RTC : heure du systeme illisible (date -u +%s.%N) : rien n'est ecrit"; return 2; }
	APPEL=$(((HMS - t0 + 3) / 4)); [ $APPEL -ge 1 ] || APPEL=1
	essai=1
	while :; do
		heure_ms || { say "RTC : heure du systeme illisible (date -u +%s.%N) : rien n'est ecrit"; return 2; }
		td=$HMS
		# 7 écritures et une de marge, puis le premier changement de seconde
		cible=$(((td + 8 * APPEL) / 1000 + 1))
		rtc_annonce $cible "(essai $essai ; $APPEL ms par commande : SEC..YEAR avant cette seconde, WUDR a son debut)"
		wr_=5
		while [ $wr_ -le 11 ]; do
			eval "ev=\$E_$wr_"
			if ! rtc_maj $wr_ "$ev" 255; then
				say "RTC : arret avant WUDR : le compteur de la RTC n'a pas change"
				return 1
			fi
			wr_=$((wr_ + 1))
		done
		heure_ms || { say "RTC : heure du systeme illisible apres SEC..YEAR : WUDR NON ENVOYE, le compteur de la RTC n'a pas change"; return 1; }
		a7=$(((HMS - td + 6) / 7)); [ $a7 -gt $APPEL ] && APPEL=$a7
		if [ $HMS -ge $((cible * 1000)) ]; then
			raison="SEC..YEAR finis a $(hms $HMS), apres le debut de la seconde visee"
		elif ! attend_seconde $cible; then
			say "RTC : l'heure du systeme n'atteint pas l'epoch $cible : WUDR NON ENVOYE, le compteur de la RTC n'a pas change"
			return 1
		elif [ "$HS" -eq $cible ] && [ "$HN" -le $RETARD_MAX_NS ]; then
			break
		else
			raison="reveil en retard (epoch $HS, +$((HN / 1000000)) ms)"
		fi
		if [ $essai -ge 3 ]; then
			say "RTC : $raison, 3e essai : WUDR NON ENVOYE, le compteur de la RTC n'a pas change"
			return 1
		fi
		say "RTC : $raison : nouvel essai"
		essai=$((essai + 1))
	done
	wd0=$((HN / 1000000))	# pas w0 : xfer s'en sert
	rtc_maj $RTC_UPDATE $WUDR $WUDR || return 1
	if heure_ms; then
		say "RTC : WUDR envoye entre +$wd0 et +$((HMS - cible * 1000)) ms du changement de seconde (SEC..YEAR ecrits avant)"
	fi
	case $MODE in
	on | dry)
		pause 2 "WUDR : rtc19.c:156 attend 1 ms, zacpm.py 2 ms"
		rtc_heure 1 || return 1
		# écart à l'instant du RUDR (rtc19.c:243-257 : le système est lu
		# aussitôt après la RTC), pas à la fin de la lecture
		if [ -n "$LSYS" ]; then ref=$LSYS q="au RUDR"
		else ref=$(date -u +%s) q="apres la lecture"; fi
		d=$((D_EPOCH - ref)); [ $d -lt 0 ] && d=$((-d))
		if [ $d -gt 2 ]; then
			say "RTC : relue $D_UTC, ecart $d s avec le systeme ($q) : ECRITURE NON CONFIRMEE"
			return 1
		fi
		if [ "$MODE" = dry ]; then say "RTC : simulation : ecriture relue (ecart $d s $q), rien d'ecrit sur le PMIC"
		else say "RTC : ecrite et relue (ecart $d s $q)"; fi ;;
	*) say "RTC : mode $MODE : RIEN N'A ETE ECRIT (l'ecriture demande zboot.clock=on ou /etc/ztos/clock.on)" ;;
	esac
}

# ======================================================================
# CODEC (ajout du 2026-12-06 : marches M1 et M4 de docs/etudes/etude-micro.md,
# branche micro-05). Les deux rails du codec CS47L93 (les micros) :
#
#   zacpm-b1lte codec mode    le mode du codec (off, dry, read, on)
#   zacpm-b1lte codec etat    lit LDO17M (0x56) et LDO18M (0x57)
#   zacpm-b1lte codec on      allume LDO18M (DCVDD, CPVDD2), LDO17M allumé exigé
#   zacpm-b1lte codec off     éteint LDO18M
#
# Sources (« l.N » = releves/06-live.dts ; « h:N », « rc:N » comme plus haut
# pour le tactile, mêmes fichiers de Samsung ; « mc:N » =
# drivers/mfd/madera-core.c du noyau Samsung k9820 a412cfa) :
#   0x56 L17CTRL (h:112), LDO17M « vdd_pmic_codec_1p8 » (l.12450-12459) :
#     AVDD, DBVDD1, CPVDD1 ; groupe 1 (rc:474) : 700 mV + VSEL x 25 mV
#     (h:204-205) ; 1 800 mV (l.12452-12453) -> VSEL 44 ; always-on,
#     boot-on, mode 3 (l.12454-12456) : attendu 0xec. LECTURE SEULE ici :
#     jamais écrit, dans aucun mode.
#   0x57 L18CTRL (h:113), LDO18M « vdd_codec_1p2 » (l.12461-12470) :
#     DCVDD, CPVDD2 ; groupe 3 (rc:476) : 700 mV + VSEL x 12,5 mV
#     (h:208-209) ; 1 200 mV (l.12463-12464) -> VSEL 40 (0x28) ; NI
#     always-on NI boot-on ; regulator-initial-mode 3 (l.12467) -> bits
#     7:6 = 11 (SEC_OPMODE_ON, comme LDO27M) : allumé 0xe8 ;
#     regulator-enable-ramp-delay 0x1388 = 5 000 µs (l.12466).
#   Ordre de Samsung (mc:755-771) : reset du codec tenu (20 ms), alimentations
#   du cœur (LDO17M, déjà là), puis DCVDD (LDO18M), puis reset relâché. Ici,
#   seul DCVDD : le reset est l'affaire du pilote du son (mic_probe=1, qui
#   tient le reset 20 ms puis le relâche).
# LA TENSION N'EST JAMAIS ÉCRITE : VSEL autre que 40 -> rien n'est écrit
# (set_enable). Seuls les bits 7:6 de 0x57 changent (masque 0xc0).
#
# MODE (propre au codec : zboot.acpm=on, celui du tactile, N'EST PAS hérité) :
#   off  : « zboot.codec=off » ou $CODEC_CONF/codec.off (l'emporte toujours) ;
#   on   : « zboot.codec=on » ou $CODEC_CONF/codec.on : écriture de 0x57
#          (marche M4, ACCORD EXPRÈS DE MAX) ;
#   read : « zboot.codec=read » ou $CODEC_CONF/codec.read : lecture par
#          l'ACPM (SRAM et mailbox, jamais le PMIC) ; écritures affichées
#          (marche M1, ACCORD DE MAX) ;
#   dry  : (défaut) AUCUN accès matériel : registres de ZACPM_SIM_56 et
#          ZACPM_SIM_57 (défaut 0xec et 0x28), écritures affichées.
#   La ligne de commande passe avant les fichiers. 0.5.2 : les fichiers sont
#   cherchés dans $CODEC_DONNEES (/var/lib/ztos) puis dans $CODEC_CONF.
# Codes : 0 fait ; 1 APM, SRAM, verrou, VSEL inattendu (rien d'écrit) ou
# relecture différente (retour arrière fait) ; 2 refusé (usage, LDO17M
# éteint) ; 4 coupé.
# ======================================================================
CODEC_CONF=/etc/ztos
# 0.5.2 (forme B, /etc en lecture seule ; décision de x13alx du 2026-12-12) :
# chaque codec.* aussi dans les données, lu AVANT /etc/ztos ; codec.off, où
# qu'il soit, l'emporte toujours
CODEC_DONNEES=/var/lib/ztos

codec_mode() {
	if [ -e "$CODEC_DONNEES/codec.off" ] || [ -e "$CODEC_CONF/codec.off" ]; then echo off; return; fi
	case " $CMDLINE " in
	*" zboot.codec=off "*) echo off ;;
	*" zboot.codec=on "*) echo on ;;
	*" zboot.codec=read "*) echo read ;;
	*" zboot.codec=dry "*) echo dry ;;
	*)
		if [ -e "$CODEC_DONNEES/codec.on" ]; then echo on
		elif [ -e "$CODEC_DONNEES/codec.read" ]; then echo read
		elif [ -e "$CODEC_CONF/codec.on" ]; then echo on
		elif [ -e "$CODEC_CONF/codec.read" ]; then echo read
		else echo dry
		fi ;;
	esac
}

# codec_ldo17 : LDO17M lu ; 0 s'il est allumé à la tension de Samsung
codec_ldo17() {
	NAME=LDO17M
	rdreg 0x56 || return 1
	say "LDO17M (0x56, vdd_pmic_codec_1p8 1800 mV) : lu $(hex "$RG") (vsel $((RG & VSEL_MASK)), bits 7:6 = $(((RG >> 6) & 3)))"
	if [ $((RG & VSEL_MASK)) -ne 44 ] || [ $(((RG >> 6) & 3)) -eq 0 ]; then
		say "LDO17M : attendu allume a 1800 mV (vsel 44, Samsung 0xec) : le codec n'a pas ses alimentations de coeur"
		return 2
	fi
}

codec_etat() {
	codec_ldo17
	r=$?
	[ $r -eq 1 ] && return 1
	rail 0x57
	rdreg 0x57 || return 1
	say "LDO18M (0x57, $SUPPLY) : lu $(hex "$RG") (vsel $((RG & VSEL_MASK)), bits 7:6 = $(((RG >> 6) & 3)))"
	if [ $(((RG >> 6) & 3)) -eq 0 ]; then say "LDO18M ETEINT : le codec ne repondra pas (mic_probe : id ffff)"
	else say "LDO18M ALLUME"; fi
	[ $((RG & VSEL_MASK)) -eq 40 ] || say "LDO18M : vsel $((RG & VSEL_MASK)), Samsung 40 (1200 mV) : codec on refuserait"
	return 0
}

codec_main() {	# codec_main <commande>
	case "$1 ${2:-}" in
	"mode "|"etat "|"on "|"off ") ;;
	*) echo "usage : zacpm-b1lte codec mode | etat | on | off" >&2; return 2 ;;
	esac
	MODE=$(codec_mode)
	[ "$1" = mode ] && { echo "$MODE"; return 0; }
	if [ "$MODE" = off ]; then
		say "codec coupe (zboot.codec=off ou $CODEC_CONF/codec.off) : rien n'est lu ni ecrit"
		return 4
	fi
	TYPE=$TYPE_PMIC
	prend_verrou
	case $MODE in
	dry) say "CODEC SIMULATION : aucun acces materiel (ni /dev/mem, ni APM, ni PMIC) ; depart suppose 0x56=$(hex $SIM_86) 0x57=$(hex $SIM_87)" ;;
	read) say "CODEC LECTURE : 0x56 et 0x57 lus par l'ACPM, aucune ecriture PMIC (ecritures affichees seulement)" ;;
	on) say "CODEC ECRITURE : bits 7:6 de 0x57 (LDO18M) seulement" ;;
	esac
	[ "$MODE" = dry ] || find_channel || return 1
	case $1 in
	etat) codec_etat || return $? ;;
	on)
		codec_ldo17 || return $?
		set_enable 0x57 1 || return $?
		case $MODE in
		read) say "mode read : LDO18M n'a pas ete allume" ;;
		*)
			pause 5 "regulator-enable-ramp-delay 5000 us, l.12466"
			if [ "$MODE" = on ]; then say "LDO18M allume ; ensuite : mic_probe=1 (reset du codec, id 6371)"
			else say "simulation : rien n'a ete allume"; fi ;;
		esac ;;
	off)
		set_enable 0x57 0 || return $?
		if [ "$MODE" = on ]; then
			say "LDO18M eteint (le codec perd ses registres : mic=0 avant, mic_probe=1 apres un nouvel allumage)"
		fi ;;
	esac
	return 0
}

# socle_tient_acpm : vrai quand le noyau tient l'ACPM (ztOS 0.6, socle,
# docs/versions/06-socle.md section 12) : marque /run/zsocle-b1lte/acpm posée
# par zsocle-b1lte avant de charger le premier module, ou un appareil lié au
# pilote exynos-acpm-protocol. Le noyau et ce script ne peuvent pas partager
# la file de la SRAM : un seul propriétaire.
socle_tient_acpm() {
	[ -e /run/zsocle-b1lte/acpm ] && return 0
	for d in /sys/bus/platform/drivers/exynos-acpm-protocol/*; do
		# un lien = un appareil lié (nom réel : firmware:power-management),
		# sauf « module » ; « * » seul : dossier vide ou absent
		case ${d##*/} in module|'*') ;; *) [ -L "$d" ] && return 0 ;; esac
	done
	return 1
}

# prend_verrou : /run/zacpm-b1lte.lock, 5 s d'attente au plus ; rendu à la
# sortie seulement s'il a été pris ici. Refus (code 5), avant tout accès et
# même en simulation, quand le noyau tient l'ACPM.
prend_verrou() {
	if socle_tient_acpm; then
		say "ACPM tenue par le noyau (socle, /var/lib/ztos/socle.on) : rien n'est lu ni ecrit (code 5)"
		exit 5
	fi
	n=0
	while :; do
		if mkdir "$LOCK" 2>/dev/null; then
			# verrou pris : zrtc-b1lte au milieu d'une opération ? on recule
			o=; { read -r o < "$ZRTC_OCCUPE"; } 2>/dev/null
			case $o in Y|1) rmdir "$LOCK" 2>/dev/null ;; *) break ;; esac
		fi
		n=$((n + 1))
		[ $n -gt 50 ] && { say "deja en cours ($LOCK, ou zrtc-b1lte occupe) depuis 5 s : arret"; exit 1; }
		attend_us 100000
	done
	trap 'rmdir "$LOCK" 2>/dev/null' EXIT INT TERM
}

# --- principal ---

if [ "$1" = rtc ]; then
	case "$2 $3" in
	" " | "fige " | "set " | "mode ") ;;
	*) echo "usage : zacpm-b1lte rtc [fige | set | mode]" >&2; exit 2 ;;
	esac
	MODE=$(clock_mode)
	[ "$2" = mode ] && { echo "$MODE"; exit 0; }
	if [ "$MODE" = off ]; then
		say "RTC coupee (zboot.clock=off ou $CLOCK_CONF/clock.off) : rien n'est lu ni ecrit"
		exit 4
	fi
	TYPE=$TYPE_RTC
	prend_verrou
	case $MODE in
	dry) say "RTC SIMULATION : aucun acces materiel (ni /dev/mem, ni APM, ni PMIC)"
		sim_rtc_init || exit 1 ;;
	read) say "RTC LECTURE : registres lus par l'ACPM, aucune ecriture dans le PMIC (RUDR et ecritures affiches seulement)" ;;
	rudr) say "RTC RUDR : seule ecriture PMIC, le bit 0 de UPDATE (mise a jour masquee) ; l'heure n'est jamais ecrite" ;;
	on) say "RTC ECRITURE : RUDR ; rtc set ecrit SEC..YEAR puis WUDR" ;;
	esac
	[ "$MODE" = dry ] || find_channel || exit 1
	case $2 in
	'') rtc_lire 1 ;;
	fige) rtc_lire 0 ;;
	set) rtc_ecrire ;;
	esac
	exit $?
fi

# CODEC (2026-12-06) : voir la section « CODEC » plus haut
if [ "$1" = codec ]; then
	shift
	codec_main "$@"
	exit $?
fi

# DVFS (2026-12-03) : voir la section « DVFS » plus haut
if [ "$1" = dvfs ]; then
	shift
	dvfs_main "$@"
	exit $?
fi

case "$1 $2" in
"touch on"|"touch off"|"etat ") ;;
*) echo "usage : zacpm-b1lte touch on|off | etat | rtc [fige|set|mode] | dvfs mode|table|etat|set GRAPPE MHz | codec mode|etat|on|off" >&2; exit 2 ;;
esac

prend_verrou

case $MODE in
dry) say "SIMULATION : aucun acces materiel (ni /dev/mem, ni APM, ni PMIC) ; depart suppose 0x58=$(hex $SIM_88) 0x60=$(hex $SIM_96)" ;;
read) say "LECTURE : registres lus par l'ACPM, aucune ecriture PMIC" ;;
on) say "ECRITURE : bits d'allumage de 0x58 et 0x60 seulement" ;;
esac
[ "$MODE" = dry ] || find_channel || exit 1

case "$1 $2" in
"etat ") etat || exit 1 ;;
"touch on")
	set_enable 0x58 1 || exit 1
	io_old=$PREV
	pause 1 "tsp_io puis tsp_avdd, ts:1703"
	if ! set_enable 0x60 1; then
		rail 0x58
		say "tsp_avdd non allume : tsp_io remis a $(hex "$io_old")"
		[ "$MODE" = read ] || restore 0x58 "$io_old"
		exit 1
	fi
	pause 70 "demarrage de l'IC, ts:3044"
	case $MODE in
	on) say "rails allumes ; lier le pilote : echo 1-0048 > /sys/bus/i2c/drivers/s6sy761/bind" ;;
	read) say "mode read : rien n'a ete allume" ;;
	*) say "simulation : rien n'a ete allume" ;;
	esac
	;;
"touch off")
	set_enable 0x60 0 || exit 1
	pause 4 "tsp_avdd puis tsp_io, ts:1712"
	set_enable 0x58 0 || exit 1
	;;
esac
exit 0
