#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# ztOS beyond1lte : la sélection du réseau, par la socket de rild-lite
# (/dev/socket/zril). Contrat pour l'interface : docs/materiel/contrat-reseau.md.
#
#   zreseau.py etat            carte (MCC et MNC), mode de sélection, type
#                              préféré, réseau courant, inscription
#   zreseau.py liste           les réseaux visibles (peut durer 3 min)
#   zreseau.py auto            sélection automatique
#   zreseau.py manuel MCCMNC   sélection manuelle de ce réseau
#   zreseau.py type [N]        lit, ou règle, le type de réseau préféré
#   zreseau.py seance          l'essai de la séance 3 (modem.sh) : voir seance()
#   zreseau.py force [MCCMNC]  sans la liste des réseaux : type « tous », puis
#                              sélection manuelle du réseau de la carte (ou de
#                              MCCMNC), suivi 180 s ; sinon automatique, 60 s
#   zreseau.py service         la carte attendue ; un relevé ; 45 et 74 lus ;
#                              RADIO_POWER à 1 (23) ; type « tous » (73) ;
#                              sélection automatique (46) ; suivi 180 s
#   zreseau.py suivi           lectures seulement : réglages, puis l'inscription
#                              relevée 240 s, et le même verdict que « seance »
#   zreseau.py carte           lecture seule : GET_IMSI sous ses deux formes
#                              (raw0 11, raws 11 -), MCC et MNC seulement ;
#                              dernière ligne VERDICT-CARTE (voir carte())
# Chaque commande écrit ce qu'elle a lu dans le fichier d'état
# (/run/ztoscorenetworking/reseau, « clé=valeur ») et finit par une ligne
# « RESEAU ok » ou « RESEAU erreur » (code de sortie 0 ou 1).
#
# Demandes de la RIL (ril.h, version 15, celle que libsec-ril annonce), par les
# commandes de rild-lite (raw0 : sans donnée ; rawi : tableau d'int ; rawz : une
# chaîne) :
#   11  GET_IMSI                          réponse : une chaîne. On n'en garde
#                                         que les 5 premiers chiffres (MCC, MNC).
#   38  GET_IMEI                          réponse : une chaîne. Rien n'en est
#                                         gardé : seulement « valide » (15
#                                         chiffres, pas tous égaux, pas la valeur
#                                         par défaut) ou « vide ».
#   20  VOICE_REGISTRATION_STATE          RIL_VoiceRegistrationStateResponse
#   21  DATA_REGISTRATION_STATE           RIL_DataRegistrationStateResponse
#                                         (rild-lite en sort « reg N rat N » puis
#                                         les 64 premiers octets). Motif du
#                                         refus, d'après ril.h v15 : voix,
#                                         reasonForDenial, 7e int (octets 24 à
#                                         27 : regState, rat, cssSupported,
#                                         roamingIndicator, systemIsInPrl,
#                                         defaultRoamingIndicator avant lui) ;
#                                         données, reasonDataDenied, 3e int
#                                         (octets 8 à 11). Si libsec-ril range
#                                         ses champs autrement, ce nombre est faux.
#   23  RADIO_POWER                       int : 1 en marche, 0 arrêtée
#   22  OPERATOR                          3 chaînes : nom long, court, MCCMNC
#   45  QUERY_NETWORK_SELECTION_MODE      int : 0 automatique, 1 manuelle
#   46  SET_NETWORK_SELECTION_AUTOMATIC   sans donnée
#   47  SET_NETWORK_SELECTION_MANUAL      une chaîne : MCCMNC
#   48  QUERY_AVAILABLE_NETWORKS          n × 4 chaînes : nom long, court,
#                                         MCCMNC, état (unknown, available,
#                                         current, forbidden) ; un 5e champ par
#                                         réseau, s'il existe, est affiché tel quel
#   73  SET_PREFERRED_NETWORK_TYPE        int (RIL_PreferredNetworkType)
#   74  GET_PREFERRED_NETWORK_TYPE        int
# 46, 47 et 73 changent un réglage du MODEM (pas un registre du téléphone) ; le
# modem le garde dans ses données, qui sont ici les copies de zmodem-b1lte
# (/var/lib/zmodem/*.img), jamais les partitions EFS, SEC_EFS ou CPEFS.
#
# Règle 3 : de l'identité de la carte, seuls MCC et MNC sont gardés ; le reste
# n'est ni écrit ni affiché. De l'identité de l'appareil (accord de x13alx du
# 2026-12-07), rien : seulement « valide » ou « vide ».
# Variables de test : ZRESEAU_SOCK, ZRESEAU_ETAT, ZRESEAU_PAS, ZRESEAU_ATTENTE,
# ZRESEAU_LISTE, ZRESEAU_SUIVI.
import os
import re
import socket
import sys
import time

