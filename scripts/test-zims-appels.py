#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# Essai à vide de la téléphonie de zmodemd, deuxième partie (0.6, lignes 4 à
# 8) : description des médias et EVS, transactions SIP, appels VoLTE sortant
# et entrant contre un faux réseau, SMS par SIP (au banc, non branchés), et
# depuis la reprise de la 0.6 (shell 15) le service Ims du démon de la 0.5.3
# en simulation et sur un faux modem : liaison IMS, routage, enregistrement,
# chemin des appels (VoLTE ou modem), ISIM. Rien de réel : ni /dev, ni
# réseau, ni noyau.
#   python3 -I scripts/test-zims-appels.py
import os
import shutil
import sys
import tempfile
import time

ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(ICI, '..', 'kernel', 'beyond1lte', 'modem', 'zmodemd'))
import zmodem_ipc as ipc            # noqa: E402
import zims_appel as zapp           # noqa: E402
import zims_messages as zmsg        # noqa: E402
import zims_profil as zprof         # noqa: E402
import zims_sdp as zsdp             # noqa: E402
import zims_sip as zsip             # noqa: E402
import zims_sms as zsms             # noqa: E402
import zims_transaction as ztr      # noqa: E402
import zims_urgence as zurg         # noqa: E402

# Faux, et servent à vérifier qu'ils ne sortent jamais au journal
NUMERO = '+33612345678'
UE_IP = '2a01:e0a:1:2::77'
PCSCF = '2a01:e00:ffff::5'
IMPU = 'sip:208150123456789@ims.mnc015.mcc208.3gppnetwork.org'
CENTRE = '+33695000695'
IMSI_BRUT = bytes([8, 0x29, 0x80, 0x51, 0x10, 0x32, 0x54, 0x76, 0x98])   # 208150123456789

ok = ko = 0


def verifie(cond, quoi):
    global ok, ko
    if cond:
        ok += 1
        print('OK %s' % quoi)
    else:
        ko += 1
        print('KO %s' % quoi)


def propre(journal, quoi):
    t = '\n'.join(journal)
    verifie(not any(x in t for x in (NUMERO, NUMERO[1:], UE_IP, PCSCF, '208150123456789', CENTRE)),
            '%s : ni numero, ni adresse, ni identite au journal' % quoi)


class Horloge:
    """Minuteries nommées, déclenchées à la main."""

    def __init__(self):
        self.t = 0.0
        self.m = {}

    def arme(self, nom, delai, f):
        self.m[nom] = (self.t + delai, f)

    def desarme(self, nom):
        self.m.pop(nom, None)

    def avance(self, dt):
        fin = self.t + dt
        while True:
            pret = sorted((t, n) for n, (t, f) in self.m.items() if t <= fin)
            if not pret:
                break
            t, n = pret[0]
            self.t = t
            f = self.m.pop(n)[1]
            f()
        self.t = fin


# --- description des médias et EVS --------------------------------------------

OFFRE_EVS = ('v=0\r\no=- 1 1 IN IP6 2001:db8::88\r\ns=-\r\nc=IN IP6 2001:db8::88\r\nt=0 0\r\n'
             'm=audio 32424 RTP/AVP 112 104 101 100\r\nb=AS:49\r\n'
             'a=rtpmap:112 EVS/16000\r\na=fmtp:112 br=9.6-24.4;bw=nb-swb\r\n'
             'a=rtpmap:104 AMR-WB/16000/1\r\na=fmtp:104 mode-change-capability=2;max-red=0\r\n'
             'a=rtpmap:101 telephone-event/16000\r\na=rtpmap:100 telephone-event/8000\r\n'
             'a=ptime:20\r\na=maxptime:240\r\n'
             'a=curr:qos local none\r\na=curr:qos remote none\r\n'
             'a=des:qos mandatory local sendrecv\r\na=des:qos optional remote sendrecv\r\n'
             'a=sendrecv\r\nm=video 40000 RTP/AVP 99\r\na=rtpmap:99 H264/90000\r\n')


def cas_sdp():
    p = zprof.FREE
    o = zsdp.offre(p, UE_IP, 1234, 77)
    t = o.texte().decode()
    verifie('m=audio 1234 RTP/AVP 116 107 118 96 111 110' in t,
            'sdp : offre dans l ordre du profil de Free, sans EVS tant que le modem ne l a pas montre')
    verifie('a=des:qos mandatory local sendrecv' in t and 'a=des:qos optional remote sendrecv' in t
            and 'a=curr:qos local none' in t, 'sdp : conditions de qualite de l offre (IR.92 2.4.1)')
    verifie('b=AS:38' in t and 'b=RS:375' in t and 'a=fmtp:107 octet-align=1;' in t,
            'sdp : debits et AMR aligne du profil')
    o2 = zsdp.offre(p, UE_IP, 1234, 77, evs_modem=True)
    verifie(o2.codecs[0].nom == 'EVS' and o2.codecs[0].charge == 112 and 'br=5.9-24.4' in o2.codecs[0].fmtp,
            'sdp : EVS en tete quand le modem l accepte (debits de Free, ROM)')
    r = zsdp.lit(t.encode())
    verifie(r and [c.charge for c in r.codecs] == [116, 107, 118, 96, 111, 110] and r.qos.present
            and r.qos.distant_voulu == 'optional', 'sdp : relecture de notre offre')
    off = zsdp.lit(OFFRE_EVS.encode())
    rep = zsdp.reponse(p, off, UE_IP, 1236, 9)
    rt = rep.texte().decode()
    verifie(rep.codecs[0].nom == 'AMR-WB' and rep.codecs[0].charge == 104 and rep.codecs[1].charge == 101,
            'sdp : reponse a une offre EVS d abord : AMR-WB et ses touches 16 kHz, numeros d en face')
    verifie('m=video 0 RTP/AVP 99' in rt and rt.index('m=audio') < rt.index('m=video'),
            'sdp : flux video refuse a sa place (RFC 3264 6)')
    rep2 = zsdp.reponse(p, off, UE_IP, 1236, 9, evs_modem=True)
    verifie(rep2.codecs[0].nom == 'EVS', 'sdp : EVS pris quand le modem l accepte')
    reg = zsdp.reglage_media(rep, off, True, p)
    verifie(reg['codec'].charge == 104 and reg['charge_reception'] == 104 and reg['port_distant'] == 32424
            and reg['touches'].charge == 101 and reg['actif'], 'sdp : reglage du moteur de voix (appel entrant)')
    verifie(zsdp.lit(b'pas un sdp') is None, 'sdp : corps illisible refuse')


def cas_evs():
    g, i, t, d = ipc.codec_evs(1, 112, debits='5.9-24.4', bandes='nb-swb')
    verifie((g, i, t) == (0x16, 0x02, ipc.SET) and len(d) == 58 and d[5] == ipc.CODEC_EVS,
            'evs : message 16:02 de 58 octets, codec 0x0d (shannon.h)')
    verifie(int.from_bytes(d[35:39], "little") == 5900 and int.from_bytes(d[39:43], "little") == 24400,
            'evs : debits min et max en bit/s')
    verifie(ipc.EVS_AU_MODEM is False, 'evs : eteint tant que l essai E1 ne l a pas montre')
    verifie(len(ipc.codec_de_voix(1, 'AMR-WB', 116, 16000, 8)[3]) == 58, 'evs : AMR-WB inchange')


# --- transactions -------------------------------------------------------------

