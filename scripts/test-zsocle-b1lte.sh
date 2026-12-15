#!/bin/bash
# test-zsocle-b1lte.sh : essai à vide de zsocle-b1lte (docs/versions/
# 06-socle.md, section 12). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-12. Rien sur le téléphone : dossiers temporaires,
# faux modprobe qui note ses appels et, pour acpm_protocol, crée le lien de
# l'appareil dans un faux /sys (sauf FAUX_LIEN=0).
#
#   bash scripts/test-zsocle-b1lte.sh
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$R/devices/samsung-beyond1lte/overlay/usr/local/sbin/zsocle-b1lte
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

cat > "$T/modprobe" <<EOF
#!/bin/sh
echo "\$*" >> "$T/mp.log"
[ "\${FAUX_ECHEC:-}" = "\$1" ] && exit 1
if [ "\$1" = acpm_protocol ] && [ "\${FAUX_LIEN:-1}" = 1 ]; then
	mkdir -p "$T/sys/bus/platform/drivers/exynos-acpm-protocol"
	ln -s ../../../../devices/firmware:power-management "$T/sys/bus/platform/drivers/exynos-acpm-protocol/firmware:power-management"
fi
# pièce pmic : sec_acpm et les sorties se lient (sauf FAUX_LIEN_PMIC=0)
# pièce cmu : zt_cis_exynos9820 se lie à CMU_CMU
[ "\$1" = zt_cis_exynos9820 ] && mkdir -p "$T/sys/bus/platform/drivers/zt-cis-exynos9820" &&
	ln -s ../../../../devices/1a240000.clock-controller "$T/sys/bus/platform/drivers/zt-cis-exynos9820/1a240000.clock-controller"
# pièce rtc : rtc_s5m (intégré) se lie à la cellule de sec_acpm (sauf FAUX_LIEN_RTC=0)
[ "\$1" = rtc_s5m ] && [ "\${FAUX_LIEN_RTC:-1}" = 1 ] && mkdir -p "$T/sys/bus/platform/drivers/s5m-rtc" &&
	ln -s ../../../../devices/s2mps19-rtc.1.auto "$T/sys/bus/platform/drivers/s5m-rtc/s2mps19-rtc.1.auto"
case "\$1:\${FAUX_LIEN_PMIC:-1}" in
sec_acpm:1) d=sec-pmic-acpm; a=firmware:power-management:pmic ;;
s2mps19_ztos_regulator:1) d=s2mps19-ztos-regulator; a=s2mps19-regulator.0.auto ;;
zt_cpufreq_exynos9820:1) d=zt-cpufreq-exynos9820; a=firmware:power-management:dvfs ;;
zt_g3d_exynos9820:1) d=zt-g3d-exynos9820; a=firmware:power-management:g3d ;;
*) d= ;;
esac
if [ -n "\$d" ]; then
	mkdir -p "$T/sys/bus/platform/drivers/\$d"
	ln -s ../../../../devices/\$a "$T/sys/bus/platform/drivers/\$d/\$a"
fi
exit 0
EOF
chmod +x "$T/modprobe"

neuf() { rm -rf -- "${T:?}/var" "${T:?}/run" "${T:?}/sys"; mkdir -p "$T/var" "$T/run" "$T/sys"; : > "$T/mp.log"; }
lance() {	# lance ARGS… : sortie dans $T/out, code dans RC
	env ZSOCLE_DIR="$T/var" ZSOCLE_RUN="$T/run" ZSOCLE_SYS="$T/sys" ZSOCLE_MODPROBE="$T/modprobe" ZSOCLE_PAS=0.01 \
		dash "$S" "$@" > "$T/out" 2>&1
	RC=$?
}
voit() { grep -qF -- "$1" "$T/out"; }
rien_charge() { [ ! -s "$T/mp.log" ] && [ ! -e "$T/run/zsocle-b1lte/acpm" ] && [ ! -d "$T/run/zacpm-b1lte.lock" ]; }

