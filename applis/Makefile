# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS : applis/Makefile, un seul Makefile pour toutes les applis (shell 3, 0.6).
#
# Un dossier qui contient un fichier appli.mk est une appli. Ajouter une appli
# ne demande AUCUNE modification de ce fichier : voir LISEZ-MOI.md.
#
#   make ZTMETRO=<arbre ztMETRO corrigé>          tout
#   make ZTMETRO=... <dossier>                    une appli (make fichiers)
#   make ZTMETRO=... check                        tous les tests (chacun va au bout,
#                                                 l'échec est rendu à la fin)
#   make ZTMETRO=... check-<dossier>              ceux d'un dossier (check-commun)
#   make ZTMETRO=... install DESTDIR=...          installation
#   make liste                                    les applis vues
#
# Le cœur (ZrnMetroCore) est compilé UNE fois dans libzmc.a, commun/ une fois
# dans libzc.a ; chaque appli s'y lie.

ZTMETRO ?= /usr/src/ztos/ztmetro
O ?= build
PREFIX ?= /usr/local
CC ?= cc
CFLAGS ?= -O2 -g
WARN := -std=c11 -Wall -Wno-unused-parameter
# V=1 : montrer les commandes entières
Q := $(if $(V),,@)
PKG_CONFIG ?= pkg-config

PKGS_COEUR := xkbcommon wayland-client wayland-egl egl glesv2 cairo pangocairo gdk-pixbuf-2.0
PKGS_COMMUN := sqlite3 libsystemd

.PHONY: all
all:

