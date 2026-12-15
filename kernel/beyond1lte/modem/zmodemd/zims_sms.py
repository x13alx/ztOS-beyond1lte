# SPDX-License-Identifier: GPL-2.0
# zims : SMS par l'IMS (TS 24.341) : corps SIP MESSAGE
# application/vnd.3gpp.sms = RP-DATA (TS 24.011) autour d'un TPDU (TS 23.040).
# ztOS beyond1lte, 0.6, ligne 7.
#
# Notre code, après lecture de s21-modem 1cd7f76 src/sms_ims.py (323 l.). Ce
# que ce modèle ne fait pas et que nous faisons (reference/40 §8) : la table
# d'extension GSM (€, [, ]…), l'UCS-2 pour les accents hors table, et les
# messages en plusieurs parties (en-tête de concaténation, IEI 0x00).
# Ni numéro ni texte au journal : longueurs et références seulement.

BASE = ('@£$¥èéùìòÇ\nØø\rÅå'
        'Δ_ΦΓΛΩΠΨΣΘΞ\x1bÆæßÉ'
        ' !"#¤%&\'()*+,-./0123456789:;<=>?'
        '¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§'
        '¿abcdefghijklmnopqrstuvwxyzäöñüà')
EXT = {'\f': 0x0a, '^': 0x14, '{': 0x28, '}': 0x29, '\\': 0x2f, '[': 0x3c, '~': 0x3d,
       ']': 0x3e, '|': 0x40, '€': 0x65}
EXT_INV = {v: k for k, v in EXT.items()}
RP_DATA_MO, RP_DATA_MT, RP_ACK_MO, RP_ACK_MT, RP_ERROR_MT = 0x00, 0x01, 0x02, 0x03, 0x05
TYPE = 'application/vnd.3gpp.sms'


def septets(texte):
    """-> liste de septets, ou None si un caractère n'est pas dans la table."""
    out = []
    for c in texte:
        if c in EXT:
            out += [0x1b, EXT[c]]
        else:
            k = BASE.find(c)
            if k < 0:
                return None
            out.append(k)
    return out


def emballe(sept, decalage=0):
    """Septets -> octets ; `decalage` bits de remplissage en tête (après un
    en-tête de données qui ne tombe pas sur un septet)."""
    v, n, out = 0, decalage, bytearray()
    for s in sept:
        v |= s << n
        n += 7
        while n >= 8:
            out.append(v & 0xff)
            v >>= 8
            n -= 8
    if n:
        out.append(v & 0xff)
    return bytes(out)


def deballe(octets, nombre, decalage=0):
    v = int.from_bytes(octets, 'little') >> decalage
    s = [(v >> (7 * k)) & 0x7f for k in range(nombre)]
    out, esc = [], False
    for x in s:
        if esc:
            out.append(EXT_INV.get(x, ' '))
            esc = False
        elif x == 0x1b:
            esc = True
        else:
            out.append(BASE[x])
    return ''.join(out)


def _bcd(chiffres):
    d = chiffres.lstrip('+')
    if not d.isdigit():
        raise ValueError('numero invalide')
    p = d + ('F' if len(d) % 2 else '')
    return bytes((int(p[k + 1], 16) << 4) | int(p[k], 16) for k in range(0, len(p), 2)), len(d)


def _toa(numero):
    return 0x91 if numero.startswith('+') else 0x81


def decoupe(texte):
    """-> (codage, [morceaux]) : GSM 7 bits (160, ou 153 par partie) si tout
    est dans la table, sinon UCS-2 (70, ou 67 par partie)."""
    s = septets(texte)
    if s is not None:
        if len(s) <= 160:
            return 0x00, [texte]
        parts, cur, n = [], '', 0
        for c in texte:
            w = 2 if c in EXT else 1
            if n + w > 153:
                parts.append(cur)
                cur, n = '', 0
            cur += c
            n += w
        return 0x00, parts + [cur]
    u = texte.encode('utf-16-be')
    if len(u) <= 140:
        return 0x08, [texte]
    parts, cur = [], b''
    for k in range(0, len(u), 2):
        # ne pas couper une paire de substitution
        if len(cur) + 2 > 134 and not (0xdc <= u[k] <= 0xdf):
            parts.append(cur.decode('utf-16-be'))
            cur = b''
        cur += u[k:k + 2]
    return 0x08, parts + [cur.decode('utf-16-be')]


