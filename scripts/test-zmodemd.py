#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# Essai à vide de zmodemd (kernel/beyond1lte/modem/zmodemd/) contre un faux
# modem : faux /dev/umts_boot0 (ioctl notés), canaux IPC et RFS par paires de
# sockets SOCK_SEQPACKET (une lecture = une trame, comme le pilote), fausse
# partition radio, fausse copie de NV. Rien de réel, aucun accès à /dev.
#   python3 -I scripts/test-zmodemd.py
# Cas : démarrage, carte absente, code PIN demandé, inscription refusée puis
# APN d'attache, perte de signal, modem perdu puis redémarré, échecs de
# démarrage jusqu'à la panne, tiroir de la carte, propriétaire unique, copies
# de NV (abîmée, d'origine abîmée, écriture par le modem), partitions par
# leur nom, et à chaque fois : aucune identité dans le journal ni l'état.
# 2026-12-13 : saisie du code PIN par le canal <run>/pin (faux, trop court,
# hors demande, juste, puis inscription), essais restants, droits du canal,
# code jamais au journal ; notifications nommées NOTI (plus « SET »).
# 2026-12-13, lot des données : tube de commande /run/ztoscorenetworking.ctl
# (cas_commandes, et ses droits en vrai dans cas_pin_session_reelle).
# 2026-12-13 (053-appel, A2) : l'appel dans l'état, l'écran d'appel ouvert
# et refermé par le tube du shell, le numéro seulement dans l'état.
# 2026-12-13 (053-appel, A1, A3) : appels entrants (02:02, 02:05, 02:06,
# answer 02:04, hangup 02:03 ; faux numéros) et son de l appel en simulation.
# 2026-12-13 (053-appel-sortant) : appel sortant (« call », 02:01) et
# touches pendant l'appel (« dtmf », 02:07) ; ni numéro ni touche au journal.
import errno
import hashlib
import os
import socket
import struct
import sys
import tempfile
import time

ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(ICI, '..', 'kernel', 'beyond1lte', 'modem', 'zmodemd'))
import zmodem_ipc as ipc        # noqa: E402
import zmodem_boot as boot      # noqa: E402
import zmodem_nv as znv         # noqa: E402
import zmodemd as zd            # noqa: E402
import zmodem_sms as zsms       # noqa: E402

# Faux, et servent à vérifier qu'ils ne sortent jamais
IMSI = '208150123456789'
IMEI = '356789104321987'
ICCID = '8933150123456789012'
CELLULE = 0x01a2b3c4
# faux : identifiant d'interface IPv6 et DNS IPv6 (préfixe de documentation)
V6_ID = bytes.fromhex('0a1b2c3d4e5f6071')
DNS6 = (bytes.fromhex('20010db8000000000000000000000053'), bytes.fromhex('20010db8000000000000000000000054'))
LAC = 0x5e5e

zd.Reglages.espacement_ouverture = 0.001
zd.Reglages.attente_apn = 0.15
zd.Reglages.attente_carte = 0.1
zd.Reglages.attente_en_ligne = 0.2
zd.Reglages.pas_en_ligne = 0.01
zd.Reglages.reprise = (0.05,)
zd.Reglages.reprises_max = 3
zd.Reglages.reprise_panne = 0.15
zd.Reglages.attente_donnees = 0.3
zd.Reglages.attente_arret_donnees = 0.15
zd.Reglages.reprise_donnees = (0.05,)
zd.Reglages.relecture_donnees = 0.02
zd.Reglages.releve_appel = 0.05
zd.Reglages.abandon_liberation = 0.4
zd.Reglages.sonnerie_apres_liberation = 0.2
zd.Reglages.attente_appel_sortant = 0.2
zd.Reglages.attente_touche = 0.1

ok = ko = 0


def verifie(cond, quoi):
    global ok, ko
    if cond:
        ok += 1
        print('OK %s' % quoi)
    else:
        ko += 1
        print('KO %s' % quoi)


# --- fausse partition radio --------------------------------------------------

TAILLE_NV = 4096
TOC = [('TOC', 0x0, 0x40008000, 0x410), ('BOOT', 0x420, 0x40000000, 0x200),
       ('MAIN', 0x700, 0x40010000, 70000), ('VSS', 0x12000, 0x47800000, 0x100),
       ('NV', 0x0, 0x45600000, TAILLE_NV), ('OFFSET', 0x7aa00, 0x0, 0x100)]


def fausse_radio(dossier):
    tete = b''.join(n.encode().ljust(12, b'\0') + struct.pack('<5I', p, a, t, 0, k + 1)
                    for k, (n, p, a, t) in enumerate(TOC))
    img = bytearray(0x13000)
    img[:len(tete)] = tete
    for k in range(0x420, len(img)):
        img[k] = k & 0xff
    p = os.path.join(dossier, 'radio')
    with open(p, 'wb') as f:
        f.write(img)
    return p


def fausse_nv(etat, contenu=None):
    d = os.path.join(etat, 'nv')
    os.makedirs(d, mode=0o700, exist_ok=True)
    nv = contenu if contenu is not None else (IMEI.encode() * 300)[:TAILLE_NV]
    with open(os.path.join(d, 'origine.bin'), 'wb') as f:
        f.write(nv)
    with open(os.path.join(d, 'origine.bin.md5'), 'w') as f:
        f.write(hashlib.md5(nv + b'Samsung_Android_RIL').hexdigest())
    return nv


# --- faux modem --------------------------------------------------------------

class FauxModem:
    def __init__(self, sc):
        self.sc = dict(pin=(0x00, 0x00), inscription=2, act=0x07, rsrp=85, rssi=60,
                       inscrit_apres_apn=False, poignee=(0xa00d, 0xaf00), statut=boot.EN_LIGNE,
                       code='2580', essais=3)
        self.sc.update(sc)
        self.pins = []
        self.sms_envoyes = []
        self.pdp = []
        self.recus = []
        self.apn = []
        self.ipc = self.rfs = None
        self.rfs_reponses = []
        self.mseq = 0

    def branche(self, ipc_, rfs_):
        self.ipc, self.rfs = ipc_, rfs_
        self.ipc.setblocking(False)
        self.rfs.setblocking(False)

    def coupe(self):
        for s in (self.ipc, self.rfs):
            if s:
                s.close()
        self.ipc = self.rfs = None

    def envoie(self, g, i, t, d, aseq=0):
        self.mseq = self.mseq % 255 + 1
        m = ipc.Message(g, i, t, d, self.mseq, aseq)
        self.ipc.send(m.trame())

    def gen(self, m, code=0x8000):
        self.envoie(0x80, 0x01, 2, struct.pack('<BBBH', m.groupe, m.index, m.type, code), m.mseq)

    def inscription(self, dom, etat=None, act=None, cause=0, typ=2, aseq=0):
        st = self.sc['inscription'] if etat is None else etat
        a = self.sc['act'] if act is None else act
        d = struct.pack('<BBBBHIB', a, dom, st, 0, LAC, CELLULE, cause)
        d += struct.pack('<HBBBH', 0x1234, self.sc.get('volte', 2), self.sc.get('urgence_ims', 2), 0, 0x77)
        self.envoie(0x08, 0x05, typ, d, aseq)

    def signal(self, rssi, rsrp):
        self.envoie(0x07, 0x06, 3, bytes([rssi, 0, 0, 20, rsrp, 10]) + struct.pack('<H', 100) + b'\x05')

    def fichier_sim(self, fid):
        if fid == 0x6fad:
            return b'\x00\x00\x00\x02'
        if fid == 0x6f07:
            ch = [int(c) for c in IMSI]
            o = [8, (ch[0] << 4) | 9]
            for k in range(1, 15, 2):
                o.append(ch[k] | (ch[k + 1] << 4))
            return bytes(o)
        return b''

    def pompe(self):
        if self.ipc is None:
            return
        while True:
            try:
                b = self.ipc.recv(65536)
            except BlockingIOError:
                break
            except OSError:
                return
            if not b:
                return
            m = ipc.lit_fmt(b)
            self.recus.append((m.groupe, m.index, m.type, m.donnees))
            self.repond(m)
        while True:
            try:
                b = self.rfs.recv(65536)
            except (BlockingIOError, OSError):
                break
            self.rfs_reponses.append(b)

    def repond(self, m):
        c = m.commande
        if c == 0x0107:
            self.gen(m)
            self.envoie(0x05, 0x01, 3, bytes(self.sc['pin']))
            self.signal(self.sc['rssi'], self.sc['rsrp'])
        elif c == 0x0501 and m.type == ipc.SET:
            # sec.h ipc_sec_pin_status_request_data : type, longueurs, pin1[8], pin2[8]
            d = m.donnees
            self.pins.append(bytes(d))
            if len(d) == 19 and d[0] == 3 and d[3:3 + d[1]] == self.sc['code'].encode():
                self.gen(m)
                self.sc['pin'] = (0x00, 0x00)
                self.sc['inscription'] = 2
                self.envoie(0x05, 0x01, 3, b'\x00\x00')
                self.inscription(3, etat=2, typ=3)
            else:
                self.sc['essais'] -= 1
                self.gen(m, 0x8010 if self.sc['essais'] else 0x800c)
                if not self.sc['essais']:
                    self.sc['pin'] = (0x03, 0x02)
        elif c == 0x0501:
            self.envoie(0x05, 0x01, 2, bytes(self.sc['pin']), m.mseq)
        elif c == 0x0508:
            self.envoie(0x05, 0x08, 2, bytes([0, 3, 0, self.sc['essais']]), m.mseq)
        elif c == 0x0803:
            # sc['servant'] : le réseau où le modem se pose (20801 : Orange,
            # itinérance nationale de Free, essai de x13alx du 2026-12-13)
            self.envoie(0x08, 0x03, 2, b'\x00\x00\x00' + self.sc.get('servant', b'20815') + b'#'
                        + struct.pack('<H', LAC), m.mseq)
        elif c == 0x0802:
            self.envoie(0x08, 0x02, 2, b'\x02', m.mseq)
        elif c == 0x0a03:
            sn = self.sc.get('imei_modem', IMEI + '05').encode()
            self.envoie(0x0a, 0x03, 2, bytes([1, len(sn)]) + sn.ljust(32, bytes(1)), m.mseq)
        elif c == 0x0a01:
            self.envoie(0x0a, 0x01, 2, b'\x01' + b'G973FXXU9FVA1'.ljust(32, b'\0'), m.mseq)
        elif c == 0x0805:
            self.inscription(m.donnees[1], aseq=m.mseq)
        elif c == 0x050f:
            app = bytes([1, 16]) + bytes.fromhex('a0000000871002f230ff018907020000') + bytes(6)
            self.envoie(0x05, 0x0f, 2, b'\x01' + app, m.mseq)
        elif c == 0x0505:
            fid = struct.unpack_from('<H', m.donnees, 19)[0]
            f = self.fichier_sim(fid)
            if fid == 0x6fb7 and 'ecc_sw' in self.sc:
                self.gen(m)
                self.envoie(0x05, 0x05, 2, struct.pack('>H', self.sc['ecc_sw']) + b'\x00', m.mseq)
                return
            if fid == 0x6fb7 and 'ecc_fcp' in self.sc:
                f = self.sc['ecc_fcp']
            if fid == 0x6fb7 and 'ecc_sim' in self.sc:
                fcp = bytes([0x80, 2, 0, len(self.sc['ecc_sim']), 0x82, 2, 0x41, 0x21])
                f = bytes([0x62, len(fcp)]) + fcp if m.donnees[0] == 0xc0 else self.sc['ecc_sim']
            if fid == 0x6fb7 and self.sc.get('ecc'):
                # 0.6 : EF_ECC, linéaire fixe (sc['ecc'] : les enregistrements)
                enr = self.sc['ecc']
                if m.donnees[0] == 0xc0:
                    fcp = bytes([0x82, 5, 0x42, 0x21, 0, len(enr[0]), len(enr)])
                    f = bytes([0x62, len(fcp)]) + fcp
                else:
                    f = enr[m.donnees[34] - 1]
            self.gen(m)
            self.envoie(0x05, 0x05, 2, bytes([0x90, 0x00, len(f)]) + f, m.mseq)
        elif c == 0x0d01:
            self.pdp.append(('def', bytes(m.donnees)))
            self.type_pdp = m.donnees[2]
            # sc['refus_v6'] : le modem refuse le type 6 (IPv4v6)
            refus = self.sc.get('refus_v6') and m.donnees[2] == 6
            self.gen(m, 0x8001 if refus else self.sc.get('code_0d01', 0x8000))
        elif c == 0x0d04:
            # état à l'octet 0, cid à l'octet 1 (libsec-ril ; beyondx
            # ztoscorenetworkingd.c l.1276)
            self.pdp.append(('act' if m.donnees[0] else 'arret', bytes(m.donnees)))
            if m.donnees[0]:
                self.gen(m, self.sc.get('code_0d04', 0x8000))
                if self.sc.get('code_0d04', 0x8000) != 0x8000 or self.sc.get('muet'):
                    return
                if self.sc.get('cause_refus'):
                    self.envoie(0x0d, 0x10, 3, bytes([1, 3, self.sc['cause_refus']]))
                    return
                cfg = bytearray(154)
                cfg[0], cfg[1] = 1, 1
                cfg[3:7] = bytes(self.sc.get('ip', (10, 64, 7, 9)))
                cfg[7:11], cfg[11:15] = bytes([212, 27, 40, 240]), bytes([212, 27, 40, 241])
                struct.pack_into('<H', cfg, 152, self.sc.get('mtu', 1430))
                if self.sc.get('v6_id') and getattr(self, 'type_pdp', 2) == 6:
                    # double pile : identifiant d'interface @0x2b, DNS IPv6 @0x63 et @0x73
                    cfg[0x2b:0x33] = self.sc['v6_id']
                    cfg[0x63:0x73] = DNS6[0]
                    cfg[0x73:0x83] = DNS6[1]
                    if self.sc.get('v6_seul'):
                        cfg[3:15] = bytes(12)
                if self.sc.get('etat_avant_adresse'):
                    self.envoie(0x0d, 0x10, 3, bytes([1, 1, 0]))
                    self.envoie(0x0d, 0x09, 3, bytes(cfg))
                else:
                    self.envoie(0x0d, 0x09, 3, bytes(cfg))
                    self.envoie(0x0d, 0x10, 3, bytes([1, 1, 0]))
            else:
                self.gen(m)
                if not self.sc.get('arret_muet'):
                    self.envoie(0x0d, 0x10, 3, bytes([0, 3, 0]))     # cid 0, état 3 (cpd.py l.871)
        elif c == 0x0206:
            # la liste des appels (call.h ipc_call_list_entry), depuis
            # sc['appels'] : [(statut, numéro)] ; un faux modem qui la tronque
            # avec sc['liste_tronquee']
            appels = self.sc.get('appels', [])
            d = bytes([len(appels)])
            for k, (st, num) in enumerate(appels):
                n = num.encode()
                d += struct.pack('<BBBBBBBB', 0, 1, k + 1, 2, st, 0, len(n), 0) + n
            if self.sc.get('liste_tronquee'):
                d = d[:-3]
            self.envoie(0x02, 0x06, 2, d, m.mseq)
        elif c == 0x0204:
            self.gen(m, self.sc.get('code_0204', 0x8000))
        elif c == 0x0201:
            # appel sortant : sc['code_0201'] (refus), sc['muet_0201'] (aucune réponse)
            if not self.sc.get('muet_0201'):
                self.gen(m, self.sc.get('code_0201', 0x8000))
        elif c == 0x0207:
            # une touche : sc['dtmf'] = gen (80:01 seule), resp (02:07 seule),
            # les_deux, muet, refus (80:01 0x8010)
            mode = self.sc.get('dtmf', 'gen')
            if mode in ('gen', 'les_deux'):
                self.gen(m)
            if mode == 'refus':
                self.gen(m, 0x8010)
            if mode in ('resp', 'les_deux'):
                self.envoie(0x02, 0x07, 2, b'\x00', m.mseq)
        elif c == 0x0d14:
            self.apn.append(m.donnees[3:104].split(b'\0')[0].decode())
            self.gen(m)
            if self.sc['inscrit_apres_apn']:
                self.inscription(3, etat=2, act=0x07, typ=3)
        elif c == 0x040a and m.type == ipc.GET:
            # sms.h ipc_sms_svc_center_addr_header : longueur, adresse (inventée) ;
            # sc['centre_refus'] : autant de refus 0x8003 d'abord (carte pas
            # prête, cpd.py l.472-473) ; sc['centre_muet'] : aucune réponse
            self.centres_demandes = getattr(self, 'centres_demandes', 0) + 1
            if self.sc.get('centre_muet'):
                pass
            elif self.centres_demandes <= self.sc.get('centre_refus', 0):
                self.gen(m, 0x8003)
            else:
                self.envoie(0x04, 0x0a, 2, self.sc.get('centre', bytes([7, 0x91, 0x33, 0, 0, 0, 0, 0xf0])), m.mseq)
        elif c == 0x0401 and m.type == ipc.EXEC:
            self.sms_envoyes.append(bytes(m.donnees))
            code = self.sc.get('code_0401', 0x8000)
            self.gen(m, code)
            verdicts = self.sc.get('verdicts_0401', [0x0000])
            v = verdicts[min(len(self.sms_envoyes), len(verdicts)) - 1]
            if code == 0x8000 and v is not None:
                # sms.h ipc_sms_send_msg_response_data : type, ack, id (TP-MR), ?
                self.envoie(0x04, 0x01, 3, struct.pack('<BHBB', 2, v, len(self.sms_envoyes), 0))
        else:
            self.gen(m)

    def demande_rfs(self, idx, ident, d):
        self.rfs.send(struct.pack('<IBB', 6 + len(d), idx, ident) + d)


class FauxMateriel:
    def __init__(self, modem):
        self.modem = modem
        self.appels = []
        self.morceaux = []
        self.mots = []
        self.poignee = []

    def ouvre_boot(self):
        self.appels.append('ouvre')
        self.poignee = list(self.modem.sc['poignee'])

    def ferme_boot(self):
        self.appels.append('ferme')

    def ioctl(self, req, arg=None):
        self.appels.append((req, arg))
        return 0

    def envoie_morceau(self, d, m_off, b_off, total):
        self.morceaux.append((len(d), m_off, b_off, total, hashlib.md5(d).hexdigest()))

    def ecrit_mot(self, w):
        self.mots.append(w)

    def lit_mot(self):
        return self.poignee.pop(0) if self.poignee else 0

    def statut(self):
        return self.modem.sc['statut']

    def ouvre_canaux(self):
        a, b = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        c, e = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        self.modem.branche(b, e)
        a.setblocking(False)
        c.setblocking(False)
        return a.detach(), c.detach()


class FausseLiaison(zd.LiaisonIP):
    """Les commandes ip et resolvectl notées, jamais lancées ; table des
    routes du noyau fausse (route du Wi-Fi, métrique 600, à la demande)."""

    def __init__(self, journal, racine):
        self.cmds = []
        self.refus = set()      # premiers mots refusés (« ip addr »...)
        self.wifi = False
        self.octets = None      # (reçus, émis) de rmnet0, ou None : pas de compteur
        super().__init__(journal, os.path.join(racine, 'route'))
        self.ecrit_routes()

    def ecrit_routes(self):
        t = 'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n'
        if self.wifi:
            t += 'wlan0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0\n'
        with open(self.routes, 'w') as f:
            f.write(t)

    def lance(self, *cmd):
        self.cmds.append(cmd)
        return ' '.join(cmd[:2]) not in self.refus

    def compteurs(self, ifn):
        return self.octets

    def faites(self, *debut):
        return [c for c in self.cmds if c[:len(debut)] == debut]


class Banc:
    def __init__(self, gid_session=None, **sc):
        self.racine = tempfile.mkdtemp(prefix='zmodemd-')
        self.gid_session = os.getgid() if gid_session is None else gid_session
        self.etat = os.path.join(self.racine, 'var', 'lib', 'zmodem')
        self.run = os.path.join(self.racine, 'run', 'zmodemd')
        self.status = os.path.join(self.racine, 'run', 'ztoscorenetworking', 'status')
        self.ctl = os.path.join(self.racine, 'run', 'ztoscorenetworking.ctl')
        self.sms_log = os.path.join(self.racine, 'var', 'lib', 'ztoscorenetworking', 'sms', 'log')
        self.appels_log = os.path.join(self.racine, 'var', 'lib', 'ztoscorenetworking', 'calls')
        self.radio = fausse_radio(self.racine)
        self.nv = fausse_nv(self.etat)
        self.modem = FauxModem(sc)
        self.mat = FauxMateriel(self.modem)
        self.lignes = []
        self.prevenu = 0
        self.dits = []          # ce que le démon a dit au shell (2026-12-13, A2)
        self.ztos = os.path.join(self.racine, 'var', 'lib', 'ztos')
        self.ztos_etc = os.path.join(self.racine, 'etc', 'ztos')
        os.makedirs(self.ztos)
        os.makedirs(self.ztos_etc)
        self.ip = FausseLiaison(self.lignes.append, self.racine)
        if 'choix_donnees' in sc:      # 0.5.3.1 : le choix gardé d'un démarrage d'avant
            os.makedirs(self.etat, exist_ok=True)
            with open(os.path.join(self.etat, 'donnees'), 'w') as f:
                f.write(sc['choix_donnees'] + chr(10))
        if sc.get('donnees_off'):
            open(os.path.join(self.ztos, 'donnees.off'), 'w').close()
        if sc.get('ipv6_on'):          # 0.6 : le témoin de la double pile
            open(os.path.join(self.ztos, 'donnees-ipv6.on'), 'w').close()
        if 'apn_garde' in sc:
            os.makedirs(self.etat, exist_ok=True)
            with open(os.path.join(self.etat, 'apn'), 'w') as f:
                f.write(sc['apn_garde'] + chr(10))
        # 0.6, lot 7 : la détection d'oreille ; sc['oreille'] la pose, sinon absente
        self.oreille = os.path.join(self.racine, 'sys', '1-0048')
        self.entrees = os.path.join(self.racine, 'proc-input-devices')
        self.dev = os.path.join(self.racine, 'dev-input')
        os.makedirs(self.dev)
        if sc.get('oreille'):
            os.makedirs(self.oreille)
            for f in ('ear_detect', 'ear_lowpower', 'ear_state'):
                with open(os.path.join(self.oreille, f), 'w') as fo:
                    fo.write('0' + chr(10) if f != 'ear_state' else '-1' + chr(10))
            if sc['oreille'] == 'refus':
                os.remove(os.path.join(self.oreille, 'ear_detect'))
                os.mkdir(os.path.join(self.oreille, 'ear_detect'))
            with open(self.entrees, 'w') as fo:
                fo.write('I: Bus=0018\nN: Name="s6sy761"\nH: Handlers=event2\n\n'
                         'I: Bus=0018\nN: Name="s6sy761 ear"\nH: Handlers=kbd event7\n\n')
            os.mkfifo(os.path.join(self.dev, 'event7'))
        # 0.6, lot 8 : un faux pilote du son (sc['son'] : ses paramètres) et un faux zson-bt-appel
        self.abox = os.path.join(self.racine, 'abox')
        self.zson_bt = os.path.join(self.racine, 'zson-bt-appel')
        if 'son' in sc:
            os.makedirs(self.abox)
            for k, v in sc['son'].items():
                with open(os.path.join(self.abox, k), 'w') as fo:
                    fo.write(v + chr(10))
            with open(self.zson_bt, 'w') as fo:
                fo.write('#!/bin/sh' + chr(10) + 'echo "$1" >> "$0.appels"' + chr(10)
                         + 'exit %d' % sc.get('bt_code', 0) + chr(10))
            os.chmod(self.zson_bt, 0o755)
        self.d = zd.Demon(self.mat, self.radio, self.etat, self.run, self.status,
                          journal=self.lignes.append, prevenir=self.previens,
                          gid_session=self.gid_session,
                          coupures=(self.ztos, self.ztos_etc), liaison=self.ip, journal_sms=self.sms_log,
                          journal_appels=self.appels_log, telephonie=sc.get('telephonie', 'arret'),
                          oreille=(self.oreille, self.entrees, self.dev), abox=self.abox, zson_bt=self.zson_bt,
                          casque=sc.get('casque', False),
                          dire=lambda *l: self.dits.append(b''.join(l)))

    def tape_pin(self, texte):
        fd = os.open(os.path.join(self.run, 'pin'), os.O_WRONLY | os.O_NONBLOCK)
        os.write(fd, texte.encode())
        os.close(fd)

    def commande(self, texte):
        fd = os.open(self.ctl, os.O_WRONLY | os.O_NONBLOCK)
        os.write(fd, texte if isinstance(texte, bytes) else texte.encode())
        os.close(fd)

    def previens(self):
        self.prevenu += 1

    def tourne(self, duree, jusqua=None):
        fin = time.monotonic() + duree
        while time.monotonic() < fin:
            self.d.tour(0.005)
            self.modem.pompe()
            if jusqua and jusqua():
                return True
        return False

    def lance(self, duree=0.3, jusqua=None):
        self.d.demarre_modem()
        return self.tourne(duree, jusqua)

    def status_lu(self):
        try:
            with open(self.status) as f:
                return dict(l.split('=', 1) for l in f.read().splitlines())
        except OSError:
            return {}

    def envoyes(self, cmd):
        return [r for r in self.modem.recus if ((r[0] << 8) | r[1]) == cmd]

    def sans_identite(self, quoi):
        texte = '\n'.join(self.lignes)
        try:
            with open(self.status) as f:
                # l'IMEI est dans l'état publié (0640, accord de x13alx) : ses
                # deux lignes seules ; tout le reste est vérifié
                texte += ''.join(l for l in f if not l.startswith(('imei=', 'imei_sv=')))
        except OSError:
            pass
        mes = os.path.join(self.run, 'mesures')
        if os.path.exists(mes):
            with open(mes) as f:
                texte += f.read()
        fuites = [x for x in (IMSI, IMSI[5:], IMEI, ICCID, '%x' % CELLULE, '%d' % CELLULE,
                              '%x' % LAC, '%d' % LAC, '10.64.7.9', '10.64.8.1', '212.27.40',
                              V6_ID.hex(), 'a1b:2c3d', '2001:db8')
                  if x in texte]
        verifie(not fuites, '%s : aucune identite dans le journal, l etat, les mesures' % quoi)

    def fichiers_hors_place(self):
        hors = []
        for d, _, fs in os.walk(self.racine):
            for f in fs:
                p = os.path.join(d, f)
                if p in (self.radio, self.ctl, self.ip.routes, self.sms_log) or p.startswith(self.etat + os.sep) \
                        or p == os.path.join(self.ztos, 'donnees-ipv6.on') \
                        or p.startswith(self.run + os.sep) \
                        or p.startswith(os.path.dirname(self.sms_log) + os.sep) \
                        or p.startswith(os.path.dirname(self.status) + os.sep):
                    continue
                hors.append(p)
        return hors


# --- cas ---------------------------------------------------------------------

def cas_demarrage():
    b = Banc()
    b.lance(0.5, lambda: b.status_lu().get('registered') == 'home'
            and b.status_lu().get('operator') == 'Free' and b.status_lu().get('bars') == '4')
    b.tourne(0.05)
    req = [a[0] for a in b.mat.appels if isinstance(a, tuple)]
    sec = [struct.unpack('<4I', a[1])[0] for a in b.mat.appels
           if isinstance(a, tuple) and a[0] == boot.SECURITY_REQ]
    verifie(req[0] == boot.MODEM_RESET and req[-4:] == [boot.MODEM_ON, boot.MODEM_BOOT_ON,
            boot.MODEM_DL_START, boot.MODEM_BOOT_OFF], 'demarrage : ordre RESET ... ON, BOOT_ON, DL_START, BOOT_OFF')
    verifie(sec == [2, 7, 0], 'demarrage : securite 2, 7, 0 (ordre de cpboot)')
    s7 = [struct.unpack('<4I', a[1]) for a in b.mat.appels
          if isinstance(a, tuple) and a[0] == boot.SECURITY_REQ][1]
    verifie(s7[1:3] == (0x8000, 0x410), 'demarrage : securite 7 sur la TOC (+0x8000, 0x410)')
    main = [m for m in b.mat.morceaux if m[3] == 70000]
    verifie(len(main) == 2 and main[0][0] == 62 * 1024 and main[1][1] == 0x10000 + 62 * 1024,
            'demarrage : MAIN en morceaux de 62 Kio, adresses suivies')
    nv = [m for m in b.mat.morceaux if m[1] == 0x5600000]
    verifie(len(nv) == 1 and nv[0][4] == hashlib.md5(b.nv).hexdigest(),
            'demarrage : NV envoyee depuis la copie de travail, octets identiques')
    verifie(b.mat.mots == [0x900d, 0x9f00], 'demarrage : poignee de main 0x900d puis 0x9f00')
    attendu = [(g, i, t, d) for g, i, t, d in ipc.OUVERTURE]
    reste = iter(b.modem.recus)
    verifie(b.modem.recus[0] == attendu[0] and all(any(r == a for r in reste) for a in attendu),
            'demarrage : ouverture dans l ordre de rild (les lectures de carte s intercalent)')
    sn = b.envoyes(0x0a03)
    verifie(not b.envoyes(0x0a02) and len(sn) == 1 and sn[0][2] == ipc.GET and sn[0][3] == bytes([1]),
            'demarrage : IMSI jamais demande ; IMEI demande une fois (0a:03 GET, type 01, misc.h)')
    st = b.status_lu()
    verifie(st.get('modem') == 'en ligne' and st.get('sim') == 'ready', 'demarrage : modem en ligne, carte prete')
    verifie(st.get('registered') == 'home' and st.get('tech') == '4G' and st.get('operator') == 'Free',
            'demarrage : inscrit, 4G, Free')
    verifie(st.get('bars') == '4', 'demarrage : -85 dBm RSRP -> 4 barres')
    verifie(any('carte : reseau 20815' in l for l in b.lignes), 'demarrage : reseau de la carte lu (MCC+MNC seulement)')
    verifie(any(l.endswith('inscription donnees : home 4G act 0x07') for l in b.lignes),
            'demarrage : code d acces radio au journal (inscription donnees : home 4G act 0x07)')
    # 0.5.3.1 : l'APN de la table est donné dès la carte lue (avant : après
    # 30 s sans inscription), une fois, puis plus rien une fois inscrit
    verifie(b.modem.apn == ['free'] and any(l == 'apn d attache free des la carte lue' for l in b.lignes),
            'demarrage : APN d attache « free » (20815) des la carte lue, une fois')
    verifie(b.prevenu >= 2, 'demarrage : ztMETRO prevenu')
    verifie(not b.fichiers_hors_place(), 'demarrage : rien ecrit hors de l etat, de /run et du status')
    m = b.d.mesures.instantane()
    verifie(m['demarrages_modem'] == 1 and m['messages_envoyes'] >= 8 and m['reveils'] > 0
            and m['memoire_max_kio'] > 0, 'demarrage : mesures tenues (reveils, messages, memoire)')
    b.sans_identite('demarrage')
    return b


