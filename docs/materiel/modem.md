# Modem

État : **pas encore**. Essayé en séance : le modem démarre, mais le réseau refuse l'enregistrement ; la carte SIM n'est pas lue. Le modem est **coupé** dans la 0.5.1. L'interface est prête (choix du réseau, barre d'état, nom de l'opérateur). Pas d'appels, de SMS ni de données mobiles à ce jour.

## Le matériel

Le S10 n'a qu'un modem : le **Shannon S5000AP intégré** au SoC (appelé CP). Il communique avec le processeur principal par mémoire partagée et par une mailbox ; son micrologiciel est dans la partition `radio`. Le S10 5G a le même CP, plus un modem 5G S5100 en PCIe, que le S10 n'a pas.

## La voie retenue

Le S10 5G a déjà fait l'essentiel sur le même SoC. Son portage contient un module pour le noyau mainline, `zrn-modem.ko`, qui reprend le pilote Samsung (`modem_v1`, `mcu_ipc`, `shm_ipc`) avec la séquence d'allumage du CP. Il y fonctionne pour les appels et les SMS.

Pour le S10 :

1. le module de beyondx **sans toute la partie S5100** (PCIe, GPIO, SPI) ;
2. `cbd` de Samsung pour démarrer le CP, et `rild-lite` pour lui parler ;
3. les services `zcell` et `zsms` pour les applis Téléphone et Messages de ztMETRO, déjà dans l'image.

Le noyau 7.3.7 a tout ce que le module demande ; aucune des fonctions qu'il appelle n'a disparu depuis 7.1.

## Pistes en cours

- Révision de la carte : lire les broches comme le pilote de Samsung, avant d'essayer d'autres valeurs.
- Carte SIM non lue ; erreurs « Request processing is disabled » et « Incomplete IPC » de la RIL.
- VoLTE en dernier.

## Points d'attention

- **Révision de la carte** : le CP choisit ses réglages radio d'après une valeur transmise par le pilote. Avec une valeur fausse, il reste en « appels d'urgence seulement ». La valeur du S10 est à relever.
- **Identité du téléphone** : EFS et `cpefs` (IMEI, calibration) ne sont **jamais** écrits ; aucun identifiant n'entre dans le dépôt ni dans les journaux.
- **`*#06#`** : l'IMEI doit venir du modem lui-même. Deux défauts du code repris sont à corriger avant : `rild-lite` écrirait ces réponses dans le journal, et l'appli Téléphone enverrait `*#06#` comme un appel.
- Chaque écriture matérielle (registres PMU, appels au moniteur sécurisé) passe d'abord en simulation.
