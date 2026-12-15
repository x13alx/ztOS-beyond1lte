# La couche appareil du Galaxy S10 (beyond1lte, SM-G973F) pour ztOS, sur le
# modèle de devices/samsung-starlte/layer.sh (omonullos-beyondx b05e159,
# GPL-3.0) et de ce que scripts/build-beyondx-image.sh installe pour le S10 5G.
# Lancée (« . layer.sh ») par scripts/build-b1lte-image.sh, avec :
#   $R       la racine en construction
#   $DEVSRC  ce dossier (overlay/, packages.txt)
#   $DEVROOT le dépôt ztos-device-samsung-beyond1lte (kernel/beyond1lte, ...)
#   $BB      le busybox statique arm64 de l'initramfs (scripts/fetch-busybox.py)
#   step, ch, die   (afficher une étape, lancer dans la racine, arrêter)
#   dans_R, garde_copie, pas_lien  (écrire hors chroot sans sortir de $R : voir le script)
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 6 du plan d'installation).
# Complété le 2026-11-22 (après l'installation) : os-release de ztOS, découpe
# de la caméra, anglais par défaut, gadget USB du S10, retrait de
# 10-zboot-watchdog.conf.
#
# PREMIER DÉMARRAGE seulement : ni Wi-Fi, ni modem, ni son, ni GPU (rendu
# logiciel, étape 5), zchg en simulation. Depuis ztOS 0.3 (2026-11-24) : le
# Wi-Fi au démarrage, par zwlan-b1lte seulement (controle_wlan). Depuis ztOS
# 0.4 (2026-11-24) : le GPU, par zgpu-b1lte seulement (0.4 : simulation par
# défaut ; 0.4.1 : gpu.on, actif d'office) (controle_gpu). Depuis ztOS 0.4 : le son, par zson-b1lte seulement,
# ACTIVÉ d'office (décision 3), sa couche à part overlay-son, « Haut-parleurs »
# au début de chaque session (décision 2) (controle_son). Depuis ztOS 0.4 :
# le Store peut installer, sans les mises à jour de beyondx (controle_store) ;
# 99-ztos-alarm et zrn-pushd retirés, puis, sur l'image finie, controle_compte
# (metro, root verrouillé, sudo) et controle_acces (console série seule).
# Depuis le 2026-11-26 (correctif ztMETRO 0012, Appareils et services) : le
# fichier components du S10 (surcouche) à la place de celui du S9, relu par
# controle_components.
# Aucun micrologiciel Samsung et aucun
# identifiant : zvendor-firmware le copie du téléphone lui-même au démarrage.
# Les modules (ufs-exynos9820, et bx-decon depuis le 2026-12-03 par /bin/zdecon)
# sont chargés par l'initramfs et le restent après switch_root : aucun module
# dans cette racine pour l'instant. Avant le 2026-12-03, bx-decon n'était PAS
# chargé : l'écran était à simpledrm (docs/etudes/etude-cadence.md, section 7).

step "couche appareil : Galaxy S10 (beyond1lte)"
K=$DEVROOT/kernel/beyond1lte

# /etc/os-release est, sous Arch, un lien vers ../usr/lib/os-release : la
# surcouche de ztOS a écrit À TRAVERS lui (usr/lib/os-release dit omonullOS).
# Le nôtre est un vrai fichier (comme beyondx depuis sa 0.2.5), et
# usr/lib/os-release reçoit le même contenu.
pas_lien "$R/etc/os-release"
# Les tuiles de l'accueil (point 4, 2026-12-04) : celles de beyondx (b05e159,
# avec Welcome, Updates et gnome-terminal) sont REMPLACÉES par notre fichier
# de la surcouche, copiée juste après. Si celui de beyondx a changé, relire
# le nôtre avant d'accepter l'image.
ZT_TILES=$R/etc/skel/.config/ztmetro/tiles
dans_R "$ZT_TILES"
[ -f "$ZT_TILES" ] && [ ! -L "$ZT_TILES" ] || die "pas de fichier $ZT_TILES (tuiles de beyondx)"
echo "b36806b7b18154e667d3f060cb3aec04a854cd9362f02114b275aaf7711cba88  $ZT_TILES" |
	sha256sum -c --quiet - || die "tuiles de l'accueil de beyondx changées : relire overlay/etc/skel/.config/ztmetro/tiles"
garde_copie "$DEVSRC/overlay" "$R"
cp -a --no-preserve=ownership "$DEVSRC/overlay/." "$R/"
dans_R "$R/usr/lib/os-release"
pas_lien "$R/usr/lib/os-release"
install -m644 "$DEVSRC/overlay/etc/os-release" "$R/usr/lib/os-release"
# Le dépôt peut être sur un disque Windows, vu de WSL : les droits n'y sont pas
# gardés, tout s'y lit 0777. Droits remis ici : 0755 aux dossiers, 0644 aux
# fichiers, puis 0755 aux seuls programmes (plus bas).
(cd "$DEVSRC/overlay" && find . -type d) | while read -r d; do chmod 755 "$R/$d"; done
(cd "$DEVSRC/overlay" && find . -type f) | while read -r f; do chmod 644 "$R/$f"; done
# console série (0.5.2, 2026-12-12, défaut relevé par x13alx) : le délai
# d'inactivité de ttyGS0 (overlay/etc/profile.d/ztos-console-serie.sh) vaut
# aussi pour les shells interactifs qui ne sont pas de connexion (sudo -s) :
# une ligne à la fin de /etc/bash.bashrc d'Arch. Relu par controle_console.
dans_R "$R/etc/bash.bashrc"
[ -f "$R/etc/bash.bashrc" ] && [ ! -L "$R/etc/bash.bashrc" ] || die "/etc/bash.bashrc absent ou lien"
! grep -q 'ztos-console-serie' "$R/etc/bash.bashrc" || die "/etc/bash.bashrc nomme déjà ztos-console-serie"
printf '%s\n' '[ -r /etc/profile.d/ztos-console-serie.sh ] && . /etc/profile.d/ztos-console-serie.sh	# ztOS : délai de la console série' \
	>> "$R/etc/bash.bashrc"
# le son (ztOS 0.4) : sa couche à part (overlay-son, écrite sur la branche du
# son avant d'être branchée ici), mêmes droits ; zson-b1lte exécutable plus bas
garde_copie "$DEVSRC/overlay-son" "$R"
cp -a --no-preserve=ownership "$DEVSRC/overlay-son/." "$R/"
(cd "$DEVSRC/overlay-son" && find . -type d) | while read -r d; do chmod 755 "$R/$d"; done
(cd "$DEVSRC/overlay-son" && find . -type f) | while read -r f; do chmod 644 "$R/$f"; done
# >>> sons-choix
# Les sons de x13alx (ztOS 0.5, branche sons-05, 2026-12-06) : quatre créations
# de x13alx (CREDITS, GPL-3.0), AJOUTÉES par la surcouche dans
# usr/local/share/sounds/ztos/choix/ (règle de x13alx : aucun son existant
# supprimé ni remplacé, on ajoute seulement). Convertis des MP3 de x13alx en WAV
# PCM 16 bits, 48 000 Hz, canaux d'origine, sans normalisation ni coupe.
# Usages (listes de choix d'interface-05) : son02 et son04 pour le câble et la
# notification, son03 et son05 pour le démarrage.
# Chaque fichier ci-dessous : vrai fichier, empreinte exacte. Les onze sons de
# beyondx (b05e159, os/overlay) y sont aussi : toujours là, inchangés. Et la
# sonnerie de beyondx (b05e159, audio/ringtone ; WAV PCM 16 bits, stéréo,
# 48 000 Hz), posée par build-b1lte-image.sh dans ring/, là où ztMETRO la lit
# (zrnvibe.h, ZT_RING_OWN_DIR).
while read -r h p; do
	f=$R/usr/local/share/sounds/ztos/$p
	[ -f "$f" ] && [ ! -L "$f" ] || die "sons : ${f#"$R"} absent ou lien"
	echo "$h  $f" | sha256sum -c --quiet - >/dev/null 2>&1 || die "sons : ${f#"$R"} changé (empreinte)"
done <<'SONS'
134314102bbc8e365b405ff565f60400e002b28200fff68535d9071908f1baf1  choix/son02.wav
70c8cb55fe1662431b882a8115c051db1100c6b200b7219ee4c7e914cc92101a  choix/son03.wav
0f17a71f38d32ca53a0b33f8f474b53bde177c1b0d3455c0ad0b2bf10e22363b  choix/son04.wav
40c104c0b97ae888c741e8225e73f7fed108213c726cfee988e8bd254eb851d6  choix/son05.wav
d29ae92d90ff6919745ba1db469daee25c450a445270c24e738243fb6efe0ccc  keyboard/KbdFunction.wav
204b9073343b4495061f69dc7502d941d61473eec6e6c48062bc3e1ff3d9f60d  keyboard/KbdKeyTap.wav
114c852856626ba58f58e15828cf3de1f62db299eacb8f9b9e05c4376c7c6a3c  keyboard/KbdSpacebar.wav
5610bfd9f91698f02b999351e7ff99267053d35fc6a9af1a25b0c8f944a1d4b2  system/battery-low.wav
7bca30f8917e94686c9bd2961396316fc2898b468e3d8d516b5da67f1081aba3  system/copy.wav
d2c0fac8b23b8637fa8d23720c51873cd062a9221dbcec1a831ecf3f01df5054  system/lock.wav
bc6f80678749cd9e5a4e1ab880d314ab63156167e997262ebee60c46b752b31d  system/menu.wav
bbeb5462dad7ad9c3e21d41fccfe05ad1dadfa82b2fa4e924ccb8b809e804c09  system/notify.wav
917215e252c3da87dff0906a0c471f3ac8a36ea94ceb4c63b84b791ee3bed33d  system/pip.wav
a63ac50cad9a2a53d9ce72e7a1f7697d58c90e742b5396a93d003bcedcb42567  system/shutter.wav
b11000c123c5d08f3a9fc0ca17942a384b4d95deb01da512cc03504854581ac0  system/unlock.wav
a0bf1263d9a005ec5b96db3ccde544f37489d51091d3a787d82b976047b620ba  ring/omonullos-ring.wav
SONS
# <<< sons-choix

# --- les outils z*, depuis kernel/beyond1lte ---
# noms courts dans /usr/local/bin, comme beyondx (wdt-pet.sh les appelle
# ainsi : ${ZBIN}/zthermal, ${ZBIN}/zchg)
for t in ztemp zbatt zthermal zcharge; do
	install -m755 "$K/$t.sh" "$R/usr/local/bin/$t"
done
install -m755 "$K/zchg-b1lte.sh" "$R/usr/local/bin/zchg"
install -m755 "$K/ztouch-b1lte.sh" "$R/usr/local/bin/ztouch"
install -m755 "$K/zvendor-firmware-b1lte.sh" "$R/usr/local/sbin/zvendor-firmware"
# chemins fixés DANS les scripts (pas des variables de test) :
#   ztouch-b1lte appelle /bin/zacpm-b1lte ; le noyau appelle /bin/zufs pour chaque
#   nouveau disque (/proc/sys/kernel/hotplug, posé par l'initramfs), et zufs
#   appelle /bin/busybox. Sous Arch, /bin = /usr/bin.
#   zacpm-b1lte : le même fichier que celui de l'initramfs du BOOT ; appelé
#   aussi par zclock-b1lte (RTC, 2026-12-03), relu par controle_horloge.
install -m755 "$K/zacpm-b1lte.sh" "$R/usr/bin/zacpm-b1lte"
install -m755 "$K/zufs-b1lte.sh" "$R/usr/bin/zufs"
install -Dm644 "$K/wdt-pet.sh" "$R/usr/local/lib/zboot/wdt-pet.sh"
dans_R "$R/usr/local/sbin/zboot-guards" "$R/usr/local/sbin/zboot-firstboot-b1lte" \
	"$R/usr/local/lib/zboot/guards/zchg"
chmod 755 "$R/usr/local/sbin/zboot-guards" "$R/usr/local/sbin/zboot-firstboot-b1lte" \
	"$R/usr/local/lib/zboot/guards/zchg"
