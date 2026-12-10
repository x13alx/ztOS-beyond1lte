#!/usr/bin/env python3
# verif-rendu-ztcamera : contrôle du CONTENU du rendu de ztCamera sans caméra
# (correctif 0013 de ztMETRO, ztcamera --render). Écrit pour ztOS beyond1lte,
# 2026-11-26. Python seul (zlib, struct) : aucune dépendance, dans WSL.
#
#   python3 scripts/verif-rendu-ztcamera.py RENDU.png
#
# Le rendu fait 360 x 740 points à l'échelle 2 (720 x 1480 pixels). Contrôles :
#   1 image entièrement opaque (un rendu transparent s'affiche en blanc : le
#     défaut vu par x13alx ; les contrôles 2 à 4 lisent l'image posée sur du noir) ;
#   2 le centre (hors bande du texte) noir à plus de 90 % ;
#   3 une bande de texte claire au milieu (« Aucune caméra disponible »,
#     ztcamera.c : centrée, haut à h/2 - 14 points, corps 20) : des pixels
#     clairs, mais pas une bande pleine ;
#   4 le déclencheur grisé : son anneau visible, mais pas blanc (alpha 0,3).
# Sortie : une ligne OK/KO par contrôle ; code 0 si tout est OK.
import struct
import sys
import zlib


def lire_png(chemin):
    with open(chemin, "rb") as f:
        d = f.read()
    if d[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit("pas un PNG")
    pos, idat, w = 8, b"", None
    while pos < len(d):
        n, t = struct.unpack(">I4s", d[pos:pos + 8])
        c = d[pos + 8:pos + 8 + n]
        if t == b"IHDR":
            w, h, prof, coul, _, _, entrelace = struct.unpack(">IIBBBBB", c)
            if prof != 8 or coul not in (2, 6) or entrelace:
                sys.exit(f"PNG non pris en charge (profondeur {prof}, couleur {coul}, entrelacé {entrelace})")
            bpp = 4 if coul == 6 else 3
        elif t == b"IDAT":
            idat += c
        pos += 12 + n
    brut = zlib.decompress(idat)
    ligne = w * bpp
    px, prec, i = [], bytearray(ligne), 0
    for _ in range(h):
        filtre, cur = brut[i], bytearray(brut[i + 1:i + 1 + ligne])
        i += 1 + ligne
        for x in range(ligne):
            a = cur[x - bpp] if x >= bpp else 0
            b = prec[x]
            c = prec[x - bpp] if x >= bpp else 0
            if filtre == 1:
                cur[x] = (cur[x] + a) & 255
            elif filtre == 2:
                cur[x] = (cur[x] + b) & 255
            elif filtre == 3:
                cur[x] = (cur[x] + (a + b) // 2) & 255
            elif filtre == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                cur[x] = (cur[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        px.append(bytes(cur))
        prec = cur
    return w, h, bpp, px


def main():
    w, h, bpp, px = lire_png(sys.argv[1])
    k = w / 360.0	# pixels par point
    ko = 0

    def res(ok, texte):
        nonlocal ko
        print(("OK  " if ok else "KO  ") + texte)
        ko += 0 if ok else 1

    def pixel(x, y):
        # couleurs posées sur du noir (le PNG de cairo n'est pas prémultiplié :
        # un anneau à alpha 0,3 y est blanc, alpha 77) ; alpha à part (contrôle 1)
        r = px[y][x * bpp:(x + 1) * bpp]
        a = r[3] if bpp == 4 else 255
        return r[0] * a // 255, r[1] * a // 255, r[2] * a // 255, a

    # 1 opaque
    transp = sum(1 for y in range(0, h, 4) for x in range(0, w, 4) if pixel(x, y)[3] < 255)
    res(transp == 0, f"image opaque ({transp} pixels non opaques sur la grille 4 x 4)")
    # bande du texte : de h/2 - 14 - 4 à h/2 - 14 + 30 points, 10 % à 90 % de la largeur
    t0, t1 = int((370 - 18) * k), int((370 + 16) * k)
    x0, x1 = int(0.10 * w), int(0.90 * w)
    # 2 centre noir : 20 % à 80 % de la largeur, 25 % à 75 % de la hauteur, hors bande du texte
    tot = noir = 0
    for y in range(int(0.25 * h), int(0.75 * h), 2):
        if t0 <= y < t1:
            continue
        for x in range(int(0.20 * w), int(0.80 * w), 2):
            r, g, b, _ = pixel(x, y)
            tot += 1
            noir += max(r, g, b) < 24
    res(tot and noir / tot > 0.90, f"centre noir : {100 * noir / max(tot, 1):.1f} % (plus de 90 % attendu)")
    # 3 texte clair au milieu
    tot = clair = 0
    for y in range(t0, t1):
        for x in range(x0, x1):
            r, g, b, _ = pixel(x, y)
            tot += 1
            clair += min(r, g, b) > 150
    part = clair / max(tot, 1)
    res(clair >= 300 and part < 0.5, f"texte clair au milieu : {clair} pixels clairs ({100 * part:.1f} % de la bande)")
    # 4 déclencheur grisé : anneau de rayon 34 points autour de (largeur - 56, hauteur - 56)
    cx, cy = (360 - 56) * k, (740 - 56) * k
    vmax = 0
    for y in range(int(cy - 40 * k), int(cy + 40 * k)):
        for x in range(int(cx - 40 * k), int(cx + 40 * k)):
            r, g, b, _ = pixel(x, y)
            vmax = max(vmax, r, g, b)
    res(40 <= vmax <= 140, f"déclencheur grisé : pixel le plus clair {vmax} (entre 40 et 140 attendu)")
    sys.exit(1 if ko else 0)


main()
