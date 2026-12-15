#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-13
# Essai à vide de zchaleur-b1lte (WSL, quelques secondes) : fausse jauge du
# noyau, faux /proc, vraie file (FIFO) de ztMETRO, faux vibreur, fausse
# commande d'arrêt. Aucun accès matériel.
import importlib.machinery
import importlib.util
import os
import shutil
import struct
import sys
import tempfile
import time

ICI = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(ICI, '..', 'devices', 'samsung-beyond1lte', 'overlay', 'usr', 'local', 'sbin', 'zchaleur-b1lte')
R = tempfile.mkdtemp(prefix='zchaleur-')
PS = os.path.join(R, 'ps')
PROC = os.path.join(R, 'proc')
RUNU = os.path.join(R, 'run', 'user', '1000')
ARRETE = os.path.join(R, 'arrete')
SONDE = os.path.join(R, 'zsonde', 'batterie')
os.makedirs(os.path.dirname(SONDE))
for d in (PS, PROC, RUNU):
    os.makedirs(d)
with open(os.path.join(R, 'cmdline'), 'w') as f:
    f.write('console=ttySAC0 zboot.chg=reel\n')
os.environ.update(ZC_SONDE=SONDE, ZC_SONDE_AGE='90', ZC_PS=PS, ZC_PROC=PROC, ZC_CMDLINE=os.path.join(R, 'cmdline'),
                  ZC_CTL=os.path.join(R, 'run', 'user', '*', 'ztmetro.ctl'),
                  ZC_INPUT=os.path.join(R, 'input'), ZC_DEV=os.path.join(R, 'dev'),
                  ZC_KMSG=os.path.join(R, 'kmsg'), ZC_ARRET='touch ' + ARRETE,
                  ZC_DELAI='0', ZC_GRACE='60', ZC_RAPPEL='300')
loader = importlib.machinery.SourceFileLoader('zchaleur', SCRIPT)
spec = importlib.util.spec_from_loader('zchaleur', loader)
z = importlib.util.module_from_spec(spec)
loader.exec_module(z)

ok = ko = 0


def verifie(c, texte):
    global ok, ko
    if c:
        ok += 1
        print('OK  ' + texte)
    else:
        ko += 1
        print('KO  ' + texte)


def batterie(temp, nom='max170xx_battery', typ='Battery'):
    d = os.path.join(PS, nom)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, 'type'), 'w') as f:
        f.write(typ + '\n')
    p = os.path.join(d, 'temp')
    if temp is None:
        if os.path.exists(p):
            os.remove(p)
    else:
        with open(p, 'w') as f:
            f.write('%s\n' % temp)


def sonde(valeur, age=0):
    """La publication de zsonde-b1lte : valeur (None : fichier ôté), vieille
    de « age » secondes. Chaque appel est une NOUVELLE publication."""
    if valeur is None:
        if os.path.exists(SONDE):
            os.remove(SONDE)
        return
    with open(SONDE, 'w') as f:
        f.write('%s\n' % valeur)
    sonde.n += 1
    t = time.time() - age
    os.utime(SONDE, ns=(int(t * 1e9) + sonde.n, int(t * 1e9) + sonde.n))


sonde.n = 0


def processus(pid, comm):
    d = os.path.join(PROC, str(pid))
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, 'comm'), 'w') as f:
        f.write(comm + '\n')


vibrations = []
z.vibre = lambda ms: vibrations.append(ms) or True
journal = []
_dit = z.dit
z.dit = lambda t: journal.append(t) or _dit(t)


class Horloge:
    t = 1000.0

    def __call__(self):
        return self.t


def file_ctl():
    p = os.path.join(RUNU, 'ztmetro.ctl')
    if not os.path.exists(p):
        os.mkfifo(p, 0o600)
    return os.open(p, os.O_RDONLY | os.O_NONBLOCK)


def lu(fd):
    try:
        return os.read(fd, 65536).decode()
    except BlockingIOError:
        return ''


# 0. structures du noyau (arm64)
verifie(len(struct.pack('<HhHHHHH2x', 0, 0, 0, 0, 0, 0, 0) + struct.pack('<HH', 0, 0) + bytes(28)) == 48
        and len(struct.pack('<qqHHi', 0, 0, 0, 0, 0)) == 24 and z.EVIOCSFF == 0x40304580,
        'ff_effect 48 octets, input_event 24, EVIOCSFF = _IOW(E, 0x80, 48)')

