#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
#
# test-camera-seance-b1lte : essai à vide (quelques secondes) de
# scripts/seance/camera.sh, le script de la séance caméra (suite de K4,
# branche camera-051). Rien sur le téléphone : une fausse racine, de faux
# devmem, insmod, rmmod, dmesg, modinfo, uname, et un faux sysfs du module
# qui répond comme cam-avant-b1lte (journal dry=1, marche, identité).
#
#   scripts/test-camera-seance-b1lte.sh
#
# S : source : blocs de lecture repris tels quels de procedure-camera.md
#     (k1-lecture) et procedure-capteurs.md (pll, peric1_ip, usi_horloge) ;
#     devmem seulement à deux arguments ; aucun outil interdit ; « oui » lu
#     sur le terminal seulement.
# A : avant : BOOT normal, lectures, I2C_CAM2_IPCLK_HZ calculé, ligne
#     CONSTRUIRE (matériel avec CAM=1, et repli) ; refus sur un BOOT d'essai,
#     CIS_CLK1 pas à 26 MHz, porte de I2C_CAM2 fermée.
# E : essai : dry=1 d'abord ; aucune écriture sans « oui » ; avec « oui » :
#     dry=0, marche, identité, arrêt, relecture, modules retirés ; refus avant
#     toute écriture (BOOT normal, empreinte, alimentation déjà allumée).
#     Chaque sortie se termine par FIN dans ~/camera.txt.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CS=$SRC/scripts/seance/camera.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }

# S : source
vrai "S0 bash -n" bash -n "$CS"
bloc() { sed -n "/<!-- $1:debut -->/,/<!-- $1:fin -->/p" "$2" | sed '1,2d;$d' | sed '$d'; }
egal "S1 bloc k1-lecture repris tel quel" "$(bloc k1-lecture "$SRC/docs/procedures/procedure-camera.md")" \
	"$(sed -n '/^# --- bloc k1-lecture/,/^# --- fin du bloc k1-lecture/p' "$CS" | sed '1d;$d')"
egal "S2 pll, peric1_ip, usi_horloge repris tels quels du bloc h2a-lecture" \
	"$(bloc h2a-lecture "$SRC/docs/procedures/procedure-capteurs.md" | sed -n '/^# pll NOM ADRESSE/,$p')" \
	"$(sed -n '/^# --- fonctions d.horloge/,/^# --- fin des fonctions d.horloge/p' "$CS" | sed '1d;$d')"
egal "S3 devmem seulement à deux arguments (lecture)" 'devmem "$2" 32' "$(grep -v '^[[:space:]]*#' "$CS" | grep -o 'devmem[^)]*' | sort -u)"
egal "S3 aucun outil interdit (i2cget, i2cset, i2cdetect, gpioget, gpioset, /sys/class/gpio, debugfs, veille)" "" \
	"$(grep -v '^#' "$CS" | grep -nE 'i2c(get|set|detect)|gpio(get|set)|/sys/class/gpio|/sys/kernel/debug|/sys/power|systemctl (suspend|hibernate)')"
egal "S4 « oui » lu sur le terminal (descripteur 3 : la question et sa seconde fois), jamais sur l'entrée standard" "2|1" \
	"$(grep -c 'read -r rep <&3' "$CS")|$(grep -c 'exec 3< "$TTY"' "$CS")"
egal "S5 dry=0 seulement après les questions" "1" \
	"$(awk '/demander "E4a/ { q = NR } /charger 0/ && !/^#/ { if (q && NR > q) n++ } END { print n + 0 }' "$CS")"

