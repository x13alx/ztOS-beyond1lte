# shellcheck shell=bash
# Contrôles du correctif 0301 (shell 3) : pincement à deux doigts (.pinch).
check "0301 : rappel .pinch dans struct zmc_app" grep -q 'bool (\*pinch)(int phase, double ratio, double cx, double cy);' "$Z/core/zrnmetrocore.h"
check "0301 : zmc_test_touch déclaré" grep -q '^void zmc_test_touch(int phase, int id, double x, double y, uint32_t time);' "$Z/core/zrnmetrocore.h"
check "0301 : second doigt proposé avant .touch" grep -q 'if (pinch_begin(id, wl_fixed_to_double(x), wl_fixed_to_double(y))) {' "$Z/core/zrnmetrocore.c"
check "0301 : pas de pincement à moins de 24 points" grep -q '^#define PINCH_MIN	24.0' "$Z/core/zrnmetrocore.c"
check "0301 : annulé par touch_cancel" grep -q 'pinch_tell(3);' "$Z/core/zrnmetrocore.c"
