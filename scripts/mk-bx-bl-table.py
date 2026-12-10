#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-04
"""mk-bx-bl-table : la table de luminosité de bx-decon (AOR seul).

Imprime sur la sortie standard l'en-tête C kernel/beyond1lte/decon/bx-bl-table.h :

    python3 scripts/mk-bx-bl-table.py > kernel/beyond1lte/decon/bx-bl-table.h

docs/etudes/etude-luminosite.md (voie A, décision de x13alx du 2026-11-26), sections
2.3, 2.5 et 3. Le niveau i (0 à N-1) est un pas égal de clarté perçue (CIE L*)
entre le plancher et le maximum, obtenu par l'AOR seul (registre B1 de la
S6E3HA9) : lumière relative = 1 - AOR / VTOTAL, le modèle de Samsung
(panel_bl.h l.45-49, AOR_TO_RATIO et VIRTUAL_BASE_LUMINANCE).

Valeurs de Samsung pour le S10 SM-G973F (noyau Samsung, LineageOS a412cfa,
drivers/video/fbdev/exynos/panel/s6e3ha9/), dalle choisie dans le DT en
service (releves/06-live.dts, panel-lookup : « s6e3ha9_beyond1_a3_s0_default ») :
  - VTOTAL = 3064 : s6e3ha9_beyond1_a3_s0_panel_dimming.h l.559 (.vtotal) ;
  - AOR_DARKEST = 0x0BC9 (3017) : beyond1_a3_s0_aor_table, première ligne
    (2 nits), s6e3ha9_beyond1_a3_s0_panel.h l.99 ;
  - AOR_BRIGHTEST = 0x0014 (20) : même table, 420 nits et tout le HBM
    (l.106-109), et BEYOND1_A3_S0_AOR = { 0xB1, 0x00, 0x14 } (l.823).
Le noyau refuse toute valeur hors de [AOR_BRIGHTEST, AOR_DARKEST] ; la table
n'en sort jamais (« the panel never goes where it has not been », comme
kernel/s9p-bl-table.py de beyondx b05e159, lstar_aor, l.503-536).
"""
import sys

N = 512                 # niveaux : 0 le plus sombre, N-1 le plus clair
VTOTAL = 3064
AOR_DARKEST = 0x0BC9
AOR_BRIGHTEST = 0x0014


def lstar_to_y(l):
    return ((l + 16) / 116) ** 3 if l > 8 else l / 903.3


def y_to_lstar(y):
    return 116 * y ** (1 / 3) - 16 if y > 216 / 24389 else y * 903.3


def floor_lstar():
    """L* du niveau 0 : la lumière laissée par l'AOR le plus long"""
    return y_to_lstar((VTOTAL - AOR_DARKEST) / VTOTAL)


def table():
    """l'AOR de chaque niveau, en entiers bornés"""
    f = floor_lstar()
    out = []
    for i in range(N):
        y = lstar_to_y(f + (100 - f) * i / (N - 1))
        out.append(max(AOR_BRIGHTEST, min(AOR_DARKEST, round(VTOTAL * (1 - y)))))
    return out


def header(t):
    lines = [
        "/* SPDX-License-Identifier: GPL-2.0 */",
        "/*",
        " * Généré par scripts/mk-bx-bl-table.py (ztOS, 2026-12-04) : ne pas modifier",
        " * à la main. docs/etudes/etude-luminosite.md, voie A : AOR seul (B1), pas égaux",
        " * de L*, bornés aux extrêmes de Samsung pour le S10 (beyond1_a3_s0_aor_table,",
        " * vtotal %d). Niveau 0 : AOR 0x%04X, L* %.1f ; niveau %d : AOR 0x%04X."
        % (VTOTAL, t[0], floor_lstar(), N - 1, t[-1]),
        " */",
        "#ifndef BX_BL_TABLE_H",
        "#define BX_BL_TABLE_H",
        "",
        "#define BX_BL_LEVELS\t\t%d" % N,
        "#define BX_AOR_DARKEST\t\t0x%04X\t/* 2 nits chez Samsung */" % AOR_DARKEST,
        "#define BX_AOR_BRIGHTEST\t0x%04X\t/* 420 nits chez Samsung */" % AOR_BRIGHTEST,
        "",
        "static const u16 bx_aor[BX_BL_LEVELS] = {",
    ]
    for k in range(0, N, 8):
        lines.append("\t" + " ".join("0x%04x," % v for v in t[k:k + 8]))
    lines += ["};", "", "#endif /* BX_BL_TABLE_H */", ""]
    return "\n".join(lines)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        print("usage : mk-bx-bl-table.py > kernel/beyond1lte/decon/bx-bl-table.h", file=sys.stderr)
        sys.exit(2)
    sys.stdout.write(header(table()))
