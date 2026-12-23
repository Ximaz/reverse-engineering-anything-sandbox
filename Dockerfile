# syntax=docker/dockerfile:1
# The cache mounts live in the builder, never in the image: when a layer has to be rebuilt, downloads
# and compiled crates are reused. `docker builder prune` clears them.
FROM fedora:45 AS base
RUN echo -e 'install_weak_deps=False\nmax_parallel_downloads=10\nkeepcache=1' >> /etc/dnf/dnf.conf

# ---- Ghidra 12.2 + GhidraMCP 2.0 ----
FROM base AS ghidra
ARG TARGETARCH
RUN --mount=type=cache,id=dnf-ghidra-$TARGETARCH,target=/var/cache/libdnf5 \
    dnf -y install java-25-openjdk-devel gcc gcc-c++ make bison flex unzip python3-devel uv
ADD --checksum=sha256:2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67 \
    https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip /tmp/ghidra.zip
ENV GHIDRA_INSTALL_DIR=/opt/ghidra JAVA_HOME=/usr/lib/jvm/java-25-openjdk
RUN unzip -q /tmp/ghidra.zip -d /opt && mv /opt/ghidra_12.2_PUBLIC /opt/ghidra && rm /tmp/ghidra.zip
# The release zip has no linux/arm64 decompiler: compile the natives for whatever we build on.
RUN --mount=type=cache,id=gradle-$TARGETARCH,target=/root/.gradle \
    cd /opt/ghidra/support/gradle && ./gradlew --no-daemon buildNatives
