import assert from "node:assert/strict";
import { test } from "node:test";
import { approve, limit, linkOf, pair, register, RelayError, status, sync } from "./relay.ts";
import { MemoryStore } from "./store.ts";

const session = {
  id: "7f1c1c1e-5a53-4c51-9a53-0d6b5b0f7a11",
  kind: "untimed",
  started_at: "2026-12-14T10:00:00Z",
  bypasses_remaining: 0,
  bypasses_per_day: 1,
  bypasses_renew_at: "2026-12-15T10:00:00Z",
  bypass_history: ["2026-12-14T11:00:00Z"],
  working_on: "Essay",
};
const checked = { session_id: session.id };

const fails = (code: number) => (error: unknown) => error instanceof RelayError && error.status === code;

async function linked() {
  const store = new MemoryStore();
  const registration = await register(store);
  const { token } = await pair(store, { code: registration.pairing_code.toLowerCase() });
  return { store, registration, muse: `Bearer ${registration.credential}`, device: `Bearer ${token}` };
}

test("a pairing code works once and cannot approve anything", async () => {
  const { store, registration } = await linked();
  await assert.rejects(pair(store, { code: registration.pairing_code }), fails(404));
  await assert.rejects(approve(store, `Bearer ${registration.pairing_code}`, "end_session", checked), fails(401));
});

test("the Mac and Muse cannot use each other's credentials", async () => {
  const { store, muse, device } = await linked();
  await sync(store, device, { session, applied: [] });
  await assert.rejects(approve(store, device, "end_session", checked), fails(401));
  await assert.rejects(status(store, device), fails(401));
  await assert.rejects(sync(store, muse, { session: null }), fails(401));
  await assert.rejects(status(store, null), fails(401));
});

test("Muse sees the reported session and its history", async () => {
  const { store, muse, device } = await linked();
  assert.equal((await status(store, muse)).session, null);
  await sync(store, device, { session: { ...session, secret: "dropped" }, applied: [] });
  const result = await status(store, muse);
  assert.equal(result.session?.working_on, "Essay");
  assert.deepEqual(result.session?.bypass_history, ["2026-12-14T11:00:00.000Z"]);
  assert.ok(!JSON.stringify(result).includes("dropped"));
});

test("an approval repeats until confirmed and is granted once", async () => {
  const { store, muse, device } = await linked();
  await sync(store, device, { session, applied: [] });
  assert.equal((await approve(store, muse, "extra_bypass", checked)).result, "approved");
  assert.equal((await approve(store, muse, "extra_bypass", checked)).result, "already_pending");
  const first = await sync(store, device, { session, applied: [] });
  const second = await sync(store, device, { session, applied: [] });
  assert.equal(first.approvals.length, 1);
  assert.deepEqual(second, first);
  const confirmed = await sync(store, device, { session, applied: [first.approvals[0].id] });
  assert.deepEqual(confirmed.approvals, []);
  assert.equal((await approve(store, muse, "extra_bypass", checked)).result, "approved");
});

test("an approval never carries over to another session", async () => {
  const { store, muse, device } = await linked();
  await sync(store, device, { session, applied: [] });
  await approve(store, muse, "end_session", checked);
  const next = { ...session, id: "0b0f7a11-5a53-4c51-9a53-7f1c1c1e0d6b" };
  assert.deepEqual((await sync(store, device, { session: next, applied: [] })).approvals, []);
  assert.deepEqual((await status(store, muse)).pending_approvals, []);
});

test("timed sessions, idle Macs and full allowances are refused", async () => {
  const { store, muse, device } = await linked();
  await assert.rejects(approve(store, muse, "extra_bypass", checked), fails(409));
  await sync(store, device, { session: { ...session, kind: "timed", bypasses_remaining: 3 }, applied: [] });
  await assert.rejects(approve(store, muse, "end_session", checked), fails(409));
  await assert.rejects(approve(store, muse, "extra_bypass", checked), fails(409));
});

test("malformed sessions are rejected", async () => {
  const { store, device } = await linked();
  for (const bad of [{ ...session, kind: "free" }, { ...session, bypasses_remaining: 99 }, { ...session, id: "x" }, "text"]) {
    await assert.rejects(sync(store, device, { session: bad }), fails(400));
  }
});

test("limits apply per client", async () => {
  const store = new MemoryStore();
  await limit(store, "pair", "a", 1, 60);
  await assert.rejects(limit(store, "pair", "a", 1, 60), fails(429));
  await limit(store, "pair", "b", 1, 60);
});

test("an approval names the session Muse checked and refuses a newer one", async () => {
  const { store, muse, device } = await linked();
  await sync(store, device, { session, applied: [] });
  await assert.rejects(approve(store, muse, "end_session", {}), fails(400));
  const next = { ...session, id: "0b0f7a11-5a53-4c51-9a53-7f1c1c1e0d6b" };
  await sync(store, device, { session: next, applied: [] });
  await assert.rejects(approve(store, muse, "end_session", checked), fails(409));
  assert.deepEqual((await sync(store, device, { session: next, applied: [] })).approvals, []);
});

test("limits are counted per link, whatever the secret", async () => {
  const { muse, device } = await linked();
  assert.equal(linkOf(muse), linkOf(device));
  assert.match(linkOf(muse) ?? "", /^[0-9a-f-]{36}$/);
  assert.equal(linkOf("Bearer nonsense"), null);
  assert.equal(linkOf(null), null);
});