SOCK = os.environ.get('ZRESEAU_SOCK', '/dev/socket/zril')
ETAT = os.environ.get('ZRESEAU_ETAT', '/run/ztoscorenetworking/reseau')
PAS = float(os.environ.get('ZRESEAU_PAS', '10'))
ATTENTE = float(os.environ.get('ZRESEAU_ATTENTE', '60'))	# après « automatique »
LISTE = float(os.environ.get('ZRESEAU_LISTE', '180'))		# la recherche des réseaux
SUIVI = float(os.environ.get('ZRESEAU_SUIVI', '180'))		# après la sélection
CARTE = float(os.environ.get('ZRESEAU_CARTE', '60'))		# attente de la carte
MANUEL = float(os.environ.get('ZRESEAU_MANUEL', '120'))	# réponse à la sélection manuelle
REG = {0: 'non inscrit', 1: 'home', 2: 'recherche', 3: 'denied', 4: 'inconnu', 5: 'roaming',
       10: 'non inscrit (urgences)', 12: 'recherche (urgences)', 13: 'denied (urgences)', 14: 'inconnu (urgences)'}
TECH = {0: '-', 1: 'GPRS', 2: 'EDGE', 3: 'UMTS', 9: 'HSDPA', 10: 'HSUPA', 11: 'HSPA', 14: 'LTE',
        15: 'HSPA+', 16: 'GSM', 19: 'LTE-CA', 20: 'NR'}
MODE = {0: 'automatique', 1: 'manuelle'}
TYPE = {0: 'GSM/WCDMA (WCDMA prefere)', 1: 'GSM seul', 2: 'WCDMA seul', 3: 'GSM/WCDMA auto', 9: 'LTE/GSM/WCDMA',
        10: 'LTE/CDMA/EvDo/GSM/WCDMA', 11: 'LTE seul', 12: 'LTE/WCDMA'}
TOUS = 9	# 2G, 3G et 4G : LTE/GSM/WCDMA
# causes de rejet de 3GPP TS 24.008 (annexe G), celles que ril.h cite
MOTIF = {0: 'aucun', 2: 'carte inconnue du reseau (IMSI unknown in HLR)', 3: 'carte refusee (illegal MS)',
         6: 'appareil refuse (illegal ME)', 7: 'donnees non permises (GPRS not allowed)',
         8: 'voix et donnees non permises', 9: 'identite non trouvee par le reseau', 10: 'detache d office',
         11: 'reseau non permis (PLMN not allowed)', 12: 'zone non permise', 13: 'itinerance non permise dans cette zone',
         14: 'donnees non permises sur ce reseau', 15: 'pas de cellule convenable dans cette zone',
         16: 'centre de commutation injoignable', 17: 'panne du reseau', 22: 'reseau sature'}


def dit(texte):
    print(texte, flush=True)


