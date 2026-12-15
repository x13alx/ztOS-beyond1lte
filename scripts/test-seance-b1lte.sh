#!/bin/bash
# test-seance-b1lte : le BOOT d'essai unique (docs/seances/boot-unique-051.md), sur le
# PC : seance.sh, le mode de zchg, ESSAI051 de build-boot, build-essai-051.sh
# (rien n'est construit). Le vrai code de chaque fichier, 2 s.
set -u
cd "$(dirname "$0")/.." || exit 2
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
NOK=0 NKO=0
chk() { if eval "$1"; then NOK=$((NOK + 1)); else NKO=$((NKO + 1)); echo "KO $2"; fi; }
bloc() { sed -n "/^# >>> $1\( \|\$\)/,/^# <<< $1\$/p" "$2"; }

# A seance.sh
neuf() { rm -rf "${T:?}/r"; mkdir -p "$T/r/proc/sys/kernel/random" "$T/r/run" "$T/r/etc/ztos" "$T/r/etc/systemd/system"
	echo id-1 > "$T/r/proc/sys/kernel/random/boot_id"; echo "a zboot.chg=reel zboot.essai=051" > "$T/r/proc/cmdline"
	: > "$T/r/proc/modules"; ln -s /dev/null "$T/r/etc/systemd/system/suspend.target"; }
s() { SEANCE_RACINE=$T/r dash scripts/telephone/seance.sh "$@" >/dev/null 2>&1; }
vide() { [ ! -e "$T/r/run/ztos-seance" ]; }
for n in afc repos rtc capteurs camera bt micro; do
	neuf; chk "s prendre $n && s prendre $n && [ \"\$(cat $T/r/run/ztos-seance/active)\" = '$n id-1' ]" "A1 $n prise, deux fois"
	chk "s rendre $n && [ ! -e $T/r/run/ztos-seance/active ]" "A2 $n rendue"
	for m in veille afc repos rtc capteurs camera bt micro; do [ $m = $n ] || chk "! s prendre $m" "A3 $m refusée après $n"; done
	neuf; echo "a zboot.chg=reel" > "$T/r/proc/cmdline"; chk "! s prendre $n && vide" "A4 $n refusée hors du BOOT d'essai"
	neuf; echo "zautre 1" > "$T/r/proc/modules"; chk "s prendre $n" "A5 $n, module étranger sans effet"
	neuf; rm "$T/r/etc/systemd/system/suspend.target"
	chk "! s prendre $n && vide" "A6 $n refusée, veille démasquée"
	neuf; touch "$T/r/etc/ztos/bt.on"
	if [ $n = bt ]; then chk "s prendre $n" "A7 bt, bt.on"; else chk "! s prendre $n && vide" "A7 $n refusée, bt.on"; fi
	for m in zrepos_b1lte zrtc_b1lte bcm4775_shub s2mpb02_flash_b1lte cam_avant_b1lte hci_uart; do
		neuf; echo "$m 1 0" > "$T/r/proc/modules"
		case $n:$m in
		repos:zrepos_b1lte | rtc:zrtc_b1lte | capteurs:bcm4775_shub | capteurs:s2mpb02* | camera:cam_avant* | camera:s2mpb02* | bt:hci_uart) chk "s prendre $n" "A8 $n avec $m" ;;
		*) chk "! s prendre $n && vide" "A8 $n refusée avec $m" ;;
		esac
	done
done
neuf; chk '! s prendre toto && vide && ! s && ! s prendre' "A9 noms faux"
neuf; s prendre rtc; chk '! s rendre afc && [ -e $T/r/run/ztos-seance/active ]' "A10 on ne rend pas la séance d'un autre"

# veille : toujours refusée (décision de x13alx, 2026-12-07), cible masquée ou non,
# sur ce BOOT ou un autre ; message clair, aucun fichier ; rendre reste permis
neuf; m=$(SEANCE_RACINE=$T/r dash scripts/telephone/seance.sh prendre veille 2>&1); rc=$?
chk '[ $rc = 1 ] && vide' "A11 veille refusée, aucun fichier posé"
chk 'grep -q "REFUS : pas de veille sur le BOOT d.essai unique : elle est déjà validée sur #78" <<<"$m"' "A11 message clair"
neuf; rm "$T/r/etc/systemd/system/suspend.target"; chk '! s prendre veille && vide' "A12 veille refusée, cible démasquée"
neuf; echo "a zboot.chg=reel" > "$T/r/proc/cmdline"; chk '! s prendre veille && vide' "A13 veille refusée hors du BOOT d'essai"
neuf; s prendre rtc; chk '! s prendre veille && grep -q "^rtc " $T/r/run/ztos-seance/active' "A14 veille refusée, la séance en cours reste"
neuf; chk 's rendre veille' "A15 rendre veille (defaire.sh) sans effet"

