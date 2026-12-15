# SPDX-License-Identifier: GPL-2.0
# zims : authentification AKA (RFC 3310, TS 33.203) et accord de sécurité
# IPsec (RFC 3329, TS 33.203 §7). ztOS beyond1lte, 0.6, ligne 5.
#
# Notre code. Modèles lus en entier avant d'écrire : shannond c17ee97
# core/ims/digest.cc, secagree.h, secagree.cc, linux_network.cc (en-têtes et
# règles de pose) ; s21-modem 1cd7f76 src/ipsec_agree.py, ims_aka.py.
#
# Ce fichier ne parle ni au modem ni au noyau : il calcule. La pose des
# liaisons chiffrées est décrite ici comme une liste d'opérations ; c'est le
# démon qui les fait exécuter (ou les écrit au journal, en simulation), et
# jamais avec les clés en argument de commande (elles iraient dans
# /proc/<pid>/cmdline) : `ip -batch -` les lit sur son entrée.
import base64
import hashlib
import os

ALG_INTEGRITE = ('hmac-sha-1-96', 'hmac-md5-96')     # notre ordre de préférence
ALG_CHIFFREMENT = ('null', 'aes-cbc')
NOYAU_INTEGRITE = {'hmac-sha-1-96': 'hmac(sha1)', 'hmac-md5-96': 'hmac(md5)'}
NOYAU_CHIFFREMENT = {'null': 'ecb(cipher_null)', 'aes-cbc': 'cbc(aes)'}


class Secret(bytes):
    """Octets qui ne s'affichent jamais (clés, réponse de la carte)."""

    def __repr__(self):
        return '<secret %d octets>' % len(self)

    __str__ = __repr__


# --- défi et réponse -----------------------------------------------------

def lit_defi(valeur):
    """WWW-Authenticate: Digest ... -> dict, ou None."""
    v = valeur.strip()
    if len(v) < 7 or v[:6].lower() != 'digest' or v[6] not in ' \t':
        return None
    from zims_sip import decoupe_liste
    d = {'algorithm': 'MD5', 'qop_auth': False, 'stale': False}
    for item in decoupe_liste(v[7:]):
        k, eq, x = item.partition('=')
        if not eq:
            continue
        k, x = k.strip().lower(), x.strip().strip('"')
        if k == 'qop':
            d['qop_auth'] = any(q.strip().lower() == 'auth' for q in x.split(','))
        elif k == 'stale':
            d['stale'] = x.lower() == 'true'
        elif k in ('realm', 'nonce', 'algorithm', 'opaque'):
            d[k] = x
    if not d.get('nonce'):
        return None
    return d


def rand_autn(nonce):
    """nonce en base 64 : 16 octets d'aléa, 16 octets de jeton (et le reste,
    ignoré). -> (rand, autn) ou None."""
    try:
        b = base64.b64decode(nonce, validate=True)
    except (ValueError, TypeError):
        return None
    if len(b) < 32:
        return None
    return b[:16], b[16:32]


def _md5(t):
    return hashlib.md5(t.encode('latin-1') if isinstance(t, str) else t).hexdigest()


def autorisation(defi, impi, uri, methode, res=None, auts=None, cnonce=None, nc=1):
    """En-tête Authorization (RFC 2617, mot de passe = RES, RFC 3310).
    Réponse vide si la carte a refusé le réseau (res None et auts None)."""
    rep = ''
    if res is not None:
        ha1 = hashlib.md5(('%s:%s:' % (impi, defi.get('realm', ''))).encode() + bytes(res)).hexdigest()
        ha2 = _md5('%s:%s' % (methode, uri))
        ncs = '%08x' % nc
        if defi['qop_auth']:
            cnonce = cnonce or os.urandom(8).hex()
            rep = _md5('%s:%s:%s:%s:auth:%s' % (ha1, defi['nonce'], ncs, cnonce, ha2))
        else:
            rep = _md5('%s:%s:%s' % (ha1, defi['nonce'], ha2))
    a = ('Digest username="%s",realm="%s",nonce="%s",uri="%s",response="%s",algorithm=%s'
         % (impi, defi.get('realm', ''), defi['nonce'], uri, rep, defi['algorithm']))
    if defi['qop_auth'] and res is not None:
        a += ',cnonce="%s",qop=auth,nc=%08x' % (cnonce, nc)
    if defi.get('opaque'):
        a += ',opaque="%s"' % defi['opaque']
    if auts is not None:
        a += ',auts="%s"' % base64.b64encode(bytes(auts)).decode()
    return a


def autorisation_initiale(impi, realm, uri):
    return 'Digest username="%s",realm="%s",uri="%s",nonce="",response=""' % (impi, realm, uri)


# --- accord de sécurité --------------------------------------------------

class Mecanisme:
    __slots__ = ('q', 'alg', 'ealg', 'spi_c', 'spi_s', 'port_c', 'port_s')

    def __init__(self, alg, ealg, spi_c, spi_s, port_c, port_s, q=''):
        self.alg, self.ealg, self.q = alg, ealg, q
        self.spi_c, self.spi_s, self.port_c, self.port_s = spi_c, spi_s, port_c, port_s

    def texte(self):
        t = 'ipsec-3gpp'
        if self.q:
            t += ';q=' + self.q
        return t + (';alg=%s;ealg=%s;prot=esp;mod=trans;spi-c=%d;spi-s=%d;port-c=%d;port-s=%d'
                    % (self.alg, self.ealg, self.spi_c, self.spi_s, self.port_c, self.port_s))

    @classmethod
    def lit(cls, texte):
        from zims_sip import parametres
        mec, _, reste = texte.strip().partition(';')
        if mec.strip().lower() != 'ipsec-3gpp':
            return None
        p = parametres(reste)
        if p.get('prot', 'esp').lower() != 'esp' or p.get('mod', 'trans').lower() != 'trans':
            return None
        try:
            m = cls(p.get('alg', '').lower(), p.get('ealg', 'null').lower(),
                    int(p['spi-c']), int(p['spi-s']), int(p['port-c']), int(p['port-s']), p.get('q', ''))
        except (KeyError, ValueError):
            return None
        if not (m.spi_c and m.spi_s and 0 < m.port_c < 65536 and 0 < m.port_s < 65536):
            return None
        return m


