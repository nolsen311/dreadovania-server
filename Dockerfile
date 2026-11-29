# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
#
# Every base image is pinned by multi-arch index digest, so the same line works
# for linux/amd64 and linux/arm64 (ADR 0003). Dependabot updates the digests.
# Both stages must use the same Python image: the virtualenv links to its interpreter.

FROM ghcr.io/astral-sh/uv:0.13.10@sha256:a3ea1357342c1a4bf9a0c53a3deb1b55379aefa037338d8113d5771efa01774f AS uv

# ---- build: resolve the locked dependencies into a virtualenv ----
FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7 AS build

COPY --from=uv /uv /usr/local/bin/uv

ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_PROJECT_ENVIRONMENT=/app/.venv

WORKDIR /src

# py-tegra-swizzle (through mercury-engine-data-structures) publishes no Linux arm64
# wheel, so on arm64 it is compiled from its source package (ADR 0028). Rust comes
# from Debian's signed archive, into this build stage only: the runtime image never
# has it. Its crates are pinned by the package's Cargo.lock, and the Python build
# tools by build-constraint-dependencies in pyproject.toml. amd64 uses the wheel.
ARG TARGETARCH
RUN --mount=type=cache,id=apt-cache-${TARGETARCH},target=/var/cache/apt,sharing=locked \
    --mount=type=cache,id=apt-lists-${TARGETARCH},target=/var/lib/apt/lists,sharing=locked \
    if [ "${TARGETARCH}" = "arm64" ]; then \
      rm -f /etc/apt/apt.conf.d/docker-clean \
      && apt-get update \
      && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends cargo rustc gcc libc6-dev; \
    fi

# Dependencies first, so source changes don't invalidate this layer. uv's cache keeps
# each wheel it compiles, keyed by the source package's hash, and Cargo's keeps the
# crates it downloads: a rebuild on the same machine compiles nothing it compiled
# before. Releases build without any cache (.github/workflows/release.yml).
RUN --mount=type=cache,target=/root/.cache/uv \
    --mount=type=cache,id=cargo-registry,target=/root/.cargo/registry \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    uv sync --locked --no-dev --no-install-project

COPY pyproject.toml uv.lock README.md LICENSE ./
COPY src ./src
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --locked --no-dev --no-editable

# Randovania bundles a third-party Metroid Prime 2 randomizer for Windows,
# including zlib1.dll (zlib 1.2.8, CVE-2016-9840..9843, CVE-2018-25032). Only the
# Prime 1/2 exporters use it; this server is Dread-only (ADR 0001), so it never
# runs here. Remove it rather than ignore the finding (ADR 0010, decision 7).
RUN rm -rf /app/.venv/lib/python3.13/site-packages/randovania/data/ClarisPrimeRandomizer \
 && ! find /app/.venv -type f \( -iname '*.exe' -o -iname '*.dll' \) | grep .

# ---- runtime: no build tools, no uv, no source tree ----
FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7 AS runtime

LABEL org.opencontainers.image.title="Dreadovania Server" \
      org.opencontainers.image.description="Self-hosted server for Metroid Dread Randovania seeds. Contains no game content." \
      org.opencontainers.image.source="https://github.com/nolsen311/dreadovania-server" \
      org.opencontainers.image.licenses="GPL-3.0-or-later"

# Debian publishes security fixes before the Python image is rebuilt with them, so
# apply them here: the image scan then reflects what Debian has already fixed,
# not when the base image was last rebuilt. Only the runtime stage ships.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get -y --no-install-recommends upgrade \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

RUN groupadd --system --gid 10001 dreadovania \
 && useradd --system --uid 10001 --gid dreadovania --no-create-home \
            --home-dir /nonexistent --shell /usr/sbin/nologin dreadovania \
 && install -d -o 10001 -g 10001 -m 0750 /data

COPY --from=build /app/.venv /app/.venv
COPY LICENSE SOURCE.md /usr/share/doc/dreadovania/

# The user has no home directory (/nonexistent, on a read-only filesystem), so
# libraries that keep files under it get writable folders on /tmp instead:
# sigstore keeps its trust root there when it checks an app update (ADR 0021).
ENV PATH=/app/.venv/bin:$PATH \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    DREADOVANIA_DATA_DIR=/data \
    XDG_CACHE_HOME=/tmp/cache \
    XDG_DATA_HOME=/tmp/share

USER 10001:10001
WORKDIR /data
# 8081: the front door for pairing and invites, with secure remote access (ADR 0023).
EXPOSE 8080 8081

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["python", "-m", "dreadovania.healthcheck"]

ENTRYPOINT ["python", "-m", "dreadovania"]
