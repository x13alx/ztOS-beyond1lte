# SPDX-License-Identifier: GPL-2.0-or-later
# applis/magasin : le Store (Flatpak par utilisateur, libflatpak).
# libflatpak est au banc natif du shell 3 (lot « magasin » de
# scripts/banc-natif.sh). Garde le nom de l'appli de l'amont (ztstore) :
# installé après elle, il la remplace ; le ztstore.desktop de l'amont
# (« App Store », Exec=ztstore) reste et le lance.
# Dans l'image depuis la suite 4 du shell 22 (décision de x13alx du 2026-12-14,
# après les planches), avec ses paquets
# (devices/samsung-beyond1lte/paquets.d/s22-flatpak.txt) et ses données
# (devices/samsung-beyond1lte/couche.d/40-s22-magasin.sh).
NOM := ztstore
PAQUETS := flatpak
INSTALLER := oui
