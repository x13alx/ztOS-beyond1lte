#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Enveloppe pour tests-rapides.sh : zmodemd contre un faux modem
# (scripts/test-zmodemd.py, dans WSL : Python n'est pas côté Windows).
set -euo pipefail
exec python3 -I "$(dirname "${BASH_SOURCE[0]}")/test-zmodemd.py"
