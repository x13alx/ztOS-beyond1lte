// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, le protocole du socket : une ligne par demande, « ok » ou « err
 * MOTIF » à la fin (voir LISEZ-MOI.md).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "interne.h"
#include "sortie.h"
#include "langue.h"

/* ---- clients ---------------------------------------------------------------- */

void ferme_client(struct client *c)
{
	if (!c->fd)
		return;
	close(c->fd);
	free(c->lot);
	memset(c, 0, sizeof(*c));
}

/* écrit tout, en attendant 2 s au plus un client lent ; sinon il est lâché */
void ecrit_client(struct client *c, const char *texte, size_t n)
{
	while (c->fd && n) {
		ssize_t w = send(c->fd, texte, n, MSG_NOSIGNAL);

		if (w > 0) {
			texte += w;
			n -= (size_t)w;
		} else if (w < 0 && errno == EINTR) {
			continue;
		} else if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
			struct pollfd p = { .fd = c->fd, .events = POLLOUT };

			if (poll(&p, 1, 2000) <= 0)
				ferme_client(c);
		} else {
			ferme_client(c);
		}
	}
}

void repond(struct client *c, const char *fmt, ...)
{
	char ligne[2600];
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(ligne, sizeof(ligne) - 1, fmt, ap);
	va_end(ap);
	if (n < 0)
		return;
	if (n > (int)sizeof(ligne) - 2)
		n = sizeof(ligne) - 2;
	ligne[n++] = '\n';
	ecrit_client(c, ligne, (size_t)n);
}

void ligne_alarme(struct client *c, const struct za_alarme *a)
{
	char cle[200], libelle[300], texte[600], son[800];

	za_echappe(a->cle, cle, sizeof(cle));
	za_echappe(a->libelle, libelle, sizeof(libelle));
	za_echappe(a->texte, texte, sizeof(texte));
	za_echappe(a->son, son, sizeof(son));
	repond(c, "id=%lld|proprio=%s|cle=%s|classe=alarme|h=%d|m=%d|jours=%d|date=%d|libelle=%s|texte=%s"
	       "|son=%s|vib=%d|report=%d|active=%d|prochaine=%lld|reporte=%lld|sonne=%d",
	       a->id, a->proprio, cle, a->heure, a->minute, a->jours, a->date, libelle, texte, son,
	       a->vibration, a->report_min, a->active, za_prochaine(a), a->report_le,
	       a->sonne_le ? 1 : 0);
}

void ligne_minuteur(struct client *c, const struct za_minuteur *m, long long maintenant, long long boot)
{
	char cle[200], libelle[300];
	long long restant = m->etat == ZA_EN_MARCHE ? m->fin_boot_ms - boot
		: m->etat == ZA_EN_PAUSE ? m->restant_ms : 0;

	za_echappe(m->cle, cle, sizeof(cle));
	za_echappe(m->libelle, libelle, sizeof(libelle));
	repond(c, "id=%lld|proprio=%s|cle=%s|libelle=%s|duree=%d|etat=%d|restant_ms=%lld|fin_boot_ms=%lld"
	       "|fin=%lld|rang=%d",
	       m->id, m->proprio, cle, libelle, m->duree_s, m->etat, restant < 0 ? 0 : restant,
	       m->etat == ZA_EN_MARCHE ? m->fin_boot_ms : 0,
	       m->etat == ZA_EN_MARCHE ? fin_murale(m, maintenant, boot) : 0, m->rang);
}

/*
 * Remplit une alarme depuis les champs reçus. Rend NULL, ou le motif du
 * refus (le nom du champ fautif).
 */
