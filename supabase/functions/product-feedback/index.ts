import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
}
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  let body: Record<string, unknown>;
  try {
    const raw = await req.text();
    if (raw.length > 10000) return json({ error: "Payload too large." }, 413);
    body = JSON.parse(raw);
  } catch {
    return json({ error: "Request body must be valid JSON." }, 400);
  }
  const projectId = typeof body.project_id === "string" ? body.project_id : "";
  const category = typeof body.category === "string" ? body.category : "";
  const title = typeof body.title === "string" ? body.title.trim() : "";
  const message = typeof body.message === "string" ? body.message.trim() : "";
  const rating = body.rating == null ? null : body.rating;
  const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (!uuidPattern.test(projectId)) return json({ error: "Invalid product reference." }, 400);
  if (!["Bug report", "Feature request", "General feedback", "Experience rating", "Other"].includes(category)) return json({ error: "Invalid feedback category." }, 400);
  if (title.length < 3 || title.length > 120) return json({ error: "Title must be 3–120 characters." }, 400);
  if (message.length < 5 || message.length > 4000) return json({ error: "Feedback must be 5–4000 characters." }, 400);
  if (rating !== null && (!Number.isInteger(rating) || rating < 1 || rating > 5)) return json({ error: "Rating must be between 1 and 5." }, 400);

  const url = Deno.env.get("SUPABASE_URL");
  const secretsRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
  const secret = secretsRaw ? JSON.parse(secretsRaw).default : Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !secret) return json({ error: "Feedback service is not configured." }, 503);
  const headers: Record<string, string> = { "Content-Type": "application/json", "apikey": secret };
  if (secret.startsWith("eyJ")) headers["Authorization"] = `Bearer ${secret}`;
  const response = await fetch(`${url}/rest/v1/rpc/ingest_product_feedback`, {
    method: "POST", headers,
    body: JSON.stringify({ p_project_id: projectId, p_category: category, p_title: title, p_message: message, p_rating: rating }),
  });
  if (!response.ok) {
    const detail = await response.text();
    if (detail.includes("Rate limit exceeded")) return json({ error: "Too many feedback submissions. Try again in a minute." }, 429);
    if (detail.includes("Product not found")) return json({ error: "This product feedback link is unavailable." }, 404);
    if (detail.includes("Invalid feedback") || detail.includes("Title must") || detail.includes("Feedback must") || detail.includes("Rating must")) return json({ error: "Feedback details are invalid." }, 400);
    return json({ error: "Feedback could not be submitted." }, 500);
  }
  return json({ accepted: true }, 202);
});