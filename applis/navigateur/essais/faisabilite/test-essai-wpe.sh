#!/bin/bash
# test-essai-wpe.sh : essais à vide de l'essai de faisabilité de WPE WebKit
# (ztOS 0.6, shell 26). Dans WSL, sans root, sans qemu, sans le téléphone,
# moins d'une minute.
#
#   test-essai-wpe.sh
#
# essai-wpe.sh tourne en entier dans un espace de noms d'utilisateur et de
# montage (root fictif), contre un FAUX lot : un faux MiniBrowser (script) qui
# charge la page du serveur local et rend des rapports comme la vraie page.
# Sont éprouvés : la pose (tmpfs, empreinte), la superposition de /usr dans un
# espace privé et son invisibilité au-dehors, les verdicts, le diagnostic sans
# isolation, le retrait complet. Le vrai moteur n'est pas éprouvé ici : c'est
# l'essai de liaison de prepare-lot-wpe.sh, puis le téléphone.
set -u
ICI="$(cd "$(dirname "$0")" && pwd)"
if [ "${1:-}" != dedans ]; then
	exec unshare --user --map-root-user --mount --propagation private "$0" dedans
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/test-essai-wpe.XXXXXX")"
OK=0; KO=0
ok() { OK=$((OK + 1)); echo "ok   $*"; }
ko() { KO=$((KO + 1)); echo "KO   $*"; }
vrai() { local quoi="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$quoi"; else ko "$quoi"; fi; }
contient() { if grep -qE -- "$3" "$2"; then ok "$1"; else ko "$1 (attendu : $3)"; fi; }
fin() {
	"$ICI/essai-wpe.sh" defaire tout >/dev/null 2>&1
	rm -rf "${T:?}"
}
trap fin EXIT

export ZT_ESSAI_D="$T/d" ZT_ESSAI_RES="$T/res" ZT_ESSAI_RUNTIME="$T/rt" ZT_UTILISATEUR=root
export ZT_ESSAI_USR="$T/usr"
mkdir -p "$T/usr/lib" "$T/usr/bin"
export ZT_ESSAI_PORT=$((20000 + $$ % 20000)) ZT_ESSAI_ATTENTE=3
E="$ICI/essai-wpe.sh"

# --- le faux lot ---
L="$T/lot"
mkdir -p "$L/racine/usr/lib/wpe-webkit-2.0/injected-bundle" "$L/racine/usr/lib/gio/modules" "$L/page" "$T/rt"
cp "$ICI/page/essai.html" "$ICI/page/serveur.py" "$ICI/../wpe/serveur-essai.py" "$L/page/"
printf 'faux lot\npaquets : faux-1\n' >"$L/VERSION"
# faux ztnavigateur de la séance : charge la page lourde du serveur, puis attend
mkdir -p "$L/racine/usr/lib/ztos-essai"
cat >"$L/racine/usr/lib/ztos-essai/ztnavigateur" <<'FAUX'
#!/bin/bash
echo "faux navigateur : $* (données : ${XDG_DATA_HOME:-?})"
python3 -c 'import sys, urllib.request; assert b"Lourde" in urllib.request.urlopen(sys.argv[1]).read()' "$1" && echo "page lourde lue"
exec sleep 600
FAUX
chmod +x "$L/racine/usr/lib/ztos-essai/ztnavigateur"
cat >"$L/racine/usr/lib/wpe-webkit-2.0/MiniBrowser" <<'FAUX'
#!/bin/bash
# faux MiniBrowser des essais à vide
[ "${1:-}" = --version ] && { echo "WPE WebKit 0.0-faux"; exit 0; }
for a in "$@"; do adresse="$a"; done
echo "faux moteur : $* (isolation coupée : ${WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS:-non})"
muet="$ZT_ESSAI_WPE/faux-muet"
if [ ! -e "$muet" ] || [ -n "${WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS:-}" ]; then
python3 - "$adresse" <<'P'
import json, sys, urllib.request
adresse = sys.argv[1]
page = urllib.request.urlopen(adresse).read()
assert b"essai de WPE WebKit" in page
base = adresse.split("/essai.html")[0]
r = {"n": 1, "agent": "faux", "gl": "oui", "gl_pilote": "faux / faux", "video": {"h264": "non"},
     "stockage": "bon", "tls": "non demandé", "fenetre": [360, 760], "dpr": 4, "images_par_s": 60,
     "pire_ecart_ms": 17, "touchers": 2, "mouvements": 9, "doigts_max": 1, "clics": 1,
     "defilement_max": 800, "hauteur_page": 6000, "touches": 0}
for n in (1, 2):
    r["n"] = n
    urllib.request.urlopen(urllib.request.Request(base + "/rapport", data=json.dumps(r).encode(), method="POST")).read()
