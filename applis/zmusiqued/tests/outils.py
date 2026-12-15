# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/zmusiqued : outils communs des bancs (dossiers temporaires, fichiers
# d'essai fabriqués par ffmpeg, client du socket du démon).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import shutil
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time

echecs = 0


def verifier(condition, texte):
    """Compte un échec sans arrêter le banc : on veut tous les écarts d'un coup."""
    global echecs
    if not condition:
        echecs += 1
        print("ECHEC :", texte)
    return condition


def bilan(nom):
    print("%s : %s" % (nom, "ECHEC (%d)" % echecs if echecs else "bon"))
    sys.exit(1 if echecs else 0)


class Bac:
    """Un dossier temporaire qui tient lieu de dossier personnel : rien ne touche au vrai."""

    def __init__(self, moteur="faux"):
        """moteur : « faux » (une horloge, ni son ni décodage) ou « libmpv » (le vrai)."""
        self.racine = tempfile.mkdtemp(prefix="zmusique-")
        self.maison = os.path.join(self.racine, "maison")
        self.musique = os.path.join(self.maison, "Musique")
        self.execution = os.path.join(self.racine, "run")
        os.makedirs(self.musique)
        os.makedirs(self.execution, mode=0o700)
        self.env = dict(os.environ)
        self.env.update({
            "HOME": self.maison,
            "XDG_RUNTIME_DIR": self.execution,
            "XDG_DATA_HOME": os.path.join(self.maison, ".local/share"),
            "XDG_CACHE_HOME": os.path.join(self.maison, ".cache"),
            "XDG_CONFIG_HOME": os.path.join(self.maison, ".config"),
            "USER": "banc",
        })
        self.env.pop("DBUS_SESSION_BUS_ADDRESS", None)
        self.env.pop("ZMUSIQUE_MOTEUR", None)
        if moteur == "faux":
            self.env["ZMUSIQUE_MOTEUR"] = "faux"
        self.base =os.path.join(self.maison, ".local/share/ztos/musique/musique.db")
        self.pochettes = os.path.join(self.maison, ".cache/ztos/musique/pochettes")
        self.socket = os.path.join(self.execution, "ztmusique/moteur.sock")

    def fermer(self):
        shutil.rmtree(self.racine, ignore_errors=True)

    def sql(self, requete, parametres=()):
        with sqlite3.connect(self.base, timeout=5) as db:
            return db.execute(requete, parametres).fetchall()

    def balayer(self, binaire):
        r = subprocess.run([binaire, "--balayage"], env=self.env, capture_output=True, text=True, timeout=120)
        lignes = r.stdout.strip().split("\n")
        fin = {}
        if lignes and lignes[-1].startswith("fin "):
            fin = dict(c.split("=") for c in lignes[-1].split()[1:])
            fin = {k: int(v) for k, v in fin.items()}
        return r.returncode, lignes, fin


def ffmpeg(*arguments):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"] + list(arguments), check=True)


def son(chemin, etiquettes=None, codec=None, duree=1.0, image=None, frequence=440):
    """Fabrique un fichier audio d'essai : une sinusoïde, des étiquettes, une image incluse au besoin."""
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    a = ["-f", "lavfi", "-i", "sine=frequency=%d:duration=%s" % (frequence, duree)]
    if image:
        a += ["-i", image, "-map", "0:a", "-map", "1:v", "-c:v", "copy", "-disposition:v", "attached_pic"]
    if codec:
        a += ["-c:a", codec]
    for cle, valeur in (etiquettes or {}).items():
        a += ["-metadata", "%s=%s" % (cle, valeur)]
    ffmpeg(*a, chemin)


def image(chemin, cote=64, couleur="red"):
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    ffmpeg("-f", "lavfi", "-i", "color=c=%s:s=%dx%d" % (couleur, cote, cote), "-frames:v", "1", chemin)


class Client:
    """Client du socket du démon : envoie des lignes, lit réponses et événements."""

    def __init__(self, chemin, attente=5.0):
        fin = time.time() + attente
        while True:
            try:
                self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.s.connect(chemin)
                break
            except OSError:
                self.s.close()
                if time.time() > fin:
                    raise
                time.sleep(0.02)
        self.reste = b""
        self.lignes = []

    def fermer(self):
        self.s.close()

    def _lire(self, attente):
        self.s.settimeout(attente)
        try:
            d = self.s.recv(65536)
        except socket.timeout:
            return False
        if not d:
            return False
        self.reste += d
        while b"\n" in self.reste:
            l, self.reste = self.reste.split(b"\n", 1)
            self.lignes.append(l.decode("utf-8", "replace"))
        return True

    def ligne(self, attente=3.0):
        fin = time.time() + attente
        while not self.lignes:
            if time.time() > fin or not self._lire(max(0.01, fin - time.time())):
                if not self.lignes:
                    return None
        return self.lignes.pop(0)

    def commande(self, texte, attente=3.0):
        """Envoie une commande ; rend (réponse, événements reçus avant elle)."""
        self.s.sendall((texte + "\n").encode())
        evenements = []
        while True:
            l = self.ligne(attente)
            if l is None:
                return None, evenements
            if l == "ok" or l.startswith("refus"):
                return l, evenements
            evenements.append(l)

    def attendre(self, condition, attente=5.0):
        """Lit des événements jusqu'à ce que `condition(champs)` soit vraie sur une ligne « etat »."""
        fin = time.time() + attente
        while time.time() < fin:
            l = self.ligne(max(0.01, fin - time.time()))
            if l is None:
                break
            e = etat(l)
            if e and condition(e):
                return e
        return None

    def vider(self, duree=0.15):
        fin = time.time() + duree
        vus = []
        while time.time() < fin:
            l = self.ligne(max(0.01, fin - time.time()))
            if l is not None:
                vus.append(l)
        return vus

    def etat(self):
        self.vider(0.05)
        self.s.sendall(b"etat\n")
        e = None
        while True:
            l = self.ligne(3.0)
            if l is None or l == "ok":
                return e
            if l.startswith("etat "):
                e = etat(l)


def etat(ligne):
    """« etat lecture rang=2 … » vers un dictionnaire ; None pour une autre ligne."""
    if not ligne.startswith("etat "):
        return None
    mots = ligne.split()
    e = {"etat": mots[1]}
    for m in mots[2:]:
        cle, _, valeur = m.partition("=")
        try:
            e[cle] = int(valeur)
        except ValueError:
            e[cle] = valeur
    return e
