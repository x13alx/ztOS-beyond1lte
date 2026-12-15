#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : résumé des alertes d'un journal d'analyseur (le type et les
# deux premiers cadres de pile de chacune). Usage : alertes.sh JOURNAL
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
grep -E "WARNING: ThreadSanitizer|ERROR: AddressSanitizer|runtime error|^    #[012] " "$1" | sed 's|(libtsan.so.2[^)]*)||; s|(BuildId[^)]*)||' | head -80
