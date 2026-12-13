#!/bin/bash
# test-zseance-b1lte : la séance automatique (scripts/seance-auto) à vide, dans
# WSL : dossier préparé depuis les vrais scripts, serveur de réception, puis
# zseance sur une fausse racine, redémarrages et câble simulés, les scripts des
# séances remplacés par des faux. Sans root, rien de matériel, port 18765.
# Écrit pour ztOS beyond1lte, 2026-12-07.   usage : scripts/test-zseance-b1lte.sh
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SA=$SRC/scripts/seance-auto
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-zseance.XXXXXX")
SRV=
trap '[ -z "$SRV" ] || kill $SRV 2>/dev/null; rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "OK $*"; }
ko() { NKO=$((NKO + 1)); echo "KO $*"; }
chk() { if eval "$2"; then ok "$1"; else ko "$1"; fi; }
# le correctif du hub : le vrai (son empreinte est dans capteurs.sh)
CORRECTIF_HUB=${CORRECTIF_HUB:-$HOME/src/capteurs-05/firmware/brcm/bcm4775-shub.patch}
export HOME=$T/home DEST=$T/servi CLE=$T/cle MODEM=$T/modem M6=$T/m6 CORRECTIF_HUB J=$T/journal
B=$T/bin R=$T/racine K=7.3.7-ztos0.5-beyond1lte P=18765
mkdir -p "$HOME" "$B" "$T/out" "$MODEM"
# séance 5 : un faux module du son (vermagic et mic_mode donnés par le faux modinfo)
mkdir -p "$M6"; echo module > "$M6/snd-zrn-abox-b1lte.ko"; echo 7.3.7-ztos0.5-beyond1lte > "$M6/kernel.release"; (cd "$M6" && sha256sum snd-zrn-abox-b1lte.ko kernel.release > SHA256SUMS)
SUITE=$T/suite; export SUITE

# --- faux outils (sudo, systemctl, modinfo...) ---
faux() { printf '#!/bin/bash\n%s\n' "$2" > "$B/$1"; chmod +x "$B/$1"; }
# shellcheck disable=SC2016
{
faux sudo 'while [[ ${1:-} == -* ]]; do [ "$1" = -v ] && exit 0; shift; done; [ "$1" != install ] || exec install -D -m "$3" "${@: -2}"; exec "$@"'
faux systemctl 'echo "systemctl $*" >> "$J"'
faux modinfo 'case $2 in vermagic) echo "7.3.7-ztos0.5-beyond1lte SMP" ;; parm) echo "mic_mode:0 refused, 1 simulation (default)" ;; esac'
faux journalctl 'echo "chg[reel] : faux"'
faux i2cget 'case "$3" in 0x59) cat "$SUITE.pb-$4" 2>/dev/null || echo 0x11 ;; *) echo 0x24 ;; esac'
faux ztemp 'cat "$SUITE.ztemp" 2>/dev/null || echo "LITTLE 45.2 MID 44.1 BIG 47.9 G3D 43.0 ISP 42.5"'
faux visudo '[ ! -e "$SUITE.visudo-ko" ]'
faux i2cset 'echo "i2cset $3 $4 $5" >> "$J"; echo "$5" > "$SUITE.pb-$4"'
faux zacpm-b1lte '[ "$2" = etat ] || { echo "zacpm $*" >> "$J"; echo 0x28 > "$SUITE.ldo"; exit; }; echo "zacpm[read]: LDO18M (0x57, vdd_codec_1p2 1200 mV) : lu $(cat "$SUITE.ldo" 2>/dev/null || echo 0x28) (vsel 40, bits 7:6 = 0)"'
faux sync :
faux rmmod 'echo "rmmod $*" >> "$J"; sed -i "/^$1 /d" "$ZS_R/proc/modules"'
faux zmesure-b1lte 'echo mesure'
# le temps qui passe : obéit à ce que zseance attend (câble, batterie)
faux dort '[ -s "$ZS_D/attente" ] || exit 0; read -r q a b < "$ZS_D/attente"
case $q in cable) echo $a > "$ZS_R/run/zbatt/online"; echo "cable $a" >> "$J" ;; batterie) echo "$a" > "$ZS_R/run/zbatt/capacity" ;; essai) touch "$SUITE.essai"; sleep 0.3 ;; esac'
# un redémarrage : nouveau boot_id, /run et /tmp vidés
faux redem 'echo "REBOOT $1" >> "$J"; echo "boot-$RANDOM$RANDOM" > "$ZS_R/proc/sys/kernel/random/boot_id"; rm -rf "$ZS_R/run/ztos-seance" "${ZS_TMP:?}"/*; : > "$ZS_R/proc/modules"; echo "$1" > "$SUITE.reboot"'
}
export PATH=$B:$PATH

# --- fausses sorties de construction ---
mods() {	# mods DOSSIER NUMÉRO FICHIERS...
	local d=$1 n=$2; shift 2; mkdir -p "$d"; (cd "$d" && for f; do echo "$f" > "$f"; done; echo "$K" > kernel.release; echo "$n" > kernel.build; echo x > boot.sha256; sha256sum -- * > SHA256SUMS)
}
E=$T/out/b1lte-root-051-essai
mods "$T/out/b1lte-root-05.modules" 73 snd-zrn-abox-b1lte.ko
echo "x zboot.chg=reel" > "$E.cmdline"
mods "$E.modules" 90 cam-avant-b1lte.ko bluetooth.ko btbcm.ko ecc.ko ecdh_generic.ko hci_uart.ko kpp.ko
mods "$E.essai" 90 industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko s2mpb02-flash-b1lte.ko zrtc-b1lte.ko zrepos-b1lte.ko
(cd "$MODEM" && for f in modem.sh carte.sh zrn-modem-b1lte.ko zrn_drb.ko zprops rild-lite; do echo "# $f" > $f; done; sha256sum -- * > SUMS)

echo "== A : prepare.sh l (vrais scripts, numéros adaptés)"
chk "e refusé avant l" '! bash "$SA/prepare.sh" e "$T/out" >/dev/null 2>&1'
bash "$SA/prepare.sh" l "$T/out/b1lte-root-05.modules" > "$T/l.txt" 2>&1; rc=$?
[ $rc = 0 ] || cat "$T/l.txt"
chk "prepare l" '[ $rc = 0 ]'
mkdir "$T/vue"; tar -xf "$DEST/seance.tar" -C "$T/vue"
chk "numéros de la construction" 'grep -qx "NOYAU_L=#73" "$T/vue/seance.conf" && grep -qx "KREL=$K" "$T/vue/seance.conf"'
chk "ni veille ni charge rapide en phase L" '[ ! -e "$T/vue/afc-essai" ] && ! grep -rqi "veille.sh" "$T/vue/zseance"'
chk "e refusé sans zboot.essai=051" '! bash "$SA/prepare.sh" e "$T/out" >/dev/null 2>&1'
echo "x zboot.chg=reel zboot.essai=051" > "$E.cmdline"
chk "capteurs.sh, micro.sh, bt.sh tels quels" 'cmp -s "$SRC/scripts/seance/capteurs.sh" "$T/vue/capteurs/capteurs.sh" && cmp -s "$SRC/scripts/seance-materiel-05/bt.sh" "$T/vue/seance-materiel/bt.sh" && cmp -s "$SRC/scripts/seance-materiel-05/micro.sh" "$T/vue/seance-materiel/micro.sh" && cmp -s "$SRC/scripts/seance-materiel-05/micro-capture.py" "$T/vue/seance-materiel/micro-capture.py"'
chk "pas de clé privée dans la copie" '! grep -rq "PRIVATE KEY" "$T/vue"'
L=$(grep '^I=IP_PC' "$T/l.txt")
chk "une seule ligne de copie" '[ "$(wc -l <<<"$L")" = 1 ] && [ -n "$L" ]'

echo "== B : serveur de réception"
/usr/bin/python3 -I "$SA/recoit.py" "$DEST" "$T/recu" $P > "$T/srv.log" 2>&1 & SRV=$!
for _ in $(seq 50); do curl -fs -o /dev/null "http://127.0.0.1:$P/seance.conf" && break; sleep 0.1; done
put() { curl -s -o /dev/null -w '%{http_code}' --path-as-is -T "$1" "http://127.0.0.1:$P$2"; }
echo essai > "$T/a"
chk "PUT accepté" '[ "$(put "$T/a" /recu/x.txt)" = 201 ] && cmp -s "$T/a" "$T/recu/x.txt"'
chk "PUT hors de /recu refusé" '[ "$(put "$T/a" /seance.tar)" = 403 ]'
chk "PUT ../ refusé" '[ "$(put "$T/a" /recu/../y.txt)" = 403 ]'
chk "PUT autre extension refusé" '[ "$(put "$T/a" /recu/x.sh)" = 403 ]'
head -c 9000000 /dev/zero > "$T/gros"
chk "PUT trop gros refusé" '[ "$(put "$T/gros" /recu/g.txt)" != 201 ] && [ ! -e "$T/recu/g.txt" ]'
chk "pas de liste du dossier" '[ "$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$P/")" = 404 ]'
chk "RECU dans le dossier servi refusé" '! /usr/bin/python3 -I "$SA/recoit.py" "$DEST" "$DEST/r" 18766 2>/dev/null'

echo "== C : ligne de copie"
l=${L//IP_PC/127.0.0.1}; l=${l//:8765/:$P}
chk "la ligne ne lance pas zseance" '[[ $L != *"zseance demarrer"* ]] && ! grep -q "zseance$" <<<"$L"'
chk "COPIE-OK, adresse gardée" '[[ $(cd "$HOME" && bash -c "$l" 2>&1) == *COPIE-OK* ]] && [ "$(cat "$HOME/seance-auto/ip")" = 127.0.0.1 ]'
# 2026-12-10 : la ligne pose ~/z ; sur le téléphone, « bash ~/z » suffit (demarrer par défaut)
chk "~/z posé : demarrer par défaut, l argument passe" '[ "$(cat "$HOME/z")" = "#!/bin/bash
exec bash ~/seance-auto/zseance \"\${@:-demarrer}\"" ] && bash -n "$HOME/z"'
cp "$DEST/seance.tar" "$T/bon.tar"; echo x >> "$DEST/seance.tar"
chk "copie altérée refusée" '[[ $(cd "$HOME" && bash -c "$l" 2>&1) != *COPIE-OK* ]]'
cp "$T/bon.tar" "$DEST/seance.tar"

