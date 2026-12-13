// Which candidates are installed. When a hosted install records a candidate,
// supabase/migrations keeps a copy under the version the hosted ledger gave it,
// with the same name after the 14-digit version and the same content
// (docs/verification/dev-install-20261118/installation-record.json).
// Candidates through 20261020 (assurance) were copied before these suites
// existed and are ordinary tracked migrations here.
import { readFile, readdir } from "node:fs/promises";

const migrations = new URL("../migrations/", import.meta.url);
const candidates = new URL("./", import.meta.url);
const versioned = /^\d{14}_.+\.sql$/;
const rest = name => name.slice(15);
let copies;

// Tracked migration name -> candidate name. Throws when a copy differs from its
// candidate: an installed candidate never changes.
export function installedCopies() {
  return copies ??= (async () => {
    const [tracked, available] = await Promise.all([readdir(migrations), readdir(candidates)]);
    const byRest = new Map(available.filter(name => versioned.test(name) && name > "20261020999999")
      .map(name => [rest(name), name]));
    const found = new Map();
    for (const name of tracked.filter(name => versioned.test(name)).sort()) {
      const candidate = byRest.get(rest(name));
      if (!candidate) continue;
      const [copy, source] = await Promise.all([
        readFile(new URL(name, migrations), "utf8"),
        readFile(new URL(candidate, candidates), "utf8"),
      ]);
      if (copy.replaceAll("\r\n", "\n") !== source.replaceAll("\r\n", "\n")) {
        throw new Error("Installed migration " + name + " differs from candidate " + candidate + ".");
      }
      found.set(name, candidate);
    }
    return found;
  })();
}

// Tracked migration names without the installed candidates' copies, for suites
// that apply those candidates themselves.
export async function withoutInstalledCopies(names) {
  const found = await installedCopies();
  return names.filter(name => !found.has(name));
}

// For runners against `supabase start`, whose schema already holds every
// installed candidate: the candidate's SQL, or a note when it is installed.
export async function unlessInstalled(candidate, sql) {
  const found = await installedCopies();
  return [...found.values()].includes(candidate)
    ? "-- " + candidate + " is installed through supabase/migrations; not applied again.\n"
    : sql;
}
