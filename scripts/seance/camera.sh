#!/bin/bash
# camera.sh : caméra avant, suite de K4 (branche camera-051, décision de x13alx
# du 2026-12-06 ; docs/procedures/procedure-camera.md section 6).
#
# Tourne sur le téléphone (bash, utilisateur avec sudo), depuis le dossier où
# il a été copié avec cam-avant-b1lte.ko, s2mpb02-flash-b1lte.ko et
# SHA256SUMS (essai seulement ; empreintes vérifiées avant chaque insmod).
#
#   bash camera.sh avant    BOOT normal : lectures seulement (K1, horloges de
#                           I2C_CAM2 et de l'USI10) ; ligne CONSTRUIRE
#   bash camera.sh essai    BOOT d'essai CAM=1 : lectures, module en dry=1
#                           (journal seulement), puis, après un « oui » tapé
#                           pour chaque étape : marche (dry=0), identité du
#                           S5K3J1 (deux lectures I2C), arrêt, relecture
#
# Écrit ~/camera.txt (un fichier neuf par lancement ; l'ancien va dans
# ~/seance-camera/), terminé par « VERDICT » puis « FIN ». Une ligne
# « ARRET » arrête : rien n'est écrit après elle ; on note, x13alx décide.
#
# Jamais : devmem à trois arguments, i2cget, i2cset, i2cdetect, gpioget,
# gpioset, /sys/class/gpio, écriture dans /sys/kernel/debug, veille. Aucune
# adresse MAC, aucun IMEI ni numéro de série dans la sortie (règle 3) : la
# ligne de commande du noyau n'est pas recopiée, seulement ses zboot.*.
set -u

R=${CAMERA_RACINE:-}			# racine du système (vide sur le téléphone ; tests)
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
C=${CAMERA_MODULES:-$ICI}		# cam-avant-b1lte.ko, s2mpb02-flash-b1lte.ko, SHA256SUMS
SORTIE=${CAMERA_SORTIE:-$HOME}
TTY=${CAMERA_TTY:-/dev/tty}		# les « oui » sont lus ici, jamais dans un tube
ATTENTE=${CAMERA_ATTENTE:-1}		# secondes laissées au noyau après chaque écriture
OUT=$SORTIE/camera.txt
REL=$SORTIE/seance-camera
MOD_CAM=cam-avant-b1lte.ko
MOD_FLASH=s2mpb02-flash-b1lte.ko
DEV=1a24300c.camera
SYSC=$R/sys/bus/platform/drivers/cam-avant-b1lte/$DEV
PARC=$R/sys/module/cam_avant_b1lte/parameters

narret=0
arret() { echo "ARRET $*"; narret=$((narret + 1)); }
ok() { echo "OK $*"; }
note() { echo "NOTE $*"; }
# refus : x13alx n'a pas dit « oui » à l'écriture qui est le but de l'étape
nrefus=0
refus() { echo "REFUS $*"; nrefus=$((nrefus + 1)); }
titre() { echo; echo "== $*"; }

usage() { echo "usage : bash camera.sh avant | essai" >&2; exit 2; }

