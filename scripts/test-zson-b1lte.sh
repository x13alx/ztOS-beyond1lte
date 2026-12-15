#!/bin/bash
# test-zson-b1lte : le son au démarrage (zson-b1lte), son contrôle
# (controle_son) et le texte du pilote snd-zrn-abox-b1lte, essayés SANS root,
# sans téléphone ni matériel. Écrit pour ztOS 0.4 beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-11-24.
#
# zson-b1lte : faux /proc/cmdline, faux /sys et /proc/asound/cards (la carte et
# les paramètres du module apparaissent quand le faux modprobe charge le
# pilote), faux modprobe et faux amixer qui notent leurs appels, faux
# micrologiciels, faux os-release ; dossier d'état et /run temporaires. Les
# options sont celles de la couche (overlay-son/etc/modprobe.d/zson-b1lte.conf),
# puis des copies modifiées.
# controle_son (extrait tel quel du bloc « controles-couche » de layer.sh) :
# une fausse racine faite de overlay-son, avec les liens que layer.sh pose ;
# puis une faute à la fois.
# Complété le 2026-11-24 (branchement du son) : commande « session » (décision
# 2 de x13alx : Haut-parleurs au début de chaque session) ; branchement dans
# build-boot-b1lte.sh, build-b1lte-image.sh et layer.sh (texte).
# Le pilote ne se teste qu'en vrai : ici, seulement son texte (en-têtes, ce qui
# doit y être ou ne plus y être, les SHA-256 du document).
# Modifié le 2026-11-26 (ztOS 0.4.1, décisions de x13alx) : calibrage au
# démarrage, faux aplay (le silence), faux timeout (les écritures de
# dsp_calibrate* jouées comme le pilote : réussite, « occupé », lenteur,
# erreurs, mesures refusées), faux wpctl ; plafond de secours -24 dB (vol_cap
# et 624), contrôle au plafond (720), volume de session 66 %, délais bornés ;
# vol_max -96 ; alsactl neutralisé dans la fausse racine.
# Modifié le 2026-12-14 (ztOS 0.6, shell 14) : vol_max de la couche à -48
# (-6 dB) : contrôle au plafond 768.
# Modifié le 2026-12-02 (ztOS 0.4.2, décision de x13alx) : un noyau autre que
# celui de l'image ne charge rien, sans « bloque » ni « en-cours ».
# Modifié le 2026-12-06 (ztOS 0.5, branche micro-05) : mic_mode passé à
# modprobe (zboot.micro, /etc/ztos/micro.*, simulation par défaut), refusé dans
# zson-b1lte.conf ; texte du pilote (mic_allowed) et de build-boot-b1lte.sh.
#
#   bash scripts/test-zson-b1lte.sh
set -u
cd "$(dirname "$0")/.." || exit 1
D=$PWD/devices/samsung-beyond1lte
O=$D/overlay-son
ZS=$O/usr/local/sbin/zson-b1lte
ZGLIB=$PWD/devices/samsung-beyond1lte/overlay/usr/local/lib/ztos/zgarde-b1lte	# 0.5 : la garde commune
CONF=$O/etc/modprobe.d/zson-b1lte.conf
PILOTE=$PWD/kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
B=$T/bin; mkdir -p "$B"
# la version du noyau comme sur le téléphone (ztOS 0.4)
. scripts/version.sh || exit 1
KREL=7.1.0$ZTOS_KSUFFIX

# --- zson-b1lte ---------------------------------------------------------------
# faux modprobe : FM_FAIL (le module qui échoue), FM_CARTE (« - » : le pilote se
# charge mais aucune carte), FM_DSP (dsp_state du pilote), FM_CAP (« - » :
# vol_cap refusé en écriture) ; vol_max et vol_cap valent le vol_max des
# options, comme dans le pilote (params_check)
cat > "$B/modprobe" <<'EOF'
#!/bin/bash
echo "$*" >> "$Z/appels"
[ "${FM_FAIL:-}" != "$1" ] || exit 1
case " $* " in *" call_libre=1 "*) [ -z "${FM_REFUSE_CLES:-}" ] || exit 1 ;; esac
case $1 in
snd-zrn-abox-b1lte)
	P=$Z/sys/module/snd_zrn_abox_b1lte/parameters
	vm=$(sed -n 's/^options .* vol_max=\(-\{0,1\}[0-9]*\).*/\1/p' "$Z/zson.conf" | tail -n 1)
	mkdir -p "$P"; echo 0 > "$P/dry"; echo "$vm" > "$P/vol_max"
	if [ "${FM_CAP:-}" = - ]; then mkdir "$P/vol_cap"; else echo "$vm" > "$P/vol_cap"; fi
	echo "${FM_DSP:-bot:loaded rcv:loaded}" > "$P/dsp_state"
	echo none > "$P/dsp_cal_result"
	if [ "${FM_CARTE:-}" != - ]; then
		mkdir -p "$Z/proc/asound"
		printf ' 0 [ZrnAboxB1lte  ]: zrn-abox-b1lte - Galaxy S10\n                      Galaxy S10 (ABOX 2001, CS35L40)\n' > "$Z/proc/asound/cards"
	fi ;;
esac
EOF
cat > "$B/amixer" <<'EOF'
#!/bin/bash
echo "amixer $*" >> "$Z/appels"
[ -z "${FA_FAIL:-}" ]
EOF
# faux aplay (le silence) : les amplis passent « running » (FP_ETAT), sauf
# FP_RUN=- ; noté à l'arrêt (TERM) : « aplay arrêté »
cat > "$B/aplay" <<'EOF'
#!/bin/bash
echo "aplay $*" >> "$Z/appels"
P=$Z/sys/module/snd_zrn_abox_b1lte/parameters
[ "${FP_RUN:-}" = - ] || echo "${FP_ETAT:-bot:running rcv:running}" > "$P/dsp_state"
trap 'kill $s 2>/dev/null; echo "aplay arrêté" >> "$Z/appels"; exit 0' TERM
sleep 30 & s=$!
wait $s
EOF
# faux timeout : la durée notée ; l'écriture « bash -c 'echo 23 > …/dsp_calibrate*' »
# jouée comme le pilote, selon FC_BOT et FC_RCV : ok (défaut), busy (toujours
# « occupé »), busy1 (occupé une fois), lent (124 : délai dépassé), eio
# (erreur d'écriture), status2, bad (checksum), notkept, ohm9, ohm4, amb25,
# cspl1 ; le reste exécuté tel quel (aplay, wpctl)
cat > "$B/timeout" <<'EOF'
#!/bin/bash
d=$1; shift
if [ "$1" = bash ] && [ "$2" = -c ]; then
	amb=$5 f=$6; n=${f##*/}; P=${f%/*}
	echo "ecrit $n $amb (timeout $d)" >> "$Z/appels"
	case $n in
	dsp_calibrate) a=bot v=${FC_BOT:-ok} r=8470 o=6.0600 ;;
	dsp_calibrate_rcv) a=rcv v=${FC_RCV:-ok} r=8992 o=6.4300 ;;
	*) exec "$@" ;;
	esac
	if [ "$v" = busy1 ]; then
		[ -e "$Z/busy-$a" ] && v=ok || { : > "$Z/busy-$a"; v=busy; }
	fi
	st=1 ck= cs=0 k=kept ret=0
	case $v in
	busy) echo "bash: line 1: echo: write error: Device or resource busy" >&2; exit 1 ;;
	lent) exit 124 ;;
	eio) echo "bash: line 1: echo: write error: Input/output error" >&2; exit 1 ;;
	status2) st=2 k=not-kept ;;
	bad) ck=$((r + 7)) k=not-kept ;;
	notkept) k=not-kept ;;
	ohm9) r=12600 o=9.0100 ;;
	ohm4) r=5800 o=4.1400 ;;
	amb25) amb=25 ;;
	cspl1) cs=1 k=not-kept ;;
	esac
	[ -n "$ck" ] || ck=$((st + r))
	[ "$ck" = $((st + r)) ] && c=ok || c=bad
	echo "$a: ret $ret back 0 status $st r $r ($o ohm) ambient $amb checksum $ck ($c) cspl_state $cs $k trace 2@100 $st@900 end@1000" > "$P/dsp_cal_result"
	exit 0
