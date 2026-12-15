#!/bin/bash
# test-zrepos-zrtc-b1lte : essai à vide (< 30 s) des lanceurs du repos et de la
# RTC (devices/samsung-beyond1lte/overlay/usr/local/sbin/zrepos-b1lte et
# zrtc-b1lte), de leurs unités et de controle_repos, controle_rtc et
# controle_marche (layer.sh). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-07, ztOS 0.5.1. Sans root, rien sur le téléphone :
# faux modprobe (il note ses arguments), faux /sys, faux /proc/kallsyms, la
# VRAIE garde commune (zgarde-b1lte) sur un faux /run/zbatt.
#
#   scripts/test-zrepos-zrtc-b1lte.sh
#
# A : zrepos-b1lte : modes (repos.off, zboot.repos=off, =dry, repos.on, rien),
#     masque 0x04 seul, adresses de kallsyms, BOOT d'essai, module absent,
#     pilote cpuidle déjà là, module déjà chargé ;
# B : sa garde : marque avant le chargement, refus net du module (levée),
#     marque restée (1er échec, puis bloqué au 2e), batterie presque vide,
#     « tenu » (levée seulement en dry=0 sans refus) ;
# C : zrtc-b1lte : modes, ecrire_heure=0 toujours, mode=alarme en réel, sans
#     nœud du DT, sans module, BOOT d'essai ;
# D : layer.sh : le bloc posé tel quel, controle_repos et controle_rtc sur la
#     racine posée, puis sur des pièges.
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
O=$SRC/devices/samsung-beyond1lte/overlay
ZR=$O/usr/local/sbin/zrepos-b1lte
ZT=$O/usr/local/sbin/zrtc-b1lte
L=$SRC/devices/samsung-beyond1lte/layer.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
# ztOS 0.6, shell 12 (ecrire_heure=1) : layer.sh est un fichier carrefour,
# tenu par le shell 1. Tant qu'il n'a pas reçu le fragment
# docs/versions/06-s12-fragments/layer-horloge.patch, le test l'applique à
# une copie et travaille sur elle.
FRAG=$SRC/docs/versions/06-s12-fragments/layer-horloge.patch
if ! grep -qF "'h=\$(heure)'" "$L"; then
	cp "$L" "$T/layer.sh"
	patch -s "$T/layer.sh" "$FRAG" || { echo "fragment layer-horloge.patch non applicable à layer.sh"; exit 1; }
	L=$T/layer.sh
	echo "(layer.sh sans le fragment du shell 12 : test sur une copie corrigée)"
fi
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
egal() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 : attendu [$2], obtenu [$3]"; fi; }
vrai() { local n=$1; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }
K=7.3.7-ztos0.5.1-beyond1lte

