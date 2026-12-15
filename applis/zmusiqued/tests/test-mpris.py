#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Banc de MPRIS : le démon (faux moteur) sur un bus de session à lui, interrogé
# et commandé par busctl comme le feront le shell et un casque Bluetooth.
# Usage : dbus-run-session -- test-mpris.py DOSSIER_DES_BINAIRES
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

NOM = "org.mpris.MediaPlayer2.ztmusique"
CHEMIN = "/org/mpris/MediaPlayer2"
LECTEUR = "org.mpris.MediaPlayer2.Player"

if "DBUS_SESSION_BUS_ADDRESS" not in os.environ:
    print("test-mpris : à lancer sous dbus-run-session")
    sys.exit(2)

binaire = os.path.join(sys.argv[1], "zmusiqued")
bac = outils.Bac()
bac.env["DBUS_SESSION_BUS_ADDRESS"] = os.environ["DBUS_SESSION_BUS_ADDRESS"]
M = bac.musique

# Deux vrais morceaux étiquetés (dont une image incluse), balayés : la fiche MPRIS vient de la base.
rouge = os.path.join(bac.racine, "rouge.png")
outils.image(rouge, 64, "red")
outils.son(M + "/Album/01 Un titre.flac", {"title": "Un titre", "artist": "Une Artiste", "album": "L'Album",
           "album_artist": "Le Groupe", "track": "1"}, image=rouge)
outils.son(M + "/Album/02 Autre titre.flac", {"title": "Autre titre", "artist": "Une Artiste", "album": "L'Album",
           "album_artist": "Le Groupe", "track": "2"})
outils.son(bac.racine + "/hors d'ici.flac")
bac.balayer(binaire)


def busctl(*arguments, attendu=0):
    r = subprocess.run(["busctl", "--user", "--json=short", "--"] + list(arguments), capture_output=True, text=True,
                       env=bac.env, timeout=10)
    if r.returncode != attendu:
        print("busctl", arguments, "->", r.returncode, r.stderr.strip())
    try:
        return json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        return r.stdout


def prop(nom, interface=LECTEUR):
    r = busctl("get-property", NOM, CHEMIN, interface, nom)
    return r["data"] if isinstance(r, dict) else None


def appel(methode, *arguments):
    busctl("call", NOM, CHEMIN, LECTEUR, methode, *arguments)


def fiche():
    f = prop("Metadata") or {}
    return {cle: v["data"] for cle, v in f.items()}


env = dict(bac.env)
env["ZMUSIQUE_FAUX_DUREE_MS"] = "6000"
p = subprocess.Popen([binaire], env=env, stderr=subprocess.DEVNULL)
c = outils.Client(bac.socket)
c.vider(0.1)

noms = busctl("list")
verifier(any(n.get("name") == NOM for n in noms), "le nom MPRIS est sur le bus")
verifier(prop("Identity", "org.mpris.MediaPlayer2") == "Musique", "Identity")
verifier(prop("DesktopEntry", "org.mpris.MediaPlayer2") == "ztmusique", "DesktopEntry")
verifier(prop("HasTrackList", "org.mpris.MediaPlayer2") is False, "HasTrackList faux")
verifier(prop("PlaybackStatus") == "Stopped", "au départ : Stopped")
verifier(prop("CanPlay") is False and prop("CanControl") is True, "file vide : CanPlay faux")
verifier(fiche().get("mpris:trackid") == "/org/mpris/MediaPlayer2/TrackList/NoTrack", "sans morceau : NoTrack")

# Tous les signaux du lecteur, écoutés pendant tout le banc.
moniteur = subprocess.Popen(["busctl", "--user", "--json=short", "monitor", "--match",
                             "type='signal',sender='%s'" % NOM], stdout=subprocess.PIPE, text=True, env=bac.env)
time.sleep(0.3)

c.commande("jouer album:1")
c.attendre(lambda e: e["etat"] == "lecture")
verifier(prop("PlaybackStatus") == "Playing", "Playing")
f = fiche()
verifier(f.get("xesam:title") == "Un titre" and f.get("xesam:artist") == ["Une Artiste"]
         and f.get("xesam:album") == "L'Album" and f.get("xesam:albumArtist") == ["Le Groupe"]
         and f.get("xesam:trackNumber") == 1, "fiche du morceau (%s)" % f)
verifier(f.get("mpris:length") == 6000000, "durée en microsecondes (%s)" % f.get("mpris:length"))
verifier(f.get("mpris:trackid", "").startswith("/org/ztos/musique/morceau/"), "identifiant du morceau")
art = f.get("mpris:artUrl", "")
verifier(art.startswith("file://") and os.path.isfile(art[7:]), "pochette : un fichier du cache (%s)" % art)
verifier(f.get("xesam:url", "").startswith("file:///") and "%20" in f.get("xesam:url", ""),
         "adresse du fichier, espaces en %%20 (%s)" % f.get("xesam:url"))
verifier(prop("CanPlay") is True and prop("CanSeek") is True and prop("MaximumRate") == 4.0, "CanPlay, CanSeek, MaximumRate")

