#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""zrn-contacts-sync : les contacts Google dans la base de téléphonie de ztOS,
dans un seul sens (rien n'est jamais écrit chez Google).

    zrn-contacts-sync signin [--paste] [--browser] [--port N]
    zrn-contacts-sync once
    zrn-contacts-sync status
    zrn-contacts-sync signout

Même nom et mêmes commandes que le script de ztMETRO 0.5.3.3 (ses unités
systemd et Contacts l'appellent ainsi) ; code réécrit pour ztOS : la base
~/.local/share/ztos/telephonie/ au lieu du fichier « contacts ». Ce script
parle à Google ; il n'écrit jamais dans la base lui-même : l'outil zct-google
(applis/zct-google, en C, la bibliothèque zct) le fait, pour que le schéma
n'ait qu'un propriétaire. Bibliothèque standard seulement : il tourne quelques
secondes par demi-heure, puis s'arrête.

Rien d'identifiant ne sort d'ici : ni jeton, ni code, ni nom, ni numéro au
journal ni dans le fichier d'état ; les réglages (client.json, token.json,
state.json) restent dans ~/.config/ztos/google-contacts/, en 0600.

Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
"""
import argparse
import base64
import hashlib
import html
import http.server
import json
import os
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

# Les adresses de Google. ZRN_GOOGLE_BANC (bancs seulement) les remplace par un
# faux serveur, et seulement sur 127.0.0.1.
_BANC = os.environ.get("ZRN_GOOGLE_BANC", "")
if _BANC and not _BANC.startswith("http://127.0.0.1:"):
    _BANC = ""
AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN_URL = (_BANC + "/token") if _BANC else "https://oauth2.googleapis.com/token"
REVOKE_URL = (_BANC + "/revoke") if _BANC else "https://oauth2.googleapis.com/revoke"
PEOPLE_URL = (_BANC + "/people") if _BANC else "https://people.googleapis.com/v1/people/me/connections"
SCOPE = "https://www.googleapis.com/auth/contacts.readonly"

# La question posée à Google. Un jeton de synchronisation ne répond qu'à la
# question avec laquelle il a été pris : quand elle change, une dernière
# réponse à l'ancienne, puis une synchronisation complète « rebase » (les
# etags changent parce que la question a changé, pas les fiches).
QUESTIONS = {
    0: "names,phoneNumbers,emailAddresses,biographies,organizations,metadata",
    1: "names,phoneNumbers,emailAddresses,biographies,organizations,metadata,photos",
    2: "names,nicknames,phoneNumbers,emailAddresses,addresses,biographies,organizations,metadata,photos",
}
QUESTION = 2
PHOTO_PX = 1024          # la zone de l'appel fait presque toute la largeur de l'écran
PHOTO_MAX = 8 * 1024 * 1024
PHOTO_ABANDON = 5        # échecs de suite : le réseau est parti, au prochain passage
VIDE_REFUSE = 5          # une synchro complète vide avec plus de connues : une panne
PORT = 8765
TYPES_NUMERO = {"mobile": "mobile", "home": "domicile", "work": "travail", "main": "autre"}
TYPES_COURRIEL = {"home": "personnel", "work": "travail"}
TYPES_ADRESSE = {"home": "domicile", "work": "travail"}


class Echec(Exception):
    pass


class Connexion(Echec):
    """Il faut se connecter (ou se reconnecter)."""


class Http(Echec):
    def __init__(self, code, corps):
        super().__init__("HTTP %d" % code)
        self.code = code
        self.corps = corps


# ---- fichiers ----------------------------------------------------------------

def dossier_reglages():
    racine = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(racine, "ztos", "google-contacts")


def ecrire_prive(chemin, contenu):
    """Entier ou pas du tout, jamais lisible par d'autres, même un instant."""
    os.makedirs(os.path.dirname(chemin), mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(chemin), prefix=".neuf-")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(contenu if isinstance(contenu, bytes) else contenu.encode("utf-8"))
            f.flush()
            os.fsync(f.fileno())
        os.rename(tmp, chemin)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def lire_json(chemin, defaut=None):
    try:
        with open(chemin, encoding="utf-8") as f:
            return json.load(f)
    except (FileNotFoundError, ValueError):
        return defaut


def ecrire_json(chemin, valeur):
    ecrire_prive(chemin, json.dumps(valeur, indent=1) + "\n")


def ecrire_etat(etat, detail="", **compte):
    """Ce que Contacts montre : clé=valeur ; ni nom, ni numéro, ni jeton."""
    lignes = {"state": etat, "detail": detail, "at": str(int(time.time()))}
    lignes.update({k: str(v) for k, v in compte.items()})
    ecrire_prive(os.path.join(dossier_reglages(), "status"),
                 "".join("%s=%s\n" % (k, " ".join(str(v).split())) for k, v in lignes.items()))


# ---- l'outil zct-google ----------------------------------------------------------

def echapper(texte):
    texte = str(texte or "").replace("\r", "")
    return texte.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n")


class Outil:
    """L'outil C qui écrit dans la base : une commande, une réponse."""

    def __init__(self, programme=None):
        programme = programme or os.environ.get("ZCT_GOOGLE_OUTIL") or "zct-google"
        self.p = subprocess.Popen([programme], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  text=True, encoding="utf-8", bufsize=1)
        self.ouverte = False

    def dire(self, *champs):
        self.p.stdin.write("\t".join(echapper(c) for c in champs) + "\n")
        self.p.stdin.flush()
        reponse = self.p.stdout.readline().rstrip("\n")
        if not reponse.startswith("ok"):
            raise Echec("la base a refusé (%s : %s)" % (champs[0], reponse or "outil arrêté"))
        return reponse[3:]

    def debut(self, complete, rebase):
        self.dire("debut", "1" if complete else "0", "1" if rebase else "0")
        self.ouverte = True

    def fin(self, valider=True):
        reponse = self.dire("valider" if valider else "annuler")
        self.ouverte = False
        return dict(kv.split("=", 1) for kv in reponse.split() if "=" in kv)

    def fermer(self):
        if self.ouverte:
            try:
                self.dire("annuler")
            except Echec:
                pass
        try:
            self.p.stdin.close()
        except OSError:
            pass
        self.p.wait(timeout=30)


# ---- d'une fiche de Google à une fiche de la base ---------------------------------

def nettoyer(texte, limite=500):
    return " ".join(str(texte or "").split())[:limite]


def uid_de(ressource):
    uid = "g:" + ressource
    if len(uid.encode()) > 90:
        uid = "g:" + hashlib.sha256(ressource.encode()).hexdigest()[:40]
    return uid


def premier(personne, cle, champ="value"):
    elements = personne.get(cle) or []
    elements = sorted(elements, key=lambda e: 0 if (e.get("metadata") or {}).get("primary") else 1)
    for e in elements:
        if e.get(champ):
            return e
    return {}


def fiche_de(personne):
    """La fiche qu'une personne de Google devient, ou None s'il n'y a rien à montrer."""
    ressource = personne.get("resourceName")
    if not ressource:
        return None
    nom = premier(personne, "names", "displayName")
    numeros = []
    for n in personne.get("phoneNumbers") or []:
        valeur = n.get("canonicalForm") or n.get("value")
        if valeur:
            t = (n.get("type") or "").lower()
            numeros.append((TYPES_NUMERO.get(t, "mobile" if "mobile" in t else "autre"), nettoyer(valeur, 40)))
    numeros.sort(key=lambda n: 0 if n[0] == "mobile" else 1)	# le mobile d'abord, comme en 0.5
    courriels = [(TYPES_COURRIEL.get((c.get("type") or "").lower(), "autre" if c.get("type") else "personnel"),
                  nettoyer(c["value"], 150)) for c in personne.get("emailAddresses") or [] if c.get("value")]
    adresses = []
    for a in personne.get("addresses") or []:
        libre = nettoyer(a.get("formattedValue") or ", ".join(
            x for x in (a.get("streetAddress"), " ".join(y for y in (a.get("postalCode"), a.get("city")) if y),
                        a.get("country")) if x), 300)
        if libre:
            adresses.append((TYPES_ADRESSE.get((a.get("type") or "").lower(), "autre"),
                             nettoyer(a.get("streetAddress"), 150), nettoyer(a.get("postalCode"), 15),
                             nettoyer(a.get("city"), 90), nettoyer(a.get("country"), 60), libre))
    societe = nettoyer(premier(personne, "organizations", "name").get("name"), 90)
    affichage = nettoyer(nom.get("displayName"), 190)
    if not affichage:
        affichage = societe or (courriels[0][1] if courriels else "") or (numeros[0][1] if numeros else "")
    if not affichage:
        return None
    return {
        "uid": uid_de(ressource), "etag": personne.get("etag", ""),
        "prenom": nettoyer(nom.get("givenName"), 90), "nom": nettoyer(nom.get("familyName"), 90),
        "affichage": affichage, "surnom": nettoyer(premier(personne, "nicknames").get("value"), 90),
        "societe": societe, "note": nettoyer(premier(personne, "biographies").get("value"), 500),
        "numeros": numeros, "courriels": courriels, "adresses": adresses,
    }


def envoyer_fiche(outil, f):
    outil.dire("fiche", f["uid"], f["etag"], f["prenom"], f["nom"], f["affichage"], f["surnom"],
               f["societe"], f["note"])
    for t, n in f["numeros"]:
        outil.dire("numero", t, n)
    for t, c in f["courriels"]:
        outil.dire("courriel", t, c)
    for a in f["adresses"]:
        outil.dire("adresse", *a)
    outil.dire("fin_fiche")


# ---- Google ---------------------------------------------------------------------

def requete(url, donnees=None, entetes=None):
    """(code, corps) ; OSError si le réseau lui-même manque."""
    corps = urllib.parse.urlencode(donnees).encode() if donnees is not None else None
    r = urllib.request.Request(url, data=corps, headers=entetes or {})
    try:
        with urllib.request.urlopen(r, timeout=30) as reponse:
            return reponse.status, reponse.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def image(url):
    """Une image entière : (code, octets). Aucun jeton ne part avec elle."""
    with urllib.request.urlopen(urllib.request.Request(url), timeout=20) as reponse:
        if not reponse.headers.get("Content-Type", "").startswith("image/"):
            return 415, b""
        corps = reponse.read(PHOTO_MAX + 1)
    return (413, b"") if len(corps) > PHOTO_MAX else (200, corps)


class Google:
    def __init__(self, dossier=None, transport=requete, transport_image=image):
        self.dossier = dossier or dossier_reglages()
        self.http = transport
        self.http_image = transport_image
        self.client = lire_json(os.path.join(self.dossier, "client.json"))
        self.jeton = lire_json(os.path.join(self.dossier, "token.json"))

    def champs_client(self):
        c = self.client or {}
        if not c.get("client_id") or "YOUR-CLIENT-ID" in c["client_id"]:
            raise Connexion("pas de client OAuth : remplir client.json")
        champs = {"client_id": c["client_id"]}
        if c.get("client_secret"):
            champs["client_secret"] = c["client_secret"]
        return champs

    def garder_jeton(self, reponse):
        j = dict(self.jeton or {})
        j.update(reponse)
        j["expires_at"] = int(time.time()) + int(reponse.get("expires_in", 3600)) - 60
        self.jeton = j
        ecrire_json(os.path.join(self.dossier, "token.json"), j)

    def rafraichir(self):
        if not self.jeton or not self.jeton.get("refresh_token"):
            raise Connexion("pas connecté")
        champs = self.champs_client()
        champs.update(grant_type="refresh_token", refresh_token=self.jeton["refresh_token"])
        code, corps = self.http(TOKEN_URL, donnees=champs)
        if code in (400, 401):
            raise Connexion("Google a refusé la connexion : se reconnecter")
        if code != 200:
            raise Http(code, corps)
        self.garder_jeton(json.loads(corps))

    def page(self, parametres):
        if not self.jeton or time.time() >= self.jeton.get("expires_at", 0):
            self.rafraichir()
        url = PEOPLE_URL + "?" + urllib.parse.urlencode(parametres)
        for essai in (0, 1):
            code, corps = self.http(url, entetes={"Authorization": "Bearer " + self.jeton["access_token"]})
            if code == 401 and essai == 0:
                self.rafraichir()
                continue
            break
        if code != 200:
            raise Http(code, corps)
        return json.loads(corps)

    def tirer(self, jeton_synchro, champs):
        """(personnes, jeton suivant, complète ?) : toutes les pages, ou une exception."""
        p = {"personFields": champs, "pageSize": 1000, "requestSyncToken": "true"}
        if jeton_synchro:
            p["syncToken"] = jeton_synchro
        personnes, suite = [], None
        while True:
            q = dict(p)
            if suite:
                q["pageToken"] = suite
            try:
                r = self.page(q)
            except Http as e:
                if jeton_synchro and "EXPIRED_SYNC_TOKEN" in e.corps:
                    return self.tirer(None, champs)	# sept jours : on repart de zéro
                raise
            personnes.extend(r.get("connections") or [])
            suite = r.get("nextPageToken")
            if not suite:
                return personnes, r.get("nextSyncToken"), not jeton_synchro


# ---- photos ---------------------------------------------------------------------

def nom_photo(uid):
    h = 0xcbf29ce484222325
    for o in uid.encode():
        h = ((h ^ o) * 0x100000001b3) & 0xffffffffffffffff
    return "g%016x.jpg" % h


def url_photo(url):
    tete, marque, queue = url.rpartition("=s")
    if marque and queue.split("-")[0].isdigit():
        return "%s=s%d" % (tete, PHOTO_PX)
    return url if "=" in url.rsplit("/", 1)[-1] else "%s=s%d" % (url, PHOTO_PX)


def photo_de(personne):
    """L'adresse de la vraie photo de la personne, ou "" (celle de Google par défaut)."""
    photos = sorted(personne.get("photos") or [],
                    key=lambda p: 0 if (p.get("metadata") or {}).get("primary") else 1)
    if not photos or photos[0].get("default") or not photos[0].get("url"):
        return ""
    url = url_photo(photos[0]["url"])
    return url if url.startswith("https://") or (_BANC and url.startswith(_BANC)) else ""


def photos(google, outil, personnes, etat, sauver):
    """La photo de chacun, seulement quand son etag dit qu'elle a pu changer.
    Une photo ne fait jamais échouer une synchronisation : ce qui n'est pas
    venu attend dans photo_pending. Aucune adresse au journal."""
    dossier = outil.dire("dossier")
    faites = etat.setdefault("photo_etags", {})
    attente = etat.setdefault("photo_pending", {})
    for p in personnes:
        if not p.get("resourceName"):
            continue
        uid = uid_de(p["resourceName"])
        if (p.get("metadata") or {}).get("deleted"):
            attente.pop(uid, None)
            faites.pop(uid, None)
            continue
        etag = p.get("etag", "")
        if faites.get(uid) != etag or not etag:
            attente[uid] = {"etag": etag, "url": photo_de(p)}
    venues = de_suite = depuis = 0
    for uid in list(attente):
        travail = attente[uid]
        try:
            if travail["url"]:
                code, corps = google.http_image(travail["url"])
                if code != 200 or not corps:
                    raise Echec("HTTP %d" % code)
                nom = nom_photo(uid)
                ecrire_prive(os.path.join(dossier, nom), corps)
                outil.dire("photo", uid, nom)
                venues += 1
            else:
                outil.dire("photo", uid, "")
        except Exception:	# une photo ne vaut jamais l'échec d'une synchronisation
            de_suite += 1
            if de_suite >= PHOTO_ABANDON:
                break
            continue
        de_suite = 0
        faites[uid] = travail["etag"]
        del attente[uid]
        depuis += 1
        if depuis >= 50:
            depuis = 0
            sauver()
    return venues, len(attente)


# ---- une synchronisation ---------------------------------------------------------

def appliquer(outil, personnes, complete, rebase):
    """Ce que Google a dit, dans la base, en une transaction ; les comptes."""
    fiches, retirees = [], []
    for p in personnes:
        if not p.get("resourceName"):
            continue
        if (p.get("metadata") or {}).get("deleted"):
            retirees.append(uid_de(p["resourceName"]))
            continue
        f = fiche_de(p)
        if f:
            fiches.append(f)
    # une réponse complète vide, avec des fiches ici : une panne, pas un effacement
    if complete and not fiches and int(outil.dire("connus")) > VIDE_REFUSE:
        raise Echec("Google n'a rendu personne ; la base n'est pas touchée")
    outil.debut(complete, rebase)
    try:
        for f in fiches:
            envoyer_fiche(outil, f)
        for uid in retirees:
            outil.dire("retirer", uid)
        if complete:
            outil.dire("absents")
        compte = outil.fin(True)
    except BaseException:
        if outil.ouverte:
            outil.fin(False)
        raise
    compte["kind"] = "full" if complete else "incremental"
    return compte


def reprise_05(outil, etat):
    """state.json de la 0.5 gardait les etags dans « known » : ils passent dans
    la base (les fiches y sont déjà, reprises par zct), pour qu'une synchro
    complète ne défasse pas ce qui a été modifié ici avant la bascule."""
    connues = etat.pop("known", None)
    if not connues:
        return
    outil.debut(False, False)
    try:
        for uid, etag in connues.items():
            outil.dire("etag", uid, etag)
        outil.fin(True)
    except BaseException:
        if outil.ouverte:
            outil.fin(False)
        raise


def synchroniser(google, outil):
    chemin_etat = os.path.join(google.dossier, "state.json")
    etat = lire_json(chemin_etat, {}) or {}
    reprise_05(outil, etat)
    question = etat.get("question", 1 if etat.get("photos_version") == 1 else 0)
    changement = question != QUESTION
    if changement and etat.get("sync_token"):
        # la dernière réponse à l'ancienne question : rien de changé chez Google
        # depuis la dernière fois ne se perd quand les etags repartent
        personnes, _, complete = google.tirer(etat["sync_token"], QUESTIONS.get(question, QUESTIONS[0]))
        appliquer(outil, personnes, complete, False)
    personnes, suivant, complete = google.tirer(None if changement else etat.get("sync_token"), QUESTIONS[QUESTION])
    compte = appliquer(outil, personnes, complete, changement and int(outil.dire("connus")) > 0)
    etat["sync_token"] = suivant
    etat["question"] = QUESTION
    etat.pop("photos_version", None)
    ecrire_json(chemin_etat, etat)
    compte["photos"], compte["photos_waiting"] = photos(google, outil, personnes, etat,
                                                         lambda: ecrire_json(chemin_etat, etat))
    ecrire_json(chemin_etat, etat)
    compte["total"] = outil.dire("connus")
    return compte


# ---- connexion : client « Desktop », redirection locale, PKCE --------------------

def paire_pkce():
    verificateur = secrets.token_urlsafe(64)
    defi = base64.urlsafe_b64encode(hashlib.sha256(verificateur.encode()).digest())
    return verificateur, defi.rstrip(b"=").decode()


def adresse_connexion(client_id, retour, etat, defi):
    return AUTH_URL + "?" + urllib.parse.urlencode({
        "client_id": client_id, "redirect_uri": retour, "response_type": "code", "scope": SCOPE,
        "access_type": "offline", "prompt": "consent", "state": etat,
        "code_challenge": defi, "code_challenge_method": "S256"})


def code_de(url, etat):
    q = urllib.parse.parse_qs(urllib.parse.urlparse(url.strip()).query)
    if q.get("state", [""])[0] != etat:
        raise Echec("la réponse ne correspond pas à cette connexion")
    if q.get("error"):
        raise Echec("Google a répondu : " + q["error"][0])
    code = q.get("code", [""])[0]
    if not code:
        raise Echec("pas de code dans cette adresse")
    return code


def attendre_retour(port, etat, delai=600):
    """Une seule redirection, sur 127.0.0.1 seulement ; rend le code."""
    resultat = {}

    class Reponse(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            requete_q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            if "state" not in requete_q:
                self.send_error(404)	# une demande égarée (favicon) ne finit pas la connexion
                return
            try:
                resultat["code"] = code_de(self.path, etat)
                texte = "Connecté. Cette page peut être fermée."
            except Echec as e:
                resultat["erreur"] = str(e)
                texte = str(e)
            page = ("<!doctype html><title>ztOS</title><p>%s</p>" % html.escape(texte)).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)

        def log_message(self, *a):
            pass	# l'adresse porte le code : jamais au journal

    serveur = http.server.HTTPServer(("127.0.0.1", port), Reponse)
    serveur.timeout = 5
    fin = time.time() + delai
    try:
        while not resultat and time.time() < fin:
            serveur.handle_request()
    finally:
        serveur.server_close()
    if "erreur" in resultat:
        raise Echec(resultat["erreur"])
    if "code" not in resultat:
        raise Echec("personne ne s'est connecté en dix minutes")
    return resultat["code"]


def echanger(google, code, verificateur, retour):
    champs = google.champs_client()
    champs.update(grant_type="authorization_code", code=code, code_verifier=verificateur, redirect_uri=retour)
    c, corps = google.http(TOKEN_URL, donnees=champs)
    if c != 200:
        raise Http(c, corps)
    reponse = json.loads(corps)
    if not reponse.get("refresh_token"):
        raise Echec("Google n'a pas donné de jeton de rafraîchissement")
    google.garder_jeton(reponse)


def cmd_signin(args):
    google = Google()
    champs = google.champs_client()
    verificateur, defi = paire_pkce()
    etat = secrets.token_urlsafe(24)
    retour = "http://127.0.0.1:%d" % args.port
    url = adresse_connexion(champs["client_id"], retour, etat, defi)
    print("Ouvrir cette adresse et se connecter :\n\n" + url + "\n", flush=True)
    ecrire_etat("signing-in", "finish in the browser")
    if args.paste:
        print("Quand le navigateur n'arrive pas à charger 127.0.0.1, coller ici son adresse entière :", flush=True)
        code = code_de(sys.stdin.readline(), etat)
    else:
        if args.browser and shutil.which("xdg-open"):
            subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True)
        code = attendre_retour(args.port, etat)
    echanger(google, code, verificateur, retour)
    print("Connecté. Première synchronisation…")
    return cmd_once(args)


