#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# revue-s12-chaleur : banc de la revue de la garde de température (suite 2 du
# shell 12) : zsonde-b1lte, zchaleur-b1lte et leurs unités, tels qu'ils sont
# dans origin/06-integration. Question posée : dans chaque panne (sonde
# muette, valeur figée, valeur absurde, lecture qui bloque, démarrage à
# chaud), la garde finit-elle du côté sûr (arrêt de charge, notification,
# arrêt propre) ?
#
# Chaque cas dit SUR, PAS SUR (défaut) ou LIMITE (non couvert, sans défaut de
# code : à décider). Code de sortie : le nombre de cas PAS SUR. Aucun accès
# matériel, rien hors d'un dossier temporaire. WSL, quelques secondes :
#   python3 scripts/revue-s12-chaleur.py
import importlib.machinery
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
import time

ICI = os.path.dirname(os.path.abspath(__file__))
RACINE = os.path.dirname(ICI)
SBIN = os.path.join(RACINE, 'devices', 'samsung-beyond1lte', 'overlay', 'usr', 'local', 'sbin')
UNITES = os.path.join(RACINE, 'devices', 'samsung-beyond1lte', 'overlay', 'etc', 'systemd', 'system')
CHALEUR = os.path.join(SBIN, 'zchaleur-b1lte')
SONDE_SH = os.path.join(SBIN, 'zsonde-b1lte')
ZVEILLE = os.path.join(RACINE, 'kernel', 'beyond1lte', 'veille', 'zveille.c')

R = tempfile.mkdtemp(prefix='revue-chaleur-')
PS = os.path.join(R, 'ps')
PROC = os.path.join(R, 'proc')
RUNU = os.path.join(R, 'run', 'user', '1000')
ARRETE = os.path.join(R, 'arrete')
SONDE = os.path.join(R, 'zsonde', 'batterie')
for d in (PS, PROC, RUNU, os.path.dirname(SONDE), os.path.join(R, 'input')):
    os.makedirs(d, exist_ok=True)
with open(os.path.join(R, 'cmdline'), 'w') as f:
    f.write('zboot.chg=reel\n')
ENV = dict(ZC_SONDE=SONDE, ZC_SONDE_AGE='90', ZC_PS=PS, ZC_PROC=PROC,
           ZC_CMDLINE=os.path.join(R, 'cmdline'),
           ZC_CTL=os.path.join(RUNU, 'ztmetro.ctl'), ZC_INPUT=os.path.join(R, 'input'),
           ZC_DEV=os.path.join(R, 'dev'), ZC_KMSG=os.path.join(R, 'kmsg'),
           ZC_ARRET='touch ' + ARRETE, ZC_DELAI='0', ZC_GRACE='0', ZC_RAPPEL='300',
           # l'arrêt forcé (correction du cas 5b) : JAMAIS la vraie commande
           # ici (le 2026-12-14 à 15 h 35, sans ces deux lignes, le banc a
           # lancé « systemctl poweroff --force » dans WSL ; refusé, faute de
           # droits)
           ZC_ARRET_FORCE='touch ' + ARRETE + '.force', ZC_ATTENTE_ARRET='0')
os.environ.update(ENV)

chargeur = importlib.machinery.SourceFileLoader('zchaleur', CHALEUR)
z = importlib.util.module_from_spec(importlib.util.spec_from_loader('zchaleur', chargeur))
chargeur.exec_module(z)
# garde-fou : aucune commande d'arrêt du banc ne doit être réelle
for nom in ('ARRET', 'ARRET_FORCE'):
    if hasattr(z, nom) and getattr(z, nom)[:1] != ['touch']:
        sys.exit('revue-s12-chaleur : %s = %r n\'est pas remplacée : banc arrêté' % (nom, getattr(z, nom)))
if not hasattr(z, 'ARRET_FORCE'):
    z.ARRET_FORCE = ['touch', ARRETE + '.force']
z.vibre = lambda ms: True
journal = []
z.dit = journal.append
notifs = []
z.avertir = lambda q: notifs.append(q[0]) or 1

constats = {'SUR': 0, 'PAS SUR': 0, 'LIMITE': 0}


def cas(nom, verdict, detail):
    constats[verdict] += 1
    print('%-8s %s : %s' % (verdict, nom, detail))


def jauge(valeur, brut=None):
    d = os.path.join(PS, 'max170xx_battery')
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, 'type'), 'w') as f:
        f.write('Battery\n')
    p = os.path.join(d, 'temp')
    if os.path.lexists(p):
        os.remove(p)
    if brut is not None:
        with open(p, 'wb') as f:
            f.write(brut)
    elif valeur is not None:
        with open(p, 'w') as f:
            f.write('%d\n' % valeur)


