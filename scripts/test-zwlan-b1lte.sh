#!/bin/bash
# test-zwlan-b1lte : le Wi-Fi au démarrage (zwlan-b1lte) et la connexion de
# Paramètres (zwifi-join), essayés SANS root, sans téléphone ni matériel.
# Écrit pour ztOS 0.3 beyond1lte, 2026-11-24.
#
# zwlan-b1lte : faux /proc/cmdline, faux /sys (le périphérique PCI et son
# interface apparaissent quand le faux modprobe charge le module), faux
# modprobe et faux iw qui notent leurs appels ; dossier d'état et /run
# temporaires. zwifi-join : faux nmcli (codes de sortie et messages de
# NetworkManager 1.5x, états de l'interface en suite) qui note ses appels.
#
#   bash scripts/test-zwlan-b1lte.sh
set -u
cd "$(dirname "$0")/.."
ZW=$PWD/devices/samsung-beyond1lte/overlay/usr/local/sbin/zwlan-b1lte
ZGLIB=$PWD/devices/samsung-beyond1lte/overlay/usr/local/lib/ztos/zgarde-b1lte	# 0.5 : la garde commune
ZJ=$PWD/devices/samsung-beyond1lte/overlay/usr/local/bin/zwifi-join
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
B=$T/bin; mkdir -p "$B"
# la version du noyau comme sur le téléphone (ztOS 0.4 : Linux de l'arbre +
# suffixe de VERSION) ; la version de Linux n'a pas d'importance ici
. scripts/version.sh || exit 1
KREL=7.1.0$ZTOS_KSUFFIX

# --- zwlan-b1lte ------------------------------------------------------------
# faux modprobe : FM_PCI (vendor:device, « - » : pas de lien), FM_NET (nom de
# l'interface, « - » : aucune), FM_DRV (« - » : sonde de brcmfmac ratée,
# 0000:01:00.0 non lié), FM_FAIL (le module qui échoue)
cat > "$B/modprobe" <<'EOF'
#!/bin/bash
echo "$*" >> "$Z/appels"
[ "${FM_FAIL:-}" != "$1" ] || exit 1
P=$Z/sys/bus/pci/devices/0000:01:00.0
case $1 in
pcie-exynos9820)
	mkdir -p "$Z/sys/module/pcie_exynos9820/parameters"; echo N > "$Z/sys/module/pcie_exynos9820/parameters/dry"
	echo "up ltssm 00000011 history 00000000" > "$Z/sys/module/pcie_exynos9820/parameters/relink"
	pci=${FM_PCI:-14e4:4475}
	if [ "$pci" != - ]; then
		mkdir -p "$P"; echo "0x${pci%%:*}" > "$P/vendor"; echo "0x${pci##*:}" > "$P/device"
	fi ;;
brcmfmac)
	[ "${FM_DRV:-}" = - ] || mkdir -p "$P/driver"
	[ "${FM_NET:-wlp1s0}" = - ] || mkdir -p "$P/net/${FM_NET:-wlp1s0}" ;;
esac
EOF
# faux sysfs de la relance (ZW_ECRIT) : note « ecrit VALEUR CHEMIN » (sous
# /sys) ; FE_FAIL (unbind, remove, relink, rescan : l'écriture qui échoue) ;
# relink refusé si 0000:01:00.0 est encore là (-EBUSY du vrai) ; rescan :
# FE_RETOUR = ok (le module revient, lié, avec wlp1s0), sans-net (revient,
# sans interface), rien (ne revient pas), 4425 (autre identifiant)
cat > "$B/ecrit" <<'EOF'
#!/bin/bash
echo "ecrit $1 ${2#"$Z"/sys/}" >> "$Z/appels"
P=$Z/sys/bus/pci/devices/0000:01:00.0
[ "${FE_FAIL:-}" != "${2##*/}" ] || exit 1
case ${2##*/} in
unbind) rm -rf "$P/driver" "$P/net" ;;
remove) rm -rf "$P" ;;
relink) [ ! -e "$P" ] || exit 1 ;;
rescan)
	case ${FE_RETOUR:-ok} in
	rien) ;;
	4425) mkdir -p "$P"; echo 0x14e4 > "$P/vendor"; echo 0x4425 > "$P/device" ;;
	*) mkdir -p "$P/driver"; echo 0x14e4 > "$P/vendor"; echo 0x4475 > "$P/device"
		[ "${FE_RETOUR:-ok}" = sans-net ] || mkdir -p "$P/net/wlp1s0" ;;
	esac ;;