# B zchg : le mode, vrai bloc
bloc seance-chg kernel/beyond1lte/zchg-b1lte.sh | sed "s#/run/#$T/r/run/#; s#/proc/sys#$T/r/proc/sys#" > "$T/chg"
echo 'echo $MODE' >> "$T/chg"
mode() { CMDLINE=$1 dash "$T/chg"; }
chk '[ "$(grep -c MODE "$T/chg")" -ge 4 ]' "B0 bloc trouvé"
E51="a zboot.chg=reel zboot.essai=051"
neuf; chk '[ "$(mode "$E51")" = reel ]' "B1 sans séance : reel"
s prendre afc; chk '[ "$(mode "$E51")" = afc ]' "B2 séance afc : afc"
chk '[ "$(mode "a zboot.chg=reel")" = reel ]' "B3 BOOT de tous les jours : reel malgré le fichier"
chk '[ "$(mode "a zboot.chg=dry zboot.essai=051")" = dry ]' "B4 dry reste dry"
chk '[ "$(mode "a zboot.chg=reel zboot.essai=0512")" = reel ]' "B5 repère approchant"
echo id-2 > "$T/r/proc/sys/kernel/random/boot_id"; chk '[ "$(mode "$E51")" = reel ]' "B6 fichier d'un autre démarrage"
veille() { mkdir -p "$T/r/run/ztos-seance"; echo veille id-1 > "$T/r/run/ztos-seance/active"; }	# posée à la main : seance.sh la refuse
neuf; veille; chk '[ "$(mode "$E51")" = reel ]' "B7 séance veille : reel"
neuf; s prendre afc; s rendre afc; chk '[ "$(mode "$E51")" = reel ]' "B8 séance rendue : reel"