def publie(valeur, decalage=0.0):
    """une publication de zsonde-b1lte, datée de maintenant + decalage"""
    if valeur is None:
        if os.path.exists(SONDE):
            os.remove(SONDE)
        return
    with open(SONDE, 'w') as f:
        f.write('%d\n' % valeur)
    publie.n += 1
    t = int((time.time() + decalage) * 1e9) + publie.n
    os.utime(SONDE, ns=(t, t))


publie.n = 0


class Horloge:
    t = 1000.0

    def __call__(self):
        return self.t


def neuve():
    """une garde qui vient de démarrer ; zthermal tourne"""
    os.makedirs(os.path.join(PROC, '812'), exist_ok=True)
    with open(os.path.join(PROC, '812', 'comm'), 'w') as f:
        f.write('zthermal\n')
    del journal[:], notifs[:]
    if os.path.exists(ARRETE):
        os.remove(ARRETE)
    h = Horloge()
    return z.Garde(horloge=h), h


def passes(g, h, n, avant=None):
    """n passes de 10 s ; avant() appelé avant chacune ; -> False si arrêt"""
    for _ in range(n):
        if avant:
            avant()
        if not g.passe():
            return False
        h.t += 10
    return True


print('== revue de la garde de température (zsonde-b1lte, zchaleur-b1lte)')

# 1. sonde muette : zsonde arrêté, sa dernière valeur reste
jauge(278)                      # la jauge figée du relevé du 2026-12-14
g, h = neuve()
publie(300, decalage=-200)      # vieille de 200 s
passes(g, h, 2)
if 'Battery temperature unknown' in notifs and any('non lue' in l for l in journal):
    cas('1 sonde muette', 'SUR', 'publication vieille de 200 s écartée, dite au journal, notification « Battery temperature unknown » ; charge : zchg lit la sonde lui-même (9999 -> santé « ntc », charge coupée)')
else:
    cas('1 sonde muette', 'PAS SUR', 'notifications %r' % notifs)

# 1b. sonde muette après un recul de l'heure (zclock-b1lte règle l'heure au
# démarrage : un recul d'une heure date la dernière publication dans le futur)
g, h = neuve()
publie(300, decalage=3600)
passes(g, h, 2)
if 'Battery temperature unknown' in notifs:
    cas('1b sonde muette, heure reculée', 'SUR', 'publication datée du futur écartée')
else:
    cas('1b sonde muette, heure reculée', 'PAS SUR',
        'publication datée d\'une heure dans le futur prise pour fraîche (time.time() - st_mtime négatif, jamais > ZC_SONDE_AGE) : la valeur figée de la sonde morte garde la main jusqu\'à une heure, sans notification')

# 2. valeur figée : la sonde publie toujours la même valeur
g, h = neuve()
passes(g, h, 360, avant=lambda: publie(300))     # une heure
cas('2 valeur figée (sonde)', 'LIMITE',
    'une heure de publications identiques (30,0 C) : rien dit (%d notification(s)). La jauge figée est couverte (la plus chaude des deux) ; une conversion de l\'ADC figée ne l\'est pas : à décider (publier aussi le brut, comparer au SoC de zthermal)' % len(notifs))

# 3a. valeur absurde côté chaud : brut de l'ADC sous la table (plus de 90 C
# ou sonde en court-circuit) : zsonde efface le fichier
r = subprocess.run(['sh', '-c', 'ZS_LIB=1 . "$1"; ntc_batterie 200; echo "[$RN]"', 'x', SONDE_SH],
                   capture_output=True, text=True)
efface = r.stdout.strip() == '[]'
g, h = neuve()
publie(None)
fin = passes(g, h, 10)
if not efface or not fin:
    cas('3a valeur absurde, côté chaud', 'SUR', 'comptée comme chaude')
else:
    cas('3a valeur absurde, côté chaud', 'PAS SUR',
        'brut 200 (< 328, plus de 90 C ou court-circuit) : zsonde EFFACE la publication, zchaleur garde la jauge figée (27,8 C) et ne coupe jamais ; seule la notification « temperature unknown » part. Le côté sûr d\'une sonde qui dit « plus chaud que la table » est l\'arrêt (deux publications de suite, comme pour 55 C)')

# 3b. valeur absurde côté froid (brut au-dessus de la table : sonde absente)
r = subprocess.run(['sh', '-c', 'ZS_LIB=1 . "$1"; ntc_batterie 4000; echo "[$RN]"', 'x', SONDE_SH],
                   capture_output=True, text=True)
