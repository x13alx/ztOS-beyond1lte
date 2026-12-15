// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : MPRIS, publié par le démon de lecture en sd-bus (sans GLib).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14. Étude : etude-06-musique.md § 3.9.
 * Spécification : https://specifications.freedesktop.org/mpris/latest/
 *
 * Nom : org.mpris.MediaPlayer2.ztmusique. C'est par lui que la carte du centre
 * de notifications, la bannière du volume, la rangée de l'écran verrouillé, la
 * tuile et les touches d'un casque Bluetooth (relais mpris-proxy de BlueZ)
 * voient et commandent la lecture, sans rien de propre à Musique dans le shell.
 *
 * Sobriété : un PropertiesChanged par changement réel (morceau, état, aléatoire,
 * répétition, vitesse, volume). La position n'est jamais annoncée : elle se lit
 * à la demande, et un saut donne un seul signal Seeked.
 */
#include "demon.h"

#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include <systemd/sd-bus.h>

#define NOM "org.mpris.MediaPlayer2.ztmusique"
#define CHEMIN "/org/mpris/MediaPlayer2"
#define RACINE "org.mpris.MediaPlayer2"
#define LECTEUR "org.mpris.MediaPlayer2.Player"
#define SANS_MORCEAU "/org/mpris/MediaPlayer2/TrackList/NoTrack"

static sd_bus *bus;

#define ARGS_PROP sd_bus *b, const char *chemin, const char *interface, const char *nom, \
		  sd_bus_message *m, void *donnee, sd_bus_error *erreur
#define INUTILES (void)b; (void)chemin; (void)interface; (void)nom; (void)donnee; (void)erreur

/* ------------------------------------------------------------------- racine */

static int p_vrai(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "b", 1);
}

static int p_faux(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "b", 0);
}

static int p_identite(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "s", "Musique");
}

static int p_bureau(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "s", "ztmusique");
}

static int p_schemas(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "as", 1, "file");
}

static int p_types(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "as", 12, "audio/mpeg", "audio/mp4", "audio/aac", "audio/flac",
				     "audio/ogg", "audio/opus", "audio/x-wav", "audio/x-aiff",
				     "audio/x-ms-wma", "audio/x-ape", "audio/x-wavpack", "audio/x-musepack");
}

/* Raise : ouvre l'interface. Double fork : le démon n'a pas d'enfant à attendre. */
static int m_ouvrir_appli(sd_bus_message *m, void *donnee, sd_bus_error *erreur)
{
	(void)donnee; (void)erreur;
	pid_t p = fork();
	if (!p) {
		if (!fork()) {
			setsid();
			execlp("ztmusique", "ztmusique", (char *)NULL);
		}
		_exit(0);
	}
	if (p > 0) {
		int etat;
		while (waitpid(p, &etat, 0) < 0 && errno == EINTR) { }
	}
	return sd_bus_reply_method_return(m, NULL);
}

static int m_quitter(sd_bus_message *m, void *donnee, sd_bus_error *erreur)
{
	(void)donnee; (void)erreur;
	raise(SIGTERM);
	return sd_bus_reply_method_return(m, NULL);
}

/* ------------------------------------------------------------------ lecteur */

#define M_SIMPLE(fonction, action) \
	static int fonction(sd_bus_message *m, void *donnee, sd_bus_error *erreur) \
	{ \
		(void)donnee; (void)erreur; \
		action; \
		return sd_bus_reply_method_return(m, NULL); \
	}
M_SIMPLE(m_suivant, lec_suivant())
M_SIMPLE(m_precedent, lec_precedent())
M_SIMPLE(m_pause, lec_pause(true))
M_SIMPLE(m_bascule, lec_bascule())
M_SIMPLE(m_arret, lec_arret())
M_SIMPLE(m_lecture, lec_reprendre())

static void identifiant(char *sortie, size_t n)
{
	struct entree *e = file_courante();
	if (!e)
		snprintf(sortie, n, "%s", SANS_MORCEAU);
	else if (e->morceau_id)
		snprintf(sortie, n, "/org/ztos/musique/morceau/%lld", (long long)e->morceau_id);
	else
		snprintf(sortie, n, "/org/ztos/musique/fichier/%d", file_rang());
}

static int m_saut(sd_bus_message *m, void *donnee, sd_bus_error *erreur)
{
	(void)donnee; (void)erreur;
	int64_t us = 0;
	if (sd_bus_message_read(m, "x", &us) >= 0)
		lec_aller(us / 1000, true);
	return sd_bus_reply_method_return(m, NULL);
}

