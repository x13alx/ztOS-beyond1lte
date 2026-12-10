#!/bin/bash
# test-heure-b1lte : essai à vide de l'heure de ztOS 0.4.1 (décision de x13alx,
# 2026-11-26) : le script de NetworkManager 50-zb1lte-heure, qui relance
# systemd-timesyncd quand le réseau arrive, et son contrôle controle_heure de
# devices/samsung-beyond1lte/layer.sh. Sans root, sans réseau, sans téléphone.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -e bash scripts/test-heure-b1lte.sh
#
#   A le VRAI script, lancé comme le dispatcher le lance (interface, action,
#     CONNECTIVITY_STATE), avec de faux systemctl et systemd-run qui notent
#     leurs arguments : relance sur up (sauf usb0, lo, interface vide), avec
#     les deux relances différées (30 et 90 s, 2026-12-03), et sur
#     connectivity-change (sauf NONE) ; relance-differee : relance seulement
#     si timesyncd n'a pas encore synchronisé ; rien sur les autres actions ;
#   B controle_heure, extrait TEL QUEL de layer.sh, sur une racine posée
#     comme layer.sh (vrai bloc rejoué), puis sur des pièges ;
#   C layer.sh : le contrôle est appelé, avec arrêt (die) sur refus.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
L=$SRC/devices/samsung-beyond1lte/layer.sh
H=$SRC/devices/samsung-beyond1lte/overlay/etc/NetworkManager/dispatcher.d/50-zb1lte-heure
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d (accepté : $r)"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}

echo "== A. 50-zb1lte-heure lancé à vide"
attendu oui "syntaxe (dash -n)" dash -n "$H"
attendu oui "syntaxe (sh -n)" sh -n "$H"
mkdir -p "$T/bin"
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
echo "$*" >> "$ZH_LOG"
EOF
cat > "$T/bin/systemd-run" <<'EOF'
#!/bin/sh
echo "systemd-run $*" >> "$ZH_LOG"
[ -z "${ZH_RUN_KO:-}" ]
EOF
chmod 755 "$T/bin/systemctl" "$T/bin/systemd-run"
# copie du script, le fichier de synchronisation redirigé vers $T/sync
sed "s#^SYNC=/run/systemd/timesync/synchronized\$#SYNC=$T/sync#" "$H" > "$T/h.sh"
grep -q "^SYNC=$T/sync\$" "$T/h.sh" || { echo "SYNC non redirigé"; exit 1; }
# lance IFACE ACTION [CONNECTIVITY_STATE] : affiche ce que systemctl et
# systemd-run ont reçu
lance() {
	: > "$T/log"
	env -i PATH="$T/bin:/usr/bin:/bin" ZH_LOG="$T/log" ${ZH_RUN_KO:+ZH_RUN_KO=1} ${3:+CONNECTIVITY_STATE=$3} sh "$T/h.sh" "$1" "$2"
	cat "$T/log"
}
R='--no-block try-restart systemd-timesyncd.service'
S=/etc/NetworkManager/dispatcher.d/50-zb1lte-heure
D30="systemd-run --quiet --no-block --collect --unit=zb1lte-heure-30 --on-active=30 --timer-property=RemainAfterElapsed=no $S - relance-differee"
D90="systemd-run --quiet --no-block --collect --unit=zb1lte-heure-90 --on-active=90 --timer-property=RemainAfterElapsed=no $S - relance-differee"
UP="$D30
$D90
$R"
v() {	# v DESCRIPTION ATTENDU IFACE ACTION [ETAT]
	local d=$1 e=$2; shift 2
	attendu oui "$d" test "$(lance "$@")" = "$e"
}
rm -f "$T/sync"
v "up wlp1s0 : relances à 30 et 90 s programmées, puis relance" "$UP" wlp1s0 up
v "up wlan0 : idem" "$UP" wlan0 up
v "up rmnet0 (données mobiles, plus tard) : idem" "$UP" rmnet0 up
: > "$T/sync"
v "up wlp1s0 déjà synchronisé : idem (les relances différées décideront)" "$UP" wlp1s0 up
rm -f "$T/sync"
ZH_RUN_KO=1
v "up wlp1s0, systemd-run refuse (minuterie déjà en attente) : relance quand même" "$UP" wlp1s0 up
unset ZH_RUN_KO
v "relance-differee, pas encore synchronisé : relance" "$R" - relance-differee
: > "$T/sync"
v "relance-differee, déjà synchronisé : rien" "" - relance-differee
rm -f "$T/sync"
attendu oui "le chemin rappelé par systemd-run est celui de l'image" \
	grep -qx "SELF=$S" "$H"
attendu oui "chemin de synchronisation de timesyncd" \
	grep -qx 'SYNC=/run/systemd/timesync/synchronized' "$H"
v "up usb0 (liaison au PC) : rien" "" usb0 up
v "up lo : rien" "" lo up
v "up sans interface : rien" "" "" up
v "connectivity-change FULL : relance" "$R" "" connectivity-change FULL
v "connectivity-change LIMITED : relance" "$R" "" connectivity-change LIMITED
v "connectivity-change PORTAL : relance" "$R" "" connectivity-change PORTAL
v "connectivity-change sans état : relance" "$R" "" connectivity-change
v "connectivity-change NONE : rien" "" "" connectivity-change NONE
for a in down pre-up pre-down dhcp4-change dhcp6-change vpn-up hostname reapply; do
	v "$a wlp1s0 : rien" "" wlp1s0 "$a"
