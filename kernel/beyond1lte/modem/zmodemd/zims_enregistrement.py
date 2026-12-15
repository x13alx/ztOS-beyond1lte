# SPDX-License-Identifier: GPL-2.0
# zims : enregistrement IMS (TS 24.229 §5.1.1, TS 33.203). ztOS beyond1lte,
# 0.6, ligne 5.
#
# Notre code. Déroulé et garde-fous relevés en lisant shannond c17ee97
# core/ims/registration.cc en entier (docs/reference/38 §5) et s21-modem
# 1cd7f76 src/ims_register_ipsec.py, ims_reg_keeper.py (docs/reference/40 §6) :
#   1. REGISTER sans protection, avec Security-Client ;
#   2. 401 : défi -> la carte (par le modem) -> RES, CK, IK ;
#   3. quatre liaisons chiffrées, puis REGISTER protégé (Security-Verify) ;
#   4. 200 : enregistré ; renouvellement 600 s avant l'échéance (moitié si
#      courte) ; reprises : base et plafond du profil, délai tiré entre la
#      moitié et la totalité ; jamais plus de trois défis de suite.
#
# Cette pièce ne fait rien elle-même : elle demande, par des fonctions
# données à la construction (envoi SIP, défi à la carte, pose et retrait des
# liaisons, minuteries, état). Le démon les branche sur le modem et le noyau ;
# les essais sur un faux serveur. Journal : méthode, code, séquence ; jamais
# une identité, une adresse, une clé.
import os
import random

import zims_securite as sec
import zims_sip as sip

ARRETE, NON_PROTEGE, DEFI, PROTEGE, ENREGISTRE, ATTENTE, SORTIE = (
    'arrete', 'demande', 'defi', 'demande protegee', 'enregistre', 'attente', 'sortie')


