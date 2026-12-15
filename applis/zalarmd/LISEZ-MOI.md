# zalarmd : alarmes et minuteurs de ztOS

Service de la session de `metro`, **seul à décider de sonner** (ligne 6.8 de la 0.6). L'Horloge n'en est qu'un réglage : fermée ou tuée, l'alarme sonne. Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), le 2026-12-14, d'après [etude-06-horloge.md](../../docs/etudes/etude-06-horloge.md) et [etude-06-notes-calindori.md](../../docs/etudes/etude-06-notes-calindori.md). Modèles lus, dont rien n'est repris : `kclockd` (KClock `8408709c`), `calindac` (Calindori `a675b56`), `sound_play` de `phone/ztphone.c` (ztMETRO 0.5.3.3).

## Ce qu'il fait

- Une boucle `poll`, **aucun fil, aucune minuterie périodique**. Deux `timerfd` : la prochaine alarme (`CLOCK_REALTIME_ALARM`, échéance absolue, `TFD_TIMER_CANCEL_ON_SET`) et le prochain minuteur ou la fin d'une phase de son (`CLOCK_BOOTTIME_ALARM`). Sans `CAP_WAKE_ALARM`, repli sur `CLOCK_REALTIME` et `CLOCK_BOOTTIME` : tout marche, sauf la sortie de veille (le journal le dit, `status` répond `reveil=simple`).
- Saut d'heure : `ECANCELED` sur le `timerfd`, recalcul. En avant de moins de 10 min : l'alarme sautée sonne quand même ; plus : notification « alarme manquée ». En arrière : les occurrences redevenues futures ne sont pas sautées (un recul de moins de 10 min ne fait pas resonner).
- Fuseau : `inotify` sur `/etc` (`localtime`), recalcul. Heure d'été : 02:30 qui n'existe pas sonne à 03:30 ; 02:30 doublée sonne une fois, la première.
- Sonnerie : `screen on` puis `alarm_screen a3,m1` sur `ztmetro.ctl` (les alarmes et minuteurs qui sonnent, le plus ancien d'abord), le son en boucle par `pw-play` au volume de la sonnerie (`ring_volume`, plancher 50 % s'il est à zéro). Après 5 min sans réponse, le son se tait, l'écran reste ; il reprend après la durée de report, trois fois au plus. `quiet` (Power, volume) coupe le son seulement. Plus rien ne sonne : `alarm_screen end`. **Un appel passe avant** : pendant une sonnerie seulement, `zalarmd` suit l'état du modem (`/run/ztoscorenetworking/status`, `call=`, par inotify) ; appel en cours, pas de son (`status appel=1`) ; appel fini, le son reprend. Au repos, rien n'est suivi.
- Minuteur : sur `CLOCK_BOOTTIME`, juste malgré un saut d'heure et la veille ; gardé en marche en base. Service relancé : il continue. Téléphone redémarré (autre `boot_id`) : repli sur l'heure murale gardée ; fini pendant l'arrêt : notification, pas de sonnerie.
- Tuile vivante : `$XDG_RUNTIME_DIR/ztos-live/zthorloge` (format de `TILE-SIGNALS.md`), réécrite seulement sur un changement ; retirée à l'arrêt.
  - prochaine alarme : `title=prochaine alarme`, `value=07:00` (ou `7:00 AM` si les Paramètres sont en 12 h), `line=lundi 11` (le jour et sa date, jamais « demain », qui deviendrait faux à minuit sans réveil de plus), `line=<libellé>` ;
  - minuteur en marche : `line=minuteur : fin à 14:52` sous l'alarme, ou seul `title=minuteur`, `value=14:52`, `line=<libellé>` ; et `badge=play` ;
  - trois lignes au plus ; jamais de compte à rebours ni de `progress`.
- Langue (tuile, notifications) : `langue.c`, la règle de ztlang : `language = en | en-GB | fr | de` de `~/.config/ztmetro/config`, sinon `LANG`, sinon l'anglais des États-Unis ; heure en 12 h d'office pour celui-ci, sinon 24 h, `clock` et `clock_ampm` l'emportent. Relu à chaque usage : un changement dans Paramètres se voit à la tuile suivante.
- Sortie au repos : lancé par son socket (systemd), il sort quand il n'a ni alarme active, ni minuteur en marche, ni sonnerie, ni client. Aucune base ouverte entre deux écritures.

## Base

`~/.local/share/ztos/zalarmd/zalarmd.db` (dossier 0700, fichier 0600), WAL, `synchronous=FULL`, `application_id` `0x5A414C4D`, `user_version` 1. Tables `alarme` et `minuteur`, avec `proprio` et `cle` (unique ensemble) et `classe` (`alarme` seule réalisée ; `rappel` et `silencieux` ont leur place, refusées par le protocole). Identifiants jamais redonnés (`AUTOINCREMENT`). Base d'un schéma plus récent : refus, code 3, rien d'écrit.

