#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-04
"""test-luminosite-collision : la cause du curseur de luminosité qui ne suit
plus le doigt (branche luminosite-2, docs/etudes/etude-luminosite.md section 7),
rejouée à vide sur un modèle du temps. Lancé par test-luminosite-b1lte.sh
(section E) ; sans téléphone, sans root.

Ce qui est rejoué, tel que bx-decon.c le fait :
- un changement d'image (bx_pipe_update) prend priv->lock, programme
  l'adresse, attend le shadow update ; DECON le prend au TE suivant, c'est-à-
  dire quand une image COMMENCE à partir vers la dalle ; le verrou est rendu à
  ce moment-là. Pendant un glissement, ztMETRO redessine à chaque image : le
  changement suivant arrive R ms après (le temps du dessin) ;
- un niveau de luminosité (brightnessctl, logind, sysfs, bx_bl_update) prend
  le même verrou ; le suivant arrive D ms après (le dernier gagne, dans
  ztMETRO) ; à la levée du doigt, plus aucun changement d'image, et le niveau
  final part ;
- avant (0.4.4) : masque, shadow update fini, envoi aussitôt ;
- après (luminosite-2) : masque, shadow update fini, puis attente de la fin
  de l'image qui sort (DECON au repos), envoi, démasque.

Hypothèse sur le matériel (mesurée sur le S9 de beyondx, même DSIM, et dite
par patch-decon-panel-io.py l.317-341) : un paquet envoyé pendant qu'une image
sort vers la dalle est perdu. Sortie d'une image : Ttx ms après le TE
(balayée de 4 à 12 ms, la période étant de 16,7 ms). Deux cas : l'image sort
à chaque TE (déclenchement laissé ouvert), ou seulement quand une nouvelle a
été programmée.

Sortie : des lignes « RESULTAT nom valeur », lues par le script bash.
"""
import random

T = 16667  # µs, 60 Hz


def simule(nouveau, ttx, r, d, mode, phase, glisse=3_000_000, apres=500_000):
    """Rend (envoyés pendant le glissement, arrivés pendant le glissement,
    dernier niveau arrivé après la levée du doigt)."""
    te0 = phase
    masques = []        # fenêtres [a, b) où le déclenchement est masqué
    prises = set()      # indices des TE où une image programmée est prise
    libre = 0           # le verrou est libre à partir de ce temps
    flip = te0 + r      # prochaine demande de changement d'image
    bl = te0 + 3 * d // 2  # prochaine demande de luminosité
    fin = te0 + glisse
    envoyes = arrives = 0
    dernier = None

    def masque(t):
        return any(a <= t < b for a, b in masques)

    def sortie(t):
        """L'image qui sort à l'instant t : (début, fin) ou None."""
        k = (t - te0) // T
        if k < 0:
            return None
        te = te0 + k * T
        if masque(te):
            return None
        if mode == "chaque_te" or k in prises:
            if te <= t < te + ttx:
                return te, te + ttx
        return None

    final_fait = False
    while True:
        prochain_flip = flip if flip < fin else None
        if bl >= fin and final_fait:
            break
        # le verrou va à la demande la plus ancienne (FIFO, comme la remise
        # de la mutex au premier qui attend)
        if prochain_flip is not None and prochain_flip <= bl:
            g = max(prochain_flip, libre)
            k = (g - te0) // T + 1          # premier TE strictement après
            while masque(te0 + k * T):
                k += 1
            prises.add(k)
            # rendu juste après la prise (mutex_unlock, réveil : 50 µs) :
            # l'image est déjà partie
            libre = te0 + k * T + 50
            flip = libre + r
            continue
        g = max(bl, libre)
        apres_levee = bl >= fin
        if not nouveau:
            s = g                           # envoi aussitôt
            perdu = sortie(s) is not None
            masques.append((g, g + 300))
            libre = g + 300
        else:
            o = sortie(g)
            s = o[1] + 20 if o else g       # fin de l'image qui sort
            perdu = sortie(s) is not None   # jamais : déclenchement masqué
            masques.append((g, s + 300))
            libre = s + 300
        if apres_levee:
            dernier = not perdu
            final_fait = True
            bl = fin + apres
            continue
        envoyes += 1
        arrives += 0 if perdu else 1
        bl = libre + d
        if bl >= fin:
            bl = fin + d                    # le niveau du doigt levé
    return envoyes, arrives, dernier