const char *alarme_champs(const struct za_champs *c, struct za_alarme *a, bool creation)
{
	static const char *const connus[] = { "id", "proprio", "cle", "classe", "h", "m", "jours", "date",
		"libelle", "texte", "son", "vib", "report", "active", NULL };
	const char *s;
	long long v;
	int r;

	for (int i = 0; i < c->n; i++) {
		int k = 0;

		while (connus[k] && strcmp(connus[k], c->cle[i]))
			k++;
		if (!connus[k])
			return "champ";
	}
	/* « rappel » et « silencieux » ont leur place dans la base, pas encore de réalisation */
	if ((s = za_champ(c, "classe")) && strcmp(s, "alarme"))
		return "classe";
#define ENTIER(nom, min, max, cible, voulu) \
	do { \
		r = za_champ_entier(c, nom, min, max, &v); \
		if (r < 0 || (!r && (voulu))) \
			return nom; \
		if (r) \
			cible = (int)v; \
	} while (0)
	ENTIER("h", 0, 23, a->heure, creation);
	ENTIER("m", 0, 59, a->minute, creation);
	ENTIER("jours", 0, 127, a->jours, false);
	ENTIER("date", 0, 99991231, a->date, false);
	ENTIER("vib", 0, 1, a->vibration, false);
	ENTIER("report", 0, 60, a->report_min, false);
	ENTIER("active", 0, 1, a->active, false);
#undef ENTIER
	if (a->date && (a->jours || !za_date_valide(a->date)))
		return "date";
	if ((s = za_champ(c, "libelle"))) {
		if (strlen(s) >= sizeof(a->libelle) || !za_texte_propre(s))
			return "libelle";
		strcpy(a->libelle, s);
	}
	if ((s = za_champ(c, "texte"))) {
		if (strlen(s) >= sizeof(a->texte) || !za_texte_propre(s))
			return "texte";
		strcpy(a->texte, s);
	}
	if ((s = za_champ(c, "son"))) {
		if (strlen(s) >= sizeof(a->son) || !son_valable(s))
			return "son";
		strcpy(a->son, s);
	}
	return NULL;
}

/* les valeurs d'une alarme neuve */
void alarme_neuve(struct za_alarme *a, const char *proprio, const char *cle)
{
	memset(a, 0, sizeof(*a));
	snprintf(a->proprio, sizeof(a->proprio), "%s", proprio);
	snprintf(a->cle, sizeof(a->cle), "%s", cle ? cle : "");
	a->active = 1;
	a->vibration = 1;
	a->report_min = 10;
}

/*
 * Met à jour l'armement d'une alarme modifiée. Changer l'heure, les jours,
 * la date, ou la réactiver, efface le report et arrête la sonnerie (comme
 * KClock, alarm.cpp l.167-205). Changer le libellé ou le son ne touche à rien.
 */
void arme(struct za_alarme *nv, const struct za_alarme *ex, long long maintenant)
{
	bool rearme = !ex || nv->heure != ex->heure || nv->minute != ex->minute
		|| nv->jours != ex->jours || nv->date != ex->date || (nv->active && !ex->active);

	if (rearme) {
		nv->arme_le = maintenant;
		nv->traite_le = 0;
	}
	if (rearme || !nv->active)
		nv->report_le = nv->origine_le = nv->sonne_le = 0;
	nv->modifie_le = maintenant;
}

int compte_proprio(const char *proprio)
{
	int n = 0;

	for (int i = 0; i < n_alarmes; i++)
		n += !strcmp(alarmes[i].proprio, proprio);
	return n;
}