# --- fausse racine, faux scripts ---
export ZS_COEURS=1 ZS_R=$R ZS_D=$HOME/seance-auto ZS_DORT=$B/dort ZS_TTY=$T/tty ZS_REBOOT=$B/redem ZS_UR=$K ZS_TMP=$T/tmp ZS_PORT=$P SEANCE_RACINE=$R
# un faux script de séance : note son appel, écrit un compte rendu ; un fichier
# $T/echec-NOM le fait finir en ARRET, $T/meurt-NOM simule un redémarrage imprévu
cat > "$T/faux.sh" <<'EOF'
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
n=$(basename "$0" .sh); a=${1:-}
case $n in
capteurs) f=capteurs.txt ;;
micro|bt|modem|swconf) f=$n-$a.txt ;;
revision) f=modem-revision.txt ;;
carte) f=modem-carte.txt ;;
micro-m6) [ "$a" = retour ] && f=micro-m6-retour.txt || f=micro-m6.txt ;;
*) f=$n.txt ;;
esac
c="$n${a:+ $*}"; c=${c/ 127.0.0.1/}; c=${c%% /*}
echo "$c [online $(cat "$ZS_R/run/zbatt/online")]" >> "$J"
T=${J%/*}; k=${c// /-}
[ ! -e "$T/meurt-$k" ] || { rm "$T/meurt-$k"; "$ZS_REBOOT" imprevu; kill -9 $PPID; exit; }
case $c in
pose-afc) mkdir -p "$HOME/afc-essai/orig" ;;
esac
exec 5>> "$HOME/$f"
case $c in
"capteurs avant" | "camera avant" | "bt horloge" | "bt retour" | pose-afc | defaire-afc) ;;
capteurs* | camera* | bt* | rtc* | repos* | afc)
	sh "$ZS_R/usr/local/sbin/zseance-b1lte" prendre "$n" >> "$T/seances" 2>&1 || echo "ARRET seance refusee" >&5 ;;
esac
[ "$n" != capteurs ] || echo "== capteurs.sh $a" >&5
case $c in
"capteurs avant") printf 'FLASH_I2C_HZ=100000001\nHUB_SPI_HZ=100000002\n' >&5 ;;
"bt horloge") echo BT_UART_HZ=26000000 >&5 ;;
"bt essai") echo "== B2 ter : pose" >&5 ;;
afc) echo 1 > "$ZS_R/run/zbatt/online" ;;
"camera avant") if [ -e "$T/inconnu" ]; then rm "$T/inconnu"; echo "ARRET horloge de I2C_CAM2 inconnue" >&5; else echo "OK I2C_CAM2_IPCLK_HZ=100000004 aa:bb:cc:dd:ee:ff" >&5; fi ;;
"micro lire") echo "zacpm[read]: LDO18M (0x57, vdd_codec_1p2 1200 mV) : lu 0x28 (vsel 40, bits 7:6 = 0)" >&5 ;;
"micro probe") echo 0xe8 > "$SUITE.ldo" ;;
"micro capture") echo son1 > "$HOME/micro-dmic1.wav"; echo son2 > "$HOME/micro-dmic2.wav" ;;
"capteurs essai") echo "essai SWCONF=${CAPTEURS_SWCONF:-0}" >> "$T/swconf.env"; mkdir -p "$HOME/seance-capteurs"; for x in 0x12 0x14 0x0d 0x0e 0x22 0x23 0x2a 0x2d; do echo "x sboot: $x NOM = 0x11"; done > "$HOME/seance-capteurs/k2.txt" ;;
"capteurs k3 1") echo 0x12 > "$SUITE.pb-0x14" ;;
"swconf ecrire") echo depart > "$HOME/swconf-depart.txt"; echo "CAPTEURS_SWCONF=${CAPTEURS_SWCONF:-}" >> "$T/swconf.env" ;;
"modem lire") echo "R3 : apres sim et un redemarrage, reel 0xaa" >&5 ;;
"modem reel 0xaa") [ ! -e "$T/refus" ] || { echo "ARRET inscription REFUSEE avec sys_rev=0xaa" >&5; } ;;
carte) if [ -e "$T/sans-ril" ]; then echo "VERDICT carte : PAS FAITE (lancer d abord modem.sh reel)" >&5; else echo "carte : raws" >&5; fi ;;
esac
[ ! -e "$T/echec-$k" ] || { echo "ARRET faux ecart" >&5; rm "$T/echec-$k"; }
# 2026-12-11 : Ctrl+C reçu par zseance, puis le vieux défaut (CONFORME et FIN
# quand même) ; « court » : le script dit lui-même sa sortie avant la fin
[ ! -e "$T/ctrlc-$k" ] || { rm "$T/ctrlc-$k"; kill -INT "$PPID"; sleep 0.3; echo "== resultat : CONFORME" >&5; }
[ ! -e "$T/court-$k" ] || { rm "$T/court-$k"; echo "interrompu : sortie avant la fin (code 1)" >&5; echo "== resultat : INTERROMPU" >&5; }
[ ! -e "$T/refus-$k" ] || { echo "REFUS E4a : pas de « oui »" >&5; echo "VERDICT essai : PAS FAITE (refus)" >&5; rm "$T/refus-$k"; }
[ "$n" != capteurs ] && echo FIN >&5 || echo "FIN $a" >&5
EOF
faussaire() {
	local f
	find "$ZS_D" -name '*.sh' ! -name seance.sh ! -path '*/anciens/*' | while read -r f; do cp "$T/faux.sh" "$f"; done
	for f in "$ZS_D/capteurs" "$ZS_D/essai/capteurs"; do [ ! -d "$f" ] || (cd "$f" && sha256sum capteurs.sh > SHA256SUMS); done
}
racine() {	# racine NUMÉRO "ligne de commande" NŒUDS...
	ZS_UV="#$1 SMP"; export ZS_UV
	mkdir -p "$R"/{run/zbatt,etc/ztos,etc/systemd/system,proc/sys/kernel/random} "$ZS_TMP"; rm -rf "$R/proc/device-tree"
	ln -sfn /dev/null "$R/etc/systemd/system/suspend.target"
	echo "$2" > "$R/proc/cmdline"; : > "$R/proc/modules"; shift 2
	mkdir -p "$R/sys/bus/platform/devices/10920000.i2c/i2c-9"
	for n; do mkdir -p "$R/proc/device-tree/soc@0/$n"; done
	[ -s "$R/proc/sys/kernel/random/boot_id" ] || echo boot-0 > "$R/proc/sys/kernel/random/boot_id"
	echo Charging > "$R/run/zbatt/status"; echo 400000 > "$R/run/zbatt/current_now"
}
bat() { echo "$1" > "$R/run/zbatt/capacity"; echo "$2" > "$R/run/zbatt/online"; }
neuf() {	# la copie refaite, l'état et les comptes rendus effacés
	rm -rf "${HOME:?}" "${R:?}"; mkdir -p "$HOME/seance-auto"; : > "$J"; rm -f "$SUITE".* "$T"/{echec,meurt}-* "$T/refus" "$T/inconnu"
	tar -xf "$DEST/seance.tar" -C "$ZS_D"; cp "$DEST/seance.sum" "$ZS_D/seance.sum"; faussaire
}
# tourne : relance après chaque redémarrage, comme le Terminal rouvert ; s'arrête
# au mode téléchargement, à une sortie sans redémarrage, ou après 45 tours
tourne() {
	local i a=demarrer
	[ -s "$ZS_D/ip" ] && [ ! -d "$ZS_D/etat" ] || a="demarrer 127.0.0.1"
	[ ! -d "$ZS_D/etat" ] || [ ! -s "$ZS_D/ip" ] || a=reprendre
	for ((i = 0; i < 45; i++)); do
		rm -f "$SUITE.reboot"
		# shellcheck disable=SC2086
		timeout 60 bash "$ZS_D/zseance" $a < /dev/null >> "$T/sortie" 2>&1; RC=$?
		a=reprendre
		[ -e "$SUITE.reboot" ] || return 0
		[ "$(cat "$SUITE.reboot")" != download ] || return 0
	done
	return 1
}
fait() { grep -v '^cable\|^systemctl' "$J" | sed 's/ \[.*//'; }
av() {	# av X Y : X (une ligne du journal) avant Y
	local a b; a=$(fait | grep -nxF -- "$1" | head -1 | cut -d: -f1); b=$(fait | grep -nxF -- "$2" | head -1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}
st() { cat "$ZS_D/etat/$1" 2>/dev/null; }

echo "== D : phase L d'un bloc"
echo oui > "$ZS_TTY"
neuf; racine 73 "x zboot.chg=reel"; bat 60 1
# l'essai n'existe qu'au moment où zseance l'attend : prepare e lancé alors
( until [ -e "$SUITE.essai" ]; do sleep 0.2; done; bash "$SA/prepare.sh" e "$T/out" essai.tar.odin > "$T/e.txt" 2>&1 ) > /dev/null 2>&1 & PE=$!
tourne; [ -e "$SUITE.essai" ] || kill $PE; wait $PE 2>/dev/null
SD=$R/etc/sudoers.d/zseance
chk "sudoers : posé 0440, ces deux règles seulement, gardé pendant la séance, dit une fois" '[ "$(stat -c %a "$SD")" = 440 ] && [ "$(grep -v "^#" "$SD" | tr "
" ",")" = "Defaults:$(id -un) verifypw=any,$(id -un) ALL=(ALL:ALL) NOPASSWD: ALL," ] && [ "$(grep -c "MOT DE PASSE : c.etait le dernier" "$ZS_D/compte-rendu.txt")" = 1 ]'
chk "phase L finie par le mode téléchargement" '[ "$(cat "$SUITE.reboot")" = download ]'
chk "prepare e" 'grep -q "^NOYAU_E=#90" "$T/e.txt" || { cat "$T/e.txt"; false; }'
chk "écran câble débranché" 'grep -qx "ecran \[online 0\]" "$J"'
chk "dvfs câble débranché" 'grep -qx "dvfs \[online 0\]" "$J"'
chk "lectures avant toute écriture" 'av "bt horloge" dvfs && av "capteurs avant" "bt horloge" && av "modem lire" "bt horloge"'
chk "micro : redémarrage entre lire et probe" 'fait | tr "\n" "," | grep -q "REBOOT ,micro probe,REBOOT ,REBOOT ,micro on,REBOOT ,modem sim,REBOOT ,modem reel 0xaa,REBOOT "'
chk "modem réel pas relancé en fin de phase L" '[ "$(fait | grep -c "modem reel")" = 1 ] && [ "$(st modem-aa-bis)$(st modem-ae-bis)" = sautesaute ]'
chk "M6 : simulation, redémarrage, capture, sons envoyés au PC" 'fait | tr "\n" "," | grep -q "micro capture-sim,REBOOT ,micro capture,REBOOT " && av "swconf sim" "micro capture-sim" && [ "$(base64 -d "$T/recu/micro-dmic2.txt")" = son2 ]'
chk "modem 0xae sauté si inscrit" '! fait | grep -q 0xae && [ "$(st modem-ae)" = saute ]'
chk "rp6 sautée à 60 %" '[ "$(st rp6)" = saute ]'
chk "valeurs envoyées au PC" 'grep -qx FLASH_I2C_HZ=100000001 "$T/recu/valeurs.txt" && grep -qx CAM_I2C_HZ=100000004 "$T/recu/valeurs.txt" && grep -qx BT_UART_HZ=26000000 "$T/recu/valeurs.txt"'
V=$T/recu/valeurs.txt
be() { bash "$SRC/scripts/build-essai-051.sh" "$@" 2>&1; }
chk "build-essai-051.sh lit valeurs.txt tel quel" '[[ $(be "$V") == *"FLASH_I2C_HZ=100000001 "*"HUB_SPI_HZ=100000002 "*"BT_UART_HZ=26000000 "*"CAM_I2C_HZ=100000004 "*"(version 0.5)"*"rien n"* ]]'
sed 's/^BT_UART_HZ=.*/BT_UART_HZ=INCONNU/' "$V" > "$T/v1.txt"; sed 's/^LECTURES=.*/LECTURES=bt-horloge/' "$V" > "$T/v2.txt"; grep -v FIN "$V" > "$T/v3.txt"; (echo KREL=x; cat "$V") > "$T/v4.txt"
for x in 1 2 3 4; do chk "valeurs $x refusées" '! be "$T/v$x.txt" > /dev/null'; done
chk "compte rendu au PC, adresses masquées" 'grep -q "xx:xx:xx:xx:xx:xx" "$T/recu/compte-rendu-seance1.txt" && ! grep -q "aa:bb:cc" "$T/recu/compte-rendu-seance1.txt"'
chk "reprise automatique posée" '[ -f "$HOME/.config/systemd/user/zseance.service" ] && grep -q "enable zseance" "$J"'
chk "essai reçu et vérifié" '[ -f "$HOME/seance-auto/essai/essai.conf" ] && grep -q "signature et empreintes verifiees" "$ZS_D/compte-rendu.txt"'
mkdir -p "$T/ve"; tar -xf "$DEST/essai.tar" -C "$T/ve"
chk "seance.sh, repos.sh, afc.sh tels quels dans l'essai" 'cmp -s "$SRC/scripts/telephone/seance.sh" "$T/ve/seance.sh" && cmp -s "$SRC/scripts/seance-repos/repos.sh" "$T/ve/repos-essai/repos.sh" && cmp -s "$SRC/scripts/telephone/afc.sh" "$T/ve/afc-essai/afc.sh" && (cd "$T/ve/afc-essai" && sha256sum -c --quiet SHA256SUMS)'
[ $NKO = 0 ] || fait | tr '\n' ','
cp -a "$HOME" "$T/apres-L"

echo "== E : phase E"
echo 0xe8 > "$SUITE.ldo"	# le PMIC garde ses registres
N="spi@10970000 camera@1a24300c serial@10840000 rtc@203c000"
: > "$J"; faussaire
# shellcheck disable=SC2086
racine 73 "x zboot.chg=reel" $N; bat 70 0
tourne
chk "toujours le BOOT normal : rien refait, Odin redemandé" '[ "$(cat "$SUITE.reboot")" = download ] && ! fait | grep -qv REBOOT'
# shellcheck disable=SC2086
racine 90 "x zboot.chg=reel zboot.essai=051" $N; : > "$J"; : > "$T/seances"; bat 70 0
tourne
chk "fin de la phase E : le PMIC est rendu avant SW_CONF (le S2MPB02 se lit par ce bus)" 'a=$(grep -n "PMIC, registres changes\|PMIC : rien a rendre" "$ZS_D/compte-rendu.txt" | tail -n 1 | cut -d: -f1); b=$(grep -n "swconf-retour.txt" "$ZS_D/compte-rendu.txt" | tail -n 1 | cut -d: -f1); [ -n "$a" ] && { [ -z "$b" ] || [ "$a" -lt "$b" ]; } && grep -q "^rendre() {" "$SRC/scripts/seance-auto/zseance" && [ "$(sed -n "/^rendre() {/,/^}/p" "$SRC/scripts/seance-auto/zseance" | grep -n "pmic_retour\|^	swconf_retour" | head -n 1 | grep -c pmic_retour)" = 1 ]'
chk "fin de la phase E : Odin, séance pas finie, sudoers gardé, PMIC déjà rendu" '[ "$(cat "$SUITE.reboot")" = download ] && [ ! -e "$ZS_D/fini" ] && [ -e "$SD" ] && fait | grep -qx "zacpm codec off" && [ -e "$ZS_D/k2-depart.rendu" ]'
chk "capteurs et caméra conformes : ni SW_CONF ni reprise" '! fait | grep -q swconf && [ "$(st swconf-ecrire)$(st capteurs-essai-bis)$(st camera-essai-bis)" = sautesautesaute ]'
chk "décharge accélérée pendant l attente de afc, arrêtée ensuite" 'grep -q "decharge acceleree : 1 coeurs" "$ZS_D/compte-rendu.txt" && grep -q "borne 60 %.*mA, 47 °C" "$ZS_D/compte-rendu.txt" && grep -A1 "decharge acceleree finie : 30 s" "$ZS_D/compte-rendu.txt" | grep -q "batterie a .* % : on reprend"'
# shellcheck disable=SC2086
racine 73 "x zboot.chg=reel" $N; n0=$(fait | wc -l)
tourne
chk "phase F sur le BOOT normal : modem déjà conforme, rien refait, séance finie sans Odin" '[ -e "$ZS_D/fini" ] && [ ! -e "$SUITE.reboot" ] && [ "$(fait | wc -l)" = "$n0" ] && [ "$(st modem-aa-fin)" = saute ] && ! grep -q "S2MPB02 pas sur ce BOOT" "$ZS_D/compte-rendu.txt"'
chk "sudoers : retiré à la fin de la séance" '[ ! -e "$SD" ] && grep -q "sudoers.d/zseance retire" "$ZS_D/compte-rendu.txt"'
chk "ordre des capteurs" 'av "capteurs essai" "capteurs hub" && av "capteurs hub" "capteurs k3 1" && av "capteurs k3 1" "capteurs lampe"'
chk "caméra, Bluetooth, RTC, repos, dans l ordre" 'av "capteurs lampe" "camera essai" && av "camera essai" "bt essai" && av "bt essai" "bt verifier" && av "bt verifier" "bt retour" && av "bt retour" "rtc sim" && av "rtc reel alarme" "repos 0x04"'
chk "redémarrage entre chaque passage de la RTC" 'fait | tr "\n" "," | grep -q "rtc sim,REBOOT ,rtc reel lecture,REBOOT ,rtc reel rudr,REBOOT ,rtc reel alarme,REBOOT "'
chk "une séance par démarrage : redémarrage entre capteurs et caméra" 'fait | tr "\n" "," | grep -q "capteurs lampe,REBOOT ,camera essai,REBOOT ,bt essai,"'
chk "séances prises par le vrai seance.sh, aucun refus" '[ "$(grep -c "prise pour ce" "$T/seances")" = 13 ] && ! grep -q REFUS "$T/seances" || { cat "$T/seances"; false; }'
chk "charge rapide : pose, afc, câble débranché, defaire, redémarrage" 'grep -v "^systemctl" "$J" | sed "s/ \[.*//" | tr "\n" "," | grep -q "pose-afc,afc,cable 0,defaire-afc,REBOOT ,"'
chk "PMIC rendu à la fin : LDO18M éteint, S2MPB02 comme lu en K2, rien d'autre" 'fait | grep -qx "zacpm codec off" && [ "$(fait | grep -c i2cset)" = 1 ] && fait | grep -qx "i2cset 0x59 0x14 0x11" && grep -q "0x57 : 0xe8 -> 0x28" "$ZS_D/compte-rendu.txt" && [ ! -e "$R/etc/ztos/codec.on" ]'
chk "afc à 60 % ou moins" '[ "$(cat "$R/run/zbatt/capacity")" -le 60 ]'
chk "zseance-b1lte retiré à la fin" '[ ! -e "$R/usr/local/sbin/zseance-b1lte" ]'
chk "originaux de la charge rapide rangés" '[ ! -d "$HOME/afc-essai/orig" ]'
chk "reprise automatique retirée, ~/z gardé (demarrer)" '[ ! -e "$HOME/.config/systemd/user/zseance.service" ] && grep -q "demarrer" "$HOME/z"'
chk "compte rendu terminé par FIN, envoyé" 'grep -qx FIN "$T/recu/compte-rendu-seance1.txt"'
[ $NKO = 0 ] || fait | tr '\n' ','

echo "== F : phase E, arrêts"
rejoue() { rm -rf "${HOME:?}" "${R:?}"; cp -a "$T/apres-L" "$HOME"; faussaire; : > "$J"; rm -f "$T"/suite.*; }
U="x zboot.chg=reel zboot.essai=051"
# shellcheck disable=SC2086
{ rejoue; racine 90 "x zboot.chg=reel" $N; bat 70 0; tourne; }
chk "#90 sans zboot.essai=051 : refusé" '[ $RC = 1 ] && [ -z "$(fait)" ]'
# shellcheck disable=SC2086
{ rejoue; racine 90 "$U" $N; bat 70 0; touch "$T/echec-afc"; tourne; }
chk "afc en arrêt : defaire-afc fait, x13alx décide" '[ "$(st afc)" = arret ] && [ "$(fait | tail -1)" = defaire-afc ] && [ ! -d "$HOME/afc-essai/orig" ] && [ ! -e "$ZS_D/fini" ]'
# shellcheck disable=SC2086
{ rejoue; racine 90 "$U" $N; bat 70 0; touch "$T/meurt-afc"; tourne; }
chk "redémarrage pendant afc : jamais relancée, notée interrompue, defaire-afc fait" '[ "$(st afc)" = interrompu ] && [ "$(fait | grep -cx afc)" = 1 ] && [ "$(fait | tail -1)" = defaire-afc ]'
echo f > "$ZS_TTY"
# shellcheck disable=SC2086
{ rejoue; racine 90 "$U" $N; bat 70 0; echo 0xe8 > "$SUITE.ldo"; touch "$T/echec-camera-essai"; tourne; }
chk "sans « oui » : PMIC pas touché, et dit" '! fait | grep -q "zacpm\|i2cset" && grep -q "ATTENTION : PMIC pas rendu" "$ZS_D/compte-rendu.txt"'
chk "sudoers : retiré à « f »" '[ ! -e "$SD" ]'
chk "f en phase E : fin, puis Odin vers le BOOT normal" '[ -e "$ZS_D/fini" ] && [ "$(cat "$SUITE.reboot")" = download ] && [ ! -e "$R/usr/local/sbin/zseance-b1lte" ]'
echo oui > "$ZS_TTY"

echo "== L : reprise de fin de phase E avec SW_CONF, puis phase F"
# comme x13alx : capteurs, lampe et caméra marqués « saute » à la main ; modem réel en arrêt
# shellcheck disable=SC2086
{ rejoue; racine 90 "$U" $N; bat 70 0; rm -f "$T/swconf.env"
  for i in capteurs-essai capteurs-hub capteurs-k3 capteurs-lampe camera-essai; do echo saute > "$ZS_D/etat/$i"; done
  echo saute > "$ZS_D/etat/repos"; echo arret > "$ZS_D/etat/rtc-sim"; for i in lecture rudr alarme; do echo saute > "$ZS_D/etat/rtc-$i"; done
  echo conforme > "$ZS_D/etat/bt-essai"; echo arret > "$ZS_D/etat/bt-verifier"; echo conforme > "$ZS_D/etat/bt-retour"
  echo saute > "$ZS_D/etat/modem-aa"; echo arret > "$ZS_D/etat/modem-aa-bis"; touch "$T/refus"; tourne; }
chk "reprise : SW_CONF, capteurs, hub, k3, lampe, redémarrage, SW_CONF reposé, caméra, puis rendu" '[[ $(fait | tr "\n" ",") == *"afc,defaire-afc,REBOOT ,repos 0x04,REBOOT ,swconf ecrire,swconf ecrire,capteurs essai,swconf ecrire,capteurs hub,swconf ecrire,capteurs k3 1,swconf ecrire,capteurs lampe,REBOOT ,swconf ecrire,camera essai,REBOOT ,rtc sim,REBOOT ,rtc reel lecture,REBOOT ,rtc reel rudr,REBOOT ,rtc reel alarme,REBOOT ,bt essai,REBOOT ,bt diag,bt retour,REBOOT ,i2cset 0x59 0x14 0x11,swconf retour,"* ]] || { fait | tr "\n" ","; false; }'
chk "capteurs.sh prévenu (CAPTEURS_SWCONF=1), SW_CONF rendu, Odin" 'grep -qx "essai SWCONF=1" "$T/swconf.env" && [ -e "$ZS_D/swconf-rendu" ] && [ "$(cat "$SUITE.reboot")" = download ] && [ "$(st capteurs-lampe-bis)$(st camera-essai-bis)" = conformeconforme ]'
# shellcheck disable=SC2086
racine 73 "x zboot.chg=reel" $N; : > "$J"; tourne
chk "phase F : 0xaa refait, refusé, puis 0xae ; séance finie" '[ "$(fait | tr "\n" ",")" = "modem reel 0xaa,REBOOT ,modem reel 0xae,REBOOT ," ] && [ -e "$ZS_D/fini" ] && [ ! -e "$SD" ]'
rm -f "$T/refus"
( R=$T/chaud; BAT=$T/chaud; mkdir -p "$R/run" "$R/sys/class/thermal/thermal_zone0"; echo 81000 > "$R/sys/class/thermal/thermal_zone0/temp"; echo 450000 > "$BAT/current_now"
  dit() { echo "$*"; }; eval "$(sed -n '/^CHAUFFE=/,/^attend_batterie() {/p' "$SRC/scripts/seance-auto/zseance" | sed '$d')"
  echo "LITTLE 50.0 BIG 60.0 x" > "$SUITE.ztemp"; [ "$(temp_max)" = 81 ] || echo "KO-MAX"
  ZS_COEURS=1; decharge_marche; p=$CHAUFFE; decharge_suivi "$(date +%s)" 90 90 80 0; ! kill -0 $p 2>/dev/null && [ -z "$CHAUFFE" ] && decharge_marche && [ -z "$CHAUFFE" ] ) > "$T/chaud.txt" 2>&1
( R=$T/aveugle; BAT=$R; mkdir -p "$R"; : > "$SUITE.ztemp"; dit() { echo "$*"; }; eval "$(sed -n '/^CHAUFFE=/,/^attend_batterie() {/p' "$SRC/scripts/seance-auto/zseance" | sed '$d')"
  [ -z "$(temp_max)" ] && ZS_COEURS=1 decharge_marche && [ -z "$CHAUFFE" ] ) > "$T/aveugle.txt" 2>&1
chk "décharge : température illisible, aucune charge ajoutée, dit" '[ $? = 0 ] && grep -q "temperature illisible : pas de decharge acceleree" "$T/aveugle.txt"'
rm -f "$SUITE.ztemp"
chk "décharge : 81 °C, charge arrêtée pour de bon, dit" '! grep -q KO-MAX "$T/chaud.txt" && grep -q "ARRETEE : 81 °C" "$T/chaud.txt" && grep -q "courant 450 mA, 81 °C ; estimation" "$T/chaud.txt"'

echo "== M : séance 2 (ce qui reste), après une séance 1 finie"
# la séance 1 du cas précédent est finie ; « demarrer » range son état et commence la 2
: > "$J"; rm -f "$T/refus" "$T/swconf.env"; cp "$ZS_D/compte-rendu.txt" "$T/cr1.txt"
# shellcheck disable=SC2086
racine 73 "x zboot.chg=reel" $N; bat 61 0
timeout 60 bash "$ZS_D/zseance" demarrer < /dev/null >> "$T/sortie" 2>&1
A=$(ls -d "$ZS_D"/anciens/seance-1-* 2>/dev/null | head -n 1)
chk "séance 1 rangée, pas effacée (état, compte rendu), séance 2 commencée" '[ -n "$A" ] && [ -s "$A/etat/afc" ] && cmp -s "$A/compte-rendu.txt" "$T/cr1.txt" && [ -e "$A/fini" ] && [ "$(cat "$ZS_D/numero")" = 2 ] && [ ! -e "$ZS_D/fini" ]'
tourne
chk "séance 2, BOOT normal : modem 0xaa seul (inscrit : pas de 0xae), puis Odin vers le BOOT d essai" '[ "$(fait | tr "\n" ",")" = "modem reel 0xaa,REBOOT ,REBOOT download," ] && [ "$(st modem-ae)" = saute ]'
# shellcheck disable=SC2086
racine 90 "$U" $N; : > "$J"; : > "$T/seances"; bat 61 0; echo arret > "$ZS_D/etat/modem-aa"; tourne
chk "séance 2, BOOT d essai : SW_CONF, capteurs, caméra, repos, RTC, Bluetooth, charge rapide en dernier, rendu, Odin" '[ "$(fait | tr "\n" ",")" = "swconf ecrire,swconf ecrire,capteurs essai,swconf ecrire,capteurs hub,swconf ecrire,capteurs k3 1,swconf ecrire,capteurs lampe,REBOOT ,swconf ecrire,camera essai,REBOOT ,repos 0x04,REBOOT ,rtc sim,REBOOT ,rtc reel lecture,REBOOT ,rtc reel rudr,REBOOT ,rtc reel alarme,REBOOT ,bt essai,REBOOT ,bt diag,bt retour,REBOOT ,bt essai,REBOOT ,bt verifier,bt diag,bt retour,REBOOT ,pose-afc,afc,defaire-afc,REBOOT ,i2cset 0x59 0x14 0x11,swconf retour,REBOOT download," ] && [ "$(st bt-retour-fin-ter)" = conforme ] && [ "$(st capteurs-essai-bis)$(st capteurs-lampe-bis)$(st camera-essai-bis)$(st bt-reprise-bis)$(st bt-diag-bis)$(st bt-retour-fin-bis)$(st repos-bis)" = sautesautesautesautesautesautesaute ] || { fait | tr "\n" ","; false; }'
chk "séance 2 : SW_CONF dit à capteurs.sh ; charge rapide à 61 % : aucune charge ajoutée avant elle" 'grep -qx "essai SWCONF=1" "$T/swconf.env" && ! grep -q "coeurs au travail" "$ZS_D/compte-rendu.txt" && grep -q "afc demande 20 a 60 %" "$ZS_D/compte-rendu.txt"'
# shellcheck disable=SC2086
racine 73 "x zboot.chg=reel" $N; : > "$J"; tourne
chk "séance 2, retour au BOOT normal : modem 0xaa refait (V1), puis fin" '[ "$(fait | tr "\n" ",")" = "modem reel 0xaa,REBOOT ,REBOOT ,micro parole,REBOOT ," ] && [ "$(st micro-parole)$(st modem-aa-fin)" = conformeconforme ] && ! ls "$HOME"/micro-parole*.wav "$T/recu"/micro-parole* > /dev/null 2>&1 && [ "$(st modem-ae-fin)" = saute ]'
echo "ok  CP en ligne (ONLINE)" > "$HOME/modem-reel.txt.tmp"; rm -f "$ZS_D/fini"; : > "$J"; tourne; tourne
chk "reste d un passage interrompu de modem.sh : joint au compte rendu, une seule fois" '[ "$(grep -c "reste d.un passage interrompu de modem.sh : modem-reel.txt.tmp" "$ZS_D/compte-rendu.txt")" = 1 ] && grep -q "^ok  CP en ligne (ONLINE)" "$ZS_D/compte-rendu.txt"'
chk "séance 2 finie sur le BOOT normal, bilan de la séance 2 seulement" '[ -e "$ZS_D/fini" ] && grep -q "E afc *conforme" "$ZS_D/compte-rendu.txt" && ! grep -q "rp6\|micro-probe" "$ZS_D/compte-rendu.txt"'
# séance 4 (2026-12-10, ztOS 0.5.1) : après la 3, phase L seule, puis la fin
echo 3 > "$ZS_D/numero"; touch "$R/etc/ztos/micro.on"; : > "$J"; rm -f "$SUITE.reboot"
timeout 60 bash "$ZS_D/zseance" demarrer < /dev/null > "$T/s3.txt" 2>&1; RC=$?
chk "séance 4 après la 3 : séance 3 rangée, relevé du micro puis révision du modem, finie sans Odin ni redémarrage, micro.on de l image gardé" '[ $RC = 0 ] && [ "$(cat "$ZS_D/numero")" = 4 ] && [ "$(ls -d "$ZS_D"/anciens/seance-* | wc -l)" = 2 ] && [ "$(fait | tr "\n" ",")" = "micro-releve,revision," ] && [ "$(st micro-releve)$(st modem-revision)" = conformeconforme ] && [ -e "$ZS_D/fini" ] && [ -e "$R/etc/ztos/micro.on" ] && [ ! -e "$SUITE.reboot" ] && [ -s "$HOME/swconf-depart.txt" ] && grep -q "rien a rendre : la seance 4" "$T/s3.txt" || { fait; cat "$T/s3.txt"; false; }'
# séance 5 (2026-12-10, M6) : après la 4 ; « oui » (ZS_TTY), le module
# remplacé, TOUJOURS un redémarrage, puis la relecture seule et la fin
: > "$J"; rm -f "$SUITE.reboot"; cat "$ZS_TTY" > "$T/tty.avant"
chk "séance 5 : micro-m6.sh, son-releve.sh et le module servis tels quels, bloc args de 53-zrn-micros.conf" '[ $RC = 0 ] && cmp -s "$SRC/scripts/seance-materiel-05/son-releve.sh" "$T/vue/seance-materiel/son-releve.sh" && cmp -s "$SRC/scripts/seance-materiel-05/micro-m6.sh" "$T/vue/m6/micro-m6.sh" && cmp -s "$M6/snd-zrn-abox-b1lte.ko" "$T/vue/m6/snd-zrn-abox-b1lte.ko" && grep -qx "api.alsa.path = \"hw:ZrnAboxB1lte,1\"" "$T/vue/m6/micros.props" && (cd "$T/vue/m6" && sha256sum -c --quiet SHA256SUMS) && grep -q "^PARTIES_L=.* m6" "$T/vue/seance.conf"'
timeout 60 bash "$ZS_D/zseance" demarrer < /dev/null > "$T/s5.txt" 2>&1; RC=$?
for _ in 1 2 3; do [ -e "$SUITE.reboot" ] || break; rm -f "$SUITE.reboot"; timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null >> "$T/s5.txt" 2>&1; RC=$?; done
chk "séance 5 après la 4 : séance 4 rangée, « oui », micro-m6 essai, redémarrage, relecture, relevé du son, finie sans Odin" '[ $RC = 0 ] && [ "$(cat "$ZS_D/numero")" = 5 ] && [ "$(ls -d "$ZS_D"/anciens/seance-* | wc -l)" = 3 ] && [ "$(fait | tr "\n" ",")" = "micro-m6 essai,REBOOT ,micro-m6 retour,son-releve," ] && [ "$(st micro-m6)$(st micro-m6-retour)$(st son-releve)" = conformeconformeconforme ] && grep -q "ECRITURE : M6 : le module du son remplace" "$T/s5.txt" && [ -e "$ZS_D/fini" ] && [ -e "$R/etc/ztos/micro.on" ] && [ ! -e "$SUITE.reboot" ] || { fait; cat "$T/s5.txt"; false; }'
# 2026-12-11 : ~/z gardé par finir (demarrer par défaut) ; « bash ~/z » seul dit la suite
chk "séance 5 finie : ~/z gardé, demarrer par défaut" '[ "$(cat "$HOME/z")" = "#!/bin/bash
exec bash ~/seance-auto/zseance \"\${@:-demarrer}\"" ]'
timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null > "$T/s5r.txt" 2>&1
chk "reprendre après la fin : « Seance 5 deja finie », la suivante dite" 'grep -q "Seance 5 deja finie.*la suivante : bash ~/z demarrer" "$T/s5r.txt" && [ "$(cat "$ZS_D/numero")" = 5 ]'
# séance 6 : la 5 refaite, lancée comme x13alx le fait (« bash ~/z demarrer »)
: > "$J"; rm -f "$SUITE.reboot"
timeout 60 bash "$HOME/z" demarrer < /dev/null > "$T/s6.txt" 2>&1; RC=$?
for _ in 1 2 3; do [ -e "$SUITE.reboot" ] || break; rm -f "$SUITE.reboot"; timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null >> "$T/s6.txt" 2>&1; RC=$?; done
chk "séance 6 (la 5 refaite) par « bash ~/z demarrer » : séance 5 rangée, mêmes étapes, finie" '[ $RC = 0 ] && [ "$(cat "$ZS_D/numero")" = 6 ] && [ "$(ls -d "$ZS_D"/anciens/seance-* | wc -l)" = 4 ] && grep -q "seance 6 : la 5 refaite" "$T/s6.txt" && [ "$(fait | tr "\n" ",")" = "micro-m6 essai,REBOOT ,micro-m6 retour,son-releve," ] && [ "$(st micro-m6)$(st micro-m6-retour)$(st son-releve)" = conformeconformeconforme ] && [ -e "$ZS_D/fini" ] && [ -s "$T/recu/compte-rendu-seance6.txt" ] && grep -q "x13alx : pret (micro-m6-retour)" "$T/s6.txt" || { fait; cat "$T/s6.txt"; false; }'
# séance 7 (2026-12-11) : après la 6, « bash ~/z » range la 6 et lance la 7 (la carte SIM)
: > "$J"; rm -f "$SUITE.reboot"
timeout 60 bash "$HOME/z" < /dev/null > "$T/s7.txt" 2>&1; RC=$?
for _ in 1 2 3; do [ -e "$SUITE.reboot" ] || break; rm -f "$SUITE.reboot"; timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null >> "$T/s7.txt" 2>&1; RC=$?; done
chk "séance 7 après la 6 : la 6 rangée, la carte SIM annoncée, ses étapes, finie sans BOOT d essai" '[ $RC = 0 ] && [ "$(cat "$ZS_D/numero")" = 7 ] && [ "$(ls -d "$ZS_D"/anciens/seance-* | wc -l)" = 5 ] && grep -q "seance 7 : la carte SIM" "$T/s7.txt" && [ "$(fait | tr "\n" ",")" = "modem lire,modem sim,REBOOT ,modem reel 0xaa neuf lecture,carte," ] && [ -e "$ZS_D/fini" ] && ! grep -q "BOOT d.essai unique" "$T/s7.txt" || { fait; tail -n 15 "$T/s7.txt"; false; }'
timeout 60 bash "$HOME/z" < /dev/null > "$T/s8.txt" 2>&1; RC=$?
chk "pas de séance 8 (après la 7) : refus, rien rangé" '[ $RC = 1 ] && grep -q "pas d.autre seance prevue" "$T/s8.txt" && [ -e "$ZS_D/fini" ] && [ "$(ls -d "$ZS_D"/anciens/seance-* | wc -l)" = 5 ]'
# séance 5 sans « oui » : rien changé, pas de redémarrage
rm -rf "${ZS_D:?}/anciens/seance-5-"*; mv "$ZS_D"/anciens/seance-4-* "$T/s4-range"; mv "$T/s4-range/etat" "$ZS_D/etat"; mv "$T/s4-range/fini" "$T/s4-range/compte-rendu.txt" "$ZS_D/"
echo 4 > "$ZS_D/numero"; echo non > "$ZS_TTY"; : > "$J"; rm -f "$SUITE.reboot"
timeout 60 bash "$ZS_D/zseance" demarrer < /dev/null > "$T/s5n.txt" 2>&1; RC=$?
chk "séance 5, « non » : micro-m6 sautée, rien lancé, pas de redémarrage" '[ "$(st micro-m6)" = saute ] && ! fait | grep -q "micro-m6 essai" && ! grep -q "^REBOOT" "$J" || { fait; cat "$T/s5n.txt"; false; }'
cp "$T/tty.avant" "$ZS_TTY"
# 2026-12-11 (séance 6 : son-releve noté conforme après un Ctrl+C) : la
# séance 5 rejouée après la 4 ; après le redémarrage, « Pret ? » d'abord ;
# Ctrl+C pendant son-releve : interrompue, jamais conforme, dite au bilan
rm -rf "${ZS_D:?}/anciens/seance-5-"*; mv "$ZS_D"/anciens/seance-4-* "$T/s4-range2"; mv "$T/s4-range2/etat" "$ZS_D/etat"; mv "$T/s4-range2/fini" "$T/s4-range2/compte-rendu.txt" "$ZS_D/"
echo 4 > "$ZS_D/numero"; : > "$J"; rm -f "$SUITE.reboot"; touch "$T/ctrlc-son-releve"
timeout 60 bash "$ZS_D/zseance" demarrer < /dev/null > "$T/si.txt" 2>&1
chk "interrompu : micro-m6 puis le redémarrage" '[ -e "$SUITE.reboot" ] && [ "$(fait | tr "\n" ",")" = "micro-m6 essai,REBOOT ," ]'
rm -f "$SUITE.reboot"; echo non > "$ZS_TTY"
timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null >> "$T/si.txt" 2>&1; RC=$?
chk "reprise après le redémarrage, « non » à « Pret ? » : rien lancé, rien noté" '[ $RC = 0 ] && grep -q "Pret a lancer la suite (micro-m6-retour) ? o/n" "$T/si.txt" && grep -q "x13alx : pas pret" "$T/si.txt" && [ "$(fait | tr "\n" ",")" = "micro-m6 essai,REBOOT ," ] && [ -z "$(st micro-m6-retour)" ] || { fait; cat "$T/si.txt"; false; }'
echo oui > "$ZS_TTY"
timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null >> "$T/si.txt" 2>&1
chk "Ctrl+C pendant son-releve (son script dit CONFORME, FIN) : interrompue, jamais conforme" '[ "$(st micro-m6-retour)" = conforme ] && [ "$(st son-releve)" = interrompu ] && grep -q "INTERROMPUE : etape son-releve" "$T/si.txt" && ! grep -q "son-releve : CONFORME" "$T/si.txt" || { fait; cat "$T/si.txt"; false; }'
echo f > "$ZS_TTY"
timeout 60 bash "$ZS_D/zseance" reprendre < /dev/null >> "$T/si.txt" 2>&1
chk "bilan : son-releve « interrompu »" 'grep -qE "L son-releve +interrompu" "$ZS_D/compte-rendu.txt" && [ -e "$ZS_D/fini" ] || { tail -n 20 "$ZS_D/compte-rendu.txt"; false; }'
cp "$T/tty.avant" "$ZS_TTY"
# « bash ~/z son » : son-releve seul, hors séance, envoyé au PC
n=$(wc -l < "$ZS_D/compte-rendu.txt"); e=$(cat "$ZS_D"/etat/* | tr "\n" ,); : > "$J"; rm -f "$T"/recu/son-releve-*
timeout 60 bash "$HOME/z" son < /dev/null > "$T/zson.txt" 2>&1; RC=$?
chk "bash ~/z son : son-releve seul, envoyé au PC, séance pas touchée" '[ $RC = 0 ] && [ "$(fait | tr "\n" ",")" = "son-releve," ] && ls "$T"/recu/son-releve-*.txt > /dev/null 2>&1 && grep -q "envoye au PC" "$T/zson.txt" && [ "$(wc -l < "$ZS_D/compte-rendu.txt")" = "$n" ] && [ "$(cat "$ZS_D"/etat/* | tr "\n" ,)" = "$e" ] || { fait; cat "$T/zson.txt"; false; }'
# verdict, fichier par fichier
( eval "$(sed -n '/^partie() {/p;/^verdict() {/,/^}/p' "$SRC/scripts/seance-auto/zseance")"
  v() { printf "$1" > "$T/v.txt"; verdict "$T/v.txt"; }
  [ "$(v 'ok\n== resultat : CONFORME\nFIN\n')" = conforme ] && [ "$(v 'ok\n== resultat : CONFORME\n')" = interrompu ] &&
  [ "$(v 'interrompu : signal INT\n== resultat : INTERROMPU\nFIN\n')" = interrompu ] &&
  [ "$(v 'interrompu : sortie avant la fin (code 1)\n== resultat : INTERROMPU\necarts : 0\nFIN\n')" = interrompu ] &&
  [ "$(v '== resultat : ARRET\nFIN\n')" = arret ] && [ "$(v '== resultat : PAS FAITE\nFIN\n')" = arret ] &&
  [ "$(v 'REFUS x\n== resultat : PAS FAITE\nFIN\n')" = refus ] && [ "$(v 'ecarts : 0\nFIN\n')" = conforme ] ) &&
	ok "verdict : sans FIN ou INTERROMPU → interrompu ; dernier résultat pas CONFORME → arret" || ko "verdict"
# décharge avant la charge rapide : la charge ajoutée s'arrête 2 % avant la borne
( R=$T/afcd; BAT=$R/run/zbatt; D=$T/afcd; mkdir -p "$BAT"; echo 70 > "$BAT/capacity"; echo 0 > "$BAT/online"; echo 400000 > "$BAT/current_now"
  dit() { echo "$*"; }; capa() { cat "$BAT/capacity"; }; champ() { [ "$2" = 4 ] && echo 20 || echo 60; }; attend_cable() { :; }; online() { echo 0; }
  DORT=baisse; baisse() { echo $(($(cat "$BAT/capacity") - 1)) > "$BAT/capacity"; [ -z "$CHAUFFE" ] || echo "$(cat "$BAT/capacity")" >> "$T/afcd/avec"; }
  eval "$(sed -n '/^CHAUFFE=/,/^# ---------- les étapes ----------$/p' "$SRC/scripts/seance-auto/zseance" | sed '$d')"
  ZS_COEURS=1; attend_batterie afc ) > "$T/afcd.txt" 2>&1
chk "avant la charge rapide : charge ajoutée jusqu à 62 %, puis sans elle jusqu à 60 %" '[ "$(tail -n 1 "$T/afcd/avec")" = 62 ] && grep -q "decharge acceleree arretee a 62 %" "$T/afcd.txt" && grep -q "batterie a 60 % : on reprend" "$T/afcd.txt" || { cat "$T/afcd.txt"; false; }'
# afc.sh : les attentes, les vraies
sed -n '/^# >>> afc-attentes$/,/^# <<< afc-attentes$/p' "$SRC/scripts/telephone/afc.sh" > "$T/afc-att.sh"
af() { (PATH=$B:$PATH; dit() { echo "$*"; }; sleep() { echo x >> "$T/afc.n"; [ ! -s "$T/afc.suite" ] || { [ "$(wc -l < "$T/afc.n")" -lt 3 ] || cp "$T/afc.suite" "$T/afc.dmesg"; }; }
  attend_online() { [ -e "$T/afc.debr" ]; }; AFC_UPTIME=$T/afc.up; . "$T/afc-att.sh"; "$@"); }
faux dmesg 'cat "${J%/*}/afc.dmesg" 2>/dev/null'
echo "1000.00 1" > "$T/afc.up"; : > "$T/afc.n"; rm -f "$T/afc.suite"
echo "[  990.000000] zboot| chg[reel]: sans cable, BC_STATUS 0, batterie 301, chargeur 352, usb 300 (0,1 C)" > "$T/afc.dmesg"
chk "afc : chargeur à 35,2 °C : pas d attente" '[ "$(af temp_zchg chargeur)" = 352 ] && af attend_froid > "$T/afc.txt" && [ ! -s "$T/afc.n" ]'
echo "[  990.000000] zboot| chg[reel]: sans cable, BC_STATUS 0, batterie 370, chargeur 427, usb 330 (0,1 C)" > "$T/afc.dmesg"
echo "[  995.000000] zboot| chg[reel]: sans cable, BC_STATUS 0, batterie 350, chargeur 379, usb 330 (0,1 C)" > "$T/afc.suite"
chk "afc : chargeur à 42,7 °C : attend, puis part à 37,9 °C" 'af attend_froid > "$T/afc.txt" && [ "$(wc -l < "$T/afc.n")" = 3 ] && grep -q "chargeur a 427 (0,1 C) : j.attends 38,0 C" "$T/afc.txt" && grep -q "chargeur a 379 .* sous 38,0 C" "$T/afc.txt"'
rm -f "$T/afc.suite"; : > "$T/afc.n"; echo "[  100.000000] zboot| chg[reel]: sans cable, BC_STATUS 0, batterie 300, chargeur 300, usb 300 (0,1 C)" > "$T/afc.dmesg"
chk "afc : température vieille de 15 min : pas crue, refus au bout de l attente" '[ -z "$(af temp_zchg chargeur)" ] && ! AFC_FROID=2 af attend_froid > "$T/afc.txt" && [ "$(wc -l < "$T/afc.n")" = 2 ]'
: > "$T/afc.n"; chk "afc : jamais débranché : 20 rappels, échec, sans le mot ARRET" '! af attend_debranche > "$T/afc.txt" && [ "$(grep -c "rappel" "$T/afc.txt")" = 20 ] && ! grep -q ARRET "$T/afc.txt"'
touch "$T/afc.debr"; chk "afc : débranché : aucun rappel" 'af attend_debranche > "$T/afc.txt" && [ ! -s "$T/afc.txt" ]'; rm -f "$T/afc.debr"
# tenu : un retour à 5 V sur le seuil de température n'est pas un écart
tn() { (kc() { grep -c -- "$1" "$T/afc.j"; }; w() { echo "$*"; }; ko() { echo "ECART  $*"; }; ok() { echo "ok     $*"; }
  chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
  eval "$(sed -n '/^tenu() {/,/^}/p' "$SRC/scripts/telephone/afc.sh")"; tenu "A2, 10 min"); }
printf '%s\n' 'chg[afc]: chargeur 460 >= 460 en 9 V' 'chg[afc]: retour a 5 V (chargeur 460 >= 460 en 9 V) : reponse 0 3, vbadc 3' > "$T/afc.j"
chk "afc : retour à 5 V sur le seuil de 46 °C, annoncé : NOTE, pas d écart" 'tn > "$T/afc.txt"; ! grep -q ECART "$T/afc.txt" && grep -q "NOTE .* 1 retour(s) a 5 V sur le seuil de 46 C" "$T/afc.txt"'
echo 'chg[afc]: retour a 5 V (9 V quitte : overvoltage, none, froid 0) : reponse 0 3, vbadc 3' >> "$T/afc.j"
chk "afc : retour à 5 V pour une autre raison : écart" 'tn | grep -q "^ECART  A2, 10 min : aucun retour a 5 V hors seuil"'
printf '%s\n' 'chg[afc]: chargeur 461 >= 460 en 9 V' 'chg[afc]: chargeur 439 <= 440, ligne 9 V' > "$T/afc.j"
chk "afc : limite à 46 °C puis ligne 9 V revenue : NOTE, pas d écart" 'tn > "$T/afc.txt"; ! grep -q ECART "$T/afc.txt" && grep -q "limite 1000 / 1400 mA), ligne 9 V revenue 1 fois" "$T/afc.txt"'
chk "afc.sh : délai de débranchement : NOTE, zchg arrêté, sortie 0 ; 9 V tenu exigé" 'grep -q "^	dit \"NOTE : EP-TA200 pas debranche en 10 min" "$SRC/scripts/telephone/afc.sh" && ! grep -q "pas debranche en 2 min" "$SRC/scripts/telephone/afc.sh" && [ "$(grep -c "^tenu \"A[23]," "$SRC/scripts/telephone/afc.sh")" = 2 ] && dash -n "$SRC/scripts/telephone/afc.sh"'

echo "== N : séance 2, reprises malgré « saute » et « arret » (Bluetooth, repos)"
# comme le téléphone : rtc conforme ; bt-reprise sautée (donc diag et retour), repos en arrêt
ZS2=$T/s2; rm -rf "$ZS2"; mkdir -p "$ZS2/etat"
( ZS_D=$ZS2; D=$ZS2; . <(sed -n '/^ETAPES=/,/^numero$/p;/^champ()/p;/^statut()/p;/^finie()/p;/^marque()/p;/^capa()/p;/^conf()/p;/^pret()/,/^}/p;/^sans_objet()/,/^}/p;/^choisir()/,/^}/p' "$SRC/scripts/seance-auto/zseance" | sed 's/^D=.*//')
  D=$ZS2; ET=$ZS2/etat; BAT=$ZS2; DT=$ZS2/dt; Z=$ZS2/ztos; PHASE=E; mkdir -p "$DT/rtc@203c000" "$DT/serial@10840000"; echo 50 > "$BAT/capacity"; echo 2 > "$D/numero"; numero
  printf 'PARTIES_L=modem seance\n' > "$D/seance.conf"; mkdir -p "$D/essai"; printf 'PARTIES_E=capteurs-essai bt camera-essai rtc repos afc\n' > "$D/essai/essai.conf"
  dit() { :; }
  for i in swconf-ecrire rtc-sim rtc-lecture rtc-rudr rtc-alarme capteurs-essai-bis capteurs-hub-bis capteurs-k3-bis capteurs-lampe-bis camera-essai-bis; do echo conforme > "$ET/$i"; done
  for i in capteurs-essai capteurs-hub capteurs-k3 capteurs-lampe camera-essai bt-reprise bt-diag bt-retour-fin; do echo saute > "$ET/$i"; done
  echo arret > "$ET/repos"
  o=; for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do choisir; [ -n "$CHOIX" ] || break; o="$o$CHOIX,"; echo conforme > "$ET/$CHOIX"; done; echo "$o" ) > "$T/s2.txt" 2>&1
