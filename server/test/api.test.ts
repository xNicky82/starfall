// End to end against an embedded Postgres: two people sign in, find each other, become friends, chat.
import { test, before } from 'node:test'
import assert from 'node:assert/strict'
import { PGlite } from '@electric-sql/pglite'
import { createHash } from 'node:crypto'
import { useQuery } from '../lib/db.js'
import { handle } from '../lib/http.js'
import { routes } from '../lib/routes.js'
import { setSMS, setPush, PushNote, apnsPayload } from '../lib/outside.js'

const pushes: PushNote[] = []
before(async () => {
  const pg = new PGlite()
  useQuery(async (text, params = []) => (await pg.query(text, params as any[])).rows as any[])
  setSMS({ send: async () => {}, check: async (_p, code) => code === '123456' })
  setPush(async n => { pushes.push(n) })
})

async function call(method: string, path: string, body?: unknown, tok?: string) {
  const [p, qs] = path.split('?')
  const query = Object.fromEntries(new URLSearchParams(qs ?? ''))
  const r = await handle(routes, { method, path: p, query, body, headers: { authorization: tok ? `Bearer ${tok}` : undefined, host: 'test.local' } })
  return r as { status: number; body: any; html?: string }
}
async function signIn(phone: string, name: string, username: string) {
  assert.equal((await call('POST', '/api/auth/start', { phone })).status, 200)
  assert.equal((await call('POST', '/api/auth/verify', { phone, code: '000000' })).status, 400)
  const v = await call('POST', '/api/auth/verify', { phone, code: '123456' })
  assert.equal(v.status, 200)
  assert.equal(v.body.isNew, true)
  const t = v.body.token
  const put = await call('PUT', '/api/me', { name, username, soul: { name, axes: { sol: 0.8 }, basics: { job: 'secret' } } }, t)
  assert.equal(put.status, 200, JSON.stringify(put.body))
  await call('PUT', '/api/me/push', { token: 'ab12' + phone.slice(-4), env: 'sandbox' }, t)
  return { t, id: v.body.me.id as string }
}

