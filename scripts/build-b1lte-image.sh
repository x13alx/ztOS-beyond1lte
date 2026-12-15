#!/bin/bash
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, scripts/build-beyondx-image.sh
#
# build-b1lte-image : la racine ztOS du Galaxy S10 (beyond1lte, SM-G973F), à
# écrire plus tard dans USERDATA (étape 8). Arch Linux ARM, les paquets de
# devices/samsung-beyond1lte/packages.txt, ztMETRO construit depuis l'arbre
# d'omonullos-beyondx (b05e159, celui de ztOS), les surcouches de ztOS, puis
# NOTRE couche (devices/samsung-beyond1lte/layer.sh). Résultat : une image
# ext4 étiquetée ZR_ARCH de 8 Gio, et sa copie compressée par zstd.
# Adapté pour ztOS beyond1lte, 2026-11-22 (étape 6, PRÉPARATION : jamais
# lancé à ce jour). CHANGÉ par rapport à beyondx : pas de --extra (aucun
# module dans la racine : l'initramfs charge UFS et DECON), pas d'overlay-
# beyondx, d'omonullos-update, de clés OTA, de modem, de son, de Wi-Fi ni de
# GPU ; contrôle qu'AUCUN micrologiciel Samsung n'entre dans l'image ;
# fuseau Europe/Paris, français ; zstd ajouté.
# 2026-11-22 (après l'installation) : nos correctifs de ztMETRO
# (devices/samsung-beyond1lte/patches/ztmetro/NNNN-*.patch) sont appliqués à
# la copie de ztmetro avant sa construction ; scripts/test-ztmetro-patches.sh
# les essaie sans root.
#
#   sudo scripts/build-b1lte-image.sh --partitions une|deux --modules DOSSIER --media DOSSIER [--out FICHIER] [--size 8G]
#
# --partitions (OBLIGATOIRE depuis le 2026-12-12, décision de x13alx) : « deux »
# pour la forme B (0.5.2), « une » pour la forme A ; aucun défaut.
#
# --media (OBLIGATOIRE depuis la version corrective de la 0.5, décision de
# x13alx, 2026-12-06) : le cache des fonds et sonneries de ztOS (Paramètres >
# thème), hors du dépôt, par exemple ~/src/ztos-media/b3bff47, avec ses 23
# morceaux dans parts/. Vérifié avant l'heure de travail (controle_media),
# dépaqueté comme sur le téléphone (pose_media). L'IMAGE QUI LE CONTIENT
# RESTE PRIVÉE ET N'EST JAMAIS PUBLIÉE : fonds et sons de Microsoft et de
# Nokia (docs/etat-du-projet.md, « Sources et licences »).
#
# --modules (OBLIGATOIRE depuis ztOS 0.4, 2026-11-24 ; remplace
# --wlan-modules du 2026-11-23) : le dossier NOM.modules sorti par
# « build-boot-b1lte.sh NOM root », à côté de NOM.img (l'image BOOT qui va avec)
# et de NOM.kernel. Contrôlé AVANT l'heure de travail (controle_modules) :
# liste exacte des fichiers, SHA256SUMS, version tirée du noyau construit
# (kernel.release : Linux + le suffixe de VERSION ; kernel.build : #N),
# vermagic de chaque module, dry=1 de l'hôte PCIe et de panfrost, panfrost
# qui ne dépend que de gpu-sched, empreinte de NOM.img, et bannière du noyau
# dans NOM.img. Les modules vont dans /usr/lib/modules/<version>/extra, puis
# depmod ; zwlan-b1lte.service charge ceux du Wi-Fi au démarrage, et lui
# seul (liste noire gardée) ; NetworkManager activé, usb0 non géré
# (controle_wlan de layer.sh). Depuis la 0.4 (GPU) : gpu-sched et panfrost
# aussi, chargés par zgpu-b1lte seul, en simulation par défaut (controle_gpu).
# Depuis la 0.4 (son) : soundcore, snd, snd-timer, snd-pcm, i2c-algo-bit et
# snd-zrn-abox-b1lte (dry=0 par défaut, vol_max obligatoire, ne dépend que de
# i2c-algo-bit, snd et snd-pcm), chargés par zson-b1lte seul, activé d'office
# (décision 3) ; sa couche, devices/samsung-beyond1lte/overlay-son, posée par
# layer.sh (controle_son, relu sur l'image finie).
# Depuis la 0.4.1 : les trois index du noyau (modules.order, modules.builtin,
# modules.builtin.modinfo) sont aussi dans NOM.modules (SHA256SUMS) et vont
# dans /usr/lib/modules/<version>, avant depmod (qui ne prévient plus de leur
# absence ; modprobe d'un pilote intégré réussit sans rien charger).
# Depuis la 0.4 (Store, décision de x13alx, 2026-11-24) : skip.txt de beyondx est
# appliqué SAUF ses cinq entrées du Store (services ztstore-install@ et
# ztstore-admin@, ztstore-helper, libexec/ztstore, 50-ztstore.rules), gardées
# et vérifiées par SHA-256 ; ztos-update* reste retiré (controle_store de
# layer.sh, relu sur l'image finie).
# Depuis la 0.5.2 (052-sans-aur, décision de x13alx du 2026-12-12) : en forme B
# (--partitions deux, système en lecture seule), forme_b de layer.sh retire
# ces cinq pièces ; controle_forme_b exige leur absence (controle_sans_store).
# Depuis la 0.4 (utilisateur, décisions de x13alx, 2026-11-24) : l'utilisateur
# alarm de l'archive est RENOMMÉ metro (UID 1000, /home/metro, wheel, input,
# video), mot de passe initial « beyond1lte » (chpasswd, entrée standard),
# compte non expiré, marqueur ~/.config/ztos/mot-de-passe-a-changer (changé
# au premier démarrage par Paramètres : correctif 0011) ; root verrouillé ;
# 99-ztos-alarm et zrn-pushd retirés par layer.sh (sudo demande le mot de
# passe, sauf la commande de 99-ztos-shell, réduit par layer.sh le 2026-12-04 :
# correctif 0024) ; aucun ssh ni telnet,
# accès par la console série ttyGS0 (controle_compte et controle_acces de
# layer.sh, sur l'image finie).
# Balises (ztOS 0.4) : @ZTOS_VERSION@, @ZTOS_PRETTY@, @ZTOS_VERSION_ID@ (depuis
# VERSION, scripts/version.sh) et @ZTOS_KERNEL@ (« <kernel.release> #N ») sont
# remplacées dans /etc, /usr/local et /usr/lib/os-release (os-release vient du
# modèle de la couche) ; l'image est refusée s'il reste une balise où que ce
# soit, si os-release ne dit pas cette version, ou si son noyau (modules dans
# /usr/lib/modules, ZTOS_KERNEL d'os-release) n'est pas celui de l'image BOOT.
#
# Dans WSL, en root : un chroot aarch64 par le gestionnaire binfmt de qemu
# (Ubuntu 26.04 : paquets qemu-user, binaires statiques, et qemu-user-binfmt ;
# qemu-user-static n'existe plus) installe les paquets et construit ztMETRO. RIEN n'est écrit
# sur un périphérique bloc : l'image est un fichier fait par mke2fs -d. Le
# téléphone n'est jamais touché.
#
# Variables : BX (arbre omonullos-beyondx, par défaut ~/src/omonullos-beyondx
# de l'utilisateur qui lance sudo), WORKDIR (par défaut ~/src/b1-image).
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=version.sh
. "$SRC/scripts/version.sh"
UHOME=$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6)
BX=${BX:-$UHOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
WORK=${WORKDIR:-$UHOME/src/b1-image}
R=$WORK/root
TAR=$WORK/ArchLinuxARM-aarch64-latest.tar.gz
# https seulement : os.archlinuxarm.org n'a pas de certificat valide pour son
# nom (relevé du 2026-11-22) ; il redirige en http vers ce miroir, qui sert
# l'archive en https
TAR_URL=https://fl.us.mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
# « Arch Linux ARM Build System », empreinte ÉPINGLÉE (archlinuxarm.org,
# about/downloads et about/package-signing)
ALARM_FPR=68B3537F39A313B3E574D06777193F152BDBE6A6
PKGCACHE=$WORK/pkg-cache
BB=$WORK/busybox-arm64
DEVSRC=$SRC/devices/samsung-beyond1lte
SIZE=8G
OUT=$WORK/ztos-beyond1lte-root.img
MODS=
MEDIA=
# une : ext4 ZR_ARCH (0.5.1) ; deux : EROFS ZR_SYS pour system (2026-12-11).
# OBLIGATOIRE, sans défaut (décision de x13alx du 2026-12-12, avant la
# construction de la 0.5.2) : sans --partitions, rien n'est construit, et
# surtout pas la forme A par erreur.
PARTS=

while [ $# -gt 0 ]; do
	case $1 in
	--size) SIZE=$2; shift 2 ;;
	--out) OUT=$2; shift 2 ;;
	--partitions) PARTS=${2:-}; shift $(($# > 1 ? 2 : 1)) ;;
	--modules) MODS=$(realpath -e "$2"); shift 2 ;;
	--media) MEDIA=$(realpath -e "$2"); shift 2 ;;
	--wlan-modules) echo "build-b1lte-image: --wlan-modules est remplacé par --modules (ztOS 0.4)" >&2; exit 2 ;;
	*) sed -n '2,45p' "$0" >&2; exit 2 ;;
	esac
done

[ -n "$PARTS" ] || {
	echo "build-b1lte-image: --partitions est obligatoire : « --partitions deux » (forme B, 0.5.2 : EROFS ZR_SYS) ou « --partitions une » (forme A, ext4 ZR_ARCH) ; rien n'est construit" >&2
	exit 2
}
case $PARTS in une|deux) ;; *) echo "build-b1lte-image: --partitions une|deux (reçu : « $PARTS ») ; rien n'est construit" >&2; exit 2 ;; esac

step() { echo "=== $*"; }
say() { step "$@"; }
die() { echo "build-b1lte-image: $*" >&2; exit 1; }

