#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4
#
# test-zmesure-b1lte : l'outil de mesure (zmesure-b1lte), ses unités et son
# contrôle de couche (controle_zmesure, extrait tel quel de layer.sh), essayés
# SANS root, sans téléphone ni matériel.
#
# Faux /proc (stat, meminfo, cmdline), faux /sys (cpufreq, devfreq, panfrost,
# rétroéclairage, DRM, power_supply), faux /run/zbatt, faux devmem (une table
# adresse -> valeur, chaque appel noté) et faux systemctl. Valeurs du TMU
# calculées à la main : calibration à deux points c25 = 50, c85 = 110, donc
# T = (code - 50) x 10 + 250 dixièmes : LITTLE code 66 -> 41.0, MID 70 ->
# 45.0, BIG 60/75/62/61/64 -> 50.0, G3D 55/58/57/56/59 -> 34.0 ; PLL_G3D
# M = 6, P = 1, S = 0 -> 26 x 6 = 156 MHz, lue seulement si le domaine G3D
# est prouvé allumé : bit 0 du statut PMU 0x15862104, dans tous les cas
# (panfrost lié ou power/control = on ne suffisent pas) ; PLL_G3D n'a jamais
# été lue sur le S10.
#
#   bash scripts/test-zmesure-b1lte.sh
set -u
cd "$(dirname "$0")/.." || exit 1
D=$PWD/devices/samsung-beyond1lte
O=$D/overlay
ZM=$O/usr/local/sbin/zmesure-b1lte
SVC=$O/etc/systemd/system/zmesure-b1lte.service
TIM=$O/etc/systemd/system/zmesure-b1lte.timer
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
chk() { local d=$1; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }
B=$T/bin; mkdir -p "$B"

