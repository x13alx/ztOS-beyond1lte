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

# Faux, et servent à vérifier qu'ils ne sortent jamais
IMSI = '208150123456789'
IMEI = '356789104321987'
ICCID = '8933150123456789012'
CELLULE = 0x01a2b3c4
LAC = 0x5e5e

zd.Reglages.espacement_ouverture = 0.001
zd.Reglages.attente_apn = 0.15
zd.Reglages.attente_carte = 0.1
zd.Reglages.attente_en_ligne = 0.2
zd.Reglages.pas_en_ligne = 0.01
zd.Reglages.reprise = (0.05,)
zd.Reglages.reprises_max = 3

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
        d += struct.pack('<HBBBH', 0x1234, 2, 2, 0, 0x77)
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
            self.envoie(0x08, 0x03, 2, b'\x00\x00\x00' + b'20815#' + struct.pack('<H', LAC), m.mseq)
        elif c == 0x0802:
            self.envoie(0x08, 0x02, 2, b'\x02', m.mseq)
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
            self.gen(m)
            self.envoie(0x05, 0x05, 2, bytes([0x90, 0x00, len(f)]) + f, m.mseq)
        elif c == 0x0d14:
            self.apn.append(m.donnees[3:104].split(b'\0')[0].decode())
            self.gen(m)
            if self.sc['inscrit_apres_apn']:
                self.inscription(3, etat=2, act=0x07, typ=3)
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


class Banc:
    def __init__(self, gid_session=None, **sc):
        self.racine = tempfile.mkdtemp(prefix='zmodemd-')
        self.gid_session = os.getgid() if gid_session is None else gid_session
        self.etat = os.path.join(self.racine, 'var', 'lib', 'zmodem')
        self.run = os.path.join(self.racine, 'run', 'zmodemd')
        self.status = os.path.join(self.racine, 'run', 'ztoscorenetworking', 'status')
        self.radio = fausse_radio(self.racine)
        self.nv = fausse_nv(self.etat)
        self.modem = FauxModem(sc)
        self.mat = FauxMateriel(self.modem)
        self.lignes = []
        self.prevenu = 0
        self.d = zd.Demon(self.mat, self.radio, self.etat, self.run, self.status,
                          journal=self.lignes.append, prevenir=self.previens,
                          gid_session=self.gid_session)

    def tape_pin(self, texte):
        fd = os.open(os.path.join(self.run, 'pin'), os.O_WRONLY | os.O_NONBLOCK)
        os.write(fd, texte.encode())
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
                texte += f.read()
        except OSError:
            pass
        mes = os.path.join(self.run, 'mesures')
        if os.path.exists(mes):
            with open(mes) as f:
                texte += f.read()
        fuites = [x for x in (IMSI, IMSI[5:], IMEI, ICCID, '%x' % CELLULE, '%d' % CELLULE,
                              '%x' % LAC, '%d' % LAC) if x in texte]
        verifie(not fuites, '%s : aucune identite dans le journal, l etat, les mesures' % quoi)

    def fichiers_hors_place(self):
        hors = []
        for d, _, fs in os.walk(self.racine):
            for f in fs:
                p = os.path.join(d, f)
                if p == self.radio or p.startswith(self.etat + os.sep) \
                        or p.startswith(self.run + os.sep) \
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
    verifie(not b.envoyes(0x0a02) and not b.envoyes(0x0a03), 'demarrage : ni IMSI ni IMEI demandes')
    st = b.status_lu()
    verifie(st.get('modem') == 'en ligne' and st.get('sim') == 'ready', 'demarrage : modem en ligne, carte prete')
    verifie(st.get('registered') == 'home' and st.get('tech') == '4G' and st.get('operator') == 'Free',
            'demarrage : inscrit, 4G, Free')
    verifie(st.get('bars') == '4', 'demarrage : -85 dBm RSRP -> 4 barres')
    verifie(any('carte : reseau 20815' in l for l in b.lignes), 'demarrage : reseau de la carte lu (MCC+MNC seulement)')
    verifie(any(l.endswith('inscription donnees : home 4G act 0x07') for l in b.lignes),
            'demarrage : code d acces radio au journal (inscription donnees : home 4G act 0x07)')
    verifie(not b.modem.apn, 'demarrage : inscrit seul, pas d APN d attache envoye')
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
    fichiers = [os.path.join(d, f) for d, _, fs in os.walk(b.racine) for f in fs if f != 'pin']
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
        verifie(False, 'session reelle : a lancer en root (wsl -u root)')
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
    b.d.arrete()


