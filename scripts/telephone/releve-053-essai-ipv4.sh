#!/bin/bash
# Essai, AVANT toute image, de la correction des données 4G (branche
# 053-donnees-ipv4 ; accord de x13alx du 2026-12-13) : 0d:01 IPv4 seul en
# 127 octets (enable, cid), 0d:04 enable puis cid sans PAP, IPv6 coupé sur
# rmnet0. Troisième essai (accord de x13alx du 2026-12-13) : en plus, 0d:14
# (APN d'attache, qui ouvre le support par défaut) comme beyondx
# ztoscorenetworkingd.c l.1355-1378 : protocole 2 (IPv4), sans
# authentification, itinérance en IPv4. Quatrième essai (accord durable de
# x13alx du 2026-12-13 pour ces essais réversibles) : comme net_configure de
# beyondx (l.1344-1380), dès la carte prête et avant l'inscription, 0d:14
# puis 08:0a (0x0b : GSM, WCDMA, LTE) et 08:08 (1 : appels et données) ;
# le journal garde les octets des messages GPRS reçus (0d:19 surtout),
# chiffres en suite masqués. Écrit pour ztOS beyond1lte,
# 2026-12-13. Cinquième essai (2026-12-13, sans BOOT) : le même, plus une
# lecture seule (devmem) du début de modem_spare avant « data on » et après
# les essais, pour voir si le modem y écrit la file pktproc du noyau
# d'origine (CONFIG_CP_PKTPROC=y), que notre module n'a pas. Envoyé par
# scripts/releve-systeme.ps1 -Sudo (Wi-Fi coupé) ; la sortie va dans
# releves/ (ignoré par Git).
#
# Ce que fait l'essai, et rien d'autre :
#  1. tout dans /run/zmodemd-essai (tmpfs) : une copie de /var/lib/zmodem
#     (le dossier d'état, pour que rien n'y soit écrit) et essai.py, qui
#     charge le zmodemd INSTALLÉ (/usr/local/lib/zmodemd) et n'y remplace
#     que quatre fonctions (ipc.contexte_pdp, ipc.activation_pdp,
#     LiaisonIP.monte : celles de la branche ; ipc.apn_d_attache : celle de
#     l'essai, pas encore dans la branche). Rien n'est écrit sur le disque ;
#     les écritures NV du modem vont dans la copie de /run ; un redémarrage
#     efface tout ; l'original remis renvoie son propre 0d:14 ;
#  2. zmodemd-b1lte@reel arrêté, l'essai lancé par systemd-run (unité
#     zmodemd-essai, 10 min au plus). Son ExecStopPost relance
#     zmodemd-b1lte@reel quoi qu'il arrive (fin, plantage, délai) ; le
#     script le relance aussi à sa sortie (trap) ;
#  3. « data on » par le tube de la session ; l'adresse attendue ; puis
#     resolvectl query free.fr, une ouverture TCP vers 1.1.1.1:443 et un
#     ping, tous par rmnet0 ; compteurs avant et après ;
#  4. « data off », l'essai arrêté, l'original relancé et vérifié ; le
#     journal de l'essai gardé (masqué : suites de 6 chiffres ou plus, donc
#     IMEI et numéros ; adresses MAC).
set -u
F=FIN_; F=${F}ESSAI_IPV4	# borne assemblée à l'exécution
E=/run/zmodemd-essai
ST=/run/ztoscorenetworking/status
CTL=/run/ztoscorenetworking.ctl
ORIG=zmodemd-b1lte@reel.service
P=ZPIN; P=${P}_	# marque pour le PC, assemblée à l'exécution (releve-systeme.ps1 -Alerte)
# Essai 6 (2026-12-13) : 1 seulement dans la copie faite par
# scripts/prepare-essai6-b1lte.sh (releves/essai6/, hors Git), qui y met aussi
# le module corrigé (pktproc, correctif 0004) et sa somme. Jamais de rmmod
# (etude-modem.md §15.1, point 8, et G4) : la marche A pose modem.off, x13alx
# redémarre (le lanceur ne charge rien), puis cet essai charge le module
# corrigé depuis /run ; à la fin, modem.off est retiré et x13alx redémarre :
# module et zmodemd d'origine reviennent.
ESSAI6=0
KO_SHA=
OFF=/var/lib/ztos/modem.off
module6() {	# le module corrigé, de /run, chargé comme le lanceur (sim=0 sys_rev=0xaa)
	section "essai 6 : module corrigé (pktproc) depuis /run"
	#__MODULE6__
	sudo -n sh -c "base64 -d '$E/mod.b64' | gzip -dc > '$E/zrn-modem-b1lte.ko'" || return 1
	echo "$KO_SHA  $E/zrn-modem-b1lte.ko" | sudo -n sha256sum -c --quiet - 2>&1 || { echo "somme du module FAUSSE"; return 1; }
	echo "somme du module juste (${KO_SHA:0:16}…)"
	local vm n d t w nom taille
	vm=$(sudo -n modinfo -F vermagic "$E/zrn-modem-b1lte.ko" 2>&1 | cut -d' ' -f1)
	[ "$vm" = "$(uname -r)" ] || { echo "vermagic $vm, noyau $(uname -r)"; return 1; }
	echo "vermagic : $vm"
	# partitions du modem en lecture seule, comme le lanceur (PARTNAME, taille)
	while read -r nom taille; do
		n=0; d=
		for u in /sys/class/block/*/uevent; do
			grep -qx "PARTNAME=$nom" "$u" 2>/dev/null || continue
			n=$((n + 1)); d=$(sed -n 's/^DEVNAME=//p' "$u")
		done
		t=$(cat "/sys/class/block/$d/size" 2>/dev/null)
		w=$(sudo -n blockdev --getro "/dev/$d" 2>/dev/null)
		if [ "$n" != 1 ] || [ "$((t * 512))" != "$taille" ] || [ "$(cat "/sys/class/block/$d/ro")" != 1 ] || [ "$w" != 1 ]; then
			echo "partition $nom : $n trouvée(s), pas en lecture seule ou mauvaise taille"; return 1
		fi
	done <<'TAILLES'
radio 52428800
efs 20971520
sec_efs 20971520
cpefs 6291456
TAILLES
	echo "partitions du modem : trouvées, tailles justes, lecture seule"
	sudo -n insmod "$E/zrn-modem-b1lte.ko" sim=0 sys_rev=0xaa 2>&1 || return 1
	echo "module chargé : sim=$(cat /sys/module/zrn_modem_b1lte/parameters/sim 2>&1)"
	for n in $(seq 20); do
		[ -c /dev/umts_boot0 ] && [ -c /dev/umts_ipc0 ] && [ -c /dev/umts_rfs0 ] && { echo "périphériques là après $n s"; return 0; }
		sleep 1
	done
	echo "périphériques absents après 20 s"; return 1
}
masque() {	# -u : chaque ligne part tout de suite (la marque du code PIN)
	sed -u -E -e 's/[0-9]{6,}/<N>/g' \
		-e 's/(smse|smsr|body|text|texte|message)([ =:]+).*/\1\2<masqué>/I' \
		-e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<MAC>/g'
}
section() { echo; echo "===== $*"; }
etat() { grep -E '^(modem|sim|registered|tech|data|data_on)=' "$ST" 2>/dev/null | tr '\n' ' '; echo; }
attend() {	# attend la ligne "clé=valeur" (motif étendu) dans le fichier d'état, $2 s au plus
	local i
	for i in $(seq "$2"); do grep -qxE "$1" "$ST" 2>/dev/null && return 0; sleep 1; done
	return 1
}
inscription() {	# $1 : qui. Inscrit « home » en 300 s au plus ; dès que la carte
	# demande son code PIN (sim=pin), une ligne-marque que releve-systeme.ps1
	# change en « TAPE LE CODE PIN MAINTENANT » (le code se tape dans
	# Paramètres : aucune demande ne s'ouvre seule).
	local i dit=
	for i in $(seq 300); do
		grep -qx 'registered=home' "$ST" 2>/dev/null && { echo "$1 : inscrit home après $i s"; return 0; }
		if [ -z "$dit" ] && grep -qx 'sim=pin' "$ST" 2>/dev/null; then
			echo "${P}DEMANDE ($1) : la carte demande son code PIN"; dit=1
		fi
		sleep 1
	done
	echo "$1 : pas inscrit home en 300 s"
	return 1
}
spare() {	# $1 : quand. LECTURE seule (devmem à deux arguments) du début de
	# modem_spare (0xd0000000, CP 0x50000000) : là où le noyau d'origine du S10
	# (CONFIG_CP_PKTPROC=y) pose la file pktproc (k9820 link_rx_pktproc.c
	# setup_pktproc l.131-157, .h l.23-47 : 5 mots, puis descripteurs de 24
	# octets à +0x100). Notre module (beyondx, sans pktproc) y met sa zone
	# zéro-copie. Rien n'est écrit ; seuls les mots d'en-tête et le nombre de
	# cases qui ont la forme d'un descripteur sont affichés, jamais d'octets
	# de paquet.
	section "modem_spare, $1 (lecture seule)"
	if ! command -v devmem >/dev/null; then echo "devmem : ABSENT"; return; fi
	local a i w0 w4 n=0 vus=''
	for i in 0 4 8 12 16; do
		a=$(printf '0x%x' $((0xd0000000 + i)))
		printf 'gdesc +0x%02x = %s\n' "$i" "$(sudo -n devmem "$a" 32 2>&1)"
	done
	for i in $(seq 0 63); do
		a=$((0xd0000100 + i * 24))
		w0=$(sudo -n devmem "$(printf '0x%x' "$a")" 32 2>/dev/null) || continue
		w4=$(sudo -n devmem "$(printf '0x%x' $((a + 16)))" 32 2>/dev/null) || continue
		# data_addr dans les données pktproc, longueur 1..2048, canal 10..17
		if (( w0 >= 0x50100000 && w0 < 0x51100000 && (w4 & 0xffff) >= 1 &&
		      (w4 & 0xffff) <= 2048 && ((w4 >> 16) & 0xff) >= 10 && ((w4 >> 16) & 0xff) <= 17 )); then
			n=$((n + 1))
			[ "$n" -le 8 ] && vus="$vus $i:$(printf '0x%08x/%u/ch%u' "$w0" $((w4 & 0xffff)) $(((w4 >> 16) & 0xff)))"
		fi
	done
	echo "descripteurs pktproc plausibles parmi les 64 premiers : $n${vus:+ ;$vus}"
}
restaure() {
	trap - EXIT INT TERM HUP
	section "remise de l'original"
	sudo -n systemctl stop zmodemd-essai.service 2>/dev/null
	if [ "$ESSAI6" = 1 ]; then
		sudo -n rm -f -- "$OFF" 2>&1
		echo "modem.off retiré : $([ -e "$OFF" ] && echo NON || echo oui)"
		sudo -n rm -rf -- "${E:?}" 2>&1
		echo "dossier d'essai retiré de /run : $([ -e "$E" ] && echo NON || echo oui)"
		[ -e /sys/module/zrn_modem_b1lte ] && echo "module chargé jusqu'au redémarrage (jamais de rmmod)" || echo "aucun module chargé"
		echo "A FAIRE : redémarre le téléphone ; module et zmodemd d'origine reviennent"
		return
	fi
	for i in $(seq 20); do systemctl is-active -q "$ORIG" && break; sleep 1; done
	systemctl is-active -q "$ORIG" || sudo -n systemctl start "$ORIG" 2>&1
	sleep 2
	echo "$ORIG : $(systemctl is-active "$ORIG")"
	echo "zmodemd-essai : $(systemctl is-active zmodemd-essai.service 2>/dev/null)"
	sudo -n rm -rf -- "${E:?}" 2>&1
	echo "dossier d'essai retiré de /run : $([ -e "$E" ] && echo NON || echo oui)"
}
{
	section "conditions"
	date '+%F %T'
	nmcli -t -f DEVICE,TYPE,STATE device 2>&1
	ip route show default 2>&1
	echo "original : $(systemctl is-active "$ORIG")"
	etat
	if ! sudo -n true 2>/dev/null; then
		echo "ESSAI ARRET : sudo n'est pas ouvert (releve-systeme.ps1 -Sudo)"
	elif ip route show default 2>/dev/null | grep -q 'dev wlan'; then
		echo "ESSAI ARRET : une route par défaut passe par le Wi-Fi ; couper le Wi-Fi d'abord"
	elif [ "$ESSAI6" = 1 ] && { [ ! -e "$OFF" ] || [ -e /sys/module/zrn_modem_b1lte ] ||
		systemctl is-active -q "$ORIG" || [ -z "$KO_SHA" ] || [ ! -f /usr/local/lib/zmodemd/zmodemd.py ]; }; then
		echo "ESSAI ARRET : essai 6 : il faut modem.off posé (marche A), puis un redémarrage : module pas chargé, $ORIG arrêté"
		echo "modem.off : $([ -e "$OFF" ] && echo oui || echo non) ; module : $([ -e /sys/module/zrn_modem_b1lte ] && echo chargé || echo non) ; original : $(systemctl is-active "$ORIG")"
	elif [ "$ESSAI6" != 1 ] && { ! systemctl is-active -q "$ORIG" || [ ! -f /usr/local/lib/zmodemd/zmodemd.py ]; }; then
		echo "ESSAI ARRET : $ORIG pas actif, ou zmodemd absent de /usr/local/lib/zmodemd"
	else
		trap restaure EXIT INT TERM HUP
		section "préparation dans /run (rien sur le disque)"
		sudo -n rm -rf -- "${E:?}"
		sudo -n install -d -m 700 "$E"
		sudo -n cp -a /var/lib/zmodem "$E/etat"
		sudo -n tee "$E/essai.py" >/dev/null <<'PY'
# essai.py : le zmodemd installé, quatre fonctions remplacées : trois de la
# branche 053-donnees-ipv4 (zmodem_ipc.py, zmodemd.py LiaisonIP.monte) et
# apn_d_attache (0d:14) comme beyondx (troisième essai).
import sys
sys.path.insert(0, '/usr/local/lib/zmodemd')
import zmodem_ipc as ipc
import zmodemd as zd

for o, n in ((ipc, 'contexte_pdp'), (ipc, 'activation_pdp'), (zd.LiaisonIP, 'monte'),
             (ipc, 'apn_d_attache')):
    if not hasattr(o, n):
        print('essai : %s absent du zmodemd installe, arret' % n, flush=True)
        sys.exit(3)


def contexte_pdp(cid, apn, proto=0x02):
    nom = apn.encode('ascii')
    if not nom or len(nom) > 100 or not all(0x21 <= c < 0x7f for c in nom):
        raise ValueError('APN invalide')
    d = bytes([1, cid, proto]) + nom.ljust(101, b'\0') + bytes(16 + 4 + 2 + 1)
    assert len(d) == 127
    return (0x0d, 0x01, ipc.SET, d)


def activation_pdp(cid, marche):
    d = bytes([1 if marche else 0, cid]) + bytes(103)
    assert len(d) == 105
    return (0x0d, 0x04, ipc.SET, d)


def monte(self, ifn, ip, mtu):
    self._x('sysctl', '-qw', 'net.ipv6.conf.%s.disable_ipv6=1' % ifn)
    ok = self._x('ip', 'link', 'set', ifn, 'up')
    if 576 <= mtu <= 1500:
        ok = self._x('ip', 'link', 'set', ifn, 'mtu', str(mtu)) and ok
    ok = self._x('ip', 'addr', 'replace', ip + '/32', 'dev', ifn) and ok
    ok = self._x('ip', 'route', 'replace', 'default', 'dev', ifn,
                 'metric', str(self.METRIQUE)) and ok
    return ok


def apn_d_attache(apn, proto=0x02):
    """0d:14 SET, 194 octets, comme beyondx ztoscorenetworkingd.c
    l.1361-1373 : 1, profil 1, protocole 2 (IPv4), APN @3, IPv6[16] et
    IPv4[4] à zéro, 0, 0, P-CSCF 0, user[32] @127 et password[32] @159
    vides, auth 0 (aucune) @191, itinérance 2 (IPv4) @192, 0 @193."""
    nom = apn.encode('ascii')
    if not nom or len(nom) > 100 or not all(0x21 <= c < 0x7f for c in nom):
        raise ValueError('APN invalide')
    d = bytearray(194)
    d[0:3] = bytes([1, 1, proto])
    d[3:3 + len(nom)] = nom
    d[191], d[192], d[193] = 0, 0x02, 0
    d = bytes(d)
    print('essai : 0d:14 prepare, %d o, profil %d, protocole %d, apn %s, auth %d, itinerance %d'
          % (len(d), d[1], d[2], apn, d[191], d[192]), flush=True)
    return (0x0d, 0x14, ipc.SET, d)


ipc.contexte_pdp, ipc.activation_pdp, zd.LiaisonIP.monte = contexte_pdp, activation_pdp, monte
ipc.apn_d_attache = apn_d_attache

# Quatrième essai : comme net_configure de beyondx, dès la carte prête (pas
# 30 s après) : 0d:14, puis 08:0a et 08:08. Reseau.apn n'envoie que carte
# prête et pas inscrit ; l'attente ramenée à 1 s pour le premier envoi
# seulement, puis rendue (30 s), pour ne pas passer au candidat suivant.
if not hasattr(zd, 'Reseau') or not hasattr(zd.Reseau, 'apn') or not hasattr(zd.Reglages, 'attente_apn'):
    print('essai : Reseau.apn ou Reglages.attente_apn absent, arret', flush=True)
    sys.exit(3)
ATTENTE = zd.Reglages.attente_apn
zd.Reglages.attente_apn = 1.0
_apn = zd.Reseau.apn
_fait = []


def apn_essai(self):
    _apn(self)
    if _fait or getattr(self, 'essai_apn', None) is None:
        return
    _fait.append(1)
    d = self.d
    zd.Reglages.attente_apn = ATTENTE
    d.desarme('apn')
    d.arme('apn', ATTENTE, self.apn)
    for g, i, v, quoi in ((0x08, 0x0a, b'\x0b', 'reseaux 0x0b'), (0x08, 0x08, b'\x01', 'domaine 1')):
        d.journal('essai : %02x:%02x SET %s (comme beyondx)' % (g, i, quoi))
        d.envoie(g, i, ipc.SET, v, sur_reponse=lambda c, g=g, i=i: d.journal(
            'essai : reponse a %02x:%02x : 0x%04x' % (g, i, c)))


zd.Reseau.apn = apn_essai
print('essai 4, 053-donnees-ipv4 : 0d:14 + 08:0a + 08:08 comme beyondx des la carte prete ; '
      '0d:14 comme beyondx (IPv4, sans auth, itinerance IPv4), '
      '0d:01 IPv4 seul (127 o, enable puis cid), '
      '0d:04 enable puis cid sans PAP, IPv6 coupe sur rmnet0', flush=True)
sys.exit(zd.main(sys.argv[1:]))
PY
		sudo -n python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$E/essai.py" && echo "essai.py lisible"
		ls -la "$E" 2>&1 | sed 1d
		if [ "$ESSAI6" = 1 ] && ! module6; then
			echo "ESSAI ARRET : module corrigé pas chargé ; zmodemd d'essai pas lancé"
		else
		section "arrêt de l'original, lancement de l'essai"
		POST=(-p "ExecStopPost=/usr/bin/systemctl start --no-block $ORIG")
		if [ "$ESSAI6" = 1 ]; then
			POST=()	# l'original ne revient qu'au redémarrage (module d'origine)
		else
			sudo -n systemctl stop "$ORIG"
		fi
		echo "original : $(systemctl is-active "$ORIG")"
		sudo -n systemd-run --unit=zmodemd-essai --collect -p RuntimeMaxSec=600 "${POST[@]}" \
			/usr/bin/python3 -I "$E/essai.py" demon --etat "$E/etat" 2>&1
		T0=$(date +%s)
		# l'état publié par l'original reste jusqu'au premier de l'essai
		# (raz : modem=demarrage) ; seulement après, « registered » est le sien
		attend 'modem=(demarrage|en ligne)' 30 || echo "ESSAI : l'état n'a pas été republié en 30 s"
		if inscription essai && systemctl is-active -q zmodemd-essai.service; then
			echo "inscrit home après $(( $(date +%s) - T0 )) s"; etat
			spare "avant data on"
			section "data on"
			ip -s link show rmnet0 2>&1 | sed -n '3,6p'
			sudo -n timeout 5 sh -c "printf 'data on\n' > $CTL" && echo "data on envoyé"
			if attend 'data=1' 60; then
				echo "données montées après $(( $(date +%s) - T0 )) s"; etat
				ip -4 addr show dev rmnet0 2>&1
				echo "ipv6 disable_ipv6 = $(cat /proc/sys/net/ipv6/conf/rmnet0/disable_ipv6 2>&1)"
				ip route show default 2>&1
				resolvectl dns rmnet0 2>&1
				grep -E '^(Udp|Tcp):' /proc/net/snmp 2>&1
				section "essai DNS : resolvectl query free.fr"
				timeout 20 resolvectl query --interface=rmnet0 --cache=no free.fr 2>&1 | head -n 4
				section "essai TCP : 1.1.1.1:443 par rmnet0"
				sudo -n timeout 10 python3 -I -c '
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, 25, b"rmnet0")
s.settimeout(6)
try:
    s.connect(("1.1.1.1", 443)); print("TCP 1.1.1.1:443 : connecte")
