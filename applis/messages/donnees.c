// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : les données de Messages, par la bibliothèque de
 * téléphonie (zct). La liste des conversations est en mémoire (peu de
 * lignes) ; un fil n'est lu que par tranches (MSG_TRANCHE messages), le plus
 * récent d'abord : plus de plafond de 500 messages, et jamais tout un long
 * fil en mémoire.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Repris en idée de ztmessages.c (beyondx b05e159 et nos correctifs) : les
 * règles d'envoi (numéro de 3 à 21 chiffres, un expéditeur en lettres ne
 * reçoit pas de réponse, texte de 1 800 octets au plus), le brouillon gardé
 * quand l'envoi échoue, le compte des parties d'un SMS comme zmodemd les
 * découpe (0131). Refait : tout le rangement (la base au lieu de sept
 * fichiers), les états d'envoi rapprochés par un jeton (zct), le brouillon
 * gardé dès qu'on quitte une conversation.
 */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "messages.h"

struct msg_donnees msg;

/* Demandée au shell 21 (fichier « prêt » du shell 2, demande 1) : remettre un
 * message en échec « en attente », avec un jeton neuf, sans en écrire un
 * second. Déclarée faible : tant que la bibliothèque ne l'a pas, son adresse
 * est nulle et Messages garde l'ancien chemin (un nouveau message) ; le jour
 * où elle l'a, elle est prise sans rien changer ici. */
int zct_message_renvoyer(zct *t, int64_t id, char jeton[24]) __attribute__((weak));

/* La seule fonction qui décide comment renvoyer dans la base. */
static int renvoi_dans_base(int64_t id, char jeton[24]) {
	if (!zct_message_renvoyer) return ZCT_ABSENT;
	return zct_message_renvoyer(msg.t, id, jeton);
}

bool msg_renvoi_sans_double(void) { return zct_message_renvoyer != NULL; }

bool msg_lettres_seules(const char *a) {
	for (; a && *a; a++) {
		if (!isdigit((unsigned char)*a) && !strchr("+ ()-.", *a)) return true;
	}
	return false;
}

/* Les chiffres d'un numéro (un « + » en tête gardé), "" s'il n'en est pas un. */
void msg_numero(char *sortie, size_t n, const char *adresse) {
	size_t o = 0;
	sortie[0] = 0;
	if (!adresse || msg_lettres_seules(adresse) || n < 2) return;
	for (const char *c = adresse; *c && o + 1 < n; c++) {
		if (isdigit((unsigned char)*c) || (*c == '+' && o == 0)) sortie[o++] = *c;
	}
	sortie[o] = 0;
	size_t chiffres = o - (sortie[0] == '+');
	if (chiffres < 3 || chiffres > 21) sortie[0] = 0;
}

bool msg_ouvrir(const struct zct_options *o) {
	memset(&msg, 0, sizeof(msg));
	int rc = zct_ouvrir(&msg.t, o);
	if (rc == ZCT_ERREUR || !msg.t) return false;
	msg.lecture_seule = rc == ZCT_TROP_RECENTE || zct_lecture_seule(msg.t);
	return true;
}

static void bulles_vider(void) {
	for (int i = 0; i < msg.n_bulles; i++) free(msg.bulles[i].texte);
	msg.n_bulles = 0;
}

void msg_fermer(void) {
	bulles_vider();
	free(msg.bulles);
	free(msg.fils);
	if (msg.t) zct_fermer(msg.t);
	memset(&msg, 0, sizeof(msg));
}

/* ---- la liste des conversations --------------------------------------------- */

/* La première lettre d'un expéditeur en lettres (« Forfait » : « F »), en
 * majuscule pour l'ASCII ; une lettre accentuée est gardée telle quelle. */
static void premiere_lettre(char *out, size_t n, const char *s) {
	size_t l = 1;
	if (n < 5 || !s || !s[0]) { if (n) out[0] = 0; return; }
	while (((unsigned char)s[l] & 0xc0) == 0x80 && l < 4) l++;
	memcpy(out, s, l);
	out[l] = 0;
	if (l == 1) out[0] = (char)toupper((unsigned char)out[0]);
}

