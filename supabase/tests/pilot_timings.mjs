// Optional local PGlite timings. Call after verifying the same fixture and
// role. Each sample is one sequential read including JS result decoding.
// Only static operation names and durations leave the fixture.
export async function timePilotRead(operation, read) {
  if (process.env.JENTRA_PILOT_TIMINGS !== "1") return;
  const samples = [];
  for (let i = 0; i < 5; i++) {
    const start = performance.now();
    await read();
    samples.push(performance.now() - start);
  }
  samples.sort((a, b) => a - b);
  console.log(JSON.stringify({
    pilotRead: operation, engine: "pglite", requests: samples.length,
    medianMs: Number(samples[2].toFixed(2)), maxMs: Number(samples.at(-1).toFixed(2)),
  }));
}
