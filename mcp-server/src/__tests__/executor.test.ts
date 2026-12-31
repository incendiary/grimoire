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

    it("says when a command timed out", async () => {
        await expect(node("setTimeout(() => {}, 60000)", 200)).rejects.toThrow("timed out after 0.2 seconds");
    });

    it("closes stdin, so a command that reads it does not hang", async () => {
        expect(await node("process.stdin.resume().on('end', () => console.log('eof'))", 3000)).toBe("eof");
    });

    it("accepts more than 1 MiB of output", async () => {
        expect(await node("process.stdout.write('x'.repeat(2 ** 21))")).toHaveLength(2 ** 21);
    });
});
