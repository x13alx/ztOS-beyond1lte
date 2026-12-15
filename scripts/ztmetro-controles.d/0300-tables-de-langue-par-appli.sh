# shellcheck shell=bash
# Contrôles du correctif 0300 (shell 3) : tables de langue ajoutées par les applis.
check "0300 : struct zt_pair dans ztlang.h" grep -q 'struct zt_pair { const char \*en, \*tr; };' "$Z/core/ztlang.h"
check "0300 : zt_lang_add déclaré" grep -q '^int zt_lang_add(enum zt_lang lang, const struct zt_pair \*table, size_t n);' "$Z/core/ztlang.h"
check "0300 : seize tables au plus" grep -q '^#define ZT_EXTRA_TABLES 16' "$Z/core/ztlang.h"
check "0300 : zt_lang_add défini" grep -q '^int zt_lang_add(' "$Z/core/ztlang.c"
