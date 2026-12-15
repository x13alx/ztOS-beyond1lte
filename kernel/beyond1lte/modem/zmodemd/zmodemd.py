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
#   zmodemd.py panne CAUSE   (le lanceur, avant un arrêt franc) : publie
#                         modem=panne et sa cause, rien d'autre
#
# 0.6 (ligne 2.6) : le démon ne finit plus en « failed ». Après
# Reglages.reprises_max échecs de suite il publie modem=panne et sa cause
# (modem_cause=), puis réessaie toutes les Reglages.reprise_panne ; une
# erreur interne est journalisée (type, fichier, ligne) et vaut un modem
# perdu. Seuls restent des arrêts francs, code ARRET_FRANC, cause publiée :
# les garde-fous (un autre propriétaire du modem, radio introuvable, et ceux
# du lanceur : EFS, copie de NV, module).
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
import re
import resource
import select
import signal
import struct
import sys
import time

ICI = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, ICI)
import zmodem_ipc as ipc        # noqa: E402
import zmodem_boot as boot      # noqa: E402
import zmodem_nv as znv         # noqa: E402
import zmodem_sms as sms        # noqa: E402
# Urgences (0.6, la règle de x13alx). Import protégé (lot 6) : zmodemd ne
# refuse JAMAIS de démarrer parce que ce fichier manque dans l'image. Sans
# lui, un numéro d'urgence part par l'appel ordinaire du modem, comme en
# 0.5.3.3, et le journal le dit (NUMEROS_SECOURS sert seulement à le dire).
try:
    import zims_urgence as zurg     # noqa: E402
    MANQUE_URGENCES = None
except Exception as _e:             # noqa: BLE001 ; absent, ou illisible
    zurg = None
    MANQUE_URGENCES = '%s (%s)' % ('zims_urgence.py absent' if isinstance(_e, ImportError)
                                   else 'zims_urgence.py illisible', type(_e).__name__)
NUMEROS_SECOURS = frozenset(('112', '911', '15', '17', '18', '114', '115', '119', '191', '196', '197'))
# zmodem_ims (VoLTE, 0.6) n'est importé que si la VoLTE est demandée : sans
# témoin, le démon tourne même sans ses fichiers (image sans le fragment 0002)

ETAT = '/var/lib/zmodem'
RUN = '/run/zmodemd'
STATUS = '/run/ztoscorenetworking/status'
# les paramètres du pilote du son (snd-zrn-abox-b1lte, 06-son) : son de l'appel, A3
PARAMETRES_ABOX = '/sys/module/snd_zrn_abox_b1lte/parameters'
ZSON_BT_APPEL = '/usr/local/sbin/zson-bt-appel'   # casque en appel (shell 14, né coupé : call_bt)
# la détection d'oreille du tactile (pilote s6sy761 corrigé, BOOT OREILLE=1)
OREILLE_SYS = '/sys/bus/i2c/devices/1-0048'
ENTREES = '/proc/bus/input/devices'
DEV_INPUT = '/dev/input'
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
# Type du contexte des données par réseau de la carte (0.6, ligne 2.3) :
# Free est en double pile (décision de x13alx du 2026-12-14 : IPv6 activé pour
# tous ses abonnés mobiles). Les autres : IPv4, la forme en service.
# Surchargé par le second mot de <etat>/apn (« free ipv4 », « free ipv4v6 »).
# La double pile ne part que si le témoin donnees-ipv6.on est posé
# (/var/lib/ztos ou /etc/ztos) : le type 6 de 0d:01 n'est pas encore prouvé
# sur notre modem (séance V6-1, règle 11).
TYPE_DE_CONTEXTE = {'20815': ipc.PROTO_IPV4V6}
# LA BASCULE (0.6, lot 9 ; décision de x13alx du 2026-12-14 : IPv6 actif par
# défaut chez Free). False : la double pile ne part qu'avec le témoin
# donnees-ipv6.on (état d'aujourd'hui). True : elle part par défaut pour
# les réseaux de TYPE_DE_CONTEXTE, et le témoin donnees-ipv6.off la coupe.
# Reste à False jusqu'à la séance V6 du shell 1, qui la valide sur le
# téléphone (docs/versions/06-s15-seance-ipv6.md) ; c'est la seule ligne à
# changer ensuite.
DOUBLE_PILE_PAR_DEFAUT = False
MOTS_DE_TYPE = {'ipv4': ipc.PROTO_IPV4, 'ipv4v6': ipc.PROTO_IPV4V6}

# 0.6 (ligne 2.4) : la VoLTE, née coupée. Témoins lus au lancement, dans les
# mêmes dossiers que donnees.off : volte.on (envois réels, accord de séance),
# volte.simulation (tout au journal, rien ne part) ; rien : arret.
MODES_TELEPHONIE = ('arret', 'simulation', 'reelle')
TEMOINS_VOLTE = (('volte.on', 'reelle'), ('volte.simulation', 'simulation'))


def mode_volte(dossiers):
    for nom, mode in TEMOINS_VOLTE:
        if any(os.path.exists(os.path.join(d, nom)) for d in dossiers):
            return mode
    return 'arret'


# Pays de la carte, par son MCC (UIT-T E.212) : seulement ceux qu'un
# abonnement Free ou un voisin peut porter ; sinon sim_country vide, mcc
# seul (le shell 21 sait passer de l'un à l'autre : zct_indicatif_de).
PAYS_DU_MCC = {'208': 'FR', '206': 'BE', '212': 'MC', '213': 'AD', '214': 'ES', '222': 'IT',
               '228': 'CH', '234': 'GB', '262': 'DE', '270': 'LU', '340': 'FR', '647': 'FR'}
JETON_SMS = re.compile(r'j[0-9a-f]{16}')     # smsj : « j » et 16 chiffres hexadécimaux (shell 21)


OPERATEURS = {'20801': 'Orange', '20810': 'SFR', '20815': 'Free', '20820': 'Bouygues Telecom'}


class Reglages:
    """Délais, en secondes. Les essais les raccourcissent."""
    espacement_ouverture = 0.1     # cpd.py : un message toutes les 0,1 s
    attente_apn = 30.0             # cpd.py apn_tick : 30 s avant, puis entre candidats
    # 2026-12-13 (relevé de x13alx, 0.5.2.3) : seul l'état 0x80 (pas de carte,
    # sec.h l.53) reçu APRÈS une carte prête, et qui DURE ce délai, redémarre
    # le modem ; tout autre état reçu entre-temps l'annule
    attente_carte = 10.0
    # 0.6 (ligne 2.6, carte a chaud) : un mouvement du tiroir (le modem ouvre
    # simdetetct_count.dat) alors qu'aucune carte n'est lue ; si aucun etat
    # autre que 0x80 n'arrive en attente_carte, le modem seul est redemarre.
    # Jamais dans les calme_tiroir secondes qui suivent la mise en ligne
    # (le modem ouvre aussi ce fichier en s'initialisant), et tiroir_max
    # fois de suite au plus tant qu'aucune carte n'a ete vue.
    calme_tiroir = 20.0
    tiroir_max = 3
    attente_en_ligne = 15.0        # après BOOT_OFF, le modem passe en ligne en ~1,5 s (MODEM-SPEC.md)
    pas_en_ligne = 0.5
    reprise = (5.0, 10.0, 20.0, 40.0, 80.0, 160.0, 300.0)
    reprises_max = 6               # puis « panne »
    # 0.6 (question Q6 de l'étude, recommandation prise) : en panne, un
    # nouvel essai toutes les 5 minutes, sans limite, état affiché entre-temps
    reprise_panne = 300.0
    mesures_toutes = 600.0         # au plus une écriture du fichier de mesures, quand on est réveillé
    # données mobiles (2026-12-13) : attente des réponses de l'activation
    # (cpd.py act_wait : 30 s), de l'arrêt, reprises espacées (zcell.py
    # DATA_BACKOFF), relecture des routes et de donnees.off, quand on est
    # réveillé de toute façon, au plus toutes les 5 s
    attente_donnees = 30.0
    attente_arret_donnees = 10.0
    reprise_donnees = (5.0, 10.0, 20.0, 40.0, 80.0, 160.0, 300.0)
    relecture_donnees = 5.0
    # compteur de données (0.6) : relevé quand on est réveillé de toute
    # façon, au plus toutes les 10 min, et toujours à la coupure
    releve_compteur = 600.0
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
    # revue du shell 14 (vague 2) : R3, les échecs repartent de 0 quand le
    # modem a tenu ; R4, un appel d'urgence qui attend le modem
    modem_tenu = 60.0
    son_fil_max = 8.0       # une écriture au pilote du son plus longue : pilote ou DSP figé (call=1 : 5 s au plus)
    urgence_attente_modem = 60.0       # au plus, puis abandon dit
    urgence_apres_en_ligne = 10.0      # au plus après « en ligne » (la première inscription suffit)
    # D2 (revue du shell 21) : un appel ordinaire d'urgence refusé moins de
    # 5 s après le 02:03 de la commande d'urgence est refait une fois, 1 s après
    urgence_refait_apres_lache = 5.0
    urgence_refait_delai = 1.0
    # D3 : radio rallumée pour une urgence en mode avion, l'appel part à la
    # première inscription ou au plus tard après ce délai
    urgence_apres_avion = 10.0
    attente_touche = 2.0
    touches_max = 64               # touches en attente, au plus
    # son de l'appel (A3) : « simulation » seulement ; « reel » est refusé
    # tant que x13alx n'a pas donné son accord (règle 11, séance de la 0.6)
    son_d_appel = 'pilote'         # 0.6, lot 8 : réel quand le pilote le dit ; « simulation » le force
    # proximité pendant les appels (0.6, lot 7 ; contrat du shell 16,
    # 06-s16-proximite-appels.md § 4, valeurs de beyondx zcell.py)
    oreille_basse_conso = 0.15     # « près » : basse consommation 150 ms après prox near
    oreille_loin_tenu = 0.8        # « loin » cru seulement s'il tient 0,8 s (EAR_FAR_HOLD)
    oreille_loin_stable = 4.0      # et pas avant 4 s de basse consommation (EAR_LP_SETTLE)
    volume_appel = 4               # niveau de 09:01 (beyondx l.740)


def journal_stdout(texte):
    print('zmodemd: %s' % texte, flush=True)


class Proprietaire:
    """Un seul zmodemd (verrou), et aucun autre programme sur le modem."""

    def __init__(self, run, proc='/proc'):
        self.run, self.proc, self.fd = run, proc, None
        self.verrouille = False    # le verrou est à nous (pas d'autre zmodemd)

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

    def verrou(self):
        """Le verrou seul ; OSError si un autre zmodemd le tient."""
        os.makedirs(self.run, mode=0o755, exist_ok=True)
        self.fd = os.open(os.path.join(self.run, 'proprietaire'), os.O_RDWR | os.O_CREAT, 0o644)
        try:
            fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            raise OSError(errno.EBUSY, 'un autre zmodemd tient le modem')
        self.verrouille = True

    def prend(self):
        self.verrou()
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
                      reveils_commandes=0, reveils_externes=0, commandes=0,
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


# call= de l'état. CONTRAT avec le démon de Musique (shell 24,
# applis/zmusiqued/appel.c : pause au début d'un appel, reprise à la fin) :
# le fichier garde son nom (/run/ztoscorenetworking/status), la clé « call »,
# « idle » veut dire « pas d'appel », et un changement d'appel est publié
# dans le même tour, par remplacement du fichier (ecrit_texte : écrit à côté
# puis renommé ; Musique suit IN_MOVED_TO). Gardé par le banc
# (cas_contrat_musique). Toute autre valeur compte chez lui comme « ligne
# occupée ».
APPELS = ('idle', 'dialing', 'ringing', 'incoming', 'active')
CHEMINS_D_APPEL = ('modem', 'volte', 'modem-urgence')   # call_path (0.6 ; zims_urgence)
CHIFFRES_DU_NUMERO = frozenset('0123456789+*#')


def numero_publiable(n):
    """Ce que l'état peut porter d'un numéro : les caractères composables
    seulement, 31 au plus (ztoscorenetworkingd call_number[32], ztphone
    number[40]) ; jamais une fin de ligne ni un « = »."""
    return ''.join(c for c in (n or '') if c in CHIFFRES_DU_NUMERO)[:31]


