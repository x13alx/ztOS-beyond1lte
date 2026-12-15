#!/usr/bin/env python3
"""Liste des paquets à ajouter à l'image pour avoir les paquets demandés.

ztOS 0.6, shell 26 (Navigateur), essai de faisabilité de WPE WebKit.
Lit une base locale de pacman (celle de l'image) et des bases de dépôts
(core.db, extra.db, alarm.db), sans pacman et sans rien installer.

usage : lot-wpe.py LOCAL SYNC paquet...
  LOCAL : dossier « local » de la base de pacman de l'image
  SYNC  : dossier des fichiers core.db, extra.db, alarm.db

sortie, une ligne par paquet nouveau, triée par nom :
  nom version depot fichier sha256 taille_telechargee taille_installee
Code de sortie 2 si une dépendance est introuvable.

Limites : les contraintes de version ne sont pas vérifiées (c'est l'essai de
liaison de prepare-lot-wpe.sh qui dit si les bibliothèques de l'image
conviennent) ; quand plusieurs paquets fournissent une dépendance, on prend
celui qui est installé, sinon celui qui porte ce nom, sinon le premier dans
l'ordre des dépôts, et le choix est écrit sur la sortie d'erreur.
"""
import os
import re
import sys
import tarfile

DEPOTS = ["core", "extra", "alarm"]


def fiche(texte):
    """Une fiche « desc » de pacman : %CLE% puis ses lignes."""
    champs, cle = {}, None
    for ligne in texte.splitlines():
        if len(ligne) > 2 and ligne[0] == "%" and ligne[-1] == "%":
            cle = ligne[1:-1]
            champs[cle] = []
        elif ligne and cle:
            champs[cle].append(ligne)
    return champs


def sans_version(dep):
    return re.split(r"[<>=]", dep, maxsplit=1)[0]


def lire_local(dossier):
    noms, fournis = set(), set()
    for entree in os.listdir(dossier):
        chemin = os.path.join(dossier, entree, "desc")
        if not os.path.isfile(chemin):
            continue
        with open(chemin, encoding="utf-8", errors="replace") as f:
            c = fiche(f.read())
        noms.add(c["NAME"][0])
        fournis.update(sans_version(x) for x in c.get("PROVIDES", []))
    return noms, fournis


def lire_depots(dossier):
    paquets = {}
    for depot in DEPOTS:
        chemin = os.path.join(dossier, depot + ".db")
        if not os.path.isfile(chemin):
            sys.exit(f"lot-wpe : base absente : {chemin}")
        fiches = {}
        with tarfile.open(chemin) as archive:
            for membre in archive:
                if not membre.isfile():
                    continue
                rep, _, nom = membre.name.rpartition("/")
                if nom in ("desc", "depends"):
                    texte = archive.extractfile(membre).read().decode("utf-8", "replace")
                    fiches.setdefault(rep, {}).update(fiche(texte))
        for c in fiches.values():
            nom = c["NAME"][0]
            if nom in paquets:
                continue
            paquets[nom] = {
                "version": c["VERSION"][0],
                "depot": depot,
                "fichier": c["FILENAME"][0],
                "sha256": c.get("SHA256SUM", ["-"])[0],
                "csize": int(c.get("CSIZE", ["0"])[0]),
                "isize": int(c.get("ISIZE", ["0"])[0]),
                "deps": [sans_version(x) for x in c.get("DEPENDS", [])],
                "fournit": [sans_version(x) for x in c.get("PROVIDES", [])],
            }
    return paquets


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    installes, fournis_local = lire_local(sys.argv[1])
    depots = lire_depots(sys.argv[2])
    fournisseurs = {}
    for nom, p in depots.items():
        for x in p["fournit"]:
            fournisseurs.setdefault(x, []).append(nom)

    nouveaux, introuvables = {}, []
    a_voir = list(sys.argv[3:])
    while a_voir:
        dep = a_voir.pop()
        if dep in installes or dep in fournis_local or dep in nouveaux:
            continue
        if any(dep in p["fournit"] for p in nouveaux.values()):
            continue
        if dep in depots:
            nom = dep
        elif dep in fournisseurs:
            nom = fournisseurs[dep][0]
            if len(fournisseurs[dep]) > 1:
                print(f"choix : {dep} -> {nom} (parmi {', '.join(fournisseurs[dep])})",
                      file=sys.stderr)
        else:
            introuvables.append(dep)
            continue
        if nom in installes or nom in nouveaux:
            continue
        nouveaux[nom] = depots[nom]
        a_voir.extend(depots[nom]["deps"])

    for nom in sorted(nouveaux):
        p = nouveaux[nom]
        print(nom, p["version"], p["depot"], p["fichier"], p["sha256"], p["csize"], p["isize"])
    if introuvables:
        print("INTROUVABLES : " + " ".join(sorted(set(introuvables))), file=sys.stderr)
        sys.exit(2)


main()
