#!/usr/bin/env python3
"""Poids de lots de paquets, calculé sur une COPIE des bases de pacman
(local + sync), sans pacman et sans rien installer.

usage : poids.py BASES scenario...
  scenario : [-a,b,...][+c,d,...]   retire a,b (comme pacman -Rns), puis ajoute c,d
  exemples : +mpv      -angelfish      -angelfish,pyside6+wpewebkit
Limites : les contraintes de version ne sont pas vérifiées ; quand plusieurs
paquets fournissent une dépendance, on prend celui déjà installé, sinon celui
qui porte ce nom, sinon le premier dans l'ordre des dépôts (ce que pacman
propose par défaut) ; le choix est affiché.
"""
import sys, os, tarfile, re

ORDRE = ["core", "extra", "alarm", "aur"]


def champs(txt):
    d, k = {}, None
    for l in txt.splitlines():
        if l.startswith("%") and l.endswith("%"):
            k = l.strip("%")
            d[k] = []
        elif l and k:
            d[k].append(l)
    return d


def nom(dep):
    return re.split(r"[<>=]", dep, maxsplit=1)[0]


def lire_local(base):
    pk = {}
    for e in os.listdir(os.path.join(base, "local")):
        f = os.path.join(base, "local", e, "desc")
        if os.path.isfile(f):
            d = champs(open(f, encoding="utf-8", errors="replace").read())
            pk[d["NAME"][0]] = dict(
                ver=d["VERSION"][0], isize=int(d.get("SIZE", ["0"])[0]),
                dep=[nom(x) for x in d.get("DEPENDS", [])],
                prov=[nom(x) for x in d.get("PROVIDES", [])],
                reason=int(d.get("REASON", ["0"])[0]))
    return pk


def lire_sync(base):
    pk = {}
    for r in ORDRE:
        f = os.path.join(base, "sync", r + ".db")
        if not os.path.isfile(f):
            continue
        ent = {}
        with tarfile.open(f) as t:
            for m in t:
                # une entrée = un dossier, avec desc et (ancien format) depends
                if m.isfile() and m.name.rsplit("/", 1)[-1] in ("desc", "depends"):
                    ent.setdefault(m.name.rsplit("/", 1)[0], {}).update(
                        champs(t.extractfile(m).read().decode("utf-8", "replace")))
        for d in ent.values():
            n = d["NAME"][0]
            if n in pk:
                continue  # premier dépôt dans l ordre
            pk[n] = dict(
                ver=d["VERSION"][0], repo=r,
                isize=int(d.get("ISIZE", ["0"])[0]), csize=int(d.get("CSIZE", ["0"])[0]),
                dep=[nom(x) for x in d.get("DEPENDS", [])],
                prov=[nom(x) for x in d.get("PROVIDES", [])])
    return pk


def fournisseurs(pk):
    f = {}
    for n, p in pk.items():
        for x in p["prov"]:
            f.setdefault(x, []).append(n)
    return f


def retire(inst, cibles):
    """Ce qui disparaît d une image reconstruite sans les cibles : les paquets
    installés qu on n atteint plus depuis les paquets voulus (REASON=0) restants.
    (pacman -Rns laisserait en plus les cycles de dépendances, par exemple
    qt6-multimedia et qt6-multimedia-ffmpeg : une image neuve ne les a pas.)"""
    absents = [c for c in cibles if c not in inst]
    cibles = [c for c in cibles if c in inst]
    fo = fournisseurs(inst)

    def atteints(racines):
        vu, pile = set(), list(racines)
        while pile:
            p = pile.pop()
            if p in vu:
                continue
            vu.add(p)
            for d in inst[p]["dep"]:
                if d in inst:
                    pile.append(d)
                pile.extend(x for x in fo.get(d, []))
        return vu

    voulus = [n for n, p in inst.items() if p["reason"] == 0]
    avant = atteints(voulus + cibles)
    apres = atteints([n for n in voulus if n not in cibles])
    return (avant - apres), absents


