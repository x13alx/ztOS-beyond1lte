#!/bin/bash
# test-ztmetro-patches : nos correctifs de ztMETRO essayés SANS root et sans
# téléphone. Écrit pour ztOS beyond1lte, 2026-11-22.
#
#   scripts/test-ztmetro-patches.sh [--no-render | --zbatt-seul]
#
# 1. ztmetro/ de omonullos-beyondx b05e159 (git archive : l'arbre n'est pas
#    touché) est copié dans un dossier temporaire ; les correctifs de
#    devices/samsung-beyond1lte/patches/ztmetro y sont appliqués avec les
#    options de build-b1lte-image.sh (patch -p1 --forward --fuzz=0) ; puis
#    contrôles sur le texte obtenu.
# 2. ztsettings, ztmetro et ztos-splash sont compilés dans la racine arm64 de
#    la dernière image (~/src/b1-image/root, par qemu-aarch64 et binfmt), dans
#    un espace de noms utilisateur (unshare -r -m) : cette racine est remontée
#    EN LECTURE SEULE, seul un tmpfs sur son /tmp reçoit le travail. Le faux
#    /proc/device-tree/model et le faux os-release sont donnés à la
#    compilation (-DZT_DT_MODEL, -DZT_OS_RELEASE, -DZT_OS_RELEASE_LIB).
# 3. Les pages sont dessinées en --render (about, main, splash, en anglais,
#    en allemand (en ouzbek jusqu'à 0044), puis sans modèle ni os-release) dans releves/ztmetro-rendus/
#    (ignoré par Git), pour être regardées.
# Complété le 2026-11-22 (lot D, correctif 0003) : ZrnDevTest et Devices
# compilés aussi ; un faux /proc, /sys et /run (-DZT_HW_ROOT) reproduit le
# relevé du S10 (releves/lotD-releve-ztos.txt) ; pages main, cpu, gpu, vm,
# battery de Settings, sensors et hardware de ZrnDevTest, devices de Devices ;
# puis un faux policy0 de cpufreq et un faux /run/zbatt, pour voir la valeur
# lue s'afficher ; aucune écriture nouvelle dans les trois fichiers.
#
# Complété le 2026-11-23 (correctif 0004) : un faux /proc/loadavg ; pages
# battery, main, cpu de Settings et sensors de ZrnDevTest avec un faux
# /run/zbatt « Charging 4.21 V », puis « Full », puis sans status ni
# voltage_now (rendus *-chg, *-full, *-sans).
#
# Complété le 2026-11-23 (lot G, correctif 0006) : contrôles du texte de 0006 ;
# Gestion de l'énergie (ztpower) compilée et dessinée sans rien, puis avec le
# faux /run/zbatt (power-*) ; page système de ZrnDevTest ; date et région en
# anglais, allemand, anglais du Royaume-Uni et français ; échelles 4.0 et 3.5 en français (scale-*.png :
# accueil entier, centre de notifications, Paramètres, date et région) ; plus
# de fichiers dans le compte des écritures (ztpower, ztmetro, zrnmetrocore).
#
# Complété le 2026-11-24 (ztOS 0.4, correctif 0008, le son) : contrôles du
# texte de 0008 (ztSound caché, « Earpiece Only » dans OUTPUTS_SH).
#
# Complété le 2026-11-24 (ztOS 0.4, correctifs 0009, le Store, et 0010, l'agent
# polkit) : contrôles du texte ; le Store et l'agent compilés (avertissements
# comparés à b05e159) ; essais test-ztstore-lignes.c (un appui ouvre le paquet
# de la page affichée, avec le vrai pivot_snapshot du cœur ; sur l'arbre sans
# 0009, il doit reproduire le défaut de la 0.3) et test-ztstore-refus.c (ce que
# le Store dit d'un refus de systemctl, avec un faux systemctl).
#
# Complété le 2026-11-24 (ztOS 0.4, correctif 0011, le mot de passe de
# l'installation) : contrôles du texte ; essais test-ztstore-mdp.c (le Store
# n'installe, ne met à jour ni ne supprime rien tant que le marqueur existe,
# et ouvre Paramètres sur la page mot de passe) et test-ztsettings-mdp.c
# (pw_ready efface le marqueur quand ztos-passwd réussit, et seulement alors) ;
# rendus store-mdp et password-mdp-fr.
#
# Complété le 2026-11-26 (correctif 0012, Appareils et services) : contrôles
# du texte (ce qui n'existe pas sur le S10 retiré, preuves du matériel, unités
# du S10, Réseau listé) ; ztdevices de test lit le components de la couche
# (-DZT_COMPONENTS) ; rendus devices-0012-* (rien, tout, pid de zchg
# périmé, pid repris par un autre programme, chargeur en simulation) et
# services-0012-fr.
#
# Complété le 2026-11-26 (correctif 0013, ztCamera sans scène d'essai ni
# relecture, plus de démonstrations) : contrôles du texte (plus aucune chaîne
# « test scene », SRC_SCENE, SRC_REPLAY, demo:, DemoLoop dans les sources C ;
# SRC_NONE, commandes grisées et sans effet, RAW et V4L2 inchangés) ; ztCamera
# compilée (avertissements comparés à b05e159) ; essai camera/test-camera.c de
# beyondx (sans caméra, aucun fichier écrit) ; rendus ztcamera-sans-camera-en
# et ztcamera-sans-camera-fr (--render), leur contenu contrôlé par
# scripts/verif-rendu-ztcamera.py, et developer-0013-fr (Paramètres).
#
# Complété le 2026-12-03 (correctif 0015, branche ergonomie) : contrôles du
# texte (« tout fermer » du sélecteur, fermeture commune avec le geste de
# b05e159, appel en cours gardé ; ztphone --call sans modem : le numéro reste
# sur le clavier) ; ztphone ajouté au compte des écritures.
# Complété le 2026-12-03 (lot 1 de etude-amont-integration.md, correctifs
# 0016 à 0018 repris de l'amont) : contrôles du texte (zmg_size et
# gpu.swapped ; shell_in_motion, tuiles espacées, tuile d'énergie à 5 s,
# prise sans snap, list_prepare au repos ; pin_file_pages à l'extinction et
# LimitMEMLOCK de greetd). Les rendus ne changent pas.
# Complété le 2026-12-04 (lot 2, correctif 0019, F3 repris de 582c62c) :
# contrôles du texte (signatures du centre de notifications et de ses
# tuiles, rangée d'état seule par-dessus, panneau entier plus tard, tirage
# sans repeindre, notifications pendant un tirage). Les rendus ne changent
# pas (--render passe par g_dump_dir : panneau entier, comme avant).
# Complété le 2026-12-04 (lot 4, mode d'énergie, correctifs 0022 et 0023) :
# contrôles du texte (Paramètres > mode d'énergie : trois choix, mêmes
# messages, plus de tickle ni de cpufreq, fréquences de /run/zgov-b1lte,
# français ; 30 images/s en Économie, sur le DECON seulement).
#
# Complété le 2026-11-26 (règle 13, tests plus rapides) : compilations en
# make -j"$(nproc)" --output-sync=target (la sortie de chaque cible d'un bloc :
# les journaux d'avertissements, triés, restent comparables) ; les cinq essais
# zt-* en une seule commande make (zt-tests.mk : un binaire par cible,
# $(ZT_DIR)/<cible>$(ZT_SUFFIX)). --zbatt-seul (avec ZBATT_RUN, pour
# scripts/test-zbatt-pub.sh) : correctifs appliqués, puis seulement ztsettings,
# zrndevtest et ztdevices compilés et les quatre rendus *-zbattpub, dans le même
# faux matériel que la série complète ; ni contrôles du texte, ni référence
# b05e159, ni essais zt-*, ni autres rendus.
#
# Complété le 2026-12-03 (correctif 0014, glFlush avec « exynos » et Panfrost) :
# contrôles du texte ; ztmetro compilé comme avant (aucun rendu nouveau : le
# chemin touché ne sert qu'avec un vrai DRM).
#
# Complété le 2026-12-04 (lot 3, correctif 0021, verrouillage par code) :
# contrôles du texte (code de 6 chiffres seulement, côté shell et Paramètres ;
# lock_open seule levée du verrou ; retour au glissement sans démon ; pas
# d'appel d'urgence ; chiffres effacés ; textes traduits). L'arbre sans0009
# saute 0021 (son ztlang-fr.h et son ztsettings.c suivent 0011). Les rendus
# ne changent pas (pages nouvelles de Paramètres pas encore dessinées).
#
# Complété le 2026-12-04 (branche modem-code, correctif 0025, codes de
# service dans Téléphone) : contrôles du texte (aucun numéro avec * ou # en
# « call » vers le tube, ni par le clavier ni par --call ; *#06# à la frappe,
# « imei » demandé au démon, rien d'EFS ; DTMF inchangés ; textes traduits).
# L'arbre sans0009 saute 0025. Rendus inchangés. phone/ztphone compilé
# (avec et sans les correctifs, avertissements comparés) depuis le même jour.
#
# Complété le 2026-12-04 (branche modem-m8, correctif 0026, l'IMEI de *#06#
# affiché) : contrôles du texte (fichier de la session, lu sans suivre de
# lien, effacé aussitôt, IMEI oublié à la touche suivante et à la sortie ;
# textes traduits). Le contrôle de 0025 sur « imei » suit la ligne réécrite
# par 0026. L'arbre sans0009 saute 0026. Rendus inchangés ; le fonctionnement
# est essayé par test-modem-b1lte.sh.
# Complété le 2026-12-04 (branche fonds-ecran, correctif 0027, fonds d'accueil
# et de verrouillage à part) : contrôles du texte (le verrouillage suit
# l'accueil par défaut et sur « same », deux lignes dans le thème, plus de
# « start + lock », rideau sur la photo du verrouillage, assombrie, sinon la
# couleur d'accent ; photos lues avec SIGCHLD par défaut ; textes traduits) ;
# rendus lock-wallpapers-0027-fr et power-curtain-0027-fr (avant 0027, dans
# cette racine émulée, aucune photo n'était lue par le shell : glycin et
# SIGCHLD ignoré).
# Complété le 2026-12-04 (branche wifi-moniteur, correctifs 0030 et 0031) :
# contrôles du texte (bande et débit par nmcli et iw, adresse MAC aléatoire
# désactivée par défaut, permanent dans la couche ; moniteur de ressources en
# lecture seule) ; l'arbre sans0009 saute 0030 et 0031. Rendus pas encore
# ajoutés à la série complète (faits à part : journal, 2026-12-04).
# Complété le 2026-12-04 (branche bienvenue-bixby, correctif 0032, la touche
# Bixby) : contrôles du texte (bixby_key, « shade » par défaut ; « start »
# garde le code de beyondx ; rien d'autre verrouillé ; Paramètres propose les
# mots que le shell lit ; bixby_keep n'écrit que sa clé ; config_save
# inchangé ; textes traduits) ; une écriture de plus admise dans
# ztsettings.c (bixby_keep). L'arbre sans0009 saute 0032. Rendu
# navigation-0032-fr (Paramètres > barre de navigation).
# Complété le 2026-12-06 (branche systeme-05, ztOS 0.5, correctif 0033, la
# reprise des gardes par le volet d'arrêt tenu 3 s, décision de x13alx : plus de
# ligne dans « restart to… ») : contrôles du texte (« restart to… » inchangé,
# 3 s, 5 mm convertis selon la dalle, clignotement noir, légende armée,
# unité root par polkit puis redémarrage seulement si elle réussit, « power
# menu failed », aucun sudo de plus, textes traduits, ceux de zgardes-b1lte
# et zgpu-b1lte aussi) ; rendus power-curtain-armed-0033-en et -fr, et les
# essais du geste lus dans le journal du rendu (« render: power gesture: »).
# L'arbre sans0009 saute 0033 (son en-tête de ztmetro.c suit celui de 0032).
# Complété le 2026-12-06 (branche interface-05, ztOS 0.5, correctif 0034, point
# 42) : contrôles du texte (titres du sélecteur par app_label et app_item_of,
# la pastille aussi) ; rendu switcher-titles-0034-fr (quatre app_id, une liste
# d'applis de ztapps à part). L'arbre sans0009 saute 0034 et les suivants.
# Complété le 2026-12-06 (correctif 0035) : contrôles du texte (curseurs de
# volume lâchés : volume_preview) ; essai test-ztsettings-volume.c (cible
# zt-volume : le vrai slide(), un faux pw-play et un faux pactl).
# Complété le 2026-12-06 (correctif 0036, point 28) : contrôles du texte
# (cartes, flèche, toucher qui ouvre l'appli) ; rendu shade-notes-0036-fr et
# touchers lus dans le journal de ce rendu (ztmetro-render-0034.log).
# Complété le 2026-12-06 (correctif 0037) : contrôles du texte (carte après une
# capture, écran de rognage, fil d'écriture qui rend la main par un tube) ;
# rendus shot-card-full-0037-fr et shot-crop-full-0037-fr, touchers et poignées
# lus dans le journal du rendu de 0034.
# Complété le 2026-12-06 (correctif 0038, point 41) : contrôles du texte (menu
# de la liste avec « infos de l'appli », page d'une appli dans Paramètres,
# « vider le cache » borné à ~/.cache) ; rendus list-menu-0038-fr (journal du
# rendu de 0034) et app-*-0038-fr (un dossier personnel et une liste à part).
# Complété le 2026-12-06 (correctif 0039) : contrôles du texte (« barre de
# navigation » sous « thème », plus sur la page d'accueil) ; rendu theme-0039-fr.
# Complété le 2026-12-06 (correctif 0040) : contrôles du texte (verrouillage des
# majuscules) ; rendu keyboard-caps-0040-fr et états de maj lus dans le journal
# du rendu de 0034.
# Complété le 2026-12-06 (correctif 0044) : contrôles du texte (son et réveil au
# câble) ; essai zt-sons (scripts/test-ztos-sounds-charger.c : charger.wav ou le
# pip) ; le câble pas à pas lu dans le journal du rendu de 0034.
# Complété le 2026-12-06 (correctif 0045) : langues (allemand et anglais du
# Royaume-Uni ajoutés, ouzbek retiré : ses contrôles remplacés par ceux de
# l'allemand), formats de l'heure et de la date, clés du Store ; rendus about-de,
# date-de, date-gb, splash-de, splash-gb, et les formats lus dans les journaux
# des rendus en anglais, en allemand, en anglais du Royaume-Uni et de 0034.
# Complété le 2026-12-06 (branche capteurs-05, correctif 0041, la tuile lampe
# pour le flash du S10, marche K3) : contrôles du texte (niveau 4, borné par
# max_brightness ; état relu dans brightness ; écriture vérifiée ; plus de
# drapeau basculé à l'aveugle). Compilé à part le 2026-12-06 dans la racine
# arm64 : mêmes avertissements qu'avant le correctif.
# Complété le 2026-12-06 (correctif 0042, la rotation automatique) : contrôles
# du texte (en marche seulement avec /etc/ztos/rotation.on et bcm4775-accel ;
# sans eux, ni minuterie ni tuile vivante, le côté gauche de toujours) ; la
# décision et la lecture IIO sont essayées par scripts/test-rotation-b1lte.sh.
# Complété le 2026-12-06 (correctif 0046) : contrôles du texte (ce qui joue dans
# le centre de contrôle et sur l'écran verrouillé, playerctl -p, ztnotifyd
# --media-once) ; en rendu, la chaîne entière sous dbus-run-session : un faux
# lecteur MPRIS (scripts/test-mpris-faux-lecteur.c, GDBus, cible zt-mpris),
# playerctl (PLAYERCTL_PKG), ztnotifyd --media-once, le shell en --render ;
# ses trois boutons reçus par le faux lecteur ; rendus *-0046-fr.
# Complété le 2026-12-06 (correction de 0044, relevée par la branche sons-05) :
# le son du câble (23) joué en entier, hors du groupe des touches (KEY_TONE,
# 10 à 22) ; zt-sons : 10 contrôles (1,5 s chargée entière, touche et
# déclencheur toujours coupés, une touche n'arrête plus le son du câble).
# Complété le 2026-12-06 (correctif 0049) : contrôles du texte (choix des sons
# du câble, de notification et de démarrage ; « reload » et « sounds-ready » ;
# carillon seulement avec « aucun » ; pavé du code et « Sons du clavier ») ;
# essai zt-sons-choix (scripts/test-ztos-sounds-choix.c, faux WAV) ; le son de
# démarrage pas à pas lu dans le journal du rendu de 0034 ; rendus
# audio-0049-fr, theme-0049-fr et audio-0049-de.
# L'arbre sans0009 saute aussi 0050 (ses lignes de ztlang-fr.h suivent 0033).
# Complété le 2026-12-06 (branche systeme-05, correctif 0050) : « Charging
# stopped » de zchg (zgardes-b1lte), titre et deux textes traduits, au plus
# 47 / 199 octets en anglais comme en français.
# Complété le 2026-12-06 (branche interface-051, correctifs 0051 à 0057, version
# corrective de la 0.5) : contrôles du texte de reload par groupes et du SIGHUP
# de Paramètres (0051), des listes bornées en images (0052), du retour des
# fonds (0053), du résumé de la veille (0054), du câble par inotify (0055), de
# la notification discrète reprise (0056), des DTMF fabriquées (0057 ; le son
# lui-même : scripts/test-dtmf-ztos-sounds.sh). L'arbre sans0009 saute 0050 à
# 0059 (leurs en-têtes suivent ceux de 0049).
# Complété le 2026-12-06 (branche interface-052, correctifs 0058 à 0060, version
# corrective 0.5.1 : points d'interface encore ouverts) : contrôles du texte de
# l'interrupteur au titre sur deux lignes (0058, point 61), du menu marche/arrêt
# depuis l'écran de verrouillage (0059, point 53) et de « task killer » (0060,
# point 35). L'arbre sans0009 saute aussi 0060 à 0069.
# Complété le 2026-12-06 (branche ecran-eteint-051, correctif 0061, ztOS
# 0.5.1) : le tactile au repos écran éteint (T1) : touch_rest lance
# ztactile-b1lte@off ou @on par systemctl, en arrière-plan ; @off seulement
# pour Power ou l'inactivité (jamais l'oreille), @on à chaque rallumage et au
# départ ; les noms d'unités sont ceux de la règle polkit. L'arbre sans0009
# saute 006x (comme sur interface-052).
# Complété le 2026-12-06 (branche interface-053, correctifs 0062 à 0066, version
# corrective 0.5.1 : points ouverts ou « plus tard ») : contrôles du texte de la
# liste ouverte d'un coup sur une page lente (0062, point 62), des lettres
# accentuées (0063 ; la table de touches elle-même : scripts/test-accents-
# clavier.sh), des trois appuis du bouton Bixby (0064), de la sonnerie sur sa
# page (0065, points 39 et 40) et de la largeur des fenêtres au journal (0066,
# points 31 et 43). 0064 déplace le corps de 0032 dans bixby_do : ses contrôles
# suivent (notés). L'arbre sans0009 saute 0062 à 0066 (006x, déjà).
# Complété le 2026-12-07 (branche demarrage-051, correctif 0067, version
# corrective 0.5.1, décision de x13alx) : les textes de l'écran de démarrage
# (« ztOS » et le numéro de VERSION, « based on arch linux arm » : 0119) ;
# contrôles du texte, et core/ztosver.h compilé par le gcc du PC contre de
# faux os-release (aussi en --no-render). Le contrôle « built on ztOS » de la
# table allemande (0045) est remplacé. Rendus : splash-en, splash-de,
# splash-gb, ztos-splash. L'arbre sans0009 saute 0067 (006x, déjà).
# Complété le 2026-12-12 (branche integration-052, 0.5.2, lignes 2 et 7) :
# 0071 (« task killer » retiré : les contrôles de 0060 vérifient son
# absence), 0072 (glissement vers le bas de l'écran verrouillé retiré : ceux
# de 0059 aussi), 0073 (« pas de mise en veille »), 0074 (sonneries à 40
# points : le contrôle de 0065 suit RINGTONE_ROW_H), 0075 (« ö » : 17 lettres
# dans le contrôle de 0063 ; le reste dans test-accents-clavier.sh), 0076
# (options pour les développeurs), 0077 (numéro de série), 0078 (page
# « mesures » ; leurs lectures dans test-options-developpeur.sh). L'arbre
# sans0009 saute 0071 à 0079 (tables et pages que 006x pose). Le contrôle du
# contrat de 0068 cherche de nouveau le chemin entier,
# « docs/materiel/contrat-reseau.md » : le commentaire de 0069 (et celui du
# modem 0009) suit le rangement de la doc (86caeb4) depuis le 2026-12-12
# (branche 052-garde-fous, décision de x13alx).
# Même jour, 0113 (E17, branche integration-052) : les deux contrôles de
# l'état de 0004 suivent hw_status_or_zbatt ; l'essai à l'exécution est
# scripts/test-etat-charge-zbatt.sh (dans tests-rapides.sh).
# Complété le 2026-12-12 (branche 052-magasin, correctif 0090, ztOS 0.5.2) : le
# Store sur un système en lecture seule ; contrôles du texte ; les deux
# contrôles de 0011 sur les appels à inst_start suivent leur forme réunie
# (un seul appel, gardé par sys_ro puis pw_must_change). L'essai à
# l'exécution est scripts/test-ztstore-lecture-seule.sh (à part, une
# compilation). L'arbre sans0009 saute 009x. Même jour, correctif 0091 (pas
# de « désinstaller » pour un paquet du système en lecture seule) : contrôles
# du texte ; son essai est dans test-ztstore-lecture-seule.sh.
#
# Variables : BX (arbre omonullos-beyondx, défaut ~/src/omonullos-beyondx),
# ROOTFS (racine arm64, défaut ~/src/b1-image/root), OUT (défaut
# releves/ztmetro-rendus du dépôt), ZBATT_RUN (lot E : un /run/zbatt produit
# par zbatt-pub, que scripts/test-zbatt-pub.sh passe ; rendus *-zbattpub).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/ztmetro-rendus}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
OSREL=$SRC/devices/samsung-beyond1lte/overlay/etc/os-release
# ztOS 0.4 : os-release est un modèle à balises ; les rendus reçoivent ce que
# build-b1lte-image.sh en ferait (version de VERSION, noyau d'exemple)
# shellcheck source=version.sh
. "$SRC/scripts/version.sh"
KEXEMPLE="7.1.0$ZTOS_KSUFFIX #1"
MODEL="Samsung Galaxy S10 (SM-G973F)"

ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
die() { echo "test-ztmetro-patches: $*" >&2; exit 1; }
check() {	# check DESCRIPTION COMMANDE… : OK si la commande réussit
	local d=$1; shift
	if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
absent() {	# absent DESCRIPTION MOTIF FICHIER… : OK si le motif n'y est pas
	local d=$1 m=$2; shift 2
	if grep -q -- "$m" "$@"; then fail "$d"; else pass "$d"; fi
}

RENDER=1 SEUL=0
case ${1:-} in
"") ;;
--no-render) RENDER=0 ;;
--zbatt-seul) SEUL=1 ;;	# (lot E : test-zbatt-pub.sh)
*) die "option inconnue : $1 (--no-render ou --zbatt-seul)" ;;
esac
[ $# -le 1 ] || die "une seule option à la fois"
[ "$SEUL" = 0 ] || [ -n "${ZBATT_RUN:-}" ] || die "--zbatt-seul demande ZBATT_RUN"

[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
P=("$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch)
[ -e "${P[0]}" ] || die "aucun correctif dans $PATCHES"
[ -s "$OSREL" ] || die "pas d'os-release dans la couche"

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-patches.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
Z=$T/src
mkdir -p "$Z"
git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$Z" --strip-components=1
rm -rf --one-file-system "${Z:?}/ref"
cp -a "$Z" "$T/orig"

# --- 1. application, comme build-b1lte-image.sh ---
for p in "${P[@]}"; do
	if patch -d "$Z" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p"; then
		pass "${p##*/} s'applique exactement"
	else
		fail "${p##*/} ne s'applique pas"; die "arrêt : un correctif est rejeté"
	fi
done
# (--zbatt-seul : de « réappliquer 0001 » à la fin des contrôles du texte,
# rien ; bloc gardé sans retrait, pour ne pas toucher à ses lignes)
if [ "$SEUL" = 0 ]; then
# une seconde fois : --forward doit refuser (build-b1lte-image.sh s'arrêterait)
# shellcheck disable=SC2016 # $1 et $2 sont ceux de bash -c, voulu
check "réappliquer 0001 est refusé" \
	bash -c '! patch -d "$1" -p1 --forward --fuzz=0 --dry-run -s < "$2"' _ "$Z" "${P[0]}"
# à l'envers, tout revient à b05e159
cp -a "$Z" "$T/rev"
for ((i = ${#P[@]} - 1; i >= 0; i--)); do
	patch -d "$T/rev" -p1 -R --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "${P[$i]}"
done
check "les correctifs ôtés, l'arbre est celui de b05e159" diff -r "$T/orig" "$T/rev"
rm -rf --one-file-system "${T:?}/rev"

# --- contrôles du texte ---
check "ztlang.c : anglais au départ" grep -q '^static enum zt_lang current = ZT_EN;' "$Z/core/ztlang.c"
check "ztlang.c : anglais sans ligne language" grep -q 'enum zt_lang lang = ZT_EN;' "$Z/core/ztlang.c"
# 0045 : en-GB, fr et de dans la config, toute autre valeur donne l'anglais ;
# l'ouzbek retiré (sa table, « uz » dans la config et LANG=uz*)
check "ztlang.c : en-GB, fr et de sur leur code seulement (0045)" bash -c \
	'grep -qF "lang = !strcmp(value, \"en-GB\") ? ZT_GB : !strcmp(value, \"fr\") ? ZT_FR :" "$1" &&
	 grep -qF "!strcmp(value, \"de\") ? ZT_DE : ZT_EN;" "$1"' _ "$Z/core/ztlang.c"
check "0045 : plus d'ouzbek (ni ZT_UZ ni « uz » dans le code, ni core/ztlang-uz.h)" bash -c \
	'! grep -rqE "ZT_UZ|cmp\(.*\"uz\"" --include=*.c --include=*.h "$1" && [ ! -e "$1/core/ztlang-uz.h" ] &&
	 ! grep -q ztlang-uz "$1/Makefile"' _ "$Z"
absent "coquille « Brianstorm » corrigée" 'Brianstorm' "$Z/settings/ztsettings.c"
check "crédit « Zerone Brainstorm AKA Ometh Abeyrathne »" grep -q '"Zerone Brainstorm AKA Ometh Abeyrathne"' "$Z/settings/ztsettings.c"
check "crédit urinbayevoff" grep -q '"urinbayevoff"' "$Z/settings/ztsettings.c"
check "crédit « x13alx, with Claude (Anthropic) »" grep -q '"x13alx, with Claude (Anthropic)"' "$Z/settings/ztsettings.c"
absent "ztsettings : plus de modèle du S9 écrit en dur" 'SM-G960N starlte)"' "$Z/settings/ztsettings.c"
absent "ztsettings : plus d'« omonullOS (Arch Linux ARM) »" '"omonullOS (Arch Linux ARM)"' "$Z/settings/ztsettings.c"
absent "ztsettings : plus d'« omonullOS Mobile »" 'omonullOS Mobile' "$Z/settings/ztsettings.c"
absent "ztmetro.c : plus de « ztOS asosida » dessiné" 'draw_text(cr, "ztOS asosida"' "$Z/ztmetro.c"
absent "ztos-splash : plus d'« omonullOS » dessiné" 'set_text(layout, "omonullOS"' "$Z/splash/ztos-splash.c"
# 0067 (2026-12-07, décision de x13alx) : les textes de l'écran de démarrage.
# « built on ztOS » (0002, 0045) et « Powered by Linux » ne sont plus dessinés.
check "0067 : ligne principale par zt_os_title, blanche, 22 points" bash -c \
	'grep -B1 -F "draw_text(cr, zt_os_title(title, sizeof(title)), FONT_SEMILIGHT, 22.0, 0, server->height - 98, server->width, 36, true);" "$1" |
	 grep -qF "cairo_set_source_rgb(cr, 1, 1, 1);"' _ "$Z/ztmetro.c"
check "0067, 0119 : ligne secondaire « based on arch linux arm », grise, 12 points" bash -c \
	'grep -B1 -F "draw_text(cr, \"based on arch linux arm\", FONT_REGULAR, 12.0, 0, server->height - 58, server->width, 24, true);" "$1" |
	 grep -qF "cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);"' _ "$Z/ztmetro.c"
absent "0067 : ztmetro.c ne dessine plus « Powered by Linux »" 'draw_text(cr, "Powered by Linux"' "$Z/ztmetro.c"
absent "0067 : ztmetro.c ne dessine plus « built on ztOS »" 'draw_text(cr, "built on ztOS"' "$Z/ztmetro.c"
absent "0067 : ztos-splash ne dessine plus « Powered by Linux »" 'Powered by Linux")' "$Z/splash/ztos-splash.c"
absent "0067 : ztos-splash ne dessine plus « ztOS » seul" 'set_text(layout, "ztOS"' "$Z/splash/ztos-splash.c"
check "0067 : ztos-splash : même nom, même pied" bash -c \
	'grep -qF "pango_layout_set_text(layout, zt_os_title(title, sizeof(title)), -1);" "$1" &&
	 grep -qF "pango_layout_set_text(layout, \"based on arch linux arm\", -1);" "$1"' _ "$Z/splash/ztos-splash.c"
check "0067, 0119 : core/ztosver.h, nom « ztOS »" grep -qP '^#define ZT_OS_NAME\t"ztOS"\t' "$Z/core/ztosver.h"
check "0067 : le numéro vient de VERSION_ID d'os-release, lu seulement" bash -c \
	'grep -qF "strncmp(line, \"VERSION_ID=\", 11)" "$1" && [ "$(grep -c "fopen(" "$1")" = 1 ] &&
	 grep -qF "fopen(files[i], \"r\")" "$1"' _ "$Z/core/ztosver.h"
absent "0067 : ni noyau ni numéro de BOOT dans la ligne" 'ZTOS_KERNEL' "$Z/core/ztosver.h"
absent "0119 : « Based on Arch Linux ARM » retiré de la table française" '"Based on Arch Linux ARM"' "$Z/core/ztlang-fr.h"
absent "0119 : « Based on Arch Linux ARM » retiré de la table allemande" '"Based on Arch Linux ARM"' "$Z/core/ztlang-de.h"
check "0119 : plus aucun « ZT Metro » dans ztMETRO (décision de x13alx du 2026-12-13)" bash -c '! grep -rqiI "zt metro" "$1"' _ "$Z"
check "0067 : « Powered by Linux » et « built on ztOS » retirés des deux tables" bash -c \
	'! grep -qE "^\{ \"(Powered by Linux|built on ztOS)\"," "$1/core/ztlang-fr.h" "$1/core/ztlang-de.h" &&
	 grep -q "^{ \"built on ztOS, a project by\"," "$1/core/ztlang-fr.h" && grep -q "^{ \"built on ztOS, a project by\"," "$1/core/ztlang-de.h"' _ "$Z"
check "0067 : le Makefile suit core/ztosver.h (ztmetro et ztos-splash)" bash -c \
	'grep -qF "ztmetro: ztmetro.c core/ztrotate.h core/ztosver.h " "$1" &&
	 grep -qxF "splash/ztos-splash: splash/ztos-splash.c core/ztosver.h \$(LANG_DEPS)" "$1"' _ "$Z/Makefile"
# le lecteur de version, compilé par le gcc du PC contre de faux os-release
# (rien de la racine arm64 : fait aussi en --no-render)
mkdir -p "$T/ver"
printf '%s\n' '#include "ztosver.h"' 'int main(void) { char o[48]; puts(zt_os_title(o, sizeof(o))); return 0; }' > "$T/ver/t.c"
if gcc -Wall -Wextra -Werror -I"$Z/core" -DZT_OS_RELEASE="\"$T/ver/etc\"" -DZT_OS_RELEASE_LIB="\"$T/ver/lib\"" \
		-o "$T/ver/t" "$T/ver/t.c" 2> "$T/ver/gcc.log"; then
	pass "0067 : ztosver.h compilé sans avertissement (gcc du PC)"
	ver() {	# ver LIBELLÉ ATTENDU [LIGNE de /etc/os-release [LIGNE de /usr/lib/os-release]]
		rm -f "$T/ver/etc" "$T/ver/lib"
		[ -z "${3:-}" ] || printf '%s\n' "$3" > "$T/ver/etc"
		[ -z "${4:-}" ] || printf '%s\n' "$4" > "$T/ver/lib"
		check "0067 : $1 -> « $2 »" test "$("$T/ver/t")" = "$2"
	}
	ver "le VERSION du dépôt ($ZTOS_VERSION_ID), sans l'étape" "ztOS $ZTOS_VERSION" "VERSION_ID=\"$ZTOS_VERSION_ID\""
	ver "0.5.1-alpha" "ztOS 0.5.1" 'VERSION_ID="0.5.1-alpha"'
	ver "0.6 sans étape" "ztOS 0.6" 'VERSION_ID="0.6"'
	ver "0.6-rc1 sans guillemets" "ztOS 0.6" 'VERSION_ID=0.6-rc1'
	ver "sans os-release" "ztOS"
	ver "os-release sans VERSION_ID" "ztOS" 'NAME="ztOS"'
	ver "VERSION_ID qui n'est pas un nombre" "ztOS" 'VERSION_ID="alpha"'
	ver "nombre suivi d'autre chose" "ztOS" 'VERSION_ID="0.5.1x"'
	ver "quatre nombres (0118 : correction de l'image seule)" "ztOS 0.5.2.3" 'VERSION_ID="0.5.2.3-alpha"'
	ver "cinq nombres" "ztOS" 'VERSION_ID="1.2.3.4.5"'
	ver "balise non remplacée" "ztOS" 'VERSION_ID="@ZTOS_VERSION_ID@"'
	ver "/usr/lib/os-release quand /etc/os-release manque" "ztOS 0.7" "" 'VERSION_ID="0.7"'
	ver "/etc/os-release d'abord" "ztOS 0.5.1" 'VERSION_ID="0.5.1-alpha"' 'VERSION_ID="0.7"'
else
	fail "0067 : ztosver.h ne compile pas sans avertissement"; sed 's/^/      /' "$T/ver/gcc.log"
fi
# 0003 : le matériel du S10, rien d'inventé quand la source manque
ZS=$Z/settings/ztsettings.c
check "0003 : table S10 choisie sur samsung,exynos9820 (beyondx avant)" \
	grep -qF 'about_beyondx() ? &DEV_S10_5G : dt_compatible("samsung,exynos9820") ? &DEV_S10 : &DEV_S9' "$ZS"
check "0003 : « Samsung Exynos 9820 (8nm) »" grep -qF '"Samsung Exynos 9820 (8nm)"' "$ZS"
check "0003 : « ARM Mali-G76 MP12 »" grep -qF '"ARM Mali-G76 MP12"' "$ZS"
check "0003 : « 3400 mAh Li-ion, health unknown »" grep -qF '"3400 mAh Li-ion, health unknown"' "$ZS"
absent "0003 : plus de 51 % inventé" ': 51;' "$ZS"
absent "0003 : plus de 3.80 V inventé" ': 3.80;' "$ZS"
absent "0003 : plus de 260 MHz inventé" ': 260.0;' "$ZS"
absent "0003 : plus de gouverneur CPU inventé" 'else snprintf(app.cpu_gov' "$ZS"
absent "0003 : plus de gouverneur GPU inventé" 'else snprintf(app.gpu_gov' "$ZS"
absent "0003 : plus de charge système inventée" '"0.05 0.10 0.08"' "$ZS"
check "0003 : sans cpufreq, l'action CPU ne lance rien" grep -qF 'if (!hw_exists(ZT_CPU_GOV0)) break;' "$ZS"
check "0003 : sans devfreq, l'action GPU ne lance rien" grep -qF 'if (!hw_exists(hw_file(hw_gpu(), "governor"))) break;' "$ZS"
check "0003 : ZrnDevTest dit Mali-G76" grep -qF '"GPU (Mali-G76, Panfrost)"' "$Z/devtest/zrndevtest.c"
check "0003 : Devices dit Mali-G76" grep -qF '"Graphics (Mali-G76)"' "$Z/devices/ztdevices.c"
# 0004 : l'état et la tension de /run/zbatt, l'état lu sur la page principale,
# les trois moyennes de /proc/loadavg
absent "0004 : plus de « discharging » écrit en dur sur la page principale" \
	'"battery saver on" : "discharging"' "$ZS"
# (0113, 2026-12-12 : l'état de zbatt est lu par hw_status_or_zbatt de
# core/ztos-hw.h, aussi quand la jauge dit « Unknown » ; les deux contrôles de
# l'état suivent ; essai à l'exécution : scripts/test-etat-charge-zbatt.sh)
check "0004, 0113 : Settings lit /run/zbatt/status (hw_status_or_zbatt)" bash -c \
	'grep -qF "#define HW_ZBATT_STATUS	ZT_HW_ROOT \"/run/zbatt/status\"" "$1" && grep -qF "hw_status_or_zbatt(out, size);" "$2"' _ \
	"$Z/core/ztos-hw.h" "$ZS"
check "0004 : Settings lit /run/zbatt/voltage_now" grep -qF 'ZT_HW_ROOT "/run/zbatt/voltage_now"' "$ZS"
check "0004, 0113 : power_supply lu en premier (état), zbatt ensuite" bash -c \
	'f=$(sed -n "/^static void battery_status(/,/^}/p" "$1") &&
	 [ "$(grep -n "read_sys_file(hw_file(hw_battery(), \"status\"), out, size);" <<<"$f" | cut -d: -f1)" -lt \
	   "$(grep -n "hw_status_or_zbatt(out, size);" <<<"$f" | cut -d: -f1)" ]' _ "$ZS"
check "0004 : power_supply lu en premier (tension)" \
	grep -qF 'if (!volt[0]) read_sys_file(ZT_HW_ROOT "/run/zbatt/voltage_now"' "$ZS"
check "0004 : les trois moyennes de loadavg seulement" \
	grep -qF 'sscanf(load, "%15s %15s %15s", avg[0], avg[1], avg[2]) == 3' "$ZS"
check "0004 : ZrnDevTest lit /run/zbatt/status" \
	grep -qF 'zmc_read_file(ZT_HW_ROOT "/run/zbatt/status"' "$Z/devtest/zrndevtest.c"
check "0004 : ligne « Modified for ztOS (Galaxy S10), 2026-11-23 » (Settings)" \
	grep -q 'Modified for ztOS (Galaxy S10), 2026-11-23' "$ZS"
check "0004 : ligne « Modified for ztOS (Galaxy S10), 2026-11-23 » (ZrnDevTest)" \
	grep -q 'Modified for ztOS (Galaxy S10), 2026-11-23' "$Z/devtest/zrndevtest.c"
# 0006 (lot G) : finitions
ZP=$Z/power/ztpower.c
check "0006 : « Heure automatique » (fr)" grep -qF '{ "Set time automatically", "Heure automatique" },' "$Z/core/ztlang-fr.h"
check "0006 : ztpower lit /run/zbatt" grep -qF 'ZT_HW_ROOT "/run/zbatt"' "$ZP"
absent "0006 : ztpower : plus de santé « Good » par défaut" '"/health", pdata.health, sizeof(pdata.health), "Good"' "$ZP"
absent "0006 : ztpower : plus de 0 % borné" 'if (pdata.capacity < 0) pdata.capacity = 0;' "$ZP"
absent "0006 : ztpower : plus de « stat=- » sans donnée" '"%s • stat=%s", pdata.last_time_str, pdata.last_stat' "$ZP"
check "0006 : ztpower : « temperature unknown »" grep -qF 'ZT_("temperature unknown")' "$ZP"
absent "0006 : ztpower : plus de MAX17055" 'MAX17055' "$ZP"
check "0006 : ZrnDevTest : les trois moyennes de loadavg" \
	grep -qF 'sscanf(a, "%15s %15s %15s", avg[0], avg[1], avg[2]) == 3' "$Z/devtest/zrndevtest.c"
check "0006 : Retour et Accueil abandonnent un lancement en « Loading... »" \
	grep -qF 'nav: %s while loading: launch given up, back to Start' "$Z/ztmetro.c"
absent "0006 : ztos-waydroid-power jamais lancé (run_detached)" 'run_detached("ztos-waydroid-power"' "$Z/ztmetro.c"
absent "0006 : ztos-waydroid-power jamais lancé (system)" 'system("/usr/local/bin/ztos-waydroid-power' "$Z/ztmetro.c"
absent "0006 : plus de ztos-waydroid-power-state écrit" '"%s/ztos-waydroid-power-state"' "$Z/ztmetro.c"
check "0006 : shell toujours en Metro" grep -qF 'server.style = STYLE_METRO;	/* ztOS 0006: DotMatrix removed */' "$Z/ztmetro.c"
check "0006 : config du shell : style Metro quoi qu'elle dise" grep -qF '			server->style_config = STYLE_METRO;' "$Z/ztmetro.c"
check "0006 : « style dotmatrix » refusé" grep -qF 'no DotMatrix in this ztOS, Metro stays' "$Z/ztmetro.c"
check "0006 : apps toujours en Metro (config et session)" \
	test "$(grep -cF 'zmc.style = ZMC_STYLE_METRO;	/* ztOS 0006: DotMatrix removed */' "$Z/core/zrnmetrocore.c")" = 2
absent "0006 : Paramètres > thème : plus de choix « Shell style »" 'zmc_text(cr, "Shell style"' "$Z/settings/ztsettings.c"
absent "0006 : Paramètres : plus de bouton DotMatrix" '{ "Metro", "DotMatrix" }' "$Z/settings/ztsettings.c"
check "0006 : à propos de : vérifier les mises à jour du système (inactif)" \
	grep -qF 'upd_button(cr, y, "check for system updates", false, 0)' "$Z/settings/ztsettings.c"
check "0006 : à propos de : vérifier les mises à jour des applications (avec un réseau)" \
	grep -qF 'upd_button(cr, y, "check for app updates", net && !upd_pipe, ACT_UPDATE_APPS)' "$Z/settings/ztsettings.c"
check "0006 : mises à jour des applications : pacman dans un dossier à part, sous fakeroot" \
	grep -qF 'fakeroot -- pacman -Sy --disable-sandbox-filesystem --dbpath' "$Z/settings/ztsettings.c"
check "0006 : mises à jour des applications : seul le bac à sable de fichiers désactivé (pacman 7.1, comme checkupdates)" \
	bash -c '! sed -n "/^#define UPD_CHECK/,/rm -rf/p" "$1" | grep -qE -- "--disable-sandbox( |-syscalls)"' _ "$Z/settings/ztsettings.c"
check "0006 : mises à jour des applications : erreurs de pacman -Sy gardées (stderr)" \
	bash -c 'sed -n "/^#define UPD_CHECK/,/rm -rf/p" "$1" | grep -F "pacman -Sy" | grep -vqF "2>&1"' _ "$Z/settings/ztsettings.c"
check "0006 : le dossier à part effacé avec \${d:?}" grep -qF 'rm -rf \"${d:?}' "$Z/settings/ztsettings.c"
check "0006 : la commande lancée (UPD_CHECK) ne met rien à jour : pas de pacman -Su, pas de sudo" \
	bash -c '! sed -n "/^#define UPD_CHECK/,/rm -rf/p" "$1" | grep -qE "pacman -S[a-z]*u|sudo"' _ "$Z/settings/ztsettings.c"
for g in settings/ztsettings.c ztmetro.c; do
	absent "0006 : pas d'omonullos-update ($g)" 'omonullos-update' "$Z/$g"
done
check "0006 : zlowbatt : avertissement traduit" grep -qF '{ "Battery almost empty", "Batterie presque vide" },' "$Z/core/ztlang-fr.h"
check "0006 : « Plugged in » une seule fois dans la table française" \
	test "$(grep -cF '{ "Plugged in",' "$Z/core/ztlang-fr.h")" = 1
check "0006 : barres de réseau inchangées (draw_signal comme avant)" \
	bash -c 'diff <(sed -n "/^static void draw_signal(/,/^}/p" "$1") <(sed -n "/^static void draw_signal(/,/^}/p" "$2")' _ "$T/orig/ztmetro.c" "$Z/ztmetro.c"
for f in power/ztpower.c devtest/zrndevtest.c ztmetro.c core/zrnmetrocore.c settings/ztsettings.c; do
	check "$f : ligne « Modified for ztOS (Galaxy S10), 2026-11-23 (0006) »" \
		grep -q 'Modified for ztOS (Galaxy S10), 2026-11-23 (0006)' "$Z/$f"
done
# 0007 (ztOS 0.3, 2026-11-24) : Paramètres > Wi-Fi
check "0007 : ligne « Modified for ztOS (Galaxy S10), 2026-11-24 (0007) »" \
	grep -q 'Modified for ztOS (Galaxy S10), 2026-11-24 (0007)' "$ZS"
absent "0007 : plus de « nmcli -w 25 »" 'nmcli -w 25' "$ZS"
absent "0007 : plus de « nmcli -w 15 » ni « -w 20 »" 'nmcli -w 1[05]\|nmcli -w 20' "$ZS"
check "0007 : connexion par zwifi-join" grep -qF '#define WIFI_JOIN_TOOL "/usr/local/bin/zwifi-join"' "$ZS"
check "0007 : le mot de passe par l'environnement, pas sur la ligne de commande" \
	grep -qF 'if (psk && psk[0]) setenv("ZWIFI_PSK", psk, 1);' "$ZS"
absent "0007 : plus de « password %s » dans une commande" 'password %s' "$ZS"
check "0007 : « check the password » seulement pour auth" \
	grep -qF '!strcmp(c, "auth") ? ZT_("could not connect to %.40s: check the password")' "$ZS"
check "0007 : « check the password » une seule fois dans ztsettings" \
	test "$(grep -c 'ZT_("could not connect to %.40s: check the password")' "$ZS")" = 1
check "0007 : réseau caché (mode hidden)" grep -qF 'wifi_join_start(hidden ? "hidden" : "new", wifi_join_ssid, wifi_password);' "$ZS"
check "0007 : entrée « add a hidden network »" grep -qF 'zmc_text(cr, "add a hidden network"' "$ZS"
check "0007 : connexions actives de NetworkManager lues" grep -qF 'connection show --active' "$ZS"
check "0007 : détails : état de l'interface (GENERAL.STATE)" grep -qF 'nmcli -t -f GENERAL.STATE,GENERAL.HWADDR' "$ZS"
check "0007 : Noyau : numéro de construction (uname -v)" grep -qF 'uts.version[0] == ' "$ZS"
check "0007 : barres et flèche de la barre d'état inchangées (draw_data_arrow comme avant)" \
	bash -c 'diff <(sed -n "/^static void draw_data_arrow(/,/^}/p" "$1") <(sed -n "/^static void draw_data_arrow(/,/^}/p" "$2")' _ "$T/orig/ztmetro.c" "$Z/ztmetro.c"
# 0007, suite (x13alx, 2026-11-24, constats sur le téléphone)
ZM=$Z/ztmetro.c ZC=$Z/core/zrnmetrocore.c
check "0007 : ligne d'en-tête 0007 dans ztmetro.c et zrnmetrocore.c" \
	grep -q 'Modified for ztOS (Galaxy S10), 2026-11-24 (0007)' "$ZM" "$ZC"
check "0007 : Paramètres dans la liste (settings/ztsettings.desktop : Name=Settings, Exec=ztsettings, Type=Application)" \
	bash -c 'grep -qx "Name=Settings" "$1" && grep -qx "Exec=ztsettings" "$1" && grep -qx "Type=Application" "$1" && ! grep -q "NoDisplay\|Hidden" "$1"' _ "$Z/settings/ztsettings.desktop"
check "0007 : liste triée et groupée par le nom affiché, replié (fold_name, zt_tr)" \
	grep -qF 'fold_name(zt_tr(line), lines[n_lines].fold, sizeof(lines[n_lines].fold));' "$ZM"
absent "0007 : plus de groupe par la 1re lettre du nom anglais" "char first = line\[0\] >= 'a'" "$ZM"
check "0007 : recherche aussi par le nom affiché" grep -qF '!name_has(zt_tr(it->name), server->search));' "$ZM"	# 0404 : par name_has (accents à part)
check "0007 : barres Wi-Fi d'après /run/zwifi-signal/status" grep -qF 'const char *path = "/run/zwifi-signal/status";' "$ZM"
check "0007 : clavier AZERTY (a z e r t y, q s d f ... m, w x c v b n)" \
	bash -c 'grep -qF "K(\"a\", KEY_A), K(\"z\", KEY_Z), K(\"e\", KEY_E)" "$1" && grep -qF "K(\"l\", KEY_L), K(\"m\", KEY_M) };" "$1" && grep -qF "K(\"w\", KEY_W), K(\"x\", KEY_X)" "$1"' _ "$ZM"
check "0007 : AZERTY par défaut en français, keyboard_layout lu par le shell" \
	bash -c 'grep -qF "server->kb_layout == 0 && zt_lang() == ZT_FR" "$1" && grep -qF "strcmp(key, \"keyboard_layout\")" "$1"' _ "$ZM"
# (0013 : une clé de moins avant elle, demo_tiles : 27 au lieu de 28)
check "0007 : Paramètres écrit keyboard_layout" grep -qF 'keys[27 + N_HAPTIC_GROUPS].key = "keyboard_layout";' "$ZS"
absent "0007 : plus de disposition affichée sans choix" 'zmc_text(cr, "English (United States)"' "$ZS"
check "0007 : page jamais repeinte tant que le shell la lit (cache_shm.busy)" \
	grep -qF 'if (zmc.cache && cache_shm.buffer && cache_shm.busy) {' "$ZC"
check "0007 : mémoire de page libérée avec sa dernière surface (cache_mem_free)" \
	grep -qF 'cairo_surface_set_user_data(surface, &cache_mem_key, m, cache_mem_free)' "$ZC"
absent "0007 : plus de munmap de l'ancienne page dans cache_create" '^		munmap(cache_shm.data, cache_shm.size);' "$ZC"
check "0007 : le « ok » du téléchargement fait foi" grep -qF '	if (strcmp(last, "ok") == 0) {' "$ZS"
absent "0007 : plus de « ok » refusé faute de fontconfig à jour" 'strcmp(last, "ok") == 0 && j->installed()' "$ZS"
check "0007 : chaque téléchargement sous son titre" \
	bash -c 'grep -qF "dl_title(cr, y, \"Wikimedia Commons wallpapers\")" "$1" && grep -qF "dl_title(cr, y, \"Lumia wallpapers and ringtones\")" "$1"' _ "$ZS"
absent "0007 : plus d'Ouzbékistan dans le texte des fonds Commons (code)" 'Uzbekistan, mountains' "$ZS"
absent "0007 : ni dans la table française" 'Ouzbékistan, montagnes' "$Z/core/ztlang-fr.h"
check "0007 : fonds relus après un téléchargement (walls_fresh)" \
	test "$(grep -c 'walls_fresh();' "$ZS")" = 3
check "0007 : son et vibration « pas encore disponible »" \
	bash -c 'grep -qF "if (!sound_ready()) {" "$1" && grep -qF "if (!vibe_ready()) break;" "$1" && grep -qF "if (vibe_ready()) zmc_haptic(" "$1"' _ "$ZS"
for k in "Wikimedia Commons wallpapers" "Lumia wallpapers and ringtones" "Could not download it: %.80s." \
		"the download tool is not installed" "Download failed" "Wallpapers downloaded" \
		"Wallpapers and ringtones downloaded" "French (AZERTY)" "English (QWERTY)" "not available yet" \
		"Wikimedia Commons wallpapers: see Settings > theme." "Lumia wallpapers and ringtones: see Settings > theme."; do
	check "0007 : « $k » traduit" grep -qF "{ \"$k\"," "$Z/core/ztlang-fr.h"
done
check "os-release : modèle à balises (ztOS 0.4), sans BUILD_ID ; rempli : « ztOS $ZTOS_PRETTY », noyau « $KEXEMPLE »" \
	bash -c 'grep -qx "PRETTY_NAME=\"ztOS @ZTOS_PRETTY@\"" "$1" && ! grep -q "BUILD_ID\|ALPHA-1" "$1" &&
		grep -qx "PRETTY_NAME=\"ztOS $3\"" <<<"$2" && grep -qx "ZTOS_KERNEL=\"$4\"" <<<"$2" && ! grep -q "@ZTOS_" <<<"$2"' \
	_ "$OSREL" "$(ztos_balises "$KEXEMPLE" < "$OSREL")" "$ZTOS_PRETTY" "$KEXEMPLE"
for k in "add a hidden network" "hidden network" "Network name" "Connecting" \
		"%.40s was not found: check its name, and that it is in range" "%.40s did not answer in time: try again" \
		"could not connect to %.40s: no Wi-Fi adapter" "could not connect to %.40s"; do
	check "0007 : « $k » traduit" grep -qF "{ \"$k\"," "$Z/core/ztlang-fr.h"
done
# 0008 (ztOS 0.4, 2026-11-24) : le son
check "0008 : ztSound caché de la liste (NoDisplay=true)" grep -qx 'NoDisplay=true' "$Z/sound/ztsound.desktop"
check "0008 : ztsound.desktop toujours une application (Name, Exec, Type)" \
	bash -c 'grep -qx "Name=Sound" "$1" && grep -qx "Exec=ztsound %u" "$1" && grep -qx "Type=Application" "$1"' _ "$Z/sound/ztsound.desktop"
absent "0008 : Paramètres : plus d'entrée « equalizer + effects »" 'zmc_entry(cr, y, "equalizer + effects"' "$ZS"
absent "0008 : Paramètres ne lance plus ztsound" 'system("ztsound' "$ZS"
check "0008 : ACT_OPEN_SOUND ne fait plus rien" grep -qF 'case ACT_OPEN_SOUND:	/* ztOS 0008: ztsound never launched */' "$ZS"
# shellcheck disable=SC2016 # $1 à $3 sont ceux de bash -c, voulu
check "0008 : « Earpiece Only » suit la sortie par défaut (dans OUTPUTS_SH)" \
	bash -c 'o=$(sed -n "/^#define OUTPUTS_SH/,/^static void outputs_refresh/p" "$1") &&
		grep -qF -- "$2" <<<"$o" && grep -qF -- "$3" <<<"$o"' _ "$Z/ztmetro.c" \
	"\"case \\\"\$d\\\" in zrn-ecouteur) e=on ;; *) e=off ;; esac; \"" \
	"\"amixer -q -c ZrnAboxB1lte cset name='Earpiece Only' \$e >/dev/null 2>&1; \""
check "0008 : le passage à la sortie suivante finit par OUTPUTS_SH" \
	grep -qF 'pactl move-sink-input \"$i\" \"$0\"; done; "' "$Z/ztmetro.c"
for f in ztmetro.c settings/ztsettings.c sound/ztsound.desktop; do
	check "0008 : ligne « Modified for ztOS (Galaxy S10), 2026-11-24 (0008) » ($f)" \
		grep -q 'Modified for ztOS (Galaxy S10), 2026-11-24 (0008)' "$Z/$f"
done
# 0009 (ztOS 0.4, 2026-11-24) : le Store ; les essais à l'exécution sont plus
# bas (test-ztstore-lignes.c, test-ztstore-refus.c, dans la racine arm64)
ZT=$Z/store/ztstore.c ZI=$Z/store/install.c ZF=$Z/core/ztlang-fr.h
check "0009 : une table des lignes par page" grep -qF 'static struct pkg *rows[N_PAGES][ZMC_MAX_HITS];' "$ZT"
check "0009 : render() ne vide que la table de sa page" grep -qF 'n_rows[page] = 0;	/* (0009: only this page'"'"'s rows) */' "$ZT"
absent "0009 : plus de table unique remise à zéro" '	n_rows = 0;' "$ZT"
check "0009 : un appui lit la table de la page affichée" grep -qF 'open_details(rows[zmc.page][arg]);' "$ZT"
check "0009 : systemctl écrit dans un fichier neuf, sans suivre de lien" \
	grep -qF 'open(st.err_path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600)' "$ZI"
check "0009 : sa sortie d'erreur n'est plus jetée" grep -qF 'dup2(err >= 0 ? err : null, 2);' "$ZI"
absent "0009 : plus de « was the password given? » pour tout refus" 'finish(false, "the system said no (was the password given?)")' "$ZI"
check "0009 : le refus va au journal" grep -qF 'syslog(LOG_WARNING, "systemctl start %s: exit %d: %s"' "$ZI"
for k in "the App Store's system service is missing from this system" \
		"not allowed: the password was not given, or it was refused" \
		"the system refused: %s" "the system refused (systemctl exit %d)" \
		"the package lists are out of date: update the phone first" \
		"another install or update is running" "already busy"; do
	check "0009 : « $k » traduit" grep -qF "{ \"$k\"," "$ZF"
done
# point C (décision de x13alx, 2026-11-24) : libellés du Store, page des mises à jour
for k in install update "open (an app)" removed stopped cancelled "find %s"; do
	check "0009 : « $k » traduit" grep -qF "{ \"$k\"," "$ZF"
done
check "0009 : « ouvrir » pour le bouton qui ouvre une appli" grep -qF '{ "open (an app)", "ouvrir" },' "$ZF"
check "0009 : « open » du Wi-Fi inchangé (« ouvert »)" grep -qF '{ "open", "ouvert" },' "$ZF"
check "0009 : taille de téléchargement : « téléchargement »" grep -qF '{ "download (size)", "téléchargement" },' "$ZF"
check "0009 : « download » de Paramètres inchangé (« télécharger »)" grep -qF '{ "download", "télécharger" },' "$ZF"
check "0009 : la page des détails prend sa clé" \
	grep -qF 'zmc_field(cr, y, !zt_lang_english() ? "download (size)" : "download", v);' "$ZT"	# 0045 : toute langue sauf l'anglais
check "0009 : les boutons « open » du Store prennent leur clé (deux ; trois depuis 0090, lecture seule)" \
	test "$(grep -cF 'OPEN_LABEL, ACT_OPEN, 0)' "$ZT")" = 3
absent "0009 : plus de bouton « open » avec la clé du Wi-Fi" '"open", ACT_OPEN' "$ZT"
check "0009 : fin d'une installation : « installé » (une appli), pas l'onglet" \
	grep -qF '!zt_lang_english() ? "installed (one package)" : "installed") : "stopped");' "$ZI"	# 0045
check "0009 : mises à jour du système : « Not available yet. »" grep -qF 'y = note(cr, y, "Not available yet.");' "$ZT"
check "0009 : « Not available yet. » traduit (« Pas encore disponible. »)" grep -qF '{ "Not available yet.", "Pas encore disponible." },' "$ZF"
absent "0009 : plus de bouton « check for updates »" '"check for updates", ACT_CHECK_UPDATES' "$ZT"
absent "0009 : plus de bouton « update all »" '"update all", ACT_UPDATE_ALL' "$ZT"
absent "0009 : ztos-update-check jamais lancé" 'start_unit("ztos-update-check.service")' "$ZT"
absent "0009 : ztos-update-apply jamais lancé" 'start_unit("ztos-update-apply.service")' "$ZT"
# le message de ztstore-helper est bien celui de beyondx, mot pour mot
check "0009 : « the package lists are out of date… » est le texte de ztstore-helper" \
	bash -c 'git -C "$1" show '"$BX_COMMIT"':os/overlay/usr/local/sbin/ztstore-helper | grep -qF "fail \"the package lists are out of date: update the phone first\""' _ "$BX"
# 0010 (ztOS 0.4, 2026-11-24) : l'agent polkit
ZA=$Z/auth/ztos-polkit-agent.c
check "0010 : l'agent écrit au journal (LOG_AUTHPRIV)" grep -qF 'openlog("ztos-polkit-agent",LOG_PID,LOG_AUTHPRIV);' "$ZA"
check "0010 : les erreurs de PAM relayées (show-error)" grep -qF 'g_signal_connect(r->session,"show-error",G_CALLBACK(show_error),r);' "$ZA"
check "0010 : les notes de PAM au journal (show-info)" grep -qF 'g_signal_connect(r->session,"show-info",G_CALLBACK(show_info),r);' "$ZA"
check "0010 : nouvelle session seulement après un mot de passe refusé" \
	grep -qF 'if(!r->gained && r->answered && r->attempts<3)' "$ZA"
check "0010 : « Incorrect password » seulement après un refus" \
	grep -qF 'r->last_wrong?ZT_("Incorrect password. Try again."):ZT_("Enter your password again.")' "$ZA"
# shellcheck disable=SC2016 # $1 est celui de bash -c, voulu
check "0010 : ni le mot de passe ni le cookie dans le journal" \
	bash -c '! grep -E "syslog\(" "$1" | grep -qE "input|cookie"' _ "$ZA"
check "0010 : « Enter your password again. » traduit" grep -qF '{ "Enter your password again.",' "$ZF"
# 0011 (ztOS 0.4, 2026-11-24) : le mot de passe de l'installation ; les essais
# à l'exécution sont plus bas (test-ztstore-mdp.c, test-ztsettings-mdp.c)
ZS=$Z/settings/ztsettings.c
# (0090 : installer, mettre à jour et supprimer réunis en un appel)
check "0011 : le Store vérifie le marqueur avant installer, mettre à jour et supprimer" \
	grep -qF 'if (shown && !pw_must_change() &&' "$ZT"
check "0011 : installer et mettre à jour : AUR selon le paquet ; supprimer : jamais AUR" \
	grep -qF '(inst_start(shown->name, action != ACT_REMOVE && pkg_is_aur(shown), action == ACT_REMOVE) ||' "$ZT"
check "0011 : le Store ouvre Paramètres sur la page mot de passe" \
	grep -qF '#define PW_SETTINGS	"launch /usr/local/bin/ztsettings password"' "$ZT"
check "0011 : un seul appel à inst_start (gardé ; 2 jusqu'à 0090)" test "$(grep -c 'inst_start(' "$ZT")" = 1
check "0011 : Paramètres efface le marqueur après ztos-passwd réussi" grep -qF 'if (unlink(mark) != 0 && errno != ENOENT) {' "$ZS"
check "0011 : même marqueur dans Paramètres, le Store et ztmetro-session" bash -c \
	'grep -qF "%s/.config/ztos/mot-de-passe-a-changer" "$1" && grep -qF "%s/.config/ztos/mot-de-passe-a-changer" "$2" &&
	grep -qxF "marque=\$HOME/.config/ztos/mot-de-passe-a-changer" "$3"' _ "$ZS" "$ZT" \
	"$SRC/devices/samsung-beyond1lte/overlay/usr/local/bin/ztmetro-session"
check "0011 : ztmetro-session lance la même commande que le Store" \
	grep -qF "timeout 2 sh -c 'printf \"launch /usr/local/bin/ztsettings password\n\" > \"\$1\"' _ \"\$runtime/ztmetro.ctl\"" \
	"$SRC/devices/samsung-beyond1lte/overlay/usr/local/bin/ztmetro-session"
for k in "Change your password first (Settings > password)." \
		"This is still the password set at install: change it before using the Store." \
		"password changed, but %.80s could not be removed: %.60s"; do
	check "0011 : « $k » traduit" grep -qF "{ \"$k\"," "$ZF"
done
check "0011 : « Changez d'abord votre mot de passe (Paramètres > mot de passe). »" \
	grep -qF '"Changez d'"'"'abord votre mot de passe (Paramètres > mot de passe)." },' "$ZF"
absent "0011 : aucune règle polkit sur le marqueur (décision de x13alx)" 'mot-de-passe-a-changer' "$Z/auth/ztos-polkit-agent.c"
# 0012 (2026-11-26) : Appareils et services, seulement ce qui existe sur le S10
ZD=$Z/devices/ztdevices.c CF=$SRC/devices/samsung-beyond1lte/overlay/etc/ztoscoresensorframework/components
check "0012 : ligne « Modified for ztOS (Galaxy S10), 2026-11-26 (0012) »" \
	grep -q 'Modified for ztOS (Galaxy S10), 2026-11-26 (0012)' "$ZD"
for u in sshd.service ztos-update-check.timer ztos-pstore-keep.service ztos-panel-selfmask.service \
		zrn-bluetooth.service zrn-bluetooth-addr.service zrn-charge.service ztoscoresensorframework.service \
		ztos-bt-state; do
	absent "0012 : extras[] sans $u" "{ K_[A-Z]*, \"$u\"" "$ZD"
done
absent "0012 : extras[] sans zrn-cpuidle (gardé seulement dans guarded[])" '{ K_SYSTEM, "zrn-cpuidle.service"' "$ZD"
absent "0012 : plus de ztoscirrusaudio (DSP du S9)" 'ztoscirrusaudio' "$ZD"
absent "0012 : plus de voyant de notification (le S10 n'en a pas)" '{ "Notification light",' "$ZD"
check "0012 : Réseau (NetworkManager) dans extras[]" grep -qF '{ K_SYSTEM, "NetworkManager.service", "Networking" },' "$ZD"
check "0012 : Réseau (NetworkManager) dans le components du S10" grep -qx 'unit|NetworkManager.service||Networking' "$CF"
absent "0012 : aucune ligne module dans le components du S10" '^module|' "$CF"
check "0012 : Graphismes (Mali-G76) : panfrost lié à 18500000.gpu, toucher → zgpu-b1lte" bash -c \
	'grep -qF "{ \"Graphics (Mali-G76)\", { ZT_HW_ROOT \"/sys/bus/platform/drivers/panfrost/18500000.gpu\" }, \"no GPU driver\"," "$1" &&
	 grep -qF "\"zgpu-b1lte.service\" }," "$1"' _ "$ZD"
absent "0012 : plus de titre « Graphics (Mali-G72) » (le GPU du S9) dans ztdevices" '"Graphics (Mali-G72)"' "$ZD"
check "0012 : « Graphics (Mali-G76) » traduit" grep -qF '{ "Graphics (Mali-G76)", "Graphismes (Mali-G76)" },' "$ZF"
check "0012 : tactile : s6sy761 lié à 1-0048, toucher → ztouch" \
	grep -qF '{ "Touch screen", { ZT_HW_ROOT "/sys/bus/i2c/drivers/s6sy761/1-0048" }, "no touch driver", "ztouch.service" },' "$ZD"
check "0012 : son : /run/zson-b1lte.charge, toucher → zson-b1lte" \
	grep -qF '{ "Sound", { ZT_HW_ROOT "/run/zson-b1lte.charge" }, "no sound card", "zson-b1lte.service" },' "$ZD"
check "0012 : chargeur : pilote ou zchg_real seulement, toucher → zboot-guards" bash -c \
	'grep -qF "{ \"Charger\", { \"/sys/class/power_supply/max77705-charger\" }," "$1" &&
	 grep -qF "\"charging not driven by ztOS yet\", \"zboot-guards.service\", 0, zchg_real }," "$1"' _ "$ZD"
check "0012 : zchg_real lit /run/zchg.pid puis /proc/<pid>/cmdline, cherche « zchg »" bash -c \
	'grep -qF "fopen(ZT_HW_ROOT \"/run/zchg.pid\", \"r\");" "$1" &&
	 grep -qF "snprintf(path, sizeof(path), ZT_HW_ROOT \"/proc/%ld/cmdline\", pid);" "$1" &&
	 grep -qF "return strstr(cmd, \"zchg\") != NULL;" "$1"' _ "$ZD"
absent "0012 : la présence seule de /run/zchg.pid n'est pas une preuve (pas dans paths)" '"/run/zchg.pid" }' "$ZD"
absent "0012 : pas de kill -0 (ztdevices tourne sous metro)" 'kill(pid' "$ZD"
check "0012 : batterie : toucher → zbatt-pub" grep -qF '"zbatt-pub.service" },	/* ztOS: or zbatt (lot E) */' "$ZD"
absent "0012 : plus de dossier seul de panfrost ni de s6sy761 comme preuve" \
	'"/sys/bus/platform/drivers/panfrost" }\|"/sys/bus/i2c/drivers/s6sy761" }' "$ZD"
# les titres du components du S10 et les deux textes nouveaux : traduits
while IFS='|' read -r k _ _ t; do
	case $k in unit | session) check "0012 : titre « $t » traduit" grep -qF "{ \"$t\"," "$ZF" ;; esac
done < "$CF"
for k in "Speakers at session start" "charging not driven by ztOS yet"; do
	check "0012 : « $k » traduit" grep -qF "{ \"$k\"," "$ZF"
done
# 0013 (2026-11-26, décisions de x13alx) : ztCamera sans source de remplacement,
# plus de vignettes de démonstration ni de DemoLoop
ZK=$Z/camera/ztcamera.c
for m in "test scene" SRC_SCENE SRC_REPLAY "demo:" DemoLoop; do
	check "0013 : plus aucun « $m » dans les sources C (hors demoloop/, absent de l'image)" \
		bash -c '! grep -rqF --include=*.c --include=*.h --exclude-dir=demoloop -- "$1" "$2"' _ "$m" "$Z"
done
check "0013 : « No camera available » → « Aucune caméra disponible »" \
	grep -qF '{ "No camera available", "Aucune caméra disponible" },' "$ZF"
check "0013 : les sources : SRC_NONE, V4L2, RAW ; départ en SRC_NONE" bash -c \
	'grep -qF "enum source_kind { SRC_NONE, SRC_V4L2, SRC_RAW };" "$1" &&
	 grep -qF "} src = { .kind = SRC_NONE, .w = FRAME_W, .h = FRAME_H, .fd = -1 };" "$1"' _ "$ZK"
check "0013 : au démarrage, sans /dev/zrn-cam ni --device : SRC_NONE" \
	grep -qxF '	source_start(device_path ? SRC_V4L2 : access(RAW_DEV, F_OK) == 0 ? SRC_RAW : SRC_NONE);' "$ZK"
check "0013 : SRC_NONE : écran noir, nom « No camera available », jamais dessiné dedans" bash -c \
	'grep -A8 -xF "	case SRC_NONE:" "$1" | grep -qF "ZT_(\"No camera available\")" &&
	 grep -qF "frame_alloc(FRAME_W, FRAME_H);	/* black, and never drawn into */" "$1"' _ "$ZK"
check "0013 : la caméra tombée (RAW arrêté) → SRC_NONE, l'enregistrement s'arrête" bash -c \
	'grep -A2 -F "note(\"camera: %s\", why);" "$1" | grep -qxF "				source_start(SRC_NONE);" &&
	 grep -A4 -xF "	case SRC_NONE:" "$1" | grep -qF "record_stop(\"recording failed\");"' _ "$ZK"
check "0013 : sans caméra, aucune photo ni vidéo écrite" bash -c \
	'grep -qF "return;	/* 0013: no camera, no photo (the shutter is greyed out) */" "$1" &&
	 grep -qF "return;	/* 0013: no camera, no video */" "$1"' _ "$ZK"
check "0013 : sans caméra, molettes, avant/arrière, vidéo, déclencheur sans effet" bash -c \
	'grep -qF "if (live && in_circle(x, y, ctl_cx(i), 32, 20)) {" "$1" &&
	 grep -qF "if ((live || ir_parked) && in_circle(x, y, shutter_cx(), facing_cy(), 26)) {" "$1" &&
	 grep -qF "if (live && in_circle(x, y, shutter_cx(), video_cy(), 26)) {" "$1" &&
	 grep -qF "if (live && in_circle(x, y, shutter_cx(), shutter_cy(), 40)) {" "$1" &&
	 grep -qF "return;	/* 0013: no camera, nothing to turn round */" "$1"' _ "$ZK"
check "0013 : et dessinés grisés (trois groupes, alpha 0,3)" bash -c \
	'[ "$(grep -c "^	grey_end(cr, live" "$1")" = 3 ] && grep -qF "cairo_paint_with_alpha(cr, active ? 1 : 0.3);" "$1"' _ "$ZK"
check "0013 : sans caméra, rien n'arrive et rien n'est redessiné (tick)" bash -c \
	'grep -B1 -A2 -F "/* 0013: with no camera no picture arrives, and nothing is redrawn */" "$1" | grep -qxF "		if (src.kind != SRC_NONE) {"' _ "$ZK"
check "0013 : --render dessine l'écran sans caméra" bash -c \
	'grep -A20 -F "static int render_png(" "$1" | grep -qxF "	source_start(SRC_NONE);"' _ "$ZK"
check "0013 : --render pose les commandes sur leur propre surface, sur la page noire (chrome_draw efface ce qu'il dessine)" bash -c \
	'grep -A40 -F "static int render_png(" "$1" | grep -qxF "	chrome_draw(cc);" &&
	 ! grep -A40 -F "static int render_png(" "$1" | grep -qxF "	chrome_draw(cr);"' _ "$ZK"
absent "0013 : plus d'option --replay, --size, --rate" '"--replay"\|"--size"\|"--rate"' "$ZK"
absent "0013 : plus de scène dans ztCamera (grain, scene_*)" 'grain_make\|scene_frame\|scene_rear\|scene_front' "$ZK"
check "0013 : raw-source.h (SRC_RAW) inchangé" cmp "$T/orig/camera/raw-source.h" "$Z/camera/raw-source.h"
fn_v4l2() { sed -n '/^static bool v4l2_open(const char \*dev) {$/,/^}$/p' "$1"; }
check "0013 : v4l2_open (SRC_V4L2) inchangé" bash -c '[ -n "$1" ] && [ "$1" = "$2" ]' _ \
	"$(fn_v4l2 "$T/orig/camera/ztcamera.c")" "$(fn_v4l2 "$ZK")"
check "0013 : yuyv_frame (V4L2) inchangé" bash -c '[ -n "$1" ] && [ "$1" = "$2" ]' _ \
	"$(sed -n '/^static void yuyv_frame(/,/^}$/p' "$T/orig/camera/ztcamera.c")" \
	"$(sed -n '/^static void yuyv_frame(/,/^}$/p' "$ZK")"
absent "0013 : plus de réglage « Demo tiles on Start »" '"Demo tiles on Start"\|"demo_tiles"\|dev_demo_tiles' "$ZS"
absent "0013 : plus de clé demo_tiles ni de vignettes de remplacement dans le shell" \
	'"demo_tiles"\|server->demo_tiles\|{ TILE_MEDIUM, "teal", "Photos", "photo" }' "$ZM"
absent "0013 : plus d'entrée DemoLoop ni de service ztos-demoloop (Paramètres)" 'ztos-demoloop\.\|ACT_DEV_DEMOLOOP' "$ZS"
absent "0013 : plus de code DemoLoop dans le shell (drapeau, commandes, touche volume bas)" \
	'demoloop_active\|demoloop_volume_down\|"demoloop on"\|demoloop/stop-key.h\|ztos-demoloop\.' "$ZM"
check "0013 : config_save : 28 clés fixes (demo_tiles retirée ; 34 depuis 0045 et 0049), langue en 16, vibrations dès 17" bash -c \
	'grep -qF "enum { N_KEYS = 39 + N_HAPTIC_GROUPS };" "$1" &&
	 grep -qF "snprintf(keys[16].value, 32, \"%s\", zt_lang_code(" "$1" &&
	 grep -qF "keys[17 + g].key = HAPTIC_GROUPS[g].key;" "$1" &&
	 grep -qF "keys[27 + N_HAPTIC_GROUPS].key = \"keyboard_layout\";" "$1"' _ "$ZS"
for f in camera/ztcamera.c camera/test-camera.c ztmetro.c settings/ztsettings.c; do	# (ztlang-uz.h : retiré en 0045)
	check "0013 : ligne « Modified for ztOS (Galaxy S10), 2026-11-26 (0013) » ($f)" \
		grep -q 'Modified for ztOS (Galaxy S10), 2026-11-26 (0013)' "$Z/$f"
done
for k in "No camera available" "no camera" "no other source" "no front/rear selection with this camera" \
		"with no camera the screen stays black, and" "the shutter and the dials are greyed out." \
		"slow motion, ZrnDevTest"; do
	check "0013 : « $k » traduit" grep -qF "{ \"$k\"," "$ZF"
done

# 0014 (2026-12-03, C1 de etude-cadence.md) : glFlush au lieu de glFinish
# avant la bascule, avec « exynos » (bx-decon) et Panfrost seulement
check "0014 : « exynos » repéré dans main, ZTMETRO_FINISH le désactive" bash -c \
	'grep -A1 -F "server.exynos_display = version && version->name && !strcmp(version->name, \"exynos\") &&" "$1" |
	 grep -qxF "			!getenv(\"ZTMETRO_FINISH\");"' _ "$ZM"
check "0014 : « msm » inchangé" grep -qF 'server.implicit_sync = version && version->name && !strcmp(version->name, "msm") &&' "$ZM"
check "0014 : glFlush seulement si GL_RENDERER contient « (Panfrost) » (llvmpipe garde glFinish)" bash -c \
	'sed -n "/^static void renderer_init(/,/^}/p" "$1" | grep -qF "server->implicit_sync = gl && strstr(gl, \"(Panfrost)\");"' _ "$ZM"
check "0014 : render_frame : glFlush sous implicit_sync, sinon glFinish (inchangé)" bash -c \
	'sed -n "/^static void render_frame(/,/^}/p" "$1" | grep -A8 -F "	if (server->implicit_sync) {" |
	 grep -qF "glFinish();	/* the buffer goes to the display as it is: it has to be complete */"' _ "$ZM"
check "0014 : deux glFinish dans ztmetro.c, comme en b05e159 (capture d'écran gardée)" bash -c \
	'[ "$(grep -c "glFinish()" "$1")" = "$(grep -c "glFinish()" "$2")" ] && [ "$(grep -c "glFinish()" "$2")" = 2 ]' _ \
	"$T/orig/ztmetro.c" "$ZM"
check "0014 : ligne « Modified for ztOS (Galaxy S10), 2026-12-03 (0014) » (ztmetro.c)" \
	grep -q 'Modified for ztOS (Galaxy S10), 2026-12-03 (0014)' "$ZM"

# 0015 (2026-12-03, demandes de x13alx, branche ergonomie) : « tout fermer » dans
# le sélecteur ; Contacts > appeler : le numéro reste sur le clavier sans modem
ZH=$Z/phone/ztphone.c
check "0015 : bouton « close all » dessiné dans switcher_open" \
	grep -qF 'draw_text(cr, "close all", FONT_SEMIBOLD, 17, 6, 0, CLOSE_ALL_W - 12, CLOSE_ALL_H, true);' "$ZM"
check "0015 : « close all » → « tout fermer »" grep -qF '{ "close all", "tout fermer" },' "$ZF"
check "0015 : un appui sur le bouton (CLOSE_ALL_HIT) ferme tout" bash -c \
	'grep -qF "p->index = CLOSE_ALL_HIT;" "$1" && grep -qF "} else if (p->index == CLOSE_ALL_HIT) {" "$1" &&
	 grep -A1 -F "} else if (p->index == CLOSE_ALL_HIT) {" "$1" | grep -qF "switcher_close_all(server);"' _ "$ZM"
check "0015 : jeter une carte et tout fermer passent par switcher_kill (même fermeture)" bash -c \
	'[ "$(grep -c "switcher_kill(server, " "$1")" = 2 ] && grep -qF "if (switcher_kill(server, gone)) {" "$1" &&
	 grep -qF "			switcher_kill(server, t);" "$1"' _ "$ZM"
# shellcheck disable=SC2016 # $1, $2 : ceux de bash -c, voulu
check "0015 : switcher_kill ferme comme le geste de b05e159 (arrière-plan, Waydroid, sinon close + SIGTERM)" bash -c \
	'k=$(sed -n "/^static bool switcher_kill(/,/^}/p" "$2") &&
	 for l in "gone->background_hidden = true;" "switcher_forget(server, gone);" \
		"run_detached(\"ztos-android\", \"close\", gone->xdg_toplevel->app_id + 9, NULL);" \
		"wlr_xdg_toplevel_send_close(gone->xdg_toplevel);" "if (pid > 1 && pid != getpid()) {" "kill(pid, SIGTERM);"; do
		grep -qF -- "$l" "$1" && grep -qF -- "$l" <<<"$k" || exit 1
	 done' _ "$T/orig/ztmetro.c" "$ZM"
check "0015 : un appel en cours est gardé (cell_call, ztphone)" \
	grep -qF 'if (server->cell_call && id && !strcmp(id, "ztphone")) {' "$ZM"
check "0015 : la liste des cartes copiée avant de fermer (switcher_forget la déplace)" \
	grep -qF 'memcpy(all, server->cards, (size_t)n * sizeof(all[0]));' "$ZM"
check "0015 : ztphone --call : seuls les caractères composables gardés" \
	grep -qF 'if (number_char(*c)) asked[o++] = *c;' "$ZH"
check "0015 : ztphone --call sans modem : le numéro reste sur le clavier" bash -c \
	'grep -qF "} else if (call_now) {" "$1" && grep -A4 -F "} else if (call_now) {" "$1" | grep -qF "snprintf(digits, sizeof(digits), \"%s\", call_now);"' _ "$ZH"
check "0015 : Contacts appelle toujours « ztphone --call » et écrit toujours « ztmessages NUMÉRO »" bash -c \
	'grep -qF "\"ztphone --call '"'"'%s'"'"'\"" "$1" && grep -qF "\"ztmessages '"'"'%s'"'"'\"" "$1"' _ "$Z/contacts/ztcontacts.c"
for f in ztmetro.c phone/ztphone.c; do
	check "0015 : ligne « Modified for ztOS (Galaxy S10), 2026-12-03 (0015) » ($f)" \
		grep -q 'Modified for ztOS (Galaxy S10), 2026-12-03 (0015)' "$Z/$f"
done
for fn in store/ztstore.c:0009 store/install.c:0009 auth/ztos-polkit-agent.c:0010 settings/ztsettings.c:0011 store/ztstore.c:0011; do
	f=${fn%:*} n=${fn##*:}
	check "$n : ligne « Modified for ztOS (Galaxy S10), 2026-11-24 ($n) » ($f)" \
		grep -q "Modified for ztOS (Galaxy S10), 2026-11-24 ($n)" "$Z/$f"
	a=$(grep -c 'Modified for OmonullOS\|Added for OmonullOS\|SPDX-License-Identifier' "$T/orig/$f" || true)
	b=$(grep -c 'Modified for OmonullOS\|Added for OmonullOS\|SPDX-License-Identifier' "$Z/$f" || true)
	check "$f : en-têtes d'origine gardés ($a)" test "$a" = "$b"
done
# lot 1 (2026-12-03, etude-amont-integration.md) : 0016 (F9, ztOS 13617b7),
# première image d'une application à la taille de son premier configure
ZG=$Z/core/zrnmetrogpu.c
check "0016 : zmg_size déclarée, et appelée par zmg_begin" bash -c \
	'grep -qxF "void zmg_size(int w, int h, int scale);" "$1" &&
	 grep -A3 -F "void zmg_begin(int w, int h, int scale) {" "$2" | grep -qxF "	zmg_size(w, h, scale);"' _ "$Z/core/zrnmetrogpu.h" "$ZG"
check "0016 : surface EGL refaite seulement avant la première image (gpu.swapped, posé par zmg_end)" bash -c \
	'grep -qF "if (!gpu.swapped && gpu.surface != EGL_NO_SURFACE) {" "$1" &&
	 grep -A1 -xF "	gpu.frames++;" "$1" | grep -qxF "	gpu.swapped = true;" &&
	 grep -qF "gpu.surface = eglCreateWindowSurface(gpu.display, gpu.config," "$1"' _ "$ZG"
check "0016 : chaque configure donne sa taille à la fenêtre GLES" bash -c \
	'grep -B1 -A1 -F "zmg_size(width, height, zmc.scale);" "$1" | grep -qxF "		if (zmg_ready()) {"' _ "$Z/core/zrnmetrocore.c"
for f in core/zrnmetrocore.c core/zrnmetrogpu.c; do
	check "0016 : ligne « Modified for ztOS (Galaxy S10), 2026-12-03 (0016) » ($f)" \
		grep -q 'Modified for ztOS (Galaxy S10), 2026-12-03 (0016)' "$Z/$f"
done
# 0017 (F1, F2, ztOS 582c62c) : moins d'images au repos et à la fin d'un mouvement
ZM=$Z/ztmetro.c
check "0017 : shell_in_motion et anim_stop définies une fois chacune" bash -c \
	'[ "$(grep -c "^static bool shell_in_motion(struct zt_server \*server) {" "$1")" = 1 ] &&
	 [ "$(grep -c "^static void anim_stop(struct zt_server \*server, float \*value) {" "$1")" = 1 ]' _ "$ZM"
check "0017 : la tuile d'énergie lit la batterie toutes les 5 s (plus 2 s)" bash -c \
	'grep -qF "now - server->power_ms < 4900" "$1" && ! grep -qF "now - server->power_ms < 1900" "$1"' _ "$ZM"
check "0017 : une rotation de tuile à la fois, 12 s au moins entre deux" bash -c \
	'grep -qxF "#define LIVE_FLIP_GAP_MS	12000" "$1" && grep -qF "if (last_flip && now - last_flip < LIVE_FLIP_GAP_MS) {" "$1"' _ "$ZM"
check "0017 : live_tick ne peint rien pendant un mouvement, avant même la batterie" bash -c \
	'sed -n "/^static void live_tick(/,/^}/p" "$1" | grep -A8 -xF "	if (shell_in_motion(server)) {" | grep -qxF "	power_tick(server, false);"' _ "$ZM"
check "0017 : la face périmée est peinte au repos, la rotation au tic suivant" \
	grep -qF "t->next_flip_ms = now + 900;" "$ZM"
check "0017 : tile_faces : une tuile qui change pendant un mouvement attend le repos" \
	grep -qxF "	bool seen = tile_on_screen(server, t) && !shell_in_motion(server);" "$ZM"
check "0017 : le clignotement de la prise est posé, plus par snap (1 ms)" bash -c \
	'grep -qF "anim_stop(server, &server->st_plug);" "$1" &&
	 ! grep -qF "snap(server, &server->st_plug, server->st_plug > 0.5f ? 0.0f : 1.0f);" "$1"' _ "$ZM"
check "0017 : list_prepare : rien d'avance 250 ms après un mouvement, ni liste cachée en mouvement" bash -c \
	'L=$(sed -n "/^static bool list_prepare(/,/^}/p" "$1")
	 grep -qF "} else if (moved_at && now - moved_at < 250) {" <<<"$L" &&
	 grep -qxF "	if (!in_sight && in_motion) {" <<<"$L" &&
	 grep -qF "if (now_needed || built < ahead) {" <<<"$L"' _ "$ZM"
# 0018 (F6, ztOS fbc5521/582c62c) : pages du shell en mémoire pendant la veille
check "0018 : pin_file_pages définie et appelée une fois, à l'extinction de l'écran" bash -c \
	'[ "$(grep -c "^static void pin_file_pages(void) {" "$1")" = 1 ] && [ "$(grep -c "pin_file_pages();" "$1")" = 1 ] &&
	 sed -n "/^static void screen_set_how(/,/^}/p" "$1" | grep -A1 -F "perf_tell(\"screen off\\n\");" | grep -qF "pin_file_pages();"' _ "$ZM"
check "0018 : bit « présent » de pagemap, MLOCK_ONFAULT, au plus 64 Mio, rien en écriture" bash -c \
	'grep -qF "#define PIN_PRESENT(i)	(vec[i] >> 63 & 1)" "$1" && grep -qF "1 /* MLOCK_ONFAULT */" "$1" &&
	 grep -qxF "#define PIN_MAX	(64UL * 1024 * 1024)" "$1" &&
	 grep -qF "open(\"/proc/self/pagemap\", O_RDONLY | O_CLOEXEC)" "$1"' _ "$ZM"
# 0018 révisé (lot-044, essai E8 de la 0.4.3 : « Cannot allocate memory » à chaque extinction)
check "0018 : plafond min(PIN_MAX, RLIMIT_MEMLOCK − 4 Mio) lu par getrlimit, dernière plage coupée" bash -c \
	'F=$(sed -n "/^static void pin_file_pages(void) {/,/^}/p" "$1")
	 grep -qxF "#define PIN_MARGIN	(4UL * 1024 * 1024)" "$1" &&
	 grep -qF "if (getrlimit(RLIMIT_MEMLOCK, &rl) == 0 && rl.rlim_cur != RLIM_INFINITY) {" <<<"$F" &&
	 grep -qF "else if (rl.rlim_cur - PIN_MARGIN < cap) cap = rl.rlim_cur - PIN_MARGIN;" <<<"$F" &&
	 grep -qF "if (len > cap - locked) len = cap - locked;" <<<"$F" &&
	 grep -qF "syscall(SYS_mlock2, (void *)(a + i * page), len, 1 /* MLOCK_ONFAULT */)" <<<"$F" &&
	 ! grep -qF "locked < PIN_MAX" <<<"$F"' _ "$ZM"
check "0018 : plages du passage précédent déverrouillées d'abord (munlock)" bash -c \
	'F=$(sed -n "/^static void pin_file_pages(void) {/,/^}/p" "$1")
	 a=$(grep -nF "syscall(SYS_munlock, (void *)held[k].a, held[k].len);" <<<"$F" | cut -d: -f1)
	 b=$(grep -nF "FILE *f = fopen(\"/proc/self/maps\", \"r\");" <<<"$F" | cut -d: -f1)
	 [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && grep -qF "held[held_n++].len = len;" <<<"$F"' _ "$ZM"
check "0018 : limite atteinte (ENOMEM, EAGAIN) en information, les autres erreurs en erreur" bash -c \
	'F=$(sed -n "/^static void pin_file_pages(void) {/,/^}/p" "$1")
	 grep -qF "bool limit = err == ENOMEM || err == EAGAIN;" <<<"$F" &&
	 grep -qF "wlr_log(err && !limit ? WLR_ERROR : WLR_INFO," <<<"$F" &&
	 ! grep -qF "wlr_log(err ? WLR_ERROR" <<<"$F"' _ "$ZM"
check "0018 : greetd donne LimitMEMLOCK=64M à la session (couche)" grep -qx 'LimitMEMLOCK=64M' \
	"$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/greetd.service.d/50-zb1lte-memlock.conf"
# 0019 (F3, ztOS 582c62c) : le centre de notifications redessiné seulement quand il change
check "0019 : signatures du panneau et des tuiles, rangée seule, panneau plus tard : une définition chacune" bash -c \
	'for f in "static uint64_t shade_tile_sig(struct zt_server \*server, int i, double w, double h) {" \
		"static void draw_shade_tiles(struct zt_server \*server) {" \
		"static uint64_t shade_panel_sig_gen(struct zt_server \*server, uint64_t gen) {" \
		"static void shade_row_paint(struct zt_server \*server) {" \
		"static int shade_later_fired(void \*data) {" \
		"static bool shade_pulling(struct zt_server \*server) {" \
		"static void shade_notes_changed(struct zt_server \*server) {"; do
		[ "$(grep -c "^$f" "$1")" = 1 ] || exit 1
	 done' _ "$ZM"
check "0019 : draw_status compte ses passages ; la rangée gardée par-dessus le panneau" bash -c \
	'L=$(sed -n "/^static void draw_status(/,/^}/p" "$1")
	 grep -qF "server->status_gen++;" <<<"$L" &&
	 grep -qxF "		server->shade_row = in_shade || server->shade_row;" <<<"$L" &&
	 grep -qF "shade_later_arm(server, 600);" <<<"$L" && grep -qF "server->screen_on &&" <<<"$L"' _ "$ZM"
check "0019 : draw_shade : tuiles par signature ; chemin court à l'écran ; sinon panneau entier et signatures posées" bash -c \
	'L=$(sed -n "/^static void draw_shade(struct zt_server \*server) {/,/^}/p" "$1")
	 grep -qF "server->shade_sig_rest == shade_panel_sig_gen(server, 0)) {" <<<"$L" &&
	 grep -qxF "	server->shade_sig = shade_panel_sig(server);" <<<"$L" &&
	 grep -qxF "	draw_shade_tiles(server);" <<<"$L" &&
	 ! grep -qF "shade_tile_draw(server, tile_cr" <<<"$L"' _ "$ZM"
check "0019 : le tirage ne repeint plus le panneau s'il est à jour" bash -c \
	'grep -A6 -F "server->shade_airplane = server->cell_airplane;" "$1" | grep -qF "if (server->shade_layer.tex && (server->shade_sig == shade_panel_sig(server) ||" &&
	 grep -qF "shade: drawn whole at the pull" "$1"' _ "$ZM"
check "0019 : notifications (note_quiet, note_add_from, clearnotes) par shade_notes_changed, plus de draw_shade direct" bash -c \
	'[ "$(grep -c "^	shade_notes_changed(server);" "$1")" = 2 ] &&
	 grep -qxF "		shade_notes_changed(server);	/* (0019) */" "$1" &&
	 for fn in note_quiet note_add_from; do
		sed -n "/^static void $fn(/,/^}/p" "$1" | grep -qF "draw_shade(" && exit 1
	 done; true' _ "$ZM"
# 0021 (lot 3, S1 de l'amont 582c62c) : verrouillage par code, 6 chiffres
PH=$Z/passcoded/passcode-proto.h PP=$Z/settings/passcodepage.h
check "0021 : PC_PIN_LEN = 6 et pc_pin_ok (chiffres seulement, longueur exacte)" bash -c \
	'grep -qxF "#define PC_PIN_LEN	6" "$1" &&
	 sed -n "/^static inline bool pc_pin_ok(const char \*p)$/,/^}/p" "$1" > "$1.pin" &&
	 grep -qF "if (p[n] < '"'"'0'"'"' || p[n] > '"'"'9'"'"') return false;" "$1.pin" &&
	 grep -qxF "	return n == PC_PIN_LEN;" "$1.pin"; r=$?; rm -f "$1.pin"; exit $r' _ "$PH"
check "0021 : le démon de la couche refuse toute autre longueur (passcode_ok = pc_pin_ok)" bash -c \
	'sed -n "/^static bool passcode_ok(/,/^}/p" "$1" | grep -qF "return pc_pin_ok(p);" &&
	 grep -qF "exactly 6 digits" "$1"' _ "$SRC/devices/samsung-beyond1lte/passcoded/zrn-passcoded.c"
check "0021 : l'outil refuse « alnum » et vérifie le code avant l'envoi" bash -c \
	'grep -qF "!strcmp(argv[i], \"alnum\")" "$1" && [ "$(grep -c "pc_pin_ok(" "$1")" -ge 2 ]' _ \
	"$SRC/devices/samsung-beyond1lte/passcoded/zrn-passcode.c"
check "0021 : lock_open est la seule levée du verrou (locked = false une fois, dans lock_open)" bash -c \
	'[ "$(grep -c "server->locked = false;" "$1")" = 1 ] &&
	 sed -n "/^static void lock_open(struct zt_server \*server) {/,/^}/p" "$1" | grep -qF "server->locked = false;"' _ "$ZM"
check "0021 : le pavé ne monte que sur un état frais (pc_needed), sinon le glissement ouvre" bash -c \
	'grep -qF "if (pc_needed(server) && !retro_on(server)) {" "$1" &&
	 grep -qF "now_ms() - server->pc_status_ms < PC_STALE_MS;" "$1" &&
	 grep -qF "pc_verdict(server, NULL);	/* the daemon went: never trapped */" "$1"' _ "$ZM"
check "0021 : un état autre que « pin, 6 » ouvre au glissement" \
	grep -qF 'if (enabled && (strcmp(kind, "pin") || server->pc_length != PC_PIN_LEN)) {' "$ZM"
check "0021 : six cases, envoi au sixième chiffre (shell)" bash -c \
	'grep -qF "int n = PC_PIN_LEN, typed" "$1" && grep -qF "if ((int)len + 1 == PC_PIN_LEN) {	/* the sixth digit: sent at once */" "$1"' _ "$ZM"
check "0021 : chiffres effacés après l'envoi (explicit_bzero dans pc_submit)" bash -c \
	'sed -n "/^static void pc_submit(/,/^}/p" "$1" | grep -qF "explicit_bzero(server->pc_typed, sizeof(server->pc_typed));"' _ "$ZM"
absent "0021 : pas d'appel d'urgence (pas de modem)" 'emergency"' "$ZM"
absent "0021 : pas de choix « mot de passe » dans Paramètres (ni alnum, ni « new password »)" 'alnum\|"new password"' "$PP"
check "0021 : Paramètres refuse ce qui n'est pas 6 chiffres" grep -qF 'ZT_("exactly 6 digits")' "$PP"
check "0021 : page « passcode » dans la table et dans l'accueil de Paramètres" bash -c \
	'grep -qF "\"passcode\", pc_summary()" "$1" && grep -qF "{ \"passcode-entry\"" "$1"' _ "$ZS"
check "0021 : textes en français (pavé et Paramètres)" bash -c \
	'grep -qF "{ \"enter PIN\", \"entrez le code\" }," "$1" && grep -qF "{ \"wrong PIN\", \"code incorrect\" }," "$1" &&
	 grep -qF "{ \"exactly 6 digits\", \"exactement 6 chiffres\" }," "$1"' _ "$ZF"
# 0022 (lot 4, E2, 2026-12-04) : Paramètres > mode d'énergie
DP=$(sed -n '/^static double draw_perf(cairo_t \*cr) {$/,/^}$/p' "$ZS")
check "0022 : trois choix Économie / Standard / Performance, même action et mêmes messages" bash -c \
	'grep -qF "y = picker(cr, y, \"Power mode\", modes, 3, mode, ACT_PERF_PROFILE);" <<<"$1" &&
	 grep -qF "static const char *names[] = { \"powersave\", \"balanced\", \"performance\" };" "$2" &&
	 grep -qF "pipe_tell(\"/run/zrnperfd.ctl\", command);" "$2"' _ "$DP" "$ZS"
check "0022 : plus de tickle, de cpufreq ni de « Low power, screen off » sur la page" bash -c \
	'! grep -qE "Tickle|tickle|cpufreq|scaling_max_freq|Low power, screen off|ACT_PERF_DEEPSLEEP" <<<"$1"' _ "$DP"
check "0022 : fréquences lues dans /run/zgov-b1lte, « (simulation) » hors mode on" bash -c \
	'grep -qF "fopen(\"/run/zgov-b1lte\", \"r\")" <<<"$1" && grep -qF "strcmp(gov, \"on\") == 0 ? \"Clocks asked for\" : \"Clocks asked for (simulation)\"" <<<"$1"' _ "$DP"
check "0022 : le service nommé zenergie-b1lte" grep -qF '"zenergie-b1lte running" : "zenergie-b1lte is not running"' "$ZS"
check "0022 : entrée du centre « power mode », recherche du shell aussi" bash -c \
	'grep -qF "y = zmc_entry(cr, y, \"power mode\", detail, ACT_OPEN_PAGE, PAGE_PERF);" "$1" &&
	 grep -qF "{ \"perf\", \"power mode\", \"energy saver standard performance battery\" },	/* ztOS (0022) */" "$2"' _ "$ZS" "$ZM"
check "0022 : français Économie, Standard, Performance, Mode d'énergie" bash -c \
	'grep -qxF "{ \"Saver\", \"Économie\" }," "$1" && grep -qxF "{ \"Standard\", \"Standard\" }," "$1" &&
	 grep -qxF "{ \"Performance\", \"Performance\" }," "$1" && grep -qxF "{ \"Power mode\", \"Mode d'"'"'énergie\" }," "$1"' _ "$Z/core/ztlang-fr.h"
check "0022 : ligne « Modified for ztOS (Galaxy S10), 2026-12-04 (0022) »" grep -q 'Modified for ztOS (Galaxy S10), 2026-12-04 (0022)' "$ZS"
# 0023 (lot 4, E5, 2026-12-04) : 30 images/s en Économie, sous bx-decon seulement
OF=$(sed -n '/^static void output_frame(struct wl_listener \*listener, void \*data) {$/,/^}$/p' "$ZM")
check "0023 : output_frame : plafond avant chaque image, heure de l'image notée" bash -c \
	'grep -A5 -F "animating(server, NULL)) {" <<<"$1" | tr -d "\t\n" | grep -qF "if (frame_capped(server)) {return;/* ztOS (0023): Saver, this vblank skipped */}server->cap_last_ms = now_ms();render_frame(server);"' _ "$OF"
check "0023 : seulement en Économie (mode=economie de /run/zenergie-b1lte) et sur le DECON (« exynos »)" bash -c \
	'grep -qF "FILE *f = fopen(\"/run/zenergie-b1lte\", \"r\");" "$1" && grep -qF "strcmp(line, \"mode=economie\\n\") == 0" "$1" &&
	 grep -qF "if (!server->decon_display || !power_saver()) {" "$1" &&
	 grep -qF "server.decon_display = version && version->name && !strcmp(version->name, \"exynos\");" "$1" &&
	 [ "$(grep -c "decon_display = " "$1")" = 1 ]' _ "$ZM"
check "0023 : au moins 34 ms entre deux images (une trame sur deux à 60 Hz), relance par minuterie" bash -c \
	'grep -qxF "#define FRAME_CAP_MS 34" "$1" && grep -qF "wl_event_source_timer_update(server->cap_timer, (int)(FRAME_CAP_MS - since));" "$1" &&
	 grep -qF "wlr_output_schedule_frame(server->output->wlr_output);" "$1"' _ "$ZM"
check "0023 : bx-decon s'annonce bien « exynos » (DRIVER_NAME)" grep -qx '#define DRIVER_NAME "exynos"' "$SRC/kernel/beyond1lte/decon/bx-decon.c"
check "0023 : ligne « Modified for ztOS (Galaxy S10), 2026-12-04 (0023) »" grep -q 'Modified for ztOS (Galaxy S10), 2026-12-04 (0023)' "$ZM"
# 0024 (2026-12-04, marche R6) : le menu marche/arrêt, redémarrages sans sudo
absent "0024 : plus de sudo pour redémarrer" 'sudo -n systemctl reboot' "$ZM"
absent "0024 : plus de « reboot recovery » ni de « reboot » de repli" '"reboot", "recovery"\|reboot recovery 2>\|reboot 2>/dev/null' "$ZM"
check "0024 : aucun --reboot-argument hors commentaire (systemctl l'écrit lui-même, refusé sans root)" \
	bash -c '! grep -v "^[[:space:]]*\(/\*\|\*\)" "$1" | grep -q -- "--reboot-argument"' _ "$ZM"
check "0024 : reboot_to, le mode par logind puis systemctl reboot seulement s'il a été pris" \
	grep -qF '"org.freedesktop.login1.Manager SetRebootParameter s \"$0\" && exec systemctl reboot",' "$ZM"
check "0024 : redémarrages du shell : reboot_to seulement (3 appels avec mode, 1 sans)" bash -c \
	'[ "$(grep -c "reboot_to(\"recovery\");" "$1")" = 2 ] && grep -qxF "		pm_restart(server, NULL);" "$1" &&
	 grep -qxF "		pm_restart(server, \"system\");" "$1" &&
	 grep -qF "pm_restart(server, hit == PMH_RECOVERY ? \"recovery\" : \"download\");" "$1" &&
	 [ "$(grep -c "run_detached(\"systemctl\", \"reboot\", NULL, NULL);" "$1")" = 1 ] &&
	 sed -n "/^static void reboot_to(/,/^}/p" "$1" | grep -qF "run_detached(\"systemctl\", \"reboot\", NULL, NULL);"' _ "$ZM"
check "0024 : recovery et téléchargement demandent un second toucher" bash -c \
	'sed -n "/^static void pm_tap(/,/^}/p" "$1" | grep -A2 -xF "	case PMH_DOWNLOAD:" | grep -qxF "		if (server->pm_confirm == hit) {"' _ "$ZM"
check "0024 : extinction au-delà de la moitié de la course du rideau" \
	grep -qF "server->pm_pull >= 0.5f * (float)pm_travel(server)) {" "$ZM"
check "0024 : extinction toujours par systemctl poweroff" grep -qF 'run_detached("systemctl", "poweroff", NULL, NULL);' "$ZM"
check "0024 : boutons et lignes agissent au lever du doigt, là où il s'est posé" bash -c \
	'grep -A4 -xF "	case ROLE_POWER_BTN:" "$1" | grep -qF "if (hit == pm_hit(server, p->x, p->y)) {"' _ "$ZM"
for k in "slide down to power off" "restart to…" "RESTART TO" "recovery" "download mode (Odin)" \
		"tap again to confirm" "restarting…"; do
	check "0024 : « $k » dans la table française et dessiné" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "\"$1\"" "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$ZM"
done
check "0024 : « slide to power off » n'est plus dessiné (gardé dans la table : clé ouzbèke)" bash -c \
	'! grep -qF "\"slide to power off\"" "$1" && grep -qF "{ \"slide to power off\", " "$2"' _ "$ZM" "$Z/core/ztlang-fr.h"
# 0025 (branche modem-code, 2026-12-04) : un code de service ne part jamais en appel ; *#06# à la frappe
ZPH=$Z/phone/ztphone.c
check "0025 : ligne « Modified for ztOS (Galaxy S10), 2026-12-04 (0025) »" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-04 (0025)' "$ZPH"
check "0025 : code de service = un * ou un # dans le numéro" grep -qF 'return strpbrk(s, "*#") != NULL;' "$ZPH"
check "0025 : toujours deux « call » vers le tube (dial et --call), comme avant" \
	test "$(grep -c 'modem_tell("call %s"' "$ZPH")" = 2
check "0025 : dial refuse un code de service avant le tube" bash -c \
	'sed -n "/^static void dial(/,/^}/p" "$1" | grep -n -e "if (service_code(who))" -e "modem_tell(\"call %s\"" |
	 cut -d: -f2- | tr -d "\t" | head -n1 | grep -qF "if (service_code(who))"' _ "$ZPH"
check "0025 : --call refuse un code de service avant le tube" \
	grep -qF '} else if (call_now && !on_call() && modem_tell("call %s", call_now)) {' "$ZPH"
check "0025 : --call, le code reste sur le clavier" bash -c \
	'grep -A3 -F "if (call_now && service_code(call_now)) {" "$1" | grep -qF "snprintf(digits, sizeof(digits), \"%s\", call_now);"' _ "$ZPH"
check "0025 : *#06# reconnu à la frappe" bash -c \
	'grep -A1 -F "if (!strcmp(digits, \"*#06#\")) {" "$1" | grep -qF "imei_code();"' _ "$ZPH"
# (ligne réécrite par 0026, puis par 0121 : le modem jugé par modem= de l'état
# de zmodemd, « imei » sur le tube ; le fonctionnement : test-appel-imei.sh)
check "0025, 0121 : l'IMEI demandé au démon seulement (« imei » sur le tube), modem en ligne" bash -c \
	'f=$(sed -n "/^static void imei_code(void) {/,/^}/p" "$1") &&
	 grep -qF "	modem_tell(\"imei\");" <<<"$f" && grep -qF "	keypad_note = \"IMEI asked of the modem\";" <<<"$f" &&
	 grep -qF "	if (m != MODEM_ON) {" <<<"$f"' _ "$ZPH"
absent "0025 : aucun chemin d'EFS (/efs, nv_data, by-name) dans ztphone" '/efs\|nv_data\|by-name' "$ZPH"
check "0025 : pendant un appel, * et # restent des DTMF" grep -qF 'modem_tell("dtmf %c", arg);' "$ZPH"
for k in "IMEI asked of the modem" "Modem off: IMEI unavailable" "Service codes are not sent as calls"; do
	check "0025 : « $k » dans la table française et dessiné" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "\"$1\"" "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$ZPH"
done
# 0026 (branche modem-m8, 2026-12-04) : l'IMEI de *#06# affiché, donné par zcell (modem 0004).
# Depuis 0121 (2026-12-13), l'IMEI n'est plus lu dans le fichier de zcell
# ($XDG_RUNTIME_DIR/ztphone-imei) mais dans l'état de zmodemd (imei=,
# imei_sv=) ; le fonctionnement est essayé par test-appel-imei.sh
# (test-modem-b1lte.sh garde la chaîne de zcell, correctifs 0001 à 0120).
check "0026 : ligne « Modified for ztOS (Galaxy S10), 2026-12-04 (0026) »" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-04 (0026)' "$ZPH"
check "0121 : l'IMEI lu dans l'état de zmodemd, sans stdio, plus dans le fichier de zcell" bash -c \
	'grep -qF "int fd = open(MODEM_STATUS, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);" "$1" &&
	 ! grep -v "^ \*" "$1" | grep -qF "ztphone-imei"' _ "$ZPH"
# 0122 et 0123 (branche 053-sms, 2026-12-13) : le brouillon de Messages gardé
# sur le disque, puis le nom « Messages ». Le fonctionnement (écriture,
# relecture, liste, case, effacement, écriture impossible) a été essayé avec
# ztmessages --send-test dans la racine arm64 (journal du 2026-12-13).
ZMS=$Z/messages/ztmessages.c
check "0122 : « gardé » seulement si draft_store a écrit et relu le brouillon" bash -c \
	'grep -qF "if (draft_store(digits, draft)) {" "$1" && grep -qF "return text[0] ? there && !strcmp(seen, flat) : !there;" "$1" &&
	 grep -qF "ok = fsync(fd) == 0 && ok;" "$1"' _ "$ZMS"
check "0122 : brouillon dans la liste, dans la case, effacé après envoi" bash -c \
	'grep -qF "m->state == M_DRAFT ? \"draft: \" : \"you: \"" "$1" && grep -qF "if (draft_find(number, saved, sizeof(saved))) {" "$1" &&
	 grep -qF "draft_store(digits, \"\");	/* sent: its draft, if any, goes */" "$1"' _ "$ZMS"
check "0122 : textes en français" bash -c \
	'grep -qF "{ \"Modem unavailable. Draft not saved.\", \"Modem indisponible. Brouillon non enregistré.\" }," "$1" &&
	 grep -qF "{ \"draft: \", \"brouillon : \" }," "$1"' _ "$Z/core/ztlang-fr.h"
check "0123 : « Messages » (desktop, titre, français), plus de « Messaging » ni de « Messagerie » affichés" bash -c \
	'grep -qx "Name=Messages" "$1/comm/ztmessages.desktop" && grep -qF ".title = \"Messages\"," "$1/messages/ztmessages.c" &&
	 grep -qF "{ \"Messages\", \"Messages\" }," "$1/core/ztlang-fr.h" &&
	 ! grep -q "^{ \"Messaging\"\|^{ \"messaging\"\|, \"Messagerie\"\|Téléphone et Messagerie" "$1/core/ztlang-fr.h" "$1/core/ztlang-de.h" &&
	 grep -qF "notify Messages|" "$1/modemd/ztoscorenetworkingd.c"' _ "$Z"
# 0124 (branche 053-defauts, 0.5.3.1, 2026-12-13) : le texte des personnes et
# du réseau jamais traduit ; le fonctionnement par test-ztmetro-texte-brut.c
check "0124 : zmc_text, zmc_text_line et zmc_text_width traduisent puis passent aux variantes _raw, qui ne traduisent pas" bash -c \
	'grep -qF "return zmc_text_raw(cr, zt_tr(s), font, size, x, y, wrap_width);" "$1" &&
	 grep -qF "zmc_text_line_raw(cr, zt_tr(s), font, size, x, y, width);" "$1" &&
	 grep -qF "return zmc_text_width_raw(zt_tr(s), font, size);" "$1" &&
	 [ "$(grep -c "zt_tr(s)" "$1")" = 3 ]' _ "$Z/core/zrnmetrocore.c"
check "0124 : Messages, bulles, aperçu, case, noms sans traduction" bash -c \
	'grep -qF "zmc_text_raw(cr, m->text, FONT_REGULAR, 15," "$1" && grep -qF "zmc_text_width_raw(m->text, FONT_REGULAR, 15)" "$1" &&
	 grep -qF "zmc_text_line_raw(cr, line, FONT_REGULAR, 14, left, y + 30," "$1" &&
	 grep -qF "zmc_text_raw(cr, text, FONT_REGULAR, BOX_FONT_SIZE, MARGIN + 10," "$1" &&
	 ! grep -qE "zmc_text(_line|_width)?\\((cr, )?(m->text|name)," "$1"' _ "$Z/messages/ztmessages.c"
check "0124 : Téléphone et Contacts, noms et numéros sans traduction" bash -c \
	'! grep -qE "zmc_text(_line)?\\(cr, (c->name|name|name_of\\(|num,|shown,|c->mobile)" "$1" "$2" &&
	 grep -qF "zmc_text_line_raw(cr, name_of(c->number)," "$1" && grep -qF "zmc_text_raw(cr, c->name, FONT_LIGHT, 34," "$2"' _ "$Z/phone/ztphone.c" "$Z/contacts/ztcontacts.c"
# 0125 (branche 053-defauts, 0.5.3.1, 2026-12-13) : « réessayer » renvoie
check "0125 : le toucher d'une bulle non envoyée l'envoie de nouveau (send_draft), la case gardée" bash -c \
	'grep -qF "retrying = true;" "$1" && grep -qF "snprintf(draft, sizeof(draft), \"%s\", kept);" "$1" &&
	 ! grep -qF "back into the box: sending it again is the person" "$1" &&
	 grep -qF "if (!retrying) draft_store(digits, \"\");" "$1" && grep -qF "if (!sent && retrying) {" "$1"' _ "$ZMS"
# 0126 (branche 053-defauts, 0.5.3.1, 2026-12-13) : Bluetooth
check "0126 : plus jamais visible d'office (ni bouton, ni page, ni tuile)" bash -c \
	'! grep -q "discoverable on" "$1" "$2"' _ "$Z/settings/ztsettings.c" "$Z/ztmetro.c"
check "0126, 0503 : plus de file de commandes : Paramètres passe par zbt (btpage.h)" bash -c \
	'! grep -q "bt_pending" "$1" "$2" && grep -qF "#include \"btpage.h\"" "$1" && grep -qF "struct zbt_etat e;" "$2"' _ "$Z/settings/ztsettings.c" "$Z/settings/btpage.h"
check "0126 : état gardé dans ~/.config/ztmetro/bluetooth par Paramètres et par la tuile, relu au début de la session" bash -c \
	'grep -qF "bt_save(on);" "$1" && grep -qF "bt_wanted_save(server->shade_bt);" "$2" &&
	 [ "$(grep -c "%s/.config/ztmetro/bluetooth" "$1")" = 1 ] && [ "$(grep -c "%s/.config/ztmetro/bluetooth" "$2")" = 1 ] &&
	 grep -qF "\$HOME/.config/ztmetro/bluetooth" "$2" && grep -qF "exec bluetoothctl power on" "$2"' _ "$Z/settings/btpage.h" "$Z/ztmetro.c"	# 0503 : dans btpage.h
check "0126, 0503 : l'issue d'un appairage dite (par zbt, plus de @result), en français et en allemand" bash -c \
	'! grep -qF "@result" "$1" "$4" &&
	 for l in "$2" "$3"; do grep -qF "{ \"could not pair with %.60s: %s\", " "$l" && grep -qF "{ \"connected to %.60s\", " "$l" || exit 1; done' \
	_ "$Z/settings/ztsettings.c" "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h" "$Z/settings/btpage.h"
# 0127 (branche 053-defauts, 0.5.3.1, 2026-12-13) : la saisie du PIN s'ouvre d'elle-même
check "0127 : le shell ouvre « ztsettings --sim-pin » quand le statut passe à sim=pin, une fois par demande, écran prêt" bash -c \
	'grep -qF "\"ztpin\" : \"ztsettings --sim-pin\");" "$1" &&
	 grep -qF "if (pin && !server->sim_was_pin) sim_pin_screen(server);" "$1" &&
	 grep -qF "bool pin = !strcmp(server->cell_sim, \"pin\");" "$1"' _ "$Z/ztmetro.c"
# Revu le 2026-12-13 (défaut relevé par x13alx sur la 0.5.3.2) : par-dessus le
# verrouillage, la page n'avait ni clavier, ni retour, ni bords, ni bouton qui
# réponde. Plus jamais par-dessus le verrouillage : une application ordinaire,
# ouverte au déverrouillage ; « later » et le retour toujours là.
check "0127 : jamais par-dessus le verrouillage : sim_pin_screen ne touche pas au mécanisme de l'appel, resté à ztphone seul (3 endroits, comme avant 0127)" bash -c \
	's=$(sed -n "/^static void sim_pin_screen(struct zt_server \*server) {\$/,/^}\$/p" "$1") && [ -n "$s" ] &&
	 ! grep -q "call_over_lock = \|over_lock_app" <<<"$s" && ! grep -q "over_lock_app" "$1" &&
	 [ "$(grep -cE "app_id, \"ztphone\"\)\) \{\$" "$1")" = 3 ]' _ "$Z/ztmetro.c"
check "0127 : demandé verrouillé, la page attend le déverrouillage (lock_open), si la carte demande toujours ; jamais par-dessus un appel" bash -c \
	's=$(sed -n "/^static void sim_pin_screen(struct zt_server \*server) {\$/,/^}\$/p" "$1") &&
	 grep -qF "if (server->call_over_lock) {" <<<"$s" &&
	 grep -qF "if (server->locked) {" <<<"$s" && grep -qF "server->sim_pin_after_unlock = true;" <<<"$s" &&
	 l=$(sed -n "/^static void lock_open(struct zt_server \*server) {\$/,/^}\$/p" "$1") &&
	 grep -qF "if (server->sim_pin_after_unlock && !strcmp(server->cell_sim, \"pin\")) sim_pin_screen(server);" <<<"$l" &&
	 grep -qF "if (!pin) server->sim_pin_after_unlock = false;" "$1"' _ "$Z/ztmetro.c"
check "0127 : une issue toujours là : « later » premier sous le titre, admis en mode PIN ; le retour (geste ou titre) ferme comme lui" bash -c \
	'd=$(sed -n "/^static double draw_sim_pin(cairo_t \*cr) {\$/,/^}\$/p" "$1") &&
	 [ "$(sed -n 3,4p <<<"$d" | grep -c "ACT_SIM_PIN_LATER\|\"later\"")" -ge 1 ] &&
	 grep -qF "double y = zmc_header(cr, \"SIM PIN\");" <<<"$d" &&
	 grep -qF "if (pin_only && action != ACT_SIM_PIN_FIELD && action != ACT_SIM_PIN_SEND && action != ACT_SIM_PIN_LATER) return;" "$1" &&
	 b=$(sed -n "/^static bool back(void) {\$/,/^}\$/p" "$1") && grep -qF "sim_pin_later();" <<<"$b" &&
	 p=$(sed -n "/^static void sim_pin_later(void) {\$/,/^}\$/p" "$1") &&
	 grep -qF "sim_pin_clear();" <<<"$p" && grep -qF "if (pin_only) zmc_quit();" <<<"$p" &&
	 for l in "$2" "$3"; do grep -qF "{ \"later\", " "$l" && grep -qF "{ \"the card stays locked: its PIN can be typed in cellular + SIM\", " "$l" || exit 1; done' \
	_ "$Z/settings/ztsettings.c" "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
check "0127 : Paramètres en mode PIN, sa fenêtre, aucune autre action, fermé quand la carte s'ouvre" bash -c \
	'grep -qF "pin_app.app_id = \"ztsettings-pin\";" "$1" &&
	 grep -qF "if (pin_only && cell.known && strcmp(cell.sim, \"pin\") != 0) {" "$1" &&
	 grep -qF "case PAGE_SIM_PIN: return draw_sim_pin(cr);" "$1" &&
	 grep -qF "if ((zmc.page == PAGE_MOBILE || zmc.page == PAGE_SIM_PIN) && sim_pin_focus) {" "$1"' _ "$Z/settings/ztsettings.c"
check "0127 : le code jamais au journal (ni printf, fprintf, wlr_log, syslog ni perror ne nomme sim_pin_field ; seul le snprintf de la commande du tube)" bash -c \
	'! grep -E "(^|[^n])printf\(.*sim_pin_field|(wlr_log|syslog|perror)\(.*sim_pin_field" "$1" "$2" &&
	 [ "$(grep -c "snprintf(.*sim_pin_field" "$1")" = 1 ] && grep -qF "snprintf(command, sizeof(command), \"pin %s\\n\", sim_pin_field);" "$1"' \
	_ "$Z/settings/ztsettings.c" "$Z/ztmetro.c"
check "0125 : « Modem unavailable. Not sent. » en français et en allemand" bash -c \
	'grep -qF "{ \"Modem unavailable. Not sent.\", \"Modem indisponible. Non envoyé.\" }," "$1" &&
	 grep -qF "{ \"Modem unavailable. Not sent.\", " "$2"' _ "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
# 0130 et 0131 (branche 053-appel-sortant, 2026-12-13) : sons de fin d'appel, compteur des SMS
# 0132 (053-defauts, 0.5.3.3, 2026-12-13) : la fin ordinaire jouait
# Disconnct.wav, trois tons montants (« numéro non attribué », x13alx) ; plus rien
check "0130 et 0132 : « busy » joue Busy.wav, « drop » Calldrop.wav, une fin ordinaire rien (jamais Disconnct.wav)" bash -c \
	'f=$(sed -n "/^static void call_over(/,/^}/p" "$1") &&
	 grep -qF "if (!strcmp(result, \"busy\")) sound_play(\"Busy.wav\", false);" <<<"$f" &&
	 grep -qF "else if (!strcmp(result, \"drop\")) sound_play(\"Calldrop.wav\", false);" <<<"$f" &&
	 [ "$(grep -c "sound_play(" <<<"$f")" = 2 ] && ! grep -q "sound_play(.*Disconnct" "$1"' _ "$ZPH"
check "0131 : le symbole euro et ^ { } [ ] ~ | \\ (table d'extension) en GSM-7, deux septets ; accent grave et tabulation en UTF-16" bash -c \
	'f=$(sed -n "/^static void sms_size(/,/^}/p" "$1") &&
	 grep -qF -- "$2" <<<"$f" && grep -qF -- "$3" <<<"$f" && grep -qF -- "$4" <<<"$f"' _ "$ZMS" \
	'static const char euro[] = "\xe2\x82\xac";' \
	'strchr("^{}[]~|\\\f", *c)) || len == 3 ? 2 : 1)' \
	"if (*c == '\`' || (*c < 0x20 && *c != '\\n' && *c != '\\r' && *c != '\\f')) is_gsm = false;"
check "0131 : sms_size compilé donne, sur 28 textes, ce que zmodemd envoie (test-compteur-sms.py, zmodem_sms.decoupe)" \
	python3 -I "$SRC/scripts/test-compteur-sms.py" "$Z"
check "0026 : regardé à chaque tick tant qu'une réponse est attendue" \
	grep -qF 'if (imei_asked_at) imei_take();	/* ztOS (Galaxy S10) 0026 */' "$ZPH"
check "0026 : oublié à la touche suivante et à l'effacement (trois note_clear, plus de keypad_note = NULL de 0025)" bash -c \
	'[ "$(grep -c "note_clear();	/\* ztOS (Galaxy S10) 0025, 0026 \*/" "$1")" = 3 ] &&
	 ! grep -qF "keypad_note = NULL;	/* ztOS (Galaxy S10) 0025 */" "$1"' _ "$ZPH"
check "0026 : oublié à la sortie (atexit), mémoire effacée (explicit_bzero)" bash -c \
	'grep -qF "atexit(imei_forget);" "$1" && [ "$(grep -c explicit_bzero "$1")" -ge 5 ]' _ "$ZPH"
check "0026 : l'IMEI à la place du numéro, seulement le clavier vide" \
	grep -qF 'const char *shown = digits[0] ? digits : imei_shown;' "$ZPH"
for k in "IMEI, from the modem" "The modem gave no IMEI"; do
	check "0026 : « $k » dans la table française et dessiné" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "\"$1\"" "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$ZPH"
done
# 0027 (branche fonds-ecran, 2026-12-04) : fonds d'accueil et de verrouillage à part ; rideau sur la photo
for f in "$ZM" "$ZS"; do
	check "0027 : ligne « Modified for ztOS (Galaxy S10), 2026-12-04 (0027) » (${f##*/})" \
		grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-04 (0027)' "$f"
	absent "0027 : plus d'Oʻzbekiston/01.jpg par défaut pour le verrouillage (${f##*/})" 'Oʻzbekiston/01.jpg' "$f"
done
check "0027 : shell, le verrouillage suit l'accueil par défaut et sur « same »" bash -c \
	'grep -qxF "	server->lock_wall_same = true;" "$1" &&
	 grep -qF "server->lock_wall_same = strcmp(value, \"same\") == 0;" "$1" &&
	 grep -qF "server->lock_wall_same ? server->start_wall_path : server->lock_wall_path);" "$1"' _ "$ZM"	# (0110 : dans walls_job_fill)
check "0027 : Paramètres, « same » par défaut, lu et écrit" bash -c \
	'grep -qxF "	.lock_same = true," "$1" &&
	 grep -qF "app.lock_same = strcmp(val, \"same\") == 0;" "$1" &&
	 grep -qF "app.lock_same ? \"same\" : app.lock_wall);" "$1"' _ "$ZS"
check "0027 : thème, deux lignes, chacune ouvre son sélecteur" bash -c \
	'grep -qF "zmc_entry(cr, y, \"start background\", detail, ACT_WALL_TARGET, 1);" "$1" &&
	 grep -qF "zmc_entry(cr, y, \"lock screen background\", detail, ACT_WALL_TARGET, 2)" "$1"' _ "$ZS"
absent "0027 : plus de choix « start + lock » dessiné" '"start + lock" *}\|targets\[\] = { "start + lock"' "$ZS"
check "0027 : choisir pour le verrouillage quitte « comme l'accueil », pour l'accueil ne touche pas au verrouillage" bash -c \
	'sed -n "/^static void wall_choose(const char \*path) {/,/^}/p" "$1" | grep -qF "app.lock_same = false;" &&
	 sed -n "/^static void wall_choose(const char \*path) {/,/^}/p" "$1" | grep -A1 -F "} else {" | grep -qF "snprintf(app.start_wall"' _ "$ZS"	# (0111 : ACT_WALL -> wall_choose)
check "0027 : rideau, la photo du verrouillage assombrie, sinon la couleur d'accent" bash -c \
	'sed -n "/^static void draw_pm_curtain(/,/^}/p" "$1" > "$2" &&
	 grep -qF "set_rgb(cr, server->accent);" "$2" && grep -qF "if (server->lock_wall) {" "$2" &&
	 grep -qF "cairo_set_source_surface(cr, server->lock_wall, 0, 0);" "$2" &&
	 grep -qF "PM_WALL_SHADE_TEXT);" "$2"' _ "$ZM" "$T/0027-rideau.c"
check "0027 : photos lues avec SIGCHLD par défaut (glycin attend son chargeur), puis ignoré de nouveau" bash -c \
	'sed -n "/^static void chld_hold(void) {/,/^static GdkPixbuf \*image_read(/p" "$1" > "$2" &&	# (0110 : compté, deux fils)
	 grep -qF "chld_saved = signal(SIGCHLD, SIG_DFL);" "$2" && grep -qF "signal(SIGCHLD, chld_saved);" "$2" &&
	 grep -B1 -A1 -F "GdkPixbuf *src = gdk_pixbuf_new_from_file(path, &error);" "$1" | tr -d "	" | tr "
" " " | grep -qF "chld_hold(); GdkPixbuf *src = gdk_pixbuf_new_from_file(path, &error); chld_release();" &&
	 grep -qF "while (waitpid(-1, NULL, WNOHANG) > 0) {" "$2" &&
	 [ "$(grep -c gdk_pixbuf_new_from_file "$1")" = 1 ]' _ "$ZM" "$T/0027-image.c"
for k in "start background" "lock screen background" "same as start" "lock"; do
	check "0027 : « $k » dans les tables française et allemande, et dessiné" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "{ \"$1\", " "$3" && grep -qF "\"$1\"" "$4"' \
		_ "$k" "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h" "$ZS"
done
# 0030 (2026-12-04, points 27 et 14) : bande, débit, adresse MAC aléatoire par réseau
check "0030 : FREQ demandé dans la liste" grep -qF 'nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY,FREQ device wifi list' "$ZS"
check "0030 : débit et fréquence lus par « iw dev D link »" grep -qF 'iw dev \"$D\" link 2>/dev/null; }' "$ZS"
check "0030 : de iw, seules freq et tx bitrate sont lues" \
	bash -c 'grep -qF "sscanf(t, \"freq: %lf\", &v)" "$1" && grep -qF "sscanf(t, \"tx bitrate: %lf\", &v)" "$1"' _ "$ZS"
check "0030 : MAC aléatoire désactivée par défaut (vide = permanent de l'image)" \
	bash -c 'grep -qx "static bool wifi_net_mac_random;" "$1" && grep -qF "wifi_net_mac_random = !strcmp(v, \"random\") || !strcmp(v, \"stable\") || !strcmp(v, \"stable-ssid\");" "$1"' _ "$ZS"
check "0030 : activée = stable-ssid, désactivée = défaut de l'image" grep -qF 'wifi_net_mac_random ? "stable-ssid" : "'"''"'"' "$ZS"
check "0030 : couche : permanent par défaut pour le Wi-Fi" \
	bash -c 'f=$1/etc/NetworkManager/conf.d/60-zb1lte-mac.conf; grep -qx "match-device=type:wifi" "$f" && grep -qx "wifi.cloned-mac-address=permanent" "$f"' _ "$SRC/devices/samsung-beyond1lte/overlay"
# 0031 (2026-12-04, point 52) : moniteur de ressources, lecture seule
check "0031 : page « monitor » et entrée du hub" \
	bash -c 'grep -qF "{ \"monitor\", PAGE_MONITOR }," "$1" && grep -qF "\"resource monitor\", \"processor, memory, network and storage, live\"" "$1"' _ "$ZS"
check "0031 : relevé chaque seconde, page ouverte seulement" grep -qF 'zmc_every(1000, mon_tick);' "$ZS"
for s in /proc/stat /proc/net/dev /proc/diskstats; do
	check "0031 : $s lu" grep -qF "\"%s$s\", root" "$ZS"
done
check "0031 : rien d'écrit par le moniteur (fopen en lecture seulement ; le seul fopen « w » est bt_save, 0126)" bash -c \
	'[ "$(grep -c "fopen(path, \"[wa]" "$1")" = 0 ] && [ "$(grep -c "fopen(path, \"[wa]" "$2")" = 1 ] &&
	 sed -n "/^static void bt_save(bool on) {$/,/^}$/p" "$2" | grep -qF "FILE *f = fopen(path, \"w\");"' _ "$ZS" "$Z/settings/btpage.h"	# 0503 : bt_save dans btpage.h
for k in "resource monitor" "resources" "measuring…" "received %s, sent %s" "read %s, written %s" "Random MAC address" "Band" "Link speed"; do
	check "0030/0031 : « $k » dans la table française" grep -qF "{ \"$k\", " "$Z/core/ztlang-fr.h"
done
# 0032 (branche bienvenue-bixby, 2026-12-04) : la touche Bixby suit bixby_key ; Paramètres > barre de navigation
for f in "$ZM" "$ZS"; do
	check "0032 : ligne « Modified for ztOS (Galaxy S10), 2026-12-04 (0032) » dans ${f##*/}" \
		grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-04 (0032)' "$f"
done
check "0032 : sans la clé, le centre de notifications (shade), remis à chaque lecture de la config" bash -c \
	'sed -n "/^static void load_config(/,/^}/p" "$1" | grep -n -F -e "sizeof(server->bixby_key), \"%s\", \"shade\");" -e "FILE *f = fopen(path, \"r\");" |
	 cut -d: -f2- | head -n1 | grep -qF "\"shade\");"' _ "$ZM"
check "0032 : bixby_key lu dans la config" grep -qF '} else if (strcmp(key, "bixby_key") == 0) {' "$ZM"
# (depuis 0064, le corps est bixby_do, commun aux trois appuis : un retrait de
# moins, « key: start (%s) » dit lequel, et « none » ne fait rien non plus)
check "0032 : « start » garde le code de beyondx (sélecteur, appli, haut de l'accueil)" bash -c \
	'grep -A9 -xF "	if (!strcmp(what, \"start\")) {" "$1" | tr -d "\t" | tr "\n" " " |
	 grep -qF "wlr_log(WLR_INFO, \"key: start (%s)\", how); if (server->switcher) { switcher_close(server); } else if (server->shown) { show_toplevel(server, NULL); } else { home_reset(server); }"' _ "$ZM"
check "0032 : verrouillé, menu marche/arrêt ouvert ou valeur vide : rien d'autre que « start »" \
	grep -qF '} else if (server->locked || server->pm_open || !what[0] || !strcmp(what, "none")) {' "$ZM"
check "0032 : centre de notifications : remonte s'il est ouvert, rien sur une appli en plein écran" bash -c \
	'sed -n "/^static void bixby_shade(/,/^}/p" "$1" > "$2" &&
	 grep -qF "if (server->shade_open) {" "$2" && grep -qF "if (app_full_now(server)) {" "$2" &&
	 grep -qF "draw_shade(server);" "$2" && grep -qF "shade_set_open(server, true);" "$2"' _ "$ZM" "$T/bixby_shade.c"
check "0032 : une commande, lancée comme une tuile (launch_cmd)" grep -qxF '		launch_cmd(server, what);' "$ZM"
# (0064 : « Rien » et « Ouvrir une application » s'ajoutent aux cinq ; les trois
# appuis ont chacun leur liste, et bixby_keep écrit la ligne de l'appui choisi)
check "0032 : Paramètres propose les mots que le shell lit (shade, start, screenshot) et deux applis" \
	grep -qF 'static const char *const BIXBY_KEYS[N_BIXBY] = { "shade", "start", "screenshot", "foot", "ztfiles", "none", "app:" };' "$ZS"
check "0032 : la liste dans la page barre de navigation, avant le choix boutons/ligne" bash -c \
	'grep -A4 -F "y = bixby_picker(cr, y, \"Bixby button\", 0, ACT_BIXBY);" "$1" | grep -qxF "		if (app.nav_style) {"' _ "$ZS"
check "0032 : bixby_keep écrit la seule clé de l'appui choisi, puis SIGHUP au shell" bash -c \
	'sed -n "/^static void bixby_keep(/,/^}/p" "$1" > "$2" &&
	 [ "$(grep -c "fprintf(out" "$2")" = 1 ] &&
	 grep -qF "fprintf(out, \"%s = %s%s\n\", conf, BIXBY_KEYS[i], i == BIXBY_APP ? app.bixby_app[w] : \"\");" "$2" &&
	 grep -qF "const char *conf = BIXBY_CONF[w];" "$2" && grep -qF "if (strncmp(p, conf, len) == 0 && (p[len] ==" "$2" &&
	 grep -qF "pkill -HUP -x ztmetro" "$2"' _ "$ZS" "$T/bixby_keep.c"
check "0032 : config_save sans bixby_key (28 clés fixes, 31 depuis 0045, 34 depuis 0049)" bash -c \
	'sed -n "/^static void config_save(/,/^}/p" "$1" | grep -qF "enum { N_KEYS = 39 + N_HAPTIC_GROUPS };" &&
	 ! sed -n "/^static void config_save(/,/^}/p" "$1" | grep -q bixby' _ "$ZS"
for k in "Bixby button" "Action centre" "Start" "Screenshot" "Terminal" "Files"; do
	check "0032 : « $k » dans la table française et dessiné" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "\"$1\"" "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$ZS"
done
check "0032 : « Start » n'est qu'une fois dans la table française" test "$(grep -cF '{ "Start", ' "$Z/core/ztlang-fr.h")" = 1
# 0033 (branche systeme-05, 2026-12-06, ztOS 0.5) : le volet d'arrêt tenu 3 s réinitialise les gardes du GPU, du Wi-Fi et du son
check "0033 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0033) » dans ztmetro.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0033)' "$ZM"
check "0033 : « restart to… » inchangé (quatre lignes, pas de ligne pour les gardes)" bash -c \
	'grep -qF "static const char *const rows[4] = { \"system\", \"recovery\", \"download mode (Odin)\", \"cancel\" };" "$1" &&
	 ! grep -q "PMH_GUARDS\|re-enable and restart" "$1"' _ "$ZM"
check "0033 : tenu 3 s, 5 mm de jeu, clignotement par pas de 250 ms" bash -c \
	'grep -qE "^#define PM_HOLD_MS[[:space:]]+3000$" "$1" && grep -qE "^#define PM_HOLD_MM[[:space:]]+5\.0$" "$1" &&
	 grep -qE "^#define PM_FLASH_MS[[:space:]]+250[[:space:]]" "$1"' _ "$ZM"
check "0033 : le jeu converti selon la dalle (phys_width en mm), 160 points par pouce sans elle" bash -c \
	'grep -qF "int mm = server->output ? server->output->wlr_output->phys_width : 0;" "$1" &&
	 grep -qF "double per_mm = mm > 0 && server->width > 0 ? server->width / mm : 160.0 / 25.4;" "$1"' _ "$ZM"
check "0033 : le doigt posé sur le volet lance la minuterie, son déplacement la suit" bash -c \
	'grep -B2 -F "pm_hold_begin(server);	/* 0033" "$1" | grep -qF "p->role = ROLE_POWER;" &&
	 grep -qF "pm_hold_move(server, x - p->x0, y - p->y0);	/* 0033 */" "$1"' _ "$ZM"
check "0033 : minuteries créées (tenue, clignotement)" bash -c \
	'grep -qF "server.pm_hold_timer = wl_event_loop_add_timer(server.loop, pm_hold_fired, &server);" "$1" &&
	 grep -qF "server.pm_flash_timer = wl_event_loop_add_timer(server.loop, pm_flash_fired, &server);" "$1"' _ "$ZM"
check "0033 : clignotement noir plein écran (pas d'extinction de la dalle)" bash -c \
	'grep -A5 -F "if (server->pm_flash == 1 || server->pm_flash == 3) {" "$1" | grep -qF "quad(server, GL_TEXTURE_2D, server->black_tex, m, 1.0f," &&
	 ! sed -n "/^static int pm_hold_fired/,/^}/p;/^static int pm_flash_fired/,/^}/p" "$1" | grep -q "screen_set\|set_screen\|wlr_output_state_set_enabled"' _ "$ZM"
check "0033 : armé, au-delà de la moitié : reprise ; sinon l'arrêt comme avant" bash -c \
	'grep -qF "return server->pm_armed ? PMR_RESET : PMR_OFF;" "$1" &&
	 grep -A1 -F "		case PMR_RESET:" "$1" | grep -qF "pm_reset_restart(server);" &&
	 grep -A1 -F "		case PMR_OFF:" "$1" | grep -qF "pm_power_off(server);"' _ "$ZM"
check "0033 : désarmé quand le menu se ferme ou se rouvre" bash -c \
	'sed -n "/^static void pm_close/,/^}/p" "$1" | grep -qF "server->pm_armed = false;" &&
	 sed -n "/^static void pm_show/,/^}/p" "$1" | grep -qF "server->pm_armed = false;"' _ "$ZM"
check "0033 : la reprise par l'unité root (polkit), le redémarrage seulement si elle réussit" grep -qF \
	'"systemctl start zgardes-reprise-b1lte.service && exec systemctl reboot; "' "$ZM"
check "0033 : refus : « power menu failed » ferme le menu qui attendait" bash -c \
	'grep -A5 -F "} else if (!strcmp(line, \"power menu failed\")) {" "$1" | grep -qF "server->pm_busy = false;" &&
	 grep -A6 -F "} else if (!strcmp(line, \"power menu failed\")) {" "$1" | grep -qF "pm_close(server);"' _ "$ZM"
check "0033 : aucun sudo dans ses lignes ajoutées (hors commentaires « + * »)" bash -c \
	'! grep "^+" "$1" | grep -v "^+++ \|^+ \*\|^+[[:space:]]*/\*" | grep -q sudo' _ "$PATCHES/0033-reprise-des-gardes.patch"
for k in "slide down to reset and restart" "Restart not done" \
		"The GPU, Wi-Fi and sound guards were not let go (zgardes-reprise-b1lte refused): nothing restarted." \
		"Wi-Fi not loaded" "Sound not loaded"; do
	check "0033 : « $k » dans la table française" grep -qF "{ \"$k\", " "$Z/core/ztlang-fr.h"
done
# les textes envoyés par la surcouche (zgardes-b1lte, zgpu-b1lte) : traduits, au plus 47/199 octets
ZGS=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zgardes-b1lte
ZGP=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zgpu-b1lte
for g in zgpu-b1lte zwlan-b1lte zson-b1lte zrepos-b1lte; do
	ti=$(bash -c 'eval "$(sed -n "/^REPRISE=/p;/^titre() {/,/^}/p;/^texte() {/,/^}/p" "$1")"; titre "$2"' _ "$ZGS" "$g")
	tx=$(bash -c 'eval "$(sed -n "/^REPRISE=/p;/^titre() {/,/^}/p;/^texte() {/,/^}/p" "$1")"; texte "$2"' _ "$ZGS" "$g")
	check "0033 : notification de $g (zgardes-b1lte) traduite, titre <= 47 octets, texte <= 199" bash -c \
		'[ -n "$1" ] && [ "$(printf %s "$1" | wc -c)" -le 47 ] && [ "$(printf %s "$2" | wc -c)" -le 199 ] &&
		 grep -qF "{ \"$1\", " "$3" && grep -qF "{ \"$2\", " "$3"' _ "$ti" "$tx" "$Z/core/ztlang-fr.h"
done
tx=$(bash -c 'eval "$(grep -E "^NOTE_SUIVANT=" "$1")"; printf %s "$NOTE_SUIVANT"' _ "$ZGP")
check "0033 : notification de zgpu-b1lte (2e échec de l'interface) traduite" grep -qF "{ \"$tx\", " "$Z/core/ztlang-fr.h"
# 0034 (branche interface-05, 2026-12-06, point 42) : le sélecteur d'applis titré du nom de l'appli
check "0034 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0034) » dans ztmetro.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0034)' "$ZM"
check "0034 : les cartes du sélecteur titrées par card_title_draw (app_label), plus par app_name" bash -c \
	'sed -n "/^static void switcher_open(/,/^}/p" "$1" > "$2" &&
	 grep -qF "card_title_draw(server, &server->card_title[i], server->cards[i], w);" "$2" && ! grep -q "app_name" "$2" &&
	 sed -n "/^static void card_title_draw(/,/^}/p" "$1" | grep -qF "draw_text(cr, app_label(server, app), FONT_SEMILIGHT, 15, 0, 0, w, 24, false);"' \
	_ "$ZM" "$T/switcher_open.c"
check "0034 : app_label : vignette, puis entrée de la liste, puis dernière partie de l'app_id" bash -c \
	'sed -n "/^static const char \*app_label(/,/^}/p" "$1" | tr -d "\t" | tr "\n" " " |
	 grep -qF "tile_of(server, app->launch_command) : -1; if (i >= 0 && server->tiles[i].label[0]) { return server->tiles[i].label; } const struct app_item *item = app_item_of(server, app);"' _ "$ZM"
check "0034 : app_item_of : même commande, paquet Android, .desktop nommé comme l'app_id, programme" bash -c \
	'sed -n "/^static const struct app_item \*app_item_of(/,/^}/p" "$1" > "$2" &&
	 grep -qF "!strcmp(item->command, app->launch_command)) ||" "$2" && grep -qF "(android[0] && !strcmp(item->command, android))) {" "$2" &&
	 grep -qF "!strncasecmp(file, id, n) && !strcmp(file + n, \".desktop\")" "$2" && grep -qF "return by_file ? by_file : by_program;" "$2"' \
	_ "$ZM" "$T/app_item_of.c"
check "0034 : la pastille cherche son entrée comme le sélecteur" bash -c \
	'sed -n "/^static void pill_for(/,/^}/p" "$1" | grep -qF "const struct app_item *item = app_item_of(server, app);"' _ "$ZM"
check "0034 : --render dessine les titres (switcher-titles.png)" grep -qF '"%s/switcher-titles.png", dir);' "$ZM"
# 0035 (branche interface-05, 2026-12-06) : un curseur de volume lâché joue son son
check "0035 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0035) » dans ztsettings.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0035)' "$ZS"
check "0035 : les deux curseurs lâchés appellent volume_preview, repris ils arrêtent le son" bash -c \
	'sed -n "/^static void slide(/,/^}/p" "$1" > "$2" &&
	 grep -qF "volume_preview(true);	/* ztOS 0035" "$2" && grep -qF "volume_preview(false);	/* ztOS 0035" "$2" &&
	 [ "$(grep -cF "ringtone_stop();	/* (ztOS 0035) */" "$2")" = 2 ]' _ "$ZS" "$T/slide.c"
check "0035 : médias : pactl puis pw-play dans le même enfant ; sonnerie à ring_vol ; coupé à 3 s (timeout)" bash -c \
	'sed -n "/^static void volume_preview(/,/^}/p" "$1" > "$2" &&
	 grep -qF "ringtone_preview = fork();" "$2" && grep -qF "pactl set-sink-volume @DEFAULT_SINK@ %d%% 2>/dev/null\", app.media_vol);" "$2" &&
	 grep -qF "snprintf(volume, sizeof(volume), \"%.2f\", app.ring_vol / 100.0);" "$2" &&
	 grep -qF "execlp(\"timeout\", \"timeout\", ZT_PREVIEW_S, \"pw-play\", \"--volume\", volume, path, (char *)NULL);" "$2" &&
	 grep -qxF "#define ZT_PREVIEW_S	\"3\"" "$1"' _ "$ZS" "$T/volume_preview.c"
check "0035 : le son des médias est notify.wav du système" \
	grep -qF '#define ZT_MEDIA_SAMPLE	"/usr/local/share/sounds/ztos/system/notify.wav"' "$ZS"
# 0036 (branche interface-05, 2026-12-06, point 28) : notifications sur des cartes, flèche, toucher qui ouvre l'appli
check "0036 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0036) » dans ztmetro.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0036)' "$ZM"
check "0036 : chaque notification sur sa carte (fond, liseré clair en haut)" bash -c \
	'sed -n "/^static void note_draw(/,/^}/p" "$1" > "$2" &&
	 grep -qF "cairo_rectangle(cr, NOTE_CARD_X, y, card_w, card_h);" "$2" && grep -qF "cairo_rectangle(cr, NOTE_CARD_X, y, card_w, 1);" "$2" &&
	 grep -qF "bool more = note_expandable(server, i);" "$2"' _ "$ZM" "$T/note_draw.c"
check "0036 : notes_layout : hauteur de carte et écart, texte développé aussi large que note_draw" bash -c \
	'sed -n "/^static void notes_layout(/,/^}/p" "$1" > "$2" &&
	 grep -qF "+ 9 + 21 + text_h + 10 + NOTE_CARD_GAP);" "$2" &&
	 grep -qF "server->width - 2 * NOTE_CARD_X - 2 * NOTE_PAD - (NOTE_ARROW_W - NOTE_PAD), false);" "$2"' _ "$ZM" "$T/notes_layout.c"
check "0036 : shade_hit : 40 + n à droite d'une carte qui a sa flèche, 20 + n ailleurs" \
	grep -qF 'return (x >= server->width - NOTE_CARD_X - NOTE_ARROW_W && note_expandable(server, i) ?' "$ZM"
check "0036 : shade_activate : l'appli ouverte (note_item, launch_cmd), sinon développée" bash -c \
	'sed -n "/^static void shade_activate(/,/^}/p" "$1" > "$2" &&
	 grep -qF "const struct app_item *item = note_item(server, server->notes[index - 20].app," "$2" &&
	 grep -qF "launch_cmd(server, item->command);" "$2" && grep -qF "index += 20;" "$2" &&
	 grep -qF "server->notes[index - 40].expanded = !server->notes[index - 40].expanded;" "$2"' _ "$ZM" "$T/shade_activate.c"
check "0036 : note_item : par l'émetteur, puis par le nom (tel quel ou traduit)" bash -c \
	'sed -n "/^static const struct app_item \*note_item(/,/^}/p" "$1" > "$2" &&
	 grep -qF "if (strstr(it->command, launch) ||" "$2" && grep -qF "strcasecmp(zt_tr(it->name), app) == 0)) {" "$2"' _ "$ZM" "$T/note_item.c"
# 0037 (branche interface-05, 2026-12-06) : après une capture, sa carte (où elle est, rogner), l'écran de rognage
check "0037 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0037) » dans ztmetro.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0037)' "$ZM"
check "0037 : shot_write garde l'image (ses pixels avec elle) et la rend au shell par le tube" bash -c \
	'sed -n "/^static void \*shot_write(/,/^}/p" "$1" > "$2" &&
	 grep -qF "cairo_surface_set_user_data(img, &shot_pixels_key, job->rgba, free)" "$2" &&
	 grep -qF "job->img = img;" "$2" && test "$(grep -c "shot_hand_back(job);" "$2")" = 2' _ "$ZM" "$T/shot_write.c"
check "0037 : shot_hand_back : le tube, sinon tout lâché sur place" bash -c \
	'sed -n "/^static void shot_hand_back(/,/^}/p" "$1" > "$2" &&
	 grep -qF "write(job->fd, &job, sizeof(job)) == (ssize_t)sizeof(job)" "$2" &&
	 grep -qF "cairo_surface_destroy(job->img);" "$2" && grep -qF "free(job->rgba);" "$2"' _ "$ZM" "$T/shot_hand_back.c"
check "0037 : le tube fait une fois, sans blocage, suivi par la boucle (shot_done)" \
	grep -qF 'pipe2(server->shot_fd, O_CLOEXEC | O_NONBLOCK) == 0' "$ZM"
check "0037 : shot_done : la carte, ou rien si l'image n'a pas été écrite" bash -c \
	'sed -n "/^static int shot_done(/,/^}/p" "$1" > "$2" &&
	 grep -qF "if (job->ok && job->img) {" "$2" && grep -qF "shot_card_show(server, job->img, job->path, job->cropped);" "$2"' _ "$ZM" "$T/shot_done.c"
check "0037 : une notification discrète garde où est la capture" \
	grep -qF 'note_quiet(server, "", "Screenshots", cropped ? "Cropped screenshot saved" : "Screenshot saved", place);' "$ZM"
check "0037 : écran verrouillé ou éteint : la notification seulement" bash -c \
	'sed -n "/^static void shot_card_show(/,/^}/p" "$1" > "$2" &&
	 grep -qF "if (server->locked || !server->screen_on || server->width == 0) {" "$2"' _ "$ZM" "$T/shot_card_show.c"
check "0037 : la carte se retire au bout de SHOT_CARD_MS (6 s)" bash -c \
	'grep -qF "#define SHOT_CARD_MS	6000" "$1" && grep -qF "server.shot_timer = wl_event_loop_add_timer(server.loop, shot_timer_fired, &server);" "$1"' _ "$ZM"
check "0037 : la partie gardée écrite à côté, <nom>_crop.png (l'originale gardée)" \
	grep -qF 'snprintf(job->path, sizeof(job->path), "%.*s_crop.png", base, server->shot_path);' "$ZM"
check "0037 : pas de capture de l'écran de rognage, ni de la carte dans une capture" bash -c \
	'grep -qF "if (server->shot_pending || !server->screen_on || server->shot_ui == 2) {" "$1" &&
	 sed -n "/^static void shot_draw_gl(/,/^}/p" "$1" | grep -qF "if (server->shot_pending || server->locked) {"' _ "$ZM"
check "0037 : touchers : la carte ou l'écran de rognage avant le reste, rôles ROLE_SHOT et ROLE_CROP" bash -c \
	'grep -qF "if (!server->locked && shot_touch_begin(server, p, x, y)) {" "$1" && grep -qF "shot_touch_move(server, p, x, y);	/* ztOS 0037 */" "$1" &&
	 grep -qF "shot_touch_end(server, p, cancelled);	/* ztOS 0037 */" "$1"' _ "$ZM"
check "0037 : dessinés sous le menu d'alimentation" bash -c \
	'grep -A1 -F "shot_draw_gl(server);	/* ztOS 0037" "$1" | grep -qF "if (server->pm_a > 0.01f && server->pm_layer.tex) {"' _ "$ZM"
for k in 'Screenshot saved", "Capture d'"'"'écran enregistrée' 'Cropped screenshot saved", "Capture rognée enregistrée' \
		'Screenshots", "Captures d'"'"'écran' 'crop", "rogner' 'drag the corners or the edges", "faites glisser les coins ou les bords'; do
	check "0037 : traduit : { \"$k\" }" grep -qF "{ \"$k\" }," "$Z/core/ztlang-fr.h"
done
# 0038 (branche interface-05, 2026-12-06, point 41) : appui long dans la liste, « infos de l'appli »
for f in "$ZM" "$ZS"; do
	check "0038 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0038) » dans ${f#$Z/}" \
		grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0038)' "$f"
done
check "0038 : menu : épingler, infos de l'appli (si un .desktop), désinstaller (si reconnue)" \
	grep -qF 'server->menu_rows = 1 + (server->menu_info_id[0] != 0) + (server->menu_remove_kind != APP_REMOVE_NONE);' "$ZM"
check "0038 : menu : « infos de l'appli » lance « ztsettings app <son .desktop> »" bash -c \
	'grep -qF "snprintf(cmd, sizeof(cmd), \"ztsettings app %s\", server->menu_info_id);" "$1" &&
	 sed -n "/^static void item_info_id(/,/^}/p" "$1" | grep -qF "if (!isalnum((unsigned char)base[i]) && !strchr(\"._+@-\", base[i])) {"' _ "$ZM"
check "0038 : menu : désinstaller sous « infos », toujours en deux touchers" bash -c \
	'grep -qF "} else if (row == menu_uninstall_row(server) && server->menu_remove_kind != APP_REMOVE_NONE) {" "$1" &&
	 grep -qF "return server->menu_info_id[0] ? 2 : 1;" "$1"' _ "$ZM"
check "0038 : Paramètres : « ztsettings app ID » ouvre sa page, le retour en sort" bash -c \
	'grep -qF "if (argc == 3 && strcmp(argv[1], \"app\") == 0) {" "$1" &&
	 grep -qF "if (zmc.page == PAGE_APP_DETAIL && app_direct) return false;" "$1"' _ "$ZS"
check "0038 : rien de l'appli dans le texte du script : ses noms en arguments (sh -c SCRIPT sh ...)" bash -c \
	'grep -qF "argv[n++] = APPINFO_SH;" "$1" && grep -qF "char *argv[] = { \"sh\", \"-c\", APPLOG_SH, \"sh\", prog, NULL };" "$1"' _ "$ZS"
check "0038 : vider le cache : seulement un vrai dossier juste sous ~/.cache, au deuxième toucher" bash -c \
	'grep -qF "for d in \\\"\$@\\\"; do case \$d in \\\"\$HOME\\\"/.cache/?*) [ -d \\\"\$d\\\" ] && [ ! -L \\\"\$d\\\" ] && rm -rf -- \\\"\$d\\\";; esac; done" "$1" &&
	 grep -qF "if (strcmp(appinfo.dirs[i].base, \".cache\") || !app_word_ok(appinfo.dirs[i].name)) continue;" "$1" &&
	 grep -qF "appinfo.confirm = true;	/* asked once, done on the second tap */" "$1"' _ "$ZS"
for k in 'app info", "infos de l'"'"'appli' 'clear cache", "vider le cache' 'permissions", "autorisations' \
		'Installed size", "Taille installée' 'Package", "Paquet'; do
	check "0038 : traduit : { \"$k\" }" grep -qF "{ \"$k\" }," "$Z/core/ztlang-fr.h"
done
# 0039 (branche interface-05, 2026-12-06) : la barre de navigation sous « thème »
check "0039 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0039) » dans ztsettings.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0039)' "$ZS"
absent "0039 : plus d'entrée « navigation bar » sur la page d'accueil de Paramètres" \
	'zmc_entry(cr, y, "navigation bar", "choose the centre icon"' "$ZS"
check "0039 : « navigation bar » dans « thème », avec son style" bash -c \
	'sed -n "/^static double draw_theme(/,/^}/p" "$1" |
	 grep -qF "y = zmc_entry(cr, y, \"navigation bar\", app.nav_style ? \"Line (like iPhone)\" : \"Buttons\","' _ "$ZS"
check "0039 : le retour de la barre de navigation mène à « thème »" bash -c \
	'grep -A1 -F "if (zmc.page == PAGE_NAVIGATION) {" "$1" | grep -qF "zmc_go(PAGE_THEME, -1);	/* ztOS 0039"' _ "$ZS"
# 0040 (branche interface-05, 2026-12-06) : verrouillage des majuscules (maj touchée deux fois)
check "0040 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0040) » dans ztmetro.c" \
	grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-06 (0040)' "$ZM"
check "0040 : la touche maj passe par osk_shift_tap (deux fois en 400 ms : verrouillée)" bash -c \
	'grep -qF "#define OSK_CAPS_TAP_MS	400" "$1" && grep -qF "osk_shift_tap(server, now_ms());	/* ztOS 0040: twice, caps lock */" "$1" &&
	 sed -n "/^static void osk_shift_tap(/,/^}/p" "$1" | grep -qF "} else if (server->osk_shift && now - server->osk_shift_ms <= OSK_CAPS_TAP_MS) {"' _ "$ZM"
check "0040 : après une touche, maj reste sous le verrou (plus de « osk_shift = ... = false » après un caractère)" bash -c \
	'test "$(grep -c "osk_mods_done(server);" "$1")" -ge 4 &&
	 ! sed -n "/^static void osk_activate(/,/^}/p" "$1" | grep -qF "server->osk_shift = server->osk_ctrl = server->osk_alt = false;"' _ "$ZM"
check "0040 : le verrou ne vaut que sur les lettres (ni symboles ni émojis)" \
	grep -qF 'return server->osk_caps && !server->osk_symbols && !server->osk_emoji;' "$ZM"
check "0040 : le clavier rangé lâche le verrou" grep -qF 'server->osk_caps = false;	/* ztOS 0040: put away, caps lock goes */' "$ZM"
check "0040 : le dessin « shift-lock » (flèche pleine, barre dessous) pour le verrou" bash -c \
	'grep -qF "} else if (strcmp(name, \"shift-lock\") == 0) {" "$1" && test "$(grep -c "(server->osk_caps ? \"shift-lock\" : \"shift-on\")" "$1")" = 2' _ "$ZM"
# 0044 (branche interface-05, 2026-12-06) : son et réveil au câble
check "0044 : ligne « Modified for ztOS (Galaxy S10), 2026-12-06 (0044) » dans ztmetro.c et ztos-sounds.c" bash -c \
	'grep -qF "Modified for ztOS (Galaxy S10), 2026-12-06 (0044)" "$1" && grep -qF "Modified for ztOS (Galaxy S10), 2026-12-06 (0044)" "$2"' _ "$ZM" "$Z/sounds/ztos-sounds.c"
# (0049 : l'énumération continue après le son 23 ; 26 sons)
check "0044 : le son 23 des deux côtés (UIS_CHARGER = 23, system/charger.wav, 26 sons depuis 0049)" bash -c \
	'grep -qF "UIS_CHARGER = 23,	/* ztOS 0044" "$1" && grep -qF "#define SOUNDS 26" "$2" && grep -qF " \"system/charger.wav\"," "$2" &&
	 grep -qF "if(!sounds[SOUND_CHARGER].pcm)sounds[SOUND_CHARGER]=sounds[SOUND_PIP];" "$2"' _ "$ZM" "$Z/sounds/ztos-sounds.c"
check "0044 : le câble lu comme la charge (on_charger), au noyau écran éteint aussi, chaque seconde, et par « charger » sur ztmetro.ctl" bash -c \
	'grep -qF "cable_update(server, on_charger(), now_ms());" "$1" && grep -qF "cable_check(server);	/* ztOS 0044: screen off too */" "$1" &&
	 grep -qF "cable_check(server);	/* ztOS 0044: plugged or unplugged, its sound */" "$1" &&
	 grep -qF "} else if (!strcmp(line, \"charger\")) {" "$1"' _ "$ZM"
check "0044 : muet au démarrage, au plus un son par 3 s, au volume des sons (ui_sound), l'écran rallumé verrouillé (screen_set)" bash -c \
	'grep -qF "cable_update(&server, server.charging, now_ms());	/* ztOS 0044: kept, silent */" "$1" &&
	 grep -qF "#define CABLE_GAP_MS	3000" "$1" &&
	 sed -n "/^static enum cable_did cable_update(/,/^}/p" "$1" | grep -qF "ui_sound(server, UIS_CHARGER);" &&
	 sed -n "/^static enum cable_did cable_update(/,/^}/p" "$1" | grep -qF "if (!server->screen_on && !server->prox_dark) {"' _ "$ZM"
# 0045 (branche interface-05, 2026-12-06) : langues, formats de l'heure et de la date, clés du Store
for f in core/ztlang.c core/ztlang.h core/ztlang-fr.h core/ztlang-de.h core/ztlang-gb.h settings/ztsettings.c \
		ztmetro.c comm/comm.h power/ztpower.c store/ztstore.c store/install.c; do
	check "0045 : ligne « 2026-12-06 (0045) » ($f)" grep -qF '2026-12-06 (0045)' "$Z/$f"
done
check "0045 : quatre langues (anglais, Royaume-Uni, français, allemand), nommées dans la leur" bash -c \
	'grep -qF "enum zt_lang { ZT_EN, ZT_GB, ZT_FR, ZT_DE };" "$1" && grep -qF "#define ZT_LANGS 4" "$1" &&
	 grep -qF "return lang == ZT_GB ? \"English (UK)\" : lang == ZT_FR ? \"Français\" :" "$2" &&
	 grep -qF "lang == ZT_DE ? \"Deutsch\" : \"English (US)\";" "$2" &&
	 grep -qF "#include \"ztlang-de.h\"" "$2" && grep -qF "#include \"ztlang-gb.h\"" "$2"' _ "$Z/core/ztlang.h" "$Z/core/ztlang.c"
check "0045 : les formats lus de la config (clock, clock_ampm, date_order), auto sinon" bash -c \
	'grep -qF "clock24 = !strcmp(value, \"24\") ? 1 : !strcmp(value, \"12\") ? 0 : -1;" "$1" &&
	 grep -qF "clock_ampm = !strcmp(value, \"yes\") ? 1 : !strcmp(value, \"no\") ? 0 : -1;" "$1" &&
	 grep -qF "date_order = !strcmp(value, \"dmy\") ? ZT_DMY : !strcmp(value, \"mdy\") ? ZT_MDY :" "$1"' _ "$Z/core/ztlang.c"
check "0045 : Paramètres : format de l'heure, AM et PM (en 12 heures), format de la date, enregistrés" bash -c \
	'grep -qF "static const char *const CLOCK_KEYS[] = { \"auto\", \"24\", \"12\" };" "$1" &&
	 grep -qF "static const char *const DATE_ORDER_KEYS[] = { \"auto\", \"dmy\", \"mdy\", \"ymd\" };" "$1" &&
	 grep -qF "y = picker(cr, y, \"Time format\", clocks, 3, app.clock_mode % 3, ACT_CLOCK_FORMAT);" "$1" &&
	 grep -qF "y = zmc_switch(cr, y, \"Show AM and PM\", !app.ampm_off, ACT_CLOCK_AMPM);" "$1" &&
	 grep -qF "y = picker(cr, y, \"Date format\", dates, 4, app.date_order % 4, ACT_DATE_ORDER);" "$1" &&
	 grep -qF "#define N_DATE 11" "$1" && ! grep -qF "\"Uzbekistan\", \"International\"" "$1"' _ "$ZS"
check "0045 : le shell : heure et date par zt_time et zt_date, clés du Store par note_title_of" bash -c \
	'[ "$(grep -c "zt_time(" "$1")" -ge 3 ] && [ "$(grep -c "zt_date(" "$1")" -ge 1 ] &&
	 grep -qF "static const char *note_title_of(const char *title) {" "$1" &&
	 grep -qF "note_add(server, line + 7, note_title_of(bar + 1), second + 1);	/* ztOS 0045 */" "$1" &&
	 grep -qF "zt_time(" "$2" && grep -qF "zt_time(" "$3"' _ "$ZM" "$Z/comm/comm.h" "$Z/power/ztpower.c"
for k in "Installed" "Removed" "Time format" "Date format" "Show AM and PM" "Automatic (%s)" "24 hours (%s)" "12 hours (%s)" "Day, month, year (%s)" "Month, day, year (%s)" "Year, month, day (%s)"; do
	check "0045 : « $k » dans les tables française et allemande" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "{ \"$1\", " "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
done
# 0046 (branche interface-05, 2026-12-06) : ce qui joue, partout où le shell le montre
check "0046 : ligne « 2026-12-06 (0046) » (ztmetro.c, ztnotifyd.c)" bash -c \
	'grep -qF "2026-12-06 (0046)" "$1" && grep -qF "2026-12-06 (0046)" "$2"' _ "$ZM" "$Z/notifyd/ztnotifyd.c"
check "0046 : les boutons pilotent le lecteur montré (playerctl -p), partout par media_cmd" bash -c \
	'grep -qF "run_detached(\"playerctl\", \"-p\", server->media_player, what[b]);" "$1" &&
	 [ "$(grep -c "run_detached(\"playerctl\"" "$1")" = 2 ] &&
	 grep -qF "media_cmd(server, k);	/* ztOS 0046: the player shown */" "$1" &&
	 grep -qF "media_cmd(data, cmd < 0 ? 0 : cmd > 0 ? 2 : 1);	/* ztOS 0046 */" "$1" &&
	 grep -qF "snprintf(server->media_player, sizeof(server->media_player), \"%s\", server->media ? f[3] : \"\");" "$1"' _ "$ZM"
check "0046 : centre de contrôle : la carte sous les liens, ses boutons (11 à 13), les notifications dessous" bash -c \
	'grep -qF "return b < 0 ? -1 : 11 + b;" "$1" &&
	 grep -qF "server->note_top = links + 30 + (server->media ? SHADE_MEDIA_H : 0);	/* ztOS 0046 */" "$1" &&
	 grep -qF "media_cmd(server, index - 11);" "$1" &&
	 grep -qF "s = s * 31 + (uint64_t)server->media * 2 + (uint64_t)server->media_playing;" "$1"' _ "$ZM"
check "0046 : écran verrouillé : la bande en haut, seulement avec un lecteur ; un toucher la pilote, le verrou reste" bash -c \
	'grep -qF "if (server->media && server->lock_media_layer.tex && !server->pc_pad) {" "$1" &&
	 grep -qF "} else if (!p->moved && !cancelled && p->index >= 200 && p->index <= 202) {" "$1" &&
	 sed -n "/^static void draw_lock_media(/,/^}/p" "$1" | grep -qF "if (!server->media) {"' _ "$ZM"
check "0046 : ztnotifyd --media-once (une lecture par playerctl, sans bus à lui)" \
	grep -qF 'if (argc > 1 && !strcmp(argv[1], "--media-once")) {' "$Z/notifyd/ztnotifyd.c"
check "0046 : packages.txt : playerctl" grep -qx playerctl "$SRC/devices/samsung-beyond1lte/packages.txt"
# 0049 (branche interface-05, 2026-12-06) : le choix des sons (câble, notification, démarrage)
for f in ztmetro.c sounds/ztos-sounds.c settings/ztsettings.c core/ztlang-fr.h core/ztlang-de.h; do
	check "0049 : ligne « 2026-12-06 (0049) » ($f)" grep -qF '2026-12-06 (0049)' "$Z/$f"
done
check "0049 : les sons 24 (démarrage) et 25 (carillon) des deux côtés, 26 sons" bash -c \
	'grep -qF "UIS_BOOT = 24," "$1" && grep -qF "UIS_CHIME = 25 };" "$1" &&
	 grep -qF " \"choix/son03.wav\",	// ztOS 0049" "$2" && grep -qF " \"system/notify.wav\",	// ztOS 0049" "$2" &&
	 grep -qF "#define SOUND_BOOT 24" "$2" && grep -qF "#define SOUND_CHIME 25" "$2"' _ "$ZM" "$Z/sounds/ztos-sounds.c"
check "0049 : ztos-sounds : les trois choix lus de la config, seulement les valeurs de Paramètres, défauts son02, notify.wav, son03" bash -c \
	'f=$1; b=$(sed -n "/^static void load_choices(void) {/,/^}/p" "$f");
	 grep -qF "snprintf(choices_path,sizeof(choices_path),\"%s/.config/ztmetro/config\",home);" "$f" &&
	 grep -qF "choice_value(\"notify_sound\",notify,sizeof(notify));" <<<"$b" &&
	 grep -qF "choice_value(\"cable_sound\",cable,sizeof(cable));" <<<"$b" &&
	 grep -qF "choice_value(\"boot_sound\",boot,sizeof(boot));" <<<"$b" &&
	 grep -qF "load_sound_from(SOUND_CHARGER,!strcmp(cable,\"son04\")?\"choix/son04.wav\":\"choix/son02.wav\");" <<<"$b" &&
	 grep -qF "load_sound_from(SOUND_BOOT,!strcmp(boot,\"son05\")?\"choix/son05.wav\":\"choix/son03.wav\");" <<<"$b" &&
	 grep -qF "if(!sounds[SOUND_NOTIFY].pcm)load_sound(SOUND_NOTIFY);" <<<"$b" &&
	 grep -qF "if(strcmp(boot,\"none\")) {" <<<"$b"' _ "$Z/sounds/ztos-sounds.c"
check "0049 : ztos-sounds : « reload » sur la prise (6 octets), « sounds-ready » sur ztmetro.ctl, flux prêt ou datagramme vide" bash -c \
	'grep -qF "if(received==6 && !memcmp(packet,\"reload\",6)){load_choices();continue;}" "$1" &&
	 grep -qF "if(state==PA_STREAM_READY && s==stream)tell_ready();" "$1" &&
	 grep -qF "if(stream && pa_stream_get_state(stream)==PA_STREAM_READY)tell_ready();" "$1" &&
	 grep -qF "if(write(out,\"sounds-ready\\n\",13)!=13) {}" "$1"' _ "$Z/sounds/ztos-sounds.c"
check "0049 : le shell : son de démarrage au premier « sounds-ready », logo là ou parti depuis 5 s au plus, une fois" bash -c \
	'b=$(sed -n "/^static enum boot_did boot_sound_ready(/,/^}/p" "$1");
	 grep -qF "#define BOOT_SOUND_LATE_MS	5000" "$1" &&
	 grep -qF "boot_sound_ready(server, now_ms());	/* ztOS 0049: ztos-sounds can play */" "$1" &&
	 grep -qF "server->boot_sound_done = true;" <<<"$b" &&
	 grep -qF "if (server->boot_done_ms && now - server->boot_done_ms > BOOT_SOUND_LATE_MS) {" <<<"$b" &&
	 grep -qF "ui_sound(server, UIS_BOOT);" <<<"$b" &&
	 grep -qF "server->boot_sound_off = strcmp(value, \"none\") == 0;	/* ztOS 0049 */" "$1"' _ "$ZM"
check "0049 : le carillon (25, notify.wav) seulement avec « aucun » ; plus d'UIS_NOTIFY à la fin du logo" bash -c \
	'b=$(sed -n "/server->boot_done_ms = now_ms();/,/^	}/p" "$1");
	 grep -qF "if (server->boot_sound_off) {" <<<"$b" && grep -qF "ui_sound(server, UIS_CHIME);" <<<"$b" &&
	 ! grep -qF "UIS_NOTIFY" <<<"$b"' _ "$ZM"
check "0049 : le pavé du code suit « Sons du clavier » (key_sound)" bash -c \
	'sed -n "/^static void pc_touch_down(/,/^}/p" "$1" | grep -qF "if (server->key_sound) {" &&
	 test "$(grep -c "ui_sound(server, UIS_KEY)" "$1")" = 1' _ "$ZM"
check "0049 : Paramètres : son de notification et du câble (sonneries + sons), de démarrage (thème), listes, gardés, aperçu" bash -c \
	'grep -qF "y = picker(cr, y, \"Notification sound\", names, N_CHOICES(NOTIFY_SOUNDS)," "$1" &&
	 grep -qF "y = picker(cr, y, \"Cable sound\", names, N_CHOICES(CABLE_SOUNDS)," "$1" &&
	 sed -n "/^static double draw_sounds(/,/^}/p" "$1" | grep -qF "y = picker(cr, y, \"Boot sound\", names, N_CHOICES(BOOT_SOUNDS)," &&
	 grep -qF "{ \"notify\", \"Default\", \"/usr/local/share/sounds/ztos/system/notify.wav\" }," "$1" &&
	 grep -qF "{ \"none\", \"No sound\", NULL }," "$1" &&
	 grep -qF "keys[33 + N_HAPTIC_GROUPS].key = \"boot_sound\";" "$1" &&
	 grep -qF "enum { N_KEYS = 39 + N_HAPTIC_GROUPS };" "$1" &&
	 sed -n "/^static void sound_choose(/,/^}/p" "$1" | grep -qF "execlp(\"pw-play\", \"pw-play\", \"--volume\", volume, file, (char *)NULL);" &&
	 sed -n "/^static void sound_choose(/,/^}/p" "$1" | grep -qF "sounds_reload();" &&
	 grep -qF "if (sendto(fd, \"reload\", 6, MSG_DONTWAIT, (struct sockaddr *)&addr, sizeof(addr)) != 6) {}" "$1"' _ "$ZS"
for k in "sounds" "Notification sound" "Cable sound" "Boot sound" "Default" "Sound 2" "Sound 3" "Sound 4" "Sound 5" "No sound"; do
	check "0049 : « $k » dans les tables française et allemande" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "{ \"$1\", " "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
done
# 0044, corrigé (2026-12-06, décision de x13alx : un son du système joué en entier) :
# le son 23 hors du groupe des touches, coupé à 150 ms ; ce groupe reste 10 à 22
check "0044 : le son du câble joué en entier : coupés à 150 ms et l'un arrêtant l'autre, 10 à 22 seulement (KEY_TONE)" bash -c \
	'grep -qF "#define KEY_TONE(i) ((i)>=SOUND_DTMF && (i)<SOUND_CHARGER)" "$1" &&
	 grep -qF "if(KEY_TONE(index) && frames>DTMF_FRAMES) {" "$1" &&
	 grep -qF "if(KEY_TONE(sound)) for(int i=0;i<VOICES;i++) if(voices[i].active && KEY_TONE(voices[i].sound)) voices[i].active=false;" "$1" &&
	 [ "$(grep -c ">=SOUND_DTMF" "$1")" = 1 ]' _ "$Z/sounds/ztos-sounds.c"
# 0050 (branche systeme-05, 2026-12-06, ztOS 0.5) : « Charging stopped » de zchg, par zgardes-b1lte
for g in zchg-condition zchg-fin; do
	ti=$(bash -c 'eval "$(sed -n "/^REPRISE=/p;/^titre() {/,/^}/p;/^texte() {/,/^}/p" "$1")"; titre "$2"' _ "$ZGS" "$g")
	tx=$(bash -c 'eval "$(sed -n "/^REPRISE=/p;/^titre() {/,/^}/p;/^texte() {/,/^}/p" "$1")"; texte "$2"' _ "$ZGS" "$g")
	check "0050 : notification $g (zgardes-b1lte) traduite, titre <= 47 octets, texte <= 199" bash -c \
		'[ -n "$1" ] && [ "$(printf %s "$1" | wc -c)" -le 47 ] && [ "$(printf %s "$2" | wc -c)" -le 199 ] &&
		 grep -qF "{ \"$1\", " "$3" && grep -qF "{ \"$2\", " "$3"' _ "$ti" "$tx" "$Z/core/ztlang-fr.h"
done
check "0050 : ses traductions françaises au plus 47 / 199 octets" bash -c \
	'grep -A3 "(0050)" "$1" | grep "^{ " | sed "s/^{ \"[^\"]*\", \"\(.*\)\" },$/\1/" | LC_ALL=C awk "{ if (length(\$0) > (NR == 1 ? 47 : 199)) bad = 1 } END { exit bad }"' _ "$Z/core/ztlang-fr.h"
# 0051 à 0057 (branche interface-051, 2026-12-06, version corrective de la 0.5 : les écarts vus par x13alx)
for f in ztmetro.c settings/ztsettings.c; do
	check "0051 : ligne « 2026-12-06 (0051) » ($f)" grep -qF '2026-12-06 (0051)' "$Z/$f"
done
check "0051 : chaque ligne de la config comptée dans son groupe (photos, tuiles, dessin, le reste)" bash -c \
	'grep -qF "	cfg_note(server, key, value);	/* ztOS 0051 */" "$1" &&
	 grep -qF "	memset(server->cfg_sum, 0, sizeof(server->cfg_sum));	/* ztOS 0051 */" "$1" &&
	 grep -qF "if (!strcmp(key, \"start_wallpaper\") || !strcmp(key, \"lock_wallpaper\")) {" "$1" &&
	 grep -qF "static const char *const tiles[] = { \"columns\", \"accent\", \"language\", \"clock\", \"clock_ampm\", \"date_order\" };" "$1" &&
	 grep -qF "	return CFG_DRAWN;	/* any other key, known or not: drawn again, to be safe */" "$1"' _ "$ZM"
check "0051 : reload : photos, tuiles et dessin refaits seulement si leur groupe a changé" bash -c \
	'f=$(sed -n "/^static int reload(int signal_number, void \*data) {/,/^}/p" "$1") &&
	 grep -qF "bool walls = sum_before[CFG_WALLS] != server->cfg_sum[CFG_WALLS];" <<<"$f" &&
	 grep -qF "bool tiles = sum_before[CFG_TILES] != server->cfg_sum[CFG_TILES] || language || accent != server->accent;" <<<"$f" &&
	 grep -qF "bool drawn = tiles || sum_before[CFG_DRAWN] != server->cfg_sum[CFG_DRAWN];" <<<"$f" &&
	 grep -qF "	if (tiles) {	/* (a new language is one too) */" <<<"$f" &&
	 grep -A1 -F "		if (walls) {" <<<"$f" | grep -qF "			walls_request(server);" &&
	 grep -A1 -F "		if (tiles) {" <<<"$f" | grep -qF "			place_tiles(server);" &&
	 grep -A1 -F "		if (drawn) {" <<<"$f" | grep -qF "			draw_status(server);" &&
	 [ "$(grep -c "walls_request(server);" <<<"$f")" = 1 ] && [ "$(grep -c "load_tiles(server);" <<<"$f")" = 1 ]' _ "$ZM"
	# (0110 : les photos demandées au fil, leur dessin refait à leur arrivée, walls_arrived)
check "0051 : Paramètres : SIGHUP seulement si une ligne lue par le shell a changé (ni notify_sound, ni cable_sound)" bash -c \
	'f=$(sed -n "/^static void config_save(void) {/,/^}/p" "$1") &&
	 grep -qF "	uint64_t before = shell_sum(path);	/* ztOS 0051 */" <<<"$f" &&
	 grep -A1 -F "	if (shell_sum(path) == before) return;" <<<"$f" | grep -qF "pkill -HUP -x ztmetro" &&
	 sed -n "/^static uint64_t shell_sum(const char \*path) {/,/^}/p" "$1" |
		grep -qF "if (!strcmp(key, \"notify_sound\") || !strcmp(key, \"cable_sound\")) continue;"' _ "$ZS"
check "0052 : la liste redessinée tant qu'elle bouge, bornée en images dessinées (plus en temps)" bash -c \
	'! grep -rqF "picker_until" "$1/core" &&
	 grep -qF "	int picker_frames;" "$1/core/zrnmetrocore.h" &&
	 grep -qF "#define PICKER_SPARE_FRAMES	60" "$1/core/zrnmetrocore.c" &&
	 grep -qF "		zmc.picker_frames = done ? 0 : PICKER_SPARE_FRAMES;" "$1/core/zrnmetrocore.c" &&
	 grep -A1 -F "	if (zmc.picker_frames > 0 && !zmc.anim_active) {" "$1/core/zrnmetrocore.c" | grep -qF "zmc.picker_frames--;"' _ "$Z"
check "0053 : le retour des fonds attend la fin du tour de page ; zmc_turn dessine après le changement d'état" bash -c \
	'grep -qF "	if (wall_leave_at && (int32_t)(now - wall_leave_at) >= WALL_LEAVE_MS && !zmc.anim_active) {" "$1/settings/ztsettings.c" &&
	 grep -qF "		if (target != zmc.page) bg_start(target);" "$1/core/zrnmetrocore.c" &&
	 [ "$(grep -c "bg_start(target);" "$1/core/zrnmetrocore.c")" = 1 ]' _ "$Z"
check "0054 : le résumé « Écran » et la liste lisent le même tableau" bash -c \
	'grep -qF "static const char *const TIMEOUT_NAMES[] = { \"30 seconds\", \"1 minute\", \"3 minutes\", \"5 minutes\", \"Never\" };" "$1" &&
	 grep -qF "ZT_(TIMEOUT_NAMES[app.timeout_idx % 5]));	/* ztOS 0054 */" "$1" &&
	 grep -qF "picker(cr, y, \"Screen times out after\", TIMEOUT_NAMES, 5, app.timeout_idx, ACT_TIMEOUT_CYCLE);" "$1" &&
	 ! grep -qF "\"Never\" : \"1 min\"" "$1"' _ "$ZS"
check "0055 : /run/zbatt surveillé (inotify), « online » relit le câble écran éteint aussi ; dossier cherché de nouveau" bash -c \
	'grep -qF "#define ZBATT_DIR	\"/run/zbatt\"" "$1" &&
	 grep -qF "online = online || (event->len && strcmp(event->name, \"online\") == 0);" "$1" &&
	 sed -n "/^static void zbatt_changed(struct zt_server \*server) {/,/^}/p" "$1" | grep -B1 -F "	cable_check(server);" | grep -qF "	}" &&
	 grep -qF "	zbatt_watch(&server);	/* ztOS 0055 */" "$1" &&
	 grep -qF "wl_event_source_timer_update(server->zbatt_timer, ZBATT_RETRY_MS);" "$1" &&
	 grep -qF "cable_check(server);	/* ztOS 0044: screen off too */" "$1"' _ "$ZM"
check "0056 : la notification discrète reprise remonte en tête, à l'heure de la mise à jour" bash -c \
	'f=$(sed -n "/^static void note_quiet(/,/^}/p" "$1") &&
	 grep -qF "	server->notes[i].at = time(NULL);" <<<"$f" &&
	 grep -qF "		memmove(&server->notes[1], &server->notes[0], sizeof(server->notes[0]) * (size_t)i);" <<<"$f" &&
	 [ "$(grep -c "\.at = time(NULL);" <<<"$f")" = 1 ]' _ "$ZM"
check "0057 : ztos-sounds : DTMF fabriquées pour les sons 10 à 21 absents, les fichiers d'abord" bash -c \
	'f=$(sed -n "/^static void load_sounds(void) {/,/^}/p" "$1") &&
	 grep -qF " for(int i=SOUND_DTMF;i<SOUND_DTMF+12;i++)if(!sounds[i].pcm){make_dtmf(i);made+=sounds[i].pcm!=NULL;}" <<<"$f" &&
	 [ "$(grep -n "load_sound(i);" <<<"$f" | cut -d: -f1)" -lt "$(grep -n "make_dtmf(i)" <<<"$f" | cut -d: -f1)" ] &&
	 grep -qF " static const double rows[4]={697,770,852,941}, cols[3]={1209,1336,1477};" "$1" &&
	 grep -qF "  {3,1},{0,0},{0,1},{0,2},{1,0},{1,1},{1,2},{2,0},{2,1},{2,2},{3,0},{3,2}};" "$1" &&
	 grep -qF " if(key<0 || key>11 || sounds[index].pcm)return;" "$1"' _ "$Z/sounds/ztos-sounds.c"
# 0058 à 0060 (branche interface-052, 2026-12-06, version corrective 0.5.1 : points d'interface ouverts)
check "0058 : interrupteur : « Activé », sa zone et la ligne suivante sous la dernière ligne du titre" bash -c \
	'f=$(sed -n "/^double zmc_switch(cairo_t \*cr, double y, const char \*title, bool on, int action) {/,/^}/p" "$1") &&
	 grep -qF "	double h = zmc_text(cr, title, FONT_SEMILIGHT, 21, MARGIN, y, zmc.width - 2 * MARGIN - 64);" <<<"$f" &&
	 grep -qF "		if (h > line_h * 1.5) more = h - line_h;" <<<"$f" &&
	 grep -qF "	zmc_text(cr, on ? \"On\" : \"Off\", FONT_REGULAR, 13, MARGIN, y + 26 + more, 0);" <<<"$f" &&
	 grep -qF "	zmc_add_hit(0, y - 4, zmc.width, 52 + more, action, 0);" <<<"$f" &&
	 grep -qF "	return y + 66 + more;" <<<"$f" &&
	 grep -qF "2026-12-06 (0058)" "$1"' _ "$Z/core/zrnmetrocore.c"
# 0059 et 0060 sont défaits par 0072 et 0071 (liste de x13alx pour la 0.5.2,
# points 2 et 1) : leurs contrôles vérifient l'état d'après
check "0059 → 0072 : écran verrouillé : plus de menu marche/arrêt au glissement vers le bas ; Power tenu seul" bash -c \
	'f=$(sed -n "/^static void touch_end(/,/^}/p" "$1") &&
	 ! grep -qF "p->y0 < server->height / 4.0" <<<"$f" &&
	 ! grep -qF "pm_show(server);" <<<"$f" &&
	 ! grep -qF "power menu: asked from the lock screen" "$1" &&
	 grep -qF "		/* (ztOS 0072: a swipe down no longer brings the power menu; only" <<<"$f" &&
	 grep -qF "2026-12-06 (0059)" "$1" && grep -qF "2026-12-12 (0072)" "$1"' _ "$ZM"
check "0060 → 0071 : plus de « task killer » sous « close all » ; le calque à la taille du bouton" bash -c \
	'! grep -q "TASK_KILLER_H" "$1/ztmetro.c" &&
	 ! grep -qF "draw_text(cr, \"task killer\"" "$1/ztmetro.c" &&
	 grep -qF "		struct zt_buffer *buffer = zt_buffer_create(server, CLOSE_ALL_W, CLOSE_ALL_H, &cr);" "$1/ztmetro.c" &&
	 grep -qF "		zt_buffer_show(server, &server->close_all, buffer, cr, CLOSE_ALL_W, CLOSE_ALL_H);" "$1/ztmetro.c" &&
	 ! grep -qF "task killer" "$1/core/ztlang-fr.h" && ! grep -qF "task killer" "$1/core/ztlang-de.h" &&
	 grep -qF "2026-12-12 (0071)" "$1/ztmetro.c"' _ "$Z"
# 0061 (branche ecran-eteint-051, 2026-12-06, ztOS 0.5.1) : le tactile au repos écran éteint (T1)
check "0061 : touch_rest lance ztactile-b1lte@off|@on par systemctl start, en arrière-plan (run_detached), défini une fois" bash -c \
	'[ "$(grep -c "^static void touch_rest(bool rest) {" "$1")" = 1 ] &&
	 grep -qF "	run_detached(\"systemctl\", \"start\", rest ? \"ztactile-b1lte@off.service\" : \"ztactile-b1lte@on.service\", NULL);" "$1"' _ "$Z/ztmetro.c"
check "0061 : trois appels : @off une fois, @on deux fois" bash -c \
	'[ "$(grep -c "touch_rest(true);" "$1")" = 1 ] && [ "$(grep -c "touch_rest(false);" "$1")" = 2 ]' _ "$Z/ztmetro.c"
check "0061 : @off seulement dans le bloc « !on && !ear » de screen_set_how, après « screen off »" bash -c \
	'sed -n "/^static void screen_set_how(/,/^}/p" "$1" | awk "/if \(!on && !ear\) \{/{b=1} b&&/perf_tell\(\"screen off/{s=1} b&&s&&/touch_rest\(true\);/{ok=1} /^\t}/{b=0} END{exit !ok}"' _ "$Z/ztmetro.c"
check "0061 : @on dans screen_set_how pour tout rallumage, avant le commit de la sortie" bash -c \
	'sed -n "/^static void screen_set_how(/,/^}/p" "$1" | awk "/touch_rest\(false\);/{t=NR} /wlr_output_commit_state/{c=NR} END{exit !(t && c && t<c)}" &&
	 sed -n "/^static void screen_set_how(/,/^}/p" "$1" | grep -B1 "touch_rest(false);" | grep -qx "	if (on) {"' _ "$Z/ztmetro.c"
check "0061 : @on au départ (server_new_output)" bash -c \
	'sed -n "/^static void server_new_output(/,/^}/p" "$1" | grep -qF "touch_rest(false);"' _ "$Z/ztmetro.c"
check "0061 : les deux unités nommées sont celles de la règle polkit" bash -c \
	'for u in ztactile-b1lte@off.service ztactile-b1lte@on.service; do grep -qF "\"$u\"" "$1" && grep -qF "\"$u\"" "$2" || exit 1; done' _ "$Z/ztmetro.c" "$SRC/devices/samsung-beyond1lte/polkit/50-ztactile-b1lte.rules"
# 0062 à 0066 (branche interface-053, 2026-12-06, version corrective 0.5.1 : points ouverts ou « plus tard »)
check "0062 : une page lente (34 ms et plus) : la liste s'ouvre et se ferme d'un coup ; le rendu, l'état final" bash -c \
	'f=$(sed -n "/^double zmc_picker(/,/^}/p" "$1") &&
	 grep -qF "#define PICKER_SLOW_MS	34" "$1" &&
	 grep -A2 -F "	} else if (page_took_ms >= PICKER_SLOW_MS && moving == action) {" <<<"$f" | grep -qxF "		p = open ? 1 : 0;" &&
	 grep -B2 -F "	} else if (page_took_ms >= PICKER_SLOW_MS && moving == action) {" <<<"$f" |
		grep -qF "p = open ? 1 : 0;	/* drawn into a file: no motion, the end state */" &&
	 sed -n "/^static void cache_ensure(int scale) {/,/^}/p" "$1" | grep -qF "page_took_ms = took;	/* ztOS 0062: for the list pickers */" &&
	 grep -qF "2026-12-06 (0062)" "$1"' _ "$Z/core/zrnmetrocore.c"
check "0063, 0075 : lettres accentuées : la table (17 avec « ö », é d'abord), les codes après les émojis, la bande au lieu de la bulle" bash -c \
	'f=$(sed -n "/^static const struct osk_accent { char base; uint32_t lower, upper; } OSK_ACCENTS\[\] = {/,/^};/p" "$1") &&
	 [ "$(grep -o "0x[0-9a-f]*, 0x[0-9a-f]* }" <<<"$f" | wc -l)" = 17 ] &&
	 grep -qF "{ '"'"'o'"'"', 0xf4, 0xd4 }, { '"'"'o'"'"', 0x153, 0x152 }, { '"'"'o'"'"', 0xf6, 0xd6 },	/* ö: ztOS 0075 */" <<<"$f" &&
	 grep -qF "2026-12-12 (0075)" "$1" &&
	 sed -n 2p <<<"$f" | grep -q "^	{ .e., 0xe9, 0xc9 }, { .e., 0xe8, 0xc8 }"' _ "$ZM"
check "0063 : codes des lettres accentuées après les 24 émojis, capitale au niveau 2 de la table du shell" bash -c \
	'grep -qF "#define OSK_ACCENT_CODE0	(KEY_F13 + 24)	/* after the 24 emoji */" "$1" &&
	 grep -qF "                \"key <%s> { type= \\\"TWO_LEVEL\\\", [ U%04X, U%04X ] }; \", name," "$1" &&
	 grep -qF "		draw_accents(server);	/* ztOS 0063 */" "$1" &&
	 grep -qF "2026-12-06 (0063)" "$1"' _ "$ZM"
check "0063 : la bande n'est ni sur le verrouillage ni dans Hyperscan, ni sur les symboles ou les émojis" bash -c \
	'sed -n "/^static int osk_accents_of(/,/^}/p" "$1" |
	 grep -qF "if (index < 0 || index >= server->n_keys || server->auth_active || server->hyper ||"' _ "$ZM"
check "0063 : le lever sur la bande écrit la lettre choisie, pas la touche (osk_activate)" bash -c \
	'grep -A10 -xF "	case ROLE_KEY:" "$1" | tr -d "\t" | tr "\n" " " |
	 grep -qF "if (server->accent_n > 0) { /* ztOS 0063: lifted on the accented letters: the one chosen */ if (!cancelled) { osk_accent_type(server); } } else if (!cancelled && p->index >= 0 && !server->repeated) { osk_activate(server, p->index); }"' _ "$ZM"
check "0064 : trois appuis du bouton Bixby, sans double ni long réglés l'appui agit à l'appui (comme 0032)" bash -c \
	'f=$(sed -n "/^static void bixby_key_event(/,/^}/p" "$1") &&
	 grep -A3 -F "		if (!dbl && !lng) {" <<<"$f" | grep -qF "bixby_do(server, server->bixby_key, \"press\");	/* as before 0064 */" &&
	 grep -qF "#define BIXBY_DOUBLE_MS	300" "$1" && grep -qF "#define BIXBY_LONG_MS	600" "$1" &&
	 grep -qF "		bixby_key_event(server, event->state == WL_KEYBOARD_KEY_STATE_PRESSED);" "$1" &&
	 grep -qF "		\"bixby_double\", \"bixby_long\",	/* ztOS 0064 */" "$1" &&
	 grep -qF "	} else if (!strncmp(what, \"app:\", 4)) {" "$1" &&
	 grep -qF "2026-12-06 (0064)" "$1"' _ "$ZM"
check "0064 : Paramètres : trois listes, « Rien » et « Ouvrir une application », page des applis" bash -c \
	'grep -qF "		y = bixby_picker(cr, y, \"Bixby button, double press\", 1, ACT_BIXBY_DOUBLE);" "$1" &&
	 grep -qF "		y = bixby_picker(cr, y, \"Bixby button, held\", 2, ACT_BIXBY_LONG);" "$1" &&
	 grep -qF "	case PAGE_BIXBY_APP: return draw_bixby_apps(cr);	/* ztOS 0064 */" "$1" &&
	 grep -qF "	app.bixby[1] = app.bixby[2] = BIXBY_NONE;	/* ztOS 0064: without their lines */" "$1" &&
	 grep -qF "2026-12-06 (0064)" "$1"' _ "$ZS"
for k in "Bixby button, double press" "Bixby button, held" "Nothing" "Open an app"; do
	check "0064 : « $k » dans les tables française et allemande" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "{ \"$1\", " "$3" && grep -qF "\"$1\"" "$4"' _ "$k" \
		"$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h" "$ZS"
done
check "0065 : la sonnerie sur sa page (une ligne, puis PAGE_RINGTONES), plus de liste sur place" bash -c \
	'grep -qF "		y = zmc_choice(cr, y, \"Ringtone\", label, ACT_OPEN_RINGTONES);" "$1" &&
	 ! grep -qF "picker(cr, y, \"Ringtone\"" "$1" &&
	 sed -n "/^static double draw_ringtones(/,/^}/p" "$1" | grep -qF "zmc_add_hit(0, y, zmc.width, RINGTONE_ROW_H, ACT_RINGTONE, i);" &&
	 grep -A3 -F "	if (zmc.page == PAGE_RINGTONES) {" "$1" | grep -qF "ringtone_stop();	/* ztOS 0065: the one playing ends with the page */" &&
	 grep -qF "2026-12-06 (0065)" "$1"' _ "$ZS"
check "0066 : une fenêtre plus large que l'écran, au journal, avec son échelle (rien d'autre ne change)" bash -c \
	'f=$(sed -n "/^static void xdg_toplevel_commit(/,/^}/p" "$1") &&
	 grep -qF "if (w > 0 && w != toplevel->logged_w && (w > across || toplevel->logged_w > across)) {" <<<"$f" &&
	 grep -qF "points wide for %d, shown at %.0f %%" <<<"$f" &&
	 grep -qF "2026-12-06 (0066)" "$1"' _ "$ZM"
# 0068 (branche reseau-051, 2026-12-07) : sélection du réseau, contrat provisoire
check "0068, 0069 : le contrat (docs/materiel/contrat-reseau.md) en un bloc (état, fichier des réseaux, trois commandes)" bash -c \
	'grep -qF "#define CELL_NETS \"/run/ztoscorenetworking/networks\"" "$1" &&
	 grep -qF "#define CELL_CMD_SCAN \"plmn scan\\n\"" "$1" && grep -qF "#define CELL_CMD_AUTO \"plmn auto\\n\"" "$1" &&
	 grep -qF "#define CELL_CMD_MANUAL \"plmn manual %s\\n\"" "$1" &&
	 [ "$(grep -c "\"plmn " "$1")" = 3 ] && grep -qF "docs/materiel/contrat-reseau.md" "$1" && ! grep -qF " docs/contrat-reseau.md" "$1"' _ "$ZS"
check "0068 : les commandes ne partent que par cell_tell ; le PLMN renvoyé : 5 ou 6 chiffres" bash -c \
	'[ "$(grep -c "^#define CELL_CMD_" "$1")" = 3 ] && [ "$(grep -c "cell_tell(CELL_CMD_\|, CELL_CMD_MANUAL, cell_asked);" "$1")" = 3 ] && [ "$(grep -c "cell_tell(" "$1")" = 4 ] &&
	 grep -qF "if (k < 4 || digits < 5 || digits > 6 || field[0][digits]) continue;" "$1"' _ "$ZS"
check "0068 : la liste déroulante seulement si l'état dit « selection= » ; « Manuelle » ne demande rien au modem" bash -c \
	'f=$(sed -n "/^static double draw_cell_selection(/,/^}/p" "$1") && grep -qF "if (!cell.selection[0]) {" <<<"$f" &&
	 a=$(sed -n "/^\tcase ACT_CELL_SELECT:$/,/^\t\tbreak;$/p" "$1" | sed -n "/if (arg == 1) {/,/^\t\t}$/p") &&
	 grep -qF "cell_manual_open = true;" <<<"$a" && grep -qF "break;" <<<"$a" && ! grep -qF "cell_tell" <<<"$a"' _ "$ZS"
check "0068, 0069 : attente visible (secondes, barre, « quelques minutes », abandon à 240 s), redessinée quatre fois par seconde" bash -c \
	'grep -qF "ZT_(\"Searching for networks… %d s\")" "$1" && grep -qF "\"This can take a few minutes.\"" "$1" &&
	 ! grep -qF "up to a minute." "$1" && grep -q "^#define CELL_SCAN_PATIENCE 240000	" "$1" &&
	 grep -qF "int ms = zmc.page == PAGE_MOBILE && (cell_scan == CELL_SCAN_RUNNING || cell_data_wish >= 0) ? 250 : 3000;" "$1"' _ "$ZS"
# (0114, 2026-12-12 : ACT_SERIAL_CONSOLE vient après elles ; 0501, 2026-12-14 :
# quatre actions des sons après lui, et leur commentaire ; leurs
# numéros ne bougent pas, d'où une ligne de plus lue)
check "0068 : les actions à la fin de l'énumération (les autres numéros ne bougent pas)" bash -c \
	'grep -A18 -F "ACT_QUICK_LAST = ACT_QUICK_SLOT + 7," "$1" | tr -d "\n" |
	 grep -q "ACT_CELL_SELECT,.*ACT_CELL_SCAN,.*ACT_CELL_NET,.*ACT_SERIAL_CONSOLE,.*};"' _ "$ZS"
check "0068 : les quatorze textes dans les tables française et allemande" bash -c \
	'for t in "$1/core/ztlang-fr.h" "$1/core/ztlang-de.h"; do
		[ "$(sed -n "/2026-12-07 (0068)/,/2026-12-07 (0069)/p" "$t" | grep -c "^{ \"")" = 14 ] || exit 1; done;
	 grep -qF "{ \"Network selection\", \"Sélection du réseau\" }," "$1/core/ztlang-fr.h" &&
	 grep -qF "{ \"search for networks\", \"rechercher les réseaux\" }," "$1/core/ztlang-fr.h"' _ "$Z"
# 0069 (branche reseau-051, 2026-12-07) : curseur des données, point d'accès vide, « quelques minutes »
check "0069 : le curseur des données bouge au toucher (« Activation… »), l'état relu ne le ramène pas pendant 15 s au plus" bash -c \
	'a=$(sed -n "/^\tcase ACT_MOBILE_DATA:$/,/^\t\tbreak;$/p" "$1") && grep -qF "cell_data_wish = app.mobile_data;" <<<"$a" &&
	 grep -qF "cell_pace();" <<<"$a" &&
	 l=$(sed -n "/^static void cell_load(void) {$/,/^}/p" "$1") &&
	 grep -qF "if (cell.data_on == (cell_data_wish == 1) || zmc_now_ms() - cell_data_since > CELL_DATA_GRACE) {" <<<"$l" &&
	 grep -qF "cell.data_on = cell_data_wish == 1;" <<<"$l" && grep -q "^#define CELL_DATA_GRACE 15000	" "$1" &&
	 grep -qF "cell_data_wish == 1 ? \"Turning on…\" : cell_data_wish == 0 ? \"Turning off…\" :" "$1" &&
	 grep -qF "{ \"Turning on…\", \"Activation…\" }," "$2" && grep -qF "{ \"Turning off…\", \"Désactivation…\" }," "$2"' _ "$ZS" "$Z/core/ztlang-fr.h"
check "0069 : point d'accès vide tant que rien n'est écrit (plus de « dialogbb » par défaut), relu en arrivant sur la page" bash -c \
	'grep -qF "static char apn_field[3][102] = { \"\", \"\", \"\" };" "$1" && ! grep -qF "{ \"dialogbb\"" "$1" &&
	 sed -n "/^static void arrived(int page) {$/,/^}/p" "$1" | grep -A3 -F "if (page == PAGE_MOBILE) {" | grep -qF "apn_load();"' _ "$ZS"
# 0070 (branche reseau-051, 2026-12-07) : barre d'état (type de réseau, balayage, pas de carte, refusé), tuile des données
check "0070 : les barres ne balaient qu'en recherche (ni sans carte, ni refusé) ; jamais de minuteur sous --render" bash -c \
	'f=$(sed -n "/^static bool cell_searching(/,/^}/p" "$1") && grep -qF "!cell_no_sim(server) && !cell_denied(server);" <<<"$f" &&
	 grep -qF "if (!server->signal_sweep_armed && server->signal_sweep_timer && server->screen_on && cell_searching(server)) {" "$1"' _ "$ZM"
check "0070 : type de réseau au-dessus des barres (2G, 3G, H+, 4G d'après l'état), plus à côté" bash -c \
	'f=$(sed -n "/^static const char \*cell_tech_label(/,/^}/p" "$1") &&
	 for t in "\"2G\"" "\"3G\"" "\"H+\"" "\"4G\""; do grep -qF "return $t;" <<<"$f" || exit 1; done;
	 grep -qF "cell_tech_label(server->cell_tech));" "$1" &&
	 r=$(sed -n "/^static void status_row(/,/^}/p" "$1") &&
	 grep -qF "draw_text(cr, server->st_tech_text, FONT_SEMIBOLD, mark, x, top - mark * 0.3, 0, 0, false);" <<<"$r" &&
	 ! grep -qF "(tw + 3) * server->st_tech" <<<"$r" && grep -qF "draw_data_arrow(cr, x, top, arrow);" <<<"$r"' _ "$ZM"
check "0070 : marques distinctes : croix sans carte, point d'exclamation si refusé (dessinés), « Refused by the network » au détail" bash -c \
	'r=$(sed -n "/^static void status_row(/,/^}/p" "$1") && grep -qF "if (cell_no_sim(server)) {" <<<"$r" &&
	 grep -qF "} else if (cell_denied(server)) {" <<<"$r" && ! grep -qF "\"!\"" <<<"$r" &&
	 grep -qF "cell_denied(server) ? \"Refused by the network\" :" <<<"$r"' _ "$ZM"
check "0070 : la tuile des données reste comme touchée jusqu'à ce que l'état le dise (15 s au plus)" bash -c \
	'grep -A4 -F "case 100 + Q_DATA:" "$1" | grep -qF "server->cell_data_on = !server->cell_data_on;" &&
	 grep -qF "server->cell_data_asked = server->cell_data_on ? 2 : 1;" "$1" &&
	 m=$(sed -n "/^static void modem_read(/,/^}/p" "$1") &&
	 grep -qF "if (server->cell_data_on == asked || now_ms() - server->cell_data_asked_ms > 15000) {" <<<"$m" &&
	 grep -qF "getenv(\"ZT_CELL_STATUS\")" <<<"$m"' _ "$ZM"
# 0071 à 0078 (branche integration-052, 2026-12-12, 0.5.2 lignes 2 et 7) ;
# 0071 et 0072 : avec les contrôles de 0060 et 0059 ; 0075 : avec ceux de 0063
check "0073 : « Never » : la ligne d'affichage dit « no timeout », les autres durées comme 0054" bash -c \
	'f=$(sed -n "/^static double draw_main(/,/^}/p" "$1") &&
	 grep -A3 -F "	if (app.timeout_idx % 5 == 4) {" <<<"$f" | grep -qF "ZT_(\"%d%% brightness, no timeout\")" &&
	 grep -qF "ZT_(\"%d%% brightness, %s timeout\")" <<<"$f" &&
	 [ "$(grep -c "^static const char \*const TIMEOUT_NAMES\[\] = { \"30 seconds\", \"1 minute\", \"3 minutes\", \"5 minutes\", \"Never\" };" "$1")" = 1 ] &&
	 grep -qF "2026-12-12 (0073)" "$1"' _ "$ZS"
check "0073 : « pas de mise en veille » (fr), « keine Bildschirmsperre » (de)" bash -c \
	'grep -qF "{ \"%d%% brightness, no timeout\", \"luminosité %d%%, pas de mise en veille\" }," "$1" &&
	 grep -qF "{ \"%d%% brightness, no timeout\", \"%d%% Helligkeit, keine Bildschirmsperre\" }," "$2"' _ \
	"$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
check "0074 : sonneries : lignes de 40 points (RINGTONE_ROW_H), texte à 24, zone de toucher = ligne" bash -c \
	'f=$(sed -n "/^static double draw_ringtones(/,/^}/p" "$1") &&
	 grep -qF "#define RINGTONE_ROW_H	40	/* ztOS 0074: closer rows (52 before), x13alx'"'"'s list point 7 */" "$1" &&
	 grep -qF "		zmc_text_line(cr, label, FONT_SEMILIGHT, 24, MARGIN, y + 3, zmc.width - 2 * MARGIN);" <<<"$f" &&
	 grep -qF "		y += RINGTONE_ROW_H;" <<<"$f" && ! grep -qw "52" <<<"$f" &&
	 grep -qF "2026-12-12 (0074)" "$1"' _ "$ZS"
check "0076, 0502 : « about » → « developer options » → page PAGE_DEVOPTS (mesures, système, capteurs, matériel, journaux, tests, moniteur)" bash -c \
	'a=$(sed -n "/^static double draw_about(/,/^}/p" "$1") && d=$(sed -n "/^static double draw_devopts(/,/^}/p" "$1") &&
	 grep -A1 -F "	y = zmc_entry(cr, y, \"developer options\", \"measurements, system, sensors, hardware, logs, developer tests\"," <<<"$a" |
		grep -qF "ACT_OPEN_PAGE, PAGE_DEVOPTS);" &&
	 [ "$(grep -n "draw_updates(cr, y);" <<<"$a" | cut -d: -f1)" -lt "$(grep -n "\"developer options\"" <<<"$a" | cut -d: -f1)" ] &&
	 grep -qF "ACT_OPEN_PAGE, PAGE_MEASURES);" <<<"$d" &&
	 ! grep -qF "ACT_DEV_OPEN_TEST" <<<"$d" &&
	 grep -qF "ACT_OPEN_PAGE, PAGE_DEV_SYSTEM);" <<<"$d" && grep -qF "ACT_OPEN_PAGE, PAGE_DEV_SENSORS);" <<<"$d" &&
	 grep -qF "ACT_OPEN_PAGE, PAGE_DEV_HARDWARE);" <<<"$d" && grep -qF "ACT_OPEN_PAGE, PAGE_DEV_JOURNAL);" <<<"$d" &&
	 grep -qF "ACT_OPEN_PAGE, PAGE_DEV);" <<<"$d" && grep -qF "ACT_OPEN_PAGE, PAGE_MONITOR);" <<<"$d" &&
	 grep -qF "	case PAGE_DEVOPTS: return draw_devopts(cr);	/* ztOS 0076 */" "$1" &&
	 grep -qF "{ \"devopts\", PAGE_DEVOPTS } /* ztOS 0076 */" "$1" &&
	 grep -qF "2026-12-12 (0076)" "$1"' _ "$ZS"
check "0076 : retour : options → about ; tests, moniteur → options s'ils en viennent ; posé et levé à l'arrivée" bash -c \
	'b=$(sed -n "/^static bool back(void) {/,/^}/p" "$1") && r=$(sed -n "/^static void arrived(int page) {/,/^}/p" "$1") &&
	 grep -A1 -F "	if (zmc.page == PAGE_DEVOPTS) {" <<<"$b" | grep -qF "zmc_go(PAGE_ABOUT, -1);" &&
	 grep -A1 -F "	if (zmc.page == PAGE_MEASURES || (devopts_in && (zmc.page == PAGE_DEV || zmc.page == PAGE_MONITOR))) {" <<<"$b" |
		grep -qF "zmc_go(PAGE_DEVOPTS, -1);" &&
	 grep -qF "	if (page == PAGE_DEVOPTS) devopts_in = true;" <<<"$r" &&
	 grep -qF "	else if (page == PAGE_MAIN || page == PAGE_APPS || page == PAGE_ABOUT) devopts_in = false;" <<<"$r"' _ "$ZS"
check "0076 : ZrnDevTest hors de l'onglet « applications » et des tuiles par défaut de l'accueil" bash -c \
	'f=$(sed -n "/^static double draw_apps(/,/^}/p" "$1") &&
	 ! grep -qF "ACT_DEV_OPEN_TEST" <<<"$f" && ! grep -qF "PAGE_DEV)" <<<"$f" &&
	 [ "$(grep -c "ACT_DEV_OPEN_TEST, 0);" "$1")" = 0 ] &&
	 ! sed -n "/^static void load_builtin_tiles(/,/^}/p" "$2" | grep -qi "zrndevtest" &&
	 [ "$(grep -c "\"zrndevtest\"" "$2")" = 0 ] && grep -qF "2026-12-12 (0076)" "$2"' _ "$ZS" "$ZM"
check "0077 : « Serial number » sous « Phone », lu par about_serial (arbre matériel, puis ligne de commande), jamais journalisé" bash -c \
	'a=$(sed -n "/^static double draw_about(/,/^}/p" "$1") && s=$(sed -n "/^static void about_serial(/,/^}/p" "$1") &&
	 [ "$(grep -n "zmc_text(cr, \"Phone\"" <<<"$a" | cut -d: -f1)" -lt "$(grep -n "zmc_text(cr, \"Serial number\"" <<<"$a" | cut -d: -f1)" ] &&
	 grep -qF "	about_serial(value, sizeof(value));" <<<"$a" &&
	 grep -qF "value[0] ? value : \"not available\"" <<<"$a" &&
	 grep -qF "ZT_HW_ROOT \"/proc/device-tree/serial-number\"" <<<"$s" &&
	 grep -qF "\"androidboot.serialno=\", 21" <<<"$s" &&
	 ! grep -qE "fprintf|printf\(|wlr_log|syslog|fopen" <<<"$s" &&
	 [ "$(grep -c "about_serial(" "$1")" = 2 ] &&
	 grep -qF "2026-12-12 (0077)" "$1"' _ "$ZS"
check "0078 : page « measurements » (PAGE_MEASURES), en lecture seule, chaque seconde, le relevé toutes les 30 s" bash -c \
	'm=$(sed -n "/^static double draw_measures(/,/^}/p" "$1") && c=$(sed -n "/^static void meas_csv_read(/,/^}/p" "$1") &&
	 r=$(sed -n "/^static void arrived(int page) {/,/^}/p" "$1") &&
	 grep -qF "#define MEAS_CSV	ZT_HW_ROOT \"/var/log/ztos/mesures/mesures.csv\"" "$1" &&
	 grep -qF "#define MEAS_GPU	ZT_HW_ROOT \"/sys/class/devfreq/18500000.gpu\"" "$1" &&
	 grep -qF "	FILE *f = fopen(MEAS_CSV, \"r\");" <<<"$c" && [ "$(grep -c "fopen(" <<<"$c")" = 1 ] &&
	 ! grep -qE "system\(|popen|fork|exec|fopen" <<<"$m" &&
	 for k in "\"battery\"" "\"processor\"" "\"memory\"" "\"graphics\"" "\"background record\"" "Start-up time and wake-ups are not measured"; do
		grep -qF "$k" <<<"$m" || exit 1; done &&
	 grep -qF "		zmc_every(1000, meas_tick);" <<<"$r" &&
	 grep -qF "#define MEAS_CSV_MS	30000" "$1" &&
	 grep -qF "	case PAGE_MEASURES: return draw_measures(cr);	/* ztOS 0078 */" "$1" &&
	 grep -qF "{ \"measures\", PAGE_MEASURES } /* ztOS 0078 */" "$1" &&
	 grep -qF "2026-12-12 (0078)" "$1"' _ "$ZS"
# 0076 à 0078 : chaque texte nouveau dans les deux tables
# (0502 : « measurements, ZrnDevTest, … » et « logs, sensors, hardware, animations » retirés des tables)
for k in "developer options" "measurements, system, sensors, hardware, logs, developer tests" \
		"slow motion, animation speed, touches" "Serial number" "not available" "measurements" \
		"battery, processor, memory, graphics, temperatures, live" "Current" "Voltage" "Battery power" \
		"Little cores (Cortex-A55)" "Middle cores (Cortex-A75)" "Big cores (Exynos M4)" "%ld of %ld MiB" "RAM used" \
		"Swap used" "background record" "Last line" "Temperature, %s" "Little cores" "Middle cores" "Big cores" \
		"%.1f %% an hour" "not enough lines" "Battery use, last hour" "zmesure-b1lte's record exists but cannot be read here." \
		"zmesure-b1lte's record has no line yet." "Start-up time and wake-ups are not measured by zmesure-b1lte yet."; do
	check "0076-0078 : « $k » dans les tables française et allemande, une fois" bash -c \
		'[ "$(grep -cF "{ \"$1\", " "$2")" = 1 ] && [ "$(grep -cF "{ \"$1\", " "$3")" = 1 ] && grep -qF "\"$1\"" "$4"' _ "$k" \
		"$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h" "$ZS"
done
check "0078 : la phrase « pas de relevé » dans les deux tables (sur deux lignes)" bash -c \
	'grep -qF "{ \"No record: zmesure-b1lte'"'"'s timer is off (it is by default). The temperatures and the battery'"'"'s use per hour come from it.\"," "$1" &&
	 grep -qF "{ \"No record: zmesure-b1lte'"'"'s timer is off (it is by default). The temperatures and the battery'"'"'s use per hour come from it.\"," "$2"' _ \
	"$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
absent "0078 : plus de clé « ZrnDevTest, developer tests, resource monitor » (remplacée)" '"ZrnDevTest, developer tests, resource monitor"' \
	"$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
# 0079 (branche 052-formeb, 2026-12-12, numéroté 0071 là-bas) : en forme B, les
# téléchargements dans /var/local/share ; l'image d'abord, les données ensuite
check "0079 : fonds : deux racines (image, données), la marque dans l'une ou l'autre" bash -c \
	'grep -qF "#define WALL_SYS_ROOT	\"/usr/local/share/backgrounds/ztos\"" "$1" &&
	 grep -qF "#define WALL_DL_ROOT	\"/var/local/share/backgrounds/ztos\"" "$1" &&
	 grep -qF "#define WALL_ROOT	WALL_SYS_ROOT" "$1" &&
	 grep -qF "return access(WALL_SYS_ROOT \"/.ztos-media\", F_OK) == 0 || access(WALL_DL_ROOT \"/.ztos-media\", F_OK) == 0;" "$1" &&
	 grep -qF "return access(WALL_SYS_ROOT \"/.commons\", F_OK) == 0 || access(WALL_DL_ROOT \"/.commons\", F_OK) == 0;" "$1"' _ "$ZS"
check "0079 : walls_scan réunit les séries des deux racines ; la photo de l'image l'emporte, un lien est écarté" bash -c \
	'f=$(sed -n "/^static void walls_scan(void) {/,/^}/p" "$1") &&
	 grep -qF "	int nd = walls_folders(WALL_ROOT, folders, 0);" <<<"$f" &&
	 grep -qF "	nd = walls_folders(WALL_DL_ROOT, folders, nd);" <<<"$f" &&
	 grep -qF "if (access(sys, F_OK) == 0 || lstat(own, &st) != 0 || !S_ISREG(st.st_mode)) continue;" <<<"$f" &&
	 grep -qF "walls_add(cat, merged[j].dl ? dldir : dir, merged[j].name, merged[j].dl ? dlthumbs : thumbs);" <<<"$f"' _ "$ZS"
check "0079 : sonneries : le dossier des données après ceux de l'image (zt_ringtone_file, ringtones_scan, ztphone)" bash -c \
	'grep -qF "#define ZT_RING_PHONE_DL_DIR	\"/var/local/share/sounds/ztos/phone\"" "$1/core/zrnvibe.h" &&
	 grep -qF "	const char *dirs[] = { ZT_RING_PHONE_DIR, ZT_RING_OWN_DIR, ZT_RING_PHONE_DL_DIR };" "$1/core/zrnvibe.h" &&
	 grep -qF "	const char *phone_dirs[] = { ZT_RING_PHONE_DIR, ZT_RING_PHONE_DL_DIR };" "$1/settings/ztsettings.c" &&
	 sed -n "/^static void sound_play(/,/^}/p" "$1/phone/ztphone.c" | grep -qF "	zt_ringtone_file(file, path, sizeof(path));"' _ "$Z"
# (0120, 2026-12-13 : ztphone passe par zt_ringtone_file, qui couvre les
# données de 0079 ; le détail : scripts/test-appel-sonnerie.sh)
check "0120 : ztphone trouve la sonnerie par défaut (ring/) et traduit « ignore »" bash -c \
	'! grep -q "PHONE_SOUNDS" "$1/phone/ztphone.c" &&
	 grep -qxF "{ \"ignore\", \"ignorer\" }," "$1/core/ztlang-fr.h" &&
	 grep -qxF "{ \"ignore\", \"ignorieren\" }," "$1/core/ztlang-de.h"' _ "$Z"
absent "0079 : plus aucun chemin des fonds de l'image en dur hors de WALL_SYS_ROOT" '"/usr/local/share/backgrounds/ztos/\.' "$ZS"
# 0090 (branche 052-magasin, 2026-12-12) : le Store sur un système en lecture seule
check "0090 : lecture seule lue par statvfs sur DBPath (absente : lecture seule aussi)" bash -c \
	'f=$(sed -n "/^static bool db_read_only(/,/^}/p" "$1") &&
	 grep -qF "if (!dbpath || statvfs(dbpath, &sv) != 0) {" <<<"$f" &&
	 grep -qF "return (sv.f_flag & ST_RDONLY) != 0;" <<<"$f" &&
	 grep -qF "l->read_only = db_read_only(l->ri->dbpath);" "$1" &&
	 grep -qF "sys_ro = l->read_only;" "$1"' _ "$ZT"
check "0090 : en lecture seule, ni listes (aucun dossier sous HOME) ni téléchargement" bash -c \
	'f=$(sed -n "/^static void load_local(/,/^}/p" "$1") &&
	 [ "$(grep -n "if (l->read_only) {" <<<"$f" | cut -d: -f1)" -lt "$(grep -n "read_sections(l);" <<<"$f" | cut -d: -f1)" ] &&
	 w=$(sed -n "/^static void load_work(/,/^}/p" "$1") &&
	 [ "$(grep -n "return;	/\* 0090: nothing fetched" <<<"$w" | cut -d: -f1)" -lt "$(grep -n "aur_dump(dump" <<<"$w" | cut -d: -f1)" ]' _ "$ZT"
check "0090 : installer, mettre à jour, supprimer : refusés en lecture seule avant tout" bash -c \
	'f=$(sed -n "/^static void activate(/,/^}/p" "$1") &&
	 [ "$(grep -n "if (sys_ro) {" <<<"$f" | head -n1 | cut -d: -f1)" -lt "$(grep -n "inst_start(" <<<"$f" | cut -d: -f1)" ]' _ "$ZT"
check "0090 : pas de recherche, ni de mises à jour ni de détails de l'AUR en lecture seule" bash -c \
	'grep -qF "if (strlen(query) < 2 || !ri || sys_ro) {" "$1" &&
	 grep -qF "if (!ri || sys_ro || aur_updates_loading || aur_updates_checked) {" "$1" &&
	 grep -qF "if (pkg_is_aur(shown) && !sys_ro) {" "$1" &&
	 grep -qF "if (pkg_is_aur(p) && !sys_ro) {" "$1"' _ "$ZT"
check "0090 : page « populaires » en lecture seule : l'onglet suivant est « installées »" \
	grep -qF 'double y = zmc_pivot_next(cr, "top", "installed", ZMC_ACT_PIVOT, P_INSTALLED);' "$ZT"
check "0090 : une demande impossible ouvre la page de progression ; « ouvrir » raté le dit" bash -c \
	'grep -qF " inst.state == INST_FAILED)) {" "$1" &&
	 grep -qF "open_failed = !launch_desktop(" "$1" &&
	 grep -qF "y = note(cr, y, \"Could not open it.\") - 18;" "$1"' _ "$ZT"
for k in "installing apps is not available" "Read-only system: the App Store cannot install, update or remove anything." \
		"apps in the system" "Could not open it." "the system is read-only: nothing can be installed or removed" \
		"In this version of ztOS the system is read-only: the App Store cannot install, update or remove apps. A new store, with checked apps, is being prepared."; do
	check "0090 : « ${k:0:40}… » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\"," "$2" && grep -qF "{ \"$1\"," "$3"' _ "$k" "$ZF" "$Z/core/ztlang-de.h"
done
check "0090 : le texte du refus est celui de notre ztstore-helper" \
	grep -qF 'fail "the system is read-only: nothing can be installed or removed"' \
	"$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper"
# 0091 (branche 052-magasin, 2026-12-12) : pas de « désinstaller » pour un paquet du système en lecture seule
check "0091 : item_uninstall_target : SDK et Android d'abord, puis la garde statvfs, puis pacman -Qo" bash -c \
	'f=$(sed -n "/^static enum app_uninstall_kind item_uninstall_target(/,/^}/p" "$1") &&
	 g=$(grep -nF "if (!item->desktop_path[0] || statvfs(item->desktop_path, &sv) != 0 || (sv.f_flag & ST_RDONLY)) {" <<<"$f" | cut -d: -f1) &&
	 a=$(grep -nF "return APP_REMOVE_ANDROID;" <<<"$f" | cut -d: -f1) &&
	 q=$(grep -nF "return package_for_item(item, target) ? APP_REMOVE_PACKAGE : APP_REMOVE_NONE;" <<<"$f" | cut -d: -f1) &&
	 [ -n "$g" ] && [ "$a" -lt "$g" ] && [ "$g" -lt "$q" ] &&
	 grep -qF "#include <sys/statvfs.h>	/* ztOS 0091 */" "$1"' _ "$ZM"
check "0091 : ligne « 2026-12-12 (0091) » (ztmetro.c)" grep -qF 'Modified for ztOS (Galaxy S10), 2026-12-12 (0091)' "$ZM"
# 0114 (2026-12-12, décision de x13alx : console série éteinte par défaut) :
# l'interrupteur des options développeur ; son essai à l'exécution est
# scripts/test-console-serie-b1lte.sh (dans tests-rapides.sh)
check "0114 : « Serial console » et son interrupteur dans draw_devopts" bash -c \
	'f=$(sed -n "/^static double draw_devopts(/,/^}/p" "$1") &&
	 grep -qF "zmc_text(cr, \"Serial console\", FONT_SEMILIGHT, 21, MARGIN, y, 0);" <<<"$f" &&
	 grep -qF "if (serial.state >= 0) zmc_toggle(cr, zmc.width - MARGIN - 54, y + 4, serial.state == 1);" <<<"$f" &&
	 grep -qF "zmc_add_hit(0, y - 4, zmc.width, 52, ACT_SERIAL_CONSOLE, 0);" <<<"$f"' _ "$ZS"
check "0114 : un appui démarre ztos-console-serie@on ou @off, par systemctl (polkit), sans sudo" bash -c \
	'f=$(sed -n "/^static void serial_toggle(/,/^}/p" "$1") &&
	 grep -qF "char *argv[] = { \"systemctl\", \"start\"," <<<"$f" &&
	 grep -qF "serial.state == 1 ? \"ztos-console-serie@off.service\" : \"ztos-console-serie@on.service\", NULL };" <<<"$f" &&
	 b=$(sed -n "/^#define SERIAL_UNIT/,/^static double draw_devopts(/p" "$1" | grep -v "^ \*\|^/\*") &&
	 ! grep -qw "sudo" <<<"$b"' _ "$ZS"
check "0114 : l'état montré est celui de systemd (is-active, relu après chaque changement)" bash -c \
	'grep -qF "char *argv[] = { \"systemctl\", \"is-active\", SERIAL_UNIT, NULL };" "$1" &&
	 grep -qxF "#define SERIAL_UNIT	\"serial-getty@ttyGS0.service\"" "$1" &&
	 grep -qF "serial_read();	/* what is shown is what systemd says now */" "$1"' _ "$ZS"
check "0114 : lu à l'arrivée sur la page et toutes les 5 s tant qu'elle est ouverte (code de 0076 inchangé)" bash -c \
	'r=$(sed -n "/^static void arrived(int page) {/,/^}/p" "$1") &&
	 grep -A4 -xF "	if (page == PAGE_DEVOPTS) {" <<<"$r" | grep -qxF "		serial_read();" &&
	 grep -A4 -xF "	if (page == PAGE_DEVOPTS) {" <<<"$r" | grep -qxF "		zmc_every(SERIAL_TICK_MS, serial_tick);" &&
	 grep -qxF "#define SERIAL_TICK_MS	5000" "$1"' _ "$ZS"
for k in "Serial console" "reading..." "on: login over the USB cable (ttyGS0)" "not changed (journal: ztos-console-serie)"; do
	check "0114 : « $k » en français et en allemand" bash -c \
		'grep -qF "{ \"$1\", " "$2" && grep -qF "{ \"$1\", " "$3"' _ "$k" "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
done
# 0115 (2026-12-12, décision de x13alx) : les deux noms de séries où il y a de
# l'anglais, traduits au dessin ; le nom de la tuile coupé après traduction
check "0115 : « Lumia Cyan lock screens » et « Nokia 3, 5 and 6 » en français et en allemand" bash -c \
	'grep -qxF "{ \"Lumia Cyan lock screens\", \"Lumia Cyan, écrans de verrouillage\" }," "$1" &&
	 grep -qxF "{ \"Nokia 3, 5 and 6\", \"Nokia 3, 5 et 6\" }," "$1" &&
	 grep -qxF "{ \"Lumia Cyan lock screens\", \"Lumia Cyan, Sperrbildschirme\" }," "$2" &&
	 grep -qxF "{ \"Nokia 3, 5 and 6\", \"Nokia 3, 5 und 6\" }," "$2"' _ "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
check "0115 : la tuile de la série dessine cat_name[c] entier par zmc_text_line, sans coupe à la main" bash -c \
	's=$(sed -n "/^static double draw_wall_categories(/,/^}/p" "$1") && [ -n "$s" ] &&
	 grep -qxF "		zmc_text_line(cr, cat_name[c], FONT_SEMILIGHT, 15, x + 8, ty + th - 40, tw - 16);" <<<"$s" &&
	 ! grep -qF "char label[sizeof(cat_name[0]) + 4];" <<<"$s" && ! grep -qF "zmc_text_width(label" <<<"$s"' _ "$ZS"
# 0100 (2026-12-12, décision de x13alx, branche 052-max77705-m3) : le vibreur
# cherché sous le nom de l'entrée du noyau, « max77693-haptic », et lui seul
check "0100 : vibe_open cherche « max77693-haptic », plus « zrn-haptic »" bash -c \
	's=$(sed -n "/^static int vibe_open(void) {$/,/^}$/p" "$1") && [ -n "$s" ] &&
	 grep -qxF "		if (!strcmp(name, \"max77693-haptic\")) {" <<<"$s" &&
	 [ "$(grep -c "strcmp(name, " <<<"$s")" = 1 ] && ! grep -qF "zrn-haptic" "$1"' _ "$Z/core/zrnvibe.h"
check "0100 : effet inchangé (FF_RUMBLE, strong_magnitude, replay.length), même ouverture O_RDWR" bash -c \
	'grep -qF ".type = FF_RUMBLE, .id = (short)*id, .replay = { .length = (unsigned short)ms } };" "$1" &&
	 grep -qF "e.u.rumble.strong_magnitude = e.u.rumble.weak_magnitude" "$1" &&
	 [ "$(grep -c "O_RDWR" "$1")" = "$(grep -c "O_RDWR" "$2")" ]' _ "$Z/core/zrnvibe.h" "$T/orig/core/zrnvibe.h"
K7=${LINUX:-$HOME/src/linux-7.3.7}/drivers/input/misc/max77693-haptic.c
if [ -f "$K7" ]; then
	check "0100 : le nom cherché est celui que donne le pilote du noyau (linux-7.3.7)" bash -c \
		'grep -qxF "	haptic->input_dev->name = \"max77693-haptic\";" "$1" &&
		 grep -qxF "	input_set_capability(haptic->input_dev, EV_FF, FF_RUMBLE);" "$1"' _ "$K7"
else
	echo "SAUTÉ 0100 : $K7 absent (nom du noyau non recoupé)"
fi
# aucune écriture nouvelle : les écritures possibles comptées avant et après
for f in settings/ztsettings.c devtest/zrndevtest.c devices/ztdevices.c power/ztpower.c ztmetro.c core/zrnmetrocore.c \
		camera/ztcamera.c phone/ztphone.c; do
	n=$(grep -cE 'ztos-auth|fopen\([^)]*"[wa+]|O_WRONLY|O_RDWR|write\(|dprintf\(|> */sys|> */proc' "$T/orig/$f" || true)
	m=$(grep -cE 'ztos-auth|fopen\([^)]*"[wa+]|O_WRONLY|O_RDWR|write\(|dprintf\(|> */sys|> */proc' "$Z/$f" || true)
	# (0006 : ztmetro.c en a une de moins, ztos-waydroid-power-state n'est plus écrit)
	# (0032 : ztsettings.c en a une de plus, celle de bixby_keep : la config de
	# ztMETRO réécrite par un .tmp, comme config_save ; contrôlée plus haut)
	# (0037 : ztmetro.c en a une de plus, celle de shot_hand_back : le travail
	# du fil de capture rendu au shell par son tube ; contrôlée plus haut)
	if [ "$f" = settings/ztsettings.c ] || [ "$f" = ztmetro.c ]; then n=$((n + 1)); fi
	# (0038 : ztsettings.c en a deux de plus, les open("/dev/null", O_RDWR)
	# des enfants de la page d'une appli : leur entrée et leurs sorties ; le
	# seul effacement, « vider le cache », est contrôlé plus haut)
	if [ "$f" = settings/ztsettings.c ]; then n=$((n + 2)); fi
	# (0110 : ztmetro.c en a une de plus, le write() du fil des fonds dans son
	# propre tube, vers la boucle du shell ; contrôlée plus haut)
	if [ "$f" = ztmetro.c ]; then n=$((n + 1)); fi
	# (0116, 2026-12-13 : ztsettings.c en a deux de plus, l'open en O_WRONLY
	# et le write() de sim_pin_hand : le code PIN dans le tube de zmodemd ;
	# contrôlées juste en dessous)
	if [ "$f" = settings/ztsettings.c ]; then n=$((n + 2)); fi
	# (0126, 2026-12-13 : ztsettings.c et ztmetro.c en ont une de plus chacun,
	# le fopen « w » de bt_save et de bt_wanted_save : l'état Bluetooth voulu
	# dans ~/.config/ztmetro/bluetooth ; contrôlées juste en dessous)
	if [ "$f" = settings/ztsettings.c ] || [ "$f" = ztmetro.c ]; then n=$((n + 1)); fi
	check "$f : aucune écriture nouvelle ($n avant, $m après)" test "$m" -le "$n"
done
# 0116 : la seule écriture du code PIN va au tube de zmodemd, en un open et un
# write dont l'erreur est rendue ; ni pipe_tell (muet) ni fichier
check "0116 : sim_pin_hand écrit seulement dans SIM_PIN_CTL, erreur rendue, jamais par pipe_tell" bash -c \
	's=$(sed -n "/^static int sim_pin_hand(const char \*command) {$/,/^}$/p" "$1") && [ -n "$s" ] &&
	 grep -qF "open(cell_path(\"ZT_SIM_PIN_CTL\", SIM_PIN_CTL), O_WRONLY | O_NONBLOCK | O_CLOEXEC);" <<<"$s" &&
	 [ "$(grep -c "open(\|write(" <<<"$s")" = 2 ] && grep -qF "#define SIM_PIN_CTL \"/run/zmodemd/pin\"" "$1" &&
	 p=$(sed -n "/^static void sim_pin_send(void) {$/,/^}$/p" "$1") && ! grep -qF "pipe_tell" <<<"$p" &&
	 grep -qF "The code could not be sent (%s)" <<<"$p" && grep -qF "explicit_bzero(command, sizeof(command));" <<<"$p"' _ "$Z/settings/ztsettings.c"
# chaque fichier modifié garde son en-tête et dit ce qu'on y a changé
for f in core/ztlang.c core/ztlang.h settings/ztsettings.c ztmetro.c splash/ztos-splash.c \
		devtest/zrndevtest.c devices/ztdevices.c; do
	check "$f : ligne « Modified for ztOS (Galaxy S10), 2026-11-22 »" \
		grep -q 'Modified for ztOS (Galaxy S10), 2026-11-22' "$Z/$f"
	n=$(grep -c 'Modified for OmonullOS\|Added for OmonullOS\|SPDX-License-Identifier' "$T/orig/$f" || true)
	m=$(grep -c 'Modified for OmonullOS\|Added for OmonullOS\|SPDX-License-Identifier' "$Z/$f" || true)
	check "$f : en-têtes d'origine gardés ($n)" test "$n" = "$m"
done
# une clé de la table qui n'est plus nulle part n'est pas un défaut, mais une
# clé ajoutée doit servir
for k in "based on arch linux arm" "ported to the Galaxy S10 5G (omonullOS) by" "this version, for the Galaxy S10, by"; do
	check "« $k » est bien dessiné quelque part" grep -rqF "\"$k\"" "$Z/settings/ztsettings.c" "$Z/ztmetro.c"
done
# 0041 (2026-12-06, K3) : tuile lampe pour le flash du S10 (s2mpb02-flash-b1lte)
check "0041 : niveau 4 sur les 10 du S10" grep -qx '#define TORCH_LEVEL	4' "$Z/ztmetro.c"
check "0041 : borné par max_brightness" grep -qF 'if (max > 0 && level > max) {' "$Z/ztmetro.c"
check "0041 : état relu dans brightness au dessin du panneau" 	grep -qF 'server->shade_torch = torch_lit();	/* ztOS 0041' "$Z/ztmetro.c"
check "0041 : bascule depuis l'état de la LED, écriture vérifiée" grep -qF 'if (!torch_switch(!torch_lit())) {' "$Z/ztmetro.c"
check "0041 : fclose vérifié" grep -qF 'if (fclose(f) != 0) {' "$Z/ztmetro.c"
absent "0041 : plus de drapeau basculé à l'aveugle" 'server->shade_torch = !server->shade_torch;' "$Z/ztmetro.c"
absent "0041 : plus de zrn-flash.ko (pilote du S9)" 'zrn-flash' "$Z/ztmetro.c"
# 0042 (2026-12-06) : rotation automatique, éteinte sans /etc/ztos/rotation.on et bcm4775-accel
check "0042 : core/ztrotate.h créé" test -f "$Z/core/ztrotate.h"
check "0042 : en marche seulement avec le fichier et le périphérique" grep -qF '	server.rot_on = zt_rot_open(&server.rot);' "$Z/ztmetro.c"
check "0042 : pas de minuterie sans la rotation" grep -qF '		server.rot_timer = wl_event_loop_add_timer(server.loop, rot_tick, &server);' "$Z/ztmetro.c"
check "0042 : côté droit seulement avec la rotation" grep -qF '	return server->rot_on && server->orient == ZT_ORIENT_RIGHT;' "$Z/ztmetro.c"
check "0042 : le côté gauche de toujours gardé (dessin)" grep -qF '			t[12] = (float)server->width;' "$Z/ztmetro.c"
check "0042 : tuile pâle sans la rotation" grep -qF '(q == Q_ROTATION && !server->rot_on)' "$Z/ztmetro.c"
check "0042 : la tuile sans la rotation ne fait rien" grep -qF '		if (!server->rot_on) {' "$Z/ztmetro.c"
check "0042 : le Makefile suit core/ztrotate.h" grep -qF 'ztmetro: ztmetro.c core/ztrotate.h ' "$Z/Makefile"
# 0110 (branche 052-interface, 2026-12-12, point 3) : les fonds lus sur un fil à part
check "0110 : reload ne décode plus les photos lui-même, il les demande au fil" bash -c \
	'f=$(sed -n "/^static int reload(/,/^}/p" "$1") && grep -qF "walls_request(server);	/* ztOS 0110: on the photos" <<<"$f" &&
	 ! grep -qF "walls_load(server)" <<<"$f" && ! grep -qE "bool drawn = (walls|.*\|\| walls)" <<<"$f"' _ "$Z/ztmetro.c"
check "0110 : fil créé signaux bloqués (signalfd de la boucle), rendu au fil principal par un tube" bash -c \
	'f=$(sed -n "/^static void walls_request(/,/^}/p" "$1") && grep -qF "pipe2(walls_bg.fd, O_CLOEXEC | O_NONBLOCK)" <<<"$f" &&
	 grep -qF "pthread_sigmask(SIG_BLOCK, &all, &old);" <<<"$f" && grep -qF "pthread_create(&thread, NULL, walls_thread, NULL)" <<<"$f" &&
	 grep -qF "wl_event_loop_add_fd(server->loop, walls_bg.fd[0], WL_EVENT_READABLE," <<<"$f"' _ "$Z/ztmetro.c"
check "0110 : une photo arrivée trop tard (autre demande, autre taille) n'est pas posée" bash -c \
	'grep -qF "if (j->gen == walls_bg.gen) {" "$1" &&
	 a=$(sed -n "/^static void walls_arrived(/,/^}/p" "$1") && grep -qF "if (server->width == 0 || now.pw != j->pw || now.ph != j->ph" <<<"$a" &&
	 grep -qF "if (walls_install(server, j)) {" <<<"$a" && grep -qF "draw_lock(server);" <<<"$a"' _ "$Z/ztmetro.c"
check "0110 : SIGCHLD par défaut tenu par un compte (deux décodages à la fois)" bash -c \
	'grep -q "^static void chld_hold(void) {" "$1" && grep -q "^static void chld_release(void) {" "$1" &&
	 grep -q "^static GdkPixbuf \*image_read(const char \*path) {" "$1" && grep -q "^static cairo_surface_t \*pixbuf_cover(GdkPixbuf \*upright, int pw, int ph) {" "$1"' _ "$Z/ztmetro.c"
# 0111 (branche 052-interface, 2026-12-12, point 4) : aperçu plein écran d'un fond
check "0111 : une photo ouvre l'aperçu, « aucun » reste choisi aussitôt" bash -c \
	'grep -qF "zmc_add_hit(x, ty, tw, th, ACT_WALL_PREVIEW, k + 1);	/* ztOS 0111: seen first */" "$1" &&
	 grep -A1 -F "case ACT_WALL:	/* \"none\", at once" "$1" | grep -qF "wall_choose(" &&
	 grep -A2 -F "case ACT_WALL_APPLY:" "$1" | grep -qF "if (wall_preview_path[0]) wall_choose(wall_preview_path);" &&
	 grep -A1 -F "case ACT_WALL_CANCEL:" "$1" | grep -qF "wall_preview_close();"' _ "$Z/settings/ztsettings.c"
check "0111 : la forme de l'aperçu à une ligne (WALL_PREVIEW_FORM), tuiles par défaut" bash -c \
	'grep -qxF "#define WALL_PREVIEW_FORM	WALL_PREVIEW_TILES" "$1" && grep -qF "getenv(\"ZT_RENDER_PREVIEW_FORM\")" "$1"' _ "$Z/settings/ztsettings.c"
check "0111 : photo faite sur un fil, la plus ancienne jetée ; retour : la minuterie reprise" bash -c \
	'grep -qF "g_thread_new(\"wallpaper-preview\", wall_preview_worker, j)" "$1" && grep -qF "if (j->gen == wall_preview_gen && j->img) {" "$1" &&
	 c=$(sed -n "/^static void wall_preview_close(void) {/,/^}/p" "$1") && grep -qF "wall_preview_gen++;" <<<"$c" &&
	 grep -qF "wall_ticking = false;" <<<"$c" && grep -qF "zmc_go(PAGE_WALLS, -1);" <<<"$c"' _ "$Z/settings/ztsettings.c"
check "0111 : « apply » traduit (appliquer, übernehmen)" bash -c \
	'grep -qF "{ \"apply\", \"appliquer\" }" "$1" && grep -qF "{ \"apply\", \"übernehmen\" }" "$2"' _ "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
# 0111 avec 0079 (fusion dans integration-052, 2026-12-12) : l'aperçu montre les
# photos de l'image (/usr/local/share) et celles téléchargées (/var/local/share)
check "0111+0079 : la grille tient les deux racines, chaque photo par son chemin entier" bash -c \
	'a=$(sed -n "/^static void walls_add(/,/^}/p" "$1") &&
	 grep -qF "snprintf(walls[k], sizeof(walls[k]), \"%s/%s\", dir, file);" <<<"$a" &&
	 s=$(sed -n "/^static void walls_scan(void) {/,/^}/p" "$1") &&
	 grep -qF "if (snprintf(dldir, sizeof(dldir), \"%s/%s\", WALL_DL_ROOT, folders[c]) >= (int)sizeof(dldir)) continue;" <<<"$s" &&
	 grep -qF "walls_add(cat, merged[j].dl ? dldir : dir," <<<"$s"' _ "$ZS"
# 0079, 2026-12-12 (lot ztsettings, décision de x13alx) : un chemin coupé fait
# sauter l'entrée ; noms bornés ; plus aucun snprintf de walls_scan dont la
# valeur est perdue alors qu'il peut couper (-Wformat-truncation)
check "0079 : walls_scan refuse un chemin coupé, et borne les noms copiés" bash -c \
	's=$(sed -n "/^static void walls_scan(void) {/,/^}/p" "$1") &&
	 [ "$(grep -cE "if \(snprintf\((dir|thumbs|dldir|dlthumbs|sys|own), sizeof\((dir|thumbs|dldir|dlthumbs|sys|own)\), .*\) >= \(int\)sizeof\((dir|thumbs|dldir|dlthumbs|sys|own)\)\) continue;" <<<"$s")" = 6 ] &&
	 [ "$(grep -cF "snprintf(merged[n].name, sizeof(merged[n].name), \"%.255s\", photos[j]);" <<<"$s")" = 2 ] &&
	 grep -qF "snprintf(cat_name[cat], sizeof(cat_name[cat]), \"%.63s\", folders[c]);" <<<"$s"' _ "$ZS"
check "0111+0079 : aperçu, vignette et choix prennent walls[k] tel quel, sans racine en dur" bash -c \
	'o=$(sed -n "/^static void wall_preview_open(int k) {/,/^}/p" "$1") &&
	 grep -qF "snprintf(wall_preview_path, sizeof(wall_preview_path), \"%s\", walls[k]);" <<<"$o" &&
	 grep -qF "if (wall_preview_path[0]) wall_choose(wall_preview_path);" "$1" &&
	 p=$(sed -n "/^\/\* ztOS 0111: a photo seen full screen before it is chosen/,/^static void wall_preview_close(void) {/p" "$1") &&
	 ! grep -vE "^ ?/?\*" <<<"$p" | grep -qE "/(usr|var)/local/share|WALL_(SYS_|DL_)?ROOT" &&
	 q=$(sed -n "/^\/\* ---- ztOS 0111: the preview page/,/^static void wall_preview_close(void) {/p" "$1") &&
	 ! grep -vE "^ ?/?\*" <<<"$q" | grep -qE "/(usr|var)/local/share|WALL_(SYS_|DL_)?ROOT" &&
	 grep -qF "with 0079 (form B), the ones" "$1"' _ "$ZS"
check "0111+0079 : le shell lit le chemin choisi quel qu'il soit (aucune racine imposée hors du défaut)" bash -c \
	'[ "$(grep -c "backgrounds/ztos" "$1")" = 1 ] && grep -qF "\"%s\", \"/usr/local/share/backgrounds/ztos/Togʻlar/02.jpg\");" "$1"' _ "$ZM"
# 0112 (branche 052-interface, 2026-12-12, point 5) : curseur de luminosité dans le centre de contrôle
check "0112 : vibration à la place de luminosité par défaut ; « brightness » sauté dans quick" bash -c \
	'grep -qF "Q_WIFI, Q_DATA, Q_BLUETOOTH, Q_AIRPLANE, Q_ROTATION, Q_FLASHLIGHT, Q_VIBRATE, Q_SETTINGS,	/* (0112) */" "$1" &&
	 grep -qF "if (strcmp(word, QUICK[q].id) == 0 && q != Q_BRIGHTNESS) {" "$1" &&
	 grep -qF "static const int QUICK_DEFAULT[8] = { 0, 1, 2, 3, 4, 5, 8, 7 };" "$2" && grep -qxF "#define N_QUICK 10" "$2"' _ "$Z/ztmetro.c" "$Z/settings/ztsettings.c"
check "0112 : la rangée suit le doigt, le niveau gardé au lever (config de l'utilisateur)" bash -c \
	'grep -qF "if (p->index == SHADE_HIT_BRIGHT) {	/* ztOS 0112: the slider, at the finger */" "$1" &&
	 grep -qF "config_keep(\"brightness\", server->shade_brightness);	/* ztOS 0112: remembered */" "$1" &&
	 f=$(sed -n "/^static void shade_bright_at(/,/^}/p" "$1") && grep -qF "ramp_goal(permille / 10.0, 0.0, false);" <<<"$f" &&
	 grep -qF "backlight_set(server->shade_brightness);" <<<"$f"' _ "$Z/ztmetro.c"
absent "0112 : plus de tuile à quatre crans" 'case 100 + Q_BRIGHTNESS:' "$Z/ztmetro.c"
absent "0112 : « BRIGHTNESS %d%% » retiré des tables" 'BRIGHTNESS %d%%' "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
# ztOS 0.6 (lot O0, 2026-12-14) : les contrôles du texte des correctifs de la
# 0.6, un fichier par correctif (scripts/ztmetro-controles.d/NNNN-<nom>.sh,
# docs/versions/06-shells/fragments.md). Lus ici, la série appliquée dans $Z :
# check, absent, pass, fail, $Z et $PATCHES sont à eux. Ce script-ci n'est
# plus touché que par le shell d'intégration.
for c in "$SRC"/scripts/ztmetro-controles.d/[0-9][0-9][0-9][0-9]-*.sh; do
	[ -e "$c" ] || continue
	[ -e "$PATCHES/$(basename "$c" .sh).patch" ] || die "${c##*/} : pas de correctif du même nom dans $PATCHES"
	# shellcheck disable=SC1090
	. "$c"
done
fi	# (fin des contrôles du texte, sautés en --zbatt-seul)

if [ "$RENDER" = 0 ]; then
	echo "== $ok OK, $ko KO (sans rendu)"
	[ "$ko" = 0 ]; exit
fi

# --- 2 et 3. compilation et rendus dans la racine arm64, sans root ---
# 0503 (shell 5) : zbt (applis/commun/bt.c, bt.h) dans l'arbre, comme build-b1lte-image.sh
mkdir -p "$Z/zbt" && cp "$SRC/applis/commun/bt.c" "$SRC/applis/commun/bt.h" "$Z/zbt/" || die "zbt absent (applis/commun/bt.c)"
mkdir -p "$Z/zc" && cp "$SRC/applis/commun/zc-pin-dessin.c" "$SRC/applis/commun/zc-pin.h" "$Z/zc/" || die "zc-pin-dessin.c absent (applis/commun)"
[ -x "$ROOTFS/usr/bin/gcc" ] && [ -x "$ROOTFS/usr/bin/make" ] || die "pas de gcc ni de make dans $ROOTFS"
[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
mkdir -p "$T/fake" "$T/home/.config/ztmetro" "$T/png"
printf '%s\0' "$MODEL" > "$T/fake/model"
# 0046 : playerctl (le paquet aarch64 d'Arch Linux ARM, SHA-256 de son extra.db)
# dépaqueté à part, pour la chaîne faux lecteur -> ztnotifyd -> shell ; la
# racine reste telle quelle. Sans le paquet vérifié, les contrôles 0046 du
# rendu échouent (le prendre : http://mirror.archlinuxarm.org/aarch64/extra/)
PLAYERCTL_PKG=${PLAYERCTL_PKG:-$HOME/src/b1-image/playerctl-2.4.1-5-aarch64.pkg.tar.xz}
mkdir -p "$T/playerctl"
if echo "817c4c338291fe59ee6a0762a05889bd9a2c445906da01c6ac48f51efc353627  $PLAYERCTL_PKG" | sha256sum -c --quiet - 2>/dev/null; then
	tar -xJf "$PLAYERCTL_PKG" -C "$T/playerctl"
else
	echo "  (0046 : $PLAYERCTL_PKG absent ou différent : pas de playerctl pour la chaîne MPRIS)"
fi
# 0012 : le components de la couche appareil, lu par ztdevices de test
cp "$SRC/devices/samsung-beyond1lte/overlay/etc/ztoscoresensorframework/components" "$T/components"
ztos_balises "$KEXEMPLE" < "$OSREL" > "$T/fake/os-release"
# la config de l'image (skel), sans ligne language : l'anglais doit venir du correctif
git -C "$BX" show $BX_COMMIT:os/overlay/etc/skel/.config/ztmetro/config > "$T/home/.config/ztmetro/config"
# le faux matériel du S10 (ZT_HW_ROOT), tel que relevé le 2026-11-22 sous
# ztOS : ni cpufreq, ni devfreq, ni power_supply, ni /run/zbatt
H=$T/hw
mkdir -p "$H/proc/device-tree" "$H/sys/devices/system/cpu" "$H/sys/class/block/sda/device" \
	"$H/sys/class/drm/card0" "$H/sys/class/drm/card0-Unknown-1"
printf 'samsung,beyond1lte\0samsung,exynos9820\0' > "$H/proc/device-tree/compatible"
printf '%s\0' "$MODEL" > "$H/proc/device-tree/model"
printf 'MemTotal:        7425532 kB\nMemFree:         5500000 kB\nMemAvailable:    5816348 kB\nSwapTotal:             0 kB\n' > "$H/proc/meminfo"
echo '0.52 0.58 0.59 2/183 1234' > "$H/proc/loadavg"	# 0004 : seules les trois moyennes s'affichent
echo 0-7 > "$H/sys/devices/system/cpu/online"
echo 'TOSHIBA ' > "$H/sys/class/block/sda/device/vendor"
echo 'THGAF8T0T43BAIRA' > "$H/sys/class/block/sda/device/model"
echo connected > "$H/sys/class/drm/card0-Unknown-1/status"
echo 1440x3040 > "$H/sys/class/drm/card0-Unknown-1/modes"
# ZBATT_RUN (lot E) : un /run/zbatt produit par zbatt-pub, rendu tel quel
if [ -n "${ZBATT_RUN:-}" ]; then
	[ -d "$ZBATT_RUN" ] || die "ZBATT_RUN : $ZBATT_RUN n'est pas un dossier"
	mkdir "$T/zbattpub"
	for f in capacity voltage_now current_now online status; do
		[ ! -e "$ZBATT_RUN/$f" ] || cp "$ZBATT_RUN/$f" "$T/zbattpub/"
	done
fi
# 0009 (2026-11-24) : les deux essais du Store, compilés à la place de
# store/ztstore.c avec le reste du Store et le cœur (cibles de zt-tests.mk) ;
# l'essai des lignes aussi sur l'arbre SANS 0009 et 0010 (0001 à 0008), où il
# doit reproduire le défaut de la 0.3. Chaque cible écrit son binaire en
# $(ZT_DIR)/<cible>$(ZT_SUFFIX) : les cinq se construisent en une commande make.
# (--zbatt-seul : rien de cette préparation ; bloc gardé sans retrait)
if [ "$SEUL" = 0 ]; then
mkdir -p "$T/sans0009"
cp -a "$T/orig/." "$T/sans0009/"
for p in "${P[@]}"; do
	# (0013 suppose 0011 ; l'en-tête de ztmetro.c de 0014 suit celui de 0013, et celui de 0015 suit 0014 ;
	# 0024 : son en-tête de ztmetro.c et ses lignes de ztlang-fr.h suivent celles de 0015)
	# (0021 : son ztlang-fr.h et son ztsettings.c suivent 0011)
	# (0022 : son ztlang-fr.h et son ztsettings.c suivent 0009 à 0015 ; 0023 : son en-tête de ztmetro.c suit 0015 ;
	#  aucun des deux ne touche au Store ; trouvé à la fusion dans lot-044, 2026-12-04)
	# (0025 : son en-tête de ztphone.c suit celui de 0015, ses lignes de ztlang-fr.h celles de 0024 ;
	#  0026 suit 0025)
	# (0027 : ses en-têtes de ztmetro.c et ztsettings.c suivent ceux de 0024 et 0013)
	# (0030 : son en-tête de ztsettings.c suit celui de 0011 ; 0031 suit 0030)
	# (0032 : ses en-têtes de ztsettings.c et ztmetro.c suivent ceux de 0027, recalé à la fusion dans lot-045)
	# (0033 : son en-tête de ztmetro.c suit celui de 0032, ses lignes de ztlang-fr.h celles de 0026 ; 0050 : les siennes suivent celles de 0033)
	# (0034 et suivants, branche interface-05 : leurs en-têtes suivent celui de 0032)
	# (0042 : son Makefile et ses minuteries de ztmetro.c suivent 0011 et 0021)
	case ${p##*/} in 009[0-9]-*|0009-*|0010-*|0011-*|0013-*|0014-*|0015-*|0021-*|0022-*|0023-*|0024-*|0025-*|0026-*|0027-*|0030-*|0031-*|0032-*|00[34][0-9]-*|005[0-9]-*|006[0-9]-*|007[1-9]-*|01[0-9][0-9]-*|0[2-9][0-9][0-9]-*|[1-9][0-9][0-9][0-9]-*) continue ;; esac	# 0.6 : 0200 et au-delà suivent 01xx
	patch -d "$T/sans0009" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p"
done
for d in "$Z" "$T/sans0009"; do
	# 0503 : zbt, nommé par les règles des essais de Paramètres
	mkdir -p "$d/zbt" && cp "$SRC/applis/commun/bt.c" "$SRC/applis/commun/bt.h" "$d/zbt/"
	# 0416 : zc-pin-dessin.c et zc-pin.h, nommés par le Makefile corrigé
	mkdir -p "$d/zc" && cp "$SRC/applis/commun/zc-pin-dessin.c" "$SRC/applis/commun/zc-pin.h" "$d/zc/"
	mkdir -p "$d/store/tests" "$d/settings/tests"
	cp "$SRC/scripts/test-ztstore-lignes.c" "$SRC/scripts/test-ztstore-refus.c" "$SRC/scripts/test-ztstore-mdp.c" "$d/store/tests/"
	cp "$SRC/scripts/test-ztsettings-mdp.c" "$SRC/scripts/test-ztsettings-volume.c" "$d/settings/tests/"
	mkdir -p "$d/sounds/tests"
	cp "$SRC/scripts/test-ztos-sounds-charger.c" "$SRC/scripts/test-ztos-sounds-choix.c" "$d/sounds/tests/"
	mkdir -p "$d/notifyd/tests"
	cp "$SRC/scripts/test-mpris-faux-lecteur.c" "$d/notifyd/tests/"
	mkdir -p "$d/core/tests"
	cp "$SRC/scripts/test-ztmetro-texte-brut.c" "$d/core/tests/"
	cat > "$d/zt-tests.mk" <<'MK'
# cibles des essais du Store et de Paramètres (scripts/test-ztmetro-patches.sh), après le Makefile
LIGNES_SRC = store/tests/test-ztstore-lignes.c $(filter-out store/ztstore.c,$(STORE))
REFUS_SRC = store/tests/test-ztstore-refus.c $(filter-out store/ztstore.c store/install.c,$(STORE))
MDP_SRC = store/tests/test-ztstore-mdp.c $(filter-out store/ztstore.c,$(STORE))
# le binaire de chaque cible : $(ZT_DIR)/<cible>$(ZT_SUFFIX) (cibles .PHONY, en parallèle avec make -j)
ZT_OUT = $(ZT_DIR)/$@$(ZT_SUFFIX)
.PHONY: zt-lignes zt-refus zt-mdp zt-mdp-param zt-camera zt-volume zt-sons zt-sons-choix zt-mpris zt-brut
# 0124 : le texte des personnes jamais traduit (le cœur seul)
zt-brut: $(CORE_DEPS)
	$(APP_BUILD) -o $(ZT_OUT) core/tests/test-ztmetro-texte-brut.c $(CORE) $(APP_LIBS)
zt-lignes zt-refus zt-mdp: $(CORE_DEPS)
	$(APP_BUILD) -DHAVE_RSVG $(shell pkg-config --cflags $(STORE_PKGS)) -o $(ZT_OUT) \
		$(if $(filter zt-lignes,$@),$(LIGNES_SRC),$(if $(filter zt-mdp,$@),$(MDP_SRC),$(REFUS_SRC))) $(CORE) $(APP_LIBS) \
		$(shell pkg-config --libs $(STORE_PKGS)) -lpthread
# 0011 : Paramètres, comme settings/ztsettings du Makefile
zt-mdp-param: $(CORE_DEPS)
	$(APP_BUILD) $(shell pkg-config --cflags fontconfig libsystemd) -o $(ZT_OUT) settings/tests/test-ztsettings-mdp.c zbt/bt.c $(CORE) $(APP_LIBS) \
		$(shell pkg-config --libs fontconfig libsystemd)
# 0035 : Paramètres, les curseurs de volume lâchés (comme zt-mdp-param)
zt-volume: $(CORE_DEPS)
	$(APP_BUILD) $(shell pkg-config --cflags fontconfig libsystemd) -o $(ZT_OUT) settings/tests/test-ztsettings-volume.c zbt/bt.c $(CORE) $(APP_LIBS) \
		$(shell pkg-config --libs fontconfig libsystemd)
# 0044 : ztos-sounds, le son du câble (charger.wav, ou pip.wav), comme sounds/ztos-sounds
zt-sons:
	$(CC) $(CFLAGS) $(shell pkg-config --cflags libpulse) -o $(ZT_OUT) sounds/tests/test-ztos-sounds-charger.c \
		$(shell pkg-config --libs libpulse) -lm
# 0049 : ztos-sounds, les sons choisis (config, « reload », « sounds-ready »), comme zt-sons
zt-sons-choix:
	$(CC) $(CFLAGS) $(shell pkg-config --cflags libpulse) -o $(ZT_OUT) sounds/tests/test-ztos-sounds-choix.c \
		$(shell pkg-config --libs libpulse) -lm
# 0046 : le faux lecteur MPRIS (GDBus : sd-bus ne se connecte pas sous qemu-user)
zt-mpris:
	$(CC) $(CFLAGS) $(shell pkg-config --cflags gio-unix-2.0) -o $(ZT_OUT) notifyd/tests/test-mpris-faux-lecteur.c \
		$(shell pkg-config --libs gio-unix-2.0)
# 0013 : l'essai de ztCamera de beyondx (camera/test-camera.c), comme camera/ztcamera
zt-camera: $(CORE_DEPS)
	$(APP_BUILD) -o $(ZT_OUT) camera/test-camera.c $(CORE) $(APP_LIBS)
MK
done
# un faux systemctl qui répond comme le vrai (test-ztstore-refus.c)
mkdir -p "$T/fakesysctl"
cat > "$T/fakesysctl/systemctl" <<'SC'
#!/bin/sh
u=$3
case $FAUX_SYSTEMCTL in
absent) echo "Failed to start $u: Unit $u not found." >&2; exit 5 ;;
refuse) echo "Failed to start $u: Access denied" >&2; exit 4 ;;
autre) echo "Failed to start $u: Transaction is destructive." >&2; exit 1 ;;
muet) exit 3 ;;
esac
exit 0
SC
chmod 755 "$T/fakesysctl/systemctl"
fi	# (fin de la préparation des essais zt-*, sautée en --zbatt-seul)
echo "SEUL=$SEUL" > "$T/inner.sh"
cat >> "$T/inner.sh" <<'INNER'
set -eu
cd /tmp/zt/src
# \" : make passe CFLAGS au shell de la recette, qui ôte une couche de guillemets
D='-DZT_DT_MODEL=\"/tmp/zt/fake/model\" -DZT_OS_RELEASE=\"/tmp/zt/fake/os-release\" -DZT_OS_RELEASE_LIB=\"/tmp/zt/fake/lib-os-release\" -DZT_HW_ROOT=\"/tmp/zt/hw\" -DZT_COMPONENTS=\"/tmp/zt/components\"'
# -j : tous les cœurs ; -O (--output-sync=target) : la sortie de chaque cible
# d'un seul bloc, jamais mêlée à une autre (journaux d'avertissements lisibles)
J="-j$(nproc) --output-sync=target"
r() { ZT_ABOUT_REPO=1 ZT_RENDER_HEIGHT=$3 ./settings/ztsettings --render "$1" "/tmp/zt/png/$2.png" > /dev/null 2>&1; }
# lot E : le /run/zbatt produit par zbatt-pub (ZBATT_RUN, test-zbatt-pub.sh),
# sans cpufreq comme sur le S10
zbattpub_rendus() {
	rm -rf /tmp/zt/hw/sys/devices/system/cpu/cpufreq/policy0 /tmp/zt/hw/run/zbatt
	mkdir -p /tmp/zt/hw/run
	cp -r /tmp/zt/zbattpub /tmp/zt/hw/run/zbatt
	r battery battery-zbattpub 900
	r main main-zbattpub 1500
	./devtest/zrndevtest --render sensors /tmp/zt/png/devtest-sensors-zbattpub.png > /dev/null 2>&1
	./devices/ztdevices --render devices /tmp/zt/png/devices-zbattpub.png > /dev/null 2>&1
}
# --zbatt-seul : les trois programmes des rendus *-zbattpub, et ces rendus
# seulement, dans le même faux matériel et la même config (anglais) que plus bas
if [ "$SEUL" = 1 ]; then
	# shellcheck disable=SC2086 # $J : plusieurs options, voulu
	make -s $J CFLAGS="-O2 $D" settings/ztsettings devtest/zrndevtest devices/ztdevices \
		> /tmp/zt/build.log 2>&1 || { tail -n 30 /tmp/zt/build.log; exit 1; }
	export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run LANG=C.UTF-8
	mkdir -p "$XDG_RUNTIME_DIR"
	zbattpub_rendus
	exit 0
fi
# shellcheck disable=SC2086 # $J : plusieurs options, voulu
make -s $J CFLAGS="-O2 $D" settings/ztsettings splash/ztos-splash ztmetro devtest/zrndevtest devices/ztdevices power/ztpower \
	store/ztstore auth/ztos-polkit-agent camera/ztcamera phone/ztphone notifyd/ztnotifyd \
	> /tmp/zt/build.log 2>&1 || { tail -n 30 /tmp/zt/build.log; exit 1; }
# les mêmes, sans les correctifs : leurs avertissements servent de référence
# shellcheck disable=SC2086 # $J : plusieurs options, voulu
(cd /tmp/zt/orig && make -s $J CFLAGS="-O2" settings/ztsettings splash/ztos-splash devtest/zrndevtest devices/ztdevices power/ztpower \
	store/ztstore auth/ztos-polkit-agent camera/ztcamera phone/ztphone \
	> /tmp/zt/build-orig.log 2>&1) || { tail -n 30 /tmp/zt/build-orig.log; exit 1; }
# 0009, 0011, 0013 : les cinq essais en une commande (leurs sorties sont lues
# après, hors du chroot) ; binaires /tmp/zt/zt-lignes, zt-refus, zt-mdp,
# zt-mdp-param, zt-camera ; 0035 : zt-volume ; 0044 : zt-sons ; 0049 : zt-sons-choix
# shellcheck disable=SC2086 # $J : plusieurs options, voulu
make -s $J -f Makefile -f zt-tests.mk CFLAGS="-O2" ZT_DIR=/tmp/zt zt-lignes zt-refus zt-mdp zt-mdp-param zt-camera zt-volume zt-sons zt-sons-choix zt-mpris zt-brut \
	> /tmp/zt/build-zt.log 2>&1 || { grep -nF -e error -e "undefined reference" -e "***" /tmp/zt/build-zt.log | head -n 30; tail -n 40 /tmp/zt/build-zt.log; exit 1; }
# 0013 : l'essai de ztCamera (sans caméra, rien n'est écrit), dans son propre HOME
mkdir -p /tmp/zt/camtest/home
(cd /tmp/zt/camtest && HOME=/tmp/zt/camtest/home LANG=C.UTF-8 /tmp/zt/zt-camera > /tmp/zt/camera.out 2>&1) ||
	echo "code $?" >> /tmp/zt/camera.out
mkdir -p /tmp/zt/mdptest/home /tmp/zt/mdptest/run /tmp/zt/mdptest/phome
HOME=/tmp/zt/mdptest/home XDG_RUNTIME_DIR=/tmp/zt/mdptest/run LANG=fr_FR.UTF-8 \
	/tmp/zt/zt-mdp /tmp/zt/png > /tmp/zt/mdp.out 2>&1 || true
HOME=/tmp/zt/mdptest/phome LANG=C.UTF-8 /tmp/zt/zt-mdp-param > /tmp/zt/mdp-param.out 2>&1 || true
# 0035 : les curseurs de volume, avec un faux pw-play et un faux pactl
mkdir -p /tmp/zt/voltest
LANG=C.UTF-8 /tmp/zt/zt-volume /tmp/zt/voltest > /tmp/zt/volume.out 2>&1 || true
# 0124 : « test » et « yes » dessinés tels quels en français
rm -rf /tmp/zt/bruttest && mkdir -p /tmp/zt/bruttest
LANG=C.UTF-8 /tmp/zt/zt-brut /tmp/zt/bruttest > /tmp/zt/brut.out 2>&1 || true
# 0044 : le son du câble, sur les sons de la racine et deux dossiers d'essai
rm -rf /tmp/zt/sonstest && mkdir -p /tmp/zt/sonstest
LANG=C.UTF-8 /tmp/zt/zt-sons /tmp/zt/sonstest > /tmp/zt/sons.out 2>&1 || true
# 0049 : les sons choisis, sur de faux WAV (aucune durée des vrais supposée)
rm -rf /tmp/zt/choixtest && mkdir -p /tmp/zt/choixtest
LANG=C.UTF-8 /tmp/zt/zt-sons-choix /tmp/zt/choixtest > /tmp/zt/sons-choix.out 2>&1 || true
# shellcheck disable=SC2086 # $J : plusieurs options, voulu
(cd /tmp/zt/sans0009 && make -s $J -f Makefile -f zt-tests.mk CFLAGS="-O2" ZT_DIR=/tmp/zt ZT_SUFFIX=-sans0009 zt-lignes \
	> /tmp/zt/build-lignes-sans0009.log 2>&1) || { tail -n 30 /tmp/zt/build-lignes-sans0009.log; exit 1; }
mkdir -p /tmp/zt/storetest/run /tmp/zt/storetest/png
HOME=/tmp/zt/storetest/run XDG_RUNTIME_DIR=/tmp/zt/storetest/run LANG=C.UTF-8 \
	/tmp/zt/zt-lignes /tmp/zt/storetest/png > /tmp/zt/lignes.out 2>&1 || true
HOME=/tmp/zt/storetest/run XDG_RUNTIME_DIR=/tmp/zt/storetest/run LANG=C.UTF-8 \
	/tmp/zt/zt-lignes-sans0009 /tmp/zt/storetest/png > /tmp/zt/lignes-sans0009.out 2>&1 || true
HOME=/tmp/zt/storetest/run XDG_RUNTIME_DIR=/tmp/zt/storetest/run LANG=C.UTF-8 \
	/tmp/zt/zt-refus /tmp/zt/fakesysctl > /tmp/zt/refus.out 2>&1 || true
export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run LANG=C.UTF-8
mkdir -p "$XDG_RUNTIME_DIR"
C=$HOME/.config/ztmetro/config
r about about-en 1280
r main main-en 1500
r date date-en 900
# 0013 : ztCamera sans caméra (--render), en anglais ; la pellicule est vide
./camera/ztcamera --render /tmp/zt/png/ztcamera-sans-camera-en.png > /dev/null 2>&1
./splash/ztos-splash --png /tmp/zt/png/ztos-splash.png > /dev/null 2>&1
# le shell en --render dessine à l'échelle de la config : « auto » (0) sans
# écran ne donne que des PNG vides (déjà ainsi en b05e159). 4 = celle du S10
# (1440 px / 360 points). La découpe de la caméra n'est PAS essayée ici :
# --render rend la main avant load_cutout() (ztmetro.c, main) ; elle se
# vérifie sur le téléphone.
cp "$C" "$C.en"
echo 'scale = 4' >> "$C"
sh_render() {	# sh_render SUFFIXE
	rm -rf /tmp/zt/shell && mkdir -p /tmp/zt/shell
	./ztmetro --render /tmp/zt/shell > "/tmp/zt/png/ztmetro-render-$1.log" 2>&1 || true
	ls -l /tmp/zt/shell >> "/tmp/zt/png/ztmetro-render-$1.log"
	cp /tmp/zt/shell/splash.png "/tmp/zt/png/splash-$1.png" || true
}
sh_render en
cp /tmp/zt/shell/power-curtain-armed.png /tmp/zt/png/power-curtain-armed-0033-en.png || true	# 0033
# 0045 : allemand et anglais du Royaume-Uni (l'ouzbek retiré)
echo 'language = de' >> "$C"
r about about-de 1280
r date date-de 900
r audio audio-0049-de 1500	# 0049 : les listes de sons en allemand
sh_render de
cp "$C.en" "$C"
printf 'scale = 4\nlanguage = en-GB\n' >> "$C"
r date date-gb 900
sh_render gb
cp "$C.en" "$C"
# 0127 (revu le 2026-12-13) : la page du PIN, carte qui demande son code ;
# 500 points : ce qui reste au-dessus du clavier sur le S10 (868 points de
# haut) : « later » doit y être, sous le titre
printf 'sim=pin\nsim_pin=attente\nsim_retries=3\n' > /tmp/zt/statut-pin
ZT_CELL_STATUS=/tmp/zt/statut-pin r sim-pin sim-pin-en 868
ZT_CELL_STATUS=/tmp/zt/statut-pin r sim-pin sim-pin-en-clavier 500
# 0006 : date et région en français (« Heure automatique »)
echo 'language = fr' >> "$C"
ZT_CELL_STATUS=/tmp/zt/statut-pin r sim-pin sim-pin-fr 868
ZT_CELL_STATUS=/tmp/zt/statut-pin r sim-pin sim-pin-fr-clavier 500
r date date-fr 900
# 0006 : mises à jour dans « à propos de » (sans réseau : la seconde aussi
# inactive), thème sans « Style de l'interface »
r about about-fr 1500
r theme theme-fr 1100
cp "$C.en" "$C"
# lot D (0003) : le S10 tel que relevé, sans cpufreq, devfreq ni batterie
r main main-s10 1500
r cpu cpu-s10 900
r gpu gpu-s10 900
r vm vm-s10 900
r battery battery-s10 900
./devtest/zrndevtest --render sensors /tmp/zt/png/devtest-sensors-s10.png > /dev/null 2>&1
./devtest/zrndevtest --render hardware /tmp/zt/png/devtest-hardware-s10.png > /dev/null 2>&1
./devices/ztdevices --render devices /tmp/zt/png/devices-s10.png > /dev/null 2>&1
# 0006 : Gestion de l'énergie sans rien (tout « unknown »), page système de ZrnDevTest
./power/ztpower --render 0 /tmp/zt/png/power-s10.png > /dev/null 2>&1
./devtest/zrndevtest --render system /tmp/zt/png/devtest-system-s10.png > /dev/null 2>&1
# puis avec un policy0 de cpufreq et un /run/zbatt : la valeur lue s'affiche
P0=/tmp/zt/hw/sys/devices/system/cpu/cpufreq/policy0
mkdir -p "$P0" /tmp/zt/hw/run/zbatt
echo 1950000 > "$P0/scaling_cur_freq"
echo schedutil > "$P0/scaling_governor"
echo 64 > /tmp/zt/hw/run/zbatt/capacity
r cpu cpu-cpufreq 900
r main main-cpufreq 1500
r battery battery-zbatt 900
./devtest/zrndevtest --render sensors /tmp/zt/png/devtest-sensors-cpufreq.png > /dev/null 2>&1
# 0004 : /run/zbatt en charge à 4.21 V, puis plein, puis sans status ni
# voltage_now (« unknown » attendu), sans cpufreq comme sur le S10
rm -rf "$P0"
Z4=/tmp/zt/hw/run/zbatt
z4() {	# z4 SUFFIXE : les quatre pages
	r battery "battery-$1" 900
	r main "main-$1" 1500
	r cpu "cpu-$1" 900
	./devtest/zrndevtest --render sensors "/tmp/zt/png/devtest-sensors-$1.png" > /dev/null 2>&1
	./power/ztpower --render 0 "/tmp/zt/png/power-$1.png" > /dev/null 2>&1	# 0006
}
rm -rf "$Z4" && mkdir -p "$Z4"
echo 64 > "$Z4/capacity"; echo 4210000 > "$Z4/voltage_now"; echo 812500 > "$Z4/current_now"
echo 1 > "$Z4/online"; echo Charging > "$Z4/status"
z4 chg
echo 100 > "$Z4/capacity"; echo 4333906 > "$Z4/voltage_now"; echo 26562 > "$Z4/current_now"
echo Full > "$Z4/status"
z4 full
rm "$Z4/status" "$Z4/voltage_now"
z4 sans
rm -rf "$Z4"
# lot E : le /run/zbatt produit par zbatt-pub (zbattpub_rendus, plus haut)
if [ -d /tmp/zt/zbattpub ]; then zbattpub_rendus; fi
# 0006 (« À régler » 20) : le S10 (1440 x 3040 px) à scale 4.0 (360 x 760
# points) et 3.5 (411 x 869), en français : l'accueil entier, le centre de
# notifications, Paramètres et date et région (zone de l'app : 76 points de
# moins, barres d'état et de navigation). Les apps sont dessinées à 4 pixels
# par point, comme sur le téléphone (le shell les réduit à 3.5).
for sc in 4.0 3.5; do
	case $sc in 4.0) W=360 H=760 ;; 3.5) W=411 H=869 ;; esac
	cp "$C.en" "$C"
	printf 'language = fr\nscale = %s\n' "$sc" >> "$C"
	rm -rf /tmp/zt/shell && mkdir -p /tmp/zt/shell
	ZTMETRO_RENDER_SIZE=${W}x$H ./ztmetro --render /tmp/zt/shell > "/tmp/zt/png/scale-$sc.log" 2>&1 || true
	cp /tmp/zt/shell/start-full.png "/tmp/zt/png/scale-$sc-accueil.png" || true
	cp /tmp/zt/shell/shade.png "/tmp/zt/png/scale-$sc-notifications.png" || true
	cp /tmp/zt/shell/keyboard.png "/tmp/zt/png/scale-$sc-clavier.png" || true	# 0007 : AZERTY en français
	ZMC_RENDER_WIDTH=$W ZT_RENDER_HEIGHT=$((H - 76)) ./settings/ztsettings --render main "/tmp/zt/png/scale-$sc-parametres.png" > /dev/null 2>&1
	ZMC_RENDER_WIDTH=$W ZT_RENDER_HEIGHT=$((H - 76)) ./settings/ztsettings --render date "/tmp/zt/png/scale-$sc-date-region.png" > /dev/null 2>&1
done
cp "$C.en" "$C"
# 0007 : Paramètres > Wi-Fi en français avec un faux nmcli : « Maison » a deux
# points d'accès, la marque d'usage sur le second, et c'est la connexion
# active (« connecté » attendu) ; un réseau caché (SSID vide) n'apparaît pas ;
# puis la page « réseau caché » ; puis « à propos de » avec la ligne Noyau
mkdir -p /tmp/zt/fakebin
cat > /tmp/zt/fakebin/nmcli <<'NM'
#!/bin/sh
case "$*" in
"radio wifi") echo enabled ;;
"-t -f IN-USE,SSID,SIGNAL,SECURITY device wifi list") printf ' :Maison:80:WPA2\n*:Maison:62:WPA2\n :Voisin:40:WPA2\n ::55:WPA2\n' ;;
"-t -f NAME connection show") printf 'Maison\nusb0\n' ;;
"-t -f NAME,TYPE connection show --active") printf 'Maison:802-11-wireless\nusb0:802-3-ethernet\n' ;;
"-t -f TYPE,STATE,CONNECTION device") printf 'wifi:connected:Maison\nethernet:unmanaged:\n' ;;
esac
NM
chmod 755 /tmp/zt/fakebin/nmcli
echo 'language = fr' >> "$C"
PATH=/tmp/zt/fakebin:$PATH r wifi wifi-fr 1100
PATH=/tmp/zt/fakebin:$PATH r wifihidden wifi-cache-fr 1100
r about about-fr-0007 1500
# 0007 : thème (titres des téléchargements), sonneries + sons et vibrations
# (sans pilote : « pas encore disponible »), clavier (choix de disposition)
r theme theme-fr-0007 1600
r audio audio-fr 1300
r haptics haptics-fr 1300
r keyboard keyboard-fr 900
# 0027 : sélecteur du verrouillage (« comme l'accueil » pris) ; rideau du menu
# marche/arrêt sur la photo du verrouillage (le shell à l'échelle du S10,
# config remise ensuite)
r lock-wallpapers lock-wallpapers-0027-fr 900
cp "$C" "$C.0027"
echo 'scale = 4' >> "$C"
rm -rf /tmp/zt/shell && mkdir -p /tmp/zt/shell
ZTMETRO_WALL=/usr/local/share/backgrounds/ztos/Koinot/01.jpg ./ztmetro --render /tmp/zt/shell \
	> /tmp/zt/png/ztmetro-render-0027.log 2>&1 || true
cp /tmp/zt/shell/power-curtain.png /tmp/zt/png/power-curtain-0027-fr.png || true
cp /tmp/zt/shell/power-curtain-armed.png /tmp/zt/png/power-curtain-armed-0033-fr.png || true	# 0033 : armé, sur la photo
cp /tmp/zt/shell/shade.png /tmp/zt/png/shade-0112-fr.png || true	# 0112 : le curseur sous les actions rapides
cp "$C.0027" "$C"
# 0111 : aperçu d'un fond, les deux formes de l'accueil et le verrouillage
# (la hauteur d'une page de Paramètres à l'échelle 4 : 2928 pixels)
for f in tiles photo; do
	ZT_RENDER_PREVIEW=/usr/local/share/backgrounds/ztos/Koinot/01.jpg ZT_RENDER_PREVIEW_FORM=$f ZT_RENDER_HEIGHT=732 \
		./settings/ztsettings --render wallpaper-preview "/tmp/zt/png/wallpaper-preview-$f-0111-fr.png" > /dev/null 2>&1 || true
done
ZT_RENDER_PREVIEW=/usr/local/share/backgrounds/ztos/Koinot/01.jpg ZT_RENDER_HEIGHT=732 \
	./settings/ztsettings --render lock-wallpaper-preview /tmp/zt/png/lock-wallpaper-preview-0111-fr.png > /dev/null 2>&1 || true
r quick quick-0112-fr 1300	# 0112 : « Luminosité » plus proposée
# 0013 : ztCamera sans caméra en français ; les tests de développement de
# Paramètres sans « Vignettes de démo » ni DemoLoop
./camera/ztcamera --render /tmp/zt/png/ztcamera-sans-camera-fr.png > /dev/null 2>&1
r dev developer-0013-fr 900
# 0032 : la page barre de navigation, avec la liste « Bouton Bixby »
r navigation navigation-0032-fr 900
# 0039 : la page « thème », l'entrée « barre de navigation » sous les colonnes
r theme theme-0039-fr 900
# 0049 : les listes de sons (sonneries + sons ; thème), avec des choix autres
# que les défauts (son de notification son02, démarrage « aucun »)
cp "$C" "$C.0049"
printf 'notify_sound = son02\nboot_sound = none\n' >> "$C"
r audio audio-0049-fr 1500
r theme theme-0049-fr 1000
cp "$C.0049" "$C"
# 0034 : les titres du sélecteur (foot, ztfiles, org.gnome.Maps, ZTPHONE),
# avec une liste d'applis de ztapps à part (XDG_CACHE_HOME) ; à l'échelle du S10
# 0036 : du même rendu, le centre de contrôle avec ses cartes (shade-notes) ;
# le journal du rendu dit où tombe un toucher sur chaque carte et ce qu'il ouvre
mkdir -p /tmp/zt/cache0034/ztmetro
printf '%s\n' 'Foot|-|foot|/usr/share/applications/foot.desktop' \
	'Files|-|ztfiles|/usr/local/share/applications/ztfiles.desktop' \
	'Phone|-|ztphone|/usr/local/share/applications/ztphone.desktop' \
	'Store|-|ztstore|/usr/local/share/applications/ztstore.desktop' \
	'Messages|-|ztmessages|/usr/local/share/applications/ztmessages.desktop' > /tmp/zt/cache0034/ztmetro/apps
cp "$C" "$C.0034"
echo 'scale = 4' >> "$C"
rm -rf /tmp/zt/shell && mkdir -p /tmp/zt/shell
# (0038 : le menu de la liste rendu pour « Foot », nommé : la liste est triée par
# le nom affiché, « Files » viendrait avant)
XDG_CACHE_HOME=/tmp/zt/cache0034 ZTMETRO_MENU_APP=Foot ./ztmetro --render /tmp/zt/shell > /tmp/zt/png/ztmetro-render-0034.log 2>&1 || true
cp /tmp/zt/shell/switcher-titles.png /tmp/zt/png/switcher-titles-0034-fr.png || true
cp /tmp/zt/shell/shade-notes.png /tmp/zt/png/shade-notes-0036-fr.png || true
# 0037 : du même rendu, la carte après une capture et l'écran de rognage
# (start-full.png comme capture), mis sur l'image
cp /tmp/zt/shell/shot-card-full.png /tmp/zt/png/shot-card-full-0037-fr.png || true
cp /tmp/zt/shell/shot-crop-full.png /tmp/zt/png/shot-crop-full-0037-fr.png || true
# 0038 : du même rendu, le menu d'une ligne de la liste (Foot : épingler,
# infos de l'appli, désinstaller) ; le journal dit la ligne sous un doigt
cp /tmp/zt/shell/list-menu.png /tmp/zt/png/list-menu-0038-fr.png || true
# 0040 : du même rendu, le clavier sous le verrou des majuscules
cp /tmp/zt/shell/keyboard-caps.png /tmp/zt/png/keyboard-caps-0040-fr.png || true
cp "$C.0034" "$C"
# 0038 : la page d'une appli dans Paramètres, avec un dossier personnel et une
# liste d'applis à part : foot (paquet de la racine, ~/.config/foot et
# ~/.cache/foot), une appli Waydroid, et les journaux de foot (un faux
# ztmetro.log : deux lignes de foot, une de ztfiles)
A38=/tmp/zt/apptest
mkdir -p $A38/cache/ztmetro $A38/home/.config/foot $A38/home/.cache/foot $A38/home/.local/state
printf '%s\n' 'Foot|-|foot|/usr/share/applications/foot.desktop' \
	'Maps|-|ztos-android launch org.example.maps|/usr/share/applications/waydroid.org.example.maps.desktop' > $A38/cache/ztmetro/apps
printf 'font=monospace:size=9\n' > $A38/home/.config/foot/foot.ini
head -c 300000 /dev/zero > $A38/home/.cache/foot/glyphs
# sa taille comme du la compte ici (le dossier compté ou non selon le système
# de fichiers : 300 Kio sur ext4, 296 sur tmpfs), lue par le contrôle du rendu
du -sk $A38/home/.cache/foot | cut -f1 > /tmp/zt/png/cache-foot-0038.kib
printf '%s\n' '00:00:02.100 [INFO] [ztmetro.c:9430] launch: foot' 'foot: config: foot.ini:1: font: size 9' \
	'ztfiles: opened ~/Pictures' > $A38/home/.local/state/ztmetro.log
mkdir -p $A38/home/.config/ztmetro && cp "$C" $A38/home/.config/ztmetro/config
while read -r page id out; do
	HOME=$A38/home XDG_CACHE_HOME=$A38/cache ZT_RENDER_APP=$id ZT_RENDER_HEIGHT=1400 \
		./settings/ztsettings --render "$page" "/tmp/zt/png/$out.png" > "/tmp/zt/png/$out.log" 2>&1 || true
done <<'APPS38'
app foot app-foot-0038-fr
app waydroid.org.example.maps app-waydroid-0038-fr
app-logs foot app-logs-foot-0038-fr
APPS38
# 0038 : « vider le cache » fait (ZT_RENDER_CLEAR), dans un dossier personnel
# jetable : ~/.cache/foot (à effacer), ~/.config/foot, ~/outside et un lien
# ~/.cache/lnk vers lui (l'appli « lnk ») ; seul ~/.cache/foot doit partir
V38=$(mktemp -d /tmp/zt/clear38.XXXXXX)
mkdir -p $V38/cache/ztmetro $V38/home/.cache/foot $V38/home/.config/foot $V38/home/outside $V38/home/.config/ztmetro
printf '%s\n' 'Foot|-|foot|/usr/share/applications/foot.desktop' 'Lien|-|lnk|/usr/share/applications/lnk.desktop' \
	> $V38/cache/ztmetro/apps
echo x > $V38/home/.cache/foot/glyphs; echo x > $V38/home/.config/foot/foot.ini; echo x > $V38/home/outside/keep.txt
ln -s ../outside $V38/home/.cache/lnk
cp "$C" $V38/home/.config/ztmetro/config
for id in foot lnk; do
	HOME=$V38/home XDG_CACHE_HOME=$V38/cache ZT_RENDER_APP=$id ZT_RENDER_CLEAR=1 \
		./settings/ztsettings --render app /tmp/zt/png/clear-$id-0038.png > /tmp/zt/png/clear-$id-0038.log 2>&1 || true
done
{
	[ ! -e $V38/home/.cache/foot ] && echo 'cache de foot effacé'
	[ -f $V38/home/.config/foot/foot.ini ] && echo 'réglages de foot gardés'
	[ -L $V38/home/.cache/lnk ] && echo 'lien gardé'
	[ -f $V38/home/outside/keep.txt ] && echo 'dossier hors de ~/.cache gardé'
	[ -d $V38/home/.cache ] && echo '~/.cache gardé'
} > /tmp/zt/png/clear-0038.out 2>&1 || true
# 0009 : le Store en français, avec les bases pacman de la racine : Installés
# (mises à jour « Pas encore disponible », sans bouton) ; détails de firefox,
# pas installé (« installer ») ; détails de foot, installé avec son .desktop
# (« ouvrir », « supprimer »)
./store/ztstore --render installed /tmp/zt/png/store-installes-fr.png > /dev/null 2>&1 || true
./store/ztstore --render detail /tmp/zt/png/store-firefox-fr.png firefox > /dev/null 2>&1 || true
./store/ztstore --render detail /tmp/zt/png/store-foot-fr.png foot > /dev/null 2>&1 || true
# 0011 : la page « mot de passe » de Paramètres avec le marqueur (sa note)
mkdir -p "$HOME/.config/ztos"
: > "$HOME/.config/ztos/mot-de-passe-a-changer"
r password password-mdp-fr 900
rm -f "$HOME/.config/ztos/mot-de-passe-a-changer"
# 0012 : Appareils et services en français, sur le faux matériel. « rien » :
# aucune preuve (le /run/zbatt des essais précédents mis de côté, rendu
# ensuite) ; « tout » : panfrost et s6sy761 liés, zbatt, zson-b1lte.charge et
# zchg en réel (/run/zchg.pid, que zchg n'écrit qu'avec zboot.chg=man ou on,
# et le processus de ce pid, dont la cmdline contient zchg) ; « perime » : le
# fichier resté, processus absent (kill -9) ; « autre » : le pid repris par un
# autre programme ; « sim » : pas de /run/zchg.pid (simulation). Ces trois
# derniers : « charge pas encore pilotée par ztOS ». Les services, sans
# systemd ici : seuls les programmes de la session ont un état.
H12=/tmp/zt/hw
[ ! -e $H12/run/zbatt ] || mv $H12/run/zbatt $H12/run/zbatt.0012
./devices/ztdevices --render devices /tmp/zt/png/devices-0012-rien-fr.png > /dev/null 2>&1
mkdir -p $H12/sys/bus/platform/drivers/panfrost/18500000.gpu $H12/sys/bus/i2c/drivers/s6sy761/1-0048 \
	$H12/run/zbatt
echo 64 > $H12/run/zbatt/capacity
: > $H12/run/zson-b1lte.charge
echo 1234 > $H12/run/zchg.pid
mkdir -p $H12/proc/1234
printf '/bin/sh\0/usr/local/bin/zchg\0' > $H12/proc/1234/cmdline
./devices/ztdevices --render devices /tmp/zt/png/devices-0012-tout-fr.png > /dev/null 2>&1
rm -rf $H12/proc/1234
./devices/ztdevices --render devices /tmp/zt/png/devices-0012-perime-fr.png > /dev/null 2>&1
mkdir -p $H12/proc/1234
printf 'sleep\0''30\0' > $H12/proc/1234/cmdline
./devices/ztdevices --render devices /tmp/zt/png/devices-0012-autre-fr.png > /dev/null 2>&1
rm -rf $H12/proc/1234 $H12/run/zchg.pid
./devices/ztdevices --render devices /tmp/zt/png/devices-0012-sim-fr.png > /dev/null 2>&1
./devices/ztdevices --render services /tmp/zt/png/services-0012-fr.png > /dev/null 2>&1
rm -rf $H12/sys/bus $H12/run/zbatt $H12/run/zson-b1lte.charge
[ ! -e $H12/run/zbatt.0012 ] || mv $H12/run/zbatt.0012 $H12/run/zbatt
cp "$C.en" "$C"
rm -f /tmp/zt/fake/model /tmp/zt/fake/os-release
r about about-absents 1280
r main main-absents 1500
# 0046 : un faux lecteur MPRIS sur un bus de session à lui ; ztnotifyd
# --media-once le lit par playerctl et envoie sa ligne au tube du shell ; le
# shell en --render avec elle (ZTMETRO_MEDIA) : centre de contrôle, écran
# verrouillé, bandeau du volume ; ses trois boutons partent par playerctl -p
cat > /tmp/zt/mpris-chaine.sh <<'MP'
set -u
M=/tmp/zt/mpris
mkdir -p $M
export PATH=/tmp/zt/playerctl/usr/bin:$PATH LD_LIBRARY_PATH=/tmp/zt/playerctl/usr/lib
rm -f $XDG_RUNTIME_DIR/ztmetro.ctl && mkfifo $XDG_RUNTIME_DIR/ztmetro.ctl
exec 3<>$XDG_RUNTIME_DIR/ztmetro.ctl
timeout 90 cat <&3 > $M/ctl.txt &
CAT=$!
timeout 60 /tmp/zt/zt-mpris $M/lecteur.log 60 &
F=$!
for i in 1 2 3 4 5 6 7 8 9 10; do grep -q pret $M/lecteur.log 2>/dev/null && break; sleep 1; done
timeout 10 playerctl -a metadata --format '{{playerInstance}} {{status}} {{title}} / {{artist}}' > $M/playerctl.out 2>&1
timeout 20 ./notifyd/ztnotifyd --media-once > $M/notifyd.log 2>&1
sleep 0.5
L=$(grep '^media ' $M/ctl.txt | tail -n 1)
rm -rf /tmp/zt/shell && mkdir -p /tmp/zt/shell
ZTMETRO_MEDIA="${L#media }" timeout 120 ./ztmetro --render /tmp/zt/shell > /tmp/zt/png/ztmetro-render-0046.log 2>&1 || true
sleep 3
kill $F $CAT 2>/dev/null
for f in shade-media lock-media volume-media lock; do cp /tmp/zt/shell/$f.png /tmp/zt/png/$f-0046-fr.png 2>/dev/null || true; done
MP
rm -rf /tmp/zt/mpris
cp "$C.en" "$C"
printf 'scale = 4\nlanguage = fr\n' >> "$C"
timeout 300 dbus-run-session -- sh /tmp/zt/mpris-chaine.sh > /tmp/zt/mpris-chaine.log 2>&1 || true
cp "$C.en" "$C"
INNER
unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS'
set -eu
R=$1 T=$2
mount --bind "$R" "$R"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
mount --bind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin /bin/sh /tmp/zt/inner.sh
NS
# --zbatt-seul : les trois programmes compilés, les quatre rendus *-zbattpub
if [ "$SEUL" = 1 ]; then
	for b in settings/ztsettings devtest/zrndevtest devices/ztdevices; do
		check "compilé : $b" test -x "$Z/$b"
	done
	for f in battery-zbattpub main-zbattpub devtest-sensors-zbattpub devices-zbattpub; do
		check "rendu $f.png (zbatt-pub)" test -s "$T/png/$f.png"
	done
	mkdir -p "$OUT"
	cp "$T"/png/*-zbattpub.png "$OUT/" 2>/dev/null || true
	echo "rendus : $OUT"
	echo "== $ok OK, $ko KO (--zbatt-seul)"
	[ "$ko" = 0 ]; exit
fi
# avertissements de ztsettings et ztos-splash, numéros de ligne ôtés : les
# correctifs ne doivent en ajouter aucun (ztsettings en a déjà en b05e159)
warns() { grep -E '(warning|error):' "$1" | sed -E 's/:[0-9]+:[0-9]+:/:/' | sort; }
# (seuls ceux de settings/, splash/, devtest/, devices/, core/ et, depuis
# 0013, camera/, depuis 0025, phone/ : ztmetro n'est pas dans la référence)
warns "$T/build-orig.log" | grep -E '^(settings|splash|devtest|devices|power|core|store|auth|camera|phone)/' > "$T/w-orig" || true
warns "$T/build.log" | grep -E '^(settings|splash|devtest|devices|power|core|store|auth|camera|phone)/' > "$T/w-new" || true
if comm -13 "$T/w-orig" "$T/w-new" | grep -q .; then
	fail "avertissements nouveaux :"; comm -13 "$T/w-orig" "$T/w-new"
else
	pass "aucun avertissement nouveau ($(wc -l < "$T/w-orig") dans b05e159, $(wc -l < "$T/w-new") après)"
fi
check "ztmetro compilé" test -x "$Z/ztmetro"
# 0009 et 0010 : le Store et l'agent compilés ; les essais du Store
check "0009 : le Store compilé" test -x "$Z/store/ztstore"
check "0010 : l'agent polkit compilé" test -x "$Z/auth/ztos-polkit-agent"
check "0013 : ztCamera compilée" test -x "$Z/camera/ztcamera"
check "0025 : ztphone compilé (0001 à 0025)" test -x "$Z/phone/ztphone"
for o in lignes refus lignes-sans0009 mdp mdp-param camera volume; do
	sed "s/^/    [$o] /" "$T/$o.out"
done
check "0009 : essai des lignes : 4 OK, 0 KO" grep -qx '== 4 OK, 0 KO' "$T/lignes.out"
check "0009 : essai des refus de systemctl : 11 OK, 0 KO" grep -qx '== 11 OK, 0 KO' "$T/refus.out"
check "0011 : essai du Store avec le marqueur : 20 OK, 0 KO" grep -qx '== 20 OK, 0 KO' "$T/mdp.out"
check "0011 : essai de Paramètres (marqueur effacé par ztos-passwd réussi) : 7 OK, 0 KO" grep -qx '== 7 OK, 0 KO' "$T/mdp-param.out"
check "0035 : essai des curseurs de volume (faux pw-play et pactl, coupure à 3 s) : 12 OK, 0 KO" grep -qx '== 12 OK, 0 KO' "$T/volume.out"
check "0124 : « test » et « yes » jamais traduits par les variantes _raw (essai du cœur, en français) : 8 OK, 0 KO" grep -qx '== 8 OK, 0 KO' "$T/brut.out"
# (tests-051 : 11 contrôles ; sur la racine, le son 23 est choix/son02.wav, défaut de 0049)
check "0044 : ztos-sounds, son 23 : son02 sur la racine, charger.wav s'il se lit (1,5 s entière), sinon le pip ; touches coupées comme avant : 11 OK, 0 KO" grep -qx '== 11 OK, 0 KO' "$T/sons.out"
sed "s/^/    [sons-choix] /" "$T/sons-choix.out"
check "0049 : ztos-sounds, sons choisis (défauts, config, « none », absents, « reload », « sounds-ready ») : 22 OK, 0 KO" \
	grep -qx '== 22 OK, 0 KO' "$T/sons-choix.out"
# 0013 : l'essai de ztCamera passe en entier (ses assert arrêtent tout au premier écart)
check "0013 : essai de ztCamera : sans caméra rien n'est écrit, le bouton vidéo ne fait rien ; le reste comme b05e159" bash -c 	'grep -qxF "camera: release coordinates and drag cancellation passed" "$1" &&
	 grep -qxF "camera: nothing written with no camera, padded YUYV, capture names, write failure passed" "$1" &&
	 ! grep -q "^code " "$1"' _ "$T/camera.out"
# sans 0009, l'essai reproduit le défaut vu par x13alx : le paquet du bandeau
check "sans 0009, l'essai des lignes reproduit le défaut de la 0.3 (aur-sync-vote ouvert)" \
	bash -c 'grep -qF "KO  appui sur la ligne 0 de la recherche : aur-sync-vote ouvert" "$1" && grep -qx "== 3 OK, 1 KO" "$1"' _ "$T/lignes-sans0009.out"
for f in about-en main-en splash-en ztos-splash about-de splash-de splash-gb about-absents main-absents \
		main-s10 cpu-s10 gpu-s10 vm-s10 battery-s10 devtest-sensors-s10 devtest-hardware-s10 devices-s10 \
		cpu-cpufreq main-cpufreq battery-zbatt devtest-sensors-cpufreq \
		battery-chg main-chg cpu-chg devtest-sensors-chg battery-full main-full cpu-full devtest-sensors-full \
		battery-sans main-sans cpu-sans devtest-sensors-sans \
		date-en date-de date-gb date-fr about-fr theme-fr power-s10 devtest-system-s10 power-chg power-full power-sans \
		scale-4.0-accueil scale-4.0-notifications scale-4.0-parametres scale-4.0-date-region \
		scale-3.5-accueil scale-3.5-notifications scale-3.5-parametres scale-3.5-date-region \
		wifi-fr wifi-cache-fr about-fr-0007 theme-fr-0007 audio-fr haptics-fr keyboard-fr \
		scale-4.0-clavier scale-3.5-clavier store-installes-fr store-firefox-fr store-foot-fr \
		store-mdp password-mdp-fr devices-0012-rien-fr devices-0012-tout-fr \
		devices-0012-perime-fr devices-0012-autre-fr devices-0012-sim-fr services-0012-fr 		ztcamera-sans-camera-en ztcamera-sans-camera-fr developer-0013-fr \
		lock-wallpapers-0027-fr power-curtain-0027-fr navigation-0032-fr \
		power-curtain-armed-0033-en power-curtain-armed-0033-fr theme-0039-fr switcher-titles-0034-fr \
		shade-notes-0036-fr shot-card-full-0037-fr shot-crop-full-0037-fr list-menu-0038-fr \
		app-foot-0038-fr app-waydroid-0038-fr app-logs-foot-0038-fr keyboard-caps-0040-fr \
		audio-0049-fr theme-0049-fr audio-0049-de sim-pin-en sim-pin-en-clavier sim-pin-fr sim-pin-fr-clavier; do
	check "rendu $f.png" test -s "$T/png/$f.png"
done
# 0033 : les essais du geste du volet, dans le journal du rendu en anglais
G=$T/png/ztmetro-render-en.log
sed -n 's/^render: power gesture: /    [geste] /p' "$G"
geste() {	# geste <cas> <attendu> : la ligne du cas finit par l'attendu
	check "0033, geste : $1 -> $2" grep -qxF "render: power gesture: $1: $2" "$G"
}
check "0033, geste : 3 s, 5 mm de jeu (31.5 points sans dalle)" grep -qxF "render: power gesture: hold 3000 ms, play 5.0 mm = 31.5 points" "$G"
check "0033, geste : clignotement noir, image, noir, puis l'image" grep -qxF \
	"render: power gesture: blink: black 250 ms, picture 250 ms, black 250 ms, then the picture" "$G"
geste "held 3 s, still" "not armed before, armed while down, let go at 0%: back up, then armed"
geste "armed, then pulled past half" "armed before, armed while down, let go at 60%: reset and restart"
geste "held 3 s, moved within the play" "not armed before, armed while down, let go at 0%: back up, then armed"
geste "held 3 s, slid sideways past the play" "not armed before, not armed while down, let go at 0%: back up, then not armed"
geste "pulled down past the play before 3 s, let go past half" "not armed before, not armed while down, let go at 60%: power off"
geste "held 3 s, then pulled past half in the same touch" "not armed before, armed while down, let go at 60%: reset and restart"
geste "held 3 s, then pulled short of half in the same touch" "not armed before, armed while down, let go at 30%: back up, then not armed"
geste "after that, pulled past half" "not armed before, not armed while down, let go at 60%: power off"
geste "armed, pulled short of half and let back up" "armed before, armed while down, let go at 30%: back up, then not armed"
check "0033, geste : menu fermé -> désarmé" grep -qxF "render: power gesture: menu put away: not armed" "$G"
# 0037 : où tombe un doigt sur la carte (1 rogner, 2 fermer, 3 le reste, 0
# dehors) ; sur l'écran de rognage, ce qu'il saisit (1 gauche, 4 droite, 2 haut,
# 8 bas, 15 le cadre) et un glissement du bord gauche, poussé au-delà du droit
for l in 'card hits: picture 1 crop 1 close 2 text 3 outside 0' \
		'crop grabs: left 1 corner 12 middle 15 outside 0; left edge +40 points: +206 px (scale 0.1946), top kept; pushed past: 64 px wide'; do
	check "0037 : rendu : $l" grep -qF "render: $l" "$T/png/ztmetro-render-0034.log"
done
# 0038 : les lignes du menu sous un doigt (au-dessus, épingler, infos,
# désinstaller, en dessous) ; ce que la page de foot a lu dans la racine
check "0038 : rendu : menu de Foot, trois lignes, « infos » sur la deuxième" \
	grep -qF 'render: list menu "Foot": info "foot", 3 rows; rows at -1 0 1 2 -1' "$T/png/ztmetro-render-0034.log"
check "0038 : rendu : foot, paquet foot avec sa version et sa taille, deux dossiers" \
	grep -qE '^render: app foot: package "foot" version "[^"]+" size "[^"]+ KiB" folders 2$' "$T/png/app-foot-0038-fr.log"
k38=$(cat "$T/png/cache-foot-0038.kib" 2>/dev/null)
check "0038 : rendu : ~/.cache/foot, ${k38:-?} Kio (du, même système de fichiers)" \
	bash -c '[ -n "$1" ] && grep -qF "render: folder ~/.cache/foot $1 KiB" "$2"' _ "$k38" "$T/png/app-foot-0038-fr.log"
check "0038 : rendu : journaux de foot, ses deux lignes du journal de session (pas celle de ztfiles)" \
	grep -qE '^render: logs: journal [0-9]+, session 2$' "$T/png/app-logs-foot-0038-fr.log"
for l in 'cache de foot effacé' 'réglages de foot gardés' 'lien gardé' 'dossier hors de ~/.cache gardé' '~/.cache gardé'; do
	check "0038 : vider le cache : $l" grep -qxF "$l" "$T/png/clear-0038.out"
done
check "0038 : vider le cache : foot avait deux dossiers, il lui reste ~/.config/foot" bash -c \
	'grep -qF "render: before clearing: folders 2" "$1" && grep -qF "folders 1" "$1" && grep -qF "render: folder ~/.config/foot" "$1"' \
	_ "$T/png/clear-foot-0038.log"
check "0038 : vider le cache : le lien n'est pas même un dossier de l'appli" \
	grep -qF 'render: before clearing: folders 0' "$T/png/clear-lnk-0038.log"
# 0040 : maj et verrou (maj, verrou) pas à pas : un toucher, une lettre, deux
# touchers, une lettre, les symboles, les lettres, un toucher, deux touchers lents
check "0040 : rendu : les états de maj et du verrou, pas à pas" \
	grep -qF 'render: caps lock (shift, caps): tap 10, letter 00, double tap 11, letter 11, symbols 01, letters 11, tap 00, slow taps 00' \
	"$T/png/ztmetro-render-0034.log"
# 0044 : le câble pas à pas : le démarrage (gardé, muet), le même, branché,
# débranché et rebranché en moins de 3 s (muets), débranché plus tard
check "0044 : rendu : le câble, au démarrage muet, deux fois en 3 s une seule" \
	grep -qF 'render: cable: start first, same same, in sounded, out too soon, in too soon, out later sounded' \
	"$T/png/ztmetro-render-0034.log"
# 0049 : le son de démarrage pas à pas : prêt logo affiché, prêt de nouveau,
# 5 s après le logo, 5 s et 1 ms après, « aucun »
check "0049 : rendu : le son de démarrage, logo là ou 5 s après au plus, une fois, rien avec « aucun »" \
	grep -qF 'render: boot sound: logo up played, again already, 5 s after played, 5 s 1 ms after too late, none none chosen' \
	"$T/png/ztmetro-render-0034.log"
# 0045 : 14:05, 9:05 avec et sans AM/PM, le 6 décembre 2026 avec et sans
# l'année, puis les deux clés du Store, dans chaque langue (formats « auto »)
check "0045 : rendu : anglais, 12 heures et le mois d'abord" grep -qF \
	'render: formats en: "2:05 PM" "9:05 AM" "2:05" "12/6/26" "12/6" store "Installed" "Removed"' "$T/png/ztmetro-render-en.log"
check "0045 : rendu : anglais du Royaume-Uni, 24 heures et le jour d'abord" grep -qF \
	'render: formats en-GB: "14:05" "09:05" "14:05" "6/12/26" "6/12" store "Installed" "Removed"' "$T/png/ztmetro-render-gb.log"
check "0045 : rendu : allemand, 24 heures, la date avec des points" grep -qF \
	'render: formats de: "14:05" "09:05" "14:05" "6.12.26" "6.12." store "Installiert" "Entfernt"' "$T/png/ztmetro-render-de.log"
check "0045 : rendu : français, 24 heures et le jour d'abord" grep -qF \
	'render: formats fr: "14:05" "09:05" "14:05" "6/12/26" "6/12" store "Installé" "Supprimé"' "$T/png/ztmetro-render-0034.log"
# 0046 : la chaîne MPRIS, du faux lecteur aux boutons du shell
check "0046 : playerctl voit le faux lecteur (Playing, son titre)" \
	grep -qxF 'fauxlecteur Playing Gymnopédie n° 1 / Erik Satie' "$T/mpris/playerctl.out"
check "0046 : ztnotifyd --media-once envoie sa ligne au shell" \
	grep -qxF 'media Playing|Gymnopédie n° 1|Erik Satie|fauxlecteur' "$T/mpris/ctl.txt"
check "0046 : rendu : le shell la montre ; centre de contrôle 11 12 13, notifications 72 points plus bas ; verrou 0 1 2" \
	grep -qF 'render: media "Gymnopédie n° 1" "Erik Satie" player fauxlecteur playing 1; shade -1 11 12 13, notes from 72; lock 0 1 2' \
	"$T/png/ztmetro-render-0046.log"
check "0046 : rendu : sans lecteur, rien de montré (ni carte ni boutons)" \
	grep -qF 'render: media none: shown 0, shade -1, notes from 0' "$T/png/ztmetro-render-0046.log"
check "0046 : le faux lecteur a reçu précédent, lecture/pause et suivant (playerctl -p fauxlecteur)" bash -c \
	'[ "$(grep -vx pret "$1" | sort | tr "\n" " ")" = "Next PlayPause Previous " ]' _ "$T/mpris/lecteur.log"
for f in shade-media lock-media volume-media; do
	check "0046 : rendu $f-0046-fr.png" test -s "$T/png/$f-0046-fr.png"
done
check "0038 : rendu : l'appli Waydroid, ni paquet pacman ni dossier" \
	grep -qF 'render: app waydroid.org.example.maps: package "" version "" size "" folders 0' "$T/png/app-waydroid-0038-fr.log"
# 0036 : les touchers sur les cartes du rendu (corps : l'appli ; droite : la
# flèche, seulement sur les deux longues ; « System » n'ouvre rien)
for l in 'note 0 "Installed" body 20 arrow 40 opens "ztstore"' 'note 1 "Removed" body 21 arrow 21 opens "ztstore"' \
		'note 2 "x13alx" body 22 arrow 42 opens "ztmessages"' 'note 3 "Wi-Fi" body 23 arrow 23 opens "-"'; do
	check "0036 : rendu : $l" grep -qF "render: $l" "$T/png/ztmetro-render-0034.log"
done
# 0013 : le CONTENU des rendus de ztCamera (opaque, centre noir, texte clair au
# milieu, déclencheur grisé), pas seulement leur taille
for f in ztcamera-sans-camera-en ztcamera-sans-camera-fr; do
	python3 "$SRC/scripts/verif-rendu-ztcamera.py" "$T/png/$f.png" > "$T/verif-$f.out" 2>&1 || true
	sed "s/^/    [$f] /" "$T/verif-$f.out"
	check "0013 : $f.png : noir, « No camera available » au milieu, déclencheur grisé" \
		bash -c '! grep -q "^KO" "$1" && [ "$(grep -c "^OK" "$1")" = 4 ]' _ "$T/verif-$f.out"
done
if [ -n "${ZBATT_RUN:-}" ]; then
	for f in battery-zbattpub main-zbattpub devtest-sensors-zbattpub devices-zbattpub; do
		check "rendu $f.png (zbatt-pub)" test -s "$T/png/$f.png"
	done
fi
# le texte dessiné : chaque chaîne lue doit être dans le binaire tel quel, et
# les chemins de test dans le binaire de test seulement
check "ztsettings de test lit le faux modèle" grep -q /tmp/zt/fake/model "$Z/settings/ztsettings"
check "ztsettings de test lit le faux matériel" grep -q /tmp/zt/hw/proc/meminfo "$Z/settings/ztsettings"
check "0012 : ztdevices de test lit le components de la couche" grep -q /tmp/zt/components "$Z/devices/ztdevices"
check "0012 : ztdevices de test lit la preuve du son sous le faux matériel" grep -q /tmp/zt/hw/run/zson-b1lte.charge "$Z/devices/ztdevices"
check "0012 : ztdevices de test lit la preuve du chargeur sous le faux matériel" bash -c \
	'grep -q /tmp/zt/hw/run/zchg.pid "$1" && grep -q "/tmp/zt/hw/proc/%ld/cmdline" "$1"' _ "$Z/devices/ztdevices"
# les rendus du chargeur : « tout » diffère de « perime », « autre » et « sim »,
# qui sont identiques entre eux (même texte : charge pas encore pilotée)
P12=$T/png/devices-0012
check "0012 : rendu tout ≠ perime (pid périmé : pas de preuve)" bash -c '! cmp -s "$1-tout-fr.png" "$1-perime-fr.png"' _ "$P12"
check "0012 : rendu perime = sim (fichier resté sans zchg)" cmp -s "$P12-perime-fr.png" "$P12-sim-fr.png"
check "0012 : rendu autre = sim (pid repris par un autre programme)" cmp -s "$P12-autre-fr.png" "$P12-sim-fr.png"
mkdir -p "$OUT"
cp "$T"/png/*.png "$T"/png/*.log "$OUT/"
echo "rendus : $OUT"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
