import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-empire-key, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const rawKey = req.headers.get("x-empire-key") ?? "";
  if (!rawKey.startsWith("emp_live_") || rawKey.length < 40 || rawKey.length > 120) {
    return json({ error: "A valid EMPIRE product key is required in x-empire-key." }, 401);
  }

  let payload: Record<string, unknown>;
  try {
    const rawBody = await req.text();
    if (rawBody.length > 8192) return json({ error: "Payload too large." }, 413);
    payload = JSON.parse(rawBody);
  } catch {
    return json({ error: "Request body must be valid JSON." }, 400);
  }

  const visitorId = typeof payload.visitor_id === "string" ? payload.visitor_id : "";
  const eventName = typeof payload.event_name === "string" ? payload.event_name : "";
  const pagePath = payload.page_path == null ? null : (typeof payload.page_path === "string" ? payload.page_path : "__invalid__");
  const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (!uuidPattern.test(visitorId)) return json({ error: "visitor_id must be a UUID." }, 400);
  if (!/^[A-Za-z0-9_.:-]{1,80}$/.test(eventName)) return json({ error: "event_name must be 1–80 letters, numbers, dots, underscores, colons or hyphens." }, 400);
  if (pagePath === "__invalid__" || (pagePath !== null && pagePath.length > 500)) return json({ error: "page_path must be a string up to 500 characters." }, 400);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
  const secretKey = secretKeysRaw ? JSON.parse(secretKeysRaw).default : Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !secretKey) return json({ error: "Ingestion service is not configured." }, 503);

  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(rawKey));
  const keyHash = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    "apikey": secretKey,
  };
  if (secretKey.startsWith("eyJ")) headers["Authorization"] = `Bearer ${secretKey}`;

  const response = await fetch(`${supabaseUrl}/rest/v1/rpc/ingest_product_event`, {
    method: "POST",
    headers,
    body: JSON.stringify({
      p_key_hash: keyHash,
      p_visitor_id: visitorId,
      p_event_name: eventName,
      p_page_path: pagePath,
    }),
  });
  if (!response.ok) {
    const detail = await response.text();
    if (response.status === 401 || response.status === 403) return json({ error: "The product key could not be validated." }, 401);
    if (detail.includes("Rate limit exceeded")) return json({ error: "Rate limit exceeded. Maximum 120 events per minute per product." }, 429);
    if (detail.includes("Invalid or revoked API key")) return json({ error: "The product key is invalid or has been revoked." }, 401);
    return json({ error: "Event could not be recorded." }, 500);
  }
  return json({ accepted: true }, 202);
});
