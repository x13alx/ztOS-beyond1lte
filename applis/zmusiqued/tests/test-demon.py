#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Banc du démon de lecture, par son socket, avec le faux moteur (pas de son,
# un morceau dure ZMUSIQUE_FAUX_DUREE_MS). Usage : test-demon.py DOSSIER_DES_BINAIRES
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import signal
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
bac = outils.Bac()
M = bac.musique

# La base est créée par un balayage à vide, puis remplie à la main : le faux
# moteur ne lit pas les fichiers, il veut seulement qu'ils existent.
bac.balayer(binaire)
for i in range(1, 8):
    open("%s/%d.flac" % (M, i), "w").close()
open(M + "/casse-1.flac", "w").close()
open(M + "/casse-2.flac", "w").close()
open(M + "/casse-3.flac", "w").close()
open(bac.racine + "/Hors bibliothèque.ogg", "w").close()
with outils.sqlite3.connect(bac.base) as db:
    d = db.execute("SELECT id FROM dossier").fetchone()[0]
    db.execute("INSERT INTO artiste (id, nom, tri) VALUES (1, 'A', 'a')")
    db.execute("INSERT INTO album (id, titre, tri, artiste_id) VALUES (1, 'Un', 'un', 1), (2, 'Deux', 'deux', 1),"
               " (3, 'Abîmé', 'abime', 1)")
    lignes = [(i, "%s/%d.flac" % (M, i), "t%d" % i, 1 if i <= 3 else 2, i) for i in range(1, 8)]
    lignes += [(10 + i, "%s/casse-%d.flac" % (M, i), "c%d" % i, 3, i) for i in range(1, 4)]
    for (i, chemin, titre, album, piste) in lignes:
        db.execute("INSERT INTO morceau (id, dossier_id, chemin, taille, modifie_le, vu_le, titre, tri, artiste_id,"
                   " album_id, piste, duree_ms, ajoute_le) VALUES (?, ?, ?, 0, 0, 1, ?, ?, 1, ?, ?, 0, 1)",
                   (i, d, chemin, titre, titre, album, piste))


def demarrer(duree, **delais):
    env = dict(bac.env)
    env["ZMUSIQUE_FAUX_DUREE_MS"] = str(duree)
    for cle, valeur in delais.items():
        env["ZMUSIQUE_DELAI_%s_MS" % cle.upper()] = str(valeur)
    p = subprocess.Popen([binaire], env=env, stderr=subprocess.DEVNULL)
    return p, outils.Client(bac.socket)


def ok(c, commande):
    r, ev = c.commande(commande)
    verifier(r == "ok", "« %s » accepté (%s)" % (commande, r))
    return ev


def file_en_base():
    return [r[0] for r in bac.sql("SELECT morceau_id FROM file ORDER BY rang")]


# ================================================= séance 1 : la file s'écoule (morceaux de 300 ms)
p, c = demarrer(300)
e = outils.etat(c.ligne())
f = c.ligne()
verifier(e and e["etat"] == "arret" and e["rang"] == -1 and e["n"] == 0, "au départ : arrêt, file vide (%s)" % e)
verifier(f and f.startswith("file "), "la file est annoncée à la connexion (%s)" % f)

# Un second démon s'efface devant le premier.
r = subprocess.run([binaire], env=bac.env, timeout=5)
verifier(r.returncode == 3, "second démon : sortie 3 (%d)" % r.returncode)

t0 = time.time()
ev = ok(c, "jouer album:1")
verifier(any(l.startswith("file ") and " n=3 " in l for l in ev), "la file de 3 morceaux est annoncée (%s)" % ev)
verifier(file_en_base() == [1, 2, 3], "elle est dans la base")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 0) is not None, "lecture du rang 0")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 1) is not None, "enchaînement sur le rang 1")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 2) is not None, "puis le rang 2")
fin = c.attendre(lambda e: e["etat"] == "arret")
verifier(fin is not None and fin["rang"] == 0 and fin["pos"] == 0, "fin de file : arrêt, retour au premier (%s)" % fin)
verifier(0.8 < time.time() - t0 < 1.6, "trois morceaux de 300 ms en 0,9 s environ (%.2f s)" % (time.time() - t0))
verifier(bac.sql("SELECT sum(ecoutes) FROM morceau WHERE id <= 3")[0][0] == 3, "trois écoutes comptées")
verifier(bac.sql("SELECT rang, position_ms FROM reprise")[0] == (0, 0), "reprise : rang 0, position 0")

