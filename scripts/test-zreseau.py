#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# Essai à vide de kernel/beyond1lte/modem/zreseau.py : une fausse RIL (socket
# Unix, réponses au format de rild-lite). Rien de réel.
#   python3 -I scripts/test-zreseau.py
import os
import socket
import subprocess
import sys
import tempfile
import threading

ICI = os.path.dirname(os.path.abspath(__file__))
ZR = os.path.join(ICI, '..', 'kernel', 'beyond1lte', 'modem', 'zreseau.py')
IMSI = '208150123456789'	# faux : sert à vérifier qu'il ne sort jamais
IMEI = '356789104321987'	# faux, de même


def fausse_ril(chemin, scenario, pret, recu):
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(chemin)
    srv.listen(1)
    pret.set()
    c, _ = srv.accept()
    etat = {'serie': 0, 'manuel': '', 'auto': 0, 'type': 9}
    reste = b''
    while True:
        try:
            d = c.recv(4096)
        except OSError:
            break
        if not d:
            break
        reste += d
        while b'\n' in reste:
            l, reste = reste.split(b'\n', 1)
            mots = l.decode().split()
            req = int(mots[1])
            recu.append(' '.join(mots))
            etat['serie'] += 1
            if req == 47:
                etat['manuel'] = mots[2]
            if req == 46:
                etat['auto'] += 1
            if req == 73:
                etat['type'] = int(mots[2])
            rep = scenario(req, etat)
            if rep is not None:
                c.sendall(('< %d #%d %s\n' % (req, etat['serie'], rep)).encode())
    c.close()
    srv.close()


def lance(scenario, *args):
    d = tempfile.mkdtemp()
    p = os.path.join(d, 'zril')
    pret = threading.Event()
    recu = []
    th = threading.Thread(target=fausse_ril, args=(p, scenario, pret, recu), daemon=True)
    th.start()
    pret.wait(5)
    env = dict(os.environ, ZRESEAU_SOCK=p, ZRESEAU_ETAT=os.path.join(d, 'etat', 'reseau'), ZRESEAU_PAS='1',
               ZRESEAU_ATTENTE='2', ZRESEAU_LISTE='3', ZRESEAU_SUIVI='3', ZRESEAU_MANUEL='3', ZRESEAU_CARTE='12')
    r = subprocess.run([sys.executable, '-I', ZR] + list(args), env=env, capture_output=True, text=True, timeout=90)
    try:
        etat = open(os.path.join(d, 'etat', 'reseau')).read()
    except OSError:
        etat = ''
    return r.stdout + r.stderr, recu, etat, r.returncode


def commun(req, e):
    if req == 11:
        return 'e=0 n=16 "%s"' % IMSI
    if req == 38:
        return 'e=0 n=16 "%s"' % IMEI
    if req == 45:
        return 'e=0 n=4 %d 0%d000000' % (1 if e['manuel'] else 0, 1 if e['manuel'] else 0)
    if req == 74:
        return 'e=0 n=4 %d %02x000000' % (e['type'], e['type'])
    if req in (46, 47, 73):
        return 'e=0 n=0'
    return None


LISTE = 'e=0 n=96 [SFR] [SFR] [20810] [current] [Free] [Free] [20815] [available] [Orange F] [Orange] [20801] [forbidden]'


def sc_manuel(req, e):	# campe sur 20810 refusé ; inscrit sur 20815 après la sélection manuelle
    ok = e['manuel'] == '20815'
    if req == 22:
        return 'e=0 n=24 [Free] [Free] [20815]' if ok else 'e=0 n=24 [] [] [20810]'
    if req == 20:
        return 'e=0 n=1120 reg 1 rat 14 01' if ok else 'e=0 n=1120 reg 13 rat 3 0d00'
    if req == 21:
        return 'e=0 n=1136 reg 1 rat 14 01' if ok else 'e=0 n=1136 reg 0 rat 0 00'
    if req == 48:
        return LISTE
    return commun(req, e)


def sc_refuse47(req, e):	# la sélection manuelle est refusée ; le téléphone reste sur 20810
    if req == 47:
        return 'e=7 n=0'
    return sc_absent(req, e)


def sc_muet47(req, e):	# la sélection manuelle reste sans réponse
    if req == 47:
        return None
    return sc_absent(req, e)


def hx(*ints):	# des int en petit-boutiste, comme rild-lite les sort
    return ''.join(int(i).to_bytes(4, 'little', signed=True).hex() for i in ints)


def sc_service(req, e):	# carte illisible au premier essai ; refus motivé ; inscrit après RADIO_POWER
    e['n11'] = e.get('n11', 0) + (req == 11)
    if req == 11 and e['n11'] < 2:
        return 'e=1 n=0'
    if req == 23:
        e['radio'] = 1
        return 'e=0 n=0\n! 2301000 n=0'
    ok = e.get('radio') and e['auto']
    if req == 22:
        return 'e=0 n=24 [Free] [Free] [20815]'
    if req == 20:
        return ('e=0 n=1120 reg 1 rat 14 ' + hx(1, 14, 0, 0, 0, 0, 0, 0)) if ok else ('e=0 n=1120 reg 13 rat 3 ' + hx(13, 3, 0, 0, 0, 0, 11, 0))
    if req == 21:
        return ('e=0 n=1136 reg 1 rat 14 ' + hx(1, 14, 0, 0)) if ok else ('e=0 n=1136 reg 3 rat 3 ' + hx(3, 3, 7, 0))
    return commun(req, e)


