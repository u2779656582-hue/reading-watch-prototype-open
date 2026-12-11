export const duration = 1500;

export function newSession(task, now, random = Math.random) {
  const pick = (min, max) => min + Math.floor(random() * (max - min + 1));
  return {
    task, startedAt: now, runningSince: now, carried: 0,
    probes: [pick(360, 600), pick(960, 1260)].map(offset => ({ offset, presentedAt: null, answer: null })),
  };
}

export function elapsed(session, now) {
  const running = session.runningSince === null ? 0 : Math.max(0, now - session.runningSince) / 1000;
  return Math.min(duration, session.carried + running);
}

export function togglePause(session, now) {
  const carried = elapsed(session, now);
  if (session.runningSince !== null) {
    for (const probe of session.probes) {
      if (probe.presentedAt !== null && probe.answer === null) probe.expired = true;
    }
  }
  return { ...session, carried, runningSince: session.runningSince === null ? now : null };
}

export function getProbe(session, now, visible) {
  if (session.runningSince === null || !visible) return null;
  return session.probes.find(probe => !probe.expired && probe.answer === null && (
    probe.presentedAt === null
      ? elapsed(session, now) >= probe.offset && elapsed(session, now) < probe.offset + 120
      : now - probe.presentedAt < 120000
  )) ?? null;
}
