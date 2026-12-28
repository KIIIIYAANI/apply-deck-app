// "Connect your own AI": which model does the writing and scoring.
// The choice lives in data/ai.json (provider, model, address; no secrets).
// The key comes from the macOS Keychain: Apply Deck passes it to each script as AI_API_KEY.
// It is never written to a file or a log.
import fs from "node:fs";
import path from "node:path";
import { z } from "zod";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
export const CONFIG_FILE = path.join(ROOT, "data", "ai.json");

// The OpenAI-style providers all use the same /chat/completions call.
export const PRESETS = {
  "claude-plan": { label: "Claude (my Claude plan, no key)", needsKey: false },
  anthropic: { label: "Claude (API key)", needsKey: true, model: "claude-opus-5-5" },
  openai: { label: "OpenAI / ChatGPT (API key)", needsKey: true, baseURL: "https://api.openai.com/v1" },
  gemini: { label: "Google Gemini (API key)", needsKey: true, baseURL: "https://generativelanguage.googleapis.com/v1beta/openai" },
  openrouter: { label: "OpenRouter (many models, one key)", needsKey: true, baseURL: "https://openrouter.ai/api/v1" },
  local: { label: "Local model on this Mac (Ollama or LM Studio)", needsKey: false, baseURL: "http://localhost:11434/v1" },
  custom: { label: "Other OpenAI-compatible service", needsKey: false },
};

export function loadConfig() {
  try {
    const c = JSON.parse(fs.readFileSync(CONFIG_FILE, "utf8"));
    if (c && PRESETS[c.provider]) return c;
  } catch {}
  return null;
}

/** Sends one request to an OpenAI-style chat API and returns JSON that matches the schema. */
export async function askOpenAIStyle(cfg, { system, user, schema }) {
  const base = String(cfg.baseURL || PRESETS[cfg.provider]?.baseURL || "").replace(/\/+$/, "");
  if (!base) throw new Error("No address is set for this AI. Open AI settings and add it.");
  if (!cfg.model) throw new Error("No model name is set. Open AI settings and type the model name.");
  const key = process.env.AI_API_KEY || "";
  const { $schema, ...jsonSchema } = z.toJSONSchema(schema);
  const sys = `${system}\n\nAnswer with one JSON object only, no other text. It must match this JSON schema:\n${JSON.stringify(jsonSchema)}`;
  const send = async (format) => {
    const body = { model: cfg.model, messages: [{ role: "system", content: sys }, { role: "user", content: user }] };
    if (format) body.response_format = format;
    return fetch(`${base}/chat/completions`, {
      method: "POST",
      headers: { "Content-Type": "application/json", ...(key ? { Authorization: `Bearer ${key}` } : {}) },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(300_000),
    });
  };
  // Strict JSON first; some services don't know that option, so try simpler ones.
  let res;
  for (const f of [{ type: "json_schema", json_schema: { name: "answer", schema: jsonSchema } }, { type: "json_object" }, null]) {
    try { res = await send(f); } catch (e) { throw new Error(`Couldn't reach ${base}: ${e.message}`); }
    if (res.status !== 400 && res.status !== 422) break;
  }
  if (res.status === 401 || res.status === 403) throw new Error("The AI service did not accept the key. Check the key in AI settings.");
  if (res.status === 404) throw new Error(`The AI service did not find model "${cfg.model}" (or the address is wrong).`);
  if (res.status === 429) throw new Error("The AI service says you hit a rate or usage limit. Try again later.");
  if (!res.ok) throw new Error(`The AI service returned ${res.status}: ${(await res.text()).slice(0, 200)}`);
  const text = (await res.json()).choices?.[0]?.message?.content || "";
  let data = null;
  try { data = JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1)); } catch {}
  const parsed = schema.safeParse(data);
  if (!parsed.success) throw new Error("The AI's answer did not have the expected format. Try again, or pick a stronger model.");
  return parsed.data;
}