fi
exec "$@"
EOF
# faux wpctl : la sortie par défaut FW_SINK (zrn-speakers), FW_FAIL : échec
cat > "$B/wpctl" <<'EOF'
#!/bin/bash
echo "wpctl $*" >> "$Z/appels"
case $1 in
inspect) printf 'id 41, type PipeWire:Interface:Node\n  * node.name = "%s"\n' "${FW_SINK:-zrn-speakers}" ;;
set-volume) [ -z "${FW_FAIL:-}" ] ;;
esac
EOF
chmod 755 "$B"/*

FWS="calliope_sram.bin calliope_sram_2.bin calliope_dram.bin calliope_dram_2.bin calliope2.dt
SoundBoosterParam.bin APDV_AUDIO_SLSI.bin txse1.bin rxse.bin txse2.bin
cs35l40-bot-dsp1-spk-prot.wmfw cs35l40-rcv-dsp1-spk-prot.wmfw
cs35l40-bot-dsp1-spk-prot.bin cs35l40-rcv-dsp1-spk-prot.bin
cs35l40-bot-dsp1-spk-prot-calib.bin cs35l40-rcv-dsp1-spk-prot-calib.bin"
Z=
neuf() {	# neuf : un téléphone neuf sous ztOS 0.4.1, tout en place
	local f
	Z=$(mktemp -d "$T/z.XXXXXX"); mkdir -p "$Z/sys" "$Z/proc" "$Z/run" "$Z/etat" "$Z/fw" "$Z/mod/$KREL/extra"
	for f in $FWS; do echo x > "$Z/fw/$f"; done
	: > "$Z/mod/$KREL/extra/snd-zrn-abox-b1lte.ko"
	printf 'NAME="ztOS"\nZTOS_KERNEL="%s #1"\n' "$KREL" > "$Z/os-release"
	cp "$CONF" "$Z/zson.conf"
	echo "console=ttySAC0 root=LABEL=ZR_ARCH" > "$Z/cmdline"
	: > "$Z/appels"
}
zs() {	# zs ARG : zson-b1lte dans le faux téléphone ; sortie dans $Z/sortie
	Z=$Z ZS_CMDLINE=$Z/cmdline ZS_OFF=$Z/son.off ZS_ETAT=$Z/etat ZS_RUN=$Z/run ZS_SYS=$Z/sys \
		ZS_PROC=$Z/proc ZS_KREL=$KREL ZS_MODULES=$Z/mod ZS_FW=$Z/fw ZS_CONF=$Z/zson.conf \
		ZS_OSREL=$Z/os-release ZS_MODPROBE=$B/modprobe ZS_AMIXER=$B/amixer ZS_SYNC=true \
		ZS_ATTENTE=1 ZS_ATTENTE_DSP=1 ZS_KMSG=$Z/kmsg \
		ZS_APLAY=$B/aplay ZS_TIMEOUT=$B/timeout ZS_WPCTL=$B/wpctl ZS_PAS=0 \
		ZS_ATTENTE_CHARGE=3 ZS_ATTENTE_RUN=3 ZS_ATTENTE_CAL=3 ZS_ATTENTE_SESSION=3 ZS_ZTOS=$Z/ztos ZS_DONNEES=$Z/donnees ZS_PRET=$Z/pret \
		ZS_LIB=$ZGLIB ZGARDE_BATT=$Z/zbatt ZGARDE_ATTENTE=0 \
		bash "$ZS" "$@" > "$Z/sortie" 2>&1
}
appels() { tr '\n' '|' < "$Z/appels"; }
par() { cat "$Z/sys/module/snd_zrn_abox_b1lte/parameters/$1" 2>/dev/null; }
MODS="soundcore|snd|snd-timer|snd-pcm|i2c-algo-bit|"
APLAY="aplay -q -D hw:ZrnAboxB1lte,0 -t raw -f S16_LE -r 48000 -c 2 --period-size=1920 --buffer-size=7680 /dev/zero|"
CAL="ecrit dsp_calibrate 23 (timeout 3)|ecrit dsp_calibrate_rcv 23 (timeout 3)|aplay arrêté|"
VOL768="amixer -q -c ZrnAboxB1lte cset name=Speaker Playback Volume 768|"
VOL624="amixer -q -c ZrnAboxB1lte cset name=Speaker Playback Volume 624|"
CLES="call_libre=1 vss_cp=1 call_mode=2 call_voies=1"	# son des appels, par défaut (0.6)
CHARGE="${MODS}snd-zrn-abox-b1lte mic_mode=1 $CLES|$APLAY$CAL$VOL768"
bloque_pour() {	# bloque_pour MOTIF : « bloque » posé avec ce motif, plus d'en-cours
	[ -e "$Z/etat/bloque" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q -- "$1" "$Z/etat/bloque" && grep -q -- "$1" "$Z/sortie"
}
# secours MOTIF : le calibrage a échoué pour MOTIF : -24 dB (vol_cap -192,
# contrôle 624), alerte <3> dans la sortie et le journal du noyau, ÉCHEC noté
# dans /run, le son chargé quand même, rien de bloqué, code 0 (s)
secours() {
	[ "$s" = 0 ] && [ "$(par vol_cap)" = -192 ] && grep -qF "$VOL624" <<<"$(appels)|" &&
		grep -q "^<3>zson-b1lte: ALERTE : calibrage raté : .*$1" "$Z/sortie" &&
		grep -q "^<3>zson-b1lte: ALERTE : calibrage raté" "$Z/kmsg" &&
		grep -q " ECHEC .*$1" "$Z/run/zson-b1lte.calibrage" &&
		[ -e "$Z/run/zson-b1lte.charge" ] && [ ! -e "$Z/etat/bloque" ] && [ -e "$Z/etat/en-cours" ]
}

echo "--- zson-b1lte"
neuf; zs charger
[ "$(appels)" = "$CHARGE" ] &&
	pass "chargement : cœur du son, pilote, silence, calibrage bot puis rcv à 23 °C, silence arrêté, contrôle 768 (-6 dB)" || fail "chargement : $(appels)"
[ -e "$Z/run/zson-b1lte.charge" ] && [ -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && grep -q "carte : 0 \[ZrnAboxB1lte \]: zrn-abox-b1lte - Galaxy S10" "$Z/sortie" &&
	pass "son chargé, carte « Galaxy S10 », marque en-cours posée" || fail "état : $(cat "$Z/sortie")"
grep -q "gains 17/17 (haut-parleurs) et 16 (écouteur), plafond vol_max -48" "$Z/sortie" &&
	pass "options de la couche lues : gains 17/17/16, vol_max -48 (-6 dB, 0.6)" || fail "options : $(grep contrôles "$Z/sortie")"
grep -q "calibrage réussi : ok bot 6.0600 rcv 6.4300 ohms" "$Z/sortie" && grep -q " ok bot 6.0600 rcv 6.4300$" "$Z/run/zson-b1lte.calibrage" &&
	[ "$(par vol_cap)" = -48 ] && ! grep -q ALERTE "$Z/sortie" &&
	pass "calibrage réussi : 6,06 et 6,43 ohms notés, vol_cap laissé à -48, aucune alerte" || fail "réussite : $(cat "$Z/sortie")"
grep -q "Speaker Playback Volume : 768 (plafond -48, soit -6 dB) ; vol_max -48, vol_cap -48" "$Z/sortie" &&
	pass "contrôle au plafond dit : 768, -6 dB" || fail "plafond dit : $(grep Speaker "$Z/sortie")"
grep -q "zson-b1lte: son chargé" "$Z/kmsg" && [ "$(grep -c . "$Z/kmsg")" -ge 10 ] && pass "chaque étape aussi dans le journal du noyau ($(grep -c . "$Z/kmsg") lignes)" || fail "kmsg"
zs interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && grep -q "garde levée" "$Z/sortie" && pass "interface atteinte, protection chargée : garde levée" || fail "garde : $(cat "$Z/sortie")"
# aucun silence ne reste (aplay arrêté avant le contrôle, avant la fin)
pgrep -f "$B/aplay" >/dev/null && fail "un faux aplay tourne encore" || pass "plus aucun aplay après charger"

for s in "bot:running rcv:loaded" "bot:running rcv:running"; do
	neuf; FM_DSP=$s zs charger; zs interface-atteinte
	[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && pass "protection « $s » : garde levée" || fail "« $s » : $(cat "$Z/sortie")"
done
for s in "bot:loading rcv:loaded" "bot:failed rcv:running" "bot:off rcv:loaded" "bot:loaded"; do
	neuf; FM_DSP=$s zs charger; zs interface-atteinte
	bloque_pour "protection" && grep -q "$s" "$Z/etat/bloque" && pass "protection « $s » : bloque (raison : protection)" || fail "« $s » : $(ls "$Z/etat") $(cat "$Z/sortie")"
done

# --- calibrage (ztOS 0.4.1) : chaque échec donne -24 dB et une alerte, jamais
# un blocage ; chaque attente bornée
cas() {	# cas DESCRIPTION MOTIF [VAR=VAL…] : charger avec ces variables, puis secours MOTIF
	local d=$1 m=$2; shift 2
	neuf; (export "$@"; zs charger); s=$?
	if secours "$m"; then pass "calibrage : $d : -24 dB, alerte, son chargé, rien de bloqué"; else fail "calibrage : $d : s=$s vol_cap=$(par vol_cap) $(appels) / $(cat "$Z/sortie")"; fi
}
cas "protection en échec (bot:failed)" "protection en échec avant le calibrage" FM_DSP="bot:failed rcv:loaded"
cas "protection pas chargée (loading, 3 tours)" "protection pas chargée après 3 s" FM_DSP="bot:loading rcv:loading"
cas "un seul ampli" "protection pas chargée" FM_DSP="bot:loaded"
cas "amplis jamais « running » malgré le silence" "pas « running » après 3 s de silence" FP_RUN=-
cas "un seul ampli « running »" "pas « running »" FP_ETAT="bot:running rcv:loaded"
cas "haut-parleur du bas toujours « occupé »" "bot : dsp_calibrate « occupé » pendant 3 s" FC_BOT=busy
cas "écriture trop lente (timeout, 124)" "bot : dsp_calibrate en erreur ou trop lent (3 s)" FC_BOT=lent
cas "erreur d'écriture du pilote (EIO) : pas de nouvel essai" "bot : dsp_calibrate en erreur ou trop lent" FC_BOT=eio
[ "$(grep -c '^ecrit dsp_calibrate ' "$Z/appels")" = 1 ] && pass "EIO : une seule écriture (seul « occupé » est réessayé)" || fail "EIO : $(appels)"
cas "status 2 (mesure incomplète)" "bot : résultat refusé" FC_BOT=status2
cas "checksum faux" "bot : résultat refusé" FC_BOT=bad
cas "mesure non gardée par le pilote (not-kept)" "bot : résultat refusé" FC_BOT=notkept
cas "écouteur à 9,01 ohms (au-dessus de 8)" "rcv : résultat refusé" FC_RCV=ohm9
cas "bas à 4,14 ohms (sous 5)" "bot : résultat refusé" FC_BOT=ohm4
cas "ambiante relue 25 au lieu de 23" "rcv : résultat refusé" FC_RCV=amb25
cas "CSPL_STATE 1 (réglage refusé)" "bot : résultat refusé" FC_BOT=cspl1
cas "écouteur en erreur après un bas réussi" "rcv : dsp_calibrate_rcv en erreur" FC_RCV=eio
grep -q "aplay arrêté" "$Z/appels" && pass "échec de l'écouteur : le silence est arrêté quand même" || fail "silence non arrêté : $(appels)"
neuf; FC_BOT=busy1 zs charger; s=$?
[ "$(grep -c '^ecrit dsp_calibrate ' "$Z/appels")" = 2 ] && [ "$(par vol_cap)" = -48 ] && grep -qF "$VOL768" <<<"$(appels)|" &&
	pass "« occupé » une fois puis réussi : réessayé, 768, pas d'alerte" || fail "busy1 : $(appels)"
neuf; FC_BOT=busy zs charger
[ "$(grep -c '^ecrit dsp_calibrate ' "$Z/appels")" = 4 ] && ! grep -q '^ecrit dsp_calibrate_rcv' "$Z/appels" &&
	pass "« occupé » : 4 essais au plus (ZS_ATTENTE_CAL 3), l'écouteur pas essayé" || fail "busy : $(appels)"
neuf; FM_CAP=- FC_BOT=eio zs charger; s=$?
[ "$s" = 0 ] && grep -q "ALERTE : calibrage raté : .* ET vol_cap -192 refusé par le pilote" "$Z/sortie" && grep -qF "$VOL624" <<<"$(appels)|" &&
	[ -e "$Z/run/zson-b1lte.charge" ] && [ ! -e "$Z/etat/bloque" ] &&
	pass "vol_cap refusé par le pilote : alerte, contrôle quand même à 624" || fail "vol_cap refusé : $(cat "$Z/sortie")"
neuf; sed -i 's/vol_max=-48/vol_max=-96/' "$Z/zson.conf"; zs charger
grep -qF "amixer -q -c ZrnAboxB1lte cset name=Speaker Playback Volume 720|" <<<"$(appels)|" && pass "vol_max -96 (palier de la 0.4.1) et calibrage réussi : contrôle 720 (-12 dB)" || fail "720 : $(appels)"
neuf; sed -i 's/vol_max=-48/vol_max=-192/' "$Z/zson.conf"; FC_BOT=eio zs charger
grep -qF "$VOL624" <<<"$(appels)|" && [ "$(par vol_cap)" = -192 ] && pass "vol_max -192 et échec : 624" || fail "-192 : $(appels)"
neuf; sed -i 's/vol_max=-48/vol_max=-320/' "$Z/zson.conf"; FC_BOT=eio zs charger
grep -qF "amixer -q -c ZrnAboxB1lte cset name=Speaker Playback Volume 496|" <<<"$(appels)|" &&
	pass "vol_max -320 (sous -24 dB) et échec : le plafond plus bas est gardé (496)" || fail "-320 : $(appels)"
neuf; FA_FAIL=1 zs charger; s=$?
[ "$s" = 0 ] && [ -e "$Z/run/zson-b1lte.charge" ] && [ ! -e "$Z/etat/bloque" ] && grep -q "^<3>zson-b1lte: ALERTE : Speaker Playback Volume non réglé" "$Z/sortie" &&
	pass "amixer en échec : alerte, le son reste chargé (le pilote part de -40 dB)" || fail "amixer : $(cat "$Z/sortie")"
# le pire cas des attentes, en tours : il doit tenir dans TimeoutStartSec
# (150) de zson-b1lte.service avec les valeurs par défaut
pire=$(bash -c '. <(sed -n "/^ZS_ATTENTE=/p; /^ZS_ATTENTE_CHARGE=/p; /^ZS_ATTENTE_RUN=/p; /^ZS_ATTENTE_CAL=/p" "$1")
	echo $((ZS_ATTENTE + ZS_ATTENTE_CHARGE + ZS_ATTENTE_RUN + 4 * ZS_ATTENTE_CAL))' _ "$ZS")
sil=$(sed -n 's/^ZS_SILENCE_MAX=${ZS_SILENCE_MAX:-\([0-9]*\)}$/\1/p' "$ZS")
cal=$(bash -c '. <(sed -n "/^ZS_ATTENTE_RUN=/p; /^ZS_ATTENTE_CAL=/p" "$1"); echo $((ZS_ATTENTE_RUN + 4 * ZS_ATTENTE_CAL))' _ "$ZS")
[ "$pire" -le 120 ] && grep -qx 'TimeoutStartSec=150' "$O/etc/systemd/system/zson-b1lte.service" && [ "$sil" -gt "$cal" ] &&
	pass "délais : pire cas $pire s (< 150 de l'unité, marge pour les modprobe), silence $sil s > $cal s d'attentes" || fail "délais : $pire / $sil / $cal"
! grep -qE '^[[:space:]]*(Requires|Requisite|BindsTo|PartOf|Wants)=' "$O/etc/systemd/system/zson-b1lte.service" &&
	grep -qx 'Before=greetd.service' "$O/etc/systemd/system/zson-b1lte.service" &&
	pass "zson-b1lte.service : Before=greetd seulement, aucune dépendance forte" || fail "unité : dépendances"

neuf; echo "console=ttySAC0 zboot.son=off root=LABEL=ZR_ARCH" > "$Z/cmdline"; zs charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "zboot.son=off" "$Z/sortie" && pass "interrupteur zboot.son=off : rien chargé" || fail "zboot.son=off : $(appels)"
neuf; echo "console=ttySAC0 zboot.son=offx" > "$Z/cmdline"; zs charger
[ "$(appels)" = "$CHARGE" ] && pass "« zboot.son=offx » n'est pas l'interrupteur" || fail "offx"
neuf; echo "console=ttySAC0 zboot.wlan=off" > "$Z/cmdline"; zs charger
[ "$(appels)" = "$CHARGE" ] && pass "« zboot.wlan=off » ne coupe pas le son" || fail "wlan=off"
neuf; : > "$Z/son.off"; zs charger
[ -z "$(appels)" ] && grep -q "son.off existe" "$Z/sortie" && pass "interrupteur /etc/ztos/son.off : rien chargé" || fail "son.off : $(appels)"

neuf; echo "2026-11-24 10:00:00 " > "$Z/etat/en-cours"; zs charger
[ "$(appels)" = "$CHARGE" ] && [ "$(cat "$Z/etat/echecs" 2>/dev/null)" = 1 ] && [ ! -e "$Z/etat/bloque" ] &&
	grep -q "blocage : le démarrage du 2026-11-24 10:00:00 n'est pas allé jusqu'au bout .* : 1er échec, nouvel essai" "$Z/sortie" &&
	pass "garde (0.5) : 1er démarrage interrompu : compté (echecs 1), nouvel essai, chargé" || fail "garde : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
neuf; echo "2026-11-24 10:00:00 " > "$Z/etat/en-cours"; echo 1 > "$Z/etat/echecs"; zs charger
[ -z "$(appels)" ] && bloque_pour "blocage" && grep -q "2026-11-24 10:00:00 .*; 2 échecs de suite$" "$Z/etat/bloque" && [ ! -e "$Z/etat/echecs" ] &&
	[ -e "$Z/run/zson-b1lte.bloque" ] &&
	pass "garde : 2e de suite : rien chargé, bloque (raison : blocage, 2 échecs de suite), /run/zson-b1lte.bloque" || fail "garde 2e : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
zs charger
[ -z "$(appels)" ] && grep -q "bloqué depuis .*blocage.*volet tenu 3 s puis tiré vers le bas" "$Z/sortie" && pass "garde : toujours rien au démarrage suivant, raison et reprise dites" || fail "garde 2 : $(cat "$Z/sortie")"
rm "$Z/etat/bloque"; zs charger
[ "$(appels)" = "$CHARGE" ] && pass "garde : après rm bloque, chargement" || fail "garde 3 : $(appels)"
neuf; printf '2026-12-05 10:00:00\nbatterie capacity=8 online=0 voltage_now=3600000\n' > "$Z/etat/en-cours"; echo 1 > "$Z/etat/echecs"; zs charger
[ "$(appels)" = "$CHARGE" ] && [ ! -e "$Z/etat/bloque" ] && [ "$(cat "$Z/etat/echecs")" = 1 ] && [ -e "$Z/etat/coupure" ] &&
	grep -q "batterie presque vide (.*capacity=8.*) : coupure d'alimentation, pas un échec" "$Z/sortie" &&
	pass "(a) marque restée, batterie à 8 % : coupure d'alimentation, pas comptée, chargé" || fail "alim : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
neuf; mkdir -p "$Z/zbatt"; echo 63 > "$Z/zbatt/capacity"; echo 0 > "$Z/zbatt/online"; echo 3950000 > "$Z/zbatt/voltage_now"; zs charger
[ "$(sed -n 2p "$Z/etat/en-cours" 2>/dev/null)" = "batterie capacity=63 online=0 voltage_now=3950000" ] &&
	pass "marque : batterie lue dans /run/zbatt" || fail "marque : $(ls "$Z/etat")"

neuf; zs charger; zs charger
[ "$(appels)" = "$CHARGE" ] && grep -q "déjà chargé (dry=0)" "$Z/sortie" &&
	pass "pilote déjà chargé (sans redémarrage) : pas de second modprobe ni de second calibrage" || fail "double : $(appels)"

# contrôles : un échec net, avant tout modprobe
controle() {	# controle DESCRIPTION MOTIF : après la préparation, aucun modprobe et « bloque »
	zs charger
	[ -z "$(appels)" ] && bloque_pour "$2" && [ ! -e "$Z/run/zson-b1lte.charge" ] && pass "contrôle : $1" || fail "contrôle $1 : $(appels) / $(cat "$Z/sortie")"
}
neuf; rm "$Z/fw/cs35l40-rcv-dsp1-spk-prot.bin"; controle "réglage CS35L40 absent : bloque" "micrologiciel absent : .*cs35l40-rcv-dsp1-spk-prot.bin"
neuf; rm "$Z/fw/calliope2.dt"; controle "calliope2.dt absent : bloque" "micrologiciel absent"
neuf; : > "$Z/fw/calliope_dram.bin"; controle "micrologiciel vide : bloque" "micrologiciel absent"
# noyau autre que celui de l'image (ztOS 0.4.2, décision de x13alx du
# 2026-12-02) : rien chargé pour ce démarrage, mais NI « bloque » NI
# « en-cours » ; le son revient seul avec le noyau de l'image
autre_noyau() {	# autre_noyau DESCRIPTION MOTIF
	zs charger
	[ -z "$(appels)" ] && [ -z "$(ls -A "$Z/etat")" ] && [ ! -e "$Z/run/zson-b1lte.charge" ] &&
		grep -q "NON chargé pour ce démarrage : noyau $KREL, pas celui de l'image ($2)" "$Z/sortie" &&
		grep -q "rien n'est bloqué" "$Z/kmsg" && pass "noyau : $1" || fail "noyau $1 : $(appels) / $(ls "$Z/etat") / $(cat "$Z/sortie")"
}
neuf; printf 'ZTOS_KERNEL="7.1.0-zboot-b1 #1"\n' > "$Z/os-release"; autre_noyau "d'une autre image : non chargé, rien bloqué" "ZTOS_KERNEL 7.1.0-zboot-b1"
neuf; rm "$Z/os-release"; autre_noyau "os-release absent : non chargé, rien bloqué" "ZTOS_KERNEL absent"
neuf; printf 'ZTOS_KERNEL="7.1.0-zboot-b1 #1"\n' > "$Z/os-release"; zs charger; zs charger
[ -z "$(appels)" ] && [ -z "$(ls -A "$Z/etat")" ] && pass "noyau : deux démarrages de suite sur un autre noyau, toujours rien bloqué" || fail "noyau x2 : $(ls "$Z/etat")"
printf 'NAME="ztOS"\nZTOS_KERNEL="%s #1"\n' "$KREL" > "$Z/os-release"; zs charger
[ "$(appels)" = "$CHARGE" ] && [ -e "$Z/run/zson-b1lte.charge" ] && pass "noyau : retour au noyau de l'image, le son se charge sans rm" || fail "noyau retour : $(appels)"
neuf; echo "2026-11-24 10:00:00 " > "$Z/etat/en-cours"; printf 'ZTOS_KERNEL="7.1.0-zboot-b1 #1"\n' > "$Z/os-release"; zs charger
[ -z "$(appels)" ] && [ -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] &&
	pass "noyau : un « en-cours » laissé avant n'est ni retiré ni changé en « bloque » sur un autre noyau" || fail "noyau en-cours : $(ls "$Z/etat")"
neuf; rm "$Z/mod/$KREL/extra/snd-zrn-abox-b1lte.ko"; controle "module absent : bloque" "module absent"
neuf; rm "$Z/zson.conf"; controle "options absentes : bloque" "options absentes"
for c in "gain_dual_bot=17 :gain_dual_bot :absente" "gain_handset_rcv=16 :gain_handset_rcv=21 :hors de 1 à 20" \
		"gain_dual_rcv=17 :gain_dual_rcv=0 :hors de 1 à 20" "gain_dual_rcv=17 :gain_dual_rcv=17x :gain_dual_rcv « 17x »" \
		"vol_max=-48 :vol_max=-40 :vol_max « -40 »" "vol_max=-48 :vol_max=0 :jamais au-dessus de -6 dB" \
		"vol_max=-48 :vol_max=-817 :vol_max « -817 »" "vol_max=-48 :vol_max=--1 :vol_max « --1 »" \
		"vol_max=-48 : :vol_max «  »" "amp_dsp=3:amp_dsp=3 dry=1:option dry=1"; do
	a=${c%% :*}; r=${c#* :}; b=${r%% :*}; m=${r#* :}
	[ "$a" != "amp_dsp=3:amp_dsp=3 dry=1:option dry=1" ] || { a=amp_dsp=3; b="amp_dsp=3 dry=1"; m="option dry=1"; }
	neuf; sed -i "s/$a/$b/" "$Z/zson.conf"; controle "options « $a » devenu « $b » : bloque" "$m"
done
neuf; sed -i 's/^options/# options/' "$Z/zson.conf"; controle "ligne options en commentaire : bloque" "gain_dual_bot «  »"
neuf; sed -i 's/vol_max=-48/vol_max=-48 dry=0/' "$Z/zson.conf"; zs charger
[ "$(appels)" = "$CHARGE" ] && pass "dry=0 écrit dans les options : accepté" || fail "dry=0 : $(cat "$Z/sortie")"

# micros (ztOS 0.5) : mic_mode passé à modprobe, simulation par défaut
micro() {	# micro ATTENDU DESCRIPTION [cmdline] [fichiers micro.*…]
	local a=$1 d=$2 c=$3 f; shift 3
	neuf; mkdir -p "$Z/ztos"
	[ -z "$c" ] || echo "console=ttySAC0 root=LABEL=ZR_ARCH $c" > "$Z/cmdline"
	for f in "$@"; do : > "$Z/ztos/micro.$f"; done
	zs charger
	if grep -qxF "snd-zrn-abox-b1lte mic_mode=$a $CLES" "$Z/appels" && grep -q "mic_mode=$a)" "$Z/sortie"; then
		pass "micros : $d -> mic_mode=$a"
	else
		fail "micros : $d : $(appels)"
	fi
}
micro 1 "rien (défaut : simulation)" ""
micro 0 "zboot.micro=off" "zboot.micro=off"
micro 1 "zboot.micro=dry" "zboot.micro=dry"
micro 2 "zboot.micro=probe" "zboot.micro=probe"
micro 3 "zboot.micro=on" "zboot.micro=on"
micro 1 "zboot.micro=n'importe (valeur inconnue)" "zboot.micro=3"
micro 2 "/etc/ztos/micro.probe" "" probe
micro 3 "/etc/ztos/micro.on (l'emporte sur micro.probe)" "" probe on
micro 0 "micro.off l'emporte sur zboot.micro=on" "zboot.micro=on" off
micro 2 "la ligne de commande passe avant micro.on" "zboot.micro=probe" on
micro 3 "deux zboot.micro : le dernier" "zboot.micro=off zboot.micro=on"
# son des appels (ztOS 0.6, shell 14) : ALLUMÉ par défaut (décision de x13alx
# du 2026-12-14), coupé par zboot.son_appel=off ou son-appel.off, garde de
# démarrage. CHARGE (plus haut) porte déjà les quatre clés.
ZDON() { mkdir -p "$Z/donnees" "$Z/ztos"; }
SANS="snd-zrn-abox-b1lte mic_mode=1"
neuf; zs charger
grep -qxF "$SANS $CLES" "$Z/appels" && [ -s "$Z/etat/appel-essai" ] && grep -q "son des appels : allumé (par défaut)" "$Z/sortie" && [ "$(cat "$Z/run/zson-b1lte.appel")" = allume ] &&
	pass "son des appels par défaut : les quatre clés au pilote, marque appel-essai écrite avant, témoin « allume »" || fail "son des appels par défaut : $(appels) ; $(cat "$Z/sortie")"
mkdir -p "$Z/run"; : > "$Z/run/zson-b1lte.charge"; zs interface-atteinte
[ ! -e "$Z/etat/appel-essai" ] && [ ! -e "$Z/etat/appel-retenu" ] && grep -q "son des appels : interface atteinte" "$Z/sortie" &&
	pass "interface atteinte : marque appel-essai retirée" || fail "interface atteinte : $(ls "$Z/etat") ; $(cat "$Z/sortie")"
neuf; mkdir -p "$Z/etat"; echo "2026-12-14 10:00:00 son des appels" > "$Z/etat/appel-essai"; zs charger
grep -qxF "$SANS" "$Z/appels" && [ -e "$Z/etat/appel-retenu" ] && [ ! -e "$Z/etat/appel-essai" ] && grep -q "retenu depuis 2026-12-14 10:00:00" "$Z/sortie" && [ -e "$Z/run/zson-b1lte.charge" ] &&
	[ "$(cat "$Z/run/zson-b1lte.appel")" = "retenu 2026-12-14 10:00:00" ] &&
	pass "marque appel-essai restée d'un démarrage : appel-retenu, pilote SANS les clés, le reste du son marche, témoin « retenu »" || fail "garde des appels : $(appels) ; $(cat "$Z/sortie")"
: > "$Z/appels"; rm -f "$Z/run/zson-b1lte.charge" "$Z/etat/en-cours"; rm -rf "$Z/sys" "$Z/proc"; zs charger
grep -qxF "$SANS" "$Z/appels" && [ -e "$Z/etat/appel-retenu" ] && [ ! -e "$Z/etat/appel-essai" ] &&
	pass "appel-retenu tient aux démarrages suivants (jusqu'au rm par x13alx)" || fail "appel-retenu au démarrage suivant : $(appels) ; $(cat "$Z/sortie")"
for ou in donnees ztos; do
	neuf; ZDON; : > "$Z/$ou/son-appel.off"; zs charger
	grep -qxF "$SANS" "$Z/appels" && [ ! -e "$Z/etat/appel-essai" ] && grep -q "coupé (son-appel.off)" "$Z/sortie" && [ "$(cat "$Z/run/zson-b1lte.appel")" = "coupe son-appel.off" ] &&
		pass "son-appel.off ($ou) : coupé, pilote sans les clés, aucune marque, témoin « coupe »" || fail "son-appel.off ($ou) : $(appels)"
done
neuf; echo "console=ttySAC0 root=LABEL=ZR_ARCH zboot.son_appel=off" > "$Z/cmdline"; zs charger
grep -qxF "$SANS" "$Z/appels" && [ ! -e "$Z/etat/appel-essai" ] && grep -q "coupé (zboot.son_appel=off)" "$Z/sortie" &&
	pass "zboot.son_appel=off sur la ligne de commande : coupé" || fail "zboot.son_appel=off : $(appels)"
neuf; echo "console=ttySAC0 zboot.son_appel=offx" > "$Z/cmdline"; zs charger
grep -qxF "$SANS $CLES" "$Z/appels" && pass "zboot.son_appel=offx (pas le mot exact) : allumé" || fail "offx : $(appels)"
neuf; ZDON; : > "$Z/donnees/son-appel.on"; zs charger
grep -qxF "$SANS $CLES" "$Z/appels" && pass "son-appel.on (ancien témoin de la 0.6 en cours) : sans effet, allumé comme sans lui" || fail "son-appel.on : $(appels)"
# le module refusé AVEC les clés (faux modprobe : FM_REFUSE_CLES) : rechargé sans
neuf; FM_REFUSE_CLES=1 zs charger
[ "$(grep -c '^snd-zrn-abox-b1lte' "$Z/appels")" = 2 ] && grep -qxF "$SANS $CLES" "$Z/appels" && grep -qxF "$SANS" "$Z/appels" &&
	[ -e "$Z/etat/appel-retenu" ] && [ ! -e "$Z/etat/appel-essai" ] && [ ! -e "$Z/etat/bloque" ] && [ -e "$Z/run/zson-b1lte.charge" ] && grep -q "ALERTE : module refusé avec le son des appels" "$Z/sortie" &&
	pass "module refusé avec les clés d'appel : rechargé sans elles, appel-retenu, le son de tous les jours marche, rien bloqué" || fail "refus avec les clés : $(appels) ; $(cat "$Z/sortie")"
for k in seance_son=1 call_libre=1 vss_cp=1 call_mode=2 call_voies=1 fw_no_uf_report=1; do
	neuf; echo "options snd-zrn-abox-b1lte $k" >> "$Z/zson.conf"; zs charger
	[ "$(appels)" = "" ] && bloque_pour "option $k dans .* interdite" && pass "$k dans zson-b1lte.conf : refusé (bloque), rien chargé" || fail "$k dans la conf : $(appels) ; $(cat "$Z/sortie")"
done
neuf; echo "options snd-zrn-abox-b1lte mic_mode=3" >> "$Z/zson.conf"; zs charger
[ "$(appels)" = "" ] && bloque_pour "mic_mode=3 dans .* interdite" && pass "mic_mode dans zson-b1lte.conf : refusé (bloque), rien chargé" ||
	fail "mic_mode dans la conf : $(appels)"
neuf; mkdir -p "$Z/ztos"; : > "$Z/ztos/micro.probe"; zs etat
grep -q "micros (prochain chargement) : probe 2" "$Z/sortie" && pass "etat : mode des micros dit (probe 2)" || fail "etat micros : $(cat "$Z/sortie")"

# échecs pendant le chargement
neuf; FM_FAIL=snd zs charger
[ "$(appels)" = "soundcore|snd|" ] && bloque_pour "modprobe snd a échoué" && pass "modprobe snd refusé : arrêt, bloque" || fail "snd : $(appels)"
neuf; FM_FAIL=snd-zrn-abox-b1lte zs charger
[ "$(appels)" = "${MODS}snd-zrn-abox-b1lte mic_mode=1 $CLES|snd-zrn-abox-b1lte mic_mode=1|" ] && bloque_pour "même sans le son des appels" && pass "pilote refusé avec puis sans les clés d'appel : bloque (raison : module refusé)" || fail "pilote : $(appels)"
neuf; FM_CARTE=- zs charger
[ "$(appels)" = "${MODS}snd-zrn-abox-b1lte mic_mode=1 $CLES|" ] && bloque_pour "carte absente" && [ ! -e "$Z/run/zson-b1lte.charge" ] &&
	pass "carte absente après l'attente : bloque, ni silence, ni calibrage, ni amixer" || fail "carte : $(appels)"

neuf; echo x > "$Z/etat/en-cours"; zs interface-atteinte
[ -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && pass "interface atteinte SANS son chargé : la marque reste" || fail "marque retirée à tort"
neuf; zs charger; avant=$(cd "$Z" && find . -type f -exec sha256sum {} + | sort)
zs etat
apres=$(cd "$Z" && find . -type f ! -name sortie -exec sha256sum {} + | sort)
[ "$(grep -v ' ./sortie$' <<<"$avant")" = "$apres" ] && grep -q "interrupteur : son permis" "$Z/sortie" && grep -q "vol_max : -48" "$Z/sortie" &&
	grep -q "vol_cap : -48" "$Z/sortie" && grep -q "calibrage : .* ok bot 6.0600 rcv 6.4300" "$Z/sortie" &&
	grep -q "module snd_zrn_abox_b1lte : chargé" "$Z/sortie" && pass "etat : résumé (plafonds, calibrage), rien écrit" || fail "etat : $(cat "$Z/sortie")"
neuf; : > "$Z/etat/bloque"; echo "2026-11-24 10:00:00 contrôle : x" > "$Z/etat/bloque"; zs etat
grep -q "garde : BLOQUÉ depuis 2026-11-24 10:00:00 contrôle : x" "$Z/sortie" && pass "etat : garde bloquée et sa raison" || fail "etat bloque"
neuf; zs; [ $? = 2 ] && [ -z "$(appels)" ] && pass "sans argument : usage, code 2" || fail "usage"
# session (décision 2, et 0.4.1) : Earpiece Only à off si la carte est là, puis
# 66 % (20 graduations sur 30) une fois Haut-parleurs sortie par défaut ;
# jamais de modprobe ni de marque
SESS="amixer -q -c ZrnAboxB1lte cset name=Earpiece Only off|wpctl inspect @DEFAULT_AUDIO_SINK@|wpctl set-volume @DEFAULT_AUDIO_SINK@ 66%|"
neuf; zs charger; : > "$Z/appels"; zs session
[ "$(appels)" = "$SESS" ] && grep -q "Earpiece Only à off" "$Z/sortie" && grep -q "Haut-parleurs à 66% (20 graduations sur 30)" "$Z/sortie" &&
	pass "session : Earpiece Only à off, puis Haut-parleurs à 66 % (wpctl)" || fail "session : $(appels) / $(cat "$Z/sortie")"
[ -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/bloque" ] && pass "session : la garde n'est pas touchée" || fail "session : garde touchée"
neuf; zs charger; : > "$Z/appels"; FW_SINK=zrn-ecouteur zs session; s=$?
[ "$s" = 0 ] && [ "$(grep -c '^wpctl inspect' "$Z/appels")" = 4 ] && ! grep -q set-volume "$Z/appels" &&
	grep -q "Haut-parleurs pas sortie par défaut après 3 s, volume laissé" "$Z/sortie" &&
	pass "session : autre sortie par défaut, 4 essais au plus, volume laissé, code 0" || fail "session écouteur : $s $(appels)"
neuf; zs charger; : > "$Z/appels"; FW_FAIL=1 zs session; s=$?
[ "$s" = 0 ] && grep -q "volume non réglé par wpctl" "$Z/sortie" && pass "session : wpctl en échec, dit, code 0" || fail "session wpctl : $s"
neuf; zs session; s=$?
[ "$s" = 0 ] && [ -z "$(appels)" ] && grep -q "pas de carte ZrnAboxB1lte" "$Z/sortie" &&
	pass "session sans carte (son coupé) : rien, code 0" || fail "session sans carte : $s $(appels)"
neuf; zs charger; : > "$Z/appels"; FA_FAIL=1 zs session; s=$?
[ "$s" = 0 ] && grep -q "non réglé par amixer" "$Z/sortie" && grep -q "set-volume" "$Z/appels" && pass "session : amixer en échec, dit, volume réglé quand même, code 0" || fail "session amixer : $s"
neuf; : > "$Z/son.off"; echo 'x' > "$Z/etat/bloque"; zs session
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && pass "session : jamais de modprobe (son coupé, bloqué)" || fail "session modprobe : $(appels)"
# 0.6 : le signal « haut-parleurs prêts » pour le son de démarrage (shell 4)
neuf; zs charger; zs session
[ -s "$Z/pret" ] && [ ! -e "$Z/pret.neuf" ] && grep -q "Haut-parleurs sortie par défaut après 0 s : .*pret écrit" "$Z/sortie" &&
	pass "session : signal zson-haut-parleurs.pret écrit quand Haut-parleurs est la sortie par défaut" || fail "signal : $(cat "$Z/sortie")"
neuf; zs charger; echo vieux > "$Z/pret"; FW_SINK=zrn-ecouteur zs session
[ ! -e "$Z/pret" ] && pass "session : pas de Haut-parleurs par défaut : pas de signal (celui d'une session d'avant retiré)" || fail "signal sans Haut-parleurs"
neuf; zs charger; FW_FAIL=1 zs session
[ -s "$Z/pret" ] && pass "session : volume non réglé : le signal est écrit quand même (la sortie est là)" || fail "signal, wpctl en échec"
grep -q 'ZS_PRET=${ZS_PRET:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/zson-haut-parleurs.pret}' "$ZS" &&
	pass "signal : \$XDG_RUNTIME_DIR/zson-haut-parleurs.pret (dossier de la session)" || fail "signal : chemin"
[ "$(sed -n 's/^VOL_SESSION=\([0-9]*\)%$/\1/p' "$ZS")" = $((20 * 100 / 30)) ] &&
	pass "66 % = 20 * 100 / 30, le calcul de ztMETRO (graduations vers wpctl)" || fail "VOL_SESSION"
code=$(grep -v '^[[:space:]]*#' "$ZS")
if grep -qiE 'rmmod|devmem|i2c(get|set|transfer|detect|dump)|alsactl' <<<"$code"; then fail "rmmod, devmem, outil i2c ou alsactl dans zson-b1lte"; else pass "ni rmmod, ni devmem, ni outil i2c, ni alsactl dans le code"; fi
bash -n "$ZS" && pass "zson-b1lte : bash -n" || fail "bash -n"

# --- controle_son --------------------------------------------------------------
echo "--- controle_son"
L=$D/layer.sh
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/couche.sh"
grep -q '^controle_son() {$' "$T/couche.sh" || { echo "controle_son absent du bloc controles-couche de layer.sh"; exit 1; }
# shellcheck disable=SC1091
. "$T/couche.sh"
racine() {	# une fausse racine : overlay-son et les liens de layer.sh
	R=$(mktemp -d "$T/r.XXXXXX")
	cp -a "$O/." "$R/"
	chmod 755 "$R/usr/local/sbin/zson-b1lte"
	mkdir -p "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/systemd/system/graphical.target.wants" \
		"$R/etc/systemd/user/default.target.wants"
	ln -s /etc/systemd/system/zson-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zson-b1lte.service"
	ln -s /etc/systemd/system/zson-b1lte-ok.service "$R/etc/systemd/system/graphical.target.wants/zson-b1lte-ok.service"
	ln -s /etc/systemd/user/zson-b1lte-session.service "$R/etc/systemd/user/default.target.wants/zson-b1lte-session.service"
	# ztOS 0.4.1 : alsactl neutralisé par layer.sh
	mkdir -p "$R/etc/udev/rules.d"; ln -s /dev/null "$R/etc/udev/rules.d/90-alsa-restore.rules"
	for u in alsa-restore alsa-state alsa-card-wait@; do ln -s /dev/null "$R/etc/systemd/system/$u.service"; done
	mkdir -p "$R/etc/modprobe.d"
	# une autre conf qui ne parle du module qu'en commentaire : sans effet
	printf '# snd_zrn_abox_b1lte : voir zson-b1lte.conf\nblacklist brcmfmac\n' > "$R/etc/modprobe.d/zb1lte-premier-demarrage.conf"
}
faute() {	# faute DESCRIPTION 'COMMANDE' : la COMMANDE (texte, avec $R) fausse
	# une racine neuve, qui doit être refusée
	racine; eval "$2" || { fail "faute non posée : $1"; return; }
	if controle_son "$R"; then fail "controle_son accepte : $1"; else pass "controle_son refuse : $1"; fi
}
racine
controle_son "$R" && pass "controle_son : la couche du son telle quelle passe" || fail "controle_son refuse la couche telle quelle"
C=etc/modprobe.d/zson-b1lte.conf
SV=etc/systemd/system
SC=usr/local/sbin/zson-b1lte
PW=etc/pipewire/pipewire.conf.d/51-zrn-speakers.conf
faute "gain 18 (celui du S10 5G)" 'sed -i "s/gain_dual_bot=17/gain_dual_bot=18/" "$R/$C"'
faute "gain d'écouteur 17" 'sed -i "s/gain_handset_rcv=16/gain_handset_rcv=17/" "$R/$C"'
faute "un quatrième gain" 'sed -i "s/amp_dsp=3/amp_dsp=3 gain_x=1/" "$R/$C"'
faute "vol_max -40 (au-dessus de -6 dB)" 'sed -i "s/vol_max=-48/vol_max=-40/" "$R/$C"'
faute "vol_max absent" 'sed -i "s/ vol_max=-48//" "$R/$C"'
faute "vol_max deux fois" 'sed -i "s/amp_dsp=3/amp_dsp=3 vol_max=-48/" "$R/$C"'
faute "dry=1 dans les options" 'sed -i "s/amp_dsp=3/amp_dsp=3 dry=1/" "$R/$C"'
faute "deux lignes options" 'echo "options snd-zrn-abox-b1lte vol_max=-48" >> "$R/$C"'
faute "source des gains effacée" 'sed -i "s/mixer_paths\.xml/mixer.xml/g" "$R/$C"'
faute "une autre conf règle le module" 'echo "options snd_zrn_abox_b1lte vol_max=-48" > "$R/etc/modprobe.d/zz.conf"'
faute "modules-load charge le module" 'mkdir -p "$R/etc/modules-load.d" && echo snd-zrn-abox-b1lte > "$R/etc/modules-load.d/son.conf"'
faute "service non activé" 'rm "$R/$SV/multi-user.target.wants/zson-b1lte.service"'
faute "garde non activée" 'rm "$R/$SV/graphical.target.wants/zson-b1lte-ok.service"'
faute "service sans Before=greetd" 'sed -i "/^Before=greetd.service$/d" "$R/$SV/zson-b1lte.service"'
faute "garde lancée avant greetd" 'sed -i "s/^After=greetd.service /After=/" "$R/$SV/zson-b1lte-ok.service"'
faute "autre commande de service" 'sed -i "s|zson-b1lte charger|zson-b1lte charger --vite|" "$R/$SV/zson-b1lte.service"'
faute "script non exécutable" 'chmod 644 "$R/$SC"'
faute "rmmod dans le script" 'echo "rmmod snd_zrn_abox_b1lte" >> "$R/$SC"'
faute "devmem dans le script" 'echo "devmem 0x15861904" >> "$R/$SC"'
faute "modprobe avec dry=" 'sed -i "s#! \$ZS_MODPROBE \"\$MOD\" \"mic_mode=\$2\" \$appel; then#! \$ZS_MODPROBE \"\$MOD\" \"mic_mode=\$2\" dry=1 \$appel; then#" "$R/$SC" && grep -q "mic_mode=\$2\" dry=1" "$R/$SC"'
faute "interrupteur zboot.son=off retiré" 'sed -i "/zboot/d" "$R/$SC" && ! grep -q zboot "$R/$SC"'
faute "interrupteur son.off retiré" 'sed -i "/son\.off/d" "$R/$SC" && ! grep -q "son\.off" "$R/$SC"'
faute "PipeWire sur hw:0,0" 'sed -i "s/hw:ZrnAboxB1lte,0/hw:0,0/" "$R/$PW"'
faute "sans la sortie Écouteur" 'sed -i "s/\"zrn-ecouteur\"/\"zrn-autre\"/" "$R/$PW"'
faute "WirePlumber sans la règle" 'rm "$R/etc/wireplumber/wireplumber.conf.d/51-zrn-abox.conf"'
faute "zaudio.service présent" 'touch "$R/$SV/zaudio.service"'
faute "ztos-soundd présent" 'mkdir -p "$R/usr/local/bin" && touch "$R/usr/local/bin/ztos-soundd"'
# décision 2 : Haut-parleurs au début de chaque session
WS=etc/wireplumber/wireplumber.conf.d/52-zrn-sortie.conf
faute "WirePlumber restaure la sortie par défaut" 'sed -i "s/node.restore-default-targets = false/node.restore-default-targets = true/" "$R/$WS"'
faute "WirePlumber restaure la sortie des applications" 'sed -i "/node.stream.restore-target = false/d" "$R/$WS"'
faute "52-zrn-sortie.conf absent" 'rm "$R/$WS"'
faute "une autre conf remet la restauration" 'printf "wireplumber.settings = {\n  node.restore-default-targets = true\n}\n" > "$R/etc/wireplumber/wireplumber.conf.d/90-x.conf"'
faute "la même dans usr/share" 'mkdir -p "$R/usr/share/wireplumber/wireplumber.conf.d" && printf "  node.stream.restore-target=true\n" > "$R/usr/share/wireplumber/wireplumber.conf.d/90-x.conf"'
faute "Écouteur plus prioritaire (2000)" 'sed -i "s/        priority.session = 1000/        priority.session = 2000/" "$R/$PW"'
faute "Haut-parleurs moins prioritaire (500)" 'sed -i "s/      priority.session = 2000/      priority.session = 500/" "$R/$PW"'
# 0.5 : sons courts (docs/etudes/etude-sons-courts.md)
faute "pause au repos remise (node.pause-on-idle = true)" 'sed -i "s/node.pause-on-idle = false/node.pause-on-idle = true/" "$R/$PW"'
faute "node.pause-on-idle retiré" 'sed -i "/node.pause-on-idle/d" "$R/$PW"'
faute "fermeture au bout de 5 s" 'sed -i "s/session.suspend-timeout-seconds = 30/session.suspend-timeout-seconds = 5/" "$R/$PW"'
faute "jamais fermée (0)" 'sed -i "s/session.suspend-timeout-seconds = 30/session.suspend-timeout-seconds = 0/" "$R/$PW"'
faute "délai mis en commentaire" 'sed -i "s/^      session.suspend-timeout-seconds = 30/      # session.suspend-timeout-seconds = 30/" "$R/$PW"'
faute "délai aussi sur l'Écouteur" 'sed -i "s/        priority.session = 1000/        priority.session = 1000\n        session.suspend-timeout-seconds = 30/" "$R/$PW"'
faute "délai changé par une autre conf de WirePlumber" 'printf "monitor.alsa.rules = [ { matches = [ { node.name = \"zrn-speakers\" } ] actions = { update-props = { session.suspend-timeout-seconds = 5 } } } ]\n" > "$R/etc/wireplumber/wireplumber.conf.d/90-y.conf"'
faute "pause remise par une conf de PipeWire dans usr/share" 'mkdir -p "$R/usr/share/pipewire/pipewire.conf.d" && printf "node.pause-on-idle = true\n" > "$R/usr/share/pipewire/pipewire.conf.d/90-y.conf"'
faute "unité de session non activée" 'rm "$R/etc/systemd/user/default.target.wants/zson-b1lte-session.service"'
faute "unité de session absente" 'rm "$R/etc/systemd/user/zson-b1lte-session.service"'
faute "unité de session : autre commande" 'sed -i "s|zson-b1lte session|zson-b1lte etat|" "$R/etc/systemd/user/zson-b1lte-session.service"'
faute "script sans Earpiece Only à off" 'sed -i "s/cset name='"'"'Earpiece Only'"'"' off/cset name='"'"'Earpiece Only'"'"' on/" "$R/$SC" && grep -q "Earpiece Only. on" "$R/$SC"'
racine; printf '# node.restore-default-targets = true\n' > "$R/etc/wireplumber/wireplumber.conf.d/90-x.conf"
controle_son "$R" && pass "controle_son : une restauration en commentaire ne compte pas" || fail "restauration en commentaire comptée"
racine; sed -i 's/^\(options.*\)$/# ancienne : options snd-zrn-abox-b1lte vol_max=0\n\1/' "$R/$C"
controle_son "$R" && pass "controle_son : une ligne en commentaire ne compte pas" || fail "commentaire compté"

# --- le pilote (texte seulement) --------------------------------------------------
echo "--- snd-zrn-abox-b1lte (texte)"
P=$PILOTE
chk() {	# chk DESCRIPTION COMMANDE… : OK si la commande réussit
	local d=$1; shift
	if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
sans() {	# sans DESCRIPTION MOTIF : OK si le motif n'est sur aucune ligne de code
	if grep -E -- "$2" "$P" | grep -qvE '^[[:space:]]*(\*|/\*|//)'; then fail "$1"; else pass "$1"; fi
}
chk "en-tête : SPDX GPL-2.0 d'origine, première ligne" test "$(head -n 1 "$P")" = "// SPDX-License-Identifier: GPL-2.0"
chk "en-tête : ligne « Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4: »" \
	grep -qF ' * Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4:' "$P"
BXF=$HOME/src/omonullos-beyondx
if git -C "$BXF" cat-file -e b05e159:audio/beyondx/snd-zrn-abox-bx.c 2>/dev/null; then
	git -C "$BXF" show b05e159:audio/beyondx/snd-zrn-abox-bx.c > "$T/bx.c"
	# les 65 premières lignes de beyondx (son commentaire d'en-tête, sans le
	# « */ » de la ligne 66 : notre bloc s'ajoute à la fin de ce commentaire)
	chk "en-tête d'origine (65 lignes de beyondx) gardé tel quel" cmp <(head -n 65 "$T/bx.c") <(head -n 65 "$P")
	n=$(grep -c 'Modified for OmonullOS' "$T/bx.c"); m=$(grep -c 'Modified for OmonullOS' "$P")
	chk "lignes « Modified for OmonullOS » gardées ($n)" test "$n" = "$m"
	chk "MODULE_LICENSE(\"GPL\") gardé" grep -qx 'MODULE_LICENSE("GPL");' "$P"