# Répétition de la file, puis d'un seul morceau.
ok(c, "repetition tout")
ok(c, "jouer album:1 2")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 2) is not None, "départ au rang 2")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 0) is not None, "répétition : retour au rang 0")
ok(c, "repetition un")
c.vider(0.9)
e = c.etat()
verifier(e["etat"] == "lecture" and e["rang"] == 0 and e["rep"] == "un", "répétition d'un seul : on y reste (%s)" % e)
ok(c, "repetition non")

# Suivant et précédent.
ok(c, "jouer album:2")      # 4, 5, 6, 7
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 0) is not None, "album 2 lancé")
ok(c, "suivant")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 1) is not None, "suivant : rang 1")
ok(c, "precedent")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 0) is not None, "précédent : rang 0")
ok(c, "aller 3")
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 3) is not None, "aller 3")
ok(c, "suivant")            # au bout de la file, le bouton boucle
verifier(c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 0) is not None, "suivant au bout : rang 0")

# Morceaux illisibles : un seul est sauté ; trois à la suite arrêtent la lecture.
ok(c, "jouer morceaux:1,11,2")
erreurs, vu = [], None
fin = time.time() + 3
while time.time() < fin:
    l = c.ligne(0.5)
    if l is None:
        break
    if l.startswith("erreur "):
        erreurs.append(l)
    e = outils.etat(l)
    if e and e["etat"] == "lecture" and e["rang"] == 2:
        vu = e
        break
verifier(len(erreurs) == 1 and erreurs[0].endswith("\t%s/casse-1.flac" % M), "une erreur annoncée (%s)" % erreurs)
verifier(vu is not None, "le morceau illisible est sauté")
c.attendre(lambda e: e["etat"] == "arret")
ok(c, "jouer album:3")
lignes = []
fin = time.time() + 3
while time.time() < fin:
    l = c.ligne(0.5)
    if l is None:
        break
    lignes.append(l)
    if l.startswith("etat arret"):
        break
verifier(sum(1 for l in lignes if l.startswith("erreur ")) == 3 and lignes[-1].startswith("etat arret"),
         "trois illisibles à la suite : arrêt (%s)" % lignes[-2:])

# La file : ajouter, ensuite, retirer, déplacer, aléatoire, vider.
ok(c, "jouer morceaux:1,2,3 1")
c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 1)
ok(c, "pause")
c.attendre(lambda e: e["etat"] == "pause")
ok(c, "ensuite morceaux:7")
verifier(file_en_base() == [1, 2, 7, 3], "ensuite : juste après le courant (%s)" % file_en_base())
ok(c, "ajouter album:2")
verifier(file_en_base() == [1, 2, 7, 3, 4, 5, 6, 7], "ajouter : à la fin (%s)" % file_en_base())
ok(c, "retirer 0")
e = c.etat()
verifier(file_en_base() == [2, 7, 3, 4, 5, 6, 7] and e["rang"] == 0 and e["morceau"] == 2,
         "retirer avant le courant : il reste le courant (%s, %s)" % (file_en_base(), e))
ok(c, "deplacer 0 2")
e = c.etat()
verifier(file_en_base() == [7, 3, 2, 4, 5, 6, 7] and e["rang"] == 2 and e["morceau"] == 2,
         "déplacer le courant : il le reste (%s, %s)" % (file_en_base(), e))
version = e["file"]
ok(c, "aleatoire 1")
e = c.etat()
places = [r[0] for r in bac.sql("SELECT rang_alea FROM file ORDER BY rang")]
verifier(e["alea"] == 1 and e["morceau"] == 2 and e["file"] > version and sorted(places) == list(range(7))
         and places[2] == 0, "aléatoire : une permutation, le courant en tête (%s, %s)" % (e, places))
ok(c, "aleatoire 0")
ok(c, "retirer 2")          # le courant, en pause : arrêt sur le suivant
e = c.etat()
verifier(e["etat"] == "arret" and e["morceau"] == 4, "retirer le courant en pause : arrêt sur le suivant (%s)" % e)
ok(c, "vider")
e = c.etat()
verifier(e["n"] == 0 and e["rang"] == -1 and file_en_base() == [], "vider (%s)" % e)

