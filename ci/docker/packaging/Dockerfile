ARG DIST=deb
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS deb
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl ruby ruby-dev gcc make rpm file squashfs-tools \
    && gem install --no-document fpm \
    && curl -fsSL -o /tmp/appimagetool https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
    && echo "ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0  /tmp/appimagetool" | sha256sum -c \
    && mv /tmp/appimagetool /usr/local/bin/appimagetool \
    && chmod +x /usr/local/bin/appimagetool \
    && rm -rf /var/lib/apt/lists/* /tmp/*
ENV APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64

FROM oraclelinux:9@sha256:fe6f2a591face1a085f6523975410619b81252043e4c8310e76d69335b33ff1a AS rpm
RUN dnf install -y ruby ruby-devel gcc make rpm-build tar gzip which \
    && dnf clean all \
    && gem install --no-document fpm \
    && rm -rf /usr/local/share/gems/cache /tmp/*

FROM ${DIST} AS pack
WORKDIR /work
