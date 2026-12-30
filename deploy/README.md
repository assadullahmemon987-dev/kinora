# Free server setup (Oracle Cloud Always Free)

This runs Kinora's video server for $0 a month on one Oracle Always Free Arm server.

## Steps

1. Create an Oracle Cloud account (Always Free). Oracle usually asks for a card to verify you; Always Free resources are not charged.
2. Create a compute instance: shape **VM.Standard.A1.Flex**, 2 OCPUs, 12 GB memory, Ubuntu 24.04. If your region says "out of capacity", try again later.
3. In the instance's subnet **Security List**, add ingress rules: TCP 80, 443, 7881 and UDP 3478, 30000-40000, 50000-60000 from 0.0.0.0/0.
4. Get three free web addresses pointing to the server's public IP (for example from DuckDNS): one for video, one for the API, one for TURN.
5. Copy the Kinora package (`kinora-server.tar.gz`, made with `deploy/package.sh`) to the server and run:
   ```
   tar xzf kinora-server.tar.gz && cd kinora/deploy && ./setup.sh <your-duckdns-name>
   ```
6. In the app's settings, set the server address to `https://<API_DOMAIN>`.

## Updating

On the server, get the newest package and run the setup again. Classes, students and files are kept. Do this when no class is running:

```
curl -fL https://github.com/assadullahmemon987-dev/kinora/releases/latest/download/kinora-server.tar.gz | tar xz && cd kinora/deploy && ./setup.sh
```

## Keeping it free

- Run classes back to back, never two at once.
- Teacher video is capped at about 540p and students join with cameras off (done in the app).
- Oracle includes 10 TB of outgoing data a month; 4 daily 2-hour classes of 100 students is estimated at about 6.5 TB.

## Backups

The server keeps a copy of all classes and teacher accounts for each of the last 14 days in `/data/backups`
(volume `kinora_data`). If the main file is damaged, it is set aside and the newest copy is used by itself.
These copies are on the same server, so teachers should also use **Save backup** in the app
(Teacher account). The Windows app saves one in Documents every day. To move to a new server, make a
teacher account there and use **Restore a backup**. Uploaded files are not part of a backup.
