// Run from the checkout. Import the exact release artifact without npm.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { spawnSync } from "node:child_process";

const bundle = readFileSync("_build/js/release/build/studio/studio.js");
const wrapper = Buffer.concat([Buffer.from("const exports={};\n"),bundle,Buffer.from("\nexport default exports;")]);
const { default: {dispatch} } = await import("data:text/javascript;base64," + wrapper.toString("base64"));
const example = name => readFileSync("examples/" + name + ".jsonl", "utf8");
const run = (...args) => JSON.parse(dispatch(...args));
let checks = 0;
function verify(mode, input, key = "", at = 0, codex = false) {
  const params = [mode, "--json"];
  if (codex) params.push("--codex");
  if (key) params.push("--session", key);
  if (at) params.push(mode === "review" ? "--at" : "--through", String(at));
  const cli = spawnSync(process.argv[2], [...params, "-"], { input, encoding: "utf8", timeout: 10000 });
  const report = run(mode, input, key, at, codex);
  assert.deepEqual(report, JSON.parse(cli.stdout));
  assert.equal(cli.status, (mode === "review" ? report.clear : report.clean) ? 0 : 1);
  checks++;
  return report;
}
for (const name of ["retry", "reconciled", "codex", "codex-retry", "disconnect", "damaged", "receipt-conflict"]) {
  const raw = example(name);
  const codex = name.startsWith("codex") || name === "receipt-conflict";
  const desk = run("workspace", raw, "", 0, codex);
  assert.deepEqual(desk.report, verify("replay", raw, "", 0, codex));
  assert.doesNotMatch(JSON.stringify(desk), /SYNTHETIC_|synthetic-command/);
  for (const [i, s] of desk.report.sessions.entries()) {
    const track = desk.tracks[i];
    assert.equal(track.spans.length, s.calls);
    assert.equal(track.peak, Math.max(0, ...s.steps.map(step => step.outstanding)));
    for (const span of track.spans) {
      const pair = s.steps.filter(e => e.id === span.id);
      assert.equal(span.start, pair[0].line);
      assert.equal(span.stop, pair[1]?.line ?? 0);
      assert.equal(span.outcome, pair[1]?.kind ?? "pending");
    }
    for (const line of new Set([1, track.focus, raw.trim().split("\n").length])) {
      verify("check", raw, s.session, line, codex);
      const diff = run("compare", raw, s.session, line, codex);
      assert.deepEqual(diff.review, verify("review", raw, s.session, line, codex));
    }
  }
}
const compare = (text, line) => run("compare", text, "cart", line, false);
assert.equal(compare(example("retry"), 3).overlap, true);
assert.equal(compare(example("retry"), 3).reason, "overlap");
assert.equal(compare(example("retry"), 1).reason, "added");
assert.equal(compare(example("reconciled"), 5).reason, "clear");
assert.equal(run("compare",example("damaged"),"sync",2,false).reason, "repair");
assert.equal(run("compare",example("codex"),"lab:2",9,true).reason, "pending");
const sequential = ["start","call","ok","call","ok","finish"].map((type,i) => JSON.stringify({
  type, session:"cart", seq:i+1, id:i>0&&i<5 ? (i<3?"first":"later") : undefined
})).join("\n");
assert.equal(compare(sequential, 2).reason,"added");
assert.equal(compare(sequential, 2).overlap,false);
assert.equal(compare(example("retry"), 1).overlap, false);
assert.equal(compare(example("reconciled"), 5).review.clear, true);
const late = example("reconciled") + '{"session":"cart","seq":7,"type":"error","id":"charge"}\n';
assert.equal(compare(late, 7).withdrawn, 1);
assert.equal(compare(late, 7).reason,"withdrawn");
verify("review", late, "cart", 7);
const startup = example("codex-retry").trim().split("\n");
startup.splice(1, 0, startup.splice(4, 1)[0]);
assert.equal(verify("replay", startup.join("\n"), "", 0, true).issues[0].code, "pre_turn_warning");
assert.equal(run("compare",startup.join("\n"),"retry:1",4,true).reason,"warning");
for (const data of ["", "  \n", "{", "{\"a\":1,\"a\":2}", "[]", "null", "\uFEFF" + example("retry").replaceAll("\n","\r\n"),
  ...["01", "1.00", "1e0", "1.0000000000000001", "1e350", "-0", "1000000001"].map(seq =>
    '{"session":"x","type":"start","seq":' + seq + '}')]) verify("replay", data);
console.log(checks, "native CLI / JS parity checks passed");
const big = Array.from({length: 10000}, (_, n) => JSON.stringify({
  session:"load", seq:n+1, type: n===0 ? "start" : n===9999 ? "finish" : n%2 ? "call" : "ok",
  id: n && n<9999 ? "c"+Math.ceil(n/2) : undefined
})).join("\n");
const started = performance.now();
const load = run("workspace", big, "", 0, false);
assert.ok(load.report.clean);
assert.equal(load.tracks[0].spans.length, 4999);
console.log("10000 rows / 4999 calls incl. bridge serialization and parse:", Math.round(performance.now()-started), "ms");
