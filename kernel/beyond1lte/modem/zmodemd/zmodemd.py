#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# zmodemd : notre démon du modem, première version (0.5.2, ligne 5 du plan
# du 2026-12-11). ztOS beyond1lte, 2026-12-12.
#
# Seul propriétaire du modem : il le démarre (à la place de cbd), sert ses
# fichiers (à la place de la RIL), allume la radio, lit l'état de la carte,
# donne l'APN d'attache, suit l'inscription et le signal, et publie l'état
# que ztMETRO lit déjà (/run/ztoscorenetworking/status). 0.5.3 (2026-12-13) :
# tube de commande de la session (/run/ztoscorenetworking.ctl) et données
# mobiles (service Donnees : contexte cid 1, rmnet0, route, DNS). Pas de
# SMS ; la VoLTE viendra au-dessus (section « services »).
# 2026-12-13 (053-appel, A2) : l'état porte l'appel, et l'écran d'appel de
# ztMETRO s'ouvre à l'appel entrant (Etat.ecran_d_appel).
# 2026-12-13 (053-appel, A1, A3) : appels entrants par l'IPC (Appels :
# 02:02, 02:05, 02:06 ; « answer » 02:04, « hangup » 02:03), son de l'appel
# EN SIMULATION seulement (SonDAppel : rien envoyé au modem ni écrit au son).
# 2026-12-13 (053-appel-sortant) : appel sortant (« call », 02:01) et touches
# pendant l'appel (« dtmf », 02:07), service Appels ; ni numéro ni touche
# au journal.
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
import hashlib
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
import zmodem_sms as sms        # noqa: E402

ETAT = '/var/lib/zmodem'
RUN = '/run/zmodemd'
STATUS = '/run/ztoscorenetworking/status'
# les paramètres du pilote du son (snd-zrn-abox-b1lte, 06-son) : son de l'appel, A3
PARAMETRES_ABOX = '/sys/module/snd_zrn_abox_b1lte/parameters'
# Le journal des SMS que Messages lit (comm/comm.h l.26, SMS_LOG ;
# ztmessages.c l.246-274) : ce que devient chaque envoi
JOURNAL_SMS = '/var/lib/ztoscorenetworking/sms/log'
# l'historique des appels que Téléphone lit (comm/comm.h CALL_LOG, calls_load)
JOURNAL_APPELS = '/var/lib/ztoscorenetworking/calls'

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
    # données mobiles (2026-12-13) : attente des réponses de l'activation
    # (cpd.py act_wait : 30 s), de l'arrêt, reprises espacées (zcell.py
    # DATA_BACKOFF), relecture des routes et de donnees.off, quand on est
    # réveillé de toute façon, au plus toutes les 5 s
    attente_donnees = 30.0
    attente_arret_donnees = 10.0
    reprise_donnees = (5.0, 10.0, 20.0, 40.0, 80.0, 160.0, 300.0)
    relecture_donnees = 5.0
    # appels (2026-12-13, A1) : la liste du modem relue toutes les 2 s
    # pendant un appel ; raccroché ici, l'appel revient à l'écran si le
    # modem le garde 10 s ; une sonnerie 4 s après est celle de l'appel
    # libéré (ztoscorenetworkingd.c de beyondx l.683, l.707, l.713)
    releve_appel = 2.0
    abandon_liberation = 10.0
    sonnerie_apres_liberation = 4.0
    # appel sortant (053-appel-sortant) : sans réponse du modem à 02:01
    # dans ce délai, l'appel est abandonné (02:03) ; une touche sans
    # réponse à 02:07 n'arrête pas les suivantes au-delà de ce délai
    attente_appel_sortant = 10.0
    attente_touche = 2.0
    touches_max = 64               # touches en attente, au plus
    # son de l'appel (A3) : « simulation » seulement ; « reel » est refusé
    # tant que x13alx n'a pas donné son accord (règle 11, séance de la 0.6)
    son_d_appel = 'simulation'
    volume_appel = 4               # niveau de 09:01 (beyondx l.740)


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
                      reveils_commandes=0, commandes=0,
                      donnees_montees=0, donnees_echecs=0,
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


def ecrit_texte(chemin, texte, mode=0o644, gid=None):
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    tmp = chemin + '.neuf'
    try:
        os.unlink(tmp)
    except FileNotFoundError:
        pass
    # créé fermé (0600), groupe et droits posés avant d'écrire : jamais
    # lisible par d'autres, même un instant
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o600)
    with os.fdopen(fd, 'w') as f:
        if gid is not None:
            os.fchown(f.fileno(), -1, gid)
        os.fchmod(f.fileno(), mode)
        f.write(texte)
    os.rename(tmp, chemin)


APPELS = ('idle', 'dialing', 'ringing', 'incoming', 'active')
CHIFFRES_DU_NUMERO = frozenset('0123456789+*#')


def numero_publiable(n):
    """Ce que l'état peut porter d'un numéro : les caractères composables
    seulement, 31 au plus (ztoscorenetworkingd call_number[32], ztphone
    number[40]) ; jamais une fin de ligne ni un « = »."""
    return ''.join(c for c in (n or '') if c in CHIFFRES_DU_NUMERO)[:31]


class Etat:
    """L'état du modem tel que ztMETRO le lit (zcell.py publish, BX l.1069 ;
    correctifs du modem 0009 et 0010 ; contrat-reseau.md). Clés gardées ;
    « modem= » en plus (démarrage, en ligne, redémarrage, panne). Noms et
    valeurs de toutes les clés : docs/materiel/contrat-reseau.md, « État
    publié ».

    IMEI (2026-12-13, accord de x13alx) : publié seulement si le groupe de la
    session est sûr ; le fichier est alors root:groupe 0640 (root et la
    session le lisent, personne d'autre). Sinon : 0644, sans IMEI. Jamais au
    journal ; gardé en mémoire seulement, d'un redémarrage du modem à
    l'autre (c'est l'appareil, pas la carte).

    2026-12-13 (lot « appel entrant », A2) : l'appel (call, call_number,
    call_result) et l'écran d'appel. Quand l'état publié passe à
    « incoming », le shell reçoit « screen on » puis « call_screen » :
    l'écran s'allume et ztMETRO ouvre « ztphone --call-screen », qui sonne
    et vibre (ztoscorenetworkingd.c de BX l.956-961 ; ztmetro.c, ligne
    « call_screen »). L'état est écrit AVANT : ztphone --call-screen le lit
    à son lancement et s'arrête aussitôt s'il n'y voit pas d'appel. Quand il
    repasse à « idle » : « call_screen end » (l.783). Le numéro n'est que
    dans le fichier d'état, jamais au journal ni au shell."""

    def __init__(self, chemin, prevenir, gid=None, dire=None):
        self.chemin, self.prevenir, self.gid = chemin, prevenir, gid
        self.dire = dis_a_ztmetro if dire is None else dire
        self.appel_dit = 'idle'      # ce que le shell sait de l'appel (écran ouvert ou non)
        self.imei = self.imei_sv = None
        self.data_on = False   # le choix de la session (data on|off) ; gardé par Donnees (0.5.3.1)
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
        self.data = False      # rmnet0 en service
        # un modem perdu ou redémarré n'a plus d'appel : l'écran se referme
        self.appel = 'idle'    # APPELS
        self.numero = ''       # numero_publiable ; seulement dans le fichier d'état
        self.resultat = ''     # '', ended, busy, drop : comment le dernier appel a fini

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
        if reg not in ('home', 'roaming') and self.plmn_carte:
            # pas inscrit : l'opérateur de la carte, jamais le réseau servant
            # (essai de x13alx : « Orange », le réseau où le modem se posait)
            op = OPERATEURS.get(self.plmn_carte, self.plmn_carte)
        elif self.operateur_code:
            op = self.operateur_nom or OPERATEURS.get(self.operateur_code, self.operateur_code)
        ps = self.donnees and self.donnees['etat'] in ('home', 'roaming')
        tech = ipc.technologie(self.donnees['act']) if ps else ''
        # ztMETRO n'affiche la carte que pour « ready » ; tout le reste
        # (inconnu tant que le modem n'a pas répondu) se lit « No SIM ».
        sim = self.sim
        barres = self.barres if reg in ('home', 'roaming') else 0
        appel = self.appel if self.appel in APPELS else 'idle'
        numero = numero_publiable(self.numero) if appel != 'idle' else ''
        return ('modem=%s\nsim=%s\noperator=%s\nbars=%d\nregistered=%s\ntech=%s\nairplane=0\n'
                'data=%d\ndata_on=%d\ncall=%s\ncall_number=%s\ncall_result=%s\nnet_mode=lte\n'
                'sim_retries=%s\nsim_pin=%s\n%s'
                % (self.modem, sim, op, barres, reg, tech,
                   self.data, self.data_on, appel, numero, self.resultat,
                   '' if self.essais is None else self.essais, self.pin,
                   'imei=%s\nimei_sv=%s\n' % (self.imei or '', self.imei_sv or '')
                   if self.gid is not None else ''))

    def publie(self):
        t = self.texte()
        if t == self.publie_texte:
            return False
        if self.gid is None:
            ecrit_texte(self.chemin, t)
        else:
            ecrit_texte(self.chemin, t, 0o640, self.gid)
        self.publie_texte = t
        self.prevenir()
        self.ecran_d_appel()
        return True

    def ecran_d_appel(self):
        """Après l'écriture de l'état : l'écran d'appel ouvert à l'appel
        entrant, refermé à la fin de l'appel ; une fois par changement."""
        appel = self.appel if self.appel in APPELS else 'idle'
        if appel == 'incoming' and self.appel_dit != 'incoming':
            self.dire(b'screen on\n', b'call_screen\n')
        elif appel == 'idle' and self.appel_dit != 'idle':
            self.dire(b'call_screen end\n')
        self.appel_dit = appel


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


