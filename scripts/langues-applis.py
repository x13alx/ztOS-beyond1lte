#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""ztOS 0.6, shell 3 : chaque phrase d'une appli de applis/ a-t-elle sa
traduction française et allemande ?

Lecture statique des sources de chaque dossier de applis/ (sauf tests/) :
une phrase est une chaîne littérale passée à une fonction de texte qui
traduit (ZT_, zmc_text, zmc_header, zmc_entry, zmc_button...). Elle est
traduite si sa clé est dans la table du cœur (core/ztlang-fr.h, -de.h), dans
celle de commun/ (langue-fr.h, langue-de.h) ou dans celle de l'appli. Une
table d'appli doit aussi être enregistrée (zt_lang_add(ZT_FR, ...) ou ZT_DE).

Une chaîne rangée dans un tableau compte aussi dès qu'elle est la clé d'une
table de l'appli (en français ou en allemand) : elle doit alors être dans
les deux. Ce que la lecture ne voit pas : une phrase rangée dans un tableau
et absente des deux tables, une phrase faite par snprintf. Ce qu'elle voit
est sûr : pas de faux manque.

Usage : langues-applis.py ARBRE_ZTMETRO DOSSIER_APPLIS [--liste FICHIER]
Sortie : une ligne OK/KO par appli et par langue, puis « == N OK, N KO ».
"""
import os
import re
import sys

LITT = r'"(?:[^"\\\n]|\\.)*"'
# fonction -> rangs (à partir de 0) des arguments qui sont des phrases ;
# None : toutes les chaînes littérales de l'appel
FONCTIONS = {
    "ZT_": None, "zt_tr": None,
    "zmc_text": [1], "zmc_text_centred": [1], "zmc_text_width": [0],
    "zmc_header": [1], "zmc_pivot": [1, 2], "zmc_pivot_next": [1, 2],
    "zmc_entry": [2, 3], "zmc_switch": [2], "zmc_choice": [2, 3], "zmc_field": [2, 3],
    "zmc_textbox": [2], "zmc_textbox_kind": [2], "zmc_picker": [2],
    "zmc_button": [4], "zmc_round_button": [4],
}
APPEL = re.compile(r'\b(' + '|'.join(re.escape(f) for f in FONCTIONS) + r')\s*\(')


def c_chaine(lits):
    """Une suite de littéraux C collés ("a" "b"), décodée."""
    s = "".join(l[1:-1] for l in re.findall(LITT, lits))
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            out.append({"n": "\n", "t": "\t", "\\": "\\", '"': '"', "'": "'", "0": "\0"}.get(n, n))
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def sans_commentaires(texte):
    """Les commentaires C retirés, les chaînes gardées."""
    return re.sub(r'//[^\n]*|/\*.*?\*/|(' + LITT + r')',
                  lambda m: m.group(1) or (" " + "\n" * m.group(0).count("\n")), texte, flags=re.S)


def table(chemin):
    """Les clés d'un fichier de paires { "en", "tr" }, ou un ensemble vide."""
    if not os.path.exists(chemin):
        return set()
    t = sans_commentaires(open(chemin, encoding="utf-8", errors="replace").read())
    paire = re.compile(r'\{\s*((?:' + LITT + r'\s*)+),\s*((?:' + LITT + r'\s*)+)\}')
    return {c_chaine(m.group(1)) for m in paire.finditer(t)}


def arguments(texte, debut):
    """Les arguments d'un appel dont la parenthèse ouvrante est à `debut`."""
    args, prof, cur, i = [], 0, [], debut + 1
    while i < len(texte):
        c = texte[i]
        if c == '"':
            m = re.match(LITT, texte[i:])
            if m:
                cur.append(m.group(0))
                i += len(m.group(0))
                continue
        if c in "([{":
            prof += 1
        elif c in ")]}":
            if prof == 0:
                args.append("".join(cur))
                return args
            prof -= 1
        elif c == "," and prof == 0:
            args.append("".join(cur))
            cur = []
            i += 1
            continue
        cur.append(c)
        i += 1
    return args


