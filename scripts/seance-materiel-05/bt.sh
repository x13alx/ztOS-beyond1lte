#!/bin/bash
# bt.sh : le Bluetooth du BCM4375 en un coup par bloc (séance matériel de la 0.5).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06,
# branche materiel-05. Plan : docs/seances/seance-materiel-05.md ; marches et
# attendus : docs/procedures/procedure-bluetooth.md et docs/etudes/etude-bluetooth.md (elles
# font foi en cas d'écart).
#
# DÉPASSÉ depuis la 0.5.2 (2026-12-12, branche 052-bluetooth,
# docs/versions/052-bluetooth.md) : zbt-b1lte n'écrit plus rien dans le
# matériel et n'a plus de mode capture ni de btattach ; ce script ne sert plus
# qu'avec un BOOT et une image 0.5 ou 0.5.1. Avec la 0.5.2 : « zbt-b1lte lire »
# et la liste d'essais du document de version.
#
# Sur le téléphone, utilisateur ordinaire (sudo demandé au début) :
#   bash bt.sh horloge [LECTURES]   BOOT normal : l'horloge de UART_BT seulement
#                        (CMU, LECTURE SEULE ; LECTURES : lectures-h2a.sh) ;
#                        BT_UART_HZ -> ~/bt-horloge.txt. Remplace « lire » : la
#                        simulation veut les modules, absents du BOOT normal
#                        (constat et décision de x13alx, 2026-12-07)
#   bash bt.sh essai     sur le BOOT d'essai BT=1, modules dans /tmp/essai-bt
#                        (voie W) : B2 (lecture), pose des 6 modules dans la
#                        racine + depmod (ÉCRITURE), B0 (simulation) et B1
#                        (zbt-b1lte lire, LECTURE), puis bt.on (B3, ÉCRITURE)
#                        -> ~/bt-essai.txt ; ensuite : sudo reboot
#   bash bt.sh verifier  après ce redémarrage : B4 (lecture) ; B6, la radio,
#                        seulement si x13alx répond oui (elle émet)
#                        -> ~/bt-verifier.txt
#   bash bt.sh diag [LECTURES]   après « essai » et le redémarrage, à la place
#                        de « verifier » quand la puce ne répond pas : état des
#                        broches, de l'USI et de l'UART (LECTURE SEULE)
#                        -> ~/bt-diag.txt
#   bash bt.sh retour    B7 : bt.on retiré, les 6 modules retirés, depmod
#                        (ÉCRITURE) -> ~/bt-retour.txt ; ensuite : Odin du
#                        BOOT normal
#
# Règle 11 : chaque écriture est précédée de sa liste et attend « oui »
# tapé par x13alx. Au premier écart : ligne « ARRET … », rien d'autre n'est fait.
# Règle 3 : toute la sortie passe par un masque des adresses (xx:xx:…) ; B6
# ne donne qu'un NOMBRE d'appareils, ni nom ni adresse.
# Le fichier se termine TOUJOURS par la ligne FIN ; sans elle, le script
# n'est pas allé au bout (téléphone figé, Ctrl+C). B1 peut figer le
# téléphone (étude, section 3) : appui long, rien n'a été écrit.

Z=/etc/ztos
MODS_BT="bluetooth.ko btbcm.ko ecc.ko ecdh_generic.ko hci_uart.ko kpp.ko"
ESSAI=/tmp/essai-bt
ETAPE=${1:-}
case $ETAPE in horloge|essai|verifier|diag|retour) ;; *) echo "usage : bash bt.sh horloge | essai | verifier | diag | retour" >&2; exit 2 ;; esac
SORTIE=$HOME/bt-$ETAPE.txt
ARRETS=0
KREL=$(uname -r)
EXTRA=/usr/lib/modules/$KREL/extra

sudo -v || { echo "sudo refusé : rien n'est fait" >&2; exit 2; }
# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(setsid sed -u -E 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g' | setsid tee "$SORTIE") 2>&1

