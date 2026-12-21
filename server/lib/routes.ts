// Every Starfall endpoint. JSON in, JSON out, all under /api.
import { hash, token, bad, notFound, HttpError, Route, Ctx } from './http.js'
import { sql, one, Row } from './db.js'
import { getSMS, push } from './outside.js'

// ---------------------------------------------------------------- shapes

const pair = (x: string, y: string) => (x < y ? [x, y] : [y, x])

/** Who someone is to you: friends, a request either way, or nothing. */
async function relation(me: string, them: string): Promise<'friends' | 'incoming' | 'outgoing' | null> {
  const [a, b] = pair(me, them)
  const f = await one('select status, requester from friendships where a = $1 and b = $2', [a, b])
  if (!f) return null
  if (f.status === 'accepted') return 'friends'
  return f.requester === me ? 'outgoing' : 'incoming'
}

/** A person as someone else sees them. Strangers get a first name and colours; friends get the rest. */
function profile(u: Row, rel: string | null) {
  const friend = rel === 'friends'
  const soul = u.soul ? { ...u.soul } : null
  if (soul && !friend) delete soul.basics
  // never a blank name: the account's, else the one on their orb
  const name = String(u.name || u.soul?.fullName || u.soul?.name || '').trim()
  return {
    id: u.id, username: u.username, name: friend ? name : name.split(' ')[0],
    soul, photo: friend ? u.photo ?? null : null, relation: rel,
    // friends know each other's OUI, so your board can tell a friend's board from a stranger's
    ...(friend && u.oui_token ? { oui: u.oui_token } : {}),
  }
}
async function profiles(me: string, rows: Row[]) {
  return Promise.all(rows.map(async u => profile(u, await relation(me, u.id))))
}
function mine(u: Row) {
  return { id: u.id, username: u.username, name: u.name, soul: u.soul, photo: u.photo, oui: u.oui_token }
}

// ---------------------------------------------------------------- checks

function phoneOf(v: unknown): string {
  const p = String(v ?? '').replace(/[^\d+]/g, '')
  if (!/^\+[1-9]\d{7,14}$/.test(p)) throw bad('That number needs its country code, like +1 416 555 0100')
  return p
}
function usernameOf(v: unknown): string {
  const u = String(v ?? '').trim().replace(/^@/, '').toLowerCase()
  if (!/^[a-z0-9_.]{3,20}$/.test(u)) throw bad('Usernames are 3 to 20 letters, numbers, dots or underscores')
  return u
}
const uuidRe = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
function idOf(v: unknown): string {
  const s = String(v ?? '')
  if (!uuidRe.test(s)) throw notFound()
  return s
}
async function user(id: string): Promise<Row> {
  const u = await one('select * from users where id = $1', [id])
  if (!u) throw notFound('No such person')
  return u
}
async function member(threadId: string, me: string) {
  if (!uuidRe.test(threadId) || !(await one('select 1 from thread_members where thread_id = $1 and user_id = $2', [threadId, me])))
    throw notFound('No such conversation')
}

// ---------------------------------------------------------------- distance

function meters(aLat: number, aLng: number, bLat: number, bLng: number) {
  const r = 6371000, t = Math.PI / 180
  const dLat = (bLat - aLat) * t, dLng = (bLng - aLng) * t
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(aLat * t) * Math.cos(bLat * t) * Math.sin(dLng / 2) ** 2
  return 2 * r * Math.asin(Math.sqrt(h))
}
/** Degrees clockwise from north, from a toward b. */
function bearing(aLat: number, aLng: number, bLat: number, bLng: number) {
  const t = Math.PI / 180, y = Math.sin((bLng - aLng) * t) * Math.cos(bLat * t)
  const x = Math.cos(aLat * t) * Math.sin(bLat * t) - Math.sin(aLat * t) * Math.cos(bLat * t) * Math.cos((bLng - aLng) * t)
  return (Math.atan2(y, x) / t + 360) % 360
}
/** Strangers never get an exact distance: only a band. */
function band(m: number) { return m < 150 ? 'very close' : m < 600 ? 'close' : m < 1500 ? 'nearby' : 'around' }
function ouiBand(rssi: number) { return rssi > -55 ? 'right here' : rssi > -72 ? 'very close' : 'close' }

