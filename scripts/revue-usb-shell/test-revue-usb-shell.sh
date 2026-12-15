#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6
#
# test-revue-usb-shell : banc de la revue, par le shell 13, du shell par USB
# de la recovery (shell 11, suite 4 ; suite 6 du shell 13). Règle relue : un
# PC branché sans demande de ztOS n'obtient AUCUN shell ; installer-depuis-pc
# marche sans geste de x13alx après « zrecovery-installation ».
# Fait tourner les VRAIS fichiers du shell 11, sans les modifier (des copies
# dont seuls les chemins absolus /etc, /bin, /run sont redirigés vers un bac
# à sable) : kernel/beyond1lte/zrecovery-usb-shell.sh, zrecovery-ui.sh, les
# fonctions rescue() d'initramfs/init, overlay/.../zrecovery-installation.
# Côté recovery, le PATH ne contient QUE les commandes de la busybox de la
# recovery (../revue-installer/applets-recovery.txt) ; telnetd, pidof et
# killall y sont remplacés par des faux qui notent ce qu'on leur demande.
#
#   bash scripts/revue-usb-shell/test-revue-usb-shell.sh DOSSIER
# DOSSIER : une copie de la branche relue (git archive). Code 0 : aucun DEFAUT.
set -u
R=${1:?usage : test-revue-usb-shell.sh DOSSIER}
R=$(cd "$R" && pwd) || exit 2
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
APPLETS=$ICI/../revue-installer/applets-recovery.txt
HOOK=$R/kernel/beyond1lte/zrecovery-usb-shell.sh
UI=$R/kernel/beyond1lte/zrecovery-ui.sh
INIT=$R/kernel/beyond1lte/initramfs/init
INST=$R/devices/samsung-beyond1lte/overlay/usr/local/sbin/zrecovery-installation
for f in "$APPLETS" "$HOOK" "$UI" "$INIT" "$INST"; do [ -f "$f" ] || { echo "absent : $f"; exit 2; }; done
TOP=$(mktemp -d)
trap 'rm -rf "${TOP:?}"' EXIT
HPATH=$PATH
nd=0 nc=0
conforme() { nc=$((nc + 1)); echo "CONFORME $*"; }
defaut() { nd=$((nd + 1)); echo "DEFAUT $*"; }

# bac : la recovery factice ; pose SB
bac() {
	SB=$TOP/$1
	mkdir -p "$SB/run" "$SB/bin" "$SB/rbin" "$SB/etc/zrecovery" "$SB/etc/zboot"
	: > "$SB/trace"
	while read -r a; do
		case $a in telnetd|pidof|killall) continue ;; esac
		p=$(PATH=$HPATH command -v "$a" 2>/dev/null) && [ "${p#/}" != "$p" ] && ln -s "$p" "$SB/rbin/$a"
	done < "$APPLETS"
	# telnetd : un fichier « ouvert » tient lieu du démon ; pidof et killall le lisent
	cat > "$SB/rbin/telnetd" <<EOF
#!/bin/sh
echo "telnetd \$*" >> "$SB/trace"; : > "$SB/run/telnetd.vif"
EOF
	cat > "$SB/rbin/pidof" <<EOF
#!/bin/sh
[ "\$1" = telnetd ] && [ -e "$SB/run/telnetd.vif" ] && { echo 4242; exit 0; }; exit 1
EOF
	cat > "$SB/rbin/killall" <<EOF
#!/bin/sh
echo "killall \$*" >> "$SB/trace"; rm -f "$SB/run/telnetd.vif"
EOF
	# zdata : ZD_ETAT (usb-etat), ZD_EFF (usb-effacer)
	cat > "$SB/bin/zdata" <<EOF
#!/bin/sh
echo "zdata \$*" >> "$SB/trace"
case "\$1" in usb-etat) exit \${ZD_ETAT:-5} ;; usb-effacer) exit \${ZD_EFF:-0} ;; esac; exit 0
EOF
	for z in zufs zsysver; do
		printf '#!/bin/sh\necho "%s $*" >> "%s/trace"; exit ${ZS:-0}\n' "$z" "$SB" > "$SB/bin/$z"
	done
	printf '#!/bin/sh\necho "zrecovery $*" >> "%s/trace"; exit ${ZRC:-0}\n' "$SB" > "$SB/bin/zrecovery"
	chmod +x "$SB/rbin/telnetd" "$SB/rbin/pidof" "$SB/rbin/killall" "$SB/bin/"*
	# le crochet, à sa place
	cp "$HOOK" "$SB/etc/zrecovery/usb-shell"; chmod +x "$SB/etc/zrecovery/usb-shell"
}
redirige() {	# copie d'un fichier du shell 11, chemins absolus vers le bac
	sed -e "s#/etc/zrecovery/#$SB/etc/zrecovery/#g" -e "s#/etc/zboot/#$SB/etc/zboot/#g" \
		-e "s#/bin/z#$SB/bin/z#g" -e "s#/run/#$SB/run/#g" "$1"
}
# le shell de la recovery : PATH limité à la busybox ; une commande introuvable
# est notée dans $TOP/introuvables, même si le script jette sa sortie d'erreur
: > "$TOP/introuvables"
rsh() { env PATH="$SB/rbin" ZR_BIN="$SB/bin" ZR_RUN="$SB/run" ZD_ETAT="${ZD_ETAT:-5}" ZD_EFF="${ZD_EFF:-0}" ZS="${ZS:-0}" ZRC="${ZRC:-0}" \
	NCERR="$TOP/introuvables" /bin/bash --posix -c 'command_not_found_handle() { echo "$1" >> "$NCERR"; return 127; }; . "$@"' _ "$@"; }