# Fonctions rejouées telles quelles par scripts/test-version-b1lte.sh (extraites
# entre les deux marques). Elles disent pourquoi elles refusent (sortie
# d'erreur) et rendent 1 ; elles n'arrêtent rien elles-mêmes.
# >>> modules-et-balises
# dans l'ordre de « LC_ALL=C ls » : Wi-Fi (5), GPU (gpu-sched, panfrost) et son
# (soundcore, snd, snd-timer, snd-pcm, i2c-algo-bit, snd-zrn-abox-b1lte)
MODS_KO="brcmfmac-wcc.ko brcmfmac.ko brcmutil.ko cfg80211.ko gpu-sched.ko i2c-algo-bit.ko panfrost.ko pcie-exynos9820.ko snd-pcm.ko snd-timer.ko snd-zrn-abox-b1lte.ko snd.ko soundcore.ko"
# ztOS 0.5 (bluetooth-05) : le Bluetooth, seulement si le BOOT a été construit
# avec BT=1 (tout le lot ou rien) : le cœur, btbcm, hci_uart, et ce que le
# cœur demande pour ECDH (ecdh_generic, ecc, kpp ; =m dans la configuration
# de root). controle_modules ajoute ce lot à MODS_KO quand bluetooth.ko est
# dans le dossier ; MODS_SANS_BT garde la liste de base. 0.5.3 (BOOT #112) :
# rfcomm, bnep et uinput en plus, pour bluetoothd (HFP, réseau, AVRCP).
MODS_BT="bluetooth.ko bnep.ko btbcm.ko ecc.ko ecdh_generic.ko hci_uart.ko kpp.ko rfcomm.ko uinput.ko"
MODS_SANS_BT=$MODS_KO
# ztOS 0.5.2 (052-max77705-m3) : le vibreur, seulement si le BOOT a été
# construit avec VIBREUR=1 (tout le lot ou rien) : le PWM du SoC,
# ff-memless et max77693-haptic ; controle_modules l'ajoute quand
# max77693-haptic.ko est dans le dossier.
MODS_VIB="ff-memless.ko max77693-haptic.ko pwm-samsung.ko"
# ztOS 0.4.1 : les index du noyau construit, pour depmod
MODS_IDX="modules.builtin modules.builtin.modinfo modules.order"
# controle_modules DOSSIER SUFFIXE : le dossier NOM.modules de build-boot-b1lte.sh
# (profil root), l'image NOM.img et NOM.kernel à côté. Pose MOD_KREL,
# MOD_BUILD, MOD_KERNEL (« KREL #N ») et MOD_BOOT. MODINFO : modinfo, ou un
# remplaçant pour les tests.
controle_modules() {
	local d=$1 suf=$2 base m vm l attendu
	local mi=${MODINFO:-modinfo}
	non() { echo "modules $d : $*" >&2; return 1; }
	case $d in *.modules) ;; *) non "le dossier doit s'appeler NOM.modules"; return 1 ;; esac
	[ -d "$d" ] && [ ! -L "$d" ] || { non "pas un dossier"; return 1; }
	base=${d%.modules}
	MODS_KO=$MODS_SANS_BT
	[ ! -e "$d/bluetooth.ko" ] || MODS_KO=$(tr ' ' '\n' <<<"$MODS_SANS_BT $MODS_BT" | LC_ALL=C sort | paste -sd' ')
	# ztOS 0.5.1 : le repos et la RTC, chacun s'il est dans le dossier
	# (zrepos-b1lte : tout BOOT root de la 0.5.1 ; zrtc-b1lte : avec RTC=1 ;
	# s2mpb02-flash-b1lte, la lampe : avec FLASH=1)
	[ ! -e "$d/max77693-haptic.ko" ] || MODS_KO=$(tr ' ' '\n' <<<"$MODS_KO $MODS_VIB" | LC_ALL=C sort | paste -sd' ')
	# (0.5.2 : zrn-modem-b1lte, le modem, avec MODEM=1 ; controle_modem de
	# layer.sh l'exige ensuite dans l'image)
	# (0.6, fragment chien-mémoire du shell 12 : zmem-b1lte et s3c2410_wdt,
	# dans tout BOOT root ou sysdata de la 0.6 ; chargés seulement par leurs
	# services, s3c2410_wdt sur liste noire, contrôlés par layer.sh)
	for m in zrepos-b1lte.ko zrtc-b1lte.ko s2mpb02-flash-b1lte.ko zrn-modem-b1lte.ko zmem-b1lte.ko s3c2410_wdt.ko; do
		[ ! -e "$d/$m" ] || MODS_KO=$(tr ' ' '\n' <<<"$MODS_KO $m" | LC_ALL=C sort | paste -sd' ')
	done
	attendu="SHA256SUMS boot.sha256 $MODS_KO $MODS_IDX kernel.build kernel.release"
	l=$(cd "$d" && LC_ALL=C ls -A | tr '\n' ' ')
	[ "$l" = "$(tr ' ' '\n' <<<"$attendu" | LC_ALL=C sort | tr '\n' ' ')" ] || { non "fichiers inattendus : $l"; return 1; }
	l=$(awk '{ print $2 }' "$d/SHA256SUMS" | LC_ALL=C sort | tr '\n' ' ')
	[ "$l" = "$(tr ' ' '\n' <<<"boot.sha256 $MODS_KO $MODS_IDX kernel.build kernel.release" | LC_ALL=C sort | tr '\n' ' ')" ] ||
		{ non "SHA256SUMS ne couvre pas exactement les autres fichiers"; return 1; }
	(cd "$d" && sha256sum -c --quiet --strict SHA256SUMS >/dev/null 2>&1) || { non "SHA256SUMS faux"; return 1; }
	# 0.6 (2026-12-14, 4G sans données des images a, b, c : module du modem
	# sans pktproc pris dans un dossier de relevés ; shell 15, 544f5af) :
	# jamais un dossier de relevés comme source, le module du modem porte
	# pktproc (correctif 0004), et la source de chaque module est dite
	case $(realpath -e "$d") in */releves/*) non "dossier de relevés refusé comme source des modules ($(realpath -e "$d")) : prendre la sortie gardée du BOOT"; return 1 ;; esac
	[ ! -e "$d/zrn-modem-b1lte.ko" ] || [ "$(grep -ac 'zrn pktproc' "$d/zrn-modem-b1lte.ko")" -ge 1 ] ||
		{ non "zrn-modem-b1lte.ko sans pktproc (correctif 0004)"; return 1; }
	for m in $MODS_KO; do echo "build-b1lte-image: module $m $(sha256sum < "$d/$m" | cut -c1-12) de $(realpath -e "$d")" >&2; done
	# ztOS 0.4.1 : les index, fichiers ordinaires non vides ; modules.order :
	# exactement nos modules, tels qu'installés (extra/X.ko), une fois chacun ;
	# modules.builtin (celui du noyau) : un chemin « kernel/….ko » par ligne
	for m in $MODS_IDX; do
		[ -f "$d/$m" ] && [ ! -L "$d/$m" ] && [ -s "$d/$m" ] || { non "$m absent ou vide"; return 1; }
	done
	[ "$(LC_ALL=C sort "$d/modules.order" | tr '\n' ' ')" = "$(for m in $MODS_KO; do echo "extra/$m"; done | LC_ALL=C sort | tr '\n' ' ')" ] ||
		{ non "modules.order : pas exactement extra/ des $(wc -w <<<"$MODS_KO") modules"; return 1; }
	! grep -qvE '^kernel/[A-Za-z0-9_./+-]+\.ko$' "$d/modules.builtin" || { non "modules.builtin : ligne inattendue"; return 1; }
	MOD_KREL=$(cat "$d/kernel.release") MOD_BUILD=$(cat "$d/kernel.build")
	case $MOD_KREL in *"$suf") ;; *) non "version $MOD_KREL : pas le suffixe $suf de VERSION"; return 1 ;; esac
	[[ ${MOD_KREL%"$suf"} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { non "version $MOD_KREL illisible"; return 1; }
	[[ $MOD_BUILD =~ ^[0-9]{1,6}$ ]] || { non "kernel.build « ${MOD_BUILD:0:20} » n'est pas un numéro"; return 1; }
	MOD_KERNEL="$MOD_KREL #$MOD_BUILD"
	for m in $MODS_KO; do
		vm=$("$mi" -F vermagic "$d/$m") || { non "$m illisible"; return 1; }
		case $vm in "$MOD_KREL "*) ;; *) non "$m : vermagic « $vm », pas $MOD_KREL"; return 1 ;; esac
	done
	"$mi" -F parm "$d/pcie-exynos9820.ko" | grep -q '^dry:1 (default)' || { non "pcie-exynos9820.ko sans dry=1 par défaut"; return 1; }
	"$mi" -F parm "$d/panfrost.ko" | grep -q '^dry:1 (default)' || { non "panfrost.ko sans dry=1 par défaut"; return 1; }
	l=$("$mi" -F depends "$d/panfrost.ko")
	[ "$l" = gpu-sched ] || { non "panfrost.ko dépend de « $l », attendu gpu-sched seul"; return 1; }
	# son (ztOS 0.4) : le pilote réel par défaut (dry=0, décision 3), vol_max
	# obligatoire, rien d'autre que i2c-algo-bit, snd et snd-pcm sous lui
	"$mi" -F parm "$d/snd-zrn-abox-b1lte.ko" | grep -q '^dry:0: real (default)' ||
		{ non "snd-zrn-abox-b1lte.ko sans dry=0 par défaut"; return 1; }
	"$mi" -F parm "$d/snd-zrn-abox-b1lte.ko" | grep -q '^vol_max:.*required' ||
		{ non "snd-zrn-abox-b1lte.ko sans vol_max obligatoire"; return 1; }
	# ztOS 0.4.1 : vol_cap (plafond qui ne fait que descendre), dont zson-b1lte
	# a besoin pour tenir -24 dB si le calibrage échoue
	"$mi" -F parm "$d/snd-zrn-abox-b1lte.ko" | grep -q '^vol_cap:.*only lowered' ||
		{ non "snd-zrn-abox-b1lte.ko sans vol_cap (ztOS 0.4.1)"; return 1; }
	l=$("$mi" -F depends "$d/snd-zrn-abox-b1lte.ko" | tr ',_' '\n-' | grep . | LC_ALL=C sort | tr '\n' ' ')
	[ "$l" = "i2c-algo-bit snd snd-pcm " ] ||
		{ non "snd-zrn-abox-b1lte.ko dépend de « $l », attendu i2c-algo-bit snd snd-pcm"; return 1; }
	# Bluetooth (0.5) : chaque module du lot ne dépend que du lot
	if [ -e "$d/bluetooth.ko" ]; then
		for m in $MODS_BT; do
			for l in $("$mi" -F depends "$d/$m" | tr ',' ' '); do
				grep -qw -- "$l.ko" <<<"$MODS_BT" ||
					{ non "$m dépend de « $l », hors du lot Bluetooth ($MODS_BT)"; return 1; }
			done
		done
		[ "$("$mi" -F depends "$d/hci_uart.ko" | tr ',' '\n' | LC_ALL=C sort | paste -sd' ')" = "bluetooth btbcm" ] ||
			{ non "hci_uart.ko ne dépend pas de bluetooth et btbcm (BT_HCIUART_BCM ?)"; return 1; }
	fi
	# vibreur (0.5.2) : chaque module du lot ne dépend que du lot ;
	# max77693-haptic de ff-memless seul, les deux autres de rien
	if [ -e "$d/max77693-haptic.ko" ]; then
		[ "$("$mi" -F depends "$d/max77693-haptic.ko")" = ff-memless ] &&
			[ -z "$("$mi" -F depends "$d/ff-memless.ko")" ] &&
			[ -z "$("$mi" -F depends "$d/pwm-samsung.ko")" ] ||
			{ non "lot du vibreur : max77693-haptic hors de ff-memless seul, ou ff-memless ou pwm-samsung avec une dépendance"; return 1; }
	fi
	# repos et RTC (0.5.1) : la simulation par défaut, aucune dépendance ; le
	# réel ne vient que de leurs services (repos.on, rtc.on)
	if [ -e "$d/zrepos-b1lte.ko" ]; then
		"$mi" -F parm "$d/zrepos-b1lte.ko" | grep -q '^dry:1 (default): ' &&
			"$mi" -F parm "$d/zrepos-b1lte.ko" | grep -q '^cpus:.*default 0x04' &&
			[ -z "$("$mi" -F depends "$d/zrepos-b1lte.ko")" ] && [ -z "$("$mi" -F alias "$d/zrepos-b1lte.ko")" ] ||
			{ non "zrepos-b1lte.ko sans dry=1 ni cpus=0x04 par défaut, avec une dépendance ou un alias"; return 1; }
	fi
	if [ -e "$d/zrtc-b1lte.ko" ]; then
		"$mi" -F parm "$d/zrtc-b1lte.ko" | grep -q '^mode:.*dry (default' &&
			"$mi" -F parm "$d/zrtc-b1lte.ko" | grep -q '^ecrire_heure:.*(default 0' &&
			[ -z "$("$mi" -F depends "$d/zrtc-b1lte.ko")" ] ||
			{ non "zrtc-b1lte.ko sans mode=dry ni ecrire_heure=0 par défaut, ou avec une dépendance"; return 1; }
	fi
	if [ -e "$d/s2mpb02-flash-b1lte.ko" ]; then
		"$mi" -F parm "$d/s2mpb02-flash-b1lte.ko" | grep -q '^dry:.*(default 1)' &&
			[ -z "$("$mi" -F depends "$d/s2mpb02-flash-b1lte.ko")" ] ||
			{ non "s2mpb02-flash-b1lte.ko sans dry=1 par défaut, ou avec une dépendance"; return 1; }
	fi
	MOD_BOOT=$base.img
	[ -f "$MOD_BOOT" ] || { non "image BOOT $MOD_BOOT absente"; return 1; }
	[ "$(sha256sum < "$MOD_BOOT" | cut -d' ' -f1)" = "$(cat "$d/boot.sha256")" ] ||
		{ non "$MOD_BOOT n'est pas l'image BOOT de ces modules (empreinte)"; return 1; }
	[ "$(cat "$base.kernel" 2>/dev/null)" = "$MOD_KERNEL" ] || { non "$base.kernel ne dit pas « $MOD_KERNEL »"; return 1; }
	ztos_banniere "$MOD_BOOT" "$MOD_KREL" "$MOD_BUILD" ||
		{ non "la bannière du noyau de $MOD_BOOT n'est pas $MOD_KERNEL (x13alx@ztos)"; return 1; }
}
# remplace_balises RACINE NOYAU : les balises remplacées dans les fichiers
# ordinaires de /etc, /usr/local et /usr/lib/os-release (jamais à travers un
# lien : grep -r ne suit pas les liens ; le contenu est réécrit dans le même
# fichier, droits gardés)
remplace_balises() {
	local r=$1 k=$2 f
	local -a fs=()
	mapfile -d '' fs < <(grep -rlZI -E '@ZTOS_[A-Z_]+@' -- "$r/etc" "$r/usr/local" "$r/usr/lib/os-release" 2>/dev/null || true)
	for f in "${fs[@]}"; do
		[ -f "$f" ] && [ ! -L "$f" ] || { echo "balises : $f n'est pas un fichier ordinaire" >&2; return 1; }
		ztos_balises "$k" < "$f" > "$f.balises" && cat -- "$f.balises" > "$f" && rm -f -- "$f.balises" || return 1
	done
}
# controle_balises RACINE : aucune balise @ZTOS_…@ dans aucun fichier de la
# racine (find -xdev : ni /proc, ni /sys, ni /dev, ni les montages du chroot)
controle_balises() {
	local reste
	reste=$(find "$1" -xdev -type f -print0 | xargs -0r grep -lIE '@ZTOS_[A-Z_]+@' -- 2>/dev/null || true)
	[ -z "$reste" ] || { echo "balises non remplacées dans :" >&2; printf '    %s\n' "$reste" >&2; return 1; }
}
# controle_osrelease RACINE NOYAU : /etc/os-release, un vrai fichier, dit
# cette version de ztOS et ce noyau ; /usr/lib/os-release est le même
controle_osrelease() {
	local o=$1/etc/os-release l
	[ -f "$o" ] && [ ! -L "$o" ] || { echo "os-release absent ou lien" >&2; return 1; }
	for l in "PRETTY_NAME=\"ztOS $ZTOS_PRETTY\"" "VERSION=\"$ZTOS_PRETTY\"" \
		"VERSION_ID=\"$ZTOS_VERSION_ID\"" "ZTOS_KERNEL=\"$2\""; do
		[ "$(grep -cxF -- "$l" "$o")" = 1 ] || { echo "os-release : « $l » absent ou en double" >&2; return 1; }
	done
	[ "$(grep -c '^ZTOS_KERNEL=' "$o")" = 1 ] || { echo "os-release : ZTOS_KERNEL en double" >&2; return 1; }
	cmp -s "$o" "$1/usr/lib/os-release" || { echo "os-release : /usr/lib/os-release différent" >&2; return 1; }
}
# controle_noyau RACINE KREL DOSSIER : un seul dossier dans /usr/lib/modules,
# celui de KREL ; ses modules (extra/) sont exactement ceux de DOSSIER ; ztOS
# 0.4.1 : ses trois index (MODS_IDX) aussi, fichiers ordinaires
controle_noyau() {
	local r=$1 k=$2 d=$3 l m
	l=$(cd "$r/usr/lib/modules" 2>/dev/null && LC_ALL=C ls -A | tr '\n' ' ') || { echo "pas de /usr/lib/modules" >&2; return 1; }
	[ "$l" = "$k " ] || { echo "/usr/lib/modules : « $l », attendu le seul noyau $k" >&2; return 1; }
	l=$(cd "$r/usr/lib/modules/$k/extra" 2>/dev/null && LC_ALL=C ls -A | tr '\n' ' ')
	[ "$l" = "$MODS_KO " ] || { echo "/usr/lib/modules/$k/extra : « $l »" >&2; return 1; }
	for m in $MODS_KO; do
		cmp -s "$d/$m" "$r/usr/lib/modules/$k/extra/$m" || { echo "$m : pas celui de $d" >&2; return 1; }
	done
	for m in $MODS_IDX; do
		[ -f "$r/usr/lib/modules/$k/$m" ] && [ ! -L "$r/usr/lib/modules/$k/$m" ] &&
			cmp -s "$d/$m" "$r/usr/lib/modules/$k/$m" || { echo "$m : absent ou pas celui de $d" >&2; return 1; }
	done
}
# <<< modules-et-balises

# Fonctions rejouées telles quelles par scripts/test-media-b1lte.sh (extraites
# entre les deux marques) ; elles disent pourquoi elles refusent et rendent 1.
# >>> media
# ztOS 0.5, version corrective (décision de x13alx, 2026-12-06) : les fonds et
# sonneries de ztOS (Paramètres > thème > télécharger) dans l'image, depuis un
# cache vérifié hors du dépôt (--media DOSSIER) ; chaque installation effaçait
# le téléchargement, d'où le pavé de ztphone muet (sons 10 à 21,
# phone/dtmf*.wav). La liste des morceaux, leurs empreintes et le commit sont
# lus dans NOTRE ztos-media-fetch (surcouche) : une seule source pour le
# téléphone et l'image. Fonds et sons de Microsoft et de Nokia : jamais dans
# le dépôt, et L'IMAGE QUI LES CONTIENT RESTE PRIVÉE, JAMAIS PUBLIÉE.
# controle_media DOSSIER FETCH : DOSSIER/parts contient exactement les
# morceaux de FETCH (23), chacun à son empreinte. Pose MEDIA_COMMIT et
# MEDIA_SUMS.
controle_media() {
	local d=$1 f=$2 l attendu
	non() { echo "media $d : $*" >&2; return 1; }
	MEDIA_COMMIT=$(sed -n 's/^COMMIT=\([0-9a-f]\{40\}\)$/\1/p' "$f")
	[ -n "$MEDIA_COMMIT" ] || { non "COMMIT illisible dans $f"; return 1; }
	MEDIA_SUMS=$(sed -n '/^done <<SUMS$/,/^SUMS$/p' "$f" | sed '1d;$d')
	[ "$(grep -cE '^[0-9a-f]{64} ztos-media\.tar\.xz\.part[a-z]{2}$' <<<"$MEDIA_SUMS")" = 23 ] &&
		[ "$(grep -c . <<<"$MEDIA_SUMS")" = 23 ] || { non "pas 23 morceaux lisibles dans $f"; return 1; }
	[ -d "$d/parts" ] && [ ! -L "$d/parts" ] || { non "pas de dossier parts/"; return 1; }
	l=$(cd "$d/parts" && LC_ALL=C ls -A | tr '\n' ' ')
	attendu=$(awk '{ print $2 }' <<<"$MEDIA_SUMS" | LC_ALL=C sort | tr '\n' ' ')
	[ "$l" = "$attendu" ] || { non "fichiers inattendus dans parts/ : $l"; return 1; }
	(cd "$d/parts" && awk '{ print $1 "  " $2 }' <<<"$MEDIA_SUMS" | sha256sum -c --quiet --strict -) >/dev/null 2>&1 ||
		{ non "empreinte fausse (un morceau a changé)"; return 1; }
}
# pose_media DOSSIER RACINE : ce que ztos-media-fetch fait sur le téléphone
# (mêmes deux dossiers, mêmes options de tar, même chmod, même marque), sous
# RACINE. Rien de ce qui est déjà là n'est remplacé (--skip-old-files, relu
# par empreinte avant et après). MEDIA_COMMIT posé par controle_media.
pose_media() {
	local d=$1 r=$2 s=$2/usr/local/share avant p k
	non() { echo "media : $*" >&2; return 1; }
	for p in "$s/backgrounds/ztos" "$s/sounds/ztos"; do
		[ -d "$p" ] && [ ! -L "$p" ] && [ ! -L "${p%/ztos}" ] || { non "${p#"$r"} : pas un dossier, ou lien"; return 1; }
	done
	avant=$(cd "$s" && find backgrounds sounds -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum) ||
		{ non "relevé des fichiers déjà là impossible"; return 1; }
	cat "$d"/parts/ztos-media.tar.xz.part* | tar -C "$r" --no-same-owner --no-same-permissions --skip-old-files \
		-xJf - usr/local/share/backgrounds usr/local/share/sounds || { non "dépaquetage impossible"; return 1; }
	chmod -R a+rX "$s/backgrounds/ztos" "$s/sounds/ztos"
	(cd "$s" && sha256sum -c --quiet --strict - <<<"$avant") >/dev/null 2>&1 ||
		{ non "un fichier déjà dans l'image a été remplacé"; return 1; }
	for k in 0 1 2 3 4 5 6 7 8 9 ast pd; do
		[ -f "$s/sounds/ztos/phone/dtmf$k.wav" ] || { non "phone/dtmf$k.wav absent après dépaquetage"; return 1; }
	done
	pas_lien "$s/backgrounds/ztos/.ztos-media"
	echo "$MEDIA_COMMIT" > "$s/backgrounds/ztos/.ztos-media"
	chmod 644 "$s/backgrounds/ztos/.ztos-media"
}
# retire_ouzbekistan RACINE : la série « Oʻzbekiston » du dossier default de
# beyondx (photo, vignette, ligne de crédits), retirée pour de bon à chaque
# construction, avec ou sans --media (décision de x13alx). Refus si elle n'y est
# plus (beyondx a changé : relire).
retire_ouzbekistan() {
	local b=$1/usr/local/share/backgrounds/ztos
	non() { echo "Oʻzbekiston : $*" >&2; return 1; }
	[ -f "$b/Oʻzbekiston/01.jpg" ] && grep -q '^Oʻzbekiston/' "$b/.credits.tsv" ||
		{ non "série absente du dossier default de beyondx : relire"; return 1; }
	rm -rf --one-file-system "${b:?}/Oʻzbekiston" "${b:?}/.thumbs/Oʻzbekiston"
	sed -i '/^Oʻzbekiston\//d' "$b/.credits.tsv"
	[ -z "$(find "$b" -iname '*zbek*')" ] && ! grep -qi 'zbek' "$b/.credits.tsv" ||
		{ non "un reste sous backgrounds/ztos"; return 1; }
}
# <<< media

# --- contrôles avant une heure de travail ---
[ "$(id -u)" = 0 ] || die "à lancer en root (sudo)"
# un démontage propagé à l'hôte (défaut du 1er lancement, 2026-11-22) laisse
# WSL sans /dev/pts (« sudo: unable to open pty ») : ne rien faire dans cet état
mountpoint -q /dev/pts ||
	die "/dev/pts n'est pas monté : sous Windows, « wsl --shutdown », puis rouvrir WSL et relancer"
for t in bsdtar chroot mke2fs e2fsck python3 curl zstd git gpg gpgconf dirmngr patch; do
	command -v $t >/dev/null || die "outil manquant : $t"
done
case $(uname -m) in
aarch64|arm64) ;;
*)	# le chroot aarch64 passe par binfmt : entrée active, drapeau F (le
	# noyau ouvre l'interpréteur à l'enregistrement : il sert dans le chroot
	# sans y être copié), interpréteur statique
	BF=/proc/sys/fs/binfmt_misc/qemu-aarch64
	BFHELP="sous Ubuntu 26.04 : sudo apt install qemu-user qemu-user-binfmt, puis sudo systemctl restart systemd-binfmt (qemu-user-static n'existe plus)"
	[ -r "$BF" ] || die "pas de binfmt qemu-aarch64 ; $BFHELP"
	[ "$(head -n 1 "$BF")" = enabled ] || die "binfmt qemu-aarch64 présent mais pas « enabled » ; $BFHELP"
	sed -n 's/^flags: *//p' "$BF" | grep -q F || die "binfmt qemu-aarch64 sans le drapeau F ($(grep '^flags' "$BF")) ; $BFHELP"
	QI=$(sed -n 's/^interpreter //p' "$BF")
	[ -x "$QI" ] || die "interpréteur binfmt absent : $QI ; $BFHELP"
	if command -v readelf >/dev/null && readelf -l "$QI" | grep -q 'program interpreter'; then
		die "$QI n'est pas statique : il ne marcherait pas dans le chroot ; $BFHELP"
	fi ;;
