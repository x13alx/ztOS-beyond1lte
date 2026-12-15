#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Serveur local des essais de la couche WPE (ztOS 0.6, shell 26).

usage : serveur-essai.py PORT CERT CLE DOSSIER   (CERT « - » : http seulement)

127.0.0.1 seulement. PORT : http ; PORT+1 : https avec le certificat d'essai
CERT/CLE (fait pour l'essai, signé par lui-même : WebKit doit le refuser).
Pages :
  /lien.html     un grand lien tel: (le toucher de l'essai le suit)
  /auto.html     une page qui s'envoie seule vers tel: (sans geste : refusé)
  /fichier.bin   200 000 octets, en pièce jointe : téléchargement complet
  /coupe.bin     annonce 5 000 000 octets, en envoie 262 144 puis coupe
  /lourde.html   une page lourde (3 000 lignes de tableau, 400 blocs)
  /secret.html   (https) une page qu'on ne doit pas voir
  /champs.html   quatre champs (texte, mot de passe, téléphone, nombre)
  /muet          ne répond jamais (le délai de 20 s de l'appli)
Écrit DOSSIER/serveur.pret (le port) quand il écoute. Bibliothèque standard.
Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
"""
import http.server
import os
import ssl
import sys
import threading

LIEN = (b"<!doctype html><meta charset=utf-8><title>Lien</title>"
        b"<body style='margin:0'><a href='tel:+33600000000' style='display:block;height:600px;"
        b"background:#1ba1e2;color:#fff;font-size:40px'>appeler</a></body>")
AUTO = (b"<!doctype html><meta charset=utf-8><title>Auto</title><body>"
        b"<script>setTimeout(function(){location.href='tel:0611111111'},200)</script></body>")
SECRET = b"<!doctype html><meta charset=utf-8><title>Secret</title><body>ne doit pas paraitre</body>"
# quatre champs à des places connues (en points CSS) ; ce qui y est tapé
# revient dans le titre : « id=valeur »
CHAMPS = (b"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'>"
          b"<title>Champs</title><body style='margin:0'>"
          b"<input id=nom style='position:absolute;left:30px;top:40px;width:300px;height:60px'>"
          b"<input id=mdp type=password style='position:absolute;left:30px;top:160px;width:300px;height:60px'>"
          b"<input id=tel type=tel style='position:absolute;left:30px;top:280px;width:300px;height:60px'>"
          b"<input id=num type=number style='position:absolute;left:30px;top:400px;width:300px;height:60px'>"
          b"<script>for(const e of document.querySelectorAll('input'))"
          b"e.oninput=function(){document.title=this.id+'='+this.value}</script></body>")


def lourde():
    p = ["<!doctype html><meta charset=utf-8><title>Lourde</title><body><table>"]
    for i in range(3000):
        p.append("<tr><td>%d</td><td>ligne %d d'un tableau long</td><td style='background:#%06x'>%d</td></tr>"
                 % (i, i, (i * 2654435761) & 0xffffff, i * i))
    p.append("</table>")
    for i in range(400):
        p.append("<div style='height:40px;margin:4px;border-radius:8px;"
                 "background:linear-gradient(90deg,#%06x,#%06x);box-shadow:0 2px 6px #0004'>bloc %d</div>"
                 % ((i * 40503) & 0xffffff, (i * 9973) & 0xffffff, i))
    p.append("</body>")
    return "".join(p).encode()


LOURDE = lourde()


class Essai(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def envoie(self, corps, genre, entetes=()):
        self.send_response(200)
        self.send_header("Content-Type", genre)
        self.send_header("Content-Length", str(len(corps)))
        for k, v in entetes:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(corps)

    def do_GET(self):
        c = self.path.split("?", 1)[0]
        if c == "/lien.html":
            self.envoie(LIEN, "text/html; charset=utf-8")
        elif c == "/auto.html":
            self.envoie(AUTO, "text/html; charset=utf-8")
        elif c == "/lourde.html":
            self.envoie(LOURDE, "text/html; charset=utf-8")
        elif c == "/secret.html":
            self.envoie(SECRET, "text/html; charset=utf-8")
        elif c == "/champs.html":
            self.envoie(CHAMPS, "text/html; charset=utf-8")
        elif c == "/muet":
            # la 4G muette : la connexion est prise, rien ne revient
            threading.Event().wait(90)
            self.close_connection = True
        elif c == "/fichier.bin":
            self.envoie(bytes(range(256)) * 781 + b"\0" * 64, "application/octet-stream",
                        [("Content-Disposition", "attachment; filename=\"fichier.bin\"")])
        elif c == "/coupe.bin":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", "5000000")
            self.end_headers()
            self.wfile.write(b"\1" * 262144)
            self.wfile.flush()
            self.close_connection = True
            self.connection.shutdown(2)
        else:
            self.send_error(404)


def main():
    port, cert, cle, dossier = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
    http_s = http.server.ThreadingHTTPServer(("127.0.0.1", port), Essai)
    if cert != "-":	# « - » : pas de https (séance sur le téléphone)
        https_s = http.server.ThreadingHTTPServer(("127.0.0.1", port + 1), Essai)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(cert, cle)
        https_s.socket = ctx.wrap_socket(https_s.socket, server_side=True)
        threading.Thread(target=https_s.serve_forever, daemon=True).start()
    with open(os.path.join(dossier, "serveur.pret"), "w") as f:
        f.write("%d\n" % port)
    http_s.serve_forever()


main()