def cmd_once(_args, google=None):
    outil = None
    try:
        google = google or Google()
        outil = Outil()
        compte = synchroniser(google, outil)
    except Connexion as e:
        ecrire_etat("signed-out", str(e))
        print(e, file=sys.stderr)
        return 0	# pas une faute de la minuterie
    except (OSError, Http) as e:
        # hors réseau, ou Google occupé : le prochain passage réessaie
        ecrire_etat("retry", str(e).split("\n")[0][:120])
        print("nouvel essai au prochain passage :", str(e).split("\n")[0][:120], file=sys.stderr)
        return 0
    except (Echec, ValueError) as e:
        ecrire_etat("error", str(e)[:120])
        print(e, file=sys.stderr)
        return 1
    finally:
        if outil:
            outil.fermer()
    ecrire_etat("ok", compte["kind"], total=compte["total"], added=compte.get("ajoutes", 0),
                updated=compte.get("modifies", 0), removed=compte.get("retires", 0),
                photos=compte["photos"], photos_waiting=compte["photos_waiting"])
    # des comptes seulement
    print("ajoutees=%s modifiees=%s retirees=%s photos=%s" % (compte.get("ajoutes"), compte.get("modifies"),
                                                             compte.get("retires"), compte["photos"]))
    return 0


def cmd_status(_args):
    try:
        with open(os.path.join(dossier_reglages(), "status"), encoding="utf-8") as f:
            sys.stdout.write(f.read())
    except FileNotFoundError:
        print("state=never")
    return 0