def demande(meth, cseq=1, branche=None, corps=b''):
    m = zsip.Message(meth, 'sip:x@ims')
    if branche:
        m.ajoute('Via', 'SIP/2.0/UDP 192.0.2.1:5060;branch=%s' % branche)
    m.ajoute('From', '<sip:a@ims>;tag=1')
    m.ajoute('To', '<sip:b@ims>')
    m.ajoute('Call-ID', 'c1')
    m.ajoute('CSeq', '%d %s' % (cseq, meth))
    m.corps = corps
    return m


def cas_transactions():
    h = Horloge()
    emis, journal, recus = [], [], []
    tr = ztr.Transactions(lambda o, r: emis.append((zsip.lit(o), r)) or True, h.arme, h.desarme,
                          journal.append, t1=0.5, t2=4.0)
    tr.via_hote, tr.via_port = UE_IP, 6000
    route = ztr.Route('client', PCSCF, 6100)
    tr.envoie(demande('MESSAGE'), route, recus.append)
    verifie(emis[0][0].un('Via').startswith('SIP/2.0/UDP [%s]:6000;branch=z9hG4bK' % UE_IP),
            'transactions : Via ajoute (port serveur protege)')
    h.avance(7.6)
    verifie(len(emis) == 5, 'transactions : retransmissions 0,5 1 2 4 s (minuterie E plafonnee a T2)')
    h.avance(30)
    verifie(recus == [None], 'transactions : fin sans reponse apres 64 T1')
    emis.clear()
    b = tr.envoie(demande('INVITE'), route, recus.append)
    r = zsip.reponse_a(emis[0][0], 100, 'Trying')
    tr.recoit(r, route)
    h.avance(10)
    verifie(len(emis) == 1, 'transactions : INVITE, plus de retransmission apres le 100')
    r = zsip.reponse_a(emis[0][0], 486, 'Busy Here', tag='t9')
    tr.recoit(r, route)
    ack = emis[-1][0]
    verifie(ack.methode == 'ACK' and ztr.branche(ack) == b and 'tag=t9' in ack.un('To')
            and ack.cseq() == (1, 'ACK'), 'transactions : ACK d un refus d INVITE, meme branche')
    tr.recoit(r, route)
    verifie(emis[-1][0].methode == 'ACK' and len(emis) == 3, 'transactions : ACK renvoye pour un refus repete')
    emis.clear()
    gros = demande('MESSAGE', corps=b'x' * 1400)
    tr.envoie(gros, route, recus.append)
    verifie(emis[0][1].tcp and 'SIP/2.0/TCP' in emis[0][0].un('Via'), 'transactions : plus de 1 300 octets : TCP')
    # serveur
    vus = []
    tr.sur_demande = lambda m, s: vus.append(m)
    d = demande('MESSAGE', branche='z9hG4bKs1')
    src = ztr.Route('serveur', PCSCF, 6100)
    tr.recoit(d, src)
    tr.repond(d, zsip.reponse_a(d, 200, 'OK'))
    n = len(emis)
    tr.recoit(d, src)
    verifie(len(vus) == 1 and len(emis) == n + 1 and emis[-1][0].code == 200,
            'transactions : demande repetee : derniere reponse renvoyee, une seule remontee')
    propre(journal, 'transactions')


# --- appels VoLTE contre un faux réseau ---------------------------------------

class BancAppels:
    def __init__(self, profil=zprof.FREE):
        self.h = Horloge()
        self.envoyes = []          # (message, sur_reponse)
        self.reponses = []         # (demande, réponse)
        self.hors = []
        self.journal = []
        self.changes = []
        self.media = []
        self.sons = []
        self.annulees = []
        self.ports = set()
        self.evs_modem = False
        self.ap = zapp.Appels(profil, self, self.journal.append)

    def envoie(self, m, f):
        self.envoyes.append((m, f))
        return 'z9hG4bKb%d' % len(self.envoyes)

    def repond(self, d, r):
        self.reponses.append((d, r))

    def hors_transaction(self, m):
        self.hors.append(m)

    def annule(self, b):
        self.annulees.append(b)

    def via(self):
        return UE_IP, 6000

    def enregistrement(self):
        return {'contact': '<sip:[%s]:6000>' % UE_IP, 'impu': IMPU, 'domaine': 'ims.mnc015.mcc208.3gppnetwork.org',
                'routes': ['<sip:[%s]:6100;lr>' % PCSCF], 'agent': 'ztOS/0.6 (SM-G973F)', 'pani': ''}

    def adresse(self):
        return UE_IP

    def media_ouvre(self, reg, suite):
        self.media.append(('ouvre', reg))
        suite(1)

    def media_modifie(self, canal, reg, suite):
        self.media.append(('modifie', reg))
        suite(True)

    def media_ferme(self, canal):
        self.media.append(('ferme', canal))

    def media_touche(self, canal, c):
        self.media.append(('touche', c))

    def port_libre(self):
        p = 1234 + 2 * len(self.ports)
        self.ports.add(p)
        return p

    def rend_port(self, p):
        self.ports.discard(p)

    def son(self, on):
        self.sons.append(on)

    def change(self, a):
        self.changes.append(a.etat)

    def arme(self, n, d, f):
        self.h.arme(n, d, f)

    def desarme(self, n):
        self.h.desarme(n)

    def dernier(self, meth):
        for m, f in reversed(self.envoyes):
            if m.methode == meth:
                return m, f
        return None, None


def reponse(dem, code, raison, tag='far1', sdp=None, **en_tetes):
    r = zsip.reponse_a(dem, code, raison, tag=tag)
    r.ajoute('Contact', '<sip:far@[2001:db8::88]:5060>')
    for k, v in en_tetes.items():
        r.ajoute(k.replace('_', '-'), v)
    if sdp:
        r.ajoute('Content-Type', 'application/sdp')
        r.corps = sdp.encode() if isinstance(sdp, str) else sdp
    return r


def sdp_en_face(local_pret, port=40000):
    return ('v=0\r\no=- 5 %d IN IP6 2001:db8::88\r\ns=-\r\nc=IN IP6 2001:db8::88\r\nt=0 0\r\n'
            'm=audio %d RTP/AVP 116 111\r\na=rtpmap:116 AMR-WB/16000/1\r\n'
            'a=fmtp:116 mode-change-capability=2; max-red=220\r\na=rtpmap:111 telephone-event/16000\r\n'
            'a=curr:qos local %s\r\na=curr:qos remote none\r\na=des:qos mandatory local sendrecv\r\n'
            'a=des:qos mandatory remote sendrecv\r\na=sendrecv\r\n' % (2 if local_pret else 1, port,
                                                                       'sendrecv' if local_pret else 'none'))


