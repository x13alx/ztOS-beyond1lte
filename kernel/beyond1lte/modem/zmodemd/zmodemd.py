#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# zmodemd : notre démon du modem, première version (0.5.2, ligne 5 du plan
# du 2026-12-11). ztOS beyond1lte, 2026-12-12.
#
# Seul propriétaire du modem : il le démarre (à la place de cbd), sert ses
# fichiers (à la place de la RIL), allume la radio, lit l'état de la carte,
# donne l'APN d'attache, suit l'inscription et le signal, et publie l'état
# que ztMETRO lit déjà (/run/ztoscorenetworking/status). Ni appel, ni SMS,
# ni données dans ce lot ; la VoLTE viendra au-dessus (section « services »).
#
#   zmodemd.py demon      [--etat DIR] [--run DIR]
#   zmodemd.py verifie    TOC de radio et copie de NV, sans rien démarrer
#   zmodemd.py copie-nv   une fois : nv_data.bin depuis EFS (lecture seule)
#   zmodemd.py mesures    ce que le démon dit de lui-même
#
# Fichiers : rien dans /usr ni /etc au fonctionnement. État durable dans
# <etat> (/var/lib/zmodem, dans les données) ; état du moment dans <run>
# (/run/zmodemd) et /run/ztoscorenetworking/status.
# Journal : jamais d'IMSI, d'IMEI, d'ICCID, de numéro, de cellule ; de la
# carte, seulement MCC et MNC.
import argparse
import errno
import fcntl
import os
import resource
import select
import signal
import sys
import time

ICI = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, ICI)
import zmodem_ipc as ipc        # noqa: E402
import zmodem_boot as boot      # noqa: E402
import zmodem_nv as znv         # noqa: E402

ETAT = '/var/lib/zmodem'
RUN = '/run/zmodemd'
STATUS = '/run/ztoscorenetworking/status'

# Programmes qui tiendraient aussi le modem (0.5.1 et BX) : jamais deux
# propriétaires. Le démon refuse de démarrer si l'un d'eux tourne.
RIVAUX = ('cbd', 'rild-lite', 'zcell', 'zsms', 'zprops', 'ztoscorenetworkingd',
          'secril_config_svc')

# APN d'attache par réseau de la carte (MCC+MNC). Free (20815) : « free »,
# celui que zcell 0008 envoyait déjà ; jamais vérifié sur le réseau (T6).
# Les autres : « internet », comme le dernier repli de cpd.py (l.1025).
APN_D_ATTACHE = {'20815': 'free'}

OPERATEURS = {'20801': 'Orange', '20810': 'SFR', '20815': 'Free', '20820': 'Bouygues Telecom'}


class Reglages:
    """Délais, en secondes. Les essais les raccourcissent."""
    espacement_ouverture = 0.1     # cpd.py : un message toutes les 0,1 s
    attente_apn = 30.0             # cpd.py apn_tick : 30 s avant, puis entre candidats
    # 2026-12-13 (relevé de x13alx, 0.5.2.3) : seul l'état 0x80 (pas de carte,
    # sec.h l.53) reçu APRÈS une carte prête, et qui DURE ce délai, redémarre
    # le modem ; tout autre état reçu entre-temps l'annule
    attente_carte = 10.0
    attente_en_ligne = 15.0        # après BOOT_OFF, le modem passe en ligne en ~1,5 s (MODEM-SPEC.md)
    pas_en_ligne = 0.5
    reprise = (5.0, 10.0, 20.0, 40.0, 80.0, 160.0, 300.0)
    reprises_max = 6               # puis « panne », plus rien
    mesures_toutes = 600.0         # au plus une écriture du fichier de mesures, quand on est réveillé


def journal_stdout(texte):
    print('zmodemd: %s' % texte, flush=True)


class Proprietaire:
    """Un seul zmodemd (verrou), et aucun autre programme sur le modem."""

    def __init__(self, run, proc='/proc'):
        self.run, self.proc, self.fd = run, proc, None

    def rivaux(self):
        trouves = set()
        for p in os.listdir(self.proc):
            if not p.isdigit():
                continue
            try:
                with open(os.path.join(self.proc, p, 'comm')) as f:
                    c = f.read().strip()
            except OSError:
                continue
            if c in RIVAUX:
                trouves.add(c)
        return sorted(trouves)

    def prend(self):
        os.makedirs(self.run, mode=0o755, exist_ok=True)
        self.fd = os.open(os.path.join(self.run, 'proprietaire'), os.O_RDWR | os.O_CREAT, 0o644)
        try:
            fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            raise OSError(errno.EBUSY, 'un autre zmodemd tient le modem')
        r = self.rivaux()
        if r:
            raise OSError(errno.EBUSY, 'le modem est deja tenu par : %s' % ', '.join(r))
        os.ftruncate(self.fd, 0)
        os.write(self.fd, b'%d\n' % os.getpid())


