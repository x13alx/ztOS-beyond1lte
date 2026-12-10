#!/bin/bash
# test-zclock-b1lte.sh : test à vide de l'horloge depuis la RTC du PMIC
# (voie A de docs/etudes/etude-rtc.md, marche T0 ; décision de x13alx du 2026-12-03),
# sur le PC, sans téléphone, sans root, sans réseau.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -d Ubuntu -e bash scripts/test-zclock-b1lte.sh
# Il faut : bash, dash, sed, grep, coreutils (GNU date, stat, touch).
#
#   A zacpm-b1lte rtc (copie sous dash ; /proc/cmdline, /dev/kmsg, /run et
#     /etc/ztos redirigés ; faux devmem, usleep et date) : modes, coupure,
#     lecture avec et sans RUDR (commande affichée : w0 = 0<<12 | 2<<8 |
#     reg), décodage (dont l'heure d'initialisation du DT, 2019-01-01
#     12:00), RTC perdue, registres invalides, erreurs de l'APM, rtc set
#     (7 registres puis WUDR, valeurs et ordre ; au changement de seconde :
#     annonce, une attente, puis les 8 écritures seules ; réveil en retard,
#     date sans %N, heure figée), refus d'une heure non sûre,
#     verrou ; modes read, rudr et on sans table ACPM : arrêt sans écriture ;
#     fonctions extraites : liste blanche (registres interdits refusés sans
#     aucun accès), écritures réelles selon le mode, calendrier ;
#   B zclock-b1lte (copie sous dash ; faux zacpm-b1lte, date, systemctl) :
#     démarrage (plausibilité : 2019, planchers du dépôt, de l'image et de
#     timesyncd, futur lointain ; RTC perdue ; erreurs ; modes off, dry,
#     read, rudr, on), écriture (écart de 2 s au plus, heure non sûre,
#     arrêt), /run/zclock-b1lte ;
#   C unités et layer.sh : controle_horloge, extrait TEL QUEL de layer.sh,
#     sur une racine posée par le VRAI bloc de layer.sh, puis sur des pièges.
#     Depuis ztOS 0.4.5 (décision de x13alx du 2026-12-04) : clock.on posé par
#     layer.sh et exigé, seul fichier de mode de l'image.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
Z=$SRC/kernel/beyond1lte/zacpm-b1lte.sh
ZC=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zclock-b1lte
U=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system
L=$SRC/devices/samsung-beyond1lte/layer.sh
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
bon() { echo "OK  $1"; ok=$((ok + 1)); }
mauvais() { echo "KO  $1"; ko=$((ko + 1)); }
verifie() {	# verifie DESCRIPTION COMMANDE…
	local d=$1; shift
	if "$@"; then bon "$d"; else mauvais "$d"; fi
}
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then bon "$d (accepté : $r)"; else mauvais "$d (accepté : $r, attendu $a)"; fi
}
ep() { date -u -d "$1 UTC" +%s; }
# regs "AAAA-MM-JJ hh:mm:ss" : SEC..YEAR attendus, calculés par GNU date
regs() {
	local Y M D h m s w hh
	read -r Y M D h m s w <<<"$(date -u -d "$1 UTC" '+%Y %-m %-d %-H %-M %-S %w')"
	hh=$h; [ "$h" -ge 12 ] && hh=$((h | 0x40))
	printf '0x%02x 0x%02x 0x%02x 0x%02x 0x%02x 0x%02x 0x%02x' "$s" "$m" "$hh" $((1 << w)) "$D" "$M" $((Y - 2000))
}

