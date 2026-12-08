import http from 'node:http';

if (process.platform !== 'darwin') throw new Error('This endpoint must run on the Mac.');
const server = http.createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost');
  if (url.pathname !== '/' && url.pathname !== '/healthz') {
    response.writeHead(404).end();
    return;
  }
  const proof = {
    result: 'AX900 -> Mac OK',
    server: 'macOS host (not Linux guest)',
    timestamp: new Date().toISOString(),
    test: 'ax900-local-link-20261208',
  };
  console.log(JSON.stringify({ ...proof, userAgent: request.headers['user-agent'] || '' }));
  response.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  response.end(JSON.stringify(proof, null, 2) + '\n');
});
server.listen(18890, '127.0.0.1');
process.on('SIGTERM', () => server.close());
