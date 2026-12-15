#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Banc du balayage de la bibliothèque : de vrais fichiers fabriqués par ffmpeg
# (un par conteneur d'étiquettes), balayés par « zmusiqued --balayage », puis la
# base est relue. Usage : test-balayage.py DOSSIER_DES_BINAIRES
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
bac = outils.Bac()
M = bac.musique
t0 = time.time()

rouge = os.path.join(bac.racine, "rouge.png")
grande = os.path.join(bac.racine, "grande.png")
outils.image(rouge, 64, "red")
outils.image(grande, 1200, "blue")

# Un album ordinaire, en FLAC, avec une grande image incluse dans le premier morceau.
A = M + "/Édith Piaf/La Vie en rose"
outils.son(A + "/01 - La Vie en rose.flac", {"title": "La Vie en rose", "artist": "Édith Piaf",
           "album": "La Vie en rose", "track": "1/3", "date": "1947-01-04", "genre": "Chanson",
           "disc": "1/1"}, image=grande)
outils.son(A + "/02 - Milord.flac", {"title": "Milord", "artist": "Édith Piaf",
           "album": "La Vie en rose", "track": "2/3", "date": "1947"})
# Le même artiste, écrit autrement, dans un autre conteneur (ID3) : un seul artiste en base.
outils.son(M + "/divers/hymne.mp3", {"title": "Hymne à l'amour", "artist": "EDITH PIAF",
           "album": "Hymne", "track": "7", "date": "1950"}, codec="libmp3lame")
# Commentaires Vorbis (portés par le flux, pas par le fichier), Opus, MP4, ASF.
outils.son(M + "/formats/a.ogg", {"title": "Vorbis", "artist": "Les Formats", "album": "Conteneurs",
           "tracknumber": "1", "albumartist": "Les Formats"}, codec="libvorbis")
outils.son(M + "/formats/b.opus", {"title": "Opus", "artist": "Les Formats", "album": "Conteneurs",
           "tracknumber": "2", "albumartist": "Les Formats"}, codec="libopus")
outils.son(M + "/formats/c.m4a", {"title": "AAC", "artist": "Les Formats", "album": "Conteneurs",
           "track": "3", "album_artist": "Les Formats"}, codec="aac")
outils.son(M + "/formats/d.wma", {"title": "WMA", "artist": "Les Formats", "album": "Conteneurs",
           "track": "4", "album_artist": "Les Formats"}, codec="wmav2")
outils.son(M + "/formats/e.m4a.alac.m4a", {"title": "ALAC", "artist": "Les Formats",
           "album": "Conteneurs", "track": "5", "album_artist": "Les Formats"}, codec="alac")
# Sans aucune étiquette : nom du fichier, nom du dossier, artiste inconnu ; image du dossier.
outils.son(M + "/Sans étiquettes/Morceau nu.wav")
outils.image(M + "/Sans étiquettes/Cover.JPG", 64, "green")
# Compilation : même album, même dossier, artistes différents, pas d'artiste de l'album.
outils.son(M + "/Compil/1.mp3", {"title": "Un", "artist": "Premier", "album": "Tubes"}, codec="libmp3lame")
outils.son(M + "/Compil/2.mp3", {"title": "Deux", "artist": "Second", "album": "Tubes"}, codec="libmp3lame")
outils.son(M + "/Compil/3.mp3", {"title": "Trois", "artist": "Premier", "album": "Tubes"}, codec="libmp3lame")
# Même titre d'album chez un autre artiste, dans un autre dossier : pas une compilation.
outils.son(M + "/Autre/x.mp3", {"title": "X", "artist": "Troisième", "album": "Tubes"}, codec="libmp3lame")
# Ce qui ne doit pas entrer.
with open(M + "/formats/abime.mp3", "wb") as f:
    f.write(b"ceci n'est pas un fichier audio\n" * 40)
with open(M + "/formats/liste.m3u", "w") as f:
    f.write("a.ogg\n")
outils.son(M + "/.cache/secret.mp3", {"title": "Caché"}, codec="libmp3lame")
print("fichiers d'essai : %.1f s" % (time.time() - t0))

