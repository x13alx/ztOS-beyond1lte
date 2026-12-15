# SPDX-License-Identifier: GPL-2.0
# zmodemd : le service IMS (VoLTE). ztOS beyond1lte, 0.6, ligne 2.4.
#
# Reprise de notre branche 06-telephonie (79efb12, zmodem_telephonie.py) sur
# le démon de la 0.5.3 : `Ims`, `Voix`, `LectureIsim` et leurs actions sont
# gardés et rebranchés comme un service de plus du Demon. Ne sont PAS repris :
# `Donnees` et `Telephone` de la branche (ceux du démon sont prouvés en
# service), `Son` (c'est SonDAppel du démon qui suit l'état de l'appel, le
# même pour les deux chemins), les SMS par IMS (chez Free, les SMS passent
# par le modem : relevé sur la ROM d'origine ; zims_messages.py et
# zims_sms.py restent dans l'arbre, au banc, non branchés).
#
#   Ims         : liaison IMS (cid 2, mode 3), identité, adresse, prises SIP,
#                 enregistrement, appels VoLTE ;
#   Voix        : le moteur de voix du modem pour un appel (groupe 0x16) ;
#   LectureIsim : les identités de l'ISIM de la carte (lecture seule) ;
#   Ecritures   : la porte de tous les envois nouveaux au modem.
#
# TROIS MODES (Demon, argument telephonie ; témoins lus par zmodemd.mode_volte) :
#   arret      : ce fichier ne fait rien ; aucun service Ims n'existe. C'est
#                le mode de l'image tant qu'aucun témoin n'est posé ;
#   simulation : tout se déroule, chaque envoi nouveau est noté au journal
#                (« simulation W3 : 0d:01 SET, 127 octets ») et rien ne part,
#                ni au modem ni au réseau de Linux. Seule la lecture de
#                l'ISIM est faite (lecture seule de la carte) ;
#   reelle     : les envois partent. Accord de x13alx à la séance (règle 11) :
#                aucun de ces messages n'est prouvé sur notre modem.
# Le choix du chemin d'un appel (VoLTE ou modem) est dans le service Appels
# du démon, qui demande `pret()` puis `appels.compose()`.
#
# Journal : aucune identité, adresse, clé, aucun numéro.
import os

import zmodem_ipc as ipc
import zims_appel as zapp
import zims_enregistrement as zenr
import zims_identite as zid
import zims_profil as zprof
import zims_reseau as zres
import zims_transaction as ztr

CID_IMS = 2
TABLE_IMS = 102             # table de routage de la liaison IMS (à nous)
# Les envois nouveaux, tels que docs/versions/06-s15-pret.md les liste
NOMS_W = {(0x0d, 0x1b): 'W1', (0x0d, 0x01): 'W3', (0x0d, 0x04): 'W3', (0x05, 0x09): 'W6',
          (0x16, 0x08): 'W7', (0x16, 0x09): 'W7', (0x16, 0x06): 'W7', (0x16, 0x01): 'W8',
          (0x16, 0x02): 'W8', (0x16, 0x03): 'W8', (0x16, 0x04): 'W8', (0x16, 0x05): 'W8'}


class Ecritures:
    """La porte des envois nouveaux au modem pour la VoLTE."""

    def __init__(self, d, reel):
        self.d, self.reel = d, reel
        self.faites = []           # (W, groupe, index) : pour les essais et le bilan

    def envoie(self, msg, sur_reponse=None, w=None):
        g, i, typ, donnees = msg
        w = w or NOMS_W.get((g, i), 'W?')
        self.faites.append((w, g, i))
        if not self.reel:
            self.d.journal('simulation %s : %02x:%02x %s, %d octets'
                           % (w, g, i, ipc.TYPE_NOM.get(typ, typ), len(donnees)))
            return None
        return self.d.envoie(g, i, typ, donnees, sur_reponse=sur_reponse)


def lte(etat):
    r = etat.donnees
    return bool(r and r['etat'] in ('home', 'roaming') and ipc.technologie(r['act']) == '4G')


# --- le moteur de voix du modem -------------------------------------------------

