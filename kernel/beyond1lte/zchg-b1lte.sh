#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/zchg.sh
#
# zchg-b1lte : charge du MAX77705 pour le Galaxy S10 (beyond1lte), d'après le
# type de câble, les trois thermistances (NTC) et la tension de la batterie.
# Adapté pour ztOS beyond1lte (phase 2d, novembre 2026) : boucle de zchg de
# beyondx, valeurs de l'arbre « live » du S10 (releves/06-live.dts, hors
# dépôt, « l.N » ci-dessous) et comportement du pilote Samsung du S10
# (LineageOS android_kernel_samsung_exynos9820, branche lineage-22.2,
# commit 5d7843b ; « sb.c:N » = drivers/battery_v2/sec_battery.c,
# « mc.c:N » = drivers/battery_v2/max77705_charger.c, « mp.h:N » =
# include/linux/mfd/max77705-private.h).
#
# MODE (ligne de commande du noyau) :
#   zboot.chg=dry (et tout ce qui n'est pas « on ») : SIMULATION. Calcule et
#                 journalise chaque écriture (registre, ancienne valeur,
#                 nouvelle valeur) sans AUCUNE écriture I2C : ni chargeur
#                 (0x69), ni USB-C (0x25 : pas d'AFC, pas de lecture qui
#                 efface UIC_INT). Lectures seulement (i2cget).
#   zboot.chg=man : ESSAI DE LA 0.4.1 (décisions de x13alx, 2026-11-26). Lancé à
#                 la main seulement (wdt-pet.sh et guards/zchg ne le lancent
#                 pas). Seuls CNFG_09 et CNFG_02 sont écrits, chacun relu et
#                 journalisé (« ecrit ... relu ... ») ; tout autre registre
#                 du chargeur est refusé. Plafond 1500 / 1500 mA quel que
#                 soit le câble (port USB-C du PC, SDP + Rp 3 A : 0x23 ->
#                 0x3b puis 0x12 -> 0x1e). AFC coupée. Référence 0x23 / 0x12
#                 remise au débranchement. Si la charge devrait être coupée
#                 (santé, gonflement chaud) : arrêt de condition, reprise au
#                 rebranchement (voir plus bas) ; si une écriture échoue, ou
#                 sur INT / TERM : référence remise, puis arrêt (code 2).
#                 La relance du chien de garde du chargeur s'arrête alors
#                 avec zchg, et la charge s'arrête d'elle-même.
#   zboot.chg=reel : CHARGE RÉELLE D'OFFICE (ztOS 0.4.5, décision de x13alx du
#                 2026-12-04, après C4 à C8 conformes). Exactement les
#                 écritures et les arrêts de man ; seul le lancement change :
#                 zchg-b1lte.service, au démarrage (wdt-pet.sh et guards/zchg
#                 ne le lancent pas). Ne pas confondre avec on.
#   man, reel et afc (règle 11 : rien que les valeurs essayées en C4 à C8) :
#     - DEUX paliers seulement : 1500 / 1500 mA (CNFG_09 0x3b, CHG_CC 0x1e)
#       si la ligne du câble donne au moins 1500 / 1500 et qu'aucune
#       limite ne joue ; sinon la RÉFÉRENCE 0x23 / 0x12 (900 / 900 mA).
#       Jamais d'autre valeur : SDP sans Rp (475 / 550), froid 1er palier
#       (750), mix (entrée 400) donnent la référence ;
#     - DÉPART (2026-12-06, décision de x13alx, après trois départs relevés que
#       S-Boot laisse selon le câble et le démarrage : 0x23 / 0x52 au
#       démarrage normal sur le port USB-C du PC, 0x47 / 0x6a dans son mode
#       charge sur chargeur secteur, ligne TA de l'arbre l.15966-15967 ;
#       0x13 / 0x49 au redémarrage à chaud sur le port du PC, batterie à
#       5 %, dans aucune ligne de l'arbre) : AUCUN arrêt sur les valeurs de
#       départ. Elles sont lues et journalisées, avec BC_STATUS, CC_STATUS0
#       et VBADC (lectures seules), gardées dans /run/zboot.chg-sboot ;
#     - RÉFÉRENCE FIXE 0x23 / 0x12 (900 / 900 mA, déjà écrite et relue en C4
#       à C8) pour l'arrêt (sécurité, signal, écriture refusée) et le
#       débranchement, à la place des valeurs de S-Boot. Bits 7:6 de CNFG_02
#       (OTG_ILIM, 01 sur le téléphone) et bit 7 de CNFG_09 jamais touchés ;
#     - CÂBLE BRANCHÉ AU DÉMARRAGE (2026-12-12, constat S2 de la séance 052-1,
#       docs/versions/052-charge-demarrage.md) : traité comme un câble
#       branché après le démarrage, mêmes valeurs, même ordre (CNFG_09 puis
#       CNFG_02). Jusque-là, règle du « câble du départ » (2026-12-06) :
#       jamais au-dessus de ce qu'avait laissé S-Boot jusqu'au premier
#       débranchement ; avec 0x13 / 0x49 (500 / 450 mA, redémarrage câble
#       branché), rien n'était écrit et la charge restait à 450 mA ;
#     - ARRÊT DE CONDITION (santé autre que bonne, gonflement chaud, froid 2e
#       palier <= 5 °C) : référence, plus de relance du chien de garde (la
#       charge s'arrête d'elle-même), /run/zchg.pid remplacé par
#       /run/zchg.attente, zchg reste en vie ; REPRISE au rebranchement du
#       câble, dès que la condition est passée, REPRISES (3) fois au plus par
#       démarrage ; l'arrêt suivant est définitif ;
#     - ARRÊT DÉFINITIF (écriture refusée, relue différente, registre
#       illisible, CHGPROT verrouillé, 4e arrêt de condition) : référence,
#       puis sortie (code 2) ; signal (INT, TERM) : de même, sans avertir ;
#     - chaque arrêt (sauf signal) : /run/zchg.arret (« id genre », puis la
#       raison), puis zgardes-avertir-b1lte.service : notification « Charging
#       stopped » dans ztMETRO (zgardes-b1lte avertir) ;
#     - /run/zboot.chg-zchg posé avec /run/zchg.pid : wdt-pet.sh ne relance
#       plus jamais le chien de garde du chargeur, même si zchg s'arrête
#       aussitôt (pas de course avec sa boucle de 5 s).
#   zboot.chg=afc : ÉTUDE DE LA 0.5 (docs/etudes/etude-charge-rapide.md, point 4 de
#                 x13alx, 2026-12-06), SIMULATION SEULEMENT pour l'instant : refusé
#                 par build-boot-b1lte.sh, guards/zchg et wdt-pet.sh (règle 11 ;
#                 essayé sur le PC par scripts/test-chg-man-b1lte.sh, cas Q).
#                 Tout ce que fait reel, plus UNE demande de 9 V au chargeur
#                 secteur AFC (Samsung EP-TA200 de x13alx), comme Samsung :
#                 1. demande au moins 500 ms après la détection du DCP (Maxim,
#                    max77705-muic.c l.1436-1440) : ici au tour suivant (3 s) ;
#                 2. entrée à pre_afc_input_current 500 mA (l.15905 ; CNFG_09
#                    0x13) pendant le changement de tension (sec_battery.c
#                    l.1069-1075, l.1318), la ligne 9V_TA ensuite (1650 / 2350,
#                    current_group_4 l.15989-15992 ; CNFG_09 0x41, CNFG_02 0x2f) ;
#                 3. réponse lue (OPCODE_READ 0x51) : résultat 0 exigé, VBADC de
#                    la réponse, ou de USBC_STATUS1 s'il y vaut 0 (contournement
#                    de Samsung, max77705-muic-afc.c l.227-262), 9 V si VBADC 5
#                    à 7 ; UN seul essai jusqu'au débranchement (Samsung : 3) ;
#                 4. CNFG_09 et CNFG_02 seulement, et seulement les valeurs de
#                    reel plus 0x13, 0x41 et 0x2f (ni CNFG_00, ni CNFG_04) ;
#                 5. retour à 5 V (octet 0x08, max77705-muic-afc.c l.155-160)
#                    avant la référence à l'arrêt (abandon, signal), et
#                    dès que la santé, le gonflement, le froid ou VBADC
#                    au-dessus de 7 l'exigent ;
#                 5 bis. NTC du chargeur >= 46 °C en 9 V : comme Samsung
#                    (sec_bat_check_afc_temp, sec_battery.c l.1147-1195), on
#                    RESTE en 9 V, limité à 1000 / 1400 mA (CNFG_09 0x27,
#                    CNFG_02 0x1c ; chg_input_limit_current l.15820,
#                    chg_charging_limit_current l.15821), et la ligne 9 V
#                    (1650 / 2350) revient à 44 °C (chg_high_temp_recovery
#                    l.15819). Avant le 2026-12-07 : retour à 5 V sans
#                    reprise (9 min de 9 V sur 40 le 2026-12-07) ;
#                 6. 3 h au plus en 9 V (hv_charging_total_time l.15849), puis
#                    retour à 5 V jusqu'au débranchement.
#   zboot.chg=on  : écrit vraiment (tous les registres ci-dessous, AFC).
#                 Refusé par build-boot-b1lte.sh et par guards/zchg.
#   zboot.chg=off : wdt-pet.sh ne le lance pas.
# CHIEN DE GARDE DU CHARGEUR (man et on seulement ; en dry, c'est wdt-pet.sh,
# et en man aussi jusqu'à ce que /run/zchg.pid, écrit ici au démarrage,
# existe : wdt-pet.sh cesse alors définitivement) :
#   CNFG_06 0xbd bits 1:0 WDTCLR = 01, qui s'efface seul, comme Samsung
#   (max77705_charger.c l.227-232, max77705_charger.h l.243-245) et comme
#   charger_kick de wdt-pet.sh : au premier tour, puis tous les 5 tours
#   (5 x 3 s ; wdt-pet le fait toutes les 20 s). Ni relue ni comptée parmi
#   les écritures de réglage : seul le bit WDTCLR change.
# Écritures hors I2C, dans les deux modes : l'ADC du SoC (0x15c40000, choix
# du canal et conversion, par devmem), comme zbatt.
#
# REGISTRES du chargeur (adresse I2C 0x69) :
#   CNFG_00 0xb7 (mp.h:80), MODE bits 3:0 (masque 0x0f, max77705_charger.h:125)
#     0x4 = MODE_4_BUCK_ON : charge coupée, le téléphone reste alimenté par
#     l'USB ; 0x5 = MODE_5_BUCK_CHG_ON ; 0x0 = tout coupé (max77705_charger.h
#     :147-152). Samsung, SEC_BAT_CHG_MODE_CHARGING_OFF : 0x5 -> 0x4
#     (mc.c:1431-1435, écrit mc.c:1537-1538). « Charge reprise » remet la
#     valeur lue au démarrage (laissée par S-Boot).
#   CNFG_02 0xb9 (mp.h:82), CHG_CC bits 5:0 : mA / 50 (mc.c:619-640)
#   CNFG_04 0xbb (mp.h:84), CHG_CV_PRM bits 5:0 : <= 4200 mV : (mV-4000)/50,
#     au-delà : (mV-4200)/10 + 4 (mc.c:251-277). 4350 -> 0x13, 4150 -> 0x03
#   CNFG_06 0xbd (mp.h:86), CHGPROT bits 3:2 = 3 : registres déverrouillés
#     (mc.c:77-94). Lu et journalisé ; en mode on, rien n'est écrit si != 3.
#   CNFG_09 0xc0 (mp.h:89), CHGIN_ILIM bits 6:0 : mA / 25 - 1 (mc.c:582-615)
#   CNFG_12 0xc3 (mp.h:92), VCHGIN_REG bits 4:3 (max77705_charger.h:286) :
#     0 = régulation 4,5 V, UVLO 4,7 V (mc.c:1579-1581) ; 1 = 4,6 V, UVLO
#     4,8 V (mc.c:1595-1599, Samsung sur câble filaire). LU AU DÉMARRAGE
#     ET JOURNALISÉ, JAMAIS ÉCRIT (décision b, 2026-11-21).
# USB-C (adresse I2C 0x25, ccic/max77705.h) :
#   BC_STATUS 0x08 : VBUSDet bit 7, ChgTyp bits 1:0 (1 SDP, 2 CDP, 3 DCP,
#     max77705.h:145-149, 297-300). C'EST LUI QUI DONNE LE TYPE DE CÂBLE.
#   CC_STATUS0 0x0a : CCIStat bits 5:4 = Rp annoncé (1 500 mA, 2 1,5 A,
#     3 3 A ; max77705.h:155, 275-281).
# Tension de la batterie : jauge 0x36, VCELL 0x09, 78,125 µV (comme zbatt) ;
#   par le noyau (power_supply max170xx_battery) quand il tient la jauge
#   (marche 2 de la 0.5.2), voir vcell.
#
# VALEURS (mA, 0,1 °C, mV) :
#   courants par câble (numéros : sec_charging_common.h, enum sec_battery_cable)
#     secteur TA (3)   1800 / 2100  default_input/charging_current l.15966-15967
#     AFC 9V_TA (6)    1650 / 2350  current_group_4 l.15991-15992
#     USB_CDP (5)      1500 / 1500  current_group_3 l.15985-15986
#     USB SDP (4)       475 /  550  current_group_12 l.16039-16040
#     SDP + Rp 1,5 A   1500 / 1500  rp_current_rp2 l.15890 (sb.c:7477-7479)
#     SDP + Rp 3 A     1500 / 1500  ÉCART VOLONTAIRE (décision b, option C) :
#       Samsung donne rp_current_rp3 3000 l.15891 / max_charging_current 2350
#       l.15895 (sb.c:7465-7476 ; Rp lu ccic/max77705_cc.c:440-442, transmis
#       ccic/max77705_pd.c:880-912, appliqué au seul SDP ou TA sb.c:7780-7791,
#       7855-7866). Ici plafonné à la valeur Rp 1,5 A : un câble USB-A vers
#       USB-C non conforme (résistance 3 A) ne se distingue pas d'un vrai port
#       USB-C 3 A, et zchg-b1lte n'a pas l'AICL logiciel de Samsung (mc.c:2079-2113).
#     CDP : Rp ignoré, comme Samsung (sb.c:7782 : SDP ou TA seulement).
#     TA (DCP) : 1800 / 2100, ou 1500 / 1500 avec Rp 1,5 A (rp_current_rp2
#       l.15890, comme Samsung sb.c:7477-7479). Avec Rp 3 A, Samsung donne
#       3000 / 2350 (sb.c:7465-7476) ; ici 1800 / 2100 (écart, option C).
#     ChgTyp 0 (rien de détecté) : pas de câble, valeurs de S-Boot.
#     AFC 9 V : seulement sur DCP.
#   1. santé de la batterie (sb.c:2683-2932, temp_check_count 1 l.15786) :
#     >= 500 : OVERHEAT, charge coupée      temp_high_threshold_normal l.15795
#     reprise <= 480 (et >= 20)             temp_high_recovery_normal l.15796
#     <= 0 : COLD, charge coupée            temp_low_threshold_normal l.15797
#     reprise >= 20 (et <= 480)             temp_low_recovery_normal l.15798
#     Samsung : OVERHEAT -> BUCK_OFF (mode 0, plus d'alimentation USB,
#     sb.c:2930), COLD -> CHARGING_OFF (mode 4, sb.c:2932). Ici : mode 4 dans
#     les deux cas (consigne : ne pas couper l'alimentation par l'USB).
#   NTC du port USB (usb_temp_check_type 2 l.15752 : sb.c:2718-2731) :
#     >= 700 : OVERHEATLIMIT, charge coupée temp_highlimit_threshold_normal l.15793
#     reprise <= 680                         temp_highlimit_recovery_normal l.15794
#     Samsung : BUCK_OFF (sb.c:2916) ; ici mode 4.
#   NTC illisible ou hors table : charge coupée (mode 4), reprise quand les
#     trois NTC se relisent. (Samsung borne aux extrémités de la table, ce qui
#     donne COLD ou OVERHEAT, donc aussi l'arrêt.)
#   2. gonflement chaud (sb.c:2325-2500) :
#     >= 410 : charge coupée                swelling_high_temp_block l.15855
#       (Samsung : BUCK_OFF sb.c:2375 ; ici mode 4)
#     puis, si VCELL < 4000 : recharge      swelling_high_rechg_voltage l.15870
#       tension de fin 4150                 swelling_drop_float_voltage l.15869 (sb.c:2482)
#       charge plafonnée 1150               swelling_high_temp_current l.15864 (sb.c:1559-1561)
#     fin <= 390 : charge reprise, tension  swelling_high_temp_recov l.15856
#       de fin normale (sb.c:2462-2471)
#   3. froid (sb.c:2391-2456, plafonds sb.c:1553-1568) :
#     <= 150 : charge plafonnée 750         swelling_low_temp_block_1st l.15857,
#                                            swelling_low_temp_current l.15861
#     <= 50 : charge plafonnée 330          swelling_low_temp_block_2nd l.15859,
#                                            swelling_low_temp_current_2nd l.15862
#     depuis le 2e palier, >= 70 : 1er      swelling_low_temp_recov_2nd l.15860
#     >= 170 : normal                       swelling_low_temp_recov_1st l.15858
#   4. tension de fin normale 4350          chg_float_voltage l.15854 (= age_data
#     palier 0, l.15897 ; sb.c:2520-2524). Valeur de S-Boot lue et
#     journalisée au démarrage ; écrite SEULEMENT pour revenir à 4350 après
#     une phase chaude où 4150 a été écrit.
#   5. NTC du chargeur (sb.c:1147-1195) : Samsung ne limite QU'EN haute
#     tension (AFC 9 V, is_hv_wire_type) :
#     >= 460 : entrée 1000, charge 1400     chg_high_temp l.15818,
#                                            chg_input_limit_current l.15820,
#                                            chg_charging_limit_current l.15821
#     reprise <= 440 : ligne 9 V            chg_high_temp_recovery l.15819
#     En 5 V : aucune limite (comme Samsung).
#     Mix (sb.c:536-580) : batterie >= 420 ET chargeur >= 500 : entrée
#       plafonnée à 400 (full_check_current_1st 350 l.15968 + 50) ;
#       mix_high_temp l.15838, mix_high_chg_temp l.15839 ; fin quand la
#       batterie <= 390 (mix_high_temp_recovery l.15840). Samsung ne
#       l'applique qu'écran éteint ; ici toujours (plus prudent).
#   AFC tentée seulement batterie < 380 (choix de beyondx, pas dans l'arbre).
#
# Tables NTC (brut ADC -> 0,1 °C), l.15761-15766 ; canaux 4, 3, 1
# (io-channels l.15926-15927).