# neuf [cmdline] : un faux téléphone, modules présents, batterie à 80 %
neuf() {
	rm -rf "${T:?}/t"; mkdir -p "$T/t/ztos" "$T/t/etat" "$T/t/run/zbatt" "$T/t/sys/devices/system/cpu/cpuidle" \
		"$T/t/sys/class/rtc" "$T/t/mods/$K/extra" "$T/t/dt"
	echo "console=tty0 ${1-}" > "$T/t/cmdline"
	: > "$T/t/mods/$K/extra/zrepos-b1lte.ko"; : > "$T/t/mods/$K/extra/zrtc-b1lte.ko"
	echo none > "$T/t/sys/devices/system/cpu/cpuidle/current_driver"
	printf '%s\n' 'ffffffc0101234a0 T cpu_suspend' 'ffffffc010123b00 T cpu_resume' 'ffffffc010000000 T _text' > "$T/t/kallsyms"
	echo 80 > "$T/t/run/zbatt/capacity"; echo 0 > "$T/t/run/zbatt/online"; echo 4000000 > "$T/t/run/zbatt/voltage_now"
	: > "$T/t/modprobe.log"; echo 0 > "$T/t/modprobe.rc"
	cat > "$T/t/modprobe" <<EOF
#!/bin/sh
echo "\$*" >> "$T/t/modprobe.log"
rc=\$(cat "$T/t/modprobe.rc")
[ "\$rc" = 0 ] || exit "\$rc"
m=\$(echo "\$1" | tr - _); mkdir -p "$T/t/sys/module/\$m/parameters"
case "\$*" in *dry=0*) echo N ;; *) echo Y ;; esac > "$T/t/sys/module/\$m/parameters/dry"
for p in refus mct_ecrit_mal bid_lost; do echo 0 > "$T/t/sys/module/\$m/parameters/\$p"; done
exit 0
EOF
	chmod +x "$T/t/modprobe"
}
zr() { ZR_CMDLINE=$T/t/cmdline ZR_ZTOS=$T/t/ztos ZR_ETAT=$T/t/etat ZR_RUN=$T/t/run ZR_SYS=$T/t/sys ZR_MODULES=$T/t/mods ZR_KREL=$K \
	ZR_KALLSYMS=$T/t/kallsyms ZR_MODPROBE=$T/t/modprobe ZR_GARDE_LIB=$O/usr/local/lib/ztos/zgarde-b1lte ZR_SYNC=true ZR_KMSG=/dev/null \
	ZR_TENUE=${TENUE:-0} ZR_PAS=1 ZGARDE_BATT=$T/t/run/zbatt ZGARDE_ATTENTE=0 bash "$ZR" "$@" > "$T/t/sortie" 2>&1; }
zt() { ZT_CMDLINE=$T/t/cmdline ZT_ZTOS=$T/t/ztos ZT_SYS=$T/t/sys ZT_DT=$T/t/dt ZT_MODULES=$T/t/mods ZT_KREL=$K \
	ZT_MODPROBE=$T/t/modprobe ZT_KMSG=/dev/null bash "$ZT" "$@" > "$T/t/sortie" 2>&1; }
mp() { cat "$T/t/modprobe.log"; }
REEL="zrepos-b1lte dry=0 cpus=0x04 suspend_enter=0xffffffc0101234a0 resume=0xffffffc010123b00"

echo "--- A : zrepos-b1lte, modes"
neuf; zr charger; egal "A1 sans repos.on : simulation, cpus=0x04, pas de dry=0" "zrepos-b1lte cpus=0x04" "$(mp)"
vrai "A1 pas de marque de garde en simulation" test ! -e "$T/t/etat/en-cours"
neuf; : > "$T/t/ztos/repos.on"; zr charger; egal "A2 repos.on : C2 réel, masque 0x04, adresses de kallsyms" "$REEL" "$(mp)"
neuf; : > "$T/t/ztos/repos.on"; : > "$T/t/ztos/repos.off"; zr charger; egal "A3 repos.off l'emporte sur repos.on : rien de chargé" "" "$(mp)"
neuf "zboot.repos=off"; : > "$T/t/ztos/repos.on"; zr charger; egal "A4 zboot.repos=off : rien de chargé" "" "$(mp)"
neuf "zboot.repos=dry"; : > "$T/t/ztos/repos.on"; zr charger; egal "A5 zboot.repos=dry l'emporte sur repos.on : simulation" "zrepos-b1lte cpus=0x04" "$(mp)"
neuf "zboot.repos=on"; zr charger; egal "A6 zboot.repos=on sans repos.on : simulation (pas de mode réel par la ligne de commande)" "zrepos-b1lte cpus=0x04" "$(mp)"
neuf "zboot.essai=051"; : > "$T/t/ztos/repos.on"; zr charger; egal "A7 BOOT d'essai unique : rien de chargé" "" "$(mp)"
neuf "zboot.veille=essai"; : > "$T/t/ztos/repos.on"; zr charger; egal "A7 BOOT d'essai de la veille : rien de chargé" "" "$(mp)"
neuf; : > "$T/t/ztos/repos.on"; rm "$T/t/mods/$K/extra/zrepos-b1lte.ko"; zr charger
egal "A8 module absent : rien de chargé, pas de marque" " non" "$(mp) $([ -e "$T/t/etat/en-cours" ] && echo oui || echo non)"
neuf; : > "$T/t/ztos/repos.on"; echo psci_idle > "$T/t/sys/devices/system/cpu/cpuidle/current_driver"; zr charger
egal "A9 un pilote cpuidle déjà là : rien de chargé" "" "$(mp)"
neuf; : > "$T/t/ztos/repos.on"; mkdir -p "$T/t/sys/module/zrepos_b1lte"; zr charger; egal "A10 module déjà chargé : rien de fait" "" "$(mp)"
neuf; : > "$T/t/ztos/repos.on"; echo '0000000000000000 T cpu_suspend' > "$T/t/kallsyms"; zr charger
egal "A11 adresses nulles (kallsyms masqué) : rien de chargé, pas de marque" " non" "$(mp) $([ -e "$T/t/etat/en-cours" ] && echo oui || echo non)"
vrai "A12 un seul masque dans le script, 0x04" test "$(grep -v '^[[:space:]]*#' "$ZR" | grep -c '0x0[0-9a-f]')" = 1

