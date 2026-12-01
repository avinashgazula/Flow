import { v } from "convex/values";
import { handleAccount, isAccountPath } from "../../web/proxy/account.js";
import { handleSync } from "../../web/proxy/sync.js";
import { internalMutation } from "./_generated/server";
import { SyncStorage } from "./storage";

export const serve = internalMutation({
  args: { url: v.string(), method: v.string(), headers: v.record(v.string(), v.string()), body: v.optional(v.string()) },
  handler: async (ctx, args) => {
    const now = Date.now();
    const pathname = new URL(args.url).pathname;
    const account = isAccountPath(pathname);
    const accountDeletion = account && args.method === "DELETE" && /^\/account\/[0-9a-f]{32}$/.test(pathname);
    const storage = new SyncStorage(ctx, now, accountDeletion);
    const request = new Request(args.url, { method: args.method, headers: args.headers, body: args.body });
    const env = { SYNC: storage, ALLOWED_ORIGINS: process.env.ALLOWED_ORIGINS, TOKEN: process.env.LEGACY_SYNC_TOKEN };
    if (!account && !env.TOKEN && request.method !== "OPTIONS") {
      return { status: 503, headers: { "cache-control": "no-store" }, body: "Legacy sync is not configured." };
    }
    const response = account ? await handleAccount(request, env, now) : await handleSync(request, env);
    await storage.finishDeletion();
    return { status: response.status, headers: Object.fromEntries(response.headers), body: response.body ? await response.text() : null };
  },
});
