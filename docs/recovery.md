# ztOS recovery

Situation au 11 décembre 2026 : **en conception**. Le cahier ci-dessous est arrêté, les écrans sont validés sur maquette, la construction commence. Rien n'est encore installable ; cette page sera mise à jour à chaque marche.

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

Le programme d'écran, `zrecovery`, est un programme C qui dessine directement sur l'écran du noyau. La police est transformée en planche de caractères à la construction : aucune bibliothèque de texte sur le téléphone.

| Marche | Contenu | État |
|---:|---|---|
| 1 | les six écrans, dessinés dans un fichier image et comparés aux maquettes | en cours |
| 2 | les six langues | en cours |
| 3 | lecture de la version et des informations de l'appareil | à faire |
| 4 | actions sans écriture : redémarrages, journaux, shell USB | à faire |
| 5 | réinstallation et remise à zéro, en simulation sur un disque en mémoire | à faire |
| 6 | image complète, mesurée contre la taille de la partition | à faire |
| 7 | essai sur le téléphone, sans stockage | à faire |
| 8 | essai avec le stockage en lecture seule | à faire |
| 9 | écriture de la partition RECOVERY ; l'ancienne recovery gardée en fichier | à faire |

Prévue pour la version 0.5.2.
