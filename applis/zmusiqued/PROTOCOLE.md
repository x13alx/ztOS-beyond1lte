# Musique : le contrat entre l'interface et le démon de lecture

`zmusiqued` joue ; `ztmusique` (l'interface) affiche. Ils partagent la base SQLite et se parlent par un socket. Ce fichier est le contrat : le banc `tests/test-demon.py` le vérifie ligne à ligne.

## Lancement

    $XDG_RUNTIME_DIR/ztmusique/moteur.sock      SOCK_STREAM, Unix, droits 700 sur le dossier

L'interface se connecte ; si personne ne répond, elle lance `zmusiqued` détaché et se reconnecte. Un second démon sort tout de suite avec le code 3 (verrou `moteur.verrou`). Le bus de session peut aussi le lancer (fichier `dbus/org.mpris.MediaPlayer2.ztmusique.service`), quand un casque ou le shell appelle le nom MPRIS alors que rien ne tourne.

Le démon sort de lui-même :

| État | Délai | Effet |
|---|---|---|
| en pause | 120 s | le moteur est rendu ; la position est gardée, `reprendre` repart de là |
| arrêté, ou en pause moteur rendu, **sans client** | 60 s | état écrit dans la base, sortie |

Relancé, il retrouve la file, le morceau et la position : il se présente en pause, prêt à reprendre.

## Lignes

Du texte UTF-8, une ligne par message, dans les deux sens. Pas de JSON : les deux programmes lisent la même base, donc les messages portent des **identifiants et des rangs**, jamais des titres.

### Commandes (interface vers démon)

Chaque commande reçoit une réponse : `ok`, ou `refus <raison>`.

| Commande | Effet |
|---|---|
| `jouer ORIGINE [RANG]` | remplace la file par les morceaux de l'origine et joue le rang donné (0 par défaut ; -1 : départ tiré au hasard) |
| `ajouter ORIGINE` | ajoute à la fin de la file |
| `ensuite ORIGINE` | insère juste après le morceau courant |
| `fichier CHEMIN` | remplace la file par ce fichier (chemin absolu, dans la bibliothèque ou non) et le joue |
| `fichier+ CHEMIN` | ajoute ce fichier à la fin |
| `aller RANG` | joue ce rang de la file |
| `retirer RANG` | retire un morceau ; si c'était le courant, le suivant prend sa place |
| `deplacer DE VERS` | déplace un morceau dans la file |
| `vider` | arrête et vide la file |
| `pause`, `reprendre`, `bascule`, `arret` | |
| `suivant` | au bout de la file, revient au premier |
| `precedent` | recommence le morceau s'il est à plus de 3 s du début |
| `position MS` | va à cette position |
| `saut ±MS` | saut relatif |
| `vitesse N` | 1 normale ; 2, 4 avance audible ; -2, -4 recul (son coupé, sauts). Voir « Appui long » |
| `aleatoire 0\|1` | l'ordre de lecture change, le morceau courant reste |
| `repetition non\|tout\|un` | |
| `volume 0..100` | ce flux seulement, pas le volume du téléphone |
| `etat` | renvoie `etat` et `file` à ce client |
| `quitter` | termine le démon |

**Origines** : `album:ID`, `artiste:ID`, `liste:ID`, `tout`, `favoris`, `recents` (100 derniers ajoutés), `ecoutes` (100 plus écoutés), `morceaux:ID,ID,…` (dans l'ordre donné). Le démon lit lui-même les morceaux dans la base. Au plus 20 000 morceaux dans la file.

### Événements (démon vers interface)

Envoyés à tous les clients quand quelque chose change, **jamais à intervalle**. À la connexion, le démon envoie `etat` puis `file`.

    etat lecture rang=2 morceau=42 pos=12400 a=183423100 duree=212000 alea=0 rep=tout vitesse=1 volume=100 file=7 n=12

| Champ | Sens |
|---|---|
| premier mot | `arret`, `chargement`, `lecture`, `pause` |
| `rang` | place du morceau courant dans la file (-1 : aucun) |
| `morceau` | son identifiant dans la table `morceau` (0 : fichier hors bibliothèque, voir la table `file`) |
| `pos`, `a` | la position valait `pos` ms à l'instant `a` (`CLOCK_MONOTONIC`, ms). En lecture, la position de maintenant est `pos + (maintenant - a) × vitesse` : **il n'y a pas de tic de position**, l'interface la calcule quand elle dessine |
| `duree` | ms ; 0 si inconnue |
| `alea`, `rep`, `vitesse`, `volume` | |
| `file`, `n` | version et longueur de la file |

    file version=7 n=12 origine=album:3

La file a changé (contenu, ordre ou ordre aléatoire) : l'interface relit la table `file`.

    erreur <raison>⇥<chemin>

Un morceau illisible : il est sauté (tabulation entre la raison et le chemin). Trois à la suite arrêtent la lecture.

## Appui long : avance et recul rapides

L'interface envoie `vitesse 2` à 500 ms d'appui, `vitesse 4` à 2 s, `vitesse 1` à la levée (`-2`, `-4` pour le bouton précédent). Le démon fait le reste :

- avance : le moteur joue plus vite, hauteur corrigée, on entend où l'on est ;
- recul : son coupé, un saut en arrière toutes les 250 ms (750 ms à -2, 1 250 ms à -4, soit deux et quatre fois le temps réel) ; au début du morceau, on reste à zéro ;
- la minuterie de 250 ms ne vit que pendant le recul ;
- fin du morceau pendant l'avance : le suivant part à vitesse normale ;
- le client qui tenait le bouton disparaît : la vitesse revient à 1.

## Pause à l'appel

Le démon surveille `/run/ztoscorenetworking/status` (inotify sur le dossier, tant qu'il vit), écrit par `zmodemd`. La clé `call=` vaut `idle`, `dialing`, `ringing`, `incoming` ou `active` ; tout ce qui n'est pas `idle` occupe la ligne.

- Un appel commence pendant la lecture : pause, retenue.
- L'appel fini : reprise, seulement si c'est l'appel qui avait mis en pause et que personne n'a touché à la lecture entre-temps (pause, lecture, arrêt, à la main ou par MPRIS).
- En pause avant l'appel : rien ne repart.
- Sans ce dossier (pas de modem) : pas de pause à l'appel, dit une fois sur la sortie d'erreur.

`ZMUSIQUE_APPEL_DOSSIER` remplace le dossier (bancs : `tests/test-appel.py`).

## Base

`$XDG_DATA_HOME/ztos/musique/musique.db`, ouverte par `zc_base_ouvrir` (`applis/commun/zc-base.h` : droits 600, WAL, migrations, `application_id` « ZMUS ») ; schéma : `applis/musique/mu-base.c`. Un seul écrivain par table :

| Écrivain | Tables |
|---|---|
| le démon et son balayage | `meta`, `dossier`, `artiste`, `album`, `morceau`, `file`, `reprise` |
| l'interface | `liste`, `liste_morceau`, `favori`, `reglage` |

Les tables de l'interface désignent un morceau par son **chemin** : le balayage n'a jamais à les écrire, et un morceau disparu puis revenu (carte SD) retrouve sa place.

Réglages lus par le démon (table `reglage`) : `dossiers` (un chemin par ligne ; absent : le dossier Musique et celui des supports amovibles), `gain` (`non`, `morceau`, `album`).

Pochettes : `$XDG_CACHE_HOME/ztos/musique/pochettes/<empreinte>.jpg`, 480 px au plus ; la colonne `album.pochette` porte le nom du fichier.

## Balayage

    zmusiqued --balayage

Un processus court, lancé par l'interface. Sortie standard, une ligne par dossier parcouru puis le bilan :

    dossier vus=120 lus=14 /home/…/Musique/Artiste/Album
    absent /run/media/…/Musique
    fin vus=5000 lus=14 inchanges=4986 retires=2 erreurs=0 dossiers=412

Codes de sortie : 0 fait ; 3 un autre balayage tourne (`occupe`) ; 4 la base vient d'un programme plus récent (`refus …`) ; 2 autre erreur.

## MPRIS

Nom `org.mpris.MediaPlayer2.ztmusique`, tenu tant que le démon vit. Interfaces racine et `Player` complètes ; `Position` se lit à la demande et n'est jamais annoncée ; un saut donne un `Seeked`. Vérifié par `tests/test-mpris.py`.
