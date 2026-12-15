#!/bin/bash
# test-s16-capteurs-couche : essai à vide (< 5 s) du fragment de la couche du
# hub de capteurs (devices/samsung-beyond1lte/couche.d/60-s16-capteurs.sh,
# shell 16, lot 3, 2026-12-14). Sans root, sans téléphone : fausse racine
# faite de la surcouche, puis pose_s16_capteurs avec de faux dans_R et want
# (ceux de build-b1lte-image.sh et layer.sh), puis controle_s16_capteurs
# contre des pièges. Repris des douze cas de controle_zshub de la branche
# 06-capteurs (test-controles-couche-b1lte.sh, 2026-12-12), où le contrôle
# était dans layer.sh.
#
# A : le fragment passe fragments_couche_verifier (que des fonctions, noms).
# B : pose puis contrôle : accepté ; la liste noire est dans son propre
#     fichier, zb1lte-premier-demarrage.conf n'est pas touché.
# C : pièges : chaque écart refusé.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
O=$SRC/devices/samsung-beyond1lte
F=$O/couche.d/60-s16-capteurs.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 n=$2; shift 2
	if "$@" >/dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then OK "$n"; else KO "$n : attendu $a"; fi
}
die() { echo "die : $*" >&2; return 1; }

# A
# shellcheck disable=SC1091
. "$SRC/scripts/fragments-b1lte.sh"
attendu oui "A1 fragment accepté par fragments_couche_verifier" fragments_couche_verifier "$F"
attendu oui "A2 nom du lot : s16_capteurs" test "$(fragments_couche_nom "$F")" = s16_capteurs
# lu dans un sous-shell : rien ne doit se passer à la lecture
attendu oui "A3 lecture sans effet (aucune sortie, aucun fichier)" \
	bash -c 'cd "$2" && out=$(. "$1" 2>&1) && [ -z "$out" ] && [ -z "$(ls -A)" ]' _ "$F" "$T"
# shellcheck disable=SC1090
. "$F"

# B : fausse racine
zs() {	# zs RACINE [COMMANDE] : surcouche, pose du fragment, puis COMMANDE dans RACINE
	rm -rf "${1:?}"; mkdir -p "$1"; cp -r "$O/overlay/." "$1/"
	(
		R=$1 S=$1/etc/systemd/system
		dans_R() { local p; for p; do case $(realpath -m -- "$p") in "$R"/*) ;; *) return 1 ;; esac; done; }
		want() { local t=$1 u; shift; mkdir -p "$S/$t.wants"; for u; do ln -sfT "/etc/systemd/system/$u.service" "$S/$t.wants/$u.service"; done; }
		set -e
		pose_s16_capteurs
	) || return 1
	[ -z "${2:-}" ] || (cd "$1" && eval "$2")
	controle_s16_capteurs "$1"
}
attendu oui "B1 surcouche et pose acceptées" zs "$T/r"
attendu oui "B2 zshub-b1lte exécutable après la pose" test -x "$T/r/usr/local/sbin/zshub-b1lte"
attendu oui "B3 lien dans multi-user.target" test "$(readlink "$T/r/etc/systemd/system/multi-user.target.wants/zshub-b1lte.service")" = /etc/systemd/system/zshub-b1lte.service
attendu non "B4 zb1lte-premier-demarrage.conf ne nomme pas zshub (fichier partagé, non touché)" \
	grep -q zshub "$O/overlay/etc/modprobe.d/zb1lte-premier-demarrage.conf"
formeb() { local r; chmod -R a-w "$1"; controle_s16_capteurs "$1"; r=$?; chmod -R u+w "$1"; return $r; }
attendu oui "B5 forme B : lecture seule acceptée" formeb "$T/r"

# C : pièges
attendu non "C1 sans lien" zs "$T/r" 'rm etc/systemd/system/multi-user.target.wants/zshub-b1lte.service'
attendu non "C2 hub.on dans l'image" zs "$T/r" 'mkdir -p var/lib/ztos; : > var/lib/ztos/hub.on'
attendu non "C3 hub.off dans l'image" zs "$T/r" 'mkdir -p var/lib/ztos; : > var/lib/ztos/hub.off'
attendu non "C4 hub.on dans /etc/ztos" zs "$T/r" 'mkdir -p etc/ztos; : > etc/ztos/hub.on'
attendu non "C5 correctif dans l'image" zs "$T/r" 'mkdir -p usr/lib/firmware/brcm; : > usr/lib/firmware/brcm/bcm4775-shub.patch'
attendu non "C6 liste noire sans zshub" zs "$T/r" "sed -i '/^blacklist zshub\$/d' etc/modprobe.d/zshub-b1lte.conf"
attendu non "C7 liste noire absente" zs "$T/r" 'rm etc/modprobe.d/zshub-b1lte.conf'
attendu non "C8 chargé par modules-load.d" zs "$T/r" 'mkdir -p etc/modules-load.d; echo zshub > etc/modules-load.d/hub.conf'
attendu non "C9 option zshub dans modprobe.d" zs "$T/r" 'echo "options zshub mode=on" > etc/modprobe.d/x.conf'
attendu non "C10 réel par défaut" zs "$T/r" "sed -i 's/else echo sim; fi/else echo on; fi/' usr/local/sbin/zshub-b1lte"
attendu non "C11 sans garde" zs "$T/r" "sed -i 's/zgarde_marque/true/' usr/local/sbin/zshub-b1lte"
attendu non "C12 devmem dans le script" zs "$T/r" "echo 'devmem 0x10821048' >> usr/local/sbin/zshub-b1lte"
attendu non "C13 script non exécutable" zs "$T/r" 'chmod 644 usr/local/sbin/zshub-b1lte'
attendu non "C14 empreinte changée" zs "$T/r" "sed -i 's/2fe5}/2fe6}/' usr/local/sbin/zshub-b1lte"
attendu non "C15 service sans zvendor-firmware" zs "$T/r" "sed -i 's/zvendor-firmware.service //' etc/systemd/system/zshub-b1lte.service"
attendu non "C16 rmmod dans le script" zs "$T/r" "echo 'rmmod zshub' >> usr/local/sbin/zshub-b1lte"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
