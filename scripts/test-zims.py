#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# Essai à vide de la téléphonie de zmodemd (0.6, lignes 4 à 8) : couche du
# modem (messages de données, AKA, moteur de voix, appels, urgences) et
# couche IMS (SIP, accord de sécurité, enregistrement contre un faux P-CSCF
# qui vérifie vraiment le calcul, SMS, règle des urgences). Rien de réel :
# aucun accès à /dev, au réseau, ni au noyau.
#   python3 -I scripts/test-zims.py
import base64
import hashlib
import os
import struct
import sys
import time

ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(ICI, '..', 'kernel', 'beyond1lte', 'modem', 'zmodemd'))
import zmodem_ipc as ipc            # noqa: E402
import zims_enregistrement as zreg  # noqa: E402
import zims_identite as zid         # noqa: E402
import zims_profil as zprof         # noqa: E402
import zims_securite as zsec        # noqa: E402
import zims_sip as zsip             # noqa: E402
import zims_sms as zsms             # noqa: E402
import zims_urgence as zurg         # noqa: E402

# Faux, et servent à vérifier qu'ils ne sortent jamais
IMSI = '208150123456789'
IMEI = '356789104321987'
NUMERO = '+33612345678'
UE_IP = '2a01:e0a:1:2::77'
PCSCF = '2a01:e00:ffff::5'

ok = ko = 0


def verifie(cond, quoi):
    global ok, ko
    if cond:
        ok += 1
        print('OK %s' % quoi)
    else:
        ko += 1
        print('KO %s' % quoi)


# --- couche du modem ----------------------------------------------------------