def ajoute(inst, sync, cibles):
    fo_i, fo_s = fournisseurs(inst), fournisseurs(sync)
    nouveau, choix, manque = {}, [], []
    pile = list(cibles)
    while pile:
        d = pile.pop()
        if d in inst or d in nouveau or any(x in inst for x in fo_i.get(d, [])):
            continue
        if any(d in nouveau[x]["prov"] for x in nouveau):
            continue
        if d in sync:
            n = d
        elif d in fo_s:
            n = fo_s[d][0]
            if len(fo_s[d]) > 1:
                choix.append(f"{d} -> {n} (parmi {', '.join(fo_s[d])})")
        else:
            manque.append(d)
            continue
        if n in inst or n in nouveau:
            continue
        nouveau[n] = sync[n]
        pile.extend(sync[n]["dep"])
    return nouveau, choix, manque


def mo(o):
    return f"{o / 1048576:.1f} Mo"


def main():
    base = sys.argv[1]
    local, sync = lire_local(base), lire_sync(base)
    print(f"bases : {len(local)} paquets installés ({mo(sum(p['isize'] for p in local.values()))}), {len(sync)} dans les dépôts")
    resume = []
    for sc in sys.argv[2:]:
        m = re.fullmatch(r"(?:-([^+]*))?(?:\+(.*))?", sc)
        moins = [x for x in (m.group(1) or "").split(",") if x]
        plus = [x for x in (m.group(2) or "").split(",") if x]
        inst = dict(local)
        print(f"\n=== {sc}")
        net = 0
        r_ote, r_nv = (0, 0), (0, 0, 0)
        if moins:
            ote, absents = retire(inst, moins)
            t = sum(inst[x]["isize"] for x in ote)
            net -= t
            r_ote = (len(ote), t)
            print(f"retrait : {len(ote)} paquets, {mo(t)} installés" + (f" ; pas installés : {absents}" if absents else ""))
            for x in sorted(ote, key=lambda x: -inst[x]["isize"])[:12]:
                print(f"    {x} {inst[x]['ver']} {mo(inst[x]['isize'])}")
            if "-v" in os.environ.get("POIDS", ""):
                print("    tous : " + " ".join(sorted(ote)))
            for x in ote:
                del inst[x]
        if plus:
            nv, choix, manque = ajoute(inst, sync, plus)
            ti, tc = sum(p["isize"] for p in nv.values()), sum(p["csize"] for p in nv.values())
            net += ti
            r_nv = (len(nv), ti, tc)
            print(f"ajout : {len(nv)} paquets, {mo(ti)} installés, {mo(tc)} téléchargés")
            for x in sorted(nv, key=lambda x: -nv[x]["isize"])[:12]:
                print(f"    {x} {nv[x]['ver']} [{nv[x]['repo']}] {mo(nv[x]['isize'])}")
            if "-v" in os.environ.get("POIDS", ""):
                print("    tous : " + " ".join(sorted(nv)))
            if choix:
                print("    choix : " + " ; ".join(choix))
            if manque:
                print("    INTROUVABLES : " + ", ".join(manque))
            deja = [x for x in plus if x in inst]
            if deja:
                print("    déjà installés : " + ", ".join(f"{x} {inst[x]['ver']} ({mo(inst[x]['isize'])})" for x in deja))
        if moins and plus:
            print(f"net : {'+' if net >= 0 else '-'}{mo(abs(net))}")
        resume.append((sc, r_ote, r_nv))
    print("\nRésumé (paquets, Mo installés, Mo téléchargés)")
    for sc, a, b in resume:
        print(f"  {sc:60s} retrait {a[0]:3d} {a[1] / 1048576:7.1f} | ajout {b[0]:3d} {b[1] / 1048576:7.1f} {b[2] / 1048576:6.1f}")


main()
