// Сервер синхронизации Grain.
//
// Хранит зашифрованные снимки библиотек и одноразовые пропуски для привязки
// устройства по коду. Ключ шифрования есть только на устройствах: сервер
// видит байты, а не историю просмотров. Пространство синхронизации
// адресуется случайным идентификатором из 16+ байт — знание идентификатора
// и есть доступ, подобрать его нельзя.
//
//	GET    /sync/v1/health
//	GET    /sync/v1/spaces/{space}?since=N           снимки новее версии N
//	PUT    /sync/v1/spaces/{space}/devices/{device}  зашифрованный снимок
//	DELETE /sync/v1/spaces/{space}/devices/{device}  устройство отвязано
//	PUT    /sync/v1/pairings/{lookup}                пропуск на 10 минут
//	GET    /sync/v1/pairings/{lookup}                забрать пропуск (один раз)
//
// Слушает 127.0.0.1, наружу — через Caddy. Журнал запросов не ведётся.
package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"
)

func main() {
	addr := flag.String("addr", envOr("GRAIN_SYNC_ADDR", "127.0.0.1:8095"), "адрес для входящих соединений")
	dbPath := flag.String("db", envOr("GRAIN_SYNC_DB", "/var/lib/grain-sync/sync.db"), "файл базы SQLite")
	flag.Parse()

	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelInfo}))

	if err := os.MkdirAll(filepath.Dir(*dbPath), 0o700); err != nil {
		log.Error("data dir", "err", err)
		os.Exit(1)
	}
	store, err := OpenSQLite(*dbPath)
	if err != nil {
		log.Error("open store", "err", err)
		os.Exit(1)
	}
	defer store.Close()

	api := NewAPI(store, Limits{
		MaxSnapshot:   4 << 20, // снимок библиотеки одного устройства, сжатый
		MaxPairing:    4 << 10, // пропуск — сотни байт
		MaxDevices:    20,
		PairingTTL:    10 * time.Minute,
		RequestsPerIP: 600, // 10 в секунду — с запасом для семьи за одним NAT
		PairingReads:  20,  // перебор восьмисимвольного кода так не пройти
	}, log)

	server := &http.Server{
		Addr:              *addr,
		Handler:           api.Routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	go janitor(ctx, store, log)

	go func() {
		log.Info("listening", "addr", *addr)
		if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Error("serve", "err", err)
			stop()
		}
	}()

	<-ctx.Done()
	// Корректная остановка: текущие запросы дописываются, новые не принимаются.
	shutdown, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := server.Shutdown(shutdown); err != nil {
		log.Error("shutdown", "err", err)
	}
}

// janitor раз в 10 минут убирает просроченные пропуски и пространства,
// которые не обновлялись больше года.
func janitor(ctx context.Context, store Store, log *slog.Logger) {
	ticker := time.NewTicker(10 * time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := store.Cleanup(ctx, time.Now(), 365*24*time.Hour); err != nil {
				log.Error("cleanup", "err", err)
			}
		}
	}
}

func envOr(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}
