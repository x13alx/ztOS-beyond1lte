#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/zmusiqued/tests : la pause de la musique à l'appel, de bout en
# bout. Le VRAI zmodemd (shell 15) tourne contre le faux modem de son banc
# (scripts/test-zmodemd.py, importé tel quel, rien n'y est modifié) et publie
# son fichier d'état ; zmusiqued (faux moteur) surveille ce dossier et joue.
# Un appel entrant sonne, est décroché puis raccroché ; puis un appel sortant.
#
# Usage : test-appel-zmodemd.py DOSSIER_DU_BINAIRE ARBRE_DU_SHELL_15
# ARBRE_DU_SHELL_15 : un dossier qui contient scripts/test-zmodemd.py et
# kernel/beyond1lte/modem/zmodemd/ (git archive origin/06-s15-modem …).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import importlib.util
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
arbre = os.path.abspath(sys.argv[2])
spec = importlib.util.spec_from_file_location("banc_zmodemd", os.path.join(arbre, "scripts", "test-zmodemd.py"))
bz = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bz)
NL = chr(10)


def raccroche(m):
    """Raccroche, et le faux modem oublie l'appel (sa liste n'est pas vidée par « hangup »)."""
    m.commande("hangup" + NL)
    m.tourne(0.2)
    m.modem.sc["appels"] = []
    m.tourne(0.5, lambda: m.status_lu().get("call") == "idle")

# zmodemd en ligne, carte prête, inscrit : son fichier d'état existe
m = bz.banc_d_appel()
dossier = os.path.dirname(m.status)
verifier(m.status_lu().get("call") == "idle", "zmodemd publie call=idle dans %s" % m.status)

# la musique : trois morceaux, lecture d'un album
bac = outils.Bac()
bac.balayer(binaire)
with outils.sqlite3.connect(bac.base) as db:
    d = db.execute("SELECT id FROM dossier").fetchone()[0]
    db.execute("INSERT INTO artiste (id, nom, tri) VALUES (1, 'A', 'a')")
    db.execute("INSERT INTO album (id, titre, tri, artiste_id) VALUES (1, 'Un', 'un', 1)")
    for i in range(1, 4):
        chemin = "%s/%d.flac" % (bac.musique, i)
        open(chemin, "w").close()
        db.execute("INSERT INTO morceau (id, dossier_id, chemin, taille, modifie_le, vu_le, titre, tri, artiste_id,"
                   " album_id, piste, ajoute_le) VALUES (?, ?, ?, 0, 0, 1, ?, ?, 1, 1, ?, 1)",
                   (i, d, chemin, "t%d" % i, "t%d" % i, i))
env = dict(bac.env)
env["ZMUSIQUE_FAUX_DUREE_MS"] = "120000"
env["ZMUSIQUE_APPEL_DOSSIER"] = dossier
p = subprocess.Popen([binaire], env=env, stderr=subprocess.PIPE, text=True)
c = outils.Client(bac.socket)
c.vider(0.1)
c.commande("jouer album:1")
verifier(c.attendre(lambda e: e["etat"] == "lecture") is not None, "la musique joue")


def apres(texte, attendu, delai=1.5):
    """Laisse zmodemd tourner un peu, puis lit l'état de la musique (le démon a eu le temps de lire)."""
    m.tourne(0.2)
    fin = time.time() + delai
    e = c.etat()
    while e and e["etat"] != attendu and time.time() < fin:
        m.tourne(0.05)
        e = c.etat()
    verifier(e is not None and e["etat"] == attendu, "%s : musique en %s (%s)" % (texte, attendu, e and e["etat"]))
    return e


# 1. appel entrant : sonne, décroché, raccroché
t = time.time()
verifier(bz.sonne(m), "zmodemd : un appel entrant sonne (call=incoming)")
e = apres("ça sonne", "pause")
print("  mesure : de l'annonce du modem à la pause de la musique : %.0f ms" % ((time.time() - t) * 1000))
pos = e["pos"]
m.commande("answer" + NL)
m.tourne(0.3, lambda: m.status_lu().get("call") == "active")
verifier(m.status_lu().get("call") == "active", "zmodemd : appel décroché (call=active)")
apres("pendant l'appel", "pause")
raccroche(m)
verifier(m.status_lu().get("call") == "idle", "zmodemd : appel raccroché (call=idle)")
e = apres("appel fini", "lecture")
verifier(e is not None and abs(e["pos"] - pos) < 1500, "la musique reprend où elle était (%s, %s)" % (pos, e and e["pos"]))

# 2. appel sortant : composé, puis raccroché avant de répondre
m.modem.sc["appels"] = [(3, "0612345678")]	# le modem compose (statut 3, comme le banc du shell 15)
m.commande("call 0612345678" + NL)
m.tourne(0.3, lambda: m.status_lu().get("call") in ("dialing", "ringing"))
verifier(m.status_lu().get("call") in ("dialing", "ringing"), "zmodemd : appel sortant (%s)" % m.status_lu().get("call"))
apres("appel sortant", "pause")
raccroche(m)
apres("appel sortant fini", "lecture")

# 3. en pause avant l'appel : rien ne repart
c.commande("pause")
apres("pause à la main", "pause")
bz.sonne(m)
raccroche(m)
time.sleep(0.5)
verifier(c.etat()["etat"] == "pause", "en pause avant l'appel : la fin de l'appel ne relance rien")

c.commande("quitter")
p.wait(timeout=5)
journal = p.stderr.read()
verifier(journal.count("appel : pause") == 2 and journal.count("fin d'appel : reprise") == 2,
         "journal du démon : deux pauses, deux reprises")
c.fermer()
bac.fermer()
outils.bilan("test-appel-zmodemd")
