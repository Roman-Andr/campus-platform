FROM docker.io/pgvector/pgvector:0.8.7-pg18-trixie

# WAL-G publishes a PostgreSQL binary for Linux amd64. Pin its release digest.
RUN set -eux; \
    test "$(dpkg --print-architecture)" = amd64; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl libbrotli1 liblzo2-2 libsodium23; \
    rm -rf /var/lib/apt/lists/*; \
    curl --fail --show-error --silent --location --retry 3 \
      https://github.com/wal-g/wal-g/releases/download/v3.0.10/wal-g-pg-22.04-amd64 \
      --output /usr/local/bin/wal-g; \
    echo 'ef16ca5fc079feab65c79cfdb75d80ce0d84622a3ab25b1fd2c8a3b9f1e0d9e5  /usr/local/bin/wal-g' | sha256sum --check; \
    chmod 0755 /usr/local/bin/wal-g; \
    wal-g --version

COPY --chmod=0755 campus-walg /usr/local/bin/campus-walg
