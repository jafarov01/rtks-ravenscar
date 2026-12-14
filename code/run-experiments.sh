#!/usr/bin/env bash
# Usage: ./run-experiments.sh results/host-... CPU
# A rehearsal folder always yields development data, never report evidence.
set -euo pipefail
cd "$(dirname "$0")"
unset RTKS_AL_CEILING CXXFLAGS
export CPU_CLOCK=execution_time
export RTKS_CPU="${2:-3}"
exec python3 -I campaign.py run "${1:?bring-up folder required}" "$RTKS_CPU"