else
	fail "omonullos-beyondx b05e159 introuvable dans $BXF (en-tête non comparé)"
fi
# 0.5.3 (053-son) : vss_cp redevient un paramètre de chargement, 0 par défaut,
# refusé au sondage sans seance_son (test-son-appel-b1lte.sh le vérifie en détail)
chk "vss_cp : paramètre de chargement, 0 par défaut" bash -c 'grep -qx "static int vss_cp;" "$1" && grep -qx "module_param(vss_cp, int, 0444);" "$1"' _ "$P"
chk "vss_cp sans seance_son (0600, 0 par défaut) ni call_libre (0.6) remis à 0 au sondage" \
	bash -c 'grep -qx "static bool seance_son;" "$1" && grep -qx "module_param(seance_son, bool, 0600);" "$1" &&
		grep -qxF "	if (vss_cp && !call_key()) {" "$1" && grep -qxF "	return READ_ONCE(seance_son) || call_libre;" "$1"' _ "$P"
sans "plus d'amp_gain ni de dsp_gain" '\b(amp_gain|dsp_gain)\b'
chk "dry à 0 par défaut, lecture seule" bash -c 'grep -qx "static int dry;" "$1" && grep -qx "module_param(dry, int, 0444);" "$1"' _ "$P"
chk "amp_dsp=3 et amp_mask=3 par défaut" bash -c 'grep -q "^static int amp_dsp = 3;" "$1" && grep -q "^static int amp_mask = 3;" "$1"' _ "$P"
# 0.6 (suite 2) : la borne passe par vol_max_haut(), AMP_VOL_MAX tant que
# vol_0db vaut 0 (le défaut) ; test-son-vol0db-b1lte.sh essaie les deux cas
chk "vol_max obligatoire, lecture seule, refus au-dessus de AMP_VOL_MAX (-48, -6 dB) sans vol_0db" \
	bash -c 'grep -qx "static int vol_max = VOL_MAX_ABSENT;" "$1" && grep -qx "module_param(vol_max, int, 0444);" "$1" &&
		grep -qF "vol_max < AMP_VOL_MIN || vol_max > vol_max_haut()" "$1" && grep -qF "return vol_0db ? AMP_VOL_MAX_DSP : AMP_VOL_MAX;" "$1" &&
		grep -qx "static bool vol_0db;" "$1" && grep -qx "#define AMP_VOL_MAX		(-48)		/\* -6 dB; see the note on protection above \*/" "$1"' _ "$P"
