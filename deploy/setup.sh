#!/usr/bin/env bash
# Kinora free-server setup (Ubuntu 24.04 on Oracle Always Free).
# Usage:  ./setup.sh <duckdns-name>
# Example: ./setup.sh mehranphysics
#   -> website/API:  https://mehranphysics.duckdns.org
#   -> video:        https://mehranphysics-video.duckdns.org
set -euo pipefail
cd "$(dirname "$0")"

NAME="${1:-}"
if [[ ! -f .env ]]; then
  [[ -n "$NAME" ]] || { echo "Usage: ./setup.sh <your-duckdns-name>"; exit 1; }
  KEY="API$(openssl rand -hex 6)"
  SECRET="$(openssl rand -base64 48 | tr -d '/+=' | head -c 40)"
  cat > .env <<ENV
LIVEKIT_API_KEY=$KEY
LIVEKIT_API_SECRET=$SECRET
API_DOMAIN=$NAME.duckdns.org
LIVEKIT_DOMAIN=$NAME-video.duckdns.org
TURN_DOMAIN=$NAME-video.duckdns.org
ENV
  chmod 600 .env
fi
set -a; source .env; set +a

echo "==> Installing tools"
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl gettext-base iptables-persistent >/dev/null
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sudo sh
fi

echo "==> Opening ports in the server firewall"
for p in 80/tcp 443/tcp 7881/tcp 3478/udp 30000:40000/udp 50000:60000/udp; do
  sudo iptables -C INPUT -p "${p#*/}" --dport "${p%/*}" -j ACCEPT 2>/dev/null \
    || sudo iptables -I INPUT 5 -p "${p#*/}" --dport "${p%/*}" -j ACCEPT 2>/dev/null \
    || sudo iptables -I INPUT -p "${p#*/}" --dport "${p%/*}" -j ACCEPT
done
sudo netfilter-persistent save >/dev/null

echo "==> Starting Kinora"
envsubst < livekit.yaml > livekit.rendered.yaml
sudo docker compose up -d --build
# A changed livekit.yaml is only read when the video server starts.
sudo docker compose restart livekit

echo
echo "Kinora is starting. In 1-2 minutes open: https://$API_DOMAIN"
echo "Server address for the apps' Settings:   https://$API_DOMAIN"