class Voix:
    """Un appel = un canal du moteur de voix (shannond voice_engine.cc,
    docs/reference/33 §1) : canal, codec, options, touches, départ ; fin :
    arrêt, suppression. C'est le modem qui envoie et reçoit les paquets de
    voix : rien ne passe par Linux."""

    def __init__(self, ecr, profil):
        self.e, self.p = ecr, profil
        self.canaux = set()
        self.ports = set()

    def port_libre(self):
        for k in range(32):
            p = self.p.port_voix + 2 * k
            if p not in self.ports:
                self.ports.add(p)
                return p
        return 0

    def rend_port(self, p):
        self.ports.discard(p)

    def _messages(self, canal, reg, operation):
        c = reg['codec']
        haut = c.mode_haut()
        if haut is None:
            haut = 8 if c.nom.upper() == 'AMR-WB' else 7
        out = [ipc.canal_de_voix(canal, operation, reg['adresse_locale'], reg['adresse_distante'],
                                 reg['port_local'], reg['port_distant'], reg['rtcp_distant'])]
        if c.nom.upper() == 'EVS':
            out.append(ipc.codec_evs(canal, c.charge, reg['ptime'], reg['maxptime'], reg['charge_reception'],
                                     self.p.evs_debits, self.p.evs_bandes, self.p.evs_debit_defaut,
                                     self.p.evs_dtx))
        else:
            out.append(ipc.codec_de_voix(canal, c.nom, c.charge, c.frequence, haut, reg['ptime'],
                                         reg['maxptime'], c.octet_aligne, 0, reg['charge_reception']))
        out.append(ipc.options_de_voix(canal, self.p.sans_voix, self.p.sans_controle))
        if reg['touches']:
            t = reg['touches']
            out.append(ipc.touches_de_voix(canal, t.charge, t.frequence, reg['touches_reception']))
        return out

    def _chaine(self, msgs, suite):
        """Un message après l'autre ; suite(True) si tous acceptés."""
        if not msgs:
            return suite(True)

        def apres(code):
            if code != ipc.GEN_OK:
                return suite(False)
            self._chaine(msgs[1:], suite)
        if self.e.envoie(msgs[0], sur_reponse=apres) is None:
            if self.e.reel:
                return suite(False)           # modem perdu : rien n'est parti
            self._chaine(msgs[1:], suite)     # simulation : la suite est notée aussi

    def ouvre(self, reg, suite):
        canal = next(k for k in range(1, 16) if k not in self.canaux)
        self.canaux.add(canal)
        msgs = self._messages(canal, reg, ipc.CANAL_CREER)
        msgs.append(ipc.media_de_voix(canal, ipc.MEDIA_DEPART, reg['actif'], ':' in reg['adresse_locale']))

        def fin(ok):
            if not ok:
                self.ferme(canal)
            suite(canal if ok else None)
        self._chaine(msgs, fin)

    def modifie(self, canal, reg, suite):
        msgs = self._messages(canal, reg, ipc.CANAL_CHANGER)
        msgs.append(ipc.media_de_voix(canal, ipc.MEDIA_MODIFIER, reg['actif'], ':' in reg['adresse_locale']))
        self._chaine(msgs, suite)

    def ferme(self, canal):
        self.e.envoie(ipc.media_de_voix(canal, ipc.MEDIA_ARRET))
        self.e.envoie(ipc.canal_de_voix(canal, ipc.CANAL_SUPPRIMER))
        self.canaux.discard(canal)

    def touche(self, canal, c):
        try:
            self.e.envoie(ipc.touche(canal, c))
        except ValueError:
            pass


# --- l'ISIM ------------------------------------------------------------------------