ADC=0x15c40000
TA_IN=1800 TA_CC=2100 AFC_IN=1650 AFC_CC=2350
CDP_IN=1500 CDP_CC=1500 SDP_IN=475 SDP_CC=550 USBRP_IN=1500 USBRP_CC=1500
HOT=500 HOT_OK=480 COLD=0 COLD_OK=20
USB_HOT=700 USB_OK=680
SW_HOT=410 SW_OK=390 SW_RECHG=4000 SW_CV=4150 SW_CC=1150
LOW1=150 LOW1_OK=170 LOW1_CC=750 LOW2=50 LOW2_OK=70 LOW2_CC=330
CV_NORMAL=4350
CHG_HOT=460 CHG_OK=440 CHGLIM_IN=1000 CHGLIM_CC=1400
# Plafond dur du chargeur en 9 V (condition de x13alx, 2026-12-07) : zchg ne compte
# sur aucun autre script. >= 50,0 °C (mix_high_chg_temp l.15839, le seuil
# suivant de l'arbre pour ce NTC) : arrêt de condition, donc 5 V (0x08), la
# référence 0x23 / 0x12, plus de relance du chien de garde (la charge s'arrête) ;
# reprise au rebranchement, le chargeur revenu à 44,0 °C (chg_high_temp_recovery
# l.15819). Samsung, lui, ne fait rien de plus à 50 °C si la batterie est sous
# 42 °C (mix) : ce plafond est à nous, plus prudent.
CHG_MAX=500
MIX_BAT=420 MIX_CHG=500 MIX_OK=390 MIX_IN=400
AFC_TRY=380
PRE_AFC_IN=500	# pre_afc_input_current l.15905 (mode afc)
HV_TIME=10800	# hv_charging_total_time l.15849, en secondes (mode afc)
REPRISES=3	# reprises après un arrêt de condition, par démarrage (décision de x13alx, 2026-12-06)
REF9=35 REF2=18	# référence fixe : CHGIN_ILIM 0x23 (900 mA), CHG_CC 0x12 (900 mA)