# --- bloc k1-lecture de procedure-camera.md 2.2, tel quel ---
# r NOM ADRESSE : une lecture (devmem à deux arguments), valeur dans v
r() { v=$(sudo devmem "$2" 32) || { echo "ARRET lecture $1 $2"; return 1; }; printf '%-24s %s %s\n' "$1" "$2" "$v"; }
# porte NOM ADRESSE : code 1 si MANUAL (bit 20) = 1 et CG_VAL (bit 21) = 0
porte() { r "$1" "$2" || return 1; [ $(( (v >> 20) & 3 )) -ne 1 ] || { echo "FERMEE $1"; return 1; }; }
k1_lire() {
	echo "== domaine ISPPRE (PMU) : rien n'est lu dans le domaine"
	r pd_isppre.config 0x15862500 || return 1
	r pd_isppre.status 0x15862504 || return 1
	if [ $(( v & 1 )) -eq 1 ]; then echo "ISPPRE ALLUME"; else echo "ISPPRE ETEINT"; fi
	echo "== CMU_CMU : CIS_CLK1 (avant), CIS_CLK0, bus de l'ISPPRE"
	r cmu.cis_clk1.mux 0x1a241014 || return 1
	r cmu.cis_clk1.div 0x1a241810 || return 1
	r cmu.cis_clk1.gate 0x1a24202c || return 1
	r cmu.cis_clk1.qch 0x1a24300c || return 1
	r cmu.cis_clk0.qch 0x1a243008 || return 1
	r cmu.isppre_bus.mux 0x1a241094 || return 1
	r cmu.isppre_bus.div 0x1a241884 || return 1
	r cmu.isppre_bus.gate 0x1a2420a0 || return 1
	echo "== portes GPIO (comme H2a)"
	porte cmu_peric0.gpio_pclk 0x10402018 || echo "GPIO_PERIC0 ferme : a noter"
	porte cmu_peric1.gpio_pclk 0x10802030 || echo "GPIO_PERIC1 ferme : a noter"
	echo "== CMU_PERIC1 : I2C_CAM2 (capteur avant)"
	r peric1.i2c_cam2.mux 0x10800160 || return 1
	r peric1.i2c_cam2.div 0x10801808 || return 1
	r peric1.i2c_cam2.rstn 0x10802010 || return 1
	r peric1.i2c_cam2.ipclk 0x10802044 || return 1
	r peric1.i2c_cam2.pclk 0x10802048 || return 1
	r peric1.i2c_cam2.qch 0x1080301c || return 1
	echo "== CMU_PERIC1 : USI10 (S2MPB02)"
	r peric1.usi10.mux 0x10800260 || return 1
	r peric1.usi10.div 0x10801828 || return 1
	r peric1.usi10.rstn 0x10802078 || return 1
	r peric1.usi10.i2c_ipclk 0x108020e0 || return 1
	r peric1.usi10.i2c_pclk 0x108020e4 || return 1
	r peric1.usi10.usi_ipclk 0x108020e8 || return 1
	r peric1.usi10.usi_pclk 0x108020ec || return 1
	r peric1.usi10.i2c_qch 0x1080305c || return 1
	r peric1.usi10.usi_qch 0x10803060 || return 1
	echo "== SYSREG_PERIC1 : SW_CONF de l'USI10"
	if porte cmu_peric1.sysreg_pclk 0x10802094; then r sysreg_peric1.usi10_sw_conf 0x10821038 || return 1
	else echo "SYSREG_PERIC1 ferme : SW_CONF de l'USI10 non lu"; fi
	echo "== fin"
}
# --- fin du bloc k1-lecture ---

# --- fonctions d'horloge du bloc h2a-lecture de procedure-capteurs.md, telles quelles ---
# pll NOM ADRESSE : PLL_CON0 (ENABLE bit 31, M 25:16, P 13:8, S 2:0) ; fréquence dans hz
pll() { r "$1" "$2" || return 1; local m=$(( (v >> 16) & 0x3ff )) p=$(( (v >> 8) & 0x3f )) s=$(( v & 7 ))
	if [ $(( (v >> 31) & 1 )) -eq 1 ] && [ $p -ne 0 ]; then hz=$(( 26000000 * m / (p << s) )); else hz=0; fi
	echo "  $1 : M=$m P=$p S=$s -> $hz Hz"; }