class LectureIsim:
    """Les identités IMS de l'ISIM (TS 31.103 §4.2.2-4.2.4) : EF_IMPI 6F02,
    EF_DOMAIN 6F03 (transparents), EF_IMPU 6F04 (linéaire fixe, quatre
    enregistrements au plus). Pour chacun : GET RESPONSE, puis lecture à la
    taille dite par la carte. Déroulé de shannond c17ee97 core/ims/isim.cc
    (readImsIdentity, readFile), notre code. Lecture seule ; rien ne sort
    au journal sauf « ISIM lue » ou l'étape qui a manqué. `fin(identite ou
    None)` : None, et l'identité est calculée depuis l'IMSI. `vivante()`
    faux (carte retirée, modem perdu) : la lecture s'arrête sans rien dire."""

    CHEMIN = [0x3f00, 0x7fff]

    def __init__(self, d, typ, aid, fin, vivante=lambda: True):
        self.d, self.typ, self.aid, self.fin, self.vivante = d, typ, aid, fin, vivante
        self.lu = {}

    def lance(self):
        self._fichier(0x6f02)

    def _io(self, cmd, fichier, p1, p2, p3, suite):
        self.d.envoie(*ipc.lecture_sim(cmd, fichier, p1, p2, p3, self.aid, self.typ, self.CHEMIN),
                      sur_sim=lambda r: suite(r) if self.vivante() else None)

    def _manque(self, fichier):
        self.d.journal('carte : ISIM, %04x pas lu ; identite calculee depuis l IMSI' % fichier)
        self.fin(None)

    def _fichier(self, fichier):
        def reponse(r):
            info = ipc.lit_fcp(bytes(r[2])) if r and r[0] in (0x90, 0x91) else None
            if not info:
                return self._manque(fichier)
            taille, longueur, nombre = info
            if not longueur:
                if not 0 < taille <= 255:
                    return self._manque(fichier)
                return self._io(0xb0, fichier, 0, 0, taille,
                                lambda r: self._lu(fichier, [bytes(r[2])] if r and r[0] in (0x90, 0x91)
                                                   else None))
            if longueur > 255:
                return self._manque(fichier)
            self._enregistrements(fichier, longueur, min(nombre, 4), 1, [])
        self._io(0xc0, fichier, 0, 0, 0, reponse)

    def _enregistrements(self, fichier, longueur, n, k, faits):
        if k > n:
            return self._lu(fichier, faits)

        def suite(r):
            if not r or r[0] not in (0x90, 0x91):
                return self._lu(fichier, faits or None)
            self._enregistrements(fichier, longueur, n, k + 1, faits + [bytes(r[2])])
        self._io(0xb2, fichier, k, 4, longueur, suite)

    def _lu(self, fichier, valeurs):
        if not valeurs:
            return self._manque(fichier)
        self.lu[fichier] = valeurs
        if fichier == 0x6f02:
            return self._fichier(0x6f03)
        if fichier == 0x6f03:
            return self._fichier(0x6f04)
        i = zid.depuis_isim(self.lu[0x6f02][0], self.lu[0x6f03][0], self.lu[0x6f04])
        if not i:
            return self._manque(0x6f04)
        self.d.journal('carte : ISIM lue (%d identite(s) publique(s))' % len(i.impus))
        self.fin(i)


# --- le service --------------------------------------------------------------------

