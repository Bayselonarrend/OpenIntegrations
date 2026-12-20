ARG DIST=deb
FROM debian:13-slim@sha256:353279db7fe205451ab3aaf24621c31ce51c344b72fc8a1e9e8003dc03833747 AS deb
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git unzip libicu76 libssl3t64 libstdc++6 zlib1g gpg \
    && rm -rf /var/lib/apt/lists/*

FROM registry.access.redhat.com/ubi9/ubi@sha256:35c93b76060e80aa3c44d2581b35e8d8bc1273e49af5fcb26de3ddf0c8d2c61c AS rpm
RUN dnf install -y git unzip libicu libstdc++ openssl-libs zlib && dnf clean all

FROM ${DIST} AS tests
ENV PATH="/opt/onescript/bin:${PATH}" LANG=C.UTF-8
ADD --checksum=sha256:9abee6d780a0c133dadb8834d90e33cdb7bd90e0c1986a73ac8082c756825e14 https://oscript.io/downloads/2_0_1/scd-lin/x64 /tmp/onescript.zip
RUN unzip -q /tmp/onescript.zip -d /opt/onescript && rm /tmp/onescript.zip \
    && chmod +x /opt/onescript/bin/oscript /opt/onescript/bin/opm \
    && oscript -version && opm install 1testrunner@1.9.2 && command -v 1testrunner
