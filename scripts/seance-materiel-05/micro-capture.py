#!/usr/bin/env python3
"""micro-capture.py : M6, la capture des deux micros du S10 (docs/procedures/procedure-micro.md).

    python3 -I micro-capture.py sim | reel DOSSIER | mesure   (root ; lancé par micro.sh)

mesure : comme reel, mais AUCUN fichier n'est écrit : seuls les niveaux sortent
(essai « parle devant le téléphone » : la voix n'est gardée nulle part).

Sans nouveau module : snd-zrn-abox-b1lte (BOOT #73) a déjà projeté le tampon
de WDMA1 (bridge_bufs) et prend les messages de l'ABOX par son paramètre ipc.
Chemin de Samsung (k9820 a412cfaf) : UAIF0 -> NSRC0 -> SIFM0 -> WDMA1.
  ROUTE_CTRL1 bits 3:0 = 8 (UAIF0)   abox_cmpnt_v20.c l.3427-3433, abox_soc.h l.84-88
  SPUM_CTRL0 bit 7 = 0 (WDMA)        abox_soc.h l.239-242
  messages SIFM0 et WDMA1            abox_ipc.h (ABOX_CONFIGMSG), abox_wdma.c l.134-312
sim : /dev/mem ouvert en lecture seule ; chaque écriture affichée, aucune faite.
reel : les mêmes, puis SECONDES de son ; tout est remis à la fin, même en erreur.
Sortie : DOSSIER/micro-dmic1.wav et micro-dmic2.wav, leur niveau ; code 0 = conforme.
Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-07.
Variables de test : MC_MEM, MC_P, MC_IOMEM, MC_SECONDES.
"""
import array
import math
import mmap
import os
import re
import signal
import sys
import time
import wave

MEM = os.environ.get("MC_MEM", "/dev/mem")
P = os.environ.get("MC_P", "/sys/module/snd_zrn_abox_b1lte/parameters")
IOMEM = os.environ.get("MC_IOMEM", "/proc/iomem")
SECONDES = float(os.environ.get("MC_SECONDES", "5"))
SFR = 0x18C50000
ROUTE1, SPUM0, SBANK0, W1 = SFR + 0x44, SFR + 0x300, SFR + 0x328, SFR + 0x3100
MMU_PT = 0x18E0000C
IOVA = 0x92100000  # IOVA_WDMA_BUFFER(1), 64 Kio projetés par le pilote
PERIODE, PERIODES = 3840, 16  # 480 trames de 2 x 32 bits = 10 ms ; 160 ms en tout
ANNEAU = PERIODE * PERIODES
PAGE = 4096


class Ecart(Exception):
    pass


