#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Banc de la chaîne de lecture jusqu'au shell : zmusiqued (faux moteur) publie
# MPRIS, le VRAI ztnotifyd (correctifs 0046 et 2400) le lit par le VRAI
# playerctl et écrit au shell ; le canal du shell ($XDG_RUNTIME_DIR/ztmetro.ctl)
# est ici un tube nommé que le banc lit. Les boutons du shell sont rejoués
# comme media_cmd les lance : « playerctl -p LECTEUR play-pause ».
#
# Usage : dbus-run-session -- test-chaine-mpris.py DOSSIER_DES_BINAIRES ZTNOTIFYD
# (playerctl doit être dans le PATH). Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import select
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

if "DBUS_SESSION_BUS_ADDRESS" not in os.environ:
    print("test-chaine-mpris : à lancer sous dbus-run-session")
    sys.exit(2)

binaire = os.path.join(sys.argv[1], "zmusiqued")
ztnotifyd = sys.argv[2]
bac = outils.Bac()
bac.env["DBUS_SESSION_BUS_ADDRESS"] = os.environ["DBUS_SESSION_BUS_ADDRESS"]
M = bac.musique

rouge = os.path.join(bac.racine, "rouge.png")
outils.image(rouge, 64, "red")
outils.son(M + "/Album/01.flac", {"title": "Un titre", "artist": "Une Artiste", "album": "L'Album",
           "album_artist": "Le Groupe", "track": "1"}, image=rouge)
outils.son(M + "/Album/02.flac", {"title": "Autre | titre", "artist": "Une Artiste", "album": "L'Album",
           "album_artist": "Le Groupe", "track": "2"})
bac.balayer(binaire)
album = bac.sql("SELECT id FROM album")[0][0]

# Le canal du shell : un tube nommé ouvert en lecture avant que quiconque y écrive.
canal = os.path.join(bac.execution, "ztmetro.ctl")
os.mkfifo(canal, 0o600)
fd = os.open(canal, os.O_RDONLY | os.O_NONBLOCK)
garde = os.open(canal, os.O_WRONLY | os.O_NONBLOCK)   # le tube ne se ferme pas entre deux écrivains
recu = b""
en_attente = []     # lignes lues mais pas encore données au banc


def lire(duree):
    """Lit le canal pendant `duree` secondes au plus ; rend dès qu'une ligne est là."""
    global recu
    fin = time.time() + duree
    while time.time() < fin and not en_attente:
        r, _, _ = select.select([fd], [], [], max(0.01, fin - time.time()))
        if r:
            recu += os.read(fd, 65536)
            while b"\n" in recu:
                l, recu = recu.split(b"\n", 1)
                en_attente.append(l.decode("utf-8", "replace"))


def lignes(duree):
    """Tout ce que le shell aurait reçu pendant `duree` secondes."""
    sortie, fin = [], time.time() + duree
    while time.time() < fin:
        lire(max(0.01, fin - time.time()))
        sortie += en_attente
        en_attente.clear()
    return sortie


def attendre(debut, duree=4.0):
    """La première ligne qui commence par `debut`, et ce qui est venu avant elle ;
    ce qui la suit reste pour l'appel suivant."""
    vues, fin = [], time.time() + duree
    while time.time() < fin:
        lire(max(0.01, fin - time.time()))
        while en_attente:
            l = en_attente.pop(0)
            vues.append(l)
            if l.startswith(debut):
                return l, vues
    return None, vues


def info(ligne):
    champs = ligne[len("mediainfo "):].split("|")
    return {"pochette": champs[0], "duree": int(champs[1]), "pos": int(champs[2]), "a": int(champs[3])}


def maintenant_ms():
    return int(time.clock_gettime(time.CLOCK_MONOTONIC) * 1000)


