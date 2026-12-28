#!/usr/bin/env bash
# run.sh <spike source> <spike build> <work dir> <first seed> <seeds> <instructions per seed>
# MIST-EP2 against Spike (linked as a library) with random programs, vector instructions included.
set -uo pipefail
S=$(realpath "$1") B=$(realpath "$2") W=$(mkdir -p "$3" && realpath "$3") a=$4 n=$5 N=$6; H=$(cd "$(dirname "$0")" && pwd); R=$(realpath "$H/../.."); export OBJCACHE=
K=$R/shared/mist_es/rtl; F=$K/mist_es_pkg.sv; for m in alu branch csr decode immgen muldiv pmp regfile regfile_ecc rvc core; do F="$F $K/mist_es_$m.sv"; done
for w in 0 1; do bash "$H/build.sh" "$S" "$B" "$W/wait$w" "$H" "-fno-life -GSTALL=$w -I$K $F $R/rtl/mist_ep2_simt.sv $R/rtl/mist_ep2_core.sv" "-DSECURE=0" && { echo "== wait$w"; "$W/wait$w/sim" $a $n $N; }; done
