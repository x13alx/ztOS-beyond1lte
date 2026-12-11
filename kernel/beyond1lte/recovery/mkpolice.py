#!/usr/bin/env python3
"""mkpolice : fabrique les polices embarquées de zrecovery.

  python3 mkpolice.py DOSSIER_OPEN_SANS DOSSIER_SOURCE_CODE_PRO SORTIE.zpol

Les dossiers sont les « files » des paquets npm @fontsource/open-sans et
@fontsource/source-code-pro (fichiers woff2 latin et latin-ext).
Open Sans : Copyright 2020 The Open Sans Project Authors. Source Code Pro :
© 2023 Adobe, nom réservé « Source ». Toutes deux sous licence SIL OFL 1.1
(OFL-OpenSans.txt et OFL-SourceCodePro.txt, à côté de ce fichier). Le fichier
produit est une version dérivée : il ne porte le nom d'aucune des deux polices.

Le fichier .zpol ne contient que ce dont zrecovery a besoin : pour chaque
fonte, les contours des caractères (courbes du second degré, comme dans le
fichier d'origine) et leur avance. zrecovery les remplit lui-même à la taille
voulue : aucune bibliothèque de texte sur le téléphone, et les mêmes fontes
pour toutes les tailles d'écran. Ces polices n'ont pas de crénage.

Format (petit-boutiste) :
  en-tête : "ZPOL1\\0", u16 nombre de fontes
  fonte   : u16 identifiant, u16 unités par cadratin, i16 ascendante, i16 descendante,
            u16 nombre de caractères, u32 taille des contours
    caractères (triés par code) : u32 code, u16 avance, u32 position des contours
    contours d'un caractère     : u16 nombre de contours ; par contour : u16 nombre
                                  de points ; par point : i16 x, i16 y, u8 sur la courbe
"""
import os, struct, sys
from fontTools.ttLib import TTFont

# identifiant dans zrecovery, famille, graisse du fichier
FONTES = ((300, "open-sans", 300), (400, "open-sans", 400), (600, "open-sans", 600),
          (1400, "source-code-pro", 400))
# Latin de base, Latin-1, Latin étendu A, et la ponctuation des six langues
CODES = set(list(range(0x20, 0x7F)) + list(range(0xA0, 0x180)) +
            [0x2013, 0x2014, 0x2018, 0x2019, 0x201A, 0x201C, 0x201D, 0x201E, 0x2026, 0x2039, 0x203A, 0x20AC, 0x2022])

def fonte(dossier, famille, graisse, ident):
    carac = {}
    for sous in ("latin", "latin-ext"):
        p = TTFont(os.path.join(dossier, "%s-%s-%d-normal.woff2" % (famille, sous, graisse)))
        if "glyf" not in p:
            sys.exit("mkpolice : %s n'a pas de contours TrueType" % famille)
        upm, asc, desc = p["head"].unitsPerEm, p["hhea"].ascent, p["hhea"].descent
        glyf, hmtx = p["glyf"], p["hmtx"]
        for code, nom in p.getBestCmap().items():
            if code not in CODES or code in carac:
                continue
            g, contours = glyf[nom], []
            if g.numberOfContours != 0:
                coords, fins, drapeaux = g.getCoordinates(glyf)
                debut = 0
                for fin in fins:
                    contours.append([(coords[i][0], coords[i][1], drapeaux[i] & 1) for i in range(debut, fin + 1)])
                    debut = fin + 1
            carac[code] = (hmtx[nom][0], contours)
    table, contours = b"", b""
    for c in sorted(carac):
        avance, cs = carac[c]
        table += struct.pack("<IHI", c, avance, len(contours))
        contours += struct.pack("<H", len(cs))
        for pts in cs:
            contours += struct.pack("<H", len(pts)) + b"".join(struct.pack("<hhB", round(x), round(y), s) for x, y, s in pts)
    print("fonte %d (%s %d) : %d caractères, %d octets" % (ident, famille, graisse, len(carac), len(table) + len(contours)))
    return struct.pack("<HHhhHI", ident, upm, asc, desc, len(carac), len(contours)) + table + contours

def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    dossiers = {"open-sans": sys.argv[1], "source-code-pro": sys.argv[2]}
    corps = b"".join(fonte(dossiers[fam], fam, g, i) for i, fam, g in FONTES)
    with open(sys.argv[3], "wb") as f:
        f.write(b"ZPOL1\0" + struct.pack("<H", len(FONTES)) + corps)
    print("ZPOL_OK : %s, %d octets" % (sys.argv[3], 8 + len(corps)))

main()