def offre_client(spi_c, spi_s, port_c, port_s, integrite=ALG_INTEGRITE, chiffrement=ALG_CHIFFREMENT):
    """Security-Client : une entrée par couple d'algorithmes."""
    return [Mecanisme(a, e, spi_c, spi_s, port_c, port_s) for e in chiffrement for a in integrite]


def choix_serveur(valeurs, integrite=ALG_INTEGRITE, chiffrement=ALG_CHIFFREMENT):
    """L'entrée du serveur de plus haute préférence parmi ce que nous avons
    proposé (RFC 3329 §2.3.1). Sans q : la plus basse."""
    best = None
    for v in valeurs:
        m = Mecanisme.lit(v)
        if not m or m.alg not in integrite or m.ealg not in chiffrement:
            continue
        q = float(m.q) if m.q else 0.001
        if best is None or q > best[0]:
            best = (q, m)
    return best[1] if best else None


def cle_integrite(alg, ik):
    """IK, complétée de 4 octets nuls pour SHA-1 (TS 33.203 §6.1)."""
    if len(ik) != 16:
        raise ValueError('IK de 16 octets')
    return Secret(bytes(ik) + (bytes(4) if alg == 'hmac-sha-1-96' else b''))


def cle_chiffrement(ealg, ck):
    if ealg == 'null':
        return Secret(b'')
    if ealg == 'aes-cbc' and len(ck) == 16:
        return Secret(bytes(ck))
    raise ValueError('chiffrement non pris en charge')


def nouveaux_spi(alea=os.urandom):
    """Deux numéros de liaison neufs, hors de la plage réservée (< 256)."""
    while True:
        s = int.from_bytes(alea(4), 'big') & 0x0fffffff
        if s >= 0x10000:
            return s, s + 1


class Plan:
    """Les quatre liaisons chiffrées et leurs règles (TS 33.203 §7.1 ;
    ipsec_agree.py xfrm_commands ; linux_network.cc). `operations()` rend les
    lignes pour `ip -batch -` ; `resume()` ce qui peut aller au journal."""

    def __init__(self, ue_ip, pcscf_ip, ue, serveur, ck, ik, reqid=0x5a00):
        self.ue_ip, self.pcscf_ip, self.ue, self.srv = ue_ip, pcscf_ip, ue, serveur
        self.alg, self.ealg = serveur.alg, serveur.ealg
        self.ki = cle_integrite(self.alg, ik)
        self.kc = cle_chiffrement(self.ealg, ck)
        self.reqid = reqid
        # (source, destination, port source, port destination, spi, sens)
        self.flux = [
            (ue_ip, pcscf_ip, ue.port_c, serveur.port_s, serveur.spi_s, 'out'),   # nos demandes
            (pcscf_ip, ue_ip, serveur.port_s, ue.port_c, ue.spi_c, 'in'),        # réponses à nos demandes
            (pcscf_ip, ue_ip, serveur.port_c, ue.port_s, ue.spi_s, 'in'),        # demandes du serveur
            (ue_ip, pcscf_ip, ue.port_s, serveur.port_c, serveur.spi_c, 'out'),   # nos réponses
        ]

    def _long(self, a):
        return '128' if ':' in a else '32'

    def operations(self):
        ops = []
        for k, (s, d, sp, dp, spi, sens) in enumerate(self.flux):
            r = self.reqid + k
            enc = 'enc %s 0x%s' % (NOYAU_CHIFFREMENT[self.ealg], self.kc.hex() or '')
            if self.ealg == 'null':
                enc = 'enc ecb(cipher_null) ""'
            ops.append('xfrm state add src %s dst %s proto esp spi 0x%08x reqid %d mode transport '
                       'replay-window 32 auth-trunc %s 0x%s 96 %s sel src %s dst %s sport %d dport %d'
                       % (s, d, spi, r, NOYAU_INTEGRITE[self.alg], self.ki.hex(), enc, s, d, sp, dp))
            ops.append('xfrm policy add src %s/%s dst %s/%s sport %d dport %d dir %s '
                       'tmpl src %s dst %s proto esp reqid %d mode transport'
                       % (s, self._long(s), d, self._long(d), sp, dp, sens, s, d, r))
        return ops

    def retraits(self):
        ops = []
        for s, d, sp, dp, spi, sens in self.flux:
            ops.append('xfrm policy delete src %s/%s dst %s/%s sport %d dport %d dir %s'
                       % (s, self._long(s), d, self._long(d), sp, dp, sens))
            ops.append('xfrm state delete src %s dst %s proto esp spi 0x%08x' % (s, d, spi))
        return ops

    def resume(self):
        return '4 liaisons esp %s/%s, ports %d-%d <-> %d-%d' % (
            self.alg, self.ealg, self.ue.port_c, self.ue.port_s, self.srv.port_c, self.srv.port_s)