# 1. sans témoin : rien
neuf; lance charger
[ $RC = 0 ] && voit "socle eteint" && rien_charge && grep -qx 'etat=eteint' "$T/run/zsocle-b1lte/etat" &&
	ok "sans témoin : rien chargé, ni marque ni verrou, etat=eteint" || ko "sans témoin : code $RC"

# 2. témoin vide = toutes les pièces, toutes écrites depuis S5 et S6 : tout
# est chargé (chemin complet : 5 à 8)

# 3. acpm seul : refus (un seul propriétaire, tous les usages ensemble)
neuf; echo acpm > "$T/var/socle.on"; lance charger
[ $RC = 2 ] && voit "« cmu » manque" && rien_charge && ok "acpm seul : refus, rien chargé" || ko "acpm seul : code $RC $(cat "$T/out")"

# 4. pièce inconnue : refus
neuf; echo "acpm pmic rtc dvfs gpu" > "$T/var/socle.on"; lance charger
[ $RC = 2 ] && voit "piece inconnue « gpu »" && rien_charge && ok "pièce inconnue : refus" || ko "pièce inconnue : code $RC"

# 5 à 8 : le chemin complet, avec les vrais modules de chaque pièce
grep -q '^	dvfs) echo "zt_cpufreq_exynos9820 zt_g3d_exynos9820" ;;' "$S" && grep -q '^	dvfs) lie zt-cpufreq-exynos9820 && lie zt-g3d-exynos9820 ;;' "$S" &&
	ok "dvfs : zt_cpufreq_exynos9820 puis zt_g3d_exynos9820, en place quand les deux pilotes sont liés" || ko "dvfs : module"
grep -q '^	pmic) echo "sec_acpm s2mps19_ztos_regulator" ;;' "$S" && ok "pmic : sec_acpm puis s2mps19_ztos_regulator" || ko "pmic : modules"
grep -q '^	cmu) echo zt_cis_exynos9820 ;;' "$S" && grep -q '^	cmu) lie zt-cis-exynos9820 ;;' "$S" &&
	ok "cmu : zt_cis_exynos9820, en place quand son pilote est lié" || ko "cmu : module"
grep -q '^	rtc) echo rtc_s5m ;;' "$S" && grep -q '^	rtc) lie s5m-rtc ;;' "$S" &&
	ok "rtc : rtc_s5m (intégré), en place quand s5m-rtc est lié à la cellule" || ko "rtc : module"

neuf; : > "$T/var/socle.on"; lance charger
[ $RC = 0 ] && [ "$(tr '\n' ' ' < "$T/mp.log")" = "exynos_mailbox acpm_protocol zt_cis_exynos9820 sec_acpm s2mps19_ztos_regulator rtc_s5m zt_cpufreq_exynos9820 zt_g3d_exynos9820 " ] &&
	ok "témoin vide = complet : modules dans l'ordre (boîte aux lettres, ACPM, horloges des capteurs, pmic, rtc, dvfs)" || ko "complet : code $RC, $(tr '\n' ' ' < "$T/mp.log")"
[ -e "$T/run/zsocle-b1lte/acpm" ] && [ -d "$T/run/zacpm-b1lte.lock" ] && grep -qx 'etat=marche' "$T/run/zsocle-b1lte/etat" &&
	ok "complet : marque posée, verrou de zacpm gardé, etat=marche" || ko "complet : marque ou verrou"
lance etat
voit "acpm=noyau" && ok "etat : acpm=noyau" || ko "etat : $(cat "$T/out")"

