// Small router: every endpoint lives in lib/routes.ts and goes through here.
import { createHash, randomBytes } from 'node:crypto'
import { one, sql } from './db.js'

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message) }
}
export const bad = (m: string) => new HttpError(400, m)
export const notFound = (m = 'Not found') => new HttpError(404, m)

export interface Req { method: string; path: string; query: Record<string, string>; body: any; headers: Record<string, string | undefined> }
export interface Ctx extends Req { params: Record<string, string>; userId: string | null; me(): string }
export type Handler = (c: Ctx) => Promise<unknown>
export interface Route { method: string; pattern: string; auth: boolean; handler: Handler }

export const hash = (s: string) => createHash('sha256').update(s).digest('hex')
export const token = (bytes = 32) => randomBytes(bytes).toString('base64url')

function match(pattern: string, path: string): Record<string, string> | null {
  const p = pattern.split('/').filter(Boolean), s = path.split('/').filter(Boolean)
  if (p.length !== s.length) return null
  const out: Record<string, string> = {}
  for (let i = 0; i < p.length; i++) {
    if (p[i].startsWith(':')) out[p[i].slice(1)] = decodeURIComponent(s[i])
    else if (p[i] !== s[i]) return null
  }
  return out
}

async function userFor(header?: string): Promise<string | null> {
  const t = header?.startsWith('Bearer ') ? header.slice(7) : null
  if (!t) return null
  const row = await one('select user_id from sessions where token_hash = $1', [hash(t)])
  if (!row) return null
  await sql('update users set seen_at = now() where id = $1', [row.user_id])
  return row.user_id
}

/** Handle one request. Returns status and JSON (or HTML for the invite page). */
export async function handle(routes: Route[], req: Req): Promise<{ status: number; body: unknown; html?: string }> {
  try {
    for (const r of routes) {
      if (r.method !== req.method) continue
      const params = match(r.pattern, req.path)
      if (!params) continue
      const userId = await userFor(req.headers.authorization)
      if (r.auth && !userId) throw new HttpError(401, 'Sign in first')
      const ctx: Ctx = { ...req, params, userId, me: () => userId! }
      const out = await r.handler(ctx)
      if (out && typeof out === 'object' && 'html' in (out as any)) return { status: 200, body: null, html: (out as any).html }
      return { status: 200, body: out ?? { ok: true } }
    }
    return { status: 404, body: { error: 'No such endpoint' } }
  } catch (e: any) {
    if (e instanceof HttpError) return { status: e.status, body: { error: e.message } }
    if (e?.constructor?.name === 'SMSError' || /Twilio is not configured/.test(e?.message ?? '')) return { status: 502, body: { error: e.message } }
    console.error(e)
    return { status: 500, body: { error: 'Something went wrong' } }
  }
}
