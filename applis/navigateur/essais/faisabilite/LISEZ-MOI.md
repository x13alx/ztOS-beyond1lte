# Essai de faisabilité de WPE WebKit (0.6, shell 26, lot 1)

Question : le moteur du paquet `wpewebkit` d'Arch Linux ARM démarre-t-il sur le téléphone, sous notre noyau, notre GPU et notre shell ? Rien d'autre du Navigateur n'est écrit avant la réponse (consigne `s26.md`, point 1 ; étude `etude-06-navigateur.md`, question 13 et lot N0).

L'essai est préparé ici ; **le shell 1 le passe sur le téléphone**.

## Ce que l'essai fait, et ce qu'il ne fait pas

- Le système du téléphone est en lecture seule (forme B) : rien n'y est installé. Les 20 paquets qui manquent à l'image sont extraits dans un dossier (« le lot »), posé dans un **tmpfs à lui**, `/run/essai-wpe` (193 Mio en mémoire).
- Le `/usr` du lot est superposé à celui du système par overlayfs, en lecture seule, dans un **espace de montage privé** : seuls les processus de l'essai le voient, et il disparaît avec eux. Le script vérifie que, vu du reste du système, `/usr` n'a pas changé.
- Les programmes de l'essai tournent sous le compte de la session, jamais en root. Leurs données, cache et réglages vont dans le tmpfs, pas dans le domicile.
- Aucune écriture matérielle (règle 11), aucune partition touchée (règles 2 et 12), rien gardé après `defaire`. Aucun trafic ne sort du téléphone, sauf si `ZT_TLS` est donné.
- Le moteur lancé est le `MiniBrowser` fourni par le paquet (`/usr/lib/wpe-webkit-2.0/MiniBrowser`), d'abord sans fenêtre (`--headless`), puis avec sa fenêtre Wayland dans ztMETRO. Il charge une page à nous, servie sur `127.0.0.1`, qui mesure et renvoie ce qu'elle voit.

## Fichiers

| Fichier | Rôle | Tourne |
|---|---|---|
| `prepare-lot-wpe.sh` | assemble le lot : liste des paquets nouveaux, téléchargement, empreinte et signature de chacun, extraction, schémas GSettings, essai de liaison, archive | WSL, sans root |
| `lot-wpe.py` | calcule les paquets nouveaux à partir de la base de pacman de l'image et des bases des dépôts | WSL |
| `essai-liaison.sh` | superpose le lot à la racine arm64 de l'image (espace de noms, qemu) et cherche les bibliothèques introuvables | WSL, sans root |
| `essai-wpe.sh` | l'essai lui-même : `prerequis`, `pose`, `liens`, `sans-tete`, `ecran`, `defaire`, `tout` | **téléphone**, root |
| `page/essai.html`, `page/serveur.py` | la page d'essai et son serveur local (copiés dans le lot) | téléphone |
| `test-essai-wpe.sh` | essais à vide de tout ce qui précède contre un faux moteur | WSL, sans root, 45 s |

## Ce qui est déjà vérifié sur le poste (2026-12-14)

