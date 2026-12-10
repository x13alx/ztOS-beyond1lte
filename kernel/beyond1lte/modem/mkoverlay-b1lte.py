#!/usr/bin/env python3
"""mkoverlay-b1lte : construit zrn-modem-overlay-b1lte.dts, l'overlay que
zrn-modem-b1lte.ko applique à son chargement, depuis l'arbre live du Galaxy
S10 (beyond1lte) décompilé : releves/06-live.dts (hors dépôt, relevé sous
Evolution X le 2026-11-16). Écrit pour ztOS beyond1lte, 2026-12-06 (marche M0
de docs/etudes/etude-modem.md), d'après modem/beyondx/mkoverlay.py de beyondx
b05e159 (S10 5G).

    python3 -I mkoverlay-b1lte.py ARBRE_LIVE.dts SORTIE.dts

Repris de l'arbre live : la mailbox du CP (mailbox_cp), la disposition de la
mémoire partagée (shmem) et l'interface du modem LTE (mif_pdata, S5000AP)
avec ses périphériques d'E/S. Rien du S5100 (le S10 n'en a pas) : ni
mif2_pdata, ni nœud s5100_gpio.

Retiré (comme BX) : phandles, pinctrl et gpios (références au contrôleur de
broches de l'arbre de Samsung ; chez nous, pas de pilote pinctrl pour PERIC1,
et la révision de la carte se donne autrement : docs/etudes/etude-modem.md 8.2).
Changé (comme BX) : cellules u32 que dtc a écrites comme des chaînes, rendues
en cellules ; type d'interruption 0 (défaut du GIC de Samsung) mis à 4 (niveau
haut, ce que veut le GIC de mainline) ; enfants de « iodevs » dans l'ordre
inverse (un overlay ajoute chaque nouveau nœud en tête de son parent : le noyau
les voit ainsi dans l'ordre de Samsung, dont dépend la disposition des anneaux
de la mémoire partagée).
Différence avec BX : dtc récent écrit « "\\v ", "" » (liste de chaînes) là où
celui de BX écrivait « "\\v \\0" » : les deux formes sont reconnues.
Gardé tel quel (BX l'avait retiré) : reg et interruptions du DIT dans
mif_pdata ; le code du DIT reste éteint (CONFIG_CP_DIT absent de
zrn_compat.h), le nœud ne fait que décrire le matériel.

Aucun identifiant dans ces nœuds (ni IMEI, ni numéro de série, ni MAC) :
contrôlé par verif-identifiants (fin de ce script), qui refuse d'écrire la
sortie si une suite de 14 chiffres ou plus, ou une adresse MAC, s'y trouve.
"""
import os
import re
import sys

if len(sys.argv) != 3:
    sys.exit('usage : mkoverlay-b1lte.py ARBRE_LIVE.dts SORTIE.dts')
src = open(sys.argv[1], encoding='latin1').read().split('\n')


def node(header, must=None):
    """le bloc « header { ... }; », dont une des 4 premières lignes contient must"""
    for i, l in enumerate(src):
        if l.strip() == header + ' {' and (must is None or any(must in x for x in src[i:i + 4])):
            depth, out = 0, []
            for l2 in src[i:]:
                depth += l2.count('{') - l2.count('}')
                out.append(l2)
                if depth == 0:
                    return out
    sys.exit('absent : ' + header)


DROP = re.compile(r'^\s*(linux,phandle|phandle|pinctrl-\d+|pinctrl-names|gpios|mif,gpio\w*|gpio_\w+)\s*=')


def reverse_iodevs(lines):
    """les blocs enfants de iodevs, le dernier d'abord"""
    start = next(i for i, l in enumerate(lines) if l.strip() == 'iodevs {')
    depth, blocks, cur, i = 0, [], [], start + 1
    while True:
        l = lines[i]
        if depth == 0 and l.strip() == '};':
            break
        if depth == 0 and not l.strip():
            i += 1
            continue
        cur.append(l)
        depth += l.count('{') - l.count('}')
        if depth == 0:
            blocks.append(cur)
            cur = []
        i += 1
    body = []
    for b in reversed(blocks):
        body += b + ['']
    return lines[:start + 1] + body[:-1] + lines[i:]


def strings_as_u32(value):
    """« "a", "b" » ou « "a\\0" » : les octets (chaînes terminées par NUL) ;
    un u32 si ce sont exactement 4 octets, sinon None"""
    parts = re.findall(r'"((?:[^"\\]|\\.)*)"', value)
    if not parts or re.sub(r'"((?:[^"\\]|\\.)*)"', '', value).replace(',', '').strip():
        return None
    raw = b''
    for p in parts:
        b = p.encode('latin1').decode('unicode_escape').encode('latin1')
        raw += b + b'\0'	# chaque chaîne porte son NUL final
    return int.from_bytes(raw, 'big') if len(raw) == 4 else None


def clean(lines, name):
    lines = reverse_iodevs(lines) if any(l.strip() == 'iodevs {' for l in lines) else lines
    out = []
    for l in lines:
        if DROP.match(l):
            continue
        m = re.match(r'(\s*interrupts = <)(.*)(>;)', l)
        if m:
            cells = m.group(2).split()
            for k in range(2, len(cells), 3):
                if cells[k] == '0x00':
                    cells[k] = '0x04'
            l = m.group(1) + ' '.join(cells) + m.group(3)
        m = re.match(r'(\s*[\w,-]+ = )(".*");$', l)
        if m and re.search(r'\\[0-7v]', m.group(2)):
            v = strings_as_u32(m.group(2))
            if v is not None:
                l = m.group(1) + '<0x%x>;' % v
        out.append(l)
    indent = len(out[0]) - len(out[0].lstrip('\t'))
    out = ['\t\t\t' + x[indent:] if x.strip() else x for x in out]
    out[0] = '\t\t\t' + name + ' {'
    return out


body = (clean(node('mailbox_cp'), 'mcu_ipc@15920000') + [''] +
        clean(node('shmem', 'exynos-shm_ipc'), 'shmem@F0000000') + [''] +
        clean(node('mif_pdata', '"sec_modem,modem_pdata"'), 'mif_pdata'))

dts = ['/*', ' * Produit par kernel/beyond1lte/modem/mkoverlay-b1lte.py depuis l\'arbre live',
       ' * du Galaxy S10 (releves/06-live.dts) : ne pas modifier à la main. Voir',
       ' * mkoverlay-b1lte.py pour ce qui est retiré et changé.', ' */',
       '/dts-v1/;', '/plugin/;', '', '/ {', '\tfragment@0 {', '\t\ttarget-path = "/";',
       '\t\t__overlay__ {'] + body + ['\t\t};', '\t};', '};', '']
text = '\n'.join(dts)

# verif-identifiants (règle 3)
if re.search(r'\d{14,}', text) or re.search(r'(?i)\b([0-9a-f]{2}:){5}[0-9a-f]{2}\b', text):
    sys.exit('refus : suite de chiffres ou adresse MAC dans la sortie')
for bad in ('serialno', 'bootargs', 'imei', 'macaddr'):
    if bad in text.lower():
        sys.exit('refus : « %s » dans la sortie' % bad)
if re.search(r'\\[0-7v]', text):
    sys.exit('refus : une valeur encore écrite en chaîne binaire')

with open(sys.argv[2] + '.tmp', 'w') as f:
    f.write(text)
os.replace(sys.argv[2] + '.tmp', sys.argv[2])
