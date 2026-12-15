// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : reprise sans perte des fichiers de la 0.5 (contacts, appel rapide,
 * journal des appels, SMS reçus et envoyés, fils supprimés, marques de
 * lecture, brouillons) vers la base. Une seule fois, en une transaction ;
 * les anciens fichiers ne sont ni modifiés ni supprimés. Les limites de la
 * 0.5 (2 000 contacts, 150 appels, 500 messages, lignes de 512 octets) ne
 * s'appliquent plus : tout ce qui est dans les fichiers est repris.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "zct-interne.h"

int zct__ligne_appel(zct *t, char *ligne, bool prudent);

struct reprise {
	zct *t;
	struct zct_reprise *r;
	/* fils supprimés et marques de lecture : clé du numéro, heure */
	struct marque { char cle[ZCT_CLE]; long quand; } *caches, *lus;
	int n_caches, n_lus;
	/* messages envoyés, dans l'ordre du fichier, en attente de leur verdict */
	struct envoi { char cle[ZCT_CLE]; char *adresse, *texte; long quand; int etat; } *envois;
	int n_envois, cap_envois;
	/* les envois rangés par clé (puis ordre du fichier) : un verdict ne parcourt
	 * que ceux de son numéro (revue du shell 2, défaut 7 : plus de parcours
	 * quadratique) ; saut[] : les envois déjà jugés en tête de chaque groupe */
	int *ordre, *saut;
	/* les photos copiées pendant la reprise : retirées si elle est annulée
	 * (revue du shell 2, défaut 6) */
	char **copies;
	int n_copies;
};
enum { E_ATTENTE, E_ENVOYE, E_ECHEC };

/* Une ligne de fichier en UTF-8 valide (réparée au besoin, comptée). */
static char *propre(struct reprise *rp, const char *ligne)
{
	size_t cap = strlen(ligne) * 3 + 4;
	char *out = malloc(cap);
	if (out && zct_utf8_reparer(out, cap, ligne) > 0)
		rp->r->reparees++;
	return out;
}

static void ancien_chemin(struct reprise *rp, char *out, size_t n, const char *nom)
{
	snprintf(out, n, "%s/%s", rp->t->ancien, nom);
}

/* ---- contacts -------------------------------------------------------------- */

static uint64_t fnv1a(const char *s)
{
	uint64_t h = 0xcbf29ce484222325ULL;
	for (; *s; s++)
		h = (h ^ (unsigned char)*s) * 0x100000001b3ULL;
	return h;
}

