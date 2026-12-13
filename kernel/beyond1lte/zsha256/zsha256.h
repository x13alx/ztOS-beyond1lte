/* zsha256 : SHA-256 (FIPS 180-4) pour zflash, dans la recovery de ztOS
 * beyond1lte. Écrit pour ztOS, 2026-12-12 (recovery 1.2, piste 1 de
 * docs/etudes/etude-duree-installation.md). Voir zsha256.c. */
#ifndef ZSHA256_H
#define ZSHA256_H
#include <stddef.h>
#include <stdint.h>

/* constantes de tour (FIPS 180-4, 4.2.2), partagées par les deux versions */
extern const uint32_t zsha256_k[64];

/* traite n blocs de 64 octets ; st : les huit mots d'état */
void zsha256_blocs_c(uint32_t st[8], const uint8_t *p, size_t n);
void zsha256_blocs_ce(uint32_t st[8], const uint8_t *p, size_t n);

#endif