# B' zveille-b1lte : le mode, vraies lignes ; empreintes des scripts
sed -n '/^MODE=dry$/,/^CHG_MODE=/p' kernel/beyond1lte/zveille-b1lte.sh | sed '$d' | sed "s#/run/#$T/r/run/#; s#/proc/sys#$T/r/proc/sys#" > "$T/vei"; echo 'echo $MODE' >> "$T/vei"
vm() { CMDLINE=$1 dash "$T/vei"; }
neuf; chk '[ "$(vm "$E51")" = dry ]' "V1 sans séance : simulation"
veille; chk '[ "$(vm "$E51")" = essai ]' "V2 séance veille : essai"
chk '[ "$(vm "a zboot.chg=reel")" = dry ]' "V3 BOOT de tous les jours : simulation malgré le fichier"
echo id-2 > "$T/r/proc/sys/kernel/random/boot_id"; chk '[ "$(vm "$E51")" = dry ]' "V4 fichier d'un autre démarrage"
neuf; s prendre afc; chk '[ "$(vm "$E51")" = dry ]' "V5 séance afc : simulation"
h=$(sha256sum < kernel/beyond1lte/zveille-b1lte.sh | cut -d' ' -f1)
for f in pose veille; do chk "grep -qx SUMS_HOOK=$h scripts/telephone/$f.sh" "V6 empreinte du crochet dans $f.sh"; done
# V7 : chaque script avec le shell de sa ligne #! (0.5.3.2 : releve-053-essai-ipv4.sh du shell 2 est en bash, les autres en sh)
for f in scripts/telephone/*.sh; do case $(head -n1 "$f") in "#!/bin/bash") i=bash ;; *) i=sh ;; esac; chk "$i -n $f" "V7 syntaxe ($i) $f"; done
for f in scripts/seance/c*.sh scripts/seance-materiel-05/bt.sh scripts/seance-repos/repos.sh; do chk "bash -n $f" "V7 syntaxe $f"; done
# defaire.sh : cibles remasquées avant que la séance soit rendue
chk '[ "$(grep -n "systemctl mask suspend" scripts/telephone/defaire.sh | cut -d: -f1)" -lt "$(grep -n "rendre veille" scripts/telephone/defaire.sh | cut -d: -f1)" ]' "V8 masque, puis séance rendue"
# pose.sh : séance prise avant de démasquer
chk '[ "$(grep -n "prendre veille" scripts/telephone/pose.sh | cut -d: -f1)" -lt "$(grep -n "systemctl unmask" scripts/telephone/pose.sh | cut -d: -f1)" ]' "V9 séance, puis démasque"
for x in "seance-repos/repos.sh repos" "seance/capteurs.sh \"\$1\"" "seance/camera.sh camera" "seance-materiel-05/bt.sh bt" "telephone/afc.sh afc"; do
	chk 'grep -qF "prendre ${x#* }" "scripts/${x%% *}"' "V10 ${x%% *} prend sa séance"; done
chk 'grep -qF "prendre rtc" kernel/beyond1lte/rtc/rtc.sh' "V10 rtc.sh prend sa séance"

# C build-boot
bloc essai051 scripts/build-boot-b1lte.sh > "$T/bb"; . "$T/bb"
N=b1lte-root-051-essai
c() { [ "$(choix_essai051 "$@" 2>/dev/null)" = 1 ]; }
chk 'c 1 root reel $N 1 1 1 1 1 1 1' "C1 profil complet"
chk '[ "$(choix_essai051 "" root reel x 0 0 0 0 0 0 0)" = 0 ]' "C2 défaut"
for i in 1 2 3 4 5 6 7; do a=(1 1 1 1 1 1 1); a[i-1]=0; chk "! c 1 root reel $N ${a[*]}" "C3 option $i absente"; done
chk '! c 1 flash reel $N 1 1 1 1 1 1 1 && ! c 1 root dry $N 1 1 1 1 1 1 1 && ! c 1 root reel x 1 1 1 1 1 1 1 && ! c 2 root reel $N 1 1 1 1 1 1 1' "C4 profil, charge, nom, valeur"
l() { controle_essai051 "$@" 2>/dev/null; }
chk 'l "$E51" 1 && l "a zboot.chg=reel" 0' "C5 lignes justes"
chk '! l "$E51" 0 && ! l "a zboot.chg=reel" 1 && ! l "$E51 zboot.essai=051" 1' "C6 repère de trop, absent, double"
for x in zboot.veille=essai zboot.bt=on zboot.micro=on zboot.codec=on zboot.dvfs=on zboot.gov=on zboot.chg=afc; do chk "! l '$E51 $x' 1" "C7 $x"; done
chk '[ "$(grep -c "^controle_essai051 \"\$CMDLINE\" \"\$E51\" || exit 1" scripts/build-boot-b1lte.sh)" = 1 ]' "C8 contrôle appelé"
n1=$(grep -n '^E51=' scripts/build-boot-b1lte.sh | cut -d: -f1); n2=$(grep -n '^RO=' scripts/build-boot-b1lte.sh | cut -d: -f1)
chk '[ "$n1" -gt "$n2" ]' "C9 choix après toutes les options"

# D build-essai-051.sh : refus sans valeurs ; rien n'est construit
b() { env FLASH_I2C_HZ=1000000 HUB_SPI_HZ=1000000 BT_UART_HZ=1000000 CAM_I2C_HZ=1000000 KREL=7.3.7-ztos0.5-beyond1lte "$@" bash scripts/build-essai-051.sh 2>&1; }
for v in FLASH_I2C_HZ HUB_SPI_HZ BT_UART_HZ CAM_I2C_HZ; do for x in "" 0 INCONNU 400000001 01000000; do
	chk "b $v=$x | grep -q '^build-essai-051 : $v '" "D1 $v=$x"; done; done
chk 'b KREL= | grep -q "KREL" && b KREL=7.3.7 | grep -q "KREL"' "D2 KREL"
o=$(b)
if grep -q '^choix_repos()' scripts/build-boot-b1lte.sh && grep -q 'module_param(amps_kept' kernel/beyond1lte/son/snd-zrn-abox-b1lte.c; then
	chk 'grep -q "version 0.5)" <<<"$o" && grep -q "rien n.est construit" <<<"$o"' "D3 commande affichée"
else chk 'grep -q "pas encore fusionnée" <<<"$o"' "D3 branches manquantes refusées"; fi

# E le DT complet, toutes options actives (cpp et dtc, rien de construit), relu
# par les vrais contrôles de build-boot ; interruptions et broches sans doublon
KSRC=${KSRC:-$HOME/src/b1-build/linux-7.3.7}
if command -v dtc >/dev/null && command -v fdtput >/dev/null && [ -d "$KSRC/include/dt-bindings" ]; then
	d=$T/dt; mkdir -p "$d"; cp kernel/beyond1lte/exynos9820* "$d/"; H=100000000
	{ for f in usb muic touch keys decon ufs pcie gpu mem swreset peric; do echo "#include \"exynos9820-beyond1lte-$f.dtsi\""; done
	for x in "HUB_SPI_HZ hub" "FLASH_I2C_HZ flash" "CAM_I2C_HZ cam" "BT_UART_HZ bt"; do
		# 0.6 : les rails de la caméra avant, régulateurs du S2MPB02 ; CIS_CLK1
		# du socle (une horloge d'essai à sa place)
		[ "${x#* }" != cam ] || printf '/ { essai_cis: clock-essai-cis { compatible = "fixed-clock"; #clock-cells = <1>; clock-frequency = <26000000>; }; };\n#include "exynos9820-beyond1lte-cam-alims.dtsi"\n#include "exynos9820-beyond1lte-cam-avant-alims.dtsi"\n#define SOCLE_CIS_CLK1 &essai_cis 1\n'
		echo "#define ${x% *} $H"; [ "${x#* }" != bt ] || echo "#define BT_MAX_SPEED 3000000"
		echo "#include \"exynos9820-beyond1lte-${x#* }.dtsi\""; done
	echo '#include "exynos9820-beyond1lte-rtc.dtsi"'; } >> "$d/exynos9820-beyond1lte.dts"
	chk 'cpp -nostdinc -I"$d" -I"$KSRC/include" -I"$KSRC/scripts/dtc/include-prefixes" -undef -D__DTS__ -x assembler-with-cpp "$d/exynos9820-beyond1lte.dts" > "$d/pp" && dtc -q -I dts -O dtb -o "$d/t.dtb" "$d/pp"' "E1 DT complet compilé"
	for b in peric essai-capteurs cam bt rtc; do bloc $b scripts/build-boot-b1lte.sh; done > "$T/dtf"; . "$T/dtf"
	chk 'dtb_sans_cam "$d/t.dtb" "$d/s.dtb" 1 1 && controle_dtb_peric "$d/s.dtb" 1 1 1 1' "E2 PERIC"
	# BO=0 sur un DT qui porte le Bluetooth : refusé (bt-wake-pins, phandle de gpg2)
	chk '! controle_dtb_peric "$d/s.dtb" 1 1 1 0 2>/dev/null && dtb_sans_cam "$d/t.dtb" "$d/s0.dtb" 1 && ! controle_dtb_peric "$d/s0.dtb" 1 1 1 1 2>/dev/null' "E2 PERIC : le Bluetooth refusé avec BO=0, et BO=1 sans le phandle de gpg2 refusé"
	chk 'controle_dtb_hub "$d/t.dtb" 1 $H' "E3 hub"
	chk 'controle_dtb_flash "$d/t.dtb" 1 $H "buck2 ldo4 ldo8 ldo15 ldo5 ldo6 ldo13 ldo16"' "E4 flash (et les rails de la caméra avant)"
	chk 'controle_dtb_cam "$d/t.dtb" 1 $H' "E5 caméra"
	chk 'controle_dtb_bt "$d/t.dtb" 1 $H 3000000' "E6 Bluetooth"
	chk 'controle_dtb_rtc "$d/t.dtb" 1' "E7 RTC"
	dtc -q -I dtb -O dts "$d/t.dtb" > "$d/t.dts"
	# une broche, un seul usage (gpc0-4/5 et gpc1-5 : les deux états de la caméra) ;
	# gpio du hub, de la caméra et des touches : ni doublon, ni broche déjà prise
	P=$(grep -oE 'samsung,pins = .*' "$d/t.dts" | grep -oE 'gp[a-z][0-9]-[0-9]' | sort | uniq -d | paste -sd' ')
	chk '[ "$P" = "gpc0-4 gpc0-5 gpc1-5" ]' "E8 broches en double : $P"
	G=$(grep -ohE '&gp[a-z][0-9] [0-9]' "$d"/exynos9820-beyond1lte-{hub,cam,keys}.dtsi | tr -d '&' | tr ' ' -)
	chk '[ -z "$(sort <<<"$G" | uniq -d)" ]' "E9 gpio en double"
	# serial@10840000 : sous usi@108400c0 depuis 052-bluetooth (exynos9820-beyond1lte-bt.dtsi)
	I=$(for n in spi@10970000 i2c@10920000 i2c@10880000 usi@108400c0/serial@10840000 pinctrl@10430000 pinctrl@10830000; do fdtget -t u "$d/t.dtb" /soc@0/$n interrupts; done)
	chk '[ "$(wc -l <<<"$I")" = 6 ] && [ -z "$(sort <<<"$I" | uniq -d)" ]' "E10 interruptions"
	for x in $(awk '{print $2}' <<<"$I"); do chk "[ \"\$(grep -ohE 'GIC_SPI $x ' $d/*.dts* | wc -l)\" = 1 ]" "E10 SPI $x une seule fois dans tout le DT"; done
else echo "SAUTE E (dtc, fdtput ou $KSRC absents)"; fi
echo "== $NOK OK, $NKO KO"
[ "$NKO" = 0 ]