# (0.6 : une sonde fraîche et tiède ; la jauge, plus chaude, décide comme avant)
sonde(250)
# 1. sans file de ztMETRO : écrire ne bloque pas, la notification est gardée
batterie(300)
processus(1, 'systemd')
processus(812, 'zthermal')
h = Horloge()
g = z.Garde(horloge=h)
verifie(g.passe() and not vibrations and g.a_dire is None, '30,0 C : rien')
batterie(452)
g.passe()
verifie(vibrations == [800] and g.a_dire == z.CHAUD and any('gardee' in l for l in journal),
        '45,2 C sans file : vibration, notification gardee (pas de blocage)')
r = file_ctl()
h.t += 10
g.passe()
m = lu(r)
verifie(m == 'notify Phone is hot|' + z.CHAUD[1] + '\n' and g.a_dire is None and vibrations == [800],
        'file ouverte ensuite : notification remise une fois, pas de nouvelle vibration')
# 2. rappel et hystérésis
h.t += 100
batterie(460)
g.passe()
verifie(lu(r) == '' and vibrations == [800], '46,0 C 100 s plus tard : pas de rappel')
h.t += 300
g.passe()
verifie(lu(r).startswith('notify Phone is hot|') and vibrations == [800, 800], 'apres 300 s : rappel et vibration')
batterie(435)
h.t += 10
g.passe()
verifie(g.alerte, '43,5 C : alerte gardee (hysteresis 2,0 C)')
batterie(429)
h.t += 10
g.passe()
verifie(not g.alerte and any('fin de l alerte' in l for l in journal), '42,9 C : fin de l alerte')
batterie(450)
h.t += 10
g.passe()
verifie(g.alerte and lu(r).startswith('notify Phone is hot|') and vibrations[-1] == 800, '45,0 C de nouveau : nouvelle alerte')
# 3. coupure : une lecture seule ne coupe pas, deux de suite oui
batterie(560)
h.t += 10
verifie(g.passe() and not os.path.exists(ARRETE), '56,0 C une fois : pas d arret')
batterie(540)
h.t += 10
verifie(g.passe() and g.chauds == 0, '54,0 C ensuite : compte remis a zero')
batterie(551)
h.t += 10
g.passe()
batterie(553)
h.t += 10
fin = g.passe()
m = lu(r)
verifie(fin is False and os.path.exists(ARRETE) and 'notify Phone too hot|' + z.TROP_CHAUD[1] in m
        and vibrations[-1] == 1500 and any(l.startswith('ARRET') for l in journal),
        '55,1 puis 55,3 C : message, vibration longue, arret propre')
os.remove(ARRETE)
# 4. valeurs douteuses : jamais d'arrêt
sonde(None)
g = z.Garde(horloge=h)
for v, quoi in (('abc', 'illisible'), (1200, 'hors plage'), (None, 'absente')):
    batterie(v)
    n = len(journal)
    g.passe()
    g.passe()
    verifie(not os.path.exists(ARRETE) and len([l for l in journal[n:] if 'inconnue' in l]) == 1,
            'temperature %s : rien ne s eteint, dit une fois' % quoi)
batterie(310)
g.passe()
verifie(any('relue' in l for l in journal), 'temperature relue : dit')
batterie(700, nom='ac', typ='Mains')
verifie(z.temperature() == (310, 'max170xx_battery'), 'seule la batterie (type Battery) compte')
shutil.rmtree(os.path.join(PS, 'ac'))
# 5. zthermal
sonde(250)
h.t = 5000.0
g = z.Garde(horloge=h)
shutil.rmtree(os.path.join(PROC, '812'))
lu(r)
g.passe()
verifie(not g.sans_garde and lu(r) == '', 'zthermal absent avant 60 s : rien (delai de grace)')
h.t += 60
g.passe()
m = lu(r)
verifie(g.sans_garde and m == 'notify Thermal guard not running|' + z.SANS_GARDE[1] + '\n',
        'zthermal absent apres 60 s : notification')
h.t += 10
g.passe()
verifie(lu(r) == '', 'absence deja signalee : une seule fois')
processus(915, 'zthermal')
h.t += 10
g.passe()
verifie(not g.sans_garde and any('de nouveau' in l for l in journal), 'zthermal revenu : note')
shutil.rmtree(os.path.join(PROC, '915'))
with open(os.path.join(R, 'cmdline'), 'w') as f:
    f.write('zboot.thermal=off\n')
h.t += 10
g.passe()
verifie(any('zboot.thermal=off' in l for l in journal) and lu(r).startswith('notify Thermal guard not running|'),
        'zboot.thermal=off : signale aussi')
