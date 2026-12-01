import { v } from "convex/values";
import { internal } from "./_generated/api";
import type { Id } from "./_generated/dataModel";
import { internalMutation, type MutationCtx } from "./_generated/server";
import { metadata } from "./schema";

export class SyncStorage {
  private readonly erasedBodies: Id<"entryBodies">[] = [];

  constructor(private readonly ctx: MutationCtx, private readonly now: number, private readonly accountDeletion = false) {}

  private find(key: string) {
    return this.ctx.db.query("entries").withIndex("by_key", (q) => q.eq("key", key)).unique();
  }

  async get(key: string) {
    const entry = await this.find(key);
    if (!entry || (entry.expiresAt !== undefined && entry.expiresAt <= this.now)) return null;
    return (await this.ctx.db.get("entryBodies", entry.body))?.value ?? null;
  }

  async getSectionMetadata(key: string) {
    return (await this.find(key))?.metadata ?? null;
  }

  async put(key: string, value: string, options?: {
    metadata?: { rev: number; updatedAt: string; size: number };
    expirationTtl?: number;
  }) {
    const entry = await this.find(key);
    const fields = {
      metadata: options?.metadata,
      expiresAt: options?.expirationTtl === undefined ? undefined : this.now + options.expirationTtl * 1_000,
    };
    if (entry) {
      await this.ctx.db.replace("entryBodies", entry.body, { value });
      await this.ctx.db.patch("entries", entry._id, fields);
    } else {
      const body = await this.ctx.db.insert("entryBodies", { value });
      await this.ctx.db.insert("entries", { key, body, ...fields });
    }
  }

  async delete(key: string) {
    const entry = await this.find(key);
    if (!entry) return;
    await this.ctx.db.delete("entries", entry._id);
    if (this.accountDeletion) this.erasedBodies.push(entry.body);
    else await this.ctx.db.delete("entryBodies", entry.body);
  }

  async list({ prefix }: { prefix: string }) {
    const rows = await this.ctx.db.query("entries")
      .withIndex("by_key", (q) => q.gte("key", prefix).lt("key", prefix + "\uFFFF"))
      .collect();
    return {
      keys: rows.map(({ key, metadata }) => ({ name: key, metadata })),
      list_complete: true,
    };
  }

  async finishDeletion() {
    // Remove all access atomically, then erase ciphertext in bounded batches even for a full 400-section account.
    for (let offset = 0; offset < this.erasedBodies.length; offset += 16) {
      await this.ctx.scheduler.runAfter(0, internal.storage.eraseBodies, {
        ids: this.erasedBodies.slice(offset, offset + 16),
      });
    }
  }
}

export const eraseBodies = internalMutation({
  args: { ids: v.array(v.id("entryBodies")) },
  handler: async ({ db }, { ids }) => {
    for (const id of ids) await db.delete("entryBodies", id);
  },
});

export const expireRateLimits = internalMutation({
  args: { now: v.optional(v.number()) },
  handler: async ({ db, scheduler }, { now = Date.now() }) => {
    const expired = await db.query("entries")
      .withIndex("by_expiry", (q) => q.gt("expiresAt", undefined).lte("expiresAt", now))
      .take(100);
    for (const entry of expired) {
      await db.delete("entryBodies", entry.body);
      await db.delete("entries", entry._id);
    }
    if (expired.length === 100) await scheduler.runAfter(0, internal.storage.expireRateLimits, { now });
  },
});

export const importWorkerRecord = internalMutation({
  args: { key: v.string(), value: v.string(), metadata: v.optional(metadata) },
  handler: async (ctx, { key, value, metadata }) => {
    const section = /^acct:[0-9a-f]{32}:[a-z0-9][a-z0-9-]{0,39}$/.test(key);
    const account = /^acct:[0-9a-f]{32}$/.test(key);
    const legacy = /^[0-9a-f]{32}$/.test(key);
    if (!section && !account && !legacy) throw new Error("Invalid account or legacy sync record key");
    const record = JSON.parse(value);
    if (account || legacy) {
      if (!/^[0-9a-f]{64}$/.test(record?.authHash ?? "")) throw new Error("Missing authentication hash");
    }
    if (account && typeof record.createdAt !== "string") throw new Error("Missing creation timestamp");
    if (section || legacy) {
      if (!Number.isSafeInteger(record?.rev) || record.rev < 1 || typeof record.updatedAt !== "string"
        || typeof record.blob !== "string" || !record.blob || record.blob.length > 256 * 1024) {
        throw new Error("Invalid encrypted section or legacy record");
      }
    }
    const store = new SyncStorage(ctx, Date.now());
    const existing = await store.get(key);
    if (existing !== null && existing !== value) throw new Error("A different record already exists");
    if (existing !== null) return;
    if (section) {
      const computed = { rev: record.rev, updatedAt: record.updatedAt, size: record.blob.length };
      if (metadata && (metadata.rev !== computed.rev || metadata.updatedAt !== computed.updatedAt
        || metadata.size !== computed.size)) throw new Error("Section metadata differs from its value");
      await store.put(key, value, { metadata: computed });
    } else {
      await store.put(key, value);
    }
  },
});
