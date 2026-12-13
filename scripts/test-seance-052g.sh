#!/bin/bash
# test-seance-052g.sh : essai à vide de la séance groupée de la 0.5.2
# (scripts/telephone/seance-052g, docs/procedures/seance-052-groupee.md), dans
# WSL, contre de faux /sys, /proc, /run, de faux registres et de faux outils.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/test-seance-052g.sh
#
# Rien ne touche le PC hors d'un dossier temporaire, effacé à la fin. Quelques
# secondes (attentes réduites par SG_PAS=0).
# Adaptation propre à l'essai : la copie de releve-max77705.sh du paquet lit
# /sys, /dev, /proc et /run sous la fausse racine (sed sur la copie seulement).
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d /tmp/test-seance-052g.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
OK() { ok=$((ok + 1)); echo "OK  $*"; }
KO() { ko=$((ko + 1)); echo "KO  $*"; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu « $2 », obtenu « $3 »"; fi; }
contient() { if grep -qF -- "$2" "$3"; then OK "$1"; else KO "$1 : « $2 » absent de ${3##*/}"; sed 's/^/      /' "$3" | tail -n 25; fi; }
absent() { if grep -qF -- "$2" "$3"; then KO "$1 : « $2 » présent dans ${3##*/}"; else OK "$1"; fi; }

# --- construction du paquet ---
B=$T/construit
if bash "$REPO/scripts/telephone/seance-052g/construire.sh" "$B" > "$T/c1.log" 2>&1; then OK "construire.sh : $(tail -n 1 "$T/c1.log")"; else KO "construire.sh"; cat "$T/c1.log"; fi
s1=$(sha256sum < "$B/paquet.tgz")
bash "$REPO/scripts/telephone/seance-052g/construire.sh" "$B" > /dev/null 2>&1
egal "paquet reproductible" "$s1" "$(sha256sum < "$B/paquet.tgz")"
egal "dépôt : une seule commande d'effacement, celle des trois dossiers du paquet" 1 "$(grep -c 'rm -rf' "$B/depot.txt")"
# contre-épreuve : une partie qui écrit dans /etc est refusée
C=$T/copie; mkdir -p "$C/scripts/telephone" "$C/devices/samsung-beyond1lte/overlay/usr/local/sbin"
cp -r "$REPO/scripts/telephone/seance-052g" "$C/scripts/telephone/"; cp "$REPO/scripts/telephone/releve-max77705.sh" "$C/scripts/telephone/"; cp -r "$REPO/scripts/telephone/parties-052" "$C/scripts/telephone/"
cp "$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte" "$C/devices/samsung-beyond1lte/overlay/usr/local/sbin/"
echo 'echo 1 > /etc/ztos/bt.on' >> "$C/scripts/telephone/seance-052g/parties/fin.sh"
if bash "$C/scripts/telephone/seance-052g/construire.sh" "$T/c2" > /dev/null 2>&1; then KO "écriture dans /etc acceptée par construire.sh"; else OK "écriture dans /etc refusée par construire.sh"; fi

# --- la fausse racine ---
R=$T/r; F=$T/faux; H=$R/home/metro; D=$H/seance-052g
mkdir -p "$F" "$D" "$R/regs" "$R/i2c" "$R/dev" "$R/run/zbatt" "$R/etc/ztos" "$R/var/lib/ztos" "$R/proc/sys/kernel" "$R/proc/asound" "$R/proc/bus/input" \
	"$R/sys/devices/platform/15d60000.i2c/i2c-5" "$R/sys/bus/i2c/devices" "$R/sys/bus/serial/devices" "$R/sys/class/power_supply" "$R/sys/class/bluetooth" \
	"$R/sys/module" "$R/usr/local/sbin" "$R/usr/lib/modules/7.3.7-ztos0.5.2-beyond1lte/extra" "$R/usr/lib/ztos" "$H/releve-052/sortie"
tar -xzf "$B/paquet.tgz" -C "$D"
sed -i -e "s#/sys/bus/i2c#$R/sys/bus/i2c#g" -e "s#/dev/i2c-#$R/dev/i2c-#g" -e "s#/proc/cmdline#$R/proc/cmdline#g" -e "s#/run/#$R/run/#g" "$D/tiers/releve-max77705.sh"
ln -s "$R/sys/devices/platform/15d60000.i2c/i2c-5" "$R/sys/bus/i2c/devices/i2c-5"; : > "$R/dev/i2c-5"
echo 'console=ttySAC0 zboot.chg=reel' > "$R/proc/cmdline"; echo telephone > "$R/proc/sys/kernel/hostname"
printf 'MemAvailable:    5000000 kB\n' > "$R/proc/meminfo"; echo '900.00 100.00' > "$R/proc/uptime"
printf 'processes 1000\n' > "$R/proc/stat"
echo 'ZTOS_KERNEL="7.3.7-ztos0.5.2-beyond1lte #103"' > "$R/etc/os-release"; echo 'VERSION_ID="0.5.2"' >> "$R/etc/os-release"
for i in clock.on codec.on dvfs.on gov.on gpu.on lampe.on micro.on repos.on rtc.on session.env; do : > "$R/etc/ztos/$i"; done
: > "$R/var/lib/ztos/console-serie.on"; touch -d '2 hours ago' "$R/var/lib/ztos/console-serie.on"
cp "$D/tiers/zbt-b1lte" "$R/usr/local/sbin/zbt-b1lte"
: > "$R/usr/lib/modules/7.3.7-ztos0.5.2-beyond1lte/extra/zrn-modem-b1lte.ko"; mkdir -p "$R/usr/local/sbin" "$R/usr/local/lib/zmodemd"; printf '#!/bin/sh\n' > "$R/usr/local/sbin/zmodemd-b1lte"; chmod 755 "$R/usr/local/sbin/zmodemd-b1lte"
echo '00-01: Microphones : capture 1' > "$R/proc/asound/pcm"
mkdir -p "$R/sys/module/snd_zrn_abox_b1lte/parameters"; echo 48 > "$R/sys/module/snd_zrn_abox_b1lte/parameters/cap_gain"
: > "$T/repere"; sleep 1

# faux outils : devmem et i2ctransfer lisent les fichiers de regs/ et i2c/
cat > "$F/devmem" <<'EOF'
#!/bin/sh
echo "devmem $*" >> "$APPELS"
[ $# -eq 2 ] || { echo "ECRITURE devmem $*" >> "$APPELS"; exit 1; }
f=$REGS/$(printf '%08x' $(($1)))
if [ -r "$f" ]; then cat "$f"; else echo 0x00000000; fi
EOF
cat > "$F/i2ctransfer" <<'EOF'
#!/bin/sh
echo "i2ctransfer $*" >> "$APPELS"
f=$I2C/${3#w1@}_$4
if [ -r "$f" ]; then cat "$f"; else [ "$5" = r2 ] && echo "0x00 0x00" || echo 0x00; fi
EOF
printf '#!/bin/sh\ncat "$DMESG" 2>/dev/null\n' > "$F/dmesg"
printf '#!/bin/sh\ncat "$JZBT" 2>/dev/null\n' > "$F/journalctl"
cat > "$F/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$APPELS"
case $1 in is-active) echo active ;; --failed) cat "$ECHECS" 2>/dev/null ;; esac
exit 0
EOF
printf '#!/bin/sh\necho "poweroff" >> "$APPELS"\n' > "$F/faux-poweroff"
printf '#!/bin/sh\necho "reboot" >> "$APPELS"\n' > "$F/faux-reboot"
printf '#!/bin/sh\nshift 2; [ "$1" = -- ] && shift; exec "$@"\n' > "$F/runuser"
printf '#!/bin/sh\necho "\\"node.name\\": \\"zrn-micros\\","\n' > "$F/pw-dump"
printf '#!/bin/sh\nexit 1\n' > "$F/pgrep"
printf '#!/bin/sh\necho "hci0:	Primary controller"\necho "	addr 11:22:33:44:55:66 version 9 manufacturer 15"\n' > "$F/btmgmt"
cat > "$F/bluetoothctl" <<'EOF'
#!/bin/sh
echo "bluetoothctl $*" >> "$APPELS"
case $* in *'power on'*) echo "Changing power on succeeded" ;; *'scan on'*) echo "[NEW] Device 11:22:33:44:55:77 Casque" ;; esac
EOF
chmod 755 "$F"/*

export APPELS=$T/appels.log REGS=$R/regs I2C=$R/i2c DMESG=$T/dmesg JZBT=$T/jzbt ECHECS=$T/echecs
export SG_CHEMIN=$F:/usr/sbin:/usr/bin:/sbin:/bin SG_SYS=$R/sys SG_PROC=$R/proc SG_RUN=$R/run SG_ETC=$R/etc SG_VAR=$R/var SG_HOME=$H SG_USR=$R/usr
export SG_ID=0 SG_PAS=0 SG_ATTENTE=0 SG_ATTENTE_REBOOT=0 SG_REBOOT=$F/faux-reboot SG_POWEROFF=$F/faux-poweroff SG_SCAN=1 SG_UNAME_R=7.3.7-ztos0.5.2-beyond1lte
: > "$APPELS"; : > "$ECHECS"

reg() { echo "$2" > "$R/regs/$1"; }
i2c() { echo "$3" > "$R/i2c/$1_$2"; }
lance() {	# lance PARTIE FICHIER [TTY] : la sortie de run.sh dans FICHIER
	SG_TTY=${3:-/dev/null} bash "$D/run.sh" "$1" > "$2" 2>&1 < /dev/null
}
verdict_de() { sed -n "s/^VERDICT $1 \([A-Z]*\) .*/\1/p" "$2" | tail -n 1; }