static int m_position(sd_bus_message *m, void *donnee, sd_bus_error *erreur)
{
	(void)donnee; (void)erreur;
	const char *id = "";
	char courant[96];
	int64_t us = 0;
	identifiant(courant, sizeof(courant));
	/* La spécification : ignorer si le morceau n'est plus le même, ou hors du morceau. */
	if (sd_bus_message_read(m, "ox", &id, &us) >= 0 && !strcmp(id, courant) && us >= 0
	    && (lec.duree_ms <= 0 || us / 1000 <= lec.duree_ms))
		lec_aller(us / 1000, false);
	return sd_bus_reply_method_return(m, NULL);
}

/* « file:///chemin%20avec%20espaces » vers un chemin ; faux si ce n'est pas un fichier local. */
static bool chemin_de_uri(const char *uri, char *sortie, size_t n)
{
	size_t o = 0;
	if (!strncmp(uri, "file://", 7))
		uri += 7;
	if (uri[0] != '/')
		return false;
	for (; *uri && o + 1 < n; uri++) {
		unsigned v;
		if (uri[0] == '%' && sscanf(uri + 1, "%2x", &v) == 1 && uri[1] && uri[2]) {
			sortie[o++] = (char)v;
			uri += 2;
		} else {
			sortie[o++] = *uri;
		}
	}
	sortie[o] = 0;
	return true;
}

static int m_ouvrir(sd_bus_message *m, void *donnee, sd_bus_error *erreur)
{
	(void)donnee; (void)erreur;
	const char *uri = "";
	char chemin[1100];
	struct entree *e;
	if (sd_bus_message_read(m, "s", &uri) >= 0 && chemin_de_uri(uri, chemin, sizeof(chemin))
	    && file_chemin(base, chemin, &e) > 0) {
		file_remplacer(e, 1, 0, "fichier");
		if (!base_lecture_seule)
			file_ecrire(base);
		annoncer_file();
		lec_jouer();
	}
	return sd_bus_reply_method_return(m, NULL);
}

static int p_etat(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "s", lec.etat == ET_ARRET ? "Stopped"
					     : lec.etat == ET_PAUSE ? "Paused" : "Playing");
}

static int p_boucle(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "s", lec.repetition == REP_UN ? "Track"
					     : lec.repetition == REP_TOUT ? "Playlist" : "None");
}

static int p_boucle_ecrire(ARGS_PROP)
{
	INUTILES;
	const char *s = "";
	if (sd_bus_message_read(m, "s", &s) >= 0)
		lec_repetition(!strcmp(s, "Track") ? REP_UN : !strcmp(s, "Playlist") ? REP_TOUT : REP_NON);
	return 1;
}

static int p_aleatoire(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "b", file.aleatoire);
}

static int p_aleatoire_ecrire(ARGS_PROP)
{
	INUTILES;
	int actif = 0;
	if (sd_bus_message_read(m, "b", &actif) >= 0)
		lec_aleatoire(actif != 0);
	return 1;
}

static int p_volume(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "d", lec.volume / 100.0);
}

static int p_volume_ecrire(ARGS_PROP)
{
	INUTILES;
	double v = 1;
	if (sd_bus_message_read(m, "d", &v) >= 0)
		lec_volume(v * 100);
	return 1;
}

static int p_pos(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "x", (int64_t)lec_position() * 1000);
}

/* Rate : 1, 2 ou 4. Le recul (vitesses négatives du socket) n'existe pas en MPRIS : il se lit 1. */
static int p_vitesse(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "d", lec.vitesse > 0 ? (double)lec.vitesse : 1.0);
}

static int p_vitesse_ecrire(ARGS_PROP)
{
	INUTILES;
	double v = 1;
	if (sd_bus_message_read(m, "d", &v) >= 0)
		lec_vitesse(v >= 3 ? 4 : v >= 1.5 ? 2 : 1);
	return 1;
}

static int p_vitesse_min(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "d", 1.0);
}

static int p_vitesse_max(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "d", 4.0);
}

static int p_a_morceau(ARGS_PROP)
{
	INUTILES;
	return sd_bus_message_append(m, "b", file.n > 0);
}

static void champ_s(sd_bus_message *m, const char *cle, const char *valeur)
{
	if (!valeur || !*valeur)
		return;
	sd_bus_message_open_container(m, 'e', "sv");
	sd_bus_message_append(m, "s", cle);
	sd_bus_message_append(m, "v", "s", valeur);
	sd_bus_message_close_container(m);
}