def cas_rfs(b):
    # écriture de NV par le modem, puis demandes de fichiers
    neuf = b'\x5a' * 16
    b.modem.demande_rfs(0x02, 7, struct.pack('<II', 0x100, 16) + neuf)
    b.modem.demande_rfs(0x02, 8, struct.pack('<II', TAILLE_NV - 4, 16) + neuf)
    nom = b'../../etc/passwd\0'
    b.modem.demande_rfs(0x11, 9, struct.pack('<II', os.O_RDONLY, len(nom)) + nom)
    nom2 = b'/efs/cbd/compteur.dat\0'
    b.modem.demande_rfs(0x11, 10, struct.pack('<II', os.O_RDWR | os.O_CREAT, len(nom2)) + nom2)
    b.modem.demande_rfs(0x77, 11, b'')
    b.modem.demande_rfs(0x03, 12, struct.pack('<iI', 999, 10))
    b.tourne(0.2, lambda: len(b.modem.rfs_reponses) >= 6)
    rep = {r[5]: r for r in b.modem.rfs_reponses}
    trav = os.path.join(b.etat, 'nv', 'nv_data.bin')
    with open(trav, 'rb') as f:
        d = f.read()
    with open(trav + '.md5') as f:
        m = f.read()
    verifie(d[0x100:0x110] == neuf and m == hashlib.md5(d + b'Samsung_Android_RIL').hexdigest(),
            'rfs : ecriture de NV gardee, empreinte a jour')
    verifie(7 in rep and rep[7][6] == 1 and 8 in rep and rep[8][6] == 0,
            'rfs : ecriture de NV hors bornes refusee, dans les bornes acceptee')
    with open(os.path.join(b.etat, 'nv', 'origine.bin'), 'rb') as f:
        verifie(f.read() == b.nv, 'rfs : copie d origine jamais modifiee')
    verifie(9 in rep and struct.unpack_from('<i', rep[9], 6)[0] == -1, 'rfs : chemin avec .. refuse')
    verifie(10 in rep and struct.unpack_from('<i', rep[10], 6)[0] >= 0
            and os.path.exists(os.path.join(b.etat, 'rfs', 'efs', 'cbd', 'compteur.dat')),
            'rfs : fichier du modem cree dans <etat>/rfs')
    verifie(11 in rep and 12 in rep and b.d.fd_ipc is not None,
            'rfs : demande inconnue et descripteur faux : reponse d erreur, service vivant')
    b.sans_identite('rfs')


def cas_carte_absente():
    b = Banc(pin=(0x80, 0x00), inscription=4, act=0x03)
    b.lance(0.4, lambda: b.status_lu().get('sim') == 'absent')
    b.tourne(zd.Reglages.attente_apn * 1.5)
    st = b.status_lu()
    verifie(st.get('sim') == 'absent', 'carte absente : sim=absent publie')
    verifie(st.get('registered') == 'denied' and st.get('bars') == '0',
            'carte absente : pas inscrit (urgences seules), 0 barre')
    verifie(not b.modem.apn and not b.envoyes(0x0505), 'carte absente : ni lecture de carte ni APN')
    verifie(any('pas de carte' in l for l in b.lignes), 'carte absente : dit dans le journal')
    b.sans_identite('carte absente')


def cas_pin():
    b = Banc(pin=(0x03, 0x01), inscription=4)
    b.lance(0.4, lambda: b.status_lu().get('sim') == 'pin')
    b.tourne(zd.Reglages.attente_apn * 1.5)
    st = b.status_lu()
    verifie(st.get('sim') == 'pin', 'code PIN : sim=pin publie')
    verifie(not b.envoyes(0x0502) and not b.envoyes(0x0505) and not b.modem.apn,
            'code PIN : aucun code envoye, carte non lue, pas d APN')
    b2 = Banc(pin=(0x03, 0x02))
    b2.lance(0.3, lambda: b2.status_lu().get('sim') == 'puk')
    verifie(b2.status_lu().get('sim') == 'puk', 'code PUK : sim=puk publie')
    b.sans_identite('code PIN')


def cas_pin_saisie():
    """2026-12-13 : le code saisi dans les Paramètres, par <run>/pin."""
    b = Banc(pin=(0x03, 0x01), inscription=4)
    b.lance(0.4, lambda: b.status_lu().get('sim_retries') == '3')
    st = b.status_lu()
    verifie(st.get('sim') == 'pin' and st.get('sim_retries') == '3' and st.get('sim_pin') == '',
            'saisie : sim=pin, 3 essais (05:08), rien d envoye seul')
    p = os.path.join(b.run, 'pin')
    s = os.stat(p)
    r = os.stat(b.run)
    verifie(os.path.exists(p) and (s.st_mode & 0o777) == 0o620 and s.st_gid == b.gid_session
            and (r.st_mode & 0o777) == 0o710 and r.st_gid == b.gid_session
            and all(r_[2] != ipc.SET for r_ in b.envoyes(0x0501)),
            'saisie : <run> 0710 et <run>/pin 0620, groupe de la session, aucun code envoye seul')
    b.tape_pin('pin 9137\n')
    b.tourne(0.4, lambda: b.status_lu().get('sim_retries') == '2')
    st = b.status_lu()
    verifie(st.get('sim_pin') == 'faux' and st.get('sim_retries') == '2' and st.get('sim') == 'pin',
            'saisie : code faux -> sim_pin=faux, 2 essais')
    verifie(len(b.modem.pins) == 1 and b.modem.pins[0][:2] == b'\x03\x04' and len(b.modem.pins[0]) == 19,
            'saisie : 05:01 SET de 19 octets, type PIN1, longueur 4 (sec.h l.98-104)')
    b.tape_pin('pin 12\n')
    b.tourne(0.1)
    verifie(len(b.modem.pins) == 1 and any('pas 4 a 8 chiffres' in l for l in b.lignes),
            'saisie : code trop court ecarte, rien envoye')
    b.tape_pin('pin 2580\n')
    b.tourne(0.6, lambda: b.status_lu().get('registered') == 'home')
    st = b.status_lu()
    verifie(st.get('sim') == 'ready' and st.get('sim_pin') == '' and st.get('sim_retries') == '',
            'saisie : code juste -> carte prete')
    verifie(st.get('registered') == 'home' and any('carte deverrouillee' in l for l in b.lignes),
            'saisie : suivi jusqu a l inscription (home)')
    journal = '\n'.join(b.lignes)
    with open(b.status) as f:
        journal += f.read()
    verifie(all(x not in journal for x in ('9137', '2580', '39313337', '32353830'))
            and 'SEC 05:01 SET <19 octets>' in journal,
            'saisie : code jamais au journal ni dans l etat (decrit : <19 octets>)')
    verifie('SEC 05:01 NOTI' in journal and not any(l.startswith('<- ') and ' SET ' in l for l in b.lignes),
            'journal : notifications du modem nommees NOTI, jamais SET')
    fichiers = [os.path.join(d, f) for d, _, fs in os.walk(b.racine) for f in fs
                if f not in ('pin', 'ztoscorenetworking.ctl')]   # les tubes : rien n'y reste
    contenu = b''
    for x in fichiers:
        with open(x, 'rb') as f:
            contenu += f.read()
    verifie(b'2580' not in contenu and b'9137' not in contenu, 'saisie : code dans aucun fichier')
    b.sans_identite('saisie du code PIN')
    b.d.arrete()
    verifie(not os.path.exists(p), 'saisie : canal retire a l arret')
    b2 = Banc()
    b2.lance(0.3, lambda: b2.status_lu().get('sim') == 'ready')
    b2.tape_pin('pin 2580\n')
    b2.tourne(0.1)
    verifie(not b2.modem.pins and any('hors demande' in l for l in b2.lignes),
            'saisie : code hors demande de la carte ignore')


SESSION = 4242      # uid et gid de la fausse session (cas réel, en root)
AUTRE = 4343        # un autre utilisateur


def en_tant_que(uid, gid, action):
    """action() dans un processus fils sous uid:gid (sans autre groupe) ;
    -> 'ok', ou le nom de l'erreur (EACCES...)."""
    lu, ecrit = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.close(lu)
        try:
            os.setgroups([])
            os.setgid(gid)
            os.setuid(uid)
            action()
            r = b'ok'
        except OSError as e:
            r = errno.errorcode.get(e.errno, str(e.errno)).encode()
        os.write(ecrit, r)
        os._exit(0)
    os.close(ecrit)
    r = os.read(lu, 64).decode()
    os.close(lu)
    os.waitpid(pid, 0)
    return r


def cas_pin_session_reelle():
    """Relevé de x13alx du 2026-12-13, 12 h 15 : le code n'arrivait pas
    (<run> pas traversable). Ici, en vrai, en root : zmodemd démarre, la
    session s'ouvre APRÈS et écrit sous SON uid ; un autre utilisateur est
    refusé ; puis zmodemd redémarre, la session écrit encore."""
    if os.getuid() != 0:
        # 0.6 : la suite complète tourne SANS root (tests-rapides.sh l'exige) :
        # ce cas y est sauté, dit, sans compter de KO ; il est passé en root
        # par le banc du shell 15 (wsl -u root). ZMODEMD_EXIGE_ROOT=1 en refait un KO.
        if os.environ.get('ZMODEMD_EXIGE_ROOT') == '1':
            verifie(False, 'session reelle : a lancer en root (wsl -u root)')
        else:
            print('SAUTE session reelle : demande root (wsl -u root) ; passee par le banc root du shell 15')
        return
    b = Banc(pin=(0x03, 0x01), inscription=4, gid_session=SESSION)
    os.chmod(b.racine, 0o755)               # mkdtemp : 0700 ; /run est traversable sur le téléphone
    b.lance(0.4, lambda: b.status_lu().get('sim_retries') == '3')
    p = os.path.join(b.run, 'pin')
    # la session s'ouvre maintenant (après zmodemd) : rien n'est repris côté démon
    def ecrire(c):
        def f():
            fd = os.open(p, os.O_WRONLY | os.O_NONBLOCK)
            os.write(fd, c)
            os.close(fd)
        return f
    verifie(en_tant_que(AUTRE, AUTRE, ecrire(b'pin 2580\n')) == 'EACCES',
            'session reelle : un autre utilisateur ne peut pas ecrire (EACCES)')
    verifie(en_tant_que(SESSION, SESSION, lambda: os.listdir(b.run)) == 'EACCES',
            'session reelle : <run> traversable par la session, pas lisible')
    verifie(en_tant_que(SESSION, SESSION, lambda: open(p, 'rb', buffering=0)) == 'EACCES',
            'session reelle : la session ne peut pas lire le tube')
    verifie(en_tant_que(SESSION, SESSION, ecrire(b'pin 2580\n')) == 'ok',
            'session reelle : ouverte apres zmodemd, la session ecrit le code sous son uid')
    b.tourne(0.8, lambda: b.status_lu().get('registered') == 'home')
    st = b.status_lu()
    verifie(any('code PIN recu : envoye au modem' in l for l in b.lignes) and len(b.modem.pins) == 1
            and st.get('sim') == 'ready' and st.get('registered') == 'home',
            'session reelle : code recu, envoye, carte prete, inscription (home)')
    # zmodemd redémarre (le tube est refait) : la session écrit toujours
    b.d.arrete()
    b.d.pin = None
    b.d.demarre_modem()
    s = os.stat(p)
    verifie((s.st_mode & 0o777) == 0o620 and s.st_gid == SESSION
            and en_tant_que(SESSION, SESSION, ecrire(b'pin 2580\n')) == 'ok',
            'session reelle : apres un redemarrage de zmodemd, tube refait avec les memes droits')
    # le tube de commande, en vrai : mêmes droits que le canal du code PIN
    c = os.stat(b.ctl)
    verifie((c.st_mode & 0o777) == 0o620 and c.st_gid == SESSION and c.st_uid == 0,
            'session reelle : tube de commande root:session 0620')
    verifie(en_tant_que(SESSION, SESSION, lambda: os.close(os.open(b.ctl, os.O_WRONLY | os.O_NONBLOCK))) == 'ok'
            and en_tant_que(SESSION, SESSION, lambda: open(b.ctl, 'rb', buffering=0)) == 'EACCES'
            and en_tant_que(AUTRE, AUTRE, lambda: os.open(b.ctl, os.O_WRONLY | os.O_NONBLOCK)) == 'EACCES',
            'session reelle : la session ecrit le tube de commande, ne le lit pas ; un autre : EACCES')
    b.d.arrete()


def cas_commandes():
    """2026-12-13 : le tube de commande générique (CanalCommandes)."""
    b = Banc()
    vus = []
    b.d.commandes['essai'] = vus.append
    b.lance(0.3, lambda: b.status_lu().get('registered') == 'home')
    s = os.stat(b.ctl)
    import stat as st_
    verifie(st_.S_ISFIFO(s.st_mode) and (s.st_mode & 0o777) == 0o620 and s.st_gid == b.gid_session,
            'commandes : tube cree par zmodemd, 0620, groupe de la session')
    NL = chr(10)
    b.commande('essai un deux' + NL)
    b.tourne(0.05, lambda: vus)
    verifie(vus == [['un', 'deux']], 'commandes : « mot arguments » rendu au service abonne')
    b.commande('essai a')
    b.tourne(0.03)
    b.commande(NL + 'essai b' + NL)
    b.tourne(0.05, lambda: len(vus) >= 3)
    verifie(vus[1:] == [['a'], ['b']], 'commandes : ligne en deux ecritures reassemblee, plusieurs lignes par lecture')
    n = len(vus)
    b.commande('essai ' + 'x' * 5000 + NL)
    b.commande(b'ESSAI 1' + bytes([10]) + b'essai ' + bytes([1, 10, 0xff]) + b'x' + bytes([10]))
    b.tourne(0.05)
    verifie(len(vus) == n and any('trop longue' in l for l in b.lignes)
            and sum('mal formee' in l for l in b.lignes) == 3,
            'commandes : trop longue, majuscules, caractere de controle, non ASCII : ecartees')
    b.commande('essai ' + 'y' * 10000 + NL + 'essai c' + NL)
    b.tourne(0.1, lambda: len(vus) > n)
    verifie(vus[n:] == [['c']], 'commandes : ligne geante ecartee entiere, la suivante lue')
    b.commande('appel 0612345678' + NL)
    b.tourne(0.05)
    verifie(any(l == 'commande inconnue : appel' for l in b.lignes)
            and not any('0612345678' in l for l in b.lignes),
            'commandes : mot inconnu dit, arguments jamais au journal')
    verifie(b.d.mesures.c['commandes'] >= 5 and b.d.mesures.c['reveils_commandes'] >= 1,
            'commandes : comptees dans les mesures')
    b.d.arrete()
    verifie(not os.path.exists(b.ctl), 'commandes : tube retire a l arret')


def lignes_sms(b):
    try:
        with open(b.sms_log, encoding='utf-8') as f:
            return [l.split(chr(9)) for l in f.read().splitlines()]
    except OSError:
        return []


def service_sms(b):
    return [s for s in b.d.services if isinstance(s, zd.Sms)][0]


def g7(texte):
    """Septets GSM-7 du banc (codés à la main, indépendamment de zmodem_sms) :
    lettres, chiffres, espace et ponctuation ASCII aux mêmes places ; quelques
    lettres de 23.038 ; « € » par la table d'extension."""
    autres = {'é': [0x05], 'è': [0x04], 'à': [0x7f], '@': [0x00], chr(10): [0x0a], '€': [0x1b, 0x65]}
    out = []
    for c in texte:
        out += autres[c] if c in autres else [ord(c)]
    return out


def pdu_deliver(numero, texte=None, ucs=None, udh=b'', pid=0):
    """Un SMS-DELIVER inventé (23.040 9.2.2.1), centre en tête, comme 04:02
    le porte."""
    centre = bytes([7, 0x91, 0x33, 0, 0, 0, 0, 0xf0])
    intl = numero.startswith('+')
    ch = numero[1:] if intl else numero
    c2 = ch + ('F' if len(ch) % 2 else '')
    adr = bytes([len(ch), 0x91 if intl else 0x81]) + bytes(int(c2[k + 1] + c2[k], 16) for k in range(0, len(c2), 2))
    premier = 0x04 | (0x40 if udh else 0)
    if ucs is not None:
        ud = udh + ucs.encode('utf-16-be')
        udl, dcs = len(ud), 0x08
    else:
        v, pos = int.from_bytes(udh, 'little'), len(udh) * 8
        pos = (pos + 6) // 7 * 7
        for s in g7(texte):
            v |= s << pos
            pos += 7
        ud = v.to_bytes((pos + 7) // 8, 'little')
        udl, dcs = pos // 7, 0x00
    return centre + bytes([premier]) + adr + bytes([pid, dcs]) + bytes(7) + bytes([udl]) + ud


def recoit(b, pdu, ident, longueur=None):
    n = len(pdu) if longueur is None else longueur
    b.modem.envoie(0x04, 0x02, 3, struct.pack('<BBHBB', 2, 1, 0xffff, ident, n) + pdu)


def accuses(b):
    return [struct.unpack('<BHBB', r[3]) for r in b.envoyes(0x0406)]


def cas_sms_reception():
    """2026-12-13, lot 053-sms : 04:02 décodé, écrit dans SMS_LOG et relu,
    PUIS l'accusé 04:06 ; mémoire pleine si l'écriture échoue. Numéros et
    textes inventés (règle 3)."""
    num, num2, num3 = '0611223344', '+33655667788', '+33644556677'
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    s = service_sms(b)
    ordre = []
    ecrit0, envoie0 = s.j.ecrit, s.envoie
    s.j.ecrit = lambda l: (ecrit0(l), ordre.append('ecrit'))[0]
    s.envoie = lambda *a, **k: (ordre.append('%02x%02x' % (a[0], a[1])), envoie0(*a, **k))[1]

    # court, GSM-7 avec accents et extension
    court = 'Rdv à 8h, café 3€ ' + chr(10) + 'ok'
    recoit(b, pdu_deliver(num, court), 11)
    b.tourne(0.3, lambda: accuses(b))
    l = lignes_sms(b)
    verifie(len(l) == 1 and l[0][0] == 'in' and l[0][1].isdigit() and l[0][2] == num
            and l[0][3] == 'Rdv à 8h, café 3€ ' + chr(92) + 'nok',
            'sms recu : court GSM-7 (accents, €, fin de ligne echappee) -> « in » dans SMS_LOG')
    verifie(accuses(b) == [(2, 0x0000, 11, 0)], 'sms recu : accuse 04:06 (type 2, 0x0000, id du 04:02)')
    verifie([x for x in ordre if x in ('ecrit', '0406')][:2] == ['ecrit', '0406'], 'sms recu : accuse seulement apres l ecriture verifiee')
    verifie(any(x.startswith(b'notify Messages|' + num.encode() + b'|Rdv') for x in b.dits),
            'sms recu : bandeau « notify Messages|numero|texte » a la session')
    st = os.stat(b.sms_log)
    verifie((st.st_mode & 0o777) == 0o640 and st.st_gid == b.gid_session, 'sms recu : SMS_LOG 0640, groupe de la session')

    # même PDU relivré (accusé perdu) : pas de seconde ligne, accusé de nouveau
    recoit(b, pdu_deliver(num, court), 12)
    b.tourne(0.3, lambda: len(accuses(b)) >= 2)
    verifie(len(lignes_sms(b)) == 1 and accuses(b)[-1] == (2, 0, 12, 0), 'sms recu : doublon accuse, pas ecrit deux fois')

    # UCS-2, paire de substitution comprise
    u = 'Привет 😀 ok'
    recoit(b, pdu_deliver(num2, ucs=u), 13)
    b.tourne(0.3, lambda: len(accuses(b)) >= 3)
    l = lignes_sms(b)
    verifie(len(l) == 2 and l[1][2] == num2 and l[1][3] == u and accuses(b)[-1] == (2, 0, 13, 0),
            'sms recu : UCS-2 (cyrillique, emoji en paire de substitution)')

    # long : deux parties (UDH 8 bits), dans le désordre
    p1, p2 = 'a' * 153, 'Fin du long message.'
    udh = lambda k: bytes([5, 0, 3, 0x42, 2, k])
    recoit(b, pdu_deliver(num3, p2, udh=udh(2)), 14)
    b.tourne(0.3, lambda: len(accuses(b)) >= 4)
    parties = os.path.join(os.path.dirname(b.sms_log), 'parties')
    verifie(len(lignes_sms(b)) == 2 and accuses(b)[-1] == (2, 0, 14, 0)
            and (os.stat(parties).st_mode & 0o777) == 0o700,
            'sms recu : partie 2 sur 2 gardee sur le disque (0700) et accusee, pas encore de ligne')
    recoit(b, pdu_deliver(num3, p1, udh=udh(1)), 15)
    b.tourne(0.3, lambda: len(accuses(b)) >= 5)
    l = lignes_sms(b)
    verifie(len(l) == 3 and l[2][2] == num3 and l[2][3] == p1 + p2 and not os.listdir(parties),
            'sms recu : deux parties recollees dans l ordre, une ligne, parties effacees')

    # disque plein : rien écrit, accusé « mémoire pleine », le réseau relivre
    ecrit_brut0 = s.j.ecrit_brut

    def plein(fd, octets):
        raise OSError(errno.ENOSPC, 'No space left on device')
    s.j.ecrit_brut = plein
    plein_pdu = pdu_deliver(num, 'Qwv pendant la panne')
    recoit(b, plein_pdu, 16)
    b.tourne(0.3, lambda: len(accuses(b)) >= 6)
    with open(b.sms_log, 'rb') as f:
        brut = f.read()
    verifie(len(lignes_sms(b)) == 3 and accuses(b)[-1] == (2, 0x8080, 16, 0) and brut.endswith(b'\n'),
            'sms recu : disque plein -> accuse 0x8080 (memoire pleine), aucune ligne a moitie')
    s.j.ecrit_brut = ecrit_brut0
    recoit(b, plein_pdu, 17)
    b.tourne(0.3, lambda: len(accuses(b)) >= 7)
    verifie(len(lignes_sms(b)) == 4 and accuses(b)[-1] == (2, 0, 17, 0),
            'sms recu : relivre apres le disque plein -> ecrit et accuse')

    # tronqué : gardé tel quel pour l'examen, une ligne le dit, accusé
    t = pdu_deliver(num, 'Kzt texte tronque par le banc')[:-6]
    recoit(b, t, 18)
    b.tourne(0.3, lambda: len(accuses(b)) >= 8)
    ill = os.path.join(os.path.dirname(b.sms_log), 'illisibles')
    l = lignes_sms(b)
    verifie(len(l) == 5 and l[4][2] == '?' and accuses(b)[-1] == (2, 0, 18, 0)
            and len(os.listdir(ill)) == 1 and (os.stat(ill).st_mode & 0o777) == 0o700,
            'sms recu : PDU tronque garde (illisibles, 0700), signale dans SMS_LOG, accuse')
    recoit(b, t, 19, longueur=len(t) + 30)
    b.tourne(0.3, lambda: len(accuses(b)) >= 9)
    verifie(len(os.listdir(ill)) == 2 and accuses(b)[-1] == (2, 0, 19, 0),
            'sms recu : longueur annoncee plus grande que le message -> garde, accuse')

    # silencieux (TP-PID 0x40) : accusé, rien gardé
    recoit(b, pdu_deliver(num, 'Zxq', pid=0x40), 20)
    b.tourne(0.3, lambda: len(accuses(b)) >= 10)
    verifie(len(lignes_sms(b)) == 6 and accuses(b)[-1] == (2, 0, 20, 0), 'sms recu : silencieux (PID 0x40) accuse, rien ecrit')

    # verrou : le groupe 04 reste fermé hors du service
    verifie(b.d.envoie(0x04, 0x06, ipc.EXEC, struct.pack('<BHBB', 2, 0, 7, 0)) is None
            and any('hors du service des SMS' in x for x in b.lignes),
            'sms : 04:06 demande hors du service Sms, refuse et dit')
    j = chr(10).join(b.lignes)
    verifie(not any(x in j for x in (num, num2[1:], num3[1:], 'Rdv', 'caf', 'Привет', 'Fin du long', 'Qwv', 'Kzt', 'Zxq'))
            and not any(x in j for x in ('aaaa',)),
            'sms recu : ni numero ni texte au journal')
    verifie(b.d.mesures.c['demarrages_modem'] == 1, 'sms recu : aucun redemarrage du modem')
    b.sans_identite('sms recu')


def cas_sms_envoi():
    """« smse NUMÉRO TEXTE » de Messages (ztmessages.c l.851-857) : PDU
    SMS-SUBMIT, 04:01 EXEC, verdict du réseau, « out … ok|failed » dans
    SMS_LOG. Numéros et textes inventés."""
    NL, BS = chr(10), chr(92)
    num, num2 = '0611223344', '+33655667788'
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.tourne(0.2, lambda: b.envoyes(0x040a))
    verifie(len(b.envoyes(0x040a)) == 1, 'sms envoi : centre de messagerie demande a la carte (04:0a GET), une fois')
    b.tourne(0.1)

    texte = 'Bonjour' + BS + 'nà demain ' + BS + BS + ' fin'
    b.commande('smse %s %s' % (num, texte) + NL)
    b.tourne(0.5, lambda: lignes_sms(b))
    l = lignes_sms(b)
    verifie(len(l) == 1 and l[0][0] == 'out' and abs(int(l[0][1]) - time.time()) < 5
            and l[0][2:] == [num, 'ok'], 'sms envoi : verdict du reseau 0x0000 -> « out … ok »')
    e = b.modem.sms_envoyes[0] if b.modem.sms_envoyes else b''
    centre = bytes([7, 0x91, 0x33, 0, 0, 0, 0, 0xf0])
    tp = e[4 + len(centre):]
    verifie(e[:3] == bytes([2, 2, 0]) and e[3] == len(e) - 4 and e[4:4 + len(centre)] == centre,
            'sms envoi : 04:01 [type 2, une partie 2, 0, longueur] + centre lu a la carte')
    verifie(tp[:4] == bytes([0x01, 0x00, 10, 0x81]) and tp[4:9] == bytes([0x60, 0x11, 0x22, 0x33, 0x44])
            and tp[9:11] == bytes([0, 0]) and tp[11] == len('Bonjour' + NL + 'à demain ' + BS + ' fin') + 1,
            'sms envoi : SMS-SUBMIT, numero BCD, GSM-7 (à et \\ par l extension, \\n desechappe)')

    # long : trois parties GSM-7, chacune « plusieurs » avec l'en-tête concaténé
    b.commande('smse %s %s' % (num2, 'é' * 400) + NL)
    b.tourne(0.8, lambda: len(lignes_sms(b)) >= 2)
    parts = b.modem.sms_envoyes[1:]
    verifie(len(parts) == 3 and all(p[1] == 1 for p in parts)
            and [p[4 + len(centre) + 18] for p in parts] == [1, 2, 3]
            and lignes_sms(b)[1][2:] == [num2, 'ok'],
            'sms envoi : 400 caracteres -> 3 parties (msg_type 1, UDH 1/3 2/3 3/3), un seul « ok »')

    # refus du réseau, du modem, pas de verdict
    b.modem.sc['verdicts_0401'] = [0x801d] * 10
    b.commande('sms %s salut' % num + NL)
    b.tourne(0.5, lambda: len(lignes_sms(b)) >= 3)
    verifie(lignes_sms(b)[2][2:] == [num, 'failed'], 'sms envoi : refuse par le reseau (0x801d) -> « failed »')
    b.modem.sc['code_0401'] = 0x8003
    b.commande('sms %s salut' % num + NL)
    b.tourne(0.5, lambda: len(lignes_sms(b)) >= 4)
    verifie(lignes_sms(b)[3][2:] == [num, 'failed'], 'sms envoi : refuse par le modem (GEN 0x8003) -> « failed »')
    b.modem.sc['code_0401'] = 0x8000
    b.modem.sc['verdicts_0401'] = [None]
    service_sms(b).ATTENTE_VERDICT = 0.2
    b.commande('sms %s salut' % num + NL)
    b.tourne(0.8, lambda: len(lignes_sms(b)) >= 5)
    verifie(lignes_sms(b)[4][2:] == [num, 'failed'], 'sms envoi : pas de verdict -> « failed »')

    # lignes écartées, numéro illisible
    b.commande('smse %s %s' % (num, 'z' * 6000) + NL)
    b.commande(b'smse ' + num.encode() + b' a' + bytes([1]) + b'b' + bytes([10]))
    b.tourne(0.3, lambda: len(lignes_sms(b)) >= 7)
    verifie(len(lignes_sms(b)) == 7 and all(x[2:] == [num, 'failed'] for x in lignes_sms(b)[5:]),
            'sms envoi : ligne trop longue, ligne mal formee : « failed », jamais perdu')
    n = len(b.modem.sms_envoyes)
    b.commande('smse abc txt' + NL)
    b.tourne(0.1)
    verifie(len(lignes_sms(b)) == 7 and len(b.modem.sms_envoyes) == n and any('numero illisible' in x for x in b.lignes),
            'sms envoi : numero illisible : rien envoye ni ecrit, dit au journal')
    j = NL.join(b.lignes)
    verifie(num not in j and num2[1:] not in j and 'Bonjour' not in j and 'demain' not in j
            and 'salut' not in j and 'zzz' not in j and 'ééé' not in j,
            'sms envoi : ni numero ni texte au journal')
    with open(b.sms_log, encoding='utf-8') as f:
        verifie('Bonjour' not in f.read(), 'sms envoi : texte envoye jamais garde dans SMS_LOG')
    b.commande('essai é' + NL)
    b.tourne(0.05)
    verifie(any(x == 'commande inconnue : essai' for x in b.lignes), 'commandes : arguments UTF-8 acceptes')
    b.sans_identite('sms envoi')


def cas_sms_hors_ligne():
    """Envoi demandé sans inscription : « failed » tout de suite."""
    b = Banc(inscription=0)
    b.lance(0.4, lambda: b.status_lu().get('sim') == 'ready')
    b.tourne(0.2)
    b.commande('sms 0611223344 essai' + chr(10))
    b.tourne(0.3, lambda: lignes_sms(b))
    verifie([x[2:] for x in lignes_sms(b)] == [['0611223344', 'failed']] and not b.modem.sms_envoyes,
            'sms envoi : pas inscrit -> « failed », rien au modem')


def cas_sms_sans_centre():
    """0.5.3.1 (essai de x13alx du 2026-12-13 : 04:01 avec un centre vide refusé
    0x8001) : jamais d'envoi sans centre ; l'envoi attend la réponse à
    04:0a ; une demande refusée ou sans réponse est refaite."""
    NL = chr(10)
    num = '0611223344'
    garde = (zd.Sms.REDEMANDE_CENTRE, zd.Sms.REPONSE_CENTRE, zd.Sms.ATTENTE_CENTRE)
    zd.Sms.REDEMANDE_CENTRE, zd.Sms.REPONSE_CENTRE = 0.3, 0.2
    try:
        # deux refus (carte pas prête), puis le centre : l'envoi attend
        b = Banc(centre_refus=2)
        b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
        b.commande('smse %s essai' % num + NL)
        b.tourne(0.1)
        verifie(not b.modem.sms_envoyes and any('en attente du centre' in x for x in b.lignes),
                'sms sans centre : rien envoye tant que le centre n est pas lu')
        b.tourne(1.5, lambda: lignes_sms(b))
        e = b.modem.sms_envoyes[0] if b.modem.sms_envoyes else b''
        centre = bytes([7, 0x91, 0x33, 0, 0, 0, 0, 0xf0])
        verifie(len(b.envoyes(0x040a)) == 3 and len(b.modem.sms_envoyes) == 1
                and e[4:4 + len(centre)] == centre and [x[2:] for x in lignes_sms(b)] == [[num, 'ok']],
                'sms sans centre : 2 refus 0x8003, 3e demande lue, puis envoi avec le centre -> « ok »')
        verifie(sum('centre de messagerie refuse 0x8003' in x for x in b.lignes) == 2,
                'sms sans centre : chaque refus dit au journal')
        # modem muet : abandon au bout du délai, « failed », rien envoyé
        zd.Sms.ATTENTE_CENTRE = 0.6
        b = Banc(centre_muet=True)
        b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
        b.commande('smse %s essai' % num + NL)
        b.tourne(1.5, lambda: lignes_sms(b))
        verifie([x[2:] for x in lignes_sms(b)] == [[num, 'failed']] and not b.modem.sms_envoyes
                and any('centre de messagerie inconnu' in x for x in b.lignes)
                and len(b.envoyes(0x040a)) >= 2,
                'sms sans centre : modem muet -> demande refaite, abandon -> « failed », rien envoye')
        verifie(num not in chr(10).join(b.lignes), 'sms sans centre : numero jamais au journal')
        try:
            zsms.envoi(None, b'x', False)
            vide = False
        except ValueError:
            vide = True
        verifie(vide, 'sms sans centre : zmodem_sms.envoi refuse un centre vide')
    finally:
        zd.Sms.REDEMANDE_CENTRE, zd.Sms.REPONSE_CENTRE, zd.Sms.ATTENTE_CENTRE = garde

def cas_imei():
    """2026-12-13, accord de x13alx : l'IMEI lu au modem (0a:03), dans l'état
    publié seulement (0640, groupe de la session), jamais au journal.
    Valeurs inventées (règle 3)."""
    NL = chr(10)
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('imei') == IMEI)
    st = b.status_lu()
    s = os.stat(b.status)
    verifie(st.get('imei') == IMEI and st.get('imei_sv') == '05',
            'imei : imei= (15 chiffres) et imei_sv= publies')
    verifie((s.st_mode & 0o777) == 0o640 and s.st_gid == b.gid_session,
            'imei : etat en 0640, groupe de la session (rien pour les autres)')
    tout = '\n'.join(b.lignes)
    mes = os.path.join(b.run, 'mesures')
    b.d.mesures.ecrit(force=True)
    with open(mes) as f:
        tout += f.read()
    verifie(IMEI not in tout and IMEI[:14] not in tout and any(l == 'imei lu' for l in b.lignes)
            and 'MISC 0a:03 RESP <' in tout,
            'imei : jamais au journal ni dans les mesures (« imei lu », 0a:03 decrit par sa longueur)')
    autres = [os.path.join(d, f) for d, _, fs in os.walk(b.racine) for f in fs
              if os.path.join(d, f) not in (b.status, b.ctl, os.path.join(b.run, 'pin'))
              and not os.path.join(d, f).startswith(os.path.join(b.etat, 'nv'))]
    contenu = b''
    for x in autres:
        with open(x, 'rb') as f:
            contenu += f.read()
    verifie(IMEI.encode() not in contenu, 'imei : dans aucun autre fichier (hors copie de NV du banc)')
    n = len(b.envoyes(0x0a03))
    b.commande('imei' + NL)
    b.tourne(0.1, lambda: len(b.envoyes(0x0a03)) > n)
    verifie(len(b.envoyes(0x0a03)) == n + 1, 'imei : « imei » sur le tube -> redemande au modem')
    # modem perdu puis redémarré : gardé en mémoire, redemandé
    b.modem.coupe()
    b.tourne(0.05, lambda: b.status_lu().get('modem') == 'redemarrage')
    verifie(b.status_lu().get('imei') == IMEI, 'imei : garde pendant le redemarrage du modem')
    # sans groupe de session sûr : 0644, pas d'IMEI
    b2 = Banc()
    b2.d.etat.gid = None
    b2.lance(0.4, lambda: b2.status_lu().get('registered') == 'home')
    b2.tourne(0.05)
    s2 = os.stat(b2.status)
    verifie('imei' not in b2.status_lu() and (s2.st_mode & 0o777) == 0o644
            and any('pas publie' in l for l in b2.lignes),
            'imei : sans groupe de session sur, etat 0644 sans IMEI (dit au journal)')
    # réponse illisible (clé de Luhn fausse) : rien publié
    b3 = Banc(imei_modem='35678910432198805')
    b3.lance(0.4, lambda: b3.status_lu().get('registered') == 'home')
    b3.tourne(0.05)
    verifie(b3.status_lu().get('imei') == '' and any('illisible' in l for l in b3.lignes),
            'imei : cle de Luhn fausse -> imei= vide, dit au journal (sans la valeur)')
    verifie(ipc.lit_imei(bytes([1, 15]) + IMEI.encode()) == (IMEI, '')
            and ipc.lit_imei(bytes([2, 15]) + IMEI.encode()) is None
            and ipc.lit_imei(bytes([1, 40]) + IMEI.encode()) is None,
            'imei : 15 chiffres sans SV ; autre type ou longueur > 32 ecartes')
    for x in (b, b2, b3):
        x.sans_identite('imei')


