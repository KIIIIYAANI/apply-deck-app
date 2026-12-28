// Optional outside model for the sweep's quick scoring (e.g. GLM-5.3-Flash).
// Works with any OpenAI-style chat API. Set these in .env (see .env.example):
//   SCORER_BASE_URL, SCORER_API_KEY, SCORER_MODEL
// Your name, phone, email and city are removed before anything is sent.
import { z } from "zod";

const BASE = (process.env.SCORER_BASE_URL || "").replace(/\/+$/, "");
const KEY = process.env.SCORER_API_KEY || "";
export const SCORER_MODEL = process.env.SCORER_MODEL || "";
export const SCORER_ON = Boolean(BASE && KEY && SCORER_MODEL);

const Score = z.object({
  id: z.string(),
  fit_score: z.coerce.number(),
  callback_score: z.coerce.number(),
  velocity: z.coerce.number(),
  why: z.coerce.string().default(""),
  summary: z.coerce.string().default(""),
  keywords: z.array(z.coerce.string()).default([]),
  pay: z.coerce.string().default(""),
});
const clamp = (n) => Math.max(0, Math.min(99, Math.round(n)));

// Keep only what matters for judging fit; drop anything that identifies the person.
export function anonymize(profile) {
  const { name, contact, location, ...rest } = profile || {};
  const esc = (w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  // Each part of the name and the city on its own.
  const words = [
    ...String(name || "").split(/\s+/).map((w) => [w, "[candidate]"]),
    ...String(location || "").split(",").map((w) => [w.trim(), "[home city]"]),
  ].filter(([w]) => w.length > 2);
  let s = JSON.stringify(rest)
    .replace(/[\w.+-]+@[\w-]+\.[\w.-]+/g, "[email]")
    .replace(/\+?\d[\d\s().-]{7,}\d/g, "[phone]");
  for (const [w, tag] of words) s = s.replace(new RegExp(`\\b${esc(w)}\\b`, "gi"), tag);
  return JSON.parse(s);
}

export async function scoreWithOutsideModel(system, profile, jobs) {
  const user = `CANDIDATE PROFILE:\n${JSON.stringify(anonymize(profile))}\n\nJOBS:\n${jobs
    .map((j) => `### id=${j.id}\n${j.title} at ${j.company} (${j.location})\n${j.text.slice(0, 1500)}`)
    .join("\n\n")}

Reply with JSON only, no other text, in exactly this shape:
{"scores":[{"id":"<job id>","fit_score":0,"callback_score":0,"velocity":0,"why":"under 15 words","summary":"under 12 words","keywords":["up to 5, 1-2 words each"],"pay":"as listed, or empty"}]}
All scores are whole numbers from 0 to 99. One entry per job id.`;

  const res = await fetch(`${BASE}/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
    body: JSON.stringify({
      model: SCORER_MODEL,
      temperature: 0.2,
      response_format: { type: "json_object" },
      messages: [{ role: "system", content: system }, { role: "user", content: user }],
    }),
    signal: AbortSignal.timeout(120_000),
  });
  if (!res.ok) throw new Error(`Scoring model returned ${res.status}: ${(await res.text()).slice(0, 200)}`);
  const text = (await res.json()).choices?.[0]?.message?.content || "";
  const json = JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1));
  const ids = new Set(jobs.map((j) => j.id));
  const scores = (json.scores || [])
    .map((s) => Score.safeParse(s))
    .filter((r) => r.success && ids.has(r.data.id))
    .map(({ data: s }) => ({ ...s, fit_score: clamp(s.fit_score), callback_score: clamp(s.callback_score), velocity: clamp(s.velocity), why: s.why.slice(0, 160) }));
  if (!scores.length) throw new Error("Scoring model returned no usable scores.");
  return scores;
}