# CONFORME seulement si la dernière ligne utile est atteinte (FINI=1) ; un
# signal ou une sortie avant : INTERROMPU (2026-12-11, son-releve noté
# conforme après un Ctrl+C)
FINI=0 SIGNAL=''
fin() {
	local rc=$? r
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL"; r=INTERROMPU
	elif [ "$ARRETS" != 0 ]; then r=ARRET
	elif [ "$FINI" = 1 ]; then r=CONFORME
	else echo "interrompu : sortie avant la fin (code $rc)"; r=INTERROMPU; fi
	echo "== resultat : $r"
	echo FIN
	sync
}
trap fin EXIT
trap 'SIGNAL=INT; exit 130' INT
trap 'SIGNAL=TERM; exit 143' TERM
trap 'SIGNAL=HUP; exit 129' HUP
section() { echo; echo "== $*"; sync; }
stop() { echo "ARRET $*"; ARRETS=1; exit 1; }
demande() {	# demande "texte" : 0 si x13alx tape oui
	echo "== ACCORD DEMANDE : $*"
	printf '\nTaper oui pour faire cette ecriture (autre chose : non) : ' > /dev/tty
	local r
	read -r r < /dev/tty
	echo "reponse : $r"
	# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
	case $r in oui | non | '') ;; *) printf 'Ni oui ni non. Taper oui ou non : ' > /dev/tty; read -r r < /dev/tty; echo "reponse (2e) : $r" ;; esac
	[ "$r" = oui ]
}
accord() { demande "$@" || stop "accord non donne : rien n'est ecrit"; }
etat() { ETAT=$(sudo zbt-b1lte etat 2>&1); echo "$ETAT"; }
a() { grep -qx -- "$1" <<<"$ETAT" || stop "zbt-b1lte etat : « $1 » attendu"; }
val() { sed -n "s/^$1 : 0x[0-9a-f]* = \(0x[0-9a-f]*\)$/\1/p" <<<"$LU" | head -n 1; }	# val « libellé » (sortie de lire)
porte() { local v; v=$(val "$1"); [ -n "$v" ] && { [ $(((v >> 20) & 1)) = 0 ] || [ $(((v >> 21) & 1)) = 1 ]; }; }

section "bt.sh $ETAPE : $(date '+%F %T')"
uname -v
grep '^VERSION=' /etc/os-release
echo "noyau : $KREL"
echo "fichiers : $(ls $Z/bt.* 2>/dev/null | tr '\n' ' ')"
command -v zbt-b1lte >/dev/null || stop "zbt-b1lte absent de l'image"
grep -q 'zboot\.bt=' /proc/cmdline && stop "zboot.bt sur la ligne de commande"