def donnees_montees(b):
    return b.status_lu().get('data') == '1'


def cas_donnees():
    """2026-12-13, lot D1 : « data on » par le tube, 0d:01 puis 0d:04 (cid 1,
    APN free), 0d:09 et 0d:10, rmnet0, route 700, DNS, « data off »."""
    NL = chr(10)
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.tourne(zd.Reglages.attente_apn * 1.5)
    st = b.status_lu()
    verifie(not b.envoyes(0x0d01) and not b.envoyes(0x0d04) and st.get('data') == '0'
            and st.get('data_on') == '0' and not b.ip.cmds,
            'donnees : rien au demarrage sans demande (ni 0d:01 ni 0d:04, ni ip)')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    st = b.status_lu()
    verifie(st.get('data') == '1' and st.get('data_on') == '1', 'donnees : data=1 et data_on=1 publies')
    defs, acts = b.envoyes(0x0d01), b.envoyes(0x0d04)
    verifie(len(defs) == 1 and len(defs[0][3]) == 127 and defs[0][3][:3] == bytes([1, 1, 2])
            and defs[0][3][3:104].rstrip(bytes(1)) == b'free' and defs[0][3][104:] == bytes(23),
            'donnees : 0d:01 SET de 127 octets, enable 1, cid 1, IPv4 seul (2), APN free sur 101 octets, v6 et v4 a zero (libsec-ril)')
    verifie(len(acts) == 1 and len(acts[0][3]) == 105 and acts[0][3][:2] == bytes([1, 1])
            and acts[0][3][2:] == bytes(103),
            'donnees : 0d:04 SET de 105 octets, activer puis cid 1, sans PAP (libsec-ril)')
    verifie([p[0] for p in b.modem.pdp] == ['def', 'act'], 'donnees : 0d:04 apres la reponse a 0d:01')
    v6 = b.ip.faites('sysctl', '-qw', 'net.ipv6.conf.rmnet0.disable_ipv6=1')
    verifie(v6 and b.ip.cmds.index(v6[0]) < b.ip.cmds.index(b.ip.faites('ip', 'link', 'set', 'rmnet0', 'up')[0]),
            'donnees : IPv6 coupe sur rmnet0 avant de lever le lien (contexte IPv4 seul)')
    verifie(b.ip.faites('ip', 'link', 'set', 'rmnet0', 'up')
            and b.ip.faites('ip', 'link', 'set', 'rmnet0', 'mtu', '1430')
            and b.ip.faites('ip', 'addr', 'replace', '10.64.7.9/32', 'dev', 'rmnet0')
            and b.ip.faites('ip', 'route', 'replace', 'default', 'dev', 'rmnet0', 'metric', '700'),
            'donnees : rmnet0 leve, MTU 1430, adresse /32, route par defaut de metrique 700')
    verifie(b.ip.faites('resolvectl', 'dns', 'rmnet0', '212.27.40.240', '212.27.40.241')
            and b.ip.faites('resolvectl', 'default-route', 'rmnet0', 'yes'),
            'donnees : DNS de l operateur donnes a systemd-resolved sur rmnet0 (pas de Wi-Fi)')
    verifie(b.ip.faites('resolvectl', 'llmnr', 'rmnet0', 'no') and b.ip.faites('resolvectl', 'mdns', 'rmnet0', 'no'),
            'donnees : ni LLMNR ni mDNS sur rmnet0 (0.5.3.1)')
    verifie(b.d.mesures.c['donnees_montees'] == 1, 'donnees : comptees dans les mesures')
    # le Wi-Fi arrive : sa route (600) passe devant, les DNS de l'opérateur sont retirés
    n = len(b.ip.faites('resolvectl', 'revert', 'rmnet0'))
    b.ip.wifi = True
    b.ip.ecrit_routes()
    b.tourne(0.3, lambda: len(b.ip.faites('resolvectl', 'revert', 'rmnet0')) > n)
    verifie(len(b.ip.faites('resolvectl', 'revert', 'rmnet0')) == n + 1
            and any('retires' in l for l in b.lignes) and donnees_montees(b),
            'donnees : Wi-Fi devant (600 < 700) -> DNS de rmnet0 retires, donnees gardees')
    cmds = b.ip.faites('resolvectl')
    i = max(k for k, c in enumerate(cmds) if c[1:3] == ('revert', 'rmnet0'))
    verifie(('resolvectl', 'llmnr', 'rmnet0', 'no') in cmds[i:] and ('resolvectl', 'mdns', 'rmnet0', 'no') in cmds[i:],
            'donnees : LLMNR et mDNS recoupes sur rmnet0 apres le revert (0.5.3.1)')
    b.ip.wifi = False
    b.ip.ecrit_routes()
    b.tourne(0.3, lambda: len(b.ip.faites('resolvectl', 'dns')) == 2)
    verifie(len(b.ip.faites('resolvectl', 'dns')) == 2, 'donnees : Wi-Fi parti -> DNS de l operateur reposes')
    # « désactivé » : coupure propre
    b.ip.cmds = []
    b.commande('data off' + NL)
    b.tourne(0.4, lambda: any('contexte arrete' in l for l in b.lignes))
    st = b.status_lu()
    arret = [p for p in b.modem.pdp if p[0] == 'arret']
    verifie(len(arret) == 1 and arret[0][1][:2] == bytes([0, 1]) and arret[0][1][2:] == bytes(103)
            and len(arret[0][1]) == 105,
            'data off : 0d:04 SET etat 0 puis cid 1 (et non plus « cid 0 »)')
    verifie(b.ip.faites('resolvectl', 'revert', 'rmnet0')
            and b.ip.faites('ip', 'route', 'del', 'default', 'dev', 'rmnet0', 'metric', '700')
            and b.ip.faites('ip', 'addr', 'flush', 'dev', 'rmnet0')
            and b.ip.faites('ip', 'link', 'set', 'rmnet0', 'down'),
            'data off : DNS, route, adresse retires, rmnet0 baisse')
    verifie(st.get('data') == '0' and st.get('data_on') == '0'
            and any('contexte arrete' in l for l in b.lignes),
            'data off : data=0, data_on=0, arret du modem attendu (0d:10 cid 0 etat 3)')
    n = len(b.envoyes(0x0d01))
    b.tourne(0.3)
    verifie(len(b.envoyes(0x0d01)) == n, 'data off : plus aucun essai')
    journal = '\n'.join(b.lignes)
    verifie('0d:09' in journal and 'GPRS 0d:09 NOTI <' in journal,
            'donnees : 0d:09 (l adresse) jamais decrit au journal')
    b.sans_identite('donnees')


def ecc(numero, categorie, alpha=b'SECOURS'):
    b = bytearray(b'\xff' * 3)
    ch = [int(c) for c in numero] + [15] * (6 - len(numero))
    for k in range(3):
        b[k] = ch[2 * k] | (ch[2 * k + 1] << 4)
    return bytes(b) + alpha.ljust(8, b'\xff') + bytes([categorie])


def cas_apn_parametres():
    """0.6, demande du shell 5 : « apn NOM [type] », « apn auto », « apn »
    seul (fichier de Paramètres) ; apn= publié ; données relancées avec lui."""
    NL = chr(10)
    garde = (zd.Reglages.attente_arret_donnees, zd.FICHIER_PARAMETRES_APN)
    zd.Reglages.attente_arret_donnees = 0.1
    try:
        b = Banc()
        b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
        verifie(b.status_lu().get('apn') == '', 'apn : rien de choisi, apn= vide')
        b.commande('data on' + NL)
        b.tourne(0.5, lambda: donnees_montees(b))
        b.commande('apn orange.fr' + NL)
        b.tourne(1.0, lambda: len(b.envoyes(0x0d01)) >= 2 and donnees_montees(b))
        p = os.path.join(b.d.etat_dir, 'apn')
        with open(p) as f:
            contenu = f.read()
        e = b.envoyes(0x0d01)
        verifie(contenu == 'orange.fr\n' and os.stat(p).st_mode & 0o777 == 0o600
                and b.status_lu().get('apn') == 'orange.fr' and len(e) == 2 and b'orange.fr' in e[1][3]
                and b'free' in e[0][3] and donnees_montees(b),
                'apn NOM : garde (0600), apn= publie, donnees relancees avec lui')
        b.commande('apn auto' + NL)
        b.tourne(1.0, lambda: len(b.envoyes(0x0d01)) >= 3 and donnees_montees(b))
        verifie(not os.path.exists(p) and b.status_lu().get('apn') == ''
                and b'free' in b.envoyes(0x0d01)[-1][3],
                'apn auto : choix oublie, retour a l apn de la table (free)')
        n = len(b.envoyes(0x0d01))
        for mauvais in ('apn un deux trois', 'apn nom ipv7', 'apn nomé'):
            b.commande(mauvais + NL)
        b.tourne(0.1)
        verifie(len(b.envoyes(0x0d01)) == n and not os.path.exists(p)
                and sum('nom ou type invalide' in l for l in b.lignes) == 3,
                'apn : trois mots, type inconnu, caractere hors ASCII : refuses, rien change')
        t = tempfile.mkdtemp(prefix='apn-param-')
        zd.FICHIER_PARAMETRES_APN = os.path.join(t, 'apn')
        b.commande('apn' + NL)
        b.tourne(0.05)
        verifie(any('rien de lisible' in l for l in b.lignes) and not os.path.exists(p),
                'apn seul sans fichier de Parametres : dit, rien change')
        with open(zd.FICHIER_PARAMETRES_APN, 'w') as f:
            f.write('# the mobile data access point\napn = sfr\nuser = moi\npassword = Secret-123\nauth = pap\n')
        b.commande('apn' + NL)
        b.tourne(1.0, lambda: b'sfr' in b.envoyes(0x0d01)[-1][3] and donnees_montees(b))
        verifie(b.status_lu().get('apn') == 'sfr' and b'sfr' in b.envoyes(0x0d01)[-1][3]
                and any('authentification pap pas servie' in l for l in b.lignes)
                and not any('Secret-123' in l or 'moi' in l.split() for l in b.lignes),
                'apn seul : le fichier de Parametres lu (nom sfr), auth dite pas servie, mot de passe jamais dit')
        b.commande('net lte' + NL)
        b.commande('plmn scan' + NL)
        b.tourne(0.05)
        verifie(donnees_montees(b) and b.d.fd_ipc is not None,
                'net et plmn (pas en 0.6) : sans effet, le demon continue')
    finally:
        zd.Reglages.attente_arret_donnees, zd.FICHIER_PARAMETRES_APN = garde


def cas_revue_s21():
    """Seconde revue de l'appel d'urgence par le shell 21 (06-s21-pret.md,
    « Revue de l'appel d'urgence », D1 à D3), sur le vrai démon."""
    NL = chr(10)
    # D1 : pendant le vrai demarre_modem, l'urgence en attente reste montrée
    b = banc_d_appel()
    b.modem.coupe()
    b.tourne(0.1, lambda: b.d.fd_ipc is None)
    b.d.arme('reprise', 5.0, b.d.demarre_modem)
    vus = []
    garde_publie = b.d.etat.publie

    def publie_note():
        r = garde_publie()
        vus.append((b.d.etat.modem, b.d.etat.appel))
        return r
    b.d.etat.publie = publie_note
    b.commande('call 112' + NL)
    b.tourne(3.0, lambda: b.envoyes(0x0201))
    b.d.etat.publie = garde_publie
    pendant = [a for m, a in vus if m != 'en ligne']
    verifie(pendant and all(a == 'dialing' for a in pendant) and b.envoyes(0x0201)
            and b.envoyes(0x0201)[-1][3][1] == 7,
            'D1 : pendant le redemarrage du modem, l etat publie montre l urgence (jamais idle), puis elle part')
    # D2 : l'appel ordinaire refusé juste après le 02:03 de la commande d'urgence : refait une fois
    garde = (zd.zurg.DELAI_CHEMIN_MODEM, zd.Reglages.urgence_refait_delai)
    zd.zurg.DELAI_CHEMIN_MODEM, zd.Reglages.urgence_refait_delai = 0.2, 0.1
    try:
        b = banc_d_appel()
        b.modem.sc['appels'] = [(3, '112')]
        appelle(b, 'call 112' + NL)
        b.modem.sc['code_0201'] = 0x8010         # le modem libère encore la commande d'urgence
        b.tourne(0.6, lambda: len(b.envoyes(0x0201)) >= 2 and any('refait dans' in l for l in b.lignes))
        b.modem.sc.pop('code_0201')
        b.tourne(0.5, lambda: len(b.envoyes(0x0201)) >= 3)
        e = b.envoyes(0x0201)
        verifie(len(e) == 3 and e[0][3][1] == 7 and e[1][3][1] == 1 and e[2][3][1] == 1
                and b.status_lu().get('call') == 'dialing' and b.status_lu().get('call_path') == 'modem',
                'D2 : appel ordinaire refuse juste apres le 02:03 : refait une fois, l appel continue')
        b = banc_d_appel()
        b.modem.sc['appels'] = [(3, '112')]
        appelle(b, 'call 112' + NL)
        b.modem.sc['code_0201'] = 0x8010
        b.tourne(1.0, lambda: b.status_lu().get('call') == 'idle')
        verifie(len(b.envoyes(0x0201)) == 3 and b.status_lu().get('call_result') == 'drop',
                'D2 : refuse encore apres le nouvel essai : fin, drop (un seul nouvel essai)')
    finally:
        zd.zurg.DELAI_CHEMIN_MODEM, zd.Reglages.urgence_refait_delai = garde
    b = banc_d_appel(code_0201=0x8010)
    appelle(b, 'call 112' + NL)
    b.tourne(0.4, lambda: b.status_lu().get('call') == 'idle')
    verifie(len(b.envoyes(0x0201)) == 2 and b.status_lu().get('call_result') == 'drop',
            'D2 : sans 02:03 avant (refus immediat), pas de nouvel essai : drop comme avant')
    # D3 : le mode avion
    b = banc_d_appel()
    n = len(b.envoyes(0x0107))
    b.commande('airplane on' + NL)
    b.tourne(0.2, lambda: b.status_lu().get('airplane') == '1')
    e = b.envoyes(0x0107)[n:]
    verifie(b.status_lu().get('airplane') == '1' and [x[3] for x in e] == [b'\x01\x00'],
            'D3 : airplane on -> radio basse (01:07 LPM 0x0001), airplane=1 publie')
    b.commande('call 0612345678' + NL)
    b.tourne(0.1)
    verifie(not b.envoyes(0x0201) and b.status_lu().get('call_result') == 'drop',
            'D3 : en mode avion, un numero ordinaire n est pas compose (drop)')
    b.commande('call 112' + NL)
    b.tourne(0.1)
    s = b.status_lu()
    verifie(s.get('airplane') == '0' and b.envoyes(0x0107)[-1][3] == b'\x02\x02' and s.get('call') == 'dialing'
            and s.get('call_path') == 'modem-urgence' and not b.envoyes(0x0201),
            'D3 : 112 en mode avion : radio rallumee (0x0202), airplane=0, l ecran montre l urgence')
    b.commande('airplane on' + NL)
    b.tourne(0.05)
    verifie(b.status_lu().get('airplane') == '0' and any('refuse pendant un appel d urgence' in l for l in b.lignes),
            'D3 : airplane on refuse pendant un appel d urgence')
    b.modem.inscription(3, etat=2, typ=3)
    b.tourne(0.5, lambda: b.envoyes(0x0201))
    verifie(b.envoyes(0x0201) and b.envoyes(0x0201)[-1][3][1] == 7,
            'D3 : a la premiere inscription, la commande d urgence part')
    # gardé d'un redémarrage du modem à l'autre
    b = banc_d_appel()
    b.commande('airplane on' + NL)
    b.tourne(0.2, lambda: b.status_lu().get('airplane') == '1')
    b.modem.coupe()
    b.tourne(0.1, lambda: b.d.fd_ipc is None)
    n = len(b.envoyes(0x0107))
    b.d.arme('reprise', 0.0, b.d.demarre_modem)
    b.tourne(2.0, lambda: len(b.envoyes(0x0107)) > n)
    e = b.envoyes(0x0107)[n:]
    verifie(e and e[0][3] == b'\x01\x00' and b.status_lu().get('airplane') == '1',
            'D3 : modem redemarre en mode avion : l ouverture garde la radio basse')
    b.commande('airplane off' + NL)
    b.tourne(0.2, lambda: b.status_lu().get('airplane') == '0')
    verifie(b.envoyes(0x0107)[-1][3] == b'\x02\x02' and b.status_lu().get('airplane') == '0',
            'D3 : airplane off -> radio normale (0x0202), airplane=0')
    b.commande('airplane peut-etre' + NL)
    b.tourne(0.05)
    verifie(any('airplane : on ou off attendu' in l for l in b.lignes), 'D3 : un mot inconnu refuse et dit')


