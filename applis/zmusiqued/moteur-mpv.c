// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : le moteur de lecture, par libmpv.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14. Décision de x13alx : libmpv (question 22
 * des préparatifs). Étude : etude-06-musique.md § 3.2.
 *
 * libmpv n'existe que pendant qu'un morceau est chargé : ouvrir le crée,
 * fermer le rend. Ses fils réveillent notre boucle par un tube ; nous ne
 * lui demandons jamais la position à intervalle. Sortie : PipeWire, sans blanc
 * entre deux morceaux, vitesse avec correction de hauteur.
 *
 * Ce fichier est l'enveloppe que la Galerie pourra reprendre pour la vidéo
 * (création, options, événements) : rien ici n'est propre à la file de Musique.
 */
#include "demon.h"

#include <fcntl.h>
#include <malloc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <mpv/client.h>

static mpv_handle *mpv;
static int tube[2] = { -1, -1 };

static void reveil(void *inutile)
{
	(void)inutile;
	char c = 1;
	if (write(tube[1], &c, 1) < 0) { /* tube plein : la boucle est déjà prévenue */ }
}

static void option(const char *cle, const char *valeur)
{
	if (mpv_set_option_string(mpv, cle, valeur) < 0)
		fprintf(stderr, "zmusiqued : option %s=%s refusée par libmpv\n", cle, valeur);
}

static int lm_init(void)
{
	if (pipe2(tube, O_CLOEXEC | O_NONBLOCK))
		return -1;
	return tube[0];
}

static int lm_ouvrir(const char *gain, double volume)
{
	const char *sortie = getenv("ZMUSIQUE_AO");	/* bancs : « null », pas de carte son */
	if (mpv)
		return 0;
	mpv = mpv_create();
	if (!mpv)
		return -1;
	option("config", "no");
	option("terminal", "no");
	option("video", "no");
	option("audio-display", "no");
	option("idle", "yes");
	option("load-scripts", "no");
	option("ytdl", "no");
	option("input-default-bindings", "no");
	option("ao", sortie && *sortie ? sortie : "pipewire");
	option("audio-client-name", "Musique");
	option("gapless-audio", "weak");
	option("audio-pitch-correction", "yes");
	option("replaygain", gain && *gain ? gain : "no");
	/* Fichiers locaux : pas de cache réseau, peu d'avance de lecture. */
	option("cache", "no");
	option("demuxer-readahead-secs", "2");
	if (mpv_initialize(mpv) < 0) {
		mpv_terminate_destroy(mpv);
		mpv = NULL;
		return -1;
	}
	mpv_set_property(mpv, "volume", MPV_FORMAT_DOUBLE, &volume);
	mpv_observe_property(mpv, 1, "pause", MPV_FORMAT_FLAG);
	mpv_set_wakeup_callback(mpv, reveil, NULL);
	return 0;
}

static bool lm_ouvert(void)
{
	return mpv != NULL;
}

static void lm_fermer(void)
{
	if (!mpv)
		return;
	mpv_set_wakeup_callback(mpv, NULL, NULL);
	mpv_terminate_destroy(mpv);
	mpv = NULL;
	malloc_trim(0);	/* rend au système la mémoire que le moteur avait prise */
}

/* Lance une commande loadfile et rend l'identifiant de l'entrée créée, 0 en cas de refus. */
static uint64_t charger(const char **commande)
{
	mpv_node retour;
	uint64_t id = 0;
	if (mpv_command_ret(mpv, commande, &retour) < 0)
		return 0;
	if (retour.format == MPV_FORMAT_NODE_MAP)
		for (int i = 0; i < retour.u.list->num; i++)
			if (!strcmp(retour.u.list->keys[i], "playlist_entry_id")
			    && retour.u.list->values[i].format == MPV_FORMAT_INT64)
				id = (uint64_t)retour.u.list->values[i].u.int64;
	mpv_free_node_contents(&retour);
	return id;
}

static uint64_t lm_charger(const char *chemin, int64_t debut_ms)
{
	char debut[48] = "";
	int non = 0;
	double un = 1;
	if (!mpv)
		return 0;
	if (debut_ms > 500)
		snprintf(debut, sizeof(debut), "start=%lld.%03d", (long long)(debut_ms / 1000), (int)(debut_ms % 1000));
	mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &non);
	mpv_set_property(mpv, "mute", MPV_FORMAT_FLAG, &non);
	mpv_set_property(mpv, "speed", MPV_FORMAT_DOUBLE, &un);
	const char *commande[] = { "loadfile", chemin, "replace", "-1", debut, NULL };
	return charger(commande);
}

