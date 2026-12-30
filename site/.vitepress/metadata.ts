import type { HeadConfig, PageData } from 'vitepress'

export const home = 'https://zhangheng2022.github.io/AppPublisher/'
export const repo = 'https://github.com/zhangheng2022/AppPublisher'

export function metadata(page: PageData) {
  if (page.relativePath === '404.md') return
  const path = page.relativePath.replace(/index\.md$/, '').replace(/\.md$/, '.html')
  const english = path.startsWith('en/')
  const local = path.replace(/^en\//, '')
  const canonical = home + path
  const title = page.title + ' | AppPublisher'
  const image = home + 'preview.png'
  const head: HeadConfig[] = [
    ['link', { rel: 'canonical', href: canonical }],
    ['meta', { property: 'og:type', content: 'website' }],
    ['meta', { property: 'og:site_name', content: 'AppPublisher' }],
    ['meta', { property: 'og:title', content: title }],
    ['meta', { property: 'og:description', content: page.description }],
    ['meta', { property: 'og:url', content: canonical }],
    ['meta', { property: 'og:image', content: image }],
    ['meta', { name: 'twitter:card', content: 'summary_large_image' }]
  ]
  if (['', 'download.html', 'guide.html'].includes(local)) {
    head.push(
      ['link', { rel: 'alternate', hreflang: 'zh-CN', href: home + local }],
      ['link', { rel: 'alternate', hreflang: 'en', href: home + 'en/' + local }]
    )
  }
  const subject = local === '' ? {
    '@type': 'SoftwareApplication', name: 'AppPublisher', applicationCategory: 'DeveloperApplication',
    operatingSystem: 'Windows x64', sameAs: repo, screenshot: image,
    downloadUrl: canonical + 'download.html', license: repo + '/blob/main/LICENSE'
  } : { '@type': 'WebPage', name: page.title, inLanguage: english ? 'en' : 'zh-CN' }
  head.push(['script', { type: 'application/ld+json' }, JSON.stringify({
    '@context': 'https://schema.org', ...subject, url: canonical, description: page.description
  }).replaceAll('<', '\\u003c')])
  page.frontmatter.head = [...(page.frontmatter.head ?? []), ...head]
}

// Only public verification values are rendered. Do not send credentials to the client.
export function platformHead({ page }: { page: string }) {
  const head: HeadConfig[] = []
  if (page === 'index.md') {
    for (const [name, content] of [
      ['google-site-verification', process.env.GOOGLE_SITE_VERIFICATION],
      ['msvalidate.01', process.env.BING_SITE_VERIFICATION]
    ]) {
      if (!content) continue
      if (!/^[\w-]+$/.test(content)) throw new Error('Invalid site verification value: ' + name)
      head.push(['meta', { name, content }])
    }
  }
  const id = process.env.UMAMI_WEBSITE_ID
  if (id && page !== '404.md') {
    if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id)) throw new Error('Invalid Umami website ID')
    head.push(
      ['script', { src: '/AppPublisher/analytics.js', defer: '' }],
      ['script', {
        src: 'https://cloud.umami.is/script.js', defer: '', 'data-website-id': id,
        'data-domains': new URL(home).hostname, 'data-before-send': 'cleanAnalytics',
        'data-exclude-search': 'true', 'data-exclude-hash': 'true', 'data-do-not-track': 'true'
      }]
    )
  }
  return head
}