def cas_revue_s14():
    """Revue croisée du shell 14 sur zmodemd (06-s14-pret.md, « Revue du
    shell 15 », R1 à R7), gardée ici."""
    NL = chr(10)
    # R1 : 112 juste après un raccroché, le modem liste encore l'appel
    b = banc_d_appel()
    sonne(b)
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.5, lambda: b.status_lu().get('call') == 'active')
    b.commande('hangup' + NL)
    b.tourne(0.1)
    n = len(b.envoyes(0x0201))
    b.commande('call 112' + NL)
    b.tourne(0.3)
    e = b.envoyes(0x0201)
    verifie(len(e) == n + 1 and e[-1][3][1] == 7 and len(b.envoyes(0x0203)) >= 2,
            'R1 : 112 juste apres un raccroche : 02:03 de nouveau, puis la commande d urgence')
    # R7 : un appel entrant sonne, on compose le 112
    b = banc_d_appel()
    sonne(b)
    b.commande('call 112' + NL)
    b.tourne(0.3)
    verifie(b.envoyes(0x0203) and b.envoyes(0x0201) and b.envoyes(0x0201)[-1][3][1] == 7
            and b.status_lu().get('call_path') == 'modem-urgence',
            'R7 : un appel qui sonne est lache, l urgence part')
    b = banc_d_appel()
    sonne(b)
    b.commande('call 0699999999' + NL)
    b.tourne(0.2)
    verifie(not b.envoyes(0x0201) and b.status_lu().get('call') == 'incoming',
            'R7 : un numero ordinaire pendant un appel qui sonne : refuse comme avant')
    # R2 : modem perdu pendant un appel répondu
    b = banc_d_appel()
    sonne(b)
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.5, lambda: b.status_lu().get('call') == 'active')
    b.tourne(1.1)
    b.d.modem_perdu('essai')
    b.tourne(0.1)
    l = lignes_appels(b)
    verifie(len(l) == 1 and l[0][0] == 'in' and int(l[0][3]) >= 1 and l[0][4] == 'drop'
            and b.status_lu().get('call') == 'idle' and b.status_lu().get('call_result') == 'drop'
            and not b.d.son.en_marche,
            'R2 : modem perdu pendant l appel : ligne « in » avec sa duree, call_result=drop, son rendu')
    # R3 : une erreur à chaque mise en ligne mène à la panne
    garde = (zd.Reglages.reprise, zd.Reglages.reprise_panne)
    zd.Reglages.reprise, zd.Reglages.reprise_panne = (0.05,) * 7, 30.0
    try:
        b = Banc()

        class Casse(zd.Service):
            def en_ligne(self):
                raise ValueError('a chaque mise en ligne')
        b.d.services.append(Casse(b.d))
        b.d.arme('reprise', 0.0, b.d.demarre_modem)
        fin = time.monotonic() + 1.5
        while time.monotonic() < fin:
            b.d.tour_garde(0.005)
            b.modem.pompe()
        verifie(b.d.mesures.c['demarrages_modem'] <= zd.Reglages.reprises_max + 2
                and b.status_lu().get('modem') == 'panne' and b.status_lu().get('modem_cause') == 'interne',
                'R3 : erreur a chaque mise en ligne : quelques essais puis panne (cause interne), pas de boucle')
    finally:
        zd.Reglages.reprise, zd.Reglages.reprise_panne = garde
    # R3 : une erreur au tout premier démarrage ne tue pas le démon
    b = Banc()

    def casse():
        raise ValueError('premier demarrage')
    b.d.demarre_modem = casse
    verifie(b.d.tourne(0.05) == 0 and 'reprise' in b.d.minuteries,
            'R3 : erreur au premier demarrage : le demon reste, une reprise est armee')
    # R4 : 112 pendant que le modem redémarre
    b = banc_d_appel()
    b.modem.coupe()
    b.tourne(0.1, lambda: b.d.fd_ipc is None)
    b.d.arme('reprise', 5.0, b.d.demarre_modem)
    t0 = time.monotonic()
    b.commande('call 112' + NL)
    b.tourne(3.0, lambda: b.envoyes(0x0201))
    verifie(any('modem pas en ligne : redemarrage tout de suite' in x for x in b.lignes),
            'R4 : 112 sans modem : redemarrage tout de suite, appel en attente')
    verifie(b.envoyes(0x0201) and b.envoyes(0x0201)[-1][3][1] == 7 and b.d.appels.urgence_attente is None
            and time.monotonic() - t0 < 3.0,
            'R4 : modem en ligne et inscrit : la commande d urgence part (bien avant la reprise prevue a 5 s)')
    b = banc_d_appel()
    b.modem.coupe()
    b.tourne(0.1, lambda: b.d.fd_ipc is None)
    garde_u = zd.Reglages.urgence_attente_modem
    zd.Reglages.urgence_attente_modem = 0.1
    b.d.demarre_modem = lambda: False
    b.d.arme('reprise', 5.0, b.d.demarre_modem)
    try:
        b.commande('call 112' + NL)
        b.tourne(0.05)
        s = b.status_lu()
        verifie(s.get('call') == 'dialing' and s.get('call_path') == 'modem-urgence' and s.get('call_number') == '112',
                'R4-bis : pendant l attente du modem, l ecran montre l appel d urgence (dialing, modem-urgence)')
        b.tourne(0.4)
    finally:
        zd.Reglages.urgence_attente_modem = garde_u
    s = b.status_lu()
    verifie(b.d.appels.urgence_attente is None and s.get('call_result') == 'drop' and s.get('call') == 'idle'
            and any('toujours pas en ligne' in x for x in b.lignes),
            'R4 : modem jamais revenu : abandon dit, call=idle, call_result=drop')
    # R4-bis : raccrocher pendant l'attente annule l'appel d'urgence en attente
    b.d.arme('reprise', 5.0, b.d.demarre_modem)
    b.commande('call 112' + NL)
    b.tourne(0.05)
    b.commande('hangup' + NL)
    b.tourne(0.05)
    verifie(b.d.appels.urgence_attente is None and b.status_lu().get('call') == 'idle'
            and 'urgence-attente' not in b.d.minuteries and any('annule ici' in x for x in b.lignes),
            'R4-bis : raccroche pendant l attente : l appel d urgence en attente est annule')
    # R6 : historique pas écrit, gardé, réécrit
    b = banc_d_appel()
    vrai = b.d.appels.j.ecrit_brut

    def plein(fd, octets):
        raise OSError(28, 'disque plein')
    b.d.appels.j.ecrit_brut = plein
    sonne(b)
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x05))
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
    verifie(not lignes_appels(b) and len(b.d.appels.historique_a_refaire) == 1, 'R6 : disque plein : ligne gardee')
    b.d.appels.j.ecrit_brut = vrai
    b.tourne(0.1)
    verifie(len(lignes_appels(b)) == 1 and not b.d.appels.historique_a_refaire,
            'R6 : au reveil suivant, la ligne en retard est ecrite')


def cas_urgences():
    """0.6, ligne 2.5 : la règle de x13alx. Commande d'urgence du modem
    d'abord, puis (sans VoLTE) l'appel ordinaire par le modem. Rien de cela
    n'est essayable avec un vrai appel : faux modem seulement."""
    NL = chr(10)
    b = banc_d_appel()
    e = appelle(b, 'call 112' + NL)
    attendu = bytes([0, 7, 0, 3, 0x21]) + b'112' + bytes(83) + bytes([0])
    verifie([(r[2], r[3]) for r in e] == [(ipc.EXEC, attendu)] and len(attendu) == 92,
            'urgence : 112 par la commande d urgence du modem (02:01, 92 octets, type 00 07 du RIL du S10, prefixe 0x21, categorie 0)')
    s = b.status_lu()
    verifie(s.get('call') == 'dialing' and s.get('call_path') == 'modem-urgence' and 'urgence' in b.d.minuteries,
            'urgence : call_path=modem-urgence, minuterie T303 armee')
    b.modem.sc['appels'] = [(4, '112')]
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'ringing')
    verifie(b.status_lu().get('call') == 'ringing' and 'urgence' not in b.d.minuteries
            and any('appel d urgence : sonne par modem-urgence' in l for l in b.lignes),
            'urgence : ca sonne chez les secours : plus de bascule')
    b.modem.envoie(*statut_appel(3, 0))
    b.tourne(0.2, lambda: b.status_lu().get('call') == 'active')
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 5))
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
    verifie(len(b.envoyes(0x0201)) == 1 and b.status_lu().get('call_result') == 'ended',
            'urgence : appel abouti par le modem, fini normalement, une seule commande')
    verifie(not any('112' in l for l in b.lignes if 'urgence' in l), 'urgence : le numero jamais au journal')
    b.sans_identite('urgence')
    # 17 : catégorie police ; le modem refuse : appel ordinaire tout de suite (pas de VoLTE)
    b = banc_d_appel(code_0201=0x8010)
    e = appelle(b, 'call 17' + NL)
    b.tourne(0.3, lambda: len(b.envoyes(0x0201)) >= 2)
    e = b.envoyes(0x0201)
    verifie(len(e) >= 2 and e[0][3][1] == 7 and e[0][3][91] == 1 and len(e[1][3]) == 91 and e[1][3][1] == 1
            and e[1][3][5:7] == b'17',
            'urgence refusee par le modem : categorie police (1), puis appel ordinaire du meme numero')
    verifie(any('refus du modem (refus 0x8010) ; essai par modem' in l for l in b.lignes),
            'urgence : la bascule dite au journal')
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
    verifie(len(b.envoyes(0x0201)) == 2 and b.status_lu().get('call_result') == 'drop'
            and any('plus de chemin' in l or 'aucun chemin' in l for l in b.lignes),
            'urgence : l appel ordinaire refuse aussi : fin, drop, aucun autre essai')
    # silence du modem (T303) : la demande lâchée, puis appel ordinaire
    garde = zd.zurg.DELAI_CHEMIN_MODEM
    zd.zurg.DELAI_CHEMIN_MODEM = 0.2
    try:
        b = banc_d_appel()
        b.modem.sc['appels'] = [(3, '112')]      # le modem compose, rien de plus
        appelle(b, 'call 112' + NL)
        b.tourne(0.6, lambda: len(b.envoyes(0x0201)) >= 2)
    finally:
        zd.zurg.DELAI_CHEMIN_MODEM = garde
    e = b.envoyes(0x0201)
    verifie(len(e) == 2 and e[1][3][1] == 1 and b.envoyes(0x0203) and b.status_lu().get('call_path') == 'modem'
            and b.status_lu().get('call') == 'dialing',
            'urgence : pas de signe de vie en T303 : 02:03, puis appel ordinaire (call_path=modem)')
    verifie(any('pas de signe de vie en 0.2 s (T303)' in l for l in b.lignes), 'urgence : T303 dit au journal')
    # fin avant toute connexion : appel ordinaire
    b = banc_d_appel()
    appelle(b, 'call 18' + NL)
    b.modem.envoie(*statut_appel(4, 0x10))
    b.tourne(0.3, lambda: len(b.envoyes(0x0201)) >= 2)
    verifie(len(b.envoyes(0x0201)) == 2 and b.envoyes(0x0201)[1][3][1] == 1
            and any('fin avant toute connexion' in l for l in b.lignes),
            'urgence : liberee avant toute connexion : appel ordinaire')
    # sans carte : la commande d'urgence part quand même
    b = Banc(pin=(0x80, 0x00), inscription=1)
    b.lance(0.4, lambda: b.status_lu().get('sim') == 'absent')
    appelle(b, 'call 112' + NL)
    verifie(len(b.envoyes(0x0201)) == 1 and b.envoyes(0x0201)[0][3][1] == 7,
            'urgence : sans carte ni inscription, la commande d urgence part')
    # un numéro ordinaire reste ordinaire
    b = banc_d_appel()
    appelle(b)
    verifie(b.envoyes(0x0201)[0][3][1] == 1 and 'urgence' not in b.d.minuteries
            and b.status_lu().get('call_path') == 'modem', 'numero ordinaire : appel ordinaire, pas de T303')
    # EF_ECC : les numéros de la carte
    b = banc_d_appel(ecc=[ecc('999', 0x04), ecc('112', 0), b'\xff' * 12])
    b.tourne(0.4, lambda: b.d.urgences_carte)
    verifie(b.d.urgences_carte == {'999': 4, '112': 0}
            and any('EF_ECC, 2 numero(s) d urgence' in l for l in b.lignes),
            'EF_ECC : lu dans la carte (BCD, categorie), enregistrement vide ignore')
    appelle(b, 'call 999' + NL)
    verifie(b.envoyes(0x0201)[0][3][1] == 7 and b.envoyes(0x0201)[0][3][91] == 4,
            'EF_ECC : 999 reconnu, commande d urgence avec la categorie de la carte (pompiers)')
    b.modem.envoie(0x05, 0x01, 3, b'\x80\x00')
    b.tourne(0.2, lambda: b.status_lu().get('sim') == 'absent')
    verifie(b.d.urgences_carte == {}, 'EF_ECC : oublie quand la carte part')
    verifie(ipc.lit_ecc(ecc('15', 2)) == ('15', 2) and ipc.lit_ecc(b'\xff' * 12) is None
            and ipc.lit_ecc(bytes([0x21, 0xf3, 0xff, 0xff])) == ('123', 0),
            'EF_ECC : lecture d un enregistrement (quartet bas d abord, F de remplissage)')
    # lot 6 b) : une carte illisible, vide ou fausse n'enleve rien et ne bloque rien
    verifie(ipc.lit_ecc(b'\x21\xfa\xff\x00') is None and ipc.lit_ecc(b'\xf1\x21\xff\x00') is None
            and ipc.lit_ecc(b'\x21') is None and ipc.lit_ecc(b'\x11\xf2\xff') is None
            and ipc.lit_ecc(b'\x11\xf2\xffSOS\x84') == ('112', 4),
            'EF_ECC : chiffre A-E, chiffre apres un F, enregistrement trop court : entree ecartee ; categorie sur 7 bits')
    verifie(ipc.lit_ecc_sim(bytes([0x11, 0xf2, 0xff, 0x99, 0xf9, 0xff, 0xff, 0xff, 0xff, 0x1a, 0xff, 0xff]))
            == [('112', 0), ('999', 0)] and ipc.lit_ecc_sim(b'') == [] and ipc.lit_ecc_sim(b'\x11') == [],
            'EF_ECC de la SIM (TS 51.011 10.3.27) : 3 octets par code, vides et faux ecartes')
    for nom, sc in (('illisible (refus)', {'ecc_sw': 0x6a82}), ('FCP faux', {'ecc_fcp': b'\x00\x01\x02'}),
                    ('vide', {'ecc': [b'\xff' * 12, b'\xff' * 12]}),
                    ('fausse', {'ecc': [b'\xab\xcd\xef' + b'\xff' * 9, b'\x7f' * 12]}),
                    ('SIM transparente', {'ecc_sim': bytes([0x99, 0xf9, 0xff, 0x11, 0xf2, 0xff])})):
        b = banc_d_appel(**sc)
        b.tourne(0.3, lambda: any('EF_ECC' in l for l in b.lignes))
        e = appelle(b, 'call 112' + NL)
        attendu_carte = {'999': 0, '112': 0} if nom == 'SIM transparente' else {}
        verifie(b.d.urgences_carte == attendu_carte and len(e) == 1 and e[0][3][1] == 7
                and b.status_lu().get('modem') == 'en ligne',
                'EF_ECC %s : 112 reste un numero d urgence, l appel part, le modem reste en ligne' % nom)
    for mauvais in ('', '1234567', '11a'):
        try:
            ipc.appel_d_urgence(mauvais)
            verifie(False, 'urgence : numero refuse (%r)' % mauvais)
            break
        except ValueError:
            pass
    else:
        verifie(True, 'urgence : numero d urgence mal forme refuse (vide, trop long, lettre)')


def zmodemd_sans(module):
    """Une copie de zmodemd chargée comme si `module` manquait dans l'image
    (une entrée None dans sys.modules fait échouer son import), avec les
    réglages du banc."""
    import importlib.util
    avant = sys.modules.get(module, False)
    sys.modules[module] = None
    try:
        spec = importlib.util.spec_from_file_location('zmodemd_sans', zd.__file__)
        m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(m)
    finally:
        if avant is False:
            del sys.modules[module]
        else:
            sys.modules[module] = avant
    m.Reglages = zd.Reglages
    return m


def cas_fichiers_absents():
    """Lot 6 a) : zmodemd ne refuse jamais de démarrer parce qu'un fichier
    de la 0.6 manque dans l'image ; « call 112 » part toujours."""
    global zd
    NL = chr(10)
    vrai = zd
    zd = zmodemd_sans('zims_urgence')
    try:
        verifie(zd.zurg is None and 'zims_urgence.py absent' in zd.MANQUE_URGENCES,
                'sans zims_urgence.py : le module se charge quand meme')
        b = banc_d_appel()
        verifie(b.status_lu().get('modem') == 'en ligne'
                and any(l.startswith('urgences : zims_urgence.py absent') for l in b.lignes),
                'sans zims_urgence.py : le demon demarre, et le dit au journal')
        e = appelle(b, 'call 112' + NL)
        verifie(len(e) == 1 and len(e[0][3]) == 91 and e[0][3][1] == 1 and e[0][3][5:8] == b'112'
                and b.status_lu().get('call') == 'dialing' and b.status_lu().get('call_path') == 'modem'
                and any('regle des urgences absente' in l for l in b.lignes),
                'sans zims_urgence.py : call 112 part par l appel ordinaire du modem (0.5.3.3), dit au journal')
        verifie(zd.NUMEROS_SECOURS == frozenset(vrai.zurg.NUMEROS),
                'liste de secours du demon = liste de zims_urgence')
        b.sans_identite('sans zims_urgence')
    finally:
        zd = vrai
    sys.modules['zmodem_ims'] = None
    try:
        b = Banc(telephonie='simulation')
        b.lance(0.5, lambda: b.status_lu().get('registered') == 'home')
        verifie(b.d.ims is None and b.d.telephonie == 'arret' and b.status_lu().get('modem') == 'en ligne'
                and any('VoLTE demandee (simulation) mais impossible' in l for l in b.lignes),
                'sans zmodem_ims.py : VoLTE demandee, le demon demarre quand meme, VoLTE arretee et dite')
        e = appelle(b, 'call 112' + NL)
        verifie(len(e) == 1 and e[0][3][1] == 7, 'sans zmodem_ims.py : call 112 par la commande d urgence du modem')
    finally:
        del sys.modules['zmodem_ims']


def oreille_lue(b, f):
    with open(os.path.join(b.oreille, f)) as fo:
        return fo.read().strip()


def proximite(b, pres):
    """Un événement EV_SW / SW_FRONT_PROXIMITY du faux « s6sy761 ear »."""
    fd = os.open(os.path.join(b.dev, 'event7'), os.O_WRONLY | os.O_NONBLOCK)
    os.write(fd, struct.pack('llHHi', 0, 0, 0x05, 0x0b, 1 if pres else 0) + struct.pack('llHHi', 0, 0, 0, 0, 0))
    os.close(fd)


def cas_oreille():
    """0.6, lot 7 : la proximité pendant les appels (contrat du shell 16,
    06-s16-proximite-appels.md § 4). Faux 1-0048, faux périphérique."""
    NL = chr(10)
    dits = lambda b: [x for x in b.dits if x.startswith(b'prox')]
    # BOOT sans OREILLE=1 : rien, l'appel continue
    b = banc_d_appel()
    appelle(b)
    verifie(b.status_lu().get('call') == 'dialing' and not os.path.exists(b.oreille)
            and any('pas de detection d oreille (BOOT sans OREILLE=1)' in l for l in b.lignes) and not dits(b),
            'oreille absente : rien fait, l appel continue, dit une fois')
    # avec la détection
    garde = (zd.Reglages.oreille_basse_conso, zd.Reglages.oreille_loin_tenu, zd.Reglages.oreille_loin_stable)
    zd.Reglages.oreille_basse_conso, zd.Reglages.oreille_loin_tenu, zd.Reglages.oreille_loin_stable = 0.03, 0.1, 1.0
    try:
        b = banc_d_appel(oreille=True)
        b.modem.sc['appels'] = [(5, NUMERO)]
        sonne(b)
        verifie(oreille_lue(b, 'ear_detect') == '0', 'oreille : appel entrant qui sonne : rien allume')
        b.commande('answer' + NL)
        b.tourne(0.3, lambda: b.status_lu().get('call') == 'active')
        verifie(oreille_lue(b, 'ear_detect') == '1' and any('detection d oreille allumee' in l for l in b.lignes),
                'oreille : appel decroche au combine : ear_detect=1')
        proximite(b, True)
        b.tourne(0.2, lambda: oreille_lue(b, 'ear_lowpower') == '1')
        verifie(dits(b) == [b'prox near' + NL.encode()] and oreille_lue(b, 'ear_lowpower') == '1',
                'oreille : pres -> prox near, puis basse consommation')
        proximite(b, False)
        b.tourne(0.05)
        proximite(b, True)
        b.tourne(0.4)
        verifie(dits(b) == [b'prox near' + NL.encode()] and oreille_lue(b, 'ear_lowpower') == '1',
                'oreille : loin trop bref (rebond au contact) : ecran garde eteint')
        proximite(b, False)
        b.tourne(0.15)
        verifie(len(dits(b)) == 1, 'oreille : loin pas cru avant la stabilisation de la basse consommation')
        b.tourne(1.2, lambda: len(dits(b)) == 2)
        verifie(dits(b)[-1] == b'prox far' + NL.encode() and oreille_lue(b, 'ear_lowpower') == '0',
                'oreille : loin tenu -> basse consommation quittee, puis prox far')
        verifie(b.d.mesures.c['reveils_externes'] > 0, 'oreille : reveils comptes (reveils_externes), aucun reveil periodique')
        proximite(b, True)
        b.tourne(0.2, lambda: oreille_lue(b, 'ear_lowpower') == '1')
        b.commande('speaker on' + NL)
        b.tourne(0.1, lambda: oreille_lue(b, 'ear_detect') == '0')
        verifie(dits(b)[-1] == b'prox far' + NL.encode() and oreille_lue(b, 'ear_detect') == '0'
                and b.d.oreille.fd is None and b.status_lu().get('call') == 'active',
                'oreille : haut-parleur -> prox far, ear_detect=0, appel continue')
        b.commande('speaker off' + NL)
        b.tourne(0.1, lambda: oreille_lue(b, 'ear_detect') == '1')
        verifie(oreille_lue(b, 'ear_detect') == '1', 'oreille : retour au combine -> rallumee')
        b.commande('hangup' + NL)
        b.tourne(0.2, lambda: b.status_lu().get('call') == 'idle')
        verifie(oreille_lue(b, 'ear_detect') == '0' and b.d.oreille.fd is None and not b.d.externes,
                'oreille : fin d appel -> ear_detect=0, peripherique ferme')
        # refus d'écriture : rien ne tombe
        b = banc_d_appel(oreille='refus')
        appelle(b)
        verifie(b.status_lu().get('call') == 'dialing' and b.status_lu().get('modem') == 'en ligne'
                and any('detection d oreille refusee' in l for l in b.lignes) and b.d.oreille.fd is None,
                'oreille refusee : dit, l appel et le modem continuent')
    finally:
        zd.Reglages.oreille_basse_conso, zd.Reglages.oreille_loin_tenu, zd.Reglages.oreille_loin_stable = garde


def cas_demandes_s21():
    """Vague 2, lot 2 : ce que la bibliothèque zct du shell 21 attend
    (06-s21-pret.md, « Au shell 15 »)."""
    NL = chr(10)
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.tourne(0.3, lambda: b.d.etat.plmn_carte)
    s = b.status_lu()
    verifie(s.get('sms_jeton') == '1' and s.get('sim_country') == 'FR' and s.get('mcc') == '208' and s.get('ecc') == '',
            'etat : sms_jeton=1, sim_country=FR, mcc=208 (carte Free), ecc vide sans EF_ECC')
    # jeton d'envoi
    b.tourne(0.2, lambda: b.envoyes(0x040a))
    b.tourne(0.1)
    b.commande('smsj j0123456789abcdef 0611223344 Bonjour' + chr(92) + 'n' + NL)
    b.tourne(0.5, lambda: lignes_sms(b))
    l = lignes_sms(b)
    verifie(len(l) == 1 and l[0][0] == 'out' and l[0][2:] == ['0611223344', 'ok', 'j0123456789abcdef'],
            'smsj : verdict « out … ok JETON » (cinquieme champ)')
    b.commande('smsj jXYZ 0611223344 salut' + NL + 'smsj j0123456789abcdef' + NL)
    b.tourne(0.2)
    verifie(len(lignes_sms(b)) == 1 and sum('smsj sans jeton lisible' in x for x in b.lignes) == 1
            and any('numero illisible' in x for x in b.lignes),
            'smsj : jeton illisible, ou numero absent : rien envoye, dit')
    b.commande('sms 0611223344 sans jeton' + NL)
    b.tourne(0.5, lambda: len(lignes_sms(b)) >= 2)
    verifie(lignes_sms(b)[1][2:] == ['0611223344', 'ok'], 'sms et smse : toujours servis, verdict a quatre champs')
    b.commande('smsj j00000000000000ff 0611223344 ' + 'x' * 5000 + NL)
    b.tourne(0.3, lambda: len(lignes_sms(b)) >= 3)
    verifie(lignes_sms(b)[2][2:] == ['0611223344', 'failed', 'j00000000000000ff'],
            'smsj : ligne trop longue ecartee -> « failed » avec le jeton')
    b.sans_identite('smsj')
    # range
    b2 = banc_d_appel()
    for k in range(3):
        sonne(b2)
        b2.modem.sc['appels'] = []
        b2.modem.envoie(*statut_appel(4, 0x05))
        b2.tourne(0.5, lambda: len(lignes_appels(b2)) > k)
        b2.tourne(0.25)
    with open(b2.appels_log, 'rb') as f:
        avant = f.read()
    l1 = avant.index(b'\n') + 1
    mode = os.stat(b2.appels_log).st_mode & 0o777
    ino = os.stat(b2.appels_log).st_ino
    b2.commande('range calls %d %d' % (l1 + 3, ino) + NL + 'range calls %d %d' % (len(avant) + 1, ino) + NL
                + 'range autre 1 %d' % ino + NL + 'range calls -1 %d' % ino + NL + 'range calls %d' % l1 + NL
                + 'range calls %d %d' % (l1, ino + 1) + NL)
    b2.tourne(0.1)
    with open(b2.appels_log, 'rb') as f:
        verifie(f.read() == avant and sum(('rien fait' in x) for x in b2.lignes) == 6,
                'range : coupure au milieu d une ligne, trop loin, nom inconnu, nombre faux, sans inode, '
                'autre inode : rien touche')
    b2.commande('range calls %d %d' % (l1, ino) + NL)
    b2.tourne(0.1)
    with open(b2.appels_log, 'rb') as f:
        apres = f.read()
    with open(b2.appels_log + '.range', 'rb') as f:
        garde = f.read()
    st = os.stat(b2.appels_log)
    verifie(apres == avant[l1:] and garde == avant[:l1] and (st.st_mode & 0o777) == mode and st.st_ino != ino
            and (os.stat(b2.appels_log + '.range').st_mode & 0o777) == mode,
            'range : la premiere ligne sort du depot, gardee dans calls.range, memes droits, autre fichier')
    # la même demande, en retard (le dépôt a déjà été remplacé) : rien
    b2.commande('range calls %d %d' % (l1, ino) + NL)
    b2.tourne(0.1)
    with open(b2.appels_log, 'rb') as f:
        verifie(f.read() == apres, 'range en retard (ancien inode) : le depot remplace n est pas coupe')
    b2.commande('range calls %d %d' % (len(apres), os.stat(b2.appels_log).st_ino) + NL)
    b2.tourne(0.1)
    sonne(b2)
    b2.modem.sc['appels'] = []
    b2.modem.envoie(*statut_appel(4, 0x05))
    b2.tourne(0.5, lambda: len(lignes_appels(b2)) == 1)
    with open(b2.appels_log + '.range', 'rb') as f:
        verifie(f.read() == avant and len(lignes_appels(b2)) == 1,
                'range : depot vide puis nouvelle ligne ; rien de perdu (tout dans calls.range)')
    # numéros de la carte
    b3 = banc_d_appel(ecc=[ecc('999', 4), ecc('112', 0)])
    b3.tourne(0.4, lambda: b3.d.urgences_carte)
    b3.tourne(0.1)
    verifie(b3.status_lu().get('ecc') == '112,999', 'ecc= : numeros de la carte, sans categories')
    b3.d.pose_urgences_carte({str(100000 + k): 0 for k in range(20)})
    b3.d.etat.publie()
    verifie(len(b3.status_lu().get('ecc')) <= 60, 'ecc= : tient dans les 64 octets de zct')


def cas_file_sms_bornee():
    """Revue du shell 15 (vague 2) : un envoi qui partirait après les 900 s
    de Messages pourrait partir deux fois ; il est refusé avant."""
    NL = chr(10)
    garde = zd.Sms.VERDICT_AVANT
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.tourne(0.2, lambda: b.envoyes(0x040a))
    b.tourne(0.1)
    zd.Sms.VERDICT_AVANT = 60.0 * 2 + 0.3      # deux parties tiennent, pas trois
    try:
        b.commande('smsj j00000000000000aa 0611223344 ' + 'x' * 300 + NL)   # 2 parties : part
        b.tourne(0.5, lambda: lignes_sms(b))
        b.commande('smsj j00000000000000bb 0611223344 ' + 'y' * 400 + NL)   # 3 parties : trop long
        b.tourne(0.5, lambda: len(lignes_sms(b)) >= 2)
    finally:
        zd.Sms.VERDICT_AVANT = garde
    l = lignes_sms(b)
    verifie(len(l) == 2 and l[0][2:] == ['0611223344', 'ok', 'j00000000000000aa']
            and l[1][2:] == ['0611223344', 'failed', 'j00000000000000bb']
            and len(b.modem.sms_envoyes) == 2 and any('trop attendu dans la file' in x for x in b.lignes),
            'file des SMS : un envoi dont le verdict tomberait apres le delai de Messages est refuse, rien envoye')
    verifie(zd.Sms.VERDICT_AVANT == 840.0, 'file des SMS : 840 s, une minute avant les 900 s de Messages')


def cas_bandeau_sms():
    """Revue du shell 4 (lot 6) : le bandeau d'un SMS reçu tient dans le
    tampon de 1 023 octets de ztMETRO (0403), sans contrôle ni « | » de trop."""
    t = zd.pour_le_shell('😀' * 300, 840)
    verifie(len(t.encode()) <= 840 and t == '😀' * 210, 'bandeau : coupe en octets, jamais un caractere coupe')
    verifie(zd.pour_le_shell('Ban\x1bque\x0c|X\r\t\x85', 120) == 'Ban que /X   ',
            'bandeau : ESC, saut de page, CR, tab, C1 -> espace ; « | » -> « / »')
    verifie(zd.champ('Ban\x1bque\x0c') == 'Ban que ' and zd.champ('') == '?',
            'SMS_LOG : un expediteur en lettres sans caractere de controle')
    b = Banc()
    dits = []
    b.d.etat.dire = lambda *l: dits.append(b''.join(l))
    zd.Sms.previens(b.d.services[4], 'Ban\x1bque|X', '😀' * 400 + '\n|fin')
    verifie(len(dits) == 1 and len(dits[0]) <= 255 and dits[0].count(b'|') == 2 and dits[0].endswith(b'\n')
            and dits[0].count(b'\n') == 1 and not any(c < 0x20 for c in dits[0][:-1]),
            'bandeau : une ligne de 255 octets au plus (tient sans 0403), deux « | », aucun controle')


def tube_ztmetro_avant_0403(flux):
    """La lecture du tube de ztMETRO AVANT 0403 (ztmetro.c, ctl_readable) :
    tampon de 256, lignes par strchr, tampon vidé quand il est plein et la
    suite prise pour une commande. -> les commandes lues."""
    buf, cmds, i = b'', [], 0
    while i < len(flux):
        n = 255 - len(buf)
        buf += flux[i:i + n]
        i += n
        while b'\n' in buf.split(b'\0')[0]:
            ligne, buf = buf.split(b'\n', 1)
            cmds.append(ligne)
        if len(buf) == 255:
            buf = b''
    return cmds