# 6. le vrai vibre() sans vibreur : dit, ne plante pas
os.makedirs(os.path.join(R, 'input', 'event3', 'device'))
with open(os.path.join(R, 'input', 'event3', 'device', 'name'), 'w') as f:
    f.write('gpio-keys\n')
verifie(z.vibreur() is None, 'pas de max77693-haptic : pas de vibreur')
with open(os.path.join(R, 'input', 'event3', 'device', 'name'), 'w') as f:
    f.write('max77693-haptic\n')
verifie(z.vibreur() == os.path.join(R, 'dev', 'event3'), 'max77693-haptic trouve : /dev/input/event3')
# 7. la sonde de la batterie (0.6, 2026-12-14) : la jauge figée à 27,8 C
with open(os.path.join(R, 'cmdline'), 'w') as f:
    f.write('zboot.chg=reel\n')
processus(812, 'zthermal')
batterie(278)
lu(r)
h.t = 9000.0
g = z.Garde(horloge=h)
n = len(vibrations)
sonde(300)
verifie(g.passe() and len(vibrations) == n and not g.alerte, 'jauge 27,8 C, sonde 30,0 C : rien')
sonde(455)
h.t += 10
g.passe()
verifie(g.alerte and lu(r).startswith('notify Phone is hot|') and vibrations[n:] == [800],
        'jauge figee a 27,8 C, sonde a 45,5 C : alerte (la sonde decide)')
sonde(560)
h.t += 10
verifie(g.passe() and g.chauds == 1 and not os.path.exists(ARRETE), 'sonde a 56,0 C, une publication : pas d arret')
for _ in range(3):
    h.t += 10
    g.passe()
verifie(g.chauds == 1 and not os.path.exists(ARRETE),
        'la meme publication relue trois fois : toujours une seule lecture chaude, pas d arret')
sonde(562)
h.t += 10
fin = g.passe()
verifie(fin is False and os.path.exists(ARRETE) and 'notify Phone too hot|' in lu(r),
        'deuxieme publication a 56,2 C : arret propre')
os.remove(ARRETE)
g = z.Garde(horloge=h)
sonde(560)
g.passe()
sonde(540)
h.t += 10
g.passe()
sonde(560)
h.t += 10
verifie(g.passe() and g.chauds == 1 and not os.path.exists(ARRETE),
        '56,0 puis 54,0 puis 56,0 C : compte remis a zero entre les deux')
# la sonde plus froide que la jauge : la jauge decide (la plus chaude des deux)
g = z.Garde(horloge=h)
sonde(300)
batterie(460)
n = len(vibrations)
g.passe()
verifie(g.alerte and vibrations[n:] == [800], 'sonde 30,0 C, jauge 46,0 C : alerte (la plus chaude des deux)')
batterie(278)
lu(r)
# sonde absente, vieille, illisible, hors plage : dit une fois, jamais d arret, notification apres le delai
for prepare, quoi in ((lambda: sonde(None), 'absente'), (lambda: sonde(600, age=200), 'vieille de 200 s a 60,0 C'),
                      (lambda: sonde('abc'), 'illisible'), (lambda: sonde(1500), 'hors plage')):
    h.t += 1000
    g = z.Garde(horloge=h)
    prepare()
    nj = len(journal)
    g.passe()
    h.t += 10
    g.passe()
    dits = [l for l in journal[nj:] if 'sonde de la batterie non lue' in l]
    avant = lu(r)
    h.t += 60
    g.passe()
    m = lu(r)
    h.t += 10
    g.passe()
    verifie(len(dits) == 1 and not os.path.exists(ARRETE) and not g.alerte and avant == ''
            and m == 'notify Battery temperature unknown|' + z.SANS_SONDE[1] + '\n' and lu(r) == '',
            'sonde %s : dite une fois, rien ne s eteint, notification apres 60 s, une seule' % quoi)
sonde(310)
h.t += 10
g.passe()
verifie(not g.sans_sonde and any('de nouveau lue' in l for l in journal), 'sonde revenue : notee')
# sans jauge du tout : la sonde suffit
shutil.rmtree(os.path.join(PS, 'max170xx_battery'))
g = z.Garde(horloge=h)
sonde(470)
n = len(vibrations)
g.passe()
verifie(g.alerte and vibrations[n:] == [800] and g.illisible is None, 'sans jauge du noyau : la sonde suffit (47,0 C, alerte)')
os.close(r)
shutil.rmtree(R)
print('== %d OK, %d KO' % (ok, ko))
sys.exit(1 if ko else 0)