# zacpm-b1lte refuse pendant ce temps (vrai script, /run redirigé)
sed -e "s#/run/#$T/run/#g; s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#" "$R/kernel/beyond1lte/zacpm-b1lte.sh" > "$T/zacpm.sh"
echo console=tty0 > "$T/cmdline"
dash "$T/zacpm.sh" touch on > "$T/out" 2>&1; rc=$?
[ $rc = 5 ] && voit "ACPM tenue par le noyau" && ok "zacpm-b1lte touch on pendant le socle : code 5" || ko "zacpm-b1lte : code $rc $(cat "$T/out")"
# sans la marque, le seul lien de l'appareil (nom réel, sans point) suffit ;
# le seul lien « module » ne suffit pas
sed -e "s#/sys/bus/#$T/sys/bus/#g" "$T/zacpm.sh" > "$T/zacpm2.sh"
rm -f "$T/run/zsocle-b1lte/acpm"; rmdir "$T/run/zacpm-b1lte.lock"
dash "$T/zacpm2.sh" touch on > "$T/out" 2>&1; rc=$?
[ $rc = 5 ] && ok "zacpm-b1lte : lien firmware:power-management seul : code 5" || ko "lien seul : code $rc"
rm -f "$T/sys/bus/platform/drivers/exynos-acpm-protocol/firmware:power-management"
ln -s ../../../../module/acpm_protocol "$T/sys/bus/platform/drivers/exynos-acpm-protocol/module"
dash "$T/zacpm2.sh" touch on > "$T/out" 2>&1; rc=$?
[ $rc = 0 ] && ok "zacpm-b1lte : lien « module » seul : pas de refus" || ko "lien module : code $rc"

# 5 bis. fréquences : simulation par défaut, dite ; écriture avec le sous-témoin
neuf; : > "$T/var/socle.on"; lance charger
[ $RC = 0 ] && voit "ATTENTION : frequences en simulation" && grep -qx 'dvfs=simulation' "$T/run/zsocle-b1lte/etat" &&
	grep -qx 'zt_cpufreq_exynos9820' "$T/mp.log" && ! grep -q 'ecrire=1' "$T/mp.log" &&
	ok "sans socle-ecrire.on : ecrire=0, avertissement, dvfs=simulation" || ko "simulation : code $RC $(tr '\n' ' ' < "$T/mp.log")"
neuf; : > "$T/var/socle.on"; : > "$T/var/socle-ecrire.on"; lance charger
[ $RC = 0 ] && ! voit "ATTENTION" && grep -qx 'dvfs=ecrire' "$T/run/zsocle-b1lte/etat" &&
	grep -qx 'zt_cpufreq_exynos9820 ecrire=1' "$T/mp.log" && grep -qx 'zt_g3d_exynos9820 ecrire=1' "$T/mp.log" &&
	[ "$(grep -c 'ecrire=1' "$T/mp.log")" = 2 ] &&
	ok "avec socle-ecrire.on : les deux pilotes de frequence en ecrire=1, eux seuls" || ko "ecriture : code $RC $(tr '\n' ' ' < "$T/mp.log")"

# 6. le noyau ne prend pas l'ACPM : tout est rendu
neuf; : > "$T/var/socle.on"; FAUX_LIEN=0 lance charger
[ $RC = 1 ] && voit "piece acpm : pilote lie a aucun appareil" && ! [ -e "$T/run/zsocle-b1lte/acpm" ] && ! [ -d "$T/run/zacpm-b1lte.lock" ] &&
	grep -q -- '-r acpm_protocol' "$T/mp.log" && ! grep -q -- '-r exynos_mailbox' "$T/mp.log" && voit "exynos_mailbox reste lie" &&
	! grep -q sec_acpm "$T/mp.log" &&
	ok "ACPM non liée : acpm_protocol retiré, exynos_mailbox laissé lié (horloge), marque et verrou rendus, pmic jamais chargé" || ko "ACPM non liée : code $RC $(tr '\n' ' ' < "$T/mp.log")"

