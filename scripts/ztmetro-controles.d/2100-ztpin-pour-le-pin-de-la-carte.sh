# SPDX-License-Identifier: GPL-2.0-or-later
# Contrôles du correctif 2100 (shell 21) : le shell lance ztpin quand la carte
# demande son PIN, la page de 0127 restant le repli.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
check "2100 : ztpin lancé s'il est installé" grep -q 'access("/usr/local/bin/ztpin", X_OK) == 0 ? "ztpin" : "ztsettings --sim-pin"' "$Z/ztmetro.c"
check "2100 : la fenêtre de ztpin est ramenée" grep -q '!strcmp(id, "ztpin") || !strcmp(id, "ztsettings-pin")' "$Z/ztmetro.c"
check "2100 : pas sur le verrouillage (0127 gardé)" grep -q 'server->sim_pin_after_unlock = true;' "$Z/ztmetro.c"