ADD https://github.com/LaurieWired/GhidraMCP.git#1e980252087b2479a21b9ca6d82d5829538651a7 /src/ghidramcp
RUN --mount=type=cache,id=gradle-$TARGETARCH,target=/root/.gradle \
    cd /src/ghidramcp/extension && /opt/ghidra/support/gradle/gradlew --no-daemon buildExtension \
 && unzip -q dist/*.zip -d /opt/ghidra/Ghidra/Extensions
# Python side: hash-locked deps from upstream's uv.lock, PyGhidra from Ghidra itself, JPype compiled
# (upstream locks 1.5.2, which predates python 3.15).
RUN --mount=type=cache,id=uv-$TARGETARCH,target=/root/.cache/uv \
    cd /src/ghidramcp \
 && export UV_PROJECT_ENVIRONMENT=/opt/ghidra-mcp UV_PYTHON=/usr/bin/python3.15 UV_LINK_MODE=copy \
 && uv sync --frozen --no-dev --no-editable \
 && uv pip install --python /opt/ghidra-mcp/bin/python --no-binary jpype1 \
      --find-links /opt/ghidra/Ghidra/Features/PyGhidra/pypkg/dist jpype1==1.8.1 pyghidra==3.2.0

# ---- opencode, ponytail, REA ----
FROM base AS node
ARG TARGETARCH
RUN --mount=type=cache,id=dnf-node-$TARGETARCH,target=/var/cache/libdnf5 \
    dnf -y install nodejs24 nodejs24-npm nodejs24-bin nodejs24-npm-bin
WORKDIR /opt/agent
COPY build/npm/ ./
# Exact versions + sha512 from the lockfile, no install scripts run, registry signatures and provenance checked.
RUN --mount=type=cache,id=npm-$TARGETARCH,target=/root/.npm \
    npm ci --ignore-scripts --no-fund --no-audit && npm audit signatures
# Skipping opencode's postinstall also avoids it picking an AVX2-only binary from the build machine's CPU.
RUN case $(uname -m) in x86_64) p=linux-x64-baseline;; aarch64) p=linux-arm64;; *) echo "unsupported arch"; exit 1;; esac \
 && mv node_modules/@opencode/cli-$p/bin/opencode ./opencode && rm -rf node_modules/@opencode
# Frida's native module for REA: its install script would download this same file, unchecked.
RUN case $(uname -m) in \
      x86_64) a=x64 h=30df0da5d7bb30f9d252f3dcf5a9fd8ef09b6a38972530368d66c8fa59ef4f0f;; \
      aarch64) a=arm64 h=c22e65b8cefd755cf7c6f60d18de72ff800659c1135d6c7ca428945cb013790c;; esac \
 && curl -fsSLo /tmp/frida.tgz https://github.com/frida/frida/releases/download/17.31.1/frida-v17.31.1-napi-v8-linux-$a.tar.gz \
 && echo "$h  /tmp/frida.tgz" | sha256sum -c && tar xzf /tmp/frida.tgz -C node_modules/frida && rm /tmp/frida.tgz

# ---- Python tools: two environments, angr and unblob need different versions of arpy ----
FROM base AS python
ARG TARGETARCH
RUN --mount=type=cache,id=dnf-python-$TARGETARCH,target=/var/cache/libdnf5 \
    dnf -y install python3-devel uv git gcc gcc-c++ make patch cargo libffi-devel
COPY build/python/ /src/python/
# pwndbg 2026.10.28, without JPype: only its Ghidra link uses it, and the locked version predates python 3.15.
ADD https://github.com/pwndbg/pwndbg.git#cdbcd885cd801a7e10abcfcc6f763ab287cfd000 /opt/pwndbg
# PyO3: python-flirt has no 3.15 build yet, compile it for the stable ABI.
ENV UV_PYTHON=/usr/bin/python3.15 UV_LINK_MODE=copy PYO3_USE_ABI3_FORWARD_COMPATIBILITY=1
RUN --mount=type=cache,id=uv-$TARGETARCH,target=/root/.cache/uv \
    UV_PROJECT_ENVIRONMENT=/opt/re-libs uv sync --frozen --project /src/python/libs \
 && UV_PROJECT_ENVIRONMENT=/opt/re-tools uv sync --frozen --project /src/python/tools \
 && uv sync --frozen --no-default-groups --no-install-project --no-install-package ziglang --no-install-package uv \
      --no-install-package jpype1 --project /opt/pwndbg
# capa 10.0.0 looks for its rules and signatures next to its own package, but PyPI ships neither.
ADD https://github.com/mandiant/capa-rules.git#805f9eaccfb6a4e1ddffc809d71d1e2b5ccc15e5 /opt/re-tools/lib/python3.15/site-packages/rules
ADD https://github.com/mandiant/capa.git#85813ebc5b99ccdbe43147e46796d0bd6700f30a:sigs /opt/re-tools/lib/python3.15/site-packages/sigs
# dissect.cstruct 4.7 (unblob needs <5) gives re.Scanner capturing groups, which python 3.15 rejects. It never reads them from there.
RUN cd /opt/re-tools && sed -i 's/self\.tokens\.append((regex, lambda/self.tokens.append((re.sub(r"\\((?!\\?)|\\(\\?P<\\w+>", "(?:", regex), lambda/' \
      lib/python3.15/site-packages/dissect/cstruct/parser.py \
 && bin/python -c 'from dissect.cstruct import cstruct; cstruct().load("struct a { char b[4]; };")'

# ---- AFL++ with its LLVM, GCC and Frida modes, and sasquatch (vendor SquashFS, for unblob) ----
FROM base AS native
ARG TARGETARCH
RUN --mount=type=cache,id=dnf-native-$TARGETARCH,target=/var/cache/libdnf5 \
    dnf -y install git gcc gcc-c++ make clang llvm-devel lld gcc-plugin-devel python3-devel xz which findutils \
      zlib-devel xz-devel lzo-devel lz4-devel libzstd-devel
# AFL++ 5.03c. Not ADD: it would also clone the QEMU, Nyx and Unicorn submodules, which we don't build.
RUN git init -q /src/afl && cd /src/afl && git fetch -q --depth 1 https://github.com/AFLplusplus/AFLplusplus.git dbaf11913c1b2702dee5b4d3dcfffd52f1defe50 \
 && git checkout -q FETCH_HEAD
RUN case $(uname -m) in \
      x86_64) a=x86_64 h=863935f90bebccec6db465beb97354692fc7a2070cb1b40bc27877d3fef2afba;; \
      aarch64) a=arm64 h=3e70dcd7e3a577af370b5b5458916582ec77fda23d6f51d7a711652bc41e697a;; esac \
 && f=/src/afl/frida_mode/build/frida/frida-gumjs-devkit-17.9.3-linux-$a.tar.xz && mkdir -p ${f%/*} \
 && curl -fsSLo $f https://github.com/frida/frida/releases/download/17.9.3/${f##*/} && echo "$h  $f" | sha256sum -c
