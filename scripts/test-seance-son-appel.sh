#!/bin/bash
# Banc de scripts/telephone/seance-son-appel.sh (séance du son des appels),
# sans téléphone : syntaxe, gardes, et ses trois programmes Python lancés
# contre le zmodemd de la branche (kernel/beyond1lte/modem/zmodemd) :
#  - la simulation de M1 : S1 à S10, octets et paramètres exacts ;
#  - essai.py de M3 : mêmes étapes, faites pour de bon sur un faux démon
#    (messages relevés, paramètres écrits dans un dossier temporaire) ;
#  - les bips de M2 (formats, durée, canal droit seul).
# Écrit pour ztOS beyond1lte, 2026-12-13. Lancement (WSL, quelques secondes) :
#   bash scripts/test-seance-son-appel.sh
set -u
R=$(cd "$(dirname "$0")/.." && pwd)
S=$R/scripts/telephone/seance-son-appel.sh
Z=$R/kernel/beyond1lte/modem/zmodemd
T=$(mktemp -d)
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
chk() { local m=$1; shift; if "$@" >/dev/null 2>&1; then echo "OK  $m"; OK=$((OK + 1)); else echo "KO  $m"; KO=$((KO + 1)); fi; }
# bloc N : le N-ième programme Python du script (<<-'PY' … PY), tabulations ôtées
bloc() { awk -v n="$1" '/<<-.PY.$/ { k++; if (k == n) { on = 1; next } } on && /^\t*PY$/ { exit } on { sub(/^\t+/, ""); print }' "$S"; }

chk "syntaxe bash" bash -n "$S"
chk "rm -rf gardés par \${…:?}" bash -c "! grep -E 'rm -rf' '$S' | grep -vq ':?}'"
chk "aucune écriture sous /etc, /var ou /usr" bash -c "! grep -nE '(tee|>|install|cp -a [^ ]+) +\"?/(etc|var|usr)/' '$S'"
chk "aucun dd, aucune partition" bash -c "! grep -nE '(^|[^a-z])dd |/dev/block' '$S'"
chk "M1 sans vss_cp=1" grep -q 'recharge "seance_son=1 vss_cp=0 call_mode=1"' "$S"
chk "M2 vss_cp=1 sans appel (call_mode=0)" grep -q 'recharge "seance_son=1 vss_cp=1 call_mode=0"' "$S"
chk "M3 vss_cp=1 call_mode=2" grep -q 'recharge "seance_son=1 vss_cp=1 call_mode=2"' "$S"
chk "remise : pilote rechargé sans clé" grep -q 'recharge ""' "$S"
chk "remise : clés relues N 0 0" grep -q 'cles N 0 0 && ok "pilote rechargé sans clé"' "$S"
chk "trap de remise posé avant la première écriture" bash -c "awk '/trap remise EXIT/ { t = NR } /recharge \"seance_son/ && !r { r = NR } END { exit !(t && r && t < r) }' '$S'"
chk "BOOT #114 exigé" grep -q '\*" #114 "\*' "$S"
chk "programmes Python : 4 blocs" test "$(grep -c "<<-'PY'" "$S")" = 4

# --- 1. bips (bloc 1)
bloc 1 > "$T/bips.py"
chk "bips : lancés" python3 -I "$T/bips.py" "$T"
chk "bips : droite.wav stéréo 3 s, canal gauche nul" python3 -I -c '
import array, sys, wave
w = wave.open(sys.argv[1] + "/droite.wav")
assert (w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()) == (2, 2, 48000, 144000)
a = array.array("h", w.readframes(144000))
assert max(abs(x) for x in a[0::2]) == 0 and 4000 < max(abs(x) for x in a[1::2]) < 4200
' "$T"
chk "bips : mono.wav 3 s" python3 -I -c '
import sys, wave
w = wave.open(sys.argv[1] + "/mono.wav")
assert (w.getnchannels(), w.getnframes()) == (1, 144000)
' "$T"

# --- 2. simulation de M1 (bloc 3) contre le zmodemd de la branche
bloc 3 > "$T/sim.py"
python3 -I "$T/sim.py" "$Z" > "$T/sim.txt" 2>&1
echo "--- simulation M1 :"; sed 's/^/    /' "$T/sim.txt"
for l in 'ipc=1 0 0xa0' 'call_speaker=0' 'call=1' '09:09 EXEC 01' '09:02 SET 00' '09:03 SET 0100' '09:01 SET 0104' \
	'call_speaker=1' '09:03 SET 0600' '09:01 SET 1104' '09:02 SET 01' '09:09 EXEC 00' 'call=0'; do
	chk "simulation : $l" grep -q "$l" "$T/sim.txt"
