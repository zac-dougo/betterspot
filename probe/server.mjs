import { createServer } from 'node:http'
import { readFileSync } from 'node:fs'

const page = readFileSync(new URL('./index.html', import.meta.url))
const host = '127.0.0.1:8765'
createServer((request, response) => {
  if (request.headers.host !== host || request.method !== 'GET' ||
      !['/', '/callback'].includes(request.url.split('?')[0])) {
    response.writeHead(404).end()
    return
  }
  response.writeHead(200, {
    'Content-Type': 'text/html; charset=utf-8',
    'Cache-Control': 'no-store',
    'Referrer-Policy': 'no-referrer',
  }).end(page)
}).listen(8765, '127.0.0.1', () => console.log('Open http://' + host))
