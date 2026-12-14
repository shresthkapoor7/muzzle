/** The few Redis operations the relay needs. Each one is atomic. */
export interface Store {
  readHash(key: string): Promise<Record<string, string>>;
  writeHash(key: string, fields: Record<string, string>, ttlSeconds: number): Promise<void>;
  /** Sets a hash field only when it is absent. Resolves to false when it already exists. */
  addField(key: string, field: string, value: string): Promise<boolean>;
  removeFields(key: string, fields: string[]): Promise<void>;
  put(key: string, value: string, ttlSeconds: number): Promise<void>;
  /** Reads and deletes in one step, so a single-use value cannot be used twice. */
  take(key: string): Promise<string | null>;
  /** Counts calls within a fixed window that starts at the first call. */
  count(key: string, windowSeconds: number): Promise<number>;
}

/** Upstash Redis over its REST API, so the relay needs no client package. */
export class RedisStore implements Store {
  private readonly url: string;
  private readonly token: string;

  constructor(url: string, token: string) {
    this.url = url;
    this.token = token;
  }

  private async run(...commands: (string | number)[][]): Promise<unknown[]> {
    const response = await fetch(`${this.url}/multi-exec`, {
      method: "POST",
      headers: { Authorization: `Bearer ${this.token}`, "Content-Type": "application/json" },
      body: JSON.stringify(commands),
      cache: "no-store",
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) throw new Error(`Redis request failed with status ${response.status}`);
    const results = (await response.json()) as { result?: unknown; error?: string }[];
    return results.map(({ result, error }) => {
      if (error) throw new Error("Redis command failed");
      return result;
    });
  }

  async readHash(key: string) {
    const [flat] = (await this.run(["HGETALL", key])) as [string[] | null];
    const fields: Record<string, string> = {};
    for (let i = 0; flat && i < flat.length; i += 2) fields[flat[i]] = flat[i + 1];
    return fields;
  }

  async writeHash(key: string, fields: Record<string, string>, ttlSeconds: number) {
    await this.run(["HSET", key, ...Object.entries(fields).flat()], ["EXPIRE", key, ttlSeconds]);
  }

  async addField(key: string, field: string, value: string) {
    const [added] = await this.run(["HSETNX", key, field, value]);
    return added === 1;
  }

  async removeFields(key: string, fields: string[]) {
    if (fields.length) await this.run(["HDEL", key, ...fields]);
  }

  async put(key: string, value: string, ttlSeconds: number) {
    await this.run(["SET", key, value, "EX", ttlSeconds]);
  }

  async take(key: string) {
    const [value] = await this.run(["GETDEL", key]);
    return value as string | null;
  }

  async count(key: string, windowSeconds: number) {
    const [, total] = await this.run(["SET", key, 0, "EX", windowSeconds, "NX"], ["INCR", key]);
    return total as number;
  }
}

/** For local development and tests only: state disappears with the process. */
export class MemoryStore implements Store {
  private readonly values = new Map<string, { value: string | Record<string, string>; expires: number }>();

  private get(key: string) {
    const entry = this.values.get(key);
    if (entry && entry.expires <= Date.now()) {
      this.values.delete(key);
      return undefined;
    }
    return entry;
  }

  async readHash(key: string) {
    return { ...(this.get(key)?.value as Record<string, string> | undefined) };
  }

  async writeHash(key: string, fields: Record<string, string>, ttlSeconds: number) {
    const current = this.get(key)?.value as Record<string, string> | undefined;
    this.values.set(key, { value: { ...current, ...fields }, expires: Date.now() + ttlSeconds * 1000 });
  }

  async addField(key: string, field: string, value: string) {
    const entry = this.get(key);
    const fields = entry?.value as Record<string, string> | undefined;
    if (!fields || field in fields) return false;
    fields[field] = value;
    return true;
  }

  async removeFields(key: string, names: string[]) {
    const fields = this.get(key)?.value as Record<string, string> | undefined;
    for (const name of names) if (fields) delete fields[name];
  }

  async put(key: string, value: string, ttlSeconds: number) {
    this.values.set(key, { value, expires: Date.now() + ttlSeconds * 1000 });
  }

  async take(key: string) {
    const value = this.get(key)?.value as string | undefined;
    this.values.delete(key);
    return value ?? null;
  }

  async count(key: string, windowSeconds: number) {
    const entry = this.get(key);
    const total = Number(entry?.value ?? 0) + 1;
    this.values.set(key, { value: String(total), expires: entry?.expires ?? Date.now() + windowSeconds * 1000 });
    return total;
  }
}

const shared = globalThis as typeof globalThis & { museMemoryStore?: MemoryStore };

/** Null when a production deployment has no database configured. */
export function configuredStore(): Store | null {
  const url = process.env.UPSTASH_REDIS_REST_URL ?? process.env.KV_REST_API_URL;
  const token = process.env.UPSTASH_REDIS_REST_TOKEN ?? process.env.KV_REST_API_TOKEN;
  if (url && token) return new RedisStore(url, token);
  if (process.env.NODE_ENV === "production") return null;
  return (shared.museMemoryStore ??= new MemoryStore());
}
