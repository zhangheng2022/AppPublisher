<script setup lang="ts">
import { data } from '../../releases.data'
const { english = false } = defineProps<{ english?: boolean }>()
const { tag, files } = data.current
const labels = english ? ['Download installer', 'Download ZIP'] : ['下载安装包', '下载 ZIP']
const hints = english
  ? ['Includes in-app updates', 'Extract all files and run app_publisher.exe. Update manually.']
  : ['支持应用内更新', '完整解压后运行 app_publisher.exe，手动更新']
</script>

<template>
  <div class="downloads">
    <section v-for="(file, i) in files" :key="file.name">
      <a class="action" :class="{ primary: i === 0 }" :href="file.url" data-umami-event="download"
         :data-umami-event-language="english ? 'en' : 'zh-CN'" :data-umami-event-version="tag"
         :data-umami-event-file="i === 0 ? 'installer' : 'zip'">{{ labels[i] }}</a>
      <p>{{ hints[i] }}</p>
      <small>{{ file.name }} · <span style="white-space: nowrap">{{ file.size }} MiB</span></small>
      <small v-if="file.sha256">SHA-256 <code>{{ file.sha256 }}</code></small>
    </section>
  </div>
</template>