# BOOT d'essai unique : la séance de ce démarrage (seance.sh) ; retour : défait
# seulement
# >>> bt-reprise
# Reprise d'un essai arrêté après la pose (2026-12-07 : le lien BCM.hcd, resté
# du mode réel, arrêtait B0 ; les modules, déjà posés, arrêtaient l'essai suivant).
# hcd_reste DOSSIER : 0 si BCM.hcd est absent ; 2 si ce n'est qu'un lien vers un
# des bcm4375B1_*.hcd du dossier (posé par zbt-b1lte en mode réel) ; 1 sinon
hcd_reste() {
	local f=$1/BCM.hcd c
	[ -e "$f" ] || [ -L "$f" ] || return 0
	[ -L "$f" ] || return 1
	c=$(readlink "$f"); c=${c##*/}
	case $c in bcm4375B1_*.hcd) [ -f "$1/$c" ] && return 2 ;; esac
	return 1
}
# poses EXTRA SUMS MODULES... : affiche 0 (aucun module posé) ou 6 (tous, aux
# empreintes de SUMS) ; code 1 si la pose est partielle ou d'autres fichiers
poses() {
	local e=$1 s=$2 n=0 m; shift 2
	for m; do [ ! -e "$e/$m" ] || n=$((n + 1)); done
	[ $n != 0 ] || { echo 0; return 0; }
	[ $n = $# ] && (cd "$e" && grep '\.ko$' "$s" | sha256sum -c --quiet) >/dev/null 2>&1 || return 1
	echo $n
}
# zbt_pose NEUF INSTALLE GARDE : pose le zbt-b1lte corrigé (USI_OPTION, accord de
# x13alx du 2026-12-07) à la place de celui de l'image, gardé dans GARDE avec son
# empreinte. Affiche « deja » (rien à faire), « pose », ou une raison ; code 1 si
# rien n'est sûr. N'écrit que par « sudo install ».
zbt_pose() {
	local n=$1 i=$2 g=$3 hn hi
	hn=$(sha256sum < "$n" | cut -d' ' -f1); hi=$(sha256sum < "$i" | cut -d' ' -f1)
	[ ${#hn} = 64 ] && [ ${#hi} = 64 ] || { echo "empreinte illisible"; return 1; }
	[ "$hn" != "$hi" ] || { echo deja; return 0; }
	# un ancien déjà gardé : l'installé n'est ni lui ni le corrigé, on ne touche à rien
	[ ! -e "$g/zbt-b1lte" ] || { echo "un zbt-b1lte est deja garde dans $g, et l'installe n'est pas le corrige"; return 1; }
	mkdir -p "$g" && cp -p "$i" "$g/zbt-b1lte" && (cd "$g" && sha256sum zbt-b1lte > SHA256SUMS && sha256sum -c --quiet SHA256SUMS) ||
		{ echo "l'ancien n'a pas pu etre garde"; return 1; }
	sudo install -m 0755 -o root -g root "$n" "$i" && [ "$(sha256sum < "$i" | cut -d' ' -f1)" = "$hn" ] ||
		{ echo "pose non confirmee"; return 1; }
	echo pose
}
# zbt_remet INSTALLE GARDE : remet l'ancien, relu à son empreinte ; « rien »,
# « remis », ou une raison (code 1)
zbt_remet() {
	local i=$1 g=$2 h
	[ -e "$g/zbt-b1lte" ] || { echo rien; return 0; }
	(cd "$g" && sha256sum -c --quiet SHA256SUMS) >/dev/null 2>&1 || { echo "l'ancien garde dans $g n'a plus son empreinte : rien n'est remis"; return 1; }
	h=$(sha256sum < "$g/zbt-b1lte" | cut -d' ' -f1)
	sudo install -m 0755 -o root -g root "$g/zbt-b1lte" "$i" && [ "$(sha256sum < "$i" | cut -d' ' -f1)" = "$h" ] ||
		{ echo "remise non confirmee"; return 1; }
	rm -f "$g/zbt-b1lte" "$g/SHA256SUMS"; rmdir "$g" 2>/dev/null
	echo remis
}
# <<< bt-reprise
ZBT=/usr/local/sbin/zbt-b1lte
ZBT_NEUF=$(dirname "$0")/zbt-b1lte
ZBT_GARDE=$HOME/bt-zbt-ancien
GARDE=/var/lib/zbt-b1lte

case $ETAPE in essai|verifier|diag)
	if grep -qw 'zboot\.essai=051' /proc/cmdline; then sh /usr/local/sbin/zseance-b1lte prendre bt || stop "seance bt refusee"; fi ;;
esac

case $ETAPE in
horloge)
	section "horloge de UART_BT (CMU seulement, LECTURE SEULE)"
	# shellcheck disable=SC1090
	. "${2:-$HOME/seance-auto/capteurs/lectures-h2a.sh}" || stop "lectures-h2a.sh illisible"
	# peric1_ip, usi_horloge : mêmes champs pour UART_BT (SAM cmucal-sfr.c
	# l.307, 482, 1719, 1758, 3310, 3773) ; l'UART lui-même n'est pas touché
	LU=$(peric1_ip && usi_horloge UART_BT 0x108001c0 0x10801814 &&
		{ porte cmu_peric1.uart_bt_pclk 0x1080209c; porte cmu_peric1.uart_bt_ipclk 0x10802098; porte cmu_peric1.sysreg_pclk 0x10802094; :; })
	echo "$LU"
	HZ=$(sed -n 's/^UART_BT_IPCLK_HZ=\([0-9]*\)$/\1/p' <<<"$LU")
	if grep -q '^ARRET' <<<"$LU" || [ "${HZ:-0}" -lt 1000000 ] || [ "$HZ" -gt 400000000 ]; then HZ=INCONNU; fi
	echo "BT_UART_HZ=$HZ"
	[ "$HZ" != INCONNU ] || stop "horloge de UART_BT inconnue ou hors de 1 a 400 MHz"
	grep -q '^FERMEE cmu_peric1' <<<"$LU" && stop "porte de UART_BT fermee : BT=1 interdit tel quel (decision de x13alx)"
	# CLKCMU_PERIC1_IP ne compte que si l'UART est dessus (mux bit 4)
	m=$(awk '$1 == "cmu_peric1.mux_uart_bt_user" { print $3 }' <<<"$LU")
	[ $(((m >> 4) & 1)) = 1 ] && grep -q '^FERMEE cmu.gate_peric1_ip' <<<"$LU" && stop "porte de CLKCMU_PERIC1_IP fermee"
	;;

essai)
	section "B2 : le BOOT d'essai BT=1, toujours en simulation (lecture)"
	[ -e $Z/bt.on ] && stop "bt.on deja pose"
	ls -l /dev/ttySAC1 || stop "/dev/ttySAC1 absent : ce n'est pas un BOOT BT=1"
	D=$(sudo dmesg | grep -i 10840000); echo "$D"
	[ -n "$D" ] || stop "aucune ligne 10840000 au journal du noyau"
	grep -qiE 'error|fail|unable' <<<"$D" && stop "erreur du port 10840000"
	etat
	a "mode : dry"; a "module bluetooth : absent"; a "module btbcm : absent"; a "module hci_uart : absent"; a "hci0 : absent"
	echo "Wi-Fi, GPU, son (modules de l'image sur ce noyau) :"
	lsmod | grep -E '^(brcmfmac|panfrost|snd_zrn_abox_b1lte) ' || stop "un module de l'image n'est pas charge sur ce BOOT"

	section "B2 bis : les 6 modules du Bluetooth, telecharges par la voie W dans $ESSAI (lecture)"
	cd "$ESSAI" 2>/dev/null || stop "$ESSAI absent (voie W)"
	ls -l
	sha256sum SHA256SUMS
	L=$(sed -n 's/^[0-9a-f]\{64\}  \([A-Za-z0-9_.-]*\.ko\)$/\1/p' SHA256SUMS | LC_ALL=C sort | tr '\n' ' ')
	[ "$L" = "$(tr ' ' '\n' <<<"$MODS_BT" | LC_ALL=C sort | tr '\n' ' ')" ] || stop "SHA256SUMS ne nomme pas exactement : $MODS_BT"
	grep '\.ko$' SHA256SUMS | sed 's/^/SUMS /'
	grep '\.ko$' SHA256SUMS | sha256sum -c || stop "empreinte fausse"
	for m in $MODS_BT; do
		v=$(modinfo -F vermagic "$m" | cut -d' ' -f1); echo "$m $v"
		[ "$v" = "$KREL" ] || stop "$m : vermagic $v, pas $KREL"
	done
	# shellcheck disable=SC2086
	DEJA=$(poses "$EXTRA" "$ESSAI/SHA256SUMS" $MODS_BT) || { ls -l "$EXTRA"; stop "des modules du Bluetooth sont deja dans $EXTRA, pas tous ou pas ceux attendus : rien n'est touche (decision de x13alx)"; }

	section "B2 ter : pose dans la racine (ECRITURE)"
	if [ "$DEJA" = 6 ]; then
		echo "les 6 modules sont deja poses, aux empreintes attendues (essai precedent arrete apres la pose) : rien n'est recopie"
	else
		accord "copier les 6 modules ($MODS_BT) dans $EXTRA, puis sudo depmod -a $KREL ; retour : bash bt.sh retour"
		for m in $MODS_BT; do sudo install -m644 "$m" "$EXTRA/" || stop "copie de $m"; done
		sudo depmod -a "$KREL" || stop "depmod"
	fi
	(cd "$EXTRA" && grep '\.ko$' "$ESSAI/SHA256SUMS" | sha256sum -c) || stop "relecture des modules poses"
	grep -E '^extra/(bluetooth|btbcm|hci_uart)\.ko:' "/usr/lib/modules/$KREL/modules.dep"
	modprobe --show-depends hci_uart || stop "modprobe ne trouve pas hci_uart"

	section "B2 quater : zbt-b1lte corrige, USI_OPTION (ECRITURE dans la racine)"
	if [ -s "$ZBT_NEUF" ] && ! cmp -s "$ZBT_NEUF" "$ZBT"; then
		bash -n "$ZBT_NEUF" || stop "zbt-b1lte corrige : syntaxe"
		grep -q 'champ \$USI_OPTION 0x7 0x2' "$ZBT_NEUF" || stop "zbt-b1lte servi : pas celui de USI_OPTION"
		accord "remplacer $ZBT par le zbt-b1lte corrige (USI_OPTION 0x108400c8 <- 0x2 apres USI_CON, comme Samsung) ; l'ancien garde dans $ZBT_GARDE, remis par bash bt.sh retour"
		r=$(zbt_pose "$ZBT_NEUF" "$ZBT" "$ZBT_GARDE") || stop "zbt-b1lte : $r"
		echo "zbt-b1lte : $r ; ancien $(cut -c1-16 "$ZBT_GARDE/SHA256SUMS" 2>/dev/null)…, corrige $(sha256sum < "$ZBT" | cut -c1-16)…"
	else echo "zbt-b1lte : deja le corrige, ou pas de corrige servi : rien n'est pose"; fi

	section "B0 : la simulation, modules poses, bt.on absent (rien lu ni ecrit)"
	J=$(sudo zbt-b1lte charger 2>&1); echo "$J"
	if grep -q 'champ \$USI_OPTION' "$ZBT"; then
		grep -q 'USI_OPTION (CLKREQ_ON, comme Samsung) : 0x108400c8 champ 0x00000007 <- 0x00000002' <<<"$J" || stop "simulation : pas de ligne USI_OPTION 0x108400c8 <- 0x2"
	fi
	grep -q 'SIMULATION (defaut)' <<<"$J" || stop "pas de « SIMULATION (defaut) »"
	grep -q "simulation terminee : rien n'a ete fait" <<<"$J" || stop "pas de « simulation terminee »"
	H=$(ls /usr/lib/firmware/brcm/ 2>&1 | grep -i hcd); echo "$H"
	[ "$(grep -c '^bcm4375B1_.*\.hcd$' <<<"$H")" = 3 ] || stop "les trois bcm4375B1_*.hcd attendus"
	hcd_reste /usr/lib/firmware/brcm
	case $? in
	0) ;;
	2) echo "NOTE BCM.hcd : lien -> $(readlink /usr/lib/firmware/brcm/BCM.hcd), reste d'un demarrage en mode reel ; retire par bt.sh retour" ;;
	*) stop "BCM.hcd present et ce n'est pas le lien de zbt-b1lte" ;;
	esac

	section "B1 : zbt-b1lte lire (LECTURE SEULE ; peut figer : appui long)"
	sync
	LU=$(sudo zbt-b1lte lire 2>&1); r=$?; echo "$LU"
	[ $r = 0 ] || stop "zbt-b1lte lire : code $r"
	grep -q 'illisible' <<<"$LU" && stop "un registre illisible"
	PF=
	for p in "porte SYSREG_PERIC1 pclk" "porte UART_BT pclk" "porte UART_BT ipclk"; do
		if porte "$p"; then echo "$p : OUVERTE"; else echo "$p : FERMEE"; PF=1; fi
	done
	[ -z "$PF" ] || stop "porte de UART_BT fermee (decision de x13alx)"
	grep -q '^adresse : presente' <<<"$LU" || stop "adresse introuvable dans efs et sec_efs (le mode reel refuserait)"
	grep -q '; present : oui$' <<<"$LU" || stop ".hcd retenu absent"

	section "B3 : le mode reel au prochain demarrage (ECRITURE)"
	[ -e $Z/bt.off ] && stop "bt.off pose : il l'emporterait"
	# la garde anti-boucle : deux échecs de suite (puce muette, le téléphone n'a
	# jamais bloqué) la laisseraient « BLOQUE » et rien ne serait écrit
	G=$(sudo ls "$GARDE" 2>/dev/null | grep -xE 'bloque|en-cours|echecs' | tr '\n' ' ')
	if [ -n "$G" ]; then
		accord "lever la garde du Bluetooth : retirer de $GARDE : $G(echecs d'une puce muette, sans blocage du telephone)"
		for f in $G; do sudo rm -f "$GARDE/$f" || stop "garde : $f pas retire"; done
		echo "garde levee"
	fi
	accord "poser /etc/ztos/bt.on ; au redemarrage, zbt-b1lte ecrira gpq0 (fonction 2), SW_CONF (UART), USI_CON (reset relache), BT_WAKE=1, BT_EN=1, puis modules, btattach, hci0, adresse ; secours : sudo touch /etc/ztos/bt.off"
	# BT_CAPTURE=1 (accord de x13alx du 2026-12-07) : au redémarrage, zbt-b1lte fait
	# la capture brute (HCI_Reset sur le port, réponse en hexadécimal) à la
	# place des modules et de btattach ; retiré par « retour »
	if [ "${BT_CAPTURE:-0}" = 1 ]; then
		accord "poser aussi /etc/ztos/bt.capture : au redemarrage, capture brute sur le port (deux fois HCI_Reset, reponse relevee), ni module ni btattach, puis BT_EN = 0"
		sudo touch $Z/bt.capture || stop "bt.capture non pose"
	fi
	sudo touch $Z/bt.on || stop "bt.on non pose"
	ls -l $Z/bt.on
	echo "Suite : sudo reboot ; puis bash bt.sh verifier"
	;;

