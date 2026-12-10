#!/usr/bin/env python3
"""Essai à vide de micro-capture.py (appelé par test-zseance-b1lte.sh) : fausse
/dev/mem (fichier creux), faux paramètres ; un fil joue WDMA1. Rien de matériel.
    python3 -I test-micro-capture.py micro-capture.py DOSSIER
"""
import math
import mmap
import os
import struct
import subprocess
import sys
import threading
import time
import wave

prog, T = sys.argv[1], sys.argv[2]
os.makedirs(T + "/p", exist_ok=True)
MEM, LV1, LV2, RING = T + "/mem", 0x80100000, 0x80104000, 0x80200000
IOVA, PER, NB = 0x92100000, 3840, 16
ROUTE1, SPUM0, STATUS = 0x18C50044, 0x18C50300, 0x18C53130
open(T + "/iomem", "w").write("80000000-80ffffff : System RAM\n  80100000-8010ffff : reserved\n")
f = open(MEM, "w+b")
f.truncate(0x81000000)
vus = 0


def mot(pa, v=None):
    if v is not None:
        os.pwrite(f.fileno(), struct.pack("<I", v), pa)
    return struct.unpack("<I", os.pread(f.fileno(), 4, pa))[0]


def prepare(route=0xFF910, spum=0x80, hors=False):
    mot(0x18E0000C, LV1 >> 12)
    mot(LV1 + (IOVA >> 20) * 4, (LV2 >> 4) | 1)
    for i in range(16):
        mot(LV2 + i * 4, ((0x90000000 if hors else RING) + i * 4096) >> 4 | 0xE)
    mot(ROUTE1, route & ~0xF)
    mot(SPUM0, spum)
    mot(STATUS, 0)
    os.pwrite(f.fileno(), b"\0" * PER * NB, RING)
    for n in ("ipc", "mic", "mic_tone"):
        open(T + "/p/" + n, "w").close()
    for n in ("micro-dmic1.wav", "micro-dmic2.wav"):
        if os.path.exists(T + "/" + n):
            os.remove(T + "/" + n)


def trame(i, a1, a2):
    return struct.pack("<ii", int(a1 * math.sin(i * 0.0576)) << 16, int(a2 * math.sin(i * 0.1309)) << 16)


def wdma(stop, a1, a2, vite):
    """joue WDMA1 à partir du message de marche, jusqu'au message d'arrêt"""
    global vus
    m = mmap.mmap(f.fileno(), PER * NB, offset=RING)
    while "3 1 17 1 1" not in open(T + "/p/ipc").read():
        if stop.is_set():
            return
        time.sleep(0.002)
    vus = (mot(ROUTE1), mot(SPUM0), open(T + "/p/mic").read())
    t0, i = time.monotonic(), 0
    while not stop.is_set() and "3 1 17 1 1" in open(T + "/p/ipc").read():
        n = int((time.monotonic() - t0) * 48000 * vite) // 240
        while i < n:
            o = i * 1920 % (PER * NB)
            m[o:o + 1920] = b"".join(trame(i * 240 + k, a1, a2) for k in range(240))
            i += 1
        time.sleep(0.002)


def lance(mode, a1=8000, a2=2000, vite=1.0, joue=True):
    env = dict(os.environ, MC_MEM=MEM, MC_P=T + "/p", MC_IOMEM=T + "/iomem", MC_SECONDES="1.5")
    stop = threading.Event()
    th = threading.Thread(target=wdma, args=(stop, a1, a2, vite))
    if joue:
        th.start()
    r = subprocess.run([sys.executable, "-I", prog, mode] + ([T] if mode == "reel" else []), env=env, capture_output=True, text=True, timeout=30)
    stop.set()
    if joue:
        th.join()
    return r.returncode, r.stdout + r.stderr


def chk(nom, vrai, s=""):
    print(("OK " if vrai else "KO ") + "M6 " + nom + ("" if vrai else "\n" + s), flush=True)


def rendu():
    return mot(ROUTE1) == 0xFF910 & ~0xF and mot(SPUM0) == 0x80 and open(T + "/p/mic").read() == "0"


prepare()
c, s = lance("sim", joue=False)
chk("simulation : tout affiché, rien écrit", c == 0 and "CAPTURE-OK" in s and s.count("sim : ecrirait") == 17
    and mot(ROUTE1) == 0xFF910 & ~0xF and mot(SPUM0) == 0x80 and not any(os.path.getsize(T + "/p/" + n) for n in ("ipc", "mic")), s)

prepare()
c, s = lance("reel")
chk("réel : conforme", c == 0 and "CAPTURE-OK" in s, s)
chk("réel : route et micro posés pendant, tout remis après", vus == (0xFF918, 0, "1") and rendu(), str(vus) + s)
if c == 0:
    bon = True
    for nom, amp, pas in (("dmic1", 8000, 0.0576), ("dmic2", 2000, 0.1309)):
        w = wave.open(T + "/micro-%s.wav" % nom)
        v = struct.unpack("<%dh" % w.getnframes(), w.readframes(w.getnframes()))
        # une sinusoïde sans trou : x[n+1] + x[n-1] = 2 cos(pas) x[n]
        saut = max(abs(v[i + 1] + v[i - 1] - 2 * math.cos(pas) * v[i]) for i in range(1, len(v) - 1))
        bon = bon and w.getframerate() == 48000 and len(v) == 72000 and abs(max(v) - amp) < 20 and saut < 8
        s += "\n%s : %d trames, max %d, saut %.1f" % (nom, len(v), max(v), saut)
    chk("réel : chaque micro dans son fichier, sans trou ni répétition", bon, s)

prepare()
c, s = lance("mesure")
chk("mesure : niveaux des deux micros, AUCUN fichier écrit, tout remis",
    c == 0 and "CAPTURE-OK" in s and "dmic1 (IN3L) : crete" in s and "dmic2 (IN4L) : crete" in s
    and not [n for n in os.listdir(T) if n.endswith(".wav")] and rendu(), s)

prepare()
c, s = lance("reel", joue=False)
chk("WDMA1 muet : échec dit, tout remis", c != 0 and "n'ecrit rien" in s and rendu(), s)
prepare()
c, s = lance("reel", a2=0)
chk("un micro muet : échec", c != 0 and "dmic2 muet" in s and rendu(), s)
prepare()
c, s = lance("reel", vite=0.5)
chk("mauvaise cadence : échec", c != 0 and "cadence" in s and rendu(), s)
prepare(hors=True)
c, s = lance("reel", joue=False)
chk("tampon hors de la RAM : rien écrit", c != 0 and "hors de la RAM" in s and not os.path.getsize(T + "/p/ipc"), s)
prepare()
mot(ROUTE1, 0xFF911)
c, s = lance("reel", joue=False)
chk("NSRC0 déjà pris : rien écrit", c != 0 and "deja pris" in s and mot(ROUTE1) == 0xFF911, s)
print("FIN")