def cas_appel_sortant():
    b = BancAppels()
    ident = b.ap.compose(NUMERO)
    inv, f = b.dernier('INVITE')
    verifie(inv.uri == 'sip:%s@ims.mnc015.mcc208.3gppnetwork.org;user=phone' % NUMERO,
            'sortant : Request-URI d un numero international (24.229 5.1.2A.1.5)')
    verifie(inv.un('P-Preferred-Service') == zapp.MMTEL and '100rel' in inv.un('Supported')
            and 'precondition' in inv.tous('Supported') and inv.un('User-Agent') == 'ztOS/0.6 (SM-G973F)'
            and inv.un('Route').startswith('<sip:['), 'sortant : en-tetes de l INVITE (MMTEL, 100rel, conditions)')
    offre = zsdp.lit(inv.corps)
    verifie(offre and not offre.qos.local_pret and offre.port == 1234, 'sortant : offre, nos ressources pas pretes')
    f(reponse(inv, 100, 'Trying', tag=None))
    f(reponse(inv, 183, 'Session Progress', sdp=sdp_en_face(False), Require='100rel, precondition', RSeq='1'))
    pr, fpr = b.dernier('PRACK')
    verifie(pr is not None and pr.un('RAck') == '1 1 INVITE' and 'tag=far1' in pr.un('To')
            and pr.uri == 'sip:far@[2001:db8::88]:5060', 'sortant : PRACK du 183 fiable, dans le dialogue')
    fpr(reponse(pr, 200, 'OK'))
    verifie(b.dernier('UPDATE')[0] is None, 'sortant : pas d UPDATE sans porteuse de voix')
    b.ap.porteuse_de_voix(5, 1, True)
    up, fup = b.dernier('UPDATE')
    s = up and zsdp.lit(up.corps)
    verifie(s and s.qos.local_pret and s.version == offre.version + 1,
            'sortant : porteuse QCI 1 la : UPDATE, nos ressources pretes (RFC 3312)')
    fup(reponse(up, 200, 'OK', sdp=sdp_en_face(True)))
    f(reponse(inv, 180, 'Ringing'))
    verifie(b.ap.appels[ident].etat == zapp.SONNERIE_EN_FACE, 'sortant : 180 : sonnerie en face')
    f(reponse(inv, 200, 'OK', sdp=sdp_en_face(True), Session_Expires='1800;refresher=uac'))
    a = b.ap.appels[ident]
    verifie(a.etat == zapp.EN_COURS and b.hors and b.hors[-1].methode == 'ACK'
            and b.hors[-1].cseq() == (1, 'ACK'), 'sortant : 200 : ACK, appel en cours')
    ouv = [x for x in b.media if x[0] == 'ouvre']
    verifie(ouv and ouv[0][1]['codec'].nom == 'AMR-WB' and ouv[0][1]['port_distant'] == 40000
            and ouv[0][1]['charge_reception'] == 116 and b.sons[-1] is True,
            'sortant : moteur de voix ouvert (AMR-WB, 116), son de l appel demande')
    verifie('appel-1-session' in b.h.m, 'sortant : minuteur de session (nous rafraichissons)')
    b.ap.touche(ident, '5')
    verifie(('touche', '5') in b.media, 'sortant : touche vers le moteur de voix')
    b.ap.raccroche(ident)
    bye = b.dernier('BYE')[0]
    verifie(bye is not None and a.etat == zapp.FINI and ('ferme', 1) in b.media and b.sons[-1] is False,
            'sortant : raccroche : BYE, canal ferme, son rendu')
    propre(b.journal, 'sortant')


def cas_appel_echecs():
    b = BancAppels()
    i = b.ap.compose('0612345678')
    inv, f = b.dernier('INVITE')
    verifie(inv.uri.startswith('sip:0612345678;phone-context=ims.mnc015'),
            'echecs : numero national dans le contexte du domaine')
    f(reponse(inv, 503, 'Service Unavailable'))
    verifie(b.ap.appels[i].vers_cs, 'echecs : 503 : vers le circuit classique (codes de Free)')
    b = BancAppels()
    i = b.ap.compose(NUMERO)
    inv, f = b.dernier('INVITE')
    f(reponse(inv, 486, 'Busy Here'))
    verifie(not b.ap.appels[i].vers_cs and b.ap.appels[i].fin_code == 486, 'echecs : 486 : fin, pas de bascule')
    b = BancAppels()
    i = b.ap.compose(NUMERO)
    inv, f = b.dernier('INVITE')
    b.ap.raccroche(i)
    verifie(not b.annulees, 'echecs : pas de CANCEL avant une reponse provisoire (RFC 3261 9.1)')
    f(reponse(inv, 100, 'Trying', tag=None))
    verifie(b.annulees, 'echecs : CANCEL envoye des le 100')
    b = BancAppels()
    i = b.ap.compose(NUMERO)
    inv, f = b.dernier('INVITE')
    f(None)
    verifie(b.ap.appels[i].fin_code == 408 and b.ap.appels[i].vers_cs, 'echecs : reseau muet : 408, vers le circuit classique')


def invite_entrant(sdp):
    m = zsip.Message('INVITE', 'sip:[%s]:6000' % UE_IP)
    m.ajoute('Via', 'SIP/2.0/UDP [%s]:6100;branch=z9hG4bKin1' % PCSCF)
    m.ajoute('Record-Route', '<sip:[%s]:6100;lr>' % PCSCF)
    m.ajoute('From', '<tel:%s>;tag=caller1' % NUMERO)
    m.ajoute('To', '<%s>' % IMPU)
    m.ajoute('Call-ID', 'appel-entrant-1')
    m.ajoute('CSeq', '10 INVITE')
    m.ajoute('Contact', '<sip:caller@[2001:db8::88]:5060>')
    m.ajoute('P-Asserted-Identity', '<tel:%s>' % NUMERO)
    m.ajoute('Supported', '100rel, precondition, timer')
    m.ajoute('Content-Type', 'application/sdp')
    m.corps = sdp.encode()
    return m


def dans_dialogue(meth, cseq, local_tag, corps=None, **en_tetes):
    m = zsip.Message(meth, 'sip:[%s]:6000' % UE_IP)
    m.ajoute('Via', 'SIP/2.0/UDP [%s]:6100;branch=z9hG4bK%s%d' % (PCSCF, meth, cseq))
    m.ajoute('From', '<tel:%s>;tag=caller1' % NUMERO)
    m.ajoute('To', '<%s>;tag=%s' % (IMPU, local_tag))
    m.ajoute('Call-ID', 'appel-entrant-1')
    m.ajoute('CSeq', '%d %s' % (cseq, meth))
    for k, v in en_tetes.items():
        m.ajoute(k, v)
    if corps:
        m.ajoute('Content-Type', 'application/sdp')
        m.corps = corps.encode()
    return m