class Ims:
    """Un service du Demon (en_ligne, hors_ligne, message, tour,
    carte_retiree). Les conditions avant de démarrer (relevées dans shannond
    core/ims/ims.cc, docs/reference/38 §5) : modem en ligne, carte prête,
    profil pour l'opérateur de la carte, inscrit en 4G, cellule qui annonce
    la VoLTE, identité lue. Puis : liaison IMS, adresse, routage, prises,
    moteur de voix, enregistrement.

    La liaison : 0d:01 cid 2 dans la forme prouvée chez nous (127 octets),
    type IPv4v6 comme le profil de la ROM (ipver vide), P-CSCF demandés dans
    le dernier octet ; 0d:04 de 105 octets, premier octet 3 (IMS). Le profil
    0d:1b de la branche (196 octets, jamais vu sur notre génération) n'est
    pas envoyé tant que l'essai I1 n'a pas montré qu'il le faut
    (PROFIL_0D1B).

    Routage (étude 2.4, voie A) : la liaison IMS a sa table (102), une
    règle « from notre adresse » par famille, et n'accepte pas de route par
    défaut des annonces de routeur : rien d'autre que le SIP ne part par
    elle. Demande IP_MULTIPLE_TABLES et IPV6_MULTIPLE_TABLES dans le noyau
    (fragment pour le shell 1) ; sans elles `ip rule` est refusé et le
    service s'arrête là, en le disant."""

    PROFIL_0D1B = False
    REPRISE = 60.0

    def __init__(self, d, reel, linux=None, version='0.6'):
        self.d = d
        self.reel = reel
        self.e = Ecritures(d, reel)
        self.l = linux or zres.Linux(d.journal, reel)
        self.version = version
        self.identite = None
        self.aka_type = ipc.AKA_USIM
        self.carte = 0             # numéro de la carte lue : une lecture d'avant est écartée
        self._dernier_manque = None
        self._cellule_dite = None
        self.raz()

    def raz(self):
        self.profil = None
        self.lien = None           # config IP de la liaison IMS
        self.adresse = None
        self.pcscfs = []
        self.enr = None
        self.tr = None
        self.transport = None
        self.en_cours = False
        self.aka = None
        self.enregistre = False
        self.voix = None
        self.appels = None

    # --- service
    def en_ligne(self):
        self.identite = None
        self._dernier_manque = None
        self.raz()
        self.d.journal('ims : service en %s' % ('marche' if self.reel else 'simulation (rien ne part)'))

    def hors_ligne(self):
        """Canaux du modem fermés : tout est défait de notre côté, rien
        n'est envoyé."""
        self.carte += 1
        self.arrete(envoi=False)
        self.identite = None

    def carte_retiree(self):
        self.carte += 1
        if self.lien or self.en_cours:
            self.d.journal('ims : carte retiree, liaison IMS rendue')
        self.arrete()
        self.d.desarme('ims-essai')
        self.identite = None

    def tour(self, now):
        pass

    def pret(self):
        """Un appel peut partir par la VoLTE."""
        return self.enregistre and self.appels is not None and self.enr is not None

    # --- la carte
    def carte_lue(self, imsi_brut, longueur_mnc, isim=None):
        """Appelé par Carte quand EF_IMSI est lu. `isim` : (type du modem,
        AID) de l'application ISIM si la carte en a une : ses identités sont
        lues (TS 31.103), et le défi AKA ira à elle (shannond sim.cc akaType,
        TS 33.203 §6.1). Sinon l'identité est calculée depuis l'IMSI (TS
        23.003 §13.2-13.4). Gardée en mémoire seulement."""
        self.carte += 1
        k = self.carte
        imsi = zid.imsi_du_fichier(imsi_brut) if imsi_brut else None
        calculee = zid.depuis_imsi(imsi, longueur_mnc) if imsi else None
        self.aka_type = ipc.AKA_IMS if isim else ipc.AKA_USIM

        def fin(i):
            if k != self.carte:
                return
            self.identite = i or calculee
            if self.identite:
                self.d.journal('ims : identite %s%s' % (self.identite.source,
                               ', defi a l ISIM' if isim else ''))
            else:
                self.d.journal('ims : pas d identite (IMSI illisible)')
            self.essaie()
        if isim:
            LectureIsim(self.d, isim[0], isim[1], fin, lambda: k == self.carte).lance()
        else:
            fin(None)

    def pani(self):
        """P-Access-Network-Info : la cellule 4G de l'inscription données
        (TS 24.229 annexe L.3.1.1 : toujours, là où §5.1 l'indique)."""
        d = self.d
        r = d.etat.donnees
        if not lte(d.etat) or not r.get('tac') or r.get('cellule') is None:
            return ''
        return zid.pani(d.etat.operateur_code or '', r['tac'], r['cellule'])

    # --- démarrage
    def essaie(self):
        d = self.d
        # après un échec, on attend la minuterie : pas de reprise au message suivant
        if self.en_cours or self.lien or d.fd_ipc is None or 'ims-essai' in d.minuteries:
            return
        self.profil = zprof.profil_pour(d.etat.plmn_carte)
        manque = [n for n, ok in (('carte prete', d.etat.sim == 'ready'),
                                  ('profil de l operateur', self.profil is not None),
                                  ('inscrit en 4G', lte(d.etat)),
                                  ('volte annoncee par le reseau', d.etat.volte is True),
                                  ('identite', self.identite is not None)) if not ok]
        if manque:
            if self._dernier_manque != manque:
                self._dernier_manque = manque
                d.journal('ims : en attente (%s)' % ', '.join(manque))
            return
        self._dernier_manque = None
        self.en_cours = True
        p = self.profil
        d.journal('ims : profil %s, liaison %s' % (p.nom, p.apn))
        self.voix = Voix(self.e, p)
        if self.PROFIL_0D1B:
            self.e.envoie(ipc.profil_de_donnees(True, p.apn))
        self.e.envoie(ipc.contexte_pdp(CID_IMS, p.apn, ipc.PROTO_IPV4V6, ipc.PCSCF_V4V6),
                      sur_reponse=self._definie)
        d.arme('ims-attente', 30.0, self._sans_adresse)

    def _definie(self, code):
        if code != ipc.GEN_OK:
            return self._echec('liaison refusee par le modem (0x%04x)' % code)
        self.e.envoie(ipc.activation_pdp(CID_IMS, True, ipc.ACTIVE_IMS),
                      sur_reponse=lambda c: c != ipc.GEN_OK and self._echec('activation refusee (0x%04x)' % c))

    def _sans_adresse(self):
        if self.en_cours and not self.lien:
            self._echec('pas d adresse en 30 s')

    def _echec(self, pourquoi):
        self.d.journal('ims : %s ; nouvel essai dans %g s' % (pourquoi, self.REPRISE))
        self.arrete()
        self.d.arme('ims-essai', self.REPRISE, self.essaie)

    def config_ip(self, r):
        if not self.en_cours or self.lien:
            return
        self.d.desarme('ims-attente')
        self.lien = r
        v4 = r['ip'] if r['ip'] != '0.0.0.0' else None
        self.pcscfs = (r['pcscf4'] + r['pcscf6']) if v4 else (r['pcscf6'] + r['pcscf4'])
        self.d.journal('ims : liaison montee (%s%s), %d serveur(s) P-CSCF'
                       % ('IPv4' if v4 else '', ' IPv6' if r['ipv6_id'] else '', len(self.pcscfs)))
        if not self.pcscfs:
            return self._echec('aucun P-CSCF donne')
        if not self.l.monte(CID_IMS, r, TABLE_IMS):
            return self._echec('interface de la liaison IMS pas montee')
        if v4:
            return self._adresse_prete(v4)
        if not r['ipv6_id']:
            return self._echec('liaison sans adresse')
        self._attend_ipv6(0)

    def _attend_ipv6(self, n):
        """L'adresse IPv6 globale vient des annonces du réseau sur
        l'interface : lue dans /proc/net/if_inet6, une fois par seconde, 10 s
        au plus, à la montée seulement."""
        a = adresse_globale(zres.interface_de(CID_IMS)) if self.l.reel else '2001:db8::1'
        if a:
            if not self.l.route_v6(CID_IMS, a, TABLE_IMS):
                return self._echec('routage de la liaison IMS refuse (tables de routage dans le noyau ?)')
            return self._adresse_prete(a)
        if n >= 10:
            return self._echec('pas d adresse IPv6 globale')
        self.d.arme('ims-ipv6', 1.0, lambda: self._attend_ipv6(n + 1))

    def _adresse_prete(self, adresse):
        self.adresse = adresse
        p = self.profil
        self.transport = zres.Transport(self.l, self.d.veille, self.d.oublie, self._recu, self.d.journal)
        if not self.transport.ouvre_clair(adresse, p.port_local, zres.interface_de(CID_IMS)):
            return self._echec('prises SIP')
        self.tr = ztr.Transactions(self.transport.emet, self._arme, self._desarme, self.d.journal,
                                   t1=p.t1, t2=p.t2, delai=p.timer_b)
        self.tr.via_hote, self.tr.via_port = adresse, p.port_local
        self.tr.sur_demande = self._demande
        # moteur de voix : une fois par enregistrement (voice_engine.cc prepare)
        self.e.envoie(ipc.moteur_de_voix(True, p.port_voix))
        self.e.envoie(ipc.liaison_ims_au_modem(adresse, p.apn, CID_IMS))
        self.appels = zapp.Appels(p, ActionsAppels(self), self.d.journal)
        self.tr.sur_2xx_isole = self.appels.deux_cents_isole
        self.enr = zenr.Enregistrement(p, self.identite, ActionsEnregistrement(self), self.d.journal,
                                       version=self.version)
        self.enr.demarre(adresse, self.pcscfs)

    def _arme(self, nom, delai, f):
        self.d.arme('ims-' + nom, delai, f)

    def _desarme(self, nom):
        self.d.desarme('ims-' + nom)

    # --- SIP
    def _recu(self, m, source):
        if self.tr:
            self.tr.recoit(m, source)

    def _demande(self, m, source):
        if self.appels and self.appels.demande(m, source):
            return
        r = self.enr._demande(m, source.flux != 'clair') if self.enr else None
        if r is not None:
            self.tr.repond(m, r)

    def route(self):
        return ztr.Route('client', self.enr.pcscf, self.enr.serveur.port_s)

    def enregistrement(self):
        if not self.enregistre or not self.enr:
            return None
        e = self.enr
        return {'contact': e.contact(), 'impu': self.identite.impu, 'domaine': self.identite.domaine,
                'routes': list(e.route), 'agent': e.agent, 'pani': self.pani()}

    # --- modem
    def message(self, m):
        c = m.commande
        if c == ipc.NET_REGIST:
            self.essaie()
        elif c == ipc.GPRS_IP_CONFIGURATION:
            r = ipc.lit_config_ip(m.donnees)
            if r and r['cid'] == CID_IMS:
                self.config_ip(r)
        elif c == ipc.GPRS_CALL_STATUS:
            r = ipc.lit_etat_pdp(m.donnees)
            if r and r[0] == CID_IMS and r[1] != 1 and (self.lien or self.en_cours):
                self._echec('liaison IMS coupee par le reseau (cause 0x%02x)' % r[2])
        elif c == ipc.SEC_IMS_AUTH:
            f, self.aka = self.aka, None
            if f:
                f(ipc.lit_aka(m.donnees))
        elif c == ipc.IMS_DEDICATED_BEARER:
            r = ipc.lit_porteuse(m.donnees)
            if r and self.appels:
                self.appels.porteuse_de_voix(r['porteuse'], r['qci'], r['ajoutee'])
        elif c == ipc.IMS_OPTION:
            r = ipc.lit_evenement_media(m.donnees)
            if r and r['evenement'] in (1, 2) and self.appels:
                self.appels.sans_voix(r['canal'])

    def enregistrement_change(self, ok):
        if ok == self.enregistre:
            return
        self.enregistre = ok
        self.d.etat.volte_ims = 'registered' if ok else 'off'
        self.d.journal('ims : %s' % ('enregistre, VoLTE en service' if ok else 'plus enregistre'))
        # nos services : la voix seulement (les SMS passent par le modem)
        self.e.envoie(ipc.etat_ims(ok, sms=False))
        if not ok and self.appels:
            self.appels.perdu()

    def arrete(self, envoi=True):
        """Tout défaire. `envoi` faux : les canaux du modem sont fermés."""
        avait = bool(self.lien or self.en_cours)
        if self.enr:
            self.enr.arrete()
        if self.appels:
            self.appels.perdu()
        if self.transport:
            self.transport.ferme()
        if self.lien:
            self.l.descend(CID_IMS, self.lien, TABLE_IMS,
                           self.adresse if self.adresse and ':' in self.adresse else None)
        for n in list(self.d.minuteries):
            if n.startswith('ims-') and n != 'ims-essai':
                self.d.desarme(n)
        if envoi and avait and self.d.fd_ipc is not None:
            if self.enregistre:
                self.e.envoie(ipc.etat_ims(False, sms=False))
            self.e.envoie(ipc.activation_pdp(CID_IMS, False))
        self.raz()
        self.d.etat.volte_ims = 'off'


