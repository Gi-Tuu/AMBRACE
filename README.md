# 官网（GitHub Pages）维护规则

本分支只放官网静态页（`index.html` + `assets/`），由仓库 Settings → Pages 从 `gh-pages` 分支发布，
当前地址 <https://gi-tuu.github.io/AMBRACE/>。

## 链接规范

- **站内链接一律相对**：页内锚点写 `#privacy`、`#start`；图片与资源写 `assets/xxx.png`；
  将来拆出子页时写 `./en/`、`./privacy/`。**不要在导航、按钮、卡片里写死
  `https://gi-tuu.github.io/AMBRACE/...`**——换域名时才不用逐处翻链接。
- **绝对网址只允许出现在这六处**（SEO/社交协议要求绝对 URL）：
  1. `<link rel="canonical">`
  2. `hreflang` 备用链接（有多语言子页时才加）
  3. `sitemap.xml` 的 `<loc>`
  4. 页内 JSON-LD（`application/ld+json`）
  5. `og:url` / `og:image`（社交分享抓取）
  6. `robots.txt` 的 `Sitemap:` 行
- 站外链接（GitHub、Discord、Telegram、X 等）保持绝对地址，不在此规则内。

## 换正式域名时的替换清单

1. 仓库 Settings → Pages 绑自定义域名（生成 `CNAME` 文件），开启 **Enforce HTTPS**。
   GitHub Pages 会自动把旧地址跳转到新域名，因此已积累的收录与外链不会浪费。
2. 全文替换上面五处绝对网址，然后核对没有漏网：

```bash
grep -rn "gi-tuu.github.io" index.html sitemap.xml robots.txt
```

3. 同步更新 `robots.txt` 里的 `Sitemap:` 行。
4. 推送后到 Google Search Console 用新域名重新验证，并提交新的 sitemap。

## 验证与收录

- 站点所有权：`index.html` 的 `<head>` 里保留 `google-site-verification` meta，勿删。
- `sitemap.xml` 与 `robots.txt` 都是站点根路径下的静态文件，Pages 直接原样发布。
