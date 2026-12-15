#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Mesure (pas un banc) : durée du balayage et de la recherche sur une grande
# bibliothèque fabriquée. Usage : mesure-balayage.py DOSSIER_DES_BINAIRES [NOMBRE]
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14. Étude : etude-06-musique.md § 3.4, 3.5
# (« durée sur 5 000 fichiers : non mesurée », « LIKE sur 10 000 lignes : à mesurer »).

import os
import shutil
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils

binaire = os.path.join(sys.argv[1], "zmusiqued")
nombre = int(sys.argv[2]) if len(sys.argv) > 2 else 5000
bac = outils.Bac()
M = bac.musique

# Vingt modèles (artistes et albums différents), recopiés : les étiquettes sont
# lues pour chaque copie, comme sur une vraie bibliothèque.
modeles = []
for i in range(20):
    m = os.path.join(bac.racine, "modele-%d.mp3" % i)
    outils.son(m, {"title": "Titre %d" % i, "artist": "Artiste %d" % (i % 7), "album": "Album %d" % i,
               "track": str(i + 1), "date": str(1990 + i)}, codec="libmp3lame", duree=3)
    modeles.append(m)
for n in range(nombre):
    d = "%s/Artiste %d/Album %d" % (M, n % 7, n % 250)
    os.makedirs(d, exist_ok=True)
    shutil.copy(modeles[n % 20], "%s/%05d.mp3" % (d, n))

t = time.time()
code, lignes, fin = bac.balayer(binaire)
premier = time.time() - t
t = time.time()
bac.balayer(binaire)
second = time.time() - t
print("%d fichiers : premier balayage %.2f s (%.2f ms par fichier), second %.2f s ; %s" %
      (nombre, premier, premier * 1000 / nombre, second, fin))
print("base : %d Ko" % (os.path.getsize(bac.base) // 1024))

with outils.sqlite3.connect(bac.base) as db:
    for mot in ("titre 1", "album 24", "absent"):
        t = time.time()
        r = db.execute("SELECT count(*) FROM morceau m JOIN artiste a ON a.id = m.artiste_id"
                       " LEFT JOIN album al ON al.id = m.album_id"
                       " WHERE m.tri LIKE ?1 OR a.tri LIKE ?1 OR al.tri LIKE ?1", ("%" + mot + "%",)).fetchone()[0]
        print("recherche « %s » : %d résultats en %.1f ms" % (mot, r, (time.time() - t) * 1000))
    t = time.time()
    db.execute("SELECT id, titre FROM morceau ORDER BY tri").fetchall()
    print("liste triée de tous les morceaux : %.1f ms" % ((time.time() - t) * 1000))
bac.fermer()