# 6 bis. le PMIC ne se lie pas (sec-acpm ou les sorties) : tout est rendu
neuf; : > "$T/var/socle.on"; FAUX_LIEN_PMIC=0 lance charger
[ $RC = 1 ] && voit "piece pmic : pilote lie a aucun appareil" && grep -qx 'piece=pmic' "$T/run/zsocle-b1lte/etat" &&
	! [ -e "$T/run/zsocle-b1lte/acpm" ] && ! [ -d "$T/run/zacpm-b1lte.lock" ] &&
	[ "$(grep -- '^-r' "$T/mp.log" | tr '
' ' ')" = "-r s2mps19_ztos_regulator -r sec_acpm -r zt_cis_exynos9820 -r acpm_protocol " ] && ! grep -q rtc_s5m "$T/mp.log" &&
	ok "PMIC non lié : sorties, sec_acpm, acpm_protocol retirés dans l'ordre inverse, exynos_mailbox gardé, rtc jamais chargé" || ko "PMIC non lié : code $RC $(tr '
' ' ' < "$T/mp.log")"

# 7. un module qui échoue : tout est rendu
neuf; : > "$T/var/socle.on"; FAUX_ECHEC=rtc_s5m lance charger
[ $RC = 1 ] && grep -qx 'module=rtc_s5m' "$T/run/zsocle-b1lte/etat" && ! [ -d "$T/run/zacpm-b1lte.lock" ] &&
	grep -q -- '-r s2mps19_ztos_regulator' "$T/mp.log" && grep -q -- '-r sec_acpm' "$T/mp.log" && ! grep -q zt_cpufreq "$T/mp.log" && ! grep -q -- '-r exynos_mailbox' "$T/mp.log" &&
	ok "échec de rtc : retour à zacpm-b1lte, dvfs jamais chargé" || ko "échec rtc : code $RC etat=$(tr "
" " " < "$T/run/zsocle-b1lte/etat") verrou=$([ -d "$T/run/zacpm-b1lte.lock" ] && echo oui) $(tr '\n' ' ' < "$T/mp.log")"

# 7 bis. la RTC ne se lie pas (RTC qui a perdu l'alimentation, refusée par
# rtc-s5m) : tout est rendu, dvfs jamais chargé, rtc_s5m (intégré) pas retiré
neuf; : > "$T/var/socle.on"; FAUX_LIEN_RTC=0 lance charger
[ $RC = 1 ] && grep -qx 'piece=rtc' "$T/run/zsocle-b1lte/etat" && ! [ -d "$T/run/zacpm-b1lte.lock" ] && ! [ -e "$T/run/zsocle-b1lte/acpm" ] &&
	[ "$(grep -- '^-r' "$T/mp.log" | tr '\n' ' ')" = "-r rtc_s5m -r s2mps19_ztos_regulator -r sec_acpm -r zt_cis_exynos9820 -r acpm_protocol " ] && ! grep -q zt_cpufreq "$T/mp.log" &&
	ok "RTC non liée : retour à zacpm-b1lte, dvfs jamais chargé" || ko "RTC non liée : code $RC $(tr '\n' ' ' < "$T/mp.log")"

# 8. verrou de zacpm tenu par un autre : refus sans rien charger
neuf; : > "$T/var/socle.on"; mkdir "$T/run/zacpm-b1lte.lock"; lance charger
[ $RC = 1 ] && voit "verrou de zacpm-b1lte tenu" && [ ! -s "$T/mp.log" ] && [ ! -e "$T/run/zsocle-b1lte/acpm" ] &&
	ok "verrou tenu par zacpm-b1lte : rien chargé" || ko "verrou tenu : code $RC"

# 9. liste noire et unité
C=$R/devices/samsung-beyond1lte/overlay/etc/modprobe.d/zsocle-b1lte.conf
grep -qx 'blacklist exynos_mailbox' "$C" && grep -qx 'blacklist acpm_protocol' "$C" && grep -qx 'blacklist sec_acpm' "$C" && grep -qx 'blacklist s2mps19_ztos_regulator' "$C" && ! grep -q '^options\|^install' "$C" &&
	ok "liste noire : exynos_mailbox, acpm_protocol, sec_acpm, s2mps19_ztos_regulator ; ni options ni install" || ko "liste noire"
U=$R/devices/samsung-beyond1lte/overlay/etc/systemd/system/zsocle-b1lte.service
grep -q '^Before=.*ztouch.service.*zclock-b1lte.service.*zgov-b1lte.service' "$U" && grep -q '^RequiresMountsFor=/var/lib/ztos' "$U" && ! grep -q '^\[Install\]' "$U" &&
	ok "unité : avant ztouch, zclock, zgov ; /var/lib/ztos monté ; pas d'[Install]" || ko "unité"
dash -n "$S" && ok "dash -n" || ko "dash -n"

echo "test-zsocle-b1lte : $OK OK, $KO KO"
[ "$KO" = 0 ]