# faux téléphone
F=$T/bin; mkdir -p "$F"
R=$T/r; H=$T/home; M=$T/mods
SYSC=$R/sys/bus/platform/drivers/cam-avant-b1lte/1a24300c.camera
cat > "$F/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
cat > "$F/devmem" <<'EOF'
#!/bin/bash
[ $# = 2 ] && [ "$2" = 32 ] || { echo "devmem $*" >> "$T/interdit"; exit 1; }
a=$(printf 0x%x "$1")
echo "$a" >> "$T/lu"
v=$(awk -v a="$a" '$1 == a { print $2; exit }' "$T/regs")
printf '0x%08X\n' "${v:-0}"
EOF
cat > "$F/dmesg" <<'EOF'
#!/bin/bash
cat "$T/dmesg"
EOF
cat > "$F/uname" <<'EOF'
#!/bin/bash
case $1 in -r) echo 7.3.7-zt ;; -v) echo '#1 SMP' ;; *) echo Linux ;; esac
EOF
cat > "$F/modinfo" <<'EOF'
#!/bin/bash
echo "7.3.7-zt SMP preempt mod_unload aarch64"
EOF
cat > "$F/sleep" <<'EOF'
#!/bin/bash
:
EOF
cat > "$F/insmod" <<'EOF'
#!/bin/bash
echo "insmod $(basename "$1") ${2:-}" >> "$T/journal"
case $(basename "$1") in
s2mpb02-flash-b1lte.ko)
	mkdir -p "$R/sys/bus/i2c/drivers/s2mpb02-flash-b1lte/1-0059"
	echo "s2mpb02_flash_b1lte 16384 0 - Live 0x0" >> "$R/proc/modules"
	echo "s2mpb02-flash-b1lte 1-0059: S2MPB02 rev 0x0" >> "$T/dmesg" ;;
cam-avant-b1lte.ko)
	d=Y; [ "${2:-}" = dry=0 ] && d=N
	mkdir -p "$SYSC" "$R/sys/module/cam_avant_b1lte/parameters"
	echo 0 > "$SYSC/marche"; echo aucune > "$SYSC/identite"
	echo "$d" > "$R/sys/module/cam_avant_b1lte/parameters/dry"
	echo "cam_avant_b1lte 16384 0 - Live 0x0" >> "$R/proc/modules"
	echo "cam-avant-b1lte 1a24300c.camera: S2MPB02 B2CTRL1 0x20 B2CTRL2 0x0 ...; dry=$d" >> "$T/dmesg" ;;
esac
EOF
cat > "$F/rmmod" <<'EOF'
#!/bin/bash
echo "rmmod $1" >> "$T/journal"
grep -q "^$1 " "$R/proc/modules" || exit 1
grep -v "^$1 " "$R/proc/modules" > "$R/proc/m"; mv "$R/proc/m" "$R/proc/modules"
case $1 in
cam_avant_b1lte) [ "$(cat "$SYSC/marche")" = 1 ] && echo "ECRIT arret au retrait" >> "$T/journal"
	rm -rf "$SYSC" "$R/sys/module/cam_avant_b1lte" ;;
s2mpb02_flash_b1lte) rm -rf "$R/sys/bus/i2c/drivers/s2mpb02-flash-b1lte" ;;
esac
EOF
# tee : le sysfs du module répond comme cam-avant-b1lte ; ailleurs, le vrai tee
cat > "$F/tee" <<'EOF'
#!/bin/bash
case "${1:-}" in
*/1a24300c.camera/marche|*/1a24300c.camera/identite) ;;
*) exec /usr/bin/tee "$@" ;;
esac
read -r x; f=$1; s=$(dirname "$f")
d=$(cat "$R/sys/module/cam_avant_b1lte/parameters/dry")
p="cam-avant-b1lte 1a24300c.camera:"
sc=$(cat "$T/sc")
case "$(basename "$f"):$x" in
marche:1)
	if [ "$sc" = deja ] && [ "$d" = Y ]; then echo "$p ARRET: VDDA_2.95V_VT (LDO13) already on (0x2a = 0xde), nothing written" >> "$T/dmesg"; exit 1; fi
	if [ "$d" = Y ]; then
		for l in "write 0x0e: 0x20 -> 0x90" "write 0x0d: 0x00 -> 0xc0" "set subcam_sel gpg4-3 to 0" "write 0x2d: 0x10 -> 0x58" \
			"write 0x2d: 0x58 -> 0xd8" "write 0x2a: 0x10 -> 0x5e" "write 0x2a: 0x5e -> 0xde" "write 0x23: 0x10 -> 0x30" \
			"write 0x23: 0x30 -> 0xb0" "write 0x22: 0x10 -> 0x24" "write 0x22: 0x24 -> 0xa4" \
			"select pin state on_i2c (gpc0-4/5, fonction 2)" "set reset gpg2-5 to 1" "select pin state mclk (gpc1-5, fonction 2)" \
			"write 0x1a24300c: 0x1 -> 0x6"; do echo "$p dry: would $l" >> "$T/dmesg"; done
		# comme sur le téléphone : tensions déjà posées par S-Boot, rien d'annoncé pour elles
		[ ! -e "$T/tensions-posees" ] || sed -i '/would write 0x0e:/d; / 0x10 -> 0x/d' "$T/dmesg"
		[ ! -e "$T/ligne-perdue" ] || sed -i '/would set reset gpg2-5 to 1/d' "$T/dmesg"
		echo "$p front camera dry: would be on (cut in 30 s)" >> "$T/dmesg"
	else
		echo "ECRIT marche 1" >> "$T/journal"
		echo "$p front camera on (cut in 30 s)" >> "$T/dmesg"
	fi
	echo 1 > "$s/marche" ;;
