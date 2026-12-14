#!/bin/bash
# test-modem-b1lte : nos correctifs du modem (devices/samsung-beyond1lte/
# patches/modem, sur modem/ril de omonullos-beyondx b05e159) essayés SANS
# root, sans téléphone et sans modem. Écrit pour ztOS beyond1lte,
# 2026-12-04 (marches M1 et M8 de docs/etudes/etude-modem.md, en partie).
#
#   scripts/test-modem-b1lte.sh
#
# 1. modem/ril de b05e159 (git archive : l'arbre n'est pas touché) dans un
#    dossier temporaire ; correctifs appliqués (patch -p1 --forward
#    --fuzz=0), puis ôtés : l'arbre doit redevenir celui de b05e159.
# 2. Contrôles du texte (ni 0666, ni journalctl, ni zacpm ; aucun nombre de
#    14 chiffres ou plus dans les correctifs).
# 3. rild-lite compilé par le gcc du PC (x86-64, pas de qemu, quelques
#    secondes) contre une fausse libsec-ril.so (scripts/test-modem-faux-ril.c,
#    valeurs FAUX-…), sans avertissement (-Wall -Wextra, comme b05e159) ;
#    zcell.py et zsms.py compilés par python3.
# 4. scripts/test-modem-b1lte.py : deux clients sur la prise, zsms réel ;
#    ce que le journal contient, ce que chaque client reçoit, ce que la RIL
#    reçoit en DIAL ; dialable et ctl_make de zcell.
# La version pour le téléphone (NDK, bionic) n'est pas construite ici (M1).
# Durée : moins de 10 s.
#
# Complété le 2026-12-04 (branche modem-m8, marche M8 : correctif du modem
# 0004, commande « imei » de zcell, et correctif ztMETRO 0026, l'IMEI dans
# Téléphone) : contrôles du texte de 0004 ; la fausse RIL sait refuser 98
# (erreur 6) ou se dire éteinte (erreur 1) ; les fonctions « imei » de zcell
# corrigé parlent au vrai rild-lite (98, repli 38 et 39, éteint, sans
# réponse, 60 s, liens posés, pas de session) ; la lecture de ztphone (0026,
# extraite de ztphone.c corrigé par 0001 à 0026 et compilée par le gcc du
# PC, scripts/test-modem-ztphone-imei.c) prend le fichier écrit par zcell et
# l'efface. Ni le journal, ni la sortie de zcell, ni l'autre client ne
# voient une valeur FAUX-. Toujours moins de 10 s.
#
# Variables : BX (arbre omonullos-beyondx, défaut ~/src/omonullos-beyondx),
# CC (défaut gcc), TMPDIR.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
CC=${CC:-gcc}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/modem
ZT_PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro

ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
die() { echo "test-modem-b1lte: $*" >&2; exit 1; }
check() {	# check DESCRIPTION COMMANDE… : OK si la commande réussit
	local d=$1; shift
	if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
absent() {	# absent DESCRIPTION MOTIF FICHIER… : OK si le motif n'y est pas
	local d=$1 m=$2; shift 2
	if grep -q -- "$m" "$@"; then fail "$d"; else pass "$d"; fi
}

[ $# = 0 ] || die "aucune option (usage : scripts/test-modem-b1lte.sh)"
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
command -v "$CC" >/dev/null || die "pas de compilateur $CC"
command -v python3 >/dev/null || die "pas de python3"
P=("$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch)
[ -e "${P[0]}" ] || die "aucun correctif dans $PATCHES"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-modem.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
git -C "$BX" archive $BX_COMMIT modem/ril | tar -x -C "$T"
mv "$T/modem/ril" "$T/ril"
cp -a "$T/ril" "$T/orig"
R=$T/ril

# --- 1. application, puis retrait ---
for p in "${P[@]}"; do
	if patch -d "$R" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p"; then
		pass "${p##*/} s'applique exactement"
	else
		fail "${p##*/} ne s'applique pas"; die "arrêt : un correctif est rejeté"
	fi
done
# shellcheck disable=SC2016 # $1 et $2 sont ceux de bash -c, voulu
check "réappliquer 0001 est refusé" \
	bash -c '! patch -d "$1" -p1 --forward --fuzz=0 --dry-run -s < "$2"' _ "$R" "${P[0]}"
cp -a "$R" "$T/rev"
for ((i = ${#P[@]} - 1; i >= 0; i--)); do
	patch -d "$T/rev" -p1 -R --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "${P[$i]}"
done
check "les correctifs ôtés, l'arbre est celui de b05e159" diff -r "$T/orig" "$T/rev"

# --- 2. contrôles du texte ---
absent "zcell : plus de 0o666" '0o666' "$R/zcell.py"
check "zcell : tube créé en 0600, puis 0620" bash -c \
	'grep -qF "os.mkfifo(path, 0o600)" "$1" && grep -qF "os.chmod(path, 0o620)" "$1" && grep -q "^ctl_make(CTL)" "$1"' _ "$R/zcell.py"
absent "zcell : plus de « call » avec * ou #" "\[0-9+\*#\]" "$R/zcell.py"
absent "zsms : plus de journalctl" 'journalctl' "$R/zsms.py"
absent "zsms : plus d'écriture de la RTC du PMIC (zacpm)" 'zacpm' "$R/zsms.py"
check "rild-lite : la sortie standard ne reçoit les décodages que par tell()" bash -c \
	'[ "$(grep -c "fwrite(" "$1")" = 1 ] && ! grep -qE "(^|[^a-z])(printf|puts|fputs)\(" "$1" &&
	 sed -n "/^static void tell(/,/^}/p" "$1" | grep -qF "fwrite(buf, 1, n, stdout);"' _ "$R/rild-lite.c"
check "rild-lite : 11, 38, 39, 98, 105, 125 au seul client qui demande" bash -c \
	'sed -n "/^static int secrecy(/,/^}/p" "$1" | grep -A7 -F "case 11:" | grep -qF "return ASKER;"' _ "$R/rild-lite.c"
absent "rild-lite : plus d'hexadécimal des réponses internes" 'hex(d, sizeof(d), resp' "$R/rild-lite.c"
absent "rild-lite : « unknown command » ne répète plus le mot reçu" 'unknown command %s' "$R/rild-lite.c"
# 0004 (marche M8) : « imei », la réponse à la session seulement
ZC=$R/zcell.py
check "0004 : « imei » sur le tube → imei_ask (98)" bash -c \
	'grep -A1 -F "$2" "$1" | grep -qF "$3" && sed -n "/^def imei_ask(/,/^def /p" "$1" | grep -qF "$4"' \
	_ "$ZC" "elif cmd == 'imei':" "imei_safe(imei_ask, s.sendall, time.time())" "send(b'raw0 98\n')"
check "0004 : repli sur 38 et 39 si 98 ne donne pas d'IMEI" \
	grep -qF "send(b'raw0 38\nraw0 39\n')" "$ZC"
check "0004 : les réponses 38, 39, 98 ne vont qu'à imei_answer, puis « continue »" bash -c \
	'grep -A2 -F "if req in (38, 39, 98):" "$1" | tr -d "\t" | paste -sd"|" |
	 grep -qxF "if req in (38, 39, 98):# ztOS (modem 0004): the IMEI, for ztphone only|imei_safe(imei_answer, s.sendall, req, ok, rest, time.time())|continue"' _ "$ZC"
check "0004 : imei_tick dans la boucle, imei_drop à l'arrêt" bash -c \
	'grep -qF "imei_safe(imei_tick, time.time())" "$1" && sed -n "/^def gone(/,/^$/p" "$1" | grep -qF "imei_drop()"' _ "$ZC"
check "0004 : fichier neuf 0600 sans lien suivi, puis renommé" bash -c \
	'grep -qF "os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600" "$1" &&
	 grep -qF "os.rename(tmp, os.path.join(d, IMEI_FILE))" "$1"' _ "$ZC"
check "0004 : l'état (publish) ne parle pas d'IMEI" bash -c \
	'! sed -n "/^def publish(/,/^def /p" "$1" | grep -qi imei' _ "$ZC"
absent "0004 : aucun chemin d'EFS (/efs, nv_data, by-name) dans zcell" '/efs\|nv_data\|by-name' "$ZC"
check "correctifs : aucun nombre de 14 chiffres ou plus (règle 3)" bash -c '! grep -qE "[0-9]{14,}" "$@"' _ "${P[@]}"
check "correctifs : aucun retour chariot" bash -c '! grep -q $'"'"'\r'"'"' "$@"' _ "${P[@]}"

# --- 3. compilations ---
W=(-Wall -Wextra)
if "$CC" -D_GNU_SOURCE -O2 "${W[@]}" -o "$T/rild-orig" "$T/orig/rild-lite.c" -lpthread -ldl 2> "$T/w-orig"; then
	pass "rild-lite de b05e159 compilé"
else
	fail "rild-lite de b05e159 ne compile pas"; cat "$T/w-orig"
fi
"$CC" -shared -fPIC -O2 "${W[@]}" -o "$T/faux-ril.so" "$SRC/scripts/test-modem-faux-ril.c" -lpthread 2> "$T/w-faux" ||
	{ cat "$T/w-faux"; die "fausse RIL : la compilation échoue"; }
check "fausse RIL : aucun avertissement" test ! -s "$T/w-faux"
"$CC" -D_GNU_SOURCE -DLIB="\"$T/faux-ril.so\"" -DSOCK="\"$T/zril\"" -O2 "${W[@]}" \
	-rdynamic -o "$T/rild-lite" "$R/rild-lite.c" -lpthread -ldl 2> "$T/w-new" ||
	{ cat "$T/w-new"; die "rild-lite corrigé : la compilation échoue"; }
check "rild-lite corrigé : pas plus d'avertissements que b05e159 ($(grep -c 'warning:' "$T/w-orig" || true))" \
	test "$(grep -c 'warning:' "$T/w-new" || true)" -le "$(grep -c 'warning:' "$T/w-orig" || true)"
check "zcell.py et zsms.py : syntaxe" python3 -c \
	'import sys; [compile(open(f).read(), f, "exec") for f in sys.argv[1:]]' "$R/zcell.py" "$R/zsms.py"
# 0026 : la lecture de ztphone, extraite de ztphone.c (correctifs ztMETRO 0001 à 0026)
# (2026-12-13 : 0121 remplace cette lecture par l'état de zmodemd, essayé par
# test-appel-imei.sh ; la chaîne de zcell, celle de la 0.5.1, reste essayée
# ici avec les correctifs 0001 à 0120)
git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$T"
for p in "$ZT_PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	[ "${p##*/}" \> 0121 ] && continue
	patch -d "$T/ztmetro" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
		die "ztMETRO : ${p##*/} ne s'applique pas"
done
ZPH=$T/ztmetro/phone/ztphone.c
sed -n '/^#define IMEI_WAIT_MS /,/^static void imei_code(void) {$/p' "$ZPH" | sed '$d' > "$T/ztphone-imei.inc"
check "0026 : imei_path, imei_forget, note_clear, imei_value, imei_take extraites de ztphone.c" bash -c \
	'for f in imei_path imei_forget note_clear imei_value imei_take; do grep -q "^static [a-z]* $f(" "$1" || exit 1; done' _ "$T/ztphone-imei.inc"
"$CC" -O2 "${W[@]}" -I"$T" -o "$T/ztphone-imei" "$SRC/scripts/test-modem-ztphone-imei.c" 2> "$T/w-zph" ||
	{ cat "$T/w-zph"; die "lecture de ztphone : la compilation échoue"; }
check "0026 : la lecture de ztphone compile sans avertissement" test ! -s "$T/w-zph"

# --- 4. essai de fonctionnement ---
mkdir "$T/work"
rc=0
FAUX_RIL_LOG=$T/faux-ril.log python3 "$SRC/scripts/test-modem-b1lte.py" \
	"$T/rild-lite" "$T/zril" "$T/journal.txt" "$T/faux-ril.log" "$R" "$T/work" "$T/ztphone-imei" > "$T/py.out" 2>&1 || rc=$?
grep -E '^(OK|KO) ' "$T/py.out" || true
n_ok=$(grep -c '^OK ' "$T/py.out" || true) n_ko=$(grep -c '^KO ' "$T/py.out" || true)
ok=$((ok + n_ok)) ko=$((ko + n_ko))
if [ "$rc" != 0 ] && [ "$n_ko" = 0 ]; then
	fail "test-modem-b1lte.py s'est arrêté (code $rc)"; tail -n 20 "$T/py.out"
fi

# V1 (correctif 0005) : la fausse RIL enregistre un service comme celle d'Evolution X
check "V1 : l'enregistrement du service arrive dans rild-lite, qui répond 0" grep -qx 'addService=0' "$T/faux-ril.log"
check "V1 : dit au journal, rien d'autre enregistré" grep -q '^# V1: AServiceManager_addService(faux/slot1) answered OK, nothing registered' "$T/journal.txt"
check "V1 : sans le correctif, l'appel n'arrive nulle part (témoin : rild-lite de b05e159)" bash -c '! nm -D "$1" 2>/dev/null | grep -q AServiceManager_addService' _ "$T/rild-orig"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
