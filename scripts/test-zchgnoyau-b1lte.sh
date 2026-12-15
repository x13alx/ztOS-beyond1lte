#!/bin/bash
# test-zchgnoyau-b1lte : essai à vide (< 10 s) du lanceur du chargeur par le
# noyau (devices/samsung-beyond1lte/overlay/usr/local/sbin/zchgnoyau-b1lte),
# de son unité, de sa liste noire et de controle_chgnoyau (layer.sh). 0.6,
# ligne 2, docs/versions/06-charge.md, section 8. Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12. Sans root, rien sur le
# téléphone : faux modprobe (il note ses arguments), faux /sys, faux DT.
#
#   scripts/test-zchgnoyau-b1lte.sh
#
# A : le lanceur : coupé par défaut, chgnoyau.off l'emporte toujours, témoin
#     dans /var/lib/ztos seulement (ni /etc/ztos, ni zboot.*), refus sans image
#     prête, BOOT d'essai, sans module, sans nœud du DT, module déjà chargé,
#     modprobe refusé ; « etat » ;
# B : l'unité et la liste noire ;
# C : le fragment de couche (couche.d/61-s13-chargeur.sh, 0.6 lot L5) : la
#     racine posée par pose_s13_chargeur, controle_s13_chargeur, puis des
#     pièges ;
# D : zchg et le module (lot L5) : sans module, accès normaux ; module en dry,
#     accès forcés (-f), zchg seul à écrire ; module en reel, zchg s'arrête
#     sans rien écrire.
# Revu le 2026-12-14 par le shell 13 (lot L5) : mode « sim », layer.sh est au
# shell 1 (le contrôle est dans le fragment), l'image n'est pas prête.
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
O=$SRC/devices/samsung-beyond1lte/overlay
Z=$O/usr/local/sbin/zchgnoyau-b1lte
U=$O/etc/systemd/system/zchgnoyau-b1lte.service
C=$O/etc/modprobe.d/zchgnoyau-b1lte.conf
FR=$SRC/devices/samsung-beyond1lte/couche.d/61-s13-chargeur.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
egal() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 : attendu [$2], obtenu [$3]"; fi; }
vrai() { local n=$1; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }
K=7.3.7-ztos0.6-beyond1lte

# neuf [cmdline] : un faux téléphone, module et nœud du DT présents, image
# prête (chgnoyau-pret), aucun témoin
neuf() {
	rm -rf "${T:?}/t"; mkdir -p "$T/t/donnees" "$T/t/etc-ztos" "$T/t/sys/module" "$T/t/mods/$K/extra" "$T/t/dt/charger@69"
	echo "console=tty0 zboot.chg=reel ${1-}" > "$T/t/cmdline"
	: > "$T/t/mods/$K/extra/max77705-chargeur-b1lte.ko"; : > "$T/t/mods/$K/extra/zsondes-b1lte.ko"; : > "$T/t/pret"
	: > "$T/t/modprobe.log"; echo 0 > "$T/t/modprobe.rc"
	cat > "$T/t/modprobe" <<EOF
#!/bin/sh
echo "\$*" >> "$T/t/modprobe.log"
rc=\$(cat "$T/t/modprobe.rc")
[ "\$rc" = 0 ] || exit "\$rc"
m=\$(echo "\$1" | tr - _); mkdir -p "$T/t/sys/module/\$m/parameters"
case "\$*" in *mode=reel*) echo reel ;; *) echo dry ;; esac > "$T/t/sys/module/\$m/parameters/mode"
# zsondes en reel : sa zone de la batterie (sauf sans-zone)
if [ "\$m" = zsondes_b1lte ] && [ "\$2" = mode=reel ] && [ ! -e "$T/t/sans-zone" ]; then
	mkdir -p "$T/t/sys/class/thermal/thermal_zone7"; echo sonde-bat-thermal > "$T/t/sys/class/thermal/thermal_zone7/type"
fi
exit 0
EOF
	chmod +x "$T/t/modprobe"
}
zc() { ZT_CMDLINE=$T/t/cmdline ZT_DONNEES=$T/t/donnees ZT_PRET=$T/t/pret ZT_SYS=$T/t/sys ZT_DT=$T/t/dt/charger@69 \
	ZT_MODULES=$T/t/mods ZT_KREL=$K ZT_MODPROBE=$T/t/modprobe ZT_KMSG=/dev/null bash "$Z" "$@" > "$T/t/sortie" 2>&1; }