def cas_appel_entrant():
    b = BancAppels()
    src = ztr.Route('serveur', PCSCF, 6100)
    b.ap.demande(invite_entrant(OFFRE_EVS), src)
    codes = [r.code for _, r in b.reponses]
    r183 = b.reponses[-1][1]
    verifie(codes == [100, 183] and r183.un('RSeq') == '1' and 'precondition' in r183.tous('Require'),
            'entrant : 100 puis 183 fiable avec notre reponse')
    s = zsdp.lit(r183.corps)
    verifie(s.codecs[0].nom == 'AMR-WB' and s.qos.confirmer and 'm=video 0' in r183.corps.decode(),
            'entrant : AMR-WB choisi, confirmation des ressources demandee, video refusee')
    a = list(b.ap.appels.values())[0]
    verifie(a.etat == zapp.PREPARATION and not b.changes, 'entrant : pas encore montre (ressources)')
    b.h.avance(1.0)
    verifie(b.reponses[-1][1].code == 183, 'entrant : 183 repete jusqu au PRACK')
    b.ap.demande(dans_dialogue('PRACK', 11, a.tag_local, RAck='1 10 INVITE'), src)
    verifie(b.reponses[-1][1].code == 200, 'entrant : PRACK accepte')
    b.ap.demande(dans_dialogue('UPDATE', 12, a.tag_local, corps=sdp_en_face(True, 32424)), src)
    verifie(b.reponses[-1][1].code == 200 and b.reponses[-1][1].corps, 'entrant : UPDATE du reseau : 200 avec SDP')
    verifie(a.etat == zapp.PREPARATION, 'entrant : attend encore notre porteuse')
    b.ap.porteuse_de_voix(6, 1, True)
    verifie(b.reponses[-1][1].code == 180 and a.etat == zapp.ENTRANT and a.numero == NUMERO,
            'entrant : porteuse la : 180, le telephone sonne, numero de l appelant')
    b.ap.decroche(a.id)
    verifie(b.reponses[-1][1].code == 200 and a.etat == zapp.EN_COURS, 'entrant : decroche : 200')
    b.h.avance(0.6)
    verifie(b.reponses[-1][1].code == 200, 'entrant : 200 repete jusqu a l ACK')
    n = len(b.reponses)
    ack = dans_dialogue('ACK', 10, a.tag_local)
    b.ap.demande(ack, src)
    b.h.avance(5)
    verifie(len(b.reponses) == n and [x for x in b.media if x[0] == 'ouvre'],
            'entrant : ACK : plus de repetition, moteur de voix ouvert')
    b.ap.demande(dans_dialogue('BYE', 13, a.tag_local), src)
    verifie(b.reponses[-1][1].code == 200 and a.etat == zapp.FINI and ('ferme', 1) in b.media,
            'entrant : BYE en face : 200, fin, canal ferme')
    b2 = BancAppels()
    b2.ap.demande(invite_entrant(OFFRE_EVS), src)
    a2 = list(b2.ap.appels.values())[0]
    b2.ap.demande(dans_dialogue('PRACK', 11, a2.tag_local, RAck='1 10 INVITE'), src)
    c = dans_dialogue('CANCEL', 10, '')
    c.retire('Via')
    c.ajoute('Via', 'SIP/2.0/UDP [%s]:6100;branch=z9hG4bKin1' % PCSCF)
    b2.ap.demande(c, src)
    verifie([r.code for _, r in b2.reponses][-2:] == [200, 487] and a2.etat == zapp.FINI,
            'entrant : CANCEL : 200 et 487')
    b3 = BancAppels()
    b3.ap.demande(invite_entrant(OFFRE_EVS.replace('104 AMR-WB', '104 G722').replace('m=audio 32424 RTP/AVP 112 104',
                                                                                   'm=audio 32424 RTP/AVP 104')),
                  src)
    verifie(b3.reponses[-1][1].code == 488, 'entrant : aucun codec commun : 488')
    propre(b.journal + b2.journal, 'entrant')


# --- SMS par SIP --------------------------------------------------------------

class BancSms:
    def __init__(self):
        self.h = Horloge()
        self.envoyes, self.reponses, self.journal, self.recus, self.resultats = [], [], [], [], []
        self.ms = zmsg.Messages(self, self.journal.append)

    def envoie(self, m, f):
        self.envoyes.append((m, f))

    def repond(self, d, r):
        self.reponses.append(r)

    def enregistrement(self):
        return BancAppels.enregistrement(None)

    def centre(self):
        return CENTRE

    def recu(self, n, t):
        self.recus.append((n, t))

    def resultat(self, n, ok_):
        self.resultats.append(ok_)

    def arme(self, n, d, f):
        self.h.arme(n, d, f)

    def desarme(self, n):
        self.h.desarme(n)


def message_reseau(corps, cid='m1'):
    m = zsip.Message('MESSAGE', 'sip:[%s]:6000' % UE_IP)
    m.ajoute('Via', 'SIP/2.0/UDP [%s]:6100;branch=z9hG4bK%s' % (PCSCF, cid))
    m.ajoute('From', '<sip:smsc@ims.mnc015.mcc208.3gppnetwork.org>;tag=s1')
    m.ajoute('To', '<%s>' % IMPU)
    m.ajoute('Call-ID', cid)
    m.ajoute('CSeq', '1 MESSAGE')
    m.ajoute('P-Asserted-Identity', '<sip:smsc@ims.mnc015.mcc208.3gppnetwork.org>')
    m.ajoute('Content-Type', zsms.TYPE)
    m.corps = corps
    return m


def deliver(texte, concat=None):
    """SMS-DELIVER UCS-2 (de quoi essayer la réception)."""
    udh = b''
    if concat:
        udh = bytes([5, 0, 3]) + bytes(concat)
    ud = udh + texte.encode('utf-16-be')
    oa = bytes([0x0b, 0x91, 0x33, 0x16, 0x32, 0x54, 0x76, 0xf8])
    return bytes([0x40 if concat else 0x00]) + oa + bytes([0, 0x08]) + bytes(7) + bytes([len(ud)]) + ud


def rp_data_mt(mr, tpdu):
    return bytes([zsms.RP_DATA_MT, mr, 7, 0x91, 0x33, 0x96, 0x05, 0x60, 0x09, 0xf5, 0]) + bytes([len(tpdu)]) + tpdu


def cas_sms_sip():
    b = BancSms()
    texte = 'Rendez-vous à la gare à 18 h, n’oublie pas le billet ! ' * 2
    verifie(b.ms.envoie(NUMERO, texte), 'sms : envoi accepte')
    verifie(len(b.envoyes) == 2 and all(m.uri == 'tel:' + CENTRE and m.un('Content-Type') == zsms.TYPE
                                        and m.un('Request-Disposition') == 'no-fork' for m, _ in b.envoyes),
            'sms : deux MESSAGE vers le centre (UCS-2, 67 caracteres par partie)')
    mrs = [m.corps[1] for m, _ in b.envoyes]
    verifie(all(m.corps[0] == zsms.RP_DATA_MO for m, _ in b.envoyes) and mrs[0] != mrs[1],
            'sms : RP-DATA, une reference par partie')
    for m, f in b.envoyes:
        f(zsip.reponse_a(m, 202, 'Accepted'))
    verifie(not b.resultats, 'sms : 202 : pas encore de resultat (rapport attendu)')
    for mr in mrs:
        b.ms.demande(message_reseau(bytes([zsms.RP_ACK_MT, mr, 0x41, 1, 0]), 'a%d' % mr))
    verifie(b.resultats == [True] and b.reponses[-1].code == 200, 'sms : RP-ACK des deux parties : remis au centre')
    b2 = BancSms()
    b2.ms.envoie(NUMERO, 'court')
    m, f = b2.envoyes[0]
    f(zsip.reponse_a(m, 202, 'Accepted'))
    b2.ms.demande(message_reseau(bytes([zsms.RP_ERROR_MT, m.corps[1], 1, 21]), 'e1'))
    verifie(b2.resultats == [False], 'sms : RP-ERROR : en echec')
    b3 = BancSms()
    b3.ms.envoie(NUMERO, 'court')
    b3.h.avance(zmsg.ATTENTE_RAPPORT + 1)
    verifie(b3.resultats == [False], 'sms : pas de rapport a temps : en echec')
    # réception en deux parties
    b4 = BancSms()
    b4.ms.demande(message_reseau(rp_data_mt(7, deliver('Bonjour é ', (9, 2, 1))), 'r1'))
    verifie(not b4.recus and b4.envoyes and b4.envoyes[-1][0].corps[0] == zsms.RP_ACK_MO
            and b4.envoyes[-1][0].un('In-Reply-To') == 'r1'
            and b4.envoyes[-1][0].uri == 'sip:smsc@ims.mnc015.mcc208.3gppnetwork.org',
            'sms : partie recue : 200, RP-ACK vers la passerelle, In-Reply-To')
    b4.ms.demande(message_reseau(rp_data_mt(8, deliver('à demain €', (9, 2, 2))), 'r2'))
    verifie(b4.recus == [('+33612345678', 'Bonjour é à demain €')], 'sms : message long reassemble')
    b5 = BancSms()
    b5.ms.demande(message_reseau(rp_data_mt(9, deliver('début', (4, 3, 1))), 'r3'))
    b5.h.avance(zmsg.ATTENTE_PARTIES + 1)
    verifie(b5.recus and b5.recus[0][1].startswith('début'), 'sms : parties manquantes : remis quand meme, marque')
    enr = bytes(range(12)) + bytes([0xfd]) + bytes(12) + bytes([7, 0x91, 0x33, 0x96, 0x05, 0x00, 0x96, 0xf5]) \
        + bytes(4) + bytes([0, 0, 0])
    verifie(zmsg.centre_de_smsp(enr) == CENTRE, 'sms : centre de messages lu dans EF_SMSP')
    propre(b.journal + b4.journal, 'sms')


