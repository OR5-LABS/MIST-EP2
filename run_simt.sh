#!/usr/bin/env bash
# run_simt.sh [neg] — random SIMT programs on the core, every register write compared with a separate model (verif/simt).
#   SEEDS=<n>  number of programs (default 40)     neg: one bit of one expected value is wrong, the comparison must notice
set -euo pipefail
cd "$(dirname "$0")"
source rtl/files.sh; mkdir -p sim/simt
${VERILATOR:-verilator} --binary --timing -j 2 -fno-life -Wno-fatal -Wno-lint -I$K --top-module tb_simt --Mdir sim/simt_obj $F rtl/mist_ep2_soc.sv verif/simt/tb_simt.sv > sim/simt_build.log 2>&1 || { tail -20 sim/simt_build.log; exit 1; }
n=${SEEDS:-40}; export NEG=${1:-} d=sim/simt; rm -f $d/*
one(){
  python3 verif/simt/simt.py gen "$1" 5000 $d/$1.hex $d/$1.model
  [[ "$NEG" == neg && $1 == 1 ]] && python3 -c 'import sys
p=sys.argv[1]; l=open(p).read().split("\n"); i=len(l)//2; l[i]=l[i][:-1]+"%x"%(int(l[i][-1],16)^1); open(p,"w").write("\n".join(l))' $d/$1.model
  sim/simt_obj/Vtb_simt +hex=$d/$1.hex +out=$d/$1.core > $d/$1.log
  if grep -q '^finished' $d/$1.log && cmp -s $d/$1.model $d/$1.core; then echo "same $(wc -l < $d/$1.model)"; else echo "differs $1"; fi > $d/$1.res
}
export -f one; seq "$n" | xargs -P"$(nproc)" -I{} bash -c 'one {}'
bad=$(cat $d/*.res | grep -c differs || true); [ "$(ls $d/*.res | wc -l)" = "$n" ] || bad=$n
for s in $(grep -h differs $d/*.res | head -3 | cut -d' ' -f2); do echo "program $s:"; diff $d/$s.model $d/$s.core | head -4 || true; done
echo "$n programs, $(awk '/same/{s+=$2} END{print s+0}' $d/*.res) register writes equal"
if [ $bad = 0 ]; then echo "SIMT: PASS"; else echo "SIMT: FAIL ($bad programs differ)"; fi
if [[ "${1:-}" == neg ]]; then [ $bad = 1 ]; else [ $bad = 0 ]; fi
