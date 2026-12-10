#!/bin/bash
# test-zbt-b1lte : essai à vide de zbt-b1lte (Bluetooth, ztOS 0.5, branche
# bluetooth-05) et de controle_bt (layer.sh). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-06.
#
#   bash scripts/test-zbt-b1lte.sh
#
# Rapide, sans root ni matériel : faux /sys, /dev, /run, /etc/ztos ; faux
# devmem (une mémoire de fichiers, chaque écriture notée ; ZT_FIGE : une
# adresse qui ne garde pas ce qu'on y écrit), faux modprobe, systemctl (start
# de zbt-b1lte-attach fait apparaître hci0, sauf ZT_HCI=-), btmgmt, btattach,
# losetup, blockdev (ZT_RO, ZT_TAILLE), blkid (ZT_TYPE), mount et umount (la
# fausse EFS : ZT_EFS/<partition>/bluetooth/bt_addr). Adresse d'essai
# inventée (02:00:5e:…, plage de documentation), jamais une vraie.
# La garde commune vient de systeme-05 (zgarde-b1lte) : ZB_GARDE_LIB_TEST, par
# défaut celle de la couche du dépôt ; absente : les cas qui en ont besoin
# sont SAUTÉS (AV) et le dit.
# Cas :
#   T  le texte : simulation par défaut, garde commune, /efs en lecture seule
#   D  simulation (défaut) : aucun appel à devmem, modprobe, losetup, mount,
#      systemctl, btmgmt ; aucun lien ; aucune marque
#   F  interrupteurs : bt.off, zboot.bt=off, bt.off l'emporte sur zboot.bt=on
#   O  réel : ordre des écritures (broches, USI, BT_WAKE puis BT_EN), relues ;
#      lien BCM.hcd ; modules ; btattach ; hci0 ; btmgmt public-addr ;
#      adresse dans /run (0600) et JAMAIS au journal ; registres déjà bons :
#      rien d'écrit ; relecture fausse : arrêt avant tout module ; modules,
#      adresse, .hcd absents : rien d'écrit ; loop pas en lecture seule ;
#      deux partitions « efs » : « sec_efs » lue ; adresse mal formée
#   G  garde : 1er échec (batterie inconnue) nouvel essai, 2e bloque ;
#      coupure (batterie 3 %) pas comptée ; « bloque » : rien
#   I  interface-atteinte : garde levée seulement si chargé et hci0 là
#   L  lire : aucune écriture ; portes fermées : USI non lu ; adresse masquée
#   C  controle_bt (tiré tel quel de layer.sh) : la couche passe ; fautes
#      refusées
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
KREL=7.3.7-ztos0.5.1-beyond1lte