class Ril:
    def __init__(self):
        self.t0 = time.time()
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(SOCK)
        self.s.settimeout(1.0)
        self.reste = b''
        self.e = {'carte': '', 'selection': '', 'type': '', 'courant': '', 'voix': None, 'donnees': None,
                  'tv': 0, 'td': 0, 'reseaux': None, 'appareil': '', 'mv': None, 'md': None}
        self.radio = 0		# messages spontanés « état de la radio changé »
        self.rep = {}		# dernière réponse par demande : (erreur, suite)
        self.imsi = None	# dernière réponse à 11 : (erreur, n, longueur, chiffres, MCCMNC)

    def t(self):
        return 't+%3d s' % (time.time() - self.t0)

    def envoie(self, ligne):
        self.rep.pop(int(ligne.split()[1]), None)
        self.s.sendall(ligne.encode() + b'\n')

    def lit(self, duree=1.0):
        """lit ce qui arrive pendant « duree » secondes au plus"""
        fin = time.time() + duree
        while time.time() < fin:
            try:
                d = self.s.recv(65536)
            except socket.timeout:
                continue
            except OSError:
                return
            if not d:
                return
            self.reste += d
            while b'\n' in self.reste:
                ligne, self.reste = self.reste.split(b'\n', 1)
                self.ligne(ligne.decode('utf-8', 'replace'))

    def ligne(self, l):
        u = re.match(r'! (\d+) ', l)
        if u and int(u.group(1)) % 100000 == 1000:	# RADIO_STATE_CHANGED, avec ou sans préfixe
            self.radio += 1
        m = re.match(r'< (\d+) #\d+ e=(\d+) n=(\d+)(.*)$', l)
        if not m:
            return
        req, err, n, suite = int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4)
        if req == 11:
            # seulement MCC et MNC ; la suite de l'identité n'est jamais gardée
            # (de la réponse : l'erreur, la longueur n, le nombre de chiffres)
            c = re.search(r'"(\d{5})\d*"', suite)
            q = re.search(r'"([^"]*)"', suite)
            self.imsi = (err, n, len(q.group(1)) if q else -1, bool(q and q.group(1).isdigit()),
                         c.group(1) if c and not err else '')
            suite = ''
            if c and not err:
                self.e['carte'] = c.group(1)
        elif req == 38:
            # rien n'est gardé de l'identité de l'appareil : valide ou vide
            c = re.search(r'"(\d*)"', suite)
            suite = ''
            d = c.group(1) if c and not err else ''
            self.e['appareil'] = 'valide' if len(d) == 15 and len(set(d)) > 1 and not d.startswith('00499901') else 'vide'
        elif req == 45 and not err:
            v = re.match(r' (\d+) ', suite + ' ')
            if v:
                self.e['selection'] = MODE.get(int(v.group(1)), v.group(1))
        elif req == 74 and not err:
            v = re.match(r' (\d+) ', suite + ' ')
            if v:
                self.e['type'] = v.group(1)
        elif req == 22 and not err:
            c = re.findall(r'\[([^\]]*)\]', suite)
            self.e['courant'] = c[2] if len(c) >= 3 and re.fullmatch(r'\d{5,6}', c[2]) else ''
        elif req in (20, 21) and not err:
            v = re.match(r' reg (\d+) rat (\d+)', suite)
            if v:
                k, kt = ('voix', 'tv') if req == 20 else ('donnees', 'td')
                self.e[k], self.e[kt] = int(v.group(1)), int(v.group(2))
                # le motif du refus : un int, petit-boutiste, dans les octets en hexadécimal
                h = re.match(r' reg \d+ rat \d+ ([0-9a-f]+)', suite)
                o = 48 if req == 20 else 16
                mot = None
                if h and len(h.group(1)) >= o + 8:
                    mot = int.from_bytes(bytes.fromhex(h.group(1)[o:o + 8]), 'little', signed=True)
                self.e['mv' if req == 20 else 'md'] = mot
        elif req == 48 and not err:
            c = re.findall(r'\[([^\]]*)\]', suite)
            # 4 chaînes par réseau (ril.h) ; 5 si la RIL ajoute un champ
            g = 5 if len(c) % 5 == 0 and len(c) % 4 != 0 else 4
            self.e['reseaux'] = [tuple(c[i:i + g]) for i in range(0, len(c) - g + 1, g)]
        self.rep[req] = (err, suite)

    def demande(self, ligne, duree=10.0):
        """envoie, attend la réponse à cette demande : son erreur, ou None"""
        req = int(ligne.split()[1])
        self.envoie(ligne)
        fin = time.time() + duree
        while time.time() < fin and req not in self.rep:
            self.lit(0.5)
        return self.rep[req][0] if req in self.rep else None

    def inscrit(self):
        return self.e['voix'] in (1, 5) or self.e['donnees'] in (1, 5)

    def releve(self):
        for q in ('raw0 22', 'raw0 20', 'raw0 21'):
            self.envoie(q)
        self.lit(2.0)

    def texte(self):
        e = self.e
        if e['voix'] is None:
            return 'aucune reponse de la RIL'
        def motif(reg, m):
            if m is None or (m == 0 and reg not in (3, 13)):
                return ''
            return ', motif %d : %s' % (m, MOTIF.get(m, 'pas dans la table'))
        return 'voix %s (%s%s) ; donnees %s (%s%s) ; reseau courant %s' % (
            REG.get(e['voix'], e['voix']), TECH.get(e['tv'], e['tv']), motif(e['voix'], e['mv']),
            REG.get(e['donnees'], e['donnees']), TECH.get(e['td'], e['td']), motif(e['donnees'], e['md']),
            e['courant'] or 'aucun')

    def suit(self, duree, quoi):
        """relevé toutes les PAS secondes ; s'arrête dès l'inscription"""
        dit('%s : %s : suivi de %d s, un releve toutes les %d s' % (self.t(), quoi, duree, PAS))
        fin = time.time() + duree
        dernier = ''
        while time.time() < fin:
            self.releve()
            x = self.texte()
            if x != dernier:
                dit('%s : %s' % (self.t(), x))
                dernier = x
            if self.inscrit() and self.e['courant']:
                return True
            self.lit(max(0.0, min(PAS - 2.0, fin - time.time())))
        dit('%s : fin du suivi : %s' % (self.t(), dernier))
        return self.inscrit()

    def lire_reglages(self):
        def pas(err):
            return 'pas de reponse' if err is None else 'erreur %d' % err
        if not self.e['carte']:
            err = self.demande('raw0 11')
            dit('%s : carte : %s' % (self.t(), 'MCC %s MNC %s' % (self.e['carte'][:3], self.e['carte'][3:])
                                     if self.e['carte'] else 'pas lue (%s)' % pas(err)))
        if not self.e['appareil']:
            err = self.demande('raw0 38')
            dit("%s : identite de l'appareil vue par le modem : %s" % (self.t(), self.e['appareil'] or 'pas lue (%s)' % pas(err)))
        err = self.demande('raw0 45')
        dit('%s : selection du reseau (45) : %s' % (self.t(), self.e['selection'] if err == 0 else 'pas lue (%s)' % pas(err)))
        err = self.demande('raw0 74')
        dit('%s : type de reseau prefere (74) : %s' % (
            self.t(), '%s (%s)' % (self.e['type'], TYPE.get(int(self.e['type']), '?'))
            if err == 0 and self.e['type'] else 'pas lu (%s)' % pas(err)))

    def lister(self):
        dit("%s : recherche des reseaux visibles (48) : cela peut durer jusqu'a %d s, rien d'autre ne s'affiche pendant ce temps"
            % (self.t(), LISTE))
        self.e['reseaux'] = None
        err = self.demande('raw0 48', LISTE)
        if err is None:
            dit('%s : reseaux visibles : pas de reponse en %d s' % (self.t(), LISTE))
            return False
        if err:
            dit('%s : reseaux visibles : demande refusee (erreur %d)' % (self.t(), err))
            return False
        r = self.e['reseaux'] or []
        dit('%s : reseaux visibles : %d' % (self.t(), len(r)))
        for x in r:
            dit('  %s  %-10s  %s%s' % (x[2], x[3], x[0] or x[1] or '-', '  [%s]' % x[4] if len(x) > 4 else ''))
        if self.e['carte']:
            dit('%s : reseau de la carte (%s) dans la liste : %s' % (
                self.t(), self.e['carte'], 'oui' if any(x[2] == self.e['carte'] for x in r) else 'NON'))
        return True

    def ecrit_etat(self):
        e = self.e
        lignes = ['carte=%s' % e['carte'], 'selection=%s' % e['selection'], 'type=%s' % e['type'],
                  'courant=%s' % e['courant'], 'appareil=%s' % e['appareil'],
                  'voix=%s' % ('' if e['voix'] is None else REG.get(e['voix'], e['voix'])),
                  'donnees=%s' % ('' if e['donnees'] is None else REG.get(e['donnees'], e['donnees'])),
                  'tech=%s' % TECH.get(e['td'] or e['tv'], ''),
                  'reseaux=%s' % ('' if e['reseaux'] is None else ','.join('%s:%s' % (x[2], x[3]) for x in e['reseaux'])),
                  'maj=%d' % time.time()]
        try:
            os.makedirs(os.path.dirname(ETAT), exist_ok=True)
            with open(ETAT + '.new', 'w') as f:
                f.write('\n'.join(lignes) + '\n')
            os.replace(ETAT + '.new', ETAT)
        except OSError as x:
            dit('etat : %s pas ecrit (%s)' % (ETAT, x.strerror))


