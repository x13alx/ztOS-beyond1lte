# SPDX-License-Identifier: GPL-2.0-or-later
# applis/modele : l'appli modèle. Copier ce dossier pour commencer une appli.
#
# Variables lues par ../Makefile (toutes facultatives) :
#   NOM        nom du programme (défaut : le nom du dossier)
#   SOURCES    fichiers .c (défaut : tous ceux du dossier, hors tests/)
#   PAQUETS    paquets pkg-config en plus du cœur et de sqlite3 (ex. : gio-2.0 mpv)
#   LIBS       autres options de lien
#   COEUR      oui (défaut) ; non : démon sans fenêtre, lié à libzc.a seulement
#   INSTALLER  oui (défaut) ; non : compilée et testée, jamais installée
# Une règle « installer-<dossier>:: » peut suivre, pour ce que la règle
# générale n'installe pas (unités systemd, par exemple).
NOM := ztmodele
INSTALLER := non
