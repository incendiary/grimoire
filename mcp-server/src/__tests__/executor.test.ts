import { describe, it, expect } from "vitest";
import { executeTool } from "../executor.js";

const node = (code: string, timeoutMs?: number) =>
    executeTool([process.execPath, "-e", code], process.cwd(), timeoutMs);

describe("executeTool", () => {
    it("returns the output of a successful run", async () => {
        expect(await node("console.log('fine')")).toBe("fine");
    });

    it("rejects when the command fails, so the server sets isError", async () => {
        await expect(node("console.log('bad hash'); process.exit(3)")).rejects.toThrow(/bad hash[\s\S]*exit code 3/);
    });
});