# peric1_ip : CLKCMU_PERIC1_IP (CMU_CMU 0x1a240000) tel que S-Boot l'a laissé ;
# fréquence dans ip_hz, 0 si inconnue. MUX_PLL_SHARED0 à 1 (vu le 2026-12-07) :
# APLL_SHARED0, PLL_CON0 à 0x100, même formule (SAM cmucal-sfr.c l.66, 2766-2771)
peric1_ip() {
	local h0 h2 d02 d04 d22 mip dip src
	echo "== horloges (CMU_CMU 0x1a240000, CMU_PERIC1 0x10800000)"
	ip_hz=0
	pll cmu.pll_shared0 0x1a240160 || return 1; h0=$hz
	pll cmu.pll_shared2 0x1a2401a0 || return 1; h2=$hz
	r cmu.mux_pll_shared0 0x1a2410dc || return 1
	if [ $(( v & 1 )) -eq 1 ]; then pll cmu.apll_shared0 0x1a240100 || return 1; h0=$hz; fi
	r cmu.div_shared0_div2 0x1a2418cc || return 1; d02=$(( (v & 1) + 1 ))
	r cmu.div_shared0_div4 0x1a2418d4 || return 1; d04=$(( (v & 1) + 1 ))
	r cmu.div_shared2_div2 0x1a2418e4 || return 1; d22=$(( (v & 1) + 1 ))
	r cmu.mux_peric1_ip 0x1a2410c4 || return 1; mip=$(( v & 1 ))
	r cmu.gate_peric1_ip 0x1a2420c8 || return 1
	[ $(( (v >> 20) & 3 )) -ne 1 ] || echo "FERMEE cmu.gate_peric1_ip"
	r cmu.div_peric1_ip 0x1a2418b0 || return 1; dip=$(( (v & 15) + 1 ))
	if [ $mip -eq 0 ]; then src=$(( h0 / d02 / d04 )); else src=$(( h2 / d22 )); fi
	ip_hz=$(( src / dip ))
	echo "  CLKCMU_PERIC1_IP = $ip_hz Hz"
}
# usi_horloge NOM MUX DIV : ipclk d'une USI de PERIC1 (mux USER bit 4 :
# 0 OSCCLK 26 MHz, 1 CLKCMU_PERIC1_IP ; DIVRATIO bits 3:0), après peric1_ip
usi_horloge() {
	local mu du
	r cmu_peric1.mux_$(echo "$1" | tr A-Z a-z)_user "$2" || return 1; mu=$(( (v >> 4) & 1 ))
	r cmu_peric1.div_$(echo "$1" | tr A-Z a-z) "$3" || return 1; du=$(( (v & 15) + 1 ))
	if [ $mu -eq 0 ]; then echo "$1_IPCLK_HZ=$(( 26000000 / du ))"
	elif [ $ip_hz -eq 0 ]; then echo "INCONNU $1 sur CLKCMU_PERIC1_IP : frequence non calculee"
	else echo "$1_IPCLK_HZ=$(( ip_hz / du ))"; fi
}
# --- fin des fonctions d'horloge ---

# val NOM FICHIER : valeur (3e colonne) de la ligne NOM d'une sortie de lecture
val() { awk -v n="$1" '$1 == n { print $3; exit }' "$2"; }
# hz NOM FICHIER : NOM_IPCLK_HZ de la lecture, entre 1 et 400 MHz, sinon vide
hz() { awk -F= -v n="$1_IPCLK_HZ" '$1 == n && $2 ~ /^[0-9]+$/ && $2 >= 1000000 && $2 <= 400000000 { print $2; exit }' "$2"; }
lie() { [ -e "$R/sys/bus/platform/drivers/$1/$2" ]; }
dt() { [ -d "$R/proc/device-tree/soc@0/$1" ]; }
charge() { grep -q "^$1 " "$R/proc/modules" 2>/dev/null; }
nlignes() { sudo dmesg | wc -l; }
depuis() { sudo dmesg | tail -n +$(($1 + 1)); }

entete() {
	echo "== camera.sh $1 ($(date '+%F %T'))"
	echo "noyau : $(uname -r) $(uname -v)"
	grep '^VERSION=' "$R/etc/os-release" 2>/dev/null
	echo "zboot : $(tr ' ' '\n' < "$R/proc/cmdline" | grep '^zboot\.' | paste -sd' ')"
}

batterie() {
	local f c=
	for f in "$R/sys/class/power_supply/max170xx_battery/capacity" "$R/sys/class/power_supply/battery/capacity"; do
		[ -r "$f" ] && { c=$(cat "$f"); break; }
	done
	if [ -z "$c" ]; then note "batterie : niveau illisible"
	elif [ "$c" -lt 40 ] || [ "$c" -gt 80 ]; then arret "batterie à $c % (séance entre 40 et 80 %)"
	else ok "batterie à $c %"; fi
}