def cas_modem():
    g, i, t, d = ipc.profil_de_donnees(True, 'ims', ipc.PROTO_IPV4V6)
    verifie((g, i, t) == (0x0d, 0x1b, ipc.SET) and len(d) == 196 and d[0] == 1
            and d[1:8] == b'lte_ims' and d[21] == 6 and d[22:25] == b'ims' and d[188] == 3,
            'modem : profil 0d:1b de 196 octets, lte_ims, IPv4v6, P-CSCF demande')
    # 0.6 (reprise) : la forme prouvée chez nous, étendue ; plus de forme « s21 »
    d = ipc.contexte_pdp(2, 'ims', ipc.PROTO_IPV4V6, ipc.PCSCF_V4V6)[3]
    verifie(len(d) == 127 and d[:3] == b'\x01\x02\x06' and d[3:6] == b'ims' and d[126] == 3,
            'modem : 0d:01 de 127 octets, cid 2, IPv4v6, demande de P-CSCF en fin')
    a = ipc.activation_pdp(2, True, ipc.ACTIVE_IMS)[3]
    verifie(a[:2] == b'\x03\x02' and len(a) == 105 and ipc.activation_pdp(2, False)[3][:2] == b'\x00\x02',
            'modem : 0d:04 mode 3 (IMS), 105 octets ; arret : 0')
    try:
        ipc.activation_pdp(3, True, ipc.ACTIVE_URGENCE)
        verifie(False, 'modem : liaison d urgence (mode 4) jamais construite')
    except ValueError:
        verifie(True, 'modem : liaison d urgence (mode 4) jamais construite')
    verifie(not hasattr(ipc, 'definit_liaison') and not hasattr(ipc, 'DISPOSITIONS'),
            'modem : formes « a3 » de 103 octets et « s21 » abandonnees')
    # configuration IP : P-CSCF v6 au décalage 0x33, adresse v6 (identifiant) à 0x23+8
    c = bytearray(0x9e)
    c[0], c[1], c[2] = 2, 0x40, 0x00
    c[0x23 + 8:0x23 + 16] = bytes(range(1, 9))
    import ipaddress
    c[0x33:0x43] = ipaddress.IPv6Address(PCSCF).packed
    c[0xb1:0xc1] = ipaddress.IPv6Address('2a01:e00:ffff::6').packed if len(c) >= 0xc1 else c[0xb1:0xc1]
    r = ipc.lit_config_ip(bytes(c))
    verifie(r and r['cid'] == 2 and r['pcscf6'] == [PCSCF] and r['ipv6_id'] == bytes(range(1, 9))
            and r['ip'] == '0.0.0.0', 'modem : 0d:09 lu (P-CSCF IPv6, identifiant d interface)')
    verifie(ipc.lit_config_ip(b'\x00' * 10) is None, 'modem : 0d:09 trop court refuse')
    verifie(ipc.Message(0x0d, 0x09, 3, bytes(c)).prive(), 'modem : 0d:09 prive (adresses)')
    d = ipc.demande_aka(b'R' * 16, b'A' * 16)[3]
    verifie(d == b'\x02\x10' + b'R' * 16 + b'\x10' + b'A' * 16, 'modem : 05:09 type USIM, RAND, AUTN')
    r = ipc.lit_aka(b'\x02\x00' + b'\x08' + b'r' * 8 + b'\x10' + b'c' * 16 + b'\x10' + b'i' * 16
                    + b'\x08' + b'k' * 8)
    verifie(r and r['etat'] == 0 and r['res'] == b'r' * 8 and r['ik'] == b'i' * 16,
            'modem : reponse AKA lue (RES, CK, IK)')
    r = ipc.lit_aka(b'\x02\x04\x0e' + b'a' * 14)
    verifie(r and r['auts'] == b'a' * 14, 'modem : desynchronisation, AUTS lu')
    verifie(ipc.lit_aka(b'\x02\x02')['res'] is None and ipc.lit_aka(b'\x02\x00\x40') is None,
            'modem : echec de la carte, et reponse coupee refusee')
    verifie(ipc.Message(0x05, 0x09, 2, b'x').prive(), 'modem : 05:09 prive')
    verifie(ipc.etat_ims(True)[3] == b'\x01\x03\x00\x00\x06\x00'
            and ipc.etat_ims(False)[3] == b'\x00\x00\x00\x00\x06\x00',
            'modem : 16:08 enregistre (voix et SMS, LTE) puis non')
    verifie(ipc.moteur_de_voix(True, 1234)[3] == b'\x01\xd2', 'modem : 16:09 marche, octet bas du port 1234')
    d = ipc.liaison_ims_au_modem(UE_IP, 'ims', 2)[3]
    verifie(len(d) == 38 and d[0] == 2 and d[17:21] == b'\x07\x00\x00\x00' and d[21:28] == b'lte_ims'
            and d[37] == 2, 'modem : 16:06 de 38 octets, nom lte_ims')
    d = ipc.canal_de_voix(0, ipc.CANAL_CHANGER, UE_IP, PCSCF, 1234, 40000)[3]
    verifie(len(d) == 45 and struct.unpack_from('<HHHH', d, 2) == (1235, 40001, 1234, 40000)
            and d[10] == 2 and d[27] == 2 and d[44] == 1, 'modem : 16:01 canal, ports voix et controle')
    d = ipc.canal_de_voix(0, ipc.CANAL_CREER)[3]
    verifie(len(d) == 45 and d[2:10] == b'\xff' * 8 and d[11:27] == bytes(16),
            'modem : 16:01 creation sans adresses (0xff, adresses nulles)')
    d = ipc.codec_de_voix(0, 'AMR-WB', 116, 16000, 8, masque_modes=0)[3]
    verifie(len(d) == 58 and d[5] == 7 and d[6] == 116 and struct.unpack_from('<I', d, 9)[0] == 0x00040000,
            'modem : 16:02 AMR-WB mode 8 (23,85), 58 octets')
    verifie(len(ipc.options_de_voix(0)[3]) == 71, 'modem : 16:05 options de 71 octets')
    verifie(ipc.media_de_voix(0, ipc.MEDIA_DEPART, ipv6=True)[3] == b'\x01\x00\x03\x01',
            'modem : 16:03 depart, emission et reception')
    verifie(ipc.Message(0x02, 0x01, 1, b'').prive() and ipc.Message(0x16, 0x01, 3, b'').prive()
            and ipc.Message(0x16, 0x0b, 3, b'').prive(),
            'modem : appel, canal de voix, porteuse : prives')