echo "--- B : la garde"
neuf; : > "$T/t/ztos/repos.on"; zr charger
vrai "B1 chargement réel : marque en-cours posée, heure du chargement notée" test -s "$T/t/etat/en-cours" -a -s "$T/t/run/zrepos-b1lte.charge"
zr tenu; vrai "B2 tenu, dry=0 et aucun refus : garde levée" test ! -e "$T/t/etat/en-cours"
neuf; : > "$T/t/ztos/repos.on"; zr charger; echo 3 > "$T/t/sys/module/zrepos_b1lte/parameters/refus"; zr tenu
vrai "B3 tenu avec des refus du module : marque laissée" test -e "$T/t/etat/en-cours"
neuf; : > "$T/t/ztos/repos.on"; echo 1 > "$T/t/modprobe.rc"; zr charger
vrai "B4 refus net du module : marque levée (pas un blocage)" test ! -e "$T/t/etat/en-cours" -a ! -e "$T/t/run/zrepos-b1lte.charge"
neuf; : > "$T/t/ztos/repos.on"; zr charger; rm -rf "$T/t/sys/module" "$T/t/run/zrepos-b1lte.charge"; : > "$T/t/modprobe.log"; zr charger
egal "B5 marque restée d'un démarrage figé : 1er échec, nouvel essai" "$REEL 1" "$(mp) $(cat "$T/t/etat/echecs" 2>/dev/null)"
rm -rf "$T/t/sys/module" "$T/t/run/zrepos-b1lte.charge"; : > "$T/t/modprobe.log"; zr charger
vrai "B6 2e échec de suite : BLOQUÉ, rien de chargé" test -s "$T/t/etat/bloque" -a ! -s "$T/t/modprobe.log"
vrai "B6 et la marque /run/zrepos-b1lte.bloque pour la notification (zgardes-b1lte)" test -e "$T/t/run/zrepos-b1lte.bloque"
: > "$T/t/modprobe.log"; zr charger; egal "B7 bloqué : rien de chargé aux démarrages suivants" "" "$(mp)"
rm "$T/t/etat/bloque"; zr charger; egal "B8 bloque retiré à la main : C2 réel de nouveau" "$REEL" "$(mp)"
neuf; : > "$T/t/ztos/repos.on"; echo 4 > "$T/t/run/zbatt/capacity"; zr charger; rm -rf "$T/t/sys/module"; echo 80 > "$T/t/run/zbatt/capacity"; zr charger
vrai "B9 marque restée avec une batterie presque vide : pas un échec" test ! -e "$T/t/etat/echecs" -a ! -e "$T/t/etat/bloque"
neuf; zr tenu; vrai "B10 tenu sans marque : rien" test ! -s "$T/t/sortie"

