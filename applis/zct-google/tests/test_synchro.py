#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Banc de zrn-contacts-sync : un faux serveur Google sur 127.0.0.1 (jeton,
pages People, images), le vrai outil zct-google, une base d'essai, des
personnes inventées. Aucun réseau, aucun vrai compte.

    ZCT_GOOGLE_OUTIL=<zct-google compilé> python3 -I test_synchro.py

Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
"""
import contextlib
import http.server
import importlib.util
import io
import json
import os
import sqlite3
import stat
import sys
import tempfile
import threading
import unittest
import urllib.parse

ICI = os.path.dirname(os.path.abspath(__file__))
JETON_ACCES = "acces-secret-de-banc-0123456789"
JETON_RAFRAICHI = "rafraichi-secret-de-banc-9876543210"


class Faux(http.server.BaseHTTPRequestHandler):
    """Rejoue ce que le test a mis dans `script` ; garde les adresses demandées."""
    script, demandes, images, jeton = [], [], [], [(200, {"access_token": JETON_ACCES, "expires_in": 3600})]
    coupe_images = 0    # tant qu'il est positif, une demande d'image est coupée sans réponse

    def _couper(self):
        """Le réseau tombe : la connexion se ferme sans une seule réponse."""
        self.close_connection = True

    def _envoyer(self, code, corps, type_="application/json"):
        donnees = corps if isinstance(corps, bytes) else json.dumps(corps).encode()
        self.send_response(code)
        self.send_header("Content-Type", type_)
        self.send_header("Content-Length", str(len(donnees)))
        self.end_headers()
        self.wfile.write(donnees)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.startswith("/token"):
            code, corps = Faux.jeton[0]
            self._envoyer(code, corps)
        else:
            self._envoyer(200, {})

    def do_GET(self):
        if self.path.startswith("/people"):
            Faux.demandes.append((self.path, self.headers.get("Authorization")))
            code, corps = Faux.script.pop(0) if Faux.script else (500, {})
            if code == "coupure":
                self._couper()
                return
            self._envoyer(code, corps)
        elif self.path.startswith("/photo/"):
            Faux.images.append(self.path)
            if Faux.coupe_images > 0:
                Faux.coupe_images -= 1
                self._couper()
                return
            self._envoyer(200, b"\xff\xd8\xff\xe0FAUXJPEG", "image/jpeg")
        else:
            self._envoyer(404, {})

    def log_message(self, *a):
        pass


serveur = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Faux)
threading.Thread(target=serveur.serve_forever, daemon=True).start()
BANC = "http://127.0.0.1:%d" % serveur.server_address[1]
os.environ["ZRN_GOOGLE_BANC"] = BANC
spec = importlib.util.spec_from_file_location("zsync", os.path.join(os.path.dirname(ICI), "zrn-contacts-sync.py"))
z = importlib.util.module_from_spec(spec)
spec.loader.exec_module(z)


def personne(n, nom, prenom="", famille="", numeros=(), etag=None, **plus):
    p = {"resourceName": "people/c%d" % n, "etag": etag or "e%d" % n,
         "names": [{"displayName": nom, "givenName": prenom, "familyName": famille}]}
    if numeros:
        p["phoneNumbers"] = [{"value": v, "type": t} for t, v in numeros]
    p.update(plus)
    return p


COMPLET1 = {"connections": [
    personne(1, "Alice Exemple", "Alice", "Exemple", [("home", "01 99 00 00 01"), ("mobile", "06 39 98 00 01"),
                                                       ("work", "01 99 00 00 02")],
             nicknames=[{"value": "Lili"}], emailAddresses=[{"value": "alice@exemple.invalid", "type": "work"}],
             addresses=[{"formattedValue": "1 rue de l'Essai\n75000 Paris", "streetAddress": "1 rue de l'Essai",
                         "postalCode": "75000", "city": "Paris", "type": "home"}],
             biographies=[{"value": "ligne un\nligne\tdeux"}]),
    personne(2, "Bruno Essai", "Bruno", "Essai", [("mobile", "06 39 98 00 02")])], "nextPageToken": "p2"}
COMPLET2 = {"connections": [
    {"resourceName": "people/c3", "etag": "e3", "organizations": [{"name": "Société Fictive"}],
     "phoneNumbers": [{"value": "01 99 00 00 03"}]},
    {"resourceName": "people/c4", "etag": "e4"}], "nextSyncToken": "synchro-1"}
SUITE = {"connections": [
    personne(1, "Alice Renommée", "Alice", "Renommée", [("mobile", "06 39 98 00 01")], etag="e1b"),
    {"resourceName": "people/c2", "metadata": {"deleted": True}},
    personne(5, "Chloé Nouvelle", "Chloé", "Nouvelle")], "nextSyncToken": "synchro-2"}


class Banc(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        os.environ["HOME"] = self.home
        os.environ["XDG_CONFIG_HOME"] = os.path.join(self.home, ".config")
        self.base = os.path.join(self.home, "base")
        os.environ["ZCT_DOSSIER"] = self.base
        os.environ["LANG"] = "fr_FR.UTF-8"
        self.cfg = z.dossier_reglages()
        z.ecrire_json(os.path.join(self.cfg, "client.json"), {"client_id": "id-de-banc"})
        z.ecrire_json(os.path.join(self.cfg, "token.json"), {"refresh_token": JETON_RAFRAICHI})
        Faux.script, Faux.demandes, Faux.images = [], [], []
        Faux.coupe_images = 0
        Faux.jeton = [(200, {"access_token": JETON_ACCES, "expires_in": 3600})]
        self.sorties = io.StringIO()

    def tearDown(self):
        self.tmp.cleanup()

    def once(self, *pages):
        Faux.script += list(pages)
        with contextlib.redirect_stdout(self.sorties), contextlib.redirect_stderr(self.sorties):
            return z.cmd_once(None, z.Google())

    def complet(self):
        return self.once((200, COMPLET1), (200, COMPLET2))

    def sql(self, requete, *args):
        with sqlite3.connect("file:%s/telephonie.db?mode=ro" % self.base, uri=True) as c:
            return c.execute(requete, args).fetchall()

    def fiche(self, affichage):
        r = self.sql("SELECT id, uid, source, prenom, nom, surnom, note, etag, photo, photo_source, supprime_le "
                     "FROM contact WHERE affichage = ?", affichage)
        return dict(zip(("id", "uid", "source", "prenom", "nom", "surnom", "note", "etag", "photo",
                         "photo_source", "supprime"), r[0])) if r else None

    def etat(self):
        with open(os.path.join(self.cfg, "status"), encoding="utf-8") as f:
            return dict(l.rstrip("\n").split("=", 1) for l in f if "=" in l)

    # ---- la règle de la 0.5 ----

    def test_complete_champs_et_pages(self):
        self.assertEqual(self.complet(), 0)
        a = self.fiche("Alice Exemple")
        self.assertEqual((a["source"], a["prenom"], a["nom"], a["surnom"]), ("google", "Alice", "Exemple", "Lili"))
        self.assertEqual(a["note"], "ligne un ligne deux")
        numeros = self.sql("SELECT type, numero, cle FROM numero WHERE contact_id = ? ORDER BY rang", a["id"])
        self.assertEqual([n[0] for n in numeros], ["mobile", "domicile", "travail"])	# le mobile d'abord, les trois
        self.assertEqual(numeros[0][2], "33639980001")	# la même clé que les applis
        self.assertEqual(self.sql("SELECT type FROM courriel WHERE contact_id = ?", a["id"]), [("travail",)])
        self.assertEqual(self.sql("SELECT ville, code_postal FROM adresse WHERE contact_id = ?", a["id"]), [("Paris", "75000")])
        self.assertIsNotNone(self.fiche("Société Fictive"))
        self.assertEqual(len(self.sql("SELECT 1 FROM contact")), 3)	# c4 : rien à montrer
        self.assertIn("pageToken=p2", Faux.demandes[1][0])
        self.assertIn("nicknames", urllib.parse.unquote(Faux.demandes[0][0]))
        self.assertEqual(self.etat()["state"], "ok")

    def test_suite(self):
        self.complet()
        self.once((200, SUITE))
        self.assertIn("syncToken=synchro-1", Faux.demandes[-1][0])
        self.assertIsNotNone(self.fiche("Alice Renommée"))
        self.assertIsNone(self.fiche("Alice Exemple"))
        self.assertIsNone(self.fiche("Bruno Essai"))	# supprimée chez Google : retirée ici
        self.assertIsNotNone(self.fiche("Chloé Nouvelle"))

    def test_jeton_expire_garde_ce_qui_a_ete_fait_ici(self):
        self.complet()
        with sqlite3.connect(os.path.join(self.base, "telephonie.db")) as c:
            c.execute("UPDATE contact SET note = 'modifiée ici' WHERE affichage = 'Société Fictive'")
            c.execute("UPDATE contact SET supprime_le = 1 WHERE affichage = 'Bruno Essai'")
        self.once((400, {"error": {"details": [{"reason": "EXPIRED_SYNC_TOKEN"}]}}),
                  (200, COMPLET1), (200, COMPLET2))
        self.assertEqual(self.fiche("Société Fictive")["note"], "modifiée ici")
        self.assertIsNotNone(self.fiche("Bruno Essai")["supprime"])	# reste supprimée, gardée
        # puis Bruno change chez Google : il revient
        change = json.loads(json.dumps(COMPLET1))
        change["connections"][1]["etag"] = "e2b"
        change.pop("nextPageToken")
        change["nextSyncToken"] = "synchro-3"
        self.once((200, change))
        self.assertIsNone(self.fiche("Bruno Essai")["supprime"])

    def test_complete_retire_les_absents(self):
        self.complet()
        os.unlink(os.path.join(self.cfg, "state.json"))
        self.once((200, {"connections": COMPLET1["connections"][:1], "nextSyncToken": "s"}))
        self.assertEqual([r[0] for r in self.sql("SELECT affichage FROM contact")], ["Alice Exemple"])

    def test_complete_vide_refusee(self):
        many = {"connections": [personne(10 + i, "Personne %d" % i) for i in range(8)], "nextSyncToken": "s"}
        self.once((200, many))
        os.unlink(os.path.join(self.cfg, "state.json"))
        self.assertEqual(self.once((200, {"nextSyncToken": "s2"})), 1)
        self.assertEqual(len(self.sql("SELECT 1 FROM contact")), 8)
        self.assertEqual(self.etat()["state"], "error")

    def test_page_ratee_rien_ne_change(self):
        self.once((200, COMPLET1), (503, {}))
        self.assertEqual(self.sql("SELECT count(*) FROM contact"), [(0,)])
        self.assertFalse(os.path.exists(os.path.join(self.cfg, "state.json")))
        self.assertEqual(self.etat()["state"], "retry")

    def test_jumelle_tapee_ici_reprise(self):
        ancien = os.path.join(self.home, ".local", "share", "ztmetro")
        os.makedirs(ancien)
        with open(os.path.join(ancien, "contacts"), "w", encoding="utf-8") as f:
            f.write("Mien Seul\t0612345678\t\t\t\t\nBruno Essai\t+33 6 39 98 00 02\t\t\t\t\n")
        self.complet()
        b = self.fiche("Bruno Essai")
        self.assertEqual(b["source"], "google")
        self.assertEqual(len(self.sql("SELECT 1 FROM contact WHERE affichage = 'Bruno Essai'")), 1)
        self.assertEqual(self.fiche("Mien Seul")["source"], "local")

    def test_connexion_refusee(self):
        Faux.jeton = [(400, {"error": "invalid_grant"})]
        self.assertEqual(self.once(), 0)
        self.assertEqual(self.etat()["state"], "signed-out")

    def test_rien_d_identifiant_ne_sort(self):
        self.complet()
        self.once((200, SUITE))
        vu = self.sorties.getvalue()
        with open(os.path.join(self.cfg, "status"), encoding="utf-8") as f:
            vu += f.read()
        for secret in (JETON_ACCES, JETON_RAFRAICHI, "Alice", "Bruno", "06 39 98", "0639", "alice@", "people/c"):
            self.assertNotIn(secret, vu)
        self.assertEqual(Faux.demandes[0][1], "Bearer " + JETON_ACCES)	# le jeton ne va qu'à Google
        self.assertTrue(all(not p.startswith("/photo/") or "Bearer" not in str(p) for p in Faux.images))

    def test_fichiers_prives(self):
        self.complet()
        for chemin in ("token.json", "state.json", "status"):
            self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.cfg, chemin)).st_mode), 0o600, chemin)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.base, "telephonie.db")).st_mode), 0o600)

    # ---- photos ----

    def photos(self, *pers, jeton="t"):
        return {"connections": list(pers), "nextSyncToken": jeton}

    def test_photos(self):
        avec = personne(1, "Anne Photo", photos=[{"url": BANC + "/photo/a=s100", "metadata": {"primary": True}}])
        sans = personne(2, "Ben Defaut", photos=[{"url": BANC + "/photo/b=s100", "default": True}])
        self.once((200, self.photos(avec, sans)))
        self.assertEqual(Faux.images, ["/photo/a=s1024"])
        a = self.fiche("Anne Photo")
        self.assertEqual(a["photo_source"], "google")
        chemin = os.path.join(self.base, "photos", a["photo"])
        self.assertEqual(stat.S_IMODE(os.stat(chemin).st_mode), 0o600)
        self.assertEqual(self.fiche("Ben Defaut")["photo"], "")
        # même etag : pas de nouveau téléchargement
        Faux.images.clear()
        self.once((200, self.photos(avec, jeton="t2")))
        self.assertEqual(Faux.images, [])
        # une photo choisie ici n'est jamais remplacée par Google
        with sqlite3.connect(os.path.join(self.base, "telephonie.db")) as c:
            c.execute("UPDATE contact SET photo = 'ici.jpg', photo_source = 'local' WHERE affichage = 'Anne Photo'")
        change = dict(avec, etag="e1c")
        self.once((200, self.photos(change, jeton="t3")))
        self.assertEqual(self.fiche("Anne Photo")["photo"], "ici.jpg")

    def test_deconnexion_garde_les_fiches_et_les_photos(self):
        avec = personne(1, "Anne Photo", photos=[{"url": BANC + "/photo/a=s100"}])
        self.once((200, self.photos(avec)))
        photo = self.fiche("Anne Photo")["photo"]
        with contextlib.redirect_stdout(self.sorties), contextlib.redirect_stderr(self.sorties):
            z.cmd_signout(None, z.Google())
        a = self.fiche("Anne Photo")
        self.assertEqual(a["source"], "local")
        self.assertTrue(a["uid"].startswith("l:"))
        self.assertEqual(a["photo"], photo)
        self.assertTrue(os.path.exists(os.path.join(self.base, "photos", photo)))
        self.assertFalse(os.path.exists(os.path.join(self.cfg, "token.json")))

    # ---- passages ----

    def test_reprise_de_la_05(self):
        # les fiches de la 0.5, reprises par zct ; state.json de la 0.5 et ses etags
        ancien = os.path.join(self.home, ".local", "share", "ztmetro")
        os.makedirs(ancien)
        with open(os.path.join(ancien, "contacts"), "w", encoding="utf-8") as f:
            f.write("Bruno Essai\t0639980002\t\t\tmodifiée en 0.5\t\tg:people/c2\n".replace("\t\tg:", "\tg:"))
        z.ecrire_json(os.path.join(self.cfg, "state.json"),
                      {"sync_token": "ancien", "photos_version": 1, "known": {"g:people/c2": "e2"}})
        # dernière réponse à l'ancienne question, puis complète avec la nouvelle
        self.once((200, {"connections": [], "nextSyncToken": "x"}), (200, COMPLET1), (200, COMPLET2))
        self.assertIn("syncToken=ancien", Faux.demandes[0][0])
        self.assertNotIn("nicknames", urllib.parse.unquote(Faux.demandes[0][0]))
        self.assertNotIn("syncToken=", Faux.demandes[1][0])
        self.assertEqual(self.fiche("Bruno Essai")["note"], "modifiée en 0.5")	# pas défaite
        etat = z.lire_json(os.path.join(self.cfg, "state.json"))
        self.assertNotIn("known", etat)
        self.assertEqual(etat["question"], z.QUESTION)
        Faux.demandes.clear()
        self.once((200, {"connections": [], "nextSyncToken": "y"}))
        self.assertIn("syncToken=synchro-1", Faux.demandes[0][0])	# une seule fois

    # ---- le parcours complet, avec des coupures du réseau (suite 2, lot 3) ----

    def instantane(self):
        """Ce que la base montre : chaque fiche (nom, source, note, numéros, photo)."""
        if not os.path.exists(os.path.join(self.base, "telephonie.db")):
            return {}
        fiches = {}
        for i, aff, src, note, photo, supp in self.sql(
                "SELECT id, affichage, source, note, photo, supprime_le FROM contact ORDER BY id"):
            nums = tuple(n for (n,) in self.sql("SELECT numero FROM numero WHERE contact_id = ? ORDER BY rang", i))
            fiches[aff] = (src, note, nums, photo, supp)
        return fiches

    def test_parcours_complet_avec_coupures(self):
        a = personne(1, "Anne Un", "Anne", "Un", [("mobile", "06 39 98 00 11")],
                     photos=[{"url": BANC + "/photo/a=s100"}])
        b = personne(2, "Bruno Deux", "Bruno", "Deux", [("mobile", "06 39 98 00 12")])
        c = personne(3, "Chloé Trois", "Chloé", "Trois", [("work", "01 99 00 00 13")])
        # 1. une fiche tapée ici avant toute synchronisation : jamais perdue
        ancien = os.path.join(self.home, ".local", "share", "ztmetro")
        os.makedirs(ancien)
        with open(os.path.join(ancien, "contacts"), "w", encoding="utf-8") as f:
            f.write("Ici Seulement\t0612345678\t\t\tà moi\t\n")

        # 2. complète en deux pages ; le réseau tombe à la seconde : rien d'écrit
        self.assertEqual(self.once((200, {"connections": [a, b], "nextPageToken": "p2"}), ("coupure", None)), 0)
        self.assertEqual(self.etat()["state"], "retry")
        self.assertEqual(set(self.instantane()), {"Ici Seulement"}, "une page sur deux : la base n'est pas touchée")
        self.assertFalse(os.path.exists(os.path.join(self.cfg, "state.json")))

        # 3. la même, entière ; la photo d'Anne coupée au milieu : la synchro passe quand même
        Faux.coupe_images = 1
        self.assertEqual(self.once((200, {"connections": [a, b], "nextPageToken": "p2"}),
                                   (200, {"connections": [c], "nextSyncToken": "s1"})), 0)
        vu = self.instantane()
        self.assertEqual(set(vu), {"Ici Seulement", "Anne Un", "Bruno Deux", "Chloé Trois"})
        self.assertEqual(vu["Anne Un"][3], "", "photo pas encore venue")
        self.assertEqual(self.etat()["photos_waiting"], "1")

        # 4. modifiée ici, puis la suite : modification chez Google, suppression,
        #    ajout ; le réseau tombe au premier essai, la photo en attente vient au second
        with sqlite3.connect(os.path.join(self.base, "telephonie.db")) as db:
            db.execute("UPDATE contact SET note = 'modifiée ici' WHERE affichage = 'Chloé Trois'")
        avant = self.instantane()
        self.assertEqual(self.once(("coupure", None)), 0)
        self.assertEqual(self.instantane(), avant, "coupure de la suite : rien ne change")
        b2 = personne(2, "Bruno Deux Renommé", "Bruno", "Deux Renommé", [("mobile", "06 39 98 00 12"),
                      ("home", "01 99 00 00 12")], etag="e2b")
        d = personne(4, "David Quatre", "David", "Quatre", [("mobile", "06 39 98 00 14")])
        self.assertEqual(self.once((200, {"connections": [b2, d, {"resourceName": "people/c1",
                                                                     "metadata": {"deleted": True}}],
                                          "nextSyncToken": "s2"})), 0)
        vu = self.instantane()
        self.assertNotIn("Anne Un", vu, "supprimée chez Google : retirée")
        self.assertNotIn("Bruno Deux", vu)
        self.assertEqual(vu["Bruno Deux Renommé"][2], ("06 39 98 00 12", "01 99 00 00 12"))
        self.assertIn("David Quatre", vu)
        self.assertEqual(vu["Chloé Trois"][1], "modifiée ici", "pas changée chez Google : la modification d'ici reste")
        self.assertEqual(vu["Ici Seulement"][:3], ("local", "à moi", ("0612345678",)))

        # 5. la photo : coupée encore une fois, puis venue
        e = personne(5, "Emma Cinq", "Emma", "Cinq", photos=[{"url": BANC + "/photo/e=s100"}])
        Faux.coupe_images = 1
        self.once((200, {"connections": [e], "nextSyncToken": "s3"}))
        self.assertEqual(self.instantane()["Emma Cinq"][3], "")
        self.once((200, {"connections": [], "nextSyncToken": "s4"}))
        photo = self.instantane()["Emma Cinq"][3]
        self.assertTrue(photo and os.path.exists(os.path.join(self.base, "photos", photo)), "photo venue au passage suivant")

        # 6. bilan : rien de perdu, aucun doublon, une seule fiche par personne
        noms = [n for (n,) in self.sql("SELECT affichage FROM contact WHERE supprime_le IS NULL")]
        self.assertEqual(sorted(noms), sorted(["Ici Seulement", "Bruno Deux Renommé", "Chloé Trois", "David Quatre",
                                               "Emma Cinq"]))
        self.assertEqual(len(noms), len(set(noms)))
        for secret in (JETON_ACCES, JETON_RAFRAICHI):
            self.assertNotIn(secret, self.sorties.getvalue())

    def test_nom_de_photo(self):
        self.assertRegex(z.nom_photo("g:people/c1"), r"^g[0-9a-f]{16}\.jpg$")
        self.assertEqual(z.url_photo("https://x/a=s100"), "https://x/a=s1024")


if __name__ == "__main__":
    unittest.main(verbosity=1)
