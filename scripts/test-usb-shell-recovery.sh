#!/bin/bash
# test-usb-shell-recovery.sh : banc du shell par USB de la recovery (suite 4 du
# shell 11, décisions de x13alx du 2026-12-14 à 17 h 05). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14. Dans WSL, une
# minute environ (busybox arm64 par qemu).
#
#   bash scripts/test-usb-shell-recovery.sh [BUSYBOX]
#
# Le crochet /etc/zrecovery/usb-shell tourne sous le sh de la VRAIE busybox
# arm64 de la recovery, avec un PATH qui ne contient QUE ses applets (liens) et
# trois remplaçants enregistreurs : telnetd, pidof, killall (lancer un vrai
# telnetd ici ouvrirait un shell sur la machine). Une commande absente de
# cette busybox fait échouer le banc. zdata est un remplaçant dont on règle
# les codes.
#   a. textes : sh -n (busybox), applets employés présents
#   b. usage : code 2, rien appelé
#   c. on, off, etat : ouverture sur 172.16.42.1:23 seulement, une seule fois ;
#      fermeture ; échec de telnetd : code 1
#   d. demande : pas de témoin, rien ouvert ; témoin effacé PUIS ouvert ;
#      témoin qui ne s'efface pas : rien ouvert ; données anormales : rien
#   e. init : le telnet n'est plus ouvert quand le crochet existe, il l'est
#      sinon ; l'écran parti, le crochet rouvre le shell
#   f. zrecovery-ui.sh : « demande » avant zsysver, --usb-ouvert transmis
#   g. ztOS : zrecovery-installation (root, témoin, redémarrage vers la recovery)
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=$R/kernel/beyond1lte
BB=${1:-$HOME/src/b1-build-recovery/busybox-arm64}
T=$(mktemp -d) || exit 2
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }
[ -x "$BB" ] || { echo "busybox de la recovery absente : $BB" >&2; exit 2; }
H=$K/zrecovery-usb-shell.sh

# --- a. textes
"$BB" sh -n "$H" && "$BB" sh -n "$K/zrecovery-ui.sh" && "$BB" sh -n "$K/initramfs/init" && "$BB" sh -n "$K/zdata-b1lte.sh" &&
	ok "a sh -n (busybox de la recovery) : usb-shell, zrecovery-ui, init, zdata" || ko "a sh -n"
L=" $("$BB" --list | tr '\n' ' ') "
m=
for a in telnetd pidof killall sleep date echo setsid; do
	case $L in *" $a "*) ;; *) m="$m $a" ;; esac
done
[ -z "$m" ] && ok "a applets employés présents dans la busybox (telnetd pidof killall sleep date echo setsid)" || ko "a applets absents :$m"
case $L in *" nohup "*) ko "a nohup présent ? (relevé du shell 1 : absent)" ;; *) ok "a nohup absent, et non employé" ;; esac
grep -q 'nohup' "$H" && ko "a nohup dans le crochet" || ok "a le crochet n'emploie pas nohup"

# --- le PATH : les applets, et les remplaçants
P=$T/path; mkdir -p "$P" "$T/bin" "$T/run" "$T/st"
for a in $L; do [ "$a" = busybox ] || ln -s "$BB" "$P/$a"; done
rm -f "$P/telnetd" "$P/pidof" "$P/killall"
# telnetd : note ses arguments et « tourne » (fichier st/telnetd) ; échoue si st/telnetd.echec
printf '#!/bin/sh\necho "telnetd $*" >> %s/st/appels\n[ ! -e %s/st/telnetd.echec ] || exit 1\n: > %s/st/telnetd\n' "$T" "$T" "$T" > "$T/telnetd"
printf '#!/bin/sh\n[ "$1" = telnetd ] && [ -e %s/st/telnetd ] && { echo 4242; exit 0; }\nexit 1\n' "$T" > "$T/pidof"
printf '#!/bin/sh\necho "killall $*" >> %s/st/appels\n[ ! -e %s/st/killall.inefficace ] || exit 0\nrm -f %s/st/telnetd\n' "$T" "$T" "$T" > "$T/killall"
# zdata : st/zdata.etat et st/zdata.effacer donnent les codes ; efface st/temoin
printf '#!/bin/sh\necho "zdata $*" >> %s/st/appels\ncase $1 in\nusb-etat) [ -e %s/st/temoin ] || exit 5; exit $(cat %s/st/zdata.etat 2>/dev/null || echo 0) ;;\nusb-effacer) c=$(cat %s/st/zdata.effacer 2>/dev/null || echo 0); [ "$c" = 0 ] && rm -f %s/st/temoin; exit $c ;;\nesac\nexit 2\n' \
	"$T" "$T" "$T" "$T" "$T" > "$T/bin/zdata"