echo "--- C : zrtc-b1lte"
neuf; zt charger; egal "C1 sans rtc.on : mode=dry, ecrire_heure=0" "zrtc-b1lte mode=dry ecrire_heure=0" "$(mp)"
neuf; : > "$T/t/ztos/rtc.on"; zt charger; egal "C2 rtc.on : mode=alarme, ecrire_heure=1 (0.6 : le noyau écrit l'heure)" "zrtc-b1lte mode=alarme ecrire_heure=1" "$(mp)"
vrai "C2 et le journal le dit" grep -q "ecrire_heure=1 (le noyau ecrit l'heure : RTC_SYSTOHC)" "$T/t/sortie"
neuf; : > "$T/t/ztos/rtc.on"; : > "$T/t/ztos/heure.off"; zt charger; egal "C2b heure.off : mode=alarme, ecrire_heure=0" "zrtc-b1lte mode=alarme ecrire_heure=0" "$(mp)"
vrai "C2b et le journal le dit" grep -q "ecrire_heure=0 (.*heure.off ou zboot.heure=off : l'heure reste ecrite par zclock-b1lte)" "$T/t/sortie"
neuf "zboot.heure=off"; : > "$T/t/ztos/rtc.on"; zt charger; egal "C2c zboot.heure=off : mode=alarme, ecrire_heure=0" "zrtc-b1lte mode=alarme ecrire_heure=0" "$(mp)"
neuf "zboot.heure=on"; : > "$T/t/ztos/rtc.on"; : > "$T/t/ztos/heure.off"; zt charger; egal "C2d heure.off l'emporte sur la ligne de commande" "zrtc-b1lte mode=alarme ecrire_heure=0" "$(mp)"
neuf "zboot.heure=2"; : > "$T/t/ztos/rtc.on"; zt charger; egal "C2e zboot.heure=2 : aucune autre valeur que 0 ou 1 ne part" "zrtc-b1lte mode=alarme ecrire_heure=1" "$(mp)"
neuf; : > "$T/t/ztos/rtc.on"; zt etat; vrai "C2f etat : heure écrite par le noyau" grep -qx "heure : ecrite par le noyau au chargement reel" "$T/t/sortie"
neuf; : > "$T/t/ztos/heure.off"; zt etat; vrai "C2g etat : heure coupée" grep -qx "heure : coupee (heure.off ou zboot.heure=off)" "$T/t/sortie"
neuf; : > "$T/t/ztos/rtc.on"; : > "$T/t/ztos/rtc.off"; zt charger; egal "C3 rtc.off l'emporte : rien de chargé" "" "$(mp)"
neuf "zboot.rtc=off"; : > "$T/t/ztos/rtc.on"; zt charger; egal "C4 zboot.rtc=off : rien de chargé" "" "$(mp)"
neuf "zboot.rtc=dry"; : > "$T/t/ztos/rtc.on"; zt charger; egal "C5 zboot.rtc=dry l'emporte sur rtc.on" "zrtc-b1lte mode=dry ecrire_heure=0" "$(mp)"
neuf "zboot.rtc=alarme"; zt charger; egal "C6 pas de mode réel par la ligne de commande" "zrtc-b1lte mode=dry ecrire_heure=0" "$(mp)"
neuf "zboot.essai=051"; : > "$T/t/ztos/rtc.on"; zt charger; egal "C7 BOOT d'essai : rien de chargé" "" "$(mp)"
neuf; : > "$T/t/ztos/rtc.on"; rmdir "$T/t/dt"; zt charger; egal "C8 pas de nœud de la RTC dans le DT : rien de chargé" "" "$(mp)"
vrai "C8 et le journal le dit" grep -q "pas de noeud rtc@203c000" "$T/t/sortie"
neuf; : > "$T/t/ztos/rtc.on"; rm "$T/t/mods/$K/extra/zrtc-b1lte.ko"; zt charger; egal "C9 module absent : rien de chargé" "" "$(mp)"
neuf; : > "$T/t/ztos/rtc.on"; mkdir -p "$T/t/sys/module/zrtc_b1lte"; zt charger; egal "C10 module déjà chargé : rien de fait" "" "$(mp)"
vrai "C11 ecrire_heure=1 jamais en dur dans le code (seulement \$h, de heure())" bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -q "ecrire_heure=1"' _ "$ZT"
neuf; : > "$T/t/ztos/heure.off"; zt charger; egal "C12 simulation : ecrire_heure=0, avec ou sans heure.off" "zrtc-b1lte mode=dry ecrire_heure=0" "$(mp)"

