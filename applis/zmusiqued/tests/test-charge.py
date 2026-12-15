#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/zmusiqued/tests : essai de charge et de reprise (suite 1 du
# shell 24). Une bibliothèque de NOMBRE vrais fichiers (MP3 étiquetés) :
# balayage (premier et second passage), recherche, file d'attente de toute la
# bibliothèque, mémoire du démon ; puis le démon tué net (SIGKILL) en pleine
# lecture et relancé : il doit retrouver la file, le morceau et la position.
# Usage : test-charge.py DOSSIER_DU_BINAIRE [NOMBRE]   (20 000 par défaut, ~30 s)
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import shutil
import signal
import sqlite3
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
nombre = int(sys.argv[2]) if len(sys.argv) > 2 else 20000
bac = outils.Bac()
M = bac.musique
mesures = []


def note(texte):
    mesures.append(texte)
    print("  mesure : " + texte)


def memoire(pid):
    with open("/proc/%d/status" % pid) as f:
        return {l.split(":")[0]: int(l.split()[1]) for l in f if l.startswith(("VmRSS", "VmHWM", "RssAnon"))}


# ---- la bibliothèque : 40 modèles recopiés, rangés en 400 albums de 25 artistes ----
t = time.time()
modeles = []
for i in range(40):
    m = os.path.join(bac.racine, "modele-%d.mp3" % i)
    outils.son(m, {"title": "Titre %d" % i, "artist": "Artiste %d" % (i % 25), "album": "Album %d" % i,
               "track": str(i + 1), "date": str(1980 + i)}, codec="libmp3lame", duree=2)
    modeles.append(m)
for n in range(nombre):
    d = "%s/Artiste %d/Album %d" % (M, n % 25, n % 400)
    os.makedirs(d, exist_ok=True)
    shutil.copy(modeles[n % 40], "%s/%05d.mp3" % (d, n))
print("bibliothèque d'essai : %d fichiers en %.1f s" % (nombre, time.time() - t))

# ---- balayage ----
t = time.time()
code, lignes, fin = bac.balayer(binaire)
premier = time.time() - t
verifier(code == 0 and fin.get("vus") == nombre and fin.get("lus") == nombre and fin.get("erreurs") == 0,
         "premier balayage : %d vus, %d lus, 0 erreur (%s)" % (nombre, nombre, fin))
