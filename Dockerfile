# DukeBoxarr server: a jukebox with no screen, playing on Plex players, with
# a web console on port 47474 (also the port DukeBoxarr wallboxes pair with).
#   docker build -t dukeboxarr .
# See README.md (Docker) for running it.

ARG FLUTTER_VERSION=3.47.7

# ---- build: the web console (Flutter web) and the server (plain Dart) ----
FROM debian:bookworm-slim AS build
ARG FLUTTER_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends git curl ca-certificates unzip xz-utils \
 && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git /flutter
ENV PATH=/flutter/bin:$PATH
RUN flutter config --no-analytics --no-cli-animations \
 && flutter precache --web --no-android --no-ios --no-linux --no-windows --no-macos
WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get
COPY server/pubspec.yaml server/pubspec.yaml
COPY analysis_options.yaml ./
COPY web web
COPY lib lib
COPY bin bin
COPY tool/build_server.sh tool/build_server.sh
ARG VERSION=
RUN flutter build web --release --no-web-resources-cdn \
 && bash tool/build_server.sh /out/dukeboxarr-server "${VERSION}" \
 && cp -r build/web /out/web

# ---- run ----
FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates tzdata \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /out /app
ENV DUKEBOXARR_DATA=/data \
    DUKEBOXARR_WEB=/app/web
VOLUME /data
# 47474/tcp: web console + wallboxes; 47475/udp: wallboxes finding the server
EXPOSE 47474/tcp 47475/udp
STOPSIGNAL SIGTERM
ENTRYPOINT ["/app/dukeboxarr-server"]
