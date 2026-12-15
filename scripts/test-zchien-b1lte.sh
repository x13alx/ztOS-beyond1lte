#!/bin/bash
# test-zchien-b1lte.sh : essai à vide du passage de main du chien de garde du
# SoC (devices/samsung-beyond1lte/overlay/usr/local/sbin/zchien-b1lte), 0.6,
# ligne 10, K2 (docs/versions/06-veille.md). Sur le PC, sans téléphone ; faux
# devmem, modprobe (lie le pilote) et busctl ; chaque appel noté dans « seq ».
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
# Lancement (WSL, racine du dépôt) : bash scripts/test-zchien-b1lte.sh
# Durée : quelques secondes.
#
#   C1 sans le témoin chien.on (même avec celui de la veille) : rien, code 0,
#      wdt-pet garde la main
#   C2 reel avec /run/zboot.chg-zchg : modprobe tmr_atboot=1 tmr_margin=30,
#      systemd 30 s, puis nopet, dans cet ordre ; code 0
#   C3 reel sans la marque de zchg : rien, code 1 (le service réessaie)
#   C4 dry, off, absent : wdt-pet relance aussi le chargeur : rien, code 2
#   C5 pas le chien de garde d'uniLoader : pas de modprobe, code 2
#   C6 modprobe en échec, ou pilote non lié : pas de nopet, code 2
#   C7 systemd refuse, ou annonce autre chose que 30 s : pas de nopet, code 2
#   C8 déjà fait (pilote lié et nopet) : rien, code 0 ; pilote lié sans
#      nopet (redémarrage du service) : systemd puis nopet, sans modprobe
#   C11 « etat » : lecture seule (aucune écriture, aucun modprobe), dit le
#      propriétaire ; code 3 si la boucle est arrêtée sans le noyau et systemd
#   C9 le service : témoin, réessai sur 1, pas sur 2 ; liste noire du pilote
#      dans un fichier à nous (zchien-b1lte.conf), sans ligne « options »
set -u
cd "$(dirname "$0")/.."
Z=devices/samsung-beyond1lte/overlay/usr/local/sbin/zchien-b1lte
U=devices/samsung-beyond1lte/overlay/etc/systemd/system
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
NOK=0 NKO=0
ok() { echo "  ok  $*"; NOK=$((NOK + 1)); }
ko() { echo "  KO  $*"; NKO=$((NKO + 1)); }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }

