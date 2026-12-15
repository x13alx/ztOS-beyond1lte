// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zct-google : l'outil par lequel la synchronisation Google
 * (zrn-contacts-sync, en Python) écrit dans la base de téléphonie. Le script
 * parle au réseau ; l'outil seul touche la base, par la bibliothèque zct (même
 * clé des numéros, même pliage que les applis : un seul propriétaire du schéma).
 *
 * Protocole, sur l'entrée standard : une commande par ligne, champs séparés
 * par une tabulation, chaque champ échappé (\n, \t, \\) ; une réponse par
 * ligne sur la sortie : « ok … » ou « erreur … ». Rien n'est écrit au journal :
 * ni nom, ni numéro, ni jeton (l'outil n'en voit jamais).
 *
 *   debut COMPLETE REBASE	ouvre la transaction (0 ou 1)
 *   fiche UID ETAG PRÉNOM NOM AFFICHAGE SURNOM SOCIÉTÉ NOTE
 *   numero TYPE NUMÉRO	|  courriel TYPE ADRESSE
 *   adresse TYPE RUE CODE VILLE PAYS LIBRE
 *   fin_fiche			range la fiche (règle de la 0.5)
 *   retirer UID		supprimée chez Google
 *   absents			synchro complète : ce qui n'a pas été cité part
 *   etag UID ETAG		reprise de state.json de la 0.5
 *   valider | annuler		ferme la transaction ; « ok ajoutes=… modifies=… retires=… inchanges=… »
 *   photo UID [NOM]		la photo Google posée dans photos/ (vide : aucune)
 *   dossier			« ok CHEMIN » : où poser les photos
 *   connus			« ok N » : fiches Google dans la base
 *   deconnexion		les fiches Google deviennent locales
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "outil.h"

#define CHAMPS 10

static const char *const types_numero[] = { "mobile", "domicile", "travail", "autre", NULL };

static int decouper(char *ligne, char *ch[CHAMPS])
{
	int n = 0;
	char *c = ligne;
	while (c && n < CHAMPS) {
		char *tab = strchr(c, '\t');
		if (tab)
			*tab = 0;
		zct_desechapper(c, strlen(c) + 1, c);
		ch[n++] = c;
		c = tab ? tab + 1 : NULL;
	}
	for (int i = n; i < CHAMPS; i++)
		ch[i] = "";
	return n;
}

static const char *type_valide(const char *t, const char *const *liste, const char *defaut)
{
	for (; *liste; liste++)
		if (!strcmp(t, *liste))
			return t;
	return defaut;
}

int outil_ligne(struct outil *o, char *ligne, FILE *sortie)
{
	char *ch[CHAMPS];
	int rc = ZCT_OK;
	ligne[strcspn(ligne, "\r\n")] = 0;
	if (!ligne[0])
		return 0;
	decouper(ligne, ch);
	const char *mot = ch[0];

	if (!strcmp(mot, "debut")) {
		if (o->ouverte) {
			fprintf(sortie, "erreur deja ouverte\n");
			return 1;
		}
		memset(&o->compte, 0, sizeof(o->compte));
		o->complete = !strcmp(ch[1], "1");
		o->rebase = !strcmp(ch[2], "1");
		rc = zct_google_debut(o->t);
		o->ouverte = rc == ZCT_OK;
	} else if (!strcmp(mot, "fiche")) {
		zct_contact_liberer(&o->fiche);
		zct_contact_init(&o->fiche);
		struct zct_contact *c = &o->fiche;
		snprintf(c->uid, sizeof(c->uid), "%s", ch[1]);
		snprintf(c->etag, sizeof(c->etag), "%s", ch[2]);
		snprintf(c->prenom, sizeof(c->prenom), "%s", ch[3]);
		snprintf(c->nom, sizeof(c->nom), "%s", ch[4]);
		snprintf(c->affichage, sizeof(c->affichage), "%s", ch[5]);
		snprintf(c->surnom, sizeof(c->surnom), "%s", ch[6]);
		snprintf(c->societe, sizeof(c->societe), "%s", ch[7]);
		snprintf(c->note, sizeof(c->note), "%s", ch[8]);
		o->en_fiche = true;
	} else if (!strcmp(mot, "numero") && o->en_fiche) {
		if (ch[2][0])
			zct_contact_ajouter_numero(&o->fiche, type_valide(ch[1], types_numero, "autre"), ch[2]);
	} else if (!strcmp(mot, "courriel") && o->en_fiche) {
		if (ch[2][0])
			zct_contact_ajouter_courriel(&o->fiche, ch[1], ch[2]);
	} else if (!strcmp(mot, "adresse") && o->en_fiche) {
		struct zct_adresse *a = zct_contact_ajouter_adresse(&o->fiche, ch[1], ch[6]);
		if (a) {
			snprintf(a->rue, sizeof(a->rue), "%s", ch[2]);
			snprintf(a->code_postal, sizeof(a->code_postal), "%s", ch[3]);
			snprintf(a->ville, sizeof(a->ville), "%s", ch[4]);
			snprintf(a->pays, sizeof(a->pays), "%s", ch[5]);
		}
	} else if (!strcmp(mot, "fin_fiche")) {
		if (!o->ouverte || !o->en_fiche) {
			fprintf(sortie, "erreur pas de fiche\n");
			return 1;
		}
		rc = zct_google_fiche(o->t, &o->fiche, o->complete, o->rebase, &o->compte);
		zct_contact_liberer(&o->fiche);
		o->en_fiche = false;
	} else if (!strcmp(mot, "retirer") && o->ouverte) {
		rc = zct_google_retirer(o->t, ch[1], &o->compte);
	} else if (!strcmp(mot, "absents") && o->ouverte) {
		rc = zct_google_absents(o->t, &o->compte);
	} else if (!strcmp(mot, "etag") && o->ouverte) {
		rc = zct_google_etag(o->t, ch[1], ch[2]);
	} else if (!strcmp(mot, "valider") || !strcmp(mot, "annuler")) {
		if (!o->ouverte) {
			fprintf(sortie, "erreur pas ouverte\n");
			return 1;
		}
		rc = zct_google_fin(o->t, !strcmp(mot, "valider"));
		o->ouverte = false;
		if (rc == ZCT_OK || !strcmp(mot, "annuler")) {
			fprintf(sortie, "ok ajoutes=%d modifies=%d retires=%d inchanges=%d\n", o->compte.ajoutes,
				o->compte.modifies, o->compte.retires, o->compte.inchanges);
			return 0;
		}
	} else if (!strcmp(mot, "photo")) {
		rc = zct_google_photo(o->t, ch[1], ch[2][0] ? ch[2] : NULL);
		if (rc == ZCT_REFUS || rc == ZCT_ABSENT) {
			fprintf(sortie, "ok garde\n");	/* photo d'ici, ou fiche absente : rien à faire */
			return 0;
		}
	} else if (!strcmp(mot, "dossier")) {
		fprintf(sortie, "ok %s/photos\n", zct_dossier(o->t));
		return 0;
	} else if (!strcmp(mot, "connus")) {
		fprintf(sortie, "ok %d\n", zct_google_connus(o->t));
		return 0;
	} else if (!strcmp(mot, "deconnexion")) {
		rc = zct_google_deconnexion(o->t);
	} else {
		fprintf(sortie, "erreur commande inconnue\n");
		return 1;
	}
	if (rc != ZCT_OK) {
		/* l'erreur de SQLite peut citer une valeur : seulement son code */
		fprintf(sortie, "erreur %d\n", rc);
		return 1;
	}
	fprintf(sortie, "ok\n");
	return 0;
}