chk "volume : jamais au-dessus de vol_max ni de vol_cap (0.4.1), muet sans protection" \
	grep -qF 'int v = a->dsp_routed ? min3(amp_volume + dsp_vol_boost, vol_max, READ_ONCE(vol_cap)) : AMP_VOL_MUTE;' "$P"
chk "en-tête : ligne « Modified … 2026-11-26, ztOS 0.4.1: » (vol_cap)" \
	grep -qF ' * Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-26, ztOS 0.4.1:' "$P"
chk "vol_cap : 0644 par /sys seulement, part de vol_max, ne fait que descendre" \
	bash -c 'grep -qx "static int vol_cap = VOL_MAX_ABSENT;" "$1" &&
		grep -qxF "module_param_cb(vol_cap, &vol_cap_ops, &vol_cap, 0644);" "$1" &&
		grep -qxF "	if (vol_cap == VOL_MAX_ABSENT || v < AMP_VOL_MIN || v > vol_cap) {" "$1" &&
		grep -qxF "	WRITE_ONCE(vol_cap, vol_max);	/* ztOS 0.4.1: then only lowered */" "$1"' _ "$P"
chk "vol_cap : les amplis réécrits sous amp_lock, à chaque baisse" \
	bash -c 'sed -n "/^static int vol_cap_set(/,/^}/p" "$1" > "$2" &&
		grep -qxF "	mutex_lock(&amp_lock);" "$2" && grep -qxF "			amp_volume_write(&amps[i]);" "$2" &&
		[ "$(grep -c "mutex_unlock(&amp_lock);" "$2")" = 2 ]' _ "$P" "$T/vcap.c"