done
attendu oui "une seule commande systemctl, try-restart (rien si timesyncd ne tourne pas)" \
	test "$(grep -v '^[[:space:]]*#' "$H" | grep -c systemctl)" = 1

echo "== B. controle_heure"
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
grep -q '^controle_heure()' "$T/f.sh" || { echo "extraction ratée"; exit 1; }
# shellcheck disable=SC1091
. "$T/f.sh"
# la racine posée comme layer.sh : la surcouche (mode 644 partout), puis le
# VRAI bloc de layer.sh qui pose le script et l'alias du dispatcher
sed -n '/^# l.heure (ztOS 0.4.1, décision de x13alx, 2026-11-26) : 50-zb1lte-heure, posé$/,/^ln -sfT .*nm-dispatcher.service"$/p' "$L" > "$T/bloc.sh"
[ "$(grep -c '' "$T/bloc.sh")" -ge 5 ] && grep -q '^chmod 755 ' "$T/bloc.sh" || { echo "bloc de layer.sh non trouvé"; exit 1; }
dans_R() { :; }
racine() {	# racine DOSSIER : fausse racine posée comme layer.sh
	local R=$1
	mkdir -p "$R/etc/NetworkManager/dispatcher.d" "$R/etc/systemd/system"
	install -m644 "$H" "$R/etc/NetworkManager/dispatcher.d/50-zb1lte-heure"
	# shellcheck disable=SC1091
	. "$T/bloc.sh"
}
racine "$T/r0"
attendu oui "racine posée comme layer.sh" controle_heure "$T/r0"
attendu oui "racine posée deux fois (lien déjà là)" bash -c '. "$1"; dans_R() { :; }; R=$2; . "$3"; controle_heure "$2"' _ "$T/f.sh" "$T/r0" "$T/bloc.sh"
f=etc/NetworkManager/dispatcher.d/50-zb1lte-heure
piege() {	# piege NOM : nouvelle racine, à modifier ensuite
	rm -rf "${T:?}/$1"; racine "$T/$1"; echo "$T/$1"
}
p=$(piege mode644); chmod 644 "$p/$f"
attendu non "piège : 644 (le dispatcher l'ignore)" controle_heure "$p"
p=$(piege mode775); chmod 775 "$p/$f"
attendu non "piège : 775 (inscriptible par le groupe, refusé par le dispatcher)" controle_heure "$p"
p=$(piege lien); mv "$p/$f" "$p/etc/vrai"; ln -s /etc/vrai "$p/$f"
attendu non "piège : un lien" controle_heure "$p"
p=$(piege absent); rm -f "$p/$f"
attendu non "piège : script absent" controle_heure "$p"
p=$(piege alias); rm -f "$p/etc/systemd/system/dbus-org.freedesktop.nm-dispatcher.service"
attendu non "piège : dispatcher sans alias D-Bus" controle_heure "$p"
p=$(piege aliasfaux); ln -sfT /dev/null "$p/etc/systemd/system/dbus-org.freedesktop.nm-dispatcher.service"
attendu non "piège : alias masqué (/dev/null)" controle_heure "$p"
p=$(piege restart); sed -i 's/try-restart/restart/' "$p/$f"
attendu non "piège : restart au lieu de try-restart" controle_heure "$p"
p=$(piege deux); echo 'systemctl stop NetworkManager' >> "$p/$f"
attendu non "piège : une autre commande systemctl" controle_heure "$p"
p=$(piege sansup); sed -i 's/^up)$/upx)/' "$p/$f"
attendu non "piège : action up retirée" controle_heure "$p"
p=$(piege sansusb0); sed -i 's/usb0 | //' "$p/$f"
attendu non "piège : usb0 plus écarté" controle_heure "$p"
p=$(piege commentaire); sed -i 's/^exec systemctl/# exec systemctl/' "$p/$f"
attendu non "piège : la relance en commentaire seulement" controle_heure "$p"
p=$(piege bash); sed -i '1s|.*|#!/bin/bash|' "$p/$f"
attendu non "piège : autre interpréteur" controle_heure "$p"
p=$(piege sansdiff); sed -i '/systemd-run/,/relance-differee > /d' "$p/$f"
attendu non "piège : relances différées retirées" controle_heure "$p"
p=$(piege remain); sed -i 's/ --timer-property=RemainAfterElapsed=no//' "$p/$f"
attendu non "piège : minuteries gardées après usage (plus de relance différée au « up » suivant)" controle_heure "$p"
p=$(piege sanscond); sed -i 's/^	\[ ! -e "\$SYNC" \] || exit 0 ;;$/	;;/' "$p/$f"
attendu non "piège : relance différée même après synchronisation" controle_heure "$p"
p=$(piege deuxrun); echo 'systemd-run reboot' >> "$p/$f"
attendu non "piège : un autre systemd-run" controle_heure "$p"

echo "== C. layer.sh"
attendu oui "controle_heure appelé, arrêt sur refus" \
	bash -c 'grep -qx "controle_heure \"\$R\" ||" "$1" && grep -A1 -x "controle_heure \"\$R\" ||" "$1" | grep -q "^	die \"heure : "' _ "$L"
attendu oui "layer.sh : syntaxe" bash -n "$L"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
