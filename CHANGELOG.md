# Changelog

Ce qui a changé à chaque version du portage pour le Galaxy S10, la plus récente en premier. La date est celle de l'installation sur le téléphone de test. Les numéros à quatre chiffres (0033…) sont ceux des correctifs de ztMETRO, dans `devices/samsung-beyond1lte/patches/ztmetro/`.

- **Added** : ce qui n'existait pas avant.
- **Changed** : ce qui marche autrement.
- **Fixed** : ce qui était cassé.

## [0.6.0 alpha, en cours] - 2026-12-15

**Mise à jour du 15 décembre 2026 (nuit)** : noyau de la 0.6 installé (Linux 7.3.7, construction `#119`) avec une nouvelle construction de la recovery ; quatre images de plus (d à g), toujours depuis le PC en gardant les données.

- **Added** : **son pendant les appels, dans les deux sens** (écouteur, haut-parleur, micro ouvert et coupé), vérifié étape par étape pendant un appel d'essai guidé, allumé par défaut ; commandes `ztstore autoriser`, `retirer`, `depot ajouter`, `depot retirer`, `liste` pour ouvrir le Store depuis le Terminal ; LocalSend permis dans le Store.
- **Fixed** : **données mobiles 4G pour les applications** (les premières images de la 0.6 portaient une mauvaise construction du module du modem ; un contrôle de la construction la refuse désormais) ; sortie du son en appel à l'écouteur et non au haut-parleur du bas ; bouton haut-parleur qui coupait le son ; micros qui ne s'allumaient pas en appel (alimentation de la puce des micros posée avant eux) ; installation depuis le PC : trois cas rares où « garder les données » pouvait quand même effacer, trouvés à la relecture avant toute installation réelle.
- **Changed** : recovery : shell par USB **fermé par défaut**, ouvert de lui-même seulement quand ztOS a demandé l'installation ; bouton « copier par USB » des journaux retiré (il n'avait pas de code) ; tout échec d'une action est dit à l'écran. Paramètres : quatre réglages sans effet retirés.
- **Problèmes connus** : sons de l'interface muets pendant la session qui suit un redémarrage brusque ou une réinstallation (cause probable trouvée, pas corrigée) ; corrections de la Galerie et du Navigateur installées mais pas revérifiées sur le téléphone ; Brave lent à s'ouvrir ; pas d'IPv6 sur les données mobiles ; catalogue du Store à recharger à la main.

Ce qui suit décrit les premières images, du 14 décembre au soir ; les « problèmes connus » de ce soir-là qui sont corrigés depuis sont dits ci-dessus.

Premières images de la 0.6 (trois de suite, la dernière à 21 h), installées sur le téléphone de test le 14 décembre au soir, **depuis le PC, en gardant les données** (dossier personnel, réglages et témoins comptés avant et après chaque installation : rien de perdu). Le noyau est encore celui de la 0.5.3.3 (Linux 7.3.7) : les pièces de la 0.6 qui demandent un nouveau noyau sont écrites, pas encore allumées ; ce noyau est construit (pièces éteintes par défaut), pas encore installé. La 0.6 continue : cette section décrit ce qui tourne ce soir, défauts compris.