def tpdu_envoi(destinataire, texte, ref_concat=0, mr=0):
    """-> liste de TPDU SMS-SUBMIT (TS 23.040 §9.2.2.2), un par partie."""
    codage, parts = decoupe(texte)
    bcd, n = _bcd(destinataire)
    out = []
    for k, part in enumerate(parts):
        udh = b''
        if len(parts) > 1:
            udh = bytes([5, 0x00, 3, ref_concat & 0xff, len(parts), k + 1])
        fo = 0x01 | (0x40 if udh else 0)
        tete = bytes([fo, (mr + k) & 0xff, n, _toa(destinataire)]) + bcd + bytes([0, codage])
        if codage == 0x00:
            s = septets(part)
            if udh:
                rempl = (7 - (len(udh) * 8) % 7) % 7
                ud = udh + emballe(s, rempl)
                udl = (len(udh) * 8 + rempl) // 7 + len(s)
            else:
                ud, udl = emballe(s), len(s)
        else:
            ud = udh + part.encode('utf-16-be')
            udl = len(ud)
        out.append(tete + bytes([udl]) + ud)
    return out


def rp_data(smsc, tpdu, mr):
    """RP-DATA, mobile vers réseau (TS 24.011 §7.3.1.2)."""
    if smsc:
        b, _ = _bcd(smsc)
        da = bytes([len(b) + 1, _toa(smsc)]) + b
    else:
        da = b'\x00'
    return bytes([RP_DATA_MO, mr & 0xff, 0]) + da + bytes([len(tpdu)]) + tpdu


def rp_ack(mr):
    """Accusé d'un SMS reçu : RP-ACK avec un SMS-DELIVER-REPORT vide."""
    return bytes([RP_ACK_MO, mr & 0xff, 0x41, 2, 0x00, 0x00])


def lit_rp(corps):
    """-> dict : type, référence, et pour un RP-DATA reçu le TPDU."""
    if len(corps) < 2:
        return None
    t, mr = corps[0], corps[1]
    r = {'type': t, 'mr': mr}
    if t == RP_DATA_MT:
        o = 2
        for _ in range(2):          # adresse d'origine (le centre), puis de destination
            if o >= len(corps):
                return None
            o += 1 + corps[o]
        if o >= len(corps) or o + 1 + corps[o] > len(corps):
            return None
        r['tpdu'] = corps[o + 1:o + 1 + corps[o]]
    elif t == RP_ERROR_MT and len(corps) >= 4:
        r['cause'] = corps[3]
    return r


def lit_deliver(tpdu):
    """SMS-DELIVER -> dict(expediteur, texte, concat=(ref, total, numero) ou None)."""
    if len(tpdu) < 4 or tpdu[0] & 0x03 != 0:
        return None
    fo, nd, toa = tpdu[0], tpdu[1], tpdu[2]
    o = 3 + (nd + 1) // 2
    if len(tpdu) < o + 10:
        return None
    if toa & 0x70 == 0x50:
        exp = deballe(tpdu[3:o], nd * 4 // 7)
    else:
        exp = ('+' if toa == 0x91 else '') + ''.join('%x%x' % (b & 15, b >> 4) for b in tpdu[3:o]).replace('f', '')
    dcs, udl, ud = tpdu[o + 1], tpdu[o + 9], tpdu[o + 10:]
    concat, udh_n = None, 0
    if fo & 0x40 and ud:
        udh_n = ud[0] + 1
        k = 1
        while k + 1 < udh_n:
            iei, l = ud[k], ud[k + 1]
            if iei == 0x00 and l == 3:
                concat = (ud[k + 2], ud[k + 3], ud[k + 4])
            elif iei == 0x08 and l == 4:
                concat = ((ud[k + 2] << 8) | ud[k + 3], ud[k + 4], ud[k + 5])
            k += 2 + l
    if dcs & 0x0c == 0x08:
        texte = ud[udh_n:udl].decode('utf-16-be', 'replace')
    elif dcs & 0x0c == 0x00:
        rempl = (7 - (udh_n * 8) % 7) % 7 if udh_n else 0
        n = udl - (udh_n * 8 + rempl) // 7 if udh_n else udl
        texte = deballe(ud[udh_n:], n, rempl)
    else:
        texte = None
    return {'expediteur': exp, 'texte': texte, 'concat': concat}