# --- faux outils ---------------------------------------------------------------
# faux devmem : « devmem ADRESSE [LARGEUR [VALEUR]] » ; la table $Z/mem a des
# adresses en décimal ; chaque appel noté dans $Z/devmem.log ; DM_FAIL=1 : échec
cat > "$B/devmem" <<'EOF'
#!/bin/bash
echo "$#|$*" >> "$Z/devmem.log"
[ -z "${DM_FAIL:-}" ] || exit 1
k=$(( $1 ))
v=$(awk -v k="$k" '$1 == k { print $2; exit }' "$Z/mem")
[ -n "$v" ] || exit 1
echo "$v"
EOF
cat > "$B/systemctl" <<'EOF'
#!/bin/bash
case $1 in is-enabled) echo disabled ;; is-active) echo inactive ;; esac
exit 3
EOF
chmod 755 "$B"/*

TOP=$((0x10090000)) SUB=$((0x100A0000)) PERIS=$((0x10020000)) PLL=$((0x1a240140)) PMU=$((0x15862104))
CAL=0x0080DC32		# bit 23 (deux points), c85 = 110 (bits 17:9), c25 = 50
memoire_tmu() {	# la table du faux devmem
	local s
	{
		for s in 0 1 2 3 4 5 6 7 8 9 10; do echo "$((TOP + 4 * s)) $CAL"; done
		echo "$((TOP + 0x8C)) 0x00460042"	# s4 66, s5 70
		echo "$((TOP + 0x90)) 0x004B003C"	# s6 60, s7 75
		echo "$((TOP + 0x94)) 0x003D003E"	# s8 62, s9 61
		echo "$((TOP + 0x98)) 0x00000040"	# s10 64
		for s in 0 1 2 3 4 9; do echo "$((SUB + 4 * s)) $CAL"; done
		echo "$((SUB + 0x84)) 0x00370000"	# s1 55
		echo "$((SUB + 0x88)) 0x0039003A"	# s2 58, s3 57
		echo "$((SUB + 0x8C)) 0x00000038"	# s4 56
		echo "$((SUB + 0x94)) 0x003B0000"	# s9 59
		echo "$((PERIS + 0x2048)) 0x00000003"
		echo "$((PERIS + 0x204c)) 0x00000003"
		echo "$PLL 0xA0060100"			# M 6, P 1, S 0
		echo "$PMU 0x00000001"			# domaine G3D allumé (bit 0)
	} > "$Z/mem"
}
MAINTENANT=1795000000
Z=
neuf() {	# un téléphone sous ztOS 0.4 : zbatt-pub publie, pas de cpufreq ni devfreq
	Z=$(mktemp -d "$T/z.XXXXXX")
	mkdir -p "$Z/proc" "$Z/sys/class/backlight/panel" "$Z/sys/class/drm/card0-DSI-1" "$Z/zbatt" "$Z/run" "$Z/conf"
	echo 64 > "$Z/zbatt/capacity"; echo Discharging > "$Z/zbatt/status"
	echo -312500 > "$Z/zbatt/current_now"; echo 3850000 > "$Z/zbatt/voltage_now"
	echo 'cpu  100 0 100 800 0 0 0 0 0 0' > "$Z/proc/stat"
	printf 'MemTotal:        7740000 kB\nMemFree:          100000 kB\nMemAvailable:    5692000 kB\nSwapTotal:       2097148 kB\nSwapFree:        2097148 kB\n' > "$Z/proc/meminfo"
	echo 'console=tty0 zboot.acpm=on' > "$Z/proc/cmdline"
	echo 0 > "$Z/sys/class/backlight/panel/bl_power"; echo enabled > "$Z/sys/class/drm/card0-DSI-1/enabled"; echo On > "$Z/sys/class/drm/card0-DSI-1/dpms"
	memoire_tmu
	: > "$Z/devmem.log"
}
zm() {	# zm ARG… : zmesure-b1lte dans le faux téléphone ; sortie dans $Z/sortie
	Z=$Z ZM_PROC=$Z/proc ZM_SYS=$Z/sys ZM_ZBATT=$Z/zbatt ZM_LOG=${ZLOG:-$Z/log} ZM_RUN=$Z/run \
		ZM_CONF=$Z/conf ZM_DEVMEM=$B/devmem ZM_SYSTEMCTL=$B/systemctl ZM_MAINTENANT=${QUAND:-$MAINTENANT} \
		ZM_MAX=${MAX:-1048576} bash "$ZM" "$@" > "$Z/sortie" 2>&1
}
derniere() { tail -n 1 "$Z/log/mesures.csv"; }
champ() {	# champ NOM : la valeur de la colonne NOM dans la dernière ligne
	awk -F, -v n="$1" 'NR == 1 { for (i = 1; i <= NF; i++) c[$i] = i; next } END { print $c[n] }' "$Z/log/mesures.csv"
}
COLS="horodatage,epoch,bat_pct,bat_etat,bat_ma,bat_mv,bat_temp_c,cpu_pct,ram_mio,ram_tot_mio,swap_mio,swap_tot_mio,f_little,f_mid,f_big,t_little,t_mid,t_big,t_g3d,gpu_mode,gpu_lie,gpu_mhz,gpu_pct,ecran"
H=$(date -d "@$MAINTENANT" '+%F %T')

# --- mesure ------------------------------------------------------------------------
echo "--- mesure"
neuf; zm mesure; s=$?
[ "$s" = 0 ] && [ "$(head -n 1 "$Z/log/mesures.csv")" = "$COLS" ] && pass "première mesure : en-tête des 24 colonnes, code 0" || fail "en-tête : $s $(head -n 1 "$Z/log/mesures.csv" 2>&1)"
ATT="$H,$MAINTENANT,64,Discharging,-312,3850,,,2000,7558,0,2047,,,,41.0,45.0,50.0,34.0,simulation,0,156,,1"
[ "$(derniere)" = "$ATT" ] && pass "première mesure : la ligne attendue (processeur vide, sans cpufreq ni température de batterie)" || fail "ligne : $(derniere) / attendu $ATT"
[ ! -s "$Z/sortie" ] && pass "première mesure (pas encore de run/stat) : rien sur la sortie (séance 052-2 : « line 128: …/stat: No such file »)" || fail "première mesure, sortie : $(cat "$Z/sortie")"
echo 'cpu  200 0 200 1500 0 0 0 0 0 0' > "$Z/proc/stat"; QUAND=$((MAINTENANT + 60)) zm mesure
[ "$(champ cpu_pct)" = 22.2 ] && pass "deuxième mesure : processeur 22.2 % (200 occupés sur 900)" || fail "cpu : $(champ cpu_pct)"
[ "$(wc -l < "$Z/log/mesures.csv")" = 3 ] && pass "deux mesures : en-tête + 2 lignes" || fail "lignes : $(wc -l < "$Z/log/mesures.csv")"
[ "$(cut -d'|' -f1 "$Z/devmem.log" | sort -u)" = 2 ] && ! grep -qvE '^2\|(0x[0-9a-fA-F]+|[0-9]+) 32$' "$Z/devmem.log" &&
	pass "devmem : toujours deux arguments (lecture, 32 bits), $(wc -l < "$Z/devmem.log") appels" || fail "devmem : $(sort -u "$Z/devmem.log" | head -3)"
[ -z "$(find "$Z/sys" "$Z/proc" "$Z/zbatt" -newer "$Z/mem" -type f ! -name stat)" ] &&
	pass "rien d'écrit dans le faux /sys, /proc ni /run/zbatt" || fail "écrit : $(find "$Z/sys" "$Z/proc" "$Z/zbatt" -newer "$Z/mem" -type f)"
neuf; rm -rf "$Z/run"; zm mesure
[ ! -s "$Z/sortie" ] && [ -s "$Z/run/stat" ] && pass "première mesure sans dossier run : rien sur la sortie, stat créé" || fail "sans run : $(cat "$Z/sortie")"
chk "aucune redirection « < FICHIER 2>/dev/null » (l'erreur d'ouverture sortirait)" \
	bash -c '! grep -nE "<[[:space:]]*\"[^\"]*\"[[:space:]]*2>/dev/null" "$1"' _ "$ZM"

# sources absentes : colonnes vides, jamais d'erreur
neuf; rm -rf "$Z/zbatt" "$Z/sys" "$Z/proc/meminfo" "$Z/proc/stat"; DM_FAIL=1 zm mesure; s=$?
l=$(derniere)
[ "$s" = 0 ] && awk -F, -v h="$H" -v e="$MAINTENANT" 'NF != 24 || $1 != h || $2 != e || $20 != "simulation" || $21 != "0" { exit 1 }
	{ for (i = 3; i <= 24; i++) if (i != 20 && i != 21 && $i != "") exit 1 }' <<<"$l" &&
	pass "aucune source : 24 colonnes, toutes vides sauf l'heure et le mode du GPU, code 0" || fail "sans source : $s $l"
neuf; : > "$Z/fichier"; ZLOG=$Z/fichier/log zm mesure; s=$?
[ "$s" = 0 ] && grep -q "impossible à créer : mesure perdue" "$Z/sortie" && pass "journal impossible : mesure dite perdue, code 0" || fail "journal impossible : $s $(cat "$Z/sortie")"
neuf; echo "$((PERIS + 0x2048)) 0x00000001" > "$Z/mem.x"; grep -v "^$((PERIS + 0x2048)) " "$Z/mem" >> "$Z/mem.x"; mv "$Z/mem.x" "$Z/mem"; zm mesure
[ -z "$(champ t_g3d)" ] && [ "$(champ t_big)" = 50.0 ] && ! grep -qE "\|($((SUB + 0x84))|0x100A0000|0x100a0000) 32" "$Z/devmem.log" &&
	pass "porte du bloc SUB différente : G3D vide et bloc SUB jamais lu, CPU lus" || fail "porte SUB : $(champ t_g3d) $(sort -u "$Z/devmem.log" | tr '\n' ' ')"
neuf; echo 150 > "$Z/zbatt/capacity"; echo Bizarre > "$Z/zbatt/status"; echo abc > "$Z/zbatt/current_now"; zm mesure
[ -z "$(champ bat_pct)" ] && [ -z "$(champ bat_etat)" ] && [ -z "$(champ bat_ma)" ] && [ "$(champ bat_mv)" = 3850 ] &&
	pass "valeurs de batterie hors limites ou illisibles : vides, jamais inventées" || fail "batterie hors limites : $(derniere)"
neuf; echo "Not charging" > "$Z/zbatt/status"; zm mesure
[ "$(champ bat_etat)" = Not_charging ] && pass "« Not charging » écrit Not_charging (pas d'espace ni de virgule)" || fail "Not charging : $(champ bat_etat)"
neuf; sed -i "s/^$((TOP + 0x8C)) .*/$((TOP + 0x8C)) 0x004601FF/" "$Z/mem"; zm mesure
[ -z "$(champ t_little)" ] && [ "$(champ t_mid)" = 45.0 ] && pass "température hors de -20 à 150 °C : colonne vide" || fail "hors limites : $(champ t_little)"
neuf; echo "$((TOP + 0x98)) zz" >> "$Z/mem"; sed -i "/^$((TOP + 0x98)) 0x/d" "$Z/mem"; zm mesure
[ -z "$(champ t_big)" ] && [ "$(champ t_little)" = 41.0 ] && pass "devmem illisible pour un capteur : sa zone vide, les autres lues" || fail "illisible : $(derniere)"
# avec cpufreq, devfreq, panfrost lié, température de batterie, DRM
neuf
for p in 0 4 6; do mkdir -p "$Z/sys/devices/system/cpu/cpufreq/policy$p"; done
echo 1950000 > "$Z/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq"
echo 2314000 > "$Z/sys/devices/system/cpu/cpufreq/policy4/scaling_cur_freq"
echo 2730000 > "$Z/sys/devices/system/cpu/cpufreq/policy6/scaling_cur_freq"
mkdir -p "$Z/sys/class/devfreq/18500000.gpu" "$Z/sys/bus/platform/drivers/panfrost/18500000.gpu" "$Z/sys/class/power_supply/battery"
echo 260000000 > "$Z/sys/class/devfreq/18500000.gpu/cur_freq"; echo '37@260000000Hz' > "$Z/sys/class/devfreq/18500000.gpu/load"
echo 285 > "$Z/sys/class/power_supply/battery/temp"; : > "$Z/conf/gpu.on"
rm -f "$Z/sys/class/drm/card0-DSI-1/enabled"
echo connected > "$Z/sys/class/drm/card0-DSI-1/status"; echo Off > "$Z/sys/class/drm/card0-DSI-1/dpms"
zm mesure
[ "$(champ f_little),$(champ f_mid),$(champ f_big)" = 1950,2314,2730 ] && pass "cpufreq présent : 1950, 2314, 2730 MHz" || fail "cpufreq : $(derniere)"
[ "$(champ gpu_mode),$(champ gpu_lie),$(champ gpu_mhz),$(champ gpu_pct)" = reel,1,260,37 ] &&
	pass "GPU réel (gpu.on), lié, devfreq 260 MHz, charge 37 %" || fail "GPU : $(derniere)"
