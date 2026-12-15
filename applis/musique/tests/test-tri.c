// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Banc de tri.c : clé de tri, extensions audio. Sans base ni moteur.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "mu.h"

#include <stdio.h>
#include <string.h>

static int echecs;

static void cle(const char *texte, const char *attendu)
{
	char s[128];
	mu_cle_tri(s, sizeof(s), texte);
	if (strcmp(s, attendu)) {
		printf("ECHEC cle « %s » : « %s », attendu « %s »\n", texte, s, attendu);
		echecs++;
	}
}

static void audio(const char *nom, bool attendu)
{
	if (mu_est_audio(nom) != attendu) {
		printf("ECHEC audio « %s » : attendu %d\n", nom, attendu);
		echecs++;
	}
}

int main(void)
{
	cle("Édith Piaf", "edith piaf");
	cle("EDITH PIAF", "edith piaf");
	cle("The Beatles", "beatles");
	cle("Les Rita Mitsouko", "rita mitsouko");
	cle("L'Impératrice", "imperatrice");
	cle("L\xE2\x80\x99Imp\xC3\xA9ratrice", "imperatrice");	/* apostrophe typographique */
	cle("La", "la");			/* un article seul n'est pas retiré */
	cle("Le", "le");
	cle("  Björk  ", "bjork");
	cle("Sigur  Rós", "sigur ros");	/* espaces doublés */
	cle("Mötley Crüe", "motley crue");
	cle("Œuvres", "oeuvres");
	cle("Straße", "strasse");
	cle("Dvořák", "dvorak");
	cle("Łódź", "lodz");
	cle("Ænima", "aenima");
	cle("Une nuit", "nuit");
	cle("Unité", "unite");		/* « un » sans espace n'est pas un article */
	cle("Thelonious Monk", "thelonious monk");
	cle("宇多田ヒカル", "宇多田ヒカル");	/* autre écriture : gardée */
	cle("", "");
	cle(NULL, "");
	cle("AC/DC", "ac/dc");
	cle("Ça ira", "ca ira");

	/* coupure : jamais au milieu d'un caractère, jamais de débordement */
	char court[6];
	size_t n = mu_cle_tri(court, sizeof(court), "abcdefghij");
	if (n != 5 || strcmp(court, "abcde")) {
		printf("ECHEC coupure : « %s » (%zu)\n", court, n);
		echecs++;
	}
	n = mu_cle_tri(court, sizeof(court), "宇多田");	/* 3 octets par caractère : un seul tient */
	if (n != 3) {
		printf("ECHEC coupure UTF-8 : %zu octets\n", n);
		echecs++;
	}

	audio("a.mp3", true);
	audio("A.FLAC", true);
	audio("morceau.final.Opus", true);
	audio("liste.m3u", false);
	audio("image.jpg", false);
	audio("sans-extension", false);
	audio("dossier.mp3/fichier", false);
	audio(".mp3", true);
	if (strcmp(mu_extension("/a/b.c/d.M4A"), "m4a")) {
		printf("ECHEC extension\n");
		echecs++;
	}
	if (mu_fnv1a("a", 1) != 0xaf63dc4c8601ec8cull) {	/* valeur de référence de FNV-1a 64 */
		printf("ECHEC fnv1a\n");
		echecs++;
	}

	printf("%s test-tri (%d KO)\n", echecs ? "ECHEC" : "REUSSI", echecs);
	return echecs != 0;
}
