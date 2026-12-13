#!/bin/bash
# test-zenergie-b1lte.sh : test à vide de zenergie-b1lte (surcouche,
# /usr/local/sbin/zenergie-b1lte), de son unité et de controle_energie
# (layer.sh), sur le PC, sans téléphone. Écrit pour ztOS beyond1lte,
# 2026-12-04 (lot 4, marche E1 de docs/etudes/etude-amont-integration.md, section 5).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-zenergie-b1lte.sh
# Il faut : bash, coreutils (mkfifo, timeout). Quelques secondes.
#
# Principe : le démon tourne pour de vrai, avec un faux /run, un faux
# /var/lib/zenergie-b1lte et un faux /proc/uptime dans un dossier temporaire ;
# les messages sont écrits dans son tube comme le feraient Paramètres et le
# shell. Cas : départ (Standard sans état, publication, statut compatible,
# tube en 0666) ; les trois profils, gardés et rechargés au redémarrage ; état
# illisible -> Standard ; screen ; motion (borné à 3 s, jamais raccourci) ;
# focus et shell acceptés sans rien publier ; messages du S9 et inconnus
# ignorés, notés une fois ; valeurs hors bornes ; ligne trop longue ; arrêt
# par TERM (tube et statut retirés). Puis le code (aucun accès au matériel),
# l'unité, et controle_energie, extrait TEL QUEL de layer.sh, sur une racine
# posée par le VRAI bloc de layer.sh, puis sur des pièges.
set -u
cd "$(dirname "$0")/.."
SRC=$PWD
D=$SRC/devices/samsung-beyond1lte
E=$D/overlay/usr/local/sbin/zenergie-b1lte
U=$D/overlay/etc/systemd/system/zenergie-b1lte.service
L=$D/layer.sh
[ -f "$E" ] && [ -f "$U" ] || { echo "zenergie-b1lte ou son unité introuvable" >&2; exit 1; }
T=$(mktemp -d)
PID=
trap '[ -z "$PID" ] || kill "$PID" 2>/dev/null; rm -rf "${T:?}"' EXIT

OK=0 KO=0
pass() { echo "OK  $1"; OK=$((OK + 1)); }
fail() { echo "KO  $1"; KO=$((KO + 1)); }

neuf() {
	rm -rf "${T:?}/run" "${T:?}/etat"
	mkdir -p "$T/run"
	echo "100.00 50.00" > "$T/uptime"
	: > "$T/kmsg"
}
lance() {	# le démon en arrière-plan ; attend son tube et sa publication
	ZE_RUN=$T/run ZE_ETAT=$T/etat ZE_UPTIME=$T/uptime ZE_KMSG=$T/kmsg bash "$E" run > "$T/out" 2>&1 &
	PID=$!
	for _ in $(seq 100); do [ -p "$T/run/zrnperfd.ctl" ] && [ -s "$T/run/zenergie-b1lte" ] && return 0; sleep 0.05; done
	return 1
}
arrete() {
	[ -n "$PID" ] || return 0
	kill -TERM "$PID" 2>/dev/null
	for _ in $(seq 100); do kill -0 "$PID" 2>/dev/null || break; sleep 0.05; done
	wait "$PID" 2>/dev/null; RC=$?
	PID=
}
ecris() {	# ecris : stdin dans le tube, 2 s au plus (sans lecteur, l'écriture bloquerait)
	timeout 2 tee "$T/run/zrnperfd.ctl" > /dev/null || echo "(écriture dans le tube impossible : démon arrêté ?)" >> "$T/out"
}
dis() {	# dis LIGNE… : écrites dans le tube, puis attendre qu'il les ait lues
	printf '%s\n' "$@" 'focus 0 attente' | ecris
	sleep 0.3
}
pub() { cat "$T/run/zenergie-b1lte"; }
st() { cat "$T/run/zrnperfd.status"; }
has() { grep -qF -- "$1" "$T/out"; }
nb() { grep -cF -- "$1" "$T/out"; }

