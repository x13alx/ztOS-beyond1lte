# shellcheck shell=bash
# Contrôles du correctif 0306 (shell 3) : un doigt qui glisse sur le pied est proposé à .touch.
check "0306 : l'heure de la pose est gardée" grep -q 'uint32_t down_time;		/\* ztOS 0306' "$Z/core/zrnmetrocore.c"
check "0306 : proposé à .touch, depuis la pose" grep -q 'zmc.app->touch(0, id, foot.down_x, foot.down_y, foot.down_time)) {' "$Z/core/zrnmetrocore.c"
check "0306 : documenté dans .footer" grep -q 'ztOS 0306: a finger that moves on the foot' "$Z/core/zrnmetrocore.h"
