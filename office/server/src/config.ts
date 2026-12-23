import path from 'node:path';

export interface Config {
  port: number;
  host: string;
  dataDir: string;
  /** Largest WebSocket frame a client may send (bytes). */
  maxMessage: number;
  /** Largest stored document: snapshot + log (bytes). Versions count separately. */
  maxDoc: number;
  /** Largest awareness frame (bytes). */
  maxAwareness: number;
  maxVersions: number;
  /** All versions of one document together (bytes). */
  maxVersionBytes: number;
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
  /** Failed HELLOs (wrong read token or unknown doc) per IP per minute before the IP is refused. */
  helloFailPerMin: number;
  /** Take the client IP from the first X-Forwarded-For entry (only behind our own proxy). */
  trustProxy: boolean;
  corsOrigin: string;
  /** Close sockets that did not answer a ping within this time. */
  pingMs: number;
}

const num = (v: string | undefined, d: number) => (v === undefined || v === '' ? d : Number(v));

export function configFromEnv(env: NodeJS.ProcessEnv = process.env): Config {
  return {
    port: num(env.PORT, 8787),
    host: env.HOST ?? '0.0.0.0',
    dataDir: path.resolve(env.DATA_DIR ?? './data'),
    maxMessage: num(env.MAX_MESSAGE_BYTES, 8 * 1024 * 1024),
    maxDoc: num(env.MAX_DOC_BYTES, 64 * 1024 * 1024),
    maxAwareness: num(env.MAX_AWARENESS_BYTES, 64 * 1024),
    maxVersions: num(env.MAX_VERSIONS, 500),
    maxVersionBytes: num(env.MAX_VERSION_BYTES, 512 * 1024 * 1024),
    msgRate: num(env.RATE_MSG_PER_SEC, 300),
    msgBurst: num(env.RATE_MSG_BURST, 1000),
    byteRate: num(env.RATE_BYTES_PER_SEC, 8 * 1024 * 1024),
    byteBurst: num(env.RATE_BYTES_BURST, 32 * 1024 * 1024),
    maxConnPerIp: num(env.MAX_CONN_PER_IP, 64),
    httpPerMin: num(env.RATE_HTTP_PER_MIN, 120),
    createPerHour: num(env.RATE_CREATE_PER_HOUR, 200),
    pwFailPerDocIp: num(env.PW_FAIL_PER_DOC_IP, 5),
    pwFailPerDoc: num(env.PW_FAIL_PER_DOC, 50),
    pwWindowMs: num(env.PW_WINDOW_MS, 15 * 60 * 1000),
    helloFailPerMin: num(env.HELLO_FAIL_PER_MIN, 20),
    trustProxy: env.TRUST_PROXY === '1' || env.TRUST_PROXY === 'true',
    corsOrigin: env.CORS_ORIGIN ?? '*',
    pingMs: num(env.PING_MS, 30000),
  };
}
