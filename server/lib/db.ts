// One tiny query function for the whole server. In production it talks to Postgres on Neon
// (DATABASE_URL, set by Vercel's Neon integration). Tests swap in an embedded Postgres.
import { neon } from '@neondatabase/serverless'

export type Row = Record<string, any>
export type Query = (text: string, params?: unknown[]) => Promise<Row[]>

let query: Query | null = null
let ready: Promise<void> | null = null

export function useQuery(q: Query) { query = q; ready = null }

function q(): Query {
  if (!query) {
    const url = process.env.DATABASE_URL || process.env.POSTGRES_URL
    if (!url) throw new Error('DATABASE_URL is not set')
    const n = neon(url)
    query = (text, params = []) => n(text, params as any[]) as Promise<Row[]>
  }
  return query
}

/** Run one statement and get its rows. Creates the tables the first time. */
export async function sql(text: string, params: unknown[] = []): Promise<Row[]> {
  if (!ready) ready = migrate()
  await ready
  return q()(text, params)
}
export async function one(text: string, params: unknown[] = []): Promise<Row | null> {
  return (await sql(text, params))[0] ?? null
}

// Every statement is safe to repeat, so this runs on each cold start.
const SCHEMA = [
  `create table if not exists users (
     id uuid primary key default gen_random_uuid(),
     phone_hash text unique not null,
     username text unique,
     name text not null default '',
     soul jsonb,
     photo text,
     oui_token text unique,
     apns_token text,
     apns_env text,
     lat double precision,
     lng double precision,
     located_at timestamptz,
     seen_at timestamptz not null default now(),
     created_at timestamptz not null default now())`,
  `create table if not exists sessions (
     token_hash text primary key,
     user_id uuid not null references users(id) on delete cascade,
     created_at timestamptz not null default now())`,
  `create table if not exists friendships (
     a uuid not null references users(id) on delete cascade,
     b uuid not null references users(id) on delete cascade,
     requester uuid not null,
     status text not null default 'pending',
     created_at timestamptz not null default now(),
     primary key (a, b))`,
  `create table if not exists invites (
     code text primary key,
     user_id uuid not null references users(id) on delete cascade,
     created_at timestamptz not null default now())`,
  `create table if not exists threads (
     id uuid primary key default gen_random_uuid(),
     title text,
     updated_at timestamptz not null default now(),
     created_at timestamptz not null default now())`,
  `create table if not exists thread_members (
     thread_id uuid not null references threads(id) on delete cascade,
     user_id uuid not null references users(id) on delete cascade,
     last_read timestamptz not null default now(),
     primary key (thread_id, user_id))`,
  `create table if not exists messages (
     id uuid primary key default gen_random_uuid(),
     thread_id uuid not null references threads(id) on delete cascade,
     sender uuid not null references users(id) on delete cascade,
     body text not null,
     created_at timestamptz not null default now())`,
  `create index if not exists messages_thread on messages (thread_id, created_at)`,
  `create index if not exists users_located on users (located_at)`,
]

async function migrate() {
  for (const s of SCHEMA) await q()(s)
}
