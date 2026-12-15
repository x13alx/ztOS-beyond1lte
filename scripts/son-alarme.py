#!/usr/bin/env python3
# son-alarme.py DOSSIER : les sons d'alarme de ztOS, faits par synthèse.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14,
# branche 06-s14-son (0.6, suite 1, lot 2 ; demande du shell 23, question 4 de
# 06-s23-pret.md). Aucun fichier repris d'ailleurs : chaque échantillon est
# calculé ici. Lancé à la construction de l'image (couche.d/80-s14-alarme.sh),
# qui pose les trois fichiers dans /usr/local/share/sounds/ztos/alarm, là où
# zalarmd cherche d'abord « ztos-alarme.wav » (applis/zalarmd/sortie.c).
#
# zalarmd joue le fichier EN BOUCLE (pw-play relancé) : chaque fichier est un
# cycle, qui commence et finit au silence (pas de clic à la reprise).
# Format : WAV PCM 16 bits, 48 000 Hz, deux voies identiques (comme la
# sonnerie de l'image). Crête à -3 dBFS : le plafond des haut-parleurs et le
# volume de la sonnerie font le reste.
#   ztos-alarme.wav        (par défaut) quatre notes montantes de cloche
#                          (mi, sol dièse, si, mi), un accord qui s'éteint ; 3 s
#   ztos-alarme-douce.wav  deux notes de marimba, lentes (do, sol) ; 2,4 s
#   ztos-alarme-vive.wav   quatre bips rapprochés, puis un silence ; 1,5 s
# Déterministe : mêmes octets à chaque construction (aucun hasard, valeurs
# arrondies une à une).
import math
import os
import struct
import sys
import wave

TAUX = 48000
CRETE = 10 ** (-3 / 20)          # -3 dBFS
NOMS = ('ztos-alarme.wav', 'ztos-alarme-douce.wav', 'ztos-alarme-vive.wav')


def note(f, debut, duree, partiels, attaque, chute, n):
    """Une note : somme de partiels (rapport, amplitude, chute propre en s),
    montée en `attaque` s, enveloppe exponentielle de constante `chute`,
    ajoutée à partir de l'échantillon `debut` dans une liste de n valeurs."""
    out = [0.0] * n
    d0 = int(debut * TAUX)
    nb = min(int(duree * TAUX), n - d0)
    a = max(1, int(attaque * TAUX))
    for i in range(nb):
        t = i / TAUX
        env = min(1.0, i / a) * math.exp(-t / chute)
        s = 0.0
        for rapport, amp, ch in partiels:
            s += amp * math.exp(-t / ch) * math.sin(2 * math.pi * f * rapport * t)
        out[d0 + i] = env * s
    return out


def melange(n, *pistes):
    return [sum(p[i] for p in pistes) for i in range(n)]


def fondu_fin(v, duree):
    """Les `duree` dernières secondes ramenées à zéro (cosinus) : la boucle
    reprend sans clic."""
    k = int(duree * TAUX)
    n = len(v)
    for i in range(k):
        g = 0.5 * (1 + math.cos(math.pi * (i + 1) / k))
        v[n - k + i] *= g
    return v


def normalise(v):
    m = max(abs(x) for x in v) or 1.0
    return [x * CRETE / m for x in v]


def cloche():
    n = int(3.0 * TAUX)
    partiels = ((1.0, 1.0, 1.2), (2.0, 0.45, 0.6), (3.01, 0.2, 0.35), (4.2, 0.08, 0.2))
    notes = (659.26, 830.61, 987.77, 1318.51)        # mi5, sol dièse 5, si5, mi6
    pistes = [note(f, 0.05 + 0.2 * k, 2.6 - 0.2 * k, partiels, 0.004, 0.9, n) for k, f in enumerate(notes)]
    return fondu_fin(normalise(melange(n, *pistes)), 0.25)


def douce():
    n = int(2.4 * TAUX)
    partiels = ((1.0, 1.0, 0.5), (3.99, 0.18, 0.08), (10.0, 0.05, 0.02))   # marimba : partiels 1, 4, 10
    pistes = [note(523.25, 0.05, 1.1, partiels, 0.003, 0.45, n),         # do5
              note(783.99, 1.05, 1.1, partiels, 0.003, 0.45, n)]         # sol5
    return fondu_fin(normalise(melange(n, *pistes)), 0.2)


def vive():
    n = int(1.5 * TAUX)
    v = [0.0] * n
    bord = int(0.005 * TAUX)                 # 5 ms de montée et de descente
    for k in range(4):
        d0, nb = int((0.05 + 0.14 * k) * TAUX), int(0.08 * TAUX)
        for i in range(nb):
            t = i / TAUX
            g = min(1.0, i / bord, (nb - 1 - i) / bord)
            v[d0 + i] = g * (math.sin(2 * math.pi * 2000 * t) + 0.5 * math.sin(2 * math.pi * 1000 * t))
    return fondu_fin(normalise(v), 0.05)


def ecrit(chemin, v):
    octets = b''.join(struct.pack('<hh', s, s) for s in (int(round(x * 32767)) for x in v))
    tmp = chemin + '.neuf'
    with wave.open(tmp, 'wb') as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(TAUX)
        w.writeframes(octets)
    os.replace(tmp, chemin)


def main(argv):
    if len(argv) != 2:
        print('usage : son-alarme.py DOSSIER', file=sys.stderr)
        return 2
    os.makedirs(argv[1], exist_ok=True)
    for nom, fabrique in zip(NOMS, (cloche, douce, vive)):
        ecrit(os.path.join(argv[1], nom), fabrique())
        print('son-alarme : %s' % nom)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