# --- services du démon (0.6, reprise sur le démon de la 0.5.3) ---------------

class FauxAppelsVolte:
    """À la place de zims_appel.Appels, pour essayer la jonction avec le
    service Appels du démon (chemin, état, commandes)."""

    def __init__(self):
        self.faits = []
        self.prochain = 1

    def compose(self, numero):
        self.faits.append(('compose', numero))
        self.prochain += 1
        return self.prochain - 1

    def decroche(self, ident):
        self.faits.append(('decroche', ident))
        return True

    def raccroche(self, ident):
        self.faits.append(('raccroche', ident))
        return True

    def touche(self, ident, c):
        self.faits.append(('touche', ident, c))
        return True

    def perdu(self):
        self.faits.append(('perdu',))


def demon(mode, dossier, carte=None):
    import zmodemd as zd
    import zims_reseau as zres
    journal = []
    # le côté Linux toujours en simulation dans les essais : jamais d'ip ni de prise
    linux = zres.Linux(journal.append, reel=False)
    d = zd.Demon(None, None, dossier, dossier, os.path.join(dossier, 'status'), journal=journal.append,
                 prevenir=lambda: None, gid_session=-1, telephonie=mode, linux=linux,
                 journal_appels=os.path.join(dossier, 'jx', 'calls'), dire=lambda *l: None)
    d.etat.gid = None
    d.fd_ipc = 99
    d.envois = []
    for s in d.services:
        s.en_ligne()

    def envoie(g, i, typ, donnees=b'', sur_reponse=None, sur_sim=None, sms=False):
        if carte is not None and (g, i) == (0x05, 0x05):
            return carte.envoie(g, i, typ, donnees, sur_reponse, sur_sim)
        d.envois.append(((g, i, typ, donnees), sur_reponse))
        return len(d.envois)
    d.envoie = envoie
    e = d.etat
    e.sim, e.plmn_carte, e.volte = 'ready', '20815', True
    e.donnees = {'etat': 'home', 'act': 0x07, 'domaine': 3, 'cause': 0, 'volte': True,
                 'urgence_ims': None, 'tac': None, 'cellule': None}
    return d, journal, linux


def config_ip(cid, ipv4, pcscf4):
    d = bytearray(0xb1 + 16 * 5)
    d[0] = cid
    d[1] = 0x01
    d[3:7] = bytes(int(x) for x in ipv4.split('.'))
    d[0x17:0x1b] = bytes(int(x) for x in pcscf4.split('.'))
    return bytes(d)


def config_ip6(cid, ident, pcscf6):
    import ipaddress
    d = bytearray(0x9a)
    d[0] = cid
    d[0x2b:0x33] = ident
    d[0x33:0x43] = ipaddress.IPv6Address(pcscf6).packed
    return bytes(d)


def cmds(d, depuis=0):
    return [(m[0], m[1]) for m, _ in d.envois[depuis:]]