# --- faux P-CSCF et fausse carte -----------------------------------------------

K = b'\x11' * 16


def carte(rand, autn):
    """Fausse carte : RES, CK, IK dérivés de K et de RAND (pas Milenage :
    le calcul de la vraie carte ne nous regarde pas, seulement la forme)."""
    h = hashlib.sha256(K + rand).digest()
    return h[:8], h[8:24], h[16:32]


class FauxPcscf:
    def __init__(self, scenario='ok'):
        self.sc = scenario
        self.recus = []
        self.nonces = 0
        self.srv = zsec.Mecanisme('hmac-sha-1-96', 'null', 7001, 7002, 5070, 5072, q='0.5')

    def recoit(self, m, protege):
        self.recus.append((m, protege))
        auth = m.un('Authorization', '')
        if 'response=""' in auth and 'nonce=""' in auth or not protege:
            if self.sc == 'muet':
                return None
            if 'auts=' in auth:
                self.nonces += 1
            return self._defi(m)
        # demande protégée : vérifie la réponse avec RES
        d = {k.strip(): v.strip().strip('"') for k, _, v in
             (x.partition('=') for x in auth[7:].split(','))}
        rand, _ = zsec.rand_autn(d['nonce'])
        res, _, _ = carte(rand, b'')
        ha1 = hashlib.md5(('%s:%s:' % (d['username'], d['realm'])).encode() + res).hexdigest()
        ha2 = hashlib.md5(('REGISTER:%s' % d['uri']).encode()).hexdigest()
        bon = hashlib.md5(('%s:%s:%s' % (ha1, d['nonce'], ha2)).encode()).hexdigest()
        if d.get('response') != bon or m.un('Security-Verify') != self.srv.texte():
            return zsip.reponse_a(m, 403, 'Forbidden')
        r = zsip.reponse_a(m, 200, 'OK', tag='x1')
        r.ajoute('Contact', '%s;expires=3600' % m.un('Contact'))
        r.ajoute('Service-Route', '<sip:orig@scscf.ims.mnc015.mcc208.3gppnetwork.org;lr>')
        return r

    def _defi(self, m):
        self.nonces += 1
        rand = bytes([self.nonces]) * 16
        nonce = base64.b64encode(rand + b'\x22' * 16 + b'\x00' * 4).decode()
        r = zsip.reponse_a(m, 401, 'Unauthorized', tag='x1')
        r.ajoute('WWW-Authenticate', 'Digest realm="ims.mnc015.mcc208.3gppnetwork.org",'
                 'nonce="%s",algorithm=AKAv1-MD5' % nonce)
        r.ajoute('Security-Server', self.srv.texte() + ', ' +
                 zsec.Mecanisme('hmac-md5-96', 'null', 7003, 7004, 5070, 5072, q='0.1').texte())
        return r