# ---- état sous #97 (avant) ----
etat_97() {
	export SG_UNAME_V="#97 SMP PREEMPT"
	echo 1 > "$R/run/zbatt/online"; echo 95 > "$R/run/zbatt/capacity"; echo Charging > "$R/run/zbatt/status"
	reg 15850020 0x0000000F; reg 15850024 0x00000011
	rm -f "$R/i2c"/*
	i2c 0x66 0x02 0x81; i2c 0x66 0x23 0x07; i2c 0x36 0x03 "0x01 0xff"; i2c 0x36 0x18 "0xc9 0x0c"
	for a in 10802094 1080209c 10802098; do reg $a 0x00200000; done
	reg 108400c4 0x00000001; reg 108400c8 0x00000001
	reg 158500a0 0x02220000; reg 158500a8 0x03331111; reg 158500ac 0x02002222
	reg 15850040 0x000f0000; reg 15850708 0x00040000; reg 15850908 0x000000ef; reg 15850a08 0x00000000
	reg 15c30100 0x00000000; reg 15c30104 0x00000000; reg 15c30108 0x00000001
	reg 104300c0 0x00000000; reg 104300c4 0x0000000c; reg 104300c8 0x01110111; reg 104300d0 0x00002aaa; reg 104300d4 0x01111111
	for ((b = 0; b < 32; b++)); do reg $(printf '%08x' $((0x15c30900 + 4 * b))) 0x00000001; done
	printf ' 70:   4   0  gpa2   4 Edge  Power\n' > "$R/proc/interrupts"
}
etat_97
lance avant "$T/avant.txt"
egal "avant : verdict OK" OK "$(verdict_de avant "$T/avant.txt")"
contient "avant : relevé MAX77705 gardé" "a5 OK" "$T/avant.txt"
contient "avant : Bluetooth, liste A conforme" "a7 OK" "$T/avant.txt"
[ -s "$D/sortie/max-avant-cable.txt" ] && [ -s "$D/sortie/bt-avant.txt" ] && OK "avant : max-avant-cable.txt et bt-avant.txt" || KO "avant : relevés absents"
contient "avant : contrôles sur une ligne chacun (a1)" "CONTROLE avant.a1 OK" "$T/avant.txt"
absent "avant : aucune écriture devmem" "ECRITURE devmem" "$APPELS"
cp "$D/sortie/max-avant-cable.txt" "$T/max-avant.sauve"
# écarts de « avant »
i2c 0x66 0x23 0x0f; lance avant "$T/avant2.txt"
egal "avant : 0x66:0x23 différent de l'accord -> ARRET" ARRET "$(verdict_de avant "$T/avant2.txt")"
contient "avant : ARRET nommé a5" "a5 ARRET" "$T/avant2.txt"
i2c 0x66 0x23 0x07; reg 158500a0 0x02222222; lance avant "$T/avant3.txt"
contient "avant : gpq0 CON différent -> a7 ARRET" "a7 ARRET" "$T/avant3.txt"
reg 158500a0 0x02220000; export SG_UNAME_V="#103 SMP"; lance avant "$T/avant4.txt"
contient "avant : sous un autre BOOT -> a1 ARRET" "a1 ARRET" "$T/avant4.txt"
etat_97; echo 40 > "$R/run/zbatt/capacity"; lance avant "$T/avant5.txt"
contient "avant : batterie à 40 % -> a2 ARRET" "a2 ARRET" "$T/avant5.txt"
etat_97; lance avant "$T/avant.txt"; cp "$T/max-avant.sauve" "$D/sortie/max-avant-cable.txt"

# ---- état de la 0.5.2, BOOT intégré, sans bt.on (premier démarrage) ----
etat_052() {
	export SG_UNAME_V="#103 SMP PREEMPT"
	reg 15850020 0x0F00000F; reg 15850024 0x00000051
	i2c 0x66 0x23 0x0f; i2c 0x36 0x03 "0x00 0xff"
	i2c 0x36 0x06 "0x00 0x50"; i2c 0x36 0x09 "0x00 0xc8"; i2c 0x36 0x0a "0x40 0x06"; i2c 0x36 0x18 "0xc9 0x0c"
	mkdir -p "$R/sys/drv/max77705" "$R/sys/drv/simple-mfd-i2c" "$R/sys/bus/i2c/devices/5-0066/of_node" "$R/sys/bus/i2c/devices/5-0036"
	ln -sfn "$R/sys/drv/max77705" "$R/sys/bus/i2c/devices/5-0066/driver"; ln -sfn "$R/sys/drv/simple-mfd-i2c" "$R/sys/bus/i2c/devices/5-0036/driver"
	P=$R/sys/class/power_supply/max170xx_battery; mkdir -p "$P"
	echo 80 > "$P/capacity"; echo 4000000 > "$P/voltage_now"; echo 500000 > "$P/current_now"; echo 3273000 > "$P/charge_full_design"; echo Unknown > "$P/status"
	: > "$R/run/zchg.pid"
	mkdir -p "$R/sys/bus/serial/devices/serial0-0" "$R/sys/of/soc/serial@10840000/bluetooth"
	ln -sfn "$R/sys/of/soc/serial@10840000/bluetooth" "$R/sys/bus/serial/devices/serial0-0/of_node"
	reg 108400c4 0x00000000; reg 108400c8 0x00000002
	reg 158500a0 0x02222222; reg 158500a8 0x03333333; reg 158500ac 0x02000000
	reg 10840038 0x0000000f; reg 10840030 0x00000000; reg 10840034 0x0000000f; reg 10840004 0x000003c5; reg 10840008 0x00000111; reg 1084000c 0x00000000
	cat > "$DMESG" <<'EOF'
[    2.1] zboot| muic: i2c 0x66 held by the kernel (max77705), not read
[    2.2] zboot| muic: i2c 0x66 held by the kernel (max77705), not read
[    3.0] max77705 5-0066: Rev.0x2 accepted (beyond1lte)
[    3.1] 10840000.serial: ttySAC1 at MMIO 0x10840000
[    4.0] zboot| pre-root: e2fsck -p userdata : code 0 (1.2 s)
[    9.0] zboot| chg[reel]: demarre
EOF
	printf 'zbt-b1lte: SIMULATION (defaut) : rien n est lu ni ecrit\n' > "$JZBT"
	printf ' 70:   4   0  gpa2   4 Edge  Power\n 71:   0   0  gpa1   6 Level  max77705\n 80:   0   0  gpm0   0 Edge  cmgp\n' > "$R/proc/interrupts"
	printf 'N: Name="max77693-haptic"\nH: Handlers=kbd event7\nB: FF=1 0\n\n' > "$R/proc/bus/input/devices"
}
etat_052
lance systeme "$T/sys.txt"
egal "systeme : verdict OK" OK "$(verdict_de systeme "$T/sys.txt")"
contient "systeme : BOOT MAX77705=1 vu" "s2 OK" "$T/sys.txt"
contient "systeme : interrupteurs au défaut" "s11 OK" "$T/sys.txt"
contient "systeme : rien dans /etc/ztos ni etc/modifie/ztos" "s16 OK" "$T/sys.txt"
contient "systeme : codec.on de l'image, sans codec.off" "s17 OK" "$T/sys.txt"
: > "$R/var/lib/ztos/codec.off"; lance systeme "$T/sys5.txt"; rm -f "$R/var/lib/ztos/codec.off"
contient "systeme : codec.off dans /var/lib/ztos -> s17 ECART" "s17 ECART" "$T/sys5.txt"
contient "systeme : codec.off dans /var/lib/ztos -> s11 ECART" "s11 ECART" "$T/sys5.txt"
# socle S0 (shell 2, 06-socle) : une table des canaux vraisemblable dans la
# fausse SRAM (SRAM 0x02039000 + 0x7000 : chans 0x7100, 3 canaux de 72 octets)
reg 02040008 0x00007100; reg 02040018 0x00000003
for i in 0 1 2; do
	o=$((0x02039000 + 0x7100 + i * 72))
	for j in 0 4 5 6 10 11 12 13 14 17; do
		case $j in 0) v=$i ;; 4|5|6) v=0x8000 ;; 10|11|12) v=0x9000 ;; 13) v=4 ;; 14) v=16 ;; 17) v=1 ;; esac
		reg "$(printf '%08x' $((o + j * 4)))" "$(printf '0x%08x' $((v)))"
	done
done
reg 1580205c 0x00200000
echo "[    5.0] zacpm[codec]: LDO18M on" >> "$DMESG"
echo 'console=ttySAC0 zboot.chg=reel zboot.acpm=on' > "$R/proc/cmdline"
lance socle-s0 "$T/s0.txt"
v=$(verdict_de socle-s0 "$T/s0.txt")
case $v in OK|ECART) OK "socle-s0 : verdict $v, sans ARRET" ;; *) KO "socle-s0 : verdict « $v »"; tail -n 15 "$T/s0.txt" ;; esac
contient "socle-s0 : table des canaux lue" "s4 OK" "$T/s0.txt"
ls "$D"/sortie/releve-socle-s0-*.txt > /dev/null 2>&1 && OK "socle-s0 : relevé gardé dans la sortie de la séance" || KO "socle-s0 : pas de relevé"
grep -q '^devmem 0x0203[9ab]' "$APPELS" && KO "socle-s0 : lecture dans les pages qui fautent" || OK "socle-s0 : aucune lecture sous 0x0203c000"
# mfc (M0, shell 23, 06-gpu-video) : domaine éteint laissé par S-Boot
reg 15862104 0x00000001; reg 15862600 0x00000000; reg 15862604 0x00000000
echo 'console=ttySAC0 zboot.chg=reel zboot.acpm=on pd_ignore_unused clk_ignore_unused' > "$R/proc/cmdline"
: > "$APPELS"; lance mfc "$T/mfc.txt"
egal "mfc : verdict OK" OK "$(verdict_de mfc "$T/mfc.txt")"
contient "mfc : domaine relevé" "m2 OK : domaine MFC ÉTEINT" "$T/mfc.txt"
grep -qx 'MFC_PD 0 0x00000000 0x00000000' "$D/sortie/mfc-m0.txt" 2>/dev/null && OK "mfc : relevé mfc-m0.txt gardé dans la sortie" || KO "mfc : mfc-m0.txt absent ou faux"
grep -qi '^devmem 0x188' "$APPELS" && KO "mfc : lecture dans le bloc du MFC" || OK "mfc : aucune lecture dans 0x188xxxxx"
grep -q '^devmem 0x1586260[04] 32$' "$APPELS" && OK "mfc : PMU lu par la garde" || KO "mfc : PMU pas lu"
reg 15862104 0x00000000; lance mfc "$T/mfc2.txt"; reg 15862104 0x00000001
contient "mfc : G3D à 0 -> m1 ECART" "m1 ECART" "$T/mfc2.txt"
# cam (shell 13, 06-camera) : domaine ISPPRE éteint, puis allumé
reg 15862500 0x00000000; reg 15862504 0x00000000
: > "$APPELS"; lance cam "$T/cam.txt"
egal "cam : verdict OK (domaine éteint)" OK "$(verdict_de cam "$T/cam.txt")"
grep -qi '^devmem 0x17' "$APPELS" && KO "cam : lecture de 0x17… domaine éteint" || OK "cam : rien lu dans 0x17… domaine éteint"
grep -q '^CAM_I2C1_HZ=26000000$' "$D/sortie/cam-releve.txt" 2>/dev/null && OK "cam : CAM_I2C1_HZ gardé dans cam-releve.txt" || KO "cam : CAM_I2C1_HZ absent"
reg 15862500 0x00000001; reg 15862504 0x00000001
: > "$APPELS"; lance cam "$T/cam2.txt"
egal "cam : verdict OK (domaine allumé)" OK "$(verdict_de cam "$T/cam2.txt")"
grep -q '^devmem 0x17210000 32$' "$APPELS" && OK "cam : SysMMU lue domaine allumé, par la garde" || KO "cam : SysMMU pas lue"
grep -qiE '^devmem 0x172100(1[0-8])|^devmem 0x17200|^devmem 0x1087' "$APPELS" && KO "cam : FLUSH, base sécurisée ou bus lus" || OK "cam : ni FLUSH, ni base sécurisée, ni bus du capteur"
VRAI_DEVMEM=$F/devmem "$D/garde/devmem" 0x17000100 32 > /dev/null 2>&1 && OK "garde devmem : cam 0x17000100 permis, pd_isppre allumé" || KO "garde devmem : cam 0x17000100 refusé, pd_isppre allumé"
for a in 0x17210010 0x17210018 0x17200000 0x17000104 0x10870000; do VRAI_DEVMEM=$F/devmem "$D/garde/devmem" $a 32 > /dev/null 2>&1 && KO "garde devmem accepte « $a » (cam)" || OK "garde devmem refuse « $a » (cam)"; done
reg 15862500 0x00000000; reg 15862504 0x00000000
VRAI_DEVMEM=$F/devmem "$D/garde/devmem" 0x17000100 32 > /dev/null 2>&1 && KO "garde devmem : cam 0x17000100 permis pd_isppre éteint" || OK "garde devmem : cam 0x17000100 refusé, pd_isppre éteint"
: > "$R/var/lib/ztos/micro.off"; lance systeme "$T/sys2.txt"; rm -f "$R/var/lib/ztos/micro.off"
contient "systeme : témoin micro.off vu" "s11 ECART" "$T/sys2.txt"
mkdir -p "$R/run/ztos/donnees/etc/modifie/ztos"; : > "$R/run/ztos/donnees/etc/modifie/ztos/bt.on"; lance systeme "$T/sys3.txt"; rm -f "$R/run/ztos/donnees/etc/modifie/ztos/bt.on"
contient "systeme : bt.on dans etc/modifie vu" "s16 ECART" "$T/sys3.txt"
: > "$R/etc/ztos/bt.off"; lance systeme "$T/sys4.txt"; rm -f "$R/etc/ztos/bt.off"
contient "systeme : bt.off dans /etc/ztos vu" "s16 ECART" "$T/sys4.txt"
lance max77705 "$T/max.txt"
egal "max77705 : verdict OK" OK "$(verdict_de max77705 "$T/max.txt")"
contient "max77705 : relevé après = accord" "m9 OK" "$T/max.txt"
contient "max77705 : noyau et puce d'accord" "m12 OK" "$T/max.txt"
i2c 0x66 0x10 0x01; lance max77705 "$T/max2.txt"; rm -f "$R/i2c/0x66_0x10"
contient "max77705 : un autre registre changé -> m9 ARRET" "m9 ARRET" "$T/max2.txt"
reg 15850024 0x00000011; lance max77705 "$T/max3.txt"; reg 15850024 0x00000051
contient "max77705 : gpa1-6 niveau 0 -> m7 ARRET" "m7 ARRET" "$T/max3.txt"
sed -i 's/ 71:   0   0/ 71: 900   0/' "$R/proc/interrupts"; lance max77705 "$T/max4.txt"; sed -i 's/ 71: 900   0/ 71:   0   0/' "$R/proc/interrupts"
contient "max77705 : compteur qui monte -> m4 ARRET" "m4 ARRET" "$T/max4.txt"
# essai 6 : sans câble (terminal), puis rebranché
cp "$D/sortie/max-avant-cable.txt" "$H/releve-052/sortie/2a-max77705-sans-cable.txt"
sed -i 's/^0x66:0x23 .*/0x66:0x23 0x07/; s/^0x36:0x03 .*/0x36:0x03 0xff01/' "$H/releve-052/sortie/2a-max77705-sans-cable.txt"
echo 0 > "$R/run/zbatt/online"; echo Discharging > "$R/run/zbatt/status"
lance max-sans-cable "$T/msc.txt"
egal "max-sans-cable : verdict OK" OK "$(verdict_de max-sans-cable "$T/msc.txt")"
echo 1 > "$R/run/zbatt/online"; echo Charging > "$R/run/zbatt/status"
lance max-sans-cable "$T/msc2.txt"
contient "max-sans-cable : câble encore vu -> c1 ARRET" "c1 ARRET" "$T/msc2.txt"
rm -f "$D"/sortie/max-sans-cable-*.txt; echo 0 > "$R/run/zbatt/online"; echo Discharging > "$R/run/zbatt/status"; lance max-sans-cable "$T/msc.txt"
echo 1 > "$R/run/zbatt/online"; echo Charging > "$R/run/zbatt/status"
lance max-rebranche "$T/mr.txt"
egal "max-rebranche : verdict OK" OK "$(verdict_de max-rebranche "$T/mr.txt")"
contient "max-rebranche : verdict sans câble repris" "r1 OK : sans câble" "$T/mr.txt"
# vibreur (marche 3, shell 33) : le VRAI zvib-b1lte de 9d15b28 pour « lire »
# (par les gardes de la séance), un faux « charger » (il pose une valeur dans
# TCON, comme le ferait la sonde de pwm-samsung, pour que le diff la montre)
# source : celui du dépôt quand la marche 3 y est fusionnée ; sinon ZVIB_REF
# (copie de 052-max77705-m3 à 9d15b28, passée à la main) ; sinon KO
ZS=$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zvib-b1lte; [ -r "$ZS" ] || ZS=${ZVIB_REF:-}
if [ -n "$ZS" ] && [ -r "$ZS" ]; then cp "$ZS" "$R/usr/local/sbin/zvib-b1lte"; chmod 755 "$R/usr/local/sbin/zvib-b1lte"; OK "vibreur : zvib-b1lte réel pris ($( [ "$ZS" = "${ZVIB_REF:-}" ] && echo ZVIB_REF || echo dépôt))"
else KO "vibreur : zvib-b1lte introuvable (ni dans le dépôt ni ZVIB_REF)"; fi
export SG_ZVIB=$R/usr/local/sbin/zvib-b1lte ZV_DONNEES=$R/var/lib/ztos ZV_ZTOS=$R/etc/ztos ZV_SYS=$R/sys ZV_DT=$R/dt ZV_ETAT=$T/zv ZV_RUN=$R/run ZV_KMSG=/dev/null
printf '#!/bin/sh\necho "zvib-charger" >> "$APPELS"\necho "zvib-b1lte: MODE REEL (/var/lib/ztos/vibreur.on)"\necho 0x00000a00 > "$REGS/10510008"\necho "zvib-b1lte: vibreur charge"\n' > "$F/faux-zvib-charger"; chmod 755 "$F/faux-zvib-charger"
echo o > "$T/tty-o"; echo n > "$T/tty-n"
for p in 0x00100000:MANUAL1-CG0 0x00000000:MANUAL0-HWACG0 0x00200000:MANUAL0-CG1-HWACG0; do
	reg 10402020 ${p%%:*}; : > "$APPELS"
	SG_ZVIB_CHARGER=$F/faux-zvib-charger lance vibreur "$T/vib0.txt" "$T/tty-o"
	contient "vibreur : porte ${p#*:} -> horloge du PWM coupée" "v0 ECART : horloge du PWM coupée : vibreur hors de la 0.5.2" "$T/vib0.txt"
	grep -q '^devmem 0x1051' "$APPELS" && KO "vibreur : PWM lu, porte ${p#*:}" || OK "vibreur : rien lu dans le PWM, porte ${p#*:}"
	grep -q 'zvib' "$APPELS" || ! grep -q 'ECRITURE\|QUESTION' "$T/vib0.txt" && OK "vibreur : ni lire, ni question, ni écriture, porte ${p#*:}" || KO "vibreur : action porte ${p#*:}"
done
[ ! -e "$R/var/lib/ztos/vibreur.on" ] && OK "vibreur : aucun témoin porte coupée" || KO "vibreur : témoin posé porte coupée"
reg 10402020 0x10000000; : > "$APPELS"
lance vibreur "$T/vibh.txt" "$T/tty-n"
contient "vibreur : MANUAL 0, HWACG 1 -> porte ouverte (automatique)" "v0 OK : horloge du PWM ouverte (automatique" "$T/vibh.txt"
reg 10402020 0x00300000; reg 10510004 0x00000101; : > "$APPELS"
lance vibreur "$T/vib1.txt" "$T/tty-n"
contient "vibreur : MANUAL 1, CG_VAL 1 -> porte ouverte (à la main)" "v0 OK : horloge du PWM ouverte (à la main" "$T/vib1.txt"
contient "vibreur : PWM lu, v1 OK" "v1 OK" "$T/vib1.txt"
egal "vibreur : neuf mots du PWM lus par la partie (et ceux de lire), par la garde" 0 "$(grep '^devmem 0x1051' "$APPELS" | grep -vc ' 32$')"
contient "vibreur : zvib-b1lte lire (avant), le vrai, par les gardes" "v7 OK : zvib-b1lte lire (avant)" "$T/vib1.txt"
grep -q '^pwm tcfg1 : 0x10510004 = 0x00000101$' "$D/sortie/zvib-lire-avant.txt" && OK "vibreur : zvib-lire-avant.txt gardé, PWM lu par zvib" || KO "vibreur : zvib-lire-avant.txt"
contient "vibreur : « n » -> rien posé ni chargé" "PAS FAITE : réponse de x13alx" "$T/vib1.txt"
absent "vibreur : aucune ECRITURE sans « o »" "ECRITURE" "$T/vib1.txt"
: > "$APPELS"; SG_ZVIB_CHARGER=$F/faux-zvib-charger lance vibreur "$T/vib2.txt" "$T/tty-o"
contient "vibreur : VB1 pose /var/lib/ztos/vibreur.on" "ECRITURE VB1 : pose $R/var/lib/ztos/vibreur.on" "$T/vib2.txt"
contient "vibreur : VB2, la commande du shell 33 lancée" "zvib-charger" "$APPELS"
contient "vibreur : VB2, « MODE REEL » et « vibreur charge » vus, entrée haptic" "v3 OK : vibreur chargé : « MODE REEL (/var/lib/ztos/vibreur.on) », « vibreur charge », /dev/input/event7" "$T/vib2.txt"
contient "vibreur : VB3 annoncée" "ECRITURE VB3 : vibration" "$T/vib2.txt"
contient "vibreur : refus propre sans vrai appareil" "v4 ECART" "$T/vib2.txt"
contient "vibreur : zvib-b1lte lire (après) et diff" "v8 OK : zvib-b1lte lire (après)" "$T/vib2.txt"
grep -q '^> pwm tcon : 0x10510008 = 0x00000a00$' "$D/sortie/zvib-lire.diff" && OK "vibreur : le diff montre TCON changé" || KO "vibreur : diff sans TCON"
contient "vibreur : VB4 retire le témoin" "ECRITURE VB4 : retire $R/var/lib/ztos/vibreur.on" "$T/vib2.txt"
[ ! -e "$R/var/lib/ztos/vibreur.on" ] && [ ! -e "$R/etc/ztos/vibreur.on" ] && OK "vibreur : témoin retiré, rien dans /etc/ztos" || KO "vibreur : témoin resté"
printf '#!/bin/sh\necho "zvib-b1lte: SIMULATION (defaut)"\n' > "$F/faux-zvib-dry"; chmod 755 "$F/faux-zvib-dry"
SG_ZVIB_CHARGER=$F/faux-zvib-dry lance vibreur "$T/vib4.txt" "$T/tty-o"
contient "vibreur : entrée là mais pas « MODE REEL » -> v3 ECART" "v3 ECART : entrée /dev/input/event7, mais" "$T/vib4.txt"
reg 10510008 0x00000000
VRAI_DEVMEM=$F/devmem "$D/garde/devmem" 0x10510000 32 > /dev/null 2>&1 && OK "garde devmem : PWM permis, porte ouverte à la main" || KO "garde devmem : PWM refusé, porte ouverte"
reg 10402020 0x10000000
VRAI_DEVMEM=$F/devmem "$D/garde/devmem" 0x10510000 32 > /dev/null 2>&1 && OK "garde devmem : PWM permis, porte automatique" || KO "garde devmem : PWM refusé, porte automatique"
for a in 0x10510024 0x10510044 0x10402024 0x10400000; do VRAI_DEVMEM=$F/devmem "$D/garde/devmem" $a 32 > /dev/null 2>&1 && KO "garde devmem accepte « $a » (vibreur)" || OK "garde devmem refuse « $a » (vibreur)"; done
for p in 0x00100000 0x00000000 0x00200000; do
	reg 10402020 $p
	VRAI_DEVMEM=$F/devmem "$D/garde/devmem" 0x10510000 32 > /dev/null 2>&1 && KO "garde devmem : PWM permis, porte $p" || OK "garde devmem : PWM refusé, porte $p"
done
reg 10402020 0x00300000
v=$(python3 -I -B -c "import importlib.util as u; s=u.spec_from_file_location('v','$D/vibreur.py'); m=u.module_from_spec(s); s.loader.exec_module(m); print(hex(m.EVIOCSFF), hex(m.EVIOCRMFF), m.FF_EFFECT.size, m.INPUT_EVENT.size, m.effet(300)[10:12].hex(), m.effet(300)[16:20].hex())")
egal "vibreur.py : EVIOCSFF, EVIOCRMFF, tailles, durée et forces aux bons décalages" "0x40304580 0x40044581 48 24 2c01 00c000c0" "$v"
mv "$R/proc/bus/input/devices" "$T/devices"; SG_ZVIB_CHARGER=true lance vibreur "$T/vib3.txt" "$T/tty-o"
contient "vibreur : pas d'entrée haptic après chargement -> v3 ECART" "v3 ECART : vibreur pas chargé" "$T/vib3.txt"
[ ! -e "$R/var/lib/ztos/vibreur.on" ] && OK "vibreur : témoin retiré même sans entrée" || KO "vibreur : témoin resté sans entrée"
mv "$T/devices" "$R/proc/bus/input/devices"
# Bluetooth, essai C
lance bt-c "$T/btc.txt"
egal "bt-c : verdict OK" OK "$(verdict_de bt-c "$T/btc.txt")"
contient "bt-c : liste A conforme" "b5 OK" "$T/btc.txt"
reg 15c30108 0x00000000; lance bt-c "$T/btc2.txt"; reg 15c30108 0x00000001
contient "bt-c : gpm8 changé hors liste A -> b5 ARRET" "b5 ARRET" "$T/btc2.txt"
reg 108400c8 0x00000003; lance bt-c "$T/btc3.txt"; reg 108400c8 0x00000002
contient "bt-c : USI_OPTION 0x3 -> b5 ARRET" "USI_OPTION=0x00000003" "$T/btc3.txt"
# bt-on : témoin et redémarrage
: > "$APPELS"; lance bt-on "$T/bton.txt"; sleep 0.3
egal "bt-on : verdict OK" OK "$(verdict_de bt-on "$T/bton.txt")"
[ -f "$R/var/lib/ztos/bt.on" ] && OK "bt-on : témoin posé dans /var/lib/ztos" || KO "bt-on : témoin absent"
[ ! -e "$R/etc/ztos/bt.on" ] && [ ! -e "$R/run/ztos/donnees/etc/modifie/ztos/bt.on" ] && OK "bt-on : rien dans /etc/ztos ni etc/modifie" || KO "bt-on : bt.on posé hors de /var/lib/ztos"
contient "bt-on : W1 nomme /var/lib/ztos" "ECRITURE W1 : pose $R/var/lib/ztos/bt.on" "$T/bton.txt"
contient "bt-on : W1 et W2 annoncées" "ECRITURE W2" "$T/bton.txt"
contient "bt-on : extinction demandée (SIM posée téléphone éteint)" "poweroff" "$APPELS"
contient "bt-on : W2 annoncée comme extinction" "ECRITURE W2 : extinction" "$T/bton.txt"
# Bluetooth, essai D
reg 15c30100 0x00000001; reg 15c30108 0x00000000; reg 15c30104 0x00000001
reg 104300c0 0x00000001; reg 104300c8 0x01110110; reg 104300d0 0x00002aab; reg 104300d4 0x01111110; reg 104300c4 0x0000000d
reg 15850040 0x000ff000; reg 15850708 0x00043000; reg 15850908 0x000000e7
reg 10840000 0x00000003; reg 10840004 0x0000f3c5; reg 10840008 0x00000131; reg 1084000c 0x00000011; reg 10840038 0x0000000e
mkdir -p "$R/sys/class/bluetooth/hci0"
printf 'zbt-b1lte: appareil : serial0-0 (serial@10840000/bluetooth)\nzbt-b1lte: brcm/BCM4362A2.hcd -> bcm4375B1_semco_sem.hcd\nzbt-b1lte: veille de la puce interdite (power/control = on)\nzbt-b1lte: adresse posee (xx) apres 2 s\nzbt-b1lte: Bluetooth charge (hci0, x)\n' > "$JZBT"
echo "[ 20.0] Bluetooth: hci0: BCM: BCM4362A2 'brcm/BCM4362A2.hcd' Patch" >> "$DMESG"
lance bt-d "$T/btd.txt"
egal "bt-d : verdict OK" OK "$(verdict_de bt-d "$T/btd.txt")"
absent "bt-d : adresse jamais affichée" "11:22:33:44:55:66" "$T/btd.txt"
absent "bt-d : adresse jamais dans la sortie gardée" "11:22:33:44:55:66" "$(ls -t "$D"/sortie/bt-d-*.txt | head -n 1)"
reg 15850908 0x000000f7; lance bt-d "$T/btd2.txt"; reg 15850908 0x000000e7
contient "bt-d : Power masqué -> d10 ARRET" "d10 ARRET" "$T/btd2.txt"
# bt-off, bt-f
lance bt-off "$T/btoff.txt"; sleep 0.3
egal "bt-off : verdict OK" OK "$(verdict_de bt-off "$T/btoff.txt")"
[ ! -e "$R/var/lib/ztos/bt.on" ] && [ -f "$R/var/lib/ztos/bt.off" ] && OK "bt-off : bt.on retiré, bt.off posé" || KO "bt-off : témoins"
rm -rf "$R/sys/class/bluetooth/hci0"; reg 15c30100 0x00000000; reg 15c30104 0x00000000
printf 'zbt-b1lte: desactive (zboot.bt=off ou x/bt.off)\n' > "$JZBT"
lance bt-f "$T/btf.txt"
egal "bt-f : verdict OK" OK "$(verdict_de bt-f "$T/btf.txt")"
echo 85 > "$R/run/zbatt/capacity"; lance bt-f "$T/btf2.txt"; echo 95 > "$R/run/zbatt/capacity"
contient "bt-f : batterie sous 90 % -> e5 ARRET" "e5 ARRET" "$T/btf2.txt"
lance bt-on "$T/bton2.txt"
contient "bt-on : refusé tant que bt.off est là" "o1 ARRET" "$T/bton2.txt"
[ ! -e "$R/var/lib/ztos/bt.on" ] && OK "bt-on refusé : rien posé" || KO "bt-on refusé : bt.on posé"
# fin, recovery-retour
lance fin "$T/fin.txt"
egal "fin : verdict OK" OK "$(verdict_de fin "$T/fin.txt")"
[ ! -e "$R/var/lib/ztos/bt.off" ] && OK "fin : bt.off retiré" || KO "fin : bt.off resté"
egal "fin : /var/lib/ztos ne garde que console-serie.on" "console-serie.on" "$(ls -A "$R/var/lib/ztos" | paste -sd " ")"
contient "fin : rien hors de /var/lib/ztos" "n4 OK" "$T/fin.txt"
lance recovery-retour "$T/rr.txt"
egal "recovery-retour : verdict OK" OK "$(verdict_de recovery-retour "$T/rr.txt")"
# parties du shell 11 (p052) : le paquet les porte telles quelles ; ici, un faux
# micro.sh et un faux modem.sh à la place des vrais (leurs propres essais :
# test-parties-052-micro.sh, test-parties-052-modem.sh)
(cd "$D/parties-052" && sha256sum -c --quiet SHA256SUMS) > /dev/null 2>&1 && OK "paquet : parties-052 du shell 11, SHA256SUMS vérifiées" || KO "paquet : parties-052 absent ou altéré"
cmp -s "$D/parties-052/modem/modem.sh" "$REPO/scripts/telephone/parties-052/modem/modem.sh" && OK "paquet : modem.sh identique au dépôt" || KO "paquet : modem.sh différent"
for c in micro/micro.sh modem/modem.sh; do cp "$D/parties-052/$c" "$T/vrai-${c##*/}"; cat > "$D/parties-052/$c" <<'EOF'
echo "args $*" >> "$APPELS"; echo "sortie $PARTIES_SORTIE" >> "$APPELS"
echo ">>> PARLE NORMALEMENT <<<"
case ${FAUX_VERDICT:-CONFORME} in RIEN) exit 1 ;; esac
echo "== verdict : faux ${FAUX_VERDICT:-CONFORME} : ligne de la partie"; echo FIN
EOF
done
for p in micro-gain micro-veille modem-prepare modem-sim modem-reel modem-reprise modem-tiroir modem-mesures modem-arret; do
	: > "$APPELS"; lance $p "$T/$p.txt"
	egal "$p : CONFORME -> verdict OK" OK "$(verdict_de $p "$T/$p.txt")"
