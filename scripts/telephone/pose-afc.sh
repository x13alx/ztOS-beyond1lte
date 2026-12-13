#!/bin/sh
# pose-afc.sh : la pose de la séance de la charge rapide, sur le BOOT d'essai
# unique (zboot.essai=051, docs/seances/boot-unique-051.md). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06 ; refait le
# 2026-12-07 (fichier de séance à la place de zboot.chg=afc).
#
#   sh ~/afc-essai/pose-afc.sh
#
# Un seul fichier remplacé : /usr/local/bin/zchg (gardé d'abord dans
# ~/afc-essai/orig pour defaire-afc.sh). Le zchg en cours continue avec son
# ancien code, en reel. Aucune écriture dans le matériel, aucune séance prise
# (c'est afc.sh, après le « oui »). Écrit ~/pose-afc.txt, terminé par FIN.
set -u
OUT=$HOME/pose-afc.txt
A=$HOME/afc-essai
C=/usr/local/bin/zchg
ECARTS=0
: > "$OUT"
# « ecarts : 0 » ne vaut que si la dernière ligne utile est atteinte (FINI=1)
# ou si un ARRET a été dit ; sinon (signal, sortie avant) : INTERROMPU (2026-12-11)
FINI=0 ARRETE=0 SIGNAL=
fin() {
	rc=$?
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL" >> "$OUT"; echo "== resultat : INTERROMPU" >> "$OUT"
	elif [ "$FINI" != 1 ] && [ "$ARRETE" != 1 ]; then echo "interrompu : sortie avant la fin (code $rc)" >> "$OUT"; echo "== resultat : INTERROMPU" >> "$OUT"; fi
	echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"
}
trap fin EXIT
trap 'SIGNAL=INT; exit 130' INT
trap 'SIGNAL=TERM; exit 143' TERM
trap 'SIGNAL=HUP; exit 129' HUP
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
arret() { w "ARRET : $* (rien n'a été écrit)"; ARRETE=1; exit 1; }
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
e=$(sed -n 's/^\([0-9a-f]\{64\}\)  zchg$/\1/p' "$A/SHA256SUMS")

w "pose-afc.sh $(date '+%F %T')"
sudo -v || arret "sudo refusé"
chk "BOOT d'essai unique" "$(grep -o 'zboot\.essai=[0-9]*' /proc/cmdline)" 'zboot.essai=051'
chk "zboot.chg" "$(grep -o 'zboot\.chg=[a-z]*' /proc/cmdline)" 'zboot.chg=reel'
chk "servi zchg" "$(s "$A/zchg")" "${e:-absent}"
[ -x /usr/local/sbin/zseance-b1lte ] && ok "zseance-b1lte en place" || ko "zseance-b1lte absent (docs/seances/boot-unique-051.md, P0)"
[ -f "$C" ] && [ ! -L "$C" ] && ok "en place $C : $(s "$C")" || ko "en place $C : absent ou lien"
[ ! -d "$A/orig" ] || ko "$A/orig existe déjà (defaire-afc.sh d'abord)"
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s)"

mkdir -p "$A/orig" && cp -p "$C" "$A/orig/zchg" && (cd "$A/orig" && sha256sum zchg > SHA256SUMS) || arret "copie de $C"
sudo install -m 0755 -o root -g root "$A/zchg" "$C" || ko "install zchg"
w "ecrit : $C (ancien garde dans $A/orig)"
chk "pose $C" "$(s "$C")" "$e"
chk "droits" "$(stat -c '%a %U' "$C")" '755 root'
chk "zchg-b1lte (reel, inchange)" "$(systemctl is-active zchg-b1lte.service)" active
w "suite : EP-TA200 DEBRANCHE : sh ~/afc-essai/afc.sh"
FINI=1
