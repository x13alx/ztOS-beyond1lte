#!/usr/bin/env python3
# extraire.py : copie, depuis un fichier source de Linux 7.3.7, les définitions
# nommées (fonctions, structures, tables, macros), mot pour mot, dans l'ordre
# demandé. Sert au banc du Bluetooth (scripts/test-bt-sim-b1lte.sh,
# docs/versions/052-bluetooth.md) : le code de Linux n'est pas versionné ici,
# il est relu à chaque passage dans l'arbre 7.3.7 du poste.
# Écrit pour ztOS beyond1lte, 2026-12-12.
#
#   extraire.py FICHIER NOM [NOM...]  > sortie.c
#
# NOM : un identifiant. Est pris le premier bloc de premier niveau (colonne 0)
# qui le définit : « #define NOM », ou une ligne de déclaration qui contient
# NOM et ne finit pas par « ; » (pas un prototype), jusqu'à ce que ses
# accolades se referment (comptées hors chaînes). Si le type est seul sur la ligne
# d'avant (« static inline const struct x * »), elle est prise aussi.
# Un nom introuvable : erreur, code 1. Chaque bloc est précédé de
# « #line N "fichier" » : les erreurs de compilation renvoient au source.
import re
import sys

src, noms = sys.argv[1], sys.argv[2:]
lignes = open(src, encoding='utf-8').read().split('\n')


def fin(i):
    """Ligne où le bloc commencé en i se referme : les accolades comptées
    (hors chaînes et caractères), fin de ligne à zéro après ouverture."""
    n, ouvert = 0, False
    for j in range(i, len(lignes)):
        l = re.sub(r'"(\\.|[^"\\])*"' + r"|'(\\.|[^'\\])*'", '', lignes[j])
        l = re.sub(r'//.*', '', l)
        n += l.count('{') - l.count('}')
        ouvert = ouvert or '{' in l
        if ouvert and n == 0:
            return j
    sys.exit('extraire.py : bloc non refermé (ligne %d)' % (i + 1))


def bloc(nom):
    mot = re.compile(r'\b%s\b' % re.escape(nom))
    for i, l in enumerate(lignes):
        if l.startswith('#define ') and re.match(r'#define\s+%s\b' % re.escape(nom), l):
            j = i
            while lignes[j].endswith('\\'):
                j += 1
            return i, j
        # « static inline const struct x\n\t*nom(...) » : le nom en début de
        # ligne derrière une étoile, le type seul sur la ligne d'avant
        if re.match(r'^\s+\*%s\(' % re.escape(nom), l) and i and lignes[i - 1].startswith('static'):
            return i - 1, fin(i)
        if not l or not (l[0].isalpha() or l[0] == '_') or not mot.search(l):
            continue
        if l.rstrip().endswith(';'):
            # une définition sur une ligne (« static int probe_index; »),
            # pas un prototype
            if '(' not in l and not l.startswith('extern'):
                return i, i
            # « static DEFINE_MUTEX(nom); », « static LIST_HEAD(nom); »
            if re.search(r'\b[A-Z_]+\(\s*%s\s*\);' % re.escape(nom), l):
                return i, i
            continue
        # le nom doit être ce qui est défini : avant « ( », « = », « [ » ou « { »
        m = mot.search(l)
        reste = re.sub(r'^(\s*__\w+)*', '', l[m.end():]).lstrip()	# __initconst...
        if not reste or reste[0] not in '([={':
            if not (l.startswith('struct ') or l.startswith('enum ')) or not reste.startswith('{'):
                continue
        debut = i
        p = lignes[i - 1] if i else ''
        if p and (p[0].isalpha()) and not p.rstrip().endswith((';', '}', '{', ')')) and not p.startswith('#'):
            debut = i - 1
        return debut, fin(i)
    sys.exit('extraire.py : %s introuvable dans %s' % (nom, src))


for n in noms:
    a, b = bloc(n)
    print('#line %d "%s"' % (a + 1, src))
    print('\n'.join(lignes[a:b + 1]))
    print()