echo "--- départ"
neuf
lance && pass "départ : tube et publication" || fail "départ : $(cat "$T/out")"
[ "$(pub)" = "$(printf 'mode=standard\nscreen=on\nmouvement=0')" ] && pass "sans état : Standard publié" || fail "publication : $(pub)"
[ "$(st)" = "$(printf 'profile=balanced\ndeepsleep=off\nscreen=on')" ] && pass "statut compatible (balanced)" || fail "statut : $(st)"
[ "$(stat -c %a "$T/run/zrnperfd.ctl")" = 666 ] && pass "tube en 0666 (Paramètres et le shell, non root)" || fail "droits du tube"
[ "$(stat -c %a "$T/run/zenergie-b1lte")" = 644 ] && [ "$(stat -c %a "$T/run/zrnperfd.status")" = 644 ] &&
	pass "publication et statut en 0644" || fail "droits de la publication"
has "pas de mode garde : standard" && has "aucun acces au materiel" && pass "annoncé" || fail "annonce : $(cat "$T/out")"
grep -q "zenergie-b1lte: depart" "$T/kmsg" && pass "messages aussi dans kmsg" || fail "kmsg"

echo "--- les trois modes"
dis "profile powersave"
grep -qx mode=economie <<<"$(pub)" && grep -qx profile=powersave <<<"$(st)" && [ "$(cat "$T/etat/mode")" = economie ] &&
	pass "powersave : Économie publiée, statut powersave, gardée" || fail "powersave : $(pub) $(st)"
dis "profile performance"
grep -qx mode=performance <<<"$(pub)" && grep -qx profile=performance <<<"$(st)" && [ "$(cat "$T/etat/mode")" = performance ] &&
	pass "performance : publiée, gardée" || fail "performance : $(pub)"
has "mode economie -> performance" && pass "changement annoncé" || fail "annonce du changement"
dis "profile balanced"
grep -qx mode=standard <<<"$(pub)" && [ "$(cat "$T/etat/mode")" = standard ] && pass "balanced : Standard" || fail "balanced : $(pub)"
n=$(nb "mode "); dis "profile balanced"; [ "$(nb "mode ")" = "$n" ] && pass "même mode : rien de plus" || fail "même mode"
dis "profile turbo" "profile" "profile POWERSAVE"
grep -qx mode=standard <<<"$(pub)" && has "profile:turbo (profil inconnu)" && pass "profil inconnu : ignoré, noté" || fail "inconnu : $(cat "$T/out")"
dis "profile powersave"
arrete
[ "$RC" = 0 ] && [ ! -e "$T/run/zrnperfd.ctl" ] && [ ! -e "$T/run/zrnperfd.status" ] && has "arret (TERM)" &&
	pass "TERM : arrêt propre, tube et statut retirés (Paramètres : « pas lancé »)" || fail "TERM : code $RC, $(ls "$T/run")"
grep -qx mode=economie "$T/run/zenergie-b1lte" && pass "TERM : la publication du mode reste (zgov-b1lte)" || fail "publication après TERM"
lance
grep -qx mode=economie <<<"$(pub)" && ! has "pas de mode garde" && pass "redémarrage : Économie rechargée" || fail "rechargé : $(pub)"
arrete
echo "n'importe quoi" > "$T/etat/mode"; lance
grep -qx mode=standard <<<"$(pub)" && pass "état illisible : Standard" || fail "illisible : $(pub)"
arrete
rm -rf "${T:?}/etat"; : > "$T/etat"; lance	# dossier d'état impossible à créer
dis "profile performance"
grep -qx mode=performance <<<"$(pub)" && has "non garde" && pass "état non écrivable : le mode vaut quand même, noté" || fail "non écrivable : $(cat "$T/out")"
arrete; rm -f "$T/etat"

