# SPDX-License-Identifier: GPL-2.0
# zmodemd, couche du modem : trames et messages de l'IPC Samsung (modem
# Shannon 5000 de l'Exynos 9820). ztOS beyond1lte, 0.5.2, 2026-12-12.
#
# Notre code. Formats recoupés sur trois sources lues en entier ou pour la
# partie utilisée (docs/versions/052-modem.md, section 2) :
#   - pulpoff/linux-beyond0lte e4852ec3, mobian/modem/cpd.py (S10e, en service) ;
#   - a3y17lte-mainline/external_libsamsung-ipc 81066b5, include/protocol.h,
#     gen.h, pwr.h, sec.h, net.h, disp.h, misc.h, gprs.h, shannon.h, framing.c ;
#   - les noms officiels de Replicant (mêmes en-têtes, jusqu'à 7ce1371).
#
# Cette couche ne sait rien de ce que le démon fait des messages : elle
# découpe, assemble, nomme, et dit lesquels portent une identité. Les
# services (SIM, réseau, signal ; plus tard l'IMS) sont au-dessus, dans
# zmodemd.py. C'est ce qui permettra d'ajouter la VoLTE sans toucher ici.
import struct

# Types (protocol.h l.31-40, libsamsung-ipc 81a412c). Envoyés : EXEC, GET,
# SET, CFRM, EVENT ; reçus, les mêmes nombres ont un autre sens : 1 INDI
# (indication), 2 RESP (réponse à une question), 3 NOTI (notification,
# envoyée par le modem de lui-même). Corrigé le 2026-12-13 : le journal
# disait « SET » pour les notifications du modem (cpd.py les nomme ainsi).
EXEC, GET, SET, CFRM, EVENT = 1, 2, 3, 4, 5
INDI, RESP, NOTI = 1, 2, 3
TYPE_NOM = {1: 'EXEC', 2: 'GET', 3: 'SET', 4: 'CFRM', 5: 'EVENT'}
TYPE_RECU = {1: 'INDI', 2: 'RESP', 3: 'NOTI'}

GROUPE_NOM = {0x01: 'PWR', 0x02: 'CALL', 0x04: 'SMS', 0x05: 'SEC', 0x06: 'PB',
              0x07: 'DISP', 0x08: 'NET', 0x09: 'SND', 0x0a: 'MISC', 0x0b: 'SVC',
              0x0c: 'SS', 0x0d: 'GPRS', 0x0e: 'SAT', 0x0f: 'CFG', 0x10: 'IMEI',
              0x11: 'GPS', 0x12: 'SAP', 0x16: 'IMS', 0x42: 'RFS', 0x80: 'GEN'}

# Commandes utilisées par ce lot (groupe << 8 | index)
PWR_PHONE_STATE = 0x0107          # pwr.h
SEC_PIN_STATUS = 0x0501           # sec.h
SEC_RSIM_ACCESS = 0x0505
SEC_SIM_ICC_TYPE = 0x0507
SEC_LOCK_INFORMATION = 0x0508     # sec.h l.37 : essais restants
SEC_SIM_ICCID = 0x050c            # shannon.h
SEC_SIM_APPS_INFO = 0x050f
DISP_ICON_INFO = 0x0701           # disp.h
DISP_RSSI_INFO = 0x0706
NET_PLMN_SEL = 0x0802             # net.h
NET_SERVING_NETWORK = 0x0803
NET_REGIST = 0x0805
NET_IDENTITY = 0x080c
MISC_ME_VERSION = 0x0a01          # misc.h
MISC_ME_IMSI = 0x0a02
MISC_ME_SN = 0x0a03
MISC_TIME_INFO = 0x0a05
CFG_VERSION = 0x0f3b              # cpd.py POWER_ON, premier message de rild
GPRS_LTE_ATTACH_APN_INFO = 0x0d14  # gprs.h l.63, cpd.py l.1029-1035
GEN_PHONE_RES = 0x8001            # gen.h
GEN_OK = 0x8000
GROUPE_SMS = 0x04                  # sms.h : 04:01 envoi … 04:06 DELIVER_REPORT ; zmodemd n'y écrit jamais

