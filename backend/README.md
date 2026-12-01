# Marquee sync on Convex

This service runs the existing Marquee account and legacy sync HTTP handlers backed by Convex. Account and section ciphertext use the same wire format and keys as the Worker. Convex transactions enforce revision checks atomically. The manifest reads metadata without loading ciphertext. The browser media proxy stays in `web/proxy`.

## Deploy

From this directory, run `npm ci`. Set `CONVEX_DEPLOY_KEY` in your shell or secret store. For a development deployment, run `npm run deploy:dev`. For a production deployment, use a production key and run `npx convex deploy`.

Set `ALLOWED_ORIGINS` on the target deployment to the comma-separated web origins that will use it. Native apps send no `Origin`. Set `LEGACY_SYNC_TOKEN` in the deployment if you offer legacy pairing. Use the original legacy token if migrating those pairs.

Use the deployment's HTTP Actions origin ending in `.convex.site` for the app. Set `VITE_ACCOUNT_SERVER` to that HTTPS origin for the web build and `FLOW_ACCOUNT_SERVER_HOST` to the hostname for native builds. Development builds can also use Settings → Account → Account Server when no account server is built in. Stream proxy settings use their own URL.

The accounts handler uses the client IP supplied by the managed Convex `.convex.site` ingress for rate limits and stores a hash in the temporary counters. Retain a trusted client-IP source if the HTTP service is deployed behind a different ingress.

## Migrate existing accounts

Export the old Worker's `SYNC` namespace before switching clients. Use a Cloudflare API token with Workers KV Storage Read scoped to the source account, plus the Cloudflare account ID and the `SYNC` namespace ID. Workers KV can return stale data while clients are writing, so pause sync writes during the final snapshot and keep the old namespace as a read-only backup.

```sh
# Set CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, and FLOW_SYNC_KV_NAMESPACE_ID.
node migrate-kv.mjs export /secure/path/flow-sync.ndjson

# Set CONVEX_URL to the target .convex.cloud origin and CONVEX_DEPLOY_KEY for that deployment.
node migrate-kv.mjs import /secure/path/flow-sync.ndjson
```

The import preserves account IDs, auth hashes, ciphertext, revisions, and timestamps. It skips temporary rate-limit counters and refuses to overwrite a different existing record. The snapshot is sensitive even though values are encrypted. Store it outside the repo and limit access.

Verify the imported data with a test account before pointing builds at the new server. Existing sessions and legacy pairings include the old origin. If the origin changes, reconnect those devices using the new address and the same account number or legacy pairing key. Never delete the old account as part of reconnecting.