# lecture FICHIER : K1 et les horloges de I2C_CAM2 et de l'USI10, dans
# ~/seance-camera/FICHIER, puis les contrôles de la caméra
lecture() {
	local f=$REL/$1 mux div g
	{ k1_lire && peric1_ip && usi_horloge I2C_CAM2 0x10800160 0x10801808 &&
		usi_horloge USI10 0x10800260 0x10801828; } > "$f" 2>&1
	cat "$f"
	grep -q '^ARRET' "$f" && { arret "lectures ($1) : $(grep -c '^ARRET' "$f") ligne(s) ARRET"; return 1; }
	grep -qx '== fin' "$f" || { arret "lectures ($1) : pas de « == fin »"; return 1; }
	grep -qx 'ISPPRE ETEINT' "$f" && ok "ISPPRE éteint" || note "ISPPRE allumé (rien n'y est lu ; à noter)"
	# CIS_CLK1 à 26 MHz : mux sur OSCCLK (bit 0 à 0), DIVRATIO (bits 4:0) à 0
	# (SAM cmucal-node.c l.360-363, cmucal-sfr.c l.2944, 3551) ; même critère
	# que le pilote (CIS1_MUX_SEL, CIS1_DIVRATIO)
	mux=$(val cmu.cis_clk1.mux "$f"); div=$(val cmu.cis_clk1.div "$f")
	if [ -n "$mux" ] && [ -n "$div" ] && [ $(( mux & 1 )) -eq 0 ] && [ $(( div & 0x1f )) -eq 0 ]; then
		ok "CIS_CLK1 à 26 MHz (mux $mux, diviseur $div)"
	else arret "CIS_CLK1 : mux « $mux », diviseur « $div » : pas 26 MHz (le pilote refuserait la marche)"; fi
	# portes IPCLK et PCLK de I2C_CAM2 : ouvertes, sinon le pilote i2c-exynos5
	# toucherait un bloc sans horloge au démarrage du BOOT d'essai
	for g in ipclk pclk; do
		v=$(val peric1.i2c_cam2.$g "$f")
		if [ -n "$v" ] && [ $(( (v >> 20) & 3 )) -ne 1 ]; then ok "porte I2C_CAM2 $g ouverte ($v)"
		else arret "porte I2C_CAM2 $g « $v » fermée ou illisible"; fi
	done
	grep -qE '^FERMEE cmu_peric1\.gpio_pclk' "$f" && arret "porte GPIO_PERIC1 fermée"
	return 0
}

# --- avant : BOOT normal ---
m_avant() {
	local f=$REL/avant.txt ci fl
	titre "A0 : BOOT normal"
	if dt camera@1a24300c || dt i2c@10880000; then arret "nœud de la caméra ou de I2C_CAM2 présent : c'est un BOOT d'essai, pas le BOOT normal"; return; fi
	ok "ni camera@1a24300c ni i2c@10880000 dans le DT"
	batterie
	titre "A1 : lectures (K1, horloges)"
	lecture avant.txt || return
	ci=$(hz I2C_CAM2 "$f"); fl=$(hz USI10 "$f")
	if [ -n "$ci" ]; then ok "I2C_CAM2_IPCLK_HZ=$ci"; else arret "horloge de I2C_CAM2 inconnue ou hors de 1 à 400 MHz"; fi
	[ -n "$fl" ] && ok "USI10_IPCLK_HZ=$fl" || note "horloge de l'USI10 inconnue (FLASH_I2C_HZ : voir capteurs.sh)"
	titre "CONSTRUIRE (PC, accord de x13alx ; durée annoncée)"
	if [ "$narret" = 0 ]; then
		echo "dans le BOOT d'essai matériel (si x13alx l'accepte) :"
		echo "CONSTRUIRE PERIC=1 FLASH=1 FLASH_I2C_HZ=${fl:-<USI10_IPCLK_HZ>} HUB=1 HUB_SPI_HZ=<USI16_IPCLK_HZ> BT=1 BT_UART_HZ=<BT_UART_HZ> CAM=1 CAM_I2C_HZ=$ci scripts/build-boot-b1lte.sh b1lte-root-05-materiel root"
		echo "ou à part (repli) :"
		echo "CONSTRUIRE PERIC=1 FLASH=1 FLASH_I2C_HZ=${fl:-<USI10_IPCLK_HZ>} CAM=1 CAM_I2C_HZ=$ci scripts/build-boot-b1lte.sh b1lte-root-051-camera root"
	else echo "CONSTRUIRE : rien (arrêt) ; décision de x13alx"; fi
}

