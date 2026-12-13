# Le nouveau partitionnement

Situation au 12 décembre 2026 : **éprouvé sur le téléphone de test, pour la version 0.5.2.** La 0.5.1 publiée s'installe encore à l'ancienne ([installation.md](installation.md)). La procédure d'installation de la 0.5.2 sera publiée avec elle.

## Avant, et maintenant

| | Jusqu'à la 0.5.1 | À partir de la 0.5.2 |
|---|---|---|
| Système | dans USERDATA, avec les données, sur un seul ext4 où tout s'écrit | dans la partition **`system`**, en EROFS, **en lecture seule** |
| Données et réglages | même ext4 que le système | dans la partition **`userdata`**, un ext4 à part (`ZR_DATA`) |
| Point de départ | une ROM déjà installée (Evolution X sur le téléphone de test), dont `system`, `vendor` et `product` restaient en place | la **ROM d'origine de Samsung**, officielle et complète |
| Écriture du système | depuis une console de secours, par telnet | par **notre recovery**, depuis le PC par USB ([recovery.md](recovery.md)) |
| `vbmeta` | celui de la ROM installée avant | **le nôtre** |

## Où va quoi

| Chemin | Partition | Comportement |
|---|---|---|
| `/` (dont `/usr`) | `system` | lecture seule ; rien ne s'y écrit, aucun paquet ne s'y installe sur le système en service |
| `/etc` | valeurs par défaut dans `system`, fichiers modifiés dans `userdata` | un réglage jamais touché suit le système d'une version à l'autre ; un réglage modifié reste celui de l'utilisateur |
| `/var`, `/home`, `/root` | `userdata` | copiés une fois depuis le système, au premier démarrage sur des données neuves |
| micrologiciels (Wi-Fi, son, Bluetooth) | lus dans la partition `vendor` de Samsung | lue en lecture seule à chaque démarrage ; 22 fichiers vérifiés puis copiés en mémoire ; rien n'est écrit dans `vendor` |

`/etc` est fait comme sur SteamOS (un système figé construit sur Arch) : une couche d'écriture limitée à `/etc`, rien de tel sur le reste de la racine.

Relevé sur le téléphone de test au premier démarrage : la racine est bien l'EROFS de `system`, en lecture seule (une écriture dans `/usr` est refusée) ; les données occupent toute la partition `userdata` (111 Gio, 1 % réservé) ; aucun service en échec ; la mémoire utilisée est la même qu'avec la 0.5.1. La copie initiale des données a pris moins d'une seconde.

## L'installation, en grandes lignes

1. Flasher la ROM d'origine de Samsung, officielle et complète, avec Odin. Essayé avec `G973FXXSGHWC1` ; les ROM plus récentes, qui changent la révision du chargeur de démarrage, n'ont **pas** été essayées.
2. Déverrouiller le chargeur de démarrage, de la façon habituelle chez Samsung (option « Déverrouillage OEM », puis mode téléchargement). Sur le téléphone de test, l'option est devenue accessible aussitôt après la première configuration avec Internet.
3. Avec Odin, case AP seule, une archive de trois fichiers : notre `vbmeta`, notre recovery, notre BOOT.
4. Dans la recovery : « réinstaller ztOS », puis, depuis le PC, envoyer le système ([recovery.md](recovery.md)).
5. « redémarrer » : ztOS démarre.

Aucune image n'est distribuée : il faut toujours tout construire soi-même.

## Notre `vbmeta`

`vbmeta` dit au chargeur de démarrage ce qu'il doit vérifier. Celui de Samsung exige ses propres signatures sur `boot` et `recovery`, et refuserait les nôtres. Plutôt que de reprendre celui d'une autre ROM, nous faisons le nôtre, avec `scripts/mkvbmeta-b1lte.sh` :

- vérification désactivée (`flags 3`), aucun descripteur, indice de retour arrière 0 ;
- signé de notre propre clé, qui reste hors du dépôt ;
- **4 096 octets**, écrits au début de la partition seulement : le reste de la partition reste tel que la ROM de Samsung l'a laissé ;
- reproductible : deux fabrications donnent le même fichier, octet pour octet.

Sur le téléphone de test, Odin l'a accepté, puis le chargeur de démarrage a lancé notre recovery et notre BOOT. Cela ne vaut que pour un chargeur **déverrouillé**.

## Ce que ça change pour l'utilisateur

- **Le système ne peut plus être abîmé en service** : ni par une erreur, ni par un programme, ni par une coupure pendant une écriture. Il reste identique, octet pour octet, à l'image installée.
- **Remise à zéro** : on efface `userdata` seulement ; le système et la recovery restent. Au démarrage suivant, ztOS repart de ses réglages par défaut.
- **Réinstaller sans perdre ses données** : la recovery réécrit `system` et garde des données valides.
- **Revenir à Android** : reflasher la ROM d'origine de Samsung, complète, avec Odin. Rien de Samsung n'a été modifié en dehors de `system`, `userdata`, `boot`, `recovery` et `vbmeta`.
- **Ce qui ne marche plus pour l'instant** :
  - installer des paquets Arch Linux ARM avec le Store : ils s'installaient dans le système, qui est maintenant en lecture seule. Le magasin est à repenser (piste : un dépôt à nous, des applications validées, rangées à part du système) ;
  - les outils qui téléchargent des fonds d'écran les écrivaient dans le système : à déplacer vers les données. Les polices et les émojis téléchargés, eux, vont déjà dans les données et fonctionnent.

## Ce que ça change pour les mises à jour

- Une mise à jour du système remplacera **toute** la partition `system`, par la recovery, avec les mêmes vérifications qu'une installation ; les données restent.
- Les réglages jamais modifiés suivent la nouvelle version d'eux-mêmes. Ceux que l'utilisateur a modifiés restent les siens. Pas de règle générale pour le cas où une version doit changer un tel réglage : chaque mise à jour portera la liste de ce qu'elle change ; la façon de l'appliquer reste à écrire.
- La base des paquets du système reste avec le système, pour qu'elle corresponde toujours à ce qui est installé.
- Ce que nous n'avons pas : deux emplacements pour le système, avec retour automatique au précédent si le nouveau ne démarre pas. En cas d'échec, c'est la recovery qui sert à réinstaller.