- **Paquets** (image 0.5.3.3, bases des dépôts du 2026-12-14) : `wpewebkit` 2.54.4-1 demande **20 paquets nouveaux, 205,5 Mo installés, 46,3 Mo téléchargés** : `adwaita-fonts at-spi2-core enchant glib-networking gsettings-desktop-schemas gsettings-system-schemas gssdp gst-plugins-bad-libs gupnp gupnp-igd harfbuzz-icu hyphen libepoxy libnice libsoup3 vmaf woff2 wpewebkit xdg-dbus-proxy xorg-xprop`. `bubblewrap` et `libseccomp` sont déjà dans l'image.
- **Greffons GStreamer**, en plus de `wpewebkit` (relevé R1 de l'étude) :

  | Ajout | Paquets | Mo installés |
  |---|---|---|
  | `wpewebkit` seul | 20 | 205,5 |
  | + `gst-plugins-base` | 22 | 206,5 |
  | + `gst-libav` | 21 | 205,8 |
  | + `gst-plugin-pipewire` | 21 | 205,7 |
  | + `gst-plugins-good` | 31 | 227,7 |
  | + `gst-plugins-bad` | 52 | 300,0 |
  | les cinq ensemble | 66 | 323,5 |

  `gst-plugins-bad` pèse à lui seul près de 95 Mo par ses dépendances (`imath` 40 Mo, `graphicsmagick` 18 Mo, `openexr`, `mjpegtools`…). Le lot de l'essai ne contient aucun greffon : la page le montre (tous les formats « non »).
- **Paquet** : `wpe-platform-2.0.pc`, `wpe-platform-headless-2.0.pc`, `wpe-platform-wayland-2.0.pc`, `wpe-platform-drm-2.0.pc`, `wpe-webkit-2.0.pc` présents ; `MiniBrowser`, `WPEWebProcess`, `WPENetworkProcess`, `WPEGPUProcess` dans `/usr/lib/wpe-webkit-2.0/`. WPEPlatform est dans `libWPEWebKit-2.0.so`, pas dans une bibliothèque à part.
- **Empreintes et signatures** : les 20 paquets ont l'empreinte SHA-256 de la base du dépôt et une signature valide d'une clé du trousseau `archlinuxarm` de l'image.
- **Liaison** : 152 fichiers ELF du lot examinés contre l'image plus le lot, **aucune bibliothèque introuvable** ; `MiniBrowser --version` répond « WPE WebKit 2.54.4 » sous qemu. Aucun fichier du lot ne remplace un fichier de l'image. Deux fichiers du lot sont hors de `/usr` et ne sont pas posés (`/etc/xdg/autostart/at-spi-dbus-bus.desktop`, `/etc/xdg/Xwayland-session.d/00-at-spi`) : sans effet sur l'essai.
- **Noyau** (configuration du poste, datée du 2026-12-13, `7.3.7-ztos0.5.3-beyond1lte`) : `CONFIG_USER_NS=y`, `CONFIG_SECCOMP_FILTER=y`, `CONFIG_OVERLAY_FS=y`, `CONFIG_PID_NS=y`, `CONFIG_NET_NS=y`. Non vérifié : que cette configuration est celle du BOOT installé ; `prerequis` le dit sur le téléphone.
- **Le vrai moteur sous qemu**, sans fenêtre, isolation coupée, rendu logiciel : la page d'essai a rendu 31 rapports en 62 s (JavaScript, WebGL 1 et 2, stockage local, requêtes vers le serveur local). Cela éprouve la page et la chaîne de rapports, pas le téléphone. Appris au passage : **la page voit « Apple Inc. / Apple GPU »** comme pilote WebGL, car WebKit masque le vrai nom ; le GPU réellement utilisé se lit dans `processus.txt` (lignes `drm-` de `/proc/PID/fdinfo`).
- **Essais à vide** : `test-essai-wpe.sh`, 40 points sur 40 (pose, empreinte fausse refusée, superposition invisible au-dehors, verdicts, diagnostic sans isolation, retrait complet).

## Marche à suivre (shell 1)

1. **Lot** (WSL, 15 s si les paquets sont déjà téléchargés, 1 min sinon) :
   ```sh
   bash applis/navigateur/essais/faisabilite/prepare-lot-wpe.sh
   ```
   Résultat : `~/src/s26-essai-wpe/essai-wpe.tar.zst` (59 Mio) et `essai-wpe.tar.zst.sha256`. Dernière ligne attendue avant le résumé : `LIAISON : bonne`.
2. **Transfert** vers le téléphone, dans `/tmp` (tmpfs) : `essai-wpe.tar.zst`, `essai-wpe.tar.zst.sha256`, `essai-wpe.sh`.
3. **Essai** (téléphone, root, écran allumé et déverrouillé, 2 min 30 s) :
   ```sh
   bash /tmp/essai-wpe.sh tout /tmp/essai-wpe.tar.zst
   ```
   Il enchaîne `prerequis`, `pose`, `liens`, `sans-tete` (30 s), `ecran` (60 s), `defaire`. Si un prérequis manque, rien n'est posé. Pendant les 60 s de l'étape « écran », **x13alx regarde et touche** (voir plus bas). Les étapes se lancent aussi une à une.
4. **Résultats** : copier `/run/essai-wpe-resultat/` vers `releves/06-s26-essai-wpe/` (hors dépôt), puis donner au shell 26 `bilan.txt`, les deux `rapports.jsonl`, les `journal.txt`, les `processus.txt` et `capture.png`.
5. **Retrait** : `bash /tmp/essai-wpe.sh defaire tout`, puis retirer les trois fichiers de `/tmp`. Un redémarrage efface de toute façon tout (`/run` et `/tmp` sont des tmpfs).

Options : `ZT_TLS=https://wpewebkit.org/` fait faire à la page une requête HTTPS vers l'extérieur (éprouve TLS et les certificats ; demande le Wi-Fi) ; `ZT_OPTIONS=--fullscreen` ou `--maximized` si la fenêtre n'occupe pas l'écran ; `ZT_UTILISATEUR=compte` si la session n'est pas trouvée.

## Résultat attendu

`bilan.txt` : une ligne par point, `BON`, `MANQUE` ou `NOTE`. Attendu, tout en `BON` :

- prérequis : overlayfs, espaces de noms d'utilisateur, seccomp, bubblewrap sous le compte de la session, superposition de `/usr` à vide, mémoire disponible d'au moins 1 Gio ;
- pose : empreinte du lot, lot posé ;
- liens : toutes les bibliothèques trouvées, « MiniBrowser répond : WPE WebKit 2.54.4 », `/usr` inchangé hors de l'espace privé ;
- sans tête : la page a rendu des rapports (une quinzaine en 30 s) ; processus web sous bubblewrap ;
- à l'écran : la page a rendu des rapports ; images par seconde supérieur à zéro (60 espéré) ;
- défaire : tmpfs démonté, aucun processus, domicile inchangé.

Ce que x13alx regarde pendant l'étape « écran » (six constats, sans commande) :

1. la page s'affiche-t-elle, sur tout l'écran, nette (pas floue, pas étirée) ?
2. les six bandes sont-elles, de gauche à droite, rouge, verte, bleue, blanche, grise, noire (sinon : canaux de couleur inversés) ?
3. le rond bleu va-t-il et vient-il sans à-coups, et le rectangle en dessous change-t-il de couleur en continu (WebGL) ?
4. la page défile-t-elle sous le doigt, et les compteurs « touchers » et « défilement » montent-ils ?
5. deux doigts : le compteur « doigts » passe-t-il à 2 ? un pincement fait-il quelque chose ?
6. toucher le champ de saisie : le clavier de ztMETRO s'ouvre-t-il, et ce qu'on tape arrive-t-il dans le champ ?

## Ce que chaque issue décide

| Issue | Lecture | Suite |
|---|---|---|
| tout bon, constats 1 à 4 bons | le moteur marche sur le téléphone | lot N1 : notre plate-forme WPE dans la fenêtre de ZrnMetroCore |
| sans tête manqué, et la passe de diagnostic « sans isolation » répond | l'isolation des processus web ne démarre pas (bubblewrap, seccomp, espaces de noms) | lire `sans-tete/journal.txt` ; correction côté noyau ou système à demander au shell 1 avant N1 |
| sans tête manqué, même sans isolation | le moteur ne démarre pas (bibliothèque, GPU, mémoire) | lire le journal ; N1 attend |
| sans tête bon, écran manqué | la plate-forme Wayland fournie par WPE ne s'entend pas avec ztMETRO (protocole absent) | **pas bloquant** : notre navigateur n'utilise pas cette plate-forme, il dessine dans la fenêtre de ZrnMetroCore ; le journal dit quel protocole manque (utile à R3) |
| écran bon, images rares ou saccadées | coût du rendu à 1440×3040 | mesure à refaire dans N1 avec notre chemin (échelle 3, sous-surface) |
| constats 5 ou 6 mauvais | pincement et clavier absents de la plate-forme Wayland de WPE sous ztMETRO | attendu en partie ; ce sont des pièces de N1 et N2 (contexte de saisie à nous) |

## Relevés de l'étude encore à faire

Le script couvre R4 (cartes DRM, modes), R5 (mémoire, mémoire du GPU des processus du moteur) et R6 (isolation), dans `prerequis-releves.txt` et `processus.txt`. Restent, de la section 8 de l'étude : R2 (`eglinfo`), R3 (`wayland-info`), R7 (MFC), R8 (Angelfish comme point de comparaison, tant qu'il est là), R9 (ouverture des liens), R10 (échelle). Ils sont demandés au shell 1 dans `docs/versions/06-s26-pret.md`.
