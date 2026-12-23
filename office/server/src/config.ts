import path from 'node:path';

export interface Config {
  port: number;
  host: string;
  dataDir: string;
  /** Largest WebSocket frame a client may send (bytes). Bigger messages come as fragments. */
  maxMessage: number;
  /** Fragment size the server uses when it sends large messages. */
  fragSize: number;
  /** Largest stored document: snapshot + log (bytes). Versions and blobs count separately. */
  maxDoc: number;
  /** Largest single log entry (encrypted update), after reassembly. */
  maxEntry: number;
  /** Largest snapshot (encrypted), after reassembly. */
  maxSnapshot: number;
  /** Largest awareness frame (bytes). */
  maxAwareness: number;
  maxVersions: number;
  /** All versions of one document together (bytes). */
  maxVersionBytes: number;
  /** One blob (encrypted bytes). */
  maxBlob: number;
  /** All blobs of one document. */
  maxDocBlobBytes: number;
  /** Unreferenced blobs younger than this are never collected (ms). */
  blobGcGraceMs: number;
  /** Keep this many entry headers below the snapshot for chain proofs (0 = all). */
  chainKeep: number;
  /** Per IP: WebSocket messages per second (token bucket rate) and burst. */
  msgRate: number;
  msgBurst: number;
  /** Per IP: bytes per second received over WebSocket, and burst. */
  byteRate: number;
  byteBurst: number;
  maxConnPerIp: number;
  /** Per IP: HTTP requests per minute (all endpoints). */
  httpPerMin: number;
  /** Per IP: documents created per hour. */
  createPerHour: number;
  /** Password unlock: failures allowed per (doc, IP) and per doc in the window. */
  pwFailPerDocIp: number;
  pwFailPerDoc: number;
  pwWindowMs: number;
  /** Failed joins (wrong read token or unknown doc) per IP per minute before the IP is refused. */
  helloFailPerMin: number;
  /** Take the client IP from the first X-Forwarded-For entry (only behind our own proxy). */
  trustProxy: boolean;
  corsOrigin: string;
  /** Close sockets that did not answer a ping within this time. */
  pingMs: number;
  // --- accounts (Supabase) ---
  /** Supabase project URL. Turns on accounts with JWKS keys from <url>/auth/v1/.well-known/jwks.json. */
  supabaseUrl: string;
  /** Legacy Supabase JWT secret (HS256). Turns on accounts too. */
  jwtSecret: string;
  /** Expected `aud` claim. */
  jwtAudience: string;
  /** Expected `iss` claim ('' = <supabaseUrl>/auth/v1 when supabaseUrl is set, else not checked). */
  jwtIssuer: string;
  /** Explicit JWKS URL (overrides the one derived from supabaseUrl). */
  jwksUrl: string;
  /** Per account: documents owned. */
  quotaDocs: number;
  /** Per account: bytes of all owned documents (log, snapshot, versions, blobs). */
  quotaBytes: number;
  /** Per account: entries in the encrypted document index. */
  quotaIndexEntries: number;
  // --- operations ---
  logLevel: 'debug' | 'info' | 'warn' | 'error' | 'silent';
  /** Bearer token for GET /metrics ('' = open). */
  metricsToken: string;
  /** Maintenance interval: checkpoint, incremental vacuum, flush of rate limits (ms). */
  maintenanceMs: number;
}

const num = (v: string | undefined, d: number) => (v === undefined || v === '' ? d : Number(v));
const MiB = 1024 * 1024;

export function configFromEnv(env: NodeJS.ProcessEnv = process.env): Config {
  return {
    port: num(env.PORT, 8787),
    host: env.HOST ?? '0.0.0.0',
    dataDir: path.resolve(env.DATA_DIR ?? './data'),
    maxMessage: num(env.MAX_MESSAGE_BYTES, 8 * MiB),
    fragSize: num(env.FRAG_BYTES, 1 * MiB),
    maxDoc: num(env.MAX_DOC_BYTES, 256 * MiB),
    maxEntry: num(env.MAX_ENTRY_BYTES, 64 * MiB),
    maxSnapshot: num(env.MAX_SNAPSHOT_BYTES, 128 * MiB),
    maxAwareness: num(env.MAX_AWARENESS_BYTES, 64 * 1024),
    maxVersions: num(env.MAX_VERSIONS, 500),
    maxVersionBytes: num(env.MAX_VERSION_BYTES, 1024 * MiB),
    maxBlob: num(env.MAX_BLOB_BYTES, 50 * MiB),
    maxDocBlobBytes: num(env.MAX_DOC_BLOB_BYTES, 1024 * MiB),
    blobGcGraceMs: num(env.BLOB_GC_GRACE_MS, 24 * 3600 * 1000),
    chainKeep: num(env.CHAIN_KEEP, 0),
    msgRate: num(env.RATE_MSG_PER_SEC, 300),
    msgBurst: num(env.RATE_MSG_BURST, 1000),
    byteRate: num(env.RATE_BYTES_PER_SEC, 8 * MiB),
    byteBurst: num(env.RATE_BYTES_BURST, 64 * MiB),
    maxConnPerIp: num(env.MAX_CONN_PER_IP, 64),
    httpPerMin: num(env.RATE_HTTP_PER_MIN, 600),
    createPerHour: num(env.RATE_CREATE_PER_HOUR, 200),
    pwFailPerDocIp: num(env.PW_FAIL_PER_DOC_IP, 5),
    pwFailPerDoc: num(env.PW_FAIL_PER_DOC, 50),
    pwWindowMs: num(env.PW_WINDOW_MS, 15 * 60 * 1000),
    helloFailPerMin: num(env.HELLO_FAIL_PER_MIN, 20),
    trustProxy: env.TRUST_PROXY === '1' || env.TRUST_PROXY === 'true',
    corsOrigin: env.CORS_ORIGIN ?? '*',
    pingMs: num(env.PING_MS, 30000),
    supabaseUrl: (env.SUPABASE_URL ?? '').replace(/\/+$/, ''),
    jwtSecret: env.SUPABASE_JWT_SECRET ?? '',
    jwtAudience: env.JWT_AUDIENCE ?? 'authenticated',
    jwtIssuer: env.JWT_ISSUER ?? '',
    jwksUrl: env.JWKS_URL ?? '',
    quotaDocs: num(env.QUOTA_DOCS, 1000),
    quotaBytes: num(env.QUOTA_BYTES, 5 * 1024 * MiB),
    quotaIndexEntries: num(env.QUOTA_INDEX_ENTRIES, 10000),
    logLevel: (env.LOG_LEVEL as Config['logLevel']) ?? 'info',
    metricsToken: env.METRICS_TOKEN ?? '',
    maintenanceMs: num(env.MAINTENANCE_MS, 10 * 60 * 1000),
  };
}

export function authEnabled(cfg: Config): boolean {
  return !!(cfg.supabaseUrl || cfg.jwtSecret || cfg.jwksUrl);
}
