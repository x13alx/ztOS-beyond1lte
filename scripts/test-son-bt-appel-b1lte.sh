#!/bin/bash
# test-son-bt-appel-b1lte.sh : la pièce « appels dans un casque Bluetooth »
# (lot 6, née coupée : devices/samsung-beyond1lte/overlay-son-bt-appel), sans
# téléphone. Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-14, branche 06-s14-son (0.6, shell 14). Le côté pilote (call_bt,
# UAIF3) est essayé par test-son-appel-b1lte.sh, section 6.
#
# Rapide, natif (WSL) :
#  1. 54-zrn-bluetooth-appel.conf lu par l'analyseur SPA-JSON de PipeWire
#     1.6.12 (compilé ici), ses clés cherchées dans PipeWire et WirePlumber ;
#  2. zson-bt-hci : le paquet 0xfc6d, les refus, la lecture du statut ;
#  3. zson-bt-appel on|off avec de faux pactl, pw-cat, zson-bt-hci et un faux
#     dossier des paramètres du pilote ;
#  4. né coupé : la couche n'est posée par personne.
#   bash scripts/test-son-bt-appel-b1lte.sh      (dans WSL)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
R=$ICI/..
L=$R/devices/samsung-beyond1lte/overlay-son-bt-appel
F=$L/etc/wireplumber/wireplumber.conf.d/54-zrn-bluetooth-appel.conf
ZBA=$L/usr/local/sbin/zson-bt-appel
HCI=$L/usr/local/lib/ztos/zson-bt-hci
PW=${PW_SRC:-$HOME/src/bt06-ref/pipewire-1.6.12}
WP=${WP_SRC:-$HOME/src/bt06-ref/wireplumber-0.5.19}
T=$(mktemp -d /tmp/son-bt-appel.XXXXXX)
trap 'pkill -f "$T/bin/pw-cat" 2>/dev/null; rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
fin() { echo "== $OK OK, $KO KO"; [ "$KO" = 0 ]; exit; }

# --- 1. la règle WirePlumber
[ -f "$F" ] && [ -f "$PW/spa/tools/spa-json-dump.c" ] || { fail "règle ou sources de PipeWire absentes"; fin; }
gcc -O1 -I"$PW/spa/include" -o "$T/sjd" "$PW/spa/tools/spa-json-dump.c" 2>/dev/null && "$T/sjd" "$F" > "$T/f.json" &&
	pass "54-zrn-bluetooth-appel.conf se lit en SPA-JSON (analyseur de PipeWire 1.6.12)" || { fail "lecture SPA-JSON"; fin; }
python3 -I - "$T/f.json" > "$T/v" <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
p = c.get("override.monitor.bluez.properties", {})
print("sections", " ".join(sorted(c)))
print("roles", " ".join(p.get("bluez5.roles", [])))
print("codecs", " ".join(p.get("bluez5.codecs", [])))
print("backend", p.get("bluez5.hfphsp-backend"), p.get("bluez5.hfphsp-backend-native-modem"))
print("offload", p.get("bluez5.hw-offload-sco"), p.get("bluez5.enable-msbc"))
PY
v() { sed -n "s/^$1 //p" "$T/v"; }
[ "$(v sections)" = override.monitor.bluez.properties ] && pass "une section, en « override. » (les règles de 53-zrn-bluetooth.conf restent)" || fail "sections : $(v sections)"
[ "$(v roles)" = "a2dp_source hfp_ag" ] && pass "rôles : a2dp_source et hfp_ag (passerelle des appels)" || fail "rôles : $(v roles)"
[ "$(v codecs)" = "sbc sbc_xq aac ldac aptx aptx_hd" ] && pass "codecs : ceux de 53-zrn-bluetooth.conf" || fail "codecs : $(v codecs)"
[ "$(v backend)" = "native none" ] && [ "$(v offload)" = "True False" ] &&
	pass "moteur HFP natif sans ModemManager ; SCO déporté ; mSBC coupé (CVSD d'abord)" || fail "moteur ou SCO : $(v backend) / $(v offload)"
B5=$PW/spa/plugins/bluez5
grep -qF 'spa_streq(role_name, "hfp_ag")' "$B5/bluez5-dbus.c" && grep -qF '"bluez5.hfphsp-backend-native-modem"' "$B5/modemmanager.c" &&
	grep -qF '"bluez5.enable-msbc"' "$B5/quirks.c" && grep -qF 'get_boolean ("bluez5.hw-offload-sco")' "$WP/src/scripts/monitors/bluez/create-offload-node.lua" &&
	pass "les clés existent dans PipeWire 1.6.12 et WirePlumber 0.5.19" || fail "une clé inconnue"