class ActionsEnregistrement:
    def __init__(self, ims):
        self.i = ims

    def envoie(self, m, protege, hote, port):
        r = ztr.Route('client' if protege else 'clair', hote, port)
        self.i.tr.envoie(m, r, lambda rep: rep is not None and self.i.enr.recoit(rep, protege))

    def pani(self):
        return self.i.pani()

    def aka(self, rand, autn, suite):
        self.i.aka = suite
        if self.i.e.envoie(ipc.demande_aka(rand, autn, self.i.aka_type)) is None:
            self.i.aka = None          # simulation, ou modem perdu : pas de réponse à attendre

    def pose_ipsec(self, plan):
        if not self.i.l.pose_ipsec(plan):
            return False
        ok = self.i.transport.ouvre_protege(plan.ue.port_c, plan.ue.port_s)
        # Via et Contact portent le port serveur protégé (endpoint.cc port())
        self.i.tr.via_port = plan.ue.port_s
        return ok

    def retire_ipsec(self, plan):
        self.i.transport.ferme_protege()
        self.i.tr.via_port = self.i.profil.port_local
        self.i.l.retire_ipsec(plan)

    def etat(self, ok):
        self.i.enregistrement_change(ok)

    def arme(self, nom, delai, f):
        self.i._arme('enr-' + nom, delai, f)

    def desarme(self, nom):
        self.i._desarme('enr-' + nom)