static bool fil_recu(const struct zct_fil *z, void *arg) {
	(void)arg;
	if (msg.n_fils == msg.cap_fils) {
		int cap = msg.cap_fils ? 2 * msg.cap_fils : 64;
		struct msg_fil *n = realloc(msg.fils, (size_t)cap * sizeof(*n));
		if (!n) return false;
		msg.fils = n;
		msg.cap_fils = cap;
	}
	struct msg_fil *f = &msg.fils[msg.n_fils++];
	memset(f, 0, sizeof(*f));
	f->id = z->id;
	snprintf(f->adresse, sizeof(f->adresse), "%s", z->adresse);
	/* « ? » : l'expéditeur d'un SMS illisible (zmodemd) ; vide : masqué */
	snprintf(f->nom, sizeof(f->nom), "%s", z->contact_id && z->affichage[0] ? z->affichage :
		z->adresse[0] && strcmp(z->adresse, "?") ? z->adresse : ZT_("unknown sender"));
	snprintf(f->apercu, sizeof(f->apercu), "%s", z->apercu);
	for (char *c = f->apercu; *c; c++) {
		if (*c == '\n' || *c == '\t' || *c == '\r') *c = ' ';
	}
	snprintf(f->etat, sizeof(f->etat), "%s", z->etat);
	f->dernier = z->dernier;
	f->non_lus = z->non_lus;
	f->brouillon = z->brouillon;
	f->lettres_seules = msg_lettres_seules(z->adresse);
	if (z->contact_id) {
		if (!zc_initiales(f->lettres, sizeof(f->lettres), z->prenom, z->nom))
			zc_initiales(f->lettres, sizeof(f->lettres), z->affichage, "");
		char cle[32];
		snprintf(cle, sizeof(cle), "contact:%lld", (long long)z->contact_id);
		f->graine = zc_graine_texte(cle);
	} else {
		/* un expéditeur en lettres prend sa première lettre ; un numéro, « # » */
		if (f->lettres_seules) premiere_lettre(f->lettres, sizeof(f->lettres), z->adresse);
		f->graine = zc_graine_texte(z->adresse);
	}
	return true;
}

int msg_fils_charger(void) {
	msg.n_fils = 0;
	if (!msg.t) return 0;
	zct_fil_lister(msg.t, 0, 0, fil_recu, NULL);
	return msg.n_fils;
}

int msg_fil_rang(int64_t id) {
	for (int i = 0; i < msg.n_fils; i++) {
		if (msg.fils[i].id == id) return i;
	}
	return -1;
}

/* ---- un fil ----------------------------------------------------------------- */

struct lecture { struct msg_bulle *b; int n, cap; };

static bool bulle_recue(const struct zct_message *m, void *arg) {
	struct lecture *l = arg;
	if (l->n == l->cap) {
		int cap = l->cap ? 2 * l->cap : MSG_TRANCHE;
		struct msg_bulle *n = realloc(l->b, (size_t)cap * sizeof(*n));
		if (!n) return false;
		l->b = n;
		l->cap = cap;
	}
	struct msg_bulle *b = &l->b[l->n];
	b->texte = strdup(m->texte ? m->texte : "");
	if (!b->texte) return false;
	b->id = m->id;
	b->recu = !strcmp(m->sens, "recu");
	snprintf(b->etat, sizeof(b->etat), "%s", m->etat);
	b->quand = m->quand;
	l->n++;
	return true;
}

/* Les `combien` messages les plus récents du fil, du plus ancien au plus récent. */
static bool fil_lire(int combien) {
	struct lecture l = { 0 };
	int n = zct_fil_messages(msg.t, msg.fil, 0, combien, bulle_recue, &l);
	if (n < 0) {
		for (int i = 0; i < l.n; i++) free(l.b[i].texte);
		free(l.b);
		return false;
	}
	bulles_vider();
	free(msg.bulles);
	msg.bulles = l.b;
	msg.n_bulles = l.n;
	msg.cap_bulles = l.cap;
	msg.debut_atteint = l.n < combien;
	return true;
}

bool msg_fil_ouvrir(int64_t id, bool lire) {
	msg_fil_fermer();
	if (!msg.t || !id) return false;
	msg.fil = id;
	if (!fil_lire(MSG_TRANCHE)) return false;
	if (lire && !msg.lecture_seule) zct_fil_marquer_lu(msg.t, id);
	return true;
}

int msg_fil_plus(void) {
	if (!msg.t || !msg.fil || msg.debut_atteint) return 0;
	int avant = msg.n_bulles;
	if (!fil_lire(avant + MSG_TRANCHE)) return 0;
	return msg.n_bulles - avant;
}

/* Combien de messages du fil sont plus récents que `message` (-1 : pas dans
 * ce fil) : une requête de la bibliothèque (zct_message_place, shell 21). */
int msg_message_rang(int64_t fil, int64_t message) {
	int64_t son_fil = 0;
	if (!msg.t || !fil || !message) return -1;
	int place = zct_message_place(msg.t, message, &son_fil);
	return place >= 0 && son_fil == fil ? place : -1;
}

