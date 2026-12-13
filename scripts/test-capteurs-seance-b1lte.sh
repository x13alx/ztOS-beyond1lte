#!/bin/bash
# test-capteurs-seance-b1lte.sh : scripts/seance/capteurs.sh (téléphone) et
# scripts/seance/w-capteurs.sh (PC), partie capteurs de la séance matérielle
# unique (docs/seances/seance-capteurs-05.md, section M ; 2026-12-06).
# A : lecture du code : syntaxe, rien d'interdit, écritures seulement dans les
#     modes hub, k3 et lampe, empreinte du correctif = celle du dépôt.
# B à F : capteurs.sh lancé sur une fausse racine (CAPTEURS_RACINE), avec
#     sudo, devmem, dmesg, curl, insmod, rmmod, modinfo factices : chaque mode
#     conforme, puis des pièges (BOOT faux, batterie, son, registre changé,
#     empreinte ou vermagic faux, correctif faux, chemin déjà réglé, K3 qui
#     change 0x15, règle de la lampe absente) ; ~/capteurs.txt fini par FIN.
# G : arguments refusés.  H : w-capteurs.sh (dossier servi, refus).
# Rien n'est lancé sur le téléphone ; aucune compilation.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CS=$SRC/scripts/seance/capteurs.sh
WC=$SRC/scripts/seance/w-capteurs.sh
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0 saute=0
OK() { echo "OK  $1"; ok=$((ok + 1)); }
KO() { echo "KO  $1"; ko=$((ko + 1)); }
SAUTE() { echo "--  $1"; saute=$((saute + 1)); }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@" >/dev/null 2>&1; then KO "$n"; else OK "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu « $2 », obtenu « $3 »"; fi; }

echo "A. lecture du code"
vrai "A1 capteurs.sh : syntaxe (bash -n)" bash -n "$CS"
vrai "A2 w-capteurs.sh : syntaxe (bash -n)" bash -n "$WC"
code() { grep -v '^[[:space:]]*#' "$1"; }
faux "A3 ni i2cget/i2cset/i2cdetect, ni gpioget/gpioset/gpiomon, ni /sys/class/gpio, ni veille" \
	bash -c 'grep -v "^[[:space:]]*#" "$1" | grep -qE "i2c(get|set|detect)|gpio(get|set|mon)|/sys/class/gpio|systemctl +suspend|/sys/power/state"' _ "$CS"
faux "A4 aucun devmem dans capteurs.sh (seulement dans les blocs de lecture)" bash -c 'grep -v "^[[:space:]]*#" "$1" | grep -q devmem' _ "$CS"
faux "A5 aucune écriture dans /sys/kernel/debug" bash -c 'grep -v "^[[:space:]]*#" "$1" | grep -qE "tee[^|]*kernel/debug|>[^|]*kernel/debug"' _ "$CS"
# corps FONCTION : ses lignes, de « FONCTION() { » à la première « } » seule
corps() { awk -v f="$1()" '$1 == f { d = 1 } d { print } d && /^}$/ { exit }' "$CS"; }
egal "A6 dry=0 seulement dans m_k3 et m_lampe" "m_k3 m_lampe" \
	"$(for f in $(grep -oE '^m_[a-z0-9]+\(\)' "$CS" | tr -d '()'); do corps "$f" | grep -q 'dry=0' && echo "$f"; done | paste -sd' ')"
egal "A7 tee vers le chemin des micrologiciels seulement dans m_hub" "m_hub" \
	"$(for f in $(grep -oE '^[a-z_0-9]+\(\)' "$CS" | tr -d '()'); do corps "$f" | grep -q 'tee "\$FWP"' && echo "$f"; done | paste -sd' ')"
egal "A8 tee vers la LED : m_essai (F4, dry=1 vérifié), m_k3, m_lampe aucun" "m_essai m_k3" \
	"$(for f in $(grep -oE '^m_[a-z0-9]+\(\)' "$CS" | tr -d '()'); do corps "$f" | grep -q 'tee "\$LED' && echo "$f"; done | paste -sd' ')"
corps m_essai > "$T/essai.txt"
l1=$(grep -n '\[ "$x" = Y \]' "$T/essai.txt" | head -n 1 | cut -d: -f1)
l2=$(grep -n 'if \[ "$narret" = 0 \]; then' "$T/essai.txt" | tail -n 1 | cut -d: -f1)
l3=$(grep -n 'tee "$LED' "$T/essai.txt" | head -n 1 | cut -d: -f1)
vrai "A9 F4 seulement après dry=Y vérifié et sans arrêt" test "${l1:-0}" -gt 0 -a "${l1:-0}" -lt "${l2:-0}" -a "${l2:-0}" -lt "${l3:-0}"
h1=$(sed -n 's/^SUMS_HUB=\([0-9a-f]\{64\}\).*/\1/p' "$CS")
vrai "A10 SUMS_HUB = empreinte de capteurs-hub.md 4" grep -qF "$h1" "$SRC/docs/etudes/capteurs-hub.md"
egal "A11 TAILLE_HUB = 909779 (capteurs-hub.md)" 909779 "$(sed -n 's/^TAILLE_HUB=\([0-9]*\)$/\1/p' "$CS")"
egal "A12 registres posés par le BOOT : gpp6, gph0 et gpc0 (CAM=1) seulement" \
	"gpp6.con gpp6.pud gpp6.drv gph0.con gph0.pud gph0.drv gpc0.con gpc0.pud gpc0.drv" "$(sed -n 's/^POSES="\(.*\)"$/\1/p' "$CS")"
