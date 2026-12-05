// Read-only, loopback-only identity/profile check. Never signs in or provisions.
const project = 'demo-axiora-01';
const targets = [
  {email: 'qa-admin@axiora.test', role: 'admin'},
  {email: 'qa-driver@axiora.test', role: 'user'},
];
async function read(port, path) {
  const response = await fetch(`http://127.0.0.1:${port}${path}`, {
    headers: {Authorization: 'Bearer owner'}, redirect: 'error',
    signal: AbortSignal.timeout(10000),
  });
  if (response.status === 404) return null;
  if (!response.ok) throw new Error(`Local QA read failed: port ${port}, HTTP ${response.status}`);
  return response.json();
}
(async () => {
  const users = [];
  let page;
  do {
    const accounts = await read(9099, `/identitytoolkit.googleapis.com/v1/projects/${project}/accounts:batchGet?maxResults=1000${page ? `&nextPageToken=${encodeURIComponent(page)}` : ''}`);
    if (!Array.isArray(accounts?.users)) throw new Error('Invalid local QA Auth response');
    users.push(...accounts.users);
    page = accounts.nextPageToken;
  } while (page);
  const checks = [];
  for (const target of targets) {
    const user = users.find(u => u.email?.toLowerCase() === target.email);
    const profile = user ? await read(8085,
      `/v1/projects/${project}/databases/(default)/documents/users/${encodeURIComponent(user.localId)}`) : null;
    checks.push({...target, exists: !!user, enabled: !!user && !user.disabled,
      emailVerified: user?.emailVerified === true,
      profileRoleMatches: profile?.fields?.role?.stringValue === target.role});
  }
  console.log(JSON.stringify({project, accountCount: users.length, checks,
    ready: checks.every(c => c.exists && c.enabled && c.emailVerified && c.profileRoleMatches), writesPerformed: 0}));
})().catch(error => {console.error(error.message); process.exitCode = 1;});