# Messages dont les données identifient la personne, la carte ou le lieu :
# jamais leur contenu dans un journal, seulement la longueur. Liste fermée,
# plus large que celle de cpd.py (l.21) : elle couvre aussi l'ICCID, les
# applications de la carte, l'authentification de l'IMS (VoLTE plus tard),
# le numéro, et la cellule (lieu).
PRIVE = {
    (0x0a, 0x02),   # IMSI
    (0x0a, 0x03),   # numéro de série : IMEI
    (0x05, 0x02), (0x05, 0x05), (0x05, 0x06), (0x05, 0x07),   # verrous, fichiers de la carte
    (0x05, 0x09),   # authentification AKA (IMS)
    (0x05, 0x0c), (0x05, 0x0f),   # ICCID, applications (AID)
    (0x08, 0x03), (0x08, 0x05),   # réseau servant (LAC), inscription (LAC, cellule, PCI) : le lieu
    (0x08, 0x06),   # numéro de l'abonné
    (0x02, 0x01), (0x02, 0x06), (0x04, 0x01), (0x04, 0x02),   # appels et SMS
    (0x02, 0x07), (0x02, 0x08),   # touches pendant l'appel : un code de messagerie, de banque
    (0x0c, 0x06),
    (0x10, 0x01), (0x10, 0x02),   # groupe IMEI
    (0x16, 0x06), (0x16, 0x20),   # adresse de la liaison IMS, infos SIM de l'IMS
}

EN_TETE_FMT = struct.Struct('<HBBBBB')   # longueur, mseq, aseq, groupe, index, type
EN_TETE_RFS = struct.Struct('<IBB')      # longueur, index, id
TAILLE_MAX_FMT = 0xffff
TAILLE_MAX_RFS = 0x80000                 # framing.h : SIPC_RFS_SIZE_LIMIT
TRANCHE_RFS = 2044                       # cpd.py l.28 : une case montante moins l'en-tête SIPC5


class Message:
    __slots__ = ('mseq', 'aseq', 'groupe', 'index', 'type', 'donnees')

    def __init__(self, groupe, index, typ, donnees=b'', mseq=0, aseq=0):
        self.groupe, self.index, self.type = groupe, index, typ
        self.donnees, self.mseq, self.aseq = bytes(donnees), mseq, aseq

    @property
    def commande(self):
        return (self.groupe << 8) | self.index

    def trame(self):
        n = EN_TETE_FMT.size + len(self.donnees)
        if n > TAILLE_MAX_FMT:
            raise ValueError('message trop long')
        return EN_TETE_FMT.pack(n, self.mseq, self.aseq, self.groupe, self.index,
                                self.type) + self.donnees

    def prive(self):
        # 05:01 de plus de 2 octets : la demande qui porte le code PIN
        # (l'état reçu en a 2, sec.h ipc_sec_pin_status_response_data)
        return (self.groupe, self.index) in PRIVE or \
            (self.commande == SEC_PIN_STATUS and len(self.donnees) > 2)

    def decrit(self, recu=False):
        """Une ligne de journal, sans identité. recu : message du modem
        (types INDI, RESP, NOTI), sinon envoyé (EXEC, GET, SET...)."""
        noms = TYPE_RECU if recu else TYPE_NOM
        nom = '%s %02x:%02x %s' % (GROUPE_NOM.get(self.groupe, '?'), self.groupe,
                                   self.index, noms.get(self.type, self.type))
        if self.prive():
            return '%s <%d octets>' % (nom, len(self.donnees))
        if self.commande == GEN_PHONE_RES and len(self.donnees) >= 5:
            g, i, t, code = struct.unpack_from('<BBBH', self.donnees)
            return '%s reponse a %02x:%02x : 0x%04x' % (nom, g, i, code)
        return '%s %s' % (nom, self.donnees[:24].hex())


def lit_fmt(octets):
    """Une lecture de umts_ipc0 rend une trame entière (le pilote la livre
    d'un bloc). Bornes vérifiées comme framing.c : longueur au moins
    l'en-tête, au plus ce qui a été lu ; le surplus est écarté."""
    if len(octets) < EN_TETE_FMT.size:
        raise ValueError('trame courte (%d)' % len(octets))
    n, ms, aseq, g, i, t = EN_TETE_FMT.unpack_from(octets)
    if n < EN_TETE_FMT.size or n > len(octets):
        raise ValueError('longueur incoherente (%d pour %d lus)' % (n, len(octets)))
    return Message(g, i, t, octets[EN_TETE_FMT.size:n], ms, aseq)


class AssembleurRfs:
    """Les demandes de fichiers du modem arrivent en morceaux : on les
    réassemble par la longueur de l'en-tête (cpd.py Rfs.feed)."""

    def __init__(self):
        self.tampon = b''

    def ajoute(self, octets):
        self.tampon += octets
        sortie = []
        while len(self.tampon) >= EN_TETE_RFS.size:
            n = EN_TETE_RFS.unpack_from(self.tampon)[0]
            if n < EN_TETE_RFS.size or n > TAILLE_MAX_RFS:
                self.tampon = b''
                raise ValueError('RFS : longueur %d rejetee' % n)
            if len(self.tampon) < n:
                break
            t, self.tampon = self.tampon[:n], self.tampon[n:]
            sortie.append((t[4], t[5], t[6:]))
        return sortie


