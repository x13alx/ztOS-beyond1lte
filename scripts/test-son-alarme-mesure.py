#!/usr/bin/env python3
# test-son-alarme-mesure.py DOSSIER : mesures des trois sons d'alarme
# (scripts/son-alarme.py), pour test-son-alarme-b1lte.sh. Code 0 si tout est
# dans les bornes. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-14, branche 06-s14-son.
import array
import math
import os
import sys
import wave

DUREES = {'ztos-alarme.wav': 3.0, 'ztos-alarme-douce.wav': 2.4, 'ztos-alarme-vive.wav': 1.5}


def dbfs(x):
    return 20 * math.log10(x / 32768) if x > 0 else -120.0


def bande(v, f_bas, f_haut):
    """Part de l'énergie entre f_bas et f_haut, par une DFT sur 2048
    échantillons (tous, sans sous-échantillonnage : pas de repliement) pris
    autour de la crête, une raie sur deux."""
    n = 2048
    i0 = max(0, max(range(len(v)), key=lambda i: abs(v[i])) - n // 2)
    x = v[i0:i0 + n]
    n = len(x)
    tot = dedans = 0.0
    for k in range(1, n // 2, 2):
        re = sum(x[j] * math.cos(2 * math.pi * k * j / n) for j in range(n))
        im = sum(x[j] * math.sin(2 * math.pi * k * j / n) for j in range(n))
        p = re * re + im * im
        f = k * 48000 / n
        tot += p
        if f_bas <= f <= f_haut:
            dedans += p
    return dedans / tot if tot else 0.0


def main(d):
    bon = True
    for nom, duree in DUREES.items():
        w = wave.open(os.path.join(d, nom))
        fmt = (w.getnchannels(), w.getsampwidth(), w.getframerate())
        n = w.getnframes()
        a = array.array('h', w.readframes(n))
        g, dr = a[0::2], a[1::2]
        crete = dbfs(max(abs(x) for x in g))
        cont = sum(g) / len(g)
        bord = max(abs(x) for x in list(g[:24]) + list(g[-24:]))
        part = bande(g, 400, 4000)
        ok = (fmt == (2, 2, 48000) and abs(n / 48000 - duree) < 0.001 and g == dr
              and -3.1 <= crete <= -2.9 and bord < 200 and abs(cont) < 50 and part > 0.9)
        print('%-24s %s %.2f s crete %.2f dBFS bords %d continu %.1f bande %.2f %s'
              % (nom, fmt, n / 48000, crete, bord, cont, part, 'ok' if ok else 'HORS BORNES'))
        bon = bon and ok
    return 0 if bon else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
