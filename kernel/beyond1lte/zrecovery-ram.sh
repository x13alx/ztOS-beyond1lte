#!/bin/sh
# /etc/zboot/rescue-ui du profil recoveryram de scripts/build-boot-b1lte.sh
# (ztOS beyond1lte, 2026-12-12 ; docs/recovery/plan-de-construction.md,
# section 9 ; marche 7 du plan, sur le téléphone, sans stockage).
#
# Lancé par rescue() de initramfs/init à la place du shell de tty0 ; le shell
# de secours reste joignable par telnet sur USB (172.16.42.1). Au retour de
# zrecovery, init rend le shell sur tty0.
#
# --sans-stockage (2026-12-12, remarque de x13alx : les boutons doivent marcher) :
# redémarrer, éteindre et le mode téléchargement sont RÉELS, ils n'écrivent
# sur aucun stockage ; le shell USB et la copie des journaux passent par leurs
# crochets s'ils existent. La remise à zéro et la réinstallation échouent, et
# l'écran le dit : aucun pilote de stockage dans ce profil.
exec /bin/zrecovery --sans-stockage >> /run/zrecovery.log 2>&1
