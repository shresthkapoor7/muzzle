import { createHash, randomBytes, randomInt, randomUUID, timingSafeEqual } from "node:crypto";
import type { Store } from "./store";

const PAIRING_SECONDS = 15 * 60;
const LINK_SECONDS = 180 * 24 * 60 * 60;
const SEEN_INTERVAL_MS = 5 * 60 * 1000;
// No 0/O or 1/I/L, since a person retypes this code.
const CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

export class RelayError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

type ApprovalAction = "extra_bypass" | "end_session";

interface Approval {
  id: string;
  action: ApprovalAction;
  session_id: string;
}

interface Session {
  id: string;
  kind: "timed" | "untimed";
  started_at: string;
  ends_at: string | null;
  bypass_ends_at: string | null;
  bypasses_remaining: number;
  bypasses_per_day: number;
  bypasses_renew_at: string;
  bypass_history: string[];
  working_on: string | null;
}

const hash = (value: string) => createHash("sha256").update(value).digest("hex");
const linkKey = (id: string) => `muse:link:${id}`;
const codeKey = (code: string) => `muse:code:${hash(code)}`;
const approvalField = (action: ApprovalAction) => `approval:${action}`;

/** Muse registers itself. Only Muse sees the credential; its user relays the pairing code. */
export async function register(store: Store) {
  const id = randomUUID();
  const secret = randomBytes(32).toString("base64url");
  const code = Array.from({ length: 8 }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join("");
  // Outlives the code, so pairing at the last second still finds the link.
  await store.writeHash(linkKey(id), { muse: hash(secret) }, PAIRING_SECONDS * 2);
  await store.put(codeKey(code), id, PAIRING_SECONDS);
  return {
    credential: `${id}.${secret}`,
    pairing_code: `${code.slice(0, 4)}-${code.slice(4)}`,
    pairing_code_expires_in_seconds: PAIRING_SECONDS,
  };
}

/** Muzzle exchanges the code for its own token, which cannot approve anything. */
export async function pair(store: Store, body: unknown) {
  const input = isRecord(body) && typeof body.code === "string" ? body.code : "";
  const code = input.toUpperCase().replace(/[^A-Z0-9]/g, "");
  const id = code.length === 8 ? await store.take(codeKey(code)) : null;
  if (!id) throw new RelayError(404, "That pairing code is invalid, expired or already used. Ask Muse for a new one.");
  const secret = randomBytes(32).toString("base64url");
  await store.writeHash(linkKey(id), { device: hash(secret) }, LINK_SECONDS);
  return { token: `${id}.${secret}` };
}

async function authenticate(store: Store, authorization: string | null, role: "muse" | "device") {
  const match = /^Bearer ([0-9a-f-]{36})\.([\w-]{43})$/.exec(authorization ?? "");
  const link = match ? await store.readHash(linkKey(match[1])) : {};
  const expected = link[role];
  if (!match || !expected || !timingSafeEqual(Buffer.from(expected), Buffer.from(hash(match[2])))) {
    throw new RelayError(401, "This credential is missing, invalid or expired.");
  }
  return { key: linkKey(match[1]), link };
}

const parse = <T>(value: string | undefined): T | null => (value ? (JSON.parse(value) as T) : null);

const pendingApprovals = (link: Record<string, string>) =>
  Object.entries(link)
    .filter(([field]) => field.startsWith("approval:"))
    .map(([field, value]) => ({ field, approval: JSON.parse(value) as Approval }));

export async function status(store: Store, authorization: string | null) {
  const { link } = await authenticate(store, authorization, "muse");
  return {
    paired: Boolean(link.device),
    session: parse<Session>(link.session),
    mac_last_seen_at: link.seen ?? null,
    pending_approvals: pendingApprovals(link).map(({ approval }) => approval.action),
  };
}

export async function approve(store: Store, authorization: string | null, action: ApprovalAction, body: unknown) {
  const { key, link } = await authenticate(store, authorization, "muse");
  const inspected = isRecord(body) && typeof body.session_id === "string" ? body.session_id : "";
  if (!inspected) throw new RelayError(400, "Send the session_id from the status you checked.");
  const session = parse<Session>(link.session);
  if (!session) throw new RelayError(409, "No protection session is active.");
  // Never apply a decision made about one session to a newer one.
  if (session.id !== inspected) {
    throw new RelayError(409, "The session has changed since you checked. Check the status again.");
  }
  if (action === "end_session" && session.kind === "timed") {
    throw new RelayError(409, "Timed sessions end on their own and cannot be ended early.");
  }
  if (action === "extra_bypass" && session.bypasses_remaining >= 3) {
    throw new RelayError(409, "Three bypasses are already available, which is the limit.");
  }
  const approval: Approval = { id: randomUUID(), action, session_id: session.id };
  // Repeating a request must not grant twice while the first is still waiting.
  const added = await store.addField(key, approvalField(action), JSON.stringify(approval));
  return {
    result: added ? "approved" : "already_pending",
    message: "The Mac applies this the next time it checks in, usually within 15 seconds while awake and online.",
  };
}

/** Muzzle reports its session, confirms applied approvals, and collects waiting ones. */
export async function sync(store: Store, authorization: string | null, body: unknown, now = new Date()) {
  const { key, link } = await authenticate(store, authorization, "device");
  if (!isRecord(body)) throw new RelayError(400, "Invalid request.");
  const session = body.session == null ? null : parseSession(body.session);
  const applied = new Set(Array.isArray(body.applied) ? body.applied : []);

  const pending = pendingApprovals(link);
  const isFinished = ({ approval }: (typeof pending)[number]) =>
    applied.has(approval.id) || approval.session_id !== session?.id;
  await store.removeFields(key, pending.filter(isFinished).map(({ field }) => field));

  const serialized = session ? JSON.stringify(session) : "";
  const seenRecently = link.seen && now.getTime() - Date.parse(link.seen) < SEEN_INTERVAL_MS;
  // Most check-ins change nothing, so skip the write and keep them to one read.
  if (serialized !== (link.session ?? "") || !seenRecently) {
    await store.writeHash(key, { session: serialized, seen: now.toISOString() }, LINK_SECONDS);
  }
  return { approvals: pending.filter((item) => !isFinished(item)).map(({ approval }) => approval) };
}

/** Counts each link's requests together, so one link cannot exhaust shared capacity. */
export function linkOf(authorization: string | null) {
  return /^Bearer ([0-9a-f-]{36})\./.exec(authorization ?? "")?.[1] ?? null;
}

export async function limit(store: Store, name: string, client: string, maximum: number, windowSeconds: number) {
  if ((await store.count(`muse:limit:${name}:${hash(client)}`, windowSeconds)) > maximum) {
    throw new RelayError(429, "Too many attempts. Try again later.");
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Keep only known, bounded fields: whatever is stored here is later read by an AI agent. */
function parseSession(value: unknown): Session {
  const invalid = () => new RelayError(400, "Invalid session.");
  if (!isRecord(value)) throw invalid();
  const date = (input: unknown) => {
    if (typeof input !== "string" || Number.isNaN(Date.parse(input))) throw invalid();
    return new Date(input).toISOString();
  };
  const optionalDate = (input: unknown) => (input == null ? null : date(input));
  const count = (input: unknown) => {
    if (!Number.isInteger(input) || (input as number) < 0 || (input as number) > 3) throw invalid();
    return input as number;
  };
  if (typeof value.id !== "string" || !/^[0-9a-f-]{36}$/i.test(value.id)) throw invalid();
  if (value.kind !== "timed" && value.kind !== "untimed") throw invalid();
  return {
    id: value.id,
    kind: value.kind,
    started_at: date(value.started_at),
    ends_at: optionalDate(value.ends_at),
    bypass_ends_at: optionalDate(value.bypass_ends_at),
    bypasses_remaining: count(value.bypasses_remaining),
    bypasses_per_day: count(value.bypasses_per_day),
    bypasses_renew_at: date(value.bypasses_renew_at),
    bypass_history: (Array.isArray(value.bypass_history) ? value.bypass_history : []).slice(-20).map(date),
    working_on: typeof value.working_on === "string" ? value.working_on.slice(0, 500) : null,
  };
}