note("premier balayage de %d fichiers : %.2f s (%.2f ms par fichier)" % (nombre, premier, premier * 1000 / nombre))
t = time.time()
code, lignes, fin = bac.balayer(binaire)
second = time.time() - t
verifier(code == 0 and fin.get("inchanges") == nombre and fin.get("lus") == 0, "second balayage : rien relu (%s)" % fin)
note("second balayage, rien de changé : %.2f s" % second)
note("base : %d Ko" % (os.path.getsize(bac.base) // 1024))
verifier(bac.sql("SELECT count(*) FROM morceau")[0][0] == nombre, "%d morceaux en base" % nombre)

# ---- recherche, comme l'interface la fait (LIKE sur les clés de tri) ----
with sqlite3.connect(bac.base) as db:
    for mot in ("titre 1", "artiste 7", "album 39", "absent"):
        t = time.time()
        motif = "%" + mot + "%"
        n = db.execute("SELECT count(*) FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id"
                       " WHERE m.tri LIKE ?1 OR ar.tri LIKE ?1", (motif,)).fetchone()[0]
        n += db.execute("SELECT count(*) FROM album WHERE tri LIKE ?", (motif,)).fetchone()[0]
        ms = (time.time() - t) * 1000
        verifier(ms < 200, "recherche « %s » en moins de 200 ms (%.1f ms)" % (mot, ms))
        note("recherche « %s » : %d résultats en %.1f ms" % (mot, n, ms))
    t = time.time()
    db.execute("SELECT m.id, m.titre, ar.nom FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id"
               " ORDER BY m.tri, m.id").fetchall()
    note("liste triée de tous les morceaux (onglet « morceaux ») : %.1f ms" % ((time.time() - t) * 1000))

# ---- le démon : la bibliothèque entière dans la file ----
env = dict(bac.env)
env["ZMUSIQUE_FAUX_DUREE_MS"] = "180000"
env["ZMUSIQUE_DELAI_SAUVEGARDE_MS"] = "300"	# reprise écrite souvent : le banc n'attend pas 15 s
p = subprocess.Popen([binaire], env=env, stderr=subprocess.DEVNULL)
c = outils.Client(bac.socket)
c.vider(0.1)
repos = memoire(p.pid)
t = time.time()
r, _ = c.commande("jouer tout 0", attente=20)
ms = (time.time() - t) * 1000
e = c.etat()
verifier(r == "ok" and e is not None and e["n"] == nombre, "file de toute la bibliothèque : %d morceaux (%s)" % (nombre, e and e["n"]))
note("« jouer tout » (%d morceaux dans la file, écrite en base) : %.0f ms" % (nombre, ms))
verifier(bac.sql("SELECT count(*) FROM file")[0][0] == nombre, "la file est en base, entière")
# (le démon traite une commande en entier, base comprise, avant de répondre « ok » :
# le temps jusqu'à la réponse est celui de la commande)
t = time.time()
r, _ = c.commande("aleatoire 1", attente=20)
ms = (time.time() - t) * 1000
verifier(r == "ok" and c.etat()["alea"] == 1, "aléatoire sur toute la file")
note("aléatoire sur %d morceaux (ordre tiré, file réécrite en base) : %.0f ms" % (nombre, ms))
c.commande("aleatoire 0", attente=20)
dernier = bac.sql("SELECT chemin FROM file WHERE rang = ?", (nombre - 1,))[0][0]
t = time.time()
r, _ = c.commande("deplacer %d 0" % (nombre - 1), attente=20)
ms = (time.time() - t) * 1000
verifier(r == "ok" and bac.sql("SELECT chemin FROM file WHERE rang = 0")[0][0] == dernier,
         "déplacer le dernier morceau en tête : fait, en base")
note("déplacer le dernier morceau en tête (file réécrite) : %.0f ms" % ms)
plein = memoire(p.pid)
note("mémoire du démon (faux moteur, x86-64) : %d Ko au repos, %d Ko avec la file de %d (pic %d Ko)" %
     (repos["VmRSS"], plein["VmRSS"], nombre, plein["VmHWM"]))
verifier(plein["RssAnon"] - repos["RssAnon"] < 64 * 1024, "la file de %d ne coûte pas plus de 64 Mo (%d Ko)" %
         (nombre, plein["RssAnon"] - repos["RssAnon"]))

# ---- coupure : le démon tué net en pleine lecture, puis relancé ----
c.commande("aller 12345")
c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 12345, attente=5)
c.commande("position 61000")
time.sleep(1.2)		# au moins une écriture de la reprise (toutes les 300 ms ici)
avant = c.etat()
os.kill(p.pid, signal.SIGKILL)
p.wait(timeout=5)
c.fermer()
verifier(os.path.exists(bac.socket), "tué net : le socket reste derrière lui (le suivant doit s'en sortir)")
t = time.time()
p = subprocess.Popen([binaire], env=env, stderr=subprocess.DEVNULL)
c = outils.Client(bac.socket, attente=10)
e = c.attendre(lambda e: True, attente=10)
note("relance après une coupure : premier état en %.0f ms" % ((time.time() - t) * 1000))
verifier(e is not None and e["n"] == nombre, "après la coupure : la file entière est retrouvée (%s)" % (e and e["n"]))
verifier(e is not None and e["rang"] == avant["rang"] and e["morceau"] == avant["morceau"],
         "après la coupure : même morceau (rang %s, morceau %s)" % (e and e["rang"], e and e["morceau"]))
verifier(e is not None and e["etat"] == "pause" and abs(e["pos"] - avant["pos"]) < 1500,
         "après la coupure : en pause, à la position d'avant à 1,5 s près (%s contre %s)" % (e and e["pos"], avant["pos"]))
r, _ = c.commande("reprendre")
verifier(r == "ok" and c.attendre(lambda e: e["etat"] == "lecture") is not None, "après la coupure : la lecture reprend")
with sqlite3.connect(bac.base) as db:
    verifier(db.execute("PRAGMA integrity_check").fetchone()[0] == "ok", "la base est intègre après la coupure")
c.commande("quitter")
verifier(p.wait(timeout=10) == 0, "sortie propre")
c.fermer()

print("\n".join(["mesures :"] + mesures))
bac.fermer()
outils.bilan("test-charge")