void cmd_set(struct client *c, const struct za_champs *ch)
{
	const char *proprio = za_champ(ch, "proprio"), *cle = za_champ(ch, "cle"), *motif;
	long long maintenant = za_maintenant(), id = 0;
	struct za_alarme *ex = NULL, nv;

	if (za_champ_entier(ch, "id", 0, LLONG_MAX, &id) < 0) {
		repond(c, "err id");
		return;
	}
	if (proprio && !proprio_valable(proprio)) {
		repond(c, "err proprio");
		return;
	}
	if (id) {
		ex = alarme_par_id(id);
		if (!ex || (proprio && strcmp(proprio, ex->proprio))) {
			repond(c, "err inconnue");
			return;
		}
		if (cle && strcmp(cle, ex->cle)
		    && (!cle_valable(cle) || alarme_par_cle(ex->proprio, cle))) {
			repond(c, "err cle");
			return;
		}
	} else if (cle) {
		ex = alarme_par_cle(proprio ? proprio : ZA_PROPRIO_DEFAUT, cle);
		if (!ex && !cle_valable(cle)) {
			repond(c, "err cle");
			return;
		}
	}
	if (ex) {
		nv = *ex;
		if (cle)
			snprintf(nv.cle, sizeof(nv.cle), "%s", cle);
	} else {
		if (n_alarmes >= ZA_MAX_ALARMES
		    || compte_proprio(proprio ? proprio : ZA_PROPRIO_DEFAUT) >= ZA_MAX_PAR_PROPRIO) {
			repond(c, "err plein");
			return;
		}
		alarme_neuve(&nv, proprio ? proprio : ZA_PROPRIO_DEFAUT, cle);
	}
	motif = alarme_champs(ch, &nv, !ex);
	if (motif) {
		repond(c, "err %s", motif);
		return;
	}
	arme(&nv, ex, maintenant);
	if (nv.active && nv.date && !za_prochaine(&nv)) {
		repond(c, "err passe");
		return;
	}
	if (za_base_ecrit_alarme(&nv) < 0) {
		repond(c, "err base");
		return;
	}
	if (ex)
		*ex = nv;
	else
		alarmes[n_alarmes++] = nv;
	change |= CH_ALARMES;
	repond(c, "id=%lld|prochaine=%lld", nv.id, za_prochaine(&nv));
	repond(c, "ok");
}

/* l'alarme visée par id, ou par proprio et clé ; répond et rend NULL si elle manque */
struct za_alarme *alarme_visee(struct client *c, const struct za_champs *ch)
{
	const char *proprio = za_champ(ch, "proprio"), *cle = za_champ(ch, "cle");
	struct za_alarme *a = NULL;
	long long id = 0;

	if (za_champ_entier(ch, "id", 1, LLONG_MAX, &id) > 0)
		a = alarme_par_id(id);
	else if (cle)
		a = alarme_par_cle(proprio ? proprio : ZA_PROPRIO_DEFAUT, cle);
	if (!a)
		repond(c, "err inconnue");
	return a;
}

void cmd_delete(struct client *c, const struct za_champs *ch)
{
	struct za_alarme *a = alarme_visee(c, ch);

	if (!a)
		return;
	if (za_base_supprime_alarme(a->id) < 0) {
		repond(c, "err base");
		return;
	}
	*a = alarmes[--n_alarmes];
	change |= CH_ALARMES;
	repond(c, "ok");
}

void cmd_stop(struct client *c, const struct za_champs *ch, bool reporte)
{
	struct za_alarme *a = alarme_visee(c, ch);

	if (!a)
		return;
	if (reporte) {
		if (!a->sonne_le) {
			repond(c, "err etat");
			return;
		}
		if (!a->report_min) {
			repond(c, "err report");
			return;
		}
		a->report_le = za_maintenant() + a->report_min * 60LL;
		a->sonne_le = 0;
		za_dit("reportée : alarme %lld, à %lld", a->id, a->report_le);
	} else {
		if (!a->sonne_le && !a->report_le) {
			repond(c, "err etat");
			return;
		}
		fin_alarme(a);
		za_dit("arrêtée : alarme %lld", a->id);
	}
	sauve_alarme(a);
	repond(c, "ok");
}

