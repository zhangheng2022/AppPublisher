---
title: 版本更新日志与历史源码
description: 按版本查看 AppPublisher 的功能变化、修复内容、发布日期、GitHub Release 和对应源码，找到适用的 Windows 版本。
sidebar: false
aside: false
editLink: false
prev: false
next: false
---

<script setup>
import { data } from './releases.data'
const repo = 'https://github.com/zhangheng2022/AppPublisher'
</script>

# 更新日志

[下载 Windows 版](./download.html) · [安装与更新](./install.html)

<section v-for="item in data.changes" :key="item.tag" class="release">
  <h2><a :href="repo + '/releases/tag/' + item.tag">{{ item.tag }}</a></h2>
  <time>{{ item.date }}</time> · <a :href="repo + '/tree/' + item.tag">查看源码</a>
  <ul v-if="item.notes.length">
    <li v-for="(line, i) in item.notes" :key="i">{{ line }}</li>
  </ul>
  <p v-else>请点击版本号查看完整发布说明。</p>
</section>