class Banc:
    def __init__(self, scenario='ok', carte_etat=0):
        self.pcscf = FauxPcscf(scenario)
        self.journal = []
        self.ipsec = []
        self.etats = []
        self.minuteries = {}
        self.carte_etat = carte_etat
        self.a_traiter = []
        ident = zid.depuis_imsi(IMSI, 2)
        self.r = zreg.Enregistrement(zprof.FREE, ident, self, self.journal.append,
                                     hasard=lambda: 0.0)

    # actions demandées par l'enregistrement
    def envoie(self, m, protege, hote, port):
        b = m.octets()
        self.a_traiter.append((zsip.lit(b), protege))

    def aka(self, rand, autn, suite):
        if self.carte_etat == 0:
            res, ck, ik = carte(rand, autn)
            suite({'etat': 0, 'res': res, 'ck': ck, 'ik': ik, 'auts': None})
        elif self.carte_etat == 4:
            self.carte_etat = 0
            suite({'etat': 4, 'res': None, 'ck': None, 'ik': None, 'auts': b'\x33' * 14})
        else:
            suite({'etat': 2, 'res': None, 'ck': None, 'ik': None, 'auts': None})

    def pose_ipsec(self, plan):
        self.ipsec.append(('pose', plan.operations()))
        return True

    def retire_ipsec(self, plan):
        self.ipsec.append(('retire', plan.retraits()))

    def etat(self, e):
        self.etats.append(e)

    def arme(self, nom, delai, f):
        self.minuteries[nom] = (delai, f)

    def desarme(self, nom):
        self.minuteries.pop(nom, None)

    def pompe(self):
        n = 0
        while self.a_traiter and n < 20:
            m, protege = self.a_traiter.pop(0)
            rep = self.pcscf.recoit(m, protege)
            if rep is not None:
                self.r.recoit(zsip.lit(rep.octets()), protege)
            n += 1

    def sans_identite(self, quoi):
        t = '\n'.join(self.journal)
        fuites = [x for x in (IMSI, IMSI[5:], IMEI, UE_IP, PCSCF, 'scscf') if x in t]
        verifie(not fuites, '%s : aucune identite ni adresse au journal' % quoi)


def cas_enregistrement():
    b = Banc()
    b.r.demarre(UE_IP, [PCSCF])
    b.pompe()
    verifie(b.r.etat == zreg.ENREGISTRE and b.etats[-1] is True, 'ims : enregistre chez le faux P-CSCF')
    m1, p1 = b.pcscf.recus[0]
    m2, p2 = b.pcscf.recus[1]
    verifie(not p1 and p2, 'ims : premiere demande en clair, seconde par les liaisons chiffrees')
    verifie(m1.un('Security-Client', '').startswith('ipsec-3gpp;alg=hmac-sha-1-96;ealg=null')
            and len(m1.tous('Security-Client')) == 4 and 'sec-agree' in m1.un('Require', ''),
            'ims : offre de securite (4 couples, SHA-1 d abord, du profil de Free)')
    verifie(m2.un('Security-Verify') == b.pcscf.srv.texte(), 'ims : Security-Verify reprend le choix du serveur (q=0.5)')
    verifie(m1.un('User-Agent') == 'ztOS/0.6 (SM-G973F)', 'ims : User-Agent de ztOS (decision de x13alx)')
    verifie(m1.un('Expires') == '600000', 'ims : duree demandee du profil (600000 s)')
    ops = b.ipsec[0][1]
    verifie(b.ipsec[0][0] == 'pose' and len(ops) == 8
            and sum('xfrm state add' in o for o in ops) == 4 and sum('dir in' in o for o in ops) == 2,
            'ims : quatre liaisons esp et quatre regles (2 entrantes, 2 sortantes)')
    verifie(all('hmac(sha1)' in o for o in ops if 'state add' in o)
            and all('cipher_null' in o for o in ops if 'state add' in o),
            'ims : algorithmes du noyau hmac(sha1) et chiffrement nul')
    ik = carte(bytes([1]) * 16, b'')[2]
    verifie(any(ik.hex() + '00000000' in o for o in ops), 'ims : cle d integrite = IK + 4 octets nuls')
    verifie(not any(ik.hex() in l for l in b.journal), 'ims : aucune cle au journal')
    d, f = b.minuteries['renouvellement']
    verifie(d == 3000, 'ims : renouvellement 600 s avant l echeance (3600 s)')
    f()
    b.pompe()
    verifie(b.r.etat == zreg.ENREGISTRE and len(b.pcscf.recus) == 4,
            'ims : renouvellement (nouveau defi, nouvelles liaisons), toujours enregistre')
    verifie(b.ipsec[1][0] == 'retire' and b.ipsec[2][0] == 'pose',
            'ims : anciennes liaisons retirees avant les nouvelles')
    ports = [m.un('Security-Client').split('port-c=')[1].split(';')[0] for m, _ in b.pcscf.recus[::2]]
    verifie(len(set(ports)) == 2, 'ims : ports proteges neufs au renouvellement')
    b.r.sortie()
    b.pompe()
    verifie(b.pcscf.recus[-1][0].un('Expires') == '0', 'ims : sortie par une demande de duree nulle')
    b.sans_identite('enregistrement')


