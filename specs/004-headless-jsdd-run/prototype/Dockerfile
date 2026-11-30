# Spike 004 prototype image (throwaway). Bakes Claude Code and the jsdd plugin
# at pinned versions; the plugin lives in a read-only seed dir (ND-03, Q3).
# Also carries the test bed's toolchain: Java 25 (Temurin) for sample-crm's ./mvnw.
FROM debian:bookworm-slim

ARG CLAUDE_CODE_VERSION=2.1.322
ARG JSDD_REF=v0.7.11
ARG JSDD_VERSION=0.7.11

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git jq python3 bash procps uuid-runtime tini gnupg \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public \
      | gpg --dearmor -o /usr/share/keyrings/adoptium.gpg \
 && echo "deb [signed-by=/usr/share/keyrings/adoptium.gpg] https://packages.adoptium.net/artifactory/deb bookworm main" \
      > /etc/apt/sources.list.d/adoptium.list \
 && apt-get update && apt-get install -y --no-install-recommends gh temurin-25-jdk \
 && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash runner \
 && mkdir -p /opt/claude-seed && chown runner /opt/claude-seed

USER runner
WORKDIR /home/runner

RUN curl -fsSL https://claude.ai/install.sh | bash -s ${CLAUDE_CODE_VERSION}
ENV PATH=/home/runner/.local/bin:$PATH \
    DISABLE_AUTOUPDATER=1

RUN CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add JoDi-27/jodi-sdd#${JSDD_REF} \
 && CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin install jsdd@jodi-sdd \
 && find /opt/claude-seed -maxdepth 4 -type d | sort \
 && test -x /opt/claude-seed/cache/jodi-sdd/jsdd/${JSDD_VERSION}/bin/jsdd

ENV CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed \
    CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1 \
    PATH=/opt/claude-seed/cache/jodi-sdd/jsdd/${JSDD_VERSION}/bin:/home/runner/.local/bin:$PATH

COPY --chown=runner entrypoint.sh /usr/local/bin/entrypoint.sh
ENTRYPOINT ["tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["run"]