# ---- premier passage
t1 = time.time()
code, lignes, fin = bac.balayer(binaire)
print("premier passage : %.2f s, %s" % (time.time() - t1, lignes[-1]))
verifier(code == 0, "le balayage sort en 0")
verifier(fin.get("vus") == 14 and fin.get("lus") == 13 and fin.get("erreurs") == 1 and fin.get("retires") == 0,
         "premier passage : 14 vus, 13 lus, 1 illisible (%s)" % fin)
verifier(any(l.startswith("dossier ") for l in lignes), "une ligne de progrès par dossier")
verifier(oct(os.stat(bac.base).st_mode & 0o777) == "0o600", "la base est en 600")
verifier(oct(os.stat(os.path.dirname(bac.base)).st_mode & 0o777) == "0o700", "son dossier est en 700")
verifier(bac.sql("PRAGMA user_version")[0][0] == 1 and bac.sql("PRAGMA journal_mode")[0][0] == "wal",
         "version 1, journal WAL")

verifier(bac.sql("SELECT count(*) FROM morceau")[0][0] == 13, "13 morceaux")
piaf = bac.sql("SELECT id, nom FROM artiste WHERE tri = 'edith piaf'")
verifier(len(piaf) == 1 and piaf[0][1] == "Édith Piaf", "un seul artiste pour les deux écritures (%s)" % piaf)
verifier(bac.sql("SELECT count(*) FROM morceau WHERE artiste_id = ?", (piaf[0][0],))[0][0] == 3,
         "ses trois morceaux")

m = bac.sql("SELECT m.titre, m.piste, m.disque, m.annee, m.genre, m.format, m.frequence, m.canaux,"
            " m.duree_ms, a.titre, a.annee, a.pochette FROM morceau m JOIN album a ON a.id = m.album_id"
            " WHERE m.tri = 'vie en rose'")
verifier(len(m) == 1, "le morceau est rangé sous sa clé sans article")
if m:
    (titre, piste, disque, annee, genre, forme, frequence, canaux, duree, album, annee_album, pochette) = m[0]
    verifier((titre, piste, disque, annee, genre, forme) == ("La Vie en rose", 1, 1, 1947, "Chanson", "flac"),
             "étiquettes du FLAC (%s)" % (m[0],))
    verifier(frequence == 44100 and canaux == 1 and 900 <= duree <= 1100, "format et durée (%s)" % (m[0],))
    verifier(album == "La Vie en rose" and annee_album == 1947, "album et année")
    verifier(bool(pochette) and os.path.isfile(os.path.join(bac.pochettes, pochette)), "pochette écrite")
    if pochette:
        with open(os.path.join(bac.pochettes, pochette), "rb") as f:
            debut = f.read(4000)
        verifier(debut[:3] == b"\xff\xd8\xff", "la pochette est un JPEG")
        # Dimensions lues dans l'en-tête SOF0 : l'image de 1200 px doit être ramenée à 480.
        i = debut.find(b"\xff\xc0")
        cote = (debut[i + 5] << 8 | debut[i + 6], debut[i + 7] << 8 | debut[i + 8]) if i > 0 else None
        verifier(cote == (480, 480), "pochette réduite à 480 px (%s)" % (cote,))

for titre, forme in (("Vorbis", "vorbis"), ("Opus", "opus"), ("AAC", "aac"), ("WMA", "wmav2"), ("ALAC", "alac"),
                     ("Hymne à l'amour", "mp3")):
    r = bac.sql("SELECT m.format, m.piste, a.nom FROM morceau m JOIN artiste a ON a.id = m.artiste_id"
                " WHERE m.titre = ?", (titre,))
    verifier(len(r) == 1 and r[0][0] == forme and r[0][1] > 0, "%s : étiquettes lues (%s)" % (titre, r))
conteneurs = bac.sql("SELECT a.id, ar.nom, (SELECT count(*) FROM morceau WHERE album_id = a.id)"
                     " FROM album a JOIN artiste ar ON ar.id = a.artiste_id WHERE a.tri = 'conteneurs'")
