# syntax=docker/dockerfile:1

FROM debian:bookworm-slim AS base-os

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        coreutils \
        gawk \
        grep \
        gzip \
        iproute2 \
        openssl \
        sed \
        tar \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -g 10001 wgadmin \
    && useradd -u 10001 -g 10001 -m -d /home/wgadmin -s /bin/bash wgadmin

WORKDIR /srv/app

FROM base-os AS test-os

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bats \
        diffutils \
        findutils \
        python3 \
        shellcheck \
    && rm -rf /var/lib/apt/lists/*

FROM test-os AS test

COPY bin/ /srv/app/bin/
COPY lib/ /srv/app/lib/
COPY install.sh /srv/app/install.sh
COPY .gitignore .dockerignore Dockerfile README.md CHANGELOG.md CONTRIBUTING.md /srv/app/
COPY docs/ /srv/app/docs/
COPY scripts/ /srv/app/scripts/
COPY tests/ /srv/app/tests/

RUN chmod 755 /srv/app/bin/wgadmin /srv/app/install.sh /srv/app/tests/run_quality_gate.sh /srv/app/scripts/run-tests.sh \
    && chmod 644 /srv/app/lib/*.sh \
    && ln -sf /srv/app/bin/wgadmin /usr/local/bin/wgadmin

ENV HOME=/tmp/wgadmin_home
ENV TMPDIR=/tmp
ENV WGADMIN_NO_CLEAR=1
ENV WGADMIN_NO_PAUSE=1

USER 10001:10001

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD ["/usr/local/bin/wgadmin", "--version"]

CMD ["/srv/app/tests/run_quality_gate.sh"]

FROM base-os AS prod

COPY bin/ /srv/app/bin/
COPY lib/ /srv/app/lib/

RUN chmod 755 /srv/app/bin/wgadmin \
    && chmod 644 /srv/app/lib/*.sh \
    && ln -sf /srv/app/bin/wgadmin /usr/local/bin/wgadmin

ENV HOME=/tmp/wgadmin_home
ENV TMPDIR=/tmp
ENV WGADMIN_ENV=pro

USER 10001:10001

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD ["/usr/local/bin/wgadmin", "--version"]

ENTRYPOINT ["/usr/local/bin/wgadmin"]