chk "vol_cap déclaré après amps[] et amp_lock (vol_cap_set les utilise)" \
	bash -c 'a=$(grep -n "^static struct amp amps\[\] = {" "$1" | cut -d: -f1); l=$(grep -n "^static DEFINE_MUTEX(amp_lock);" "$1" | cut -d: -f1)
		v=$(grep -n "^static int vol_cap_set(" "$1" | cut -d: -f1); [ "$a" -lt "$v" ] && [ "$l" -lt "$v" ]' _ "$P"
sans "vol_cap jamais une option de chargement (module_param simple)" 'module_param\(vol_cap,'
chk "volume de départ -40 dB (-320)" bash -c 'grep -q "^#define AMP_VOL_START		(-320)" "$1" && grep -q "^static int amp_volume = AMP_VOL_START;" "$1"' _ "$P"
chk "gains sans valeur par défaut (-1), refus hors de 1..20" \
	bash -c 'grep -qx "static int gain_dual_bot = -1, gain_dual_rcv = -1, gain_handset_rcv = -1;" "$1" &&
		grep -qF "*g[i].v < 1 || *g[i].v > CS35L41_AMP_GAIN_PCM_MAX" "$1"' _ "$P"
chk "ampli éteint sans protection (amp_power)" grep -qF 'stays off: its protection is not running' "$P"
chk "contrôle ALSA « Earpiece Only »" grep -qF '.name = "Earpiece Only",' "$P"
chk "carte « Galaxy S10 », id ZrnAboxB1lte" \
	bash -c 'grep -qF "\"ZrnAboxB1lte\", THIS_MODULE" "$1" && grep -qF "strscpy(card->shortname, \"Galaxy S10\"," "$1"' _ "$P"
