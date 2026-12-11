# ztOS recovery

Situation au 11 décembre 2026 : **en construction**. Le cahier ci-dessous est arrêté. Le programme d'écran existe et dessine les six écrans dans six langues ; il tourne pour l'instant sur le PC, dans des fichiers image. Rien n'est encore installable ; cette page est mise à jour à chaque marche.

## Ce que c'est

Un petit système de secours à nous, sur notre noyau mainline, dans la partition RECOVERY du Galaxy S10. Il démarre même quand ztOS ne démarre plus. Ce n'est ni TWRP ni un dérivé : le programme d'écran, les textes et les actions sont écrits pour ce portage.

## Nom et version

- Nom affiché : **« ztOS <version> recovery »**, par exemple « ztOS 0.5.2 recovery ».
- La version n'est pas écrite en dur. Elle est lue dans l'identité du système installé (`/etc/os-release` de la racine de ztOS). Si le système est illisible, la recovery rappelle la dernière version qu'elle a vue ou installée.

## Entrée

- Combinaison de touches habituelle : volume haut + Bixby + marche.
- Ou, depuis ztOS : redémarrage vers la recovery.

## Les écrans

Fond noir, tuiles plates, police Open Sans allégée, accent bleu canard ; rouge pour ce qui efface.

1. **Choix de la langue.** Petite fenêtre « Choose language » : English, Français, Deutsch, Italiano, Español, Português.
2. **Information et avertissement**, dans la langue choisie : où l'on est, ce qu'on peut y faire, et un encart rouge : « La réinstallation et la remise à zéro effacent des données, sans retour possible. Ces actions doivent être confirmées manuellement. »
3. **Accueil.** En tête : marque, modèle, « ztOS <version> recovery », noyau. Six tuiles :

   | Tuile | Sous-titre | Couleur |
   |---|---|---|
   | redémarrer | vers ztOS | accent |
   | éteindre | arrêt complet | accent |
   | téléchargement | pour Odin | gris |
   | journaux | dernier démarrage | gris |
   | réinstaller ztOS | carte SD ou USB | gris |
   | remise à zéro | efface les données | rouge |

   Dessous : un interrupteur **shell par USB**, éteint par défaut, et l'entrée **informations sur l'appareil**.
4. **Confirmation.** Pour la réinstallation et la remise à zéro : l'écran dit ce qui sera effacé et ce qui reste, rappelle la partition visée, et demande de saisir un mot. Le bouton reste éteint tant que le mot n'est pas complet.
5. **Journaux.** Trois onglets (noyau, système, plantage), en plein écran, en lecture seule ; copie possible par USB.
6. **Informations sur l'appareil.** Lecture seule. Marque, modèle, déclinaison, nom de code, numéro de série, IMEI, processeur, puce graphique, mémoire, stockage (marque, référence, UFS, capacité réelle), contrôleur d'alimentation, puce de charge, Wi-Fi, Bluetooth, modem. Toutes les valeurs sont lues sur le matériel au démarrage, aucune n'est écrite en dur.

Navigation au doigt, ou aux touches : volume pour se déplacer, marche pour valider.

## Les écrans en images

Les six écrans, dans les six langues de départ. Ces images sont produites par le programme lui-même (`scripts/test-zrecovery-b1lte.sh --images`), avec des données d'exemple. Le numéro de série et l'IMEI n'y figurent pas : ils ne s'affichent que sur l'appareil.

Dans l'ordre : choix de la langue, avertissement, accueil, confirmation, journaux, informations sur l'appareil.

**English**

<p>
<img src="recovery/en/1-langue.png" width="130" alt="English, langue">
<img src="recovery/en/2-avertissement.png" width="130" alt="English, avertissement">
<img src="recovery/en/3-accueil.png" width="130" alt="English, accueil">
<img src="recovery/en/4-confirmation.png" width="130" alt="English, confirmation">
<img src="recovery/en/5-journaux.png" width="130" alt="English, journaux">
<img src="recovery/en/6-appareil.png" width="130" alt="English, appareil">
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

**Deutsch**

<p>
<img src="recovery/de/1-langue.png" width="130" alt="Deutsch, langue">
<img src="recovery/de/2-avertissement.png" width="130" alt="Deutsch, avertissement">
<img src="recovery/de/3-accueil.png" width="130" alt="Deutsch, accueil">
<img src="recovery/de/4-confirmation.png" width="130" alt="Deutsch, confirmation">
<img src="recovery/de/5-journaux.png" width="130" alt="Deutsch, journaux">
<img src="recovery/de/6-appareil.png" width="130" alt="Deutsch, appareil">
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

