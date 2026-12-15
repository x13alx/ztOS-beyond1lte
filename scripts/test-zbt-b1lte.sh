#!/bin/bash
# test-zbt-b1lte : essai à vide de zbt-b1lte (Bluetooth), de controle_bt
# (layer.sh) et des fonctions Bluetooth de build-boot-b1lte.sh. Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06 ; refait le
# 2026-12-12 pour la 0.5.2 (branche 052-bluetooth : le noyau tient la puce,
# docs/versions/052-bluetooth.md).
#
#   bash scripts/test-zbt-b1lte.sh          (dans WSL : dtc, cpp, l'arbre 7.3.7)
#
# Rapide, sans root ni matériel : faux /sys (appareil serdev du nœud
# bluetooth, power/control), /dev, /run, /etc/ztos ; faux devmem en LECTURE
# (une mémoire de fichiers ; toute écriture est notée « W » et fait échouer
# les cas), faux modprobe (hci_uart fait apparaître hci0, sauf ZT_HCI=-),
# btmgmt (public-addr refusé ZT_REFUS fois, puis accepté), losetup, blockdev
# (ZT_RO, ZT_TAILLE), blkid (ZT_TYPE), mount et umount (la fausse EFS :
# ZT_EFS/<partition>/bluetooth/bt_addr). Adresse d'essai inventée
# (02:00:5e:…, plage de documentation), jamais une vraie.
# Cas :
#   T  le texte : simulation par défaut, garde commune, devmem en lecture
#      seulement, /efs en lecture seule, ni btattach ni capture
#   D  simulation (défaut) : aucun appel, aucune lecture, aucun lien, aucune
#      marque, power/control intact
#   F  interrupteurs : bt.off, zboot.bt=off, bt.off l'emporte sur zboot.bt=on
#   O  réel : aucune écriture matérielle ; lien BCM4362A2.hcd ; power/control
#      à « on » (bt.lpm : laissé à auto) ; modules ; hci0 ; adresse posée,
#      après des refus pendant l'installation ; jamais au journal ; refus
#      nets : modules, hci_uart déjà chargé, appareil serdev absent ou en
#      double, adresse, .hcd, loop pas en lecture seule, pas de hci0
#   G  garde : 1er échec nouvel essai, 2e bloque ; coupure pas comptée
#   I  interface-atteinte : garde levée seulement si chargé et hci0 là
#   L  lire : aucune écriture ; portes fermées : USI non lu ; gpm12, gpm13 et
#      EINT du CMGP lus ; EINT ouverts et en attente dits ; sortie stable ;
#      adresse masquée ; bt.off : rien
#   C  controle_bt (tiré tel quel de layer.sh) : la couche passe ; fautes
#      refusées
#   B  choix_bt, choix_bt_vitesse, controle_dtb_bt (tirés de build-boot) ;
#      l'arbre du dépôt compilé avec et sans BT=1, et des fautes refusées
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
ZBT=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte
LIB=${ZB_GARDE_LIB_TEST:-$SRC/devices/samsung-beyond1lte/overlay/usr/local/lib/ztos/zgarde-b1lte}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0 AV=0
pass() { echo "OK  $*"; OK=$((OK + 1)); }
fail() { echo "KO  $*"; KO=$((KO + 1)); }
av() { echo "AV  $*"; AV=$((AV + 1)); }
ADR=02:00:5e:10:20:30	# inventée (RFC 7042, documentation)
KREL=7.3.7-ztos0.5.2-beyond1lte

B=$T/bin; mkdir -p "$B"
cat > "$B/devmem" <<'EOF'
#!/bin/bash
f=$Z/mem/$(printf '%x' "$(($1))")
if [ $# -ge 3 ]; then
	echo "W $(printf '0x%08x' "$(($1))") $3" >> "$Z/appels"
	exit 0
fi
echo "R $(printf '0x%08x' "$(($1))")" >> "$Z/lectures"
[ -f "$f" ] && cat "$f" || echo 0x00000000
EOF
cat > "$B/modprobe" <<'EOF'
#!/bin/bash
echo "modprobe $*" >> "$Z/appels"
[ "$1" = hci_uart ] && [ "${ZT_HCI:-}" != - ] && mkdir -p "$Z/sys/class/bluetooth/hci0" &&
	case ${ZT_IDX:-} in	# installation finie : l'index dans mgmt
	-) ;;
	nc) : > "$Z/nonconf" ;;	# correction B (BOOT #106) : non configuré, fermé
	*) : > "$Z/index" ;;
	esac
exit 0
EOF
cat > "$B/btmgmt" <<'EOF'
#!/bin/bash
echo "btmgmt $*" >> "$Z/appels"
case $* in
info)	# l'index tel que le noyau le montre
	[ -e "$Z/index" ] && printf 'hci0:\tPrimary controller\n' || echo 'Index list with 0 items' ;;
config)	# les index non configurés (BlueZ client/mgmt.c l.1215 et l.1260)
	if [ -e "$Z/nonconf" ]; then printf 'Unconfigured index list with 1 item\nhci0:\tUnconfigured controller\n'
	else echo 'Unconfigured index list with 0 items'; fi ;;
*public-addr*)
	n=$(cat "$Z/refus" 2>/dev/null || echo 0)
	if [ "$n" -lt "${ZT_REFUS:-0}" ]; then echo $((n + 1)) > "$Z/refus"; exit 1; fi
	# mgmt.c set_public_address : index retiré ; rouvert et rajouté seulement
	# si le contrôleur était vraiment éteint (HCIDEVDOWN), sinon perdu
	# (etude-bt-adresse.md, section 5)
	# non configuré : l'adresse le configure, le noyau l'ouvre et l'ajoute
	# aux index configurés (ZT_NC_RESTE : il reste non configuré)
	if [ -e "$Z/nonconf" ]; then
		[ -n "${ZT_NC_RESTE:-}" ] || { rm -f "$Z/nonconf"; : > "$Z/index"; }
		exit 0
	fi
	rm -f "$Z/index"
	[ -e "$Z/eteint" ] && : > "$Z/index" ;;
