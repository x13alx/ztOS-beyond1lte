# applis/commun/telephonie : la bibliothèque de téléphonie (`zct`)

Contacts, appels et messages dans une seule base SQLite, pour Contacts, Téléphone, Messages et le PIN. Écrite par le shell 21 de la 0.6 (2026-12-14), d'après [etude-06-contacts-telephone-pin.md](../../../docs/etudes/etude-06-contacts-telephone-pin.md), section 3.1. Interface : [zct.h](zct.h).

## En bref

- **Base** : `~/.local/share/ztos/telephonie/telephonie.db` (dossier 0700, fichiers 0600), WAL, `synchronous=FULL`, `foreign_keys`, `application_id` « ztEL », version 1 dans `user_version`. Une base d'une version plus récente s'ouvre en lecture seule (`ZCT_TROP_RECENTE`), jamais écrite.
- **Un seul écrivain** : cette bibliothèque. `zmodemd` (root) dépose comme en 0.5 dans `/var/lib/ztoscorenetworking/calls` et `sms/log` (ligne ajoutée, synchronisée, relue avant l'accusé au réseau) ; `zct_ranger` range les lignes nouvelles en une transaction, avec le décalage déjà rangé (table `depot`) : deux applis ouvertes ne rangent jamais deux fois la même ligne. Fichier remplacé ou raccourci : relu en entier, sans doublon.
- **Reprise** des fichiers de la 0.5 à la première ouverture (contacts, appel rapide, appels, SMS reçus et envoyés, fils supprimés, marques de lecture, brouillons, photos) : une transaction, anciens fichiers intacts, plus aucune limite (2 000 contacts, 150 appels, 500 messages). Comptes dans `meta` (`reprise_comptes`), jamais un nom ni un numéro.
- **Clé d'un numéro** (`zct_cle`) : `06 12 34 56 78`, `+33 6 12 34 56 78`, `0033…` donnent `33612345678` ; numéro court `c:15` ; code `s:*123#` ; expéditeur en lettres : son nom plié. Indicatif par défaut : celui gardé dans la base, sinon celui donné, sinon la région du système ; `zct_indicatif_poser` recalcule toutes les clés et fusionne les fils devenus identiques. Pays inconnu : règle de la 0.5 (neuf derniers chiffres).
- **Se prévenir sans boucle** : `zct_fd` (inotify sur le dossier de la base et sur ceux des dépôts) à donner à `zmc_watch_fd` ; `zct_evenements` dit `ZCT_EV_BASE` (une **autre** connexion a écrit : `PRAGMA data_version`) ou `ZCT_EV_DEPOT` (appeler `zct_ranger`). Au repos, rien ne réveille (vérifié au banc).
- **Modem** : `zct_modem_lire` (état `clé=valeur`), `zct_modem_fd` / `zct_modem_change` (inotify, plus de lecture quatre fois par seconde), `zct_modem_appeler`, `zct_modem_sms` (`smsj JETON …` quand zmodemd sait, sinon `smse`), `zct_modem_pin` (4 à 8 chiffres, tube à part, tampon effacé). `ZT_CELL_STATUS`, `ZT_CELL_CTL`, `ZT_CELL_PIN` : fichiers d'un banc.
- **vCard 3.0** : `zct_vcard_fichier` (une fiche ou toutes), écrite en 0600 par un fichier voisin et `rename`.

## Banc

```sh
# dans WSL, à la racine du worktree
scripts/banc-natif.sh applis check-commun        # test-zct parmi les tests de commun/ (337 contrôles)
scripts/test-synchro-google-s21.sh                # la synchronisation Google contre un faux serveur
scripts/test-urgences-s21.sh                      # la liste des urgences, la même que zmodemd
```

`test-zct --volume` ajoute 20 000 fiches et 50 000 messages. Le test travaille dans un dossier de `/tmp` qu'il crée et qu'il retire s'il réussit, sur des fichiers inventés (aucun vrai nom ni numéro) : clés et pliage, droits, versions, base étrangère, fiches et appel rapide relié, recherche sans accents, suggestions du clavier, dépôts (ligne inachevée, fichier remplacé, raccourci, illisible), jetons d'envoi, reprise (abîmée : octets invalides, champs manquants, ligne sans fin ; volumineuse ; états d'envoi comparés à la règle de la 0.5), changement d'indicatif, deux connexions qui se préviennent, tube et PIN, quatre processus qui ouvrent ensemble une base neuve.

Mesuré au banc (x86-64, `--volume`) : reprise de 20 000 fiches, 20 000 appels, 50 000 messages en 1,5 s ; une tranche de 30 fiches 4 ms ; 20 appels joints aux fiches 0,2 ms ; nom d'un numéro 0,01 ms ; réouverture sans rien à ranger 0,3 ms.

## Pièces communes dont zct se sert (shell 6)

- `zc_base_ouvrir_chemin` ouvre, marque et migre la base (`durable`, `application_id` « ztEL », une étape) ; `zc_base_a_change` dit si une autre connexion a écrit ; `zc_base_fermer`.
- `zc_plier` : le seul pliage (tri, recherche, clé d'un expéditeur en lettres).
- `zc_lancer` : lancer Téléphone, Messages, Contacts.
- En attendant la correction de `zc_base` (`docs/versions/06-s21-zc-base-course.diff`), `zct_ouvrir` passe la base en WAL avec reprise avant de l'appeler. À retirer dès que `zc_base` le fait.

## Ce qui attend d'autres shells

- `zmodemd` (shell 15) : jeton d'envoi (`smsj`, cinquième champ du verdict, clé `sms_jeton=1`), appels masqués écrits, cause de fin en cinquième champ du journal des appels, commande `range`, pays de la carte (`sim_country`), numéros d'urgence de la carte (`ecc=`). La bibliothèque lit déjà ces formes ; sans elles, elle suit les règles de la 0.5.
