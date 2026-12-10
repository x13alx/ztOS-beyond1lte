# L'appareil : Galaxy S10 (SM-G973F)

| | |
|---|---|
| Modèle | Samsung Galaxy S10, **SM-G973F** (variante européenne) |
| Nom de code | `beyond1lte` |
| SoC | Exynos 9820 (2 cœurs Samsung M4, 2 × Cortex-A75, 4 × Cortex-A55), 8 Go de RAM |
| Famille | `exynos9820` : S10e `beyond0lte`, S10+ `beyond2lte`, S10 5G `beyondx` |
| Démarrage | S-Boot de Samsung → uniLoader (carte `board-beyond1lte`) → noyau Linux |

## Point de départ : le portage du S10 5G

Ce portage reprend celui du Galaxy S10 5G, [omonullos-beyondx](https://github.com/urinbayevoff/omonullos-beyondx) (commit `b05e159`), qui fait tourner ztOS sur le même SoC.

La comparaison des device trees Samsung des deux modèles (sources LineageOS `android_kernel_samsung_exynos9820`, commit `a412cfa`) aboutit à une conclusion simple : **le S10 est, côté matériel, un S10 5G sans le modem 5G**. Tous les composants déclarés du S10 existent sur le S10 5G ; l'inverse n'est pas vrai (16 de plus sur le S10 5G, dont le modem S5100, la caméra ToF et la charge directe).

## Composant par composant

| Composant | S10 (`beyond1lte`) | S10 5G (`beyondx`) | Conséquence |
|---|---|---|---|
| SoC, mémoire | Exynos 9820, 8 Go | idem | carte mémoire reprise, vérifiée sur l'arbre « live » du téléphone |
| Écran | DDI S6E3HA9, 1440 × 3040, DSC, 4 voies | idem, dalle un peu plus grande | `bx-decon` reprend le pipeline laissé par S-Boot sans le reconfigurer : indépendant de la dalle |
| GPU | Mali-G76 MP12 | idem | Panfrost, même correctif `AARCH64_4K` |
| Tactile | Y771 à `0x48` sur `hsi2c_10` | idem (pilote mainline `s6sy761`) | seul le nom du firmware diffère |
| Boutons | Vol+ `gpa0-3`, Vol− `gpa0-4`, Bixby `gpa0-6`, marche `gpa2-4` | idem | identique |
| Charge, jauge | MAX77705 | MAX77705 + PCA9468 (charge directe) | plus simple : pas de charge directe |
| Batterie | **3 400 mAh** | 4 500 mAh | paramètres de jauge et tables de température propres au S10 |
| Wi-Fi, Bluetooth | BCM4375 en PCIe | idem | firmware lu sur le téléphone |
| Son | ABOX + CS47L93 + 2 × CS35L40 | idem | même chaîne |
| Capteurs | hub SSP | idem | capteurs annexes différents |
| Modem | **Shannon S5000AP intégré seul** (mémoire partagée) | S5000AP + **S5100 5G en PCIe** | tout ce qui concerne le S5100 est retiré |
| USB, thermistances | réglages propres | | valeurs du S10 reprises |
| Propre au S10 | radio FM RTC6213N | — | non utilisée |

## Partitions utilisées

| Partition | Rôle sous ztOS |
|---|---|
| BOOT | uniLoader, noyau, initramfs `zboot` |
| USERDATA | système ztOS (ext4, étiquette `ZR_ARCH`) |
| RECOVERY | recovery de la ROM précédente, gardée pour le secours |
| `system`, `vendor`, `product` | ROM précédente, intactes ; une partie des firmwares (Wi-Fi, son) est lue dans `vendor` |
| EFS, `cpefs`, `radio` | jamais écrites |

Toutes sont cherchées par leur nom au démarrage, jamais par un numéro fixe.

## Précautions propres à ce SoC

- Ne jamais flasher `sboot.bin` seul : chaîne de démarrage TEEGRIS, téléphone perdu.
- Pas de PSCI pour le redémarrage : le noyau passe par le registre `SWRESET` du PMU.
- Pas encore de veille profonde : un essai réussi, à compléter ; coupée dans la version installée.
