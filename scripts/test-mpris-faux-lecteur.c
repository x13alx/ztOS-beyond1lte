// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * test-mpris-faux-lecteur : un faux lecteur MPRIS sur le bus de session, pour
 * les essais de ztMETRO (correctif 0046), sans son ni réseau.
 *
 *   test-mpris-faux-lecteur JOURNAL [SECONDES]
 *
 * Il prend le nom org.mpris.MediaPlayer2.fauxlecteur, joue « Gymnopédie n° 1 »
 * d'Erik Satie (rien n'est lu : seul l'état change) et répond comme un
 * lecteur : PlaybackStatus, Metadata (xesam:title, xesam:artist, xesam:album),
 * Can*. Chaque méthode reçue (PlayPause, Play, Pause, Next, Previous, Stop)
 * est écrite sur une ligne de JOURNAL, puis l'état change (Next et Previous :
 * l'autre morceau) et PropertiesChanged part, comme d'un vrai lecteur. Il
 * s'arrête après SECONDES (20 par défaut) ou à SIGTERM.
 *
 * GDBus (gio-2.0), comme playerctl : sd-bus ne se connecte pas sous
 * qemu-user, où tournent les essais (racine arm64).
 *
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06
 * (branche interface-05, ztOS 0.5), à la demande de x13alx. Compilé par
 * scripts/test-ztmetro-patches.sh dans la racine arm64.
 */
#include <glib-unix.h>
#include <gio/gio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PATH "/org/mpris/MediaPlayer2"
#define PLAYER "org.mpris.MediaPlayer2.Player"

static const char XML[] =
	"<node>"
	" <interface name='org.mpris.MediaPlayer2'>"
	"  <property name='Identity' type='s' access='read'/>"
	"  <property name='CanQuit' type='b' access='read'/>"
	"  <property name='CanRaise' type='b' access='read'/>"
	"  <property name='HasTrackList' type='b' access='read'/>"
	" </interface>"
	" <interface name='org.mpris.MediaPlayer2.Player'>"
	"  <method name='PlayPause'/><method name='Play'/><method name='Pause'/>"
	"  <method name='Stop'/><method name='Next'/><method name='Previous'/>"
	"  <property name='PlaybackStatus' type='s' access='read'/>"
	"  <property name='Metadata' type='a{sv}' access='read'/>"
	"  <property name='Rate' type='d' access='read'/>"
	"  <property name='Position' type='x' access='read'/>"
	"  <property name='CanGoNext' type='b' access='read'/>"
	"  <property name='CanGoPrevious' type='b' access='read'/>"
	"  <property name='CanPlay' type='b' access='read'/>"
	"  <property name='CanPause' type='b' access='read'/>"
	"  <property name='CanSeek' type='b' access='read'/>"
	"  <property name='CanControl' type='b' access='read'/>"
	" </interface>"
	"</node>";

static const char *const TITRES[][3] = {
	{ "Gymnopédie n° 1", "Erik Satie", "Trois Gymnopédies" },
	{ "Gnossienne n° 1", "Erik Satie", "Gnossiennes" },
};
static int morceau;
static const char *etat = "Playing";
static FILE *journal;
static GMainLoop *boucle;

static GVariant *metadata(void)
{
	GVariantBuilder b;
	const char *artistes[] = { TITRES[morceau][1], NULL };
	char id[64];
	snprintf(id, sizeof(id), "/org/ztos/faux/%d", morceau);
	g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
	g_variant_builder_add(&b, "{sv}", "mpris:trackid", g_variant_new_object_path(id));
	g_variant_builder_add(&b, "{sv}", "xesam:title", g_variant_new_string(TITRES[morceau][0]));
	g_variant_builder_add(&b, "{sv}", "xesam:artist", g_variant_new_strv(artistes, -1));
	g_variant_builder_add(&b, "{sv}", "xesam:album", g_variant_new_string(TITRES[morceau][2]));
	return g_variant_builder_end(&b);
}

