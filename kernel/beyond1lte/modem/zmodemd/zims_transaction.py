# SPDX-License-Identifier: GPL-2.0
# zims : transactions SIP (RFC 3261 §17), au-dessus du transport. ztOS
# beyond1lte, 0.6, lignes 5 à 7.
#
# Notre code, après lecture complète de shannond c17ee97 core/ims/endpoint.h
# et endpoint.cc (2026-12-12). Règles reprises (pas le code) :
#   - client : retransmission en UDP dès T1 (minuterie A ou E), doublée,
#     plafonnée à T2 sauf pour INVITE ; fin sans réponse après B ou F ;
#     une réponse provisoire arrête A et B pour un INVITE (la couche d'appel
#     surveille la sonnerie elle-même), et fait passer E à T2 ;
#   - un INVITE refusé (>= 300) est acquitté ici (ACK, même branche), et
#     l'ACK est renvoyé pour une réponse répétée pendant 32 s (minuterie D) ;
#   - CANCEL : mêmes Request-URI, Call-ID, From, To, Via du haut, Route ;
#   - serveur : une demande répétée reçoit la dernière réponse ; un refus
#     d'INVITE en UDP est répété jusqu'à l'ACK (minuterie G) ;
#   - plus de 1 300 octets en UDP : TCP (RFC 3261 §18.1.1) ;
#   - les 2xx d'un INVITE déjà fini vont à la couche d'appel (son ACK perdu).
# Le transport (prises, liaisons chiffrées) est donné par `emet` ; les
# minuteries par `arme` et `desarme`. Journal : méthode, code, séquence.
import os

LIMITE_UDP = 1300


class Route:
    """Par où passe un message : `flux` 'clair', 'client' (de notre port
    client protégé vers le port serveur du P-CSCF) ou 'serveur' (notre port
    serveur protégé) ; hôte et port d'en face ; TCP ou non."""

    def __init__(self, flux, hote, port, tcp=False):
        self.flux, self.hote, self.port, self.tcp = flux, hote, port, tcp

    def copie(self, **kw):
        r = Route(self.flux, self.hote, self.port, self.tcp)
        for k, v in kw.items():
            setattr(r, k, v)
        return r


def branche(m):
    via = m.un('Via', '')
    for p in via.split(';')[1:]:
        k, _, v = p.strip().partition('=')
        if k.lower() == 'branch':
            return v
    return None