def trames_rfs(index, ident, donnees):
    m = EN_TETE_RFS.pack(EN_TETE_RFS.size + len(donnees), index, ident) + donnees
    return [m[k:k + TRANCHE_RFS] for k in range(0, len(m), TRANCHE_RFS)]


# --- messages envoyés --------------------------------------------------------

def radio_normale():
    """PWR_PHONE_STATE, EXEC, 0x0202 : état normal, radio allumée
    (pwr.h IPC_PWR_PHONE_STATE_REQUEST_NORMAL ; cpd.py POWER_ON)."""
    return (0x01, 0x07, EXEC, b'\x02\x02')


def radio_basse():
    """État LPM (radio coupée), 0x0001 : pour le mode avion, plus tard."""
    return (0x01, 0x07, EXEC, b'\x01\x00')


# Ouverture après un démarrage du modem : celle de rild (cpd.py l.980-993),
# sans les trois questions qui rendent une identité (IMSI 0a:02, IMEI 0a:03,
# centre SMS 04:0a). Depuis le 2026-12-13, l'IMEI est demandé à part, par le
# service Identite de zmodemd.py (accord de x13alx) ; l'IMSI, jamais.
OUVERTURE = [
    (0x0f, 0x3b, GET, b'{"jver":"1.0"}'),
    radio_normale(),
    (0x08, 0x03, GET, b''),           # réseau servant
    (0x05, 0x01, GET, b''),           # état du code PIN
    (0x08, 0x02, GET, b''),           # mode de sélection
    (0x0a, 0x01, GET, b'\xff'),       # version du modem (pas une identité)
    (0x08, 0x05, GET, b'\xff\x03'),   # inscription données
    (0x08, 0x05, GET, b'\xff\x02'),   # inscription voix
]

ETAT_SIM = 'etat_sim'


def etat_pin():
    return (0x05, 0x01, GET, b'')


PIN_TYPE_PIN1 = 0x03                  # sec.h IPC_SEC_PIN_TYPE_PIN1


def code_pin_valide(code):
    """4 à 8 chiffres (3GPP TS 31.101 9.3 ; 8 : la taille du champ pin1)."""
    return 4 <= len(code) <= 8 and all(0x30 <= c <= 0x39 for c in code)


def demande_pin(code):
    """IPC_SEC_PIN_STATUS en SET : le code PIN1. Format de sec.h l.98-104
    (ipc_sec_pin_status_request_data, 19 octets : type, pin1_length,
    pin2_length, pin1[8], pin2[8]), rempli comme ipc_sec_pin_status_setup
    (samsung-ipc/sec.c l.26-56) ; envoyé ainsi par samsung-ril 73cde24
    (sim.c l.631 et l.642, ril_request_enter_sim_pin) et par ipc-modem
    (tools/ipc-modem/ipc-modem.c l.160-164). code : un bytearray, que
    l'appelant efface ; rend un bytearray, à effacer après l'envoi."""
    if not code_pin_valide(code):
        raise ValueError('code PIN : 4 a 8 chiffres')
    d = bytearray(19)
    d[0], d[1] = PIN_TYPE_PIN1, len(code)
    d[3:3 + len(code)] = code
    return (0x05, 0x01, SET, d)


def demande_essais():
    """IPC_SEC_LOCK_INFORMATION en GET pour PIN1 : magic 1, type PIN1
    (sec.h l.141-144 ; sec.c l.221-232 ipc_sec_lock_information_setup ;
    samsung-ril sim.c l.395-401). Non vérifié sur le Shannon 5000."""
    return (0x05, 0x08, GET, bytes([0x01, PIN_TYPE_PIN1]))


def lit_essais(d):
    """Réponse : unknown, type, key, retry_count (sec.h l.146-151) ;
    le nombre d'essais restants du PIN1, ou None."""
    if len(d) < 4 or d[1] != PIN_TYPE_PIN1 or d[3] > 15:
        return None
    return d[3]


# GEN_PHONE_RES à une demande de code (samsung-ril sim.c l.1286-1290)
PIN_FAUX, PIN_PLUS_D_ESSAI = 0x10, 0x0c


