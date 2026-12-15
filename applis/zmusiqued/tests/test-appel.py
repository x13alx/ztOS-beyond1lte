#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/zmusiqued/tests : la pause à l'appel. Le fichier d'état de
# zmodemd (status, « call=… ») est écrit comme zmodemd l'écrit (à côté, puis
# renommé) dans un dossier à part (ZMUSIQUE_APPEL_DOSSIER), et le démon (faux
# moteur) est suivi par son socket. Usage : test-appel.py DOSSIER_DU_BINAIRE
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
bac = outils.Bac()
M = bac.musique
ligne = os.path.join(bac.racine, "ztoscorenetworking")
os.makedirs(ligne)


def etat_ligne(appel, ecrire_sur_place=False):
    """Le fichier comme zmodemd le publie (quelques clés suffisent)."""
    texte = "modem=en ligne\nsim=ready\nbars=3\nregistered=home\ncall=%s\ncall_number=\nvolte=registered\n" % appel
    chemin = os.path.join(ligne, "status")
    if ecrire_sur_place:
        with open(chemin, "w") as f:
            f.write(texte)
        return
    with open(chemin + ".tmp", "w") as f:
        f.write(texte)
    os.rename(chemin + ".tmp", chemin)


bac.balayer(binaire)
for i in range(1, 4):
    open("%s/%d.flac" % (M, i), "w").close()
with outils.sqlite3.connect(bac.base) as db:
    d = db.execute("SELECT id FROM dossier").fetchone()[0]
    db.execute("INSERT INTO artiste (id, nom, tri) VALUES (1, 'A', 'a')")
    db.execute("INSERT INTO album (id, titre, tri, artiste_id) VALUES (1, 'Un', 'un', 1)")
    for i in range(1, 4):
        db.execute("INSERT INTO morceau (id, dossier_id, chemin, taille, modifie_le, vu_le, titre, tri, artiste_id,"
                   " album_id, piste, ajoute_le) VALUES (?, ?, ?, 0, 0, 1, ?, ?, 1, 1, ?, 1)",
                   (i, d, "%s/%d.flac" % (M, i), "t%d" % i, "t%d" % i, i))

etat_ligne("idle")
env = dict(bac.env)
env["ZMUSIQUE_FAUX_DUREE_MS"] = "60000"
env["ZMUSIQUE_APPEL_DOSSIER"] = ligne
p = subprocess.Popen([binaire], env=env, stderr=subprocess.PIPE, text=True)
c = outils.Client(bac.socket)
c.vider(0.1)


def apres(appel, attendu, texte, sur_place=False):
    etat_ligne(appel, sur_place)
    e = c.attendre(lambda e: e["etat"] == attendu, attente=2)
    if e is None:
        e = c.etat()
    verifier(e is not None and e["etat"] == attendu, "%s (%s)" % (texte, e and e["etat"]))
    return e


# 1. Un appel entrant pendant la lecture : pause ; décroché : toujours en pause ; raccroché : reprise.
c.commande("jouer album:1")
c.attendre(lambda e: e["etat"] == "lecture")
time.sleep(0.3)
avant = c.etat()["pos"]
apres("incoming", "pause", "appel entrant pendant la lecture : pause")
apres("active", "pause", "appel décroché : toujours en pause")
c.vider(0.3)
verifier(c.etat()["etat"] == "pause", "pendant l'appel, rien ne repart")
e = apres("idle", "lecture", "appel fini : la lecture reprend")
verifier(e["pos"] >= avant and e["pos"] < avant + 800, "elle reprend où elle était (%d, %d)" % (avant, e["pos"]))

# 2. Un appel sortant : composé, sonne, en cours, fini. Fichier écrit sur place, cette fois.
apres("dialing", "pause", "appel sortant composé : pause", sur_place=True)
apres("ringing", "pause", "ça sonne chez l'autre : pause", sur_place=True)
apres("idle", "lecture", "appel sortant fini : reprise", sur_place=True)

# 3. En pause avant l'appel : rien ne repart à la fin.
c.commande("pause")
c.attendre(lambda e: e["etat"] == "pause")
apres("incoming", "pause", "en pause avant l'appel : reste en pause")
etat_ligne("idle")
c.vider(0.5)
verifier(c.etat()["etat"] == "pause", "en pause avant l'appel : rien ne repart à la fin")

# 4. Pendant l'appel, l'utilisateur relance la musique : sa décision tient, la fin de l'appel n'y touche pas.
c.commande("reprendre")
c.attendre(lambda e: e["etat"] == "lecture")
apres("incoming", "pause", "nouvel appel : pause")
c.commande("bascule")
c.attendre(lambda e: e["etat"] == "lecture")
c.commande("pause")
c.attendre(lambda e: e["etat"] == "pause")
etat_ligne("idle")
c.vider(0.5)
verifier(c.etat()["etat"] == "pause", "touché pendant l'appel : la fin de l'appel ne relance rien")

# 5. Un autre fichier du dossier ne réveille rien ; un fichier d'état sans « call= » vaut « pas d'appel ».
c.commande("reprendre")
c.attendre(lambda e: e["etat"] == "lecture")
with open(os.path.join(ligne, "autre"), "w") as f:
    f.write("call=active\n")
c.vider(0.4)
verifier(c.etat()["etat"] == "lecture", "un autre fichier du dossier ne compte pas")

c.commande("quitter")
p.wait(timeout=5)
journal = p.stderr.read()
verifier("appel : pause" in journal and "fin d'appel : reprise" in journal, "le journal du démon dit pause et reprise")
c.fermer()

# 6. Sans dossier d'état (pas de modem) : le démon tourne quand même, et le dit.
env["ZMUSIQUE_APPEL_DOSSIER"] = os.path.join(bac.racine, "absent")
p = subprocess.Popen([binaire], env=env, stderr=subprocess.PIPE, text=True)
c = outils.Client(bac.socket)
c.vider(0.1)
r, _ = c.commande("etat")
verifier(r == "ok", "sans dossier d'état : le démon répond")
c.commande("quitter")
p.wait(timeout=5)
verifier("pas de pause à l'appel" in p.stderr.read(), "sans dossier d'état : il le dit")
c.fermer()

bac.fermer()
outils.bilan("test-appel")