class Etat:
    """L'état du modem tel que ztMETRO le lit (zcell.py publish, BX l.1069 ;
    correctifs du modem 0009 et 0010 ; contrat-reseau.md). Clés gardées ;
    « modem= » en plus (démarrage, en ligne, redémarrage, panne), et depuis
    la 0.6 « modem_cause= » (CAUSES_DE_PANNE, vide en ligne). Noms et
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
        self.data_rx = self.data_tx = 0    # compteur de données, en octets (Donnees, 0.6)
        self.ecc = ''          # numéros d'urgence de la carte, « 112,999 » (Carte, 0.6)
        self.cause = ''        # CAUSES_DE_PANNE ; vide dès que le modem est en ligne
        self.resultat = ''     # comment le dernier appel a fini : ipc.RESULTATS_D_APPEL
        # numéro d'urgence qui attend le modem (Appels.urgence_attente, R4) :
        # gardé ici pour que raz() le remontre (D1, revue du shell 21)
        self.attente_urgence = ''
        self.avion = False     # mode avion demandé par la session (airplane on|off, D3)
        self.apn = ''          # point d'accès choisi (<etat>/apn), vide : celui de la table (Donnees)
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
        self.volte = None      # la cellule annonce la VoLTE (08:05) : True, False, None
        self.urgence_ims = None    # la cellule annonce les urgences par IMS : au journal seulement
        self.volte_ims = 'off'     # « registered » quand le service Ims est enregistré (0.6)
        self.chemin_appel = ''     # par où va l'appel en cours : modem, volte (0.6 ; call_path)
        self.version = None
        self.essais = None     # essais restants du code PIN (05:08), si le modem le dit
        self.pin = ''          # '', envoye, faux, refuse : la dernière saisie (jamais le code)
        self.data = False      # rmnet0 en service
        self.data_v6 = False   # rmnet0 en double pile (adresse de lien locale posée)
        # un modem perdu ou redémarré n'a plus d'appel : l'écran se referme
        # (Appels.hors_ligne l'a fini avant : historique, call_result=drop)
        self.appel = 'idle'    # APPELS
        self.numero = ''       # numero_publiable ; seulement dans le fichier d'état
        # call_result n'est PAS remis à zéro ici (R2, revue du shell 14) : la
        # fin du dernier appel reste dite après la perte du modem
        if self.attente_urgence:
            # D1 (revue du shell 21) : pendant le redémarrage du modem, une
            # urgence qui attend reste montrée ; jamais « idle », que l'écran
            # lirait comme « appel terminé »
            self.appel, self.numero, self.chemin_appel = 'dialing', self.attente_urgence, 'modem-urgence'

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
        cause = self.cause if self.cause in CAUSES_DE_PANNE and self.modem != 'en ligne' else ''
        # 0.6 : registered (enregistré à l'IMS, les appels partent par la
        # VoLTE), available (la cellule l'annonce, nous n'y sommes pas), off
        volte = 'registered' if self.volte_ims == 'registered' else \
            'available' if self.volte is True and reg in ('home', 'roaming') else 'off'
        chemin = self.chemin_appel if appel != 'idle' and self.chemin_appel in CHEMINS_D_APPEL else ''
        mcc = self.plmn_carte[:3] if self.plmn_carte and self.plmn_carte[:3].isdigit() else ''
        pays = PAYS_DU_MCC.get(mcc, '')
        return ('modem=%s\nmodem_cause=%s\nsim=%s\noperator=%s\nbars=%d\nregistered=%s\ntech=%s\nairplane=%d\n'
                'data=%d\ndata_on=%d\ndata_v6=%d\ndata_rx=%d\ndata_tx=%d\n'
                'call=%s\ncall_number=%s\ncall_result=%s\ncall_path=%s\nvolte=%s\nnet_mode=lte\napn=%s\n'
                'sim_retries=%s\nsim_pin=%s\nsim_country=%s\nmcc=%s\necc=%s\nsms_jeton=1\n%s'
                % (self.modem, cause, sim, op, barres, reg, tech, 1 if self.avion else 0,
                   self.data, self.data_on, self.data_v6, self.data_rx, self.data_tx,
                   appel, numero, self.resultat, chemin, volte,
                   ''.join(c for c in self.apn if 0x21 <= ord(c) < 0x7f and c != '=')[:100],
                   '' if self.essais is None else self.essais, self.pin, pays, mcc,
                   self.ecc if self.sim == 'ready' else '',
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
    """Le mot et les deux premiers arguments d'une ligne écartée, tant qu'ils
    sont lisibles (ASCII imprimable) : (mot, [0 à 2 arguments], False),
    sinon None. Deux depuis la 0.6 : « smsj JETON NUMÉRO » rend son refus
    avec le jeton et le numéro."""
    morceaux = tete.split(b' ', 3)
    try:
        m = morceaux[0].decode('ascii')
    except UnicodeDecodeError:
        return None
    if not mot_valide(m):
        return None
    args = []
    for b in morceaux[1:3]:
        try:
            a = b.decode('ascii')
        except UnicodeDecodeError:
            break
        if not a or not all(' ' < c < '\x7f' for c in a):
            break
        args.append(a)
    return m, args, False


# Code de sortie d'un arrêt franc (garde-fou) : le lanceur rend le même.
# L'unité ne doit jamais relancer sur ce code (RestartPreventExitStatus).
ARRET_FRANC = 3
# modem_cause= : pourquoi le modem est en panne ou redémarre (contrat-reseau.md)
CAUSES_DE_PANNE = frozenset(('demarrage', 'perdu', 'interne', 'rival', 'radio',
                             'partitions', 'nv', 'module', 'peripheriques', 'lanceur'))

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


def erreur_interne(e):
    """Une ligne de journal pour une erreur à nous : le type, le fichier et
    la ligne où elle est née. Jamais son message."""
    tb, ou = e.__traceback__, '?'
    while tb is not None:
        ou = '%s:%d' % (os.path.basename(tb.tb_frame.f_code.co_filename), tb.tb_lineno)
        tb = tb.tb_next
    return 'erreur interne (%s, %s)' % (type(e).__name__, ou)


def publie_panne(status, cause, journal=journal_stdout, prevenir=None):
    """L'état d'un arrêt franc, écrit par celui qui s'arrête (le lanceur
    par « zmodemd.py panne CAUSE », ou main avant de rendre ARRET_FRANC) :
    modem=panne et sa cause, tout le reste vide. Paramètres l'affiche."""
    if cause not in CAUSES_DE_PANNE:
        cause = 'lanceur'
    e = Etat(status, prevenir or previens_ztmetro, groupe_de_la_session(lambda t: None),
             dire=lambda *l: None)
    e.modem, e.cause = 'panne', cause
    try:
        e.publie()
    except OSError as x:
        journal('etat de panne non publie (%s)' % (x.strerror or x))
        return False
    journal('modem en panne (%s) : arret franc, pas de relance' % cause)
    return True


def previens_ztmetro():
    """« modem » : l'état a changé, ztMETRO le relit."""
    dis_a_ztmetro(b'modem\n')


