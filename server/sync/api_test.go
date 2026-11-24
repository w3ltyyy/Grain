package main

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	space  = "AbCdEfGhIjKlMnOpQrStUv"
	lookup = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
)

func newTestAPI(t *testing.T, limits Limits) (*API, *httptest.Server) {
	t.Helper()
	store, err := OpenSQLite(filepath.Join(t.TempDir(), "sync.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	api := NewAPI(store, limits, slog.New(slog.NewTextHandler(io.Discard, nil)))
	server := httptest.NewServer(api.Routes())
	t.Cleanup(server.Close)
	return api, server
}

func defaultLimits() Limits {
	return Limits{MaxSnapshot: 1 << 20, MaxPairing: 1 << 10, MaxDevices: 3, PairingTTL: time.Minute,
		RequestsPerIP: 10_000, PairingReads: 10_000}
}

func do(t *testing.T, method, url string, body []byte) (*http.Response, []byte) {
	t.Helper()
	request, _ := http.NewRequest(method, url, bytes.NewReader(body))
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	data, _ := io.ReadAll(response.Body)
	return response, data
}

func TestSnapshotsRoundTripWithCursor(t *testing.T) {
	_, server := newTestAPI(t, defaultLimits())
	base := server.URL + "/sync/v1/spaces/" + space

	if r, _ := do(t, "PUT", base+"/devices/mac-0001", []byte("encrypted-a")); r.StatusCode != 200 {
		t.Fatalf("put a: %d", r.StatusCode)
	}
	if r, _ := do(t, "PUT", base+"/devices/iphone-01", []byte("encrypted-b")); r.StatusCode != 200 {
		t.Fatalf("put b: %d", r.StatusCode)
	}

	_, data := do(t, "GET", base, nil)
	var all spaceJSON
	if err := json.Unmarshal(data, &all); err != nil {
		t.Fatal(err)
	}
	if len(all.Snapshots) != 2 || all.Version == 0 {
		t.Fatalf("want 2 snapshots, got %+v", all)
	}
	if string(all.Snapshots[0].Blob) != "encrypted-a" {
		t.Fatalf("blob mangled: %q", all.Snapshots[0].Blob)
	}

	// С курсором — ничего нового.
	_, data = do(t, "GET", base+"?since="+itoa(all.Version), nil)
	var none spaceJSON
	json.Unmarshal(data, &none)
	if len(none.Snapshots) != 0 || none.Version != all.Version {
		t.Fatalf("cursor should return nothing new, got %+v", none)
	}

	// Одно устройство обновилось — приходит только оно.
	do(t, "PUT", base+"/devices/mac-0001", []byte("encrypted-a2"))
	_, data = do(t, "GET", base+"?since="+itoa(all.Version), nil)
	var fresh spaceJSON
	json.Unmarshal(data, &fresh)
	if len(fresh.Snapshots) != 1 || fresh.Snapshots[0].Device != "mac-0001" || string(fresh.Snapshots[0].Blob) != "encrypted-a2" {
		t.Fatalf("want only updated mac, got %+v", fresh)
	}
}

func TestSpacesAreIsolated(t *testing.T) {
	_, server := newTestAPI(t, defaultLimits())
	do(t, "PUT", server.URL+"/sync/v1/spaces/"+space+"/devices/mac-0001", []byte("secret"))
	_, data := do(t, "GET", server.URL+"/sync/v1/spaces/ZZZZZZZZZZZZZZZZZZZZZZ", nil)
	if strings.Contains(string(data), "c2VjcmV0") {
		t.Fatal("another space leaked")
	}
}

func TestDeviceLimitAndDelete(t *testing.T) {
	_, server := newTestAPI(t, defaultLimits())
	base := server.URL + "/sync/v1/spaces/" + space + "/devices/"
	for _, d := range []string{"dev-1", "dev-2", "dev-3"} {
		if r, _ := do(t, "PUT", base+d, []byte("x")); r.StatusCode != 200 {
			t.Fatalf("put %s: %d", d, r.StatusCode)
		}
	}
	if r, _ := do(t, "PUT", base+"dev-4", []byte("x")); r.StatusCode != http.StatusConflict {
		t.Fatalf("4th device should be refused, got %d", r.StatusCode)
	}
	// Существующее устройство обновляется и на пределе.
	if r, _ := do(t, "PUT", base+"dev-1", []byte("y")); r.StatusCode != 200 {
		t.Fatalf("update at limit: %d", r.StatusCode)
	}
	do(t, "DELETE", base+"dev-2", nil)
	if r, _ := do(t, "PUT", base+"dev-4", []byte("x")); r.StatusCode != 200 {
		t.Fatalf("after delete there is room: %d", r.StatusCode)
	}
}

// Отвязанное устройство пропадает из списка устройств даже для того, кто
// забирает только новое: иначе остальные показывали бы его вечно.
func TestDeletedDeviceLeavesDeviceList(t *testing.T) {
	_, server := newTestAPI(t, defaultLimits())
	spaceURL := server.URL + "/sync/v1/spaces/" + space
	do(t, "PUT", spaceURL+"/devices/mac-0001", []byte("a"))
	do(t, "PUT", spaceURL+"/devices/iphone-01", []byte("b"))
	var first spaceJSON
	_, data := do(t, "GET", spaceURL, nil)
	if err := json.Unmarshal(data, &first); err != nil {
		t.Fatal(err)
	}
	if len(first.Devices) != 2 {
		t.Fatalf("devices: %v", first.Devices)
	}
	do(t, "DELETE", spaceURL+"/devices/mac-0001", nil)
	var after spaceJSON
	_, data = do(t, "GET", spaceURL+"?since="+itoa(first.Version), nil)
	if err := json.Unmarshal(data, &after); err != nil {
		t.Fatal(err)
	}
	if len(after.Snapshots) != 0 || len(after.Devices) != 1 || after.Devices[0] != "iphone-01" {
		t.Fatalf("after delete: snapshots %d, devices %v", len(after.Snapshots), after.Devices)
	}
}

func TestPairingIsOneTimeAndExpires(t *testing.T) {
	api, server := newTestAPI(t, defaultLimits())
	url := server.URL + "/sync/v1/pairings/" + lookup

	do(t, "PUT", url, []byte("sealed-pass"))
	r, data := do(t, "GET", url, nil)
	if r.StatusCode != 200 || string(data) != "sealed-pass" {
		t.Fatalf("take: %d %q", r.StatusCode, data)
	}
	if r, _ := do(t, "GET", url, nil); r.StatusCode != 404 {
		t.Fatalf("second take must fail, got %d", r.StatusCode)
	}

	do(t, "PUT", url, []byte("sealed-pass"))
	api.now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	if r, _ := do(t, "GET", url, nil); r.StatusCode != 404 {
		t.Fatalf("expired pass must fail, got %d", r.StatusCode)
	}
}

func TestPairingBruteForceIsThrottled(t *testing.T) {
	limits := defaultLimits()
	limits.PairingReads = 3
	_, server := newTestAPI(t, limits)
	url := server.URL + "/sync/v1/pairings/" + lookup
	for i := 0; i < 3; i++ {
		do(t, "GET", url, nil)
	}
	if r, _ := do(t, "GET", url, nil); r.StatusCode != http.StatusTooManyRequests {
		t.Fatalf("want 429, got %d", r.StatusCode)
	}
}

func TestBadInputIsRejected(t *testing.T) {
	_, server := newTestAPI(t, defaultLimits())
	cases := []struct {
		method, path string
		body         []byte
		want         int
	}{
		{"GET", "/sync/v1/spaces/short", nil, 400},
		{"PUT", "/sync/v1/spaces/" + space + "/devices/a/b", []byte("x"), 404},
		{"PUT", "/sync/v1/spaces/" + space + "/devices/mac-0001", nil, 400},
		{"PUT", "/sync/v1/spaces/" + space + "/devices/mac-0001", bytes.Repeat([]byte("x"), 2<<20), 413},
		{"GET", "/sync/v1/spaces/" + space + "?since=-1", nil, 400},
		{"GET", "/sync/v1/pairings/XYZ", nil, 400},
		{"POST", "/sync/v1/spaces/" + space, []byte("x"), 405},
	}
	for _, c := range cases {
		if r, _ := do(t, c.method, server.URL+c.path, c.body); r.StatusCode != c.want {
			t.Errorf("%s %s: want %d, got %d", c.method, c.path, c.want, r.StatusCode)
		}
	}
}

func TestConcurrentWritesKeepVersionsUnique(t *testing.T) {
	_, server := newTestAPI(t, Limits{MaxSnapshot: 1 << 20, MaxPairing: 1 << 10, MaxDevices: 20,
		PairingTTL: time.Minute, RequestsPerIP: 100_000, PairingReads: 100})
	base := server.URL + "/sync/v1/spaces/" + space + "/devices/"
	var wg sync.WaitGroup
	versions := make(chan int64, 200)
	// 16 одновременных запросов: достаточно для гонки за версией, но не
	// упирается в очередь подключений тестового сервера на macOS.
	slots := make(chan struct{}, 16)
	for i := 0; i < 10; i++ {
		for j := 0; j < 20; j++ {
			wg.Add(1)
			go func(device string) {
				defer wg.Done()
				slots <- struct{}{}
				defer func() { <-slots }()
				r, data := do(t, "PUT", base+device, []byte("x"))
				if r.StatusCode != 200 {
					t.Errorf("put: %d %s", r.StatusCode, data)
					return
				}
				var out struct{ Version int64 }
				json.Unmarshal(data, &out)
				versions <- out.Version
			}("device-" + itoa(int64(i)))
		}
	}
	wg.Wait()
	close(versions)
	seen := map[int64]bool{}
	for v := range versions {
		if seen[v] {
			t.Fatalf("duplicate version %d", v)
		}
		seen[v] = true
	}
}

func TestRateLimiterWindow(t *testing.T) {
	limiter := NewRateLimiter(2, time.Minute)
	now := time.Now()
	limiter.now = func() time.Time { return now }
	if !limiter.Allow("a") || !limiter.Allow("a") || limiter.Allow("a") {
		t.Fatal("limit of 2 not enforced")
	}
	if !limiter.Allow("b") {
		t.Fatal("keys must be independent")
	}
	now = now.Add(time.Minute)
	if !limiter.Allow("a") {
		t.Fatal("new window must allow again")
	}
}

func itoa(v int64) string { return strconvFormat(v) }

func strconvFormat(v int64) string { return strconv.FormatInt(v, 10) }
