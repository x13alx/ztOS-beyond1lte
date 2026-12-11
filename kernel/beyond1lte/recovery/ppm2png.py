#!/usr/bin/env python3
"""ppm2png : convertit les images PPM de zrecovery-image en PNG, sans bibliothèque.

  python3 ppm2png.py DOSSIER     chaque *.ppm de DOSSIER (et sous-dossiers) devient un .png, le .ppm est supprimé
"""
import os, struct, sys, zlib

def convertir(chemin):
    with open(chemin, "rb") as f:
        data = f.read()
    champs, pos = [], 0
    while len(champs) < 4:                       # "P6", largeur, hauteur, 255
        fin = pos
        while data[fin:fin + 1] not in (b" ", b"\n"):
            fin += 1
        champs.append(data[pos:fin])
        pos = fin + 1
    if champs[0] != b"P6" or champs[3] != b"255":
        sys.exit("ppm2png : %s n'est pas un PPM binaire 8 bits" % chemin)
    w, h = int(champs[1]), int(champs[2])
    pixels = data[pos:pos + 3 * w * h]
    lignes = b"".join(b"\0" + pixels[y * 3 * w:(y + 1) * 3 * w] for y in range(h))
    def bloc(nom, corps):
        return struct.pack(">I", len(corps)) + nom + corps + struct.pack(">I", zlib.crc32(nom + corps))
    png = (b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
           bloc(b"IDAT", zlib.compress(lignes, 9)) + bloc(b"IEND", b""))
    with open(chemin[:-4] + ".png", "wb") as f:
        f.write(png)
    os.remove(chemin)

def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    n = 0
    for racine, _, fichiers in os.walk(sys.argv[1]):
        for nom in sorted(fichiers):
            if nom.endswith(".ppm"):
                convertir(os.path.join(racine, nom))
                n += 1
    print("PNG_OK : %d images" % n)

main()