esac
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] ||
	die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
# nos correctifs de ztMETRO (devices/samsung-beyond1lte/patches/ztmetro)
# s'appliquent à ztmetro/ tel qu'en b05e159 : aucune modification locale
# (un échec de git, en root sur l'arbre de l'utilisateur, ne vaut pas « propre »)
ZST=$(git -C "$BX" status --porcelain -- ztmetro) || die "git status impossible dans $BX"
[ -z "$ZST" ] ||
	die "$BX/ztmetro a des modifications locales : les correctifs visent ztmetro de $BX_COMMIT"
ZPATCHES=("$DEVSRC"/patches/ztmetro/[0-9][0-9][0-9][0-9]-*.patch)
[ -e "${ZPATCHES[0]}" ] || die "aucun correctif dans $DEVSRC/patches/ztmetro"
case $(realpath -m "$WORK") in
/|/mnt/*|"$SRC"|"$SRC"/*) die "WORKDIR=$WORK : ni la racine, ni /mnt (Windows : droits et liens perdus), ni le dépôt" ;;
esac
[ -s "$DEVSRC/layer.sh" ] && [ -s "$DEVSRC/packages.txt" ] || die "couche $DEVSRC incomplète"
# ztOS 0.6 (lot O0, 2026-12-14) : les fragments des lots (paquets.d/, couche.d/ ;
# docs/versions/06-shells/fragments.md), vérifiés ici, avant tout le reste
# shellcheck source=fragments-b1lte.sh
. "$SRC/scripts/fragments-b1lte.sh"
PAQUETS=$(fragments_paquets "$DEVSRC") || die "liste des paquets refusée (packages.txt, paquets.d/)"
fragments_couche_liste "$DEVSRC" > /dev/null || die "fragments de la couche refusés (couche.d/)"
# verrouillage par code (lot 3) : le démon et son outil, compilés après ztMETRO
[ -s "$DEVSRC/passcoded/zrn-passcoded.c" ] && [ -s "$DEVSRC/passcoded/zrn-passcode.c" ] ||
	die "couche $DEVSRC : passcoded/zrn-passcoded.c ou zrn-passcode.c absent"
# zufs-root.service appelle « zufs lock » et l'initramfs « zufs root » (étape 7).
# Sans eux, la racine démarrerait sans le verrou de l'UFS.
grep -q '^do_root()' "$SRC/kernel/beyond1lte/zufs-b1lte.sh" && grep -q '^do_lock()' "$SRC/kernel/beyond1lte/zufs-b1lte.sh" ||
	die "zufs-b1lte.sh sans modes « root » et « lock » (étape 7) : image refusée"
# le noyau (modules et image BOOT) : vérifié AVANT l'heure de travail
[ -n "$MODS" ] || die "--modules DOSSIER obligatoire (NOM.modules de « build-boot-b1lte.sh NOM root »)"
command -v modinfo >/dev/null || die "modinfo absent (paquet kmod)"
controle_modules "$MODS" "$ZTOS_KSUFFIX" || die "modules ou image BOOT refusés"
# 2026-12-13 (décision de x13alx) : l'image est construite pour UN BOOT, celui
# que VERSION nomme (ZTOS_BOOT) ; les modules doivent venir de lui. La version
# de l'image (ZTOS_VERSION, 0.5.2.N) n'a pas à être celle du noyau.
[ -n "${ZTOS_BOOT:-}" ] || die "VERSION sans ZTOS_BOOT : pour quel BOOT construire l'image ?"
[ "$MOD_BUILD" = "$ZTOS_BOOT" ] || die "modules du BOOT #$MOD_BUILD, VERSION attend le BOOT #$ZTOS_BOOT"
say "ztOS $ZTOS_PRETTY, noyau $MOD_KERNEL (image BOOT $MOD_BOOT)"
# les fonds et sonneries de ztOS (version corrective de la 0.5) : le cache,
# hors du dépôt, vérifié AVANT l'heure de travail. L'image qui les contient
# reste privée, jamais publiée (Microsoft, Nokia).
[ -n "$MEDIA" ] || die "--media DOSSIER obligatoire (cache des fonds et sonneries de ztOS, par exemple ~/src/ztos-media/b3bff47)"
case $MEDIA in "$SRC"|"$SRC"/*) die "--media $MEDIA : jamais dans le dépôt (fonds et sons de Microsoft et de Nokia)" ;; esac
controle_media "$MEDIA" "$DEVSRC/overlay/usr/local/libexec/ztos-media-fetch" || die "cache des fonds et sonneries refusé"
say "fonds et sonneries de ztOS $MEDIA_COMMIT (23 morceaux vérifiés)"

# --- busybox, Arch Linux ARM ---
mkdir -p "$WORK" "$PKGCACHE" "$(dirname "$OUT")"
# place : la racine (environ 4 Gio), l'image de 8 Gio et sa copie zstd, le
# cache des paquets
FREE=$(df -B1 --output=avail "$WORK" | tail -n 1 | tr -d ' ')
[ "$FREE" -ge $((16 * 1073741824)) ] ||
	die "moins de 16 Gio libres sous $WORK ($((FREE / 1048576)) Mio) : rien n'est fait"
[ -x "$BB" ] || python3 -I "$SRC/scripts/fetch-busybox.py" "$BB"
# --- signature de l'archive (début ; fonctions reprises telles quelles par
# le test, scratchpad) ---
# alarm_key_get : clé ALARM_FPR dans le GNUPGHOME courant, demandée par son
# empreinte complète (keyserver.ubuntu.com, sinon keys.openpgp.org)
alarm_key_get() {
	local ks
	for ks in hkps://keyserver.ubuntu.com hkps://keys.openpgp.org; do
		gpg --batch --quiet --keyserver "$ks" --recv-keys "$ALARM_FPR" >/dev/null 2>&1 &&
			gpg --batch --with-colons --fingerprint "$ALARM_FPR" 2>/dev/null | grep -q "^fpr:*$ALARM_FPR:" &&
			return 0
	done
	return 1
}
# alarm_sig_check FICHIER SIG : code 0 seulement si la signature est UNE seule
# signature, bonne (GOODSIG), et que VALIDSIG porte exactement ALARM_FPR
# (empreinte de la sous-clé ou de la clé primaire). Ni le code de retour de
# gpg, ni le nom de la clé ne comptent.
alarm_sig_check() {
	local st
	st=$(gpg --batch --status-fd 1 --verify "$2" "$1" 2>/dev/null || true)
	printf '%s\n' "$st" | awk -v f="$ALARM_FPR" '
		$1 != "[GNUPG:]" { next }
		$2 == "NEWSIG" { n++ }
		$2 == "GOODSIG" { g++ }
		$2 == "VALIDSIG" && ($3 == f || $12 == f) { v++ }
		$2 ~ /^(BADSIG|ERRSIG|EXPSIG|EXPKEYSIG|REVKEYSIG)$/ { bad++ }
		END { exit !(n == 1 && g == 1 && v == 1 && !bad) }'
}
# alarm_sig_ok FICHIER SIG : dans un GNUPGHOME jetable, effacé à la sortie
alarm_sig_ok() (
	G=$(mktemp -d)
	trap 'gpgconf --homedir "${G:?}" --kill all >/dev/null 2>&1; rm -rf "${G:?}"' EXIT
	chmod 700 "$G"
	export GNUPGHOME=$G
	alarm_key_get || { echo "build-b1lte-image: clé $ALARM_FPR introuvable sur les serveurs de clés" >&2; exit 1; }
	alarm_sig_check "$1" "$2"
)
# --- signature de l'archive (fin) ---
CURL=(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -L --fail)
if [ ! -s "$TAR" ]; then
	say "téléchargement d'Arch Linux ARM"
	"${CURL[@]}" -o "$TAR.part" "$TAR_URL"
	"${CURL[@]}" -o "$TAR.md5" "$TAR_URL.md5"
	"${CURL[@]}" -o "$TAR.sig" "$TAR_URL.sig"
	mv "$TAR.part" "$TAR"
fi
[ -s "$TAR.md5" ] || "${CURL[@]}" -o "$TAR.md5" "$TAR_URL.md5"
[ -s "$TAR.sig" ] || "${CURL[@]}" -o "$TAR.sig" "$TAR_URL.sig"
say "signature d'Arch Linux ARM"
alarm_sig_ok "$TAR" "$TAR.sig" ||
	die "signature refusée pour $TAR (attendu : une bonne signature de $ALARM_FPR) ; effacer $TAR, .md5 et .sig pour retélécharger"
[ "$(md5sum "$TAR" | cut -d' ' -f1)" = "$(cut -d' ' -f1 "$TAR.md5")" ] || die "md5 faux pour $TAR"

# --- écrire HORS chroot sans sortir de $R ---
# Hors chroot, un lien absolu sous $R se résout dans WSL : chmod, cp -a sur
# une destination existante, « > », touch, ln -sf ou mv vers un lien de
# dossier écriraient À TRAVERS lui (2e lancement, 2026-11-22 : chmod 755 sur
# usr/local/bin/devmem -> /usr/bin/busybox, absent de WSL, donc sans effet).
# dans_R CHEMIN… : chaque chemin, résolu comme le ferait l'hôte, reste sous $R.
dans_R() {
	local p r
	for p; do
		r=$(realpath -m -- "$p")
		case $r in "$RR" | "$RR"/*) ;; *) die "${p#"$R"} se résout hors de la racine : $r" ;; esac
	done
}
# garde_copie SOURCE DEST : aucun chemin que « cp -a SOURCE/. DEST/ » écrira
# ne passe par un lien qui sort de $R
garde_copie() {
	local hors
	dans_R "$2"
	[ -d "$1" ] && [ -d "$2" ] || die "garde_copie : $1 ou $2 n'est pas un dossier"
	hors=$( (cd "$1" && find . -mindepth 1 -printf '%P\0') | (cd "$2" && xargs -0r realpath -m --) |
		awk -v r="$RR/" 'index($0, r) != 1' || true)
	[ -z "$hors" ] || die "copie de $1 : écriture hors de la racine par un lien :
$hors"
}
# pas_lien FICHIER… : enlève le fichier s'il est un lien, avant « > » ou touch
pas_lien() { local p; for p; do if [ -L "$p" ]; then rm -f -- "$p"; fi; done; }
# cible_dans_R /CHEMIN : la cible finale d'un lien VUE DEPUIS LA RACINE (comme
# sur le téléphone) : absolue lue sous $R, relative depuis son dossier, « .. »
# arrêté à la racine ; rien n'est suivi sur l'hôte. Échoue si absente.
cible_dans_R() {
	local p=$1 t _
	for _ in $(seq 40); do
		if [ -L "$R$p" ]; then
			t=$(readlink -- "$R$p")
			case $t in /*) ;; *) t=$(dirname -- "$p")/$t ;; esac
			p=$(realpath -m -s -- "$t")
		else
			[ -e "$R$p" ] && printf '%s\n' "$p"
			return
		fi
	done
	return 1
}

# aucun micrologiciel Samsung dans l'image (ni .hcd, quel qu'il soit) ;
# lancé après les paquets puis aux contrôles de la fin, à l'identique
controle_fw() {
	local bad
	bad=$(find "$R/usr/lib/firmware" "$R/usr/local" -name 'brcmfmac4375*' -o -name 'bcmdhd*' \
		-o -name 'nvram.txt*' -o -name 'calliope*' -o -name 'cs35l40*' -o -name '*AUDIO_SLSI*' \
		-o -name 'SoundBoosterParam*' -o -name 'rxse.bin' -o -name 'txse*.bin' -o -name '*.hcd' 2>/dev/null | head)
	[ -z "$bad" ] || die "micrologiciel Samsung dans l'image : $bad"
}

# commande dans le chroot (aussi utilisée par cleanup)
# ZT_EMULE=1 : tout ce qui tourne ici passe par qemu-user ; les essais des
# applis ne jugent alors pas les durées (0.6, charge-temps.h, test-charge)
ch() { chroot "$R" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin HOME=/root LANG=C.UTF-8 ZT_EMULE=1 "$@"; }
cleanup() {
	# gpg-agent lancé par pacman-key dans le chroot : il tiendrait des
	# fichiers ouverts sous $R
	if [ -x "$R/usr/bin/gpgconf" ] && mountpoint -q "$R/dev" 2>/dev/null; then
		ch gpgconf --homedir /etc/pacman.d/gnupg --kill all >/dev/null 2>&1 || true
	fi
	# Démonter SANS RIEN PROPAGER à l'hôte. Sous WSL, /dev et /dev/pts sont
	# « shared » : une copie liée de /dev resterait leur pair, et démonter
	# $R/dev/pts démonterait aussi le vrai /dev/pts. Chaque arbre est d'abord
	# rendu privé (cela ne change que les montages sous $R) ; si ce n'est pas
	# possible, on ne démonte rien et on le dit.
	local m keep=
	if mountpoint -q "$R" 2>/dev/null && ! mount --make-rprivate "$R"; then
		echo "build-b1lte-image: ALERTE : $R ne peut pas être rendu privé ; rien n'est démonté" >&2
		return 0
	fi
	for m in var/cache/pacman/pkg tmp proc sys dev; do
		mountpoint -q "$R/$m" 2>/dev/null || continue
		if mount --make-rprivate "$R/$m"; then
			umount -lR "$R/$m"
		else
			echo "build-b1lte-image: ALERTE : $R/$m ne peut pas être rendu privé ; laissé monté" >&2
			keep=1
		fi
	done
	if [ -z "$keep" ] && mountpoint -q "$R" 2>/dev/null; then umount -l "$R"; fi
	true
}
trap cleanup EXIT
cleanup
# rien ne doit rester monté sous $R avant de l'effacer (/dev lié, cache…)
RR=$(realpath -m "$R")
left=$(findmnt -rn -o TARGET | awk -v a="$R" -v b="$RR" '$0 == a || $0 == b || index($0, a "/") == 1 || index($0, b "/") == 1')
[ -z "$left" ] || die "encore monté sous $R, rien n'est effacé :
$left"
rm -rf --one-file-system "${R:?}"
mkdir -p "$R"
say "décompression d'Arch Linux ARM"
bsdtar -xpf "$TAR" -C "$R" --no-xattrs --no-acls --no-fflags
# les dossiers où l'on écrit hors chroot sont de vrais dossiers de la racine
dans_R "$R/etc" "$R/etc/systemd/system" "$R/etc/systemd/network" "$R/usr/bin" "$R/usr/lib" \
	"$R/usr/local/bin" "$R/usr/local/sbin" "$R/usr/local/lib" "$R/usr/local/share"

# montages du chroot : rien sous $R ne doit être « shared » (un démontage s'y
# propagerait à l'hôte : défaut du 1er lancement, 2026-11-22). $R privé.
mount --bind "$R" "$R"
mount --make-private "$R"
# /dev PROPRE AU CHROOT : aucun nœud de WSL dans $R, ni bind ni rbind de
# /dev (systemd-tmpfiles du chroot changerait sinon les droits de /dev/kvm,
# /dev/loop-control… de l'hôte, avec les GID d'Arch). Les seuls nœuds
# utiles : null (pacman-key, hooks, make), zero, full, random, urandom, tty ;
# stdin et fd par /proc ; pts (nouvelle instance) et shm.
mount -t tmpfs -o mode=0755,nosuid devtmp "$R/dev"
mount --make-private "$R/dev"
DEVNODES="null:1:3 zero:1:5 full:1:7 random:1:8 urandom:1:9 tty:5:0"
for n in $DEVNODES; do
	IFS=: read -r nom maj min <<<"$n"
	mknod -m 0666 "$R/dev/$nom" c "$maj" "$min"
done
ln -s /proc/self/fd "$R/dev/fd"
ln -s /proc/self/fd/0 "$R/dev/stdin"
ln -s /proc/self/fd/1 "$R/dev/stdout"
ln -s /proc/self/fd/2 "$R/dev/stderr"
ln -s pts/ptmx "$R/dev/ptmx"
mkdir -m 0755 "$R/dev/pts"
mkdir -m 1777 "$R/dev/shm"
mount -t devpts -o newinstance,ptmxmode=0666,mode=0620,gid=5 devpts "$R/dev/pts"
mount --make-private "$R/dev/pts"
mount -t tmpfs -o mode=1777,nosuid,nodev shm "$R/dev/shm"
mount --make-private "$R/dev/shm"
# chaque nœud : périphérique caractère, bon majeur:mineur
for n in $DEVNODES; do
	IFS=: read -r nom maj min <<<"$n"
	[ -c "$R/dev/$nom" ] && [ "$(stat -c %t:%T "$R/dev/$nom")" = "$(printf '%x:%x' "$maj" "$min")" ] ||
		die "$R/dev/$nom n'est pas le périphérique caractère $maj:$min"
done
# rien sous $R ne vient du /dev de l'hôte : pas de devtmpfs, et un devpts
# distinct de celui de WSL
host=$(findmnt -rn -o TARGET,FSTYPE | awk -v a="$R" '($1 == a || index($1, a "/") == 1) && $2 == "devtmpfs"')
[ -z "$host" ] || die "/dev de l'hôte sous $R : $host"
[ "$(stat -c %d "$R/dev/pts")" != "$(stat -c %d /dev/pts)" ] || die "$R/dev/pts est le devpts de l'hôte"
mount -t proc proc "$R/proc"
mount -t sysfs sys "$R/sys"
mount -t tmpfs tmpfs "$R/tmp"
mkdir -p "$R/var/cache/pacman/pkg"
mount --bind "$PKGCACHE" "$R/var/cache/pacman/pkg"
mount --make-private "$R/var/cache/pacman/pkg"
shared=$(findmnt -rn -o TARGET,PROPAGATION | awk -v a="$R" '($1 == a || index($1, a "/") == 1) && $2 ~ /shared/')
[ -z "$shared" ] || die "montages « shared » sous $R (un démontage atteindrait l'hôte) :
$shared"
rm -f "$R/etc/resolv.conf"; cp -L /etc/resolv.conf "$R/etc/resolv.conf"
P="pacman --disable-sandbox --noconfirm"

# --- paquets ---
say "paquets"
# le noyau est celui de BOOT, jamais un paquet. Pas de linux-firmware (3e
# lancement, 2026-11-22) : rien d'utile au S10 (ses micrologiciels viennent du
# téléphone, zvendor-firmware), environ 1 Gio, et des .hcd Bluetooth Broadcom
# que le contrôle des micrologiciels refuse. Retiré après les paquets, et
# ignoré pour qu'une mise à jour ne le ramène pas.
sed -i 's/^#\?IgnorePkg *=.*/IgnorePkg   = linux-aarch64 linux-aarch64-headers linux-firmware linux-firmware-*/' "$R/etc/pacman.conf"
grep -q '^IgnorePkg   = linux-aarch64 linux-aarch64-headers linux-firmware linux-firmware-\*$' "$R/etc/pacman.conf"
ch sh -c 'pacman-key --init && pacman-key --populate archlinuxarm' >/dev/null
if ch pacman -Qq linux-aarch64 >/dev/null 2>&1; then
	ch $P -Rdd linux-aarch64 >/dev/null