( ZS_D=$ZS2; D=$ZS2; . <(sed -n '/^ETAPES=/,/^numero$/p;/^champ()/p;/^conf()/p;/^statut()/p;/^sans_objet()/,/^}/p' "$SRC/scripts/seance-auto/zseance")
  ET=$ZS2/etat; Z=$ZS2/ztos; DT=$ZS2/dt; mkdir -p "$Z"; rm -f "$ET"/bt-*; echo conforme > "$ET/bt-retour-fin"; echo conforme > "$ET/bt-diag"; echo conforme > "$ET/bt-reprise-bis"
  touch "$Z/bt.on"; echo "a[$(sans_objet bt-retour-fin-bis)] b[$(sans_objet bt-diag-bis)]"
  rm "$Z/bt.on"; echo saute > "$ET/bt-reprise-bis"; echo "c[$(sans_objet bt-retour-fin-bis)]" ) > "$T/s3.txt" 2>&1
chk "bt-retour-fin-bis : pas sautée sur un retour plus ancien quand bt.on est posé ; sautée sans reprise ni bt.on" '[ "$(tr "
" " " < "$T/s3.txt")" = "a[] b[] c[pas de reprise du Bluetooth, bt.on absent] " ] || { cat "$T/s3.txt"; false; }'
chk "reprises dans l ordre : Bluetooth, repos, Bluetooth avec USI_OPTION, caméra (allumage réel), puis la charge rapide" '[ "$(cat "$T/s2.txt")" = "bt-reprise-bis,bt-diag-bis,bt-retour-fin-bis,repos-bis,bt-reprise-ter,bt-verifier-ter,bt-diag-ter,bt-retour-fin-ter,camera-essai-ter,afc," ] || { cat "$T/s2.txt"; false; }'
# bt.sh : reprise d'un essai arrêté après la pose
sed -n '/^# >>> bt-reprise$/,/^# <<< bt-reprise$/p' "$SRC/scripts/seance-materiel-05/bt.sh" > "$T/bt-rep.sh"
btr() { (. "$T/bt-rep.sh"; "$@"); }
X=$T/btx; rm -rf "$X"; mkdir -p "$X/extra" "$X/src" "$X/fw"
for m in a.ko b.ko; do echo "module $m" > "$X/src/$m"; done; (cd "$X/src" && sha256sum a.ko b.ko > SHA256SUMS)
chk "bt : aucun module posé : 0" '[ "$(btr poses "$X/extra" "$X/src/SHA256SUMS" a.ko b.ko)" = 0 ]'
cp "$X/src/a.ko" "$X/extra/"
chk "bt : pose partielle : refus" '! btr poses "$X/extra" "$X/src/SHA256SUMS" a.ko b.ko > /dev/null'
cp "$X/src/b.ko" "$X/extra/"
chk "bt : tous posés, empreintes attendues : acceptés" '[ "$(btr poses "$X/extra" "$X/src/SHA256SUMS" a.ko b.ko)" = 2 ]'
echo autre >> "$X/extra/b.ko"
chk "bt : tous posés, une empreinte autre : refus" '! btr poses "$X/extra" "$X/src/SHA256SUMS" a.ko b.ko > /dev/null'
: > "$X/fw/bcm4375B1_semco_sem.hcd"
btr hcd_reste "$X/fw"; chk "bt : pas de BCM.hcd : 0" "[ $? = 0 ]"
ln -s bcm4375B1_semco_sem.hcd "$X/fw/BCM.hcd"; btr hcd_reste "$X/fw"; chk "bt : BCM.hcd, lien de zbt-b1lte : 2 (noté, retiré au retour)" "[ $? = 2 ]"
rm "$X/fw/BCM.hcd"; ln -s /etc/passwd "$X/fw/BCM.hcd"; btr hcd_reste "$X/fw"; chk "bt : BCM.hcd, lien vers autre chose : 1 (arrêt)" "[ $? = 1 ]"
rm "$X/fw/BCM.hcd"; echo x > "$X/fw/BCM.hcd"; btr hcd_reste "$X/fw"; chk "bt : BCM.hcd, vrai fichier : 1 (arrêt)" "[ $? = 1 ]"
# zbt-b1lte corrigé : posé avec l'ancien gardé, remis au retour
ZI=$X/sbin/zbt-b1lte; mkdir -p "$X/sbin"; echo "ancien de l image" > "$ZI"; echo "corrige USI_OPTION" > "$X/neuf"; ha=$(sha256sum < "$ZI")
r=$(PATH=$B:$PATH btr zbt_pose "$X/neuf" "$ZI" "$X/garde")
chk "zbt-b1lte : posé, l ancien gardé avec son empreinte" '[ "$r" = pose ] && cmp -s "$ZI" "$X/neuf" && [ "$(sha256sum < "$X/garde/zbt-b1lte")" = "$ha" ] && (cd "$X/garde" && sha256sum -c --quiet SHA256SUMS)'
chk "zbt-b1lte : déjà le corrigé : rien refait, l ancien toujours gardé" '[ "$(PATH=$B:$PATH btr zbt_pose "$X/neuf" "$ZI" "$X/garde")" = deja ] && [ "$(sha256sum < "$X/garde/zbt-b1lte")" = "$ha" ]'
echo "autre chose" > "$ZI"
chk "zbt-b1lte : installé ni l ancien ni le corrigé alors qu un ancien est gardé : refus, rien touché" '! PATH=$B:$PATH btr zbt_pose "$X/neuf" "$ZI" "$X/garde" > /dev/null && [ "$(cat "$ZI")" = "autre chose" ]'
cp "$X/neuf" "$ZI"; r=$(PATH=$B:$PATH btr zbt_remet "$ZI" "$X/garde")
chk "zbt-b1lte : remis au retour, à l empreinte de départ, la garde vidée" '[ "$r" = remis ] && [ "$(sha256sum < "$ZI")" = "$ha" ] && [ ! -e "$X/garde" ] && [ "$(PATH=$B:$PATH btr zbt_remet "$ZI" "$X/garde")" = rien ]'
PATH=$B:$PATH btr zbt_pose "$X/neuf" "$ZI" "$X/garde" > /dev/null; echo x >> "$X/garde/zbt-b1lte"
chk "zbt-b1lte : ancien gardé altéré : rien n est remis" '! PATH=$B:$PATH btr zbt_remet "$ZI" "$X/garde" > /dev/null && cmp -s "$ZI" "$X/neuf"'
# Depuis la 0.5.2 (052-bluetooth, 644b845), zbt-b1lte n'écrit plus rien dans le
# matériel (USI_OPTION compris : c'est le noyau, patch-exynos-usi-option.py) ;
# la copie servie est celle du dépôt, telle quelle (2026-12-12, integration-052).
chk "copie servie : le zbt-b1lte du dépôt tel quel (sans écriture de USI_OPTION), bt.sh lève la garde avec accord" 'cmp -s "$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte" "$T/vue/seance-materiel/zbt-b1lte" && ! grep -q "champ \$USI_OPTION" "$T/vue/seance-materiel/zbt-b1lte" &&grep -q "accord \"lever la garde du Bluetooth" "$SRC/scripts/seance-materiel-05/bt.sh" && grep -q "zbt_remet \"\$ZBT\" \"\$ZBT_GARDE\"" "$SRC/scripts/seance-materiel-05/bt.sh"'
chk "bt.sh essai et retour s en servent" 'grep -q "DEJA=\$(poses \"\$EXTRA\"" "$SRC/scripts/seance-materiel-05/bt.sh" && [ "$(grep -c "hcd_reste /usr/lib/firmware/brcm" "$SRC/scripts/seance-materiel-05/bt.sh")" = 2 ] && ! grep -q "existe deja" "$SRC/scripts/seance-materiel-05/bt.sh"'