def inscription(domaine):
    """domaine 2 voix, 3 données (net.h IPC_NET_SERVICE_DOMAIN_*)."""
    return (0x08, 0x05, GET, bytes([0xff, domaine]))


def applications_sim():
    return (0x05, 0x0f, GET, b'')


def lecture_sim(commande, fichier, p1, p2, p3, aid=b'', type_app=0):
    """SEC_RSIM_ACCESS sur Shannon (shannon.h ipc_sec_rsim_aid_request_header ;
    même disposition que cpd.py rsim, l.392-402) : 37 octets."""
    chemin = [0x3f00] if (fichier >> 8) in (0x2f, 0x3f) else [0x3f00, 0x7fff]
    aid = bytes(aid[:16])
    d = bytes([commande, type_app, len(aid)]) + aid.ljust(16, b'\0')
    d += struct.pack('<HB', fichier, len(chemin))
    d += b''.join(struct.pack('<H', x) for x in chemin).ljust(12, b'\0')
    d += bytes([p1, p2, p3])
    return (0x05, 0x05, GET, d)


PROTO_IPV4, PROTO_IPV6, PROTO_IPV4V6 = 0x02, 0x05, 0x06   # shannon.h IPC_GPRS_PDP_TYPE_*


def apn_d_attache(apn, proto=PROTO_IPV4V6):
    """GPRS_LTE_ATTACH_APN_INFO, SET, 194 octets. Disposition de gprs.h
    (ipc_gprs_lte_attach_apn_info_data), octets de fin tels que rild les
    envoie (cpd.py l.1034 : auth 1, protocole en itinérance 6, 0)."""
    nom = apn.encode('ascii')
    if not nom or len(nom) > 100 or not all(0x21 <= c < 0x7f for c in nom):
        raise ValueError('APN invalide')
    d = bytes([1, 1, proto]) + nom.ljust(101, b'\0')
    d += bytes(16 + 4 + 2 + 1) + bytes(32) + bytes(32)
    d += bytes([1, proto, 0])
    assert len(d) == 194
    return (0x0d, 0x14, SET, d)


# --- IMEI (2026-12-13, accord de x13alx) ---------------------------------------

ME_SN_SERIAL_NUM = 0x01           # misc.h l.41 : IPC_MISC_ME_SN_SERIAL_NUM


def demande_imei():
    """IPC_MISC_ME_SN (misc.h l.33), GET, ipc_misc_me_sn_request_data : le
    type SERIAL_NUM seul (misc.h l.66-68 ; samsung-ril misc.c l.200-202 ;
    cpd.py l.991). Lecture seule."""
    return (0x0a, 0x03, GET, bytes([ME_SN_SERIAL_NUM]))


def luhn(chiffres):
    t = 0
    for k, c in enumerate(reversed(chiffres)):
        n = int(c) * (2 if k % 2 else 1)
        t += n - 9 if n > 9 else n
    return t % 10 == 0


def lit_imei(d):
    """ipc_misc_me_sn_response_data (misc.h l.70-74) : type, longueur,
    data[32]. -> (IMEI de 15 chiffres, SV de 2 chiffres ou ''), ou None.
    Les 15 premiers caractères, comme cpd.py l.483 sur ce modem ; samsung-ril
    (misc.c l.159-162) prend les deux derniers pour le SV. Publié seulement
    si les 15 chiffres passent la clé de Luhn (3GPP TS 23.003, 6.2.1)."""
    if len(d) < 2 or d[0] != ME_SN_SERIAL_NUM or d[1] > 32 or len(d) < 2 + d[1]:
        return None
    s = d[2:2 + d[1]].split(b'\0')[0]
    try:
        s = s.decode('ascii')
    except UnicodeDecodeError:
        return None
    if len(s) < 15 or not s[:15].isdigit() or not luhn(s[:15]):
        return None
    sv = s[-2:] if len(s) >= 17 and s[-2:].isdigit() else ''
    return s[:15], sv


# --- données mobiles (2026-12-13, lot D1 ; disposition revue le même jour) ---
# Dispositions de libsec-ril (IpcProtocol41::IpcTxDefinePdpContext et
# IpcTxSetPdpContext), lues par beyondx b05e159 : ztmetro/modemd/
# ztoscorenetworkingd.c l.1269-1283 et l.1387-1427, avec lesquelles TCP et
# UDP passaient (modem/README.md, « Mobile data works »). libsamsung-ipc
# gprs.h l.93-114 a le même ordre (enable, puis cid). L'ancienne disposition,
# tirée de cpd.py (S10e), mettait le cid d'abord et demandait IPv4v6 avec
# PAP : seul l'ICMP revenait (capture du 2026-12-13, docs/etudes/
# diagnostic-essais-053.md section 7), et l'arrêt demandait le cid 0.
# Noms : gprs.h l.33-48 ; ordre de samsung-ril data.c l.410-440 : 0d:04 à la
# réponse de 0d:01. Le modem ne connaît que le cid 1 (rmnet0, canal SIPC 10 ;
# les autres : 0x8001, cpd.py l.790).