marche:0)
	if [ "$(cat "$s/marche")" = 1 ]; then
		if [ "$d" = Y ]; then
			for l in "set subcam_sel gpg4-3 to 0" "write 0x1a24300c: 0x6 -> 0x1" "select pin state repos (gpc1-5)" "set reset gpg2-5 to 0" \
				"select pin state off_i2c (gpc0-4/5, fonction 0)" "write 0x2d: 0xd8 -> 0x58" "write 0x22: 0xa4 -> 0x24" \
				"write 0x2a: 0xde -> 0x5e" "write 0x23: 0xb0 -> 0x30" "write 0x0d: 0xc0 -> 0x00"; do echo "$p dry: would $l" >> "$T/dmesg"; done
		else echo "ECRIT marche 0" >> "$T/journal"; fi
	fi
	echo 0 > "$s/marche" ;;
identite:1)
	[ "$(cat "$s/marche")" = 1 ] || { echo "$p ARRET: identity read with the camera off" >> "$T/dmesg"; exit 1; }
	if [ "$d" = Y ]; then
		echo "$p dry: would read 0x0000 of the S5K3J1 at 0x10" >> "$T/dmesg"
		echo "$p dry: would read 0x0002 of the S5K3J1 at 0x10" >> "$T/dmesg"
		echo dry > "$s/identite"
	else
		echo "LECTURE identite" >> "$T/journal"
		m=0x30a1; r=CONFORME; [ "$sc" = idfaux ] && { m=0x3109; r=ECART; }
		echo "$p S5K3J1: model $m revision 0xa101 (expected 0x30a1 0xa101)" >> "$T/dmesg"
		echo "model $m revision 0xa101 $r" > "$s/identite"
	fi ;;