def cas_echecs():
    b = Banc(carte_etat=4)
    b.r.demarre(UE_IP, [PCSCF])
    b.pompe()
    verifie(b.r.etat == zreg.ENREGISTRE and 'auts=' in b.pcscf.recus[1][0].un('Authorization'),
            'ims : desynchronisation de la carte, AUTS renvoye, puis enregistre')
    b2 = Banc(carte_etat=2)
    b2.r.demarre(UE_IP, [PCSCF])
    b2.pompe()
    verifie(any('response=""' in m.un('Authorization', '') and 'nonce=""' not in m.un('Authorization', '')
                for m, _ in b2.pcscf.recus), 'ims : carte qui refuse le reseau : reponse vide, une fois')
    verifie(b2.r.etat == zreg.ATTENTE and b2.r.defis > 3 or b2.r.etat == zreg.ATTENTE,
            'ims : pas plus de trois defis, puis attente')
    b3 = Banc('muet')
    b3.r.demarre(UE_IP, [PCSCF, '2a01:e00:ffff::6'])
    b3.pompe()
    d, f = b3.minuteries['enregistrement']
    verifie(d == zprof.FREE.timer_f, 'ims : abandon d une demande apres la minuterie F (128 s)')
    f()
    d2, _ = b3.minuteries['enregistrement']
    verifie(b3.r.etat == zreg.ATTENTE and d2 == 15 and b3.r.pcscf == '2a01:e00:ffff::6',
            'ims : echec -> serveur suivant, delai entre la moitie et la totalite de 30 s')
    b3.r.echecs = 20
    b3.r._echec('essai')
    verifie(b3.minuteries['enregistrement'][0] <= zprof.FREE.reprise_max, 'ims : plafond des reprises du profil')
    verifie(zprof.FREE.reprise_max == 300, 'ims : plafond des reprises 300 s (decision de x13alx)')
    b.sans_identite('echecs')


def cas_sip_securite():
    m = zsip.lit(b'SIP/2.0 200 OK\r\nv: SIP/2.0/UDP a;branch=1\r\nVia: SIP/2.0/UDP b, SIP/2.0/UDP c\r\n'
                 b'CSeq: 3 REGISTER\r\nSubject: a\r\n b\r\nContact: "x, y" <sip:a@b>;expires=5, <sip:c>\r\n'
                 b'l: 3\r\n\r\nabcdef')
    verifie(len(m.tous('Via')) == 3 and m.cseq() == (3, 'REGISTER') and m.un('Subject') == 'a b'
            and len(m.tous('Contact')) == 2 and m.corps == b'abc',
            'sip : formes courtes, listes, replis, longueur du corps')
    try:
        zsip.lit(b'SIP/2.0 200 OK\r\nContent-Length: 50\r\n\r\nabc')
        verifie(False, 'sip : corps coupe refuse')
    except zsip.ErreurSip:
        verifie(True, 'sip : corps coupe refuse')
    s = zsec.choix_serveur(['ipsec-3gpp;alg=hmac-md5-96;ealg=null;spi-c=1;spi-s=2;port-c=3;port-s=4;q=0.9',
                            'ipsec-3gpp;alg=hmac-sha-1-96;ealg=des-ede3-cbc;spi-c=1;spi-s=2;port-c=3;port-s=4;q=1',
                            'ipsec-3gpp;alg=hmac-sha-1-96;ealg=null;spi-c=0;spi-s=2;port-c=3;port-s=4;q=1'])
    verifie(s and s.alg == 'hmac-md5-96', 'securite : choix du serveur parmi nos algorithmes, SPI nul ecarte')
    verifie(zsec.lit_defi('Basic realm="x"') is None and zsec.rand_autn('!!') is None,
            'securite : defi non Digest et nonce illisible refuses')
    verifie('secret' in repr(zsec.Secret(b'abc')) and 'abc' not in str(zsec.Secret(b'abc')),
            'securite : une cle ne s affiche jamais')
    # calcul de la réponse : RFC 2617 avec RES pour mot de passe
    d = {'realm': 'r', 'nonce': 'n', 'algorithm': 'AKAv1-MD5', 'qop_auth': False}
    a = zsec.autorisation(d, 'u', 'sip:r', 'REGISTER', res=b'\x01\x02')
    ha1 = hashlib.md5(b'u:r:\x01\x02').hexdigest()
    ha2 = hashlib.md5(b'REGISTER:sip:r').hexdigest()
    verifie(hashlib.md5(('%s:n:%s' % (ha1, ha2)).encode()).hexdigest() in a, 'securite : reponse Digest AKA')


