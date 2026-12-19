# Muzzle landing page

Marketing site for Muzzle, built with Next.js (App Router) and TypeScript.

Requires Node.js 22.18 or later (see `.nvmrc`): `npm test` runs the TypeScript
tests directly, which older versions cannot do.

```sh
npm install
npm run dev     # http://localhost:3000
npm run build
npm run lint
npm test
```

Page copy comes from the repository README; the download buttons resolve the latest
GitHub release at runtime and fall back to the releases page if the request fails.
Colors are the neutral light/dark palette defined in `app/globals.css`.

## Muse relay

`app/muse` serves the instructions Muse follows, and `app/api/muse` passes its decisions
to Muzzle. Deployments need an Upstash Redis database, configured through
`UPSTASH_REDIS_REST_URL` and `UPSTASH_REDIS_REST_TOKEN` (or the `KV_REST_API_URL` and
`KV_REST_API_TOKEN` names Vercel uses). Without one, production returns 503 and
development keeps state in memory.

The Mac app contacts the fixed address in `Sources/MuzzleService/Muse.swift`, which must
match the deployed site. Each active Muse session checks in every 15 seconds, usually
with one Redis command.