// ---------------------------------------------------------------- push helpers

// Keep extended emoji intact and bound even a single huge combining sequence.
function preview(text: string, limit: number) {
  const line = text.replace(/[\s\p{Cc}]+/gu, ' ').trim()
  let result = '', count = 0
  for (const { segment } of new Intl.Segmenter().segment(line)) {
    if (++count > limit || result.length + segment.length > 400) return result.trimEnd() + '…'
    result += segment
  }
  return result
}

async function messageDistance(sender: string, recipient: string) {
  // Group members aren't necessarily friends with one another.
  const unavailable = 'Distance unavailable'
  if (await relation(sender, recipient) !== 'friends') return unavailable
  const rows = await sql(`select lat, lng from users where id in ($1, $2)
                          and lat is not null and lng is not null
                          and located_at between now() - interval '5 minutes' and now()`, [sender, recipient])
  if (rows.length !== 2) return unavailable
  const [a, b] = rows
  const m = Math.round(meters(a.lat, a.lng, b.lat, b.lng))
  if (!Number.isFinite(m)) return unavailable
  return m < 1000 ? `${m} m away` : `${Math.round(m / 100) / 10} km away`
}

async function notify(userId: string, title: string, body: string, data: Record<string, unknown>, thread?: string, subtitle?: string) {
  const u = await one('select apns_token, apns_env from users where id = $1', [userId])
  if (u?.apns_token) await push({ token: u.apns_token, env: u.apns_env, title, subtitle, body, thread, data })
}

// ---------------------------------------------------------------- routes

const r = (method: string, pattern: string, handler: (c: Ctx) => Promise<unknown>, auth = true): Route => ({ method, pattern, auth, handler })

