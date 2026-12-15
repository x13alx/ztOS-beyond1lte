# shellcheck shell=bash
# Contrôles du correctif 0316 (shell 3) : les phrases de la prise USB (0422 du shell 4) dans les tables.
check "0316 : « Use USB to: » en français" grep -qF '{ "Use USB to:", "Utiliser l'"'"'USB pour :" },' "$Z/core/ztlang-fr.h"
check "0316 : « Tap for other USB options » en allemand" grep -qF '{ "Tap for other USB options", "Für weitere USB-Optionen tippen" },' "$Z/core/ztlang-de.h"
