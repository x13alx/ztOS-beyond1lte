# Changelog

Ce qui a changé à chaque version du portage pour le Galaxy S10, la plus récente en premier. La date est celle de l'installation sur le téléphone de test. Les numéros à quatre chiffres (0033…) sont ceux des correctifs de ztMETRO, dans `devices/samsung-beyond1lte/patches/ztmetro/`.

- **Added** : ce qui n'existait pas avant.
- **Changed** : ce qui marche autrement.
- **Fixed** : ce qui était cassé.

## À venir (0.5.2)

### Added
- **ztOS recovery**, le système de secours du portage : cahier arrêté et écrans validés le 11 décembre 2026, construction commencée. Détail : [docs/recovery.md](docs/recovery.md).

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