fi
ch $P -Syu
# ztOS 0.6 (lot O0) : packages.txt, puis les fragments de paquets.d/ (ajouts
# et retraits), liste faite et vérifiée plus haut (fragments_paquets)
# shellcheck disable=SC2086 # un paquet par mot, voulu
ch $P -S --needed $PAQUETS
# 0.6 : la racine est réutilisée d'une construction à l'autre ; un paquet déjà là par
# dépendance (sqlite) n'est pas marqué par -S --needed : tous ceux de la liste
# sont marqués demandés par leur nom (relu plus bas par pacman -Qqe)
# shellcheck disable=SC2086
ch pacman -D --asexplicit $PAQUETS > /dev/null
# linux-firmware et ses paquets découpés : -Rns sans -dd, donc pacman
# s'arrête (et le script avec) si un autre paquet en dépend
QQ=$(ch pacman -Qq)	# un échec de pacman arrête le script (set -e)
mapfile -t FWPKG < <(grep -E '^linux-firmware(-|$)' <<<"$QQ" || true)
if [ "${#FWPKG[@]}" -gt 0 ]; then
	say "retrait de linux-firmware : ${FWPKG[*]}"
	ch $P -Rns "${FWPKG[@]}" >/dev/null
fi
QQ=$(ch pacman -Qq)
! grep -E '^linux-firmware(-|$)' <<<"$QQ" || die "linux-firmware encore installé"
# 0.6 : Angelfish et Qt retirés (packages.txt). Aucun des paquets retirés ne
# doit revenir par une dépendance ; xdg-open et libsqlite3, qui ne tenaient
# qu'à des dépendances, sont demandés par leur nom et relus ici
for p in angelfish qt6-webengine pyside6 qt6-svg qt6-wayland qt6-declarative qt6-base; do
	! grep -qx "$p" <<<"$QQ" || die "$p est dans l'image : Angelfish et Qt sont retirés depuis la 0.6 (demandé par : $(ch pacman -Qi "$p" | sed -n 's/^Required By *: //p'))"