# un refus de l'écriture qui est le but de l'étape : pas faite, jamais conforme
# shellcheck disable=SC2086
{ rejoue; racine 90 "$U" $N; bat 70 0; echo oui > "$ZS_TTY"; touch "$T/refus-camera-essai"; tourne; }
chk "refus dans le script (REFUS, VERDICT PAS FAITE) : étape pas faite, pas conforme, la séance continue" '[ "$(st camera-essai)" = saute ] && grep -q "camera-essai : PAS FAITE (pas de « oui »)" "$ZS_D/compte-rendu.txt" && fait | grep -q "bt essai"'
( TTY=$T/tty2; printf 'oji\noui\n' > "$TTY"; dit() { echo "$*"; }; eval "$(sed -n '/^saisie()/p;/^oui() {/,/^}/p' "$SRC/scripts/seance-auto/zseance")"
  rm -f "$T/ns"; saisie() { local n; n=$(cat "$T/ns" 2>/dev/null || echo 1); echo $((n + 1)) > "$T/ns"; sed -n "${n}p" "$TTY"; }; oui "essai" ) > "$T/oui.txt" 2>&1
chk "zseance : « oji » puis « oui » : question reposée une fois, accord pris" '[ $? = 0 ] && grep -q "ni oui ni non, je repose la question" "$T/oui.txt"'