grep -qF 'setOffloadActive (d, true)' "$WP/src/scripts/monitors/bluez/create-offload-node.lua" &&
	pass "WirePlumber rend le SCO actif quand le noeud déporté passe « running » (ce que zson-bt-appel provoque)" || fail "set-offload-active"

# --- 2. zson-bt-hci
python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$HCI" && pass "zson-bt-hci : Python lisible" || fail "zson-bt-hci : syntaxe"
[ "$(ZBA_HCI_ESSAI=1 python3 -I "$HCI" fc6d 01 00 00 01)" = "01 6d fc 04 01 00 00 01" ] &&
	[ "$(ZBA_HCI_ESSAI=1 python3 -I "$HCI" fc6d 01 00 01 02)" = "01 6d fc 04 01 00 01 02" ] &&
	pass "paquet 0xfc6d : 01 6d fc 04 + les quatre octets (8 kHz et 16 kHz)" || fail "paquet 0xfc6d"
n=0
for a in "fc1c 01 02 00 01" "fc6d 01 00 00" "fc6d 02 00 00 01" "fc6d 01 02 00 01" "fc6d 01 00 02 01" "fc6d 01 00 00 05" "fc01 00 00 00 00"; do
	ZBA_HCI_ESSAI=1 python3 -I "$HCI" $a >/dev/null 2>&1; [ $? = 2 ] && n=$((n + 1)) || echo "  accepté : $a"
done
[ "$n" = 7 ] && pass "refusés (code 2) : 0xfc1c, 0xfc01, trois octets, octet hors borne (mode, rôle, débit, horloge)" || fail "refus : $n sur 7"
python3 -I - "$HCI" <<'PY' && pass "lecture du statut : Command Complete et Command Status de 0xfc6d ; autre opcode ignoré" || fail "statut"
import importlib.machinery, sys
m = importlib.machinery.SourceFileLoader("h", sys.argv[1]).load_module()
assert m.statut(bytes.fromhex("040e04016dfc00"), 0xfc6d) == 0
assert m.statut(bytes.fromhex("040e04016dfc0c"), 0xfc6d) == 0x0c
assert m.statut(bytes.fromhex("040f0401016dfc"), 0xfc6d) == 1
assert m.statut(bytes.fromhex("040e040101fc00"), 0xfc6d) is None
assert m.statut(bytes.fromhex("0201"), 0xfc6d) is None
PY

# --- 3. zson-bt-appel
mkdir -p "$T/bin" "$T/sys" "$T/run"
cat > "$T/bin/pactl" <<'FIN'
#!/bin/bash
echo "pactl $*" >> "$ZT/appels"
case "$*" in
"list cards")
	[ -e "$ZT/casque" ] || { echo "Card #40"; echo "	Name: alsa_card.x"; exit 0; }
	printf 'Card #40\n\tName: alsa_card.x\nCard #57\n\tName: bluez_card.AA_BB\n\tProfiles:\n\t\ta2dp-sink: x\n\t\theadset-head-unit: y\n\t\theadset-head-unit-cvsd: z\n'
	[ ! -e "$ZT/msbc" ] || printf '\t\theadset-head-unit-msbc: w\n' ;;
"list sinks short")
	echo "50	zrn-speakers	x"; [ -e "$ZT/casque" ] && echo "61	bluez_output.AA_BB.1	y" ;;
set-card-profile*) [ "$*" != "set-card-profile bluez_card.AA_BB ${ZT_REFUSE:-x}" ] || exit 1 ;;
esac
exit 0
FIN
cat > "$T/bin/pw-cat" <<'FIN'
#!/bin/bash
echo "pw-cat $*" >> "$ZT/appels"; exec sleep 30
FIN
cat > "$T/bin/hci" <<'FIN'
#!/bin/bash
echo "hci $*" >> "$ZT/appels"; [ -z "${ZT_HCI_KO:-}" ]
FIN
chmod +x "$T/bin/"*
zba() {	# zba ARG : le script, avec les doublures ; sortie dans $T/sortie
	ZT=$T ZBA_SYS=$T/sys ZBA_RUN=$T/run ZBA_USER_RUN=$T/run ZBA_PACTL=$T/bin/pactl ZBA_PWCAT=$T/bin/pw-cat \
		ZBA_HCI=$T/bin/hci ZBA_ATTENTE=1 ZBA_PASSERELLE=$T/zhfp-en-service PATH=$T/bin:$PATH bash "$ZBA" "$@" > "$T/sortie" 2>&1
}
neuf() { pkill -f "$T/bin/pw-cat" 2>/dev/null; rm -rf "${T:?}/run" "$T/casque" "$T/msbc"; mkdir -p "$T/run"; : > "$T/appels"
	printf '%s\n' "$1" > "$T/sys/call_bt"; echo 0 > "$T/sys/call_speaker"; echo 8000 > "$T/sys/call_bt_rate"; }
