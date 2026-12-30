"""Build the project site from trusted Markdown and public GitHub release metadata."""
import json
import re
import shutil
import sys
from html import escape
from pathlib import Path
from urllib.parse import quote

from markdown import markdown

ROOT = Path(__file__).resolve().parent
OUT = ROOT.parent / "build" / "pages"
REPO = "https://github.com/zhangheng2022/AppPublisher"
GUIDES = ["guide", "install", "accounts", "apps", "publish", "review", "faq"]
NAV = {"guide": "使用文档", "download": "下载中心", "changes": "更新日志", "faq": "常见问题"}
SUMMARY = "用 AppPublisher 管理已有应用的多商店更新。导入已签名的 APK 或 IPA，预检渠道资料、提交更新并跟踪审核。"


def releases(pages):
    result = []
    for group in pages:
        for item in group:
            match = re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?", item["tag_name"])
            if not match or item["draft"] or not item["published_at"]:
                continue
            if bool(match[4]) != item["prerelease"]:
                continue
            key = tuple(map(int, match.groups()[:3])) + (not match[4], int(match[4] or 0))
            assets = {a["name"]: a for a in item["assets"] if a["state"] == "uploaded" and a["size"] > 0}
            result.append((key, item, assets))
    result.sort(key=lambda entry: entry[0], reverse=True)
    return result


def candidate(items):
    for _, item, assets in items:
        tag = item["tag_name"]
        pattern = rf"AppPublisher-{re.escape(tag[1:])}\+\d+-Windows-x64\.zip"
        archive = next((name for name in assets if re.fullmatch(pattern, name)), None)
        if archive and {archive + ".sha256", "AppPublisher-Setup.exe", "windows-x64.p7m"} <= assets.keys():
            return item, assets["AppPublisher-Setup.exe"], assets[archive]
    raise ValueError("No complete public Windows release. Keep the previous site online.")


def button(href, text, primary=False):
    return f'<a href="{href}" class="button{" primary" if primary else ""}">{text}</a>'


def write(name, title, content):
    active = "guide" if name in GUIDES[:-1] else name
    links = "".join(
        f'<a href="{key}.html"' + (' aria-current="page"' if active == key else "") + f'>{label}</a>'
        for key, label in NAV.items()
    )
    logo = '<a href="./" class="brand"><img src="assets/logo.png" alt="" width="32" height="32">AppPublisher</a>'
    page = f"""<!doctype html>
<html lang="zh-CN"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · AppPublisher</title>
<meta name="description" content="{SUMMARY}">
<link rel="icon" href="assets/logo.png">
<link rel="stylesheet" href="assets/site.css">
<script src="assets/theme.js" defer></script>
</head><body>
<a class="skip" href="#content">跳到正文</a>
<header><div class="wrap top">{logo}
<nav aria-label="主导航">{links}<a href="{REPO}">GitHub ↗</a></nav>
<button id="theme" hidden type="button" aria-label="切换明暗主题"></button></div></header>
<main id="content" class="wrap">{content}</main>
<footer><div class="wrap foot">{logo}<a href="{REPO}/blob/main/CONTRIBUTING.md">参与贡献</a>
<a href="{REPO}/issues/new/choose">问题反馈</a><a href="{REPO}/blob/main/SECURITY.md">安全报告</a>
<a href="{REPO}/blob/main/LICENSE">GPL-3.0-only</a></div></footer>
</body></html>"""
    (OUT / f"{name}.html").write_text(page, encoding="utf-8")


def home(item):
    channel = "BETA" if item["prerelease"] else "正式版"
    write("index", "多商店应用发布工作台", f"""
<section class="hero">
<div><div class="label"><span></span> WINDOWS x64 · {channel}</div>
<h1>一个工作台，<br>管理多商店发布</h1>
<p>导入已签名的 APK 或 IPA，按渠道核对版本、准备更新说明，跟踪审核进度。</p>
<div class="actions">{button("download.html", "↓　下载 Windows 版", True)}{button("guide.html", "快速开始　→")}</div>
</div>
<a href="assets/publish.png" class="shot" aria-label="查看发布设置大图">
<div class="bar"><i></i><i></i><i></i></div>
<picture><source media="(prefers-color-scheme: dark)" srcset="assets/publish-dark.png">
<img src="assets/publish.png" width="1100" height="690" alt="为松林笔记设置通用更新说明和华为渠道发布方式"></picture>
</a></section>
<section class="steps" aria-label="发布流程">
<a href="apps.html"><small>01　/　准备</small><h2>核对签名包 <span>↗</span></h2><p>按应用管理 APK 和 IPA，查看版本、签名与本地副本。</p></a>
<a href="publish.html"><small>02　/　发布</small><h2>逐个渠道预检 <span>↗</span></h2><p>共用更新说明，按需调整渠道设置。核对每个目标后再确认上传或提审。</p></a>
<a href="review.html"><small>03　/　跟踪</small><h2>查看审核结果 <span>↗</span></h2><p>按批次查询进度，核实未确认的请求，把驳回意见带回草稿。</p></a>
</section>
<section class="scope"><h2>支持哪些商店？</h2><p>App Store、华为 Android、荣耀、小米、OPPO、vivo 和应用宝。仅适用于已上架应用的版本更新。</p>
<p>Apple 已完成部分真实账号的只读验证，六个安卓渠道尚未实号联调。Beta 请使用独立系统用户离线体验，不要授权商店账号。</p>
<a href="{REPO}/blob/main/docs/channel-acceptance.md">查看各渠道验证进度 ↗</a></section>""")


