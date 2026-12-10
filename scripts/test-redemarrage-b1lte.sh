#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-03
#
# test-redemarrage-b1lte.sh : test à vide du redémarrage (point 59,
# docs/etudes/etude-redemarrage.md, marche R0), sur le PC, sans téléphone ni noyau
# construit.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-redemarrage-b1lte.sh
# Il faut : bash, cpp, dtc et fdtget (device-tree-compiler), coreutils ; les
# en-têtes dt-bindings d'un arbre du noyau (LINUX, ~/src/linux-7.3.7 par
# défaut, lu seulement). Rien n'est construit dans cet arbre.
#
# Ce qui est rejoué TEL QUEL :
# - le bloc « redemarrage » de scripts/build-boot-b1lte.sh (choix_swreset,
#   controle_config_redemarrage, controle_dtb_redemarrage,
#   controle_scripts_redemarrage) ;
# - controle_redemarrage, du bloc « controles-couche » de layer.sh.
#
# Parties :
#   A  choix_swreset : vide (1, par défaut depuis la 0.4.4), 0, 1 acceptés ;
#      le reste refusé
#   B  DTB du profil root (mêmes dtsi que build-boot-b1lte.sh), SWRESET=0 et
#      1, et du profil rescue1 : compilés par cpp + dtc, acceptés par
#      controle_dtb_redemarrage ; un DTB SWRESET=0 refusé avec SW=1 et
#      inversement
#   C  pièges dans le DTS (une copie chaque fois) : mode-normal à la
#      recovery, simple-mfd absent, mode en plus, mode manquant, offset de
#      reboot-mode, SWRESET sur le mauvais bit ou registre, priorité,
#      second syscon-reboot, poweroff touché, regmap vers un autre nœud
#   D  chemins de redémarrage : la valeur d'INFORM3 qu'ils laissent, lue
#      dans le DTB comme le fait reboot-mode.c (l.75-116 : « normal » sans
#      argument, rien d'écrit si aucun mode-<argument>) ; les redémarrages
#      d'urgence (sysrq-b, panique, chien de garde) gardent la valeur
#      d'uniLoader (INFORM3 de build-boot-b1lte.sh)
#   E  controle_config_redemarrage sur une config faite pour l'essai, puis
#      sans SYSCON_REBOOT_MODE, en module, sans MAGIC_SYSRQ
#   F  controle_scripts_redemarrage sur les scripts de l'initramfs du dépôt,
#      puis sur l'ancien zthermal (reboot -f) et des pièges
#   G  controle_redemarrage sur une fausse racine faite de nos couches (comme
#      layer.sh), puis des pièges
#   H  câblage dans build-boot-b1lte.sh et layer.sh (appels présents)
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
BB=$SRC/scripts/build-boot-b1lte.sh
L=$SRC/devices/samsung-beyond1lte/layer.sh
K=$SRC/kernel/beyond1lte
DEV=$SRC/devices/samsung-beyond1lte
for c in cpp dtc fdtget; do command -v $c >/dev/null || { echo "$c introuvable" >&2; exit 1; }; done
[ -d "$LINUX/include/dt-bindings" ] || { echo "$LINUX/include/dt-bindings introuvable (LINUX=...)" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

sed -n '/^# >>> redemarrage$/,/^# <<< redemarrage$/p' "$BB" > "$T/rd.sh"
[ "$(grep -cE '^(choix_swreset|controle_config_redemarrage|controle_dtb_redemarrage|controle_scripts_redemarrage)\(\) \{$' "$T/rd.sh")" = 4 ] ||
	{ echo "extraction du bloc redemarrage ratée" >&2; exit 1; }
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/couche.sh"
grep -q '^controle_redemarrage() {$' "$T/couche.sh" || { echo "controle_redemarrage absent du bloc controles-couche" >&2; exit 1; }
# shellcheck disable=SC1091
. "$T/rd.sh"
# shellcheck disable=SC1091
. "$T/couche.sh"

OK=0 KO=0
ok() { echo "  OK   $1"; OK=$((OK + 1)); }
ko() { echo "  ECHEC $1"; KO=$((KO + 1)); }
vrai() { local t=$1; shift; if "$@" >/dev/null 2>&1; then ok "$t"; else ko "$t"; fi; }
faux() { local t=$1; shift; if "$@" >/dev/null 2>&1; then ko "$t"; else ok "$t"; fi; }
egal() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1"; echo "       attendu : [$2]"; echo "       obtenu  : [$3]"; fi; }

echo "A. choix_swreset"
egal "vide : 1 (SWRESET par défaut depuis la 0.4.4)" 1 "$(choix_swreset '')"
egal "0" 0 "$(choix_swreset 0)"
egal "1" 1 "$(choix_swreset 1)"
for v in 2 yes on 01 ' 1'; do faux "« $v » refusé" choix_swreset "$v"; done

# dts PROFIL SW DOSSIER : copie les sources du DT comme build-boot-b1lte.sh
# (l. « cp "$B1LTE/exynos9820.dtsi" ... », puis les #include du profil)
dts() {
	local p=$1 sw=$2 d=$3 f=$3/exynos9820-beyond1lte.dts
	mkdir -p "$d"
	cp "$K/exynos9820.dtsi" "$K/exynos9820-beyond1lte.dts" "$K"/exynos9820-beyond1lte-*.dtsi "$d/"
	printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$f"
	if [ "$p" = root ]; then
		printf '#include "exynos9820-beyond1lte-%s.dtsi"\n' touch keys decon ufs pcie gpu >> "$f"
		printf '\n#include "exynos9820-beyond1lte-mem.dtsi"\n' >> "$f"
	fi
	[ "$sw" = 0 ] || printf '#include "exynos9820-beyond1lte-swreset.dtsi"\n' >> "$f"
}
# dtb DOSSIER : cpp + dtc comme le noyau (dt-bindings de LINUX), DTB à côté
dtb() {
	cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I "$1" -I "$LINUX/include" \
		"$1/exynos9820-beyond1lte.dts" -o "$1/pre.dts" 2>"$1/cpp.log" &&
		dtc -q -I dts -O dtb -o "$1/b.dtb" "$1/pre.dts" 2>"$1/dtc.log"
}
# la ligne build-boot-b1lte.sh qui ajoute le dtsi de SWRESET, telle quelle
grep -qxF "[ \"\$SW\" = 0 ] || printf '#include \"exynos9820-beyond1lte-swreset.dtsi\"\\n' >> \"\$E/\$DTS\"" "$BB" ||
	{ echo "build-boot-b1lte.sh : ligne d'inclusion de swreset.dtsi changée ; mettre dts() à jour" >&2; exit 1; }

echo "B. DTB construits"
for c in root:0 root:1 rescue1:0 rescue1:1; do
	p=${c%:*} sw=${c#*:}
	dts "$p" "$sw" "$T/$p-$sw"
	if dtb "$T/$p-$sw"; then ok "$p, SWRESET=$sw : cpp + dtc"; else ko "$p, SWRESET=$sw : cpp + dtc"; cat "$T/$p-$sw"/*.log; continue; fi
	vrai "$p, SWRESET=$sw : accepté" controle_dtb_redemarrage "$T/$p-$sw/b.dtb" "$sw"
	faux "$p, SWRESET=$sw : refusé avec SW=$((1 - sw))" controle_dtb_redemarrage "$T/$p-$sw/b.dtb" "$((1 - sw))"
done
D0=$T/root-0/b.dtb D1=$T/root-1/b.dtb
P=/soc@0/system-controller@15860000
egal "PMU en simple-mfd" "samsung,exynos9820-pmu syscon simple-mfd" "$(fdtget -t s "$D0" $P compatible)"
egal "restart désactivé (SWRESET=0)" disabled "$(fdtget -t s "$D0" /restart status)"
egal "restart actif (SWRESET=1)" okay "$(fdtget -t s "$D1" /restart status)"
egal "reg du PMU : 0x15860000 (06-live.dts l.11517-11520)" "15860000 10000" "$(fdtget -t x "$D0" $P reg)"

echo "C. pièges dans le DTS"
# piege NOM SED [SW] : une copie du profil root, modifiée, doit être refusée
piege() {
	local d=$T/piege-$1
	dts root "${3:-0}" "$d"
	cp "$d/exynos9820-beyond1lte.dts" "$d/avant.dts"
	sed -i "$2" "$d/exynos9820-beyond1lte.dts"
	cmp -s "$d/exynos9820-beyond1lte.dts" "$d/avant.dts" && { ko "$1 : sed sans effet"; return; }
	if ! dtb "$d"; then ko "$1 : ne compile pas"; return; fi
	faux "$1 : refusé" controle_dtb_redemarrage "$d/b.dtb" "${3:-0}"
}
piege "mode-normal à la recovery" 's/mode-normal = <0x12345670>/mode-normal = <0x12345674>/'
piege "mode-system faux" 's/mode-system = <0x12345670>/mode-system = <0x12345672>/'
piege "simple-mfd absent" 's/"syscon", "simple-mfd";/"syscon";/'
piege "mode-bootloader en plus" 's/^\(\t*\)mode-download = <0x12345671>;.*/&\n\1mode-bootloader = <0x1234567d>;/'
piege "mode-download manquant" '/mode-download = /d'
piege "mask sur reboot-mode" 's/^\(\t*\)offset = <0x80c>;/&\n\1mask = <0xffff>;/'
piege "reboot-mode sur INFORM2" 's/offset = <0x80c>;/offset = <0x808>;/'
piege "SWRESET sur le bit 0" 's/mask = <0x2>;/mask = <0x1>;/' 1
piege "SWRESET sur le registre du 9810" 's/offset = <0x3a00>;/offset = <0x400>;/' 1
piege "priorité sur restart" 's/^\(\t*\)value = <0x2>;/&\n\1priority = <200>;/' 1
piege "restart actif sans SWRESET=1" '/restart: restart {/,/};/ s/^\t*status = "disabled";//'
piege "second syscon-reboot" 's#^\(\t*\)restart: restart {#\1restart2 { compatible = "syscon-reboot"; regmap = <\&pmu_system_controller>; offset = <0x3a00>; mask = <0x2>; value = <0x2>; status = "disabled"; };\n&#'
piege "poweroff touché" 's/mask = <0x100>;/mask = <0x101>;/'
piege "regmap de restart vers un autre nœud" '/restart: restart {/,/};/ s/regmap = <&pmu_system_controller>;/regmap = <\&sysreg_fsys1>;/'

echo "D. chemins de redémarrage : INFORM3 laissé"
U=$(sed -n 's/^INFORM3=\(0x[0-9a-f]*\)[[:space:]].*/\1/p' "$BB")
egal "uniLoader : INFORM3 de secours = recovery (inchangé)" 0x12345674 "$U"
# inform3 DTB ARG : « - » = redémarrage d'urgence (aucun notificateur) ;
# sinon mode-<ARG> (« normal » si vide) ; aucun mode : rien d'écrit, la
# valeur d'uniLoader reste. Comme get_reboot_mode_magic (reboot-mode.c).
inform3() {
	local v
	[ "$2" = - ] && { echo "$U"; return; }
	v=$(fdtget -t x "$1" $P/reboot-mode "mode-${2:-normal}" 2>/dev/null) && echo "0x$v" || echo "$U"
}
for d in "$D0" "$D1"; do
	n=${d%/b.dtb}; n=${n##*/}
	egal "$n : systemctl reboot (sans argument) → système" 0x12345670 "$(inform3 "$d" '')"
	egal "$n : --reboot-argument=system → système" 0x12345670 "$(inform3 "$d" system)"
	egal "$n : --reboot-argument=recovery → recovery" 0x12345674 "$(inform3 "$d" recovery)"
	egal "$n : --reboot-argument=download → Odin" 0x12345671 "$(inform3 "$d" download)"
	egal "$n : argument inconnu (« bootloader ») → rien d'écrit, recovery" 0x12345674 "$(inform3 "$d" bootloader)"
	egal "$n : extinction (notificateur sans argument) → système" 0x12345670 "$(inform3 "$d" '')"
done
# les arguments que passent réellement nos chemins d'erreur
a=$(sed -n 's/^RebootArgument=//p' "$DEV/overlay/etc/systemd/system/zufs-root.service")
egal "zufs-root : FailureAction=reboot-force" 1 "$(grep -cx 'FailureAction=reboot-force' "$DEV/overlay/etc/systemd/system/zufs-root.service")"
egal "zufs-root : RebootArgument=$a → recovery" 0x12345674 "$(inform3 "$D0" "$a")"
a=$(sed -n "s|^ExecStart=/bin/sh -c 'echo \([a-z]*\) > /run/systemd/reboot-param'\$|\1|p" "$DEV/overlay/etc/systemd/system/zreboot-b1lte.service")
egal "interrupteur de secours : reboot-param « $a » → recovery" 0x12345674 "$(inform3 "$D0" "$a")"
egal "zthermal : sysrq-b, sans notificateur → recovery" "1 0x12345674" \
	"$(grep -cx '		echo b > /proc/sysrq-trigger' "$K/zthermal.sh") $(inform3 "$D0" -)"
egal "deadman de l'initramfs, avant et après la bascule : sysrq-b → recovery" "2 0x12345674" \
	"$(grep -cE '^[[:space:]]*echo b > /?proc/sysrq-trigger 2>/dev/null$' "$K/initramfs/init") $(inform3 "$D0" -)"
egal "zboot.dump : sysrq-c (panique, puis chien de garde) → recovery" "1 0x12345674" \
	"$(grep -cE '^[[:space:]]*echo c > /proc/sysrq-trigger$' "$K/initramfs/init") $(inform3 "$D0" -)"

echo "E. options du noyau"
printf '%s\n' CONFIG_POWER_RESET=y CONFIG_POWER_RESET_SYSCON=y CONFIG_POWER_RESET_SYSCON_POWEROFF=y \
	CONFIG_SYSCON_REBOOT_MODE=y CONFIG_REBOOT_MODE=y CONFIG_MFD_SYSCON=y CONFIG_MAGIC_SYSRQ=y > "$T/config"
vrai "config complète acceptée" controle_config_redemarrage "$T/config"
sed '/SYSCON_REBOOT_MODE/d' "$T/config" > "$T/c1"; faux "sans SYSCON_REBOOT_MODE : refusé" controle_config_redemarrage "$T/c1"
sed 's/^CONFIG_SYSCON_REBOOT_MODE=y/CONFIG_SYSCON_REBOOT_MODE=m/' "$T/config" > "$T/c2"; faux "SYSCON_REBOOT_MODE=m : refusé" controle_config_redemarrage "$T/c2"
sed 's/^CONFIG_MAGIC_SYSRQ=y/# CONFIG_MAGIC_SYSRQ is not set/' "$T/config" > "$T/c3"; faux "sans MAGIC_SYSRQ : refusé" controle_config_redemarrage "$T/c3"
C=${CONFIG:-$HOME/src/b1-build/linux-7.3.7/out-b1/.config}
if [ -f "$C" ]; then vrai "dernière config construite ($C) acceptée" controle_config_redemarrage "$C"
else echo "  (pas de config construite : $C)"; fi

echo "F. scripts de l'initramfs"
vrai "init et kernel/beyond1lte/*.sh du dépôt acceptés" controle_scripts_redemarrage "$K/initramfs/init" "$K"/*.sh
# l'ancien zthermal (avant le 2026-12-03) : reboot -f au lieu de sysrq-b
sed 's#^\(\t*\)echo b > /proc/sysrq-trigger$#\1reboot -f#' "$K/zthermal.sh" > "$T/zthermal-ancien.sh"
cmp -s "$K/zthermal.sh" "$T/zthermal-ancien.sh" && { echo "ancien zthermal non reconstitué" >&2; exit 1; }
faux "ancien zthermal (reboot -f) refusé" controle_scripts_redemarrage "$T/zthermal-ancien.sh"
printf '#!/bin/sh\n# reboot dans un commentaire\necho b > /proc/sysrq-trigger\n' > "$T/s-ok"
vrai "reboot en commentaire seulement : accepté" controle_scripts_redemarrage "$T/s-ok"
printf '#!/bin/sh\n[ -e /x ] || reboot\n' > "$T/s1"; faux "« || reboot » refusé" controle_scripts_redemarrage "$T/s1"
printf '#!/bin/sh\nbusybox reboot -f\n' > "$T/s2"; faux "busybox reboot refusé" controle_scripts_redemarrage "$T/s2"
faux "fichier absent refusé" controle_scripts_redemarrage "$T/absent"

echo "G. couche : controle_redemarrage"
# fausse racine : nos deux couches et les outils z*, comme layer.sh
racine() {
	local r=$1 t
	mkdir -p "$r/usr/local/bin" "$r/usr/local/sbin" "$r/usr/bin" "$r/usr/local/lib/zboot/guards" "$r/etc/ztos"
	cp -a "$DEV/overlay/." "$DEV/overlay-son/." "$r/"
	for t in ztemp zbatt zthermal zcharge; do cp "$K/$t.sh" "$r/usr/local/bin/$t"; done
	cp "$K/zchg-b1lte.sh" "$r/usr/local/bin/zchg"; cp "$K/ztouch-b1lte.sh" "$r/usr/local/bin/ztouch"
	cp "$K/zsuper-b1lte.sh" "$r/usr/local/bin/zsuper"; cp "$K/zvendor-firmware-b1lte.sh" "$r/usr/local/sbin/zvendor-firmware"
	cp "$K/zacpm-b1lte.sh" "$r/usr/bin/zacpm-b1lte"; cp "$K/zufs-b1lte.sh" "$r/usr/bin/zufs"
	cp "$K/wdt-pet.sh" "$r/usr/local/lib/zboot/wdt-pet.sh"
	ln -sfT /usr/local/bin/zthermal "$r/usr/local/lib/zboot/guards/zthermal"
	mkdir -p "$r/etc/systemd/system/sysinit.target.wants"
	ln -sfT /etc/systemd/system/zreboot-b1lte.service "$r/etc/systemd/system/sysinit.target.wants/zreboot-b1lte.service"
}
# la ligne de layer.sh qui active l'interrupteur, telle quelle
grep -qx 'want sysinit.target zreboot-b1lte' "$L" || { echo "layer.sh : zreboot-b1lte non activé" >&2; exit 1; }
R=$T/r0; racine "$R"
vrai "nos couches : acceptées" controle_redemarrage "$R"
if [ -d "$HOME/src/omonullos-beyondx/os/overlay/usr/local" ]; then
	R=$T/rbx; racine "$R"; cp -a "$HOME/src/omonullos-beyondx/os/overlay/usr/local/." "$R/usr/local/"
	racine "$R"	# nos fichiers par-dessus, comme l'image
	vrai "avec /usr/local de beyondx b05e159 : acceptées" controle_redemarrage "$R"
fi
# cas CAS COMMANDE... : une racine neuve, modifiée par COMMANDE (dans $R)
cas() {
	local t=$1 attendu=$2; shift 2
	R=$T/cas; rm -rf "${R:?}"; racine "$R"
	(cd "$R" && eval "$*")
	if [ "$attendu" = oui ]; then vrai "$t" controle_redemarrage "$R"; else faux "$t" controle_redemarrage "$R"; fi
}
Z=etc/systemd/system
cas "zufs-root sans RebootArgument : refusé" non "sed -i '/^RebootArgument=recovery\$/d' $Z/zufs-root.service"
cas "zufs-root en RebootArgument=system : refusé" non "sed -i 's/^RebootArgument=recovery\$/RebootArgument=system/' $Z/zufs-root.service"
cas "/etc/ztos/reboot.recovery dans l'image : refusé" non "touch etc/ztos/reboot.recovery"
cas "interrupteur non activé : refusé" non "rm $Z/sysinit.target.wants/zreboot-b1lte.service"
cas "interrupteur absent : refusé" non "rm $Z/zreboot-b1lte.service"
cas "interrupteur en lien : refusé" non "mv $Z/zreboot-b1lte.service x.service && ln -s /x.service $Z/zreboot-b1lte.service"
cas "interrupteur qui écrit system : refusé" non "sed -i 's/echo recovery/echo system/' $Z/zreboot-b1lte.service"
cas "interrupteur sans condition : refusé" non "sed -i '/^ConditionPathExists=/d' $Z/zreboot-b1lte.service"
cas "interrupteur : commentaire ajouté, accepté" oui "sed -i '1i # un mot de plus' $Z/zreboot-b1lte.service"
cas "unité FailureAction=reboot sans argument : refusée" non "printf '[Service]\nExecStart=/bin/true\nFailureAction=reboot\n' > $Z/x.service"
cas "unité SuccessAction=reboot-force sans argument : refusée" non "printf '[Unit]\nSuccessAction=reboot-force\n[Service]\nExecStart=/bin/true\n' > $Z/x.service"
cas "unité StartLimitAction=reboot-immediate sans argument : refusée" non "printf '[Unit]\nStartLimitAction=reboot-immediate\n' > $Z/x.service"
cas "unité FailureAction=reboot + RebootArgument=recovery : acceptée" oui "printf '[Service]\nFailureAction=reboot\nRebootArgument=recovery\n' > $Z/x.service"
cas "unité FailureAction=poweroff : acceptée" oui "printf '[Service]\nFailureAction=poweroff\n' > $Z/x.service"
cas "unité JobTimeoutAction=reboot : refusée" non "printf '[Unit]\nJobTimeoutAction=reboot\nRebootArgument=recovery\n' > $Z/x.service"
cas "unité ExecStart=systemctl reboot : refusée" non "printf '[Service]\nExecStart=/usr/bin/systemctl reboot\n' > $Z/x.service"
cas "unité FailureAction=reboot en commentaire : acceptée" oui "printf '[Service]\n# FailureAction=reboot\n' > $Z/x.service"
cas "script : systemctl reboot : refusé" non "printf '#!/bin/sh\nsystemctl reboot\n' > usr/local/sbin/x"
cas "script : reboot -f : refusé" non "printf '#!/bin/sh\n[ -e /x ] || reboot -f\n' > usr/local/bin/x"
cas "ancien zthermal (reboot -f) : refusé" non "cp '$T/zthermal-ancien.sh' usr/local/bin/zthermal"
cas "zufs qui redémarre : refusé" non "echo 'reboot' >> usr/bin/zufs"
cas "dispatcher qui redémarre : refusé" non "mkdir -p etc/NetworkManager/dispatcher.d && printf '#!/bin/sh\nreboot\n' > etc/NetworkManager/dispatcher.d/90-x"
cas "script : --reboot-argument=recovery : accepté" oui "printf '#!/bin/sh\nsystemctl reboot --reboot-argument=recovery\n' > usr/local/sbin/x"
cas "script : sysrq-b : accepté" oui "printf '#!/bin/sh\necho b > /proc/sysrq-trigger\n' > usr/local/sbin/x"
cas "script : « reboot » en commentaire : accepté" oui "printf '#!/bin/sh\n  # puis reboot\ntrue\n' > usr/local/sbin/x"
cas "binaire contenant « reboot » : ignoré" oui "printf 'ELF\0\0systemctl reboot\0' > usr/local/bin/x"
cas "systemctl reboot hors des dossiers de la couche (/usr/lib) : ignoré" oui "mkdir -p usr/lib/systemd/system && printf '[Service]\nExecStart=systemctl reboot\n' > usr/lib/systemd/system/x.service"

echo "H. câblage"
for m in 'SW=$(choix_swreset "${SWRESET:-1}") || exit 1' \
	'controle_config_redemarrage $KOUT/.config || exit 1' \
	'controle_scripts_redemarrage "$B1LTE/initramfs/init" "$B1LTE"/*.sh || exit 1' \
	'DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_redemarrage "$DTB" "$SW" || exit 1'; do
	vrai "build-boot-b1lte.sh : ${m%% *}…" grep -qxF "$m" "$BB"
done
vrai "build-boot-b1lte.sh : INFORM3 d'uniLoader toujours passé au correctif" \
	grep -qxF 'python3 -I "$ROOT/scripts/uniloader-failsafe-b1lte.py" "$STAGE/board/samsung/board-beyond1lte.c" "$INFORM3"' "$BB"
vrai "layer.sh : controle_redemarrage appelé" grep -qx 'controle_redemarrage "$R" ||' "$L"

echo
echo "Bilan : $OK OK, $KO KO"
[ "$KO" = 0 ]