! grep -q "|$(printf '0x%x' "$PLL") 32" "$Z/devmem.log" && pass "devfreq présent : PLL_G3D non lue" || fail "PLL lue malgré devfreq"
[ "$(champ bat_temp_c)" = 28.5 ] && pass "température de batterie de power_supply : 28.5 °C" || fail "temp batterie : $(champ bat_temp_c)"
[ "$(champ ecran)" = 0 ] && pass "écran : sans « enabled », DPMS Off du connecteur DSI : 0" || fail "écran DRM : $(champ ecran)"
# PLL_G3D jamais lue sur le S10 : seulement si le domaine G3D est prouvé allumé
pll_lue() { grep -qE "\|(0x1a240140|$PLL) 32$" "$Z/devmem.log"; }
pmu_lu() { grep -qE "\|(0x15862104|$PMU) 32$" "$Z/devmem.log"; }
neuf; zm mesure
[ "$(champ gpu_mhz)" = 156 ] && pmu_lu && pll_lue && pass "G3D allumé (PMU bit 0 = 1) : PMU lu, puis PLL_G3D, 156 MHz" || fail "G3D allumé : $(champ gpu_mhz)"
neuf; sed -i "s/^$PMU .*/$PMU 0x00000000/" "$Z/mem"; zm mesure
[ -z "$(champ gpu_mhz)" ] && pmu_lu && ! pll_lue && pass "G3D éteint (PMU bit 0 = 0) : PLL_G3D jamais lue, colonne vide" || fail "G3D éteint : $(champ gpu_mhz) $(sort -u "$Z/devmem.log" | tr '\n' ' ')"
neuf; sed -i "s/^$PMU .*/$PMU 0x00000006/" "$Z/mem"; zm mesure
[ -z "$(champ gpu_mhz)" ] && ! pll_lue && pass "PMU 0x6 (bit 0 à 0, autres bits à 1) : PLL_G3D jamais lue" || fail "PMU 0x6 : $(champ gpu_mhz)"
neuf; sed -i "/^$PMU /d" "$Z/mem"; zm mesure
[ -z "$(champ gpu_mhz)" ] && ! pll_lue && [ "$(champ t_g3d)" = 34.0 ] && pass "PMU illisible : PLL_G3D jamais lue, colonne vide (températures lues)" || fail "PMU illisible : $(champ gpu_mhz)"
# le bit 0 du PMU dans TOUS les cas (décision de x13alx) : panfrost lié et
# power/control = on ne suffisent pas (en simulation, dry=1, le domaine peut
# être éteint)
lie_on() {
	mkdir -p "$Z/sys/bus/platform/drivers/panfrost/18500000.gpu" "$Z/sys/bus/platform/devices/18500000.gpu/power"
	echo on > "$Z/sys/bus/platform/devices/18500000.gpu/power/control"
}
neuf; sed -i "s/^$PMU .*/$PMU 0x00000000/" "$Z/mem"; lie_on; zm mesure
[ -z "$(champ gpu_mhz)" ] && [ "$(champ gpu_lie)" = 1 ] && pmu_lu && ! pll_lue &&
	pass "panfrost lié + power/control = on + PMU à 0 : PMU lu, PLL_G3D JAMAIS lue, colonne vide" || fail "lié + on + PMU 0 : $(champ gpu_mhz)"