P
fi
exec sleep 600
FAUX
chmod +x "$L/racine/usr/lib/wpe-webkit-2.0/MiniBrowser"
# faux éditeur de liens : dit « not found » pour le fichier nommé dans faux-manque
cat >"$L/racine/usr/lib/ld-linux-aarch64.so.1" <<'FAUX'
#!/bin/bash
m="$(dirname "$0")/faux-manque"
if [ -e "$m" ] && [ "$2" = "$(cat "$m")" ]; then
	echo "	libabsente.so.1 => not found"
else
	echo "	libc.so.6 => /usr/lib/libc.so.6 (0x0000)"
fi
FAUX
chmod +x "$L/racine/usr/lib/ld-linux-aarch64.so.1"
tar -C "$L" -cf - . | zstd -q -o "$T/lot.tar.zst"
( cd "$T" && sha256sum lot.tar.zst >lot.tar.zst.sha256 )
# une fausse prise Wayland
python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$T/rt/wayland-0"

# --- 1. serveur seul ---
mkdir -p "$T/srv"
python3 "$ICI/page/serveur.py" "$ZT_ESSAI_PORT" "$T/srv" & SRV=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/srv/serveur.pret" ] && break; sleep 0.3; done
U="http://127.0.0.1:$ZT_ESSAI_PORT"
vrai "serveur : la page est servie" sh -c "curl -fsS '$U/essai.html?mode=x' | grep -q 'essai de WPE WebKit'"
vrai "serveur : un rapport JSON est reçu" sh -c "curl -fsS -X POST -d '{\"n\":1}' '$U/rapport' | grep -q recu"
vrai "serveur : un rapport illisible est refusé" sh -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' -X POST -d 'pas du json' '$U/rapport')\" = 400 ]"
vrai "serveur : autre chemin, 404" sh -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' '$U/etc/passwd')\" = 404 ]"
vrai "serveur : une seule ligne écrite" sh -c "[ \"\$(wc -l <'$T/srv/rapports.jsonl')\" = 1 ]"
kill "$SRV"; wait "$SRV" 2>/dev/null

# --- 2. prérequis ---
"$E" prerequis >"$T/1.txt" 2>&1
contient "prérequis : overlayfs" "$T/1.txt" '^BON +overlayfs'
contient "prérequis : superposition à vide" "$T/1.txt" '^BON +superposition de /usr'
contient "prérequis : espace de noms sous le compte" "$T/1.txt" '^BON +le compte root crée'
contient "prérequis : session et prise Wayland" "$T/1.txt" '^BON +session : compte root, Wayland wayland-0'
vrai "prérequis : rien n'est posé" sh -c "! mountpoint -q '$T/d'"

# --- 3. pose ---
cp "$T/lot.tar.zst.sha256" "$T/bonne.sha256"
echo "0000000000000000000000000000000000000000000000000000000000000000  lot.tar.zst" >"$T/lot.tar.zst.sha256"
"$E" pose "$T/lot.tar.zst" >"$T/2.txt" 2>&1
contient "pose : empreinte fausse refusée" "$T/2.txt" '^MANQUE empreinte du lot fausse'
vrai "pose : empreinte fausse, rien monté" sh -c "! mountpoint -q '$T/d'"
cp "$T/bonne.sha256" "$T/lot.tar.zst.sha256"
"$E" pose "$T/lot.tar.zst" >"$T/3.txt" 2>&1
contient "pose : lot posé" "$T/3.txt" '^BON +lot posé'
vrai "pose : tmpfs monté" mountpoint -q "$T/d"
"$E" pose "$T/lot.tar.zst" >"$T/3b.txt" 2>&1
contient "pose : seconde pose refusée" "$T/3b.txt" 'déjà monté'

# --- 4. liens ---
"$E" liens >"$T/4.txt" 2>&1
contient "liens : bibliothèques trouvées" "$T/4.txt" '^BON +toutes les bibliothèques'
contient "liens : MiniBrowser répond" "$T/4.txt" '^BON +MiniBrowser répond : WPE WebKit 0.0-faux'
contient "liens : /usr inchangé au-dehors" "$T/4.txt" '^BON +hors de l.espace privé'
vrai "liens : /usr du poste sans le lot" sh -c "[ ! -e /usr/lib/wpe-webkit-2.0 ] && [ ! -e $T/usr/lib/wpe-webkit-2.0 ]"
echo "$T/usr/lib/wpe-webkit-2.0/WPEWebProcess" >"$T/d/racine/usr/lib/faux-manque"
"$E" liens >"$T/4b.txt" 2>&1
contient "liens : bibliothèque introuvable signalée" "$T/4b.txt" '^MANQUE .*/usr/lib/wpe-webkit-2.0/WPEWebProcess : 1 bibliothèque'
rm -f "$T/d/racine/usr/lib/faux-manque"