def tube_ztmetro_0403(flux):
    """La même APRÈS 0403 (shell 4) : tampon de 1 024, une ligne trop longue
    jetée entière, fin comprise."""
    buf, cmds, i, saute = b'', [], 0, False
    while i < len(flux):
        n = 1023 - len(buf)
        buf += flux[i:i + n]
        i += n
        while b'\n' in buf:
            ligne, buf = buf.split(b'\n', 1)
            if saute:
                saute = False
            else:
                cmds.append(ligne)
        if len(buf) == 1023:
            buf, saute = b'', True
    return cmds


def cas_sms_long_bout_en_bout():
    """Suite 1, lot 3 : un SMS de 240 caractères (deux parties) et un long en
    plusieurs parties, de la réception (04:02) à SMS_LOG et à la ligne
    donnée à ztMETRO. Aucune ligne de plus de 255 octets, et rien n'est
    exécuté : la ligne passe dans la lecture du tube d'AVANT 0403 comme dans
    celle d'après (shell 4), une commande, « notify ».
    Le texte est hostile : il finit par des commandes du shell."""
    num = '0611223344'
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    dits = []
    b.d.etat.dire = lambda *l: dits.append(b''.join(l))
    piege = ' launch reboot' + chr(10) + 'restart'
    ucs = 'é' * 2 + 'x' * (240 - 2 - len(piege)) + piege       # UCS-2 : é et le saut de ligne
    texte = 'y' * (240 - len(' launch reboot')) + ' launch reboot'
    # 240 caractères en GSM-7 : deux parties (153 + 87)
    def udh(n, total, ref):
        return bytes([5, 0, 3, ref, total, n])
    recoit(b, pdu_deliver(num, texte[:153], udh=udh(1, 2, 0x21)), 31)
    recoit(b, pdu_deliver(num, texte[153:], udh=udh(2, 2, 0x21)), 32)
    b.tourne(0.4, lambda: len(lignes_sms(b)) >= 1)
    # un long en UCS-2 : quatre parties de 67 caractères au plus
    parts = [ucs[k:k + 67] for k in range(0, len(ucs), 67)]
    for k, p in enumerate(parts):
        recoit(b, pdu_deliver(num, ucs=p, udh=udh(k + 1, len(parts), 0x22)), 40 + k)
    b.tourne(0.4, lambda: len(lignes_sms(b)) >= 2)
    l = lignes_sms(b)
    verifie(len(l) == 2 and l[0][3] == texte and l[1][3] == ucs.replace(chr(10), chr(92) + 'n')
            and len(parts) == 4,
            'sms long : 240 caracteres (2 parties GSM-7) et 4 parties UCS-2, entiers dans SMS_LOG')
    verifie(l[0][4] == 'texte' and l[1][4] == 'texte' and zd.type_sms({'codage': '8bits'}) == 'donnees',
            'SMS_LOG : cinquieme champ de type (texte ; donnees pour un SMS binaire), demande du shell 2')
    recoit(b, b'\x07\x91', 49)
    b.tourne(0.3, lambda: len(lignes_sms(b)) >= 3)
    l = lignes_sms(b)
    verifie(len(l) == 3 and l[2][2] == '?' and l[2][4] == 'illisible', 'SMS_LOG : un SMS illisible, type « illisible »')
    dits = [x for x in dits if b'illisible' not in x]
    flux = b''.join(dits)
    lignes = flux.split(b'\n')[:-1]
    verifie(len(lignes) == 2 and all(len(x) + 1 <= 255 for x in lignes)
            and all(x.startswith(b'notify Messages|' + num.encode() + b'|') for x in lignes),
            'sms long : deux bandeaux, chacun de 255 octets au plus, saut de ligne compris')
    for nom, lecture in (('avant 0403', tube_ztmetro_avant_0403), ('apres 0403', tube_ztmetro_0403)):
        cmds = lecture(flux)
        verifie(len(cmds) == 2 and all(c.startswith(b'notify ') for c in cmds)
                and not any(c.startswith((b'launch', b'restart')) for c in cmds),
                'sms long : lecture du tube de ztMETRO %s : deux commandes « notify », rien d execute' % nom)
    # contre-épreuve : la ligne d'AVANT (texte de 240 caractères, sans borne en
    # octets) faisait partir « launch » : l'expéditeur place la commande juste
    # après les 255 premiers octets
    tete = b'notify Messages|' + num.encode() + b'|'
    ancienne = tete + b'y' * (255 - len(tete)) + b'launch reboot\n'
    verifie(any(c.startswith(b'launch') for c in tube_ztmetro_avant_0403(ancienne))
            and not any(c.startswith(b'launch') for c in tube_ztmetro_0403(ancienne)),
            'sms long : contre-epreuve, une ligne de 240 caracteres faisait partir « launch » sans 0403')


def bus_lance(b, *args):
    """Un client D-Bus d'ailleurs (busctl, dbus-monitor) pendant que le démon
    du banc tourne et répond."""
    import subprocess
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    b.tourne(4.0, lambda: p.poll() is not None)
    if p.poll() is None:
        p.kill()
    return p.returncode, p.communicate()[0]


def cas_casque():
    """Demande du shell 16 (06-s16-bouton-casque.md § 2) : le sous-ensemble
    de ModemManager que PipeWire lit, sur un vrai dbus-daemon privé, éprouvé
    par busctl et dbus-monitor (pas par notre code)."""
    import shutil
    import subprocess
    if not (shutil.which('dbus-daemon') and shutil.which('busctl') and shutil.which('dbus-monitor')):
        verifie(False, 'casque : dbus-daemon, busctl, dbus-monitor presents')
        return
    NL = chr(10)
    dd = subprocess.Popen(['dbus-daemon', '--session', '--nofork', '--print-address=1'],
                          stdout=subprocess.PIPE, text=True)
    adr = dd.stdout.readline().strip()
    try:
        b = Banc(casque=adr)
        b.lance(0.5, lambda: b.status_lu().get('registered') == 'home')
        A = '--address=' + adr
        N, R, M = 'org.freedesktop.ModemManager1', '/org/freedesktop/ModemManager1', '/org/freedesktop/ModemManager1/Modem/0'
        verifie(b.d.mm is not None and b.d.mm.bus is not None
                and any('service ModemManager offert' in l for l in b.lignes), 'casque : nom pris sur le bus')
        rc, out = bus_lance(b, 'busctl', A, 'call', N, R, 'org.freedesktop.DBus.ObjectManager', 'GetManagedObjects')
        verifie(rc == 0 and out.startswith('a{oa{sa{sv}}} 1 "' + M + '"') and 'org.freedesktop.ModemManager1.Modem.Voice' in out
                and '"State" i 8' in out, 'casque : GetManagedObjects, a{oa{sa{sv}}}, modem enregistre (State 8), Voice')
        rc, out = bus_lance(b, 'busctl', A, 'get-property', N, M, 'org.freedesktop.ModemManager1.Modem.Voice', 'Calls')
        verifie(rc == 0 and out.strip() == 'ao 0', 'casque : Voice.Calls vide sans appel')
        mon = subprocess.Popen(['dbus-monitor', '--address', adr, "type='signal',sender='%s'" % N], stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True)
        b.tourne(0.3)
        b.modem.sc['appels'] = [(5, NUMERO)]
        sonne(b)
        b.tourne(0.2)
        C = '/org/freedesktop/ModemManager1/Call/1'
        rc, out = bus_lance(b, 'busctl', A, 'call', N, C, 'org.freedesktop.DBus.Properties', 'GetAll', 's',
                            'org.freedesktop.ModemManager1.Call')
        verifie(rc == 0 and '"State" i 3' in out and '"Direction" i 1' in out and '"Number" s "%s"' % NUMERO in out,
                'casque : appel entrant annonce, Call/1 sonne ici (3), entrant (1), numero (Q-B3)')
        rc, out = bus_lance(b, 'busctl', A, 'call', N, M, 'org.freedesktop.ModemManager1.Modem.Voice', 'CreateCall',
                            'a{sv}', '1', 'number', 's', '112')
        verifie(rc != 0 and 'refus' in out and not b.envoyes(0x0201)
                and any('demande de composer un numero : refuse' in l for l in b.lignes),
                'casque : CreateCall refuse (un casque ne compose jamais, meme le 112)')
        rc, out = bus_lance(b, 'busctl', A, 'call', N, C, 'org.freedesktop.ModemManager1.Call', 'Accept')
        b.tourne(0.4, lambda: b.status_lu().get('call') == 'active')
        verifie(rc == 0 and b.envoyes(0x0204) and b.status_lu().get('call') == 'active',
                'casque : Accept -> 02:04 au modem, appel actif')
        rc, out = bus_lance(b, 'busctl', A, 'call', N, C, 'org.freedesktop.ModemManager1.Call', 'Accept')
        verifie(rc != 0, 'casque : Accept sur un appel deja en cours : refus (WrongState)')
        rc, out = bus_lance(b, 'busctl', A, 'call', N, C, 'org.freedesktop.ModemManager1.Call', 'Hangup')
        b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
        verifie(rc == 0 and b.envoyes(0x0203) and b.status_lu().get('call') == 'idle', 'casque : Hangup -> 02:03, fin')
        rc, out = bus_lance(b, 'busctl', A, 'call', N, C, 'org.freedesktop.ModemManager1.Call', 'Hangup')
        verifie(rc != 0 and 'objet inconnu' in out, 'casque : un appel fini n existe plus sur le bus')
        b.tourne(0.3)
        mon.terminate()
        sig = mon.communicate()[0]
        verifie('member=CallAdded' in sig and 'member=CallDeleted' in sig and sig.count('member=StateChanged') >= 2
                and 'int32 3' in sig and 'int32 4' in sig and 'int32 7' in sig,
                'casque : signaux CallAdded, StateChanged (3 -> 4 -> 7), CallDeleted, comme PipeWire les attend')
        verifie(not any(NUMERO in l for l in b.lignes), 'casque : le numero jamais au journal')
        # le bus tombe : dit, l'appel et le modem continuent, nouvel essai plus tard
        dd.terminate()
        dd.wait()
        b.tourne(0.3)
        verifie(b.d.mm.bus is None and 'mm-reprise' in b.d.minuteries and b.status_lu().get('modem') == 'en ligne'
                and any('bus perdu' in l for l in b.lignes), 'casque : bus perdu -> dit, modem en ligne, reprise armee')
        sonne(b)
        verifie(b.status_lu().get('call') == 'incoming', 'casque : sans bus, les appels marchent comme avant')
    finally:
        if dd.poll() is None:
            dd.terminate()
    # sans témoin : rien
    b = Banc()
    verifie(b.d.mm is None and 'zmodem_mm' not in sys.modules or b.d.mm is None,
            'casque : sans temoin casque-appels.on, aucun service sur le bus')


def cas_contrat_musique():
    """Vague 2, lot 3 (demande du shell 24) : la pause de la musique à
    l'appel tient au contrat de call= ; ce cas casse si on le rompt."""
    NL = chr(10)
    b = banc_d_appel()
    vus = []

    def regarde():
        st = os.stat(b.status)
        vus.append((st.st_ino, b.status_lu().get('call')))
    regarde()
    sonne(b)
    regarde()
    b.commande('answer' + NL)
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'active')
    regarde()
    b.commande('hangup' + NL)
    b.d.tour(0.05)          # UN tour : le changement doit déjà être publié
    regarde()
    verifie([c for _, c in vus] == ['idle', 'incoming', 'active', 'idle'],
            'musique : call= idle, incoming, active, idle (cles et valeurs du contrat)')
    verifie(len({i for i, _ in vus}) == 4 and not os.path.exists(b.status + '.neuf'),
            'musique : chaque changement remplace le fichier (autre inode : IN_MOVED_TO), rien de laisse a cote')
    verifie(all(c in zd.APPELS for _, c in vus) and b.status.endswith(os.path.join('ztoscorenetworking', 'status')),
            'musique : nom du fichier et valeurs gardes (zd.APPELS)')
    b = banc_d_appel()
    b.commande('call 0612345678' + NL)
    b.d.tour(0.05)
    verifie(b.status_lu().get('call') == 'dialing', 'musique : appel sortant publie des le tour de la commande')


def cas_volte_coupee():
    """0.6, ligne 2.4 : la VoLTE née coupée ; ce que la cellule annonce au
    journal ; call_path et volte dans l'état."""
    b = banc_d_appel()
    s = b.status_lu()
    verifie('zmodem_ims' not in sys.modules and 'zims_sip' not in sys.modules,
            'volte : sans temoin, les fichiers de la VoLTE ne sont pas meme charges')
    verifie(b.d.ims is None and b.d.telephonie == 'arret' and s.get('volte') == 'off' and s.get('call_path') == '',
            'volte : sans temoin, pas de service Ims ; volte=off, call_path vide')
    verifie([l for l in b.lignes if l.startswith('cellule : ')] == ['cellule : volte=non urgence_ims=non'],
            'volte : ce que la cellule annonce, au journal une fois')
    appelle(b)
    verifie(b.status_lu().get('call_path') == 'modem', 'volte : appel par le modem, call_path=modem')
    b2 = Banc(volte=1, urgence_ims=1)
    b2.lance(0.4, lambda: b2.status_lu().get('registered') == 'home')
    verifie(b2.status_lu().get('volte') == 'available'
            and 'cellule : volte=oui urgence_ims=oui' in b2.lignes and b2.d.ims is None,
            'volte : la cellule l annonce : volte=available, rien de plus sans temoin')
    b2.modem.inscription(3, etat=6)
    b2.modem.inscription(2, etat=6)
    b2.tourne(0.2)
    verifie(b2.status_lu().get('volte') == 'available'
            and len([l for l in b2.lignes if l.startswith('cellule : ')]) == 1,
            'volte : meme annonce, pas redite')


def cas_double_pile():
    """0.6, ligne 2.3 : contexte IPv4v6 (0d:01 type 6), coupé à la naissance
    (témoin donnees-ipv6.on), repli IPv4, lecture complète de 0d:09."""
    NL = chr(10)
    # lecture complète de 0d:09
    cfg = bytearray(160)
    cfg[0] = 2
    cfg[3:7] = bytes([10, 64, 7, 9])
    cfg[7:11] = bytes([212, 27, 40, 240])
    cfg[0x17:0x1b] = bytes([10, 1, 2, 3])
    cfg[0x2b:0x33] = V6_ID
    cfg[0x33:0x43] = DNS6[0]
    cfg[0x43:0x53] = DNS6[1]
    cfg[0x63:0x73] = DNS6[0]
    struct.pack_into('<H', cfg, 152, 1400)
    r = ipc.lit_config_ip(bytes(cfg))
    verifie(r == {'cid': 2, 'ip': '10.64.7.9', 'dns': ['212.27.40.240'], 'mtu': 1400, 'ipv6_id': V6_ID,
                  'dns6': ['2001:db8::53'], 'pcscf4': ['10.1.2.3'], 'pcscf6': ['2001:db8::53', '2001:db8::54']},
            '0d:09 complet : IPv4, DNS, identifiant IPv6 (8 derniers octets), DNS IPv6, P-CSCF v4 et v6, MTU')
    c = ipc.lit_config_ip(bytes(cfg[:15]))
    verifie(c['ip'] == '10.64.7.9' and c['ipv6_id'] is None and c['dns6'] == [] and c['pcscf6'] == []
            and c['mtu'] == 1500 and ipc.lit_config_ip(bytes(14)) is None,
            '0d:09 court (15 octets) : lu comme en 0.5.3, rien d IPv6 ; 14 octets : rien')
    verifie(ipc.lien_local(V6_ID) == 'fe80::a1b:2c3d:4e5f:6071/64', 'lien local : fe80:: + identifiant, /64')
    t = ipc.contexte_pdp(1, 'free', ipc.PROTO_IPV4V6)[3]
    u = ipc.contexte_pdp(1, 'free')[3]
    verifie(len(t) == 127 and [k for k in range(127) if t[k] != u[k]] == [2] and t[2] == 6
            and ipc.contexte_pdp(2, 'ims', ipc.PROTO_IPV6, ipc.PCSCF_V6)[3][-1] == 2,
            '0d:01 type 6 : 127 octets, un seul octet change (octet 2 : 06) ; demande de P-CSCF au dernier octet')
    # sans le témoin : IPv4, comme en 0.5.3, même chez Free
    b = Banc(v6_id=V6_ID)
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    verifie(b.envoyes(0x0d01)[0][3][2] == 2 and b.status_lu().get('data_v6') == '0'
            and b.ip.faites('sysctl', '-qw', 'net.ipv6.conf.rmnet0.disable_ipv6=1')
            and not b.ip.faites('ip', '-6'),
            'double pile : sans le temoin, contexte IPv4 et IPv6 coupe sur rmnet0 (naissance coupee)')
    # avec le témoin : type 6, lien local, annonces de routeur, DNS v4 et v6
    b = Banc(v6_id=V6_ID, ipv6_on=True)
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    d = b.envoyes(0x0d01)
    verifie(len(d) == 1 and d[0][3][:3] == bytes([1, 1, 6]) and d[0][3][104:] == bytes(23)
            and any('contexte cid 1, apn free, IPv4v6' in l for l in b.lignes),
            'double pile : 0d:01 type 6 (IPv4v6), le reste comme en service')
    s = b.ip.faites('sysctl')
    verifie(s == [('sysctl', '-qw', 'net.ipv6.conf.rmnet0.accept_ra=1', 'net.ipv6.conf.rmnet0.accept_ra_defrtr=1',
                   'net.ipv6.conf.rmnet0.ra_defrtr_metric=700', 'net.ipv6.conf.rmnet0.disable_ipv6=0')]
            and b.ip.cmds.index(s[0]) < b.ip.cmds.index(('ip', 'link', 'set', 'rmnet0', 'up')),
            'double pile : annonces de routeur acceptees, route de metrique 700, avant de lever le lien')
    v6 = ('ip', '-6', 'addr', 'replace', 'fe80::a1b:2c3d:4e5f:6071/64', 'dev', 'rmnet0', 'scope', 'link')
    verifie(v6 in b.ip.cmds and b.ip.cmds.index(v6) > b.ip.cmds.index(('ip', 'link', 'set', 'rmnet0', 'up'))
            and b.ip.faites('ip', 'addr', 'replace', '10.64.7.9/32', 'dev', 'rmnet0')
            and b.ip.faites('ip', 'route', 'replace', 'default', 'dev', 'rmnet0', 'metric', '700'),
            'double pile : IPv4 comme avant, plus fe80::identifiant/64 pose apres la levee du lien')
    verifie(b.ip.faites('resolvectl', 'dns', 'rmnet0', '212.27.40.240', '212.27.40.241', '2001:db8::53', '2001:db8::54')
            and b.status_lu().get('data_v6') == '1' and b.status_lu().get('data') == '1',
            'double pile : DNS IPv4 et IPv6 donnes a systemd-resolved, data_v6=1')
    b.sans_identite('double pile')
    b.ip.cmds = []
    b.commande('data off' + NL)
    b.tourne(0.4, lambda: any('contexte arrete' in l for l in b.lignes))
    verifie(b.ip.faites('sysctl', '-qw', 'net.ipv6.conf.rmnet0.disable_ipv6=1')
            and b.ip.faites('ip', 'addr', 'flush', 'dev', 'rmnet0') and b.status_lu().get('data_v6') == '0',
            'double pile : a la coupure, adresses retirees, IPv6 recoupe sur rmnet0, data_v6=0')
    # le réseau ne donne pas d'identifiant (option non activée) : comme en IPv4
    b = Banc(ipv6_on=True)
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    verifie(b.envoyes(0x0d01)[0][3][2] == 6 and b.status_lu().get('data_v6') == '0' and donnees_montees(b)
            and b.ip.faites('sysctl', '-qw', 'net.ipv6.conf.rmnet0.disable_ipv6=1') and not b.ip.faites('ip', '-6')
            and b.ip.faites('resolvectl', 'dns', 'rmnet0', '212.27.40.240', '212.27.40.241')
            and any('pas d IPv6 donnee par le reseau' in l for l in b.lignes),
            'double pile : pas d identifiant IPv6 du reseau, service en IPv4 comme aujourd hui')
    # le modem refuse le type 6 : repli IPv4, jusqu'au prochain démarrage du modem
    b = Banc(v6_id=V6_ID, ipv6_on=True, refus_v6=True)
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(1.0, lambda: donnees_montees(b))
    verifie([x[3][2] for x in b.envoyes(0x0d01)] == [6, 2] and donnees_montees(b)
            and b.status_lu().get('data_v6') == '0'
            and any('IPv4v6 pas abouti, IPv4 seul' in l for l in b.lignes),
            'double pile refusee par le modem : un essai en type 6, puis IPv4, donnees en service')
    b.commande('data off' + NL)
    b.tourne(0.4, lambda: any('contexte arrete' in l for l in b.lignes))
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    verifie([x[3][2] for x in b.envoyes(0x0d01)] == [6, 2, 2], 'double pile refusee : pas reessayee tant que le modem tourne')
    b.modem.coupe()
    b.modem.sc['refus_v6'] = False
    b.tourne(1.5, lambda: b.status_lu().get('data_v6') == '1')
    verifie(b.status_lu().get('data_v6') == '1' and b.envoyes(0x0d01)[-1][3][2] == 6,
            'double pile : reessayee apres un redemarrage du modem')
    # le réseau ne donne que l'IPv6
    b = Banc(v6_id=V6_ID, ipv6_on=True, v6_seul=True)
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    verifie(donnees_montees(b) and not b.ip.faites('ip', 'addr', 'replace') and b.ip.faites('ip', '-6', 'addr', 'replace')
            and not b.ip.faites('ip', 'route', 'replace')
            and b.ip.faites('resolvectl', 'dns', 'rmnet0', '2001:db8::53', '2001:db8::54'),
            'double pile : IPv6 seule donnee, ni adresse ni route IPv4, DNS IPv6')
    # le choix gardé : « NOM TYPE » dans <etat>/apn
    b = Banc(v6_id=V6_ID, ipv6_on=True, apn_garde='free ipv4')
    verifie(zd.type_de_contexte(b.etat, '20815') == ipc.PROTO_IPV4 and zd.candidats_apn(b.etat, '20815') == ['free', 'internet'],
            'apn garde « free ipv4 » : IPv4 force, meme avec le temoin')
    b = Banc(apn_garde='autre ipv4v6')
    verifie(zd.type_de_contexte(b.etat, '20801') == ipc.PROTO_IPV4V6
            and zd.candidats_apn(b.etat, '20801') == ['autre', 'internet']
            and zd.type_de_contexte(b.etat + '-absent', '20801') == ipc.PROTO_IPV4
            and zd.type_de_contexte(b.etat + '-absent', '20815') == ipc.PROTO_IPV4V6,
            'type du contexte : second mot du choix garde, sinon la table (Free : IPv4v6), sinon IPv4')
    for mauvais in ('free ipv6x', 'free ipv4 de trop', 'fr ee\tipv4 x'):
        with open(os.path.join(b.etat, 'apn'), 'w') as f:
            f.write(mauvais + NL)
        if zd.apn_garde(b.etat) != (None, None):
            verifie(False, 'apn garde mal forme accepte : %r' % mauvais)
            break
    else:
        verifie(True, 'apn garde mal forme : ne vaut rien (ni nom ni type)')


def cas_bascule_ipv6():
    """0.6, lot 9 : la bascule « IPv6 actif par défaut chez Free », dans les
    deux sens. Elle reste coupée dans le dépôt (DOUBLE_PILE_PAR_DEFAUT =
    False) jusqu'à la séance V6."""
    NL = chr(10)

    def type_envoye(**sc):
        b = Banc(v6_id=V6_ID, **sc)
        b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
        b.commande('data on' + NL)
        b.tourne(0.5, lambda: donnees_montees(b))
        return b.envoyes(0x0d01)[0][3][2], b.status_lu().get('data_v6')
    verifie(zd.DOUBLE_PILE_PAR_DEFAUT is False, 'bascule IPv6 : coupee dans le depot, jusqu a la seance V6')
    verifie(type_envoye() == (2, '0') and type_envoye(ipv6_on=True) == (6, '1'),
            'bascule coupee : IPv4 par defaut, double pile avec donnees-ipv6.on (comme au lot 3)')
    zd.DOUBLE_PILE_PAR_DEFAUT = True
    try:
        verifie(type_envoye() == (6, '1'), 'bascule faite : double pile par defaut chez Free, sans temoin')
        b = Banc(v6_id=V6_ID)
        open(os.path.join(b.ztos_etc, 'donnees-ipv6.off'), 'w').close()
        b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
        b.commande('data on' + NL)
        b.tourne(0.5, lambda: donnees_montees(b))
        verifie(b.envoyes(0x0d01)[0][3][2] == 2 and b.status_lu().get('data_v6') == '0',
                'bascule faite : donnees-ipv6.off (dans /etc/ztos) coupe la double pile')
        b = Banc(v6_id=V6_ID, refus_v6=True)
        b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
        b.commande('data on' + NL)
        b.tourne(1.0, lambda: donnees_montees(b))
        verifie([x[3][2] for x in b.envoyes(0x0d01)] == [6, 2] and donnees_montees(b),
                'bascule faite : un refus du modem repasse en IPv4 (repli du lot 3), donnees en service')
        verifie(zd.type_de_contexte(b.etat + '-absent', '20801') == ipc.PROTO_IPV4,
                'bascule faite : un autre reseau que Free reste en IPv4')
    finally:
        zd.DOUBLE_PILE_PAR_DEFAUT = False


def cas_compteur():
    """0.6 : compteur de données, côté démon."""
    NL = chr(10)
    b = Banc()
    b.ip.octets = (5000, 700)          # déjà passés avant la mise en service : pas comptés
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    verifie(b.status_lu().get('data_rx') == '0' and b.status_lu().get('data_tx') == '0', 'compteur : 0 au depart')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    b.ip.octets = (5000 + 123456, 700 + 789)
    b.tourne(0.1)
    verifie(b.status_lu().get('data_rx') == '0', 'compteur : pas releve avant le delai (aucun reveil pour lui)')
    b.commande('data off' + NL)
    b.tourne(0.4, lambda: any('contexte arrete' in l for l in b.lignes))
    st = b.status_lu()
    p = os.path.join(b.etat, 'compteur')
    lu = dict(l.split('=') for l in open(p).read().split())
    verifie(st.get('data_rx') == '123456' and st.get('data_tx') == '789' and lu['rx'] == '123456' and lu['tx'] == '789'
            and (os.stat(p).st_mode & 0o777) == 0o600,
            'compteur : releve a la coupure, publie (data_rx, data_tx) et garde dans <etat>/compteur (0600)')
    # hors service, les octets de l'interface ne comptent pas ; le module rechargé repart de zéro
    b.ip.octets = (10, 5)
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    b.ip.octets = (10 + 1000, 5 + 100)
    zd.Reglages.releve_compteur, garde = 0.01, zd.Reglages.releve_compteur
    try:
        b.tourne(0.15, lambda: b.status_lu().get('data_rx') == '124456')
    finally:
        zd.Reglages.releve_compteur = garde
    verifie(b.status_lu().get('data_rx') == '124456' and b.status_lu().get('data_tx') == '889',
            'compteur : releve en service au delai ; seuls les octets passes en service comptent')
    # un démon relancé reprend le cumul
    b3 = Banc()
    with open(os.path.join(b3.etat, 'compteur'), 'w') as f:
        f.write('rx=42\ntx=7\ndepuis=1700000000\n')
    d = [s for s in b3.d.services if isinstance(s, zd.Donnees)][0]
    d.compteur_lu()
    verifie(d.total == [42, 7] and d.depuis == 1700000000, 'compteur : cumul relu au demarrage du demon')
    with open(os.path.join(b3.etat, 'compteur'), 'w') as f:
        f.write('rx=abc\n')
    d.total = [1, 2]
    d.compteur_lu()
    verifie(d.total == [1, 2], 'compteur : fichier illisible, rien de pris')
    # « data zero »
    b.commande('data zero' + NL)
    b.tourne(0.1, lambda: b.status_lu().get('data_rx') == '0')
    verifie(b.status_lu().get('data_rx') == '0' and b.status_lu().get('data_tx') == '0'
            and any('compteur remis a zero' in l for l in b.lignes) and donnees_montees(b),
            'data zero : compteur remis a zero, donnees gardees')
    # sans compteur lisible (interface absente) : rien ne casse
    b4 = Banc()
    b4.lance(0.4, lambda: b4.status_lu().get('registered') == 'home')
    b4.commande('data on' + NL)
    b4.tourne(0.5, lambda: donnees_montees(b4))
    b4.commande('data off' + NL)
    b4.tourne(0.4, lambda: any('contexte arrete' in l for l in b4.lignes))
    verifie(b4.status_lu().get('data_rx') == '0' and not os.path.exists(os.path.join(b4.etat, 'compteur')),
            'compteur : interface sans statistiques, rien compte, rien ecrit')


