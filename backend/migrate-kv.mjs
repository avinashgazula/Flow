import { createReadStream } from "node:fs";
import { open } from "node:fs/promises";
import { createInterface } from "node:readline";
import { ConvexHttpClient } from "convex/browser";

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error(`Set ${name} before running this command.`);
  return value;
}

async function exportSnapshot(path) {
  const account = required("CLOUDFLARE_ACCOUNT_ID");
  const namespace = required("FLOW_SYNC_KV_NAMESPACE_ID");
  const token = required("CLOUDFLARE_API_TOKEN");
  const base = `https://api.cloudflare.com/client/v4/accounts/${encodeURIComponent(account)}/storage/kv/namespaces/${encodeURIComponent(namespace)}`;
  const get = async (url) => {
    const response = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
    if (!response.ok) throw new Error(`Cloudflare returned HTTP ${response.status}.`);
    return response;
  };
  const output = await open(path, "wx", 0o600);
  let cursor = "";
  let records = 0;
  const recordKey = /^(?:acct:[0-9a-f]{32}(?::[a-z0-9][a-z0-9-]{0,39})?|[0-9a-f]{32})$/;
  try {
    do {
      const page = new URL(`${base}/keys`);
      if (cursor) page.searchParams.set("cursor", cursor);
      const info = await (await get(page)).json();
      if (!info.success) throw new Error("Could not list the Cloudflare namespace.");
      for (const entry of info.result) {
        if (!recordKey.test(entry.name) || entry.expiration != null) continue;
        const value = await (await get(`${base}/values/${encodeURIComponent(entry.name)}`)).text();
        // Check for malformed values before writing the snapshot.
        JSON.parse(value);
        await output.write(JSON.stringify({ key: entry.name, value, metadata: entry.metadata ?? undefined }) + "\n");
        records++;
      }
      cursor = info.result_info?.cursor ?? "";
    } while (cursor);
    console.log(`Exported ${records} encrypted records.`);
  } finally {
    await output.close();
  }
}

async function importSnapshot(path) {
  const endpoint = new URL(required("CONVEX_URL"));
  if (endpoint.protocol !== "https:" || !endpoint.hostname.endsWith(".convex.cloud")
    || endpoint.username || endpoint.password || endpoint.href !== endpoint.origin + "/") {
    throw new Error("CONVEX_URL must be the target Convex Cloud HTTPS origin.");
  }
  const client = new ConvexHttpClient(endpoint.origin, { logger: false });
  client.setAdminAuth(required("CONVEX_DEPLOY_KEY"));
  const lines = createInterface({ input: createReadStream(path), crlfDelay: Infinity });
  let records = 0;
  for await (const line of lines) {
    try {
      await client.function("storage:importWorkerRecord", undefined, JSON.parse(line));
    } catch {
      throw new Error(`Could not import record ${records + 1}. The snapshot may be invalid, a different record may already exist, or the target rejected the request.`);
    }
    records++;
  }
  console.log(`Imported or confirmed ${records} encrypted records.`);
}

const [operation, path] = process.argv.slice(2);
try {
  if (!path || !["export", "import"].includes(operation)) throw new Error("Usage: node migrate-kv.mjs <export|import> <snapshot.ndjson>");
  if (operation === "export") await exportSnapshot(path);
  else await importSnapshot(path);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