bash -n "$ZBA" && pass "zson-bt-appel : syntaxe" || fail "zson-bt-appel : syntaxe"
neuf 0; : > "$T/casque"; zba on; r=$?
[ "$r" = 1 ] && ! grep -q 'set-card-profile\|^hci' "$T/appels" && [ "$(cat "$T/sys/call_speaker")" = 0 ] &&
	pass "pilote sans call_bt : on rend 1, rien changé (l'appel à l'écouteur)" || fail "sans call_bt : $r ; $(cat "$T/appels")"
neuf 1; zba on; r=$?
[ "$r" = 1 ] && ! grep -q 'set-card-profile\|^hci' "$T/appels" && grep -q "aucun casque HFP" "$T/sortie" &&
	pass "aucun casque connecté : on rend 1, rien changé" || fail "sans casque : $r"
neuf 1; : > "$T/casque"; zba on; r=$?
grep -qx 'pactl set-card-profile bluez_card.AA_BB headset-head-unit-cvsd' "$T/appels" && grep -qx 'hci fc6d 01 00 00 01' "$T/appels" &&
	[ "$r" = 0 ] && [ "$(cat "$T/sys/call_speaker")" = 2 ] && [ "$(cat "$T/sys/call_bt_rate")" = 8000 ] &&
	grep -q 'pw-cat --playback --raw --target bluez_output.AA_BB.1 --rate 8000 --channels 1 --format s16 /dev/zero' "$T/appels" && [ -s "$T/run/silence" ] &&
	pass "casque connecté : profil HFP CVSD, 0xfc6d 01 00 00 01, call_bt_rate 8000, call_speaker 2, silence vers le noeud déporté" || { fail "on : $r ; $(cat "$T/appels") ; $(cat "$T/sortie")"; }
awk '/set-card-profile/ { a = NR } /^hci/ { b = NR } /^pw-cat/ { c = NR } END { exit !(a < b && b < c) }' "$T/appels" &&
	pass "ordre : profil, puce, pilote, puis silence (le SCO s'ouvre en dernier)" || fail "ordre : $(cat "$T/appels")"
p=$(cat "$T/run/silence"); : > "$T/appels"; zba off; sleep 0.2
! kill -0 "$p" 2>/dev/null && [ "$(cat "$T/sys/call_speaker")" = 0 ] && grep -qx 'pactl set-card-profile bluez_card.AA_BB a2dp-sink' "$T/appels" && [ ! -e "$T/run/carte" ] &&
	pass "off : silence arrêté, call_speaker 0, carte rendue à a2dp-sink" || fail "off : $(cat "$T/appels")"
zba off && pass "off une seconde fois : sans erreur" || fail "off deux fois"
neuf 1; : > "$T/casque"; : > "$T/msbc"; ZBA_RATE=16000 zba on
grep -qx 'pactl set-card-profile bluez_card.AA_BB headset-head-unit-msbc' "$T/appels" && grep -qx 'hci fc6d 01 00 01 02' "$T/appels" && [ "$(cat "$T/sys/call_bt_rate")" = 16000 ] &&
	pass "16 kHz : profil mSBC, 0xfc6d 01 00 01 02, call_bt_rate 16000" || fail "16 kHz : $(cat "$T/appels")"
zba off
neuf 1; : > "$T/casque"; ZT_HCI_KO=1 zba on; r=$?
[ "$r" = 1 ] && grep -qx 'pactl set-card-profile bluez_card.AA_BB a2dp-sink' "$T/appels" && [ "$(cat "$T/sys/call_speaker")" = 0 ] && ! grep -q '^pw-cat' "$T/appels" &&
	pass "0xfc6d refusé par la puce : carte rendue à a2dp-sink, pilote pas touché, on rend 1" || fail "HCI refusé : $r ; $(cat "$T/appels")"