done
! [ -e "$R/usr/bin/angelfish" ] && ! [ -e "$R/usr/share/applications/org.kde.angelfish.desktop" ] ||
	die "Angelfish : son programme ou son entrée sont encore dans l'image"
QE=$(ch pacman -Qqe)
grep -qx xdg-utils <<<"$QE" && [ -x "$R/usr/bin/xdg-open" ] ||
	die "xdg-utils absent ou pas demandé par son nom (xdg-open, appelé par le shell)"
grep -qx sqlite <<<"$QE" && ls "$R"/usr/lib/libsqlite3.so.* >/dev/null 2>&1 ||
	die "sqlite absent ou pas demandé par son nom (base des applications)"
say "sans Angelfish ni Qt : $(wc -l <<<"$QQ") paquets, $(du -sm --one-file-system "$R/usr" | cut -f1) Mio sous /usr ; xdg-utils $(ch pacman -Q xdg-utils | cut -d' ' -f2), sqlite $(ch pacman -Q sqlite | cut -d' ' -f2)"
# premier contrôle des micrologiciels dès les paquets (échec en 20 min, pas en 1 h)
controle_fw
ch gpgconf --homedir /etc/pacman.d/gnupg --kill all >/dev/null 2>&1 || true
rm -rf --one-file-system "${R:?}"/usr/lib/modules/*-ARCH "${R:?}"/boot/Image* "${R:?}"/boot/initramfs-linux*

# --- ztMETRO, construit dans le chroot (même liste que beyondx) ---
say "ztMETRO"
B=$R/usr/src/ztos
rm -rf --one-file-system "${B:?}"; mkdir -p "$B"
cp -a "$BX/ztmetro" "$B/ztmetro"
rm -rf --one-file-system "${B:?}/ztmetro/ref"
# nos correctifs, dans l'ordre, sur la COPIE (l'arbre beyondx n'est pas
# touché) : aucun décalage toléré, et le moindre rejet arrête tout
for p in "${ZPATCHES[@]}"; do
	echo "correctif ztMETRO : ${p##*/}"
	patch -d "$B/ztmetro" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "correctif ${p##*/} : ne s'applique pas exactement à ztmetro de $BX_COMMIT"