echo "--- D : layer.sh"
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
grep -q '^controle_repos() {$' "$T/f.sh" && grep -q '^controle_rtc() {$' "$T/f.sh" && grep -q '^controle_marche() {$' "$T/f.sh" ||
	{ echo "controle_repos, controle_rtc ou controle_marche absent de layer.sh"; exit 1; }
# shellcheck disable=SC1090
. "$T/f.sh"
sed -n '/^# le repos et la RTC (ztOS 0\.5\.1, décision de x13alx du 2026-12-07, après les$/,/^chmod 644 "\$R\/etc\/ztos\/repos.on" "\$R\/etc\/ztos\/rtc.on"$/p' "$L" > "$T/bloc.sh"
[ "$(grep -c '' "$T/bloc.sh")" -ge 15 ] || { echo "bloc de layer.sh non trouvé"; exit 1; }
vrai "D0 layer.sh lie les trois unités" bash -c 'grep -qx "want graphical.target zrepos-b1lte zrepos-b1lte-ok" "$1" && grep -qx "want multi-user.target zrtc-b1lte zlampe-b1lte" "$1"' _ "$L"
vrai "D0 layer.sh appelle les deux contrôles avec arrêt" bash -c 'grep -qx "controle_repos \"\$R\" ||" "$1" && grep -qx "controle_rtc \"\$R\" ||" "$1"' _ "$L"
dans_R() { :; }
pas_lien() { local f; for f in "$@"; do [ ! -L "$f" ] || { echo "lien : $f"; exit 1; }; done; }
racine() {	# racine DOSSIER : la surcouche en 644, puis le bloc et les liens de layer.sh
	local R=$1 d=$1/etc/systemd/system u
	mkdir -p "$R/usr/local/sbin" "$d/graphical.target.wants" "$d/multi-user.target.wants" "$R/etc/modprobe.d"
	install -m644 "$ZR" "$ZT" "$R/usr/local/sbin/"
	for u in zrepos-b1lte zrepos-b1lte-ok zrtc-b1lte; do install -m644 "$O/etc/systemd/system/$u.service" "$d/"; done
	install -m644 "$O/etc/modprobe.d/zrtc-b1lte.conf" "$R/etc/modprobe.d/"
	# shellcheck disable=SC1090
	. "$T/bloc.sh"
	ln -sfT /etc/systemd/system/zrepos-b1lte.service "$d/graphical.target.wants/zrepos-b1lte.service"
	ln -sfT /etc/systemd/system/zrepos-b1lte-ok.service "$d/graphical.target.wants/zrepos-b1lte-ok.service"
	ln -sfT /etc/systemd/system/zrtc-b1lte.service "$d/multi-user.target.wants/zrtc-b1lte.service"
}
att() { local a=$1 d=$2 r; shift 2; if "$@"; then r=oui; else r=non; fi; egal "$d" "$a" "$r"; }
piege() { rm -rf "${T:?}/$1"; racine "$T/$1"; echo "$T/$1"; }
racine "$T/r0"
att oui "D1 racine posée comme layer.sh : controle_repos" controle_repos "$T/r0"
att oui "D1 racine posée comme layer.sh : controle_rtc" controle_rtc "$T/r0"
egal "D1 fichiers posés : repos.on et rtc.on, vides, en 644" "repos.on rtc.on 644 644 0" \
	"$(cd "$T/r0/etc/ztos" && ls -A | paste -sd' ') $(stat -c %a "$T/r0/etc/ztos/repos.on" "$T/r0/etc/ztos/rtc.on" | paste -sd' ') $(cat "$T/r0/etc/ztos"/*.on | wc -c)"
