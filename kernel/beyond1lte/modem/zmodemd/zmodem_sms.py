# SPDX-License-Identifier: GPL-2.0
# zmodemd, SMS : les PDU (3GPP TS 23.040, alphabet de TS 23.038) et les
# messages IPC du groupe 04. ztOS beyond1lte, 0.5.3, 2026-12-13.
#
# Notre code. Lus en entier avant d'écrire :
#   - libsamsung-ipc 81a412c : include/sms.h, samsung-ipc/sms.c ;
#   - samsung-ril 73cde24 : sms.c ;
#   - omonullos-beyondx b05e159 : modem/ril/zsms.py, zsend.py, et
#     ztmetro/modemd/ztoscorenetworkingd.c (sms_decode, sms_join, sms_via_ipc) ;
#   - pulpoff/linux-beyond0lte e4852ec3 mobian/modem/cpd.py (S10e, même
#     famille de modem) : sms_in l.186-210, send_sms l.952-978 ;
#   - docs/etudes/etude-modem.md 13.3 (défauts de beyondx : alphabet GSM-7
#     incomplet, accents envoyés en UCS-2, pas de SMS en plusieurs parties).
# Ce module ne touche ni au modem ni au disque : il code et décode.
import struct

# --- alphabet GSM-7 (TS 23.038 6.2.1), table de base et d'extension ---------
BASE = ('@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ\x1bÆæßÉ !"#¤%&\'()*+,-./0123456789:;<=>?'
        '¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà')
assert len(BASE) == 128
EXTENSION = {0x0a: '\x0c', 0x14: '^', 0x28: '{', 0x29: '}', 0x2f: '\\', 0x3c: '[',
             0x3d: '~', 0x3e: ']', 0x40: '|', 0x65: '€'}
VERS_BASE = {c: k for k, c in enumerate(BASE) if k != 0x1b}
VERS_EXT = {c: k for k, c in EXTENSION.items()}
ESC = 0x1b


class PduIllisible(ValueError):
    pass


def septets(texte):
    """Le texte en septets GSM-7, ou None s'il faut l'UCS-2."""
    out = []
    for c in texte:
        if c in VERS_BASE:
            out.append(VERS_BASE[c])
        elif c in VERS_EXT:
            out += [ESC, VERS_EXT[c]]
        else:
            return None
    return out


def tasse(sept, decalage=0):
    """Septets tassés en octets ; decalage : bits de bourrage en tête
    (après un en-tête d'UDH, pour tomber sur une frontière de septet)."""
    bits, n, out = 0, decalage, bytearray()
    for s in sept:
        bits |= (s & 0x7f) << n
        n += 7
        while n >= 8:
            out.append(bits & 0xff)
            bits >>= 8
            n -= 8
    if n:
        out.append(bits & 0xff)
    return bytes(out)


def detasse(octets, nombre, premier=0):
    """Les septets premier .. nombre-1 des octets tassés."""
    v = int.from_bytes(octets, 'little')
    return [(v >> (7 * k)) & 0x7f for k in range(premier, nombre)]


def texte_gsm7(sept):
    out, esc = [], False
    for s in sept:
        if esc:
            out.append(EXTENSION.get(s, ' '))   # extension inconnue : une espace (23.038)
            esc = False
        elif s == ESC:
            esc = True
        else:
            out.append(BASE[s])
    return ''.join(out)


def bcd(chiffres):
    if len(chiffres) % 2:
        chiffres += 'F'
    return bytes(int(chiffres[k + 1] + chiffres[k], 16) for k in range(0, len(chiffres), 2))