void cmd_status(struct client *c)
{
	long long pa = 0;
	char refs[256];
	int actives = 0, en_marche = 0;

	for (int i = 0; i < n_alarmes; i++) {
		long long p = za_prochaine(&alarmes[i]);

		actives += alarmes[i].active;
		if (p && (!pa || p < pa))
			pa = p;
	}
	for (int i = 0; i < n_minuteurs; i++)
		en_marche += minuteurs[i].etat == ZA_EN_MARCHE;
	refs_sonnerie(refs, sizeof(refs));
	repond(c, "heure_sure=%d|reveil=%s|prochaine=%lld|sonne=%s|son=%d|vib=%d|appel=%d|alarmes=%d|actives=%d"
	       "|minuteurs=%d|en_marche=%d|attente_heure=%d|base=%s",
	       za_heure_sure(), reveil_suit(), pa, refs,
	       za_son_joue(), za_vib_marche(), en_appel, n_alarmes, actives, n_minuteurs, en_marche,
	       attente_heure, base_en_retard ? "retard" : "ok");
	repond(c, "ok");
}

/* ---- replace : toutes les échéances d'un propriétaire, d'un coup ------------ */

void remplace_debut(struct client *c, const struct za_champs *ch)
{
	const char *proprio = za_champ(ch, "proprio");

	if (!proprio || !proprio_valable(proprio) || ch->n != 1) {
		repond(c, "err proprio");
		return;
	}
	c->lot = calloc(ZA_MAX_PAR_PROPRIO, sizeof(*c->lot));
	if (!c->lot) {
		repond(c, "err memoire");
		return;
	}
	snprintf(c->proprio, sizeof(c->proprio), "%s", proprio);
	c->remplace = true;
	c->n_lot = c->n_lignes = 0;
	c->motif[0] = 0;
}

void remplace_faute(struct client *c, const char *motif)
{
	if (!c->motif[0])
		snprintf(c->motif, sizeof(c->motif), "%s ligne=%d", motif, c->n_lignes);
}

void remplace_applique(struct client *c)
{
	static struct za_alarme neuf[ZA_MAX_ALARMES];
	long long maintenant = za_maintenant();
	int n = 0, autres;
	bool bon = true;

	for (int i = 0; i < n_alarmes; i++)
		if (strcmp(alarmes[i].proprio, c->proprio))
			neuf[n++] = alarmes[i];
	autres = n;
	if (autres + c->n_lot > ZA_MAX_ALARMES) {
		repond(c, "err plein");
		return;
	}
	if (za_base_debut() < 0) {
		repond(c, "err base");
		return;
	}
	for (int i = 0; i < c->n_lot && bon; i++) {
		struct za_alarme *ex = alarme_par_cle(c->proprio, c->lot[i].cle);

		arme(&c->lot[i], ex, maintenant);
		bon = za_base_ecrit_alarme(&c->lot[i]) == 0;
		neuf[n++] = c->lot[i];
	}
	for (int i = 0; i < n_alarmes && bon; i++) {
		bool garde = strcmp(alarmes[i].proprio, c->proprio) != 0;

		for (int k = autres; k < n && !garde; k++)
			garde = neuf[k].id == alarmes[i].id;
		if (!garde)
			bon = za_base_supprime_alarme(alarmes[i].id) == 0;
	}
	if (za_base_fin(bon) < 0)
		bon = false;
	if (!bon) {
		repond(c, "err base");
		return;
	}
	memcpy(alarmes, neuf, (size_t)n * sizeof(neuf[0]));
	n_alarmes = n;
	change |= CH_ALARMES;
	repond(c, "n=%d", c->n_lot);
	repond(c, "ok");
}

