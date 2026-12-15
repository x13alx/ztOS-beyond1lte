// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : pochettes. Une image (incluse dans un morceau, ou cover.jpg
 * du dossier) est réduite une fois et gardée en JPEG dans le cache, nommée par
 * l'empreinte de son contenu d'origine : deux albums qui portent la même image
 * partagent un fichier, et un second balayage ne redécode rien.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Décodage, réduction et encodage par les bibliothèques de ffmpeg, déjà liées
 * pour les étiquettes : le démon ne charge ni GLib ni gdk-pixbuf.
 */
#include "demon.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <libavcodec/avcodec.h>
#include <libavutil/frame.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>

#define POCHETTE_MAX (24u << 20)	/* une image incluse de plus de 24 Mo est ignorée */

static enum AVCodecID type_image(const uint8_t *o, size_t n)
{
	if (n > 8 && !memcmp(o, "\x89PNG\r\n\x1a\n", 8))
		return AV_CODEC_ID_PNG;
	if (n > 3 && o[0] == 0xFF && o[1] == 0xD8 && o[2] == 0xFF)
		return AV_CODEC_ID_MJPEG;
	return AV_CODEC_ID_NONE;
}

static AVFrame *decoder(const uint8_t *octets, size_t n, enum AVCodecID id)
{
	const AVCodec *codec = avcodec_find_decoder(id);
	AVCodecContext *c = codec ? avcodec_alloc_context3(codec) : NULL;
	AVPacket *p = av_packet_alloc();
	AVFrame *image = av_frame_alloc();
	bool bon = false;
	if (c && p && image && avcodec_open2(c, codec, NULL) >= 0 && av_new_packet(p, (int)n) >= 0) {
		memcpy(p->data, octets, n);
		if (avcodec_send_packet(c, p) >= 0) {
			avcodec_send_packet(c, NULL);
			bon = avcodec_receive_frame(c, image) >= 0 && image->width > 0 && image->height > 0;
		}
	}
	av_packet_free(&p);
	avcodec_free_context(&c);
	if (!bon)
		av_frame_free(&image);
	return image;
}

static AVFrame *reduire(const AVFrame *source, int cote)
{
	int l = source->width, h = source->height;
	if (l > cote || h > cote) {
		if (l >= h) {
			h = (int)((int64_t)h * cote / l);
			l = cote;
		} else {
			l = (int)((int64_t)l * cote / h);
			h = cote;
		}
	}
	l = l < 2 ? 2 : l & ~1;		/* 4:2:0 : dimensions paires */
	h = h < 2 ? 2 : h & ~1;
	AVFrame *but = av_frame_alloc();
	if (!but)
		return NULL;
	but->format = AV_PIX_FMT_YUVJ420P;
	but->width = l;
	but->height = h;
	struct SwsContext *sws = NULL;
	if (av_frame_get_buffer(but, 0) >= 0)
		sws = sws_getContext(source->width, source->height, source->format, l, h,
				     AV_PIX_FMT_YUVJ420P, SWS_BICUBIC, NULL, NULL, NULL);
	if (!sws) {
		av_frame_free(&but);
		return NULL;
	}
	sws_scale(sws, (const uint8_t *const *)source->data, source->linesize, 0, source->height,
		  but->data, but->linesize);
	sws_freeContext(sws);
	return but;
}

static AVPacket *encoder(AVFrame *image)
{
	const AVCodec *codec = avcodec_find_encoder(AV_CODEC_ID_MJPEG);
	AVCodecContext *c = codec ? avcodec_alloc_context3(codec) : NULL;
	AVPacket *p = av_packet_alloc();
	bool bon = false;
	if (c && p) {
		c->width = image->width;
		c->height = image->height;
		c->pix_fmt = AV_PIX_FMT_YUVJ420P;
		c->color_range = AVCOL_RANGE_JPEG;
		c->time_base = (AVRational){ 1, 25 };
		c->flags |= AV_CODEC_FLAG_QSCALE;
		c->global_quality = FF_QP2LAMBDA * 3;	/* environ 90 % : pas d'artefact visible à 480 px */
		image->quality = c->global_quality;
		image->pts = 0;
		if (avcodec_open2(c, codec, NULL) >= 0 && avcodec_send_frame(c, image) >= 0) {
			avcodec_send_frame(c, NULL);
			bon = avcodec_receive_packet(c, p) >= 0 && p->size > 0;
		}
	}
	avcodec_free_context(&c);
	if (!bon)
		av_packet_free(&p);
	return p;
}

/* Écrit dans un fichier voisin puis renomme : jamais de pochette à moitié écrite. */
static int ecrire(const char *chemin, const uint8_t *octets, size_t n)
{
	char tmp[1100];
	snprintf(tmp, sizeof(tmp), "%s.%d.tmp", chemin, (int)getpid());
	int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
	if (fd < 0)
		return -1;
	size_t fait = 0;
	while (fait < n) {
		ssize_t w = write(fd, octets + fait, n - fait);
		if (w <= 0)
			break;
		fait += (size_t)w;
	}
	close(fd);
	if (fait != n || rename(tmp, chemin)) {
		unlink(tmp);
		return -1;
	}
	return 0;
}

int mu_pochette_ecrire(const uint8_t *octets, size_t n, int cote, char *nom, size_t taille_nom)
{
	char chemin[1024];
	enum AVCodecID id = type_image(octets, n);
	if (id == AV_CODEC_ID_NONE || n > POCHETTE_MAX)
		return -1;
	const char *dossier = mu_dossier_pochettes();
	if (!dossier)
		return -1;
	snprintf(nom, taille_nom, "%016llx.jpg", (unsigned long long)mu_fnv1a(octets, n));
	snprintf(chemin, sizeof(chemin), "%s/%s", dossier, nom);
	if (!access(chemin, R_OK))
		return 0;

	int r = -1;
	AVFrame *source = decoder(octets, n, id);
	if (!source)
		return -1;
	if (id == AV_CODEC_ID_MJPEG && source->width <= cote && source->height <= cote) {
		r = ecrire(chemin, octets, n);	/* déjà un JPEG assez petit : gardé tel quel */
	} else {
		AVFrame *petit = reduire(source, cote);
		AVPacket *jpeg = petit ? encoder(petit) : NULL;
		if (jpeg)
			r = ecrire(chemin, jpeg->data, (size_t)jpeg->size);
		av_packet_free(&jpeg);
		av_frame_free(&petit);
	}
	av_frame_free(&source);
	return r;
}

int mu_pochette_depuis_fichier(const char *chemin, int cote, char *nom, size_t taille_nom)
{
	struct stat st;
	int fd = open(chemin, O_RDONLY | O_CLOEXEC), r = -1;
	if (fd < 0)
		return -1;
	if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size > 0 && (uint64_t)st.st_size <= POCHETTE_MAX) {
		uint8_t *o = malloc((size_t)st.st_size);
		if (o && read(fd, o, (size_t)st.st_size) == st.st_size)
			r = mu_pochette_ecrire(o, (size_t)st.st_size, cote, nom, taille_nom);
		free(o);
	}
	close(fd);
	return r;
}
