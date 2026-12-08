# Serves the Kinora web app (browser version) with Caddy, which also provides
# free HTTPS and forwards API and video traffic. The web app is built ahead of
# time (deploy/web/, made by `flutter build web`), so the server needs no Flutter.
FROM caddy:2
COPY deploy/web /srv/web
COPY deploy/Caddyfile /etc/caddy/Caddyfile