GPRS_DEFINE_PDP_CONTEXT = 0x0d01
GPRS_PDP_CONTEXT = 0x0d04
GPRS_IP_CONFIGURATION = 0x0d09
GPRS_CALL_STATUS = 0x0d10
PRIVE.add((0x0d, 0x09))     # l'adresse donnée au téléphone


def contexte_pdp(cid, apn, proto=PROTO_IPV4):
    """0d:01 SET, 127 octets : 1 (enable), cid, type (2 : IPv4 seul), APN sur
    101 octets (100 utiles), adresse IPv6[16] et IPv4[4] à zéro, u16 0, u8 0
    (ztoscorenetworkingd.c l.1274-1275 et l.1387-1400)."""
    nom = apn.encode('ascii')
    if not nom or len(nom) > 100 or not all(0x21 <= c < 0x7f for c in nom):
        raise ValueError('APN invalide')
    d = bytes([1, cid, proto]) + nom.ljust(101, b'\0') + bytes(16 + 4 + 2 + 1)
    assert len(d) == 127
    return (0x0d, 0x01, SET, d)


def activation_pdp(cid, marche):
    """0d:04 SET, 105 octets : état (1 activer, 0 arrêter), cid, drapeaux u32
    (1 user, 2 password, 0x10 auth : ici 0), user[32], password[32], 32 x 0,
    auth (0 : aucune), 0, raison de l'arrêt (0) ; tout à zéro après le cid,
    sans PAP (APN sans identifiant ; ztoscorenetworkingd.c l.1276-1278,
    l.1403-1427)."""
    d = bytes([1 if marche else 0, cid]) + bytes(103)
    assert len(d) == 105
    return (0x0d, 0x04, SET, d)


def _ipv4(b):
    return '.'.join(str(x) for x in b)


def lit_config_ip(d):
    """0d:09 : cid @0, IPv4 @3, DNS @7 et @11, (IPv6 @35, DNS IPv6 @99 et
    @115 : D4), MTU le16 @152 (cpd.py pdp_cfg l.837-845). -> dict ou None."""
    if len(d) < 15:
        return None
    mtu = struct.unpack_from('<H', d, 152)[0] if len(d) >= 154 else 0
    dns = [x for x in (_ipv4(d[7:11]), _ipv4(d[11:15])) if x != '0.0.0.0']
    return {'cid': d[0], 'ip': _ipv4(d[3:7]), 'dns': dns, 'mtu': mtu or 1500}


def lit_etat_pdp(d):
    """0d:10 : cid, état (1 = actif), cause (cpd.py pdp_state l.868-880). Un
    arrêt peut être rendu avec le cid 0, état 3."""
    if len(d) < 3:
        return None
    return d[0], d[1], d[2]


# --- messages reçus ----------------------------------------------------------

# sec.h IPC_SEC_PIN_STATUS_* et facility_lock
def lit_etat_pin(d):
    """-> (état publié, détail pour le journal)."""
    if not d:
        return None
    st = d[0]
    verrou = d[1] if len(d) > 1 else 0
    if st in (0x00, 0x82, 0x83):
        return 'ready', 'prete (0x%02x)' % st
    if st == 0x80:
        return 'absent', 'pas de carte'
    if st == 0x81:
        return 'error', 'carte en erreur'
    if st == 0x03:
        if verrou == 0x02:
            return 'puk', 'code PUK demande'
        if verrou == 0x05:
            return 'bloquee', 'carte bloquee'
        return 'pin', 'code PIN demande'
    if st in (0x01, 0x04, 0x05, 0x06, 0x07, 0x08):
        return 'verrou', 'verrou de reseau ou d appareil (0x%02x)' % st
    if st == 0x02:
        return 'error', 'erreur interne de la carte'
    return 'inconnu', 'etat 0x%02x' % st


# net.h IPC_NET_REGISTRATION_STATUS_*, plus 7 : service limité (cpd.py l.1033)
ETAT_INSCRIPTION = {1: 'none', 2: 'home', 3: 'searching', 4: 'denied', 5: 'none',
                    6: 'roaming', 7: 'limited'}


