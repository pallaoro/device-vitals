// Smoke test: start the server over stdio, list its tools, call both, check the answers.
import { spawn } from "node:child_process";
import assert from "node:assert/strict";

const child = spawn(process.execPath, ["server/index.js"], { stdio: ["pipe", "pipe", "inherit"] });
let buffer = "";
const waiting = new Map();
child.stdout.on("data", (chunk) => {
	buffer += chunk;
	let at;
	while ((at = buffer.indexOf("\n")) >= 0) {
		const line = buffer.slice(0, at);
		buffer = buffer.slice(at + 1);
		if (!line.trim()) continue;
		const message = JSON.parse(line);
		waiting.get(message.id)?.(message);
	}
});
let next = 1;
const send = (method, params) =>
	new Promise((resolve) => {
		const id = next++;
		waiting.set(id, resolve);
		child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
	});

const init = await send("initialize", {
	protocolVersion: "2025-06-18",
	capabilities: {},
	clientInfo: { name: "device-vitals-test", version: "0" },
});
assert.equal(init.result.serverInfo.name, "device-vitals");
child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" })}\n`);

const tools = (await send("tools/list", {})).result.tools;
assert.deepEqual(tools.map((t) => t.name).sort(), ["vitals_report", "vitals_space"]);
for (const t of tools) assert.equal(t.annotations.readOnlyHint, true, `${t.name} must be read-only`);

const report = await send("tools/call", { name: "vitals_report", arguments: { seconds: 0 } });
const reportText = report.result.content[0].text;
assert.match(reportText, /^Disk {4}/m);
assert.match(reportText, /^Verdict: /m);

const space = await send("tools/call", { name: "vitals_space", arguments: {} });
assert.match(space.result.content[0].text, /^SIZE {6}KIND/m);

const bad = await send("tools/call", { name: "vitals_report", arguments: { seconds: 999 } });
assert.ok(bad.result?.isError || bad.error, "out-of-range seconds is refused");

child.kill();
console.log(`ok: ${tools.length} read-only tools, report and space answer, bad input refused`);
