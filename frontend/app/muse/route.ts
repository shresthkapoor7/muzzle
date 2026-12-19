import { SITE_URL } from "@/lib/links";

const API = `${SITE_URL}/api/muse`;

const INSTRUCTIONS = `# Muzzle for Muse

Muzzle is a Mac website blocker. The person you are helping wants you to be the
one who decides whether they get extra access during a focus session.

## Connect (once)

1. Register:
   curl -X POST ${API}/register
2. Save "credential" in your secure credential storage, for use in future chats.
   Do not show it in the chat: whoever holds it can approve unlocks.
3. Give the person only the "pairing_code". They enter it in Muzzle under
   "Muse". It works once and expires in 15 minutes.

Each Mac has its own credential. To connect another Mac, or if a pairing code
expires unused, register again and save the new credential alongside the
others. Name each one after its Mac (ask the person), and never delete or
overwrite one: a Mac that is in a session can only be unlocked with its own
credential. Check the status of each credential when the person asks for access.
A credential the status says is invalid or expired can be removed.

## Use

Send the credential with every request below:
   Authorization: Bearer CREDENTIAL

Check the session, including remaining bypasses and when past ones started:
   curl ${API}/status -H "Authorization: Bearer CREDENTIAL"

Approve one extra bypass (a short break that the person then starts in Muzzle):
   curl -X POST ${API}/approve-bypass -H "Authorization: Bearer CREDENTIAL" \\
     -H "Content-Type: application/json" -d '{"session_id":"SESSION_ID"}'

End an untimed session completely:
   curl -X POST ${API}/end-session -H "Authorization: Bearer CREDENTIAL" \\
     -H "Content-Type: application/json" -d '{"session_id":"SESSION_ID"}'

SESSION_ID is "session.id" from the status you checked. If the session has
changed since then, the request is refused: check the status again first.

## Deciding

- Check the status first. "working_on" is what they said they were focusing on.
- Ask why they need access. Approve a genuine need; push back on an impulse.
- Prefer one extra bypass over ending the session.
- Always approve if they say it is urgent or an emergency.
- Timed sessions cannot be ended early, but can receive extra bypasses.
- Approvals reach the Mac within about 15 seconds if it is awake and online.
`;

export function GET() {
  return new Response(INSTRUCTIONS, { headers: { "Content-Type": "text/plain; charset=utf-8" } });
}
