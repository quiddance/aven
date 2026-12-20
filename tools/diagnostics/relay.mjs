// Exercise the real Fastify route. The only replacement is its outbound PostHog transport.
import assert from 'node:assert/strict'
import { Database } from 'bun:sqlite'
import { mkdir } from 'node:fs/promises'
import { pathToFileURL } from 'node:url'

// Exercise the dashboard aggregates on actual relay output. The small SQLite translation
// is a fixture check only. The queries must also be run in the isolated PostHog projects.
async function verifyCounts(events) {
  const spec = await Bun.file(import.meta.dir + '/../../docs/diagnostics-dashboard.json').json()
  const db = new Database(':memory:')
  try {
    db.run('CREATE TABLE events(event TEXT, properties TEXT, timestamp TEXT)')
    const insert = db.prepare("INSERT INTO events VALUES (?, ?, '2026-12-19')")
    for (const event of events) insert.run(event.event, JSON.stringify(event.properties))
    const tables = spec.insights.map(insight => {
      const sql = insight.query.source.query
        .replace('{filters}', '1')
        .replaceAll('countIf(', 'sum(')
        .replace('toDate(timestamp)', 'date(timestamp)')
        .replace(/properties\.([a-z_$]+)/g, (_, key) => `json_extract(properties, '$."${key}"')`)
      return db.query(sql).all()
    })
    assert.deepEqual(tables[0], [{ first_installs: 1 }])
    assert.deepEqual(tables[1].sort((a,b) => a.aven_version.localeCompare(b.aven_version)), [
      { aven_version: '1.0.0', total: 1, first_installs: 1, updates: 0 },
      { aven_version: '1.1.0', total: 1, first_installs: 0, updates: 1 },
    ])
    assert.deepEqual(tables[2], [{ day: '2026-12-19', aven_version: '1.1.0', updates: 1 }])
    assert.deepEqual(tables[3], [{ aven_version: '1.1.0', platform: 'macos', os_version: '15.2.0', crashes: 2, errors: 1 }])
    assert.equal(tables[4].length, 3)
    assert.equal(new Set(tables[4].map(row => row.signature)).size, 3)
  } finally {
    db.close()
  }
}

const [, , web, root, registration] = process.argv
const { createApp } = await import(pathToFileURL(web + '/server/app.ts').href)
const outbound = [], inbound = [], logs = []
await mkdir(root + '/assets')
await mkdir(root + '/docs')
await Bun.write(root + '/index.html', '<title>Fixture</title>')
const app = await createApp({
  root,
  log: line => logs.push(line),
  diagnostics: {
    dev: 'phc_dev', production: 'phc_production', region: 'us', symbolBuilds: registration,
    send: async (url, init) => {
      assert.equal(url, 'https://us.i.posthog.com/i/v0/e/')
      assert.deepEqual(init.headers, { 'Content-Type': 'application/json' })
      outbound.push(JSON.parse(init.body))
      return new Response('ok')
    },
  },
})
app.addHook('preHandler', async req => {
  assert.equal(req.headers['user-agent'], 'AvenDiagnostics')
  assert.equal(req.headers['accept-language'], '*')
  for (const name of ['authorization', 'cookie', 'origin', 'referer']) assert.equal(req.headers[name], undefined)
  inbound.push(req.body)
})
app.post('/redirect', async (_, reply) => reply.redirect('/unexpected', 307))
app.post('/unexpected', async (_, reply) => reply.code(204).send())
const address = await app.listen({ host: '127.0.0.1', port: 0 })
try {
  const probe = Bun.spawn([root + '/driver', new URL(address).port], { cwd: root, stderr: 'inherit' })
  const output = await new Response(probe.stdout).text()
  assert.equal(await probe.exited, 0, output)
  const inspected = output.trim().split('\n').map(line => JSON.parse(line))
  assert.equal(inspected.length, 5)
  assert.deepEqual(inspected.slice(2).reverse(), inbound.slice(0, 3))
  assert.deepEqual(inspected.slice(0, 2).map(x => JSON.stringify(x)).sort(), inbound.slice(3, 5).map(x => JSON.stringify(x)).sort())
  assert.equal(logs.length, 1)
  assert.equal(logs[0].route, '/redirect')
  assert.doesNotMatch(JSON.stringify([inspected, inbound, outbound]), /sensitive|999999999/)
  assert.equal(inbound.length, 42)
  assert.equal(outbound.length, 41)
  assert.equal(new Set(outbound.map(e => e.properties.distinct_id)).size, 41)
  for (const e of outbound) {
    assert.equal(e.api_key, 'phc_' + e.properties.environment)
    assert.equal(e.properties.$geoip_disable, true)
    assert.equal(e.properties.$process_person_profile, false)
  }
  const actual = outbound.slice(0, 5)
  assert.ok(actual.every(e => e.api_key === 'phc_dev'))
  assert.deepEqual(actual.map(e => e.properties.kind), ['install', 'install', 'error', 'crash', 'crash'])
  assert.ok(actual.slice(3).every(e => e.properties.aven_build === actual[2].properties.aven_build))
  assert.notEqual(actual[3].properties.$exception_fingerprint, actual[4].properties.$exception_fingerprint)
  assert.equal(actual[2].properties.repeat_band, '100+')
  assert.equal('dev=' + actual[2].properties.aven_build, registration)
  assert.deepEqual(actual[2].properties.aven_offsets, inspected[2].stack.offsets)
  await verifyCounts(actual)
  await Bun.write(root + '/received.json', JSON.stringify(actual[2].properties))
  for (const channel of ['dev', 'production']) {
    const events = outbound.slice(5).filter(e => e.api_key === 'phc_' + channel)
    assert.equal(new Set(events.map(e => e.properties.code)).size, 18)
    assert.equal(events.filter(e => e.event === 'aven_install').length, 1)
    assert.equal(events.filter(e => e.event === 'aven_release_install').length, 1)
    assert.equal(events.filter(e => e.event === '$exception').length, 16)
  }
  console.log('Verified consent, inspector bodies, suppression, grouping and 18 codes across both channels.')
} finally {
  await app.close()
}