mp() { paste -sd'|' "$T/t/modprobe.log"; }
on() { : > "$T/t/donnees/chgnoyau.on"; }
sim() { : > "$T/t/donnees/chgnoyau.sim"; }

echo "--- A : le lanceur"
vrai "A0 syntaxe (bash -n)" bash -n "$Z"
neuf; zc charger; egal "A1 défaut (aucun témoin) : rien de chargé" "" "$(mp)"
vrai "A1 et le journal le dit" grep -q "desactive (defaut" "$T/t/sortie"
neuf; on; zc charger; egal "A2 chgnoyau.on, image prête : les sondes en reel d'abord, puis le chargeur en reel" "zsondes-b1lte mode=reel|max77705-chargeur-b1lte mode=reel" "$(mp)"
vrai "A2 et le journal le dit (mode reel relu)" grep -q "module charge : mode reel" "$T/t/sortie"
neuf; on; : > "$T/t/donnees/chgnoyau.off"; zc charger; egal "A3 chgnoyau.off l'emporte sur chgnoyau.on" "" "$(mp)"
neuf; : > "$T/t/donnees/chgnoyau.off"; zc charger; egal "A4 chgnoyau.off seul : rien" "" "$(mp)"
neuf; : > "$T/t/etc-ztos/chgnoyau.on"; ZT_ZTOS=$T/t/etc-ztos zc charger; egal "A5 témoin dans /etc/ztos : ignoré (décision Q2)" "" "$(mp)"
neuf "zboot.chgnoyau=on"; zc charger; egal "A6 zboot.chgnoyau=on : ignoré (ligne de commande figée)" "" "$(mp)"
neuf; on; rm "$T/t/pret"; zc charger; egal "A7 chgnoyau.on sans image prête : refusé, rien de chargé" "" "$(mp)"
vrai "A7 et le journal dit pourquoi" grep -q "REFUSE : .*chgnoyau.on pose, mais l'image n'est pas prete" "$T/t/sortie"
neuf "zboot.essai=06"; on; zc charger; egal "A8 BOOT d'essai : rien" "" "$(mp)"
neuf "zboot.veille=essai"; on; zc charger; egal "A8b zboot.veille=essai : rien" "" "$(mp)"
neuf; on; rm "$T/t/mods/$K/extra/max77705-chargeur-b1lte.ko"; zc charger; egal "A9 module absent : rien" "" "$(mp)"
neuf; on; rmdir "$T/t/dt/charger@69"; zc charger; egal "A10 pas de charger@69 dans le DT : rien" "" "$(mp)"
vrai "A10 et le journal le dit" grep -q "pas de noeud charger@69" "$T/t/sortie"
neuf; on; mkdir -p "$T/t/sys/module/max77705_chargeur_b1lte"; zc charger; egal "A11 module déjà chargé (séance, dry) : rien" "" "$(mp)"
neuf; on; echo 1 > "$T/t/modprobe.rc"; zc charger; r=$?
egal "A12 modprobe refusé (les sondes) : code 0, dit, le chargeur pas tenté" "0 1 zsondes-b1lte mode=reel" "$r $(grep -c "REFUSE : modprobe zsondes-b1lte mode=reel refuse" "$T/t/sortie") $(mp)"
neuf; on; rm "$T/t/mods/$K/extra/zsondes-b1lte.ko"; zc charger; egal "A24 chgnoyau.on sans zsondes-b1lte.ko : refusé, rien de chargé (R13-2)" "" "$(mp)"
neuf; on; : > "$T/t/sans-zone"; zc charger; egal "A25 zsondes chargé sans sa zone : le chargeur n'est pas chargé (R13-2)" "zsondes-b1lte mode=reel" "$(mp)"
neuf; on; mkdir -p "$T/t/sys/module/zsondes_b1lte/parameters"; echo dry > "$T/t/sys/module/zsondes_b1lte/parameters/mode"; zc charger
egal "A26 zsondes déjà là en dry : refusé (R13-2)" "" "$(mp)"
neuf; on; zc etat; egal "A13 etat" "mode : on|image prete : oui|noeud du DT : present|module : pas charge|prise : pas chargee ; noeud typec@25 absent" "$(paste -sd'|' "$T/t/sortie")"
neuf; zc inconnu; egal "A14 argument inconnu : code 2" 2 "$?"
vrai "A15 quatre modprobe (sim sans mode=, sondes en reel, chargeur en reel, prise sans mode=) ; jamais mode=dry écrit" bash -c '
	c=$(grep -v "^[[:space:]]*#" "$1"); [ "$(grep -c "\$ZT_MODPROBE " <<<"$c")" = 4 ] && ! grep -q "mode=dry" <<<"$c" &&
	grep -qF "if \$ZT_MODPROBE max77705-prise-b1lte; then" <<<"$c"' _ "$Z"