CMDLINE=$(cat /proc/cmdline)
# >>> seance-chg (rejoué tel quel par scripts/test-seance-b1lte.sh)
MODE=dry
case " $CMDLINE " in *" zboot.chg=on "*) MODE=on ;; *" zboot.chg=man "*) MODE=man ;; *" zboot.chg=reel "*) MODE=reel ;; *" zboot.chg=afc "*) MODE=afc ;; esac
# BOOT d'essai unique de la 0.5.1 (docs/seances/boot-unique-051.md) : reel passe à afc
# SEULEMENT si les deux sont là : zboot.essai=051 (jamais dans le BOOT de tous
# les jours) et la séance « afc » de CE démarrage (seance.sh, boot_id relu).
case "$MODE $CMDLINE " in
"reel "*" zboot.essai=051 "*)
	[ "$(cat /run/ztos-seance/active 2>/dev/null)" = "afc $(cat /proc/sys/kernel/random/boot_id)" ] && MODE=afc ;;
esac
# <<< seance-chg
# WRITE : écritures I2C réelles (man, reel et on) ; vide en simulation
WRITE=
[ "$MODE" = dry ] || WRITE=1
# LIMITE : man et reel, les seules valeurs essayées en C4 à C8 (voir plus
# haut) ; afc aussi, avec les trois valeurs de l'AFC
LIMITE=
case $MODE in man|reel|afc) LIMITE=1 ;; esac
AFC=1
case " $CMDLINE " in *" zboot.afc=off "*) AFC= ;; esac
# AFC : modes on et afc seulement (coupée en dry, man et reel)
case $MODE in on|afc) ;; *) AFC= ;; esac
# Test à vide sur PC seulement : en simulation, ZCHG_TEST_AFC=1 fait comme
# si l'AFC 9 V avait réussi (aucune variable de ce nom sur le téléphone).
TEST_AFC=
[ "$MODE" = dry ] && [ "${ZCHG_TEST_AFC:-}" = 1 ] && TEST_AFC=1

say() { echo "zboot| chg[$MODE]: $*" > /dev/kmsg 2>/dev/null; }

k=0
while :; do
	BUS=$(ls -d /sys/bus/platform/devices/15d60000.i2c/i2c-* 2>/dev/null | head -n1)
	BUS=${BUS##*/i2c-}
	[ -n "$BUS" ] && break
	k=$((k + 1)); [ $k -gt 120 ] && { say "pas de bus I2C apres 120 s, arret"; exit 1; }
	sleep 1
done

# lire8 ADRESSE REGISTRE : R8 = l'octet lu, ou -1. Sans sous-shell : seul
# i2cget est lancé (2026-12-12, docs/etudes/etude-reveils.md, décision de
# x13alx : mêmes lectures, mêmes rythmes, mêmes écritures, sans les lancements
# de programmes inutiles). r8 l'affiche, pour les chemins rares.
# 0.6, lot L5 (2026-12-14) : $I2CF vaut -f quand notre pilote du chargeur
# est lié à 0x69 en mode dry (chg_noyau) ; un échec relit chg_noyau une fois
# (module chargé pendant un tour), puis réessaie forcé s'il est en dry.
lire8() {
	if R8=$(i2cget -y $I2CF "$BUS" "$1" "$2" 2>/dev/null); then R8=$((R8))
	elif [ -z "$I2CF" ] && [ -e "$CHGM" ] && chg_noyau && [ "$I2CF" ] &&
		R8=$(i2cget -y $I2CF "$BUS" "$1" "$2" 2>/dev/null); then R8=$((R8))
	else R8=-1; fi
}
r8() { lire8 "$1" "$2"; echo "$R8"; }
hex() { printf '0x%02x' "$1"; }
# >>> vcell
# vcell : tension de la batterie en mV, ou -1. Un seul propriétaire par puce :
# quand le noyau tient la jauge (marche 2 de la 0.5.2, BOOT MAX77705=1,
# docs/versions/052-max77705.md), elle est lue par lui, dans voltage_now
# (µV ; VCELL x 625 / 8, max17042_battery.c l.333 de 7.3.7 : la même valeur
# que la nôtre au mV près) ; i2cget y serait de toute façon refusé (EBUSY,
# i2c-dev.c l.409-414). Sinon (BOOT sans la marche 2), lecture directe de
# VCELL comme avant.
# lire_vcell pose VB, sans sous-shell ; voltage_now lu par read (intégré au
# shell) au lieu de cat (2026-12-12, etude-reveils.md) ; vcell l'affiche.
FG_PSY=/sys/class/power_supply/max170xx_battery
lire_vcell() {
	if [ -d "$FG_PSY" ]; then
		VB=
		{ IFS= read -r VB < "$FG_PSY/voltage_now"; } 2>/dev/null
		case $VB in
		'' | *[!0-9]* | 0?*) VB=-1 ;;
		*) VB=$((VB / 1000)) ;;
		esac
	elif VB=$(i2cget -y "$BUS" 0x36 0x09 w 2>/dev/null); then
		VB=$((VB * 78125 / 1000000))
	else
		VB=-1
	fi
}
vcell() { lire_vcell; echo "$VB"; }
# <<< vcell
cv_code() { if [ "$1" -le 4200 ]; then echo $(( ($1 - 4000) / 50 )); else echo $(( ($1 - 4200) / 10 + 4 )); fi; }
cv_mv() { if [ "$1" -le 4 ]; then echo $(( $1 * 50 + 4000 )); else echo $(( ($1 - 4) * 10 + 4200 )); fi; }

T_DATA="900 850 800 750 700 650 600 550 500 450 400 350 300 250 200 150 100 50 0 -50 -100 -150 -200"
T_BAT="328 378 437 504 585 680 788 914 1059 1224 1407 1608 1828 2058 2291 2425 2747 2963 3153 3321 3467 3590 3689"
T_CHG="282 333 392 460 541 636 745 867 1016 1182 1366 1562 1787 2011 2256 2466 2712 2931 3123 3296 3443 3570 3673"
T_USB="294 346 408 482 567 667 780 911 1058 1224 1405 1604 1816 2039 2259 2473 2688 2884 3060 3213 3346 3445 3544"