# micro.sh parole : le jugement, le vrai
sed -n '/^# >>> micro-parole$/,/^# <<< micro-parole$/p' "$SRC/scripts/seance-materiel-05/micro.sh" > "$T/parole.sh"
jp() { (. "$T/parole.sh"; juge_parole "$1" "$2"); }
SIL=$'dmic1 (IN3L) : crete -46.6 dBFS, efficace -65.0 dBFS, sature 0.00 %\ndmic2 (IN4L) : crete -43.5 dBFS, efficace -64.7 dBFS, sature 0.00 %'
PAR=$'dmic1 (IN3L) : crete -12.0 dBFS, efficace -38.2 dBFS, sature 0.00 %\ndmic2 (IN4L) : crete -10.1 dBFS, efficace -36.0 dBFS, sature 0.00 %'
chk "parole : les deux micros 26 dB au-dessus du silence : conforme, écart dit" 'jp "$SIL" "$PAR" > "$T/jp.txt" && grep -q "dmic1 : silence -65.0 dBFS, parole -38.2 dBFS, ecart +26.8 dB" "$T/jp.txt" && grep -q "dmic2 .* ecart +28.7 dB" "$T/jp.txt"'
chk "parole : un micro qui ne suit pas la voix (+2 dB) : écart" '! jp "$SIL" "${PAR/efficace -36.0/efficace -62.7}" > "$T/jp.txt" && grep -q "dmic2 .* ecart 2.0 dB (6 dB attendus" "$T/jp.txt" && grep -q "dmic1 .* la voix est captee" "$T/jp.txt"'
chk "parole : même niveau en parlant (micro sourd) : écart" '! jp "$SIL" "$SIL" > /dev/null'
chk "parole : un niveau absent : écart" '! jp "$SIL" "dmic1 (IN3L) : crete -12.0 dBFS, efficace -38.2 dBFS, sature 0.00 %" > /dev/null'
chk "parole : rien n est gardé (mesure sans fichier, pas d envoi dans zseance)" 'grep -q "\"\$CAPTURE\" mesure" "$SRC/scripts/seance-materiel-05/micro.sh" && ! sed -n "/ETAPE\" = parole/,/ETAPE\" = capture/p" "$SRC/scripts/seance-materiel-05/micro.sh" | grep -q "reel \|\.wav\" \|chown" && ! grep -A1 "^	micro-parole)" "$SRC/scripts/seance-auto/zseance" | grep -q envoi_wav'