def cas_refus():
    b = Banc(inscription=4, act=0x03, inscrit_apres_apn=True)
    b.lance(0.05)
    st = b.status_lu()
    verifie(st.get('registered') == 'denied' and st.get('tech') == '', 'inscription refusee : registered=denied')
    verifie(any(l.endswith('inscription donnees : denied 3G act 0x03') for l in b.lignes),
            'inscription refusee : code d acces radio au journal (denied 3G act 0x03)')
    b.tourne(1.0, lambda: b.status_lu().get('registered') == 'home')
    verifie(b.modem.apn[:1] == ['free'], 'inscription refusee : APN d attache « free » pour 20815, apres l attente')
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
    verifie(b2.status_lu().get('modem') == 'panne'
            and b2.d.mesures.c['echecs_demarrage'] == zd.Reglages.reprises_max + 1,
            'echecs de demarrage : reprises bornees, puis modem=panne')
    n = b2.d.mesures.c['demarrages_modem']
    verifie(b2.d.tour() is False and not b2.d.minuteries and b2.d.mesures.c['demarrages_modem'] == n,
            'echecs de demarrage : plus aucun reveil apres la panne')
    # modem qui ne passe jamais en ligne
    b3 = Banc(statut=boot.DEMARRAGE)
    b3.lance(0.1)
    verifie(any('pas en ligne' in l for l in b3.lignes) and b3.d.fd_ipc is None,
            'modem pas en ligne : canaux non ouverts, reprise prevue')
    b.sans_identite('redemarrage')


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


def cas_sms():
    """2026-12-13, décision de x13alx : jamais de 04:06 DELIVER_REPORT (ni rien
    du groupe SMS) tant que les SMS ne sont pas écrits : le réseau garde le
    SMS et le relivre (samsung-ril sms.c l.301, l.519-558)."""
    b = Banc()
    b.lance(0.4, lambda: b.status_lu().get('registered') == 'home')
    b.modem.envoie(0x04, 0x07, 3, b'\x02')                           # SMS : modem prêt
    b.modem.envoie(0x04, 0x0c, 3, b'\x00\x00')                       # état de la mémoire
    pdu = b'\x00\x04\x0bFAUX-SMS-TEXTE'
    b.modem.envoie(0x04, 0x02, 3, struct.pack('<BBHBB', 2, 1, 0xffff, 7, len(pdu)) + pdu)
    b.tourne(0.3)
    sms = [r for r in b.modem.recus if r[0] == 0x04]
    verifie(not sms, 'SMS : SMS entrant (04:02), rien envoye au groupe SMS, ni 04:06 ni 04:07')
    verifie(b.d.envoie(0x04, 0x06, ipc.EXEC, struct.pack('<BHBB', 2, 0, 7, 0)) is None
            and not [r for r in b.modem.recus if r[0] == 0x04]
            and any('envoi SMS 04:06 refuse' in l for l in b.lignes),
            'SMS : 04:06 DELIVER_REPORT demande directement, refuse et dit')
    verifie(not any('FAUX-SMS' in l for l in b.lignes), 'SMS : contenu jamais au journal')
    verifie(b.d.mesures.c['demarrages_modem'] == 1, 'SMS : notifications 04:07, 04:0c, 04:02 sans redemarrage')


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


if __name__ == '__main__':
    t0 = time.monotonic()
    b = cas_demarrage()
    cas_rfs(b)
    cas_carte_absente()
    cas_pin()
    cas_pin_saisie()
    cas_pin_session_reelle()
    cas_refus()
    cas_signal()
    cas_redemarrage()
    cas_tiroir()
    cas_sms()
    cas_proprietaire()
    cas_nv()
    cas_partitions()
    cas_messages()
    print('duree %.1f s' % (time.monotonic() - t0))
    print('== %d OK, %d KO' % (ok, ko))
    sys.exit(1 if ko else 0)