neuf; sim; rm "$T/t/pret"; zc charger; egal "A17 chgnoyau.sim, image NON prête : le module sans mode (dry)" "max77705-chargeur-b1lte" "$(mp)"
vrai "A17 et le journal le dit (mode dry relu)" grep -q "SIMULATION .*module charge, mode dry" "$T/t/sortie"
neuf; sim; on; zc charger; egal "A18 chgnoyau.on l'emporte sur chgnoyau.sim" "zsondes-b1lte mode=reel|max77705-chargeur-b1lte mode=reel" "$(mp)"
neuf; sim; : > "$T/t/donnees/chgnoyau.off"; zc charger; egal "A19 chgnoyau.off l'emporte sur chgnoyau.sim" "" "$(mp)"
neuf "zboot.essai=06"; sim; zc charger; egal "A20 chgnoyau.sim sur un BOOT d'essai : rien" "" "$(mp)"
neuf; sim; rmdir "$T/t/dt/charger@69"; zc charger; egal "A21 chgnoyau.sim sans charger@69 : rien" "" "$(mp)"
neuf; sim; mkdir -p "$T/t/dt/../typec@25"; : > "$T/t/mods/$K/extra/max77705-prise-b1lte.ko"; zc charger
egal "A22 chgnoyau.sim : jamais la prise" "max77705-chargeur-b1lte" "$(mp)"
neuf; sim; zc etat; egal "A23 etat en simulation" "mode : sim" "$(head -n 1 "$T/t/sortie")"
vrai "A16 aucun accès matériel direct" bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -qiE "devmem|i2cget|i2cset|i2ctransfer|/dev/mem|rmmod"' _ "$Z"

echo "--- B : unité et liste noire"
vrai "B1 unité : charger, coupée par chgnoyau.off, avant zchg-b1lte, sans [Install]" bash -c '
	grep -qx "ExecStart=/usr/local/sbin/zchgnoyau-b1lte charger" "$1" && grep -qx "ConditionPathExists=!/var/lib/ztos/chgnoyau.off" "$1" &&
	grep -qx "Before=zchg-b1lte.service" "$1" && ! grep -q "^\[Install\]" "$1" && grep -qx "Type=oneshot" "$1"' _ "$U"
egal "B2 liste noire : chargeur, prise et sondes, rien d'autre" "blacklist max77705_chargeur_b1lte|blacklist max77705_prise_b1lte|blacklist zsondes_b1lte" "$(grep -vE '^[[:space:]]*(#|;)' "$C" | grep . | paste -sd'|')"
vrai "B3 le nom de la liste noire est celui du module (tirets en soulignés)" bash -c '
	grep -q "^obj-m += max77705-chargeur-b1lte.o" "$1"' _ "$SRC/kernel/beyond1lte/chargeur/Kbuild"