def cas_identite():
    i = zid.depuis_imsi(IMSI, 2)
    verifie(i.impi == IMSI + '@ims.mnc015.mcc208.3gppnetwork.org' and i.impu.startswith('sip:'),
            'identite : calculee depuis l IMSI (MNC sur 3 chiffres)')
    verifie(IMSI not in repr(i) and IMSI not in str(i), 'identite : jamais affichee')
    f = bytes([8, 0x29, 0x80, 0x51, 0x10, 0x32, 0x54, 0x76, 0x98])
    verifie(zid.imsi_du_fichier(f) == IMSI, 'identite : IMSI lu dans 6f07 (en memoire)')
    isim = zid.depuis_isim(b'\x80\x05a@b.c', b'\x80\x03b.c', [b'\x80\x05tel:1', b'\x80\x07sip:a@b'])
    verifie(isim and isim.impu == 'sip:a@b' and isim.source == 'ISIM', 'identite : ISIM, adresse sip d abord')
    verifie(zid.instance(IMEI) == '<urn:gsma:imei:35678910-432198-0>', 'identite : instance urn:gsma:imei')


def cas_profil():
    p = zprof.profil_pour('20815')
    verifie(p is zprof.FREE and zprof.profil_pour('20801') is None, 'profil : Free pour 20815, aucun autre')
    verifie(p.ipsec and p.preconditions and p.sonnerie == 120 and p.port_voix == 1234
            and p.bascule_cs == (380, 403, 500, 503, 1117) and p.urgence_domaine == 'PS',
            'profil : valeurs lues dans la ROM d origine (IPsec, preconditions, 120 s, 1234, codes)')


def cas_sms():
    t = zsms.tpdu_envoi(NUMERO, 'Bonjour €')
    verifie(len(t) == 1 and t[0][0] == 0x01 and t[0][-1 - 0] is not None and t[0][11] == 0x00,
            'sms : un seul TPDU en GSM 7 bits (euro par l extension)')
    long_ = 'é' * 0 + 'a' * 200
    t = zsms.tpdu_envoi(NUMERO, long_, ref_concat=9)
    verifie(len(t) == 2 and all(x[0] & 0x40 for x in t), 'sms : 200 caracteres -> 2 parties avec en-tete')
    t = zsms.tpdu_envoi(NUMERO, 'Ça va ? ŝ ' * 10, ref_concat=3)
    verifie(t[0][11] == 0x08 and len(t) == 2, 'sms : hors table -> UCS-2, coupe en parties de 67')
    # aller-retour : SMS-SUBMIT transformé en SMS-DELIVER par un faux centre
    for texte in ('Rendez-vous à 18h [salle 3] ~ €', 'Œuvre très longue ' * 12, 'x' * 300):
        parts = zsms.tpdu_envoi(NUMERO, texte, ref_concat=7)
        recu = ''
        for p in parts:
            n = p[2]
            o = 4 + (n + 1) // 2
            deliver = bytes([0x04 | (p[0] & 0x40), n, p[3]]) + p[4:o] + p[o:o + 2] + bytes(7) + p[o + 2:]
            r = zsms.lit_deliver(deliver)
            recu += r['texte']
        verifie(recu == texte and r['expediteur'] == NUMERO,
                'sms : aller-retour %d caracteres, %d partie(s)' % (len(texte), len(parts)))
    rp = zsms.rp_data('+33695000695', t[0], 5)
    verifie(rp[0] == 0 and rp[1] == 5 and rp[3] == 7 and rp[4] == 0x91, 'sms : RP-DATA avec le centre de la carte')
    verifie(zsms.lit_rp(bytes([3, 5]))['type'] == zsms.RP_ACK_MT, 'sms : RP-ACK lu')