neuf 1; : > "$T/casque"; ZT_REFUSE=headset-head-unit-cvsd zba on; r=$?
[ "$r" = 1 ] && ! grep -q '^hci' "$T/appels" && pass "profil HFP refusé : rien d'autre, on rend 1" || fail "profil refusé : $r"
neuf 1; : > "$T/casque"; ZBA_RATE=44100 zba on; r=$?
[ "$r" = 1 ] && ! grep -q 'set-card-profile' "$T/appels" && pass "débit 44100 refusé" || fail "débit refusé"

# --- 3c. suite 1, lot 3 : la passerelle HFP à nous (shell 16) et la voie
neuf 1; : > "$T/casque"; zba voie on 16000; r=$?
[ "$r" = 0 ] && grep -qx 'hci fc6d 01 00 01 02' "$T/appels" && [ "$(cat "$T/sys/call_bt_rate")" = 16000 ] &&
	pass "voie on 16000 (débit donné par la passerelle, mSBC) : 0xfc6d 01 00 01 02, call_bt_rate 16000" || fail "voie on 16000 : $r"
neuf 1; zba voie on 11025; r=$?
[ "$r" = 1 ] && ! grep -q '^hci' "$T/appels" && pass "voie on 11025 : débit refusé, rien envoyé" || fail "voie on 11025"
neuf 1; : > "$T/casque"; : > "$T/zhfp-en-service"; zba on; r=$?
[ "$r" = 1 ] && ! grep -q 'set-card-profile\|^hci\|^pw-cat' "$T/appels" && [ "$(cat "$T/sys/call_speaker")" = 0 ] && grep -q 'passerelle HFP en service' "$T/sortie" &&
	pass "passerelle en service : « on » (voie PipeWire, appelé par zmodemd) rend 1 sans rien toucher ; la passerelle seule pose la voie" || fail "on avec passerelle : $r"
rm -f "$T/zhfp-en-service"

# --- 3b. vague 2, lot 2 : « voie on|off », sans PipeWire (passerelle à nous)
neuf 1; : > "$T/casque"; zba voie on; r=$?
[ "$r" = 0 ] && grep -qx 'hci fc6d 01 00 00 01' "$T/appels" && ! grep -q '^pactl\|^pw-cat' "$T/appels" && [ "$(cat "$T/sys/call_speaker")" = 2 ] && [ "$(cat "$T/sys/call_bt_rate")" = 8000 ] &&
	pass "voie on : 0xfc6d, call_bt_rate, call_speaker 2 ; ni pactl ni pw-cat" || fail "voie on : $r ; $(cat "$T/appels")"
zba voie off; [ "$(cat "$T/sys/call_speaker")" = 0 ] && ! grep -q '^pactl' "$T/appels" && pass "voie off : call_speaker 0, PipeWire pas touché" || fail "voie off"
neuf 0; zba voie on; r=$?
[ "$r" = 1 ] && ! grep -q '^hci' "$T/appels" && [ "$(cat "$T/sys/call_speaker")" = 0 ] && pass "voie on sans call_bt : refusée, rien envoyé à la puce" || fail "voie sans call_bt"
neuf 1; ZT_HCI_KO=1 zba voie on; r=$?
[ "$r" = 1 ] && [ "$(cat "$T/sys/call_speaker")" = 0 ] && pass "voie on, 0xfc6d refusé : pilote pas touché" || fail "voie, HCI refusé"
neuf 1; ZBA_RATE=16000 zba voie on; grep -qx 'hci fc6d 01 00 01 02' "$T/appels" && [ "$(cat "$T/sys/call_bt_rate")" = 16000 ] && pass "voie on à 16 kHz : 0xfc6d 01 00 01 02" || fail "voie 16 kHz"
zba voie x; [ $? = 2 ] && pass "voie sans on ni off : usage, code 2" || fail "voie : usage"

# --- 4. né coupé
! grep -rq 'overlay-son-bt-appel' "$R/devices/samsung-beyond1lte/layer.sh" "$R/scripts/build-b1lte-image.sh" "$R/scripts/build-boot-b1lte.sh" &&
	pass "né coupé : ni layer.sh ni les constructions ne posent overlay-son-bt-appel" || fail "la couche est posée quelque part"
C=$R/devices/samsung-beyond1lte/overlay-son/etc/wireplumber/wireplumber.conf.d/53-zrn-bluetooth.conf; grep -qx '  bluez5.roles = \[ a2dp_source \]' "$C" && grep -qx '  bluez5.hfphsp-backend = "none"' "$C" && ! grep -v '^[[:space:]]*#' "$C" | grep -q 'hfp_ag\|hw-offload' &&
	pass "53-zrn-bluetooth.conf (dans l'image) reste sans HFP" || fail "53 a du HFP"
fin