done
# 0503 (shell 5) : zbt, le client Bluetooth du shell 16, compilé dans Paramètres
# (le Makefile corrigé par 0503 nomme zbt/bt.c) ; posé après les correctifs
mkdir -p "$B/ztmetro/zbt"
cp "$SRC/applis/commun/bt.c" "$SRC/applis/commun/bt.h" "$B/ztmetro/zbt/" ||
	die "zbt (applis/commun/bt.c) absent : 0503 ne se compile pas sans lui"
# 0416 (shell 4) : le dessin des astérisques du code (pièce du shell 6, cairo seul)
mkdir -p "$B/ztmetro/zc"
install -m644 "$SRC/applis/commun/zc-pin-dessin.c" "$SRC/applis/commun/zc-pin.h" "$B/ztmetro/zc/" ||
	die "zc-pin-dessin.c absent : 0416 ne se compile pas sans lui"
ch sh -c 'cd /usr/src/ztos/ztmetro && make clean >/dev/null 2>&1; make -j"$(nproc)" all && make check-arch'
# verrouillage par code (lot 3, 2026-12-04) : zrn-passcoded et zrn-passcode,
# sources de la couche (passcoded/, reprises de ztOS 582c62c), compilés ici
# contre passcoded/passcode-proto.h du correctif 0021 et ztos-user.h de
# b05e159, avec les options de ztMETRO ; relus par controle_passcoded
install -d "$B/passcoded"
install -m644 "$DEVSRC/passcoded/zrn-passcoded.c" "$DEVSRC/passcoded/zrn-passcode.c" "$B/passcoded/"
ch sh -c 'cd /usr/src/ztos/passcoded &&
	F="-O2 -g -std=c11 -Wall -Wno-unused-parameter -I/usr/src/ztos/ztmetro/passcoded -I/usr/src/ztos/ztmetro" &&
	cc $F -o zrn-passcoded zrn-passcoded.c -lcryptsetup -lcrypto -lpthread &&
	cc $F -o zrn-passcode zrn-passcode.c'
install -Dm755 "$B/passcoded/zrn-passcoded" "$R/usr/local/sbin/zrn-passcoded"
install -Dm755 "$B/passcoded/zrn-passcode" "$R/usr/local/sbin/zrn-passcode"
# veille légère (0.6, ligne 1.7 ; shell 12, lot 3) : zveille,
# kernel/beyond1lte/veille/zveille.c, compilé ici, sans avertissement admis ;
# son unité (couche) est coupée sans /var/lib/ztos/veille.on
[ -s "$SRC/kernel/beyond1lte/veille/zveille.c" ] || die "kernel/beyond1lte/veille/zveille.c absent"
install -d "$B/zveille"
install -m644 "$SRC/kernel/beyond1lte/veille/zveille.c" "$B/zveille/"
ch sh -c 'cd /usr/src/ztos/zveille && cc -O2 -std=gnu11 -Wall -Wextra -Wshadow -Werror -o zveille zveille.c'
install -Dm755 "$B/zveille/zveille" "$R/usr/local/sbin/zveille"
Z=$B/ztmetro
for b in ztmetro apps/ztapps settings/ztsettings settings/ztos-passwd auth/ztos-polkit-agent \
		sounds/ztos-sounds splash/ztos-splash devtest/zrndevtest devices/ztdevices files/ztfiles \
		sound/ztsound power/ztpower osial/ztosial camera/ztcamera store/ztstore notifyd/ztnotifyd \
		phone/ztphone messages/ztmessages contacts/ztcontacts recorder/ztrecorder; do
	install -Dm755 "$Z/$b" "$R/usr/local/bin/${b##*/}"
done
for b in perfd/zrnperfd sensord/ztoscsf-sensord modemd/ztoscorenetworkingd csf/ztoscsf; do
	install -Dm755 "$Z/$b" "$R/usr/local/sbin/${b##*/}"
done
A=$R/usr/local/share/applications I=$R/usr/local/share/icons/hicolor/scalable/apps
install -d "$A" "$I"
for d in devices/ztdevices files/ztfiles sound/ztsound osial/ztosial power/ztpower camera/ztcamera \
		store/data/ztstore comm/ztphone comm/ztmessages comm/ztcontacts recorder/ztrecorder; do
	install -m644 "$Z/$d.desktop" "$A/"
	install -m644 "$Z/$d.svg" "$I/"
done
# ztOS 0.3 (correctif 0007) : Paramètres dans la liste des applications (il
# n'y avait que la vignette : beyondx n'a pas de ztsettings.desktop)
install -m644 "$Z/settings/ztsettings.desktop" "$A/"
install -Dm644 "$Z/store/data/sections" "$R/etc/ztstore/sections"
install -Dm644 "$Z/csf/components" "$R/etc/ztoscoresensorframework/components"
# ztOS 0.6 (shell 3, socle des applis) : applis/, compilées sur le cœur corrigé
# de $B/ztmetro, testées dans la racine arm64, installées ; avant l'effacement
# de $B (applis/image/etape-applis.sh, fichier du shell 3)
# shellcheck source=../applis/image/etape-applis.sh
. "$SRC/applis/image/etape-applis.sh"
rm -rf --one-file-system "${B:?}"

# --- surcouches de ztOS (pas celle de beyondx), puis notre couche ---
say "surcouches de ztOS"
garde_copie "$BX/os/overlay" "$R"
cp -a --no-preserve=ownership "$BX/os/overlay/." "$R/"
garde_copie "$BX/rootfs/overlay" "$R"
cp -a --no-preserve=ownership "$BX/rootfs/overlay/." "$R/"
# ztOS 0.5 (sons-05, décision de x13alx) : la sonnerie de beyondx, qui manquait.
# Même ligne que build-beyondx-image.sh (b05e159, l.235) ; ztMETRO la lit dans
# sounds/ztos/ring (zrnvibe.h, ZT_RING_OWN_DIR, sonnerie par défaut). Son
# empreinte (celle de b05e159) est relue par le bloc « sons-choix » de layer.sh.
dans_R "$R/usr/local/share/sounds/ztos/ring/omonullos-ring.wav"
install -Dm644 "$BX/audio/ringtone/omonullos-ring.wav" "$R/usr/local/share/sounds/ztos/ring/omonullos-ring.wav"
# notre surcharge de zboot-firstboot (sans resize2fs) reprend ce script de
# ztOS à l'identique : s'il a changé, la relire avant d'accepter l'image
echo "48a414353ea8d33b2fe2f63cb5d4d3bef6d37b4cb315a399ab8760f9b866de9e  $R/usr/local/sbin/zboot-firstboot
fa490378d44ed95abb0ce4a42e64a0c4c482ff34359e5d2e2f95a3dd01a3a46f  $R/etc/systemd/system/zboot-firstboot.service" |
	sha256sum -c --quiet - || die "zboot-firstboot de ztOS a changé : relire devices/samsung-beyond1lte (surcharge)"
# ztOS 0.3 : nos zcommons-fetch et ztos-media-fetch (overlay/usr/local/libexec)
# reprennent ceux de beyondx, notifications en clés anglaises (traduites par
# ztlang) au lieu de l'ouzbek : s'ils ont changé, relire notre copie
echo "640849603d8f66c6551ccf7df78d0b5a0e4b4347a335d5f1771085177ee600f3  $R/usr/local/libexec/zcommons-fetch
a6379c351b1678e19f6cda0f501bf77e26cbd02654092ecba9cc56972a38e3cf  $R/usr/local/libexec/ztos-media-fetch" |
	sha256sum -c --quiet - || die "zcommons-fetch ou ztos-media-fetch de beyondx a changé : relire notre copie (surcouche)"
# ce que beyondx laisse de côté (jamais essayé sur un S10), même liste, SAUF
# les cinq entrées du Store (ztOS 0.4, décision de x13alx, 2026-11-24) : ses deux
# services, son programme root, son script de l'AUR et sa règle polkit. Sans
# elles, « installer » échouait sur la 0.3 (unité introuvable). Les mises à
# jour de beyondx (ztos-update*) restent retirées : elles tirent les versions
# de ztOS de Zerone. Si une entrée gardée n'est plus dans skip.txt, beyondx a
# changé : arrêt, relire la liste.
STORE_GARDE='/etc/systemd/system/ztstore-install@.service
/etc/systemd/system/ztstore-admin@.service
/etc/polkit-1/rules.d/50-ztstore.rules
/usr/local/sbin/ztstore-helper
/usr/local/libexec/ztstore/'
SKIP=$(grep -v '^#' "$BX/image/beyondx/skip.txt")
while read -r g; do
	grep -qxF -- "$g" <<<"$SKIP" || die "skip.txt de beyondx : « $g » n'y est plus, relire la liste"
done <<<"$STORE_GARDE"
grep -vxF -- "$STORE_GARDE" <<<"$SKIP" | while read -r p; do
	if [ -n "$p" ]; then rm -rf --one-file-system "${R:?}/${p#/}"; fi
done
# les fichiers du Store gardés sont ceux de b05e159, relus le 2026-11-24
# (ztstore-helper ne télécharge rien lui-même : pacman -S --needed depuis les
# dépôts de pacman.conf ; ztstore-aur clone aur.archlinux.org et compile sous
# le nom de la personne, jamais en root) : s'ils ont changé, les relire.
# ztOS 0.5 (0045) : layer.sh remplace ensuite ztstore-helper par notre copie
# (surcouche, notifications en clés store.installed et store.removed) ; si
# celui de beyondx a changé, relire aussi notre copie
echo "b28f8331b432cb44b31008488d4d65765bee9b14e05ff7433fe3b3c6c69d2bae  $R/etc/systemd/system/ztstore-install@.service
43f3fc113b3cc8ee65ab2a613c6de51441dd14588a8417cf8bc7c49d9cd1919f  $R/etc/systemd/system/ztstore-admin@.service
795ee0cb86de3614b473d517ddd2c5d99d429a2983e3af0ad7c0a87fee282975  $R/etc/polkit-1/rules.d/50-ztstore.rules
97c5f76220964805ce7d65209d93c8cc0e49e4f0ff2fa883a5ec5e93a4ab6ed2  $R/usr/local/sbin/ztstore-helper
bfc8704529bba3136c6a43e022fdd65ab7ac6b6cbb6257303bd417d649b96614  $R/usr/local/libexec/ztstore/ztstore-aur" |
	sha256sum -c --quiet - || die "fichiers du Store de beyondx changés ou absents : les relire"
