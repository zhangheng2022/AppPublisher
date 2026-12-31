interface Asset {
  name: string
  size: number
  state: string
  digest?: string | null
}

interface Release {
  tag_name: string
  published_at: string | null
  draft: boolean
  prerelease: boolean
  assets: Asset[]
  body?: string | null
}

function notes(body: string) {
  const result: string[] = []
  for (const line of body.split(/\r?\n/).slice(1)) {
    const text = line.trim()
    if (/^(首次安装|升级前|Setup SHA|ZIP SHA|证书 SHA|#|\*\*Full Changelog)/.test(text)) break
    if (text) result.push(text.replace(/^[•*-]\s*/, '').replace(/\*\*|\x60/g, ''))
    if (result.length === 6) break
  }
  return result
}

function downloads(tag: string, assets: Asset[]) {
  const files = new Map(assets.filter(a => a.state === 'uploaded' && a.size > 0).map(a => [a.name, a]))
  const prefix = 'AppPublisher-' + tag.slice(1) + '+'
  const zip = [...files.keys()].find(name => {
    if (!name.startsWith(prefix)) return false
    const build = /^([1-9]\d{0,4})-Windows-x64\.zip$/.exec(name.slice(prefix.length))
    return build && Number(build[1]) <= 65535 && files.has(name + '.sha256')
  })
  const setup = files.get('AppPublisher-Setup.exe')
  if (!setup || !zip || !files.has('windows-x64.p7m')) return []
  return [setup, files.get(zip)!].map(({ name, size, digest }) => ({
    name,
    url: 'https://github.com/zhangheng2022/AppPublisher/releases/download/' + tag + '/' + encodeURIComponent(name),
    size: (size / 1048576).toFixed(1),
    sha256: digest?.match(/^sha256:([0-9a-f]{64})$/)?.[1]
  }))
}

export function catalog(pages: Release[][]) {
  const entries = pages.flat().flatMap(item => {
    const tag = item.tag_name
    const match = /^v(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})(?:-beta\.([1-9]\d{0,8}))?$/.exec(tag)
    if (!match || match.slice(1, 4).some(n => Number(n) > 65535)) return []
    if (item.draft !== false || !item.published_at || Boolean(match[4]) !== item.prerelease) return []
    const key = [...match.slice(1, 4).map(Number), Number(!item.prerelease), Number(match[4] ?? 0)]
    return [{ tag, key, date: item.published_at.slice(0, 10), notes: notes(item.body ?? ''),
      files: downloads(tag, item.assets), beta: item.prerelease }]
  }).sort((a, b) => b.key.map((value, i) => value - a.key[i]).find(Boolean) ?? 0)

  const current = entries.find(entry => entry.files.length)
  if (!current) throw new Error('没有附件齐全的公开 Windows 版本，停止部署。')
  const { tag, date, files, beta } = current
  return { current: { tag, date, files, beta }, changes: entries.map(({ tag, date, notes }) => ({ tag, date, notes })) }
}
