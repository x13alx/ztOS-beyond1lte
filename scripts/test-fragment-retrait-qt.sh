#!/bin/bash
# test-fragment-retrait-qt.sh : gardé sous ce nom seulement parce que
# scripts/tests-rapides.d/s01-demandes.liste (shell 1) l'appelle encore. Le
# retrait de Qt et d'Angelfish est dans packages.txt depuis 48e0554 ; son
# contrôle est le fragment de la couche du shell 2, essayé par
# test-s02-sans-qt.sh, que ce script lance. À retirer quand la ligne
# « fragment-retrait-qt » quitte s01-demandes.liste (shell 1).
exec bash "$(dirname "$0")/test-s02-sans-qt.sh" "$@"
