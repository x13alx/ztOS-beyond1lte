// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : lecture des étiquettes d'un fichier audio par libavformat.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * libavformat est déjà là avec le moteur (libmpv) : aucune dépendance de plus,
 * et le balayage reconnaît exactement ce que le moteur sait jouer. Les noms
 * d'étiquettes changent d'un conteneur à l'autre (ID3, commentaires Vorbis,
 * atomes MP4, APE, ASF) ; libavformat en ramène la plupart à des noms communs,
 * la table ci-dessous couvre le reste.
 */
#include "demon.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/dict.h>
#include <libavutil/log.h>

static const char *const cles_titre[] = { "title", NULL };
static const char *const cles_artiste[] = { "artist", "author", NULL };
static const char *const cles_album[] = { "album", "WM/AlbumTitle", NULL };
static const char *const cles_artiste_album[] = { "album_artist", "albumartist", "album artist", "WM/AlbumArtist", NULL };
static const char *const cles_piste[] = { "track", "tracknumber", "WM/TrackNumber", NULL };
static const char *const cles_disque[] = { "disc", "discnumber", "WM/PartOfSet", NULL };
static const char *const cles_date[] = { "date", "year", "originaldate", "TYER", "TDRC", "WM/Year", NULL };
static const char *const cles_genre[] = { "genre", "WM/Genre", NULL };

/* Première étiquette non vide parmi `cles`, cherchée dans le fichier puis dans le flux. */
static const char *etiquette(AVDictionary *fichier, AVDictionary *flux, const char *const *cles)
{
	for (int i = 0; cles[i]; i++) {
		AVDictionary *d[2] = { fichier, flux };
		for (int j = 0; j < 2; j++) {
			AVDictionaryEntry *e = d[j] ? av_dict_get(d[j], cles[i], NULL, 0) : NULL;
			if (e && e->value) {
				const char *v = e->value;
				while (*v == ' ' || *v == '\t')
					v++;
				if (*v)
					return v;
			}
		}
	}
	return NULL;
}

/* Copie en retirant les espaces de fin et les caractères de contrôle. */
static void copier(char *vers, size_t n, const char *de)
{
	size_t o = 0;
	if (!de) {
		vers[0] = 0;
		return;
	}
	for (; *de && o + 1 < n; de++)
		vers[o++] = (unsigned char)*de < 0x20 ? ' ' : *de;
	/* coupé au milieu d'un caractère UTF-8 : retirer ce caractère entamé */
	if (((unsigned char)*de & 0xC0) == 0x80) {
		while (o && ((unsigned char)vers[o - 1] & 0xC0) == 0x80)
			o--;
		if (o)
			o--;
	}
	while (o && vers[o - 1] == ' ')
		o--;
	vers[o] = 0;
}

/* « 3 », « 3/12 », « 03 » : le premier nombre. */
static int premier_nombre(const char *s)
{
	if (!s)
		return 0;
	while (*s && !isdigit((unsigned char)*s))
		s++;
	long v = strtol(s, NULL, 10);
	return v > 0 && v < 100000 ? (int)v : 0;
}

/* « 1997 », « 1997-05-21 », « 21/05/1997 » : la première suite de quatre chiffres plausible. */
static int annee(const char *s)
{
	for (; s && *s; s++) {
		if (!isdigit((unsigned char)s[0]))
			continue;
		int n = 0;
		while (isdigit((unsigned char)s[n]))
			n++;
		if (n == 4) {
			int a = (s[0] - '0') * 1000 + (s[1] - '0') * 100 + (s[2] - '0') * 10 + (s[3] - '0');
			if (a >= 1000 && a <= 2999)
				return a;
		}
		s += n - 1;
	}
	return 0;
}

int mu_etiquettes_lire(const char *chemin, struct mu_etiquettes *e, bool avec_image)
{
	static bool muet;
	AVFormatContext *f = NULL;
	memset(e, 0, sizeof(*e));
	if (!muet) {
		av_log_set_level(AV_LOG_FATAL);	/* les fichiers abîmés ne remplissent pas le journal */
		muet = true;
	}
	if (avformat_open_input(&f, chemin, NULL, NULL) < 0)
		return -1;
	if (avformat_find_stream_info(f, NULL) < 0) {
		avformat_close_input(&f);
		return -1;
	}
	int a = av_find_best_stream(f, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
	if (a < 0) {
		avformat_close_input(&f);
		return -1;
	}
	AVStream *st = f->streams[a];
	AVDictionary *df = f->metadata, *ds = st->metadata;

	copier(e->titre, sizeof(e->titre), etiquette(df, ds, cles_titre));
	copier(e->artiste, sizeof(e->artiste), etiquette(df, ds, cles_artiste));
	copier(e->album, sizeof(e->album), etiquette(df, ds, cles_album));
	copier(e->artiste_album, sizeof(e->artiste_album), etiquette(df, ds, cles_artiste_album));
	copier(e->genre, sizeof(e->genre), etiquette(df, ds, cles_genre));
	e->piste = premier_nombre(etiquette(df, ds, cles_piste));
	e->disque = premier_nombre(etiquette(df, ds, cles_disque));
	e->annee = annee(etiquette(df, ds, cles_date));

	snprintf(e->format, sizeof(e->format), "%s", avcodec_get_name(st->codecpar->codec_id));
	e->frequence = st->codecpar->sample_rate;
	e->canaux = st->codecpar->ch_layout.nb_channels;
	if (f->duration > 0)
		e->duree_ms = f->duration / (AV_TIME_BASE / 1000);
	else if (st->duration > 0)
		e->duree_ms = av_rescale_q(st->duration, st->time_base, (AVRational){ 1, 1000 });
	int64_t debit = st->codecpar->bit_rate > 0 ? st->codecpar->bit_rate : f->bit_rate;
	e->debit = debit > 0 ? (int)(debit / 1000) : 0;

	if (avec_image) {
		for (unsigned i = 0; i < f->nb_streams; i++) {
			AVStream *s = f->streams[i];
			if (!(s->disposition & AV_DISPOSITION_ATTACHED_PIC) || s->attached_pic.size <= 0)
				continue;
			e->image = malloc((size_t)s->attached_pic.size);
			if (e->image) {
				memcpy(e->image, s->attached_pic.data, (size_t)s->attached_pic.size);
				e->taille_image = (size_t)s->attached_pic.size;
			}
			break;
		}
	}
	avformat_close_input(&f);
	return 0;
}

void mu_etiquettes_liberer(struct mu_etiquettes *e)
{
	free(e->image);
	e->image = NULL;
	e->taille_image = 0;
}
