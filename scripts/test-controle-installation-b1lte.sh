#!/bin/bash
# Test de scripts/controle-installation-b1lte.sh (image du système et BOOT
# d'une même construction, version du dépôt), sans root et sans téléphone.
# Écrit pour ztOS beyond1lte, 2026-12-12 (branche 052-formeb, écart E1).
#
#   bash scripts/test-controle-installation-b1lte.sh
#
# 1. De petits EROFS ZR_SYS faits ici (mkfs.erofs), avec os-release et
#    /etc/ztos-build tels que build-b1lte-image.sh les écrit, et de faux BOOT
#    qui portent une bannière de noyau ; la version vient du VERSION du dépôt.
# 2. S'ils sont là (WSL du poste), les vrais fichiers de l'installation du
#    2026-12-12 : l'image du système faite avec le BOOT #94 doit être refusée
#    avec le BOOT #97 (ce qui a été installé, écart E1) et acceptée avec le
#    #94, sous un VERSION d'essai à 0.5.1 (la version de cette image).
#    Variables : SYS_REEL, BOOT97_REEL, BOOT94_REEL.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
C=$D/scripts/controle-installation-b1lte.sh
command -v mkfs.erofs >/dev/null && command -v dump.erofs >/dev/null || { echo "erofs-utils absent"; exit 2; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }
. "$D/scripts/version.sh" || exit 2
# 2026-12-13 : VERSION nomme aussi le BOOT attendu (ZTOS_BOOT) ; les images
# d'ici sont faites pour #98 : un VERSION d'essai, le dépôt pour le reste
printf 'ZTOS_VERSION=%s\nZTOS_STAGE=%s\nZTOS_NOYAU=%s\nZTOS_BOOT=98\n' "$ZTOS_VERSION" "$ZTOS_STAGE" "$ZTOS_NOYAU" > "$T/V98"
export ZTOS_VERSION_FILE=$T/V98
. "$D/scripts/version.sh" || exit 2
KREL=7.3.7$ZTOS_KSUFFIX

boot() {	# boot FICHIER N [KREL] : un faux BOOT, deux bannières comme un vrai noyau
	{ head -c 4096 /dev/zero
	  printf 'Linux version %s (x13alx@ztos) (aarch64-linux-gnu-gcc 15) #%s SMP PREEMPT\n' "${3:-$KREL}" "$2"
	  head -c 4096 /dev/zero
	  printf 'Linux version %s (x13alx@ztos) (aarch64-linux-gnu-gcc 15) #%s SMP PREEMPT Sat Dec 12 07:30:00 UTC 2026\n' "${3:-$KREL}" "$2"
	  head -c 4096 /dev/zero; } > "$1"
}
# systeme FICHIER BOOT N [MODIF] : un EROFS ZR_SYS fait pour BOOT et #N
systeme() {
	local r=$T/r
	rm -rf "${r:?}"; mkdir -p "$r/etc" "$r/usr/lib"
	printf 'NAME="ztOS"\nPRETTY_NAME="ztOS %s"\nVERSION="%s"\nVERSION_ID="%s"\nZTOS_KERNEL="%s #%s"\n' \
		"$ZTOS_PRETTY" "$ZTOS_PRETTY" "$ZTOS_VERSION_ID" "$KREL" "$3" > "$r/etc/os-release"
	cp "$r/etc/os-release" "$r/usr/lib/os-release"
	printf 'ztOS %s beyond1lte, racine\nnoyau %s #%s, image BOOT %s, modules 0123456789abcdef\ncorrectif ztmetro 0001-x.patch 0000000000000000\n' \
		"$ZTOS_PRETTY" "$KREL" "$3" "$(sha256sum < "$2" | cut -c1-16)" > "$r/etc/ztos-build"
	[ -z "${4:-}" ] || (cd "$r" && eval "$4")
	rm -f "$1"; mkfs.erofs -L "${ETIQ:-ZR_SYS}" "$1" "$r" >/dev/null 2>&1 || { echo "mkfs.erofs a échoué"; exit 2; }
}
lance() { OUT=$(bash "$C" "$@" 2>&1); RC=$?; }
oui() { [ "$RC" = 0 ] && grep -q '^CONTROLE_INSTALLATION_OK$' <<<"$OUT" && ok "$1" || ko "$1 : code $RC : $OUT"; }
non() { [ "$RC" = 1 ] && grep -q -- "$2" <<<"$OUT" && ! grep -q CONTROLE_INSTALLATION_OK <<<"$OUT" && ok "$1 : refusé ($(tail -n 1 <<<"$OUT" | cut -c1-110))" || ko "$1 : code $RC : $OUT"; }

