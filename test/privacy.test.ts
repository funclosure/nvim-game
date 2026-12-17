// No personal details in the repo: no one's home folder, no email address, no tailnet host, in any tracked file.
// The same check as Wohn's own (its test/privacy.test.ts), since everything here is public and anyone may add to it.
// On your own machine you can forbid more words, kept out of the repo: WOHN_PRIVATE_WORDS="name,host,project" bun test.
import { test, expect } from "bun:test";
import { resolve } from "node:path";

const root = resolve(import.meta.dir, "..");
const tracked = Bun.spawnSync(["git", "ls-files", "-z"], { cwd: root }).stdout.toString().split("\0").filter(Boolean);
/** a file's text, or null for a binary one (a NUL in its first 8 KB) */
async function textOf(f: string): Promise<string | null> {
  const b = new Uint8Array(await Bun.file(`${root}/${f}`).arrayBuffer());
  return b.subarray(0, 8192).includes(0) ? null : new TextDecoder().decode(b);
}
// (placeholders a doc or test may use for "your home folder")
const HOME_OK = "(?:me|you|someone|example|<[^>]+>)";
const PATTERNS: [string, RegExp][] = [
  ["a home folder", new RegExp(`(?<![\\w.-])/Users/(?!${HOME_OK}(?![\\w.-]))[A-Za-z0-9._-]+`, "g")],
  // (on Linux: /home/<name>/…, with a folder after it, so an API route such as "/home/undo" isn't one)
  ["a home folder", new RegExp(`(?<![\\w.-])/home/(?!${HOME_OK}/)[A-Za-z0-9._-]+/`, "g")],
  ["a home folder, as Claude Code names it", new RegExp(`-Users-(?!${HOME_OK}-)[A-Za-z0-9]+-`, "g")],
  ["an email address", /[\w.+-]+@[\w-]+(?:\.[\w-]+)*\.[A-Za-z]{2,}\b/g],
  ["a tailnet host", /\b[\w-]+\.ts\.net\b/g],
];
// (addresses anyone may see: examples, and GitHub's noreply ones)
const EMAIL_OK = /@(?:[\w-]+\.)*example\.(?:com|org)$|@users\.noreply\.github\.com$/;
const own = (process.env.WOHN_PRIVATE_WORDS ?? "").split(",").map((w) => w.trim()).filter((w) => w.length >= 3);

test("the tree is there", () => expect(tracked.length).toBeGreaterThan(20));
test("no personal details in any tracked file", async () => {
  const found: string[] = [];
  for (const f of tracked) {
    const t = await textOf(f).catch(() => null);
    if (t === null) continue;
    for (const [what, re] of PATTERNS)
      for (const m of t.match(re) ?? []) if (what !== "an email address" || !EMAIL_OK.test(m)) found.push(`${f}: ${what}: ${m}`);
    for (const w of own) if (new RegExp(`\\b${w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "i").test(t)) found.push(`${f}: a word of WOHN_PRIVATE_WORDS`);
  }
  expect(found).toEqual([]);
});
