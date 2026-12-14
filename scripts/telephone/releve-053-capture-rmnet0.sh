#!/bin/bash
# Capture de quelques secondes sur rmnet0 (données 4G de la 0.5.3 : seul
# l'ICMP revient ; docs/etudes/diagnostic-essais-053.md section 7). Accord de
# x13alx du 2026-12-13 : sudo, lecture seule, Wi-Fi coupé, données allumées.
# Écrit pour ztOS beyond1lte, 2026-12-13. Envoyé par scripts/releve-systeme.ps1
# -Sudo (le mot de passe est donné par x13alx dans la fenêtre, avant l'envoi) ;
# la sortie va dans releves/ (ignoré par Git).
#
# Rien n'est écrit sur le téléphone : un socket AF_PACKET en lecture
# (SOCK_DGRAM, rmnet0 seul), quelques paquets d'essai émis (2 pings, 2
# requêtes DNS en UDP, une ouverture TCP vers le port 443). Seuls les
# EN-TÊTES sont imprimés : adresses IP, ports, longueurs, drapeaux, sommes de
# contrôle (lues et recalculées). Aucun contenu de paquet, aucun numéro de
# séquence TCP.
set -u
F=FIN_; F=${F}CAPTURE_RMNET0	# borne assemblée à l'exécution
masque() {
	sed -E -e 's/[0-9]{6,}/<N>/g' \
		-e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<MAC>/g'
}
section() { echo; echo "===== $*"; }
{
	section "conditions (Wi-Fi coupé, données allumées)"
	date '+%F %T'
	nmcli -t -f DEVICE,TYPE,STATE device 2>&1
	ip -4 addr show dev rmnet0 2>&1
	ip route show default 2>&1
	ip -d link show rmnet0 2>&1
	resolvectl dns rmnet0 2>&1
	for k in disable_ipv6 accept_ra; do echo "ipv6 $k = $(cat /proc/sys/net/ipv6/conf/rmnet0/$k 2>&1)"; done
	for f in /sys/class/net/rmnet0/type /sys/class/net/rmnet0/mtu /sys/class/net/rmnet0/tx_queue_len; do echo "$f = $(cat $f 2>&1)"; done
	command -v ethtool >/dev/null && ethtool -k rmnet0 2>&1 | grep -E 'checksum|segmentation|scatter' | head -n 12
	if ! ip -4 addr show dev rmnet0 2>/dev/null | grep -q 'inet '; then
		echo "CAPTURE ARRET : rmnet0 n'a pas d'adresse IPv4 (données allumées ?)"
	elif ! sudo -n true 2>/dev/null; then
		echo "CAPTURE ARRET : sudo n'est pas ouvert (lancer releve-systeme.ps1 avec -Sudo)"
	else
		section "avant : compteurs"
		ip -s link show rmnet0 2>&1
		grep -E '^(Ip|Icmp|Udp|Tcp):' /proc/net/snmp 2>&1
		section "capture (8 s au plus, 80 paquets au plus ; en-têtes seulement)"
		sudo -n timeout 30 python3 -I - <<'PY' 2>&1
import socket, struct, subprocess, threading, time

IFN = 'rmnet0'
ETH_P_ALL = 0x0003
SO_BINDTODEVICE = 25
DUREE, MAXI = 8.0, 80
SENS = {0: 'entrant', 1: 'diffusion', 2: 'multidiff', 3: 'autre-hote', 4: 'SORTANT'}


def adresse_rmnet0():
    out = subprocess.run(['ip', '-4', '-o', 'addr', 'show', 'dev', IFN],
                         capture_output=True, text=True).stdout.split()
    return out[out.index('inet') + 1].split('/')[0] if 'inet' in out else ''


def dns_rmnet0():
    out = subprocess.run(['resolvectl', 'dns', IFN], capture_output=True, text=True).stdout
    return [w for w in out.replace(':', ' ').split() if w.count('.') == 3]


def somme(b):
    if len(b) % 2:
        b += b'\0'
    s = sum(struct.unpack('!%dH' % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xffff) + (s >> 16)
    return s


def verif_l4(ip, proto, seg):
    """La somme du segment, pseudo-en-tête compris : 0xffff si juste."""
    pseudo = ip[12:20] + struct.pack('!BBH', 0, proto, len(seg))
    return somme(pseudo + seg) == 0xffff


def a4(b):
    return '.'.join(str(x) for x in b)


def decrit(p, sens, moi):
    if not p:
        return 'vide'
    v = p[0] >> 4
    if v == 6:
        if len(p) < 40:
            return 'IPv6 tronqué (%d o)' % len(p)
        lon, nh, hl = struct.unpack_from('!HBB', p, 4)
        return 'IPv6 lu=%d charge=%d suivant=%d hops=%d %s -> %s' % (
            len(p), lon, nh, hl, socket.inet_ntop(socket.AF_INET6, p[8:24]),
            socket.inet_ntop(socket.AF_INET6, p[24:40]))
    if v != 4 or len(p) < 20:
        return 'ni IPv4 ni IPv6 : version %d, %d o' % (v, len(p))
    ihl = (p[0] & 15) * 4
    tos, tot, ident, ff, ttl, proto, csum = struct.unpack_from('!BHHHBBH', p, 1)
    ip = p[:ihl]
    src, dst = a4(p[12:16]), a4(p[16:20])
    l = ['IPv4 lu=%d total=%d%s ihl=%d tos=0x%02x id=0x%04x %s%s frag=%d ttl=%d proto=%d'
         % (len(p), tot, '' if tot == len(p) else ' (ECART LONGUEUR)', ihl, tos, ident,
            'DF' if ff & 0x4000 else '--', ' MF' if ff & 0x2000 else '', ff & 0x1fff, ttl, proto),
         'somme IP 0x%04x %s' % (csum, 'juste' if somme(ip) == 0xffff else 'FAUSSE'),
         '%s -> %s' % (src, dst)]
    if sens == 4 and moi:
        l.append('source = adresse de rmnet0' if src == moi else 'SOURCE DIFFERENTE de rmnet0')
    seg = p[ihl:tot] if tot <= len(p) else p[ihl:]
    if proto == 17 and len(seg) >= 8:
        sp, dp, ul, uc = struct.unpack_from('!HHHH', seg)
        etat = 'absente (0)' if uc == 0 else ('juste' if verif_l4(ip, 17, seg) else 'FAUSSE')
        l.append('UDP %d -> %d long=%d%s somme 0x%04x %s' % (
            sp, dp, ul, '' if ul == len(seg) else ' (ECART LONGUEUR %d)' % len(seg), uc, etat))
    elif proto == 6 and len(seg) >= 20:
        sp, dp = struct.unpack_from('!HH', seg)
        off = (seg[12] >> 4) * 4
        fl = seg[13]
        noms = ''.join(n for b, n in ((1, 'F'), (2, 'S'), (4, 'R'), (8, 'P'), (16, 'A'), (32, 'U'), (64, 'E'), (128, 'C')) if fl & b)
        win, tc = struct.unpack_from('!HH', seg, 14)
        opts, k, o = [], 0, seg[20:off]
        while k < len(o):
            t = o[k]
            if t == 0:
                break
            if t == 1:
                k += 1
                continue
            n = o[k + 1] if k + 1 < len(o) else 0
            if t == 2 and n == 4:
                opts.append('mss=%d' % struct.unpack_from('!H', o, k + 2)[0])
            elif t == 3 and n == 3:
                opts.append('ws=%d' % o[k + 2])
            else:
                opts.append({4: 'sackok', 5: 'sack', 8: 'ts'}.get(t, 'opt%d' % t))
            if n < 2:
                break
            k += n
        l.append('TCP %d -> %d [%s] entete=%d donnees=%d fenetre=%d options=%s somme 0x%04x %s' % (
            sp, dp, noms, off, len(seg) - off, win, ','.join(opts) or '-', tc,
            'juste' if verif_l4(ip, 6, seg) else 'FAUSSE'))
    elif proto == 1 and len(seg) >= 4:
        l.append('ICMP type=%d code=%d long=%d somme 0x%04x %s' % (
            seg[0], seg[1], len(seg), struct.unpack_from('!H', seg, 2)[0],
            'juste' if somme(seg) == 0xffff else 'FAUSSE'))
    return ' | '.join(l)


def essais(cibles):
    time.sleep(0.5)
    subprocess.run(['ping', '-c', '2', '-W', '2', '-I', IFN, '1.1.1.1'],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # une requête DNS « A free.fr » : seul son en-tête est imprimé
    q = struct.pack('!HHHHHH', 0x5a17, 0x0100, 1, 0, 0, 0) + b'\x04free\x02fr\x00' + struct.pack('!HH', 1, 1)
    for d in cibles:
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.setsockopt(socket.SOL_SOCKET, SO_BINDTODEVICE, IFN.encode())
            s.settimeout(2)
            s.sendto(q, (d, 53))
            try:
                s.recv(512)
                print('essai UDP vers %s:53 : reponse recue' % d, flush=True)
            except socket.timeout:
                print('essai UDP vers %s:53 : pas de reponse en 2 s' % d, flush=True)
            s.close()
        except OSError as e:
            print('essai UDP vers %s : %s' % (d, e), flush=True)
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.setsockopt(socket.SOL_SOCKET, SO_BINDTODEVICE, IFN.encode())
        s.settimeout(3)
        s.connect(('1.1.1.1', 443))
        print('essai TCP vers 1.1.1.1:443 : connecte', flush=True)
        s.close()
    except OSError as e:
        print('essai TCP vers 1.1.1.1:443 : %s' % e, flush=True)


moi = adresse_rmnet0()
cibles = (dns_rmnet0()[:1] + ['1.1.1.1'])
print('rmnet0 : %s ; essais : ping 1.1.1.1, UDP 53 vers %s, TCP 443 vers 1.1.1.1'
      % (moi or 'sans adresse', ', '.join(cibles)), flush=True)
c = socket.socket(socket.AF_PACKET, socket.SOCK_DGRAM, socket.htons(ETH_P_ALL))
c.bind((IFN, ETH_P_ALL))
c.settimeout(0.5)
t = threading.Thread(target=essais, args=(cibles,), daemon=True)
t0 = time.time()
t.start()
n = 0
while time.time() - t0 < DUREE and n < MAXI:
    try:
        p, a = c.recvfrom(65535)
    except socket.timeout:
        continue
    n += 1
    print('%5.2f s %-8s proto=0x%04x %s' % (time.time() - t0, SENS.get(a[2], str(a[2])), a[1],
                                           decrit(p, a[2], moi)), flush=True)
c.close()
t.join(1)
print('%d paquets captes' % n, flush=True)
PY
		section "après : compteurs et anneaux du modem"
		ip -s link show rmnet0 2>&1
		grep -E '^(Ip|Icmp|Udp|Tcp):' /proc/net/snmp 2>&1
		journalctl -k -b --no-pager -o short-precise --since '-30 s' 2>&1 | grep -E 'mif: .*TX [0-9]' | tail -n 12
	fi
} 2>&1 | masque
echo "$F"
