#!/usr/bin/env python3
"""Serveur local de l'essai de faisabilité de WPE WebKit (ztOS 0.6, shell 26).

usage : serveur.py PORT DOSSIER_RESULTAT

Écoute sur 127.0.0.1 seulement. Sert essai.html (le fichier voisin) et écrit
chaque rapport reçu (POST /rapport, une ligne JSON) à la fin de
DOSSIER_RESULTAT/rapports.jsonl. Les requêtes servies sont notées dans
DOSSIER_RESULTAT/requetes.txt. Bibliothèque standard de Python seulement.
"""
import http.server
import json
import os
import sys
import time

ICI = os.path.dirname(os.path.abspath(__file__))


class Essai(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    dossier = "."

    def log_message(self, fmt, *args):
        with open(os.path.join(self.dossier, "requetes.txt"), "a", encoding="utf-8") as f:
            f.write("%.3f %s\n" % (time.time(), fmt % args))

    def envoie(self, code, corps, genre="text/plain; charset=utf-8"):
        self.send_response(code)
        self.send_header("Content-Type", genre)
        self.send_header("Content-Length", str(len(corps)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(corps)

    def do_GET(self):
        chemin = self.path.split("?", 1)[0]
        if chemin in ("/", "/essai.html"):
            with open(os.path.join(ICI, "essai.html"), "rb") as f:
                self.envoie(200, f.read(), "text/html; charset=utf-8")
        else:
            self.envoie(404, b"absent\n")

    def do_POST(self):
        taille = int(self.headers.get("Content-Length", "0") or 0)
        if self.path != "/rapport" or taille <= 0 or taille > 65536:
            self.envoie(400, b"refus\n")
            return
        corps = self.rfile.read(taille)
        try:
            ligne = json.dumps(json.loads(corps.decode("utf-8")), ensure_ascii=False, sort_keys=True)
        except (ValueError, UnicodeDecodeError):
            self.envoie(400, b"rapport illisible\n")
            return
        with open(os.path.join(self.dossier, "rapports.jsonl"), "a", encoding="utf-8") as f:
            f.write(ligne + "\n")
        self.envoie(200, b"recu\n")


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    Essai.dossier = sys.argv[2]
    serveur = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Essai)
    with open(os.path.join(Essai.dossier, "serveur.pret"), "w", encoding="utf-8") as f:
        f.write("%d\n" % serveur.server_address[1])
    try:
        serveur.serve_forever()
    except KeyboardInterrupt:
        pass


main()