egal "A13 PATCH sous brcm/ (SHUB_FW_NAME du pilote)" 'brcm/bcm4775-shub.patch' \
	"$(grep -o '"brcm/bcm4775-shub.patch"' "$SRC/kernel/beyond1lte/hub/bcm4775-shub.c" | tr -d '"')"
vrai "A14 le pilote du flash nomme la LED white:torch" grep -qF 'f->torch.name = "white:torch";' "$SRC/kernel/beyond1lte/flash/s2mpb02-flash-b1lte.c"
B1DT=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-bt.dtsi
# Depuis la 0.5.2 (052-bluetooth, 644b845), le dtsi du Bluetooth porte des
# états de broches par conception (bt-uart, host-wake, bt-wake, bt-en ; relus
# par controle_dtb_bt) ; il ne déclare toujours aucun gpio-controller.
egal "A16 BT=1 : aucun gpio-controller dans le dtsi du Bluetooth" "0" \
	"$(grep -v '^[[:space:]]*\*\|^[[:space:]]*//' "$B1DT" | grep -c 'gpio-controller')"
vrai "A15 messages attendus du hub présents dans 0001 (left as is, patch asic, stopping before E1)" bash -c \
	'grep -q "left as is" "$1" && grep -q "dry: patch asic %#x" "$1" && grep -q "dry: stopping before E1, nothing written" "$1"' _ "$SRC/kernel/beyond1lte/hub/0001-ztos-beyond1lte.patch"

# ---- banc d'essai : fausse racine, commandes factices ----
B=$T/bin; mkdir -p "$B"
# copie du script, avec une empreinte de correctif factice (le vrai fichier
# reste hors dépôt) ; le reste est identique
FAUX_PATCH=$T/patch; head -c 1234 /dev/urandom > "$FAUX_PATCH"
FH=$(sha256sum < "$FAUX_PATCH" | cut -d' ' -f1)
mkdir -p "$T/tmp/capteurs"
sed -e "s/^SUMS_HUB=[0-9a-f]\{64\}/SUMS_HUB=$FH/" -e 's/^TAILLE_HUB=.*/TAILLE_HUB=1234/' "$CS" > "$T/tmp/capteurs/capteurs.sh"
egal "B0 copie de test : seules SUMS_HUB et TAILLE_HUB diffèrent" 2 "$(diff "$CS" "$T/tmp/capteurs/capteurs.sh" | grep -c '^>')"
sed -n '/^<!-- h2a-lecture:debut -->$/,/^<!-- h2a-lecture:fin -->$/p' "$SRC/docs/procedures/procedure-capteurs.md" | grep -v '^<!--\|^```' > "$T/tmp/capteurs/lectures-h2a.sh"
sed -n '/^<!-- k1-lecture:debut -->$/,/^<!-- k1-lecture:fin -->$/p' "$SRC/docs/procedures/procedure-camera.md" | grep -v '^<!--\|^```' > "$T/tmp/capteurs/lectures-k1.sh"
cat > "$B/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
# devmem ADRESSE 32 : valeur de $T/regs (« adresse valeur »), sinon 0
cat > "$B/devmem" <<EOF
#!/bin/bash
[ \$# = 2 ] || { echo "devmem : \$# arguments" >&2; exit 9; }
v=\$(awk -v a="\$1" '\$1 == a { print \$2 }' "$T/regs" 2>/dev/null | tail -n 1)
printf '0x%08X\n' "\$(( \${v:-0} ))"
EOF
cat > "$B/dmesg" <<EOF
#!/bin/bash
cat "$T/dmesg"
L="$T/rac/sys/class/leds/white:torch/brightness"
[ -f "\$L" ] && [ "\$(cat "\$L")" = 0 ] && [ -f "$T/dry1" ] && printf '%s\n' \
	's2mpb02-flash-b1lte 24-0059: dry: would write 0x14: 0x00 -> 0x02' \
	's2mpb02-flash-b1lte 24-0059: dry: would write 0x12: 0x00 -> 0xc0'
exit 0
EOF
cat > "$B/uname" <<'EOF'
#!/bin/bash
case ${1:-} in -r) echo 7.3.7-ztos0.5-beyond1lte ;; -v) echo '#80 SMP PREEMPT' ;; *) echo Linux ;; esac
EOF
cat > "$B/nmcli" <<'EOF'
#!/bin/bash
echo 'wlan0:disconnected'
EOF
printf '#!/bin/bash\nexit 0\n' > "$B/sleep"
# curl -fsS --max-time N -o FICHIER URL : copie depuis $T/srv
cat > "$B/curl" <<EOF
#!/bin/bash
echo "curl \$*" >> "$T/curl.log"
o= u=
while [ \$# -gt 0 ]; do case \$1 in -o) o=\$2; shift ;; http://*) u=\$1 ;; esac; shift; done
p=\${u#http://*:8765/}
[ -f "$T/srv/\$p" ] || exit 22
cp "$T/srv/\$p" "\$o"
EOF
cat > "$B/modinfo" <<EOF
#!/bin/bash
echo "\$(cat "$T/vermagic") SMP preempt mod_unload aarch64"
EOF
# insmod CHEMIN [dry=0] : journal, puis ce que le module poserait
cat > "$B/insmod" <<EOF
#!/bin/bash
echo "insmod \$(basename "\$1") \${2:-}" >> "$T/insmod.log"
R=$T/rac
case \$(basename "\$1") in
s2mpb02-flash-b1lte.ko)
	echo "s2mpb02_flash_b1lte 1 0 - Live 0x0" >> "\$R/proc/modules"
	mkdir -p "\$R/sys/module/s2mpb02_flash_b1lte/parameters" "\$R/sys/class/leds/white:torch"
	if [ "\${2:-}" = dry=0 ]; then echo N; rm -f "$T/dry1"; touch "$T/dry0"; else echo Y; touch "$T/dry1"; fi \
		> "\$R/sys/module/s2mpb02_flash_b1lte/parameters/dry"
	echo init > "\$R/sys/class/leds/white:torch/brightness"
	if [ -z "\${2:-}" ] && [ -f "$T/dry0" ]; then cat "$T/sboot-apres" >> "$T/dmesg"; else cat "$T/sboot" >> "$T/dmesg"; fi ;;
bcm4775-shub.ko)
	echo "bcm4775_shub 1 0 - Live 0x0" >> "\$R/proc/modules"
	mkdir -p "\$R/sys/module/bcm4775_shub/parameters"
	echo Y > "\$R/sys/module/bcm4775_shub/parameters/dry"; echo N > "\$R/sys/module/bcm4775_shub/parameters/gnss"
	cat "$T/hub-dmesg" >> "$T/dmesg" ;;