class Demon:
    def __init__(self, mat, radio, etat_dir, run_dir, status, journal=journal_stdout,
                 horloge=time.monotonic, prevenir=previens_ztmetro, gid_session=None,
                 ctl=None, coupures=('/var/lib/ztos', '/etc/ztos'), liaison=None,
                 dire=None, abox=PARAMETRES_ABOX,
                 journal_sms=None, journal_appels=None, telephonie='arret', linux=None,
                 oreille=(OREILLE_SYS, ENTREES, DEV_INPUT), zson_bt=ZSON_BT_APPEL, casque=None):
        self.mat, self.radio = mat, radio
        self.externes = {}       # fd -> (lecture, écriture ou None) : prises SIP du service Ims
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
        self.en_ligne_a = 0.0    # horloge de la dernière mise en ligne du modem
        self.cause = 'demarrage'  # du dernier échec (CAUSES_DE_PANNE)
        self.tiroirs = 0         # redémarrages de suite sur un mouvement du tiroir, sans carte vue
        self.urgences_carte = {}  # numéros d'urgence de la carte (EF_ECC) -> catégorie (0.6)
        # Donnees après Reseau : il lit l'inscription que Reseau vient de poser
        self.son = SonDAppel(self, abox, zson_bt)
        self.oreille = Oreille(self, *oreille)
        self.appels = Appels(self)
        self.services = [Carte(self), Reseau(self), Signal(self), Identite(self), Sms(self),
                         Donnees(self, liaison or LiaisonIP(journal)), self.appels, self.son, self.oreille]
        # 0.6 (ligne 2.4) : la VoLTE, un service de plus (zmodem_ims.py),
        # abonné aux mêmes messages. Né coupé : il n'existe que si
        # `telephonie` vaut « simulation » ou « reelle » (main : témoins
        # volte.simulation et volte.on, ou --telephonie). En « arret », rien
        # de la VoLTE ne tourne et rien ne change par rapport à la 0.5.3.
        if telephonie not in MODES_TELEPHONIE:
            raise ValueError('telephonie')
        self.telephonie = telephonie
        self.ims = None
        if telephonie != 'arret':
            # import protégé (lot 6) : sans les fichiers de la VoLTE, le démon
            # tourne comme en « arret » et le dit
            try:
                import zmodem_ims
                self.ims = zmodem_ims.Ims(self, telephonie == 'reelle', linux)
                self.services.append(self.ims)
            except Exception as e:      # noqa: BLE001
                journal('telephonie : VoLTE demandee (%s) mais impossible : %s ; VoLTE arretee'
                        % (telephonie, erreur_interne(e)))
                self.telephonie = 'arret'
        self.commandes['range'] = self.range_depot
        # Bouton du casque (demande du shell 16) : le sous-ensemble de
        # ModemManager que PipeWire lit (zmodem_mm.py). Né coupé : témoin
        # casque-appels.on (ou `casque`, l'adresse d'un bus, pour le banc).
        # Import protégé : sans le fichier, rien de plus que le journal.
        self.mm = None
        if casque is None:
            casque = any(os.path.exists(os.path.join(c, 'casque-appels.on')) for c in coupures)
        if casque:
            try:
                import zmodem_mm
                self.mm = zmodem_mm.ModemManager(self, casque if isinstance(casque, str) else None)
                self.services.append(self.mm)
            except Exception as e:      # noqa: BLE001
                journal('casque : service ModemManager impossible : %s' % erreur_interne(e))
        if MANQUE_URGENCES:
            journal('urgences : %s ; un numero d urgence part par l appel ordinaire du modem (0.5.3.3)'
                    % MANQUE_URGENCES)

    def range_depot(self, args):
        """« range NOM OCTETS INODE » (shell 21, 0.6) : la bibliothèque zct a
        rangé dans sa base les OCTETS premiers octets du dépôt NOM (calls ou
        sms), qu'elle a lus dans le fichier INODE (celui qu'elle garde dans sa
        table depot) ; ils sortent du dépôt, qui reste court. L'inode est
        exigé (revue du shell 15) : sans lui, une demande en retard couperait
        des lignes d'un dépôt déjà remplacé, jamais rangées. zmodemd est le seul à écrire
        ces fichiers, et le fait dans cette même boucle : aucune course.
        Ne jamais perdre une donnée (règle de x13alx) : ce qui sort du dépôt est
        ajouté à <dépôt>.range (même droits), jamais effacé par zmodemd.
        Refusé, sans rien toucher : nom inconnu, nombre illisible, plus que le
        fichier, ou une coupure qui ne tombe pas juste après une fin de ligne.
        Le dépôt raccourci est écrit à côté puis mis en place d'un coup
        (rename) : zct voit un autre fichier et relit sans doublon."""
        depots = {'calls': self.journal_appels, 'sms': self.journal_sms}
        if len(args) != 3 or args[0] not in depots or not args[1].isdigit() or len(args[1]) > 12 \
                or not args[2].isdigit() or len(args[2]) > 20:
            self.journal('range : NOM (calls ou sms), OCTETS et INODE attendus : rien fait')
            return
        nom, n, inode = args[0], int(args[1]), int(args[2])
        chemin = depots[nom]
        j = JournalSms(self)
        try:
            fd = os.open(chemin, os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW)
        except OSError as e:
            self.journal('range %s : depot illisible (%s) : rien fait' % (nom, e.strerror))
            return
        try:
            st = os.fstat(fd)
            if st.st_ino != inode:
                # Revue du shell 15, vague 2 : une demande d'avant un autre
                # rangement (le dépôt a déjà été remplacé) couperait des lignes
                # pas encore rangées. Seul le fichier que zct a lu se coupe.
                self.journal('range %s : le depot n est plus celui qui a ete range : rien fait' % nom)
                return
            data = b''
            while True:
                b = os.read(fd, 1 << 20)
                if not b:
                    break
                data += b
        finally:
            os.close(fd)
        if n == 0:
            return
        if n > len(data) or data[n - 1:n] != b'\n':
            self.journal('range %s : %d octets ne tombent pas sur une fin de ligne du depot (%d) : rien fait'
                         % (nom, n, len(data)))
            return
        tete, reste = data[:n], data[n:]
        gid = self.etat.gid
        mode = st.st_mode & 0o777
        try:
            # 1. ce qui sort, gardé d'abord (fsync), avant de toucher au dépôt
            fa = os.open(chemin + '.range', os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
            try:
                if gid is not None:
                    os.fchown(fa, -1, gid)
                os.fchmod(fa, mode)
                j.ecrit_brut(fa, tete)
            finally:
                os.close(fa)
            # 2. le dépôt raccourci, à côté, puis en place
            tmp = chemin + '.neuf'
            try:
                os.unlink(tmp)
            except FileNotFoundError:
                pass
            ft = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
            try:
                if gid is not None:
                    os.fchown(ft, -1, gid)
                os.fchmod(ft, mode)
                if reste:
                    j.ecrit_brut(ft, reste)
                else:
                    os.fsync(ft)
            finally:
                os.close(ft)
            os.rename(tmp, chemin)
            fdd = os.open(os.path.dirname(chemin), os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fdd)
            finally:
                os.close(fdd)
        except OSError as e:
            self.journal('range %s : %s ; depot laisse tel quel' % (nom, e.strerror or e))
            return
        self.journal('range %s : %d octets ranges (gardes dans %s.range), %d restent'
                     % (nom, n, os.path.basename(chemin), len(reste)))

    def pose_urgences_carte(self, lus):
        """Les numéros d'urgence de la carte : pour la décision (Appels) et,
        sans les catégories, dans l'état (ecc=, demande du shell 21 ; zct les
        ajoute à la liste fixe). 64 octets au plus côté zct : les numéros
        qui n'y tiennent pas ne sont pas publiés (zmodemd les sert quand même)."""
        self.urgences_carte = dict(lus)
        txt = ''
        for n in sorted(lus):
            if len(txt) + len(n) + 1 > 60:
                break
            txt = n if not txt else txt + ',' + n
        self.etat.ecc = txt

    # --- prises des services (SIP) : dans la même attente que le modem
    def veille(self, fd, lecture, ecriture=None):
        self.externes[fd] = (lecture, ecriture)

    def oublie(self, fd):
        self.externes.pop(fd, None)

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
        panne = self.etat.modem == 'panne'
        self.etat.raz()
        # en panne, un nouvel essai ne retire pas la panne de l'écran : elle
        # ne part qu'à la mise en ligne
        self.etat.modem = 'panne' if panne else 'demarrage'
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
            self.cause = 'demarrage'
            return self.planifie_reprise()
        except Exception as e:      # noqa: BLE001 ; jamais « failed » : dit, puis reprise
            self.mesures.compte('echecs_demarrage')
            self.journal('demarrage : %s' % erreur_interne(e))
            self.ferme_canaux()
            self.cause = 'interne'
            return self.planifie_reprise()
        self.journal('modem en ligne')
        # R3 (revue du shell 14) : les échecs ne repartent de 0 que quand le
        # modem a TENU (Reglages.modem_tenu en ligne), pas à l'ouverture des
        # canaux : une erreur qui revient à chaque mise en ligne mène à la
        # panne (avec sa cause, un essai toutes les 5 min) au lieu de relancer
        # le CP toutes les quelques secondes sans fin
        self.arme('modem-tenu', Reglages.modem_tenu, self._modem_tenu)
        self.etat.cause = ''
        self.en_ligne_a = self.horloge()
        self.etat.modem = 'en ligne'
        self.etat.publie()
        self.rfs = znv.Rfs(self.etat_dir, self.nv, self.envoie_rfs, self.journal)
        self.asm = ipc.AssembleurRfs()
        # D3 : en mode avion (choix de la session, gardé d'un redémarrage du
        # modem à l'autre), la radio reste basse dès l'ouverture
        self.file([ipc.radio_basse() if self.etat.avion and m == ipc.radio_normale() else m
                   for m in ipc.OUVERTURE])
        self.prochain_envoi = self.horloge() + Reglages.espacement_ouverture
        try:
            for s in self.services:
                s.en_ligne()
        except Exception as e:      # noqa: BLE001 ; R3 : comme un échec de démarrage
            self.mesures.compte('echecs_demarrage')
            self.journal('mise en ligne : %s' % erreur_interne(e))
            self.ferme_canaux()
            self.cause = 'interne'
            return self.planifie_reprise()
        return True

    def _modem_tenu(self):
        if self.echecs:
            self.journal('modem en ligne depuis %g s : compteur d echecs remis a zero' % Reglages.modem_tenu)
        self.echecs = 0

    def planifie_reprise(self):
        self.etat.cause = self.cause
        if self.echecs >= Reglages.reprises_max:
            # 0.6 : plus jamais d'arrêt ; la panne est publiée avec sa cause
            # et un nouvel essai part toutes les Reglages.reprise_panne
            if self.etat.modem != 'panne':
                self.journal('modem en panne (%s) : %d echecs de suite, nouvel essai toutes les %g s'
                             % (self.cause, self.echecs, Reglages.reprise_panne))
            self.etat.modem = 'panne'
            self.etat.publie()
            self.arme('reprise', Reglages.reprise_panne, self.demarre_modem)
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
            if nom not in ('reprise', 'mm-reprise', 'urgence-attente', 'son-fil'):
                self.desarme(nom)

    def modem_perdu(self, pourquoi):
        if self.fd_ipc is None:
            return
        self.journal('modem perdu : %s' % pourquoi)
        self.ferme_canaux()
        self.etat.raz()
        self.cause = 'interne' if pourquoi.startswith('erreur interne') else 'perdu'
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
            self.rfs.evenement_carte = 0.0
            self.tiroir()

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
        ou qu'une inscription est en cours (2026-12-13), ni pendant un
        appel (0.6 : un appel d'urgence passe sans carte)."""
        if self.etat.sim != 'absent':
            self.journal('carte de nouveau presente (%s) : pas de redemarrage' % self.etat.sim)
            return
        if self.etat.pin == 'envoye' or self.etat.inscription() == 'searching' \
                or self.etat.appel != 'idle':
            # reporté, pas annulé : la carte est toujours absente
            self.journal('carte absente, mais inscription, code ou appel en cours : redemarrage reporte')
            self.arme('carte-changee', Reglages.attente_carte, self.carte_changee)
            return
        self.journal('tiroir de la carte : absente depuis %d s apres avoir ete prete, '
                     'nouveau demarrage du modem' % Reglages.attente_carte)
        self.redemarre_pour_la_carte()

    def redemarre_pour_la_carte(self):
        """Le modem seul, jamais le téléphone ; ce n'est pas un échec."""
        self.ferme_canaux()
        self.echecs = 0
        self.demarre_modem()

    def tiroir(self):
        """Le modem a ouvert son compteur du tiroir (simdetetct_count.dat).
        Avec une carte lue ou en cours de lecture : rien (il l'ouvre aussi
        en initialisant la carte). Sans carte (0x80), modem en ligne depuis
        Reglages.calme_tiroir : une carte vient peut-être d'être posée. On
        redemande l'état de la carte et on attend Reglages.attente_carte ;
        si le modem la relit à chaud (05:01 autre que 0x80), Carte la prend
        comme au démarrage et rien n'est redémarré (étude du 2026-12-13,
        section 4, point 3 ; la mesure R4 dira lequel des deux arrive)."""
        if self.etat.sim != 'absent':
            self.journal('fichier de detection de la carte ouvert par le modem : rien fait')
            return
        if self.horloge() - self.en_ligne_a < Reglages.calme_tiroir:
            self.journal('fichier de detection de la carte ouvert a la mise en ligne : rien fait')
            return
        if 'tiroir' in self.minuteries or 'carte-changee' in self.minuteries:
            return
        if self.tiroirs >= Reglages.tiroir_max:
            self.journal('tiroir : deja %d redemarrages du modem sans carte vue : rien fait'
                         % self.tiroirs)
            return
        self.journal('tiroir : mouvement sans carte lue, etat de la carte redemande, attente de %d s'
                     % Reglages.attente_carte)
        self.envoie(*ipc.etat_pin())
        self.arme('tiroir', Reglages.attente_carte, self.tiroir_sans_carte)

    def tiroir_sans_carte(self):
        if self.etat.sim != 'absent':
            return
        if self.etat.appel != 'idle':
            self.journal('tiroir : appel en cours, redemarrage du modem reporte')
            self.arme('tiroir', Reglages.attente_carte, self.tiroir_sans_carte)
            return
        self.tiroirs += 1
        self.journal('tiroir : toujours pas de carte lue apres %d s, nouveau demarrage du modem '
                     '(%d sur %d)' % (Reglages.attente_carte, self.tiroirs, Reglages.tiroir_max))
        self.redemarre_pour_la_carte()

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
        for fd, (_, ecriture) in self.externes.items():
            p.register(fd, select.POLLIN | (select.POLLOUT if ecriture else 0))
            fds[fd] = 'externe'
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
            if fds[fd] == 'externe':
                self.mesures.compte('reveils_externes')
                lecture, ecriture = self.externes.get(fd, (None, None))
                if ecriture and ev & select.POLLOUT:
                    ecriture()
                if lecture and fd in self.externes and ev & ~select.POLLOUT:
                    lecture()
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
        # R3 : le premier démarrage sous la même garde que la boucle (une
        # erreur à nous ne tue jamais le démon, même là)
        try:
            ok = self.demarre_modem()
        except Exception as e:      # noqa: BLE001
            self.erreur(e)
            ok = False
        if not ok and 'reprise' not in self.minuteries:
            return 1
        while not self.arret:
            reste = None if fin is None else fin - self.horloge()
            if reste is not None and reste <= 0:
                break
            if not self.tour_garde(reste):
                break
        self.mesures.ecrit(force=True)
        return 0

    def tour_garde(self, attente_max=None):
        """Un tour ; 0.6 : une erreur à nous ne tue plus le démon. Elle est
        dite (type, fichier, ligne : jamais le message, qui peut porter une
        donnée du modem), et vaut un modem perdu : canaux fermés, services
        remis à zéro, reprise espacée, puis panne."""
        try:
            return self.tour(attente_max)
        except Exception as e:      # noqa: BLE001
            self.erreur(e)
            return True

    def erreur(self, e):
        texte = erreur_interne(e)
        if self.fd_ipc is not None:
            self.modem_perdu(texte)
            return
        self.journal(texte)
        self.cause = 'interne'
        if 'reprise' not in self.minuteries:
            self.planifie_reprise()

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

    def carte_retiree(self):
        """La carte est partie, modem en marche (0.6, carte à chaud) : ce
        qui venait d'elle est oublié ; une autre peut arriver."""
        pass


class Carte(Service):
    """État de la carte (05:01, en réponse ou en notification) ; MCC et MNC
    lus dans la carte (6fad, 6f07) pour l'APN d'attache. Le code PIN vient
    seulement de la session, par le canal (CanalPin, Demon.recoit_pin) ;
    zmodemd n'en garde aucun et n'en envoie jamais de lui-même.

    0.6 (ligne 2.6, carte à chaud ; docs/etudes/etude-sim-a-chaud.md) : le
    démon reste en marche sans carte (sim=absent). À 0x80, tout ce qui
    venait de la carte est oublié (réseau de la carte, application, essais,
    et chez les autres services par carte_retiree). Tout état autre que
    0x80 reçu ensuite (réponse ou notification, samsung-ril sim.c l.201-259
    les traite de même) est une carte qui arrive : lue comme au démarrage,
    code PIN demandé par la page existante."""

    def __init__(self, d):
        super().__init__(d)
        self.lectures = 0      # numéro de la lecture en cours : une réponse d'avant est écartée

    def en_ligne(self):
        self.d.pose_urgences_carte({})
        self.aid = None
        self.isim = None       # (type du modem, AID) de l'application ISIM, pour le service Ims
        self.mnc = None
        self.lecture = False
        self.etait_prete = False

    def retiree(self):
        d = self.d
        d.pose_urgences_carte({})
        self.aid = self.mnc = self.isim = None
        self.lecture = False
        self.lectures += 1
        d.etat.plmn_carte = None
        d.etat.essais = None
        d.etat.pin = ''
        for s in d.services:
            s.carte_retiree()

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
                if r[0] == 'absent':
                    self.retiree()
                elif avant == 'absent':
                    d.journal('carte arrivee, modem en marche : lue sans redemarrage')
            if r[0] not in ('absent', 'inconnu'):
                d.tiroirs = 0
                d.desarme('tiroir')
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
                if aid.startswith(ipc.AID_USIM) and self.aid is None:
                    self.aid = aid
                elif aid.startswith(ipc.AID_ISIM) and self.isim is None:
                    self.isim = (typ, aid)
            self._lit(0x6fad, 4, self._ad)

    def _apps_refusees(self, code):
        if code != ipc.GEN_OK and self.lecture:
            self._lit(0x6fad, 4, self._ad)

    def _io(self, cmd, fichier, p1, p2, p3, suite):
        aid = self.aid or ipc.AID_USIM
        k = self.lectures
        self.d.envoie(*ipc.lecture_sim(cmd, fichier, p1, p2, p3, aid),
                      sur_sim=lambda r: suite(r) if k == self.lectures else None)

    def _lit(self, fichier, n, suite):
        self._io(0xb0, fichier, 0, 0, n, suite)

    # --- 0.6 (ligne 2.5) : les numéros d'urgence de la carte, EF_ECC (6FB7)
    ECC_MAX = 16

    def lit_ecc(self):
        """GET RESPONSE, puis chaque enregistrement (USIM, linéaire fixe :
        TS 31.102 §4.2.21) ou le fichier entier (SIM, transparent : TS
        51.011 §10.3.27). Lecture seule ; au journal, le nombre de numéros
        seulement. Une carte illisible, vide ou fausse n'enlève rien : la
        liste fixe de zims_urgence reste toujours (est_urgence), et rien
        n'attend cette lecture pour composer."""
        def fcp(r):
            info = ipc.lit_fcp(bytes(r[2])) if r and r[0] in (0x90, 0x91) else None
            if info and 4 <= info[1] <= 255 and info[2]:
                return self._ecc(info[1], min(info[2], self.ECC_MAX), 1, {})
            if info and not info[1] and 3 <= info[0]:
                return self._io(0xb0, 0x6fb7, 0, 0, min(info[0], 15), self._ecc_sim)
            self.d.journal('carte : EF_ECC pas lu, numeros d urgence : la liste fixe')
        self._io(0xc0, 0x6fb7, 0, 0, 0, fcp)

    def _ecc_sim(self, r):
        lus = dict(ipc.lit_ecc_sim(bytes(r[2]))) if r and r[0] in (0x90, 0x91) else {}
        self.d.pose_urgences_carte(lus)
        self.d.journal('carte : EF_ECC (SIM), %d numero(s) d urgence en plus de la liste fixe' % len(lus))

    def _ecc(self, longueur, n, k, lus):
        if k > n:
            self.d.pose_urgences_carte(lus)
            self.d.journal('carte : EF_ECC, %d numero(s) d urgence en plus de la liste fixe' % len(lus))
            return

        def suite(r):
            if not r or r[0] not in (0x90, 0x91):
                return self._ecc(longueur, k - 1, k, lus)      # fin : ce qui est lu
            e = ipc.lit_ecc(bytes(r[2]))
            if e:
                lus[e[0]] = e[1]
            self._ecc(longueur, n, k + 1, lus)
        self._io(0xb2, 0x6fb7, k, 4, longueur, suite)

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
            if self.d.ims is not None:
                # l'IMSI ne sort pas d'ici : le service Ims en tire son
                # identité, en mémoire (zims_identite)
                self.d.ims.carte_lue(bytes(r[2]), self.mnc, self.isim)
        else:
            self.d.journal('carte : reseau de la carte pas lu')
        self.lit_ecc()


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

    def carte_retiree(self):
        # l'APN d'attache est celui de la carte : une autre aura les siens
        self.d.desarme('apn')
        self.en_ligne()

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
                # 0.6 : ce que la cellule annonce, au journal à chaque
                # changement (ce ne sont pas des identités ; relevé RB3)
                annonce = (r['volte'], r['urgence_ims'])
                if annonce != (d.etat.volte, d.etat.urgence_ims):
                    oui = {True: 'oui', False: 'non', None: '?'}
                    d.journal('cellule : volte=%s urgence_ims=%s' % (oui[r['volte']], oui[r['urgence_ims']]))
                d.etat.volte, d.etat.urgence_ims = annonce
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
    # Messages (shell 2) dit « non envoyé » après 900 s sans verdict, et la
    # personne peut alors renvoyer : un envoi qui partirait après ce délai
    # partirait deux fois. Revue du shell 15, vague 2 : un envoi n'est commencé
    # que si son verdict, au pire (centre, puis 60 s par partie), tombe avant
    # VERDICT_AVANT depuis sa demande ; sinon « failed » tout de suite, sans rien
    # envoyer. 840 s : une minute de marge sur les 900 s de Messages.
    VERDICT_AVANT = 840.0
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
        for mot in ('sms', 'smse', 'smsj'):
            d.commandes[mot] = (lambda m: lambda a: self.commande(m, a))(mot)
            d.ecartees[mot] = (lambda m: lambda a: self.refuse(a, m))(mot)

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
                self.j.ecrit('in\t%d\t%s\t%s\t%s\n' % (now, champ(r['numero']), echappe_sms(r['texte']),
                                                       type_sms(r)))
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
        self.j.ecrit('in\t%d\t%s\t%s\t%s\n' % (now, champ(r['numero']), echappe_sms(texte), type_sms(r)))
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
            manque = False
            for k in range(1, total + 1):
                try:
                    with open(os.path.join(dd, '%s.%d' % (b, k)), 'rb') as f:
                        textes.append(f.read().decode('utf-8', 'replace'))
                except OSError:
                    textes.append('[…]')
                    manque = True
            try:
                self.j.ecrit('in\t%d\t%s\t%s\t%s\n' % (now, champ(numero), echappe_sms(''.join(textes)),
                                                       'incomplet' if manque else 'texte'))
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
            self.j.ecrit('in\t%d\t?\t%s\tillisible\n' % (time.time(), '(SMS illisible, garde pour l examen)'))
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
        # Revue du shell 4 (lot 6) : coupés en OCTETS sur une frontière de
        # caractère, et tout caractère de contrôle remplacé dans les deux
        # champs (un expéditeur en lettres peut porter ESC ou un saut de
        # page). Suite 1, lot 3 : la ligne ENTIÈRE tient en 255 octets, saut
        # de ligne compris (16 + 40 + 1 + 197 + 1), donc aussi dans l'ancien
        # tampon de 256 octets de ztMETRO, sans 0403 : jamais la fin d'un SMS
        # lue comme une commande, quelle que soit l'image
        ligne = pour_le_shell(texte, 197)
        qui = pour_le_shell(numero, 40)
        try:
            self.d.etat.dire(('notify Messages|%s|%s\n' % (qui, ligne)).encode('utf-8'))
        except Exception:
            pass

    # --- envoi
    def commande(self, mot, args):
        """« sms NUMÉRO TEXTE », « smse NUMÉRO TEXTE-ÉCHAPPÉ », et depuis la
        0.6 (shell 21) « smsj JETON NUMÉRO TEXTE-ÉCHAPPÉ » : le verdict porte
        alors le jeton en cinquième champ, ce qui lie le verdict au message
        sans ambiguïté (deux envois au même numéro dans la même seconde)."""
        d = self.d
        jeton = ''
        if mot == 'smsj':
            if not args or not JETON_SMS.fullmatch(args[0]):
                d.journal('sms : smsj sans jeton lisible : rien envoye')
                return
            jeton, args = args[0], args[1:]
        numero = numero_sms(args[0]) if args else ''
        if not numero:
            d.journal('sms : envoi demande, numero illisible : rien envoye')
            return
        texte = ' '.join(args[1:])
        if mot in ('smse', 'smsj'):
            texte = desechappe_sms(texte)
        if len(self.file_envoi) >= self.FILE_MAX:
            return self.resultat(numero, False, 'file pleine', jeton=jeton)
        try:
            self.ref = (self.ref + 1) & 0xff
            tpdus = sms.submits(numero, texte, self.ref)
        except ValueError as x:
            return self.resultat(numero, False, 'texte ou numero refuse (%s)' % x, jeton=jeton)
        self.file_envoi.append((numero, tpdus, jeton, d.horloge()))
        self.suivant()

    def refuse(self, args, mot='sms'):
        """Ligne écartée (trop longue, mal formée) : jamais envoyée, refus
        rendu à Messages."""
        jeton = ''
        if mot == 'smsj':
            if not args or not JETON_SMS.fullmatch(args[0]):
                self.d.journal('sms : ligne smsj ecartee, jeton illisible : Messages le marquera non envoye')
                return
            jeton, args = args[0], args[1:]
        numero = numero_sms(args[0]) if args else ''
        if not numero:
            self.d.journal('sms : ligne ecartee, numero illisible : Messages le marquera non envoye au bout de 15 min')
            return
        self.resultat(numero, False, 'ligne ecartee', jeton=jeton)

    def suivant(self):
        d = self.d
        if self.en_cours or not self.file_envoi:
            return
        numero, tpdus, jeton, demande = self.file_envoi.pop(0)
        if d.fd_ipc is None or d.etat.sim != 'ready' or not d.etat.inscrit():
            self.resultat(numero, False, 'pas inscrit', jeton=jeton)
            return self.suivant()
        pire = (0 if self.centre is not None else self.ATTENTE_CENTRE) + self.ATTENTE_VERDICT * len(tpdus)
        if d.horloge() - demande + pire > self.VERDICT_AVANT:
            # trop attendu dans la file : il pourrait partir après que Messages l'a dit
            # non envoyé, et partir deux fois si la personne le renvoie
            self.resultat(numero, False, 'trop attendu dans la file (%d s), pas envoye'
                          % (d.horloge() - demande), jeton=jeton)
            return self.suivant()
        self.en_cours = [numero, list(tpdus), len(tpdus) > 1, len(tpdus), jeton]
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
        numero, reste, plusieurs, total, _ = self.en_cours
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
        numero, reste, _, total, jeton = self.en_cours
        self.en_cours = None
        self.attend_centre = False
        self.resultat(numero, ok, pourquoi, total, jeton)
        self.suivant()

    def resultat(self, numero, ok, pourquoi, total=0, jeton=''):
        d = self.d
        try:
            self.j.ecrit('out\t%d\t%s\t%s%s\n' % (time.time(), numero, 'ok' if ok else 'failed',
                                                    '\t' + jeton if jeton else ''))
            dit = ''
        except OSError as x:
            dit = ' ; resultat non ecrit (%s) : Messages dira non envoye au bout de 15 min' % (x.strerror or x)
        if ok:
            d.journal('sms : envoye (%d partie(s))%s' % (total, dit))
        else:
            d.journal('sms : non envoye (%s)%s' % (pourquoi, dit))

    def hors_ligne(self, pourquoi='modem perdu'):
        if self.en_cours:
            self.fin(False, pourquoi)
        while self.file_envoi:
            numero, _ = self.file_envoi.pop(0)
            self.resultat(numero, False, pourquoi)
        self.centre = None
        self.centre_demande = False
        self.d.desarme('sms-centre')

    def carte_retiree(self):
        # le centre de messagerie est lu à la carte : celui d'une autre carte
        # sera redemandé (tour) ; rien ne part sans carte
        self.hors_ligne('carte retiree')


def type_sms(r):
    """Cinquième champ d'une ligne « in » de SMS_LOG (demande du shell 2,
    lot 20 ; Messages le lit avant les phrases) : texte, donnees (un SMS
    binaire, 8 bits : « (message de N octets, pas du texte) »), illisible,
    incomplet (parties d'un jour rendues avec « […] »). zct ne lit que les
    quatre premiers champs d'une ligne « in » : rien ne change pour lui."""
    return 'donnees' if r.get('codage') == '8bits' else 'texte'


def sans_controle(t):
    """Tout caractère de contrôle (C0, DEL, C1) devient une espace."""
    return ''.join(' ' if c < ' ' or '\x7f' <= c <= '\x9f' else c for c in t)


def champ(t):
    """Un champ de SMS_LOG : sans tabulation, fin de ligne ni autre
    caractère de contrôle (un expéditeur en lettres, GSM 7 bits, peut porter
    ESC ou un saut de page ; revue du shell 4)."""
    return sans_controle(t) or '?'


def pour_le_shell(t, octets):
    """Un champ d'une ligne pour ztMETRO : sans contrôle, « | » changé en
    « / » (le séparateur), au plus `octets` octets d'UTF-8, jamais un
    caractère coupé."""
    b = sans_controle(t).replace('|', '/').encode('utf-8')[:octets]
    return b.decode('utf-8', 'ignore')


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
      durée depuis « connecté ».
    - Causes de fin (0.6, ligne 2.8) : l'octet de cause de 02:05 est lu
      dans ipc.CAUSES_DE_FIN (table du RIL de Samsung) : « busy » (0x06),
      « noanswer » (0x07, 0x08), « unassigned » (0x01), « rejected » (0x09)
      pour un appel parti d'ici ; « ended » pour une fin normale ; « drop »
      pour le reste. La cause et son sens sont au journal.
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
        d.commandes['airplane'] = self.commande_avion
        self.j = JournalSms(d)
        self.debut = None          # heure Unix du début de l'appel en cours
        self.decroche_h = None     # horloge du démon à la réponse
        self.sortant = False
        self.chemin = None         # modem, volte, modem-urgence : par où va l'appel en cours (0.6)
        self.volte_id = None       # son numéro dans zims_appel, par la VoLTE
        self.urgence = None        # zims_urgence.Decision d'un appel d'urgence (0.6)
        self.essai = 0             # numéro du dernier 02:01 : une réponse d'avant est écartée
        self.urgence_attente = None    # numéro d'urgence en attente du modem (R4)
        self.lache_urgence_a = None    # 02:03 de la commande d'urgence au délai (D2)
        self.urgence_refait = False    # l'appel ordinaire d'urgence déjà refait une fois (D2)
        self.historique_a_refaire = []     # lignes d'historique pas écrites (R6)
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
        if self.urgence_attente:
            # R4 : l'urgence part à la première inscription (message) ou au plus tard ici
            self.montre_attente()
            self.d.arme('urgence-depart', Reglages.urgence_apres_en_ligne, self._urgence_part)

    def hors_ligne(self):
        # R2 (revue du shell 14) : un appel en cours quand le modem se perd est
        # FINI ici (historique écrit avec sa durée, son rendu, call_result=drop),
        # jamais effacé sans trace par la remise à zéro de l'état
        if self.d.etat.appel != 'idle' and not self.urgence_attente:
            self.fin('drop', 'modem perdu')
        self.d.desarme('appel-liste')
        self.d.desarme('appel-sortant')
        self.d.desarme('appel-touche')
        self.d.desarme('urgence-refait')
        self.chemin = self.volte_id = self.urgence = None
        self.oublie()

    def tour(self, now):
        if self.historique_a_refaire:
            self.refait_historique()

    # --- l'état
    def change(self, appel, pourquoi):
        e = self.d.etat
        if appel != 'idle' and self.chemin is None:
            self.chemin = 'modem'
        if self.urgence is not None and appel in ('ringing', 'active') and not self.urgence.vivant:
            # ça sonne chez les secours, ou c'est connecté : plus de bascule
            self.urgence.vit()
            self.d.desarme('urgence')
            self.d.journal('appel d urgence : %s par %s' % ('sonne' if appel == 'ringing' else 'connecte',
                                                              self.chemin))
        e.chemin_appel = (self.chemin or '') if appel != 'idle' else ''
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
        self.d.oreille.suit()
        if self.d.mm is not None:
            try:
                self.d.mm.suit()
            except Exception as x:      # noqa: BLE001 ; jamais l'appel
                self.d.journal('casque : %s' % erreur_interne(x))

    def historique(self, numero):
        """La ligne de l'appel qui finit (jamais le numéro au journal)."""
        if self.debut is None:
            return
        debut, decroche, self.debut, self.decroche_h = self.debut, self.decroche_h, None, None
        if not numero:
            # 0.6 (shell 21) : un appel masqué a sa ligne, numéro vide ; zct le range
            self.d.journal('appel : numero masque, ligne sans numero')
        if self.sortant:
            typ = 'out'
        else:
            typ = 'in' if decroche is not None else 'missed'
        duree = int(max(0, self.d.horloge() - decroche)) if decroche is not None else 0
        # 0.6 (shell 21) : cinquième champ, comment l'appel a fini (mots de call_result)
        ligne = '%s\t%d\t%s\t%d\t%s\n' % (typ, debut, numero, duree, self.d.etat.resultat or 'ended')
        if self.historique_a_refaire:
            self.refait_historique()
        try:
            self.j.ecrit(ligne, self.d.journal_appels)
            self.d.journal('appel : historique, %s, %d s' % (typ, duree))
        except OSError as x:
            # R6 (revue du shell 14) : gardée en mémoire, réécrite au prochain réveil
            if len(self.historique_a_refaire) < 50:
                self.historique_a_refaire.append(ligne)
            self.d.journal('appel : historique non ecrit (%s) : garde, reessaye plus tard' % (x.strerror or x))

    def refait_historique(self):
        while self.historique_a_refaire:
            try:
                self.j.ecrit(self.historique_a_refaire[0], self.d.journal_appels)
            except OSError:
                return
            self.historique_a_refaire.pop(0)
            self.d.journal('appel : historique en retard ecrit')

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
        self.chemin = self.volte_id = self.urgence = None
        self.lache_urgence_a = None
        self.d.desarme('urgence')
        self.d.desarme('urgence-refait')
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
        if self.urgence_attente and c == ipc.NET_REGIST and 'urgence-depart' in self.d.minuteries:
            # R4 : le modem a donné une inscription (même « service limité ») : l'urgence part
            self.d.arme('urgence-depart', 0.0, self._urgence_part)
        if self.chemin == 'volte':
            # l'appel en cours ne passe pas par les appels du modem : sa
            # liste et ses états ne le concernent pas ; pas de second appel
            if c == ipc.CALL_INCOMING:
                self.d.journal('appel annonce par le modem pendant un appel VoLTE : pas servi (second appel)')
            return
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
                    if self.urgence is not None and self.chemin != 'volte' and self.urgence_suivant(
                            self.urgence.fin_sans_connexion(), 'plus dans la liste du modem'):
                        return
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
            # 0.6 (ligne 2.8) : la cause lue dans notre table ; « libere par
            # le modem, cause 0x.. » garde sa forme (releve R7)
            mot, texte = ipc.fin_d_appel(cause, self.sortant)
            if self.urgence is not None and self.urgence_suivant(
                    self.urgence.fin_sans_connexion(), texte):
                return
            self.fin(mot, 'libere par le modem, %s' % texte)

    # --- la session (tube de commande)
    def repondre(self, args):
        e = self.d.etat
        if self.d.fd_ipc is None:
            self.d.journal('answer : modem pas en ligne')
        elif e.appel != 'incoming':
            self.d.journal('answer : pas d appel entrant (%s)' % e.appel)
        elif self.repondu:
            self.d.journal('answer : deja demande')
        elif self.chemin == 'volte':
            # actif quand le réseau a pris notre réponse (appel_volte)
            self.repondu = self.volte_en_marche() and bool(self.d.ims.appels.decroche(self.volte_id))
            if not self.repondu:
                self.d.journal('answer : appel VoLTE pas decroche')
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
        if self.urgence_attente:
            # l'appel d'urgence qui attendait le modem est annulé par la personne
            self.urgence_attente = None
            self.d.desarme('urgence-attente')
            self.d.desarme('urgence-depart')
            e.appel, e.numero, e.chemin_appel, e.resultat = 'idle', '', '', 'ended'
            self.d.journal('appel d urgence en attente du modem : annule ici')
            return
        if self.d.fd_ipc is None:
            self.fin('ended', 'raccroche, modem pas en ligne')
            return
        if self.chemin == 'volte':
            ident = self.volte_id
            self.fin('ended', 'raccroche ici')
            if self.volte_en_marche():
                self.d.ims.appels.raccroche(ident)
            return
        self.lache('ended', 'raccroche ici')

    # --- la VoLTE (0.6, ligne 2.4 ; service Ims, zmodem_ims.py)
    def volte_en_marche(self):
        i = self.d.ims
        return i is not None and i.appels is not None

    def appel_volte(self, ident, mot, entrant, numero, resultat, vers_cs, code):
        """Un appel VoLTE a changé d'état (zims_appel, par ActionsAppels).
        `mot` : dialing, ringing, incoming, active, ou « fini » avec son
        `resultat` (les mots de call_result). Le numéro ne va que dans
        l'état, jamais au journal."""
        e = self.d.etat
        if self.chemin != 'volte' or ident != self.volte_id:
            if mot == 'incoming' and entrant:
                if e.appel != 'idle' or self.libere_a is not None:
                    self.d.journal('appel VoLTE entrant pendant un autre appel : refuse (second appel pas servi)')
                    # hors de l'appel en cours de zims_appel
                    self.d.arme('appel-volte-refus', 0.0,
                                lambda: self.volte_en_marche() and self.d.ims.appels.raccroche(ident))
                    return
                self.chemin, self.volte_id = 'volte', ident
                e.numero, e.resultat = numero_publiable(numero), ''
                self.repondu = False
                self.change('incoming', 'annonce par la VoLTE')
            return
        if mot == 'fini':
            if self.urgence is not None and not self.connecte and self.urgence_suivant(
                    self.urgence.echec('la VoLTE n a pas abouti'), str(code or '')):
                return
            if vers_cs and self.sortant and not self.connecte and self.d.fd_ipc is not None:
                # 380 ou un code de la liste de l'opérateur (zims_profil
                # bascule_cs), ou enregistrement perdu en composant
                self.d.journal('appel : la VoLTE renvoie vers le circuit classique (%s) : par le modem'
                               % (code or 'sans code'))
                self.chemin, self.volte_id = None, None
                self.par_modem(e.numero, 'renvoi de la VoLTE')
                return
            self.fin(resultat or 'drop', 'fin de l appel VoLTE (%s)' % (code or 'ici'))
            return
        if mot == 'active':
            self.connecte = True
        self.change(mot, 'VoLTE')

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
        # Revue du shell 14 (R1, R4, R7) : un numéro d'urgence est reconnu
        # AVANT tout ce qui pourrait le refuser, et passe avant tout
        urgence = zurg.est_urgence(numero, self.d.urgences_carte) if zurg is not None \
            else numero in NUMEROS_SECOURS
        if e.avion:
            if not urgence:
                self.d.journal('call : mode avion, radio coupee : rien envoye')
                e.resultat = 'drop' if e.appel == 'idle' else e.resultat
                return
            # D3 (revue du shell 21), comme Android : un numéro d'urgence
            # rallume la radio ; le mode avion reste levé ensuite
            self.radio(False, 'appel d urgence')
            if self.d.fd_ipc is not None and e.appel == 'idle' and self.libere_a is None:
                self.urgence_attente = numero
                e.resultat = ''
                self.montre_attente()
                self.d.journal('appel d urgence : radio rallumee, l appel part a la premiere inscription')
                self.d.arme('urgence-depart', Reglages.urgence_apres_avion, self._urgence_part)
                self.d.arme('urgence-attente', Reglages.urgence_attente_modem, self._urgence_abandon)
                return
        if self.d.fd_ipc is None:
            if urgence:
                return self.urgence_sans_modem(numero)
            self.d.journal('call : modem pas en ligne')
            e.resultat = 'drop' if e.appel == 'idle' else e.resultat
            return
        if e.appel != 'idle':
            if not urgence:
                self.d.journal('call : deja un appel (%s)' % e.appel)
                return
            # R7 : un appel qui sonne ou en cours est lâché, l'urgence part
            self.d.journal('appel d urgence : l appel en cours (%s) est lache d abord' % e.appel)
            self.raccrocher([])
        if self.libere_a is not None:
            if not urgence:
                # le modem n'a pas encore lâché l'appel d'avant : un second
                # appel serait mêlé au premier dans la liste
                self.d.journal('call : appel precedent pas encore lache par le modem : rien envoye')
                e.resultat = 'drop'
                return
            # R1 : on n'attend pas que le modem ait lâché l'appel d'avant
            # (jusqu'à Reglages.abandon_liberation) : 02:03 encore une fois,
            # puis l'urgence ; le modem sait libérer et prendre une urgence
            self.d.journal('appel d urgence : appel precedent pas encore lache : 02:03 de nouveau, puis l urgence')
            self.d.envoie(*ipc.raccroche())
            self.libere_a = None
            self.d.desarme('appel-liste')
        e.numero, e.resultat = numero, ''
        self.repondu = False
        self.vides = 0
        if urgence and zurg is None:
            self.d.journal('appel d urgence : regle des urgences absente (%s) : appel ordinaire du modem'
                           % MANQUE_URGENCES)
        elif urgence:
            self.urgence_demarre(numero)
            return
        # 0.6 : le chemin. Par la VoLTE quand le service Ims est enregistré
        # (un numéro seulement : un code avec * ou # va au modem) ; sinon,
        # ou si la VoLTE ne peut pas, par le modem comme en 0.5.3.
        if self.d.ims is not None and self.d.ims.pret() and corps.isdigit():
            ident = self.d.ims.appels.compose(numero)
            if ident is not None:
                self.chemin, self.volte_id = 'volte', ident
                self.change('dialing', 'appel demande ici, par la VoLTE')
                return
            self.d.journal('call : VoLTE impossible, par le modem')
        self.par_modem(numero, 'appel demande ici')

    def par_modem(self, numero, pourquoi, msg=None):
        self.chemin = 'modem' if msg is None else 'modem-urgence'
        self.change('dialing', pourquoi)
        self.essai += 1
        k = self.essai
        self.compose = self.d.envoie(*(msg or ipc.appel_sortant(numero)),
                                     sur_reponse=lambda c: self._compose(c) if k == self.essai else None)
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
            if self.urgence is not None and self.chemin == 'modem' and not self.urgence_refait \
                    and self.lache_urgence_a is not None \
                    and self.d.horloge() - self.lache_urgence_a < Reglages.urgence_refait_apres_lache:
                # D2 : le modem lâchait encore la commande d'urgence ; dernier
                # chemin, refait une fois au lieu de finir en « drop »
                self.urgence_refait = True
                numero = self.d.etat.numero
                self.d.journal('appel d urgence : appel ordinaire refuse pendant la liberation : refait dans %g s'
                               % Reglages.urgence_refait_delai)
                self.d.arme('urgence-refait', Reglages.urgence_refait_delai,
                            lambda: self.urgence is not None and self.d.etat.appel == 'dialing'
                            and self.par_modem(numero, 'urgence, appel ordinaire refait'))
                return
            if self.urgence is not None and self.urgence_suivant(
                    self.urgence.refus_modem(), 'refus 0x%04x' % code):
                return
            self.fin('drop', 'appel refuse')
            return
        self.releve()

    # --- appels d'urgence (0.6, ligne 2.5 ; règle de x13alx, zims_urgence)
    def urgence_sans_modem(self, numero):
        """R4 (revue du shell 14) : un numéro d'urgence alors que le modem
        redémarre ou est en panne. Le redémarrage part tout de suite (au lieu
        d'attendre 5 à 300 s), et l'appel part dès que le modem est en ligne
        et a donné son inscription (Reglages.urgence_apres_en_ligne au plus) ;
        au bout de Reglages.urgence_attente_modem sans modem : abandon, dit."""
        d = self.d
        self.urgence_attente = numero
        d.etat.resultat = ''
        self.montre_attente()
        d.journal('appel d urgence : modem pas en ligne : redemarrage tout de suite, '
                  'l appel part des qu il est en ligne')
        # R4-bis (suivi du shell 14) : relancé dans tous les cas, même si
        # aucune reprise n'était armée
        d.arme('reprise', 0.0, d.demarre_modem)
        d.arme('urgence-attente', Reglages.urgence_attente_modem, self._urgence_abandon)

    # --- le mode avion (D3, revue du shell 21)
    def commande_avion(self, args):
        """« airplane on|off » (le bouton du shell, Q_AIRPLANE) : radio basse
        (PWR_PHONE_STATE LPM, 0x0001) ou normale (0x0202), libsamsung-ipc
        pwr.h l.43-44. Gardé d'un redémarrage du modem à l'autre (ouverture),
        pas d'un redémarrage du démon : au démarrage du téléphone la radio
        est allumée (prudent : joignable). Refusé pendant un appel
        d'urgence ; un numéro d'urgence le lève (appeler)."""
        mot = args[0] if len(args) == 1 else ''
        if mot not in ('on', 'off'):
            self.d.journal('airplane : on ou off attendu')
            return
        if mot == 'on' and (self.urgence is not None or self.urgence_attente):
            self.d.journal('airplane on : refuse pendant un appel d urgence')
            return
        self.radio(mot == 'on', 'demande de la session')

    def radio(self, avion, pourquoi):
        e = self.d.etat
        if e.avion == avion:
            return
        e.avion = avion
        self.d.journal('mode avion %s (%s)' % ('pose, radio basse' if avion else 'leve, radio normale', pourquoi))
        if self.d.fd_ipc is not None:
            self.d.envoie(*(ipc.radio_basse() if avion else ipc.radio_normale()),
                          sur_reponse=lambda c: c == ipc.GEN_OK or self.d.journal(
                              'mode avion : le modem refuse l etat de la radio : 0x%04x' % c))

    @property
    def urgence_attente(self):
        """Le numéro d'urgence qui attend le modem (R4), ou None. Tenu par
        l'état (Etat.attente_urgence) : sa remise à zéro le remontre (D1)."""
        return self.d.etat.attente_urgence or None

    @urgence_attente.setter
    def urgence_attente(self, numero):
        self.d.etat.attente_urgence = numero or ''

    def montre_attente(self):
        """R4-bis : pendant l'attente, l'écran montre l'appel d'urgence en
        cours (call=dialing, call_path=modem-urgence), pas « rien ». Reposé
        après chaque remise à zéro de l'état (démarrage du modem)."""
        e = self.d.etat
        if self.urgence_attente:
            e.appel, e.numero, e.chemin_appel = 'dialing', self.urgence_attente, 'modem-urgence'

    def _urgence_part(self):
        numero, self.urgence_attente = self.urgence_attente, None
        self.d.desarme('urgence-attente')
        self.d.desarme('urgence-depart')
        if numero:
            self.d.journal('appel d urgence : modem en ligne, l appel part')
            # l'attente montrée (montre_attente) n'est pas un appel : l'état
            # repart de « idle », l'appel suit le chemin normal des urgences
            e = self.d.etat
            e.appel, e.numero, e.chemin_appel = 'idle', '', ''
            self.appeler([numero])

    def _urgence_abandon(self):
        if self.urgence_attente:
            self.urgence_attente = None
            self.d.desarme('urgence-depart')
            e = self.d.etat
            e.appel, e.numero, e.chemin_appel = 'idle', '', ''
            e.resultat = 'drop'
            self.d.journal('appel d urgence : modem toujours pas en ligne apres %g s : abandon'
                           % Reglages.urgence_attente_modem)

    def urgence_demarre(self, numero):
        """La commande d'urgence du modem d'abord (02:01 de type 00 07, forme du RIL du S10, jamais
        essayée : règle de x13alx), puis, si elle échoue, la VoLTE (si
        enregistré), puis l'appel ordinaire par le modem. Accepté dans tous
        les états de la carte et de l'inscription : c'est le modem qui sait
        s'accrocher en service limité. Ni le numéro ni la catégorie au
        journal."""
        volte = self.d.ims is not None and self.d.ims.pret()
        self.urgence = zurg.Decision(volte)
        cat = zurg.categorie(numero, self.d.urgences_carte)
        self.d.journal('appel d urgence : par la commande d urgence du modem%s'
                       % (', repli VoLTE puis modem' if volte else ', repli modem'))
        self.par_modem(numero, 'appel d urgence demande ici', ipc.appel_d_urgence(numero, cat))
        if self.urgence is not None:
            self.d.arme('urgence', zurg.DELAI_CHEMIN_MODEM, self._urgence_delai)

    def _urgence_delai(self):
        u = self.urgence
        if u is None:
            return
        volte, ident = self.chemin == 'volte', self.volte_id
        p = u.delai()
        if not p:
            return
        if volte:
            # l'appel VoLTE muet est abandonné ; sa fin ne doit pas
            # relancer la chaîne : il n'est plus l'appel suivi
            self.volte_id = None
            if self.volte_en_marche() and ident is not None:
                self.d.ims.appels.raccroche(ident)
            self.urgence_suivant(p, 'repli VoLTE')
            return
        # le modem garde peut-être la demande : elle est lâchée d'abord. D2
        # (revue du shell 21) : l'appel ordinaire part tout de suite (pas
        # d'attente ajoutée) ; s'il est refusé pendant que le modem libère
        # encore la commande d'urgence, il est refait une fois (_compose)
        self.d.journal('appel d urgence : commande d urgence lachee (02:03) ; appel ordinaire tout de suite, '
                       'refait une fois s il est refuse pendant la liberation')
        self.d.envoie(*ipc.raccroche())
        self.lache_urgence_a, self.urgence_refait = self.d.horloge(), False
        self.urgence_suivant(p, 'commande d urgence')

    def urgence_suivant(self, pourquoi, detail=''):
        """Le chemin en cours n'a pas abouti (`pourquoi` non None, donné par
        la Decision) : le suivant, tout de suite. -> True si l'appel continue
        par un autre chemin, ou s'il est fini faute de chemin."""
        u = self.urgence
        if pourquoi is None or u is None:
            return False
        e = self.d.etat
        numero = e.numero
        self.d.desarme('urgence')
        self.d.desarme('appel-sortant')
        self.compose = None
        self.connecte = self.repondu = False
        self.vides = 0
        self.volte_id = None
        if u.chemin == zurg.VOLTE and not (self.d.ims is not None and self.d.ims.pret()):
            u.volte_impossible()
        self.d.journal('appel d urgence : %s%s ; %s' % (pourquoi, ' (%s)' % detail if detail else '',
                       'essai par %s' % u.chemin if u.chemin else 'plus de chemin'))
        if u.chemin == zurg.VOLTE:
            ident = self.d.ims.appels.compose(numero)
            if ident is not None:
                self.chemin, self.volte_id = 'volte', ident
                self.change('dialing', 'urgence, appel VoLTE ordinaire')
                self.d.arme('urgence', zurg.DELAI_CHEMIN_MODEM, self._urgence_delai)
                return True
            u.volte_impossible()
            self.d.journal('appel d urgence : VoLTE impossible ; essai par %s' % (u.chemin or 'rien'))
        if u.chemin == zurg.MODEM:
            self.par_modem(numero, 'urgence, appel ordinaire par le modem')
            return True
        self.fin('drop', 'appel d urgence : aucun chemin n a abouti')
        return True

    def _sans_reponse(self):
        if self.compose is None or self.d.etat.appel not in ('dialing', 'ringing'):
            return
        self.compose = None
        self.d.journal('appel : pas de reponse du modem en %g s : abandonne' % Reglages.attente_appel_sortant)
        if self.urgence is not None and not self.urgence.vivant:
            self.d.envoie(*ipc.raccroche())
            if self.urgence_suivant(self.urgence.echec('pas de reponse du modem')):
                return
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
        if self.chemin == 'volte':
            if self.volte_en_marche():
                self.d.ims.appels.touche(self.volte_id, args[0])    # par le moteur de voix (16:04)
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


class Ouvrier:
    """Un fil à part pour les écritures qui peuvent durer (0.6, lot 8,
    demande S15-2 du shell 14 : `call=1` attend le graphe du son jusqu'à
    5 s). Le fil ne fait que la tâche (écrire un fichier, lancer un
    programme) ; la suite se fait dans la boucle du démon, réveillée par un
    tube (Demon.veille), jamais dans le fil."""

    def __init__(self, d):
        import queue
        import threading
        self.d = d
        self.taches = queue.Queue()
        self.faites = queue.Queue()
        self.r, self.w = os.pipe()
        os.set_blocking(self.r, False)
        self.fil = threading.Thread(target=self._tourne, name='zmodemd-son', daemon=True)
        self.fil.start()
        d.veille(self.r, self._reveil)

    def donne(self, tache, suite):
        self.taches.put((tache, suite))

    def _tourne(self):
        while True:
            tache, suite = self.taches.get()
            try:
                r = tache()
            except Exception as e:      # noqa: BLE001 ; rendu à la boucle
                r = e
            self.faites.put((suite, r))
            try:
                os.write(self.w, b'.')
            except OSError:
                pass

    def _reveil(self):
        try:
            os.read(self.r, 4096)
        except OSError:
            pass
        import queue
        while True:
            try:
                suite, r = self.faites.get_nowait()
            except queue.Empty:
                return
            suite(r)


class SonDAppel(Service):
    """Le son de l'appel. Ordre et valeurs de beyondx
    (ztoscorenetworkingd.c l.716-762) : le DSP d'abord (pour que le VSS soit
    prêt quand le modem s'en sert), puis l'horloge du son, le micro ouvert,
    le chemin, le volume. Le DSP, chez nous : les paramètres call_speaker
    puis call du pilote snd-zrn-abox-b1lte. Le son part dès que l'appel est
    actif (ou sort : dialing, ringing) ; il s'arrête à la fin de l'appel.
    Au démarrage du CP : ABOX_START_VSS par le paramètre ipc (« 1 0 0xa0 »).

    0.6, lot 8 (son des appels allumé par défaut, décision de x13alx ; contrat
    du shell 14, 06-s14-pret.md, demandes S15-1 à S15-4) :
    - S15-1 : RÉEL quand le pilote le dit, au début de chaque appel et à
      chaque mise en ligne du CP : call_libre vaut Y et call_voies vaut 1
      (c'est zson-b1lte qui les donne au démarrage, sauf coupure ou garde).
      Sinon simulation, comme avant : chaque étape au journal, rien envoyé.
      Reglages.son_d_appel = « simulation » force la simulation.
    - S15-2 : les écritures au pilote se font dans un fil à part (Ouvrier) ;
      les étapes suivantes attendent leur fin, la boucle du démon non.
    - S15-3 : en réel, ABOX_STOP_VSS (« 1 0 0xa1 ») quand le CP s'arrête,
      ABOX_RESET_VSS (« 1 0 0xa2 ») puis START à son redémarrage (Samsung
      abox_modem_notifier).
    - S15-4 : casque Bluetooth, si call_bt vaut 1 : « zson-bt-appel on »
      avant tout ; code 0 : call_speaker n'est pas écrit (il vaut 2) ; à la
      fin, « zson-bt-appel off » après call=0.
    Un échec du son ne fait jamais tomber l'appel ni le modem : il est dit,
    et la suite des étapes continue."""

    VSS_START, VSS_STOP, VSS_RESET = '1 0 0xa0', '1 0 0xa1', '1 0 0xa2'

    def __init__(self, d, abox=PARAMETRES_ABOX, zson_bt=ZSON_BT_APPEL):
        super().__init__(d)
        self.abox, self.zson_bt = abox, zson_bt
        self.simule = []           # (« ipc », trame), (« abox », paramètre, valeur), (« bt », mot)
        self.faites = []           # les mêmes, faites pour de bon
        self.en_marche = False
        self.haut_parleur = False
        self.coupe = False
        self.reel = False          # mode de l'appel en cours
        self.bt = False            # casque en service pour cet appel
        self.vss_vu = False        # START envoyé en réel depuis le lancement du démon
        self.file = []             # étapes en attente, dans l'ordre
        self.occupe = False        # une étape est au fil
        self.ouvrier = None
        d.commandes['speaker'] = self.commande_haut_parleur
        d.commandes['mute'] = self.commande_micro
        d.commandes['casque'] = self.commande_casque
        if Reglages.son_d_appel not in ('pilote', 'simulation'):
            d.journal('son d appel : « %s » refuse : le pilote decide (pilote) ou simulation'
                      % Reglages.son_d_appel)

    # --- le mode
    def parametre(self, nom):
        try:
            with open(os.path.join(self.abox, nom)) as f:
                return f.read().strip()
        except OSError:
            return None

    def pilote_dit_reel(self):
        return (Reglages.son_d_appel == 'pilote' and self.parametre('call_libre') == 'Y'
                and self.parametre('call_voies') == '1')

    # --- les étapes (simulation : comme avant, au journal seulement)
    def etape_ipc(self, msg):
        g, i, t, donnees = msg
        self.simule.append(('ipc', msg))
        self.d.journal('son d appel (simulation, rien envoye) : %02x:%02x %s %s'
                       % (g, i, ipc.TYPE_NOM.get(t, t), donnees.hex()))

    def etape_abox(self, parametre, valeur):
        self.simule.append(('abox', parametre, valeur))
        self.d.journal('son d appel (simulation, rien ecrit) : %s=%s dans %s'
                       % (parametre, valeur, self.abox))

    def ajoute(self, reel, *etapes):
        self.file.extend((reel,) + e for e in etapes)
        if not self.occupe:
            self._suivante()

    def _suivante(self):
        while self.file and not self.occupe:
            e = self.file.pop(0)
            reel, sorte = e[0], e[1]
            try:
                if not reel:
                    if sorte == 'ipc':
                        self.etape_ipc(e[2])
                    elif sorte == 'abox':
                        self.etape_abox(e[2], e[3])
                    continue
                if sorte == 'ipc':
                    self._envoie(e[2])
                elif sorte == 'abox':
                    if e[2] == 'call_speaker' and self.bt:
                        continue        # le casque : call_speaker vaut déjà 2
                    self._au_fil(e, lambda p=e[2], v=e[3]: self._ecrit(p, v), self._ecrit_fait)
                elif sorte == 'bt':
                    if e[2] == 'off' and not self.bt:
                        continue        # le casque n'a pas été pris : rien à rendre
                    # « rendre » : off après un on en échec ou coupé (R5-bis)
                    mot = 'off' if e[2] == 'rendre' else e[2]
                    self._au_fil(e, lambda m=mot: self._zson_bt(m), self._bt_fait)
            except Exception as x:      # noqa: BLE001 ; jamais l'appel ni le modem
                self.d.journal('son d appel : %s ; etape suivante' % erreur_interne(x))
                self.occupe = False

    def _au_fil(self, e, tache, fait):
        if self.ouvrier is None:
            self.ouvrier = Ouvrier(self.d)
        self.occupe = True
        self.generation = getattr(self, 'generation', 0) + 1
        g = self.generation
        # suite 1, lot 2 : un pilote qui ne répond plus (DSP figé, « Audio
        # Mode ») ne bloque pas la file du son pour toujours
        self.d.arme('son-fil', Reglages.son_fil_max, lambda: self._fil_bloque(e, g))
        self.ouvrier.donne(tache, lambda r, e=e: self._fin_au_fil(e, r, fait, g))

    def _fin_au_fil(self, e, r, fait, g=None):
        if g is not None and g != getattr(self, 'generation', 0):
            return              # une étape abandonnée qui finit enfin : déjà dite
        self.d.desarme('son-fil')
        self.occupe = False
        try:
            fait(e, r)
        except Exception as x:          # noqa: BLE001
            self.d.journal('son d appel : %s' % erreur_interne(x))
        self._suivante()

    def _fil_bloque(self, e, g):
        """L'étape au fil n'a pas fini en Reglages.son_fil_max : le pilote (ou
        le DSP) ne répond plus. Le fil est laissé à son écriture bloquée, un
        fil neuf prend la suite ; l'étape est dite non faite. L'appel et le
        modem continuent (cas 8 du shell 14 : DSP planté sur « Audio Mode »)."""
        if g != getattr(self, 'generation', 0) or not self.occupe:
            return
        self.generation += 1
        self.d.journal('son d appel : %s ne repond pas en %g s (pilote ou DSP) : etape abandonnee, la suite continue'
                       % ('='.join(str(x) for x in e[2:]), Reglages.son_fil_max))
        self.faites.append(('bloque',) + tuple(e[1:]))
        if self.ouvrier is not None:
            self.d.oublie(self.ouvrier.r)
            self.ouvrier = None
        self.occupe = False
        self._suivante()

    def _envoie(self, msg):
        g, i, t, donnees = msg
        self.faites.append(('ipc', msg))
        d = self.d
        r = d.envoie(g, i, t, donnees, sur_reponse=lambda c: c != ipc.GEN_OK and d.journal(
            'son d appel : %02x:%02x refuse par le modem (0x%04x) ; l appel continue' % (g, i, c)))
        if r is None:
            d.journal('son d appel : %02x:%02x non envoye (modem pas en ligne)' % (g, i))

    def _ecrit(self, parametre, valeur):
        # dans le fil : rien d'autre que l'écriture
        with open(os.path.join(self.abox, parametre), 'w') as f:
            f.write('%s\n' % valeur)

    def _ecrit_fait(self, e, r):
        self.faites.append(('abox', e[2], e[3]))
        if isinstance(r, Exception):
            self.d.journal('son d appel : %s=%s refuse par le pilote (%s) ; l appel continue'
                           % (e[2], e[3], getattr(r, 'strerror', None) or type(r).__name__))
        else:
            self.d.journal('son d appel : %s=%s' % (e[2], e[3]))

    def _zson_bt(self, mot):
        import subprocess
        p = subprocess.run([self.zson_bt, mot], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, close_fds=True,
                           # R5 (revue du shell 14) : « on » bloqué ne retient
                           # pas le son plus de 5 s (puis l'écouteur)
                           timeout=5 if mot == 'on' else 20)
        return p.returncode

    def _bt_fait(self, e, r):
        self.faites.append(('bt', e[2]))
        if e[2] in ('off', 'rendre'):
            self.bt = False
        if e[2] == 'on':
            self.bt = r == 0
            self.d.journal('son d appel : casque %s' % ('en service' if self.bt else
                           'pas pris (%s), ecouteur' % (r if not isinstance(r, Exception) else type(r).__name__)))
            if not self.bt:
                # R5-bis (suivi du shell 14) : un « on » en échec ou coupé a pu
                # changer le profil de la carte ou envoyer 0xfc6d : rendu tout
                # de suite, avant les étapes de l'écouteur
                self.file.insert(0, (True, 'bt', 'rendre'))
        elif isinstance(r, Exception) or r:
            self.d.journal('son d appel : zson-bt-appel off rend %s' % (r if not isinstance(r, Exception)
                                                                         else type(r).__name__))

    # --- le CP
    def en_ligne(self):
        self.en_marche = False
        if self.pilote_dit_reel():
            if self.vss_vu:
                self.ajoute(True, ('abox', 'ipc', self.VSS_RESET))
            self.vss_vu = True
            self.ajoute(True, ('abox', 'ipc', self.VSS_START))
        else:
            self.ajoute(False, ('abox', 'ipc', self.VSS_START))     # ABOX_START_VSS : le CP est en ligne

    def hors_ligne(self):
        self.suit('idle')
        if self.vss_vu and self.pilote_dit_reel():
            self.ajoute(True, ('abox', 'ipc', self.VSS_STOP))

    # --- l'appel
    def suit(self, appel):
        if appel in ('active', 'dialing', 'ringing') and not self.en_marche:
            self.en_marche = True
            self.coupe = False
            self.reel = self.pilote_dit_reel()
            self.bt = False
            r = self.reel
            if r and self.parametre('call_bt') == '1':
                self.ajoute(True, ('bt', 'on'))
            self.ajoute(r, ('abox', 'call_speaker', int(self.haut_parleur)), ('abox', 'call', 1),
                        ('ipc', ipc.horloge_son(True)), ('ipc', ipc.micro_coupe(False)),
                        ('ipc', ipc.chemin_son(self.haut_parleur)),
                        ('ipc', ipc.volume_son(self.haut_parleur, Reglages.volume_appel)))
        elif appel in ('idle', 'incoming') and self.en_marche:
            self.en_marche = False
            r = self.reel
            self.ajoute(r, ('ipc', ipc.horloge_son(False)), ('abox', 'call', 0))
            if r:
                # décidé quand l'étape vient (le « on » peut être encore en file) :
                # le casque pris est toujours rendu, après call=0
                self.ajoute(True, ('bt', 'off'))
            self.haut_parleur = False

    def commande_casque(self, args):
        """« casque on|off » (suite 1, lot 2 ; S15-4 complété du shell 14) :
        pendant un appel, un casque relié en HFP (zbt, shell 16) ou choisi
        par l'utilisateur (Téléphone) -> zson-bt-appel on ; le casque perdu
        ou l'écouteur choisi -> off (zson-bt-appel remet lui-même
        call_speaker=0). Seulement en réel avec call_bt=1 ; sinon dit."""
        if args not in (['on'], ['off']):
            self.d.journal('casque : on ou off')
            return
        if not self.en_marche or not self.reel or self.parametre('call_bt') != '1':
            self.d.journal('casque : pas d appel au son reel avec call_bt : rien')
            return
        if args == ['on']:
            self.ajoute(True, ('bt', 'on'))
        else:
            self.ajoute(True, ('bt', 'off'))
            self.haut_parleur = False

    def commande_haut_parleur(self, args):
        if args not in (['on'], ['off']):
            self.d.journal('speaker : on ou off')
            return
        hp = args == ['on']
        if hp == self.haut_parleur:
            return
        self.haut_parleur = hp
        self.d.oreille.suit()
        if self.en_marche:
            if self.bt:
                self.d.journal('speaker : casque en service, rien change au son')
                return
            self.ajoute(self.reel, ('abox', 'call_speaker', int(hp)), ('ipc', ipc.chemin_son(hp)),
                        ('ipc', ipc.volume_son(hp, Reglages.volume_appel)))

    def commande_micro(self, args):
        if args not in (['on'], ['off']):
            self.d.journal('mute : on ou off')
            return
        coupe = args == ['on']
        if not self.en_marche or coupe == self.coupe:
            return
        self.coupe = coupe
        self.ajoute(self.reel, ('ipc', ipc.micro_coupe(coupe)))


class Oreille(Service):
    """La proximité pendant les appels (0.6, lot 7). Contrat du shell 16
    (docs/versions/06-s16-proximite-appels.md § 4), ordre et délais de
    beyondx (zcell.py l.975-1060) : un seul propriétaire de la puce, le
    pilote du tactile du noyau ; ici, seulement ses attributs.

    - Quand : appel sortant qui compose ou sonne chez l'autre, ou appel
      décroché, au combiné seulement (pas en haut-parleur ; jamais pendant
      qu'un appel entrant sonne). Le casque (Bluetooth) n'est pas encore
      connu de zmodemd : à brancher quand il le sera.
    - Allumer : ear_detect=1. Absent (BOOT sans OREILLE=1) ou refusé : rien
      de plus, dit une fois au journal, l'appel continue.
    - Lire le périphérique « s6sy761 ear » (EV_SW, SW_FRONT_PROXIMITY), dans
      la même attente que le modem : aucun réveil périodique.
    - Près : « prox near » à ztMETRO, puis ear_lowpower=1 150 ms après.
    - Loin : cru s'il tient 0,8 s et pas avant 4 s de basse consommation ;
      alors ear_lowpower=0, puis « prox far ».
    - Fin d'appel, haut-parleur, modem perdu : « prox far » si l'écran
      était éteint par nous, puis ear_detect=0.
    Une erreur ici ne touche jamais l'appel ni le modem : elle est dite, et
    la proximité s'arrête pour cet appel."""

    EV_SW, SW_FRONT_PROXIMITY = 0x05, 0x0b
    EVENEMENT = struct.Struct('llHHi')          # struct input_event, 64 bits

    def __init__(self, d, sysfs=OREILLE_SYS, entrees=ENTREES, dev=DEV_INPUT):
        super().__init__(d)
        self.sysfs, self.entrees, self.dev = sysfs, entrees, dev
        self.absente_dite = False
        self.raz()

    def raz(self):
        self.allumee = False       # ear_detect=1 écrit pour cet appel
        self.fd = None
        self.pres = False          # dernier état lu
        self.eteint = False        # « prox near » dit, écran éteint par nous
        self.basse = None          # horloge de l'entrée en basse consommation
        self.panne = False         # erreur pendant cet appel : plus rien jusqu'à la fin
        self.reste = b''

    def voulue(self):
        e = self.d.etat
        return e.appel in ('dialing', 'ringing', 'active') and not self.d.son.haut_parleur and not self.panne

    def suit(self):
        try:
            if self.voulue():
                if not self.allumee:
                    self.allume()
            elif self.allumee:
                self.eteint_tout()
            elif self.d.etat.appel == 'idle':
                self.panne = False
        except Exception as e:      # noqa: BLE001 ; jamais l'appel ni le modem
            self.erreur(e)

    def erreur(self, e):
        self.d.journal('proximite : %s ; arretee pour cet appel' % erreur_interne(e))
        self.panne = True
        try:
            self.eteint_tout()
        except Exception:           # noqa: BLE001
            self.fermer()

    def ecrit(self, nom, valeur):
        p = os.path.join(self.sysfs, nom)
        with open(p, 'w') as f:
            f.write(valeur + '\n')

    def peripherique(self):
        """/dev/input/eventN du périphérique « s6sy761 ear », ou None."""
        with open(self.entrees) as f:
            blocs = f.read().split('\n\n')
        for b in blocs:
            if 'N: Name="s6sy761 ear"' in b:
                for l in b.splitlines():
                    if l.startswith('H: Handlers='):
                        for h in l.split('=', 1)[1].split():
                            if h.startswith('event') and h[5:].isdigit():
                                return os.path.join(self.dev, h)
        return None

    def allume(self):
        if not os.path.exists(os.path.join(self.sysfs, 'ear_detect')):
            if not self.absente_dite:
                self.absente_dite = True
                self.d.journal('proximite : pas de detection d oreille (BOOT sans OREILLE=1) : rien')
            self.panne = True      # rien jusqu'à la fin de cet appel
            return
        try:
            chemin = self.peripherique()
            if chemin is None:
                raise OSError(errno.ENOENT, 'peripherique s6sy761 ear absent')
            self.ecrit('ear_detect', '1')
            self.fd = os.open(chemin, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
        except OSError as e:
            self.d.journal('proximite : detection d oreille refusee (%s) : rien' % (e.strerror or e))
            self.panne = True
            self.fermer()
            try:
                self.ecrit('ear_detect', '0')
            except OSError:
                pass
            return
        self.allumee = True
        self.d.veille(self.fd, self.lit)
        self.d.journal('proximite : detection d oreille allumee')

    def lit(self):
        try:
            while self.fd is not None:
                try:
                    b = os.read(self.fd, self.EVENEMENT.size * 16)
                except BlockingIOError:
                    return
                if not b:
                    return
                self.reste += b
                while len(self.reste) >= self.EVENEMENT.size:
                    _, _, typ, code, val = self.EVENEMENT.unpack_from(self.reste)
                    self.reste = self.reste[self.EVENEMENT.size:]
                    if typ == self.EV_SW and code == self.SW_FRONT_PROXIMITY:
                        self.change(bool(val))
        except Exception as e:      # noqa: BLE001
            self.erreur(e)

    def change(self, pres):
        self.pres = pres
        d = self.d
        if pres:
            d.desarme('oreille-loin')
            if not self.eteint:
                self.eteint = True
                d.etat.dire(b'prox near\n')
                d.arme('oreille-basse', Reglages.oreille_basse_conso, self._basse)
        elif self.eteint:
            attente = Reglages.oreille_loin_tenu
            if self.basse is not None:
                attente = max(attente, self.basse + Reglages.oreille_loin_stable - d.horloge())
            d.arme('oreille-loin', attente, self._loin)

    def _protege(f):
        def g(self):
            try:
                f(self)
            except Exception as e:      # noqa: BLE001
                self.erreur(e)
        return g

    @_protege
    def _basse(self):
        if self.allumee and self.eteint and self.pres:
            self.ecrit('ear_lowpower', '1')
            self.basse = self.d.horloge()

    @_protege
    def _loin(self):
        if not self.allumee or self.pres or not self.eteint:
            return
        if self.basse is not None:
            self.ecrit('ear_lowpower', '0')
            self.basse = None
        self.eteint = False
        self.d.etat.dire(b'prox far\n')

    def eteint_tout(self):
        d = self.d
        d.desarme('oreille-basse')
        d.desarme('oreille-loin')
        if self.eteint:
            d.etat.dire(b'prox far\n')
        allumee = self.allumee
        self.fermer()
        panne = self.panne
        self.raz()
        self.panne = panne and d.etat.appel != 'idle'
        if allumee:
            # le pilote quitte la basse consommation de lui-même
            self.ecrit('ear_detect', '0')
            d.journal('proximite : detection d oreille eteinte')

    def fermer(self):
        if self.fd is not None:
            self.d.oublie(self.fd)
            try:
                os.close(self.fd)
            except OSError:
                pass
            self.fd = None

    def hors_ligne(self):
        try:
            if self.allumee:
                self.eteint_tout()
        except Exception as e:      # noqa: BLE001
            self.d.journal('proximite : %s' % erreur_interne(e))
            self.fermer()
        self.raz()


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

    def __init__(self, journal=journal_stdout, routes='/proc/net/route', sys='/sys/class/net'):
        self.journal, self.routes, self.sys = journal, routes, sys

    def compteurs(self, ifn):
        """(octets reçus, octets émis) de l'interface depuis le chargement
        du module du modem, ou None."""
        try:
            v = []
            for nom in ('rx_bytes', 'tx_bytes'):
                with open(os.path.join(self.sys, ifn, 'statistics', nom)) as f:
                    v.append(int(f.read()))
            return tuple(v)
        except (OSError, ValueError):
            return None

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

    def monte(self, ifn, ip, mtu, ipv6_id=None):
        """zcell.py data_up l.767-792 : lien, MTU si 576 à 1500, adresse /32,
        route par défaut de métrique 700.

        Contexte IPv4 seul (ipv6_id None) : IPv6 coupé sur le lien avant de
        le lever, pour qu'aucun paquet IPv6 n'y parte (sollicitation de
        routeur), comme beyondx ztoscorenetworkingd.c data_route l.1072-1080.

        Double pile (0.6, ligne 2.3) : le modem a donné un identifiant
        d'interface. IPv6 est laissé en marche sur le lien, les annonces de
        routeur acceptées (accept_ra=1, valable tant que forwarding=0 ; le
        partage de connexion demandera 2), la route par défaut que l'annonce
        pose prise à la métrique 700 (ra_defrtr_metric, ip-sysctl.rst), et
        l'adresse de lien locale fe80::<identifiant>/64 posée à la main : le
        noyau envoie alors la sollicitation de routeur et fait l'adresse
        globale du préfixe annoncé et du même identifiant (addrconf.c,
        ipv6_inherit_eui64), comme shannond data.cc l.78-82. ip None : le
        réseau n'a donné que l'IPv6."""
        c = 'net.ipv6.conf.%s.' % ifn
        if ipv6_id is None:
            self._x('sysctl', '-qw', c + 'disable_ipv6=1')   # sans lui, IPv4 marche
            ok = True
        else:
            ok = self._x('sysctl', '-qw', c + 'accept_ra=1', c + 'accept_ra_defrtr=1',
                         c + 'ra_defrtr_metric=%d' % self.METRIQUE, c + 'disable_ipv6=0')
        ok = self._x('ip', 'link', 'set', ifn, 'up') and ok
        if 576 <= mtu <= 1500:
            ok = self._x('ip', 'link', 'set', ifn, 'mtu', str(mtu)) and ok
        if ip is not None:
            ok = self._x('ip', 'addr', 'replace', ip + '/32', 'dev', ifn) and ok
            ok = self._x('ip', 'route', 'replace', 'default', 'dev', ifn,
                         'metric', str(self.METRIQUE)) and ok
        if ipv6_id is not None:
            ok = self._x('ip', '-6', 'addr', 'replace', ipc.lien_local(ipv6_id),
                         'dev', ifn, 'scope', 'link') and ok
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
        # état connu pour la fois suivante : rien en IPv6 tant qu'un contexte
        # en double pile ne l'a pas redemandé (monte)
        self._x('sysctl', '-qw', 'net.ipv6.conf.%s.disable_ipv6=1' % ifn, bruit=False)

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
    « data on », et coupure si le témoin apparaît pendant le service.

    0.6 (ligne 2.3) : double pile. Le type du contexte vient du réseau de la
    carte (TYPE_DE_CONTEXTE ; Free : IPv4v6) ou du second mot de <etat>/apn.
    Coupée à la naissance : sans le témoin donnees-ipv6.on (/var/lib/ztos ou
    /etc/ztos), le contexte reste IPv4, tel qu'en 0.5.3. Avec lui : 0d:01
    type 6 ; si le modem donne un identifiant d'interface IPv6, rmnet0 est
    monté en double pile (LiaisonIP.monte) et les DNS IPv6 vont à
    systemd-resolved avec les IPv4 ; s'il n'en donne pas, tout est comme en
    IPv4. Si le contexte IPv4v6 est refusé, ou échoue avant d'être en
    service, les essais suivants repartent en IPv4 jusqu'au prochain
    démarrage du modem (repli sur la forme prouvée).

    Compteur (0.6) : octets reçus et émis par rmnet0 pendant que les données
    sont en service, cumulés dans <etat>/compteur (rx, tx, depuis) et
    publiés (data_rx, data_tx). Relevé à chaque coupure, et au plus toutes
    les Reglages.releve_compteur quand le démon est réveillé de toute façon.
    « data zero » le remet à zéro."""

    CHOIX = 'donnees'   # dans etat_dir (/var/lib/zmodem, les données)
    COMPTEUR = 'compteur'
    TEMOIN_V6 = 'donnees-ipv6.on'
    TEMOIN_V6_OFF = 'donnees-ipv6.off'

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
        self.proto = ipc.PROTO_IPV4     # type du contexte en cours
        self.pile_refusee = False       # un contexte IPv4v6 a échoué : IPv4 jusqu'au redémarrage du modem
        self.total = [0, 0]             # compteur : octets reçus, émis
        self.depuis = int(time.time())
        self.dernier = None             # derniers compteurs lus de l'interface, en service
        self.compte_a = 0.0
        self.compteur_lu()
        d.commandes['data'] = self.commande
        d.commandes['apn'] = self.commande_apn
        self.publie_apn()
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

    # --- le compteur (0.6)
    def compteur_lu(self):
        try:
            with open(os.path.join(self.d.etat_dir, self.COMPTEUR)) as f:
                v = dict(l.split('=', 1) for l in f.read().splitlines() if '=' in l)
            self.total = [max(0, int(v['rx'])), max(0, int(v['tx']))]
            self.depuis = int(v['depuis'])
        except (OSError, ValueError, KeyError):
            pass
        self.d.etat.data_rx, self.d.etat.data_tx = self.total

    def compteur_garde(self):
        p = os.path.join(self.d.etat_dir, self.COMPTEUR)
        try:
            ecrit_texte(p, 'rx=%d\ntx=%d\ndepuis=%d\n' % (self.total[0], self.total[1], self.depuis), 0o600)
        except OSError as e:
            self.d.journal('donnees : compteur pas garde (%s)' % e.strerror)
        self.d.etat.data_rx, self.d.etat.data_tx = self.total

    def releve_compteur(self, force=False):
        now = self.d.horloge()
        if self.dernier is None or (not force and now - self.compte_a < Reglages.releve_compteur):
            return
        self.compte_a = now
        c = self.ip.compteurs(self.IFN)
        if c is None:
            return
        # un compteur qui recule : le module a été rechargé, on repart de lui
        ajout = [n - a if n >= a else n for n, a in zip(c, self.dernier)]
        self.dernier = c
        if any(ajout):
            self.total = [t + a for t, a in zip(self.total, ajout)]
            self.compteur_garde()

    # --- la session
    def double_pile_permise(self):
        """Coupée par donnees-ipv6.off (toujours, quand la bascule est faite) ;
        permise par donnees-ipv6.on, ou par défaut une fois la bascule faite."""
        def temoin(nom):
            return any(os.path.exists(os.path.join(dossier, nom)) for dossier in self.d.coupures)
        if DOUBLE_PILE_PAR_DEFAUT:
            return not temoin(self.TEMOIN_V6_OFF)
        return temoin(self.TEMOIN_V6)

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
        elif args == ['zero']:
            self.releve_compteur(force=True)
            self.total, self.depuis = [0, 0], int(time.time())
            self.compteur_garde()
            d.journal('donnees : compteur remis a zero')
        else:
            d.journal('donnees : argument inconnu, rien fait')

    # --- le point d'accès choisi par la personne (0.6, demande du shell 5)
    def publie_apn(self):
        self.d.etat.apn = apn_garde(self.d.etat_dir)[0] or ''

    def commande_apn(self, args):
        """« apn NOM [ipv4|ipv4v6] » : le point d'accès des données, gardé
        dans <etat>/apn (à zmodemd, 0600) ; « apn auto » l'oublie (retour à
        la table du réseau, puis « internet ») ; « apn » seul relit le
        fichier de Paramètres (FICHIER_PARAMETRES_APN), s'il existe. Les
        données en service ou en cours repartent avec lui. Nom, utilisateur
        et mot de passe : seul le nom est servi en 0.6 (les opérateurs de
        France n'en demandent pas) ; le mot de passe n'est jamais lu."""
        d = self.d
        if args == ['auto']:
            mots = None
        elif args:
            mots = args
        else:
            mots = apn_des_parametres(FICHIER_PARAMETRES_APN, d.journal)
            if mots is None:
                d.journal('apn : rien de lisible dans %s ; « apn NOM » attendu, rien change'
                          % FICHIER_PARAMETRES_APN)
                return
        if mots is not None:
            try:
                if len(mots) > 2 or (len(mots) == 2 and mots[1] not in MOTS_DE_TYPE):
                    raise ValueError('forme')
                ipc.apn_d_attache(mots[0])
            except (ValueError, UnicodeEncodeError):
                d.journal('apn : nom ou type invalide, rien change')
                return
        p = os.path.join(d.etat_dir, 'apn')
        try:
            if mots is None:
                try:
                    os.unlink(p)
                except FileNotFoundError:
                    pass
            else:
                ecrit_texte(p, ' '.join(mots) + '\n', 0o600)
        except OSError as e:
            d.journal('apn : pas garde (%s), rien change' % (e.strerror or e))
            return
        self.publie_apn()
        d.journal('apn : %s' % ('choix oublie, celui de la table du reseau' if mots is None
                                else 'garde, %s' % ' '.join(mots)))
        self.echecs = 0
        if self.etat != 'arret':
            self.coupe('nouvel apn')        # _arrete relance avec lui
        else:
            d.desarme('donnees')
            self.essaie()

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

    def type_voulu(self):
        t = type_de_contexte(self.d.etat_dir, self.d.etat.plmn_carte)
        if t == ipc.PROTO_IPV4V6 and (self.pile_refusee or not self.double_pile_permise()):
            return ipc.PROTO_IPV4
        return t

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
            self.proto = self.type_voulu()
            tr = ipc.contexte_pdp(self.CID, apn, self.proto)
        except ValueError:
            return self.echec('APN invalide')
        d.journal('donnees : contexte cid %d, apn %s, %s' % (self.CID, apn, ipc.NOM_PROTO[self.proto]))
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
        v4 = c['ip'] if c and c['ip'] != '0.0.0.0' else None
        id6 = c['ipv6_id'] if c and self.proto != ipc.PROTO_IPV4 else None
        if v4 is None and id6 is None:
            return self.echec('actif sans adresse')
        if not self.ip.monte(self.IFN, v4, c['mtu'], id6):
            d.envoie(*ipc.activation_pdp(self.CID, False))
            return self.echec('%s pas monte' % self.IFN)
        d.desarme('donnees')
        self.etat = 'actif'
        self.echecs = 0
        d.etat.data = True
        d.etat.data_v6 = id6 is not None
        d.mesures.compte('donnees_montees')
        self.dernier = self.ip.compteurs(self.IFN)
        self.compte_a = d.horloge()
        d.journal('donnees en service sur %s (%s%s, mtu %d, %d dns)'
                  % (self.IFN, 'adresse /32' if v4 else 'sans IPv4',
                     ', IPv6 : lien local pose, prefixe attendu du routeur' if id6 else
                     ', pas d IPv6 donnee par le reseau' if self.proto != ipc.PROTO_IPV4 else '',
                     c['mtu'], len(self.serveurs())))
        self.dns()

    def serveurs(self):
        c = self.config
        if not c:
            return []
        return c['dns'] + (c['dns6'] if self.d.etat.data_v6 else [])

    def dns(self):
        voulu = not self.ip.route_devant(self.IFN) and bool(self.serveurs())
        if voulu == self.dns_pose:
            return
        self.ip.dns(self.IFN, self.serveurs() if voulu else None)
        self.dns_pose = voulu
        self.d.journal('donnees : dns de l operateur %s' % (
            'poses sur ' + self.IFN if voulu else 'retires (une autre route par defaut passe devant)'))

    # --- arrêt
    def descend(self):
        self.releve_compteur(force=True)    # avant de baisser le lien
        self.dernier = None
        if self.d.etat.data or self.etat in ('activation', 'actif', 'arret_demande'):
            self.ip.descend(self.IFN)
        self.d.etat.data = False
        self.d.etat.data_v6 = False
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
        if self.proto != ipc.PROTO_IPV4 and self.etat in ('definition', 'activation') \
                and not self.pile_refusee:
            # la double pile n'a pas abouti : repli sur la forme prouvée
            self.pile_refusee = True
            d.journal('donnees : contexte %s pas abouti, IPv4 seul jusqu au prochain demarrage du modem'
                      % ipc.NOM_PROTO[self.proto])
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
        self.pile_refusee = False

    def carte_retiree(self):
        # le contexte est celui de la carte partie ; le choix de la session
        # reste, et vaudra pour la carte suivante (essaie, à son inscription)
        self.coupe('carte retiree')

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
            if self.etat == 'actif' and avant and (avant['ip'], avant['ipv6_id']) != (c['ip'], c['ipv6_id']):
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
        self.releve_compteur()


# écrit par Paramètres (ztsettings.c de beyondx, APN_FILE, apn_save), lignes
# « clé = valeur » : apn, user, password, auth ; lu par « apn » seul
FICHIER_PARAMETRES_APN = '/etc/ztoscorenetworking/apn'


def apn_des_parametres(chemin, journal):
    """-> [NOM] du fichier de Paramètres, ou None. Seuls « apn » et
    « auth » sont regardés ; le mot de passe n'est jamais lu ni dit."""
    try:
        with open(chemin, encoding='utf-8', errors='replace') as f:
            lignes = f.read(4096).splitlines()
    except OSError:
        return None
    v = {}
    for l in lignes:
        k, egal, x = l.partition('=')
        if egal and k.strip() in ('apn', 'auth'):
            v[k.strip()] = x.strip()
    if v.get('auth', 'none') not in ('', 'none'):
        journal('apn : authentification %s pas servie en 0.6, le nom seul est pris'
                % ('pap' if v['auth'] == 'pap' else 'chap' if v['auth'] == 'chap' else 'inconnue'))
    nom = v.get('apn', '')
    return [nom] if nom and len(nom.split()) == 1 else None


def apn_garde(etat_dir):
    """<etat>/apn : une ligne, « NOM » ou « NOM TYPE » (TYPE : ipv4 ou
    ipv4v6, 0.6). -> (nom ou None, type ou None) ; un fichier mal formé ne
    vaut rien."""
    try:
        with open(os.path.join(etat_dir, 'apn')) as f:
            mots = f.read().split()
        if not 1 <= len(mots) <= 2:
            return None, None
        ipc.apn_d_attache(mots[0])
        if len(mots) == 2 and mots[1] not in MOTS_DE_TYPE:
            return None, None
        return mots[0], MOTS_DE_TYPE[mots[1]] if len(mots) == 2 else None
    except (OSError, ValueError):
        return None, None


def type_de_contexte(etat_dir, plmn):
    """Le type du contexte des données : le second mot de <etat>/apn, sinon
    la table du réseau de la carte, sinon IPv4."""
    _, t = apn_garde(etat_dir)
    return t if t is not None else TYPE_DE_CONTEXTE.get(plmn, ipc.PROTO_IPV4)


def candidats_apn(etat_dir, plmn):
    """Ordre : <etat>/apn (choix gardé, une ligne), la table, « internet »."""
    out = []
    a, _ = apn_garde(etat_dir)
    if a:
        out.append(a)
    if plmn in APN_D_ATTACHE:
        out.append(APN_D_ATTACHE[plmn])
    out.append('internet')
    return [x for k, x in enumerate(out) if x not in out[:k]]


# --- commandes ---------------------------------------------------------------

def main(argv=None):
    ap = argparse.ArgumentParser(prog='zmodemd')
    ap.add_argument('commande', choices=('demon', 'verifie', 'copie-nv', 'mesures', 'panne'))
    ap.add_argument('cause', nargs='?', default='lanceur')
    ap.add_argument('--etat', default=ETAT)
    ap.add_argument('--run', default=RUN)
    ap.add_argument('--status', default=STATUS)
    # 0.6 : la VoLTE. « temoin » : selon volte.on ou volte.simulation dans
    # /var/lib/ztos ou /etc/ztos ; sans témoin, arret (comme la 0.5.3)
    ap.add_argument('--telephonie', choices=MODES_TELEPHONIE + ('temoin',), default='temoin')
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
    if a.commande == 'panne':
        # jamais par-dessus l'état d'un démon en marche (il tient le verrou)
        try:
            Proprietaire(a.run).verrou()
        except OSError as e:
            journal_stdout('panne : %s, etat laisse' % e.strerror)
            return 1
        return 0 if publie_panne(a.status, a.cause) else 1
    try:
        radio = znv.cherche_partition('radio', boot.TAILLE_RADIO)
        with open(radio, 'rb') as f:
            toc = boot.lit_toc(f.read(0x1000))
    except (OSError, boot.ErreurDemarrage) as e:
        journal_stdout('radio : %s' % e)
        if a.commande == 'demon':
            publie_panne(a.status, 'radio')
            return ARRET_FRANC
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
        journal_stdout(e.strerror or str(e))
        if prop.verrouille:
            # un autre programme tient le modem (jamais deux propriétaires) :
            # garde-fou, arrêt franc, cause publiée
            publie_panne(a.status, 'rival')
        # sinon un autre zmodemd tourne : l'état est le sien, on n'y touche pas
        return ARRET_FRANC
    tel = a.telephonie
    if tel == 'temoin':
        tel = mode_volte(('/var/lib/ztos', '/etc/ztos'))
    if tel != 'arret':
        journal_stdout('telephonie : VoLTE en mode %s' % tel)
    d = Demon(boot.Materiel(), radio, a.etat, a.run, a.status, telephonie=tel)
    signal.signal(signal.SIGTERM, lambda *x: setattr(d, 'arret', True))
    signal.signal(signal.SIGUSR1, lambda *x: d.mesures.ecrit(force=True))
    try:
        return d.tourne()
    finally:
        d.arrete()


if __name__ == '__main__':
    sys.exit(main())