def cmd_signout(_args, google=None):
    google = google or Google()
    if google.jeton:
        jeton = google.jeton.get("refresh_token") or google.jeton.get("access_token")
        try:
            google.http(REVOKE_URL, donnees={"token": jeton})
        except OSError:
            print("hors réseau : pas révoqué chez Google ; retiré ici", file=sys.stderr)
    # les fiches restent, comme fiches locales, avec leurs photos
    outil = Outil()
    try:
        outil.dire("deconnexion")
    finally:
        outil.fermer()
    for nom in ("token.json", "state.json"):
        chemin = os.path.join(google.dossier, nom)
        if os.path.exists(chemin):
            os.unlink(chemin)
    ecrire_etat("signed-out", "")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(prog="zrn-contacts-sync")
    sous = p.add_subparsers(dest="commande", required=True)
    s = sous.add_parser("signin")
    s.add_argument("--paste", action="store_true")
    s.add_argument("--browser", action="store_true")
    s.add_argument("--port", type=int, default=PORT)
    sous.add_parser("once")
    sous.add_parser("status")
    sous.add_parser("signout")
    args = p.parse_args(argv)
    os.umask(0o077)
    try:
        return {"signin": cmd_signin, "once": cmd_once, "status": cmd_status,
                "signout": cmd_signout}[args.commande](args)
    except (Echec, OSError) as e:
        ecrire_etat("error", str(e)[:120])
        print(e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
