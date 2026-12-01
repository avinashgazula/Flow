import { defineSchema, defineTable } from "convex/server";
import { v } from "convex/values";

export const metadata = v.object({ rev: v.number(), updatedAt: v.string(), size: v.number() });

export default defineSchema({
  entries: defineTable({
    key: v.string(),
    body: v.id("entryBodies"),
    metadata: v.optional(metadata),
    expiresAt: v.optional(v.number()),
  }).index("by_key", ["key"]).index("by_expiry", ["expiresAt"]),
  entryBodies: defineTable({ value: v.string() }),
});
