# Dependencies

Every pinned dependency. `python3 tests/deps.py` fails if this table and the real pins differ, and `--latest` looks up newer versions. How to update them: [AGENTS.md](AGENTS.md#updating-the-dependencies).

The pin is in backticks: a version, or the first 12 characters of a commit, after the release it belongs to if there is one. An empty constraint means: take the latest.

| Dependency | Pin | Upstream | Constraint |
| --- | --- | --- | --- |
| **Images and CI** | | | |
| Fedora | `45` | `hub:library/fedora` | Latest stable release, not Rawhide or a beta. Brings Python, OpenJDK, Node.js and .NET: their versions are in paths and package names in the Dockerfile, `requires-python` and the tests |
| SearXNG | `2026.12.26-34c191342` | `hub:searxng/searxng` | Same tag and digest in `compose.yaml` and `podman.quadlets` |
| actions/checkout | v7.0.1 `3d3c42e5aac5` | `github:actions/checkout` | |
| **Agent, MCP servers and skills** | | | |
| opencode | `2.6.7` | `npm:@opencode/cli` | Check that `build/rootfs/etc/opencode` still matches its config schema |
| ponytail (skills, plugin) | `5.4.0` | `npm:@dietrichgebert/ponytail` | |
| REA (MCP server, skill) | `7.2.0` | `npm:rea-agents` | Holds Frida for Node.js, Kuna, jadx-headless-mcp and unblob: update them together |
| Frida for Node.js | `17.31.1` | `npm:frida` | The version in REA's `optionalDependencies` |
| Frida native module | `17.31.1` | `github:frida/frida` | Same version as Frida for Node.js |
| Kuna (decompiler, skill) | `v1.1000` | `github:Noelo-Lab/kuna` | `KUNA_VERIFIED_VERSION` in REA's `dist/kuna/KunaRelease.js` |
| jadx-headless-mcp | `v0.8.0` | `github:1013503897/jadx-headless-mcp` | REA only accepts the file whose hash is in its `dist/android/JadxRelease.js` |
| zword (MCP server, skill) | v0.2.6 `9c99967111a8` | `github:sai2fast/zword` | The commit is in the Dockerfile twice |
| GhidraMCP | 2.0 `1e980252087b` | `github:LaurieWired/GhidraMCP` | |
| **Reverse engineering tools** | | | |
| Ghidra | `Ghidra_12.2_build` | `github:NationalSecurityAgency/ghidra` | GhidraMCP must build against it. The Dockerfile also names the version in paths |
| PyGhidra | `3.2.0` | `pypi:pyghidra` | The version Ghidra ships in `Ghidra/Features/PyGhidra/pypkg/dist` |
| JPype | `1.8.1` | `pypi:jpype1` | Must suit PyGhidra |
| JADX | `v1.5.7` | `github:skylot/jadx` | |
| Apktool | `v3.0.3` | `github:iBotPeaches/Apktool` | `tests/tools.sh` names the version |
| ILSpy | `11.3.0.10298` | `nuget:ilspycmd.any` | Needs the .NET runtime that the Dockerfile installs |
| Kaitai Struct compiler | `0.11` | `github:kaitai-io/kaitai_struct_compiler` | Same version as the Python runtime, kaitaistruct |
| Opengrep | `v2.2.0` | `github:opengrep/opengrep` | |
| Opengrep rules | `f1d2b562b414` | `github:opengrep/opengrep-rules` | |
| pwndbg | 2026.10.28 `cdbcd885cd80` | `github:pwndbg/pwndbg` | |
| capa rules | v10.0.0 `805f9eaccfb6` | `github:mandiant/capa-rules` | Same version as flare-capa |
| capa signatures | v10.0.0 `85813ebc5b99` | `github:mandiant/capa` | Same version as flare-capa |
| AFL++ | v5.05c `8cfa1e1db097` | `github:AFLplusplus/AFLplusplus` | |
| Frida devkit for AFL++ | `17.24.3` | `github:frida/frida` | `GUM_DEVKIT_VERSION` in AFL++'s `frida_mode/GNUmakefile` |
| sasquatch | `b34aa5ef6706` | `github:onekey-sec/sasquatch` | |
| ast-grep | `0.51.4` | `crates:ast-grep` | |
| sd | `1.0.0` | `crates:sd` | |
| **Python libraries** (`build/python/libs`) | | | |
| angr | `10.0.10` | `pypi:angr` | |
| Capstone | `5.0.9` | `pypi:capstone` | |
| DuckDB | `2.0.1` | `pypi:duckdb` | |
| DuckDB CLI | `2.0.1` | `pypi:duckdb-cli` | |
| frida-tools | `14.13.2` | `pypi:frida-tools` | |
| Kaitai Struct runtime | `0.11` | `pypi:kaitaistruct` | Same version as the compiler |
| LIEF | `1.0.0` | `pypi:lief` | |
| pwntools | `4.15.1` | `pypi:pwntools` | |
| ROPgadget | `7.7` | `pypi:ropgadget` | |
| Scapy | `2.8.0` | `pypi:scapy` | |
| Unicorn | `2.1.4` | `pypi:unicorn` | |
| Z3 | `5.5.0.0` | `pypi:z3-solver` | |
| **Python tools** (`build/python/tools`) | | | |
| capa | `10.0.0` | `pypi:flare-capa` | Update capa's rules and signatures with it |
| FLOSS | `3.2.0` | `pypi:flare-floss` | |
| ghidriff | `1.1.0` | `pypi:ghidriff` | |
| unblob | `26.6.4` | `pypi:unblob` | REA 7.2.0 only accepts 26.6.x (see `mcp-catalog.json` in its package) |

Not pinned, on purpose: Fedora's packages, which the weekly CI build refreshes, and the `docker/dockerfile:1` syntax image. Indirect npm and Python dependencies are pinned in the lockfiles.