bool msg_fil_ouvrir_sur(int64_t id, int64_t message, bool lire) {
	int rang = msg_message_rang(id, message);
	if (rang < 0) return msg_fil_ouvrir(id, lire);
	msg_fil_fermer();
	msg.fil = id;
	/* assez de messages pour qu'il y soit, et deux avant lui pour le contexte */
	int combien = rang + 3 > MSG_TRANCHE ? rang + 3 : MSG_TRANCHE;
	if (!fil_lire(combien)) return false;
	msg.cible = message;
	if (lire && !msg.lecture_seule) zct_fil_marquer_lu(msg.t, id);
	return true;
}

void msg_fil_relire(void) {
	if (!msg.t || !msg.fil) return;
	int combien = msg.n_bulles > MSG_TRANCHE ? msg.n_bulles + 1 : MSG_TRANCHE;
	bool debut = msg.debut_atteint;
	fil_lire(combien);
	/* un message arrivé ne doit pas faire croire qu'il en reste avant */
	if (debut && msg.n_bulles >= combien) msg.debut_atteint = true;
}

void msg_fil_fermer(void) {
	bulles_vider();
	msg.fil = 0;
	msg.cible = 0;
	msg.debut_atteint = false;
}

int64_t msg_fil_de(const char *adresse, bool creer) {
	int64_t id = 0;
	if (!msg.t || !adresse || !adresse[0]) return 0;
	if (creer && msg.lecture_seule) creer = false;
	if (zct_fil_de(msg.t, adresse, creer, &id) != ZCT_OK) return 0;
	return id;
}

/* ---- ce qui change ailleurs --------------------------------------------------- */

bool msg_evenements(void) {
	if (!msg.t) return false;
	int ev = zct_evenements(msg.t);
	bool change = false;
	if ((ev & ZCT_EV_DEPOT) && !msg.lecture_seule) {
		struct zct_rangement r = { 0 };
		if (zct_ranger(msg.t, &r) == ZCT_OK && (r.appels || r.recus || r.verdicts)) change = true;
	}
	if (ev & ZCT_EV_BASE) change = true;
	return change;
}

bool msg_perimer(void) {
	if (!msg.t || msg.lecture_seule) return false;
	return zct_message_perimer(msg.t, MSG_PERIME) > 0;
}

/* ---- envoyer ------------------------------------------------------------------ */

enum msg_envoi msg_envoyer(const char *adresse, const char *texte, int64_t *fil) {
	char numero[32], jeton[24];
	int64_t id = 0;
	if (fil) *fil = 0;
	if (!texte || !texte[0]) return MSG_VIDE;
	if (strlen(texte) > MSG_TEXTE_MAX) return MSG_TROP_LONG;
	if (msg_lettres_seules(adresse)) return MSG_SANS_REPONSE;
	msg_numero(numero, sizeof(numero), adresse);
	if (!numero[0]) return MSG_ADRESSE;
	if (!msg.t || msg.lecture_seule) return MSG_BASE;
	/* d'abord « en attente » dans la base, puis la commande : un message ne
	 * part jamais sans y être écrit */
	if (zct_message_preparer(msg.t, numero, texte, jeton, &id) != ZCT_OK) return MSG_BASE;
	int64_t f = msg_fil_de(numero, false);
	if (fil) *fil = f;
	if (zct_modem_sms(msg.tube, numero, texte, jeton)) {
		if (f) zct_fil_brouillon(msg.t, f, "");
		return MSG_ENVOYE;
	}
	/* le tube ne répond pas : le message est en échec tout de suite, et le
	 * texte reste dans la case du fil (brouillon), relu pour être sûr */
	zct_message_verdict(msg.t, jeton, false);
	char relu[MSG_TEXTE_MAX + 8];
	if (f && msg_brouillon(f, texte) && msg_brouillon_lire(f, relu, sizeof(relu)) && !strcmp(relu, texte))
		return MSG_MODEM;
	return MSG_MODEM_PERDU;
}

