# Builds the Kinora web app (browser version) and serves it with Caddy,
# which also provides free HTTPS and forwards API and video traffic.
FROM ghcr.io/cirruslabs/flutter:stable AS build
WORKDIR /src
COPY app/ ./
RUN flutter pub get && flutter build web --release

FROM caddy:2
COPY --from=build /src/build/web /srv/web
COPY deploy/Caddyfile /etc/caddy/Caddyfile