chmod 755 "$T/telnetd" "$T/pidof" "$T/killall" "$T/bin/zdata"
ln -s "$T/telnetd" "$P/telnetd"; ln -s "$T/pidof" "$P/pidof"; ln -s "$T/killall" "$P/killall"
neuf() { rm -rf -- "${T:?}/st" "${T:?}/run"; mkdir -p "$T/st" "$T/run"; }
# le sh de cette busybox lance ses applets avant le PATH : les remplaçants sont
# des fonctions, définies avant que le crochet soit lu (« . »), mêmes arguments
printf 'telnetd() { %s/telnetd "$@"; }\npidof() { %s/pidof "$@"; }\nkillall() { %s/killall "$@"; }\n' "$T" "$T" "$T" > "$T/fonctions"
crochet() {	# crochet MOTS… : CODE, A (appels)
	env -i PATH="$P" ZR_BIN="$T/bin" ZR_RUN="$T/run" H="$H" "$BB" sh -c '. "$0"; . "$H"' "$T/fonctions" "$@" > "$T/out" 2>&1
	CODE=$?
	A=$(cat "$T/st/appels" 2>/dev/null | tr '\n' ',')
}
ouvert() { [ -e "$T/st/telnetd" ]; }

# --- b. usage
for a in "" inconnu "on x" "demande 1" ON; do
	neuf; crochet $a
	[ $CODE = 2 ] && [ -z "$A" ] && ! ouvert && ok "b « $a » : usage, code 2, rien appelé" || ko "b « $a » : code $CODE, $A"
done

# --- c. on, off, etat
neuf; crochet etat; [ $CODE = 5 ] && grep -qx "USB ferme" "$T/out" && [ -z "$A" ] && ok "c etat au départ : fermé (code 5), rien appelé" || ko "c etat : $CODE"
crochet on
[ $CODE = 0 ] && ouvert && [ "$A" = "telnetd -l /bin/sh -p 23 -b 172.16.42.1," ] && grep -q '^== usb-shell on : code 0' "$T/run/zrecovery-travail.log" &&
	ok "c on : telnetd sur 172.16.42.1:23 seulement, journal" || ko "c on : $CODE, $A"
crochet on; [ $CODE = 0 ] && [ "$A" = "telnetd -l /bin/sh -p 23 -b 172.16.42.1," ] && ok "c on déjà ouvert : rien relancé" || ko "c on déjà ouvert : $A"
crochet etat; [ $CODE = 0 ] && grep -qx "USB ouvert" "$T/out" && ok "c etat : ouvert (code 0)" || ko "c etat ouvert : $CODE"
crochet off; [ $CODE = 0 ] && ! ouvert && case $A in *"killall telnetd,") true ;; *) false ;; esac && ok "c off : fermé (killall telnetd)" || ko "c off : $CODE, $A"
crochet off; [ $CODE = 0 ] && [ "$(echo "$A" | grep -o killall | wc -l)" = 1 ] && ok "c off déjà fermé : rien tué de plus" || ko "c off déjà fermé : $A"
neuf; : > "$T/st/telnetd.echec"; crochet on; [ $CODE = 1 ] && ! ouvert && ok "c telnetd en échec : code 1" || ko "c telnetd en échec : $CODE"
neuf; : > "$T/st/telnetd"; : > "$T/st/killall.inefficace"; crochet off
[ $CODE = 1 ] && case $A in *"killall -9 telnetd"*) true ;; *) false ;; esac && ok "c telnetd qui ne meurt pas : -9 tenté, puis code 1" || ko "c off résistant : $CODE, $A"

# --- d. demande
neuf; crochet demande
[ $CODE = 5 ] && ! ouvert && [ "$A" = "zdata usb-etat," ] && ok "d pas de demande de ztOS : rien ouvert, rien effacé (code 5)" || ko "d sans témoin : $CODE, $A"
neuf; : > "$T/st/temoin"; crochet demande
[ $CODE = 0 ] && ouvert && [ ! -e "$T/st/temoin" ] && [ "$A" = "zdata usb-etat,zdata usb-effacer,telnetd -l /bin/sh -p 23 -b 172.16.42.1," ] &&
	ok "d demande de ztOS : témoin effacé PUIS shell ouvert (code 0)" || ko "d demande : $CODE, $A"
