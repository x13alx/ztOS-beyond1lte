# SPDX-License-Identifier: GPL-2.0
# zims : messages SIP (RFC 3261), lecture et écriture. ztOS beyond1lte, 0.6.
#
# Notre code. Règles relevées en lisant shannond c17ee97 core/ims/sip.cc
# (docs/reference/38 §12) : 256 en-têtes et 65 535 octets au plus, formes
# courtes développées, en-têtes repliés acceptés, listes découpées hors
# guillemets et chevrons, longueur du corps toujours recalculée.
# Rien ici ne parle au modem ni au réseau.

LIMITE_OCTETS = 65535
LIMITE_EN_TETES = 256

COURTS = {'i': 'Call-ID', 'm': 'Contact', 'e': 'Content-Encoding', 'l': 'Content-Length',
          'c': 'Content-Type', 'f': 'From', 's': 'Subject', 'k': 'Supported', 't': 'To',
          'v': 'Via', 'r': 'Refer-To', 'b': 'Referred-By', 'o': 'Event', 'u': 'Allow-Events',
          'a': 'Accept-Contact', 'j': 'Reject-Contact', 'd': 'Request-Disposition', 'x': 'Session-Expires',
          'y': 'Identity'}

# En-têtes qui sont des listes séparées par des virgules
LISTES = {'via', 'contact', 'route', 'record-route', 'path', 'service-route', 'allow', 'supported',
          'require', 'proxy-require', 'security-client', 'security-server', 'security-verify',
          'p-associated-uri', 'accept', 'allow-events', 'accept-contact', 'p-asserted-identity',
          'unsupported', 'privacy', 'reason', 'p-preferred-identity', 'in-reply-to', 'warning',
          'accept-encoding', 'accept-language'}


def nom_canonique(n):
    n = n.strip()
    if len(n) == 1 and n.lower() in COURTS:
        return COURTS[n.lower()]
    return '-'.join(p[:1].upper() + p[1:].lower() for p in n.split('-')) if n.islower() else n


def decoupe_liste(valeur):
    """Virgules hors guillemets et hors chevrons."""
    out, cur, guil, chev = [], '', False, 0
    for c in valeur:
        if c == '"':
            guil = not guil
        elif not guil and c == '<':
            chev += 1
        elif not guil and c == '>':
            chev = max(0, chev - 1)
        if c == ',' and not guil and not chev:
            out.append(cur.strip())
            cur = ''
        else:
            cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


def parametres(texte):
    """« ;a=b;c » -> {'a': 'b', 'c': ''} (clés en minuscules)."""
    r = {}
    for p in texte.split(';'):
        p = p.strip()
        if not p:
            continue
        k, _, v = p.partition('=')
        r[k.strip().lower()] = v.strip().strip('"')
    return r


class ErreurSip(ValueError):
    pass


class Message:
    """Une demande (methode, uri) ou une réponse (code, raison)."""

    def __init__(self, methode=None, uri=None, code=None, raison=''):
        self.methode, self.uri, self.code, self.raison = methode, uri, code, raison
        self.en_tetes = []          # [(nom, valeur)], dans l'ordre
        self.corps = b''

    @property
    def demande(self):
        return self.methode is not None

    def ajoute(self, nom, valeur):
        self.en_tetes.append((nom, str(valeur)))
        return self

    def retire(self, nom):
        self.en_tetes = [(n, v) for n, v in self.en_tetes if n.lower() != nom.lower()]

    def tous(self, nom):
        out = []
        for n, v in self.en_tetes:
            if n.lower() == nom.lower():
                out.extend(decoupe_liste(v) if nom.lower() in LISTES else [v])
        return out

    def un(self, nom, defaut=None):
        t = self.tous(nom)
        return t[0] if t else defaut

    def cseq(self):
        v = self.un('CSeq', '')
        n, _, m = v.strip().partition(' ')
        return (int(n), m.strip()) if n.isdigit() else (None, m.strip())

    def octets(self):
        tete = ('%s %s SIP/2.0' % (self.methode, self.uri) if self.demande
                else 'SIP/2.0 %d %s' % (self.code, self.raison))
        lignes = [tete] + ['%s: %s' % (n, v) for n, v in self.en_tetes
                           if n.lower() != 'content-length']
        lignes.append('Content-Length: %d' % len(self.corps))
        b = ('\r\n'.join(lignes) + '\r\n\r\n').encode('utf-8') + self.corps
        if len(b) > LIMITE_OCTETS:
            raise ErreurSip('message trop long')
        return b

    def resume(self):
        """Pour le journal : méthode ou code, et numéro de séquence. Jamais
        d'identité, d'adresse ni de corps (docs/reference/38 §12)."""
        n, m = self.cseq()
        if self.demande:
            return '%s cseq %s' % (self.methode, n)
        return '%d %s cseq %s' % (self.code, m, n)


def lit(octets):
    if len(octets) > LIMITE_OCTETS:
        raise ErreurSip('message trop long')
    tete, sep, corps = octets.partition(b'\r\n\r\n')
    if not sep:
        tete, sep, corps = octets.partition(b'\n\n')
    lignes = tete.decode('utf-8', 'replace').replace('\r\n', '\n').split('\n')
    premiere = lignes[0].strip()
    if premiere.startswith('SIP/2.0 '):
        p = premiere.split(' ', 2)
        if len(p) < 2 or not p[1].isdigit():
            raise ErreurSip('ligne de statut')
        m = Message(code=int(p[1]), raison=p[2] if len(p) > 2 else '')
    else:
        p = premiere.split(' ')
        if len(p) != 3 or p[2] != 'SIP/2.0':
            raise ErreurSip('ligne de demande')
        m = Message(methode=p[0], uri=p[1])
    courant = None
    for l in lignes[1:]:
        if not l:
            continue
        if l[0] in ' \t' and courant is not None:
            n, v = m.en_tetes[-1]
            m.en_tetes[-1] = (n, v + ' ' + l.strip())
            continue
        n, deux, v = l.partition(':')
        if not deux:
            raise ErreurSip('en-tete sans deux-points')
        m.en_tetes.append((nom_canonique(n), v.strip()))
        courant = n
        if len(m.en_tetes) > LIMITE_EN_TETES:
            raise ErreurSip('trop d en-tetes')
    cl = m.un('Content-Length')
    if cl is not None and cl.strip().isdigit():
        n = int(cl)
        if n > len(corps):
            raise ErreurSip('corps coupe')
        corps = corps[:n]
    m.corps = corps
    return m


def reponse_a(demande, code, raison, tag=None):
    """Réponse qui reprend Via, From, To (avec notre étiquette), Call-ID, CSeq."""
    r = Message(code=code, raison=raison)
    for n in ('Via', 'Record-Route', 'From', 'To', 'Call-ID', 'CSeq'):
        for nn, v in demande.en_tetes:
            if nn.lower() == n.lower():
                if n == 'To' and tag and ';tag=' not in v:
                    v = '%s;tag=%s' % (v, tag)
                r.ajoute(n, v)
    return r


def adresse_de(valeur):
    """« "Nom" <sip:x@y>;tag=1 » -> ('sip:x@y', {'tag': '1'})."""
    v = valeur.strip()
    if '<' in v:
        uri = v[v.index('<') + 1:v.index('>')]
        reste = v[v.index('>') + 1:]
    else:
        uri, _, reste = v.partition(';')
        reste = ';' + reste if reste else ''
    return uri.strip(), parametres(reste)