ln -sfT /usr/local/bin/zthermal "$R/usr/local/lib/zboot/guards/zthermal"
# zbatt-pub (lot E, lecture seule) : posé par la surcouche, exécutable ici
dans_R "$R/usr/local/bin/zbatt-pub"
chmod 755 "$R/usr/local/bin/zbatt-pub"
# zlowbatt (lot G, lecture de /run/zbatt seulement) et notre ztmetro-session
# (sans Bienvenue ni DotMatrix), posés par la surcouche, exécutables ici
dans_R "$R/usr/local/bin/zlowbatt" "$R/usr/local/bin/ztmetro-session"
chmod 755 "$R/usr/local/bin/zlowbatt" "$R/usr/local/bin/ztmetro-session"
# zchaleur-b1lte (2026-12-13, accord de x13alx, etude-surchauffe.md points 1 et
# 2) : garde de chaleur de la batterie et contrôle de zthermal
dans_R "$R/usr/local/sbin/zchaleur-b1lte"
chmod 755 "$R/usr/local/sbin/zchaleur-b1lte"
# la demande d'installation depuis le PC (shell 11) : l'overlay est copié en 0644
chmod 755 "$R/usr/local/sbin/zrecovery-installation"
# Wi-Fi au démarrage (ztOS 0.3) : zwlan-b1lte (charge l'hôte PCIe puis
# brcmfmac), zwifi-join (Paramètres > Wi-Fi, correctif 0007) et zwifi-signal (les barres de la barre d'état), posés par la
# surcouche, exécutables ici
dans_R "$R/usr/local/sbin/zwlan-b1lte" "$R/usr/local/bin/zwifi-join" "$R/usr/local/sbin/zwifi-signal"
chmod 755 "$R/usr/local/sbin/zwlan-b1lte" "$R/usr/local/bin/zwifi-join" "$R/usr/local/sbin/zwifi-signal"
# Bluetooth (ztOS 0.5, branche bluetooth-05) : zbt-b1lte, posé par la
# surcouche, exécutable ici ; simulation par défaut (relu par controle_bt)
dans_R "$R/usr/local/sbin/zbt-b1lte"
chmod 755 "$R/usr/local/sbin/zbt-b1lte"
# Vibreur (ztOS 0.5.2, ligne 4, marche 3, branche 052-max77705-m3) :
# zvib-b1lte, posé par la surcouche, exécutable ici ; simulation par défaut
# (relu par controle_vibreur)
dans_R "$R/usr/local/sbin/zvib-b1lte"
chmod 755 "$R/usr/local/sbin/zvib-b1lte"
# modem (ztOS 0.5.2, décision de x13alx du 2026-12-12 : zmodemd dans l'image) :
# zmodemd-b1lte (le lanceur) et zmodemd@.service, posés par la surcouche ;
# zmodemd (kernel/beyond1lte/modem/zmodemd : zmodem*.py, et depuis la 0.6 la
# VoLTE, zmodem_ims.py et zims_*.py ; née coupée, témoin volte.on) dans
# /usr/local/lib/zmodemd. ARRÊTÉ par défaut : l'unité n'a pas de [Install],
# rien ne la lie (controle_modem) ; elle se démarre à la main pour une séance.
dans_R "$R/usr/local/sbin/zmodemd-b1lte" "$R/usr/local/lib/zmodemd"
chmod 755 "$R/usr/local/sbin/zmodemd-b1lte"
install -d -m755 "$R/usr/local/lib/zmodemd"
for f in "$K"/modem/zmodemd/zmodem*.py "$K"/modem/zmodemd/zims_*.py; do
	f=${f##*/}
	install -m644 "$K/modem/zmodemd/$f" "$R/usr/local/lib/zmodemd/$f"
done
# l'heure (ztOS 0.4.1, décision de x13alx, 2026-11-26) : 50-zb1lte-heure, posé
# par la surcouche, relance timesyncd quand le réseau arrive ; le dispatcher
# de NetworkManager ne lance qu'un script exécutable, à root, non inscriptible
# par le groupe ni les autres (0755 ici, root par la copie faite en root). Le
# dispatcher s'active par D-Bus : son alias, comme le pose
# « systemctl enable NetworkManager » (Also=) ; seul le dossier du lien est
# vérifié (un lien absolu déjà là se résoudrait sur l'hôte). Relu par
# controle_heure.
dans_R "$R/etc/NetworkManager/dispatcher.d/50-zb1lte-heure" "$R/etc/systemd/system"
chmod 755 "$R/etc/NetworkManager/dispatcher.d/50-zb1lte-heure"
ln -sfT /usr/lib/systemd/system/NetworkManager-dispatcher.service "$R/etc/systemd/system/dbus-org.freedesktop.nm-dispatcher.service"
# l'horloge (RTC du PMIC, décision de x13alx du 2026-12-03) : zclock-b1lte, posé
# par la surcouche avec ses unités ; zclock-b1lte.service au démarrage
# (sysinit), zclock-b1lte-sync.path pour l'écriture après synchronisation.
# Mode : /etc/ztos/clock.on, posé ici (ztOS 0.4.5, décision de x13alx du
# 2026-12-04, après T4 conforme : docs/procedures/procedure-rtc.md) : RTC lue au
# démarrage et réécrite après synchronisation. Seul fichier de mode de
# l'image ; zboot.clock=dry ou /etc/ztos/clock.off le coupent sans rien
# reconstruire. Relu par controle_horloge.
dans_R "$R/usr/local/sbin/zclock-b1lte" "$R/etc/systemd/system/sysinit.target.wants" "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/ztos" "$R/etc/ztos/clock.on"
chmod 755 "$R/usr/local/sbin/zclock-b1lte"
mkdir -p "$R/etc/ztos"
pas_lien "$R/etc/ztos/clock.on"
: > "$R/etc/ztos/clock.on"
chmod 644 "$R/etc/ztos/clock.on"
mkdir -p "$R/etc/systemd/system/sysinit.target.wants" "$R/etc/systemd/system/multi-user.target.wants"
ln -sfT /etc/systemd/system/zclock-b1lte.service "$R/etc/systemd/system/sysinit.target.wants/zclock-b1lte.service"
ln -sfT /etc/systemd/system/zclock-b1lte-sync.path "$R/etc/systemd/system/multi-user.target.wants/zclock-b1lte-sync.path"
# la demande d'installation depuis le PC (shell 11, zrecovery-installation) ne
# vaut que pour le redémarrage qui la suit : si ztOS démarre, son témoin
# /var/lib/ztos/recovery-usb.demande est retiré tôt (revue U7b du shell 13,
# 2026-12-14). L'unité vient de l'overlay ; seul son lien est posé ici.
dans_R "$R/etc/systemd/system/zrecovery-demande-efface.service" "$R/etc/systemd/system/sysinit.target.wants"
[ -f "$R/etc/systemd/system/zrecovery-demande-efface.service" ] || die "zrecovery-demande-efface.service absente de l'overlay"
ln -sfT /etc/systemd/system/zrecovery-demande-efface.service "$R/etc/systemd/system/sysinit.target.wants/zrecovery-demande-efface.service"
# la DVFS (voie A de docs/etudes/etude-dvfs.md, décision de x13alx du 2026-12-03) :
# zgov-b1lte, posé par la surcouche avec son unité, lié dans
# multi-user.target.wants. Le service reste COUPÉ (ConditionPathExists) sans
# /etc/ztos/gov.on ET /etc/ztos/dvfs.on. ztOS 0.5.1 (décision de x13alx du
# 2026-12-07, après la séance DVFS conforme du même jour) : les deux sont
# posés ici, vides, seuls fichiers gov.* et dvfs.* de l'image. Coupure sans
# rien reconstruire : /etc/ztos/gov.off ou zboot.gov=off (le gouverneur),
# zboot.dvfs=off ou zboot.dvfs=dry (les requêtes à l'APM). Relu par
# controle_gov.
dans_R "$R/usr/local/sbin/zgov-b1lte" "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/ztos" "$R/etc/ztos/gov.on" "$R/etc/ztos/dvfs.on"
chmod 755 "$R/usr/local/sbin/zgov-b1lte"
mkdir -p "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/ztos"
pas_lien "$R/etc/ztos/gov.on" "$R/etc/ztos/dvfs.on"
: > "$R/etc/ztos/gov.on"
: > "$R/etc/ztos/dvfs.on"
chmod 644 "$R/etc/ztos/gov.on" "$R/etc/ztos/dvfs.on"
ln -sfT /etc/systemd/system/zgov-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zgov-b1lte.service"
# le mode d'énergie (lot 4, 2026-12-04, docs/etudes/etude-amont-integration.md
# section 5) : zenergie-b1lte, posé par la surcouche avec son unité, lié dans
# multi-user.target.wants, ACTIF d'office : il ne touche à aucun matériel (le
# tube de zrnperfd, son état, la publication du mode). Aucun mode dans l'image
# (/var/lib/zenergie-b1lte : Standard au premier démarrage). Relu par
# controle_energie.
dans_R "$R/usr/local/sbin/zenergie-b1lte" "$R/etc/systemd/system/multi-user.target.wants"
chmod 755 "$R/usr/local/sbin/zenergie-b1lte"
ln -sfT /etc/systemd/system/zenergie-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zenergie-b1lte.service"
# mémoire réservée (0.6, ligne 1.6 ; shell 12, lot 2) :
# zmem-b1lte.service, posé par la surcouche, lié dans multi-user.target.wants ;
# COUPÉ (ConditionPathExists) sans /var/lib/ztos/memoire.on, que l'image ne
# pose jamais (données, à la main, accord de x13alx). Le module vient de
# build-b1lte-image.sh --modules (BOOT du profil root).
dans_R "$R/etc/systemd/system/multi-user.target.wants"
[ -f "$R/etc/systemd/system/zmem-b1lte.service" ] || { echo "zmem-b1lte.service absent de la surcouche" >&2; exit 1; }
ln -sfT /etc/systemd/system/zmem-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zmem-b1lte.service"
# chien de garde du SoC au noyau (0.6, ligne 1.5, marche V1 ; shell 12, lot 2) :
# zchien-b1lte (passage de main de wdt-pet au pilote s3c2410_wdt puis à
# systemd), son unité liée dans multi-user.target.wants, COUPÉE
# (ConditionPathExists) sans /var/lib/ztos/chien.on, que l'image ne pose
# jamais (données, à la main, accord de x13alx). Le pilote est sur liste noire
# (/etc/modprobe.d/zchien-b1lte.conf, surcouche) : sans elle, udev le
# chargerait d'après le DT et sa sonde arrêterait le chien de garde d'uniLoader.
dans_R "$R/usr/local/sbin/zchien-b1lte" "$R/etc/systemd/system/multi-user.target.wants" "$R/etc/modprobe.d/zchien-b1lte.conf"
chmod 755 "$R/usr/local/sbin/zchien-b1lte"
[ -f "$R/etc/systemd/system/zchien-b1lte.service" ] || { echo "zchien-b1lte.service absent de la surcouche" >&2; exit 1; }
[ "$(grep -v '^#' "$R/etc/modprobe.d/zchien-b1lte.conf")" = "blacklist s3c2410_wdt" ] || { echo "zchien-b1lte.conf : la liste noire de s3c2410_wdt absente ou accompagnée" >&2; exit 1; }
! grep -rlE '^[[:space:]]*(options|install|alias)[[:space:]]+s3c2410[_-]wdt' "$R/etc/modprobe.d" "$R/usr/lib/modprobe.d" 2>/dev/null | grep -q . ||
	{ echo "s3c2410_wdt : une ligne options, install ou alias dans modprobe.d" >&2; exit 1; }
[ ! -e "$R/var/lib/ztos/chien.on" ] && [ ! -e "$R/var/lib/ztos/memoire.on" ] || { echo "témoin chien.on ou memoire.on posé dans l'image" >&2; exit 1; }
ln -sfT /etc/systemd/system/zchien-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zchien-b1lte.service"
# veille légère (0.6, ligne 1.7 ; shell 12, lot 3) : zveille (binaire compilé
# par build-b1lte-image.sh), son unité liée dans multi-user.target.wants,
# COUPÉE (ConditionPathExists) sans /var/lib/ztos/veille.on, que l'image ne
# pose jamais (données, à la main, accord de x13alx). Le crochet de veille
# (kernel/beyond1lte/zveille-b1lte.sh) en /usr/local/lib/zveille/crochet :
# appelé par zveille seulement, jamais par systemd-sleep.
dans_R "$R/usr/local/lib/zveille" "$R/usr/local/lib/zveille/crochet"
install -Dm755 "$K/zveille-b1lte.sh" "$R/usr/local/lib/zveille/crochet"
[ -f "$R/etc/systemd/system/zveille-b1lte.service" ] || { echo "zveille-b1lte.service absent de la surcouche" >&2; exit 1; }
[ ! -e "$R/var/lib/ztos/veille.on" ] || { echo "témoin veille.on posé dans l'image" >&2; exit 1; }
[ ! -e "$R/usr/lib/systemd/system-sleep/zveille-b1lte" ] && [ ! -e "$R/etc/systemd/system-sleep/zveille-b1lte" ] ||
	{ echo "crochet de veille posé dans system-sleep" >&2; exit 1; }
ln -sfT /etc/systemd/system/zveille-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zveille-b1lte.service"
# GPU (ztOS 0.4) : zgpu-b1lte (charge panfrost selon le mode, surveille le
# G3D), posé par la surcouche, exécutable ici
dans_R "$R/usr/local/sbin/zgpu-b1lte"
chmod 755 "$R/usr/local/sbin/zgpu-b1lte"
# ztOS 0.4.1 (décision de x13alx, 2026-11-26) : le GPU actif d'office, comme x13alx
# l'avait posé à la main après les marches G1 à G8 (panfrost dry=0, 156 MHz).
# Secours : BOOT avec zboot.gpu=off, ou /etc/ztos/gpu.off ; garde
# anti-boucle de zgpu-b1lte (controle_gpu)
dans_R "$R/etc/ztos" "$R/etc/ztos/gpu.on"
mkdir -p "$R/etc/ztos"
pas_lien "$R/etc/ztos/gpu.on"
: > "$R/etc/ztos/gpu.on"
chmod 644 "$R/etc/ztos/gpu.on"
# mesures (ztOS 0.4) : zmesure-b1lte (lecture seule), posé par la surcouche ;
# son minuteur n'est PAS activé ici (x13alx l'active à la main)
dans_R "$R/usr/local/sbin/zmesure-b1lte"
chmod 755 "$R/usr/local/sbin/zmesure-b1lte"
# ssh-on et ssh-off (ztOS 0.5.2, décision de x13alx du 2026-12-11) : sshd reste
# arrêté au démarrage (build-b1lte-image.sh le désactive, controle_acces le
# relit) ; ssh-on le démarre à la main jusqu'au redémarrage et affiche
# l'adresse du téléphone, ssh-off l'arrête. Posés par la surcouche.
dans_R "$R/usr/local/bin/ssh-on" "$R/usr/local/bin/ssh-off"
chmod 755 "$R/usr/local/bin/ssh-on" "$R/usr/local/bin/ssh-off"
# son (ztOS 0.4) : zson-b1lte (charge le cœur du son et snd-zrn-abox-b1lte,
# garde, Haut-parleurs en début de session), posé par overlay-son
dans_R "$R/usr/local/sbin/zson-b1lte"
chmod 755 "$R/usr/local/sbin/zson-b1lte"
# les micros (ztOS 0.5.1, décision de x13alx du 2026-12-07, après M1 à M6 et
# l'essai « parle devant le téléphone » conformes) : /etc/ztos/micro.on posé
# ici, vide : zson-b1lte charge le son avec les micros réels (mic_mode 3).
# Seul fichier micro.* de l'image. Coupure sans rien reconstruire :
# /etc/ztos/micro.off ou zboot.micro=off ; zboot.micro=dry : la simulation.
# Relu par controle_micro.
dans_R "$R/etc/ztos" "$R/etc/ztos/micro.on"
mkdir -p "$R/etc/ztos"
pas_lien "$R/etc/ztos/micro.on"
: > "$R/etc/ztos/micro.on"
chmod 644 "$R/etc/ztos/micro.on"
# LDO18M pour la capture (ztOS 0.5.2, décision de x13alx du 2026-12-11, option A
# de docs/versions/contenu-052.md, après la séance 6 conforme) :
# /etc/ztos/codec.on posé ici, vide. Le pilote du son lance
# « zacpm-b1lte codec on » à l'ouverture d'une capture et « codec off » à sa
# fermeture ; avec codec.on, zacpm-b1lte écrit les bits 7:6 de 0x57 (LDO18M)
# seulement. Seul fichier codec.* de l'image. Coupure sans rien reconstruire :
# /etc/ztos/codec.off (l'emporte toujours) ou zboot.codec=off ;
# zboot.codec=dry : rien d'écrit. Relu par controle_codec.
dans_R "$R/etc/ztos/codec.on"
pas_lien "$R/etc/ztos/codec.on"
: > "$R/etc/ztos/codec.on"
chmod 644 "$R/etc/ztos/codec.on"
# Bluetooth et vibreur réels par défaut (branche 053-defauts, décision de x13alx
# du 2026-12-12 : Bluetooth A1 à A10, B1 à B12, USI_OPTION 0x2 ; vibreur V1 à
# V7) : /etc/ztos/bt.on et /etc/ztos/vibreur.on posés ici, vides ; seuls
# fichiers bt.* et vibreur.* de l'image. Coupure sans rien reconstruire :
# bt.off ou vibreur.off dans /var/lib/ztos (l'emporte toujours). Relus par
# controle_bt et controle_vibreur.
for f in bt.on vibreur.on; do
	dans_R "$R/etc/ztos/$f"
	pas_lien "$R/etc/ztos/$f"
	: > "$R/etc/ztos/$f"
	chmod 644 "$R/etc/ztos/$f"
done
# le repos et la RTC (ztOS 0.5.1, décision de x13alx du 2026-12-07, après les
# séances conformes du même jour) : zrepos-b1lte (C2 réel sur le cœur 2,
# masque 0x04 écrit dans le script, garde anti-boucle commune) et zrtc-b1lte
# (/dev/rtc0 et son alarme ; depuis la 0.6, ecrire_heure=1 en mode réel :
# l'heure est écrite par le noyau, coupure heure.off), posés par la surcouche
# avec leurs unités. /etc/ztos/repos.on et /etc/ztos/rtc.on posés ici, vides :
# sans eux, les deux modules restent en simulation. Coupure sans rien
# reconstruire : /etc/ztos/repos.off, zboot.repos=off ou =dry ;
# /etc/ztos/rtc.off, zboot.rtc=off ou =dry. Les liens des unités : plus bas
# (want). Relu par controle_repos et controle_rtc.
dans_R "$R/usr/local/sbin/zrepos-b1lte" "$R/usr/local/sbin/zrtc-b1lte" "$R/etc/ztos" "$R/etc/ztos/repos.on" "$R/etc/ztos/rtc.on"
chmod 755 "$R/usr/local/sbin/zrepos-b1lte" "$R/usr/local/sbin/zrtc-b1lte"
mkdir -p "$R/etc/ztos"
pas_lien "$R/etc/ztos/repos.on" "$R/etc/ztos/rtc.on"
: > "$R/etc/ztos/repos.on"
: > "$R/etc/ztos/rtc.on"
chmod 644 "$R/etc/ztos/repos.on" "$R/etc/ztos/rtc.on"
# la lampe (même décision) : zlampe-b1lte charge le pilote du flash en réel
# avec /etc/ztos/lampe.on, posé ici ; coupure : /etc/ztos/lampe.off,
# zboot.lampe=off ou =dry. Relu par controle_zlampe.
dans_R "$R/usr/local/sbin/zlampe-b1lte" "$R/etc/ztos/lampe.on"
chmod 755 "$R/usr/local/sbin/zlampe-b1lte"
mkdir -p "$R/etc/ztos"
pas_lien "$R/etc/ztos/lampe.on"
: > "$R/etc/ztos/lampe.on"
chmod 644 "$R/etc/ztos/lampe.on"
# les gardes (ztOS 0.5, 2026-12-06, point 2 de x13alx) : la garde commune
# zgarde-b1lte (lue par « . », 0644, posée par la surcouche), zgardes-b1lte
# (avertir, reprise) exécutable, et la règle polkit de la reprise (menu
# marche/arrêt, correctif 0033). La règle n'est PAS dans la surcouche : sa
# boucle de droits remettrait /etc/polkit-1/rules.d (0750 root:polkitd) en
# 0755 ; posée seule ici, le dossier garde ses droits. Relu par
# controle_gardes.
dans_R "$R/usr/local/sbin/zgardes-b1lte" "$R/etc/polkit-1/rules.d/50-zgardes-b1lte.rules"
chmod 755 "$R/usr/local/sbin/zgardes-b1lte"
[ -d "$R/etc/polkit-1/rules.d" ] || die "/etc/polkit-1/rules.d absent : polkit manque à la racine"
pas_lien "$R/etc/polkit-1/rules.d/50-zgardes-b1lte.rules"
install -m644 "$DEVSRC/polkit/50-zgardes-b1lte.rules" "$R/etc/polkit-1/rules.d/50-zgardes-b1lte.rules"
# le tactile au repos écran éteint (ztOS 0.5.1, branche ecran-eteint-051,
# docs/etudes/etude-ecran-eteint.md section 7, T1, décision de x13alx du 2026-12-06) :
# ztactile-b1lte exécutable, son unité ztactile-b1lte@.service (surcouche,
# liée nulle part), et sa règle polkit, posée seule comme celle des gardes.
# Simulation tant que zboot.tactile=on ou /etc/ztos/tactile.on n'est pas posé
# (aucun des deux dans l'image). Relu par controle_tactile.
dans_R "$R/usr/local/sbin/ztactile-b1lte" "$R/etc/polkit-1/rules.d/50-ztactile-b1lte.rules"
chmod 755 "$R/usr/local/sbin/ztactile-b1lte"
pas_lien "$R/etc/polkit-1/rules.d/50-ztactile-b1lte.rules"
install -m644 "$DEVSRC/polkit/50-ztactile-b1lte.rules" "$R/etc/polkit-1/rules.d/50-ztactile-b1lte.rules"
# la console série éteinte par défaut (0.5.2, décision de x13alx du 2026-12-12,
# correctif ztMETRO 0114) : serial-getty@ttyGS0 reste lié (getty.target),
# mais ne démarre que si /var/lib/ztos/console-serie.on existe dans les
# données (surcouche : usr/lib/systemd/system/serial-getty@ttyGS0.service.d/
# ztos-temoin.conf). ztos-console-serie exécutable, son unité
# ztos-console-serie@.service (surcouche, liée nulle part), sa règle polkit
# posée seule comme celle du tactile. Le témoin n'est jamais dans l'image.
# Relu par controle_console_serie.
dans_R "$R/usr/local/sbin/ztos-console-serie" "$R/etc/polkit-1/rules.d/50-ztos-console-serie.rules"
chmod 755 "$R/usr/local/sbin/ztos-console-serie"
pas_lien "$R/etc/polkit-1/rules.d/50-ztos-console-serie.rules"
install -m644 "$DEVSRC/polkit/50-ztos-console-serie.rules" "$R/etc/polkit-1/rules.d/50-ztos-console-serie.rules"
# ztOS 0.3 : nos copies des scripts de téléchargement de beyondx (notifications
# en clés anglaises), lancés par zcommons-walls.service et ztos-media.service
dans_R "$R/usr/local/libexec/zcommons-fetch" "$R/usr/local/libexec/ztos-media-fetch"
chmod 755 "$R/usr/local/libexec/zcommons-fetch" "$R/usr/local/libexec/ztos-media-fetch"
# ztOS 0.5 (interface-05, correctif 0045 de ztMETRO) : notre copie de
# ztstore-helper (beyondx b05e159), dont les notifications de fin sont des clés
# (store.installed, store.removed) que ztMETRO traduit dans la langue de la session
dans_R "$R/usr/local/sbin/ztstore-helper"
chmod 755 "$R/usr/local/sbin/ztstore-helper"

# --- busybox : le même binaire que l'initramfs (devmem, i2c*, blockdev de
# zufs), applets déjà essayées sur le téléphone ---
[ -s "$BB" ] || die "busybox absent ($BB)"
install -m755 "$BB" "$R/usr/bin/busybox"
for a in devmem i2cget i2cset i2ctransfer i2cdetect; do
	ln -sfT /usr/bin/busybox "$R/usr/local/bin/$a"
done

# --- unités : activées par liens, comme beyondx (pas par leur [Install]) ---
S=$R/etc/systemd/system
want() {
	t=$1; shift
	mkdir -p "$S/$t.wants"
	for u; do ln -sfT "/etc/systemd/system/$u.service" "$S/$t.wants/$u.service"; done
}
want sysinit.target zboot-grow zufs-root zboot-guards zvendor-firmware
want multi-user.target zboot-firstboot zboot-usb-gadget ztouch zbatt-pub zlowbatt zlowbatt-boot zwlan-b1lte zwifi-signal zgpu-b1lte zson-b1lte
want multi-user.target zchaleur-b1lte
want graphical.target zwlan-b1lte-ok zgpu-b1lte-ok zson-b1lte-ok zgardes-avertir-b1lte
# Bluetooth (ztOS 0.5) : zbt-b1lte, réel par défaut depuis la branche
# 053-defauts (/etc/ztos/bt.on posé plus bas, décision de x13alx du 2026-12-12 ;
# sans témoin, simulation) ; bt.off (/var/lib/ztos ou /etc/ztos) l'emporte
# toujours. Depuis la 0.5.2, plus de btattach : la puce est tenue par le
# noyau (hci_bcm), zbt-b1lte charge seulement ses modules
want multi-user.target zbt-b1lte
want graphical.target zbt-b1lte-ok
# Vibreur (ztOS 0.5.2, marche 3) : zvib-b1lte, réel par défaut depuis
# 053-defauts (/etc/ztos/vibreur.on posé plus bas ; sans témoin, simulation) ;
# vibreur.off (/var/lib/ztos ou /etc/ztos) l'emporte toujours. Il charge
# seulement pwm-samsung et max77693-haptic, que udev ne charge jamais (liste noire)
want multi-user.target zvib-b1lte
# Modem (053-defauts, décision de x13alx du 2026-12-12) : zmodemd en réel au
# démarrage (zmodemd-b1lte@reel) ; modem.off (/var/lib/ztos ou /etc/ztos) ou
# zboot.modem=off : rien n'est fait. EFS jamais écrit (lecture seule vérifiée).
mkdir -p "$S/multi-user.target.wants"
ln -sfT /etc/systemd/system/zmodemd-b1lte@.service "$S/multi-user.target.wants/zmodemd-b1lte@reel.service"
# le repos et la RTC (ztOS 0.5.1) : le C2 après l'interface, la RTC après
# zclock-b1lte
want graphical.target zrepos-b1lte zrepos-b1lte-ok
want multi-user.target zrtc-b1lte zlampe-b1lte
# redémarrage (2026-12-03, point 59) : l'interrupteur de secours, sans effet
# tant que /etc/ztos/reboot.recovery n'existe pas (absent de l'image)
want sysinit.target zreboot-b1lte
# luminosité réelle d'office (2026-12-04, branche luminosite-2, décision de
# x13alx) : bl_dry passe à 0 au démarrage de la racine, sauf /etc/ztos/bl.dry
# (absent de l'image). Relu par controle_luminosite.
want sysinit.target zluminosite-b1lte
# pas de ligne des tampons en vrai d'office (version corrective de la 0.5,
# décision de x13alx du 2026-12-06) : pitch_dry passe à 0 au démarrage de la
# racine, sauf /etc/ztos/pitch.dry (absent de l'image). Relu par controle_pitch.
want sysinit.target zpitch-b1lte
# charge réelle d'office (ztOS 0.4.5, décision de x13alx du 2026-12-04) :
# zchg-b1lte.service, posé par la surcouche ; il ne démarre qu'avec
# zboot.chg=reel (BOOT normal), pas avec le BOOT de secours (dry) ni man.
# Relu par controle_charge.
want multi-user.target zchg-b1lte
# verrouillage par code (lot 3, 2026-12-04, correctif ztMETRO 0021) :
# zrn-passcoded, compilé par build-b1lte-image.sh dans /usr/local/sbin, son
# unité posée par la surcouche. Code ÉTEINT par défaut : aucun
# /var/lib/zrn-passcode dans l'image, le démon le crée au premier démarrage.
# Secours (code oublié) : console série, metro, sudo zrn-passcode recover.
# Depuis la 0.5.2, la console est éteinte par défaut : sans l'interface, elle
# se rallume depuis la recovery (docs/versions/052-etat.md, section 7.1).
want multi-user.target zrn-passcoded
dans_R "$R/usr/local/lib/ztos/passcoded/test-vault.sh" "$R/usr/local/share/doc/ztos/zrn-passcode.md"
install -Dm755 "$DEVSRC/passcoded/test-vault.sh" "$R/usr/local/lib/ztos/passcoded/test-vault.sh"
install -Dm644 "$DEVROOT/docs/materiel/verrouillage-code.md" "$R/usr/local/share/doc/ztos/zrn-passcode.md"
# unité utilisateur du son (décision 2) : au début de chaque session
dans_R "$R/etc/systemd/user/default.target.wants"
mkdir -p "$R/etc/systemd/user/default.target.wants"
ln -sfT /etc/systemd/user/zson-b1lte-session.service "$R/etc/systemd/user/default.target.wants/zson-b1lte-session.service"
# ztOS 0.4.1 (x13alx, 2026-11-26) : alsactl ne touche plus la carte (la seule) :
# ni restauration par udev à l'apparition de la carte (90-alsa-restore.rules
# d'alsa-utils, masquée), ni alsa-restore (restore, puis store à l'arrêt), ni
# alsa-state, ni alsa-card-wait@ (masqués). Le contrôle « Speaker Playback
# Volume » est posé par zson-b1lte seul, à chaque démarrage (en 0.4, alsactl
# init l'avait mis à 624 puis enregistré).
dans_R "$R/etc/udev/rules.d/90-alsa-restore.rules"
mkdir -p "$R/etc/udev/rules.d"
ln -sfT /dev/null "$R/etc/udev/rules.d/90-alsa-restore.rules"
for u in alsa-restore.service alsa-state.service alsa-card-wait@.service; do
	dans_R "$S/$u"
	ln -sfT /dev/null "$S/$u"
done

# --- PAS dans cette image (premier démarrage) ---
# zmodem, zwlan, zwlan-guard, zaudio, zgpu, zcpu, zrn-cpuidle, zsleepd,
# zclock (de beyondx ; le nôtre est zclock-b1lte, plus haut), zlastlog,
# zchgoff, zbattlog, zpdoff : voir
# docs/procedures/installation-ztos.md, section 2.2 (zlowbatt : le nôtre, lot G, plus haut)
for u in zmodem zwlan zwlan-guard zaudio zgpu; do
	[ ! -e "$S/$u.service" ] || die "$u.service ne doit pas être dans cette image"
done

# --- réglages ztOS du S10 (2026-11-22, après l'installation) ---
# RuntimeWatchdogSec=30s de ztOS est sans effet sur le S10 (aucun nœud de
# chien de garde dans le DT) et trompeur : retiré (décision 3 du 2026-11-22).
rm -f "$R/etc/systemd/system.conf.d/10-zboot-watchdog.conf"
rmdir --ignore-fail-on-non-empty "$R/etc/systemd/system.conf.d" 2>/dev/null || true
# Contrôles sur les lignes UTILES seulement : un mot dans un commentaire ne
# compte ni pour ni contre (5e lancement, 2026-11-22 : « starlte » dans le
# commentaire de notre gadget l'avait fait refuser). Sans tube vers grep -q
# (pipefail : SIGPIPE). Rejoués tels quels par le test de la couche.
# >>> controles-couche
# controle_watchdog DOSSIER : aucun « RuntimeWatchdogSec = » actif (systemd :
# commentaires en # ou ;, donc une clé active commence la ligne)
controle_watchdog() {
	[ -d "$1" ] || return 0
	! grep -rqsE '^[[:space:]]*RuntimeWatchdogSec[[:space:]]*=' "$1"
}
# controle_gadget FICHIER : le produit et le numéro de série du S10, et plus
# rien du S9, dans le code (hors lignes de commentaire)
controle_gadget() {
	local code
	code=$(grep -v '^[[:space:]]*#' "$1") || return 1
	# shellcheck disable=SC2016 # « $g » est le texte littéral du script
	grep -qFx 'echo "Galaxy S10 ztOS" > "$g/strings/0x409/product"' <<<"$code" &&
		grep -qFx 'echo "beyond1lte" > "$g/strings/0x409/serialnumber"' <<<"$code" &&
		! grep -qE 'starlte|Galaxy S9' <<<"$code"
}
# controle_pill FICHIER : la config de ztMETRO a exactement une ligne
# cutout_pill, et c'est « cutout_pill = off »
controle_pill() {
	[ -f "$1" ] || return 1
	[ "$(grep -c '^[[:space:]]*cutout_pill[[:space:]]*=' "$1")" = 1 ] &&
		grep -qx 'cutout_pill = off' "$1"
}
# controle_zbatt_pub RACINE : zbatt-pub.service présent, lancé par
# ExecStart=/usr/local/bin/zbatt-pub et activé dans multi-user.target ; le
# script exécutable, et dans son code (hors lignes de commentaire) : ni
# i2cset, ni devmem, ni option -f, ni écriture I2C de 2 octets ou plus
# (w2@ à w9@), ni 0xb0 (CHG_INT, effacé à la lecture), ni 0x25 (USB-C)
controle_zbatt_pub() {
	local u=$1/etc/systemd/system/zbatt-pub.service s=$1/usr/local/bin/zbatt-pub code
	[ -f "$u" ] && [ -x "$s" ] || return 1
	grep -qx 'ExecStart=/usr/local/bin/zbatt-pub' "$u" || return 1
	[ "$(readlink "$1/etc/systemd/system/multi-user.target.wants/zbatt-pub.service")" = \
		/etc/systemd/system/zbatt-pub.service ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	! grep -qiE 'i2cset|devmem|(^|[[:space:]])-f([[:space:]]|$)|w[2-9]@|0xb0|0x25' <<<"$code"
}
# controle_langue FICHIER : la config de ztMETRO a exactement une ligne
# language, et c'est « language = fr » (lot F : français par défaut)
controle_langue() {
	[ -f "$1" ] || return 1
	[ "$(grep -c '^[[:space:]]*language[[:space:]]*=' "$1")" = 1 ] &&
		grep -qx 'language = fr' "$1"
}
# controle_session_lang FICHIER : session.env exporte LANG=fr_FR.UTF-8, une
# seule fois, et aucune autre ligne active n'y touche à LANG, LANGUAGE ni LC_*
controle_session_lang() {
	local code
	[ -f "$1" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$1") || return 1
	[ "$(grep -cE '(^|[[:space:];])(export[[:space:]]+)?(LANG|LANGUAGE|LC_[A-Z]+)=' <<<"$code")" = 1 ] &&
		grep -qx 'export LANG=fr_FR.UTF-8' <<<"$code"
}
# controle_wlan RACINE (ztOS 0.3, 2026-11-24 ; remplace controle_wlan_inactif
# du 2026-11-23) : le Wi-Fi se charge au démarrage par zwlan-b1lte SEULEMENT.
# - zb1lte-premier-demarrage.conf, lignes actives : blacklist brcmfmac,
#   brcmfmac_wcc et pcie_exynos9820 (les listes noires restent) ; aucune ligne
#   active de modprobe.d ni de modules-load.d (etc et usr/lib) ne nomme l'hôte
#   PCIe, brcmfmac ou cfg80211 (ni « options … dry=0 », ni « install », ni
#   chargement par systemd-modules-load) ;
# - zwlan-b1lte.service lancé par « /usr/local/sbin/zwlan-b1lte charger », lié dans
#   multi-user.target.wants ; zwlan-b1lte-ok.service par « … interface-atteinte »,
#   après greetd.service et zwlan-b1lte.service, lié dans graphical.target.wants ;
# - le script exécutable ; dans son code (hors commentaires) : l'interrupteur
#   (zboot.wlan=off et /etc/ztos/wlan.off), la garde (en-cours, bloque),
#   « pcie-exynos9820 dry=0 », « brcmfmac », « reg set FR » ; ni rmmod, ni
#   devmem, ni i2c ;
# - NetworkManager activé (multi-user.target.wants) et usb0 non géré
#   (conf.d/50-zb1lte-usb0.conf : [keyfile], unmanaged-devices=interface-name:usb0) ;
# - zwlan et zwlan-guard (ceux de beyondx) absents.
controle_wlan() {
	local c=$1/etc/modprobe.d/zb1lte-premier-demarrage.conf code m f a b
	local s=$1/usr/local/sbin/zwlan-b1lte d=$1/etc/systemd/system
	[ -f "$c" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$c") || return 1
	for m in brcmfmac brcmfmac_wcc pcie_exynos9820; do
		grep -qx "blacklist $m" <<<"$code" || return 1
	done
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf \
		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		# sans tube vers grep -q (pipefail : SIGPIPE ferait manquer un refus)
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'pcie[-_]exynos9820|brcmfmac|cfg80211' <<<"$code" || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/zwlan-b1lte charger' "$d/zwlan-b1lte.service" 2>/dev/null || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zwlan-b1lte interface-atteinte' "$d/zwlan-b1lte-ok.service" 2>/dev/null || return 1
	a=$(grep '^After=' "$d/zwlan-b1lte-ok.service") || return 1
	grep -qw 'greetd\.service' <<<"$a" && grep -qw 'zwlan-b1lte\.service' <<<"$a" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zwlan-b1lte.service")" = /etc/systemd/system/zwlan-b1lte.service ] || return 1
	[ "$(readlink "$d/graphical.target.wants/zwlan-b1lte-ok.service")" = /etc/systemd/system/zwlan-b1lte-ok.service ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for m in 'zboot\.wlan=off' /etc/ztos/wlan.off en-cours bloque 'pcie-exynos9820 dry=0' brcmfmac 'reg set FR'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	! grep -qiE 'rmmod|devmem|i2c' <<<"$code" || return 1
	[ -L "$d/multi-user.target.wants/NetworkManager.service" ] || return 1
	f=$1/etc/NetworkManager/conf.d/50-zb1lte-usb0.conf
	grep -qx '\[keyfile\]' "$f" 2>/dev/null && grep -qx 'unmanaged-devices=interface-name:usb0' "$f" || return 1
	[ ! -e "$d/zwlan.service" ] && [ ! -e "$d/zwlan-guard.service" ]
}
# controle_gpu RACINE (ztOS 0.4, 2026-11-24) : panfrost se charge par
# zgpu-b1lte SEULEMENT, et jamais en réel d'office.
# - zb1lte-premier-demarrage.conf, ligne active « blacklist panfrost » ; aucune
#   ligne active de modprobe.d ni de modules-load.d (etc et usr/lib) ne nomme
#   panfrost ni gpu-sched (ni « options panfrost dry=0 », ni install, ni
#   chargement par systemd-modules-load) ;
# - zgpu-b1lte.service : « ExecStartPre=… charger », « ExecStart=… veille »,
#   Before=greetd.service, lié dans multi-user.target.wants ;
#   zgpu-b1lte-ok.service : « … interface-atteinte », après greetd.service et
#   zgpu-b1lte.service, lié dans graphical.target.wants ;
# - le script exécutable ; dans son code (hors commentaires) : l'interrupteur
#   (zboot.gpu=off, gpu.off), les modes (zboot.gpu=read, zboot.gpu=on), la
#   garde (en-cours, bloque), « modprobe panfrost dry= », le seuil 65 ; ni
#   rmmod, ni i2c, ni zacpm (aucune requête à l'APM) ; devmem par la seule
#   fonction lit(), à deux arguments (lecture) ;
# - ztOS 0.4.1 (décision de x13alx, 2026-11-26) : GPU actif d'office.
#   /etc/ztos/gpu.on PRÉSENT (fichier ordinaire vide, pas un lien) ; gpu.read
#   et gpu.off absents ; zgpu (celui de beyondx) absent ;
# - ztOS 0.4.1 : la garde n'est levée que si l'interface tourne vraiment :
#   dans le code, le PID stable de ztmetro (ZG_STABLE 20), le nœud de rendu de
#   panfrost (rendu_gpu, renderD), l'attente bornée (ZG_ATTENTE_UI 120) et
#   l'échec compté par la garde commune (zgarde_echec, 0.5 : « bloque » au
#   2e de suite ; zgarde_reste et zgarde_marque au chargement) avec une
#   alerte ; zgpu-b1lte-ok.service borné
#   (TimeoutStartSec=180).
controle_gpu() {
	local c=$1/etc/modprobe.d/zb1lte-premier-demarrage.conf code f a
	local s=$1/usr/local/sbin/zgpu-b1lte d=$1/etc/systemd/system
	[ -f "$c" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$c") || return 1
	grep -qx 'blacklist panfrost' <<<"$code" || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf 		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		# sans tube vers grep -q (pipefail : SIGPIPE ferait manquer un refus)
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'panfrost|gpu[-_]sched' <<<"$code" || return 1
	done
	grep -qx 'ExecStartPre=/usr/local/sbin/zgpu-b1lte charger' "$d/zgpu-b1lte.service" 2>/dev/null || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zgpu-b1lte veille' "$d/zgpu-b1lte.service" || return 1
	grep -qx 'Before=greetd.service' "$d/zgpu-b1lte.service" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zgpu-b1lte interface-atteinte' "$d/zgpu-b1lte-ok.service" 2>/dev/null || return 1
	a=$(grep '^After=' "$d/zgpu-b1lte-ok.service") || return 1
	grep -qw 'greetd\.service' <<<"$a" && grep -qw 'zgpu-b1lte\.service' <<<"$a" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zgpu-b1lte.service")" = /etc/systemd/system/zgpu-b1lte.service ] || return 1
	[ "$(readlink "$d/graphical.target.wants/zgpu-b1lte-ok.service")" = /etc/systemd/system/zgpu-b1lte-ok.service ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for f in 'zboot\.gpu=off' gpu.off 'zboot\.gpu=read' 'zboot\.gpu=on' en-cours bloque '$ZG_MODPROBE panfrost dry=$dry' 'chaud=${2:-65}'; do
		grep -qF -- "$f" <<<"$code" || return 1
	done
	! grep -qiE 'rmmod|i2c|zacpm' <<<"$code" || return 1
	# devmem : la valeur par défaut de ZG_DEVMEM, et un seul appel, dans lit()
	# (052-reveils, 2026-12-12 : lit() pose MOT au lieu d'afficher ; toujours
	# une seule lecture de 32 bits, jamais trois arguments)
	[ "$(grep -ci 'devmem' <<<"$code")" = 2 ] || return 1
	grep -qxF 'ZG_DEVMEM=${ZG_DEVMEM:-devmem}' <<<"$code" || return 1
	[ "$(grep -c 'ZG_DEVMEM "' <<<"$code")" = 1 ] && grep -qxF '	MOT=$($ZG_DEVMEM "$1" 32)' <<<"$code" || return 1
	# 0.4.1 : la garde levée seulement si l'interface tourne vraiment
	for f in 'ZG_STABLE=${ZG_STABLE:-20}' 'ZG_ATTENTE_UI=${ZG_ATTENTE_UI:-120}' 'ZG_ZTMETRO=${ZG_ZTMETRO:-/usr/local/bin/ztmetro}' \
		'n=$(rendu_gpu "$p")' '"$ZG_SYS"/class/drm/renderD*' '= panfrost ] || continue' \
		'if [ "$vu" -ge "$ZG_STABLE" ]; then' 'zgarde_echec "$ZG_ETAT" "interface : $raison (après $t s)"' \
		'zgarde_reste "$ZG_ETAT"' 'zgarde_marque "$ZG_ETAT"' 'alerte "interface non validée'; do
		grep -qF -- "$f" <<<"$code" || return 1
	done
	grep -qx 'TimeoutStartSec=180' "$d/zgpu-b1lte-ok.service" || return 1
	# 0.4.1 : gpu.on dans l'image (fichier vide, pas un lien), ni read ni off
	[ -f "$1/etc/ztos/gpu.on" ] && [ ! -L "$1/etc/ztos/gpu.on" ] && [ ! -s "$1/etc/ztos/gpu.on" ] || return 1
	[ ! -e "$1/etc/ztos/gpu.read" ] && [ ! -L "$1/etc/ztos/gpu.read" ] || return 1
	[ ! -e "$1/etc/ztos/gpu.off" ] && [ ! -L "$1/etc/ztos/gpu.off" ] || return 1
	[ ! -e "$d/zgpu.service" ]
}
# controle_zlowbatt RACINE (lot G) : zlowbatt.service (veille) et
# zlowbatt-boot.service (demarrage, Before=greetd.service) présents, lancés
# par /usr/local/bin/zlowbatt et activés dans multi-user.target ; le script
# exécutable, et dans son code (hors commentaires) : ni i2c*, ni devmem, ni
# écriture dans /sys ou /proc, ni /dev/ autre que /dev/kmsg et /dev/null
controle_zlowbatt() {
	local s=$1/usr/local/bin/zlowbatt d=$1/etc/systemd/system code u
	[ -x "$s" ] || return 1
	grep -qx 'ExecStart=/usr/local/bin/zlowbatt veille' "$d/zlowbatt.service" 2>/dev/null || return 1
	grep -qx 'ExecStart=/usr/local/bin/zlowbatt demarrage' "$d/zlowbatt-boot.service" 2>/dev/null || return 1
	grep -qx 'Before=greetd.service' "$d/zlowbatt-boot.service" || return 1
	for u in zlowbatt zlowbatt-boot; do
		[ "$(readlink "$d/multi-user.target.wants/$u.service")" = /etc/systemd/system/$u.service ] || return 1
	done
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	! grep -qiE 'i2c|devmem|> *"?/(sys|proc)/' <<<"$code" &&
		! grep -oE '/dev/[a-z0-9_/-]*' <<<"$code" | grep -qvxE '/dev/(kmsg|null)'
}
# controle_chaleur RACINE (2026-12-13) : zchaleur-b1lte exécutable, lancé
# par son unité, activée dans multi-user.target, seuils 450 et 550 (0,1 °C) ;
# dans son code (hors commentaires) : ni i2c, ni devmem, ni écriture dans
# /sys ou /proc, et aucun /dev/ autre que /dev/kmsg et /dev/input
controle_chaleur() {
	local s=$1/usr/local/sbin/zchaleur-b1lte d=$1/etc/systemd/system code
	[ -x "$s" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zchaleur-b1lte' "$d/zchaleur-b1lte.service" 2>/dev/null || return 1
	[ "$(readlink "$d/multi-user.target.wants/zchaleur-b1lte.service")" = /etc/systemd/system/zchaleur-b1lte.service ] || return 1
	grep -qF "ALERTE = int(E('ZC_ALERTE', '450'))" "$s" && grep -qF "COUPURE = int(E('ZC_COUPURE', '550'))" "$s" || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	! grep -qiE 'i2c|devmem' <<<"$code" &&
		! grep -qE "open\([^)]*(/sys|/proc)[^)]*'w'" <<<"$code" &&
		! grep -oE '/dev/[a-z0-9_/-]*' <<<"$code" | grep -qvxE '/dev/(kmsg|input)'
}
# controle_taille FICHIER (lot G) : la config de ztMETRO a exactement une
# ligne display_size, et c'est « display_size = compact » (0.875 de l'échelle
# automatique : 3.5 sur le S10) ; aucune ligne scale active autre que « auto »,
# qui ferait ignorer display_size
controle_taille() {
	[ -f "$1" ] || return 1
	[ "$(grep -c '^[[:space:]]*display_size[[:space:]]*=' "$1")" = 1 ] &&
		grep -qx 'display_size = compact' "$1" &&
		! grep -E '^[[:space:]]*scale[[:space:]]*=' "$1" | grep -qvE '=[[:space:]]*auto[[:space:]]*$'
}
# controle_veille FICHIER (version corrective de la 0.5, 2026-12-06, décision
# de x13alx) : la config de ztMETRO a exactement une ligne timeout, et c'est
# « timeout = 60 » (veille de l'écran à 1 minute, une valeur de la liste de
# Paramètres : 30, 60, 180, 300, 0 ; le 120 de beyondx n'y est pas)
controle_veille() {
	[ -f "$1" ] || return 1
	[ "$(grep -c '^[[:space:]]*timeout[[:space:]]*=' "$1")" = 1 ] &&
		grep -qx 'timeout = 60' "$1"
}
# controle_bienvenue FICHIER (lot G ; corrigé le 2026-11-24 : la ligne 8 de
# notre ztmetro-session, un commentaire qui cite os.ztos.welcome, faisait
# échouer la construction) : aucune ligne de code (hors lignes de
# commentaire, même indentées) ne nomme welcome
controle_bienvenue() {
	local code
	[ -f "$1" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$1") || return 1
	! grep -qi 'welcome' <<<"$code"
}
# controle_tuiles FICHIER (lot G ; même correction) : sur les lignes que
# ztMETRO lit (il saute celles qui commencent par #, ztmetro.c, lecture des
# tuiles), la tuile Terminal lance foot ; ni gnome-terminal, ni welcome, ni
# updates
controle_tuiles() {
	local code
	[ -f "$1" ] || return 1
	code=$(grep -v '^#' "$1") || return 1
	grep -qx 'medium | accent | Terminal | terminal | foot' <<<"$code" &&
		! grep -qiE 'gnome-terminal|welcome|updates' <<<"$code"
}
# controle_osrelease_modele FICHIER (ztOS 0.4, 2026-11-24) : le modèle
# d'os-release de la couche, un vrai fichier ; la version et le noyau n'y
# sont que des balises, une fois chacune (build-b1lte-image.sh les remplace
# ensuite : remplace_balises, controle_osrelease), sans BUILD_ID
controle_osrelease_modele() {
	local l
	[ -f "$1" ] && [ ! -L "$1" ] || return 1
	for l in 'PRETTY_NAME="ztOS @ZTOS_PRETTY@"' 'VERSION="@ZTOS_PRETTY@"' \
		'VERSION_ID="@ZTOS_VERSION_ID@"' 'ZTOS_KERNEL="@ZTOS_KERNEL@"'; do
		[ "$(grep -cxF -- "$l" "$1")" = 1 ] || return 1
	done
	! grep -qE '^(BUILD_ID|IMAGE_VERSION)=|[0-9]+\.[0-9]+[ -]alpha' "$1"
}
# controle_anciens_noms RACINE (2026-11-24, décision de x13alx : plus aucun
# « b1 », tout devient « b1lte ») : aucun ancien nom installé, ni comme nom
# de fichier ou de dossier (/etc, /usr/local, /usr/bin, /var/lib), ni dans le
# contenu des fichiers texte de /etc, /usr/local, /var/lib et /usr/bin/z*.
# « zwlan-b1lte » passe (« l » après « -b1 ») ; les micrologiciels de Samsung
# (« bcmdhd_sta.bin_b1 », « nvram.txt_CS01_semco_b1 ») aussi : « _b1 », pas
# « -b1 ». zgpu-b1 (ztOS 0.4, nom d'étude jamais installé) aussi.
ANCIENS_NOMS_RE='(^|[^[:alnum:]_])(z(wlan|acpm|chg|touch|ufs|super|verrou|flash|vendor-firmware|boot-firstboot|gpu)-b1([^[:alnum:]]|$)|zb1-|10-b1-)'
controle_anciens_noms() {
	local r=$1 d n
	for d in etc usr/local usr/bin var/lib; do
		[ -d "$r/$d" ] || continue
		n=$(find "$r/$d" -xdev -printf '/%P\n' | grep -E "$ANCIENS_NOMS_RE" | head -n 3)
		[ -z "$n" ] || { echo "ancien nom installé dans /$d :" >&2; printf '    %s\n' $n >&2; return 1; }
	done
	n=$( { for d in etc usr/local var/lib; do [ -d "$r/$d" ] && find "$r/$d" -xdev -type f -print0; done
		find "$r/usr/bin" -maxdepth 1 -type f -name 'z*' -print0 2>/dev/null; } |
		xargs -0r grep -lIE -- "$ANCIENS_NOMS_RE" 2>/dev/null | head -n 3)
	[ -z "$n" ] || { echo "ancien nom cité dans :" >&2; printf '    %s\n' $n >&2; return 1; }
}
# controle_son RACINE (ztOS 0.4, 2026-11-24, docs/etudes/son-etude.md 3.3) : le son se
# charge au démarrage par zson-b1lte SEULEMENT, avec ses garde-fous.
# - zson-b1lte.service lancé par « /usr/local/sbin/zson-b1lte charger »,
#   Before=greetd.service, lié dans multi-user.target.wants (activé d'office,
#   décision 3) ; zson-b1lte-ok.service par « … interface-atteinte », après
#   greetd.service et zson-b1lte.service, lié dans graphical.target.wants ;
# - le script exécutable ; dans son code (hors commentaires) : l'interrupteur
#   (zboot.son=off, /etc/ztos/son.off), la garde (en-cours, bloque), le module
#   snd-zrn-abox-b1lte, « Earpiece Only » à off en début de session ; ni rmmod,
#   ni devmem, ni outil i2c, ni dry= passé à modprobe ;
# - ztOS 0.4.1 (x13alx, 2026-11-26) : dans le code du script, le calibrage à
#   23 °C des deux amplis (dsp_calibrate, dsp_calibrate_rcv) borné par
#   timeout, accepté de 5 à 8 ohms, le plafond de secours -192 écrit dans
#   vol_cap avec une alerte, le contrôle au plafond (vol_max + 816), le
#   volume de session 66 % (wpctl) ; zson-b1lte.service : TimeoutStartSec=150
#   et rien qui fasse dépendre greetd du son (aucune ligne Requires=,
#   Requisite=, BindsTo= ni PartOf= qui nomme zson-b1lte dans les unités et
#   leurs .d de /etc et /usr/lib) ; l'unité de session après wireplumber ;
#   alsactl neutralisé : 90-alsa-restore.rules, alsa-restore, alsa-state et
#   alsa-card-wait@ masqués (liens vers /dev/null dans /etc) ;
# - /etc/modprobe.d/zson-b1lte.conf : une seule ligne « options » active, pour
#   snd-zrn-abox-b1lte, avec les gains de Samsung 17 / 17 / 16 et leur source
#   en commentaire (mixer_paths.xml, l.3457-3461 et l.3442-3444), vol_max
#   entier de -816 à -48 (jamais au-dessus de -6 dB), dry absent ou 0 ;
# - aucun autre fichier actif de modprobe.d ni de modules-load.d (etc et
#   usr/lib) ne nomme le module ;
# - ztOS 0.5 (x13alx, 2026-12-06, docs/etudes/etude-sons-courts.md) : « Haut-parleurs »
#   avec node.pause-on-idle = false et session.suspend-timeout-seconds = 30,
#   une fois chacun ; aucune autre ligne active de pipewire.conf.d ni de
#   wireplumber.conf.d (etc et usr/share) ne les nomme ;
# - PipeWire : la sortie sur hw:ZrnAboxB1lte,0 (priorité 2000) et la sortie
#   « zrn-ecouteur » (priorité 1000) ; WirePlumber : ACP écarté de la carte ;
# - début de session (décision 2 de x13alx) : WirePlumber ne restaure ni la sortie
#   par défaut ni celle des applications (52-zrn-sortie.conf ; aucune autre
#   ligne active de wireplumber.conf.d ne les remet à true) ;
#   zson-b1lte-session.service (« … session ») lié dans
#   /etc/systemd/user/default.target.wants ;
# - ni zaudio* (celui du S10 5G, avec le VSS du modem), ni ztos-soundd.
controle_son() {
	local r=$1 d=$1/etc/systemd/system s=$1/usr/local/sbin/zson-b1lte
	local c=$1/etc/modprobe.d/zson-b1lte.conf code m f l a v
	grep -qx 'ExecStart=/usr/local/sbin/zson-b1lte charger' "$d/zson-b1lte.service" 2>/dev/null || return 1
	grep -qx 'Before=greetd.service' "$d/zson-b1lte.service" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zson-b1lte interface-atteinte' "$d/zson-b1lte-ok.service" 2>/dev/null || return 1
	a=$(grep '^After=' "$d/zson-b1lte-ok.service") || return 1
	grep -qw 'greetd\.service' <<<"$a" && grep -qw 'zson-b1lte\.service' <<<"$a" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zson-b1lte.service")" = /etc/systemd/system/zson-b1lte.service ] || return 1
	[ "$(readlink "$d/graphical.target.wants/zson-b1lte-ok.service")" = /etc/systemd/system/zson-b1lte-ok.service ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for m in 'zboot\.son=off' /etc/ztos/son.off en-cours bloque snd-zrn-abox-b1lte \
		"cset name='Earpiece Only' off" \
		VOL_SECOURS=-192 CAL_AMB=23 'CAL_MIN=50000 CAL_MAX=80000' VOL_SESSION=66% \
		'rb=$(calibre bot dsp_calibrate)' 'rr=$(calibre rcv dsp_calibrate_rcv)' \
		'until e=$($ZS_TIMEOUT "$ZS_ATTENTE_CAL" bash -c' \
		'$ZS_TIMEOUT "$ZS_SILENCE_MAX" $ZS_APLAY -q -D "hw:$CARTE,0"' \
		'if echo "$VOL_SECOURS" > "$PAR/vol_cap"' 'alerte "calibrage raté' \
		'ctrl=$((plafond + 816))' "cset name='Speaker Playback Volume' \"\$ctrl\"" \
		'$ZS_WPCTL set-volume @DEFAULT_AUDIO_SINK@ "$VOL_SESSION"'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	! grep -qiE 'rmmod|devmem|i2c(get|set|transfer|detect|dump)|MODPROBE[^;|&]*dry=' <<<"$code" || return 1
	# les options : une seule ligne active, la nôtre
	[ -f "$c" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$c" | grep .) || return 1
	[ "$(grep -c . <<<"$code")" = 1 ] || return 1
	l=$(grep -E '^[[:space:]]*options[[:space:]]+snd[-_]zrn[-_]abox[-_]b1lte[[:space:]]' <<<"$code") || return 1
	for m in gain_dual_bot=17 gain_dual_rcv=17 gain_handset_rcv=16; do
		grep -qE "(^|[[:space:]])$m([[:space:]]|$)" <<<"$l" || return 1
	done
	[ "$(grep -oE '(^|[[:space:]])gain_[a-z_]+=' <<<"$l" | grep -c .)" = 3 ] || return 1
	v=$(grep -oE '(^|[[:space:]])vol_max=-?[0-9]+([[:space:]]|$)' <<<"$l" | tr -d ' \t' | sed 's/^vol_max=//')
	[ -n "$v" ] && [ "$(grep -oE '(^|[[:space:]])vol_max=' <<<"$l" | grep -c .)" = 1 ] || return 1
	[ "$v" -ge -816 ] && [ "$v" -le -48 ] || return 1
	! grep -qE '(^|[[:space:]])dry=([^0]|0[^[:space:]])' <<<"$l" || return 1
	grep -q 'mixer_paths\.xml' "$c" && grep -q 'l\.3457-3461' "$c" && grep -q 'l\.3442-3444' "$c" || return 1
	# personne d'autre ne charge ni ne règle le module
	for f in "$r"/etc/modprobe.d/*.conf "$r"/usr/lib/modprobe.d/*.conf \
		"$r"/etc/modules-load.d/*.conf "$r"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] && [ "$f" != "$c" ] || continue
		code=$(grep -vE '^[[:space:]]*(#|;)' "$f") || continue
		! grep -qiE 'snd[-_]zrn[-_]abox' <<<"$code" || return 1
	done
	# PipeWire et WirePlumber
	f=$r/etc/pipewire/pipewire.conf.d/51-zrn-speakers.conf
	code=$(grep -v '^[[:space:]]*#' "$f" 2>/dev/null) || return 1
	grep -qF 'api.alsa.path = "hw:ZrnAboxB1lte,0"' <<<"$code" && grep -qF 'node.name = "zrn-ecouteur"' <<<"$code" || return 1
	grep -qxF '      priority.session = 2000' <<<"$code" && grep -qxF '        priority.session = 1000' <<<"$code" || return 1
	# 0.5 : sons courts (jamais d'arrêt sans fermeture, fermée au bout de 30 s)
	[ "$(grep -cxF '      node.pause-on-idle = false' <<<"$code")" = 1 ] &&
		[ "$(grep -cxF '      session.suspend-timeout-seconds = 30' <<<"$code")" = 1 ] &&
		[ "$(grep -cE 'node\.pause-on-idle|session\.suspend-timeout-seconds' <<<"$code")" = 2 ] || return 1
	for l in "$r"/etc/pipewire/pipewire.conf.d/*.conf "$r"/usr/share/pipewire/pipewire.conf.d/*.conf \
		"$r"/etc/wireplumber/wireplumber.conf.d/*.conf "$r"/usr/share/wireplumber/wireplumber.conf.d/*.conf; do
		[ -f "$l" ] && [ "$l" != "$f" ] || continue
		! grep -v '^[[:space:]]*#' "$l" | grep -qE 'node\.pause-on-idle|session\.suspend-timeout-seconds' || return 1
	done
	f=$r/etc/wireplumber/wireplumber.conf.d/51-zrn-abox.conf
	code=$(grep -v '^[[:space:]]*#' "$f" 2>/dev/null) || return 1
	grep -qF 'alsa_card.platform-snd-zrn-abox-b1lte' <<<"$code" && grep -qF 'device.disabled = true' <<<"$code" || return 1
	# début de session (décision 2) : rien de restauré, Earpiece Only à off
	f=$r/etc/wireplumber/wireplumber.conf.d/52-zrn-sortie.conf
	code=$(grep -v '^[[:space:]]*#' "$f" 2>/dev/null) || return 1
	grep -qxF '  node.restore-default-targets = false' <<<"$code" &&
		grep -qxF '  node.stream.restore-target = false' <<<"$code" || return 1
	for f in "$r"/etc/wireplumber/wireplumber.conf.d/*.conf "$r"/usr/share/wireplumber/wireplumber.conf.d/*.conf; do
		[ -f "$f" ] || continue
		code=$(grep -v '^[[:space:]]*#' "$f") || continue
		! grep -qE 'restore-(default-targets|target)[[:space:]]*=[[:space:]]*true' <<<"$code" || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/zson-b1lte session' "$r/etc/systemd/user/zson-b1lte-session.service" 2>/dev/null || return 1
	[ "$(readlink "$r/etc/systemd/user/default.target.wants/zson-b1lte-session.service")" = \
		/etc/systemd/user/zson-b1lte-session.service ] || return 1
	# ztOS 0.4.1 : délais bornés, greetd jamais retenu par le son, session
	# après WirePlumber, alsactl neutralisé
	grep -qx 'TimeoutStartSec=150' "$d/zson-b1lte.service" || return 1
	grep -qx 'TimeoutStartSec=60' "$r/etc/systemd/user/zson-b1lte-session.service" || return 1
	a=$(grep '^After=' "$r/etc/systemd/user/zson-b1lte-session.service") || return 1
	grep -qw 'wireplumber\.service' <<<"$a" || return 1
	for f in "$d"/*.service "$d"/*.service.d/*.conf "$r"/usr/lib/systemd/system/*.service \
		"$r"/usr/lib/systemd/system/*.service.d/*.conf; do
		[ -f "$f" ] || continue
		! grep -qE '^[[:space:]]*(Requires|Requisite|BindsTo|PartOf)[[:space:]]*=.*zson' "$f" || return 1
	done
	[ "$(readlink "$r/etc/udev/rules.d/90-alsa-restore.rules")" = /dev/null ] || return 1
	for f in alsa-restore alsa-state alsa-card-wait@; do
		[ "$(readlink "$d/$f.service")" = /dev/null ] || return 1
	done
	# ni zaudio, ni ztos-soundd
	for f in "$d"/zaudio* "$r"/etc/systemd/user/ztos-soundd.service "$r"/usr/local/bin/ztos-soundd; do
		[ ! -e "$f" ] || return 1
	done
	return 0
}
# controle_zmesure RACINE (ztOS 0.4, 2026-11-24) : l'outil de mesure, en
# LECTURE SEULE et JAMAIS activé d'office.
# - zmesure-b1lte.service : « /usr/local/sbin/zmesure-b1lte mesure »,
#   oneshot, /sys et /proc en lecture seule (ProtectKernelTunables=yes),
#   racine en lecture seule (ProtectSystem=strict), journal par
#   LogsDirectory=ztos/mesures, seule capacité CAP_SYS_RAWIO ;
# - zmesure-b1lte.timer : toutes les 60 s, [Install] WantedBy=timers.target ;
#   AUCUN lien vers lui ni vers le service dans un .wants (activé à la main) ;
# - le script exécutable ; dans son code (hors commentaires) : ni i2c*, ni
#   modprobe, ni rmmod, ni zacpm ; devmem par la seule fonction lit(), à deux
#   arguments (lecture) ; aucune redirection vers /sys, /proc, $ZM_SYS ou
#   $ZM_PROC ; journal plafonné (ZM_MAX, ZM_GARDE) ;
# - PLL_G3D (CMU_G3D, jamais lue sur le S10) lue à UN seul endroit, derrière
#   g3d_allume : bit 0 du statut PMU du G3D 0x15862104 dans TOUS les cas
#   (comme zgpu-b1lte) ; aucun raccourci par panfrost ou power/control (en
#   simulation, panfrost peut être lié sans que le domaine soit allumé).
controle_zmesure() {
	local d=$1/etc/systemd/system s=$1/usr/local/sbin/zmesure-b1lte code l
	code=$(grep -v '^[[:space:]]*#' "$d/zmesure-b1lte.service" 2>/dev/null) || return 1
	for l in 'Type=oneshot' 'ExecStart=/usr/local/sbin/zmesure-b1lte mesure' 'ProtectKernelTunables=yes' \
		'ProtectSystem=strict' 'LogsDirectory=ztos/mesures' 'CapabilityBoundingSet=CAP_SYS_RAWIO'; do
		grep -qxF "$l" <<<"$code" || return 1
	done
	! grep -qE '^(ReadWritePaths|ExecStartPre|ExecStartPost|ExecStop)=' <<<"$code" || return 1
	code=$(grep -v '^[[:space:]]*#' "$d/zmesure-b1lte.timer" 2>/dev/null) || return 1
	grep -qxF 'OnUnitActiveSec=60' <<<"$code" && grep -qxF 'WantedBy=timers.target' <<<"$code" || return 1
	for l in "$d"/*.wants/zmesure-b1lte.* "$1"/usr/lib/systemd/system/*.wants/zmesure-b1lte.*; do
		[ ! -e "$l" ] && [ ! -L "$l" ] || return 1
	done
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	! grep -qiE 'i2c|modprobe|rmmod|zacpm' <<<"$code" || return 1
	[ "$(grep -ci 'devmem' <<<"$code")" = 2 ] || return 1
	grep -qxF 'ZM_DEVMEM=${ZM_DEVMEM:-devmem}' <<<"$code" || return 1
	[ "$(grep -c 'ZM_DEVMEM "' <<<"$code")" = 1 ] && grep -qF '	v=$($ZM_DEVMEM "$1" 32 2>/dev/null)' <<<"$code" || return 1
	! grep -qE '>>?[[:space:]]*"?(/sys|/proc|\$\{?ZM_SYS|\$\{?ZM_PROC)' <<<"$code" || return 1
	# PLL_G3D : une seule lecture, derrière la garde du domaine G3D
	[ "$(grep -c '\$PLL_G3D\|0x1a240140' <<<"$code")" = 2 ] || return 1
	grep -qxF 'PLL_G3D=0x1a240140		# PLL_CON0_PLL_G3D (lecture seule, comme « zgpu-b1lte etat »), G3D allumé seulement' <<<"$code" || return 1
	grep -qxF '	elif g3d_allume && pll=$(lit $PLL_G3D); then' <<<"$code" || return 1
	grep -qxF 'PMU_G3D=0x15862104		# statut du domaine G3D, bit 0 (comme zgpu-b1lte, L1)' <<<"$code" || return 1
	# g3d_allume : exactement « local p », la lecture du PMU, le bit 0 ; rien d'autre
	[ "$(sed -n '/^g3d_allume() {$/,/^}$/p' <<<"$code" | tr '\n' '|')" = \
		'g3d_allume() {|	local p|	p=$(lit $PMU_G3D) || return 1|	[ $((p & 1)) = 1 ]|}|' ] || return 1
	! grep -q 'power/control' <<<"$code" || return 1
	grep -qxF 'ZM_MAX=${ZM_MAX:-1048576}' <<<"$code" && grep -qxF 'ZM_GARDE=${ZM_GARDE:-4}' <<<"$code"
}
# controle_store RACINE (ztOS 0.4, 2026-11-24, décision de x13alx) : le Store peut
# installer. Ses cinq fichiers de beyondx (gardés par build-b1lte-image.sh hors
# de skip.txt) sont là, en fichiers ordinaires (pas de lien) ; les deux services
# lancent ztstore-helper ; ztstore-helper et ztstore-aur sont exécutables ; la
# règle polkit demande le mot de passe de la personne (AUTH_SELF), pour SES
# deux unités seulement, et ne dit jamais « YES » (aucune installation sans mot
# de passe). Les mises à jour de beyondx (ztos-update*, qui tirent les versions
# de ztOS de Zerone) sont absentes, et rien sous systemd ne les nomme.
# 0.5.2 (052-sans-aur) : relu avant forme_b, donc sur la forme A et sur la
# racine de la forme B avant le retrait ; ensuite, controle_sans_store.
# controle_tactile RACINE (ztOS 0.5.1, 2026-12-06, T1 de
# docs/etudes/etude-ecran-eteint.md, décision de x13alx) : le tactile au repos écran
# éteint, lancé par ztMETRO (correctif 0061) au travers de polkit.
# - ztactile-b1lte : fichier ordinaire, exécutable ; dans son code (hors
#   commentaires) : la seule écriture est « echo "$VAL" > "$F" », F étant
#   l'entrée inhibited de 1-0048 ; simulation sauf zboot.tactile=on ou
#   tactile.on ; ni devmem, ni i2c, ni zacpm, ni bind/unbind, ni systemctl ;
# - ztactile-b1lte@.service : « … %i », sans [Install], lié nulle part ;
# - tactile.on absent de l'image ;
# - 50-ztactile-b1lte.rules : fichier ordinaire, une seule règle, un seul
#   « YES », pour manage-units, les unités ztactile-b1lte@on.service et
#   @off.service seulement, le verbe start, une session locale et active.
controle_tactile() {
	local r=$1 s d g code n
	s=$r/usr/local/sbin/ztactile-b1lte d=$r/etc/systemd/system g=$r/etc/polkit-1/rules.d/50-ztactile-b1lte.rules
	[ -f "$s" ] && [ ! -L "$s" ] && [ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for n in 'DEV=1-0048' 'case " $(cat "$CMDLINE_F" 2>/dev/null) " in *" zboot.tactile=on "*) MODE=reel ;; esac' \
		'[ -e "$CONF/tactile.on" ] && MODE=reel' 'if [ "$MODE" != reel ]; then' 'if ! echo "$VAL" > "$F" 2>/dev/null; then'; do
		grep -qF -- "$n" <<<"$code" || return 1
	done
	grep -q 'bus/i2c/devices/$DEV/input/input\*/inhibited' <<<"$code" || return 1
	# cibles des redirections : l'entrée, le journal du noyau, le verrou, rien d'autre
	[ "$(grep -oE '[0-9]?>+ *"[^"]*"' <<<"$code" | sed -E 's/^[0-9]?>+ *//' | sort -u | tr '\n' ' ')" = '"$F" "$KMSG" "$RUN/verrou" ' ] || return 1
	! grep -qE '>+ *[^ &"/]|>+ */[^d]|\btee\b' <<<"$code" || return 1
	! grep -qiE 'devmem|i2cset|i2ctransfer|zacpm|bind|modprobe|rmmod|systemctl' <<<"$code" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/ztactile-b1lte %i' "$d/ztactile-b1lte@.service" 2>/dev/null || return 1
	! grep -qx '\[Install\]' "$d/ztactile-b1lte@.service" || return 1
	n=$(find "$d" -name 'ztactile-b1lte@*' -path '*.wants/*' 2>/dev/null | wc -l)
	[ "$n" = 0 ] || return 1
	[ ! -e "$r/etc/ztos/tactile.on" ] || return 1
	[ -f "$g" ] && [ ! -L "$g" ] || return 1
	code=$(grep -v '^[[:space:]]*//' "$g") || return 1
	[ "$(grep -c 'polkit\.addRule' <<<"$code")" = 1 ] && [ "$(grep -c 'polkit\.Result\.' <<<"$code")" = 1 ] || return 1
	[ "$(grep -o 'action\.lookup("unit") == "[^"]*"' <<<"$code" | sort | tr '\n' ' ')" = \
		'action.lookup("unit") == "ztactile-b1lte@off.service" action.lookup("unit") == "ztactile-b1lte@on.service" ' ] || return 1
	for n in 'if (action.id == "org.freedesktop.systemd1.manage-units" &&' 'action.lookup("verb") == "start" &&' \
		'subject.local && subject.active) {' 'return polkit.Result.YES;'; do
		grep -qF -- "$n" <<<"$code" || return 1
	done
}
# controle_gardes RACINE (ztOS 0.5, 2026-12-06, point 2 de x13alx) : les trois
# gardes anti-boucle (GPU, Wi-Fi, son) partagent zgarde-b1lte, et leur reprise
# passe par le menu marche/arrêt de ztMETRO (correctif 0033), sans sudo.
# - /usr/local/lib/ztos/zgarde-b1lte : fichier ordinaire ; dans son code (hors
#   commentaires) : la batterie de /run/zbatt, les seuils 10 % et 3 400 mV
#   (coupure d'alimentation), « bloque » au 2e échec de suite ; ni devmem, ni
#   i2c, ni modprobe, ni rmmod, ni écriture dans /sys ;
# - zgpu-b1lte, zwlan-b1lte et zson-b1lte la chargent (« . "$Z?_LIB" ») ;
# - zgardes-b1lte exécutable ; sa reprise ne retire que « bloque » et
#   « echecs » des trois gardes (ni « en-cours », ni les interrupteurs) ;
# - zgardes-avertir-b1lte.service : « … avertir », après greetd, lié dans
#   graphical.target.wants ; zgardes-reprise-b1lte.service : « … reprise »,
#   sans [Install], lié nulle part (seul ztMETRO le lance) ;
# - 50-zgardes-b1lte.rules : fichier ordinaire, une seule règle, un seul
#   « YES », pour manage-units, l'unité zgardes-reprise-b1lte.service, le verbe
#   start, et une session locale et active.
controle_gardes() {
	local r=$1 l s d code g n
	l=$r/usr/local/lib/ztos/zgarde-b1lte s=$r/usr/local/sbin/zgardes-b1lte d=$r/etc/systemd/system
	[ -f "$l" ] && [ ! -L "$l" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$l") || return 1
	for g in 'ZGARDE_BATT=${ZGARDE_BATT:-/run/zbatt}' 'ZGARDE_CAP=${ZGARDE_CAP:-10}' 'ZGARDE_UV=${ZGARDE_UV:-3400000}' \
		'	if [ "$n" -ge 2 ]; then' 'zgarde_reste() {' 'zgarde_leve() {'; do
		grep -qF -- "$g" <<<"$code" || return 1
	done
	! grep -qiE 'devmem|i2c|modprobe|rmmod|> *"?/sys' <<<"$code" || return 1
	for g in "$r/usr/local/sbin/zgpu-b1lte:ZG" "$r/usr/local/sbin/zwlan-b1lte:ZW" "$r/usr/local/sbin/zson-b1lte:ZS"; do
		grep -qx "\. \"\$${g##*:}_LIB\" || .*" "${g%:*}" 2>/dev/null || return 1
	done
	[ -f "$s" ] && [ ! -L "$s" ] && [ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	grep -qxF 'GARDES="zgpu-b1lte zwlan-b1lte zson-b1lte zrepos-b1lte"' <<<"$code" && grep -qxF '		for f in bloque echecs; do' <<<"$code" || return 1
	! grep -qiE 'en-cours|\.off|devmem|i2c|modprobe|rmmod|systemctl' <<<"$code" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zgardes-b1lte avertir' "$d/zgardes-avertir-b1lte.service" 2>/dev/null || return 1
	grep '^After=' "$d/zgardes-avertir-b1lte.service" | grep -qw 'greetd\.service' || return 1
	[ "$(readlink "$d/graphical.target.wants/zgardes-avertir-b1lte.service")" = /etc/systemd/system/zgardes-avertir-b1lte.service ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zgardes-b1lte reprise' "$d/zgardes-reprise-b1lte.service" 2>/dev/null || return 1
	! grep -qx '\[Install\]' "$d/zgardes-reprise-b1lte.service" || return 1
	n=$(find "$d" -name 'zgardes-reprise-b1lte.service' -path '*.wants/*' 2>/dev/null | wc -l)
	[ "$n" = 0 ] || return 1
	g=$r/etc/polkit-1/rules.d/50-zgardes-b1lte.rules
	[ -f "$g" ] && [ ! -L "$g" ] || return 1
	code=$(grep -v '^[[:space:]]*//' "$g") || return 1
	[ "$(grep -c 'polkit\.addRule' <<<"$code")" = 1 ] && [ "$(grep -c 'polkit\.Result\.' <<<"$code")" = 1 ] || return 1
	for g in 'if (action.id == "org.freedesktop.systemd1.manage-units" &&' \
		'action.lookup("unit") == "zgardes-reprise-b1lte.service" &&' 'action.lookup("verb") == "start" &&' \
		'subject.local && subject.active) {' 'return polkit.Result.YES;'; do
		grep -qF -- "$g" <<<"$code" || return 1
	done
}
# controle_store_cles RACINE (ztOS 0.5, 2026-12-06, décision 1.4 de x13alx) :
# ztstore-helper envoie les clés store.installed et store.removed (traduites
# par ztMETRO), plus aucun titre anglais (« Installed », « Removed ») ;
# complété le 2026-12-12 (0.5.2, 052-magasin) : la garde de lecture seule
# (base de pacman non inscriptible : refus, rien demandé à pacman) est là, une
# fois, avant le premier appel à pacman
# 0.5.2 (052-sans-aur) : relu par layer.sh, avant forme_b (forme A, et forme B
# avant le retrait de ztstore-helper ; ensuite, controle_sans_store).
controle_store_cles() {
	local h=$1/usr/local/sbin/ztstore-helper code g p
	[ -f "$h" ] && [ ! -L "$h" ] && [ -x "$h" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$h") || return 1
	[ "$(grep -c 'tell store\.installed ' <<<"$code")" = 2 ] &&
		[ "$(grep -c 'tell store\.removed ' <<<"$code")" = 1 ] &&
		! grep -qE 'tell "?(Installed|Removed)' <<<"$code" || return 1
	g=$(grep -nxF '	[ -w "$(pacman-conf DBPath)" ] || fail "the system is read-only: nothing can be installed or removed"' \
		<<<"$code" | cut -d: -f1 || true)
	p=$(grep -n 'pacman --noconfirm' <<<"$code" | head -n 1 | cut -d: -f1 || true)
	[ -n "$g" ] && [ -n "$p" ] && [ "$(wc -l <<<"$g")" = 1 ] && [ "$g" -lt "$p" ]
}
# pieces_store : les cinq pièces d'installation du Store, relatives à la
# racine (gardées hors de skip.txt par build-b1lte-image.sh, ztstore-helper
# remplacé par notre copie) ; exigées par controle_store (forme A), retirées
# par forme_b et absentes selon controle_sans_store (forme B)
pieces_store() {
	printf '%s\n' etc/systemd/system/ztstore-install@.service etc/systemd/system/ztstore-admin@.service \
		etc/polkit-1/rules.d/50-ztstore.rules usr/local/sbin/ztstore-helper \
		usr/local/libexec/ztstore/ztstore-aur
}
# controle_sans_store RACINE (0.5.2, 2026-12-12, 052-sans-aur, décision de
# x13alx : sur le système en lecture seule, ni AUR ni outils d'installation) :
# en forme B, sur l'image finie, aucune des cinq pièces (pieces_store), ni
# leur dossier /usr/local/libexec/ztstore, ni sous un lien ; aucun fichier
# nommé ztstore-install@, ztstore-admin@, ztstore-helper, ztstore-aur ou
# 50-ztstore.rules ailleurs dans les unités, polkit, /usr/local/{s,}bin ou
# libexec ; aucune unité, règle polkit ou sudoers qui les nomme. Le Store
# lui-même (/usr/local/bin/ztstore, ses sections, son .desktop) reste.
controle_sans_store() {
	local r=$1 f d
	for f in $(pieces_store) usr/local/libexec/ztstore; do
		[ ! -e "$r/$f" ] && [ ! -L "$r/$f" ] || return 1
	done
	[ -z "$(find "$r/etc/systemd" "$r/usr/lib/systemd" "$r/etc/polkit-1" "$r/usr/share/polkit-1" \
		"$r/usr/local/bin" "$r/usr/local/sbin" "$r/usr/local/libexec" -xdev \
		\( -name 'ztstore-install@*' -o -name 'ztstore-admin@*' -o -name 'ztstore-helper*' \
		-o -name 'ztstore-aur*' -o -name '*ztstore*.rules' \) 2>/dev/null | head -n 1)" ] || return 1
	for d in etc/systemd usr/lib/systemd etc/polkit-1 usr/share/polkit-1 etc/sudoers etc/sudoers.d; do
		[ -e "$r/$d" ] || continue
		! grep -rqsE 'ztstore-(install|admin|helper|aur)' "$r/$d" || return 1
	done
	return 0
}
controle_store() {
	local r=$1 f code
	for f in $(pieces_store); do
		[ -f "$r/$f" ] && [ ! -L "$r/$f" ] || return 1
	done
	[ -x "$r/usr/local/sbin/ztstore-helper" ] && [ -x "$r/usr/local/libexec/ztstore/ztstore-aur" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/ztstore-helper install %i' "$r/etc/systemd/system/ztstore-install@.service" &&
		grep -qx 'ExecStart=/usr/local/sbin/ztstore-helper admin %i' "$r/etc/systemd/system/ztstore-admin@.service" ||
		return 1
	code=$(grep -v '^[[:space:]]*//' "$r/etc/polkit-1/rules.d/50-ztstore.rules") || return 1
	grep -qF 'if (unit == "ztstore-install@" + subject.user + ".service") {' <<<"$code" &&
		grep -qF 'if (unit == "ztstore-admin@" + subject.user + ".service") {' <<<"$code" || return 1
	[ "$(grep -c 'return polkit\.Result\.AUTH_SELF;' <<<"$code")" = 2 ] || return 1
	! grep -q 'polkit\.Result\.YES' <<<"$code" || return 1
	for f in etc/systemd/system/ztos-update-apply.service etc/systemd/system/ztos-update-check.service \
			etc/systemd/system/ztos-update-check.timer etc/polkit-1/rules.d/50-ztos-update.rules \
			usr/local/sbin/ztos-update; do
		[ ! -e "$r/$f" ] && [ ! -L "$r/$f" ] || return 1
	done
	[ -z "$(find "$r/etc/systemd" "$r/usr/lib/systemd" -xdev -name 'ztos-update*' 2>/dev/null | head -n 1)" ] || return 1
	return 0
}
# controle_compte RACINE (ztOS 0.4, 2026-11-24, décisions de x13alx) : l'image
# FINIE (après build-b1lte-image.sh, qui renomme alarm). Un seul utilisateur,
# metro (UID et GID 1000, /home/metro), dans wheel, input et video ; « alarm »
# nulle part dans passwd, group, shadow, gshadow, ni dans /home ; root
# verrouillé (« ! ») ; mot de passe de metro posé, compte non expiré (ni
# changement forcé, ni date de fin) ; user.conf et greetd nomment metro ; le
# marqueur ~metro/.config/ztos/mot-de-passe-a-changer présent ; depuis la 0.5,
# ses dossiers (Documents ... Ringtones) à lui. sudo : ni
# 99-ztos-alarm ni zrn-pushd (fichier ou gabarit) ; 99-ztos-shell exactement
# sa seule commande, l'arrêt des services du hub de capteurs (2026-12-04,
# correctif 0024 : plus de redémarrage par sudo) ; aucun autre NOPASSWD, ni
# « alarm », dans les règles.
controle_compte() {
	local r=$1 l f code uid gid home hash last expire g
	l=$(grep '^metro:' "$r/etc/passwd") || return 1
	[ "$(grep -c '^metro:' "$r/etc/passwd")" = 1 ] || return 1
	IFS=: read -r _ _ uid gid _ home _ <<<"$l"
	[ "$uid" = 1000 ] && [ "$gid" = 1000 ] && [ "$home" = /home/metro ] || return 1
	[ "$(awk -F: '$3 == 1000' "$r/etc/passwd" | wc -l)" = 1 ] || return 1
	grep -q '^metro:[^:]*:1000:' "$r/etc/group" || return 1
	for g in wheel input video; do
		grep -qE "^$g:[^:]*:[0-9]+:(.*,)?metro(,.*)?\$" "$r/etc/group" || return 1
	done
	for f in passwd group shadow gshadow; do
		[ ! -e "$r/etc/$f" ] || ! grep -qw 'alarm' "$r/etc/$f" || return 1
	done
	grep -q '^root:!' "$r/etc/shadow" || return 1
	l=$(grep '^metro:' "$r/etc/shadow") || return 1
	IFS=: read -r _ hash last _ _ _ _ expire _ <<<"$l"
	[[ $hash == '$'* ]] && [ "$last" != 0 ] && [ -z "$expire" ] || return 1
	[ -d "$r/home/metro" ] && [ ! -L "$r/home/metro" ] || return 1
	[ ! -e "$r/home/alarm" ] && [ ! -L "$r/home/alarm" ] || return 1
	f=$r/home/metro/.config/ztos/mot-de-passe-a-changer
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	# ses dossiers (ztOS 0.5, décision 1.7 ; même liste que le bloc
	# « dossiers-utilisateur ») : vrais dossiers, à metro (1000:1000)
	for g in Documents Downloads Music Pictures Pictures/Screenshots DCIM Videos Notes Recordings Ringtones; do
		f=$r/home/metro/$g
		[ -d "$f" ] && [ ! -L "$f" ] && [ "$(stat -c %u:%g "$f")" = 1000:1000 ] || return 1
	done
	[ "$(grep -v '^#' "$r/etc/ztos/user.conf" 2>/dev/null)" = "$(printf '%s\n' ZTOS_USER=metro ZTOS_UID=1000 ZTOS_GID=1000 ZTOS_HOME=/home/metro)" ] ||
		return 1
	code=$(grep -E '^[[:space:]]*user[[:space:]]*=' "$r/etc/greetd/config.toml" 2>/dev/null) || return 1
	[ "$(grep -c . <<<"$code")" = 2 ] && [ "$(grep -cx 'user = "metro"' <<<"$code")" = 2 ] || return 1
	# sudo
	for f in etc/sudoers.d/99-ztos-alarm etc/sudoers.d/zrn-pushd usr/lib/ztos/user-templates/etc/sudoers.d/zrn-pushd; do
		[ ! -e "$r/$f" ] && [ ! -L "$r/$f" ] || return 1
	done
	[ "$(ls -A "$r/usr/lib/ztos/user-templates/etc/sudoers.d" 2>/dev/null)" = 99-ztos-shell ] || return 1
	f=$r/etc/sudoers.d/99-ztos-shell
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	[ "$(grep -v '^[[:space:]]*#' "$f")" = \
		'metro ALL=(root) NOPASSWD: /usr/bin/systemctl stop zrn-sensorhub.service ztoscsf-sensorhub.service zrnsensord.service ztoscsf-sensord.service' ] ||
		return 1
	for f in "$r/etc/sudoers" "$r"/etc/sudoers.d/*; do
		[ -e "$f" ] || [ -L "$f" ] || continue
		[ "$f" != "$r/etc/sudoers.d/99-ztos-shell" ] || continue
		code=$(grep -v '^[[:space:]]*#' "$f") || true
		! grep -qiwE 'NOPASSWD|alarm' <<<"$code" || return 1
	done
	return 0
}
# controle_acces RACINE (ztOS 0.4, 2026-11-24, décision de x13alx : accès par la
# console série seulement, comme depuis le début du projet) : aucun service
# ssh, sshd ou telnet activé (lien dans un .wants, sous /etc ou /usr/lib), ni
# serveur telnet ou dropbear installé ; serial-getty@ttyGS0 activé, l'agetty
# d'origine (identifiant puis mot de passe), sans surcharge et sans
# connexion automatique nulle part sous systemd.
controle_acces() {
	local r=$1 l
	for l in "$r"/etc/systemd/system/*.wants/* "$r"/usr/lib/systemd/system/*.wants/*; do
		case ${l##*/} in ssh*|sshd*|telnet*|dropbear*) return 1 ;; esac
	done
	for l in usr/bin/telnetd usr/sbin/telnetd usr/bin/in.telnetd usr/sbin/in.telnetd usr/bin/dropbear usr/sbin/dropbear; do
		[ ! -e "$r/$l" ] || return 1
	done
	[ "$(readlink "$r/etc/systemd/system/getty.target.wants/serial-getty@ttyGS0.service")" = /usr/lib/systemd/system/serial-getty@.service ] ||
		return 1
	grep -qx 'ExecStart=-/usr/bin/agetty --noreset --noclear --keep-baud 115200,57600,38400,9600 - ${TERM}' \
		"$r/usr/lib/systemd/system/serial-getty@.service" || return 1
	for l in "$r"/etc/systemd/system/serial-getty@* "$r"/etc/systemd/system/getty@*; do
		[ ! -e "$l" ] && [ ! -L "$l" ] || return 1
	done
	! grep -rqs -- '--autologin' "$r/etc/systemd" "$r/usr/lib/systemd/system" || return 1
	! grep -qsE -- '(^|[[:space:]])-a[[:space:]]' "$r/usr/lib/systemd/system/serial-getty@.service" \
		"$r/usr/lib/systemd/system/getty@.service" || return 1
	return 0
}
# controle_components RACINE (2026-11-26, correctif ztMETRO 0012) :
# /etc/ztoscoresensorframework/components est celui du S10 (notre surcouche),
# pas la liste du S9 de beyondx : un vrai fichier ; chaque ligne utile est
# « unit|ID||TITRE » ou « session|PROGRAMME||TITRE », jamais « module » (ztoscsf
# en ferait un modprobe) ; chaque unité existe dans la racine (sous
# /etc/systemd/system ou /usr/lib/systemd/system) ; le son y est par
# zson-b1lte.
controle_components() {
	local f=$1/etc/ztoscoresensorframework/components l id n=0
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	while IFS= read -r l || [ -n "$l" ]; do
		case $l in '' | '#'*) continue ;; esac
		grep -qxE '(unit|session)\|[^|[:space:]]+\|\|[^|]+' <<<"$l" || return 1
		id=${l#*|}
		id=${id%%|*}
		case $l in
		unit\|*) [ -f "$1/etc/systemd/system/$id" ] || [ -f "$1/usr/lib/systemd/system/$id" ] || return 1 ;;
		esac
		n=$((n + 1))
	done < "$f"
	[ "$n" -gt 0 ] && grep -qx 'unit|zson-b1lte.service||Sound (two CS35L40 amplifiers)' "$f"
}
# controle_heure RACINE (ztOS 0.4.1, 2026-11-26) : le script de NetworkManager
# qui relance timesyncd quand le réseau arrive.
# - /etc/NetworkManager/dispatcher.d/50-zb1lte-heure : un vrai fichier, en
#   /bin/sh, mode 755 exactement, du même propriétaire que /etc de la racine
#   (root dans l'image) ;
# - dans son code (hors commentaires) : les actions up et connectivity-change,
#   usb0 écarté, « exec systemctl --no-block try-restart
#   systemd-timesyncd.service », et aucune autre ligne systemctl ;
#   depuis le 2026-12-03 : les deux relances différées (30 et 90 s, par
#   systemd-run, minuteries jetables), qui rappellent ce même script, et
#   l'action relance-differee, sans effet si timesyncd a déjà synchronisé ;
# - l'alias D-Bus du dispatcher (dbus-org.freedesktop.nm-dispatcher.service)
#   vers l'unité de NetworkManager.
controle_heure() {
	local f=$1/etc/NetworkManager/dispatcher.d/50-zb1lte-heure code m
	local d=$1/etc/systemd/system
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	[ "$(stat -c %a "$f")" = 755 ] || return 1
	[ "$(stat -c %u "$f")" = "$(stat -c %u "$1/etc")" ] || return 1
	[ "$(head -n1 "$f")" = '#!/bin/sh' ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$f") || return 1
	for m in 'up)' 'connectivity-change)' usb0 'exec systemctl --no-block try-restart systemd-timesyncd.service' \
		'SELF=/etc/NetworkManager/dispatcher.d/50-zb1lte-heure' 'SYNC=/run/systemd/timesync/synchronized' \
		'for d in 30 90; do' '--on-active="$d" --timer-property=RemainAfterElapsed=no' \
		'"$SELF" - relance-differee' 'relance-differee)' '[ ! -e "$SYNC" ] || exit 0 ;;'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	[ "$(grep -c systemctl <<<"$code")" = 1 ] || return 1
	[ "$(grep -c systemd-run <<<"$code")" = 1 ] || return 1
	[ "$(readlink "$d/dbus-org.freedesktop.nm-dispatcher.service")" = /usr/lib/systemd/system/NetworkManager-dispatcher.service ]
}
# controle_horloge RACINE SOURCE (2026-12-03) : l'horloge depuis la RTC du
# PMIC. SOURCE = kernel/beyond1lte/zacpm-b1lte.sh du dépôt.
# - /usr/bin/zacpm-b1lte : un vrai fichier, mode 755, identique à SOURCE (le
#   même que dans l'initramfs du BOOT) ;
# - /usr/local/sbin/zclock-b1lte : un vrai fichier, mode 755, qui passe par
#   /usr/bin/zacpm-b1lte et ne touche lui-même ni devmem, ni i2c, ni /dev/mem ;
# - zclock-b1lte.service : avant time-set.target et timesyncd, lié dans
#   sysinit.target.wants ;
# - zclock-b1lte-sync.path (PathExists du fichier de synchronisation de
#   timesyncd), lié dans multi-user.target.wants, et son service : actif
#   après coup (RemainAfterExit), écriture à l'arrêt (ExecStop), arrêté
#   avant timesyncd et avant ztouch.service (verrou de l'APM) ;
# - /etc/ztos/clock.on : un vrai fichier (pas un lien), mode 644, vide ; et
#   AUCUN autre fichier de mode /etc/ztos/clock.* (off, rudr, read…) : la RTC
#   lue et réécrite d'office (ztOS 0.4.5, décision de x13alx du 2026-12-04).
controle_horloge() {
	local z=$1/usr/local/sbin/zclock-b1lte d=$1/etc/systemd/system a=$1/usr/bin/zacpm-b1lte code f
	[ -f "$2" ] && [ -f "$a" ] && [ ! -L "$a" ] && [ "$(stat -c %a "$a")" = 755 ] && cmp -s "$a" "$2" || return 1
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	grep -qx 'ZACPM=/usr/bin/zacpm-b1lte' <<<"$code" || return 1
	! grep -qiE 'devmem|i2c|/dev/mem' <<<"$code" || return 1
	for f in zclock-b1lte.service zclock-b1lte-sync.service zclock-b1lte-sync.path; do
		[ -f "$d/$f" ] && [ ! -L "$d/$f" ] || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/zclock-b1lte demarrage' "$d/zclock-b1lte.service" || return 1
	grep -qx 'Before=time-set.target sysinit.target systemd-timesyncd.service shutdown.target' "$d/zclock-b1lte.service" || return 1
	grep -qx 'PathExists=/run/systemd/timesync/synchronized' "$d/zclock-b1lte-sync.path" || return 1
	grep -qx 'RemainAfterExit=yes' "$d/zclock-b1lte-sync.service" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zclock-b1lte ecrire sync' "$d/zclock-b1lte-sync.service" || return 1
	grep -qx 'ExecStop=/usr/local/sbin/zclock-b1lte ecrire arret' "$d/zclock-b1lte-sync.service" || return 1
	grep -qx 'After=systemd-timesyncd.service zclock-b1lte.service ztouch.service' "$d/zclock-b1lte-sync.service" || return 1
	[ "$(readlink "$d/sysinit.target.wants/zclock-b1lte.service")" = /etc/systemd/system/zclock-b1lte.service ] || return 1
	[ "$(readlink "$d/multi-user.target.wants/zclock-b1lte-sync.path")" = /etc/systemd/system/zclock-b1lte-sync.path ] || return 1
	f=$1/etc/ztos/clock.on
	[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	for f in "$1"/etc/ztos/clock.*; do
		[ "$f" = "$1/etc/ztos/clock.on" ] || { [ ! -e "$f" ] && [ ! -L "$f" ]; } || return 1
	done
}
# controle_gov RACINE (2026-12-03) : la DVFS (voie A de docs/etudes/etude-dvfs.md).
# - /usr/local/sbin/zgov-b1lte : un vrai fichier, mode 755, qui passe par
#   /usr/bin/zacpm-b1lte (ZV_ZACPM par défaut), en simulation par
#   ZACPM_DVFS_DRY=1, et ne touche lui-même ni devmem, ni i2c, ni /dev/mem ;
# - zgov-b1lte.service : un vrai fichier, ExecStart « run », COUPÉ tant que
#   gov.on ET dvfs.on manquent, arrêté par gov.off, sans redémarrage
#   automatique ; lié dans multi-user.target.wants ;
# - ztOS 0.5.1 : /etc/ztos/gov.on ET /etc/ztos/dvfs.on, de vrais fichiers
#   (pas des liens), mode 644, vides ; et AUCUN autre fichier /etc/ztos/gov.*
#   ni /etc/ztos/dvfs.* (off, read, plafonds…) dans l'image.
#   Le même /usr/bin/zacpm-b1lte que le dépôt : controle_horloge.
controle_gov() {
	local z=$1/usr/local/sbin/zgov-b1lte d=$1/etc/systemd/system code f
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	grep -qxF 'ZV_ZACPM=${ZV_ZACPM:-/usr/bin/zacpm-b1lte}' <<<"$code" || return 1
	grep -qF 'ZACPM_DVFS_DRY=1 "$ZV_ZACPM"' <<<"$code" || return 1
	! grep -qiE 'devmem|i2c|/dev/mem' <<<"$code" || return 1
	f=$d/zgov-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zgov-b1lte run' "$f" || return 1
	grep -qx 'ConditionPathExists=/etc/ztos/gov.on' "$f" || return 1
	grep -qx 'ConditionPathExists=/etc/ztos/dvfs.on' "$f" || return 1
	grep -qx 'ConditionPathExists=!/etc/ztos/gov.off' "$f" || return 1
	grep -qx 'Restart=no' "$f" || return 1
	[ "$(grep -c '^Restart' "$f")" = 1 ] || return 1
	[ "$(readlink "$d/multi-user.target.wants/zgov-b1lte.service")" = /etc/systemd/system/zgov-b1lte.service ] || return 1
	for f in "$1/etc/ztos/gov.on" "$1/etc/ztos/dvfs.on"; do
		[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	done
	for f in "$1"/etc/ztos/gov.* "$1"/etc/ztos/dvfs.*; do
		case $f in "$1/etc/ztos/gov.on" | "$1/etc/ztos/dvfs.on") continue ;; esac
		[ ! -e "$f" ] && [ ! -L "$f" ] || return 1
	done
}
# controle_micro RACINE (ztOS 0.5.1, 2026-12-07) : les micros réels d'office.
# - /etc/ztos/micro.on : un vrai fichier (pas un lien), mode 644, vide ; et
#   AUCUN autre fichier /etc/ztos/micro.* (off, probe…) dans l'image ;
# - zson-b1lte garde ses coupures : dans son code (hors commentaires),
#   micro.off lu avant tout, puis zboot.micro, puis micro.on ; chaque micro.*
#   cherché aussi dans /var/lib/ztos, d'abord (0.5.2, forme B, décision de
#   x13alx du 2026-12-12), et aucun micro.* dans celui de l'image.
controle_micro() {
	local z=$1/usr/local/sbin/zson-b1lte f=$1/etc/ztos/micro.on code a b c
	[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	for f in "$1"/etc/ztos/micro.*; do
		[ "$f" = "$1/etc/ztos/micro.on" ] || { [ ! -e "$f" ] && [ ! -L "$f" ]; } || return 1
	done
	[ -f "$z" ] && [ ! -L "$z" ] || return 1
	code=$(sed -n '/^micro_mode() {$/,/^}$/p' "$z" | grep -v '^[[:space:]]*#') || return 1
	a=$(grep -nF 'if [ -e "$ZS_DONNEES/micro.off" ] || [ -e "$ZS_ZTOS/micro.off" ]; then echo "off 0"; return; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	grep -qx 'ZS_DONNEES=${ZS_DONNEES:-/var/lib/ztos}' "$z" || return 1
	grep -qxF '		if [ -e "$ZS_DONNEES/micro.on" ]; then m=on' <<<"$code" &&
		grep -qxF '		elif [ -e "$ZS_DONNEES/micro.probe" ]; then m=probe' <<<"$code" || return 1
	for f in "$1"/var/lib/ztos/micro.*; do
		[ ! -e "$f" ] && [ ! -L "$f" ] || return 1
	done
	b=$(grep -nF 'zboot\.micro=' <<<"$code" | head -n 1 | cut -d: -f1)
	c=$(grep -nF 'if [ -e "$ZS_ZTOS/micro.on" ]; then m=on' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] || return 1
}
# controle_codec RACINE (ztOS 0.5.2, 2026-12-11) : LDO18M pour la capture.
# - /etc/ztos/codec.on : un vrai fichier (pas un lien), mode 644, vide ; et
#   AUCUN autre fichier /etc/ztos/codec.* (off, read) dans l'image ;
# - /usr/bin/zacpm-b1lte lit /etc/ztos et garde ses coupures : dans codec_mode
#   (hors commentaires), codec.off lu avant tout, puis zboot.codec=off, puis
#   codec.on ; chaque codec.* cherché aussi dans /var/lib/ztos, d'abord (0.5.2,
#   forme B, décision de x13alx du 2026-12-12), et aucun dans celui de l'image.
controle_codec() {
	local z=$1/usr/bin/zacpm-b1lte f=$1/etc/ztos/codec.on code a b c
	[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	for f in "$1"/etc/ztos/codec.*; do
		[ "$f" = "$1/etc/ztos/codec.on" ] || { [ ! -e "$f" ] && [ ! -L "$f" ]; } || return 1
	done
	[ -f "$z" ] && [ ! -L "$z" ] || return 1
	grep -qx 'CODEC_CONF=/etc/ztos' "$z" || return 1
	code=$(sed -n '/^codec_mode() {$/,/^}$/p' "$z" | grep -v '^[[:space:]]*#') || return 1
	a=$(grep -nF 'if [ -e "$CODEC_DONNEES/codec.off" ] || [ -e "$CODEC_CONF/codec.off" ]; then echo off; return; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	grep -qx 'CODEC_DONNEES=/var/lib/ztos' "$z" || return 1
	grep -qxF '		if [ -e "$CODEC_DONNEES/codec.on" ]; then echo on' <<<"$code" &&
		grep -qxF '		elif [ -e "$CODEC_DONNEES/codec.read" ]; then echo read' <<<"$code" || return 1
	for f in "$1"/var/lib/ztos/codec.*; do
		[ ! -e "$f" ] && [ ! -L "$f" ] || return 1
	done
	b=$(grep -nF '*" zboot.codec=off "*) echo off ;;' <<<"$code" | head -n 1 | cut -d: -f1)
	c=$(grep -nF 'if [ -e "$CODEC_CONF/codec.on" ]; then echo on' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] || return 1
}
# controle_marche RACINE NOM : /etc/ztos/NOM.on, un vrai fichier (pas un
# lien), mode 644, vide ; et AUCUN autre fichier /etc/ztos/NOM.* dans l'image
controle_marche() {
	local f=$1/etc/ztos/$2.on
	[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	for f in "$1"/etc/ztos/"$2".*; do
		[ "$f" = "$1/etc/ztos/$2.on" ] || { [ ! -e "$f" ] && [ ! -L "$f" ]; } || return 1
	done
}
# controle_repos RACINE (ztOS 0.5.1, 2026-12-07) : l'état de repos C2.
# - /usr/local/sbin/zrepos-b1lte : un vrai fichier, mode 755 ; dans son code
#   (hors commentaires) : UN masque, 0x04, passé tel quel à modprobe ; les
#   coupures (repos.off lu avant tout, zboot.repos), le refus sur un BOOT
#   d'essai, la garde commune (bloque, zgarde_reste, zgarde_marque avant le
#   chargement réel, zgarde_leve) ; ni devmem, ni i2c, ni /dev/mem, ni rmmod ;
# - zrepos-b1lte.service (« charger », après greetd) et zrepos-b1lte-ok.service
#   (« tenu ») : de vrais fichiers, coupés par repos.off, liés dans
#   graphical.target.wants ;
# - repos.on : controle_marche ; personne d'autre ne charge ni ne règle le
#   module (modprobe.d, modules-load.d).
controle_repos() {
	local z=$1/usr/local/sbin/zrepos-b1lte d=$1/etc/systemd/system code f m
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	[ "$(grep -c '^MASQUE=' <<<"$code")" = 1 ] && grep -qx 'MASQUE=0x04' <<<"$code" || return 1
	[ "$(grep -c 'cpus=' <<<"$code")" = 2 ] && [ "$(grep -c 'cpus=\$MASQUE ' <<<"$code")" = 2 ] || return 1
	[ "$(grep -c 'dry=0' <<<"$code")" = 1 ] || return 1
	for m in 'if [ -e "$ZR_ZTOS/repos.off" ]; then echo off; return; fi' 'm=$(arg repos)' \
		'if essai; then' 'if [ -e "$ZR_ETAT/bloque" ]; then' 'r=$(zgarde_reste "$ZR_ETAT"' \
		'zgarde_marque "$ZR_ETAT" ||' 'zgarde_leve "$ZR_ETAT"' \
		'$ZR_MODPROBE zrepos-b1lte dry=0 cpus=$MASQUE suspend_enter="0x$ks" resume="0x$kr"'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	[ "$(grep -nF -e 'zgarde_marque "$ZR_ETAT" ||' -e '$ZR_MODPROBE zrepos-b1lte dry=0' <<<"$code" | cut -d: -f2- | sed 's/^[[:space:]]*//' | cut -c1-13 | paste -sd'|')" = 'zgarde_marque|if $ZR_MODPRO' ] || return 1
	! grep -qiE 'devmem|i2c|/dev/mem|rmmod' <<<"$code" || return 1
	f=$d/zrepos-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zrepos-b1lte charger' "$f" && grep -qx 'ConditionPathExists=!/etc/ztos/repos.off' "$f" &&
		grep -q '^After=greetd\.service ' "$f" && [ "$(grep -c '^ExecStart' "$f")" = 1 ] || return 1
	f=$d/zrepos-b1lte-ok.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zrepos-b1lte tenu' "$f" && grep -qx 'After=zrepos-b1lte.service' "$f" &&
		[ "$(grep -c '^ExecStart' "$f")" = 1 ] || return 1
	for m in zrepos-b1lte zrepos-b1lte-ok; do
		[ "$(readlink "$d/graphical.target.wants/$m.service")" = "/etc/systemd/system/$m.service" ] || return 1
	done
	controle_marche "$1" repos || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf "$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		! grep -vE '^[[:space:]]*(#|;)' "$f" | grep -qiE 'zrepos' || return 1
	done
}
# controle_rtc RACINE (ztOS 0.5.1, 2026-12-07) : la RTC du PMIC par le noyau.
# - /usr/local/sbin/zrtc-b1lte : un vrai fichier, mode 755 ; dans son code
#   (hors commentaires) : les coupures (rtc.off lu avant tout, zboot.rtc), le
#   refus sur un BOOT d'essai, deux chargements seulement : mode=dry avec
#   ecrire_heure=0, et mode=alarme avec ecrire_heure=$h, où h vient de
#   heure() : 1 (ztOS 0.6, ligne 1.7, décision de x13alx du 2026-12-14 : le noyau
#   écrit l'heure), 0 avec /etc/ztos/heure.off ou zboot.heure=off ; aucune
#   autre valeur de ecrire_heure dans le code ; ni devmem, ni i2c, ni
#   /dev/mem, ni rmmod, ni hwclock ; /etc/ztos/heure.off absent de l'image ;
# - zrtc-b1lte.service (« charger », après zclock-b1lte) : un vrai fichier,
#   coupé par rtc.off, lié dans multi-user.target.wants ;
# - rtc.on : controle_marche ; /etc/modprobe.d/zrtc-b1lte.conf : la liste noire
#   seule (udev ne le charge pas par son alias) ; personne d'autre ne le nomme.
controle_rtc() {
	local z=$1/usr/local/sbin/zrtc-b1lte d=$1/etc/systemd/system code f m
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	for m in 'if [ -e "$ZT_ZTOS/rtc.off" ]; then echo off; return; fi' 'm=$(arg rtc)' 'if essai; then' \
		'$ZT_MODPROBE zrtc-b1lte mode=dry ecrire_heure=0 ||' 'if $ZT_MODPROBE zrtc-b1lte mode=alarme "ecrire_heure=$h"; then' \
		'if [ -e "$ZT_ZTOS/heure.off" ] || [ "$(arg heure)" = off ]; then echo 0; else echo 1; fi' 'h=$(heure)'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	[ "$(grep -c '\$ZT_MODPROBE ' <<<"$code")" = 2 ] || return 1
	! grep -qE 'ecrire_heure=[^0$]|ecrire_heure=0[^; ]|ecrire_heure=\$[^h]|ecrire_heure=\$h[^" ]' <<<"$code" || return 1
	[ "$(grep -oE '(^|[^[:alnum:]_])h=' <<<"$code" | wc -l)" = 1 ] || return 1
	[ ! -e "$1/etc/ztos/heure.off" ] && [ ! -L "$1/etc/ztos/heure.off" ] || return 1
	! grep -qiE 'devmem|i2c|/dev/mem|rmmod|hwclock' <<<"$code" || return 1
	f=$d/zrtc-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zrtc-b1lte charger' "$f" && grep -qx 'ConditionPathExists=!/etc/ztos/rtc.off' "$f" &&
		grep -q '^After=zclock-b1lte\.service ' "$f" && [ "$(grep -c '^ExecStart' "$f")" = 1 ] || return 1
	[ "$(readlink "$d/multi-user.target.wants/zrtc-b1lte.service")" = /etc/systemd/system/zrtc-b1lte.service ] || return 1
	controle_marche "$1" rtc || return 1
	# la liste noire (udev ne le charge pas par son alias du DT), seule ligne
	# active de son fichier ; personne d'autre ne le nomme
	z=$1/etc/modprobe.d/zrtc-b1lte.conf
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(grep -vE '^[[:space:]]*(#|;)' "$z" | grep .)" = 'blacklist zrtc_b1lte' ] || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf "$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] && [ "$f" != "$z" ] || continue
		! grep -vE '^[[:space:]]*(#|;)' "$f" | grep -qiE 'zrtc' || return 1
	done
}
# controle_energie RACINE (lot 4, 2026-12-04) : le mode d'énergie.
# - zenergie-b1lte : vrai fichier en 0755 ; dans son code (hors lignes de
#   commentaire) : ni devmem, ni i2c, ni /dev/mem, ni /sys, ni zacpm, ni
#   modprobe ; le tube et l'état de zrnperfd, sa publication, son mode gardé ;
# - son unité : vrai fichier, ExecStart exact, privée de périphériques, de
#   capacités et de réseau ; activée dans multi-user.target ;
# - aucun mode posé dans l'image (/var/lib/zenergie-b1lte absent) ;
# - zrnperfd de beyondx ni installé ni activé (un seul lecteur du tube).
controle_energie() {
	local z=$1/usr/local/sbin/zenergie-b1lte d=$1/etc/systemd/system code f l
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	! grep -qiE 'devmem|i2c|/dev/mem|/sys|zacpm|modprobe|rmmod' <<<"$code" || return 1
	for l in 'ZE_RUN=${ZE_RUN:-/run}' 'ZE_ETAT=${ZE_ETAT:-/var/lib/zenergie-b1lte}' 'CTL=$ZE_RUN/zrnperfd.ctl' \
		'STATUS=$ZE_RUN/zrnperfd.status' 'PUB=$ZE_RUN/zenergie-b1lte'; do
		grep -qxF "$l" <<<"$code" || return 1
	done
	f=$d/zenergie-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$f") || return 1
	for l in 'ExecStart=/usr/local/sbin/zenergie-b1lte run' 'PrivateDevices=yes' 'CapabilityBoundingSet=' \
		'PrivateNetwork=yes' 'NoNewPrivileges=yes' 'ProtectSystem=strict' 'StateDirectory=zenergie-b1lte'; do
		grep -qxF "$l" <<<"$code" || return 1
	done
	[ "$(grep -c '^ExecStart' <<<"$code")" = 1 ] && [ "$(grep -c '^CapabilityBoundingSet' <<<"$code")" = 1 ] || return 1
	! grep -qE '^(ExecStartPre|ExecStartPost|ExecStop|DeviceAllow|AmbientCapabilities|PrivateDevices=no)' <<<"$code" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zenergie-b1lte.service")" = /etc/systemd/system/zenergie-b1lte.service ] || return 1
	[ ! -e "$1/var/lib/zenergie-b1lte" ] && [ ! -L "$1/var/lib/zenergie-b1lte" ] || return 1
	for f in "$d"/zrnperfd.service "$1"/usr/lib/systemd/system/zrnperfd.service "$d"/*.wants/zrnperfd.service; do
		[ ! -e "$f" ] && [ ! -L "$f" ] || return 1
	done
}
# controle_redemarrage RACINE (2026-12-03, point 59) : un redémarrage sans
# argument va désormais au système (reboot-mode du DT) ; tout redémarrage sur
# ERREUR doit donc dire « recovery » (docs/etudes/etude-redemarrage.md 3.3).
# - zufs-root.service : FailureAction=reboot-force ET RebootArgument=recovery ;
# - zreboot-b1lte.service (interrupteur de secours) : un vrai fichier, tel
#   qu'écrit, lié dans sysinit.target.wants ; /etc/ztos/reboot.recovery
#   ABSENT de l'image (défaut : système) ;
# - unités de /etc/systemd/system (vrais fichiers) : une clé FailureAction,
#   SuccessAction ou StartLimitAction en reboot* exige RebootArgument=recovery
#   dans la même unité ; JobTimeoutAction en reboot* refusé ;
# - scripts et unités de la couche (/etc/systemd/system, /usr/local/bin,
#   /usr/local/sbin, /usr/local/lib/zboot, dispatcher de NetworkManager,
#   /usr/bin/zufs, /usr/bin/zacpm-b1lte), fichiers texte seulement : toute ligne utile qui appelle reboot (mot isolé,
#   hors « Xxx=reboot… ») doit contenir « recovery ». sysrq-b reste permis
#   (il saute les notificateurs : recovery).
controle_redemarrage() {
	local d=$1/etc/systemd/system u=$1/etc/systemd/system/zreboot-b1lte.service f code
	grep -qx 'FailureAction=reboot-force' "$d/zufs-root.service" &&
		grep -qx 'RebootArgument=recovery' "$d/zufs-root.service" || return 1
	[ -f "$u" ] && [ ! -L "$u" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$u") || return 1
	[ "$(grep -v '^[[:space:]]*$' <<<"$code")" = "$(printf '%s\n' '[Unit]' \
		'Description=zboot (Galaxy S10) : redémarrages vers la recovery (interrupteur de secours)' \
		'DefaultDependencies=no' 'ConditionPathExists=/etc/ztos/reboot.recovery' \
		'After=systemd-remount-fs.service' 'Before=sysinit.target shutdown.target' 'Conflicts=shutdown.target' \
		'[Service]' 'Type=oneshot' 'RemainAfterExit=yes' \
		"ExecStart=/bin/sh -c 'echo recovery > /run/systemd/reboot-param'")" ] || return 1
	[ "$(readlink "$d/sysinit.target.wants/zreboot-b1lte.service")" = /etc/systemd/system/zreboot-b1lte.service ] || return 1
	[ ! -e "$1/etc/ztos/reboot.recovery" ] && [ ! -L "$1/etc/ztos/reboot.recovery" ] || return 1
	for f in "$d"/*.service; do
		[ -f "$f" ] && [ ! -L "$f" ] || continue
		code=$(grep -v '^[[:space:]]*[#;]' "$f") || continue
		! grep -qE '^[[:space:]]*JobTimeoutAction[[:space:]]*=[[:space:]]*reboot' <<<"$code" || return 1
		if grep -qE '^[[:space:]]*(FailureAction|SuccessAction|StartLimitAction)[[:space:]]*=[[:space:]]*reboot' <<<"$code"; then
			grep -qx 'RebootArgument=recovery' <<<"$code" || return 1
		fi
	done
	while IFS= read -r f; do
		code=$(grep -v '^[[:space:]]*#' "$f") || continue
		code=$(grep -E '(^|[^[:alnum:]_.=/-])reboot([^[:alnum:]_.-]|$)' <<<"$code") || continue
		! grep -qv recovery <<<"$code" || return 1
	done < <(grep -rlIE '(^|[^[:alnum:]_.=/-])reboot([^[:alnum:]_.-]|$)' "$d" "$1/usr/local/bin" "$1/usr/local/sbin" \
		"$1/usr/local/lib/zboot" "$1/etc/NetworkManager/dispatcher.d" "$1/usr/bin/zufs" "$1/usr/bin/zacpm-b1lte" \
		2>/dev/null || true)
	return 0
}
# controle_passcoded RACINE : le verrouillage par code (lot 3, 2026-12-04) :
# - zrn-passcoded et zrn-passcode : vrais fichiers ELF, 0755, au propriétaire
#   de /etc (root dans l'image), dans
#   /usr/local/sbin ; ztmetro et ztsettings dans /usr/local/bin (le démon ne
#   répond qu'à eux, par leur chemin, en plus de root) ;
# - zrn-passcoded.service : vrai fichier, lancé en root depuis
#   /usr/local/sbin, état dans StateDirectory=zrn-passcode, confiné
#   (NoNewPrivileges, PrivateNetwork, ProtectSystem=strict, AF_UNIX seul,
#   MemorySwapMax=0 : rien du coffre en swap), sans redémarrage du
#   téléphone ; lié dans multi-user.target.wants ;
# - aucun /var/lib/zrn-passcode dans l'image (code éteint par défaut) ;
# - la doc de secours installée.
controle_passcoded() {
	local u=$1/etc/systemd/system/zrn-passcoded.service b code k
	for b in "$1/usr/local/sbin/zrn-passcoded" "$1/usr/local/sbin/zrn-passcode"; do
		[ -f "$b" ] && [ ! -L "$b" ] || return 1
		[ "$(stat -c %a "$b")" = 755 ] || return 1
		[ "$(stat -c %u "$b")" = "$(stat -c %u "$1/etc")" ] || return 1
		[ "$(head -c4 "$b" | od -An -tx1 | tr -d ' \n')" = 7f454c46 ] || return 1
	done
	[ -f "$1/usr/local/bin/ztmetro" ] && [ -f "$1/usr/local/bin/ztsettings" ] || return 1
	[ -f "$u" ] && [ ! -L "$u" ] || return 1
	code=$(grep -v '^[[:space:]]*[#;]' "$u") || return 1
	for k in 'ExecStart=/usr/local/sbin/zrn-passcoded' 'StateDirectory=zrn-passcode' \
			'NoNewPrivileges=yes' 'PrivateNetwork=yes' 'ProtectSystem=strict' \
			'RestrictAddressFamilies=AF_UNIX' 'MemorySwapMax=0' 'WantedBy=multi-user.target'; do
		grep -qx "$k" <<<"$code" || return 1
	done
	! grep -qE '^[[:space:]]*(User|DynamicUser)[[:space:]]*=' <<<"$code" || return 1
	! grep -qE '^[[:space:]]*(FailureAction|SuccessAction|StartLimitAction)[[:space:]]*=' <<<"$code" || return 1
	[ "$(readlink "$1/etc/systemd/system/multi-user.target.wants/zrn-passcoded.service")" = \
		/etc/systemd/system/zrn-passcoded.service ] || return 1
	[ ! -e "$1/var/lib/zrn-passcode" ] && [ ! -L "$1/var/lib/zrn-passcode" ] || return 1
	[ -s "$1/usr/local/share/doc/ztos/zrn-passcode.md" ] || return 1
	return 0
}
# controle_luminosite RACINE (2026-12-04, docs/etudes/etude-luminosite.md, voie A) :
# - /usr/bin/brightnessctl : exécutable (ztMETRO passe en BL_CTL avec lui et
#   un périphérique backlight, bx-panel de bx-decon) ;
# - /etc/udev/rules.d/90-zb1lte-backlight.rules : un vrai fichier dont la
#   seule ligne active donne brightness de bx-panel au groupe video (chgrp,
#   chmod g+w), rien de plus large ;
# - aucun réglage de bl_dry dans modprobe.d (/etc ou /usr/lib) : le module
#   garde bl_dry=1 (simulation) par défaut, partout ;
# - depuis le 2026-12-04 (branche luminosite-2, décision de x13alx : la vraie
#   luminosité d'office) : zluminosite-b1lte.service, un vrai fichier, tel
#   qu'écrit (seule écriture : 0 dans /sys/module/bx_decon/parameters/bl_dry,
#   sauf /etc/ztos/bl.dry), lié dans sysinit.target.wants ; /etc/ztos/bl.dry
#   ABSENT de l'image (défaut : réel) ; aucun autre fichier des unités ni des
#   outils de la couche ne nomme parameters/bl_dry (une seule route).
controle_luminosite() {
	local f=$1/etc/udev/rules.d/90-zb1lte-backlight.rules code d
	local s=$1/etc/systemd/system u=$1/etc/systemd/system/zluminosite-b1lte.service
	[ -x "$1/usr/bin/brightnessctl" ] && [ -f "$1/usr/bin/brightnessctl" ] || return 1
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	code=$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$f") || return 1
	[ "$code" = 'ACTION=="add", SUBSYSTEM=="backlight", KERNEL=="bx-panel", RUN+="/usr/bin/chgrp video /sys%p/brightness", RUN+="/usr/bin/chmod g+w /sys%p/brightness"' ] || return 1
	for d in "$1/etc/modprobe.d" "$1/usr/lib/modprobe.d"; do
		[ ! -d "$d" ] || ! grep -rqE '^[^#]*bl_dry' "$d" || return 1
	done
	[ -f "$u" ] && [ ! -L "$u" ] || return 1
	code=$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$u") || return 1
	[ "$code" = "$(printf '%s\n' '[Unit]' \
		'Description=zboot (Galaxy S10) : luminosité réelle (bx-panel, fin de la simulation)' \
		'DefaultDependencies=no' 'ConditionPathExists=!/etc/ztos/bl.dry' \
		'ConditionPathExists=/sys/module/bx_decon/parameters/bl_dry' \
		'After=systemd-remount-fs.service' 'Before=sysinit.target' \
		'[Service]' 'Type=oneshot' 'RemainAfterExit=yes' \
		"ExecStart=/bin/sh -c 'echo 0 > /sys/module/bx_decon/parameters/bl_dry'")" ] || return 1
	[ "$(readlink "$s/sysinit.target.wants/zluminosite-b1lte.service")" = /etc/systemd/system/zluminosite-b1lte.service ] || return 1
	[ ! -e "$1/etc/ztos/bl.dry" ] && [ ! -L "$1/etc/ztos/bl.dry" ] || return 1
	code=$(grep -rlI 'parameters/bl_dry' "$s" "$1/usr/lib/systemd/system" "$1/usr/local/bin" "$1/usr/local/sbin" \
		"$1/usr/local/lib/zboot" "$1/etc/udev/rules.d" "$1/usr/lib/udev/rules.d" 2>/dev/null || true)
	[ "$code" = "$u" ] || return 1
	return 0
}
# controle_lecture RACINE (ztOS 0.5, 2026-12-06, correctif 0046, décision 1.6
# de x13alx) : playerctl est là (ztnotifyd lit les lecteurs MPRIS par lui, le shell
# les pilote par lui), avec sa bibliothèque
controle_lecture() {
	[ -f "$1/usr/bin/playerctl" ] && [ -x "$1/usr/bin/playerctl" ] || return 1
	[ -e "$1/usr/lib/libplayerctl.so.2" ]
}
# controle_charge RACINE KDIR (ztOS 0.4.5, 2026-12-04) : la charge réelle
# d'office. KDIR = kernel/beyond1lte du dépôt.
# - /usr/local/bin/zchg et /usr/local/lib/zboot/wdt-pet.sh : de vrais
#   fichiers, identiques à zchg-b1lte.sh et wdt-pet.sh du dépôt (les mêmes
#   que dans l'initramfs du BOOT), zchg en 755 ;
# - zchg-b1lte.service : un vrai fichier, lancé SEULEMENT avec zboot.chg=reel,
#   un seul ExecStart (/usr/local/bin/zchg), Restart=no, après zboot-guards ;
#   lié dans multi-user.target.wants ;
# - guards/zchg : ne lance rien en reel (2e barrière ; wdt-pet.sh non plus).
controle_charge() {
	local d=$1/etc/systemd/system z=$1/usr/local/bin/zchg w=$1/usr/local/lib/zboot/wdt-pet.sh f code
	[ -f "$2/zchg-b1lte.sh" ] && [ -f "$2/wdt-pet.sh" ] || return 1
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] && cmp -s "$z" "$2/zchg-b1lte.sh" || return 1
	[ -f "$w" ] && [ ! -L "$w" ] && cmp -s "$w" "$2/wdt-pet.sh" || return 1
	f=$d/zchg-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	code=$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$f") || return 1
	grep -qx 'ConditionKernelCommandLine=zboot.chg=reel' <<<"$code" || return 1
	[ "$(grep -c '^Condition' <<<"$code")" = 1 ] || return 1
	[ "$(grep -c '^ExecStart' <<<"$code")" = 1 ] && grep -qx 'ExecStart=/usr/local/bin/zchg' <<<"$code" || return 1
	[ "$(grep -c '^Exec' <<<"$code")" = 1 ] || return 1
	grep -qx 'Restart=no' <<<"$code" && [ "$(grep -c '^Restart' <<<"$code")" = 1 ] || return 1
	grep -qx 'After=zboot-guards.service' <<<"$code" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zchg-b1lte.service")" = /etc/systemd/system/zchg-b1lte.service ] || return 1
	f=$1/usr/local/lib/zboot/guards/zchg
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$f") || return 1
	grep -qxF '*" zboot.chg=reel "*)' <<<"$code" &&
		grep -A2 -xF '*" zboot.chg=reel "*)' <<<"$code" | grep -qx '	exit 0 ;;' || return 1
}
# controle_vibreur RACINE (ztOS 0.5.2, 2026-12-12, branche 052-max77705-m3,
# docs/versions/052-max77705.md section 14) : le vibreur se charge par
# zvib-b1lte SEULEMENT ; réel par défaut depuis 053-defauts (décision de x13alx
# du 2026-12-12, V1 à V7 accordés) : /etc/ztos/vibreur.on dans l'image, seul
# vibreur.* ; vibreur.off (données ou /etc/ztos) lu avant tout, l'emporte.
# - zb1lte-premier-demarrage.conf : « blacklist pwm_samsung » et « blacklist
#   max77693_haptic » actives ; aucune ligne active de modprobe.d ni de
#   modules-load.d (etc et usr/lib) ne nomme pwm-samsung ni max77693-haptic ;
# - zvib-b1lte.service (« … charger ») lié dans multi-user.target.wants ;
# - le script exécutable ; dans son code : les témoins cherchés d'abord dans
#   /var/lib/ztos puis dans /etc/ztos (0.5.2, forme B : /etc en lecture
#   seule, décision de x13alx du 2026-12-12), vibreur.off avant tout, la
#   simulation par défaut, la garde commune ; devmem seulement en lecture
#   (quatre appels, tous « ADRESSE 32 », sans valeur), i2ctransfer seulement en
#   pointeur puis lecture (w1@0x66 … r1) ; ni i2cset, ni i2cget, ni rmmod ;
# - /etc/ztos/vibreur.on : vrai fichier, vide, 644, seul vibreur.* de l'image ;
#   aucun vibreur.* dans /var/lib/ztos de l'image ; vibreur.off lu avant vibreur.on.
controle_vibreur() {
	local c=$1/etc/modprobe.d/zb1lte-premier-demarrage.conf code m f a b
	local s=$1/usr/local/sbin/zvib-b1lte d=$1/etc/systemd/system
	[ -f "$c" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$c") || return 1
	for m in pwm_samsung max77693_haptic; do grep -qx "blacklist $m" <<<"$code" || return 1; done
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf \
		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'pwm[-_]samsung|max77693[-_]haptic' <<<"$code" || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/zvib-b1lte charger' "$d/zvib-b1lte.service" 2>/dev/null || return 1
	[ "$(readlink "$d/multi-user.target.wants/zvib-b1lte.service")" = /etc/systemd/system/zvib-b1lte.service ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for m in 'ZV_DONNEES=${ZV_DONNEES:-/var/lib/ztos}' 'ZV_ZTOS=${ZV_ZTOS:-/etc/ztos}' \
		'if [ -e "$ZV_DONNEES/$1" ]; then' 'elif [ -e "$ZV_ZTOS/$1" ]; then' \
		'if interrupteur vibreur.off > /dev/null; then echo off; return; fi' \
		'if interrupteur vibreur.on > /dev/null; then echo on; else echo dry; fi' \
		'/usr/local/lib/ztos/zgarde-b1lte' 'zgarde_reste' 'zgarde_marque'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	! grep -qiE 'rmmod|i2c(get|set)|insmod' <<<"$code" || return 1
	[ "$(grep -c '"$ZV_DEVMEM" ' <<<"$code")" = 4 ] || return 1
	! grep -E '"\$ZV_DEVMEM" ' <<<"$code" | grep -vqE '"\$ZV_DEVMEM" "\$[A-Za-z_]+" 32 2>/dev/null' || return 1
	[ "$(grep -c '"\$ZV_I2CTRANSFER" ' <<<"$code")" = 1 ] &&
		grep -qF '"$ZV_I2CTRANSFER" -y "$bus" w1@0x66 "${x#*:}" r1 2>/dev/null' <<<"$code" || return 1
	a=$(grep -nF 'if interrupteur vibreur.off > /dev/null; then echo off; return; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	b=$(grep -nF 'if interrupteur vibreur.on > /dev/null; then echo on; else echo dry; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || return 1
	f=$1/etc/ztos/vibreur.on
	[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	for f in "$1"/etc/ztos/vibreur.* "$1"/var/lib/ztos/vibreur.*; do
		[ "$f" = "$1/etc/ztos/vibreur.on" ] || { [ ! -e "$f" ] && [ ! -L "$f" ]; } || return 1
	done
}
# controle_bt RACINE (ztOS 0.5, 2026-12-06, branche bluetooth-05 ; 0.5.2,
# 2026-12-12, branche 052-bluetooth, docs/versions/052-bluetooth.md) : le
# Bluetooth se charge par zbt-b1lte SEULEMENT, réel par défaut depuis 053-defauts
# (accords de x13alx du 2026-12-12) ; depuis la 0.5.2, le noyau tient la puce (hci_bcm) et le script
# n'écrit plus rien dans le matériel.
# - zb1lte-premier-demarrage.conf : « blacklist hci_uart » et « blacklist
#   btbcm » actives ; aucune ligne active de modprobe.d ni de modules-load.d
#   (etc et usr/lib) ne nomme hci_uart, btbcm ni btattach ;
# - zbt-b1lte.service (« … charger », avant bluetooth.service) lié dans
#   multi-user.target.wants ; zbt-b1lte-ok.service (« … interface-atteinte »,
#   après greetd et zbt-b1lte) dans graphical.target.wants ; plus de
#   zbt-b1lte-attach.service (ni fichier ni lien) ;
# - le script exécutable ; dans son code : l'interrupteur (zboot.bt=, bt.off),
#   la simulation par défaut, la garde commune (zgarde-b1lte), /efs en lecture
#   seule (losetup -r, getro, ro,noload ; un seul montage), l'adresse masquée,
#   le lien brcm/BCM4362A2.hcd ; devmem en lecture seulement (un seul appel,
#   sans valeur à écrire) ; ni btattach, ni rmmod, ni outil i2c ;
# - les interrupteurs lus dans /var/lib/ztos (les données, forme B) puis dans
#   /etc/ztos, bt.off d'abord (décision de x13alx du 2026-12-12) ;
# - /etc/ztos/bt.on : vrai fichier, vide, 644, seul bt.* de l'image ; aucun bt.* dans
#   /var/lib/ztos de l'image ; bt.off lu avant bt.on ; aucun .hcd dans
#   /usr/lib/firmware (ils viennent de VENDOR, par zvendor-firmware, sur le
#   téléphone) ;
# - /etc/bluetooth/main.conf (0.5.3.1, décision de x13alx du 2026-12-13) : une
#   seule ligne active AutoEnable, à false, dans [Policy] ; jamais allumé ni
#   rendu visible par bluetoothd seul.
controle_bt() {
	local c=$1/etc/modprobe.d/zb1lte-premier-demarrage.conf code m f a b
	local s=$1/usr/local/sbin/zbt-b1lte d=$1/etc/systemd/system
	[ -f "$c" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$c") || return 1
	for m in hci_uart btbcm; do grep -qx "blacklist $m" <<<"$code" || return 1; done
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf \
		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'hci[-_]uart|btbcm|btattach' <<<"$code" || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/zbt-b1lte charger' "$d/zbt-b1lte.service" 2>/dev/null || return 1
	grep -qx 'Before=bluetooth.service' "$d/zbt-b1lte.service" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zbt-b1lte interface-atteinte' "$d/zbt-b1lte-ok.service" 2>/dev/null || return 1
	a=$(grep '^After=' "$d/zbt-b1lte-ok.service") || return 1
	grep -qw 'greetd\.service' <<<"$a" && grep -qw 'zbt-b1lte\.service' <<<"$a" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zbt-b1lte.service")" = /etc/systemd/system/zbt-b1lte.service ] || return 1
	[ "$(readlink "$d/graphical.target.wants/zbt-b1lte-ok.service")" = /etc/systemd/system/zbt-b1lte-ok.service ] || return 1
	[ -z "$(find "$1/etc/systemd" "$1/usr/lib/systemd" -name 'zbt-b1lte-attach.service' 2>/dev/null)" ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for m in 'zboot\.bt=' 'ZB_DONNEES=${ZB_DONNEES:-/var/lib/ztos}' 'if [ -e "$ZB_DONNEES/$1" ]; then' \
		'elif [ -e "$ZB_ZTOS/$1" ]; then' 'if interrupteur bt.off > /dev/null; then echo off; return; fi' \
		'if interrupteur bt.on > /dev/null; then echo on; else echo dry; fi' \
		'/usr/local/lib/ztos/zgarde-b1lte' 'zgarde_reste' 'zgarde_marque' '$ZB_LOSETUP -r ' '--getro' \
		'-t ext4 -o ro,noload,nodev,nosuid,noexec' 'masque_adr' 'FW_NOM=BCM4362A2.hcd'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	! grep -qiE 'btattach|rmmod|i2c(get|set|transfer)' <<<"$code" || return 1
	[ "$(grep -c '\$ZB_MOUNT ' <<<"$code")" = 1 ] || return 1
	[ "$(grep -c '\$ZB_DEVMEM ' <<<"$code")" = 1 ] && grep -qF 'v=$($ZB_DEVMEM "$1" 32 2>/dev/null)' <<<"$code" || return 1
	a=$(grep -nF 'if interrupteur bt.off > /dev/null; then echo off; return; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	b=$(grep -nF 'if interrupteur bt.on > /dev/null; then echo on; else echo dry; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || return 1
	f=$1/etc/ztos/bt.on
	[ -f "$f" ] && [ ! -L "$f" ] && [ ! -s "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	for f in "$1"/etc/ztos/bt.* "$1"/var/lib/ztos/bt.*; do
		[ "$f" = "$1/etc/ztos/bt.on" ] || { [ ! -e "$f" ] && [ ! -L "$f" ]; } || return 1
	done
	[ -z "$(find "$1/usr/lib/firmware" -name '*.hcd' 2>/dev/null | head -n 1)" ] || return 1
	code=$(grep -vE '^[[:space:]]*(#|;|$)' "$1/etc/bluetooth/main.conf" 2>/dev/null) || return 1
	grep -qxF '[Policy]' <<<"$code" && [ "$(grep -c '^[[:space:]]*AutoEnable' <<<"$code")" = 1 ] && grep -qx 'AutoEnable=false' <<<"$code" &&
		! grep -qiE '^[[:space:]]*(AlwaysPairable|Discoverable)[[:space:]]*=[[:space:]]*true' <<<"$code"
}
# controle_modem RACINE K (ztOS 0.5.2, 2026-12-12, décision de x13alx : zmodemd
# dans l'image ; docs/versions/052-modem.md) ; depuis 053-defauts (décision
# de x13alx du 2026-12-12) : le modem démarre EN RÉEL au démarrage, modem.off
# l'emporte toujours.
# - zmodemd-b1lte@.service : ExecStart=… demarrer %i, la coupure
#   ConditionKernelCommandLine=!zboot.modem=off, la relance de la 0.6
#   (Restart=on-failure, jamais sur les codes 2 et 3), [Install] avec
#   WantedBy=multi-user.target ; le seul lien d'une unité zmodemd* dans
#   etc/systemd et usr/lib/systemd : multi-user.target.wants/
#   zmodemd-b1lte@reel.service vers l'unité ; aucune ligne active de
#   modules-load.d ni de modprobe.d qui nomme le module ;
# - le lanceur exécutable ; dans son code : modem.off (données, puis
#   /etc/ztos) lu avant zboot.modem=off et avant tout le reste, la coupure (zboot\.modem=off), la
#   lecture seule vérifiée (--getro, sans --setrw), sim=1, et sim=0 avec
#   SYS_REV=0xaa seulement, la marque d'un chargement interrompu, exec du
#   démon par python3 -I ; ni rmmod, ni dd, ni mkfs ; depuis le 2026-12-13
#   (décision de x13alx) la copie de NV au premier démarrage : efs par son nom,
#   blockdev --setro, empreinte sha256 avant et après, zmodemd copie-nv puis
#   verifie, sa marque ; dans demarrer : partitions, copie_nv, puis module ;
# - zmodemd : exactement ses quatre fichiers dans /usr/local/lib/zmodemd,
#   identiques à ceux de K/modem/zmodemd ;
# - le module zrn-modem-b1lte.ko dans extra/ du seul noyau de l'image (BOOT
#   construit avec MODEM=1) ; ni modem.on ni modem.hw (0.5.1) dans /etc/ztos.
controle_modem() {
	local u=$1/etc/systemd/system/zmodemd-b1lte@.service s=$1/usr/local/sbin/zmodemd-b1lte
	local z=$1/usr/local/lib/zmodemd code f l n w c m
	[ -f "$u" ] && [ ! -L "$u" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zmodemd-b1lte demarrer %i' "$u" || return 1
	grep -qx 'ConditionKernelCommandLine=!zboot.modem=off' "$u" || return 1
	# 0.6 (shell 15) : relance seulement si le processus meurt, jamais sur un
	# arrêt franc (code 3) ni une faute d'argument (code 2), sans limite
	[ "$(grep -E '^(Restart|StartLimit)' "$u" | paste -sd' ')" = 'StartLimitIntervalSec=0 Restart=on-failure RestartSec=5 RestartSteps=6 RestartMaxDelaySec=300 RestartPreventExitStatus=2 3' ] || return 1
	[ "$(sed -n '/^\[Install\]$/,$p' "$u" | grep -v '^[[:space:]]*\(#\|$\)' | paste -sd' ')" = '[Install] WantedBy=multi-user.target' ] || return 1
	w=$1/etc/systemd/system/multi-user.target.wants/zmodemd-b1lte@reel.service
	l=$(find "$1/etc/systemd" "$1/usr/lib/systemd" -name 'zmodemd*' 2>/dev/null | LC_ALL=C sort | paste -sd' ')
	[ "$l" = "$w $u" ] || return 1
	[ -L "$w" ] && [ "$(readlink "$w")" = /etc/systemd/system/zmodemd-b1lte@.service ] || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf \
		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'zrn[-_]modem' <<<"$code" || return 1
	done
	[ -x "$s" ] && [ ! -L "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for f in "grep -qx 'zboot\.modem=off'" 'SYS_REV=0xaa' '"$BLOCKDEV" --getro' '"$INSMOD" "$MOD" sim=1 ||' \
		'"$INSMOD" "$MOD" sim=0 sys_rev=$SYS_REV ||' 'MARQUE=$ETAT/chargement' 'exec "$PYTHON" -I "$DEMON" demon' \
		'DEMON=${ZM_DEMON:-/usr/local/lib/zmodemd/zmodemd.py}' 'MARQUE_NV=$ETAT/copie-nv' 'e=$(part efs) ||' \
		'"$BLOCKDEV" --setro "$DEV/$e" ||' 'a=$("$SHA256" < "$DEV/$e" | cut -c1-64)' \
		'"$PYTHON" -I "$DEMON" copie-nv --etat "$ETAT"; r=$?' 'b=$("$SHA256" < "$DEV/$e" | cut -c1-64)' \
		'[ "$a" = "$b" ] || meurt' '"$PYTHON" -I "$DEMON" verifie --etat "$ETAT" || meurt'; do
		grep -qF -- "$f" <<<"$code" || return 1
	done
	[ "$(grep -c 'SYS_REV=' <<<"$code")" = 1 ] || return 1
	grep -qxF 'DONNEES=${ZM_DONNEES:-/var/lib/ztos}' <<<"$code" && grep -qxF 'ZTOS=${ZM_ZTOS:-/etc/ztos}' <<<"$code" &&
		grep -qxF '	[ -e "$DONNEES/modem.off" ] || [ -e "$ZTOS/modem.off" ]' <<<"$code" || return 1
	f=$(sed -n '/^demarrer() {$/,/^}$/p' <<<"$code")
	l=$(grep -n '^	if coupe_temoin; then' <<<"$f" | head -n 1 | cut -d: -f1)
	n=$(grep -n '^	if coupe; then' <<<"$f" | head -n 1 | cut -d: -f1)
	w=$(grep -n '^	partitions ' <<<"$f" | head -n 1 | cut -d: -f1)
	c=$(grep -n '^	copie_nv$' <<<"$f" | head -n 1 | cut -d: -f1)
	m=$(grep -n '^	module "$voulu"$' <<<"$f" | head -n 1 | cut -d: -f1)
	[ -n "$l" ] && [ -n "$n" ] && [ -n "$w" ] && [ -n "$c" ] && [ -n "$m" ] &&
		[ "$l" -lt "$n" ] && [ "$n" -lt "$w" ] && [ "$w" -lt "$c" ] && [ "$c" -lt "$m" ] || return 1
	! grep -qE '(^|[;&|[:space:]])(rmmod|dd|mkfs[.a-z0-9]*)[[:space:]]+[[:alnum:]_$"/-]|--setrw' <<<"$code" || return 1
	# 0.6 : exactement les fichiers du dépôt (zmodem*.py, zims_*.py), rien de plus
	d=$(cd "$2/modem/zmodemd" 2>/dev/null && LC_ALL=C ls -d zmodem*.py zims_*.py | paste -sd' ') || return 1
	case " $d " in *" zmodemd.py "*" zmodem_ims.py "*|*" zmodem_ims.py "*" zmodemd.py "*) ;; *) return 1 ;; esac
	l=$(cd "$z" 2>/dev/null && LC_ALL=C ls -A | paste -sd' ') || return 1
	[ "$l" = "$d" ] || return 1
	for f in $d; do
		cmp -s "$z/$f" "$2/modem/zmodemd/$f" || return 1
	done
	n=0
	for f in "$1"/usr/lib/modules/*/; do
		[ -d "$f" ] || continue
		n=$((n + 1))
		[ -f "$f/extra/zrn-modem-b1lte.ko" ] && [ ! -L "$f/extra/zrn-modem-b1lte.ko" ] || return 1
	done
	[ "$n" = 1 ] || return 1
	for f in "$1"/etc/ztos/modem.* "$1"/var/lib/ztos/modem.*; do
		[ ! -e "$f" ] && [ ! -L "$f" ] || return 1
	done
}
# controle_lampe RACINE (ztOS 0.5, 2026-12-06, docs/procedures/flash-b1lte.md, tuile
# lampe du correctif 0041) :
# - /etc/udev/rules.d/90-zb1lte-lampe.rules : un vrai fichier dont la seule
#   ligne active donne brightness de white:torch au groupe video (chgrp,
#   chmod g+w), rien de plus large ;
# - aucune autre règle udev (/etc ou /usr/lib) ne nomme white:torch ;
# - aucun modprobe.d (/etc ou /usr/lib) ne nomme le pilote du flash, sauf
#   /etc/modprobe.d/zlampe-b1lte.conf, dont la seule ligne active est sa liste
#   noire (jamais d'options, donc jamais dry=0 par là).
# ztOS 0.5.1 (décision de x13alx du 2026-12-07) : le pilote peut être dans
# l'image (/usr/lib/modules, BOOT construit avec FLASH=1) ; il n'est chargé
# que par zlampe-b1lte (controle_zlampe).
controle_lampe() {
	local f=$1/etc/udev/rules.d/90-zb1lte-lampe.rules code d z=$1/etc/modprobe.d/zlampe-b1lte.conf c
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	code=$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$f") || return 1
	[ "$code" = 'ACTION=="add", SUBSYSTEM=="leds", KERNEL=="white:torch", RUN+="/usr/bin/chgrp video /sys%p/brightness", RUN+="/usr/bin/chmod g+w /sys%p/brightness"' ] || return 1
	code=$(grep -rlI 'white:torch' "$1/etc/udev/rules.d" "$1/usr/lib/udev/rules.d" 2>/dev/null || true)
	[ "$code" = "$f" ] || return 1
	for d in "$1/etc/modprobe.d" "$1/usr/lib/modprobe.d"; do
		[ -d "$d" ] || continue
		for c in "$d"/*; do
			[ -f "$c" ] && [ "$c" != "$z" ] || continue
			! grep -qE '^[^#]*s2mpb02[_-]flash[_-]b1lte' "$c" || return 1
		done
	done
	if [ -e "$z" ] || [ -L "$z" ]; then
		[ -f "$z" ] && [ ! -L "$z" ] && [ "$(grep -vE '^[[:space:]]*(#|;)' "$z" | grep .)" = 'blacklist s2mpb02_flash_b1lte' ] || return 1
	fi
	return 0
}
# controle_zlampe RACINE (ztOS 0.5.1, 2026-12-07) : la lampe réelle d'office.
# - /usr/local/sbin/zlampe-b1lte : un vrai fichier, mode 755 ; dans son code
#   (hors commentaires) : les coupures (lampe.off lu avant tout, zboot.lampe),
#   le refus sur un BOOT d'essai, deux chargements seulement (dry=1, dry=0) ;
#   ni devmem, ni i2c, ni /dev/mem, ni rmmod, ni écriture de brightness ;
# - zlampe-b1lte.service (« charger ») : un vrai fichier, coupé par lampe.off,
#   lié dans multi-user.target.wants ;
# - lampe.on : controle_marche ; la liste noire de zlampe-b1lte.conf présente
#   (udev ne charge pas le pilote par son alias, en dry=1, avant le service).
controle_zlampe() {
	local z=$1/usr/local/sbin/zlampe-b1lte d=$1/etc/systemd/system code f m
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	for m in 'if [ -e "$ZL_ZTOS/lampe.off" ]; then echo off; return; fi' 'm=$(arg lampe)' 'if essai; then' \
		'$ZL_MODPROBE s2mpb02-flash-b1lte dry=1 ||' 'if $ZL_MODPROBE s2mpb02-flash-b1lte dry=0; then'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	[ "$(grep -c '\$ZL_MODPROBE ' <<<"$code")" = 2 ] || return 1
	! grep -qiE 'devmem|i2c|/dev/mem|rmmod|> *"?[^ ]*brightness|tee [^|]*brightness' <<<"$code" || return 1
	f=$d/zlampe-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zlampe-b1lte charger' "$f" && grep -qx 'ConditionPathExists=!/etc/ztos/lampe.off' "$f" &&
		[ "$(grep -c '^ExecStart' "$f")" = 1 ] || return 1
	[ "$(readlink "$d/multi-user.target.wants/zlampe-b1lte.service")" = /etc/systemd/system/zlampe-b1lte.service ] || return 1
	controle_marche "$1" lampe || return 1
	f=$1/etc/modprobe.d/zlampe-b1lte.conf
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
}
# controle_pitch RACINE (version corrective de la 0.5, décision de x13alx du
# 2026-12-06 : pitch_dry=0 redresse l'image) :
# - zpitch-b1lte.service : un vrai fichier, tel qu'écrit (seule écriture : 0
#   dans /sys/module/bx_decon/parameters/pitch_dry, sauf /etc/ztos/pitch.dry),
#   lié dans sysinit.target.wants ;
# - /etc/ztos/pitch.dry ABSENT de l'image (défaut : réel) ;
# - aucun réglage de pitch_dry dans modprobe.d (/etc ou /usr/lib) : le module
#   garde pitch_dry=1 par défaut (initramfs, BOOT de secours) ;
# - aucun autre fichier des unités ni des outils de la couche ne nomme
#   parameters/pitch_dry (une seule route).
controle_pitch() {
	local s=$1/etc/systemd/system u=$1/etc/systemd/system/zpitch-b1lte.service code d
	[ -f "$u" ] && [ ! -L "$u" ] || return 1
	code=$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$u") || return 1
	[ "$code" = "$(printf '%s\n' '[Unit]' \
		'Description=zboot (Galaxy S10) : pas de ligne des tampons en vrai (bx-decon, fin de la simulation)' \
		'DefaultDependencies=no' 'ConditionPathExists=!/etc/ztos/pitch.dry' \
		'ConditionPathExists=/sys/module/bx_decon/parameters/pitch_dry' \
		'After=systemd-remount-fs.service' 'Before=sysinit.target' \
		'[Service]' 'Type=oneshot' 'RemainAfterExit=yes' \
		"ExecStart=/bin/sh -c 'echo 0 > /sys/module/bx_decon/parameters/pitch_dry'")" ] || return 1
	[ "$(readlink "$s/sysinit.target.wants/zpitch-b1lte.service")" = /etc/systemd/system/zpitch-b1lte.service ] || return 1
	[ ! -e "$1/etc/ztos/pitch.dry" ] && [ ! -L "$1/etc/ztos/pitch.dry" ] || return 1
	for d in "$1/etc/modprobe.d" "$1/usr/lib/modprobe.d"; do
		[ ! -d "$d" ] || ! grep -rqE '^[^#]*pitch_dry' "$d" || return 1
	done
	code=$(grep -rlI 'parameters/pitch_dry' "$s" "$1/usr/lib/systemd/system" "$1/usr/local/bin" "$1/usr/local/sbin" \
		"$1/usr/local/lib/zboot" "$1/etc/udev/rules.d" "$1/usr/lib/udev/rules.d" 2>/dev/null || true)
	[ "$code" = "$u" ] || return 1
	return 0
}
# forme_b RACINE (2026-12-12, système en lecture seule, forme B ;
# docs/etudes/etude-partitions-distinctes.md, section 16) : appelée par
# build-b1lte-image.sh --partitions deux, au rangement, et là seulement.
# - zboot-grow (unité et lien) retiré : les données sont créées à la taille de
#   userdata par la recovery, rien à agrandir ;
# - la base de pacman suit le système : /var/lib/pacman va dans
#   /usr/lib/ztos/pacman (lecture seule, comme SteamOS), DBPath réglé dans
#   pacman.conf. Sinon, copiée dans les données au premier démarrage, elle ne
#   suivrait plus le système après une mise à jour. Aucune installation n'est
#   possible sur le système en service (la base est en lecture seule).
# - 0.5.2 (2026-12-12, 052-sans-aur, décision de x13alx : sur le système en
#   lecture seule, l'AUR et les outils d'installation sont retirés de
#   l'image) : les pièces d'installation du Store (pieces_store) sont
#   retirées : ztstore-helper, ztstore-aur (et son dossier, qui n'a que lui),
#   ztstore-install@ et ztstore-admin@, 50-ztstore.rules. Le Store (0090) n'y
#   fait plus appel sur une base en lecture seule. La forme A les garde
#   (système inscriptible ; controle_store et controle_store_cles).
# Rend 1 sans rien forcer si la racine n'a pas la forme attendue.
forme_b() {
	local r=$1 c=$1/etc/pacman.conf f
	[ -d "$r/var/lib/pacman/local" ] && [ ! -L "$r/var/lib/pacman" ] || return 1
	[ ! -e "$r/usr/lib/ztos/pacman" ] && [ ! -L "$r/usr/lib/ztos/pacman" ] || return 1
	[ "$(grep -cx '#DBPath      = /var/lib/pacman/' "$c")" = 1 ] || return 1
	grep -qE '^[[:space:]]*DBPath' "$c" && return 1
	# les pièces du Store telles que la couche les pose (fichiers ordinaires ;
	# le dossier de ztstore-aur n'a rien d'autre), sinon rien n'est touché
	for f in $(pieces_store); do
		[ -f "$r/$f" ] && [ ! -L "$r/$f" ] || return 1
	done
	[ ! -L "$r/usr/local/libexec/ztstore" ] && [ "$(ls -A "$r/usr/local/libexec/ztstore")" = ztstore-aur ] || return 1
	for f in $(pieces_store); do
		rm -f "$r/$f"
	done
	rmdir "$r/usr/local/libexec/ztstore" || return 1
	rm -f "$r/etc/systemd/system/zboot-grow.service" "$r/etc/systemd/system/sysinit.target.wants/zboot-grow.service"
	mkdir -p "$r/usr/lib/ztos"
	mv "$r/var/lib/pacman" "$r/usr/lib/ztos/pacman"
	rm -f "$r/usr/lib/ztos/pacman/db.lck"
	sed -i 's|^#DBPath      = /var/lib/pacman/$|DBPath      = /usr/lib/ztos/pacman/|' "$c"
}
# controle_forme_b RACINE (2026-12-12) : la racine faite pour l'EROFS du
# système, sur l'image finie :
# - ni zboot-grow, ni zsuper, ni ZR_ARCH dans les unités ; fstab sans « / » ;
# - base de pacman seulement dans /usr/lib/ztos/pacman (local/ présent, aucun
#   verrou), DBPath réglé une fois, plus de /var/lib/pacman ;
# - 0.5.2 (052-sans-aur) : aucune pièce d'installation du Store
#   (controle_sans_store) ;
# - identité de la machine et clés d'hôte SSH absentes : machine-id vide,
#   aucun ssh_host_* (créés au premier démarrage, dans les données) ;
#   marqueur /etc/zboot-firstboot présent, et le premier démarrage saute le
#   contrôle d'agrandissement sur l'EROFS ;
# - micrologiciels : zvendor-firmware vise /run/ztos/firmware, et zbt-b1lte
#   et zson-b1lte lisent là (rien dans /usr/lib/firmware).
controle_forme_b() {
	local r=$1 d=$1/etc/systemd/system
	[ ! -e "$d/zboot-grow.service" ] && [ ! -L "$d/sysinit.target.wants/zboot-grow.service" ] || return 1
	[ ! -e "$r/usr/local/bin/zsuper" ] || return 1
	! grep -rqs 'ZR_ARCH' "$d" "$r/etc/fstab" || return 1
	! awk '$1 !~ /^#/ && $2 == "/" { f = 1 } END { exit !f }' "$r/etc/fstab" || return 1
	[ ! -e "$r/var/lib/pacman" ] && [ ! -L "$r/var/lib/pacman" ] || return 1
	[ -d "$r/usr/lib/ztos/pacman/local" ] && [ ! -e "$r/usr/lib/ztos/pacman/db.lck" ] || return 1
	[ "$(grep -E '^[[:space:]]*DBPath' "$r/etc/pacman.conf")" = 'DBPath      = /usr/lib/ztos/pacman/' ] || return 1
	controle_sans_store "$r" || return 1
	[ -f "$r/etc/machine-id" ] && [ ! -L "$r/etc/machine-id" ] && [ ! -s "$r/etc/machine-id" ] || return 1
	[ -z "$(find "$r/etc/ssh" -name 'ssh_host_*' 2>/dev/null | head -n 1)" ] || return 1
	[ -f "$r/etc/zboot-firstboot" ] || return 1
	grep -qF 'if [ "$(findmnt -no FSTYPE /)" != erofs ]; then' "$r/usr/local/sbin/zboot-firstboot-b1lte" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zvendor-firmware /run/ztos/firmware' "$d/zvendor-firmware.service" || return 1
	grep -qx 'ZB_FW=${ZB_FW:-/run/ztos/firmware}	# 2026-12-12 : cible de zvendor-firmware, en mémoire' \
		"$r/usr/local/sbin/zbt-b1lte" || return 1
	grep -qx 'ZS_FW=${ZS_FW:-/run/ztos/firmware}	# 2026-12-12 : cible de zvendor-firmware, en mémoire' \
		"$r/usr/local/sbin/zson-b1lte" || return 1
	[ -z "$(find "$r/usr/lib/firmware" -name 'brcmfmac4375*' -o -name 'calliope*' -o -name '*.hcd' 2>/dev/null | head -n 1)" ] || return 1
	# 0.5.2 (2026-12-12, écart E6 du relevé de la forme B) : les fonds et
	# sonneries téléchargés vont dans les données (/var/local/share), jamais
	# dans /usr ; /var/local existe dans l'image (copié dans les données)
	grep -qx 'DL=/var/local/share' "$r/usr/local/libexec/ztos-media-fetch" &&
		grep -qx 'DL_SHARE=/var/local/share' "$r/usr/local/libexec/zcommons-fetch" || return 1
	! grep -hv '^[[:space:]]*#' "$r/usr/local/libexec/ztos-media-fetch" "$r/usr/local/libexec/zcommons-fetch" |
		grep -qE -- '-C /( |$)|> */usr/|chmod -R [^|]*/usr/|/usr/local/share 16' || return 1
	[ -d "$r/var/local" ] && [ ! -L "$r/var/local" ]
}
# controle_console RACINE (0.5.2, 2026-12-12, défaut relevé par x13alx : la
# console série rendait la session précédente) : le délai d'inactivité de
# ttyGS0 est posé (vrai fichier, TMOUT=600 en lecture seule, ttyGS0
# seulement) et /etc/bash.bashrc le lit une fois, en dernière ligne. Le
# raccrochage à la fermeture du port est dans le noyau
# (scripts/patch-acm-dtr-hangup.py, appliqué par build-boot-b1lte.sh).
controle_console() {
	local f=$1/etc/profile.d/ztos-console-serie.sh b=$1/etc/bash.bashrc
	[ -f "$f" ] && [ ! -L "$f" ] && [ -f "$b" ] && [ ! -L "$b" ] || return 1
	grep -qxF 'if [ -n "${BASH_VERSION:-}" ] && [ "$(tty 2>/dev/null)" = /dev/ttyGS0 ]; then' "$f" &&
		grep -qx '		TMOUT=600' "$f" && grep -qx '	readonly TMOUT' "$f" && grep -qx '	export TMOUT' "$f" || return 1
	[ "$(grep -v '^[[:space:]]*#' "$f" | grep -c 'TMOUT=')" = 1 ] || return 1
	[ "$(grep -c 'ztos-console-serie' "$b")" = 1 ] &&
		[ "$(tail -n 1 "$b")" = '[ -r /etc/profile.d/ztos-console-serie.sh ] && . /etc/profile.d/ztos-console-serie.sh	# ztOS : délai de la console série' ]
}
# controle_console_serie RACINE (0.5.2, décision de x13alx du 2026-12-12,
# correctif ztMETRO 0114) : la console série est éteinte par défaut.
# - serial-getty@ttyGS0 : toujours lié dans getty.target.wants (le lien
#   d'origine), et une seule surcharge, la nôtre, sous /usr/lib :
#   ztos-temoin.conf, exactement « [Unit] » et
#   « ConditionPathExists=/var/lib/ztos/console-serie.on » (hors
#   commentaires) ; aucune surcharge de serial-getty@.service, ni sous /etc
#   ni sous /usr/lib, aucune autre de serial-getty@ttyGS0 ;
# - le témoin nulle part dans l'image (ni /var, d'où il serait copié dans
#   les données au premier démarrage, ni /etc, ni /usr) ;
# - le gadget USB garde son port série (acm.GS0 lié dans zboot-usb-gadget) ;
# - ztos-console-serie : fichier ordinaire, exécutable ; dans son code (hors
#   commentaires) : le témoin et l'unité ci-dessus, « systemctl start » et
#   « systemctl stop » de cette unité seulement, aucun sudo, rien du gadget
#   (usb_gadget, UDC) ; écritures : le témoin et le journal du noyau ;
# - ztos-console-serie@.service : « … %i », StateDirectory=ztos, sans
#   [Install], lié nulle part ;
# - 50-ztos-console-serie.rules : fichier ordinaire, une seule règle, un seul
#   « YES », pour manage-units, les unités ztos-console-serie@on.service et
#   @off.service seulement, le verbe start, une session locale et active.
# Appelé sur l'image finie par build-b1lte-image.sh (le lien de
# getty.target.wants y est posé après cette couche), comme controle_console.
controle_console_serie() {
	local r=$1 s u g c d code n
	s=$r/usr/local/sbin/ztos-console-serie u=$r/etc/systemd/system/ztos-console-serie@.service
	g=$r/etc/polkit-1/rules.d/50-ztos-console-serie.rules
	d=$r/usr/lib/systemd/system/serial-getty@ttyGS0.service.d c=$d/ztos-temoin.conf
	[ "$(readlink "$r/etc/systemd/system/getty.target.wants/serial-getty@ttyGS0.service")" = /usr/lib/systemd/system/serial-getty@.service ] ||
		return 1
	[ -f "$c" ] && [ ! -L "$c" ] && [ ! -L "$d" ] || return 1
	[ "$(find "$d" -mindepth 1 | wc -l)" = 1 ] || return 1
	[ "$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$c" | tr '\n' '|')" = '[Unit]|ConditionPathExists=/var/lib/ztos/console-serie.on|' ] ||
		return 1
	for n in "$r/etc/systemd/system/serial-getty@.service.d" "$r/usr/lib/systemd/system/serial-getty@.service.d" \
		"$r/etc/systemd/system/serial-getty@ttyGS0.service.d" "$r/etc/systemd/system/serial-getty@ttyGS0.service"; do
		[ ! -e "$n" ] && [ ! -L "$n" ] || return 1
	done
	[ -z "$(find "$r/var" "$r/etc" "$r/usr" -name 'console-serie.on' 2>/dev/null | head -n 1)" ] || return 1
	grep -qxF '	"$g/functions/ncm.usb0" "$g/functions/acm.GS0"' "$r/usr/local/sbin/zboot-usb-gadget" &&
		grep -qxF 'ln -s "$g/functions/acm.GS0" "$g/configs/c.1/"' "$r/usr/local/sbin/zboot-usb-gadget" || return 1
	[ -f "$s" ] && [ ! -L "$s" ] && [ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for n in 'DIR=${ZCONSOLE_DIR:-/var/lib/ztos}' 'TEMOIN=$DIR/console-serie.on' 'UNITE=serial-getty@ttyGS0.service' \
		'if ! systemctl start "$UNITE"; then' 'if ! systemctl stop "$UNITE"; then' 'pkill -HUP -t ttyGS0'; do
		sed 's/^[[:space:]]*//' <<<"$code" | grep -qxF -- "$n" || return 1
	done
	[ "$(grep -c 'systemctl' <<<"$code")" = 2 ] || return 1
	! grep -qE '\bsudo\b|usb_gadget|/UDC|configfs' <<<"$code" || return 1
	# cibles des redirections : le témoin et le journal du noyau, rien d'autre
	[ "$(grep -oE '[0-9]?>+ *"[^"]*"' <<<"$code" | sed -E 's/^[0-9]?>+ *//' | sort -u | tr '\n' ' ')" = '"$KMSG" "$TEMOIN" ' ] || return 1
	! grep -qE '>+ *[^ &"/]|>+ */[^d]|\btee\b' <<<"$code" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/ztos-console-serie %i' "$u" 2>/dev/null && grep -qx 'StateDirectory=ztos' "$u" || return 1
	! grep -qx '\[Install\]' "$u" || return 1
	n=$(find "$r/etc/systemd/system" "$r/usr/lib/systemd/system" -name 'ztos-console-serie@*' -path '*.wants/*' 2>/dev/null | wc -l)
	[ "$n" = 0 ] || return 1
	[ -f "$g" ] && [ ! -L "$g" ] || return 1
	code=$(grep -v '^[[:space:]]*//' "$g") || return 1
	[ "$(grep -c 'polkit\.addRule' <<<"$code")" = 1 ] && [ "$(grep -c 'polkit\.Result\.' <<<"$code")" = 1 ] || return 1
	[ "$(grep -o 'action\.lookup("unit") == "[^"]*"' <<<"$code" | sort | tr '\n' ' ')" = \
		'action.lookup("unit") == "ztos-console-serie@off.service" action.lookup("unit") == "ztos-console-serie@on.service" ' ] || return 1
	for n in 'if (action.id == "org.freedesktop.systemd1.manage-units" &&' 'action.lookup("verb") == "start" &&' \
		'subject.local && subject.active) {' 'return polkit.Result.YES;'; do
		grep -qF -- "$n" <<<"$code" || return 1
	done
}
# controle_tables_cam RACINE (ztOS 0.6, ligne 12, branche 06-camera,
# docs/versions/06-camera.md section 8) : les tables de registres de l'ultra
# grand-angle (S5K3P9). Elles ne sont pas un micrologiciel du téléphone (rien
# de VENDOR, que zvendor-firmware copie dans /run/ztos/firmware) : elles sont
# faites à la construction par scripts/mk-s5k-tables.py depuis l'en-tête GPL
# de Samsung fimc-is-cis-3p9-setA.h (noyau a412cfa, empreinte épinglée),
# jamais prises dans Git, et vont dans l'image, en lecture seule, là où
# request_firmware() les trouve sans réglage : /usr/lib/firmware/ztos/.
# - Sans zcam-s5k-b1lte.ko dans l'image (aujourd'hui) : ni
#   /usr/lib/firmware/ztos, ni fichier de provenance, ni s5k3p9* ailleurs
#   dans /usr/lib/firmware, /etc ou /usr/local.
# - Avec lui (une fois, dans extra/) : /usr/lib/firmware/ztos est un vrai
#   dossier qui ne contient que s5k3p9-b1lte.bin, fichier ordinaire en 644 ;
#   conteneur ZTS5K exact (en-tête : magie, modèle 0x3109, révision 0xa101,
#   trois tables, 0 ; chaque table annonce 1 à 4096 entrées de 5 octets ; la
#   taille est exactement celle annoncée), comme zcam_tables_check() ;
# - provenance : /usr/share/licenses/ztos-camera/s5k3p9-b1lte.source,
#   fichier ordinaire, exactement les six lignes écrites par
#   build-boot-b1lte.sh, la source et son empreinte épinglée, et l'empreinte
#   des tables installées ;
# - nulle part ailleurs dans /usr/lib/firmware, /etc ou /usr/local.
controle_tables_cam() {
	local r=$1 d=$1/usr/lib/firmware/ztos s=$1/usr/share/licenses/ztos-camera/s5k3p9-b1lte.source f m i o n
	m=$(find "$r/usr/lib/modules" -path '*/extra/zcam-s5k-b1lte.ko' 2>/dev/null | wc -l)
	if [ ! -e "$d" ] && [ ! -L "$d" ]; then
		[ "$m" = 0 ] && [ ! -e "$s" ] && [ ! -L "$s" ] || return 1
		[ -z "$(find "$r/usr/lib/firmware" "$r/etc" "$r/usr/local" -name 's5k3p9*' 2>/dev/null | head -n 1)" ]
		return
	fi
	[ "$m" = 1 ] || return 1
	f=$d/s5k3p9-b1lte.bin
	[ -d "$d" ] && [ ! -L "$d" ] && [ "$(find "$d" -mindepth 1 | wc -l)" = 1 ] || return 1
	[ -f "$f" ] && [ ! -L "$f" ] && [ "$(stat -c %a "$f")" = 644 ] || return 1
	[ "$(od -An -tx1 -N16 "$f" | tr -d ' \n')" = 5a5453354b000001093101a103000000 ] || return 1
	o=16
	for i in 1 2 3; do
		n=$(od -An -tu4 -j "$o" -N4 "$f" | tr -d ' \n')
		[[ $n =~ ^[1-9][0-9]{0,3}$ ]] && [ "$n" -le 4096 ] || return 1
		o=$((o + 4 + 5 * n))
	done
	[ "$(stat -c %s "$f")" = "$o" ] || return 1
	[ -f "$s" ] && [ ! -L "$s" ] || return 1
	[ "$(cat "$s")" = "ztOS : tables de registres du S5K3P9 (ultra grand-angle), faites par scripts/mk-s5k-tables.py
source : Samsung Electronics, noyau Exynos 9820 (GPL-2.0), commit a412cfa
fichier : drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3p9-setA.h
sha256 de la source : 59e9e8cb37226cf3b25400e3180f6a0ab8d96ceada3164a0b3fa5a89156afac5
sha256 des tables : $(sha256sum "$f" | cut -d' ' -f1)
licence : GPL-2.0, celle de la source" ] || return 1
	[ "$(find "$r/usr/lib/firmware" "$r/etc" "$r/usr/local" -name 's5k3p9*' 2>/dev/null)" = "$f" ]
}
# <<< controles-couche
controle_watchdog "$R/etc/systemd/system.conf.d" ||
	die "un RuntimeWatchdogSec actif reste dans /etc/systemd/system.conf.d"
# Tuiles de l'accueil : depuis le 2026-12-04 (point 4, Bienvenue retirée à la
# source), notre fichier de la surcouche, posé en tête de cette couche à la
# place de celui de beyondx (Terminal lance foot, installé par packages.txt ;
# ni Welcome ni Updates). Avant, du lot G (2026-11-23) à la 0.4.4 : deux sed
# sur le fichier de beyondx. Le contrôle du résultat reste.
dans_R "$ZT_TILES"
if [ ! -f "$ZT_TILES" ] || [ -L "$ZT_TILES" ]; then die "pas de fichier $ZT_TILES"; fi
cmp -s "$DEVSRC/overlay/etc/skel/.config/ztmetro/tiles" "$ZT_TILES" ||
	die "tuiles : $ZT_TILES n'est pas celui de la surcouche"
controle_tuiles "$ZT_TILES" ||
	die "tuiles : Terminal sans foot, ou gnome-terminal, Welcome ou Updates restant dans $ZT_TILES"
[ ! -e "$R/usr/local/lib/ztos/apps/os.ztos.welcome" ] && [ ! -e "$R/usr/local/lib/ztos/apps/os.ztos.updates" ] ||
	die "os.ztos.welcome ou os.ztos.updates dans l'image"
controle_bienvenue "$R/usr/local/bin/ztmetro-session" || die "ztmetro-session lance encore Bienvenue"
grep -qx 'style=metro' "$R/usr/local/bin/ztmetro-session" || die "ztmetro-session : style Metro non fixé"
# lot 1 (2026-12-03, F6, correctif ztMETRO 0018) : la limite de verrouillage
# en mémoire que la session hérite de greetd
grep -qx 'LimitMEMLOCK=64M' "$R/etc/systemd/system/greetd.service.d/50-zb1lte-memlock.conf" ||
	die "greetd : LimitMEMLOCK=64M absent (pages de ztMETRO en mémoire, 0018)"
controle_zlowbatt "$R" || die "zlowbatt absent, non activé, sans ordre avant greetd, ou avec un accès matériel"
controle_chaleur "$R" || die "zchaleur-b1lte absent, non activé, seuils changés, ou avec un accès matériel"
# ztMETRO en français (lot F, 2026-11-23, décision de x13alx ; correctif 0005 :
# ZT_FR) ; écrit dans skel, que build-b1lte-image.sh copie ensuite dans le
# dossier de l'utilisateur. Settings > language reste le moyen d'en changer.
ZC=$R/etc/skel/.config/ztmetro/config
dans_R "$ZC"
if [ ! -f "$ZC" ] || [ -L "$ZC" ]; then die "pas de fichier $ZC"; fi
if grep -q '^[[:space:]]*language[[:space:]]*=' "$ZC"; then
	sed -i 's/^[[:space:]]*language[[:space:]]*=.*/language = fr/' "$ZC"
else
	echo 'language = fr' >> "$ZC"
fi
# >>> dossiers-utilisateur
# Les dossiers de l'utilisateur (ztOS 0.5, branche sons-05 ; noms anglais sur
# le disque, décision 1.7 de x13alx) : créés dans skel, que build-b1lte-image.sh
# copie dans /home/metro puis donne à metro (chown -hR) ; controle_compte les
# relit sur l'image finie (même liste).
for d in Documents Downloads Music Pictures Pictures/Screenshots DCIM Videos Notes Recordings Ringtones; do
	dans_R "$R/etc/skel/$d"
	[ ! -L "$R/etc/skel/$d" ] && { [ ! -e "$R/etc/skel/$d" ] || [ -d "$R/etc/skel/$d" ]; } ||
		die "skel : $d existe déjà, en lien ou en fichier"
	install -d -m755 "$R/etc/skel/$d"
done
# <<< dossiers-utilisateur
# La pastille de l'application devant (cutout_pill) est dessinée pour le double
# trou du S10 5G (ZTMETRO_CUTOUT_HOLE) : sur le trou rond du S10 elle déborde
# en arc bleu (vu le 2026-11-22). Off par défaut ; Settings > theme la remet.
if grep -q '^[[:space:]]*cutout_pill[[:space:]]*=' "$ZC"; then
	sed -i 's/^[[:space:]]*cutout_pill[[:space:]]*=.*/cutout_pill = off/' "$ZC"
else
	echo 'cutout_pill = off' >> "$ZC"
fi
# Taille d'affichage dense par défaut (lot G, 2026-11-23, décision de x13alx sur
# les rendus scale-3.5) : le réglage « compact » existant de Settings, 0.875
# de l'échelle automatique, soit 3.5 au lieu de 4.0 sur 1440 px. Settings >
# taille d'affichage reste le moyen d'en changer.
if grep -q '^[[:space:]]*display_size[[:space:]]*=' "$ZC"; then
	sed -i 's/^[[:space:]]*display_size[[:space:]]*=.*/display_size = compact/' "$ZC"
else
	echo 'display_size = compact' >> "$ZC"
fi
# Veille de l'écran à 1 minute par défaut (version corrective de la 0.5,
# 2026-12-06, décision de x13alx) : la config de beyondx porte « timeout = 120 »,
# absent de la liste de Paramètres (30 s, 1, 3, 5 min, jamais) ; le shell
# s'éteignait à 2 min, Paramètres affichait 3 min et écrivait 180 au premier
# réglage changé. 60 est aussi le défaut du shell (SCREEN_TIMEOUT_S) et de
# Paramètres (timeout_idx = 1). Settings > écran reste le moyen d'en changer.
if grep -q '^[[:space:]]*timeout[[:space:]]*=' "$ZC"; then
	sed -i 's/^[[:space:]]*timeout[[:space:]]*=.*/timeout = 60/' "$ZC"
else
	echo 'timeout = 60' >> "$ZC"
fi
# ce que la surcouche vient de poser, relu : le modèle d'os-release, à
# balises (ztOS 0.4 ; build-b1lte-image.sh y met ensuite la version de VERSION
# et le noyau construit ; « à propos de » affiche « ztOS 0.4 alpha (Arch
# Linux ARM) »), le même dans /usr/lib
if ! controle_osrelease_modele "$R/etc/os-release" || ! cmp -s "$R/etc/os-release" "$R/usr/lib/os-release"; then
	die "os-release de ztOS mal posé (modèle à balises attendu)"
fi
grep -qx 'export ZTMETRO_CUTOUT=203x149@right' "$R/etc/ztos/session.env" ||
	die "découpe de la caméra absente de session.env"
controle_gadget "$R/usr/local/sbin/zboot-usb-gadget" || die "zboot-usb-gadget n'est pas celui du S10"
controle_pill "$ZC" || die "cutout_pill = off absent ou en double dans $ZC"
controle_langue "$ZC" || die "language = fr absent ou en double dans $ZC"
controle_taille "$ZC" || die "display_size = compact absent ou en double, ou scale fixe, dans $ZC"
controle_veille "$ZC" || die "timeout = 60 absent ou en double dans $ZC"
controle_session_lang "$R/etc/ztos/session.env" || die "LANG=fr_FR.UTF-8 absent de session.env, ou LANG réglé deux fois"
controle_zbatt_pub "$R" || die "zbatt-pub absent, non activé, ou avec une écriture interdite"
controle_anciens_noms "$R" || die "ancien nom « b1 » installé (renommé « b1lte » le 2026-11-24)"
controle_gpu "$R" || die "GPU : liste noire sans panfrost, chargement hors zgpu-b1lte, zgpu-b1lte ou sa garde non activés, écriture possible, garde levée sans preuve que l'interface tourne, ou gpu.on absent / gpu.read ou gpu.off dans l'image"
controle_son "$R" || die "son : zson-b1lte ou sa garde non activés, options (gains 17/17/16 sourcés, vol_max <= -6 dB) fausses, chargement hors zson-b1lte, sortie de session non fixée, calibrage ou plafond de secours (0.4.1) absent, greetd lié au son, alsactl non neutralisé, sortie mise en pause au repos ou fermée autrement qu'au bout de 30 s (0.5), ou zaudio/ztos-soundd présent"
controle_zmesure "$R" || die "zmesure-b1lte : absent, activé d'office, unité non protégée, ou accès autre que la lecture"
controle_store "$R" || die "Store : un de ses cinq fichiers manque (ou est un lien), règle polkit sans mot de passe, ou ztos-update* dans l'image"
controle_gardes "$R" || die "gardes : zgarde-b1lte absente ou modifiée (seuils, 2 échecs, accès matériel), non chargée par zgpu/zwlan/zson-b1lte, zgardes-b1lte non exécutable ou trop large, zgardes-avertir-b1lte non activé, zgardes-reprise-b1lte activé, ou règle polkit autre que « start » de cette unité par la session active"
controle_tactile "$R" || die "tactile au repos : ztactile-b1lte absent, non exécutable ou trop large (autre écriture que inhibited de 1-0048, sans simulation), son unité liée ou avec un [Install], tactile.on dans l'image, ou règle polkit autre que « start » de ztactile-b1lte@on|off par la session active"
controle_store_cles "$R" || die "ztstore-helper : notifications sans les clés store.installed et store.removed, ou sans la garde de lecture seule (notre copie de la surcouche absente ?)"
# Appareils et services (2026-11-26, correctif 0012) : notre components (la
# surcouche, copiée après celui de beyondx) ne liste que les services du S10
controle_components "$R" ||
	die "components : pas celui du S10 (ligne module ou mal formée, unité absente de l'image, ou liste du S9 de beyondx)"
# l'heure (ztOS 0.4.1) : timesyncd relancé quand le réseau arrive
controle_heure "$R" ||
	die "heure : 50-zb1lte-heure absent, lien, pas en 0755 à root, modifié (up, connectivity-change, try-restart de timesyncd, relances différées), ou dispatcher de NetworkManager non activable"
# l'horloge (2026-12-03) : RTC du PMIC par zclock-b1lte, clock.on d'office (0.4.5)
controle_horloge "$R" "$K/zacpm-b1lte.sh" ||
	die "horloge : /usr/bin/zacpm-b1lte absent ou différent de celui du BOOT, zclock-b1lte ou ses unités absents, modifiés ou non activés, accès matériel direct, /etc/ztos/clock.on absent (ou lien, non vide, pas en 644), ou autre fichier /etc/ztos/clock.* dans l'image"
# la DVFS (2026-12-03) : zgov-b1lte, coupé sans gov.on et dvfs.on ; les deux
# posés d'office (0.5.1)
controle_gov "$R" ||
	die "DVFS : zgov-b1lte ou son unité absents, modifiés ou non activés, accès matériel direct, service non coupé sans gov.on et dvfs.on, /etc/ztos/gov.on ou dvfs.on absent (ou lien, non vide, pas en 644), ou autre fichier /etc/ztos/gov.* ou dvfs.* dans l'image"
# les micros (0.5.1) : micro.on d'office, coupures gardées
controle_micro "$R" ||
	die "micros : /etc/ztos/micro.on absent (ou lien, non vide, pas en 644), autre fichier /etc/ztos/micro.* dans l'image, ou coupures (micro.off, zboot.micro) retirées de zson-b1lte"
# LDO18M pour la capture (0.5.2) : codec.on d'office, coupures gardées
controle_codec "$R" ||
	die "codec : /etc/ztos/codec.on absent (ou lien, non vide, pas en 644), autre fichier /etc/ztos/codec.* dans l'image, ou coupures (codec.off, zboot.codec) retirées de zacpm-b1lte"
# le repos et la RTC (0.5.1) : réels d'office, coupures et garde gardées
controle_repos "$R" ||
	die "repos : zrepos-b1lte ou ses unités absents, modifiés ou non activés, masque autre que 0x04, coupures (repos.off, zboot.repos), refus sur un BOOT d'essai ou garde retirés, accès matériel direct, /etc/ztos/repos.on absent (ou lien, non vide, pas en 644), autre fichier /etc/ztos/repos.*, ou module chargé ailleurs"
controle_rtc "$R" ||
	die "RTC : zrtc-b1lte ou son unité absents, modifiés ou non activés, coupures (rtc.off, zboot.rtc) ou refus sur un BOOT d'essai retirés, ecrire_heure autre que 0 (simulation) ou \$h de heure() (réel), coupure heure.off retirée ou posée dans l'image, accès matériel direct, /etc/ztos/rtc.on absent (ou lien, non vide, pas en 644), autre fichier /etc/ztos/rtc.*, ou module chargé ailleurs"
# le mode d'énergie (lot 4, 2026-12-04) : zenergie-b1lte, sans accès au matériel
controle_energie "$R" ||
	die "mode d'énergie : zenergie-b1lte ou son unité absents, modifiés ou non activés, accès au matériel, unité non privée de périphériques ou de capacités, mode posé dans l'image, ou zrnperfd présent"
# le redémarrage (2026-12-03, point 59) : sans argument, vers le système ;
# les erreurs vers la recovery
controle_redemarrage "$R" ||
	die "redémarrage : zufs-root sans RebootArgument=recovery, zreboot-b1lte absent, modifié ou non activé, /etc/ztos/reboot.recovery dans l'image, ou un redémarrage sans « recovery » dans la couche"
# la luminosité (2026-12-04, docs/etudes/etude-luminosite.md, voie A) : brightnessctl
# et la règle udev de bx-panel, bl_dry jamais réglé dans l'image
controle_luminosite "$R" ||
	die "luminosité : brightnessctl absent, règle udev 90-zb1lte-backlight absente, lien ou modifiée, bl_dry réglé dans modprobe.d, zluminosite-b1lte absent, modifié ou non activé, /etc/ztos/bl.dry dans l'image, ou parameters/bl_dry nommé ailleurs"
# la lecture (ztOS 0.5, correctif 0046) : playerctl, de packages.txt
controle_lecture "$R" || die "lecture : playerctl ou libplayerctl.so.2 absent (packages.txt)"
# la tuile lampe (ztOS 0.5, 2026-12-06, docs/procedures/flash-b1lte.md) : la règle udev
# de white:torch, sans le pilote du flash dans l'image
controle_lampe "$R" ||
	die "lampe : règle udev 90-zb1lte-lampe absente, lien ou modifiée, une autre règle nomme white:torch, ou s2mpb02-flash-b1lte nommé dans modprobe.d hors de la liste noire de zlampe-b1lte.conf"
# la lampe réelle d'office (0.5.1) : zlampe-b1lte, coupures gardées
controle_zlampe "$R" ||
	die "lampe : zlampe-b1lte ou son unité absents, modifiés ou non activés, coupures (lampe.off, zboot.lampe) ou refus sur un BOOT d'essai retirés, accès matériel direct, /etc/ztos/lampe.on absent (ou lien, non vide, pas en 644), autre fichier /etc/ztos/lampe.*, ou liste noire absente"
# le pas de ligne des tampons en vrai d'office (version corrective de la 0.5)
controle_pitch "$R" ||
	die "pitch : zpitch-b1lte absent, modifié ou non activé, /etc/ztos/pitch.dry dans l'image, pitch_dry réglé dans modprobe.d, ou parameters/pitch_dry nommé ailleurs"
# la charge réelle d'office (0.4.5, 2026-12-04) : zchg-b1lte.service, avec zboot.chg=reel seulement
controle_charge "$R" "$K" ||
	die "charge : zchg ou wdt-pet.sh absents ou différents de ceux du BOOT, zchg-b1lte.service absent, modifié (condition zboot.chg=reel, ExecStart, Restart=no, après zboot-guards) ou non activé, ou guards/zchg qui lancerait zchg en reel"
# le verrouillage par code (lot 3, 2026-12-04) : zrn-passcoded
controle_passcoded "$R" ||
	die "code : zrn-passcoded ou zrn-passcode absents (ou pas en 0755 à root, ou pas ELF), unité absente, modifiée (confinement, root, StateDirectory) ou non activée, /var/lib/zrn-passcode dans l'image, ou doc de secours absente"
# le Bluetooth (ztOS 0.5, 2026-12-06) : zbt-b1lte seulement, réel par défaut (bt.on, 053-defauts), bt.off l'emporte
controle_bt "$R" ||
	die "Bluetooth : liste noire sans hci_uart ou btbcm, chargement hors zbt-b1lte, zbt-b1lte ou sa garde non activés, zbt-b1lte-attach présent, zbt-b1lte qui écrit dans le matériel, /efs autrement qu'en lecture seule, /etc/ztos/bt.on absent (ou lien, non vide, pas en 644), un autre bt.* dans l'image, bt.off plus lu avant bt.on, ou un .hcd dans l'image, ou main.conf de bluez sans AutoEnable=false"
# le vibreur (ztOS 0.5.2, marche 3) : zvib-b1lte seulement, réel par défaut (vibreur.on, 053-defauts), vibreur.off l'emporte
controle_vibreur "$R" ||
	die "vibreur : liste noire sans pwm_samsung ou max77693_haptic, chargement hors zvib-b1lte, zvib-b1lte non activé, zvib-b1lte qui écrit dans le matériel, /etc/ztos/vibreur.on absent (ou lien, non vide, pas en 644), un autre vibreur.* dans l'image, ou vibreur.off plus lu avant vibreur.on"
# Compte (ztOS 0.4, 2026-11-24, décisions de x13alx) : 99-ztos-alarm de beyondx
# (alarm : systemctl, reboot et touch sans mot de passe) et le gabarit
# zrn-pushd (Waydroid, joker « push * » ; ztos-waydroid-recover n'est pas dans
# l'image : seul android/waydroid/install.sh de beyondx l'installe) retirés ;
# 99-ztos-shell gardé. build-b1lte-image.sh renomme ensuite alarm en metro, et
# controle_compte relit l'image finie.
for f in "${R:?}/etc/sudoers.d/99-ztos-alarm" "${R:?}/etc/sudoers.d/zrn-pushd" \
		"${R:?}/usr/lib/ztos/user-templates/etc/sudoers.d/zrn-pushd"; do
	dans_R "$f"
	rm -f -- "$f"
	[ ! -e "$f" ] && [ ! -L "$f" ] || die "impossible de retirer ${f#"$R"}"
done
[ -f "$R/usr/lib/ztos/user-templates/etc/sudoers.d/99-ztos-shell" ] || die "gabarit 99-ztos-shell absent"
# Menu marche/arrêt (2026-12-04, marche R6, correctif ztMETRO 0024) : ztMETRO
# redémarre vers la recovery par logind (SetRebootParameter, polkit
# allow_active), sans sudo. Le gabarit ne garde que l'arrêt des services du hub
# de capteurs ; « systemctl reboot --reboot-argument=recovery » sans mot de
# passe en est retiré. Contenu écrit en entier (controle_compte le relit).
f=$R/usr/lib/ztos/user-templates/etc/sudoers.d/99-ztos-shell
dans_R "$f"
[ ! -L "$f" ] || die "gabarit 99-ztos-shell : lien"
grep -qxF '@USER@ ALL=(root) NOPASSWD: /usr/bin/systemctl reboot --reboot-argument=recovery, \' "$f" ||
	grep -qx '# 0024: its restart into the recovery goes through logind, without sudo.' "$f" ||
	die "gabarit 99-ztos-shell : ni celui de beyondx b05e159, ni le nôtre"
cat > "$f" <<'SHELLSUDO'
# ztMETRO runs as the phone's user (named below from user.conf by
# ztos-user-dropins). The sensor hub failure dialog's "stop" needs root: this
# exact command, and nothing else, without a password. ztOS (Galaxy S10),
# 0024: its restart into the recovery goes through logind, without sudo.
@USER@ ALL=(root) NOPASSWD: /usr/bin/systemctl stop zrn-sensorhub.service ztoscsf-sensorhub.service zrnsensord.service ztoscsf-sensord.service
SHELLSUDO
[ ! -e "$R/usr/local/libexec/ztos-waydroid-recover" ] || die "ztos-waydroid-recover dans l'image"

# --- ztOS 0.6 (lot O0, 2026-12-14) : les fragments des lots ---
# couche.d/NN-<lot>.sh : pose_<lot> puis controle_<lot>, dans l'ordre des
# noms (scripts/fragments-b1lte.sh, lu par build-b1lte-image.sh ; règles :
# docs/versions/06-shells/fragments.md). Ce fichier n'est plus touché que par
# le shell d'intégration ; un lot nouveau s'écrit dans son fragment.
# L'appel est SEUL sur sa ligne : « set -e » reste en service dans les poses.
declare -F fragments_couche_poser > /dev/null || die "fragments-b1lte.sh non lu avant layer.sh"
fragments_couche_poser "$DEVSRC" "$R"
