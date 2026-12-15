# État du portage

Situation au 15 décembre 2026 au matin. Version installée sur le téléphone : **ztOS 0.6.0 alpha, en cours** (noyau Linux 7.3.7, celui de la 0.6, installé le 15 décembre), installée depuis le PC en gardant les données. **Depuis le 15 décembre : le son pendant les appels marche dans les deux sens** (appel d'essai guidé, allumé par défaut) et **les données mobiles 4G (IPv4) marchent de nouveau pour les applications**. Les lignes du matériel ci-dessous reprennent en partie les essais de la 0.5.3.3 ; là où elles contredisent cette phrase, c'est cette phrase qui vaut.

**Écrit, pas encore allumé** : le noyau de la 0.6 est installé et porte ces pièces éteintes ; chacune s'allume par un essai sur le téléphone : charge rapide et rôle hôte de la prise, appels dans un casque Bluetooth, appareil photo, veille, transfert de fichiers par USB.

**Légende**

- ✅ **Marche** : essayé sur le téléphone, fait ce qu'il doit.
- 🟡 **Partiel** : une partie marche ; la note dit laquelle.
- ⬜ **Pas encore** : pas commencé, ou en cours mais coupé dans la version installée.

## Matériel

| Fonction | État | Notes |
|---|---|---|
| Démarrage | ✅ | Noyau mainline 7.3.7 lancé par uniLoader depuis BOOT ; système dans USERDATA |
| Écran | ✅ | Pilote `bx-decon`, 1440 × 3040, 60 images/s ; image redressée (`pitch_dry=0`) |
| Luminosité | ✅ | Réglage réel de la dalle, manuel |
| Tactile | ✅ | Contrôleur Y771 (`s6sy761`) |
| Boutons | ✅ | Marche, volume ; Bixby : une action au choix pour l'appui simple, le double appui et l'appui long |
| GPU | ✅ | Mali-G76 MP12 par Panfrost (OpenGL ES 3.1) ; le shell rend sur le GPU |
| Son, sortie | 🟡 | DSP ABOX + 2 amplis CS35L40. Deux sorties, choisies dans le bandeau de lecture : « Haut-parleurs » (les deux ensemble, en stéréo) et « Écouteur » (l'écouteur seul). Défaut connu en 0.5.1 : sur « Haut-parleurs », l'écouteur sonne plus fort que le haut-parleur du bas |
| Micro | 🟡 | En appel : le correspondant entend (appel d'essai guidé du 15 décembre 2026). En enregistrement : relevé très faible le 13 décembre 2026, niveau pas encore remesuré |
| Prise jack | ⬜ | |
| Wi-Fi | ✅ | BCM4375 en PCIe (`brcmfmac`) ; une relance automatique si la sonde rate au démarrage |
| Lampe | ✅ | Flash arrière en lampe, dans le centre de notifications |
| Charge | 🟡 | 5 V, 1 500 mA au plus : marche, vérifié sur la 0.5.1. Charge rapide 9 V (AFC, 15 W) : simulation seulement |
| Batterie | ✅ | Jauge, pourcentage et état dans le shell |
| Horloge | ✅ | RTC du PMIC par le pilote du noyau, avec alarme ; elle n'écrit jamais l'heure ; vérifié sur la 0.5.1 : date et heure justes après plusieurs jours éteint |
| Processeur | ✅ | 8 cœurs ; gouverneur de fréquence (DVFS) ; repos C2 sur un cœur, avec garde-fou ; essayé en séance, actif, pas encore revu depuis l'installation de la 0.5.1 |
| Redémarrage, extinction | ✅ | Vers le système, la recovery ou le mode téléchargement |
| Modem | 🟡 | Notre démon `zmodemd`, démarré par défaut ; EFS jamais écrit. En 0.5.3.3 : inscription au réseau 4G, code PIN demandé au déverrouillage, **données mobiles 4G (IPv4)**, **SMS envoyés et reçus**, **appels entrants et sortants** (sonnerie, prise d'appel, raccroché, historique), IMEI par `*#06#`. **Son pendant l'appel : marche dans les deux sens depuis le 15 décembre 2026** (0.6.0, appel d'essai guidé) ; pas de VoLTE (les appels passent sans), pas d'IPv6. **En 0.6.0 (défaut ouvert)** : en 4G seule les applications ne chargent rien (Store, Navigateur) ; en Wi-Fi tout charge. Relevé : inscrit en 4G, route et DNS posés, le ping passe, mais aucune réponse DNS ni TCP n'arrive ; cause recherchée côté démon du modem |
| Bluetooth | 🟡 | Tenu par le noyau (puce BCM4375) : reste allumé, trouve les appareils. Pas encore : connexion d'une enceinte, suppression d'un appareil appairé |
| Appareil photo | ⬜ | Identité des capteurs lue seulement. Coupé dans la 0.5.1 |
| Capteurs | ⬜ | Hub jamais mis sous tension. Coupé dans la 0.5.1 |
| Veille profonde | ⬜ | Un essai réussi, à compléter. Coupée dans la 0.5.1 : écran éteint, le téléphone reste actif et consomme plus qu'Android |
| Vibreur | ✅ | Marche en 0.5.2, allumé par défaut : clavier, navigation, appui long, motifs des appels (longs, courts, saccadés, battement de cœur) |
| Garde de chaleur de la batterie | 🟡 | En 0.5.2.4 : notification et vibration à 45 °C, arrêt propre à 55 °C, et alerte si la garde thermique du processeur ne tourne pas. En 0.6.0, elle lit la vraie sonde de la batterie (la jauge du noyau donnait une valeur figée) ; active sur le téléphone ; essayée sur le PC, pas encore déclenchée sur le téléphone |
| GPS | ⬜ | |
| Empreinte | ⬜ | Son bus est réservé au monde sécurisé |
| NFC | ⬜ | |

## Logiciel

| Fonction | État | Notes |
|---|---|---|
| Shell ztMETRO | ✅ | Accueil à tuiles, liste d'applis (appui long : infos de l'appli), centre de notifications, sélecteur de tâches avec le nom des applis et « tout fermer » |
| Écran de démarrage | 🟡 | Version de ztOS, « based on arch linux arm ». En 0.6.0 : le son de démarrage manquait (joué avant que la sortie des haut-parleurs soit prête) ; corrigé dans la dernière image, pas encore revérifié |
| Langues | ✅ | Français, anglais, anglais (Royaume-Uni), allemand ; formats de date et d'heure, 12 ou 24 h |
| Clavier | ✅ | AZERTY et QWERTY, verrouillage des majuscules, lettres accentuées par appui long |
| Notifications | ✅ | En cartes, distinctes du fond, développables ; un toucher ouvre l'appli |
| Capture d'écran | ✅ | Aperçu, rognage, choix de l'emplacement |
| Verrouillage | ✅ | Glissement, ou code à 6 chiffres (désactivé par défaut). Le code ouvre un petit coffre LUKS2 et n'est enregistré nulle part ; les données du téléphone, elles, ne sont pas chiffrées |
| Menu marche/arrêt | ✅ | Éteindre, redémarrer, redémarrer vers la recovery ou le mode téléchargement |
| Mode d'énergie | ✅ | Réglable dans Paramètres |
| Sons | ✅ | Son et réveil de l'écran au branchement du câble ; sons et sonneries au choix ; son d'essai des curseurs de volume |
| Contrôle de la lecture | ✅ | Ce qui joue, dans le centre de notifications et sur l'écran verrouillé |
| Enregistreur | 🟡 | Appli présente ; limitée par le micro, encore très faible |
| Paramètres | ✅ | Wi-Fi, réseau mobile, affichage, thème, fonds d'écran, sons, langue, à propos (matériel réel du S10) |
| Store | 🟡 | Notre Store, par Flatpak : Brave installé depuis le téléphone ; d'autres applis s'autorisent depuis le Terminal (`ztstore autoriser`). Le catalogue se recharge à la main ; Brave met une vingtaine de secondes à s'ouvrir |
| Téléphone, Messages, Contacts | 🟡 | Applis du portage (0.6.0), installées ; Messages et Contacts lancés une fois sur le téléphone sans plantage, Téléphone tourne dans la session ; fonctions pas encore passées une par une. Appels : toujours sans son. Page du code PIN : quatre emplacements au repos, puis un par chiffre jusqu'à huit (dans la dernière image, pas encore revérifié) |
| Horloge | 🟡 | Appli du portage (0.6.0) : alarmes et minuteurs tenus par un service à part, horloge mondiale, chronomètre ; installée, lancée une fois sans plantage, service lancé à la demande ; fonctions pas encore passées une par une |
| Musique | 🟡 | Appli du portage (0.6.0), installée, lancée une fois sans plantage ; fonctions pas encore passées une par une |
| Galerie | 🟡 | Appli du portage (0.6.0). Marche sur le téléphone : favori, pivoter, retourner, enregistrer, renommer, fond d'écran. **Défauts ouverts** : diaporama qui plante ; « détails » qui fait quitter l'appli ; rognage par à-coups. En faisant défiler des captures en plein écran, elle figeait tout le téléphone quelques secondes : corrigé dans la dernière image, pas encore revérifié |
| Fichiers | 🟡 | Appli du portage (0.6.0), installée, lancée une fois sans plantage ; fonctions pas encore passées une par une |
| Navigateur | 🟡 | Appli du portage (0.6.0), moteur WPE WebKit ; charge des pages en Wi-Fi. **Défauts ouverts** : le clavier ne s'ouvre pas dans les champs d'une page ; touchers en retard ou au mauvais endroit ; défilement saccadé ; mise en page trop espacée ; rien en 4G seule |
| Garde-fous | ✅ | Un pilote qui plante deux fois de suite (GPU, Wi-Fi, son) n'est plus relancé, sans boucle de démarrage ; une coupure de courant ne compte pas ; notification, et déblocage par un geste sur le volet d'arrêt |
| Mises à jour | ⬜ | Celles de ztOS amont sont retirées : elles installeraient des versions qui ne sont pas faites pour le S10 |
| Applis Android (Waydroid) | ⬜ | Binder est dans le noyau de la 0.5.1 ; Waydroid pas essayé |

## Limites connues

- **4G pour les applications** : corrigé le 15 décembre 2026 (mauvaise construction du module du modem dans les premières images de la 0.6). Reste : pas d'IPv6 sur les données mobiles.
- **Autonomie et chaleur** : pas encore de veille ; la batterie se vide plus vite que sous Android et le téléphone chauffe la nuit. La garde de chaleur protège en attendant.
- **Son des appels** : marche dans les deux sens depuis le 15 décembre 2026 (appel d'essai guidé : écouteur, haut-parleur, micro ouvert et coupé) ; à confirmer par l'usage. Pas de VoLTE.
- **Sons de l'interface** : muets pendant la session qui suit un redémarrage brusque ou une réinstallation ; reviennent au redémarrage suivant (cause probable trouvée, pas corrigée).
- **Images non distribuées** : il faut construire soi-même ([installation.md](installation.md)).
