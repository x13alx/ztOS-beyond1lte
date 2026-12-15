# SPDX-License-Identifier: GPL-2.0
# zims : identités IMS (TS 23.003 §13 ; TS 31.103). ztOS beyond1lte, 0.6.
#
# Notre code, d'après la lecture de shannond c17ee97 core/ims/isim.cc et
# identity.cc. Une identité n'est gardée qu'en mémoire, dans un objet qui ne
# s'affiche jamais (règle 3) : le journal dit seulement son type
# (« ISIM » ou « calculée depuis l'IMSI »).


class Identite:
    __slots__ = ('impi', 'impus', 'domaine', 'source')

    def __init__(self, impi, impus, domaine, source):
        self.impi, self.impus, self.domaine, self.source = impi, list(impus), domaine, source

    def __repr__(self):
        return '<identite IMS %s>' % self.source

    __str__ = __repr__

    @property
    def impu(self):
        return self.impus[0]


def depuis_imsi(imsi, longueur_mnc):
    """IMPI = <imsi>@ims.mnc<MNC>.mcc<MCC>.3gppnetwork.org (MNC sur 3)."""
    if not (imsi.isdigit() and 6 <= len(imsi) <= 15 and longueur_mnc in (2, 3)):
        return None
    mcc, mnc = imsi[:3], imsi[3:3 + longueur_mnc].rjust(3, '0')
    dom = 'ims.mnc%s.mcc%s.3gppnetwork.org' % (mnc, mcc)
    impi = '%s@%s' % (imsi, dom)
    return Identite(impi, ['sip:' + impi], dom, 'calculee depuis l IMSI')


def tlv_isim(enr):
    """Fichiers 6f02, 6f03, 6f04 de l'ISIM : étiquette 0x80, longueur, texte."""
    if len(enr) < 2 or enr[0] != 0x80 or not 0 < enr[1] <= len(enr) - 2:
        return None
    t = bytes(enr[2:2 + enr[1]])
    if any(c < 0x20 for c in t):
        return None
    return t.decode('utf-8', 'replace')


def depuis_isim(f6f02, f6f03, enregistrements_6f04):
    impi, dom = tlv_isim(f6f02), tlv_isim(f6f03)
    impus = [x for x in (tlv_isim(e) for e in enregistrements_6f04) if x]
    sip = [u for u in impus if u.startswith('sip:')]
    if not impi or not dom or not sip:
        return None
    impus.remove(sip[0])
    return Identite(impi, [sip[0]] + impus, dom, 'ISIM')


def imsi_du_fichier(f6f07):
    """EF_IMSI (6f07) -> les chiffres. N'est appelé que par le service IMS,
    en mémoire ; jamais rendu au journal ni à l'état publié."""
    if len(f6f07) < 2 or f6f07[0] < 1 or len(f6f07) < 1 + f6f07[0]:
        return None
    ch = ''.join('%x%x' % (b & 15, b >> 4) for b in f6f07[1:1 + f6f07[0]])
    ch = ch[1:].rstrip('f').replace('f', '')
    return ch if ch.isdigit() and 6 <= len(ch) <= 15 else None


def pani(plmn, tac, eci, tdd=False):
    """P-Access-Network-Info d'une cellule 4G (TS 24.229 V17.19.0 §7.2A.4.3,
    point 12) : MCC (3 chiffres), MNC (2 ou 3), TAC (4 hex), ECI (7 hex).
    FDD comme shannond (identity.cc accessNetworkInfo) : le modem ne dit pas
    le duplex dans l'inscription. Envoyé au réseau seulement, jamais au
    journal."""
    if not (plmn and plmn.isdigit() and len(plmn) in (5, 6)) or tac is None or eci is None:
        return ''
    return '3GPP-E-UTRAN-%s;utran-cell-id-3gpp=%s%04x%07x' % ('TDD' if tdd else 'FDD', plmn,
                                                             tac & 0xffff, eci & 0xfffffff)


def instance(imei):
    """+sip.instance : urn:gsma:imei (TS 23.003 §13.8)."""
    if len(imei) < 14 or not imei[:14].isdigit():
        return None
    return '<urn:gsma:imei:%s-%s-0>' % (imei[:8], imei[8:14])
