// Recruiter intro backend. stdin: {history:[{role,text}], known:["Label", ...] (labels only, never the values)}; prints one recruiter turn as JSON.
import fs from "fs";
const { recruiterTurn } = await import("../lib/claude.mjs");
const input = JSON.parse(fs.readFileSync(0, "utf8") || "{}");
try {
  console.log(JSON.stringify(await recruiterTurn((input.history || []).slice(-24), input.known || [])));
} catch (e) {
  console.log(JSON.stringify({ error: e.message }));
}
