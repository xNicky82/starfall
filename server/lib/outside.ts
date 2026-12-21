// The two services Starfall talks to: Twilio Verify for the sign-in code, Apple for push notifications.
// Both are replaceable in tests (setSMS, setPush).
import http2 from 'node:http2'
import { importPKCS8, SignJWT } from 'jose'

// ---------------------------------------------------------------- SMS (Twilio Verify)

/** Twilio said no: the reason is safe to show (it never contains secrets). */
export class SMSError extends Error {}

export interface SMS { send(phone: string): Promise<void>; check(phone: string, code: string): Promise<boolean> }

/** Fixed logins for App Review and testing: REVIEW_LOGINS="+15555550100:123456,+15555550101:654321". */
function reviewCode(phone: string): string | null {
  for (const pair of (process.env.REVIEW_LOGINS ?? '').split(',')) {
    const [p, c] = pair.split(':').map(s => s?.trim())
    if (p && c && p === phone) return c
  }
  return null
}

const twilio: SMS = {
  async send(phone) {
    if (reviewCode(phone)) return
    await twilioCall('Verifications', { To: phone, Channel: 'sms' })
  },
  async check(phone, code) {
    const fixed = reviewCode(phone)
    if (fixed) return code === fixed
    const r = await twilioCall('VerificationCheck', { To: phone, Code: code })
    return r?.status === 'approved'
  },
}

async function twilioCall(path: string, form: Record<string, string>) {
  // an API key (SK..., with its secret) or the account SID and auth token both work
  const sid = process.env.TWILIO_API_KEY ?? process.env.TWILIO_ACCOUNT_SID
  const tok = process.env.TWILIO_API_SECRET ?? process.env.TWILIO_AUTH_TOKEN
  const svc = process.env.TWILIO_VERIFY_SID
  if (!sid || !tok || !svc) throw new Error('Twilio is not configured')
  const res = await fetch(`https://verify.twilio.com/v2/Services/${svc}/${path}`, {
    method: 'POST',
    headers: { authorization: 'Basic ' + Buffer.from(`${sid}:${tok}`).toString('base64'), 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams(form),
  })
  const json: any = await res.json().catch(() => null)
  // a wrong or expired code comes back as 404 from VerificationCheck
  if (!res.ok && !(path === 'VerificationCheck' && res.status === 404)) {
    console.error('twilio', res.status, json?.code, json?.message)
    throw new SMSError(`Couldn't send the code (Twilio ${json?.code ?? res.status}: ${json?.message ?? 'no reason given'})`)
  }
  return json
}

let sms: SMS = twilio
export const setSMS = (s: SMS) => { sms = s }
export const getSMS = () => sms

// ---------------------------------------------------------------- Push (APNs)

export interface PushNote { token: string; env: string | null; title: string; subtitle?: string; body: string; thread?: string; data?: Record<string, unknown> }
export type Pusher = (n: PushNote) => Promise<void>

let jwtCache: { jwt: string; at: number } | null = null
async function apnsJWT(): Promise<string> {
  if (jwtCache && Date.now() - jwtCache.at < 40 * 60 * 1000) return jwtCache.jwt
  const key = (process.env.APNS_KEY ?? '').replace(/\\n/g, '\n')
  const pk = await importPKCS8(cleanPEM(key), 'ES256')
  const jwt = await new SignJWT({}).setProtectedHeader({ alg: 'ES256', kid: process.env.APNS_KEY_ID! })
    .setIssuer(process.env.APNS_TEAM_ID!).setIssuedAt().sign(pk)
  jwtCache = { jwt, at: Date.now() }
  return jwt
}
/** Accept a .p8 pasted with or without its line breaks. */
export function cleanPEM(s: string): string {
  const body = s.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, '').replace(/[^A-Za-z0-9+/=]/g, '')
  return `-----BEGIN PRIVATE KEY-----\n${body.match(/.{1,64}/g)?.join('\n')}\n-----END PRIVATE KEY-----\n`
}

export function apnsPayload(n: PushNote) {
  return JSON.stringify({ aps: { alert: { title: n.title, subtitle: n.subtitle, body: n.body }, sound: 'default', 'thread-id': n.thread }, ...n.data })
}

const apns: Pusher = async n => {
  if (!process.env.APNS_KEY || !process.env.APNS_KEY_ID || !process.env.APNS_TEAM_ID) return
  const host = n.env === 'sandbox' ? 'https://api.sandbox.push.apple.com' : 'https://api.push.apple.com'
  const jwt = await apnsJWT()
  const payload = apnsPayload(n)
  await new Promise<void>(resolve => {
    const client = http2.connect(host)
    client.on('error', () => resolve())
    const req = client.request({
      ':method': 'POST', ':path': `/3/device/${n.token}`,
      authorization: `bearer ${jwt}`, 'apns-topic': process.env.APNS_TOPIC ?? 'com.xnicky82.starfall',
      'apns-push-type': 'alert', 'content-type': 'application/json',
    })
    req.on('response', h => { if (h[':status'] !== 200) console.warn('apns', h[':status']) })
    req.on('close', () => { client.close(); resolve() })
    req.on('error', () => { client.close(); resolve() })
    req.end(payload)
  })
}

let pusher: Pusher = apns
export const setPush = (p: Pusher) => { pusher = p }
export const push = (n: PushNote) => pusher(n).catch(e => console.warn('push failed', e))
