// Runs after `vite build`: renders the public pages to plain HTML so search engines,
// AI crawlers and link previews can read them without running JavaScript.
// Each page is written to dist/<path>.html; the browser app then takes over.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const dist = path.join(root, 'dist')
const { render } = await import(pathToFileURL(path.join(root, 'dist-ssr', 'entry-server.js')).href)
const { site, pages } = await import('./seo.mjs')

const template = fs.readFileSync(path.join(dist, 'index.html'), 'utf8')
const HEAD = /<!--seo-->[\s\S]*?<!--\/seo-->/
const ROOT = '<div id="root"></div>'
if (!HEAD.test(template) || !template.includes(ROOT)) throw new Error('index.html lost its prerender markers')

// Finds a built file by the start of its name, since the build adds a hash to it.
const built = fs.readdirSync(path.join(dist, 'assets'))
const asset = (start, ext) => {
  const name = built.find((f) => f.startsWith(start) && f.endsWith(ext))
  if (!name) throw new Error(`no built file starts with ${start}`)
  return `/assets/${name}`
}
const early = (site.preload ?? [])
  .map((f) => `<link rel="preload" href="${asset(f, '.woff2')}" as="font" type="font/woff2" crossorigin />`)
const styles = (site.styles ?? []).map((f) => `<link rel="stylesheet" crossorigin href="${asset(f, '.css')}">`)

const esc = (s) => s.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;')

function head(p) {
  if (p.noindex) return `<title>${esc(p.title)}</title>\n    <meta name="robots" content="noindex" />`
  const url = site.url + p.path
  const tags = [
    `<title>${esc(p.title)}</title>`,
    `<meta name="description" content="${esc(p.description)}" />`,
    `<link rel="canonical" href="${url}" />`,
    `<meta property="og:type" content="website" />`,
    `<meta property="og:site_name" content="${esc(site.name)}" />`,
    `<meta property="og:title" content="${esc(p.title)}" />`,
    `<meta property="og:description" content="${esc(p.description)}" />`,
    `<meta property="og:url" content="${url}" />`,
    `<meta property="og:image" content="${site.url + site.image}" />`,
    `<meta property="og:image:width" content="1200" />`,
    `<meta property="og:image:height" content="630" />`,
    `<meta name="twitter:card" content="summary_large_image" />`,
    ...early,
  ]
  if (p.jsonLd) {
    tags.push(`<script type="application/ld+json">${JSON.stringify(p.jsonLd).replace(/</g, '\\u003c')}</script>`)
  }
  return tags.join('\n    ')
}

for (const p of pages) {
  const body = p.shell ? '' : await render(p.path)
  if (!p.shell && !body.includes('<h1')) throw new Error(`${p.path}: rendered without a heading`)
  const html = template
    .replace(HEAD, () => head(p))
    .replace('</head>', () => (p.shell || !styles.length ? '</head>' : `  ${styles.join('\n    ')}\n  </head>`))
    .replace(ROOT, () => (p.shell ? ROOT : `<div id="root" data-path="${p.path}">${body}</div>`))
  fs.writeFileSync(path.join(dist, p.file), html)
  console.log(`prerendered ${p.file} (${html.length} bytes)`)
}

const urls = pages.filter((p) => !p.noindex).map((p) => `  <url><loc>${site.url}${p.path}</loc></url>`)
fs.writeFileSync(
  path.join(dist, 'sitemap.xml'),
  `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.join('\n')}\n</urlset>\n`,
)
fs.writeFileSync(path.join(dist, 'robots.txt'), `User-agent: *\nAllow: /\n\nSitemap: ${site.url}/sitemap.xml\n`)
fs.rmSync(path.join(root, 'dist-ssr'), { recursive: true, force: true })
