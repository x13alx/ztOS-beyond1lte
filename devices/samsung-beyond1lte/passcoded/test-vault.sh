#!/bin/bash
# test-vault : zrn-passcoded de bout en bout, sur un coffre d'essai dans /run :
# rien de ce qui appartient à la personne n'est touché (ni
# /var/lib/zrn-passcode, ni le shell, ni l'écran de verrouillage).
#
#   sudo /usr/local/lib/ztos/passcoded/test-vault.sh [DOSSIER_DES_PROGRAMMES]
#
# Repris de ztOS (Zerone Laboratories, https://github.com/Zerone-Laboratories/ztOS),
# commit 582c62c, ztmetro/passcoded/test-vault.sh (licence du dépôt ztOS,
# GPL-3.0). Adapté pour ztOS beyond1lte (Galaxy S10) par x13alx, avec Claude
# (Anthropic), 2026-12-04 (lot 3 de docs/etudes/etude-amont-integration.md) :
# - root exigé, et dit (sudo, comme scripts/test-verrou-loop.sh) ;
# - un code de 6 chiffres seulement : les essais du mot de passe (alnum)
#   deviennent un changement vers un autre code de 6 chiffres, et des refus
#   (4, 5 et 7 chiffres, lettres, type alnum), par l'outil et par le démon ;
# - les programmes par défaut sont ceux de l'image (/usr/local/sbin) ;
# - sortie en français (OK / KO, bilan), secrets jamais affichés.
# Le démon d'essai tourne dans une unité passagère (zrn-pc-test), avec le
# coût Argon2id réel : la durée de chaque vérification est affichée (environ
# 0,5 s attendu, à confirmer sur le S10). Durée totale : environ 1 min 30
# (dont l'attente de 30 s après 6 erreurs).
set -u
[ "$(id -u)" = 0 ] || { echo "test-vault : à lancer en root (sudo $0)" >&2; exit 2; }
B=${1:-/usr/local/sbin}
[ -x "$B/zrn-passcoded" ] && [ -x "$B/zrn-passcode" ] || { echo "test-vault : zrn-passcoded ou zrn-passcode absent de $B" >&2; exit 2; }
command -v python3 >/dev/null || { echo "test-vault : python3 manque" >&2; exit 2; }
T=/run/zrn-pc-test
UNIT=zrn-pc-test
export ZRN_PASSCODE_SOCKET=$T/sock
PC="$T/bin/zrn-passcode"
pass=0; failn=0
ok()   { echo "OK  $*"; pass=$((pass + 1)); }
bad()  { echo "KO  $*"; failn=$((failn + 1)); }
want() { # want DESCRIPTION MOTIF SORTIE
	if grep -q -- "$2" <<<"$3"; then ok "$1"; else bad "$1"; echo "$3" | grep -v '^recovery_key=' | sed 's/^/      /'; fi
}
ms()   { echo $(( ($(date +%s%N) - $1) / 1000000 )); }
start() {
	systemd-run --quiet --unit=$UNIT --property=Type=simple \
		"$T/bin/zrn-passcoded" --dir "$T/state" --socket "$T/sock" "$@"
	for _ in $(seq 50); do [ -S "$T/sock" ] && return; sleep 0.1; done
}
stopd() { systemctl stop $UNIT 2>/dev/null; systemctl reset-failed $UNIT 2>/dev/null; }
# une requête brute au démon (en root, sans l'outil) ; \n dans l'argument
dem() { python3 - "$T/sock" "$1" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET); s.connect(sys.argv[1])
s.send(sys.argv[2].encode().replace(b"\\n", b"\n")); print(s.recv(4096).decode())
PY
}

stopd; rm -rf --one-file-system "${T:?}"; mkdir -p "$T/bin"; chmod 711 "$T"	# l'utilisateur n'atteint que la prise
cp "$B/zrn-passcoded" "$B/zrn-passcode" "$T/bin/"; chmod 700 "$T/bin"
umask 077
# secrets tirés au hasard : un code, un faux code, un autre code (6 chiffres)
six() { python3 -c 'import secrets; print("".join(secrets.choice("0123456789") for _ in range(6)))'; }
six > "$T/pin"; six > "$T/wrong"; six > "$T/pin2"
while cmp -s "$T/pin" "$T/wrong"; do six > "$T/wrong"; done
while cmp -s "$T/pin" "$T/pin2" || cmp -s "$T/wrong" "$T/pin2"; do six > "$T/pin2"; done
cat "$T/pin" "$T/pin2" > "$T/change.in"
start