def reponse(r, quoi, err):
    dit('%s : %s : %s' % (r.t(), quoi, 'accepte' if err == 0 else 'pas de reponse' if err is None else 'REFUSE (erreur %d)' % err))
    return err == 0


def suivi(r):
    """lectures seulement : aucune demande qui change un réglage du modem"""
    attend_carte(r)
    r.lire_reglages()
    ok = r.suit(ATTENTE + SUIVI, 'lectures seulement')
    r.ecrit_etat()
    return verdict(r, ok)


def verdict(r, ok):
    e = r.e
    if ok:
        dit('%s : inscrit : %s' % (r.t(), r.texte()))
        dit('VERDICT-RESEAU inscrit')
    elif not e['courant']:
        dit('VERDICT-RESEAU rien')
    elif e['carte'] and e['courant'] == e['carte'] and (e['voix'] in (3, 13) or e['donnees'] in (3, 13)):
        dit('VERDICT-RESEAU refuse')
    else:
        dit('VERDICT-RESEAU ailleurs')
    return 0


def attend_carte(r):
    """la carte n'est pas lisible dans les premières secondes (12:30, #83 :
    « pas lue (erreur 1) » à t+1 s) : jusqu'à 60 s, un essai toutes les 5 s"""
    fin = time.time() + CARTE
    while not r.e['carte'] and time.time() < fin:
        if r.demande('raw0 11') == 0 and r.e['carte']:
            break
        r.lit(5.0)
    dit('%s : carte : %s' % (r.t(), 'MCC %s MNC %s' % (r.e['carte'][:3], r.e['carte'][3:]) if r.e['carte']
                             else 'pas lue en %d s' % CARTE))


