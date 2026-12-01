import { httpRouter } from "convex/server";
import { maxBlob } from "../../web/proxy/account.js";
import { internal } from "./_generated/api";
import { httpAction } from "./_generated/server";

const router = httpRouter();
const maxRequestBytes = (maxBlob + 1024) * 4;

async function readBody(request: Request): Promise<string | undefined> {
  if (Number(request.headers.get("Content-Length")) > maxRequestBytes) return undefined;
  const reader = request.body?.getReader();
  if (!reader) return "";
  const decoder = new TextDecoder();
  let size = 0;
  let body = "";
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return body + decoder.decode();
      size += value.byteLength;
      if (size > maxRequestBytes) {
        await reader.cancel();
        return undefined;
      }
      body += decoder.decode(value, { stream: true });
    }
  } finally {
    reader.releaseLock();
  }
}

const serve = httpAction(async (ctx, request) => {
  const headers: Record<string, string> = {};
  // Convex's public .convex.site ingress sets CF-Connecting-IP. Ignore client-controlled alternatives.
  for (const name of ["origin", "authorization", "x-flow-token", "cf-connecting-ip", "content-length"]) {
    const value = request.headers.get(name);
    if (value !== null) headers[name] = value;
  }
  const body = request.method === "PUT" ? await readBody(request) : undefined;
  if (request.method === "PUT" && body === undefined) headers["content-length"] = String(maxRequestBytes + 1);
  const response = await ctx.runMutation(internal.sync.serve, {
    url: request.url,
    method: request.method,
    headers,
    ...(body === undefined ? {} : { body }),
  });
  return new Response(response.body, { status: response.status, headers: response.headers });
});

for (const prefix of ["/account", "/sync"]) {
  for (const method of ["GET", "POST", "PUT", "DELETE", "OPTIONS", "PATCH"] as const) {
    router.route({ path: prefix, method, handler: serve });
    router.route({ pathPrefix: prefix + "/", method, handler: serve });
  }
}

export default router;
