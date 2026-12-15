# SPDX-License-Identifier: GPL-2.0
# zims : appels VoLTE (TS 24.229 §5.1.3 à 5.1.5, GSMA IR.92 §2.2 à 2.4).
# ztOS beyond1lte, 0.6, ligne 6.
#
# Notre code, après lecture complète de shannond c17ee97 core/ims/call.h et
# call.cc (1 800 lignes, 2026-12-12). Déroulé repris (pas le code) :
#   sortant : INVITE avec notre offre (nos ressources pas encore prêtes) ;
#     183 fiable avec la réponse -> PRACK, puis UPDATE quand la porteuse de
#     voix (QCI 1) est là ; 180 -> sonnerie en face ; 200 -> ACK, en cours ;
#   entrant : 100, puis 183 fiable avec notre réponse qui demande au réseau
#     de confirmer ses ressources ; quand les deux côtés sont prêts (UPDATE
#     du réseau, notre porteuse) : 180, le téléphone sonne ; 200 au décroché ;
#   les deux : BYE, CANCEL, offres en cours d'appel (UPDATE, re-INVITE),
#     minuteur de session (RFC 4028), 422 une fois, branches multiples (un 2xx
#     d'une autre branche : ACK puis BYE), échecs qui renvoient vers le
#     circuit classique (380 et les codes du profil).
# La voix tourne dans le moteur de voix du modem (décision de x13alx,
# reference/33 §1) : cette pièce le demande par `media_*`, sans le connaître.
# Pas fait ici (aucune commande de ztMETRO pour cela) : mise en attente par
# nous, masquage du numéro.
# Journal : numéro d'appel interne, états, codes. Jamais de numéro composé,
# d'adresse, d'identité.
import os

import zims_sdp as zsdp
import zims_sip as sip
import zims_transaction as ztr

PREPARATION, COMPOSITION, SONNERIE_EN_FACE, ENTRANT, EN_COURS, FINI = (
    'preparation', 'composition', 'sonnerie-en-face', 'entrant', 'en-cours', 'fini')
MMTEL = 'urn:urn-7:3gpp-service.ims.icsi.mmtel'
MMTEL_TAG = '+g.3gpp.icsi-ref="urn%3Aurn-7%3A3gpp-service.ims.icsi.mmtel"'
ALLOW = 'INVITE, ACK, CANCEL, BYE, UPDATE, PRACK, MESSAGE, OPTIONS, INFO, NOTIFY, REFER'


def _tag(v):
    if not v:
        return ''
    return sip.adresse_de(v)[1].get('tag', '')


def _uri(v):
    return sip.adresse_de(v)[0] if v else ''


def _sdp_de(m):
    t = (m.un('Content-Type') or '').split(';')[0].strip().lower()
    if t != 'application/sdp' or not m.corps:
        return None
    return zsdp.lit(m.corps)


def numero_de(uri):
    """Un numéro depuis tel: ou sip:…;user=phone, sinon l'URI."""
    if uri.startswith('tel:'):
        return uri[4:].split(';')[0]
    if uri.startswith('sip:'):
        user = uri[4:].split('@')[0].split(';')[0]
        if user and all(c in '+0123456789*#' for c in user):
            return user
    return uri


def uri_cible(numero, domaine):
    """TS 24.229 §5.1.2A.1.5 : un numéro international tel quel, un numéro
    national dans le contexte du domaine ; en URI SIP (remote_uri_type du
    profil de Samsung, d'après call.cc)."""
    n = ''.join('%23' if c == '#' else c for c in numero if c not in ' -().')
    if n.startswith('+'):
        return 'sip:%s@%s;user=phone' % (n, domaine)
    return 'sip:%s;phone-context=%s@%s;user=phone' % (n, domaine, domaine)


class Appel:
    def __init__(self, ident, entrant):
        self.id, self.entrant = ident, entrant
        self.etat = PREPARATION
        self.numero = ''
        self.fin_code, self.fin_raison, self.vers_cs = 0, '', False
        self.media_precoce = False
        self.distant_en_attente = False
        # dialogue
        self.call_id = self.tag_local = self.tag_distant = ''
        self.uri_locale = self.uri_distante = self.cible = ''
        self.routes = []
        self.cseq = 0
        self.cseq_invite = 0
        self.confirme = False
        self.dernier_ack = None
        # notre INVITE
        self.branche = None
        self.invite_ouvert = False
        self.provisoire = False
        self.annulation_voulue = False
        self.rseq_vu = 0
        self.invite_sortant = None
        self.essai_422 = False
        self.branches_acquittees = {}
        self.prack_en_cours = False
        # INVITE entrant
        self.invite_entrant = None
        self.rseq = 0
        self.fiable = None
        self.fiable_intervalle = self.fiable_ecoule = 0.0
        self.reponse_fiable_envoyee = False
        self.ok = None
        self.ok_intervalle = self.ok_ecoule = 0.0
        self.offre_dans_ok = False
        self.reponse_dans_ack = False
        # médias
        self.sdp_id = self.sdp_version = 0
        self.port = 0
        self.local = self.distant = None
        self.qualite = False
        self.ressources_en_face = False
        self.update_qos_envoye = False
        self.offre_en_cours = False
        self.canal = None
        self.media_occupe = self.media_a_refaire = False
        # minuteur de session
        self.session_intervalle = 0
        self.nous_rafraichissons = False


