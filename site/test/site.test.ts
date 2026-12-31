import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import test from 'node:test'
import { catalog } from '../releases.ts'

function release(tag: string, build = '5') {
  const zip = 'AppPublisher-' + tag.slice(1) + '+' + build + '-Windows-x64.zip'
  return {
    tag_name: tag, draft: false, prerelease: tag.includes('-beta.'), published_at: '2026-01-01',
    assets: [zip, zip + '.sha256', 'AppPublisher-Setup.exe', 'windows-x64.p7m']
      .map(name => ({ name, state: 'uploaded', size: 1, digest: 'sha256:' + 'a'.repeat(64) }))
  }
}

test('Windows version and matching ZIP boundaries agree with the updater', () => {
  const cases: Record<string, string[]> = JSON.parse(readFileSync('test/windows-versions.json', 'utf8'))
  for (const [kind, versions] of Object.entries(cases)) {
    for (const version of versions) {
      const [tag, build] = version.split('+')
      const read = () => catalog([[release('v' + tag, build)]])
      if (kind === 'valid') assert.equal(read().current.tag, 'v' + tag)
      else assert.throws(read, version)
    }
  }
  assert.throws(() => catalog([[{ ...release('v1.1.0'), assets: release('v1.0.0').assets }]]))
})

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

const paired = ['index', 'download', 'guide', 'install', 'apps', 'accounts', 'publish', 'review', 'backup', 'faq',
  ...['apple', 'huawei', 'honor', 'xiaomi', 'oppo', 'vivo', 'tencent'].map(key => 'channels/' + key)]
const pages = [...paired, ...paired.map(name => 'en/' + name), 'changes']

test('preserves public URLs, assets and section links under the Pages base', () => {
  for (const name of pages) {
    const html = read(name + '.html')
    assert.equal(html.match(/<h1\b/g)?.length, 1, name)
    assert.doesNotMatch(html, /windows-x64\.p7m|\/releases\/latest\//)
    for (const [, link] of html.matchAll(/\b(?:href|src)="([^"]+)"/g)) {
      const url = new URL(link, base + name + '.html')
      assert.equal(url.protocol, 'https:', link)
      if (url.origin !== new URL(base).origin) continue
      assert.ok(url.href.startsWith(base), link)
      const path = decodeURIComponent(url.pathname.slice('/AppPublisher/'.length))
      const target = read(url.pathname.endsWith('/') ? path + 'index.html' : path)
      if (url.hash) assert.ok(target.includes('id="' + decodeURIComponent(url.hash.slice(1)) + '"'), name + ' ' + link)
    }
  }
})

test('each language links to its own user and store guides', () => {
  for (const locale of ['', 'en/']) {
    const guide = read(locale + 'guide.html')
    for (const page of paired) {
      if (page === 'index' || page === 'download') continue
      const link = '/AppPublisher/' + locale + page + '.html'
      assert.ok(guide.includes('href="' + link + '"'), link)
    }
  }
})

test('download links, digests and source match the selected public release before JavaScript runs', () => {
  const html = read('download.html')
  const english = read('en/download.html')
  const { current, changes } = catalog(JSON.parse(readFileSync('../releases.json', 'utf8').replace(/^\uFEFF/, '')))
  for (const file of current.files) {
    assert.ok(html.includes('href="' + file.url + '"'))
    assert.ok(english.includes('href="' + file.url + '"'))
    if (file.sha256) assert.ok(english.includes(file.sha256))
    if (file.sha256) assert.ok(html.includes(file.sha256))
  }
  assert.match(html, /%2B\d+-Windows-x64\.zip/)
  assert.ok(html.includes('/archive/refs/tags/' + current.tag + '.zip'))
  assert.ok(english.includes('/archive/refs/tags/' + current.tag + '.zip'))
  for (const version of [html, english]) {
    assert.equal(version.match(/data-umami-event="download"/g)?.length, 3)
    for (const type of ['installer', 'zip', 'source']) assert.ok(version.includes('data-umami-event-file="' + type + '"'))
  }
  assert.equal(read('changes.html').match(/class="release"/g)?.length, changes.length)
})

test('every public page is discoverable once and only real translations are paired', () => {
  const sitemap = read('sitemap.xml')
  const urls = [...sitemap.matchAll(/<loc>(.*?)<\/loc>/g)].map(m => m[1])
  const titles = new Set(), summaries = new Set()
  assert.equal(urls.length, pages.length)
  assert.ok(readFileSync('.vitepress/dist/preview.png').length > 0)
  for (const name of pages) {
    const url = base + (name + '.html').replace(/index\.html$/, '')
    const head = read(name + '.html').split('</head>')[0]
    const lang = name.startsWith('en/') ? 'en' : 'zh-CN'
    const local = name.replace(/^en\//, '')
    assert.ok(urls.includes(url), name)
    assert.ok(head.includes('<html lang="' + lang + '"'))
    assert.ok(head.includes('rel="canonical" href="' + url + '"'))
    assert.ok(head.includes('property="og:url" content="' + url + '"'))
    const title = head.match(/<title>(.+?)<\/title>/)![1]
    const description = head.match(/name="description" content="([^"]+)"/)![1]
    titles.add(title)
    summaries.add(description)
    const data = JSON.parse(head.match(/<script type="application\/ld\+json">(.+?)<\/script>/)![1])
    assert.equal(data.url, url)
    assert.equal(data.description, description)
    assert.equal(data['@type'], local === 'index' ? 'SoftwareApplication' : 'WebPage')
    const alternates = [...head.matchAll(/<link rel="alternate" hreflang="([^"]+)" href="([^"]+)"/g)]
    const path = local === 'index' ? '' : local + '.html'
    const pairs = paired.includes(local)
      ? { 'zh-CN': base + path, en: base + 'en/' + path } : {}
    assert.deepEqual(Object.fromEntries(alternates.map(m => [m[1], m[2]])), pairs)
  }
  assert.equal(titles.size, pages.length)
  assert.equal(summaries.size, pages.length)
})

test('verification and tracking are opt-in, scoped to the public site', () => {
  const bing = process.env.BING_SITE_VERIFICATION
  assert.equal(existsSync('.vitepress/dist/BingSiteAuth.xml'), !!bing)
  if (bing) assert.ok(read('BingSiteAuth.xml').includes(`<users><user>${bing}</user></users>`))
  for (const name of pages) {
    const head = read(name + '.html').split('</head>')[0]
    assert.equal(head.includes('google-site-verification'), name === 'index' && !!process.env.GOOGLE_SITE_VERIFICATION)
    assert.equal(head.includes('msvalidate.01'), name === 'index' && !!process.env.BING_SITE_VERIFICATION)
    assert.equal(head.includes('cloud.umami.is/script.js'), !!process.env.UMAMI_WEBSITE_ID)
    if (process.env.UMAMI_WEBSITE_ID) {
      for (const attribute of ['data-exclude-search', 'data-exclude-hash', 'data-do-not-track']) {
        assert.ok(head.includes(attribute + '="true"'))
      }
      assert.ok(head.includes('data-domains="zhangheng2022.github.io"'))
    }
  }
})