class Mesures:
    """Ce que le démon mesure de lui-même (principe 4) : réveils et leur
    cause, messages, demandes de fichiers, écritures de NV, redémarrages du
    modem, temps de processeur, mémoire. Écrit dans <run>/mesures quand le
    démon est réveillé de toute façon, jamais par une minuterie à lui."""

    def __init__(self, chemin, horloge):
        self.chemin, self.horloge = chemin, horloge
        self.debut = horloge()
        self.c = dict(reveils=0, reveils_modem=0, reveils_fichiers=0,
                      reveils_minuterie=0, reveils_signal=0, reveils_pin=0,
                      messages_recus=0, messages_envoyes=0,
                      demandes_fichiers=0, ecritures_nv=0,
                      demarrages_modem=0, echecs_demarrage=0)
        self.ecrit_a = 0.0

    def compte(self, cle, n=1):
        self.c[cle] += n

    def instantane(self):
        t = os.times()
        r = resource.getrusage(resource.RUSAGE_SELF)
        d = dict(self.c)
        d['duree_s'] = int(self.horloge() - self.debut)
        d['processeur_ms'] = int((t.user + t.system) * 1000)
        d['memoire_max_kio'] = r.ru_maxrss
        try:
            with open('/proc/self/statm') as f:
                d['memoire_kio'] = int(f.read().split()[1]) * (os.sysconf('SC_PAGE_SIZE') // 1024)
        except (OSError, ValueError, IndexError):
            pass
        return d

    def ecrit(self, force=False):
        now = self.horloge()
        if not force and now - self.ecrit_a < Reglages.mesures_toutes:
            return
        self.ecrit_a = now
        texte = ''.join('%s=%s\n' % kv for kv in sorted(self.instantane().items()))
        try:
            ecrit_texte(self.chemin, texte)
        except OSError:
            pass


def ecrit_texte(chemin, texte, mode=0o644):
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    tmp = chemin + '.neuf'
    with open(tmp, 'w') as f:
        f.write(texte)
    os.chmod(tmp, mode)
    os.rename(tmp, chemin)


class Etat:
    """L'état du modem tel que ztMETRO le lit (zcell.py publish, BX l.1069 ;
    correctifs du modem 0009 et 0010 ; contrat-reseau.md). Clés gardées ;
    « modem= » en plus (démarrage, en ligne, redémarrage, panne)."""

    def __init__(self, chemin, prevenir):
        self.chemin, self.prevenir = chemin, prevenir
        self.raz()
        self.publie_texte = None

    def raz(self):
        self.modem = 'arrete'
        self.sim = 'inconnu'
        self.plmn_carte = None
        self.operateur_code = None
        self.operateur_nom = None
        self.voix = self.donnees = None      # dict de lit_inscription
        self.barres = 0
        self.volte = None
        self.version = None
        self.essais = None     # essais restants du code PIN (05:08), si le modem le dit
        self.pin = ''          # '', envoye, faux, refuse : la dernière saisie (jamais le code)

    def inscrit(self):
        return any(r and r['etat'] in ('home', 'roaming') for r in (self.voix, self.donnees))

    def inscription(self):
        for r in (self.voix, self.donnees):
            if r and r['etat'] in ('home', 'roaming'):
                return r['etat']
        etats = [r['etat'] for r in (self.voix, self.donnees) if r]
        for e in ('denied', 'limited', 'searching'):
            if e in etats:
                return 'denied' if e == 'limited' else e
        return 'none'

    def texte(self):
        reg = self.inscription()
        op = ''
        if self.operateur_code:
            op = self.operateur_nom or OPERATEURS.get(self.operateur_code, self.operateur_code)
        ps = self.donnees and self.donnees['etat'] in ('home', 'roaming')
        tech = ipc.technologie(self.donnees['act']) if ps else ''
        # ztMETRO n'affiche la carte que pour « ready » ; tout le reste
        # (inconnu tant que le modem n'a pas répondu) se lit « No SIM ».
        sim = self.sim
        barres = self.barres if reg in ('home', 'roaming') else 0
        return ('modem=%s\nsim=%s\noperator=%s\nbars=%d\nregistered=%s\ntech=%s\nairplane=0\n'
                'data=0\ndata_on=0\ncall=idle\ncall_number=\nnet_mode=lte\n'
                'sim_retries=%s\nsim_pin=%s\n'
                % (self.modem, sim, op, barres, reg, tech,
                   '' if self.essais is None else self.essais, self.pin))

    def publie(self):
        t = self.texte()
        if t == self.publie_texte:
            return False
        ecrit_texte(self.chemin, t)
        self.publie_texte = t
        self.prevenir()
        return True


class CanalPin:
    """Le canal du code PIN (2026-12-13, « PIN court » de x13alx) : un tube
    nommé <run>/pin, à root, groupe de l'utilisateur de la session, 0620 :
    seuls root et la session y écrivent, personne ne le lit. Une ligne
    « pin CHIFFRES ». Le code est lu dans un bytearray, passé au modem, puis
    effacé ; jamais gardé, jamais au journal, jamais dans un fichier."""

    def __init__(self, run, gid=None, journal=journal_stdout):
        self.run, self.chemin = run, os.path.join(run, 'pin')
        self.journal = journal
        self.gid = groupe_de_la_session(journal) if gid is None else gid
        os.makedirs(run, mode=0o700, exist_ok=True)
        try:
            os.unlink(self.chemin)
        except FileNotFoundError:
            pass
        os.mkfifo(self.chemin, 0o600)
        # O_RDWR : le tube reste ouvert entre deux écrivains (pas de POLLHUP)
        self.fd = os.open(self.chemin, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
        self.groupe()

    def groupe(self):
        """Corrigé le 2026-12-13 (relevé de x13alx de 12 h 15 : <run> en 0700,
        la session ne le traversait pas ; le groupe venait de /run/user,
        donc de l'ordre des démarrages). Désormais : le groupe de
        l'utilisateur de la session, fixe (groupe_de_la_session), posé dès
        la création ; <run> root:groupe 0710 (traversable, pas lisible), le
        tube root:groupe 0620. Sans groupe sûr : 0700 et 0600, root seul, et
        le journal le dit. Ni 0777 ni écriture pour les autres."""
        try:
            if self.gid is None:
                os.chmod(self.run, 0o700)
                os.chmod(self.chemin, 0o600)
                self.journal('canal du code PIN : pas de groupe de session sur, reserve a root')
                return
            for p, m in ((self.run, 0o710), (self.chemin, 0o620)):
                os.chown(p, -1, self.gid)
                os.chmod(p, m)
        except OSError as e:
            self.journal('canal du code PIN : droits non poses (%s)' % e.strerror)

    def lit(self):
        """-> bytearray du code (à effacer par l'appelant), ou None."""
        tampon = bytearray(64)
        try:
            n = os.readv(self.fd, [tampon])
        except (BlockingIOError, InterruptedError):
            return None
        code = None
        ligne = tampon[:n].split(b'\n')[0]
        if ligne.startswith(b'pin '):
            code = bytearray(ligne[4:])
        efface(ligne, tampon)
        return code

    def ferme(self):
        try:
            os.close(self.fd)
            os.unlink(self.chemin)
        except OSError:
            pass


UTILISATEUR_SESSION = 'metro'   # l'utilisateur de la session (image, layer.sh)


def groupe_de_la_session(journal=journal_stdout, nom=UTILISATEUR_SESSION):
    """Le groupe principal de l'utilisateur de la session, s'il est à lui
    seul (aucun autre membre) ; sinon None. Ne dépend pas d'une session
    ouverte : vrai avant comme après l'ouverture, et après sa fermeture."""
    import grp
    import pwd
    try:
        u = pwd.getpwnam(nom)
        g = grp.getgrgid(u.pw_gid)
    except KeyError:
        journal('canal du code PIN : pas d utilisateur %s' % nom)
        return None
    if set(g.gr_mem) - {nom} or any(p.pw_gid == g.gr_gid and p.pw_name != nom for p in pwd.getpwall()):
        journal('canal du code PIN : le groupe %s n est pas a %s seul' % (g.gr_name, nom))
        return None
    return g.gr_gid


def efface(*tampons):
    for t in tampons:
        if isinstance(t, bytearray):
            t[:] = bytes(len(t))


def previens_ztmetro():
    """Comme zcell (tell_shell) : « modem » sur le tube de chaque session, sans attendre."""
    try:
        sessions = os.listdir('/run/user')
    except OSError:
        return
    for u in sessions:
        ctl = '/run/user/%s/ztmetro.ctl' % u
        try:
            fd = os.open(ctl, os.O_WRONLY | os.O_NONBLOCK)
        except OSError:
            continue
        try:
            os.write(fd, b'modem\n')
        except OSError:
            pass
        finally:
            os.close(fd)


class Demon:
    def __init__(self, mat, radio, etat_dir, run_dir, status, journal=journal_stdout,
                 horloge=time.monotonic, prevenir=previens_ztmetro, gid_session=None):
        self.mat, self.radio = mat, radio
        self.gid_session = gid_session    # None : groupe_de_la_session()
        self.pin = None          # CanalPin, ouvert au premier démarrage du modem
        self.etat_dir, self.run_dir = etat_dir, run_dir
        self.journal, self.horloge = journal, horloge
        self.etat = Etat(status, prevenir)
        self.mesures = Mesures(os.path.join(run_dir, 'mesures'), horloge)
        self.nv = None
        self.fd_ipc = self.fd_rfs = None
        self.rfs = None
        self.asm = ipc.AssembleurRfs()
        self.mseq = 0
        self.attente = {}        # mseq -> fonction(code) sur GEN_PHONE_RES
        self.attente_sim = {}    # mseq -> fonction(sw1, sw2, données | None)
        self.a_envoyer = []
        self.prochain_envoi = 0.0
        self.minuteries = {}     # nom -> (échéance, fonction)
        self.echecs = 0
        self.arret = False
        self.services = [Carte(self), Reseau(self), Signal(self)]
        # La VoLTE s'ajoutera ici : un service Ims (liaison « ims » en IPv6,
        # identités, AKA par 05:09, IPsec), abonné aux mêmes messages.

    # --- minuteries : le démon ne se réveille que pour elles et pour le modem
    def arme(self, nom, delai, fonction):
        self.minuteries[nom] = (self.horloge() + delai, fonction)

    def desarme(self, nom):
        self.minuteries.pop(nom, None)

    def prochaine_echeance(self):
        e = [t for t, _ in self.minuteries.values()]
        if self.a_envoyer:
            e.append(self.prochain_envoi)
        return min(e) if e else None

    # --- envoi
    def envoie(self, groupe, index, typ, donnees=b'', sur_reponse=None, sur_sim=None):
        if self.fd_ipc is None:
            return None
        if groupe == ipc.GROUPE_SMS:
            # Décision de x13alx du 2026-12-13 : aucun message du groupe SMS
            # vers le modem, surtout pas 04:06 DELIVER_REPORT, tant que les
            # SMS ne sont pas écrits (reçus ET gardés). C'est l'AP qui
            # accuse réception (samsung-ril sms.c l.301 et l.519-558) :
            # sans ce rapport, le réseau garde le SMS et le relivre.
            self.journal('envoi SMS %02x:%02x refuse : les SMS ne sont pas ecrits' % (groupe, index))
            return None
        self.mseq = (self.mseq % 255) + 1
        m = ipc.Message(groupe, index, typ, donnees, self.mseq, 0)
        try:
            os.write(self.fd_ipc, m.trame())
        except OSError as e:
            self.journal('envoi %s : %s' % (m.decrit(), errno.errorcode.get(e.errno, e.errno)))
            self.modem_perdu('ecriture refusee')
            return None
        self.mesures.compte('messages_envoyes')
        self.journal('-> %s' % m.decrit())
        if sur_reponse:
            self.attente[m.mseq] = sur_reponse
        if sur_sim:
            self.attente_sim[m.mseq] = sur_sim
        return m.mseq

    def file(self, messages):
        self.a_envoyer.extend(messages)

    def envoie_rfs(self, idx, ident, donnees):
        for t in ipc.trames_rfs(idx, ident, donnees):
            os.write(self.fd_rfs, t)

    # --- cycle de vie du modem
    def prepare_nv(self):
        with open(self.radio, 'rb') as f:
            toc = boot.lit_toc(f.read(0x1000))
        self.nv = znv.Nv(self.etat_dir, toc['NV'][2], self.journal)
        return self.nv.prepare()

    def demarre_modem(self):
        if self.pin is None:
            try:
                self.pin = CanalPin(self.run_dir, self.gid_session, self.journal)
            except OSError as e:
                self.journal('canal du code PIN impossible : %s' % e.strerror)
        self.etat.raz()
        self.etat.modem = 'demarrage'
        self.etat.publie()
        self.mesures.compte('demarrages_modem')
        try:
            nv = self.prepare_nv()
            boot.demarre(self.mat, self.radio, nv, self.journal)
            t0 = self.horloge()
            st = self.mat.statut()
            while st != boot.EN_LIGNE and self.horloge() - t0 < Reglages.attente_en_ligne:
                time.sleep(Reglages.pas_en_ligne)
                st = self.mat.statut()
            if st != boot.EN_LIGNE:
                raise boot.ErreurDemarrage('modem pas en ligne (%s)' % boot.ETAT_NOM.get(st, st))
            self.fd_ipc, self.fd_rfs = self.mat.ouvre_canaux()
        except (OSError, boot.ErreurDemarrage) as e:
            self.mesures.compte('echecs_demarrage')
            self.journal('demarrage en echec : %s' % e)
            self.ferme_canaux()
            return self.planifie_reprise()
        self.journal('modem en ligne')
        self.echecs = 0
        self.etat.modem = 'en ligne'
        self.etat.publie()
        self.rfs = znv.Rfs(self.etat_dir, self.nv, self.envoie_rfs, self.journal)
        self.asm = ipc.AssembleurRfs()
        self.file(list(ipc.OUVERTURE))
        self.prochain_envoi = self.horloge() + Reglages.espacement_ouverture
        for s in self.services:
            s.en_ligne()
        return True

    def planifie_reprise(self):
        if self.echecs >= Reglages.reprises_max:
            self.etat.modem = 'panne'
            self.etat.publie()
            self.journal('modem en panne : %d echecs de suite, plus de reprise' % self.echecs)
            return False
        d = Reglages.reprise[min(self.echecs, len(Reglages.reprise) - 1)]
        self.echecs += 1
        self.etat.modem = 'redemarrage'
        self.etat.publie()
        self.journal('nouveau demarrage du modem dans %g s' % d)
        self.arme('reprise', d, self.demarre_modem)
        return False

    def ferme_canaux(self):
        if self.rfs:
            self.rfs.ferme_tout()
        for fd in (self.fd_ipc, self.fd_rfs):
            if fd is not None:
                try:
                    os.close(fd)
                except OSError:
                    pass
        self.fd_ipc = self.fd_rfs = None
        self.attente.clear()
        self.attente_sim.clear()
        self.a_envoyer = []
        for nom in list(self.minuteries):
            if nom != 'reprise':
                self.desarme(nom)

    def modem_perdu(self, pourquoi):
        if self.fd_ipc is None:
            return
        self.journal('modem perdu : %s' % pourquoi)
        self.ferme_canaux()
        self.etat.raz()
        self.planifie_reprise()

    # --- réception
    def recoit_ipc(self):
        try:
            b = os.read(self.fd_ipc, 65536)
        except BlockingIOError:
            return
        except OSError as e:
            return self.modem_perdu('lecture : %s' % errno.errorcode.get(e.errno, e.errno))
        if not b:
            return self.modem_perdu('canal ferme')
        try:
            m = ipc.lit_fmt(b)
        except ValueError as e:
            self.journal('<- trame ecartee (%s)' % e)
            return
        self.mesures.compte('messages_recus')
        self.journal('<- %s' % m.decrit(recu=True))
        if m.commande == ipc.GEN_PHONE_RES:
            r = ipc.lit_reponse_generale(m.donnees)
            if r:
                f = self.attente.pop(m.aseq, None)
                if f:
                    f(r[1])
                if r[1] != ipc.GEN_OK:
                    # lecture de la carte refusée : la suite est prévenue,
                    # sans données (cpd.py l.446-450)
                    g = self.attente_sim.pop(m.aseq, None)
                    if g:
                        g(None)
            return
        if m.commande == ipc.SEC_RSIM_ACCESS and m.aseq in self.attente_sim:
            self.attente.pop(m.aseq, None)
            self.attente_sim.pop(m.aseq)(ipc.lit_lecture_sim(m.donnees))
            return
        for s in self.services:
            s.message(m)
        self.etat.publie()

    def recoit_rfs(self):
        try:
            b = os.read(self.fd_rfs, 65536)
        except BlockingIOError:
            return
        except OSError as e:
            return self.modem_perdu('fichiers : %s' % errno.errorcode.get(e.errno, e.errno))
        if not b:
            return self.modem_perdu('canal des fichiers ferme')
        try:
            demandes = self.asm.ajoute(b)
        except ValueError as e:
            self.journal(str(e))
            return
        n0 = self.nv.ecritures
        for idx, ident, d in demandes:
            self.mesures.compte('demandes_fichiers')
            self.rfs.traite(idx, ident, d, self.horloge())
        self.mesures.compte('ecritures_nv', self.nv.ecritures - n0)
        if self.rfs.evenement_carte:
            # 2026-12-13 : le modem ouvre ce fichier aussi pendant
            # l'initialisation de la carte (relevé de 13 h 10, 4 s après le
            # code PIN) : ce n'est jamais, seul, un mouvement du tiroir
            self.journal('fichier de detection de la carte ouvert par le modem : rien fait')
            self.rfs.evenement_carte = 0.0

    def recoit_pin(self):
        """Un code PIN de la session : envoyé au modem seulement si la carte
        le demande et qu'aucun n'est en cours ; puis effacé."""
        code = self.pin.lit()
        if code is None:
            return
        tr = None
        try:
            if self.fd_ipc is None or self.etat.sim != 'pin':
                self.journal('code PIN recu hors demande de la carte : ignore')
            elif self.etat.pin == 'envoye':
                self.journal('code PIN recu pendant la verification du precedent : ignore')
            elif not ipc.code_pin_valide(code):
                self.journal('code PIN recu : pas 4 a 8 chiffres, ignore')
            else:
                tr = ipc.demande_pin(code)
                self.etat.pin = 'envoye'
                self.journal('code PIN recu : envoye au modem')
                self.envoie(*tr, sur_reponse=self._reponse_pin)
        finally:
            efface(code, tr[3] if tr else None)
        self.etat.publie()

    def _reponse_pin(self, code):
        if code == ipc.GEN_OK:
            self.journal('code PIN accepte par le modem')
            self.etat.essais = None
        elif code & 0xff in (ipc.PIN_FAUX, ipc.PIN_PLUS_D_ESSAI):
            self.etat.pin = 'faux'
            self.journal('code PIN faux%s' % (' : plus d essai (PUK)' if code & 0xff == ipc.PIN_PLUS_D_ESSAI else ''))
            self.envoie(*ipc.demande_essais())
        else:
            self.etat.pin = 'refuse'
            self.journal('code PIN refuse par le modem : 0x%04x' % code)
        # l'état de la carte, de nouveau (le modem l'envoie aussi de lui-même)
        self.envoie(*ipc.etat_pin())

    def carte_changee(self):
        """Un modem en marche ne relit jamais une nouvelle carte (cpd.py
        l.1104-1109) : on le redémarre, mais seulement si la carte est
        toujours absente (0x80) au bout de Reglages.attente_carte. Jamais
        pendant que la carte s'initialise, qu'un code PIN attend sa réponse
        ou qu'une inscription est en cours (2026-12-13)."""
        if self.etat.sim != 'absent':
            self.journal('carte de nouveau presente (%s) : pas de redemarrage' % self.etat.sim)
            return
        if self.etat.pin == 'envoye' or self.etat.inscription() == 'searching':
            # reporté, pas annulé : la carte est toujours absente
            self.journal('carte absente, mais inscription ou code en cours : redemarrage reporte')
            self.arme('carte-changee', Reglages.attente_carte, self.carte_changee)
            return
        self.journal('tiroir de la carte : absente depuis %d s apres avoir ete prete, '
                     'nouveau demarrage du modem' % Reglages.attente_carte)
        self.ferme_canaux()
        self.echecs = 0
        self.demarre_modem()

    # --- boucle
    def tour(self, attente_max=None):
        """Un tour : attend le modem ou la prochaine échéance, sans réveil
        périodique. Rend False quand il n'y a plus rien à attendre."""
        now = self.horloge()
        e = self.prochaine_echeance()
        delai = None if e is None else max(0.0, e - now)
        if attente_max is not None:
            delai = attente_max if delai is None else min(delai, attente_max)
        p = select.poll()
        fds = {}
        for fd, nom in ((self.fd_ipc, 'ipc'), (self.fd_rfs, 'rfs')):
            if fd is not None:
                p.register(fd, select.POLLIN)
                fds[fd] = nom
        if not fds and delai is None:
            return False      # ni modem ni échéance : le canal du code PIN seul ne retient pas
        if self.pin is not None:
            p.register(self.pin.fd, select.POLLIN)
            fds[self.pin.fd] = 'pin'
        try:
            evs = p.poll(None if delai is None else int(delai * 1000) + 1)
        except InterruptedError:
            evs = []
        self.mesures.compte('reveils')
        if not evs:
            self.mesures.compte('reveils_minuterie')
        for fd, ev in evs:
            if fd not in fds:
                continue
            if fds[fd] == 'pin':
                self.mesures.compte('reveils_pin')
                self.recoit_pin()
                continue
            self.mesures.compte('reveils_modem' if fds[fd] == 'ipc' else 'reveils_fichiers')
            if ev & (select.POLLHUP | select.POLLERR | select.POLLNVAL):
                self.modem_perdu('canal %s rompu' % fds[fd])
                break
            if fds[fd] == 'ipc':
                self.recoit_ipc()
            elif self.fd_rfs is not None:
                self.recoit_rfs()
        now = self.horloge()
        if self.a_envoyer and now >= self.prochain_envoi and self.fd_ipc is not None:
            self.envoie(*self.a_envoyer.pop(0))
            self.prochain_envoi = now + Reglages.espacement_ouverture
        for nom, (t, f) in list(self.minuteries.items()):
            if now >= t and self.minuteries.get(nom, (None,))[0] == t:
                del self.minuteries[nom]
                f()
        self.etat.publie()
        self.mesures.ecrit()
        return True

    def tourne(self, duree=None):
        fin = None if duree is None else self.horloge() + duree
        if not self.demarre_modem() and 'reprise' not in self.minuteries:
            return 1
        while not self.arret:
            reste = None if fin is None else fin - self.horloge()
            if reste is not None and reste <= 0:
                break
            if not self.tour(reste):
                break
        self.mesures.ecrit(force=True)
        return 0 if self.etat.modem != 'panne' else 1

    def arrete(self):
        self.ferme_canaux()
        if self.pin is not None:
            self.pin.ferme()
            self.pin = None
        self.etat.modem = 'arrete'
        self.etat.publie()
        self.mesures.ecrit(force=True)


# --- services (au-dessus de la couche du modem) --------------------------------

class Service:
    def __init__(self, d):
        self.d = d

    def en_ligne(self):
        pass

    def message(self, m):
        pass


class Carte(Service):
    """État de la carte (05:01, en réponse ou en notification) ; MCC et MNC
    lus dans la carte (6fad, 6f07) pour l'APN d'attache. Le code PIN vient
    seulement de la session, par le canal (CanalPin, Demon.recoit_pin) ;
    zmodemd n'en garde aucun et n'en envoie jamais de lui-même."""

    def en_ligne(self):
        self.aid = None
        self.mnc = None
        self.lecture = False
        self.etait_prete = False

    def message(self, m):
        d = self.d
        if m.commande == ipc.SEC_PIN_STATUS:
            r = ipc.lit_etat_pin(m.donnees)
            if not r:
                return
            avant = d.etat.sim
            d.etat.sim = r[0]
            if r[0] != avant:
                d.journal('carte : %s' % r[1])
            if r[0] in ('pin', 'puk'):
                # 2026-12-13 : le code se saisit dans les Paramètres ; les
                # essais restants (05:08) à chaque nouvelle demande
                if r[0] != avant:
                    if d.pin is not None:
                        d.pin.groupe()      # la session a pu s'ouvrir depuis
                    d.envoie(*ipc.demande_essais())
                if d.etat.pin == 'envoye' and r[0] == 'puk':
                    d.etat.pin = 'faux'
            elif d.etat.pin:
                if r[0] == 'ready':
                    # puis suivre l'inscription : redemandée, en plus des
                    # notifications que le modem envoie de lui-même
                    d.journal('carte deverrouillee')
                    d.file([ipc.inscription(3), ipc.inscription(2)])
                d.etat.pin = ''
                d.etat.essais = None
            if r[0] == 'ready':
                self.etait_prete = True
                if not d.etat.plmn_carte and not self.lecture:
                    self.lecture = True
                    d.envoie(*ipc.applications_sim(), sur_reponse=self._apps_refusees)
            if r[0] == 'absent' and self.etait_prete:
                # 0x80 seul ; 0x82 (fin d'initialisation) et 0x83 (carnet
                # prêt) sont « prête » (sec.h l.55-56, samsung-ril sim.c
                # l.105-108) et ne passent jamais ici
                if 'carte-changee' not in d.minuteries:
                    d.journal('carte absente apres avoir ete prete : attente de %d s'
                              % Reglages.attente_carte)
                    d.arme('carte-changee', Reglages.attente_carte, d.carte_changee)
            elif 'carte-changee' in d.minuteries:
                d.desarme('carte-changee')
                d.journal('carte de nouveau la (%s) : pas de redemarrage' % r[1])
        elif m.commande == ipc.SEC_LOCK_INFORMATION:
            n = ipc.lit_essais(m.donnees)
            if n is not None and n != d.etat.essais:
                d.etat.essais = n
                d.journal('carte : %d essai(s) restant(s)' % n)
        elif m.commande == ipc.SEC_SIM_APPS_INFO and self.lecture:
            for typ, aid in ipc.lit_applications(m.donnees):
                if aid.startswith(ipc.AID_USIM):
                    self.aid = aid
                    break
            self._lit(0x6fad, 4, self._ad)

    def _apps_refusees(self, code):
        if code != ipc.GEN_OK and self.lecture:
            self._lit(0x6fad, 4, self._ad)

    def _lit(self, fichier, n, suite):
        aid = self.aid or ipc.AID_USIM
        self.d.envoie(*ipc.lecture_sim(0xb0, fichier, 0, 0, n, aid), sur_sim=suite)

    def _ad(self, r):
        self.mnc = ipc.longueur_mnc(r[2]) if r and r[0] == 0x90 else 2
        self._lit(0x6f07, 9, self._imsi)

    def _imsi(self, r):
        self.lecture = False
        p = ipc.plmn_de_l_imsi(r[2], self.mnc) if r and r[0] == 0x90 else None
        if p:
            self.d.etat.plmn_carte = p
            self.d.journal('carte : reseau %s' % p)
            for s in self.d.services:
                if isinstance(s, Reseau):
                    s.carte_connue()
        else:
            self.d.journal('carte : reseau de la carte pas lu')


class Reseau(Service):
    """Inscription (08:05), réseau servant (08:03, 08:0c), APN d'attache
    (0d:14) seulement tant qu'on n'est pas inscrit (cpd.py apn_tick)."""

    def en_ligne(self):
        self.candidats = None
        self.essai_apn = None

    def carte_connue(self):
        if self.candidats is None:
            self.candidats = candidats_apn(self.d.etat_dir, self.d.etat.plmn_carte)
            self.d.journal('apn d attache : candidats %s' % ', '.join(self.candidats))
            self.d.arme('apn', Reglages.attente_apn, self.apn)

    def apn(self):
        d = self.d
        if d.etat.inscrit() or d.etat.sim != 'ready':
            d.arme('apn', Reglages.attente_apn, self.apn)
            return
        if not self.candidats:
            d.journal('apn d attache : plus de candidat, toujours pas inscrit')
            return
        a = self.candidats.pop(0)
        self.essai_apn = a
        d.journal('pas inscrit apres %g s : apn d attache %s' % (Reglages.attente_apn, a))
        d.envoie(*ipc.apn_d_attache(a), sur_reponse=self._reponse_apn)
        d.arme('apn', Reglages.attente_apn, self.apn)

    def _reponse_apn(self, code):
        self.d.journal('apn d attache %s : %s' % (self.essai_apn,
                       'accepte par le modem' if code == ipc.GEN_OK else 'refuse 0x%04x' % code))

    def message(self, m):
        d = self.d
        if m.commande == ipc.NET_REGIST:
            r = ipc.lit_inscription(m.donnees)
            if not r:
                return
            dom = r['domaine']
            cles = ('voix', 'donnees') if dom == 1 else ('donnees',) if dom == 3 else ('voix',)
            change = False
            for c in cles:
                avant = getattr(d.etat, c)
                setattr(d.etat, c, r)
                if not avant or avant['etat'] != r['etat'] or avant['act'] != r['act']:
                    change = True
                    cause = '' if r['cause'] in (None, 0) else ', cause %d' % r['cause']
                    # le code d'accès radio toujours au journal (décision de
                    # x13alx du 2026-12-12 : confirmer la table de technologie en
                    # séance, essai T6 ; ce n'est pas une identité)
                    t = ipc.technologie(r['act'])
                    d.journal('inscription %s : %s %sact 0x%02x%s' % (c, r['etat'],
                              t + ' ' if t else '', r['act'], cause))
            if r['volte'] is not None:
                d.etat.volte = r['volte']
            if change and r['etat'] in ('home', 'roaming'):
                d.envoie(0x08, 0x03, ipc.GET)     # quel réseau, seulement quand ça change
        elif m.commande == ipc.NET_SERVING_NETWORK:
            p = ipc.lit_reseau_servant(m.donnees)
            if p and p != d.etat.operateur_code:
                d.etat.operateur_code, d.etat.operateur_nom = p, None
                d.journal('reseau servant : %s' % p)
        elif m.commande == ipc.NET_IDENTITY:
            n = ipc.lit_nom_reseau(m.donnees)
            if n:
                d.etat.operateur_nom = n
        elif m.commande == ipc.MISC_ME_VERSION:
            v = ipc.lit_version(m.donnees)
            if v and v != d.etat.version:
                d.etat.version = v
                d.journal('version du modem : %s' % v)


class Signal(Service):
    def message(self, m):
        if m.commande == ipc.DISP_RSSI_INFO:
            r = ipc.lit_signal(m.donnees)
            if r:
                self.d.etat.barres = r[0]


def candidats_apn(etat_dir, plmn):
    """Ordre : <etat>/apn (choix gardé, une ligne), la table, « internet »."""
    out = []
    try:
        with open(os.path.join(etat_dir, 'apn')) as f:
            a = f.read().strip()
        ipc.apn_d_attache(a)
        out.append(a)
    except (OSError, ValueError):
        pass
    if plmn in APN_D_ATTACHE:
        out.append(APN_D_ATTACHE[plmn])
    out.append('internet')
    return [x for k, x in enumerate(out) if x not in out[:k]]


# --- commandes ---------------------------------------------------------------

def main(argv=None):
    ap = argparse.ArgumentParser(prog='zmodemd')
    ap.add_argument('commande', choices=('demon', 'verifie', 'copie-nv', 'mesures'))
    ap.add_argument('--etat', default=ETAT)
    ap.add_argument('--run', default=RUN)
    ap.add_argument('--status', default=STATUS)
    a = ap.parse_args(argv)
    os.umask(0o077)
    if a.commande == 'mesures':
        try:
            with open(os.path.join(a.run, 'mesures')) as f:
                sys.stdout.write(f.read())
            return 0
        except OSError:
            print('zmodemd: pas de mesures (demon jamais lance ?)')
            return 1
    try:
        radio = znv.cherche_partition('radio', boot.TAILLE_RADIO)
        with open(radio, 'rb') as f:
            toc = boot.lit_toc(f.read(0x1000))
    except (OSError, boot.ErreurDemarrage) as e:
        journal_stdout('radio : %s' % e)
        return 1
    if a.commande == 'copie-nv':
        try:
            znv.copie_nv(a.etat, toc['NV'][2], journal_stdout)
            return 0
        except (OSError, Exception) as e:
            journal_stdout('copie-nv : %s' % e)
            return 1
    if a.commande == 'verifie':
        journal_stdout('radio : TOC lue, NV de %d octets' % toc['NV'][2])
        try:
            znv.Nv(a.etat, toc['NV'][2], journal_stdout).prepare()
        except OSError as e:
            journal_stdout('nv : %s' % e)
            return 1
        return 0
    prop = Proprietaire(a.run)
    try:
        prop.prend()
    except OSError as e:
        journal_stdout(str(e))
        return 1
    d = Demon(boot.Materiel(), radio, a.etat, a.run, a.status)
    signal.signal(signal.SIGTERM, lambda *x: setattr(d, 'arret', True))
    signal.signal(signal.SIGUSR1, lambda *x: d.mesures.ecrit(force=True))
    try:
        return d.tourne()
    finally:
        d.arrete()


if __name__ == '__main__':
    sys.exit(main())