# --- 5. sans tête ---
"$E" sans-tete 6 >"$T/5.txt" 2>&1
contient "sans tête : rapports reçus" "$T/5.txt" '^BON +sans tête : la page a rendu 2 rapport'
contient "sans tête : pilote lu dans le rapport" "$T/5.txt" 'pilote vu par la page : faux / faux'
contient "sans tête : arrêt par le délai" "$T/5.txt" 'sorti avec le code 124'
contient "sans tête : option --headless passée" "$T/res/sans-tete/journal.txt" 'faux moteur : --headless --profile-dir='
vrai "sans tête : relevé des processus" grep -q MiniBrowser "$T/res/sans-tete/processus.txt"
vrai "sans tête : pas de prise Wayland donnée au moteur" sh -c "! grep -q WAYLAND '$T/res/sans-tete/journal.txt'"

# --- 6. moteur muet : diagnostic sans isolation ---
touch "$T/d/faux-muet"
"$E" sans-tete 6 >"$T/6.txt" 2>&1
contient "muet : manque signalé" "$T/6.txt" '^MANQUE sans tête : aucun rapport'
contient "muet : passe de diagnostic, cause = isolation" "$T/6.txt" 'la cause est l.isolation'
rm -f "$T/d/faux-muet"

# --- 7. à l'écran ---
"$E" ecran 6 >"$T/7.txt" 2>&1
contient "écran : rapports reçus" "$T/7.txt" '^BON +à l.écran : la page a rendu 2 rapport'
contient "écran : images par seconde" "$T/7.txt" '^BON +images : jusqu.à 60 par seconde'
contient "écran : tactile rapporté" "$T/7.txt" 'tactile : 2 toucher'
contient "écran : fenêtre" "$T/7.txt" 'fenêtre : \[360, 760\] points, échelle 4'

# --- 7 bis. la séance du navigateur ---
"$E" seance 22 >"$T/7b.txt" 2>&1
contient "séance : consignes affichées" "$T/7b.txt" 'Consignes pour x13alx'
contient "séance : le navigateur lit la page lourde du serveur local" "$T/res/seance/journal.txt" 'page lourde lue'
contient "séance : données de l'appli dans le tmpfs, pas dans le domicile" "$T/res/seance/journal.txt" "données : $T/d/profil/donnees"
contient "séance : en-tête du relevé" "$T/res/seance/mesures.csv" '^t,.*,sonde_batterie,mem_dispo_mo,pss_mo,gpu_mo,cpu_s$'
vrai "séance : quatre relevés au moins (début, toutes les 10 s, fin)" sh -c "[ \$(wc -l <'$T/res/seance/mesures.csv') -ge 4 ]"
contient "séance : résumé de la mémoire disponible" "$T/7b.txt" 'NOTE   mem_dispo_mo : [0-9]+ au début, [0-9]+ au plus'
vrai "séance : le navigateur et le serveur sont arrêtés à la fin" sh -c "! pgrep -f '[z]tos-essai/ztnavigateur|[s]erveur-essai.py' >/dev/null"

# --- 8. défaire ---
"$E" defaire >"$T/8.txt" 2>&1
contient "défaire : tmpfs démonté" "$T/8.txt" '^BON +tmpfs démonté'
contient "défaire : aucun processus" "$T/8.txt" '^BON +aucun processus'
vrai "défaire : dossier retiré" sh -c "[ ! -e '$T/d' ]"
vrai "défaire : résultats gardés" test -s "$T/res/bilan.txt"
vrai "défaire : aucun faux moteur ne reste" sh -c "! pgrep -a -x sleep | grep -q 'sleep 600'"
"$E" defaire tout >"$T/9.txt" 2>&1
vrai "défaire tout : résultats effacés" sh -c "[ ! -e '$T/res' ]"

# --- 9. tout, d'un trait (les prérequis du poste peuvent manquer de bwrap) ---
if command -v bwrap >/dev/null; then
	ZT_ESSAI_ATTENTE=2 ZT_ESSAI_SANS_TETE_S=5 ZT_ESSAI_ECRAN_S=5 "$E" tout "$T/lot.tar.zst" >"$T/10.txt" 2>&1
	contient "tout : bilan" "$T/10.txt" '^=== bilan : [0-9]+ bon'
	vrai "tout : rien ne reste monté" sh -c "! mountpoint -q '$T/d'"
else
	echo "note : bwrap absent du poste, « tout » non éprouvé d'un trait"
fi

echo
echo "test-essai-wpe : $OK ok, $KO KO"
[ "$KO" = 0 ]
