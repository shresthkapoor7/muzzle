import { approve, limit, pair, register, RelayError, status, sync } from "@/lib/muse/relay";
import { configuredStore, type Store } from "@/lib/muse/store";

const MAX_BODY_LENGTH = 8192;

const reply = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } });

async function respond(handler: (store: Store) => Promise<unknown>) {
  const store = configuredStore();
  if (!store) return reply({ error: "The Muse relay is not configured." }, 503);
  try {
    return reply(await handler(store));
  } catch (error) {
    if (error instanceof RelayError) return reply({ error: error.message }, error.status);
    console.error("Muse relay failed", error instanceof Error ? error.message : "unknown error");
    return reply({ error: "The Muse relay is temporarily unavailable." }, 503);
  }
}

async function readJSON(request: Request): Promise<unknown> {
  const text = await request.text();
  if (text.length > MAX_BODY_LENGTH) throw new RelayError(413, "Request is too large.");
  try {
    return JSON.parse(text);
  } catch {
    throw new RelayError(400, "Invalid JSON.");
  }
}

export async function GET(request: Request, { params }: RouteContext<"/api/muse/[action]">) {
  const { action } = await params;
  if (action !== "status") return reply({ error: "Not found." }, 404);
  return respond((store) => status(store, request.headers.get("authorization")));
}

export async function POST(request: Request, { params }: RouteContext<"/api/muse/[action]">) {
  const { action } = await params;
  const authorization = request.headers.get("authorization");
  const client = request.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "unknown";
  return respond(async (store) => {
    switch (action) {
      case "register":
        // Generous, because many people's Muse agents may share an address.
        await limit(store, "register", client, 200, 3600);
        return register(store);
      case "pair":
        await limit(store, "pair", client, 20, 600);
        return pair(store, await readJSON(request));
      case "sync":
        return sync(store, authorization, await readJSON(request));
      case "approve-bypass":
        return approve(store, authorization, "extra_bypass", await readJSON(request));
      case "end-session":
        return approve(store, authorization, "end_session", await readJSON(request));
      default:
        throw new RelayError(404, "Not found.");
    }
  });
}