def cas_choix_donnees():
    """0.5.3.1 : le choix « données mobiles » gardé dans <etat>/donnees et relu
    au démarrage ; donnees.off l'emporte ; sans fichier, rien."""
    NL = chr(10)
    b = Banc()
    lire = lambda: open(os.path.join(b.etat, 'donnees')).read()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    verifie(lire() == 'on' + NL, 'choix des donnees : « on » garde a « data on »')
    b.commande('data off' + NL)
    b.tourne(0.4, lambda: any('contexte arrete' in l for l in b.lignes))
    verifie(lire() == 'off' + NL, 'choix des donnees : « off » garde a « data off »')
    b2 = Banc(choix_donnees='on')
    b2.lance(0.4, lambda: b2.status_lu().get('registered') == 'home')
    b2.tourne(0.6, lambda: donnees_montees(b2))
    st = b2.status_lu()
    verifie(donnees_montees(b2) and st.get('data_on') == '1'
            and any('dernier choix' in l for l in b2.lignes),
            'choix des donnees : « on » relu au demarrage, donnees montees une fois inscrit (home), sans demande')
    b3 = Banc(choix_donnees='off')
    b3.lance(0.4, lambda: b3.status_lu().get('registered') == 'home')
    b3.tourne(0.3)
    verifie(not b3.envoyes(0x0d01) and b3.status_lu().get('data_on') == '0',
            'choix des donnees : « off » relu, rien demande au modem')
    b4 = Banc(choix_donnees='on', donnees_off=True)
    b4.lance(0.4, lambda: b4.status_lu().get('registered') == 'home')
    b4.tourne(0.3)
    verifie(not b4.envoyes(0x0d01) and b4.status_lu().get('data_on') == '0',
            'choix des donnees : donnees.off l emporte sur le choix garde')


def cas_donnees_conditions():
    NL = chr(10)
    # donnees.off dans les données : refus
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    open(os.path.join(b.ztos, 'donnees.off'), 'w').close()
    b.commande('data on' + NL)
    b.tourne(0.2)
    verifie(not b.envoyes(0x0d01) and b.status_lu().get('data_on') == '0'
            and any('donnees.off present, demande refusee' in l for l in b.lignes),
            'donnees.off (/var/lib/ztos) : data on refuse, data_on=0, rien envoye')
    os.unlink(os.path.join(b.ztos, 'donnees.off'))
    b.commande('data on' + NL)
    b.tourne(0.5, lambda: donnees_montees(b))
    open(os.path.join(b.ztos_etc, 'donnees.off'), 'w').close()
    b.tourne(0.5, lambda: b.status_lu().get('data') == '0' and b.status_lu().get('data_on') == '0')
    verifie(b.status_lu().get('data') == '0' and b.status_lu().get('data_on') == '0'
            and [p[0] for p in b.modem.pdp][-1] == 'arret',
            'donnees.off (/etc/ztos) pendant le service : coupure, data_on=0, 0d:04 a 0')
    # pas inscrit : en attente, puis départ à l'inscription « home »
    b2 = Banc(inscription=4)
    b2.lance(0.3, lambda: b2.status_lu().get('registered') == 'denied')
    b2.commande('data on' + NL)
    b2.tourne(0.2)
    verifie(not b2.envoyes(0x0d01) and b2.status_lu().get('data_on') == '1'
            and any('en attente : pas inscrit' in l for l in b2.lignes),
            'pas inscrit : rien envoye, data_on=1, attente dite')
    b2.modem.inscription(3, etat=2, typ=3)
    b2.tourne(0.5, lambda: donnees_montees(b2))
    verifie(donnees_montees(b2) and len(b2.envoyes(0x0d01)) == 1,
            'pas inscrit : inscription home -> contexte, donnees en service')
    # itinérance : coupure, choix gardé ; retour « home » : reprise
    b2.modem.inscription(3, etat=6, typ=3)
    b2.tourne(0.4, lambda: any('contexte arrete' in l for l in b2.lignes))
    st = b2.status_lu()
    verifie(st.get('data') == '0' and st.get('data_on') == '1'
            and any('arret (itinerance)' in l for l in b2.lignes)
            and [p[0] for p in b2.modem.pdp][-1] == 'arret',
            'itinerance : coupure (0d:04 a 0), data_on garde')
    b2.tourne(0.2)
    verifie(len(b2.envoyes(0x0d01)) == 1, 'itinerance : aucun contexte demande')
    b2.modem.inscription(3, etat=2, typ=3)
    b2.tourne(0.5, lambda: donnees_montees(b2))
    verifie(donnees_montees(b2) and len(b2.envoyes(0x0d01)) == 2, 'itinerance finie : donnees reprises')
    # appel en cours (posé par le service des appels, shell 4)
    b3 = Banc()
    b3.lance(0.4, lambda: b3.status_lu().get('registered') == 'home')
    b3.d.etat.appel = 'active'
    b3.commande('data on' + NL)
    b3.tourne(0.2)
    verifie(not b3.envoyes(0x0d01) and any('appel en cours' in l for l in b3.lignes),
            'appel en cours : pas de contexte demande')
    b3.commande('data bof' + NL)
    b3.tourne(0.05)
    verifie(any('argument inconnu' in l for l in b3.lignes), 'data : argument inconnu, rien fait')
    b.sans_identite('donnees (conditions)')
    b2.sans_identite('donnees (itinerance)')


def cas_donnees_echecs():
    NL = chr(10)
    # contexte refusé : reprises espacées ; « data off » les annule
    b = Banc(code_0d01=0x8002)
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.commande('data on' + NL)
    b.tourne(0.4, lambda: len(b.envoyes(0x0d01)) >= 3)
    verifie(len(b.envoyes(0x0d01)) >= 3 and not b.envoyes(0x0d04)
            and any('contexte refuse 0x8002, nouvel essai' in l for l in b.lignes)
            and b.status_lu().get('data_on') == '1' and b.status_lu().get('data') == '0',
            'contexte refuse : pas d activation, reprises espacees')
    b.commande('data off' + NL)
    b.tourne(0.05)
    n = len(b.envoyes(0x0d01))
    b.tourne(0.3)
    verifie(len(b.envoyes(0x0d01)) == n and any('reprise annulee' in l for l in b.lignes),
            'contexte refuse : data off annule les reprises')
    # refus du réseau (0d:10 état 3, cause)
    b2 = Banc(cause_refus=0x21)
    b2.lance(0.4, lambda: b2.status_lu().get('registered') == 'home')
    b2.commande('data on' + NL)
    b2.tourne(0.2, lambda: any('refuse par le reseau, cause 0x21' in l for l in b2.lignes))
    verifie(any('refuse par le reseau, cause 0x21' in l for l in b2.lignes) and not donnees_montees(b2)
            and not b2.ip.faites('ip', 'addr', 'replace'),
            'refus du reseau : dit avec la cause, rien pose')
    # modem muet : délai
    b3 = Banc(muet=True)
    b3.lance(0.4, lambda: b3.status_lu().get('registered') == 'home')
    b3.commande('data on' + NL)
    b3.tourne(zd.Reglages.attente_donnees * 2, lambda: any('pas de reponse' in l for l in b3.lignes))
    verifie(any('pas de reponse du modem' in l for l in b3.lignes), 'modem muet : abandon au bout du delai, reprise')
    b3.commande('data off' + NL)
    # adresse refusée par le noyau : le contexte est arrêté
    b4 = Banc()
    b4.ip.refus = {'ip addr'}
    b4.lance(0.4, lambda: b4.status_lu().get('registered') == 'home')
    b4.commande('data on' + NL)
    b4.tourne(0.3, lambda: any('rmnet0 pas monte' in l for l in b4.lignes))
    verifie(any('rmnet0 pas monte' in l for l in b4.lignes) and not donnees_montees(b4)
            and [p[0] for p in b4.modem.pdp][:3] == ['def', 'act', 'arret']
            and b4.ip.faites('ip', 'link', 'set', 'rmnet0', 'down'),
            'adresse refusee : 0d:04 a 0, rmnet0 baisse, reprise')
    b4.commande('data off' + NL)
    # 0d:10 actif avant 0d:09
    b5 = Banc(etat_avant_adresse=True)
    b5.lance(0.4, lambda: b5.status_lu().get('registered') == 'home')
    b5.commande('data on' + NL)
    b5.tourne(0.4, lambda: donnees_montees(b5))
    verifie(donnees_montees(b5), '0d:10 actif avant l adresse : en service a l arrivee de 0d:09')
    # le réseau coupe : tout retiré, reprise
    b5.ip.cmds = []
    b5.modem.envoie(0x0d, 0x10, 3, bytes([1, 0, 0x24]))
    b5.tourne(0.1, lambda: not donnees_montees(b5))
    verifie(not donnees_montees(b5) and b5.ip.faites('ip', 'addr', 'flush', 'dev', 'rmnet0')
            and any('coupe par le reseau, cause 0x24' in l for l in b5.lignes),
            'coupure du reseau : adresse et route retirees, data=0')
    b5.tourne(0.5, lambda: donnees_montees(b5))
    verifie(donnees_montees(b5) and len(b5.envoyes(0x0d01)) == 2, 'coupure du reseau : reprise, de nouveau en service')
    # nouvelle adresse donnée par le réseau
    cfg = bytearray(154)
    cfg[0] = 1
    cfg[3:7] = bytes([10, 64, 8, 1])
    struct.pack_into('<H', cfg, 152, 1500)
    b5.ip.cmds = []
    b5.modem.envoie(0x0d, 0x09, 3, bytes(cfg))
    b5.tourne(0.1, lambda: b5.ip.faites('ip', 'addr', 'replace'))
    verifie(b5.ip.faites('ip', 'addr', 'flush', 'dev', 'rmnet0')
            and b5.ip.faites('ip', 'addr', 'replace', '10.64.8.1/32', 'dev', 'rmnet0')
            and not b5.ip.faites('resolvectl', 'dns') and donnees_montees(b5),
            'nouvelle adresse : l ancienne retiree, la nouvelle posee (sans DNS : aucun donne)')
    # modem perdu : tout retiré ; après le redémarrage, choix gardé, reprise à l'inscription
    b5.ip.cmds = []
    b5.modem.coupe()
    b5.tourne(0.05, lambda: b5.status_lu().get('modem') == 'redemarrage')
    verifie(b5.status_lu().get('data') == '0' and b5.status_lu().get('data_on') == '1'
            and b5.ip.faites('ip', 'link', 'set', 'rmnet0', 'down'),
            'modem perdu : rmnet0 baisse, data=0, choix garde')
    b5.tourne(0.8, lambda: donnees_montees(b5))
    verifie(donnees_montees(b5), 'modem redemarre : donnees reprises a l inscription')
    # arrêt sans réponse du modem : délai, puis « arrete »
    b6 = Banc(arret_muet=True)
    b6.lance(0.4, lambda: b6.status_lu().get('registered') == 'home')
    b6.commande('data on' + NL)
    b6.tourne(0.4, lambda: donnees_montees(b6))
    b6.commande('data off' + NL)
    b6.tourne(0.5, lambda: any('contexte arrete' in l for l in b6.lignes))
    verifie(any('contexte arrete' in l for l in b6.lignes) and b6.status_lu().get('data') == '0',
            'arret sans 0d:10 : data=0 tout de suite, arrete au bout du delai')
    for x in (b, b2, b4, b5):
        x.sans_identite('donnees (echecs)')


def cas_refus():
    # refusé sans APN : le modem attend l'APN (« free ») ; il se pose sur
    # Orange (20801) en attendant
    b0 = Banc(inscription=4, act=0x03, servant=b'20801')
    b0.lance(0.6, lambda: b0.modem.apn and b0.status_lu().get('registered') == 'denied')
    st = b0.status_lu()
    verifie(st.get('registered') == 'denied' and st.get('operator') == 'Free',
            'inscription refusee : l operateur de la carte (Free) en attendant, jamais le reseau servant (Orange)')
    b0.sans_identite('refus, operateur')
    b = Banc(inscription=4, act=0x03, inscrit_apres_apn=True)
    b.lance(0.05)
    st = b.status_lu()
    verifie(any(l.endswith('inscription donnees : denied 3G act 0x03') for l in b.lignes),
            'inscription refusee : code d acces radio au journal (denied 3G act 0x03)')
    b.tourne(1.0, lambda: b.status_lu().get('registered') == 'home')
    verifie(b.modem.apn[:1] == ['free'] and any(l == 'apn d attache free des la carte lue' for l in b.lignes),
            'inscription refusee : APN d attache « free » pour 20815, des la carte lue (sans attente)')
    apn = b.envoyes(0x0d14)
    verifie(apn and len(apn[0][3]) == 194 and apn[0][3][:3] == b'\x01\x01\x06',
            'inscription refusee : message 0d:14 de 194 octets, IPv4v6')
    st = b.status_lu()
    verifie(st.get('registered') == 'home' and st.get('tech') == '4G', 'inscription refusee : inscrit apres l APN')
    n = len(b.modem.apn)
    b.tourne(zd.Reglages.attente_apn * 2)
    verifie(len(b.modem.apn) == n, 'inscription refusee : plus d APN une fois inscrit')
    # sans réponse du réseau : candidats suivants, puis fin
    b2 = Banc(inscription=4)
    with open(os.path.join(b2.etat, 'apn'), 'w') as f:
        f.write('monapn\n')
    b2.lance(1.2, lambda: len(b2.modem.apn) >= 3)
    b2.tourne(zd.Reglages.attente_apn * 2)
    verifie(b2.modem.apn == ['monapn', 'free', 'internet'], 'inscription refusee : candidats dans l ordre, puis arret')
    b.sans_identite('inscription refusee')


def cas_signal():
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.tourne(0.05)
    n803 = len(b.envoyes(0x0803))
    b.modem.signal(70, 130)
    b.tourne(0.1, lambda: b.status_lu().get('bars') == '0')
    verifie(b.status_lu().get('bars') == '0', 'signal : -130 dBm -> 0 barre')
    b.modem.signal(60, 77)
    b.tourne(0.1, lambda: b.status_lu().get('bars') == '5')
    verifie(b.status_lu().get('bars') == '5', 'signal : -77 dBm -> 5 barres')
    b.modem.inscription(1, etat=3, typ=3)
    b.tourne(0.1, lambda: b.status_lu().get('registered') == 'searching')
    st = b.status_lu()
    verifie(st.get('registered') == 'searching' and st.get('bars') == '0' and st.get('tech') == '',
            'signal perdu : registered=searching, 0 barre, pas de technologie')
    b.modem.inscription(1, etat=2, typ=3)
    b.tourne(0.1, lambda: b.status_lu().get('registered') == 'home')
    verifie(b.status_lu().get('registered') == 'home' and b.status_lu().get('bars') == '5',
            'signal revenu : inscrit, barres rendues')
    verifie(len(b.envoyes(0x0803)) == n803 + 1, 'signal : reseau servant redemande seulement au changement')
    b.sans_identite('signal')


def cas_redemarrage():
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.modem.coupe()
    b.tourne(0.05, lambda: b.status_lu().get('modem') == 'redemarrage')
    st = b.status_lu()
    verifie(st.get('modem') == 'redemarrage' and st.get('registered') == 'none' and st.get('bars') == '0',
            'modem perdu : modem=redemarrage, plus inscrit')
    b.tourne(0.6, lambda: b.status_lu().get('registered') == 'home')
    verifie(b.status_lu().get('modem') == 'en ligne' and b.status_lu().get('registered') == 'home',
            'modem perdu : redemarre et de nouveau inscrit')
    verifie(b.d.mesures.c['demarrages_modem'] == 2, 'modem perdu : deux demarrages comptes')
    # échecs : poignée de main fausse, jusqu'à la panne, puis plus rien
    b2 = Banc(poignee=(0xdead, 0))
    b2.lance(1.0, lambda: b2.status_lu().get('modem') == 'panne')
    verifie(b2.status_lu().get('modem') == 'panne' and b2.status_lu().get('modem_cause') == 'demarrage'
            and b2.d.mesures.c['echecs_demarrage'] == zd.Reglages.reprises_max + 1,
            'echecs de demarrage : reprises bornees, puis modem=panne, modem_cause=demarrage')
    # 0.6 (ligne 2.6) : plus jamais d'arrêt. En panne, un essai toutes les
    # Reglages.reprise_panne ; la panne reste affichée pendant l'essai
    n = b2.d.mesures.c['demarrages_modem']
    vus = set()
    b2.tourne(zd.Reglages.reprise_panne * 3.5, lambda: vus.add(b2.status_lu().get('modem')))
    verifie(b2.d.mesures.c['demarrages_modem'] >= n + 2 and vus == {'panne'} and 'reprise' in b2.d.minuteries
            and sum('modem en panne' in l for l in b2.lignes) == 1,
            'panne : un nouvel essai a chaque delai, modem=panne tout du long, dit une fois au journal')
    b2.modem.sc['poignee'] = (0xa00d, 0xaf00)       # le modem répond de nouveau
    b2.tourne(1.0, lambda: b2.status_lu().get('registered') == 'home')
    st = b2.status_lu()
    verifie(st.get('modem') == 'en ligne' and st.get('modem_cause') == '' and st.get('registered') == 'home'
            and 'modem-tenu' in b2.d.minuteries, 'panne : le modem revient, en ligne, cause retiree, inscrit')
    # revue du shell 14, R3 : les échecs ne repartent de 0 que quand le modem a tenu
    verifie(b2.d.echecs > 0, 'panne : compteur d echecs garde tant que le modem n a pas tenu (R3)')
    b2.d.minuteries.pop('modem-tenu')[1]()
    verifie(b2.d.echecs == 0, 'panne : modem tenu (Reglages.modem_tenu) -> compteur d echecs a zero')
    b2.modem.coupe()
    b2.tourne(0.05, lambda: b2.status_lu().get('modem') == 'redemarrage')
    verifie(b2.status_lu().get('modem_cause') == 'perdu', 'modem perdu : modem_cause=perdu pendant le redemarrage')
    # modem qui ne passe jamais en ligne
    b3 = Banc(statut=boot.DEMARRAGE)
    b3.lance(0.1)
    verifie(any('pas en ligne' in l for l in b3.lignes) and b3.d.fd_ipc is None,
            'modem pas en ligne : canaux non ouverts, reprise prevue')
    b.sans_identite('redemarrage')


def cas_jamais_failed():
    """0.6, ligne 2.6 : zmodemd ne finit plus en « failed »."""
    # une erreur à nous pendant un tour : dite sans son message, modem repris
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    signal_ = [s for s in b.d.services if isinstance(s, zd.Signal)][0]
    vrai = signal_.message

    def casse(m):
        if m.commande == ipc.DISP_RSSI_INFO:
            signal_.message = vrai
            raise ValueError('secret %s' % IMSI)
        vrai(m)
    signal_.message = casse
    b.modem.signal(60, 85)
    fin = time.monotonic() + 1.0
    vivant = True
    while time.monotonic() < fin and b.status_lu().get('modem_cause') != 'interne':
        vivant = b.d.tour_garde(0.005) and vivant
        b.modem.pompe()
    verifie(vivant and any(l.startswith('modem perdu : erreur interne (ValueError, test-zmodemd.py:')
                              for l in b.lignes)
            and b.status_lu().get('modem') == 'redemarrage' and b.status_lu().get('modem_cause') == 'interne',
            'erreur interne : dite (type, fichier, ligne), modem=redemarrage, modem_cause=interne, le demon tourne')
    b.sans_identite('erreur interne')
    verifie(not any('secret' in l for l in b.lignes), 'erreur interne : jamais le message de l erreur')
    b.tourne(1.0, lambda: b.status_lu().get('registered') == 'home')
    verifie(b.status_lu().get('modem') == 'en ligne' and b.status_lu().get('modem_cause') == '',
            'erreur interne : le modem est repris, de nouveau en ligne')
    # une erreur à nous au démarrage du modem : même traitement
    b = Banc()
    b.mat.ouvre_canaux = lambda: (_ for _ in ()).throw(KeyError('x'))
    b.lance(0.05)
    verifie(any(l.startswith('demarrage : erreur interne (KeyError, ') for l in b.lignes)
            and 'reprise' in b.d.minuteries and b.status_lu().get('modem_cause') == 'interne',
            'erreur interne au demarrage : dite, reprise prevue')
    # tourne() rend 0 à l'arrêt demandé, même en panne
    b = Banc(poignee=(0xdead, 0))
    b.lance(1.0, lambda: b.status_lu().get('modem') == 'panne')
    b.d.arret = True
    b.d.minuteries.clear()
    verifie(b.d.tourne(0.01) == 0, 'arret demande en panne : code 0 (pas « failed »)')
    # l'état d'un arrêt franc (« zmodemd.py panne CAUSE », le lanceur)
    r = tempfile.mkdtemp(prefix='zmodemd-panne-')
    st = os.path.join(r, 'run', 'ztoscorenetworking', 'status')
    dit = []
    verifie(zd.publie_panne(st, 'nv', dit.append, prevenir=lambda: dit.append('prevenu')),
            'panne du lanceur : etat publie')
    with open(st) as f:
        lu = dict(l.split('=', 1) for l in f.read().splitlines())
    verifie(lu.get('modem') == 'panne' and lu.get('modem_cause') == 'nv' and lu.get('sim') == 'inconnu'
            and lu.get('call') == 'idle' and 'prevenu' in dit,
            'panne du lanceur : modem=panne, modem_cause=nv, le reste vide, ztMETRO prevenu')
    zd.publie_panne(st, 'n importe quoi\nmodem=en ligne', dit.append, prevenir=lambda: None)
    with open(st) as f:
        t = f.read()
    verifie('modem_cause=lanceur\n' in t and t.count('modem=') == 1,
            'panne du lanceur : une cause hors liste devient « lanceur », rien d injecte dans l etat')
    # main : « panne » ne passe jamais par-dessus l'état d'un démon en marche
    run = os.path.join(r, 'run', 'zmodemd')
    p = zd.Proprietaire(run, proc=os.path.join(r, 'proc-vide'))
    os.makedirs(p.proc)
    p.prend()
    avant = open(st).read()
    code = en_enfant(lambda: zd.main(['panne', 'module', '--run', run, '--status', st]))
    verifie(code == 1 and open(st).read() == avant, 'panne : refusee quand un zmodemd tient le verrou, etat laisse')
    os.close(p.fd)
    code = en_enfant(lambda: zd.main(['panne', 'module', '--run', run, '--status', st]))
    verifie(code == 0 and 'modem_cause=module\n' in open(st).read(), 'panne : sans demon, etat ecrit, code 0')
    verifie(zd.ARRET_FRANC == 3, 'arret franc : code 3 (celui du lanceur et de l unite)')


def en_enfant(action):
    """Le code de sortie de l'action, dans un processus à part (un verrou
    flock tenu par ce processus-ci ne s'y voit que d'un autre)."""
    pid = os.fork()
    if pid == 0:
        try:
            sys.stdout = open(os.devnull, 'w')
            os._exit(action())
        except BaseException:
            os._exit(99)
    return os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])


def cas_tiroir():
    """2026-12-13, relevé de x13alx sur la 0.5.2.3 (13 h 10) : code PIN accepté,
    puis 05:01 NOTI 8200 et 8300, SMS 04:07 et 04:0c, carnet 06:05, puis
    ouverture de simdetetct_count.dat 4 s après le code : le modem était
    redémarré. Seul 0x80 qui dure après une carte prête redémarre."""
    nom = b'simdetetct_count.dat\0'
    attente = zd.Reglages.attente_carte * 3
    b = Banc(pin=(0x03, 0x01), inscription=4)
    b.lance(0.4, lambda: b.status_lu().get('sim') == 'pin')
    b.tape_pin('pin 2580\n')
    b.tourne(0.3, lambda: b.status_lu().get('sim') == 'ready')
    b.modem.inscription(3, etat=7, act=0x21, typ=3)          # limited, 4G (act 0x21)
    b.modem.envoie(0x05, 0x01, 3, b'\x82\x00')               # carte initialisée
    b.modem.envoie(0x05, 0x01, 3, b'\x83\x00')               # carnet prêt
    b.modem.envoie(0x04, 0x07, 3, b'\x00\x00')
    b.modem.envoie(0x04, 0x0c, 3, b'\x00\x00')
    b.modem.envoie(0x06, 0x05, 3, b'\x01')
    b.modem.demande_rfs(0x11, 3, struct.pack('<II', os.O_RDWR | os.O_CREAT, len(nom)) + nom)
    b.tourne(attente)
    verifie(b.d.mesures.c['demarrages_modem'] == 1 and b.status_lu().get('sim') == 'ready'
            and 'carte-changee' not in b.d.minuteries,
            'tiroir : sequence du releve (0000, 8200, 8300, SMS, PB, simdetetct) sans redemarrage')
    verifie(any('fichier de detection' in l for l in b.lignes),
            'tiroir : ouverture de simdetetct_count.dat dite, rien fait')
    # 0x80 bref, puis la carte revient avant le délai : pas de redémarrage
    b.modem.envoie(0x05, 0x01, 3, b'\x80\x00')
    b.tourne(zd.Reglages.attente_carte / 3)
    b.modem.envoie(0x05, 0x01, 3, b'\x00\x00')
    b.tourne(attente)
    verifie(b.d.mesures.c['demarrages_modem'] == 1 and any('pas de redemarrage' in l for l in b.lignes),
            'tiroir : 0x80 bref puis carte revenue, pas de redemarrage')
    # 0x80 qui dure : redémarrage, une seule fois
    b.modem.envoie(0x05, 0x01, 3, b'\x80\x00')
    b.tourne(attente, lambda: b.d.mesures.c['demarrages_modem'] == 2)
    b.tourne(attente)
    verifie(b.d.mesures.c['demarrages_modem'] == 2,
            'tiroir : 0x80 qui dure apres une carte prete, modem redemarre une fois')
    # 0x80 qui dure, mais inscription en recherche : reporté tant qu'elle dure
    b3 = Banc()
    b3.lance(0.4, lambda: b3.status_lu().get('registered') == 'home')
    b3.modem.sc['inscription'] = 3          # le faux modem répond « recherche » aux questions
    b3.modem.inscription(3, typ=3)
    b3.modem.inscription(2, typ=3)
    b3.modem.envoie(0x05, 0x01, 3, b'\x80\x00')
    b3.tourne(attente)
    verifie(b3.d.mesures.c['demarrages_modem'] == 1 and 'carte-changee' in b3.d.minuteries
            and any('reporte' in l for l in b3.lignes),
            'tiroir : inscription en recherche, redemarrage reporte')
    b3.modem.sc['inscription'] = 4
    b3.modem.inscription(3, typ=3)
    b3.modem.inscription(2, typ=3)
    b3.tourne(attente, lambda: b3.d.mesures.c['demarrages_modem'] == 2)
    verifie(b3.d.mesures.c['demarrages_modem'] == 2, 'tiroir : recherche finie, carte toujours absente, redemarre')
    # pas de carte dès le départ : jamais de redémarrage
    b2 = Banc(pin=(0x80, 0x00), inscription=4, act=0x03)
    b2.lance(0.3, lambda: b2.status_lu().get('sim') == 'absent')
    b2.tourne(attente)
    verifie(b2.d.mesures.c['demarrages_modem'] == 1, 'tiroir : pas de carte des le depart, pas de redemarrage')


def cas_proprietaire():
    r = tempfile.mkdtemp(prefix='zmodemd-p-')
    proc = os.path.join(r, 'proc')
    os.makedirs(os.path.join(proc, '42'))
    with open(os.path.join(proc, '42', 'comm'), 'w') as f:
        f.write('cbd\n')
    p = zd.Proprietaire(os.path.join(r, 'run'), proc)
    try:
        p.prend()
        verifie(False, 'proprietaire : refus si cbd tourne')
    except OSError as e:
        verifie('cbd' in str(e), 'proprietaire : refus si cbd tourne')
    os.unlink(os.path.join(proc, '42', 'comm'))
    p1 = zd.Proprietaire(os.path.join(r, 'run2'), proc)
    p1.prend()
    p2 = zd.Proprietaire(os.path.join(r, 'run2'), proc)
    try:
        p2.prend()
        verifie(False, 'proprietaire : un seul zmodemd')
    except OSError:
        verifie(True, 'proprietaire : un seul zmodemd')


def cas_nv():
    r = tempfile.mkdtemp(prefix='zmodemd-nv-')
    lignes = []
    nv = fausse_nv(r)
    trav = os.path.join(r, 'nv', 'nv_data.bin')
    n = znv.Nv(r, TAILLE_NV, lignes.append)
    verifie(n.prepare() == nv and os.path.exists(trav), 'nv : premiere copie de travail depuis l origine')
    verifie(oct(os.stat(os.path.join(r, 'nv')).st_mode & 0o777) == '0o700'
            and oct(os.stat(trav).st_mode & 0o777) == '0o600', 'nv : dossier 0700, fichiers 0600')
    with open(trav, 'r+b') as f:
        f.write(b'abime')
    n = znv.Nv(r, TAILLE_NV, lignes.append)
    verifie(n.prepare() == nv and os.path.exists(trav + '.abimee'),
            'nv : copie de travail abimee remplacee, gardee en .abimee')
    with open(os.path.join(r, 'nv', 'origine.bin'), 'r+b') as f:
        f.write(b'abime')
    os.unlink(trav + '.md5')
    try:
        znv.Nv(r, TAILLE_NV, lignes.append).prepare()
        verifie(False, 'nv : origine abimee, rien n est remplace')
    except OSError:
        verifie(True, 'nv : origine abimee, rien n est remplace')
    r2 = tempfile.mkdtemp(prefix='zmodemd-nv2-')
    try:
        znv.Nv(r2, TAILLE_NV, lignes.append).prepare()
        verifie(False, 'nv : sans copie d origine, refus')
    except OSError as e:
        verifie('copie-nv' in str(e), 'nv : sans copie d origine, refus (dit quoi faire)')
    # mauvaise taille annoncée par la TOC : le démarrage refuse
    b = Banc()
    b.d.prepare_nv()
    try:
        boot.demarre(b.mat, b.radio, b.nv[:100], b.lignes.append)
        verifie(False, 'nv : taille differente de la TOC refusee')
    except boot.ErreurDemarrage:
        verifie('ouvre' not in b.mat.appels, 'nv : taille differente de la TOC refusee avant tout ioctl')