class Transactions:
    def __init__(self, emet, arme, desarme, journal, t1=0.5, t2=4.0, delai=None, alea=os.urandom):
        self.emet, self.arme, self.desarme, self.j = emet, arme, desarme, journal
        self.t1, self.t2 = t1, t2
        self.delai = delai or 64 * t1
        self.alea = alea
        self.clients = {}          # (branche, méthode) -> dict
        self.serveurs = {}         # (branche, méthode) -> dict
        self.acquittes = {}        # (branche, 'INVITE') -> (octets, route)
        self.sur_demande = None    # f(message, source)
        self.sur_2xx_isole = None  # f(message)
        self.via_hote = ''
        self.via_port = 0

    # --- client
    def nouvelle_branche(self):
        return 'z9hG4bK' + self.alea(8).hex()

    def envoie(self, m, route, sur_reponse):
        """Ouvre une transaction ; ajoute le Via du haut s'il manque. Rend la
        branche. `sur_reponse(r)` : chaque réponse, None à la fin sans réponse."""
        b = branche(m)
        if b is None:
            b = self.nouvelle_branche()
            via = 'SIP/2.0/%%s %s:%d;branch=%s;rport' % (_h(self.via_hote), self.via_port, b)
            m.en_tetes.insert(0, ('Via', via % 'UDP'))
            if not route.tcp and len(m.octets()) > LIMITE_UDP:
                route = route.copie(tcp=True)
                m.en_tetes[0] = ('Via', via % 'TCP')
        elif not route.tcp and len(m.octets()) > LIMITE_UDP:
            route = route.copie(tcp=True)
        cle = (b, m.methode)
        t = {'m': m, 'octets': m.octets(), 'route': route, 'f': sur_reponse,
             'invite': m.methode == 'INVITE', 'provisoire': False, 'intervalle': self.t1}
        self.clients[cle] = t
        self.j('sip -> %s%s' % (m.resume(), ' tcp' if route.tcp else ''))
        if not self.emet(t['octets'], route):
            self.j('sip : envoi impossible (%s)' % m.methode)
            self._fin(cle)
            sur_reponse(None)
            return b
        if not route.tcp:
            self.arme(self._nom('a', cle), t['intervalle'], lambda: self._repete(cle))
        self.arme(self._nom('b', cle), self.delai, lambda: self._expire(cle))
        return b

    @staticmethod
    def _nom(k, cle):
        return 'sip-%s-%s-%s' % (k, cle[0], cle[1])

    def _repete(self, cle):
        t = self.clients.get(cle)
        if not t:
            return
        self.emet(t['octets'], t['route'])
        t['intervalle'] = t['intervalle'] * 2 if t['invite'] else min(t['intervalle'] * 2, self.t2)
        self.arme(self._nom('a', cle), t['intervalle'], lambda: self._repete(cle))

    def _expire(self, cle):
        t = self.clients.get(cle)
        if not t:
            return
        self.j('sip : %s sans reponse finale' % t['m'].resume())
        self._fin(cle)
        t['f'](None)

    def _fin(self, cle):
        self.clients.pop(cle, None)
        self.desarme(self._nom('a', cle))
        self.desarme(self._nom('b', cle))

    def oublie(self, b):
        for cle in [c for c in self.clients if c[0] == b]:
            self._fin(cle)

    def annule(self, b, sur_reponse):
        """CANCEL d'un INVITE en cours (RFC 3261 §9.1) ; False s'il est fini."""
        t = self.clients.get((b, 'INVITE'))
        if not t:
            return False
        cle = (b, 'INVITE')
        self.desarme(self._nom('b', cle))
        self.arme(self._nom('b', cle), self.delai, lambda: self._expire(cle))
        inv = t['m']
        import zims_sip as sip
        c = sip.Message('CANCEL', inv.uri)
        c.ajoute('Via', inv.un('Via'))
        for n in ('Route', 'From', 'To', 'Call-ID'):
            for nn, v in inv.en_tetes:
                if nn.lower() == n.lower():
                    c.ajoute(n, v)
        c.ajoute('CSeq', '%d CANCEL' % inv.cseq()[0])
        c.ajoute('x13alx-Forwards', 70)
        self.envoie(c, t['route'], sur_reponse)
        return True

    def _ack_echec(self, t, r):
        import zims_sip as sip
        inv = t['m']
        a = sip.Message('ACK', inv.uri)
        a.ajoute('Via', inv.un('Via'))
        for n in ('Route', 'From', 'Call-ID'):
            for nn, v in inv.en_tetes:
                if nn.lower() == n.lower():
                    a.ajoute(n, v)
        a.ajoute('To', r.un('To', ''))
        a.ajoute('CSeq', '%d ACK' % inv.cseq()[0])
        a.ajoute('x13alx-Forwards', 70)
        o = a.octets()
        self.emet(o, t['route'])
        cle = (branche(inv), 'INVITE')
        self.acquittes[cle] = (o, t['route'])
        self.arme(self._nom('d', cle), 32.0, lambda: self.acquittes.pop(cle, None))

    def emet_hors_transaction(self, m, route):
        """ACK d'un 2xx : hors transaction (RFC 3261 §13.2.2.4)."""
        self.j('sip -> %s' % m.resume())
        return self.emet(m.octets(), route)

    # --- réception
    def recoit(self, m, source):
        if not m.un('Via') or m.cseq()[0] is None or not m.un('Call-ID'):
            self.j('sip <- message illisible, ecarte')
            return
        self.j('sip <- %s' % m.resume())
        if m.demande:
            return self._demande(m, source)
        b, (n, meth) = branche(m), m.cseq()
        cle = (b, meth)
        t = self.clients.get(cle)
        if not t:
            if cle in self.acquittes and m.code >= 300:
                self.emet(*self.acquittes[cle])
            elif meth == 'INVITE' and 200 <= m.code < 300 and self.sur_2xx_isole:
                self.sur_2xx_isole(m)
            return
        if m.code < 200:
            if not t['provisoire']:
                t['provisoire'] = True
                self.desarme(self._nom('a', cle))
                if t['invite']:
                    self.desarme(self._nom('b', cle))
                elif not t['route'].tcp:
                    t['intervalle'] = self.t2
                    self.arme(self._nom('a', cle), self.t2, lambda: self._repete(cle))
            t['f'](m)
            return
        if t['invite'] and m.code >= 300:
            self._ack_echec(t, m)
        self._fin(cle)
        t['f'](m)

    def _demande(self, m, source):
        b = branche(m)
        if b is None:
            return
        if m.methode == 'ACK':
            s = self.serveurs.get((b, 'INVITE'))
            if s:
                self.desarme(self._nom('g', (b, 'INVITE')))
                return
            if self.sur_demande:
                self.sur_demande(m, source)
            return
        cle = (b, m.methode)
        s = self.serveurs.get(cle)
        if s:
            if s.get('derniere'):
                self.emet(s['derniere'], s['route'])
            return
        self.serveurs[cle] = {'source': source, 'route': self._route_reponse(m, source), 'derniere': None}
        # un INVITE vit jusqu'à sa réponse finale ; la limite garde d'une
        # couche d'appel qui ne répondrait jamais
        self.arme(self._nom('s', cle), 300.0 if m.methode == 'INVITE' else self.delai,
                  lambda: self.serveurs.pop(cle, None))
        if self.sur_demande:
            self.sur_demande(m, source)
        else:
            import zims_sip as sip
            self.repond(m, sip.reponse_a(m, 501, 'Not Implemented'))

    def _route_reponse(self, m, source):
        """Réponse en UDP : où dit le Via du haut (received, rport, sinon
        l'hôte et le port annoncés ; RFC 3261 §18.2.2, RFC 3581). En TCP :
        la même connexion (le transport la retrouve par la source)."""
        if source.tcp:
            return source
        prm = {}
        via = m.un('Via', '')
        tete, _, reste = via.partition(';')
        for p in reste.split(';'):
            k, _, v = p.strip().partition('=')
            prm[k.lower()] = v
        hote_port = tete.split()[-1] if tete.split() else ''
        if hote_port.startswith('['):
            hote, _, p = hote_port[1:].partition(']')
            port = p.lstrip(':')
        else:
            hote, _, port = hote_port.rpartition(':') if hote_port.count(':') == 1 else (hote_port, '', '')
        hote = prm.get('received') or hote or source.hote
        port = int(prm['rport']) if prm.get('rport', '').isdigit() else int(port) if port.isdigit() else 5060
        return Route(source.flux, hote, port, False)

    def repond(self, demande, r):
        b = branche(demande)
        cle = (b, demande.methode)
        s = self.serveurs.get(cle)
        route = s['route'] if s else self._route_reponse(demande, Route('clair', '', 0))
        o = r.octets()
        if s:
            s['derniere'] = o
            if demande.methode == 'INVITE' and r.code >= 200:
                self.desarme(self._nom('s', cle))
                self.arme(self._nom('s', cle), self.delai, lambda: self._fin_serveur(cle))
                if r.code >= 300 and not route.tcp:
                    s['intervalle'] = self.t1
                    self.arme(self._nom('g', cle), self.t1, lambda: self._repete_refus(cle))
        self.j('sip -> %s' % r.resume())
        self.emet(o, route)

    def _repete_refus(self, cle):
        s = self.serveurs.get(cle)
        if not s:
            return
        self.emet(s['derniere'], s['route'])
        s['intervalle'] = min(s['intervalle'] * 2, self.t2)
        self.arme(self._nom('g', cle), s['intervalle'], lambda: self._repete_refus(cle))

    def _fin_serveur(self, cle):
        self.serveurs.pop(cle, None)
        self.desarme(self._nom('g', cle))

    def en_cours(self):
        return bool(self.clients)


def _h(ip):
    return '[%s]' % ip if ':' in ip else ip
