#!/bin/bash
# prepare.sh : le dossier servi UNIQUE de la séance automatique (WSL, sans
# root ; docs/seances/seance-auto.md). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-07, branche seance-auto-051.
#
#   bash scripts/seance-auto/prepare.sh l OUT/b1lte-root-05.modules
#       avant la séance : seance.tar, et LA ligne de copie du téléphone
#   bash scripts/seance-auto/prepare.sh e OUT [ARCHIVE_ODIN]
#       après la construction du BOOT d'essai unique dans OUT : essai.tar,
#       signé ; zseance, qui attend, le prend tout seul
#
# Les numéros de noyau viennent de kernel.build et kernel.release, écrits par
# build-boot-b1lte.sh à côté des modules : jamais tapés. Les scripts des
# séances sont ceux de ce dépôt, tels quels. Une partie qui manque est dite, et
# zseance saute son étape.
#
# Variables : DEST (~/essai-http/seance-auto), CLE (~/.local/share/zseance),
# MODEM (~/essai-http/modem), M6 (~/essai-http/m6 : le module de la séance 5,
# build-micro-m6-b1lte.sh), CORRECTIF_HUB, NOM_E, SEANCE (1 à 7 ; séance 4,
# ztOS 0.5.1 : SEANCE=4, ajout du 2026-12-10, branche micro-052), RECU (où
# recoit.py range les comptes rendus ; ~/releves/seance-recue).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DEST=${DEST:-$HOME/essai-http/seance-auto}
RECU=${RECU:-$HOME/releves/seance-recue}
CLE=${CLE:-$HOME/.local/share/zseance}
MODEM=${MODEM:-$HOME/essai-http/modem}
M6=${M6:-$HOME/essai-http/m6}
CORRECTIF_HUB=${CORRECTIF_HUB:-$HOME/src/capteurs-05/firmware/brcm/bcm4775-shub.patch}
NOM_E=${NOM_E:-b1lte-root-051-essai}
BT_MODS="bluetooth.ko btbcm.ko ecc.ko ecdh_generic.ko hci_uart.ko kpp.ko"
HUB_MODS="industrialio.ko kfifo_buf.ko industrialio-triggered-buffer.ko bcm4775-shub.ko s2mpb02-flash-b1lte.ko"
die() { echo "prepare : $*" >&2; exit 1; }
note() { echo "NOTE $*"; }

bloc() { sed -n "/^<!-- $1:debut -->\$/,/^<!-- $1:fin -->\$/p" "$2" | grep -v '^<!--\|^```'; }
noyau() {	# noyau DOSSIER.modules : NOYAU et KREL
	(cd "$1" 2>/dev/null && sha256sum -c --quiet SHA256SUMS) || die "$1 absent ou SHA256SUMS faux"
	[[ $(cat "$1/kernel.build") =~ ^[0-9]+$ ]] || die "$1/kernel.build illisible"
	NOYAU="#$(cat "$1/kernel.build")" KREL=$(cat "$1/kernel.release")
}
# au_noyau DOSSIER FICHIERS... : tous là, et construits pour KREL
au_noyau() {
	local d=$1 f; shift
	for f; do [ -f "$d/$f" ] && [ "$(modinfo -F vermagic "$d/$f" 2>/dev/null | cut -d' ' -f1)" = "$KREL" ] || return 1; done
}
sommes() { (cd "$1" && find . -type f ! -path ./SHA256SUMS -printf '%P\0' | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS); }
archive() { tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -cf "$2" -C "$1" .; }
syntaxe() { local f; while read -r f; do bash -n "$f" || die "$f : syntaxe"; done < <(find "$1" -name '*.sh' -o -name zseance); }
capteurs() {	# capteurs DOSSIER : scripts des capteurs (comme w-capteurs.sh)
	mkdir -p "$1"
	cat "$SRC/scripts/seance/capteurs.sh" > "$1/capteurs.sh"
	bloc h2a-lecture "$SRC/docs/procedures/procedure-capteurs.md" > "$1/lectures-h2a.sh"
	bloc k1-lecture "$SRC/docs/procedures/procedure-camera.md" > "$1/lectures-k1.sh"
	grep -q '^h2a_lire()' "$1/lectures-h2a.sh" && grep -q '^k1_lire()' "$1/lectures-k1.sh" || die "blocs de lecture introuvables"
}