ouvert() { grep -q "^telnetd" "$SB/trace"; }

echo "== U1 : sans demande de ztOS, « usb-shell demande » n'ouvre rien"
bad=
for e in 5 1 2 3 6 7 9; do
	bac u1-$e
	ZD_ETAT=$e rsh "$SB/etc/zrecovery/usb-shell" demande > /dev/null 2>&1; c=$?
	! ouvert && ! grep -q usb-effacer "$SB/trace" && [ $c != 0 ] || bad="$bad [usb-etat $e : code $c, $(tr '\n' ';' < "$SB/trace")]"
done
[ -z "$bad" ] && conforme "U1 : usb-etat 5, 1, 2, 3, 6, 7, 9 : jamais ouvert, témoin jamais touché" || defaut "U1 :$bad"

echo "== U2 : demande présente, témoin qui ne s'efface pas : rien ouvert"
bad=
for f in 1 3 6 2; do
	bac u2-$f
	ZD_ETAT=0 ZD_EFF=$f rsh "$SB/etc/zrecovery/usb-shell" demande > /dev/null 2>&1; c=$?
	! ouvert && [ $c = 1 ] || bad="$bad [usb-effacer $f : code $c]"
done
[ -z "$bad" ] && conforme "U2 : usb-effacer en échec (1, 3, 6, 2) : rien ouvert, code 1" || defaut "U2 :$bad"

echo "== U3 : demande présente : témoin effacé PUIS shell ouvert, sur 172.16.42.1 seulement"
bac u3
ZD_ETAT=0 rsh "$SB/etc/zrecovery/usb-shell" demande > /dev/null 2>&1; c=$?
o=$(grep -n -E "usb-effacer|^telnetd" "$SB/trace" | tr '\n' ';')
if [ $c = 0 ] && grep -q -E "^2:zdata usb-effacer;3:telnetd .*-b 172\.16\.42\.1" <<<"$o"; then
	conforme "U3 : ordre effacer puis ouvrir ; telnetd lié à 172.16.42.1 ($o)"
else
	defaut "U3 : code $c ; $o"
fi

echo "== U4 : zrecovery-ui.sh : l'écran ne dit « ouvert » que si le crochet a ouvert"
bad=
for e in 0 5 1; do
	bac u4-$e
	redirige "$UI" > "$SB/ui.sh"
	ZD_ETAT=$e rsh "$SB/ui.sh" > /dev/null 2>&1
	z=$(grep "^zrecovery" "$SB/trace")
	if [ $e = 0 ]; then
		ouvert && grep -q -- "--usb-ouvert" <<<"$z" || bad="$bad [etat 0 : $z]"
	else
		! ouvert && ! grep -q -- "--usb-ouvert" <<<"$z" || bad="$bad [etat $e : $z]"
	fi
done
[ -z "$bad" ] && conforme "U4 : --usb-ouvert seulement après une ouverture réelle ; sans demande, ni shell ni drapeau" || defaut "U4 :$bad"

echo "== U5 : init : un PC branché, l'écran de la recovery s'arrête (sans demande de ztOS)"
bac u5
# rescue() d'init, tel quel ; usb_up (configfs) remplacé : il n'ouvre rien
# quand le crochet existe (l.161-168 de la branche) ; la boucle finale de
# rescue (setsid … tty0) sort du banc
{
	echo 'log() { echo "log $*" >> "'"$SB"'/trace"; }'
	echo 'usb_up() { :; }'
	echo 'LOG=/dev/null'
	echo 'setsid() { exit 0; }'
	sed -n '/^rescue() {/,/^}/p' "$INIT" | redirige /dev/stdin
	echo 'rescue "essai du banc"'
} > "$SB/init-rescue.sh"
printf '#!/bin/sh\necho "rescue-ui (ecran arrete)" >> "%s/trace"\nexit 1\n' "$SB" > "$SB/etc/zboot/rescue-ui"
chmod +x "$SB/etc/zboot/rescue-ui"
ZD_ETAT=5 rsh "$SB/init-rescue.sh" > /dev/null 2>&1
if ouvert; then
	defaut "U5 : l'écran de la recovery s'arrête (rescue-ui rend 1 : panel_open en échec, plantage) : init lance « usb-shell on » et OUVRE le shell root sur le câble, sans demande de ztOS ($(tr '\n' ';' < "$SB/trace"))"
