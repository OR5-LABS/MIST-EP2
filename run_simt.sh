#!/usr/bin/env bash
# run_simt.sh [neg] — random SIMT programs on the core, every register write compared with a separate model (verif/simt).
#   SEEDS=<n>  number of programs (default 40)     neg: one bit of one expected value is wrong, the comparison must notice
set -euo pipefail
cd "$(dirname "$0")"
source rtl/files.sh; mkdir -p sim/simt
${VERILATOR:-verilator} --binary --timing -j 2 -fno-life -Wno-fatal -Wno-lint -I$K --top-module tb_simt --Mdir sim/simt_obj $F rtl/mist_ep2_soc.sv verif/simt/tb_simt.sv > sim/simt_build.log 2>&1 || { tail -20 sim/simt_build.log; exit 1; }
n=${SEEDS:-40}; bad=0; w=0; d=sim/simt
for s in $(seq "$n"); do
  python3 verif/simt/simt.py gen "$s" 5000 $d/$s.hex $d/$s.model
  [[ "${1:-}" == neg && $s == 1 ]] && python3 -c 'import sys
p=sys.argv[1]; l=open(p).read().split("\n"); i=len(l)//2; l[i]=l[i][:-1]+"%x"%(int(l[i][-1],16)^1); open(p,"w").write("\n".join(l))' $d/$s.model
  sim/simt_obj/Vtb_simt +hex=$d/$s.hex +out=$d/$s.core > $d/$s.log
  grep -q '^finished' $d/$s.log && cmp -s $d/$s.model $d/$s.core || { bad=$((bad+1)); [ $bad -gt 3 ] || { echo "program $s differs:"; diff $d/$s.model $d/$s.core | head -4 || true; }; }
  w=$((w + $(wc -l < $d/$s.model)))
done
echo "$n programs, $w register writes"
if [ $bad = 0 ]; then echo "SIMT: PASS"; else echo "SIMT: FAIL ($bad programs differ)"; fi
if [[ "${1:-}" == neg ]]; then [ $bad = 1 ]; else [ $bad = 0 ]; fi