T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
X=$T/x; mkdir -p "$X"

prepare_l() {
	local p="ecran capteurs camera-avant seance dvfs" f
	noyau "$1"
	mkdir -p "$X"/{ecran,camera-avant,seance-materiel}
	install -m644 "$SRC/scripts/seance-auto/zseance" "$X/zseance"
	install -m644 "$SRC/scripts/ecran.sh" "$X/ecran/"
	install -m644 "$SRC/scripts/seance/camera.sh" "$X/camera-avant/"
	capteurs "$X/capteurs"; sommes "$X/capteurs"
	for f in micro.sh micro-releve.sh bt.sh swconf.sh micro-capture.py son-releve.sh; do cat "$SRC/scripts/seance-materiel-05/$f" > "$X/seance-materiel/$f"; done
	# le zbt-b1lte corrigé (USI_OPTION), posé par bt.sh essai avec « oui », remis par bt.sh retour
	cat "$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte" > "$X/seance-materiel/zbt-b1lte"
	bash "$SRC/scripts/prepare-dvfs-b1lte.sh" "$X/dvfs-essai" >/dev/null
	# révision de la carte (modem-052, etude-modem.md 18.5) : sans module, ne
	# dépend pas du vermagic
	mkdir -p "$X/revision"; cat "$SRC/kernel/beyond1lte/modem/revision.sh" > "$X/revision/revision.sh"; p="$p revision"
	# séance 5 (M6, etude-micro.md section 9) : le module du son avec la
	# capture, construit pour CE noyau ; la source PipeWire, le bloc « args »
	# de 53-zrn-micros.conf tel quel (pw-cli create-node)
	if (cd "$M6" 2>/dev/null && sha256sum -c --quiet SHA256SUMS) && au_noyau "$M6" snd-zrn-abox-b1lte.ko &&
		modinfo -F parm "$M6/snd-zrn-abox-b1lte.ko" | grep -q '^mic_mode:'; then
		mkdir -p "$X/m6"
		cp "$M6/snd-zrn-abox-b1lte.ko" "$X/m6/"; echo "$KREL" > "$X/m6/kernel.release"
		cat "$SRC/scripts/seance-materiel-05/micro-m6.sh" > "$X/m6/micro-m6.sh"
		sed -n '/^    args = {$/,/^    }$/p' "$SRC/devices/samsung-beyond1lte/overlay-son/etc/pipewire/pipewire.conf.d/53-zrn-micros.conf" |
			sed '1d;$d; s/^ *//' > "$X/m6/micros.props"
		grep -qx 'api.alsa.path = "hw:ZrnAboxB1lte,1"' "$X/m6/micros.props" || die "53-zrn-micros.conf : bloc args illisible"
		sommes "$X/m6"; p="$p m6"
	else note "m6 : $M6 absent ou pas pour $KREL (build-micro-m6-b1lte.sh) : séance 5 sautée"; fi
	if (cd "$MODEM" 2>/dev/null && sha256sum -c --quiet SUMS) && au_noyau "$MODEM" zrn-modem-b1lte.ko zrn_drb.ko; then
		cp -r "$MODEM" "$X/modem-essai"; chmod 755 "$X"/modem-essai/{zprops,rild-lite}; p="$p modem"
	else note "modem : $MODEM absent ou pas pour $KREL (build-modem-b1lte.sh puis build-seance-modem-b1lte.sh) : étapes sautées"; fi
	mkdir -p "$CLE"; chmod 700 "$CLE"
	[ -s "$CLE/cle.pem" ] || (umask 077; openssl genpkey -algorithm ed25519 -out "$CLE/cle.pem")
	openssl pkey -in "$CLE/cle.pem" -pubout -out "$X/cle.pub"
	printf 'KREL=%s\nNOYAU_L=%s\nPARTIES_L=%s\n' "$KREL" "$NOYAU" "$p" > "$X/seance.conf"
	# SEANCE=N : la séance d'un téléphone sans état (réinstallé) ; zseance garde
	# son propre numéro s'il en a un
	if [ -n "${SEANCE:-}" ]; then
		[[ $SEANCE =~ ^[1-7]$ ]] || die "SEANCE : « $SEANCE »"
		echo "SEANCE=$SEANCE" >> "$X/seance.conf"
	fi
	# REPRISES="étape étape…" : marques d'état que zseance effacera en prenant
	# cette copie (mise à jour automatique), pour que ces étapes soient refaites
	if [ -n "${REPRISES:-}" ]; then
		for f in $REPRISES; do [[ $f =~ ^[a-z0-9-]{1,40}$ ]] || die "REPRISES : « $f »"; done
		printf '%s\n' $REPRISES > "$X/reprises"
	fi
	syntaxe "$X"; sommes "$X"
	mkdir -p "$DEST"
	# une copie neuve annule un ancien essai
	rm -f "${DEST:?}"/essai.{tar,sum,sum.sig}; rm -rf "${DEST:?}/capteurs" "${DEST:?}/hub-correctif"
	# seance.sum signé, posé en dernier et d'un coup : c'est lui que zseance
	# regarde pour se mettre à jour (comme essai.sum)
	rm -f "${DEST:?}"/seance.sum "${DEST:?}"/seance.sum.sig
	archive "$X" "$T/seance.tar"
	(cd "$T" && sha256sum seance.tar > seance.sum)
	openssl pkeyutl -sign -inkey "$CLE/cle.pem" -rawin -in "$T/seance.sum" -out "$T/seance.sum.sig"
	cp "$T/seance.tar" "$T/seance.sum.sig" "$DEST/"
	cp "$X/seance.conf" "$DEST/seance.conf"
	cp "$T/seance.sum" "$DEST/.seance.sum"; mv "$DEST/.seance.sum" "$DEST/seance.sum"
	f=$(sha256sum < "$DEST/seance.tar" | cut -d' ' -f1)
	cat "$X/seance.conf"
	cat <<EOF
Serveur (WSL) : python3 -I $SRC/scripts/seance-auto/recoit.py $DEST $RECU
Ligne du téléphone (remplacer IP_PC ; dans PuTTY, connecté en metro), puis, dans le
Terminal du téléphone : bash ~/z   (la même chose que bash ~/seance-auto/zseance demarrer)
I=IP_PC; [ "\$(id -u)" != 0 ] && cd ~ && curl -fsS --max-time 120 -o seance.tar http://\$I:8765/seance.tar && echo "$f  seance.tar" | sha256sum -c - && mkdir -p seance-auto && { flock -n seance-auto/verrou true || { echo "zseance tourne : ferme son Terminal"; false; }; } && tar -xf seance.tar -C seance-auto && (cd seance-auto && sha256sum -c --quiet SHA256SUMS) && echo "$f  seance.tar" > seance-auto/seance.sum && echo \$I > seance-auto/ip && printf '#!/bin/bash\nexec bash ~/seance-auto/zseance "\${@:-demarrer}"\n' > z && echo COPIE-OK
Ensuite, plus de ligne à coller : zseance prend seul les copies suivantes (signées), aux moments calmes.
EOF
}

