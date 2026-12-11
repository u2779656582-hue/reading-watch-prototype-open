import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { networkInterfaces } from 'node:os';

const port = Number(process.env.READING_PREVIEW_PORT || 8080);
const files = new Map([
  ['/', ['index.html', 'text/html; charset=utf-8']],
  ['/preview.mjs', ['preview.mjs', 'text/javascript; charset=utf-8']],
  ['/timer.mjs', ['timer.mjs', 'text/javascript; charset=utf-8']],
]);

http.createServer(async (req, res) => {
  const file = files.get(req.url);
  if (!file || req.method !== 'GET') {
    res.writeHead(404).end();
    return;
  }
  try {
    const body = await readFile(new URL(file[0], import.meta.url));
    res.writeHead(200, { 'Content-Type': file[1], 'Cache-Control': 'no-store' }).end(body);
  } catch {
    res.writeHead(500).end();
  }
}).listen(port, '0.0.0.0', () => {
  console.log(`PC: http://localhost:${port}`);
  for (const address of Object.values(networkInterfaces()).flat()) {
    if (address?.family === 'IPv4' && !address.internal) console.log(`iPhone: http://${address.address}:${port}`);
  }
});
