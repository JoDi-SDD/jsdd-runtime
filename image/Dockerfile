# The run image (spec 006; DEC-31, DEC-32). Bakes Claude Code and the jsdd plugin at pinned
# versions (DEC-19); the plugin lives in a root-owned, read-only seed directory.
# The target's toolchain is not written here: a late layer installs the packages listed in
# config/runtime.yaml (toolchain, spec 014, DEC-49), which scripts/build-image.sh and
# scripts/cloud-build.sh render into toolchain/. Built as is, the image has none.
FROM debian:bookworm-slim

# The pins: change them on purpose (DEC-19). The tests read them from here.
ARG CLAUDE_CODE_VERSION=2.1.322
ARG JSDD_VERSION=0.8.0

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git jq python3 bash procps uuid-runtime tini gnupg \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash runner \
 && mkdir -p /opt/claude-seed && chown runner /opt/claude-seed

USER runner
WORKDIR /home/runner

ENV DISABLE_AUTOUPDATER=1
RUN curl -fsSL https://claude.ai/install.sh | bash -s ${CLAUDE_CODE_VERSION}
ENV PATH=/home/runner/.local/bin:$PATH

# Installed as runner, so the user-scope enabledPlugins lands in runner's settings (spike 004).
RUN CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add JoDi-SDD/JoDi-SDD#v${JSDD_VERSION} \
 && CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin install jsdd@jodi-sdd \
 && test -x /opt/claude-seed/cache/jodi-sdd/jsdd/${JSDD_VERSION}/bin/jsdd

# The seed becomes root-owned, so a session cannot change it (DEC-31).
USER root
RUN chown -R root:root /opt/claude-seed && chmod -R go-w /opt/claude-seed

# The target's toolchain (spec 014): after Claude Code and the plugin, so changing it reuses
# those layers. toolchain/ is empty in the repository; the build scripts fill it in.
COPY toolchain/ /tmp/toolchain/
COPY --chmod=755 install-toolchain.sh /tmp/install-toolchain.sh
RUN /tmp/install-toolchain.sh /tmp/toolchain && rm -rf /tmp/toolchain /tmp/install-toolchain.sh

COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh

USER runner
ENV CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed \
    CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1 \
    PATH=/opt/claude-seed/cache/jodi-sdd/jsdd/${JSDD_VERSION}/bin:/home/runner/.local/bin:$PATH

ENTRYPOINT ["tini", "--", "/usr/local/bin/entrypoint.sh"]