# lire_adc <canal> : RA = brut, ou -1 ; /run/adc.lock tient zbatt à l'écart.
# Sans sous-shell (2026-12-12, etude-reveils.md) : mêmes accès, même ordre.
# Arrêt par TERM (2026-12-12, 052-reveils, test-chg-man O9 / N / Q5) : plus
# de « $(( $(devmem …) | 1 )) ». systemctl stop (KillMode control-group par
# défaut) envoie TERM à tous les processus de l'unité : un devmem tué y
# laissait un texte vide, erreur fatale de dash, zchg mort SANS son piège
# (référence non remise). Les deux registres lus avant écriture (CON2, CON1)
# passent par une variable et sont vérifiés : illisibles, plus d'écriture,
# verrou rendu, RA=-1 (santé ntc, comme une conversion qui ne finit pas).
# Lus, les accès sont les mêmes, dans le même ordre, avec les mêmes valeurs.
#
# Le verrou de l'ADC (zchg et zbatt, 2026-12-12, décision de x13alx) : le
# FICHIER /run/adc.lock, qui contient le PID de son détenteur. Avant, un
# dossier pris par mkdir et rendu par rmdir : un TERM pendant lire_adc le
# laissait (zbatt, ou zchg ensuite, sans températures jusqu'au redémarrage),
# et aucune parade n'était sûre, car mkdir, processus à part, pouvait être
# tué par le TERM de groupe APRÈS avoir créé le dossier (vu 2 fois sur 320
# en dry sous charge, trace set -x). Maintenant :
# - prendre_adc : le shell crée lui-même le fichier (set -C : O_CREAT|O_EXCL,
#   aucun processus lancé) et y écrit son PID, dans la même commande ;
# - rendre_adc : rm, seulement si le fichier contient notre PID ; refait une
#   fois si rm a été tué avant d'agir ; jamais le verrou d'un autre ;
# - les pièges (abandon, sortir_dry) appellent rendre_adc : le verrou est
#   rendu s'il est à zchg, quel que soit l'instant du signal.
# - détenteur mort sans rendre le verrou (KILL : systemd après
#   TimeoutStopSec ; 2026-12-12, décision de x13alx) : le verrou est REPRIS,
#   sans processus lancé (fichier lu par le shell, /proc/PID testé par
#   « [ -d ] », intégré). Pour qu'un seul preneur reprenne un même mort, il
#   crée d'abord, en exclusif (set -C), le marqueur /run/adc.lock.mort.<PID
#   du mort> (son propre PID dedans) ; si ce marqueur est à un preneur mort
#   lui aussi, au marqueur suivant, .mort.<mort>.<preneur mort>, etc. Le
#   preneur relit alors le verrou : toujours au même mort, il y écrit son PID
#   (réécriture par le shell, set +C) ; sinon il n'y touche pas. Les
#   marqueurs restent dans /run (vidé au démarrage), sans gêne : un PID
#   réemployé puis mort à son tour passe au marqueur suivant. Ce qui reste :
#   un détenteur tué entre la création du fichier et l'écriture de son PID,
#   dans la même commande du shell (fichier vide, jamais repris).
pid_mort() { case $1 in '' | *[!0-9]*) return 1 ;; esac; [ ! -d "/proc/$1" ]; }
prendre_adc() {
	local r p q m
	set -C; { echo $$ > /run/adc.lock; } 2>/dev/null; r=$?; set +C
	[ $r = 0 ] && return 0
	p=; { read -r p < /run/adc.lock; } 2>/dev/null
	pid_mort "$p" || return 1
	m=/run/adc.lock.mort.$p
	while :; do
		set -C; { echo $$ > "$m"; } 2>/dev/null; r=$?; set +C
		[ $r = 0 ] && break
		q=; { read -r q < "$m"; } 2>/dev/null
		pid_mort "$q" || return 1
		m=$m.$q
	done
	q=; { read -r q < /run/adc.lock; } 2>/dev/null
	[ "$q" = "$p" ] || return 1
	{ echo $$ > /run/adc.lock; } 2>/dev/null
}
rendre_adc() {
	local p n
	for n in 1 2; do
		p=; { read -r p < /run/adc.lock; } 2>/dev/null
		[ "$p" = "$$" ] || return 0
		rm -f /run/adc.lock
	done
}
# >>> chg-noyau
# Notre pilote du chargeur (0.6, lot L5, docs/versions/06-s13-pret.md) :
# - pas chargé : rien ne change, I2CF vide ;
# - chargé en mode dry (témoin /var/lib/ztos/chgnoyau.sim, zchgnoyau-b1lte) :
#   il est lié à 0x69 et i2c-dev refuse l'adresse (EBUSY, i2c-dev.c l.409-414)
#   à qui ne force pas ; en dry il n'écrit RIEN, zchg reste le seul à
#   écrire : ses accès passent en forcé (I2CF=-f), mêmes valeurs, même ordre ;
# - chargé en mode reel : le noyau tient le chargeur et ses règles ; zchg
#   s'arrête aussitôt, SANS RIEN ÉCRIRE (ni référence, ni chien de garde :
#   c'est le module qui le relance), verrou de l'ADC rendu.
CHGM=/sys/module/max77705_chargeur_b1lte/parameters/mode
I2CF=
chg_noyau() {
	local m
	[ -e "$CHGM" ] || { I2CF=; return 0; }
	m=; { read -r m < "$CHGM"; } 2>/dev/null
	if [ "$m" = dry ]; then
		[ "$I2CF" ] || say "chargeur du noyau en dry (simulation) : acces a 0x69 forces (-f), zchg seul a ecrire"
		I2CF=-f; return 0
	fi
	trap '' INT TERM
	say "le noyau tient le chargeur (max77705-chargeur-b1lte, mode ${m:-illisible}) : zchg s'arrete sans rien ecrire"
	set +C
	rendre_adc
	rm -f /run/zchg.pid /run/zchg.attente
	exit 0
}
# <<< chg-noyau
# dry (2026-12-12, décision de x13alx) : avant, aucun piège, et un TERM pendant
# lire_adc laissait le verrou. Maintenant : verrou rendu s'il est à zchg,
# puis mort par le même signal, comme avant ; dry n'écrit toujours rien.
sortir_dry() {	# sortir_dry INT|TERM
	trap '' INT TERM
	set +C
	rendre_adc
	trap - "$1"
	kill -"$1" $$
	exit 1
}
nombre() { case $1 in '' | *[!0-9A-Fa-fx]*) return 1 ;; esac; }
lire_adc() {
	local k c2 c1 i d m
	# 0.6, lot L3 : quand le noyau tient l'ADC (module zsondes-b1lte lié et en
	# mode reel), zchg ne pilote plus l'ADC : il lit le brut du canal dans
	# brut<canal> (cinq conversions faites par le noyau). Un seul propriétaire
	# de l'ADC ; le verrou /run/adc.lock n'existe pas pour le noyau. Lecture
	# impossible : RA=-1, jamais de repli sur devmem tant que le noyau le tient.
	for k in /sys/bus/platform/drivers/zsondes-b1lte/*/brut$1; do
		[ -e "$k" ] || break
		m=; { read -r m < /sys/module/zsondes_b1lte/parameters/mode; } 2>/dev/null
		[ "$m" = reel ] || break
		RA=; { read -r RA < "$k"; } 2>/dev/null
		case $RA in '' | *[!0-9]*) RA=-1 ;; esac
		return
	done
	k=0
	until prendre_adc; do
		k=$((k + 1)); [ $k -gt 20 ] && { RA=-1; return; }; sleep 0.1
	done
	c2=$(devmem $((ADC + 4)) 32)
	nombre "$c2" || { rendre_adc; RA=-1; return; }
	devmem $((ADC + 4)) 32 $(( (c2 & ~0xf) | $1 ))
	c1=$(devmem $ADC 32)
	nombre "$c1" || { rendre_adc; RA=-1; return; }
	devmem $ADC 32 $(( c1 | 1 ))
	i=0
	while [ $i -lt 100 ]; do
		d=$(devmem $((ADC + 8)) 32)
		[ $((d >> 31)) -eq 1 ] && break
		i=$((i + 1))
	done
	devmem $((ADC + 0x14)) 32 1
	rendre_adc
	if [ $i -lt 100 ]; then RA=$((d & 0xfff)); else RA=-1; fi
}

# lire_ntc <brut> <table> : RN = 0,1 °C, ou 9999 illisible ou hors table
lire_ntc() {
	local raw td pa pt x ta
	raw=$1
	[ "$raw" -ge 0 ] || { RN=9999; return; }
	set -- $2
	[ "$raw" -ge "$1" ] || { RN=9999; return; }
	td="$T_DATA "; pa=; pt=
	for x; do
		ta=${td%% *}; td=${td#* }
		if [ "$raw" -le "$x" ]; then
			if [ -z "$pa" ]; then RN=$ta; else RN=$(( pt + (ta - pt) * (raw - pa) / (x - pa) )); fi
			return
		fi
		pa=$x; pt=$ta
	done
	RN=9999
}
# temperatures : TB, TC, TU (batterie, chargeur, usb), canaux 4, 3 et 1, dans
# cet ordre, comme les trois « $(ntc "$(adc N)" …) » d'avant
temperatures() {
	lire_adc 4; lire_ntc "$RA" "$T_BAT"; TB=$RN
	lire_adc 3; lire_ntc "$RA" "$T_CHG"; TC=$RN
	lire_adc 1; lire_ntc "$RA" "$T_USB"; TU=$RN
}

# Seul endroit qui écrit un réglage du chargeur (avec ecrire_reference, qui
# remet la référence, et kick, le chien de garde). En simulation : journal
# seulement. En man, reel et afc, un échec ici mène à abandon (référence,
# arrêt définitif).
setreg() {	# setreg <reg> <nom> <masque> <valeur> <raison>
	c=$(r8 0x69 "$1")
	[ "$c" -ge 0 ] || { say "$2 illisible ($5)"; fail_man "$2 illisible"; return 1; }
	n=$(( (c & ~$3) | $4 ))
	if [ -z "$WRITE" ]; then
		say "ecrirait 0x69:$(hex "$1") ($2) $(hex "$c") -> $(hex "$n") : $5"
		return 0
	fi
	# man et reel : CNFG_09 et CNFG_02 seulement (décision de x13alx, 2026-11-26),
	# et seulement vers les valeurs essayées en C4 à C8 (règle 11, 0.4.5) :
	# CHGIN_ILIM 0x23 ou 0x3b, CHG_CC 0x12 ou 0x1e
	if [ "$LIMITE" ]; then
		case $1 in 0xc0|0xb9) ;;
		*) say "$MODE : $2 hors des deux ecritures prevues, non ecrit ($5)"; fail_man "$2 hors des deux ecritures prevues"; return 1 ;;
		esac
		# afc : en plus 0x13 (500 mA, pendant la demande de 9 V), 0x41 et 0x2f
		# (1650 / 2350 en 9 V), 0x27 et 0x1c (1000 / 1400, chargeur >= 46 °C en
		# 9 V, les valeurs de Samsung), et rien d'autre
		case "$MODE:$1:$(( $4 ))" in *:0xc0:35|*:0xc0:59|*:0xb9:18|*:0xb9:30|afc:0xc0:19|afc:0xc0:65|afc:0xb9:47|afc:0xc0:39|afc:0xb9:28) ;;
		*) say "$MODE : $2 valeur $(hex "$4") hors des deux paliers essayes, non ecrit ($5)"; fail_man "$2 hors des deux paliers essayes"; return 1 ;;
		esac
	fi
	[ "$LOCKED" ] && { say "CHGPROT verrouille : $2 non ecrit ($5)"; fail_man "CHGPROT verrouille"; return 1; }
	[ "$n" -eq "$c" ] && return 0
	i2cset -y $I2CF "$BUS" 0x69 "$1" "$n" 2>/dev/null || { say "$2 : ecriture refusee ($5)"; fail_man "$2 : ecriture refusee"; return 1; }
	rb=$(r8 0x69 "$1")
	[ "$rb" -eq "$n" ] || { say "$2 : relu different, $(hex "$rb") au lieu de $(hex "$n") ($5)"; fail_man "$2 relu different"; return 1; }
	say "ecrit 0x69:$(hex "$1") ($2) $(hex "$c") -> $(hex "$n"), relu $(hex "$rb") : $5"
}
fail_man() { [ "$LIMITE" ] && abandon "$1"; return 0; }	# man et reel

# état appliqué (ou simulé) : on n'écrit que ce qui change
A_IN= A_CC= A_ON=1 A_CV=
set_limits() {	# set_limits <mA entrée|-> <mA charge|-> <raison> ; « - » : registre gardé tel quel
	li=-; lc=-
	[ "$1" = - ] || li=$(( $1 / 25 - 1 ))
	[ "$2" = - ] || lc=$(( $2 / 50 ))
	[ "$li" = "$A_IN" ] && [ "$lc" = "$A_CC" ] && return 0
	{ [ "$li" = - ] || setreg 0xc0 CNFG_09 0x7f "$li" "entree $1 mA, $3"; } &&
	{ [ "$lc" = - ] || setreg 0xb9 CNFG_02 0x3f "$lc" "charge $2 mA, $3"; } &&
	{ A_IN=$li; A_CC=$lc; }
}
set_charge() {	# set_charge 0|1 <raison>
	[ "$1" = "$A_ON" ] && return 0
	if [ "$1" = 0 ]; then
		setreg 0xb7 CNFG_00 0x0f 0x4 "charge coupee, alimentation USB gardee (MODE_4_BUCK_ON) : $2" && A_ON=0
	else
		setreg 0xb7 CNFG_00 0x0f "$S_MODE" "charge reprise (mode de S-Boot $(hex "$S_MODE")) : $2" && A_ON=1
	fi
}
set_cv() {	# set_cv <mV> <raison>
	cvc=$(cv_code "$1")
	[ "$cvc" = "$A_CV" ] && return 0
	setreg 0xbb CNFG_04 0x3f "$cvc" "tension de fin $1 mV : $2" && A_CV=$cvc
}

chg_noyau
SAVED=/run/zboot.chg-sboot
if [ -s "$SAVED" ]; then
	read -r s9 s2 s0 s4 < "$SAVED"
else
	s9=$(r8 0x69 0xc0); s2=$(r8 0x69 0xb9); s0=$(r8 0x69 0xb7); s4=$(r8 0x69 0xbb)
fi
for v in "$s9" "$s2" "$s0" "$s4"; do
	[ "$v" -ge 0 ] || { say "registres du chargeur illisibles, arret"; exit 1; }
done
# les valeurs BRUTES laissées par S-Boot à ce démarrage (gardées pour un zchg
# relancé) ; le câble et VBUS du départ, lus seulement (0x25 : BC_STATUS,
# CC_STATUS0, USBC_STATUS1 ; jamais UIC_INT, que la lecture efface)
[ -s "$SAVED" ] || echo "$s9 $s2 $s0 $s4" > "$SAVED"
B9=$s9 B2=$s2
B_IN=$(( ((s9 & 0x7f) + 1) * 25 )) B_CC=$(( (s2 & 0x3f) * 50 ))
bc0=$(r8 0x25 0x08); cc0=$(r8 0x25 0x0a); u0=$(r8 0x25 0x06)
# man, reel et afc : la RÉFÉRENCE fixe 0x23 / 0x12 (bits hors masque gardés)
# remplace les valeurs de S-Boot pour l'arrêt et le débranchement ; dry et
# on : les valeurs de S-Boot, comme avant
if [ "$LIMITE" ]; then
	s9=$(( (s9 & ~0x7f) | REF9 )) s2=$(( (s2 & ~0x3f) | REF2 ))
	REFN="reference 0x23 / 0x12"
else
	REFN="valeurs de S-Boot"
fi
S_IN=$(( ((s9 & 0x7f) + 1) * 25 )) S_CC=$(( (s2 & 0x3f) * 50 ))
S_MODE=$((s0 & 0x0f)) S_CV=$((s4 & 0x3f))
A_CV=$S_CV
p6=$(r8 0x69 0xbd); LOCKED=
[ "$p6" -ge 0 ] && [ $(((p6 >> 2) & 3)) -eq 3 ] || LOCKED=1
say "demarre ; S-Boot : entree $B_IN mA, charge $B_CC mA, CNFG_00 mode $(hex "$S_MODE"), tension de fin $(cv_mv "$S_CV") mV (CNFG_04 $(hex "$S_CV")), CHGPROT $(( (p6 >> 2) & 3 ))${LOCKED:+ (verrouille)}"
say "depart : CNFG_09 $(hex "$B9"), CNFG_02 $(hex "$B2") (bruts, laisses par S-Boot) ; BC_STATUS $(hex "$bc0"), CC_STATUS0 $(hex "$cc0"), vbadc $([ "$u0" -ge 0 ] && echo $((u0 >> 4)) || echo "?")${LIMITE:+ ; $REFN ($S_IN / $S_CC mA) pour l'arret et le debranchement}"
[ "$(cv_mv "$S_CV")" -eq $CV_NORMAL ] || say "tension de fin de S-Boot differente de chg_float_voltage ($CV_NORMAL mV)"
[ "$S_MODE" -eq 5 ] || say "mode CNFG_00 de S-Boot $(hex "$S_MODE") (attendu 0x05, charge en cours)"
[ "$WRITE" ] || say "SIMULATION : aucune ecriture I2C ; AFC non tentee"

# ecrire_reference <préfixe> : remet la référence (man, reel, afc ; dry et on :
# les valeurs de S-Boot) dans CNFG_09 et CNFG_02 si elle a changé, relue.
# Écrit lui-même, sans setreg (pas de boucle si une écriture échoue encore).
# Code 1 si un registre est illisible ou relu différent.
ecrire_reference() {
	er=0
	for rv in "0xc0 CNFG_09 0x7f $((s9 & 0x7f))" "0xb9 CNFG_02 0x3f $((s2 & 0x3f))"; do
		set -- "$1" $rv
		c=$(r8 0x69 "$2")
		[ "$c" -ge 0 ] || { say "$1 : $3 illisible"; er=1; continue; }
		n=$(( (c & ~$4) | $5 ))
		[ "$n" -eq "$c" ] && { say "$1 : $3 deja a $(hex "$c") ($REFN)"; continue; }
		i2cset -y $I2CF "$BUS" 0x69 "$2" "$n" 2>/dev/null
		rb=$(r8 0x69 "$2")
		if [ "$rb" -eq "$n" ]; then say "$1 : ecrit 0x69:$(hex "$2") ($3) $(hex "$c") -> $(hex "$n"), relu $(hex "$rb")"
		else say "$1 : $3 relu different, $(hex "$rb") au lieu de $(hex "$n")"; er=1; fi
	done
	return $er
}

# avertir_arret <condition|fin> <raison> : /run/zchg.arret (« id genre », puis
# la raison), lu par zgardes-b1lte avertir, que l'on lance (notification
# « Charging stopped » dans ztMETRO ; son unité attend la session)
ARRETS=0
avertir_arret() {
	ARRETS=$((ARRETS + 1))
	printf '%s %s\n%s\n' "$(date +%s)-$$-$ARRETS" "$1" "$2" > /run/zchg.arret
	systemctl start --no-block zgardes-avertir-b1lte.service > /dev/null 2>&1 ||
		say "avertissement : zgardes-avertir-b1lte.service non lance"
}

# abandon <raison> [fin|signal] : arrêt DÉFINITIF (man, reel, afc et on) :
# référence remise, puis sortie (code 2) ; avertit, sauf sur un signal. La
# relance du chien de garde s'arrête avec zchg : la charge s'arrête d'elle-même.
# Plus aucun signal pendant l'abandon (2026-12-12) : un second TERM (timeout et
# kill de groupe, Ctrl+C répété) relançait abandon, qui sortait AVANT d'avoir
# remis la référence (4 fois sur 30 dans test-chg-man, cas H).
# Verrou de l'ADC rendu d'abord, s'il est à nous (rendre_adc ; 2026-12-12 : un TERM pendant
# lire_adc le laissait, 52 arrêts sur 240 dans Q5 ; zbatt n'avait plus de
# températures). Aucune écriture du chargeur ni de l'ADC de plus ou en moins.
ABANDON=
abandon() {
	trap '' INT TERM
	[ "$ABANDON" ] && exit 2
	ABANDON=1
	set +C
	rendre_adc 2>/dev/null
	# afc : d'abord le retour à 5 V, puis la référence
	[ "${mode:-}" = afc ] && [ "$AFC" ] && afc_5v "arret"
	say "ARRET : $1 ; retour a la $REFN, puis plus de relance du chien de garde du chargeur ; debrancher le cable"
	ecrire_reference ARRET
	rm -f /run/zchg.pid /run/zchg.attente
	[ "${2:-fin}" = signal ] || [ -z "$WRITE" ] || avertir_arret fin "$1"
	exit 2
}

# arret_condition <raison> (man, reel, afc) : santé, gonflement chaud ou froid
# 2e palier. Référence remise, plus de relance du chien de garde (la charge
# s'arrête d'elle-même), zchg reste en vie ; reprise au rebranchement, la
# condition passée (reprise), REPRISES fois au plus ; ensuite, abandon.
NCOND=0 ARRETE= REBRANCHE= chgmax=
arret_condition() {
	NCOND=$((NCOND + 1))
	[ "$NCOND" -le "$REPRISES" ] || abandon "$1 ; arret de condition $NCOND, apres $REPRISES reprises"
	if [ "${mode:-}" = afc ] && [ "$AFC" ]; then afc_5v "arret"; mode=ta chglim= afc_t0=; fi
	say "ARRET ($NCOND/$REPRISES) : $1 ; retour a la $REFN, plus de relance du chien de garde du chargeur ; reprise au rebranchement du cable, la condition passee"
	ecrire_reference ARRET || abandon "$1 ; reference non remise"
	A_IN= A_CC=
	ARRETE=1 REBRANCHE=
	rm -f /run/zchg.pid; echo $$ > /run/zchg.attente
	avertir_arret condition "$1"
}
reprise() {	# reprise : câble rebranché et condition passée
	ARRETE= REBRANCHE=
	rm -f /run/zchg.attente; echo $$ > /run/zchg.pid
	say "reprise apres l'arret $NCOND/$REPRISES : cable rebranche, sante $health ; relance du chien de garde"
	kick; pass=1
}

# kick (man et on) : relance du chien de garde du chargeur, comme
# charger_kick de wdt-pet.sh (CNFG_06 bits 1:0 = 01, le reste gardé)
KICKS=0
kick() {
	lire8 0x69 0xbd; c=$R8
	[ "$c" -ge 0 ] || { say "chien de garde du chargeur : CNFG_06 illisible"; return 1; }
	i2cset -y $I2CF "$BUS" 0x69 0xbd $(( (c & ~3) | 1 )) 2>/dev/null &&
		KICKS=$((KICKS + 1))
}

if [ "$WRITE" ]; then
	# un seul zchg qui écrit (/run/zchg.attente : un zchg arrêté qui attend
	# le rebranchement)
	for f in /run/zchg.pid /run/zchg.attente; do
		if [ -s "$f" ] && kill -0 "$(cat "$f")" 2>/dev/null; then
			say "deja lance (pid $(cat "$f")), arret"; exit 1
		fi
	done
	echo $$ > /run/zchg.pid
	# man et reel : marque de passage, relue par la boucle de wdt-pet.sh (plus
	# aucune relance du chien de garde du chargeur par elle, même si zchg
	# s'arrête avant qu'elle ait vu /run/zchg.pid)
	[ "$LIMITE" ] && : > /run/zboot.chg-zchg
	trap 'abandon "signal recu" signal' INT TERM
	[ "$MODE" = man ] && say "MANUEL : CNFG_09 et CNFG_02 seulement, relus ; AFC coupee ; chien de garde du chargeur relance ici tous les 5 tours"
	[ "$MODE" = reel ] && say "REEL : charge reelle d'office ; CNFG_09 et CNFG_02 seulement, deux paliers (reference 0x23 / 0x12, essai 0x3b / 0x1e), relus ; AFC coupee ; chien de garde du chargeur relance ici tous les 5 tours"
	[ "$MODE" = afc ] && say "AFC : comme reel, plus une demande de 9 V (entree 500 mA pendant le changement, puis 1650 / 2350 mA ; 3 h au plus) ; CNFG_09 et CNFG_02 seulement, relus ; chien de garde du chargeur relance ici tous les 5 tours"
	[ "$LOCKED" ] && [ "$LIMITE" ] && abandon "CHGPROT verrouille au demarrage"
else
	# dry : verrou de l'ADC rendu sur INT ou TERM, puis mort par le signal
	trap 'sortir_dry INT' INT; trap 'sortir_dry TERM' TERM
fi
# CNFG_12 : lu seulement, jamais écrit
c12=$(r8 0x69 0xc3)
if [ "$c12" -ge 0 ]; then
	case $(((c12 >> 3) & 3)) in
	0) vr="regulation 4.5 V, UVLO 4.7 V" ;; 1) vr="regulation 4.6 V, UVLO 4.8 V" ;;
	*) vr="code $(((c12 >> 3) & 3)), hors du pilote Samsung" ;;
	esac
	say "CNFG_12 $(hex "$c12") (lu, jamais ecrit) : VCHGIN_REG $vr"
else
	say "CNFG_12 illisible"
fi

vbadc() { v=$(r8 0x25 0x06); [ "$v" -ge 0 ] && echo $((v >> 4)) || echo 0; }
# afc <octet> : une requête AFC (modes on et afc) ; 0x46 = 9 V, 0x08 = 5 V
# (max77705-muic-afc.c l.152-175). Opcode COMMAND_AFC_RESULT_READ 0x21 écrit
# en OPCODE_WRITE 0x21, OPCODE_WRITE_END 0x41 (max77705.h l.511-512), attente
# de APCmdResI (UIC_INT 0x02 bit 7, 3 s au plus), réponse lue en OPCODE_READ
# 0x51 (l.513) : écrit « <résultat> <VBADC> » (data[1], data[2] ; VBADC 0 :
# celui de USBC_STATUS1, comme Samsung), rien et code 1 sans réponse.
afc() {
	case $MODE in on|afc) ;; *) return 1 ;; esac
	i2cget -y $I2CF "$BUS" 0x25 0x02 >/dev/null 2>&1	# UIC_INT lu : efface l'ancienne réponse
	i2ctransfer -y $I2CF "$BUS" w3@0x25 0x21 0x21 "$1" 2>/dev/null || return 1
	i2cset -y $I2CF "$BUS" 0x25 0x41 0x00 2>/dev/null || return 1
	i=0
	while [ $i -lt 150 ]; do
		u=$(r8 0x25 0x02)
		[ "$u" -ge 0 ] && [ $((u & 0x80)) -ne 0 ] && break
		i=$((i + 1)); sleep 0.02
	done
	[ $i -lt 150 ] || return 1
	set -- $(i2ctransfer -y $I2CF "$BUS" w1@0x25 0x51 r3 2>/dev/null)
	[ $# -eq 3 ] || return 1
	ar=$(($2)) av=$(($3))
	[ "$av" -eq 0 ] && av=$(vbadc)
	echo "$ar $av"
}
afc_5v() {	# afc_5v <raison> : retour à 5 V (octet 0x08)
	a5=$(afc 0x08) || a5="pas de reponse"
	say "retour a 5 V ($1) : reponse $a5, vbadc $(vbadc)"
}

# restaure tout ce qui a été changé (débranchement)
restore() {
	set_charge 1 "$1"
	[ "$A_CV" = "$S_CV" ] || { [ "$cvdrop" ] && set_cv $CV_NORMAL "$1"; }
	set_limits $S_IN $S_CC "$REFN, $1"
	# arrêt de condition en cours : santé, gonflement et froid gardés (leurs
	# reprises jouent encore ; un débranchement ne les efface pas)
	[ "$ARRETE" ] || health=good swell=none low=0
	chglim= mix= cvdrop= tried= ta_pass=0 afc_t0=
	sim9= sim9lim= sim9max= sim9t0=
}

# >>> sim9v
# Mode reel, ztOS 0.5.1 (décision de x13alx du 2026-12-07) : la demande de 9 V en
# SIMULATION. reel n'écrit toujours que ses deux paliers en 5 V : ici, rien
# n'est écrit ni demandé au chargeur (ni set_limits, ni setreg, ni afc, ni
# afc_5v) ; seulement le journal de ce que le mode afc ferait, avec sa
# conduite : demande au 2e tour du DCP (entrée 500 mA, octet 0x46), ligne 9 V
# 1650 / 2350 mA (CNFG_09 0x41, CNFG_02 0x2f), chargeur >= CHG_HOT (46 °C) :
# on resterait en 9 V à 1000 / 1400 mA (0x27, 0x1c), <= CHG_OK (44 °C) : la
# ligne 9 V, >= CHG_MAX (50 °C) : plafond dur, 5 V et arrêt, HV_TIME au plus.
# Les températures sont celles de la charge réelle en 5 V : le chargeur chauffe
# moins qu'en 9 V. sim9 : 9 V simulé en cours ; sim9lim : limité ; sim9max : plafond.
sim9_demande() {	# au moment où le mode afc demanderait le 9 V
	if [ "$tb" -ge $AFC_TRY ]; then
		say "simulation 9 V : non demande, batterie $tb >= $AFC_TRY"
	else
		sim9=1 sim9lim= sim9max= sim9t0=$(date +%s)
		say "simulation 9 V : entree $PRE_AFC_IN mA (CNFG_09 0x13), demande de 9 V (octet 0x46), puis $AFC_IN / $AFC_CC mA (CNFG_09 0x41, CNFG_02 0x2f) ; RIEN n'est ecrit, la charge reste en 5 V"
	fi
}
sim9_suivi() {	# à chaque tour, câble branché, hors arrêt de condition
	[ "$sim9" ] || return 0
	if [ "$mode" != ta ]; then
		say "simulation 9 V : finie, le cable n'est plus un chargeur secteur"; sim9= sim9lim= sim9max= sim9t0=
	elif [ "$health" != good ] || [ "$swell" != none ] || [ "$low" != 0 ]; then
		say "simulation 9 V : retour a 5 V (octet 0x08) : $health, $swell, froid $low"; sim9= sim9lim= sim9max= sim9t0=
	elif [ $(( $(date +%s) - sim9t0 )) -ge $HV_TIME ]; then
		say "simulation 9 V : retour a 5 V (octet 0x08) : $HV_TIME s en 9 V"; sim9= sim9lim= sim9max= sim9t0=
	elif [ -z "$sim9max" ] && [ "$tc" -ge $CHG_MAX ]; then
		sim9max=1 sim9lim=
		say "simulation 9 V : chargeur $tc >= $CHG_MAX : plafond dur, retour a 5 V (octet 0x08), reference, arret jusqu'a $CHG_OK et au rebranchement"
	elif [ "$sim9max" ]; then
		[ "$tc" -le $CHG_OK ] && { say "simulation 9 V : chargeur $tc <= $CHG_OK : plafond dur leve ; finie (un seul essai par branchement)"; sim9= sim9lim= sim9max= sim9t0=; }
	elif [ -z "$sim9lim" ] && [ "$tc" -ge $CHG_HOT ]; then
		sim9lim=1
		say "simulation 9 V : chargeur $tc >= $CHG_HOT : on resterait en 9 V, limite a $CHGLIM_IN / $CHGLIM_CC mA (CNFG_09 0x27, CNFG_02 0x1c)"
	elif [ "$sim9lim" ] && [ "$tc" -le $CHG_OK ]; then
		sim9lim=
		say "simulation 9 V : chargeur $tc <= $CHG_OK : ligne 9 V, $AFC_IN / $AFC_CC mA (CNFG_09 0x41, CNFG_02 0x2f)"
	fi
	return 0
}
# <<< sim9v

# courants du chargeur secteur (DCP) : Rp 1,5 A -> rp_current_rp2, comme Samsung
ta_lim() { if [ "$rp" -eq 2 ]; then IN=$USBRP_IN CC=$USBRP_CC; else IN=$TA_IN CC=$TA_CC; fi; }

# >>> attente
# attente <0|1> : l'attente entre deux tours, 3 s au plus, en six pas de 0,5 s.
# À chaque pas, BC_STATUS (0x25:0x08) est relu, une lecture I2C, et la main est
# rendue dès que la présence du câble n'est plus celle du tour (0 : pas de
# câble ; 1 : un câble reconnu, bit 7 et un type). Avant le 2026-12-07 :
# « sleep 3 », donc un câble branché ou débranché vu jusqu'à 3,1 s plus tard
# (tours mesurés au journal : 3,03 à 3,11 s). Rien d'autre ne change : mêmes
# tours, mêmes écritures, la demande de 9 V toujours au 2e tour.
attente() {
	_i=0
	while [ $_i -lt 6 ]; do
		sleep 0.5
		_i=$((_i + 1))
		lire8 0x25 0x08; _b=$R8
		[ "$_b" -ge 0 ] || continue
		if [ $((_b >> 7)) -eq 1 ] && [ $((_b & 3)) -ne 0 ]; then _p=1; else _p=0; fi
		[ $_p -eq "$1" ] || return 0
	done
}
# <<< attente

mode=sboot health=good swell=none low=0 chglim= mix= cvdrop= tried= ta_pass=0 afc_t0=
sim9= sim9lim= sim9max= sim9t0=
pass=0
while :; do
	chg_noyau
	# chien de garde du chargeur (man et on) : 1er tour, puis tous les 5 ;
	# plus aucune relance pendant un arrêt de condition
	if [ "$WRITE" ] && [ -z "$ARRETE" ]; then
		[ $((pass % 5)) -eq 0 ] && kick
		pass=$((pass + 1))
	fi
	lire8 0x25 0x08; bc=$R8
	lire8 0x25 0x0a; cc=$R8
	# type de câble : BC_STATUS seul ; Rp (CC_STATUS0) ne joue que sur SDP
	dcp=0 cdp=0 sdp=0 rp=0
	if [ "$bc" -ge 0 ] && [ $((bc >> 7)) -eq 1 ]; then
		[ "$cc" -ge 0 ] && rp=$(((cc >> 4) & 3))
		case $((bc & 3)) in 3) dcp=1 ;; 2) cdp=1 ;; 1) sdp=1 ;; esac
	fi
	case $rp in 1) rpn=500mA ;; 2) rpn=1.5A ;; 3) rpn=3A ;; *) rpn=aucun ;; esac
	logdue=0; [ $((t = ${t:-0} + 1)) -ge 20 ] && { logdue=1; t=0; }
	if [ $((dcp + cdp + sdp)) -eq 0 ]; then
		[ "$ARRETE" ] && [ -z "$REBRANCHE" ] && { REBRANCHE=1; say "arrete : cable debranche, reprise au rebranchement si la condition est passee"; }
		if [ "$mode" != sboot ]; then restore "plus de cable (BC_STATUS $bc)"; mode=sboot; fi
		if [ $logdue -eq 1 ]; then
			temperatures; tb=$TB tc=$TC tu=$TU
			say "sans cable, BC_STATUS $bc, batterie $tb, chargeur $tc, usb $tu (0,1 C)${WRITE:+ ; chien de garde relance $KICKS fois}"
		fi
		attente 0; continue
	fi
	temperatures; tb=$TB tc=$TC tu=$TU
	lire_vcell; vb=$VB
	temps="batterie $tb, chargeur $tc, usb $tu (0,1 C), VCELL $vb mV"

	# type de câble -> ligne de courants
	if [ $dcp -eq 1 ]; then
		[ "$mode" = afc ] || mode=ta
		ta_pass=$((ta_pass + 1))	# afc : la demande de 9 V au 2e tour au plus tôt
	elif [ $cdp -eq 1 ]; then mode=cdp
	else mode=sdp
	fi
	case $mode in
	ta) ta_lim ;; afc) IN=$AFC_IN CC=$AFC_CC ;;
	cdp) IN=$CDP_IN CC=$CDP_CC ;;
	sdp) if [ $rp -ge 2 ]; then IN=$USBRP_IN CC=$USBRP_CC; else IN=$SDP_IN CC=$SDP_CC; fi ;;
	esac

	# 1. santé (NTC illisible, USB, batterie), avec reprises
	old=$health
	if [ "$tb" -eq 9999 ] || [ "$tc" -eq 9999 ] || [ "$tu" -eq 9999 ]; then
		health=ntc
	elif [ "$tu" -ge $USB_HOT ] || { [ "$health" = usbhot ] && [ "$tu" -gt $USB_OK ]; }; then
		health=usbhot
	elif [ "$tb" -ge $HOT ]; then health=overheat
	elif [ "$tb" -le $COLD ]; then health=cold
	elif [ "$tb" -le $HOT_OK ] && [ "$tb" -ge $COLD_OK ]; then health=good
	elif [ "$health" = ntc ] || [ "$health" = usbhot ]; then
		# sortie d'un état NTC/USB dans une bande de reprise : comme Samsung
		# (sb.c:2878-2881), OVERHEAT si encore au-dessus de la reprise
		[ "$tb" -gt $HOT_OK ] && health=overheat || health=cold
	fi
	[ "$health" = "$old" ] || say "sante $old -> $health ($temps)"

	# 2. gonflement chaud, 3. froid (seulement en bonne santé)
	if [ "$health" = good ]; then
		if [ "$swell" = none ] && [ "$tb" -ge $SW_HOT ]; then
			swell=stop; say "gonflement chaud : $tb >= $SW_HOT, charge arretee"
		elif [ "$swell" != none ] && [ "$tb" -le $SW_OK ]; then
			swell=none; say "fin du gonflement chaud : $tb <= $SW_OK"
		elif [ "$swell" = stop ] && [ "$vb" -ge 0 ] && [ "$vb" -lt $SW_RECHG ]; then
			swell=rechg; cvdrop=1; say "gonflement chaud : VCELL $vb < $SW_RECHG mV, recharge a $SW_CV mV"
		fi
		if [ "$swell" = none ]; then
			oldlow=$low
			if [ "$tb" -le $LOW2 ] && [ "$low" != 2 ]; then low=2
			elif [ "$tb" -le $LOW1 ] && [ "$low" = 0 ]; then low=1
			elif [ "$tb" -ge $LOW1_OK ] && [ "$low" != 0 ]; then low=0
			elif [ "$tb" -ge $LOW2_OK ] && [ "$low" = 2 ]; then low=1
			fi
			[ "$low" = "$oldlow" ] || say "froid : palier $oldlow -> $low ($tb)"
		fi
	fi

	# 4 bis. plafond dur du chargeur en 9 V (CHG_MAX) ; levé à CHG_OK seulement
	if [ -z "$chgmax" ] && [ "$mode" = afc ] && [ "$tc" -ge $CHG_MAX ]; then chgmax=1; say "chargeur $tc >= $CHG_MAX en 9 V : plafond dur"
	elif [ "$chgmax" ] && [ "$tc" -le $CHG_OK ]; then chgmax=; say "chargeur $tc <= $CHG_OK : plafond dur leve"
	fi

	# arrêt de condition : rien n'est écrit ; reprise si le câble a été
	# débranché puis rebranché et que la condition est passée
	if [ "$ARRETE" ]; then
		if [ "$REBRANCHE" ] && [ "$health" = good ] && [ "$swell" = none ] && [ "$low" != 2 ] && [ -z "$chgmax" ]; then
			reprise
		else
			[ $logdue -eq 1 ] && say "arrete ($NCOND/$REPRISES) : $([ "$REBRANCHE" ] && echo "cable rebranche, attente de la condition, " || echo "pas encore debranche, ")sante $health, gonflement $swell, froid $low${chgmax:+, chargeur au plafond} ; $temps"
			attente 1; continue
		fi
	fi

	# 5. NTC du chargeur (9 V seulement) et mix
	if [ "$mode" = afc ]; then
		if [ -z "$chglim" ] && [ "$tc" -ge $CHG_HOT ]; then chglim=1; say "chargeur $tc >= $CHG_HOT en 9 V"
		elif [ "$chglim" ] && [ "$tc" -le $CHG_OK ]; then chglim=; say "chargeur $tc <= $CHG_OK, ligne 9 V"
		fi
	else
		chglim=
	fi
	if [ -z "$mix" ] && [ "$tb" -ge $MIX_BAT ] && [ "$tc" -ge $MIX_CHG ]; then mix=1; say "mix : batterie $tb, chargeur $tc"
	elif [ "$mix" ] && [ "$tb" -le $MIX_OK ]; then mix=; say "fin du mix : batterie $tb"
	fi

	# 9 V : retour à 5 V si la santé, le gonflement ou VBUS l'exigent
	if [ "$mode" = afc ]; then
		v9=$(vbadc)
		if [ "$health" != good ] || [ "$swell" != none ] || [ "$low" != 0 ]; then
			afc_5v "9 V quitte : $health, $swell, froid $low"; mode=ta chglim=
			ta_lim
		elif [ -n "$afc_t0" ] && [ $(( $(date +%s) - afc_t0 )) -ge $HV_TIME ]; then
			afc_5v "$HV_TIME s en 9 V (hv_charging_total_time l.15849)"; mode=ta chglim= afc_t0=
			ta_lim
		elif [ -z "$TEST_AFC" ] && [ "$v9" -lt 5 ]; then
			say "VBUS revenu a 5 V (vbadc $v9)"; mode=ta chglim= afc_t0=
			ta_lim
		fi
	fi

	# reel : le 9 V simulé suit sa conduite, au journal seulement
	sim9_suivi

	# consignes
	[ "$chglim" ] && { IN=$CHGLIM_IN; CC=$CHGLIM_CC; }
	if [ "$swell" = rechg ]; then [ $CC -gt $SW_CC ] && CC=$SW_CC
	elif [ "$low" = 2 ]; then [ $CC -gt $LOW2_CC ] && CC=$LOW2_CC
	elif [ "$low" = 1 ]; then [ $CC -gt $LOW1_CC ] && CC=$LOW1_CC
	fi
	[ "$mix" ] && [ $IN -gt $MIX_IN ] && IN=$MIX_IN
	# man, reel et afc : deux paliers seulement (règle 11, valeurs de C4 à
	# C8) : 1500 / 1500 (rp_current_rp2 l.15890) si la ligne en donne au
	# moins autant, sinon la référence (900 / 900, celle du BOOT dry)
	# afc, en 9 V et sans limite : la ligne 9V_TA (1650 / 2350, current_group_4)
	if [ "$LIMITE" ]; then
		if [ "$MODE" = afc ] && [ "$mode" = afc ] && [ $IN -eq $AFC_IN ] && [ $CC -eq $AFC_CC ]; then :
		# afc, en 9 V, chargeur chaud : 1000 / 1400 comme Samsung, on reste en 9 V
		elif [ "$MODE" = afc ] && [ "$mode" = afc ] && [ "$chglim" ] && [ $IN -eq $CHGLIM_IN ] && [ $CC -eq $CHGLIM_CC ]; then :
		elif [ $IN -ge $USBRP_IN ] && [ $CC -ge $USBRP_CC ]; then IN=$USBRP_IN CC=$USBRP_CC
		else IN=$S_IN CC=$S_CC
		fi
	fi
	why="$mode (Rp $rpn), sante $health, gonflement $swell, froid $low${chglim:+, chargeur limite}${chgmax:+, chargeur au plafond ($CHG_MAX)}${mix:+, mix}"

	# application : couper d'abord ; reprendre après tension et courants.
	# man, reel et afc : ni CNFG_00 ni CNFG_04 ; hors de la bonne santé, en
	# gonflement chaud ou au 2e palier du froid (<= 5 °C, Samsung : 330 mA),
	# arrêt de condition (référence, la charge s'arrête avec la relance du
	# chien de garde), reprise au rebranchement.
	if [ "$LIMITE" ] && { [ "$health" != good ] || [ "$swell" != none ] || [ "$low" = 2 ] || [ "$chgmax" ]; }; then
		arret_condition "$why"
		attente 1; continue
	elif [ "$health" != good ] || [ "$swell" = stop ]; then
		set_charge 0 "$why"
	else
		if [ "$swell" = rechg ]; then set_cv $SW_CV "$why"
		elif [ "$cvdrop" ]; then set_cv $CV_NORMAL "$why" && cvdrop=
		fi
		set_limits $IN $CC "$why"
		set_charge 1 "$why"
	fi

	# AFC 9 V (modes on et afc, conditions sûres) : au 2e tour du DCP au plus
	# tôt (Samsung : 500 ms après la détection), un seul essai
	if [ "$mode" = ta ] && [ -z "$tried" ] && [ "$ta_pass" -ge 2 ] && [ "$health" = good ] && [ "$swell" = none ] && [ "$low" = 0 ]; then
		tried=1
		if [ "$TEST_AFC" ]; then
			say "TEST (ZCHG_TEST_AFC=1, simulation) : AFC 9 V supposee reussie (entree $PRE_AFC_IN mA pendant le changement)"; mode=afc afc_t0=$(date +%s)
		elif [ -z "$AFC" ]; then
			say "AFC 9 V non tentee ($MODE) ; aurait vise entree $AFC_IN mA, charge $AFC_CC mA"
			[ "$MODE" = reel ] && sim9_demande
		elif [ "$tb" -lt $AFC_TRY ]; then
			# pendant le changement de tension : entrée 500 mA, charge gardée
			set_limits $PRE_AFC_IN $(( ${A_CC:-$((S_CC / 50))} * 50 )) "pendant la demande de 9 V (pre_afc_input_current l.15905)"
			a=$(afc 0x46) || a=
			set -- $a
			if [ $# -eq 2 ] && [ "$1" -eq 0 ] && [ "$2" -ge 5 ] && [ "$2" -le 7 ]; then
				say "afc 9 V : resultat 0, vbadc $2 ; ligne 9 V au tour suivant"
				mode=afc afc_t0=$(date +%s)
			else
				say "afc 9 V : ${a:+resultat $1, vbadc $2}${a:-pas de reponse} ; un seul essai, 5 V jusqu'au debranchement"
				v9=$(vbadc)
				[ "$v9" -ge 5 ] && afc_5v "vbadc $v9 sans succes"
			fi
		else
			say "AFC 9 V non tentee : batterie $tb >= $AFC_TRY"
		fi
	fi
	[ $logdue -eq 1 ] && say "$why ; BC_STATUS $bc, CC_STATUS0 $cc ; $temps${WRITE:+ ; chien de garde relance $KICKS fois}"
	attente 1
done
