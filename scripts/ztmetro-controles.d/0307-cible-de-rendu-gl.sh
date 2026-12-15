# shellcheck shell=bash
# Contrôles du correctif 0307 (shell 3) : une cible de rendu OpenGL pour l'appli (vidéo par libmpv).
check "0307 : l'API dans le cœur" grep -q '^struct zmc_gpu_target \*zmc_gpu_target_new(int w, int h);' "$Z/core/zrnmetrocore.h"
check "0307 : framebuffer attaché à une texture" grep -q 'glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t->tex, 0);' "$Z/core/zrnmetrogpu.c"
check "0307 : état par défaut avant fill, celui du cœur après" grep -q '^	own_state(viewport, scissor, box);' "$Z/core/zrnmetrogpu.c"
check "0307 : la forme « texture nue » (shell 25)" grep -q '^unsigned zmc_gpu_texture_new(int w, int h);' "$Z/core/zrnmetrocore.h"
check "0307 : la macro ZMC_GPU_TEXTURE" grep -q '^#define ZMC_GPU_TEXTURE 1' "$Z/core/zrnmetrocore.h"
