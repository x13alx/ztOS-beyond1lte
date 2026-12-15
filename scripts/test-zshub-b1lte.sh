#!/bin/bash
# test-zshub-b1lte : essai à vide (< 5 s) du chargeur du hub
# (devices/samsung-beyond1lte/overlay/usr/local/sbin/zshub-b1lte). Écrit pour
# ztOS beyond1lte, 2026-12-12 (0.6, ligne 9). Sans root, sans téléphone :
# fausse racine (ZSHUB_DIR, ZSHUB_RUN, ZSHUB_SYS, ZSHUB_ETAT), faux modprobe
# et fausse garde commune qui notent ce qu'on leur demande.
#
# A : témoins : sans témoin mode=sim ; hub.on mode=on (avec la garde) ;
#     hub.off l'emporte, rien de copié ni de chargé.
# B : le correctif : copié de /var/lib/ztos/firmware vers
#     /run/ztos/firmware, octet pour octet, mode 644 ; empreinte fausse :
#     copie effacée, rien de chargé ; source absente ou en lien : rien ;
#     chemin du noyau non posé (zvendor-firmware n'a pas tourné) : rien ;
#     copie déjà bonne : gardée ; copie fausse déjà là : refaite.
# C : module absent de ce noyau, ou déjà chargé : rien de plus ; garde levée.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
Z=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zshub-b1lte
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }

head -c 5000 /dev/urandom > "$T/patch"
SHA=$(sha256sum < "$T/patch" | cut -d' ' -f1)
cat > "$T/modprobe" <<EOF
#!/bin/sh
echo "\$*" >> "$T/mp.log"
[ "\$1" = -n ] && [ -e "$T/sans-module" ] && exit 1
exit 0
EOF
cat > "$T/garde" <<EOF
zgarde_marque() { echo marque >> "$T/garde.log"; }
zgarde_leve() { echo leve >> "$T/garde.log"; }
zgarde_echec() { echo "echec \$2" >> "$T/garde.log"; }
zgarde_reste() { echo essai; }
EOF
chmod +x "$T/modprobe"
neuf() {	# neuf : fausse racine neuve, correctif posé, chemin du noyau posé
	rm -rf "${T:?}/r"; mkdir -p "$T/r/lib/ztos/firmware/brcm" "$T/r/run" "$T/r/sys/module/firmware_class/parameters"
	cp "$T/patch" "$T/r/lib/ztos/firmware/brcm/bcm4775-shub.patch"
	echo "$T/r/run/ztos/firmware" > "$T/r/sys/module/firmware_class/parameters/path"
	: > "$T/mp.log"; : > "$T/garde.log"; rm -f "$T/sans-module"
}
lance() {
	ZSHUB_DIR=$T/r/lib/ztos ZSHUB_ETAT=$T/r/etat ZSHUB_RUN=$T/r/run ZSHUB_SYS=$T/r/sys ZSHUB_SHA=$SHA \
		ZSHUB_MODPROBE=$T/modprobe ZSHUB_GARDE_LIB=$T/garde bash "$Z" "$@" > "$T/out" 2>&1
}
DST=$T/r/run/ztos/firmware/brcm/bcm4775-shub.patch
mp() { paste -sd'|' "$T/mp.log"; }

# A
neuf; lance charger
egal "A1 sans témoin : sim" "-n zshub|industrialio|zshub mode=sim" "$(mp)"
egal "A1b … sans garde" "" "$(cat "$T/garde.log")"
neuf; : > "$T/r/lib/ztos/hub.on"; lance charger
egal "A2 hub.on : on" "-n zshub|industrialio|zshub mode=on" "$(mp)"
egal "A2b … garde posée puis levée" "marque|leve" "$(paste -sd'|' "$T/garde.log")"
neuf; : > "$T/r/lib/ztos/hub.on"; : > "$T/r/lib/ztos/hub.off"; lance charger
egal "A3 hub.off l'emporte : rien chargé" "" "$(mp)"
vrai "A3b … rien copié" test ! -e "$DST"

# B
neuf; lance charger
vrai "B1 copié octet pour octet" cmp -s "$DST" "$T/patch"
egal "B1b mode 644, pas de .new" "644 non" "$(stat -c %a "$DST") $( [ -e "$DST.new" ] && echo oui || echo non)"
neuf; echo x >> "$T/r/lib/ztos/firmware/brcm/bcm4775-shub.patch"; lance charger
egal "B2 empreinte fausse : rien chargé" "-n zshub" "$(mp)"
egal "B2b … copie effacée" "non non" "$( [ -e "$DST" ] && echo oui || echo non) $( [ -e "$DST.new" ] && echo oui || echo non)"
vrai "B2c … la raison est dite" grep -q 'empreinte de .* fausse' "$T/out"
neuf; rm "$T/r/lib/ztos/firmware/brcm/bcm4775-shub.patch"; lance charger
egal "B3 source absente : rien chargé" "-n zshub" "$(mp)"
neuf; mv "$T/r/lib/ztos/firmware/brcm/bcm4775-shub.patch" "$T/r/x"; ln -s "$T/r/x" "$T/r/lib/ztos/firmware/brcm/bcm4775-shub.patch"; lance charger
egal "B4 source en lien : rien chargé" "-n zshub" "$(mp)"
neuf; : > "$T/r/sys/module/firmware_class/parameters/path"; lance charger
egal "B5 chemin du noyau non posé : rien chargé" "-n zshub" "$(mp)"
vrai "B5b … rien copié" test ! -e "$DST"
neuf; mkdir -p "${DST%/*}"; cp "$T/patch" "$DST"; touch -d '2000-01-01' "$DST"; lance charger
egal "B6 copie déjà bonne : gardée (non recopiée)" "2000" "$(date -r "$DST" +%Y)"
neuf; mkdir -p "${DST%/*}"; echo faux > "$DST"; lance charger
vrai "B7 copie fausse déjà là : refaite" cmp -s "$DST" "$T/patch"
egal "B7b … et chargé" "-n zshub|industrialio|zshub mode=sim" "$(mp)"

# C
neuf; : > "$T/sans-module"; : > "$T/r/lib/ztos/hub.on"; lance charger
egal "C1 module absent : rien de plus" "-n zshub" "$(mp)"
egal "C1b … garde levée" "marque|leve" "$(paste -sd'|' "$T/garde.log")"
neuf; mkdir -p "$T/r/sys/module/zshub"; lance charger
egal "C2 déjà chargé : rien de plus" "-n zshub" "$(mp)"
neuf; lance etat
egal "C3 etat : mode, garde, module, correctif" "mode=sim|garde=libre|module=absent|correctif=${SHA:0:16}" "$(paste -sd'|' "$T/out")"
echo "== $ok OK, $ko KO (test-zshub-b1lte)"
[ "$ko" = 0 ]
