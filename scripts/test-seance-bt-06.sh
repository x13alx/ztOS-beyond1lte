#!/bin/bash
# test-seance-bt-06 : essai à vide (< 5 s) du relevé de la séance Bluetooth,
# scripts/telephone/seance-bt-06.sh (shell 16, lot 7, 2026-12-14). Fausses
# commandes dans le PATH, qui impriment des adresses et des numéros : tout
# doit sortir masqué, la borne en dernier, et le script ne contient aucune
# commande d'écriture.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$SRC/scripts/telephone/seance-bt-06.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@" >/dev/null 2>&1; then OK "$n"; else KO "$n"; fi; }

B=$T/bin; mkdir -p "$B" "$T/home/seance-bt"
faux() { printf '#!/bin/sh\n%s\n' "$2" > "$B/$1"; chmod +x "$B/$1"; }
faux bluetoothctl 'echo "Controller 02:00:00:12:34:56 (public)"; echo "	Powered: yes"; echo "	UUID: Audio Source (0000110a-0000-1000-8000-00805f9b34fb)"'
faux journalctl 'echo "bluetoothd: Device 02:00:00:ab:cd:ef connected"; echo "serial 123456789012345"'
faux sudo 'if [ "$1" = -n ] && [ "$2" = true ]; then exit 0; fi; shift; exec "$@"'
faux dmesg 'echo "[ 3.1] Bluetooth: hci0: BCM: addr 02:00:00:00:00:01"'
faux lsmod 'echo "bluetooth 1 0"; echo "hci_uart 1 0"'
faux systemctl 'echo active'
faux wpctl 'echo "Audio"; echo " ├─ Devices:"; echo "Video"'
faux timeout 'shift; exec "$@"'
cat > "$T/home/seance-bt/bt-voir" <<'EOF'
#!/bin/sh
echo "etat : service=1 adaptateur=1 allume=1"
echo "ajout   XX:XX:XX:XX:XX:XX publique nom=oui"
EOF
cat > "$T/home/seance-bt/bt-sco-lire" <<'EOF'
#!/bin/sh
echo "sco routage=0 (PCM) debit=4 trame=0 synchro=0 horloge=0"
EOF
chmod +x "$T/home/seance-bt/"*
HOME=$T/home PATH=$B:$PATH bash "$S" > "$T/out" 2>&1

vrai "1 la borne FIN_SEANCE_BT_06 en dernière ligne" bash -c '[ "$(tail -n 1 "$1")" = FIN_SEANCE_BT_06 ]' _ "$T/out"
vrai "2 la borne n'est pas écrite en clair dans le script" bash -c '! grep -q "FIN_SEANCE_BT_06" "$1"' _ "$S"
vrai "3 aucune adresse en clair dans la sortie" bash -c '! grep -qiE "([0-9a-f]{2}:){5}[0-9a-f]{2}" "$1"' _ "$T/out"
vrai "4 adresses masquées (<MAC>)" grep -q "Controller <MAC>" "$T/out"
vrai "5 numéros longs masqués" bash -c 'grep -q "serial <N>" "$1" && ! grep -q 123456789 "$1"' _ "$T/out"
vrai "6 bt-voir lancé" grep -q "etat : service=1 adaptateur=1 allume=1" "$T/out"
vrai "7 bt-sco-lire lancé" grep -q "sco routage=0 (PCM)" "$T/out"
vrai "8 neuf sections R1 à R9" bash -c '[ "$(grep -c "^===== R[1-9] " "$1")" = 9 ]' _ "$T/out"
# sans les outils ni sudo : dit « non lu », continue
faux sudo 'exit 1'
rm -f "$T/home/seance-bt/"*
HOME=$T/home PATH=$B:$PATH bash "$S" > "$T/out2" 2>&1
vrai "9 outils absents : non lu, la suite se fait" bash -c 'grep -q "bt-voir absent : non lu" "$1" && grep -q "bt-sco-lire absent : non lu" "$1" && [ "$(tail -n 1 "$1")" = FIN_SEANCE_BT_06 ]' _ "$T/out2"
vrai "10 sans sudo : dmesg non lu" bash -c 'grep -A1 "^===== R9" "$1" | grep -q "sans sudo"' _ "$T/out2"
# aucune commande d'écriture dans le script
code=$(grep -v "^\s*#" "$S" | sed "s|/dev/null||g")
vrai "11 aucune écriture : ni bluetoothctl power/pair/connect/remove, ni btmgmt, ni --faire, ni rm, ni redirection vers un fichier" \
	bash -c '! grep -qE "bluetoothctl +(power|pair|connect|remove|trust|discoverable|scan)|btmgmt|--faire|\brm\b|(^|[[:space:]])[0-9]?>>? *[/~$\"]" <<<"$1"' _ "$code"
vrai "12 bt-sco-lire est le seul outil qui parle à la puce, et il ne lit que" grep -q 'bt-sco-lire" hci0' "$S"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
