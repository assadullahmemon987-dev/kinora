#!/usr/bin/env bash
# Kinora free-server setup (Ubuntu on Oracle Always Free Arm).
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" == "keys" ]]; then
  echo "LIVEKIT_API_KEY=API$(openssl rand -hex 6)"
  echo "LIVEKIT_API_SECRET=$(openssl rand -base64 36 | tr -d '/+=' | head -c 40)"
  exit 0
fi
[[ -f .env ]] || { echo "Create .env from .env.example first."; exit 1; }
set -a; source .env; set +a
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER"
fi
# Open the ports in the server's own firewall (Oracle images block them by default).
for p in 80/tcp 443/tcp 7881/tcp 3478/udp 50000:60000/udp; do
  sudo iptables -I INPUT -p "${p#*/}" --dport "${p%/*}" -j ACCEPT
done
sudo apt-get install -y iptables-persistent >/dev/null && sudo netfilter-persistent save
envsubst < livekit.yaml > livekit.rendered.yaml
sudo docker compose up -d --build
echo "Kinora is running. Check https://$API_DOMAIN/health"