## Protocole

Socket Unix `$XDG_RUNTIME_DIR/zalarmd.sock` (0600), texte, une ligne par demande. Réponse : zéro ou plusieurs lignes, puis `ok` ou `err MOTIF`. Champs `clé=valeur` séparés par `|` ; dans une valeur, `|`, `%` et les caractères de contrôle s'écrivent `%XX`. `zalarm` fait l'échappement.

| Demande | Réponse |
|---|---|
| `version` | `version=1\|schema=1\|max_alarmes=200\|max_par_proprio=100\|max_minuteurs=50\|duree_max=359999` |
| `status` | `heure_sure=0/1\|reveil=alarm/simple\|prochaine=ÉPOQUE\|sonne=a3,m1 ou 0\|son=0/1\|alarmes=N\|actives=N\|minuteurs=N\|en_marche=N` |
| `list [proprio=P]` | une ligne par alarme : `id`, `proprio`, `cle`, `classe`, `h`, `m`, `jours`, `date`, `libelle`, `texte`, `son`, `vib`, `report`, `active`, `prochaine`, `reporte`, `sonne` |
| `set id=0\|h=7\|m=0\|…` | `id=N\|prochaine=ÉPOQUE` ; sans `id`, avec `cle` (et `proprio`) : crée ou remplace |
| `delete id=N` ou `delete proprio=P\|cle=K` | |
| `stop id=N` | arrête la sonnerie ou le report ; une alarme d'une fois se désactive |
| `snooze id=N` | report de `report` minutes (refusé si l'alarme ne sonne pas, ou `report=0`) |
| `quiet` | le son se tait, l'écran reste |
| `replace proprio=P`, puis une ligne de champs par échéance, puis `fin` | tout ou rien, en une transaction : `n=N` |
| `timer list` | `id`, `proprio`, `cle`, `libelle`, `duree`, `etat` (0 arrêté, 1 en marche, 2 en pause, 3 sonne), `restant_ms`, `fin_boot_ms`, `fin` (heure murale), `rang` |
| `timer set [id=N]\|duree=S\|libelle=…\|rang=R` | `id=N` |
| `timer start\|pause\|reset\|stop\|delete id=N`, `timer add id=N\|s=60` | |
| `watch` | `ok`, puis la connexion reste ouverte : `changed alarms timers ring` à chaque changement |

Champs d'une alarme : `h` (0-23), `m` (0-59), `jours` (masque, bit 0 = lundi ; 0 = une fois), `date` (AAAAMMJJ, une fois ce jour-là), `libelle` (95 octets), `texte` (191), `son` (vide = défaut ; nom nu cherché dans `sounds/ztos/alarm`, `phone`, `ring`, ou chemin absolu), `vib` (0/1), `report` (0-60 min, défaut 10), `active` (0/1), `classe` (`alarme`). Changer l'heure, les jours, la date, ou réactiver, efface le report et la sonnerie en cours.

Motifs d'erreur : le nom du champ fautif (`h`, `date`, `son`…), `champ` (inconnu), `champs` (ligne mal formée), `inconnue`/`inconnu`, `etat`, `passe` (date passée), `plein`, `base`, `commande`, `ligne` (plus de 2 Ko) ; pour `replace` : `MOTIF ligne=N`.

## Essais

`scripts/test-zalarmd.sh` (tout, environ 2 min, avec l'essai d'endurance : 200 alarmes et 50 minuteurs croisés, sauts d'heure et de fuseau) ou `--rapide` (5 s). `ZA_SANITIZE="-fsanitize=address,undefined -fno-omit-frame-pointer"` (ou `-fsanitize=thread`) devant `applis/zalarmd/tests/banc.sh` : tout est compilé ainsi, et un rapport d'un sanitizer est une faute. `make check-zalarmd` (par `scripts/banc-natif.sh applis check-zalarmd`) lance l'essai unitaire seul. Le banc fait tourner le vrai service, compilé avec `-DZA_BANC` : heure murale décalée par un fichier (`SIGUSR1` pour la relire), `boot_id`, dossier du fuseau, témoins d'heure sûre, dossier des sons et lecteur remplaçables. Le programme de l'image n'a aucun de ces crochets (contrôlé).

## Ce qui reste hors de ce dossier

- **`alarm_screen` dans ztMETRO** (correctif de `ztmetro.c`, marche A2) : sans lui, le shell ignore la commande ; le son et l'écran allumé restent, l'arrêt passe par l'Horloge ou `zalarm`.
- **Power et volume** : envoyer `quiet` à `zalarmd` pendant une sonnerie (même correctif).
- **`CAP_WAKE_ALARM`** et la veille : marche A5.