verifier(len(conteneurs) == 1 and conteneurs[0][1:] == ("Les Formats", 5),
         "cinq conteneurs, un seul album (%s)" % conteneurs)

nu = bac.sql("SELECT m.titre, ar.nom, a.titre, a.pochette FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id"
             " JOIN album a ON a.id = m.album_id WHERE m.chemin LIKE '%Morceau nu.wav'")
verifier(len(nu) == 1 and nu[0][:3] == ("Morceau nu", "Artiste inconnu", "Sans étiquettes"),
         "sans étiquettes : nom du fichier, artiste inconnu, nom du dossier (%s)" % nu)
verifier(bool(nu and nu[0][3]), "sans image incluse : l'image du dossier (Cover.JPG)")

tubes = bac.sql("SELECT ar.nom, count(m.id) FROM album a JOIN artiste ar ON ar.id = a.artiste_id"
                " LEFT JOIN morceau m ON m.album_id = a.id WHERE a.tri = 'tubes' GROUP BY a.id ORDER BY ar.nom")
verifier(tubes == [("Artistes divers", 3), ("Troisième", 1)],
         "compilation sous Artistes divers, l'autre dossier à part (%s)" % tubes)
verifier(bac.sql("SELECT count(*) FROM morceau WHERE titre = 'Caché'")[0][0] == 0, "dossier caché ignoré")
verifier(bac.sql("SELECT count(*) FROM album WHERE id NOT IN (SELECT album_id FROM morceau)")[0][0] == 0,
         "aucun album vide")

# ---- second passage : rien n'a changé, aucune étiquette relue
ids = dict(bac.sql("SELECT chemin, id FROM morceau"))
code, lignes, fin = bac.balayer(binaire)
verifier(fin.get("lus") == 0 and fin.get("inchanges") == 13 and fin.get("retires") == 0,
         "second passage : rien de relu (%s)" % fin)

# ---- un fichier modifié garde son identifiant ; un fichier retiré emporte son album et son artiste
chemin = A + "/02 - Milord.flac"
bac_ecoutes = ids[chemin]
with outils.sqlite3.connect(bac.base) as db:
    db.execute("UPDATE morceau SET ecoutes = 5 WHERE id = ?", (bac_ecoutes,))
time.sleep(1.1)     # la date de modification est en secondes
outils.son(chemin, {"title": "Milord (1959)", "artist": "Édith Piaf", "album": "La Vie en rose", "track": "2"})
os.remove(M + "/Autre/x.mp3")
code, lignes, fin = bac.balayer(binaire)
verifier(fin.get("lus") == 1 and fin.get("retires") == 1 and fin.get("inchanges") == 11,
         "troisième passage : un relu, un retiré (%s)" % fin)
r = bac.sql("SELECT id, titre, ecoutes FROM morceau WHERE chemin = ?", (chemin,))
verifier(r == [(ids[chemin], "Milord (1959)", 5)], "le morceau modifié garde identifiant et écoutes (%s)" % r)
verifier(bac.sql("SELECT count(*) FROM artiste WHERE nom = 'Troisième'")[0][0] == 0, "artiste sans morceau retiré")
verifier(bac.sql("SELECT count(*) FROM album WHERE tri = 'tubes'")[0][0] == 1, "son album aussi")

# ---- une pochette que plus aucun album ne cite quitte le cache
avant = set(os.listdir(bac.pochettes))
os.remove(M + "/Sans étiquettes/Morceau nu.wav")
bac.balayer(binaire)
apres = set(os.listdir(bac.pochettes))
verifier(len(avant) == 2 and len(apres) == 1, "pochette orpheline retirée du cache (%d puis %d)" % (len(avant), len(apres)))

# ---- liste de dossiers donnée par l'interface : elle fait loi
with outils.sqlite3.connect(bac.base) as db:
    db.execute("INSERT INTO reglage (cle, valeur) VALUES ('dossiers', ?)", (M + "/formats/\n" + M + "/Compil",))