### Added
- **Applications du portage**, écrites pour ztOS, sur des pièces communes (cercles d'action, menus, base de données) : **Téléphone**, **Messages** (fil sans plafond, brouillon gardé, recherche dans tous les messages), **Contacts**, **Horloge** (alarmes et minuteurs tenus par un service à part, horloge mondiale, chronomètre), **Musique**, **Galerie**, **Fichiers**, **Store** (Flatpak) et **Navigateur** (moteur WPE WebKit). Installées sur le téléphone, chacune lancée une fois : aucune n'a planté (de 93 à 173 Mo de mémoire) ; Galerie et Navigateur ont des défauts ouverts (ci-dessous).
- **Installation depuis le PC en gardant les données**, par la recovery reconstruite pour la 0.6 : l'installation refuse de partir si la recovery est déjà au travail ; des données illisibles ne sont jamais prises pour des données absentes.

### Changed
- La garde de chaleur de la batterie lit la vraie sonde de la batterie (la jauge du noyau donnait une valeur figée).
- Angelfish et Qt ne sont plus dans l'image : le Navigateur les remplace.

### Problèmes connus (vus sur le téléphone ce soir)
- **4G pour les applications** : en 4G seule, le Store et le Navigateur ne chargent rien ; en Wi-Fi, tout charge en quelques secondes. Relevé : modem inscrit, route et DNS posés, le ping passe, mais les réponses DNS et TCP n'arrivent jamais. Cause recherchée côté démon du modem.
- **Galerie** : le diaporama plante ; « détails » fait quitter l'appli ; le rognage avance par à-coups ; « ajouter à un album » ne confirme rien. En faisant défiler des captures d'écran en plein écran, elle figeait tout le téléphone quelques secondes : corrigé dans la dernière image, pas encore revérifié.
- **Navigateur** : le clavier ne s'ouvre pas quand on touche un champ d'une page ; des touchers arrivent en retard ou au mauvais endroit ; défilement saccadé ; mise en page trop espacée.
- **Son de démarrage** : il manquait (joué avant que la sortie des haut-parleurs soit prête) ; corrigé dans la dernière image, pas encore revérifié.
- Page du code PIN de la SIM : six emplacements fixes ; elle en montre maintenant quatre au repos, puis un de plus par chiffre jusqu'à huit. La tuile d'Angelfish restait sur l'accueil, l'appli retirée. Corrigés dans la dernière image, pas encore revérifiés.
- **Écrit, pas encore allumé** (noyau de la 0.6, construit, pas encore installé) : son pendant les appels, améliorations de la charge, casque, appareil photo, veille. Le son des appels reste coupé, le micro très faible, et le téléphone chauffe la nuit faute de veille (la garde de chaleur protège en attendant).

## [0.5.3.3] - 2026-12-14

Nouveau noyau de la série 0.5.3 (toujours Linux 7.3.7 : module du modem avec le chemin des paquets de données, Bluetooth complété pour `bluetoothd`), puis trois images. La 0.5.3.2 a été installée sur le téléphone de test le 13 décembre au soir, la 0.5.3.3 le 14 : elles sont réunies ici. Ce qui suit est éprouvé sur le téléphone, sauf mention contraire.

### Added
- **Données mobiles 4G** (IPv4) par notre démon `zmodemd` : adresse, route et DNS de l'opérateur. IPv6 : pas encore.
- **SMS** envoyés et reçus dans Messages ; compteur de caractères juste pour les caractères étendus de l'alphabet GSM (0131).
- **Appels entrants et sortants** : sonnerie, prise d'appel, raccroché, historique des appels (0120, 0121). Ils passent sans VoLTE. **Pas encore de son pendant l'appel** : on ne s'entend pas.
- **IMEI par `*#06#`**, lu sur le modem, jamais écrit dans les journaux.
- **Code PIN de la SIM au déverrouillage** : une page ordinaire, ouverte après le déverrouillage, avec le clavier et un bouton « plus tard » toujours visible (0127).
- **ztOS Recovery 1.3** : titre et batterie dégagés du trou de la caméra ; journal et retour derrière un cercle en bas à droite ; saisie de confirmation, boutons et clavier calés en bas, à portée du pouce ; dans « informations sur l'appareil », le modem, son micrologiciel, la révision de la carte, les partitions du modem et l'état de la copie du NV, lus sans démarrer le modem, sans IMEI. Validée à l'écran sur le téléphone ; l'écran du modem reste à voir. [docs/recovery.md](docs/recovery.md).
- Écran de démarrage : « ztOS 0.5.3.3 », « based on arch linux arm » (0119). L'appli « Messagerie » s'appelle « Messages » (0123) ; le brouillon d'un envoi raté est gardé (0122).

### Changed
- Fin d'appel sans son (0132) : le son joué jusque-là était le signal « numéro non attribué ». Les sons « occupé » et « appel coupé » restent.

### Fixed
- Bluetooth : l'état est gardé d'un démarrage à l'autre, le téléphone n'est jamais visible d'office, un échec est dit (0126).
- Les noms des contacts et du réseau ne passent plus par la traduction (0124) ; dans Messages, « réessayer » renvoie directement le message (0125).

### Problèmes connus
- Pas de son pendant les appels, micro très faible : prévu pour la 0.5.3.4.
- Bluetooth : les enceintes ne se connectent pas encore, et un appareil appairé ne se supprime pas.
- Pas encore de veille : le téléphone chauffe la nuit. La garde de chaleur protège en attendant.

## [0.5.2.4] - 2026-12-13

Corrections de l'image seule, sur le noyau de la 0.5.2 (noyau inchangé). Les images 0.5.2.1 à 0.5.2.4 ont été installées sur le téléphone de test le même jour : elles sont réunies ici. Ce qui suit est éprouvé sur le téléphone, sauf mention contraire.

### Added
- **Code PIN de la SIM** : saisi dans Paramètres > réseau cellulaire + SIM, avec les essais restants ; état réel de la SIM au centre de contrôle (code PIN ou PUK demandé, bloquée, absente, pas encore lue).
- **Modem** : première inscription au réseau 4G, avec le point d'accès d'attache choisi d'après la carte. Données mobiles, SMS et appels : pas encore.
- **Garde de chaleur de la batterie** : notification et vibration à 45 °C, rappel toutes les 5 minutes ; arrêt propre à 55 °C, avec un message juste avant. Elle signale aussi si la garde thermique du processeur ne tourne pas. Essayée sur le PC ; pas encore déclenchée sur le téléphone.
- Numéro de version à une seule source : l'image porte 0.5.2.N et refuse d'être construite pour un autre noyau que celui prévu.

### Fixed
- **Bluetooth** : reste allumé et trouve les appareils.
- Modem : copie de NV faite seule au premier démarrage (EFS jamais écrit).
- Modem : plus de redémarrage juste après le code PIN (la carte se reverrouillait).

### Problèmes connus
- Le téléphone chauffe la nuit : pas encore de veille. La garde de chaleur protège en attendant.
- Micro très faible, haut-parleurs un peu faibles.

## [0.5.2] - 2026-12-13

Noyau 7.3.7. Installée sur le téléphone de test le 13 décembre 2026, par notre recovery ; contrôlée le même jour (système en lecture seule, données à part, aucune unité en échec). Ce qui suit est éprouvé sur le téléphone, sauf mention contraire.

### Added
- **ztOS Recovery 1.2**, notre propre recovery, dans la partition RECOVERY : tactile, six langues, niveau de batterie sur chaque écran, écran au noir après une minute sans personne (un toucher le rallume), mode téléchargement. La 1.1 a installé ztOS sur le nouveau partitionnement le 12 décembre ; la 1.2 est sur le téléphone depuis le 13. Nouveau en 1.2, écrit et essayé sur le PC, pas encore servi sur le téléphone : interrupteur **« garder mes données »** à la réinstallation, bouton « annuler » pendant l'attente du PC, journal du travail ouvert depuis l'écran de suivi, version du système installé dans le titre. Shell de secours par USB : il est **ouvert d'office** à chaque démarrage de la recovery ; l'interrupteur de l'accueil n'agit pas encore (correction du 14 décembre 2026 : cette ligne disait à tort « éteint par défaut »). Détail : [docs/recovery.md](docs/recovery.md).
- **Bluetooth** tenu par le noyau : la puce BCM4375 démarre. **Ne marche pas encore** : `hci0` apparaît, mais une fois allumé dans les Paramètres il se coupe seul après 10 à 15 s ; la recherche ne trouve aucun appareil et le S10 n'est vu par aucun. Cause recherchée.
- **Vibreur** : marche, allumé par défaut (clavier, navigation, appui long, motifs des appels : longs, courts, saccadés, battement de cœur).
- **Modem** : notre démon `zmodemd`, dans l'image, démarré par défaut ; EFS jamais écrit. Il démarre et voit le réseau (20801), mais ne s'inscrit pas tant que la SIM attend son code PIN, que ztOS ne sait pas encore demander.
- Chaque fonction allumée par défaut (Bluetooth, vibreur, modem, micro, codec) se coupe sans rien reconstruire, par un témoin `*.off` dans `/var/lib/ztos`, qui l'emporte toujours.
- Installation de ztOS **depuis la recovery**, par le PC en USB (`scripts/flash-systeme.sh`) : tranches de 256 Mio vérifiées avant et après écriture, première tranche en dernier, reprise après coupure, vérification finale ; empreinte de la partition relue sur le téléphone égale à celle de l'image. Écran de suivi : le logo de ztOS parcouru par une lumière et l'étape en cours.
- Données de ztOS (`ZR_DATA`) créées par la recovery : effacement relu, puis ext4 à la taille de la partition. Remise à zéro : écrite, essayée sur le PC seulement.
- Notre propre `vbmeta` (`scripts/mkvbmeta-b1lte.sh`) : vérification désactivée, signé de notre clé, 4 096 octets.

### Changed
- **Nouveau partitionnement** : système en EROFS, en lecture seule, dans `system` ; données dans `userdata` ; micrologiciels lus dans la partition `vendor` de Samsung. Installation depuis la ROM d'origine de Samsung au lieu d'une ROM tierce. Détail : [docs/partitions.md](docs/partitions.md).

### Problèmes connus
- Le Store ne peut plus installer de paquets dans le système, en lecture seule (magasin à repenser).
- Micro : toujours aucune source dans PipeWire, comme en 0.5.1.
- Modem : au premier démarrage, le démon s'arrête faute de copie de NV (calibration du modem, lue dans EFS) ; corrigé pour la prochaine image (copie faite seule, EFS mis en lecture seule, empreinte comparée avant et après).
- SIM posée téléphone allumé : il faut redémarrer ; prise en compte à chaud prévue en 0.6.
- Dans la recovery : numéro de série et IMEI « non disponible » (seul le chargeur de Samsung les donne).

## [0.5.1] - 2026-12-08

Version corrective de la 0.5. Noyau 7.3.7.

### Added
- Lampe : le flash arrière, dans le centre de notifications.
- Pilote RTC du noyau, avec son alarme ; il n'écrit jamais l'heure.
- Gouverneur de fréquence du processeur (DVFS) et repos C2 d'un cœur, chacun avec un garde-fou.
- Micros activés dans l'image.
- Interface (0051 à 0070) : bouton Bixby (double appui, appui long, ouverture d'une appli), lettres accentuées au clavier, « tout fermer » dans le sélecteur de tâches, sonneries sur une page à elle, textes de l'écran de démarrage, choix du réseau mobile et barre d'état du réseau (prêts pour le modem).

### Changed
- L'image est redressée d'office (`pitch_dry=0`).
- Bus USI10 activé dès le démarrage.

### Fixed
- Les huit écarts relevés sur la 0.5.

### Problème connu
- Micro : aucune source dans PipeWire, l'Enregistreur n'enregistre rien.

## [0.5] - 2026-12-06

### Added
- Notifications en cartes (0036), capture d'écran avec aperçu et rognage (0037), appui long dans la liste des applis (0038), verrouillage des majuscules (0040).
- Son et réveil de l'écran au branchement du câble (0044), sons au choix (0049).
- Langues : allemand et anglais (Royaume-Uni), formats de date et d'heure (0045).
- Contrôle de la lecture (0046) et appli Enregistreur (0047).
- Nom des applis dans le sélecteur de tâches (0034), son d'essai des curseurs de volume (0035).

### Changed
- Garde-fous du GPU, du Wi-Fi et du son (0033) : blocage seulement après deux échecs de suite, une coupure de courant ne compte pas, notification, déblocage par un geste sur le volet d'arrêt.
- « Barre de navigation » rangée dans « thème » (0039).

### Fixed
- Luminosité réelle (régression de la 0.4.5).

## [0.4.5] - 2026-12-04

### Added
- Fonds d'écran (accueil et verrouillage), réglages du toucher et des listes, moniteur de ressources, réglages du Wi-Fi (0026 à 0032).
- Bouton Bixby avec une action au choix (0032).

### Changed
- Charge réelle d'office (5 V, 1 500 mA au plus).
- Luminosité réelle d'office.

### Problèmes connus
- Luminosité en régression ; garde-fous bloqués après une coupure de courant (corrigés en 0.5).

## [0.4.4] - 2026-12-04

### Added
- Code de verrouillage à 6 chiffres (0021).
- Mode d'énergie (0022, 0023).
- Menu marche/arrêt : éteindre, redémarrer, recovery, mode téléchargement (0024).
- Redémarrage par le registre `SWRESET`.

### Changed
- Luminosité réelle, en simulation.

### Fixed
- Erreur à chaque extinction (`RLIMIT_MEMLOCK`, écart de la 0.4.3).

## [0.4.3] - 2026-12-04

### Added
- Horloge (RTC), en simulation.
- Redémarrage vers la recovery et le mode téléchargement (`reboot-mode`).
- Correctifs 0014 à 0018.

### Changed
- Affichage par `bx-decon` : 60 images/s au lieu de 30.

## [0.4.2] - 2026-12-02

### Changed
- Noyau Linux 7.3.7 au lieu de 7.1.0.
- Un noyau autre que celui de l'image ne bloque plus le son.

## [0.4.1] - 2026-11-26

### Added
- Heure réglée à l'arrivée du réseau.
- Correctifs 0012 et 0013.

### Changed
- GPU et son activés d'office.

## [0.4] - 2026-11-24

### Added
- GPU : Mali-G76 par Panfrost.
- Son : haut-parleur et écouteur.

### Changed
- Utilisateur `metro` au lieu de `alarm`.

### Fixed
- Store (0009 à 0011).

## [0.3] - 2026-11-24

### Added
- Wi-Fi au démarrage.
- Correctif 0007, et les finitions de la 0.2.2 (0006), jamais installée seule.

## [0.2.1] - 2026-11-23

### Added
- Français (0005).

## [0.2] - 2026-11-23

### Added
- Batterie réelle.
- Matériel réel dans Paramètres.

## [0.1] - 2026-11-22

### Added
- ztOS démarre sur le Galaxy S10 : noyau mainline, shell ztMETRO.
- Noms ztOS, anglais, heure hors de l'encoche.
