// "Subscription mode": send requests through the Claude Code command line,
// which is signed in to your Claude plan. No API key, no extra charge;
// usage counts toward your plan's normal limits.
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { z } from "zod";

export function findClaudeBin() {
  const candidates = [
    process.env.CLAUDE_BIN,
    path.join(os.homedir(), ".local/bin/claude"),
    path.join(os.homedir(), ".claude/local/claude"),
    "/opt/homebrew/bin/claude",
    "/usr/local/bin/claude",
    ...(process.env.PATH || "").split(":").map((d) => path.join(d, "claude")),
  ].filter(Boolean);
  return candidates.find((p) => existsSync(p)) || null;
}

export async function askClaudeCode(bin, { system, user, schema, effort }) {
  const { $schema, ...jsonSchema } = z.toJSONSchema(schema); // CLI rejects the $schema header
  const args = [
    "-p",
    "--output-format", "json",
    "--json-schema", JSON.stringify(jsonSchema),
    "--system-prompt", system,
    "--tools", "",            // pure text generation: no file, shell or web access
    "--strict-mcp-config",    // don't load MCP servers
    "--setting-sources", "",  // don't load your Claude Code settings or hooks
    "--no-session-persistence",
    "--model", "opus",
    "--effort", effort,
  ];
  // Make sure the CLI uses your plan login, not an API key that happens to be set.
  const env = { ...process.env };
  delete env.ANTHROPIC_API_KEY;
  delete env.ANTHROPIC_AUTH_TOKEN;

  const out = await new Promise((resolve, reject) => {
    const child = spawn(bin, args, { env, cwd: os.tmpdir(), stdio: ["pipe", "pipe", "pipe"] });
    let stdout = "", stderr = "";
    child.stdout.on("data", (d) => (stdout += d));
    child.stderr.on("data", (d) => (stderr += d));
    const timer = setTimeout(() => { child.kill(); reject(new Error("Claude took too long (over 5 minutes). Try again.")); }, 300_000);
    child.on("error", (e) => { clearTimeout(timer); reject(e); });
    child.on("close", (code) => {
      clearTimeout(timer);
      if (code !== 0 && !stdout) return reject(new Error(friendly(stderr) || `Claude Code exited with code ${code}.`));
      resolve(stdout);
    });
    child.stdin.end(user);
  });

  let msg;
  try { msg = JSON.parse(out); } catch { throw new Error("Couldn't read Claude Code's response. Try again."); }
  if (msg.is_error) throw new Error(friendly(msg.result || msg.subtype || "") || "Claude Code reported an error.");
  let data = msg.structured_output;
  if (data == null && typeof msg.result === "string") {
    const m = msg.result.match(/\{[\s\S]*\}/);
    try { data = m ? JSON.parse(m[0]) : null; } catch { data = null; }
  }
  const parsed = schema.safeParse(data);
  if (!parsed.success) throw new Error("Claude's answer didn't match the expected format. Try again.");
  return parsed.data;
}

function friendly(text) {
  if (/log ?in|auth|credential|not logged/i.test(text)) return "Claude Code isn't signed in. Open a terminal, run `claude`, and sign in with your Claude account once.";
  if (/limit|usage|quota|rate/i.test(text)) return "You've hit your Claude plan's usage limit for now. It resets after a while; try again later.";
  return text.trim().split("\n").slice(-3).join(" ").slice(0, 300);
}
