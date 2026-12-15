# shellcheck shell=bash
# Contrôles du correctif 0500 (shell 5). Ils sont dans scripts/test-parametres-06-bords.inc,
# que le banc du shell 5 (test-parametres-06.sh) lit aussi : une seule liste.
ZS=$Z/settings/ztsettings.c
ZE=$Z/core/ztedge.h
# shellcheck source=/dev/null
. "$SRC/scripts/test-parametres-06-bords.inc"