def cas_partitions():
    r = tempfile.mkdtemp(prefix='zmodemd-sys-')

    def part(b, nom, taille, ro):
        d = os.path.join(r, b)
        os.makedirs(d)
        for f, v in (('uevent', 'MAJOR=8\nDEVNAME=%s\nPARTNAME=%s\n' % (b, nom)),
                     ('size', '%d\n' % (taille // 512)), ('ro', '%d\n' % ro)):
            with open(os.path.join(d, f), 'w') as fh:
                fh.write(v)
    part('sda5', 'radio', boot.TAILLE_RADIO, 1)
    part('sda6', 'efs', znv.TAILLE_EFS, 0)
    part('sda7', 'radiox', boot.TAILLE_RADIO, 1)
    verifie(znv.cherche_partition('radio', boot.TAILLE_RADIO, r, '/dev') == '/dev/sda5',
            'partitions : radio trouvee par son nom exact')
    for nom, taille, quoi in (('efs', znv.TAILLE_EFS, 'pas en lecture seule'),
                              ('radio', 1234, 'mauvaise taille'), ('absente', 1, 'absente')):
        try:
            znv.cherche_partition(nom, taille, r, '/dev')
            verifie(False, 'partitions : %s refusee' % quoi)
        except OSError:
            verifie(True, 'partitions : %s refusee' % quoi)
    part('sda9', 'radio', boot.TAILLE_RADIO, 1)
    try:
        znv.cherche_partition('radio', boot.TAILLE_RADIO, r, '/dev')
        verifie(False, 'partitions : nom en double refuse')
    except OSError:
        verifie(True, 'partitions : nom en double refuse')


def cas_messages():
    verifie(ipc.lit_etat_pin(b'\x80\x00')[0] == 'absent' and ipc.lit_etat_pin(b'\x03\x05')[0] == 'bloquee',
            'messages : etats de la carte')
    verifie(ipc.plmn_de_l_imsi(FauxModem({}).fichier_sim(0x6f07), 2) == '20815'
            and ipc.plmn_de_l_imsi(FauxModem({}).fichier_sim(0x6f07), 3) == '208150',
            'messages : MCC+MNC de l IMSI (2 ou 3 chiffres), rien de plus')
    m = ipc.Message(0x0a, 0x02, 2, b'\x08' + IMSI.encode())
    verifie(IMSI not in m.decrit() and '<16 octets>' in m.decrit(), 'messages : contenu prive jamais decrit')
    try:
        ipc.apn_d_attache('mauvais apn')
        verifie(False, 'messages : APN invalide refuse')
    except ValueError:
        verifie(True, 'messages : APN invalide refuse')
    for t in (b'\x01', b'\x07\x00\x00\x00\x01\x00', b'\xff\xff\x01\x00\x00\x00\x00'):
        try:
            ipc.lit_fmt(t)
            verifie(False, 'messages : trame incoherente ecartee')
        except ValueError:
            verifie(True, 'messages : trame incoherente ecartee')
    lu, ecrit = os.pipe()
    mat = boot.Materiel()
    mat.fd = lu
    try:
        mat.lit_mot(0.05)
        verifie(False, 'materiel : poignee de main sans reponse, delai')
    except boot.ErreurDemarrage:
        verifie(True, 'materiel : poignee de main sans reponse, delai')
    os.write(ecrit, struct.pack('<I', 0xa00d))
    verifie(mat.lit_mot(0.05) == 0xa00d, 'materiel : poignee de main lue')
    os.close(lu)
    os.close(ecrit)
    a = ipc.AssembleurRfs()
    t = struct.pack('<IBB', 10, 3, 1) + b'abcd'
    verifie(a.ajoute(t[:4]) == [] and a.ajoute(t[4:] + t) == [(3, 1, b'abcd')] * 2,
            'messages : RFS reassemble par morceaux')


NUMERO = '0612345678'   # faux, et ne doit sortir que dans le fichier d'état


def cas_ecran_d_appel():
    """2026-12-13, lot « appel entrant », A2 : l'écran d'appel de ztMETRO
    s'ouvre à partir de l'état publié (ztoscorenetworkingd.c l.956-961)."""
    b = Banc()
    b.lance(0.5, lambda: b.status_lu().get('registered') == 'home')
    s = b.status_lu()
    verifie(s.get('call') == 'idle' and s.get('call_number') == '' and s.get('call_result') == '',
            'appel : au repos, call=idle, ni numero ni resultat')
    verifie(b.dits == [], 'appel : au repos, rien dit au shell')
    p0 = b.prevenu
    b.d.etat.appel, b.d.etat.numero = 'incoming', NUMERO
    b.d.etat.publie()
    s = b.status_lu()
    verifie(s.get('call') == 'incoming' and s.get('call_number') == NUMERO,
            'appel entrant : call=incoming et le numero dans l etat')
    verifie(b.dits == [b'screen on\ncall_screen\n'],
            'appel entrant : « screen on » puis « call_screen », en une ecriture')
    verifie(b.prevenu == p0 + 1, 'appel entrant : « modem » aussi (l etat a change)')
    # l'ordre : l'état est déjà écrit quand le shell lance ztphone --call-screen
    vu = []
    b.d.etat.dire = lambda *l: vu.append(b.status_lu().get('call'))
    b.d.etat.appel_dit = 'idle'
    b.d.etat.publie_texte = None
    b.d.etat.publie()
    verifie(vu == ['incoming'], 'appel entrant : l etat est ecrit avant « call_screen »')
    b.d.etat.dire = lambda *l: b.dits.append(b''.join(l))
    n = len(b.dits)
    b.d.etat.barres = 2
    b.d.etat.publie()
    verifie(len(b.dits) == n, 'appel entrant : une autre valeur change, l ecran n est pas rouvert')
    b.d.etat.appel = 'active'
    b.d.etat.publie()
    verifie(len(b.dits) == n and b.status_lu().get('call') == 'active',
            'appel decroche : rien de plus au shell, call=active')
    b.d.etat.appel, b.d.etat.resultat = 'idle', 'ended'
    b.d.etat.publie()
    s = b.status_lu()
    verifie(b.dits[-1] == b'call_screen end\n', 'fin d appel : « call_screen end »')
    verifie(s.get('call') == 'idle' and s.get('call_number') == '' and s.get('call_result') == 'ended',
            'fin d appel : call=idle, numero efface de l etat, call_result=ended')
    # un appel sortant ne rouvre pas l'écran (ztphone est déjà devant)
    n = len(b.dits)
    b.d.etat.appel, b.d.etat.numero = 'dialing', NUMERO
    b.d.etat.publie()
    verifie(len(b.dits) == n, 'appel sortant : l ecran d appel n est pas demande par le demon')
    # modem perdu pendant un appel entrant : l'écran se referme
    b.d.etat.appel = 'incoming'
    b.d.etat.publie()
    n = len(b.dits)
    b.d.modem_perdu('essai')
    b.d.etat.publie()
    verifie(b.dits[n:] == [b'call_screen end\n'] and b.status_lu().get('call') == 'idle',
            'modem perdu pendant l appel : call=idle et « call_screen end »')
    # le numéro : jamais au journal ni au shell ; caractères composables seulement
    verifie(not any(NUMERO in l for l in b.lignes), 'appel : le numero n est jamais au journal')
    verifie(not any(NUMERO.encode() in d for d in b.dits), 'appel : le numero n est jamais dit au shell')
    verifie(zd.numero_publiable('06 12\n34=56\x00') == '06123456'
            and zd.numero_publiable('+33612345678') == '+33612345678'
            and zd.numero_publiable('*#06#') == '*#06#'
            and len(zd.numero_publiable('1' * 80)) == 31 and zd.numero_publiable(None) == '',
            'appel : numero publiable (chiffres, +, *, # ; 31 au plus ; ni fin de ligne ni =)')
    b.d.etat.appel, b.d.etat.numero = 'incoming', '06\ncall=active'
    b.d.etat.publie()
    s = b.status_lu()
    verifie(s.get('call') == 'incoming' and s.get('call_number') == '06',
            'appel : un numero avec une fin de ligne ne change pas l etat publie')
    b.d.etat.appel = 'inconnu'
    b.d.etat.publie()
    verifie(b.status_lu().get('call') == 'idle', 'appel : un etat inconnu se publie « idle »')
    b.sans_identite('appel')


ENTRANT = (0x02, 0x02, 3, bytes([0, 1, 1, 0]))     # call.h ipc_call_incoming_data : voix, id 1


def statut_appel(statut, cause):
    return (0x02, 0x05, 3, bytes([0, 1, 1, statut, 0, cause]))   # ipc_call_status_data


def banc_d_appel(**sc):
    b = Banc(**sc)
    b.lance(0.5, lambda: b.status_lu().get('registered') == 'home')
    return b


def sonne(b, numero=NUMERO, statut=5):
    b.modem.sc['appels'] = [(statut, numero)]
    b.modem.envoie(*ENTRANT)
    return b.tourne(0.5, lambda: b.status_lu().get('call') == 'incoming'
                    and b.status_lu().get('call_number') == numero)


def lignes_appels(b):
    try:
        with open(b.appels_log, encoding='utf-8') as f:
            return [l.rstrip('\n').split('\t') for l in f]
    except FileNotFoundError:
        return []


def cas_historique_appels():
    """0.5.3.1, accord de x13alx : l'historique des appels au format de
    comm/comm.h (calls_load) : type, heure Unix, numéro, durée ; « in »
    répondu avec sa durée, « missed » jamais répondu ; le numéro jamais au
    journal. Faux modem, faux numéro."""
    b = banc_d_appel()
    sonne(b)
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.commande('answer\n')
    b.tourne(0.5, lambda: b.status_lu().get('call') == 'active')
    b.tourne(1.1)
    b.commande('hangup\n')
    b.tourne(0.1)
    l = lignes_appels(b)
    verifie(len(l) == 1 and l[0][0] == 'in' and abs(int(l[0][1]) - time.time()) < 5
            and l[0][2] == NUMERO and l[0][3] == '1',
            'historique : appel repondu puis raccroche -> « in », heure, numero, 1 s')
    # manqué : l'appelant raccroche pendant la sonnerie
    b.modem.sc['appels'] = []
    b.tourne(0.4, lambda: 'appel lache par le modem' in b.lignes)
    sonne(b)
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x05))
    b.tourne(0.3, lambda: len(lignes_appels(b)) >= 2)
    l = lignes_appels(b)
    verifie(len(l) == 2 and l[1][0] == 'missed' and l[1][2] == NUMERO and l[1][3] == '0',
            'historique : appel jamais repondu -> « missed », duree 0')
    s = os.stat(b.appels_log)
    verifie((s.st_mode & 0o777) == 0o640 and s.st_gid == b.gid_session,
            'historique : 0640, groupe de la session (Telephone le lit)')
    verifie(not any(NUMERO in x for x in b.lignes) and any(x == 'appel : historique, in, 1 s' for x in b.lignes),
            'historique : le numero jamais au journal, la ligne dite sans lui')
    b.sans_identite('historique')
    # numéro masqué : pas de ligne
    b = banc_d_appel()
    sonne(b, numero='')
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x05))
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
    l = lignes_appels(b)
    verifie(len(l) == 1 and l[0][0] == 'missed' and l[0][2] == '' and l[0][4] == 'ended'
            and any('numero masque' in x for x in b.lignes),
            'historique : appel masque -> ligne au numero vide (demande du shell 21), dit')


def cas_appel_entrant():
    """2026-12-13, lot « appel entrant », A1 : 02:02, 02:06, 02:05 ;
    « answer » 02:04 et « hangup » 02:03 par le tube ; le numéro seulement
    dans l'état. Faux modem, faux numéro."""
    b = banc_d_appel()
    verifie(sonne(b), 'appel entrant : 02:02 puis 02:06, call=incoming et le numero dans l etat')
    verifie(b.envoyes(0x0206) and all(r[2] == ipc.GET and r[3] == b'' for r in b.envoyes(0x0206)),
            'appel entrant : liste demandee par 02:06 GET, sans donnees')
    verifie(b.dits[-1:] == [b'screen on\ncall_screen\n'], 'appel entrant : l ecran d appel s ouvre (A2)')
    verifie(not b.envoyes(0x0204) and not b.envoyes(0x0203),
            'appel entrant : ni decroche ni raccroche sans la session')
    # le modem liste l'appel « actif » alors qu'il sonne encore : pas décroché ici
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.tourne(0.2)
    verifie(b.status_lu().get('call') == 'incoming',
            'appel entrant : liste « active » sans « answer » : il sonne encore (beyondx l.983)')
    n = len(b.envoyes(0x0206))
    b.tourne(0.2)
    verifie(len(b.envoyes(0x0206)) > n, 'appel entrant : liste relue pendant l appel')
    b.commande('answer\n')
    verifie(b.tourne(0.5, lambda: b.status_lu().get('call') == 'active'),
            'answer : call=active a la reponse du modem')
    verifie([(r[2], r[3]) for r in b.envoyes(0x0204)] == [(ipc.EXEC, b'')],
            'answer : 02:04 EXEC, sans donnees, une fois')
    b.commande('answer\n')
    b.tourne(0.1)
    verifie(len(b.envoyes(0x0204)) == 1, 'answer : rien de plus pendant un appel actif')
    b.commande('hangup\n')
    b.tourne(0.1)
    s = b.status_lu()
    verifie(s.get('call') == 'idle' and s.get('call_result') == 'ended' and s.get('call_number') == '',
            'hangup : fini ici tout de suite (idle, ended, numero efface)')
    verifie([(r[2], r[3]) for r in b.envoyes(0x0203)] == [(ipc.EXEC, b'')],
            'hangup : 02:03 EXEC, sans donnees')
    verifie(b.dits[-1] == b'call_screen end\n', 'hangup : « call_screen end »')
    # le modem garde l'appel un moment : rien ne change ; puis il le lâche
    b.tourne(0.15)
    verifie(b.status_lu().get('call') == 'idle', 'hangup : le modem liste encore l appel, il reste fini ici')
    b.modem.sc['appels'] = []
    verifie(b.tourne(0.5, lambda: 'appel lache par le modem' in b.lignes),
            'hangup : liste vide, « appel lache par le modem »')
    n = len(b.envoyes(0x0206))
    b.tourne(0.2)
    verifie(len(b.envoyes(0x0206)) == n, 'hangup : plus de releve de la liste apres')
    verifie(not any(NUMERO in l for l in b.lignes), 'appel : le numero n est jamais au journal')
    b.sans_identite('appel entrant')

    # l'appelant raccroche pendant la sonnerie : 02:05 libéré, cause normale
    b = banc_d_appel()
    sonne(b)
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x05))
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'ended' and b.dits[-1] == b'call_screen end\n',
            'appel manque : 02:05 libere (cause normale), idle, ended, ecran referme')
    verifie(not b.envoyes(0x0203), 'appel manque : rien envoye au modem')
    # une sonnerie aussitôt après : la liste dit qu'il n'y a plus d'appel
    b.modem.envoie(*ENTRANT)
    b.tourne(0.15)
    verifie(b.status_lu().get('call') == 'idle',
            'sonnerie juste apres une liberation, liste vide : pas d appel')
    # un vrai nouvel appel, plus tard
    time.sleep(zd.Reglages.sonnerie_apres_liberation)
    verifie(sonne(b, '+33698765432'), 'nouvel appel : de nouveau incoming, autre numero')
    # coupure du réseau : cause inconnue -> drop
    b.commande('answer\n')
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'active')
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x10))
    b.tourne(0.2)
    verifie(b.status_lu().get('call') == 'idle' and b.status_lu().get('call_result') == 'drop',
            'appel coupe par le reseau (cause 0x10) : call_result=drop')

    # refuser : « hangup » pendant la sonnerie, sans « answer »
    b = banc_d_appel()
    sonne(b)
    b.commande('hangup\n')
    b.tourne(0.1)
    verifie(b.status_lu().get('call') == 'idle' and len(b.envoyes(0x0203)) == 1 and not b.envoyes(0x0204),
            'refuser : 02:03 seulement, idle')
    # le modem garde l'appel refusé au-delà de l'abandon : il revient à l'écran
    verifie(b.tourne(1.0, lambda: b.status_lu().get('call') == 'incoming'),
            'refuser, le modem garde l appel : de nouveau a l ecran')
    verifie(any('le modem garde l appel' in l for l in b.lignes), 'refuser, le modem garde l appel : au journal')

    # décroché refusé par le modem : toujours entrant
    b = banc_d_appel(code_0204=0x8010)
    sonne(b)
    b.commande('answer\n')
    b.tourne(0.2)
    verifie(b.status_lu().get('call') == 'incoming'
            and any(l.startswith('decroche refuse par le modem') for l in b.lignes),
            'answer refuse par le modem : reste incoming, au journal')
    # liste vide deux fois de suite : fin
    b.modem.sc['appels'] = []
    verifie(b.tourne(0.5, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'ended',
            'deux listes vides de suite : fin de l appel')

    # mots sans appel ; modem perdu pendant un appel ; liste tronquée
    b = banc_d_appel()
    b.commande('answer\nhangup\n')
    b.tourne(0.1)
    verifie(not b.envoyes(0x0204) and not b.envoyes(0x0203)
            and 'answer : pas d appel entrant (idle)' in b.lignes and 'hangup : pas d appel' in b.lignes,
            'answer et hangup sans appel : rien envoye, au journal')
    sonne(b)
    b.d.modem_perdu('essai')
    b.d.etat.publie()
    verifie(b.status_lu().get('call') == 'idle' and 'appel-liste' not in b.d.minuteries,
            'modem perdu pendant l appel : idle, plus de releve')
    b = banc_d_appel(liste_tronquee=True)
    b.modem.sc['appels'] = [(5, NUMERO)]
    b.modem.envoie(*ENTRANT)
    b.tourne(0.2)
    verifie(any(l.startswith('liste des appels illisible') for l in b.lignes)
            and b.status_lu().get('call') == 'incoming' and b.status_lu().get('call_number') == '',
            'liste tronquee : ecartee, incoming sans numero')
    verifie(ipc.lit_liste_appels(b'') is None and ipc.lit_liste_appels(b'\x00') == []
            and ipc.lit_liste_appels(b'\x02' + bytes(8)) is None,
            'lecture de la liste : bornes verifiees')
    verifie(ipc.Message(0x02, 0x06, 2, b'\x01' + bytes(8) + NUMERO.encode()).decrit(recu=True).endswith('octets>'),
            'journal du message 02:06 : sa longueur seulement')
    verifie(not any(NUMERO in l for l in b.lignes), 'appel : le numero n est jamais au journal (2)')


def cas_son_d_appel():
    """2026-12-13, lot « appel entrant », A3 : le son de l'appel, EN
    SIMULATION : la suite de beyondx (l.716-762), rien envoyé au modem ni
    écrit au pilote du son."""
    import inspect
    b = banc_d_appel()
    son = b.d.son
    verifie(son.simule == [('abox', 'ipc', '1 0 0xa0')],
            'son : ABOX_START_VSS (simule) quand le CP est en ligne')
    sonne(b)
    verifie(len(son.simule) == 1, 'son : rien pendant la sonnerie')
    b.commande('answer\n')
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'active')
    attendu = [('abox', 'call_speaker', 0), ('abox', 'call', 1),
               ('ipc', (0x09, 0x09, ipc.EXEC, b'\x01')), ('ipc', (0x09, 0x02, ipc.SET, b'\x00')),
               ('ipc', (0x09, 0x03, ipc.SET, b'\x01\x00')), ('ipc', (0x09, 0x01, ipc.SET, b'\x01\x04'))]
    verifie(son.simule[1:] == attendu,
            'son : decroche, call_speaker=0, call=1, puis 09:09 [1], 09:02 [0], 09:03 [1,0], 09:01 [1,4]')
    b.tourne(0.15)
    verifie(b.status_lu().get('call') == 'active' and b.dits[-1] == b'screen on\ncall_screen\n'
            and len(son.simule) == 7,
            'decroche, la liste dit encore « entrant » : reste actif, ecran pas rouvert, son garde')
    n = len(son.simule)
    b.commande('speaker on\nmute on\n')
    b.tourne(0.1)
    verifie(son.simule[n:] == [('abox', 'call_speaker', 1), ('ipc', (0x09, 0x03, ipc.SET, b'\x06\x00')),
                               ('ipc', (0x09, 0x01, ipc.SET, b'\x11\x04')),
                               ('ipc', (0x09, 0x02, ipc.SET, b'\x01'))],
            'son : haut-parleur (09:03 [6,0], 09:01 [0x11,4]) puis micro coupe (09:02 [1])')
    n = len(son.simule)
    b.commande('hangup\n')
    b.tourne(0.1)
    verifie(son.simule[n:] == [('ipc', (0x09, 0x09, ipc.EXEC, b'\x00')), ('abox', 'call', 0)],
            'son : fin de l appel, 09:09 [0] puis call=0')
    verifie(not son.haut_parleur, 'son : l appel suivant repart sur l ecouteur')
    verifie(not [r for r in b.modem.recus if r[0] == 0x09],
            'son : aucun message 09:xx recu par le modem (simulation)')
    verifie(sum('simulation, rien' in l for l in b.lignes) == len(son.simule),
            'son : chaque etape simulee est au journal')
    verifie(son.faites == [] and son.ouvrier is None and not son.reel,
            'son : pilote sans call_libre ni call_voies : simulation, rien fait, aucun fil lance')
    # sans appel : speaker et mute ne font rien ; mot mal forme : au journal
    n = len(son.simule)
    b.commande('speaker on\nmute on\nspeaker\n')
    b.tourne(0.1)
    verifie(len(son.simule) == n + 0 and 'speaker : on ou off' in b.lignes,
            'son : sans appel, rien ; « speaker » sans argument au journal')
    # « reel » forcé : refusé (c'est le pilote qui décide)
    zd.Reglages.son_d_appel = 'reel'
    try:
        b2 = Banc()
        verifie(any('« reel » refuse' in l for l in b2.lignes) and not b2.d.son.pilote_dit_reel(),
                'son : « reel » refuse, le pilote decide')
    finally:
        zd.Reglages.son_d_appel = 'pilote'


def appelle(b, texte='call %s\n' % NUMERO):
    b.commande(texte)
    b.tourne(0.1, lambda: b.envoyes(0x0201))
    return b.envoyes(0x0201)


def son_lu(b, nom):
    try:
        with open(os.path.join(b.abox, nom)) as f:
            return f.read().strip()
    except OSError:
        return None


SON_ALLUME = {'call_libre': 'Y', 'call_voies': '1', 'call_bt': '0', 'call_speaker': '0', 'call': '0', 'ipc': ''}


def cas_son_reel():
    """0.6, lot 8 : le son des appels allumé par défaut (décision de x13alx).
    Réel quand le pilote le dit (S15-1), écritures dans un fil à part
    (S15-2), VSS arrêté et remis à zéro (S15-3), casque (S15-4). Faux
    pilote : de simples fichiers."""
    NL = chr(10)
    b = banc_d_appel(son=dict(SON_ALLUME))
    son = b.d.son
    b.tourne(0.3, lambda: ('abox', 'ipc', '1 0 0xa0') in son.faites)
    verifie(son.faites == [('abox', 'ipc', '1 0 0xa0')] and son_lu(b, 'ipc') == '1 0 0xa0' and not son.simule,
            'son reel : call_libre=Y et call_voies=1 : ABOX_START_VSS ecrit pour de bon au CP en ligne')
    # écriture lente de call=1 : la boucle du démon n'attend pas
    lent = zd.SonDAppel._ecrit

    def ecrit_lent(self, p, v):
        if p == 'call' and v == 1:
            time.sleep(0.4)
        return lent(self, p, v)
    zd.SonDAppel._ecrit = ecrit_lent
    try:
        sonne(b)
        b.commande('answer' + NL)
        t0 = time.monotonic()
        b.tourne(0.15, lambda: b.status_lu().get('call') == 'active')
        verifie(b.status_lu().get('call') == 'active' and time.monotonic() - t0 < 0.35
                and not [r for r in b.modem.recus if r[0] == 0x09],
                'son reel : call=1 lent (S15-2) : l appel passe actif sans attendre, 09:xx pas encore envoyes')
        b.tourne(1.0, lambda: len([r for r in b.modem.recus if r[0] == 0x09]) >= 4)
    finally:
        zd.SonDAppel._ecrit = lent
    neuf = [(r[0], r[1], r[3]) for r in b.modem.recus if r[0] == 0x09]
    verifie(son_lu(b, 'call_speaker') == '0' and son_lu(b, 'call') == '1'
            and neuf == [(9, 9, b'\x01'), (9, 2, b'\x00'), (9, 3, b'\x01\x00'), (9, 1, b'\x01\x04')]
            and son.faites[1:3] == [('abox', 'call_speaker', 0), ('abox', 'call', 1)],
            'son reel : call_speaker=0, call=1 ecrits, PUIS 09:09, 09:02, 09:03, 09:01 envoyes au modem')
    b.commande('speaker on' + NL)
    b.tourne(0.3, lambda: son_lu(b, 'call_speaker') == '1')
    verifie(son_lu(b, 'call_speaker') == '1', 'son reel : haut-parleur pendant l appel')
    b.commande('hangup' + NL)
    b.tourne(0.4, lambda: son_lu(b, 'call') == '0')
    verifie(son_lu(b, 'call') == '0' and [(r[0], r[1], r[3]) for r in b.modem.recus if r[0] == 0x09][-1] == (9, 9, b'\x00'),
            'son reel : fin d appel, 09:09 [0] puis call=0')
    # le CP redémarre : STOP puis RESET et START (S15-3)
    n = len(son.faites)
    b.modem.coupe()
    b.tourne(1.5, lambda: ('abox', 'ipc', '1 0 0xa0') in son.faites[n:] and b.status_lu().get('modem') == 'en ligne')
    verifie([x for x in son.faites[n:] if x[1] == 'ipc'] == [('abox', 'ipc', '1 0 0xa1'), ('abox', 'ipc', '1 0 0xa2'),
                                                           ('abox', 'ipc', '1 0 0xa0')],
            'son reel : CP perdu puis revenu : 0xa1, puis 0xa2 et 0xa0 (abox_modem_notifier)')
    # le pilote refuse call=1 : l'appel et le modem continuent
    b = banc_d_appel(son=dict(SON_ALLUME))
    os.remove(os.path.join(b.abox, 'call'))
    os.mkdir(os.path.join(b.abox, 'call'))
    sonne(b)
    b.commande('answer' + NL)
    b.tourne(0.6, lambda: len([r for r in b.modem.recus if r[0] == 0x09]) >= 4)
    verifie(b.status_lu().get('call') == 'active' and b.status_lu().get('modem') == 'en ligne'
            and any('call=1 refuse par le pilote' in l for l in b.lignes)
            and len([r for r in b.modem.recus if r[0] == 0x09]) == 4,
            'son reel : call=1 refuse par le pilote : dit, l appel et le modem continuent, etapes suivantes faites')
    # sans call_voies : simulation
    b = banc_d_appel(son=dict(SON_ALLUME, call_voies='0'))
    sonne(b)
    b.commande('answer' + NL)
    b.tourne(0.3, lambda: b.status_lu().get('call') == 'active')
    verifie(son_lu(b, 'call') == '0' and b.d.son.simule and not b.d.son.faites
            and not [r for r in b.modem.recus if r[0] == 0x09],
            'son : call_voies=0 (son coupe ou garde) : simulation, rien ecrit ni envoye')
    # casque (S15-4)
    for code, attendu_hp in ((0, None), (1, '0')):
        b = banc_d_appel(son=dict(SON_ALLUME, call_bt='1', call_speaker='9'), bt_code=code)
        sonne(b)
        b.commande('answer' + NL)
        b.tourne(0.8, lambda: son_lu(b, 'call') == '1' and len([r for r in b.modem.recus if r[0] == 0x09]) >= 4)
        b.commande('hangup' + NL)
        b.tourne(0.8, lambda: ('bt', 'off') in b.d.son.faites or (code and son_lu(b, 'call') == '0'))
        with open(b.zson_bt + '.appels') as f:
            appels = f.read().split()
        f = [x for x in b.d.son.faites if x[1] in ('call', 'call_speaker') or x[0] == 'bt']
        if code == 0:
            verifie(appels == ['on', 'off'] and f == [('bt', 'on'), ('abox', 'call', 1), ('abox', 'call', 0), ('bt', 'off')]
                    and son_lu(b, 'call_speaker') == '9',
                    'casque : zson-bt-appel on avant call=1, call_speaker pas ecrit, off apres call=0')
        else:
            verifie(appels == ['on', 'off'] and son_lu(b, 'call_speaker') == attendu_hp
                    and ('abox', 'call_speaker', 0) in f and f.index(('bt', 'rendre')) < f.index(('abox', 'call_speaker', 0)),
                    'casque pas pris (code 1) : rendu tout de suite (off, R5-bis), puis ecouteur comme d habitude')