sans "plus de « Galaxy S10 5G » dans le code" '"Galaxy S10 5G'
chk "retouche Calliope : empreinte de beyondx vide (refusée en 0.4)" grep -qx 'static const char calliope_dram_bx_sha256\[\] = "";' "$P"
# 4 depuis la fusion de 06-son (0.6) : appels, micros, et les deux de la prise jack
chk "appels refusés ; micros et codec selon mic_mode (0.5)" bash -c '[ "$(grep -c "return -EOPNOTSUPP;" "$1")" = 4 ] &&
	[ "$(grep -c "ret = mic_allowed(" "$1")" = 2 ] && grep -qx "static int mic_mode = MIC_SIM;" "$1"' _ "$P"
# les six SHA-256 du pilote = le tableau de docs/etudes/son-etude.md (3.2, point 6)
doc=$(grep -oE '^   \| `cs35l40-[a-z0-9-]+\.(wmfw|bin)` \| `[0-9a-f]{64}` \|' docs/etudes/son-etude.md | tr -d '`| ' | sort)
pil=$(grep -oE '\{ "cs35l40-[a-z0-9-]+\.(wmfw|bin)", "[0-9a-f]{64}" \}' "$P" | tr -d '{}", ' | sort)
chk "les six SHA-256 du pilote sont ceux du document ($(grep -c . <<<"$doc") lignes)" \
	bash -c '[ "$(grep -c . <<<"$1")" = 6 ] && [ "$1" = "$2" ]' _ "$doc" "$pil"
chk "Kbuild : le module et ses trois objets" \
	bash -c 'grep -qx "obj-m += snd-zrn-abox-b1lte.o" "$1" && grep -qx "snd-zrn-abox-b1lte-y := abox.o zrn-cs35l41.o zrn-cs-dsp.o" "$1"' _ kernel/beyond1lte/son/Kbuild

# --- le branchement dans les scripts partagés (texte) ---------------------------
echo "--- branchement (build-boot-b1lte.sh, build-b1lte-image.sh, layer.sh)"
BB=scripts/build-boot-b1lte.sh BI=scripts/build-b1lte-image.sh
code() { grep -v '^[[:space:]]*#' "$1"; }
cb=$(code "$BB") ci=$(code "$BI") cl=$(code "$L")
# le code de build-boot sans commentaires dépasse 128 Kio (taille maximale
# d'un argument, MAX_ARG_STRLEN) : passé par un fichier, relu dans bash -c
printf '%s\n' "$cb" > "$T/cb.txt"
chk "noyau : le son dans le profil root seulement (SON=1, root:1:1:1:1)" \
	bash -c 'set -- "$(cat "$1")"; grep -qF "ROOTP=1 WLAN=1 GPU=1 SON=1 ;;" <<<"$1" && grep -qF "root:1:1:1:1|*::::) ;;" <<<"$1" &&
		[ "$(grep -c "SON=1" <<<"$1")" = 1 ] && grep -qxF "	[ \"\$PROFILE\" = root ] || { echo \"son hors du profil root\" >&2; exit 1; }" <<<"$1"' _ "$T/cb.txt"
chk "noyau : le cœur du son en modules, ajouté après la configuration du profil, SND_SOC coupé" \
	bash -c 'set -- "$(cat "$1")"; grep -qF "cfg --module SOUND --module SND --module SND_DUMMY --enable SND_DRIVERS --module I2C_ALGOBIT" <<<"$1" &&
		grep -qF "for s in SOUND=m SND=m SND_TIMER=m SND_PCM=m I2C_ALGOBIT=m REGMAP_I2C=y CRYPTO_LIB_SHA256=y; do" <<<"$1" &&
		grep -qE "^[[:space:]]*for sym in SND_SOC " <<<"$1"' _ "$T/cb.txt"
chk "noyau : refus si une option intégrée (=y) hors SND_ change" \
	bash -c 'set -- "$(cat "$1")"; grep -qF "grep '"'"'=y\$'"'"' \$KOUT/.config | sort > \"\$WORK/config-sans-son.y\"" <<<"$1" &&
		grep -qF "| grep '"'"'^[<>]'"'"' | grep -v '"'"'^> CONFIG_SND_'"'"' || true)" <<<"$1" &&
		grep -qF "le son change des options intégrées hors SND_" <<<"$1"' _ "$T/cb.txt"
chk "noyau : hors root, ni SOUND ni SND ; ni zboot.son dans la ligne de commande ; rien du son dans l'initramfs" \
	bash -c 'set -- "$(cat "$1")"; grep -qF "bad=\$(grep -E '"'"'^CONFIG_(SOUND|SND)='"'"' \$KOUT/.config || true)" <<<"$1" &&
		grep -qF "case \" \$CMDLINE \" in *\" zboot.son=\"*) echo" <<<"$1" &&
		grep -qF "case \" \$CMDLINE \" in *\" zboot.micro=\"* | *\" zboot.codec=\"* | *\"mic_mode\"*)" <<<"$1" &&
		grep -qF "grep -qx '"'"'static int mic_mode = MIC_SIM;'"'"'" <<<"$1" &&
		grep -qF "pcie-exynos9820|brcmfmac|cfg80211|brcmutil|panfrost|gpu-sched|soundcore|snd|i2c-algo-bit" <<<"$1"' _ "$T/cb.txt"
chk "noyau : les six modules du son dans NOM.modules, juste après leur construction" \
	bash -c 'set -- "$(cat "$1")"; grep -qxF "	SON_MODS=\"soundcore.ko snd.ko snd-timer.ko snd-pcm.ko i2c-algo-bit.ko snd-zrn-abox-b1lte.ko\"" <<<"$1" &&
		grep -qxF "ROOT_MODS=\"\$WLAN_MODS \$GPU_MODS \$SON_MODS \$BT_MODS \$VIB_MODS \$CAM_MODS \$REPOS_MODS \$RTC_MODS \$FLASH_MODS \$MODEM_MODS\"" <<<"$1" &&
		grep -qF "make -j\"\$(nproc)\" O=\$KOUT M=\"\$WORK/son-module\" modules" <<<"$1" &&
		! grep -q "KBUILD_MODPOST_WARN" <<<"$1"' _ "$T/cb.txt"
chk "noyau : snd-zrn-abox-b1lte.ko dry=0, vol_max obligatoire, dépend de i2c-algo-bit, snd, snd-pcm" \
	bash -c 'set -- "$(cat "$1")"; grep -qF "grep -q '"'"'^dry:0: real (default)'"'"'" <<<"$1" && grep -qF "[ \"\$dep\" = \"i2c-algo-bit snd snd-pcm \" ]" <<<"$1"' _ "$T/cb.txt"
# les noms du « make » sont les vrais fichiers de l'arbre (sound/core/Makefile de linux-7.1)
K71=$HOME/src/linux-7.1
if [ -f "$K71/sound/core/Makefile" ]; then
	chk "noyau : snd, snd-timer, snd-pcm et soundcore sont bien des modules de ces noms (linux-7.1)" \
		bash -c 'grep -qE "^obj-\\\$\(CONFIG_SND\)[[:space:]]+\+= snd\.o" "$1/sound/core/Makefile" &&
			grep -qE "^obj-\\\$\(CONFIG_SND_TIMER\)[[:space:]]+\+= snd-timer\.o" "$1/sound/core/Makefile" &&
			grep -qE "^obj-\\\$\(CONFIG_SND_PCM\)[[:space:]]+\+= snd-pcm\.o" "$1/sound/core/Makefile" &&
			grep -qE "^obj-\\\$\(CONFIG_SOUND\)[[:space:]]+\+= soundcore\.o" "$1/sound/Makefile" &&
			grep -qE "^obj-\\\$\(CONFIG_I2C_ALGOBIT\)[[:space:]]+\+= i2c-algo-bit\.o" "$1/drivers/i2c/algos/Makefile"' _ "$K71"
fi
chk "image : MODS_KO = Wi-Fi, GPU et les six modules du son, dans l'ordre de ls" \
	bash -c 'l=$(sed -n "s/^MODS_KO=\"\(.*\)\"\$/\1/p" <<<"$1"); [ "$l" = "$(tr " " "\n" <<<"$l" | LC_ALL=C sort | tr "\n" " " | sed "s/ \$//")" ] &&
		for m in soundcore.ko snd.ko snd-timer.ko snd-pcm.ko i2c-algo-bit.ko snd-zrn-abox-b1lte.ko panfrost.ko brcmfmac.ko; do
			grep -qw -- "$m" <<<"$l" || exit 1; done && [ "$(wc -w <<<"$l")" = 13 ]' _ "$ci"
chk "image : controle_modules et modules.dep vérifient le pilote du son" \
	bash -c 'grep -qF "snd-zrn-abox-b1lte.ko sans dry=0 par défaut" <<<"$1" && grep -qF "attendu i2c-algo-bit snd snd-pcm" <<<"$1" &&
		grep -qF "grep '"'"'^extra/snd-zrn-abox-b1lte.ko:'"'"'" <<<"$1"' _ "$ci"
chk "image : controle_son relu sur l'image finie, avant l'image" \
	bash -c 'a=$(grep -n "^controle_son \"\$R\" ||" "$1" | cut -d: -f1); b=$(grep -n "^mke2fs " "$1" | head -n1 | cut -d: -f1)
		[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$BI"
chk "image : correctifs ztMETRO pris par motif (0008 compris)" \
	bash -c 'grep -qF "ZPATCHES=(\"\$DEVSRC\"/patches/ztmetro/[0-9][0-9][0-9][0-9]-*.patch)" <<<"$1" && [ -f "$2/patches/ztmetro/0008-son.patch" ]' _ "$ci" "$D"
chk "couche : overlay-son posée (garde_copie, cp -a), droits remis, zson-b1lte exécutable" \
	bash -c 'grep -qxF "garde_copie \"\$DEVSRC/overlay-son\" \"\$R\"" <<<"$1" && grep -qxF "cp -a --no-preserve=ownership \"\$DEVSRC/overlay-son/.\" \"\$R/\"" <<<"$1" &&
		grep -qxF "chmod 755 \"\$R/usr/local/sbin/zson-b1lte\"" <<<"$1"' _ "$cl"
chk "couche : zson-b1lte, sa garde et l'unité de session activés (son activé d'office)" \
	bash -c 'grep -E "^want multi-user\.target " <<<"$1" | grep -qw zson-b1lte && grep -E "^want graphical\.target " <<<"$1" | grep -qw zson-b1lte-ok &&
		grep -qF "ln -sfT /etc/systemd/user/zson-b1lte-session.service \"\$R/etc/systemd/user/default.target.wants/zson-b1lte-session.service\"" <<<"$1"' _ "$cl"
chk "couche : controle_son dans le bloc testable et appelé" \
	bash -c 'grep -q "^controle_son \"\$R\" || die" <<<"$1" && grep -q "^controle_son() {" "$2"' _ "$cl" "$T/couche.sh"
chk "couche : ni zson-b1lte.conf ni overlay-son dans overlay/ (une seule source)" \
	bash -c '[ ! -e "$1/overlay/etc/modprobe.d/zson-b1lte.conf" ] && [ ! -e "$1/overlay/usr/local/sbin/zson-b1lte" ]' _ "$D"


# --- controle_micro (ztOS 0.5.1, 2026-12-07) : micro.on d'office ----------------
echo "--- controle_micro"
grep -q '^controle_micro() {$' "$T/couche.sh" || { echo "controle_micro absent du bloc controles-couche de layer.sh"; exit 1; }
sed -n '/^# les micros (ztOS 0.5.1, décision de x13alx du 2026-12-07, après M1 à M6 et$/,/^chmod 644 "\$R\/etc\/ztos\/micro.on"$/p' "$L" > "$T/bloc-micro.sh"
[ "$(grep -c '' "$T/bloc-micro.sh")" -ge 10 ] || { echo "bloc des micros de layer.sh non trouvé"; exit 1; }
micro_racine() { racine; dans_R() { :; }; pas_lien() { :; }; . "$T/bloc-micro.sh"; }
micro_faute() {	# micro_faute DESCRIPTION 'COMMANDE'
	micro_racine; eval "$2" || { fail "faute non posée : $1"; return; }
	if controle_micro "$R"; then fail "controle_micro accepte : $1"; else pass "controle_micro refuse : $1"; fi
}
micro_racine
controle_micro "$R" && pass "controle_micro : racine posée comme layer.sh (micro.on vide, 644)" || fail "controle_micro refuse la racine posée"
[ "$(ZS_ZTOS=$R/etc/ztos ZS_CMDLINE=/dev/null bash -c '. <(sed -n "/^micro_mode() {\$/,/^}\$/p" "$1"); micro_mode' _ "$R/usr/local/sbin/zson-b1lte")" = "on 3" ] &&
	pass "avec la racine posée, zson-b1lte choisit les micros réels (on 3)" || fail "mode des micros sur la racine posée"
: > "$R/etc/ztos/micro.off"
[ "$(ZS_ZTOS=$R/etc/ztos ZS_CMDLINE=/dev/null bash -c '. <(sed -n "/^micro_mode() {\$/,/^}\$/p" "$1"); micro_mode' _ "$R/usr/local/sbin/zson-b1lte")" = "off 0" ] &&
	pass "coupure : micro.off l'emporte sur le micro.on de l'image" || fail "micro.off sans effet"
rm "$R/etc/ztos/micro.off"; echo "x zboot.micro=dry y" > "$T/cmd-micro"
[ "$(ZS_ZTOS=$R/etc/ztos ZS_CMDLINE=$T/cmd-micro bash -c '. <(sed -n "/^micro_mode() {\$/,/^}\$/p" "$1"); micro_mode' _ "$R/usr/local/sbin/zson-b1lte")" = "dry 1" ] &&
	pass "coupure : zboot.micro=dry l'emporte sur le micro.on de l'image" || fail "zboot.micro=dry sans effet"
# 0.5.2 (forme B, décision de x13alx du 2026-12-12) : micro.off dans les données
mkdir -p "$T/donnees-micro"; : > "$T/donnees-micro/micro.off"; echo "x zboot.micro=on y" > "$T/cmd-micro"
[ "$(ZS_DONNEES=$T/donnees-micro ZS_ZTOS=$R/etc/ztos ZS_CMDLINE=$T/cmd-micro bash -c '. <(sed -n "/^micro_mode() {\$/,/^}\$/p" "$1"); micro_mode' _ "$R/usr/local/sbin/zson-b1lte")" = "off 0" ] &&
	pass "coupure : micro.off des données (/var/lib/ztos) l'emporte sur micro.on et zboot.micro=on" || fail "micro.off des données sans effet"
rm "$T/donnees-micro/micro.off"; : > "$T/donnees-micro/micro.probe"
[ "$(ZS_DONNEES=$T/donnees-micro ZS_ZTOS=$R/etc/ztos ZS_CMDLINE=/dev/null bash -c '. <(sed -n "/^micro_mode() {\$/,/^}\$/p" "$1"); micro_mode' _ "$R/usr/local/sbin/zson-b1lte")" = "probe 2" ] &&
	pass "micro.probe des données passe avant le micro.on de l'image (probe 2)" || fail "micro.probe des données sans effet"
: > "$T/donnees-micro/micro.on"
[ "$(ZS_DONNEES=$T/donnees-micro ZS_ZTOS=$R/etc/ztos ZS_CMDLINE=/dev/null bash -c '. <(sed -n "/^micro_mode() {\$/,/^}\$/p" "$1"); micro_mode' _ "$R/usr/local/sbin/zson-b1lte")" = "on 3" ] &&
	pass "micro.on des données passe avant micro.probe des données (on 3)" || fail "ordre on/probe des données"
rm -rf "${T:?}/donnees-micro"
micro_faute "micro.on absent" 'rm "$R/etc/ztos/micro.on"'
micro_faute "micro.on non vide" 'echo x > "$R/etc/ztos/micro.on"'
micro_faute "micro.on pas en 644" 'chmod 600 "$R/etc/ztos/micro.on"'
micro_faute "micro.on est un lien" 'rm "$R/etc/ztos/micro.on" && ln -s /dev/null "$R/etc/ztos/micro.on"'
micro_faute "micro.probe dans l'image" ': > "$R/etc/ztos/micro.probe"'
micro_faute "micro.off dans l'image" ': > "$R/etc/ztos/micro.off"'
micro_faute "micro.off dans /var/lib/ztos de l'image" 'mkdir -p "$R/var/lib/ztos" && : > "$R/var/lib/ztos/micro.off"'
micro_faute "micro.probe dans /var/lib/ztos de l'image" 'mkdir -p "$R/var/lib/ztos" && : > "$R/var/lib/ztos/micro.probe"'
micro_faute "micro.probe des données plus lu" 'sed -i "/ZS_DONNEES\/micro.probe/d" "$R/usr/local/sbin/zson-b1lte"'
micro_faute "données plus lues (ZS_DONNEES retiré)" 'sed -i "s|^ZS_DONNEES=.*|ZS_DONNEES=/etc/ztos|" "$R/usr/local/sbin/zson-b1lte"'
micro_faute "coupure micro.off retirée de zson-b1lte" 'sed -i "/micro.off\" ]; then echo \"off 0\"/d" "$R/usr/local/sbin/zson-b1lte"'
micro_faute "micro.on lu avant zboot.micro" 'sed -i "s/^micro_mode() {\$/micro_mode() {\n\tif [ -e \"\$ZS_ZTOS\/micro.on\" ]; then m=on; fi/" "$R/usr/local/sbin/zson-b1lte"'

# --- controle_codec (ztOS 0.5.2, 2026-12-11) : codec.on d'office (LDO18M pour la capture)
echo "--- controle_codec"
grep -q '^controle_codec() {$' "$T/couche.sh" || { echo "controle_codec absent du bloc controles-couche de layer.sh"; exit 1; }
grep -q '^controle_codec "\$R" ||$' "$L" || { echo "controle_codec pas appelé par layer.sh"; exit 1; }
sed -n '/^# LDO18M pour la capture (ztOS 0.5.2, décision de x13alx du 2026-12-11, option A$/,/^chmod 644 "\$R\/etc\/ztos\/codec.on"$/p' "$L" > "$T/bloc-codec.sh"
[ "$(grep -c '' "$T/bloc-codec.sh")" -ge 10 ] || { echo "bloc du codec de layer.sh non trouvé"; exit 1; }
codec_racine() {
	racine; mkdir -p "$R/etc/ztos" "$R/usr/bin"
	cp "${D%/devices/samsung-beyond1lte}/kernel/beyond1lte/zacpm-b1lte.sh" "$R/usr/bin/zacpm-b1lte"
	dans_R() { :; }; pas_lien() { :; }; . "$T/bloc-codec.sh"
}
codec_faute() {	# codec_faute DESCRIPTION 'COMMANDE'
	codec_racine; eval "$2" || { fail "faute non posée : $1"; return; }
	if controle_codec "$R"; then fail "controle_codec accepte : $1"; else pass "controle_codec refuse : $1"; fi
}
# codec_mode de zacpm-b1lte, tel quel, sur la racine (CMDLINE : la ligne du noyau)
mode_codec() { CODEC_CONF=$R/etc/ztos CMDLINE=$1 bash -c '. <(sed -n "/^codec_mode() {\$/,/^}\$/p" "$1"); codec_mode' _ "$R/usr/bin/zacpm-b1lte"; }
codec_racine
controle_codec "$R" && pass "controle_codec : racine posée comme layer.sh (codec.on vide, 644)" || fail "controle_codec refuse la racine posée"
[ "$(mode_codec '')" = on ] && pass "avec la racine posée, zacpm-b1lte écrit LDO18M (codec on)" || fail "mode du codec sur la racine posée : $(mode_codec '')"
: > "$R/etc/ztos/codec.off"
[ "$(mode_codec 'x zboot.codec=on y')" = off ] && pass "coupure : codec.off l'emporte sur codec.on et même sur zboot.codec=on" || fail "codec.off sans effet"
rm "$R/etc/ztos/codec.off"
[ "$(mode_codec 'x zboot.codec=dry y')" = dry ] && pass "coupure : zboot.codec=dry l'emporte sur le codec.on de l'image" || fail "zboot.codec=dry sans effet"
[ "$(mode_codec 'x zboot.codec=off y')" = off ] && pass "coupure : zboot.codec=off l'emporte sur le codec.on de l'image" || fail "zboot.codec=off sans effet"
codec_faute "codec.on absent" 'rm "$R/etc/ztos/codec.on"'
codec_faute "codec.on non vide" 'echo x > "$R/etc/ztos/codec.on"'
codec_faute "codec.on pas en 644" 'chmod 600 "$R/etc/ztos/codec.on"'
codec_faute "codec.on est un lien" 'rm "$R/etc/ztos/codec.on" && ln -s /dev/null "$R/etc/ztos/codec.on"'
codec_faute "codec.read dans l'image" ': > "$R/etc/ztos/codec.read"'
codec_faute "codec.off dans l'image" ': > "$R/etc/ztos/codec.off"'
codec_faute "zacpm-b1lte absent" 'rm "$R/usr/bin/zacpm-b1lte"'
codec_faute "coupure codec.off retirée de zacpm-b1lte" 'sed -i "/codec.off\" \]; then echo off; return; fi/d" "$R/usr/bin/zacpm-b1lte"'
codec_faute "codec.on lu avant zboot.codec" 'sed -i "s/^codec_mode() {\$/codec_mode() {\n\tif [ -e \"\$CODEC_CONF\/codec.on\" ]; then echo on; return; fi/" "$R/usr/bin/zacpm-b1lte"'
codec_faute "zacpm-b1lte ne lit plus /etc/ztos" 'sed -i "s|^CODEC_CONF=/etc/ztos\$|CODEC_CONF=/run/ztos|" "$R/usr/bin/zacpm-b1lte"'
codec_faute "zacpm-b1lte ne lit plus les données" 'sed -i "s|^CODEC_DONNEES=/var/lib/ztos$|CODEC_DONNEES=/etc/ztos|" "$R/usr/bin/zacpm-b1lte"'
codec_faute "codec.off dans /var/lib/ztos de l'image" 'mkdir -p "$R/var/lib/ztos" && : > "$R/var/lib/ztos/codec.off"'
echo
echo "== $ok OK, $ko KO"	# 0.6 : la forme que tests-rapides.sh lit
[ "$ko" = 0 ]