void remplace_ligne(struct client *c, char *ligne)
{
	struct za_champs ch;
	struct za_alarme *ex, nv, essai;
	const char *cle, *motif;

	if (!strcmp(ligne, "fin")) {
		if (c->motif[0])
			repond(c, "err %s", c->motif);
		else
			remplace_applique(c);
		free(c->lot);
		c->lot = NULL;
		c->remplace = false;
		return;
	}
	c->n_lignes++;
	if (c->motif[0])
		return;
	if (za_champs_lit(ligne, &ch) < 0) {
		remplace_faute(c, "champs");
		return;
	}
	cle = za_champ(&ch, "cle");
	if (!cle || za_champ(&ch, "id") || za_champ(&ch, "proprio")) {
		remplace_faute(c, "cle");
		return;
	}
	for (int i = 0; i < c->n_lot; i++)
		if (!strcmp(c->lot[i].cle, cle)) {
			remplace_faute(c, "double");
			return;
		}
	if (c->n_lot >= ZA_MAX_PAR_PROPRIO) {
		remplace_faute(c, "plein");
		return;
	}
	ex = alarme_par_cle(c->proprio, cle);
	if (ex) {
		nv = *ex;
	} else if (cle_valable(cle)) {
		alarme_neuve(&nv, c->proprio, cle);
	} else {
		remplace_faute(c, "cle");
		return;
	}
	motif = alarme_champs(&ch, &nv, !ex);
	if (motif) {
		remplace_faute(c, motif);
		return;
	}
	essai = nv;
	arme(&essai, ex, za_maintenant());
	if (essai.active && essai.date && !za_prochaine(&essai)) {
		remplace_faute(c, "passe");
		return;
	}
	c->lot[c->n_lot++] = nv;
}

/* ---- minuteurs ---------------------------------------------------------------- */

void minuteur_lance(struct za_minuteur *m, long long duree_ms)
{
	long long boot = za_boot_ms();

	m->etat = ZA_EN_MARCHE;
	m->fin_boot_ms = boot + duree_ms;
	m->fin_utc = za_maintenant() + (duree_ms + 999) / 1000;
	m->restant_ms = 0;
	m->sonne_le = 0;
	snprintf(m->demarrage, sizeof(m->demarrage), "%s", boot_id);
}

void minuteur_zero(struct za_minuteur *m)
{
	m->etat = ZA_ARRETE;
	m->fin_boot_ms = m->fin_utc = m->restant_ms = m->sonne_le = 0;
}

void cmd_minuteur_set(struct client *c, const struct za_champs *ch)
{
	static const char *const connus[] = { "id", "proprio", "cle", "duree", "libelle", "rang", NULL };
	const char *proprio = za_champ(ch, "proprio"), *cle = za_champ(ch, "cle"), *s;
	struct za_minuteur *ex = NULL, nv;
	long long id = 0, v;
	int r;

	for (int i = 0; i < ch->n; i++) {
		int k = 0;

		while (connus[k] && strcmp(connus[k], ch->cle[i]))
			k++;
		if (!connus[k]) {
			repond(c, "err champ");
			return;
		}
	}
	if (za_champ_entier(ch, "id", 0, LLONG_MAX, &id) < 0 || (proprio && !proprio_valable(proprio))) {
		repond(c, "err %s", proprio && !proprio_valable(proprio) ? "proprio" : "id");
		return;
	}
	if (!proprio)
		proprio = ZA_PROPRIO_DEFAUT;
	if (id) {
		ex = minuteur_par_id(id);
		if (!ex) {
			repond(c, "err inconnu");
			return;
		}
	} else if (cle) {
		for (int i = 0; i < n_minuteurs; i++)
			if (!strcmp(minuteurs[i].proprio, proprio) && !strcmp(minuteurs[i].cle, cle))
				ex = &minuteurs[i];
		if (!ex && !cle_valable(cle)) {
			repond(c, "err cle");
			return;
		}
	}
	if (ex) {
		nv = *ex;
	} else {
		if (n_minuteurs >= ZA_MAX_MINUTEURS) {
			repond(c, "err plein");
			return;
		}
		memset(&nv, 0, sizeof(nv));
		snprintf(nv.proprio, sizeof(nv.proprio), "%s", proprio);
		snprintf(nv.cle, sizeof(nv.cle), "%s", cle ? cle : "");
	}
	r = za_champ_entier(ch, "duree", 1, ZA_DUREE_MAX_S, &v);
	if (r < 0 || (!r && !ex)) {
		repond(c, "err duree");
		return;
	}
	if (r && v != nv.duree_s) {
		/* la durée d'un minuteur en marche ne se change que par « timer add » */
		if (nv.etat != ZA_ARRETE) {
			repond(c, "err etat");
			return;
		}
		nv.duree_s = (int)v;
	}
	r = za_champ_entier(ch, "rang", 0, 9999, &v);
	if (r < 0) {
		repond(c, "err rang");
		return;
	}
	if (r)
		nv.rang = (int)v;
	if ((s = za_champ(ch, "libelle"))) {
		if (strlen(s) >= sizeof(nv.libelle) || !za_texte_propre(s)) {
			repond(c, "err libelle");
			return;
		}
		strcpy(nv.libelle, s);
	}
	if (za_base_ecrit_minuteur(&nv) < 0) {
		repond(c, "err base");
		return;
	}
	if (ex)
		*ex = nv;
	else
		minuteurs[n_minuteurs++] = nv;
	change |= CH_MINUTEURS;
	repond(c, "id=%lld", nv.id);
	repond(c, "ok");
}