out=$($PC status); want "désactivé d'office (enabled=0)" 'enabled=0' "$out"; want "pas encore de coffre" 'vault=0' "$out"

# 6 chiffres exactement : l'outil refuse le reste avant le démon…
for bad_pin in 1234 12345 1234567 12345a abcdef; do
	out=$(printf '%s\n' "$bad_pin" | $PC set 2>&1); want "outil : set de « $bad_pin » refusé" 'exactement 6 chiffres' "$out"
done
out=$($PC set alnum < "$T/pin" 2>&1); want "outil : set alnum refusé" 'seulement un code à 6 chiffres' "$out"
# … et le démon lui-même, sans l'outil
out=$(dem 'set\nkind=pin\nnew=1234'); want "démon : 4 chiffres refusés" 'code=bad-passcode' "$out"
out=$(dem 'set\nkind=pin\nnew=1234567'); want "démon : 7 chiffres refusés" 'code=bad-passcode' "$out"
out=$(dem 'set\nkind=pin\nnew=12345a'); want "démon : une lettre refusée" 'code=bad-passcode' "$out"
out=$(dem 'set\nkind=alnum\nnew=abcdef'); want "démon : type alnum refusé" 'code=bad-request' "$out"
out=$($PC status); want "après les refus : toujours sans coffre" 'vault=0' "$out"

t=$(date +%s%N); out=$($PC set --recovery-out "$T/rk" < "$T/pin"); echo "      set : $(ms "$t") ms"
want "set (6 chiffres)" '^ok' "$out"
[ -s "$T/rk" ] && ok "clé de secours rendue une fois" || bad "clé de secours rendue"
out=$($PC status); want "après set : activé" 'enabled=1' "$out"; want "length=6" 'length=6' "$out"; want "kind=pin" 'kind=pin' "$out"
out=$($PC inspect < "$T/pin"); want "l'archive du coffre se déchiffre et se vérifie" 'entries=3' "$out"
want "méta dans le coffre" 'meta.kind=pin' "$out"; want "dossier biometrics" 'entry=biometrics/' "$out"

for i in 1 2 3; do t=$(date +%s%N); out=$($PC verify < "$T/pin"); echo "      vérification juste n° $i : $(ms "$t") ms"; done
want "vérification juste" '^ok' "$out"
t=$(date +%s%N); out=$($PC verify < "$T/wrong"); echo "      vérification fausse : $(ms "$t") ms"
want "faux code refusé" 'code=wrong' "$out"
for _ in 2 3 4 5; do $PC verify < "$T/wrong" >/dev/null; done
out=$($PC status); want "5 erreurs : pas encore d'attente" 'locked_until=0' "$out"
out=$($PC verify < "$T/wrong"); want "6e erreur : attente de 30 s" 'failures=6' "$out"
out=$($PC verify < "$T/pin"); want "bon code refusé pendant l'attente" 'code=locked' "$out"

stopd; start
out=$($PC status); want "attente gardée après redémarrage du démon (failures=6)" 'failures=6' "$out"
lu=$(grep locked_until <<<"$out" | cut -d= -f2)
[ "${lu:-0}" -gt "$(date +%s)" ] && ok "toujours en attente après redémarrage" || bad "toujours en attente après redémarrage"
out=$($PC verify < "$T/pin"); want "en attente après redémarrage" 'code=locked' "$out"
python3 -c "import time; time.sleep(max(0, ${lu:-0} - time.time()) + 1)"
out=$($PC verify < "$T/pin"); want "bon code après l'attente" '^ok' "$out"
out=$($PC status); want "compte remis à zéro par un bon code" 'failures=0' "$out"