test('the whole social loop', async () => {
  assert.equal((await call('GET', '/api/me')).status, 401)
  assert.equal((await call('POST', '/api/auth/start', { phone: '416' })).status, 400)

  const nick = await signIn('+14165550100', 'Nick Rocha', 'nick')
  const sam = await signIn('+14165550101', 'Sam Lee', 'sam')

  // signing in again finds the same account
  const again = await call('POST', '/api/auth/verify', { phone: '+14165550100', code: '123456' })
  assert.equal(again.body.me.id, nick.id)
  assert.equal(again.body.isNew, false)

  // a phone that lost its save can't blank you out for your friends
  await call('PUT', '/api/me', { name: '', soul: { name: '', interests: {} } }, sam.t)
  const kept = (await call('GET', '/api/me', undefined, sam.t)).body
  assert.equal(kept.name, 'Sam Lee')
  assert.equal(kept.soul.name, 'Sam Lee')

  // usernames are unique
  assert.equal((await call('PUT', '/api/me', { username: 'NICK' }, sam.t)).status, 409)
  assert.equal((await call('GET', '/api/usernames/nick', undefined, sam.t)).body.available, false)
  assert.equal((await call('GET', '/api/usernames/sammy', undefined, sam.t)).body.available, true)

  // search by username: strangers see a first name, no private details
  const found = await call('GET', '/api/users/search?q=@ni', undefined, sam.t)
  assert.equal(found.body.people.length, 1)
  assert.equal(found.body.people[0].name, 'Nick')
  assert.equal(found.body.people[0].soul.basics, undefined)

  // contacts: match by hashed number
  const h = createHash('sha256').update('+14165550100').digest('hex')
  assert.equal((await call('POST', '/api/contacts', { hashes: [h, 'x'] }, sam.t)).body.people[0].id, nick.id)

  // can't message a stranger
  assert.equal((await call('POST', '/api/threads', { members: [nick.id] }, sam.t)).status, 403)

  // request, then accept
  const req = await call('POST', `/api/friends/${nick.id}/request`, {}, sam.t)
  assert.equal(req.body.relation, 'outgoing')
  assert.equal(pushes.at(-1)?.body, 'wants to be friends')
  assert.equal((await call('GET', '/api/friends', undefined, nick.t)).body.incoming[0].id, sam.id)
  const acc = await call('POST', `/api/friends/${sam.id}/accept`, {}, nick.t)
  assert.equal(acc.body.relation, 'friends')
  assert.equal(acc.body.soul.basics.job, 'secret') // friends see the details
  assert.equal((await call('GET', '/api/friends', undefined, sam.t)).body.friends[0].name, 'Nick Rocha')

  // chat
  const th = await call('POST', '/api/threads', { members: [nick.id] }, sam.t)
  assert.equal(th.status, 200)
  assert.equal((await call('POST', '/api/threads', { members: [nick.id] }, sam.t)).body.id, th.body.id) // reused
  const sent = await call('POST', `/api/threads/${th.body.id}/messages`, { body: 'hey' }, sam.t)
  assert.equal(sent.status, 200)
  assert.equal(pushes.at(-1)?.body, 'hey')
  assert.equal(pushes.at(-1)?.subtitle, 'Distance unavailable')
  const list = await call('GET', '/api/threads', undefined, nick.t)
  assert.equal(list.body.threads[0].unread, true)
  assert.equal(list.body.threads[0].last.body, 'hey')
  const msgs = await call('GET', `/api/threads/${th.body.id}/messages`, undefined, nick.t)
  assert.deepEqual(msgs.body.messages.map((m: any) => m.body), ['hey'])
  await call('POST', `/api/threads/${th.body.id}/read`, {}, nick.t)
  assert.equal((await call('GET', '/api/threads', undefined, nick.t)).body.threads[0].unread, false)
  // outsiders can't read it
  const eve = await signIn('+14165550102', 'Eve', 'eve')
  assert.equal((await call('GET', `/api/threads/${th.body.id}/messages`, undefined, eve.t)).status, 404)

  // OUI and location presence
  assert.equal((await call('PUT', '/api/me/oui', { token: '0011223344556677' }, nick.t)).status, 200)
  const near = await call('POST', '/api/presence', { ouis: [{ token: '0011223344556677', rssi: -50 }] }, eve.t)
  assert.equal((await call('GET', '/api/friends', undefined, sam.t)).body.friends[0].oui, '0011223344556677') // friends see your OUI
  assert.equal(near.body.people[0].oui, undefined) // strangers never do
  assert.equal(near.body.people[0].id, nick.id)
  assert.equal(near.body.people[0].via, 'oui')
  assert.equal(near.body.people[0].near, 'right here')
  await call('POST', '/api/presence', { lat: 43.6532, lng: -79.3832 }, sam.t)
  const loc = await call('POST', '/api/presence', { lat: 43.6540, lng: -79.3840 }, eve.t)
  const samNear = loc.body.people.find((p: any) => p.id === sam.id)
  assert.equal(samNear.via, 'location')
  assert.equal(samNear.near, 'very close')
  assert.equal(samNear.lat, undefined) // never a position
  // friends get a distance and a direction, never coordinates; strangers get neither
  const mine = await call('POST', '/api/presence', { lat: 43.6532, lng: -79.3732 }, nick.t) // ~800 m east of Sam
  const sf = mine.body.friends.find((f: any) => f.id === sam.id)
  assert.ok(sf.m > 700 && sf.m < 900, `distance ${sf.m}`)
  assert.ok(sf.bearing > 260 && sf.bearing < 280, `bearing ${sf.bearing}`) // Sam is west
  assert.equal(sf.lat, undefined)
  assert.equal(loc.body.friends.length, 0) // Eve is nobody's friend yet

  const fixTime = Date.now() / 1000
  const send = async (body: string) => {
    await call('POST', `/api/threads/${th.body.id}/messages`, { body }, sam.t)
    return JSON.parse(apnsPayload(pushes.at(-1)!))
  }
  await call('POST', '/api/presence', { lat: 43, lng: -79, fixTime }, sam.t)
  await call('POST', '/api/presence', { lat: 43.00011, lng: -79, fixTime }, nick.t)
  assert.deepEqual(await send('Meet me\nby the entrance'), {
    aps: { alert: { title: 'Sam Lee', subtitle: '12 m away', body: 'Meet me by the entrance' },
           sound: 'default', 'thread-id': th.body.id },
    kind: 'message', thread: th.body.id
  })
  await call('POST', '/api/presence', { lat: 43, lng: -79, fixTime: fixTime - 301 }, nick.t)
  const stale = await send('👩‍💻'.repeat(200))
  assert.equal(stale.aps.alert.subtitle, 'Distance unavailable')
  assert.equal(stale.aps.alert.body, '👩‍💻'.repeat(80) + '…')
  assert.ok(Buffer.byteLength(JSON.stringify(stale)) < 4096)

  // Two recipients in the same chat need different subtitles.
  await call('POST', '/api/presence', { lat: 43.00011, lng: -79, fixTime }, nick.t)
  await call('POST', '/api/presence', { lat: 43.00011, lng: -79, fixTime }, eve.t)
  // invite link: instant friends
  const inv = await call('POST', '/api/invites', {}, nick.t)
  assert.match(inv.body.url, /\/i\//)
  const red = await call('POST', `/api/invites/${inv.body.code}/redeem`, {}, eve.t)
  assert.equal(red.body.relation, 'friends')
  const group = await call('POST', '/api/threads', { members: [sam.id, eve.id], title: 'Crew' }, nick.t)
  await call('POST', `/api/threads/${group.body.id}/messages`, { body: 'Hi' }, sam.t)
  const notes = pushes.slice(-2)
  assert.ok(notes.every(n => n.title === 'Sam Lee' && n.thread === group.body.id))
  assert.equal(notes.find(n => n.token === 'ab120100')?.subtitle, '12 m away')
  assert.equal(notes.find(n => n.token === 'ab120102')?.subtitle, 'Distance unavailable')
  const page = await call('GET', `/api/invite-page?code=${inv.body.code}`)
  assert.match(page.html!, /starfall:\/\/invite\//)

  // unfriend and delete
  assert.equal((await call('DELETE', `/api/friends/${eve.id}`, undefined, nick.t)).status, 200)
  assert.equal((await call('DELETE', '/api/me', undefined, eve.t)).status, 200)
  assert.equal((await call('GET', '/api/me', undefined, eve.t)).status, 401)
})
