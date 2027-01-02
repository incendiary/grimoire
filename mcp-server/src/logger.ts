import { appendFileSync, mkdirSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const LOG_DIR = resolve(__dirname, "../logs");
const LOG_FILE = resolve(LOG_DIR, "mcp-server.log");

// Ensure log directory exists on module load
try {
    mkdirSync(LOG_DIR, { recursive: true });
} catch {
    // If we can't create logs dir, we'll fall back to stderr only
}

type LogLevel = "INFO" | "WARN" | "ERROR" | "DEBUG";

function timestamp(): string {
    return new Date().toISOString();
}

function formatMessage(level: LogLevel, context: string, message: string, meta?: Record<string, unknown>): string {
    const base = `[${timestamp()}] [${level}] [${context}] ${message}`;
    if (meta && Object.keys(meta).length > 0) {
        return `${base} ${JSON.stringify(meta)}`;
    }
    return base;
}

function write(level: LogLevel, context: string, message: string, meta?: Record<string, unknown>): void {
    const line = formatMessage(level, context, message, meta);

    // Always write to stderr (MCP uses stdout for protocol, stderr for diagnostics)
    process.stderr.write(`${line}\n`);

    // Also persist to file
    try {
        appendFileSync(LOG_FILE, `${line}\n`);
    } catch {
        // Fail silently — logging should never crash the server
    }
}

export const logger = {
    info: (context: string, message: string, meta?: Record<string, unknown>) =>
        write("INFO", context, message, meta),

    warn: (context: string, message: string, meta?: Record<string, unknown>) =>
        write("WARN", context, message, meta),

    error: (context: string, message: string, meta?: Record<string, unknown>) =>
        write("ERROR", context, message, meta),

    debug: (context: string, message: string, meta?: Record<string, unknown>) =>
        write("DEBUG", context, message, meta),

    /** Log file path for diagnostics */
    logFile: LOG_FILE,
};
