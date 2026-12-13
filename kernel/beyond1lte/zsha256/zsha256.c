/* zsha256 : SHA-256 (FIPS 180-4) pour zflash, dans la recovery de ztOS
 * beyond1lte. Écrit pour ztOS, 2026-12-12 (recovery 1.2 ; piste 1 de
 * docs/etudes/etude-duree-installation.md, branche 052-outils). Notre code :
 * l'algorithme suit FIPS 180-4, sections 4.2.2, 5.1.1, 5.3.3 et 6.2.
 *
 *   zsha256 [-g]                       SHA-256 de l'entrée standard
 *   zsha256 [-g] FICHIER               SHA-256 du fichier
 *   zsha256 [-g] -r PERIPH DEBUT NOMBRE
 *                 RELECTURE DIRECTE : NOMBRE Mio de PERIPH à partir du Mio
 *                 DEBUT, ouvert avec O_DIRECT : les octets viennent du
 *                 stockage, jamais du cache du noyau. Une lecture courte
 *                 (fin du périphérique) ou en erreur : code 1, rien affiché.
 *   zsha256 -i    la version qui serait prise : « sha2 » (instructions
 *                 SHA-2 du processeur) ou « c » (C générique)
 *   -g            force le C générique (essais)
 *
 * Sortie : les 64 chiffres hexadécimaux et un saut de ligne, rien d'autre.
 * Codes : 0 ; 1 lecture impossible ; 2 usage. Les instructions SHA-2 ne sont
 * prises que si le noyau les annonce (getauxval(AT_HWCAP) & HWCAP_SHA2).
 * zflash ne s'y fie qu'après l'avoir comparé à sha256sum de busybox, à
 * chaque démarrage (zflash-b1lte.sh). Statique, sans aucune dépendance. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/auxv.h>
#include <unistd.h>
#include "zsha256.h"

#ifndef HWCAP_SHA2
#define HWCAP_SHA2 (1UL << 6)	/* arch/arm64/include/uapi/asm/hwcap.h */
#endif
#define MIO 1048576UL

const uint32_t zsha256_k[64] = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};