done
: > "$APPELS"; lance micro-veille "$T/mv.txt"; contient "micro-veille : appel « veille »" "args veille" "$APPELS"
: > "$APPELS"; lance modem-reel "$T/mr.txt"; contient "modem-reel : reel demarrer-modem" "args reel demarrer-modem" "$APPELS"
contient "p052 : sortie du shell 11 dans la sortie de la séance" "sortie $D/sortie/parties-052" "$APPELS"
contient "p052 : consigne à x13alx transmise" ">>> PARLE NORMALEMENT <<<" "$T/mr.txt"
: > "$APPELS"; lance modem-mesures "$T/mm.txt"; contient "modem-mesures : mesures 60 (T10)" "args mesures 60" "$APPELS"
for v in ECART:ECART ARRET:ARRET INTERROMPU:ARRET RIEN:ARRET; do
	export FAUX_VERDICT=${v%%:*}; lance modem-tiroir "$T/mt-${v%%:*}.txt"; unset FAUX_VERDICT
	egal "p052 : ${v%%:*} -> verdict ${v#*:}" "${v#*:}" "$(verdict_de modem-tiroir "$T/mt-${v%%:*}.txt")"
done
ls "$D/sortie"/.p052-* > /dev/null 2>&1 && KO "p052 : fichier provisoire resté" || OK "p052 : aucun fichier provisoire resté"
cp "$T/vrai-micro.sh" "$D/parties-052/micro/micro.sh"; cp "$T/vrai-modem.sh" "$D/parties-052/modem/modem.sh"