def sc_auto(req, e):	# inscrit dès la sélection automatique
    ok = e['auto'] > 0
    if req == 22:
        return 'e=0 n=24 [Free] [Free] [20815]' if ok else 'e=0 n=24 [] [] []'
    if req in (20, 21):
        return 'e=0 n=1120 reg 1 rat 14 01' if ok else 'e=0 n=1120 reg 2 rat 0 02'
    return commun(req, e)


def sc_absent(req, e):	# le réseau de la carte n'est pas dans la liste
    if req == 22:
        return 'e=0 n=24 [] [] [20810]'
    if req == 20:
        return 'e=0 n=1120 reg 13 rat 3 0d00'
    if req == 21:
        return 'e=0 n=1136 reg 0 rat 0 00'
    if req == 48:
        return 'e=0 n=32 [SFR] [SFR] [20810] [current]'
    return commun(req, e)


def sc_refuse(req, e):	# le réseau de la carte lui-même refuse ; la liste et le type sont refusés
    if req == 22:
        return 'e=0 n=24 [Free] [Free] [20815]'
    if req in (20, 21):
        return 'e=0 n=1120 reg 3 rat 3 03'
    if req in (48, 73):
        return 'e=2 n=0'
    return commun(req, e)


def sc_muet(req, e):	# la RIL ne répond à rien d'utile
    if req == 11:
        return 'e=1 n=0'
    if req == 38:
        return 'e=0 n=16 "000000000000000"'
    if req == 22:
        return 'e=0 n=24 [] [] []'
    if req in (20, 21):
        return 'e=0 n=1120 reg 2 rat 0 02'
    if req in (45, 74, 46, 73):
        return commun(req, e)
    return None


ok = ko = 0


def chk(nom, vrai, sortie):
    global ok, ko
    if vrai:
        ok += 1
        print('OK ', nom)
    else:
        ko += 1
        print('KO ', nom)
        print('    ' + sortie.replace('\n', '\n    '))


s, recu, etat, _ = lance(sc_manuel, 'seance')
ordre = [x for x in recu if x.split()[1] in ('73', '46', '48', '47')]
chk('séance : type « tous », automatique, liste, puis sélection manuelle du réseau de la carte, dans cet ordre',
    ordre == ['rawi 73 9', 'raw0 46', 'raw0 48', 'rawz 47 20815'], s + repr(ordre))
chk('séance : inscrit après la sélection manuelle, verdict « inscrit »',
    'selection manuelle de 20815 (47) : accepte' in s and 'voix home (LTE)' in s and s.strip().endswith('VERDICT-RESEAU inscrit'), s)
chk('séance : la liste donne MCC/MNC, état et nom ; le réseau de la carte y est',
    '  20810  current     SFR' in s and '  20815  available   Free' in s and '  20801  forbidden   Orange F' in s
    and 'reseau de la carte (20815) dans la liste : oui' in s, s)
chk('séance : la durée de la recherche est annoncée', "cela peut durer jusqu'a" in s, s)
chk("l'identité de la carte ne sort jamais, ni à l'écran ni dans le fichier d'état",
    IMSI not in s and IMSI[5:] not in s and IMSI not in etat and IMSI[5:] not in etat and 'carte : MCC 208 MNC 15' in s, s + etat)
chk("identité de l'appareil : « valide », et rien d'elle ne sort",
    "identite de l'appareil vue par le modem : valide" in s and 'appareil=valide\n' in etat and IMEI not in s and IMEI[:8] not in s
    and IMEI not in etat and IMEI[8:] not in s, s + etat)
chk("fichier d'état : carte, sélection manuelle, type, courant, technologie, réseaux",
    'carte=20815\n' in etat and 'selection=manuelle\n' in etat and 'type=9\n' in etat and 'courant=20815\n' in etat
    and 'voix=home\n' in etat and 'tech=LTE\n' in etat and 'reseaux=20810:current,20815:available,20801:forbidden\n' in etat, etat)
s, recu, etat, _ = lance(sc_auto, 'seance')
chk('séance : inscrit dès la sélection automatique : ni liste ni sélection manuelle',
    s.strip().endswith('VERDICT-RESEAU inscrit') and not any(x.split()[1] in ('48', '47') for x in recu), s)
s, recu, etat, _ = lance(sc_absent, 'seance')
chk('séance : réseau de la carte absent de la liste : pas de sélection manuelle, verdict « ailleurs »',
    'dans la liste : NON' in s and not any(x.split()[1] == '47' for x in recu) and s.strip().endswith('VERDICT-RESEAU ailleurs'), s)