export const routes: Route[] = [
  // --- sign in with a text code
  r('POST', '/api/auth/start', async c => {
    await getSMS().send(phoneOf(c.body?.phone))
    return { sent: true }
  }, false),

  r('POST', '/api/auth/verify', async c => {
    const phone = phoneOf(c.body?.phone)
    if (!(await getSMS().check(phone, String(c.body?.code ?? '').trim()))) throw bad("That code didn't match. Try again or send a new one.")
    const ph = hash(phone)
    let u = await one('select * from users where phone_hash = $1', [ph])
    if (!u) u = await one('insert into users (phone_hash) values ($1) returning *', [ph])
    const t = token()
    await sql('insert into sessions (token_hash, user_id) values ($1, $2)', [hash(t), u!.id])
    return { token: t, me: mine(u!), isNew: !u!.soul }
  }, false),

  r('POST', '/api/auth/signout', async c => {
    await sql('update users set apns_token = null where id = $1', [c.me()])
    await sql('delete from sessions where token_hash = $1', [hash(c.headers.authorization!.slice(7))])
  }),

  // --- you
  r('GET', '/api/me', async c => mine(await user(c.me()))),

  r('PUT', '/api/me', async c => {
    const b = c.body ?? {}
    if (b.username !== undefined) {
      const u = usernameOf(b.username)
      const taken = await one('select id from users where username = $1 and id <> $2', [u, c.me()])
      if (taken) throw new HttpError(409, `@${u} is taken`)
      await sql('update users set username = $1 where id = $2', [u, c.me()])
    }
    // a blank name or an empty soul never replaces a real one (a phone that lost its save, onboarding replayed)
    const cur = b.name !== undefined || b.soul !== undefined ? await user(c.me()) : null
    const blank = (s: any) => !s || (!String(s.name ?? '').trim() && Object.keys(s.interests ?? {}).length === 0)
    if (b.name !== undefined) {
      const n = String(b.name ?? '').trim().slice(0, 60)
      if (n || !cur?.name) await sql('update users set name = $1 where id = $2', [n, c.me()])
    }
    if (b.soul !== undefined) {
      if (JSON.stringify(b.soul).length > 64_000) throw bad('Profile is too large')
      if (!blank(b.soul) || blank(cur?.soul)) await sql('update users set soul = $1 where id = $2', [b.soul, c.me()])
    }
    if (b.photo !== undefined) {
      if (b.photo !== null && (typeof b.photo !== 'string' || b.photo.length > 400_000)) throw bad('Photo is too large')
      await sql('update users set photo = $1 where id = $2', [b.photo, c.me()])
    }
    return mine(await user(c.me()))
  }),

  // Apple requires a way to delete your account from inside the app.
  r('DELETE', '/api/me', async c => { await sql('delete from users where id = $1', [c.me()]) }),

  r('PUT', '/api/me/push', async c => {
    const t = c.body?.token ? String(c.body.token).replace(/[^0-9a-f]/gi, '') : null
    if (t) await sql('update users set apns_token = null where apns_token = $1 and id <> $2', [t, c.me()])
    await sql('update users set apns_token = $1, apns_env = $2 where id = $3', [t, c.body?.env === 'sandbox' ? 'sandbox' : 'production', c.me()])
  }),

  r('PUT', '/api/me/oui', async c => {
    const t = c.body?.token ? String(c.body.token).toLowerCase() : null
    if (t !== null && !/^[0-9a-f]{16}$/.test(t)) throw bad('Not an OUI token')
    if (t) await sql('update users set oui_token = null where oui_token = $1 and id <> $2', [t, c.me()])
    await sql('update users set oui_token = $1 where id = $2', [t, c.me()])
  }),

  r('GET', '/api/usernames/:name', async c => {
    const u = usernameOf(c.params.name)
    const taken = await one('select id from users where username = $1 and id <> $2', [u, c.me()])
    return { username: u, available: !taken }
  }),

  // --- finding people
  r('GET', '/api/users/search', async c => {
    const q = String(c.query.q ?? '').trim().replace(/^@/, '').toLowerCase()
    if (q.length < 2) return { people: [] }
    const rows = await sql(`select * from users where id <> $1 and soul is not null and (username like $2 or lower(name) like $3)
                            order by username = $4 desc, username limit 20`, [c.me(), q.replace(/[%_]/g, '') + '%', '%' + q.replace(/[%_]/g, '') + '%', q])
    return { people: await profiles(c.me(), rows) }
  }),

  r('GET', '/api/users/:id', async c => profile(await user(idOf(c.params.id)), await relation(c.me(), idOf(c.params.id)))),

  // Your contacts, as hashes of their phone numbers in +E.164 form. The server never sees the numbers.
  r('POST', '/api/contacts', async c => {
    const hashes = (Array.isArray(c.body?.hashes) ? c.body.hashes : []).filter((h: unknown) => typeof h === 'string' && /^[0-9a-f]{64}$/.test(h)).slice(0, 2000)
    if (!hashes.length) return { people: [] }
    const rows = await sql('select * from users where phone_hash = any($1) and id <> $2 and soul is not null', [hashes, c.me()])
    return { people: await profiles(c.me(), rows) }
  }),

  // --- friends
  r('GET', '/api/friends', async c => {
    const rows = await sql(`select u.*, f.status, f.requester from friendships f
                            join users u on u.id = case when f.a = $1 then f.b else f.a end
                            where f.a = $1 or f.b = $1 order by f.created_at`, [c.me()])
    const out = { friends: [] as unknown[], incoming: [] as unknown[], outgoing: [] as unknown[] }
    for (const u of rows) {
      const rel = u.status === 'accepted' ? 'friends' : u.requester === c.me() ? 'outgoing' : 'incoming'
      ;(rel === 'friends' ? out.friends : rel === 'incoming' ? out.incoming : out.outgoing).push(profile(u, rel))
    }
    return out
  }),

  // Ask to be friends. If they already asked you, you're friends now.
  r('POST', '/api/friends/:id/request', async c => {
    const them = idOf(c.params.id)
    if (them === c.me()) throw bad("That's you")
    const u = await user(them)
    const [a, b] = pair(c.me(), them)
    const rel = await relation(c.me(), them)
    const meRow = await user(c.me())
    if (rel === 'incoming') {
      await sql(`update friendships set status = 'accepted' where a = $1 and b = $2`, [a, b])
      await notify(them, meRow.name || 'Starfall', 'You are friends now', { kind: 'friend', id: c.me() })
    } else if (!rel) {
      await sql('insert into friendships (a, b, requester) values ($1, $2, $3) on conflict do nothing', [a, b, c.me()])
      await notify(them, meRow.name || 'Starfall', 'wants to be friends', { kind: 'request', id: c.me() })
    }
    return profile(u, await relation(c.me(), them))
  }),

  r('POST', '/api/friends/:id/accept', async c => {
    const them = idOf(c.params.id)
    if ((await relation(c.me(), them)) !== 'incoming') throw bad('No request from them')
    const [a, b] = pair(c.me(), them)
    await sql(`update friendships set status = 'accepted' where a = $1 and b = $2`, [a, b])
    const meRow = await user(c.me())
    await notify(them, meRow.name || 'Starfall', 'You are friends now', { kind: 'friend', id: c.me() })
    return profile(await user(them), 'friends')
  }),

  // Decline a request, cancel yours, or unfriend: all the same thing.
  r('DELETE', '/api/friends/:id', async c => {
    const [a, b] = pair(c.me(), idOf(c.params.id))
    await sql('delete from friendships where a = $1 and b = $2', [a, b])
  }),

  // --- invite links
  r('POST', '/api/invites', async c => {
    let row = await one('select code from invites where user_id = $1', [c.me()])
    if (!row) row = await one('insert into invites (code, user_id) values ($1, $2) returning code', [token(6), c.me()])
    const base = process.env.PUBLIC_URL ?? `https://${c.headers.host ?? 'starfall.app'}`
    return { code: row!.code, url: `${base}/i/${row!.code}` }
  }),

  r('POST', '/api/invites/:code/redeem', async c => {
    const inv = await one('select user_id from invites where code = $1', [c.params.code])
    if (!inv) throw notFound('That invite has expired')
    if (inv.user_id === c.me()) throw bad("That's your own invite")
    const [a, b] = pair(c.me(), inv.user_id)
    await sql(`insert into friendships (a, b, requester, status) values ($1, $2, $3, 'accepted')
               on conflict (a, b) do update set status = 'accepted'`, [a, b, inv.user_id])
    const meRow = await user(c.me())
    await notify(inv.user_id, meRow.name || 'Starfall', 'joined you on Starfall', { kind: 'friend', id: c.me() })
    return profile(await user(inv.user_id), 'friends')
  }),

  // --- who's near: OUIs first, the phone's rough location as a backup
  r('POST', '/api/presence', async c => {
    const me = c.me(), b = c.body ?? {}
    const lat = Number(b.lat), lng = Number(b.lng)
    const located = typeof b.lat === 'number' && typeof b.lng === 'number' && Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180
    // kept precise so friends can walk to each other; nobody is ever sent these numbers, only a distance and a direction
    // Older clients resend a fix for up to ten minutes without a timestamp.
    const now = Date.now() / 1000
    const fixTime = Number.isFinite(b.fixTime) && b.fixTime > 0 && b.fixTime <= now + 30
      ? Math.min(now, b.fixTime) : now - 600
    if (located) await sql('update users set lat = $1, lng = $2, located_at = to_timestamp($4) where id = $3', [Math.round(lat * 1e5) / 1e5, Math.round(lng * 1e5) / 1e5, me, fixTime])
    const found = new Map<string, { u: Row; via: string; near: string; order: number }>()
    const ouis = (Array.isArray(b.ouis) ? b.ouis : []).slice(0, 40)
    const tokens = ouis.map((o: any) => String(o?.token ?? '').toLowerCase()).filter((t: string) => /^[0-9a-f]{16}$/.test(t))
    if (tokens.length) {
      for (const u of await sql('select * from users where oui_token = any($1) and id <> $2 and soul is not null', [tokens, me])) {
        const rssi = Number(ouis.find((o: any) => String(o.token).toLowerCase() === u.oui_token)?.rssi ?? -80)
        found.set(u.id, { u, via: 'oui', near: ouiBand(rssi), order: -rssi })
      }
    }
    if (located) {
      const d = 0.03 // about 3 km of latitude
      const rows = await sql(`select * from users where id <> $1 and soul is not null and located_at > now() - interval '15 minutes'
                              and lat between $2 and $3 and lng between $4 and $5 limit 60`,
                             [me, lat - d, lat + d, lng - d / Math.max(0.2, Math.cos(lat * Math.PI / 180)), lng + d / Math.max(0.2, Math.cos(lat * Math.PI / 180))])
      for (const u of rows) {
        if (found.has(u.id)) continue
        const m = meters(lat, lng, u.lat, u.lng)
        if (m < 3000) found.set(u.id, { u, via: 'location', near: band(m), order: 1000 + m })
      }
    }
    const list = [...found.values()].sort((x, y) => x.order - y.order).slice(0, 30)
    // friends: how far and which way, from wherever you last were (live while the app is open, every few hundred metres otherwise)
    const here = located ? { lat, lng } : await one('select lat, lng from users where id = $1 and lat is not null', [me])
    const friends = []
    if (here) {
      const rows = await sql(`select u.id, u.lat, u.lng, extract(epoch from now() - u.located_at)::int as ago from friendships f
                              join users u on u.id = case when f.a = $1 then f.b else f.a end
                              where (f.a = $1 or f.b = $1) and f.status = 'accepted' and u.lat is not null
                              and u.located_at > now() - interval '24 hours'`, [me])
      for (const u of rows) friends.push({ id: u.id, m: Math.round(meters(here.lat, here.lng, u.lat, u.lng)), bearing: Math.round(bearing(here.lat, here.lng, u.lat, u.lng)), ago: u.ago })
    }
    return { friends, people: await Promise.all(list.map(async f => ({ ...profile(f.u, await relation(me, f.u.id)), via: f.via, near: f.near }))) }
  }),

  // --- conversations
  r('GET', '/api/threads', async c => {
    const me = c.me()
    const rows = await sql(`select t.id, t.title, t.updated_at, tm.last_read from threads t
                            join thread_members tm on tm.thread_id = t.id and tm.user_id = $1
                            order by t.updated_at desc limit 50`, [me])
    const out = []
    for (const t of rows) {
      const members = await sql(`select u.*, tm.last_read as read_at from thread_members tm join users u on u.id = tm.user_id
                                 where tm.thread_id = $1 and tm.user_id <> $2`, [t.id, me])
      const last = await one('select sender, body, created_at from messages where thread_id = $1 order by created_at desc limit 1', [t.id])
      out.push({
        id: t.id, title: t.title, updatedAt: t.updated_at,
        members: await profiles(me, members),
        readBy: Object.fromEntries(members.map(m => [m.id, m.read_at])),
        last: last ? { sender: last.sender, body: last.body, at: last.created_at } : null,
        unread: !!last && last.sender !== me && new Date(last.created_at) > new Date(t.last_read),
      })
    }
    return { threads: out }
  }),

  // Start a conversation with friends (a one-to-one chat is reused if it already exists).
  r('POST', '/api/threads', async c => {
    const me = c.me()
    const ids: string[] = [...new Set<string>((Array.isArray(c.body?.members) ? c.body.members : []).map(idOf))].filter(id => id !== me).slice(0, 12)
    if (!ids.length) throw bad('Pick someone to talk to')
    for (const id of ids) if ((await relation(me, id)) !== 'friends') throw new HttpError(403, 'You can message friends')
    if (ids.length === 1) {
      const dm = await one(`select t.id from threads t
                            where (select count(*) from thread_members m where m.thread_id = t.id) = 2
                              and exists (select 1 from thread_members m where m.thread_id = t.id and m.user_id = $1)
                              and exists (select 1 from thread_members m where m.thread_id = t.id and m.user_id = $2)`, [me, ids[0]])
      if (dm) return { id: dm.id }
    }
    const t = await one('insert into threads (title) values ($1) returning id', [c.body?.title ? String(c.body.title).slice(0, 60) : null])
    for (const id of [me, ...ids]) await sql('insert into thread_members (thread_id, user_id) values ($1, $2)', [t!.id, id])
    return { id: t!.id }
  }),

  r('GET', '/api/threads/:id/messages', async c => {
    await member(c.params.id, c.me())
    const after = c.query.after ? new Date(c.query.after) : new Date(0)
    const rows = await sql(`select id, sender, body, created_at from messages where thread_id = $1 and created_at > $2
                            order by created_at asc limit 300`, [c.params.id, isNaN(after.getTime()) ? new Date(0) : after])
    return { messages: rows.map(m => ({ id: m.id, sender: m.sender, body: m.body, at: m.created_at })) }
  }),

  r('POST', '/api/threads/:id/messages', async c => {
    const me = c.me()
    await member(c.params.id, me)
    const body = String(c.body?.body ?? '').trim()
    if (!body) throw bad('Say something first')
    if (body.length > 4000) throw bad('That message is too long')
    const m = await one('insert into messages (thread_id, sender, body) values ($1, $2, $3) returning id, created_at', [c.params.id, me, body])
    await sql('update threads set updated_at = now() where id = $1', [c.params.id])
    await sql('update thread_members set last_read = now() where thread_id = $1 and user_id = $2', [c.params.id, me])
    const sender = await user(me)
    const title = preview(sender.name || '', 48) || 'Starfall'
    const snippet = preview(body, 180) || 'New message'
    for (const o of await sql('select user_id from thread_members where thread_id = $1 and user_id <> $2', [c.params.id, me])) {
      const distance = await messageDistance(me, o.user_id)
      await notify(o.user_id, title, snippet, { kind: 'message', thread: c.params.id }, c.params.id, distance)
    }
    return { id: m!.id, sender: me, body, at: m!.created_at }
  }),

  r('POST', '/api/threads/:id/read', async c => {
    await member(c.params.id, c.me())
    await sql('update thread_members set last_read = now() where thread_id = $1 and user_id = $2', [c.params.id, c.me()])
  }),

  // --- the page an invite link opens
  r('GET', '/api/invite-page', async c => ({ html: invitePage(String(c.query.code ?? '').replace(/[^A-Za-z0-9_-]/g, '')) }), false),
  r('GET', '/api/home', async () => ({ html: invitePage('') }), false),
  r('GET', '/api/health', async () => ({ ok: true, sms: !!process.env.TWILIO_VERIFY_SID, push: !!process.env.APNS_KEY }), false),
]