static uint64_t lm_preparer(const char *chemin)
{
	if (!mpv)
		return 0;
	const char *commande[] = { "loadfile", chemin, "append", NULL };
	return charger(commande);
}

static void lm_oublier(void)
{
	/* playlist-clear retire tout sauf l'entrée en cours de lecture */
	const char *commande[] = { "playlist-clear", NULL };
	if (mpv)
		mpv_command(mpv, commande);
}

static void lm_passer(void)
{
	const char *commande[] = { "playlist-next", "force", NULL };
	if (mpv)
		mpv_command(mpv, commande);
}

static void lm_pause(bool pause)
{
	int p = pause;
	if (mpv)
		mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &p);
}

static void lm_aller(int64_t ms, bool relatif)
{
	char arg[48];
	if (!mpv)
		return;
	if (!relatif && ms < 0)
		ms = 0;
	snprintf(arg, sizeof(arg), "%s%lld.%03d", ms < 0 ? "-" : "", (long long)(llabs(ms) / 1000),
		 (int)(llabs(ms) % 1000));
	const char *commande[] = { "seek", arg, relatif ? "relative" : "absolute", NULL };
	mpv_command(mpv, commande);
}

static void lm_vitesse(double v)
{
	if (mpv && v > 0)
		mpv_set_property(mpv, "speed", MPV_FORMAT_DOUBLE, &v);
}

static void lm_muet(bool muet)
{
	int m = muet;
	if (mpv)
		mpv_set_property(mpv, "mute", MPV_FORMAT_FLAG, &m);
}

static void lm_volume(double v)
{
	if (mpv)
		mpv_set_property(mpv, "volume", MPV_FORMAT_DOUBLE, &v);
}

static void lm_boucle(bool un_seul)
{
	if (mpv)
		mpv_set_property_string(mpv, "loop-file", un_seul ? "inf" : "no");
}

static int64_t lm_position(void)
{
	double d = 0;
	if (mpv && mpv_get_property(mpv, "time-pos", MPV_FORMAT_DOUBLE, &d) >= 0)
		return (int64_t)(d * 1000);
	return -1;
}

static int64_t lm_duree(void)
{
	double d = 0;
	if (mpv && mpv_get_property(mpv, "duration", MPV_FORMAT_DOUBLE, &d) >= 0 && d > 0)
		return (int64_t)(d * 1000);
	return 0;
}

static bool lm_evenement(struct mo_evenement *e)
{
	char vide[64];
	while (read(tube[0], vide, sizeof(vide)) > 0) { }
	memset(e, 0, sizeof(*e));
	while (mpv) {
		mpv_event *m = mpv_wait_event(mpv, 0);
		switch (m->event_id) {
		case MPV_EVENT_NONE:
			return false;
		case MPV_EVENT_START_FILE:
			e->type = MO_DEBUT;
			e->jeton = (uint64_t)((mpv_event_start_file *)m->data)->playlist_entry_id;
			return true;
		case MPV_EVENT_PLAYBACK_RESTART:
			e->type = MO_PRET;
			return true;
		case MPV_EVENT_END_FILE: {
			mpv_event_end_file *f = m->data;
			e->type = MO_FIN;
			e->jeton = (uint64_t)f->playlist_entry_id;
			if (f->reason == MPV_END_FILE_REASON_EOF) {
				e->fin = MO_FIN_NATURELLE;
			} else if (f->reason == MPV_END_FILE_REASON_ERROR) {
				e->fin = MO_FIN_ERREUR;
				snprintf(e->texte, sizeof(e->texte), "%s", mpv_error_string(f->error));
			} else {
				e->fin = MO_FIN_AUTRE;
			}
			return true;
		}
		case MPV_EVENT_PROPERTY_CHANGE: {
			mpv_event_property *p = m->data;
			if (m->reply_userdata == 1 && p->format == MPV_FORMAT_FLAG && p->data) {
				e->type = MO_PAUSE;
				e->pause = *(int *)p->data != 0;
				return true;
			}
			break;
		}
		case MPV_EVENT_SHUTDOWN:
			e->type = MO_MORT;
			return true;
		default:
			break;
		}
	}
	return false;
}

const struct moteur moteur_libmpv = {
	.init = lm_init,
	.ouvrir = lm_ouvrir,
	.ouvert = lm_ouvert,
	.fermer = lm_fermer,
	.charger = lm_charger,
	.preparer = lm_preparer,
	.oublier = lm_oublier,
	.passer = lm_passer,
	.pause = lm_pause,
	.aller = lm_aller,
	.vitesse = lm_vitesse,
	.muet = lm_muet,
	.volume = lm_volume,
	.boucle = lm_boucle,
	.position = lm_position,
	.duree = lm_duree,
	.evenement = lm_evenement,
};
