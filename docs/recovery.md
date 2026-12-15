# ztOS recovery

Situation au 14 décembre 2026 au soir : **ztOS Recovery 1.3 est sur le téléphone de test**, validée à l'écran (titre dégagé de la caméra, cercle du journal, saisie en bas) ; l'écran du modem reste à voir sur le téléphone. Le soir, une 1.3 **reconstruite pour la 0.6** l'a remplacée : l'installation lancée depuis le PC refuse de partir si la recovery est déjà au travail, et des données illisibles ne sont jamais prises pour des données absentes. C'est elle qui a installé la 0.6.0 trois fois de suite, en gardant les données à chaque fois. La 1.1 y a installé ztOS sur le nouveau partitionnement le 12 décembre. Elle démarre, s'utilise au doigt, et a écrit le système et créé les données ; ztOS a démarré ensuite. Aucune image n'est distribuée par ce dépôt : on la construit soi-même. Livrée avec la version 0.5.2 ; ce qui reste à faire est listé plus bas.

## Ce que c'est

Un petit système de secours à nous, sur notre noyau mainline, dans la partition RECOVERY du Galaxy S10. Il démarre même quand ztOS ne démarre plus, et c'est lui qui installe ztOS. Ce n'est ni TWRP ni un dérivé : le programme d'écran, les textes et les actions sont écrits pour ce portage.

L'image de RECOVERY est signée de notre propre clé, qui reste hors du dépôt. Le chargeur de démarrage du téléphone, déverrouillé, l'accepte.

## Éprouvé sur le téléphone le 12 décembre 2026

- **Démarrage et écrans** : les écrans s'affichent comme les maquettes ; les mouvements sont fluides ; les journaux défilent au doigt.
- **Tactile** : réactif et juste, sur tous les écrans ; le clavier de l'écran de confirmation fonctionne, effacement compris.
- **Mode téléchargement** : le bouton y mène en 2 à 3 secondes.
- **Niveau de batterie** en haut de chaque écran, lu sur la jauge du chargeur MAX77705, en lecture seule. L'écran « informations sur l'appareil » donne en plus le courant mesuré, donc ce que consomme la recovery elle-même.
- **Repos de l'écran, pour ménager la batterie** : après une minute sans toucher ni touche, l'écran passe au noir (sur cette dalle OLED, un point noir est un point éteint) et plus rien n'est redessiné. Un toucher n'importe où le rallume aussitôt ; ce premier toucher ne déclenche rien. Jamais de repos pendant une installation.
- **« ztOS Recovery 1.1 »**, en dernière ligne de « informations sur l'appareil » : la recovery a son propre numéro de version, distinct de celui de ztOS.
- **Informations sur l'appareil** lues sur le matériel : marque, modèle, déclinaison, nom de code, processeur, puce graphique, mémoire, stockage, contrôleur d'alimentation, puce de charge, batterie.
- **Installation de ztOS depuis le PC, par le câble USB**, vérifiée tranche par tranche (détail ci-dessous), puis **création des données**.
- **Écran de suivi** pendant le travail, jamais de texte brut en plein écran : le logo de ztOS parcouru par une lumière, comme le rayon d'un scanner, le nom de l'opération (« installation de ztOS ») et l'étape en cours (« copie du système 5 / 11 »). À la fin, le logo s'allume en blanc et un seul bouton apparaît : « redémarrer ». Pas de redémarrage automatique.
- **Contrôle indépendant après l'installation** : l'empreinte (SHA-256) de la partition écrite, relue sur le téléphone, est égale à celle de l'image construite sur le PC.
- **Premier démarrage de ztOS** ensuite, sur le nouveau partitionnement ([partitions.md](partitions.md)).

## Nouveau en 1.3 (sur le téléphone depuis le 14 décembre 2026)