def lit_inscription(d):
    """NET_REGIST (net.h ipc_net_regist_response_data, puis la suite de
    Shannon, shannon.h ipc_net_regist_response_ext_data). Le LAC, la
    cellule, le TAC et le PCI sont lus pour la longueur seulement : ils
    disent où est le téléphone, rien n'en sort."""
    if len(d) < 3:
        return None
    r = {'act': d[0], 'domaine': d[1], 'etat': ETAT_INSCRIPTION.get(d[2], 'none'),
         'cause': d[10] if len(d) > 10 else None,
         'volte': None, 'urgence_ims': None}
    if len(d) >= 15:
        r['volte'] = {1: True, 2: False}.get(d[13])
        r['urgence_ims'] = {1: True, 2: False}.get(d[14])
    return r


def technologie(act):
    """Accès radio -> l'icône. LTE : 0x07, 0x0a, 0x20, 0x21 (cpd.py act_at,
    l.362-367, sur ce modem) ; 3 à 6 : UMTS ; 0 à 2 : GSM. Non vérifié sur
    notre téléphone : à relire en séance (052-modem.md, essai T5)."""
    if act in (0x07, 0x0a, 0x20, 0x21):
        return '4G'
    if act in (0x03, 0x04, 0x05, 0x06):
        return '3G'
    if act in (0x00, 0x01, 0x02):
        return '2G'
    return ''


def lit_reseau_servant(d):
    """NET_SERVING_NETWORK : 3 octets, puis le PLMN sur 6 caractères
    (net.h ; cpd.py l.459-460 coupe au '#')."""
    if len(d) < 9:
        return None
    p = d[3:9].split(b'#')[0].split(b'\0')[0]
    p = p.decode('ascii', 'replace')
    return p if p.isdigit() and len(p) in (5, 6) else None


def lit_nom_reseau(d):
    """NET_IDENTITY : le nom, à partir de l'octet 5 (cpd.py l.461-462)."""
    if len(d) <= 5:
        return None
    n = d[5:].split(b'\0')[0].decode('utf-8', 'replace').strip()
    n = ''.join(c for c in n if c.isprintable() and c != '\t')
    return n[:39] or None


def barres(dbm, haut):
    """0 à 5 : haut = niveau des 5 barres, 12 dB par barre (seuils de
    ztoscorenetworkingd, repris par zcell.py bars_of)."""
    for n in range(5, 0, -1):
        if dbm >= haut - 12 * (5 - n):
            return n
    return 0


def lit_signal(d):
    """DISP_RSSI_INFO (disp.h : forme courte, un octet en -dBm ; forme LTE
    ipc_disp_rssi_info_lte_data). -> (barres, rssi_dbm, rsrp_dbm)."""
    if not d:
        return None
    rssi = d[0]
    rsrp = d[4] if len(d) >= 5 else 0
    if 44 <= rsrp <= 140:
        return barres(-rsrp, -77), (-rssi if 0 < rssi < 0xff else None), -rsrp
    if 0 < rssi < 0xff:
        return barres(-rssi, -66), -rssi, None
    return 0, None, None


def lit_version(d):
    """MISC_ME_VERSION : la version du logiciel du modem (32 octets)."""
    if len(d) < 2:
        return None
    v = d[1:33].split(b'\0')[0].decode('ascii', 'replace')
    return ''.join(c for c in v if c.isprintable())[:32] or None


def lit_reponse_generale(d):
    """GEN_PHONE_RES -> (commande visée, code)."""
    if len(d) < 5:
        return None
    g, i, t, code = struct.unpack_from('<BBBH', d)
    return (g << 8) | i, code


def lit_lecture_sim(d):
    """Réponse à SEC_RSIM_ACCESS : sw1, sw2, longueur, données (sec.h)."""
    if len(d) < 3:
        return None
    return d[0], d[1], d[3:3 + d[2]]


def lit_applications(d):
    """SEC_SIM_APPS_INFO (shannon.h) : nombre, puis par application type,
    longueur de l'AID, AID[16], états des codes, compteurs (24 octets)."""
    apps = []
    if not d:
        return apps
    for k in range(min(d[0], 10)):
        o = 1 + 24 * k
        if o + 24 > len(d):
            break
        apps.append((d[o], d[o + 2:o + 2 + min(d[o + 1], 16)]))
    return apps


AID_USIM = bytes.fromhex('a0000000871002')   # RID 3GPP + application USIM (TS 31.102)