# séance 3 : la liste, et « demarrer » après la séance 2
( eval "$(sed -n "/^ETAPES3='/,/'\$/p" "$SRC/scripts/seance-auto/zseance")"; cut -d'|' -f1,2 <<<"$ETAPES3" | tr '\n' ' ' ) > "$T/e3.txt"
chk "seance 3 : camera, capture Bluetooth (essai, lecture, retour), modem avec binder en phase E ; micros en phase F" '[ "$(cat "$T/e3.txt")" = "camera-essai-ter|E bt-capture|E bt-capture-lire|E bt-retour-fin|E modem-binder|E camera-essai-quater|E modem-binder-bis|E modem-binder-ter|E modem-binder-quater|E modem-rild-ancien|E modem-service|E modem-rild-neuf|E modem-binder-ae|E bt-capture-bis|E bt-capture-lire-bis|E bt-retour-fin-bis|E micro-parole|F " ]'
chk "maj : .maj-refus absent, aucun message parasite" '! grep -q "read -r i l < \"\$D/.maj-refus\" 2>/dev/null" "$SRC/scripts/seance-auto/zseance"'

echo "== H : relecture de fin de phase L"
chk "dvfs conforme : pas refaite" '[ "$(cat "$T/apres-L/seance-auto/etat/dvfs-bis")" = saute ]'
chk "valeurs complètes : pas de relecture" '[ "$(cat "$T/apres-L/seance-auto/etat/relecture")" = saute ]'
echo s > "$ZS_TTY"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/inconnu"; tourne
chk "camera-avant en arrêt puis sautée : relue d'un coup en fin de phase L" '[ "$(st relecture)" = conforme ] && [[ $(fait | grep -v REBOOT | tr "\n" ",") == *"capteurs avant,camera avant,bt horloge,swconf sim,micro capture-sim,micro capture," ]]'
chk "valeurs refaites et renvoyées, complètes" '[ "$(st camera-avant)" = conforme ] && be "$T/recu/valeurs.txt" > /dev/null'
# comme sur le téléphone le 2026-12-07 : l'ancien bt-lire sauté, dvfs en arrêt
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; mkdir -p "$ZS_D/etat"
for x in ecran capteurs-avant micro-lire modem-lire valeurs; do echo conforme > "$ZS_D/etat/$x"; done
for x in camera-avant bt-lire dvfs modem-sim; do echo arret > "$ZS_D/etat/$x"; done; echo saute > "$ZS_D/etat/rp6"
echo "R3 : apres sim et un redemarrage, reel 0xaa" > "$HOME/modem-lire.txt"; touch "$T/refus"
printf 'CAM_I2C_HZ=INCONNU\nLECTURES=bt-lire\nFIN\n' > "$ZS_D/valeurs.txt"
tourne
chk "séance en cours reprise par la nouvelle copie : rien de fini refait, relecture, micros, DVFS, modem simulé puis réel (0xaa, 0xae)" '[ "$(st relecture)" = conforme ] && ! fait | grep -qx "ecran\|modem lire" && [ "$(fait | grep -v REBOOT | tail -10 | tr "\n" ",")" = "capteurs avant,camera avant,bt horloge,swconf sim,micro capture-sim,micro capture,dvfs,modem sim,modem reel 0xaa,modem reel 0xae," ] && [ "$(st dvfs-bis)$(st modem-sim-bis)" = conformeconforme ] && grep -qx "dvfs \[online 0\]" "$J" && [ "$(fait | head -1)" = "bt horloge" ]'
: > "$T/sortie"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/inconnu" "$T/echec-bt-horloge"; tourne
chk "chaque ARRET ne montre que le sien" '[ "$(grep -c "^ARRET horloge de I2C" "$T/sortie")" = 1 ] && [ "$(grep -c "^ARRET faux" "$T/sortie")" = 1 ]'
echo "== I : bt.sh horloge, le vrai (faux devmem)"
# shellcheck disable=SC2016
faux devmem '[ $# = 2 ] || { echo ECRITURE >> "$J"; exit 1; }; echo "$1" >> "$J"; v=$(sed -n "s/^$1=//p" "$SUITE.regs"); printf "0x%08X\n" "${v:-0}"'
faux zbt-b1lte :
horl() { printf '%s\n' "$@" > "$SUITE.regs"; : > "$J"; bash "$SRC/scripts/seance-materiel-05/bt.sh" horloge "$T/vue/capteurs/lectures-h2a.sh" > "$T/h" 2>&1; for _ in 1 2 3 4 5; do grep -q '^FIN' "$T/h" && break; sleep 0.1; done; }
ouv="0x1080209c=0x200000 0x10802098=0x200000 0x10802094=0x200000"
# shellcheck disable=SC2086
{ horl $ouv 0x10801814=1
chk "OSCCLK / 2" 'grep -qx BT_UART_HZ=13000000 "$T/h" && grep -q "resultat : CONFORME" "$T/h"'
horl $ouv 0x1a2401a0=0xA1900D10 0x1a2410dc=1 0x1a240100=0xA0520100 0x1a2418cc=1 0x1a2418d4=1 0x1a2418b0=1 0x108001c0=0x10
chk "comme le téléphone : PERIC1_IP par APLL_SHARED0" 'grep -qx BT_UART_HZ=266500000 "$T/h" && grep -q "resultat : CONFORME" "$T/h"'
chk "lectures seules, CMU seulement (ni l'UART, ni SYSREG)" '! grep -qv "^0x1a24\|^0x1080[0-3]" "$J"'
horl $ouv 0x1a2410dc=1 0x108001c0=0x10
chk "PLL arrêtée : INCONNU, ARRET" 'grep -qx BT_UART_HZ=INCONNU "$T/h" && grep -q "resultat : ARRET" "$T/h"'
horl 0x1080209c=0x100000; }
chk "porte fermée : ARRET" 'grep -q "^ARRET porte de UART_BT" "$T/h"'
echo oui > "$ZS_TTY"

