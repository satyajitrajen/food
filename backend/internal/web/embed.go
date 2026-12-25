// Package web embeds the built FoodPOS landing + console site and serves it
// at "/". API/media/ws routes are untouched — this handler only sees requests
// that matched nothing else (chi catch-all), so "/console/..." deep links and
// marketing routes work. Marketing pages are prerendered (<path>.html), the
// console gets the empty app.html shell, and unknown paths are real 404s.
//
// The embedded files live in webroot/ (gitignored) and are produced by
// `make web` (builds ../landing then copies dist/).
package web

import (
	"embed"
	"io"
	"io/fs"
	"mime"
	"net/http"
	"path/filepath"
	"strings"
)

//go:embed all:webroot
var embedded embed.FS

// Handler serves the static site with an SPA fallback to index.html.
func Handler() http.Handler {
	sub, err := fs.Sub(embedded, "webroot")
	if err != nil {
		panic("web: embedded webroot missing — run `make web` before building: " + err.Error())
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path := r.URL.Path
		// Never swallow API/media endpoints with the SPA (unknown subpaths →
		// 404 so API clients still get a clean error).
		if strings.HasPrefix(path, "/api/") || strings.HasPrefix(path, "/media/") ||
			path == "/healthz" || path == "/ws" {
			http.NotFound(w, r)
			return
		}
		status := http.StatusOK
		name := strings.TrimPrefix(path, "/")
		if name == "" {
			name = "index.html"
		}
		f, err := sub.Open(name)
		if err != nil {
			name, status = routeFile(sub, strings.Trim(path, "/"))
			f, err = sub.Open(name)
			if err != nil {
				http.NotFound(w, r)
				return
			}
		}
		defer f.Close()
		body, err := io.ReadAll(f)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		ct := mime.TypeByExtension(filepath.Ext(name))
		if ct == "" {
			ct = "application/octet-stream"
		}
		w.Header().Set("Content-Type", ct)
		w.Header().Set("Cache-Control", cacheFor(name))
		w.WriteHeader(status)
		_, _ = w.Write(body)
	})
}

// cacheFor says how long browsers may keep a file. Names under assets/ change
// with their content; pages must always be the latest.
func cacheFor(name string) string {
	switch {
	case strings.HasPrefix(name, "assets/"):
		return "public, max-age=31536000, immutable"
	case strings.HasSuffix(name, ".html"):
		return "no-cache"
	default:
		return "public, max-age=86400"
	}
}

// routeFile picks the page for a path that is not a file in the build.
func routeFile(site fs.FS, route string) (string, int) {
	has := func(name string) bool {
		info, err := fs.Stat(site, name)
		return err == nil && !info.IsDir()
	}
	first, _, _ := strings.Cut(route, "/")
	if (first == "console" || route == "reset" || route == "verify") && has("app.html") {
		return "app.html", http.StatusOK
	}
	if has(route + ".html") {
		return route + ".html", http.StatusOK
	}
	if has("404.html") {
		return "404.html", http.StatusNotFound
	}
	return "index.html", http.StatusOK
}