echo "--- écran et mouvement"
neuf; lance
dis "screen off"
grep -qx screen=off <<<"$(pub)" && grep -qx screen=off <<<"$(st)" && pass "screen off : publié (et pour ztoscsf-sensord)" || fail "screen : $(st)"
dis "screen on"; grep -qx screen=on <<<"$(st)" && pass "screen on" || fail "screen on"
dis "screen peut-etre"; grep -qx screen=on <<<"$(st)" && has "screen:peut-etre" && pass "screen hors bornes : ignoré" || fail "screen ?"
dis "motion 500"
grep -qx mouvement=100500 <<<"$(pub)" && pass "motion 500 à 100,00 s : jusqu'à 100 500 ms" || fail "motion : $(pub)"
dis "motion 200"; grep -qx mouvement=100500 <<<"$(pub)" && pass "motion plus court : pas raccourci" || fail "raccourci : $(pub)"
dis "motion 99999"; grep -qx mouvement=103000 <<<"$(pub)" && pass "motion 99999 : borné à 3 s" || fail "borne : $(pub)"
echo "101.50 50.00" > "$T/uptime"; dis "motion 3000"
grep -qx mouvement=104500 <<<"$(pub)" && pass "plus tard : prolongé" || fail "prolongé : $(pub)"
for v in 0 -5 abc 1234567 "" "12x"; do
	dis "motion $v"
	grep -qx mouvement=104500 <<<"$(pub)" || { fail "motion « $v » accepté"; continue; }
	pass "motion « $v » : ignoré"
done
p0=$(pub)
dis "focus 1234 org.ztos.settings" "focus 0 -" "shell 4321"
[ "$(pub)" = "$p0" ] && has "shell 4321" && pass "focus et shell : acceptés, rien publié, shell noté" || fail "focus/shell : $(cat "$T/out")"
dis "focus abc x" "shell -1"; has "focus:abc" && has "shell:-1" && pass "pid illisibles : notés" || fail "pid : $(cat "$T/out")"

