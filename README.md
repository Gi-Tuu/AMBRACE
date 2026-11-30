# 官网（GitHub Pages）维护规则

本分支只放官网静态页（HTML + `assets/`），由仓库 Settings → Pages 从 `gh-pages` 分支发布，
当前地址 <https://gi-tuu.github.io/AMBRACE/>。

## 页面结构

| 路径 | 内容 |
|---|---|
| `index.html` | 中文首页（单页 + 锚点：`#experience` / `#memory` / `#privacy` / `#updates` / `#start` / `#community`） |
| `en/index.html` | 英文首页（与中文页同结构、同内联样式，逐块对译） |
| `about/index.html` | 关于开发者（署名、技术背景、公开渠道） |
| `privacy/index.html` | 数据与隐私政策 |
| `terms/index.html` | 开源许可（AGPL-3.0-only）与免责声明 |
| `404.html` | 自定义 404（项目站点固定路径，见下方特例） |
| `sitemap.xml` | 5 个 URL，中英页带 `xhtml:link` 互指 |
| `assets/` | 图标与 OG 封面 |

## 链接规范

- **站内链接一律相对**：页内锚点写 `#privacy`；子目录资源写 `../assets/…`；跨页写 `./en/`、`./about/`。
  不要在任何导航、按钮、卡片里写死 `https://gi-tuu.github.io/AMBRACE/...`。
- **绝对网址只允许出现在这七处**（SEO / 社交协议要求绝对 URL）：
  1. `<link rel="canonical">`
  2. `hreflang`（`<link rel="alternate" hreflang>`）
  3. `og:url` / `og:image`
  4. 页内 JSON-LD（`application/ld+json`）
  5. `sitemap.xml` 的 `<loc>` 与 `<xhtml:link href>`
  6. `robots.txt` 的 `Sitemap:` 行
  7. `404.html` 的站点根路径（见下）
- 站外链接（GitHub、Discord、Telegram、X 等）保持绝对地址，不在此规则内。

### 404 的特例

`404.html` 会被任意深度的 URL 命中，相对路径会随深度解析到错误位置，因此它用站点根绝对路径
`/AMBRACE/...`。换自定义域名时，本文件里的 `/AMBRACE/` 需要一并替换（文件内有注释提醒）。

## 换正式域名时的替换清单

1. 仓库 Settings → Pages 绑自定义域名（生成 `CNAME`），开启 **Enforce HTTPS**。
   GitHub Pages 会把旧地址跳转到新域名，已积累的收录与外链不会浪费。
2. 替换上述七处绝对网址，然后核对没有漏网：

```bash
grep -rn "gi-tuu.github.io" index.html en/ about/ privacy/ terms/ 404.html sitemap.xml robots.txt
```

3. 同步 `robots.txt` 的 `Sitemap:` 行；`404.html` 的 `/AMBRACE/` 前缀按新站点根改写。
4. 推送后到 Google Search Console 用新域名重新验证，并提交新的 sitemap。

## 渲染与性能约定

- **零外部依赖**：所有 CSS 内联在 `<style>` 里，无外部 CSS/JS 框架、无第三方网络字体（系统字体栈）。
- **渐进增强**：`<html class="no-js">`；`<head>` 末尾立即移除 `no-js`，浏览器无 JS 时该类保留，
  CSS 会把三个 Tab 面板强制展开（`html.no-js [role="tabpanel"][hidden]`）。
- **首屏不读布局**：菜单/标签脚本只做事件绑定，`matchMedia` 与 `aria-orientation` 同步推迟到
  `requestAnimationFrame`，避免首屏同步读写样式导致强制重排。

## SEO 与验证

- Google Search Console 的所有权验证：`index.html` 的 `<head>` 里保留 `google-site-verification` meta。
- 每个页面都有独立 `<title>`、`<meta name="description">`、`canonical`、`og:*`；`404.html` 带 `noindex`。
- 中英首页互设 `hreflang`（`zh-CN` / `en` / `x-default`），`sitemap.xml` 内同样互指。