def plmn_de_l_imsi(fichier_6f07, longueur_mnc):
    """Le MCC et le MNC seulement. Le reste de l'IMSI n'est jamais rendu ni
    gardé : on ne lit que les trois premiers octets utiles du fichier."""
    if len(fichier_6f07) < 4 or fichier_6f07[0] < 3:
        return None
    tete = fichier_6f07[1:4]          # octet de parité, puis 2 octets : 5 chiffres
    chiffres = ''.join('%d%d' % (x & 15, x >> 4) for x in tete)[1:]
    if longueur_mnc == 3:
        if len(fichier_6f07) < 5:
            return None
        chiffres += '%d' % (fichier_6f07[4] & 15)
        n = 6
    else:
        n = 5
    p = chiffres[:n]
    return p if p.isdigit() and len(p) == n else None


def longueur_mnc(fichier_6fad):
    """EF_AD (6fad), 4e octet, 4 bits bas : 2 ou 3 (TS 31.102 4.2.18)."""
    if len(fichier_6fad) >= 4 and (fichier_6fad[3] & 0x0f) in (2, 3):
        return fichier_6fad[3] & 0x0f
    return 2


# --- appels (2026-12-13, lot « appel entrant », A1) ---------------------------
# libsamsung-ipc 81a412c include/call.h (l.29-35 commandes, l.53-73 valeurs,
# l.98-122 structures) et samsung-ipc/call.c (ipc_call_list_*_extract) ;
# samsung-ril 73cde24 call.c (ipc_call_incoming, ril_request_answer : 02:04
# EXEC sans données, ril_request_hangup : 02:03 EXEC sans données,
# ipc_call_status, ipc_call_list : 02:06 GET sans données). Sur ce modem,
# l'octet 3 de 02:05 vu en appel réel : 1 en cours, 3 connecté, 4 libéré
# (beyondx b05e159, ztoscorenetworkingd.c l.1850-1861).

CALL_INCOMING = 0x0202
CALL_RELEASE = 0x0203
CALL_ANSWER = 0x0204
CALL_STATUS = 0x0205
CALL_LIST = 0x0206
APPEL_CONNECTE = 0x03             # IPC_CALL_STATUS_CONNECTED
APPEL_LIBERE = 0x04               # IPC_CALL_STATUS_RELEASED
FIN_NORMALE = 0x05                # IPC_CALL_END_CAUSE_NORMAL
FIN_REFUSEE = 0x2f                # IPC_CALL_END_CAUSE_REJECTED
# IPC_CALL_LIST_ENTRY_STATUS_* -> l'état publié (APPELS de zmodemd) ; un
# appel en attente (6) est un appel qui sonne pendant un autre
ETATS_DE_LA_LISTE = {1: 'active', 2: 'active', 3: 'dialing', 4: 'ringing',
                     5: 'incoming', 6: 'incoming'}
ENTREE_LISTE = struct.Struct('<BBBBBBBB')   # ipc_call_list_entry, puis le numéro


def demande_liste_appels():
    return (0x02, 0x06, GET, b'')


def decroche():
    return (0x02, 0x04, EXEC, b'')


# --- appel sortant et touches (2026-12-13, lot 053-appel-sortant) -------------
# libsamsung-ipc 81a412c include/call.h l.30, l.45-53, l.75-76, l.82-89,
# l.122-133 et samsung-ipc/call.c l.26-48, l.113-154 ; samsung-ril 73cde24
# call.c l.74-125 (ril_request_dial) et l.419-470 (une touche :
# ril_request_dtmf -> ril_request_dtmf_complete). 02:08 (IPC_CALL_CONT_DTMF,
# début et fin d'une touche tenue, l.537-649) n'est pas pris : Téléphone
# écrit une touche par appui, sans durée.
CALL_OUTGOING = 0x0201
CALL_BURST_DTMF = 0x0207
APPEL_VOIX = 0x01                  # IPC_CALL_TYPE_VOICE
IDENTITE_PAR_DEFAUT = 0x00         # IPC_CALL_IDENTITY_DEFAULT (clir 0 chez samsung-ril)
PREFIXE_AUCUN, PREFIXE_INTL = 0x00, 0x11   # IPC_CALL_PREFIX_* : 0x11 si le numéro commence par « + »
TAILLE_NUMERO_APPEL = 86           # ipc_call_outgoing_data.number[86]
TOUCHE_DEBUT = 0x01                # IPC_CALL_DTMF_STATUS_START
TOUCHES_DTMF = frozenset('0123456789*#')