# ---- gardes et règles ----
G=$D/garde
export VRAI_DEVMEM=$F/devmem VRAI_I2CTRANSFER=$F/i2ctransfer
"$G/devmem" 0x15850024 32 > /dev/null 2>&1 && OK "garde devmem : lecture de gpa1 permise" || KO "garde devmem : lecture de gpa1 refusée"
for a in 0x0203c000 0x02068ffc 0x15802000 0x15900010 0x1590002c; do "$G/devmem" $a 32 > /dev/null 2>&1 && OK "garde devmem : socle $a permis" || KO "garde devmem : socle $a refusé"; done
for a in 0x02039000 0x0203b000 0x02069000 0x15900008 0x1590000c 0x1590001c 0x15900020 0x15803000; do "$G/devmem" $a 32 > /dev/null 2>&1 && KO "garde devmem accepte « $a » (socle)" || OK "garde devmem refuse « $a » (socle)"; done
for a in "0x15850024 32 0x1" "0x10840014 32" "0x10840024 32" "0x12345678 32" "0x15850024 8" "0x15850026 32"; do
	"$G/devmem" $a > /dev/null 2>&1 && KO "garde devmem accepte « $a »" || OK "garde devmem refuse « $a »"
done
"$G/i2ctransfer" -y 5 w1@0x66 0x23 r1 > /dev/null 2>&1 && OK "garde i2ctransfer : pointeur puis lecture permis" || KO "garde i2ctransfer : lecture refusée"
for a in "-y 5 w1@0x66 0x22 r1" "-y 5 w1@0x25 0x03 r1" "-f -y 5 w1@0x66 0x23 r1" "-y 5 w2@0x66 0x23 0x01" "-y 5 w1@0x48 0x00 r1"; do
	"$G/i2ctransfer" $a > /dev/null 2>&1 && KO "garde i2ctransfer accepte « $a »" || OK "garde i2ctransfer refuse « $a »"