MOT_D_ETAT = {zapp.COMPOSITION: 'dialing', zapp.SONNERIE_EN_FACE: 'ringing', zapp.ENTRANT: 'incoming',
              zapp.EN_COURS: 'active', zapp.FINI: 'fini'}
# Réponse finale du réseau à notre appel -> le mot de call_result (les mêmes
# que pour un appel par le modem, ipc.FINS_D_APPEL_SORTANT). RFC 3261 §21.
FIN_SIP = {486: 'busy', 600: 'busy', 603: 'rejected', 480: 'noanswer', 408: 'noanswer',
           404: 'unassigned', 604: 'unassigned', 484: 'unassigned', 487: 'ended'}


def fin_volte(code, raison, sortant, decroche):
    """Comment un appel VoLTE a fini, pour call_result."""
    if not code:
        # fini de notre côté : raccroché, ou perdu (enregistrement, voix)
        return 'drop' if ('perdu' in raison or 'plus de voix' in raison) else 'ended'
    if decroche or code < 300:
        return 'ended'
    if not sortant:
        return 'ended'
    return FIN_SIP.get(code, 'drop')


class ActionsAppels:
    def __init__(self, ims):
        self.i = ims
        self.evs_modem = ipc.EVS_AU_MODEM

    def envoie(self, m, sur_reponse):
        return self.i.tr.envoie(m, self.i.route(), sur_reponse)

    def repond(self, demande, r):
        self.i.tr.repond(demande, r)

    def hors_transaction(self, m):
        self.i.tr.emet_hors_transaction(m, self.i.route())

    def annule(self, branche):
        self.i.tr.annule(branche, lambda r: None)

    def via(self):
        return self.i.tr.via_hote, self.i.tr.via_port

    def enregistrement(self):
        return self.i.enregistrement()

    def adresse(self):
        return self.i.adresse

    def media_ouvre(self, reg, suite):
        self.i.voix.ouvre(reg, suite)

    def media_modifie(self, canal, reg, suite):
        self.i.voix.modifie(canal, reg, suite)

    def media_ferme(self, canal):
        self.i.voix.ferme(canal)

    def media_touche(self, canal, c):
        self.i.voix.touche(canal, c)

    def port_libre(self):
        return self.i.voix.port_libre()

    def rend_port(self, p):
        self.i.voix.rend_port(p)

    def son(self, on):
        # le son suit l'état de l'appel (SonDAppel du démon), le même pour
        # la VoLTE et pour le modem : rien à faire ici
        pass

    def change(self, a):
        mot = MOT_D_ETAT.get(a.etat)
        if mot is None:
            return
        self.i.d.appels.appel_volte(a.id, mot, a.entrant, a.numero,
                                    fin_volte(a.fin_code, a.fin_raison, not a.entrant, a.confirme)
                                    if mot == 'fini' else '', a.vers_cs, a.fin_code)

    def arme(self, nom, delai, f):
        self.i._arme(nom, delai, f)

    def desarme(self, nom):
        self.i._desarme(nom)


def adresse_globale(interface, chemin='/proc/net/if_inet6'):
    try:
        with open(chemin) as f:
            for l in f:
                c = l.split()
                if len(c) >= 6 and c[5] == interface and c[3] == '00':     # portée globale
                    h = c[0]
                    return ':'.join(h[k:k + 4] for k in range(0, 32, 4))
    except OSError:
        pass
    return None