# --- essai : BOOT d'essai CAM=1 ---

# demander QUESTION : vrai si « oui » est tapé au clavier (descripteur 3,
# ouvert une fois sur le terminal ; jamais l'entrée standard)
demander() {
	local rep=
	printf '%s\n>>> tapez « oui » pour continuer, autre chose pour arrêter : ' "$1"
	read -r rep <&3 2>/dev/null || rep=
	echo "$rep"
	# ni oui, ni non, ni vide (« oji », 2026-12-07) : la question une seconde fois
	case $rep in oui | non | '') ;; *) printf '>>> ni oui ni non : tapez « oui » ou « non » : '; read -r rep <&3 2>/dev/null || rep=; echo "$rep" ;; esac
	[ "$rep" = oui ]
}

# ecrire VALEUR ATTRIBUT : une écriture dans le sysfs du module, puis l'attente
ecrire() { echo "$1" | sudo tee "$SYSC/$2" >/dev/null || { arret "écriture de $1 dans $2 refusée"; return 1; }; sleep "$ATTENTE"; }
attr() { cat "$SYSC/$1" 2>/dev/null; }

# modules_surs NOMS... : empreintes refaites juste avant un insmod, version du noyau
modules_surs() {
	local m p=
	for m; do p="$p|$m"; done
	[ "$(cd "$C" 2>/dev/null && grep -cE "  (${p#|})\$" SHA256SUMS)" = $# ] &&
		(cd "$C" && grep -E "  (${p#|})\$" SHA256SUMS | sha256sum -c --quiet) ||
		{ arret "empreintes de $* (SHA256SUMS de $C)"; return 1; }
	for m; do
		case "$(modinfo -F vermagic "$C/$m")" in "$(uname -r) "*) ;; *) arret "$m : autre noyau que $(uname -r)"; return 1 ;; esac
	done
}

# charger DRY : cam-avant-b1lte en dry=DRY (déjà vérifié), lié au nœud
charger() {
	local n0
	charge cam_avant_b1lte && { sudo rmmod cam_avant_b1lte || { arret "rmmod cam_avant_b1lte"; return 1; }; }
	modules_surs $MOD_CAM || return 1
	n0=$(nlignes)
	sudo insmod "$C/$MOD_CAM" dry="$1" || { arret "insmod $MOD_CAM dry=$1"; return 1; }
	sleep "$ATTENTE"
	depuis "$n0" | grep 'cam-avant'
	[ -d "$SYSC" ] || { arret "module chargé mais non lié à $DEV (pilote du flash lié ?)"; return 1; }
	case "$1:$(cat "$PARC/dry" 2>/dev/null)" in 1:Y|0:N) ok "cam-avant-b1lte lié, dry=$1" ;;
	*) arret "cam-avant-b1lte : paramètre dry « $(cat "$PARC/dry" 2>/dev/null) », attendu dry=$1"; return 1 ;; esac
	[ "$(attr marche)" = 0 ] || { arret "marche = « $(attr marche) » au chargement"; return 1; }
}

retirer() { charge cam_avant_b1lte || return 0; sudo rmmod cam_avant_b1lte && ok "cam-avant-b1lte retiré" || arret "rmmod cam_avant_b1lte"; }
# flash_lie : le S2MPB02 (0x59) lié au pilote du flash
flash_lie() { ls "$R/sys/bus/i2c/drivers/s2mpb02-flash-b1lte" 2>/dev/null | grep -q -- '-0059$'; }
# nettoyer : cam-avant-b1lte retiré (rmmod coupe tout), puis le pilote du
# flash s'il a été chargé ici
nettoyer() {
	retirer
	if [ "$fl" = 1 ]; then sudo rmmod s2mpb02_flash_b1lte && ok "pilote du flash retiré" || arret "rmmod s2mpb02_flash_b1lte"; fl=0; fi
}