except OSError as e:
    print("TCP 1.1.1.1:443 : %s" % e)' 2>&1
				section "essai ICMP : ping par rmnet0"
				ping -c 3 -W 2 -I rmnet0 1.1.1.1 2>&1 | tail -n 2
				spare "après DNS, TCP et ping"
				section "compteurs après"
				ip -s link show rmnet0 2>&1 | sed -n '3,6p'
				grep -E '^(Udp|Tcp):' /proc/net/snmp 2>&1
				journalctl -k -b --no-pager -o short-precise --since '-20 s' 2>&1 | grep -E 'mif: .*TX [0-9]' | tail -n 4
				section "data off"
				sudo -n timeout 5 sh -c "printf 'data off\n' > $CTL" && echo "data off envoyé"
				attend 'data=0' 15 && echo "données coupées"; sleep 5; etat
			else
				echo "ESSAI : pas de données en 60 s"; etat
			fi
		else
			echo "ESSAI : pas inscrit home en 300 s, ou l'essai s'est arrêté (code PIN pas tapé sur le téléphone ?)"
			echo "zmodemd-essai : $(systemctl is-active zmodemd-essai.service 2>/dev/null)"; etat
		fi
		section "journal de l'essai (zmodemd-essai)"
		journalctl -b --no-pager -o short-precise -u zmodemd-essai.service 2>&1 | tail -n 250
		section "octets des messages GPRS reçus et de 08:0a/08:08 (suites de 12 chiffres hex décimaux masquées)"
		journalctl -b --no-pager -o cat -u zmodemd-essai.service 2>&1 \
			| grep -E '(<-|->) (GPRS 0d|NET 08:0[a8])|reponse a 08' | tail -n 60 \
			| python3 -I -c '