s=usr/local/sbin/zrepos-b1lte
p=$(piege m1); sed -i 's/^MASQUE=0x04$/MASQUE=0x0c/' "$p/$s"; att non "D2 piège : masque 0x0c" controle_repos "$p"
p=$(piege m2); sed -i 's/dry=0 cpus=\$MASQUE /dry=0 cpus=0xfe /' "$p/$s"; att non "D2 piège : masque en dur dans modprobe" controle_repos "$p"
p=$(piege m3); sed -i '/repos.off" \]; then echo off/d' "$p/$s"; att non "D2 piège : coupure repos.off retirée" controle_repos "$p"
p=$(piege m4); sed -i 's/^\tif essai; then/\tif false; then/' "$p/$s"; att non "D2 piège : plus de refus sur un BOOT d'essai" controle_repos "$p"
p=$(piege m5); sed -i '/zgarde_marque "\$ZR_ETAT" ||/d' "$p/$s"; att non "D2 piège : garde retirée (plus de marque)" controle_repos "$p"
p=$(piege m6); echo 'devmem 0x15860860 32 0' >> "$p/$s"; att non "D2 piège : devmem dans le script" controle_repos "$p"
p=$(piege m7); chmod 644 "$p/$s"; att non "D2 piège : script non exécutable" controle_repos "$p"
p=$(piege m8); rm "$p/etc/ztos/repos.on"; att non "D2 piège : repos.on absent" controle_repos "$p"
p=$(piege m9); : > "$p/etc/ztos/repos.off"; att non "D2 piège : repos.off dans l'image" controle_repos "$p"
p=$(piege m10); rm "$p/etc/systemd/system/graphical.target.wants/zrepos-b1lte-ok.service"; att non "D2 piège : zrepos-b1lte-ok non activé" controle_repos "$p"
p=$(piege m11); sed -i '/^ConditionPathExists/d' "$p/etc/systemd/system/zrepos-b1lte.service"; att non "D2 piège : unité sans la coupure repos.off" controle_repos "$p"
p=$(piege m12); echo 'options zrepos-b1lte dry=0 cpus=0xfe' > "$p/etc/modprobe.d/x.conf"; att non "D2 piège : options du module dans modprobe.d" controle_repos "$p"
s=usr/local/sbin/zrtc-b1lte
p=$(piege t1); sed -i 's/mode=alarme "ecrire_heure=$h"; then/mode=alarme ecrire_heure=1; then/' "$p/$s"; att non "D3 piège : ecrire_heure=1 en dur" controle_rtc "$p"
p=$(piege t1b); sed -i 's/mode=dry ecrire_heure=0 ||/mode=dry "ecrire_heure=$h" ||/' "$p/$s"; att non "D3 piège : ecrire_heure=\$h en simulation" controle_rtc "$p"
p=$(piege t1c); sed -i 's/then echo 0; else echo 1; fi/then echo 1; else echo 1; fi/' "$p/$s"; att non "D3 piège : coupure heure.off sans effet" controle_rtc "$p"
p=$(piege t1d); sed -i 's/ || \[ "$(arg heure)" = off \]; then echo 0/; then echo 0/' "$p/$s"; att non "D3 piège : coupure zboot.heure=off retirée" controle_rtc "$p"
p=$(piege t1e); sed -i 's/^\th=$(heure)$/\th=$(heure); h=1/' "$p/$s"; att non "D3 piège : h posé une deuxième fois" controle_rtc "$p"
p=$(piege t1f); : > "$p/etc/ztos/heure.off"; att non "D3 piège : heure.off dans l'image" controle_rtc "$p"
p=$(piege t1g); sed -i 's/mode=alarme "ecrire_heure=$h"; then/mode=alarme "ecrire_heure=$hh"; then/' "$p/$s"; att non "D3 piège : une autre variable que h" controle_rtc "$p"
p=$(piege t2); sed -i '/rtc.off" \]; then echo off/d' "$p/$s"; att non "D3 piège : coupure rtc.off retirée" controle_rtc "$p"
p=$(piege t3); echo '$ZT_MODPROBE zrtc-b1lte mode=rudr ecrire_heure=0' >> "$p/$s"; att non "D3 piège : un troisième chargement" controle_rtc "$p"
p=$(piege t4); echo 'hwclock --systohc' >> "$p/$s"; att non "D3 piège : hwclock dans le script" controle_rtc "$p"
p=$(piege t5); rm "$p/etc/ztos/rtc.on"; ln -s /dev/null "$p/etc/ztos/rtc.on"; att non "D3 piège : rtc.on est un lien" controle_rtc "$p"
p=$(piege t6); rm "$p/etc/systemd/system/multi-user.target.wants/zrtc-b1lte.service"; att non "D3 piège : unité non activée" controle_rtc "$p"
p=$(piege t7); echo zrtc-b1lte > "$p/etc/modprobe.d/y.conf"; att non "D3 piège : module nommé dans modprobe.d" controle_rtc "$p"
p=$(piege t8); rm "$p/etc/modprobe.d/zrtc-b1lte.conf"; att non "D3 piège : liste noire absente (udev chargerait le module en mode=dry)" controle_rtc "$p"
p=$(piege t9); echo "options zrtc_b1lte ecrire_heure=1" >> "$p/etc/modprobe.d/zrtc-b1lte.conf"; att non "D3 piège : une ligne options à côté de la liste noire" controle_rtc "$p"
for f in "$ZR" "$ZT"; do vrai "syntaxe : bash -n ${f##*/}" bash -n "$f"; done