neuf; lie_on; zm mesure
[ "$(champ gpu_mhz)" = 156 ] && [ "$(champ gpu_lie)" = 1 ] && pmu_lu && pll_lue &&
	pass "panfrost lié + PMU à 1 (sans devfreq) : PMU lu, puis PLL_G3D, 156 MHz" || fail "lié + PMU 1 : $(champ gpu_mhz)"
neuf; lie_on; sed -i "/^$PMU /d" "$Z/mem"; zm mesure
[ -z "$(champ gpu_mhz)" ] && ! pll_lue && pass "panfrost lié + power/control = on + PMU illisible : PLL_G3D jamais lue" || fail "lié + PMU illisible : $(champ gpu_mhz)"
neuf; echo 'console=tty0 zboot.gpu=off' > "$Z/proc/cmdline"; : > "$Z/conf/gpu.on"; zm mesure
[ "$(champ gpu_mode)" = arret ] && pass "zboot.gpu=off l'emporte sur gpu.on : arret (règle de zgpu-b1lte)" || fail "mode : $(champ gpu_mode)"
neuf; : > "$Z/conf/gpu.read"; echo disabled > "$Z/sys/class/drm/card0-DSI-1/enabled"; zm mesure
[ "$(champ gpu_mode)" = lecture ] && [ "$(champ ecran)" = 0 ] && pass "gpu.read : lecture ; DSI disabled, bl_power resté à 0 (cas réel) : écran éteint" || fail "lecture/écran : $(derniere)"