*) echo "\$(basename "\$1" .ko | tr - _) 1 0 - Live 0x0" >> "\$R/proc/modules" ;;
esac
EOF
cat > "$B/rmmod" <<EOF
#!/bin/bash
echo "rmmod \$*" >> "$T/rmmod.log"
for m in "\$@"; do sed -i "/^\$m /d" "$T/rac/proc/modules"; done
case " \$* " in *" s2mpb02_flash_b1lte "*) rm -rf "$T/rac/sys/class/leds/white:torch" "$T/rac/sys/module/s2mpb02_flash_b1lte" ;; esac
exit 0
EOF
# stat : groupe et droits de brightness comme la règle udev les pose
cat > "$B/stat" <<EOF
#!/bin/bash
if [ "\$1" = -c ] && [ "\$2" = '%G %A' ]; then echo "\$(cat "$T/droits" 2>/dev/null || echo 'video -rw-rw-r--')"; exit 0; fi
exec /usr/bin/stat "\$@"
EOF
cat > "$B/id" <<'EOF'
#!/bin/bash
[ "${1:-}" = -nG ] && [ "${2:-}" = metro ] && { echo 'metro wheel input video'; exit 0; }
exec /usr/bin/id "$@"
EOF
chmod +x "$B"/*

# racine NORMAL|ESSAI : fausse racine neuve
racine() {
	local R=$T/rac
	rm -rf "${R:?}" "$T/regs" "$T/dmesg" "$T/insmod.log" "$T/rmmod.log" "$T/curl.log" "$T/dry0" "$T/dry1" "$T/droits"
	mkdir -p "$R/proc" "$R/etc/udev/rules.d" "$R/sys/kernel/debug" "$R/sys/bus/platform/drivers/samsung-pinctrl" \
		"$R/sys/class/power_supply/max170xx_battery" "$R/sys/module/firmware_class/parameters" "$R/sys/bus/iio/devices" "$R/dev"
	echo 'console=ttySAC0 zboot.chg=reel androidboot.serialno=PIEGE' > "$R/proc/cmdline"
	echo 'VERSION="0.5 alpha"' > "$R/etc/os-release"
	echo 60 > "$R/sys/class/power_supply/max170xx_battery/capacity"
	: > "$R/proc/modules"; : > "$R/sys/module/firmware_class/parameters/path"; : > "$T/dmesg"
	install -m644 "$SRC/devices/samsung-beyond1lte/overlay/etc/udev/rules.d/90-zb1lte-lampe.rules" "$R/etc/udev/rules.d/"
	printf '%s 0x%x\n' 0x10430020 $((0x220000)) 0x10821038 4 0x10821048 2 > "$T/regs"
	echo 7.3.7-ztos0.5-beyond1lte > "$T/vermagic"
	if [ "$1" = NORMAL ]; then
		printf 'gpiochip%d: GPIOs\n' $(seq 1 20) > "$R/sys/kernel/debug/gpio"
		printf '  1:   10   0  GICv3  27 Level  arch_timer\n' > "$R/proc/interrupts"
	else
		printf 'gpiochip%d: GPIOs\n' $(seq 1 37) > "$R/sys/kernel/debug/gpio"
		printf '%s\n' '  1:   10   0  GICv3  27 Level  arch_timer' \
			' 90:    0   0  GICv3 425 Level  10430000.pinctrl' ' 91:    0   0  GICv3 426 Level  10830000.pinctrl' > "$R/proc/interrupts"
		mkdir -p "$R/sys/bus/platform/drivers/samsung-pinctrl/10430000.pinctrl" "$R/sys/bus/platform/drivers/samsung-pinctrl/10830000.pinctrl" \
			"$R/proc/device-tree/soc@0/spi@10970000" "$R/proc/device-tree/soc@0/i2c@10920000" "$R/proc/device-tree/soc@0/serial@10840000" \
			"$R/sys/bus/platform/drivers/exynos5-hsi2c/10920000.i2c" "$R/sys/bus/platform/drivers/s3c64xx-spi/10970000.spi" \
			"$R/sys/bus/i2c/devices/24-0059"
		: > "$R/sys/kernel/debug/devices_deferred"
		printf '%s\n' '[    1.0] s3c64xx-spi 10970000.spi: registered' '[    9.0] snd-zrn-abox-b1lte: loaded' > "$T/dmesg"
		# F2 : le BOOT pose gpp6 (fonction 2 sur 0 et 1)
		printf '%s 0x%x\n' 0x10830040 $((0x22)) >> "$T/regs"
	fi
}
lancer() {	# lancer ARGS... : capteurs.sh sur la fausse racine ; code dans rc
	PATH=$B:$PATH CAPTEURS_RACINE=$T/rac CAPTEURS_TMP=$T/tmp CAPTEURS_SORTIE=$T/home CAPTEURS_PAUSE=0 CAPTEURS_LAMPE=${LAMPE:-1} \
		bash "$T/tmp/capteurs/capteurs.sh" "$@" > "$T/sortie.txt" 2>&1
	rc=$?
}
dernier() { tail -n 1 "$T/home/capteurs.txt"; }
a() { grep -qF -- "$1" "$T/sortie.txt"; }
mkdir -p "$T/home"

echo "B. mode avant (BOOT normal)"
racine NORMAL; lancer avant
egal "B1 avant conforme : code 0, ~/capteurs.txt fini par « FIN avant »" "0 FIN avant" "$rc $(dernier)"
vrai "B2 FLASH_I2C_HZ et HUB_SPI_HZ (26 MHz : mux USER à OSCCLK)" bash -c 'grep -qx "FLASH_I2C_HZ=26000000" "$1" && grep -qx "HUB_SPI_HZ=26000000" "$1"' _ "$T/sortie.txt"
vrai "B3 ligne de construction du BOOT matériel (BT_UART_HZ du fichier du Bluetooth)" a "CONSTRUIRE : PERIC=1 FLASH=1 FLASH_I2C_HZ=26000000 HUB=1 HUB_SPI_HZ=26000000 BT=1 BT_UART_HZ=<BT_UART_HZ de ~/bt-lire.txt> scripts/build-boot-b1lte.sh b1lte-root-05-materiel root"
vrai "B4 recoupement K1 / avant-1" a "OK recoupement K1 / avant-1"
faux "B5 ligne de commande non recopiée (numéro de série piège)" grep -q PIEGE "$T/home/capteurs.txt"
vrai "B6 zboot.* seulement" a "zboot : zboot.chg=reel"
egal "B7 aucun insmod, aucun téléchargement" "non non" "$([ -s "$T/insmod.log" ] && echo oui || echo non) $([ -s "$T/curl.log" ] && echo oui || echo non)"
vrai "B8 relevés : avant-1, avant-2, k1, gpiochip" bash -c 'cd "$1" && [ -s avant-1.txt ] && [ -s avant-2.txt ] && [ -s k1.txt ] && [ "$(cat gpiochip-normal.txt)" = 20 ]' _ "$T/home/seance-capteurs"
cp "$T/home/seance-capteurs/avant-1.txt" "$T/avant-1.ref"; cp "$T/home/seance-capteurs/gpiochip-normal.txt" "$T/gpiochip.ref"
racine NORMAL; printf '0x10821038 0\n' >> "$T/regs"; lancer avant
vrai "B9 USI10 pas en I2C : note, pas de ligne de construction" bash -c 'grep -q "^NOTE USI10" "$1" && grep -q "CONSTRUIRE : rien" "$1"' _ "$T/sortie.txt"
racine ESSAI; lancer avant
egal "B10 piège : avant sur le BOOT d'essai → ARRET, FIN" "1 FIN avant" "$rc $(dernier)"
racine NORMAL; echo 90 > "$T/rac/sys/class/power_supply/max170xx_battery/capacity"; lancer avant
vrai "B11 piège : batterie à 90 % → ARRET" a "ARRET batterie à 90 %"
racine NORMAL; mkdir -p "$T/rac/proc/asound/card0/pcm0p/sub0"; echo 'state: RUNNING' > "$T/rac/proc/asound/card0/pcm0p/sub0/status"; lancer avant
vrai "B12 piège : son en cours → ARRET" a "ARRET son en cours"
# B12 bis : la sortie se ferme pendant l'attente, à la 4e ou à la 35e seconde, ou jamais (120 s)
cp "$B/sleep" "$T/sleep.garde"
printf '#!/bin/bash
[ "$1" = 1 ] || exit 0
echo x >> "%s"
[ "$(wc -l < "%s")" != "$(cat "%s")" ] || echo closed > "%s"
' "$T/son.n" "$T/son.n" "$T/son.fin" "$T/rac/proc/asound/card0/pcm0p/sub0/status" > "$B/sleep"
echo 4 > "$T/son.fin"; : > "$T/son.n"; echo 'state: RUNNING' > "$T/rac/proc/asound/card0/pcm0p/sub0/status"; lancer avant
vrai "B12 bis : son fini en 4 s → attendu" a "OK son coupé"
vrai "B12 bis : quatre attentes, pas plus" test "$(wc -l < "$T/son.n")" = 4
echo 0 > "$T/son.fin"; : > "$T/son.n"; echo 'state: RUNNING' > "$T/rac/proc/asound/card0/pcm0p/sub0/status"; lancer avant
vrai "B12 bis : son sans fin → ARRET" a "ARRET son en cours"
vrai "B12 bis : après 120 attentes, l'état dit toutes les 10 s avec la sortie nommée" test "$(wc -l < "$T/son.n")" = 120 -a "$(grep -c ' s : en cours : card0/pcm0p/sub0' "$T/sortie.txt")" = 12
echo 35 > "$T/son.fin"; : > "$T/son.n"; echo 'state: RUNNING' > "$T/rac/proc/asound/card0/pcm0p/sub0/status"; lancer avant
vrai "B12 ter : sortie fermée au bout de 35 s (délai de 30 s de l'image) → attendu, pas d'arrêt" test "$(wc -l < "$T/son.n")" = 35 -a "$(grep -c 'ARRET son en cours' "$T/sortie.txt")" = 0
cp "$T/sleep.garde" "$B/sleep"
racine NORMAL; printf '0x10430020 0\n' >> "$T/regs"; lancer avant
vrai "B13 piège : gpp1.con sans 0x22 → ARRET" a "ARRET gpp1.con"
racine NORMAL; printf '0x10430a00 0x1\n' >> "$T/regs"; lancer avant
vrai "B14 piège : EINT en attente non masquée (ligne ARRET de h2a_lire) → ARRET" a "ARRET h2a_lire (avant-1.txt)"

# serveur factice : modules, SHA256SUMS, correctif
serveur() {
	rm -rf "${T:?}/srv"; mkdir -p "$T/srv/capteurs" "$T/srv/hub-correctif"
	for m in industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko s2mpb02-flash-b1lte.ko; do
		echo "module $m" > "$T/srv/capteurs/$m"
	done
	cp "$T/tmp/capteurs/capteurs.sh" "$T/tmp/capteurs/lectures-h2a.sh" "$T/tmp/capteurs/lectures-k1.sh" "$T/srv/capteurs/"
	(cd "$T/srv/capteurs" && sha256sum -- * > SHA256SUMS)
	cp "$T/srv/capteurs/SHA256SUMS" "$T/tmp/capteurs/SHA256SUMS"
	cp "$FAUX_PATCH" "$T/srv/hub-correctif/bcm4775-shub.patch"
	rm -f "$T/tmp/capteurs/"*.ko; rm -rf "${T:?}/tmp/capteurs-hub"
}
sboot() {	# sboot FICHIER V12 V14 V15 : sortie de la sonde du flash
	{
		for r in 0x00:ID 0x0d:BST_CTRL 0x0e:BST_CTRL2 0x12:FLED_CTRL1 0x13:FLED_CTRL2 0x14:FLED_CUR1 0x15:FLED_TIME1 \
			0x1d:LDO_CTRL 0x22:A 0x23:B 0x2a:C 0x2d:D; do
			v=0x00; case ${r%%:*} in 0x12) v=$2 ;; 0x14) v=$3 ;; 0x15) v=$4 ;; esac
			echo "s2mpb02-flash-b1lte 24-0059: sboot: ${r%%:*} ${r#*:} = $v"
		done
		for l in BUCK2 LDO5 LDO6 LDO13 LDO16; do echo "s2mpb02-flash-b1lte 24-0059: sboot: $l off, 0 uV"; done
		echo "s2mpb02-flash-b1lte 24-0059: S2MPB02 ID 0x0c ; dry: no write"
	} > "$1"
}
sboot "$T/sboot" 0x08 0x51 0x1f
sboot "$T/sboot-apres" 0x00 0x52 0x1f
printf 's2mpb02-flash-b1lte 24-0059: dry: GPIO %s = gpio %d, left as is\n' x 1 x 2 x 3 x 4 x 5 | sed 's/^s2mpb02-flash-b1lte 24-0059/bcm4775-shub spi17.0/' > "$T/hub-dmesg"
printf '%s\n' 'bcm4775-shub spi17.0: dry: patch asic 0x4775b0, entry 0x0, 1234 bytes' \
	'bcm4775-shub spi17.0: dry: stopping before E1, nothing written' >> "$T/hub-dmesg"
essai_pret() {	# BOOT d'essai, avant fait (relevés de B1)
	racine ESSAI; serveur
	rm -rf "${T:?}/home"; mkdir -p "$T/home/seance-capteurs"
	cp "$T/avant-1.ref" "$T/home/seance-capteurs/avant-1.txt"; cp "$T/gpiochip.ref" "$T/home/seance-capteurs/gpiochip-normal.txt"
	: > "$T/home/seance-capteurs/varie.txt"
}

echo "C. mode essai (BOOT d'essai matériel)"
essai_pret; lancer essai 192.168.1.10
egal "C1 essai conforme : code 0, « FIN essai »" "0 FIN essai" "$rc $(dernier)"
vrai "C1b BT=1 : serial@10840000 relevé, sans effet sur les contrôles" a "BT=1 : serial@10840000 présent"
vrai "C2 gpp6 posé par le BOOT, rien d'autre" bash -c 'grep -q "posé par le BOOT : gpp6.con" "$1" && grep -q "OK aucun autre registre changé" "$1"' _ "$T/sortie.txt"
egal "C3 insmod : le seul pilote du flash, en dry=1" "insmod s2mpb02-flash-b1lte.ko " "$(cat "$T/insmod.log")"
vrai "C4 F4 : écritures simulées relevées" a "OK écritures simulées de 0x14 et 0x12"
vrai "C5 E-G1 : pas de spidev" a "OK E-G1 : pas de spidev"
vrai "C6 correctif rangé sous brcm/ (chemin des micrologiciels)" test -f "$T/tmp/capteurs-hub/brcm/bcm4775-shub.patch"
vrai "C7 pilote du flash retiré" grep -q 'rmmod s2mpb02_flash_b1lte' "$T/rmmod.log"
egal "C8 relevés K2 : 12 registres" 12 "$(grep -c 'sboot: 0x' "$T/home/seance-capteurs/k2.txt")"
essai_pret; echo "altéré" >> "$T/srv/capteurs/s2mpb02-flash-b1lte.ko"; lancer essai 192.168.1.10
egal "C9 piège : module altéré → ARRET, aucun insmod, modules effacés" "1 non 0" \
	"$rc $([ -s "$T/insmod.log" ] && echo oui || echo non) $(ls "$T/tmp/capteurs/" | grep -c '\.ko$')"
essai_pret; echo 7.3.7-autre > "$T/vermagic"; lancer essai 192.168.1.10
egal "C10 piège : vermagic autre → ARRET, aucun insmod" "1 non" "$rc $([ -s "$T/insmod.log" ] && echo oui || echo non)"
essai_pret; echo altere >> "$T/srv/hub-correctif/bcm4775-shub.patch"; lancer essai 192.168.1.10
egal "C11 piège : correctif autre → ARRET, aucun insmod, correctif effacé" "1 non non" \
	"$rc $([ -s "$T/insmod.log" ] && echo oui || echo non) $([ -e "$T/tmp/capteurs-hub" ] && echo oui || echo non)"
essai_pret; printf '0x108300c0 0x1\n' >> "$T/regs"; lancer essai 192.168.1.10
egal "C12 piège : gpg3.con changé → ARRET avant tout téléchargement" "1 non" "$rc $([ -s "$T/curl.log" ] && echo oui || echo non)"
vrai "C13 le registre fautif est nommé" a "gpg3.con"
essai_pret; printf ' 92:    3   0  GICv3 427 Level  10830000.pinctrl\n' >> "$T/rac/proc/interrupts"; sed -i '/ 91:/d' "$T/rac/proc/interrupts"; lancer essai 192.168.1.10
vrai "C14 piège : compteur pinctrl non nul → ARRET" a "ARRET pinctrl : 2 ligne(s), compteurs 3"
essai_pret; printf 'gpiochip%d: GPIOs\n' $(seq 1 30) > "$T/rac/sys/kernel/debug/gpio"; lancer essai 192.168.1.10
vrai "C15 piège : gpiochip autre que normal + 17 → ARRET" a "ARRET gpiochip : 30"
essai_pret; printf '%s\n' '[    2.0] snd-zrn-abox-b1lte: loaded' '[    3.0] s3c64xx-spi 10970000.spi: registered' > "$T/dmesg"; lancer essai 192.168.1.10
vrai "C16 piège : SPI17 nommé après le son (voie D) → ARRET" a "ARRET voie D : SPI17 nommé après le son"
essai_pret; printf '%s\n' '[   22.3] zson-b1lte: chargement (noyau 7.3.7)' > "$T/dmesg"; lancer essai 192.168.1.10
egal "C16b SPI17 muet au journal, son nommé (téléphone, 2026-12-07) : note, pas d'arrêt" "0 oui" "$rc $(a "NOTE voie D : SPI17 muet au journal" && echo oui)"
essai_pret; printf '0x108300e4 0xE\n' >> "$T/regs"; lancer essai 192.168.1.10
vrai "C16c piège : gph0.dat changé sans SW_CONF écrit → ARRET" a "ARRET registres changés hors gpp6/gph0 et hors avant-2 : gph0.dat"
essai_pret; printf '0x108300e4 0xE\n' >> "$T/regs"; CAPTEURS_SWCONF=1 lancer essai 192.168.1.10
egal "C16d SW_CONF écrit : gph0.dat, bits 3:0 seulement → accepté et dit" "0 oui" "$rc $(a "posé par SPI17 actif : gph0.dat" && echo oui)"
essai_pret; printf '0x108300e4 0x4E\n' >> "$T/regs"; CAPTEURS_SWCONF=1 lancer essai 192.168.1.10
vrai "C16e piège : SW_CONF écrit mais gph0-6 change aussi → ARRET" a "ARRET registres changés hors gpp6/gph0 et hors avant-2 : gph0.dat"
essai_pret; mkdir -p "$T/rac/sys/bus/spi/drivers/spidev"; lancer essai 192.168.1.10
vrai "C17 piège : spidev présent (E-G1) → ARRET" a "ARRET spidev présent"
essai_pret; racine NORMAL; lancer essai 192.168.1.10
egal "C18 piège : essai sur le BOOT normal → ARRET, rien téléchargé" "1 non" "$rc $([ -s "$T/curl.log" ] && echo oui || echo non)"
sboot "$T/sboot" 0x08 0x51 0x1f
essai_pret; echo 's2mpb02-flash-b1lte 24-0059: read of 0x14 failed' >> "$T/sboot"; lancer essai 192.168.1.10
vrai "C19 piège : lecture I2C en échec → ARRET" a "ARRET lecture I2C en échec"
sboot "$T/sboot" 0x08 0x51 0x1f
essai_pret; rmdir "$T/rac/proc/device-tree/soc@0/serial@10840000"; lancer essai 192.168.1.10
egal "C20 BOOT sans BT=1 : mêmes contrôles (gpiochip normal + 17), conforme, une note" "0 1" "$rc $(grep -c '^NOTE serial@10840000 absent' "$T/sortie.txt")"
sboot "$T/sboot" 0x08 0x51 0x1f

echo "D. mode hub (ÉCRITURE : chemin des micrologiciels, sonde à vide)"
essai_pret; lancer essai 192.168.1.10; : > "$T/insmod.log"; : > "$T/rmmod.log"; cp "$T/home/capteurs.txt" "$T/capteurs-essai.txt"
lancer hub
egal "D1 hub conforme : code 0, « FIN hub »" "0 FIN hub" "$rc $(dernier)"
egal "D2 chemin des micrologiciels écrit" "$T/tmp/capteurs-hub" "$(cat "$T/rac/sys/module/firmware_class/parameters/path")"
egal "D3 insmod : cœur IIO puis bcm4775-shub, sans dry=0" \
	"insmod industrialio.ko |insmod kfifo_buf.ko |insmod industrialio-triggered-buffer.ko |insmod bcm4775-shub.ko " "$(paste -sd'|' "$T/insmod.log")"
egal "D4 rmmod des quatre modules" "rmmod bcm4775_shub industrialio_triggered_buffer kfifo_buf industrialio" "$(cat "$T/rmmod.log")"
vrai "D5 E-G3 et E-G4 relevés" bash -c 'grep -q "OK dry=Y, gnss=N (E-G3" "$1" && grep -q "OK E-G4" "$1"' _ "$T/sortie.txt"
vrai "D6 ~/capteurs.txt garde la partie essai (ajout)" grep -q 'FIN essai' "$T/home/capteurs.txt"
: > "$T/insmod.log"; echo /ailleurs > "$T/rac/sys/module/firmware_class/parameters/path"; sed -i '/^bcm4775_shub /d' "$T/rac/proc/modules"; lancer hub
egal "D7 piège : chemin déjà réglé → ARRET, inchangé, aucun insmod" "1 /ailleurs non" \
	"$rc $(cat "$T/rac/sys/module/firmware_class/parameters/path") $([ -s "$T/insmod.log" ] && echo oui || echo non)"
: > "$T/rac/sys/module/firmware_class/parameters/path"; echo altere >> "$T/tmp/capteurs-hub/brcm/bcm4775-shub.patch"; lancer hub
egal "D8 piège : correctif altéré → ARRET, chemin non écrit" "1 " "$rc $(cat "$T/rac/sys/module/firmware_class/parameters/path")"
essai_pret; lancer essai 192.168.1.10; : > "$T/insmod.log"; sed -i 's/left as is/laisse/' "$T/hub-dmesg"; lancer hub
vrai "D9 piège : gpio non annoncés « left as is » → ARRET" a "ARRET 0 gpio « left as is »"
sed -i 's/laisse/left as is/' "$T/hub-dmesg"

echo "E. mode k3 (ÉCRITURE : torche niveau 1)"
essai_pret; lancer essai 192.168.1.10; : > "$T/insmod.log"; lancer k3
egal "E1 k3 conforme : code 0, « FIN k3 »" "0 FIN k3" "$rc $(dernier)"
egal "E2 insmod dry=0 puis relecture en dry=1" "insmod s2mpb02-flash-b1lte.ko dry=0|insmod s2mpb02-flash-b1lte.ko " "$(paste -sd'|' "$T/insmod.log")"
vrai "E3 0x12 : bit 3 à 0, autres bits comme en F3 ; 0x14 niveau 1 ; 0x15 inchangé" bash -c \
	'grep -q "OK 0x12 : bit 3 à 0" "$1" && grep -q "OK 0x14 : courant du niveau 1" "$1" && grep -q "OK 0x15 inchangé" "$1"' _ "$T/sortie.txt"
sboot "$T/sboot-apres" 0x00 0x52 0x10; rm -f "$T/dry0"; lancer k3
vrai "E4 piège : 0x15 changé → ARRET" a "ARRET 0x15 = 0x10"
sboot "$T/sboot-apres" 0x40 0x52 0x1f; rm -f "$T/dry0"; lancer k3
vrai "E5 piège : LED encore allumée (0x12 bits 7:6) → ARRET" a "ARRET 0x12 = 0x40 : bits 7:6 non nuls"
sboot "$T/sboot-apres" 0x00 0x52 0x1f
racine NORMAL; lancer k3
egal "E6 piège : k3 hors du BOOT d'essai → ARRET, aucun insmod" "1 non" "$rc $([ -s "$T/insmod.log" ] && echo oui || echo non)"

echo "F. mode lampe (ÉCRITURE : pilote du flash en vrai, tuile)"
essai_pret; lancer essai 192.168.1.10; rm -f "$T/dry0"; lancer k3; : > "$T/insmod.log"
( for i in $(seq 100); do [ -f "$T/rac/sys/class/leds/white:torch/brightness" ] && break; /bin/sleep 0.05; done; /bin/sleep 0.3; echo 4 > "$T/rac/sys/class/leds/white:torch/brightness"; /bin/sleep 0.6; echo 0 > "$T/rac/sys/class/leds/white:torch/brightness" ) &
LAMPE=2 lancer lampe; wait
egal "F1 lampe conforme : code 0, « FIN lampe »" "0 FIN lampe" "$rc $(dernier)"
[ "$rc" = 0 ] || sed -n '/F7 : lampe/,$p' "$T/sortie.txt" | head -n 25
vrai "F2 tuile : 4 puis 0 vus" a "OK tuile : 4 puis 0 vus"
egal "F3 insmod dry=0 seulement" "insmod s2mpb02-flash-b1lte.ko dry=0" "$(cat "$T/insmod.log")"
vrai "F4 pilote retiré, white:torch disparu" a "OK white:torch retiré"
: > "$T/insmod.log"; rm "$T/rac/etc/udev/rules.d/90-zb1lte-lampe.rules"; lancer lampe
egal "F5 piège : règle udev absente → ARRET, aucun insmod" "1 non" "$rc $([ -s "$T/insmod.log" ] && echo oui || echo non)"
install -m644 "$SRC/devices/samsung-beyond1lte/overlay/etc/udev/rules.d/90-zb1lte-lampe.rules" "$T/rac/etc/udev/rules.d/"
echo 'root -rw-r--r--' > "$T/droits"; LAMPE=1 lancer lampe
vrai "F6 piège : brightness pas au groupe video → ARRET, pilote retiré" bash -c 'grep -q "ARRET brightness" "$1" && grep -q "OK pilote retiré" "$1"' _ "$T/sortie.txt"
rm -f "$T/droits"; LAMPE=1 lancer lampe
vrai "F7 piège : tuile jamais touchée → ARRET" a "ARRET tuile"

echo "G. arguments"
rm -rf "${T:?}/home"; mkdir -p "$T/home"
for x in "" "essai" "essai 192.168.1" "essai 1.2.3.4;id" "k3 5" "avant x" "efface"; do
	# shellcheck disable=SC2086
	lancer $x
	egal "G refus : « $x » → code 2, rien écrit" "2 non" "$rc $([ -e "$T/home/capteurs.txt" ] && echo oui || echo non)"
done

echo "H. w-capteurs.sh (PC)"
W=$T/http
W_HTTP=$W bash "$WC" avant > "$T/w.txt" 2>&1; rc=$?
egal "H1 avant : code 0" 0 "$rc"
egal "H2 avant : capteurs.sh, lectures-h2a.sh, lectures-k1.sh et leurs empreintes" "capteurs.sh lectures-h2a.sh lectures-k1.sh" \
	"$(sed 's/^[0-9a-f]*  //' "$W/capteurs/SHA256SUMS" | paste -sd' ')"
vrai "H3 capteurs.sh servi = celui du dépôt" cmp -s "$CS" "$W/capteurs/capteurs.sh"
vrai "H4 lectures-h2a.sh = bloc de procedure-capteurs.md" cmp -s "$T/tmp/capteurs/lectures-h2a.sh" "$W/capteurs/lectures-h2a.sh"
vrai "H5 SUMS_PC affiché = empreinte de SHA256SUMS" grep -qx "SUMS_PC=$(sha256sum < "$W/capteurs/SHA256SUMS" | cut -d' ' -f1)" "$T/w.txt"
vrai "H6 serveur sur 127.0.0.1 seulement" grep -q -- '--bind 127.0.0.1 --directory' "$T/w.txt"
O=$T/out; mkdir -p "$O/b1lte-root-05-materiel.essai"
for m in industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko s2mpb02-flash-b1lte.ko; do echo "$m" > "$O/b1lte-root-05-materiel.essai/$m"; done
(cd "$O/b1lte-root-05-materiel.essai" && sha256sum -- *.ko > SHA256SUMS && echo "0000  kernel.release" >> SHA256SUMS)
CORRECTIF_HUB=$FAUX_PATCH W_HTTP=$W bash "$WC" essai "$O" > "$T/w.txt" 2>&1; rc=$?
egal "H7 piège : correctif autre que celui du dépôt → code 1, rien servi pour le hub" "1 non" "$rc $([ -e "$W/hub-correctif" ] && echo oui || echo non)"
echo altere >> "$O/b1lte-root-05-materiel.essai/bcm4775-shub.ko"
CORRECTIF_HUB=$FAUX_PATCH W_HTTP=$W bash "$WC" essai "$O" > "$T/w.txt" 2>&1; rc=$?
vrai "H8 piège : module autre que celui de la construction → code 1" bash -c '[ "$1" = 1 ] && grep -q "modules autres" "$2"' _ "$rc" "$T/w.txt"
VRAI_PATCH=$HOME/src/capteurs-05/firmware/brcm/bcm4775-shub.patch
if [ -f "$VRAI_PATCH" ]; then
	(cd "$O/b1lte-root-05-materiel.essai" && sha256sum -- *.ko > SHA256SUMS)
	W_HTTP=$W bash "$WC" essai "$O" > "$T/w.txt" 2>&1; rc=$?
	egal "H9 essai avec le vrai correctif : code 0, 8 fichiers servis" "0 8" "$rc $(wc -l < "$W/capteurs/SHA256SUMS")"
else SAUTE "H9 vrai correctif absent ($VRAI_PATCH)"; fi
W_HTTP=$W bash "$WC" essai > /dev/null 2>&1; egal "H10 essai sans OUT → code 2" 2 "$?"
mkdir -p "$W/seance" "$W/bt" "$W/modem"; echo garde > "$W/seance/micro.sh"; echo garde > "$W/modem/SUMS"
W_HTTP=$W bash "$WC" avant > /dev/null 2>&1
egal "H11 seuls capteurs/ et hub-correctif/ refaits : seance/, bt/, modem/ gardés" "0 garde garde oui" \
	"$? $(cat "$W/seance/micro.sh") $(cat "$W/modem/SUMS") $([ -d "$W/bt" ] && echo oui || echo non)"

echo "== $ok OK, $ko KO (test-capteurs-seance-b1lte, $saute sautés)"
[ "$ko" = 0 ]
