#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/zmusiqued/tests : les médias d'essai de Musique
# (scripts/medias-essai-musique.sh) fabriqués dans un dossier personnel
# temporaire, puis balayés par le vrai zmusiqued : ce que LISEZ-MOI.txt
# promet est vérifié dans la base. Ensuite : un second passage du script est
# accepté (même dossier marqué), un dossier non marqué est refusé.
# Usage : test-medias-essai.py DOSSIER_DU_BINAIRE SCRIPT
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.

import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import outils
from outils import verifier

binaire = os.path.join(sys.argv[1], "zmusiqued")
script = sys.argv[2]
bac = outils.Bac()
dest = os.path.join(bac.musique, "essais-ztos")
os.makedirs(bac.maison + "/Music")	# comme le téléphone : ~/Music existe aussi (relevé R7)

t = time.time()
r = subprocess.run(["bash", script], env=bac.env, capture_output=True, text=True, timeout=600)
print("  " + r.stdout.strip().replace("\n", "\n  "))
verifier(r.returncode == 0, "le script va au bout (%d, %s)" % (r.returncode, r.stderr.strip()[-300:]))
print("  mesure : fabrication en %.1f s" % (time.time() - t))
verifier(os.path.isfile(os.path.join(dest, ".essais-ztos")) and os.path.isfile(os.path.join(dest, "LISEZ-MOI.txt")),
         "un seul dossier, marqué, avec son LISEZ-MOI.txt")
taille = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(dest) for f in fs)
verifier(taille <= 30 * 1024 * 1024, "30 Mo au plus (%.1f Mo)" % (taille / 1048576))

code, lignes, fin = bac.balayer(binaire)
verifier(code == 0 and fin.get("lus") == 40 and fin.get("erreurs") == 1,
         "balayage : 40 morceaux lus, 1 erreur (le fichier abîmé) (%s)" % fin)

albums = dict(bac.sql("SELECT a.titre, count(m.id) FROM album a JOIN morceau m ON m.album_id = a.id GROUP BY a.id"))
print("  albums : %s" % albums)
for titre, n in (("Lumières d'hiver", 8), ("Grand Large (Édition intégrale)", 10), ("Nocturnes", 6),
                 ("Signaux faibles", 6), ("Compilation d'essai ztOS", 6)):
    verifier(albums.get(titre) == n, "album « %s » : %d morceaux (%s)" % (titre, n, albums.get(titre)))
artistes = sorted(n for (n,) in bac.sql("SELECT nom FROM artiste"))
print("  artistes : %s" % artistes)
for nom in ("Élodie Mérieux", "Les Marées Hautes", "Kōji & the Ångström Quartet", "Orchestre de l'Essai",
            outils.ARTISTES_DIVERS if hasattr(outils, "ARTISTES_DIVERS") else "Artistes divers"):
    verifier(nom in artistes, "artiste « %s »" % nom)
verifier(bac.sql("SELECT ar.nom FROM album a JOIN artiste ar ON ar.id = a.artiste_id"
                 " WHERE a.titre = 'Compilation d''essai ztOS'")[0][0] == "Artistes divers",
         "la compilation est rangée sous « Artistes divers »")
pieces = bac.sql("SELECT ar.nom, count(m.id) FROM album a JOIN artiste ar ON ar.id = a.artiste_id"
                 " JOIN morceau m ON m.album_id = a.id WHERE a.titre = 'Pièces détachées' GROUP BY a.id")
verifier(pieces == [("Orchestre de l'Essai", 4)],
         "« Pièces détachées » reste un album de l'Orchestre (4 morceaux, sans artiste compris), pas une compilation (%s)" % pieces)
verifier(bac.sql("SELECT tri FROM artiste WHERE nom = 'Les Marées Hautes'")[0][0].startswith("marees"),
         "« Les Marées Hautes » se range sous M (article ôté, accents pliés)")
ordre = [t for (t,) in bac.sql("SELECT m.titre FROM morceau m JOIN album a ON a.id = m.album_id"
                               " WHERE a.titre LIKE 'Grand Large%' ORDER BY m.disque, m.piste")]
verifier(ordre[:2] == ["Vague 1.1", "Vague 1.2"] and ordre[5:7] == ["Vague 2.1", "Vague 2.2"],
         "album double : disque 1 puis disque 2 (%s)" % ordre)
pochettes = dict(bac.sql("SELECT titre, pochette IS NOT NULL AND pochette != '' FROM album"))
verifier(pochettes.get("Lumières d'hiver") and pochettes.get("Grand Large (Édition intégrale)")
         and pochettes.get("Nocturnes") and pochettes.get("Compilation d'essai ztOS"),
         "pochettes : intégrées (FLAC, MP3, M4A) et dans le dossier (Ogg) (%s)" % pochettes)
verifier(not pochettes.get("Signaux faibles"), "« Signaux faibles » : aucune pochette, comme prévu")
long_ = bac.sql("SELECT length(titre) FROM morceau WHERE titre LIKE 'Un titre délibérément%'")
verifier(long_ and long_[0][0] > 150, "le titre très long est gardé entier (%s caractères)" % (long_ and long_[0][0]))
verifier(bac.sql("SELECT count(*) FROM morceau WHERE titre = '東京の雨'")[0][0] == 1, "titre en japonais lu en UTF-8")
sans = bac.sql("SELECT m.titre, ar.nom FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id"
               " WHERE m.chemin LIKE '%piste sans étiquette.mp3'")
verifier(sans and sans[0][1] == "Artiste inconnu", "le morceau sans étiquette : artiste inconnu (%s)" % sans)
for mot, attendu in (("ete", "Été indien"), ("marees", None)):
    motif = "%" + mot + "%"
    n = bac.sql("SELECT count(*) FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id"
                " WHERE m.tri LIKE ?1 OR ar.tri LIKE ?1", (motif,))[0][0]
    verifier(n > 0, "recherche « %s » : trouvé (%d)" % (mot, n))

# un second passage est accepté (dossier marqué) ; un dossier non marqué est refusé
r = subprocess.run(["bash", script], env=bac.env, capture_output=True, text=True, timeout=600)
verifier(r.returncode == 0, "second passage du script sur le même dossier : accepté")
autre = os.path.join(bac.racine, "a-moi")
os.makedirs(autre)
with open(os.path.join(autre, "precieux.txt"), "w") as f:
    f.write("à garder\n")
r = subprocess.run(["bash", script, autre], env=bac.env, capture_output=True, text=True, timeout=60)
verifier(r.returncode == 4 and os.listdir(autre) == ["precieux.txt"],
         "un dossier qui existe sans la marque : refusé, rien n'y est écrit (%d)" % r.returncode)

bac.fermer()
outils.bilan("test-medias-essai")