# Un fichier hors bibliothèque.
ok(c, "fichier %s/Hors bibliothèque.ogg" % bac.racine)
e = c.attendre(lambda e: e["etat"] == "lecture")
verifier(e is not None and e["morceau"] == 0, "fichier hors bibliothèque : joué, sans identifiant (%s)" % e)
verifier(bac.sql("SELECT morceau_id, titre FROM file") == [(None, "Hors bibliothèque")], "son titre est dans la file")
c.attendre(lambda e: e["etat"] == "arret")
ok(c, "fichier+ %s/1.flac" % M)
verifier(bac.sql("SELECT morceau_id FROM file ORDER BY rang") == [(None,), (1,)], "fichier+ : ajouté, reconnu")

# Refus.
for commande, debut in (("danser", "refus commande inconnue"), ("jouer", "refus origine attendue"),
                        ("jouer nimporte", "refus origine inconnue"), ("jouer album:999", "refus rien"),
                        ("aller 99", "refus rang"), ("vitesse 3", "refus vitesse"), ("repetition souvent", "refus non"),
                        ("fichier relatif.mp3", "refus chemin"), ("retirer", "refus rang")):
    r, _ = c.commande(commande)
    verifier(r is not None and r.startswith(debut), "« %s » refusé (%s)" % (commande, r))

ok(c, "quitter")
verifier(p.wait(timeout=5) == 0 and not os.path.exists(bac.socket), "quitter : sortie 0, socket retiré")
c.fermer()

# ================================================= séance 2 : pause, sauts, vitesses (morceaux de 8 s)
p, c = demarrer(8000, liberation=600, sortie=700, sauvegarde=400)
e = outils.etat(c.ligne())
verifier(e["n"] == 2 and e["etat"] == "pause", "file retrouvée d'une séance à l'autre, en pause (%s)" % e)
ok(c, "jouer album:2")
e = c.attendre(lambda e: e["etat"] == "lecture")
verifier(e is not None and e["duree"] == 8000, "durée donnée par le moteur (%s)" % e)
time.sleep(0.3)
a = c.etat()
verifier(250 <= a["pos"] <= 600, "la position avance (%s)" % a)
# Pas de tic : la position se calcule de pos et de a.
maintenant = int(time.clock_gettime(time.CLOCK_MONOTONIC) * 1000)
verifier(abs(maintenant - a["a"]) < 200, "« a » est l'horloge monotone du moment (%d, %d)" % (maintenant, a["a"]))

ok(c, "pause")
e = c.attendre(lambda e: e["etat"] == "pause")
time.sleep(0.2)
verifier(e is not None and c.etat()["pos"] == e["pos"], "en pause la position ne bouge plus")
ok(c, "position 5000")
e = c.etat()
verifier(e["etat"] == "pause" and e["pos"] == 5000, "position 5000 en pause (%s)" % e)
ok(c, "saut -1500")
verifier(c.etat()["pos"] == 3500, "saut de -1500")
ok(c, "bascule")
e = c.attendre(lambda e: e["etat"] == "lecture")
verifier(e is not None and 3500 <= e["pos"] < 3700, "bascule : reprise où l'on était (%s)" % e)
ok(c, "precedent")          # à plus de 3 s : le morceau recommence
time.sleep(0.1)
e = c.etat()
verifier(e["rang"] == 0 and e["pos"] < 400, "précédent après 3 s : retour au début (%s)" % e)

