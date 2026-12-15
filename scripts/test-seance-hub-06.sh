#!/bin/bash
# test-seance-hub-06 : essai à vide (< 20 s) de la séance du hub pour zshub
# (scripts/seance/hub-06/hub.sh et w-hub.sh). Écrit pour ztOS beyond1lte,
# 2026-12-12 (0.6, ligne 9). Sans root, sans téléphone : fausse racine
# (HUB_RACINE), faux curl, dmesg, modprobe, rmmod qui jouent le noyau.
#
# A : pose : reçu et posé (relu) ; déjà là et juste : rien ; déjà là et
#     différent : ARRET, rien d'écrit ; reçu faux : ARRET, rien d'écrit.
# B : sim : tout conforme ; nœud usi actif, USI16 créé, hub.on, zshub en on,
#     ligne W1 absente, correctif absent de /run : chacun un ARRET.
# C : on : rmmod puis modprobe mode=on, USI16 créé, trois IIO lus trois fois,
#     puis rendu (zshub retiré, USI16 défait) ; refus sans sim préalable ;
#     IIO absents : ARRET et rendu quand même.
# D : w-hub.sh : correctif extrait d'un faux boot.img (empreintes d'essai
#     non permises : le vrai seulement s'il est là), hub.sh et SHA256SUMS.
# E : interdits absents du code (devmem, i2c, gpio, hub.on écrit).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
H=$SRC/scripts/seance/hub-06/hub.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }

head -c 4000 /dev/urandom > "$T/patch"
SHA=$(sha256sum < "$T/patch" | cut -d' ' -f1)
R=$T/r; B=$T/bin; mkdir -p "$B"
cat > "$B/curl" <<EOF
#!/bin/sh
o=; while [ \$# -gt 0 ]; do [ "\$1" = -o ] && { o=\$2; shift; }; shift; done
cp "$T/servi" "\$o"
EOF
cat > "$B/dmesg" <<EOF
#!/bin/sh
cat "$T/dmesg"
EOF
cat > "$B/rmmod" <<EOF
#!/bin/sh
echo "rmmod \$*" >> "$T/cmd.log"
rm -rf "$R/sys/module/zshub" "$R/sys/bus/platform/devices/109700c0.usi" "$R"/sys/bus/iio/devices/iio:device*
EOF
cat > "$B/modprobe" <<EOF
#!/bin/sh
echo "modprobe \$*" >> "$T/cmd.log"
[ "\$2" = mode=on ] || exit 1
mkdir -p "$R/sys/module/zshub/parameters" "$R/sys/bus/platform/devices/109700c0.usi"
echo on > "$R/sys/module/zshub/parameters/mode"
[ -e "$T/sans-iio" ] && exit 0
for n in 0:zshub-accel 1:zshub-light 2:zshub-prox 3:zshub-compass; do
	d="$R/sys/bus/iio/devices/iio:device\${n%%:*}"; mkdir -p "\$d"; echo "\${n#*:}" > "\$d/name"
done
d=$R/sys/bus/iio/devices
echo 4096 > "\$d/iio:device0/in_accel_z_raw"; echo 1 > "\$d/iio:device0/in_accel_x_raw"; echo -2 > "\$d/iio:device0/in_accel_y_raw"
echo 120 > "\$d/iio:device1/in_illuminance_input"; echo 16368 > "\$d/iio:device2/in_proximity_raw"
echo 2400 > "\$d/iio:device2/in_proximity_nearlevel"; echo 0 > "\$d/iio:device2/in_proximity1_near_raw"
echo 271500 > "\$d/iio:device3/in_rot_from_north_magnetic_tilt_comp_raw"
cat "$T/matrice" > "\$d/iio:device0/in_mount_matrix"
EOF
printf '#!/bin/sh\n:\n' > "$B/sleep"
chmod +x "$B"/*
cat > "$T/dmesg.bon" <<'EOF'
[    9.1] faux_driver zshub-sim: patch: chip 0x4775b0, entry 0x800161, 445094 bytes, 486 records
[    9.1] faux_driver zshub-sim: sim: W1 exynos-usi would set SW_CONF 0x10821048 to mode 2 (SPI: 2, mask 7)
[    9.1] faux_driver zshub-sim: sim: W2 exynos-usi would clear bit 0 (RESET) of USI_CON 0x109700c4, keep the rest
[    9.1] faux_driver zshub-sim: sim: W3 spi-s3c64xx would reset and set up spi
[    9.1] faux_driver zshub-sim: sim: sensorhub would set gpa1-7: function 0xf, pull 1, drive 3
[    9.1] faux_driver zshub-sim: sim: sensorhub would set gpg0-2: function 0x1, pull 1, drive 3
[    9.2] faux_driver zshub-sim: sim: nothing written; mode=on needs x13alx's agreement (W1-W10)
[    9.2] zshub: mode=sim done (0); nothing enabled, nothing written
EOF
neuf() {	# racine du BOOT HUB=1 après démarrage, zshub en sim
	rm -rf "${R:?}"; mkdir -p "$R/proc/device-tree/soc@0/usi@109700c0" "$R/sys/module/zshub/parameters" \
		"$R/run/ztos/firmware/brcm" "$R/var/lib/ztos" "$R/sys/bus/platform/devices" "$R/sys/bus/iio/devices" "$T/h"
	printf 'disabled\0' > "$R/proc/device-tree/soc@0/usi@109700c0/status"
	echo sim > "$R/sys/module/zshub/parameters/mode"
	cp "$T/patch" "$R/run/ztos/firmware/brcm/bcm4775-shub.patch"
	cp "$T/dmesg.bon" "$T/dmesg"; cp "$T/patch" "$T/servi"; : > "$T/cmd.log"; rm -f "$T/sans-iio" "$T/h/hub.txt"
	echo '-1, 0, 0; 0, -1, 0; 0, 0, 1' > "$T/matrice"
}
lance() { HUB_AXES=${AX:-0} PATH=$B:$PATH HUB_RACINE=$R HUB_SORTIE=$T/h HUB_SUDO= HUB_ATTENTE=2 HUB_SUMS=$SHA HUB_TAILLE=4000 bash "$H" "$@" > "$T/out" 2>&1; }
arrets() { grep -c '^ARRET' "$T/out"; }
POSE=$R/var/lib/ztos/firmware/brcm/bcm4775-shub.patch

# A
neuf; lance pose 192.0.2.1
egal "A1 posé, aucun arrêt" 0 "$(arrets)"
vrai "A1b … octet pour octet, 644, pas de .new" bash -c '[ "$(stat -c %a "$1")" = 644 ] && cmp -s "$1" "$2" && [ ! -e "$1.new" ]' _ "$POSE" "$T/patch"
lance pose 192.0.2.1
vrai "A2 déjà là et juste : rien d'écrit" grep -q "déjà posé, identique" "$T/out"
echo autre > "$POSE"; lance pose 192.0.2.1
egal "A3 déjà là et différent : ARRET" 1 "$(arrets)"
egal "A3b … rien d'écrit" autre "$(cat "$POSE")"
neuf; echo faux > "$T/servi"; lance pose 192.0.2.1
egal "A4 reçu faux : ARRET" 1 "$(arrets)"
vrai "A4b … rien d'écrit" test ! -e "$POSE"
vrai "A5 FIN pose dans ~/hub.txt" grep -q '^FIN pose' "$T/h/hub.txt"

# B
neuf; lance sim
egal "B1 sim conforme : aucun arrêt" 0 "$(arrets)"
neuf; printf 'okay\0' > "$R/proc/device-tree/soc@0/usi@109700c0/status"; lance sim
egal "B2 nœud usi actif : ARRET" 1 "$(arrets)"
neuf; mkdir -p "$R/sys/bus/platform/devices/109700c0.usi"; lance sim
egal "B3 USI16 créé : ARRET" 1 "$(arrets)"
neuf; : > "$R/var/lib/ztos/hub.on"; lance sim
egal "B4 hub.on : ARRET" 1 "$(arrets)"
neuf; echo on > "$R/sys/module/zshub/parameters/mode"; lance sim
egal "B5 zshub en on : ARRET" 1 "$(arrets)"
neuf; grep -v 'sim: W1 ' "$T/dmesg.bon" > "$T/dmesg"; lance sim
egal "B6 ligne W1 absente : ARRET" 1 "$(arrets)"
neuf; rm "$R/run/ztos/firmware/brcm/bcm4775-shub.patch"; lance sim
egal "B7 correctif absent de /run : ARRET" 1 "$(arrets)"
neuf; rm -r "$R/proc/device-tree/soc@0/usi@109700c0"; lance sim
egal "B8 BOOT sans HUB=1 : ARRET" 1 "$(arrets)"

# C
neuf; lance on
egal "C1 on : aucun arrêt" 0 "$(arrets)"
egal "C1b … rmmod (sim), modprobe on, rmmod (rendre)" "rmmod zshub|modprobe zshub mode=on|rmmod zshub" "$(paste -sd'|' "$T/cmd.log")"
egal "C1c … trois lectures de chaque capteur" "3 3 3" "$(grep -c '^NOTE lumière' "$T/out") $(grep -c '^NOTE accéléromètre' "$T/out") $(grep -c '^NOTE proximité' "$T/out")"
vrai "C1d … valeurs lues" grep -q '^NOTE accéléromètre 1 : 1 -2 4096$' "$T/out"
vrai "C1e … USI16 défait à la fin" test ! -e "$R/sys/bus/platform/devices/109700c0.usi"
vrai "C1f … proximité : compte, seuil, décision du hub" grep -q '^NOTE proximité 1 : compte 16368, seuil 2400, hub 0$' "$T/out"
vrai "C1g … boussole ajoutée et lue" bash -c 'grep -q "^OK boussole ajoutée" "$1" && grep -q "^NOTE boussole 3 : 271500 millidegrés" "$1"' _ "$T/out"
vrai "C1h … axes non contrôlés sans clavier" grep -q '^NOTE axes non contrôlés' "$T/out"
# axes au clavier : le faux hub est toujours à plat (z = 4096) : la 1re
# position est juste, les trois autres sont des arrêts
neuf; AX=1 lance on < <(printf '



')
egal "C5 axes à plat : 1 juste, 3 arrêts" "1 3" "$(grep -c '^OK axes : z+' "$T/out") $(grep -c '^ARRET axes' "$T/out")"
vrai "C5b … matrice de montage contrôlée" grep -q '^OK matrice de montage : -1, 0, 0; 0, -1, 0; 0, 0, 1$' "$T/out"
neuf; echo '1, 0, 0; 0, 1, 0; 0, 0, 1' > "$T/matrice"; AX=1 lance on < <(printf '



')
vrai "C6 matrice identité : ARRET" grep -q '^ARRET matrice de montage' "$T/out"
neuf; AX=1 lance on < /dev/null
vrai "C7 pas de réponse au clavier : ARRET, rendu quand même" bash -c 'grep -q "^ARRET axes : pas de réponse" "$1" && [ "$(tail -n 1 "$2")" = "rmmod zshub" ]' _ "$T/out" "$T/cmd.log"
neuf; echo on > "$R/sys/module/zshub/parameters/mode"; lance on
egal "C2 sans sim préalable : refusé, rien lancé" "1|" "$(arrets)|$(cat "$T/cmd.log")"
neuf; : > "$T/sans-iio"; lance on
egal "C3 IIO absents : ARRET" 1 "$(arrets)"
vrai "C3b … rendu quand même" grep -qx 'rmmod zshub' <(tail -n 1 "$T/cmd.log")
neuf; rm "$R/run/ztos/firmware/brcm/bcm4775-shub.patch"; lance on
egal "C4 correctif absent : refusé, rien lancé" "1|" "$(arrets)|$(cat "$T/cmd.log")"

# D
BI=${ZT_BOOT_IMG:-$SRC/firmware/extrait/HWC1/img/boot.img}
if [ -f "$BI" ]; then
	if W_HTTP=$T/w bash "$SRC/scripts/seance/hub-06/w-hub.sh" "$BI" > "$T/wout" 2>&1; then
		OK "D1 w-hub.sh avec le vrai boot.img"
		vrai "D2 correctif servi, empreinte épinglée" test "$(sha256sum < "$T/w/hub-correctif/bcm4775-shub.patch" | cut -d' ' -f1)" = 1ee83ff2209f8e545119aa3bb63953b633a3ccd8b164a370c4259d651caf2fe5
		vrai "D3 hub.sh et SHA256SUMS" bash -c 'cd "$1" && sha256sum -c --quiet SHA256SUMS' _ "$T/w/hub"
		vrai "D4 SUMS_PC affiché" grep -qE '^SUMS_PC=[0-9a-f]{64}$' "$T/wout"
	else KO "D1 w-hub.sh"; sed 's/^/    /' "$T/wout"; fi
else
	echo "--  D boot.img de HWC1 absent ($BI) : non essayé"
fi
faux_bi=$T/faux.img; head -c 100 /dev/urandom > "$faux_bi"
if W_HTTP=$T/w2 bash "$SRC/scripts/seance/hub-06/w-hub.sh" "$faux_bi" > /dev/null 2>&1; then KO "D5 faux boot.img refusé"; else OK "D5 faux boot.img refusé"; fi
vrai "D5b … rien servi" test ! -e "$T/w2/hub-correctif/bcm4775-shub.patch"

# E
code=$(grep -v '^[[:space:]]*#' "$H")
vrai "E1 ni devmem, ni i2c, ni gpio" bash -c '! grep -qE "devmem|i2c(get|set|transfer|detect)|gpio(get|set)|/sys/class/gpio" <<<"$1"' _ "$code"
vrai "E2 hub.on jamais écrit" bash -c '! grep -qE "(>|touch|install).*hub\.on" <<<"$1"' _ "$code"
echo "== $ok OK, $ko KO (test-seance-hub-06)"
[ "$ko" = 0 ]