def cas_appel_et_panne():
    """Suite 1, lot 2 : le modem qui tombe pendant un appel, et le DSP du son
    qui ne répond plus pendant un appel. L'état publié finit propre
    (call_result, son rendu, pas d'appel fantôme) ; accordé avec SonDAppel
    et le contrat du shell 14 (S15-3, S15-4 complété)."""
    NL = chr(10)
    d09 = lambda b: [(r[1], r[3]) for r in b.modem.recus if r[0] == 0x09]
    # 1. modem perdu pendant un appel au son réel
    b = banc_d_appel(son=dict(SON_ALLUME), oreille=True)
    son = b.d.son
    sonne(b)
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.8, lambda: son_lu(b, 'call') == '1' and len(d09(b)) >= 4)
    verifie(b.status_lu().get('call') == 'active' and son_lu(b, 'call') == '1'
            and oreille_lue(b, 'ear_detect') == '1', 'panne : appel actif, son et oreille en service')
    b.modem.coupe()
    b.tourne(0.6, lambda: son_lu(b, 'call') == '0' and ('abox', 'ipc', '1 0 0xa1') in son.faites)
    s = b.status_lu()
    l = lignes_appels(b)
    verifie(s.get('call') == 'idle' and s.get('call_result') == 'drop' and s.get('call_number') == ''
            and s.get('call_path') == '' and len(l) == 1 and l[0][4] == 'drop',
            'modem perdu : call=idle, call_result=drop, numero efface, historique « drop »')
    verifie(son_lu(b, 'call') == '0' and not son.en_marche and ('abox', 'ipc', '1 0 0xa1') in son.faites
            and oreille_lue(b, 'ear_detect') == '0' and b.d.oreille.fd is None,
            'modem perdu : son rendu (call=0, VSS arrete), oreille eteinte')
    verifie(any('09:09 non envoye (modem pas en ligne)' in x for x in b.lignes),
            'modem perdu : le 09:09 de fin, impossible, dit au journal (pas d erreur)')
    b.tourne(1.5, lambda: b.status_lu().get('modem') == 'en ligne' and b.status_lu().get('registered') == 'home')
    verifie(b.status_lu().get('call') == 'idle' and b.status_lu().get('call_result') == 'drop',
            'modem revenu : pas d appel fantome, la fin du dernier appel reste dite')
    b.modem.sc['appels'] = [(5, NUMERO)]
    verifie(sonne(b), 'modem revenu : un nouvel appel sonne normalement')
    # 2. le DSP ne répond plus : call=1 bloqué
    garde = zd.Reglages.son_fil_max
    zd.Reglages.son_fil_max = 0.2
    vrai = zd.SonDAppel._ecrit
    import threading
    # le noyau sérialise les écritures des paramètres d'un module (param_lock) :
    # call=0 attend la fin de call=1, l'ordre est gardé ; le faux pilote fait pareil
    verrou = threading.Lock()

    def fige(self, p, v):
        with verrou:
            if p == 'call' and v == 1:
                time.sleep(1.0)
            return vrai(self, p, v)
    zd.SonDAppel._ecrit = fige
    try:
        b = banc_d_appel(son=dict(SON_ALLUME))
        son = b.d.son
        sonne(b)
        b.modem.sc['appels'] = [(1, NUMERO)]
        b.commande('answer' + NL)
        b.tourne(0.8, lambda: len(d09(b)) >= 4)
        verifie(('bloque', 'abox', 'call', 1) in son.faites and len(d09(b)) == 4
                and b.status_lu().get('call') == 'active' and b.status_lu().get('modem') == 'en ligne'
                and any('ne repond pas' in x for x in b.lignes),
                'DSP fige : call=1 abandonne apres le delai, la suite (09:xx) part, appel et modem intacts')
        b.commande('hangup' + NL)
        b.tourne(0.1)
        verifie(b.status_lu().get('call') == 'idle' and b.status_lu().get('call_result') == 'ended',
                'DSP fige : l appel finit tout de suite (l etat n attend pas le pilote)')
        b.tourne(2.0, lambda: son_lu(b, 'call') == '0' and not son.occupe and not son.file)
        verifie(son_lu(b, 'call') == '0' and not son.occupe,
                'DSP fige : quand le pilote revient, call=1 puis call=0 dans l ordre, le son finit rendu')
    finally:
        zd.SonDAppel._ecrit = vrai
        zd.Reglages.son_fil_max = garde
    # 3. le pilote refuse call=0 à la fin : l'état finit propre quand même
    b = banc_d_appel(son=dict(SON_ALLUME))
    sonne(b)
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.8, lambda: son_lu(b, 'call') == '1' and len(d09(b)) >= 4)
    os.remove(os.path.join(b.abox, 'call'))
    os.mkdir(os.path.join(b.abox, 'call'))
    b.commande('hangup' + NL)
    b.tourne(0.5, lambda: any('call=0 refuse par le pilote' in x for x in b.lignes))
    verifie(b.status_lu().get('call') == 'idle' and b.status_lu().get('call_result') == 'ended'
            and any('call=0 refuse par le pilote' in x for x in b.lignes) and not b.d.son.en_marche,
            'call=0 refuse par le pilote : dit, l etat finit propre')
    # 4. casque relié ou perdu pendant l'appel (S15-4 complété)
    b = banc_d_appel(son=dict(SON_ALLUME, call_bt='1'), bt_code=0)
    sonne(b)
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.8, lambda: son_lu(b, 'call') == '1' and len(d09(b)) >= 4)
    b.commande('casque off' + NL)
    b.tourne(0.4, lambda: ('bt', 'off') in b.d.son.faites)
    b.commande('casque on' + NL)
    b.tourne(0.4, lambda: b.d.son.faites.count(('bt', 'on')) == 2)
    b.commande('hangup' + NL)
    b.tourne(0.6, lambda: b.d.son.faites.count(('bt', 'off')) == 2)
    with open(b.zson_bt + '.appels') as f:
        appels = f.read().split()
    verifie(appels == ['on', 'off', 'on', 'off'] and not b.d.son.bt,
            'casque : relie au decroche, perdu, relie de nouveau, rendu a la fin')
    b2 = banc_d_appel(son=dict(SON_ALLUME))
    b2.commande('casque on' + NL)
    b2.tourne(0.1)
    verifie(any('pas d appel au son reel avec call_bt' in x for x in b2.lignes) and not os.path.exists(b2.zson_bt + '.appels'),
            'casque : sans appel ni call_bt, rien lance')


def cas_appel_sortant():
    """053-appel-sortant : « call NUMÉRO » -> 02:01 EXEC (ril_request_dial de
    samsung-ril, ipc_call_outgoing_data) ; dialing, ringing, active au
    02:05 « connecté » seulement ; fin ; historique « out » avec durée ; le
    numéro jamais au journal. Faux modem, faux numéros."""
    b = banc_d_appel()
    b.modem.sc['appels'] = [(3, NUMERO)]
    e = appelle(b)
    attendu = bytes([0, 1, 0, len(NUMERO), 0]) + NUMERO.encode() + bytes(86 - len(NUMERO))
    verifie([(r[2], r[3]) for r in e] == [(ipc.EXEC, attendu)] and len(attendu) == 91,
            'call : 02:01 EXEC, 91 octets (voix, identite par defaut, longueur, sans prefixe, numero)')
    s = b.status_lu()
    verifie(s.get('call') == 'dialing' and s.get('call_number') == NUMERO and s.get('call_result') == '',
            'call : call=dialing et le numero dans l etat')
    verifie(b.tourne(0.3, lambda: b.envoyes(0x0206)), 'call : liste relue apres la reponse du modem')
    verifie(not any(l.startswith(('screen', 'call_screen')) for l in map(bytes.decode, b.dits)),
            'call : l ecran d appel n est pas ouvert par le demon (Telephone est deja la)')
    b.modem.sc['appels'] = [(4, NUMERO)]
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'ringing'), 'liste 4 (alerting) : call=ringing')
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.tourne(0.2)
    verifie(b.status_lu().get('call') == 'ringing',
            'liste « actif » sans 02:05 connecte : sonne encore chez l autre (beyondx l.694-699)')
    b.modem.sc['appels'] = [(5, '0699999999')]
    b.tourne(0.2)
    s = b.status_lu()
    verifie(s.get('call') == 'ringing' and s.get('call_number') == NUMERO,
            'liste « entrant » pour un appel parti d ici : jamais entrant ; numero compose garde')
    verifie(not b.envoyes(0x0204), 'appel sortant : jamais de 02:04')
    b.modem.sc['appels'] = [(1, NUMERO)]
    b.modem.envoie(*statut_appel(3, 0))
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'active'), '02:05 connecte : call=active')
    b.commande('call 0611111111\n')
    b.tourne(0.1)
    verifie(len(b.envoyes(0x0201)) == 1 and 'call : deja un appel (active)' in b.lignes,
            'call pendant un appel : rien envoye, au journal')
    b.tourne(1.1)
    b.commande('hangup\n')
    b.tourne(0.1)
    s = b.status_lu()
    verifie(s.get('call') == 'idle' and s.get('call_result') == 'ended' and len(b.envoyes(0x0203)) == 1,
            'hangup : 02:03, idle, ended')
    l = lignes_appels(b)
    verifie(len(l) == 1 and l[0][0] == 'out' and l[0][2] == NUMERO and l[0][3] == '1'
            and abs(int(l[0][1]) - time.time()) < 5,
            'historique : « out », heure, numero compose, 1 s depuis « connecte »')
    verifie(not any(NUMERO in x for x in b.lignes) and 'appel : historique, out, 1 s' in b.lignes,
            'appel sortant : le numero jamais au journal')
    verifie(ipc.Message(*ipc.appel_sortant(NUMERO)).decrit().endswith('<91 octets>'),
            'journal du message 02:01 : sa longueur seulement')
    b.sans_identite('appel sortant')

    # numéro de contact avec séparateurs, « + » : préfixe international
    b = banc_d_appel()
    e = appelle(b, 'call +33 6 12-34.56 (78)\n')
    verifie(len(e) == 1 and e[0][3][:5] == bytes([0, 1, 0, 12, 0x11]) and e[0][3][5:17] == b'+33612345678',
            'call +33 6 12-34.56 (78) : separateurs otes, prefixe 0x11, « + » garde (ipc_call_outgoing_setup)')
    verifie(b.status_lu().get('call_number') == '+33612345678', 'call : numero publie sans separateurs')
    # l'autre raccroche pendant la sonnerie (cause normale), puis coupure (0x10)
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x05))
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'ended',
            'appel sortant libere par le reseau, cause 0x05 : ended')
    l = lignes_appels(b)
    verifie(len(l) == 1 and l[0][0] == 'out' and l[0][3] == '0', 'historique : « out », jamais connecte, 0 s')
    time.sleep(zd.Reglages.sonnerie_apres_liberation)
    appelle(b)
    b.modem.envoie(*statut_appel(4, 0x10))
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'drop'
            and any('cause 0x10' in x for x in b.lignes),
            'appel sortant libere, cause 0x10 : drop, la cause au journal')

    # numéros illisibles, modem pas en ligne : rien envoyé
    b = banc_d_appel()
    for t in ('call\n', 'call 06a12\n', 'call 06+12\n', 'call +\n', 'call %s\n' % ('1' * 32)):
        b.commande(t)
    b.tourne(0.1)
    verifie(not b.envoyes(0x0201) and sum('numero illisible' in x for x in b.lignes) == 5
            and b.status_lu().get('call') == 'idle' and b.status_lu().get('call_result') == 'drop',
            'call illisible (vide, lettre, « + » au milieu, « + » seul, 32 chiffres) : rien envoye, drop')
    verifie(not any('06a12' in x or '1' * 32 in x for x in b.lignes), 'call illisible : le texte jamais au journal')
    # refus du modem
    b = banc_d_appel(code_0201=0x8010)
    appelle(b)
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'drop'
            and 'appel refuse par le modem : 0x8010' in b.lignes and not b.envoyes(0x0203),
            'call refuse par le modem (80:01 0x8010) : idle, drop, au journal')
    verifie(len(lignes_appels(b)) == 1 and lignes_appels(b)[0][0] == 'out',
            'call refuse : dans l historique, « out »')
    # aucune réponse : abandonné, 02:03 d'abord
    b = banc_d_appel(muet_0201=True)
    appelle(b)
    verifie(b.tourne(0.6, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'drop' and len(b.envoyes(0x0203)) == 1,
            'call sans reponse du modem : 02:03, idle, drop')
    # appel d'avant pas encore lâché : rien envoyé
    b.commande('call %s\n' % NUMERO)
    b.tourne(0.05)
    verifie(len(b.envoyes(0x0201)) == 1 and any('pas encore lache' in x for x in b.lignes),
            'call pendant la liberation de l appel d avant : rien envoye')
    # pendant un appel entrant
    b = banc_d_appel()
    sonne(b)
    b.commande('call 0611111111\n')
    b.tourne(0.1)
    verifie(not b.envoyes(0x0201) and b.status_lu().get('call') == 'incoming',
            'call pendant un appel entrant : rien envoye, il sonne toujours')
    # hangup pendant la composition
    b = banc_d_appel()
    b.modem.sc['appels'] = [(3, NUMERO)]
    appelle(b)
    b.commande('hangup\n')
    b.tourne(0.1)
    verifie(b.status_lu().get('call') == 'idle' and len(b.envoyes(0x0203)) == 1,
            'hangup pendant la composition : 02:03, idle')
    verifie(not any(NUMERO in x for x in b.lignes), 'appel sortant : le numero jamais au journal (2)')
    try:
        ipc.appel_sortant('1' * 87)
        trop = False
    except ValueError:
        trop = True
    verifie(trop, 'appel_sortant : plus de 86 caracteres refuse')


def cas_causes_de_fin():
    """0.6, ligne 2.8 : l'octet de cause de 02:05 lu dans notre table
    (ipc.CAUSES_DE_FIN, d'après le RIL de Samsung) ; « busy », « noanswer »,
    « unassigned », « rejected » pour un appel parti d'ici seulement."""
    t = ipc.CAUSES_DE_FIN
    verifie(t[0x06][:2] == (17, 'busy') and t[0x05][:2] == (16, 'ended') and t[0x09][:2] == (21, 'rejected')
            and t[0x01][:2] == (1, 'unassigned') and t[0x07][1] == t[0x08][1] == 'noanswer'
            and all(m in ipc.RESULTATS_D_APPEL for _, m, _ in t.values()),
            'causes : table (0x06 occupe 17, 0x05 normale 16, 0x09 refuse 21, 0x01, 0x07, 0x08), mots du contrat')
    verifie(ipc.fin_d_appel(None, True)[0] == 'drop' and ipc.fin_d_appel(0x7e, True) == ('drop', 'cause 0x7e')
            and ipc.fin_d_appel(0x06, False)[0] == 'ended' and ipc.fin_d_appel(0x2f, True)[0] == 'ended',
            'causes : inconnue ou absente -> drop ; occupe sur un appel recu -> ended ; 0x2f garde ended')
    b = banc_d_appel()
    for cause, mot, sens in ((0x06, 'busy', 'occupe'), (0x08, 'noanswer', 'personne ne decroche'),
                             (0x07, 'noanswer', 'pas de reponse'), (0x01, 'unassigned', 'non attribue'),
                             (0x09, 'rejected', 'refuse'), (0x11, 'drop', 'circuit')):
        b.modem.sc['appels'] = [(3, NUMERO)]
        appelle(b)
        b.tourne(0.2, lambda: b.envoyes(0x0206))
        b.modem.sc['appels'] = []
        b.modem.envoie(*statut_appel(4, cause))
        fini = b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
        verifie(fini and b.status_lu().get('call_result') == mot
                and any('libere par le modem, cause 0x%02x (3GPP' % cause in x and sens in x for x in b.lignes),
                'appel sortant, cause 0x%02x : call_result=%s, cause et sens au journal' % (cause, mot))
        time.sleep(zd.Reglages.sonnerie_apres_liberation)
        b.tourne(0.05)
    # un appel reçu que l'autre abandonne avec une cause d'appel sortant : ended
    sonne(b)
    b.modem.sc['appels'] = []
    b.modem.envoie(*statut_appel(4, 0x08))
    verifie(b.tourne(0.3, lambda: b.status_lu().get('call') == 'idle')
            and b.status_lu().get('call_result') == 'ended',
            'appel recu, cause 0x08 : ended (jamais noanswer pour un appel recu)')
    verifie(NUMERO not in chr(10).join(b.lignes), 'causes : le numero jamais au journal')
    b.sans_identite('causes de fin')


def cas_carte_a_chaud():
    """0.6, ligne 2.6 : la carte arrive ou part, modem en marche."""
    nom = b'simdetetct_count.dat\0'
    ouvre = struct.pack('<II', os.O_RDWR | os.O_CREAT, len(nom)) + nom
    attente = zd.Reglages.attente_carte * 3
    calme = zd.Reglages.calme_tiroir
    zd.Reglages.calme_tiroir = 0.05
    try:
        # 1. démarré sans carte ; la carte arrive et le modem la relit à chaud
        b = Banc(pin=(0x80, 0x00), inscription=4)
        b.lance(0.3, lambda: b.status_lu().get('sim') == 'absent')
        verifie(b.status_lu().get('modem') == 'en ligne' and b.d.echecs == 0,
                'a chaud : sans carte, demon en marche, modem en ligne, aucun echec compte')
        time.sleep(0.06)
        b.modem.sc['pin'] = (0x03, 0x01)
        b.modem.demande_rfs(0x11, 3, ouvre)
        vu = b.tourne(0.3, lambda: b.status_lu().get('sim') == 'pin' and b.status_lu().get('sim_retries'))
        verifie(vu and any('mouvement sans carte lue' in l for l in b.lignes)
                and b.status_lu().get('sim_retries') == '3',
                'a chaud : tiroir sans carte, etat redemande, carte arrivee : sim=pin, essais demandes')
        b.tape_pin('pin 2580\n')
        b.tourne(0.5, lambda: b.status_lu().get('registered') == 'home' and b.d.etat.plmn_carte)
        b.tourne(attente)
        st = b.status_lu()
        verifie(st.get('sim') == 'ready' and st.get('registered') == 'home' and b.d.etat.plmn_carte == IMSI[:5]
                and b.d.mesures.c['demarrages_modem'] == 1 and 'tiroir' not in b.d.minuteries,
                'a chaud : code saisi, carte lue (reseau de la carte), aucun redemarrage du modem')
        # 2. la carte part : tout ce qui venait d'elle est oublié
        b.commande('data on\n')
        b.tourne(0.3, lambda: b.status_lu().get('data') == '1')
        b.modem.sc['pin'] = (0x80, 0x00)
        b.modem.envoie(0x05, 0x01, 3, b'\x80\x00')
        b.modem.inscription(3, etat=4, typ=3)
        b.modem.inscription(2, etat=4, typ=3)
        b.tourne(0.05)
        st = b.status_lu()
        verifie(st.get('sim') == 'absent' and b.d.etat.plmn_carte is None and st.get('data') == '0'
                and st.get('data_on') == '1' and service_sms(b).centre is None,
                'a chaud : carte retiree, reseau de la carte, centre SMS et donnees oublies ; choix data_on garde')
        b.sans_identite('carte a chaud')
        # 3. une AUTRE carte arrive avant le délai : pas de redémarrage, relue
        b.modem.sc['pin'] = (0x00, 0x00)
        b.modem.sc['inscription'] = 2
        n = len(b.envoyes(0x0505))
        b.modem.envoie(0x05, 0x01, 3, b'\x00\x00')
        b.modem.inscription(3, etat=2, typ=3)
        b.tourne(attente, lambda: len(b.envoyes(0x0505)) >= n + 2 and b.d.etat.plmn_carte)
        b.tourne(attente)
        verifie(b.d.mesures.c['demarrages_modem'] == 1 and b.d.etat.plmn_carte == IMSI[:5]
                and len(b.envoyes(0x0505)) == n + 3 and any('carte arrivee, modem en marche' in l for l in b.lignes),
                'a chaud : autre carte posee avant le delai, relue (6fad, 6f07, 6fb7), pas de redemarrage')
        # 4. sans carte, tiroir, le modem ne relit rien : redémarré seul, 3 fois au plus
        b = Banc(pin=(0x80, 0x00), inscription=4)
        b.lance(0.3, lambda: b.status_lu().get('sim') == 'absent')
        b.modem.demande_rfs(0x11, 3, ouvre)          # à la mise en ligne : rien
        b.tourne(0.03)
        verifie('tiroir' not in b.d.minuteries and any('a la mise en ligne' in l for l in b.lignes),
                'a chaud : compteur du tiroir ouvert a la mise en ligne, rien fait')
        for k in range(2, 6):
            time.sleep(0.06)
            b.tourne(0.02)
            b.modem.demande_rfs(0x11, 3, ouvre)
            b.tourne(attente, lambda: b.d.mesures.c['demarrages_modem'] == k)
            b.tourne(0.1, lambda: b.status_lu().get('sim') == 'absent')
        verifie(b.d.mesures.c['demarrages_modem'] == 4 and b.d.echecs == 0
                and any('deja 3 redemarrages' in l for l in b.lignes)
                and b.status_lu().get('modem') == 'en ligne',
                'a chaud : tiroir sans carte lue, modem seul redemarre, 3 fois de suite au plus, jamais un echec')
        # 5. pendant un appel (urgence sans carte) : reporté
        b = Banc(pin=(0x80, 0x00), inscription=4)
        b.lance(0.3, lambda: b.status_lu().get('sim') == 'absent')
        time.sleep(0.06)
        b.d.etat.appel = 'active'
        b.modem.demande_rfs(0x11, 3, ouvre)
        b.tourne(attente)
        verifie(b.d.mesures.c['demarrages_modem'] == 1 and any('appel en cours, redemarrage du modem reporte' in l
                                                               for l in b.lignes),
                'a chaud : appel en cours, redemarrage reporte')
        b.d.etat.appel = 'idle'
        b.tourne(attente * 2, lambda: b.d.mesures.c['demarrages_modem'] == 2)
        verifie(b.d.mesures.c['demarrages_modem'] == 2, 'a chaud : appel fini, modem redemarre')
        # 6. carte prête puis retirée pendant un appel : reporté aussi
        b = banc_d_appel()
        b.d.etat.appel = 'active'
        b.modem.sc['pin'] = (0x80, 0x00)
        b.modem.envoie(0x05, 0x01, 3, b'\x80\x00')
        b.tourne(attente)
        verifie(b.d.mesures.c['demarrages_modem'] == 1 and 'carte-changee' in b.d.minuteries,
                'a chaud : carte retiree pendant un appel, redemarrage reporte')
    finally:
        zd.Reglages.calme_tiroir = calme


def cas_touches():
    """053-appel-sortant : « dtmf T » -> 02:07 EXEC [1, START, T]
    (ril_request_dtmf de samsung-ril), appel actif seulement, une à la
    fois ; la touche jamais au journal."""
    def actif(**sc):
        b = banc_d_appel(**sc)
        b.modem.sc['appels'] = [(1, NUMERO)]
        appelle(b)
        b.modem.envoie(*statut_appel(3, 0))
        b.tourne(0.3, lambda: b.status_lu().get('call') == 'active')
        return b

    b = banc_d_appel()
    b.commande('dtmf 5\n')
    b.tourne(0.05)
    verifie(not b.envoyes(0x0207) and 'dtmf : pas d appel actif : rien envoye' in b.lignes,
            'dtmf sans appel : rien envoye')
    sonne(b)
    b.commande('dtmf 5\n')
    b.tourne(0.05)
    verifie(not b.envoyes(0x0207), 'dtmf pendant la sonnerie : rien envoye')
    b = actif()
    b.commande('dtmf 7\n')
    b.tourne(0.1, lambda: b.envoyes(0x0207))
    verifie([(r[2], r[3]) for r in b.envoyes(0x0207)] == [(ipc.EXEC, b'\x01\x01\x37')],
            'dtmf 7 : 02:07 EXEC [1, 1 (START), 0x37]')
    b.commande('dtmf A\ndtmf 55\ndtmf\ndtmf +\n')
    b.tourne(0.1)
    verifie(len(b.envoyes(0x0207)) == 1 and sum('une touche, 0-9 * #' in x for x in b.lignes) == 4,
            'dtmf A, 55, vide, + : rien envoye')
    verifie(ipc.Message(*ipc.touche_dtmf('7')).decrit().endswith('<3 octets>')
            and not any('dtmf 7' in x or '370101' in x or '010137' in x for x in b.lignes),
            'dtmf : la touche jamais au journal (02:07 dans PRIVE)')
    for mode in ('gen', 'resp', 'les_deux'):
        b = actif(dtmf=mode)
        b.commande('dtmf 1\ndtmf *\ndtmf #\n')
        b.tourne(0.4, lambda: len(b.envoyes(0x0207)) >= 3)
        b.tourne(0.1)
        verifie([r[3][2:] for r in b.envoyes(0x0207)] == [b'1', b'*', b'#'],
                'dtmf (%s) : trois touches, dans l ordre, une seule fois chacune' % mode)
    b = actif(dtmf='muet')
    b.commande('dtmf 1\ndtmf 2\n')
    b.tourne(0.03)
    verifie(len(b.envoyes(0x0207)) == 1, 'dtmf sans reponse : la suivante attend')
    verifie(b.tourne(0.4, lambda: len(b.envoyes(0x0207)) == 2)
            and any('touche sans reponse' in x for x in b.lignes),
            'dtmf sans reponse : la suivante part apres le delai, au journal')
    b = actif(dtmf='refus')
    b.commande('dtmf 1\ndtmf 2\n')
    b.tourne(0.2, lambda: len(b.envoyes(0x0207)) == 2)
    verifie(len(b.envoyes(0x0207)) == 2 and 'touche refusee par le modem : 0x8010' in b.lignes,
            'dtmf refusee par le modem : au journal, la suivante part')
    b = actif(dtmf='muet')
    b.commande(''.join('dtmf %d\n' % (k % 10) for k in range(zd.Reglages.touches_max + 3)))
    b.tourne(0.05)
    verifie(any('touches en attente : celle-ci ecartee' in x for x in b.lignes),
            'dtmf : au-dela de %d en attente, ecartees' % zd.Reglages.touches_max)
    b.commande('hangup\n')
    b.tourne(0.3)
    verifie(len(b.envoyes(0x0207)) <= 2 and not b.d.services[6].touches,
            'hangup : les touches en attente sont oubliees')
    b.sans_identite('touches')


def cas_dis_a_ztmetro():
    """Le tube du shell : écrit sans attendre, une écriture, et rien quand
    personne ne lit (O_NONBLOCK : ENXIO)."""
    r = tempfile.mkdtemp(prefix='zmodemd-shell-')
    for u in ('1000', '1001'):
        os.makedirs(os.path.join(r, u))
    os.mkfifo(os.path.join(r, '1000', 'ztmetro.ctl'))
    os.mkfifo(os.path.join(r, '1001', 'ztmetro.ctl'))
    lu = os.open(os.path.join(r, '1000', 'ztmetro.ctl'), os.O_RDONLY | os.O_NONBLOCK)
    t0 = time.monotonic()
    zd.dis_a_ztmetro(b'screen on\n', b'call_screen\n', racine=r)
    verifie(time.monotonic() - t0 < 0.5, 'tube du shell : sans lecteur (1001), le demon n attend pas')
    verifie(os.read(lu, 4096) == b'screen on\ncall_screen\n', 'tube du shell : les deux lignes, dans l ordre')
    os.close(lu)
    zd.dis_a_ztmetro(b'modem\n', racine=os.path.join(r, 'absent'))
    verifie(True, 'tube du shell : pas de /run/user, rien ne casse')


if __name__ == '__main__':
    t0 = time.monotonic()
    b = cas_demarrage()
    cas_rfs(b)
    cas_carte_absente()
    cas_pin()
    cas_pin_saisie()
    cas_pin_session_reelle()
    cas_commandes()
    cas_imei()
    cas_sms_reception()
    cas_sms_envoi()
    cas_sms_hors_ligne()
    cas_sms_sans_centre()
    cas_donnees()
    cas_donnees_conditions()
    cas_donnees_echecs()
    cas_refus()
    cas_signal()
    cas_redemarrage()
    cas_jamais_failed()
    cas_tiroir()
    cas_proprietaire()
    cas_nv()
    cas_partitions()
    cas_messages()
    cas_ecran_d_appel()
    cas_appel_entrant()
    cas_historique_appels()
    cas_choix_donnees()
    cas_volte_coupee()
    cas_urgences()
    cas_fichiers_absents()
    cas_revue_s14()
    cas_revue_s21()
    cas_apn_parametres()
    cas_demandes_s21()
    cas_contrat_musique()
    cas_file_sms_bornee()
    cas_bandeau_sms()
    cas_sms_long_bout_en_bout()
    cas_casque()
    cas_oreille()
    cas_son_reel()
    cas_appel_et_panne()
    cas_double_pile()
    cas_bascule_ipv6()
    cas_compteur()
    cas_son_d_appel()
    cas_appel_sortant()
    cas_touches()
    cas_causes_de_fin()
    cas_carte_a_chaud()
    cas_dis_a_ztmetro()
    print('duree %.1f s' % (time.monotonic() - t0))
    print('== %d OK, %d KO' % (ok, ko))
    sys.exit(1 if ko else 0)
