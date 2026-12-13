#!/bin/bash
# test-ssh-b1lte.sh : ssh-on et ssh-off de la surcouche (ztOS 0.5.2, décision
# de x13alx du 2026-12-11), à vide. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-11, branche micro-052.
#
#   bash scripts/test-ssh-b1lte.sh      (WSL, quelques secondes)
#
# Doublures dans le PATH : sudo (passe la commande), systemctl (état dans un
# fichier, chaque appel noté), ip (adresses d'un fichier), pgrep (sessions).
# Adresses de documentation seulement (RFC 5737).
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
B=$SRC/devices/samsung-beyond1lte
ON=$B/overlay/usr/local/bin/ssh-on OFF=$B/overlay/usr/local/bin/ssh-off
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-ssh.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
chk() { if eval "$2"; then NOK=$((NOK + 1)); echo "OK  $1"; else NKO=$((NKO + 1)); echo "KO  $1"; sed 's/^/      /' "$T/sortie"; fi; }
mkdir -p "$T/bin"
cat > "$T/bin/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >> "$ZT/appels"; exec "$@"
EOF
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$ZT/appels"
case $1 in
start) [ ! -e "$ZT/start-ko" ] || exit 1; [ -e "$ZT/reste-inactif" ] || echo active > "$ZT/etat" ;;
stop) [ ! -e "$ZT/stop-ko" ] || exit 1; [ -e "$ZT/reste-actif" ] || echo inactive > "$ZT/etat" ;;
is-active) s=$(cat "$ZT/etat" 2>/dev/null || echo inactive); echo "$s"; [ "$s" = active ] ;;
*) exit 1 ;;
esac
EOF
cat > "$T/bin/ip" <<'EOF'
#!/bin/sh
echo "ip $*" >> "$ZT/appels"; cat "$ZT/adresses" 2>/dev/null
EOF
cat > "$T/bin/pgrep" <<'EOF'
#!/bin/sh
n=$(cat "$ZT/sessions" 2>/dev/null || echo 0); echo "$n"; [ "$n" != 0 ]
EOF
chmod +x "$T/bin/"*
export ZT=$T PATH=$T/bin:$PATH
neuf() { rm -f "$T"/appels "$T"/etat "$T"/start-ko "$T"/stop-ko "$T"/reste-* "$T"/adresses "$T"/sessions; }
lance() { bash "$@" > "$T/sortie" 2>&1; echo $? > "$T/code"; }
code() { [ "$(cat "$T/code")" = "$1" ]; }

echo "== ssh-on, ssh-off"
neuf; printf '%s\n' '2: wlan0    inet 192.0.2.10/24 brd 192.0.2.255 scope global dynamic wlan0' '3: usb0    inet 198.51.100.2/30 scope global usb0' > "$T/adresses"
lance "$ON"
chk 'a  ssh-on : sudo systemctl start sshd.service, puis vérifié actif' "code 0 && grep -qx 'sudo systemctl start sshd.service' '$T/appels' && grep -qx 'systemctl is-active sshd.service' '$T/appels'"
chk 'a  ssh-on : les deux adresses, sans le préfixe, et la marche à suivre' "grep -qx '  wlan0 : 192.0.2.10' '$T/sortie' && grep -qx '  usb0 : 198.51.100.2' '$T/sortie' && grep -q 'metro@ADRESSE, port 22' '$T/sortie' && grep -q 'jusqu.au prochain redémarrage' '$T/sortie'"
chk 'a  ssh-on : adresses globales seulement (ip -4 -o addr show scope global)' "grep -qx 'ip -4 -o addr show scope global' '$T/appels'"
neuf; lance "$ON"
chk 'b  ssh-on sans réseau : sshd démarré, « aucune adresse » dit' "code 0 && grep -q 'Aucune adresse IPv4' '$T/sortie'"
neuf; touch "$T/start-ko"; lance "$ON"
chk 'c  ssh-on : démarrage refusé, code 1, pas d adresse affichée' "code 1 && grep -q 'sshd n.a pas démarré' '$T/sortie' && ! grep -q '^ip ' '$T/appels'"
neuf; touch "$T/reste-inactif"; lance "$ON"
chk 'd  ssh-on : start réussi mais sshd inactif : code 1' "code 1 && grep -q 'pas actif' '$T/sortie'"
neuf; lance "$ON" x
chk 'e  ssh-on x : refusé, rien lancé' "code 2 && [ ! -e '$T/appels' ]"
neuf; echo active > "$T/etat"; lance "$OFF"
chk 'f  ssh-off : sudo systemctl stop sshd.service, vérifié arrêté, aucune session' "code 0 && grep -qx 'sudo systemctl stop sshd.service' '$T/appels' && grep -q 'sshd arrêté' '$T/sortie' && ! grep -q 'session' '$T/sortie'"
neuf; echo active > "$T/etat"; echo 2 > "$T/sessions"; lance "$OFF"
chk 'g  ssh-off avec 2 sessions ouvertes : dites, laissées (KillMode=process)' "code 0 && grep -q '^2 session(s) ssh encore ouverte(s)' '$T/sortie'"
neuf; echo active > "$T/etat"; touch "$T/stop-ko"; lance "$OFF"
chk 'h  ssh-off : arrêt refusé, code 1' "code 1 && grep -q 'arrêt de sshd a échoué' '$T/sortie'"
neuf; echo active > "$T/etat"; touch "$T/reste-actif"; lance "$OFF"
chk 'i  ssh-off : stop réussi mais sshd tourne encore : code 1' "code 1 && grep -q 'tourne encore' '$T/sortie'"
neuf; lance "$OFF" x
chk 'j  ssh-off x : refusé, rien lancé' "code 2 && [ ! -e '$T/appels' ]"
: > "$T/sortie"
chk 'k  jamais activé : ni « enable » ni « disable » ni « mask », dans les deux' "! grep -v '^[[:space:]]*#' '$ON' '$OFF' | grep -qwE 'enable|disable|mask'"
chk 'k  layer.sh les pose en 755 ; build-b1lte-image.sh désactive sshd ; controle_acces refuse un sshd activé' "grep -qx 'chmod 755 \"\$R/usr/local/bin/ssh-on\" \"\$R/usr/local/bin/ssh-off\"' '$B/layer.sh' && grep -q '^ch systemctl disable NetworkManager-wait-online sshd' '$SRC/scripts/build-b1lte-image.sh' && grep -q 'ssh\*|sshd\*|telnet\*|dropbear\*) return 1' '$B/layer.sh'"
chk 'k  bash -n : les deux sans erreur de syntaxe' "bash -n '$ON' && bash -n '$OFF'"

echo "== $NOK OK, $NKO KO (test-ssh)"
[ "$NKO" = 0 ]