FORMES = (('raw0 11', 'sans donnee'), ('raws 11 -', 'AID NULL'))


def carte(r):
    """Lecture seule (2026-12-10, modem-052). GET_IMSI (11) sous ses deux formes,
    tour à tour, toutes les 5 s pendant CARTE secondes (60), jusqu'à ce que les
    deux aient donné MCC et MNC :
      raw0 11     : aucune donnée (data NULL, longueur 0), forme de zreseau.py ;
      raws 11 -   : un tableau d'une chaîne, NULL : l'AID de l'application,
                    ce que ril.h (v15) décrit pour GET_IMSI.
    Pour chaque forme, la dernière réponse : pas de réponse, erreur N, acceptée
    mais vide (n, longueur), ou MCC et MNC. Le reste de l'identité n'est ni
    gardé ni écrit (règle 3). Dernière ligne : VERDICT-CARTE raws|raw0|les-deux|aucune."""
    res = {f: ('pas essayee', 0, 0) for f, _ in FORMES}	# (texte, essais, lectures)
    fin = time.time() + CARTE
    premier = True
    while premier or time.time() < fin:
        premier = False
        for f, nom in FORMES:
            r.imsi = None
            err = r.demande(f, 10.0)
            i = r.imsi
            if err is None:
                x = 'pas de reponse'
            elif err:
                x = 'erreur %d' % err
            elif i and i[4]:
                x = 'MCC %s MNC %s' % (i[4][:3], i[4][3:])
            elif i and i[2] > 0 and not i[3]:
                x = 'acceptee, pas des chiffres (n=%d, %d caracteres)' % (i[1], i[2])
            else:
                x = 'acceptee, vide (n=%d)' % (i[1] if i else -1)
            t, k, lu = res[f]
            if x != t:
                dit('%s : carte, %s (%s) : %s' % (r.t(), f, nom, x))
            res[f] = (x, k + 1, lu + x.startswith('MCC'))
        if all(v[2] for v in res.values()):
            break
        r.lit(min(5.0, max(0.0, fin - time.time())))
    for f, nom in FORMES:
        x, k, lu = res[f]
        dit('CARTE-FORME %s (%s) : %s ; %d essais, MCC et MNC lus %d fois' % (f, nom, x, k, lu))
    a, b = res['raw0 11'][2] > 0, res['raws 11 -'][2] > 0
    r.ecrit_etat()
    dit('VERDICT-CARTE %s' % ('les-deux' if a and b else 'raw0' if a else 'raws' if b else 'aucune'))
    return 0


