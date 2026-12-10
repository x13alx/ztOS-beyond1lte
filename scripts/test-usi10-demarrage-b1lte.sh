#!/bin/bash
# test-usi10-demarrage-b1lte : essai à vide (quelques secondes) de flash_i2c()
# de kernel/beyond1lte/pre-usb.sh : SW_CONF de l'USI10 et USI_CON de
# hsi2c@10920000 posés à l'initramfs, avant le pilote du bus (ztOS 0.5.1).
# Le vrai code, extrait tel quel, contre un faux devmem qui tient les
# registres et consigne chaque accès. Rien de matériel, sans root.
#
#   scripts/test-usi10-demarrage-b1lte.sh
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PU=$SRC/kernel/beyond1lte/pre-usb.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-usi10.XXXXXX"); trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
chk() { if eval "$2"; then NOK=$((NOK + 1)); echo "OK $1"; else NKO=$((NKO + 1)); echo "KO $1"; cat "$T/acces" "$T/log" 2>/dev/null | head -20; fi; }
mkdir -p "$T/bin"
cat > "$T/bin/devmem" <<'EOF'
#!/bin/sh
# devmem ADRESSE 32 [VALEUR] ; registres dans $T/regs (ADRESSE=VALEUR) ; $T/fige : les écritures n'ont pas d'effet
if [ $# = 3 ]; then
	echo "W $1 $3" >> "$T/acces"
	[ -e "$T/fige" ] || echo "$1=$3" >> "$T/regs"
else
	echo "R $1" >> "$T/acces"
	v=$(sed -n "s/^$1=//p" "$T/regs" | tail -n 1)
	[ "$v" = illisible ] && exit 1
	printf '0x%08X\n' "${v:-0}"
fi
EOF
chmod +x "$T/bin/devmem"
sed -n '/^# >>> usi10$/,/^# <<< usi10$/p' "$PU" > "$T/f.sh"
sed -n '/^gate_on() {$/,/^}$/p;/^rd() {/,/^}$/p' "$PU" > "$T/outils.sh"
chk "extrait : flash_i2c, rd et gate_on tels quels ; dash l'accepte" 'grep -q "^flash_i2c() {" "$T/f.sh" && grep -q "^rd() {" "$T/outils.sh" && grep -q "^gate_on() {" "$T/outils.sh" && dash -n "$T/f.sh" && dash -n "$PU"'
# lance REGISTRES... : état de S-Boot donné, nœud présent sauf $T/sans-noeud, ligne de commande dans $T/proc/cmdline
lance() {
	rm -rf "$T/proc"; mkdir -p "$T/proc"; : > "$T/acces"; : > "$T/log"; printf '%s\n' "$@" > "$T/regs"
	[ -e "$T/sans-noeud" ] || mkdir -p "$T/proc/device-tree/soc@0/i2c@10920000"
	echo "console=tty0 zboot.wdt=pet ${CMD:-}" > "$T/proc/cmdline"
	T=$T PATH=$T/bin:$PATH ZBOOT_PROC=$T/proc dash -c 'log() { echo "$*" >> "$T/log"; }; pm() { :; }; . "$T/outils.sh"; . "$T/f.sh"; flash_i2c' ; RC=$?
}
ecr() { grep '^W' "$T/acces" | tr '\n' ',' ; }
PORTES="0x10802094=0x200000 0x108020ec=0x200000 0x108020e8=0x200000"
lance $PORTES 0x10821038=0 0x109200c4=1
chk "état de S-Boot (SW_CONF 0, USI_CON 1) : SW_CONF <- 4 puis USI_CON <- 0, dans cet ordre, relus, dit au journal" '[ $RC = 0 ] && [ "$(ecr)" = "W 0x10821038 4,W 0x109200c4 0," ] && grep -q "usi10: I2C, out of reset" "$T/log" && [ "$(grep -c "sw_conf\|usi_con" "$T/log")" = 4 ]'
chk "seulement ces deux adresses écrites ; ni gph0, ni gpp6, ni USI16" '! grep "^W" "$T/acces" | grep -qv "0x10821038\|0x109200c4" && ! grep -q "0x10821048\|0x109700c4\|0x108300" "$T/acces"'
lance $PORTES 0x10821038=4 0x109200c4=0
chk "déjà posé : rien d écrit" '[ $RC = 0 ] && [ -z "$(ecr)" ] && grep -q "already I2C" "$T/log"'
CMD="zboot.usi10=off" lance $PORTES 0x10821038=0 0x109200c4=1
chk "zboot.usi10=off : rien lu ni écrit, dit au journal" '[ $RC = 0 ] && [ ! -s "$T/acces" ] && grep -q "zboot.usi10=off" "$T/log"'
touch "$T/sans-noeud"; lance $PORTES 0x10821038=0 0x109200c4=1; rm "$T/sans-noeud"
chk "BOOT sans le nœud i2c@10920000 (celui d aujourd hui) : rien lu ni écrit" '[ $RC = 0 ] && [ ! -s "$T/acces" ]'
lance 0x10802094=0x200000 0x108020ec=0x100000 0x108020e8=0x200000 0x10821038=0 0x109200c4=1
chk "une porte fermée : rien d écrit, SW_CONF et USI_CON pas même lus" '[ $RC = 1 ] && [ -z "$(ecr)" ] && ! grep -q "0x10821038\|0x109200c4" "$T/acces" && grep -q "gate is off" "$T/log"'
lance $PORTES 0x10821038=2 0x109200c4=1
chk "SW_CONF déjà dans un autre mode (2) : rien d écrit" '[ $RC = 1 ] && [ -z "$(ecr)" ] && grep -q "neither 0 nor I2C" "$T/log"'
touch "$T/fige"; lance $PORTES 0x10821038=0 0x109200c4=1; rm "$T/fige"
chk "écriture sans effet (relu 0) : arrêt, USI_CON pas touché" '[ $RC = 1 ] && [ "$(ecr)" = "W 0x10821038 4," ] && grep -q "read back .*not 4" "$T/log"'
lance $PORTES 0x10821038=illisible
chk "SW_CONF illisible : rien d écrit" '[ $RC = 1 ] && [ -z "$(ecr)" ]'
chk "appelé dans muic() après touch_i2c, avant insmod i2c-exynos5.ko" '[ "$(sed -n "/^muic() {/,/^}/p" "$PU" | grep -n "^	flash_i2c$\|insmod /lib/modules/zboot/i2c-exynos5.ko" | head -n 2 | cut -d: -f2- | tr -d "\t" | cut -c1-9 | tr "\n" ",")" = "flash_i2c,if ! insm," ]'
echo "== $NOK OK, $NKO KO (test-usi10-demarrage-b1lte)"
[ $NKO = 0 ]