# diag_i2c : pourquoi la lecture de l'identité n'aboutit pas (« erreur -110 »,
# 2026-12-07 : le contrôleur I2C_CAM2 n'a pas fini son échange ; ce n'est pas
# un refus du capteur). LECTURES SEULES, caméra encore allumée, avant
# l'extinction. Jamais TXDATA (0x34) ni RXDATA (0x38 : lire retire un octet).
# Sources : releves/06-live.dts, hsi2c@10880000 (« samsung,usi-i2c-v2 »,
# interruption SPI 0x19c = 412, hsi2c2-bus : gpc0-4/5 fonction 2) ; Samsung
# k9820 a412cfaf, drivers/i2c/busses/i2c-exynos5.c l.211-214 et 550-557 : au
# probe d'un bloc « usi-i2c-v2 », USI_CON (base + 0xc4) <- 0, qui relâche
# USI_RESET (bit 0, à 1 après une remise à zéro). Notre noyau ne l'écrit pas.
diag_i2c() {
	local con dat pud uc st
	titre "diagnostic de I2C_CAM2 (lectures seules, caméra allumée)"
	porte peric1.i2c_cam2.ipclk 0x10802044 && porte peric1.i2c_cam2.pclk 0x10802048 ||
		{ echo "porte de I2C_CAM2 fermée : le contrôleur n'est pas lu"; return 0; }
	r gpc0.con 0x10830060 || return 0; con=$v
	r gpc0.dat 0x10830064 || return 0; dat=$v
	r gpc0.pud 0x10830068 || return 0; pud=$v
	echo "broches gpc0-4 (SCL) et gpc0-5 (SDA) : fonction $(( (con >> 16) & 0xf )) et $(( (con >> 20) & 0xf )) (2 attendu, état on_i2c) ; niveaux $(( (dat >> 4) & 1 )) et $(( (dat >> 5) & 1 )) (1 et 1 au repos) ; tirages $(( (pud >> 16) & 0xf )) et $(( (pud >> 20) & 0xf ))"
	r i2c_cam2.usi_con 0x108800c4 || return 0; uc=$v
	r i2c_cam2.usi_option 0x108800c8 || return 0
	echo "USI_CON bit 0 (remise à zéro du bloc) = $(( uc & 1 )) (0 attendu ; 1 : le bloc n'a jamais été relâché)"
	r i2c_cam2.ctl 0x10880000 || return 0
	r i2c_cam2.fifo_ctl 0x10880004 || return 0
	r i2c_cam2.int_enable 0x10880020 || return 0
	r i2c_cam2.int_status 0x10880024 || return 0
	r i2c_cam2.fifo_status 0x10880030 || return 0
	r i2c_cam2.conf 0x10880040 || return 0
	r i2c_cam2.auto_conf 0x10880044 || return 0
	r i2c_cam2.timeout 0x10880048 || return 0
	r i2c_cam2.trans_status 0x10880050 || return 0; st=$v
	r i2c_cam2.timing_fs1 0x10880064 || return 0
	r i2c_cam2.timing_fs2 0x10880068 || return 0
	r i2c_cam2.timing_fs3 0x1088006c || return 0
	r i2c_cam2.addr 0x10880070 || return 0
	echo "TRANS_STATUS $st : maître occupé (bit 17)=$(( (st >> 17) & 1 )), sans réponse (bit 2)=$(( (st >> 2) & 1 )), délai (bit 1)=$(( (st >> 1) & 1 ))"
	echo "-- interruption de 10880000.i2c (SPI 412) :"
	grep -i '10880000' "$R/proc/interrupts" || echo "(aucune ligne pour 10880000 dans /proc/interrupts)"
	echo "-- journal (i2c, hsi2c) :"
	sudo dmesg | grep -iE '10880000|hsi2c|i2c-exynos5|exynos5-hsi2c' | tail -n 12
}

