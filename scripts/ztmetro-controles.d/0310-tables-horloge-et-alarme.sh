# shellcheck shell=bash
# Contrôles du correctif 0310 (shell 3) : « Clock » et la phrase de l'alarme dans les tables du cœur.
check "0310 : Clock en français" grep -q '^{ "Clock", "Horloge" },' "$Z/core/ztlang-fr.h"
check "0310 : Clock en allemand" grep -q '^{ "Clock", "Uhr" },' "$Z/core/ztlang-de.h"
check "0310 : l'alarme à l'extinction, en français" grep -q '^{ "An alarm is set for %s. It won.t ring while the phone is off.", "Une alarme est prévue à %s' "$Z/core/ztlang-fr.h"
check "0310 : une seule fois dans chaque table" test "$(grep -c '^{ "Clock",' "$Z/core/ztlang-fr.h")$(grep -c '^{ "Clock",' "$Z/core/ztlang-de.h")" = 11
check "0310 : emergency call" grep -q '^{ "emergency call", "appel d.urgence" },' "$Z/core/ztlang-fr.h"
