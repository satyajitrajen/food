package web

import (
	"io/fs"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func TestHandlerServesRootAndSPAFallback(t *testing.T) {
	if _, err := fs.Stat(embedded, "webroot/index.html"); err != nil {
		t.Skip("landing not built into webroot (run `make web`)")
	}
	h := Handler()
	// "/" → index.html
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/", nil))
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), "Hishobkr") {
		t.Fatalf("root: status=%d body=%q", rec.Code, rec.Body.String())
	}
	// "/console/login" (client-side route) → SPA fallback index.html
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/console/login", nil))
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), "Hishobkr") {
		t.Fatalf("console route: status=%d body=%q", rec.Code, rec.Body.String())
	}
}

func TestRouteFile(t *testing.T) {
	site := fstest.MapFS{"index.html": {}, "app.html": {}, "terms.html": {}, "404.html": {}, "images/a.png": {}}
	for _, c := range []struct {
		route, file string
		status      int
	}{
		{"console", "app.html", 200}, {"console/login", "app.html", 200}, {"reset", "app.html", 200},
		{"verify", "app.html", 200}, {"terms", "terms.html", 200}, {"nope", "404.html", 404},
		{"images", "404.html", 404}, {"assets/old.js", "404.html", 404},
	} {
		if f, s := routeFile(site, c.route); f != c.file || s != c.status {
			t.Errorf("%s: got %s %d, want %s %d", c.route, f, s, c.file, c.status)
		}
	}
}

func TestCacheFor(t *testing.T) {
	for name, want := range map[string]string{
		"assets/index-a1b2.js": "public, max-age=31536000, immutable", "index.html": "no-cache",
		"404.html": "no-cache", "share.png": "public, max-age=86400", "robots.txt": "public, max-age=86400",
	} {
		if got := cacheFor(name); got != want {
			t.Errorf("%s: got %q, want %q", name, got, want)
		}
	}
}

func TestHandlerNeverSwallowsAPIRoutes(t *testing.T) {
	h := Handler()
	for _, p := range []string{"/api/v1/outlets", "/media/menu/x.png", "/healthz", "/ws"} {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, p, nil))
		if rec.Code == 200 && strings.Contains(rec.Body.String(), "<html") {
			t.Fatalf("%s was served HTML by the web handler", p)
		}
	}
}