if r.stdout.strip() == '[]':
    cas('3b valeur absurde, côté froid', 'SUR', 'sonde absente : rien publié, notification « temperature unknown », charge coupée par zchg (9999)')
else:
    cas('3b valeur absurde, côté froid', 'PAS SUR', 'brut 4000 converti : %r' % r.stdout)

# 3c. valeur illisible dans un fichier de /sys (octets non UTF-8)
jauge(None, brut=b'\xff\xfe\n')
g, h = neuve()
try:
    publie(600)
    g.passe()
    cas('3c valeur illisible (non UTF-8)', 'SUR', 'lue comme illisible')
except ValueError as e:
    cas('3c valeur illisible (non UTF-8)', 'PAS SUR',
        'exception %s non rattrapée dans lit() (seul OSError l\'est) : la garde meurt à chaque passe AVANT de lire la sonde (Restart=always la relance, elle remeurt) ; même à 60 C, aucun arrêt' % type(e).__name__)
jauge(278)

# 4. lecture qui bloque : « temp » de la jauge ne répond pas (bus I2C tenu)
d = os.path.join(PS, 'max170xx_battery')
os.remove(os.path.join(d, 'temp'))
os.mkfifo(os.path.join(d, 'temp'))
env = dict(os.environ, ZC_TOURS='3', ZC_PERIODE='0.1')
publie(600)
if os.path.exists(ARRETE):
    os.remove(ARRETE)
p = subprocess.Popen([sys.executable, '-I', CHALEUR], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    p.wait(timeout=4)
    bloque = False
except subprocess.TimeoutExpired:
    bloque = True
    p.kill()
    p.wait()
unite = open(os.path.join(UNITES, 'zchaleur-b1lte.service')).read()
if not bloque or 'WatchdogSec=' in unite:
    cas('4 lecture qui bloque', 'SUR', 'bornée ou surveillée')
else:
    cas('4 lecture qui bloque', 'PAS SUR',
        'une lecture de « temp » qui ne revient pas fige la garde (4 s sans passe, sonde à 60 C, aucun arrêt) ; l\'unité n\'a pas de WatchdogSec : personne ne le voit')
os.remove(os.path.join(d, 'temp'))
jauge(278)

# 5. démarrage à chaud
g, h = neuve()
publie(None)                    # zsonde pas encore passé
g.passe()
h.t += 10
fin = passes(g, h, 4, avant=lambda: publie(600))
if not fin and os.path.exists(ARRETE) and 'Phone too hot' in notifs:
    cas('5 démarrage à chaud', 'SUR', 'sonde à 60 C dès sa première publication : deux publications, notification « Phone too hot », arrêt propre (jauge figée à 27,8 C ignorée)')
else:
    cas('5 démarrage à chaud', 'PAS SUR', 'pas d\'arrêt (%r)' % notifs)

# 5b. l'arrêt échoue (systemctl refusé) : la garde sort, systemd la relance
z.ARRET = ['false']
FORCE = ARRETE + '.force'
if os.path.exists(FORCE):
    os.remove(FORCE)
g, h = neuve()
fin = passes(g, h, 3, avant=lambda: publie(600))
if fin:
    cas('5b arrêt refusé', 'PAS SUR', 'aucun arrêt demandé')
elif os.path.exists(FORCE):
    cas('5b arrêt refusé', 'SUR', 'arrêt redemandé, puis arrêt forcé (ZC_ARRET_FORCE) au troisième essai')
else:
    cas('5b arrêt refusé', 'LIMITE',
        'la garde sort (code 0), Restart=always la relance 5 s plus tard, elle redemande l\'arrêt deux passes après : nouvel essai toutes les 25 s environ, sans arrêt forcé à la fin. Recommandé : au troisième échec, « systemctl poweroff --force »')
z.ARRET = ['touch', ARRETE]

# 6. veille légère : pendant la veille, zsonde, zchaleur et zchg sont gelés
src = open(ZVEILLE).read()
if 'zsonde' in src and 'power_supply' in src:
    cas('6 pendant la veille', 'SUR', 'zveille ne dort pas câble branché ni batterie chaude')
else:
    cas('6 pendant la veille', 'PAS SUR',
        'zveille (shell 12) endort le téléphone câble branché, batterie chaude ou non : la garde, zsonde et zchg sont gelés, la charge continue sans la règle de température de la batterie (la sonde est sur l\'ADC du SoC : seul zchg l\'applique)')

print('== %d SUR, %d PAS SUR, %d LIMITE' % (constats['SUR'], constats['PAS SUR'], constats['LIMITE']))
shutil.rmtree(R, ignore_errors=True)
sys.exit(constats['PAS SUR'])