def cas_telephonie():
    import zmodemd as zd
    import zmodem_ims as zims
    import zims_reseau as zres
    dossier = tempfile.mkdtemp(prefix='zims-')
    try:
        # --- né coupé
        d, j, _ = demon('arret', dossier)
        verifie(d.ims is None and not any(isinstance(s, zims.Ims) for s in d.services)
                and 'volte=available' in d.etat.texte() and 'call_path=' in d.etat.texte(),
                'demon arret : aucun service Ims ; volte=available (la cellule l annonce)')
        os.makedirs(os.path.join(dossier, 'ztos'))
        verifie(zd.mode_volte((os.path.join(dossier, 'ztos'),)) == 'arret', 'temoins : rien, arret')
        open(os.path.join(dossier, 'ztos', 'volte.simulation'), 'w').close()
        verifie(zd.mode_volte((os.path.join(dossier, 'ztos'),)) == 'simulation', 'temoins : volte.simulation')
        open(os.path.join(dossier, 'ztos', 'volte.on'), 'w').close()
        verifie(zd.mode_volte((os.path.join(dossier, 'ztos'),)) == 'reelle', 'temoins : volte.on l emporte')
        try:
            zd.Demon(None, None, dossier, dossier, os.path.join(dossier, 's3'), journal=j.append,
                     prevenir=lambda: None, gid_session=-1, telephonie='oui')
            verifie(False, 'demon : mode de telephonie inconnu refuse')
        except ValueError:
            verifie(True, 'demon : mode de telephonie inconnu refuse')

        # --- simulation : rien ne part
        d, j, _ = demon('simulation', dossier)
        d.ims.en_ligne()
        d.ims.carte_lue(IMSI_BRUT, 2)
        verifie(not d.envois and any('simulation W3 : 0d:01 SET, 127 octets' in x for x in j)
                and not any('W1' in x for x in j),
                'demon simulation : liaison IMS preparee, rien envoye au modem (W3 au journal, pas de 0d:1b)')
        propre(j, 'demon simulation')

        # --- reelle, faux modem, IPv4
        d, j, linux = demon('reelle', dossier)
        d.ims.en_ligne()
        d.ims.carte_lue(IMSI_BRUT, 2)
        verifie(cmds(d) == [(0x0d, 0x01)] and d.envois[0][0][3][:3] == b'\x01\x02\x06'
                and d.envois[0][0][3][3:6] == b'ims' and d.envois[0][0][3][126] == 3,
                'demon faux modem : conditions remplies : liaison IMS (cid 2, IPv4v6, P-CSCF demandes)')
        d.envois[0][1](ipc.GEN_OK)
        verifie(cmds(d)[-1] == (0x0d, 0x04) and d.envois[-1][0][3][:2] == b'\x03\x02'
                and len(d.envois[-1][0][3]) == 105, 'demon faux modem : activation en mode 3 (IMS), 105 octets')
        n = len(d.envois)
        d.ims.message(ipc.Message(0x0d, 0x09, ipc.EVENT, config_ip(1, '10.64.7.9', '10.170.0.6'), 0, 0))
        verifie(len(d.envois) == n and not d.ims.lien, 'demon : 0d:09 du cid 1 (donnees) laisse a Donnees')
        d.ims.message(ipc.Message(0x0d, 0x09, ipc.EVENT, config_ip(2, '10.170.1.2', '10.170.0.5'), 0, 0))
        verifie((0x16, 0x09) in cmds(d, n) and (0x16, 0x06) in cmds(d, n),
                'demon faux modem : adresse et P-CSCF recus : moteur de voix et liaison IMS au modem')
        verifie(d.ims.enr and d.ims.enr.etat == 'demande' and any('simulation : sip' in x for x in j),
                'demon faux modem : REGISTER parti (transport en simulation)')
        verifie(('W4', 'interface rmnet1 montee, table 102') in linux.ecrites,
                'demon faux modem : interface IMS dans sa table (W4, simulation)')
        l4 = zres.commandes_interface('rmnet1', {'ip': '10.170.1.2', 'mtu': 1400}, 102)
        verifie('route replace default dev rmnet1 table 102' in l4 and 'rule add from 10.170.1.2/32 table 102' in l4
                and not any(x.startswith('route replace default dev rmnet1') and 'table' not in x for x in l4),
                'routage IPv4 : route par defaut dans la table 102 et sa regle, rien dans la table principale')
        # enregistré : 16:08 voix seulement, volte=registered
        n = len(d.envois)
        d.ims.enregistrement_change(True)
        verifie(d.envois[n][0][:2] == (0x16, 0x08) and d.envois[n][0][3] == b'\x01\x01\x00\x00\x06\x00'
                and 'volte=registered' in d.etat.texte() and d.ims.pret(),
                'demon : enregistre : 16:08 (voix seulement, LTE), volte=registered')
        # la liaison coupée par le réseau : tout rendu, nouvel essai plus tard
        d.ims.message(ipc.Message(0x0d, 0x10, ipc.EVENT, bytes([2, 3, 0x24]), 0, 0))
        verifie(not d.ims.lien and 'ims-essai' in d.minuteries and 'volte=available' in d.etat.texte()
                and cmds(d)[-1] == (0x0d, 0x04) and d.envois[-1][0][3][:2] == b'\x00\x02',
                'demon : liaison IMS coupee : etat IMS dit, liaison arretee, nouvel essai arme')
        propre(j, 'demon faux modem')

        # --- reelle, IPv6 seule (le cas de Free)
        d, j, linux = demon('reelle', dossier)
        d.ims.carte_lue(IMSI_BRUT, 2)
        d.envois[0][1](ipc.GEN_OK)
        d.ims.message(ipc.Message(0x0d, 0x09, ipc.EVENT, config_ip6(2, bytes(range(1, 9)), PCSCF), 0, 0))
        e = [x for _, x in linux.ecrites]
        verifie(e[0] == 'reglages IPv6 de rmnet1 : accept_ra=1 accept_ra_defrtr=0 disable_ipv6=0'
                and 'interface rmnet1 montee, table 102' in e and 'route et regle IPv6 de rmnet1, table 102' in e,
                'routage IPv6 : annonces acceptees sans leur route par defaut ; route et regle dans la table 102')
        l6 = zres.commandes_interface('rmnet1', {'ip': '0.0.0.0', 'ipv6_id': bytes(range(1, 9))}, 102)
        r6 = zres.commandes_route_v6('rmnet1', '2001:db8::1', 102)
        verifie('-6 address replace fe80::0102:0304:0506:0708/64 dev rmnet1 scope link' in l6
                and not any('rule' in x or 'route' in x for x in l6)
                and r6 == ['-6 route replace default dev rmnet1 table 102', '-6 rule add from 2001:db8::1/128 table 102'],
                'routage IPv6 : lien local pose, puis route et regle (la branche oubliait la regle)')
        verifie(d.ims.adresse == '2001:db8::1' and d.ims.enr is not None and not any('2001:db8' in x for x in j),
                'IPv6 : adresse globale (simulee) prise, REGISTER parti, adresse jamais au journal')
        regles, reste = zres.commandes_descente('rmnet1', {'ip': '0.0.0.0', 'ipv6_id': b'x'}, 102, '2001:db8::1')
        verifie(regles == ['-6 rule del from 2001:db8::1/128 table 102']
                and reste == ['address flush dev rmnet1', 'link set dev rmnet1 down'],
                'routage : a la descente, regles retirees d abord, puis adresses et lien')
        linux.ecrites = []
        d.ims.carte_retiree()
        e = [x for _, x in linux.ecrites]
        verifie(d.ims.identite is None and 'regles de rmnet1 retirees' in e
                and 'reglages IPv6 de rmnet1 : disable_ipv6=1' in e and cmds(d)[-1] == (0x0d, 0x04)
                and 'ims-essai' not in d.minuteries,
                'carte retiree : liaison IMS rendue, IPv6 recoupe, identite oubliee')
        n = len(d.envois)
        d.ims.hors_ligne()
        verifie(len(d.envois) == n, 'modem perdu : rien envoye')
        propre(j, 'demon IPv6')

        # --- appels : le chemin
        d, j, _ = demon('reelle', dossier)
        d.ims.carte_lue(IMSI_BRUT, 2)
        d.ims.enr = object()
        d.ims.appels = fa = FauxAppelsVolte()
        d.ims.enregistre = True
        d.etat.volte_ims = 'registered'
        n = len(d.envois)
        d.commandes['call'](['06', '12', '34', '56', '78'])
        verifie(fa.faits == [('compose', '0612345678')] and len(d.envois) == n and d.etat.appel == 'dialing'
                and 'call_path=volte' in d.etat.texte(),
                'appel : enregistre : par la VoLTE, rien au modem, call_path=volte')
        d.appels.appel_volte(1, 'ringing', False, '', '', False, 0)
        d.appels.appel_volte(1, 'active', False, '', '', False, 0)
        verifie(d.etat.appel == 'active' and d.son.en_marche, 'appel VoLTE : actif, le son suit (SonDAppel)')
        d.commandes['dtmf'](['5'])
        verifie(fa.faits[-1] == ('touche', 1, '5') and len(d.envois) == n, 'appel VoLTE : touche par le moteur de voix')

        d.appels.message(ipc.Message(0x02, 0x02, ipc.EVENT, b'', 0, 0))
        verifie(d.etat.appel == 'active', 'appel VoLTE : un appel annonce par le modem ne le derange pas')
        d.commandes['hangup']([])
        verifie(fa.faits[-1] == ('raccroche', 1) and d.etat.appel == 'idle' and len(d.envois) == n
                and d.etat.resultat == 'ended' and 'call_path=' + chr(10) in d.etat.texte(),
                'appel VoLTE : raccroche par la VoLTE, rien au modem')
        verifie(open(os.path.join(dossier, 'jx', 'calls')).read().splitlines()[-1].startswith('out\t'),
                'appel VoLTE : historique de Telephone')
        # occupé, renvoi vers le circuit classique
        d.commandes['call'](['0612345678'])
        d.appels.appel_volte(2, 'fini', False, '', zims.fin_volte(486, 'Busy Here', True, False), False, 486)
        verifie(d.etat.appel == 'idle' and d.etat.resultat == 'busy', 'appel VoLTE : 486 -> busy')
        d.commandes['call'](['0612345678'])
        d.appels.appel_volte(3, 'fini', False, '', 'drop', True, 380)
        verifie(cmds(d)[-1] == (0x02, 0x01) and d.etat.appel == 'dialing' and 'call_path=modem' in d.etat.texte(),
                'appel VoLTE : 380 -> le meme appel par le modem')
        d.appels.statut(ipc.APPEL_LIBERE, ipc.FIN_NORMALE)
        # code de service : jamais par la VoLTE
        m = len(fa.faits)
        d.commandes['call'](['*#21#'])
        verifie(len(fa.faits) == m and cmds(d)[-1] == (0x02, 0x01), 'appel : un code * # va au modem')
        d.appels.statut(ipc.APPEL_LIBERE, ipc.FIN_NORMALE)
        verifie([zims.fin_volte(c, r, s, k) for c, r, s, k in
                 ((603, '', True, False), (404, '', True, False), (487, '', True, False), (0, 'raccroche', True, True),
                  (0, 'enregistrement IMS perdu', True, False), (500, '', True, False), (486, '', False, False))]
                == ['rejected', 'unassigned', 'ended', 'ended', 'drop', 'drop', 'ended'],
                'fin VoLTE : codes SIP vers les mots de call_result')
        # entrant par la VoLTE
        d.appels.appel_volte(9, 'incoming', True, NUMERO, '', False, 0)
        verifie(d.etat.appel == 'incoming' and d.etat.numero == NUMERO and 'call_path=volte' in d.etat.texte(),
                'appel VoLTE entrant : incoming, numero dans l etat')
        d.commandes['answer']([])
        verifie(fa.faits[-1] == ('decroche', 9) and d.appels.repondu, 'appel VoLTE entrant : decroche par la VoLTE')
        d.appels.appel_volte(9, 'active', True, NUMERO, '', False, 0)
        d.appels.appel_volte(10, 'incoming', True, '+33600000000', '', False, 0)
        d.minuteries.pop('appel-volte-refus')[1]()
        verifie(d.etat.appel == 'active' and fa.faits[-1] == ('raccroche', 10),
                'appel VoLTE entrant pendant un appel : refuse')
        d.appels.appel_volte(9, 'fini', True, NUMERO, 'ended', False, 0)
        verifie(open(os.path.join(dossier, 'jx', 'calls')).read().splitlines()[-1].startswith('in\t'),
                'appel VoLTE entrant : historique « in »')
        # urgence, enregistré : commande d'urgence du modem, refus -> VoLTE
        # ordinaire ; la VoLTE n'aboutit pas -> appel ordinaire par le modem
        n = len(d.envois)
        d.commandes['call'](['112'])
        verifie(cmds(d, n) == [(0x02, 0x01)] and d.envois[-1][0][3][1] == 7 and 'call_path=modem-urgence' in d.etat.texte(),
                'urgence, VoLTE enregistree : la commande d urgence du modem d abord')
        d.envois[-1][1](0x8010)
        verifie(fa.faits[-1] == ('compose', '112') and 'call_path=volte' in d.etat.texte() and d.etat.appel == 'dialing',
                'urgence : refus du modem -> appel VoLTE ordinaire vers le meme numero')
        d.appels.appel_volte(fa.prochain - 1, 'fini', False, '', 'drop', False, 503)
        verifie(cmds(d)[-1] == (0x02, 0x01) and d.envois[-1][0][3][1] == 1 and 'call_path=modem' in d.etat.texte()
                and d.etat.appel == 'dialing', 'urgence : la VoLTE n aboutit pas -> appel ordinaire par le modem')
        d.appels.statut(ipc.APPEL_LIBERE, 0x10)
        verifie(d.etat.appel == 'idle' and d.etat.resultat == 'drop', 'urgence : tout a echoue : fin, drop')
        # vague 2 (décision de x13alx) : la VoLTE de repli reste muette 30 s -> appel ordinaire
        d.commandes['call'](['112'])
        d.envois[-1][1](0x8010)
        ident = fa.prochain - 1
        verifie(fa.faits[-1] == ('compose', '112') and 'urgence' in d.minuteries
                and abs(d.minuteries['urgence'][0] - d.horloge() - zurg.DELAI_CHEMIN_MODEM) < 1,
                'urgence : repli VoLTE parti, 30 s armees sur lui aussi')
        d.minuteries.pop('urgence')[1]()
        verifie(fa.faits[-1] == ('raccroche', ident) and cmds(d)[-1] == (0x02, 0x01)
                and d.envois[-1][0][3][1] == 1 and 'call_path=modem' in d.etat.texte() and d.etat.appel == 'dialing'
                and 'urgence' not in d.minuteries,
                'urgence : VoLTE muette 30 s -> raccrochee, appel ordinaire par le modem (60 s au pire)')
        n = len(d.envois)
        d.appels.appel_volte(ident, 'fini', False, '', 'ended', False, 487)
        verifie(len(d.envois) == n and d.etat.appel == 'dialing' and 'call_path=modem' in d.etat.texte(),
                'urgence : la fin de la VoLTE abandonnee ne relance rien')
        d.appels.statut(ipc.APPEL_LIBERE, 0x10)
        # pas enregistré : par le modem, comme la 0.5.3
        d.ims.enregistre = False
        d.commandes['call'](['0612345678'])
        verifie(cmds(d)[-1] == (0x02, 0x01) and d.envois[-1][0][3][1] == 1 and 'call_path=modem' in d.etat.texte(),
                'appel : pas enregistre : par le modem')
        propre(j, 'appels')
    finally:
        shutil.rmtree(dossier)


