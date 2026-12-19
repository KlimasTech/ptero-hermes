FROM ubuntu:24.04

ARG OBSIDIAN_VERSION=1.15.1

LABEL org.opencontainers.image.source="https://github.com/KlimasTech/ptero-hermes" \
      org.opencontainers.image.description="Ubuntu 24.04 + Obsidian (noVNC) + Hermes Agent dla Pterodactyla" \
      org.opencontainers.image.licenses="MIT" \
      description="Ubuntu 24.04 + Obsidian (noVNC) + Hermes Agent for Pterodactyl" \
      maintainer="kontakt@klimastech.eu.org" \
      net.unraid.docker.icon="https://raw.githubusercontent.com/NousResearch/hermes-agent/main/apps/bootstrap-installer/src-tauri/icons/128x128@2x.png"

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8 \
    HOME=/home/container HERMES_HOME=/home/container/.hermes \
    HERMES_RUNTIME_DIR=/opt/hermes-dist/tools USER=container

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl wget git gnupg jq ripgrep fd-find unzip tar xz-utils sudo \
        locales tzdata python3 python3-pip python3-venv \
        xvfb x11vnc openbox novnc websockify dbus-x11 xterm \
        fonts-dejavu-core fonts-liberation fonts-noto-core fonts-noto-color-emoji \
        libgtk-3-0 libnotify4 libnss3 libxss1 libxtst6 xdg-utils libatspi2.0-0 libuuid1 \
        libsecret-1-0 libasound2t64 libgbm1 libdrm2 libxkbcommon0 libxcomposite1 \
        libxdamage1 libxfixes3 libxrandr2 libpango-1.0-0 libcairo2 libatomic1 \
        openssh-server \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && corepack enable \
    && rm -rf /var/lib/apt/lists/*

RUN printf '%s\n' '<!DOCTYPE html>' '<html>' '<head>' '  <meta charset="utf-8">' \
      '  <meta http-equiv="refresh" content="0; url=vnc.html?autoconnect=true&resize=remote&reconnect=true&reconnect_delay=2000">' \
      '  <title>Obsidian (noVNC)</title>' '</head>' '<body>Redirecting to Obsidian...</body>' '</html>' \
      > /usr/share/novnc/index.html

# Wings zawsze startuje kontener jako uid/gid 988, wiec uzytkownik aplikacji ma to uid od poczatku:
# dzieki temu nie trzeba pozniej robic chown -R na kilku GB (to podwajalo rozmiar obrazu).
RUN groupadd -g 988 container \
    && useradd -u 988 -g 988 -m -d /home/container -s /bin/bash container \
    && mkdir -p /opt/obsidian /opt/hermes-dist/tools /run/sshd \
    && chown container:container /opt/obsidian /opt/hermes-dist /opt/hermes-dist/tools /run/sshd

USER container
WORKDIR /home/container

RUN ARCH=$(dpkg --print-architecture) \
    && if [ "$ARCH" = "arm64" ]; then OBS_FILE="obsidian-${OBSIDIAN_VERSION}-arm64.tar.gz"; \
       else OBS_FILE="obsidian-${OBSIDIAN_VERSION}.tar.gz"; fi \
    && curl -fsSL "https://github.com/obsidianmd/obsidian-releases/releases/download/v${OBSIDIAN_VERSION}/${OBS_FILE}" -o /tmp/obsidian.tar.gz \
    && tar -xzf /tmp/obsidian.tar.gz -C /opt/obsidian --strip-components=1 \
    && rm -f /tmp/obsidian.tar.gz

# Instalacja Hermes Agenta (zawsze najnowszy z main) + przeniesienie danych startowych
# (~/.hermes -> hermes-seed) w jednej warstwie, z prawami odczytu dla wszystkich.
RUN curl -fsSL https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh \
      | bash -s -- --non-interactive --skip-browser --skip-computer-use --no-gateway-service \
                   --dir /opt/hermes-dist/hermes-agent \
    && if [ -d /home/container/.local ]; then mv /home/container/.local /opt/hermes-dist/local; fi \
    && if [ -d /home/container/.hermes/tools ]; then cp -a /home/container/.hermes/tools/. /opt/hermes-dist/tools/; fi \
    && if [ -d /home/container/.hermes ]; then mv /home/container/.hermes /opt/hermes-dist/hermes-seed; fi \
    && chmod -R a+rX /opt/hermes-dist \
    && (chmod -R a+rwX /opt/hermes-dist/hermes-seed/installs 2>/dev/null || true)

USER root
RUN if [ -x /opt/hermes-dist/hermes-agent/.venv/bin/hermes ]; then ln -sf /opt/hermes-dist/hermes-agent/.venv/bin/hermes /usr/local/bin/hermes; \
    elif [ -x /opt/hermes-dist/local/bin/hermes ]; then ln -sf /opt/hermes-dist/local/bin/hermes /usr/local/bin/hermes; fi \
    && if [ -x /opt/hermes-dist/local/bin/uv ]; then ln -sf /opt/hermes-dist/local/bin/uv /usr/local/bin/uv; fi \
    && ln -sf /opt/obsidian/obsidian /usr/local/bin/obsidian \
    && test -x /usr/local/bin/hermes

COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh

USER 988:988
WORKDIR /home/container
CMD ["/bin/bash", "/entrypoint.sh"]