- **Trou de la caméra respecté** : le titre est remonté, l'étiquette et la batterie se placent à gauche du trou (203 × 149 px en haut à droite, plus une marge) ; aucun pixel n'y est dessiné, contrôlé sur les 132 écrans des six langues.
- **Journal et retour derrière un cercle discret en bas à droite**, toujours à la même place ; les boutons se rangent à sa gauche.
- **Confirmation à portée du pouce** : la saisie du mot, les boutons et le clavier sont calés en bas de l'écran, au-dessus de la note ; le vide passe en haut.
- **Le modem dans « informations sur l'appareil »**, lu sans jamais démarrer le modem : nom du modem, version du micrologiciel (lue dans l'en-tête de la partition `radio`, ouverte en lecture seule), révision de la carte, présence et taille des partitions du modem, et état de la copie du NV (« faite » ou « pas encore faite », d'après les noms et tailles des fichiers seulement, jamais leur contenu, qui porte l'IMEI). Pas encore vu sur le téléphone.
- Rien ne change dans l'installation : même mot à saisir, même procédure depuis le PC.

## Nouveau en 1.2 (sur le téléphone du 13 au 14 décembre 2026)

Écrit et essayé sur le PC ; la 1.2 est sur le téléphone, mais ces points n'y ont pas encore servi (prochaine réinstallation) :

- **« Garder mes données »** : un interrupteur sur l'écran de confirmation de la réinstallation, offert seulement si des données de ztOS valides existent, allumé par défaut. Éteint, l'écran annonce l'effacement, et les données sont effacées puis recréées **après** la copie du système.
- **Annuler** pendant « en attente du PC » : retour à l'accueil, tant que rien n'est écrit ; refusé après la première écriture.
- **Journal du travail** ouvert depuis l'écran de suivi, par un cercle toujours présent ; il suit les dernières lignes.
- **Version du système installé dans le titre** (« ztOS 0.5.2 recovery ») : la partition `system`, déjà en lecture seule, est montée en lecture seule le temps de lire son identité, puis démontée.
- **Informations sur l'appareil** : Bluetooth (Broadcom BCM4375) et modem (intégré au processeur) ; numéro de série et IMEI « non disponible » (seul le chargeur de Samsung les donne, et la recovery ne démarre jamais le modem).
- **Shell par USB** (le shell de secours par telnet, sur le câble USB) : **aujourd'hui, il est ouvert d'office** à chaque démarrage de la recovery, et l'interrupteur de l'accueil n'agit pas (voir « Pas encore fait »).

## L'installation, depuis le PC

