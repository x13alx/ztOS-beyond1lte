# shellcheck shell=bash
# Contrôles du correctif 0514 (shell 5) : l'aperçu du fond ouvert par la Galerie.
ZS=$Z/settings/ztsettings.c
check "0514 : « --wallpaper start|lock CHEMIN » ouvre l'aperçu, cible posée, chemin vérifié" bash -c \
	'm=$(sed -n "/^int main(/,/^}\$/p" "$1");
	 grep -qF "strcmp(argv[1], \"--wallpaper\") == 0" <<< "$m" && grep -qF "app.wall_target = lock ? 2 : 1;" <<< "$m" &&
	 grep -qF "argv[3][0] != '"'"'/'"'"'" <<< "$m" && grep -qF "S_ISREG(st.st_mode)" <<< "$m" &&
	 grep -qF "access(argv[3], R_OK) != 0" <<< "$m" && grep -qF "return zmc_run(&settings, PAGE_WALL_PREVIEW);" <<< "$m"' _ "$ZS"
check "0514 : appliquer ou annuler ferme Paramètres quand la Galerie l'a ouvert" bash -c \
	'c=$(sed -n "/^static void wall_preview_close(/,/^}\$/p" "$1");
	 grep -qF "if (wall_direct) {" <<< "$c" && grep -qF "zmc_quit();" <<< "$c"' _ "$ZS"
check "0514 : la photo est faite au premier dessin (wall_preview_start)" bash -c \
	'p=$(sed -n "/^static void wall_preview_photo(/,/^}\$/p" "$1");
	 grep -qF "wall_preview_start();" <<< "$p" && grep -q "^static void wall_preview_start(void) {" "$1"' _ "$ZS"