def phrases(dossier):
    """{phrase: [fichier:ligne, ...]} des sources du dossier (tests exclus)."""
    vues = {}
    for racine, sous, fichiers in os.walk(dossier):
        sous[:] = [d for d in sous if d not in ("tests", "test")]
        for f in sorted(fichiers):
            if not f.endswith((".c", ".h")) or f.startswith("langue-"):
                continue
            chemin = os.path.join(racine, f)
            texte = sans_commentaires(open(chemin, encoding="utf-8", errors="replace").read())
            for m in APPEL.finditer(texte):
                rangs = FONCTIONS[m.group(1)]
                args = arguments(texte, m.end() - 1)
                choisis = args if rangs is None else [args[r] for r in rangs if r < len(args)]
                for a in choisis:
                    a = a.strip()
                    if not re.fullmatch(r'(?:' + LITT + r'\s*)+', a):
                        continue	# une variable, un appel : pas une phrase littérale
                    p = c_chaine(a)
                    if not re.search(r'[A-Za-z]', p):
                        continue	# chiffres, signes : rien à traduire
                    ligne = texte.count("\n", 0, m.start()) + 1
                    vues.setdefault(p, []).append("%s:%d" % (os.path.relpath(chemin, dossier), ligne))
    return vues


def litteraux(dossier):
    """{chaîne: fichier:ligne} de toutes les chaînes littérales du dossier
    (tests exclus) : pour les phrases rangées dans un tableau."""
    vues = {}
    for racine, sous, fichiers in os.walk(dossier):
        sous[:] = [d for d in sous if d not in ("tests", "test")]
        for f in sorted(fichiers):
            if not f.endswith((".c", ".h")) or f.startswith("langue-"):
                continue
            chemin = os.path.join(racine, f)
            texte = sans_commentaires(open(chemin, encoding="utf-8", errors="replace").read())
            for m in re.finditer(LITT, texte):
                p = c_chaine(m.group(0))
                if p not in vues:
                    ligne = texte.count("\n", 0, m.start()) + 1
                    vues[p] = "%s:%d" % (os.path.relpath(chemin, dossier), ligne)
    return vues


def enregistre(dossier, langue):
    """Une table de cette langue est passée à zt_lang_add dans le dossier."""
    for racine, sous, fichiers in os.walk(dossier):
        sous[:] = [d for d in sous if d not in ("tests", "test")]
        for f in fichiers:
            if f.endswith((".c", ".h")):
                t = open(os.path.join(racine, f), encoding="utf-8", errors="replace").read()
                if re.search(r'zt_lang_add\s*\(\s*' + langue + r'\b', t):
                    return True
    return False


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    arbre, applis = sys.argv[1], sys.argv[2]
    liste = sys.argv[sys.argv.index("--liste") + 1] if "--liste" in sys.argv else None
    coeur = {"fr": table(os.path.join(arbre, "core/ztlang-fr.h")),
             "de": table(os.path.join(arbre, "core/ztlang-de.h"))}
    if not coeur["fr"] or not coeur["de"]:
        sys.exit("pas de table du cœur dans %s" % arbre)
    commun = {l: table(os.path.join(applis, "commun/langue-%s.h" % l)) for l in ("fr", "de")}
    ok = ko = 0
    rapport = []
    dossiers = sorted(d for d in os.listdir(applis)
                      if os.path.isdir(os.path.join(applis, d)) and d not in ("outils", "image"))
    for d in dossiers:
        chemin = os.path.join(applis, d)
        vues = phrases(chemin)
        # une chaîne de la source qui est une clé d'une table de l'appli est
        # une phrase, même rangée dans un tableau : elle doit être dans les deux
        propres = table(os.path.join(chemin, "langue-fr.h")) | table(os.path.join(chemin, "langue-de.h"))
        for p, ou in litteraux(chemin).items():
            if p in propres and p not in vues:
                vues[p] = [ou]
        for l, nom in (("fr", "ZT_FR"), ("de", "ZT_DE")):
            propre = table(os.path.join(chemin, "langue-%s.h" % l))
            connues = coeur[l] | commun[l] | (propre if (d == "commun" or enregistre(chemin, nom)) else set())
            manque = sorted(p for p in vues if p not in connues)
            non_enr = bool(propre) and d != "commun" and not enregistre(chemin, nom)
            if not manque and not non_enr:
                print("OK  %s, %s : %d phrases, toutes traduites" % (d, l, len(vues)))
                ok += 1
                continue
            ko += 1
            pourquoi = []
            if non_enr:
                pourquoi.append("langue-%s.h jamais passé à zt_lang_add(%s, ...)" % (l, nom))
            if manque:
                pourquoi.append("%d phrase(s) sans traduction sur %d" % (len(manque), len(vues)))
            print("KO  %s, %s : %s" % (d, l, " ; ".join(pourquoi)))
            for p in manque:
                print("      %r  (%s)" % (p, ", ".join(vues[p][:3])))
                rapport.append("%s\t%s\t%s\t%s" % (d, l, p.replace("\t", " ").replace("\n", "\\n"), vues[p][0]))
    if liste:
        with open(liste, "w", encoding="utf-8") as f:
            f.write("".join(r + "\n" for r in rapport))
    print("== %d OK, %d KO" % (ok, ko))
    return 0 if ko == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
