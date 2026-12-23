// SEC-18: a hostile server cannot make the client run Argon2id with 1 GiB and 20 passes.
import { describe, expect, it } from 'vitest';
import { ARGON2_DEFAULT, argon2AboveDefault, parseArgon2Params } from '../src/index';

describe('Argon2 bounds (SEC-18)', () => {
  it('refuses params above 256 MiB, 6 passes, 4 lanes', () => {
    expect(() => parseArgon2Params('argon2id$v=19$m=1048576,t=20,p=1')).toThrow(/out of bounds/);
    expect(() => parseArgon2Params('argon2id$v=19$m=524288,t=3,p=1')).toThrow(/out of bounds/);
    expect(() => parseArgon2Params('argon2id$v=19$m=65536,t=7,p=1')).toThrow(/out of bounds/);
    expect(() => parseArgon2Params('argon2id$v=19$m=65536,t=3,p=8')).toThrow(/out of bounds/);
    expect(parseArgon2Params('argon2id$v=19$m=262144,t=6,p=4')).toEqual({ m: 262144, t: 6, p: 4 });
  });
  it('flags params above the default for a warning', () => {
    expect(argon2AboveDefault(ARGON2_DEFAULT)).toBe(false);
    expect(argon2AboveDefault({ m: 131072, t: 3, p: 1 })).toBe(true);
    expect(argon2AboveDefault({ m: 65536, t: 4, p: 1 })).toBe(true);
  });
});
