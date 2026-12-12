# The Rust local server is a separate process and image. No browser, Rust
# toolchain or Firecrawl code is shipped inside a Flutter or sandbox build.
FROM rust:1.100.1-bookworm AS build
RUN apt-get update && apt-get install -y --no-install-recommends clang libclang-dev cmake \
    && rm -rf /var/lib/apt/lists/*
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/build/firecrawl,sharing=locked \
    CARGO_TARGET_DIR=/build/firecrawl \
    cargo install --locked --jobs 2 --root /out --version '=0.1.1' firecrawl-local

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates chromium curl fonts-liberation fonts-noto-cjk tini \
    && rm -rf /var/lib/apt/lists/* && useradd --create-home --uid 10001 fc
COPY --from=build /out/bin/firecrawl-local /usr/local/bin/firecrawl-local
ENV FIRECRAWL_CLOUD=off FIRECRAWL_LOCAL_BROWSER=always FIRECRAWL_CHROME_PATH=/usr/bin/chromium
USER fc
# Never let injected proxy variables move target resolution outside the
# local server's public-address guard.
ENTRYPOINT ["tini", "--", "env", "-u", "HTTP_PROXY", "-u", "HTTPS_PROXY", "-u", "ALL_PROXY", "-u", "http_proxy", "-u", "https_proxy", "-u", "all_proxy"]
CMD ["firecrawl-local", "serve", "--host", "0.0.0.0", "--port", "3002"]