chk('« denied » sur un autre réseau : libellé « denied (urgences) », UMTS', 'voix denied (urgences) (UMTS)' in s, s)
s, recu, etat, _ = lance(sc_refuse, 'seance')
chk('séance : refus du réseau de la carte : verdict « refuse » ; refus du type et de la liste notés',
    s.strip().endswith('VERDICT-RESEAU refuse') and '(73) : REFUSE (erreur 2)' in s and 'demande refusee (erreur 2)' in s, s)
s, recu, etat, _ = lance(sc_muet, 'seance')
chk('séance : aucun réseau, carte pas lue, liste sans réponse : verdict « rien »',
    s.strip().endswith('VERDICT-RESEAU rien') and 'carte : pas lue (erreur 1)' in s and 'pas de reponse en 3 s' in s
    and "identite de l'appareil vue par le modem : vide" in s, s)
s, recu, etat, rc = lance(sc_service, 'service')
ordre = [x for x in recu if x.split()[1] in ('23', '73', '46', '48', '47')]
chk('service : RADIO_POWER à 1, type « tous », automatique, dans cet ordre ; inscrit ensuite',
    ordre == ['rawi 23 1', 'rawi 73 9', 'raw0 46'] and 'RADIO_POWER <- 1 (23) : accepte' in s
    and s.strip().endswith('VERDICT-RESEAU inscrit'), s + repr(ordre))
chk('service : motif du refus en clair au premier relevé (voix 11, données 7)',
    'premier releve : voix denied (urgences) (UMTS, motif 11 : reseau non permis (PLMN not allowed))' in s
    and 'donnees denied (UMTS, motif 7 : donnees non permises (GPRS not allowed))' in s, s)
chk('service : messages « état de la radio changé » comptés (0 avant, 1 après)',
    'etat de la radio change » : 0 avant la demande, 1 dans les 10 s' in s, s)
chk('service : la carte est relue jusqu à ce qu elle réponde', 'carte : MCC 208 MNC 15' in s and recu.count('raw0 11') >= 2, s)
s, recu, etat, rc = lance(sc_manuel, 'force')
ordre = [x for x in recu if x.split()[1] in ('73', '46', '48', '47')]
chk('force : type « tous », puis sélection manuelle du réseau de la carte, sans liste ; inscrit',
    ordre == ['rawi 73 9', 'rawz 47 20815'] and 'selection manuelle de 20815 (47) : accepte' in s
    and 'premier releve : voix denied (urgences) (UMTS)' in s and s.strip().endswith('VERDICT-RESEAU inscrit'), s + repr(ordre))
s, recu, etat, rc = lance(sc_refuse47, 'force')
ordre = [x for x in recu if x.split()[1] in ('73', '46', '48', '47')]
chk('force : sélection manuelle refusée (code noté), puis automatique, verdict « ailleurs »',
    ordre == ['rawi 73 9', 'rawz 47 20815', 'raw0 46'] and 'selection manuelle de 20815 (47) : REFUSE (erreur 7)' in s
    and 'selection automatique (46) : accepte' in s and s.strip().endswith('VERDICT-RESEAU ailleurs'), s + repr(ordre))
s, recu, etat, rc = lance(sc_muet47, 'force')
chk('force : sélection manuelle sans réponse : notée, puis automatique',
    'selection manuelle de 20815 (47) : pas de reponse' in s and 'raw0 46' in recu, s)
s, recu, etat, rc = lance(sc_absent, 'suivi')
chk('suivi : lectures seulement (ni 46, ni 47, ni 48, ni 73), verdict « ailleurs »',
    s.strip().endswith('VERDICT-RESEAU ailleurs') and not any(x.split()[1] in ('46', '47', '48', '73') for x in recu), s + repr(recu))
s, recu, etat, rc = lance(sc_manuel, 'etat')
chk('etat : lectures seulement (11, 38, 45, 74, 22, 20, 21), RESEAU ok',
    rc == 0 and s.strip().endswith('RESEAU ok') and sorted(set(x.split()[1] for x in recu)) == ['11', '20', '21', '22', '38', '45', '74'], s + repr(recu))
s, recu, etat, rc = lance(sc_manuel, 'manuel', '20815')
chk('manuel 20815 : une demande 47, puis l état relu', rc == 0 and 'rawz 47 20815' in recu and 'selection=manuelle\n' in etat, s)
s, recu, etat, rc = lance(sc_manuel, 'auto')
chk('auto : une demande 46', rc == 0 and 'raw0 46' in recu, s)
s, recu, etat, rc = lance(sc_manuel, 'type', '11')
chk('type 11 : une demande 73, type relu', rc == 0 and 'rawi 73 11' in recu and 'type=11\n' in etat, s + etat)
s, recu, etat, rc = lance(sc_manuel, 'liste')
chk('liste : une demande 48, réseaux dans le fichier d état', rc == 0 and 'raw0 48' in recu and 'reseaux=20810:current' in etat, s)
s, recu, etat, rc = lance(sc_manuel, 'manuel', 'abc')
chk('manuel sans MCCMNC valide : usage, rien envoyé', rc == 2 and recu == [], s)
print('== %d OK, %d KO (test-zreseau)' % (ok, ko))
sys.exit(1 if ko else 0)