# --- ISIM, P-Access-Network-Info ----------------------------------------------

IMPI = '208150123456789@ims.mnc015.mcc208.3gppnetwork.org'


def tlv(t):
    b = t.encode()
    return bytes([0x80, len(b)]) + b


class FausseCarte:
    """Répond aux SEC_RSIM_ACCESS comme une carte avec une ISIM."""

    def __init__(self, fichiers):
        self.f = fichiers          # id -> bytes (transparent) ou liste (enregistrements)
        self.vus = []

    def envoie(self, g, i, typ, donnees=b'', sur_reponse=None, sur_sim=None):
        cmd, typ_app = donnees[0], donnees[1]
        aid = donnees[3:3 + donnees[2]]
        fichier = int.from_bytes(donnees[19:21], 'little')
        p1, p2, p3 = donnees[34], donnees[35], donnees[36]
        self.vus.append((cmd, fichier, typ_app, aid))
        v = self.f.get(fichier)
        if v is None:
            return sur_sim((0x6a, 0x82, b''))
        if cmd == 0xc0:
            if isinstance(v, list):
                n = len(v[0])
                fcp = bytes([0x82, 5, 0x42, 0x21, 0, n, len(v)])
            else:
                fcp = bytes([0x80, 2, 0, len(v)])
            return sur_sim((0x90, 0, bytes([0x62, len(fcp)]) + fcp))
        if cmd == 0xb0:
            return sur_sim((0x90, 0, v[:p3]))
        if cmd == 0xb2:
            return sur_sim((0x90, 0, v[p1 - 1][:p3]) if p1 <= len(v) else (0x6a, 0x83, b''))