out=$(printf '%s\n%s\n' "$(cat "$T/pin")" 1234567 | $PC change 2>&1); want "outil : change vers 7 chiffres refusé" 'exactement 6 chiffres' "$out"
out=$(dem "change\nold=$(cat "$T/pin")\nnew=12345"); want "démon : change vers 5 chiffres refusé" 'code=bad-passcode' "$out"
out=$($PC change < "$T/change.in"); want "change vers un autre code de 6 chiffres" '^ok' "$out"
out=$($PC verify < "$T/pin2"); want "le nouveau code passe" '^ok' "$out"
out=$($PC verify < "$T/pin"); want "l'ancien code est refusé" 'code=wrong' "$out"
out=$($PC inspect < "$T/pin2"); want "archive intacte après change" 'entries=3' "$out"
out=$($PC verify < "$T/rk"); want "la clé de secours n'est pas un code pour verify" 'code=wrong' "$out"
out=$($PC inspect < "$T/rk"); want "la clé de secours ouvre le coffre" 'entries=3' "$out"

echo WRONG-KEY-0000 > "$T/badrk"
out=$($PC save-recovery < "$T/badrk"); want "save-recovery refuse une fausse clé" 'code=wrong' "$out"
out=$($PC save-recovery < "$T/rk"); want "save-recovery" '^ok' "$out"
m=$(stat -c '%a %U' "$T/state/recovery.key"); [ "$m" = "400 root" ] && ok "recovery.key en 0400 root" || bad "recovery.key : $m"
cmp -s "$T/rk" "$T/state/recovery.key" && ok "la clé gardée est la bonne" || bad "la clé gardée est la bonne"

out=$($PC disable < "$T/pin2"); want "disable" '^ok' "$out"
out=$($PC status); want "désactivé" 'enabled=0' "$out"; want "coffre gardé" 'vault=1' "$out"
out=$($PC set < "$T/pin"); want "remettre sans l'ancien secret : refusé" 'code=vault-exists' "$out"
cat "$T/pin" "$T/rk" > "$T/reset.in"
out=$($PC set --unlock --recovery-out "$T/rk2" < "$T/reset.in"); want "remis, ouvert par la clé de secours" '^ok' "$out"
[ ! -e "$T/rk2" ] && ok "clé de secours gardée (pas de nouvelle)" || bad "une nouvelle clé de secours a été faite"
out=$($PC inspect < "$T/pin"); want "données gardées après disable puis set" 'entries=3' "$out"

# un appelant qui n'est ni root, ni le shell, ni Paramètres : refusé
u=$(id -nu 1000 2>/dev/null) || u=
if [ -n "$u" ]; then
	out=$(runuser -u "$u" -- python3 -c "
import socket; s = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET); s.connect('$T/sock'); s.send(b'status'); print(s.recv(4096).decode())")
	want "SO_PEERCRED : les autres programmes de l'utilisateur sont refusés" 'code=denied' "$out"
else
	bad "pas d'utilisateur d'UID 1000 pour l'essai SO_PEERCRED"
fi

for _ in $(seq 6); do $PC verify < "$T/wrong" >/dev/null; done
out=$($PC status); want "de nouveau en attente" 'failures=6' "$out"
out=$($PC recover); want "recover par la prise" '^ok' "$out"
out=$($PC status); want "recover : désactivé, sans attente" 'enabled=0' "$out"; want "recover : compte effacé" 'failures=0' "$out"
want "recover : coffre gardé" 'vault=1' "$out"

out=$($PC set --unlock --recovery-out "$T/rk3" < "$T/reset.in"); want "réactivé" '^ok' "$out"
stopd
out=$($PC recover --dir "$T/state"); want "recover démon arrêté (hors ligne)" 'ok (hors ligne)' "$out"
start
out=$($PC status); want "le recover hors ligne tient" 'enabled=0' "$out"
out=$($PC inspect < "$T/rk"); want "les données s'ouvrent encore avec la clé de secours" 'entries=3' "$out"

echo "--- en-tête du coffre (emplacements, aucun secret)"
cryptsetup luksDump "$T/state/vault.img" | grep -E '^  [0-9]: luks2|PBKDF|Memory|Threads|Time cost|Iterations|cipher:|offset:|sector:' | sed 's/^/      /'
echo "--- journal du démon d'essai"
journalctl -u $UNIT --no-pager -o cat | tail -n 20 | sed 's/^/      /'
stopd
rm -rf --one-file-system "${T:?}"
echo "== $pass OK, $failn KO ; coffre d'essai effacé"
[ "$failn" = 0 ]
