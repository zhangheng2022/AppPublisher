import { defineConfig, type DefaultTheme } from 'vitepress'
import { copyFile, writeFile } from 'node:fs/promises'
import { home, repo, metadata, platformHead } from './metadata.ts'

const stores = [
  ['apple', 'App Store', 'App Store'],
  ['huawei', '华为', 'Huawei Android'],
  ['honor', '荣耀', 'Honor'],
  ['xiaomi', '小米', 'Xiaomi'],
  ['oppo', 'OPPO', 'OPPO'],
  ['vivo', 'vivo', 'vivo'],
  ['tencent', '应用宝', 'Tencent MyApp']
]
const channels = stores.map(([id, text]) => ({ text, link: '/channels/' + id }))
const englishChannels = stores.map(([id, , text]) => ({ text, link: '/en/channels/' + id }))

const chinese: DefaultTheme.Config = {
  nav: [
    { text: '使用文档', link: '/guide', activeMatch: '^/(guide|install|accounts|apps|publish|review|backup|faq)$' },
    { text: '渠道指南', items: channels, activeMatch: '^/channels/' },
    { text: '下载中心', link: '/download' },
    { text: '更新日志', link: '/changes' }
  ],
  sidebar: [
    { text: '使用文档', items: [
      { text: '快速开始', link: '/guide' },
      { text: '安装与更新', link: '/install' },
      { text: '渠道账号与授权', link: '/accounts' },
      { text: '应用与安装包', link: '/apps' },
      { text: '预检与发布', link: '/publish' },
      { text: '审核与上架', link: '/review' },
      { text: '备份与恢复', link: '/backup' },
      { text: '常见问题', link: '/faq' }
    ] },
    { text: '渠道指南', items: channels }
  ],
  search: { provider: 'local', options: { translations: {
    button: { buttonText: '搜索文档', buttonAriaLabel: '搜索文档' },
    modal: {
      displayDetails: '显示详细内容', resetButtonTitle: '清空搜索',
      backButtonTitle: '返回', noResultsText: '未找到相关内容',
      footer: { selectText: '选择', navigateText: '切换', closeText: '关闭',
        selectKeyAriaLabel: '回车', navigateUpKeyAriaLabel: '上', navigateDownKeyAriaLabel: '下', closeKeyAriaLabel: '退出' }
    }
  } } },
  outline: { level: [2, 3], label: '本页目录' },
  docFooter: { prev: '上一篇', next: '下一篇' },
  editLink: { pattern: repo + '/edit/main/site/:path', text: '在 GitHub 上编辑此页' },
  sidebarMenuLabel: '文档目录', returnToTopLabel: '回到顶部',
  navMenuLabel: '主导航', mobileMenuLabel: '菜单', extraMenuLabel: '更多选项',
  skipToContentLabel: '跳到正文', darkModeSwitchLabel: '外观',
  lightModeSwitchTitle: '切换到浅色主题', darkModeSwitchTitle: '切换到深色主题',
  notFound: { title: '页面不存在', quote: '请检查网址，或通过搜索查找文档。', linkText: '返回首页', linkLabel: '返回首页' },
  footer: {
    message: `<a href="${repo}/blob/main/CONTRIBUTING.md">参与贡献</a> · <a href="${repo}/issues/new/choose">问题反馈</a> · <a href="${repo}/blob/main/SECURITY.md">安全报告</a> · <a href="/AppPublisher/faq.html#analytics">访问统计</a> · <a href="${repo}/blob/main/LICENSE">GPL-3.0-only</a>`
  }
}

const english: DefaultTheme.Config = {
  nav: [
    { text: 'User guide', link: '/en/guide', activeMatch: '^/en/(guide|install|accounts|apps|publish|review|backup|faq)' },
    { text: 'Store guides', items: englishChannels, activeMatch: '^/en/channels/' },
    { text: 'Download', link: '/en/download' }
  ],
  sidebar: [
    { text: 'User guide', items: [
      { text: 'Quick start', link: '/en/guide' },
      { text: 'Installation and updates', link: '/en/install' },
      { text: 'Store accounts and access', link: '/en/accounts' },
      { text: 'Apps and packages', link: '/en/apps' },
      { text: 'Preflight and submission', link: '/en/publish' },
      { text: 'Review and release', link: '/en/review' },
      { text: 'Backup and recovery', link: '/en/backup' },
      { text: 'Frequently asked questions', link: '/en/faq' }
    ] },
    { text: 'Store guides', items: englishChannels }
  ],
  outline: { level: [2, 3] },
  footer: {
    message: `<a href="${repo}/blob/main/CONTRIBUTING.md">Contribute</a> · <a href="${repo}/issues/new/choose">Issues</a> · <a href="${repo}/blob/main/SECURITY.md">Security</a> · <a href="/AppPublisher/en/faq.html#analytics">Analytics</a> · <a href="${repo}/blob/main/LICENSE">GPL-3.0-only</a>`
  }
}

export default defineConfig({
  title: 'AppPublisher',
  base: '/AppPublisher/',
  cleanUrls: false,
  locales: {
    root: { label: '简体中文', lang: 'zh-CN', themeConfig: chinese },
    en: { label: 'English', lang: 'en', themeConfig: english }
  },
  sitemap: { hostname: home },
  head: [['link', { rel: 'icon', href: '/AppPublisher/logo.png' }]],
  transformPageData: metadata,
  transformHead: platformHead,
  async buildEnd({ outDir }) {
    await copyFile('assets/publish.png', outDir + '/preview.png')
    // Bing can verify the file even when its crawler sees a cached homepage.
    const bing = process.env.BING_SITE_VERIFICATION
    if (bing) {
      if (!/^[0-9a-f]{32}$/i.test(bing)) throw new Error('Invalid Bing verification ID')
      await writeFile(outDir + '/BingSiteAuth.xml', `<?xml version="1.0"?>\n<users><user>${bing}</user></users>\n`)
    }
  },
  themeConfig: {
    logo: '/logo.png',
    socialLinks: [{ icon: 'github', link: repo, ariaLabel: 'GitHub' }],
    search: { provider: 'local' },
    i18nRouting: (_, route, target) => {
      const page = route.data.relativePath.replace(/^en\//, '')
      const path = page.replace(/index\.md$/, '').replace(/\.md$/, '.html')
      const file = path === 'changes.html' || path === '404.html' ? '' : path
      return (target === 'en' ? '/en/' : '/') + file
    }
  }
})