/* Copie un fichier (l'original reste) ; faux si rien n'a été copié. */
static bool copier(const char *de, const char *vers)
{
	char tampon[65536];
	ssize_t n;
	bool ok = true;
	int in = open(de, O_RDONLY | O_CLOEXEC);
	if (in < 0)
		return false;
	int out = open(vers, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
	if (out < 0) {
		close(in);
		return false;
	}
	while ((n = read(in, tampon, sizeof(tampon))) > 0)
		if (write(out, tampon, (size_t)n) != n) {
			ok = false;
			break;
		}
	ok = ok && n == 0 && fsync(out) == 0;
	close(in);
	if (close(out) != 0)
		ok = false;
	if (!ok)
		unlink(vers);
	return ok;
}

/* La photo que la synchronisation avait laissée pour cet uid, copiée chez nous. */
static void photo_reprendre(struct reprise *rp, struct zct_contact *c)
{
	char nom[40], de[520], dossier[440], vers[520];
	if (!c->uid[0])
		return;
	snprintf(nom, sizeof(nom), "%016llx.jpg", (unsigned long long)fnv1a(c->uid));
	snprintf(de, sizeof(de), "%s/contact-photos/%s", rp->t->ancien, nom);
	if (access(de, R_OK) != 0)
		return;
	snprintf(dossier, sizeof(dossier), "%s/photos", rp->t->dossier);
	if (mkdir(dossier, 0700) != 0 && errno != EEXIST)
		return;
	snprintf(vers, sizeof(vers), "%s/%s", dossier, nom);
	if (!copier(de, vers))
		return;
	char **p = realloc(rp->copies, (size_t)(rp->n_copies + 1) * sizeof(*p));
	if (p) {
		rp->copies = p;
		rp->copies[rp->n_copies++] = strdup(vers);
	}
	zct__copie(c->photo, sizeof(c->photo), nom);
	zct__copie(c->photo_source, sizeof(c->photo_source), !strncmp(c->uid, "g:", 2) ? "google" : "local");
}

static bool uid_pris(zct *t, const char *uid)
{
	bool pris = false;
	sqlite3_stmt *s = zct__prep(t, "SELECT 1 FROM contact WHERE uid = ?");
	if (!s)
		return false;
	ZCT__TXT(s, 1, uid);
	pris = sqlite3_step(s) == SQLITE_ROW;
	sqlite3_finalize(s);
	return pris;
}

static int contacts_reprendre(struct reprise *rp)
{
	struct zct__lignes l;
	char chemin[520], *brute;
	int rc = ZCT_OK;
	ancien_chemin(rp, chemin, sizeof(chemin), "contacts");
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return ZCT_OK;
	while (rc == ZCT_OK && (brute = zct__ligne(&l, false))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		char *ligne = propre(rp, brute), *c = ligne;
		struct zct_contact f;
		if (!ligne) {
			rc = ZCT_ERREUR;
			break;
		}
		const char *nom = zct__champ(&c), *mobile = zct__champ(&c), *autre = zct__champ(&c);
		const char *courriel = zct__champ(&c), *note = zct__champ(&c), *uid = zct__champ(&c);
		if (!nom[0]) {
			/* la 0.5 n'affichait pas une ligne sans nom ; rien d'autre à en sauver ? */
			if (!mobile[0] && !autre[0] && !courriel[0]) {
				if (brute[0])
					rp->r->ecartees++;
				free(ligne);
				continue;
			}
		}
		zct_contact_init(&f);
		/* le nom affiché reste celui de la 0.5 ; découpe : dernier mot = nom, le reste = prénom */
		zct__copie(f.affichage, sizeof(f.affichage), nom);
		const char *dernier = strrchr(nom, ' ');
		if (dernier && dernier[1] && dernier != nom) {
			size_t lp = (size_t)(dernier - nom);
			char prenom[200];
			snprintf(prenom, sizeof(prenom), "%.*s", (int)lp, nom);
			while (lp > 0 && prenom[lp - 1] == ' ')
				prenom[--lp] = 0;
			zct__copie(f.prenom, sizeof(f.prenom), prenom);
			zct__copie(f.nom, sizeof(f.nom), dernier + 1);
		} else {
			zct__copie(f.prenom, sizeof(f.prenom), nom);
		}
		zct__copie(f.note, sizeof(f.note), note);
		if (uid[0] && !uid_pris(rp->t, uid)) {
			zct__copie(f.uid, sizeof(f.uid), uid);
			if (!strncmp(uid, "g:", 2))
				zct__copie(f.source, sizeof(f.source), "google");
		}
		if (mobile[0] && zct_contact_ajouter_numero(&f, "mobile", mobile))
			rp->r->numeros++;
		if (autre[0] && zct_contact_ajouter_numero(&f, "autre", autre))
			rp->r->numeros++;
		if (courriel[0] && zct_contact_ajouter_courriel(&f, "personnel", courriel))
			rp->r->courriels++;
		photo_reprendre(rp, &f);
		rc = zct__contact_ecrire(rp->t, &f);
		if (rc == ZCT_OK)
			rp->r->contacts++;
		zct_contact_liberer(&f);
		free(ligne);
	}
	zct__lignes_fermer(&l);
	return rc;
}

/* ---- appel rapide ---------------------------------------------------------- */

static int rapides_reprendre(struct reprise *rp)
{
	struct zct__lignes l;
	char chemin[520], *brute;
	int rc = ZCT_OK, rang = 2;	/* le rang 1 est la messagerie vocale */
	ancien_chemin(rp, chemin, sizeof(chemin), "speeddial");
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return ZCT_OK;
	while (rc == ZCT_OK && (brute = zct__ligne(&l, false))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		char *ligne = propre(rp, brute), *c = ligne;
		if (!ligne) {
			rc = ZCT_ERREUR;
			break;
		}
		const char *numero = zct__champ(&c);
		struct zct_ligne fiche;
		int pose;
		if (!numero[0]) {
			free(ligne);
			continue;
		}
		/* relié à la fiche si ce numéro en a une ; sinon gardé seul */
		if (zct_contact_du_numero(rp->t, numero, &fiche) == ZCT_OK && fiche.id) {
			char cle[ZCT_CLE];
			int64_t numero_id = 0;
			sqlite3_stmt *s = zct__prep(rp->t, "SELECT id FROM numero WHERE contact_id = ? AND cle = ? ORDER BY rang LIMIT 1");
			zct_cle(cle, numero, rp->t->indicatif);
			if (s) {
				sqlite3_bind_int64(s, 1, fiche.id);
				ZCT__TXT(s, 2, cle);
				if (sqlite3_step(s) == SQLITE_ROW)
					numero_id = sqlite3_column_int64(s, 0);
				sqlite3_finalize(s);
			}
			pose = numero_id ? zct__rapide_poser(rp->t, rang, numero_id, NULL) : ZCT_REFUS;
		} else {
			pose = zct__rapide_poser(rp->t, rang, 0, numero);
		}
		if (pose > 0) {
			rp->r->rapides++;
			rang++;
		} else if (pose == ZCT_ERREUR) {
			rc = ZCT_ERREUR;
		} else {
			rp->r->ecartees++;
		}
		free(ligne);
	}
	zct__lignes_fermer(&l);
	return rc;
}

/* ---- appels ---------------------------------------------------------------- */

/* Ce que zmodemd a déjà sorti du dépôt (range) est dans <dépôt>.range, jamais
 * effacé : une reprise (base neuve, ou base abîmée refaite) le relit d'abord,
 * puis le dépôt lui-même ; seul le dépôt a un décalage. */
static void chemin_range(char *out, size_t n, const char *depot)
{
	snprintf(out, n, "%s.range", depot);
}

static int appels_reprendre_de(struct reprise *rp, const char *chemin, bool depot);

static int appels_reprendre(struct reprise *rp)
{
	char ancien[320];
	chemin_range(ancien, sizeof(ancien), rp->t->depot_appels);
	int rc = rp->t->depot_appels[0] ? appels_reprendre_de(rp, ancien, false) : ZCT_OK;
	return rc == ZCT_OK ? appels_reprendre_de(rp, rp->t->depot_appels, true) : rc;
}

static int appels_reprendre_de(struct reprise *rp, const char *chemin, bool depot)
{
	struct zct__lignes l;
	char *brute;
	int rc = ZCT_OK;
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return ZCT_OK;
	while (rc != ZCT_ERREUR && (brute = zct__ligne(&l, true))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		rc = zct__ligne_appel(rp->t, brute, false);
		if (rc == ZCT_OK)
			rp->r->appels++;
		else if (rc == ZCT_REFUS)
			rp->r->ecartees++;
	}
	if (rc != ZCT_ERREUR && depot)
		rc = zct__depot_ecrire(rp->t, "calls", rp->t->depot_appels, l.inode, l.fin);
	zct__lignes_fermer(&l);
	return rc == ZCT_ERREUR ? rc : ZCT_OK;
}

/* ---- messages -------------------------------------------------------------- */

static void cle_de(struct reprise *rp, char cle[ZCT_CLE], const char *adresse)
{
	zct_cle(cle, adresse, rp->t->indicatif);
	if (!cle[0])
		snprintf(cle, ZCT_CLE, "x:inconnu");
}

/* messages.hidden et messages.read : « NUMÉRO<TAB>SECONDES », la plus grande heure par numéro. */
static int marques_lire(struct reprise *rp, const char *nom, struct marque **out)
{
	struct zct__lignes l;
	struct marque *m = NULL;
	char chemin[520], *brute;
	int n = 0, cap = 0;
	*out = NULL;
	ancien_chemin(rp, chemin, sizeof(chemin), nom);
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return 0;
	while ((brute = zct__ligne(&l, false))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		char *c = brute, cle[ZCT_CLE];
		const char *numero = zct__champ(&c);
		long quand = atol(zct__champ(&c));
		int i;
		if (!numero[0])
			continue;
		cle_de(rp, cle, numero);
		for (i = 0; i < n && strcmp(m[i].cle, cle); i++) {
		}
		if (i == n) {
			if (n == cap) {
				struct marque *q = realloc(m, (size_t)(cap = cap ? cap * 2 : 32) * sizeof(*m));
				if (!q)
					break;
				m = q;
			}
			snprintf(m[n].cle, ZCT_CLE, "%s", cle);
			m[n++].quand = 0;
		}
		if (quand > m[i].quand)
			m[i].quand = quand;
	}
	zct__lignes_fermer(&l);
	*out = m;
	return n;
}

static long marque_de(const struct marque *m, int n, const char *cle)
{
	for (int i = 0; i < n; i++)
		if (!strcmp(m[i].cle, cle))
			return m[i].quand;
	return 0;
}

/* Le fichier de l'utilisateur : « out<TAB>SECONDES<TAB>NUMÉRO<TAB>TEXTE échappé ». */
static int envois_lire(struct reprise *rp)
{
	struct zct__lignes l;
	char chemin[520], *brute;
	ancien_chemin(rp, chemin, sizeof(chemin), "messages");
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return ZCT_OK;
	while ((brute = zct__ligne(&l, false))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		char *ligne = propre(rp, brute), *c = ligne;
		if (!ligne)
			break;
		const char *sens = zct__champ(&c);
		long quand = atol(zct__champ(&c));
		const char *numero = zct__champ(&c);
		char *texte = zct__champ(&c);
		if (c)
			c[-1] = '\t';	/* le texte va jusqu'au bout de la ligne */
		if (strcmp(sens, "out") || !numero[0]) {
			if (brute[0])
				rp->r->ecartees++;
			free(ligne);
			continue;
		}
		if (rp->n_envois == rp->cap_envois) {
			struct envoi *q = realloc(rp->envois, (size_t)(rp->cap_envois = rp->cap_envois ? rp->cap_envois * 2 : 64) * sizeof(*q));
			if (!q) {
				free(ligne);
				break;
			}
			rp->envois = q;
		}
		struct envoi *e = &rp->envois[rp->n_envois++];
		cle_de(rp, e->cle, numero);
		e->adresse = strdup(numero);
		e->texte = malloc(strlen(texte) + 1);
		if (e->texte)
			zct_desechapper(e->texte, strlen(texte) + 1, texte);
		e->quand = quand;
		e->etat = E_ATTENTE;
		free(ligne);
	}
	zct__lignes_fermer(&l);
	return ZCT_OK;
}

static const struct envoi *envois_tries;

static int par_cle(const void *a, const void *b)
{
	int i = *(const int *)a, j = *(const int *)b;
	int c = strcmp(envois_tries[i].cle, envois_tries[j].cle);
	return c ? c : (i > j) - (i < j);
}

static void envois_ranger(struct reprise *rp)
{
	rp->ordre = malloc(sizeof(int) * (size_t)(rp->n_envois + 1));
	rp->saut = calloc((size_t)rp->n_envois + 1, sizeof(int));
	if (!rp->ordre || !rp->saut)
		return;
	for (int i = 0; i < rp->n_envois; i++)
		rp->ordre[i] = i;
	envois_tries = rp->envois;
	qsort(rp->ordre, (size_t)rp->n_envois, sizeof(int), par_cle);
}

/* La règle de la 0.5 : le plus ancien envoi en attente vers ce numéro, parti au plus 2 s après le verdict. */
static void verdict_poser(struct reprise *rp, const char *numero, long quand, bool ok)
{
	char cle[ZCT_CLE];
	cle_de(rp, cle, numero);
	if (!rp->ordre || !rp->saut)
		return;
	/* le début du groupe de cette clé (recherche par moitiés) */
	int bas = 0, haut = rp->n_envois;
	while (bas < haut) {
		int m = (bas + haut) / 2;
		if (strcmp(rp->envois[rp->ordre[m]].cle, cle) < 0)
			bas = m + 1;
		else
			haut = m;
	}
	int g = bas, p = g + rp->saut[g];
	while (p < rp->n_envois && !strcmp(rp->envois[rp->ordre[p]].cle, cle) && rp->envois[rp->ordre[p]].etat != E_ATTENTE)
		p++;
	if (g < rp->n_envois)
		rp->saut[g] = p - g;	/* les jugés en tête ne sont plus relus */
	for (; p < rp->n_envois && !strcmp(rp->envois[rp->ordre[p]].cle, cle); p++) {
		struct envoi *e = &rp->envois[rp->ordre[p]];
		if (e->etat == E_ATTENTE && e->quand <= quand + 2) {
			e->etat = ok ? E_ENVOYE : E_ECHEC;
			return;
		}
	}
}

static int journal_sms_reprendre_de(struct reprise *rp, const char *chemin, bool depot);

static int journal_sms_reprendre(struct reprise *rp)
{
	char ancien[320];
	chemin_range(ancien, sizeof(ancien), rp->t->depot_sms);
	int rc = rp->t->depot_sms[0] ? journal_sms_reprendre_de(rp, ancien, false) : ZCT_OK;
	return rc == ZCT_OK ? journal_sms_reprendre_de(rp, rp->t->depot_sms, true) : rc;
}

static int journal_sms_reprendre_de(struct reprise *rp, const char *chemin, bool depot)
{
	struct zct__lignes l;
	char *brute;
	int rc = ZCT_OK;
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return ZCT_OK;
	while (rc == ZCT_OK && (brute = zct__ligne(&l, true))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		char *ligne = propre(rp, brute), *c = ligne;
		if (!ligne) {
			rc = ZCT_ERREUR;
			break;
		}
		const char *sens = zct__champ(&c);
		const char *quand_txt = zct__champ(&c);
		long quand = atol(quand_txt);
		const char *numero = zct__champ(&c);
		char *texte = zct__champ(&c);
		if (c && !strcmp(sens, "in"))
			c[-1] = '\t';	/* le texte d'un SMS reçu va jusqu'au bout de la ligne */
		if (!strcmp(sens, "in") && quand > 0) {
			char cle[ZCT_CLE];
			cle_de(rp, cle, numero);
			if (quand <= marque_de(rp->caches, rp->n_caches, cle)) {
				rp->r->caches++;	/* fil supprimé depuis : la suppression est respectée */
			} else {
				int64_t fil;
				zct_desechapper(texte, strlen(texte) + 1, texte);
				rc = zct__fil(rp->t, numero, true, &fil);
				if (rc == ZCT_OK)
					rc = zct__message_inserer(rp->t, fil, "recu", "recu", quand, texte, NULL);
				if (rc == ZCT_OK)
					rp->r->recus++;
			}
		} else if (!strcmp(sens, "out") && quand > 0 && (!strcmp(texte, "ok") || !strcmp(texte, "failed"))) {
			verdict_poser(rp, numero, quand, !strcmp(texte, "ok"));
		} else if (brute[0]) {
			rp->r->ecartees++;
		}
		free(ligne);
	}
	if (rc == ZCT_OK && depot)
		rc = zct__depot_ecrire(rp->t, "sms", rp->t->depot_sms, l.inode, l.fin);
	zct__lignes_fermer(&l);
	return rc;
}

static int envois_ecrire(struct reprise *rp)
{
	static const char *const etats[] = { "attente", "envoye", "echec" };
	long maintenant = zct_maintenant(rp->t);
	int rc = ZCT_OK;
	for (int i = 0; i < rp->n_envois && rc == ZCT_OK; i++) {
		struct envoi *e = &rp->envois[i];
		int64_t fil;
		if (!e->adresse || !e->texte) {
			rc = ZCT_ERREUR;
			break;
		}
		if (e->quand <= marque_de(rp->caches, rp->n_caches, e->cle)) {
			rp->r->caches++;
			continue;
		}
		/* sans verdict au bout de 900 s, la 0.5 disait « non envoyé » */
		if (e->etat == E_ATTENTE && maintenant - e->quand > 900)
			e->etat = E_ECHEC;
		rc = zct__fil(rp->t, e->adresse, true, &fil);
		if (rc == ZCT_OK)
			rc = zct__message_inserer(rp->t, fil, "envoye", etats[e->etat], e->quand, e->texte, NULL);
		if (rc == ZCT_OK)
			rp->r->envoyes++;
	}
	return rc;
}

/* messages.drafts : « NUMÉRO<TAB>SECONDES<TAB>TEXTE échappé », la dernière ligne d'un numéro vaut. */
static int brouillons_reprendre(struct reprise *rp)
{
	struct zct__lignes l;
	char chemin[520], *brute;
	int rc = ZCT_OK;
	ancien_chemin(rp, chemin, sizeof(chemin), "messages.drafts");
	if (!zct__lignes_ouvrir(&l, chemin, 0))
		return ZCT_OK;
	while (rc == ZCT_OK && (brute = zct__ligne(&l, false))) {
		if (l.reparee)
			rp->r->reparees++;	/* un octet nul, devenu espace */
		char *ligne = propre(rp, brute), *c = ligne;
		if (!ligne) {
			rc = ZCT_ERREUR;
			break;
		}
		const char *numero = zct__champ(&c);
		long quand = atol(zct__champ(&c));
		char *texte = zct__champ(&c);
		if (c)
			c[-1] = '\t';	/* le texte va jusqu'au bout de la ligne */
		if (numero[0] && texte[0]) {
			int64_t fil;
			sqlite3_stmt *s;
			zct_desechapper(texte, strlen(texte) + 1, texte);
			rc = zct__fil(rp->t, numero, true, &fil);
			if (rc == ZCT_OK) {
				s = zct__prep(rp->t, "UPDATE fil SET brouillon = ?, brouillon_le = ? WHERE id = ?");
				if (s) {
					ZCT__TXT(s, 1, texte);
					sqlite3_bind_int64(s, 2, quand > 0 ? quand : zct_maintenant(rp->t));
					sqlite3_bind_int64(s, 3, fil);
				}
				rc = zct__faire(rp->t, s);
			}
			if (rc == ZCT_OK)
				rc = zct__fil_recaler(rp->t, fil);
		}
		free(ligne);
	}
	zct__lignes_fermer(&l);
	return rc;
}

static int lus_poser(struct reprise *rp)
{
	int rc = ZCT_OK;
	for (int i = 0; i < rp->n_lus && rc == ZCT_OK; i++) {
		sqlite3_stmt *s = zct__prep(rp->t, "UPDATE fil SET lu_jusqu = ? WHERE cle = ?");
		if (s) {
			sqlite3_bind_int64(s, 1, rp->lus[i].quand);
			ZCT__TXT(s, 2, rp->lus[i].cle);
		}
		rc = zct__faire(rp->t, s);
	}
	return rc;
}

/* ---- l'ensemble ------------------------------------------------------------ */

bool zct_reprise_faite(zct *t)
{
	char v[32];
	return zct_meta_lire(t, "reprise_le", v, sizeof(v)) == ZCT_OK;
}

int zct_reprendre(zct *t, struct zct_reprise *r)
{
	struct zct_reprise ici;
	struct reprise rp;
	char texte[240];
	int64_t n = 0;
	int rc;

	if (!r)
		r = &ici;
	memset(r, 0, sizeof(*r));
	memset(&rp, 0, sizeof(rp));
	rp.t = t;
	rp.r = r;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	if (zct_reprise_faite(t))
		return zct__fin(t, ZCT_OK);	/* une autre appli l'a faite pendant qu'on attendait le verrou */

	rc = contacts_reprendre(&rp);
	if (rc == ZCT_OK)
		rc = rapides_reprendre(&rp);
	if (rc == ZCT_OK)
		rc = appels_reprendre(&rp);
	if (rc == ZCT_OK) {
		rp.n_caches = marques_lire(&rp, "messages.hidden", &rp.caches);
		rp.n_lus = marques_lire(&rp, "messages.read", &rp.lus);
		rc = envois_lire(&rp);
	if (rc == ZCT_OK)
		envois_ranger(&rp);
	}
	if (rc == ZCT_OK)
		rc = journal_sms_reprendre(&rp);
	if (rc == ZCT_OK)
		rc = envois_ecrire(&rp);
	if (rc == ZCT_OK)
		rc = brouillons_reprendre(&rp);
	if (rc == ZCT_OK)
		rc = lus_poser(&rp);
	if (rc == ZCT_OK) {
		zct__entier(t, "SELECT count(*) FROM fil WHERE dernier > 0", &n);
		r->fils = (int)n;
		zct__entier(t, "SELECT count(*) FROM fil WHERE brouillon <> ''", &n);
		r->brouillons = (int)n;
		snprintf(texte, sizeof(texte), "%ld", zct_maintenant(t));
		rc = zct_meta_ecrire(t, "reprise_le", texte);
	}
	if (rc == ZCT_OK) {
		/* des comptes seulement : jamais un nom ni un numéro */
		snprintf(texte, sizeof(texte), "contacts=%d numeros=%d courriels=%d rapides=%d appels=%d recus=%d"
				" envoyes=%d caches=%d fils=%d brouillons=%d ecartees=%d reparees=%d",
				r->contacts, r->numeros, r->courriels, r->rapides, r->appels, r->recus,
				r->envoyes, r->caches, r->fils, r->brouillons, r->ecartees, r->reparees);
		rc = zct_meta_ecrire(t, "reprise_comptes", texte);
	}
	for (int i = 0; i < rp.n_envois; i++) {
		free(rp.envois[i].adresse);
		free(rp.envois[i].texte);
	}
	free(rp.envois);
	free(rp.caches);
	free(rp.lus);
	free(rp.ordre);
	free(rp.saut);
	rc = zct__fin(t, rc);
	for (int i = 0; i < rp.n_copies; i++) {
		if (rc != ZCT_OK && rp.copies[i])
			unlink(rp.copies[i]);	/* reprise annulée : ses copies partent, l'original reste */
		free(rp.copies[i]);
	}
	free(rp.copies);
	return rc;
}
