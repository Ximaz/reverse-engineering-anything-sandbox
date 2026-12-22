#!/bin/bash
# Runs inside the container (test.sh pipes it through ssh): one small real job per analysis tool.
set -uo pipefail
cd "$(mktemp -d)" || exit 1
fail=0
check() { # name, function
  if out=$(set -e; "$2" 2>&1 </dev/null); then echo "ok    $1"; else echo "FAIL  $1"; tail -n 15 <<<"$out"; fail=1; fi
}
echo 'int add(int a,int b){return a+b;} int main(int c,char**v){return add(c,-1);}' > t.c && gcc -g t.c -o t
echo '#include <stdio.h>
char *gets(char *); int main(){char b[9]; gets(b);}' > g.c

libraries() { python3 - <<'P'
import pwn, z3, capstone, unicorn, lief, scapy.all, duckdb, kaitaistruct, frida, angr
p = angr.Project("t", auto_load_libs=False)
p.analyses.CFGFast()
assert p.kb.functions["add"].size > 0
x = z3.Int("x"); s = z3.Solver(); s.add(x * 6 == 42); assert s.check() == z3.sat
P
}
frida_hook() { echo 'console.log("hooked " + Process.arch)' > h.js; timeout 40 frida -q -t 2 -f ./t -l h.js | grep hooked; }
frida_node() { cd /opt/agent; node -e 'import("frida").then(f => (f.default ?? f).enumerateDevices()).then(d => { console.log(d.length); process.exit(d.length ? 0 : 1) })'; }
afl() {
  afl-clang-fast t.c -o tl; afl-gcc-fast t.c -o tg
  afl-showmap -q -o ml -- ./tl; afl-showmap -q -o mg -- ./tg; afl-showmap -q -O -o mf -- ./t
  test -s ml -a -s mg -a -s mf
  mkdir -p in; echo a > in/a; timeout 60 afl-fuzz -V 3 -i in -o fuzz -- ./tl; grep execs_done fuzz/default/fuzzer_stats
}
pwndbg_vmmap() { pwndbg -batch -ex 'break add' -ex run -ex vmmap ./t | grep -F '[stack]'; }
capa_x86() { # capa reads x86 only, so make some on any host
  printf 'global _start\nsection .text\n_start: mov eax,60\nxor edi,edi\nsyscall\n' > x.asm
  nasm -f elf64 x.asm; ld.lld x.o -o x; capa -q x; floss --version
}
unblob_squashfs() { mkdir fs; echo hello > fs/f; mksquashfs fs fs.img -quiet -no-progress; unblob -e out fs.img; grep -r hello out; }
jadx_java() { echo 'class A{int f(){return 42;}}' > A.java; javac A.java; jadx -q -d jx A.class; grep -r 'return 42' jx; }
ilspy() { ilspycmd /opt/ilspycmd/ilspycmd.dll > cs; grep -m1 namespace cs; }
opengrep_rules() { opengrep scan --metrics off --config /opt/opengrep-rules/c g.c > og; grep gets og; }
diff_binaries() { sed 's/a+b/a*b+7/' t.c > u.c; gcc -g u.c -o u; timeout 300 ghidriff -o gd t u; grep -rl add gd; }
formats() {
  echo '(module)' > m.wat; wat2wasm m.wat; wasm2wat m.wasm
  printf '\010\052' | protoc --decode_raw | grep 42
  duckdb -c 'select 6*7' | grep 42; echo a=1 | mlr --ojson cat
  tshark --version; apktool --version; ksc --version; difft t.c g.c; checksec --file=t; ROPgadget --binary t | tail -1
}
check "analysis libraries (angr, z3...)" libraries
check "Frida hooks a process"            frida_hook
check "Frida module for REA"             frida_node
check "AFL++ LLVM, GCC, Frida modes"     afl
check "pwndbg"                           pwndbg_vmmap
check "capa, FLOSS"                      capa_x86
check "unblob extracts SquashFS"         unblob_squashfs
check "jadx"                             jadx_java
check "ILSpy"                            ilspy
check "opengrep, offline rules"          opengrep_rules
check "ghidriff"                         diff_binaries
check "data formats"                     formats
exit $fail