def appel_sortant(numero):
    """ipc_call_outgoing_data, 91 octets (envoyée entière, comme
    samsung-ril) : unknown 0, type voix, identité par défaut, longueur,
    préfixe, numéro (« + » compris, comme ipc_call_outgoing_setup le
    copie) complété de zéros. 02:01 est dans PRIVE : le numéro n'est
    jamais au journal."""
    n = numero.encode('ascii')
    if not 1 <= len(n) <= TAILLE_NUMERO_APPEL:
        raise ValueError('longueur du numero')
    prefixe = PREFIXE_INTL if numero.startswith('+') else PREFIXE_AUCUN
    d = struct.pack('<BBBBB', 0, APPEL_VOIX, IDENTITE_PAR_DEFAUT, len(n), prefixe)
    return (0x02, 0x01, EXEC, d + n.ljust(TAILLE_NUMERO_APPEL, b'\0'))


def touche_dtmf(touche):
    """02:07 EXEC : ipc_call_burst_dtmf_request_header (count 1), puis une
    entrée (status START, tone), comme ril_request_dtmf_complete."""
    if len(touche) != 1 or touche not in TOUCHES_DTMF:
        raise ValueError('touche')
    return (0x02, 0x07, EXEC, bytes([1, TOUCHE_DEBUT, ord(touche)]))


def raccroche():
    return (0x02, 0x03, EXEC, b'')


def lit_etat_appel(d):
    """ipc_call_status_data : unknown, type, id, status, reason, end_cause.
    -> (status, end_cause ou None), ou None. 4 octets au moins, comme
    beyondx ; la cause seulement si elle y est."""
    if len(d) < 4:
        return None
    return d[3], (d[5] if len(d) >= 6 else None)


def lit_liste_appels(d):
    """ipc_call_list_header (count), puis count fois ipc_call_list_entry et
    son numéro (number_length octets, sans zéro final). -> liste de
    (état publié, numéro brut en texte), ou None si une borne est
    dépassée (libsamsung-ipc rend NULL : offset > size). Le numéro n'est
    rendu qu'à l'appelant : jamais au journal (PRIVE, 02:06)."""
    if len(d) < 1:
        return None
    n, k, sortie = d[0], 1, []
    for _ in range(n):
        if k + ENTREE_LISTE.size > len(d):
            return None
        _, _, _, _, statut, _, lg, _ = ENTREE_LISTE.unpack_from(d, k)
        k += ENTREE_LISTE.size
        if k + lg > len(d):
            return None
        numero = d[k:k + lg].split(b'\0')[0].decode('ascii', 'replace')
        k += lg
        sortie.append((ETATS_DE_LA_LISTE.get(statut, 'active'), numero))
    return sortie


# --- son de l'appel, côté modem (2026-12-13, A3, en simulation) ---------------
# libsamsung-ipc include/snd.h (l.29-38, l.44-54) ; samsung-ril sound.c ; et
# l'ordre, les longueurs et les valeurs de la RIL de Samsung sur ce modem,
# relevés par beyondx (ztoscorenetworkingd.c l.716-762, IpcProtocol41) :
#   09:09 EXEC [1]            horloge du son (IpcTxSndSetClockCtrl)
#   09:02 SET  [0]            micro ouvert : le modem garde la coupure d'un
#                             appel à l'autre
#   09:03 SET  [chemin, 0]    1 écouteur, 6 haut-parleur ; deux octets chez
#                             Samsung, un seul chez samsung-ril
#   09:01 SET  [type, niveau] 0x01 voix (écouteur), 0x11 haut-parleur ;
#                             niveau 4 chez beyondx
# Fin : 09:09 EXEC [0]. Aucun de ces messages n'est envoyé par zmodemd tant
# que x13alx n'a pas donné son accord (règle 11) : SonDAppel les journalise.

CHEMIN_ECOUTEUR, CHEMIN_HAUT_PARLEUR = 0x01, 0x06
VOLUME_VOIX, VOLUME_HAUT_PARLEUR = 0x01, 0x11


def horloge_son(marche):
    return (0x09, 0x09, EXEC, bytes([1 if marche else 0]))


def micro_coupe(coupe):
    return (0x09, 0x02, SET, bytes([1 if coupe else 0]))


def chemin_son(haut_parleur):
    return (0x09, 0x03, SET, bytes([CHEMIN_HAUT_PARLEUR if haut_parleur else CHEMIN_ECOUTEUR, 0]))


def volume_son(haut_parleur, niveau):
    return (0x09, 0x01, SET, bytes([VOLUME_HAUT_PARLEUR if haut_parleur else VOLUME_VOIX, niveau]))