void cmd_minuteur(struct client *c, const char *quoi, const struct za_champs *ch)
{
	long long maintenant = za_maintenant(), boot = za_boot_ms(), id = 0, s = 0;
	struct za_minuteur *m;

	if (!strcmp(quoi, "list")) {
		for (int i = 0; i < n_minuteurs; i++)
			ligne_minuteur(c, &minuteurs[i], maintenant, boot);
		repond(c, "ok");
		return;
	}
	if (!strcmp(quoi, "set")) {
		cmd_minuteur_set(c, ch);
		return;
	}
	if (za_champ_entier(ch, "id", 1, LLONG_MAX, &id) <= 0 || !(m = minuteur_par_id(id))) {
		repond(c, "err inconnu");
		return;
	}
	if (!strcmp(quoi, "start")) {
		/* arrêté ou sonnant : la durée entière ; en pause : ce qui restait */
		if (m->etat == ZA_EN_PAUSE)
			minuteur_lance(m, m->restant_ms);
		else if (m->etat != ZA_EN_MARCHE)
			minuteur_lance(m, m->duree_s * 1000LL);
	} else if (!strcmp(quoi, "pause")) {
		if (m->etat != ZA_EN_MARCHE) {
			repond(c, "err etat");
			return;
		}
		m->restant_ms = m->fin_boot_ms > boot ? m->fin_boot_ms - boot : 1;
		m->etat = ZA_EN_PAUSE;
		m->fin_boot_ms = m->fin_utc = 0;
	} else if (!strcmp(quoi, "reset")) {
		minuteur_zero(m);
	} else if (!strcmp(quoi, "stop")) {
		if (m->etat != ZA_SONNE) {
			repond(c, "err etat");
			return;
		}
		minuteur_zero(m);
	} else if (!strcmp(quoi, "add")) {
		if (za_champ_entier(ch, "s", 1, ZA_DUREE_MAX_S, &s) <= 0) {
			repond(c, "err s");
			return;
		}
		if (m->etat == ZA_EN_MARCHE) {
			if (m->fin_boot_ms - boot + s * 1000 > ZA_DUREE_MAX_S * 1000LL) {
				repond(c, "err duree");
				return;
			}
			m->fin_boot_ms += s * 1000;
			m->fin_utc += s;
		} else if (m->etat == ZA_EN_PAUSE) {
			if (m->restant_ms + s * 1000 > ZA_DUREE_MAX_S * 1000LL) {
				repond(c, "err duree");
				return;
			}
			m->restant_ms += s * 1000;
		} else if (m->etat == ZA_ARRETE) {
			if (m->duree_s + s > ZA_DUREE_MAX_S) {
				repond(c, "err duree");
				return;
			}
			m->duree_s += (int)s;
		} else {
			repond(c, "err etat");
			return;
		}
	} else if (!strcmp(quoi, "delete")) {
		if (za_base_supprime_minuteur(m->id) < 0) {
			repond(c, "err base");
			return;
		}
		*m = minuteurs[--n_minuteurs];
		change |= CH_MINUTEURS;
		repond(c, "ok");
		return;
	} else {
		repond(c, "err commande");
		return;
	}
	sauve_minuteur(m);
	repond(c, "ok");
}