crochet demande; [ $CODE = 5 ] && ok "d au démarrage suivant : plus de demande (lue une seule fois)" || ko "d deuxième lecture : $CODE"
neuf; : > "$T/st/temoin"; echo 1 > "$T/st/zdata.effacer"; crochet demande
[ $CODE = 1 ] && ! ouvert && [ -e "$T/st/temoin" ] && ok "d témoin qui ne s'efface pas : rien ouvert (code 1)" || ko "d effacement refusé : $CODE, $A"
for c in 1 3 6; do
	neuf; : > "$T/st/temoin"; echo $c > "$T/st/zdata.etat"; crochet demande
	[ $CODE = 5 ] && ! ouvert && [ "$A" = "zdata usb-etat," ] && ok "d zdata usb-etat code $c : rien ouvert, rien effacé" || ko "d usb-etat $c : $CODE, $A"
done

# --- e. init
awk '/^usb_up\(\) \{/,/^\}/' "$K/initramfs/init" > "$T/usb_up"
g=$(grep -n 'if \[ -e /etc/zrecovery/usb-shell \]' "$T/usb_up" | cut -d: -f1); t=$(grep -n 'telnetd -l /bin/sh -p 23' "$T/usb_up" | cut -d: -f1)
[ -n "$g" ] && [ -n "$t" ] && [ "$g" -lt "$t" ] && sed -n "${g},${t}p" "$T/usb_up" | grep -q 'return 0' &&
	[ "$(grep -c 'udhcpd /etc/udhcpd.conf' "$T/usb_up")" = 1 ] && [ "$(grep -n 'udhcpd /etc/udhcpd.conf' "$T/usb_up" | cut -d: -f1)" -lt "$g" ] &&
	ok "e init : réseau du câble monté, puis telnet laissé au crochet quand il existe ; sinon ouvert comme avant" || ko "e init usb_up"
awk '/^rescue\(\) \{/,/^\}/' "$K/initramfs/init" | grep -v '^[[:space:]]*#' | grep -q 'usb-shell' &&
	ko "e init : l'écran parti, rescue() ouvre le shell par USB sans demande (U5)" || ok "e init : l'écran parti, le shell par USB n'est pas ouvert sans demande de ztOS (U5)"

# --- f. zrecovery-ui.sh
u=$K/zrecovery-ui.sh
d=$(grep -n 'usb-shell demande' "$u" | cut -d: -f1 | head -n1); z=$(grep -n '^[[:space:]]*/bin/zsysver' "$u" | cut -d: -f1 | head -n1)
[ -n "$d" ] && [ -n "$z" ] && [ "$d" -lt "$z" ] && [ "$(grep -c 'exec /bin/zrecovery .*\$U' "$u")" = 3 ] && grep -q 'U=--usb-ouvert' "$u" &&
	ok "f zrecovery-ui : demande lue avant zsysver (rien d'autre monté), --usb-ouvert passé aux trois lancements" || ko "f zrecovery-ui"

# --- g. zrecovery-installation (ztOS)
Z=$R/devices/samsung-beyond1lte/overlay/usr/local/sbin/zrecovery-installation
bash -n "$Z" && ok "g zrecovery-installation : bash -n" || ko "g bash -n"
mkdir -p "$T/z/bin"; printf '#!/bin/sh\necho "systemctl $*" >> %s/z/appels\n' "$T" > "$T/z/bin/systemctl"
printf '#!/bin/sh\necho %s\n' 1000 > "$T/z/bin/id"; chmod 755 "$T/z/bin/"*
PATH=$T/z/bin:$PATH ZT_DONNEES=$T/z/d sh "$Z" > /dev/null 2>&1; c=$?
[ $c = 1 ] && [ ! -e "$T/z/d" ] && [ ! -e "$T/z/appels" ] && ok "g pas root : refus (code 1), rien posé, pas de redémarrage" || ko "g pas root : $c"
printf '#!/bin/sh\necho 0\n' > "$T/z/bin/id"
PATH=$T/z/bin:$PATH ZT_DONNEES=$T/z/d sh "$Z" --sec > /dev/null 2>&1; c=$?
[ $c = 0 ] && [ ! -e "$T/z/d" ] && [ ! -e "$T/z/appels" ] && ok "g --sec : rien posé, pas de redémarrage" || ko "g --sec : $c"
PATH=$T/z/bin:$PATH ZT_DONNEES=$T/z/d sh "$Z" > /dev/null 2>&1; c=$?
[ $c = 0 ] && [ -f "$T/z/d/recovery-usb.demande" ] && [ "$(cat "$T/z/appels")" = "systemctl reboot --reboot-argument=recovery" ] &&
	ok "g root : témoin recovery-usb.demande posé, puis redémarrage vers la recovery" || ko "g root : $c, $(cat "$T/z/appels" 2>/dev/null)"
