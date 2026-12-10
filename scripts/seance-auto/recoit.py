#!/usr/bin/env python3
"""recoit.py : le serveur de la voie W de la séance automatique (WSL).

Sert DOSSIER en lecture (GET) et reçoit les comptes rendus du téléphone :
PUT /recu/NOM.txt, écrits dans RECU (hors du dossier servi et du dépôt).
Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06.

    python3 -I recoit.py DOSSIER RECU [PORT]        (port 8765 par défaut)

En écoute sur 127.0.0.1 seulement (relais portproxy de Windows, comme avant).
"""
import functools
import http.server
import os
import re
import sys

MAX = 8 * 1024 * 1024
NOM = re.compile(r"/recu/([a-z0-9][a-z0-9-]{0,40}\.txt)")


class Voie(http.server.SimpleHTTPRequestHandler):
    recu = None
    timeout = 60

    def list_directory(self, path):
        self.send_error(404)

    def do_PUT(self):
        m = NOM.fullmatch(self.path)
        taille = self.headers.get("Content-Length", "")
        if not m or not re.fullmatch(r"[0-9]{1,8}", taille) or int(taille) > MAX:
            self.close_connection = True
            self.send_error(403)
            return
        donnees = self.rfile.read(int(taille))
        if len(donnees) != int(taille):
            self.send_error(400)
            return
        cible = os.path.join(self.recu, m.group(1))
        with open(cible + ".tmp", "wb") as f:
            f.write(donnees)
        os.replace(cible + ".tmp", cible)
        self.send_response(201)
        self.send_header("Content-Length", "0")
        self.end_headers()
        print(f"recu : {cible} ({len(donnees)} octets)", flush=True)


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit("usage : recoit.py DOSSIER RECU [PORT]")
    dossier, recu = (os.path.realpath(os.path.expanduser(a)) for a in sys.argv[1:3])
    port = int(sys.argv[3]) if len(sys.argv) == 4 else 8765
    if not os.path.isdir(dossier):
        sys.exit(f"{dossier} absent")
    if os.path.commonpath([dossier, recu]) == dossier:
        sys.exit("RECU doit être hors du dossier servi")
    os.makedirs(recu, mode=0o700, exist_ok=True)
    Voie.recu = recu
    service = functools.partial(Voie, directory=dossier)
    with http.server.ThreadingHTTPServer(("127.0.0.1", port), service) as s:
        print(f"sert {dossier}, recoit dans {recu}, port {port}", flush=True)
        try:
            s.serve_forever()
        except KeyboardInterrupt:
            pass


main()
