/** STRESS_LONG=1 (npm run soak) = long runs; default = quick runs for npm test. */
export const quick = () => process.env.STRESS_LONG !== '1'