echo "== J : micro-capture.py et swconf.sh, les vrais"
sw() { printf '%s\n' "$@" > "$SUITE.regs"; : > "$J"; bash "$SRC/scripts/seance-materiel-05/swconf.sh" "${SWM:-sim}" "$T/vue/capteurs/lectures-h2a.sh" > "$T/h" 2>&1; for _ in 1 2 3 4 5; do grep -q '^FIN' "$T/h" && break; sleep 0.1; done; }
sw 0x10802094=0x200000
chk "SW_CONF : 4 et 2 simulés, lectures seules" 'grep -q "ecrirait 0x10821038.* -> 0x4 (i2c)" "$T/h" && grep -q "ecrirait 0x10821048.* -> 0x2 (spi)" "$T/h" && grep -q "resultat : CONFORME" "$T/h" && [ "$(tr "\n" " " < "$J")" = "0x10802094 0x10821038 0x10821048 " ]'
sw 0x10802094=0x100000
chk "SW_CONF : porte fermée, rien lu" '[ "$(cat "$J")" = 0x10802094 ] && grep -q "resultat : ARRET" "$T/h"'
sw 0x10802094=0x200000 0x10821048=1
chk "SW_CONF : valeur inattendue, ARRET" 'grep -q "^ARRET usi16" "$T/h"'
# shellcheck disable=SC2016
faux devmem '[ $# = 2 ] && { echo "$1" >> "$J"; v=$(sed -n "s/^$1=//p" "$SUITE.regs" | tail -n 1); printf "0x%08X\n" "${v:-0}"; exit; }; echo "W $1 $3" >> "$J"; echo "$1=$3" >> "$SUITE.regs"'
ecr() { SWM=$1; shift; sw "$@"; unset SWM; }
ouv="0x10802094=0x200000 0x108020ec=0x200000 0x108020e8=0x200000 0x1080210c=0x200000 0x10802108=0x200000 0x109200c4=1 0x109700c4=1"
SWS=$T/sw-sys; export SWCONF_SYS=$SWS; rm -f "$HOME/swconf-depart.txt"
SWCONF_OUI=oui ecr ecrire $ouv
chk "SW_CONF écrire, hors BOOT d essai : rien écrit" 'grep -q "^ARRET ce BOOT" "$T/h" && ! grep -q "^W" "$J"'
for x in exynos5-hsi2c/10920000.i2c s3c64xx-spi/10970000.spi; do mkdir -p "$SWS/bus/platform/drivers/$x" "$SWS/bus/platform/devices/${x#*/}"; done
SWCONF_OUI=non ecr ecrire $ouv
chk "SW_CONF écrire, sans « oui » : liste affichée, rien écrit" 'grep -q "0x10821038 <- 0x4" "$T/h" && grep -q "^ARRET accord non donne" "$T/h" && ! grep -q "^W" "$J"'
SWCONF_OUI=oui ecr ecrire $ouv; cp "$SUITE.regs" "$T/regs.pose"
chk "SW_CONF écrire, « oui » : quatre écritures dans l ordre de Samsung, relues ; I2C relié, SPI17 laissé lié (voie D)" '[ "$(grep "^W" "$J" | tr "\n" ",")" = "W 0x10821038 0x4,W 0x109200c4 0x0,W 0x10821048 0x2,W 0x109700c4 0x0," ] && grep -q "resultat : CONFORME" "$T/h" && [ "$(cat "$SWS/bus/platform/drivers/exynos5-hsi2c/bind")" = 10920000.i2c ] && [ ! -e "$SWS/bus/platform/drivers/s3c64xx-spi/unbind" ] && grep -q "10970000.spi : laisse lie" "$T/h" && [ "$(tr "\n" "," < "$HOME/swconf-depart.txt")" = "0x10821038=0x00000000,0x109200c4=0x00000001,0x10821048=0x00000000,0x109700c4=0x00000001," ]'
SWCONF_OUI=non ecr ecrire $(cat "$T/regs.pose")
chk "SW_CONF déjà posé : rien demandé, rien écrit" 'grep -q "deja pose" "$T/h" && grep -q "resultat : CONFORME" "$T/h" && ! grep -q "^W\|ACCORD" "$J" "$T/h"'
SWCONF_OUI=oui ecr retour $(cat "$T/regs.pose")
chk "SW_CONF retour : USI_CON puis SW_CONF, aux valeurs du départ" '[ "$(grep "^W" "$J" | tr "\n" ",")" = "W 0x109700c4 0x00000001,W 0x10821048 0x00000000,W 0x109200c4 0x00000001,W 0x10821038 0x00000000," ] && grep -q "resultat : CONFORME" "$T/h"'
SWCONF_OUI=oui ecr ecrire ${ouv/0x108020ec=0x200000/0x108020ec=0x100000}
chk "SW_CONF écrire, horloge fermée : rien écrit" 'grep -q "^ARRET usi10 : horloge fermee" "$T/h" && ! grep -q "^W" "$J"'
SWCONF_OUI=oui ecr ecrire $ouv 0x10821048=1
chk "SW_CONF écrire, valeur inattendue : rien écrit" 'grep -q "^ARRET usi16" "$T/h" && ! grep -q "^W" "$J"'
unset SWCONF_SYS
# bt.sh diag, le vrai : lectures seules, ni URXH ni UERSTAT
# shellcheck disable=SC2016
faux devmem '[ $# = 2 ] || { echo ECRITURE >> "$J"; exit 1; }; echo "$1" >> "$J"; v=$(sed -n "s/^$1=//p" "$SUITE.regs"); printf "0x%08X\n" "${v:-0}"'
faux zbt-b1lte 'echo "mode : on"'
btd() { printf '%s\n' "$@" > "$SUITE.regs"; : > "$J"; BT_ATTENTE=0 bash "$SRC/scripts/seance-materiel-05/bt.sh" diag "$T/vue/capteurs/lectures-h2a.sh" > "$T/h" 2>&1; for _ in 1 2 3 4 5; do grep -q '^FIN' "$T/h" && break; sleep 0.1; done; }
echo BT_UART_HZ=200000000 > "$HOME/bt-horloge.txt"
btd 0x1080209c=0x200000 0x10802098=0x200000 0x10802094=0x200000 0x158500a0=0x02222222 0x158500a4=0x6 0x15c30100=1 0x15c30104=1 0x108400c8=0 0x1084000c=0x10 0x1084001c=0 0x10840018=0x30000 0x10840028=107 0x1084002c=8
chk "bt diag : état lu et dit (CTS, file d'envoi, vitesse, USI_OPTION)" 'grep -q "CTS vu par l.UART.*=0$" "$T/h" && grep -q "file d.envoi 3 octet" "$T/h" && grep -q "115207 bauds" "$T/h" && grep -q "CLKREQ_ON=0 CLKSTOP_ON=0" "$T/h" && grep -q "resultat : CONFORME" "$T/h"'
chk "bt diag : aucune écriture, ni URXH ni UERSTAT" '! grep -q "ECRITURE\|0x10840024\|0x10840014" "$J" && grep -q 0x10840018 "$J"'
btd 0x1080209c=0x100000 0x10802098=0x200000 0x10802094=0x200000
chk "bt diag : porte fermée, UART pas lu" 'grep -q "^ARRET porte de UART_BT" "$T/h" && ! grep -q "0x1084" "$J"'
/usr/bin/python3 -I "$SRC/scripts/test-micro-capture.py" "$SRC/scripts/seance-materiel-05/micro-capture.py" "$T/mc" > "$T/mc.txt" 2>&1
cat "$T/mc.txt"; NOK=$((NOK + $(grep -c '^OK ' "$T/mc.txt"))); NKO=$((NKO + $(grep -c '^KO ' "$T/mc.txt")))
chk "micro-capture : essai mené au bout" 'grep -qx FIN "$T/mc.txt"'

echo "== K : sudoers, les autres cas"
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/echec-dvfs"; tourne
chk "gardé à un arrêt sans réponse" '[ -e "$SD" ]'
bash "$HOME/z" fin < /dev/null >> "$T/sortie" 2>&1
chk "retiré par « bash ~/z fin »" '[ -e "$ZS_D/fini" ] && [ ! -e "$SD" ]'
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$SUITE.visudo-ko" "$T/echec-dvfs"; tourne
chk "visudo refuse : rien de posé, dit, la séance continue" '[ ! -e "$SD" ] && grep -q "ATTENTION : sudo sans mot de passe refuse" "$ZS_D/compte-rendu.txt" && fait | grep -q dvfs'

echo "== G : arrêts"
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/echec-dvfs" "$R/etc/ztos/dvfs.on"; tourne
chk "arrêt d'une étape : séance arrêtée, état sûr" '[ "$(st dvfs)" = arret ] && [ ! -e "$R/etc/ztos/dvfs.on" ] && ! fait | grep -q "micro probe"'
echo f > "$ZS_TTY"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/echec-micro-lire"; tourne
chk "f : fin propre" '[ -e "$ZS_D/fini" ] && grep -q demarrer "$HOME/z" && [ "$(fait | tail -1)" = "micro lire" ]'
echo s > "$ZS_TTY"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/echec-micro-lire"; cp "$DEST"/essai.* "$T/" ; tourne
chk "s : on continue, les étapes dépendantes sautées" '[ "$(st micro-probe)" = saute ] && [ "$(st modem-sim)" = conforme ]'
echo r > "$ZS_TTY"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/echec-micro-lire"; tourne
chk "r : refaite, conforme" '[ "$(st micro-lire)" = conforme ] && [ "$(fait | grep -cx "micro lire")" = 2 ]'
echo non > "$ZS_TTY"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/meurt-bt-horloge"; tourne
chk "redémarrage imprévu : jamais relancée seule, notée interrompue" '[ "$(st bt-horloge)" = interrompu ] && [ "$(fait | grep -cx "bt horloge")" = 1 ] && grep -q "redemarre tout seul pendant bt-horloge" "$ZS_D/compte-rendu.txt"'
echo oui > "$ZS_TTY"; neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/refus"; tourne
chk "inscription refusée : 0xae après un redémarrage" 'fait | tr "\n" "," | grep -q "modem reel 0xaa,REBOOT ,modem reel 0xae,REBOOT "'
neuf; racine 73 "x zboot.chg=reel"; bat 30 0; tourne
chk "batterie à 30 % : réordonne et le dit" 'grep -q "capteurs-avant attend, je fais d.abord modem-lire" "$ZS_D/compte-rendu.txt" && av "modem lire" "capteurs avant"'
chk "batterie basse : BRANCHE demandé" 'grep -qx "cable 1" "$J"'
neuf; racine 73 "x zboot.chg=reel"; bat 95 1; tourne
chk "batterie à 95 % : rp6, puis DEBRANCHE jusqu'à 80 %" '[ "$(st rp6)" = conforme ] && [ "$(st capteurs-avant)" = conforme ]'
neuf; racine 99 "x"; bat 60 0; tourne
chk "autre BOOT : refusé" '[ $RC = 1 ] && [ -z "$(fait)" ]'
neuf; racine 73 "x"; bat 60 0; ZS_UR=7.3.7-ztos0.5.1-beyond1lte tourne
chk "autre noyau : refusé" '[ $RC = 1 ] && [ -z "$(fait)" ]'
neuf; mkdir -p "$HOME/afc-essai/orig"; racine 73 "x"; bat 60 0; tourne
chk "ancienne pose de la charge rapide : refusé" '[ $RC = 1 ] && [ -z "$(fait)" ]'
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; echo x >> "$DEST/essai.tar"; tourne
chk "essai altéré : refusé, pas d'Odin" '[ ! -e "$ZS_D/essai" ] && [ ! -e "$SUITE.reboot" ]'
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; openssl genpkey -algorithm ed25519 -out "$T/autre.pem"
(cd "$DEST" && sha256sum essai.tar > essai.sum); openssl pkeyutl -sign -inkey "$T/autre.pem" -rawin -in "$DEST/essai.sum" -out "$DEST/essai.sum.sig"; tourne
chk "essai signé par une autre clé : refusé" '[ ! -e "$ZS_D/essai" ] && [ ! -e "$SUITE.reboot" ]'
kill $SRV 2>/dev/null; wait $SRV 2>/dev/null; SRV=
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; touch "$T/echec-bt-horloge"; echo f > "$ZS_TTY"; tourne
chk "PC injoignable : compte rendu gardé, séance menée" '[ -e "$ZS_D/fini" ] && grep -q "garde sur le telephone" "$T/sortie" && grep -qx FIN "$ZS_D/compte-rendu.txt"'