ifeq ($(wildcard $(ZTMETRO)/core/zrnmetrocore.c),)
ifeq ($(filter liste clean,$(MAKECMDGOALS)),)
$(error ZTMETRO=$(ZTMETRO) : pas d'arbre ztMETRO corrigé ici (make ZTMETRO=...))
endif
endif

# ---- le cœur, une fois ----
WP := $(shell $(PKG_CONFIG) --variable=pkgdatadir wayland-protocols)
# ztOSIAL quand le système l'a, comme le Makefile de ztMETRO
IAL_FLAGS := $(shell $(PKG_CONFIG) --exists ztos-ial 2>/dev/null && echo -DHAVE_ZTOS_IAL $$($(PKG_CONFIG) --cflags ztos-ial))
IAL_LIBS := $(shell $(PKG_CONFIG) --exists ztos-ial 2>/dev/null && $(PKG_CONFIG) --libs --static ztos-ial)
CFLAGS_COEUR := $(shell $(PKG_CONFIG) --cflags $(PKGS_COEUR)) $(IAL_FLAGS)
LIBS_COEUR := $(shell $(PKG_CONFIG) --libs $(PKGS_COEUR)) $(IAL_LIBS) -lm -lpthread
CFLAGS_COMMUN := $(shell $(PKG_CONFIG) --cflags $(PKGS_COMMUN))
LIBS_COMMUN := $(shell $(PKG_CONFIG) --libs $(PKGS_COMMUN))
# tout remplissage et tout trait de cairo passent par retro/dm-wrap.c (style du shell)
WRAP := -Wl,--wrap=cairo_fill,--wrap=cairo_fill_preserve,--wrap=cairo_stroke,--wrap=cairo_stroke_preserve,--wrap=cairo_paint
# Les __wrap_cairo_* eux-mêmes, toujours liés : l'éditeur de liens d'Arch
# (aarch64, binutils récent) redirige aussi les appels de libpangocairo.so ;
# un programme qui ne dessine rien lui-même ne tirait pas retro/dm-wrap.o de
# libzmc.a (« undefined reference to __wrap_cairo_fill », vu en arm64).
WRAP_OBJ := $(O)/coeur/retro/dm-wrap.o

INC_COEUR := -I$(O)/coeur -I$(ZTMETRO)/core -I$(ZTMETRO)
SRC_COEUR := core/zrnmetrocore.c core/zrnmetrogpu.c core/ztlang.c retro/dotmatrix.c retro/dm-chrome.c retro/dm-wrap.c
OBJ_COEUR := $(patsubst %.c,$(O)/coeur/%.o,$(SRC_COEUR)) $(O)/coeur/xdg-shell-protocol.o $(O)/coeur/viewporter-protocol.o
PROTO_H := $(O)/coeur/xdg-shell-client-protocol.h $(O)/coeur/viewporter-client-protocol.h

# ---- commun/, une fois ----
SRC_COMMUN := $(wildcard commun/*.c) $(wildcard commun/*/*.c)
# (commun/tests/ et commun/test/ : des programmes d'essai, chacun son main)
SRC_COMMUN := $(filter-out commun/tests/% commun/test/%,$(SRC_COMMUN))
OBJ_COMMUN := $(patsubst %.c,$(O)/%.o,$(SRC_COMMUN))

# ---- les applis ----
APPLIS := $(sort $(patsubst %/appli.mk,%,$(wildcard */appli.mk)))

define charger
NOM :=
SOURCES :=
PAQUETS :=
LIBS :=
COEUR := oui
INSTALLER := oui
include $(1)/appli.mk
$(1)_NOM := $$(or $$(strip $$(NOM)),$(1))
$(1)_SRC := $$(or $$(strip $$(SOURCES)),$$(wildcard $(1)/*.c))
$(1)_PAQUETS := $$(strip $$(PAQUETS))
$(1)_LIBS := $$(strip $$(LIBS))
$(1)_COEUR := $$(strip $$(COEUR))
$(1)_INSTALLER := $$(strip $$(INSTALLER))
endef
$(foreach a,$(APPLIS),$(eval $(call charger,$(a))))

define regles
$(1)_OBJ := $$(patsubst %.c,$(O)/%.o,$$($(1)_SRC))
$(1)_CFLAGS := $$(if $$($(1)_PAQUETS),$$(shell $(PKG_CONFIG) --cflags $$($(1)_PAQUETS)))
$(1)_LDLIBS := $$(if $$($(1)_PAQUETS),$$(shell $(PKG_CONFIG) --libs $$($(1)_PAQUETS))) $$($(1)_LIBS)
$(1)_TESTS := $$(patsubst %.c,$(O)/%,$$(wildcard $(1)/tests/test-*.c))
$(1)_BIN := $(O)/bin/$$($(1)_NOM)
$$($(1)_OBJ) $$(patsubst %,%.o,$$($(1)_TESTS)): CFLAGS_APPLI := $$($(1)_CFLAGS) -I$(1)
ifeq ($$($(1)_COEUR),oui)
$$($(1)_BIN): $$($(1)_OBJ) $(O)/libzc.a $(O)/libzmc.a
	@mkdir -p $$(dir $$@)
	@echo "  LIEN  $$(notdir $$@)"
	$(Q)$(CC) $(CFLAGS) -o $$@ $$($(1)_OBJ) $(WRAP_OBJ) $(O)/libzc.a $(O)/libzmc.a $(WRAP) $$($(1)_LDLIBS) $(LIBS_COMMUN) $(LIBS_COEUR)
$$($(1)_TESTS): %: %.o $$(filter-out $(O)/$(1)/main.o,$$($(1)_OBJ)) $(O)/libzc.a $(O)/libzmc.a
	@echo "  LIEN  $$(notdir $$@)"
	$(Q)$(CC) $(CFLAGS) -o $$@ $$< $$(filter-out $(O)/$(1)/main.o,$$($(1)_OBJ)) $(WRAP_OBJ) $(O)/libzc.a $(O)/libzmc.a $(WRAP) $$($(1)_LDLIBS) $(LIBS_COMMUN) $(LIBS_COEUR)
else
$$($(1)_BIN): $$($(1)_OBJ) $(O)/libzc.a
	@mkdir -p $$(dir $$@)
	@echo "  LIEN  $$(notdir $$@)"
	$(Q)$(CC) $(CFLAGS) -o $$@ $$($(1)_OBJ) $(O)/libzc.a $$($(1)_LDLIBS) $(LIBS_COMMUN) -lm -lpthread
$$($(1)_TESTS): %: %.o $$(filter-out $(O)/$(1)/main.o,$$($(1)_OBJ)) $(O)/libzc.a
	@echo "  LIEN  $$(notdir $$@)"
	$(Q)$(CC) $(CFLAGS) -o $$@ $$< $$(filter-out $(O)/$(1)/main.o,$$($(1)_OBJ)) $(O)/libzc.a $$($(1)_LDLIBS) $(LIBS_COMMUN) -lm -lpthread
endif
.PHONY: $(1) check-$(1) installer-$(1)
$(1): $$($(1)_BIN)
check-$(1): $$($(1)_TESTS)
	@ko=0; for t in $$($(1)_TESTS); do $(LANCER) $$$$t || ko=1; done; exit $$$$ko
installer-$(1)::
TOUS_BIN += $$($(1)_BIN)
TOUS_TESTS += $$($(1)_TESTS)
ifeq ($$($(1)_INSTALLER),oui)
A_INSTALLER += $(1)
endif
endef

# Un test tourne dans un dossier personnel vide (outils/lancer-test.sh).
LANCER := sh outils/lancer-test.sh $(O)

TOUS_BIN :=
TOUS_TESTS :=
A_INSTALLER :=

.PHONY: all check check-commun install liste clean
all:

$(foreach a,$(APPLIS),$(eval $(call regles,$(a))))

all: $(O)/libzmc.a $(O)/libzc.a $(TOUS_BIN)

# commun/tests/ et les tests des sous-dossiers de commun/ (commun/telephonie/tests/…)
TESTS_COMMUN := $(patsubst %.c,$(O)/%,$(wildcard commun/tests/test-*.c) $(wildcard commun/*/tests/test-*.c))
$(TESTS_COMMUN): %: %.o $(O)/libzc.a $(O)/libzmc.a
	@echo "  LIEN  $(notdir $@)"
	$(Q)$(CC) $(CFLAGS) -o $@ $< $(WRAP_OBJ) $(O)/libzc.a $(O)/libzmc.a $(WRAP) $(LIBS_COMMUN) $(LIBS_COEUR)
check-commun: $(TESTS_COMMUN)
	@ko=0; for t in $(TESTS_COMMUN); do $(LANCER) $$t || ko=1; done; exit $$ko

check: check-commun $(addprefix check-,$(APPLIS))
	@echo "APPLIS_TESTS_OK"

liste:
	@$(foreach a,$(APPLIS),echo "$(a) -> $($(a)_NOM) (cœur : $($(a)_COEUR), installée : $($(a)_INSTALLER))";)

# ---- compilation ----
$(O)/libzmc.a: $(OBJ_COEUR)
	@rm -f $@
	@echo "  AR    $(notdir $@)"
	$(Q)$(AR) rcs $@ $^

$(O)/libzc.a: $(OBJ_COMMUN)
	@rm -f $@
	@echo "  AR    $(notdir $@)"
	$(Q)$(AR) rcs $@ $^

$(O)/coeur/%-client-protocol.h:
	@mkdir -p $(dir $@)
	$(Q)wayland-scanner client-header $(firstword $(wildcard $(WP)/stable/$*/$*.xml)) $@
$(O)/coeur/%-protocol.c:
	@mkdir -p $(dir $@)
	$(Q)wayland-scanner private-code $(firstword $(wildcard $(WP)/stable/$*/$*.xml)) $@
.PRECIOUS: $(O)/coeur/%-protocol.c $(O)/coeur/%-client-protocol.h

$(O)/coeur/%-protocol.o: $(O)/coeur/%-protocol.c
	@echo "  CC    $(notdir $@)"
	$(Q)$(CC) $(CFLAGS) $(WARN) $(CFLAGS_COEUR) -c -o $@ $<

$(O)/coeur/%.o: $(ZTMETRO)/%.c $(PROTO_H)
	@mkdir -p $(dir $@)
	@echo "  CC    coeur/$*.c"
	$(Q)$(CC) $(CFLAGS) $(WARN) $(INC_COEUR) $(CFLAGS_COEUR) -MMD -MP -c -o $@ $<

# tout le reste : commun/, les applis, leurs tests
$(O)/%.o: %.c $(PROTO_H)
	@mkdir -p $(dir $@)
	@echo "  CC    $<"
	$(Q)$(CC) $(CFLAGS) $(WARN) -D_GNU_SOURCE -Icommun $(INC_COEUR) $(CFLAGS_COEUR) $(CFLAGS_COMMUN) $(CFLAGS_APPLI) -MMD -MP -c -o $@ $<

-include $(shell [ -d $(O) ] && find $(O) -name '*.d')

# ---- installation ----
# Par appli : le binaire, ses .desktop, ses .svg, son dossier donnees/ ; puis la
# règle installer-<dossier>:: de son appli.mk, si elle en a une (unités, etc.).
install: all $(addprefix installer-,$(A_INSTALLER))
define installer
installer-$(1)::
	install -Dm755 $$($(1)_BIN) $(DESTDIR)$(PREFIX)/bin/$$($(1)_NOM)
	@for f in $$(wildcard $(1)/*.desktop); do echo "  $$$$f"; install -Dm644 $$$$f $(DESTDIR)$(PREFIX)/share/applications/$$$$(basename $$$$f) || exit 1; done
	@for f in $$(wildcard $(1)/*.svg); do echo "  $$$$f"; install -Dm644 $$$$f $(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/$$$$(basename $$$$f) || exit 1; done
	@for f in $$(wildcard $(1)/donnees/*); do echo "  $$$$f"; install -Dm644 $$$$f $(DESTDIR)$(PREFIX)/share/ztos/$$($(1)_NOM)/$$$$(basename $$$$f) || exit 1; done
endef
$(foreach a,$(A_INSTALLER),$(eval $(call installer,$(a))))

clean:
	@O="$(O)"; rm -rf --one-file-system "$${O:?}"