echo "--- E : zlampe-b1lte (la lampe dans l'image, 0.5.1)"
ZL=$O/usr/local/sbin/zlampe-b1lte
zl() { ZL_CMDLINE=$T/t/cmdline ZL_ZTOS=$T/t/ztos ZL_SYS=$T/t/sys ZL_MODULES=$T/t/mods ZL_KREL=$K \
	ZL_MODPROBE=$T/t/modprobe ZL_KMSG=/dev/null bash "$ZL" "$@" > "$T/t/sortie" 2>&1; }
lneuf() { neuf "${1-}"; : > "$T/t/mods/$K/extra/s2mpb02-flash-b1lte.ko"; }
lneuf; zl charger; egal "E1 sans lampe.on : dry=1" "s2mpb02-flash-b1lte dry=1" "$(mp)"
lneuf; : > "$T/t/ztos/lampe.on"; zl charger; egal "E2 lampe.on : dry=0" "s2mpb02-flash-b1lte dry=0" "$(mp)"
lneuf; : > "$T/t/ztos/lampe.on"; : > "$T/t/ztos/lampe.off"; zl charger; egal "E3 lampe.off l'emporte : rien de chargé" "" "$(mp)"
lneuf "zboot.lampe=off"; : > "$T/t/ztos/lampe.on"; zl charger; egal "E4 zboot.lampe=off : rien de chargé" "" "$(mp)"
lneuf "zboot.lampe=dry"; : > "$T/t/ztos/lampe.on"; zl charger; egal "E5 zboot.lampe=dry l'emporte sur lampe.on" "s2mpb02-flash-b1lte dry=1" "$(mp)"
lneuf "zboot.lampe=on"; zl charger; egal "E6 pas de mode réel par la ligne de commande" "s2mpb02-flash-b1lte dry=1" "$(mp)"
lneuf "zboot.veille=essai"; : > "$T/t/ztos/lampe.on"; zl charger; egal "E7 BOOT d'essai : rien de chargé" "" "$(mp)"
neuf; : > "$T/t/ztos/lampe.on"; zl charger; egal "E8 module absent (BOOT sans FLASH=1) : rien de chargé" "" "$(mp)"
vrai "E8 et le journal le dit" grep -q "BOOT construit avec FLASH=1" "$T/t/sortie"
lneuf; : > "$T/t/ztos/lampe.on"; mkdir -p "$T/t/sys/module/s2mpb02_flash_b1lte"; zl charger; egal "E9 module déjà chargé : rien de fait" "" "$(mp)"
grep -q '^controle_zlampe() {$' "$T/f.sh" || { echo "controle_zlampe absent de layer.sh"; exit 1; }
sed -n '/^# la lampe (même décision) : zlampe-b1lte charge le pilote du flash en réel$/,/^chmod 644 "\$R\/etc\/ztos\/lampe.on"$/p' "$L" > "$T/bloc-lampe.sh"
[ "$(grep -c '' "$T/bloc-lampe.sh")" -ge 9 ] || { echo "bloc de la lampe de layer.sh non trouvé"; exit 1; }
vrai "E10 layer.sh lie l'unité et appelle le contrôle avec arrêt" bash -c 'grep -qx "want multi-user.target zrtc-b1lte zlampe-b1lte" "$1" && grep -qx "controle_zlampe \"\$R\" ||" "$1"' _ "$L"
lracine() {
	local R=$1 d=$1/etc/systemd/system
	mkdir -p "$R/usr/local/sbin" "$d/multi-user.target.wants" "$R/etc/modprobe.d"
	install -m644 "$ZL" "$R/usr/local/sbin/"; install -m644 "$O/etc/systemd/system/zlampe-b1lte.service" "$d/"
	install -m644 "$O/etc/modprobe.d/zlampe-b1lte.conf" "$R/etc/modprobe.d/"
	# shellcheck disable=SC1090
	. "$T/bloc-lampe.sh"
	ln -sfT /etc/systemd/system/zlampe-b1lte.service "$d/multi-user.target.wants/zlampe-b1lte.service"
}
lpiege() { rm -rf "${T:?}/$1"; lracine "$T/$1"; echo "$T/$1"; }
lracine "$T/lr0"; att oui "E11 racine posée comme layer.sh : controle_zlampe" controle_zlampe "$T/lr0"
s=usr/local/sbin/zlampe-b1lte
p=$(lpiege lp1); sed -i '/lampe.off" \]; then echo off/d' "$p/$s"; att non "E12 piège : coupure lampe.off retirée" controle_zlampe "$p"
p=$(lpiege lp2); sed -i 's/^\tif essai; then/\tif false; then/' "$p/$s"; att non "E12 piège : plus de refus sur un BOOT d'essai" controle_zlampe "$p"
p=$(lpiege lp3); echo 'echo 10 > /sys/class/leds/white:torch/brightness' >> "$p/$s"; att non "E12 piège : le script écrit brightness" controle_zlampe "$p"
p=$(lpiege lp4); rm "$p/etc/ztos/lampe.on"; att non "E12 piège : lampe.on absent" controle_zlampe "$p"
p=$(lpiege lp5); : > "$p/etc/ztos/lampe.off"; att non "E12 piège : lampe.off dans l'image" controle_zlampe "$p"
p=$(lpiege lp6); rm "$p/etc/modprobe.d/zlampe-b1lte.conf"; att non "E12 piège : liste noire absente" controle_zlampe "$p"
p=$(lpiege lp7); rm "$p/etc/systemd/system/multi-user.target.wants/zlampe-b1lte.service"; att non "E12 piège : unité non activée" controle_zlampe "$p"
p=$(lpiege lp8); echo '$ZL_MODPROBE s2mpb02-flash-b1lte dry=0' >> "$p/$s"; att non "E12 piège : un troisième chargement" controle_zlampe "$p"
vrai "syntaxe : bash -n zlampe-b1lte" bash -n "$ZL"

echo "== test-zrepos-zrtc-b1lte : $ok OK, $ko KO"
[ "$ko" = 0 ]
