#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# test-ztos-temoin : ztos-temoin (overlay/usr/local/sbin), son unité et sa
# règle polkit (shell 5, ztOS 0.6, 2026-12-14). Sans root, dans un dossier
# temporaire (ZT_DONNEES) ; rien d'écrit ailleurs. Quelques secondes.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
H=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztos-temoin
U=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/ztos-temoin@.service
P=$SRC/devices/samsung-beyond1lte/polkit/50-ztos-temoins.rules
ok=0 ko=0
check() {
	local l=$1
	shift
	if "$@" > /dev/null 2>&1; then echo "OK  $l"; ok=$((ok + 1)); else echo "KO  $l"; ko=$((ko + 1)); fi
}
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-temoin.XXXXXX")
trap 'rm -rf "${T:?}"' EXIT
D=$T/donnees
run() { ZT_DONNEES=$D sh "$H" "$@"; }
check "donnees-ipv6-on pose donnees-ipv6.on" bash -c 'ZT_DONNEES=$1 sh "$2" donnees-ipv6-on && [ -f "$1/donnees-ipv6.on" ]' _ "$D" "$H"
check "donnees-ipv6-off le retire" bash -c 'ZT_DONNEES=$1 sh "$2" donnees-ipv6-off && [ ! -e "$1/donnees-ipv6.on" ]' _ "$D" "$H"
check "son-appel-off pose son-appel.off (coupe le son des appels)" bash -c 'ZT_DONNEES=$1 sh "$2" son-appel-off && [ -f "$1/son-appel.off" ]' _ "$D" "$H"
check "son-appel-on le retire (son des appels allumé par défaut)" bash -c 'ZT_DONNEES=$1 sh "$2" son-appel-on && [ ! -e "$1/son-appel.off" ]' _ "$D" "$H"
check "retirer un témoin absent n'est pas une erreur" bash -c 'ZT_DONNEES=$1 sh "$2" son-appel-on' _ "$D" "$H"
for mauvais in "" "rien" "../../etc/passwd" "donnees-ipv6-on;id" "son-appel" "donnees-ipv6.on" "-h"; do
	check "« $mauvais » refusé (code 2), rien de posé" bash -c \
		'ZT_DONNEES=$1 sh "$2" "$3"; c=$?; [ "$c" = 2 ] && [ -z "$(ls -A "$1" 2>/dev/null)" ]' _ "$D" "$H" "$mauvais"
done
check "deux arguments : le second ignoré, aucun chemin pris de l'argument" bash -c \
	'! grep -n "\$[12]" "$1" | grep -v "case \${1:-}\|echo" | grep -q .' _ "$H"
check "unité : ExecStart, StateDirectory, pas d'[Install]" bash -c \
	'grep -qx "ExecStart=/usr/local/sbin/ztos-temoin %i" "$1" && grep -qx "StateDirectory=ztos" "$1" && ! grep -q "^\[Install\]" "$1"' _ "$U"
check "unité : système en lecture seule, ni réseau ni nouveaux droits" bash -c \
	'grep -qx "ProtectSystem=strict" "$1" && grep -qx "PrivateNetwork=yes" "$1" && grep -qx "NoNewPrivileges=yes" "$1"' _ "$U"
check "polkit : quatre instances exactement, verbe start, session locale active" bash -c \
	'[ "$(grep -o "ztos-temoin@[a-z0-9-]\+\.service" "$1" | sort -u | wc -l)" = 4 ] &&
	 grep -qF "action.lookup(\"verb\") == \"start\"" "$1" && grep -qF "subject.local && subject.active" "$1"' _ "$P"
check "polkit : les instances permises sont celles que ztos-temoin connaît" bash -c \
	'for i in $(grep -o "ztos-temoin@[a-z0-9-]\+\.service" "$1" | sed "s/ztos-temoin@//; s/\.service//"); do
		grep -q "^$i)" "$2" || exit 1; done' _ "$P" "$H"
if command -v node > /dev/null; then
	check "polkit : la règle se lit (node)" node -e "
		var r=null, polkit={addRule:function(f){r=f;},Result:{YES:'yes'}};
		eval(require('fs').readFileSync('$P','utf8'));
		function a(u,v){return{id:'org.freedesktop.systemd1.manage-units',lookup:function(k){return k=='unit'?u:v;}};}
		var s={local:true,active:true};
		if(r(a('ztos-temoin@son-appel-off.service','start'),s)!=='yes')process.exit(1);
		if(r(a('ztos-temoin@son-appel-off.service','stop'),s)==='yes')process.exit(1);
		if(r(a('ztos-temoin@x.service','start'),s)==='yes')process.exit(1);
		if(r(a('ztos-temoin@son-appel-off.service','start'),{local:true,active:false})==='yes')process.exit(1);"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