esac
EOF
cat > "$B/iw" <<'EOF'
#!/bin/bash
echo "iw $*" >> "$Z/appels"
EOF
chmod 755 "$B"/*

Z=
neuf() {	# neuf : un téléphone neuf, noyau root (avec le Wi-Fi), modules présents
	Z=$T/z.$RANDOM; mkdir -p "$Z/sys" "$Z/run" "$Z/etat" "$Z/mod/$KREL/extra"
	: > "$Z/mod/$KREL/extra/pcie-exynos9820.ko"
	: > "$Z/mod/$KREL/extra/brcmfmac.ko"
	echo "console=ttySAC0 root=LABEL=ZR_ARCH" > "$Z/cmdline"
	: > "$Z/appels"
}
zw() {	# zw ARG : zwlan-b1lte dans le faux téléphone ; sortie dans $Z/sortie
	Z=$Z ZW_CMDLINE=$Z/cmdline ZW_OFF=$Z/wlan.off ZW_ETAT=$Z/etat ZW_RUN=$Z/run ZW_SYS=$Z/sys \
		ZW_KREL=$KREL ZW_MODULES=$Z/mod ZW_MODPROBE=$B/modprobe ZW_IW=$B/iw \
		ZW_SYNC=true ZW_ATTENTE=${ZWA:-1} ZW_KMSG=$Z/kmsg ZW_ECRIT=$B/ecrit \
		ZW_LIB=$ZGLIB ZGARDE_BATT=$Z/zbatt ZGARDE_ATTENTE=0 bash "$ZW" "$@" > "$Z/sortie" 2>&1
}
appels() { tr '\n' '|' < "$Z/appels"; }

echo "--- zwlan-b1lte"
neuf; zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|iw reg set FR|" ] && pass "chargement : $(appels)" || fail "chargement : $(appels)"
[ -e "$Z/run/zwlan-b1lte.charge" ] && [ -e "$Z/etat/en-cours" ] && grep -q "Wi-Fi chargé : interface wlp1s0, domaine FR" "$Z/sortie" &&
	grep -q "0000:01:00.0 \[14e4:4475\]" "$Z/sortie" && pass "Wi-Fi chargé, interface wlp1s0, marque en-cours posée" || fail "état : $(cat "$Z/sortie")"
grep -q "zwlan-b1lte: Wi-Fi chargé" "$Z/kmsg" && pass "journal du noyau aussi" || fail "kmsg"
zw interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && grep -q "garde levée" "$Z/sortie" && pass "interface atteinte : garde levée" || fail "garde : $(ls "$Z/etat")"

neuf; echo "console=ttySAC0 zboot.wlan=off root=LABEL=ZR_ARCH" > "$Z/cmdline"; zw charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "zboot.wlan=off" "$Z/sortie" && pass "interrupteur zboot.wlan=off : rien chargé" || fail "zboot.wlan=off : $(appels)"
neuf; echo "console=ttySAC0 zboot.wlan=offx" > "$Z/cmdline"; zw charger
[ -n "$(appels)" ] && pass "« zboot.wlan=offx » n'est pas l'interrupteur" || fail "offx"
neuf; : > "$Z/wlan.off"; zw charger
[ -z "$(appels)" ] && grep -q "wlan.off existe" "$Z/sortie" && pass "interrupteur /etc/ztos/wlan.off : rien chargé" || fail "wlan.off : $(appels)"

neuf; echo "2026-11-24 10:00:00" > "$Z/etat/en-cours"; zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|iw reg set FR|" ] && [ "$(cat "$Z/etat/echecs" 2>/dev/null)" = 1 ] && [ ! -e "$Z/etat/bloque" ] &&
	grep -q "pendant que le Wi-Fi se chargeait (2026-11-24 10:00:00) : 1er échec, nouvel essai" "$Z/sortie" &&
	pass "garde (0.5) : 1er démarrage interrompu : compté (echecs 1), nouvel essai, chargé" || fail "garde : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
zw interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] && pass "garde levée : le compte des échecs remis à zéro" || fail "levée : $(ls "$Z/etat")"
neuf; echo "2026-11-24 10:00:00" > "$Z/etat/en-cours"; echo 1 > "$Z/etat/echecs"; zw charger
[ -z "$(appels)" ] && [ -e "$Z/etat/bloque" ] && [ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] && [ -e "$Z/run/zwlan-b1lte.bloque" ] &&
	grep -q "^2026-11-24 10:00:00 ; chargement du Wi-Fi interrompu ; 2 échecs de suite$" "$Z/etat/bloque" && grep -q "2e démarrage de suite" "$Z/sortie" &&
	pass "garde : 2e de suite : rien chargé, bloque (2 échecs de suite), /run/zwlan-b1lte.bloque" || fail "garde 2e : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
rm -f "$Z/run/zwlan-b1lte.bloque"; zw charger
[ -z "$(appels)" ] && grep -q "bloqué depuis 2026-11-24 10:00:00 ; .*volet tenu 3 s puis tiré vers le bas" "$Z/sortie" && [ -e "$Z/run/zwlan-b1lte.bloque" ] &&
	pass "garde : toujours rien au démarrage suivant, reprise par le menu dite" || fail "garde 2 : $(cat "$Z/sortie")"
rm "$Z/etat/bloque"; zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|iw reg set FR|" ] && pass "garde : après rm bloque, chargement" || fail "garde 3 : $(appels)"
neuf; printf '2026-12-05 10:00:00\nbatterie capacity=4 online=1 voltage_now=3500000\n' > "$Z/etat/en-cours"; echo 1 > "$Z/etat/echecs"; zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|iw reg set FR|" ] && [ ! -e "$Z/etat/bloque" ] && [ "$(cat "$Z/etat/echecs")" = 1 ] && [ -e "$Z/etat/coupure" ] &&
	grep -q "batterie presque vide (.*capacity=4.*) : coupure d'alimentation, pas un échec" "$Z/sortie" &&
	pass "(a) marque restée, batterie à 4 % : coupure d'alimentation, pas comptée, chargé" || fail "alim : $(appels) $(ls "$Z/etat") $(cat "$Z/sortie")"
neuf; mkdir -p "$Z/zbatt"; echo 63 > "$Z/zbatt/capacity"; echo 0 > "$Z/zbatt/online"; echo 3950000 > "$Z/zbatt/voltage_now"; zw charger
[ "$(sed -n 2p "$Z/etat/en-cours")" = "batterie capacity=63 online=0 voltage_now=3950000" ] && pass "marque : batterie lue dans /run/zbatt" || fail "marque : $(cat "$Z/etat/en-cours")"

neuf; zw charger; zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|iw reg set FR|" ] && grep -q "déjà chargé" "$Z/sortie" &&
	pass "module déjà chargé (sans redémarrage) : pas de second modprobe" || fail "double : $(appels)"

neuf; rm "$Z/mod/$KREL/extra/brcmfmac.ko"; zw charger
[ -z "$(appels)" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "pas de module Wi-Fi" "$Z/sortie" && pass "noyau sans modules Wi-Fi : rien, pas de marque" || fail "sans modules : $(appels)"

neuf; FM_PCI=14e4:4425 zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|" ] && [ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/run/zwlan-b1lte.charge" ] && grep -q "pas un BCM4375" "$Z/sortie" &&
	pass "identifiant 14e4:4425 : arrêt avant brcmfmac, marque retirée" || fail "4425 : $(appels) $(cat "$Z/sortie")"
neuf; FM_PCI=- zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "pas de lien PCIe" "$Z/sortie" &&
	pass "pas de lien : arrêt avant brcmfmac, marque retirée" || fail "lien : $(appels)"
neuf; FM_FAIL=pcie-exynos9820 zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|" ] && [ ! -e "$Z/etat/en-cours" ] && pass "échec du modprobe de l'hôte : rien d'autre" || fail "échec hôte : $(appels)"
# relance (version corrective de la 0.5) : une seule par démarrage
RL="ecrit 0000:01:00.0 bus/pci/drivers/brcmfmac/unbind|ecrit 1 bus/pci/devices/0000:01:00.0/remove|ecrit 1 module/pcie_exynos9820/parameters/relink|ecrit 1 bus/pci/rescan|"
neuf; FM_NET=- FE_RETOUR=sans-net zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|$RL" ] && [ ! -e "$Z/run/zwlan-b1lte.charge" ] && [ ! -e "$Z/etat/en-cours" ] &&
	[ -e "$Z/run/zwlan-b1lte.relance" ] && grep -q "relance (une seule par démarrage) : aucune interface après 1 s" "$Z/sortie" &&
	grep -q "après la relance : aucune interface après 1 s : Wi-Fi non chargé" "$Z/sortie" &&
	pass "relance : sans interface, une relance (déliaison, retrait, relink, détection), toujours rien : pas de domaine, marque retirée" || fail "relance sans net : $(appels) $(cat "$Z/sortie")"
neuf; FM_NET=- zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|${RL}iw reg set FR|" ] && [ -e "$Z/run/zwlan-b1lte.charge" ] && [ -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] &&
	grep -q "relance : relink fait, lien : up ltssm" "$Z/sortie" && grep -q "relance : 0000:01:00.0 \[14e4:4475\] revenu" "$Z/sortie" &&
	grep -q "relance réussie : interface wlp1s0" "$Z/sortie" && grep -q "Wi-Fi chargé : interface wlp1s0, domaine FR" "$Z/sortie" &&
	pass "relance réussie : interface wlp1s0, domaine FR, état du lien journalisé" || fail "relance ok : $(appels) $(cat "$Z/sortie")"
zw interface-atteinte
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/etat/echecs" ] && [ ! -e "$Z/etat/bloque" ] &&
	pass "relance réussie : pas un échec de la garde (levée, aucun compte)" || fail "relance garde : $(ls "$Z/etat")"
neuf; FM_DRV=- FM_NET=- ZWA=6 zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|${RL#*unbind|}iw reg set FR|" ] && [ -e "$Z/run/zwlan-b1lte.charge" ] &&
	grep -q "sonde de brcmfmac ratée (0000:01:00.0 non lié après 3 s)" "$Z/sortie" &&
	pass "sonde ratée (non lié) : relance après 3 s au lieu du délai, sans déliaison, réussie" || fail "sonde ratée : $(appels) $(cat "$Z/sortie")"
neuf; date > "$Z/run/zwlan-b1lte.relance"; FM_NET=- zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|" ] && [ ! -e "$Z/etat/en-cours" ] && grep -q "relance déjà faite à ce démarrage" "$Z/sortie" &&
	pass "une seule relance par démarrage : rien de plus, marque retirée" || fail "relance 2 : $(appels) $(cat "$Z/sortie")"
neuf; FM_NET=- FE_FAIL=relink zw charger
[ "$(appels)" = "pcie-exynos9820 dry=0|brcmfmac|${RL%ecrit 1 bus/pci/rescan|}" ] && [ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/run/zwlan-b1lte.charge" ] &&
	grep -q "relance : relink refusé" "$Z/sortie" && pass "relink refusé : pas de nouvelle détection, marque retirée" || fail "relink : $(appels) $(cat "$Z/sortie")"
neuf; FM_NET=- FE_RETOUR=rien zw charger
[ ! -e "$Z/etat/en-cours" ] && [ ! -e "$Z/run/zwlan-b1lte.charge" ] && grep -q "relance : 0000:01:00.0 absent après 1 s" "$Z/sortie" &&
	pass "relance : le module ne revient pas : arrêt propre" || fail "rien : $(cat "$Z/sortie")"
neuf; FM_NET=- FE_RETOUR=4425 zw charger
[ ! -e "$Z/run/zwlan-b1lte.charge" ] && grep -q "relance : 0000:01:00.0 est \[14e4:4425\], pas un BCM4375" "$Z/sortie" &&
	pass "relance : autre identifiant au retour : arrêt propre" || fail "4425 relance : $(cat "$Z/sortie")"
neuf; echo x > "$Z/etat/en-cours"; zw interface-atteinte
[ -e "$Z/etat/en-cours" ] && pass "interface atteinte SANS Wi-Fi chargé : la marque reste" || fail "marque retirée à tort"
neuf; zw; [ $? = 2 ] && [ -z "$(appels)" ] && pass "sans argument : usage, code 2" || fail "usage"
if grep -v '^[[:space:]]*#' "$ZW" | grep -qiE 'rmmod|devmem|i2c'; then fail "rmmod, devmem ou i2c dans zwlan-b1lte"; else pass "ni rmmod, ni devmem, ni i2c dans le code"; fi

# --- zwifi-join ----------------------------------------------------------
# faux nmcli : FN_RC et FN_MSG pour la connexion (up / device wifi connect),
# FN_STATES (états successifs de l'interface après le délai), FN_CON (sa
# connexion), FN_NODEV (aucune interface Wi-Fi). Il note chaque appel, et
# LC_ALL et ZWIFI_PSK tels qu'il les voit.
cat > "$B/nmcli" <<'EOF'
#!/bin/bash
echo "$* | LC_ALL=${LC_ALL:-} PSK=${ZWIFI_PSK:-}" >> "$N/appels"
case "$*" in
"-t -f DEVICE,TYPE device") [ -n "${FN_NODEV:-}" ] || printf 'wlp1s0:wifi\nusb0:ethernet\nlo:loopback\n'; exit 0 ;;
"-g GENERAL.STATE device show wlp1s0")
	k=$(( $(cat "$N/k" 2>/dev/null || echo 0) + 1 )); echo $k > "$N/k"
	set -- ${FN_STATES:-}; s=${!k:-${!#}}; echo "${s//_/ }"; exit 0 ;;
"-g GENERAL.CONNECTION device show wlp1s0") echo "${FN_CON:-}"; exit 0 ;;
"connection add "*|"connection delete "*) exit 0 ;;
"-w "*) [ -z "${FN_MSG:-}" ] || echo "$FN_MSG" >&2; exit "${FN_RC:-0}" ;;
esac
exit 0
EOF
chmod 755 "$B/nmcli"
N=
zj() {	# zj MODE NOM [PSK] : zwifi-join avec le faux nmcli ; réponse dans $R
	N=$T/n.$RANDOM; mkdir -p "$N"
	R=$(N=$N ZWIFI_NMCLI=$B/nmcli ZWIFI_WAIT=7 ZWIFI_FOLLOW=3 ZWIFI_STEP=1 ZWIFI_PSK=${3:-} bash "$ZJ" "$1" "$2")
}
a() { cut -d'|' -f1 "$N/appels" | sed 's/ *$//' | tr '\n' ';'; }
supprime() {	# supprime NOM : profil retiré APRÈS l'essai de connexion
	awk -v n="connection delete id $1 " '/^-w /{w=1} w && index($0, n) == 1 {f=1} END {exit !f}' "$N/appels"
}

echo "--- zwifi-join"
zj saved Maison
[ "$R" = "@join ok" ] && grep -q "^-w 7 connection up id Maison " "$N/appels" && ! supprime Maison && pass "saved : ok, connection up id, profil gardé" || fail "saved : $R / $(a)"
grep -q "LC_ALL=C " "$N/appels" && pass "nmcli lancé en LC_ALL=C (messages en anglais)" || fail "LC_ALL : $(cat "$N/appels")"
zj new Maison 'mot de passe'
[ "$R" = "@join ok" ] && grep -q "^-w 7 device wifi connect Maison password mot de passe ifname wlp1s0 " "$N/appels" && ! supprime Maison &&
	pass "new : ok, device wifi connect … password … ifname wlp1s0" || fail "new : $R / $(a)"
! grep -q "PSK=mot" "$N/appels" && pass "ZWIFI_PSK n'est pas transmis à nmcli" || fail "ZWIFI_PSK transmis"
FN_RC=4 FN_MSG="Error: Connection activation failed: (7) Secrets were required, but not provided." zj new Maison faux-mdp
[ "$R" = "@join auth" ] && supprime Maison && pass "new, mot de passe refusé : auth, profil supprimé" || fail "auth : $R / $(a)"
FN_RC=4 FN_MSG="Error: Connection activation failed: (8) 802.1X supplicant disconnected" zj new Maison faux-mdp
[ "$R" = "@join auth" ] && pass "supplicant déconnecté : auth" || fail "supplicant : $R"
FN_RC=10 FN_MSG="Error: No network with SSID 'Maison' found." zj new Maison mdpmdpmdp
[ "$R" = "@join notfound" ] && supprime Maison && pass "new, réseau absent : notfound (et pas « mot de passe »)" || fail "notfound : $R"
FN_RC=4 FN_MSG="Error: Connection activation failed: (53) The Wi-Fi network could not be found" zj hidden Cache mdpmdpmdp
[ "$R" = "@join notfound" ] && supprime Cache && pass "hidden, nom faux : notfound, profil supprimé" || fail "hidden notfound : $R"
FN_RC=3 FN_MSG="Error: Timeout expired (7 seconds)" FN_STATES="70_(connecting_(getting_IP_configuration)) 100_(connected)" FN_CON=Cache zj hidden Cache mdpmdpmdp
[ "$R" = "@join ok" ] && ! supprime Cache && pass "hidden, délai de nmcli dépassé puis NetworkManager connecté : ok (le cas du 2026-11-24)" || fail "hidden suivi : $R / $(a)"
grep -q "^connection add type wifi ifname wlp1s0 con-name Cache ssid Cache 802-11-wireless.hidden yes wifi-sec.key-mgmt wpa-psk wifi-sec.psk mdpmdpmdp " "$N/appels" &&
	grep -q "^-w 7 connection up id Cache " "$N/appels" && pass "hidden : profil avec 802-11-wireless.hidden yes, puis connection up" || fail "hidden add : $(a)"
[ "$(grep -n "^connection delete id Cache " "$N/appels" | cut -d: -f1)" = 2 ] && pass "hidden : un ancien profil du même nom est d'abord retiré" || fail "hidden ordre : $(a)"
FN_RC=3 FN_MSG="Error: Timeout expired (7 seconds)" FN_STATES="70_(connecting) 30_(disconnected)" zj hidden Cache mdpmdpmdp
[ "$R" = "@join timeout" ] && supprime Cache && pass "hidden, délai puis NetworkManager renonce : timeout, profil supprimé" || fail "hidden renonce : $R"
FN_RC=3 FN_MSG="Error: Timeout expired (7 seconds)" FN_STATES="70_(connecting)" zj saved Maison
[ "$R" = "@join timeout" ] && ! supprime Maison && [ "$(grep -c "GENERAL.STATE" "$N/appels")" = 3 ] &&
	pass "saved, toujours en route après le suivi (3 s) : timeout, profil gardé" || fail "saved timeout : $R / $(grep -c GENERAL.STATE "$N/appels")"
FN_RC=3 FN_MSG="Error: Timeout expired (7 seconds)" FN_STATES="100_(connected)" FN_CON=Autre zj saved Maison
[ "$R" = "@join timeout" ] && pass "connecté, mais à un autre réseau : pas « ok »" || fail "autre réseau : $R"
FN_RC=4 FN_MSG="Error: Connection activation failed: (7) Secrets were required, but not provided." zj saved Maison
[ "$R" = "@join auth" ] && ! supprime Maison && pass "saved, refusé : auth, profil gardé" || fail "saved auth : $R"
FN_RC=4 FN_MSG="Error: Connection activation failed: IP configuration could not be reserved (no available address, timeout, etc.)." zj saved Maison
[ "$R" = "@join other" ] && pass "autre échec (IP) : other, pas « mot de passe »" || fail "other : $R"
zj hidden Ouvert
grep -q "^connection add type wifi ifname wlp1s0 con-name Ouvert ssid Ouvert 802-11-wireless.hidden yes |" "$N/appels" && [ "$R" = "@join ok" ] &&
	pass "hidden sans mot de passe : réseau ouvert, sans wifi-sec" || fail "hidden ouvert : $(a)"
FN_NODEV=1 zj saved Maison
[ "$R" = "@join nodevice" ] && ! grep -q "^-w " "$N/appels" && pass "aucune interface Wi-Fi : nodevice" || fail "nodevice : $R"
zj new Maison
[ "$R" = "@join auth" ] && [ ! -s "$N/appels" ] && pass "new sans mot de passe : auth, nmcli pas appelé" || fail "new vide : $R"
zj autre Maison; r1=$R; zj saved ""; r2=$R; zj saved 123456789012345678901234567890123; r3=$R
[ "$r1 $r2 $r3" = "@join other @join other @join other" ] && pass "mode inconnu, nom vide, nom de 33 octets : other" || fail "arguments : $r1 / $r2 / $r3"
zj open "Café d'en face"
grep -q "^-w 7 device wifi connect Café d'en face ifname wlp1s0 " "$N/appels" && [ "$R" = "@join ok" ] && pass "open : nom avec espace, accent et apostrophe passé tel quel" || fail "open : $(a)"

# --- zwifi-signal (ztOS 0.3 : les barres d'après NetworkManager) ----------
echo "--- zwifi-signal"
ZS=$PWD/devices/samsung-beyond1lte/overlay/usr/local/sbin/zwifi-signal
cat > "$B/nmcli-sig" <<'EOF'
#!/bin/bash
echo "$*" >> "$ZSD/appels"
printf '%s\n' "${SIG_LIST:-}" | tr '/' '\n'
EOF
chmod 755 "$B/nmcli-sig"
zs() {	# zs CARRIER : un passage, faux /sys avec wlp1s0 (CARRIER ; « - » : pas d'interface)
	export ZSD=$T/zs; rm -rf "${ZSD:?}"; mkdir -p "$ZSD/sys/class/net"
	if [ "$1" != - ]; then mkdir -p "$ZSD/sys/class/net/wlp1s0"; echo "$1" > "$ZSD/sys/class/net/wlp1s0/carrier"; fi
	ZS_NMCLI=$B/nmcli-sig ZS_SYS=$ZSD/sys ZS_RUN=$ZSD/run ZS_UNE_FOIS=1 bash "$ZS"
	S=$(tr '\n' ' ' < "$ZSD/run/status" 2>/dev/null)
}
SIG_LIST=' :80/*:62/ :40' zs 1
[ "$S" = "wifi_bars=2 signal=62 " ] && grep -qx -- '-t -f IN-USE,SIGNAL device wifi list --rescan no' "$ZSD/appels" &&
	pass "point d'accès en usage à 62 % : 2 barres (pas le 80 % de l'autre), sans recherche" || fail "62 % : $S"
seuils=ok
for c in "90 3" "75 3" "74 2" "50 2" "49 1" "25 1" "24 0" "0 0"; do
	SIG_LIST="*:${c% *}" zs 1
	[ "$S" = "wifi_bars=${c#* } signal=${c% *} " ] || { seuils="${c% *} % : $S"; break; }
done
[ "$seuils" = ok ] && pass "seuils 75/50/25 % (ceux de ztoscorenetworkingd)" || fail "seuil $seuils"
SIG_LIST=' :80/ :40' zs 1
[ "$S" = "wifi_bars=3 " ] && pass "lien monté, aucun point d'accès marqué : 3 barres, comme avant" || fail "sans marque : $S"
SIG_LIST='*:62' zs 0
[ "$S" = "wifi_bars=-1 " ] && [ ! -e "$ZSD/appels" ] && pass "carrier à 0 : -1, nmcli pas appelé" || fail "carrier 0 : $S"
SIG_LIST='*:62' zs -
[ "$S" = "wifi_bars=-1 " ] && pass "aucune interface Wi-Fi : -1" || fail "sans interface : $S"
SIG_LIST='*:abc' zs 1
[ "$S" = "wifi_bars=3 " ] && pass "signal illisible : 3 barres, pas de ligne signal" || fail "illisible : $S"
# (les 2>/dev/null, qui jettent les erreurs, ne sont pas des écritures)
code=$(grep -v '^[[:space:]]*#' "$ZS" | sed 's|2>/dev/null||g')
! grep -qE '> */(sys|proc|dev)|devmem|i2c|nmcli [^-]*(connection|radio|device (connect|disconnect|set))' <<<"$code" &&
	pass "zwifi-signal : lecture seule (ni écriture /sys, ni réglage de NetworkManager)" || fail "zwifi-signal écrit"

echo
echo "$ok OK, $ko KO"
[ "$ko" = 0 ]
