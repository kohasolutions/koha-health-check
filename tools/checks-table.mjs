#!/usr/bin/env node
// Writes the "What it checks" table in README.md from the check files, between <!-- checks:start --> and
// <!-- checks:end -->. Each file describes its own checks in lines that start with "#:":
//
//   #: Area | `id`, `id` | when it is reported | [Article title](knowledge-base-slug)
//
// It also refuses a check id the code reports and no "#:" line describes, and the reverse, so the table cannot promise
// a check that is not there.
//
//   node tools/checks-table.mjs            write the table
//   node tools/checks-table.mjs --check    exit 1 if README.md is out of date (CI)
import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const ROOT = new URL('..', import.meta.url).pathname
const KB = 'https://kohasolutions.com/knowledge-base/'
const START = '<!-- checks:start -->'
const END = '<!-- checks:end -->'

function fail(message) {
  console.error(`[checks] ${message}`)
  process.exit(1)
}

const files = readdirSync(join(ROOT, 'checks')).filter((f) => f.endsWith('.sh')).sort().map((f) => `checks/${f}`)
const rows = []
const described = new Set()
const reported = new Set()
for (const file of [...files, 'koha-health-check.sh']) {
  const source = readFileSync(join(ROOT, file), 'utf8')
  for (const [, line] of source.matchAll(/^#: (.*)$/gm)) {
    const cells = line.split('|').map((c) => c.trim())
    if (cells.length !== 4) fail(`${file}: a "#:" line needs 4 cells: ${line}`)
    for (const [, id] of cells[1].matchAll(/`([^`]+)`/g)) described.add(id)
    cells[3] = cells[3].replace(/\]\(([a-z0-9-]+)\)/g, `](${KB}$1)`)
    rows.push(`| ${cells.join(' | ')} |`)
  }
  // The id is the argument after the status (khc_result) or after the instance (khc_query).
  for (const [, id] of source.matchAll(/\bkhc_(?:result (?:ok|warn|fail)|query "\$\w+") "?([a-z]+\.[a-z0-9_$]+)/g)) {
    if (id === 'web.$kind') reported.add('web.opac').add('web.staff')
    else reported.add(id)
  }
}
const missing = [...reported].filter((id) => !described.has(id))
const invented = [...described].filter((id) => !reported.has(id))
if (missing.length) fail(`reported by the code but not described in a "#:" line: ${missing.join(', ')}`)
if (invented.length) fail(`described in a "#:" line but never reported: ${invented.join(', ')}`)

const table = ['| Area | Check (`id`) | ✗ / ⚠ when | Article |', '|---|---|---|---|', ...rows].join('\n')
const path = join(ROOT, 'README.md')
const readme = readFileSync(path, 'utf8')
const i = readme.indexOf(START)
const j = readme.indexOf(END)
if (i < 0 || j < i) fail('README.md has no checks markers')
const next = `${readme.slice(0, i + START.length)}\n${table}\n${readme.slice(j)}`
if (!process.argv.includes('--check')) {
  writeFileSync(path, next)
  console.log(`[checks] written: ${rows.length} rows, ${described.size} checks`)
} else if (next !== readme) {
  fail('README.md is out of date: run node tools/checks-table.mjs')
} else {
  console.log(`[checks] README.md lists all ${described.size} checks`)
}