static uint32_t rotd(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

void zsha256_blocs_c(uint32_t st[8], const uint8_t *p, size_t n)
{
	while (n--) {
		uint32_t w[64], a, b, c, d, e, f, g, h;
		int t;

		for (t = 0; t < 16; t++)
			w[t] = (uint32_t)p[4 * t] << 24 | (uint32_t)p[4 * t + 1] << 16 |
			       (uint32_t)p[4 * t + 2] << 8 | p[4 * t + 3];
		for (; t < 64; t++) {
			uint32_t s0 = rotd(w[t - 15], 7) ^ rotd(w[t - 15], 18) ^ (w[t - 15] >> 3);
			uint32_t s1 = rotd(w[t - 2], 17) ^ rotd(w[t - 2], 19) ^ (w[t - 2] >> 10);
			w[t] = w[t - 16] + s0 + w[t - 7] + s1;
		}
		a = st[0]; b = st[1]; c = st[2]; d = st[3];
		e = st[4]; f = st[5]; g = st[6]; h = st[7];
		for (t = 0; t < 64; t++) {
			uint32_t t1 = h + (rotd(e, 6) ^ rotd(e, 11) ^ rotd(e, 25)) + ((e & f) ^ (~e & g)) +
				      zsha256_k[t] + w[t];
			uint32_t t2 = (rotd(a, 2) ^ rotd(a, 13) ^ rotd(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
			h = g; g = f; f = e; e = d + t1;
			d = c; c = b; b = a; a = t1 + t2;
		}
		st[0] += a; st[1] += b; st[2] += c; st[3] += d;
		st[4] += e; st[5] += f; st[6] += g; st[7] += h;
		p += 64;
	}
}

static void (*blocs)(uint32_t *, const uint8_t *, size_t) = zsha256_blocs_c;

struct ctx {
	uint32_t st[8];
	uint8_t reste[64];
	size_t nr;		/* octets en attente dans reste */
	uint64_t total;		/* octets reçus */
};

static void debut(struct ctx *c)
{
	static const uint32_t h0[8] = {	/* FIPS 180-4, 5.3.3 */
		0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
		0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
	};
	memcpy(c->st, h0, sizeof(h0));
	c->nr = 0;
	c->total = 0;
}

static void ajoute(struct ctx *c, const uint8_t *p, size_t n)
{
	c->total += n;
	if (c->nr) {
		size_t k = 64 - c->nr < n ? 64 - c->nr : n;

		memcpy(c->reste + c->nr, p, k);
		c->nr += k; p += k; n -= k;
		if (c->nr < 64)
			return;
		blocs(c->st, c->reste, 1);
		c->nr = 0;
	}
	if (n >= 64) {
		blocs(c->st, p, n / 64);
		p += n & ~(size_t)63;
		n &= 63;
	}
	memcpy(c->reste, p, n);
	c->nr = n;
}

/* FIPS 180-4, 5.1.1 : un bit 1, des zéros, la longueur en bits sur 64 bits */
static void fin(struct ctx *c, char hex[65])
{
	uint64_t bits = c->total * 8;
	uint8_t pad[72] = { 0x80 };
	size_t np = (c->nr < 56 ? 56 : 120) - c->nr;
	int i;

	for (i = 0; i < 8; i++)
		pad[np + i] = (uint8_t)(bits >> (56 - 8 * i));
	ajoute(c, pad, np + 8);
	for (i = 0; i < 8; i++)
		snprintf(hex + 8 * i, 9, "%08x", c->st[i]);
}

static uint8_t *tampon(void)
{
	void *b = NULL;

	if (posix_memalign(&b, 4096, MIO) != 0)
		return NULL;
	return b;
}

static int lire_fd(int fd, struct ctx *c)
{
	uint8_t *b = tampon();
	ssize_t r;

	if (!b)
		return -1;
	for (;;) {
		r = read(fd, b, MIO);
		if (r < 0 && errno == EINTR)
			continue;
		if (r < 0) {
			free(b);
			return -1;
		}
		if (r == 0)
			break;
		ajoute(c, b, (size_t)r);
	}
	free(b);
	return 0;
}

/* NOMBRE Mio à partir du Mio DEBUT, en O_DIRECT, par blocs de 1 Mio alignés */
static int lire_direct(const char *dev, uint64_t debut_mio, uint64_t n_mio, struct ctx *c)
{
	uint8_t *b;
	uint64_t k;
	int fd = open(dev, O_RDONLY | O_DIRECT | O_CLOEXEC);

	if (fd < 0) {
		fprintf(stderr, "zsha256: %s : %s\n", dev, strerror(errno));
		return -1;
	}
	b = tampon();
	if (!b) {
		close(fd);
		return -1;
	}
	for (k = 0; k < n_mio; k++) {
		off_t pos = (off_t)((debut_mio + k) * MIO);
		size_t eu = 0;

		while (eu < MIO) {
			ssize_t r = pread(fd, b + eu, MIO - eu, pos + (off_t)eu);

			if (r < 0 && errno == EINTR)
				continue;
			if (r <= 0) {
				fprintf(stderr, "zsha256: %s : %s au Mio %llu\n", dev,
					r < 0 ? strerror(errno) : "fin du peripherique",
					(unsigned long long)(debut_mio + k));
				free(b);
				close(fd);
				return -1;
			}
			eu += (size_t)r;
		}
		ajoute(c, b, MIO);
	}
	free(b);
	close(fd);
	return 0;
}

/* un nombre décimal, chiffres seulement, au plus 2^40 (Mio : 1 Eio) */
static int nombre(const char *s, uint64_t *v)
{
	uint64_t x = 0;

	if (!*s)
		return -1;
	for (; *s; s++) {
		if (*s < '0' || *s > '9')
			return -1;
		x = x * 10 + (uint64_t)(*s - '0');
		if (x > (1ULL << 40))
			return -1;
	}
	*v = x;
	return 0;
}

static int usage(void)
{
	fputs("usage : zsha256 [-g] [FICHIER] | zsha256 [-g] -r PERIPH DEBUT_MIO NOMBRE_MIO | zsha256 -i\n", stderr);
	return 2;
}

int main(int argc, char **argv)
{
	struct ctx c;
	char hex[65];
	int i = 1, generique = 0, r;

	if (getauxval(AT_HWCAP) & HWCAP_SHA2)
		blocs = zsha256_blocs_ce;
	if (argc == 2 && strcmp(argv[1], "-i") == 0) {
		puts(blocs == zsha256_blocs_ce ? "sha2" : "c");
		return 0;
	}
	if (i < argc && strcmp(argv[i], "-g") == 0) {
		generique = 1;
		i++;
	}
	if (generique)
		blocs = zsha256_blocs_c;
	debut(&c);
	if (i == argc) {
		r = lire_fd(0, &c);
	} else if (strcmp(argv[i], "-r") == 0) {
		uint64_t d, n;

		if (argc - i != 4 || nombre(argv[i + 2], &d) || nombre(argv[i + 3], &n) || n == 0)
			return usage();
		r = lire_direct(argv[i + 1], d, n, &c);
	} else if (argc - i == 1 && argv[i][0] != '-') {
		int fd = open(argv[i], O_RDONLY | O_CLOEXEC);

		if (fd < 0) {
			fprintf(stderr, "zsha256: %s : %s\n", argv[i], strerror(errno));
			return 1;
		}
		r = lire_fd(fd, &c);
		close(fd);
	} else {
		return usage();
	}
	if (r)
		return 1;
	fin(&c, hex);
	if (printf("%s\n", hex) < 0 || fflush(stdout))
		return 1;
	return 0;
}
