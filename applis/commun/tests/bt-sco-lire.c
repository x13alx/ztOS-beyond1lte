/*
 * bt-sco-lire : lit, sans rien écrire, la voie du son des appels (SCO) de la
 * puce Bluetooth BCM4375 du Galaxy S10 (ztOS 0.6, shell 16, lot 6 ;
 * docs/versions/06-s16-hfp.md).
 *
 * Envoie la commande fabricant de LECTURE 0xfc1d (Read_SCO_PCM_Int_Param),
 * celle que hci_bcm du 7.3.7 envoie déjà avant d'écrire (hci_bcm.c
 * l.628-636, btbcm.c l.165-191), et affiche les cinq octets rendus :
 * routage (0 PCM, 1 HCI, 2 codec, 3 I2S), débit de l'interface, type de
 * trame, mode de synchronisation, mode d'horloge (brcm,bluetooth.yaml
 * l.93-103). Aucune commande d'écriture n'est envoyée.
 *
 *   bt-sco-lire [hciN]      root (CAP_NET_RAW) ; hci0 par défaut
 *   bt-sco-lire --essai     décodage contre des réponses inventées (banc)
 *
 * Sortie : une ligne « sco routage=N (nom) debit=N trame=N synchro=N
 * horloge=N », ou « sco erreur : … ». Code 0 si lu.
 *
 * Notre code, écrit pour ztOS beyond1lte, 2026-12-14. Pas d'en-têtes de
 * BlueZ : les constantes du noyau sont redites ici (include/net/bluetooth/
 * hci_sock.h et hci.h du 7.3.7).
 */
#include <errno.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#ifndef AF_BLUETOOTH
#define AF_BLUETOOTH 31
#endif
#define BTPROTO_HCI       1
#define SOL_HCI           0
#define HCI_FILTER        2
#define HCI_CHANNEL_RAW   0
#define HCI_COMMAND_PKT   0x01
#define HCI_EVENT_PKT     0x04
#define EV_CMD_COMPLETE   0x0e
#define EV_CMD_STATUS     0x0f
#define OP_LIRE_SCO       0xfc1d

struct sockaddr_hci {
	sa_family_t hci_family;
	unsigned short hci_dev;
	unsigned short hci_channel;
};

struct hci_filter {
	uint32_t type_mask;
	uint32_t event_mask[2];
	uint16_t opcode;
};

struct sco {
	uint8_t routage, debit, trame, synchro, horloge;
};

static const char *nom_routage(uint8_t r)
{
	switch (r) {
	case 0: return "PCM";
	case 1: return "HCI";
	case 2: return "codec";
	case 3: return "I2S";
	default: return "?";
	}
}

/*
 * Décode un paquet d'événement (premier octet 0x04). Rend 1 si c'est la
 * réponse à 0xfc1d et qu'elle est bonne (*s rempli), 0 si le paquet est
 * autre chose (à ignorer), -1 avec *err si c'est notre réponse mais en
 * échec. Forme : 04 0e len ncmd op_lo op_hi status p0..p4 (len = 9).
 */
static int decoder(const uint8_t *p, size_t n, struct sco *s, const char **err)
{
	if (n < 3 || p[0] != HCI_EVENT_PKT)
		return 0;
	if (p[1] == EV_CMD_STATUS && n >= 7 && p[3 + 2] == (OP_LIRE_SCO & 0xff) &&
	    p[3 + 3] == (OP_LIRE_SCO >> 8)) {
		if (p[3] == 0)
			return 0;	/* « en cours » : la réponse suit */
		*err = "commande refusee (Command Status)";
		return -1;
	}
	if (p[1] != EV_CMD_COMPLETE || n < 7 || p[4] != (OP_LIRE_SCO & 0xff) ||
	    p[5] != (OP_LIRE_SCO >> 8))
		return 0;
	if (p[2] != 9 || n < 12) {
		*err = "longueur inattendue";
		return -1;
	}
	if (p[6]) {
		*err = "statut d'erreur de la puce";
		return -1;
	}
	s->routage = p[7];
	s->debit = p[8];
	s->trame = p[9];
	s->synchro = p[10];
	s->horloge = p[11];
	return 1;
}

static void dire(const struct sco *s)
{
	printf("sco routage=%u (%s) debit=%u trame=%u synchro=%u horloge=%u\n",
	       s->routage, nom_routage(s->routage), s->debit, s->trame,
	       s->synchro, s->horloge);
}