B=$T/bin; mkdir -p "$B"
cat > "$B/devmem" <<'EOF'
#!/bin/bash
f=$Z/mem/$(printf '%x' "$(($1))")
if [ $# -ge 3 ]; then
	echo "W $(printf '0x%08x' "$(($1))") $3" >> "$Z/appels"
	[ "${ZT_FIGE:-}" = "$(printf '0x%08x' "$(($1))")" ] || printf '0x%08X\n' "$(($3))" > "$f"
	exit 0
fi
echo "R $(printf '0x%08x' "$(($1))")" >> "$Z/lectures"
[ -f "$f" ] && cat "$f" || echo 0x00000000
EOF
for c in modprobe btmgmt btattach; do
	printf '#!/bin/bash\necho "%s $*" >> "$Z/appels"\n' "$c" > "$B/$c"
done
cat > "$B/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$Z/appels"
[ "${ZT_HCI:-}" = - ] || mkdir -p "$Z/sys/class/bluetooth/hci0"
EOF
cat > "$B/losetup" <<'EOF'
#!/bin/bash
echo "losetup $*" >> "$Z/appels"
[ "$1" = -f ] && echo "$Z/dev/loop9"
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
chmod 755 "$B"/*

neuf() {	# un faux téléphone dans $Z
	Z=$(mktemp -d "$T/z.XXXXXX"); export Z
	mkdir -p "$Z"/{mem,sys,dev,run,ztos,etat,fw/brcm,mod/$KREL/extra,batt}
	: > "$Z/appels"; : > "$Z/lectures"; : > "$Z/kmsg"
	echo "console=tty0 root=LABEL=ZR_ARCH" > "$Z/cmdline"
	for m in bluetooth btbcm hci_uart; do : > "$Z/mod/$KREL/extra/$m.ko"; done
	for h in semco_sem semco murata; do echo x > "$Z/fw/brcm/bcm4375B1_$h.hcd"; done
	: > "$Z/dev/ttySAC1"
	mkdir -p "$Z/sys/class/tty/ttySAC1/device" "$Z/of/soc@0/serial@10840000"
	ln -s "$Z/of/soc@0/serial@10840000" "$Z/sys/class/tty/ttySAC1/device/of_node"
	for p in "sda3 efs" "sda7 sec_efs" "sda25 system"; do
		set -- $p
		mkdir -p "$Z/sys/class/block/$1"; printf 'DEVNAME=%s\nPARTNAME=%s\n' "$1" "$2" > "$Z/sys/class/block/$1/uevent"
		: > "$Z/dev/$1"
	done
	export ZT_EFS=$Z/efs
	mkdir -p "$ZT_EFS/efs/bluetooth"; echo "$ADR" | tr -d ':' > "$ZT_EFS/efs/bluetooth/bt_addr"
	# registres : portes ouvertes, broches et USI comme après S-Boot (d'essai)
	mem 0x10802094 0x00300000; mem 0x1080209c 0x00300000; mem 0x10802098 0x00300000
	mem 0x158500a0 0x00001111; mem 0x10821000 0x00000000; mem 0x108400c4 0x00000001
	mem 0x104300c0 0x22222220; mem 0x104300c4 0x000000fe; mem 0x15c30100 0x00000000; mem 0x15c30104 0x00000000
}
mem() { printf '0x%08X\n' "$(($2))" > "$Z/mem/$(printf '%x' "$(($1))")"; }
lmem() { cat "$Z/mem/$(printf '%x' "$(($1))")"; }
zb() {	# zb ARG : zbt-b1lte dans le faux téléphone, sortie dans $Z/sortie
	PATH=$B:$PATH ZB_CMDLINE=$Z/cmdline ZB_ZTOS=$Z/ztos ZB_ETAT=$Z/etat ZB_RUN=$Z/run ZB_SYS=$Z/sys \
		ZB_DEV=$Z/dev ZB_KREL=$KREL ZB_MODULES=$Z/mod ZB_FW=$Z/fw ZB_MODPROBE=$B/modprobe ZB_DEVMEM=$B/devmem \
		ZB_SYSTEMCTL=$B/systemctl ZB_BTMGMT=$B/btmgmt ZB_BTATTACH=$B/btattach ZB_LOSETUP=$B/losetup \
		ZB_BLOCKDEV=$B/blockdev ZB_BLKID=$B/blkid ZB_MOUNT=$B/mount ZB_UMOUNT=$B/umount ZB_SYNC=true \
		ZB_SLEEP=true ZB_KMSG=$Z/kmsg ZB_ATTENTE=2 ZB_GARDE_LIB=$LIB \
		ZGARDE_BATT=$Z/batt ZGARDE_ATTENTE=0 ZGARDE_SYNC=true \
		bash "$ZBT" "$@" > "$Z/sortie" 2>&1
	echo $? > "$Z/code"
}
ecr() { grep '^W ' "$Z/appels" | cut -d' ' -f2,3 | paste -sd' '; }
sans_adr() {	# l'adresse en clair nulle part (sortie, journal du noyau, appels hors btmgmt)
	! grep -qiE "$ADR|${ADR//:/}" "$Z/sortie" "$Z/kmsg" && ! grep -v '^btmgmt ' "$Z/appels" | grep -qiE "$ADR|${ADR//:/}"
}
GARDE=1; [ -r "$LIB" ] || { GARDE=; av "garde commune absente ($LIB) : cas O, G, I sautés (systeme-05 pas encore fusionnée ; ZB_GARDE_LIB_TEST)"; }

echo "--- T : le texte"
bash -n "$ZBT" && pass "T syntaxe" || fail "T syntaxe"
code=$(grep -v '^[[:space:]]*#' "$ZBT")
grep -qF 'if [ -e "$ZB_ZTOS/bt.on" ]; then echo on; else echo dry; fi' <<<"$code" && pass "T simulation par défaut (dry sans bt.on)" || fail "T défaut"
grep -qF 'ZB_GARDE_LIB=${ZB_GARDE_LIB:-/usr/local/lib/ztos/zgarde-b1lte}' <<<"$code" && pass "T garde commune de systeme-05" || fail "T garde"
[ "$(grep -c '\$ZB_DEVMEM "\$a" 32 "' <<<"$code")" = 1 ] && pass "T une seule écriture devmem (dans champ)" || fail "T écritures devmem"
grep -qF -- '-t ext4 -o ro,noload,nodev,nosuid,noexec' <<<"$code" && pass "T /efs : ro,noload" || fail "T montage"

echo "--- C : capture brute, en simulation (bt.capture posé, pas de bt.on)"
neuf; touch "$Z/ztos/bt.capture"; zb charger
[ "$(cat "$Z/code")" = 0 ] && [ ! -s "$Z/appels" ] && [ ! -s "$Z/lectures" ] && pass "C aucun appel, aucune lecture" ||
	fail "C appels : $(paste -sd'|' "$Z/appels") $(paste -sd'|' "$Z/lectures")"
grep -q 'capture brute sur .*ttySAC1 (115200 8N1, RTS/CTS) : deux fois 01 03 0c 00' "$Z/sortie" && grep -q 'BT_EN = 0 ; ni module, ni btattach' "$Z/sortie" &&
	grep -q 'simulation terminee' "$Z/sortie" && ! grep -q 'modprobe' "$Z/sortie" && pass "C la capture est dite, sans modprobe ni btattach" || fail "C sortie : $(cat "$Z/sortie")"
code=$(cat "$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zbt-b1lte")
[ "$(grep -c "printf '.001.003.014.000' >&7" <<<"$code")" = 1 ] && [ "$(grep -c '>&7' <<<"$code")" = 1 ] && pass "C un seul envoi sur le port : 01 03 0c 00 (HCI_Reset)" || fail "C envois"

echo "--- D : simulation (défaut)"
neuf; zb charger
[ "$(cat "$Z/code")" = 0 ] && [ ! -s "$Z/appels" ] && [ ! -s "$Z/lectures" ] && pass "D aucun appel (ni devmem, ni modprobe, ni losetup, ni mount, ni systemctl, ni btmgmt)" ||
	fail "D appels : $(paste -sd'|' "$Z/appels") $(paste -sd'|' "$Z/lectures")"
[ ! -e "$Z/fw/brcm/BCM.hcd" ] && [ -z "$(ls "$Z/etat")" ] && [ ! -e "$Z/run/zbt-b1lte.charge" ] && pass "D ni lien, ni marque, ni « chargé »" || fail "D traces"
grep -q 'SIMULATION (defaut)' "$Z/sortie" && grep -q 'simulation : BT_EN = 1 : 0x15c30104 champ 0x00000001 <- 0x00000001' "$Z/sortie" &&
	grep -q 'simulation terminee : rien n.a ete fait' "$Z/sortie" && pass "D chaque étape dite (BT_EN compris)" || fail "D sortie : $(cat "$Z/sortie")"
grep -q 'zbt-b1lte: simulation terminee' "$Z/kmsg" && pass "D aussi au journal du noyau" || fail "D kmsg"

echo "--- F : interrupteurs"
neuf; : > "$Z/ztos/bt.off"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F bt.off : rien" || fail "F bt.off"
neuf; echo "console=tty0 zboot.bt=off" > "$Z/cmdline"; : > "$Z/ztos/bt.on"; zb charger
[ ! -s "$Z/appels" ] && grep -q desactive "$Z/sortie" && pass "F zboot.bt=off l'emporte sur bt.on" || fail "F zboot.bt=off"
neuf; echo "console=tty0 zboot.bt=on" > "$Z/cmdline"; : > "$Z/ztos/bt.off"; zb charger
[ ! -s "$Z/appels" ] && pass "F bt.off l'emporte sur zboot.bt=on" || fail "F bt.off/zboot.bt=on"
neuf; echo "console=tty0 zboot.bt=dry" > "$Z/cmdline"; : > "$Z/ztos/bt.on"; zb charger
[ ! -s "$Z/appels" ] && grep -q SIMULATION "$Z/sortie" && pass "F zboot.bt=dry l'emporte sur bt.on" || fail "F zboot.bt=dry"

if [ -n "$GARDE" ]; then
echo "--- O : réel"
neuf; : > "$Z/ztos/bt.on"; zb charger
attendu="0x158500a0 0x00002222 0x10821000 0x00000001 0x108400c4 0x00000000 0x108400c8 0x00000002 0x104300c0 0x22222221 0x104300c4 0x000000ff 0x15c30100 0x00000001 0x15c30104 0x00000001"
[ "$(ecr)" = "$attendu" ] && pass "O écritures : gpq0 fonction 2, USI UART, USI hors reset, USI_OPTION (CLKREQ_ON), BT_WAKE (sortie, 1), puis BT_EN (sortie, 1) ; voisins gardés" ||
	fail "O écritures : $(ecr)"
[ "$(grep -E '^(modprobe|systemctl|btmgmt)' "$Z/appels" | paste -sd'|')" = "modprobe bluetooth|modprobe btbcm|modprobe hci_uart|systemctl start zbt-b1lte-attach.service|btmgmt --index 0 power off|btmgmt --index 0 public-addr $ADR" ] &&
	pass "O modules, btattach, btmgmt public-addr (contrôleur éteint d'abord)" || fail "O appels : $(grep -E '^(modprobe|systemctl|btmgmt)' "$Z/appels" | paste -sd'|')"
[ "$(readlink "$Z/fw/brcm/BCM.hcd")" = bcm4375B1_semco_sem.hcd ] && pass "O brcm/BCM.hcd -> bcm4375B1_semco_sem.hcd (défaut)" || fail "O lien"
[ "$(cat "$Z/run/zbt-b1lte/adresse" 2>/dev/null)" = "$ADR" ] && [ "$(stat -c %a "$Z/run/zbt-b1lte/adresse")" = 600 ] &&
	[ "$(stat -c %a "$Z/run/zbt-b1lte")" = 700 ] && pass "O adresse dans /run, 0600 (dossier 0700)" || fail "O adresse /run"
sans_adr && grep -q 'adresse posee (xx:xx:xx:xx:xx:xx)' "$Z/sortie" && pass "O adresse jamais en clair (sortie, journal du noyau)" || fail "O adresse en clair"
grep -q '^losetup -r ' "$Z/appels" && grep -q '^blockdev --getro ' "$Z/appels" && grep -q '^mount -t ext4 -o ro,noload,nodev,nosuid,noexec ' "$Z/appels" &&
	grep -q '^umount ' "$Z/appels" && grep -q '^losetup -d ' "$Z/appels" && pass "O /efs : loop -r, getro, ro,noload, puis démonté et rendu" || fail "O efs : $(paste -sd'|' "$Z/appels")"
[ -e "$Z/run/zbt-b1lte.charge" ] && [ -e "$Z/etat/en-cours" ] && grep -q '^batterie' "$Z/etat/en-cours" && pass "O « chargé », marque en-cours (avec la batterie)" || fail "O marque"

neuf; : > "$Z/ztos/bt.on"
mem 0x158500a0 0x00002222; mem 0x10821000 0x1; mem 0x108400c4 0x0; mem 0x108400c8 0x2; mem 0x104300c0 0x22222221; mem 0x104300c4 0xff; mem 0x15c30100 0x1; mem 0x15c30104 0x1
zb charger
[ -z "$(ecr)" ] && grep -q 'BT_EN = 1 : 0x15c30104 = 0x00000001 : deja bon' "$Z/sortie" && pass "O registres déjà bons : rien d'écrit" || fail "O déjà bons : $(ecr)"

neuf; : > "$Z/ztos/bt.on"; export ZT_FIGE=0x10821000; zb charger; unset ZT_FIGE
! grep -q '^modprobe' "$Z/appels" && grep -q 'ECRITURE NON CONFIRMEE' "$Z/sortie" && [ ! -e "$Z/etat/en-cours" ] &&
	! grep -q '0x15c30104' <<<"$(ecr)" && pass "O relecture fausse (USI) : arrêt, BT_EN jamais écrit, aucun module, marque retirée" || fail "O figé : $(ecr) / $(cat "$Z/sortie")"

neuf; : > "$Z/ztos/bt.on"; rm "$Z/mod/$KREL/extra/btbcm.ko"; zb charger
[ -z "$(ecr)" ] && ! grep -q '^modprobe' "$Z/appels" && grep -q 'pas de btbcm.ko' "$Z/sortie" && [ ! -e "$Z/etat/en-cours" ] &&
	pass "O module absent : rien d'écrit, marque retirée" || fail "O module absent"
neuf; : > "$Z/ztos/bt.on"; rm "$Z/efs/efs/bluetooth/bt_addr"; zb charger
[ -z "$(ecr)" ] && grep -q 'adresse introuvable' "$Z/sortie" && pass "O adresse absente (efs et sec_efs) : rien d'écrit" || fail "O adresse absente : $(ecr)"
neuf; : > "$Z/ztos/bt.on"; echo murata > "$Z/ztos/bt.hcd"; zb charger
[ "$(readlink "$Z/fw/brcm/BCM.hcd")" = bcm4375B1_murata.hcd ] && pass "O bt.hcd murata : lien vers murata" || fail "O murata"
neuf; : > "$Z/ztos/bt.on"; echo autre > "$Z/ztos/bt.hcd"; zb charger
[ -z "$(ecr)" ] && grep -q 'inconnu' "$Z/sortie" && pass "O bt.hcd inconnu : refusé, rien d'écrit" || fail "O hcd inconnu"
neuf; : > "$Z/ztos/bt.on"; rm "$Z/fw/brcm/bcm4375B1_semco_sem.hcd"; zb charger
[ -z "$(ecr)" ] && grep -q 'micrologiciel absent' "$Z/sortie" && pass "O .hcd absent : rien d'écrit" || fail "O hcd absent"
neuf; : > "$Z/ztos/bt.on"; export ZT_RO=0; zb charger; unset ZT_RO
! grep -q '^mount' "$Z/appels" && grep -q '^losetup -d' "$Z/appels" && [ -z "$(ecr)" ] && pass "O loop pas en lecture seule : aucun montage, losetup -d, rien d'écrit" || fail "O ro"
neuf; : > "$Z/ztos/bt.on"; mkdir -p "$Z/sys/class/block/sda4"; printf 'DEVNAME=sda4\nPARTNAME=EFS\n' > "$Z/sys/class/block/sda4/uevent"
mkdir -p "$Z/efs/sec_efs/bluetooth"; echo "0x${ADR//:/}" > "$Z/efs/sec_efs/bluetooth/bt_addr"; zb charger
grep -q "public-addr $ADR" "$Z/appels" && grep -q '2 partition(s) PARTNAME=efs' "$Z/sortie" && pass "O deux « efs » : refusée, adresse lue dans sec_efs (forme 0x…)" || fail "O deux efs : $(cat "$Z/sortie")"
neuf; : > "$Z/ztos/bt.on"; echo "zz:00:5e:10:20:30" > "$Z/efs/efs/bluetooth/bt_addr"; zb charger
[ -z "$(ecr)" ] && grep -q 'adresse introuvable' "$Z/sortie" && pass "O adresse mal formée : refusée" || fail "O adresse mal formée"
neuf; : > "$Z/ztos/bt.on"; echo "000000000000" > "$Z/efs/efs/bluetooth/bt_addr"; zb charger
[ -z "$(ecr)" ] && pass "O adresse nulle : refusée" || fail "O adresse nulle"
neuf; : > "$Z/ztos/bt.on"; rm "$Z/sys/class/tty/ttySAC1/device/of_node"; zb charger
[ -z "$(ecr)" ] && grep -q 'pas relie a serial@10840000' "$Z/sortie" && pass "O ttySAC1 sans le nœud serial@10840000 : rien d'écrit" || fail "O tty"
neuf; : > "$Z/ztos/bt.on"; export ZT_HCI=-; zb charger; unset ZT_HCI
grep -q 'pas de hci0' "$Z/sortie" && ! grep -q '^btmgmt' "$Z/appels" && [ ! -e "$Z/run/zbt-b1lte.charge" ] && pass "O pas de hci0 : arrêt propre, pas de btmgmt" || fail "O hci0"

echo "--- G : garde"
neuf; : > "$Z/ztos/bt.on"; printf '2026-12-06 10:00:00\nbatterie inconnue\n' > "$Z/etat/en-cours"; zb charger
grep -q '1er echec, nouvel essai' "$Z/sortie" && [ "$(cat "$Z/etat/echecs")" = 1 ] && [ -n "$(ecr)" ] && pass "G 1er échec : nouvel essai (echecs=1)" || fail "G 1er : $(cat "$Z/sortie")"
: > "$Z/appels"; rm -f "$Z/run/zbt-b1lte.charge"; zb charger
grep -q '2e echec de suite, BLOQUE' "$Z/sortie" && [ -e "$Z/etat/bloque" ] && [ -z "$(ecr)" ] && pass "G 2e échec de suite : bloque, rien d'écrit" || fail "G 2e : $(cat "$Z/sortie")"
: > "$Z/appels"; zb charger
grep -q '^zbt-b1lte: BLOQUE' "$Z/sortie" && [ ! -s "$Z/appels" ] && pass "G bloque : rien" || fail "G bloque"
neuf; : > "$Z/ztos/bt.on"; printf '2026-12-06 10:00:00\nbatterie capacity=3 online=0 voltage_now=3350000\n' > "$Z/etat/en-cours"; zb charger
grep -q "coupure d'alimentation" "$Z/sortie" && [ ! -e "$Z/etat/echecs" ] && [ -e "$Z/etat/coupure" ] && [ -n "$(ecr)" ] && pass "G coupure (3 %) : pas un échec, chargé" || fail "G coupure : $(cat "$Z/sortie")"

echo "--- I : interface atteinte"
neuf; : > "$Z/ztos/bt.on"; zb charger; zb interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && grep -q 'garde levee' "$Z/sortie" && pass "I chargé et hci0 : garde levée" || fail "I levée"
neuf; echo x > "$Z/etat/en-cours"; zb interface-atteinte
[ -e "$Z/etat/en-cours" ] && pass "I pas chargé : marque laissée" || fail "I laissée"
else
	av "cas O, G, I sautés (garde commune absente)"
fi

echo "--- L : lire (marche B1)"
neuf; mem 0x10802094 0x00100000; zb lire
[ -z "$(ecr)" ] && pass "L aucune écriture" || fail "L écritures : $(ecr)"
grep -q 'USI SW_CONF : porte SYSREG_PERIC1 fermee : non lu' "$Z/sortie" && ! grep -q '^R 0x10821000' "$Z/lectures" && pass "L porte SYSREG fermée : SW_CONF non lu" || fail "L SW_CONF lu"
grep -q '^R 0x108400c4' "$Z/lectures" && pass "L portes UART_BT ouvertes : USI_CON lu" || fail "L USI_CON"
grep -q 'adresse : presente (xx:xx:xx:xx:xx:xx)' "$Z/sortie" && sans_adr && pass "L adresse présente, masquée" || fail "L adresse"
grep -q 'diviseur UART_BT : /1' "$Z/sortie" && grep -q "source UART_BT : OSCCLK 26 MHz" "$Z/sortie" && pass "L horloge de UART_BT dite (mux, diviseur)" || fail "L horloge"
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
faute "blacklist hci_uart retiré" 'sed -i "/^blacklist hci_uart$/d" "$R/$P"'
faute "blacklist btbcm en commentaire" 'sed -i "s/^blacklist btbcm$/# blacklist btbcm/" "$R/$P"'
faute "hci_uart dans modules-load.d" 'mkdir -p "$R/etc/modules-load.d" && echo hci_uart > "$R/etc/modules-load.d/bt.conf"'
faute "options btbcm dans usr/lib/modprobe.d" 'mkdir -p "$R/usr/lib/modprobe.d" && echo "options btbcm x=1" > "$R/usr/lib/modprobe.d/bt.conf"'
faute "bt.on dans l'image" ': > "$R/etc/ztos/bt.on"'
faute "bt.hcd dans l'image" 'echo murata > "$R/etc/ztos/bt.hcd"'
faute "un .hcd dans l'image" ': > "$R/usr/lib/firmware/brcm/BCM.hcd"'
faute "zbt-b1lte non activé" 'rm "$R/$SD/multi-user.target.wants/zbt-b1lte.service"'
faute "garde non activée" 'rm "$R/$SD/graphical.target.wants/zbt-b1lte-ok.service"'
faute "btattach activé" 'ln -s /etc/systemd/system/zbt-b1lte-attach.service "$R/$SD/multi-user.target.wants/zbt-b1lte-attach.service"'
faute "btattach avec [Install]" 'printf "[Install]\nWantedBy=multi-user.target\n" >> "$R/$SD/zbt-b1lte-attach.service"'
faute "btattach sur un autre port" 'sed -i "s|/dev/ttySAC1|/dev/ttySAC0|" "$R/$SD/zbt-b1lte-attach.service"'
faute "zbt-b1lte après bluetooth.service" 'sed -i "/^Before=bluetooth.service$/d" "$R/$SD/zbt-b1lte.service"'
faute "garde levée avant greetd" 'sed -i "s/^After=greetd.service /After=/" "$R/$SD/zbt-b1lte-ok.service"'
faute "réel par défaut" 'sed -i "s/else echo dry; fi/else echo on; fi/" "$R/usr/local/sbin/zbt-b1lte"'
faute "sans garde commune" 'sed -i "s|/usr/local/lib/ztos/zgarde-b1lte|/nulle/part|" "$R/usr/local/sbin/zbt-b1lte"'
faute "/efs monté sans ro" 'sed -i "s/-o ro,noload,nodev,nosuid,noexec/-o noload,nodev,nosuid,noexec/" "$R/usr/local/sbin/zbt-b1lte"'
faute "un second montage" 'sed -i "s|^\tlocal p n dev u L M a ok=1$|\tlocal p n dev u L M a ok=1; \$ZB_MOUNT /x /y|" "$R/usr/local/sbin/zbt-b1lte"'
faute "rmmod" 'sed -i "s|^\t\$ZB_SLEEP 0.1$|\t\$ZB_SLEEP 0.1; rmmod btbcm|" "$R/usr/local/sbin/zbt-b1lte"'
faute "zbt-b1lte pas exécutable" 'chmod 644 "$R/usr/local/sbin/zbt-b1lte"'

echo "--- B : choix_bt et controle_dtb_bt (build-boot-b1lte.sh)"
BB=$SRC/scripts/build-boot-b1lte.sh
sed -n '/^# >>> bt$/,/^# <<< bt$/p' "$BB" > "$T/bt.sh"
grep -q '^choix_bt()' "$T/bt.sh" && grep -q '^controle_dtb_bt()' "$T/bt.sh" && pass "B fonctions tirées de build-boot" || fail "B extraction"
# shellcheck source=/dev/null
. "$T/bt.sh"
cb() { choix_bt "$@" 2>/dev/null; }
[ "$(cb "" root "")" = 0 ] && [ "$(cb 0 rescue1 "")" = 0 ] && pass "B BT vide ou 0 : 0" || fail "B défaut"
[ "$(cb 1 root 100000000)" = 1 ] && pass "B BT=1 root 100 MHz : 1" || fail "B BT=1"
for c in "1 root ''" "1 root 26000" "1 root 0100000000" "1 root 400000001" "1 root 1e8" "1 rescue2c 100000000" "2 root 100000000" "0 root 100000000"; do
	eval "set -- $c"
	cb "$@" >/dev/null && fail "B choix_bt accepte « $c »" || pass "B choix_bt refuse « $c »"
done
KSRC=${KSRC:-$HOME/src/b1-build/linux-7.3.7}
if command -v dtc >/dev/null && command -v fdtget >/dev/null && command -v cpp >/dev/null && [ -d "$KSRC/include/dt-bindings" ]; then
	dtb() {	# dtb SORTIE [AJOUT...] : le DTS du dépôt, USB et MUIC, puis les lignes AJOUT
		local o=$1 d; shift
		d=$(mktemp -d "$T/dt.XXXXXX")
		cp "$SRC"/kernel/beyond1lte/exynos9820*.dts* "$d/"
		printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$d/exynos9820-beyond1lte.dts"
		printf '%s\n' "$@" >> "$d/exynos9820-beyond1lte.dts"
		cpp -nostdinc -I"$d" -I"$KSRC/include" -I"$KSRC/scripts/dtc/include-prefixes" -undef -D__DTS__ \
			-x assembler-with-cpp "$d/exynos9820-beyond1lte.dts" > "$d/pp" 2> "$d/err" &&
			dtc -q -I dts -O dtb -o "$o" "$d/pp" 2>> "$d/err"
	}
	A='#define BT_UART_HZ 100000000' I='#include "exynos9820-beyond1lte-bt.dtsi"'
	dtb "$T/b0.dtb" && controle_dtb_bt "$T/b0.dtb" 0 "" 2>/dev/null && pass "B DTB sans BT : accepté avec BO=0" || fail "B DTB sans BT"
	controle_dtb_bt "$T/b0.dtb" 1 100000000 2>/dev/null && fail "B DTB sans BT accepté avec BO=1" || pass "B DTB sans BT refusé avec BO=1"
	dtb "$T/b1.dtb" "$A" "$I" && controle_dtb_bt "$T/b1.dtb" 1 100000000 2>/dev/null && pass "B DTB avec le dtsi (100 MHz) : accepté" || fail "B DTB avec le dtsi"
	controle_dtb_bt "$T/b1.dtb" 1 200000000 2>/dev/null && fail "B autre fréquence acceptée" || pass "B autre fréquence que BT_UART_HZ : refusée"
	controle_dtb_bt "$T/b1.dtb" 0 "" 2>/dev/null && fail "B nœud accepté avec BO=0" || pass "B nœud présent avec BO=0 : refusé"
	dtb "$T/x.dtb" "$I" && fail "B dtsi sans BT_UART_HZ compilé" || pass "B dtsi sans BT_UART_HZ : erreur de cpp"
	bfaute() {	# bfaute DESCRIPTION LIGNES...
		local q=$1; shift
		dtb "$T/f.dtb" "$A" "$I" "$@" || { fail "B faute non compilée : $q"; return; }
		controle_dtb_bt "$T/f.dtb" 1 100000000 2>/dev/null && fail "B controle_dtb_bt accepte : $q" || pass "B controle_dtb_bt refuse : $q"
	}
	bfaute "un état pinctrl" '&uart_bt { pinctrl-names = "default"; pinctrl-0 = <&pinctrl_alive>; };'
	bfaute "un enfant serdev" '&uart_bt { bluetooth { compatible = "brcm,bcm4345c5"; }; };'
	bfaute "status disabled" '&uart_bt { status = "disabled"; };'
	bfaute "autre compatible" '&uart_bt { compatible = "samsung,exynos850-uart"; };'
	bfaute "FIFO 64" '&uart_bt { samsung,uart-fifosize = <64>; };'
	bfaute "autre interruption" '&uart_bt { interrupts = <GIC_SPI 409 IRQ_TYPE_LEVEL_HIGH>; };'
	bfaute "un nœud USI" '&soc { usi@10821000 { compatible = "samsung,exynos-usi-v2"; reg = <0x10821000 4>; }; };'
	bfaute "alias serial1 ailleurs" '/ { aliases { serial1 = &pinctrl_alive; }; };'
else
	av "B DTB non compilé (dtc, fdtget, cpp ou $KSRC/include absents ; KSRC)"
fi
grep -qx '\[ "\$BO" = 0 \] || printf '"'"'#define BT_UART_HZ %s\\n#include "exynos9820-beyond1lte-bt.dtsi"\\n'"'"' "\$BT_UART_HZ" >> "\$E/\$DTS"' "$BB" &&
	pass "B build-boot inclut le dtsi seulement avec BT=1, après sa fréquence" || fail "B inclusion du dtsi"
grep -qx 'controle_dtb_bt "\$DTB" "\$BO" "\${BT_UART_HZ:-}" || exit 1' "$BB" && pass "B build-boot relit le DTB construit" || fail "B relecture du DTB"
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