static void champ_as(sd_bus_message *m, const char *cle, const char *valeur)
{
	if (!valeur || !*valeur)
		return;
	sd_bus_message_open_container(m, 'e', "sv");
	sd_bus_message_append(m, "s", cle);
	sd_bus_message_open_container(m, 'v', "as");
	sd_bus_message_append(m, "as", 1, valeur);
	sd_bus_message_close_container(m);
	sd_bus_message_close_container(m);
}

/* Chemin vers « file://… », les octets hors du jeu sûr écrits en %XX. */
static void uri_de_chemin(char *sortie, size_t n, const char *chemin)
{
	size_t o = (size_t)snprintf(sortie, n, "file://");
	for (const unsigned char *p = (const unsigned char *)chemin; *p && o + 4 < n; p++) {
		if ((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9')
		    || strchr("/-_.~", *p))
			sortie[o++] = (char)*p;
		else
			o += (size_t)snprintf(sortie + o, n - o, "%%%02X", *p);
	}
	sortie[o] = 0;
}

static int p_fiche(ARGS_PROP)
{
	INUTILES;
	struct entree *e = file_courante();
	char id[96], uri[3400];
	sqlite3_stmt *s = NULL;
	identifiant(id, sizeof(id));
	sd_bus_message_open_container(m, 'a', "{sv}");
	sd_bus_message_open_container(m, 'e', "sv");
	sd_bus_message_append(m, "s", "mpris:trackid");
	sd_bus_message_append(m, "v", "o", id);
	sd_bus_message_close_container(m);
	if (!e)
		return sd_bus_message_close_container(m);

	uri_de_chemin(uri, sizeof(uri), e->chemin);
	champ_s(m, "xesam:url", uri);
	if (lec.duree_ms > 0) {
		sd_bus_message_open_container(m, 'e', "sv");
		sd_bus_message_append(m, "s", "mpris:length");
		sd_bus_message_append(m, "v", "x", (int64_t)lec.duree_ms * 1000);
		sd_bus_message_close_container(m);
	}
	if (e->morceau_id
	    && sqlite3_prepare_v2(base, "SELECT m.titre, a.nom, al.titre, aa.nom, m.piste, al.pochette"
					" FROM morceau m JOIN artiste a ON a.id = m.artiste_id"
					" LEFT JOIN album al ON al.id = m.album_id"
					" LEFT JOIN artiste aa ON aa.id = al.artiste_id WHERE m.id = ?",
				  -1, &s, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(s, 1, e->morceau_id);
		if (sqlite3_step(s) == SQLITE_ROW) {
			champ_s(m, "xesam:title", (const char *)sqlite3_column_text(s, 0));
			champ_as(m, "xesam:artist", (const char *)sqlite3_column_text(s, 1));
			champ_s(m, "xesam:album", (const char *)sqlite3_column_text(s, 2));
			champ_as(m, "xesam:albumArtist", (const char *)sqlite3_column_text(s, 3));
			if (sqlite3_column_int(s, 4) > 0) {
				sd_bus_message_open_container(m, 'e', "sv");
				sd_bus_message_append(m, "s", "xesam:trackNumber");
				sd_bus_message_append(m, "v", "i", sqlite3_column_int(s, 4));
				sd_bus_message_close_container(m);
			}
			const char *pochette = (const char *)sqlite3_column_text(s, 5);
			if (pochette && *pochette && mu_dossier_pochettes()) {
				char fichier[1100];
				snprintf(fichier, sizeof(fichier), "%s/%s", mu_dossier_pochettes(), pochette);
				uri_de_chemin(uri, sizeof(uri), fichier);
				champ_s(m, "mpris:artUrl", uri);
			}
		}
		sqlite3_finalize(s);
	} else {
		champ_s(m, "xesam:title", e->titre);	/* fichier hors bibliothèque */
	}
	return sd_bus_message_close_container(m);
}

static const sd_bus_vtable table_racine[] = {
	SD_BUS_VTABLE_START(0),
	SD_BUS_METHOD("Raise", "", "", m_ouvrir_appli, 0),
	SD_BUS_METHOD("Quit", "", "", m_quitter, 0),
	SD_BUS_PROPERTY("CanQuit", "b", p_vrai, 0, 0),
	SD_BUS_PROPERTY("CanRaise", "b", p_vrai, 0, 0),
	SD_BUS_PROPERTY("HasTrackList", "b", p_faux, 0, 0),
	SD_BUS_PROPERTY("Identity", "s", p_identite, 0, 0),
	SD_BUS_PROPERTY("DesktopEntry", "s", p_bureau, 0, 0),
	SD_BUS_PROPERTY("SupportedUriSchemes", "as", p_schemas, 0, 0),
	SD_BUS_PROPERTY("SupportedMimeTypes", "as", p_types, 0, 0),
	SD_BUS_VTABLE_END,
};

static const sd_bus_vtable table_lecteur[] = {
	SD_BUS_VTABLE_START(0),
	SD_BUS_METHOD("Next", "", "", m_suivant, 0),
	SD_BUS_METHOD("Previous", "", "", m_precedent, 0),
	SD_BUS_METHOD("Pause", "", "", m_pause, 0),
	SD_BUS_METHOD("PlayPause", "", "", m_bascule, 0),
	SD_BUS_METHOD("Stop", "", "", m_arret, 0),
	SD_BUS_METHOD("Play", "", "", m_lecture, 0),
	SD_BUS_METHOD("Seek", "x", "", m_saut, 0),
	SD_BUS_METHOD("SetPosition", "ox", "", m_position, 0),
	SD_BUS_METHOD("OpenUri", "s", "", m_ouvrir, 0),
	SD_BUS_SIGNAL("Seeked", "x", 0),
	SD_BUS_PROPERTY("PlaybackStatus", "s", p_etat, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
	SD_BUS_WRITABLE_PROPERTY("LoopStatus", "s", p_boucle, p_boucle_ecrire, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
	SD_BUS_WRITABLE_PROPERTY("Rate", "d", p_vitesse, p_vitesse_ecrire, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
	SD_BUS_WRITABLE_PROPERTY("Shuffle", "b", p_aleatoire, p_aleatoire_ecrire, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
	SD_BUS_PROPERTY("Metadata", "a{sv}", p_fiche, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
	SD_BUS_WRITABLE_PROPERTY("Volume", "d", p_volume, p_volume_ecrire, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
	SD_BUS_PROPERTY("Position", "x", p_pos, 0, 0),
	SD_BUS_PROPERTY("MinimumRate", "d", p_vitesse_min, 0, 0),
	SD_BUS_PROPERTY("MaximumRate", "d", p_vitesse_max, 0, 0),
	SD_BUS_PROPERTY("CanGoNext", "b", p_a_morceau, 0, 0),
	SD_BUS_PROPERTY("CanGoPrevious", "b", p_a_morceau, 0, 0),
	SD_BUS_PROPERTY("CanPlay", "b", p_a_morceau, 0, 0),
	SD_BUS_PROPERTY("CanPause", "b", p_a_morceau, 0, 0),
	SD_BUS_PROPERTY("CanSeek", "b", p_a_morceau, 0, 0),
	SD_BUS_PROPERTY("CanControl", "b", p_vrai, 0, 0),
	SD_BUS_VTABLE_END,
};

int mpris_ouvrir(void)
{
	if (sd_bus_open_user(&bus) < 0) {
		bus = NULL;
		fprintf(stderr, "zmusiqued : pas de bus de session, MPRIS absent\n");
		return -1;
	}
	if (sd_bus_add_object_vtable(bus, NULL, CHEMIN, RACINE, table_racine, NULL) < 0
	    || sd_bus_add_object_vtable(bus, NULL, CHEMIN, LECTEUR, table_lecteur, NULL) < 0
	    || sd_bus_request_name(bus, NOM, 0) < 0) {
		fprintf(stderr, "zmusiqued : le nom %s n'a pas pu être pris, MPRIS absent\n", NOM);
		sd_bus_unref(bus);
		bus = NULL;
		return -1;
	}
	return sd_bus_get_fd(bus);
}

int mpris_evenements(void)
{
	int e = bus ? sd_bus_get_events(bus) : 0;
	return e < 0 ? 0 : e;
}

void mpris_traiter(void)
{
	if (!bus)
		return;
	while (sd_bus_process(bus, NULL) > 0) { }
	sd_bus_flush(bus);
}

void mpris_change(const char *propriete)
{
	if (bus)
		sd_bus_emit_properties_changed(bus, CHEMIN, LECTEUR, propriete, NULL);
}

void mpris_saut(void)
{
	if (bus)
		sd_bus_emit_signal(bus, CHEMIN, LECTEUR, "Seeked", "x", (int64_t)lec_position() * 1000);
}

void mpris_fermer(void)
{
	if (!bus)
		return;
	sd_bus_release_name(bus, NOM);
	sd_bus_flush(bus);
	sd_bus_unref(bus);
	bus = NULL;
}
