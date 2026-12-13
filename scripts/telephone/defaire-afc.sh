#!/bin/sh
# defaire-afc.sh : défait la séance de la charge rapide, sur n'importe quel
# BOOT. Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-06 ; refait le 2026-12-07 (fichier de séance).
#
#   sh ~/afc-essai/defaire-afc.sh
#
#   1. séance « afc » active : systemctl stop zchg-b1lte (zchg écrit 0x08,
#      retour à 5 V, si la ligne 9 V est en cours, puis la référence 0x23 /
#      0x52), puis la séance est rendue ;
#   2. l'ancien zchg remis depuis ~/afc-essai/orig (empreinte vérifiée avant).
# Ensuite : sudo reboot (zchg repart en reel au démarrage ; d'ici là, rien ne
# relance le chien de garde du chargeur : la charge s'arrête d'elle-même).
# Écrit ~/defaire-afc.txt, terminé par FIN.
set -u
OUT=$HOME/defaire-afc.txt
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
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

w "defaire-afc.sh $(date '+%F %T') sur $(uname -v | cut -d' ' -f1)"
sudo -v || { w "ARRET : sudo refusé"; ARRETE=1; exit 1; }
case "$(cat /run/ztos-seance/active 2>/dev/null)" in "afc "*)
	sudo systemctl stop zchg-b1lte.service || ko "stop zchg-b1lte : code $?"
	w "zchg-b1lte arrete (5 V si en 9 V, puis 0x23 / 0x52)"
	sudo dmesg | grep 'chg\[afc\]' | tail -n 6 >> "$OUT"
	sh /usr/local/sbin/zseance-b1lte rendre afc >> "$OUT" 2>&1 || ko "séance non rendue" ;;
esac
if (cd "$A/orig" 2>/dev/null && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1); then
	sudo install -m 0755 -o root -g root "$A/orig/zchg" "$C" || ko "remise de zchg"
	chk "$C" "$(s "$C")" "$(cut -d' ' -f1 "$A/orig/SHA256SUMS")"
else
	ko "$A/orig absent ou empreinte fausse : zchg laissé tel quel"
fi
chk "seance active" "$([ -e /run/ztos-seance/active ] && echo oui || echo non)" non
w "suite : sudo reboot"
FINI=1
