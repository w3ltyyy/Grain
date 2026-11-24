package main

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// Limits — пределы, которые защищают сервер от случайных и намеренных
// перегрузок. Значения по умолчанию — в main.go.
type Limits struct {
	MaxSnapshot   int64
	MaxPairing    int64
	MaxDevices    int
	PairingTTL    time.Duration
	RequestsPerIP int // запросов в минуту с одного адреса
	PairingReads  int // попыток забрать пропуск в минуту — против перебора кодов
}

type API struct {
	store    Store
	limits   Limits
	log      *slog.Logger
	requests *RateLimiter
	pairings *RateLimiter
	now      func() time.Time
}

var (
	spaceRE  = regexp.MustCompile(`^[A-Za-z0-9_-]{22,64}$`)
	deviceRE = regexp.MustCompile(`^[A-Za-z0-9_-]{4,64}$`)
	lookupRE = regexp.MustCompile(`^[a-f0-9]{64}$`)
)

func NewAPI(store Store, limits Limits, log *slog.Logger) *API {
	return &API{
		store:    store,
		limits:   limits,
		log:      log,
		requests: NewRateLimiter(limits.RequestsPerIP, time.Minute),
		pairings: NewRateLimiter(limits.PairingReads, time.Minute),
		now:      time.Now,
	}
}

func (a *API) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /sync/v1/health", a.health)
	mux.HandleFunc("GET /sync/v1/spaces/{space}", a.getSpace)
	mux.HandleFunc("PUT /sync/v1/spaces/{space}/devices/{device}", a.putDevice)
	mux.HandleFunc("DELETE /sync/v1/spaces/{space}/devices/{device}", a.deleteDevice)
	mux.HandleFunc("PUT /sync/v1/pairings/{lookup}", a.putPairing)
	mux.HandleFunc("GET /sync/v1/pairings/{lookup}", a.takePairing)
	return a.limit(mux)
}

// limit — общий предел запросов с адреса и запрет кэширования ответов.
func (a *API) limit(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if !a.requests.Allow(clientIP(r)) {
			writeError(w, http.StatusTooManyRequests, "slow down")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (a *API) health(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

type snapshotJSON struct {
	Device    string `json:"device"`
	Version   int64  `json:"version"`
	UpdatedAt int64  `json:"updatedAt"`
	Blob      []byte `json:"blob"` // base64 в JSON
}

type spaceJSON struct {
	Version   int64          `json:"version"`
	Snapshots []snapshotJSON `json:"snapshots"`
	// Все устройства пространства сейчас — и те, чьи снимки не менялись.
	Devices []string `json:"devices"`
}

func (a *API) getSpace(w http.ResponseWriter, r *http.Request) {
	space := r.PathValue("space")
	if !spaceRE.MatchString(space) {
		writeError(w, http.StatusBadRequest, "bad space")
		return
	}
	var since int64
	if raw := r.URL.Query().Get("since"); raw != "" {
		value, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || value < 0 {
			writeError(w, http.StatusBadRequest, "bad since")
			return
		}
		since = value
	}
	list, latest, err := a.store.Snapshots(r.Context(), space, since)
	if err != nil {
		a.fail(w, "snapshots", err)
		return
	}
	devices, err := a.store.Devices(r.Context(), space)
	if err != nil {
		a.fail(w, "devices", err)
		return
	}
	out := spaceJSON{Version: latest, Snapshots: make([]snapshotJSON, 0, len(list)), Devices: devices}
	for _, snap := range list {
		out.Snapshots = append(out.Snapshots, snapshotJSON{
			Device: snap.Device, Version: snap.Version, UpdatedAt: snap.UpdatedAt.Unix(), Blob: snap.Blob,
		})
	}
	writeJSON(w, http.StatusOK, out)
}

func (a *API) putDevice(w http.ResponseWriter, r *http.Request) {
	space, device := r.PathValue("space"), r.PathValue("device")
	if !spaceRE.MatchString(space) || !deviceRE.MatchString(device) {
		writeError(w, http.StatusBadRequest, "bad id")
		return
	}
	body, ok := readBody(w, r, a.limits.MaxSnapshot)
	if !ok {
		return
	}
	version, err := a.store.PutSnapshot(r.Context(), space, device, body, a.limits.MaxDevices)
	if errors.Is(err, ErrTooManyDevices) {
		writeError(w, http.StatusConflict, "too many devices")
		return
	}
	if err != nil {
		a.fail(w, "put snapshot", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"version": version})
}

func (a *API) deleteDevice(w http.ResponseWriter, r *http.Request) {
	space, device := r.PathValue("space"), r.PathValue("device")
	if !spaceRE.MatchString(space) || !deviceRE.MatchString(device) {
		writeError(w, http.StatusBadRequest, "bad id")
		return
	}
	if err := a.store.DeleteSnapshot(r.Context(), space, device); err != nil {
		a.fail(w, "delete snapshot", err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) putPairing(w http.ResponseWriter, r *http.Request) {
	lookup := r.PathValue("lookup")
	if !lookupRE.MatchString(lookup) {
		writeError(w, http.StatusBadRequest, "bad lookup")
		return
	}
	body, ok := readBody(w, r, a.limits.MaxPairing)
	if !ok {
		return
	}
	if err := a.store.PutPairing(r.Context(), lookup, body, a.now().Add(a.limits.PairingTTL)); err != nil {
		a.fail(w, "put pairing", err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) takePairing(w http.ResponseWriter, r *http.Request) {
	lookup := r.PathValue("lookup")
	if !lookupRE.MatchString(lookup) {
		writeError(w, http.StatusBadRequest, "bad lookup")
		return
	}
	if !a.pairings.Allow(clientIP(r)) {
		writeError(w, http.StatusTooManyRequests, "slow down")
		return
	}
	payload, err := a.store.TakePairing(r.Context(), lookup, a.now())
	if errors.Is(err, ErrNotFound) {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	if err != nil {
		a.fail(w, "take pairing", err)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(payload)
}

// --- помощники ------------------------------------------------------------

func (a *API) fail(w http.ResponseWriter, what string, err error) {
	a.log.Error(what, "err", err)
	writeError(w, http.StatusInternalServerError, "internal error")
}

func readBody(w http.ResponseWriter, r *http.Request, limit int64) ([]byte, bool) {
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	var tooLarge *http.MaxBytesError
	switch {
	case errors.As(err, &tooLarge):
		writeError(w, http.StatusRequestEntityTooLarge, "too large")
		return nil, false
	case err != nil:
		writeError(w, http.StatusBadRequest, "bad body")
		return nil, false
	case len(body) == 0:
		writeError(w, http.StatusBadRequest, "empty body")
		return nil, false
	}
	return body, true
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

// clientIP — адрес клиента. Сервис слушает только 127.0.0.1 за Caddy,
// поэтому X-Forwarded-For принимается лишь от локального прокси.
func clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	if ip := net.ParseIP(host); ip != nil && ip.IsLoopback() {
		if forwarded := r.Header.Get("X-Forwarded-For"); forwarded != "" {
			return strings.TrimSpace(strings.Split(forwarded, ",")[0])
		}
	}
	return host
}