mkdir -p "$T/bin"
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
echo "D \$*" >> $T/seq
case \$((\$1)) in $((0x10050000))) cat $T/wtcon ;; $((0x10050004))) echo 0x00005cfd ;; esac
EOS
cat > "$T/bin/modprobe" <<EOS
#!/bin/sh
echo "M \$*" >> $T/seq
[ -e $T/modprobe.echec ] && exit 1
[ -e $T/pas-lie ] || mkdir -p $T/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog
EOS
cat > "$T/bin/busctl" <<EOS
#!/bin/sh
echo "B \$*" >> $T/seq
[ ! -e $T/busctl.echec ] || exit 1
case \$1 in get-property) cat $T/busctl.lu ;; esac
EOS
chmod +x "$T"/bin/*
sed -e "s#/var/lib/ztos/#$T/var/lib/ztos/#; s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/sys/bus#$T/sys/bus#" "$Z" > "$T/z.sh"

reset() {	# reset <cmdline> [témoin]
	rm -rf "${T:?}/run" "${T:?}/sys" "${T:?}/var" "$T"/*.echec "$T/pas-lie"
	mkdir -p "$T/run" "$T/var/lib/ztos"
	echo "console=tty0 $1" > "$T/cmdline"
	[ "${2-}" = - ] || : > "$T/var/lib/ztos/chien.on"
	echo 0x0000ff39 > "$T/wtcon"; echo "t 30000000" > "$T/busctl.lu"
	: > "$T/seq"; : > "$T/kmsg"
}
lance() { env PATH="$T/bin:$PATH" sh "$T/z.sh" "$@" > "$T/out" 2>&1; RC=$?; }
seql() { tr '\n' '|' < "$T/seq"; }
nopet() { [ -e "$T/run/zboot.nopet" ]; }

reset "zboot.chg=reel" -; : > "$T/run/zboot.chg-zchg"; lance
chk '[ $RC = 0 ] && [ ! -s "$T/seq" ] && ! nopet && grep -q "coupé" "$T/kmsg"' "C1 sans témoin : rien (code $RC)"
reset "zboot.chg=reel" -; : > "$T/run/zboot.chg-zchg"; echo legere > "$T/var/lib/ztos/veille.on"; lance
chk '[ $RC = 0 ] && [ ! -s "$T/seq" ] && ! nopet' "C1 témoin de la veille seul, sans chien.on : rien (code $RC)"

reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; lance
chk '[ $RC = 0 ] && [ "$(seql)" = "D 0x10050000 32|D 268763140 32|M s3c2410_wdt tmr_atboot=1 tmr_margin=30|D 0x10050000 32|B set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 30000000|B get-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec|" ] && nopet && grep -q "passage de main fait" "$T/kmsg"' "C2 reel, zchg en place : lecture WTCON/WTDAT, modprobe, systemd 30 s, nopet (code $RC ; $(seql | cut -c1-60)…)"

reset "zboot.chg=reel"; lance
chk '[ $RC = 1 ] && [ ! -s "$T/seq" ] && ! nopet' "C3 reel sans la marque de zchg : rien, code $RC"
for m in "zboot.chg=dry" "zboot.chg=off" ""; do
	reset "$m"; lance
	chk '[ $RC = 2 ] && [ ! -s "$T/seq" ] && ! nopet' "C4 ${m:-sans zboot.chg} : rien, code $RC"
done
reset "zboot.chg=on"; lance
chk '[ $RC = 0 ] && nopet' "C4 zboot.chg=on : passage fait (code $RC)"

reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; echo 0x00000000 > "$T/wtcon"; lance
chk '[ $RC = 2 ] && ! grep -q "^M" "$T/seq" && ! nopet' "C5 pas celui d'uniLoader : pas de modprobe, code $RC"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; : > "$T/modprobe.echec"; lance
chk '[ $RC = 2 ] && ! grep -q "^B" "$T/seq" && ! nopet' "C6 modprobe en échec : ni systemd ni nopet, code $RC"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; : > "$T/pas-lie"; lance
chk '[ $RC = 2 ] && ! grep -q "^B" "$T/seq" && ! nopet && grep -q "pas lié" "$T/kmsg"' "C6 chargé mais pas lié : ni systemd ni nopet, code $RC"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; : > "$T/busctl.echec"; lance
chk '[ $RC = 2 ] && ! nopet' "C7 systemd refuse : pas de nopet, code $RC"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; echo "t 0" > "$T/busctl.lu"; lance
chk '[ $RC = 2 ] && ! nopet && grep -q "au lieu de 30 s" "$T/kmsg"' "C7 systemd annonce 0 au lieu de 30 s : pas de nopet, code $RC"

reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; mkdir -p "$T/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog"; : > "$T/run/zboot.nopet"; lance
chk '[ $RC = 0 ] && [ ! -s "$T/seq" ]' "C8 déjà fait : rien (code $RC)"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; mkdir -p "$T/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog"; lance
chk '[ $RC = 0 ] && [ "$(seql | cut -c1-5)" = "B set" ] && ! grep -q "^M\|^D" "$T/seq" && nopet' "C8 pilote déjà lié, sans nopet : systemd puis nopet, sans modprobe"

# C11 etat : avant, après, passage arrêté en route, incohérent ; jamais d'écriture
reset "zboot.chg=reel"; echo "t 0" > "$T/busctl.lu"; lance etat
chk '[ $RC = 0 ] && grep -q "propriétaire : wdt-pet" "$T/out" && grep -q "WTCON : 0x0000ff39 ; WTDAT : 0x00005cfd" "$T/out" && ! grep -q "^M\|set-property" "$T/seq" && ! nopet && [ ! -s "$T/kmsg" ]' "C11 etat avant le passage : wdt-pet, rien d'écrit (code $RC)"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; lance; lance etat
chk '[ $RC = 0 ] && grep -q "propriétaire : le noyau et systemd (30 s)" "$T/out" && grep -q "lié à 10050000.watchdog : oui" "$T/out"' "C11 etat après le passage : le noyau et systemd (code $RC)"
reset "zboot.chg=reel"; : > "$T/run/zboot.chg-zchg"; : > "$T/busctl.echec"; lance; rm "$T/busctl.echec"; echo "t 0" > "$T/busctl.lu"; lance etat
chk '[ $RC = 3 ] && grep -q "PASSAGE EN COURS OU ARRÊTÉ EN ROUTE" "$T/out" && ! nopet' "C11 etat, systemd n'a pas pris : dit, code $RC"
reset "zboot.chg=reel"; : > "$T/run/zboot.nopet"; echo "t 0" > "$T/busctl.lu"; lance etat
chk '[ $RC = 3 ] && grep -q "INCOHÉRENT" "$T/out"' "C11 etat, boucle arrêtée sans pilote : incohérent, code $RC"
reset "zboot.chg=reel"; lance autre
chk '[ $RC = 64 ] && [ ! -s "$T/seq" ] && ! nopet' "C11 argument inconnu : refus, rien de fait (code $RC)"

s=$U/zchien-b1lte.service v=$U/zveille-b1lte.service
chk 'grep -qx "ConditionPathExists=/var/lib/ztos/chien.on" "$s" && grep -qx "Restart=on-failure" "$s" && grep -qx "RestartPreventExitStatus=2" "$s" && grep -qx "ExecStart=/usr/local/sbin/zchien-b1lte" "$s" && grep -q "^After=.*zchg-b1lte.service" "$s"' "C9 zchien-b1lte.service : témoin, réessai sur 1 seulement, après zchg"
[ ! -e "$v" ] || chk 'grep -qx "ConditionPathExists=/var/lib/ztos/veille.on" "$v" && grep -qx "After=zchien-b1lte.service zenergie-b1lte.service" "$v" && grep -qx "ExecStart=/usr/local/sbin/zveille" "$v"' "C9 zveille-b1lte.service : témoin, après zchien"
m=devices/samsung-beyond1lte/overlay/etc/modprobe.d/zchien-b1lte.conf
chk 'sh -n "$Z" && [ "$(grep -v "^#" "$m")" = "blacklist s3c2410_wdt" ]' "C9 syntaxe ; s3c2410_wdt sur liste noire (zchien-b1lte.conf), rien d'autre dans ce fichier"
chk '! grep -rlE "^[[:space:]]*(options|install|alias)[[:space:]]+s3c2410[_-]wdt" devices/samsung-beyond1lte/overlay/etc/modprobe.d devices/samsung-beyond1lte/overlay/etc/modules-load.d 2>/dev/null | grep -q .' "C9 aucune ligne options, install ou alias pour s3c2410_wdt dans la surcouche"

# C10 le correctif du pilote et le nœud de l'arbre
P=scripts/patch-wdt-exynos9820.py A=kernel/beyond1lte/exynos9820-beyond1lte-chien.dtsi
chk 'grep -q "\.mask_reset_reg = 0x1244," "$P" && grep -q "\.mask_bit = 2," "$P" && grep -q "\.mask_reset_inv = true," "$P" && grep -q "\.rst_stat_bit = 24," "$P" && ! grep -q "QUIRK_HAS_PMU_CNT_EN\|cnt_en" "$P"' "C10 correctif : 0x1244 bit 2 inversé, RST_STAT bit 24, pas de bit de compteur (valeurs de Samsung et de B0)"
chk 'grep -q "compatible = \"samsung,exynos9820-wdt\";" "$A" && grep -q "reg = <0x10050000 0x100>;" "$A" && grep -q "interrupts = <GIC_SPI 0x1d0 IRQ_TYPE_LEVEL_HIGH>;" "$A" && grep -q "timeout-sec = <30>;" "$A" && grep -q "samsung,syscon-phandle = <&pmu_system_controller>;" "$A"' "C10 nœud : compatible, 0x10050000, SPI 0x1d0 (464), 30 s, PMU"
if command -v python3 > /dev/null; then
	mkdir -p "$T/k/drivers/watchdog"
	cat > "$T/k/drivers/watchdog/s3c2410_wdt.c" <<'EOK'
static const struct s3c2410_wdt_variant drv_data_exynos990_cl0 = {
};
static const struct of_device_id s3c2410_wdt_match[] = {
	{ .compatible = "samsung,exynos990-wdt",
	  .data = &drv_data_exynos990_cl0 },
};
EOK
	python3 -I "$P" "$T/k" && cp "$T/k/drivers/watchdog/s3c2410_wdt.c" "$T/k1.c" && python3 -I "$P" "$T/k" && cmp -s "$T/k1.c" "$T/k/drivers/watchdog/s3c2410_wdt.c"
	chk '[ $? = 0 ] && [ "$(grep -c "drv_data_exynos9820_cl0_zt" "$T/k1.c")" = 2 ] && grep -q "samsung,exynos9820-wdt" "$T/k1.c"' "C10 correctif appliqué une fois, sans effet la deuxième"
	echo "autre" > "$T/k/drivers/watchdog/s3c2410_wdt.c"; python3 -I "$P" "$T/k" 2> /dev/null
	chk '[ $? != 0 ]' "C10 pilote pas comme attendu : le correctif refuse"
fi

echo
if [ "$NKO" = 0 ]; then echo "TOUT OK ($NOK contrôles)"; else echo "$NKO KO, $NOK OK"; exit 1; fi