# Upstream ignores failures of optional modes, so check that each one is there.
RUN cd /src/afl && export PREFIX=/usr/local NO_NYX=1 && make -j$(nproc) source-only && make -C frida_mode && make install DESTDIR=/out \
 && cd /out/usr/local/lib/afl && ls SanitizerCoveragePCGUARD.so SanitizerCoverageLTO.so afl-gcc-pass.so afl-frida-trace.so
ADD https://github.com/onekey-sec/sasquatch.git#b34aa5ef67068a2137ac04e2272915bd45388260 /src/sasquatch
RUN cd /src/sasquatch/squashfs-tools && make -j$(nproc) sasquatch && install sasquatch /out/usr/local/bin/ \
 && make clean && CFLAGS="-O2 -DFIX_BE" make -j$(nproc) sasquatch && install sasquatch /out/usr/local/bin/sasquatch-v4be

# ---- Rust tools, compiled from source ----
FROM base AS rust
ARG TARGETARCH
RUN --mount=type=cache,id=dnf-rust-$TARGETARCH,target=/var/cache/libdnf5 \
    dnf -y install cargo gcc gcc-c++ make
ENV CARGO_TARGET_DIR=/target
RUN --mount=type=cache,id=cargo-$TARGETARCH,target=/root/.cargo/registry \
    --mount=type=cache,id=target-$TARGETARCH,target=/target \
    cargo install --locked --root /out ast-grep@0.51.4 sd@1.0.0
# zword v0.2.4
ARG ZWORD_COMMIT=69f50a754054c14f872a3b67f9b99d01ebb9d85f
ADD https://github.com/sai2fast/zword.git#69f50a754054c14f872a3b67f9b99d01ebb9d85f /src/zword
# zword is one huge crate: compiling it peaks around 7 GB with 4 threads. The COPYs make it wait for the
# other heavy compiles.
COPY --from=ghidra /opt/ghidra/LICENSE /tmp/ghidra
COPY --from=native /src/afl/LICENSE /tmp/afl
# Every core by default; lower it if the build runs out of memory.
ARG JOBS
RUN --mount=type=cache,id=cargo-$TARGETARCH,target=/root/.cargo/registry \
    --mount=type=cache,id=target-$TARGETARCH,target=/target \
    ZWORD_BUILD_COMMIT=$ZWORD_COMMIT cargo install -j ${JOBS:-$(nproc)} --locked --root /out --path /src/zword --bin zword --bin zword-mcp

# ---- Portable (Java, .NET) and prebuilt tools, pinned by hash ----
FROM base AS dist
RUN dnf -y install unzip
ADD --checksum=sha256:1755e4242ade71a077438723689f404079592ec7764a3a0572f98fef94ebcbf3 \
    https://github.com/skylot/jadx/releases/download/v1.5.7/jadx-1.5.7.zip /tmp/jadx.zip
ADD --checksum=sha256:ff89389d9dc9e770d78a24af328763cb1f8e7b31ce7766c9edf10669a060f2a2 \
    https://github.com/kaitai-io/kaitai_struct_compiler/releases/download/0.11/kaitai-struct-compiler-0.11.zip /tmp/ksc.zip