# systemd-networkd garde usb0 ; pas de Wi-Fi au premier démarrage
mv -T "$R/etc/systemd/network/20-wlan.network" "$R/etc/systemd/network/20-wlan.network.disabled"
install -d "$R/usr/local/share/fonts/selawik"
install -m644 "$BX"/os/fonts/selawik/*.ttf "$R/usr/local/share/fonts/selawik/"
install -Dm644 "$BX/os/fonts/rubik/Rubik-VF.ttf" "$R/usr/local/share/fonts/rubik/Rubik-VF.ttf"
install -Dm644 "$BX/os/fonts/rubik/OFL.txt" "$R/usr/local/share/fonts/rubik/OFL.txt"
install -d "$R/usr/local/share/backgrounds/ztos"
garde_copie "$BX/os/wallpapers/default" "$R/usr/local/share/backgrounds/ztos"
cp -a --no-preserve=ownership "$BX/os/wallpapers/default/." "$R/usr/local/share/backgrounds/ztos/"
# la série « Oʻzbekiston » retirée pour de bon (décision de x13alx, 2026-12-06)
retire_ouzbekistan "$R" || die "série « Oʻzbekiston » : retrait impossible"
# ztOS 0.3 : l'outil des fonds Wikimedia Commons (Paramètres > thème), que
# zcommons-fetch cherche ici : absent jusqu'à la 0.2.2, d'où « Téléchargement
# impossible (not installed) ». La liste sans la série « Oʻzbekiston »
# (décision de x13alx, 2026-11-24) : 10 séries de 16.
install -Dm644 "$BX/os/wallpapers/commons-fetch.py" "$R/usr/local/lib/omonullos/wallpapers/commons-fetch.py"
python3 -I - "$BX/os/wallpapers/commons-picked.json" "$R/usr/local/lib/omonullos/wallpapers/commons-picked.json" <<'PY' ||
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d.pop("Oʻzbekiston")
assert len(d) == 10 and all(len(v) == 16 for v in d.values())
assert not any("zbek" in k for k in d)
json.dump(d, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False, indent=1)
PY
	die "commons-picked.json de beyondx : série « Oʻzbekiston » introuvable, ou pas 10 séries de 16 après"
chmod 644 "$R/usr/local/lib/omonullos/wallpapers/commons-picked.json"

DEVROOT=$SRC
. "$DEVSRC/layer.sh"
# droits des programmes : jamais à travers un lien (chmod suit les liens, et
# hors chroot un lien absolu vise WSL)
find "$R/usr/local/sbin" "$R/usr/local/bin" -maxdepth 1 -type f -exec chmod 755 {} +
if [ -d "$R/etc/sudoers.d" ]; then find "$R/etc/sudoers.d" -maxdepth 1 -type f -exec chmod 440 {} +; fi
# chaque lien de ces deux dossiers se résout DANS la racine
while IFS= read -r -d '' l; do
	c=$(cible_dans_R "${l#"$R"}") ||
		die "lien ${l#"$R"} -> $(readlink -- "$l") : cible absente de la racine"
	dans_R "$R$c"
done < <(find "$R/usr/local/sbin" "$R/usr/local/bin" -maxdepth 1 -type l -print0)
# les fonds et sonneries de ztOS (--media), après la couche : rien de ce
# qu'elle a posé n'est remplacé (relu par pose_media). Image privée.
say "fonds et sonneries de ztOS"
pose_media "$MEDIA" "$R" || die "fonds et sonneries : pose impossible"

# --- réglages ---
say "utilisateur, langue, services"
ln -sfT ../usr/share/zoneinfo/Europe/Paris "$R/etc/localtime"
sed -i -e 's/^#\(fr_FR.UTF-8 UTF-8\)/\1/' -e 's/^#\(en_US.UTF-8 UTF-8\)/\1/' "$R/etc/locale.gen"
ch locale-gen >/dev/null
pas_lien "$R/etc/locale.conf"
echo 'LANG=fr_FR.UTF-8' > "$R/etc/locale.conf"
# l'utilisateur de l'archive, alarm, RENOMMÉ metro (ztOS 0.4, décisions de
# x13alx, 2026-11-24) : même UID et GID (1000), dossier déplacé dans /home/metro,
# dans wheel, input et video. Mot de passe initial « beyond1lte », connu et
# écrit dans la doc (connexion par la console série), posé par chpasswd sur
# l'entrée standard ; compte NON expiré : le changement se fait au premier
# démarrage par Paramètres > mot de passe, que ztmetro-session ouvre à chaque
# session tant que le marqueur ~/.config/ztos/mot-de-passe-a-changer existe
# (Paramètres l'efface quand ztos-passwd réussit ; le Store n'installe rien
# avant : correctif 0011). root verrouillé (comme depuis la 0.3).
grep -q '^alarm:' "$R/etc/passwd" && ! grep -q '^metro:' "$R/etc/passwd" && ! grep -q '^metro:' "$R/etc/group" ||
	die "archive inattendue : pas d'utilisateur alarm, ou metro déjà là"
dans_R "$R/home/alarm" "$R/home/metro"
[ ! -e "$R/home/metro" ] && [ ! -L "$R/home/metro" ] || die "/home/metro existe déjà dans l'archive"
ch usermod -l metro -d /home/metro -m alarm
ch groupmod -n metro alarm
ch usermod -aG wheel,input,video metro
printf 'metro:beyond1lte\n' | ch chpasswd || die "chpasswd metro"
ch passwd -l root >/dev/null
IFS=: read -r _ _ uid gid _ home _ < <(grep '^metro:' "$R/etc/passwd")
[ "$uid:$gid:$home" = 1000:1000:/home/metro ] || die "metro : $uid:$gid:$home au lieu de 1000:1000:/home/metro"
dans_R "$R$home"
mkdir -p "$R$home"
garde_copie "$R/etc/skel" "$R$home"
cp -a --no-preserve=ownership "$R/etc/skel/." "$R$home/"
dans_R "$R$home/.config/ztos/mot-de-passe-a-changer"
install -Dm644 /dev/stdin "$R$home/.config/ztos/mot-de-passe-a-changer" <<'MARQUE'
Le mot de passe de ce compte est encore celui de l'installation (beyond1lte).
Paramètres > mot de passe le change et efface ce fichier. Tant qu'il est là,
le Store n'installe rien.
MARQUE
chown -hR "$uid:$gid" "$R$home"
[ -d "$R$home/.config/ztmetro" ] || die "pas de ~/.config/ztmetro dans $home"
install -Dm644 /dev/stdin "$R/etc/ztos/user.conf" <<USERCONF
ZTOS_USER=metro
ZTOS_UID=$uid
ZTOS_GID=$gid
ZTOS_HOME=$home
USERCONF
ch /usr/local/sbin/ztos-user-dropins >/dev/null
ch update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true
ch fc-cache -f >/dev/null 2>&1 || true

for u in greetd systemd-networkd systemd-resolved systemd-timesyncd; do
	ch systemctl enable "$u" >/dev/null 2>&1 || die "impossible d'activer $u"
done
# modules du noyau (--modules) : posés, indexés ; zwlan-b1lte charge ceux du
# Wi-Fi, zgpu-b1lte ceux du GPU, zson-b1lte ceux du son, eux seuls
dans_R "$R/usr/lib/modules"
install -d -m755 "$R/usr/lib/modules/$MOD_KREL/extra"
for m in $MODS_KO; do install -m644 "$MODS/$m" "$R/usr/lib/modules/$MOD_KREL/extra/"; done
# ztOS 0.4.1 : les index du noyau, avant depmod (plus d'avertissements)
for m in $MODS_IDX; do install -m644 "$MODS/$m" "$R/usr/lib/modules/$MOD_KREL/"; done
ch depmod -a "$MOD_KREL" || die "depmod $MOD_KREL"
grep -q '^extra/pcie-exynos9820.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" &&
	grep '^extra/brcmfmac.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/brcmutil.ko' &&
	grep '^extra/brcmfmac.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/cfg80211.ko' &&
	grep '^extra/panfrost.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/gpu-sched.ko' &&
	grep '^extra/snd-zrn-abox-b1lte.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/snd-pcm.ko' &&
	grep '^extra/snd-zrn-abox-b1lte.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/snd.ko' &&
	grep '^extra/snd-zrn-abox-b1lte.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/i2c-algo-bit.ko' ||
	{ sed 's/^/    /' "$R/usr/lib/modules/$MOD_KREL/modules.dep" >&2; die "modules.dep inattendu"; }
# Bluetooth (ztOS 0.5) : seulement si le BOOT a été construit avec BT=1 ;
# hci_uart dépend de bluetooth et de btbcm
if [ -e "$R/usr/lib/modules/$MOD_KREL/extra/hci_uart.ko" ]; then
	grep '^extra/hci_uart.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/btbcm.ko' &&
		grep '^extra/hci_uart.ko:' "$R/usr/lib/modules/$MOD_KREL/modules.dep" | grep -q 'extra/bluetooth.ko' ||
		{ sed 's/^/    /' "$R/usr/lib/modules/$MOD_KREL/modules.dep" >&2; die "modules.dep inattendu (Bluetooth)"; }
fi
# balises (ztOS 0.4) : la version de VERSION et le noyau construit
remplace_balises "$R" "$MOD_KERNEL" || die "balises : remplacement impossible"
# ztOS 0.3 (2026-11-24) : NetworkManager activé (le Wi-Fi, chargé par
# zwlan-b1lte ; usb0 non géré : conf.d/50-zb1lte-usb0.conf) ; pas d'attente du
# réseau au démarrage, pas de sshd
ch systemctl enable NetworkManager >/dev/null 2>&1 || die "impossible d'activer NetworkManager"
ch systemctl disable NetworkManager-wait-online sshd >/dev/null 2>&1 || true
# ztOS 0.5 (bluetooth-05) : bluetoothd (bluez) activé ; sans hci0 (zbt-b1lte
# en simulation, le défaut), il attend sans rien faire
ch systemctl enable bluetooth >/dev/null 2>&1 || die "impossible d'activer bluetooth"
ch systemctl set-default graphical.target >/dev/null
S=$R/etc/systemd/system
mkdir -p "$S/getty.target.wants"
ln -sfT /usr/lib/systemd/system/serial-getty@.service "$S/getty.target.wants/serial-getty@ttyGS0.service"
for t in sleep suspend hibernate hybrid-sleep suspend-then-hibernate; do
	ln -sfT /dev/null "$S/$t.target"
done
ln -sfT /dev/null "$S/mkinitcpio-generate-shutdown-ramfs.service"
for u in $(ls "$S"/*.wants/ | grep '\.service$' | sort -u); do
	[ -e "$S/$u" ] || [ -e "$R/usr/lib/systemd/system/$u" ] || [ "${u%@*}" != "$u" ] ||
		die "activé mais absent : $u"
done

# --- contrôles : ni micrologiciel Samsung, ni modem ; Wi-Fi par zwlan-b1lte seul ---
say "contrôles"
controle_fw
for u in zmodem zwlan zwlan-guard zaudio zgpu omonullos-update-check; do
	[ ! -e "$S/$u.service" ] || die "$u ne doit pas être dans cette image"
done
[ -x "$R/usr/bin/zufs" ] && [ -x "$R/usr/bin/busybox" ] && [ -x "$R/usr/bin/zacpm-b1lte" ] ||
	die "zufs, busybox ou zacpm-b1lte absent de /usr/bin"
# modem (ztOS 0.5.2, décision de x13alx du 2026-12-12) : zmodemd dans l'image,
# démarré EN RÉEL par défaut depuis 053-defauts (modem.off l'emporte), et le
# module du BOOT (MODEM=1) ; relu ici, une fois les
# modules posés (controle_modem de layer.sh ; K : kernel/beyond1lte, posé par
# la couche)
controle_modem "$R" "$DEVROOT/kernel/beyond1lte" ||
	die "modem : zmodemd-b1lte@.service absent ou modifié, sans [Install] WantedBy=multi-user.target, zmodemd-b1lte@reel non lié (ou un autre lien zmodemd*), lanceur sans modem.off lu avant tout, sans sa coupure (zboot.modem=off), sa lecture seule ou ses deux modes, zmodemd différent du dépôt, zrn-modem-b1lte.ko absent (BOOT sans MODEM=1), ou un modem.* dans /etc/ztos ou /var/lib/ztos de l'image"
# Wi-Fi (ztOS 0.3) : chargé par zwlan-b1lte seulement, NetworkManager activé
# (depuis la 0.4, les modules sont toujours là : --modules est obligatoire)
controle_wlan "$R" ||
	die "Wi-Fi : liste noire incomplète, chargement hors zwlan-b1lte, zwlan-b1lte ou sa garde non activés, NetworkManager non activé, usb0 géré, ou zwlan présent"
# GPU (ztOS 0.4) : panfrost chargé par zgpu-b1lte seulement, jamais en réel
# d'office (controle_gpu de layer.sh, relu sur l'image finie)
controle_gpu "$R" ||
	die "GPU : liste noire sans panfrost, chargement hors zgpu-b1lte, zgpu-b1lte ou sa garde non activés, écriture possible, ou gpu.on/gpu.read dans l'image"
# son (ztOS 0.4) : chargé par zson-b1lte seulement, activé d'office, avec les
# gains de Samsung et un plafond, Haut-parleurs à chaque session
# (controle_son de layer.sh, relu sur l'image finie)
controle_son "$R" ||
	die "son : zson-b1lte ou sa garde non activés, options (gains 17/17/16 sourcés, vol_max <= -6 dB) fausses, chargement hors zson-b1lte, sortie de session non fixée, ou zaudio/ztos-soundd présent"
# mesures (ztOS 0.4) : zmesure-b1lte en lecture seule, minuteur jamais activé
# d'office (controle_zmesure de layer.sh, relu sur l'image finie)
controle_zmesure "$R" ||
	die "zmesure-b1lte : absent, activé d'office, unité non protégée, ou accès autre que la lecture"
# ztOS 0.4 : le seul noyau de l'image est celui de l'image BOOT ; os-release
# dit cette version et ce noyau ; plus aucune balise nulle part
controle_noyau "$R" "$MOD_KREL" "$MODS" || die "noyau de l'image différent de celui de $MOD_BOOT"
controle_osrelease "$R" "$MOD_KERNEL" || die "os-release ne dit pas ztOS $ZTOS_PRETTY, noyau $MOD_KERNEL"
controle_balises "$R" || die "balises restantes dans l'image"
# plus aucun ancien nom « b1 » (renommé « b1lte » le 2026-11-24), relu sur
# l'image finie (controle_anciens_noms de layer.sh)
controle_anciens_noms "$R" || die "ancien nom « b1 » dans l'image"
# le Store peut installer, sans ztos-update* (controle_store de layer.sh,
# relu sur l'image finie)
controle_store "$R" || die "Store : un de ses fichiers manque, règle polkit sans mot de passe, ou ztos-update* dans l'image"
# la luminosité (2026-12-04, docs/etudes/etude-luminosite.md, voie A) : brightnessctl
# et la règle udev de bx-panel, bl_dry jamais réglé dans modprobe.d ; depuis
# le 2026-12-04 (luminosite-2) : zluminosite-b1lte (réel d'office), sans
# /etc/ztos/bl.dry (controle_luminosite de layer.sh, relu sur l'image finie)
controle_luminosite "$R" ||
	die "luminosité : brightnessctl absent, règle udev 90-zb1lte-backlight absente, lien ou modifiée, bl_dry réglé dans modprobe.d, zluminosite-b1lte absent, modifié ou non activé, /etc/ztos/bl.dry dans l'image, ou parameters/bl_dry nommé ailleurs"
# la tuile lampe (ztOS 0.5, 2026-12-06) : règle udev de white:torch, pilote
# du flash chargé par zlampe-b1lte seulement (controle_lampe et controle_zlampe
# de layer.sh, relus sur l'image finie ; 0.5.1 : le pilote peut être dans l'image)
controle_lampe "$R" ||
	die "lampe : règle udev 90-zb1lte-lampe absente, lien ou modifiée, une autre règle nomme white:torch, ou s2mpb02-flash-b1lte nommé dans modprobe.d hors de la liste noire de zlampe-b1lte.conf"
controle_zlampe "$R" ||
	die "lampe : zlampe-b1lte, son unité, lampe.on ou sa liste noire absents ou modifiés"
# les tables de l'ultra grand-angle (ztOS 0.6, ligne 12 ; controle_tables_cam
# de layer.sh, sur l'image finie) : absentes sans zcam-s5k-b1lte, sinon
# seulement dans /usr/lib/firmware/ztos, exactes, avec leur provenance
controle_tables_cam "$R" ||
	die "tables du S5K3P9 : présentes sans zcam-s5k-b1lte (ou l'inverse), ailleurs que /usr/lib/firmware/ztos, conteneur ZTS5K faux, ou provenance absente ou différente"
# le pas de ligne des tampons en vrai d'office (version corrective de la 0.5,
# décision de x13alx du 2026-12-06 ; controle_pitch de layer.sh, relu sur
# l'image finie)
controle_pitch "$R" ||
	die "pitch : zpitch-b1lte absent, modifié ou non activé, /etc/ztos/pitch.dry dans l'image, pitch_dry réglé dans modprobe.d, ou parameters/pitch_dry nommé ailleurs"
# l'utilisateur metro, sudo et l'accès (ztOS 0.4 ; controle_compte et
# controle_acces de layer.sh, sur l'image finie seulement)
controle_compte "$R" ||
	die "compte : metro absent ou pas en UID 1000 dans wheel/input/video, alarm restant, root non verrouillé, compte expiré, marqueur absent, ou règle sudo en trop (99-ztos-alarm, zrn-pushd, NOPASSWD)"
controle_acces "$R" ||
	die "accès : ssh, sshd ou telnet activé ou installé, ou console série ttyGS0 absente, surchargée ou à connexion automatique"
# 0.5.2 (2026-12-12) : le délai d'inactivité de la console série
# (controle_console de layer.sh)
controle_console "$R" ||
	die "console série : délai d'inactivité de ttyGS0 absent ou modifié, ou /etc/bash.bashrc ne le lit pas en dernière ligne"
# 0.5.2 (décision de x13alx du 2026-12-12, correctif ztMETRO 0114) : la console
# série éteinte par défaut, allumée par le témoin des données
# (controle_console_serie de layer.sh)
controle_console_serie "$R" ||
	die "console série : témoin dans l'image, surcharge de serial-getty@ttyGS0 absente, modifiée ou doublée, getty de ttyGS0 non lié, port série retiré du gadget, ztos-console-serie absent, non exécutable ou trop large (sudo, gadget, autre unité, autre écriture), son unité liée ou avec un [Install], ou règle polkit autre que « start » de ztos-console-serie@on|off par la session active"
# ztOS 0.6 (lot O0) : les contrôles des fragments de couche.d/, relus sur
# l'image finie (fragments-b1lte.sh)
fragments_couche_controler "$R"

# --- rangement ---
say "rangement"
pas_lien "$R/etc/zboot-firstboot" "$R/etc/machine-id" "$R/etc/ztos-build"
touch "$R/etc/zboot-firstboot"
rm -f "$R/etc/resolv.conf"; ln -sfT /run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"
# 0.5.3.1 (décision de x13alx du 2026-12-13) : DNS de secours FDN et LDN seuls,
# sans Quad9 ; aucun autre FallbackDNS (ni resolved.conf, ni autre conf.d)
r=$(cat "$R/etc/systemd/resolved.conf" "$R"/etc/systemd/resolved.conf.d/*.conf "$R"/usr/lib/systemd/resolved.conf.d/*.conf 2>/dev/null | grep -E '^[[:space:]]*FallbackDNS[[:space:]]*=' || true)	# (set -e : un dossier absent n'arrête pas)
[ "$r" = 'FallbackDNS=80.67.169.12#ns0.fdn.fr 2001:910:800::12#ns0.fdn.fr 80.67.188.188 2001:913::8' ] ||
	die "systemd-resolved : DNS de secours autres que FDN et LDN (50-zb1lte-secours.conf), ou réglés ailleurs"
: > "$R/etc/machine-id"
rm -rf --one-file-system "${R:?}/var/log/pacman.log" "${R:?}"/root/.bash_history "${R:?}"/etc/ssh/ssh_host_*
{
	echo "ztOS $ZTOS_PRETTY beyond1lte, racine"
	echo "construite $(date -u +%Y-%m-%dT%H:%MZ)"
	echo "depot $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo inconnu)"
	echo "omonullos-beyondx $BX_COMMIT"
	echo "media ztos-media $MEDIA_COMMIT (23 morceaux)"
	echo "noyau $MOD_KERNEL, image BOOT $(cut -c1-16 "$MODS/boot.sha256"), modules $(sha256sum < "$MODS/SHA256SUMS" | cut -c1-16)"
	for p in "${ZPATCHES[@]}"; do echo "correctif ztmetro ${p##*/} $(sha256sum < "$p" | cut -c1-16)"; done
} > "$R/etc/ztos-build"
if [ "$PARTS" = deux ]; then
	# deux partitions : la racine est réunie avant systemd par
	# kernel/beyond1lte/pre-root-sysdata.sh, le fstab ne la nomme plus
	pas_lien "$R/etc/fstab"
	printf '%s\n' "# ztOS sur le Galaxy S10 (beyond1lte), deux partitions : la racine est" \
		"# réunie par l'initramfs (ZR_SYS en lecture seule + ZR_DATA), rien à monter ici." \
		"# Aucune partition du téléphone n'est montée par fstab (règles 1 et 12)." > "$R/etc/fstab"
	# forme B (2026-12-12) : ni zboot-grow, base de pacman avec le système ;
	# 0.5.2 (052-sans-aur) : ni ztstore-helper, ni ztstore-aur, ni leurs unités et règle
	# (forme_b et controle_forme_b de layer.sh)
	forme_b "$R" || die "forme B : racine inattendue (base de pacman, DBPath déjà réglé, pièces du Store absentes ou en lien, /usr/local/libexec/ztstore avec autre chose que ztstore-aur, ou /usr/lib/ztos/pacman déjà là)"
	controle_forme_b "$R" ||
		die "forme B : zboot-grow, zsuper ou ZR_ARCH restant, fstab avec /, base de pacman mal placée, pièce d'installation du Store restante (ztstore-helper, ztstore-aur, ztstore-install@, ztstore-admin@, 50-ztstore.rules), machine-id non vide, clé d'hôte SSH, ou micrologiciels hors de /run/ztos/firmware"
	# ztOS 0.6 (lot O0) : les fragments acceptent aussi la forme B
	fragments_couche_controler "$R"