done
for n in i2cset modprobe mount dd btattach; do "$G/$n" x > /dev/null 2>&1 && KO "garde $n accepté" || OK "garde $n refusé"; done
absent "aucune écriture devmem dans toute la séance" "ECRITURE devmem" "$APPELS"
grep -q '^i2ctransfer .*w[2-9]@\|^i2cset' "$APPELS" && KO "une écriture I2C" || OK "aucune écriture I2C dans toute la séance"
SG_ID=1000 bash "$D/run.sh" systeme > "$T/nonroot.txt" 2>&1
contient "run.sh : refus sans sudo" "REFUS : à lancer avec sudo" "$T/nonroot.txt"
bash "$D/run.sh" rien > "$T/inconnue.txt" 2>&1
contient "run.sh : partie inconnue refusée" "partie inconnue" "$T/inconnue.txt"
# rien d'écrit hors de la séance et des témoins
n=$(find "$R" -newer "$T/repere" -type f ! -path "$D/*" ! -path "$R/var/lib/ztos/*" ! -path "$R/regs/*" ! -path "$R/i2c/*" ! -path "$R/sys/*" ! -path "$R/proc/*" ! -path "$R/run/*" ! -path "$H/releve-052/*" ! -path "$R/usr/local/sbin/zvib-b1lte" > "$T/hors"; wc -l < "$T/hors")
egal "rien d'écrit hors du dossier de la séance et des témoins" 0 "$n"; sed "s|^|      hors : |" "$T/hors"
n=$(find "$R/etc" "$R/run/ztos/donnees/etc" -newer "$T/repere" -type f 2>/dev/null | wc -l)
egal "rien d'écrit dans /etc ni dans etc/modifie des données" 0 "$n"
grep -lE '(^|[^x])([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' "$D"/sortie/*.txt > "$T/mac" 2>/dev/null
[ -s "$T/mac" ] && KO "adresse MAC dans la sortie : $(cat "$T/mac")" || OK "aucune adresse MAC dans la sortie"
grep -l telephone "$D"/sortie/*.txt > "$T/hote" 2>/dev/null
[ -s "$T/hote" ] && KO "nom de la machine dans la sortie" || OK "nom de la machine masqué"

echo "== test-seance-052g : $ok OK, $ko KO"
[ "$ko" = 0 ]
