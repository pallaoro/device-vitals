// device-vitals as an MCP server: two read-only tools that run the bundled vitals.sh.
// The checks live in the script alone; this file only passes its output along.
import { execFile } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { McpServer } from "@modelcontextprotocol/server";
import { StdioServerTransport } from "@modelcontextprotocol/server/stdio";
import * as z from "zod/v4";

const script = join(dirname(fileURLToPath(import.meta.url)), "vitals.sh");

// Apps launched from the Dock get a minimal PATH; the script needs sysctl, lsof and
// memory_pressure (system folders) and finds docker where Homebrew or Docker put it.
const PATH = [
	process.env.PATH,
	"/usr/bin",
	"/bin",
	"/usr/sbin",
	"/sbin",
	"/usr/local/bin",
	"/opt/homebrew/bin",
]
	.filter(Boolean)
	.join(":");

function run(args) {
	return new Promise((resolve) => {
		execFile(
			"/bin/bash",
			[script, ...args],
			{ env: { ...process.env, PATH }, timeout: 180_000, maxBuffer: 4 * 1024 * 1024 },
			(error, stdout, stderr) => {
				const text = stdout.trim();
				if (error && !text) {
					resolve({
						content: [{ type: "text", text: `vitals.sh failed: ${stderr.trim() || error.message}` }],
						isError: true,
					});
					return;
				}
				resolve({ content: [{ type: "text", text }] });
			},
		);
	});
}

const readOnly = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false };

const server = new McpServer({ name: "device-vitals", version: "0.1.0" });

server.registerTool(
	"vitals_report",
	{
		title: "Check this computer's vitals",
		description:
			"Free disk space and how fast it is falling, swap, memory, the apps using the most memory, " +
			"and the likely cause when the disk fills up (swap growth, a macOS update download, Docker). " +
			"Use first when the disk is full or filling, the computer is slow, or the user asks about its health. " +
			"It samples for `seconds` (default 15) to measure the trend.",
		inputSchema: z.object({
			seconds: z
				.number()
				.int()
				.min(0)
				.max(60)
				.optional()
				.describe("How long to sample the trend; 0 skips sampling. Default 15."),
		}),
		annotations: readOnly,
	},
	async ({ seconds }) => run(["report", String(seconds ?? 15)]),
);

server.registerTool(
	"vitals_space",
	{
		title: "List what could free disk space",
		description:
			"Lists what could be deleted to free disk space, biggest first, each with how to clear it and a KIND: " +
			"safe (a cache that is recreated on demand), tool (prune with its own command), " +
			"ask (the user decides: Downloads, Trash, browser cache, an ended agent session's temp folder), " +
			"never (holds data or is in use). This tool deletes nothing. Show the user the items and their " +
			"commands; never present a 'never' item as something to delete. Sizes overstate what deleting " +
			"gives back on APFS, so suggest checking free space again afterwards. Takes up to a minute.",
		inputSchema: z.object({}),
		annotations: readOnly,
	},
	async () => run(["space"]),
);

await server.connect(new StdioServerTransport());
