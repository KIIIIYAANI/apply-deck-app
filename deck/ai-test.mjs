// "Test connection" in AI settings: one tiny request to the chosen AI. Prints {ok, message}.
import { z } from "zod";
const out = (ok, message) => console.log(JSON.stringify({ ok, message }));
try {
  const ai = await import("../lib/claude.mjs");
  const s = ai.providerStatus();
  if (!s.ok) { out(false, s.message); process.exit(0); }
  const r = await ai.ping();
  out(true, `Connected. The AI answered: "${String(r).slice(0, 80)}"`);
} catch (e) { out(false, e.message); }