echo "--- C : le fragment de couche"
# shellcheck disable=SC1090
. "$FR"
racine() {	# racine DOSSIER : la surcouche en 644, puis pose_s13_chargeur, et zchg
	local R=$1 d=$1/etc/systemd/system
	mkdir -p "$R/usr/local/sbin" "$d" "$R/etc/modprobe.d" "$R/usr/local/bin"
	install -m644 "$Z" "$R/usr/local/sbin/"; install -m644 "$U" "$d/"; install -m644 "$C" "$R/etc/modprobe.d/"
	install -m755 "$SRC/kernel/beyond1lte/zchg-b1lte.sh" "$R/usr/local/bin/zchg"
	dans_R() { [ -f "$1" ]; }
	want() { local t=$1 u; shift; for u; do mkdir -p "$R/etc/systemd/system/$t.wants"; ln -sfT "/etc/systemd/system/$u.service" "$R/etc/systemd/system/$t.wants/$u.service"; done; }
	pose_s13_chargeur
}
att() { local a=$1 d=$2 r; shift 2; if "$@"; then r=oui; else r=non; fi; egal "$d" "$a" "$r"; }
piege() { rm -rf "${T:?}/$1"; racine "$T/$1"; echo "$T/$1"; }
racine "$T/r0"
att oui "C1 racine posée par pose_s13_chargeur : controle_s13_chargeur" controle_s13_chargeur "$T/r0"
s=usr/local/sbin/zchgnoyau-b1lte
p=$(piege p1); sed -i '/chgnoyau.off" \]; then echo off; return; fi/d' "$p/$s"; att non "C2 piège : coupure chgnoyau.off retirée" controle_s13_chargeur "$p"
p=$(piege p2); sed -i 's/^ZT_DONNEES=.*/ZT_DONNEES=${ZT_DONNEES:-\/etc\/ztos}/' "$p/$s"; att non "C2 piège : témoin dans /etc/ztos" controle_s13_chargeur "$p"
p=$(piege p3); sed -i 's/then echo sim; else echo off; fi/then echo sim; else echo on; fi/' "$p/$s"; att non "C2 piège : réel par défaut" controle_s13_chargeur "$p"
p=$(piege p4); sed -i 's/^\tif essai; then/\tif false; then/' "$p/$s"; att non "C2 piège : plus de refus sur un BOOT d'essai" controle_s13_chargeur "$p"
p=$(piege p5); sed -i 's/^\t\[ -e "\$ZT_PRET" \] ||$/\ttrue ||/' "$p/$s"; att non "C2 piège : plus de refus sans image prête" controle_s13_chargeur "$p"
p=$(piege p6); echo 'i2cset -y 4 0x69 0xb7 0x05' >> "$p/$s"; att non "C2 piège : i2cset dans le script" controle_s13_chargeur "$p"
p=$(piege p7); echo '$ZT_MODPROBE max77705-chargeur-b1lte mode=reel' >> "$p/$s"; att non "C2 piège : quatrième chargement" controle_s13_chargeur "$p"
p=$(piege p8); chmod 644 "$p/$s"; att non "C2 piège : script non exécutable" controle_s13_chargeur "$p"
p=$(piege p9); sed -i '/^ConditionPathExists=/d' "$p/etc/systemd/system/zchgnoyau-b1lte.service"; att non "C2 piège : unité sans coupure" controle_s13_chargeur "$p"
p=$(piege p10); sed -i '/^Before=zchg-b1lte.service/d' "$p/etc/systemd/system/zchgnoyau-b1lte.service"; att non "C2 piège : unité plus avant zchg" controle_s13_chargeur "$p"
p=$(piege p11); rm "$p/etc/systemd/system/multi-user.target.wants/zchgnoyau-b1lte.service"; att non "C2 piège : unité non activée" controle_s13_chargeur "$p"
p=$(piege p12); rm "$p/etc/modprobe.d/zchgnoyau-b1lte.conf"; att non "C2 piège : liste noire absente" controle_s13_chargeur "$p"
p=$(piege p13); echo 'options max77705_chargeur_b1lte mode=reel' > "$p/etc/modprobe.d/autre.conf"; att non "C2 piège : mode=reel par modprobe.d" controle_s13_chargeur "$p"
p=$(piege p14); mkdir -p "$p/etc/modules-load.d"; echo 'max77705-chargeur-b1lte' > "$p/etc/modules-load.d/x.conf"; att non "C2 piège : chargé par modules-load.d" controle_s13_chargeur "$p"
p=$(piege p15); mkdir -p "$p/var/lib/ztos"; : > "$p/var/lib/ztos/chgnoyau.on"; att non "C2 piège : témoin chgnoyau.on dans l'image" controle_s13_chargeur "$p"
p=$(piege p16); mkdir -p "$p/var/lib/ztos"; : > "$p/var/lib/ztos/chgnoyau.sim"; att non "C2 piège : témoin chgnoyau.sim dans l'image" controle_s13_chargeur "$p"
p=$(piege p17); mkdir -p "$p/usr/local/lib/ztos"; : > "$p/usr/local/lib/ztos/chgnoyau-pret"; att non "C2 piège : image déclarée prête (chgnoyau-pret posé)" controle_s13_chargeur "$p"
p=$(piege p18); sed -i 's/^\tif \[ "\$(mode)" = sim \]; then$/\tif false; then/' "$p/$s"; att non "C2 piège : simulation retirée" controle_s13_chargeur "$p"
p=$(piege p19); sed -i 's/^\t\tif \$ZT_MODPROBE max77705-chargeur-b1lte; then$/\t\tif $ZT_MODPROBE max77705-chargeur-b1lte mode=dry; then/' "$p/$s"; att non "C2 piège : mode=dry écrit en dur" controle_s13_chargeur "$p"
p=$(piege p20); sed -i '/^\tchg_noyau$/d' "$p/usr/local/bin/zchg"; att non "C2 piège : zchg ne regarde plus le module à chaque tour" controle_s13_chargeur "$p"
p=$(piege p21); sed -i 's/^\tsondes || exit 0$/\ttrue/' "$p/$s"; att non "C2 piège : le chargeur en reel sans les sondes (R13-2)" controle_s13_chargeur "$p"