rm -rf "${T:?}/z/d" "$T/z/appels"
printf '#!/bin/sh\necho "systemctl $*" >> %s/z/appels\nexit 1\n' "$T" > "$T/z/bin/systemctl"
PATH=$T/z/bin:$PATH ZT_DONNEES=$T/z/d sh "$Z" > /dev/null 2>&1; c=$?
[ $c = 1 ] && [ ! -e "$T/z/d/recovery-usb.demande" ] && [ -s "$T/z/appels" ] && ok "g redémarrage refusé : témoin retiré, code 1 (U7)" || ko "g redémarrage refusé : $c"
printf '#!/bin/sh\necho "systemctl $*" >> %s/z/appels\n' "$T" > "$T/z/bin/systemctl"
U=$R/devices/samsung-beyond1lte/overlay/etc/systemd/system/zrecovery-demande-efface.service
grep -qx 'ExecStart=/usr/bin/rm -f /var/lib/ztos/recovery-usb.demande' "$U" && grep -qx 'ConditionPathExists=/var/lib/ztos/recovery-usb.demande' "$U" &&
	grep -qx 'After=local-fs.target' "$U" && grep -qx 'WantedBy=sysinit.target' "$U" &&
	ok "g ztOS retire à chaque démarrage une demande restée sans suite (zrecovery-demande-efface.service, U7)" || ko "g unité de retrait"
rm -rf "${T:?}/z/d" "$T/z/appels"; mkdir -p "$T/z/ailleurs"; ln -s "$T/z/ailleurs" "$T/z/d"
PATH=$T/z/bin:$PATH ZT_DONNEES=$T/z/d sh "$Z" > /dev/null 2>&1; c=$?
[ $c = 1 ] && [ -z "$(ls -A "$T/z/ailleurs")" ] && [ ! -e "$T/z/appels" ] && ok "g dossier des témoins en lien : refus, rien posé, pas de redémarrage" || ko "g lien : $c"
[ "$(grep -o 'recovery-usb.demande' "$Z" | head -n1)" = "$(grep -o 'recovery-usb.demande' "$K/zdata-b1lte.sh" | head -n1)" ] &&
	ok "g même témoin des deux côtés (zdata, zrecovery-installation)" || ko "g noms de témoin différents"

# --- h. l'applicateur de build-boot (fichier du shell 1), sur une copie
A2=$R/scripts/fragment-usb-shell-applique.py
cp "$R/scripts/build-boot-b1lte.sh" "$T/bb.sh"
if python3 -I "$A2" "$T/bb.sh" "$K/zdata-b1lte.sh" && cp "$T/bb.sh" "$T/bb1.sh" && python3 -I "$A2" "$T/bb.sh" "$K/zdata-b1lte.sh" &&
	cmp -s "$T/bb.sh" "$T/bb1.sh" && bash -n "$T/bb.sh"; then
	ok "h applicateur : posé sur une copie de build-boot, idempotent, bash -n"
	[ "$(grep -cxF 'file /etc/zrecovery/usb-shell $B1LTE/zrecovery-usb-shell.sh 0755 0 0' "$T/bb.sh")" = 1 ] &&
		grep -q '"/etc/zrecovery/usb-shell $B1LTE/zrecovery-usb-shell.sh"; do' "$T/bb.sh" &&
		ok "h crochet dans l'initramfs du profil recovery, et compté par le contrôle" || ko "h ligne du crochet"
	# les deux lignes attendues par build-boot, rejouées contre le vrai zdata
	zd=$K/zdata-b1lte.sh
	eval "$(grep -E "^[[:space:]]*grep -qxF '(etat:1|\\*\\) echo \"usage : zdata)" "$T/bb.sh" | sed 's/ &&$//; s/^[[:space:]]*//' | sed 's/$/ || exit 9/' | sed '1s/^/( /; $s/$/ ) \&\& HZ=1/')"
	[ "${HZ:-}" = 1 ] && ok "h contrôle des modes de zdata dans build-boot : accepte le zdata à deux modes de plus" || ko "h contrôle des modes de zdata refuse"
	[ "$(diff "$R/scripts/build-boot-b1lte.sh" "$T/bb.sh" | grep -c '^<')" = 3 ] &&
		ok "h trois lignes remplacées (le contrôle de la liste, les modes et l'usage de zdata), une ajoutée" || ko "h lignes retirées : $(diff "$R/scripts/build-boot-b1lte.sh" "$T/bb.sh" | grep -c '^<')"
else
	ko "h applicateur"
fi

echo "test-usb-shell-recovery : $OK OK, $KO KO"
[ "$KO" = 0 ]
