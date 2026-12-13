#!/usr/bin/python3
# niveaux.py : niveaux d'un enregistrement des deux micros (partie micro de
# la séance groupée de la 0.5.2). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-12. Même mesure que micro-m6.sh (séance 6) :
# S32_LE, 2 voies, 48 kHz ; la première demi-seconde est écartée (rampe
# d'entrée), la composante continue retirée ; crête et efficace en dBFS sur
# 16 bits, saturation = part des échantillons à 32760 ou plus.
#
#   python3 -I niveaux.py FICHIER.wav SECONDES_MIN
#
# Sortie, une ligne par micro, lisible par micro.sh :
#   NIVEAU dmic1 crete=-16.2 efficace=-36.0 sature=0.000
# puis, au besoin, des lignes « PROBLEME … ». Rien d'autre n'est gardé :
# micro.sh efface le fichier aussitôt après.
import array
import math
import sys
import wave


def dbfs(x):
    return 20 * math.log10(x / 32768) if x > 0 else -120.0


def main():
    if len(sys.argv) != 3:
        print('PROBLEME usage : niveaux.py FICHIER SECONDES_MIN')
        return 2
    try:
        w = wave.open(sys.argv[1])
    except Exception as e:
        print('PROBLEME enregistrement illisible : %s' % type(e).__name__)
        return 1
    n, l, k, f = w.getnframes(), w.getsampwidth(), w.getnchannels(), w.getframerate()
    b = w.readframes(n)
    print('enregistre : %d trames, %.2f s, %d bits, %d voies, %d Hz' % (n, n / max(f, 1), 8 * l, k, f))
    if l != 4 or k != 2 or f != 48000 or n < 48000 * float(sys.argv[2]):
        print('PROBLEME format ou duree inattendus')
        return 1
    a = array.array('i', b)
    if sys.byteorder != 'little':
        a.byteswap()
    for i, nom in enumerate(('dmic1', 'dmic2')):
        v = [x >> 16 for x in a[i::2]][24000:]
        m = sum(v) / len(v)
        c = max(abs(x - m) for x in v)
        e = math.sqrt(sum((x - m) ** 2 for x in v) / len(v))
        s = sum(1 for x in v if abs(x) >= 32760) / len(v)
        print('NIVEAU %s crete=%.1f efficace=%.1f sature=%.3f' % (nom, dbfs(c), dbfs(e), 100 * s))
    return 0


if __name__ == '__main__':
    sys.exit(main())
