// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : « ouvrir avec… » (zc-applis). Faux dossiers
 * XDG dans un dossier temporaire : .desktop personnels et du système, un
 * sous-dossier, une appli cachée, un joker « image/* » ; mimeapps.list à
 * trois niveaux (ajout, retrait, défaut) ; choix retenu ; découpage d'Exec ;
 * un vrai lancement.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14
 * (shell 22).
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "zc-applis.h"

static int ok, ko;
static char base[512];

static void verifie(int vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	if (vrai) ok++; else ko++;
}

static void ecrit(const char *rel, const char *texte) {
	char c[1024], d[1024];
	snprintf(c, sizeof(c), "%s/%s", base, rel);
	snprintf(d, sizeof(d), "mkdir -p '%s'", c);
	*strrchr(d, '/') = 0;
	strcat(d, "'");
	if (system(d) != 0) return;
	FILE *f = fopen(c, "w");
	if (f) { fputs(texte, f); fclose(f); }
}

static int rang(const struct zc_appli *l, int n, const char *id) {
	for (int i = 0; i < n; i++)
		if (!strcmp(l[i].id, id)) return i;
	return -1;
}

static const char *exec1(const char *exec, const char *chemin, char *sortie, size_t n) {
	char *argv[16], tampon[1024];
	int k = zc_exec_argv(exec, chemin, "ico", "Nom", argv, 16, tampon, sizeof(tampon));
	if (k < 0) return snprintf(sortie, n, "INVALIDE"), sortie;
	sortie[0] = 0;
	for (int i = 0; i < k; i++) {
		strncat(sortie, i ? "|" : "", n - strlen(sortie) - 1);
		strncat(sortie, argv[i], n - strlen(sortie) - 1);
	}
	return sortie;
}

int main(void) {
	snprintf(base, sizeof(base), "%s/applis-XXXXXX", getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
	if (!mkdtemp(base)) return 2;
	char v[1024];
	snprintf(v, sizeof(v), "%s/maison", base);
	setenv("HOME", v, 1);
	snprintf(v, sizeof(v), "%s/maison/.local/share", base);
	setenv("XDG_DATA_HOME", v, 1);
	snprintf(v, sizeof(v), "%s/maison/.config", base);
	setenv("XDG_CONFIG_HOME", v, 1);
	snprintf(v, sizeof(v), "%s/usr/local/share:%s/usr/share", base, base);
	setenv("XDG_DATA_DIRS", v, 1);
	snprintf(v, sizeof(v), "%s/etc/xdg", base);
	setenv("XDG_CONFIG_DIRS", v, 1);
	setenv("XDG_CURRENT_DESKTOP", "ztMETRO", 1);
	ecrit("maison/.config/ztmetro/config", "language = fr\n");

	ecrit("usr/share/applications/org.gnome.TextEditor.desktop",
		"[Desktop Entry]\nType=Application\nName=Text Editor\nName[fr]=Éditeur de texte\n"
		"Exec=gnome-text-editor %U\nIcon=org.gnome.TextEditor\nMimeType=text/plain;\n");
	ecrit("usr/share/applications/ztnotes.desktop",
		"[Desktop Entry]\nType=Application\nName=Notes\nExec=ztnotes %f\nMimeType=text/plain;text/markdown;\n");
	ecrit("usr/share/applications/vim.desktop",
		"[Desktop Entry]\nType=Application\nName=Vim\nExec=vim %F\nMimeType=text/plain;\n");
	ecrit("usr/share/applications/kde4/kate.desktop",
		"[Desktop Entry]\nType=Application\nName=Kate\nExec=kate -b %U\nMimeType=text/plain;\n");
	ecrit("usr/share/applications/visionneuse.desktop",
		"[Desktop Entry]\nType=Application\nName=Visionneuse\nExec=visio %f\nMimeType=image/*;\n");
	ecrit("usr/share/applications/lien.desktop",
		"[Desktop Entry]\nType=Link\nName=Lien\nURL=https://exemple\nMimeType=text/plain;\n");
	/* cachée par l'utilisateur : la même, Hidden, dans son dossier */
	ecrit("maison/.local/share/applications/vim.desktop", "[Desktop Entry]\nHidden=true\n");
	/* une appli sans MimeType, ajoutée par un mimeapps.list */
	ecrit("usr/local/share/applications/ztcode.desktop",
		"[Desktop Entry]\nType=Application\nName=Code\nExec=ztcode %f\n");
	ecrit("usr/share/applications/mimeapps.list",
		"[Default Applications]\ntext/plain=absente.desktop;org.gnome.TextEditor.desktop;\n");
	ecrit("etc/xdg/mimeapps.list",
		"[Added Associations]\ntext/plain=ztcode.desktop;\n[Removed Associations]\ntext/plain=kde4-kate.desktop;\n");

	struct zc_appli *l;
	int n = zc_applis_pour("text/plain", &l);
	verifie(n == 3, "text/plain : trois applis (éditeur, notes, code ; ni vim caché, ni kate retiré, ni le lien)");
	verifie(n >= 1 && !strcmp(l[0].id, "org.gnome.TextEditor.desktop") && l[0].defaut,
		"le défaut d'abord (le premier défaut présent de la liste)");
	verifie(n >= 1 && !strcmp(l[0].nom, "Éditeur de texte"), "nom dans la langue des Paramètres");
	verifie(rang(l, n, "ztnotes.desktop") == 1 || rang(l, n, "ztcode.desktop") == 1, "puis les nôtres");
	verifie(rang(l, n, "vim.desktop") < 0, "Hidden=true dans le dossier personnel masque celle du système");
	verifie(rang(l, n, "kde4-kate.desktop") < 0, "retirée par [Removed Associations]");
	verifie(rang(l, n, "ztcode.desktop") >= 0, "ajoutée par [Added Associations]");
	free(l);
	n = zc_applis_pour("image/png", &l);
	verifie(n == 1 && !strcmp(l[0].id, "visionneuse.desktop"), "image/* vaut pour image/png");
	free(l);
	n = zc_applis_pour("application/x-inconnu", &l);
	verifie(n == 0 && l == NULL, "type sans appli : rien");
	verifie(zc_applis_pour("text/plain=x", &l) == 0, "type invalide refusé");

	/* le sous-dossier : rendu à sa place si on retire le retrait */
	ecrit("etc/xdg/mimeapps.list", "[Added Associations]\ntext/plain=ztcode.desktop;\n");
	n = zc_applis_pour("text/plain", &l);
	verifie(rang(l, n, "kde4-kate.desktop") >= 0, "un .desktop rangé dans kde4/ a l'identifiant kde4-kate.desktop");
	free(l);

	/* toujours utiliser : écrit dans le mimeapps.list personnel, le reste gardé */
	ecrit("maison/.config/mimeapps.list", "[Added Associations]\nimage/png=visionneuse.desktop;\n\n"
		"[Default Applications]\ntext/html=x.desktop;\n");
	verifie(zc_appli_retenir("text/plain", "ztnotes.desktop"), "retenir le choix");
	n = zc_applis_pour("text/plain", &l);
	verifie(n > 0 && !strcmp(l[0].id, "ztnotes.desktop") && l[0].defaut, "le choix retenu passe devant le défaut du système");
	free(l);
	verifie(zc_appli_retenir("text/plain", "kde4-kate.desktop"), "changer d'avis");
	char c[1024];
	snprintf(c, sizeof(c), "%s/maison/.config/mimeapps.list", base);
	FILE *f = fopen(c, "r");
	char tout[2048] = "";
	size_t lu = f ? fread(tout, 1, sizeof(tout) - 1, f) : 0;
	tout[lu] = 0;
	if (f) fclose(f);
	verifie(strstr(tout, "text/plain=kde4-kate.desktop;") && !strstr(tout, "ztnotes"), "une seule ligne pour le type");
	verifie(strstr(tout, "text/html=x.desktop;") && strstr(tout, "image/png=visionneuse.desktop;"), "le reste du fichier est gardé");
	verifie(!zc_appli_retenir("text/plain", "../x"), "identifiant invalide refusé");
	/* sans fichier : section créée */
	snprintf(c, sizeof(c), "rm -f '%s/maison/.config/mimeapps.list'", base);
	if (system(c) != 0) return 2;
	verifie(zc_appli_retenir("image/png", "visionneuse.desktop"), "retenir sans fichier");
	n = zc_applis_pour("image/png", &l);
	verifie(n == 1 && l[0].defaut, "défaut lu dans un fichier neuf");
	free(l);

	/* Exec */
	char s[512];
	verifie(!strcmp(exec1("vim %F", "/a b/c.txt", s, sizeof(s)), "vim|/a b/c.txt"), "%F : le fichier, un seul argument");
	verifie(!strcmp(exec1("kate -b %U", "/x", s, sizeof(s)), "kate|-b|/x"), "%U");
	verifie(!strcmp(exec1("visio", "/x", s, sizeof(s)), "visio|/x"), "sans code : le fichier à la fin");
	verifie(!strcmp(exec1("\"/opt/mon app/bin\" --titre=\"a \\\"b\\\"\" %f", "/x", s, sizeof(s)),
		"/opt/mon app/bin|--titre=a \"b\"|/x"), "guillemets et échappements");
	verifie(!strcmp(exec1("prog %i %c %k %% %f", "/x", s, sizeof(s)), "prog|--icon|ico|Nom|%|/x"), "%i %c %k %%");
	verifie(!strcmp(exec1("prog \"%f\"", "/x", s, sizeof(s)), "INVALIDE"), "un code entre guillemets est refusé");
	verifie(!strcmp(exec1("prog \"ouvert", "/x", s, sizeof(s)), "INVALIDE"), "guillemet non fermé refusé");
	verifie(!strcmp(exec1("prog %z", "/x", s, sizeof(s)), "INVALIDE"), "code inconnu refusé");
	verifie(!strcmp(exec1("prog ; rm -rf ~ %f", "/x", s, sizeof(s)), "prog|;|rm|-rf|~|/x"), "aucun shell : « ; » n'est qu'un mot");

	/* un vrai lancement : cp copie le fichier, détaché */
	char src[1024], dst[1024];
	snprintf(src, sizeof(src), "%s/source.txt", base);
	snprintf(dst, sizeof(dst), "%s/copie.txt", base);
	ecrit("source.txt", "bonjour");
	struct zc_appli a = { .id = "cp.desktop", .nom = "cp" };
	snprintf(a.exec, sizeof(a.exec), "cp %%f %s", dst);
	/* L'attente porte sur l'événement, pas sur une durée : inotify, posé
	 * avant le lancement, réveille le test dès que cp ferme la copie, que le
	 * processus détaché démarre en 5 ms (natif) ou en plusieurs secondes
	 * (qemu-user, où l'attente fixe de 2 s échouait : correction du shell 1
	 * à l'intégration, 30 s sous ZT_EMULE, remplacée par celle-ci). Le
	 * plafond de 60 s ne sert qu'à ne jamais bloquer si cp ne vient pas. */
	int in = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
	verifie(in >= 0 && inotify_add_watch(in, base, IN_CLOSE_WRITE | IN_MOVED_TO) >= 0, "veille du dossier (inotify)");
	verifie(zc_ouvrir_avec(src, &a), "lancement");
	struct stat st;
	struct timespec debut, now;
	clock_gettime(CLOCK_MONOTONIC, &debut);
	for (;;) {
		if (stat(dst, &st) == 0 && st.st_size == 7) break;
		clock_gettime(CLOCK_MONOTONIC, &now);
		long reste = 60000 - ((now.tv_sec - debut.tv_sec) * 1000 + (now.tv_nsec - debut.tv_nsec) / 1000000);
		if (reste <= 0 || in < 0) break;
		struct pollfd p = { .fd = in, .events = POLLIN };
		if (poll(&p, 1, (int)reste) > 0) {
			char ev[4096];
			while (read(in, ev, sizeof(ev)) > 0) {}	/* vidé : on relit l'état ci-dessus */
		}
	}
	if (in >= 0) close(in);
	verifie(stat(dst, &st) == 0 && st.st_size == 7, "l'appli a reçu le fichier");
	snprintf(c, sizeof(c), "%s/maison/.local/share/ztos/recents", base);
	verifie(stat(c, &st) == 0, "noté dans les récents");
	struct zc_appli b = { .id = "x.desktop", .exec = "programme-qui-n-existe-pas %f" };
	verifie(!zc_ouvrir_avec(src, &b), "programme absent : faux");
	verifie(!zc_ouvrir_avec("relatif", &a), "chemin relatif refusé");

	char m[64];
	verifie(!strcmp(zc_mime_de(base, m, sizeof(m)), "inode/directory"), "un dossier : inode/directory");
	verifie(!strcmp(zc_mime_de("/x/inconnu.zzz", m, sizeof(m)), "application/octet-stream"), "inconnu : octet-stream");

	snprintf(c, sizeof(c), "rm -rf --one-file-system '%s'", base);
	if (strstr(base, "/applis-") && system(c) != 0) printf("dossier temporaire laissé : %s\n", base);
	printf("test-applis : %d vérifications, %d échec(s)\n", ok + ko, ko);
	return ko != 0;
}