# ===================================================================
echo "== A. zacpm-b1lte rtc"
mkdir -p "$T/bin" "$T/run" "$T/etc/ztos"
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
echo "DEVMEM \$*" >> $T/devmem.log
[ \$# -ge 3 ] && exit 0
echo 0x00000000
EOS
# faux usleep : note l'appel ; avec ZT_LIBERE=N, l'« autre » rend le verrou
# au N-ième usleep de 100 ms ; avec ZT_USLEEP_OUT=1, l'appel va aussi dans la
# sortie (pour situer l'attente parmi les messages)
cat > "$T/bin/usleep" <<EOS
#!/bin/sh
echo "USLEEP \$*" >> $T/usleep.log
[ "\${ZT_USLEEP_OUT:-}" = 1 ] && echo "USLEEP \$*" >&2
if [ -n "\${ZT_LIBERE:-}" ] && [ "\$(grep -c 'USLEEP 100000' $T/usleep.log)" -ge "\$ZT_LIBERE" ]; then
	rmdir $T/run/zacpm-b1lte.lock 2>/dev/null
fi
exit 0
EOS
# faux date : avec ZT_NOW, « -u +%s » rend ZT_NOW ; « -u +%s.%N » (rtc set,
# changement de seconde) rend la ligne suivante de $ZT_NS (posée par ns),
# puis ZT_NOW.000000000 (heure qui n'avance plus)
cat > "$T/bin/date" <<'EOS'
#!/bin/sh
if [ "$*" = "-u +%s" ] && [ -n "${ZT_NOW:-}" ]; then echo "$ZT_NOW"; exit 0; fi
if [ "$*" = "-u +%s.%N" ] && [ -n "${ZT_NOW:-}" ]; then
	if [ -s "$ZT_NS" ]; then head -n 1 "$ZT_NS"; sed -i 1d "$ZT_NS"; else echo "$ZT_NOW.000000000"; fi
	exit 0
fi
exec /usr/bin/date "$@"
EOS
chmod +x "$T"/bin/*
sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#^CLOCK_CONF=/etc/ztos\$#CLOCK_CONF=$T/etc/ztos#" "$Z" > "$T/z.sh"
grep -q "^CLOCK_CONF=$T/etc/ztos\$" "$T/z.sh" || { echo "CLOCK_CONF non redirigé"; exit 1; }
# run CMDLINE ARGS [VAR=valeur…] : sortie dans $T/out, code dans RC
run() {
	local c=$1 a=$2; shift 2
	echo "$c" > "$T/cmdline"; : > "$T/devmem.log"; : > "$T/usleep.log"; : > "$T/kmsg"
	set +e
	env PATH="$T/bin:$PATH" ZT_NS="$T/ns" "$@" timeout 20 dash "$T/z.sh" $a > "$T/out" 2>&1
	RC=$?
	set -e
	rm -f "$T/ns"
}
# ns LIGNE… : les réponses de « date -u +%s.%N » pour le prochain run
ns() { printf '%s\n' "$@" > "$T/ns"; }
# ns_ok EPOCH : la seconde EPOCH commence 600 ms après le début ; réveil à
# +0,3 ms ; WUDR lu à +12 ms
ns_ok() { ns "$(($1 - 1)).400000000" "$(($1 - 1)).400100000" "$1.000300000" "$1.012000000"; }
has() { grep -qF -- "$1" "$T/out"; }
lig() { grep -nF -- "$1" "$T/out" | head -n1 | cut -d: -f1; }
avant() { local a b; a=$(lig "$1"); b=$(lig "$2"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }
sans_hw() { [ ! -s "$T/devmem.log" ]; }
sans_ecriture_hw() { ! grep -qE '^DEVMEM [^ ]+ 32 ' "$T/devmem.log"; }
code() { [ "$RC" = "$1" ]; }

# --- modes
mode() {	# mode ATTENDU CMDLINE [fichiers de /etc/ztos…]
	local e=$1 c=$2 f; shift 2
	rm -f "$T"/etc/ztos/clock.*
	for f; do : > "$T/etc/ztos/$f"; done
	run "$c" "rtc mode"
	rm -f "$T"/etc/ztos/clock.*
	[ "$RC" = 0 ] && [ "$(cat "$T/out")" = "$e" ] && sans_hw
}
verifie "mode : rien -> dry" mode dry "console=tty0"
verifie "mode : zboot.acpm=on (tactile) seul -> dry" mode dry "zboot.acpm=on"
verifie "mode : zboot.clock=read" mode read "zboot.acpm=on zboot.clock=read"
verifie "mode : zboot.clock=rudr" mode rudr "zboot.clock=rudr"
verifie "mode : zboot.clock=on" mode on "zboot.clock=on"
verifie "mode : zboot.clock=off" mode off "zboot.clock=off"
verifie "mode : clock.read" mode read "x" clock.read
verifie "mode : clock.rudr" mode rudr "x" clock.rudr
verifie "mode : clock.on" mode on "x" clock.on
verifie "mode : clock.on et clock.read -> on" mode on "x" clock.on clock.read
verifie "mode : clock.off l'emporte sur zboot.clock=on" mode off "zboot.clock=on" clock.off
verifie "mode : clock.off l'emporte sur clock.on" mode off "x" clock.on clock.off
verifie "mode : zboot.clock=off l'emporte sur clock.on" mode off "zboot.clock=off" clock.on
verifie "mode : zboot.clock=dry (BOOT de secours) l'emporte sur clock.on" mode dry "zboot.clock=dry" clock.on
verifie "mode : zboot.clock=onx n'est pas on" mode dry "zboot.clock=onx"

# --- coupure
run "zboot.clock=off" "rtc"
verifie "off : code 4, rien lu, aucun accès" eval 'code 4 && has "RTC coupee" && ! has ZRTC_ && sans_hw && [ ! -s "$T/usleep.log" ]'
: > "$T/etc/ztos/clock.off"
run "zboot.clock=on" "rtc set"
rm -f "$T/etc/ztos/clock.off"
verifie "clock.off avec zboot.clock=on : rtc set refusé, code 4, aucun accès" eval 'code 4 && ! has ecrirait && sans_hw'

# --- lecture (simulation)
F1="2026-11-10 08:00:00" N1="2026-12-03 15:20:30"
SIMF="0x02 0x00 0x00 0xf0 0x00 $(regs "$F1")"
run "zboot.acpm=on" "rtc" ZACPM_SIM_RTC="$SIMF" ZACPM_SIM_RTC_NOW="$(regs "$N1")"
verifie "rtc (dry) : code 0" code 0
verifie "rtc (dry) : aucun appel à devmem" sans_hw
verifie "rtc (dry) : CTRL, UPDATE, CAPSEL lus et contrôlés" has "RTC : CTRL 0x02, WTSR_SMPL 0x00, UPDATE 0x00, CAPSEL 0xf0"
verifie "rtc (dry) : RUDR affiché, w0 = 0<<12|2<<8|0x02 (séquence 5), w1 = mise à jour 0x01/0x01" \
	has "ecrirait : commande w0=0x00050202 w1=0x00010102 (reg 0x02, valeur 0x01, masque 0x01)"
verifie "rtc (dry) : contrôle de CTRL avant RUDR" avant "CAPSEL 0xf0" "valeur 0x01, masque 0x01"
verifie "rtc (dry) : pause de 2 ms après RUDR" grep -qx "USLEEP 2000" "$T/usleep.log"
verifie "rtc (dry) : heure du compteur (après RUDR)" has "RTC : $N1 UTC"
verifie "rtc (dry) : ZRTC_EPOCH = GNU date" grep -qx "ZRTC_EPOCH=$(ep "$N1")" "$T/out"
verifie "rtc (dry) : ZRTC_RUDR=simule" grep -qx "ZRTC_RUDR=simule" "$T/out"
verifie "rtc (dry) : RUDR retombé" has "UPDATE relu 0x00 (RUDR retombe)"
verifie "rtc (dry) : messages aussi dans le noyau (kmsg)" grep -q "zacpm\[dry\]: RTC : $N1 UTC" "$T/kmsg"
run "" "rtc fige" ZACPM_SIM_RTC="$SIMF" ZACPM_SIM_RTC_NOW="$(regs "$N1")"
verifie "rtc fige : heure figée (sans RUDR), aucune mise à jour affichée" \
	eval 'code 0 && grep -qx "ZRTC_EPOCH=$(ep "$F1")" "$T/out" && grep -qx "ZRTC_RUDR=non" "$T/out" && ! has ecrirait && has FIGEE && sans_hw'
run "" "rtc" ZACPM_SIM_RTC="0x02 0x00 0x00 0xf0 0x00 0x00 0x00 0x4c 0x04 0x01 0x01 0x13"
verifie "décodage : heure d'initialisation du DT (HOUR 0x4c) = 2019-01-01 12:00:00" \
	eval 'code 0 && has "2019-01-01 12:00:00 UTC" && grep -qx "ZRTC_EPOCH=1546344000" "$T/out"'
for t in "2000-01-01 00:00:00" "2024-02-29 23:59:59" "2026-03-29 01:00:00" "2099-12-31 11:59:59" "2027-07-04 12:00:00"; do
	run "" "rtc" ZACPM_SIM_RTC="0x02 0x00 0x00 0xf0 0x00 $(regs "$t")"
	verifie "décodage : $t" eval 'code 0 && grep -qx "ZRTC_EPOCH=$(ep "$t")" "$T/out"'
done
run "" "rtc"
verifie "rtc sans ZACPM_SIM_RTC : l'heure du système, simulée" eval 'code 0 && grep -q "^ZRTC_EPOCH=[0-9]*$" "$T/out" && sans_hw'

# --- RTC perdue
perdue() {	# perdue DESCRIPTION CTRL CAPSEL ARGS
	run "" "$4" ZACPM_SIM_RTC="$2 0x00 0x00 $3 0x00 $(regs "$N1")"
	verifie "$1" eval 'code 3 && has "RTC PERDUE" && ! has ecrirait && ! has ZRTC_ && sans_hw'
}
perdue "RTC perdue : CTRL 0x00 (pas MODEL24)" 0x00 0xf0 rtc
perdue "RTC perdue : CAPSEL 0x00" 0x02 0x00 rtc
perdue "RTC perdue : CAPSEL 0x70" 0x02 0x70 rtc
perdue "RTC perdue : CTRL 0x03 (BCD)" 0x03 0xf0 rtc
perdue "RTC perdue : rtc fige s'arrête aussi" 0x00 0xf0 "rtc fige"
ZT_NOW=$(ep "$N1") perdue "RTC perdue : rtc set n'écrit rien" 0x00 0xf0 "rtc set"
run "" "rtc" ZACPM_SIM_RTC="0x12 0x00 0x00 0xf2 0x00 $(regs "$N1")"
verifie "CTRL 0x12, CAPSEL 0xf2 : bits utiles seuls contrôlés, RTC acceptée" code 0

# --- registres invalides
invalide() {	# invalide DESCRIPTION SEC MIN HOUR WEEK DAY MON YEAR
	local d=$1; shift
	run "" "rtc" ZACPM_SIM_RTC="0x02 0x00 0x00 0xf0 0x00 $*"
	verifie "$d" eval 'code 1 && has "registres d'"'"'heure invalides" && ! has ZRTC_EPOCH'
}
invalide "invalide : 30 février" 0x00 0x00 0x0a 0x01 0x1e 0x02 0x1a
invalide "invalide : mois 13" 0x00 0x00 0x0a 0x01 0x01 0x0d 0x1a
invalide "invalide : mois 0" 0x00 0x00 0x0a 0x01 0x01 0x00 0x1a
invalide "invalide : jour 0" 0x00 0x00 0x0a 0x01 0x00 0x01 0x1a
invalide "invalide : 24 h" 0x00 0x00 0x18 0x01 0x01 0x01 0x1a
invalide "invalide : 60 s" 0x3c 0x00 0x0a 0x01 0x01 0x01 0x1a
invalide "invalide : 29 février 2026" 0x00 0x00 0x0a 0x01 0x1d 0x02 0x1a

# --- erreurs de l'APM
run "" "rtc" ZACPM_SIM_RET=5 ZACPM_SIM_RTC="$SIMF"
verifie "APM rend 5 à RUDR : arrêt, code 1, pas d'heure" eval 'code 1 && has "l'"'"'APM rend 5" && ! has ZRTC_EPOCH'
run "" "rtc" ZACPM_SIM_NOANSWER=1
verifie "APM muet : code 1, pas d'heure" eval 'code 1 && has "pas de reponse" && ! has ZRTC_EPOCH'

# --- rtc set (simulation)
NOW=$(ep "$N1")
ns_ok "$NOW"
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF" ZT_USLEEP_OUT=1
verifie "rtc set (dry) : code 0" code 0
verifie "rtc set (dry) : aucun appel à devmem" sans_hw
read -r s m h w d mo y <<<"$(regs "$N1")"
verifie "rtc set : valeurs de Samsung (15:20:30 jeudi : HOUR 0x4f, WEEK 0x10)" \
	has "SEC..YEAR = 0x1e 0x14 0x4f 0x10 0x03 0x0c 0x1a, puis WUDR"
verifie "rtc set : valeurs = GNU date" has "SEC..YEAR = $s $m $h $w $d $mo $y, puis WUDR"
i=5 prev=
for v in $s $m $h $w $d $mo $y; do
	l="(reg $(printf '0x%02x' $i), valeur $v, masque 0xff)"
	verifie "rtc set : reg $(printf '0x%02x' $i) = $v, masque 0xff, w0 type 2" \
		grep -qE "ecrirait : commande w0=0x00[0-9a-f]{2}020$(printf '%x' $i) w1=0x00ff$(printf '%02x' $((v)))02 \\(reg" "$T/out"
	[ -z "$prev" ] || verifie "rtc set : reg $(printf '0x%02x' $((i - 1))) avant $(printf '0x%02x' $i)" avant "$prev" "$l"
	prev=$l i=$((i + 1))
done
verifie "rtc set : WUDR (0x02/0x02) après YEAR" avant "$prev" "(reg 0x02, valeur 0x02, masque 0x02)"
verifie "rtc set : WUDR w1 = 0x00020202" has "w1=0x00020202 (reg 0x02, valeur 0x02, masque 0x02)"
verifie "rtc set : relue avec RUDR après WUDR" avant "(reg 0x02, valeur 0x02, masque 0x02)" "(reg 0x02, valeur 0x01, masque 0x01)"
verifie "rtc set : relue à l'heure écrite" has "simulation : ecriture relue (ecart 0 s)"
verifie "rtc set : jamais CTRL, WTSR_SMPL, CAPSEL, MSEC ni alarmes" \
	eval '! grep -E "ecrirait.*\\(reg 0x(0[0134]|0c|0d|0e|0f|1[0-9a]),"  "$T/out"'
verifie "rtc set : 8 mises à jour exactement (7 registres + WUDR) et le RUDR de relecture" \
	test "$(grep -c ecrirait "$T/out")" = 9
# changement de seconde (2026-12-04)
verifie "rtc set : seconde suivante annoncée avant l'attente" \
	avant "(epoch $NOW) au changement de seconde (essai 1) : SEC..YEAR = $s" "USLEEP 600100"
verifie "rtc set : attente jusqu'au changement de seconde (600 ms - 0,1 ms + 0,2 ms), avant SEC" \
	avant "USLEEP 600100" "(reg 0x05, valeur $s, masque 0xff)"
entre_sec_wudr() {	# les lignes de SEC à WUDR : seulement les 8 écritures
	local a b
	a=$(lig "(reg 0x05, valeur $s, masque 0xff)"); b=$(lig "(reg 0x02, valeur 0x02, masque 0x02)")
	[ -n "$a" ] && [ -n "$b" ] && [ $((b - a + 1)) = 8 ] && [ "$(sed -n "${a},${b}p" "$T/out" | grep -c 'ecrirait : commande')" = 8 ]
}
verifie "rtc set : de SEC à WUDR, rien que les 8 écritures (ni attente ni message)" entre_sec_wudr
verifie "rtc set : une seule attente avant WUDR" test "$(sed -n "1,$(lig "(reg 0x02, valeur 0x02, masque 0x02)")p" "$T/out" | grep -c USLEEP)" = 1
verifie "rtc set : délai de WUDR affiché (+12 ms)" avant "(reg 0x02, valeur 0x02, masque 0x02)" "WUDR a +12 ms du changement de seconde"

# (les octets en une chaîne : dans verifie, « local d » masquerait $d)
REGS1="$s $m $h $w $d $mo $y"
# réveil en retard (200 ms) : nouvel essai sur la seconde suivante
ns "$((NOW - 2)).400000000" "$((NOW - 2)).400100000" "$((NOW - 1)).200000000" \
	"$((NOW - 1)).200100000" "$((NOW - 1)).200200000" "$NOW.000300000" "$NOW.009000000"
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF" ZT_USLEEP_OUT=1
verifie "retard de 200 ms : nouvel essai, écrit à la seconde suivante" \
	eval 'code 0 && has "reveil en retard (epoch $((NOW - 1)), +200 ms) : nouvel essai" && has "(epoch $NOW) au changement de seconde (essai 2) : SEC..YEAR = $REGS1"'
verifie "retard : une seule série d'écritures (9 dont le RUDR), SEC = $s, relue à 0 s" \
	eval '[ "$(grep -c ecrirait "$T/out")" = 9 ] && entre_sec_wudr && has "ecriture relue (ecart 0 s)" && has "WUDR a +9 ms"'
verifie "retard : seconde du 1er essai jamais écrite" \
	eval '! grep -q "ecrirait.*(reg 0x05, valeur $(printf "0x%02x" $(((s + 59) % 60))), masque" "$T/out"'

# trois réveils en retard : écrit tel quel, à la seconde du réveil
ns "$((NOW - 4)).500000000" "$((NOW - 4)).500000000" "$((NOW - 3)).300000000" \
	"$((NOW - 3)).300000000" "$((NOW - 3)).300000000" "$((NOW - 2)).300000000" \
	"$((NOW - 2)).300000000" "$((NOW - 2)).300000000" "$NOW.100000000" "$NOW.150000000"
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF"
verifie "3 réveils en retard : écrit tel quel à la seconde du réveil, recalculée" \
	eval 'code 0 && [ "$(grep -c "nouvel essai" "$T/out")" = 2 ] && avant "(epoch $NOW) (3e reveil en retard : ecrite telle quelle) : SEC..YEAR = $REGS1" "(reg 0x05, valeur $s, masque 0xff)" && entre_sec_wudr && has "WUDR a +150 ms" && has "ecriture relue (ecart 0 s)"'

# date sans %N (busybox) : regards toutes les 10 ms, pas de délai affiché
ns "$((NOW - 1)).N" "$((NOW - 1)).N" "$((NOW - 1)).N" "$NOW.N" "$NOW.N"
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF"
verifie "date sans %N : 2 attentes de 10 ms, puis écriture de la seconde $N1" \
	eval 'code 0 && [ "$(grep -c "^USLEEP 10000\$" "$T/usleep.log")" = 2 ] && has "(epoch $NOW) au changement de seconde (essai 1)" && entre_sec_wudr && ! has "WUDR a +" && has "ecriture relue (ecart 0 s)"'

# heure qui n'avance plus : rien n'est écrit
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF"
verifie "heure figée : une attente de 1 s, pas de seconde (plafond 1,5 s), code 1, RIEN écrit" \
	eval 'code 1 && has "n'"'"'atteint pas l'"'"'epoch $((NOW + 1)) : RIEN N'"'"'EST ECRIT" && [ "$(cat "$T/usleep.log")" = "USLEEP 1000200" ] && ! has ecrirait && sans_hw'
ns $(for i in $(seq 160); do echo "$NOW.N"; done)
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF"
verifie "heure figée, date sans %N : 150 regards de 10 ms (1,5 s), code 1, RIEN écrit" \
	eval 'code 1 && has "RIEN N'"'"'EST ECRIT" && [ "$(grep -c "^USLEEP 10000\$" "$T/usleep.log")" = 150 ] && [ "$(wc -l < "$T/usleep.log")" = 150 ] && ! has ecrirait && sans_hw'
ns "abc"
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RTC="$SIMF"
verifie "date -u +%s.%N illisible : code 2, rien écrit" \
	eval 'code 2 && has "illisible (date -u +%s.%N)" && ! has ecrirait'
for t in "2019-01-01 12:00:00" "2025-12-31 23:59:59" "2100-01-01 00:00:00"; do
	run "" "rtc set" ZT_NOW="$(ep "$t")"
	verifie "rtc set refusé : heure du système $t (hors 2026-2099), code 2, rien affiché" \
		eval 'code 2 && has "RIEN N'"'"'EST ECRIT" && ! has ecrirait && sans_hw'
done
run "" "rtc set" ZT_NOW="abc"
verifie "rtc set refusé : heure du système illisible" eval 'code 2 && ! has ecrirait'
ns_ok "$NOW"
run "" "rtc set" ZT_NOW="$NOW" ZACPM_SIM_RET=5 ZACPM_SIM_RTC="$SIMF"
verifie "rtc set, APM rend 5 sur SEC : arrêt avant WUDR" \
	eval 'code 1 && has "arret avant WUDR" && ! has "valeur 0x02, masque 0x02"'

# --- modes réels sans table ACPM (faux /dev/mem vide) : arrêt, aucune écriture
for c in read rudr on; do
	for a in rtc "rtc fige" "rtc set"; do
		run "zboot.clock=$c" "$a" ZT_NOW="$NOW"
		verifie "zboot.clock=$c, $a, pas de table ACPM : code 1, aucune écriture devmem" \
			eval 'code 1 && has "pas de table de canaux" && sans_ecriture_hw && ! has ZRTC_'
	done
done

# --- usage, verrou
run "" "rtc foo"
verifie "rtc foo : usage, code 2" eval 'code 2 && sans_hw'
run "" "rtc set 1796311230"
verifie "rtc set avec argument : usage, code 2" code 2
run "" "rtc fige x"
verifie "rtc fige x : usage, code 2" code 2
mkdir "$T/run/zacpm-b1lte.lock"
run "" "rtc"
verifie "verrou pris : 50 attentes de 100 ms, puis arrêt, code 1" \
	eval 'code 1 && has "depuis 5 s" && [ "$(grep -c "USLEEP 100000" "$T/usleep.log")" = 50 ] && ! has ZRTC_'
verifie "verrou : laissé à l'autre (pas effacé)" test -d "$T/run/zacpm-b1lte.lock"
run "" "touch on"
verifie "verrou pris (zclock) : le tactile attend aussi 5 s, puis code 1, rien d'affiché" \
	eval 'code 1 && has "depuis 5 s" && [ "$(grep -c "USLEEP 100000" "$T/usleep.log")" = 50 ] && ! has LDO19M'
verifie "verrou : laissé à zclock (pas effacé par le tactile)" test -d "$T/run/zacpm-b1lte.lock"
run "" "touch on" ZT_LIBERE=3
verifie "verrou rendu après 300 ms : le tactile passe (rails allumés en simulation)" \
	eval 'code 0 && [ "$(grep -c "USLEEP 100000" "$T/usleep.log")" = 3 ] && has "LDO27M : 0x30 -> 0xf0 (simulation, relu 0xf0)" && [ ! -e "$T/run/zacpm-b1lte.lock" ]'
mkdir "$T/run/zacpm-b1lte.lock"
run "" "rtc" ZT_LIBERE=7
verifie "verrou rendu après 700 ms (tactile) : la RTC passe" \
	eval 'code 0 && [ "$(grep -c "USLEEP 100000" "$T/usleep.log")" = 7 ] && grep -q "^ZRTC_EPOCH=" "$T/out" && [ ! -e "$T/run/zacpm-b1lte.lock" ]'
run "" "rtc"
verifie "verrou rendu après usage" eval 'code 0 && [ ! -e "$T/run/zacpm-b1lte.lock" ]'
run "" "touch on"
verifie "tactile inchangé : touch on en simulation (même usage)" eval 'code 0 && has "LDO19M : 0x2c -> 0xac (simulation, relu 0xac)"'

# --- SANS usleep (la racine ztOS : busybox n'y est lié que pour devmem et
# i2c*) : les attentes passent par sleep, avec une fraction de seconde
echo "-- sans usleep"
verifie "pas de usleep sur le PC hors du faux (sinon ce test ne prouve rien)" \
	eval '! PATH=/usr/bin:/bin command -v usleep > /dev/null'
verifie "zacpm-b1lte.sh : usleep n'est appelé que par attend_us" \
	eval '[ "$(grep -v "^[[:space:]]*#" "$Z" | grep -c usleep)" = 2 ] && grep -q "^	if \[ \"\$ATTENTE\" = usleep \]; then usleep \"\$1\"$" "$Z"'
mkdir -p "$T/nu"
cat > "$T/nu/sleep" <<EOS
#!/bin/sh
echo "SLEEP \$*" >> $T/sleep.log
EOS
chmod +x "$T/nu/sleep"
# sans_us CMDLINE ARGS PATH-AVANT [VAR=…] : sans usleep ; durée en ms dans MS
sans_us() {
	local c=$1 a=$2 p=$3 d; shift 3
	echo "$c" > "$T/cmdline"; : > "$T/sleep.log"; : > "$T/kmsg"
	d=$(date +%s%N)
	set +e
	env PATH="$p/usr/bin:/bin" "$@" timeout 30 dash "$T/z.sh" $a > "$T/out" 2>&1
	RC=$?
	set -e
	MS=$((($(date +%s%N) - d) / 1000000))
}
sans_us "" "rtc" "$T/nu:" ZACPM_SIM_RTC="$SIMF"
verifie "sans usleep, rtc : sleep 0.002000 après RUDR, code 0" \
	eval 'code 0 && grep -qx "SLEEP 0.002000" "$T/sleep.log" && grep -q "^ZRTC_EPOCH=" "$T/out"'
mkdir "$T/run/zacpm-b1lte.lock"
sans_us "" "rtc" "$T/nu:"
verifie "sans usleep, verrou pris : 50 x sleep 0.100000, puis code 1" \
	eval 'code 1 && has "depuis 5 s" && [ "$(grep -cx "SLEEP 0.100000" "$T/sleep.log")" = 50 ]'
sans_us "" "touch on" "$T/nu:"
verifie "sans usleep, tactile, verrou pris : 50 x sleep 0.100000, puis code 1" \
	eval 'code 1 && [ "$(grep -cx "SLEEP 0.100000" "$T/sleep.log")" = 50 ]'
# avec le VRAI sleep de coreutils : les attentes durent
sans_us "" "rtc" ""
verifie "sans usleep, vrai sleep, verrou pris : au moins 5 s d'attente (mesuré $MS ms)" \
	eval 'code 1 && [ "$MS" -ge 5000 ] && [ "$MS" -lt 20000 ]'
rmdir "$T/run/zacpm-b1lte.lock"
sans_us "" "touch on" ""
verifie "sans usleep, vrai sleep, touch on : pauses de 1 et 70 ms faites (mesuré $MS ms)" \
	eval 'code 0 && [ "$MS" -ge 71 ] && has "LDO27M : 0x30 -> 0xf0 (simulation, relu 0xf0)"'
sans_us "" "rtc" ""
verifie "sans usleep, vrai sleep, rtc : code 0, heure lue" eval 'code 0 && grep -q "^ZRTC_EPOCH=" "$T/out"'

# --- fonctions extraites (tout ce qui précède « principal »)
sed -n '1,/^# --- principal ---$/p' "$T/z.sh" > "$T/lib.sh"
grep -q '^rtc_permis()' "$T/lib.sh" && grep -q '^xfer()' "$T/lib.sh" || { echo "extraction ratée"; exit 1; }
cat > "$T/refus.sh" <<EOS
. $T/lib.sh
TYPE=\$TYPE_RTC MODE=\$1
shift
xfer "\$@"
EOS
refus() {	# refus DESCRIPTION MODE FONCTION REG [VALEUR MASQUE]
	local d=$1; shift
	: > "$T/devmem.log"; : > "$T/kmsg"
	set +e
	env PATH="$T/bin:$PATH" timeout 10 dash "$T/refus.sh" "$@" > "$T/out" 2>&1
	RC=$?
	set -e
	verifie "$d" eval 'code 2 && has "hors liste blanche : REFUSE" && sans_hw'
}
refus "refus (mode on) : CTRL 0x00 écrit" on 2 0x00 0x02 0xff
refus "refus (mode on) : WTSR_SMPL 0x01" on 2 0x01 0x00 0xff
refus "refus (mode on) : CAPSEL 0x03" on 2 0x03 0xf0 0xf0
refus "refus (mode on) : MSEC 0x04" on 2 0x04 0x00 0xff
refus "refus (mode on) : alarme A0SEC 0x0c" on 2 0x0c 0x00 0xff
refus "refus (mode on) : alarme A1YEAR 0x19" on 2 0x19 0x00 0xff
refus "refus (mode on) : OSCCTRL 0x1a" on 2 0x1a 0x00 0xff
refus "refus (mode on) : UPDATE FREEZE (0x04)" on 2 0x02 0x04 0x04
refus "refus (mode on) : UPDATE AUDR (0x10)" on 2 0x02 0x10 0x10
refus "refus (mode on) : UPDATE RUDR|WUDR ensemble" on 2 0x02 0x03 0x03
refus "refus (mode on) : UPDATE non masqué (0xff)" on 2 0x02 0x01 0xff
refus "refus (mode on) : UPDATE valeur 0 masque RUDR (effacer)" on 2 0x02 0x00 0x01
refus "refus (mode on) : SEC masque 0x7f" on 2 0x05 0x10 0x7f
refus "refus (mode on) : YEAR valeur 0x100" on 2 0x0b 0x100 0xff
refus "refus (mode on) : lecture de 0x0c" on 0 0x0c
refus "refus (mode on) : lecture de OSCCTRL 0x1a" on 0 0x1a
refus "refus (mode on) : fonction inconnue (1)" on 1 0x05 0x00 0xff
refus "refus (mode dry) : CTRL" dry 2 0x00 0x02 0xff
cat > "$T/perm.sh" <<EOS
. $T/lib.sh
MODE=\$1; shift
case \$1 in
permis) shift; rtc_permis "\$@" ;;
reel) shift; ecrit_reel "\$@" ;;
esac
EOS
p() { dash "$T/perm.sh" "$@"; }
attendu oui "liste blanche : lecture 0x00 (CTRL)" p on permis 0 0 0 0
attendu oui "liste blanche : lecture 0x0b (YEAR)" p on permis 0 11 0 0
attendu oui "liste blanche : RUDR 0x01/0x01" p on permis 2 2 1 1
attendu oui "liste blanche : WUDR 0x02/0x02" p on permis 2 2 2 2
attendu oui "liste blanche : SEC 0x05 masque 0xff" p on permis 2 5 30 255
attendu oui "liste blanche : YEAR 0x0b masque 0xff" p on permis 2 11 26 255
attendu oui "réel : mode on, WUDR" p on reel 2 2 2
attendu oui "réel : mode on, SEC" p on reel 5 30 255
attendu oui "réel : mode rudr, RUDR" p rudr reel 2 1 1
attendu non "réel : mode rudr, WUDR (affiché seulement)" p rudr reel 2 2 2
attendu non "réel : mode rudr, SEC (affiché seulement)" p rudr reel 5 30 255
attendu non "réel : mode read, RUDR (affiché seulement)" p read reel 2 1 1
attendu non "réel : mode dry, RUDR (simulé)" p dry reel 2 1 1
cat > "$T/cal.sh" <<EOS
. $T/lib.sh
rtc_code \$1
echo "\$(printf '0x%02x 0x%02x 0x%02x 0x%02x 0x%02x 0x%02x 0x%02x' \$E_5 \$E_6 \$E_7 \$E_8 \$E_9 \$E_10 \$E_11)"
EOS
for t in "2026-01-01 00:00:00" "2026-02-28 11:59:59" "2028-02-29 12:00:00" "2026-12-03 15:20:30" \
		"2030-06-15 23:00:01" "2099-12-31 23:59:59" "2027-01-03 00:00:00"; do
	verifie "calendrier : rtc_code $t = GNU date" test "$(dash "$T/cal.sh" "$(ep "$t")")" = "$(regs "$t")"
done

# ===================================================================
echo "== B. zclock-b1lte"
attendu oui "syntaxe (dash -n)" dash -n "$ZC"
attendu oui "syntaxe (bash -n)" bash -n "$ZC"
mkdir -p "$T/b/bin" "$T/b/run/systemd/timesync" "$T/b/etc" "$T/b/var/lib/systemd/timesync"
sed -e "s#^ZACPM=.*#ZACPM=$T/b/bin/zacpm-b1lte#; s#^ETAT=/run/#ETAT=$T/b/run/#; s#^BUILD=/etc/#BUILD=$T/b/etc/#; s#^TSCLOCK=/var/#TSCLOCK=$T/b/var/#; s#^SYNC=/run/#SYNC=$T/b/run/#" "$ZC" > "$T/zc.sh"
[ "$(grep -c "$T/b/" "$T/zc.sh")" = 5 ] || { echo "chemins de zclock non redirigés"; exit 1; }
cat > "$T/b/bin/zacpm-b1lte" <<EOS
#!/bin/sh
echo "ZACPM \$*" >> $T/b/log
case "\$1 \$2" in
"rtc mode") echo "\${ZF_MODE:-rudr}" ;;
"rtc ")
	echo "zacpm[x]: RTC : (faux)"
	[ -n "\${ZF_EPOCH:-}" ] && echo "ZRTC_EPOCH=\$ZF_EPOCH"
	echo "ZRTC_RUDR=\${ZF_RUDR:-oui}"
	exit \${ZF_RC:-0} ;;
"rtc set") echo "zacpm[x]: RTC : ecrite (faux)"; exit \${ZF_SETRC:-0} ;;
*) exit 9 ;;
esac
EOS
cat > "$T/b/bin/date" <<EOS
#!/bin/sh
case "\$*" in
"-u +%s") echo "\$ZC_NOW" ;;
"-u -s @"*) echo "DATE \$*" >> $T/b/log; exit \${ZF_DATERC:-0} ;;
*) exec /usr/bin/date "\$@" ;;
esac
EOS
cat > "$T/b/bin/systemctl" <<EOS
#!/bin/sh
echo "SYSTEMCTL \$*" >> $T/b/log
exit \${ZF_TS:-0}
EOS
chmod +x "$T"/b/bin/*
BUILDF=$T/b/etc/ztos-build TSF=$T/b/var/lib/systemd/timesync/clock SYNCF=$T/b/run/systemd/timesync/synchronized ETATF=$T/b/run/zclock-b1lte
# zc ARGS [VAR=valeur…] : sortie dans $T/out, appels dans $T/b/log
zc() {
	local a=$1; shift
	: > "$T/b/log"
	set +e
	env PATH="$T/b/bin:$PATH" "$@" timeout 10 dash "$T/zc.sh" $a > "$T/out" 2>&1
	RC=$?
	set -e
}
etat() { grep -qx "$1" "$ETATF"; }
log() { grep -qF -- "$1" "$T/b/log"; }
sans_date() { ! log "DATE "; }
sans_set() { ! log "ZACPM rtc set"; }
sans_lecture() { ! grep -qx "ZACPM rtc " "$T/b/log"; }
propre() { rm -f "$BUILDF" "$TSF" "$SYNCF" "$ETATF"; }

# --- démarrage
B0=$(ep "2026-12-03 00:00:00")
propre
zc demarrage ZF_MODE=off ZC_NOW=$B0
verifie "off : etat=arret, RTC non lue, horloge non touchée" eval 'code 0 && etat etat=arret && etat mode=off && sans_lecture && sans_date'
echo "construite 2027-01-10T08:00Z" > "$BUILDF"
touch -d "2027-02-01 00:00:00 UTC" "$TSF"
E=$(ep "2027-03-01 10:00:00")
zc demarrage ZF_EPOCH=$E ZC_NOW=$B0
verifie "rudr, RTC plausible : horloge réglée (date -u -s @epoch)" eval 'code 0 && log "DATE -u -s @$E" && etat etat=regle'
verifie "publié : rtc_epoch, rtc_utc, écart, plancher de timesyncd" \
	eval 'etat "rtc_epoch=$E" && etat "rtc_utc=2027-03-01 10:00:00" && etat "ecart_s=$((E - B0))" && etat "plancher_source=timesyncd" && etat "plancher_epoch=$(ep "2027-02-01 00:00:00")" && etat rtc_rudr=oui && etat "quand=$B0"'
verifie "publié : mode=rudr" etat mode=rudr
zc demarrage ZF_MODE=on ZF_EPOCH=$E ZC_NOW=$B0
verifie "on : horloge réglée" eval 'log "DATE -u -s @$E" && etat etat=regle'
zc demarrage ZF_EPOCH=1546344000 ZC_NOW=$B0
verifie "2019-01-01 12:00 (initialisation) : refusée" eval 'code 0 && sans_date && etat etat=refuse && grep -q "^raison=annee 2019" "$ETATF"'
zc demarrage ZF_EPOCH=$(ep "2027-01-20 00:00:00") ZC_NOW=$B0
verifie "avant le fichier clock de timesyncd : refusée" eval 'sans_date && etat etat=refuse && grep -q "^raison=avant le plancher (timesyncd" "$ETATF"'
rm -f "$TSF"
zc demarrage ZF_EPOCH=$(ep "2027-01-05 00:00:00") ZC_NOW=$B0
verifie "avant la construction de l'image : refusée" eval 'sans_date && etat etat=refuse && grep -q "^raison=avant le plancher (image, 2027-01-10 08:00:00" "$ETATF"'
zc demarrage ZF_EPOCH=$(ep "2027-01-10 08:00:00") ZC_NOW=$B0
verifie "pile à la construction de l'image : acceptée" eval 'log "DATE -u -s @$(ep "2027-01-10 08:00:00")" && etat etat=regle && etat plancher_source=image'
rm -f "$BUILDF"
zc demarrage ZF_EPOCH=$(ep "2026-11-30 00:00:00") ZC_NOW=$B0
verifie "sans image ni timesyncd, avant le 2026-12-03 (dépôt) : refusée" eval 'sans_date && etat etat=refuse && grep -q "^raison=avant le plancher (depot" "$ETATF"'
echo "construite n'importe quoi" > "$BUILDF"
zc demarrage ZF_EPOCH=$(ep "2026-12-05 00:00:00") ZC_NOW=$B0
verifie "/etc/ztos-build illisible : plancher du dépôt, acceptée" eval 'etat etat=regle && etat plancher_source=depot'
echo "construite 2027-01-10T08:00Z" > "$BUILDF"
zc demarrage ZF_EPOCH=$(ep "2037-01-11 00:00:00") ZC_NOW=$B0
verifie "plus de 10 ans après le plancher : refusée" eval 'sans_date && etat etat=refuse && grep -q "^raison=plus de 10 ans" "$ETATF"'
zc demarrage ZF_EPOCH=$(ep "2036-12-01 00:00:00") ZC_NOW=$B0
verifie "un peu moins de 10 ans après : acceptée" eval 'etat etat=regle'
zc demarrage ZF_RC=3 ZC_NOW=$B0
verifie "RTC perdue (code 3) : etat=perdue, horloge non touchée" eval 'code 0 && sans_date && etat etat=perdue'
zc demarrage ZF_RC=1 ZF_EPOCH=$E ZC_NOW=$B0
verifie "zacpm en erreur : etat=erreur, horloge non touchée" eval 'sans_date && etat etat=erreur'
zc demarrage ZC_NOW=$B0
verifie "pas d'epoch dans la sortie : etat=erreur" eval 'sans_date && etat etat=erreur'
zc demarrage ZF_MODE=read ZF_RUDR=non ZF_EPOCH=$E ZC_NOW=$B0
verifie "read (sans RUDR) : etat=fige, horloge non touchée" eval 'sans_date && etat etat=fige'
zc demarrage ZF_MODE=rudr ZF_RUDR=non ZF_EPOCH=$E ZC_NOW=$B0
verifie "rudr mais heure figée annoncée : non réglée" eval 'sans_date && etat etat=fige'
zc demarrage ZF_MODE=dry ZF_RUDR=simule ZF_EPOCH=$E ZC_NOW=$B0
verifie "dry : etat=simulation, « reglerait », horloge non touchée" eval 'sans_date && etat etat=simulation && has "reglerait"'
zc demarrage ZF_DATERC=1 ZF_EPOCH=$E ZC_NOW=$B0
verifie "date -u -s en échec : etat=erreur" eval 'code 0 && etat etat=erreur'
zc demarrage ZF_MODE=bizarre ZF_EPOCH=$E ZC_NOW=$B0
verifie "mode illisible : rien lu, etat=erreur" eval 'code 0 && sans_lecture && sans_date && etat etat=erreur'
zc "" ZC_NOW=$B0
verifie "sans argument : usage, code 2" code 2
zc "ecrire" ZC_NOW=$B0
verifie "ecrire sans moment : usage, code 2" code 2

# --- écriture
propre
echo "construite 2027-01-10T08:00Z" > "$BUILDF"
touch -d "2027-02-01 00:00:00 UTC" "$TSF"
N=$(ep "2027-03-01 10:00:00")
zc demarrage ZF_EPOCH=$N ZC_NOW=$N
touch -d "2027-03-01 09:59:00 UTC" "$SYNCF"
ecr() {	# ecr DESCRIPTION ECART [VAR=…] -- CONDITION
	local d=$1 e=$2; shift 2
	local v=()
	while [ "$1" != -- ]; do v+=("$1"); shift; done; shift
	zc "ecrire sync" ZF_EPOCH=$((N - e)) ZC_NOW=$N "${v[@]}"
	verifie "$d" eval "code 0 && $*"
}
ecr "écart 0 s : rien à écrire" 0 -- 'sans_set && etat ecriture_etat=inutile && etat ecriture_ecart_s=0'
ecr "écart 2 s : rien à écrire" 2 -- 'sans_set && etat ecriture_etat=inutile'
ecr "écart -2 s : rien à écrire" -2 -- 'sans_set && etat ecriture_etat=inutile'
ecr "écart 3 s (rudr) : rtc set appelé, simulation" 3 -- 'log "ZACPM rtc set" && etat ecriture_etat=simulation && etat ecriture_ecart_s=3'
ecr "écart -5 s (on) : rtc set appelé, écrite" -5 ZF_MODE=on -- 'log "ZACPM rtc set" && etat ecriture_etat=ecrite && etat ecriture_ecart_s=-5'
ecr "écart 3600 s (dry) : rtc set appelé (zacpm affiche seulement)" 3600 ZF_MODE=dry ZF_RUDR=simule -- 'log "ZACPM rtc set" && etat ecriture_etat=simulation'
ecr "écart 10 s, rtc set en échec : etat=erreur" 10 ZF_MODE=on ZF_SETRC=1 -- 'etat ecriture_etat=erreur'
ecr "après écriture : les lignes du démarrage restent" 10 ZF_MODE=on -- 'etat etat=regle && [ "$(grep -c "^ecriture_etat=" "$ETATF")" = 1 ]'
ecr "écart 10 s, RTC perdue : rien écrit" 10 ZF_RC=3 -- 'sans_set && etat ecriture_etat=perdue'
ecr "écart 10 s, zacpm en erreur : rien écrit" 10 ZF_RC=1 -- 'sans_set && etat ecriture_etat=erreur'
ecr "écart 10 s, mode read (sans RUDR) : pas de comparaison, rien écrit" 10 ZF_MODE=read ZF_RUDR=non -- 'sans_set && etat ecriture_etat=fige'
ecr "off : rien lu, rien écrit" 10 ZF_MODE=off -- 'sans_set && sans_lecture'
ecr "timesyncd arrêté : heure non sûre, RTC ni lue ni écrite" 10 ZF_TS=3 -- 'sans_set && sans_lecture && etat ecriture_etat=non-sure && grep -q "^ecriture_raison=timesyncd arrete" "$ETATF"'
rm -f "$SYNCF"
ecr "pas synchronisé pendant ce démarrage : heure non sûre" 10 -- 'sans_set && sans_lecture && etat ecriture_etat=non-sure && ! log SYSTEMCTL'
touch -d "2027-03-01 10:00:30 UTC" "$SYNCF"
ecr "l'heure a reculé sous la synchronisation : non sûre" 10 -- 'sans_set && sans_lecture && etat ecriture_etat=non-sure && grep -q "^ecriture_raison=l.heure a recule" "$ETATF"'
touch -d "2027-03-01 09:59:00 UTC" "$SYNCF"
touch -d "2027-03-02 00:00:00 UTC" "$TSF"
ecr "heure du système avant le plancher (timesyncd) : non sûre" 10 -- 'sans_set && sans_lecture && etat ecriture_etat=non-sure'
touch -d "2027-02-01 00:00:00 UTC" "$TSF"
zc "ecrire sync" ZF_EPOCH=1546344000 ZC_NOW=1546344100
verifie "heure du système en 2019 : non sûre" eval 'sans_set && sans_lecture && etat ecriture_etat=non-sure'
zc "ecrire arret" ZF_MODE=on ZF_EPOCH=$((N - 4)) ZC_NOW=$N
verifie "à l'arrêt, écart 4 s : écrite, moment=arret" eval 'code 0 && log "ZACPM rtc set" && etat ecriture_etat=ecrite && etat ecriture_moment=arret'
verifie "heure sûre : timesyncd interrogé (is-active)" log "SYSTEMCTL is-active --quiet systemd-timesyncd.service"

# ===================================================================
echo "== C. unités et layer.sh"
for f in zclock-b1lte.service zclock-b1lte-sync.service zclock-b1lte-sync.path; do
	verifie "$f présent" test -f "$U/$f"
done
verifie "zclock-b1lte.service : avant time-set, sysinit et timesyncd, sans dépendances par défaut" \
	eval 'grep -qx "DefaultDependencies=no" "$U/zclock-b1lte.service" && grep -qx "Wants=time-set.target" "$U/zclock-b1lte.service"'
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
grep -q '^controle_horloge()' "$T/f.sh" || { echo "extraction ratée"; exit 1; }
# shellcheck disable=SC1090
. "$T/f.sh"
sed -n "/^# l'horloge (RTC du PMIC, décision de x13alx du 2026-12-03) : zclock-b1lte, posé$/,/^ln -sfT .*zclock-b1lte-sync.path\"$/p" "$L" > "$T/bloc.sh"
[ "$(grep -c '' "$T/bloc.sh")" -ge 8 ] && grep -q '^chmod 755 ' "$T/bloc.sh" || { echo "bloc de layer.sh non trouvé"; exit 1; }
# la VRAIE ligne de layer.sh qui pose zacpm-b1lte dans l'image
grep -x 'install -m755 "$K/zacpm-b1lte.sh" "$R/usr/bin/zacpm-b1lte"' "$L" > "$T/zacpm-pose.sh" || { echo "pose de zacpm-b1lte absente de layer.sh"; exit 1; }
K=$SRC/kernel/beyond1lte
dans_R() { :; }
pas_lien() { local p; for p; do if [ -L "$p" ]; then rm -f -- "$p"; fi; done; }	# celui de build-b1lte-image.sh
racine() {	# racine DOSSIER : fausse racine posée comme layer.sh (zacpm-b1lte, surcouche en 644, puis le bloc)
	local R=$1
	mkdir -p "$R/usr/local/sbin" "$R/usr/bin" "$R/etc/systemd/system" "$R/etc/ztos"
	# shellcheck disable=SC1090
	. "$T/zacpm-pose.sh"
	install -m644 "$ZC" "$R/usr/local/sbin/zclock-b1lte"
	for f in zclock-b1lte.service zclock-b1lte-sync.service zclock-b1lte-sync.path; do
		install -m644 "$U/$f" "$R/etc/systemd/system/$f"
	done
	# shellcheck disable=SC1090
	. "$T/bloc.sh"
}
racine "$T/r0"
attendu oui "racine posée comme layer.sh" controle_horloge "$T/r0" "$Z"
attendu oui "racine posée deux fois (liens déjà là)" bash -c '. "$1"; dans_R() { :; }; R=$2; . "$3"; controle_horloge "$2" "$4"' _ "$T/f.sh" "$T/r0" "$T/bloc.sh" "$Z"
piege() { rm -rf "${T:?}/$1"; racine "$T/$1"; echo "$T/$1"; }
s=usr/local/sbin/zclock-b1lte u=etc/systemd/system
p=$(piege m644); chmod 644 "$p/$s"
attendu non "piège : zclock-b1lte non exécutable" controle_horloge "$p" "$Z"
p=$(piege lien); mv "$p/$s" "$p/etc/vrai"; ln -s /etc/vrai "$p/$s"
attendu non "piège : zclock-b1lte est un lien" controle_horloge "$p" "$Z"
p=$(piege devmem); echo 'devmem 0x15900000' >> "$p/$s"
attendu non "piège : accès direct à devmem" controle_horloge "$p" "$Z"
p=$(piege zacpm); sed -i 's#^ZACPM=.*#ZACPM=/tmp/zacpm#' "$p/$s"
attendu non "piège : autre zacpm" controle_horloge "$p" "$Z"
# clock.on d'office (ztOS 0.4.5, décision de x13alx du 2026-12-04)
attendu oui "layer.sh pose /etc/ztos/clock.on : vrai fichier vide, 644" \
	eval '[ -f "$T/r0/etc/ztos/clock.on" ] && [ ! -L "$T/r0/etc/ztos/clock.on" ] && [ ! -s "$T/r0/etc/ztos/clock.on" ] && [ "$(stat -c %a "$T/r0/etc/ztos/clock.on")" = 644 ]'
attendu oui "seul fichier de mode posé : clock.on" eval '[ "$(cd "$T/r0/etc/ztos" && echo clock.*)" = clock.on ]'
p=$(piege clocklienon); rm -f "$p/etc/ztos/clock.on"; ln -s /nulle/part "$p/etc/ztos/clock.on"
racine "$p"
attendu oui "lien clock.on déjà là : remplacé par un vrai fichier (pas_lien)" eval '[ -f "$p/etc/ztos/clock.on" ] && [ ! -L "$p/etc/ztos/clock.on" ] && [ ! -e /nulle/part ]'
p=$(piege sansclockon); rm -f "$p/etc/ztos/clock.on"
attendu non "piège : clock.on absent de l'image" controle_horloge "$p" "$Z"
p=$(piege clockonlien); rm -f "$p/etc/ztos/clock.on"; : > "$p/etc/vrai-on"; ln -s /etc/vrai-on "$p/etc/ztos/clock.on"
attendu non "piège : clock.on est un lien" controle_horloge "$p" "$Z"
p=$(piege clockonplein); echo x > "$p/etc/ztos/clock.on"
attendu non "piège : clock.on non vide" controle_horloge "$p" "$Z"
p=$(piege clockon600); chmod 600 "$p/etc/ztos/clock.on"
attendu non "piège : clock.on pas en 644" controle_horloge "$p" "$Z"
p=$(piege clockoff); : > "$p/etc/ztos/clock.off"
attendu non "piège : clock.off dans l'image (en plus de clock.on)" controle_horloge "$p" "$Z"
p=$(piege clockrudr); : > "$p/etc/ztos/clock.rudr"
attendu non "piège : clock.rudr dans l'image" controle_horloge "$p" "$Z"
p=$(piege clocklien); ln -s /nulle/part "$p/etc/ztos/clock.read"
attendu non "piège : clock.read (lien cassé) dans l'image" controle_horloge "$p" "$Z"
p=$(piege sansinit); rm -f "$p/$u/sysinit.target.wants/zclock-b1lte.service"
attendu non "piège : service du démarrage non activé" controle_horloge "$p" "$Z"
p=$(piege sanspath); rm -f "$p/$u/multi-user.target.wants/zclock-b1lte-sync.path"
attendu non "piège : .path non activé" controle_horloge "$p" "$Z"
p=$(piege remain); sed -i '/^RemainAfterExit=yes$/d' "$p/$u/zclock-b1lte-sync.service"
attendu non "piège : sans RemainAfterExit (relancé en boucle par le .path)" controle_horloge "$p" "$Z"
p=$(piege stop); sed -i '/^ExecStop=/d' "$p/$u/zclock-b1lte-sync.service"
attendu non "piège : pas d'écriture à l'arrêt" controle_horloge "$p" "$Z"
p=$(piege ordre); sed -i 's/^After=systemd-timesyncd.service zclock-b1lte.service ztouch.service$/After=zclock-b1lte.service ztouch.service/' "$p/$u/zclock-b1lte-sync.service"
attendu non "piège : arrêt pas avant timesyncd" controle_horloge "$p" "$Z"
p=$(piege ordretouch); sed -i 's/^\(After=systemd-timesyncd.service zclock-b1lte.service\) ztouch.service$/\1/' "$p/$u/zclock-b1lte-sync.service"
attendu non "piège : arrêt pas avant ztouch.service (verrou de l'APM à l'extinction)" controle_horloge "$p" "$Z"
a=usr/bin/zacpm-b1lte
p=$(piege sanszacpm); rm -f "$p/$a"
attendu non "piège : /usr/bin/zacpm-b1lte absent de l'image" controle_horloge "$p" "$Z"
p=$(piege zacpmdiff); echo '# autre version' >> "$p/$a"
attendu non "piège : /usr/bin/zacpm-b1lte différent de celui du BOOT" controle_horloge "$p" "$Z"
p=$(piege zacpm644); chmod 644 "$p/$a"
attendu non "piège : /usr/bin/zacpm-b1lte non exécutable" controle_horloge "$p" "$Z"
p=$(piege zacpmlien); mv "$p/$a" "$p/etc/zacpm"; ln -s /etc/zacpm "$p/$a"
attendu non "piège : /usr/bin/zacpm-b1lte est un lien" controle_horloge "$p" "$Z"
attendu non "piège : source absente (contrôle appelé sans le fichier du dépôt)" controle_horloge "$T/r0" "$T/nulle-part"
p=$(piege avant); sed -i 's/^Before=.*/Before=sysinit.target/' "$p/$u/zclock-b1lte.service"
attendu non "piège : plus avant time-set.target" controle_horloge "$p" "$Z"
p=$(piege chemin); sed -i 's#^PathExists=.*#PathExists=/run/autre#' "$p/$u/zclock-b1lte-sync.path"
attendu non "piège : .path sur un autre fichier" controle_horloge "$p" "$Z"
p=$(piege unite); rm -f "$p/$u/zclock-b1lte-sync.service"
attendu non "piège : service d'écriture absent" controle_horloge "$p" "$Z"
attendu oui "controle_horloge appelé dans layer.sh, arrêt sur refus" \
	bash -c 'l="controle_horloge \"\$R\" \"\$K/zacpm-b1lte.sh\" ||"; grep -qxF "$l" "$1" && grep -A1 -xF "$l" "$1" | grep -q "^	die \"horloge : "' _ "$L"
attendu oui "layer.sh : zacpm-b1lte posé AVANT le contrôle de l'horloge" \
	bash -c '[ "$(grep -nxF "install -m755 \"\$K/zacpm-b1lte.sh\" \"\$R/usr/bin/zacpm-b1lte\"" "$1" | cut -d: -f1)" -lt "$(grep -nxF "controle_horloge \"\$R\" \"\$K/zacpm-b1lte.sh\" ||" "$1" | cut -d: -f1)" ]' _ "$L"
attendu oui "layer.sh : syntaxe" bash -n "$L"
attendu oui "zacpm-b1lte.sh : syntaxe (dash -n)" dash -n "$Z"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