echo "--- images faites ici (version du dépôt : $ZTOS_PRETTY)"
boot "$T/b98" 98; boot "$T/b97" 97
systeme "$T/s98" "$T/b98" 98
lance "$T/s98" "$T/b98"; oui "système et BOOT de la même construction"
lance "$T/s98" "$T/b97"; non "système fait pour un autre BOOT" "faite pour le BOOT .* le BOOT donné est .* (#97)"
systeme "$T/s97" "$T/b97" 97
lance "$T/s97" "$T/b97"; non "paire #97 cohérente, mais VERSION attend le BOOT #98" "VERSION attend le BOOT #98"
printf 'ZTOS_VERSION=0.6\nZTOS_STAGE=alpha\nZTOS_NOYAU=%s\nZTOS_BOOT=98\n' "$ZTOS_NOYAU" > "$T/V06"
systeme "$T/s-06" "$T/b98" 98 "sed -i 's/$ZTOS_VERSION_ID/0.6-alpha/; s/\"$ZTOS_PRETTY\"/\"0.6 alpha\"/; s/\"ztOS $ZTOS_PRETTY\"/\"ztOS 0.6 alpha\"/' etc/os-release usr/lib/os-release"
OUT=$(ZTOS_VERSION_FILE=$T/V06 bash "$C" "$T/s-06" "$T/b98" 2>&1); RC=$?
oui "image 0.6 sur un noyau $ZTOS_NOYAU (#98) : versions différentes, même BOOT, acceptée"
boot "$T/b98bis" 98; printf 'x' >> "$T/b98bis"
lance "$T/s98" "$T/b98bis"; non "BOOT de même numéro mais autre empreinte" "faite pour le BOOT"
systeme "$T/s-ban" "$T/b97" 98
lance "$T/s-ban" "$T/b97"; non "empreinte notée juste, bannière d'un autre numéro" "bannière du noyau du BOOT"
boot "$T/b98-autre" 98 "7.3.7-ztos0.4-beyond1lte"; systeme "$T/s-autre" "$T/b98-autre" 98
lance "$T/s-autre" "$T/b98-autre"; non "BOOT d'une autre version de noyau" "bannière du noyau du BOOT"
systeme "$T/s-ver" "$T/b98" 98 "sed -i 's/$ZTOS_VERSION_ID/0.5.1-alpha/; s/\"$ZTOS_PRETTY\"/\"0.5.1 alpha\"/' etc/os-release usr/lib/os-release"
lance "$T/s-ver" "$T/b98"; non "image d'une autre version que VERSION" "le dépôt (VERSION) dit"
systeme "$T/s-lib" "$T/b98" 98 "echo X=1 >> usr/lib/os-release"
lance "$T/s-lib" "$T/b98"; non "les deux os-release diffèrent" "diffèrent"
systeme "$T/s-zb" "$T/b98" 98 "sed -i 's/ #98, image/ #97, image/' etc/ztos-build"
lance "$T/s-zb" "$T/b98"; non "ztos-build et os-release en désaccord" "/etc/ztos-build dit"
systeme "$T/s-sans" "$T/b98" 98 "rm etc/ztos-build"
lance "$T/s-sans" "$T/b98"; non "pas de /etc/ztos-build" "pas de /etc/ztos-build"
systeme "$T/s-suf" "$T/b98" 98 "sed -i 's/ztos$ZTOS_NOYAU-/ztos0.4-/' etc/os-release usr/lib/os-release etc/ztos-build"
lance "$T/s-suf" "$T/b98"; non "noyau sans le suffixe de VERSION" "pas le suffixe"
ETIQ=AUTRE systeme "$T/s-etiq" "$T/b98" 98
lance "$T/s-etiq" "$T/b98"; non "EROFS sans l'étiquette ZR_SYS" "étiquette ZR_SYS"
lance "$T/b98" "$T/b98"; non "pas un EROFS" "pas un EROFS"
lance "$T/s98"; [ "$RC" = 2 ] && ok "usage : code 2" || ko "usage : code $RC"

echo "--- les vrais fichiers de l'installation du 2026-12-12"
SR=${SYS_REEL:-$HOME/src/b1-image-formeb/ztos-beyond1lte-system.img}
B97=${BOOT97_REEL:-$HOME/src/ztos-05-main/releves/phase2d/b1lte-sysdata.img}
B94=${BOOT94_REEL:-$D/../ztos-device-samsung-beyond1lte/releves/phase2d/b1lte-sysdata.img}
# (2026-12-13) le chemin par défaut de SR est celui de chaque construction :
# la partie 2 ne vaut que si l'image qui s'y trouve est encore la 0.5.1
if [ -f "$SR" ] && [ -f "$B97" ] && [ -f "$B94" ] &&
	dump.erofs --cat --path=/etc/os-release "$SR" 2>/dev/null | grep -qx 'VERSION_ID="0.5.1-alpha"'; then
	printf 'ZTOS_VERSION=0.5.1\nZTOS_STAGE=alpha\n' > "$T/V051"
	OUT=$(ZTOS_VERSION_FILE=$T/V051 bash "$C" "$SR" "$B97" 2>&1); RC=$?
	non "écart E1 reproduit : image du système (#94) avec le BOOT #97 installé" "(#97) : image à refaire"
	OUT=$(ZTOS_VERSION_FILE=$T/V051 bash "$C" "$SR" "$B94" 2>&1); RC=$?
	oui "la même image avec le BOOT #94 pour lequel elle a été faite"
	lance "$SR" "$B94"; non "la même image sous VERSION $ZTOS_PRETTY : à refaire" "le dépôt (VERSION) dit"
else
	echo "NOTE : vrais fichiers absents (ou image remplacée par une construction plus récente), partie 2 non faite"
fi

echo
[ "$KO" = 0 ] && echo "CONTROLE_INSTALLATION_TEST_OK" || { echo "$KO KO"; exit 1; }