# rotation : taille plafonnée, 4 anciens gardés
neuf
for i in $(seq 1 60); do MAX=400 QUAND=$((MAINTENANT + 60 * i)) zm mesure; done
n=$(ls "$Z/log" | grep -c '^mesures\.csv')
[ "$n" = 5 ] && [ ! -e "$Z/log/mesures.csv.5" ] && pass "rotation : mesures.csv et .1 à .4, rien au-delà" || fail "rotation : $(ls "$Z/log")"
t=$(stat -c %s "$Z/log/mesures.csv")
[ "$t" -lt 800 ] && pass "rotation : le fichier courant reste petit ($t octets, plafond 400 + une ligne)" || fail "taille : $t"
e=
for f in "$Z"/log/mesures.csv*; do [ "$(head -n 1 "$f")" = "$COLS" ] || e="$e ${f##*/}"; done
[ -z "$e" ] && pass "rotation : chaque fichier commence par l'en-tête" || fail "en-tête absent de :$e"
[ "$(tail -n 1 "$Z/log/mesures.csv" | cut -d, -f2)" = $((MAINTENANT + 3600)) ] && pass "rotation : la dernière mesure est dans mesures.csv" || fail "dernière : $(tail -n 1 "$Z/log/mesures.csv")"

# --- resume ------------------------------------------------------------------------
echo "--- resume"
neuf; mkdir -p "$Z/log"
fab() {	# fab FICHIER DEBUT FIN : lignes i = DEBUT..FIN, epoch = MAINTENANT - 7200 + 600 i
	local i e
	echo "$COLS" > "$1"
	for ((i = $2; i <= $3; i++)); do
		e=$((MAINTENANT - 7200 + 600 * i))
		echo "x,$e,$((80 - i)),Discharging,-$((200 + 10 * i)),3850,,$((5 * i)),2000,7558,0,2047,,,,40.0,42.0,$((44 + i)).0,33.0,simulation,0,156,,$((i % 2))" >> "$1"
	done
}
fab "$Z/log/mesures.csv.1" 0 6; fab "$Z/log/mesures.csv" 7 12
zm resume 1h; s=$?
[ "$s" = 0 ] && grep -q '7 lignes' "$Z/sortie" && grep -q 'batterie : 74 % -> 68 % en 1.00 h, soit 6.00 %/h (jamais en charge)' "$Z/sortie" &&
	pass "resume 1h : 7 lignes (i = 6 à 12, sur deux fichiers), 6.00 %/h" || fail "resume 1h : $s $(cat "$Z/sortie")"