static GVariant *propriete(GDBusConnection *c, const char *sender, const char *path,
			   const char *iface, const char *prop, GError **error, gpointer data)
{
	if (!strcmp(prop, "Identity"))
		return g_variant_new_string("Faux lecteur");
	if (!strcmp(prop, "PlaybackStatus"))
		return g_variant_new_string(etat);
	if (!strcmp(prop, "Metadata"))
		return metadata();
	if (!strcmp(prop, "Rate"))
		return g_variant_new_double(1.0);
	if (!strcmp(prop, "Position"))
		return g_variant_new_int64(0);
	/* CanQuit, CanRaise, HasTrackList, CanSeek : non ; le reste : oui */
	return g_variant_new_boolean(strcmp(prop, "CanQuit") && strcmp(prop, "CanRaise") &&
				     strcmp(prop, "HasTrackList") && strcmp(prop, "CanSeek"));
}

static void methode(GDBusConnection *c, const char *sender, const char *path, const char *iface,
		    const char *nom, GVariant *params, GDBusMethodInvocation *inv, gpointer data)
{
	fprintf(journal, "%s\n", nom);
	fflush(journal);
	if (!strcmp(nom, "PlayPause"))
		etat = strcmp(etat, "Playing") ? "Playing" : "Paused";
	else if (!strcmp(nom, "Play"))
		etat = "Playing";
	else if (!strcmp(nom, "Pause"))
		etat = "Paused";
	else if (!strcmp(nom, "Stop"))
		etat = "Stopped";
	else if (!strcmp(nom, "Next") || !strcmp(nom, "Previous"))
		morceau = !morceau;
	g_dbus_method_invocation_return_value(inv, NULL);
	/* PropertiesChanged, comme un vrai lecteur */
	GVariantBuilder b;
	g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
	g_variant_builder_add(&b, "{sv}", "PlaybackStatus", g_variant_new_string(etat));
	g_variant_builder_add(&b, "{sv}", "Metadata", metadata());
	g_dbus_connection_emit_signal(c, NULL, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
				      g_variant_new("(sa{sv}@as)", PLAYER, &b, g_variant_new_strv(NULL, 0)), NULL);
}

static const GDBusInterfaceVTable VTABLE = { methode, propriete, NULL, { 0 } };

static void bus_pris(GDBusConnection *c, const char *nom, gpointer data)
{
	GDBusNodeInfo *info = g_dbus_node_info_new_for_xml(XML, NULL);
	for (int i = 0; info->interfaces[i]; i++)
		g_dbus_connection_register_object(c, PATH, info->interfaces[i], &VTABLE, NULL, NULL, NULL);
}

static void nom_pris(GDBusConnection *c, const char *nom, gpointer data)
{
	fprintf(journal, "pret\n");
	fflush(journal);
}

static void nom_perdu(GDBusConnection *c, const char *nom, gpointer data)
{
	fprintf(stderr, "test-mpris-faux-lecteur : pas de bus de session, ou nom pris\n");
	g_main_loop_quit(boucle);
}

static gboolean arret(gpointer data)
{
	g_main_loop_quit(boucle);
	return G_SOURCE_REMOVE;
}

int main(int argc, char **argv)
{
	if (argc < 2 || !(journal = fopen(argv[1], "a"))) {
		fprintf(stderr, "test-mpris-faux-lecteur JOURNAL [SECONDES]\n");
		return 2;
	}
	boucle = g_main_loop_new(NULL, FALSE);
	g_bus_own_name(G_BUS_TYPE_SESSION, "org.mpris.MediaPlayer2.fauxlecteur", G_BUS_NAME_OWNER_FLAGS_NONE,
		       bus_pris, nom_pris, nom_perdu, NULL, NULL);
	g_timeout_add_seconds(argc > 2 ? atoi(argv[2]) : 20, arret, NULL);
	g_unix_signal_add(SIGTERM, arret, NULL);
	g_main_loop_run(boucle);
	return 0;
}