echo "== O : mise à jour automatique, signée"
# publie CONTENU... : une copie servie faite des fichiers installés (les faux scripts), zseance marqué, signée par la clé du PC
publie() {	# publie MARQUE [REPRISES]
	local u=$T/pub; rm -rf "$u"; mkdir -p "$u"
	(cd "$ZS_D" && tar -tf "$DEST/seance.tar" | grep -v '/$' | sed 's|^\./||' | grep -v '^SHA256SUMS$' | while read -r f; do [ -e "$f" ] || continue; mkdir -p "$u/$(dirname "$f")"; cp "$f" "$u/$f"; done)
	echo "# $1" >> "$u/zseance"; [ -z "${2:-}" ] || printf '%s\n' $2 > "$u/reprises"
	(cd "$u" && find . -type f ! -path ./SHA256SUMS -printf '%P\0' | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
	tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -cf "$DEST/seance.tar" -C "$u" .
	(cd "$DEST" && sha256sum seance.tar > seance.sum)
	openssl pkeyutl -sign -inkey "$CLE/cle.pem" -rawin -in "$DEST/seance.sum" -out "$DEST/seance.sum.sig"
}
/usr/bin/python3 -I "$SA/recoit.py" "$DEST" "$T/recu2" $P > "$T/srv2.log" 2>&1 & SRV=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -fsS "http://127.0.0.1:$P/seance.conf" > /dev/null 2>&1 && break; sleep 0.3; done
neuf; racine 73 "x zboot.chg=reel"; bat 60 0; echo oui > "$ZS_TTY"; tourne
chk "avant : phase L menée, copie servie égale à l installée : aucune mise à jour" '{ [ "$(st valeurs)$(st dvfs)$(st micro-lire)" = conformeconformeconforme ] && ! grep -q "zseance mis a jour\|mise a jour refusee" "$ZS_D/compte-rendu.txt"; }'
n1=$(fait | grep -c .); h0=$(sha256sum < "$ZS_D/zseance")
publie maj-1 "dvfs micro-lire pas-une-etape"; : > "$J"; tourne
chk "mise à jour prise au moment calme, dite en une ligne, zseance relancé" '[ "$(grep -c "zseance mis a jour : .* ; etat garde ; a refaire : dvfs micro-lire" "$ZS_D/compte-rendu.txt")" = 1 ] && [ "$(tail -n 1 "$ZS_D/zseance")" = "# maj-1" ] && cmp -s "$DEST/seance.sum" "$ZS_D/seance.sum"'
chk "reprises : dvfs et micro-lire refaites, elles seules ; état gardé" '[ "$(fait | grep -v REBOOT | sort | tr "\n" ",")" = "dvfs,micro lire," ] && [ "$(st dvfs)$(st micro-lire)$(st ecran)$(st valeurs)" = conformeconformeconformeconforme ] && [ ! -e "$ZS_D/reprises" ] && [ -s "$ZS_D/ip" ]'
h1=$(sha256sum < "$ZS_D/zseance"); publie maj-2 "ecran"; printf 'x' >> "$DEST/seance.sum.sig"; : > "$J"; tourne
chk "signature fausse : rien n est pris, dit clairement, rien refait" '[ "$(sha256sum < "$ZS_D/zseance")" = "$h1" ] && [ "$(grep -c "ATTENTION : mise a jour refusee" "$ZS_D/compte-rendu.txt")" = 1 ] && ! fait | grep -q ecran && [ "$(st ecran)" = conforme ] && [ ! -e "$ZS_D/reprises" ]'
publie maj-3 "ecran"; echo intrus >> "$DEST/seance.tar"; : > "$J"; rm -f "$ZS_D/.maj-refus"; tourne
chk "archive changée après la signature : refusée" '[ "$(sha256sum < "$ZS_D/zseance")" = "$h1" ] && ! fait | grep -q ecran'
: > "$J"; echo "$ZS_UV" > /dev/null; touch "$ZS_D/etat/.en-cours.essai"; publie maj-4; echo "ecran boot-x" > "$ZS_D/etat/.en-cours"; rm -f "$ZS_D/.maj-refus"
( D=$ZS_D; ET=$ZS_D/etat; PORT=$P; QUESTION=; SUDO_PID=; dit() { echo "$*"; }; essai_a_jour() { :; }; eval "$(sed -n '/^maj() {/,/^}/p' "$SRC/scripts/seance-auto/zseance")"; maj; echo PAS-RELANCE ) > "$T/maj.txt" 2>&1
chk "pendant une étape (.en-cours) : jamais de mise à jour" 'grep -qx PAS-RELANCE "$T/maj.txt" && [ "$(sha256sum < "$ZS_D/zseance")" = "$h1" ]'
rm -f "$ZS_D/etat/.en-cours" "$ZS_D/etat/.en-cours.essai"
kill $SRV 2>/dev/null

echo "== P : séance 4 sur un téléphone réinstallé (aucun état d'avant, SEANCE=4)"
chk "SEANCE hors de 1 à 7 refusé" '! SEANCE=9 DEST=$T/servi9 bash "$SA/prepare.sh" l "$T/out/b1lte-root-05.modules" > /dev/null 2>&1'
SEANCE=4 DEST=$T/servi4 bash "$SA/prepare.sh" l "$T/out/b1lte-root-05.modules" > "$T/l4.txt" 2>&1
chk "prepare l SEANCE=4 : SEANCE=4 dans seance.conf, micro-releve.sh et revision.sh tels quels, partie revision" 'grep -qx SEANCE=4 "$T/servi4/seance.conf" && mkdir "$T/vue4" && tar -xf "$T/servi4/seance.tar" -C "$T/vue4" && cmp -s "$SRC/scripts/seance-materiel-05/micro-releve.sh" "$T/vue4/seance-materiel/micro-releve.sh" && cmp -s "$SRC/kernel/beyond1lte/modem/revision.sh" "$T/vue4/revision/revision.sh" && grep -q "^PARTIES_L=.* revision" "$T/servi4/seance.conf"'
rm -rf "${HOME:?}" "${R:?}"; mkdir -p "$ZS_D"; : > "$J"; rm -f "$SUITE".*
tar -xf "$T/servi4/seance.tar" -C "$ZS_D"; cp "$T/servi4/seance.sum" "$ZS_D/"; faussaire
racine 73 "x zboot.chg=reel"; bat 60 0; touch "$R/etc/ztos/micro.on"
# comme après la ligne de copie : l'adresse, et ~/z tel que la ligne le pose ; x13alx tape « bash ~/z »
echo 127.0.0.1 > "$ZS_D/ip"; eval "$(grep -o "printf '#!/bin/bash[^>]*> z" <<<"$L" | sed 's/> z$/> "$HOME\/z"/')"
timeout 60 bash "$HOME/z" < /dev/null > "$T/p4.txt" 2>&1; RC=$?
chk "téléphone neuf : séance 4, relevé du micro puis révision du modem, finie, micro.on gardé, sudoers retiré, PC injoignable sans blocage" '[ $RC = 0 ] && [ ! -e "$ZS_D/numero" ] && [ "$(fait | tr "\n" ",")" = "micro-releve,revision," ] && [ "$(st micro-releve)$(st modem-revision)" = conformeconforme ] && [ -e "$ZS_D/fini" ] && [ -e "$R/etc/ztos/micro.on" ] && [ ! -e "$R/etc/sudoers.d/zseance" ] && [ ! -e "$SUITE.reboot" ] || { fait; cat "$T/p4.txt"; false; }'

echo "== S7 : séance 7, la carte SIM sur la 0.5.1 (2026-12-11)"
SEANCE=7 DEST=$T/servi7 bash "$SA/prepare.sh" l "$T/out/b1lte-root-05.modules" > "$T/l7.txt" 2>&1
chk "prepare l SEANCE=7 : SEANCE=7, partie modem servie avec carte.sh" 'grep -qx SEANCE=7 "$T/servi7/seance.conf" && grep -q "^PARTIES_L=.* modem" "$T/servi7/seance.conf" && tar -tf "$T/servi7/seance.tar" | grep -qx "./modem-essai/carte.sh"'
# s7 [sans-ril] : téléphone neuf, ~/z (demarrer), puis « reprendre » après chaque redémarrage (Pret ? : o)
s7() {
	local i a=
	rm -rf "${HOME:?}" "${R:?}"; mkdir -p "$ZS_D"; : > "$J"; rm -f "$SUITE".* "$T/sans-ril"; : > "$T/s7.txt"
	[ -z "${1:-}" ] || : > "$T/sans-ril"
	tar -xf "$T/servi7/seance.tar" -C "$ZS_D"; cp "$T/servi7/seance.sum" "$ZS_D/"; faussaire
	racine 73 "x zboot.chg=reel"; bat 60 0; touch "$R/etc/ztos/micro.on"; echo o > "$ZS_TTY"
	echo 127.0.0.1 > "$ZS_D/ip"; eval "$(grep -o "printf '#!/bin/bash[^>]*> z" <<<"$L" | sed 's/> z$/> "$HOME\/z"/')"
	for ((i = 0; i < 6; i++)); do
		rm -f "$SUITE.reboot"
		# shellcheck disable=SC2086
		timeout 60 bash "$HOME/z" $a < /dev/null >> "$T/s7.txt" 2>&1; RC=$?
		a=reprendre; [ -e "$SUITE.reboot" ] || break
	done
}
s7
chk "séance 7 : modem lire, sim, UN redémarrage, Pret ? o, reel 0xaa neuf lecture, carte ; finie, toutes conformes" '[ $RC = 0 ] && [ "$(fait | sed "s/^REBOOT .*/REBOOT/" | tr "\n" ",")" = "modem lire,modem sim,REBOOT,modem reel 0xaa neuf lecture,carte," ] && [ "$(st modem-lire)$(st modem-sim)$(st modem-carte-reel)$(st modem-carte)" = conformeconformeconformeconforme ] && [ -e "$ZS_D/fini" ] && grep -q "x13alx : pret (modem-carte-reel)" "$ZS_D/compte-rendu.txt" && [ "$(grep -c "Pret a lancer" "$T/s7.txt")" = 1 ] || { fait; tail -n 20 "$T/s7.txt"; false; }'
chk "séance 7 : le verdict de la carte au compte rendu" 'grep -q "carte : raws" "$ZS_D/compte-rendu.txt"'
s7 sans-ril
chk "séance 7, rild-lite absent : carte « PAS FAITE », notée pas faite, jamais conforme" '[ "$(st modem-carte)" = saute ] && grep -q "modem-carte : rild-lite ne tournait pas, rien lu" "$ZS_D/compte-rendu.txt" && ! grep -q "modem-carte : CONFORME" "$ZS_D/compte-rendu.txt" || { fait; tail -n 20 "$T/s7.txt"; false; }'
timeout 30 bash "$HOME/z" < /dev/null > "$T/s7b.txt" 2>&1
chk "après la séance 7 : pas d autre séance prévue, rien relancé" 'grep -q "pas d.autre seance prevue" "$T/s7b.txt" || { cat "$T/s7b.txt"; false; }'


echo "== Q : codec.on de l'image 0.5.2 (2026-12-11), et la 0.5.1 comme avant"
# q VERSION DEPART(0|1 : codec.on au début) POSE(0|1 : la séance en pose un ensuite) :
# codec_noter (à « demarrer »), puis le retour de LDO18M (pmic_retour) et etat_sur ;
# écrit GARDE ou RETIRE (codec.on à la fin) dans $T/q.txt
q() {
	local r=$T/q; rm -rf "${r:?}"; mkdir -p "$r/racine/etc/ztos" "$r/racine/usr/lib" "$r/d/etat" "$r/home"
	echo "VERSION_ID=\"$1\"" > "$r/racine/usr/lib/os-release"
	[ "$2" = 0 ] || : > "$r/racine/etc/ztos/codec.on"
	echo "zacpm[read]: LDO18M (0x57, vdd_codec_1p2 1200 mV) : lu 0x28 (vsel 40, bits 7:6 = 0)" > "$r/home/micro-lire.txt"
	echo 0xe8 > "$SUITE.ldo"
	# FORMEB (4e argument, 1) : /etc en couche (2026-12-12) ; dvfs.on et micro.on
	# dans l'image (absents de MODIFIE), bt.on posé par la séance (donc aussi
	# dans MODIFIE, comme le ferait la couche) ; écrit aussi DVFS, BT, MICRO-MTIME
	if [ "${4:-0}" = 1 ]; then
		mkdir -p "$r/racine/run/ztos/donnees/etc/modifie/ztos"
		: > "$r/racine/etc/ztos/dvfs.on"; : > "$r/racine/etc/ztos/micro.on"; touch -d @1000 "$r/racine/etc/ztos/micro.on"
		: > "$r/racine/etc/ztos/bt.on"; : > "$r/racine/run/ztos/donnees/etc/modifie/ztos/bt.on"
	fi
	( R=$r/racine; Z=$R/etc/ztos; MODIFIE=$R/run/ztos/donnees/etc/modifie; D=$r/d; ET=$D/etat; NUM=7; HOME=$r/home; CR=$r/cr; dit() { echo "$*"; }; oui() { :; }
	  eval "$(sed -n '/^version_image() {/p;/^codec_image() {/p;/^de_image() {/p;/^retire() {/p;/^pose() {/p;/^LU18=/p;/^codec_noter() {/,/^}$/p;/^pmic_lit18() {/,/^}$/p;/^pmic_retour() {/,/^}$/p;/^etat_sur() {/,/^}$/p' "$SA/zseance")"
	  codec_noter; [ "$3" = 0 ] || : > "$Z/codec.on"
	  pmic_retour; [ -e "$Z/codec.on" ] && echo "APRES-PMIC GARDE" || echo "APRES-PMIC RETIRE"
	  if [ "${4:-0}" = 1 ]; then pose micro.on; echo "MICRO-MTIME $(stat -c %Y "$Z/micro.on")"; fi
	  etat_sur; [ -e "$Z/codec.on" ] && echo GARDE || echo RETIRE; echo "note $(cat "$D/codec-image")"
	  if [ "${4:-0}" = 1 ]; then [ -e "$Z/dvfs.on" ] && echo "DVFS GARDE" || echo "DVFS RETIRE"; [ -e "$Z/bt.on" ] && echo "BT GARDE" || echo "BT RETIRE"; fi ) > "$T/q.txt" 2>&1
}
qa() { grep -qx -- "$1" "$T/q.txt"; }
q 0.5.2 1 0
chk "0.5.2, codec.on de l'image : noté, gardé par le retour du PMIC et par etat_sur" 'qa "note 1" && qa "APRES-PMIC GARDE" && qa GARDE && grep -q "0x57 : relu 0x28, rendu" "$T/q.txt" && grep -q "codec.on de l.image (0.5.2) : garde" "$T/q.txt" || { cat "$T/q.txt"; false; }'
q 0.5.1 0 1
chk "0.5.1, codec.on posé par la séance : retiré (comme avant)" 'qa "note 0" && qa RETIRE'
q 0.5.1 1 0
chk "0.5.1, codec.on trouvé au départ : un reste de séance, retiré" 'qa "note 0" && qa RETIRE'
q 0.5.1 0 0
chk "0.5.1 sans codec.on : le retour du PMIC pose puis retire le sien" 'qa "note 0" && qa "APRES-PMIC RETIRE" && grep -q "0x57 : relu 0x28, rendu" "$T/q.txt" || { cat "$T/q.txt"; false; }'
q 0.5.2 0 1
chk "0.5.2 sans codec.on au départ, posé ensuite par la séance : retiré" 'qa "note 0" && qa RETIRE'
q 0.5.2 1 0 1
chk "forme B : codec.on et dvfs.on de l image jamais retirés (aucun masque dans les données), bt.on de la séance retiré" 'qa "note 1" && qa GARDE && qa "DVFS GARDE" && qa "BT RETIRE" || { cat "$T/q.txt"; false; }'
chk "forme B : pose ne touche pas un micro.on déjà là (pas de recopie dans les données)" 'qa "MICRO-MTIME 1000" || { cat "$T/q.txt"; false; }'
chk "zseance : plus aucun touch ni rm direct dans /etc/ztos (pose et retire seulement)" '! grep -nE "sudo (touch|rm -f) \"\\\$Z/" "$SA/zseance" | grep -vE "^[0-9]+:(retire|pose)\(\) \{"'
L18=$(sed -n "s/^LU18='\(.*\)'$/\1/p" "$SA/zseance")
chk "LDO18M lu en mode on (codec.on de l image) comme en mode read, jamais en dry" '[ "$(echo "zacpm[on]: LDO18M (0x57, x) : lu 0xe8 (vsel 40)" | sed -n "$L18")" = 0xe8 ] && [ "$(echo "zacpm[read]: LDO18M (0x57, x) : lu 0x28 (vsel 40)" | sed -n "$L18")" = 0x28 ] && [ -z "$(echo "zacpm[dry]: LDO18M (0x57, x) : lu 0xe8 (vsel 40)" | sed -n "$L18")" ]'
chk "codec-image rangé avec la séance (nouvelle_seance)" 'grep -qF "k2-depart.* \"\$D/codec-image\"" "$SA/zseance"'
echo "== $NOK OK, $NKO KO"
[ $NKO = 0 ]
