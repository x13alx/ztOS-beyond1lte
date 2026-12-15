# Fragment 0003 (shell 15, lot 4) : options du noyau pour le routage de la liaison IMS

Pour le shell 1, qui tient `scripts/build-boot-b1lte.sh`. Rien n'est changé dans ce fichier par le shell 15.

## Pourquoi

Étude `etude-06-telephonie-son.md`, ligne 2.4, point 2.b, **voie A** (recommandée ; Q-V1 notée dans le fichier « prêt »). La liaison IMS (cid 2, `rmnet1`) a sa table de routage (102) et une règle « depuis notre adresse » par famille. Rien d'autre que le SIP ne part par elle, et son annonce de routeur ne pose pas de route par défaut dans la table principale.

La configuration du `#114` n'a pas le routage par tables : `# CONFIG_IP_ADVANCED_ROUTER is not set`, `# CONFIG_IPV6_MULTIPLE_TABLES is not set`. Sans ces options, `ip rule` est refusé. Le service `Ims` le dit alors au journal (« routage de la liaison IMS refuse ») et s'arrête là. Le reste de `zmodemd` n'est pas touché : la VoLTE est née coupée (témoin `volte.on`).

## Options

| Option | Valeur | Dépend de |
|---|---|---|
| `IP_ADVANCED_ROUTER` | `y` | `INET` |
| `IP_MULTIPLE_TABLES` | `y` | `IP_ADVANCED_ROUTER` ; choisit `FIB_RULES` |
| `IPV6_MULTIPLE_TABLES` | `y` | `IPV6` ; choisit `FIB_RULES` |

Intégrées (`y`), pas en modules : ce sont des options booléennes du cœur du réseau.

Proposition de lignes, à côté du bloc `IPSEC_IMS` (l.2105-2115), avec un contrôle de la configuration finale comme pour `IPSEC_IMS` :

```sh
# 0.6 (shell 15, lot 4 ; étude 2.4, voie A) : la liaison IMS dans sa table
# de routage, une règle par famille (zmodem_ims.py, zims_reseau.py).
ROUTAGE_IMS="IP_ADVANCED_ROUTER IP_MULTIPLE_TABLES IPV6_MULTIPLE_TABLES"
for sym in $ROUTAGE_IMS; do
	cfg --enable "$sym"
done
```

Contrôle attendu dans la configuration finale : `CONFIG_IP_ADVANCED_ROUTER=y`, `CONFIG_IP_MULTIPLE_TABLES=y`, `CONFIG_IPV6_MULTIPLE_TABLES=y`, `CONFIG_FIB_RULES=y`.

## Déjà là, pour mémoire

`XFRM_USER`, `INET_ESP`, `INET6_ESP`, `CRYPTO_NULL` en modules (`IPSEC_IMS`, l.2110). Les modules `xfrm_user`, `esp4` et `esp6` doivent être présents dans l'image (relevé RB2).

## Vérification sur le téléphone (relevé, lecture seule)

`ip rule show ; ip -6 rule show` : avec le nouveau BOOT, trois règles par famille (0, 32766, 32767). Avec l'ancien : « RTNETLINK answers: Operation not supported » ou la seule table principale.
