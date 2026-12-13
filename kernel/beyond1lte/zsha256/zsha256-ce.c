/* zsha256 : la compression SHA-256 par les instructions SHA-2 de ARMv8
 * (SHA256H, SHA256H2, SHA256SU0, SHA256SU1), par les fonctions de
 * arm_neon.h. Compilé seul, avec -march=armv8-a+crypto ; appelé seulement
 * si le noyau annonce HWCAP_SHA2 (zsha256.c). Écrit pour ztOS beyond1lte,
 * 2026-12-12.
 *
 * Quatre registres portent les mots du message, quatre par registre ; à
 * chaque groupe de quatre tours, le registre consommé est remplacé par les
 * quatre mots suivants du programme de message (FIPS 180-4, 6.2.2, étape 1),
 * calculés par SU0 puis SU1, jusqu'au mot 63. */
#include <arm_neon.h>
#include "zsha256.h"

void zsha256_blocs_ce(uint32_t st[8], const uint8_t *p, size_t n)
{
	uint32x4_t abcd = vld1q_u32(st);
	uint32x4_t efgh = vld1q_u32(st + 4);

	while (n--) {
		uint32x4_t abcd0 = abcd, efgh0 = efgh;
		uint32x4_t m[4];
		int g;

		/* les mots du bloc sont gros-boutistes */
		for (g = 0; g < 4; g++)
			m[g] = vreinterpretq_u32_u8(vrev32q_u8(vld1q_u8(p + 16 * g)));
		for (g = 0; g < 16; g++) {
			uint32x4_t wk = vaddq_u32(m[g & 3], vld1q_u32(zsha256_k + 4 * g));
			uint32x4_t a = abcd;

			abcd = vsha256hq_u32(abcd, efgh, wk);
			efgh = vsha256h2q_u32(efgh, a, wk);
			if (g < 12)
				m[g & 3] = vsha256su1q_u32(vsha256su0q_u32(m[g & 3], m[(g + 1) & 3]),
							   m[(g + 2) & 3], m[(g + 3) & 3]);
		}
		abcd = vaddq_u32(abcd, abcd0);
		efgh = vaddq_u32(efgh, efgh0);
		p += 64;
	}
	vst1q_u32(st, abcd);
	vst1q_u32(st + 4, efgh);
}