verifier)
	section "B4 : verifier (lecture)"
	[ -e $Z/bt.on ] || stop "bt.on absent : le mode reel n'a pas ete demande"
	for i in $(seq 1 12); do
		journalctl -b -u zbt-b1lte-ok --no-pager -o cat 2>/dev/null | grep -q 'garde levee' && break
		sleep 5
	done
	etat
	J=$(journalctl -b -u zbt-b1lte --no-pager -o cat 2>&1); echo "$J"
	echo "-- zbt-b1lte-ok :"; journalctl -b -u zbt-b1lte-ok --no-pager -o cat 2>&1
	echo "-- noyau :"; journalctl -k -b --no-pager -o short-monotonic | grep -i -E 'bluetooth|hci0|BCM|10840000'
	echo "-- btmgmt info (adresse masquee) :"; sudo btmgmt --index 0 info 2>&1 | head -n 12
	if ! grep -qx "hci0 : present" <<<"$ETAT"; then
		echo "hci0 absent : voir B5 (bt.hcd semco puis murata, un redemarrage chacun) ; au 2e echec la garde bloque"
		stop "hci0 absent"
	fi
	grep -q "^charge : oui" <<<"$ETAT" || stop "charge : oui attendu"
	a "module bluetooth : charge"; a "module btbcm : charge"; a "module hci_uart : charge"
	grep -q 'adresse posee (xx:xx:xx:xx:xx:xx)' <<<"$J" || echo "AVERTISSEMENT : pas de « adresse posee » (adresse par defaut du controleur ?)"
	grep -q 'Bluetooth charge' <<<"$J" || stop "pas de « Bluetooth charge »"
	grep -q 'ECRITURE NON CONFIRMEE\|refusee' <<<"$J" && stop "une ecriture refusee ou non confirmee"
	journalctl -b -u zbt-b1lte-ok --no-pager -o cat | grep -q 'garde levee' || stop "garde non levee apres 60 s"
	echo "L'adresse se compare a celle d'Android a l'oeil seulement, a l'ecran : sudo btmgmt info (pas dans ce fichier)."

	section "B6 : la radio (facultatif ; elle EMET)"
	if demande "bluetoothctl power on, recherche 10 s, power off ; seul le NOMBRE d'appareils vus est note"; then
		bluetoothctl power on
		bluetoothctl --timeout 10 scan on >/dev/null 2>&1
		echo "appareils vus : $(bluetoothctl devices 2>/dev/null | grep -c '^Device ')"
		bluetoothctl power off
	else
		echo "B6 non faite"
	fi
	echo "Suite : bash bt.sh retour (B7), puis le BOOT normal"
	;;