class Memoire:
    def __init__(self, reel):
        self.reel = reel
        self.fd = os.open(MEM, (os.O_RDWR if reel else os.O_RDONLY) | os.O_SYNC)

    def _carte(self, pa, ecrit=False):
        prot = mmap.PROT_READ | (mmap.PROT_WRITE if ecrit else 0)
        return mmap.mmap(self.fd, PAGE, mmap.MAP_SHARED, prot, offset=pa & ~(PAGE - 1))

    def lit(self, pa):  # un mot de 32 bits, en un seul accès
        return memoryview(self._carte(pa)).cast("I")[(pa & (PAGE - 1)) // 4]

    def ecrit(self, pa, val):
        assert self.reel and pa in (ROUTE1, SPUM0)
        memoryview(self._carte(pa, True)).cast("I")[(pa & (PAGE - 1)) // 4] = val


def est_ram(pa):
    with open(IOMEM) as f:
        for ligne in f:
            m = re.match(r"([0-9a-f]+)-([0-9a-f]+) : System RAM", ligne)
            if m and int(m[1], 16) <= pa and pa + PAGE - 1 <= int(m[2], 16):
                return True
    return False


def pages(mem):
    """Les pages physiques de l'anneau, par les tables du SysMMU (mmu_map du pilote)."""
    lv1 = mem.lit(MMU_PT) << 12
    res = []
    for o in range(0, ANNEAU, PAGE):
        va = IOVA + o
        if not est_ram(lv1 & ~(PAGE - 1)):
            raise Ecart("table du SysMMU hors de la RAM (0x%x)" % lv1)
        e = mem.lit(lv1 + (va >> 20) * 4)
        if e & 3 == 2:
            pa = ((e & ~0xFFFFF) << 4) | (va & 0xFFFFF)
        else:
            t = ((e & ~0xF) << 4) + ((va >> 12) & 0xFF) * 4
            if not est_ram(t & ~(PAGE - 1)):
                raise Ecart("table de second niveau hors de la RAM (0x%x)" % t)
            p = mem.lit(t)
            if p & 3 != 2:
                raise Ecart("tampon de WDMA1 pas projete (bridge_bufs ?)")
            pa = (p & ~0xFF) << 4
        if not est_ram(pa):
            raise Ecart("page du tampon hors de la RAM (0x%x)" % pa)
        res.append(pa)
    return res


def capture(lire, secondes, horloge=time.monotonic, dort=time.sleep):
    """Recopie l'anneau. Une période est complète quand la suivante a changé :
    aucune supposition sur le registre de position. lire() rend l'anneau."""
    n = int(secondes * 100)
    avant, sortie, k = lire(), [], None
    debut = dernier = horloge()
    while len(sortie) < n:
        dort(0.004)
        t, ici = horloge(), lire()
        bouge = [avant[i * PERIODE:(i + 1) * PERIODE] != ici[i * PERIODE:(i + 1) * PERIODE]
                 for i in range(PERIODES)]
        if not any(bouge):
            if t - dernier > 1:
                raise Ecart("WDMA1 n'ecrit %s dans son tampon" % ("rien" if k is None else "plus rien"))
            continue
        if sum(bouge) > PERIODES - 4:
            if k is None:  # reste d'une capture d'avant, effacé d'un coup
                avant = ici
                continue
            raise Ecart("lecture trop lente : periodes perdues")
        if k is None:
            # la dernière période du bloc qui a bougé est en cours d'écriture
            k = next(i for i in range(PERIODES) if bouge[i] and not bouge[(i + 1) % PERIODES])
            debut = t
            avant, dernier = ici, t
            continue
        while bouge[(k + 1) % PERIODES] and len(sortie) < n:
            sortie.append(ici[k * PERIODE:(k + 1) * PERIODE])
            k = (k + 1) % PERIODES
            bouge[k] = False
        avant, dernier = ici, t
    return b"".join(sortie), horloge() - debut


def dbfs(x):
    return 20 * math.log10(x / 32768) if x > 0 else -120.0


def niveau(v):
    """(crête, efficace) en dBFS, sans la première demi-seconde ni le continu ; part saturée."""
    v = v[min(24000, len(v) // 4):]
    moy = sum(v) / len(v)
    return (dbfs(max(abs(x - moy) for x in v)), dbfs(math.sqrt(sum((x - moy) ** 2 for x in v) / len(v))),
            sum(1 for x in v if abs(x) >= 32760) / len(v))


def ipc(reel, quoi, *mots):
    texte = " ".join(str(m) for m in mots)
    print("%s ipc « %s » : %s" % ("ecrit " if reel else "sim : ecrirait", texte, quoi), flush=True)
    if reel:
        with open(P + "/ipc", "w") as f:
            f.write(texte)


def param(reel, nom, val):
    print("%s %s=%s" % ("ecrit " if reel else "sim : ecrirait", nom, val), flush=True)
    if reel:
        with open(P + "/" + nom, "w") as f:
            f.write(str(val))


def registre(mem, nom, pa, val):
    print("%s %s 0x%08x : 0x%08x -> 0x%08x" % ("ecrit " if mem.reel else "sim : ecrirait", nom, pa, mem.lit(pa), val), flush=True)
    if mem.reel:
        mem.ecrit(pa, val)
        if mem.lit(pa) != val:
            raise Ecart("%s relu 0x%08x" % (nom, mem.lit(pa)))


def w1(reel, quoi, typ, *a):
    # IPC_PCMCAPTURE 3, tâche 1, type, canal 1, paramètres
    ipc(reel, "WDMA1 " + quoi, 3, 1, typ, 1, *(list(a) + [0, 0, 0])[:3])


def essai(mem, dossier):
    reel = mem.reel
    r1, s0 = mem.lit(ROUTE1), mem.lit(SPUM0)
    print("ROUTE_CTRL1 0x%08x ; SPUM_CTRL0 0x%08x ; SBANK_NSRC0 0x%08x ; WDMA1 CTRL 0x%08x STATUS 0x%08x"
          % (r1, s0, mem.lit(SBANK0), mem.lit(W1), mem.lit(W1 + 0x30)))
    pp = pages(mem)
    print("tampon de WDMA1 : %d pages en RAM, par les tables du SysMMU" % len(pp))
    if mem.lit(W1 + 0x30) >> 31:
        raise Ecart("WDMA1 tourne deja")
    if r1 & 0xF:
        raise Ecart("NSRC0 deja pris (ROUTE_CTRL1 bits 3:0 = %d)" % (r1 & 0xF))
    # l'anneau projeté une fois : une mmap par page
    cartes = [mmap.mmap(mem.fd, PAGE, mmap.MAP_SHARED, mmap.PROT_READ, offset=pa) for pa in pp] if reel else []

    def lire():
        return b"".join(c[:] for c in cartes)

    donnees, duree, err = b"", 0.0, None
    defaire = []  # rejoué à l'envers, toujours
    try:
        defaire.append(lambda: registre(mem, "ROUTE_CTRL1 (NSRC0 rendu)", ROUTE1, (mem.lit(ROUTE1) & ~0xF) | (r1 & 0xF)))
        registre(mem, "ROUTE_CTRL1 (NSRC0 <- UAIF0)", ROUTE1, (r1 & ~0xF) | 8)
        if s0 & 0x80:
            defaire.append(lambda: registre(mem, "SPUM_CTRL0 (rendu)", SPUM0, mem.lit(SPUM0) | 0x80))
            registre(mem, "SPUM_CTRL0 (SIFM0 -> WDMA)", SPUM0, s0 & ~0x80)
        ipc(reel, "SIFM0 a 48000 Hz", 10, 0, 5, 48000, 0, 0)
        ipc(reel, "SIFM0 en 32 bits, 2 voies", 10, 0, 0x14, 32, 2, 0)
        defaire.append(lambda: w1(reel, "ferme", 12))
        w1(reel, "ouvre", 11)
        w1(reel, "tampon", 20, IOVA, PERIODE, PERIODES)
        defaire.append(lambda: w1(reel, "parametres rendus", 15))
        w1(reel, "48000 Hz, 32 bits, 2 voies", 14, 48000, 32, 2)
        w1(reel, "prepare", 16)
        defaire.append(lambda: param(reel, "mic", 0))
        param(reel, "mic_tone", 0)
        param(reel, "mic", 1)
        defaire.append(lambda: w1(reel, "arret", 17, 0))
        w1(reel, "marche", 17, 1)
        if reel:
            donnees, duree = capture(lire, SECONDES)
            print("WDMA1 STATUS pendant la capture : 0x%08x" % mem.lit(W1 + 0x30))
        else:
            print("sim : capturerait %g s" % SECONDES)
    except (Ecart, OSError, KeyboardInterrupt) as e:
        err = str(e) or "interrompu"
    for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):  # le retour ne se coupe pas
        signal.signal(s, signal.SIG_IGN)
    for f in reversed(defaire):
        try:
            f()
        except (Ecart, OSError) as e:
            err = (err + " ; " if err else "") + "retour : %s" % e
    if reel:
        time.sleep(0.1)
        if mem.lit(W1 + 0x30) >> 31:
            err = (err + " ; " if err else "") + "WDMA1 tourne encore apres l'arret : redemarrer"
    if err:
        raise Ecart(err)
    if not reel:
        return
    mots = array.array("i", donnees)
    trames = len(mots) // 2
    cadence = (trames - 480) / duree
    print("%d trames en %.2f s (%d Hz mesures)" % (trames, duree, cadence))
    faux = [] if 45000 < cadence < 51000 else ["cadence %d Hz" % cadence]
    for i, nom in enumerate(("dmic1", "dmic2")):
        v = array.array("h", (x >> 16 for x in mots[i::2]))
        if dossier:
            f = os.path.join(dossier, "micro-%s.wav" % nom)
            with wave.open(f, "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(48000)
                w.writeframes(v.tobytes())
            os.chmod(f, 0o600)
        c, e, s = niveau(v)
        print("%s (%s) : crete %.1f dBFS, efficace %.1f dBFS, sature %.2f %%"
              % (nom, ("IN3L", "IN4L")[i], c, e, 100 * s), flush=True)
        if c < -85:
            faux.append("%s muet" % nom)
        elif s > 0.01:
            faux.append("%s sature" % nom)
    if faux:
        raise Ecart(", ".join(faux))


def main():
    if (len(sys.argv) < 2 or sys.argv[1] not in ("sim", "reel", "mesure") or (sys.argv[1] == "reel" and len(sys.argv) != 3)
            or (sys.argv[1] != "reel" and len(sys.argv) != 2)):
        sys.exit("usage : micro-capture.py sim | reel DOSSIER | mesure")
    # tout signal passe par le retour
    for s in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(s, signal.default_int_handler)
    try:
        essai(Memoire(sys.argv[1] != "sim"), sys.argv[2] if len(sys.argv) > 2 else "")
    except (Ecart, OSError) as e:
        sys.exit("ECHEC capture : %s" % e)
    print("CAPTURE-OK")


if __name__ == "__main__":
    main()
