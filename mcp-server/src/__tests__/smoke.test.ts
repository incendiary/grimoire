import { describe, it, expect } from "vitest";
import { spawn } from "node:child_process";
import { resolve } from "node:path";

describe("MCP server scaffold", () => {
    it("loads without error", async () => {
        // Validates the module can be imported (basic smoke test)
        const loader = await import("../loader.js");
        expect(loader.loadRegistry).toBeDefined();
    });

    it("exits after an uncaught exception", async () => {
        const boom = "data:text/javascript,setTimeout(() => { throw new Error('boom') }, 1500)";
        // stdin stays open, as with a connected client, so only the handler can end the process.
        const child = spawn(process.execPath, ["--import", "tsx", "--import", boom, "src/server.ts"], {
            cwd: resolve(import.meta.dirname, "../.."),
            stdio: ["pipe", "ignore", "pipe"],
        });
        let log = "";
        child.stderr.on("data", (chunk) => (log += chunk));
        const timer = setTimeout(() => child.kill(), 10_000);
        const code = await new Promise((done) => child.on("close", done));
        clearTimeout(timer);
        expect(code).toBe(1);
        // Node also exits 1 by default, so require the handler's own log line.
        expect(log).toContain("Uncaught exception, exiting");
    }, 15_000);
});