def lit_bcd(b, n):
    out = []
    for k in range(n):
        d = (b[k // 2] >> (4 * (k % 2))) & 0xf
        if d <= 9:
            out.append('%d' % d)
        elif d == 0xa:
            out.append('*')
        elif d == 0xb:
            out.append('#')
    return ''.join(out)


# --- réception : SMS-DELIVER (23.040 9.2.2.1) ---------------------------------

def decode_deliver(pdu):
    """pdu : centre de messagerie (longueur en tête), puis le TPDU, comme
    le modem le donne dans 04:02 (samsung-ril sms.c l.296-319 le passe tel
    quel à Android ; zsms.py decode l.38). -> dict : numero, texte, pid,
    classe, partie (ref, total, numero) ou None, statut (True : rapport
    de remise). PduIllisible si tronqué ou incohérent."""
    try:
        return _decode(pdu)
    except (IndexError, struct.error) as e:
        raise PduIllisible('tronque (%s)' % type(e).__name__)


def _decode(b):
    if len(b) < 2:
        raise PduIllisible('trop court')
    i = 1 + b[0]
    premier = b[i]
    mti = premier & 3
    if mti == 2:
        return {'statut': True}          # SMS-STATUS-REPORT : rien à montrer
    if mti != 0:
        raise PduIllisible('pas un SMS-DELIVER (mti %d)' % mti)
    udhi = bool(premier & 0x40)
    i += 1
    n, ton = b[i], b[i + 1]
    i += 2
    nb = (n + 1) // 2
    adr = b[i:i + nb]
    if len(adr) != nb:
        raise PduIllisible('adresse tronquee')
    if ton & 0x70 == 0x50:                # alphanumérique, en GSM-7 (23.040 9.1.2.5)
        numero = texte_gsm7(detasse(adr, n * 4 // 7)).strip()
    else:
        numero = ('+' if ton & 0x70 == 0x10 else '') + lit_bcd(adr, n)
    i += nb
    pid, dcs = b[i], b[i + 1]
    i += 2 + 7                            # protocole, codage, horodatage du centre
    udl = b[i]
    ud = b[i + 1:]
    codage = codage_de(dcs)
    if codage == 'gsm7':
        if len(ud) < (udl * 7 + 7) // 8:
            raise PduIllisible('texte tronque')
    elif len(ud) < udl:
        raise PduIllisible('texte tronque')
    partie, lh = None, 0
    if udhi:
        lh = 1 + ud[0]
        if lh > len(ud):
            raise PduIllisible('en-tete tronque')
        partie = lit_udh(ud[1:lh])
    if codage == 'gsm7':
        texte = texte_gsm7(detasse(ud, udl, (lh * 8 + 6) // 7))
    elif codage == 'ucs2':
        corps = ud[lh:udl]
        if len(corps) % 2:
            corps = corps[:-1]
        texte = corps.decode('utf-16-be', 'replace')
    else:
        texte = '(message de %d octets, pas du texte)' % max(0, udl - lh)
    return {'statut': False, 'numero': numero, 'texte': texte, 'pid': pid,
            'partie': partie, 'codage': codage}


def codage_de(dcs):
    """23.038 4 : groupes 00xx (général) et 1111 ; le reste, GSM-7."""
    g = dcs >> 4
    if g in (0, 1, 2, 3):
        a = (dcs >> 2) & 3
        return {0: 'gsm7', 1: '8bits', 2: 'ucs2'}.get(a, 'gsm7')
    if g == 0xf:
        return '8bits' if dcs & 4 else 'gsm7'
    if g == 0xe:
        return 'ucs2'
    return 'gsm7'


def lit_udh(h):
    """Élément « SMS concaténé » (23.040 9.2.3.24.1, 8 bits ; .8, 16 bits)
    -> (ref, total, numero) ou None."""
    k = 0
    while k + 2 <= len(h):
        iei, ln = h[k], h[k + 1]
        v = h[k + 2:k + 2 + ln]
        if len(v) != ln:
            raise PduIllisible('element d en-tete tronque')
        if iei == 0 and ln == 3:
            ref, total, num = v[0], v[1], v[2]
        elif iei == 8 and ln == 4:
            ref, total, num = (v[0] << 8) | v[1], v[2], v[3]
        else:
            k += 2 + ln
            continue
        if total == 0 or num == 0 or num > total:
            return None                   # 23.040 : élément à ignorer
        return ref, total, num
    return None


# --- envoi : SMS-SUBMIT (23.040 9.2.2.2) ----------------------------------------

UN_GSM7, PART_GSM7 = 160, 153             # septets ; 153 avec l'en-tête de 6 octets
UN_UCS2, PART_UCS2 = 140, 134             # octets
PARTIES_MAX = 16


def decoupe(texte):
    """-> (codage, [morceaux]) : GSM-7 si tout le texte y est (accents
    français compris), sinon UCS-2 ; un morceau par partie, jamais une
    échappe GSM-7 ni une paire UTF-16 coupée."""
    s = septets(texte)
    if s is not None:
        if len(s) <= UN_GSM7:
            return 'gsm7', [s]
        out, cur = [], []
        k = 0
        while k < len(s):
            pas = 2 if s[k] == ESC else 1
            if len(cur) + pas > PART_GSM7:
                out.append(cur)
                cur = []
            cur += s[k:k + pas]
            k += pas
        out.append(cur)
        return 'gsm7', out
    u = texte.encode('utf-16-be')
    if len(u) <= UN_UCS2:
        return 'ucs2', [u]
    out, cur = [], b''
    k = 0
    while k < len(u):
        pas = 4 if 0xd8 <= u[k] <= 0xdb else 2
        if len(cur) + pas > PART_UCS2:
            out.append(cur)
            cur = b''
        cur += u[k:k + pas]
        k += pas
    out.append(cur)
    return 'ucs2', out


def submits(numero, texte, ref):
    """Les TPDU SMS-SUBMIT du texte (une partie, ou plusieurs avec l'en-tête
    « concaténé » 8 bits, ref modulo 256), comme zsend.tpdu l.20-31 et
    ztoscorenetworkingd sms_encode ; validité non donnée, MR 0 (le modem
    le pose). ValueError si le numéro est faux ou le texte trop long."""
    intl = numero.startswith('+')
    ch = numero[1:] if intl else numero
    if not ch.isdigit() or not ch.isascii() or not 3 <= len(ch) <= 20:
        raise ValueError('numero')
    if not texte:
        raise ValueError('texte vide')
    codage, morceaux = decoupe(texte)
    if len(morceaux) > PARTIES_MAX:
        raise ValueError('trop long')
    adr = bytes([len(ch), 0x91 if intl else 0x81]) + bcd(ch)
    dcs = 0x00 if codage == 'gsm7' else 0x08
    out = []
    total = len(morceaux)
    for k, m in enumerate(morceaux, 1):
        if total == 1:
            premier, udh = 0x01, b''
        else:
            premier, udh = 0x41, bytes([5, 0, 3, ref & 0xff, total, k])
        if codage == 'gsm7':
            if udh:
                ud = udh + tasse(m, 1)    # 6 octets d'en-tête = 48 bits : 1 bit de bourrage
                udl = 7 + len(m)
            else:
                ud = tasse(m)
                udl = len(m)
        else:
            ud = udh + m
            udl = len(ud)
        out.append(bytes([premier, 0x00]) + adr + bytes([0x00, dcs, udl]) + ud)
    return out


# --- messages IPC du groupe 04 (libsamsung-ipc include/sms.h) -----------------

TYPE_OUTGOING, TYPE_STATUS_REPORT = 0x02, 0x02     # sms.h l.52-54
MSG_MULTIPLE, MSG_SINGLE = 0x01, 0x02             # sms.h l.56-57
ACK_OK, ACK_MEMOIRE_PLEINE, ACK_ERREUR = 0x0000, 0x8080, 0x806f   # sms.h l.59-62


def lit_entrant(d):
    """04:02, ipc_sms_incoming_msg_header (sms.h l.83-90) : msg_type, type,
    sim_index (16 bits), id, longueur, puis le PDU (centre en tête).
    -> (type, id, pdu) ; pdu None si la longueur est incohérente
    (sms.c l.86-114). None sans en-tête."""
    if len(d) < 6:
        return None
    typ, ident, n = d[1], d[4], d[5]
    pdu = bytes(d[6:6 + n]) if 0 < n <= len(d) - 6 else None
    return typ, ident, pdu


def accuse(ident, ack):
    """04:06 EXEC, ipc_sms_deliver_report_request_data (sms.h l.116-122) :
    type 2, accusé (16 bits), id, 0 ; rempli comme samsung-ril sms.c
    l.542-545 et cpd.py l.192 (5 octets)."""
    return (0x04, 0x06, 0x01, struct.pack('<BHBB', TYPE_STATUS_REPORT, ack, ident, 0))


def demande_centre():
    """04:0a GET : le centre de messagerie de la carte (sms.c l.272 ; cpd.py
    l.473)."""
    return (0x04, 0x0a, 0x02, b'')


def lit_centre(d):
    """Réponse à 04:0a : longueur, puis l'adresse (sms.h l.124-126 ;
    cpd.py l.485 garde longueur et adresse)."""
    if not d or d[0] == 0 or d[0] > len(d) - 1 or d[0] > 11:
        return None
    return bytes(d[:1 + d[0]])


def envoi(centre, tpdu, plusieurs):
    """04:01 EXEC, ipc_sms_send_msg_request_header (sms.h l.67-72) : type
    OUTGOING, msg_type (MULTIPLE pour une partie d'un SMS concaténé, comme
    samsung-ril sms.c l.120-160), 0, longueur ; puis le centre (sa longueur
    en tête) et le TPDU (sms.c l.42-82 ; cpd.py l.962). Jamais sans centre :
    cpd.py l.959-960 envoie un octet 0 quand il n'en a pas, mais le modem du
    S10 le refuse (essai de x13alx du 2026-12-13 : 04:01 refusé 0x8001 ; envoi
    suivant, centre lu, accepté). zmodemd attend donc la réponse à 04:0a."""
    if not centre:
        raise ValueError('pas de centre de messagerie')
    corps = centre + tpdu
    if len(corps) > 255:
        raise ValueError('trop long pour un message')
    return (0x04, 0x01, 0x01, bytes([TYPE_OUTGOING, MSG_MULTIPLE if plusieurs else MSG_SINGLE,
                                     0, len(corps)]) + corps)


def lit_verdict(d):
    """04:01 du modem, ipc_sms_send_msg_response_data (sms.h l.74-80) :
    type, accusé (16 bits), id (TP-MR). cpd.py l.971-977 : bit 0x8000 nul,
    envoyé ; sinon cause RP (0x80xx). -> (ok, accuse) ou None."""
    if len(d) < 4:
        return None
    ack = struct.unpack_from('<H', d, 1)[0]
    return (ack & 0x8000) == 0, ack