ADD --checksum=sha256:5c4ca58e1ce27bcf7fc1b3b73afdf97e40a7132647e59f5d8577c4d0605663c4 \
    https://api.nuget.org/v3-flatcontainer/ilspycmd.any/11.3.0.10298/ilspycmd.any.11.3.0.10298.nupkg /tmp/ilspy.zip
ADD --checksum=sha256:dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423 --chmod=644 \
    https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar /out/apktool.jar
# The JADX engine REA drives: it only accepts this exact file.
ADD --checksum=sha256:4b9a01c23845c123c217840182d2b5f2c26a7ca20dec3d08810b310fc80a2372 --chmod=644 \
    https://github.com/1013503897/jadx-headless-mcp/releases/download/v0.8.0/jadx-headless-mcp-0.8.0-all.jar /out/jadx-headless-mcp.jar
ADD https://github.com/opengrep/opengrep-rules.git#f1d2b562b414783763fd02a6ed2736eaed622efa /out/opengrep-rules
RUN unzip -q /tmp/jadx.zip -d /out/jadx && unzip -q /tmp/ksc.zip -d /out && mv /out/kaitai-struct-compiler-0.11 /out/kaitai \
 && unzip -q /tmp/ilspy.zip 'tools/net10.0/any/*' -d /tmp && mv /tmp/tools/net10.0/any /out/ilspycmd && chmod -R a+rX /out
RUN case $(uname -m) in \
      x86_64) a=x86 h=c5c4eaa125fb86348107e90faedee4fb8dfcd69b02eede3d035a7dd798e73a74;; \
      aarch64) a=aarch64 h=135a399a546e555f386dec49fd66ccd4a569245d0e304b0109974c98d97470ca;; esac \
 && curl -fsSLo /out/opengrep https://github.com/opengrep/opengrep/releases/download/v2.2.0/opengrep_linux_$a \
 && echo "$h  /out/opengrep" | sha256sum -c && chmod 755 /out/opengrep
# Kuna 1.1000: the release REA 7.2.0 is verified with, bump them together. Its agent skill is embedded in the binary.
RUN case $(uname -m) in \
      x86_64) a=x86_64 h=21655687410a8e5782ac0c28b38417406127286b4dd49b35b9f109d85b621099;; \
      aarch64) a=arm64 h=7e530c360cf4ecd529c8879b2dbcdca40201e18fdcc2002ae5ac8cf172fe16b5;; esac \
 && curl -fsSLo /tmp/kuna.tgz https://github.com/Noelo-Lab/kuna/releases/download/v1.1000/kuna-v1.1000-linux-$a.tar.gz \
 && echo "$h  /tmp/kuna.tgz" | sha256sum -c && mkdir /out/kuna && tar xzf /tmp/kuna.tgz -C /out/kuna --strip-components 1 --no-same-owner \
 && /out/kuna/kuna install-skill --dir /out/agent/skills && chmod -R a+rX /out/kuna /out/agent

# ---- Final image ----
FROM base
ARG TARGETARCH
RUN --mount=type=cache,id=dnf-final-$TARGETARCH,target=/var/cache/libdnf5 dnf -y install \
      openssh-server openssh-clients xorg-x11-xauth tini tmux \
      java-25-openjdk-devel python3 python3-devel python3-pip uv ruff nodejs24 nodejs24-npm nodejs24-bin nodejs24-npm-bin \
      gcc gcc-c++ clang clang-tools-extra lld llvm make cmake ninja-build meson autoconf automake libtool pkgconf-pkg-config \
      bison flex gettext patch ccache nasm libasan libubsan glibc-static \
      rust cargo clippy rustfmt rust-src rust-analyzer \
      gdb lldb valgrind strace ltrace rizin radare2 binutils elfutils patchelf upx yara binwalk hexyl qemu-user \
      emacs-nw vim-enhanced nano less man-db git git-lfs gh curl /usr/bin/wget rsync socat nmap-ncat iproute bind-utils nftables \
      ripgrep fd-find fzf jq yq bat tree git-delta hyperfine tree-sitter-cli ctags ShellCheck shfmt just entr sqlite \
      file which diffutils findutils procps-ng unzip zip /usr/bin/7z xz zstd bzip2 cpio squashfs-tools \
      wireshark-cli checksec difftastic miller wabt protobuf-compiler protobuf-devel dotnet-runtime-10.0 gcc-plugin-devel \
      android-tools e2fsprogs erofs-utils lz4 lziprecover lzop lzo unar partclone \
      dejavu-sans-fonts glibc-langpack-en