# sec : marche puis arrêt en dry=1 ; code 1 si une alimentation est allumée
# ou si la séquence annoncée n'est pas complète
sec() {
	local n0 j=$REL/$1 nb nv
	n0=$(nlignes)
	# chaque écriture est tentée : un refus est déjà un ARRET, le journal dit pourquoi
	ecrire 1 marche
	ecrire 1 identite
	echo "identite : $(attr identite)"
	ecrire 0 marche
	depuis "$n0" | grep 'cam-avant' > "$j"; cat "$j"
	grep -q 'ARRET' "$j" && { arret "dry=1 : $(grep -m1 'ARRET' "$j" | sed 's/.*ARRET: //')"; return 1; }
	grep -q '26 MHz not established' "$j" && { arret "dry=1 : CIS_CLK1 pas à 26 MHz"; return 1; }
	# Le pilote n'annonce une écriture que si elle change la valeur
	# (cam-avant-b1lte.c, pb02_update : « new == old » ne dit rien). La séquence
	# fait toujours 22 lignes : 10 à la marche, 2 lectures, 10 à l'arrêt. S'y
	# ajoutent 0 à 5 réglages de tension (0x0e, et 0x2d, 0x2a, 0x23, 0x22 sans
	# le bit 7) : 5 si S-Boot ne les a pas posées, 0 sur le téléphone, où elles
	# le sont déjà (2026-12-07 : arrêt à tort, 27 attendues).
	nb=$(grep -c ': dry: would' "$j")
	nv=$(grep -cE ': dry: would write 0x(0e: 0x[0-9a-f]{2} -> 0x[0-9a-f]{2}|(2d|2a|23|22): 0x[0-7][0-9a-f] -> 0x[0-7][0-9a-f])$' "$j")
	if [ $((nb - nv)) = 22 ] && [ "$nv" -le 5 ] && grep -q 'would select pin state on_i2c' "$j" && grep -q 'would select pin state off_i2c' "$j" &&
		[ "$(grep -c 'would read 0x000[02] of the S5K3J1 at 0x10' "$j")" = 2 ] && [ "$(attr identite)" = dry ]; then
		ok "dry=1 : séquence complète, 22 lignes (20 écritures, deux lectures) et $nv réglage(s) de tension, rien d'écrit"
	else arret "dry=1 : $nb lignes annoncées dont $nv réglage(s) de tension (22 attendues hors réglages : marche, identité, arrêt)"; return 1; fi
}

