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
  /**
   * Legacy switch (TRUST_PROXY=1). It used to take the first, client-chosen
   * X-Forwarded-For entry (SEC-05). It now means trustProxyHops = 1.
   */
  trustProxy: boolean;
  /**
   * Number of proxies in front of the server that append to X-Forwarded-For
   * (0 = off, the default: the socket address counts). The client address is
   * the entry that many places from the right (the one the outermost trusted
   * proxy appended). Example dps: Traefik only = 1.
   */
  trustProxyHops: number;
  /**
   * Trusted proxy addresses / CIDR ranges (comma list, TRUSTED_PROXIES).
   * When set, the server walks X-Forwarded-For from the right and skips every
   * entry inside these ranges; the first other entry is the client. Wins over
   * trustProxyHops.
   */
  trustedProxies: string[];
  /**
   * Cloudflare in front (TRUST_CLOUDFLARE=1): when the address found above is
   * a Cloudflare edge address (cloudflareIps), take CF-Connecting-IP instead.
   */
  trustCloudflare: boolean;
  /** Cloudflare ranges (CLOUDFLARE_IPS, comma list). Default: the published list of 2026-12. */
  cloudflareIps: string[];
  /** IPv6 clients are limited per /64 (one host gets a whole /64). Prefix length used for keys. */
  ipv6Prefix: number;
  /** Close a socket that sent no valid HELLO within this time (ms). */
  helloTimeoutMs: number;
  /** Largest frame before HELLO (bytes); fragments are refused before HELLO. */
  preHelloMax: number;
  /** Sockets per IP that have not sent a HELLO yet. */
  maxPreHelloPerIp: number;
  /** All fragment buffers of all sockets together (bytes). */
  maxFragmentBytes: number;
  /** An open fragment sequence without a new part for this long is dropped (ms). */
  fragmentIdleMs: number;
  /** Password unlock backoff: base delay after the free tries (ms), doubling, up to pwBackoffMaxMs. */
  pwBackoffMs: number;
  pwBackoffMaxMs: number;
  /** Delay added to every unlock attempt of a document that is under attack (more than pwFailPerDoc failures in the window). */
  pwDocDelayMs: number;
  /** Inbox: messages one account may send per hour, and per receiver. */
  inboxPerSenderHour: number;
  inboxPerPairDay: number;
  /** Inbox: messages from one sender that may wait in one receiver's inbox. */
  inboxPerSenderCap: number;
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
  /** Bearer token for GET /metrics. Without one, /metrics answers 404 unless metricsOpen is set. */
  metricsToken: string;
  /** METRICS_OPEN=1: serve /metrics without a token (only on a private network). */
  metricsOpen: boolean;
  /** Maintenance interval: checkpoint, incremental vacuum, flush of rate limits (ms). */
  maintenanceMs: number;
}

const num = (v: string | undefined, d: number) => (v === undefined || v === '' ? d : Number(v));
const list = (v: string | undefined) => (v ?? '').split(',').map((x) => x.trim()).filter(Boolean);
const MiB = 1024 * 1024;

/** Cloudflare edge ranges (https://www.cloudflare.com/ips/, 2026-12). Override with CLOUDFLARE_IPS. */
export const CLOUDFLARE_IPS = [
  '173.245.48.0/20',
  '103.21.244.0/22',
  '103.22.200.0/22',
  '103.31.4.0/22',
  '141.101.64.0/18',
  '108.162.192.0/18',
  '190.93.240.0/20',
  '188.114.96.0/20',
  '197.234.240.0/22',
  '198.41.128.0/17',
  '162.158.0.0/15',
  '104.16.0.0/13',
  '104.24.0.0/14',
  '172.64.0.0/13',
  '131.0.72.0/22',
  '2400:cb00::/32',
  '2606:4700::/32',
  '2803:f800::/32',
  '2405:b500::/32',
  '2405:8100::/32',
  '2a06:98c0::/29',
  '2c0f:f248::/32',
];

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
    trustProxyHops: num(env.TRUST_PROXY_HOPS, env.TRUST_PROXY === '1' || env.TRUST_PROXY === 'true' ? 1 : 0),
    trustedProxies: list(env.TRUSTED_PROXIES),
    trustCloudflare: env.TRUST_CLOUDFLARE === '1' || env.TRUST_CLOUDFLARE === 'true',
    cloudflareIps: env.CLOUDFLARE_IPS ? list(env.CLOUDFLARE_IPS) : CLOUDFLARE_IPS,
    ipv6Prefix: num(env.IPV6_PREFIX, 64),
    helloTimeoutMs: num(env.HELLO_TIMEOUT_MS, 10_000),
    preHelloMax: num(env.PRE_HELLO_MAX_BYTES, 4096),
    maxPreHelloPerIp: num(env.MAX_PRE_HELLO_PER_IP, 16),
    maxFragmentBytes: num(env.MAX_FRAGMENT_BYTES, 512 * MiB),
    fragmentIdleMs: num(env.FRAGMENT_IDLE_MS, 30_000),
    pwBackoffMs: num(env.PW_BACKOFF_MS, 30_000),
    pwBackoffMaxMs: num(env.PW_BACKOFF_MAX_MS, 60 * 60 * 1000),
    pwDocDelayMs: num(env.PW_DOC_DELAY_MS, 1000),
    inboxPerSenderHour: num(env.INBOX_PER_SENDER_HOUR, 60),
    inboxPerPairDay: num(env.INBOX_PER_PAIR_DAY, 20),
    inboxPerSenderCap: num(env.INBOX_PER_SENDER_CAP, 20),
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
    metricsOpen: env.METRICS_OPEN === '1' || env.METRICS_OPEN === 'true',
    maintenanceMs: num(env.MAINTENANCE_MS, 10 * 60 * 1000),
  };
}

export function authEnabled(cfg: Config): boolean {
  return !!(cfg.supabaseUrl || cfg.jwtSecret || cfg.jwksUrl);
}