class Appels:
    """`actions` : envoie(m, sur_reponse) -> branche ; repond(demande, r) ;
    hors_transaction(m) ; annule(branche) ; enregistrement() -> dict
    (contact, impu, domaine, routes, agent, pani) ou None ; media_ouvre(reglage,
    suite) ; media_modifie(canal, reglage) ; media_ferme(canal) ;
    media_touche(canal, c) ; port_libre() ; rend_port(p) ; adresse() ;
    son(bool) ; change(appel) ; arme(nom, delai, f) ; desarme(nom) ;
    evs_modem (bool)."""

    def __init__(self, profil, actions, journal, alea=os.urandom):
        self.p, self.a, self.j, self.alea = profil, actions, journal, alea
        self.appels = {}
        self.prochain = 1
        self.porteuse = False
        self.porteuse_id = 0
        self.son = False
        self.t1 = profil.t1
        self.limite = profil.timer_b

    # --- outils
    def _hex(self, n):
        return self.alea(n).hex()

    def _session_sdp(self):
        return int.from_bytes(self.alea(4), 'big') % 4000000000 + 1

    def _log(self, a, texte):
        self.j('appel %d : %s' % (a.id, texte))

    def _arme(self, a, nom, delai, f):
        self.a.arme('appel-%d-%s' % (a.id, nom), delai, f)

    def _desarme(self, a, nom):
        self.a.desarme('appel-%d-%s' % (a.id, nom))

    def visibles(self):
        return [a for a in self.appels.values() if a.etat not in (PREPARATION, FINI)]

    def actif(self):
        return any(a.etat != FINI for a in self.appels.values())

    def _change(self, a):
        if a.etat != PREPARATION:
            self.a.change(a)

    def _etat(self, a, e):
        if a.etat == e:
            return
        a.etat = e
        self._log(a, e)
        self._change(a)
        self._son()

    def _son(self):
        on = any(a.etat != FINI and (a.canal is not None or a.media_occupe) for a in self.appels.values())
        if on != self.son:
            self.son = on
            self.a.son(on)

    def _fin(self, a, code, raison, vers_cs=False):
        if a.etat == FINI:
            return
        montre = a.etat != PREPARATION
        for n in ('sonnerie-en-face', 'progression', 'fiable', 'sonnerie', 'ok', 'session'):
            self._desarme(a, n)
        a.fiable = a.ok = None
        if a.canal is not None and not a.media_occupe:
            self.a.media_ferme(a.canal)
            a.canal = None
        if a.port and not a.media_occupe:
            self.a.rend_port(a.port)
            a.port = 0
        a.fin_code, a.fin_raison, a.vers_cs = code, raison, vers_cs
        a.etat = FINI
        self._log(a, 'fini (%s%s%s)' % ('%d ' % code if code else '', raison,
                                         ', vers le circuit classique' if vers_cs else ''))
        if montre:
            self.a.change(a)
        self._son()
        # gardé un moment pour les réponses tardives (2xx après CANCEL)
        self.a.arme('appel-%d-oubli' % a.id, 32.0, lambda: self._oublie(a.id))

    def _oublie(self, ident):
        a = self.appels.get(ident)
        if a and a.etat == FINI and not a.media_occupe:
            del self.appels[ident]

    # --- messages
    def _commun(self, m, a, corps):
        reg = self.a.enregistrement()
        m.ajoute('Contact', reg['contact'] if reg else '')
        m.ajoute('Allow', ALLOW)
        if not m.demande and reg and reg.get('pani'):
            m.ajoute('P-Access-Network-Info', reg['pani'])
        if corps and a.local:
            m.ajoute('Content-Type', 'application/sdp')
            m.corps = a.local.texte()

    def _decore(self, m, initial=True):
        reg = self.a.enregistrement()
        if not reg:
            return
        if initial:
            for r in reg['routes']:
                m.ajoute('Route', r)
        if reg.get('pani'):
            m.ajoute('P-Access-Network-Info', reg['pani'])
        m.ajoute('User-Agent', reg['agent'])

    def _dans_dialogue(self, a, methode):
        m = sip.Message(methode, a.cible)
        for r in a.routes:
            m.ajoute('Route', r)
        m.ajoute('x13alx-Forwards', 70)
        m.ajoute('From', '%s;tag=%s' % (a.uri_locale, a.tag_local))
        m.ajoute('To', a.uri_distante + (';tag=%s' % a.tag_distant if a.tag_distant else ''))
        m.ajoute('Call-ID', a.call_id)
        a.cseq += 1
        m.ajoute('CSeq', '%d %s' % (a.cseq, methode))
        self._decore(m, initial=False)
        return m

    def _prochain_sdp(self, a):
        n = zsdp.lit(a.local.texte())
        a.sdp_version += 1
        n.version = a.sdp_version
        return n

    def _ack(self, a, cseq):
        m = sip.Message('ACK', a.cible)
        m.ajoute('Via', 'SIP/2.0/UDP %s;branch=z9hG4bK%s;rport' % (self._via(), self._hex(8)))
        for r in a.routes:
            m.ajoute('Route', r)
        m.ajoute('x13alx-Forwards', 70)
        m.ajoute('From', '%s;tag=%s' % (a.uri_locale, a.tag_local))
        m.ajoute('To', '%s;tag=%s' % (a.uri_distante, a.tag_distant))
        m.ajoute('Call-ID', a.call_id)
        m.ajoute('CSeq', '%d ACK' % cseq)
        self.a.hors_transaction(m)
        a.dernier_ack = m

    def _via(self):
        h, p = self.a.via()
        return '%s:%d' % (ztr._h(h), p)

    def _bye(self, a):
        if not a.tag_distant:
            return
        m = self._dans_dialogue(a, 'BYE')
        self.a.envoie(m, lambda r: r and r.code >= 300 and self._log(a, 'BYE : %d' % r.code))

    # --- appel sortant
    def compose(self, numero):
        reg = self.a.enregistrement()
        if not reg or not numero:
            return None
        port = self.a.port_libre()
        if not port:
            self.j('appel : plus de port de voix libre')
            return None
        a = Appel(self.prochain, False)
        self.prochain += 1
        a.numero = numero
        a.etat = COMPOSITION
        a.call_id = self._hex(16)
        a.tag_local = self._hex(5)
        cible = uri_cible(numero, reg['domaine'])
        a.uri_locale = '<%s>' % reg['impu']
        a.uri_distante = '<%s>' % cible
        a.cible = cible
        a.port = port
        a.sdp_id = a.sdp_version = self._session_sdp()
        a.qualite = self.p.preconditions
        o = zsdp.offre(self.p, self.a.adresse(), port, a.sdp_id, self.a.evs_modem)
        zsdp.fixe_qos(o, self.porteuse, False)
        a.local = o
        m = sip.Message('INVITE', cible)
        m.ajoute('x13alx-Forwards', 70)
        self._decore(m)
        m.ajoute('From', '%s;tag=%s' % (a.uri_locale, a.tag_local))
        m.ajoute('To', a.uri_distante)
        m.ajoute('Call-ID', a.call_id)
        a.cseq += 1
        a.cseq_invite = a.cseq
        m.ajoute('CSeq', '%d INVITE' % a.cseq)
        m.ajoute('Contact', reg['contact'])
        m.ajoute('Accept-Contact', '*;' + MMTEL_TAG)
        m.ajoute('P-Preferred-Service', MMTEL)
        m.ajoute('P-Preferred-Identity', '<%s>' % reg['impu'])
        m.ajoute('P-Early-Media', 'supported')
        m.ajoute('Supported', '100rel, precondition, timer' if self.p.preconditions else '100rel, timer')
        m.ajoute('Allow', ALLOW)
        if self.p.session_expires:
            m.ajoute('Session-Expires', self.p.session_expires)
            m.ajoute('Min-SE', self.p.min_se)
        m.ajoute('Accept', 'application/sdp, application/3gpp-ims+xml')
        m.ajoute('Content-Type', 'application/sdp')
        m.corps = a.local.texte()
        self.appels[a.id] = a
        self._log(a, 'composition')
        self._change(a)
        a.invite_sortant = m
        self._envoie_invite(a, m)
        return a.id

    def _envoie_invite(self, a, m):
        a.invite_ouvert = True
        a.provisoire = False
        # de la première réponse à la sonnerie (porteuse, conditions, en
        # face) : notre propre garde, celle de la transaction s'arrête au 100
        self._arme(a, 'progression', self.limite, lambda: self._sans_progression(a))
        a.branche = self.a.envoie(m, lambda r: self._reponse_invite(a, r))

    def _sans_progression(self, a):
        if a.etat != COMPOSITION:
            return
        self._log(a, 'pas de progression a temps')
        rien = not a.provisoire or (a.qualite and not self.porteuse)
        self._annule(a)
        self._fin(a, 408, 'pas de reponse du reseau', rien)

    def _media_precoce(self, a, r):
        """Comme le programme de Samsung (d'après call.cc) : P-Early-Media
        s'il y en a un (sendrecv, sendonly, recvonly : oui ; inactive :
        non), sinon le sens du SDP de la réponse."""
        v = None
        pem = (r.un('P-Early-Media') or '').lower()
        if pem:
            if any(x in pem for x in ('sendrecv', 'sendonly', 'recvonly')):
                v = True
            elif 'inactive' in pem:
                v = False
        else:
            s = _sdp_de(r) or a.distant
            if s:
                v = s.sens != zsdp.INACTIF
        if v is not None and v != a.media_precoce:
            a.media_precoce = v
            self._log(a, 'media precoce du reseau' if v else 'media precoce arrete')
            self._change(a)

    def _dialogue_precoce(self, a, r):
        tag = _tag(r.un('To'))
        if not tag:
            return
        if not a.tag_distant or tag != a.tag_distant:
            if a.tag_distant and r.code < 200:
                # nouvelle branche : la plus récente est la nôtre
                a.rseq_vu = 0
                a.prack_en_cours = False
                a.distant = None
                if a.update_qos_envoye and a.local:
                    a.local.qos.local_pret = False
                a.update_qos_envoye = False
            a.tag_distant = tag
            a.routes = list(reversed(r.tous('Record-Route')))
        c = _uri(r.un('Contact'))
        if c:
            a.cible = c

    def _prack(self, a, r):
        rs = (r.un('RSeq') or '').strip()
        if not rs.isdigit() or int(rs) <= a.rseq_vu:
            return
        a.rseq_vu = int(rs)
        m = self._dans_dialogue(a, 'PRACK')
        m.ajoute('RAck', '%s %d INVITE' % (rs, a.cseq_invite))
        a.prack_en_cours = True

        def fin(rep):
            if rep is not None and rep.code < 200:
                return
            a.prack_en_cours = False
            s = rep and _sdp_de(rep)
            if s:
                self._reponse_distante(a, s)
            self._update_qos(a)
        self.a.envoie(m, fin)

    def _update_qos(self, a):
        """Nos ressources sont là : UPDATE (RFC 3312 §5.1), une fois l'offre
        et la réponse de l'INVITE faites."""
        if (a.etat == FINI or not a.qualite or not self.porteuse or a.update_qos_envoye or a.prack_en_cours
                or a.fiable or not a.local or not a.distant or not a.distant.qos.present or a.confirme
                or a.local.qos.local_pret or not a.tag_distant):
            return
        s = self._prochain_sdp(a)
        zsdp.fixe_qos(s, True, a.distant.qos.local_pret)
        a.local = s
        a.update_qos_envoye = True
        a.offre_en_cours = True
        m = self._dans_dialogue(a, 'UPDATE')
        self._commun(m, a, True)
        self._log(a, 'porteuse de voix la : UPDATE')

        def fin(r):
            if r is not None and r.code < 200:
                return
            a.offre_en_cours = False
            if a.etat == FINI:
                return
            if r is not None and r.code == 491:
                a.update_qos_envoye = False
                a.local.qos.local_pret = False
                d = (2.1 + 1.9 * self._hasard()) if not a.entrant else 2.0 * self._hasard()
                self._arme(a, 'collision', d, lambda: (self._update_qos(a), self._pret_entrant(a)))
                return
            if r is None or r.code >= 300:
                self._log(a, 'UPDATE en echec')
                return
            s2 = _sdp_de(r)
            if s2:
                self._reponse_distante(a, s2)
            self._pret_entrant(a)
        self.a.envoie(m, fin)

    def _hasard(self):
        return int.from_bytes(self.alea(2), 'big') / 65536.0

    def _reponse_invite(self, a, r):
        if r is None or r.code >= 200:
            a.invite_ouvert = False
        fini = a.etat == FINI
        if r is None:
            if not fini:
                self._fin(a, 408, 'pas de reponse du reseau', not a.provisoire)
            return
        if r.code == 100:
            if a.annulation_voulue:
                a.provisoire = True
                self._annule(a)
            return
        if r.code < 200:
            a.provisoire = True
            if a.annulation_voulue:
                self._annule(a)
                return
            if fini:
                return
            self._dialogue_precoce(a, r)
            if _tag(r.un('To')) != a.tag_distant:
                return
            if '100rel' in [x.lower() for x in r.tous('Require')]:
                self._prack(a, r)
            s = _sdp_de(r)
            if s and not a.distant:
                self._reponse_distante(a, s)
            self._media_precoce(a, r)
            if r.code == 180 and a.etat == COMPOSITION:
                self._desarme(a, 'progression')
                self._etat(a, SONNERIE_EN_FACE)
                self._arme(a, 'sonnerie-en-face', self.p.attente_reponse, lambda: self._sans_reponse(a))
            return
        if r.code < 300:
            avant = a.tag_distant
            if a.confirme and _tag(r.un('To')) != a.tag_distant:
                return self._autre_branche(a, r)
            self._dialogue_precoce(a, r)
            self._ack(a, a.cseq_invite)
            if fini:
                self._bye(a)
                return
            a.confirme = True
            a.media_precoce = False
            self._desarme(a, 'sonnerie-en-face')
            self._desarme(a, 'progression')
            s = _sdp_de(r)
            if s and (not a.distant or a.tag_distant != avant or s.version != a.distant.version):
                self._reponse_distante(a, s)
            if not a.distant:
                self._log(a, 'decroche sans SDP')
                self._bye(a)
                self._fin(a, 0, 'pas de media')
                return
            self._minuteur_session(a, r, True)
            self._etat(a, EN_COURS)
            self._medias(a)
            return
        if fini:
            return
        if r.code == 422 and not a.essai_422 and a.invite_sortant:
            mini = (r.un('Min-SE') or '').strip()
            if mini.isdigit() and int(mini):
                a.essai_422 = True
                m = a.invite_sortant
                a.cseq += 1
                a.cseq_invite = a.cseq
                m.retire('CSeq')
                m.retire('Session-Expires')
                m.retire('Min-SE')
                m.retire('Via')
                m.ajoute('CSeq', '%d INVITE' % a.cseq)
                m.ajoute('Session-Expires', max(int(mini), self.p.session_expires))
                m.ajoute('Min-SE', mini)
                a.tag_distant = ''
                a.routes = []
                a.rseq_vu = 0
                self._log(a, '422 : nouvel essai')
                self._envoie_invite(a, m)
                return
        # 380 Alternative Service (TS 24.229 §5.1.2A.1.1) et codes du profil
        cs = r.code == 380 or r.code in self.p.bascule_cs
        self._fin(a, r.code, r.raison, cs)

    def _autre_branche(self, a, r):
        tag = _tag(r.un('To'))
        if tag in a.branches_acquittees:
            self.a.hors_transaction(a.branches_acquittees[tag])
            return
        cible = _uri(r.un('Contact'))
        if not cible:
            return
        routes = list(reversed(r.tous('Record-Route')))
        n = r.cseq()[0]

        def dem(methode, cseq):
            m = sip.Message(methode, cible)
            for x in routes:
                m.ajoute('Route', x)
            m.ajoute('x13alx-Forwards', 70)
            m.ajoute('From', '%s;tag=%s' % (a.uri_locale, a.tag_local))
            m.ajoute('To', '%s;tag=%s' % (a.uri_distante, tag))
            m.ajoute('Call-ID', a.call_id)
            m.ajoute('CSeq', '%d %s' % (cseq, methode))
            return m
        ack = dem('ACK', n)
        ack.en_tetes.insert(0, ('Via', 'SIP/2.0/UDP %s;branch=z9hG4bK%s;rport' % (self._via(), self._hex(8))))
        self.a.hors_transaction(ack)
        a.branches_acquittees[tag] = ack
        self._log(a, 'une autre branche a decroche : on la termine')
        self.a.envoie(dem('BYE', n + 1), lambda r: None)

    def _sans_reponse(self, a):
        self._log(a, 'pas de reponse a temps')
        self._annule(a)
        self._fin(a, 0, 'pas de reponse')

    def _annule(self, a):
        a.annulation_voulue = False
        if not a.invite_ouvert:
            return
        if not a.provisoire:
            a.annulation_voulue = True      # RFC 3261 §9.1 : après une réponse provisoire
            return
        self.a.annule(a.branche)

    # --- appel entrant
    def demande(self, m, source):
        """Demandes du réseau pour les appels ; False si ce n'en est pas une."""
        meth = m.methode
        if meth not in ('INVITE', 'ACK', 'BYE', 'CANCEL', 'PRACK', 'UPDATE', 'INFO', 'OPTIONS'):
            return False
        a = self._par_call_id(m.un('Call-ID', ''))
        dans = bool(_tag(m.un('To')))
        if meth == 'OPTIONS' and not a:
            return False
        if meth == 'INVITE' and not dans:
            if a:
                return True
            if not self.a.enregistrement():
                self.a.repond(m, sip.reponse_a(m, 480, 'Temporarily Unavailable'))
                return True
            self._entrant(m)
            return True
        if meth == 'ACK':
            if a and a.ok is not None and a.ok[0].cseq()[0] == m.cseq()[0]:
                a.ok = None
                self._desarme(a, 'ok')
                if a.reponse_dans_ack:
                    a.reponse_dans_ack = False
                    s = _sdp_de(m)
                    if s:
                        self._reponse_distante(a, s)
                    elif a.offre_dans_ok and not a.distant:
                        self._log(a, 'pas de reponse a notre offre')
                        self._bye(a)
                        self._fin(a, 0, 'pas de media')
            return True
        if meth == 'CANCEL':
            if not a or not a.invite_entrant or ztr.branche(a.invite_entrant) != ztr.branche(m):
                self.a.repond(m, sip.reponse_a(m, 481, 'Call/Transaction Does Not Exist'))
                return True
            self.a.repond(m, sip.reponse_a(m, 200, 'OK'))
            if a.etat in (PREPARATION, ENTRANT):
                a.fiable = None
                self._repond_invite(a, 487, 'Request Terminated')
                self._fin(a, 487, 'annule')
            return True
        if not a or a.etat == FINI or _tag(m.un('From')) != a.tag_distant or _tag(m.un('To')) != a.tag_local:
            self.a.repond(m, sip.reponse_a(m, 481, 'Call/Transaction Does Not Exist'))
            return True
        self._dans_dialogue_recu(a, m)
        return True

    def _par_call_id(self, cid):
        for a in self.appels.values():
            if a.call_id == cid:
                return a
        return None

    def _entrant(self, m):
        self.a.repond(m, sip.reponse_a(m, 100, 'Trying'))
        o = _sdp_de(m)
        sans_offre = o is None and not m.corps
        evs = self.p.evs and self.a.evs_modem
        if not sans_offre and (o is None or o.voix(evs) is None or o.port == 0):
            self.j('appel entrant sans offre utilisable : refuse')
            self.a.repond(m, sip.reponse_a(m, 488, 'Not Acceptable Here'))
            return
        port = self.a.port_libre()
        if not port:
            self.a.repond(m, sip.reponse_a(m, 486, 'Busy Here'))
            return
        a = Appel(self.prochain, True)
        self.prochain += 1
        appelant = ''
        for pai in m.tous('P-Asserted-Identity'):
            u = _uri(pai)
            if not appelant or u.startswith('tel:'):
                appelant = u
        if not appelant:
            appelant = _uri(m.un('From'))
        if 'id' in (m.un('Privacy') or '') or 'anonymous' in appelant:
            appelant = ''
        a.numero = numero_de(appelant) if appelant else ''
        a.call_id = m.un('Call-ID', '')
        a.tag_distant = _tag(m.un('From'))
        a.tag_local = self._hex(5)
        a.uri_distante = '<%s>' % _uri(m.un('From'))
        a.uri_locale = '<%s>' % _uri(m.un('To'))
        a.cible = _uri(m.un('Contact'))
        a.routes = m.tous('Record-Route')
        a.invite_entrant = m
        a.port = port
        a.sdp_id = a.sdp_version = self._session_sdp()
        if not a.cible:
            self.a.rend_port(port)
            self.a.repond(m, sip.reponse_a(m, 400, 'Bad Request'))
            return
        if sans_offre:
            # pas d'offre : la nôtre dans le 200, la réponse dans l'ACK ; pas
            # de conditions sans offre où les négocier
            a.local = zsdp.offre(self.p, self.a.adresse(), port, a.sdp_id, self.a.evs_modem)
            a.local.qos.present = False
            a.offre_dans_ok = True
            self.appels[a.id] = a
            self._log(a, 'entrant sans offre')
            self._pret_entrant(a)
            return
        rep = zsdp.reponse(self.p, o, self.a.adresse(), port, a.sdp_id, self.a.evs_modem)
        if rep is None:
            self.a.rend_port(port)
            self.a.repond(m, sip.reponse_a(m, 488, 'Not Acceptable Here'))
            return
        a.distant = o
        a.ressources_en_face = zsdp.ressources_en_face(o)
        options = [x.lower() for x in m.tous('Supported') + m.tous('Require')]
        a.qualite = o.qos.present and self.p.preconditions and '100rel' in options
        if a.qualite:
            zsdp.fixe_qos(rep, self.porteuse, a.ressources_en_face, not a.ressources_en_face)
        else:
            rep.qos.present = False
        rep.sens = zsdp.sens_de(zsdp.recoit(o.sens), zsdp.envoie(o.sens))
        a.local = rep
        a.distant_en_attente = not zsdp.recoit(o.sens)
        self.appels[a.id] = a
        self._log(a, 'entrant' + (' (conditions de qualite)' if a.qualite else ''))
        if a.qualite:
            # des ressources qui ne viennent jamais ne gardent pas l'appel
            self._arme(a, 'progression', self.limite, lambda: self._sans_ressources(a))
            self._repond_invite(a, 183, 'Session Progress', fiable=True, corps=True)
            a.reponse_fiable_envoyee = True
        self._pret_entrant(a)

    def _sans_ressources(self, a):
        if a.etat != PREPARATION:
            return
        a.fiable = None
        self._repond_invite(a, 580, 'Precondition Failure')
        self._fin(a, 580, 'pas de ressources')

    def _repond_invite(self, a, code, raison, fiable=False, corps=False):
        inv = a.invite_entrant
        r = sip.reponse_a(inv, code, raison, tag=a.tag_local)
        if 100 < code < 300:
            self._commun(r, a, corps)
            r.ajoute('Supported', '100rel, precondition, timer')
        if fiable:
            r.ajoute('Require', '100rel, precondition' if a.qualite else '100rel')
            a.rseq += 1
            r.ajoute('RSeq', a.rseq)
        if 200 <= code < 300 and a.session_intervalle:
            r.ajoute('Session-Expires', '%d;refresher=%s' % (a.session_intervalle,
                                                              'uas' if a.nous_rafraichissons else 'uac'))
            if 'timer' in [x.lower() for x in inv.tous('Supported')]:
                r.ajoute('Require', 'timer')
        if fiable:
            # répété jusqu'au PRACK (RFC 3262 §3)
            a.fiable = r
            a.fiable_intervalle, a.fiable_ecoule = self.t1, 0.0
            self._arme(a, 'fiable', self.t1, lambda: self._repete_fiable(a))
        if 200 <= code < 300:
            a.ok = (inv, r)
            a.ok_intervalle, a.ok_ecoule = self.t1, 0.0
            self._arme(a, 'ok', self.t1, lambda: self._repete_ok(a))
        self.a.repond(inv, r)

    def _repete_fiable(self, a):
        if a.fiable is None:
            return
        a.fiable_ecoule += a.fiable_intervalle
        if a.fiable_ecoule >= 64 * self.t1:
            self._log(a, 'pas de PRACK')
            a.fiable = None
            self._repond_invite(a, 504, 'Server Time-out')
            self._fin(a, 0, 'pas de PRACK')
            return
        self.a.repond(a.invite_entrant, a.fiable)
        a.fiable_intervalle *= 2
        self._arme(a, 'fiable', a.fiable_intervalle, lambda: self._repete_fiable(a))

    def _repete_ok(self, a):
        """RFC 3261 §13.3.1.4 : notre 2xx jusqu'à l'ACK, 64×T1 au plus."""
        if a.ok is None:
            return
        a.ok_ecoule += a.ok_intervalle
        if a.ok_ecoule >= 64 * self.t1:
            self._log(a, 'pas d ACK')
            a.ok = None
            self._bye(a)
            self._fin(a, 0, 'pas d ACK')
            return
        self.a.repond(*a.ok)
        a.ok_intervalle = min(a.ok_intervalle * 2, self.p.t2)
        self._arme(a, 'ok', a.ok_intervalle, lambda: self._repete_ok(a))

    def _pret_entrant(self, a):
        if not a.entrant or a.etat != PREPARATION:
            return
        if a.qualite:
            self._update_qos(a)
            if a.fiable or not a.ressources_en_face or not self.porteuse:
                return
        self._desarme(a, 'progression')
        self._repond_invite(a, 180, 'Ringing')
        self._etat(a, ENTRANT)
        self._arme(a, 'sonnerie', self.p.sonnerie, lambda: self._pas_decroche(a))

    def _pas_decroche(self, a):
        if a.etat != ENTRANT:
            return
        self._repond_invite(a, 480, 'Temporarily Unavailable')
        self._fin(a, 0, 'pas decroche')

    def decroche(self, ident):
        a = self.appels.get(ident)
        if not a or not a.entrant or a.etat != ENTRANT:
            return False
        self._desarme(a, 'sonnerie')
        se = a.invite_entrant.un('Session-Expires')
        if se:
            n = se.split(';')[0].strip()
            if n.isdigit() and int(n):
                ref = sip.parametres(';' + se.partition(';')[2]).get('refresher')
                peut = 'timer' in [x.lower() for x in a.invite_entrant.tous('Supported')]
                a.nous_rafraichissons = ref == 'uas' if ref else not peut
                a.session_intervalle = max(int(n), self.p.min_se)
        if not a.reponse_fiable_envoyee and a.local:
            a.local.qos.present = False
        self._repond_invite(a, 200, 'OK', corps=not a.reponse_fiable_envoyee)
        if a.offre_dans_ok:
            a.reponse_dans_ack = True
        a.confirme = True
        if a.session_intervalle:
            self._session(a, a.session_intervalle, a.nous_rafraichissons)
        self._etat(a, EN_COURS)
        self._medias(a)
        return True

    def _dans_dialogue_recu(self, a, m):
        meth = m.methode
        if meth == 'BYE':
            self.a.repond(m, sip.reponse_a(m, 200, 'OK'))
            self._fin(a, 0, 'raccroche en face')
            return
        if meth == 'PRACK':
            ok = a.fiable is not None and (m.un('RAck') or '').startswith('%d ' % a.rseq)
            if not ok:
                self.a.repond(m, sip.reponse_a(m, 481, 'Call/Transaction Does Not Exist'))
                return
            a.fiable = None
            self._desarme(a, 'fiable')
            if _sdp_de(m):
                self._offre_recue(a, m)
                return
            self.a.repond(m, sip.reponse_a(m, 200, 'OK'))
            self._pret_entrant(a)
            return
        if meth in ('UPDATE', 'INVITE'):
            self._offre_recue(a, m)
            return
        self.a.repond(m, sip.reponse_a(m, 200, 'OK'))

    def _offre_recue(self, a, m):
        invite = m.methode == 'INVITE'
        o = _sdp_de(m)
        if invite and a.ok is not None:
            self.a.repond(m, sip.reponse_a(m, 491, 'Request Pending'))
            return
        if not invite and o and a.offre_en_cours:
            self.a.repond(m, sip.reponse_a(m, 491, 'Request Pending'))
            return
        if invite:
            self.a.repond(m, sip.reponse_a(m, 100, 'Trying'))
        c = _uri(m.un('Contact'))
        if c:
            a.cible = c
        r = sip.reponse_a(m, 200, 'OK')
        corps = False
        if o:
            rep = zsdp.reponse(self.p, o, self.a.adresse(), a.port, a.sdp_id, self.a.evs_modem)
            if rep is None:
                self.a.repond(m, sip.reponse_a(m, 488, 'Not Acceptable Here'))
                return
            a.distant = o
            a.ressources_en_face = zsdp.ressources_en_face(o)
            a.sdp_version += 1
            rep.version = a.sdp_version
            rep.sens = zsdp.sens_de(zsdp.recoit(o.sens), zsdp.envoie(o.sens))
            if a.qualite and o.qos.present:
                rep.qos.present = True
                zsdp.fixe_qos(rep, self.porteuse or a.confirme, o.qos.local_pret)
            else:
                rep.qos.present = False
            a.local = rep
            a.distant_en_attente = not zsdp.recoit(o.sens)
            corps = True
        elif invite:
            # re-INVITE sans offre : la nôtre dans le 2xx, la réponse dans l'ACK
            a.local = self._prochain_sdp(a)
            a.local.sens = zsdp.ENVOI_RECEPTION
            a.reponse_dans_ack = True
            corps = True
        self._commun(r, a, corps)
        r.ajoute('Supported', '100rel, precondition, timer')
        se = m.un('Session-Expires')
        if se:
            ref = sip.parametres(';' + se.partition(';')[2]).get('refresher', 'uac')
            r.ajoute('Session-Expires', '%s;refresher=%s' % (se.split(';')[0].strip(), ref))
            if 'timer' in [x.lower() for x in m.tous('Supported')]:
                r.ajoute('Require', 'timer')
        if m.methode != 'PRACK':
            self._minuteur_session(a, r, False)
        if invite:
            a.ok = (m, r)
            a.ok_intervalle, a.ok_ecoule = self.t1, 0.0
            self._arme(a, 'ok', self.t1, lambda: self._repete_ok(a))
        self.a.repond(m, r)
        if a.etat == PREPARATION:
            self._pret_entrant(a)
            return
        if a.confirme or not a.entrant:
            self._medias(a)
        self._change(a)

    def deux_cents_isole(self, r):
        """Un 2xx d'INVITE dont la transaction est finie : notre ACK s'est perdu."""
        a = self._par_call_id(r.un('Call-ID', ''))
        if not a:
            return
        tag = _tag(r.un('To'))
        if tag and tag != a.tag_distant:
            return self._autre_branche(a, r)
        if a.dernier_ack is not None and r.cseq()[0] == a.dernier_ack.cseq()[0]:
            self.a.hors_transaction(a.dernier_ack)

    # --- commandes de ztMETRO
    def raccroche(self, ident):
        a = self.appels.get(ident)
        if not a or a.etat == FINI:
            return False
        if a.entrant and not a.confirme:
            a.fiable = None
            self._repond_invite(a, 486, 'Busy Here')
            self._fin(a, 0, 'refuse')
        elif not a.entrant and not a.confirme:
            self._annule(a)
            self._fin(a, 0, 'raccroche')
        else:
            self._bye(a)
            self._fin(a, 0, 'raccroche')
        return True

    def touche(self, ident, c):
        a = self.appels.get(ident)
        if not a or a.canal is None or a.etat not in (EN_COURS, SONNERIE_EN_FACE):
            return False
        self.a.media_touche(a.canal, c)
        return True

    def perdu(self):
        """Enregistrement ou liaison IMS perdus : tout s'arrête ici."""
        for a in list(self.appels.values()):
            self._fin(a, 0, 'enregistrement IMS perdu', a.etat == COMPOSITION)
        self.porteuse = False

    def sans_voix(self, canal):
        """Le moteur de voix ne reçoit plus rien (16:05, événement 1 ou 2).
        Comme le programme de Samsung (d'après call.cc) : pendant le média
        précoce, sonnerie locale ; un appel en cours qui attend de la voix
        finit ; un appel en attente continue."""
        for a in list(self.appels.values()):
            if a.canal != canal:
                continue
            if a.media_precoce and not a.confirme:
                self._log(a, 'pas de media precoce : sonnerie locale')
                a.media_precoce = False
                self._change(a)
            elif (a.etat == EN_COURS and a.local and a.distant and zsdp.recoit(a.local.sens)
                  and zsdp.envoie(a.distant.sens)):
                self._log(a, 'plus de voix : fin')
                self._bye(a)
                self._fin(a, 0, 'plus de voix')
            return

    # --- porteuse et médias
    def porteuse_de_voix(self, ident, qci, ajoutee):
        if qci != 1:
            return       # QCI 1 : la voix (TS 23.203)
        if not ajoutee and self.porteuse and ident != self.porteuse_id:
            return
        self.porteuse, self.porteuse_id = ajoutee, ident
        if ajoutee:
            for a in list(self.appels.values()):
                self._update_qos(a)
                self._pret_entrant(a)

    def _reponse_distante(self, a, s):
        a.distant = s
        a.ressources_en_face = zsdp.ressources_en_face(s)
        a.distant_en_attente = not zsdp.recoit(s.sens)
        if not a.entrant or a.confirme:
            self._medias(a)
        self._update_qos(a)

    def _medias(self, a):
        if a.etat == FINI or not a.local or not a.distant or a.distant.port == 0 or not a.distant.voix():
            return
        if a.media_occupe:
            a.media_a_refaire = True
            return
        reg = zsdp.reglage_media(a.local, a.distant, a.entrant, self.p, a.offre_dans_ok)
        if reg is None:
            return
        a.media_occupe = True

        def fini():
            a.media_occupe = False
            if a.etat == FINI:
                if a.canal is not None:
                    self.a.media_ferme(a.canal)
                    a.canal = None
                if a.port:
                    self.a.rend_port(a.port)
                    a.port = 0
                self._son()
                return
            if a.media_a_refaire:
                a.media_a_refaire = False
                self._medias(a)
            self._son()

        if a.canal is None:
            def ouvert(canal):
                a.canal = canal
                fini()
                if canal is not None or a.etat == FINI:
                    return
                self._log(a, 'le moteur de voix a refuse les medias')
                if not a.confirme and not a.entrant:
                    self._annule(a)
                    self._fin(a, 0, 'pas de media', True)
                else:
                    self._bye(a)
                    self._fin(a, 0, 'pas de media')
            self.a.media_ouvre(reg, ouvert)
        else:
            self.a.media_modifie(a.canal, reg, lambda ok: fini())
        self._son()

    # --- minuteur de session (RFC 4028)
    def _minuteur_session(self, a, m, nous_uac):
        se = m.un('Session-Expires')
        n = 0
        if se and se.split(';')[0].strip().isdigit():
            n = int(se.split(';')[0])
        ref = sip.parametres(';' + se.partition(';')[2]).get('refresher', 'uas') if se else ''
        self._session(a, n, (ref == 'uac') == nous_uac)

    def _session(self, a, n, nous):
        self._desarme(a, 'session')
        if n < 90:          # aucun en vigueur (90 s au moins, RFC 4028)
            a.session_intervalle = 0
            return
        a.session_intervalle, a.nous_rafraichissons = n, nous
        if nous:
            self._arme(a, 'session', n / 2, lambda: self._rafraichit(a))
        else:
            marge = min(32, n // 3)
            self._arme(a, 'session', n - marge, lambda: self._expire(a))

    def _expire(self, a):
        if a.etat == FINI:
            return
        self._log(a, 'session pas rafraichie')
        self._bye(a)
        self._fin(a, 0, 'session expiree')

    def _rafraichit(self, a):
        if a.etat == FINI:
            return
        m = self._dans_dialogue(a, 'UPDATE')
        reg = self.a.enregistrement()
        m.ajoute('Contact', reg['contact'] if reg else '')
        m.ajoute('Supported', 'timer')
        m.ajoute('Session-Expires', '%d;refresher=uac' % a.session_intervalle)

        def fin(r):
            if r is not None and r.code < 200:
                return
            if a.etat == FINI:
                return
            if r is None or r.code in (481, 408):
                self._bye(a)
                self._fin(a, r.code if r else 408, 'rafraichissement en echec')
                return
            if r.code < 300 and r.un('Session-Expires'):
                self._minuteur_session(a, r, True)
            else:
                self._session(a, a.session_intervalle, True)
        self.a.envoie(m, fin)
