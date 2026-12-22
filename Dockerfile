# syntax=docker/dockerfile:1
# Fedora 44: newest release whose system python is 3.14 (45 moved to 3.15).
FROM fedora:44 AS base
RUN echo -e 'install_weak_deps=False\nmax_parallel_downloads=10' >> /etc/dnf/dnf.conf

# ---- Ghidra 12.2 + GhidraMCP 2.0 ----
FROM base AS ghidra
RUN dnf -y install java-25-openjdk-devel gcc gcc-c++ make bison flex unzip python3-devel uv && dnf clean all
ADD --checksum=sha256:2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67 \
    https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip /tmp/ghidra.zip
ENV GHIDRA_INSTALL_DIR=/opt/ghidra JAVA_HOME=/usr/lib/jvm/java-25-openjdk
RUN unzip -q /tmp/ghidra.zip -d /opt && mv /opt/ghidra_12.2_PUBLIC /opt/ghidra && rm /tmp/ghidra.zip
# The release zip has no linux/arm64 decompiler: compile the natives for whatever we build on.
RUN cd /opt/ghidra/support/gradle && ./gradlew --no-daemon buildNatives
ADD https://github.com/LaurieWired/GhidraMCP.git#1e980252087b2479a21b9ca6d82d5829538651a7 /src/ghidramcp
RUN cd /src/ghidramcp/extension && /opt/ghidra/support/gradle/gradlew --no-daemon buildExtension \
 && unzip -q dist/*.zip -d /opt/ghidra/Ghidra/Extensions
# Python side: hash-locked deps from upstream's uv.lock, PyGhidra from Ghidra itself, JPype compiled
# (upstream locks 1.5.2, which predates python 3.14).
RUN cd /src/ghidramcp \
 && export UV_PROJECT_ENVIRONMENT=/opt/ghidra-mcp UV_PYTHON=/usr/bin/python3.14 UV_LINK_MODE=copy \
 && uv sync --frozen --no-dev --no-editable \
 && uv pip install --python /opt/ghidra-mcp/bin/python --no-binary jpype1 \
      --find-links /opt/ghidra/Ghidra/Features/PyGhidra/pypkg/dist jpype1==1.8.1 pyghidra==3.2.0

# ---- Rust tools, compiled from source ----
FROM base AS rust
RUN dnf -y install cargo gcc gcc-c++ make && dnf clean all
RUN cargo install --locked --root /out ast-grep@0.51.4 sd@1.0.0
# zword v0.2.4
ARG ZWORD_COMMIT=69f50a754054c14f872a3b67f9b99d01ebb9d85f
ADD https://github.com/sai2fast/zword.git#69f50a754054c14f872a3b67f9b99d01ebb9d85f /src/zword
# zword is one huge crate: compiling it peaks around 6 GB with JOBS=2, and more threads may need more.
# It only starts once Ghidra's C++ is done (the COPY forces that order).
COPY --from=ghidra /opt/ghidra/LICENSE /tmp/
ARG JOBS=2
RUN ZWORD_BUILD_COMMIT=$ZWORD_COMMIT cargo install -j $JOBS --locked --root /out --path /src/zword --bin zword --bin zword-mcp

# ---- opencode, ponytail, REA ----
FROM base AS node
RUN dnf -y install nodejs24 nodejs24-npm nodejs24-bin nodejs24-npm-bin && dnf clean all
WORKDIR /opt/agent
COPY build/npm/ ./
# Exact versions + sha512 from the lockfile, no install scripts run, registry signatures and provenance checked.
RUN npm ci --ignore-scripts --no-fund --no-audit && npm audit signatures
# Skipping opencode's postinstall also avoids it picking an AVX2-only binary from the build machine's CPU.
RUN case $(uname -m) in x86_64) p=linux-x64-baseline;; aarch64) p=linux-arm64;; *) echo "unsupported arch"; exit 1;; esac \
 && mv node_modules/@opencode/cli-$p/bin/opencode ./opencode && rm -rf node_modules/@opencode

# ---- Final image ----
FROM base
RUN dnf -y install \
      openssh-server openssh-clients xorg-x11-xauth tini tmux \
      java-25-openjdk-devel python3 python3-devel python3-pip uv ruff nodejs24 nodejs24-npm nodejs24-bin nodejs24-npm-bin \
      gcc gcc-c++ clang clang-tools-extra lld llvm make cmake ninja-build meson autoconf automake libtool pkgconf-pkg-config \
      bison flex gettext patch ccache nasm libasan libubsan glibc-static \
      rust cargo clippy rustfmt rust-src rust-analyzer \
      gdb lldb valgrind strace ltrace rizin radare2 binutils elfutils patchelf upx yara binwalk hexyl qemu-user \
      emacs-nw vim-enhanced nano less man-db git git-lfs gh curl /usr/bin/wget rsync socat nmap-ncat iproute bind-utils \
      ripgrep fd-find fzf jq yq bat tree git-delta hyperfine tree-sitter-cli ctags ShellCheck shfmt just entr sqlite \
      file which diffutils findutils procps-ng unzip zip /usr/bin/7z xz zstd bzip2 cpio squashfs-tools \
      dejavu-sans-fonts glibc-langpack-en \
 && dnf clean all

COPY --from=rust /out/bin/ /usr/local/bin/
COPY --from=rust /src/zword/skills/zword /opt/agent/skills/zword
COPY --from=ghidra /opt/ghidra /opt/ghidra
COPY --from=ghidra /opt/ghidra-mcp /opt/ghidra-mcp
COPY --from=node /opt/agent /opt/agent
COPY build/rootfs/ /

# On Linux hosts, build with your own ids so the /data bind mount is writable.
ARG UID=1000
ARG GID=1000
RUN ln -s /opt/agent/opencode /usr/local/bin/opencode \
 && ln -s /opt/agent/node_modules/.bin/rea /usr/local/bin/rea \
 && ln -s /opt/agent/node_modules/rea-agents/skills/reverse-engineer-anything /opt/agent/skills/ \
 && ln -s /opt/ghidra/ghidraRun /opt/ghidra/support/analyzeHeadless /opt/ghidra-mcp/bin/ghidra-mcp /usr/local/bin/ \
 && (getent group $GID || groupadd -g $GID agent) && useradd -m -u $UID -g $GID -p '*' agent \
 && install -d -o $UID -g $GID /data && install -d -m 700 -o $UID -g $GID /home/agent/.ssh /home/agent/.local \
 # gdb: docker's seccomp profile forbids turning ASLR off, so don't try.
 && echo 'set disable-randomization off' >> /etc/gdbinit

ENV LANG=C.UTF-8 JAVA_HOME=/usr/lib/jvm/java-25-openjdk GHIDRA_INSTALL_DIR=/opt/ghidra \
    OPENCODE_DISABLE_MODELS_FETCH=1
USER agent
WORKDIR /data
VOLUME ["/data", "/home/agent/.local"]
EXPOSE 2222
ENTRYPOINT ["tini", "--", "entrypoint"]