def service(r):
    """Demande de x13alx du 2026-12-07 (12:30 : réseau courant 20815, celui de la
    carte, voix « denied », données non inscrites ; zcell et zreseau n'ont
    jamais envoyé RADIO_POWER). La carte attendue ; un relevé avec le motif du
    refus ; 45 et 74 lus ; RADIO_POWER à 1 (23), avec le compte des messages
    spontanés « état de la radio changé » avant et 10 s après ; type « tous »
    (73) ; sélection automatique (46) ; suivi 180 s."""
    attend_carte(r)
    r.releve()
    dit('%s : premier releve : %s' % (r.t(), r.texte()))
    r.lire_reglages()
    avant = r.radio
    reponse(r, 'mise en service de la radio, RADIO_POWER <- 1 (23)', r.demande('rawi 23 1', 30))
    r.lit(10.0)
    dit('%s : messages « etat de la radio change » : %d avant la demande, %d dans les 10 s qui suivent' % (r.t(), avant, r.radio - avant))
    r.releve()
    dit('%s : apres la mise en service : %s' % (r.t(), r.texte()))
    reponse(r, 'type de reseau prefere <- %d (%s) (73)' % (TOUS, TYPE[TOUS]), r.demande('rawi 73 %d' % TOUS, 30))
    reponse(r, 'selection automatique (46)', r.demande('raw0 46', 60))
    ok = r.suit(SUIVI, 'apres la mise en service, le type et la selection automatique')
    r.lire_reglages()
    r.ecrit_etat()
    return verdict(r, ok)


def force(r, cible=''):
    """Demande de x13alx du 2026-12-07 : forcer l'inscription sur le réseau de la
    carte sans la liste des réseaux (le binaire 263fc44275ab ne la décode pas).
    Un relevé ; réglages lus (45, 74) ; type préféré « tous » (73) ; sélection
    manuelle (47) ; suivi 180 s ; si la demande est refusée, reste sans réponse,
    ou si le téléphone reste hors réseau : sélection automatique (46), 60 s."""
    r.releve()
    dit('%s : premier releve : %s' % (r.t(), r.texte()))
    if not cible:
        attend_carte(r)
    r.lire_reglages()
    cible = cible or r.e['carte']
    reponse(r, 'type de reseau prefere <- %d (%s) (73)' % (TOUS, TYPE[TOUS]), r.demande('rawi 73 %d' % TOUS, 30))
    ok = False
    if not cible:
        dit('%s : pas de selection manuelle : carte pas lue' % r.t())
    elif reponse(r, 'selection manuelle de %s (47)' % cible, r.demande('rawz 47 %s' % cible, MANUEL)):
        ok = r.suit(SUIVI, 'apres la selection manuelle de %s' % cible)
    if not ok:
        reponse(r, 'selection automatique (46)', r.demande('raw0 46', 60))
        ok = r.suit(ATTENTE, 'apres la selection automatique')
    r.lire_reglages()
    r.ecrit_etat()
    return verdict(r, ok)