def download(item, setup, archive):
    tag = item["tag_name"]
    url = f"{REPO}/releases"
    channel = "公开测试版" if item["prerelease"] else "正式版"

    def asset(file, label, primary):
        href = f"{url}/download/{tag}/{quote(file['name'])}"
        digest = file.get("digest") or ""
        checksum = ""
        if re.fullmatch("sha256:[0-9a-f]{64}", digest):
            checksum = f'<small>SHA-256</small><code>{digest[7:]}</code>'
        return f"""<div class="file">{button(href, label, primary)}
        <p>{escape(file['name'])} · {file['size'] / 1048576:.1f} MiB</p>{checksum}</div>"""

    write("download", "下载中心", f"""
<article class="single">
<div class="label">WINDOWS x64　/　{channel}</div><h1>下载 AppPublisher</h1>
<p>{tag}　·　{item["published_at"][:10]}　·　<a href="{url}/tag/{tag}">GitHub 发布说明 ↗</a></p>
<blockquote>Beta 体验请用独立系统用户，勿授权商店。升级前从托盘退出并<a href="install.html">备份整个本地库</a>。Windows 可能提示未知发布者，请先核对自签名证书和文件摘要。</blockquote>
<div class="files">{asset(setup, "↓　下载安装包", True)}{asset(archive, "↓　下载 ZIP", False)}</div>
<p>安装版提供应用内更新。ZIP 需要完整解压，手动运行 app_publisher.exe，不会自动检查更新。</p>
<h2>核对下载文件</h2>
<p>在下载目录打开 PowerShell，执行以下命令。依次将文件摘要和证书指纹与<a href="{url}/tag/{tag}">对应版本的记录</a>核对。不一致时请勿运行。</p>
<pre><code>Get-FileHash .\\AppPublisher-Setup.exe -Algorithm SHA256
(Get-AuthenticodeSignature .\\AppPublisher-Setup.exe).SignerCertificate.GetCertHashString('SHA256')</code></pre>
<h2>源码与其他版本</h2>
<p><a href="{REPO}/archive/refs/tags/{tag}.zip">下载 {tag} 对应源码</a>　·　<a href="changes.html">查看历史版本</a></p>
<p>macOS 暂无公开安装包，可参照<a href="{REPO}/blob/main/CONTRIBUTING.md">开发指南</a>使用 Flutter 和 Xcode 构建。历史版本的许可与构建说明以对应标签为准。</p></article>""")


def changes(items):
    entries = []
    for _, item, _ in items:
        tag = item["tag_name"]
        lines = [s.strip() for s in (item["body"] or "").splitlines() if s.strip()]
        notes = []
        for line in lines[1:]:
            if line.startswith(("首次安装", "升级前", "Setup SHA", "ZIP SHA", "#", "**Full Changelog")):
                break
            if len(notes) < 6:
                text = line.replace("**", "").replace(chr(96), "").lstrip("•- ")
                notes.append(f"<li>{escape(text)}</li>")
        if not notes:
            notes.append("<li>请在 GitHub 发布页查看该版本的说明。</li>")
        entries.append(f"""<section class="entry"><small>{item['published_at'][:10]}</small>
        <h2><a href="{REPO}/releases/tag/{tag}">{tag} ↗</a></h2><ul>{''.join(notes)}</ul>
        <a href="{REPO}/tree/{tag}">查看源码</a></section>""")
    write("changes", "更新日志", '<article class="single"><h1>更新日志</h1>' + "".join(entries) + "</article>")


def guides():
    content = {key: (ROOT / "guide" / f"{key}.md").read_text(encoding="utf-8") for key in GUIDES}
    titles = {key: body.splitlines()[0].removeprefix("# ") for key, body in content.items()}
    for i, (key, body) in enumerate(content.items()):
        links = "".join(
            f'<a href="{k}.html"' + (' aria-current="page"' if k == key else "") + f'>{v}</a>'
            for k, v in titles.items()
        )
        following = GUIDES[i + 1] if i + 1 < len(GUIDES) else "guide"
        article = markdown(body, extensions=["fenced_code", "tables"])
        write(key, titles[key], f"""<div class="docs"><nav aria-label="文档目录">{links}</nav>
        <article>{article}<a class="next" href="{following}.html">{titles[following]}　→</a></article></div>""")


if __name__ == "__main__":
    items = releases(json.loads(Path(sys.argv[1]).read_text(encoding="utf-8-sig")))
    current, installer, portable = candidate(items)
    OUT.mkdir(parents=True, exist_ok=True)
    shutil.copytree(ROOT / "assets", OUT / "assets", dirs_exist_ok=True)
    home(current)
    guides()
    download(current, installer, portable)
    changes(items)
    print(f"Built {len(GUIDES) + 3} pages for {current['tag_name']} in {OUT}")