echo "--- messages du S9 et inconnus"
dis "deepsleep on" "tickle battery high" "ib on" "policy 12 big" "compile 12 on" "background" "rm -rf /"
for w in deepsleep tickle ib policy compile; do
	[ "$(nb "message ignore : $w (")" = 1 ] || { fail "$w : $(nb "message ignore : $w (")"; continue; }
done
pass "deepsleep, tickle, ib, policy, compile : ignorés, notés une fois"
dis "tickle battery none" "deepsleep off"; [ "$(nb "message ignore : tickle (")" = 1 ] && pass "pas répété" || fail "répété"
[ "$(nb "message ignore : rm (")" = 1 ] && pass "commande inconnue : ignorée" || fail "inconnue"
for i in $(seq 40); do printf 'mot%s x\n' "$i"; done | ecris; sleep 0.5
[ "$(nb "message ignore :")" -le 32 ] && pass "au plus 32 mots notés (tube ouvert à tous)" || fail "notés : $(nb "message ignore :")"
grep -qx mode=standard <<<"$(pub)" && pass "rien de tout cela ne change le mode" || fail "mode changé : $(pub)"
printf 'profile performance%0300d\nprofile powersave\n' 0 | ecris; sleep 0.5
grep -qx mode=economie <<<"$(pub)" && pass "ligne trop longue : jetée entière, la suivante lue" || fail "trop longue : $(pub) $(cat "$T/out")"
kill -0 "$PID" 2>/dev/null && pass "toujours en marche" || fail "arrêté"
arrete
ls "$T/run" | grep -q '\.new$' && fail "fichiers .new restants" || pass "aucun fichier .new laissé"

echo "--- usage et code"
bash "$E" > "$T/out" 2>&1; [ $? = 2 ] && has usage && pass "sans argument : usage, code 2" || fail "usage"
neuf; echo performance > "$T/m"; mkdir -p "$T/etat"; cp "$T/m" "$T/etat/mode"
[ "$(ZE_ETAT=$T/etat bash "$E" mode)" = performance ] && pass "« mode » : le mode gardé" || fail "mode"
bash -n "$E" && pass "syntaxe" || fail "syntaxe"
code=$(grep -v '^[[:space:]]*#' "$E")
! grep -qiE 'devmem|/dev/mem|i2c|/sys|zacpm|modprobe|rmmod' <<<"$code" && pass "aucun accès au matériel dans le code" || fail "accès au matériel"

echo "--- unité et layer.sh (controle_energie)"
for l in 'ExecStart=/usr/local/sbin/zenergie-b1lte run' 'PrivateDevices=yes' 'CapabilityBoundingSet=' 'PrivateNetwork=yes'; do
	grep -qxF "$l" "$U" || fail "unité : $l"
done
pass "unité : privée de périphériques, de capacités et de réseau"
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
grep -q '^controle_energie()' "$T/f.sh" || { echo "extraction ratée"; exit 1; }
# shellcheck disable=SC1090
. "$T/f.sh"
sed -n '/^# le mode d.énergie (lot 4, 2026-12-04, docs\/etudes\/etude-amont-integration.md$/,/^ln -sfT .*zenergie-b1lte.service"$/p' "$L" > "$T/bloc.sh"
[ "$(grep -c '' "$T/bloc.sh")" -ge 8 ] && grep -q '^chmod 755 ' "$T/bloc.sh" || { echo "bloc de layer.sh non trouvé"; exit 1; }
dans_R() { :; }
racine() {
	local R=$1
	mkdir -p "$R/usr/local/sbin" "$R/etc/systemd/system/multi-user.target.wants"
	install -m644 "$E" "$R/usr/local/sbin/zenergie-b1lte"
	install -m644 "$U" "$R/etc/systemd/system/zenergie-b1lte.service"
	# shellcheck disable=SC1090
	. "$T/bloc.sh"
}
attendu() {
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	[ "$r" = "$a" ] && pass "$d (accepté : $r)" || fail "$d (accepté : $r, attendu $a)"
}
racine "$T/r0"
attendu oui "racine posée comme layer.sh" controle_energie "$T/r0"
piege() { rm -rf "${T:?}/$1"; racine "$T/$1"; echo "$T/$1"; }
s=usr/local/sbin/zenergie-b1lte u=etc/systemd/system/zenergie-b1lte.service
p=$(piege m644); chmod 644 "$p/$s";                          attendu non "piège : non exécutable" controle_energie "$p"
p=$(piege lien); mv "$p/$s" "$p/etc/vrai"; ln -s /etc/vrai "$p/$s"; attendu non "piège : programme en lien" controle_energie "$p"
p=$(piege devmem); echo 'devmem 0x15900000' >> "$p/$s";      attendu non "piège : devmem" controle_energie "$p"
p=$(piege sys); echo 'echo 1 > /sys/x' >> "$p/$s";            attendu non "piège : écriture dans /sys" controle_energie "$p"
p=$(piege zacpm); echo 'zacpm-b1lte dvfs set big 2080' >> "$p/$s"; attendu non "piège : zacpm-b1lte" controle_energie "$p"
p=$(piege tube); sed -i 's#^CTL=.*#CTL=/tmp/ctl#' "$p/$s";    attendu non "piège : autre tube" controle_energie "$p"
p=$(piege devices); sed -i 's/^PrivateDevices=yes/PrivateDevices=no/' "$p/$u"; attendu non "piège : PrivateDevices=no" controle_energie "$p"
p=$(piege caps); sed -i 's/^CapabilityBoundingSet=$/CapabilityBoundingSet=CAP_SYS_RAWIO/' "$p/$u"; attendu non "piège : une capacité" controle_energie "$p"
p=$(piege caps2); echo 'CapabilityBoundingSet=CAP_SYS_ADMIN' >> "$p/$u"; attendu non "piège : seconde CapabilityBoundingSet" controle_energie "$p"
p=$(piege allow); echo 'DeviceAllow=/dev/mem rw' >> "$p/$u"; attendu non "piège : DeviceAllow" controle_energie "$p"
p=$(piege pre); echo 'ExecStartPre=/bin/true' >> "$p/$u";    attendu non "piège : ExecStartPre" controle_energie "$p"
p=$(piege unitlien); mv "$p/$u" "$p/etc/u"; ln -s /etc/u "$p/$u"; attendu non "piège : unité en lien" controle_energie "$p"
p=$(piege nonactive); rm "$p/etc/systemd/system/multi-user.target.wants/zenergie-b1lte.service"; attendu non "piège : non activé" controle_energie "$p"
p=$(piege etat); mkdir -p "$p/var/lib/zenergie-b1lte";      attendu non "piège : état dans l'image" controle_energie "$p"
p=$(piege perfd); mkdir -p "$p/usr/lib/systemd/system"; : > "$p/usr/lib/systemd/system/zrnperfd.service"; attendu non "piège : zrnperfd.service" controle_energie "$p"
p=$(piege perfdw); ln -s /x "$p/etc/systemd/system/multi-user.target.wants/zrnperfd.service"; attendu non "piège : zrnperfd activé" controle_energie "$p"

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