grep -qE 'processeur +moyenne +45\.0 % +maximum +60\.0 %' "$Z/sortie" && grep -qE 'BIG +moyenne +53\.0 °C +maximum +56\.0 °C' "$Z/sortie" &&
	pass "resume 1h : processeur moyenne 45 / max 60 %, BIG 53 / 56 °C" || fail "moyennes : $(cat "$Z/sortie")"
grep -qE 'courant batterie \(\+ charge\) +moyenne +-290\.0 mA +maximum +-260\.0 mA' "$Z/sortie" && grep -q 'GPU charge *(aucune valeur)' "$Z/sortie" &&
	pass "resume 1h : courant moyen -290 mA ; colonne vide : « aucune valeur »" || fail "courant : $(cat "$Z/sortie")"
grep -q 'écran allumé : 42 % des mesures' "$Z/sortie" && pass "resume 1h : écran allumé 3 mesures sur 7 (42 %)" || fail "écran : $(cat "$Z/sortie")"
zm resume 2h; grep -q '13 lignes' "$Z/sortie" && grep -q '80 % -> 68 % en 2.00 h, soit 6.00 %/h' "$Z/sortie" && pass "resume 2h : 13 lignes, 6.00 %/h" || fail "resume 2h : $(cat "$Z/sortie")"
zm resume 4m; grep -q 'moins de 5 min de pourcentages' "$Z/sortie" && pass "resume 4m : une ligne, consommation non calculée" || fail "resume 4m : $(cat "$Z/sortie")"
zm resume; grep -q 'Mesures sur 1h' "$Z/sortie" && pass "resume sans durée : 1h" || fail "resume défaut : $(cat "$Z/sortie")"
for d in 1h30m abc -2h 0h; do
	zm resume "$d"; s=$?
	[ "$s" = 2 ] && grep -q usage "$Z/sortie" && pass "resume « $d » : refusé, code 2" || fail "resume $d : $s"
done
neuf; zm resume 1h; s=$?
[ "$s" = 0 ] && grep -q 'aucune mesure dans' "$Z/sortie" && grep -qF 'sudo systemctl enable --now zmesure-b1lte.timer' "$Z/sortie" &&
	pass "resume sans fichier : dit comment activer le minuteur, code 0" || fail "resume vide : $s"

# --- etat, usage ---------------------------------------------------------------------
echo "--- etat"
neuf; zm etat; grep -q 'minuteur : disabled, inactive' "$Z/sortie" && grep -q 'aucune mesure encore' "$Z/sortie" && pass "etat sans mesure : minuteur désactivé, aucune mesure" || fail "etat vide : $(cat "$Z/sortie")"
zm mesure; zm etat
grep -q 'mesures.csv : [0-9]* octets, 1 mesures' "$Z/sortie" && grep -q '  bat_pct=64' "$Z/sortie" && grep -q '  t_g3d=34.0' "$Z/sortie" &&
	pass "etat : fichier, nombre de mesures, dernière mesure colonne par colonne" || fail "etat : $(cat "$Z/sortie")"
zm; [ $? = 2 ] && grep -q usage "$Z/sortie" && pass "sans argument : usage, code 2" || fail "usage"
bash -n "$ZM" && pass "zmesure-b1lte : bash -n" || fail "bash -n"

# --- unités ------------------------------------------------------------------------
echo "--- unités"
chk "service : oneshot, « zmesure-b1lte mesure », /sys et /proc en lecture seule, racine en lecture seule, journal, CAP_SYS_RAWIO seule" \
	bash -c 'for l in Type=oneshot "ExecStart=/usr/local/sbin/zmesure-b1lte mesure" ProtectKernelTunables=yes ProtectSystem=strict \
		LogsDirectory=ztos/mesures RuntimeDirectoryPreserve=yes CapabilityBoundingSet=CAP_SYS_RAWIO NoNewPrivileges=yes; do grep -qxF "$l" "$1" || exit 1; done' _ "$SVC"
