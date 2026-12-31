import { execFile } from "node:child_process";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

const TIMEOUT_MS = 600_000; // ci-local runs whole workflows
const MAX_OUTPUT_BYTES = 16 * 1024 * 1024;

/**
 * Runs one command as an argv array (no shell, so arguments are never interpolated)
 * and returns combined output. Throws, with the output in the message, if the command fails.
 */
export async function executeTool(argv: string[], cwd: string, timeoutMs = TIMEOUT_MS): Promise<string> {
    const [file, ...args] = argv;
    try {
        const run = execFileAsync(file, args, { cwd, timeout: timeoutMs, maxBuffer: MAX_OUTPUT_BYTES });
        run.child.stdin?.end(); // nobody can answer a prompt
        const { stdout, stderr } = await run;
        return [stdout.trim(), stderr.trim() && `[stderr] ${stderr.trim()}`].filter(Boolean).join("\n\n");
    } catch (error: unknown) {
        const err = error as {
            message?: string;
            code?: number | string | null;
            killed?: boolean;
            stdout?: string;
            stderr?: string;
        };
        const timedOut = err.killed && err.code == null;
        throw new Error(
            [
                err.stdout?.trim(),
                err.stderr?.trim() && `[stderr] ${err.stderr.trim()}`,
                timedOut
                    ? `[ERROR] timed out after ${timeoutMs / 1000} seconds`
                    : `[ERROR] exit code ${err.code ?? "unknown"}: ${err.message ?? "unknown error"}`,
            ]
                .filter(Boolean)
                .join("\n\n"),
            { cause: error }
        );
    }
}