1. Sur le téléphone : « réinstaller ztOS », puis saisir le mot demandé. L'écran de suivi affiche « en attente du PC ». Rien n'est écrit tant que le PC ne s'est pas connecté.
2. Sur le PC (Linux ou WSL), une seule commande : `bash scripts/flash-systeme.sh IMAGE`. Le script vérifie d'abord que l'image est bien un système ztOS (EROFS, étiquette `ZR_SYS`).
3. Le système est envoyé en tranches de 256 Mio (11 pour l'image actuelle, 2,76 Go). Pour chaque tranche : empreinte calculée par le PC, vérifiée sur le téléphone avant écriture, écriture, puis relecture et nouvelle vérification. La première tranche, celle qui rend le système reconnaissable, est écrite en dernier, après une vérification de tout le reste : un système à moitié écrit ne passe jamais pour un système complet. Après une coupure, on relance la même commande ; les tranches déjà justes sont sautées.
4. Vérification finale de toute la partition, puis les données : gardées si des données de ztOS valides existent déjà, créées sinon.

Durées relevées sur le téléphone de test, première installation : état initial 1 min 15 s ; écriture des 10 tranches 5 min 10 s ; vérification, puis tranche 0, puis vérification finale 2 min 56 s ; effacement des 111 Gio de données et création 29 s ; **11 min 9 s du début à la fin**. Le procédé est éprouvé de bout en bout ; la durée sera mesurée étape par étape avant d'être réduite.

## Les données : création et remise à zéro

- **Création** : la partition USERDATA est effacée, puis l'effacement est relu (il doit ne rendre que des zéros) ; un système de fichiers ext4 `ZR_DATA` est créé à la taille exacte de la partition, avec 1 % de blocs réservés. Fait sur le téléphone le 12 décembre.
- **Remise à zéro** : même effacement relu, même création. Les données de ztOS (comptes, réglages, fichiers) sont perdues ; le système et la recovery restent en place. Au démarrage suivant, ztOS repart de ses réglages par défaut.

## Ce qui n'est jamais écrit

- **EFS** (IMEI, calibration du modem), et les partitions du chargeur de démarrage : jamais ouvertes en écriture. Au démarrage de la recovery, toutes les partitions du téléphone passent en lecture seule (37 disques et partitions sur le téléphone de test).
- Une seule partition est ouverte à la fois, et seulement pour une action nommée : `system` pour l'installation, `userdata` pour les données. Chacune est trouvée par son nom, et sa taille est vérifiée avant chaque écriture. Aucun chemin de périphérique en dur.
- Après l'installation, le relevé du téléphone a montré toutes les partitions revenues en lecture seule, et aucune erreur d'entrée-sortie dans le journal du noyau.

## Pas encore fait

- **Interrupteur « shell par USB »** : écrit et essayé sur le PC, pas encore dans la recovery installée. Une fois installé, le shell par USB sera **fermé à chaque démarrage** de la recovery. Il s'ouvrira par l'interrupteur, ou d'office quand ztOS lui-même aura redémarré en recovery pour une installation depuis le PC (commande `zrecovery-installation`, root ; la demande n'est lue qu'une fois).
- **« copier par USB »** (journaux) : dans la recovery installée, le bouton existe mais ne fait rien. Il est retiré de la prochaine : sans PC qui écoute, la copie ne pourrait pas réussir. Le PC lit les journaux par le shell par USB.
- **Suivi d'une installation lancée depuis le PC** : aujourd'hui, l'écran reste où il était pendant que le PC installe. La prochaine recovery passera d'elle-même à l'écran de suivi (« installation depuis le PC, en gardant les données ») et n'offrira aucune action pendant ce temps.
- **Interrupteur « shell par USB »** dans la prochaine recovery : il montrera l'état réel. Un changement qui n'a pas pris s'affichera « pas modifié » ; sans crochet, l'écran dira « indisponible ».

- **Remise à zéro sur le téléphone** : écrite, et essayée sur le PC sur une partition de la taille réelle, avec le vrai `mke2fs` ; pas encore lancée sur le téléphone. La création des données, qui fait le même travail, l'a été.
- **Carte SD** comme source d'installation : plus tard.
- **Consommation** : seul l'écran est mis au repos ; ce que coûtent les huit cœurs du processeur dans la recovery n'est pas encore mesuré.
- **Entrée par les touches** : volume haut + Bixby + marche, en gardant volume haut et Bixby appuyés jusqu'à l'écran de la recovery ; lâchés trop tôt, le téléphone peut démarrer normalement. Tant qu'Android est installé, chaque démarrage d'Android remet la recovery de Samsung.

## Nom et version

- La recovery elle-même : **ztOS Recovery 1.3**, affiché en dernière ligne de « informations sur l'appareil ». Ce numéro est défini à un seul endroit du code.
- En tête des écrans : « ztOS <version> recovery », par exemple « ztOS 0.5.2 recovery », avec la version lue dans l'identité du système installé (`/etc/os-release`) ; sans système installé lisible, « ztOS recovery ».

## Entrée

- Combinaison de touches : volume haut + Bixby + marche (voir « Pas encore fait » pour la tenue des touches).
- Ou, depuis ztOS : redémarrage vers la recovery.

## Les écrans

Fond noir, tuiles plates, police Open Sans allégée, accent bleu canard ; rouge pour ce qui efface. Niveau de batterie en haut à droite (rouge à 15 % ou moins, « + » en charge).

1. **Choix de la langue.** Petite fenêtre « Choose language » : English, Français, Deutsch, Italiano, Español, Português.
2. **Information et avertissement**, dans la langue choisie : où l'on est, ce qu'on peut y faire, et un encart rouge : « La réinstallation et la remise à zéro effacent des données, sans retour possible. Ces actions doivent être confirmées manuellement. »
3. **Accueil.** En tête : marque, modèle, « ztOS <version> recovery », noyau. Six tuiles :

   | Tuile | Sous-titre | Couleur |
   |---|---|---|
   | redémarrer | vers ztOS | accent |
   | éteindre | arrêt complet | accent |
   | téléchargement | pour Odin | gris |
   | journaux | dernier démarrage | gris |
   | réinstaller ztOS | depuis le PC, par USB | gris |
   | remise à zéro | efface les données | rouge |

   Dessous : un interrupteur **shell par USB** et l'entrée **informations sur l'appareil**.
4. **Confirmation.** Pour la réinstallation et la remise à zéro : l'écran dit ce qui sera effacé et ce qui reste, rappelle la partition visée, et demande de saisir un mot, au clavier de la langue choisie. Depuis la 1.3, la saisie, les boutons et le clavier sont en bas de l'écran. Le bouton reste éteint tant que le mot n'est pas complet.
5. **Journaux.** Trois onglets (noyau, système, plantage), en plein écran, en lecture seule.
6. **Informations sur l'appareil.** Lecture seule. Toutes les valeurs sont lues sur le matériel au démarrage, aucune n'est écrite en dur ; une valeur illisible s'affiche « non lu ». Depuis la 1.3, cinq lignes sur le modem (modem, micrologiciel, révision de la carte, partitions du modem, copie du NV). Dernières lignes : batterie (niveau et courant), version de la recovery.
7. **Suivi.** Pendant une installation ou une remise à zéro : le logo parcouru par une lumière, l'opération, l'étape en cours, et « Ne pas éteindre le téléphone. » ; aucune issue tant que le travail tourne. À la fin : « redémarrer » après une installation ; « retour » et « redémarrer » après une remise à zéro ; « journaux » et « retour » après un échec.

Navigation au doigt, ou aux touches : volume pour se déplacer, marche pour valider.

## Les écrans en images

Les sept écrans, dans les six langues. Ces images sont produites par le programme lui-même, dans sa variante qui dessine dans des fichiers (`kernel/beyond1lte/recovery/zr-image.c` : `screens` pour les six premiers écrans, `work` pour le suivi), avec des données d'exemple : batterie à 78 %, système 0.5.2 dans le titre, recovery 1.3 (images refaites le 14 décembre 2026). Le numéro de série et l'IMEI n'y figurent pas : ils ne s'affichent que sur l'appareil.

Première ligne : choix de la langue, avertissement, accueil, confirmation, journaux, informations sur l'appareil. Seconde ligne, l'écran de suivi : en attente du PC, copie du système, installation terminée, remise à zéro.

**English**

<p>
<img src="recovery/en/1-langue.png" width="130" alt="English, langue">
<img src="recovery/en/2-avertissement.png" width="130" alt="English, avertissement">
<img src="recovery/en/3-accueil.png" width="130" alt="English, accueil">
<img src="recovery/en/4-confirmation.png" width="130" alt="English, confirmation">
<img src="recovery/en/5-journaux.png" width="130" alt="English, journaux">
<img src="recovery/en/6-appareil.png" width="130" alt="English, appareil">
</p>
<p>
<img src="recovery/en/7-suivi-attente.png" width="130" alt="English, suivi, en attente du PC">
<img src="recovery/en/7-suivi-copie.png" width="130" alt="English, suivi, copie du système">
<img src="recovery/en/7-suivi-termine.png" width="130" alt="English, suivi, installation terminée">
<img src="recovery/en/7-suivi-remise-a-zero.png" width="130" alt="English, suivi, remise à zéro">
</p>

**Français**

<p>
<img src="recovery/fr/1-langue.png" width="130" alt="Français, langue">
<img src="recovery/fr/2-avertissement.png" width="130" alt="Français, avertissement">
<img src="recovery/fr/3-accueil.png" width="130" alt="Français, accueil">
<img src="recovery/fr/4-confirmation.png" width="130" alt="Français, confirmation">
<img src="recovery/fr/5-journaux.png" width="130" alt="Français, journaux">
<img src="recovery/fr/6-appareil.png" width="130" alt="Français, appareil">
</p>
<p>
<img src="recovery/fr/7-suivi-attente.png" width="130" alt="Français, suivi, en attente du PC">
<img src="recovery/fr/7-suivi-copie.png" width="130" alt="Français, suivi, copie du système">
<img src="recovery/fr/7-suivi-termine.png" width="130" alt="Français, suivi, installation terminée">
<img src="recovery/fr/7-suivi-remise-a-zero.png" width="130" alt="Français, suivi, remise à zéro">
</p>

**Deutsch**

<p>
<img src="recovery/de/1-langue.png" width="130" alt="Deutsch, langue">
<img src="recovery/de/2-avertissement.png" width="130" alt="Deutsch, avertissement">
<img src="recovery/de/3-accueil.png" width="130" alt="Deutsch, accueil">
<img src="recovery/de/4-confirmation.png" width="130" alt="Deutsch, confirmation">
<img src="recovery/de/5-journaux.png" width="130" alt="Deutsch, journaux">
<img src="recovery/de/6-appareil.png" width="130" alt="Deutsch, appareil">
</p>
<p>
<img src="recovery/de/7-suivi-attente.png" width="130" alt="Deutsch, suivi, en attente du PC">
<img src="recovery/de/7-suivi-copie.png" width="130" alt="Deutsch, suivi, copie du système">
<img src="recovery/de/7-suivi-termine.png" width="130" alt="Deutsch, suivi, installation terminée">
<img src="recovery/de/7-suivi-remise-a-zero.png" width="130" alt="Deutsch, suivi, remise à zéro">
</p>

**Italiano**

<p>
<img src="recovery/it/1-langue.png" width="130" alt="Italiano, langue">
<img src="recovery/it/2-avertissement.png" width="130" alt="Italiano, avertissement">
<img src="recovery/it/3-accueil.png" width="130" alt="Italiano, accueil">
<img src="recovery/it/4-confirmation.png" width="130" alt="Italiano, confirmation">
<img src="recovery/it/5-journaux.png" width="130" alt="Italiano, journaux">
<img src="recovery/it/6-appareil.png" width="130" alt="Italiano, appareil">
</p>
<p>
<img src="recovery/it/7-suivi-attente.png" width="130" alt="Italiano, suivi, en attente du PC">
<img src="recovery/it/7-suivi-copie.png" width="130" alt="Italiano, suivi, copie du système">
<img src="recovery/it/7-suivi-termine.png" width="130" alt="Italiano, suivi, installation terminée">
<img src="recovery/it/7-suivi-remise-a-zero.png" width="130" alt="Italiano, suivi, remise à zéro">
</p>

**Español**

<p>
<img src="recovery/es/1-langue.png" width="130" alt="Español, langue">
<img src="recovery/es/2-avertissement.png" width="130" alt="Español, avertissement">
<img src="recovery/es/3-accueil.png" width="130" alt="Español, accueil">
<img src="recovery/es/4-confirmation.png" width="130" alt="Español, confirmation">
<img src="recovery/es/5-journaux.png" width="130" alt="Español, journaux">
<img src="recovery/es/6-appareil.png" width="130" alt="Español, appareil">
</p>
<p>
<img src="recovery/es/7-suivi-attente.png" width="130" alt="Español, suivi, en attente du PC">
<img src="recovery/es/7-suivi-copie.png" width="130" alt="Español, suivi, copie du système">
<img src="recovery/es/7-suivi-termine.png" width="130" alt="Español, suivi, installation terminée">
<img src="recovery/es/7-suivi-remise-a-zero.png" width="130" alt="Español, suivi, remise à zéro">
</p>

**Português**

<p>
<img src="recovery/pt/1-langue.png" width="130" alt="Português, langue">
<img src="recovery/pt/2-avertissement.png" width="130" alt="Português, avertissement">
<img src="recovery/pt/3-accueil.png" width="130" alt="Português, accueil">
<img src="recovery/pt/4-confirmation.png" width="130" alt="Português, confirmation">
<img src="recovery/pt/5-journaux.png" width="130" alt="Português, journaux">
<img src="recovery/pt/6-appareil.png" width="130" alt="Português, appareil">
</p>
<p>
<img src="recovery/pt/7-suivi-attente.png" width="130" alt="Português, suivi, en attente du PC">
<img src="recovery/pt/7-suivi-copie.png" width="130" alt="Português, suivi, copie du système">
<img src="recovery/pt/7-suivi-termine.png" width="130" alt="Português, suivi, installation terminée">
<img src="recovery/pt/7-suivi-remise-a-zero.png" width="130" alt="Português, suivi, remise à zéro">
</p>

## Règles

1. Aucune écriture libre, aucun explorateur de partitions : seulement des actions nommées, chacune avec ses contrôles.
2. Les partitions sont trouvées par leur nom, et leur taille est vérifiée avant toute écriture. Aucun chemin de périphérique en dur.
3. La partition EFS n'est jamais écrite.
4. Jamais d'écriture vers les partitions du chargeur de démarrage.
5. Le numéro de série et l'IMEI s'affichent à l'écran, sur l'appareil ; ils ne vont ni dans les journaux, ni dans les copies par USB.
6. Le shell par USB sera fermé à chaque démarrage de la recovery, dès que l'interrupteur agira (voir « Pas encore fait »), sauf quand ztOS aura lui-même demandé ce démarrage pour une installation depuis le PC. Aujourd'hui, il est ouvert d'office.

## Langues

Six langues. Chaque texte existe dans les six, complet et fidèle à la langue. Un essai refuse la construction si un texte manque dans une langue.

## Construction

La recovery est le profil `recovery` de `scripts/build-boot-b1lte.sh`. Il s'appuie sur des profils qui existent déjà dans ce dépôt :

| Profil existant | Ce qu'il apporte |
|---|---|
| `rescue2c` | écran (`bx-decon`), tactile, touches, tous les cœurs |
| `recoveryram` | le programme d'écran lancé depuis l'image, sans pilote de stockage (recovery d'essai) |
| `flash` | stockage en lecture seule ; écriture ouverte sur une seule partition, après un mot explicite |

Ce que le profil `recovery` ajoute : le pilote UFS, le verrou des partitions (`zufs`), l'écriture du système (`zflash`, mot `ecrire-system`), les données (`zdata`), et un `mke2fs` statique construit depuis les sources officielles d'e2fsprogs 1.47.4 (signatures vérifiées). L'image de RECOVERY est faite par `scripts/mkrecovery-b1lte.py`, puis signée avec `avbtool`.

Le programme d'écran, `zrecovery` (`kernel/beyond1lte/recovery/`), est un programme C sans aucune bibliothèque : il remplit lui-même les contours des caractères, à n'importe quelle taille d'écran, et dessine ses icônes et le logo au trait. Les polices (Open Sans, et Source Code Pro pour les journaux, licence OFL) sont embarquées sous une forme réduite à ce qu'il lui faut. Les textes sont dans un seul fichier, `textes.json`. Un peu de mouvement, sans plus : un écran arrive en glissant et en s'éclairant (180 ms), l'élément sous le doigt s'assombrit, le curseur de l'interrupteur glisse.

Les informations de l'appareil, la batterie et la version sont lues par `zr-sys.c` dans l'arbre matériel, `/proc`, `/sys` et la jauge de la batterie. Rien n'est deviné.

| Marche | Contenu | État |
|---:|---|---|
| 1 | les écrans, dessinés dans un fichier image et comparés aux maquettes | fait |
| 2 | les six langues | fait |
| 3 | lecture de la version et des informations de l'appareil | fait en partie sur le téléphone (numéro de série, IMEI, Wi-Fi, Bluetooth, modem et version du système : à faire) |
| 4 | actions sans écriture : redémarrages, journaux | fait ; mode téléchargement éprouvé sur le téléphone |
| 5 | installation et remise à zéro | installation et création des données : faites sur le téléphone ; remise à zéro : essayée sur le PC |
| 6 | image complète de la recovery | faite (67,6 Mo, dont 41,9 Mio libres dans la partition) |
| 7 | essai sur le téléphone, sans stockage | fait |
| 8 | essai avec le stockage en lecture seule | fait |
| 9 | écriture de la partition RECOVERY | faite, par Odin |

Prévue pour la version 0.5.2.