# shellcheck disable=SC2086
prepare_e() {
	local em=$1/$NOM_E.essai wm=$1/$NOM_E.modules p='' m n
	[ -s "$DEST/seance.conf" ] && [ -s "$CLE/cle.pem" ] || die "faire d'abord « prepare.sh l »"
	noyau "$wm"
	grep -qw 'zboot\.essai=051' "$1/$NOM_E.cmdline" || die "$NOM_E.cmdline : pas zboot.essai=051, ce n'est pas le BOOT unique"
	[ "$KREL" = "$(sed -n 's/^KREL=//p' "$DEST/seance.conf")" ] || die "BOOT d'essai $KREL, séance prévue pour un autre noyau"
	[ "$NOYAU" != "$(sed -n 's/^NOYAU_L=//p' "$DEST/seance.conf")" ] || die "BOOT d'essai de même numéro que le BOOT normal ($NOYAU)"
	if [ -d "$em" ]; then (cd "$em" && sha256sum -c --quiet SHA256SUMS) || die "$em : SHA256SUMS faux"; fi

	if au_noyau "$em" $HUB_MODS && [ -f "$CORRECTIF_HUB" ]; then
		capteurs "$X/capteurs"
		for m in $HUB_MODS; do cp "$em/$m" "$X/capteurs/"; done
		sommes "$X/capteurs"
		n=$(sed -n 's/^SUMS_HUB=\([0-9a-f]\{64\}\).*/\1/p' "$X/capteurs/capteurs.sh")
		[ "$(sha256sum < "$CORRECTIF_HUB" | cut -d' ' -f1)" = "$n" ] || die "correctif du hub : autre empreinte que celle de capteurs.sh"
		p="$p capteurs-essai"
	else note "capteurs : modules du hub et du flash, ou correctif, absents : étapes sautées"; fi
	if au_noyau "$wm" $BT_MODS; then
		mkdir "$X/bt"; for m in $BT_MODS; do cp "$wm/$m" "$X/bt/"; done; sommes "$X/bt"; p="$p bt"
	else note "Bluetooth : modules absents (BT=1 ?) : étapes sautées"; fi
	if au_noyau "$wm" cam-avant-b1lte.ko && au_noyau "$em" s2mpb02-flash-b1lte.ko; then
		mkdir "$X/camera"; cp "$wm/cam-avant-b1lte.ko" "$em/s2mpb02-flash-b1lte.ko" "$SRC/scripts/seance/camera.sh" "$X/camera/"
		sommes "$X/camera"; p="$p camera-essai"
	else note "caméra : modules absents (CAM=1 ?) : étape sautée"; fi
	if au_noyau "$em" zrtc-b1lte.ko; then
		mkdir "$X/rtc-essai"; cp "$em/zrtc-b1lte.ko" "$SRC/kernel/beyond1lte/rtc/rtc.sh" "$X/rtc-essai/"; echo "$KREL" > "$X/rtc-essai/kernel.release"
		(cd "$X/rtc-essai" && sha256sum rtc.sh zrtc-b1lte.ko kernel.release > SUMS); p="$p rtc"
	else note "RTC : zrtc-b1lte.ko absent (RTC=1 ?) : étapes sautées"; fi
	if au_noyau "$em" zrepos-b1lte.ko; then
		mkdir "$X/repos-essai"; cp "$em/zrepos-b1lte.ko" "$X/repos-essai/"; echo "$KREL" > "$X/repos-essai/kernel.release"
		cp "$wm/boot.sha256" "$X/repos-essai/boot.sha256"
		# repos.sh veut exactement ces trois noms dans SHA256SUMS
		(cd "$X/repos-essai" && sha256sum boot.sha256 kernel.release zrepos-b1lte.ko > SHA256SUMS)
		cp "$SRC/scripts/seance-repos/repos.sh" "$X/repos-essai/"
		p="$p repos"
	else note "repos : zrepos-b1lte.ko absent (REPOS=1 ?) : étape sautée"; fi
	cp "$SRC/scripts/telephone/seance.sh" "$X/"
	bash "$SRC/scripts/prepare-afc-b1lte.sh" "$X/afc-essai" >/dev/null; p="$p afc"
	printf 'NOYAU_E=%s\nPARTIES_E=%s\nARCHIVE_E=%s\n' "$NOYAU" "${p# }" "${2:-$NOM_E}" > "$X/essai.conf"
	syntaxe "$X"; sommes "$X"
	rm -f "${DEST:?}"/essai.{tar,sum,sum.sig}
	# capteurs.sh télécharge lui-même ses modules par ces deux chemins
	rm -rf "${DEST:?}/capteurs" "${DEST:?}/hub-correctif"
	if [ -d "$X/capteurs" ]; then
		cp -r "$X/capteurs" "$DEST/capteurs"; mkdir "$DEST/hub-correctif"; cp "$CORRECTIF_HUB" "$DEST/hub-correctif/bcm4775-shub.patch"
	fi
	archive "$X" "$T/essai.tar"
	(cd "$T" && sha256sum essai.tar > essai.sum)
	openssl pkeyutl -sign -inkey "$CLE/cle.pem" -rawin -in "$T/essai.sum" -out "$T/essai.sum.sig"
	# essai.sum en dernier, d'un coup : zseance, qui attend, le demande en premier
	cp "$T/essai.tar" "$T/essai.sum.sig" "$DEST/"
	cp "$T/essai.sum" "$DEST/.essai.sum"; mv "$DEST/.essai.sum" "$DEST/essai.sum"
	cat "$X/essai.conf"
}

case ${1:-}:$# in
l:2) prepare_l "$2" ;;
e:2 | e:3) prepare_e "$2" "${3:-}" ;;
*) echo "usage : prepare.sh l OUT/NOM.modules | e OUT [ARCHIVE_ODIN]" >&2; exit 2 ;;
esac
