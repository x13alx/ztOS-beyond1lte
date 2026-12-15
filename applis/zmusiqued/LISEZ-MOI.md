# zmusiqued : le démon de lecture de Musique

Étude : [etude-06-musique.md](../../docs/etudes/etude-06-musique.md). Journal : [06-journal-s24.md](../../docs/versions/06-journal-s24.md). Contrat avec l'interface : [PROTOCOLE.md](PROTOCOLE.md). L'interface est dans [../musique](../musique).

Lancé à la première lecture (par l'interface, ou par le bus de session quand un casque demande la lecture), il tient la file, joue par libmpv, publie MPRIS, et sort de lui-même quand il n'y a plus rien à jouer : au repos, aucun processus. `zmusiqued --balayage` est le balayage de la bibliothèque, un processus court.

## Fichiers

| Fichier | Rôle |
|---|---|
| `main.c` | `main()` seul |
| `zmusiqued.c` | le socket, la boucle (un `poll`), le balayage |
| `lecture.c` | la machine de lecture : enchaînement, pause, vitesses, reprise, échéances |
| `file.c` | la file d'attente, en mémoire et dans la table `file` |
| `mpris.c` | MPRIS en sd-bus |
| `moteur.c`, `moteur-mpv.c`, `moteur-faux.c` | le moteur : libmpv, ou une horloge sans son pour les bancs (`ZMUSIQUE_MOTEUR=faux`) |
| `balayage.c`, `etiquettes.c`, `pochette.c` | la bibliothèque : parcours, étiquettes par libavformat, pochettes réduites |
| `../musique/mu-base.c`, `../musique/mu-tri.c` | partagés avec l'interface : schéma de la base, clé de tri |
| `dbus/` | le fichier d'activation par le bus de session (installé par `installer-zmusiqued`) |

## Construire et essayer

Par le `Makefile` du socle (`applis/LISEZ-MOI.md`) : `scripts/banc-natif.sh applis zmusiqued check-zmusiqued`. Paquets : `mpv`, `libavformat`, `libavcodec`, `libavutil`, `libswscale`, `libsystemd` (au banc natif : son lot « lecture »).

Puis les bancs qui ne sont pas des programmes C, dans l'environnement du banc (il fournit `playerctl`) :

    scripts/banc-natif.sh lancer sh applis/zmusiqued/tests/essais.sh "$(scripts/banc-natif.sh sorties)/../bin"

| Banc | Ce qu'il prouve |
|---|---|
| `test-file.c` (`make check`) | file d'attente : origines, ajouts, retraits, déplacements, aléatoire, relecture |
| `test-balayage.py` | de vrais fichiers de chaque conteneur d'étiquettes, compilations, pochettes, passages suivants, base plus récente |
| `test-demon.py` | le contrat du socket : enchaînement, pause, vitesses, reprise, sortie spontanée |
| `test-mpris.py` | MPRIS par `busctl` sur un bus à lui ; aucun signal pendant une lecture tranquille |
| `test-chaine-mpris.py` | la chaîne jusqu'au shell : le vrai `ztnotifyd` (correctif 2400) et le vrai `playerctl` ; lancé si `ZTNOTIFYD` est donné |
| `test-mpv.py` | le vrai moteur (sortie `null`) : six formats enchaînés, sauts, vitesses, fichier abîmé |
| `mesure-balayage.py` | une mesure, pas un banc : balayage et recherche sur 5 000 ou 10 000 fichiers |