COPY --from=rust /out/bin/ /usr/local/bin/
COPY --from=rust /src/zword/skills/zword /opt/agent/skills/zword
COPY --from=ghidra /opt/ghidra /opt/ghidra
COPY --from=ghidra /opt/ghidra-mcp /opt/ghidra-mcp
COPY --from=node /opt/agent /opt/agent
COPY --from=python /opt/re-libs /opt/re-libs
COPY --from=python /opt/re-tools /opt/re-tools
COPY --from=python /opt/pwndbg /opt/pwndbg
COPY --from=native /out/ /
COPY --from=dist /out/ /opt/
COPY build/rootfs/ /

# On Linux hosts, build with your own ids so the /data bind mount is writable.
ARG UID=1000
ARG GID=1000
RUN ln -s /opt/agent/opencode /usr/local/bin/opencode \
 && ln -s /opt/agent/node_modules/.bin/rea /usr/local/bin/rea \
 && ln -s /opt/agent/node_modules/rea-agents/skills/reverse-engineer-anything /opt/agent/skills/ \
 && ln -s /opt/ghidra/ghidraRun /opt/ghidra/support/analyzeHeadless /opt/ghidra-mcp/bin/ghidra-mcp /usr/local/bin/ \
 && ln -s /opt/opengrep /opt/jadx/bin/jadx /opt/kuna/kuna /usr/local/bin/ && ln -s /opt/kaitai/bin/kaitai-struct-compiler /usr/local/bin/ksc \
 && (cd /opt/re-libs/bin && ln -s $PWD/{frida*,ROPgadget,pwn,duckdb} /usr/local/bin/) \
 && (cd /opt/re-tools/bin && ln -s $PWD/{capa,floss,ghidriff,unblob,jefferson,ubireader*} /usr/local/bin/) \
 # Plain `python3` can import the analysis libraries.
 && echo /opt/re-libs/lib/python3.15/site-packages > /usr/lib/python3.15/site-packages/re-libs.pth \
 && (getent group $GID || groupadd -g $GID agent) && useradd -m -u $UID -g $GID -p '*' agent \
 && install -d -o $UID -g $GID /data && install -d -m 700 -o $UID -g $GID /home/agent/.ssh /home/agent/.local \
 # gdb: docker's seccomp profile forbids turning ASLR off, so don't try.
 && echo 'set disable-randomization off' >> /etc/gdbinit

# REA refuses to choose between Ghidra and Kuna on its own, so name the default; calls can still ask for kuna.
ENV LANG=C.UTF-8 JAVA_HOME=/usr/lib/jvm/java-25-openjdk GHIDRA_INSTALL_DIR=/opt/ghidra \
    OPENCODE_DISABLE_MODELS_FETCH=1 REA_JADX_MCP_JAR=/opt/jadx-headless-mcp.jar \
    REA_KUNA_COMMAND=/opt/kuna/kuna REA_ANALYSIS_PROVIDER=ghidra \
    REA_BINWALK_COMMAND=/usr/bin/binwalk REA_UNBLOB_COMMAND=/usr/local/bin/unblob \
    AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1
USER agent
WORKDIR /data
VOLUME ["/data", "/home/agent/.local"]
EXPOSE 2222
ENTRYPOINT ["tini", "--", "entrypoint"]
