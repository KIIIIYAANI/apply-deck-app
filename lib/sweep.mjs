// One job search across many boards. Used by the web app (Sweep) and the Apply Deck ("Find more jobs").
// Finds open roles, drops ones already seen, keeps the newest matches, and scores them (a few low-effort
// AI calls, 10 jobs per call). Nothing is written or sent to employers.
import fs from "fs/promises";
import path from "path";
import * as ai from "./claude.mjs";
import { fetchBoard, prefilter, industryOf, DEFAULT_SOURCES } from "./jobs.mjs";
import { creativeOf, CREATIVE_SEARCH } from "./creative.mjs";

const DATA = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..", "data");
const load = async (n, f) => { try { return JSON.parse(await fs.readFile(path.join(DATA, `${n}.json`), "utf8")); } catch { return f; } };
const save = async (n, v) => (await fs.mkdir(DATA, { recursive: true }), fs.writeFile(path.join(DATA, `${n}.json`), JSON.stringify(v, null, 2)));

// The Deck's search settings live in data/sweep.json (edit it to change what's searched).
export const DEFAULT_SETTINGS = {
  sources: DEFAULT_SOURCES,
  keywords: [],   // empty = every title. Set up fills these in from the jobs you want.
  exclude: [],
  locations: [],
  maxScored: 40,
  maxAgeDays: 21,
  creative: { ...CREATIVE_SEARCH, on: false },   // a second search for creative work, with its own filters
};
export async function loadSettings() {
  const s = await load("sweep", null);
  if (!s) return DEFAULT_SETTINGS;
  return { ...DEFAULT_SETTINGS, ...s, creative: { ...CREATIVE_SEARCH, ...(s.creative || {}) } };
}

export async function runSweep(b, { onProgress = () => {} } = {}) {
  // Without a profile there is nothing to score against, so new jobs come in without AI scores.
  const profile = await load("profile", null);
  const noAI = process.env.DECK_NO_AI === "1" || !profile;
  const sources = b.sources?.length ? b.sources : DEFAULT_SOURCES;
  const cr = b.creative?.on ? b.creative : null;
  const all = [...sources.map((s) => [s, false]), ...(cr?.sources || []).map((s) => [s, true])];
  const errors = [];
  const found = [], foundCreative = [];
  for (const [i, [s, creative]] of all.entries()) {
    onProgress(`Searching ${s}${creative ? " (creative)" : ""} (${i + 1} of ${all.length})…`);
    try { (creative ? foundCreative : found).push(...(await fetchBoard(s))); } catch (e) { errors.push(`${s}: ${e.message}`); }
  }
  const known = await load("jobs", {});
  // Same company + title counts as one job, even when two boards list it.
  const flat = (s) => String(s || "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
  const sig = (j) => `${flat(j.company).split(" ").filter((w) => !/^(inc|llc|ltd|corp|corporation|co|company)$/.test(w)).join("")}|${flat(j.title)}`;
  // Jobs you applied to anywhere (deck, Browse, Any job) never come back as new.
  const applied = (await load("applied", {})).jobs || [];
  const seen = new Set([...Object.values(known), ...applied].map(sig));
  const bare = (u) => String(u || "").toLowerCase().replace(/^https?:\/\/(www\.)?/, "").replace(/[?#].*$/, "").replace(/\/(apply|application)?\/*$/, "");
  const sentUrls = new Set(applied.flatMap((j) => j.urls || []).filter((u) => !/[?&]\w*(jid|id|job|jk)=/i.test(u)).map(bare).filter((u) => u.includes("/")));
  const cutoff = Date.now() - (b.maxAgeDays ?? 21) * 86400000;
  const pick = (list, max) => list
    .filter((j) => !j.postedAt || j.postedAt >= cutoff)
    .filter((j) => !known[j.id] && !sentUrls.has(bare(j.url)) && !sentUrls.has(bare(j.applyUrl)) && !seen.has(sig(j)) && seen.add(sig(j)))
    .sort((a, c) => (c.postedAt || 0) - (a.postedAt || 0))
    .slice(0, Number(max));
  const fresh = [
    ...pick(prefilter(found, b), b.maxScored ?? 40),
    // Creative pass: only titles that are really creative work, with its own (shorter) exclude list.
    ...(cr ? pick(prefilter(foundCreative, { exclude: cr.exclude || [], locations: b.locations || [] }).filter((j) => creativeOf(j)), cr.maxScored ?? 20) : []),
  ];
  found.push(...foundCreative);
  const scored = [];
  for (let i = 0; i < fresh.length; i += 10) {
    onProgress(`${noAI ? "Adding" : "Scoring"} ${Math.min(i + 10, fresh.length)} of ${fresh.length} new matches…`);
    const batch = fresh.slice(i, i + 10);
    // Privacy panel > "Use your AI" off: keep the jobs, skip the AI scores (the deck still shows local scores).
    const scores = noAI
      ? batch.map((j) => ({ id: j.id, why: profile ? "Not scored by AI: AI is off in Privacy" : "Not scored: finish Set up first", summary: "", keywords: [], pay: "" }))
      : await ai.quickScore(profile, batch);
    const all = await load("jobs", {});
    for (const j of batch) {
      const s = scores.find((x) => x.id === j.id);
      if (!s) continue;
      all[j.id] = { ...all[j.id], ...j, listing: j.text, ...s, pay: j.pay || s.pay || "", industry: industryOf(j),
        postedSource: j.postedSource || j.platform, status: "scored", foundAt: Date.now() };
      scored.push(all[j.id]);
    }
    await save("jobs", all);
  }
  return { boardsChecked: all.length, totalOpen: found.length, matchedFilters: fresh.length, scored, errors };
}