/* ---- une ligne reçue ------------------------------------------------------------ */

void traite_ligne(struct client *c, char *ligne)
{
	struct za_champs ch;
	char *arg, *sous = vide;

	if (c->remplace) {
		remplace_ligne(c, ligne);
		return;
	}
	arg = strchr(ligne, ' ');
	if (arg)
		*arg++ = 0;
	else
		arg = vide;
	if (!strcmp(ligne, "timer")) {
		sous = arg;
		arg = strchr(sous, ' ');
		if (arg)
			*arg++ = 0;
		else
			arg = vide;
	}
	if (za_champs_lit(arg, &ch) < 0) {
		repond(c, "err champs");
		return;
	}
	if (!strcmp(ligne, "timer")) {
		cmd_minuteur(c, sous, &ch);
	} else if (!strcmp(ligne, "version")) {
		repond(c, "version=%d|schema=%d|max_alarmes=%d|max_par_proprio=%d|max_minuteurs=%d|duree_max=%d",
		       ZA_PROTOCOLE, ZA_SCHEMA, ZA_MAX_ALARMES, ZA_MAX_PAR_PROPRIO, ZA_MAX_MINUTEURS,
		       ZA_DUREE_MAX_S);
		repond(c, "ok");
	} else if (!strcmp(ligne, "status")) {
		cmd_status(c);
	} else if (!strcmp(ligne, "list")) {
		const char *proprio = za_champ(&ch, "proprio");

		for (int i = 0; i < n_alarmes; i++)
			if (!proprio || !strcmp(proprio, alarmes[i].proprio))
				ligne_alarme(c, &alarmes[i]);
		repond(c, "ok");
	} else if (!strcmp(ligne, "set")) {
		cmd_set(c, &ch);
	} else if (!strcmp(ligne, "delete")) {
		cmd_delete(c, &ch);
	} else if (!strcmp(ligne, "stop")) {
		cmd_stop(c, &ch, false);
	} else if (!strcmp(ligne, "snooze")) {
		cmd_stop(c, &ch, true);
	} else if (!strcmp(ligne, "quiet")) {
		if (son_fin_ms)
			phase_fin(za_boot_ms());
		repond(c, "ok");
	} else if (!strcmp(ligne, "replace")) {
		remplace_debut(c, &ch);
	} else if (!strcmp(ligne, "watch")) {
		c->veille = true;
		repond(c, "ok");
	} else {
		repond(c, "err commande");
	}
}

void lit_client(struct client *c)
{
	ssize_t n = recv(c->fd, c->tampon + c->len, sizeof(c->tampon) - 1 - c->len, 0);
	char *debut, *fin;

	if (n < 0 && (errno == EAGAIN || errno == EINTR))
		return;
	if (n <= 0) {
		ferme_client(c);
		return;
	}
	c->len += (size_t)n;
	c->tampon[c->len] = 0;
	if (strlen(c->tampon) != c->len) {	/* un octet nul : pas du texte */
		ferme_client(c);
		return;
	}
	debut = c->tampon;
	while (c->fd && (fin = strchr(debut, '\n'))) {
		*fin = 0;
		if (fin > debut && fin[-1] == '\r')
			fin[-1] = 0;
		traite_ligne(c, debut);
		recalcule();
		debut = fin + 1;
	}
	if (!c->fd)
		return;
	c->len = strlen(debut);
	memmove(c->tampon, debut, c->len + 1);
	if (c->len == sizeof(c->tampon) - 1) {
		repond(c, "err ligne");
		ferme_client(c);
	}
}

void accepte(int ecoute)
{
	int fd = accept4(ecoute, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC);

	if (fd < 0)
		return;
	for (int i = 0; i < MAX_CLIENTS; i++)
		if (!clients[i].fd) {
			clients[i].fd = fd;
			return;
		}
	(void)!write(fd, "err plein\n", 10);
	close(fd);
}