def cas_isim():
    import zmodemd as zd
    import zmodem_ims as zims
    import zims_identite as zid
    vide = bytes([0x80, 0]) + bytes(40)
    fichiers = {0x6f02: tlv(IMPI) + bytes(10), 0x6f03: tlv('ims.mnc015.mcc208.3gppnetwork.org'),
                0x6f04: [tlv('tel:' + NUMERO).ljust(60, b'\xff'), tlv('sip:' + IMPI).ljust(60, b'\xff'),
                         vide[:60]]}
    carte = FausseCarte(fichiers)
    j, res = [], []

    class D:
        journal = j.append
        envoie = carte.envoie
    zims.LectureIsim(D, 1, ipc.AID_ISIM + bytes([0xff, 0x33]), res.append).lance()
    i = res[0]
    verifie(i is not None and i.source == 'ISIM' and i.impi == IMPI and i.impu == 'sip:' + IMPI
            and i.impus[1] == 'tel:' + NUMERO and i.domaine.startswith('ims.mnc015'),
            'isim : IMPI, domaine, IMPU lus ; l URI sip d abord (shannond isim.cc)')
    verifie(all(t == 1 and a.startswith(ipc.AID_ISIM) for _, _, t, a in carte.vus)
            and [c for c, f, _, _ in carte.vus if f == 0x6f04] == [0xc0, 0xb2, 0xb2, 0xb2],
            'isim : lu dans l application ISIM (type du modem, AID), trois enregistrements d EF_IMPU')
    verifie(str(i) == '<identite IMS ISIM>' and not any(IMPI in x or NUMERO in x for x in j),
            'isim : identite jamais affichee, journal propre')
    carte2 = FausseCarte({0x6f02: tlv(IMPI), 0x6f04: [tlv('sip:' + IMPI)]})
    res2 = []

    class D2:
        journal = j.append
        envoie = carte2.envoie
    zims.LectureIsim(D2, 1, ipc.AID_ISIM, res2.append).lance()
    verifie(res2 == [None] and any('6f03 pas lu' in x for x in j),
            'isim : EF_DOMAIN absent : identite calculee depuis l IMSI')
    verifie(ipc.lit_fcp(bytes([0x62, 7, 0x82, 5, 0x42, 0x21, 0, 60, 4])) == (0, 60, 4)
            and ipc.lit_fcp(b'\x62\x04\x80\x02\x00\x2a') == (42, 0, 0) and ipc.lit_fcp(b'\x00') is None,
            'isim : lecture du FCP (TS 102 221 11.1.1.3)')
    dossier = tempfile.mkdtemp(prefix='zims-')
    try:
        # par le service Carte du démon : l'AID de l'ISIM pris dans 05:0f
        d, jj, _ = demon('reelle', dossier, FausseCarte(fichiers))
        c = d.services[0]
        c.en_ligne()
        c.lecture = True
        apps = bytes([2]) + bytes([1, 7]) + ipc.AID_USIM.ljust(16, b'\0') + bytes(6) \
            + bytes([5, 7]) + ipc.AID_ISIM.ljust(16, b'\0') + bytes(6)
        c.message(ipc.Message(0x05, 0x0f, ipc.RESP, apps, 0, 0))
        verifie(c.aid.startswith(ipc.AID_USIM) and c.isim[0] == 5 and c.isim[1].startswith(ipc.AID_ISIM),
                'carte : applications : USIM pour la carte, ISIM gardee pour l IMS')
        c.mnc = 2
        c._imsi((0x90, 0, IMSI_BRUT))
        verifie(d.ims.identite is not None and d.ims.identite.source == 'ISIM' and d.ims.aka_type == ipc.AKA_IMS
                and any('identite ISIM, defi a l ISIM' in x for x in jj),
                'isim : identite de l ISIM prise, defi AKA a l ISIM (type IMS, sim.cc akaType)')
        d2, j2, _ = demon('reelle', dossier)
        d2.ims.carte_lue(IMSI_BRUT, 2)
        verifie(d2.ims.identite.source == 'calculee depuis l IMSI' and d2.ims.aka_type == ipc.AKA_USIM,
                'isim : sans ISIM, identite calculee et defi a l USIM')
        d3, j3, _ = demon('reelle', dossier)
        d3.ims.carte_lue(IMSI_BRUT, 2, (5, ipc.AID_ISIM))
        verifie(d3.ims.identite is None, 'isim : lecture en cours (pas de reponse) : pas encore d identite')
        d3.ims.carte_retiree()
        verifie(d3.ims.identite is None, 'isim : carte retiree pendant la lecture : rien de garde')
        propre(jj + j2, 'isim demon')
    finally:
        shutil.rmtree(dossier)
    verifie(zid.depuis_isim(tlv(IMPI), tlv('ims.x'), [tlv('tel:+33')]) is None,
            'isim : sans URI sip, pas d identite ISIM')


def inscription(tac, eci, act=0x07):
    d = bytearray(18)
    d[0], d[1], d[2] = act, 3, 2
    d[6:10] = eci.to_bytes(4, 'little')
    d[11:13] = tac.to_bytes(2, 'little')
    d[13], d[14] = 1, 2
    return bytes(d)


def cas_pani():
    import zims_identite as zid
    import zims_reseau as zres
    verifie(zid.pani('11122', 0x33c4, 0x76b4321) == '3GPP-E-UTRAN-FDD;utran-cell-id-3gpp=1112233c476b4321',
            'pani : exemple de TS 24.229 7.2A.4.3 (MCC 111, MNC 22, TAC 33C4, ECI 76B4321)')
    verifie(zid.pani('208150', 0x1, 0x1) == '3GPP-E-UTRAN-FDD;utran-cell-id-3gpp=20815000010000001'
            and zid.pani('', 1, 1) == '' and zid.pani('20815', None, 1) == '',
            'pani : MNC a trois chiffres ; rien sans reseau ou sans TAC')
    r = ipc.lit_inscription(inscription(0xb8c4, 0x9752501))
    verifie(r['tac'] == 0xb8c4 and r['cellule'] == 0x9752501 and r['volte'] is True and r['urgence_ims'] is False,
            'pani : TAC et cellule lus dans l inscription (shannon.h, petit-boutiste)')
    dossier = tempfile.mkdtemp(prefix='zims-')
    emis = []
    vieux = zres.Transport.emet
    zres.Transport.emet = lambda self, o, route: emis.append(o) or True
    try:
        d, j, _ = demon('reelle', dossier)
        d.etat.operateur_code = '20815'
        d.etat.donnees = ipc.lit_inscription(inscription(0xb8c4, 0x9752501))
        d.etat.donnees['etat'] = 'home'
        d.ims.carte_lue(IMSI_BRUT, 2)
        d.envois[0][1](ipc.GEN_OK)
        d.ims.message(ipc.Message(0x0d, 0x09, ipc.EVENT, config_ip(2, '10.170.1.2', '10.170.0.5'), 0, 0))
        reg = [o for o in emis if o.startswith(b'REGISTER')]
        verifie(reg and b'P-Access-Network-Info: 3GPP-E-UTRAN-FDD;utran-cell-id-3gpp=20815b8c49752501' in reg[0],
                'pani : dans le REGISTER (24.229 annexe L.3.1.1, 5.1.2A.1.1)')
        verifie(not any('b8c4' in x or '9752501' in x for x in j), 'pani : la cellule jamais au journal')
        d.etat.donnees['act'] = 0x02
        verifie(d.ims.pani() == '', 'pani : rien hors de la 4G')
    finally:
        zres.Transport.emet = vieux
        shutil.rmtree(dossier)


def cas_son():
    b = BancAppels()
    verifie(b.sons == [], 'son : VoLTE : rien avant le moteur de voix')


if __name__ == '__main__':
    t0 = time.monotonic()
    cas_sdp()
    cas_evs()
    cas_transactions()
    cas_appel_sortant()
    cas_appel_echecs()
    cas_appel_entrant()
    cas_sms_sip()
    cas_telephonie()
    cas_isim()
    cas_pani()
    cas_son()
    print('duree %.1f s' % (time.monotonic() - t0))
    print('== %d OK, %d KO' % (ok, ko))
    sys.exit(1 if ko else 0)