done
chk "simulation : 17 étapes, rien envoyé" grep -q '^17 etapes simulees' "$T/sim.txt"
chk "simulation : ordre S1, S2, S3, S4 à S7" python3 -I -c '
import sys
t = open(sys.argv[1]).read()
p = [t.index(x) for x in ("ipc=1 0 0xa0", "call_speaker=0", "call=1", "09:09 EXEC 01", "09:02 SET 00", "09:03 SET 0100", "09:01 SET 0104")]
assert p == sorted(p)
f = t.index("S10")
assert t.index("09:09 EXEC 00", f) < t.index("call=0", f)
' "$T/sim.txt"

# --- 3. essai.py de M3 (bloc 4) : mêmes étapes, faites, sur un faux démon
bloc 4 > "$T/essai.py"
mkdir -p "$T/abox"
chk "essai.py : étapes faites pour de bon (faux démon)" python3 -I -c '
import os, sys, types
sys.path.insert(0, sys.argv[1])
import zmodemd as zd
ZD, ABOX, ESSAI = sys.argv[1:4]
envoyes, journal = [], []
def faux_main(argv):
    d = types.SimpleNamespace(commandes={}, journal=journal.append)
    def envoie(g, i, t, donnees=b"", sur_reponse=None, **k):
        envoyes.append("%02x:%02x %d %s" % (g, i, t, donnees.hex()))
        sur_reponse and sur_reponse(0x8000)
        return len(envoyes)
    d.envoie = envoie
    s = zd.SonDAppel(d, ABOX)
    assert zd.Reglages.son_d_appel == "reel", zd.Reglages.son_d_appel
    for p in ("ipc", "call_speaker", "call"):
        open(os.path.join(ABOX, p), "w").close()
    s.en_ligne()
    assert open(os.path.join(ABOX, "ipc")).read() == "1 0 0xa0\n"
    s.suit("incoming"); assert not envoyes
    s.suit("active")
    assert open(os.path.join(ABOX, "call")).read() == "1\n"
    assert envoyes == ["09:09 1 01", "09:02 3 00", "09:03 3 0100", "09:01 3 0104"], envoyes
    d.commandes["speaker"](["on"])
    assert open(os.path.join(ABOX, "call_speaker")).read() == "1\n"
    assert envoyes[4:] == ["09:03 3 0600", "09:01 3 1104"], envoyes
    d.commandes["speaker"](["off"]); d.commandes["mute"](["on"]); d.commandes["mute"](["off"])
    assert envoyes[6:] == ["09:03 3 0100", "09:01 3 0104", "09:02 3 01", "09:02 3 00"], envoyes
    s.suit("idle")
    assert envoyes[10:] == ["09:09 1 00"] and open(os.path.join(ABOX, "call")).read() == "0\n"
    assert any("REEL pour ce lancement" in l for l in journal)
    assert not any("refuse (accord" in l for l in journal), journal
    assert any("reponse a 09:09 : 0x8000" in l for l in journal)
    os.remove(os.path.join(ABOX, "call"))
    return 0
zd.main = faux_main
sys.argv = [ESSAI, "demon"]
exec(compile(open(sys.argv[0]).read(), sys.argv[0], "exec"))
' "$Z" "$T/abox" "$T/essai.py"
chk "essai.py : refus du pilote journalisé, pas d'exception" python3 -I -c '
import sys, types
sys.path.insert(0, sys.argv[1])
import zmodemd as zd
ZD, ABOX, ESSAI = sys.argv[1:4]
j = []
def faux_main(argv):
    d = types.SimpleNamespace(commandes={}, journal=j.append, envoie=lambda *a, **k: None)
    s = zd.SonDAppel(d, ABOX + "/absent")
    s.en_ligne(); s.suit("active")
    assert any("refuse par le pilote" in l for l in j) and any("NON envoye" in l for l in j), j
    return 0
zd.main = faux_main
sys.argv = [ESSAI, "demon"]
exec(compile(open(sys.argv[0]).read(), sys.argv[0], "exec"))
' "$Z" "$T" "$T/essai.py"

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
