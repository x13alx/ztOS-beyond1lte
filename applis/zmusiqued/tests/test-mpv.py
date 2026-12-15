#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Banc du vrai moteur : zmusiqued lié à libmpv, sortie « null » (pas de carte
# son, mais le temps s'écoule comme en vrai), sur de vrais fichiers de chaque
# format. Usage : test-mpv.py DOSSIER_DES_BINAIRES
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
bac = outils.Bac(moteur="libmpv")
bac.env["ZMUSIQUE_AO"] = "null"
M = bac.musique

# Un album de six morceaux d'une seconde et demie, un par format.
formats = (("flac", None), ("mp3", "libmp3lame"), ("ogg", "libvorbis"), ("opus", "libopus"), ("m4a", "aac"),
           ("wma", "wmav2"))
for i, (extension, codec) in enumerate(formats, 1):
    outils.son("%s/Album/%02d.%s" % (M, i, extension), {"title": "T%d" % i, "artist": "A", "album": "Formats",
               "track": str(i)}, codec=codec, duree=1.5)
outils.son(M + "/Long/long.flac", {"title": "Long", "artist": "A", "album": "Long"}, duree=20)
os.makedirs(M + "/Abime")
with open(M + "/Abime/abime.mp3", "wb") as f:
    f.write(os.urandom(4000))
code, lignes, fin = bac.balayer(binaire)
verifier(code == 0 and fin.get("lus") == 7, "balayage par le vrai binaire (%s)" % fin)
album = bac.sql("SELECT id FROM album WHERE tri = 'formats'")[0][0]
long_ = bac.sql("SELECT id FROM morceau WHERE titre = 'Long'")[0][0]

p = subprocess.Popen([binaire], env=bac.env, stderr=subprocess.DEVNULL)
c = outils.Client(bac.socket)
c.vider(0.1)

# Les six formats s'enchaînent, sans blanc : 6 x 1,5 s, le temps total le dit.
t0 = time.time()
r, _ = c.commande("jouer album:%d" % album)
verifier(r == "ok", "jouer l'album")
instants = []
for rang in range(6):
    e = c.attendre(lambda e, rang=rang: e["etat"] == "lecture" and e["rang"] == rang, attente=6)
    verifier(e is not None, "%s : joué" % formats[rang][0])
    if e:
        instants.append(time.time() - t0)
        verifier(1300 <= e["duree"] <= 1800, "%s : durée lue par le moteur (%s)" % (formats[rang][0], e["duree"]))
fin = c.attendre(lambda e: e["etat"] == "arret", attente=6)
total = time.time() - t0
verifier(fin is not None and fin["rang"] == 0, "fin de l'album : arrêt")
verifier(8.6 <= total <= 10.5, "six morceaux de 1,5 s : 9 s environ (%.2f s)" % total)
print("premier son : %.2f s ; enchaînements : %s" % (instants[0] if instants else -1,
                                                     " ".join("%.2f" % (b - a) for a, b in zip(instants, instants[1:]))))
verifier(bac.sql("SELECT sum(ecoutes) FROM morceau WHERE album_id = ?", (album,))[0][0] == 6, "six écoutes comptées")

# Pause, position, sauts, vitesses sur un morceau de 20 s.
c.commande("jouer morceaux:%d" % long_)
e = c.attendre(lambda e: e["etat"] == "lecture")
verifier(e is not None and 19000 <= e["duree"] <= 21000, "durée du morceau long (%s)" % e)
c.commande("position 10000")
time.sleep(0.3)
e = c.etat()
verifier(10000 <= e["pos"] <= 10900, "position 10 s (%s)" % e["pos"])
c.commande("pause")
e = c.attendre(lambda e: e["etat"] == "pause")
time.sleep(0.3)
verifier(e is not None and abs(c.etat()["pos"] - e["pos"]) < 50, "en pause la position ne bouge plus")
c.commande("reprendre")
c.attendre(lambda e: e["etat"] == "lecture")
c.commande("saut -5000")
time.sleep(0.3)
e = c.etat()
verifier(5000 <= e["pos"] <= 6500, "saut de -5 s (%s)" % e["pos"])
c.commande("vitesse 4")
a = c.etat()
time.sleep(1.0)
b = c.etat()
verifier(3300 <= b["pos"] - a["pos"] <= 4700, "x4 : 4 s de morceau en 1 s (%d)" % (b["pos"] - a["pos"]))
c.commande("vitesse -2")
a = c.etat()
time.sleep(1.0)
b = c.etat()
verifier(-2900 <= b["pos"] - a["pos"] <= -1200, "recul x2 : -2 s en 1 s (%d)" % (b["pos"] - a["pos"]))
c.commande("vitesse 1")

# Répétition d'un seul morceau : on y reste.
c.commande("repetition un")
c.commande("position 19500")
time.sleep(1.2)
e = c.etat()
verifier(e["etat"] == "lecture" and e["pos"] < 2000, "répétition d'un seul : le morceau recommence (%s)" % e)
c.commande("repetition non")

# Un fichier abîmé est annoncé et sauté.
c.commande("fichier %s/Abime/abime.mp3" % M)
c.commande("fichier+ %s/Album/01.flac" % M)
vu, erreur = None, None
limite = time.time() + 6
while time.time() < limite and not vu:
    l = c.ligne(1.0)
    if l is None:
        continue
    if l.startswith("erreur "):
        erreur = l
    e = outils.etat(l)
    if e and e["etat"] == "lecture" and e["rang"] == 1:
        vu = e
verifier(erreur is not None and vu is not None, "fichier abîmé : erreur annoncée, morceau suivant joué (%s)" % erreur)

# Mémoire du démon, moteur chargé puis rendu (pour mémoire : PC x86-64, pas le téléphone).
def memoire():
    with open("/proc/%d/status" % p.pid) as f:
        return {l.split(":")[0]: l.split()[1] for l in f if l.startswith(("VmRSS", "Threads"))}

charge = memoire()
c.commande("arret")
c.attendre(lambda e: e["etat"] == "arret")
time.sleep(0.3)
rendu = memoire()
print("mémoire résidente : %s Ko et %s fils moteur chargé, %s Ko et %s fil moteur rendu (x86-64)" %
      (charge["VmRSS"], charge["Threads"], rendu["VmRSS"], rendu["Threads"]))
verifier(int(rendu["Threads"]) == 1, "moteur rendu : un seul fil (%s)" % rendu["Threads"])

c.commande("quitter")
verifier(p.wait(timeout=5) == 0, "sortie 0")
c.fermer()
bac.fermer()
outils.bilan("test-mpv")