# Avance rapide : la position court deux puis quatre fois plus vite.
ok(c, "vitesse 2")
a = c.etat()
time.sleep(0.5)
b = c.etat()
verifier(a["vitesse"] == 2 and 800 <= b["pos"] - a["pos"] <= 1300, "x2 : 1 s de morceau en 0,5 s (%d)" % (b["pos"] - a["pos"]))
ok(c, "vitesse 4")
a = c.etat()
time.sleep(0.5)
b = c.etat()
verifier(1700 <= b["pos"] - a["pos"] <= 2500, "x4 : 2 s de morceau en 0,5 s (%d)" % (b["pos"] - a["pos"]))
# Recul : son coupé, des sauts en arrière ; deux fois le temps réel.
ok(c, "vitesse -2")
a = c.etat()
time.sleep(1.0)
b = c.etat()
verifier(b["vitesse"] == -2 and -2600 <= b["pos"] - a["pos"] <= -1400, "recul x2 : -2 s en 1 s (%d)" % (b["pos"] - a["pos"]))
ok(c, "vitesse 1")
a = c.etat()
time.sleep(0.3)
b = c.etat()
verifier(b["vitesse"] == 1 and 200 <= b["pos"] - a["pos"] <= 500, "retour à la vitesse normale (%d)" % (b["pos"] - a["pos"]))
# Recul jusqu'au début : on s'arrête à zéro, la lecture continue.
ok(c, "position 600")
ok(c, "vitesse -4")
time.sleep(0.9)
e = c.etat()
verifier(e["rang"] == 0 and e["pos"] < 300 and e["etat"] == "lecture", "recul au début : on reste à zéro (%s)" % e)
# Le client qui tenait le bouton disparaît : la vitesse revient à 1.
c2 = outils.Client(bac.socket)
c2.vider(0.1)
c.fermer()
time.sleep(0.2)
e = c2.etat()
verifier(e["vitesse"] == 1, "client parti pendant l'appui : vitesse 1 (%s)" % e)
c = c2
# Fin de morceau pendant l'avance : le suivant part à vitesse normale.
ok(c, "position 7000")
ok(c, "vitesse 4")
e = c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 1, attente=3)
verifier(e is not None and e["vitesse"] == 1, "morceau suivant : vitesse 1 (%s)" % e)

# L'état de reprise est écrit pendant la lecture (toutes les 400 ms dans ce banc).
time.sleep(0.6)
r = bac.sql("SELECT rang, position_ms FROM reprise")[0]
verifier(r[0] == 1 and r[1] > 0, "reprise écrite en cours de lecture (%s)" % (r,))

# Longue pause : le moteur est rendu, la position gardée, la reprise repart de là.
ok(c, "position 2000")
ok(c, "pause")
c.attendre(lambda e: e["etat"] == "pause")
time.sleep(0.9)             # au-delà des 600 ms de ce banc
e = c.etat()
verifier(e["etat"] == "pause" and 2000 <= e["pos"] <= 2300, "après la libération : toujours en pause, position gardée (%s)" % e)
ok(c, "saut 1000")
verifier(3000 <= c.etat()["pos"] <= 3300, "saut moteur rendu")
ok(c, "reprendre")
e = c.attendre(lambda e: e["etat"] == "lecture")
verifier(e is not None and e["rang"] == 1 and 3000 <= e["pos"] <= 3500, "reprise depuis la position gardée (%s)" % e)

# Arrêt net (SIGTERM) en lecture : la position est écrite, et retrouvée au lancement suivant.
ok(c, "position 4000")
time.sleep(0.2)
p.send_signal(signal.SIGTERM)
verifier(p.wait(timeout=5) == 0, "SIGTERM : sortie propre")
c.fermer()
r = bac.sql("SELECT rang, position_ms FROM reprise")[0]
verifier(r[0] == 1 and 4000 <= r[1] <= 4600, "position écrite à la sortie (%s)" % (r,))

# ================================================= séance 3 : reprise, sortie spontanée
p, c = demarrer(8000, sortie=500)
e = outils.etat(c.ligne())
verifier(e["etat"] == "pause" and e["rang"] == 1 and 4000 <= e["pos"] <= 4600 and e["n"] == 4,
         "relancé : en pause sur le même morceau, à la même position (%s)" % e)
ok(c, "bascule")
e = c.attendre(lambda e: e["etat"] == "lecture")
verifier(e is not None and e["rang"] == 1 and 4000 <= e["pos"] <= 4800, "bascule : la lecture reprend là (%s)" % e)
# En lecture, sans client : le démon reste.
c.fermer()
time.sleep(0.9)
verifier(p.poll() is None, "en lecture sans client : le démon reste")
c = outils.Client(bac.socket)
c.vider(0.1)
ok(c, "arret")
time.sleep(0.8)
verifier(p.poll() is None, "arrêté avec un client : le démon reste")
c.fermer()
t0 = time.time()
try:
    code = p.wait(timeout=3)
except subprocess.TimeoutExpired:
    code = None
    p.kill()
verifier(code == 0 and 0.3 <= time.time() - t0 <= 1.5, "arrêté sans client : sortie spontanée (%s, %.2f s)" % (code, time.time() - t0))
verifier(not os.path.exists(bac.socket), "socket retiré à la sortie")

bac.fermer()
outils.bilan("test-demon")