echo "--- D : zchg et le module"
# zchg sous dash, chemins redirigés (comme test-zchg-b1lte.sh) ; le faux
# i2cget accepte -f et le note ; faux module dans $T/d/sys/module
D=$T/d
mkdir -p "$D/bin" "$D/run" "$D/sys/bus/platform/devices/15d60000.i2c/i2c-7"
cat > "$D/bin/i2cget" <<EOS
#!/bin/sh
f=; [ "\$2" = -f ] && { f=-f; shift; }
echo "GET\$f \$3 \$4" >> $D/acces
case "\$3:\$4" in
0x69:0xc0) echo 0x23;; 0x69:0xb9) echo 0x52;; 0x69:0xb7) echo 0x05;;
0x69:0xbb) echo 0x13;; 0x69:0xbd) echo 0x0c;; 0x69:0xc3) echo 0x08;;
0x25:0x08) echo 0x83;; 0x25:0x0a) echo 0x00;; 0x25:0x06) echo 0x90;; *) echo 0x00;; esac
EOS
printf '#!/bin/sh\necho "SET $*" >> %s/acces\n' "$D" > "$D/bin/i2cset"
printf '#!/bin/sh\necho "TRANSFER $*" >> %s/acces\n' "$D" > "$D/bin/i2ctransfer"
cat > "$D/bin/devmem" <<EOS
#!/bin/sh
[ \$# -ge 3 ] && exit 0
if [ "\$1" = \$((0x15c40008)) ]; then echo \$((0x80000000 | 1828)); else echo 0; fi
EOS
chmod +x "$D"/bin/*
sed -e "s#/proc/cmdline#$D/cmdline#; s#> /dev/kmsg#>> $D/kmsg#; s#/run/#$D/run/#g; s#/sys/bus#$D/sys/bus#; s#/sys/module/max77705_chargeur_b1lte#$D/sys/module/max77705_chargeur_b1lte#; s#^		sleep 0.5\$#		sleep 0.04#" \
	"$SRC/kernel/beyond1lte/zchg-b1lte.sh" > "$D/z.sh"
zg() {	# zg <zboot.chg> <rien|dry|reel> : 2 s de zchg
	: > "$D/acces"; : > "$D/kmsg"; rm -rf "${D:?}/run/"* "${D:?}/sys/module"
	echo "console=tty0 zboot.chg=$1" > "$D/cmdline"
	if [ "$2" != rien ]; then mkdir -p "$D/sys/module/max77705_chargeur_b1lte/parameters"; echo "$2" > "$D/sys/module/max77705_chargeur_b1lte/parameters/mode"; fi
	env PATH="$D/bin:$PATH" timeout 2 dash "$D/z.sh" > /dev/null 2>&1; echo $? > "$D/rc"
}
zg dry rien
vrai "D1 sans module : lectures de 0x69 non forcées, aucune forcée" bash -c 'grep -q "^GET 0x69 0xc0" "$1" && ! grep -q "^GET-f" "$1"' _ "$D/acces"
zg reel dry
vrai "D2 module en dry, zchg reel : lectures de 0x69 forcées (-f), toutes (la jauge 0x36 ne change pas)" bash -c 'grep -q "^GET-f 0x69 0xc0" "$1" && ! grep -q "^GET 0x69" "$1"' _ "$D/acces"
vrai "D2 écritures forcées (chien de garde, -y -f)" grep -q "^SET -y -f 7 0x69 0xbd" "$D/acces"
vrai "D2 le journal le dit une fois" bash -c '[ "$(grep -c "chargeur du noyau en dry (simulation)" "$1")" = 1 ]' _ "$D/kmsg"
zg reel reel
egal "D3 module en reel : zchg s'arrête (code 0) sans AUCUN accès I2C" "0 0" "$(cat "$D/rc") $(grep -c . "$D/acces")"
vrai "D3 et le journal le dit" grep -q "le noyau tient le chargeur (max77705-chargeur-b1lte, mode reel)" "$D/kmsg"
vrai "D3 ni pid ni attente laissés" bash -c '[ ! -e "$1/run/zchg.pid" ] && [ ! -e "$1/run/zchg.attente" ]' _ "$D"
zg dry reel
egal "D4 module en reel, zchg dry : s'arrête aussi, sans accès" "0 0" "$(cat "$D/rc") $(grep -c . "$D/acces")"

echo "BILAN : $ok OK, $ko KO"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
