# État du portage

Situation au 13 décembre 2026. Version installée sur le téléphone : **ztOS 0.5.2.4 alpha** (noyau Linux 7.3.7), depuis le 13 décembre 2026. Les lignes qui disent « vérifié sur la 0.5.1 » n'ont pas encore été revues sur la 0.5.2. Ce qui a changé de version en version : [CHANGELOG.md](../CHANGELOG.md).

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
| Micro | 🟡 | Pilote actif dans l'image et essayé en séance (+24 dB), mais aucune source n'apparaît dans PipeWire : l'Enregistreur n'enregistre rien |
| Prise jack | ⬜ | |
| Wi-Fi | ✅ | BCM4375 en PCIe (`brcmfmac`) ; une relance automatique si la sonde rate au démarrage |
| Lampe | ✅ | Flash arrière en lampe, dans le centre de notifications |
| Charge | 🟡 | 5 V, 1 500 mA au plus : marche, vérifié sur la 0.5.1. Charge rapide 9 V (AFC, 15 W) : simulation seulement |
| Batterie | ✅ | Jauge, pourcentage et état dans le shell |
| Horloge | ✅ | RTC du PMIC par le pilote du noyau, avec alarme ; elle n'écrit jamais l'heure ; vérifié sur la 0.5.1 : date et heure justes après plusieurs jours éteint |
| Processeur | ✅ | 8 cœurs ; gouverneur de fréquence (DVFS) ; repos C2 sur un cœur, avec garde-fou ; essayé en séance, actif, pas encore revu depuis l'installation de la 0.5.1 |
| Redémarrage, extinction | ✅ | Vers le système, la recovery ou le mode téléchargement |
| Modem | 🟡 | Notre démon `zmodemd`, démarré par défaut ; EFS jamais écrit. En 0.5.2.4 : inscription au réseau 4G et saisie du code PIN dans les Paramètres, avec l'état réel de la SIM au centre de contrôle. Données, SMS et appels pas encore. Interface prête (choix du réseau, barre d'état) |
| Bluetooth | ✅ | Tenu par le noyau (puce BCM4375). Marche en 0.5.2.4 : reste allumé, trouve les appareils |
| Appareil photo | ⬜ | Identité des capteurs lue seulement. Coupé dans la 0.5.1 |
| Capteurs | ⬜ | Hub jamais mis sous tension. Coupé dans la 0.5.1 |
| Veille profonde | ⬜ | Un essai réussi, à compléter. Coupée dans la 0.5.1 : écran éteint, le téléphone reste actif et consomme plus qu'Android |
| Vibreur | ✅ | Marche en 0.5.2, allumé par défaut : clavier, navigation, appui long, motifs des appels (longs, courts, saccadés, battement de cœur) |
| Garde de chaleur de la batterie | 🟡 | En 0.5.2.4 : notification et vibration à 45 °C, arrêt propre à 55 °C, et alerte si la garde thermique du processeur ne tourne pas ; essayée sur le PC, pas encore déclenchée sur le téléphone |
| GPS | ⬜ | |
| Empreinte | ⬜ | Son bus est réservé au monde sécurisé |
| NFC | ⬜ | |

## Logiciel

| Fonction | État | Notes |
|---|---|---|
| Shell ztMETRO | ✅ | Accueil à tuiles, liste d'applis (appui long : infos de l'appli), centre de notifications, sélecteur de tâches avec le nom des applis et « tout fermer » |
| Écran de démarrage | ✅ | « ZT Metro OS 0.5.1 », « Basé sur Arch Linux ARM » |
| Langues | ✅ | Français, anglais, anglais (Royaume-Uni), allemand ; formats de date et d'heure, 12 ou 24 h |
| Clavier | ✅ | AZERTY et QWERTY, verrouillage des majuscules, lettres accentuées par appui long |
| Notifications | ✅ | En cartes, distinctes du fond, développables ; un toucher ouvre l'appli |
| Capture d'écran | ✅ | Aperçu, rognage, choix de l'emplacement |
| Verrouillage | ✅ | Glissement, ou code à 6 chiffres (désactivé par défaut). Le code ouvre un petit coffre LUKS2 et n'est enregistré nulle part ; les données du téléphone, elles, ne sont pas chiffrées |
| Menu marche/arrêt | ✅ | Éteindre, redémarrer, redémarrer vers la recovery ou le mode téléchargement |
| Mode d'énergie | ✅ | Réglable dans Paramètres |
| Sons | ✅ | Son et réveil de l'écran au branchement du câble ; sons et sonneries au choix ; son d'essai des curseurs de volume |
| Contrôle de la lecture | ✅ | Ce qui joue, dans le centre de notifications et sur l'écran verrouillé |
| Enregistreur | 🟡 | Appli présente ; n'enregistre rien tant que le micro manque |
| Paramètres | ✅ | Wi-Fi, réseau mobile, affichage, thème, fonds d'écran, sons, langue, à propos (matériel réel du S10) |
| Store | ✅ | Installe des paquets Arch Linux ARM (Firefox essayé) |
| Garde-fous | ✅ | Un pilote qui plante deux fois de suite (GPU, Wi-Fi, son) n'est plus relancé, sans boucle de démarrage ; une coupure de courant ne compte pas ; notification, et déblocage par un geste sur le volet d'arrêt |
| Mises à jour | ⬜ | Celles de ztOS amont sont retirées : elles installeraient des versions qui ne sont pas faites pour le S10 |
| Applis Android (Waydroid) | ⬜ | Binder est dans le noyau de la 0.5.1 ; Waydroid pas essayé |

## Limites connues

- **Autonomie** : sans veille profonde, la batterie se vide plus vite que sous Android.
- **Pas encore de téléphonie** : le modem s'inscrit au réseau 4G, mais les données mobiles, les SMS et les appels ne sont pas encore écrits.
- **Images non distribuées** : il faut construire soi-même ([installation.md](installation.md)).