class Enregistrement:
    def __init__(self, profil, identite, actions, journal, alea=os.urandom, hasard=random.random,
                 modele='SM-G973F', version='0.6'):
        self.p, self.id, self.a, self.j = profil, identite, actions, journal
        self.alea, self.hasard = alea, hasard
        self.agent = profil.agent_pour(modele, version)
        self.etat = ARRETE
        self.echecs = 0
        self.defis = 0
        self.cseq = 0
        self.call_id = None
        self.duree = None
        self.plan = None
        self.serveur = None
        self.ue = None
        self.dernier_defi = None
        self.route = []
        self.expire = 0
        self.base_ports = profil.port_serveur_protege

    # --- états
    def _etat(self, e):
        self.etat = e
        self.a.etat(e == ENREGISTRE)

    def demarre(self, ue_ip, pcscfs):
        self.ue_ip, self.pcscfs, self.k_pcscf = ue_ip, list(pcscfs), 0
        self.call_id = '%s@%s' % (self.alea(8).hex(), ue_ip)
        self.cseq = 0
        self._premiere()

    @property
    def pcscf(self):
        return self.pcscfs[self.k_pcscf % len(self.pcscfs)]

    def _uri_registrar(self):
        return 'sip:' + self.id.domaine

    def _nouveau_ue(self):
        spi_c, spi_s = sec.nouveaux_spi(self.alea)
        # ports protégés : client et serveur du profil, +2 à chaque nouvel
        # enregistrement (shannond avance de 100, le S21 tire au hasard : les
        # deux évitent de reprendre des ports que le réseau garde)
        pc = self.p.port_client_protege + (self.base_ports - self.p.port_serveur_protege)
        ps = self.base_ports
        self.base_ports += 2
        return sec.Mecanisme('', '', spi_c, spi_s, pc, ps)

    def _register(self, protege, autorisation, expires=None):
        self.cseq += 1
        self.duree = expires
        ue = self.ue
        port = ue.port_s if protege else self.p.port_local
        m = sip.Message('REGISTER', self._uri_registrar())
        m.ajoute('Via', 'SIP/2.0/UDP %s:%d;branch=z9hG4bK%s;rport' % (self._h(self.ue_ip), port,
                                                                      self.alea(6).hex()))
        m.ajoute('x13alx-Forwards', 70)
        m.ajoute('From', '<%s>;tag=%s' % (self.id.impu, self.alea(4).hex()))
        m.ajoute('To', '<%s>' % self.id.impu)
        m.ajoute('Call-ID', self.call_id)
        m.ajoute('CSeq', '%d REGISTER' % self.cseq)
        m.ajoute('Contact', self.contact(port))
        m.ajoute('Expires', self.p.duree_enregistrement if expires is None else expires)
        m.ajoute('Supported', 'path, sec-agree')
        m.ajoute('Require', 'sec-agree')
        m.ajoute('Proxy-Require', 'sec-agree')
        m.ajoute('Allow', 'INVITE, ACK, CANCEL, BYE, UPDATE, PRACK, MESSAGE, OPTIONS, INFO, NOTIFY, REFER')
        m.ajoute('Authorization', autorisation)
        pani = self.a.pani() if hasattr(self.a, 'pani') else ''
        if pani:
            m.ajoute('P-Access-Network-Info', pani)
        m.ajoute('User-Agent', self.agent)
        if self.p.ipsec:
            if protege:
                m.ajoute('Security-Verify', self.serveur.texte())
            m.ajoute('Security-Client', ', '.join(
                x.texte() for x in sec.offre_client(ue.spi_c, ue.spi_s, ue.port_c, ue.port_s,
                                                    self.p.integrite, self.p.chiffrement)))
        self.j('-> %s%s' % (m.resume(), ' (protege)' if protege else ''))
        self.a.envoie(m, protege, self.pcscf, self.serveur.port_s if protege else self.p.port_pcscf)
        self.a.arme('enregistrement', self.p.timer_f, self._sans_reponse)

    def contact(self, port=None):
        """Notre Contact : adresse, port serveur protégé (celui où le P-CSCF
        envoie ses demandes, endpoint.cc port()), services voix et SMS."""
        if port is None:
            port = self.ue.port_s if self.plan else self.p.port_local
        return ('<sip:%s:%d>;+g.3gpp.icsi-ref="urn%%3Aurn-7%%3A3gpp-service.ims.icsi.mmtel";'
                '+g.3gpp.smsip' % (self._h(self.ue_ip), port))

    def _h(self, ip):
        return '[%s]' % ip if ':' in ip else ip

    def _premiere(self):
        self._retire()
        self.ue = self._nouveau_ue()
        self.serveur = None
        self.defis = 0
        self.dernier_defi = None
        self._etat(NON_PROTEGE)
        self._register(False, sec.autorisation_initiale(self.id.impi, self.id.domaine,
                                                         self._uri_registrar()))

    def _retire(self):
        if self.plan:
            self.a.retire_ipsec(self.plan)
            self.plan = None

    # --- réponses
    def recoit(self, m, protege):
        if m.demande:
            return self._demande(m, protege)
        n, meth = m.cseq()
        if meth != 'REGISTER' or m.un('Call-ID') != self.call_id or n != self.cseq:
            return
        if 100 <= m.code < 200:
            return
        self.a.desarme('enregistrement')
        self.j('<- %s' % m.resume())
        if m.code == 401:
            return self._defi(m)
        if m.code == 200:
            return self._accepte(m)
        if m.code == 423:
            mini = m.un('Min-Expires')
            if mini and mini.isdigit():
                self.p_expire_mini = int(mini)
        return self._echec('refus %d' % m.code, m.un('Retry-After'))

    def _defi(self, m):
        self.defis += 1
        d = sec.lit_defi(m.un('WWW-Authenticate', ''))
        if self.defis > 3 or not d or d['algorithm'].upper() != 'AKAV1-MD5':
            return self._echec('defi refuse (%s)' % ('trop de defis' if d else 'forme'))
        if d['nonce'] == self.dernier_defi:
            return self._echec('meme defi apres resynchronisation')
        ra = sec.rand_autn(d['nonce'])
        if not ra:
            return self._echec('nonce illisible')
        if self.p.ipsec:
            srv = sec.choix_serveur(m.tous('Security-Server'), self.p.integrite, self.p.chiffrement)
            if not srv:
                return self._echec('aucun mecanisme commun')
            self.serveur = srv
        self.dernier_defi = d['nonce']
        self._etat(DEFI)
        self.a.aka(ra[0], ra[1], lambda r: self._reponse_carte(d, r))

    def _reponse_carte(self, defi, r):
        uri = self._uri_registrar()
        if r is None:
            return self._echec('carte : pas de reponse')
        if r['etat'] == 0:
            self.j('carte : reponse au defi (%d, %d, %d octets)' % (len(r['res']), len(r['ck']),
                                                                    len(r['ik'])))
            if self.p.ipsec:
                self._retire()
                self.plan = sec.Plan(self.ue_ip, self.pcscf, self.ue, self.serveur, r['ck'], r['ik'])
                self.ue.alg, self.ue.ealg = self.serveur.alg, self.serveur.ealg
                if not self.a.pose_ipsec(self.plan):
                    self.plan = None
                    return self._echec('liaisons chiffrees refusees par le noyau')
            self._etat(PROTEGE)
            return self._register(True, sec.autorisation(defi, self.id.impi, uri, 'REGISTER',
                                                         res=sec.Secret(r['res'])), self.duree)
        if r['etat'] in (4, 5) and r['auts']:
            self.j('carte : desynchronisation, jeton renvoye')
            return self._register(False, sec.autorisation(defi, self.id.impi, uri, 'REGISTER',
                                                          auts=r['auts']))
        self.j('carte : echec du defi (etat %d)' % r['etat'])
        # réseau refusé par la carte : on le dit une fois, réponse vide
        self._register(False, sec.autorisation(defi, self.id.impi, uri, 'REGISTER'))

    def _accepte(self, m):
        exp = None
        for c in m.tous('Contact'):
            _, prm = sip.adresse_de(c)
            if 'expires' in prm and prm['expires'].isdigit():
                exp = int(prm['expires'])
        if exp is None:
            e = m.un('Expires')
            exp = int(e) if e and e.isdigit() else self.p.duree_enregistrement
        if self.etat == SORTIE or self.duree == 0:
            self.j('sortie acceptee')
            return self.arrete()
        if exp == 0:
            return self._echec('enregistrement de duree nulle')
        self.route = m.tous('Service-Route')
        self.expire = exp
        self.echecs = 0
        self.defis = 0
        self._etat(ENREGISTRE)
        self.j('enregistre pour %d s' % exp)
        avant = exp - 600 if exp > 1200 else exp / 2
        self.a.arme('renouvellement', avant, self._renouvelle)

    def _renouvelle(self):
        # au renouvellement : nouveaux numéros de liaison et ports ; si le
        # réseau redonne un défi, il attend la réponse sur les nouvelles
        # liaisons (registration.cc)
        self.ue = self._nouveau_ue()
        self.defis = 0
        self._register(True, sec.autorisation_initiale(self.id.impi, self.id.domaine,
                                                        self._uri_registrar()))

    def _sans_reponse(self):
        self._echec('pas de reponse')

    def _echec(self, pourquoi, apres=None):
        self._retire()
        self.echecs += 1
        self.k_pcscf += 1          # serveur suivant
        if apres and apres.split(';')[0].strip().isdigit():
            d = int(apres.split(';')[0])
        else:
            plafond = min(self.p.reprise_max, self.p.reprise_base * 2 ** (self.echecs - 1))
            d = plafond * (0.5 + 0.5 * self.hasard())
        self.j('enregistrement en echec : %s ; nouvel essai dans %d s' % (pourquoi, d))
        self._etat(ATTENTE)
        self.a.arme('enregistrement', d, self._premiere)

    def _demande(self, m, protege):
        """Avis du réseau sur l'état d'enregistrement (NOTIFY reg-event) :
        le contenu n'est pas lu dans ce lot ; un avis « terminé » par le
        réseau relance tout (docs/reference/38 §5). Hors des liaisons
        chiffrées alors qu'elles existent : jeté."""
        if self.plan and not protege:
            self.j('<- %s hors des liaisons chiffrees : jete' % m.methode)
            return None
        return sip.reponse_a(m, 200, 'OK')

    def sortie(self):
        """Désenregistrement : demande de durée nulle, par les liaisons."""
        if self.etat != ENREGISTRE:
            self.arrete()
            return
        self.a.desarme('renouvellement')
        self._etat(SORTIE)
        self._register(True, sec.autorisation_initiale(self.id.impi, self.id.domaine,
                                                        self._uri_registrar()), expires=0)

    def arrete(self):
        for n in ('enregistrement', 'renouvellement'):
            self.a.desarme(n)
        self._retire()
        self._etat(ARRETE)
