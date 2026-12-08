import { createApp } from './app.js';
import { FileStore } from './files.js';

const { LIVEKIT_API_KEY, LIVEKIT_API_SECRET, LIVEKIT_URL, PORT = 3000 } = process.env;
if (!LIVEKIT_API_KEY || !LIVEKIT_API_SECRET || !LIVEKIT_URL) {
  console.error('Set LIVEKIT_API_KEY, LIVEKIT_API_SECRET and LIVEKIT_URL.');
  process.exit(1);
}
const files = new FileStore();
setInterval(() => files.cleanup().catch(console.error), 3600e3);
createApp({ apiKey: LIVEKIT_API_KEY, apiSecret: LIVEKIT_API_SECRET, livekitUrl: LIVEKIT_URL, files })
  .listen(PORT, () => console.log(`Kinora server on :${PORT}`));
