// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/contacts : la page « modifier » (maquette « modifier » de la
 * fiche Contacts) : vignette de la photo, prénom, nom, surnom, société, les
 * numéros (ajouter, retirer, type), e-mail, adresse en une ligne (question 13
 * de l'étude), note, favori ; « annuler » et « enregistrer » en bas.
 * Une fiche venue de Google garde la règle de la 0.5 : la modification tient
 * tant que la personne ne change pas chez Google.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <string.h>
#include "contacts.h"

#define MARGE ZMC_MARGIN

static const char *const TYPES[] = { "mobile", "domicile", "travail", "autre" };

/* la case qui a le clavier, et sa taille la plus grande */
static char *case_de(int ch, size_t *max)
{
	struct zct_contact *b = &ct.brouillon;
	switch (ch) {
	case CH_PRENOM: *max = sizeof(b->prenom); return b->prenom;
	case CH_NOM: *max = sizeof(b->nom); return b->nom;
	case CH_SURNOM: *max = sizeof(b->surnom); return b->surnom;
	case CH_SOCIETE: *max = sizeof(b->societe); return b->societe;
	case CH_COURRIEL: *max = sizeof(ct.courriel); return ct.courriel;
	case CH_ADRESSE: *max = sizeof(ct.adresse); return ct.adresse;
	case CH_NOTE: *max = sizeof(b->note); return b->note;
	}
	if (ch >= CH_NUMERO && ch < CH_NUMERO + ct.n_numeros) {
		*max = 24;	/* un numéro, ses espaces compris */
		return ct.numeros[ch - CH_NUMERO];
	}
	return NULL;
}

void edition_commencer(const struct zct_contact *depuis, const char *numero)
{
	struct zct_contact *b = &ct.brouillon;
	zct_contact_liberer(b);
	zct_contact_init(b);
	ct.n_numeros = 0;
	ct.courriel[0] = ct.adresse[0] = ct.erreur[0] = 0;
	if (depuis) {
		b->id = depuis->id;
		snprintf(b->uid, sizeof(b->uid), "%s", depuis->uid);
		snprintf(b->source, sizeof(b->source), "%s", depuis->source);
		snprintf(b->etag, sizeof(b->etag), "%s", depuis->etag);
		snprintf(b->prenom, sizeof(b->prenom), "%s", depuis->prenom);
		snprintf(b->nom, sizeof(b->nom), "%s", depuis->nom);
		snprintf(b->surnom, sizeof(b->surnom), "%s", depuis->surnom);
		snprintf(b->societe, sizeof(b->societe), "%s", depuis->societe);
		snprintf(b->note, sizeof(b->note), "%s", depuis->note);
		snprintf(b->photo, sizeof(b->photo), "%s", depuis->photo);
		snprintf(b->photo_source, sizeof(b->photo_source), "%s", depuis->photo_source);
		b->favori = depuis->favori;
		b->cree_le = depuis->cree_le;
		for (int i = 0; i < depuis->n_numeros && ct.n_numeros < MAX_NUMEROS; i++) {
			struct zct_numero *n = zct_contact_ajouter_numero(b, depuis->numeros[i].type, depuis->numeros[i].numero);
			if (n)
				n->id = depuis->numeros[i].id;	/* gardé : l'appel rapide reste */
			snprintf(ct.numeros[ct.n_numeros], sizeof(ct.numeros[0]), "%s", depuis->numeros[i].numero);
			snprintf(ct.types[ct.n_numeros], sizeof(ct.types[0]), "%s", depuis->numeros[i].type);
			ct.ids[ct.n_numeros] = depuis->numeros[i].id;
			ct.n_numeros++;
		}
		/* tous gardés ; la page modifie le premier e-mail et la première adresse */
		for (int i = 0; i < depuis->n_courriels; i++)
			zct_contact_ajouter_courriel(b, depuis->courriels[i].type, depuis->courriels[i].adresse);
		for (int i = 0; i < depuis->n_adresses; i++) {
			struct zct_adresse *a = zct_contact_ajouter_adresse(b, depuis->adresses[i].type, depuis->adresses[i].libre);
			if (a)
				*a = depuis->adresses[i];
		}
		if (depuis->n_courriels)
			snprintf(ct.courriel, sizeof(ct.courriel), "%s", depuis->courriels[0].adresse);
		if (depuis->n_adresses)
			snprintf(ct.adresse, sizeof(ct.adresse), "%s", depuis->adresses[0].libre[0] ?
				depuis->adresses[0].libre : depuis->adresses[0].rue);
	}
	if (!ct.n_numeros) {
		snprintf(ct.numeros[0], sizeof(ct.numeros[0]), "%s", numero ? numero : "");
		snprintf(ct.types[0], sizeof(ct.types[0]), "mobile");
		ct.ids[0] = 0;
		ct.n_numeros = 1;
	}
	ct.focus = depuis ? -1 : CH_PRENOM;
}

bool edition_enregistrer(void)
{
	struct zct_contact *b = &ct.brouillon, fiche;
	ct.erreur[0] = 0;
	bool un_numero = false;
	for (int i = 0; i < ct.n_numeros; i++)
		if (ct.numeros[i][0]) {
			if (!zct_composable(ct.numeros[i])) {
				snprintf(ct.erreur, sizeof(ct.erreur), "%s", ZT_("A number takes digits, + * # and spaces only."));
				ct.focus = CH_NUMERO + i;
				return false;
			}
			un_numero = true;
		}
	if (!b->prenom[0] && !b->nom[0] && !b->surnom[0] && !b->societe[0] && !un_numero && !ct.courriel[0]) {
		snprintf(ct.erreur, sizeof(ct.erreur), "%s", ZT_("A name or a number is needed."));
		ct.focus = CH_PRENOM;
		return false;
	}
	/* la fiche à écrire : les numéros de la page, dans l'ordre de la page ;
	 * un numéro déjà là garde son identifiant (et donc son appel rapide) */
	fiche = *b;
	fiche.numeros = NULL;
	fiche.courriels = NULL;
	fiche.adresses = NULL;
	fiche.n_numeros = fiche.n_courriels = fiche.n_adresses = 0;
	fiche.affichage[0] = 0;
	for (int i = 0; i < ct.n_numeros; i++) {
		if (!ct.numeros[i][0])
			continue;
		struct zct_numero *n = zct_contact_ajouter_numero(&fiche, ct.types[i], ct.numeros[i]);
		if (n)
			n->id = ct.ids[i];
	}
	if (ct.courriel[0]) {
		struct zct_courriel *c = zct_contact_ajouter_courriel(&fiche, b->n_courriels ? b->courriels[0].type : "personnel", ct.courriel);
		if (c && b->n_courriels)
			c->id = b->courriels[0].id;
	}
	for (int i = 1; i < b->n_courriels; i++)
		zct_contact_ajouter_courriel(&fiche, b->courriels[i].type, b->courriels[i].adresse);
	if (ct.adresse[0]) {
		struct zct_adresse *a = zct_contact_ajouter_adresse(&fiche, b->n_adresses ? b->adresses[0].type : "domicile", ct.adresse);
		if (a && b->n_adresses && !strcmp(b->adresses[0].libre, ct.adresse)) {
			*a = b->adresses[0];	/* inchangée : ses champs séparés restent */
		} else if (a && b->n_adresses) {
			a->id = b->adresses[0].id;
		}
	}
	for (int i = 1; i < b->n_adresses; i++) {
		struct zct_adresse *a = zct_contact_ajouter_adresse(&fiche, b->adresses[i].type, b->adresses[i].libre);
		if (a)
			*a = b->adresses[i];
	}
	/* deux numéros de la page ne gardent pas le même identifiant */
	for (int i = 0; i < fiche.n_numeros; i++)
		for (int j = i + 1; j < fiche.n_numeros; j++)
			if (fiche.numeros[i].id && fiche.numeros[i].id == fiche.numeros[j].id)
				fiche.numeros[j].id = 0;
	int rc = zct_contact_enregistrer(ct.t, &fiche);
	int64_t id = fiche.id;
	zct_contact_liberer(&fiche);
	if (rc != ZCT_OK) {
		snprintf(ct.erreur, sizeof(ct.erreur), "%s", ZT_("Not saved."));
		return false;
	}
	contacts_recharger();
	contacts_ouvrir_fiche(id, P_LISTE);
	return true;
}

double edition_dessiner(cairo_t *cr)
{
	struct zct_contact *b = &ct.brouillon;
	double l = zmc.width - 2 * MARGE;
	double y = zmc_header(cr, b->id ? "edit" : "new");

	/* la vignette et ce qu'elle fait */
	char lettres[16] = "";
	struct zc_couleur col;
	cairo_surface_t *s = b->photo[0] ? photo_contact(ct.t, b->photo, 64 * (zmc.scale > 0 ? zmc.scale : 1)) : NULL;
	if (s) {
		zmc_picture(cr, s, MARGE, y, 64);
	} else {
		if (!zc_initiales(lettres, sizeof(lettres), b->prenom, b->nom))
			zc_initiales(lettres, sizeof(lettres), b->surnom[0] ? b->surnom : "+", "");
		char graine[24];
		snprintf(graine, sizeof(graine), "id:%lld", (long long)b->id);
		zc_couleur_tirer(&col, zc_graine_texte(b->id ? graine : "nouveau"));
		zc_pastille(cr, lettres, &col, MARGE, y, 64);
	}
	cairo_set_source_rgb(cr, 0.8, 0.8, 0.8);
	zmc_text(cr, s ? "tap to remove the photo" : "a photo: from Gallery, « share » to People",
		FONT_REGULAR, 13, MARGE + 76, y + 14, l - 76);
	zmc_add_hit(MARGE, y, l, 64, ACT_PHOTO, 0);
	y += 76;

	y = zmc_textbox(cr, y, "first name", b->prenom, ct.focus == CH_PRENOM, ACT_CHAMP, CH_PRENOM);
	y = zmc_textbox(cr, y, "last name", b->nom, ct.focus == CH_NOM, ACT_CHAMP, CH_NOM);
	y = zmc_textbox(cr, y, "nickname", b->surnom, ct.focus == CH_SURNOM, ACT_CHAMP, CH_SURNOM);
	y = zmc_textbox(cr, y, "company", b->societe, ct.focus == CH_SOCIETE, ACT_CHAMP, CH_SOCIETE);
	for (int i = 0; i < ct.n_numeros; i++) {
		y = zmc_textbox(cr, y, contacts_type_affiche(ct.types[i]), ct.numeros[i], ct.focus == CH_NUMERO + i,
			ACT_CHAMP, CH_NUMERO + i);
		if (ct.focus == CH_NUMERO + i) {
			/* sous la case qui a le clavier : son type, et la retirer */
			cairo_set_source_rgb(cr, 1, 1, 1);
			char t[80];
			snprintf(t, sizeof(t), ZT_("type: %s (tap to change)"), ZT_(contacts_type_affiche(ct.types[i])));
			zmc_accent(cr);
			zmc_text_line_raw(cr, t, FONT_REGULAR, 14, MARGE, y, l * 0.62);
			zmc_add_hit(MARGE, y - 8, l * 0.62, 34, ACT_TYPE, i);
			cairo_set_source_rgb(cr, 0.7, 0.7, 0.7);
			zmc_text_line(cr, "remove", FONT_REGULAR, 14, MARGE + l * 0.7, y, l * 0.3);
			zmc_add_hit(MARGE + l * 0.66, y - 8, l * 0.34, 34, ACT_RETIRER_NUMERO, i);
			y += 30;
		}
	}
	if (ct.n_numeros < MAX_NUMEROS)
		y = zmc_entry(cr, y, "add a number", "mobile, home, work or other", ACT_AJOUTER_NUMERO, 0);
	y = zmc_textbox(cr, y, "e-mail", ct.courriel, ct.focus == CH_COURRIEL, ACT_CHAMP, CH_COURRIEL);
	y = zmc_textbox(cr, y, "address", ct.adresse, ct.focus == CH_ADRESSE, ACT_CHAMP, CH_ADRESSE);
	y = zmc_textbox(cr, y, "Note", b->note, ct.focus == CH_NOTE, ACT_CHAMP, CH_NOTE);
	y = zmc_switch(cr, y + 4, "favourite", b->favori, ACT_FAVORI_MODIF);
	if (ct.erreur[0]) {
		cairo_set_source_rgb(cr, 0.9, 0.08, 0);
		y += zmc_text_raw(cr, ct.erreur, FONT_REGULAR, 13.5, MARGE, y, l) + 10;
	}
	y += 8;
	double w = (l - 10) / 2;
	zmc_button(cr, MARGE, y, w, "cancel", ACT_ANNULER, 0);
	zmc_button(cr, MARGE + w + 10, y, w, "save", ACT_ENREGISTRER, 0);
	return y + 70;
}

void edition_activer(int action, int arg)
{
	struct zct_contact *b = &ct.brouillon;
	ct.erreur[0] = 0;
	switch (action) {
	case ACT_CHAMP:
		ct.focus = arg;
		zmc_keyboard(true);
		break;
	case ACT_TYPE:
		if (arg >= 0 && arg < ct.n_numeros) {
			int k = 0;
			while (k < 4 && strcmp(TYPES[k], ct.types[arg]))
				k++;
			snprintf(ct.types[arg], sizeof(ct.types[0]), "%s", TYPES[(k + 1) % 4]);
		}
		break;
	case ACT_AJOUTER_NUMERO:
		if (ct.n_numeros < MAX_NUMEROS) {
			ct.numeros[ct.n_numeros][0] = 0;
			ct.ids[ct.n_numeros] = 0;
			snprintf(ct.types[ct.n_numeros], sizeof(ct.types[0]), "%s", ct.n_numeros ? "domicile" : "mobile");
			ct.focus = CH_NUMERO + ct.n_numeros++;
			zmc_keyboard(true);
		}
		break;
	case ACT_RETIRER_NUMERO:
		if (arg >= 0 && arg < ct.n_numeros) {
			memmove(ct.numeros[arg], ct.numeros[arg + 1], (size_t)(ct.n_numeros - arg - 1) * sizeof(ct.numeros[0]));
			memmove(ct.types[arg], ct.types[arg + 1], (size_t)(ct.n_numeros - arg - 1) * sizeof(ct.types[0]));
			memmove(ct.ids + arg, ct.ids + arg + 1, (size_t)(ct.n_numeros - arg - 1) * sizeof(ct.ids[0]));
			ct.n_numeros--;
			ct.focus = -1;
		}
		break;
	case ACT_FAVORI_MODIF:
		b->favori = !b->favori;
		break;
	case ACT_PHOTO:
		if (b->id && b->photo[0] && photo_contact_retirer(ct.t, b->id) == ZCT_OK) {
			b->photo[0] = 0;
			b->photo_source[0] = 0;
		}
		break;
	case ACT_ENREGISTRER:
		if (edition_enregistrer()) {
			ct.focus = -1;
			zmc_keyboard(false);
			zmc_haptic("click");
			zmc_go(P_FICHE, -1);
		}
		break;
	case ACT_ANNULER:
		ct.focus = -1;
		zmc_keyboard(false);
		zmc_go(b->id && ct.fiche.id ? P_FICHE : P_LISTE, -1);
		break;
	}
}

void edition_taper(const char *typed)
{
	size_t max;
	char *f = case_de(ct.focus, &max);
	if (!f)
		return;
	ct.erreur[0] = 0;
	size_t n = strlen(f);
	if (typed[0] == '\b') {
		while (n > 0 && ((unsigned char)f[n - 1] & 0xc0) == 0x80)
			n--;
		f[n > 0 ? n - 1 : 0] = 0;
		return;
	}
	if (typed[0] == '\n') {
		/* à la case suivante ; après la dernière, enregistrer */
		if (ct.focus < CH_NOTE)
			ct.focus = ct.focus == CH_SOCIETE ? CH_NUMERO : ct.focus + 1;
		else if (ct.focus >= CH_NUMERO)
			ct.focus = ct.focus + 1 < CH_NUMERO + ct.n_numeros ? ct.focus + 1 : CH_COURRIEL;
		else
			edition_activer(ACT_ENREGISTRER, 0);
		return;
	}
	if (ct.focus >= CH_NUMERO && !strchr("0123456789+*# ", typed[0]))
		return;	/* un numéro ne prend que ce qui se compose */
	if (n + strlen(typed) + 1 > max)
		return;
	/* un prénom, un nom commencent par une capitale */
	if (n == 0 && (ct.focus == CH_PRENOM || ct.focus == CH_NOM) && typed[0] >= 'a' && typed[0] <= 'z' && !typed[1]) {
		f[0] = (char)(typed[0] - 32);
		f[1] = 0;
		return;
	}
	strcat(f, typed);
}