else
	conforme "U5 : écran arrêté : rien ouvert"
fi

echo "== U6 : zrecovery-installation (ztOS) : témoin posé seulement par root, jamais sans redémarrage"
I=$TOP/u6; mkdir -p "$I/path" "$I/d"; : > "$I/trace"
printf '#!/bin/sh\necho ${ID:-0}\n' > "$I/path/id"
printf '#!/bin/sh\necho "systemctl $*" >> "%s/trace"; exit ${SC:-0}\n' "$I" > "$I/path/systemctl"
chmod +x "$I/path/"*
zi() { env PATH="$I/path:$HPATH" ZT_DONNEES="$I/d" ID="${ID:-0}" SC="${SC:-0}" sh "$INST" "$@" > /dev/null 2>&1; }
bad=
ID=1000 zi; c=$?; [ $c = 1 ] && [ ! -e "$I/d/recovery-usb.demande" ] || bad="$bad [non root : code $c]"
zi --sec; c=$?; [ $c = 0 ] && [ ! -e "$I/d/recovery-usb.demande" ] || bad="$bad [--sec : code $c]"
zi x; c=$?; [ $c = 2 ] || bad="$bad [mot inconnu : code $c]"
ln -s /tmp "$I/lien"; ZT_DONNEES=$I/lien env PATH="$I/path:$HPATH" sh "$INST" > /dev/null 2>&1; c=$?
[ $c = 1 ] || bad="$bad [dossier lien : code $c]"
[ -z "$bad" ] && conforme "U6 : non root, --sec, mot inconnu, dossier lien : refusés, rien posé" || defaut "U6 :$bad"

echo "== U7 : le témoin d'une demande qui n'a pas abouti reste dans les données"
: > "$I/trace"; rm -f "$I/d/recovery-usb.demande"
SC=1 zi; c=$?
if [ -e "$I/d/recovery-usb.demande" ]; then
	defaut "U7 : « systemctl reboot --reboot-argument=recovery » en échec (code $c) : le témoin RESTE ; rien ne le retire au démarrage suivant de ztOS, et le prochain passage en recovery, des jours plus tard, ouvrira le shell root à tout PC branché"
else
	conforme "U7 : redémarrage en échec : témoin retiré"
fi

echo "== U7b : l'unité de ztOS qui retire le témoin est-elle activée ?"
U=$R/devices/samsung-beyond1lte/overlay/etc/systemd/system/zrecovery-demande-efface.service
if [ ! -f "$U" ]; then
	echo "(pas d'unité zrecovery-demande-efface.service dans cette branche : sans objet)"
elif find "$R/devices/samsung-beyond1lte/overlay" -path '*.wants/zrecovery-demande-efface.service' 2>/dev/null | grep -q . ||
	grep -r -q -E "wants/zrecovery-demande-efface\.service|enable[^#]*zrecovery-demande-efface" "$R/devices/samsung-beyond1lte/layer.sh" "$R/devices/samsung-beyond1lte/couche.d" 2>/dev/null; then
	conforme "U7b : zrecovery-demande-efface.service activée (lien .wants dans l'overlay, layer.sh ou couche.d)"
else
	defaut "U7b : zrecovery-demande-efface.service est copiée par l'overlay mais JAMAIS activée : aucun lien sysinit.target.wants (layer.sh lie chaque unité à la main, l.201-237) ; elle ne tournera pas et U7 reste ouvert côté ztOS"
fi

echo "== U8 : commandes : seulement celles de la busybox de la recovery"
bac u8
for m in on etat off; do rsh "$SB/etc/zrecovery/usb-shell" $m > /dev/null 2>&1; done
o=$(grep -c "^telnetd" "$SB/trace"); k=$(grep -c "^killall" "$SB/trace")
if [ -s "$TOP/introuvables" ]; then
	defaut "U8 : commandes absentes de la busybox de la recovery : $(sort -u "$TOP/introuvables" | tr '\n' ' ')"
elif [ "$o" = 1 ] && [ "$k" -ge 1 ]; then
	conforme "U8 : on, etat, off joués, et tous les cas U1 à U5 : aucune commande introuvable dans la busybox ($(wc -l < "$APPLETS") commandes ; telnetd $o fois, killall $k fois)"
else
	defaut "U8 : on/off : telnetd $o, killall $k"
fi

echo "== $nc CONFORME, $nd DEFAUT"
[ "$nd" = 0 ]