def simule_attente(version, attente, ttx, r, d, phase, glisse=3_000_000):
    """0.5.1 (docs/etudes/etude-luminosite.md 7.2) : l'attente de la fin de
    l'image, telle que bx_bl_try et bx_bl_send la font.

    version : "0.5" (25 essais, chaque niveau nouveau remet le compte à zéro)
    ou "0.5.1" (un niveau qui arrive pendant une relance attend celle-ci ;
    3 essais ; après 2 niveaux envoyés quand même, plus d'attente).
    attente : "DSIM" (DECON au repos à la fin de l'image, DSIM jamais : 5 ms
    de plus, le cas probable de la 0.4.5), "DECON" (jamais au repos : 17 ms)
    ou "ok" (l'attente aboutit à la fin de l'image).
    Images seulement si nouvelles ; un niveau toutes les d µs pendant le
    glissement, le dernier à la levée du doigt.

    Rend (part des TE du glissement qui prennent une image, retard maximal
    en µs entre un niveau demandé pendant le glissement et le premier envoi
    qui le porte, retard du niveau du doigt levé en µs)."""
    te0 = phase
    masques = []
    prises = set()
    libre = 0
    flip = te0 + r
    fin = te0 + glisse
    demandes = []       # instants des niveaux demandés
    envois = []         # instants des envois (le niveau le plus récent)
    t_bl = te0 + d
    relance = None
    essais = forces = 0
    sans_attente = False
    max_essais = 25 if version == "0.5" else 3

    def sortie(t):
        k = (t - te0) // T
        if k < 0 or k not in prises:
            return None
        te = te0 + k * T
        return (te, te + ttx) if te <= t < te + ttx else None

    def essai(g, force):
        """un passage de bx_bl_send sous le verrou : (fin, envoyé)"""
        if force:
            masques.append((g, g + 300))
            envois.append(g)
            return g + 300, True
        o = sortie(g)
        fin_image = o[1] + 20 if o else g
        if attente == "ok":
            masques.append((g, fin_image + 300))
            envois.append(fin_image)
            return fin_image + 300, True
        tenu = (fin_image - g + 5000) if attente == "DSIM" else 17000
        masques.append((g, g + tenu))
        return g + tenu, False

    def passe(t, encore):
        nonlocal libre, relance, essais, forces, sans_attente
        g = max(t, libre)
        if not encore:
            if version != "0.5" and relance is not None:
                libre = g + 20      # la relance en attente portera ce niveau
                return
            essais = 0
        libre, ok = essai(g, sans_attente)
        if ok:
            essais = 0
            if attente == "ok":
                forces = 0
            return
        essais += 1
        if essais < max_essais:
            relance = libre + 20000  # mod_delayed_work : l'échéance repart
            return
        relance = None
        essais = 0
        if version != "0.5":
            forces += 1
            if forces >= 2:
                sans_attente = True
        libre, _ = essai(libre, True)

    while True:
        evts = []
        if flip < fin:
            evts.append((flip, 0))
        if t_bl is not None:
            evts.append((t_bl, 1))
        if relance is not None:
            evts.append((relance, 2))
        if not evts:
            break
        t, quoi = min(evts)
        if quoi == 0:
            g = max(t, libre)
            k = (g - te0) // T + 1
            while any(a <= te0 + k * T < b for a, b in masques):
                k += 1
            prises.add(k)
            libre = te0 + k * T + 50
            flip = libre + r
        elif quoi == 1:
            demandes.append(t)
            passe(t, False)
            t_bl = None if t >= fin else min(t + d, fin)
        else:
            relance = None
            passe(t, True)
    tes = range(1, glisse // T)
    part = sum(1 for k in tes if k in prises) / len(tes)
    retard = 0
    for t in demandes[:-1]:
        suivant = [e for e in envois if e >= t]
        retard = max(retard, (suivant[0] if suivant else 10**9) - t)
    final = [e for e in envois if e >= demandes[-1]]
    return part, retard, (final[0] - demandes[-1]) if final else 10**9


def main_attente():
    """0.5 contre 0.5.1, balayé : Ttx 4-12 ms, dessin 1-12 ms, un niveau
    toutes les 10 à 80 ms."""
    rnd = random.Random(20261206)
    for version in ("0.5", "0.5.1"):
        for attente in ("DSIM", "DECON", "ok"):
            p_min, r_max, f_max = 1.0, 0, 0
            for ttx in (4000, 8000, 12000):
                for r in (1000, 5000, 12000):
                    for d in (10000, 16000, 40000, 80000):
                        ph = rnd.randrange(T)
                        p, rt, f = simule_attente(version, attente, ttx, r, d, ph)
                        p_min = min(p_min, p)
                        r_max = max(r_max, rt)
                        f_max = max(f_max, f)
            print(f"RESULTAT attente_{version}_{attente}_images_min {p_min:.3f}")
            print(f"RESULTAT attente_{version}_{attente}_retard_max_ms {r_max // 1000}")
            print(f"RESULTAT attente_{version}_{attente}_final_max_ms {f_max // 1000}")
    # un cas lisible : Ttx 8 ms, dessin 5 ms, un niveau toutes les 16 ms
    for version in ("0.5", "0.5.1"):
        p, rt, f = simule_attente(version, "DSIM", 8000, 5000, 16000, 1234)
        print(f"RESULTAT exemple_attente_{version} images {p:.2f} retard {rt // 1000} ms final {f // 1000} ms")


def main():
    rnd = random.Random(20261204)
    pire_avant = {}
    nouveau_min = 1.0
    nouveau_final = True
    avant_final = {"chaque_te": [], "si_nouvelle": []}
    long_max = 0.0  # avant, dessin plus long que la sortie d'une image
    for mode in ("chaque_te", "si_nouvelle"):
        pire = 0.0
        for ttx in (4000, 6000, 8000, 10000, 12000):
            for r in (1000, 3000, 5000, 8000, 12000):
                for d in (10000, 20000, 40000, 80000):
                    for _ in range(4):
                        ph = rnd.randrange(T)
                        e, a, f = simule(False, ttx, r, d, mode, ph)
                        frac = a / e
                        if r <= ttx:
                            pire = max(pire, frac)
                        else:
                            long_max = max(long_max, frac)
                        avant_final[mode].append(f)
                        e, a, f = simule(True, ttx, r, d, mode, ph)
                        nouveau_min = min(nouveau_min, a / e)
                        nouveau_final = nouveau_final and f
        pire_avant[mode] = pire
    # un cas lisible : Ttx 8 ms, dessin 5 ms, brightnessctl 30 ms
    e0, a0, _ = simule(False, 8000, 5000, 30000, "si_nouvelle", 1234)
    e1, a1, _ = simule(True, 8000, 5000, 30000, "si_nouvelle", 1234)
    print(f"RESULTAT exemple_avant {a0}/{e0}")
    print(f"RESULTAT exemple_apres {a1}/{e1}")
    print(f"RESULTAT avant_glisse_r_le_ttx_chaque_te {pire_avant['chaque_te']:.3f}")
    print(f"RESULTAT avant_glisse_r_le_ttx_si_nouvelle {pire_avant['si_nouvelle']:.3f}")
    print(f"RESULTAT avant_glisse_r_gt_ttx_max {long_max:.3f}")
    for mode, v in avant_final.items():
        print(f"RESULTAT avant_final_{mode} {sum(v)}/{len(v)}")
    print(f"RESULTAT apres_glisse_min {nouveau_min:.3f}")
    print(f"RESULTAT apres_final {'arrive' if nouveau_final else 'perdu'}")
    main_attente()


if __name__ == "__main__":
    main()