static int essai(void)
{
	static const uint8_t bon[] = { 4, 0x0e, 9, 1, 0x1d, 0xfc, 0, 1, 2, 0, 1, 1 };
	static const uint8_t pcm[] = { 4, 0x0e, 9, 1, 0x1d, 0xfc, 0, 0, 4, 0, 0, 0 };
	static const uint8_t refus[] = { 4, 0x0e, 9, 1, 0x1d, 0xfc, 0x01, 0, 0, 0, 0, 0 };
	static const uint8_t court[] = { 4, 0x0e, 4, 1, 0x1d, 0xfc, 0 };
	static const uint8_t autre[] = { 4, 0x0e, 4, 1, 0x03, 0x0c, 0 };
	static const uint8_t statut[] = { 4, 0x0f, 4, 0x0c, 1, 0x1d, 0xfc };
	static const uint8_t encours[] = { 4, 0x0f, 4, 0, 1, 0x1d, 0xfc };
	static const uint8_t acl[] = { 2, 0, 0, 0, 0 };
	struct sco s;
	const char *e = NULL;
	int ko = 0, ok = 0;

#define CAS(cond, texte) do { if (cond) { ok++; printf("OK  %s\n", texte); } \
		else { ko++; printf("KO  %s\n", texte); } } while (0)
	memset(&s, 0xff, sizeof(s));
	CAS(decoder(bon, sizeof(bon), &s, &e) == 1 && s.routage == 1 &&
	    s.debit == 2 && s.trame == 0 && s.synchro == 1 && s.horloge == 1,
	    "reponse HCI 01 02 00 01 01 lue");
	CAS(decoder(pcm, sizeof(pcm), &s, &e) == 1 && s.routage == 0 && s.debit == 4,
	    "reponse PCM lue");
	CAS(!strcmp(nom_routage(0), "PCM") && !strcmp(nom_routage(1), "HCI") &&
	    !strcmp(nom_routage(3), "I2S") && !strcmp(nom_routage(9), "?"),
	    "noms des routages");
	CAS(decoder(refus, sizeof(refus), &s, &e) == -1 && e && strstr(e, "statut"),
	    "statut d'erreur rendu");
	CAS(decoder(court, sizeof(court), &s, &e) == -1 && strstr(e, "longueur"),
	    "longueur fausse rendue");
	CAS(decoder(autre, sizeof(autre), &s, &e) == 0, "reponse a une autre commande ignoree");
	CAS(decoder(statut, sizeof(statut), &s, &e) == -1 && strstr(e, "refusee"),
	    "Command Status en echec rendu");
	CAS(decoder(encours, sizeof(encours), &s, &e) == 0, "Command Status en cours ignore");
	CAS(decoder(acl, sizeof(acl), &s, &e) == 0, "paquet non evenement ignore");
	CAS(decoder(bon, 2, &s, &e) == 0, "paquet tronque ignore");
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}

int main(int argc, char **argv)
{
	const char *nom = argc > 1 ? argv[1] : "hci0";
	struct sockaddr_hci a = { .hci_family = AF_BLUETOOTH, .hci_channel = HCI_CHANNEL_RAW };
	struct hci_filter f = { .type_mask = 1u << HCI_EVENT_PKT,
				.event_mask = { (1u << EV_CMD_COMPLETE) | (1u << EV_CMD_STATUS), 0 },
				.opcode = 0 };
	const uint8_t cmd[] = { HCI_COMMAND_PKT, OP_LIRE_SCO & 0xff, OP_LIRE_SCO >> 8, 0 };
	uint8_t buf[260];
	struct sco s;
	const char *e = NULL;
	int fd, i;

	if (!strcmp(nom, "--essai"))
		return essai();
	if (strncmp(nom, "hci", 3) || !nom[3]) {
		fprintf(stderr, "usage : bt-sco-lire [hciN] | --essai\n");
		return 2;
	}
	a.hci_dev = (unsigned short)atoi(nom + 3);
	fd = socket(AF_BLUETOOTH, SOCK_RAW | SOCK_CLOEXEC, BTPROTO_HCI);
	if (fd < 0 || bind(fd, (struct sockaddr *)&a, sizeof(a)) < 0 ||
	    setsockopt(fd, SOL_HCI, HCI_FILTER, &f, sizeof(f)) < 0) {
		printf("sco erreur : prise HCI (%s)\n", strerror(errno));
		return 1;
	}
	if (write(fd, cmd, sizeof(cmd)) != (ssize_t)sizeof(cmd)) {
		if (errno == ENETDOWN)
			printf("sco erreur : adaptateur eteint (allumer le Bluetooth, puis relire)\n");
		else
			printf("sco erreur : envoi (%s)\n", strerror(errno));
		return 1;
	}
	for (i = 0; i < 20; i++) {	/* au plus 2 s */
		struct pollfd p = { .fd = fd, .events = POLLIN };
		ssize_t n;
		int r;

		if (poll(&p, 1, 100) <= 0)
			continue;
		n = read(fd, buf, sizeof(buf));
		if (n <= 0)
			break;
		r = decoder(buf, (size_t)n, &s, &e);
		if (r > 0) {
			dire(&s);
			close(fd);
			return 0;
		}
		if (r < 0) {
			printf("sco erreur : %s\n", e);
			close(fd);
			return 1;
		}
	}
	printf("sco erreur : pas de reponse en 2 s\n");
	close(fd);
	return 1;
}