chk "service : pas de [Install] (lancé par le minuteur seulement)" bash -c '! grep -q "^\[Install\]" "$1"' _ "$SVC"
chk "minuteur : 60 s après le démarrage puis toutes les 60 s, WantedBy=timers.target" \
	bash -c 'grep -qx OnBootSec=60 "$1" && grep -qx OnUnitActiveSec=60 "$1" && grep -qx WantedBy=timers.target "$1"' _ "$TIM"
chk "la commande d'activation est la même dans le script et le minuteur" \
	bash -c 'grep -qF "#   sudo systemctl enable --now zmesure-b1lte.timer" "$1" && grep -qF "#   sudo systemctl enable --now zmesure-b1lte.timer" "$2"' _ "$ZM" "$TIM"
chk "en-têtes : SPDX GPL-3.0-or-later et « Written for ztOS » dans les trois fichiers" \
	bash -c 'for f; do grep -qx "# SPDX-License-Identifier: GPL-3.0-or-later" "$f" && grep -qF "# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4" "$f" || exit 1; done' _ "$ZM" "$SVC" "$TIM"

# --- controle_zmesure (extrait de layer.sh) ---------------------------------------
echo "--- controle_zmesure"
L=$D/layer.sh
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/couche.sh"
grep -q '^controle_zmesure() {$' "$T/couche.sh" || { echo "controle_zmesure absent du bloc controles-couche de layer.sh"; exit 1; }
# shellcheck disable=SC1091
. "$T/couche.sh"
racine() {	# une fausse racine : la vraie surcouche, posée comme layer.sh (droits, aucun lien pour zmesure)
	R=$(mktemp -d "$T/r.XXXXXX")
	cp -a "$O/." "$R/"
	chmod 755 "$R/usr/local/sbin/zmesure-b1lte"
	mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
	ln -s /etc/systemd/system/zbatt-pub.service "$R/etc/systemd/system/multi-user.target.wants/zbatt-pub.service"
}
faute() {	# faute DESCRIPTION 'COMMANDE' : une racine neuve, faussée, qui doit être refusée
	racine; eval "$2" || { fail "faute non posée : $1"; return; }
	if controle_zmesure "$R"; then fail "controle_zmesure accepte : $1"; else pass "controle_zmesure refuse : $1"; fi
}
racine; controle_zmesure "$R" && pass "controle_zmesure : la vraie surcouche passe (minuteur non activé)" || fail "controle_zmesure refuse la vraie surcouche"
SC=usr/local/sbin/zmesure-b1lte SV=etc/systemd/system/zmesure-b1lte.service TI=etc/systemd/system/zmesure-b1lte.timer
faute "minuteur activé d'office (timers.target.wants)" 'mkdir -p "$R/etc/systemd/system/timers.target.wants" && ln -s /etc/systemd/system/zmesure-b1lte.timer "$R/etc/systemd/system/timers.target.wants/zmesure-b1lte.timer"'
faute "service activé d'office (multi-user.target.wants)" 'ln -s /etc/systemd/system/zmesure-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zmesure-b1lte.service"'
faute "lien cassé vers le minuteur dans un .wants" 'mkdir -p "$R/etc/systemd/system/timers.target.wants" && ln -s /nulle/part "$R/etc/systemd/system/timers.target.wants/zmesure-b1lte.timer"'
faute "service sans ProtectKernelTunables" 'sed -i "/^ProtectKernelTunables=yes$/d" "$R/$SV"'
faute "service avec ReadWritePaths" 'echo "ReadWritePaths=/sys" >> "$R/$SV"'
faute "service avec ExecStartPre" 'echo "ExecStartPre=/bin/true" >> "$R/$SV"'
faute "service sans plafond de capacités" 'sed -i "/^CapabilityBoundingSet=/d" "$R/$SV"'
faute "service absent" 'rm "$R/$SV"'
faute "minuteur absent" 'rm "$R/$TI"'
faute "minuteur à 10 s" 'sed -i "s/^OnUnitActiveSec=60$/OnUnitActiveSec=10/" "$R/$TI"'
faute "script non exécutable" 'chmod 644 "$R/$SC"'
faute "script : écriture dans \$ZM_SYS" 'echo "echo on > \"\$ZM_SYS/bus/platform/devices/18500000.gpu/power/control\"" >> "$R/$SC"'
faute "script : écriture dans /sys" 'echo "echo 1 >/sys/class/backlight/panel/bl_power" >> "$R/$SC"'
faute "script : ajout dans /proc" 'echo "echo x >> /proc/sys/vm/drop_caches" >> "$R/$SC"'
faute "script : devmem à trois arguments" 'echo "\$ZM_DEVMEM 0x10090000 32 0" >> "$R/$SC"'
faute "script : devmem appelé en dur" 'echo "devmem 0x10090000 32" >> "$R/$SC"'
faute "script : i2cget" 'echo "i2cget -y 3 0x69 0xb3" >> "$R/$SC"'
faute "script : modprobe" 'echo "modprobe panfrost" >> "$R/$SC"'
faute "script : zacpm" 'echo "zacpm-b1lte etat" >> "$R/$SC"'
faute "script sans plafond du journal" 'sed -i "/^ZM_MAX=/d" "$R/$SC"'
faute "PLL_G3D lue sans la garde du G3D" 'sed -i "s/	elif g3d_allume \&\& pll=\$(lit \$PLL_G3D); then/	elif pll=\$(lit \$PLL_G3D); then/" "$R/$SC" && grep -q "	elif pll=\$(lit \$PLL_G3D); then" "$R/$SC"'
faute "PLL_G3D lue une seconde fois ailleurs" 'echo "x=\$(lit \$PLL_G3D)" >> "$R/$SC"'
faute "PLL_G3D lue par son adresse en dur" 'echo "x=\$(lit 0x1a240140)" >> "$R/$SC"'
faute "garde sans le bit 0 du PMU" 'sed -i "s/	\[ \$((p \& 1)) = 1 \]/	true/" "$R/$SC" && ! grep -qF "[ \$((p & 1)) = 1 ]" "$R/$SC"'
faute "retour du raccourci « panfrost lié avec power/control = on »" 'sed -i "s|^	p=\$(lit \$PMU_G3D) \|\| return 1\$|	[ -e \"\$ZM_SYS/bus/platform/drivers/panfrost/\$GPU_DEV\" ] \&\& [ \"\$(un \"\$ZM_SYS/bus/platform/devices/\$GPU_DEV/power/control\")\" = on ] \&\& return 0\n&|" "$R/$SC" && grep -q "power/control\")\" = on \] && return 0" "$R/$SC"'
faute "raccourci par panfrost lié seul" 'sed -i "s|^	p=\$(lit \$PMU_G3D) \|\| return 1\$|	[ -e \"\$ZM_SYS/bus/platform/drivers/panfrost/\$GPU_DEV\" ] \&\& return 0\n&|" "$R/$SC" && grep -q "drivers/panfrost/\$GPU_DEV\" \] && return 0" "$R/$SC"'
faute "power/control lu ailleurs dans le script" 'echo "x=\$(un \"\$ZM_SYS/bus/platform/devices/\$GPU_DEV/power/control\")" >> "$R/$SC"'
faute "script absent" 'rm "$R/$SC"'
racine; printf '# i2cset -y 3 0x69 0xb3 0 (jamais)\n# echo 1 > /sys/x\n' >> "$R/$SC"
controle_zmesure "$R" && pass "controle_zmesure : i2cset et écriture dans /sys en commentaire ne comptent pas" || fail "commentaire compté"

# --- branchement (texte) ----------------------------------------------------------
echo "--- branchement"
cl=$(grep -v '^[[:space:]]*#' "$L")
chk "layer.sh : zmesure-b1lte exécutable, controle_zmesure appelé" \
	bash -c 'grep -qxF "chmod 755 \"\$R/usr/local/sbin/zmesure-b1lte\"" <<<"$1" && grep -q "^controle_zmesure \"\$R\" || die" <<<"$1"' _ "$cl"
chk "layer.sh : aucun « want » ni lien pour zmesure (jamais activé d'office)" \
	bash -c '! grep -E "^(want|ln) " <<<"$1" | grep -q zmesure' _ "$cl"
chk "build-b1lte-image.sh : controle_zmesure relu sur l'image finie" \
	bash -c 'grep -q "^controle_zmesure \"\$R\" ||" "$1"' _ scripts/build-b1lte-image.sh

echo
echo "$ok OK, $ko KO"
[ "$ko" = 0 ]