enum msg_envoi msg_renvoyer(int64_t message) {
	for (int i = 0; i < msg.n_bulles; i++) {
		struct msg_bulle *b = &msg.bulles[i];
		if (b->id != message || b->recu || strcmp(b->etat, "echec")) continue;
		struct zct_fil f;
		if (zct_fil_lire(msg.t, msg.fil, &f) != ZCT_OK) return MSG_BASE;
		char texte[MSG_TEXTE_MAX + 8], garde[MSG_TEXTE_MAX + 8], jeton[24], numero[32];
		snprintf(texte, sizeof(texte), "%s", b->texte);
		/* le même message, remis en attente : pas de second message dans le fil */
		if (!msg.lecture_seule && renvoi_dans_base(message, jeton) == ZCT_OK) {
			msg_numero(numero, sizeof(numero), f.adresse);
			if (numero[0] && zct_modem_sms(msg.tube, numero, texte, jeton)) return MSG_ENVOYE;
			zct_message_verdict(msg.t, jeton, false);
			return MSG_MODEM;
		}
		/* le brouillon de la personne n'est ni effacé ni remplacé par un renvoi */
		bool avait = msg_brouillon_lire(msg.fil, garde, sizeof(garde)) && garde[0];
		enum msg_envoi r = msg_envoyer(f.adresse, texte, NULL);
		if (r == MSG_ENVOYE || r == MSG_MODEM || r == MSG_MODEM_PERDU)
			msg_brouillon(msg.fil, avait ? garde : "");
		if (r == MSG_MODEM || r == MSG_MODEM_PERDU) r = MSG_MODEM;
		return r;
	}
	return MSG_VIDE;
}

bool msg_brouillon(int64_t fil, const char *texte) {
	if (!msg.t || msg.lecture_seule || !fil) return false;
	return zct_fil_brouillon(msg.t, fil, texte ? texte : "") == ZCT_OK;
}

bool msg_brouillon_lire(int64_t fil, char *texte, size_t n) {
	if (n) texte[0] = 0;
	if (!msg.t || !fil) return false;
	return zct_fil_brouillon_lire(msg.t, fil, texte, n) == ZCT_OK;
}

bool msg_supprimer(int64_t fil) {
	if (!msg.t || msg.lecture_seule || !fil) return false;
	if (zct_fil_supprimer(msg.t, fil) != ZCT_OK) return false;
	msg_recherche_oublier(fil);
	if (msg.fil == fil) msg_fil_fermer();
	return true;
}

/* ---- la taille d'un SMS --------------------------------------------------------- */

/* Comme zmodemd l'envoie (zmodem_sms.py, correctif 0131 de ztMETRO) : sept
 * bits si chaque caractère est dans l'alphabet GSM (TS 23.038 6.2.1, table
 * d'extension comprise : ^ { } [ ] ~ | \ l'euro et le saut de page y prennent
 * deux septets), sinon UTF-16 ; parties de 153 septets ou 67 unités, jamais
 * un échappement ni une paire coupés en deux. */
void msg_taille_sms(const char *texte, int *utilise, int *sur, int *parties) {
	static const char *const gsm2[] = {
		"£", "¥", "è", "é", "ù", "ì", "ò", "Ç", "Ø", "ø", "Å", "å", "Δ", "Φ", "Γ", "Λ",
		"Ω", "Π", "Ψ", "Σ", "Θ", "Ξ", "Æ", "æ", "ß", "É", "¤", "¡", "Ä", "Ö", "Ñ", "Ü",
		"§", "¿", "ä", "ö", "ñ", "ü", "à",
	};
	bool sept = true;
	const unsigned char *c;
	for (c = (const unsigned char *)texte; *c;) {
		int l = *c < 0x80 ? 1 : *c < 0xe0 ? 2 : *c < 0xf0 ? 3 : 4;
		if (l == 1) {
			if (*c == '`' || (*c < 0x20 && *c != '\n' && *c != '\r' && *c != '\f')) sept = false;
		} else if (l == 3 && !strncmp((const char *)c, "€", 3)) {
			/* l'euro : table d'extension */
		} else if (l != 2) {
			sept = false;
		} else {
			bool trouve = false;
			for (size_t i = 0; i < sizeof(gsm2) / sizeof(gsm2[0]) && !trouve; i++)
				trouve = !strncmp(gsm2[i], (const char *)c, 2);
			sept = sept && trouve;
		}
		for (int i = 0; i < l && *c; i++) c++;
	}
	int seule = sept ? 160 : 70, partie = sept ? 153 : 67;
	int total = 0, dans = 0, n = 1;
	for (c = (const unsigned char *)texte; *c;) {
		int l = *c < 0x80 ? 1 : *c < 0xe0 ? 2 : *c < 0xf0 ? 3 : 4;
		int pas = sept ? ((l == 1 && strchr("^{}[]~|\\\f", *c)) || l == 3 ? 2 : 1) : (l == 4 ? 2 : 1);
		total += pas;
		if (dans + pas > partie) {
			n++;
			dans = 0;
		}
		dans += pas;
		for (int i = 0; i < l && *c; i++) c++;
	}
	if (total > seule) {
		*parties = n;
		*utilise = dans;
		*sur = partie;
	} else {
		*parties = 1;
		*utilise = total;
		*sur = seule;
	}
}
