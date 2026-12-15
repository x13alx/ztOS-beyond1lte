# ztOS for the Galaxy S10 (beyond1lte)

**In English.** An unofficial, community port of [ztOS](https://github.com/Zerone-Laboratories/ztOS), Zerone Laboratories' phone OS (the ztMETRO shell, with the look and motion of Windows Phone 8.1, on Arch Linux ARM and mainline Linux), to the **Samsung Galaxy S10 SM-G973F** (`beyond1lte`, Exynos 9820). It builds on the Galaxy S10 5G port [omonullOS](https://github.com/urinbayevoff/omonullos-beyondx), which runs on the same SoC.

Current version: **0.6.0 alpha, in progress** (Linux 7.3.7, **the 0.6 kernel, installed on 15 December 2026**), on the test phone since the evening of 14 December 2026: seven successive images, each installed **from a PC, keeping the user's data** (counted before and after each time: nothing lost). It brings the port's own applications: Phone, Messages, People, Clock, Music, Photos, Files, Store and Browser. **New on 15 December: call audio works in both directions** (earpiece and loudspeaker, microphone open and muted), checked step by step during a guided test call and now switched on by default; everyday calls still have to confirm it. **Mobile data (4G, IPv4) works again** for applications (the first 0.6 images carried the wrong build of the modem module). The Store installs Flatpak applications (Brave was installed from it on the phone) and more can be allowed from the terminal (`ztstore autoriser ID`). **Open defects**: after an abrupt restart or a reinstall, the interface sounds stay silent until the next restart (probable cause found, no fix yet); fixes for Photos (details, slideshow, cropping) and for the Browser (keyboard in web forms, taps, scrolling) are installed but not re-checked on the phone yet; Brave takes about 22 s to start; no IPv6 on mobile data; the Store catalogue has to be reloaded by hand. **Written but not switched on yet**: fast charging and USB host role, calls in a Bluetooth headset, camera, sleep, file transfer over USB. Still from 0.5.3.3 (not all re-checked on 0.6.0): display (60 fps), touch, buttons, GPU (Panfrost), loudspeakers and earpiece, Wi-Fi, torch, charging (5 V), battery, RTC, CPU frequency scaling, reboot and power-off, vibration, SMS (send and receive), SIM PIN code at unlock, `*#06#`; no sleep yet (a battery heat guard protects the phone). No images are distributed: you build your own. The documentation is in French: [state of the port](docs/etat.md), [changelog](CHANGELOG.md), [installation](docs/installation.md).

Since 0.5.2: **[ztOS Recovery](docs/recovery.md)** (a new build installed on 15 December 2026), the port's own recovery (touch, six languages, battery level, installs ztOS from a PC over USB with every piece verified, "keep my data" switch, modem details read without starting the modem; its USB shell is closed by default and opens by itself only when ztOS has asked for an installation), and a **[new partition layout](docs/partitions.md)**: a read-only system in `system`, user data in `userdata`, installed on top of Samsung's stock firmware with our own `vbmeta`.

> ⚠️ Experimental, alpha. Installing wipes the phone's user data, needs an unlocked bootloader, and can brick the device if done wrong. No warranty ([LICENSE](LICENSE)).

## Preview

Every picture here is drawn by the code itself on a test bench, from invented data (made-up people, and numbers from the French regulator's ranges reserved for fiction); none is a capture of a phone.

### The interface

The ztMETRO shell with this port's patches: the lock screen, Start, the notification centre with its quick actions, and Settings.

<p>
<img src="docs/apercu/en/interface-verrouillage.png" width="180" alt="Lock screen">
<img src="docs/apercu/en/interface-accueil.png" width="180" alt="Start">
<img src="docs/apercu/en/interface-notifications.png" width="180" alt="Notification centre">
<img src="docs/apercu/en/interface-parametres.png" width="180" alt="Settings, theme">
</p>

### 0.6.0, in progress

The applications of 0.6, drawn on the test bench (these pictures are not captures). They are **installed on the test phone since the evening of 14 December 2026**, with the open defects listed above.

| | |
|---|---|
| Phone | ![Phone](docs/apercu/en/06-telephone.png) |
| Messages | ![Messages](docs/apercu/en/06-messages.png) |
| People | ![People](docs/apercu/en/06-contacts.png) |
| Clock | ![Clock](docs/apercu/en/06-horloge.png) |
| Music | ![Music](docs/apercu/en/06-musique.png) |
| Photos | ![Photos](docs/apercu/en/06-galerie.png) |
| Files | ![Files](docs/apercu/en/06-fichiers.png) |
| Browser | ![Browser](docs/apercu/en/06-navigateur.png) |

### The design system

The building blocks shared by every application of the port (circles, grids, wheels, PIN pad, colours), dark and light, drawn on the test bench.

![The design system](docs/apercu/systeme-de-design.png)

---

## En français

**Portage communautaire et non officiel de ztOS pour le Samsung Galaxy S10 (SM-G973F, `beyond1lte`, Exynos 9820).**

ztOS est un système pour téléphone créé par [Zerone Laboratories](https://github.com/Zerone-Laboratories/ztOS) : le shell **ztMETRO**, inspiré de Windows Phone 8.1, sur Arch Linux ARM et un noyau Linux mainline. Ce dépôt n'est pas le projet ztOS lui-même. Il contient ce qu'il faut pour le faire tourner sur un Galaxy S10 : noyau, device tree, pilotes, couche appareil, correctifs du shell et scripts de construction.

> ⚠️ **Projet expérimental, en version alpha.** L'installation efface les données du téléphone, demande un bootloader déverrouillé et peut rendre l'appareil inutilisable en cas de mauvaise manipulation. Aucune garantie (voir [LICENSE](LICENSE)).

## Aperçu

Toutes ces images sont dessinées par le code lui-même sur un banc d'essai, à partir de données inventées (personnes inventées, numéros des tranches réservées à la fiction) ; aucune n'est une capture d'un téléphone.

### L'interface

Le shell ztMETRO avec les correctifs de ce portage : l'écran de verrouillage, l'accueil, le centre de notifications et ses actions rapides, les Paramètres.

<p>
<img src="docs/apercu/fr/interface-verrouillage.png" width="180" alt="Écran de verrouillage">
<img src="docs/apercu/fr/interface-accueil.png" width="180" alt="Accueil">
<img src="docs/apercu/fr/interface-notifications.png" width="180" alt="Centre de notifications">
<img src="docs/apercu/fr/interface-parametres.png" width="180" alt="Paramètres, le thème">
</p>

### 0.6.0, en cours

Les applications de la 0.6, dessinées sur le banc d'essai (ces images ne sont pas des captures). Elles sont **installées sur le téléphone de test depuis le 14 décembre 2026 au soir**, avec les défauts ouverts dits plus bas.

| | |
|---|---|
| Téléphone | ![Téléphone](docs/apercu/fr/06-telephone.png) |
| Messages | ![Messages](docs/apercu/fr/06-messages.png) |
| Contacts | ![Contacts](docs/apercu/fr/06-contacts.png) |
| Horloge | ![Horloge](docs/apercu/fr/06-horloge.png) |
| Musique | ![Musique](docs/apercu/fr/06-musique.png) |
| Galerie | ![Galerie](docs/apercu/fr/06-galerie.png) |
| Fichiers | ![Fichiers](docs/apercu/fr/06-fichiers.png) |
| Navigateur | ![Navigateur](docs/apercu/fr/06-navigateur.png) |

### Le système de design

Les pièces communes à toutes les applications du portage (cercles, grilles, roues, clavier du code PIN, couleurs), en sombre et en clair, dessinées sur le banc d'essai.

![Le système de design](docs/apercu/systeme-de-design.png)

## État en bref

Version installée sur le téléphone de test : **0.6.0 alpha, en cours** (noyau Linux 7.3.7, **celui de la 0.6, installé le 15 décembre 2026**). Sept images de suite depuis le 14 décembre au soir, toutes **installées depuis le PC en gardant les données** : dossier personnel, réglages et témoins comptés avant et après chaque installation, rien de perdu.

**Nouveau le 15 décembre 2026** :

- **Le son pendant les appels marche, dans les deux sens** : écouteur, haut-parleur et retour à l'écouteur, micro ouvert puis coupé. Vérifié étape par étape pendant un appel d'essai guidé, puis allumé par défaut. Reste à le confirmer par l'usage de tous les jours.
- **Les données mobiles 4G (IPv4) marchent de nouveau pour les applications** : noms résolus, pages chargées en 4G seule. Les premières images de la 0.6 embarquaient une mauvaise construction du module du modem ; la construction refuse désormais une image qui la porterait.
- **Recovery** : son shell par USB est fermé par défaut et ne s'ouvre de lui-même que si ztOS a demandé une installation ; un bouton sans effet a été retiré.

**Ce qui tourne, en plus de la 0.5.3.3** : les applications du portage : Téléphone, Messages, Contacts, Horloge (alarmes tenues par un service à part), Musique, Galerie, Fichiers, Store (Flatpak) et Navigateur (moteur WPE WebKit) ; chacune lancée sur le téléphone sans plantage. Le Store installe des applications Flatpak (Brave installé depuis le téléphone) et on peut en autoriser d'autres depuis le Terminal (`ztstore autoriser IDENTIFIANT`). La garde de chaleur lit la vraie sonde de la batterie.

**Défauts ouverts** :

- **Sons de l'interface muets** pendant toute la session qui suit un redémarrage brusque ou une réinstallation ; ils reviennent au redémarrage suivant. Cause probable trouvée (le réglage de protection du haut-parleur du bas échoue à ce démarrage), pas encore corrigée.
- **Galerie** : corrections installées pour « détails », le diaporama, le rognage et la confirmation d'ajout à un album ; pas encore revérifiées sur le téléphone.
- **Navigateur** : nouvelle version installée (clavier dans les champs d'une page, touchers, défilement) ; pas encore revérifiée sur le téléphone.
- **Store** : Brave met une vingtaine de secondes à s'ouvrir ; le catalogue ne se met pas à jour seul, il faut le recharger.
- **IPv6 sur les données mobiles** : ne passe pas.

**Écrit, mais pas encore allumé** : charge rapide et rôle hôte de la prise, appels dans un casque Bluetooth, appareil photo, veille, transfert de fichiers par USB. Le noyau installé les porte éteints ; chacun s'allume par un essai sur le téléphone.

| Marche | Partiel | Pas encore |
|---|---|---|
| Écran (60 images/s), luminosité, tactile, boutons | Appels : pas de VoLTE | Veille (le téléphone chauffe la nuit) |
| GPU Mali-G76 (Panfrost) | Bluetooth : trouve les appareils ; enceintes et suppression d'un appareil pas encore | Appareil photo, capteurs |
| Son : les deux haut-parleurs, l'écouteur | Sons de l'interface : muets après un redémarrage brusque (défaut ouvert) | GPS, empreinte, NFC |
| **Appels : sonnerie, prise d'appel, raccroché, historique, son dans les deux sens** (appel d'essai guidé du 15 décembre) | Charge rapide 9 V (simulation) | IPv6 sur les données mobiles |
| Wi-Fi, lampe, vibreur | Équilibre des haut-parleurs (l'écouteur plus fort que celui du bas) | Transfert de fichiers par USB |
| SMS envoyés et reçus, **données mobiles 4G (IPv4)** | Applications de la 0.6 : installées, lancées sans plantage ; Galerie et Navigateur à revérifier | |
| Code PIN de la SIM au déverrouillage, IMEI par `*#06#` | Store : installe Brave ; catalogue à recharger à la main | |
| Installation depuis le PC en gardant les données | | |
| Charge 5 V, batterie, horloge | | |
| Fréquence du processeur, redémarrage, extinction | | |

La colonne « Marche » reprend en partie les essais faits sur la 0.5.3.3 : ils n'ont pas encore tous été refaits sur la 0.6.0.

Le détail, fonction par fonction : **[docs/etat.md](docs/etat.md)**. Les changements de chaque version : **[CHANGELOG.md](CHANGELOG.md)**.

## Ce que ce portage ajoute à ztOS

- Un **noyau mainline** (7.3.7) avec le device tree du S10 et des pilotes portés : affichage (`bx-decon`), son (ABOX, CS35L40), UFS, PMIC et RTC, PCIe et Wi-Fi BCM4375, hub de capteurs, modem.
- Une **couche appareil** (`devices/samsung-beyond1lte`) : services de démarrage ; gestion de la charge, de l'énergie et de la batterie ; fréquence du processeur ; garde-fous qui empêchent une boucle de démarrage quand un pilote plante.
- Des **correctifs de ztMETRO** (`devices/samsung-beyond1lte/patches/ztmetro`) :
  - interface en français, anglais (y compris Royaume-Uni) et allemand ;
  - code de verrouillage à 6 chiffres ;
  - notifications en cartes, capture d'écran ;
  - menu marche/arrêt, mode d'énergie, bouton Bixby configurable ;
  - Enregistreur, contrôle de la lecture, réglages du réseau mobile.
- Une **installation avec Odin seul**, sans jamais toucher aux partitions de démarrage protégées ([docs/installation.md](docs/installation.md)).
- Depuis la 0.5.2, installée sur le téléphone de test le 13 décembre 2026 :
  - **ztOS Recovery** (1.2, puis 1.3 le 14 décembre), notre propre recovery : tactile, six langues, niveau de batterie, écran au repos après une minute, installation de ztOS depuis le PC par USB, vérifiée tranche par tranche, interrupteur « garder mes données » ([docs/recovery.md](docs/recovery.md)) ;
  - un **nouveau partitionnement** : système en lecture seule dans `system`, données dans `userdata`, installation depuis la ROM d'origine de Samsung, avec notre propre `vbmeta` ([docs/partitions.md](docs/partitions.md)).
- Depuis la 0.5.2.4, du même jour :
  - **Bluetooth** qui marche ;
  - **modem** inscrit au réseau 4G, avec la saisie du code PIN de la SIM dans les Paramètres ;
  - **garde de chaleur de la batterie** : alerte (notification et vibration) à 45 °C, arrêt propre à 55 °C.
- Depuis la 0.5.3.3, installée sur le téléphone de test le 14 décembre 2026 :
  - **données mobiles 4G** (IPv4) et **SMS** envoyés et reçus, par notre démon du modem `zmodemd` ;
  - **appels entrants et sortants** (sonnerie, prise d'appel, raccroché, historique), mais **sans son pendant l'appel** pour l'instant ;
  - **code PIN de la SIM** demandé au déverrouillage, avec clavier et « plus tard » ; IMEI affiché par `*#06#`, lu sur le modem ;
  - **ztOS Recovery 1.3** : titre dégagé du trou de la caméra, journal derrière un cercle en bas à droite, saisie de confirmation calée en bas, à portée du pouce, informations du modem lues sans le démarrer.
- Depuis la 0.6.0 (en cours), installée sur le téléphone de test le 14 décembre 2026 au soir :
  - les **applications du portage**, écrites pour ztOS : Téléphone, Messages (avec recherche dans tous les messages), Contacts, Horloge, Musique, Galerie, Fichiers, Store (Flatpak) et Navigateur (WPE WebKit) ; défauts ouverts : voir « État en bref » ;
  - l'**installation depuis le PC en gardant les données**, par la recovery reconstruite pour la 0.6 : l'installation refuse de partir si la recovery est déjà au travail, et la recovery distingue des données illisibles de données absentes (elle ne recrée jamais des données seulement illisibles).

## Organisation

| Dossier | Contenu |
|---|---|
| `kernel/beyond1lte/` | device tree, pilotes, initramfs (`zboot`), scripts de démarrage |
| `devices/samsung-beyond1lte/` | couche appareil ztOS : `layer.sh`, fichiers posés dans l'image, correctifs de ztMETRO et du modem |
| `scripts/` | construction du BOOT et de l'image, écriture de USERDATA, correctifs du noyau, tests |
| `docs/` | état, installation, notes sur l'appareil, études matérielles |

Ce dépôt est un export, à chaque version, de l'atelier de travail privé. Les commentaires du code citent parfois des documents de cet atelier, qui ne sont pas publiés ici.

## Documentation

- [État fonction par fonction](docs/etat.md)
- [Changelog](CHANGELOG.md)
- [Installation](docs/installation.md)
- [L'appareil, et ses différences avec le S10 5G](docs/appareil.md)
- [ztOS recovery](docs/recovery.md) : la recovery du portage, éprouvée sur le téléphone de test (1.3 depuis le 14 décembre 2026)
- [Le nouveau partitionnement](docs/partitions.md) : système en lecture seule, données à part (0.5.2)
- Études matérielles : [son](docs/materiel/son.md), [GPU](docs/materiel/gpu.md), [modem](docs/materiel/modem.md), [noyau](docs/materiel/noyau.md)

## Crédits et licence

- [ztOS](https://github.com/Zerone-Laboratories/ztOS), Zerone Laboratories : le système et le shell ztMETRO.
- [omonullOS](https://github.com/urinbayevoff/omonullos-beyondx) : le portage du Galaxy S10 5G, même SoC, dont ce portage reprend la base.
- [omnipha/linux-exynos9820-upstream](https://github.com/omnipha/linux-exynos9820-upstream) : la table des broches de l'Exynos 9820.
- [uniLoader](https://github.com/ivoszbg/uniLoader), le noyau Linux, Arch Linux ARM, Mesa (Panfrost), et les sources Samsung publiées par LineageOS ([android_kernel_samsung_exynos9820](https://github.com/LineageOS/android_kernel_samsung_exynos9820)).

Licences :

- **scripts, initramfs, couche appareil** : GPL-3.0 ([LICENSE](LICENSE)), comme omonullOS et ztOS, dont une grande partie est reprise (chaque fichier repris indique sa provenance) ;
- **device trees** : GPL-2.0 OR BSD-3-Clause, selon leur en-tête SPDX, comme le noyau Linux ;
- **modules et correctifs du noyau** : GPL-2.0, selon leur en-tête ou le README de leur dossier (pour l'UFS : `kernel/beyond1lte/ufs/README.md`) ;
- **sons** : voir [CREDITS](CREDITS).

Aucun firmware Samsung, aucune image système et aucun fond d'écran ou son de Microsoft ou de Nokia n'est distribué ici. Les firmwares sont lus sur le téléphone lui-même.

Mainteneur : [x13alx](https://github.com/x13alx).
