# shellcheck shell=bash
# Contrôles du correctif 0312 (shell 3) : la phrase du code qui ne peut pas être vérifié (0418 du shell 4).
check "0312 : en français" grep -q '^{ "the PIN can.t be checked now. Try again.", "le code ne peut pas être vérifié' "$Z/core/ztlang-fr.h"
check "0312 : en allemand" grep -q '^{ "the PIN can.t be checked now. Try again.", "die PIN kann gerade nicht' "$Z/core/ztlang-de.h"
