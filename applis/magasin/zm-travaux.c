// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : les travaux par libflatpak. Voir zm-travaux.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zm-travaux.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <flatpak.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/stat.h>
#include <unistd.h>

/* ---- identifiants, données ---- */

bool zm_id_valide(const char *id) {
	if (!id || !*id || strlen(id) > 255) return false;
	int parties = 1;
	bool debut = true;
	for (const char *p = id; *p; p++) {
		if (*p == '.') {
			if (debut) return false;	/* partie vide */
			parties++;
			debut = true;
			continue;
		}
		if (!g_ascii_isalnum(*p) && *p != '_' && *p != '-') return false;
		if (debut && (*p == '-' || g_ascii_isdigit(*p))) return false;
		debut = false;
	}
	return !debut && parties >= 3;
}

/* Vide le dossier ouvert `fd` (sans le fermer), sans suivre les liens ni
 * changer de système de fichiers. */
static int vide(int fd, dev_t dev, int profondeur) {
	if (profondeur > 256) return ELOOP;
	int lecture = dup(fd);
	if (lecture < 0) return errno;
	DIR *d = fdopendir(lecture);
	if (!d) { int e = errno; close(lecture); return e; }
	int err = 0;
	struct dirent *de;
	while ((de = readdir(d))) {
		const char *n = de->d_name;
		if (n[0] == '.' && (!n[1] || (n[1] == '.' && !n[2]))) continue;
		struct stat st;
		if (fstatat(fd, n, &st, AT_SYMLINK_NOFOLLOW) < 0) { err = errno; continue; }
		if (S_ISDIR(st.st_mode)) {
			if (st.st_dev != dev) { err = EXDEV; continue; }
			int sous = openat(fd, n, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
			if (sous < 0) { err = errno; continue; }
			int e = vide(sous, dev, profondeur + 1);
			close(sous);
			if (e) { err = e; continue; }
			if (unlinkat(fd, n, AT_REMOVEDIR) < 0) err = errno;
		} else if (unlinkat(fd, n, 0) < 0) err = errno;
	}
	closedir(d);
	return err;
}

int zm_retire_donnees(const char *id) {
	if (!zm_id_valide(id)) return EINVAL;
	gchar *app = g_build_filename(g_get_home_dir(), ".var", "app", NULL);
	int parent = open(app, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	g_free(app);
	if (parent < 0) return errno == ENOENT ? ENOENT : errno;
	struct stat st;
	int err = 0;
	if (fstatat(parent, id, &st, AT_SYMLINK_NOFOLLOW) < 0) err = errno;
	else if (!S_ISDIR(st.st_mode)) err = unlinkat(parent, id, 0) < 0 ? errno : 0;	/* un lien : lui seul */
	else {
		int fd = openat(parent, id, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
		if (fd < 0) err = errno;
		else {
			err = vide(fd, st.st_dev, 0);
			close(fd);
			if (!err && unlinkat(parent, id, AT_REMOVEDIR) < 0) err = errno;
		}
	}
	close(parent);
	return err;
}

/* ---- installation ---- */

static FlatpakInstallation *installation(const char *chemin, GCancellable *c, GError **e) {
	if (!chemin) return flatpak_installation_new_user(c, e);
	GFile *f = g_file_new_for_path(chemin);
	FlatpakInstallation *i = flatpak_installation_new_for_path(f, TRUE, c, e);
	g_object_unref(f);
	return i;
}

static int code(const GError *e) {
	if (!e) return 0;
	if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return ECANCELED;
	/* suite 1 : disque plein et réseau absent, dits en clair */
	if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_NO_SPACE)) return ENOSPC;
	if (e->domain == G_IO_ERROR && (e->code == G_IO_ERROR_NETWORK_UNREACHABLE ||
			e->code == G_IO_ERROR_HOST_NOT_FOUND || e->code == G_IO_ERROR_HOST_UNREACHABLE ||
			e->code == G_IO_ERROR_TIMED_OUT || e->code == G_IO_ERROR_CONNECTION_REFUSED))
		return ENETUNREACH;
	if (e->domain == G_RESOLVER_ERROR) return ENETUNREACH;
	/* libostree et libsoup ne posent pas toujours le code : le texte d'errno */
	if (e->message && strstr(e->message, "No space left on device")) return ENOSPC;
	/* libostree refuse d'écrire s'il resterait moins que sa marge
	 * (min-free-space-size, 500 Mo par défaut) : rien n'est écrit, c'est
	 * bien « plus assez de place » (épreuve de la suite 1) */
	if (e->message && strstr(e->message, "min-free-space")) return ENOSPC;
	if (e->domain == FLATPAK_ERROR) {
		switch (e->code) {
		case FLATPAK_ERROR_ALREADY_INSTALLED: return EEXIST;
		case FLATPAK_ERROR_NOT_INSTALLED:
		case FLATPAK_ERROR_REF_NOT_FOUND: return ENOENT;
		case FLATPAK_ERROR_REMOTE_NOT_FOUND: return ENXIO;
		case FLATPAK_ERROR_ABORTED: return ECANCELED;
		default: break;
		}
	}
	return EIO;
}

int zm_depot_ajoute(const char *chemin, const char *nom, const char *flatpakrepo, const char *filtre) {
	GError *e = NULL;
	FlatpakInstallation *i = installation(chemin, NULL, &e);
	if (!i) { g_clear_error(&e); return EIO; }
	int err = 0;
	FlatpakRemote *r = flatpak_installation_get_remote_by_name(i, nom, NULL, NULL);
	bool existait = r != NULL;
	if (!r) {
		gchar *texte = NULL;
		gsize n = 0;
		if (!g_file_get_contents(flatpakrepo, &texte, &n, NULL)) err = ENOENT;
		else {
			GBytes *b = g_bytes_new_take(texte, n);
			r = flatpak_remote_new_from_file(nom, b, &e);
			g_bytes_unref(b);
			if (!r) err = EINVAL;
		}
	}
	if (!err) {
		flatpak_remote_set_filter(r, filtre);
		bool bon = existait ? flatpak_installation_modify_remote(i, r, NULL, &e)
			: flatpak_installation_add_remote(i, r, FALSE, NULL, &e);
		if (!bon) err = code(e);
	}
	g_clear_error(&e);
	if (r) g_object_unref(r);
	g_object_unref(i);
	return err;
}

/* ---- le fil de travail ---- */

struct zm_travaux {
	pthread_t fil;
	pthread_mutex_t verrou;
	pthread_cond_t reveil;
	int efd;
	bool arret;
	char *installation;
	/* la demande */
	bool demande, occupe;
	enum zm_quoi quoi;
	char id[256], depot[64];
	bool donnees;
	GCancellable *annule;
	/* l'état publié */
	struct zm_avance avance;
	bool neuf;
	/* côté fil : le travail en cours */
	struct zm_avance cours;
	gint64 dernier;
	guint64 octets_vus;	/* « vie » : ce qui a déjà été vu */
	guint etat_vu;
};

static void publie(struct zm_travaux *t, bool force) {
	gint64 m = g_get_monotonic_time();
	if (!force && m - t->dernier < 250000) return;	/* au plus quatre fois par seconde */
	t->dernier = m;
	pthread_mutex_lock(&t->verrou);
	t->avance = t->cours;
	t->neuf = true;
	pthread_mutex_unlock(&t->verrou);
	uint64_t un = 1;
	if (write(t->efd, &un, sizeof(un)) < 0) { /* déjà lisible */ }
}

static void progres(FlatpakTransactionProgress *p, gpointer data) {
	struct zm_travaux *t = data;
	int avant = t->cours.pourcent;
	t->cours.pourcent = flatpak_transaction_progress_get_progress(p);
	if (t->cours.pourcent != avant || flatpak_transaction_progress_get_bytes_transferred(p) != t->octets_vus) {
		t->octets_vus = flatpak_transaction_progress_get_bytes_transferred(p);
		t->cours.vie++;
	}
	publie(t, false);
}

/* Le catalogue (mise à jour de l'AppStream) : libflatpak n'a pour lui que
 * l'ancien rappel, avec un texte d'état qui porte les octets reçus. « vie »
 * n'avance que si ce texte ou le pourcentage change : un rappel répété sans
 * rien de neuf (réseau muet) ne compte pas. */
static void progres_catalogue(const char *etat, guint pourcent, gboolean estime, gpointer data) {
	struct zm_travaux *t = data;
	guint h = (etat ? g_str_hash(etat) : 0) ^ (pourcent * 2654435761u);
	if (h != t->etat_vu) {
		t->etat_vu = h;
		t->cours.vie++;
	}
	t->cours.pourcent = (int)MIN(pourcent, 100u);
	publie(t, false);
	(void)estime;
}

static void nouvelle_op(FlatpakTransaction *tr, FlatpakTransactionOperation *op, FlatpakTransactionProgress *p,
		gpointer data) {
	struct zm_travaux *t = data;
	t->cours.operation++;
	t->cours.pourcent = 0;
	t->octets_vus = 0;
	snprintf(t->cours.ref, sizeof(t->cours.ref), "%s", flatpak_transaction_operation_get_ref(op));
	flatpak_transaction_progress_set_update_frequency(p, 250);
	g_signal_connect(p, "changed", G_CALLBACK(progres), t);
	publie(t, true);
	(void)tr;
}

static gboolean pret(FlatpakTransaction *tr, gpointer data) {
	struct zm_travaux *t = data;
	GList *ops = flatpak_transaction_get_operations(tr);
	t->cours.operations = (int)g_list_length(ops);
	g_list_free_full(ops, g_object_unref);
	publie(t, true);
	return TRUE;	/* la personne a déjà dit oui dans le Store */
}

static gboolean erreur_op(FlatpakTransaction *tr, FlatpakTransactionOperation *op, GError *e,
		FlatpakTransactionErrorDetails details, gpointer data) {
	struct zm_travaux *t = data;
	if (!t->cours.erreur) {
		t->cours.erreur = code(e);
		snprintf(t->cours.message, sizeof(t->cours.message), "%s", e ? e->message : "");
	}
	(void)tr; (void)op; (void)details;
	return FALSE;	/* on s'arrête à la première erreur */
}

static gboolean jamais(FlatpakTransaction *tr, gint raison, gchar *de, gchar *nom, gchar *url, gpointer data) {
	(void)tr; (void)raison; (void)de; (void)nom; (void)url; (void)data;
	return FALSE;	/* aucun dépôt n'est ajouté en douce */
}

static gint premier_depot(FlatpakTransaction *tr, const char *pour, const char *ref, const char *const *depots,
		gpointer data) {
	(void)tr; (void)pour; (void)ref; (void)depots; (void)data;
	return 0;
}

static FlatpakTransaction *transaction(struct zm_travaux *t, FlatpakInstallation *i, GError **e) {
	FlatpakTransaction *tr = flatpak_transaction_new_for_installation(i, t->annule, e);
	if (!tr) return NULL;
	flatpak_transaction_set_no_interaction(tr, TRUE);
	g_signal_connect(tr, "new-operation", G_CALLBACK(nouvelle_op), t);
	g_signal_connect(tr, "ready", G_CALLBACK(pret), t);
	g_signal_connect(tr, "operation-error", G_CALLBACK(erreur_op), t);
	g_signal_connect(tr, "add-new-remote", G_CALLBACK(jamais), t);
	g_signal_connect(tr, "choose-remote-for-ref", G_CALLBACK(premier_depot), t);
	return tr;
}

const char *zm_arch(void) {
	return flatpak_get_default_arch();
}

static char *ref_appli(const char *id) {
	return g_strdup_printf("app/%s/%s/stable", id, flatpak_get_default_arch());
}

/* Lance la transaction ; garde la première erreur (celle de l'opération, plus
 * parlante que celle de flatpak_transaction_run). */
static void lance_transaction(struct zm_travaux *t, FlatpakTransaction *tr) {
	GError *e = NULL;
	if (!flatpak_transaction_run(tr, t->annule, &e) && !t->cours.erreur) {
		t->cours.erreur = code(e);
		snprintf(t->cours.message, sizeof(t->cours.message), "%s", e ? e->message : "");
	}
	if (g_cancellable_is_cancelled(t->annule)) t->cours.erreur = ECANCELED;
	g_clear_error(&e);
}

static void retire_inutiles(struct zm_travaux *t, FlatpakInstallation *i) {
	GError *e = NULL;
	GPtrArray *inutiles = flatpak_installation_list_unused_refs(i, NULL, t->annule, &e);
	g_clear_error(&e);
	if (!inutiles || !inutiles->len) {
		if (inutiles) g_ptr_array_unref(inutiles);
		return;
	}
	FlatpakTransaction *tr = transaction(t, i, &e);
	if (tr) {
		for (guint k = 0; k < inutiles->len; k++) {
			gchar *ref = flatpak_ref_format_ref(FLATPAK_REF(g_ptr_array_index(inutiles, k)));
			flatpak_transaction_add_uninstall(tr, ref, NULL);
			g_free(ref);
		}
		lance_transaction(t, tr);
		g_object_unref(tr);
	}
	g_clear_error(&e);
	g_ptr_array_unref(inutiles);
}

static void travaille(struct zm_travaux *t, enum zm_quoi quoi, const char *id, const char *depot, bool donnees) {
	GError *e = NULL;
	FlatpakInstallation *i = installation(t->installation, t->annule, &e);
	if (!i) {
		t->cours.erreur = code(e);
		snprintf(t->cours.message, sizeof(t->cours.message), "%s", e ? e->message : "");
		g_clear_error(&e);
		return;
	}
	switch (quoi) {
	case ZM_CATALOGUE: {
		/* un dépôt nommé, ou (nom vide) tous ceux de l'installation qui sont
		 * en service : Flathub et ceux que l'utilisateur a ajoutés */
		GPtrArray *noms = g_ptr_array_new_with_free_func(g_free);
		if (depot && *depot) g_ptr_array_add(noms, g_strdup(depot));
		else {
			GPtrArray *rs = flatpak_installation_list_remotes(i, t->annule, &e);
			for (guint k = 0; rs && k < rs->len; k++) {
				FlatpakRemote *r = g_ptr_array_index(rs, k);
				if (!flatpak_remote_get_disabled(r)) g_ptr_array_add(noms, g_strdup(flatpak_remote_get_name(r)));
			}
			if (rs) g_ptr_array_unref(rs);
			g_clear_error(&e);
		}
		t->cours.operations = (int)noms->len;
		for (guint k = 0; k < noms->len && !g_cancellable_is_cancelled(t->annule); k++) {
			gboolean change = FALSE;
			t->cours.operation = (int)k + 1;
			t->cours.pourcent = 0;
			snprintf(t->cours.ref, sizeof(t->cours.ref), "%s", (char *)g_ptr_array_index(noms, k));
			t->cours.vie++;
			publie(t, true);
			t->etat_vu = 0;
			if (!flatpak_installation_update_appstream_full_sync(i, g_ptr_array_index(noms, k), NULL,
					progres_catalogue, t, &change, t->annule, &e)) {
				/* la première erreur est gardée ; les autres dépôts sont tentés */
				if (!t->cours.erreur) {
					t->cours.erreur = code(e);
					snprintf(t->cours.message, sizeof(t->cours.message), "%s", e ? e->message : "");
				}
				g_clear_error(&e);
			}
		}
		if (g_cancellable_is_cancelled(t->annule) && !t->cours.erreur) t->cours.erreur = ECANCELED;
		g_ptr_array_unref(noms);
		break;
	}
	case ZM_CHERCHER_MAJ: {
		GPtrArray *refs = flatpak_installation_list_installed_refs_for_update(i, t->annule, &e);
		if (!refs) {
			t->cours.erreur = code(e);
			snprintf(t->cours.message, sizeof(t->cours.message), "%s", e ? e->message : "");
			break;
		}
		for (guint k = 0; k < refs->len && t->cours.n_maj < ZM_MAJ_MAX; k++) {
			FlatpakRef *r = FLATPAK_REF(g_ptr_array_index(refs, k));
			if (flatpak_ref_get_kind(r) != FLATPAK_REF_KIND_APP) continue;
			snprintf(t->cours.maj[t->cours.n_maj++], 256, "%s", flatpak_ref_get_name(r));
		}
		g_ptr_array_unref(refs);
		break;
	}
	case ZM_INSTALLER:
	case ZM_METTRE_A_JOUR:
	case ZM_RETIRER: {
		FlatpakTransaction *tr = transaction(t, i, &e);
		if (!tr) {
			t->cours.erreur = code(e);
			break;
		}
		bool ajoute = true;
		if (quoi == ZM_METTRE_A_JOUR && !id[0]) {
			GPtrArray *refs = flatpak_installation_list_installed_refs_for_update(i, t->annule, &e);
			for (guint k = 0; refs && k < refs->len; k++) {
				gchar *ref = flatpak_ref_format_ref(FLATPAK_REF(g_ptr_array_index(refs, k)));
				flatpak_transaction_add_update(tr, ref, NULL, NULL, NULL);
				g_free(ref);
			}
			if (refs) g_ptr_array_unref(refs);
			else ajoute = false;
		} else {
			gchar *ref = ref_appli(id);
			if (quoi == ZM_INSTALLER) ajoute = flatpak_transaction_add_install(tr, depot, ref, NULL, &e);
			else if (quoi == ZM_METTRE_A_JOUR) ajoute = flatpak_transaction_add_update(tr, ref, NULL, NULL, &e);
			else ajoute = flatpak_transaction_add_uninstall(tr, ref, &e);
			g_free(ref);
		}
		if (!ajoute) {
			t->cours.erreur = code(e);
			snprintf(t->cours.message, sizeof(t->cours.message), "%s", e ? e->message : "");
		} else if (flatpak_transaction_is_empty(tr)) {
			/* rien à faire : à jour */
		} else lance_transaction(t, tr);
		g_object_unref(tr);
		if (quoi == ZM_RETIRER && !t->cours.erreur) {
			if (donnees) {
				int d = zm_retire_donnees(id);
				if (d && d != ENOENT) {
					t->cours.erreur = d;
					snprintf(t->cours.message, sizeof(t->cours.message), "%s", g_strerror(d));
				}
			}
			retire_inutiles(t, i);	/* environnements devenus inutiles (--unused) */
		}
		break;
	}
	}
	g_clear_error(&e);
	g_object_unref(i);
}

static void *fil_de_travail(void *arg) {
	struct zm_travaux *t = arg;
	/* libflatpak se sert du contexte par défaut du fil : un contexte à nous */
	GMainContext *ctx = g_main_context_new();
	g_main_context_push_thread_default(ctx);
	pthread_mutex_lock(&t->verrou);
	for (;;) {
		while (!t->arret && !t->demande) pthread_cond_wait(&t->reveil, &t->verrou);
		if (t->arret) break;
		t->demande = false;
		enum zm_quoi quoi = t->quoi;
		char id[256], depot[64];
		memcpy(id, t->id, sizeof(id));
		memcpy(depot, t->depot, sizeof(depot));
		bool donnees = t->donnees;
		pthread_mutex_unlock(&t->verrou);

		memset(&t->cours, 0, sizeof(t->cours));
		t->cours.quoi = quoi;
		snprintf(t->cours.id, sizeof(t->cours.id), "%s", id);
		t->dernier = 0;
		publie(t, true);
		travaille(t, quoi, id, depot, donnees);
		t->cours.fini = true;

		pthread_mutex_lock(&t->verrou);
		t->occupe = false;
		pthread_mutex_unlock(&t->verrou);
		publie(t, true);
		pthread_mutex_lock(&t->verrou);
	}
	pthread_mutex_unlock(&t->verrou);
	g_main_context_pop_thread_default(ctx);
	g_main_context_unref(ctx);
	return NULL;
}

struct zm_travaux *zm_travaux_cree(const char *chemin) {
	struct zm_travaux *t = g_new0(struct zm_travaux, 1);
	t->efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	if (t->efd < 0) { g_free(t); return NULL; }
	t->installation = g_strdup(chemin);
	t->annule = g_cancellable_new();
	pthread_mutex_init(&t->verrou, NULL);
	pthread_cond_init(&t->reveil, NULL);
	if (pthread_create(&t->fil, NULL, fil_de_travail, t) != 0) {
		close(t->efd);
		g_object_unref(t->annule);
		g_free(t->installation);
		g_free(t);
		return NULL;
	}
	return t;
}

void zm_travaux_detruit(struct zm_travaux *t) {
	if (!t) return;
	g_cancellable_cancel(t->annule);
	pthread_mutex_lock(&t->verrou);
	t->arret = true;
	pthread_cond_signal(&t->reveil);
	pthread_mutex_unlock(&t->verrou);
	pthread_join(t->fil, NULL);
	close(t->efd);
	g_object_unref(t->annule);
	g_free(t->installation);
	pthread_mutex_destroy(&t->verrou);
	pthread_cond_destroy(&t->reveil);
	g_free(t);
}

int zm_travaux_fd(const struct zm_travaux *t) { return t->efd; }

bool zm_travaux_occupe(const struct zm_travaux *t) {
	pthread_mutex_lock((pthread_mutex_t *)&t->verrou);
	bool o = t->occupe;
	pthread_mutex_unlock((pthread_mutex_t *)&t->verrou);
	return o;
}

bool zm_travaux_lance(struct zm_travaux *t, enum zm_quoi quoi, const char *id, const char *depot, bool donnees) {
	bool besoin_id = quoi == ZM_INSTALLER || quoi == ZM_RETIRER || (quoi == ZM_METTRE_A_JOUR && id);
	if (besoin_id && !zm_id_valide(id)) return false;
	/* ZM_CATALOGUE : un dépôt vide les rafraîchit tous */
	if (quoi == ZM_INSTALLER && (!depot || !*depot)) return false;
	if (depot && strlen(depot) >= 64) return false;
	pthread_mutex_lock(&t->verrou);
	if (t->occupe) {
		pthread_mutex_unlock(&t->verrou);
		return false;
	}
	/* une annulation passée ne vaut pas pour ce travail-ci */
	if (g_cancellable_is_cancelled(t->annule)) {
		g_object_unref(t->annule);
		t->annule = g_cancellable_new();
	}
	t->occupe = t->demande = true;
	t->quoi = quoi;
	snprintf(t->id, sizeof(t->id), "%s", besoin_id ? id : "");
	snprintf(t->depot, sizeof(t->depot), "%s", depot ? depot : "");
	t->donnees = donnees;
	pthread_cond_signal(&t->reveil);
	pthread_mutex_unlock(&t->verrou);
	return true;
}

void zm_travaux_annule(struct zm_travaux *t) {
	g_cancellable_cancel(t->annule);
}

bool zm_travaux_recolte(struct zm_travaux *t, struct zm_avance *a) {
	uint64_t n;
	if (read(t->efd, &n, sizeof(n)) < 0) { /* rien à vider */ }
	pthread_mutex_lock(&t->verrou);
	bool neuf = t->neuf;
	if (neuf) *a = t->avance;
	t->neuf = false;
	pthread_mutex_unlock(&t->verrou);
	return neuf;
}
