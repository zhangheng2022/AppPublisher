<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useData } from 'vitepress'
import { data } from '../../releases.data'
import light from '../../assets/publish.png'
import dark from '../../assets/publish-dark.png'

const { isDark } = useData()
const mounted = ref(false)
onMounted(() => { mounted.value = true })
const preview = computed(() => isDark.value ? dark : light)

const { english = false } = defineProps<{ english?: boolean }>()
const steps = english ? [
  ['apps', 'Check your build', 'Verify the app identifier, version and signature of each APK or IPA.'],
  ['publish', 'Review each store', 'Reuse release notes and check store-specific settings before confirming.'],
  ['review', 'Follow the review', 'Check the status of each submission and take rejected changes back to a draft.']
] : [
  ['apps', '核对签名包', '按应用管理 APK 和 IPA，检查版本与签名。'],
  ['publish', '逐个渠道预检', '共用更新说明，按需调整渠道设置，确认后再上传或提审。'],
  ['review', '跟踪审核进度', '按批次查询结果，核实未确认的请求，把驳回意见带回草稿。']
]
</script>

<template>
  <main class="product" :class="{ english }">
    <section class="hero">
      <div>
        <h1 v-if="english">Manage updates across app stores</h1>
        <h1 v-else>一个工作台，<br>管理多商店发布</h1>
        <p v-if="english">AppPublisher is an open-source desktop tool for updating existing Android and iOS listings with signed APKs and IPAs.</p>
        <p v-else>用开源桌面工具 AppPublisher 更新已上架的 Android 和 iOS 应用。导入签名包，核对各渠道资料，跟踪审核进度。</p>
        <div class="actions">
          <a class="action primary" href="./download.html">
            <svg width="18" height="18" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <path d="M12 3v12m-5-5 5 5 5-5M4 16v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/>
            </svg>
            {{ english ? 'Download for Windows' : '下载 Windows 版' }}
          </a>
          <a class="action" href="./guide.html">{{ english ? 'Quick start' : '快速开始' }}</a>
        </div>
        <p class="version">Windows x64 · {{ data.current.tag }} · {{ data.current.beta ? (english ? 'Public beta' : '公开测试版') : (english ? 'Stable' : '正式版') }}</p>
      </div>
      <div class="preview">
        <a :href="preview" target="_blank" rel="noopener" :aria-label="english ? 'Open release settings screenshot in a new tab' : '查看发布设置大图（新窗口）'">
          <img :src="mounted ? preview : undefined" width="1100" height="690" :alt="english ? 'Release notes and Huawei settings for a sample app' : '松林笔记的更新说明和华为发布设置'">
        </a>
      </div>
    </section>
    <nav class="steps" :aria-label="english ? 'Release workflow' : '发布流程'">
      <a v-for="[key, title, text] in steps" :key="key" :href="'./' + key + '.html'">
        <h2>{{ title }}
          <svg width="20" height="20" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <path d="M4 12h16m-6-6 6 6-6 6"/>
          </svg>
        </h2>
        <p>{{ text }}</p>
      </a>
    </nav>
    <section v-if="english" class="scope">
      <h2>Which stores can I update?</h2>
      <p>Adapters cover the App Store, Huawei Android, Honor, Xiaomi, OPPO, vivo and Tencent MyApp. The English guides include the Chinese labels used in the app.</p>
      <p>Only some read-only Apple queries have been tested with live accounts. The six Android integrations still await live testing. Try the beta offline with a separate OS account and leave store access disabled.</p>
      <a href="./accounts.html">Store requirements and guides</a>
    </section>
    <section v-else class="scope">
      <h2>支持哪些商店？</h2>
      <p>支持更新已上架的应用。选择商店，查看所需凭证、资料和审核流程。</p>
      <div class="stores">
        <a href="./channels/apple.html">App Store</a>
        <a href="./channels/huawei.html">华为 Android</a>
        <a href="./channels/honor.html">荣耀</a>
        <a href="./channels/xiaomi.html">小米</a>
        <a href="./channels/oppo.html">OPPO</a>
        <a href="./channels/vivo.html">vivo</a>
        <a href="./channels/tencent.html">应用宝</a>
      </div>
      <p>Apple 已完成部分真实账号的只读验证，六个安卓渠道尚未实号联调。Beta 请用独立系统用户离线体验，不要授权商店账号。</p>
      <a href="https://github.com/zhangheng2022/AppPublisher/blob/main/docs/channel-acceptance.md">查看各渠道验证进度</a>
    </section>
  </main>
</template>