# Les trois boutons du shell (playerctl : PlayPause, Next, Previous).
appel("PlayPause")
c.attendre(lambda e: e["etat"] == "pause")
verifier(prop("PlaybackStatus") == "Paused", "PlayPause : Paused")
appel("PlayPause")
c.attendre(lambda e: e["etat"] == "lecture")
appel("Next")
c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 1)
verifier(fiche().get("xesam:title") == "Autre titre", "Next : la fiche suit")
appel("Previous")
c.attendre(lambda e: e["etat"] == "lecture" and e["rang"] == 0)
verifier(fiche().get("xesam:title") == "Un titre", "Previous")
appel("Pause")
c.attendre(lambda e: e["etat"] == "pause")
appel("Play")
c.attendre(lambda e: e["etat"] == "lecture")
verifier(prop("PlaybackStatus") == "Playing", "Pause puis Play")

# Position : lue à la demande ; Seek relatif, SetPosition absolu.
appel("SetPosition", "ox", fiche()["mpris:trackid"], "3000000")
time.sleep(0.1)
pos = prop("Position")
verifier(3000000 <= pos <= 3400000, "SetPosition (%s)" % pos)
appel("Seek", "x", "-1000000")
time.sleep(0.1)
pos = prop("Position")
verifier(2000000 <= pos <= 2500000, "Seek relatif (%s)" % pos)
appel("SetPosition", "ox", "/org/ztos/musique/morceau/999", "5000000")   # autre morceau : ignoré
time.sleep(0.1)
verifier(prop("Position") < 3000000, "SetPosition pour un autre morceau : ignoré")

# Propriétés écrites.
busctl("set-property", NOM, CHEMIN, LECTEUR, "LoopStatus", "s", "Playlist")
verifier(prop("LoopStatus") == "Playlist" and c.etat()["rep"] == "tout", "LoopStatus Playlist")
busctl("set-property", NOM, CHEMIN, LECTEUR, "LoopStatus", "s", "Track")
verifier(c.etat()["rep"] == "un", "LoopStatus Track")
busctl("set-property", NOM, CHEMIN, LECTEUR, "LoopStatus", "s", "None")
busctl("set-property", NOM, CHEMIN, LECTEUR, "Shuffle", "b", "true")
verifier(prop("Shuffle") is True and c.etat()["alea"] == 1, "Shuffle")
busctl("set-property", NOM, CHEMIN, LECTEUR, "Shuffle", "b", "false")
busctl("set-property", NOM, CHEMIN, LECTEUR, "Volume", "d", "0.5")
verifier(prop("Volume") == 0.5 and c.etat()["volume"] == 50, "Volume")
busctl("set-property", NOM, CHEMIN, LECTEUR, "Rate", "d", "2")
verifier(prop("Rate") == 2.0 and c.etat()["vitesse"] == 2, "Rate 2")
busctl("set-property", NOM, CHEMIN, LECTEUR, "Rate", "d", "1")

# OpenUri : un fichier hors bibliothèque, espaces et apostrophe encodés.
appel("OpenUri", "s", "file://" + (bac.racine + "/hors d'ici.flac").replace(" ", "%20").replace("'", "%27"))
e = c.attendre(lambda e: e["etat"] == "lecture" and e["morceau"] == 0)
verifier(e is not None and fiche().get("xesam:title") == "hors d'ici", "OpenUri (%s, %s)" % (e, fiche().get("xesam:title")))
appel("Stop")
c.attendre(lambda e: e["etat"] == "arret")
verifier(prop("PlaybackStatus") == "Stopped", "Stop")

# Sobriété : trois secondes de lecture sans rien toucher ne doivent donner aucun signal.
c.commande("jouer album:1")
c.attendre(lambda e: e["etat"] == "lecture")
time.sleep(0.3)
moniteur.terminate()
signaux = []
for ligne in moniteur.stdout.read().split("\n"):
    try:
        s = json.loads(ligne)
    except ValueError:
        continue
    if s.get("type") == "signal":
        signaux.append(s)
calme = subprocess.Popen(["busctl", "--user", "--json=short", "monitor", "--match",
                          "type='signal',sender='%s'" % NOM], stdout=subprocess.PIPE, text=True, env=bac.env)
time.sleep(3.0)
calme.terminate()
bruit = [l for l in calme.stdout.read().split("\n") if '"type":"signal"' in l]
verifier(len(bruit) == 0, "trois secondes de lecture : aucun signal (%d)" % len(bruit))

changes = [list(s["payload"]["data"][1].keys()) for s in signaux if s.get("member") == "PropertiesChanged"]
sauts = [s for s in signaux if s.get("member") == "Seeked"]
plat = [nom for c_ in changes for nom in c_]
verifier("Position" not in plat, "la position n'est jamais annoncée")
verifier(len(sauts) >= 2, "les sauts donnent Seeked (%d)" % len(sauts))
for nom in ("PlaybackStatus", "Metadata", "LoopStatus", "Shuffle", "Volume", "Rate"):
    verifier(nom in plat, "%s annoncé à son changement" % nom)
# Un changement réel, un signal : pas de rafale. Le banc a fait une trentaine de gestes.
verifier(len(changes) <= 45, "pas de rafale de signaux (%d PropertiesChanged pour tout le banc)" % len(changes))
print("signaux : %d PropertiesChanged, %d Seeked" % (len(changes), len(sauts)))

# Quit rend le nom.
busctl("call", NOM, CHEMIN, "org.mpris.MediaPlayer2", "Quit")
verifier(p.wait(timeout=5) == 0, "Quit : sortie 0")
time.sleep(0.1)
verifier(not any(n.get("name") == NOM for n in busctl("list")), "le nom a quitté le bus")

c.fermer()
bac.fermer()
outils.bilan("test-mpris")