**Español**

<p>
<img src="recovery/es/1-langue.png" width="130" alt="Español, langue">
<img src="recovery/es/2-avertissement.png" width="130" alt="Español, avertissement">
<img src="recovery/es/3-accueil.png" width="130" alt="Español, accueil">
<img src="recovery/es/4-confirmation.png" width="130" alt="Español, confirmation">
<img src="recovery/es/5-journaux.png" width="130" alt="Español, journaux">
<img src="recovery/es/6-appareil.png" width="130" alt="Español, appareil">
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

## Règles

1. Aucune écriture libre, aucun explorateur de partitions : seulement des actions nommées, chacune avec ses contrôles.
2. Les partitions sont trouvées par leur nom, et leur taille est vérifiée avant toute écriture. Aucun chemin de périphérique en dur.
3. La partition EFS n'est jamais écrite.
4. Jamais d'écriture vers les partitions du chargeur de démarrage.
5. Le numéro de série et l'IMEI s'affichent à l'écran, sur l'appareil ; ils ne vont ni dans les journaux, ni dans les copies par USB.
6. Le shell par USB est éteint à chaque démarrage de la recovery.

## Langues

Six langues au départ. Chaque texte existe dans les six, complet et fidèle à la langue. Un essai refuse la construction si un texte manque dans une langue.

## Construction

La recovery est un nouveau profil, `recovery`, de `scripts/build-boot-b1lte.sh`. Il s'appuie sur trois profils qui existent déjà dans ce dépôt :

| Profil existant | Ce qu'il apporte |
|---|---|
| `rescue2c` | écran (`bx-decon`), tactile, touches, tous les cœurs |
| `verrouram` | un programme d'écran lancé depuis l'image, sans pilote de stockage |
| `flash` | stockage en lecture seule ; écriture ouverte sur une seule partition, après un mot explicite |

Le programme d'écran, `zrecovery` (`kernel/beyond1lte/recovery/`), est un programme C sans aucune bibliothèque : il remplit lui-même les contours des caractères, à n'importe quelle taille d'écran, et dessine ses icônes au trait. Les polices (Open Sans, et Source Code Pro pour les journaux, licence OFL) sont embarquées sous une forme réduite à ce qu'il lui faut. Les textes sont dans un seul fichier, `textes.json` ; la construction est refusée si une langue manque pour un texte. L'écran de confirmation a son clavier, à la disposition de la langue choisie.

Un peu de mouvement, sans plus : un écran arrive en glissant et en s'éclairant (180 ms), l'élément sous le doigt s'assombrit, le curseur de l'interrupteur glisse. Les journaux défilent au doigt, ou aux touches de volume après un appui sur marche.

Les informations de l'appareil et la version sont lues par `zr-sys.c` dans l'arbre matériel, `/proc`, `/sys` et l'identité du système installé. Une valeur illisible s'affiche « non lu » : rien n'est deviné.

| Marche | Contenu | État |
|---:|---|---|
| 1 | les six écrans, dessinés dans un fichier image et comparés aux maquettes | fait |
| 2 | les six langues | fait |
| 3 | lecture de la version et des informations de l'appareil | fait sur le PC, à confirmer sur le téléphone |
| 4 | actions sans écriture : redémarrages, journaux, shell USB | cœur fait sur le PC (journaux lus, identifiants masqués) |
| 5 | réinstallation et remise à zéro, en simulation sur un disque en mémoire | en cours : confirmation par un mot et écran de suivi faits ; ztOS passe à des partitions distinctes (système dans SYSTEM, données dans USERDATA), la remise à zéro sera l'effacement de USERDATA |
| 6 | image complète de la recovery, mesurée | en cours : le programme du téléphone (écran et entrées du noyau) et l'outil qui fabrique l'image de RECOVERY sont écrits et essayés sur le PC ; l'assemblage de l'image reste à faire |
| 7 | essai sur le téléphone, sans stockage | à faire |
| 8 | essai avec le stockage en lecture seule | à faire |
| 9 | écriture de la partition RECOVERY ; l'ancienne recovery gardée en fichier | à faire |

Prévue pour la version 0.5.2.
