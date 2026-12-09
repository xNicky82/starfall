// Vercel sends every /api/* request here; lib/routes.ts has the endpoints.
import type { VercelRequest, VercelResponse } from '@vercel/node'
import { handle } from '../lib/http.js'
import { routes } from '../lib/routes.js'

export default async function (req: VercelRequest, res: VercelResponse) {
  const url = new URL(req.url ?? '/', 'http://x')
  const query: Record<string, string> = {}
  url.searchParams.forEach((v, k) => { query[k] = v })
  const out = await handle(routes, {
    method: req.method ?? 'GET', path: url.pathname, query,
    body: typeof req.body === 'string' ? safeJSON(req.body) : req.body,
    headers: { authorization: req.headers.authorization, host: req.headers.host as string | undefined },
  })
  res.setHeader('cache-control', 'no-store')
  if (out.html !== undefined) { res.setHeader('content-type', 'text/html; charset=utf-8'); res.status(out.status).send(out.html); return }
  res.status(out.status).json(out.body)
}

function safeJSON(s: string) { try { return JSON.parse(s) } catch { return {} } }