import re, sys
for l in sys.stdin:
    l = l.rstrip()
    m = re.search(r"((?:NOTI|RESP|SET|INDI|GET) )([0-9a-f]{2,})$", l)
    if m:
        h = re.sub(r"[0-9]{12,}", lambda x: "<" + str(len(x.group()) // 2) + "o>", m.group(2))
        h = " ".join(re.findall(r"<[0-9]+o>|[0-9a-f]{2}", h))
        l = l[:m.start(2)] + "(" + str(len(m.group(2)) // 2) + " o) " + h
    print(l)'
		if [ "$ESSAI6" = 1 ]; then
			section "journal du noyau : pktproc et modem"
			journalctl -k -b --no-pager -o short-precise 2>&1 | grep -E 'zrn pktproc|PIF_INIT_DONE|INIT_START|zrn-modem' | tail -n 30
		fi
		fi	# module6
		restaure
		[ "$ESSAI6" = 1 ] && exit 0	# la borne suit le tube ; l'original revient au redémarrage
		section "original après remise"
		# l'état de l'essai (sim=pin) reste jusqu'au premier de l'original
		attend 'modem=(demarrage|en ligne)' 30 || echo "original : l'état n'a pas été republié en 30 s"
		inscription original; etat
		journalctl -b --no-pager -o short-precise -u "$ORIG" --since '-3 min' 2>&1 | tail -n 40
	fi
} 2>&1 | masque
echo "$F"