diag)
	# Pourquoi la puce ne répond pas (« command 0xfc18 tx timeout », 2026-12-07).
	# Lectures seulement. Jamais URXH (0x24 : lire retire un octet de la file)
	# ni UERSTAT (0x14 : lire efface les erreurs). UMSTAT : la lecture efface
	# le seul bit « CTS a changé », que rien n'attend.
	# Registres : Samsung k9820 a412cfaf, include/linux/serial_s3c.h (ULCON 0x00,
	# UCON 0x04, UFCON 0x08, UMCON 0x0c, UTRSTAT 0x10, UFSTAT 0x18, UMSTAT 0x1c,
	# UBRDIV 0x28, UFRACVAL 0x2c, USI_CON 0xc4, USI_OPTION 0xc8) ; broches :
	# releves/06-live.dts l.125-170 (gpq0-0 RXD, -1 TXD, -2 RTS, -3 CTS, fonction
	# 2, tirage 3), l.243 (HOST_WAKE gpa2-3), l.1184 (BT_EN gpm8-0), l.2357
	# (BT_WAKE gpg2-0).
	section "B4 bis : diagnostic du Bluetooth muet (LECTURE SEULE)"
	# shellcheck disable=SC1090
	. "${2:-$HOME/seance-auto/capteurs/lectures-h2a.sh}" || stop "lectures-h2a.sh illisible"
	etat
	grep -qx 'mode : on' <<<"$ETAT" || echo "NOTE mode pas « on » : les lectures montrent une puce jamais allumee"
	# les essais du pilote (hci0) viennent tard : on les attend, 150 s au plus
	for ((i = 0; i < ${BT_ATTENTE:-150}; i += 5)); do
		journalctl -k -b --no-pager 2>/dev/null | grep -q 'hci0: BCM' && break; sleep 5
	done
	porte cmu_peric1.uart_bt_pclk 0x1080209c && porte cmu_peric1.uart_bt_ipclk 0x10802098 && porte cmu_peric1.sysreg_pclk 0x10802094 ||
		stop "porte de UART_BT ou de SYSREG fermee : l'UART n'est pas lu"
	lu() { r "$1" "$2" || stop "$1 illisible"; eval "$3=\$v"; }
	lu qch_uart_bt 0x10803038 QCH
	lu gpq0.con 0x158500a0 QCON; lu gpq0.dat 0x158500a4 QDAT; lu gpq0.pud 0x158500a8 QPUD
	lu gpa2.dat 0x15850044 ADAT
	lu gpm8.con 0x15c30100 MCON; lu gpm8.dat 0x15c30104 MDAT
	lu gpg2.con 0x104300c0 GCON; lu gpg2.dat 0x104300c4 GDAT
	lu usi.sw_conf 0x10821000 SW
	lu usi_con 0x108400c4 UC; lu usi_option 0x108400c8 UO
	lu ulcon 0x10840000 ULC; lu ucon 0x10840004 UCN; lu ufcon 0x10840008 UFC; lu umcon 0x1084000c UMC
	lu utrstat 0x10840010 UTR; lu ufstat 0x10840018 UFS; lu umstat 0x1084001c UMS
	lu ubrdiv 0x10840028 UBR; lu ufracval 0x1084002c UFR
	sleep 2; lu ufstat.2s 0x10840018 UFS2
	echo "-- lecture"
	echo "broches gpq0-0..3 : fonction $((QCON & 0xffff)) (0x2222 = 8738 attendu) ; niveaux RXD=$((QDAT & 1)) TXD=$(((QDAT >> 1) & 1)) RTS=$(((QDAT >> 2) & 1)) CTS=$(((QDAT >> 3) & 1)) ; tirages $(printf '0x%04x' $((QPUD & 0xffff))) (Samsung : 0x3333)"
	echo "BT_EN gpm8-0 : sortie=$(( (MCON & 0xf) == 1 )) niveau=$((MDAT & 1)) ; BT_WAKE gpg2-0 : sortie=$(( (GCON & 0xf) == 1 )) niveau=$((GDAT & 1)) ; HOST_WAKE gpa2-3 : niveau=$(((ADAT >> 3) & 1))"
	echo "USI : SW_CONF=$((SW & 7)) (1 = UART) ; USI_CON bit 0 (reset)=$((UC & 1)) ; USI_OPTION CLKREQ_ON=$(((UO >> 1) & 1)) CLKSTOP_ON=$(((UO >> 2) & 1)) (Samsung ecrit CLKREQ_ON=1, CLKSTOP_ON=0)"
	echo "UART : controle de flux automatique (UMCON bit 4)=$(((UMC >> 4) & 1)) ; CTS vu par l'UART (UMSTAT bit 0, 1 = la puce autorise l'envoi)=$((UMS & 1))"
	echo "UART : file d'envoi $(((UFS >> 16) & 0xff)) octet(s), pleine=$(((UFS >> 24) & 1)) ; 2 s apres : $(((UFS2 >> 16) & 0xff)) ; file de reception $((UFS & 0xff)) octet(s) ; emetteur vide (UTRSTAT bit 2)=$(((UTR >> 2) & 1))"
	HZ=$(sed -n 's/^BT_UART_HZ=\([0-9]*\)$/\1/p' "$HOME/bt-horloge.txt" 2>/dev/null | tail -n 1)
	if [ -n "$HZ" ] && [ $((UBR + UFR)) != 0 ]; then echo "UART : UBRDIV=$((UBR)) UFRACVAL=$((UFR)) ; avec $HZ Hz lus : $((HZ / (16 * (UBR + 1) + UFR))) bauds"
	else echo "UART : UBRDIV=$((UBR)) UFRACVAL=$((UFR)) (vitesse pas posee, ou BT_UART_HZ absent)"; fi
	echo "-- compteurs du port (noyau) :"
	# tx, rx et surtout fe (trames fausses), oe (débordements), brk : ils disent
	# si les octets reçus sont mal découpés (vitesse) ou perdus
	sudo cat /proc/tty/driver/* 2>/dev/null | grep -E '^1: |mmio:0x10840000' || echo "(pas de ligne pour le port 1)"
	echo "-- noyau :"
	journalctl -k -b --no-pager 2>/dev/null | grep -iE 'bluetooth: hci|ttySAC1|zbt-b1lte' | tail -n 25
	;;

retour)
	section "B7 : retour (ECRITURE)"
	etat
	R=$(sed -n 's/^SUMS \([0-9a-f]\{64\}  [A-Za-z0-9_.-]*\.ko\)$/\1/p' "$HOME/bt-essai.txt" 2>/dev/null)
	[ "$(wc -l <<<"$R")" = 6 ] || stop "empreintes des modules poses introuvables dans ~/bt-essai.txt"
	accord "retirer /etc/ztos/bt.on ; retirer de $EXTRA les 6 modules poses par bt.sh essai (empreintes relues avant) ; sudo depmod -a $KREL ; retirer le lien brcm/BCM.hcd s'il est celui de zbt-b1lte ; remettre le zbt-b1lte de l'image s'il a ete remplace"
	sudo rm -f $Z/bt.on $Z/bt.capture
	hcd_reste /usr/lib/firmware/brcm
	case $? in
	2) sudo rm -f /usr/lib/firmware/brcm/BCM.hcd && echo "lien brcm/BCM.hcd retire" ;;
	1) echo "NOTE BCM.hcd present, pas le lien de zbt-b1lte : laisse" ;;
	esac
	if (cd "$EXTRA" && sha256sum -c <<<"$R"); then
		for m in $MODS_BT; do sudo rm -f "$EXTRA/$m"; done
	else
		ls -l "$EXTRA"
		stop "les modules de $EXTRA ne sont pas ceux poses par bt.sh essai : rien retire"
	fi
	sudo depmod -a "$KREL" || stop "depmod"
	r=$(zbt_remet "$ZBT" "$ZBT_GARDE") || stop "zbt-b1lte : $r"
	echo "zbt-b1lte de l'image : $r"
	ls $EXTRA
	n=$(grep -c "^extra/" "/usr/lib/modules/$KREL/modules.dep"); echo "modules.dep : $n modules dans extra/ (13 attendus, ceux de l image)"; [ "$n" = 13 ] || stop "modules.dep : $n, pas 13"
	echo "fichiers : $(ls $Z/bt.* 2>/dev/null | tr '\n' ' ')"
	[ -e /var/lib/zbt-b1lte/bloque ] && echo "garde : BLOQUE (reprise : sudo rm /var/lib/zbt-b1lte/bloque, decision de x13alx)"
	echo "Suite : sudo systemctl reboot --reboot-argument=download, puis Odin du BOOT normal (case AP seule)"
	;;
esac
FINI=1
exit 0
