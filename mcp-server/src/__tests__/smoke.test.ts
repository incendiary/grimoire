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
            stdio: ["pipe", "ignore", "ignore"],
        });
        const timer = setTimeout(() => child.kill(), 10_000);
        const code = await new Promise((done) => child.on("exit", done));
        clearTimeout(timer);
        expect(code).toBe(1);
    }, 15_000);
});

