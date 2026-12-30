import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { catalog } from '../releases.ts'

function release(tag: string) {
  const zip = 'AppPublisher-' + tag.slice(1) + '+5-Windows-x64.zip'
  return {
    tag_name: tag, draft: false, prerelease: tag.includes('-beta.'), published_at: '2026-01-01',
    assets: [zip, zip + '.sha256', 'AppPublisher-Setup.exe', 'windows-x64.p7m']
      .map(name => ({ name, state: 'uploaded', size: 1, digest: 'sha256:' + 'a'.repeat(64) }))
  }
}

test('sorts across pages by numeric version and prefers stable at equal version', () => {
  const beta = release('v1.0.0-beta.10')
  const older = release('v1.0.0-beta.9')
  const stable = release('v1.0.0')
  assert.equal(catalog([[older], [beta]]).current.tag, beta.tag_name)
  assert.equal(catalog([[beta, stable]]).current.tag, stable.tag_name)
  assert.equal(catalog([[stable, release('v1.1.0-beta.1')]]).current.tag, 'v1.1.0-beta.1')
})

test('does not publish drafts, invalid tags or private metadata', () => {
  const invalid = [
    { ...release('v9.0.0'), draft: true }, { ...release('v8.0.0'), published_at: null },
    { ...release('v7.0.0'), prerelease: true }, release('v6.0.0/other')
  ]
  const item = { ...release('v1.0.0'), body: 'Title\n• 改善体验\nSetup SHA-256 hidden', author: 'private' }
  const output = catalog([[...invalid, item]])
  assert.deepEqual(output.changes, [{ tag: 'v1.0.0', date: '2026-01-01', notes: ['改善体验'] }])
  assert.doesNotMatch(JSON.stringify(output), /private|hidden|windows-x64\.p7m/)
  assert.equal(output.current.files[0].sha256, 'a'.repeat(64))
})

test('incomplete releases fall back to complete artifacts or abort deployment', () => {
  for (let i = 0; i < 4; i++) {
    const partial = release('v2.0.0')
    partial.assets[i].state = 'open'
    assert.throws(() => catalog([[partial]]), /没有附件齐全/)
    assert.equal(catalog([[partial, release('v1.0.0')]]).current.tag, 'v1.0.0')
  }
  const empty = release('v1.0.0')
  empty.assets[0].size = 0
  assert.throws(() => catalog([[empty]]))
})

const base = 'https://zhangheng2022.github.io/AppPublisher/'
const read = (file: string) => readFileSync('.vitepress/dist/' + file, 'utf8')

test('preserves public URLs, assets and section links under the Pages base', () => {
  const pages = ['index', 'download', 'changes', 'guide', 'install', 'apps', 'accounts', 'publish', 'review', 'backup', 'faq',
    ...['apple', 'huawei', 'honor', 'xiaomi', 'oppo', 'vivo', 'tencent'].map(key => 'channels/' + key)]
  for (const name of pages) {
    const html = read(name + '.html')
    assert.equal(html.match(/<h1\b/g)?.length, 1, name)
    assert.doesNotMatch(html, /windows-x64\.p7m|\/releases\/latest\//)
    for (const [, link] of html.matchAll(/\b(?:href|src)="([^"]+)"/g)) {
      const url = new URL(link, base + name + '.html')
      assert.equal(url.protocol, 'https:', link)
      if (url.origin !== new URL(base).origin) continue
      assert.ok(url.href.startsWith(base), link)
      const target = read(decodeURIComponent(url.pathname.slice('/AppPublisher/'.length)) || 'index.html')
      if (url.hash) assert.ok(target.includes('id="' + decodeURIComponent(url.hash.slice(1)) + '"'), name + ' ' + link)
    }
  }
})

test('download links, digests and source match the selected public release before JavaScript runs', () => {
  const html = read('download.html')
  const { current, changes } = catalog(JSON.parse(readFileSync('../releases.json', 'utf8').replace(/^\uFEFF/, '')))
  for (const file of current.files) {
    assert.ok(html.includes('href="' + file.url + '"'))
    if (file.sha256) assert.ok(html.includes(file.sha256))
  }
  assert.match(html, /%2B\d+-Windows-x64\.zip/)
  assert.ok(html.includes('/archive/refs/tags/' + current.tag + '.zip'))
  assert.equal(read('changes.html').match(/class="release"/g)?.length, changes.length)
})