class CanalCommandes:
    """Le tube de commande de la session (2026-12-13, lot des données
    mobiles) : /run/ztoscorenetworking.ctl, que Paramètres écrit déjà
    (correctifs ztMETRO 0068 et 0069, pipe_tell, sans attendre). Créé et lu
    par zmodemd seul ; root:groupe de la session, 0620, comme <run>/pin :
    seuls root et la session y écrivent, personne d'autre ne le lit.

    Format, générique (servira aussi aux appels, shell 4) :
      - une commande par ligne, terminée par « \\n » ;
      - « MOT ARGUMENTS » : un mot de 1 à 16 caractères [a-z0-9-], puis des
        arguments séparés par des espaces, en UTF-8, sans caractère de
        contrôle (Messages échappe \\n, \\t et \\\\ : « smse ») ;
      - 4096 octets au plus par ligne (Messages : 1800 octets de texte, 3664
        échappés au plus, ztmessages.c l.45 et l.851) : une ligne plus longue
        est écartée entière, rien de ce qu'elle porte n'est exécuté ;
      - une ligne écartée dont le mot est lisible est rendue au service
        abonné à ce mot (Demon.ecartees), avec son premier argument s'il
        est lisible : il peut répondre un refus (SMS), jamais l'exécuter ;
      - un mot sans service abonné : « commande inconnue » au journal, rien
        d'autre ;
      - au journal, jamais les arguments (un appel porte un numéro, un SMS
        son texte) : le mot seul.
    Chaque service s'abonne à ses mots (Demon.commandes). Le code PIN n'y
    passe jamais : il a son propre canal (CanalPin)."""

    LIGNE_MAX = 4096
    TETE = 64       # d'une ligne trop longue, on garde le début : mot et premier argument

    def __init__(self, chemin, gid=None, journal=journal_stdout):
        self.chemin, self.journal = chemin, journal
        self.gid = groupe_de_la_session(journal) if gid is None else gid
        self.reste = bytearray()
        self.trop_long = None   # tête de la ligne trop longue en cours, ou None
        os.makedirs(os.path.dirname(chemin), exist_ok=True)
        try:
            os.unlink(chemin)
        except FileNotFoundError:
            pass
        os.mkfifo(chemin, 0o600)
        # O_RDWR : le tube reste ouvert entre deux écrivains (pas de POLLHUP)
        self.fd = os.open(chemin, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
        self.droits()

    def droits(self):
        try:
            if self.gid is None:
                os.chmod(self.chemin, 0o600)
                self.journal('tube de commande : pas de groupe de session sur, reserve a root')
                return
            os.chown(self.chemin, -1, self.gid)
            os.chmod(self.chemin, 0o620)
        except OSError as e:
            self.journal('tube de commande : droits non poses (%s)' % e.strerror)

    def lit(self):
        """-> liste de (mot, [arguments], bonne) : bonne False pour une
        ligne écartée dont le mot est lisible (arguments : le premier
        seulement, s'il est lisible). Lignes complètes seulement."""
        try:
            b = os.read(self.fd, 8192)
        except (BlockingIOError, InterruptedError):
            return []
        sortie = []
        self.reste += b
        while True:
            k = self.reste.find(b'\n')
            if k < 0:
                if len(self.reste) > self.LIGNE_MAX:
                    if self.trop_long is None:
                        self.trop_long = bytes(self.reste[:self.TETE])
                    self.reste[:] = b''       # la suite, jusqu'au « \n », est écartée
                break
            ligne = bytes(self.reste[:k])
            del self.reste[:k + 1]
            if self.trop_long is not None or len(ligne) > self.LIGNE_MAX:
                tete = self.trop_long if self.trop_long is not None else ligne[:self.TETE]
                self.trop_long = None
                self.journal('tube de commande : ligne trop longue, ecartee')
                e = tete_ecartee(tete)
                if e:
                    sortie.append(e)
                continue
            c = analyse_commande(ligne)
            if c is None:
                if ligne.strip():
                    self.journal('tube de commande : ligne mal formee, ecartee')
                    e = tete_ecartee(ligne[:self.TETE])
                    if e:
                        sortie.append(e)
                continue
            sortie.append(c + (True,))
        return sortie

    def ferme(self):
        try:
            os.close(self.fd)
            os.unlink(self.chemin)
        except OSError:
            pass


LETTRES_MOT = 'abcdefghijklmnopqrstuvwxyz0123456789-'


def mot_valide(m):
    return 1 <= len(m) <= 16 and all(c in LETTRES_MOT for c in m)


def analyse_commande(ligne):
    """b'MOT ARG...' -> (mot, [args]) ou None. Arguments en UTF-8, sans
    caractère de contrôle (C0, DEL, C1)."""
    try:
        t = ligne.decode('utf-8')
    except UnicodeDecodeError:
        return None
    if any(c < ' ' or '\x7f' <= c <= '\x9f' for c in t):
        return None
    mots = t.split(' ')
    m = mots[0]
    if not mot_valide(m):
        return None
    return m, [a for a in mots[1:] if a]


def tete_ecartee(tete):
    """Le mot et le premier argument d'une ligne écartée, s'ils sont lisibles
    (ASCII imprimable) : (mot, [premier] ou [], False), sinon None."""
    morceaux = tete.split(b' ', 2)
    try:
        m = morceaux[0].decode('ascii')
    except UnicodeDecodeError:
        return None
    if not mot_valide(m):
        return None
    args = []
    if len(morceaux) > 1:
        try:
            a = morceaux[1].decode('ascii')
            if a and all(' ' < c < '\x7f' for c in a):
                args = [a]
        except UnicodeDecodeError:
            pass
    return m, args, False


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


def dis_a_ztmetro(*lignes, racine='/run/user'):
    """Comme zcell (tell_shell) : des lignes sur le tube de chaque session,
    sans attendre (O_NONBLOCK : un shell absent ou plein ne retient jamais
    le démon). Toutes en une écriture, dans l'ordre, pour qu'aucune autre
    ligne ne s'intercale (« screen on » avant « call_screen »)."""
    try:
        sessions = os.listdir(racine)
    except OSError:
        return
    texte = b''.join(lignes)
    for u in sessions:
        ctl = os.path.join(racine, u, 'ztmetro.ctl')
        try:
            fd = os.open(ctl, os.O_WRONLY | os.O_NONBLOCK)
        except OSError:
            continue
        try:
            os.write(fd, texte)
        except OSError:
            pass
        finally:
            os.close(fd)


def previens_ztmetro():
    """« modem » : l'état a changé, ztMETRO le relit."""
    dis_a_ztmetro(b'modem\n')


class Demon:
    def __init__(self, mat, radio, etat_dir, run_dir, status, journal=journal_stdout,
                 horloge=time.monotonic, prevenir=previens_ztmetro, gid_session=None,
                 ctl=None, coupures=('/var/lib/ztos', '/etc/ztos'), liaison=None,
                 dire=None, abox=PARAMETRES_ABOX,
                 journal_sms=None, journal_appels=None):
        self.mat, self.radio = mat, radio
        self.journal_appels = journal_appels or JOURNAL_APPELS
        self.coupures = coupures   # dossiers où donnees.off coupe les données
        # /run/ztoscorenetworking.ctl : à côté du dossier du fichier d'état
        self.chemin_ctl = ctl or os.path.dirname(status) + '.ctl'
        self.ctl = None          # CanalCommandes, ouvert au premier démarrage du modem
        self.commandes = {}      # mot -> fonction(arguments), posé par les services
        self.ecartees = {}       # mot -> fonction([premier argument]) : ligne écartée, refus à rendre
        self.journal_sms = journal_sms or JOURNAL_SMS
        self.gid_session = gid_session    # None : groupe_de_la_session()
        self.pin = None          # CanalPin, ouvert au premier démarrage du modem
        self.etat_dir, self.run_dir = etat_dir, run_dir
        self.journal, self.horloge = journal, horloge
        # le groupe de la session, une fois : droits de l'état (IMEI)
        g = gid_session if gid_session is not None else groupe_de_la_session(journal)
        self.etat = Etat(status, prevenir, g, dire)     # dire : dis_a_ztmetro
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
        # Donnees après Reseau : il lit l'inscription que Reseau vient de poser
        self.son = SonDAppel(self, abox)
        self.services = [Carte(self), Reseau(self), Signal(self), Identite(self), Sms(self),
                         Donnees(self, liaison or LiaisonIP(journal)), Appels(self), self.son]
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
    def envoie(self, groupe, index, typ, donnees=b'', sur_reponse=None, sur_sim=None, sms=False):
        if self.fd_ipc is None:
            return None
        if groupe == ipc.GROUPE_SMS and not sms:
            # Verrou SMS (décision de x13alx du 2026-12-13) : le groupe 04 n'est
            # ouvert qu'au service Sms (sms=True), qui n'accuse réception
            # (04:06) qu'après avoir écrit le SMS sur le disque. C'est l'AP
            # qui accuse (samsung-ril sms.c l.301 et l.519-558) : sans ce
            # rapport, le réseau garde le SMS et le relivre.
            self.journal('envoi SMS %02x:%02x refuse : hors du service des SMS' % (groupe, index))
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
        if self.ctl is None:
            try:
                self.ctl = CanalCommandes(self.chemin_ctl, self.gid_session, self.journal)
            except OSError as e:
                self.journal('tube de commande impossible : %s' % e.strerror)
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
        for s in self.services:
            s.hors_ligne()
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

    def recoit_commandes(self):
        for mot, args, bonne in self.ctl.lit():
            self.mesures.compte('commandes')
            if not bonne:
                # ligne écartée : jamais exécutée ; le service peut répondre un refus
                g = self.ecartees.get(mot)
                if g:
                    g(args)
                continue
            f = self.commandes.get(mot)
            if f is None:
                self.journal('commande inconnue : %s' % mot)
                continue
            self.journal('commande : %s' % mot)
            f(args)
        self.etat.publie()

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
            return False      # ni modem ni échéance : les tubes de la session seuls ne retiennent pas
        for canal, nom in ((self.pin, 'pin'), (self.ctl, 'ctl')):
            if canal is not None:
                p.register(canal.fd, select.POLLIN)
                fds[canal.fd] = nom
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
            if fds[fd] == 'ctl':
                self.mesures.compte('reveils_commandes')
                self.recoit_commandes()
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
        for s in self.services:
            s.tour(now)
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
        if self.ctl is not None:
            self.ctl.ferme()
            self.ctl = None
        self.etat.modem = 'arrete'
        self.etat.publie()
        self.mesures.ecrit(force=True)


# --- services (au-dessus de la couche du modem) --------------------------------

class Service:
    def __init__(self, d):
        self.d = d

    def en_ligne(self):
        pass

    def hors_ligne(self):
        """Canaux du modem fermés (perte, redémarrage, arrêt du démon)."""
        pass

    def message(self, m):
        pass

    def tour(self, now):
        """À chaque réveil du démon, jamais par une minuterie à lui."""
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
    (0d:14) seulement tant qu'on n'est pas inscrit (cpd.py apn_tick).

    0.5.3.1 (essai de x13alx du 2026-12-13 : « Orange » puis « refusé » pendant
    les 30 s d'attente) : quand le premier candidat est connu pour la carte
    (choix gardé, ou son réseau, lu dans l'IMSI, dans APN_D_ATTACHE), il est
    donné dès la carte lue, comme Android pose l'APN d'attache de sa table
    par MCC/MNC au chargement de la carte ; l'attente ne sert plus qu'entre
    deux candidats, et avant « internet » quand rien n'est connu."""

    def en_ligne(self):
        self.candidats = None
        self.essai_apn = None
        self.tout_de_suite = False

    def carte_connue(self):
        if self.candidats is None:
            self.candidats = candidats_apn(self.d.etat_dir, self.d.etat.plmn_carte)
            self.d.journal('apn d attache : candidats %s' % ', '.join(self.candidats))
            self.tout_de_suite = self.candidats[0] != 'internet'
            self.d.arme('apn', 0.0 if self.tout_de_suite else Reglages.attente_apn, self.apn)

    def apn(self):
        d = self.d
        maintenant, self.tout_de_suite = self.tout_de_suite, False
        if d.etat.inscrit() or d.etat.sim != 'ready':
            d.arme('apn', Reglages.attente_apn, self.apn)
            return
        if not self.candidats:
            d.journal('apn d attache : plus de candidat, toujours pas inscrit')
            return
        a = self.candidats.pop(0)
        self.essai_apn = a
        if maintenant:
            d.journal('apn d attache %s des la carte lue' % a)
        else:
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


class Identite(Service):
    """L'IMEI (2026-12-13, accord de x13alx ; *#06# de Téléphone). Lecture
    seule : IPC_MISC_ME_SN (0x0A03), GET, type IPC_MISC_ME_SN_SERIAL_NUM
    (0x01) ; réponse : type, longueur, data[32] (libsamsung-ipc 81a412c
    include/misc.h l.33, l.41, l.66-74 ; samsung-ril misc.c l.200-202 et
    l.136-170 ; cpd.py l.482-483 et l.991 sur ce modem). Demandé à chaque
    mise en ligne du modem, et sur « imei » du tube de commande (Téléphone
    l'écrit à *#06#, correctif ztMETRO 0025). Au journal : « imei lu », rien
    d'autre."""

    def __init__(self, d):
        super().__init__(d)
        d.commandes['imei'] = self.commande

    def en_ligne(self):
        self.d.file([ipc.demande_imei()])

    def commande(self, args):
        if self.d.fd_ipc is None:
            self.d.journal('imei : modem pas en ligne')
            return
        self.d.envoie(*ipc.demande_imei())

    def message(self, m):
        if m.commande != ipc.MISC_ME_SN or m.type != ipc.RESP:
            return
        r = ipc.lit_imei(m.donnees)
        e = self.d.etat
        if r is None:
            self.d.journal('imei : reponse du modem illisible')
            return
        if r != (e.imei, e.imei_sv):
            e.imei, e.imei_sv = r
            self.d.journal('imei lu%s' % ('' if e.gid is not None else
                           ' (pas publie : pas de groupe de session sur)'))


class JournalSms:
    """SMS_LOG, le fichier que Messages lit (comm/comm.h l.26 ;
    ztmessages.c l.246-283) : une ligne par SMS reçu ou envoyé, champs
    séparés par des tabulations (docs/materiel/contrat-reseau.md) :
      in<TAB>SECONDES<TAB>NUMÉRO<TAB>TEXTE échappé (\\n, \\\\)
      out<TAB>SECONDES<TAB>NUMÉRO<TAB>ok|failed
    Dossiers root:groupe de la session 0750, fichiers 0640 (numéros et
    textes : root et la session les lisent, personne d'autre). Sans groupe
    sûr : 0700 et 0600. Chaque ligne est écrite, synchronisée (fsync), puis
    relue sur le disque : ecrit() ne rend la main que si elle y est ; sinon
    OSError. Les parties d'un SMS en plusieurs morceaux attendent dans
    <dossier>/parties (root seul, 0700)."""

    def __init__(self, d):
        self.d = d

    @property
    def chemin(self):
        return self.d.journal_sms

    def dossier(self, p, mode_groupe=0o750):
        gid = self.d.etat.gid
        manque = []
        q = p
        while not os.path.isdir(q):
            manque.append(q)
            q = os.path.dirname(q)
        for q in reversed(manque):
            os.mkdir(q, 0o700)
            if gid is not None and mode_groupe != 0o700:
                os.chown(q, -1, gid)
                os.chmod(q, mode_groupe)
        if manque:
            fd = os.open(os.path.dirname(manque[-1]), os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)

    def ecrit_brut(self, fd, octets):
        """Seul point d'écriture (le banc y simule le disque plein)."""
        n = os.write(fd, octets)
        if n != len(octets):
            raise OSError(errno.ENOSPC, 'ecriture partielle')
        os.fsync(fd)

    def ecrit(self, ligne, chemin=None):
        """Une ligne, dans SMS_LOG ou (chemin) l'historique des appels."""
        chemin = chemin or self.chemin
        self.dossier(os.path.dirname(chemin))
        gid = self.d.etat.gid
        b = ligne.encode('utf-8')
        fd = os.open(chemin, os.O_RDWR | os.O_APPEND | os.O_CREAT | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
        try:
            if gid is not None:
                os.fchown(fd, -1, gid)
                os.fchmod(fd, 0o640)
            debut = os.fstat(fd).st_size
            try:
                self.ecrit_brut(fd, b)
            except OSError:
                try:
                    os.ftruncate(fd, debut)     # jamais une ligne à moitié écrite
                except OSError:
                    pass
                raise
            # relue sur le disque : la ligne est bien là, entière
            if os.pread(fd, len(b), os.fstat(fd).st_size - len(b)) != b:
                raise OSError(errno.EIO, 'ligne relue differente')
        finally:
            os.close(fd)
        if gid is None:
            self.d.journal('sms : pas de groupe de session sur, Messages ne pourra pas lire SMS_LOG')

    def partie(self, cle, numero, texte, total):
        """Garde une partie (fichier <parties>/<clé>.<n>, 0600, synchronisé
        et relu ; <clé>.num : numéro et nombre de parties, pour rendre un
        message resté incomplet). OSError si elle n'est pas sur le disque."""
        d = os.path.join(os.path.dirname(self.chemin), 'parties')
        self.dossier(d, 0o700)
        q = os.path.join(d, cle[0] + '.num')
        if not os.path.exists(q):
            fd = os.open(q, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
            try:
                self.ecrit_brut(fd, ('%s\t%d' % (champ(numero), total)).encode('utf-8'))
            finally:
                os.close(fd)
        p = os.path.join(d, '%s.%d' % cle)
        tmp = p + '.neuf'
        b = texte.encode('utf-8')
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
        try:
            self.ecrit_brut(fd, b)
        finally:
            os.close(fd)
        os.rename(tmp, p)
        with open(p, 'rb') as f:
            if f.read() != b:
                raise OSError(errno.EIO, 'partie relue differente')
        return d

    def parties(self, base, total):
        """-> [textes] si toutes les parties sont là, sinon None."""
        d = os.path.join(os.path.dirname(self.chemin), 'parties')
        out = []
        for k in range(1, total + 1):
            try:
                with open(os.path.join(d, '%s.%d' % (base, k)), 'rb') as f:
                    out.append(f.read().decode('utf-8', 'replace'))
            except OSError:
                return None
        return out

    def efface_parties(self, base, total):
        d = os.path.join(os.path.dirname(self.chemin), 'parties')
        for k in ['num'] + list(range(1, total + 1)):
            try:
                os.unlink(os.path.join(d, '%s.%s' % (base, k)))
            except OSError:
                pass


def echappe_sms(texte):
    """Comme ztoscorenetworkingd sms_arrived (l.600-612) : \\n et \\\\
    échappés, \\r retiré, tabulation en espace : une ligne, quatre champs."""
    out = []
    for c in texte:
        if c == '\n':
            out.append('\\n')
        elif c == '\\':
            out.append('\\\\')
        elif c == '\r':
            continue
        elif c == '\t' or ord(c) < 0x20 or c == '\x7f':
            out.append(' ')
        else:
            out.append(c)
    return ''.join(out)


def desechappe_sms(texte):
    """« smse » de Messages (ztmessages.c l.833-842) : \\n, \\t, \\\\."""
    out, k = [], 0
    while k < len(texte):
        c = texte[k]
        if c == '\\' and k + 1 < len(texte):
            out.append({'n': '\n', 't': '\t'}.get(texte[k + 1], texte[k + 1]))
            k += 2
            continue
        out.append(c)
        k += 1
    return ''.join(out)


class Sms(Service):
    """Les SMS (2026-12-13, lot 053-sms, accord de x13alx). Le verrou du
    groupe 04 (Demon.envoie) n'est levé que pour ce service.

    Réception (04:02) : décodée (zmodem_sms), écrite dans SMS_LOG et
    relue sur le disque, PUIS seulement l'accusé 04:06 (0x0000). Si
    l'écriture échoue : accusé « mémoire pleine » (0x8080, sms.h l.60 ;
    samsung-ril sms.c l.31-35) : le réseau garde le SMS et le relivrera.
    Un SMS en plusieurs parties : chaque partie gardée sur le disque avant
    son accusé, la ligne « in » écrite quand elles y sont toutes ; au bout
    d'un jour, ce qui est là est rendu, avec « […] » pour ce qui manque.
    PDU illisible : gardé tel quel (<dossier>/illisibles, 0600), une ligne
    « in » le dit, puis l'accusé ; un SMS « silencieux » (TP-PID 0x40,
    23.040 9.2.3.9) : accusé, rien d'autre ; un rapport de remise : accusé.
    Un même PDU revenu dans la journée (accusé perdu) : accusé, pas de
    seconde ligne (empreinte en mémoire seulement : perdue au redémarrage
    du démon).

    Envoi (« smse » ou « sms » du tube) : centre de messagerie lu à la
    carte (04:0a), TPDU SMS-SUBMIT (GSM-7 complet, sinon UCS-2 ; plusieurs
    parties au-delà de 160 septets ou 140 octets), 04:01 EXEC partie par
    partie ; le modem répond 0x8000 (GEN), puis 04:01 avec le verdict du
    réseau (cpd.py l.965-977) ; 60 s au plus par partie. Jamais sans centre
    (essai de x13alx du 2026-12-13 : un centre vide est refusé, 0x8001) : sans
    centre connu, l'envoi attend la réponse à 04:0a, 30 s au plus, puis
    « failed » ; une demande refusée ou sans réponse est refaite 5 s après. Résultat dans
    SMS_LOG : « out … ok » ou « out … failed ». Un envoi à la fois, 16 en
    attente au plus.

    Jamais au journal de zmodemd : ni numéro, ni texte, ni PDU."""

    ATTENTE_VERDICT = 60.0      # cpd.py l.966
    ATTENTE_CENTRE = 30.0       # un envoi attend le centre, au plus
    REPONSE_CENTRE = 10.0       # une demande 04:0a sans réponse est refaite
    REDEMANDE_CENTRE = 5.0      # après un refus ou un silence
    FILE_MAX = 16               # ztoscorenetworkingd sms_jobs[16]
    VU_DUREE = 86400.0
    PARTIES_DUREE = 86400.0

    def __init__(self, d):
        super().__init__(d)
        self.j = JournalSms(d)
        self.centre = None
        self.centre_demande = False
        self.attend_centre = False      # l'envoi en cours attend le centre
        self.file_envoi = []    # [(numéro, [tpdu])]
        self.en_cours = None    # [numéro, [tpdu restants], plusieurs]
        self.vus = {}           # empreinte du PDU -> heure
        self.ref = int(time.time()) & 0xff
        for mot in ('sms', 'smse'):
            d.commandes[mot] = (lambda m: lambda a: self.commande(m, a))(mot)
            d.ecartees[mot] = self.refuse

    def envoie(self, *m, **k):
        return self.d.envoie(*m, sms=True, **k)

    # --- réception
    def message(self, m):
        d = self.d
        if m.commande == 0x0402:
            self.recoit(m.donnees)
        elif m.commande == 0x0401:
            # le verdict du réseau sur l'envoi (cpd.py l.457-458 : type 3 ;
            # samsung-ril sms.c l.83-97 le prend quel que soit son type)
            self.verdict(m.donnees)
        elif m.commande == 0x040a and m.type == ipc.RESP:
            c = sms.lit_centre(m.donnees)
            d.desarme('sms-centre')
            if not c:
                return self._centre_manque('illisible')
            if c != self.centre:
                self.centre = c
                d.journal('sms : centre de messagerie lu a la carte')
            if self.en_cours and self.attend_centre:
                self.attend_centre = False
                d.desarme('sms')
                self.partie_suivante()

    def tour(self, now):
        # le centre, une fois par mise en ligne, carte prête (cpd.py
        # l.472-473 : refusé 0x8003 tant que la carte n'est pas prête)
        # ; refusé ou sans réponse, refait par la minuterie « sms-centre »
        d = self.d
        if d.etat.sim == 'ready' and self.centre is None and 'sms-centre' not in d.minuteries:
            self.demande_centre()

    def demande_centre(self):
        d = self.d
        if self.centre_demande or self.centre is not None or d.fd_ipc is None \
                or d.etat.sim != 'ready':
            return
        if self.envoie(*sms.demande_centre(), sur_reponse=self._centre_refuse) is None:
            return
        self.centre_demande = True
        d.arme('sms-centre', self.REPONSE_CENTRE, lambda: self._centre_manque('pas de reponse'))

    def _centre_refuse(self, code):
        if code != ipc.GEN_OK:
            self.d.desarme('sms-centre')
            self._centre_manque('refuse 0x%04x' % code)

    def _centre_manque(self, pourquoi):
        # refusé (0x8003 tant que la carte n'est pas prête, cpd.py
        # l.472-473), illisible ou sans réponse : nouvelle demande plus tard
        self.centre_demande = False
        self.d.journal('sms : centre de messagerie %s, nouvelle demande dans %d s'
                       % (pourquoi, self.REDEMANDE_CENTRE))
        # une minuterie : le démon ne se réveille que pour elles et le modem
        self.d.arme('sms-centre', self.REDEMANDE_CENTRE, self.demande_centre)

    def recoit(self, donnees):
        d = self.d
        e = sms.lit_entrant(donnees)
        if e is None:
            d.journal('sms recu : en-tete illisible (%d octets), pas d accuse possible' % len(donnees))
            return
        typ, ident, pdu = e
        if pdu is None:
            return self.illisible(ident, donnees[6:], 'longueur incoherente')
        empreinte = hashlib.sha256(pdu).digest()
        now = time.time()
        self.vus = {k: t for k, t in self.vus.items() if now - t < self.VU_DUREE}
        if empreinte in self.vus:
            d.journal('sms recu : deja garde (accuse perdu ?), accuse de nouveau')
            return self.accuse(ident, sms.ACK_OK)
        try:
            r = sms.decode_deliver(pdu)
        except sms.PduIllisible as x:
            return self.illisible(ident, pdu, str(x), empreinte)
        if r['statut']:
            d.journal('sms : rapport de remise recu, accuse')
            return self.accuse(ident, sms.ACK_OK)
        if r['pid'] == 0x40:
            d.journal('sms silencieux (type 0) : accuse, rien garde (23.040 9.2.3.9)')
            return self.accuse(ident, sms.ACK_OK)
        try:
            if r['partie']:
                fini = self.garde_partie(r, now)
            else:
                self.j.ecrit('in\t%d\t%s\t%s\n' % (now, champ(r['numero']), echappe_sms(r['texte'])))
                fini = True
        except OSError as x:
            d.journal('sms recu : pas ecrit (%s), accuse memoire pleine : le reseau le garde'
                      % (x.strerror or x))
            return self.accuse(ident, sms.ACK_MEMOIRE_PLEINE)
        self.vus[empreinte] = now
        n = len(r['texte'])
        if r['partie']:
            d.journal('sms recu : partie %d sur %d gardee%s' % (r['partie'][2], r['partie'][1],
                      ', message complet ecrit' if fini else ''))
        else:
            d.journal('sms recu : ecrit dans SMS_LOG (%d caracteres, %s)' % (n, r['codage']))
        self.accuse(ident, sms.ACK_OK)
        if fini:
            self.previens(r['numero'], fini if isinstance(fini, str) else r['texte'])

    def garde_partie(self, r, now):
        ref, total, num = r['partie']
        base = hashlib.sha256(('%s|%d|%d' % (r['numero'], ref, total)).encode()).hexdigest()[:16]
        self.j.partie((base, num), r['numero'], r['texte'], total)
        textes = self.j.parties(base, total)
        self.vieilles_parties(now)
        if textes is None:
            return False
        texte = ''.join(textes)
        self.j.ecrit('in\t%d\t%s\t%s\n' % (now, champ(r['numero']), echappe_sms(texte)))
        self.j.efface_parties(base, total)
        return texte

    def vieilles_parties(self, now):
        """Parties de plus d'un jour : rendues telles quelles, avec « […] »
        (jamais perdues), à la réception suivante. Leur numéro : dans le
        fichier .num, écrit avec la première partie."""
        dd = os.path.join(os.path.dirname(self.j.chemin), 'parties')
        try:
            noms = os.listdir(dd)
        except OSError:
            return
        groupes = {}
        for n in noms:
            b, _, k = n.partition('.')
            if k.isdigit():
                groupes.setdefault(b, []).append(int(k))
        for b, ks in groupes.items():
            p = os.path.join(dd, '%s.%d' % (b, ks[0]))
            try:
                if now - os.stat(p).st_mtime < self.PARTIES_DUREE:
                    continue
                with open(os.path.join(dd, b + '.num')) as f:
                    numero, total = f.read().split('\t')
                total = int(total)
            except (OSError, ValueError):
                continue
            textes = []
            for k in range(1, total + 1):
                try:
                    with open(os.path.join(dd, '%s.%d' % (b, k)), 'rb') as f:
                        textes.append(f.read().decode('utf-8', 'replace'))
                except OSError:
                    textes.append('[…]')
            try:
                self.j.ecrit('in\t%d\t%s\t%s\n' % (now, champ(numero), echappe_sms(''.join(textes))))
            except OSError:
                continue
            self.j.efface_parties(b, total)
            try:
                os.unlink(os.path.join(dd, b + '.num'))
            except OSError:
                pass
            self.d.journal('sms : parties d un jour rendues incompletes')

    def illisible(self, ident, brut, pourquoi, empreinte=None):
        d = self.d
        try:
            dd = os.path.join(os.path.dirname(self.j.chemin), 'illisibles')
            self.j.dossier(dd, 0o700)
            p = os.path.join(dd, '%d-%d' % (time.time(), ident))
            fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
            try:
                self.j.ecrit_brut(fd, bytes(brut).hex().encode() + b'\n')
            finally:
                os.close(fd)
            self.j.ecrit('in\t%d\t?\t%s\n' % (time.time(), '(SMS illisible, garde pour l examen)'))
        except OSError as x:
            d.journal('sms illisible (%s) : pas garde (%s), accuse memoire pleine' % (pourquoi, x.strerror or x))
            return self.accuse(ident, sms.ACK_MEMOIRE_PLEINE)
        if empreinte:
            self.vus[empreinte] = time.time()
        d.journal('sms illisible (%s) : garde tel quel, accuse' % pourquoi)
        self.accuse(ident, sms.ACK_OK)

    def accuse(self, ident, ack):
        self.envoie(*sms.accuse(ident, ack))

    def previens(self, numero, texte):
        """Bandeau de ztMETRO, comme zsms.py to_apps l.62-68 et
        ztoscorenetworkingd l.616-630 : « notify Messages|qui|début »."""
        ligne = texte[:240].replace('\n', ' ').replace('\r', ' ').replace('\t', ' ').replace('|', '/')
        qui = numero.replace('|', '/').replace('\n', ' ')[:40]
        try:
            self.d.etat.dire(('notify Messages|%s|%s\n' % (qui, ligne)).encode('utf-8'))
        except Exception:
            pass

    # --- envoi
    def commande(self, mot, args):
        d = self.d
        numero = numero_sms(args[0]) if args else ''
        if not numero:
            d.journal('sms : envoi demande, numero illisible : rien envoye')
            return
        texte = ' '.join(args[1:])
        if mot == 'smse':
            texte = desechappe_sms(texte)
        if len(self.file_envoi) >= self.FILE_MAX:
            return self.resultat(numero, False, 'file pleine')
        try:
            self.ref = (self.ref + 1) & 0xff
            tpdus = sms.submits(numero, texte, self.ref)
        except ValueError as x:
            return self.resultat(numero, False, 'texte ou numero refuse (%s)' % x)
        self.file_envoi.append((numero, tpdus))
        self.suivant()

    def refuse(self, args):
        """Ligne écartée (trop longue, mal formée) : jamais envoyée, refus
        rendu à Messages."""
        numero = numero_sms(args[0]) if args else ''
        if not numero:
            self.d.journal('sms : ligne ecartee, numero illisible : Messages le marquera non envoye au bout de 15 min')
            return
        self.resultat(numero, False, 'ligne ecartee')

    def suivant(self):
        d = self.d
        if self.en_cours or not self.file_envoi:
            return
        numero, tpdus = self.file_envoi.pop(0)
        if d.fd_ipc is None or d.etat.sim != 'ready' or not d.etat.inscrit():
            self.resultat(numero, False, 'pas inscrit')
            return self.suivant()
        self.en_cours = [numero, list(tpdus), len(tpdus) > 1, len(tpdus)]
        d.journal('sms : envoi de %d partie(s)' % len(tpdus))
        if self.centre is None:
            # jamais sans centre : l'envoi attend la réponse à 04:0a
            self.attend_centre = True
            d.journal('sms : en attente du centre de messagerie')
            if not self.centre_demande:
                self.d.desarme('sms-centre')
                self.demande_centre()
            d.arme('sms', self.ATTENTE_CENTRE,
                   lambda: self.fin(False, 'centre de messagerie inconnu apres %d s' % self.ATTENTE_CENTRE))
            return
        self.partie_suivante()

    def partie_suivante(self):
        d = self.d
        numero, reste, plusieurs, total = self.en_cours
        try:
            m = sms.envoi(self.centre, reste[0], plusieurs)
        except ValueError:
            return self.fin(False, 'partie trop longue')
        if self.envoie(*m, sur_reponse=self._pris) is None:
            return self.fin(False, 'modem pas en ligne')
        d.arme('sms', self.ATTENTE_VERDICT, lambda: self.fin(False, 'pas de verdict en %d s' % self.ATTENTE_VERDICT))

    def _pris(self, code):
        if self.en_cours and code != ipc.GEN_OK:
            self.fin(False, 'refuse par le modem 0x%04x' % code)

    def verdict(self, donnees):
        if not self.en_cours:
            return
        v = sms.lit_verdict(donnees)
        if v is None:
            return
        ok, ack = v
        if not ok:
            return self.fin(False, 'refuse par le reseau 0x%04x' % ack)
        self.en_cours[1].pop(0)
        if self.en_cours[1]:
            self.d.desarme('sms')
            return self.partie_suivante()
        self.fin(True, '')

    def fin(self, ok, pourquoi):
        d = self.d
        d.desarme('sms')
        numero, reste, _, total = self.en_cours
        self.en_cours = None
        self.attend_centre = False
        self.resultat(numero, ok, pourquoi, total)
        self.suivant()

    def resultat(self, numero, ok, pourquoi, total=0):
        d = self.d
        try:
            self.j.ecrit('out\t%d\t%s\t%s\n' % (time.time(), numero, 'ok' if ok else 'failed'))
            dit = ''
        except OSError as x:
            dit = ' ; resultat non ecrit (%s) : Messages dira non envoye au bout de 15 min' % (x.strerror or x)
        if ok:
            d.journal('sms : envoye (%d partie(s))%s' % (total, dit))
        else:
            d.journal('sms : non envoye (%s)%s' % (pourquoi, dit))

    def hors_ligne(self):
        if self.en_cours:
            self.fin(False, 'modem perdu')
        while self.file_envoi:
            numero, _ = self.file_envoi.pop(0)
            self.resultat(numero, False, 'modem perdu')
        self.centre = None
        self.centre_demande = False
        self.d.desarme('sms-centre')


def champ(t):
    """Un champ de SMS_LOG : sans tabulation ni fin de ligne."""
    return ''.join(' ' if c in '\t\r\n' else c for c in t) or '?'


def numero_sms(a):
    """Le numéro tel que Messages l'envoie (ztmessages.c l.816-826) : « + »
    en tête au plus, puis 3 à 21 chiffres ; sinon ''."""
    c = a[1:] if a.startswith('+') else a
    return a if c.isdigit() and c.isascii() and 3 <= len(c) <= 21 else ''


class Signal(Service):
    def message(self, m):
        if m.commande == ipc.DISP_RSSI_INFO:
            r = ipc.lit_signal(m.donnees)
            if r:
                self.d.etat.barres = r[0]


class Appels(Service):
    """Les appels entrants (2026-12-13, lot « appel entrant », A1).
    Modèles lus en entier : samsung-ril 73cde24 call.c, libsamsung-ipc
    81a412c call.h et call.c, beyondx b05e159 ztoscorenetworkingd.c
    l.680-1000 et l.1850-1861 (par AT chez lui ; ici tout par l'IPC).

    - 02:02 (le modem annonce un appel) : call=incoming, puis 02:06 GET ;
      l'écran d'appel s'ouvre par l'état (Etat.ecran_d_appel, A2).
    - 02:06 (liste) : l'état et le numéro du premier appel. Le numéro va
      dans l'état seulement : jamais au journal (02:06 est dans PRIVE, et
      ce service n'écrit jamais un numéro). Relue toutes les
      Reglages.releve_appel tant qu'il y a un appel ; deux listes vides de
      suite finissent l'appel (beyondx l.846-855 : une seule peut être la
      réponse tardive d'une autre demande).
    - 02:05 (état) : connecté -> active (après « answer » pour un appel
      entrant : beyondx l.691-694, un appel entrant n'est actif que décroché
      ici) ; libéré -> fin, « ended » si la cause est normale ou un refus,
      sinon « drop ».
    - « answer » (tube de commande, Téléphone) : 02:04 EXEC, sans données,
      seulement pour un appel entrant ; actif à la réponse 80:01 du modem.
    - « hangup » (refuser, raccrocher) : 02:03 EXEC, sans données ; l'appel
      est fini ici tout de suite (call=idle, « ended »), puis la liste est
      relue jusqu'à ce que le modem l'ait lâché. S'il le garde
      Reglages.abandon_liberation, l'appel revient à l'écran plutôt que de
      continuer sans être vu (beyondx l.703-707). Une sonnerie dans les
      Reglages.sonnerie_apres_liberation est celle de l'appel lâché (l.713).
    - Historique (0.5.3.1, accord de x13alx) : à la fin de chaque appel, une
      ligne dans JOURNAL_APPELS, que Téléphone lit (comm/comm.h CALL_LOG et
      calls_load) : type<TAB>heure Unix du début<TAB>numéro<TAB>durée en s,
      type « in » (répondu ; durée depuis la réponse), « missed » (jamais
      répondu ; durée 0), « out » (appel sortant, quand il sera servi).
      Écrite par JournalSms (fsync, relue ; 0640, groupe de la session),
      comme ztoscorenetworkingd l.785-791 l'écrivait. Le numéro n'est que
      dans ce fichier, jamais au journal ; un appel sans numéro (masqué)
      n'y va pas, calls_load l'écarterait.
    - Appel sortant (053-appel-sortant) : « call NUMÉRO » (Téléphone,
      ztphone.c dial) : 02:01 EXEC, ipc_call_outgoing_data (voix, identité
      par défaut, préfixe 0x11 devant un « + »), comme ril_request_dial de
      samsung-ril. call=dialing tout de suite ; la liste est relue dès que
      le modem a pris la demande (80:01), comme beyondx relit après ATD
      (l.2047-2058) ; 4 (alerting) -> ringing. Actif seulement au 02:05
      « connecté » : un appel parti d'ici n'est jamais actif ni entrant
      par la liste seule (beyondx l.694-699 : son modem listait « actif »
      un appel qui sonnait encore chez l'autre). Refus du modem (80:01
      autre que OK) ou aucune réponse en Reglages.attente_appel_sortant :
      fin, « drop » (pour le second, 02:03 d'abord). Historique « out »,
      durée depuis « connecté ». Pas de « busy » : la cause d'occupation
      de ce modem n'est pas connue (call.h n'a que 0x05, 0x10, 0x2f) ; la
      cause reçue est au journal, à relever en séance.
    - Touches (« dtmf T », 0-9 * #, appel actif seulement, comme beyondx
      l.2087-2090) : 02:07 EXEC, une entrée START, comme ril_request_dtmf ;
      une à la fois, la suivante à la réponse (02:07 ou 80:01) ou après
      Reglages.attente_touche. 02:07 et 02:08 sont dans PRIVE, et la touche
      n'est jamais au journal (un code de messagerie, de banque).
    Pas encore : second appel, la commande d'appel d'urgence du modem
    (0.6, ligne 8 : un numéro d'urgence part aujourd'hui en appel
    ordinaire)."""

    def __init__(self, d):
        super().__init__(d)
        d.commandes['answer'] = self.repondre
        d.commandes['hangup'] = self.raccrocher
        d.commandes['call'] = self.appeler
        d.commandes['dtmf'] = self.touche
        self.j = JournalSms(d)
        self.debut = None          # heure Unix du début de l'appel en cours
        self.decroche_h = None     # horloge du démon à la réponse
        self.sortant = False
        self.oublie()

    def oublie(self):
        self.repondu = False       # « answer » envoyé pour cet appel
        self.libere_a = None       # « hangup » envoyé, le modem ne l'a pas encore lâché
        self.vides = 0             # listes vides de suite
        self.libere_fin = None     # heure de la dernière libération (sonnerie tardive)
        self.connecte = False      # 02:05 « connecté » reçu pour cet appel
        self.compose = None        # mseq du 02:01 sans réponse du modem
        self.touches = []          # touches en attente (jamais au journal)
        self.touche_mseq = None    # mseq de la touche partie, sans réponse

    def en_ligne(self):
        self.oublie()

    def hors_ligne(self):
        self.d.desarme('appel-liste')
        self.d.desarme('appel-sortant')
        self.d.desarme('appel-touche')
        self.oublie()

    # --- l'état
    def change(self, appel, pourquoi):
        e = self.d.etat
        if appel != e.appel:
            self.d.journal('appel : %s (%s)' % (appel, pourquoi))
            if e.appel == 'idle' and appel != 'idle':
                self.debut, self.decroche_h = time.time(), None
                self.sortant = appel in ('dialing', 'ringing')
                self.connecte = False
            if appel == 'active' and self.decroche_h is None:
                self.decroche_h = self.d.horloge()
            e.appel = appel
        self.d.son.suit(appel)

    def historique(self, numero):
        """La ligne de l'appel qui finit (jamais le numéro au journal)."""
        if self.debut is None:
            return
        debut, decroche, self.debut, self.decroche_h = self.debut, self.decroche_h, None, None
        if not numero:
            self.d.journal('appel : sans numero, pas dans l historique')
            return
        if self.sortant:
            typ = 'out'
        else:
            typ = 'in' if decroche is not None else 'missed'
        duree = int(max(0, self.d.horloge() - decroche)) if decroche is not None else 0
        try:
            self.j.ecrit('%s\t%d\t%s\t%d\n' % (typ, debut, numero, duree), self.d.journal_appels)
            self.d.journal('appel : historique, %s, %d s' % (typ, duree))
        except OSError as x:
            self.d.journal('appel : historique non ecrit (%s)' % (x.strerror or x))

    def fin(self, resultat, pourquoi):
        e = self.d.etat
        if e.appel != 'idle':
            e.resultat = resultat
            numero = e.numero
            e.numero = ''
            self.change('idle', '%s, %s' % (pourquoi, resultat))
            self.historique(numero)
        self.repondu = False
        self.vides = 0
        self.libere_fin = self.d.horloge()
        self.compose = None
        self.d.desarme('appel-sortant')
        self.oublie_touches()
        if self.libere_a is None:
            self.d.desarme('appel-liste')

    def releve(self):
        """La liste, maintenant, puis toutes les Reglages.releve_appel tant
        qu'il y a un appel ou une libération en cours."""
        self.d.desarme('appel-liste')
        if self.d.fd_ipc is None:
            return
        self.d.envoie(*ipc.demande_liste_appels())
        self.d.arme('appel-liste', Reglages.releve_appel, self._suite)

    def _suite(self):
        if self.d.etat.appel != 'idle' or self.libere_a is not None:
            self.releve()

    # --- le modem
    def message(self, m):
        c = m.commande
        if c == ipc.CALL_INCOMING:
            self.entrant()
        elif c == ipc.CALL_LIST and m.type == ipc.RESP:
            r = ipc.lit_liste_appels(m.donnees)
            if r is None:
                self.d.journal('liste des appels illisible (%d octets)' % len(m.donnees))
            else:
                self.liste(r)
        elif c == ipc.CALL_STATUS:
            r = ipc.lit_etat_appel(m.donnees)
            if r:
                self.statut(*r)
        elif c == ipc.CALL_BURST_DTMF and m.type == ipc.RESP:
            if self.touche_mseq is not None and m.aseq == self.touche_mseq:
                self.touche_suivante()

    def entrant(self):
        e, now = self.d.etat, self.d.horloge()
        if self.libere_fin is not None and now - self.libere_fin < Reglages.sonnerie_apres_liberation \
                and e.appel == 'idle':
            self.d.journal('appel entrant annonce juste apres une liberation : liste relue')
            self.releve()          # la liste dira si c'est un nouvel appel
            return
        if e.appel == 'idle':
            e.numero, e.resultat = '', ''
            self.repondu = False
            self.vides = 0
            self.change('incoming', 'annonce du modem')
        self.releve()

    def liste(self, appels):
        e, now = self.d.etat, self.d.horloge()
        if self.libere_a is not None:
            if not appels:
                self.d.journal('appel lache par le modem')
                self.libere_a = None
                self.d.desarme('appel-liste')
                return
            if now - self.libere_a < Reglages.abandon_liberation:
                return             # le modem n'a pas encore lâché l'appel raccroché ici
            self.d.journal('le modem garde l appel raccroche depuis %g s : de nouveau a l ecran'
                           % Reglages.abandon_liberation)
            self.libere_a = None
        if not appels:
            if e.appel != 'idle':
                self.vides += 1
                if self.vides >= 2:
                    self.fin('ended', 'plus dans la liste du modem')
            return
        self.vides = 0
        if len(appels) > 1:
            self.d.journal('%d appels dans la liste : seul le premier est suivi' % len(appels))
        appel, numero = appels[0]
        if appel == 'active' and e.appel == 'incoming' and not self.repondu:
            appel = 'incoming'     # pas décroché ici : il sonne encore (beyondx l.983)
        if appel == 'incoming' and e.appel == 'active' and self.repondu:
            appel = 'active'       # décroché ici : une liste demandée avant n'y revient pas
        sortant = self.sortant and e.appel != 'idle'
        if sortant:
            # parti d'ici : jamais entrant, actif au 02:05 « connecté » seulement
            if self.connecte:
                appel = 'active'
            elif appel in ('active', 'incoming'):
                appel = e.appel if e.appel in ('dialing', 'ringing') else 'ringing'
        if e.appel == 'idle':
            e.resultat = ''
        n = numero_publiable(numero)
        if n and not (sortant and e.numero):
            e.numero = n           # un appel parti d'ici garde le numéro composé
        self.change(appel, 'liste du modem')
        if 'appel-liste' not in self.d.minuteries:
            self.d.arme('appel-liste', Reglages.releve_appel, self._suite)

    def statut(self, statut, cause):
        e = self.d.etat
        if statut == ipc.APPEL_CONNECTE:
            if e.appel in ('dialing', 'ringing') or (e.appel == 'incoming' and self.repondu):
                self.connecte = True
                self.change('active', 'connecte')
        elif statut == ipc.APPEL_LIBERE:
            if self.libere_a is not None:
                self.d.journal('appel lache par le modem')
                self.libere_a = None
                self.d.desarme('appel-liste')
                return
            self.fin('ended' if cause in (ipc.FIN_NORMALE, ipc.FIN_REFUSEE) else 'drop',
                     'libere par le modem, cause %s' % ('?' if cause is None else '0x%02x' % cause))

    # --- la session (tube de commande)
    def repondre(self, args):
        e = self.d.etat
        if self.d.fd_ipc is None:
            self.d.journal('answer : modem pas en ligne')
        elif e.appel != 'incoming':
            self.d.journal('answer : pas d appel entrant (%s)' % e.appel)
        elif self.repondu:
            self.d.journal('answer : deja demande')
        else:
            self.repondu = True
            self.d.envoie(*ipc.decroche(), sur_reponse=self._decroche)

    def _decroche(self, code):
        if code != ipc.GEN_OK:
            self.repondu = False
            self.d.journal('decroche refuse par le modem : 0x%04x' % code)
            return
        if self.d.etat.appel == 'incoming':
            self.change('active', 'decroche')

    def raccrocher(self, args):
        e = self.d.etat
        if e.appel == 'idle':
            self.d.journal('hangup : pas d appel')
            return
        if self.d.fd_ipc is None:
            self.fin('ended', 'raccroche, modem pas en ligne')
            return
        self.lache('ended', 'raccroche ici')

    def lache(self, resultat, pourquoi):
        """02:03, l'appel fini ici tout de suite, la liste relue jusqu'à ce
        que le modem l'ait lâché (voir « hangup »)."""
        self.libere_a = self.d.horloge()
        self.d.envoie(*ipc.raccroche())
        self.fin(resultat, pourquoi)
        self.releve()

    # --- appel sortant
    def appeler(self, args):
        """« call NUMÉRO » : jamais le numéro au journal. Les séparateurs
        d'un numéro de contact (espaces, tirets, points, parenthèses) sont
        ôtés ; ensuite « + » en tête au plus, puis 0-9 * #, 31 au plus
        (ce que l'état publie, numero_publiable)."""
        e = self.d.etat
        numero = ''.join(c for c in ''.join(args) if c not in '-.()')
        corps = numero[1:] if numero.startswith('+') else numero
        if not corps or len(numero) > 31 or any(c not in '0123456789*#' for c in corps):
            self.d.journal('call : numero illisible (%d caracteres) : rien envoye' % len(numero))
            e.resultat = 'drop' if e.appel == 'idle' else e.resultat
            return
        if self.d.fd_ipc is None:
            self.d.journal('call : modem pas en ligne')
            e.resultat = 'drop' if e.appel == 'idle' else e.resultat
            return
        if e.appel != 'idle':
            self.d.journal('call : deja un appel (%s)' % e.appel)
            return
        if self.libere_a is not None:
            # le modem n'a pas encore lâché l'appel d'avant : un second
            # appel serait mêlé au premier dans la liste
            self.d.journal('call : appel precedent pas encore lache par le modem : rien envoye')
            e.resultat = 'drop'
            return
        e.numero, e.resultat = numero, ''
        self.repondu = False
        self.vides = 0
        self.change('dialing', 'appel demande ici')
        self.compose = self.d.envoie(*ipc.appel_sortant(numero), sur_reponse=self._compose)
        if self.compose is None:
            self.fin('drop', 'appel non envoye')
            return
        self.d.arme('appel-sortant', Reglages.attente_appel_sortant, self._sans_reponse)

    def _compose(self, code):
        self.d.desarme('appel-sortant')
        self.compose = None
        if self.d.etat.appel not in ('dialing', 'ringing'):
            return             # raccroché ou libéré entre-temps
        if code != ipc.GEN_OK:
            self.d.journal('appel refuse par le modem : 0x%04x' % code)
            self.fin('drop', 'appel refuse')
            return
        self.releve()

    def _sans_reponse(self):
        if self.compose is None or self.d.etat.appel not in ('dialing', 'ringing'):
            return
        self.compose = None
        self.d.journal('appel : pas de reponse du modem en %g s : abandonne' % Reglages.attente_appel_sortant)
        self.lache('drop', 'sans reponse du modem')

    # --- touches pendant l'appel
    def touche(self, args):
        """« dtmf T » : jamais la touche au journal."""
        if len(args) != 1 or len(args[0]) != 1 or args[0] not in ipc.TOUCHES_DTMF:
            self.d.journal('dtmf : une touche, 0-9 * # : rien envoye')
            return
        if self.d.fd_ipc is None or self.d.etat.appel != 'active':
            self.d.journal('dtmf : pas d appel actif : rien envoye')
            return
        if len(self.touches) >= Reglages.touches_max:
            self.d.journal('dtmf : %d touches en attente : celle-ci ecartee' % len(self.touches))
            return
        self.touches.append(args[0])
        if self.touche_mseq is None:
            self.touche_suivante()

    def touche_suivante(self):
        self.d.desarme('appel-touche')
        if self.touche_mseq is not None:
            # une seule suite par touche : 02:07, 80:01 ou le délai
            self.d.attente.pop(self.touche_mseq, None)
        self.touche_mseq = None
        if not self.touches or self.d.etat.appel != 'active':
            self.touches = []
            return
        t = self.touches.pop(0)
        self.touche_mseq = self.d.envoie(*ipc.touche_dtmf(t), sur_reponse=self._touche)
        if self.touche_mseq is None:
            self.touches = []
            return
        self.d.arme('appel-touche', Reglages.attente_touche, self._touche_sans_reponse)

    def _touche(self, code):
        if code != ipc.GEN_OK:
            self.d.journal('touche refusee par le modem : 0x%04x' % code)
        self.touche_suivante()

    def _touche_sans_reponse(self):
        self.d.journal('touche sans reponse du modem en %g s' % Reglages.attente_touche)
        self.touche_suivante()

    def oublie_touches(self):
        self.touches = []
        if self.touche_mseq is not None:
            self.d.attente.pop(self.touche_mseq, None)
        self.touche_mseq = None
        self.d.desarme('appel-touche')


class SonDAppel(Service):
    """Le son de l'appel (2026-12-13, lot « appel entrant », A3), EN
    SIMULATION : chaque message au modem et chaque écriture au pilote du son
    est journalisé et gardé dans self.simule, rien n'est envoyé ni écrit.
    Reglages.son_d_appel = « reel » est refusé (règle 11 : accord de x13alx à
    la séance de la 0.6, docs/etudes/etude-son-appel.md, section 5).

    Ordre et valeurs de beyondx (ztoscorenetworkingd.c l.716-762) : le DSP
    d'abord (pour que le VSS soit prêt quand le modem s'en sert), puis
    l'horloge du son, le micro ouvert, le chemin, le volume. Le DSP, chez
    nous : les paramètres call_speaker puis call de snd-zrn-abox-b1lte
    (06-son, 8943dab : call_mode=1 simule, 2 refusé). Le son part dès que
    l'appel est actif (ou sort : dialing, ringing, l.778) ; il s'arrête
    à la fin de l'appel (beyondx le coupe après la publication, l.799-802 :
    à reprendre pour le vrai chemin). Au démarrage du CP :
    ABOX_START_VSS par le paramètre ipc (« 1 0 0xa0 », étude 4.2)."""

    def __init__(self, d, abox=PARAMETRES_ABOX):
        super().__init__(d)
        self.abox = abox
        self.simule = []           # (« ipc », trame) ou (« abox », paramètre, valeur)
        self.en_marche = False
        self.haut_parleur = False
        self.coupe = False
        d.commandes['speaker'] = self.commande_haut_parleur
        d.commandes['mute'] = self.commande_micro
        if Reglages.son_d_appel != 'simulation':
            d.journal('son d appel : « %s » refuse (accord de x13alx, regle 11) : simulation'
                      % Reglages.son_d_appel)

    def etape_ipc(self, msg):
        g, i, t, donnees = msg
        self.simule.append(('ipc', msg))
        self.d.journal('son d appel (simulation, rien envoye) : %02x:%02x %s %s'
                       % (g, i, ipc.TYPE_NOM.get(t, t), donnees.hex()))

    def etape_abox(self, parametre, valeur):
        self.simule.append(('abox', parametre, valeur))
        self.d.journal('son d appel (simulation, rien ecrit) : %s=%s dans %s'
                       % (parametre, valeur, self.abox))

    def en_ligne(self):
        self.en_marche = False
        self.etape_abox('ipc', '1 0 0xa0')      # ABOX_START_VSS : le CP est en ligne

    def hors_ligne(self):
        self.suit('idle')

    def suit(self, appel):
        if appel in ('active', 'dialing', 'ringing') and not self.en_marche:
            self.en_marche = True
            self.coupe = False
            self.etape_abox('call_speaker', int(self.haut_parleur))
            self.etape_abox('call', 1)
            self.etape_ipc(ipc.horloge_son(True))
            self.etape_ipc(ipc.micro_coupe(False))
            self.etape_ipc(ipc.chemin_son(self.haut_parleur))
            self.etape_ipc(ipc.volume_son(self.haut_parleur, Reglages.volume_appel))
        elif appel in ('idle', 'incoming') and self.en_marche:
            self.en_marche = False
            self.etape_ipc(ipc.horloge_son(False))
            self.etape_abox('call', 0)
            self.haut_parleur = False

    def commande_haut_parleur(self, args):
        if args not in (['on'], ['off']):
            self.d.journal('speaker : on ou off')
            return
        hp = args == ['on']
        if hp == self.haut_parleur:
            return
        self.haut_parleur = hp
        if self.en_marche:
            self.etape_abox('call_speaker', int(hp))
            self.etape_ipc(ipc.chemin_son(hp))
            self.etape_ipc(ipc.volume_son(hp, Reglages.volume_appel))

    def commande_micro(self, args):
        if args not in (['on'], ['off']):
            self.d.journal('mute : on ou off')
            return
        coupe = args == ['on']
        if not self.en_marche or coupe == self.coupe:
            return
        self.coupe = coupe
        self.etape_ipc(ipc.micro_coupe(coupe))


class LiaisonIP:
    """Le côté IP des données : rmnet0, son adresse, la route, les DNS.
    Propriétaires (un par pièce) : le noyau tient l'interface (module du
    modem) ; zmodemd y pose l'adresse et la route ; systemd-resolved tient
    /etc/resolv.conf (lien vers stub-resolv.conf, build-b1lte-image.sh
    l.1025, systemd-resolved activé l.895), et zmodemd ne lui donne que les
    DNS du lien rmnet0, comme beyondx zcell.py data_dns l.720-728
    (b05e159). NetworkManager laisse rmnet* de côté (conf.d
    51-zb1lte-rmnet.conf). Au journal : jamais l'adresse ni les DNS."""

    METRIQUE = 700      # derrière le Wi-Fi (600) ; zcell.py DATA_METRIC

    def __init__(self, journal=journal_stdout, routes='/proc/net/route'):
        self.journal, self.routes = journal, routes

    def lance(self, *cmd):
        import subprocess
        try:
            return subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL, timeout=10).returncode == 0
        except (OSError, subprocess.SubprocessError):
            return False

    def _x(self, *cmd, bruit=True):
        ok = self.lance(*cmd)
        if not ok and bruit:
            self.journal('donnees : « %s » en echec' % ' '.join(cmd[:3]))
        return ok

    def monte(self, ifn, ip, mtu):
        """zcell.py data_up l.767-792 : lien, MTU si 576 à 1500, adresse /32,
        route par défaut de métrique 700. Le contexte est IPv4 seul : IPv6
        coupé sur le lien avant de le lever, pour qu'aucun paquet IPv6 n'y
        parte (sollicitation de routeur), comme beyondx
        ztoscorenetworkingd.c data_route l.1072-1080."""
        self._x('sysctl', '-qw', 'net.ipv6.conf.%s.disable_ipv6=1' % ifn)   # sans lui, IPv4 marche
        ok = self._x('ip', 'link', 'set', ifn, 'up')
        if 576 <= mtu <= 1500:
            ok = self._x('ip', 'link', 'set', ifn, 'mtu', str(mtu)) and ok
        ok = self._x('ip', 'addr', 'replace', ip + '/32', 'dev', ifn) and ok
        ok = self._x('ip', 'route', 'replace', 'default', 'dev', ifn,
                     'metric', str(self.METRIQUE)) and ok
        self.discret(ifn)
        return ok

    def discret(self, ifn):
        """0.5.3.1 (décision de x13alx du 2026-12-13) : sur le lien du modem, ni
        LLMNR ni mDNS (le nom du téléphone n'est pas annoncé au réseau de
        l'opérateur, aucune question locale n'y part). Réglage du lien dans
        systemd-resolved, perdu à chaque « resolvectl revert » : reposé
        après chacun (dns)."""
        self._x('resolvectl', 'llmnr', ifn, 'no')
        self._x('resolvectl', 'mdns', ifn, 'no')

    def descend(self, ifn):
        """zcell.py data_net_off l.740-748 : tout est retiré, sans bruit si
        c'était déjà fait."""
        self._x('resolvectl', 'revert', ifn, bruit=False)
        self._x('ip', 'route', 'del', 'default', 'dev', ifn, 'metric', str(self.METRIQUE), bruit=False)
        self._x('ip', 'addr', 'flush', 'dev', ifn, bruit=False)
        self._x('ip', 'link', 'set', ifn, 'down', bruit=False)

    def dns(self, ifn, serveurs):
        if serveurs:
            ok = self._x('resolvectl', 'dns', ifn, *serveurs) and \
                self._x('resolvectl', 'default-route', ifn, 'yes')
        else:
            ok = self._x('resolvectl', 'revert', ifn)
        self.discret(ifn)
        return ok

    def route_devant(self, ifn):
        """Une route par défaut, d'une autre interface, de métrique plus
        petite (le Wi-Fi) ? zcell.py route_in_front l.730-739."""
        try:
            with open(self.routes) as f:
                lignes = f.readlines()[1:]
        except OSError:
            return False
        for l in lignes:
            w = l.split()
            try:
                if w[0] != ifn and w[1] == '00000000' and w[7] == '00000000' \
                        and int(w[3], 16) & 1 and int(w[6]) < self.METRIQUE:
                    return True
            except (IndexError, ValueError):
                continue
        return False


class Donnees(Service):
    """Données mobiles (2026-12-13, lot D1 ; docs/etudes/etude-donnees-mobiles.md).

    Sur « data on » de la session (tube de commande) et seulement alors :
    0d:01 (contexte cid 1, APN), à sa réponse 0d:04 (activation), puis 0d:09
    (adresse, DNS, MTU) et 0d:10 (état, 1 = actif) ; rmnet0 levé, adresse
    /32, route de métrique 700 ; les DNS de l'opérateur seulement quand
    aucune route par défaut ne passe devant. « data off » : 0d:04 à 0, tout
    est retiré tout de suite, l'arrêt du modem attendu 10 s au plus.

    0.5.3.1 (demande de x13alx du 2026-12-13) : le choix de la session est gardé
    dans <etat>/donnees (« on » ou « off », écrit à chaque « data on|off ») et
    relu au démarrage de zmodemd : « on » vaut un « data on » en attente,
    servi aux mêmes conditions. Sans fichier : désactivé. Jamais en
    itinérance, ni pendant un appel, ni sans inscription « home » en données.
    donnees.off (/var/lib/ztos ou /etc/ztos) l'emporte toujours : refus de
    « data on », et coupure si le témoin apparaît pendant le service."""

    CHOIX = 'donnees'   # dans etat_dir (/var/lib/zmodem, les données)

    CID = 1
    IFN = 'rmnet0'      # canal SIPC 10 = cid 1 (cpd.py l.790)

    def __init__(self, d, liaison):
        super().__init__(d)
        self.ip = liaison
        self.etat = 'arret'     # arret, definition, activation, actif, arret_demande
        self.config = None
        self.actif_modem = False
        self.dns_pose = None
        self.echecs = 0
        self.attente_dite = None
        self.relu_a = 0.0
        d.commandes['data'] = self.commande
        if self.choix_lu() and not self.coupe_par_temoin():
            d.etat.data_on = True
            d.journal('donnees : activees au dernier choix, en attente du reseau')

    # --- le choix gardé (0.5.3.1)
    def choix_lu(self):
        try:
            with open(os.path.join(self.d.etat_dir, self.CHOIX)) as f:
                return f.read().strip() == 'on'
        except OSError:
            return False

    def choix_garde(self, on):
        p = os.path.join(self.d.etat_dir, self.CHOIX)
        try:
            with open(p + '.tmp', 'w') as f:
                f.write('on\n' if on else 'off\n')
                f.flush()
                os.fsync(f.fileno())
            os.replace(p + '.tmp', p)
        except OSError as e:
            self.d.journal('donnees : choix pas garde (%s)' % e.strerror)

    # --- la session
    def coupe_par_temoin(self):
        for dossier in self.d.coupures:
            if os.path.exists(os.path.join(dossier, 'donnees.off')):
                return os.path.join(dossier, 'donnees.off')
        return None

    def commande(self, args):
        d = self.d
        if args == ['on']:
            t = self.coupe_par_temoin()
            if t:
                d.journal('donnees : %s present, demande refusee' % t)
                d.etat.data_on = False
                return
            d.etat.data_on = True
            self.choix_garde(True)
            self.echecs = 0
            d.desarme('donnees')
            self.essaie()
        elif args == ['off']:
            d.etat.data_on = False
            self.choix_garde(False)
            self.coupe('demande de la session')
        else:
            d.journal('donnees : argument inconnu, rien fait')

    # --- conditions
    def empechement(self):
        d = self.d
        if d.fd_ipc is None:
            return 'modem pas en ligne'
        if d.etat.sim != 'ready':
            return 'carte pas prete'
        ps = d.etat.donnees['etat'] if d.etat.donnees else 'none'
        if ps == 'roaming':
            return 'itinerance'
        if ps != 'home':
            return 'pas inscrit (home) en donnees'
        if d.etat.appel != 'idle':
            return 'appel en cours'
        if self.coupe_par_temoin():
            return 'donnees.off'
        return None

    def apn(self):
        return candidats_apn(self.d.etat_dir, self.d.etat.plmn_carte)[0]

    # --- démarrage
    def essaie(self):
        d = self.d
        if not d.etat.data_on or self.etat != 'arret':
            return
        e = self.empechement()
        if e:
            if e != self.attente_dite:
                d.journal('donnees demandees, en attente : %s' % e)
                self.attente_dite = e
            if e == 'donnees.off':
                d.etat.data_on = False
            return
        self.attente_dite = None
        try:
            apn = self.apn()
            tr = ipc.contexte_pdp(self.CID, apn)
        except ValueError:
            return self.echec('APN invalide')
        d.journal('donnees : contexte cid %d, apn %s' % (self.CID, apn))
        self.etat = 'definition'
        self.config = None
        self.actif_modem = False
        d.arme('donnees', Reglages.attente_donnees, lambda: self.echec('pas de reponse du modem'))
        d.envoie(*tr, sur_reponse=self._defini)

    def _defini(self, code):
        if self.etat != 'definition':
            return
        if code != ipc.GEN_OK:
            return self.echec('contexte refuse 0x%04x' % code)
        self.etat = 'activation'
        self.d.envoie(*ipc.activation_pdp(self.CID, True), sur_reponse=self._active)

    def _active(self, code):
        if self.etat == 'activation' and code != ipc.GEN_OK:
            self.echec('activation refusee 0x%04x' % code)

    def monte(self):
        d, c = self.d, self.config
        if not c or c['ip'] == '0.0.0.0':
            return self.echec('actif sans adresse')
        if not self.ip.monte(self.IFN, c['ip'], c['mtu']):
            d.envoie(*ipc.activation_pdp(self.CID, False))
            return self.echec('%s pas monte' % self.IFN)
        d.desarme('donnees')
        self.etat = 'actif'
        self.echecs = 0
        d.etat.data = True
        d.mesures.compte('donnees_montees')
        d.journal('donnees en service sur %s (adresse /32, mtu %d, %d dns)'
                  % (self.IFN, c['mtu'], len(c['dns'])))
        self.dns()

    def dns(self):
        voulu = not self.ip.route_devant(self.IFN) and bool(self.config and self.config['dns'])
        if voulu == self.dns_pose:
            return
        self.ip.dns(self.IFN, self.config['dns'] if voulu else None)
        self.dns_pose = voulu
        self.d.journal('donnees : dns de l operateur %s' % (
            'poses sur ' + self.IFN if voulu else 'retires (une autre route par defaut passe devant)'))

    # --- arrêt
    def descend(self):
        if self.d.etat.data or self.etat in ('activation', 'actif', 'arret_demande'):
            self.ip.descend(self.IFN)
        self.d.etat.data = False
        self.dns_pose = None
        self.config = None

    def coupe(self, pourquoi):
        d = self.d
        if self.etat == 'arret':
            if 'donnees' in d.minuteries:
                d.desarme('donnees')
                d.journal('donnees : reprise annulee (%s)' % pourquoi)
            return
        if self.etat == 'arret_demande':
            return
        d.journal('donnees : arret (%s)' % pourquoi)
        self.descend()
        self.etat = 'arret_demande'
        d.envoie(*ipc.activation_pdp(self.CID, False))
        d.arme('donnees', Reglages.attente_arret_donnees, self._arrete)

    def _arrete(self):
        self.d.desarme('donnees')
        self.etat = 'arret'
        self.d.journal('donnees : contexte arrete')
        self.essaie()           # toujours voulu (retour de l'itinérance...) : en attente

    def echec(self, pourquoi):
        d = self.d
        d.desarme('donnees')
        self.descend()
        self.etat = 'arret'
        d.mesures.compte('donnees_echecs')
        if not d.etat.data_on:
            d.journal('donnees : %s' % pourquoi)
            return
        r = Reglages.reprise_donnees[min(self.echecs, len(Reglages.reprise_donnees) - 1)]
        self.echecs += 1
        d.journal('donnees : %s, nouvel essai dans %g s' % (pourquoi, r))
        d.arme('donnees', r, self.essaie)

    # --- service
    def hors_ligne(self):
        self.descend()
        self.etat = 'arret'
        self.attente_dite = None

    def message(self, m):
        d = self.d
        if m.commande == ipc.NET_REGIST:
            ps = d.etat.donnees['etat'] if d.etat.donnees else 'none'
            if ps == 'roaming' and self.etat != 'arret':
                self.coupe('itinerance')
            elif self.etat == 'arret' and 'donnees' not in d.minuteries:
                self.essaie()
        elif m.commande == ipc.GPRS_IP_CONFIGURATION:
            c = ipc.lit_config_ip(m.donnees)
            if not c or c['cid'] != self.CID:
                return
            avant, self.config = self.config, c
            if self.etat == 'actif' and avant and avant['ip'] != c['ip']:
                # nouvelle adresse : l'ancienne retirée, tout reposé (zcell.py data_list)
                d.journal('donnees : nouvelle adresse du reseau')
                self.ip.descend(self.IFN)
                self.dns_pose = None
                self.monte()
            elif self.etat in ('definition', 'activation') and self.actif_modem:
                self.monte()            # 0d:10 actif arrivé avant l'adresse
        elif m.commande == ipc.GPRS_CALL_STATUS:
            r = ipc.lit_etat_pdp(m.donnees)
            if not r:
                return
            cid, st, cause = r
            d.journal('donnees : contexte cid %d etat %d cause 0x%02x' % (cid, st, cause))
            if cid == 0 and self.etat == 'arret_demande':
                cid = self.CID
            if cid != self.CID:
                return
            if st == 1:
                if self.etat in ('definition', 'activation'):
                    self.actif_modem = True
                    if self.config:
                        self.monte()    # sinon : à l'arrivée de 0d:09, dans le délai
            elif self.etat == 'arret_demande':
                self._arrete()
            elif self.etat in ('definition', 'activation'):
                self.echec('refuse par le reseau, cause 0x%02x' % cause)
            elif self.etat == 'actif':
                self.echec('coupe par le reseau, cause 0x%02x' % cause)

    def tour(self, now):
        if self.etat != 'actif' or now - self.relu_a < Reglages.relecture_donnees:
            return
        self.relu_a = now
        t = self.coupe_par_temoin()
        if t:
            self.d.etat.data_on = False
            self.coupe('%s present' % t)
            return
        self.dns()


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