env = dict(bac.env)
env["ZMUSIQUE_FAUX_DUREE_MS"] = "6000"
demon = subprocess.Popen([binaire], env=env, stderr=subprocess.DEVNULL)
c = outils.Client(bac.socket)
c.vider(0.1)
notifyd = subprocess.Popen([ztnotifyd], env=bac.env, stderr=subprocess.DEVNULL)
l, _ = attendre("media ", 3)
verifier(l == "media none", "au départ, rien ne joue : « media none » (%s)" % l)

# Lecture : la carte, la bande du verrou et la tuile reçoivent tout.
c.commande("jouer album:%d" % album)
l, vues = attendre("mediainfo ")
media = [v for v in vues if v.startswith("media ")]
tuile = [v for v in vues if v.startswith("signal ztmusique")]
verifier(media and media[-1] == "media Playing|Un titre|Une Artiste|ztmusique",
         "media : état, titre, artiste, lecteur (%s)" % media)
verifier(l is not None, "mediainfo suit media")
if l:
    i = info(l)
    verifier(i["pochette"].startswith(bac.pochettes) and os.path.isfile(i["pochette"]),
             "mediainfo : la pochette est un fichier du cache (%s)" % i["pochette"])
    verifier(i["duree"] == 6000, "mediainfo : la durée (%s)" % i["duree"])
    verifier(0 <= i["pos"] <= 600 and abs(maintenant_ms() - i["a"]) < 1500,
             "mediainfo : la position et son instant (%s)" % i)
verifier(tuile and tuile[-1].startswith("signal ztmusique|title=Playing|line=Un titre|line=Une Artiste|line=L'Album"
                                        "|badge=play|image=" + bac.pochettes),
         "tuile : la clé est « ztmusique », pochette comprise (%s)" % tuile)

# Pas de bavardage : une lecture tranquille n'écrit rien au shell.
calme = lignes(2.0)
verifier(calme == [], "deux secondes de lecture : rien vers le shell (%s)" % calme)

# Les boutons du shell, tels que media_cmd les lance.
def bouton(verbe):
    subprocess.run(["playerctl", "-p", "ztmusique", verbe], env=bac.env, timeout=10)

bouton("play-pause")
l, vues = attendre("media ")
verifier(l == "media Paused|Un titre|Une Artiste|ztmusique", "bouton lecture/pause : en pause (%s)" % l)
l, _ = attendre("mediainfo ")
verifier(l is not None, "mediainfo suit la pause")
pause = info(l) if l else {"pos": -1}

# Un saut en pause ne change aucune propriété : c'est Seeked qui fait relire la position.
c.commande("position 3000")
l, vues = attendre("mediainfo ")
verifier(l is not None and 2900 <= info(l)["pos"] <= 3100, "un saut est vu par Seeked (%s)" % l)
verifier(not [v for v in vues if v.startswith("media ")], "un saut ne renvoie pas « media » (inchangé)")

bouton("next")
l, vues = attendre("media ")
verifier(l == "media Playing|Autre / titre|Une Artiste|ztmusique",
         "bouton suivant : le morceau suivant, « | » remplacé (%s)" % l)
l, _ = attendre("mediainfo ")
verifier(l is not None and info(l)["pochette"].startswith(bac.pochettes) and info(l)["pos"] < 1000,
         "mediainfo : sans image à lui, le morceau montre celle de son album ; position au début (%s)" % l)
bouton("previous")
l, _ = attendre("media ")
verifier(l == "media Playing|Un titre|Une Artiste|ztmusique", "bouton précédent (%s)" % l)

# Le démon s'en va : la carte et la bande disparaissent, la tuile revient à son recto.
c.commande("quitter")
demon.wait(timeout=5)
l, vues = attendre("media ")
verifier(l == "media none", "démon parti : « media none » (%s)" % l)
verifier("signal ztmusique" in vues, "démon parti : la tuile est rendue (%s)" % vues)

notifyd.terminate()
notifyd.wait(timeout=5)
c.fermer()
os.close(garde)
os.close(fd)
bac.fermer()
outils.bilan("test-chaine-mpris")