esac
exit 0
EOF
cat > "$B/blockdev" <<'EOF'
#!/bin/bash
echo "blockdev $*" >> "$Z/appels"
case $1 in --getsize64) echo "${ZT_TAILLE:-20971520}" ;; --getro) echo "${ZT_RO:-1}" ;; esac
EOF
cat > "$B/blkid" <<'EOF'
#!/bin/bash
echo "${ZT_TYPE:-ext4}"
EOF
cat > "$B/mount" <<'EOF'
#!/bin/bash
echo "mount $*" >> "$Z/appels"
eval "dst=\${$#}"
p=$(cat "$Z/dernier-losetup" 2>/dev/null)
[ -d "$ZT_EFS/$p" ] && cp -r "$ZT_EFS/$p/." "$dst/"
exit 0
EOF
cat > "$B/umount" <<'EOF'
#!/bin/bash
echo "umount $*" >> "$Z/appels"
rm -rf "${1:?}"/*
EOF
# losetup -r LOOP DEV : se souvenir de la partition (pour la fausse EFS)
cat > "$B/losetup" <<'EOF'
#!/bin/bash
echo "losetup $*" >> "$Z/appels"
[ "$1" = -f ] && { echo "$Z/dev/loop9"; exit 0; }
[ "$1" = -r ] && basename "$3" | sed 's/^sda3$/efs/; s/^sda7$/sec_efs/; s/^sda4$/efs/' > "$Z/dernier-losetup"
exit 0
EOF
# HCIDEVDOWN (hci_eteint de zbt-b1lte) : contrôleur vraiment éteint, sauf ZT_HCIDOWN_KO
cat > "$B/hcidown" <<'EOF'
#!/bin/bash
echo "hcidown $*" >> "$Z/appels"
[ -z "${ZT_HCIDOWN_KO:-}" ] || exit 1
: > "$Z/eteint"
EOF
chmod 755 "$B"/*

NOEUD=of/soc@0/usi@108400c0/serial@10840000/bluetooth
neuf() {	# un faux téléphone dans $Z
	Z=$(mktemp -d "$T/z.XXXXXX"); export Z
	mkdir -p "$Z"/{mem,sys,dev,run,ztos,donnees,etat,fw/brcm,mod/$KREL/extra,batt}
	: > "$Z/appels"; : > "$Z/lectures"; : > "$Z/kmsg"
	echo "console=tty0 root=LABEL=ZR_ARCH" > "$Z/cmdline"
	for m in bluetooth btbcm hci_uart; do : > "$Z/mod/$KREL/extra/$m.ko"; done
	for h in semco_sem semco murata; do echo x > "$Z/fw/brcm/bcm4375B1_$h.hcd"; done
	serdev_pose serial0-0 "$NOEUD"
	for p in "sda3 efs" "sda7 sec_efs" "sda25 system"; do
		set -- $p
		mkdir -p "$Z/sys/class/block/$1"; printf 'DEVNAME=%s\nPARTNAME=%s\n' "$1" "$2" > "$Z/sys/class/block/$1/uevent"
		: > "$Z/dev/$1"
	done
	export ZT_EFS=$Z/efs
	mkdir -p "$ZT_EFS/efs/bluetooth"; echo "$ADR" | tr -d ':' > "$ZT_EFS/efs/bluetooth/bt_addr"
	# registres (d'essai) : portes ouvertes ; masques EINT du CMGP tous posés
	mem 0x10802094 0x00300000; mem 0x1080209c 0x00300000; mem 0x10802098 0x00300000
	for ((i = 0; i < 32; i++)); do mem $((0x15c30900 + 4 * i)) 0x1; done
}
serdev_pose() {	# serdev_pose NOM NŒUD : un appareil serdev dans le faux /sys
	mkdir -p "$Z/sys/bus/serial/devices/$1/power" "$Z/$2"
	ln -s "$Z/$2" "$Z/sys/bus/serial/devices/$1/of_node"
	echo auto > "$Z/sys/bus/serial/devices/$1/power/control"
}
mem() { printf '0x%08X\n' "$(($2))" > "$Z/mem/$(printf '%x' "$(($1))")"; }
zb() {	# zb ARG : zbt-b1lte dans le faux téléphone, sortie dans $Z/sortie
	PATH=$B:$PATH ZB_CMDLINE=$Z/cmdline ZB_ZTOS=$Z/ztos ZB_DONNEES=$Z/donnees ZB_ETAT=$Z/etat ZB_RUN=$Z/run ZB_SYS=$Z/sys \
		ZB_DEV=$Z/dev ZB_KREL=$KREL ZB_MODULES=$Z/mod ZB_FW=$Z/fw ZB_MODPROBE=$B/modprobe ZB_DEVMEM=$B/devmem \
		ZB_BTMGMT=$B/btmgmt ZB_LOSETUP=$B/losetup ZB_HCIDOWN=$B/hcidown \
		ZB_BLOCKDEV=$B/blockdev ZB_BLKID=$B/blkid ZB_MOUNT=$B/mount ZB_UMOUNT=$B/umount ZB_SYNC=true \
		ZB_SLEEP=true ZB_KMSG=$Z/kmsg ZB_ATTENTE=2 ZB_ATTENTE_ADR=5 ZB_GARDE_LIB=$LIB \
		ZGARDE_BATT=$Z/batt ZGARDE_ATTENTE=0 ZGARDE_SYNC=true \
		bash "$ZBT" "$@" > "$Z/sortie" 2>&1
	echo $? > "$Z/code"
}
ecr() { grep '^W ' "$Z/appels" | cut -d' ' -f2,3 | paste -sd' '; }
mods() { grep -c '^modprobe' "$Z/appels"; }
ctl() { cat "$Z/sys/bus/serial/devices/serial0-0/power/control"; }
sans_adr() {	# l'adresse en clair nulle part (sortie, journal du noyau, appels hors btmgmt)
	! grep -qiE "$ADR|${ADR//:/}" "$Z/sortie" "$Z/kmsg" && ! grep -v '^btmgmt ' "$Z/appels" | grep -qiE "$ADR|${ADR//:/}"
}
GARDE=1; [ -r "$LIB" ] || { GARDE=; av "garde commune absente ($LIB) : cas O, G, I sautés (ZB_GARDE_LIB_TEST)"; }

echo "--- T : le texte"
bash -n "$ZBT" && pass "T syntaxe" || fail "T syntaxe"
code=$(grep -v '^[[:space:]]*#' "$ZBT")
grep -qF 'if interrupteur bt.on > /dev/null; then echo on; else echo dry; fi' <<<"$code" && pass "T simulation par défaut (dry sans bt.on)" || fail "T défaut"
grep -qxF 'ZB_DONNEES=${ZB_DONNEES:-/var/lib/ztos}' <<<"$code" && pass "T interrupteurs aussi dans /var/lib/ztos (forme B)" || fail "T ZB_DONNEES"
grep -qF 'ZB_GARDE_LIB=${ZB_GARDE_LIB:-/usr/local/lib/ztos/zgarde-b1lte}' <<<"$code" && pass "T garde commune" || fail "T garde"
[ "$(grep -c '\$ZB_DEVMEM ' <<<"$code")" = 1 ] && grep -qF 'v=$($ZB_DEVMEM "$1" 32 2>/dev/null)' <<<"$code" &&
	pass "T devmem : un seul appel, en lecture (rd)" || fail "T devmem"
grep -qF -- '-t ext4 -o ro,noload,nodev,nosuid,noexec' <<<"$code" && pass "T /efs : ro,noload" || fail "T montage"
! grep -qiE 'btattach|stty|>&7|bt\.capture' <<<"$code" && pass "T ni btattach, ni capture brute sur le port" || fail "T btattach ou capture"
grep -qxF 'FW_NOM=BCM4362A2.hcd' <<<"$code" && pass "T micrologiciel sous brcm/BCM4362A2.hcd" || fail "T nom du micrologiciel"

echo "--- D : simulation (défaut)"
neuf; zb charger
[ "$(cat "$Z/code")" = 0 ] && [ ! -s "$Z/appels" ] && [ ! -s "$Z/lectures" ] && pass "D aucun appel (ni devmem, ni modprobe, ni losetup, ni mount, ni btmgmt)" ||
	fail "D appels : $(paste -sd'|' "$Z/appels") $(paste -sd'|' "$Z/lectures")"
[ ! -e "$Z/fw/brcm/BCM4362A2.hcd" ] && [ -z "$(ls "$Z/etat")" ] && [ ! -e "$Z/run/zbt-b1lte.charge" ] && [ "$(ctl)" = auto ] &&
	pass "D ni lien, ni marque, ni « chargé », power/control intact" || fail "D traces"
grep -q 'SIMULATION (defaut)' "$Z/sortie" && grep -q 'simulation : lierait brcm/BCM4362A2.hcd -> bcm4375B1_semco_sem.hcd' "$Z/sortie" &&
	grep -q 'simulation : ecrirait « on » dans power/control' "$Z/sortie" && grep -q 'simulation : modprobe bluetooth btbcm hci_uart' "$Z/sortie" &&
	grep -q 'simulation terminee : rien n.a ete fait' "$Z/sortie" && pass "D chaque étape dite" || fail "D sortie : $(cat "$Z/sortie")"
grep -q 'zbt-b1lte: simulation terminee' "$Z/kmsg" && pass "D aussi au journal du noyau" || fail "D kmsg"
# 0.6, shell 16 : chaque ligne du noyau porte sa priorité (sans elle, niveau 4 :
# un avertissement par message ordinaire) ; les messages ordinaires en user.info
[ -s "$Z/kmsg" ] && ! grep -qv '^<1[24]>zbt-b1lte: ' "$Z/kmsg" && grep -qx '<14>zbt-b1lte: simulation terminee : rien n.a ete fait' "$Z/kmsg" &&
	! grep -q '^<12>' "$Z/kmsg" && ! grep -q '^<1[24]>' "$Z/sortie" &&
	pass "D kmsg : priorité sur chaque ligne, user.info pour la simulation, rien dans la sortie" || fail "D kmsg sans priorité : $(head -3 "$Z/kmsg")"

echo "--- F : interrupteurs"
neuf; : > "$Z/ztos/bt.off"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F bt.off : rien" || fail "F bt.off"
neuf; echo "console=tty0 zboot.bt=off" > "$Z/cmdline"; : > "$Z/ztos/bt.on"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F zboot.bt=off l'emporte sur bt.on" || fail "F zboot.bt=off"
neuf; echo "console=tty0 zboot.bt=on" > "$Z/cmdline"; : > "$Z/ztos/bt.off"; zb charger
[ ! -s "$Z/appels" ] && pass "F bt.off l'emporte sur zboot.bt=on" || fail "F bt.off/zboot.bt=on"
neuf; echo "console=tty0 zboot.bt=dry" > "$Z/cmdline"; : > "$Z/ztos/bt.on"; zb charger
[ ! -s "$Z/appels" ] && grep -q SIMULATION "$Z/sortie" && pass "F zboot.bt=dry l'emporte sur bt.on" || fail "F zboot.bt=dry"
# 0.5.2 (forme B, décision de x13alx du 2026-12-12) : les mêmes fichiers dans
# les données (/var/lib/ztos), lus d'abord ; bt.off l'emporte où qu'il soit
neuf; : > "$Z/donnees/bt.off"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F bt.off dans les données : rien" || fail "F bt.off (données)"
neuf; : > "$Z/donnees/bt.off"; : > "$Z/ztos/bt.on"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F bt.off des données l'emporte sur bt.on de l'image" || fail "F bt.off données / bt.on image"
neuf; : > "$Z/ztos/bt.off"; : > "$Z/donnees/bt.on"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F bt.off de l'image l'emporte sur bt.on des données" || fail "F bt.off image / bt.on données"
neuf; : > "$Z/donnees/bt.on"; zb etat
grep -qx 'mode : on' "$Z/sortie" && [ ! -s "$Z/appels" ] && pass "F bt.on dans les données : mode on (etat, rien d'appelé)" || fail "F bt.on (données) : $(head -n 3 "$Z/sortie" | paste -sd'|')"
neuf; echo murata > "$Z/donnees/bt.hcd"; : > "$Z/donnees/bt.lpm"; zb etat
grep -qx '.hcd : bcm4375B1_murata.hcd' "$Z/sortie" && grep -qx 'veille de la puce : permise' "$Z/sortie" &&
	pass "F bt.hcd et bt.lpm dans les données : pris" || fail "F bt.hcd / bt.lpm (données) : $(head -n 4 "$Z/sortie" | paste -sd'|')"
neuf; echo semco > "$Z/donnees/bt.hcd"; echo murata > "$Z/ztos/bt.hcd"; zb etat
grep -qx '.hcd : bcm4375B1_semco.hcd' "$Z/sortie" && pass "F bt.hcd des données passe avant celui de l'image" || fail "F bt.hcd ordre"

if [ -n "$GARDE" ]; then
echo "--- O : réel"
neuf; : > "$Z/ztos/bt.on"; zb charger
[ -z "$(ecr)" ] && [ ! -s "$Z/lectures" ] && pass "O aucune écriture ni lecture matérielle" || fail "O matériel : $(ecr) $(paste -sd'|' "$Z/lectures")"
[ "$(grep -E '^(modprobe|btmgmt|hcidown)' "$Z/appels" | paste -sd'|')" = "modprobe bluetooth|modprobe btbcm|modprobe hci_uart|btmgmt info|hcidown 0|btmgmt --index 0 public-addr $ADR|btmgmt info" ] &&
	pass "O modules, index attendu, HCIDEVDOWN, public-addr, index revenu (correction A du 2026-12-13)" || fail "O appels : $(grep -E '^(modprobe|btmgmt|hcidown)' "$Z/appels" | paste -sd'|')"
grep -q 'hci0 de retour dans btmgmt info apres 0 s' "$Z/sortie" && ! grep -q AVERTISSEMENT "$Z/sortie" &&
	pass "O « adresse posee » seulement avec l'index revenu" || fail "O retour de l'index : $(cat "$Z/sortie")"
[ "$(readlink "$Z/fw/brcm/BCM4362A2.hcd")" = bcm4375B1_semco_sem.hcd ] && [ ! -e "$Z/fw/brcm/BCM.hcd" ] &&
	pass "O brcm/BCM4362A2.hcd -> bcm4375B1_semco_sem.hcd (défaut), plus de BCM.hcd" || fail "O lien"
[ "$(ctl)" = on ] && grep -q 'veille de la puce interdite' "$Z/sortie" && pass "O power/control = on (veille de la puce interdite, défaut)" || fail "O power/control : $(ctl)"
[ "$(cat "$Z/run/zbt-b1lte/adresse" 2>/dev/null)" = "$ADR" ] && [ "$(stat -c %a "$Z/run/zbt-b1lte/adresse")" = 600 ] &&
	[ "$(stat -c %a "$Z/run/zbt-b1lte")" = 700 ] && pass "O adresse dans /run, 0600 (dossier 0700)" || fail "O adresse /run"
sans_adr && grep -q 'adresse posee (xx:xx:xx:xx:xx:xx) apres 0 s' "$Z/sortie" && pass "O adresse jamais en clair (sortie, journal du noyau)" || fail "O adresse en clair"
grep -q '^losetup -r ' "$Z/appels" && grep -q '^blockdev --getro ' "$Z/appels" && grep -q '^mount -t ext4 -o ro,noload,nodev,nosuid,noexec ' "$Z/appels" &&
	grep -q '^umount ' "$Z/appels" && grep -q '^losetup -d ' "$Z/appels" && pass "O /efs : loop -r, getro, ro,noload, puis démonté et rendu" || fail "O efs : $(paste -sd'|' "$Z/appels")"
[ -e "$Z/run/zbt-b1lte.charge" ] && [ -e "$Z/etat/en-cours" ] && grep -q '^batterie' "$Z/etat/en-cours" && pass "O « chargé », marque en-cours (avec la batterie)" || fail "O marque"

neuf; : > "$Z/ztos/bt.on"; : > "$Z/ztos/bt.lpm"; zb charger
[ "$(ctl)" = auto ] && grep -q 'veille de la puce permise' "$Z/sortie" && [ -e "$Z/run/zbt-b1lte.charge" ] && pass "O bt.lpm : power/control laissé à auto" || fail "O bt.lpm : $(ctl)"
neuf; : > "$Z/ztos/bt.on"; export ZT_REFUS=3; zb charger; unset ZT_REFUS
[ "$(grep -c 'public-addr' "$Z/appels")" = 4 ] && grep -q 'adresse posee (xx:xx:xx:xx:xx:xx) apres 3 s' "$Z/sortie" &&
	pass "O adresse refusée pendant l'installation : réessayée, posée au 4e essai" || fail "O refus : $(cat "$Z/sortie")"
neuf; : > "$Z/ztos/bt.on"; export ZT_REFUS=99; zb charger; unset ZT_REFUS
[ "$(grep -c 'public-addr' "$Z/appels")" = 6 ] && grep -q 'AVERTISSEMENT : btmgmt public-addr refuse pendant 5 s' "$Z/sortie" && [ -e "$Z/run/zbt-b1lte.charge" ] &&
	pass "O adresse toujours refusée : avertissement après ZB_ATTENTE_ADR, Bluetooth chargé quand même" || fail "O refus permanent : $(cat "$Z/sortie")"

# le défaut du 2026-12-13 : contrôleur pas vraiment éteint, index perdu
neuf; : > "$Z/ztos/bt.on"; export ZT_HCIDOWN_KO=1; zb charger; unset ZT_HCIDOWN_KO
grep -q 'HCIDEVDOWN refuse (essai 0)' "$Z/sortie" && grep -q "AVERTISSEMENT : adresse acceptee mais hci0 absent de btmgmt info apres 5 s : Bluetooth inutilisable" "$Z/sortie" &&
	! grep -q 'adresse posee' "$Z/sortie" && sans_adr &&
	pass "O HCIDEVDOWN refusé, index perdu : avertissement clair, jamais « adresse posee »" || fail "O index perdu : $(cat "$Z/sortie")"
neuf; : > "$Z/ztos/bt.on"; export ZT_IDX=-; zb charger; unset ZT_IDX
grep -q 'AVERTISSEMENT : hci0 absent de btmgmt info et de btmgmt config apres 5 s (installation pas finie ?)' "$Z/sortie" &&
	pass "O index jamais apparu : dit avant de poser l'adresse" || fail "O index absent : $(cat "$Z/sortie")"
# BOOT #106, correction B : le contrôleur finit l'installation non configuré
neuf; : > "$Z/ztos/bt.on"; export ZT_IDX=nc; zb charger; unset ZT_IDX
[ "$(grep -E '^(modprobe|btmgmt|hcidown)' "$Z/appels" | paste -sd'|')" = "modprobe bluetooth|modprobe btbcm|modprobe hci_uart|btmgmt info|btmgmt config|btmgmt --index 0 public-addr $ADR|btmgmt info" ] &&
	pass "O non configuré (#106) : accepté tout de suite, pas de HCIDEVDOWN, public-addr, index configuré vérifié" || fail "O non configuré, appels : $(grep -E '^(modprobe|btmgmt|hcidown)' "$Z/appels" | paste -sd'|')"
grep -q 'hci0 non configure (attend son adresse) apres 0 s' "$Z/sortie" && grep -q 'hci0 de retour dans btmgmt info apres 0 s' "$Z/sortie" &&
	! grep -q AVERTISSEMENT "$Z/sortie" && sans_adr && [ -e "$Z/run/zbt-b1lte.charge" ] &&
	pass "O non configuré : ni attente ni faux avertissement, « adresse posee » après retour configuré" || fail "O non configuré : $(cat "$Z/sortie")"
neuf; : > "$Z/ztos/bt.on"; export ZT_IDX=nc ZT_NC_RESTE=1; zb charger; unset ZT_IDX ZT_NC_RESTE
grep -q "AVERTISSEMENT : adresse acceptee mais hci0 absent de btmgmt info apres 5 s" "$Z/sortie" && ! grep -q 'adresse posee' "$Z/sortie" &&
	pass "O non configuré resté non configuré : avertissement, jamais « adresse posee »" || fail "O non configuré resté : $(cat "$Z/sortie")"
# l'ioctl lui-même : texte de hci_eteint (HCIDEVDOWN = _IOW('H', 202, int)), Python valide
grep -q "fcntl.ioctl(s.fileno(), 0x400448ca, int(sys.argv\[1\]))" "$ZBT" && grep -q "python3 -I -c" "$ZBT" &&
	sed -n "/^python3 -I -c '/,/^' \"\$1\"/p" "$ZBT" 2>/dev/null | sed '1d;$d' | python3 -I -c 'import ast,sys; ast.parse(sys.stdin.read())' &&
	[ $(( (1 << 30) | (4 << 16) | (0x48 << 8) | 202 )) = $((0x400448ca)) ] &&
	pass "O HCIDEVDOWN 0x400448ca par python3 -I (texte valide)" || fail "O texte de hci_eteint"

neuf; : > "$Z/ztos/bt.on"; rm "$Z/mod/$KREL/extra/btbcm.ko"; zb charger
[ "$(mods)" = 0 ] && grep -q 'pas de btbcm.ko' "$Z/sortie" && [ ! -e "$Z/etat/en-cours" ] && pass "O module absent : rien chargé, marque retirée" || fail "O module absent"
neuf; : > "$Z/ztos/bt.on"; mkdir -p "$Z/sys/module/hci_uart"; zb charger
[ "$(mods)" = 0 ] && grep -q 'hci_uart deja charge' "$Z/sortie" && [ ! -e "$Z/fw/brcm/BCM4362A2.hcd" ] && pass "O hci_uart déjà chargé : rien" || fail "O déjà chargé"
neuf; : > "$Z/ztos/bt.on"; rm -rf "$Z/sys/bus/serial/devices/serial0-0"; zb charger
[ "$(mods)" = 0 ] && grep -q 'pas exactement un appareil serdev' "$Z/sortie" && [ ! -e "$Z/etat/en-cours" ] && pass "O pas d'appareil serdev (BOOT sans BT=1) : rien chargé" || fail "O serdev absent"
neuf; : > "$Z/ztos/bt.on"; serdev_pose serial1-0 of/autre/bluetooth; zb charger
[ "$(mods)" = 1 ] || [ "$(mods)" = 3 ] && [ "$(readlink "$Z/sys/bus/serial/devices/serial0-0/of_node")" = "$Z/$NOEUD" ] && grep -q 'appareil : serial0-0' "$Z/sortie" &&
	pass "O un autre appareil serdev (autre nœud) : ignoré" || fail "O autre serdev : $(cat "$Z/sortie")"
neuf; : > "$Z/ztos/bt.on"; serdev_pose serial1-0 "$NOEUD-bis"; ln -sfn "$Z/$NOEUD" "$Z/sys/bus/serial/devices/serial1-0/of_node"; zb charger
[ "$(mods)" = 0 ] && grep -q 'pas exactement un appareil serdev' "$Z/sortie" && pass "O deux appareils pour le nœud : refusé" || fail "O deux serdev"
neuf; : > "$Z/ztos/bt.on"; rm "$Z/efs/efs/bluetooth/bt_addr"; zb charger
[ "$(mods)" = 0 ] && grep -q 'adresse introuvable' "$Z/sortie" && pass "O adresse absente (efs et sec_efs) : rien chargé" || fail "O adresse absente"
neuf; : > "$Z/ztos/bt.on"; echo murata > "$Z/ztos/bt.hcd"; zb charger
[ "$(readlink "$Z/fw/brcm/BCM4362A2.hcd")" = bcm4375B1_murata.hcd ] && pass "O bt.hcd murata : lien vers murata" || fail "O murata"
neuf; : > "$Z/ztos/bt.on"; echo autre > "$Z/ztos/bt.hcd"; zb charger
[ "$(mods)" = 0 ] && grep -q 'inconnu' "$Z/sortie" && pass "O bt.hcd inconnu : refusé" || fail "O hcd inconnu"
neuf; : > "$Z/ztos/bt.on"; rm "$Z/fw/brcm/bcm4375B1_semco_sem.hcd"; zb charger
[ "$(mods)" = 0 ] && grep -q 'micrologiciel absent' "$Z/sortie" && pass "O .hcd absent : rien chargé" || fail "O hcd absent"
neuf; : > "$Z/ztos/bt.on"; export ZT_RO=0; zb charger; unset ZT_RO
! grep -q '^mount' "$Z/appels" && grep -q '^losetup -d' "$Z/appels" && [ "$(mods)" = 0 ] && pass "O loop pas en lecture seule : aucun montage, losetup -d, rien chargé" || fail "O ro"
neuf; : > "$Z/ztos/bt.on"; mkdir -p "$Z/sys/class/block/sda4"; printf 'DEVNAME=sda4\nPARTNAME=EFS\n' > "$Z/sys/class/block/sda4/uevent"
mkdir -p "$Z/efs/sec_efs/bluetooth"; echo "0x${ADR//:/}" > "$Z/efs/sec_efs/bluetooth/bt_addr"; zb charger
grep -q "public-addr $ADR" "$Z/appels" && grep -q '2 partition(s) PARTNAME=efs' "$Z/sortie" && pass "O deux « efs » : refusée, adresse lue dans sec_efs (forme 0x…)" || fail "O deux efs : $(cat "$Z/sortie")"
neuf; : > "$Z/ztos/bt.on"; echo "zz:00:5e:10:20:30" > "$Z/efs/efs/bluetooth/bt_addr"; zb charger
[ "$(mods)" = 0 ] && grep -q 'adresse introuvable' "$Z/sortie" && pass "O adresse mal formée : refusée" || fail "O adresse mal formée"
neuf; : > "$Z/ztos/bt.on"; echo "000000000000" > "$Z/efs/efs/bluetooth/bt_addr"; zb charger
[ "$(mods)" = 0 ] && pass "O adresse nulle : refusée" || fail "O adresse nulle"
neuf; : > "$Z/ztos/bt.on"; export ZT_HCI=-; zb charger; unset ZT_HCI
grep -q 'pas de hci0' "$Z/sortie" && ! grep -q '^btmgmt' "$Z/appels" && [ ! -e "$Z/run/zbt-b1lte.charge" ] && pass "O pas de hci0 : arrêt propre, pas de btmgmt" || fail "O hci0"

echo "--- G : garde"
neuf; : > "$Z/ztos/bt.on"; printf '2026-12-06 10:00:00\nbatterie inconnue\n' > "$Z/etat/en-cours"; zb charger
grep -q '1er echec, nouvel essai' "$Z/sortie" && [ "$(cat "$Z/etat/echecs")" = 1 ] && [ "$(mods)" = 3 ] && pass "G 1er échec : nouvel essai (echecs=1)" || fail "G 1er : $(cat "$Z/sortie")"
: > "$Z/appels"; rm -f "$Z/run/zbt-b1lte.charge" "$Z/fw/brcm/BCM4362A2.hcd"; rm -rf "$Z/sys/class/bluetooth"; zb charger
grep -q '2e echec de suite, BLOQUE' "$Z/sortie" && [ -e "$Z/etat/bloque" ] && [ "$(mods)" = 0 ] && pass "G 2e échec de suite : bloque, rien chargé" || fail "G 2e : $(cat "$Z/sortie")"
grep -q '^<12>zbt-b1lte: marque restee : 2e echec de suite, BLOQUE' "$Z/kmsg" && pass "G BLOQUE au journal du noyau en user.warning" || fail "G kmsg : $(cat "$Z/kmsg")"
: > "$Z/appels"; zb charger
grep -q '^zbt-b1lte: BLOQUE' "$Z/sortie" && [ ! -s "$Z/appels" ] && pass "G bloque : rien" || fail "G bloque"
neuf; : > "$Z/ztos/bt.on"; printf '2026-12-06 10:00:00\nbatterie capacity=3 online=0 voltage_now=3350000\n' > "$Z/etat/en-cours"; zb charger
grep -q "coupure d'alimentation" "$Z/sortie" && [ ! -e "$Z/etat/echecs" ] && [ -e "$Z/etat/coupure" ] && [ "$(mods)" = 3 ] && pass "G coupure (3 %) : pas un échec, chargé" || fail "G coupure : $(cat "$Z/sortie")"

echo "--- I : interface atteinte"
neuf; : > "$Z/ztos/bt.on"; zb charger; zb interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && grep -q 'garde levee' "$Z/sortie" && pass "I chargé et hci0 : garde levée" || fail "I levée"
neuf; echo x > "$Z/etat/en-cours"; zb interface-atteinte
[ -e "$Z/etat/en-cours" ] && pass "I pas chargé : marque laissée" || fail "I laissée"
else
	av "cas O, G, I sautés (garde commune absente)"
fi

echo "--- L : lire (le relevé)"
neuf; mem 0x10802094 0x00100000; mem 0x15c30914 0x0; mem 0x15c30a20 0x1; mem 0x15c30180 0x22; zb lire
[ -z "$(ecr)" ] && pass "L aucune écriture" || fail "L écritures : $(ecr)"
grep -q 'USI SW_CONF : porte SYSREG_PERIC1 fermee : non lu' "$Z/sortie" && ! grep -q '^R 0x10821000' "$Z/lectures" && pass "L porte SYSREG fermée : SW_CONF non lu" || fail "L SW_CONF lu"
grep -q '^R 0x108400c4' "$Z/lectures" && grep -q '^R 0x108400c8' "$Z/lectures" && pass "L portes UART_BT ouvertes : USI_CON et USI_OPTION lus" || fail "L USI"
for r in 0x15c30180 0x15c30184 0x15c30188 0x15c3018c 0x15c301a0 0x15c301a4 0x15c301a8 0x15c301ac 0x15c30930 0x15c30934 0x15c30a30 0x15c30a34 0x15c30730 0x15c30834 0x15c30100 0x104300d0 0x158500a8; do
	grep -q "^R $r" "$Z/lectures" || fail "L $r non lu"
done
for r in 0x15850708 0x15850908 0x15850a08 0x10840004 0x10840008 0x10840038; do
	grep -q "^R $r" "$Z/lectures" || fail "L $r non lu"
done
grep -q '^gpa2 EINT_MASK : 0x15850908 = ' "$Z/sortie" && grep -q '^port UCON : 0x10840004 = ' "$Z/sortie" &&
	pass "L EINT de gpa2 (host-wakeup) et registres du port (USI hors reset) lus" || fail "L gpa2, port"
for r in 0x10840024 0x10840014 0x10840010; do
	! grep -q "^R $r" "$Z/lectures" || fail "L $r lu (URXH, UERSTAT ou UTRSTAT)"
done
grep -q '^gpm12 CON : 0x15c30180 = 0x00000022$' "$Z/sortie" && pass "L gpm12, gpm13 (CON, DAT, PUD, DRV) et leurs EINT lus, au format « nom : adresse = valeur »" || fail "L gpm12"
grep -q '^CMGP EINT ouverts (masque a 0) : gpm5$' "$Z/sortie" && grep -q '^CMGP EINT en attente : gpm8$' "$Z/sortie" && pass "L EINT du CMGP : ouverts et en attente dits" || fail "L EINT : $(grep EINT "$Z/sortie")"
grep -q '^serdev : serial0-0 ; pilote : aucun$' "$Z/sortie" && grep -q '^serdev : power/control = auto' "$Z/sortie" && pass "L appareil serdev dit (sysfs)" || fail "L serdev : $(grep serdev "$Z/sortie")"
grep -q 'adresse : presente (xx:xx:xx:xx:xx:xx)' "$Z/sortie" && sans_adr && pass "L adresse présente, masquée" || fail "L adresse"
cp "$Z/sortie" "$T/l1"; : > "$Z/lectures"; zb lire
diff -q "$T/l1" "$Z/sortie" >/dev/null && pass "L sortie stable (deux passages identiques : comparable avant et après)" || fail "L sortie instable"
neuf; mem 0x108400c4 0x1; zb lire
grep -q '^port : USI en reset' "$Z/sortie" && ! grep -q '^R 0x108400\(0\|1\|2\|3\)' "$Z/lectures" &&
	pass "L USI en reset (comme sous #97) : registres du port non lus" || fail "L port lu sous reset : $(grep '^R 0x1084' "$Z/lectures")"
neuf; : > "$Z/ztos/bt.off"; zb lire
[ "$(cat "$Z/code")" = 4 ] && [ ! -s "$Z/lectures" ] && pass "L bt.off : rien lu (code 4)" || fail "L bt.off"

echo "--- C : controle_bt"
L=$SRC/devices/samsung-beyond1lte/layer.sh
sed -n '/^controle_bt() {$/,/^}$/p' "$L" > "$T/ctrl.sh"
[ -s "$T/ctrl.sh" ] && pass "C controle_bt tiré de layer.sh" || fail "C controle_bt introuvable"
# shellcheck source=/dev/null
. "$T/ctrl.sh"
racine() {
	R=$(mktemp -d "$T/r.XXXXXX")
	cp -r "$SRC/devices/samsung-beyond1lte/overlay/." "$R/"
	chmod 755 "$R/usr/local/sbin/zbt-b1lte"
	mkdir -p "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/systemd/system/graphical.target.wants" "$R/etc/ztos" "$R/usr/lib/firmware/brcm"
	install -m 644 /dev/null "$R/etc/ztos/bt.on"	# posé par la couche (053-defauts)
	ln -s /etc/systemd/system/zbt-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zbt-b1lte.service"
	ln -s /etc/systemd/system/zbt-b1lte-ok.service "$R/etc/systemd/system/graphical.target.wants/zbt-b1lte-ok.service"
}
faute() {	# faute DESCRIPTION COMMANDE
	racine; eval "$2" || { fail "C faute non posée : $1"; return; }
	controle_bt "$R" && fail "C controle_bt accepte : $1" || pass "C controle_bt refuse : $1"
}
racine; controle_bt "$R" && pass "C la couche telle quelle passe" || fail "C la couche est refusée"
P=etc/modprobe.d/zb1lte-premier-demarrage.conf
SD=etc/systemd/system
S=usr/local/sbin/zbt-b1lte
faute "blacklist hci_uart retiré" 'sed -i "/^blacklist hci_uart$/d" "$R/$P"'
faute "blacklist btbcm en commentaire" 'sed -i "s/^blacklist btbcm$/# blacklist btbcm/" "$R/$P"'
faute "hci_uart dans modules-load.d" 'mkdir -p "$R/etc/modules-load.d" && echo hci_uart > "$R/etc/modules-load.d/bt.conf"'
faute "options btbcm dans usr/lib/modprobe.d" 'mkdir -p "$R/usr/lib/modprobe.d" && echo "options btbcm x=1" > "$R/usr/lib/modprobe.d/bt.conf"'
faute "bt.on absent de l'image" 'rm "$R/etc/ztos/bt.on"'
faute "bt.on non vide" 'echo 1 > "$R/etc/ztos/bt.on"'
faute "bt.on en lien" 'rm "$R/etc/ztos/bt.on" && ln -s /dev/null "$R/etc/ztos/bt.on"'
faute "bt.on pas en 644" 'chmod 600 "$R/etc/ztos/bt.on"'
faute "bt.off dans l'image" ': > "$R/etc/ztos/bt.off"'
faute "bt.off dans /var/lib/ztos de l'image" 'mkdir -p "$R/var/lib/ztos" && : > "$R/var/lib/ztos/bt.off"'
faute "bt.off lu après bt.on" 'awk '"'"'/if interrupteur bt.off > \/dev\/null; then echo off; return; fi/{o=$0; next} {print} /if interrupteur bt.on > \/dev\/null; then echo on; else echo dry; fi/{print o}'"'"' "$R/$S" > "$R/x" && cat "$R/x" > "$R/$S"'
faute "bt.hcd dans l'image" 'echo murata > "$R/etc/ztos/bt.hcd"'
faute "bt.lpm dans l'image" ': > "$R/etc/ztos/bt.lpm"'
faute "bt.on dans /var/lib/ztos de l'image" 'mkdir -p "$R/var/lib/ztos" && : > "$R/var/lib/ztos/bt.on"'
faute "bt.hcd dans /var/lib/ztos de l'image" 'mkdir -p "$R/var/lib/ztos" && echo murata > "$R/var/lib/ztos/bt.hcd"'
faute "les données plus lues (ZB_DONNEES retiré)" 'sed -i "s|^ZB_DONNEES=.*|ZB_DONNEES=/etc/ztos|" "$R/$S"'
faute "bt.off des données plus lu en premier" 'sed -i "s|if interrupteur bt.off > /dev/null; then echo off; return; fi|true|" "$R/$S"'
faute "un .hcd dans l'image" ': > "$R/usr/lib/firmware/brcm/BCM4362A2.hcd"'
faute "zbt-b1lte non activé" 'rm "$R/$SD/multi-user.target.wants/zbt-b1lte.service"'
faute "garde non activée" 'rm "$R/$SD/graphical.target.wants/zbt-b1lte-ok.service"'
faute "zbt-b1lte-attach.service revenu" 'printf "[Service]\nExecStart=/usr/bin/btattach -B /dev/ttySAC1 -P bcm\n" > "$R/$SD/zbt-b1lte-attach.service"'
faute "zbt-b1lte-attach lié" 'ln -s /etc/systemd/system/zbt-b1lte-attach.service "$R/$SD/multi-user.target.wants/zbt-b1lte-attach.service"'
faute "zbt-b1lte après bluetooth.service" 'sed -i "/^Before=bluetooth.service$/d" "$R/$SD/zbt-b1lte.service"'
faute "garde levée avant greetd" 'sed -i "s/^After=greetd.service /After=/" "$R/$SD/zbt-b1lte-ok.service"'
faute "réel par défaut" 'sed -i "s/else echo dry; fi/else echo on; fi/" "$R/$S"'
faute "sans garde commune" 'sed -i "s|/usr/local/lib/ztos/zgarde-b1lte|/nulle/part|" "$R/$S"'
faute "/efs monté sans ro" 'sed -i "s/-o ro,noload,nodev,nosuid,noexec/-o noload,nodev,nosuid,noexec/" "$R/$S"'
faute "un second montage" 'sed -i "s|^\tlocal p n dev u L M a s ok=1$|\tlocal p n dev u L M a s ok=1; \$ZB_MOUNT /x /y|" "$R/$S"'
faute "une écriture devmem" 'echo "\$ZB_DEVMEM 0x15c30104 32 1" >> "$R/$S"'
faute "btattach revenu dans le script" 'echo "btattach -B /dev/ttySAC1 -P bcm" >> "$R/$S"'
faute "rmmod" 'echo "rmmod btbcm" >> "$R/$S"'
faute "autre nom de micrologiciel" 'sed -i "s|^FW_NOM=BCM4362A2.hcd$|FW_NOM=BCM.hcd|" "$R/$S"'
faute "zbt-b1lte pas exécutable" 'chmod 644 "$R/$S"'
faute "main.conf absent (AutoEnable vrai par défaut)" 'rm "$R/etc/bluetooth/main.conf"'
faute "AutoEnable=true" 'sed -i "s/^AutoEnable=false$/AutoEnable=true/" "$R/etc/bluetooth/main.conf"'
faute "AutoEnable en commentaire" 'sed -i "s/^AutoEnable=false$/#AutoEnable=false/" "$R/etc/bluetooth/main.conf"'
faute "deux AutoEnable" 'echo AutoEnable=true >> "$R/etc/bluetooth/main.conf"'
faute "visible d'office" 'printf "[General]\nDiscoverable=true\n" >> "$R/etc/bluetooth/main.conf"'

echo "--- B : choix_bt, choix_bt_vitesse et controle_dtb_bt (build-boot-b1lte.sh)"
BB=$SRC/scripts/build-boot-b1lte.sh
sed -n '/^# >>> bt$/,/^# <<< bt$/p' "$BB" > "$T/bt.sh"
grep -q '^choix_bt()' "$T/bt.sh" && grep -q '^choix_bt_vitesse()' "$T/bt.sh" && grep -q '^controle_dtb_bt()' "$T/bt.sh" && pass "B fonctions tirées de build-boot" || fail "B extraction"
# shellcheck source=/dev/null
. "$T/bt.sh"
cb() { choix_bt "$@" 2>/dev/null; }
[ "$(cb "" root "" 0)" = 0 ] && [ "$(cb 0 rescue1 "" 1)" = 0 ] && pass "B BT vide ou 0 : 0" || fail "B défaut"
[ "$(cb 1 root 200000000 1)" = 1 ] && pass "B BT=1 root (ou sysdata) 200 MHz, PERIC=1 : 1" || fail "B BT=1"
for c in "1 root '' 1" "1 root 26000 1" "1 root 0100000000 1" "1 root 400000001 1" "1 root 1e8 1" "1 rescue2c 100000000 1" \
	"2 root 100000000 1" "0 root 100000000 1" "1 root 200000000 0" "1 root 200000000 ''"; do
	eval "set -- $c"
	cb "$@" >/dev/null && fail "B choix_bt accepte « $c »" || pass "B choix_bt refuse « $c »"
done
cv() { choix_bt_vitesse "$@" 2>/dev/null; }
[ "$(cv 1 "")" = 3000000 ] && [ "$(cv 1 3000000)" = 3000000 ] && [ "$(cv 1 115200)" = 115200 ] && cv 0 "" >/dev/null && [ -z "$(cv 0 "")" ] &&
	pass "B vitesse : 3000000 par défaut, 115200 en repli, rien sans BT" || fail "B vitesse"
for c in "1 921600" "1 4000000" "1 abc" "0 115200" "0 3000000"; do
	eval "set -- $c"
	cv "$@" >/dev/null && fail "B choix_bt_vitesse accepte « $c »" || pass "B choix_bt_vitesse refuse « $c »"
done
KSRC=${KSRC:-$HOME/src/b1-build/linux-7.3.7}
if command -v dtc >/dev/null && command -v fdtget >/dev/null && command -v cpp >/dev/null && [ -d "$KSRC/include/dt-bindings" ]; then
	dtb() {	# dtb SORTIE [AJOUT...] : le DTS du dépôt, USB, MUIC, touches, PERIC, puis les lignes AJOUT
		local o=$1 d; shift
		d=$(mktemp -d "$T/dt.XXXXXX")
		cp "$SRC"/kernel/beyond1lte/exynos9820*.dts* "$d/"
		printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n#include "exynos9820-beyond1lte-keys.dtsi"\n#include "exynos9820-beyond1lte-peric.dtsi"\n' >> "$d/exynos9820-beyond1lte.dts"
		printf '%s\n' "$@" >> "$d/exynos9820-beyond1lte.dts"
		cpp -nostdinc -I"$d" -I"$KSRC/include" -I"$KSRC/scripts/dtc/include-prefixes" -undef -D__DTS__ \
			-x assembler-with-cpp "$d/exynos9820-beyond1lte.dts" > "$d/pp" 2> "$d/err" &&
			dtc -q -I dts -O dtb -o "$o" "$d/pp" 2>> "$d/err"
	}
	A='#define BT_UART_HZ 200000000' V='#define BT_MAX_SPEED 3000000' I='#include "exynos9820-beyond1lte-bt.dtsi"'
	dtb "$T/b0.dtb" && controle_dtb_bt "$T/b0.dtb" 0 "" "" && pass "B DTB sans BT : accepté avec BO=0 (CMGP désactivé)" || fail "B DTB sans BT"
	controle_dtb_bt "$T/b0.dtb" 1 200000000 3000000 2>/dev/null && fail "B DTB sans BT accepté avec BO=1" || pass "B DTB sans BT refusé avec BO=1"
	dtb "$T/b1.dtb" "$A" "$V" "$I" && controle_dtb_bt "$T/b1.dtb" 1 200000000 3000000 && pass "B DTB avec le dtsi (200 MHz, 3 Mbit/s) : accepté" || fail "B DTB avec le dtsi"
	controle_dtb_bt "$T/b1.dtb" 1 100000000 3000000 2>/dev/null && fail "B autre fréquence acceptée" || pass "B autre fréquence que BT_UART_HZ : refusée"
	controle_dtb_bt "$T/b1.dtb" 1 200000000 115200 2>/dev/null && fail "B autre vitesse acceptée" || pass "B autre vitesse que BT_MAX_SPEED : refusée"
	controle_dtb_bt "$T/b1.dtb" 0 "" "" 2>/dev/null && fail "B nœuds acceptés avec BO=0" || pass "B nœuds présents avec BO=0 : refusés"
	dtb "$T/b2.dtb" "$A" '#define BT_MAX_SPEED 115200' "$I" && controle_dtb_bt "$T/b2.dtb" 1 200000000 115200 && pass "B DTB en repli 115200 : accepté" || fail "B DTB 115200"
	dtb "$T/x.dtb" "$V" "$I" && fail "B dtsi sans BT_UART_HZ compilé" || pass "B dtsi sans BT_UART_HZ : erreur de cpp"
	dtb "$T/x.dtb" "$A" "$I" && fail "B dtsi sans BT_MAX_SPEED compilé" || pass "B dtsi sans BT_MAX_SPEED : erreur de cpp"
	bfaute() {	# bfaute DESCRIPTION LIGNES...
		local q=$1; shift
		dtb "$T/f.dtb" "$A" "$V" "$I" "$@" || { fail "B faute non compilée : $q"; return; }
		controle_dtb_bt "$T/f.dtb" 1 200000000 3000000 2>/dev/null && fail "B controle_dtb_bt accepte : $q" || pass "B controle_dtb_bt refuse : $q"
	}
	bfaute "un état qui nomme gpm12-0" '&pinctrl_cmgp { x: x-pins { samsung,pins = "gpm12-0"; samsung,pin-function = <2>; }; };'
	bfaute "un état qui nomme gpm13-0 ailleurs" '&pinctrl_alive { y-pins { samsung,pins = "gpm13-0"; }; };'
	bfaute "le banc gpm13 référencé" '&uart_bt { bluetooth { reset-gpios = <&gpm13 0 0>; }; };'
	bfaute "un état par défaut sur le CMGP" '&pinctrl_cmgp { pinctrl-names = "default"; pinctrl-0 = <&bt_en_pins>; };'
	bfaute "CMGP désactivé" '&pinctrl_cmgp { status = "disabled"; };'
	bfaute "un banc gpm sur une autre SPI" '&gpm20 { interrupts = <GIC_SPI 200 IRQ_TYPE_LEVEL_HIGH>; };'
	bfaute "PERIC0 désactivé" '&pinctrl_peric0 { status = "disabled"; };'
	bfaute "port : autre compatible" '&uart_bt { compatible = "samsung,exynos850-uart"; };'
	bfaute "port : reg 0x100 (chevauche l'USI)" '&uart_bt { reg = <0x10840000 0x100>; };'
	bfaute "port : sans uart-has-rtscts" '&uart_bt { /delete-property/ uart-has-rtscts; };'
	bfaute "port : FIFO 64" '&uart_bt { samsung,uart-fifosize = <64>; };'
	bfaute "port : deux enfants" '&uart_bt { autre { compatible = "x"; }; };'
	bfaute "puce : autre compatible" '&uart_bt { bluetooth { compatible = "brcm,bcm4345c5"; }; };'
	bfaute "puce : extinction sur gpm9" '&uart_bt { bluetooth { shutdown-gpios = <&gpm9 0 0>; }; };'
	bfaute "puce : extinction active bas" '&uart_bt { bluetooth { shutdown-gpios = <&gpm8 0 1>; }; };'
	bfaute "puce : réveil du téléphone sur front descendant" '&uart_bt { bluetooth { interrupts = <3 IRQ_TYPE_EDGE_FALLING>; }; };'
	bfaute "puce : sans host-wakeup" '&uart_bt { bluetooth { /delete-property/ interrupt-names; }; };'
	bfaute "puce : une alimentation en plus" '&uart_bt { bluetooth { vbat-supply = <&gpm8>; }; };'
	bfaute "état bt-en tiré vers le haut" '&bt_en_pins { samsung,pin-pud = <3>; };'
	bfaute "état du port sans rappel haut" '&bt_uart_pins { samsung,pin-pud = <0>; };'
	bfaute "état bt-wake sans tenue en veille" '&bt_wake_pins { /delete-property/ samsung,pin-con-pdn; };'
	bfaute "USI en mode I2C" '&usi_uart_bt { samsung,mode = <USI_MODE_I2C>; };'
	bfaute "USI sans clkreq-on" '&usi_uart_bt { /delete-property/ samsung,clkreq-on; };'
	bfaute "syscon plus large qu'un mot" '&sysreg_usi_uart_bt { reg = <0x10821000 0x1000>; };'
	bfaute "un nœud usi@10821000" '&soc { usi@10821000 { compatible = "samsung,exynos-usi-v2"; reg = <0x10821000 4>; }; };'
	bfaute "alias serial1 ailleurs" '/ { aliases { serial1 = &pinctrl_alive; }; };'
	bfaute "alias pinctrl2 ailleurs" '/ { aliases { pinctrl2 = &pinctrl_peric0; }; };'
	bfaute "horloge à une autre fréquence" '&uart_bt_ipclk { clock-frequency = <100000000>; };'
else
	av "B DTB non compilé (dtc, fdtget, cpp ou $KSRC/include absents ; KSRC)"
fi
grep -qx '\[ "\$BO" = 0 \] || printf '"'"'#define BT_UART_HZ %s\\n#define BT_MAX_SPEED %s\\n#include "exynos9820-beyond1lte-bt.dtsi"\\n'"'"' "\$BT_UART_HZ" "\$BV" >> "\$E/\$DTS"' "$BB" &&
	pass "B build-boot inclut le dtsi seulement avec BT=1, après sa fréquence et sa vitesse" || fail "B inclusion du dtsi"
grep -qx 'BO=$(choix_bt "${BT:-0}" "$PROFILE" "${BT_UART_HZ:-}" "$PE") || exit 1' "$BB" && grep -qx 'BV=$(choix_bt_vitesse "$BO" "${BT_MAX_SPEED:-}") || exit 1' "$BB" &&
	pass "B build-boot passe PERIC et la vitesse aux choix" || fail "B appels des choix"
grep -qx 'controle_dtb_bt "\$DTB" "\$BO" "\${BT_UART_HZ:-}" "\$BV" || exit 1' "$BB" && pass "B build-boot relit le DTB construit" || fail "B relecture du DTB"
grep -qF 'SERIAL_DEV_CTRL_TTYPORT=y EXYNOS_USI=y MFD_SYSCON=y PINCTRL_EXYNOS_ARM64=y' "$BB" && grep -qF 'SERIAL_DEV_BUS=y' "$BB" &&
	pass "B build-boot exige serdev, USI, syscon et pinctrl intégrés" || fail "B options intégrées"
grep -qF "grep -v '^> CONFIG_BT_'" "$BB" && grep -qF 'root : le Bluetooth change des options intégrées hors BT_' "$BB" &&
	pass "B build-boot refuse un changement d'option intégrée hors BT_" || fail "B refus =y"
grep -qF 'zboot.bt interdit sur la ligne de commande' "$BB" && pass "B zboot.bt interdit dans la ligne de commande du BOOT" || fail "B zboot.bt"
BI=$SRC/scripts/build-b1lte-image.sh
. <(sed -n 's/^\t\(BT_MODS="[^"]*"\)$/\1/p' "$BB"); . <(grep '^MODS_BT=' "$BI")
[ -n "${BT_MODS:-}" ] && [ "$BT_MODS" = "$MODS_BT" ] && pass "B le lot Bluetooth est le même dans build-boot et build-b1lte-image ($MODS_BT)" || fail "B lots différents : « ${BT_MODS:-} » / « $MODS_BT »"
for m in bluetooth btbcm hci_uart; do grep -qw "$m.ko" <<<"$MODS_BT" || fail "B $m.ko hors du lot"; done

echo
echo "== $OK OK, $KO KO, $AV AV"
[ "$KO" = 0 ]