function invitePage(code: string) {
  const open = code ? `starfall://invite/${code}` : 'starfall://'
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Starfall</title>
<link href="https://fonts.googleapis.com/css2?family=Albert+Sans:wght@500;600&family=Nanum+Myeongjo:wght@700&display=swap" rel="stylesheet">
<style>
:root{--ground:#d7d7d5;--ink:#0a0a0c;--paper:#f5f5f3;--muted:#5f5f62}
body{margin:0;min-height:100vh;display:grid;place-items:center;background:var(--ground);color:var(--ink);font:500 16px 'Albert Sans',system-ui,sans-serif}
main{display:grid;justify-items:center;gap:28px;padding:24px;text-align:center}
.orb{width:132px;height:132px;border-radius:50%;background:var(--ink);box-shadow:0 18px 40px rgba(0,0,0,.22)}
h1{margin:0;font:700 34px 'Nanum Myeongjo',serif}
a{display:inline-block;padding:15px 26px;border-radius:999px;background:var(--ink);color:var(--paper);text-decoration:none;font-weight:600}
p{margin:0;color:var(--muted);max-width:300px;line-height:1.45}
</style></head><body><main>
<div class="orb"></div><h1>Starfall</h1>
<a href="${open}">Open in Starfall</a>
<p>Don't have it yet? Ask whoever sent this for a TestFlight invite.</p>
</main><script>${code ? `setTimeout(function(){location.href=${JSON.stringify(open)}},300)` : ''}</script></body></html>`
}