code, lignes, fin = bac.balayer(binaire)
dossiers = [d[0] for d in bac.sql("SELECT chemin FROM dossier ORDER BY chemin")]
verifier(dossiers == [M + "/Compil", M + "/formats"], "dossiers voulus seulement (%s)" % dossiers)
verifier(bac.sql("SELECT count(*) FROM morceau")[0][0] == 8, "les morceaux des dossiers retirés sont partis")
verifier(bac.sql("SELECT count(*) FROM morceau WHERE chemin NOT LIKE ? AND chemin NOT LIKE ?",
                 (M + "/Compil/%", M + "/formats/%"))[0][0] == 0, "il ne reste que ces deux dossiers")

# ---- un dossier absent (carte SD retirée) garde ses morceaux
os.rename(M + "/Compil", M + "/Compil.absent")
code, lignes, fin = bac.balayer(binaire)
verifier(any(l.startswith("absent ") for l in lignes), "le dossier absent est signalé")
verifier(bac.sql("SELECT count(*) FROM morceau WHERE chemin LIKE ?", (M + "/Compil/%",))[0][0] == 3,
         "ses morceaux restent en base")

# ---- deux balayages en même temps : le second s'efface
import subprocess
p1 = subprocess.Popen([binaire, "--balayage"], env=bac.env, stdout=subprocess.PIPE, text=True)
p2 = subprocess.Popen([binaire, "--balayage"], env=bac.env, stdout=subprocess.PIPE, text=True)
s1, s2 = p1.communicate(timeout=60)[0], p2.communicate(timeout=60)[0]
verifier(sorted([p1.returncode, p2.returncode]) in ([0, 3], [0, 0]), "balayages simultanés : 0 et 3 (ou l'un après l'autre)")

# ---- une base d'un programme plus récent n'est jamais écrite
with outils.sqlite3.connect(bac.base) as db:
    db.execute("PRAGMA user_version = 99")
code, lignes, fin = bac.balayer(binaire)
verifier(code == 4 and lignes[-1].startswith("refus"), "base plus récente : refus (%d, %s)" % (code, lignes[-1:]))

bac.fermer()

# ---- ~/Musique et ~/Music ensemble (le téléphone a ~/Music ; des médias d'essai posés dans ~/Musique) :
# sans réglage, les deux sont balayés
bac = outils.Bac()
outils.son(bac.musique + "/essais/un.flac", {"title": "Dans Musique", "artist": "A"})
os.makedirs(bac.maison + "/Music/Album")
outils.son(bac.maison + "/Music/Album/deux.flac", {"title": "Dans Music", "artist": "B"})
code, lignes, fin = bac.balayer(binaire)
titres = sorted(t for (t,) in bac.sql("SELECT titre FROM morceau"))
verifier(code == 0 and titres == ["Dans Music", "Dans Musique"], "~/Musique et ~/Music sont balayés tous les deux (%s)" % titres)
verifier(bac.sql("SELECT count(*) FROM dossier")[0][0] == 2, "deux dossiers, sans doublon")
bac.fermer()

# ---- un morceau sans artiste dans le dossier d'un album à l'artiste explicite : il rejoint l'album,
# pas de compilation ; dans les deux ordres de lecture (noms inversés d'un dossier à l'autre)
bac = outils.Bac()
for dossier, (premier, second) in (("Un", ("a.flac", "b.flac")), ("Deux", ("b.flac", "a.flac"))):
    d = bac.musique + "/" + dossier
    outils.son(d + "/" + premier, {"title": "Avec", "artist": "Orch", "album": dossier, "album_artist": "Orch"})
    outils.son(d + "/" + second, None)
code, lignes, fin = bac.balayer(binaire)
r = bac.sql("SELECT a.titre, ar.nom, count(m.id) FROM album a JOIN artiste ar ON ar.id = a.artiste_id"
            " JOIN morceau m ON m.album_id = a.id GROUP BY a.id ORDER BY a.titre")
verifier(r == [("Deux", "Orch", 2), ("Un", "Orch", 2)],
         "morceau sans artiste : il rejoint l'album de l'artiste explicite, dans les deux ordres (%s)" % r)
bac.fermer()
outils.bilan("test-balayage")