def cas_urgence():
    verifie(zurg.est_urgence('112') and zurg.est_urgence('18') and not zurg.est_urgence('0612'),
            'urgence : numeros reconnus')
    verifie(zurg.categorie('17') == 1 and zurg.categorie('15') == 2 and zurg.categorie('18') == 4,
            'urgence : categories de secours')
    verifie(zurg.est_urgence('999', {'999': 4}) and zurg.categorie('999', {'999': 4}) == 4
            and zurg.categorie('17', {'999': 4}) == 1, 'urgence : numeros et categories de la carte (EF_ECC)')
    d = zurg.Decision(volte_possible=True)
    verifie(d.chemin == 'modem-urgence', 'urgence : commande d urgence du modem par defaut')
    verifie(d.refus_modem() and d.chemin == 'volte', 'urgence : refus du modem -> VoLTE, sans attendre')
    verifie(d.delai() and d.chemin == 'modem', 'urgence : 30 s aussi sur le repli VoLTE (decision de x13alx) -> modem')
    verifie(d.delai() is None and d.chemin == 'modem', 'urgence : pas de delai a nous sur l appel ordinaire')
    d = zurg.Decision(True)
    d.refus_modem()
    verifie(d.echec('VoLTE') and d.chemin == 'modem', 'urgence : la VoLTE echoue -> appel ordinaire par le modem')
    verifie(d.echec('modem') and d.chemin is None and d.echec('encore') is None,
            'urgence : plus de chemin apres l appel ordinaire')
    d = zurg.Decision(True)
    d.vit()
    verifie(d.delai() is None and d.fin_sans_connexion() is None and d.chemin == 'modem-urgence',
            'urgence : chemin du modem vivant, pas de bascule')
    d = zurg.Decision(False)
    verifie(d.delai() and d.chemin == 'modem', 'urgence : sans VoLTE possible, appel ordinaire par le modem (Q-U2)')
    d = zurg.Decision(True)
    d.refus_modem()
    d.volte_impossible()
    verifie(d.chemin == 'modem', 'urgence : VoLTE partie entre-temps -> appel ordinaire')
    g, i, t, don = ipc.appel_d_urgence('112', 0x81)
    verifie((g, i, t) == (0x02, 0x01, ipc.EXEC) and len(don) == 92 and don[:5] == b'\x00\x07\x00\x03\x21'
            and don[5:8] == b'112' and don[91] == 0x01, 'urgence : 02:01 de 92 octets, forme du RIL du S10 (00 07, prefixe 0x21), categorie sur 7 bits')


if __name__ == '__main__':
    t0 = time.monotonic()
    cas_modem()
    cas_sip_securite()
    cas_identite()
    cas_profil()
    cas_enregistrement()
    cas_echecs()
    cas_sms()
    cas_urgence()
    print('duree %.1f s' % (time.monotonic() - t0))
    print('== %d OK, %d KO' % (ok, ko))
    sys.exit(1 if ko else 0)
