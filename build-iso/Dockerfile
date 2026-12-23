FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    bash \
    ca-certificates \
    coreutils \
    dos2unix \
    findutils \
    make \
    perl \
    rsync \
    squashfs-tools \
    xorriso \
    && (apt-get install -y --no-install-recommends b3sum || true) \
    && rm -rf /var/lib/apt/lists/*

COPY repack-iso.sh /builder/repack-iso.sh
RUN dos2unix /builder/repack-iso.sh && chmod 755 /builder/repack-iso.sh

ENTRYPOINT ["/builder/repack-iso.sh"]
