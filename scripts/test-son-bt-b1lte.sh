#!/bin/bash
# test-son-bt-b1lte.sh : la règle du son Bluetooth (lot BT-3,
# overlay-son/etc/wireplumber/wireplumber.conf.d/53-zrn-bluetooth.conf), sans
# téléphone. Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-14, branche 06-s14-son (0.6, shell 14).
#
# Rapide, natif (WSL). Le fichier est lu par l'analyseur SPA-JSON de PipeWire
# 1.6.12 (celle de l'image : spa/tools/spa-json-dump.c, compilé ici avec gcc
# depuis ~/src/bt06-ref/pipewire-1.6.12), puis contrôlé : rôles, codecs,
# moteur HFP, règles, priorité au-dessus de « Haut-parleurs ». Les noms des
# rôles et des codecs sont cherchés dans le code de PipeWire 1.6.12, le
# préfixe « override. » dans celui de WirePlumber 0.5.19.
#   bash scripts/test-son-bt-b1lte.sh      (dans WSL)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
O=$ICI/../devices/samsung-beyond1lte/overlay-son
F=$O/etc/wireplumber/wireplumber.conf.d/53-zrn-bluetooth.conf
SPK=$O/etc/pipewire/pipewire.conf.d/51-zrn-speakers.conf
PW=${PW_SRC:-$HOME/src/bt06-ref/pipewire-1.6.12}
WP=${WP_SRC:-$HOME/src/bt06-ref/wireplumber-0.5.19}
T=$(mktemp -d /tmp/son-bt.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
fin() { echo "== $OK OK, $KO KO"; [ "$KO" = 0 ]; exit; }

[ -f "$F" ] && pass "53-zrn-bluetooth.conf présent" || { fail "53-zrn-bluetooth.conf absent"; fin; }
[ -f "$PW/spa/tools/spa-json-dump.c" ] && [ -f "$WP/lib/wp/conf.c" ] &&
	pass "sources de PipeWire 1.6.12 et WirePlumber 0.5.19 trouvées" || { fail "sources absentes ($PW, $WP)"; fin; }
gcc -O1 -I"$PW/spa/include" -o "$T/sjd" "$PW/spa/tools/spa-json-dump.c" 2> "$T/gcc" &&
	pass "spa-json-dump de PipeWire 1.6.12 compilé (natif)" || { fail "compilation de spa-json-dump"; head "$T/gcc"; fin; }
"$T/sjd" "$F" > "$T/f.json" 2> "$T/f.err" && python3 -I -c 'import json, sys; json.load(open(sys.argv[1]))' "$T/f.json" &&
	pass "le fichier se lit en SPA-JSON (analyseur de PipeWire), sortie JSON valide" || { fail "lecture SPA-JSON"; cat "$T/f.err"; fin; }

# les valeurs, lues dans le JSON
python3 -I - "$T/f.json" "$SPK" > "$T/v" <<'PY'
import json, re, sys
c = json.load(open(sys.argv[1]))
spk = open(sys.argv[2]).read()
p = c.get("override.monitor.bluez.properties", {})
r = c.get("override.monitor.bluez.rules", [])
print("sections", " ".join(sorted(c)))
print("roles", " ".join(p.get("bluez5.roles", [])))
print("codecs", " ".join(p.get("bluez5.codecs", [])))
print("backend", p.get("bluez5.hfphsp-backend"))
dev = [x for x in r if any(m.get("device.name") == "~bluez_card.*" for m in x["matches"])]
out = [x for x in r if any(m.get("node.name") == "~bluez_output.*" for m in x["matches"])]
print("regles", len(r), len(dev), len(out))
d = dev[0]["actions"]["update-props"] if dev else {}
print("autoconnect", " ".join(d.get("bluez5.auto-connect", [])))
print("profil", d.get("device.profile"))
print("ldac", d.get("bluez5.a2dp.ldac.quality"))
o = out[0]["actions"]["update-props"] if out else {}
print("prio", o.get("priority.session"))
s = [int(x) for x in re.findall(r"^\s*priority\.session\s*=\s*(\d+)", spk, re.M)]
print("prio_son", max(s) if s else 0, " ".join(map(str, s)))
PY
v() { sed -n "s/^$1 //p" "$T/v"; }
[ "$(v sections)" = "override.monitor.bluez.properties override.monitor.bluez.rules" ] &&
	pass "deux sections, toutes deux en « override. » (remplacent 52-ztos-bluetooth.conf au lieu de s'y ajouter)" || fail "sections : $(v sections)"
[ "$(v roles)" = a2dp_source ] && pass "rôle : a2dp_source seul (le téléphone envoie le son)" || fail "rôles : $(v roles)"
! grep -qE 'hfp|hsp|bap|a2dp_sink' <<<"$(v roles)" && [ "$(v backend)" = none ] &&
	pass "ni HFP, ni HSP, ni LE Audio, ni récepteur A2DP ; moteur HFP/HSP « none »" || fail "rôles ou moteur : $(v roles) / $(v backend)"
[ "$(v codecs)" = "sbc sbc_xq aac ldac aptx aptx_hd" ] && pass "codecs : sbc sbc_xq aac ldac aptx aptx_hd" || fail "codecs : $(v codecs)"
[ "$(v regles)" = "2 1 1" ] && pass "deux règles : les appareils, les sorties" || fail "règles : $(v regles)"
[ "$(v autoconnect)" = a2dp_sink ] && [ "$(v profil)" = a2dp-sink ] && [ "$(v ldac)" = auto ] &&
	pass "appareil : connexion au récepteur A2DP de l'appareil, profil a2dp-sink, LDAC adaptatif" || fail "appareil : $(v autoconnect) / $(v profil) / $(v ldac)"
set -- $(v prio_son)
[ "$(v prio)" = 2100 ] && [ "${1:-0}" = 2000 ] && [ "$(v prio)" -gt "$1" ] &&
	pass "sortie Bluetooth à 2100, au-dessus de « Haut-parleurs » (2000) et d'« Écouteur » ($(v prio_son | cut -d' ' -f3-))" || fail "priorité : $(v prio) contre $(v prio_son)"

# les noms, dans le code de la version de l'image
B5=$PW/spa/plugins/bluez5
grep -qF 'spa_streq(role_name, "a2dp_source")' "$B5/bluez5-dbus.c" && grep -qF 'spa_streq(str, "none")' "$B5/bluez5-dbus.c" &&
	pass "PipeWire 1.6.12 connaît le rôle a2dp_source et le moteur « none »" || fail "rôle ou moteur inconnus de PipeWire"
n=0; for k in $(v codecs); do grep -qhF ".name = \"$k\"," "$B5"/a2dp-codec-*.c && n=$((n + 1)) || echo "  codec inconnu : $k"; done
[ "$n" = 6 ] && pass "les six codecs existent dans PipeWire 1.6.12 (a2dp-codec-*.c)" || fail "codecs connus : $n sur 6"
grep -qx '#define OVERRIDE_SECTION_PREFIX "override."' "$WP/lib/wp/conf.c" &&
	pass "WirePlumber 0.5.19 connaît le préfixe « override. » (conf.c)" || fail "préfixe override inconnu"
grep -qF 'config.rules = Conf.get_section_as_json ("monitor.bluez.rules"' "$WP/src/scripts/monitors/bluez/name-node.lua" &&
	grep -qF 'properties = JsonUtils.match_rules_update_properties (config.rules, properties)' "$WP/src/scripts/monitors/bluez/name-node.lua" &&
	pass "name-node.lua applique les règles après sa priorité de 1010" || fail "name-node.lua"
! grep -rqE '^[[:space:]]*(override\.)?monitor\.bluez\.(properties|rules)' "$WP/src/config/wireplumber.conf" "$WP/src/config/wireplumber.conf.d" 2>/dev/null &&
	pass "ni wireplumber.conf ni ses fragments d'origine ne définissent ces sections : « override. » ne retire rien" || fail "une section bluez dans la configuration d'origine"
fin
