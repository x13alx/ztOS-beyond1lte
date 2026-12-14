#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# test-compteur-sms : le compteur de Messages (sms_size de
# messages/ztmessages.c, correctif ztMETRO 0131) contre la découpe de zmodemd
# (zmodem_sms.decoupe), texte par texte : même codage, même nombre de
# parties, même reste dans la dernière. Écrit pour ztOS beyond1lte,
# 2026-12-13 (lot 053-appel-sortant). Sans root, sans racine arm64 : la
# fonction est extraite du source et compilée par le gcc du PC.
#   python3 -I scripts/test-compteur-sms.py ARBRE_ZTMETRO
import os
import subprocess
import sys
import tempfile

ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(ICI, '..', 'kernel', 'beyond1lte', 'modem', 'zmodemd'))
import zmodem_sms as zsms       # noqa: E402

HARNAIS = r'''
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
%s
int main(void)
{
	static char t[8192];
	while (fgets(t, sizeof(t), stdin)) {
		size_t n = strlen(t);
		if (n && t[n - 1] == '\n')
			t[n - 1] = 0;
		/* les fins de ligne du texte arrivent échappées : \n */
		char u[8192];
		size_t o = 0;
		for (size_t k = 0; t[k]; k++) {
			if (t[k] == '\\' && t[k + 1] == 'n') {
				u[o++] = '\n';
				k++;
			} else if (t[k] == '\\' && t[k + 1] == '\\') {
				u[o++] = '\\';
				k++;
			} else {
				u[o++] = t[k];
			}
		}
		u[o] = 0;
		int used, of, parts;
		sms_size(u, &used, &of, &parts);
		printf("%%d %%d %%d\n", used, of, parts);
	}
	return 0;
}
'''

TEXTES = [
    'Bonjour',
    'a' * 160, 'a' * 161, 'a' * 306, 'a' * 307,
    'Prix : 5 €', '€' * 80, '€' * 81, 'a' + '€' * 80,
    '[x] {y} ~z | ^w \\v', '[' * 80, ']' * 81,
    'a' * 152 + '€' + 'b' * 10,          # l'échappe ne se coupe pas : 153 puis 2+10
    'a' * 152 + '[' + 'a' * 152 + '~',
    'éèàùç ÉÇ ñ ß Ω',                     # ç n'est pas GSM-7 (seul Ç l'est) : UTF-16
    'éèàù ÉÇ ñ ß Ω £ ¥ § ¿ ¡ ¤',
    'ligne\nautre\nencore',
    'accent grave `',
    'tab\tulation',
    'smile 😀', '😀' * 35, '😀' * 36, 'a' + '😀' * 34, 'a' * 66 + '😀' + 'b' * 5,
    'Ж' * 70, 'Ж' * 71, 'Ж' * 134,
    'mélange € et Ж',
]


def attendu(texte):
    codage, morceaux = zsms.decoupe(texte)
    if codage == 'gsm7':
        un, part = zsms.UN_GSM7, zsms.PART_GSM7
        tailles = [len(m) for m in morceaux]
    else:
        un, part = zsms.UN_UCS2 // 2, zsms.PART_UCS2 // 2
        tailles = [len(m) // 2 for m in morceaux]
    if len(morceaux) == 1:
        return tailles[0], un, 1
    return tailles[-1], part, len(morceaux)


def main():
    arbre = sys.argv[1]
    with open(os.path.join(arbre, 'messages', 'ztmessages.c'), encoding='utf-8') as f:
        src = f.read()
    i = src.index('static void sms_size(')
    j = src.index('\n}\n', i) + 3
    fonction = src[i:j]
    ok = ko = 0
    with tempfile.TemporaryDirectory(prefix='compteur-sms-') as t:
        c = os.path.join(t, 'h.c')
        with open(c, 'w', encoding='utf-8') as f:
            f.write(HARNAIS % fonction)
        prog = os.path.join(t, 'h')
        subprocess.run(['gcc', '-std=gnu11', '-Wall', '-Werror', '-o', prog, c], check=True)
        entree = ''.join(x.replace('\\', '\\\\').replace('\n', '\\n') + '\n' for x in TEXTES)
        sortie = subprocess.run([prog], input=entree.encode('utf-8'), capture_output=True,
                                check=True).stdout.decode().split('\n')
    for texte, ligne in zip(TEXTES, sortie):
        lu = tuple(int(x) for x in ligne.split())
        a = attendu(texte)
        court = texte if len(texte) <= 24 else texte[:21] + '...'
        if lu == a:
            ok += 1
            print('OK %r (%d car.) : %d/%d (%d)' % (court, len(texte), *a))
        else:
            ko += 1
            print('KO %r (%d car.) : Messages %s, zmodemd %s' % (court, len(texte), lu, a))
    print('== %d OK, %d KO' % (ok, ko))
    return 1 if ko else 0


if __name__ == '__main__':
    sys.exit(main())