fi
cleanup
trap - EXIT

# Décision de x13alx du 2026-12-13 : le système s'appelle « ztOS » ; l'ancien nom
# (« ZT Metro OS » et ses variantes) ne doit rester nulle part dans l'image,
# binaires compris
say "nom du système"
bash "$SRC/scripts/controle-nom-ztos.sh" "$R" || die "l'ancien nom du système (ZT Metro OS) est dans l'image"

if [ "$PARTS" = deux ]; then
	say "image du système (deux partitions)"
	OUT=${OUT%-root.img}-system.img
	"$SRC/scripts/mkimage-systeme-b1lte.sh" "$R" "$OUT" --donnees-essai "${OUT%-system.img}-data-essai.img"
	echo "B1LTE_IMAGE_OK $OUT"
	exit 0
fi
say "image"
rm -f "$OUT" "$OUT.zst"
mke2fs -q -t ext4 -L ZR_ARCH -m 1 -O ^orphan_file -d "$R" "$OUT" "$SIZE"
e2fsck -fn "$OUT" | tail -n 2
zstd -q -T0 -19 -k "$OUT" -o "$OUT.zst"
sha256sum "$OUT" "$OUT.zst"
ls -ls "$OUT" "$OUT.zst"
echo "B1LTE_IMAGE_OK $OUT"