m_essai() {
	local n0 q1 q2 a b j
	fl=0
	titre "E0 : BOOT d'essai CAM=1"
	dt camera@1a24300c && dt i2c@10880000 || { arret "pas de camera@1a24300c ou de i2c@10880000 : ce n'est pas le BOOT CAM=1"; return; }
	ok "camera@1a24300c et i2c@10880000 dans le DT"
	# BOOT d'essai unique : la séance de ce démarrage (seance.sh)
	if grep -qw 'zboot\.essai=051' "$R/proc/cmdline"; then
		sh "${ZSEANCE:-/usr/local/sbin/zseance-b1lte}" prendre camera || { arret "séance caméra refusée"; return; }
	fi
	if lie exynos5-hsi2c 10880000.i2c; then ok "I2C_CAM2 (10880000.i2c) lié à exynos5-hsi2c"
	else arret "I2C_CAM2 non lié à exynos5-hsi2c"; fi
	lie exynos5-hsi2c 10920000.i2c && ok "bus du S2MPB02 (10920000.i2c) lié" || arret "bus du S2MPB02 non lié"
	batterie
	for j in sha256sum modinfo; do command -v "$j" >/dev/null || arret "$j absent"; done
	[ "$narret" = 0 ] || return
	titre "E1 : lectures (K1, horloges)"
	lecture essai-1.txt || return
	a=$(val cmu.cis_clk1.qch "$REL/essai-1.txt")
	[ "$narret" = 0 ] || return
	titre "E2 : pilote du flash (dry=1), puis cam-avant-b1lte en dry=1"
	if flash_lie; then
		ok "pilote du flash déjà lié"
	else
		modules_surs $MOD_FLASH || return
		n0=$(nlignes)
		sudo insmod "$C/$MOD_FLASH" || { arret "insmod $MOD_FLASH"; return; }
		fl=1; sleep "$ATTENTE"
		depuis "$n0" | grep -E 's2mpb02' | head -5
		flash_lie || { arret "pilote du flash non lié à 0x59"; nettoyer; return; }
		ok "pilote du flash chargé (dry=1) et lié"
	fi
	charger 1 || { nettoyer; return; }
	echo "identite : $(attr identite)"
	[ "$(attr identite)" = aucune ] || { arret "identite « $(attr identite) » avant toute lecture"; nettoyer; return; }
	titre "E3 : marche, identité et arrêt en dry=1 (journal seulement)"
	sec essai-dry.txt || { nettoyer; return; }
	[ "$narret" = 0 ] || { nettoyer; return; }

	titre "E4 : ÉCRITURES (accord de x13alx à ce moment)"
	echo "Le journal ci-dessus est ce qui va être écrit : BUCK2, LDO16, LDO13, LDO6,"
	echo "LDO5 du S2MPB02 ; sélecteur gpg4-3 ; broches I2C gpc0-4/5 ; reset gpg2-5 ;"
	echo "MCLK gpc1-5 et Q-channel de CIS_CLK1. Coupure automatique après 30 s."
	q1=0; q2=0
	exec 3< "$TTY" 2>/dev/null || exec 3< /dev/null
	demander "E4a : allumer la caméra avant (dry=0, puis echo 1 > marche) ?" && q1=1
	if [ $q1 = 1 ]; then
		demander "E4b : lire l'identité du S5K3J1 juste après (deux lectures I2C à 0x10, dans les 30 s) ?" && q2=1
	fi
	# l'allumage est le but de l'étape : sans « oui », elle n'est PAS FAITE (et
	# pas CONFORME, comme le 2026-12-07 après une faute de frappe)
	if [ $q1 = 0 ]; then refus "E4a : pas de « oui » : la caméra n'a pas été allumée, rien n'est écrit"; nettoyer; return; fi
	charger 0 || { nettoyer; return; }
	n0=$(nlignes)
	echo "ÉCRIT : echo 1 > marche"
	ecrire 1 marche
	j=$REL/essai-marche.txt
	depuis "$n0" | grep 'cam-avant' > "$j"; cat "$j"
	if [ "$(attr marche)" = 1 ] && grep -q 'front camera on' "$j" && ! grep -qE 'ARRET|failed' "$j"; then
		ok "caméra avant allumée"
		if [ $q2 = 1 ]; then
			echo "LECTURE I2C : echo 1 > identite"
			ecrire 1 identite
			b=$(attr identite); echo "identite : $b"
			case "$b" in *CONFORME) ok "S5K3J1 : $b" ;; *) diag_i2c; arret "identité « $b » (attendu model 0x30a1 revision 0xa101 CONFORME)" ;; esac
		else refus "E4b : pas de « oui » : identité non lue"; fi
	else arret "marche « $(attr marche) » : caméra non allumée (journal ci-dessus)"; fi
	echo "ÉCRIT : echo 0 > marche"
	ecrire 0 marche
	depuis "$n0" | grep 'cam-avant' > "$j"
	[ "$(attr marche)" = 0 ] && ok "caméra avant éteinte" || arret "marche « $(attr marche) » après l'arrêt : retirer le module (rmmod coupe tout)"
	retirer

	titre "E5 : relecture après l'arrêt"
	lecture essai-2.txt
	b=$(val cmu.cis_clk1.qch "$REL/essai-2.txt")
	[ -n "$a" ] && [ "$a" = "$b" ] && ok "Q-channel de CIS_CLK1 rendu ($b)" || arret "Q-channel de CIS_CLK1 « $b », « $a » avant"
	# alimentations éteintes : la barrière « already on » du module, en dry=1
	charger 1 && sec essai-apres.txt && ok "alimentations éteintes (aucune « already on »)"
	nettoyer
}

[ $# = 1 ] || usage
mode=$1
case $mode in avant|essai) ;; *) usage ;; esac
mkdir -p "$REL"
[ -f "$OUT" ] && mv "$OUT" "$REL/camera-$(date +%Y%m%d-%H%M%S).txt"

principal() {
	entete "$mode"
	case $mode in
	avant) m_avant ;;
	essai) m_essai ;;
	esac
	echo
	if [ "$narret" = 0 ] && [ "$nrefus" != 0 ]; then echo "VERDICT $mode : PAS FAITE (refus)"
	elif [ "$narret" = 0 ]; then echo "VERDICT $mode : CONFORME"; else echo "VERDICT $mode : ARRET ($narret)"; fi
	echo "FIN"
	[ "$narret" = 0 ]
}
principal 2>&1 | tee "$OUT"
exit "${PIPESTATUS[0]}"