*) exit 1 ;;
esac
EOF
chmod +x "$F"/*

# preparer SCENARIO BOOT : fausse racine ; BOOT normal ou essai
preparer() {
	rm -rf "$R" "$H" "$M" "$T/journal" "$T/dmesg" "$T/lu" "$T/interdit"
	mkdir -p "$R/proc/device-tree/soc@0" "$R/etc" "$R/sys/class/power_supply/battery" "$H" "$M"
	echo "$1" > "$T/sc"; : > "$T/journal"; : > "$T/dmesg"; : > "$R/proc/modules"
	echo 'VERSION="0.5.1"' > "$R/etc/os-release"
	echo "console=ttySAC0 zboot.chg=reel androidboot.serialno=X" > "$R/proc/cmdline"
	echo 60 > "$R/sys/class/power_supply/battery/capacity"
	# CIS_CLK1 : OSCCLK, diviseur 1 ; I2C_CAM2 : OSCCLK / 4 ; USI10 : OSCCLK / 2 ; reste à 0
	printf '%s\n' "0x10801808 0x3" "0x10801828 0x1" > "$T/regs"
	case $1 in
	mclk100) echo "0x1a241014 0x1" >> "$T/regs"; echo "0x1a241810 0x3" >> "$T/regs" ;;
	porte) echo "0x10802044 0x100000" >> "$T/regs" ;;
	esac
	if [ "$2" = essai ]; then
		mkdir -p "$R/proc/device-tree/soc@0/camera@1a24300c" "$R/proc/device-tree/soc@0/i2c@10880000" \
			"$R/sys/bus/platform/drivers/exynos5-hsi2c/10880000.i2c" "$R/sys/bus/platform/drivers/exynos5-hsi2c/10920000.i2c"
	fi
	echo cam > "$M/cam-avant-b1lte.ko"; echo flash > "$M/s2mpb02-flash-b1lte.ko"
	(cd "$M" && sha256sum cam-avant-b1lte.ko s2mpb02-flash-b1lte.ko > SHA256SUMS)
	[ "$1" != empreinte ] || echo autre > "$M/cam-avant-b1lte.ko"
}
# lancer MODE REPONSES... : camera.sh, réponses tapées au « terminal »
lancer() {
	local m=$1; shift
	printf '%s\n' "$@" > "$T/tty"
	env T="$T" R="$R" SYSC="$SYSC" PATH="$F:$PATH" CAMERA_RACINE="$R" CAMERA_SORTIE="$H" CAMERA_MODULES="$M" \
		CAMERA_TTY="$T/tty" bash "$CS" "$m" < /dev/null > "$T/sortie" 2>&1
	echo $? > "$T/code"
}
verdict() { grep '^VERDICT' "$T/sortie"; }
fin() { [ "$(tail -n 1 "$H/camera.txt")" = FIN ] && cmp -s "$T/sortie" "$H/camera.txt"; }
ecrits() { grep -cE '^(ECRIT|LECTURE)|dry=0' "$T/journal"; }

# A : avant
preparer normal normal; lancer avant
egal "A1 avant, BOOT normal : CONFORME, code 0" "VERDICT avant : CONFORME|0" "$(verdict)|$(cat "$T/code")"
egal "A2 I2C_CAM2_IPCLK_HZ = 26 MHz / 4 ; USI10 = 26 MHz / 2" "OK I2C_CAM2_IPCLK_HZ=6500000|OK USI10_IPCLK_HZ=13000000" \
	"$(grep -E '^OK (I2C_CAM2|USI10)_IPCLK_HZ' "$T/sortie" | paste -sd'|')"
egal "A3 CONSTRUIRE : BOOT matériel avec CAM=1, et repli à part" \
	"CONSTRUIRE PERIC=1 FLASH=1 FLASH_I2C_HZ=13000000 HUB=1 HUB_SPI_HZ=<USI16_IPCLK_HZ> BT=1 BT_UART_HZ=<BT_UART_HZ> CAM=1 CAM_I2C_HZ=6500000 scripts/build-boot-b1lte.sh b1lte-root-05-materiel root|CONSTRUIRE PERIC=1 FLASH=1 FLASH_I2C_HZ=13000000 CAM=1 CAM_I2C_HZ=6500000 scripts/build-boot-b1lte.sh b1lte-root-051-camera root" \
	"$(grep '^CONSTRUIRE PERIC' "$T/sortie" | paste -sd'|')"
egal "A4 lectures seulement : aucun module, aucune écriture, devmem à deux arguments" "0|0" "$(wc -l < "$T/journal")|$(cat "$T/interdit" 2>/dev/null | wc -l)"
vrai "A5 ~/camera.txt = la sortie, terminé par FIN" fin
egal "A6 ligne de commande du noyau non recopiée (zboot.* seulement)" "0|1" "$(grep -c serialno "$H/camera.txt")|$(grep -c '^zboot : zboot.chg=reel$' "$H/camera.txt")"
egal "A7 les lectures de K1 et des horloges sont dans ~/seance-camera" "1|1" \
	"$(grep -c '^cmu.cis_clk1.qch' "$H/seance-camera/avant.txt")|$(grep -c '^I2C_CAM2_IPCLK_HZ=' "$H/seance-camera/avant.txt")"
preparer normal essai; lancer avant
egal "A8 avant sur un BOOT d'essai : ARRET, rien lu" "VERDICT avant : ARRET (1)|0" "$(verdict)|$(cat "$T/lu" 2>/dev/null | wc -l)"
preparer mclk100 normal; lancer avant
egal "A9 CIS_CLK1 à 100 MHz : ARRET, pas de CONSTRUIRE" "VERDICT avant : ARRET (1)|0" "$(verdict)|$(grep -c '^CONSTRUIRE PERIC' "$T/sortie")"
preparer porte normal; lancer avant
egal "A10 porte IPCLK de I2C_CAM2 fermée : ARRET" "VERDICT avant : ARRET (1)|1" "$(verdict)|$(grep -c 'porte I2C_CAM2 ipclk' "$T/sortie")"
vrai "A11 ~/camera.txt terminé par FIN même après un ARRET" fin
lancer avant; egal "A12 relance : l'ancien camera.txt gardé dans ~/seance-camera" 1 "$(ls "$H"/seance-camera/camera-*.txt | wc -l)"

# E : essai
preparer normal essai; lancer essai oui oui
egal "E1 essai, deux « oui » : CONFORME, code 0" "VERDICT essai : CONFORME|0" "$(verdict)|$(cat "$T/code")"
egal "E2 ordre : flash, dry=1, dry=0, marche, identité, arrêt, retrait, dry=1 (relecture), retraits" \
	"insmod s2mpb02-flash-b1lte.ko |insmod cam-avant-b1lte.ko dry=1|rmmod cam_avant_b1lte|insmod cam-avant-b1lte.ko dry=0|ECRIT marche 1|LECTURE identite|ECRIT marche 0|rmmod cam_avant_b1lte|insmod cam-avant-b1lte.ko dry=1|rmmod cam_avant_b1lte|rmmod s2mpb02_flash_b1lte" \
	"$(paste -sd'|' "$T/journal")"
egal "E3 dry=1 : séquence complète avec 5 réglages de tension (avant la question, et à la relecture)" 2 "$(grep -c '^OK dry=1 : séquence complète, 22 lignes (20 écritures, deux lectures) et 5 réglage' "$T/sortie")"
touch "$T/tensions-posees"; preparer normal essai; lancer essai oui oui
egal "E3b comme le téléphone : tensions déjà posées, 22 lignes, 0 réglage : CONFORME" "VERDICT essai : CONFORME|2" "$(verdict)|$(grep -c '^OK dry=1 : séquence complète, 22 lignes (20 écritures, deux lectures) et 0 réglage' "$T/sortie")"
touch "$T/ligne-perdue"; preparer normal essai; lancer essai oui oui
egal "E3c piège : une ligne de la séquence manque : ARRET, rien d'écrit" "1|0" "$(grep -c '^ARRET dry=1 : 21 lignes annoncées dont 0 réglage' "$T/sortie")|$(grep -c 'ECRIT' "$T/journal")"
rm -f "$T/tensions-posees" "$T/ligne-perdue"; preparer normal essai; lancer essai oui oui
preparer idfaux essai; lancer essai oui oui
vrai "E3d identité fausse : diagnostic de I2C_CAM2 avant l'extinction (USI_CON, broches, interruption)" bash -c 'grep -q "== diagnostic de I2C_CAM2" "$1" && grep -q "USI_CON bit 0 (remise à zéro du bloc) = " "$1" && grep -q "broches gpc0-4 (SCL) et gpc0-5 (SDA)" "$1" && [ "$(grep -n "diagnostic de I2C_CAM2" "$1" | cut -d: -f1)" -lt "$(grep -n "ÉCRIT : echo 0 > marche" "$1" | tail -n 1 | cut -d: -f1)" ]' _ "$T/sortie"
egal "E3e diagnostic : lectures seules, ni TXDATA ni RXDATA" "0|0" "$(cat "$T/interdit" 2>/dev/null | wc -l)|$(grep -cE '0x1088003[48]' "$CS")"
preparer normal essai; lancer essai oui oui
preparer normal essai; lancer essai oji oui oui
egal "E3f faute de frappe (« oji ») : la question est reposée une fois, puis l'essai se fait" "VERDICT essai : CONFORME|1|1" "$(verdict)|$(grep -c 'ni oui ni non' "$T/sortie")|$(grep -c 'ECRIT marche 1' "$T/journal")"
preparer normal essai; lancer essai oji oji
egal "E3g deux réponses fausses : pas d'allumage, PAS FAITE, jamais CONFORME" "VERDICT essai : PAS FAITE (refus)|0|1" "$(verdict)|$(grep -c 'ECRIT' "$T/journal")|$(grep -c '^REFUS E4a' "$T/sortie")"
preparer normal essai; lancer essai non
egal "E3h « non » à l'allumage : PAS FAITE" "VERDICT essai : PAS FAITE (refus)|0" "$(verdict)|$(grep -c 'ECRIT' "$T/journal")"
preparer normal essai; lancer essai oui oui
egal "E4 identité CONFORME" "OK S5K3J1 : model 0x30a1 revision 0xa101 CONFORME" "$(grep '^OK S5K3J1' "$T/sortie")"
egal "E5 après : caméra éteinte, Q-channel rendu, alimentations éteintes, aucun module" "1|1|1|" \
	"$(grep -c '^OK caméra avant éteinte' "$T/sortie")|$(grep -c '^OK Q-channel de CIS_CLK1 rendu' "$T/sortie")|$(grep -c '^OK alimentations éteintes' "$T/sortie")|$(cat "$R/proc/modules")"
vrai "E6 ~/camera.txt = la sortie, terminé par FIN" fin
preparer normal essai; lancer essai non
egal "E7 « non » : rien d'écrit, pas de dry=0, modules retirés" "0|" "$(ecrits)|$(cat "$R/proc/modules")"
preparer normal essai; lancer essai "" ""
egal "E8 réponse vide : rien d'écrit" 0 "$(ecrits)"
preparer normal essai; lancer essai OUI OUI
egal "E9 « OUI » n'est pas « oui », même redemandé : rien d'écrit" 0 "$(ecrits)"
preparer normal essai; lancer essai oui non
egal "E10 « oui » puis « non » : marche et arrêt, identité non lue" "ECRIT marche 1|ECRIT marche 0" "$(grep -E '^(ECRIT|LECTURE)' "$T/journal" | paste -sd'|')"
preparer normal essai; rm -f "$T/tty"
env T="$T" R="$R" SYSC="$SYSC" PATH="$F:$PATH" CAMERA_RACINE="$R" CAMERA_SORTIE="$H" CAMERA_MODULES="$M" \
	CAMERA_TTY="$T/absent" bash "$CS" essai <<< $'oui\noui' > "$T/sortie" 2>&1
egal "E11 pas de terminal : l'entrée standard (« oui ») n'est pas lue, rien d'écrit" 0 "$(ecrits)"
preparer idfaux essai; lancer essai oui oui
egal "E12 autre capteur : ARRET, caméra quand même éteinte, modules retirés" "VERDICT essai : ARRET (1)|1|" \
	"$(verdict)|$(grep -c '^ECRIT marche 0' "$T/journal")|$(cat "$R/proc/modules")"
preparer deja essai; lancer essai oui oui
egal "E13 alimentation déjà allumée (dry=1) : ARRET avant la question, rien d'écrit" "0|0|" \
	"$(ecrits)|$(grep -c 'tapez « oui »' "$T/sortie")|$(cat "$R/proc/modules")"
preparer normal normal; lancer essai oui oui
egal "E14 essai sur le BOOT normal : ARRET, aucun module" "VERDICT essai : ARRET (1)|0" "$(verdict)|$(wc -l < "$T/journal")"
preparer empreinte essai; lancer essai oui oui
egal "E15 empreinte de cam-avant-b1lte fausse : ARRET avant son insmod, rien d'écrit" "0|0" \
	"$(grep -c 'insmod cam-avant' "$T/journal")|$(ecrits)"
preparer mclk100 essai; lancer essai oui oui
egal "E16 CIS_CLK1 pas à 26 MHz : ARRET aux lectures, aucun module" "0" "$(wc -l < "$T/journal")"
vrai "E17 ~/camera.txt terminé par FIN" fin
egal "E18 devmem jamais à trois arguments, dans aucun cas" 0 "$(cat "$T/interdit" 2>/dev/null | wc -l)"

# contre-épreuve : une copie où « demander » répond toujours oui ; E7 doit
# alors voir des écritures (le test les voit bien)
sed 's/\[ "\$rep" = oui \]/true/' "$CS" > "$T/faux.sh"
egal "X1 copie fautive (demander toujours vrai) bien différente" 1 "$(cmp -s "$CS" "$T/faux.sh"; echo $?)"
preparer normal essai; CS0=$CS; CS=$T/faux.sh; lancer essai non; CS=$CS0
vrai "X1 contre-épreuve : avec « non », la copie fautive écrit et le test le voit" test "$(ecrits)" -gt 0

echo "== $ok OK, $ko KO (test-camera-seance-b1lte)"
[ "$ko" = 0 ]
