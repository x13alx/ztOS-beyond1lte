# GPU

État : **fonctionnel** depuis la 0.4. Le shell ztMETRO rend sur le GPU.

## Le matériel

- **Mali-G76 MP12** (Bifrost, r0p0), identifiant `0x7211`.
- Pilote libre **Panfrost** dans le noyau, **Mesa** côté système : OpenGL ES 3.1.

## Ce qu'il a fallu

Panfrost connaît le G76, mais pas son intégration dans l'Exynos 9820. Six correctifs, dans `kernel/beyond1lte/panfrost/` :

| Correctif | Rôle |
|---|---|
| `0001-exynos9820-aarch64-pgtable` | table de pages au format AArch64 4K (quirk `AARCH64_4K`, venu de MediaTek), comme sur le S10 5G |
| `0002-pmu-power-check` | vérifie l'alimentation du bloc G3D avant d'y toucher |
| `0003-g76-r0p0-ttrx-921` | erratum du G76 r0p0 |
| `0004-coherency-enable` | cohérence des caches |
| `0005-mmu-init-interrupts` | interruptions de la MMU au démarrage. Inutile depuis Linux 7.3 |
| `0006-dry` | paramètre `dry` : le pilote peut se charger en simulation |

Le service `zgpu-b1lte` charge Panfrost **avant** le shell. wlroots choisit alors le rendu GLES2 sur le GPU au lieu du rendu logiciel (llvmpipe). Un garde-fou empêche une boucle de démarrage si le pilote plante, et une image BOOT de secours sans GPU existe (`zboot.gpu=off`).

## Mesures

`glmark2-es2-wayland -b build:duration=10`, plein écran (1644 × 3140), dans ztMETRO :

| Configuration | Images/s |
|---|---|
| Rendu logiciel (llvmpipe) | 39 |
| Panfrost, Linux 7.1 | 401 |
| Panfrost, Linux 7.3.7 | 425 |

Aucune faute de Panfrost relevée pendant les mesures.

## Pas encore

- Réglage dynamique de la fréquence du GPU (DVFS) : il tourne à la fréquence laissée par S-Boot.
- Décodage vidéo matériel (MFC).