def seance(r):
    """Séance 3, modem-binder-quater (décision de x13alx, 2026-12-07) : le modem
    campait sur 20810 en service limité avec une carte de 20815, sans jamais
    tenter le réseau de la carte. Dans l'ordre : réglages lus ; type préféré
    « tous » ; sélection automatique ; 60 s ; liste des réseaux ; si le réseau
    de la carte est visible et pas courant, sélection manuelle ; suivi 180 s.
    Dernière ligne : VERDICT-RESEAU inscrit|refuse|ailleurs|rien."""
    attend_carte(r)
    r.lire_reglages()
    reponse(r, 'type de reseau prefere <- %d (%s) (73)' % (TOUS, TYPE[TOUS]), r.demande('rawi 73 %d' % TOUS, 30))
    reponse(r, 'selection automatique (46)', r.demande('raw0 46', 60))
    ok = r.suit(ATTENTE, 'apres la selection automatique')
    if not ok:
        r.lister()
        vus = r.e['reseaux'] or []
        c = r.e['carte']
        if c and any(x[2] == c for x in vus) and r.e['courant'] != c:
            if reponse(r, 'selection manuelle de %s (47)' % c, r.demande('rawz 47 %s' % c, 120)):
                ok = r.suit(SUIVI, 'apres la selection manuelle')
        elif c and r.e['courant'] == c:
            ok = r.suit(SUIVI, 'le reseau de la carte est courant')
        else:
            dit('%s : pas de selection manuelle : %s' % (
                r.t(), 'carte pas lue' if not c else "le reseau de la carte n'est pas dans la liste"))
            ok = r.suit(SUIVI, 'sans selection manuelle')
    r.lire_reglages()
    r.ecrit_etat()
    return verdict(r, ok)


def main(argv):
    cmd = argv[1] if len(argv) > 1 else ''
    if cmd not in ('etat', 'liste', 'auto', 'manuel', 'type', 'seance', 'suivi', 'force', 'service', 'carte') or \
            (cmd == 'force' and len(argv) == 3 and not re.fullmatch(r'\d{5,6}', argv[2])) or \
            (cmd == 'manuel' and (len(argv) != 3 or not re.fullmatch(r'\d{5,6}', argv[2]))) or \
            (cmd == 'type' and len(argv) == 3 and not re.fullmatch(r'\d{1,2}', argv[2])):
        dit('usage : zreseau.py etat | liste | auto | manuel MCCMNC | type [N] | seance | suivi | force [MCCMNC] | service | carte')
        return 2
    try:
        r = Ril()
    except OSError as x:
        dit('zreseau : %s injoignable (%s)' % (SOCK, x.strerror))
        dit('VERDICT-CARTE injoignable' if cmd == 'carte' else
            'VERDICT-RESEAU rien' if cmd in ('seance', 'suivi', 'force', 'service') else 'RESEAU erreur')
        return 1
    if cmd == 'carte':
        return carte(r)
    if cmd == 'seance':
        return seance(r)
    if cmd == 'suivi':
        return suivi(r)
    if cmd == 'service':
        return service(r)
    if cmd == 'force':
        return force(r, argv[2] if len(argv) == 3 else '')
    ok = True
    if cmd == 'liste':
        ok = r.lister()
    elif cmd == 'auto':
        ok = reponse(r, 'selection automatique (46)', r.demande('raw0 46', 60))
    elif cmd == 'manuel':
        ok = reponse(r, 'selection manuelle de %s (47)' % argv[2], r.demande('rawz 47 %s' % argv[2], 120))
    elif cmd == 'type' and len(argv) == 3:
        ok = reponse(r, 'type de reseau prefere <- %s (73)' % argv[2], r.demande('rawi 73 %s' % argv[2], 30))
    r.lire_reglages()
    r.releve()
    dit('%s : %s' % (r.t(), r.texte()))
    r.ecrit_etat()
    dit('RESEAU ok' if ok else 'RESEAU erreur')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))
